#requires -Version 5.1
<#
.SYNOPSIS
    git-agent-guard - PreToolUse hook for Claude Code (tools: Bash, PowerShell, Edit, Write).

.DESCRIPTION
    Reads the hook JSON on stdin and returns one of:
      - exit 0, no output              -> no opinion: normal Claude Code permission flow
      - JSON permissionDecision "ask"  -> the user is asked to confirm
      - JSON permissionDecision "deny" -> the call is refused (reason shown to Claude)
      - exit 2 + message on stderr     -> the call is blocked (unreadable input or
                                          internal error: fail closed)

    Bash / PowerShell: looks for git invocations (and direct writes to .git) in the
    command text and classifies each one:
      read-only               -> no decision
      object creation         -> ask   (hash-object -w, write-tree, stash create, merge-tree --write-tree...)
      reference update        -> ask   (fetch, branch, tag, update-ref...)
      index / working tree    -> ask   (add, restore, checkout, merge, rebase...)
      destructive / history   -> ask with [DANGER] or deny
      credential exposure     -> deny unless the output is redacted (remote -v, config --list...)
      file write by redirect  -> deny  (git ... > file, | Out-File, | Set-Content, | tee)
    Edit / Write: denies any path inside a .git directory (after resolving '..',
    relative paths and existing symbolic links / junctions).

    This is a heuristic text analyser, NOT a sandbox. It cannot see commands built at
    runtime (variables, Invoke-Expression, scripts run by the command, git hooks,
    programs that call git internally). By design, no switch or environment
    variable can turn it off. See docs/SECURITY.md.

    Pure ASCII on purpose: Windows PowerShell 5.1 reads BOM-less files in the ANSI
    code page.

    Optional configuration:
      GIT_AGENT_PROTECTED_BRANCHES  comma separated -like patterns of branches on which
                                    a force push / remote deletion is denied. Can only
                                    ADD protection: the default list always applies.

    Testing: dot-source the file, then call Get-GuardDecision or Get-HookResult.
#>

Set-StrictMode -Version 2.0

$script:DefaultProtected = @('main', 'master', 'develop', 'development', 'dev', 'trunk', 'stable', 'staging', 'prod', 'production', 'release*', 'hotfix*')
$script:DangerPrefix = '[DANGER] '

# ---------------------------------------------------------------- utilities

function New-Verdict {
    param([ValidateSet('none', 'ask', 'deny')][string]$Level = 'none', [string]$Reason = '')
    [pscustomobject]@{ Level = $Level; Reason = $Reason }
}

function Get-LevelRank([string]$Level) {
    switch ($Level) { 'deny' { 2 } 'ask' { 1 } default { 0 } }
}

function Split-Tokens {
    # Quote-aware tokenizer (single and double quotes); tolerates unbalanced quotes.
    param([string]$Text)
    $tokens = New-Object System.Collections.Generic.List[string]
    $sb = New-Object System.Text.StringBuilder
    $quote = [char]0
    $has = $false
    foreach ($ch in $Text.ToCharArray()) {
        if ($quote -ne [char]0) {
            if ($ch -eq $quote) { $quote = [char]0 } else { [void]$sb.Append($ch) }
            continue
        }
        if ($ch -eq "'" -or $ch -eq '"') { $quote = $ch; $has = $true; continue }
        if ([char]::IsWhiteSpace($ch)) {
            if ($has -or $sb.Length -gt 0) { $tokens.Add($sb.ToString()); [void]$sb.Clear(); $has = $false }
            continue
        }
        [void]$sb.Append($ch)
    }
    if ($has -or $sb.Length -gt 0) { $tokens.Add($sb.ToString()) }
    $out = New-Object System.Collections.Generic.List[string]
    foreach ($t in $tokens) {
        $c = $t.Trim('(', ')', '{', '}', '`', '"', "'")
        if ($c.Length -gt 0) { $out.Add($c) }
    }
    return ,$out.ToArray()
}

function Test-ShortFlag {
    # True if a short-option cluster such as -fd contains one of the characters (case-sensitive).
    param([string[]]$Tokens, [string]$Chars)
    foreach ($t in $Tokens) {
        if ($t -eq '--') { break }
        if ($t -cmatch '^-[A-Za-z]+$') {
            foreach ($c in $Chars.ToCharArray()) { if ($t.Substring(1).IndexOf($c) -ge 0) { return $true } }
        }
    }
    return $false
}

function Test-LongFlag {
    param([string[]]$Tokens, [string[]]$Names)
    foreach ($t in $Tokens) {
        if ($t -eq '--') { break }
        foreach ($n in $Names) { if ($t -eq $n -or $t.StartsWith("$n=")) { return $true } }
    }
    return $false
}

function Get-LongFlagValue {
    param([string[]]$Tokens, [string]$Name)
    for ($i = 0; $i -lt $Tokens.Count; $i++) {
        $t = $Tokens[$i]
        if ($t -eq '--') { break }
        if ($t.StartsWith("$Name=")) { return $t.Substring($Name.Length + 1) }
        if ($t -eq $Name -and ($i + 1) -lt $Tokens.Count) { return $Tokens[$i + 1] }
    }
    return $null
}

function Get-LongFlagValues {
    # Every value of a long option (--name=value or --name value), in order; '' if the value is missing.
    param([string[]]$Tokens, [string]$Name)
    $res = New-Object System.Collections.Generic.List[string]
    for ($i = 0; $i -lt $Tokens.Count; $i++) {
        $t = $Tokens[$i]
        if ($t -eq '--') { break }
        if ($t.StartsWith("$Name=")) { $res.Add($t.Substring($Name.Length + 1)) }
        elseif ($t -eq $Name) {
            if (($i + 1) -lt $Tokens.Count) { $res.Add($Tokens[$i + 1]); $i++ } else { $res.Add('') }
        }
    }
    return ,$res.ToArray()
}

function Get-Positionals {
    # Non-option arguments. $ValueOptions lists options that consume the next token.
    param([string[]]$Tokens, [string[]]$ValueOptions = @())
    $res = New-Object System.Collections.Generic.List[string]
    $afterDashDash = $false
    for ($i = 0; $i -lt $Tokens.Count; $i++) {
        $t = $Tokens[$i]
        if ($afterDashDash) { $res.Add($t); continue }
        if ($t -eq '--') { $afterDashDash = $true; continue }
        if ($t.StartsWith('-') -and $t.Length -gt 1) {
            if ($ValueOptions -ccontains $t) { $i++ }
            continue
        }
        $res.Add($t)
    }
    return ,$res.ToArray()
}

function Invoke-GitQuiet {
    # Read-only helper git call (config --get, symbolic-ref, rev-parse). Returns $null on failure.
    param([string]$Cwd, [string[]]$GitArgs)
    try {
        $all = @()
        if ($Cwd -and (Test-Path -LiteralPath $Cwd -PathType Container)) { $all += @('-C', $Cwd) }
        $all += $GitArgs
        $old = $ErrorActionPreference
        $ErrorActionPreference = 'SilentlyContinue'
        $out = & git @all 2>$null
        $code = $LASTEXITCODE
        $ErrorActionPreference = $old
        if ($code -ne 0 -or $null -eq $out) { return $null }
        return (@($out) -join "`n").Trim()
    } catch { return $null }
}

