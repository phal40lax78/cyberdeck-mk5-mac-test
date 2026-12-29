# tests/vectors/cli-complete.ps1: native/vectors/cli-complete.json. Tab's
# rows of a chat's title as the completer, the cycler and Enter's check of a
# part-typed title built them (tests/vectors/oracle/complete.ps1, frozen),
# which chatq-cli's `complete` (native/overlay/cli/src/cmd/tab.rs, whose tests
# read the file) must give too.
#
# A case is an index (rows, saved with Save-ChatIndex), the folder stood in,
# what was typed and the switches. The clock is pinned, the console's width is
# the case's: $Host cannot be stood in for, so the menu row's function is
# taken again with the width in its place.

function New-NvCompleteRow {
    param([string]$Provider, [string]$Id, [string]$Title, [string]$When, [string]$Group = 'C--Windows', [string]$Cwd, [bool]$Hidden,
        [string[]]$First = @('what was asked first'), [string[]]$Last = @('what was asked first'))
    # as Describe writes it: local time with its offset (India, the clock's zone here)
    $When = [DateTimeOffset]::Parse($When, [System.Globalization.CultureInfo]::InvariantCulture).ToOffset([TimeSpan]::FromMinutes(330)).ToString("o")
    return [ordered]@{ provider = $Provider; id = $Id; title = $Title; when = $When; group = $Group; cwd = $Cwd; hidden = $Hidden; first = $First; last = $Last }
}

