# tests/vectors/cli-list.ps1: native/vectors/cli-list.json. chatqlist's text
# as Write-ChatqList (src/alerts.ps1) writes it, which chatq-cli's chatqlist
# (native/overlay/cli/src/cmd/qlist.rs, whose tests read the file) must write
# too: the rows, when each job sends, the usage, the status pages, the
# auto-continue line and the chats cut off. A line is its pieces, each
# "[<colour>]text", the colour empty for none.
#
# Everything a case reads is in its own data/: the queue, state.json and the
# rest, data/home as $HOME, data/claude as the Claude folder, data/codex as
# the Codex one. Jobs are recipes, as tests/vectors/board.ps1's.
#
# Two functions are given over the pinned clock, as they ask the machine:
# Get-ChatAge ([datetime]::Now) and Get-ChatqWidth (the console).

function New-NvListCase {
    # one case: the clock in $Zone and $Culture, the console's width and what
    # else runs; $More the files and the rest
    param([string]$Name, [System.Collections.IDictionary]$More, [string]$Culture = 'en-US', [string]$Zone = 'India Standard Time', [int]$Off = 330,
        [int]$Width = 100, [bool]$Watcher = $true, [bool]$Overlay, [bool]$All)
    $in = [ordered]@{ culture = $Culture; zone = $Zone; utcOffsetMinutes = $Off; now = '2026-10-15T09:00:00.0000000Z'
        width = $Width; watcherRuns = $Watcher; overlayRuns = $Overlay; all = $All }
    if ($More) { foreach ($k in $More.Keys) { $in[$k] = $More[$k] } }
    return [ordered]@{ name = $Name; input = $in }
}

function New-NvListFile {
    # data/<path>, its lines each ended by LF, last written at $Mtime
    param([string]$Path, [string[]]$Lines, [string]$Mtime = '2026-10-15T08:30:00.0000000Z')
    return [ordered]@{ path = $Path; lines = $Lines; mtime = $Mtime }
}

function New-NvListCut {
    # a transcript the limit (or a 529) ended, the chat named $Title
    param([int]$N, [string]$Title, [string]$At = '2026-10-15T08:30:00.0000000Z', [switch]$Overloaded)
    $id = "$N$N$N$N$N$N$N$N-1111-4111-8111-111111111111"
    $u = '{"type":"user","message":{"role":"user","content":"go on"},"uuid":"u-' + $N + '","timestamp":"' + $At + '","cwd":"D:\\work","sessionId":"' + $id + '"}'
    $t = '{"type":"ai-title","aiTitle":"' + $Title + '","sessionId":"' + $id + '"}'
    $err = if ($Overloaded) { '"error":"server_error","apiErrorStatus":529' }
    else { '"error":"rate_limit","quotaLimits":{"status":"rejected","resetsAt":1792065600,"rateLimitType":"five_hour"}' }
    $text = if ($Overloaded) { 'API Error: 529 Overloaded.' } else { "You've hit your session limit" }
    $l = '{"type":"assistant","uuid":"lim-' + $N + '","timestamp":"' + $At + '","message":{"model":"<synthetic>","role":"assistant","content":[{"type":"text","text":"' +
        $text + '"}]},"isApiErrorMessage":true,' + $err + ',"cwd":"D:\\work","sessionId":"' + $id + '"}'
    return (New-NvListFile "claude/projects/D--work/$id.jsonl" @($u, $t, $l) $At)
}