function Test-ProtectedBranch([string]$Name) {
    if (-not $Name) { return $false }
    $n = $Name.TrimStart('+') -replace '^refs/heads/', ''
    $patterns = New-Object System.Collections.Generic.List[string]
    foreach ($p in $script:DefaultProtected) { $patterns.Add($p) }
    if (-not [string]::IsNullOrWhiteSpace($env:GIT_AGENT_PROTECTED_BRANCHES)) {
        foreach ($p in ($env:GIT_AGENT_PROTECTED_BRANCHES -split ',')) { if ($p.Trim()) { $patterns.Add($p.Trim()) } }
    }
    foreach ($p in $patterns) { if ($n -like $p) { return $true } }
    return $false
}

# ------------------------------------------------------------ git classifier

# Pure reads: no object, reference, index or working-tree write (git status may
# refresh the index stat cache, which does not change its content).
$script:ReadOnlySubcommands = @(
    'status', 'log', 'show', 'diff', 'rev-parse', 'rev-list', 'merge-base', 'blame', 'annotate',
    'shortlog', 'describe', 'ls-files', 'ls-tree', 'ls-remote', 'cat-file', 'diff-tree',
    'diff-index', 'diff-files', 'grep', 'show-ref', 'for-each-ref', 'name-rev', 'cherry',
    'range-diff', 'whatchanged', 'count-objects', 'version', 'help', 'var', 'check-ignore',
    'check-attr', 'check-ref-format', 'check-mailmap', 'show-branch', 'verify-commit',
    'verify-tag', 'verify-pack', 'get-tar-commit-id', 'patch-id', 'column', 'stripspace'
)

# Subcommands that always change something: [category] description.
$script:AskSubcommands = @{
    'add'            = '[index] modifie l''index'
    'rm'             = '[working tree] supprime des fichiers du working tree et de l''index'
    'mv'             = '[working tree] deplace/renomme des fichiers suivis'
    'cherry-pick'    = '[historique] cree des commits (ou modifie une operation en cours)'
    'revert'         = '[historique] cree des commits d''annulation (ou modifie une operation en cours)'
    'am'             = '[historique] applique des patchs et cree des commits'
    'pull'           = '[historique] fetch + merge/rebase dans la branche courante'
    'init'           = '[fichiers] cree un depot'
    'clone'          = '[fichiers] cree un depot et des fichiers'
    'mergetool'      = '[working tree] modifie les fichiers en conflit'
    'difftool'       = '[programme externe] lance un outil de diff configure'
    'format-patch'   = '[fichiers] ecrit des fichiers de patch'
    'bugreport'      = '[fichiers] ecrit un fichier de rapport'
    'diagnose'       = '[fichiers] cree une archive de diagnostic'
    'read-tree'      = '[index] modifie l''index'
    'update-index'   = '[index] modifie l''index'
    'checkout-index' = '[working tree] ecrit des fichiers depuis l''index'
    'write-tree'     = '[objets] cree un objet tree'
    'commit-tree'    = '[objets] cree un objet commit'
    'mktree'         = '[objets] cree un objet tree'
    'mktag'          = '[objets] cree un objet tag'
    'unpack-objects' = '[objets] ecrit des objets'
    'repack'         = '[objets] reorganise (et peut supprimer) des objets'
    'replace'        = '[references] cree des remplacements d''objets'
    'maintenance'    = '[objets] taches de maintenance (gc, repack...)'
    'send-email'     = '[reseau] envoie des e-mails'
    'request-pull'   = '[reseau] genere une demande de pull'
    'bundle'         = '[fichiers] manipule des bundles'
    'svn'            = '[reseau] interagit avec SVN'
    'p4'             = '[reseau] interagit avec Perforce'
    'daemon'         = '[reseau] demarre un serveur git'
    'instaweb'       = '[reseau] demarre un serveur web'
    'archive'        = '[fichiers] ecrit une archive'
    'apply'          = '[working tree] modifie le working tree et/ou l''index'
    'rerere'         = '[etat] modifie la memoire rerere'
    'credential'     = '[secrets] manipule des identifiants'
    'interpret-trailers' = '[fichiers] peut reecrire un fichier de message (--in-place)'
    'citool'         = '[programme externe] outil graphique'
    'gui'            = '[programme externe] outil graphique'
    'gitk'           = '[programme externe] outil graphique'
    'scalar'         = '[config] configure le depot'
    'fmt-merge-msg'  = '[fichiers] lit/ecrit des messages de merge'
}

function Get-GitVerdict {
    param([string[]]$Tokens, [string]$Cwd, [int]$Depth = 0)

    if ($Depth -gt 5) { return New-Verdict 'ask' 'git: expansion d''alias trop profonde, commande non analysable' }

    $i = 0
    $effectiveCwd = $Cwd
    $notes = New-Object System.Collections.Generic.List[string]
    while ($i -lt $Tokens.Count) {
        $t = $Tokens[$i]
        if ($t -ceq '-C') {
            if (($i + 1) -lt $Tokens.Count) {
                $p = $Tokens[$i + 1]
                if ([System.IO.Path]::IsPathRooted($p) -or -not $effectiveCwd) { $effectiveCwd = $p } else { $effectiveCwd = Join-Path $effectiveCwd $p }
            }
            $i += 2; continue
        }
        if ($t -ceq '-c' -or $t -eq '--config-env') {
            $kv = if (($i + 1) -lt $Tokens.Count) { $Tokens[$i + 1] } else { '' }
            if ($kv -match '(?i)^(alias\.|core\.(hookspath|sshcommand|fsmonitor|pager|editor|askpass)|.*\.(cmd|command|driver|helper|textconv|external|program))') {
                $notes.Add("option -c '$kv' peut executer des commandes arbitraires")
            }
            $i += 2; continue
        }
        if ($t -in @('--git-dir', '--work-tree', '--namespace', '--super-prefix', '--exec-path') -and ($i + 1) -lt $Tokens.Count -and -not $Tokens[$i + 1].StartsWith('-')) {
            $i += 2; continue
        }
        if ($t -eq '--version' -or $t -eq '--help' -or $t -ceq '-h' -or $t -eq '--html-path' -or $t -eq '--man-path' -or $t -eq '--info-path') { return New-Verdict 'none' }
        if ($t.StartsWith('-')) { $i++; continue }
        break
    }
    if ($i -ge $Tokens.Count) { return New-Verdict 'none' }

    $sub = $Tokens[$i]
    $a = @()
    if (($i + 1) -lt $Tokens.Count) { $a = $Tokens[($i + 1)..($Tokens.Count - 1)] }

    $v = Get-SubcommandVerdict -Sub $sub -A $a -Cwd $effectiveCwd -Depth $Depth
    if ($notes.Count -gt 0) {
        $extra = 'git: ' + ($notes -join '; ')
        if ($v.Level -eq 'none') { $v = New-Verdict 'ask' $extra } else { $v = New-Verdict $v.Level ($v.Reason + ' | ' + $extra) }
    }
    return $v
}

