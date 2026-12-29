# tests/vectors/oracle/complete.ps1: Tab's rows as PowerShell built them,
# FROZEN here when the completers and the cycler came to ask chatq-cli's
# `complete`. Each piece is a verbatim copy from src/discoverability.ps1. They
# are the oracle of native/vectors/cli-complete.json
# (tests/vectors/cli-complete.ps1); the Rust side answers them in
# native/overlay/cli/src/cmd/tab.rs.
#
# Dot-sourced by the generator after the tool is loaded; not edited.

function Format-ChatMenuRow {
    # One menu row: title, owner, age, opening prompt. PSReadLine 2.0 draws no
    # tooltip, so this line is the whole preview. Fixed columns rather than
    # free text - run together, the rows read as one paragraph.
    param($Row, [int]$Extra = 0)
    $when = try {
        Get-ChatAge ([datetime]::Parse($Row.When, [System.Globalization.CultureInfo]::InvariantCulture,
                [System.Globalization.DateTimeStyles]::RoundtripKind))
    }
    catch { '?' }
    $tag = if ($Extra) { "[$Extra chats $when]" } else { "[$($Row.Provider) $when]" }

    $total = [Math]::Max(24, $Host.UI.RawUI.WindowSize.Width - 4)
    $tagCells = 15
    $titleCells = [Math]::Max(12, [Math]::Min(44, [int]($total * 0.42)))
    $rest = $total - $titleCells - $tagCells - 2
    if ($rest -lt 12) {
        # too narrow for an excerpt - give the space back to the title
        $titleCells = [Math]::Max(8, $total - $tagCells - 1)
        $rest = 0
    }

    $text = (Format-ChatCell $Row.Title $titleCells) + ' ' + (Format-ChatCell $tag $tagCells)
    $first = @($Row.First)[0]
    if ($rest -and $first) {
        $text += ' ' + (Format-ChatCell ('> ' + ($first -replace '\s+', ' ')) $rest)
    }
    return $text
}

function Get-ChatCompletionPreview {
    # the multi-line tooltip - shown by Ctrl+Space and PSReadLine 2.2+
    param($Row, [int]$Extra = 0)
    $when = try {
        Get-ChatAge ([datetime]::Parse($Row.When, [System.Globalization.CultureInfo]::InvariantCulture,
                [System.Globalization.DateTimeStyles]::RoundtripKind))
    }
    catch { '?' }
    $lines = @("$($Row.Title)", "$($Row.Provider) / $($Row.Group) / $when")
    if ($Extra) { $lines += "$Extra chats share this title - you pick from a list" }
    $clip = { param($t) if ($t.Length -gt 76) { $t.Substring(0, 76) + '...' } else { $t } }
    foreach ($m in @($Row.First) | Select-Object -First 2) { $lines += '  > ' + (& $clip $m) }
    $tail = @($Row.Last)
    if ($tail -and (@($Row.First) -join "`n") -ne ($tail -join "`n")) {
        $lines += '  ...'
        $lines += '  > ' + (& $clip $tail[-1])
    }
    return ($lines -join "`n")
}

$script:ChatTitleCompleter = {
    # One completer for chatrm, chatarchive, chatfind and chatq. All five parameters, because
    # the last one - the switches already typed - is how -All and -AllProjects
    # reach it; with three, Tab offered what the command then refused to match.
    param($cmd, $param, $word, $ast, $bound)
    Set-StrictMode -Off
    $w = ([string]$word).Trim('"', "'")
    $queue = $cmd -eq 'chatq'
    # chatq 3 means job 3 - a number is not the start of a title
    if ($queue -and $w -match '^\d{1,4}$') { return }
    # chatq -New <folder> <name>: a name for a chat not made yet, not a title
    if ($queue -and $bound -and $bound.ContainsKey('New')) { return }
    $all = $bound -and [bool]$bound['All']
    $wide = $bound -and [bool]$bound['AllProjects']
    # (empty) are abandoned sessions; Hidden ones are subagents, which the
    # search skips without -All, so Tab must not offer them either
    $rows = @(Get-ChatIndex | Where-Object { $_.Title -ne '(empty)' -and ($all -or -not $_.Hidden) })
    # a queued prompt needs a CLI to resume the chat, and VS Code's Copilot
    # Chat has none
    if ($queue) { $rows = @($rows | Where-Object { $_.Provider -in 'claude', 'codex', 'antigravity', 'copilotcli' }) }
    if (-not $rows) {
        # Hand back what was typed, never ''. CompletionText REPLACES the word,
        # so returning '' wiped the argument and left a bare pair of quotes on
        # the line - it read as a broken completer rather than an empty index.
        # Echoing the word leaves the line alone; the hint rides in the tooltip.
        return [System.Management.Automation.CompletionResult]::new(
            $word, 'no index yet - run chatindex', 'ParameterValue',
            'No index yet - run chatindex once (~30s), or any chatfind')
    }

    # hex looks like an id - and ids are never scoped: a whole one is one chat. A
    # title can start with hex letters too ('add', 'cafe'), so no id match
    # falls through to titles rather than completing nothing.
    if ($w -match '^[0-9a-fA-F]{2,}$') {
        $ids = @($rows | Where-Object { $_.Id -like "$w*" })
        if ($ids) {
            return $ids | Sort-Object When -Descending | Select-Object -First 25 | ForEach-Object {
                [System.Management.Automation.CompletionResult]::new(
                    $_.Id, (Format-ChatMenuRow $_), 'ParameterValue',
                    (Get-ChatCompletionPreview $_))
            }
        }
    }

    # titles are scoped like the search is
    $rows = @(Select-ChatInProject $rows -AllProjects:$wide)
    $starts = @($rows | Where-Object { -not $w -or $_.Title.StartsWith($w, [StringComparison]::OrdinalIgnoreCase) })
    if (-not $starts -and $w) {
        $starts = @($rows | Where-Object { $_.Title.IndexOf($w, [StringComparison]::OrdinalIgnoreCase) -ge 0 })
    }
    $starts |
        Group-Object Title | ForEach-Object {
            $newest = ($_.Group | Sort-Object When -Descending)[0]
            $extra = if ($_.Count -gt 1) { $_.Count } else { 0 }
            [pscustomobject]@{
                Title = $_.Name; When = $newest.When
                Label = Format-ChatMenuRow $newest $extra
                Tip   = Get-ChatCompletionPreview $newest $extra
            }
        } |
        Sort-Object When -Descending | Select-Object -First 25 | ForEach-Object {
            # single quotes: titles carry apostrophes, $ and braces that would
            # otherwise be interpreted when the line is run - and every quote
            # PowerShell treats as one is doubled, typographic ones included
            $quoted = "'" + [System.Management.Automation.Language.CodeGeneration]::EscapeSingleQuotedStringContent($_.Title) + "'"
            [System.Management.Automation.CompletionResult]::new($quoted, $_.Label, 'ParameterValue', $_.Tip)
        }
}