function Get-NvListRows {
    # a row of each kind: a queued job of each wait, a long prompt, files, a
    # repeat, worktrees, jobs that need you or failed, and ended ones
    $jobs = @(
        (New-NvBoardJob 1 'running' ([ordered]@{ title = 'fix the build'; chatWhen = '2026-10-15T08:00:00.0000000Z'; startedAt = '2026-10-15T08:45:00.0000000Z'; permitWaiting = [ordered]@{ tool = 'Bash'; until = '2026-10-15T09:30:00.0000000Z' } })),
        (New-NvBoardJob 2 'queued' ([ordered]@{ title = 'refactor'; kind = 'continue'; promptFile = $null; auto = $true; chatWhen = '2026-10-14T09:00:00.0000000Z' })),
        (New-NvBoardJob 3 'queued' ([ordered]@{ title = 'docs'; first = '2026-10-15T08:30:00.0000000Z'; chatWhen = '2026-08-01T09:00:00.0000000Z' })),
        (New-NvBoardJob 4 'queued' ([ordered]@{ title = 'port the parser'; provider = 'codex'; every = '2h'; chatWhen = '2024-01-01T09:00:00.0000000Z' })),
        (New-NvBoardJob 5 'queued' ([ordered]@{ title = 'tests'; provider = 'codex'; every = 'weekdays 09:00'; worktree = [ordered]@{ branch = 'chatq/5' } })),
        (New-NvBoardJob 6 'queued' ([ordered]@{ title = 'notes'; worktree = [ordered]@{ path = 'x' }; chatWhen = '2026-10-15T08:59:30.0000000Z' })),
        (New-NvBoardJob 7 'queued' ([ordered]@{ title = 'later'; notBefore = '2026-10-16T11:00:00.0000000Z' })),
        (New-NvBoardJob 8 'needs-input' ([ordered]@{ title = 'merge'; result = [ordered]@{ kind = 'question'; reason = ('asks which branch to take ' * 6) } })),
        (New-NvBoardJob 9 'failed' ([ordered]@{ title = 'installer'; result = [ordered]@{ kind = 'error'; reason = 'exit 1' } })),
        (New-NvBoardJob 10 'done' ([ordered]@{ title = 'changelog'; endedAt = '2026-10-15T07:00:00.0000000Z'; result = [ordered]@{ kind = 'done'; excerpt = 'wrote it' } })),
        (New-NvBoardJob 11 'skipped' ([ordered]@{ title = ('a very long title that goes on and on ' * 3); endedAt = '2026-10-15T06:00:00.0000000Z'; result = [ordered]@{ reason = 'answered in the chat' } })),
        (New-NvBoardJob 12 'done' ([ordered]@{ title = 'old one'; endedAt = '2026-10-12T09:00:00.0000000Z'; worktree = [ordered]@{ branch = 'chatq/12' } })),
        (New-NvBoardJob 13 'cancelled')
    )
    $korean = -join ([char[]]@(0xD55C, 0xAE00))
    $prompts = [ordered]@{
        'p1.md' = "Run the tests and fix what fails.`nThen commit."
        'p3.md' = ('Write the docs for the parser and the lexer, at length. ' * 30)
        'p4.md' = ($korean * 60)
        'p5.md' = "`n`n   indented first line   `n"
    }
    return (New-NvBoardInput $jobs $prompts $null ([ordered]@{ files = @(
                    (New-NvListFile 'queue/j6/a.png' @('a')), (New-NvListFile 'queue/j6/b.txt' @('b')), (New-NvListFile 'queue/j9/c.txt' @('c'))) }))
}

function Get-NvListUsage {
    # Claude's cache an hour old, the overlay's fresher figure, Codex's
    # rollout and a limit held on Claude's week
    param([int]$AgoMin = 2, [double]$Five = 62, [string]$FiveReset = '2026-10-15T11:00:00.0000000Z', [switch]$NoLive)
    $ms = { param($s) [DateTimeOffset]::Parse($s, [System.Globalization.CultureInfo]::InvariantCulture).ToUnixTimeMilliseconds() }
    $at = (& $ms '2026-10-15T09:00:00Z') - 60000 * $AgoMin
    $cache = '{"cachedUsageUtilization":{"fetchedAtMs":' + ((& $ms '2026-10-15T08:00:00Z')) + ',"utilization":{"limits":[{"kind":"session","percent":37,"resets_at":"2026-10-15T11:00:00Z"},{"kind":"weekly_all","percent":100,"resets_at":"2026-10-18T11:00:00Z"}]}}}'
    $live = @(
        [ordered]@{ provider = 'Claude'; source = 'live'; at = $at; windows = @(
                [ordered]@{ label = '5h'; percent = $Five; resetsAt = (& $ms $FiveReset) },
                [ordered]@{ label = 'week'; percent = 100; resetsAt = (& $ms '2026-10-18T11:00:00Z'); limited = $true },
                [ordered]@{ label = 'Fable week'; percent = 12.5; resetsAt = (& $ms '2026-10-14T11:00:00Z') }) },
        [ordered]@{ provider = 'Copilot'; source = 'live'; at = $at; windows = @([ordered]@{ label = 'month'; percent = 55.5; resetsAt = $null }) },
        [ordered]@{ provider = 'Antigravity'; source = 'live'; at = (& $ms '2026-10-14T09:00:00Z'); windows = @([ordered]@{ label = 'week'; percent = 90; resetsAt = (& $ms '2026-10-16T09:00:00Z') }) }
    )
    if ($NoLive) { $live = @() }
    return [ordered]@{
        overlay = [ordered]@{ header = [ordered]@{ usage = $live } }
        files = @((New-NvListFile 'claude/.claude.json' @($cache)))
    }
}