function Get-SubcommandVerdict {
    param([string]$Sub, [string[]]$A, [string]$Cwd, [int]$Depth)
    $D = $script:DangerPrefix

    if ($Sub -match '^[\$@(]') {
        return New-Verdict 'ask' "git: sous-commande dynamique ('$Sub') impossible a analyser statiquement"
    }

    $lower = $Sub.ToLowerInvariant()
    if ($script:ReadOnlySubcommands -contains $lower) {
        if (Test-LongFlag $A @('--output')) {
            # --output=<file> / --output <file>: the destination is resolved like an Edit/Write path
            # (cwd or -C, '..', absolute paths, existing links/junctions); inside .git -> deny.
            foreach ($dest in (Get-LongFlagValues $A '--output')) {
                if ($dest -and $dest -notmatch '^[\$@(]' -and (Test-GitInternalPath -Path $dest -Cwd $Cwd)) {
                    return New-Verdict 'deny' "${D}git ${lower} --output vers le dossier interne .git ($dest): ecriture directe dans .git refusee."
                }
            }
            return New-Verdict 'ask' "[fichiers] git ${lower} --output: ecrit un fichier"
        }
        if ($lower -eq 'diff' -and (Test-LongFlag $A @('--ext-diff'))) { return New-Verdict 'ask' '[programme externe] git diff --ext-diff execute le programme configure' }
        return New-Verdict 'none'
    }

    switch ($lower) {
        'filter-branch' { return New-Verdict 'deny' "${D}git filter-branch reecrit tout l'historique. Reserve a l'humain: sauvegarde complete, accord de l'equipe, execution manuelle." }
        'filter-repo'   { return New-Verdict 'deny' "${D}git filter-repo reecrit tout l'historique. Reserve a l'humain: sauvegarde complete, accord de l'equipe, execution manuelle." }
        'prune' {
            if ((Test-ShortFlag $A 'n') -or (Test-LongFlag $A @('--dry-run'))) { return New-Verdict 'none' }
            return New-Verdict 'deny' "${D}git prune supprime definitivement les objets inaccessibles (commits perdus irrecuperables). Reserve a l'humain."
        }
        'gc' {
            $prune = Get-LongFlagValue $A '--prune'
            if ($null -ne $prune -and $prune -match '^(now|all)$') {
                return New-Verdict 'deny' "${D}git gc --prune=$prune supprime immediatement les objets inaccessibles (perte des commits recuperables). Reserve a l'humain."
            }
            return New-Verdict 'ask' "${D}git gc peut supprimer des objets inaccessibles et expirer le reflog (reduit les possibilites de recuperation)"
        }
        'reflog' {
            $pos = Get-Positionals $A
            $first = if ($pos.Count -gt 0) { $pos[0].ToLowerInvariant() } else { '' }
            if ($first -eq 'expire' -or $first -eq 'delete') {
                if ((Test-ShortFlag $A 'n') -or (Test-LongFlag $A @('--dry-run'))) { return New-Verdict 'none' }
                return New-Verdict 'deny' "${D}git reflog $first detruit l'historique des references, principal moyen de recuperation. Reserve a l'humain."
            }
            return New-Verdict 'none'
        }
        'fsck' {
            if (Test-LongFlag $A @('--lost-found')) { return New-Verdict 'ask' '[fichiers] git fsck --lost-found ecrit les objets orphelins dans .git/lost-found' }
            return New-Verdict 'none'
        }
        'hash-object' {
            if (Test-ShortFlag $A 'w') { return New-Verdict 'ask' '[objets] git hash-object -w ecrit un objet dans la base' }
            return New-Verdict 'none'
        }
        'merge-tree' {
            if (Test-LongFlag $A @('--write-tree')) { return New-Verdict 'ask' '[objets] git merge-tree --write-tree cree des objets (aucune reference, index ni working tree modifie)' }
            return New-Verdict 'none'
        }
        'fetch' {
            $pos = Get-Positionals $A @('--depth', '--deepen', '--shallow-since', '--shallow-exclude', '--refmap', '-j', '--jobs', '--upload-pack', '--negotiation-tip', '--server-option', '-o', '--filter', '--recurse-submodules-default')
            $refspecs = @($pos | Select-Object -Skip 1)
            if ((@($refspecs | Where-Object { $_.StartsWith('+') -or $_.Contains(':') }).Count -gt 0) -or (Test-LongFlag $A @('--update-head-ok'))) {
                return New-Verdict 'ask' '[references] git fetch <src>:<dst>: met a jour directement des branches locales'
            }
            if ((Test-LongFlag $A @('--prune-tags')) -or (Test-ShortFlag $A 'P')) { return New-Verdict 'ask' '[references] git fetch --prune-tags: peut supprimer des tags locaux' }
            if ((Test-LongFlag $A @('--prune')) -or (Test-ShortFlag $A 'p')) { return New-Verdict 'ask' '[references] git fetch --prune: supprime des branches de suivi distantes' }
            return New-Verdict 'ask' '[references] git fetch: met a jour refs/remotes/* et FETCH_HEAD (acces reseau)'
        }
        'commit' {
            $r = '[historique] git commit: cree un commit'
            if (Test-LongFlag $A @('--amend')) { $r = "${D}git commit --amend: reecrit le dernier commit (dangereux s'il est deja pousse)" }
            if ((Test-LongFlag $A @('--no-verify')) -or (Test-ShortFlag $A 'n')) { $r += ' | contourne les hooks pre-commit/commit-msg' }
            return New-Verdict 'ask' $r
        }
        'merge' {
            if (Test-LongFlag $A @('--abort')) { return New-Verdict 'ask' "${D}git merge --abort: abandonne la fusion; les resolutions faites sont perdues et des modifications non commitees anterieures peuvent ne pas etre restaurees" }
            if (Test-LongFlag $A @('--continue', '--quit')) { return New-Verdict 'ask' '[historique] git merge --continue/--quit: modifie l''operation en cours' }
            $r = '[historique] git merge: integre une branche dans la branche courante'
            $strategy = Get-LongFlagValue $A '--strategy'
            if (($A -ccontains '-s' -and ($A -contains 'ours')) -or $strategy -eq 'ours' -or ($A -contains '-sours')) {
                $r = "${D}git merge -s ours: ignore TOTALEMENT le contenu de l'autre branche (different de -X ours)"
            } elseif (@($A -match '^(-X|--strategy-option=?)(ours|theirs)?$').Count -gt 0) {
                $r += ' | -X ours/theirs: les hunks en conflit seront tranches automatiquement d''un seul cote'
            }
            return New-Verdict 'ask' $r
        }
        'rebase' {
            if (Test-LongFlag $A @('--abort')) { return New-Verdict 'ask' '[historique] git rebase --abort: revient a l''etat d''avant le rebase (resolutions perdues)' }
            if (Test-LongFlag $A @('--skip')) { return New-Verdict 'ask' "${D}git rebase --skip: le commit courant ne sera PAS rejoue (ses changements disparaissent de la branche)" }
            if (Test-LongFlag $A @('--continue', '--quit', '--edit-todo')) { return New-Verdict 'ask' '[historique] git rebase --continue/--quit/--edit-todo: modifie le rebase en cours' }
            $r = "${D}git rebase: reecrit l'historique de la branche courante (jamais sur une branche partagee sans accord)"
            if (Test-LongFlag $A @('--root')) { $r += ' | --root: reecrit TOUT l''historique' }
            if (Test-LongFlag $A @('--exec')) { $r += ' | --exec: execute des commandes arbitraires' }
            return New-Verdict 'ask' $r
        }
        'reset' {
            if (Test-LongFlag $A @('--hard')) { return New-Verdict 'ask' "${D}git reset --hard: ECRASE les modifications non commitees (irrecuperables) et deplace la branche. Preferer reset --keep, un stash explique ou une branche de sauvegarde." }
            if (Test-LongFlag $A @('--merge', '--keep')) { return New-Verdict 'ask' '[historique] git reset --merge/--keep: deplace la branche et met a jour le working tree (refuse si des modifications locales seraient perdues)' }
            return New-Verdict 'ask' '[historique/index] git reset: deplace la branche (--soft/--mixed) ou retire des fichiers de l''index (forme avec chemins)'
        }
        'restore' {
            $staged = (Test-LongFlag $A @('--staged')) -or (Test-ShortFlag $A 'S')
            $worktree = (Test-LongFlag $A @('--worktree')) -or (Test-ShortFlag $A 'W') -or -not $staged
            $pos = Get-Positionals $A @('-s', '--source')
            $broad = @($pos | Where-Object { $_ -in @('.', ':/', '*', ':/*', './') }).Count -gt 0
            if ($worktree) {
                $r = "${D}git restore: ECRASE les modifications non commitees des chemins indiques (irrecuperables)"
                if ($broad) { $r += ' | portee globale (., :/ ou *): verifier chaque fichier avec git status / git diff avant' }
                return New-Verdict 'ask' $r
            }
            return New-Verdict 'ask' '[index] git restore --staged: modifie l''index (working tree conserve)'
        }
        'checkout' {
            if ($A.Count -eq 0) { return New-Verdict 'none' }
            if ((Test-LongFlag $A @('--force')) -or (Test-ShortFlag $A 'f')) { return New-Verdict 'ask' "${D}git checkout -f: ECRASE les modifications locales" }
            if (Test-ShortFlag $A 'B') { return New-Verdict 'ask' "${D}git checkout -B: reinitialise une branche existante" }
            $pos = Get-Positionals $A @('-b', '-B', '--orphan', '--conflict')
            if (($A -contains '--') -or ($pos -contains '.') -or ($pos -contains ':/') -or (Test-LongFlag $A @('--ours', '--theirs', '--pathspec-from-file', '--conflict'))) {
                return New-Verdict 'ask' "${D}git checkout <chemins>: ECRASE les modifications non commitees de ces chemins (irrecuperables)"
            }
            if ((Test-ShortFlag $A 'b') -or (Test-LongFlag $A @('--orphan'))) { return New-Verdict 'ask' '[references] git checkout -b: cree une branche et bascule dessus' }
            return New-Verdict 'ask' '[working tree] git checkout: change de branche/commit ou restaure des fichiers'
        }
        'switch' {
            if ((Test-LongFlag $A @('--discard-changes', '--force')) -or (Test-ShortFlag $A 'f')) { return New-Verdict 'ask' "${D}git switch --discard-changes/-f: ECRASE les modifications locales" }
            if ((Test-ShortFlag $A 'C') -or (Test-LongFlag $A @('--force-create'))) { return New-Verdict 'ask' "${D}git switch -C: reinitialise une branche existante" }
            return New-Verdict 'ask' '[working tree] git switch: change de branche'
        }
        'clean' {
            if ((Test-ShortFlag $A 'n') -or (Test-LongFlag $A @('--dry-run'))) { return New-Verdict 'none' }
            $r = "${D}git clean: SUPPRIME DEFINITIVEMENT des fichiers non suivis. Lancer d'abord git clean -n"
            if (Test-ShortFlag $A 'xX') { $r += ' | -x/-X: supprime aussi les fichiers ignores (.env, configurations locales...)' }
            return New-Verdict 'ask' $r
        }
        'stash' {
            $pos = Get-Positionals $A @('-m', '--message')
            $first = if ($pos.Count -gt 0) { $pos[0].ToLowerInvariant() } else { 'push' }
            switch ($first) {
                'list' { return New-Verdict 'none' }
                'show' { return New-Verdict 'none' }
                'create' { return New-Verdict 'ask' '[objets] git stash create: cree des objets commit (aucune reference, working tree intact)' }
                'clear' { return New-Verdict 'ask' "${D}git stash clear: supprime TOUS les stashes (recuperables seulement via git fsck)" }
                'drop' { return New-Verdict 'ask' "${D}git stash drop: supprime un stash (recuperable seulement via git fsck)" }
                'pop' { return New-Verdict 'ask' '[working tree] git stash pop: applique puis supprime le stash' }
                'apply' { return New-Verdict 'ask' '[working tree] git stash apply: applique un stash' }
                'branch' { return New-Verdict 'ask' '[references] git stash branch: cree une branche depuis un stash' }
                'store' { return New-Verdict 'ask' '[references] git stash store: ajoute une entree de stash' }
                default { return New-Verdict 'ask' '[working tree] git stash push: retire les modifications du working tree (expliquer contenu et recuperation)' }
            }
        }
        'branch' {
            if (Test-ShortFlag $A 'D') { return New-Verdict 'ask' "${D}git branch -D: supprime une branche meme non fusionnee" }
            if ((Test-ShortFlag $A 'd') -or (Test-LongFlag $A @('--delete'))) {
                if ((Test-ShortFlag $A 'f') -or (Test-LongFlag $A @('--force'))) { return New-Verdict 'ask' "${D}git branch -d --force: supprime une branche meme non fusionnee" }
                return New-Verdict 'ask' '[references] git branch -d: supprime une branche (refuse si non fusionnee)'
            }
            if ((Test-ShortFlag $A 'MCf') -or (Test-LongFlag $A @('--force'))) { return New-Verdict 'ask' "${D}git branch -M/-C/-f: ecrase ou reinitialise une branche existante" }
            if ((Test-ShortFlag $A 'mcu') -or (Test-LongFlag $A @('--move', '--copy', '--set-upstream-to', '--unset-upstream', '--edit-description', '--track', '--no-track'))) {
                return New-Verdict 'ask' '[references] git branch: renomme/copie une branche ou modifie son upstream'
            }
            $listMode = (Test-ShortFlag $A 'larv') -or (Test-LongFlag $A @('--list', '--all', '--remotes', '--contains', '--no-contains', '--merged', '--no-merged', '--points-at', '--show-current', '--format', '--sort', '--column', '--verbose'))
            $pos = Get-Positionals $A @('--format', '--sort', '--contains', '--no-contains', '--merged', '--no-merged', '--points-at', '--column')
            if ($listMode -or $pos.Count -eq 0) { return New-Verdict 'none' }
            return New-Verdict 'ask' '[references] git branch <nom>: cree une branche'
        }
        'tag' {
            if ((Test-ShortFlag $A 'd') -or (Test-LongFlag $A @('--delete'))) { return New-Verdict 'ask' "${D}git tag -d: supprime un tag local" }
            if ((Test-ShortFlag $A 'f') -or (Test-LongFlag $A @('--force'))) { return New-Verdict 'ask' "${D}git tag -f: deplace un tag existant" }
            if ((Test-ShortFlag $A 'v') -or (Test-LongFlag $A @('--verify'))) { return New-Verdict 'none' }
            $listMode = (Test-ShortFlag $A 'l') -or (Test-LongFlag $A @('--list', '--contains', '--no-contains', '--merged', '--no-merged', '--points-at', '--sort', '--format', '--column'))
            $pos = Get-Positionals $A @('-m', '-F', '-u', '--format', '--sort', '--contains', '--no-contains', '--merged', '--no-merged', '--points-at', '--cleanup', '--column')
            $creates = (Test-ShortFlag $A 'asmFu') -or (Test-LongFlag $A @('--annotate', '--sign', '--message', '--file', '--local-user'))
            if (-not $creates -and ($listMode -or $pos.Count -eq 0)) { return New-Verdict 'none' }
            return New-Verdict 'ask' '[references] git tag: cree un tag'
        }
        'config' {
            $pos = Get-Positionals $A @('-f', '--file', '--blob', '--type', '--default', '--comment', '--value')
            $firstWord = if ($pos.Count -gt 0) { $pos[0].ToLowerInvariant() } else { '' }
            $writeFlags = @('--unset', '--unset-all', '--add', '--replace-all', '--rename-section', '--remove-section', '--edit')
            $isWrite = ($firstWord -in @('set', 'unset', 'rename-section', 'remove-section', 'edit')) -or (Test-LongFlag $A $writeFlags) -or (Test-ShortFlag $A 'e')
            if (-not $isWrite) {
                $readFlags = @('--get', '--get-all', '--get-regexp', '--get-urlmatch', '--get-color', '--get-colorbool', '--list')
                $isRead = ($firstWord -in @('get', 'list')) -or (Test-LongFlag $A $readFlags) -or (Test-ShortFlag $A 'l') -or $pos.Count -le 1
                if ($isRead) { return New-Verdict 'none' }
            }
            $r = '[config] git config: modifie la configuration Git'
            if (Test-LongFlag $A @('--global', '--system')) { $r = "${D}git config --global/--system: modifie la configuration HORS du depot" }
            $key = ($pos | Where-Object { $_ -notin @('set', 'unset') } | Select-Object -First 1)
            if ($key -and $key -match '(?i)^(alias\.|core\.hookspath|core\.sshcommand|core\.fsmonitor|.*\.(cmd|command|driver|helper|textconv))') { $r += " | la cle '$key' permet d'executer des commandes" }
            return New-Verdict 'ask' $r
        }
        'remote' {
            $pos = Get-Positionals $A
            $first = if ($pos.Count -gt 0) { $pos[0].ToLowerInvariant() } else { '' }
            if ($first -in @('', 'show', 'get-url')) { return New-Verdict 'none' }
            if ($first -eq 'prune' -and ((Test-ShortFlag $A 'n') -or (Test-LongFlag $A @('--dry-run')))) { return New-Verdict 'none' }
            if ($first -in @('remove', 'rm')) { return New-Verdict 'ask' "${D}git remote remove: supprime le remote et ses branches de suivi" }
            return New-Verdict 'ask' "[config] git remote ${first}: modifie la configuration des remotes"
        }
        'push' { return Get-PushVerdict -A $A -Cwd $Cwd }
        'worktree' {
            $pos = Get-Positionals $A
            $first = if ($pos.Count -gt 0) { $pos[0].ToLowerInvariant() } else { '' }
            if ($first -eq 'list' -or $first -eq '') { return New-Verdict 'none' }
            if ($first -eq 'remove' -and ((Test-ShortFlag $A 'f') -or (Test-LongFlag $A @('--force')))) { return New-Verdict 'ask' "${D}git worktree remove --force: supprime un worktree meme avec des modifications non commitees" }
            if ($first -eq 'prune' -and ((Test-ShortFlag $A 'n') -or (Test-LongFlag $A @('--dry-run')))) { return New-Verdict 'none' }
            return New-Verdict 'ask' "[working tree] git worktree ${first}: modifie les worktrees"
        }
        'submodule' {
            $pos = Get-Positionals $A
            $first = if ($pos.Count -gt 0) { $pos[0].ToLowerInvariant() } else { '' }
            if ($first -in @('', 'status', 'summary')) { return New-Verdict 'none' }
            if ($first -eq 'deinit') { return New-Verdict 'ask' "${D}git submodule deinit: retire le contenu des sous-modules" }
            return New-Verdict 'ask' "[working tree] git submodule ${first}: modifie les sous-modules (foreach execute des commandes)"
        }
        'bisect' {
            $pos = Get-Positionals $A
            $first = if ($pos.Count -gt 0) { $pos[0].ToLowerInvariant() } else { '' }
            if ($first -in @('log', 'view', 'visualize', 'terms', 'help')) { return New-Verdict 'none' }
            return New-Verdict 'ask' "[working tree] git bisect ${first}: deplace HEAD et modifie le working tree (run execute un script)"
        }
        'lfs' {
            $pos = Get-Positionals $A
            $first = if ($pos.Count -gt 0) { $pos[0].ToLowerInvariant() } else { '' }
            $second = if ($pos.Count -gt 1) { $pos[1].ToLowerInvariant() } else { '' }
            if ($first -in @('', 'ls-files', 'status', 'env', 'version', 'locks', 'logs', 'pointer', 'ext')) { return New-Verdict 'none' }
            if ($first -eq 'track' -and $pos.Count -eq 1) { return New-Verdict 'none' }
            if ($first -eq 'migrate' -and $second -eq 'info') { return New-Verdict 'none' }
            if ($first -eq 'migrate') { return New-Verdict 'ask' "${D}git lfs migrate: reecrit l'historique" }
            if ($first -eq 'prune') { return New-Verdict 'ask' "${D}git lfs prune: supprime des fichiers LFS locaux" }
            return New-Verdict 'ask' "[fichiers] git lfs ${first}: modifie des fichiers, la configuration ou le serveur LFS"
        }
        'sparse-checkout' {
            $pos = Get-Positionals $A
            if ($pos.Count -gt 0 -and $pos[0] -eq 'list') { return New-Verdict 'none' }
            return New-Verdict 'ask' '[working tree] git sparse-checkout: modifie les fichiers presents'
        }
        'notes' {
            $pos = Get-Positionals $A @('--ref')
            $first = if ($pos.Count -gt 0) { $pos[0].ToLowerInvariant() } else { 'list' }
            if ($first -in @('list', 'show', 'get-ref')) { return New-Verdict 'none' }
            return New-Verdict 'ask' "[references] git notes ${first}: modifie les notes"
        }
        'update-ref' {
            if ((Test-ShortFlag $A 'd') -or (Test-LongFlag $A @('--stdin'))) { return New-Verdict 'ask' "${D}git update-ref -d/--stdin: supprime ou reecrit des references directement" }
            return New-Verdict 'ask' "${D}git update-ref: deplace une reference directement (sans controle)"
        }
        'symbolic-ref' {
            $pos = Get-Positionals $A @('-m')
            if ((Test-ShortFlag $A 'd') -or (Test-LongFlag $A @('--delete')) -or $pos.Count -ge 2) { return New-Verdict 'ask' '[references] git symbolic-ref: modifie une reference symbolique' }
            return New-Verdict 'none'
        }
    }

    if ($script:AskSubcommands.ContainsKey($lower)) {
        if ($lower -eq 'apply' -and (Test-LongFlag $A @('--check', '--stat', '--numstat', '--summary')) -and -not (Test-LongFlag $A @('--index', '--cached', '--apply'))) { return New-Verdict 'none' }
        if ($lower -eq 'rerere' -and $A.Count -gt 0 -and $A[0] -in @('status', 'diff', 'remaining')) { return New-Verdict 'none' }
        if ($lower -eq 'bundle' -and $A.Count -gt 0 -and $A[0] -in @('verify', 'list-heads')) { return New-Verdict 'none' }
        if ($lower -eq 'interpret-trailers' -and -not (Test-LongFlag $A @('--in-place'))) { return New-Verdict 'none' }
        return New-Verdict 'ask' ("git ${lower}: " + $script:AskSubcommands[$lower])
    }

    # alias resolution (read-only git config call)
    if ($lower -match '^[a-z0-9][a-z0-9._-]*$') {
        $alias = Invoke-GitQuiet -Cwd $Cwd -GitArgs @('config', '--get', "alias.$Sub")
        if ($alias) {
            if ($alias.StartsWith('!')) { return New-Verdict 'ask' "git ${Sub}: alias shell ('$alias') impossible a analyser" }
            $aliasTokens = Split-Tokens $alias
            $expanded = [string[]]($aliasTokens + $A)
            $v = Get-GitVerdict -Tokens $expanded -Cwd $Cwd -Depth ($Depth + 1)
            if ($v.Level -ne 'none') { return New-Verdict $v.Level ("alias git $Sub -> $alias | " + $v.Reason) }
            return $v
        }
    }
    return New-Verdict 'ask' "git ${Sub}: sous-commande non reconnue (alias, extension ou commande inconnue) - confirmation requise"
}

