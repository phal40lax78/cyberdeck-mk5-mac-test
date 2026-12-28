# tests/vectors/cli-digest.ps1: native/vectors/cli-digest.json, what
# chatdigest says each chat did (native/overlay/cli/src/cmd/digest.rs, which
# replays it), and the times -Since reads as.
#
# input {kind: since, text} -> the time it means, '' for none. A clock time
# is not here: ConvertFrom-ChatqWhen puts it on the machine's own day.
# input {kind: digest, cwd, since, [allProjects], chats (cli-find.ps1's),
# [status: [[id, status]]], [log: [lines of jobs.log]], [jobs: [{id, seq,
# title, sessionId}]]} -> [total, [[provider, id, title, folder, when, state,
# last prompt, [queue]]]].

function Invoke-NvCdg($In, [string]$Data) {
    $clock = Get-NvCfdClock
    $now = [datetime]::Parse($clock.now, $script:NvInv, [System.Globalization.DateTimeStyles]::RoundtripKind).ToLocalTime()
    if ([string]$In.kind -eq 'since') {
        $at = ConvertTo-ChatDigestSince ([string]$In.text)
        if ($null -eq $at) { return '' }
        return $at.ToString('yyyy-MM-dd HH:mm:ss')
    }
    $rows = New-NvCfdRows $In $Data $now
    if (Get-NvHas $In 'log') {
        $null = New-Item -ItemType Directory -Path $script:ChatqLogDir -Force
        [IO.File]::WriteAllText((Join-Path $script:ChatqLogDir 'jobs.log'), ((@($In.log) -join "`r`n") + "`r`n"), $script:NvUtf8)
    }
    if (Get-NvHas $In 'jobs') {
        $null = New-Item -ItemType Directory -Path $script:ChatqQueueDir -Force
        foreach ($j in @($In.jobs)) {
            [IO.File]::WriteAllText((Join-Path $script:ChatqQueueDir "$($j.id).json"), ($j | ConvertTo-Json -Compress), $script:NvUtf8)
        }
    }
    function Sync-ChatIndex { param([string[]]$Provider, [switch]$Force) $rows }
    $select = ${function:Select-ChatInProject}
    function Select-ChatInProject { param([object[]]$Rows, [switch]$AllProjects) & $select $Rows -AllProjects:$AllProjects -Cwd ([string]$In.cwd) }
    $live = @(if (Get-NvHas $In 'status') { foreach ($s in @($In.status)) { [pscustomobject]@{ SessionId = [string]$s[0]; Status = [string]$s[1] } } })
    $since = ConvertTo-ChatDigestSince ([string]$In.since)
    $d = Get-ChatDigest -Since $since -AllProjects:(Get-NvHas $In 'allProjects') -Live $live
    $items = @(foreach ($c in @($d.Items)) {
            , [object[]]@([string]$c.Provider, [string]$c.Id, [string]$c.Title, [string]$c.Leaf,
                $c.When.ToString('yyyy-MM-dd HH:mm'), [string]$c.State, [string]$c.Prompt, [object[]]@($c.Queue | ForEach-Object { [string]$_ }))
        })
    return , [object[]]@([int]$d.Total, [object[]]$items)
}

Register-NvVector 'cli-digest' 'chatdigest: -Since''s times and Get-ChatDigest: native/overlay/cli/src/cmd/digest.rs (tests/vectors/cli-digest.ps1)' -Cases {
    foreach ($t in @('1d', '12h', '90m', '45', ' 2h ', '0m', '', 'soon', '-1h', '1d 2h')) {
        [ordered]@{ name = "since '$t'"; input = [ordered]@{ kind = 'since'; text = $t } }
    }
    $cwdLine = '{"type":"user","cwd":"D:\\work\\app","message":{"role":"user","content":"hi"}}'
    $chats = @(
        (New-NvCfdChat 'd/busy.jsonl' 'At work now' @{ ago = 60; first = @('one'); last = @('one', 'the latest prompt'); lines = @($cwdLine) }),
        (New-NvCfdChat 'd/wait.jsonl' 'Waits' @{ ago = 3600; lines = @('{"cwd":"d:\\work\\app"}', '{"cwd":"D:\\work\\app\\sub"}') }),
        (New-NvCfdChat 'd/idle.jsonl' 'Idle one' @{ ago = 7200 }),
        (New-NvCfdChat 'd/old.jsonl' 'Too old' @{ ago = 200000 }),
        (New-NvCfdChat 'd/hidden.jsonl' 'Hidden' @{ ago = 100; hidden = $true }),
        (New-NvCfdChat 'd/codex.jsonl' 'A codex chat' @{ provider = 'codex'; group = 'app'; cwd = 'D:\work\app\'; ago = 5000 }),
        (New-NvCfdChat 'd/other.jsonl' 'Another project' @{ group = 'D--other'; ago = 30 }))
    $log = @(
        "2026-11-01T10:00:00+09:00  #3 queued (continue) $(U '\u00B7') Idle one",
        "2026-11-02T09:00:00+09:00  #1 queued (prompt) $(U '\u00B7') At work now",
        "2026-11-02T09:05:00+09:00  #1 running $(U '\u00B7') At work now",
        "2026-11-02T09:30:00+09:00  #1 done $(U '\u00B7') At work now",
        "2026-11-02T10:00:00+09:00  #2 queued (prompt) $(U '\u00B7') Waits",
        "2026-11-02T10:10:00+09:00  #2 failed - the run said no: and then a long tail of words past forty $(U '\u00B7') Waits",
        "2026-11-02T10:20:00+09:00  #2 queued - limited mid-run, goes again $(U '\u00B7') Waits",
        "2026-11-02T11:00:00+09:00  #4 queued (prompt) $(U '\u00B7') Renamed since",
        'not a line of the log',
        "2026-11-02T11:30:00+09:00  #5 skipped - busy $(U '\u00B7') idle ONE")
    $jobs = @(
        [ordered]@{ id = 'job4'; seq = 4; title = 'Renamed since'; sessionId = 'dwaitjsonl' })
    $full = [ordered]@{ kind = 'digest'; cwd = 'D:\work\app'; since = '1d'; chats = $chats; status = @(@('DBUSYJSONL', 'busy'), @('dwaitjsonl', 'waiting'), @('didlejsonl', 'idle')); log = $log; jobs = $jobs }
    [ordered]@{ name = 'this project: states, folders, last prompts and the queue''s moves'; input = $full }
    $all = [ordered]@{ kind = 'digest'; cwd = 'D:\work\app'; since = '3d'; allProjects = $true; chats = $chats }
    [ordered]@{ name = '-AllProjects, three days, no log'; input = $all }
    $many = @(foreach ($i in 1..10) { New-NvCfdChat "n/c$i.jsonl" "chat $i" @{ ago = 100 * $i } })
    [ordered]@{ name = 'eight of ten shown'; input = [ordered]@{ kind = 'digest'; cwd = 'D:\work\app'; since = '1h'; chats = $many } }
    [ordered]@{ name = 'nothing since then'; input = [ordered]@{ kind = 'digest'; cwd = 'D:\work\app'; since = '1m'; chats = $many } }
} -Expect {
    param($In, $Name)
    $data = Enter-NvData $Name
    $clock = Get-NvCfdClock
    Use-NvCulture 'en-US' { Use-NvTimeZone $clock.zone { Use-NvClock $clock.now { Invoke-NvCdg $In $data } } }
}
