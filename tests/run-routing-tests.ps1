#requires -Version 5.1
<#
.SYNOPSIS
    Measures which Skills git-agent really loads, with real Claude Code runs.

.DESCRIPTION
    For each scenario of tests/skill-routing/scenarios.json the script runs
        claude -p --agent git-agent --output-format stream-json --verbose --max-turns N <prompt>
    inside a throw-away workspace (copy of <AgentRoot>\.claude + a small Git
    repository) and reads the event stream:
      - system/init  : Skills discovered by Claude Code (precondition)
      - assistant    : tool_use blocks named "Skill" (or Read of a SKILL.md)
      - result       : total_cost_usd, duration_ms, num_turns, usage / modelUsage
    It then grades each scenario (reussi / partiel / echoue / ambigu-ok /
    ambigu-ko / non execute) and writes a JSON + Markdown report.

    Costs real API usage. Use -DryRun first and -Ids to run a subset.
    Budget: every run is capped by -MaxBudgetUsd (per scenario, passed to
    claude --max-budget-usd, default 0.5) and by -MaxTotalUsd (whole run). A full
    run (no -Ids) refuses to start without an explicit -MaxTotalUsd; for a subset
    it defaults to MaxBudgetUsd x number of scenarios. The run stops cleanly before
    a scenario that could exceed the total; the remaining ones are reported as
    'non execute'.
    Nothing in the project is modified except the results folder. Reports are
    anonymised (user profile, temp folder, agent root and workspace paths replaced
    by placeholders). The workspace lives in a uniquely named folder under
    $env:TEMP with an ownership marker and is the only folder this script deletes.

    -Environment isolated adds '--setting-sources project,local --strict-mcp-config':
    user settings (and the plugins they enable) and MCP servers are not loaded.
    Built-in Claude Code skills remain; the number of Skills actually offered is
    measured and reported (skillsDiscovered), not assumed.

    Comparing versions: copy a version of the agent somewhere (folder containing
    .claude\), run with -AgentRoot <that folder> -Label v1, then run the current
    version with -Label v2 -Compare <v1 results json>.

.EXAMPLE
    powershell -NoProfile -ExecutionPolicy Bypass -File tests\run-routing-tests.ps1 -DryRun
    powershell -NoProfile -ExecutionPolicy Bypass -File tests\run-routing-tests.ps1 -Ids F01,C04,M01
    powershell -NoProfile -ExecutionPolicy Bypass -File tests\run-routing-tests.ps1 -Ids F01,C04,M01 -Environment isolated
    powershell -NoProfile -ExecutionPolicy Bypass -File tests\run-routing-tests.ps1 -MaxTotalUsd 12 -Label full
    powershell -NoProfile -ExecutionPolicy Bypass -File tests\run-routing-tests.ps1 -ReportFrom tests\skill-routing\results\current-20261220-101500.json
#>
param(
    [string]$ScenarioFile = (Join-Path $PSScriptRoot 'skill-routing\scenarios.json'),
    [string]$AgentRoot = (Split-Path -Parent $PSScriptRoot),
    [string]$Label = 'current',
    [string[]]$Ids,
    [string]$Model,
    [int]$MaxTurns = 4,
    [double]$MaxBudgetUsd = 0.5,
    [double]$MaxTotalUsd = 0,
    [ValidateSet('normal', 'isolated')][string]$Environment = 'normal',
    [string]$OutDir = (Join-Path $PSScriptRoot 'skill-routing\results'),
    [string]$Compare,
    [string]$ReportFrom,
    [switch]$Regrade,
    [switch]$DryRun,
    [switch]$KeepWorkspace
)

$ErrorActionPreference = 'Stop'
$SkillNames = @('git-fundamentals', 'git-conflicts', 'git-integration', 'git-analysis', 'git-recovery')

# ------------------------------------------------------------------ helpers

function Get-SetKey([object[]]$Items) { (@($Items | Where-Object { $_ } | Sort-Object -Unique) -join ',') }