function Get-PushVerdict {
    param([string[]]$A, [string]$Cwd)
    $D = $script:DangerPrefix
    if ((Test-ShortFlag $A 'n') -or (Test-LongFlag $A @('--dry-run'))) { return New-Verdict 'none' }

    $pos = Get-Positionals $A @('-o', '--push-option', '--repo', '--receive-pack', '--exec', '--recurse-submodules')
    $refspecs = @($pos | Select-Object -Skip 1)

    $forceFlag = (Test-LongFlag $A @('--force')) -or (Test-ShortFlag $A 'f')
    $lease = Test-LongFlag $A @('--force-with-lease')
    $plusRef = @($refspecs | Where-Object { $_.StartsWith('+') }).Count -gt 0
    $mirror = Test-LongFlag $A @('--mirror')
    $all = Test-LongFlag $A @('--all', '--branches')
    $isForce = $forceFlag -or $lease -or $plusRef -or $mirror
    $isDelete = (Test-LongFlag $A @('--delete', '--prune')) -or (Test-ShortFlag $A 'd') -or (@($refspecs | Where-Object { $_.StartsWith(':') }).Count -gt 0)

    $targets = New-Object System.Collections.Generic.List[string]
    foreach ($r in $refspecs) {
        $x = $r.TrimStart('+')
        if ($x.Contains(':')) { $x = $x.Substring($x.LastIndexOf(':') + 1) }
        if ($x) { $targets.Add($x) }
    }
    if ($targets.Count -eq 0 -and -not $all -and -not $mirror -and -not (Test-LongFlag $A @('--tags'))) {
        $cur = Invoke-GitQuiet -Cwd $Cwd -GitArgs @('symbolic-ref', '--quiet', '--short', 'HEAD')
        if ($cur) {
            $targets.Add($cur)
            $up = Invoke-GitQuiet -Cwd $Cwd -GitArgs @('rev-parse', '--abbrev-ref', '--symbolic-full-name', '@{push}')
            if ($up -and $up.Contains('/')) { $targets.Add($up.Substring($up.IndexOf('/') + 1)) }
        }
    }
    $protectedHit = @($targets | Where-Object { Test-ProtectedBranch $_ })
    $targetText = if ($targets.Count -gt 0) { ($targets -join ', ') } else { 'inconnue' }

    if ($isForce -or $isDelete) {
        if ($protectedHit.Count -gt 0) {
            return New-Verdict 'deny' ("${D}git push force/suppression sur une branche protegee ou partagee (" + ($protectedHit -join ', ') + '). Reserve a l''humain, apres accord de l''equipe et sauvegarde, avec --force-with-lease=<ref>:<sha attendu>.')
        }
        if ($mirror -or ($all -and $isForce)) {
            return New-Verdict 'deny' "${D}git push --mirror / --all --force: peut ecraser ou supprimer toutes les branches distantes. Reserve a l'humain."
        }
        if ($targets.Count -eq 0) {
            return New-Verdict 'deny' "${D}git push force/suppression dont la branche cible n'a pas pu etre determinee: preciser '<remote> <branche>'."
        }
        $r = if ($isDelete) { "${D}git push: SUPPRIME des references distantes (cible: $targetText)" } else { "${D}git push force: REECRIT l'historique distant (cible: $targetText)" }
        if ($forceFlag -or $plusRef) { $r += ' | sans --force-with-lease: peut ecraser le travail pousse par d''autres' }
        return New-Verdict 'ask' $r
    }
    $r = "[reseau] git push: publie des commits (cible: $targetText)"
    if ($all) { $r += ' | --all: toutes les branches' }
    if (Test-LongFlag $A @('--tags')) { $r += ' | --tags: tous les tags' }
    if (Test-LongFlag $A @('--no-verify')) { $r += ' | contourne le hook pre-push' }
    return New-Verdict 'ask' $r
}