function Get-NvListService {
    param([bool]$On = $true, [int]$AgoMin = 2)
    $ms = { param($s) [DateTimeOffset]::Parse($s, [System.Globalization.CultureInfo]::InvariantCulture).ToUnixTimeMilliseconds() }
    $at = (& $ms '2026-10-15T09:00:00Z') - 60000 * $AgoMin
    $p = @(
        [ordered]@{ provider = 'claude'; page = 'https://status.claude.com'; label = 'Claude Code'; at = $at; status = 'major_outage'
            incidents = @([ordered]@{ name = 'Elevated errors'; link = 'https://stspg.io/x'; since = (& $ms '2026-10-15T08:10:00Z') }) },
        [ordered]@{ provider = 'codex'; page = 'https://status.openai.com'; label = ''; worst = 'Codex CLI'; at = $at; status = 'degraded_performance'
            incidents = @([ordered]@{ name = 'Slow'; link = 'http://plain' }) },
        [ordered]@{ provider = 'other'; at = $at; status = 'under_maintenance' },
        [ordered]@{ provider = 'fine'; page = 'https://fine'; at = $at; status = 'operational' }
    )
    return [ordered]@{ overlay = [ordered]@{ header = [ordered]@{ service = [ordered]@{ on = $On; checkedAt = $at; providers = $p } } } }
}

