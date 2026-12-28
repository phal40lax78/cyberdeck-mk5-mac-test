# tests/vectors/cli-cache.ps1: native/vectors/cli-cache.json, where each
# Claude chat stands with its prompt cache (Get-ChatCacheState, which
# native/overlay/cli/src/cmd/cache.rs answers and replays).
#
# input {cwd, [allProjects], chats (cli-find.ps1's), [busy: [ids]]} ->
# [[id, state, lastAt, ttl minutes, expires, seconds left, tokens]], '' where
# there is none.

function Invoke-NvCcs($In, [string]$Data) {
    $clock = Get-NvCfdClock
    $now = [datetime]::Parse($clock.now, $script:NvInv, [System.Globalization.DateTimeStyles]::RoundtripKind).ToLocalTime()
    $rows = New-NvCfdRows $In $Data $now
    function Sync-ChatIndex { param([string[]]$Provider, [switch]$Force) $rows }
    $live = @(if (Get-NvHas $In 'busy') { foreach ($s in @($In.busy)) { [pscustomobject]@{ SessionId = [string]$s; Status = 'busy' } } })
    $time = { param($t) if ($null -eq $t) { '' } else { $t.ToString('yyyy-MM-dd HH:mm:ss') } }
    $found = @(Get-ChatCacheState -AllProjects:(Get-NvHas $In 'allProjects') -Cwd ([string]$In.cwd) -Live $live)
    return , [object[]]@(foreach ($c in $found) {
            , [object[]]@([string]$c.Id, [string]$c.State, (& $time $c.LastAt),
                $(if ($c.Ttl) { [string][int]$c.Ttl.TotalMinutes } else { '' }), (& $time $c.ExpiresAt),
                [int][math]::Floor($c.Remaining.TotalSeconds), $(if ($null -eq $c.CachedTokens) { '' } else { [string]$c.CachedTokens }))
        })
}

Register-NvVector 'cli-cache' 'chatcache: Get-ChatCacheState: native/overlay/cli/src/cmd/cache.rs (tests/vectors/cli-cache.ps1)' -Cases {
    function reply($at, $made, $read, $hour, $extra = '') {
        "{`"type`":`"assistant`",$extra`"timestamp`":`"$at`",`"message`":{`"role`":`"assistant`",`"usage`":{`"cache_creation_input_tokens`":$made,`"cache_read_input_tokens`":$read,`"cache_creation`":{`"ephemeral_1h_input_tokens`":$hour}}}}"
    }
    function user($at, $extra = '') { "{`"type`":`"user`",$extra`"timestamp`":`"$at`",`"message`":{`"role`":`"user`",`"content`":`"go`"}}" }
    # now is 03:00:00Z
    $chats = @(
        (New-NvCfdChat 'c/warm5.jsonl' 'warm five' @{ ago = 120; lines = @((user '2026-11-02T02:57:00Z'), (reply '2026-11-02T02:58:00.500Z' 100 900 0)) }),
        (New-NvCfdChat 'c/warm60.jsonl' 'warm hour' @{ ago = 1800; lines = @((user '2026-11-02T02:20:00Z'), (reply '2026-11-02T02:21:00Z' 5000 0 5000), (user '2026-11-02T02:29:00Z'), (reply '2026-11-02T02:30:00Z' 10 5000 0)) }),
        (New-NvCfdChat 'c/cold5.jsonl' 'cold five' @{ ago = 900; lines = @((user '2026-11-02T02:44:00Z'), (reply '2026-11-02T02:45:00Z' 1 2 0)) }),
        (New-NvCfdChat 'c/nothing.jsonl' 'nothing cached' @{ ago = 100; lines = @((reply '2026-11-02T02:59:00Z' 0 0 0)) }),
        (New-NvCfdChat 'c/noreply.jsonl' 'no reply' @{ ago = 100; lines = @((user '2026-11-02T02:59:00Z')) }),
        (New-NvCfdChat 'c/skip.jsonl' 'left out records' @{ ago = 60; lines = @((user '2026-11-02T02:55:00Z'), (reply '2026-11-02T02:56:00Z' 7 3 0),
                    (user '2026-11-02T02:58:00Z' '"isSidechain":true,'), (reply '2026-11-02T02:59:00Z' 9 9 0 '"isSidechain":true,'), (reply '2026-11-02T02:59:30Z' 9 9 0 '"model":"<synthetic>",')) }),
        (New-NvCfdChat 'c/cut.jsonl' 'a cut record' @{ ago = 60; lines = @('{"type":"assistant","timestamp":"2026-11-02T02:59:00Z","message":{"usage":{"cache_creation_input_tokens":11,"cache_read_input_tokens":22,"cache_creation":{"ephemeral_1h_input_tokens":11') }),
        (New-NvCfdChat 'c/notsent.jsonl' 'no request in the file' @{ ago = 60; lines = @((reply '2026-11-02T02:59:00Z' 5 5 0)) }),
        (New-NvCfdChat 'c/hours.jsonl' 'over an hour, not read' @{ ago = 7200; lines = @((reply '2026-11-02T01:00:00Z' 5 5 5)) }),
        (New-NvCfdChat 'c/days.jsonl' 'over a day, left out' @{ ago = 90000 }),
        (New-NvCfdChat 'c/busyold.jsonl' 'at work, however old' @{ ago = 90000; lines = @((user '2026-11-01T02:00:00Z'), (reply '2026-11-01T02:00:05Z' 1 1 0)) }),
        (New-NvCfdChat 'c/busy.jsonl' 'at work' @{ ago = 5; lines = @((user '2026-11-02T02:59:50Z'), (reply '2026-11-02T02:59:55Z' 2000 30000 2000)) }),
        (New-NvCfdChat 'c/twin-b.jsonl' 'twin' @{ ago = 7200 }),
        (New-NvCfdChat 'c/twin-a.jsonl' 'twin' @{ ago = 7200 }),
        (New-NvCfdChat 'c/hidden.jsonl' 'hidden' @{ ago = 60; hidden = $true }),
        (New-NvCfdChat 'c/other.jsonl' 'another project' @{ group = 'D--other'; ago = 60 }))
    [ordered]@{ name = 'busy, then warm by time left, then cold'; input = [ordered]@{ cwd = 'D:\work\app'; chats = $chats; busy = @('cbusyjsonl', 'cbusyoldjsonl') } }
    [ordered]@{ name = '-AllProjects'; input = [ordered]@{ cwd = 'D:\work\app'; allProjects = $true; chats = $chats } }
} -Expect {
    param($In, $Name)
    $data = Enter-NvData $Name
    $clock = Get-NvCfdClock
    Use-NvCulture 'en-US' { Use-NvTimeZone $clock.zone { Use-NvClock $clock.now { Invoke-NvCcs $In $data } } }
}