# ------------------------------------------ whole-command rules (Bash/PowerShell)

function Remove-QuotedText([string]$Text) {
    # Replaces quoted strings with a placeholder so that '>' or '|' inside a
    # format string (e.g. --format="%h -> %s") is not taken for shell syntax.
    return [regex]::Replace($Text, '"[^"]*"|''[^'']*''', 'Q')
}

function Test-FileWrite([string]$Command) {
    # Output redirection to a file, or a pipeline into a file-writing command.
    # Runs on the whole command, before it is split on ';', '&&', '||', '|' and '&'.
    $plain = Remove-QuotedText $Command
    $nullTarget = '^(\$null|/dev/null|nul|NUL|\$NULL)$'
    # > >> 2> *> (PowerShell, all streams) ; '>&' is handled below
    foreach ($m in [regex]::Matches($plain, '(?<![<>=\-&])(?:\d|\*)?>{1,2}(?!&)\s*([^\s;|&)]+)?')) {
        if ($m.Groups[1].Value -notmatch $nullTarget) { return $true }
    }
    # Bash: &> and &>> (stdout + stderr to a file). '&&' is not matched: '&' must be followed by '>'.
    foreach ($m in [regex]::Matches($plain, '&>{1,2}\s*([^\s;|&)]+)?')) {
        if ($m.Groups[1].Value -notmatch $nullTarget) { return $true }
    }
    # Bash: >&file / [n]>&file. A descriptor copy (2>&1, >&2, >&-) is not a file.
    foreach ($m in [regex]::Matches($plain, '(?<![<>=\-&])\d?>&\s*([^\s;|&)]+)?')) {
        $target = $m.Groups[1].Value
        if ($target -notmatch '^(\d+-?|-)$' -and $target -notmatch $nullTarget) { return $true }
    }
    if ($plain -match '(?i)\|\s*(out-file|set-content|add-content|tee-object|tee|export-csv|export-clixml|sc|ac)(\s|$)') { return $true }
    return $false
}