Register-NvVector -Name 'cli-list' -About 'chatqlist as Write-ChatqList (src/alerts.ps1) writes it, golden, and chatq-cli''s chatqlist after it (native/overlay/cli/src/cmd/qlist.rs): the input''s job recipes, prompts, state.json, config.json, overlay.json and files in a data/ of its own (data/home $HOME, data/claude the Claude folder, data/codex Codex''s), data/watcher.lock and data/overlay.lock held where watcherRuns and overlayRuns say, the clock at now in zone and the culture whose --culture argument the answer carries, the console width wide, -All where all. lines: what Write-Host wrote, a line as its pieces, each "[colour]text".' -Cases {
    $rows = Get-NvListRows
    New-NvListCase 'every row' $rows
    New-NvListCase 'every row, the watcher stopped' $rows -Watcher $false
    New-NvListCase 'every row, narrow' $rows -Width 40
    New-NvListCase 'every row, wide' $rows -Width 171
    New-NvListCase 'every row, all the finished ones' $rows -All $true
    foreach ($c in 'de-DE', 'fi-FI', 'hi-IN') { New-NvListCase "every row, $c, Lima" $rows $c 'SA Pacific Standard Time' -300 }
    New-NvListCase 'nothing queued' $null -Watcher $false
    New-NvListCase 'lanes and when each job sends' (Get-NvBoardFull)
    New-NvListCase 'slots and jobs due together' (Get-NvBoardClocks)
    New-NvListCase 'usage: live over the cache, a full week, a limit held' (New-NvBoardInput @((New-NvBoardJob 1 'queued')) $null ([ordered]@{
                blocked = [ordered]@{ claude = [ordered]@{ until = '2026-10-18T11:00:00.0000000Z'; type = 'weekly'; source = 'probe' } } }) (Get-NvListUsage))
    New-NvListCase 'usage: runs out before the reset' (Get-NvListUsage -Five 80 -FiveReset '2026-10-15T12:00:00Z')
    New-NvListCase 'usage: an old figure, stale, no pace' (Get-NvListUsage -AgoMin 30 -Five 80 -FiveReset '2026-10-15T12:00:00Z')
    New-NvListCase 'usage: the cache alone' (Get-NvListUsage -NoLive)
    New-NvListCase 'usage, de-DE' (Get-NvListUsage -Five 100) 'de-DE'
    New-NvListCase 'status pages with an incident' (Get-NvListService) -Overlay $true
    New-NvListCase 'status pages, no overlay runs' (Get-NvListService)
    New-NvListCase 'status pages off' (Get-NvListService $false) -Overlay $true
    New-NvListCase 'status pages, readings too old' (Get-NvListService $true 11) -Overlay $true

    $cuts = @((New-NvListCut 1 'first chat'), (New-NvListCut 2 'the overloaded one' '2026-10-15T08:00:00.0000000Z' -Overloaded),
        (New-NvListCut 3 'third' '2026-10-15T07:00:00.0000000Z'), (New-NvListCut 4 'fourth' '2026-10-15T06:00:00.0000000Z'),
        (New-NvListCut 5 'fifth' '2026-10-15T05:00:00.0000000Z'), (New-NvListCut 6 'too old' '2026-10-14T05:00:00.0000000Z'))
    $queuedAuto = @((New-NvBoardJob 1 'queued' ([ordered]@{ kind = 'continue'; auto = $true; promptFile = $null; sessionId = '33333333-1111-4111-8111-111111111111' })))
    foreach ($mode in 'ask', 'off', 'on') {
        foreach ($ov in $false, $true) {
            New-NvListCase "cut off, auto-continue $mode, overlay $ov" (New-NvBoardInput $queuedAuto $null $null ([ordered]@{
                        config = [ordered]@{ autoContinue = $mode }; files = $cuts })) -Overlay $ov -Watcher $false
        }
    }
    $prefs = New-NvListFile 'auto-continue.json' @('{"chats":{"11111111-1111-4111-8111-111111111111":{"auto":"never"},"22222222-1111-4111-8111-111111111111":{"auto":"always"},"99999999-1111-4111-8111-111111111111":{"auto":"never"}}}')
    foreach ($mode in 'ask', 'off') {
        New-NvListCase "chats set otherwise, auto-continue $mode" ([ordered]@{ config = [ordered]@{ autoContinue = $mode }; files = @($prefs) })
    }
    New-NvListCase 'chats set otherwise, cut off' ([ordered]@{ config = [ordered]@{ autoContinue = 'on' }; files = @(@($cuts)[0..1] + $prefs) }) -Overlay $true
} -Expect {
    param($In, $Name)
    $clData = Enter-NvData $Name
    $clHome = Join-Path $clData 'home'
    $clWas = $script:ChatClaudeHome, $script:ChatCodexHome, $env:CLAUDE_CONFIG_DIR
    $script:ChatClaudeHome = Join-Path $clData 'claude'
    $script:ChatCodexHome = Join-Path $clData 'codex'
    $env:CLAUDE_CONFIG_DIR = $script:ChatClaudeHome
    function Get-ChatqHomeDir {
        param([string]$Provider, [string]$Override)
        if ($Override) { return $Override }
        return (Join-Path $clHome $(if ($Provider -eq 'codex') { '.codex' } else { '.claude' }))
    }
    function Get-ChatqWidth { [int]$In.width }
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
    $clLines = New-Object System.Collections.Generic.List[string]
    $clLine = New-Object System.Text.StringBuilder
    function Write-Host {
        param([Parameter(Position = 0)]$Object, $ForegroundColor, [switch]$NoNewline)
        if ("$Object" -ne '' -or $ForegroundColor) { [void]$clLine.Append("[$ForegroundColor]$Object") }
        if (-not $NoNewline) { $clLines.Add($clLine.ToString()); [void]$clLine.Clear() }
    }
    try {
        Use-NvCulture ([string]$In.culture) {
            Use-NvTimeZone ([string]$In.zone) {
                Use-NvClock ([string]$In.now) {
                    $null = New-Item -ItemType Directory -Path $script:ChatqQueueDir -Force
                    foreach ($clE in (Get-NvBoardList $In 'jobs')) {
                        Write-NvBoardText (Join-Path $script:ChatqQueueDir "j$([int]$clE.n).json") (ConvertTo-NvJson (Get-NvBoardJobFile $clE))
                    }
                    if ($In.PSObject.Properties['prompts']) {
                        foreach ($clP in $In.prompts.PSObject.Properties) { Write-NvBoardText (Join-Path $script:ChatqQueueDir $clP.Name) ([string]$clP.Value) }
                    }
                    foreach ($clF in (Get-NvBoardList $In 'fills')) {
                        Write-NvBoardText (Join-Path $script:ChatqQueueDir ([string]$clF.file)) (([string]$clF.unit) * [int]$clF.times)
                    }
                    if ($In.PSObject.Properties['state']) { Write-NvBoardText $script:ChatqStatePath (ConvertTo-NvJson $In.state) }
                    if ($In.PSObject.Properties['config']) { Write-NvBoardText $script:ChatqConfigPath (ConvertTo-NvJson $In.config) }
                    if ($In.PSObject.Properties['overlay']) { Write-NvBoardText $script:ChatOverlayPath (ConvertTo-NvJson $In.overlay) }
                    foreach ($clX in (Get-NvBoardList $In 'files')) {
                        $clF = Join-Path $clData ([string]$clX.path)
                        Write-NvBoardText $clF ((@($clX.lines) | ForEach-Object { [string]$_ + "`n" }) -join '')
                        [System.IO.File]::SetLastWriteTimeUtc($clF, [datetime]::Parse([string]$clX.mtime, $script:NvInv, [System.Globalization.DateTimeStyles]::RoundtripKind).ToUniversalTime())
                    }
                    $clLocks = @(
                        if ($In.watcherRuns) { [System.IO.File]::Open($script:ChatqLockPath, 'OpenOrCreate', 'ReadWrite', 'None') }
                        if ($In.overlayRuns) { [System.IO.File]::Open($script:ChatOverlayLockPath, 'OpenOrCreate', 'ReadWrite', 'None') })
                    try { $null = Write-ChatqList -All:([bool]$In.all) }
                    finally { foreach ($clL in $clLocks) { $clL.Dispose() } }
                    return [ordered]@{ culture = (Get-NvBoardCulture); lines = $clLines.ToArray() }
                }
            }
        }
    }
    finally { $script:ChatClaudeHome, $script:ChatCodexHome, $env:CLAUDE_CONFIG_DIR = $clWas }
}
