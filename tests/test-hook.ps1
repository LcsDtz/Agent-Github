#requires -Version 5.1
<#
.SYNOPSIS
    Targeted security tests for .claude/hooks/git-agent-guard.ps1.

.DESCRIPTION
    Checks the behaviours that matter, not every git command:
      1. no environment variable can disable the guard
      2. unreadable / incomplete JSON is blocked (exit 2)
      3. real read-only commands get no decision
      4. commands with side effects are not treated as reads
      5. dangerous operations are asked or denied
      6. redirections of git output to files are refused
      7. credential-revealing commands must be redacted
      8. Edit/Write inside .git are refused
      9. an internal error blocks (exit 2)

    Git is only called inside a throw-away repository created under $env:TEMP in a
    uniquely named folder carrying an ownership marker; only that folder is ever
    deleted, and only after its path and marker have been checked. The user's Git
    configuration is not read (GIT_CONFIG_NOSYSTEM, GIT_CONFIG_GLOBAL).

.EXAMPLE
    powershell -NoProfile -ExecutionPolicy Bypass -File tests\test-hook.ps1
    powershell -NoProfile -ExecutionPolicy Bypass -File tests\test-hook.ps1 -KeepFiles
#>
param([switch]$KeepFiles)

$ErrorActionPreference = 'Stop'
$Root = Split-Path -Parent $PSScriptRoot
$Hook = Join-Path $Root '.claude\hooks\git-agent-guard.ps1'
$script:Pass = 0; $script:Fail = 0
$failures = New-Object System.Collections.Generic.List[string]

function Check([string]$Name, [bool]$Ok, [string]$Detail = '') {
    if ($Ok) { $script:Pass++; Write-Host "  [OK]   $Name" -ForegroundColor Green }
    else { $script:Fail++; $failures.Add("$Name -- $Detail"); Write-Host "  [FAIL] $Name -- $Detail" -ForegroundColor Red }
}