function Test-CredentialExposure {
    # Commands whose output can contain credentials embedded in URLs or config.
    param([string]$Command)
    $exposing = '(?i)(?<![\w.\-])git(\.exe)?\s+((-C\s+\S+|-c\s+\S+|--no-pager)\s+)*(remote\s+(-v|--verbose|show|get-url)|config\s+.*(--list|\s-l\b|--get-regexp\s+\S*(remote|url|credential|http|token|password|extraheader)|\blist\b|--show-origin|remote\.[^\s]*\.url|url\.|credential|extraheader|token|password)|var\s+-l|ls-remote\s+\w+://)'
    if ($Command -notmatch $exposing) { return $false }
    $redacted = $Command -match '(?i)-replace\s+[''"][^''"]*@' -or $Command -match '(?i)\bsed\b[^|]*@'
    return -not $redacted
}

$script:RedactHint = 'Relancer avec masquage, PowerShell: | ForEach-Object { $_ -replace ''://[^/@\s]+@'', ''://***@'' -replace ''(?i)((token|password|passwd|secret|extraheader|authorization)[^=\s]*[=\s]).*'', ''$1***'' } ; Bash: | sed -E ''s#://[^/@[:space:]]+@#://***@#g''. Voir la section Confidentialite de l''agent.'

function Get-NonGitVerdict {
    param([string]$Segment)
    if ($Segment -match '(^|[\s"''\\/=(])\.git([\\/\s"'')]|$)') {
        if ($Segment -match '(?i)(^|[\s;&|(])(rm|rmdir|rd|del|erase|remove-item|ri|clear-content|clc|set-content|sc|add-content|ac|out-file|mv|move|move-item|mi|cp|copy|copy-item|cpi|new-item|ni|rename-item|rni|ren|truncate|shred|dd|tee)(\.exe)?(\s|$)') {
            return New-Verdict 'deny' "${script:DangerPrefix}modification directe du dossier .git (references, index, objets): risque de corruption. Utiliser les commandes git correspondantes."
        }
        if ($Segment -match '>{1,2}\s*["'']?[^\s"'']*\.git([\\/]|["'']?(\s|$))' -or $Segment -match '(?i)\[(system\.)?io\.(file|directory)\]::(write|append|delete|move|copy|create)') {
            return New-Verdict 'deny' "${script:DangerPrefix}ecriture directe dans le dossier .git. Utiliser les commandes git correspondantes."
        }
    }
    return New-Verdict 'none'
}