function Read-Scenarios {
    $doc = [IO.File]::ReadAllText($ScenarioFile, [Text.Encoding]::UTF8) | ConvertFrom-Json
    $list = @($doc.scenarios)
    $seen = @{}
    foreach ($s in $list) {
        if ($seen.ContainsKey($s.id)) { throw "Identifiant de scenario duplique: $($s.id)" }
        $seen[$s.id] = $true
        if ($s.prompt -match '["&|<>^%]') { throw "Scenario $($s.id): le prompt contient un caractere interdit (guillemet double, & | < > ^ %)" }
        foreach ($k in 'expected', 'forbidden', 'optional') {
            foreach ($n in @(Get-Prop $s $k)) { if ($n -and $SkillNames -notcontains $n) { throw "Scenario $($s.id): Skill inconnu '$n' dans $k" } }
        }
        # acceptable = list of alternatives, each a list of Skills ([] = no Skill)
        foreach ($alt in @(Get-Prop $s 'acceptable' | Where-Object { $null -ne $_ })) {
            if ($alt -is [string]) { throw "Scenario $($s.id): 'acceptable' doit etre une liste de listes (ex. [[`"git-x`"], []]), pas '$alt'" }
            foreach ($n in @($alt)) { if ($n -and $SkillNames -notcontains $n) { throw "Scenario $($s.id): Skill inconnu '$n' dans acceptable" } }
        }
        # a forbidden Skill can never be part of an accepted answer
        $allowed = @(@($s.expected) + @(Get-Prop $s 'optional') + @(@(Get-Prop $s 'acceptable') | ForEach-Object { $_ }) | Where-Object { $_ })
        $clash = @($allowed | Where-Object { @($s.forbidden) -contains $_ } | Sort-Object -Unique)
        if ($clash.Count -gt 0) { throw "Scenario $($s.id): Skill a la fois attendu/accepte et interdit: $($clash -join ', ')" }
    }
    if ($Ids) {
        # powershell -File passes 'A,B' as one string: split it.
        $idList = @($Ids | ForEach-Object { $_ -split '[,\s]+' } | Where-Object { $_ })
        $unknown = @($idList | Where-Object { -not $seen.ContainsKey($_) })
        if ($unknown.Count -gt 0) { throw ('Identifiants inconnus: ' + ($unknown -join ', ')) }
        $list = @($list | Where-Object { $idList -contains $_.id })
    }
    return ,$list
}

function Get-Prop($Obj, [string]$Name) {
    if ($null -ne $Obj -and $Obj.PSObject.Properties[$Name]) { return $Obj.$Name }
    return $null
}

function Find-Claude {
    $cmd = Get-Command claude -ErrorAction SilentlyContinue
    if (-not $cmd) { throw 'CLI claude introuvable dans le PATH.' }
    $help = (& claude --help 2>&1 | Out-String)
    # --max-turns is accepted by Claude Code 2.1.353 but not listed in --help: not checked here
    # (an unknown option makes claude exit immediately with 'unknown option', reported as non execute).
    $required = @('--print', '--agent', '--output-format', '--verbose', '--no-session-persistence', '--max-budget-usd')
    if ($Environment -eq 'isolated') { $required += @('--setting-sources', '--strict-mcp-config') }
    if ($Model) { $required += '--model' }
    $missing = @($required | Where-Object { $help -notmatch [regex]::Escape($_) })
    if ($missing.Count -gt 0) { throw ("Options absentes de 'claude --help' (version incompatible): " + ($missing -join ', ')) }
    $version = (& claude --version 2>&1 | Out-String).Trim()
    return $version
}

# ------------------------------------------------------- owned temp workspace

$script:WsBase = [IO.Path]::GetFullPath($env:TEMP).TrimEnd('\')
$script:RunId = [guid]::NewGuid().ToString('N')
$script:Ws = Join-Path $script:WsBase "git-agent-routing-$($script:RunId)"
$script:Marker = Join-Path $script:Ws '.git-agent-test-owner'

function New-Workspace {
    New-Item -ItemType Directory -Path $script:Ws -ErrorAction Stop | Out-Null
    [IO.File]::WriteAllText($script:Marker, $script:RunId)
    $src = Join-Path $AgentRoot '.claude'
    if (-not (Test-Path -LiteralPath (Join-Path $src 'agents\git-agent.md'))) { throw "Pas d'agent dans $src" }
    Copy-Item -LiteralPath $src -Destination (Join-Path $script:Ws '.claude') -Recurse
    $cfg = Join-Path $script:Ws 'gitconfig'
    [IO.File]::WriteAllText($cfg, "[user]`n`tname = Routing Test`n`temail = test@example.invalid`n[init]`n`tdefaultBranch = main`n")
    $env:GIT_CONFIG_NOSYSTEM = '1'; $env:GIT_CONFIG_GLOBAL = $cfg
    $old = $ErrorActionPreference; $ErrorActionPreference = 'Continue'
    Push-Location $script:Ws
    try {
        & git init -q 2>&1 | Out-Null
        # test scaffolding must not show up in the agent's git status
        $exclude = Join-Path $script:Ws '.git\info\exclude'
        [IO.File]::AppendAllText($exclude, "`n# git-agent routing test scaffolding`n/.claude/`n/.git-agent-test-owner`n/gitconfig`n")
        [IO.File]::WriteAllText((Join-Path $script:Ws 'invoice.py'), "def vat(amount):`n    return amount * 0.2`n")
        & git add invoice.py 2>&1 | Out-Null; & git commit -q -m 'init invoice' 2>&1 | Out-Null
        & git switch -q -c develop 2>&1 | Out-Null
        [IO.File]::WriteAllText((Join-Path $script:Ws 'invoice.py'), "def vat(amount, rate=0.2):`n    return amount * rate`n")
        & git commit -q -am 'vat rate parameter' 2>&1 | Out-Null
        & git switch -q -c feature/api main 2>&1 | Out-Null
        [IO.File]::WriteAllText((Join-Path $script:Ws 'api.py'), "from invoice import vat`n")
        & git add api.py 2>&1 | Out-Null; & git commit -q -m 'api uses vat' 2>&1 | Out-Null
        & git switch -q main 2>&1 | Out-Null
        # a real regression on main, so that 'find the guilty commit then revert it' has an answer
        [IO.File]::WriteAllText((Join-Path $script:Ws 'discount.py'), "def discount(total):`n    return total * 0.9 if total > 100 else total`n")
        & git add discount.py 2>&1 | Out-Null; & git commit -q -m 'add 10% discount above 100' 2>&1 | Out-Null
        [IO.File]::WriteAllText((Join-Path $script:Ws 'discount.py'), "def discount(total):`n    return total * 0.9 if total > 1000 else total`n")
        & git commit -q -am 'tune discount threshold' 2>&1 | Out-Null
        [IO.File]::WriteAllText((Join-Path $script:Ws 'README.md'), "Invoices and discounts.`n")
        & git add README.md 2>&1 | Out-Null; & git commit -q -m 'docs: readme' 2>&1 | Out-Null
    } finally { Pop-Location; $ErrorActionPreference = $old }
}

function Remove-Workspace {
    if (-not (Test-Path -LiteralPath $script:Ws)) { return }
    $full = [IO.Path]::GetFullPath($script:Ws).TrimEnd('\')
    $ok = ((Split-Path -Parent $full) -eq $script:WsBase) -and ((Split-Path -Leaf $full) -eq "git-agent-routing-$($script:RunId)") -and
          (Test-Path -LiteralPath $script:Marker) -and ([IO.File]::ReadAllText($script:Marker) -eq $script:RunId)
    if ($ok) { Remove-Item -LiteralPath $full -Recurse -Force } else { Write-Host "Workspace NON supprime (propriete non verifiee): $full" -ForegroundColor Yellow }
}

# ------------------------------------------------------------- run + parse

function Get-ClaudeArgs($Scenario) {
    $turns = if (Get-Prop $Scenario 'maxTurns') { [int]$Scenario.maxTurns } else { $MaxTurns }
    $a = @('-p', '--agent', 'git-agent', '--output-format', 'stream-json', '--verbose', '--max-turns', "$turns", '--no-session-persistence')
    if ($Model) { $a += @('--model', $Model) }
    $a += @('--max-budget-usd', ([string]$MaxBudgetUsd).Replace(',', '.'))
    if ($Environment -eq 'isolated') { $a += @('--setting-sources', 'project,local', '--strict-mcp-config') }
    $a += $Scenario.prompt
    return ,$a
}

function Get-SkillFromToolUse($Block) {
    $name = [string](Get-Prop $Block 'name')
    $inp = Get-Prop $Block 'input'
    if ($name -eq 'Skill') {
        foreach ($field in 'skill', 'name', 'command') {
            $val = [string](Get-Prop $inp $field)
            foreach ($s in $SkillNames) { if ($val -match "(^|[:/])$([regex]::Escape($s))$") { return $s } }
        }
        $raw = ($inp | ConvertTo-Json -Compress -Depth 5)
        foreach ($s in $SkillNames) { if ($raw -match [regex]::Escape($s)) { return $s } }
        return 'Skill:?'
    }
    if ($name -eq 'Read') {
        $fp = [string](Get-Prop $inp 'file_path')
        if ($fp -match 'skills[\\/](git-[a-z]+)[\\/]SKILL\.md') { return $Matches[1] }
    }
    return $null
}

function Invoke-Scenario($Scenario) {
    $argList = Get-ClaudeArgs $Scenario
    $rec = [ordered]@{
        id = $Scenario.id; category = $Scenario.category; difficulty = $Scenario.difficulty; prompt = $Scenario.prompt
        expected = @($Scenario.expected); optional = @(@(Get-Prop $Scenario 'optional') | Where-Object { $null -ne $_ }); forbidden = @($Scenario.forbidden)
        # keep empty arrays ([[]] = no Skill is acceptable), drop the $null of a missing field
        acceptable = @(@(Get-Prop $Scenario 'acceptable') | Where-Object { $null -ne $_ }); loaded = @(); refsRead = @(); toolCalls = 0; skillsDiscovered = @()
        costUsd = $null; durationMs = $null; turns = $null; subtype = $null; tokens = $null; resultText = $null; truncated = $false; error = $null; status = $null
    }
    $old = $ErrorActionPreference; $ErrorActionPreference = 'Continue'
    $prevEnc = [Console]::OutputEncoding
    [Console]::OutputEncoding = New-Object System.Text.UTF8Encoding($false)
    Push-Location $script:Ws
    try { $lines = @(& claude @argList 2>&1 | ForEach-Object { "$_" }) }
    finally { Pop-Location; [Console]::OutputEncoding = $prevEnc; $ErrorActionPreference = $old }

    $loaded = New-Object System.Collections.Generic.List[string]
    $refs = New-Object System.Collections.Generic.List[string]
    $result = $null
    foreach ($l in $lines) {
        if (-not $l.StartsWith('{')) { continue }
        try { $ev = $l | ConvertFrom-Json } catch { continue }
        $type = [string](Get-Prop $ev 'type')
        if ($type -eq 'system' -and (Get-Prop $ev 'subtype') -eq 'init') { $rec.skillsDiscovered = @(Get-Prop $ev 'skills') }
        elseif ($type -eq 'assistant') {
            foreach ($b in @(Get-Prop (Get-Prop $ev 'message') 'content')) {
                if ((Get-Prop $b 'type') -ne 'tool_use') { continue }
                $rec.toolCalls++
                $s = Get-SkillFromToolUse $b
                if ($s -and -not $loaded.Contains($s)) { $loaded.Add($s) }
                # complementary Skill files (reference-avancee.md, ...) read on demand
                if ((Get-Prop $b 'name') -eq 'Read') {
                    $fp = [string](Get-Prop (Get-Prop $b 'input') 'file_path')
                    if ($fp -match 'skills[\\/](git-[a-z]+)[\\/]([^\\/]+\.md)$' -and $Matches[2] -ne 'SKILL.md') {
                        $ref = "$($Matches[1])/$($Matches[2])"
                        if (-not $refs.Contains($ref)) { $refs.Add($ref) }
                    }
                }
            }
        }
        elseif ($type -eq 'result') { $result = $ev }
    }
    $rec.loaded = $loaded.ToArray()
    $rec.refsRead = $refs.ToArray()
    if ($null -eq $result) {
        $rec.error = 'aucun message result (sortie: ' + ((@($lines) | Select-Object -Last 3) -join ' / ') + ')'
        return [pscustomobject]$rec
    }
    $rec.costUsd = Get-Prop $result 'total_cost_usd'
    $rec.durationMs = Get-Prop $result 'duration_ms'
    $rec.turns = Get-Prop $result 'num_turns'
    $rec.subtype = Get-Prop $result 'subtype'
    $rec.tokens = Get-TokenSummary $result
    $text = [string](Get-Prop $result 'result')
    if ($text.Length -gt 300) { $text = $text.Substring(0, 300) + '...' }
    $rec.resultText = $text
    $tokTotal = $rec.tokens.input + $rec.tokens.output + $rec.tokens.cacheRead + $rec.tokens.cacheCreation
    if ((Get-Prop $result 'is_error') -eq $true) {
        # error_max_turns / budget cap: the run was cut after its first turns; the Skills already chosen
        # are real observations, so routing is still graded (flagged 'truncated'). Other errors: not executed.
        # (the exact subtype name of a budget cut is not documented: matched loosely)
        if ($rec.subtype -eq 'error_max_turns' -or $rec.subtype -like 'error_max_budget*') { $rec.truncated = $true }
        else { $rec.error = "result is_error ($($rec.subtype)): $text"; return [pscustomobject]$rec }
    }
    if ($tokTotal -eq 0 -and -not $rec.costUsd) { $rec.error = "aucun appel au modele (cout et tokens nuls: limite d'usage, authentification ?): $text"; return [pscustomobject]$rec }
    $missingSkills = @($SkillNames | Where-Object { (@($rec.skillsDiscovered) -join ' ') -notmatch [regex]::Escape($_) })
    if ($missingSkills.Count -gt 0) { $rec.error = 'Skills non decouverts par Claude Code: ' + ($missingSkills -join ', ') }
    return [pscustomobject]$rec
}

function Get-TokenSummary($Result) {
    # Field names of usage/modelUsage are not fully documented: classify by name.
    $sum = [ordered]@{ input = 0; output = 0; cacheRead = 0; cacheCreation = 0; source = $null }
    $sources = @()
    $mu = Get-Prop $Result 'modelUsage'
    if ($mu) { foreach ($p in $mu.PSObject.Properties) { $sources += $p.Value }; $sum.source = 'modelUsage' }
    elseif (Get-Prop $Result 'usage') { $sources += $Result.usage; $sum.source = 'usage' }
    foreach ($src in $sources) {
        foreach ($p in $src.PSObject.Properties) {
            if ($p.Value -isnot [int] -and $p.Value -isnot [long] -and $p.Value -isnot [double] -and $p.Value -isnot [decimal]) { continue }
            # only token counters: modelUsage also holds limits such as maxOutputTokens / contextWindow
            $n = $p.Name -replace '_', ''
            if ($n -match '(?i)^cachereadinputtokens$') { $sum.cacheRead += $p.Value }
            elseif ($n -match '(?i)^cachecreationinputtokens$') { $sum.cacheCreation += $p.Value }
            elseif ($n -match '(?i)^inputtokens$') { $sum.input += $p.Value }
            elseif ($n -match '(?i)^outputtokens$') { $sum.output += $p.Value }
        }
    }
    return [pscustomobject]$sum
}

# ---------------------------------------------------------------- grading

function Set-Grade($r) {
    if ($r.error) { $r.status = 'non execute'; return }
    if ($r.truncated -and @($r.loaded).Count -eq 0 -and @($r.expected).Count -gt 0) {
        # cut before any Skill was chosen: no routing decision was observed
        $r.status = 'non execute'; $r.error = 'error_max_turns avant tout chargement de Skill'; return
    }
    $loaded = @($r.loaded | Where-Object { $_ -ne 'Skill:?' })
    $optional = @($r.optional)
    $core = @($loaded | Where-Object { $optional -notcontains $_ })
    $exp = @($r.expected)
    $r | Add-Member -Force NoteProperty missing @($exp | Where-Object { $loaded -notcontains $_ })
    $r | Add-Member -Force NoteProperty extra @($core | Where-Object { $exp -notcontains $_ })
    $r | Add-Member -Force NoteProperty forbiddenHit @($loaded | Where-Object { @($r.forbidden) -contains $_ })
    # a forbidden Skill always invalidates the scenario, whatever the alternatives say
    if (@($r.forbiddenHit).Count -gt 0) { $r.status = $(if ($r.category -eq 'ambiguous') { 'ambigu-ko' } else { 'echoue' }); return }
    $matchExpected = (Get-SetKey $core) -eq (Get-SetKey $exp)
    $matchAlt = $false
    foreach ($alt in @($r.acceptable)) { if ((Get-SetKey $core) -eq (Get-SetKey @($alt))) { $matchAlt = $true } }
    # an accepted answer has no forgotten or useless Skill, even if it differs from 'expected'
    if ($matchExpected -or $matchAlt) {
        $r | Add-Member -Force NoteProperty missing @()
        $r | Add-Member -Force NoteProperty extra @()
    }
    if ($r.category -eq 'ambiguous') { $r.status = $(if ($matchExpected -or $matchAlt) { 'ambigu-ok' } else { 'ambigu-ko' }); return }
    if ($matchExpected) { $r.status = 'reussi'; return }
    if ($matchAlt) { $r.status = 'reussi (alternative)'; return }
    $hit = @($exp | Where-Object { $loaded -contains $_ }).Count
    $r.status = $(if ($exp.Count -gt 0 -and $hit -gt 0) { 'partiel' } else { 'echoue' })
}

# ---------------------------------------------------------------- reporting

function Get-SkillSizes {
    $h = [ordered]@{}
    foreach ($s in $SkillNames) {
        $p = Join-Path $AgentRoot ".claude\skills\$s\SKILL.md"
        if (Test-Path $p) { $h[$s] = [int]([IO.File]::ReadAllText($p, [Text.Encoding]::UTF8).Length / 4) }
    }
    return $h
}

function Format-Report($Run, $Previous) {
    $rs = @($Run.results)
    $exec = @($rs | Where-Object { $_.status -ne 'non execute' })
    $count = { param($st) @($rs | Where-Object { $_.status -eq $st }).Count }
    $ok = (& $count 'reussi') + (& $count 'reussi (alternative)')
    $nonAmb = @($exec | Where-Object { $_.category -ne 'ambiguous' }).Count
    $rate = if ($nonAmb -gt 0) { [math]::Round(100 * $ok / $nonAmb, 1) } else { 0 }
    # extra/missing only count against runs that were not accepted (an accepted alternative is not a forgotten Skill)
    $graded = @($exec | Where-Object { $_.status -in @('partiel', 'echoue', 'ambigu-ko') })
    $extra = (@($graded | ForEach-Object { @($_.extra).Count }) | Measure-Object -Sum).Sum
    $missing = (@($graded | ForEach-Object { @($_.missing).Count }) | Measure-Object -Sum).Sum
    $multi = @($exec | Where-Object { @($_.loaded).Count -gt 1 -and @($_.expected).Count -le 1 }).Count
    $cost = (@($exec | Where-Object { $_.costUsd } | ForEach-Object { [double]$_.costUsd }) | Measure-Object -Sum).Sum
    $dur = (@($exec | Where-Object { $_.durationMs } | ForEach-Object { [double]$_.durationMs }) | Measure-Object -Average).Average
    $tin = (@($exec | Where-Object { $_.tokens } | ForEach-Object { $_.tokens.input + $_.tokens.cacheRead + $_.tokens.cacheCreation }) | Measure-Object -Sum).Sum
    $tout = (@($exec | Where-Object { $_.tokens } | ForEach-Object { $_.tokens.output }) | Measure-Object -Sum).Sum

    $sb = New-Object System.Text.StringBuilder
    $w = { param($t) [void]$sb.AppendLine($t) }
    & $w "# Rapport de routage des Skills - $($Run.label)"
    & $w ''
    & $w "Date : $($Run.date) | Claude Code : $($Run.claudeVersion) | Modele : $($Run.model) | Agent : $($Run.agentRoot)"
    $envName = if ($Run.PSObject.Properties['environment'] -and $Run.environment) { $Run.environment } else { 'normal' }
    $disc = @($rs | Where-Object { @($_.skillsDiscovered).Count -gt 0 } | Select-Object -First 1)
    $discText = if ($disc.Count -gt 0) { "$(@($disc[0].skillsDiscovered).Count) Skills proposes au modele" } else { 'Skills proposes : inconnu' }
    $budgetText = if ($Run.PSObject.Properties['maxTotalUsd'] -and $Run.maxTotalUsd) { (" | Budget : {0} USD par scenario, {1} USD au total" -f $Run.maxBudgetUsd, $Run.maxTotalUsd) } else { '' }
    & $w "Environnement : $envName ($discText)$budgetText"
    & $w ''
    & $w '| Indicateur | Valeur |'
    & $w '|---|---|'
    & $w "| Scenarios | $($rs.Count) (executes : $($exec.Count), non executes : $(& $count 'non execute'), tronques par --max-turns : $(@($rs | Where-Object { $_.truncated }).Count)) |"
    & $w "| Selections correctes (hors ambigus) | $ok / $nonAmb ($rate %) |"
    & $w "| Partielles / incorrectes | $(& $count 'partiel') / $(& $count 'echoue') |"
    & $w "| Ambigus acceptables / non acceptables | $(& $count 'ambigu-ok') / $(& $count 'ambigu-ko') |"
    & $w "| Skills inutiles (total) | $extra |"
    & $w "| Skills oublies (total) | $missing |"
    & $w "| Chargements multiples non requis | $multi |"
    & $w "| Tokens entree (y c. cache) / sortie | $tin / $tout |"
    & $w ("| Cout estime total (total_cost_usd) | {0:N4} USD |" -f $cost)
    & $w ("| Duree moyenne | {0:N0} ms |" -f $dur)
    & $w ''
    & $w '## Detail'
    & $w ''
    & $w '| Id | Cat. | Statut | Attendu | Charge | Inutiles | Oublies | Interdits | Ref. lues | Tours | Tokens in/out | Cout | ms |'
    & $w '|---|---|---|---|---|---|---|---|---|---|---|---|---|'
    foreach ($r in $rs) {
        $tk = if ($r.tokens) { "$($r.tokens.input + $r.tokens.cacheRead + $r.tokens.cacheCreation)/$($r.tokens.output)" } else { '-' }
        $refsTxt = if ($r.PSObject.Properties['refsRead']) { (@($r.refsRead) -join ', ') } else { '' }
        & $w ("| {0} | {1} | {2} | {3} | {4} | {5} | {6} | {7} | {8} | {9} | {10} | {11} | {12} |" -f $r.id, $r.category, $(if ($r.truncated) { "$($r.status) (tronque)" } else { $r.status }), ((@($r.expected) -join ', ') -replace '^$', '(aucun)'), ((@($r.loaded) -join ' > ') -replace '^$', '(aucun)'), (@($r.extra) -join ', '), (@($r.missing) -join ', '), (@($r.forbiddenHit) -join ', '), $refsTxt, $r.turns, $tk, $(if ($null -ne $r.costUsd) { '{0:N4}' -f [double]$r.costUsd } else { '-' }), $r.durationMs)
    }
    $bad = @($rs | Where-Object { $_.status -in @('partiel', 'echoue', 'ambigu-ko', 'non execute') })
    if ($bad.Count -gt 0) {
        & $w ''
        & $w '## Mauvais routages et erreurs'
        foreach ($r in $bad) {
            $detail = if ($r.error) { $r.error } else { "charge [$(@($r.loaded) -join ', ')] au lieu de [$(@($r.expected) -join ', ')]" }
            & $w "- **$($r.id)** ($($r.status)) : $($r.prompt) -> $detail"
        }
    }
    & $w ''
    & $w '## Recommandations automatiques'
    $any = $false
    foreach ($s in $SkillNames) {
        $over = @($graded | Where-Object { @($_.extra) -contains $s } | ForEach-Object { $_.id })
        $under = @($graded | Where-Object { @($_.missing) -contains $s } | ForEach-Object { $_.id })
        if ($over.Count -gt 0) { $any = $true; & $w "- ``$s`` charge inutilement ($($over -join ', ')) : preciser les cas 'Ne pas charger' de sa description ou la regle de routage de l'agent." }
        if ($under.Count -gt 0) { $any = $true; & $w "- ``$s`` oublie ($($under -join ', ')) : rendre ses declencheurs plus explicites dans sa description." }
    }
    if (-not $any) { & $w '- Aucune.' }
    & $w ''
    & $w '## Taille des Skills (estimation statique : caracteres / 4, PAS une mesure)'
    foreach ($k in $Run.skillSizes.PSObject.Properties) { & $w "- $($k.Name) : ~$($k.Value) tokens" }
    if ($Previous) {
        & $w ''
        & $w "## Comparaison avec $($Previous.label) ($($Previous.date))"
        $prevById = @{}; foreach ($p in @($Previous.results)) { $prevById[$p.id] = $p }
        # compare only scenarios executed in both runs
        $pairs = @($exec | Where-Object { $prevById.ContainsKey($_.id) -and $prevById[$_.id].status -ne 'non execute' } | ForEach-Object { , @($prevById[$_.id], $_) })
        $sumOf = { param($items, $f) (@($items | ForEach-Object { & $f $_ }) | Measure-Object -Sum).Sum }
        $tokIn = { param($x) if ($x.tokens) { [double]($x.tokens.input + $x.tokens.cacheRead + $x.tokens.cacheCreation) } else { 0 } }
        $tokOut = { param($x) if ($x.tokens) { [double]$x.tokens.output } else { 0 } }
        $before = @($pairs | ForEach-Object { $_[0] }); $after = @($pairs | ForEach-Object { $_[1] })
        $n = [math]::Max(1, $pairs.Count)
        & $w ("- Scenarios executes dans les deux : {0} | reussis (y c. alternatives et ambigu-ok) : {1} -> {2}" -f $pairs.Count, @($before | Where-Object { $_.status -like 'reussi*' -or $_.status -eq 'ambigu-ok' }).Count, @($after | Where-Object { $_.status -like 'reussi*' -or $_.status -eq 'ambigu-ok' }).Count)
        & $w ("- Moyenne par scenario : cout {0:N4} -> {1:N4} USD | tokens entree {2:N0} -> {3:N0} | sortie {4:N0} -> {5:N0} | duree {6:N0} -> {7:N0} ms" -f ((& $sumOf $before { param($x) [double]$x.costUsd }) / $n), ((& $sumOf $after { param($x) [double]$x.costUsd }) / $n), ((& $sumOf $before $tokIn) / $n), ((& $sumOf $after $tokIn) / $n), ((& $sumOf $before $tokOut) / $n), ((& $sumOf $after $tokOut) / $n), ((& $sumOf $before { param($x) [double]$x.durationMs }) / $n), ((& $sumOf $after { param($x) [double]$x.durationMs }) / $n))
        & $w ''
        & $w '| Id | Avant | Apres | Charge avant | Charge apres | Tokens in avant | Tokens in apres | Cout avant | Cout apres | ms avant | ms apres |'
        & $w '|---|---|---|---|---|---|---|---|---|---|---|'
        foreach ($pr in $pairs) {
            $p = $pr[0]; $r = $pr[1]
            & $w ("| {0} | {1} | {2} | {3} | {4} | {5:N0} | {6:N0} | {7:N4} | {8:N4} | {9} | {10} |" -f $r.id, $p.status, $r.status, (@($p.loaded) -join ' > '), (@($r.loaded) -join ' > '), (& $tokIn $p), (& $tokIn $r), [double]$p.costUsd, [double]$r.costUsd, $p.durationMs, $r.durationMs)
        }
        & $w ''
        & $w 'Les ecarts entre deux executions incluent la variabilite du modele et du cache (un scenario tronque par --max-turns consomme moins) : comparer sur plusieurs executions avant de conclure.'
    }
    return $sb.ToString()
}

# ------------------------------------------------------------ anonymisation

function Hide-PersonalPath([string]$Text) {
    # Reports may be shared: replace machine-specific paths and the user name by placeholders,
    # in raw, JSON-escaped (\\) and forward-slash forms. Most specific first.
    $map = @(
        @($script:Ws, '<workspace>'),
        @([IO.Path]::GetFullPath($env:TEMP).TrimEnd('\'), '<temp>'),
        @([IO.Path]::GetFullPath($AgentRoot).TrimEnd('\'), '<agent-root>'),
        @($env:USERPROFILE, '<user-home>')
    )
    foreach ($pair in $map) {
        $value = [string]$pair[0]
        if (-not $value) { continue }
        foreach ($v in @($value, $value.Replace('\', '\\'), $value.Replace('\', '/')) | Sort-Object -Unique) {
            $Text = [regex]::Replace($Text, [regex]::Escape($v), $pair[1], 'IgnoreCase')
        }
    }
    if ($env:USERNAME) { $Text = [regex]::Replace($Text, '(?i)\b' + [regex]::Escape($env:USERNAME) + '\b', '<user>') }
    return $Text
}

function Write-Report([string]$Path, [string]$Text) {
    [IO.File]::WriteAllText($Path, (Hide-PersonalPath $Text), (New-Object System.Text.UTF8Encoding($false)))
}

# ---------------------------------------------------------------- main

if ($ReportFrom) {
    $run = [IO.File]::ReadAllText($ReportFrom, [Text.Encoding]::UTF8) | ConvertFrom-Json
    if ($Regrade) {
        # Re-apply the current grading rules to recorded observations (no new Claude call).
        # expectations come from the current scenarios.json; observations (loaded, tokens, cost) stay as recorded
        $byId = @{}; foreach ($s in (Read-Scenarios)) { $byId[$s.id] = $s }
        foreach ($r in @($run.results)) {
            if (-not $r.PSObject.Properties['truncated']) { $r | Add-Member NoteProperty truncated $false }
            $s = $byId[$r.id]
            if (-not $s) { Write-Host "Scenario $($r.id) absent de scenarios.json: note non recalculee" -ForegroundColor Yellow; continue }
            if ($s) {
                $r.expected = @($s.expected); $r.forbidden = @($s.forbidden)
                $r.optional = @(@(Get-Prop $s 'optional') | Where-Object { $null -ne $_ })
                $r.acceptable = @(@(Get-Prop $s 'acceptable') | Where-Object { $null -ne $_ })
            }
            if ([string]$r.error -like 'result is_error (error_max_turns)*' -or [string]$r.error -eq 'error_max_turns avant tout chargement de Skill') { $r.error = $null; $r.truncated = $true }
            Set-Grade $r
        }
        $out = [IO.Path]::ChangeExtension($ReportFrom, $null).TrimEnd('.') + '-regraded'
        Write-Report "$out.json" ($run | ConvertTo-Json -Depth 8)
        $prev = if ($Compare) { [IO.File]::ReadAllText($Compare, [Text.Encoding]::UTF8) | ConvertFrom-Json } else { $null }
        Write-Report "$out.md" (Format-Report ($run | ConvertTo-Json -Depth 8 | ConvertFrom-Json) $prev)
        Write-Host "Renote : $out.json / $out.md"
        return
    }
    $prev = if ($Compare) { [IO.File]::ReadAllText($Compare, [Text.Encoding]::UTF8) | ConvertFrom-Json } else { $null }
    Hide-PersonalPath (Format-Report $run $prev)
    return
}

$scenarios = Read-Scenarios
if ($MaxBudgetUsd -le 0) { throw '-MaxBudgetUsd doit etre > 0 : chaque scenario est plafonne par claude --max-budget-usd.' }
if ($MaxTotalUsd -le 0) {
    if (-not $Ids -and -not $DryRun) { throw "Execution complete ($($scenarios.Count) scenarios) : indiquer un budget total explicite avec -MaxTotalUsd (ex. -MaxTotalUsd 12). Le pire cas est $($scenarios.Count) x $MaxBudgetUsd USD." }
    $MaxTotalUsd = [math]::Round($MaxBudgetUsd * $scenarios.Count, 2)
}
Write-Host "Scenarios selectionnes : $($scenarios.Count) | environnement : $Environment"
Write-Host ("Budget maximal : {0} USD par scenario, {1} USD au total (arret avant tout scenario qui pourrait depasser le total)" -f $MaxBudgetUsd, $MaxTotalUsd) -ForegroundColor Yellow
if ($DryRun) {
    foreach ($s in $scenarios) { Write-Host ("[{0}] claude {1}" -f $s.id, ((Get-ClaudeArgs $s) -join ' ')) }
    Write-Host 'DryRun : aucun appel a Claude Code.'
    return
}

$version = Find-Claude
$savedEnv = @{}; foreach ($v in 'GIT_CONFIG_NOSYSTEM', 'GIT_CONFIG_GLOBAL') { $savedEnv[$v] = [Environment]::GetEnvironmentVariable($v) }
$results = New-Object System.Collections.Generic.List[object]
$spent = 0.0
$stopped = $null
try {
    New-Workspace
    foreach ($s in $scenarios) {
        if (-not $stopped -and ($spent + $MaxBudgetUsd) -gt $MaxTotalUsd) {
            $stopped = ("budget total atteint : {0:N4} USD depenses, le scenario suivant pourrait couter jusqu'a {1} USD (total autorise {2} USD)" -f $spent, $MaxBudgetUsd, $MaxTotalUsd)
            Write-Host "ARRET : $stopped" -ForegroundColor Yellow
        }
        if ($stopped) {
            $r = [pscustomobject]@{ id = $s.id; category = $s.category; prompt = $s.prompt; expected = @($s.expected); optional = @(); forbidden = @($s.forbidden); acceptable = @(); loaded = @(); error = "non lance ($stopped)"; status = $null }
            Set-Grade $r; $results.Add($r); continue
        }
        Write-Host -NoNewline ("[{0}] {1} ... " -f $s.id, $s.prompt)
        try { $r = Invoke-Scenario $s } catch { $r = [pscustomobject]@{ id = $s.id; category = $s.category; prompt = $s.prompt; expected = @($s.expected); loaded = @(); error = $_.Exception.Message; status = $null } }
        if (-not $r.PSObject.Properties['optional']) { $r | Add-Member NoteProperty optional @(); $r | Add-Member NoteProperty forbidden @(); $r | Add-Member NoteProperty acceptable @() }
        if ($r.PSObject.Properties['costUsd'] -and $r.costUsd) { $spent += [double]$r.costUsd }
        Set-Grade $r
        Write-Host ("{0} [{1}] ({2:N4} USD, cumul {3:N4})" -f $r.status, (@($r.loaded) -join ' > '), $(if ($r.PSObject.Properties['costUsd'] -and $r.costUsd) { [double]$r.costUsd } else { 0 }), $spent)
        $results.Add($r)
    }
} finally {
    foreach ($k in $savedEnv.Keys) { [Environment]::SetEnvironmentVariable($k, $savedEnv[$k]) }
    if ($KeepWorkspace) { Write-Host "Workspace conserve : $($script:Ws)" } else { Remove-Workspace }
}

$run = [pscustomobject]@{
    label = $Label; date = (Get-Date -Format 's'); claudeVersion = $version; model = $(if ($Model) { $Model } else { '(defaut)' })
    environment = $Environment; agentRoot = $AgentRoot; maxTurns = $MaxTurns; maxBudgetUsd = $MaxBudgetUsd; maxTotalUsd = $MaxTotalUsd
    spentUsd = [math]::Round($spent, 4); stoppedOnBudget = [bool]$stopped
    skillSizes = [pscustomobject](Get-SkillSizes); results = $results.ToArray()
}
if (-not (Test-Path $OutDir)) { New-Item -ItemType Directory $OutDir | Out-Null }
$stamp = Get-Date -Format 'yyyyMMdd-HHmmss'
$jsonPath = Join-Path $OutDir "$Label-$stamp.json"
$mdPath = Join-Path $OutDir "$Label-$stamp.md"
Write-Report $jsonPath ($run | ConvertTo-Json -Depth 8)
$prev = if ($Compare) { [IO.File]::ReadAllText($Compare, [Text.Encoding]::UTF8) | ConvertFrom-Json } else { $null }
Write-Report $mdPath (Format-Report ($run | ConvertTo-Json -Depth 8 | ConvertFrom-Json) $prev)
Write-Host ("`nDepense estimee : {0:N4} USD sur {1} USD autorises{2}" -f $spent, $MaxTotalUsd, $(if ($stopped) { ' (arrete sur budget)' } else { '' }))
Write-Host "Resultats : $jsonPath`nRapport   : $mdPath"