function Get-ChatOracleCycleRows {
    # candidates for the cycler: ids if it looks like one, else titles,
    # prefix first and only then widening to a contains-match
    param([string]$Filter, [ref]$ById, [switch]$Queue)
    # scoped like the search is: offering a chat from another project that
    # chatrm would then refuse to match is worse than offering nothing. Hidden
    # rows (subagents) too, which the search skips without -All.
    $all = @(Get-ChatIndex | Where-Object { $_.Title -ne '(empty)' -and -not $_.Hidden })
    # chatq can only resume what a CLI can: no Copilot
    if ($Queue) { $all = @($all | Where-Object { $_.Provider -in 'claude', 'codex', 'antigravity', 'copilotcli' }) }
    $all = @(Select-ChatInProject $all)
    if ($Filter -match '^[0-9a-fA-F]{2,}$') {
        $hit = @($all | Where-Object { $_.Id -like "$Filter*" })
        if ($hit) {
            $ById.Value = $true
            return @($hit | Sort-Object When -Descending | Select-Object -First 40)
        }
    }
    $ById.Value = $false
    $rows = @($all | Where-Object { -not $Filter -or $_.Title.StartsWith($Filter, [StringComparison]::OrdinalIgnoreCase) })
    if (-not $rows -and $Filter) {
        $rows = @($all | Where-Object { $_.Title.IndexOf($Filter, [StringComparison]::OrdinalIgnoreCase) -ge 0 })
    }
    # one entry per title - chatrm sorts out duplicates itself, with its own list
    $uniq = $rows | Group-Object Title | ForEach-Object { ($_.Group | Sort-Object When -Descending)[0] }
    return @($uniq | Sort-Object When -Descending | Select-Object -First 40)
}

function Test-ChatOraclePartialTarget {
    # Is what was typed part of a title rather than all of it? Enter fills the
    # match in instead of running when it is, so the whole title is on screen
    # before anything acts on it. Every uncertain answer is $false: Enter then
    # keeps its ordinary meaning, and chatrm's own confirm still stands behind.
    # chatarchive's line the same: it picks its chats as chatrm does.
    param([string]$Line)
    try {
        $m = [regex]::Match($Line, '^\s*chat(rm|archive)\s+')
        if (-not $m.Success) { return $false }
        $arg = ($Line.Substring($m.Length) -replace $script:ChatTailPattern, '').Trim()
        if (-not $arg) { return $false }
        # a switch means this is not a bare title, and -Force is a decision
        # already made - neither should have Enter quietly do something else
        if ($arg -match '(^|\s)-\w') { return $false }
        $arg = $arg.Trim("'", '"').Trim()
        if (-not $arg) { return $false }
        # an id runs as typed - chatrm asks itself where part of one names
        # several - and is never scoped to a project
        if ($arg -match '^[0-9a-fA-F]{6,}(-[0-9a-fA-F-]*)?$') { return $false }
        if (-not (Test-Path -LiteralPath $script:ChatIndexPath)) { return $false }

        $rows = @(Select-ChatInProject @(Get-ChatIndex | Where-Object { $_.Title -ne '(empty)' -and -not $_.Hidden }))
        if (-not $rows) { return $false }
        # a title typed in full is a decision, however many others contain it
        foreach ($r in $rows) {
            if ($r.Title.Equals($arg, [StringComparison]::OrdinalIgnoreCase)) { return $false }
        }
        foreach ($r in $rows) {
            if ($r.Title.IndexOf($arg, [StringComparison]::OrdinalIgnoreCase) -ge 0) { return $true }
        }
        return $false
    }
    catch { return $false }
}