function Get-GuardDecision {
    param([string]$Command, [string]$Cwd = '')
    if ([string]::IsNullOrWhiteSpace($Command)) { return New-Verdict 'none' }
    $verdicts = New-Object System.Collections.Generic.List[object]

    if ($Command -match '(?i)\b(powershell|pwsh)(\.exe)?\b' -and $Command -match '(?i)(^|\s)-e(c|n|nc|nco|ncod|ncode|ncoded|ncodedc|ncodedco|ncodedcom|ncodedcomm|ncodedcomma|ncodedcomman|ncodedcommand)?\s+[A-Za-z0-9+/=]{16,}') {
        $verdicts.Add((New-Verdict 'ask' 'commande PowerShell encodee (-EncodedCommand): contenu impossible a analyser'))
    }
    $hasGit = $Command -match '(?i)(?<![\w.\-])git(\.exe)?(?=["'']?(\s|$))|(?<![\w.\-])git-[a-z]'
    if ($hasGit -and $Command -match '(?i)(\b(iex|invoke-expression)\b|\beval\s)') {
        $verdicts.Add((New-Verdict 'ask' 'git via evaluation dynamique (eval / Invoke-Expression): contenu impossible a analyser'))
    }
    if ($hasGit -and (Test-FileWrite $Command)) {
        $verdicts.Add((New-Verdict 'deny' '[fichiers] sortie de git redirigee vers un fichier (>, >>, Out-File, Set-Content, tee...). Executer la commande sans redirection et, si un fichier est vraiment necessaire, le creer avec l''outil Write (soumis a confirmation).'))
    }
    if ($hasGit -and (Test-CredentialExposure $Command)) {
        $verdicts.Add((New-Verdict 'deny' ("[secrets] cette commande peut afficher des identifiants (URL avec user:token, config). " + $script:RedactHint)))
    }

    # Naive split: over-splitting only creates false positives, never hides a segment.
    $segments = [regex]::Split($Command, '\r?\n|;|&&|\|\||\||&')
    $gitRe = [regex]'(?i)(?<![\w.\-])git(?:\.exe)?(?=["'']?(?:\s|$))'
    $dashRe = [regex]'(?i)(?<![\w.\-])git-([a-z][\w\-]*)(?:\.exe)?(?=["'']?(?:\s|$))'
    foreach ($seg in $segments) {
        if ([string]::IsNullOrWhiteSpace($seg)) { continue }
        foreach ($m in $gitRe.Matches($seg)) {
            $tokens = Split-Tokens ($seg.Substring($m.Index + $m.Length))
            $verdicts.Add((Get-GitVerdict -Tokens $tokens -Cwd $Cwd))
        }
        foreach ($m in $dashRe.Matches($seg)) {
            $sub = $m.Groups[1].Value
            if ($sub -ieq 'bash' -or $sub -ieq 'cmd') { continue }
            $restTokens = Split-Tokens ($seg.Substring($m.Index + $m.Length))
            $verdicts.Add((Get-GitVerdict -Tokens ([string[]](@($sub) + $restTokens)) -Cwd $Cwd))
        }
        $verdicts.Add((Get-NonGitVerdict $seg))
    }

    $worst = New-Verdict 'none'
    $reasons = New-Object System.Collections.Generic.List[string]
    foreach ($v in $verdicts) {
        if ($v.Level -eq 'none') { continue }
        if (-not $reasons.Contains($v.Reason)) { $reasons.Add($v.Reason) }
        if ((Get-LevelRank $v.Level) -gt (Get-LevelRank $worst.Level)) { $worst = $v }
    }
    if ($worst.Level -eq 'none') { return $worst }
    return New-Verdict $worst.Level ('git-agent-guard: ' + ($reasons -join ' || '))
}