function Invoke-HookProcess([string]$Json) {
    $psi = New-Object System.Diagnostics.ProcessStartInfo 'powershell.exe'
    $psi.Arguments = "-NoProfile -NonInteractive -ExecutionPolicy Bypass -File `"$Hook`""
    $psi.RedirectStandardInput = $true; $psi.RedirectStandardOutput = $true; $psi.RedirectStandardError = $true
    $psi.UseShellExecute = $false
    $p = [System.Diagnostics.Process]::Start($psi)
    $bytes = [Text.Encoding]::UTF8.GetBytes($Json)
    $p.StandardInput.BaseStream.Write($bytes, 0, $bytes.Length)
    $p.StandardInput.Close()
    $out = $p.StandardOutput.ReadToEnd(); $err = $p.StandardError.ReadToEnd()
    $p.WaitForExit()
    [pscustomobject]@{ Code = $p.ExitCode; Out = $out; Err = $err }
}

function Get-Decision([string]$Out) {
    if ([string]::IsNullOrWhiteSpace($Out)) { return 'none' }
    try { return ($Out | ConvertFrom-Json).hookSpecificOutput.permissionDecision } catch { return 'invalid-json' }
}

# ---------------------------------------------------------- safe temp folder
$tempBase = [IO.Path]::GetFullPath($env:TEMP).TrimEnd('\')
$runId = [guid]::NewGuid().ToString('N')
$work = Join-Path $tempBase "git-agent-hooktest-$runId"
New-Item -ItemType Directory -Path $work -ErrorAction Stop | Out-Null   # fails if it already exists
$marker = Join-Path $work '.git-agent-test-owner'
[IO.File]::WriteAllText($marker, $runId)

function Remove-OwnedWorkDir {
    $full = [IO.Path]::GetFullPath($work).TrimEnd('\')
    $ownedName = (Split-Path -Leaf $full) -eq "git-agent-hooktest-$runId"
    $underTemp = (Split-Path -Parent $full) -eq $tempBase
    $markerOk = (Test-Path -LiteralPath $marker) -and ([IO.File]::ReadAllText($marker) -eq $runId)
    if ($ownedName -and $underTemp -and $markerOk) { Remove-Item -LiteralPath $full -Recurse -Force }
    else { Write-Host "Dossier NON supprime (propriete non verifiee): $full" -ForegroundColor Yellow }
}

$savedEnv = @{}
foreach ($v in 'GIT_CONFIG_NOSYSTEM', 'GIT_CONFIG_GLOBAL', 'GIT_AGENT_PROTECTED_BRANCHES', 'GIT_AGENT_GUARD_DISABLE') { $savedEnv[$v] = [Environment]::GetEnvironmentVariable($v) }
try {
    $cfg = Join-Path $work 'gitconfig'
    [IO.File]::WriteAllText($cfg, "[user]`n`tname = Test`n`temail = test@example.invalid`n[init]`n`tdefaultBranch = main`n")
    $env:GIT_CONFIG_NOSYSTEM = '1'; $env:GIT_CONFIG_GLOBAL = $cfg

    # throw-away repository on branch main, with aliases
    $repo = Join-Path $work 'repo'
    New-Item -ItemType Directory $repo | Out-Null
    $old = $ErrorActionPreference; $ErrorActionPreference = 'Continue'
    & git -C $repo init -q 2>&1 | Out-Null
    [IO.File]::WriteAllText((Join-Path $repo 'a.txt'), "a`n")
    & git -C $repo add a.txt 2>&1 | Out-Null
    & git -C $repo commit -q -m init 2>&1 | Out-Null
    & git -C $repo config alias.nuke 'push --force origin main' 2>&1 | Out-Null
    & git -C $repo config alias.st 'status --short' 2>&1 | Out-Null
    $ErrorActionPreference = $old

    . $Hook
    function Assert-Level([string]$Expected, [string]$Command, [string]$Cwd = $repo) {
        $v = Get-GuardDecision -Command $Command -Cwd $Cwd
        Check ("{0,-5} <- {1}" -f $Expected, $Command) ($v.Level -eq $Expected) "obtenu '$($v.Level)': $($v.Reason)"
    }

    Write-Host "`n=== 1. aucune variable ne desactive le garde" -ForegroundColor Cyan
    Check 'le script ne reference aucune variable de desactivation' (-not ((Get-Content -Raw $Hook) -match '(?i)GUARD_DISABLE|DISABLE'))
    $env:GIT_AGENT_GUARD_DISABLE = '1'
    $r = Invoke-HookProcess '{"tool_name":"Bash","tool_input":{"command":"git push --force origin main"},"cwd":"C:\\"}'
    Check 'GIT_AGENT_GUARD_DISABLE=1 ignore: force push sur main toujours refuse' ((Get-Decision $r.Out) -eq 'deny') "code=$($r.Code) out=$($r.Out) err=$($r.Err)"
    Remove-Item Env:GIT_AGENT_GUARD_DISABLE
    $env:GIT_AGENT_PROTECTED_BRANCHES = 'zzz-only'
    Assert-Level 'deny' 'git push -f origin main'
    Remove-Item Env:GIT_AGENT_PROTECTED_BRANCHES

    Write-Host "`n=== 2. JSON illisible ou incomplet -> exit 2" -ForegroundColor Cyan
    $bad = [ordered]@{
        'vide'                 = ''
        'invalide'             = 'this is not json'
        'tronque'              = '{"tool_name":"Bash","tool_input":{"command":"git st'
        'sans tool_name'       = '{"tool_input":{"command":"git status"}}'
        'sans tool_input'      = '{"tool_name":"Bash"}'
        'command absent'       = '{"tool_name":"PowerShell","tool_input":{}}'
        'file_path absent'     = '{"tool_name":"Write","tool_input":{"content":"x"}}'
        'tableau'              = '[]'
    }
    foreach ($k in $bad.Keys) {
        $r = Invoke-HookProcess $bad[$k]
        Check "JSON $k -> exit 2, message stderr, aucune decision" ($r.Code -eq 2 -and $r.Err.Trim() -ne '' -and [string]::IsNullOrWhiteSpace($r.Out)) "code=$($r.Code) err=$($r.Err)"
    }

    Write-Host "`n=== 3. lecture seule -> aucune decision" -ForegroundColor Cyan
    $r = Invoke-HookProcess '{"tool_name":"Bash","tool_input":{"command":"git status --short --branch"},"cwd":"C:\\"}'
    Check 'processus: git status -> exit 0 sans sortie' ($r.Code -eq 0 -and [string]::IsNullOrWhiteSpace($r.Out)) "code=$($r.Code) out=$($r.Out) err=$($r.Err)"
    foreach ($c in @('git log --oneline -5', 'git diff main...feature --stat', "git show 'HEAD@{1}'", 'git reflog', 'git branch -vv', 'git st', 'git log --format="%h -> %s"', 'git status 2>$null', 'git diff 2>&1 | Select-String fix', 'git remote', 'git config --get user.name', "git config --get-regexp '^merge\.'")) {
        Assert-Level 'none' $c
    }

    Write-Host "`n=== 4. effets de bord != lecture" -ForegroundColor Cyan
    foreach ($c in @('git fetch origin', 'git fsck --lost-found', 'git hash-object -w a.txt', 'git write-tree', 'git commit-tree HEAD^{tree} -m x', 'git mktree', 'git stash create', 'git merge-tree --write-tree main feature', 'git bugreport', 'git diagnose', 'git difftool HEAD~1', 'git diff --output=x.patch', 'git frobnicate')) {
        Assert-Level 'ask' $c
    }

    Write-Host "`n=== 5. operations dangereuses" -ForegroundColor Cyan
    foreach ($c in @('git reset --hard HEAD~1', 'git clean -fdx', 'git branch -D feature', 'git checkout -- .', 'git push --force-with-lease origin feature', 'git stash clear', 'git status; git reset --hard')) { Assert-Level 'ask' $c }
    foreach ($c in @('git push -f origin main', 'git push --force', 'git nuke', 'git push origin --delete release/1.0', 'git reflog expire --expire=now --all', 'git gc --prune=now', 'git prune', 'git filter-repo --path x --invert-paths', 'Remove-Item -Recurse -Force .git', 'echo x > .git/HEAD')) { Assert-Level 'deny' $c }

    Write-Host "`n=== 6. redirections vers des fichiers" -ForegroundColor Cyan
    foreach ($c in @('git diff > result.txt', 'git status >> log.txt', 'git show HEAD > commit.txt', 'git diff | Out-File result.txt', 'git log | Set-Content log.txt', 'git diff | tee out.txt', 'git diff > "my file.txt"')) { Assert-Level 'deny' $c }

    Write-Host "`n=== 7. identifiants" -ForegroundColor Cyan
    foreach ($c in @('git remote -v', 'git config --list --show-origin', 'git config --get remote.origin.url', 'git remote get-url origin', "git config --get-regexp 'remote\..*'")) { Assert-Level 'deny' $c }
    Assert-Level 'none' "git remote -v | ForEach-Object { `$_ -replace '://[^/@\s]+@', '://***@' }"
    Assert-Level 'none' "git remote -v | sed -E 's#://[^/@[:space:]]+@#://***@#g'"

    Write-Host "`n=== 8. Edit / Write dans .git" -ForegroundColor Cyan
    $cases = @(
        @('deny', (Join-Path $repo '.git\config')),
        @('deny', (Join-Path $repo 'src\..\.git\HEAD')),
        @('deny', '.git/index'),
        @('deny', (Join-Path $repo '.GIT\refs\heads\main')),
        @('none', (Join-Path $repo '.gitignore')),
        @('none', (Join-Path $repo '.github\workflows\ci.yml')),
        @('none', (Join-Path $repo 'src\app.py'))
    )
    foreach ($c in $cases) {
        $json = ([ordered]@{ tool_name = 'Write'; tool_input = [ordered]@{ file_path = $c[1]; content = 'x' }; cwd = $repo } | ConvertTo-Json -Compress)
        $res = Get-HookResult -RawInput $json
        Check ("{0,-5} <- Write {1}" -f $c[0], $c[1]) ((Get-Decision $res.Stdout) -eq $c[0]) "code=$($res.ExitCode) out=$($res.Stdout)"
    }
    $r = Invoke-HookProcess ('{"tool_name":"Edit","tool_input":{"file_path":"' + ((Join-Path $repo '.git\config') -replace '\\', '\\') + '","old_string":"a","new_string":"b"}}')
    $ascii = @([Text.Encoding]::UTF8.GetBytes($r.Out) | Where-Object { $_ -gt 127 }).Count -eq 0
    Check 'processus: Edit .git/config -> deny en JSON valide ASCII' ((Get-Decision $r.Out) -eq 'deny' -and $ascii -and $r.Code -eq 0) "out=$($r.Out) err=$($r.Err)"

    Write-Host "`n=== 8b. git --output: destination verifiee" -ForegroundColor Cyan
    New-Item -ItemType Directory (Join-Path $repo 'src') | Out-Null
    foreach ($c in @('git diff --output=result.txt', 'git diff --output result.txt', 'git log -p --output=out/log.txt', 'git diff --output=..\outside.txt', "git diff --output=`"$work\elsewhere.patch`"", 'git diff --output=.gitignore', 'git diff --output=.github/x.patch', 'git diff --stat --color=never')) {
        $expect = $(if ($c -match '--output') { 'ask' } else { 'none' })
        Assert-Level $expect $c
    }
    foreach ($c in @('git diff --output=.git/config', 'git diff --output .git/HEAD', 'git diff --output=src/../.git/config', 'git diff --output ./src/../../repo/.git/index', "git diff --output=`"$repo\.GIT\refs\heads\main`"", 'git diff --output=x.txt --output=.git/HEAD', 'git -C src diff --output=../.git/config', 'git show HEAD --output=.git/hooks/pre-commit')) {
        Assert-Level 'deny' $c
    }
    Assert-Level 'deny' 'git diff --output=..\.git\config' (Join-Path $repo 'src')
    # junction pointing to .git (no administrator rights needed)
    $lnk = Join-Path $work 'lnk'
    New-Item -ItemType Junction -Path $lnk -Target (Join-Path $repo '.git') | Out-Null
    Assert-Level 'deny' 'git diff --output=../lnk/config'
    Assert-Level 'deny' "git diff --output=`"$lnk\HEAD`""
    [IO.Directory]::Delete($lnk)   # removes the junction only, never its target

    Write-Host "`n=== 8c. redirections &> &>> >& (Bash) et *> (PowerShell)" -ForegroundColor Cyan
    foreach ($c in @('git diff &> out.txt', 'git log &>> log.txt', 'git diff &>out.txt', 'git show HEAD >& out.txt', 'git diff 2>&1 > out.txt', 'git status && git diff &> out.txt', 'git diff &> .git/x')) { Assert-Level 'deny' $c }
    foreach ($c in @('git diff *> out.txt', 'git log *>> log.txt', 'git diff 2>&1 | Out-File out.txt', 'git diff 2> err.txt')) { Assert-Level 'deny' $c }
    foreach ($c in @('git status 2>&1', 'git diff 2>$null', 'git diff &>/dev/null', 'git diff &> /dev/null', 'git diff >&2', 'git status 1>&2', 'git status *> $null', 'git status && git log -1', 'git status || echo echec', 'git status & git log -1', 'git log -1 2>&1 | Select-String fix')) { Assert-Level 'none' $c }
    foreach ($tool in 'Bash', 'PowerShell') {
        foreach ($pair in @(@('deny', 'git diff &> out.txt'), @('deny', 'git diff *> out.txt'), @('deny', 'git diff --output=.git/config'), @('none', 'git status 2>&1'))) {
            $json = ([ordered]@{ tool_name = $tool; tool_input = [ordered]@{ command = $pair[1] }; cwd = $repo } | ConvertTo-Json -Compress)
            $res = Get-HookResult -RawInput $json
            Check ("{0,-5} <- {1}: {2}" -f $pair[0], $tool, $pair[1]) ((Get-Decision $res.Stdout) -eq $pair[0] -and $res.ExitCode -eq 0) "code=$($res.ExitCode) out=$($res.Stdout)"
        }
    }

    Write-Host "`n=== 9. erreur interne -> exit 2" -ForegroundColor Cyan
    function Get-GuardDecision { throw 'panne simulee' }
    $res = Get-HookResult -RawInput '{"tool_name":"Bash","tool_input":{"command":"git status"}}'
    Check 'exception pendant la classification -> exit 2 et message' ($res.ExitCode -eq 2 -and $res.Stderr -match 'erreur interne') "code=$($res.ExitCode) err=$($res.Stderr)"
}
finally {
    foreach ($k in $savedEnv.Keys) { [Environment]::SetEnvironmentVariable($k, $savedEnv[$k]) }
    if ($KeepFiles) { Write-Host "Fichiers conserves: $work" } else { Remove-OwnedWorkDir }
}

Write-Host "`n==== $($script:Pass) reussis, $($script:Fail) echoues" -ForegroundColor $(if ($script:Fail -eq 0) { 'Green' } else { 'Red' })
foreach ($f in $failures) { Write-Host "  - $f" -ForegroundColor Red }
exit ([int]($script:Fail -gt 0))