Register-NvVector -Name 'cli-complete' -About 'Tab''s rows of a chat''s title, frozen (tests/vectors/oracle/complete.ps1), and chatq-cli''s complete after them (native/overlay/cli/src/cmd/tab.rs): the input''s index rows, stood in cwd with word typed, the switches queue, new, all and wide, the console width wide, the clock at now. titles: the completer''s rows, each [value, text, tip]. cycle: the cycler''s candidates, each [what goes on the line, the chat''s id]. partial: whether Enter fills the match in.' -Cases {
    $ko = -join ([char[]]@(0xD55C, 0xAE00, 0x20, 0xC81C, 0xBAA9))
    $smart = 'it' + [char]0x2019 + 's $done {now}'
    $rows = @(
        (New-NvCompleteRow claude 'aaaa1111-1111-4111-8111-111111111111' 'Parser rewrite' '2026-10-15T08:00:00.0000000Z' -First @("port the parser`n  and the lexer", 'second', 'third') -Last @('now the tests', 'then commit'))
        (New-NvCompleteRow claude 'bbbb2222-1111-4111-8111-111111111111' 'parser REWRITE' '2026-10-12T08:00:00.0000000Z')
        (New-NvCompleteRow claude 'cccc3333-1111-4111-8111-111111111111' $smart '2026-10-15T08:59:30.0000000Z')
        (New-NvCompleteRow claude 'dddd4444-1111-4111-8111-111111111111' "Tom's notes" '2026-09-01T08:00:00.0000000Z' -First @() -Last @())
        (New-NvCompleteRow claude 'eeee5555-1111-4111-8111-111111111111' ($ko * 9) '2024-01-01T08:00:00.0000000Z' -First @($ko * 40) -Last @($ko * 40))
        (New-NvCompleteRow claude 'ffff6666-1111-4111-8111-111111111111' 'add the sparse parser' '2026-10-14T08:00:00.0000000Z' -First @('x' * 120))
        (New-NvCompleteRow claude '99990000-1111-4111-8111-111111111111' 'Hidden subagent' '2026-10-15T07:00:00.0000000Z' -Hidden $true)
        (New-NvCompleteRow claude '88880000-1111-4111-8111-111111111111' '(empty)' '2026-10-15T07:30:00.0000000Z')
        (New-NvCompleteRow claude '77770000-1111-4111-8111-111111111111' 'Elsewhere parser' '2026-10-15T08:58:00.0000000Z' -Group 'D--other')
        (New-NvCompleteRow copilot '66660000-1111-4111-8111-111111111111' 'Copilot panel chat' '2026-10-15T06:00:00.0000000Z' -Group 'Windows')
        (New-NvCompleteRow codex '55550000-1111-4111-8111-111111111111' 'Codex parser' '2026-10-15T05:00:00.0000000Z' -Group 'Windows' -Cwd 'C:\Windows')
        (New-NvCompleteRow copilotcli '44440000-1111-4111-8111-111111111111' 'Copilot CLI parser' '2026-10-13T05:00:00.0000000Z' -Group 'Windows' -Cwd 'C:\Windows')
    )
    $case = {
        param([string]$Name, [string]$Word, [System.Collections.IDictionary]$More, [object[]]$Index = $rows)
        $in = [ordered]@{ cwd = 'C:\Windows'; word = $Word; queue = $false; new = $false; all = $false; wide = $false; width = 100
            now = '2026-10-15T09:00:00.0000000Z'; rows = @($Index) }
        if ($More) { foreach ($k in $More.Keys) { $in[$k] = $More[$k] } }
        [ordered]@{ name = $Name; input = $in }
    }
    & $case 'nothing typed' ''
    & $case 'a prefix, two chats of one title' 'Pars'
    & $case 'a quote typed before it' "'Pars"
    & $case 'only in the middle' 'parser'
    & $case 'no such title' 'zzz'
    & $case 'typographic quote, dollar and braces' 'it'
    & $case 'an apostrophe' 'Tom'
    & $case 'Korean, at 80' (-join ([char[]]@(0xD55C))) @{ width = 80 }
    & $case 'an id' 'bbbb'
    & $case 'hex that is a title and no id' 'add'
    & $case 'an id of another project' '7777'
    & $case 'all shows a subagent''s' 'Hidden' @{ all = $true }
    & $case 'without all it does not' 'Hidden'
    & $case 'every project' 'Elsewhere' @{ wide = $true }
    & $case 'another project alone is offered none here' 'Elsewhere'
    & $case 'a queue has no VS Code Copilot' 'Copilot' @{ queue = $true }
    & $case 'chatrm has both' 'Copilot'
    & $case 'a queue number is not a title' '3' @{ queue = $true }
    & $case 'a new chat has no title yet' 'Pars' @{ queue = $true; new = $true }
    & $case 'a narrow console' 'Pars' @{ width = 40 }
    & $case 'a very narrow console' 'Pars' @{ width = 10 }
    & $case 'a wide console' 'add' @{ width = 220 }
    & $case 'no index yet' 'Pars' $null @()
    & $case 'a title typed whole' 'parser rewrite'
} -Expect {
    param($In, $Name)
    . (Join-Path (Join-Path $root 'tests\vectors\oracle') 'complete.ps1')
    $null = Enter-NvData $Name
    function Get-ChatAge {
        param([datetime]$When)
        $s = ((Get-Date) - $When).TotalSeconds
        if ($s -lt 60) { return 'now' }
        if ($s -lt 3600) { return "$([math]::Floor($s / 60))m" }
        if ($s -lt 86400) { return "$([math]::Floor($s / 3600))h" }
        if ($s -lt 2592000) { return "$([math]::Floor($s / 86400))d" }
        if ($s -lt 31536000) { return "$([math]::Floor($s / 2592000))mo" }
        return "$([math]::Floor($s / 31536000))y"
    }
    $menu = ${function:Format-ChatMenuRow}.ToString().Replace('$Host.UI.RawUI.WindowSize.Width', [string][int]$In.width)
    Set-Item -Path function:Format-ChatMenuRow -Value ([scriptblock]::Create($menu))
    $was = Get-Location
    Set-Location -LiteralPath ([string]$In.cwd)
    try {
        Use-NvTimeZone 'India Standard Time' {
            Use-NvClock ([string]$In.now) {
                $index = @($In.rows | Where-Object { $_ } | ForEach-Object {
                        [pscustomobject]@{ Provider = $_.provider; Path = "C:\nv\$($_.id).jsonl"; Size = 1; Mtime = 1; Id = $_.id; Title = $_.title; Titled = 'ai'
                            Group = $_.group; Cwd = $_.cwd; NoCwd = $false; Hidden = [bool]$_.hidden; When = $_.when; First = @($_.first); Last = @($_.last) } })
                if ($index) { Save-ChatIndex $index }
                elseif (Test-Path -LiteralPath $script:ChatIndexPath) { Remove-Item -LiteralPath $script:ChatIndexPath -Force }
                $script:ChatIndexStamp = $null
                $bound = @{}
                if ($In.new) { $bound['New'] = '.' }
                if ($In.all) { $bound['All'] = $true }
                if ($In.wide) { $bound['AllProjects'] = $true }
                $cmd = if ($In.queue) { 'chatq' } else { 'chatrm' }
                $titles = @(& $script:ChatTitleCompleter $cmd 'Target' ([string]$In.word) $null $bound | Where-Object { $_ })
                $word = ([string]$In.word).Trim("'", '"')
                $byId = $false
                $cycle = @(Get-ChatOracleCycleRows $word ([ref]$byId) -Queue:([bool]$In.queue) | Where-Object { $_ })
                return [ordered]@{
                    titles  = @(foreach ($t in $titles) { , @($t.CompletionText, $t.ListItemText, $t.ToolTip) })
                    cycle   = @(foreach ($r in $cycle) { , @($(if ($byId) { $r.Id } else { "'" + ($r.Title -replace "(['\u2018-\u201B])", '$1$1') + "'" }), $r.Id) })
                    partial = [bool](Test-ChatOraclePartialTarget "chatrm $word")
                }
            }
        }
    }
    finally { Set-Location -LiteralPath $was.Path }
}