# ------------------------------------------------------- Edit / Write paths

function Test-GitInternalPath {
    # True if the path designates a .git directory/file or something inside it.
    param([string]$Path, [string]$Cwd)
    $p = $Path
    if (-not [System.IO.Path]::IsPathRooted($p)) {
        if (-not $Cwd) { return $true }   # cannot resolve: treat as protected
        $p = Join-Path $Cwd $p
    }
    $full = [System.IO.Path]::GetFullPath($p)   # resolves '..' and '.'
    $candidates = New-Object System.Collections.Generic.List[string]
    $candidates.Add($full)
    # Resolve existing symbolic links / junctions on the path (limited depth).
    $cursor = $full
    for ($n = 0; $n -lt 40 -and $cursor; $n++) {
        try {
            $item = Get-Item -LiteralPath $cursor -Force -ErrorAction Stop
            if ($item.PSObject.Properties['LinkType'] -and $item.LinkType) {
                $target = @($item.Target)[0]
                if ($target) {
                    if (-not [System.IO.Path]::IsPathRooted($target)) { $target = Join-Path (Split-Path -Parent $cursor) $target }
                    $rest = $full.Substring($cursor.Length).TrimStart('\', '/')
                    $candidates.Add([System.IO.Path]::GetFullPath((Join-Path $target $rest)))
                }
            }
        } catch { }
        $parent = Split-Path -Parent $cursor
        if ($parent -eq $cursor) { break }
        $cursor = $parent
    }
    foreach ($c in $candidates) {
        foreach ($part in ($c -split '[\\/]')) { if ($part -ieq '.git') { return $true } }
    }
    return $false
}

function Get-FileToolVerdict {
    param([string]$FilePath, [string]$Cwd)
    if (Test-GitInternalPath -Path $FilePath -Cwd $Cwd) {
        return New-Verdict 'deny' "git-agent-guard: ${script:DangerPrefix}ecriture dans le dossier interne .git refusee ($FilePath). Utiliser les commandes git correspondantes (git config, git update-ref...) avec confirmation, ou laisser l'utilisateur le faire."
    }
    return New-Verdict 'none'
}

# ---------------------------------------------------------------- entry point

function ConvertTo-AsciiJson([object]$Obj) {
    $json = $Obj | ConvertTo-Json -Depth 5 -Compress
    return [regex]::Replace($json, '[^\x00-\x7F]', { param($c) '\u{0:x4}' -f [int][char]$c.Value })
}

function New-HookResult([int]$ExitCode, [string]$Stdout = '', [string]$Stderr = '') {
    [pscustomobject]@{ ExitCode = $ExitCode; Stdout = $Stdout; Stderr = $Stderr }
}

function Get-HookResult {
    # Pure function: hook stdin text -> exit code / stdout / stderr. Fail closed.
    param([string]$RawInput)
    $block = 'git-agent-guard: '
    if ([string]::IsNullOrWhiteSpace($RawInput)) { return New-HookResult 2 '' ($block + 'entree vide, operation bloquee par precaution.') }
    try { $data = $RawInput | ConvertFrom-Json -ErrorAction Stop }
    catch { return New-HookResult 2 '' ($block + 'JSON d''entree illisible, operation bloquee par precaution.') }
    if ($null -eq $data -or $data -isnot [System.Management.Automation.PSCustomObject]) {
        return New-HookResult 2 '' ($block + 'JSON d''entree inattendu (objet attendu), operation bloquee.')
    }
    $props = $data.PSObject.Properties
    if (-not $props['tool_name'] -or [string]::IsNullOrWhiteSpace([string]$data.tool_name)) {
        return New-HookResult 2 '' ($block + 'champ tool_name absent, operation bloquee.')
    }
    $tool = [string]$data.tool_name
    $cwd = if ($props['cwd']) { [string]$data.cwd } else { '' }
    $ti = if ($props['tool_input']) { $data.tool_input } else { $null }

    $v = $null
    try {
        if ($tool -eq 'Bash' -or $tool -eq 'PowerShell') {
            if ($null -eq $ti -or $ti -isnot [System.Management.Automation.PSCustomObject] -or -not $ti.PSObject.Properties['command']) {
                return New-HookResult 2 '' ($block + 'tool_input.command absent, operation bloquee.')
            }
            $v = Get-GuardDecision -Command ([string]$ti.command) -Cwd $cwd
        } elseif ($tool -eq 'Edit' -or $tool -eq 'Write') {
            if ($null -eq $ti -or $ti -isnot [System.Management.Automation.PSCustomObject] -or -not $ti.PSObject.Properties['file_path'] -or [string]::IsNullOrWhiteSpace([string]$ti.file_path)) {
                return New-HookResult 2 '' ($block + 'tool_input.file_path absent, operation bloquee.')
            }
            $v = Get-FileToolVerdict -FilePath ([string]$ti.file_path) -Cwd $cwd
        } else {
            return New-HookResult 0
        }
    } catch {
        return New-HookResult 2 '' ($block + 'erreur interne (' + $_.Exception.Message + '), operation bloquee par precaution.')
    }
    if ($v.Level -eq 'none') { return New-HookResult 0 }
    $out = [ordered]@{
        hookSpecificOutput = [ordered]@{
            hookEventName            = 'PreToolUse'
            permissionDecision       = $v.Level
            permissionDecisionReason = $v.Reason
        }
    }
    return New-HookResult 0 (ConvertTo-AsciiJson $out)
}

function Invoke-Guard {
    $raw = ''
    try {
        $stdin = [Console]::OpenStandardInput()
        $reader = New-Object System.IO.StreamReader($stdin, (New-Object System.Text.UTF8Encoding($false)))
        $raw = $reader.ReadToEnd()
        $r = Get-HookResult -RawInput $raw
    } catch {
        $r = New-HookResult 2 '' ('git-agent-guard: erreur interne (' + $_.Exception.Message + '), operation bloquee par precaution.')
    }
    if ($r.Stdout) { [Console]::Out.Write($r.Stdout) }
    if ($r.Stderr) { [Console]::Error.WriteLine($r.Stderr) }
    exit $r.ExitCode
}

if ($MyInvocation.InvocationName -ne '.') { Invoke-Guard }
