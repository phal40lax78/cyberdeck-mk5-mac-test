# tests/sections/usage.ps1: dot-sourced by tests/run-tests.ps1 in its turn,
# never on its own - it uses what the runner and the sections before it set.

Section 'usage'
# Read here again, not left as sandbox.ps1 set them when the whole run began:
# the stand-in replies' resets are ahead of these, and a run that got here
# hours on found its 5 hour window already reset.
$now = [DateTimeOffset]::UtcNow
$cxReset = '"resets_at":' + $future
$future = $now.AddHours(2).ToUnixTimeSeconds()
# the sandbox's Codex rollout holds the old one: moved on with the rest, its
# time on disk left as it was
$cxWritten = (Get-Item -LiteralPath $cxPath).LastWriteTime
[System.IO.File]::WriteAllText($cxPath, [System.IO.File]::ReadAllText($cxPath, $utf8).Replace($cxReset, '"resets_at":' + $future), $utf8)
(Get-Item -LiteralPath $cxPath).LastWriteTime = $cxWritten
$fetched = [DateTimeOffset]::Now.AddMinutes(-20).ToUnixTimeMilliseconds()
$cj = '{"numStartups":3,"cachedUsageUtilization":{"fetchedAtMs":' + $fetched + ',"utilization":{"limits":[' +
'{"kind":"session","percent":83,"resets_at":"' + $now.AddHours(2).ToString('o') + '","scope":null},' +
'{"kind":"weekly_all","percent":41,"resets_at":"' + $now.AddDays(3).ToString('o') + '","scope":null},' +
'{"kind":"weekly_scoped","percent":0,"resets_at":null,"scope":{"model":{"display_name":"Fable"}}}]}},"other":1}'
[System.IO.File]::WriteAllText((Join-Path $claudeHome '.claude.json'), $cj, $utf8)
$u = @(Get-ChatqUsage)
$ucl = @($u | Where-Object { $_.Provider -eq 'Claude' })[0]
$ucx = @($u | Where-Object { $_.Provider -eq 'Codex' })[0]
Check 'Claude''s usage from its own cache, with how old it is' ($ucl -and ($ucl.Parts -join ',') -eq '5h 83%,week 41%' -and $ucl.AsOf) "$($ucl.Parts -join ',') $($ucl.AsOf)"
# The endpoint's resets_at jitters around the reset: 12:59:59.855 read
# 21:59 in Seoul on one fetch and 22:00 on the next
$jit = @(ConvertFrom-ChatqUtilization ('{"limits":[{"kind":"session","percent":10,"resets_at":"2026-10-06T12:59:59.855638+00:00"},' +
        '{"kind":"weekly_all","percent":5,"resets_at":"2026-10-11T17:00:00.462+00:00"}]}' | ConvertFrom-Json))
$jitU = @($jit | ForEach-Object { $_.ResetsAt.ToUniversalTime().ToString('yyyy-MM-ddTHH:mm:ss.fffffff') })
$half = (ConvertTo-ChatqResetDate '2026-10-06T12:59:29.999+00:00').ToUniversalTime().ToString('HH:mm:ss.fff')
Check 'Claude''s usage: a reset a moment either side of the minute is that minute, never the one before' (
    ($jitU -join ',') -eq '2026-10-06T13:00:00.0000000,2026-10-11T17:00:00.0000000' -and $half -eq '12:59:00.000' -and
    $jit[0].ResetsAt.Kind -eq [System.DateTimeKind]::Local -and $null -eq (ConvertTo-ChatqResetDate $null)) "$($jitU -join ',') / $half"
Check 'Codex''s from the newest rollout that has any' ($ucx -and $ucx.Parts[0] -like '5h 100%, resets *' -and $ucx.Parts[1] -eq 'week 12%') "$($ucx.Parts -join ',')"
# One reader for Codex's rate_limits (Read-ChatqCodexLimitSnapshot), where
# three copies matched the compact '"rate_limits":{' alone: spaced JSON as
# well, newest first, past a half-written last line and a snapshot with no
# window, and never a mention quoted inside a reply
$cxT = { param($ago) $now.AddMinutes(-$ago).ToString('o') }
$cxSpaced = '{"timestamp": "' + (& $cxT 30) + '", "type": "event_msg", "payload": {"type": "token_count", "rate_limits": {"limit_id": "codex", "primary": {"used_percent": 42.0, "window_minutes": 300, "resets_at": ' + $future + '}, "secondary": null, "plan_type": "plus", "rate_limit_reached_type": null}}}'
$snSp = Read-ChatqCodexLimitSnapshot ($cxSpaced + "`n")
Check 'codex limits: spaced JSON is read as compact is - its window, plan and record time' (
    $snSp -and @($snSp.Limits).Count -eq 1 -and $snSp.Limits[0].Label -eq '5h' -and $snSp.Limits[0].Type -eq 'five_hour' -and $snSp.Limits[0].Percent -eq 42 -and
    $snSp.PlanType -eq 'plus' -and $null -eq $snSp.Reached -and $snSp.At -and [Math]::Abs(($snSp.At - $now.AddMinutes(-30).LocalDateTime).TotalSeconds) -lt 2) "$($snSp | ConvertTo-Json -Depth 4 -Compress)"
$cxGood = '{"timestamp":"' + (& $cxT 20) + '","type":"event_msg","payload":{"type":"token_count","rate_limits":{"limit_id":"codex","primary":{"used_percent":7.0,"window_minutes":10080,"resets_at":' + $future + '},"secondary":null,"plan_type":"free","rate_limit_reached_type":"rate_limit_reached"}}}'
$cxMention = '{"timestamp":"' + (& $cxT 15) + '","type":"response_item","payload":{"type":"message","role":"assistant","content":[{"type":"output_text","text":"it reads \"rate_limits\":{\"primary\":{\"used_percent\":99}} from the tail"}]}}'
$cxEmpty = '{"timestamp":"' + (& $cxT 10) + '","type":"event_msg","payload":{"type":"token_count","rate_limits":{"limit_id":"codex","primary":null,"secondary":null,"plan_type":"free"}}}'
$cxTorn = '{"timestamp":"' + (& $cxT 5) + '","type":"event_msg","payload":{"type":"token_count","rate_limits":{"limit_id":"codex","primary":{"used_perc'
$snMix = Read-ChatqCodexLimitSnapshot (@($cxGood, $cxMention, $cxEmpty, $cxTorn) -join "`n")
Check 'codex limits: the newest readable snapshot with a window - past a torn last line, one with none and a quoted mention' (
    $snMix -and @($snMix.Limits).Count -eq 1 -and $snMix.Limits[0].Label -eq 'week' -and $snMix.Limits[0].Type -eq 'weekly' -and $snMix.Limits[0].Percent -eq 7 -and
    $snMix.PlanType -eq 'free' -and $snMix.Reached -eq 'rate_limit_reached' -and [Math]::Abs(($snMix.At - $now.AddMinutes(-20).LocalDateTime).TotalSeconds) -lt 2) "$($snMix | ConvertTo-Json -Depth 4 -Compress)"
Check 'codex limits: none in a reply''s quoted mention, a windowless snapshot or nothing' (
    $null -eq (Read-ChatqCodexLimitSnapshot $cxMention) -and $null -eq (Read-ChatqCodexLimitSnapshot $cxEmpty) -and $null -eq (Read-ChatqCodexLimitSnapshot '')) ''
# and its readers agree: once one went on to an older rollout
# where chatqlist and the limit check stopped at a snapshot with no window
$cxSpHome = Join-Path $sb 'codex-spaced'
$cxSpDir = Join-Path $cxSpHome 'sessions\2026\09\21'
$null = New-Item -ItemType Directory -Path $cxSpDir -Force
$cxOld = Join-Path $cxSpDir 'rollout-2026-09-21T08-00-00-01900000-0000-7000-8000-0000000000a1.jsonl'
$cxNew = Join-Path $cxSpDir 'rollout-2026-09-21T09-00-00-01900000-0000-7000-8000-0000000000a2.jsonl'
$cxFull = '{"timestamp": "' + (& $cxT 40) + '", "type": "event_msg", "payload": {"type": "token_count", "rate_limits": {"limit_id": "codex", "primary": {"used_percent": 100.0, "window_minutes": 300, "resets_at": ' + $future +
'}, "secondary": {"used_percent": 12.0, "window_minutes": 10080, "resets_at": ' + $now.AddDays(3).ToUnixTimeSeconds() + '}, "plan_type": "plus"}}}'
[System.IO.File]::WriteAllText($cxOld, $cxFull + "`n", $utf8)
(Get-Item -LiteralPath $cxOld).LastWriteTime = (Get-Date).AddMinutes(-40)
# a newer thread cut off before its first reply has no snapshot at all:
# the block still comes from the one before it
$cxBare = Join-Path $cxSpDir 'rollout-2026-09-21T10-00-00-01900000-0000-7000-8000-0000000000a3.jsonl'
[System.IO.File]::WriteAllText($cxBare, '{"timestamp":"' + (& $cxT 5) + '","type":"session_meta","payload":{"id":"01900000-0000-7000-8000-0000000000a3"}}' + "`n", $utf8)
(Get-Item -LiteralPath $cxBare).LastWriteTime = (Get-Date).AddMinutes(-5)
$xBare = Get-ChatqCodexBlock $cxSpHome
# but a newer snapshot with no window is the account's newest word: the old
# full window blocks nothing, though it is still what usage shows
[System.IO.File]::WriteAllText($cxNew, $cxEmpty + "`n", $utf8)
(Get-Item -LiteralPath $cxNew).LastWriteTime = (Get-Date).AddMinutes(-10)
$xSp = Get-ChatqCodexBlock $cxSpHome
$uSp = @(@(Get-ChatqUsage -CodexHome $cxSpHome) | Where-Object { $_.Provider -eq 'Codex' })[0]
# One home per reader (F4): Get-ChatqUsage and the overlay context take the home
# chatq lists Codex chats from, or the one handed to them - never a
# CODEX_HOME the shell set after chatq loaded
$cxHomeWas = $env:CODEX_HOME
try {
    $env:CODEX_HOME = $cxSpHome
    $uEnv = @(@(Get-ChatqUsage) | Where-Object { $_.Provider -eq 'Codex' })[0]
}
finally { $env:CODEX_HOME = $cxHomeWas }
$ovHomeCtx = New-ChatOverlayContext -CodexHome $cxSpHome
$ovDefCtx = New-ChatOverlayContext
Check 'codex usage: a home of its own - -CodexHome is read, a CODEX_HOME set after loading is not, and the overlay context takes the one handed to it' (
    $uEnv -and $uEnv.Parts[0] -like '5h 100%, resets *' -and $uEnv.Parts[1] -eq 'week 12%' -and $uEnv.AsOfAt -ne $uSp.AsOfAt -and
    $ovHomeCtx.CodexHome -eq $cxSpHome -and $ovDefCtx.CodexHome -eq $script:ChatCodexHome) (
    "env: $($uEnv.Parts -join ',') $($uEnv.AsOfAt) / -CodexHome: $($uSp.AsOfAt) / ctx: $($ovHomeCtx.CodexHome)")
Remove-Item -LiteralPath $cxSpHome -Recurse -Force -EA SilentlyContinue
Check 'codex limits: the limit check and chatqlist read one spaced snapshot, past a newer rollout with none' (
    $xBare -and $xBare.Type -eq 'five_hour' -and [Math]::Abs(($xBare.Until - [DateTimeOffset]::FromUnixTimeSeconds($future).LocalDateTime).TotalSeconds) -lt 2 -and $xBare.At -and
    $uSp -and $uSp.Parts[0] -like '5h 100%, resets *' -and $uSp.Parts[1] -eq 'week 12%') "$($xBare.Type) / $($uSp.Parts -join ',')"
Check 'codex limits: a newer snapshot with no window lifts the block an older full one would set - usage still shows the older figure' (
    $null -eq $xSp -and $uSp -and $uSp.Parts[0] -like '5h 100%, resets *') "block: $($xSp | ConvertTo-Json -Compress) / usage: $($uSp.Parts -join ',')"
# The overlay's own live figure, when newer than that cache: the phone's
# status read the cache 35 minutes old while the overlay had 62%
New-ChatqDir (Split-Path -Parent $script:ChatOverlayPath)
$ovWas = Read-TestFile $script:ChatOverlayPath
$ovSnap = { param($minsAgo) '{"header":{"usage":[{"provider":"Claude","source":"live","at":' + [DateTimeOffset]::Now.AddMinutes(-$minsAgo).ToUnixTimeMilliseconds() +
    ',"windows":[{"label":"5h","percent":62},{"label":"week","percent":22}]},{"provider":"Copilot","source":"live","at":1,"windows":[]}]}}' }
[System.IO.File]::WriteAllText($script:ChatOverlayPath, (& $ovSnap 2), $utf8)
$ulive = @(@(Get-ChatqUsage) | Where-Object { $_.Provider -eq 'Claude' })
[System.IO.File]::WriteAllText($script:ChatOverlayPath, (& $ovSnap 40), $utf8)
$uold = @(@(Get-ChatqUsage) | Where-Object { $_.Provider -eq 'Claude' })
[System.IO.File]::WriteAllText($script:ChatOverlayPath, '{"header":{"usage":[]}}', $utf8)
$unone = @(@(Get-ChatqUsage) | Where-Object { $_.Provider -eq 'Claude' })
Restore-TestFile $script:ChatOverlayPath $ovWas
Check 'Claude''s usage: the overlay''s live figure where it is newer than the cache, the cache where it is older or there is none - one Claude line either way' (
    $ulive.Count -eq 1 -and ($ulive[0].Parts -join ',') -eq '5h 62%,week 22%' -and ($ulive[0].AsOfAt -gt $ucl.AsOfAt) -and
    $uold.Count -eq 1 -and ($uold[0].Parts -join ',') -eq '5h 83%,week 41%' -and
    $unone.Count -eq 1 -and ($unone[0].Parts -join ',') -eq '5h 83%,week 41%') "$($ulive[0].Parts -join ',') / $($uold[0].Parts -join ',') / $($unone[0].Parts -join ',')"
# Copilot's and Antigravity's: the overlay's answer alone, an old one with
# when it was read, one with no window left out
$ovWas = Read-TestFile $script:ChatOverlayPath
$uoMs = { param($min) [DateTimeOffset]::Now.AddMinutes($min).ToUnixTimeMilliseconds() }
try {
    [System.IO.File]::WriteAllText($script:ChatOverlayPath, ('{"header":{"usage":[{"provider":"Copilot","source":"live","at":' + (& $uoMs -2) + ',"windows":[{"label":"chat","percent":0},{"label":"code","percent":7}]},' +
        '{"provider":"Antigravity","source":"live","at":' + (& $uoMs -40) + ',"windows":[{"label":"week","percent":12,"resetsAt":' + (& $uoMs 129.5) + '}]}]}}'), $utf8)
    $uoAll = @(Get-ChatqUsage)
    $uoShown = (Write-ChatqList 6>&1 | Out-String -Width 400)
    [System.IO.File]::WriteAllText($script:ChatOverlayPath, '{"header":{"usage":[{"provider":"Copilot","source":"live","at":1,"windows":[]}]}}', $utf8)
    $uoNone = @(@(Get-ChatqUsage) | Where-Object { $_.Provider -in 'Copilot', 'Antigravity' })
}
finally { Restore-TestFile $script:ChatOverlayPath $ovWas }
$uoEnd = @($uoAll | Select-Object -Last 2)
Check 'Copilot''s and Antigravity''s usage: the overlay''s answer, after Claude and Codex, in chatqlist too; one with no window left out' (
    (@($uoEnd | ForEach-Object { "$($_.Provider) $($_.Parts -join ',')" }) -join '|') -eq 'Copilot chat 0%,code 7%|Antigravity week 12%' -and
    $uoShown -like '*Copilot chat 0% * code 7% (as of *Antigravity week 12% (2h*m) (as of * - stale)*' -and $uoNone.Count -eq 0) (
    @($uoShown -split "`n" | Where-Object { $_ -like '*usage*' }) -join '')
# Codex's the same way, from codex app-server's answer the overlay keeps -
# but only for the home the overlay asked under, which the figure names: the
# overlay is a process of its own, with its launcher's CODEX_HOME
$cxMyHome = Get-ChatqHomeDir 'codex' $script:ChatCodexHome
$cxLiveSnap = { param($minsAgo, $home2) '{"header":{"usage":[{"provider":"Codex","source":"live","at":' + [DateTimeOffset]::Now.AddMinutes(-$minsAgo).ToUnixTimeMilliseconds() +
    $(if ($home2) { ',"home":' + (ConvertTo-Json ([string]$home2)) } else { '' }) +
    ',"plan":"free","windows":[{"label":"month","percent":100,"resetsAt":' + [DateTimeOffset]::Now.AddDays(9).ToUnixTimeMilliseconds() + '},{"label":"week","percent":3,"resetsAt":' +
    [DateTimeOffset]::Now.AddMinutes(-1).ToUnixTimeMilliseconds() + '}]}]}}' }
$cxOther = Join-Path $sb 'codex-other-home'
$null = New-Item -ItemType Directory -Path $cxOther -Force
try {
    # the home written another way - its case and a slash at the end - is the same one
    [System.IO.File]::WriteAllText($script:ChatOverlayPath, (& $cxLiveSnap 1 ($cxMyHome.ToUpperInvariant() + '\')), $utf8)
    $uxLive = @(@(Get-ChatqUsage) | Where-Object { $_.Provider -eq 'Codex' })
    $uxOther = @(@(Get-ChatqUsage -CodexHome $cxOther) | Where-Object { $_.Provider -eq 'Codex' })
    # an overlay started under another home, read by a caller that names
    # none: the caller's own home, not the overlay's account
    [System.IO.File]::WriteAllText($script:ChatOverlayPath, (& $cxLiveSnap 1 $cxOther), $utf8)
    $uxTheirs = @(@(Get-ChatqUsage) | Where-Object { $_.Provider -eq 'Codex' })
    # and a figure that names no home - an older overlay's - is never taken
    [System.IO.File]::WriteAllText($script:ChatOverlayPath, (& $cxLiveSnap 1 $null), $utf8)
    $uxNoHome = @(@(Get-ChatqUsage) | Where-Object { $_.Provider -eq 'Codex' })
    $ageMins = [Math]::Max(1, [int]((Get-Date) - $ucx.AsOfAt).TotalMinutes + 60)
    [System.IO.File]::WriteAllText($script:ChatOverlayPath, (& $cxLiveSnap $ageMins $cxMyHome), $utf8)
    $uxOld = @(@(Get-ChatqUsage) | Where-Object { $_.Provider -eq 'Codex' })
}
finally {
    Restore-TestFile $script:ChatOverlayPath $ovWas
    Remove-Item -LiteralPath $cxOther -Recurse -Force -EA SilentlyContinue
}
Check 'Codex''s usage: the overlay''s live answer where it is newer than the rollout - a full window with its reset, one reset since at 0% - never for another home' (
    $uxLive.Count -eq 1 -and $uxLive[0].Parts[0] -like 'month 100%, resets *' -and $uxLive[0].Parts[1] -eq 'week 0%' -and $uxLive[0].AsOfAt -gt $ucx.AsOfAt -and
    $uxOther.Count -eq 0 -and
    $uxOld.Count -eq 1 -and ($uxOld[0].Parts -join ',') -eq ($ucx.Parts -join ',')) "$($uxLive[0].Parts -join ',') / $($uxOther.Count) / $($uxOld[0].Parts -join ',')"
Check 'Codex''s usage: an overlay''s live answer asked under another home, or naming none, is not taken by a caller that names no home' (
    $uxTheirs.Count -eq 1 -and ($uxTheirs[0].Parts -join ',') -eq ($ucx.Parts -join ',') -and
    $uxNoHome.Count -eq 1 -and ($uxNoHome[0].Parts -join ',') -eq ($ucx.Parts -join ',')) "$($uxTheirs[0].Parts -join ',') / $($uxNoHome[0].Parts -join ',')"
$shown = (Write-ChatqList 6>&1 | Out-String -Width 400)
Check 'chatqlist shows it' ($shown -like '*usage  Claude 5h 83%*') ''
# Both caches refresh only when their own tool runs, so the numbers can be
# older than what the status line above them says - and a lane limited right
# now cannot be at 83% of a window it has spent.
$was = Get-ChatqState
Save-ChatqJson $script:ChatqStatePath ([ordered]@{
        pid = $PID; blocked = @{ claude = @{ until = (Get-Date).AddHours(1).ToUniversalTime().ToString('o'); type = 'five_hour'; source = 'transcript' } }; outage = @{}
    })
$shown = Lock-Queue { Write-ChatqList 6>&1 | Out-String -Width 400 }
Check 'a limited account reads 5h limited, never a percent from before it' ($shown -like '*Claude 5h limited*' -and $shown -notlike '*5h 83%*') (@($shown -split "`n" | Where-Object { $_ -like '*usage*' }) -join '')
# and only the window that is blocked: a week gone says nothing about the 5 h
Save-ChatqJson $script:ChatqStatePath ([ordered]@{
        pid = $PID; blocked = @{ claude = @{ until = (Get-Date).AddDays(2).ToUniversalTime().ToString('o'); type = 'weekly_all'; source = 'transcript' } }; outage = @{}
    })
$shown = Lock-Queue { Write-ChatqList 6>&1 | Out-String -Width 400 }
Check 'a weekly limit leaves the 5 h figure alone' ($shown -like '*Claude 5h 83%*' -and $shown -like '*week limited*') (@($shown -split "`n" | Where-Object { $_ -like '*usage*' }) -join '')
Save-ChatqJson $script:ChatqStatePath $was
# Pace: when a window runs out at the average pace since it opened, if
# that is before its reset. Fixed times throughout, never the clock.
$pt = [datetime]'2026-10-06T12:00:00'
$pRun = Get-ChatqUsagePace -Label '5h' -Percent 60 -ResetsAt $pt.AddHours(3) -AsOf $pt -Now $pt
$pLate = Get-ChatqUsagePace -Label '5h' -Percent 20 -ResetsAt $pt.AddHours(3) -AsOf $pt -Now $pt
$pLow = Get-ChatqUsagePace -Label '5h' -Percent 5 -ResetsAt $pt.AddHours(3) -AsOf $pt -Now $pt
$pEarly = Get-ChatqUsagePace -Label '5h' -Percent 60 -ResetsAt $pt.AddMinutes(290) -AsOf $pt -Now $pt
$pLim = Get-ChatqUsagePace -Label '5h' -Percent 60 -ResetsAt $pt.AddHours(3) -AsOf $pt -Now $pt -Limited
$pFull = Get-ChatqUsagePace -Label '5h' -Percent 100 -ResetsAt $pt.AddHours(3) -AsOf $pt -Now $pt
$pNearly = Get-ChatqUsagePace -Label '5h' -Percent 99.6 -ResetsAt $pt.AddHours(3) -AsOf $pt -Now $pt
$pTen = Get-ChatqUsagePace -Label '5h' -Percent 9.6 -ResetsAt $pt.AddMinutes(280) -AsOf $pt -Now $pt
$pGone = Get-ChatqUsagePace -Label '5h' -Percent 60 -ResetsAt $pt.AddMinutes(-1) -AsOf $pt.AddHours(-1) -Now $pt
$pPast = Get-ChatqUsagePace -Label '5h' -Percent 60 -ResetsAt $pt.AddHours(3) -AsOf $pt.AddHours(-1) -Now $pt
$pWeek = Get-ChatqUsagePace -Label 'week' -Percent 75 -ResetsAt $pt.AddDays(3) -AsOf $pt -Now $pt
$pModel = Get-ChatqUsagePace -Label 'Opus week' -Percent 25 -ResetsAt $pt.AddDays(3) -AsOf $pt -Now $pt
# Codex's month is not a week: taken as one, its last days overstate the pace
$pMonth = Get-ChatqUsagePace -Label 'month' -Percent 75 -ResetsAt $pt.AddDays(3) -AsOf $pt -Now $pt
Check 'usage pace: none for a window whose length is not known (a month)' ($null -eq $pMonth) "$pMonth"
Check 'usage pace: 60% of the 5 h window after 2 h, 3 h left - out at 1 h 20 min, before the reset' (
    $pRun -and $pRun -eq $pt.AddMinutes(80)) "$pRun"
Check 'usage pace: none after the reset, under 10%, in the first 15 min, limited, full, reset already, or already past' (
    $null -eq $pLate -and $null -eq $pLow -and $null -eq $pEarly -and $null -eq $pLim -and $null -eq $pFull -and $null -eq $pGone -and $null -eq $pPast) (
    @($pLate, $pLow, $pEarly, $pLim, $pFull, $pGone, $pPast) -join ' / ')
Check 'usage pace: the percent counts as it is shown - none for 99.6, which reads 100%; one for 9.6, which reads 10%' (
    $null -eq $pNearly -and $pTen) "$pNearly / $pTen"
Check 'usage pace: a week window is 7 days, a model''s week too - 75% after 4 of 7 days runs out 32 h on; 25% does not' (
    $pWeek -and $pWeek -eq $pt.AddHours(32) -and $null -eq $pModel) "$pWeek / $pModel"
$pFresh = Get-ChatqUsagePace -Label 'week' -Percent 40 -ResetsAt $pt.AddDays(7).AddHours(-8) -AsOf $pt -Now $pt
$pPastFloor = Get-ChatqUsagePace -Label 'week' -Percent 40 -ResetsAt $pt.AddDays(7).AddHours(-9) -AsOf $pt -Now $pt
Check 'usage pace: none under 5% of a week gone (8 h), one past it (9 h, out 13.5 h on)' (
    $null -eq $pFresh -and $pPastFloor -and $pPastFloor -eq $pt.AddHours(13.5)) "$pFresh / $pPastFloor"
# chatqlist: a fast window says when, a slow one beside it nothing. The reset
# is on a whole minute, as the cache is read, so the clock time is exact.
# The clock is read here, not taken from $now (set when the section began):
# a figure 10 minutes old is "stale" and gets no pace (Write-ChatqList), and
# a slow run - CI's - ages $now past that.
$pNow = [DateTimeOffset]::Now
$pReset = [DateTimeOffset]::new($pNow.Year, $pNow.Month, $pNow.Day, $pNow.Hour, $pNow.Minute, 0, $pNow.Offset).AddHours(3)
$pFetched = $pReset.AddHours(-3).ToUnixTimeMilliseconds()
$pcj = '{"numStartups":3,"cachedUsageUtilization":{"fetchedAtMs":' + $pFetched + ',"utilization":{"limits":[' +
'{"kind":"session","percent":60,"resets_at":"' + $pReset.ToString('o') + '","scope":null},' +
'{"kind":"weekly_all","percent":18,"resets_at":"' + $pReset.AddDays(3).ToString('o') + '","scope":null}]}},"other":1}'
[System.IO.File]::WriteAllText((Join-Path $claudeHome '.claude.json'), $pcj, $utf8)
$pShown = (Write-ChatqList 6>&1 | Out-String -Width 400)
$pExp = Format-ChatqClockTime $pReset.LocalDateTime.AddMinutes(-100)
Check 'chatqlist: each window with the time left until it resets; one that runs out before that says when, one that does not says nothing' (
    $pShown -like "*Claude 5h 60% (?h*m) - runs out ~$pExp $($script:ChatqDot) week 18% (3d?h) (as of *" -and $pShown -notlike '*week 18% (3d?h) - runs out*') (
    @($pShown -split "`n" | Where-Object { $_ -like '*usage*' }) -join '')
[System.IO.File]::WriteAllText((Join-Path $claudeHome '.claude.json'),
    $cj.Replace("$fetched", [string]([DateTimeOffset]::Now.AddHours(-3).ToUnixTimeMilliseconds())), $utf8)
$shown = (Write-ChatqList 6>&1 | Out-String -Width 400)
Check 'a reading hours old is marked stale' ($shown -match 'as of [^)]+ - stale') (@($shown -split "`n" | Where-Object { $_ -like '*usage*' }) -join '')
# One reader and one rule from a window to its text, for the cache and the
# overlay's live figure alike (Get-ChatqUsage). Resets on a whole minute, as
# the cache is read, so the clock in the text is exact.
$cjWas = Read-TestFile (Join-Path $claudeHome '.claude.json')
$ovWas = Read-TestFile $script:ChatOverlayPath
$uAhead = [DateTimeOffset]::new($pReset.Ticks, $pReset.Offset)
$uGone = $uAhead.AddHours(-4)
$uAt = $uAhead.LocalDateTime
$uClock = if ($uAt.Date -eq (Get-Date).Date) { $uAt.ToString('HH:mm') } else { $uAt.ToString('ddd HH:mm', [System.Globalization.CultureInfo]::InvariantCulture) }
$uCache = { param($utilization)
    [System.IO.File]::WriteAllText((Join-Path $claudeHome '.claude.json'),
        ('{"cachedUsageUtilization":{"fetchedAtMs":' + [DateTimeOffset]::Now.AddMinutes(-30).ToUnixTimeMilliseconds() + ',"utilization":' + $utilization + '}}'), $utf8)
    @(@(Get-ChatqUsage) | Where-Object { $_.Provider -eq 'Claude' })[0]
}
try {
    Remove-Item -LiteralPath $script:ChatOverlayPath -Force -EA SilentlyContinue
    $uOld = & $uCache ('{"five_hour":{"utilization":30,"resets_at":"' + $uAhead.ToString('o') + '"},"seven_day":{"utilization":7,"resets_at":"' + $uAhead.AddDays(3).ToString('o') + '"}}')
    $uScoped = & $uCache ('{"limits":[{"kind":"session","percent":12},{"kind":"weekly_scoped","percent":50,"scope":{"model":{"display_name":null}}},' +
        '{"kind":"weekly_scoped","percent":60,"scope":{"model":null}},{"kind":"weekly_scoped","percent":4,"scope":{"model":{"display_name":"Opus"}}}]}')
    $uFull = & $uCache ('{"limits":[{"kind":"session","percent":100,"resets_at":"' + $uAhead.ToString('o') + '","severity":"critical"},' +
        '{"kind":"weekly_all","percent":99.6,"resets_at":"' + $uAhead.ToString('o') + '","severity":"warning"},' +
        '{"kind":"weekly_scoped","percent":90,"resets_at":"' + $uGone.ToString('o') + '","severity":"critical","scope":{"model":{"display_name":"Opus"}}}]}')
    # the overlay's live figure, newer than that cache
    [System.IO.File]::WriteAllText($script:ChatOverlayPath, ('{"header":{"usage":[{"provider":"Claude","source":"live","at":' + [DateTimeOffset]::Now.AddMinutes(-2).ToUnixTimeMilliseconds() +
        ',"windows":[{"label":"5h","percent":100,"limited":true,"severity":"critical","resetsAt":' + $uGone.ToUnixTimeMilliseconds() + '},' +
        '{"label":"week","percent":100,"severity":"critical","resetsAt":' + $uAhead.ToUnixTimeMilliseconds() + '},' +
        '{"label":"Opus week","percent":40,"limited":true,"severity":"warning","resetsAt":' + $uAhead.ToUnixTimeMilliseconds() + '}]}]}}'), $utf8)
    $uLiveFull = @(@(Get-ChatqUsage) | Where-Object { $_.Provider -eq 'Claude' })[0]
}
finally {
    Restore-TestFile $script:ChatOverlayPath $ovWas
    Restore-TestFile (Join-Path $claudeHome '.claude.json') $cjWas
}
Check 'Claude''s usage: a cache with no limits list is read by its five_hour and seven_day fields' (($uOld.Parts -join ',') -eq '5h 30%,week 7%') "$($uOld.Parts -join ',')"
Check 'Claude''s usage: a model''s weekly limit that names no model is left out, as on the panel' (($uScoped.Parts -join ',') -eq '5h 12%,Opus week 4%') "$($uScoped.Parts -join ',')"
$uFullW = @($uFull.Windows)
Check 'Claude''s usage from the cache: a full window says when it resets, one only rounding to 100 does not and is not limited, one past its reset reads 0% with no colour' (
    ($uFull.Parts -join '|') -eq "5h 100%, resets $uClock|week 100%|Opus week 0%" -and
    (@($uFullW | ForEach-Object Text) -join '|') -eq '5h 100%|week 100%|Opus week 0%' -and
    (@($uFullW | ForEach-Object { "$($_.Limited) $($_.Severity)" }) -join '|') -eq 'True critical|False warning|False ') (
    "$($uFull.Parts -join '|') / $(@($uFullW | ForEach-Object { "$($_.Limited) $($_.Severity)" }) -join '|')")
$uLiveW = @($uLiveFull.Windows)
Check 'Claude''s usage live: past its reset a window reads 0%, not limited; a full one says when it resets; the overlay''s limited flag stands' (
    ($uLiveFull.Parts -join '|') -eq "5h 0%|week 100%, resets $uClock|Opus week 40%" -and
    (@($uLiveW | ForEach-Object { "$($_.Percent) $($_.Limited) $($_.Severity)" }) -join '|') -eq '0 False |100 True critical|40 True warning') (
    "$($uLiveFull.Parts -join '|') / $(@($uLiveW | ForEach-Object { "$($_.Percent) $($_.Limited) $($_.Severity)" }) -join '|')")
# The usage reserve (src/queue.ps1 Get-ChatqReserveHold): a window used past
# 100 minus its reserve holds a job back until it resets, a minute after.
# Fixed times, never the clock.
$rn = [datetime]'2026-10-06T12:00:00'
$rnMs = { param($d) [DateTimeOffset]::new($d).ToUnixTimeMilliseconds() }
$rnWin = { param($label, $pct, $resets) [pscustomobject]@{ label = $label; percent = $pct; resetsAt = $(if ($null -ne $resets) { & $rnMs $resets } else { $null }); limited = ($pct -ge 100) } }
$rnUse = { param($wins, $agoMin = 2, $stale = $false, $homeDir = $null, $prov = 'Claude')
    [pscustomobject]@{ provider = $prov; source = 'live'; at = (& $rnMs $rn.AddMinutes(-$agoMin)); stale = $stale; home = $homeDir; windows = @($wins) } }
$rnR = @{ '5h' = 20; week = 15 }
$r5 = $rn.AddHours(3)
$rw = $rn.AddDays(3)
$hRun = Get-ChatqReserveHold -Usage @(& $rnUse @((& $rnWin '5h' 85 $r5), (& $rnWin 'week' 10 $rw))) -Reserve $rnR -Provider 'claude' -Now $rn
Check 'usage reserve: a 5 h window past the line holds until its reset and a minute - and says why' (
    $hRun -and $hRun.Until -eq $r5.AddSeconds(60) -and $hRun.Why -eq 'keeps 20% of 5h') "$($hRun.Until) $($hRun.Why)"
$hAt = Get-ChatqReserveHold -Usage @(& $rnUse @((& $rnWin '5h' 80 $r5))) -Reserve $rnR -Provider 'claude' -Now $rn
$hUnder = Get-ChatqReserveHold -Usage @(& $rnUse @((& $rnWin '5h' 79 $r5), (& $rnWin 'week' 84 $rw))) -Reserve $rnR -Provider 'claude' -Now $rn
Check 'usage reserve: the line itself holds (reserve 20 = 80% used), one percent under does not' ($hAt -and -not $hUnder) "$hAt / $hUnder"
$hWeek = Get-ChatqReserveHold -Usage @(& $rnUse @((& $rnWin '5h' 10 $r5), (& $rnWin 'week' 85 $rw))) -Reserve $rnR -Provider 'claude' -Now $rn
$hBoth = Get-ChatqReserveHold -Usage @(& $rnUse @((& $rnWin '5h' 95 $r5), (& $rnWin 'week' 90 $rw))) -Reserve $rnR -Provider 'claude' -Now $rn
Check 'usage reserve: the weekly window holds too, and with both held the later reset wins' (
    $hWeek.Until -eq $rw.AddSeconds(60) -and $hWeek.Why -eq 'keeps 15% of week' -and $hBoth.Until -eq $rw.AddSeconds(60) -and $hBoth.Why -eq 'keeps 15% of week') "$($hWeek.Why) / $($hBoth.Why)"
$hOnly5 = Get-ChatqReserveHold -Usage @(& $rnUse @((& $rnWin '5h' 10 $r5), (& $rnWin 'week' 99 $rw))) -Reserve @{ '5h' = 20 } -Provider 'claude' -Now $rn
$hNoCfg = Get-ChatqReserveHold -Usage @(& $rnUse @((& $rnWin '5h' 99 $r5))) -Reserve $null -Provider 'claude' -Now $rn
Check 'usage reserve: a window with no reserve of its own holds nothing, nor does no reserve at all' (-not $hOnly5 -and -not $hNoCfg) "$hOnly5 / $hNoCfg"
$hModel = Get-ChatqReserveHold -Usage @(& $rnUse @((& $rnWin '5h' 10 $r5), (& $rnWin 'Opus week' 99 $rw))) -Reserve $rnR -Provider 'claude' -Now $rn
Check 'usage reserve: a model''s own week limit holds up no other model' (-not $hModel) "$hModel"
$hStale = Get-ChatqReserveHold -Usage @(& $rnUse @((& $rnWin '5h' 95 $r5)) 2 $true) -Reserve $rnR -Provider 'claude' -Now $rn
$hOld = Get-ChatqReserveHold -Usage @(& $rnUse @((& $rnWin '5h' 95 $r5)) 31) -Reserve $rnR -Provider 'claude' -Now $rn
$hFresh = Get-ChatqReserveHold -Usage @(& $rnUse @((& $rnWin '5h' 95 $r5)) 29) -Reserve $rnR -Provider 'claude' -Now $rn
$hNone = Get-ChatqReserveHold -Usage @() -Reserve $rnR -Provider 'claude' -Now $rn
$hOther = Get-ChatqReserveHold -Usage @(& $rnUse @((& $rnWin '5h' 95 $r5))) -Reserve $rnR -Provider 'codex' -Now $rn
Check 'usage reserve: no hold on a stale figure, one over 30 minutes old, none at all or another provider''s' (
    -not $hStale -and -not $hOld -and $hFresh -and -not $hNone -and -not $hOther) "$hStale / $hOld / $hFresh / $hNone / $hOther"
$hPast = Get-ChatqReserveHold -Usage @(& $rnUse @((& $rnWin '5h' 95 $rn.AddMinutes(-1)))) -Reserve $rnR -Provider 'claude' -Now $rn
$hNull = Get-ChatqReserveHold -Usage @(& $rnUse @((& $rnWin '5h' 95 $null))) -Reserve $rnR -Provider 'claude' -Now $rn
Check 'usage reserve: a window whose reset and a minute are past, or whose reset is unknown, holds nothing' (-not $hPast -and -not $hNull) "$hPast / $hNull"
# the minute after a reset holds with no state: the figure still reads high
$hNow = Get-ChatqReserveHold -Usage @(& $rnUse @((& $rnWin '5h' 95 $rn))) -Reserve $rnR -Provider 'claude' -Now $rn
$hAgo30 = Get-ChatqReserveHold -Usage @(& $rnUse @((& $rnWin '5h' 95 $rn.AddSeconds(-30)))) -Reserve $rnR -Provider 'claude' -Now $rn
Check 'usage reserve: a reset this moment or 30 s ago still holds, until its reset and a minute' (
    $hNow -and $hNow.Until -eq $rn.AddSeconds(60) -and $hAgo30 -and $hAgo30.Until -eq $rn.AddSeconds(30)) "$($hNow.Until) / $($hAgo30.Until)"
$rnHome = Join-Path $sb 'reserve-home'
$hHomeNone = Get-ChatqReserveHold -Usage @(& $rnUse @((& $rnWin '5h' 95 $r5))) -Reserve $rnR -Provider 'claude' -JobHome $rnHome -Now $rn
$hHomeOther = Get-ChatqReserveHold -Usage @(& $rnUse @((& $rnWin '5h' 95 $r5)) 2 $false (Join-Path $sb 'reserve-other')) -Reserve $rnR -Provider 'claude' -JobHome $rnHome -Now $rn
$hHomeSame = Get-ChatqReserveHold -Usage @(& $rnUse @((& $rnWin '5h' 95 $r5)) 2 $false ($rnHome.ToUpperInvariant() + '\')) -Reserve $rnR -Provider 'claude' -JobHome $rnHome -Now $rn
$hHomeFree = Get-ChatqReserveHold -Usage @(& $rnUse @((& $rnWin '5h' 95 $r5)) 2 $false (Join-Path $sb 'reserve-other')) -Reserve $rnR -Provider 'claude' -Now $rn
Check 'usage reserve: a lane naming a home is held only by a figure asked under that home - none named, another, the same written another way, and a lane with no home' (
    -not $hHomeNone -and -not $hHomeOther -and $hHomeSame -and $hHomeFree) "$hHomeNone / $hHomeOther / $hHomeSame / $hHomeFree"

# the reserve holds an Antigravity job on its week window, as any provider's
$agRn = [datetime]'2026-10-06T12:00:00'
$agHoldAt = Get-ChatqReserveHold -Usage @(& $rnUse @((& $rnWin 'week' 85 $agRn.AddDays(3))) 2 $false $null 'Antigravity') -Reserve @{ week = 15 } -Provider 'antigravity' -Now $agRn
$agHoldUnder = Get-ChatqReserveHold -Usage @(& $rnUse @((& $rnWin 'week' 84 $agRn.AddDays(3))) 2 $false $null 'Antigravity') -Reserve @{ week = 15 } -Provider 'antigravity' -Now $agRn
$agHoldOther = Get-ChatqReserveHold -Usage @(& $rnUse @((& $rnWin 'week' 99 $agRn.AddDays(3))) 2 $false $null 'Antigravity') -Reserve @{ week = 15 } -Provider 'claude' -Now $agRn
Check 'usage reserve: an Antigravity job is held on its week window at the line - till its reset and a minute - one percent under does not, and no other provider is held by it' (
    $agHoldAt -and $agHoldAt.Until -eq $agRn.AddDays(3).AddSeconds(60) -and $agHoldAt.Why -eq 'keeps 15% of week' -and -not $agHoldUnder -and -not $agHoldOther) "$($agHoldAt.Why) / $agHoldUnder / $agHoldOther"

# the setting: config.json's usage.reserve, as read and as chatq -Reserve writes it
$rcWas = Read-TestFile $script:ChatqConfigPath
# each value through chatq -Reserve itself, from a reserve of none: what it
# saved, as 5h/week, or null for a refusal that saved nothing
$rcP = { param($t)
    $null = chatq -Reserve off *>&1
    $said = (chatq -Reserve $t *>&1 | ForEach-Object { "$_" } | Out-String -Width 1000)
    $x = Get-ChatqReserve
    if ($x -and $said -like '*reserve: keeps*') { "$($x['5h'])/$($x['week'])" }
    elseif (-not $x -and ($said -like '*nothing changed*' -or ($t -eq 'off' -and $said -like '*reserve: off*'))) { 'null' }
    else { "odd: $said" }
}
try {
    Check 'chatq -Reserve: 5h=20,week=15 as written, a % after a number, one window alone, spaces for commas' (
        (& $rcP '5h=20,week=15') -eq '20/15' -and (& $rcP '5h=20%, week=15%') -eq '20/15' -and (& $rcP 'week=5') -eq '/5' -and (& $rcP '5h=20 week=15') -eq '20/15') (
        "$(& $rcP '5h=20,week=15') $(& $rcP '5h=20%, week=15%') $(& $rcP 'week=5') $(& $rcP '5h=20 week=15')")
    Check 'chatq -Reserve: nothing half taken - 0, 100, a window twice, an unknown one, no number or nothing at all' (
        (& $rcP '5h=0') -eq 'null' -and (& $rcP '5h=100') -eq 'null' -and (& $rcP 'week=1,week=2') -eq 'null' -and (& $rcP 'month=5') -eq 'null' -and
        (& $rcP '5h=') -eq 'null' -and (& $rcP '5h=20,x') -eq 'null' -and (& $rcP '') -eq 'null' -and (& $rcP 'off') -eq 'null') ''
}
finally { Restore-TestFile $script:ChatqConfigPath $rcWas }
try {
    $rcCfg = Get-ChatqConfig
    Set-ChatqProp $rcCfg 'usage' ([pscustomobject]@{ soonMinutes = 7 })
    Save-ChatqJson $script:ChatqConfigPath $rcCfg
    $rcSet = (chatq -Reserve '5h=20,week=15' *>&1 | ForEach-Object { "$_" } | Out-String).Trim()
    $rcAfter = Get-ChatqConfig
    $rcRead = Get-ChatqReserve
    $rcOne = (chatq -Reserve 'week=5' *>&1 | ForEach-Object { "$_" } | Out-String).Trim()
    $rcOneRead = Get-ChatqReserve
    $rcBad = (chatq -Reserve '5h=100' *>&1 | ForEach-Object { "$_" } | Out-String).Trim()
    $rcBadRead = Get-ChatqReserve
    $rcBeside = (chatq -Reserve '5h=20' -Prompt 'x' *>&1 | ForEach-Object { "$_" } | Out-String).Trim()
    $rcBesideRead = Get-ChatqReserve
    $rcOff = (chatq -Reserve off *>&1 | ForEach-Object { "$_" } | Out-String).Trim()
    $rcOffCfg = Get-ChatqConfig
}
finally { Restore-TestFile $script:ChatqConfigPath $rcWas }
Check 'chatq -Reserve sets usage.reserve in config.json and says so, the rest of usage as it was' (
    $rcSet -eq 'reserve: keeps 20% of 5h and 15% of week free for you' -and $rcAfter.usage.reserve.'5h' -eq 20 -and $rcAfter.usage.reserve.week -eq 15 -and
    $rcAfter.usage.soonMinutes -eq 7 -and $rcRead['5h'] -eq 20 -and $rcRead['week'] -eq 15) "$rcSet | $($rcAfter | ConvertTo-Json -Depth 4 -Compress)"
Check 'chatq -Reserve again replaces it, one window alone says one' (
    $rcOne -eq 'reserve: keeps 5% of week free for you' -and $null -eq $rcOneRead['5h'] -and $rcOneRead['week'] -eq 5) "$rcOne"
Check 'chatq -Reserve refuses a bad value, or one beside a prompt, and changes nothing' (
    $rcBad -like '*nothing changed*' -and $rcBadRead['week'] -eq 5 -and $null -eq $rcBadRead['5h'] -and
    $rcBeside -like '*on its own*' -and $rcBesideRead['week'] -eq 5 -and $null -eq $rcBesideRead['5h']) "$rcBad | $rcBeside"
Check 'chatq -Reserve off clears it - the key gone, the rest of usage kept' (
    $rcOff -eq 'reserve: off' -and -not $rcOffCfg.usage.PSObject.Properties['reserve'] -and $rcOffCfg.usage.soonMinutes -eq 7) "$rcOff | $($rcOffCfg | ConvertTo-Json -Depth 4 -Compress)"
Check 'chatq -Reserve is in the cheat sheet' ((@(Write-ChatqCheatSheet 6>&1 | ForEach-Object { "$_" }) -join "`n") -like '*chatq -Reserve 5h=20,week=15|off*') ''

# A checkpoint before the limit (chatq -Checkpoint, src/queue.ps1): the value as
# parsed and the command line - the plugin put in place before the setting is
# saved.
$ckWas = Read-TestFile $script:ChatqConfigPath
$ckPlugWas = Test-Path -LiteralPath (Get-ChatqAskPluginDir)
# chatq-cli runs claude and looks for git itself: a claude of this section's
# own, which notes each command and the setting as the plugin went in, fails
# the ones fail.txt names, and lists no plugin
$ckFakeDir = Join-Path $sb 'ck-claude'
$null = New-Item -ItemType Directory -Path $ckFakeDir -Force
[System.IO.File]::WriteAllText((Join-Path $ckFakeDir 'claude.cmd'), "@powershell -NoProfile -ExecutionPolicy Bypass -File `"%~dp0claude.ps1`" %*`r`n", $utf8)
[System.IO.File]::WriteAllText((Join-Path $ckFakeDir 'claude.ps1'), @'
$line = $args -join ' '
[System.IO.File]::AppendAllText((Join-Path $PSScriptRoot 'calls.txt'), "$line`n")
$fail = Join-Path $PSScriptRoot 'fail.txt'
if ((Test-Path -LiteralPath $fail) -and $line -like [System.IO.File]::ReadAllText($fail)) { 'Error: no network'; exit 1 }
if ($line -like 'plugin install*' -or $line -like 'plugin update*') {
    $cfg = [System.IO.File]::ReadAllText((Join-Path $PSScriptRoot 'config.txt'))
    if (Test-Path -LiteralPath $cfg) { Copy-Item -LiteralPath $cfg -Destination (Join-Path $PSScriptRoot 'at-install.json') -Force }
}
if ($line -in 'plugin list --json', 'plugin marketplace list --json') { '[]' }
exit 0
'@, $utf8)
[System.IO.File]::WriteAllText((Join-Path $ckFakeDir 'config.txt'), $script:ChatqConfigPath, $utf8)
function Get-CkCalls { $f = Join-Path $ckFakeDir 'calls.txt'; if (Test-Path -LiteralPath $f) { @([System.IO.File]::ReadAllLines($f)) } else { @() } }
function Clear-CkCalls { Remove-Item -LiteralPath (Join-Path $ckFakeDir 'calls.txt') -Force -EA SilentlyContinue }
function Set-CkFail([string]$Like) {
    if ($Like) { [System.IO.File]::WriteAllText((Join-Path $ckFakeDir 'fail.txt'), $Like, $utf8) }
    else { Remove-Item -LiteralPath (Join-Path $ckFakeDir 'fail.txt') -Force -EA SilentlyContinue }
}
$ckEnvWas = @{ Claude = $env:CHATQ_CLAUDE; Bash = $env:CLAUDE_CODE_GIT_BASH_PATH; Path = $env:PATH }
$env:CHATQ_CLAUDE = Join-Path $ckFakeDir 'claude.cmd'
# a bash.exe by name: whether this machine has Git Bash is not the test's
$ckBash = Join-Path $ckFakeDir 'bash.exe'
[System.IO.File]::WriteAllText($ckBash, '')
$env:CLAUDE_CODE_GIT_BASH_PATH = $ckBash
# chatq writes the plugin from the exe, whose hooks are native
try {
    $ckCfg = Get-ChatqConfig
    Set-ChatqProp $ckCfg 'usage' ([pscustomobject]@{ soonMinutes = 7 })
    Save-ChatqJson $script:ChatqConfigPath $ckCfg
    $ckDir = Join-Path $script:ChatqData 'checkpoint'
    $ckGate = Join-Path $ckDir 'gate'
    $ckHooksPath = Join-Path (Get-ChatqAskPluginDir) 'chatq-ask\hooks\hooks.json'
    $ckOn = @(chatq -Checkpoint 90 6>&1 | ForEach-Object { "$_" })
    $ckAfter = Get-ChatqConfig
    $ckAtFile = Read-ChatqJson (Join-Path $ckFakeDir 'at-install.json')
    $ckAtInstall = "[$($ckAtFile.usage.checkpoint)]"
    $ckCliOn = (Get-CkCalls) -join ' | '
    $ckGateText = if (Test-Path -LiteralPath $ckGate) { [System.IO.File]::ReadAllText($ckGate) } else { $null }
    $ckHooks = Read-ChatqJson $ckHooksPath
    # refused, and nothing changes
    Clear-CkCalls
    $ckBad = foreach ($b in '49', '100', 'x') { (chatq -Checkpoint $b *>&1 | ForEach-Object { "$_" } | Out-String).Trim() }
    $ckBeside = (chatq -Checkpoint 80 -Prompt 'x' *>&1 | ForEach-Object { "$_" } | Out-String).Trim()
    # no git on the PATH and no bash named
    $env:CLAUDE_CODE_GIT_BASH_PATH = $null
    $env:PATH = "$env:windir\System32;$env:windir\System32\WindowsPowerShell\v1.0"
    $ckNoBash = (chatq -Checkpoint 80 *>&1 | ForEach-Object { "$_" } | Out-String -Width 1000).Trim()
    $env:PATH = $ckEnvWas.Path
    $env:CLAUDE_CODE_GIT_BASH_PATH = $ckBash
    $ckRefusedCfg = Get-ChatqCheckpoint
    $ckRefusedCli = @(Get-CkCalls).Count
    # each value through chatq -Checkpoint itself: the percent it saved, or
    # null for a refusal
    $ckP = { param($t)
        $said = (chatq -Checkpoint $t *>&1 | ForEach-Object { "$_" } | Out-String -Width 1000)
        if ($said -like '*nothing changed*') { 'null' } elseif ($said -like '*checkpoint: at *') { "$(Get-ChatqCheckpoint)" } else { "odd: $said" }
    }
    $ckNo = @(foreach ($t in '49', '100', '9', '90.5', 'x', '', '5h=90') { & $ckP $t })
    $ckNoCfg = Get-ChatqCheckpoint
    $ckNoCli = @(Get-CkCalls).Count
    $ckYes = @(foreach ($t in '90', '90%', '50', '99', ' 75 ') { & $ckP $t })
    # "off" is no percent: it saves none, and takes the hook out again
    $null = chatq -Checkpoint off *>&1
    $ckYesOff = Get-ChatqCheckpoint
    # on again, as the checks below found it
    $null = chatq -Checkpoint 90 *>&1
    # off, then on again with the plugin failing: it stays off, the gate not made
    Clear-CkCalls
    $ckTold = Join-Path $ckDir 'told\5h-100\21111111-2222-4333-8444-555555555551'
    New-ChatqDir (Split-Path -Parent $ckTold); [System.IO.File]::WriteAllText($ckTold, '')
    $ckOff = (chatq -Checkpoint off *>&1 | ForEach-Object { "$_" } | Out-String).Trim()
    $ckOffCfg = Get-ChatqConfig
    $ckOffGate = Test-Path -LiteralPath $ckGate
    $ckOffTold = Test-Path -LiteralPath $ckTold
    $ckOffHooks = Read-ChatqJson $ckHooksPath
    # off with the plugin failing: the setting and the gate gone, the hook said to be still in the plugin
    $null = chatq -Checkpoint 90 6>&1
    Set-CkFail 'plugin install*'
    $ckOffFail = @(chatq -Checkpoint off *>&1 | ForEach-Object { "$_".Trim() })
    Set-CkFail ''
    $ckOffFailCfg = Get-ChatqCheckpoint
    Set-CkFail 'plugin install*'
    $ckFail = (chatq -Checkpoint 90 *>&1 | ForEach-Object { "$_" } | Out-String).Trim()
    Set-CkFail ''
    $ckFailCfg = Get-ChatqCheckpoint
    $ckFailGate = Test-Path -LiteralPath $ckGate
}
finally {
    $env:CHATQ_CLAUDE = $ckEnvWas.Claude
    $env:CLAUDE_CODE_GIT_BASH_PATH = $ckEnvWas.Bash
    $env:PATH = $ckEnvWas.Path
    Restore-TestFile $script:ChatqConfigPath $ckWas
    Remove-Item -LiteralPath (Join-Path $script:ChatqData 'checkpoint') -Recurse -Force -EA SilentlyContinue
    if (-not $ckPlugWas) { Remove-Item -LiteralPath (Get-ChatqAskPluginDir) -Recurse -Force -EA SilentlyContinue }
}
Check 'chatq -Checkpoint: 50 to 99, a % after it taken' (($ckYes -join ',') -eq '90,90,50,99,75') ($ckYes -join ' / ')
Check 'chatq -Checkpoint: nothing half taken - 49, 100, 9, a fraction, text, off, nothing' (
    ($ckNo -join ',') -eq 'null,null,null,null,null,null,null' -and $ckNoCfg -eq 90 -and $ckNoCli -eq 0 -and $null -eq $ckYesOff) "$($ckNo -join ' / ') | $ckNoCfg $ckNoCli $ckYesOff"
Check 'chatq -Checkpoint 90 says what it does and where its hook is, and saves usage.checkpoint, the rest of usage as it was' (
    $ckOn[0].Trim() -eq 'checkpoint: at 90% of the 5h or weekly window, chats at work are asked for a handoff note, and the continue after the reset quotes it' -and
    $ckOn[1].Trim() -eq 'its hook is in the Claude Code plugin chatq-ask - new chats have it; reload a VS Code window for the chats open in it' -and
    $ckOn[2].Trim() -eq 'it reads the overlay''s usage figure - start cyberdeck, or no chat is asked' -and
    $ckAfter.usage.checkpoint -eq 90 -and $ckAfter.usage.soonMinutes -eq 7) ($ckOn -join ' | ')
Check 'the plugin goes in before the setting is saved, and the gate starts "0 -" with an LF' (
    $ckAtInstall -eq '[]' -and $ckCliOn -like '*plugin install chatq-ask@chatq-local --scope user' -and $ckGateText -ceq "0 -`n") "$ckAtInstall / $ckCliOn / $ckGateText"
$ckPost = @($ckHooks.hooks.PostToolUse)[0]
Check 'its hook: PostToolUse on every tool, 60 s, no status message, the bash gate in front of chatqd' (
    $ckPost.matcher -eq '*' -and [int]$ckPost.hooks[0].timeout -eq 60 -and -not $ckPost.hooks[0].PSObject.Properties['statusMessage'] -and
    ([string]$ckPost.hooks[0].command).StartsWith("g='") -and ([string]$ckPost.hooks[0].command).Contains("/checkpoint'; [ -f ""`$g/gate"" ] || exit 0;") -and
    ([string]$ckPost.hooks[0].command).Contains("chatqd.exe' checkpoint-hook --root '") -and ([string]$ckPost.hooks[0].command).EndsWith('--session $s --sub $a 2>/dev/null && exit 0; exit 0') -and
    $ckHooks.hooks.PermissionRequest[0].matcher -eq 'AskUserQuestion') ($ckHooks | ConvertTo-Json -Depth 6 -Compress)
# the same hook with the hooks' decision native (native/SPEC.md 5.5.3): chatqd checkpoint-hook goes before the
# launcher, the rest is the command as written above; the question hook beside it is the wrapper
$ckNvOld = $env:CHATQ_CHATQD
$ckNvExe = Join-Path $sb 'ck-chatqd.exe'
[System.IO.File]::WriteAllText($ckNvExe, 'not a real binary')
try {
    $ckNv = & {
        function Invoke-ChatqNativePreflight { param($Exe, $Version) $null }
        $env:CHATQ_CHATQD = $ckNvExe
        Get-ChatqAskHooksBlock @{ Ask = $true; Checkpoint = $true; Any = $true }
    }
}
finally { [Environment]::SetEnvironmentVariable('CHATQ_CHATQD', $ckNvOld) }
$ckNvCmd = [string]$ckNv.PostToolUse[0].hooks[0].command
# the same command where no chatqd is picked
$ckPsCmd = & { function Select-ChatqNativeBinary { param($Ver, [switch]$NoStrike) [pscustomobject]@{ Exe = $null; Why = 'not in this check' } }
    [string](Get-ChatqAskHooksBlock @{ Ask = $true; Checkpoint = $true; Any = $true }).PostToolUse[0].hooks[0].command }
$ckNvX = "'" + $ckNvExe.Replace('\', '/').Replace("'", "'\''") + "'"
$ckNvPart = "[ -x $ckNvX ] && /usr/bin/timeout 5 $ckNvX checkpoint-hook --root '$(([string]$script:ChatRoot).Replace('\', '/'))' --session `$s --sub `$a 2>/dev/null && exit 0; "
Check 'its hook with the decision native: chatqd checkpoint-hook before the same PowerShell launcher, the question hook the wrapper' (
    $ckNvCmd.Contains($ckNvPart + 'exec "') -and $ckNvCmd.Replace($ckNvPart, '') -ceq $ckPsCmd -and $ckNv.PermissionRequest[0].hooks[0].command.StartsWith("[ -x '") -and
    $ckNv.PermissionRequest[0].hooks[0].command.Contains(' ask-hook --root ')) ($ckNv | ConvertTo-Json -Depth 6 -Compress)
Check 'a bad value, one beside another parameter, no Git Bash: said, nothing changed, no claude run' (
    $ckBad[0] -eq '-Checkpoint takes 50 to 99 (the percent of a usage window) or off - nothing changed' -and $ckBad[1] -like '*50 to 99*nothing changed' -and $ckBad[2] -like '*50 to 99*nothing changed' -and
    $ckBeside -like '*run it on its own' -and $ckNoBash -like '*needs Git Bash, which Claude Code runs its hooks in, and none is found (CLAUDE_CODE_GIT_BASH_PATH is not set to a bash.exe, and no git on the PATH has bin\bash.exe in its install folder) - nothing changed' -and
    $ckRefusedCfg -eq 90 -and $ckRefusedCli -eq 0) "$($ckBad -join ' | ') / $ckBeside / $ckNoBash / $ckRefusedCfg / $ckRefusedCli"
Check 'chatq -Checkpoint off: the key gone and the rest of usage kept, the gate gone, the told markers kept (on again in the same window tells no one twice), the plugin updated without the hook' (
    $ckOff -eq 'checkpoint: off' -and -not $ckOffCfg.usage.PSObject.Properties['checkpoint'] -and $ckOffCfg.usage.soonMinutes -eq 7 -and -not $ckOffGate -and $ckOffTold -and
    -not $ckOffHooks.hooks.PSObject.Properties['PostToolUse'] -and $ckOffHooks.hooks.PermissionRequest) "$ckOff"
Check 'chatq -Checkpoint off with the plugin update failing: the setting off all the same, and it says the hook is still in the plugin and to run it again' (
    $ckOffFailCfg -eq $null -and @($ckOffFail -like 'the hook is still in the plugin chatq-ask - *run it again').Count -eq 1 -and $ckOffFail -ccontains 'checkpoint: off') ($ckOffFail -join ' | ')
Check 'an install that fails: "checkpoint stays off", the setting not saved, no gate' (
    $ckFail -eq 'checkpoint stays off - claude plugin install failed: Error: no network' -and -not $ckFailCfg -and -not $ckFailGate) "$ckFail / $ckFailCfg / $ckFailGate"
Check 'chatq -Checkpoint is in the cheat sheet and in the chat one' (
    (@(Write-ChatqCheatSheet 6>&1 | ForEach-Object { "$_" }) -join "`n") -like '*chatq -Checkpoint 90|off*' -and (-not $suiteCli -or (@(chat 6>&1 | ForEach-Object { "$_" }) -join "`n") -like '*chatq -Checkpoint 90|off  near the usage limit*')) ''

# what chatqlist says: the time and why, from the overlay's figure
$rlJob = New-TestJob 'card redesign' 'wait for the reserve'
$rlOvWas = Read-TestFile $script:ChatOverlayPath
$rlReset = [DateTimeOffset]::new($now.Year, $now.Month, $now.Day, $now.Hour, $now.Minute, 0, $now.Offset).AddHours(3)
# asked under the home the sandbox's jobs name: its chats live under one
$rlSnap = { param($minsAgo) '{"header":{"usage":[{"provider":"Claude","source":"live","stale":false,"at":' + [DateTimeOffset]::Now.AddMinutes(-$minsAgo).ToUnixTimeMilliseconds() +
    $(if ($rlJob.home) { ',"home":' + (ConvertTo-Json ([string]$rlJob.home)) } else { '' }) + ',"windows":[{"label":"5h","percent":85,"resetsAt":' + $rlReset.ToUnixTimeMilliseconds() + ',"limited":false},{"label":"week","percent":20,"resetsAt":' + $rlReset.AddDays(3).ToUnixTimeMilliseconds() + ',"limited":false}]}]}}' }
try {
    [System.IO.File]::WriteAllText($script:ChatOverlayPath, (& $rlSnap 1), $utf8)
    $rcCfg = Get-ChatqConfig
    Set-ChatqProp $rcCfg 'usage' ([pscustomobject]@{ reserve = [pscustomobject]@{ '5h' = 20 } })
    Save-ChatqJson $script:ChatqConfigPath $rcCfg
    $rlClock = Format-ChatqClockTime $rlReset.LocalDateTime.AddSeconds(60)
    $rlShown = (Write-ChatqList 6>&1 | Out-String -Width 400)
    $rlEta = (Get-ChatqEta @(Find-ChatqJob $rlJob.id) @{})[$rlJob.id]
    # the same figure 40 minutes old: the queue behaves as it did
    [System.IO.File]::WriteAllText($script:ChatOverlayPath, (& $rlSnap 40), $utf8)
    $rlOldEta = (Get-ChatqEta @(Find-ChatqJob $rlJob.id) @{})[$rlJob.id]
}
finally {
    Restore-TestFile $script:ChatOverlayPath $rlOvWas
    Restore-TestFile $script:ChatqConfigPath $rcWas
}
Check 'chatqlist: a job the reserve holds sends when its window resets, with the why beside' (
    $rlEta -eq "$rlClock (keeps 20% of 5h)" -and $rlShown -like "*$rlClock (keeps 20% of 5h)*") "$rlEta | $rlClock"
Check 'chatqlist: no why once the figure is older than 30 minutes' ($rlOldEta -notlike '*keeps*') "$rlOldEta"
$null = Remove-ChatqJob (Find-ChatqJob $rlJob.id) 'test'

# jobs for spare quota (chatq -WhenSpare, src/queue.ps1 Get-ChatqSpareHold): a
# Claude job runs only in the last N minutes of the 5 h window, while it has
# quota left. Fixed times, with the reserve tests' figure helpers above.
$spJob = { param($min = 30, $prov = 'claude', $homeDir = $null) [pscustomobject]@{ id = 'sp1'; provider = $prov; home = $homeDir; whenSpare = $min } }
$spR5 = $rn.AddMinutes(100)
$spN = $spR5.AddMinutes(-10)
# a figure read $ago minutes before $at, the Now it is asked at
$spUse = { param($pct, $resets = $spR5, $ago = 2, $stale = $false, $homeDir = $null, $at = $spN)
    @([pscustomobject]@{ provider = 'Claude'; source = 'live'; at = (& $rnMs $at.AddMinutes(-$ago)); stale = $stale; home = $homeDir; windows = @((& $rnWin '5h' $pct $resets)) }) }
Check 'spare quota: whenSpare is a whole number 5 to 120 - else not a spare job' (
    (Get-ChatqSpareMinutes (& $spJob 5)) -eq 5 -and (Get-ChatqSpareMinutes (& $spJob 120)) -eq 120 -and (Get-ChatqSpareMinutes (& $spJob 30)) -eq 30 -and
    $null -eq (Get-ChatqSpareMinutes (& $spJob 4)) -and $null -eq (Get-ChatqSpareMinutes (& $spJob 121)) -and $null -eq (Get-ChatqSpareMinutes (& $spJob 30.5)) -and
    $null -eq (Get-ChatqSpareMinutes (& $spJob '30')) -and $null -eq (Get-ChatqSpareMinutes (& $spJob $null)) -and $null -eq (Get-ChatqSpareMinutes ([pscustomobject]@{ id = 'x' }))) ''
$spFar = Get-ChatqSpareHold -Usage (& $spUse 40 $spR5 2 $false $null $rn) -Reserve $null -Job (& $spJob 30) -Now $rn
Check 'spare quota: before its last N minutes it waits for their start' (
    $spFar -and $spFar.Kind -eq 'starts' -and -not $spFar.Soft -and $spFar.Until -eq $spR5.AddMinutes(-30)) "$($spFar.Kind) $($spFar.Until)"
$spIn = Get-ChatqSpareHold -Usage (& $spUse 40 $spR5 2 $false $null $spR5.AddMinutes(-30)) -Reserve $null -Job (& $spJob 30) -Now $spR5.AddMinutes(-30)
$spIn2 = Get-ChatqSpareHold -Usage (& $spUse 40) -Reserve $null -Job (& $spJob 30) -Now $spR5.AddMinutes(-10)
$spBefore = Get-ChatqSpareHold -Usage (& $spUse 40 $spR5 2 $false $null $spR5.AddMinutes(-31)) -Reserve $null -Job (& $spJob 30) -Now $spR5.AddMinutes(-31)
Check 'spare quota: it runs from the minute they begin to the reset, not a minute sooner' ($null -eq $spIn -and $null -eq $spIn2 -and $spBefore.Kind -eq 'starts') "$spIn / $spIn2 / $($spBefore.Kind)"
$spFull = Get-ChatqSpareHold -Usage (& $spUse 100) -Reserve $null -Job (& $spJob 30) -Now $spR5.AddMinutes(-10)
$spNoRes = Get-ChatqSpareHold -Usage (& $spUse 99) -Reserve $null -Job (& $spJob 30) -Now $spR5.AddMinutes(-10)
$spRes = Get-ChatqSpareHold -Usage (& $spUse 80) -Reserve @{ '5h' = 20 } -Job (& $spJob 30) -Now $spR5.AddMinutes(-10)
$spResUnder = Get-ChatqSpareHold -Usage (& $spUse 79) -Reserve @{ '5h' = 20 } -Job (& $spJob 30) -Now $spR5.AddMinutes(-10)
$spResWeek = Get-ChatqSpareHold -Usage (& $spUse 99) -Reserve @{ week = 20 } -Job (& $spJob 30) -Now $spR5.AddMinutes(-10)
Check 'spare quota: a used-up window waits for its reset and a minute - the reserve''s share counts as used' (
    $spFull.Kind -eq 'full' -and -not $spFull.Soft -and $spFull.Until -eq $spR5.AddSeconds(60) -and $null -eq $spNoRes -and
    $spRes.Kind -eq 'full' -and $null -eq $spResUnder -and $null -eq $spResWeek) "$($spFull.Kind) $($spFull.Until) / $spNoRes / $($spRes.Kind) / $spResUnder / $spResWeek"
$spNone = Get-ChatqSpareHold -Usage @() -Reserve $null -Job (& $spJob 30) -Now $rn
$spStale = Get-ChatqSpareHold -Usage (& $spUse 10 $spR5 2 $true) -Reserve $null -Job (& $spJob 30) -Now $spR5.AddMinutes(-10)
$spOld = Get-ChatqSpareHold -Usage (& $spUse 10 $spR5 31) -Reserve $null -Job (& $spJob 30) -Now $spR5.AddMinutes(-10)
$spCodexFig = Get-ChatqSpareHold -Usage @(& $rnUse @((& $rnWin '5h' 10 $spR5)) 2 $false $null 'Codex') -Reserve $null -Job (& $spJob 30) -Now $spR5.AddMinutes(-10)
$spOtherHome = Get-ChatqSpareHold -Usage (& $spUse 10 $spR5 2 $false (Join-Path $sb 'spare-other')) -Reserve $null -Job (& $spJob 30 'claude' (Join-Path $sb 'spare-home')) -Now $spR5.AddMinutes(-10)
Check 'spare quota: with no fresh figure - none, stale, over 30 minutes old, another provider''s or home''s - it waits and looks again in 5 minutes, holding nothing awake' (
    ($spNone, $spStale, $spOld, $spCodexFig, $spOtherHome | Where-Object { $_ -and $_.Kind -eq 'no-figure' -and $_.Soft -and $_.Until -eq $spR5.AddMinutes(-5) }).Count -eq 4 -and
    $spNone.Until -eq $rn.AddMinutes(5)) "$($spNone.Kind) / $($spStale.Kind) / $($spOld.Kind) / $($spCodexFig.Kind) / $($spOtherHome.Kind)"
$spPast = Get-ChatqSpareHold -Usage (& $spUse 10 $rn.AddMinutes(-1) 2 $false $null $rn) -Reserve $null -Job (& $spJob 30) -Now $rn
$spNoReset = Get-ChatqSpareHold -Usage (& $spUse 10 $null 2 $false $null $rn) -Reserve $null -Job (& $spJob 30) -Now $rn
$spWeekOnly = Get-ChatqSpareHold -Usage @(& $rnUse @((& $rnWin 'week' 10 $rw)) 2) -Reserve $null -Job (& $spJob 30) -Now $rn
Check 'spare quota: a 5 h window already reset, with no reset time, or no 5 h window at all is no open window - it looks again in 5 minutes' (
    ($spPast, $spNoReset, $spWeekOnly | Where-Object { $_ -and $_.Kind -eq 'no-window' -and $_.Soft -and $_.Until -eq $rn.AddMinutes(5) }).Count -eq 3) "$($spPast.Kind) / $($spNoReset.Kind) / $($spWeekOnly.Kind)"
Check 'spare quota: a Codex job, or a job with no whenSpare, is never held' (
    $null -eq (Get-ChatqSpareHold -Usage @() -Reserve $null -Job (& $spJob 30 'codex') -Now $rn) -and
    $null -eq (Get-ChatqSpareHold -Usage @() -Reserve $null -Job ([pscustomobject]@{ id = 'x'; provider = 'claude' }) -Now $rn)) ''

# -WhenSpare [<minutes>]: the minutes from the line as typed, and the title without them
$spW = { param($t, $l, $off = 0) $x = Resolve-ChatqWhenSpare $t $l $off; "$($x.Minutes)|$(@($x.Target) -join ',')|$($x.Error)|$($x.Note)" }
Check 'chatq -WhenSpare: no number is 30, the title as it came' ((& $spW @('card redesign') 'chatq "card redesign" -Prompt x -WhenSpare') -eq '30|card redesign||') (& $spW @('card redesign') 'chatq "card redesign" -Prompt x -WhenSpare')
Check 'chatq -WhenSpare 45: the number after the switch is the minutes, last, first or in the middle of the title, and a title of one number is kept apart' (
    (& $spW @('card redesign', '45') 'chatq "card redesign" -WhenSpare 45 -Prompt x') -eq '45|card redesign||' -and
    (& $spW @('45', 'card redesign') 'chatq -WhenSpare 45 "card redesign"') -eq '45|card redesign||' -and
    (& $spW @('card', '45', 'redesign') 'chatq card -WhenSpare 45 redesign') -eq '45|card,redesign||' -and
    (& $spW @('45') 'chatq -WhenSpare 45 -Prompt x') -eq '45|||') (
    "$(& $spW @('card', '45', 'redesign') 'chatq card -WhenSpare 45 redesign') / $(& $spW @('45') 'chatq -WhenSpare 45 -Prompt x')")
Check 'chatq -WhenSpare: a number that is not right after the switch stays a word of the title, as does an earlier one' (
    (& $spW @('card redesign', '45') 'chatq "card redesign" 45 -WhenSpare') -eq '30|card redesign,45||' -and
    (& $spW @('card', '45', 'redesign', '45') 'chatq card 45 redesign -WhenSpare 45') -eq '45|card,45,redesign||' -and
    (& $spW @('card', '45') 'chatq card -Prompt 45 -WhenSpare 45') -eq '45|card||' -and
    (& $spW @('card redesign') '') -like '30|card redesign||*') (& $spW @('card', '45', 'redesign', '45') 'chatq card 45 redesign -WhenSpare 45')
Check 'chatq -WhenSpare: a shortened switch name reads its minutes too' (
    (& $spW @('card', '45') 'chatq card -WhenS 45 -Prompt x') -eq '45|card||' -and (& $spW @('card', '45') 'chatq card -whens 45') -eq '45|card||' -and
    (& $spW @('card', '45') 'chatq card -Wh 45') -like '30|card,45||*') (& $spW @('card', '45') 'chatq card -WhenS 45 -Prompt x')
Check 'chatq -WhenSpare: a number whose place in the title cannot be told is refused - never left in it - unless it is the last word' (
    (& $spW @('a b', '45') 'chatq $t -WhenSpare 45') -eq '45|a b||' -and
    (& $spW @('a', '45', 'more') 'chatq $t -WhenSpare 45 more') -like '45|a,45,more|*which word of the title*' -and
    (& $spW @('a', '45', 'more') 'chatq @a -WhenSpare 45 more') -like '45|a,45,more|*which word of the title*') (& $spW @('a', '45', 'more') 'chatq $t -WhenSpare 45 more')
Check 'chatq -WhenSpare: from a splat or a wrapper, with no -WhenSpare on the line, it is 30 and the note says so' (
    (& $spW @('card', '45') 'chatq card @opts') -like '30|card,45||-WhenSpare gave no minutes to read from this call - 30 used' -and
    (& $spW @('card') '& $wrapped @args') -like '30|card||*30 used') (& $spW @('card', '45') 'chatq card @opts')
Check 'chatq -WhenSpare: with two commands on the line it reads the one the shell says runs, and refuses without the place' (
    (& $spW @('b', '5') 'chatq a -WhenSpare 45; chatq b -WhenSpare 5' 24) -eq '5|b||' -and (& $spW @('a', '45') 'chatq a -WhenSpare 45; chatq b -WhenSpare 5' 1) -eq '45|a||' -and
    (& $spW @('b', '5') 'chatq a -WhenSpare 45; chatq b -WhenSpare 5') -like '30|b,5|*more than one command*') (& $spW @('b', '5') 'chatq a -WhenSpare 45; chatq b -WhenSpare 5' 24)
Check 'chatq -WhenSpare: 5 to 120 only, with the reason' (
    (& $spW @('a', '4') 'chatq a -WhenSpare 4') -like '4|a|-WhenSpare takes 5 to 120 minutes*' -and (& $spW @('a', '121') 'chatq a -WhenSpare 121') -like '121|a|-WhenSpare takes*' -and
    (& $spW @('a', '5') 'chatq a -WhenSpare 5') -eq '5|a||' -and (& $spW @('a', '120') 'chatq a -WhenSpare 120') -eq '120|a||') ''

# Get-ChatqSpareHolds: id -> hold, one read of the config and the overlay's figure
$spOvWas = Read-TestFile $script:ChatOverlayPath
$spCfgWas = Read-TestFile $script:ChatqConfigPath
$spNowLocal = Get-Date
$spReset = [DateTimeOffset]::new($spNowLocal.Year, $spNowLocal.Month, $spNowLocal.Day, $spNowLocal.Hour, $spNowLocal.Minute, 0, [DateTimeOffset]::Now.Offset).AddMinutes(100)
$spEtaJob = New-TestJob 'card redesign' 'wait for spare quota'
Set-ChatqProp $spEtaJob 'whenSpare' 30
Save-ChatqJob $spEtaJob
$spEtaJob = Find-ChatqJob $spEtaJob.id
# asked under the home the sandbox's jobs name, as the reserve's snapshot is
$spSnap = { param($minsAgo, $pct, $resetIn = 100) '{"header":{"usage":[{"provider":"Claude","source":"live","stale":false,"at":' + [DateTimeOffset]::Now.AddMinutes(-$minsAgo).ToUnixTimeMilliseconds() +
    $(if ($spEtaJob.home) { ',"home":' + (ConvertTo-Json ([string]$spEtaJob.home)) } else { '' }) +
    ',"windows":[{"label":"5h","percent":' + $pct + ',"resetsAt":' + $spReset.AddMinutes($resetIn - 100).ToUnixTimeMilliseconds() + ',"limited":false}]}]}}' }
try {
    $spCfg = Get-ChatqConfig
    Set-ChatqProp $spCfg 'usage' ([pscustomobject]@{ soonMinutes = 7 })
    Save-ChatqJson $script:ChatqConfigPath $spCfg
    [System.IO.File]::WriteAllText($script:ChatOverlayPath, (& $spSnap 1 40), $utf8)
    $spPlain = [pscustomobject]@{ id = 'sp-plain'; provider = 'claude'; home = $null }
    $spHolds = Get-ChatqSpareHolds @((& $spJob 30), $spPlain, [pscustomobject]@{ id = 'sp-cx'; provider = 'codex'; home = $null; whenSpare = 30 }) $spNowLocal
    Check 'spare quota: the holds are by job id, for the Claude spare jobs that wait' (
        $spHolds.Count -eq 1 -and $spHolds['sp1'].Kind -eq 'starts' -and $spHolds['sp1'].Until -eq $spReset.LocalDateTime.AddMinutes(-30)) "$($spHolds.Keys -join ',')"
    $spFrom = Format-ChatqClockTime $spReset.LocalDateTime.AddMinutes(-30)
    $spEta = (Get-ChatqEta @($spEtaJob) @{})[$spEtaJob.id]
    # a figure 40 minutes old is none: the job still waits, and says why
    [System.IO.File]::WriteAllText($script:ChatOverlayPath, (& $spSnap 40 40), $utf8)
    $spEtaOld = (Get-ChatqEta @($spEtaJob) @{})[$spEtaJob.id]
    # inside the last 30 minutes with quota left: no wait, the job is next
    [System.IO.File]::WriteAllText($script:ChatOverlayPath, (& $spSnap 1 40 20), $utf8)
    $spEtaIn = (Get-ChatqEta @($spEtaJob) @{})[$spEtaJob.id]
}
finally {
    Restore-TestFile $script:ChatOverlayPath $spOvWas
    Restore-TestFile $script:ChatqConfigPath $spCfgWas
}
Check 'chatqlist: a spare quota job says it waits, and from when' (
    $spEta -eq "waits for spare quota, from $spFrom") "$spEta | $spFrom"
Check 'chatqlist: with no fresh figure it says so' ($spEtaOld -eq 'waits for spare quota - no fresh usage figure') "$spEtaOld"
Check 'chatqlist: inside its last minutes it no longer says it waits' ($spEtaIn -notlike '*spare quota*') "$spEtaIn"
$null = Remove-ChatqJob (Find-ChatqJob $spEtaJob.id) 'test'
Check 'spare quota: the words for each wait' (
    (Format-ChatqSpareWhy @{ Kind = 'full'; Until = $rn.AddHours(2) } $rn) -like 'waits for spare quota - the 5h window is used up until *' -and
    (Format-ChatqSpareWhy @{ Kind = 'no-window'; Until = $rn } $rn) -eq 'waits for spare quota - no 5h window is open' -and
    (Format-ChatqSpareWhy @{ Kind = 'no-figure'; Until = $rn } $rn) -eq 'waits for spare quota - no fresh usage figure') ''

# chatq ... -WhenSpare as typed: the minutes on the job, the lines said, Codex and an open job refused
$spPass = Lock-Queue { chatq 'card redesign' -Prompt 'in the spare quota' -WhenSpare 45 *>&1 | ForEach-Object { "$_" } | Out-String -Width 300 }
$spMade = @(Get-ChatqJobs | Where-Object { (Read-ChatqPrompt $_) -eq 'in the spare quota' })[0]
$spDefault = Lock-Queue { chatq 'card redesign' -Prompt 'in the spare default' -WhenSpare *> $null }
$spMadeDef = @(Get-ChatqJobs | Where-Object { (Read-ChatqPrompt $_) -eq 'in the spare default' })[0]
Check 'chatq -WhenSpare 45 queues the job with whenSpare 45 and says when it runs' (
    $spMade -and $spMade.whenSpare -eq 45 -and $spPass -like '*runs only in the last 45 min of the 5h window, while it has quota left*') "$($spMade.whenSpare) | $spPass"
Check 'chatq -WhenSpare alone is 30 minutes, and the title keeps its words' ($spMadeDef -and $spMadeDef.whenSpare -eq 30 -and $spMadeDef.cwd -eq $projA) "$($spMadeDef.whenSpare) $($spMadeDef.cwd)"
# a shortened switch, a number in the middle of the title, and a splat (which has no line to read)
$null = Lock-Queue { chatq 'card redesign' -Prompt 'in the spare short' -WhenS 50 *> $null }
$spMadeShort = @(Get-ChatqJobs | Where-Object { (Read-ChatqPrompt $_) -eq 'in the spare short' })[0]
$null = Lock-Queue { chatq card -WhenSpare 55 redesign -Prompt 'in the spare mid' *> $null }
$spMadeMid = @(Get-ChatqJobs | Where-Object { (Read-ChatqPrompt $_) -eq 'in the spare mid' })[0]
$spOpts = @{ Prompt = 'in the spare splat'; WhenSpare = $true }
$spSplat = Lock-Queue { chatq 'card redesign' @spOpts *>&1 | ForEach-Object { "$_" } | Out-String -Width 300 }
$spMadeSplat = @(Get-ChatqJobs | Where-Object { (Read-ChatqPrompt $_) -eq 'in the spare splat' })[0]
Check 'chatq -WhenS 50 and a number in the middle of the title: the minutes on the job, the chat found by the words that are left' (
    $spMadeShort -and $spMadeShort.whenSpare -eq 50 -and $spMadeMid -and $spMadeMid.whenSpare -eq 55 -and $spMadeMid.cwd -eq $projA) "$($spMadeShort.whenSpare) / $($spMadeMid.whenSpare) $($spMadeMid.cwd)"
Check 'chatq @splat -WhenSpare: 30 minutes, and it says no minutes were read' (
    $spMadeSplat -and $spMadeSplat.whenSpare -eq 30 -and $spSplat -like '*gave no minutes to read from this call - 30 used*') "$($spMadeSplat.whenSpare) | $spSplat"
$spCount = @(Get-ChatqJobs).Count
$spBad = Lock-Queue { chatq 'card redesign' -Prompt 'in the spare bad' -WhenSpare 4 *>&1 | ForEach-Object { "$_" } | Out-String -Width 300 }
$spCodex = Lock-Queue { chatq 'Codex gitignore thread' -Prompt 'in the spare codex' -WhenSpare 30 *>&1 | ForEach-Object { "$_" } | Out-String -Width 300 }
$spOpen = Lock-Queue { chatq $spMade.seq -WhenSpare *>&1 | ForEach-Object { "$_" } | Out-String -Width 300 }
Check 'chatq -WhenSpare outside 5 to 120, for a Codex chat, or beside a job number queues nothing and says why' (
    @(Get-ChatqJobs).Count -eq $spCount -and $spBad -like '*5 to 120 minutes*nothing queued*' -and $spCodex -like '*-WhenSpare is for a Claude chat*nothing queued*' -and
    $spOpen -like '*only opens one; nothing changed*') "$spBad | $spCodex | $spOpen"
Check 'chatq -WhenSpare is in the cheat sheet' ((@(Write-ChatqCheatSheet 6>&1 | ForEach-Object { "$_" }) -join "`n").Contains('-WhenSpare [30]')) ''
foreach ($spX in @($spMade, $spMadeDef, $spMadeShort, $spMadeMid, $spMadeSplat)) { if ($spX) { $null = Remove-ChatqJob (Find-ChatqJob $spX.id) 'test' } }

# chatusage: what the command prints, from fake transcripts - a
# repeated message, a subagent's file, two days, two projects, a file and a
# record from before the window
$cuHome = Join-Path $sb 'usage-claude'
$cuRoot = Join-Path $cuHome 'projects'
$cuNoon = (Get-Date).Date.AddHours(12)
function New-UsageRecord([string]$Msg, [string]$Req, [datetime]$At, [string]$Cwd, [int[]]$Tok, [string]$Model = 'claude-opus-5', [switch]$Side) {
    ConvertTo-NodeJson ([ordered]@{ type = 'assistant'; isSidechain = [bool]$Side; requestId = $Req; timestamp = $At.ToUniversalTime().ToString('o'); cwd = $Cwd
            message = [ordered]@{ id = $Msg; model = $Model; role = 'assistant'; content = @([ordered]@{ type = 'text'; text = 'x' })
                usage = [ordered]@{ input_tokens = $Tok[0]; output_tokens = $Tok[1]; cache_creation_input_tokens = $Tok[2]; cache_read_input_tokens = $Tok[3] } } })
}
function Write-UsageFile([string]$Proj, [string]$Rel, [string[]]$Lines, [datetime]$Written) {
    $p = Join-Path (Join-Path $cuRoot (Get-Slug $Proj)) $Rel
    $null = New-Item -ItemType Directory -Path (Split-Path $p -Parent) -Force
    [System.IO.File]::WriteAllText($p, ($Lines -join "`n") + "`n", $utf8)
    (Get-Item -LiteralPath $p).LastWriteTime = $Written
}
$cuUser = ConvertTo-NodeJson ([ordered]@{ type = 'user'; timestamp = $cuNoon.ToUniversalTime().ToString('o'); cwd = $projA; message = [ordered]@{ role = 'user'; content = '"usage" of the "assistant"' } })
$cuDup = New-UsageRecord 'msg_1' 'req_1' $cuNoon $projA 100, 50, 1000, 2000
Write-UsageFile $projA 'chat1.jsonl' @(
    $cuUser, $cuDup, $cuDup,
    (New-UsageRecord 'msg_2' 'req_2' $cuNoon.AddMinutes(5) $projA 10, 5, 0, 0),
    (New-UsageRecord 'msg_3' 'req_3' $cuNoon.AddDays(-1) $projA 200, 100, 0, 5000),
    (New-UsageRecord 'msg_x' 'req_x' $cuNoon $projA 0, 0, 0, 0 '<synthetic>'),
    (New-UsageRecord 'msg_7' 'req_7' $cuNoon.AddDays(-10) $projA 9000, 9000, 9000, 9000)) (Get-Date)
Write-UsageFile $projA 'chat1\subagents\agent-1.jsonl' @(
    (New-UsageRecord 'msg_4' 'req_4' $cuNoon.AddMinutes(9) $projA 1, 2, 3, 4 -Side)) (Get-Date)
Write-UsageFile $projA 'old.jsonl' @((New-UsageRecord 'msg_6' 'req_6' $cuNoon.AddDays(-20) $projA 800000, 1, 1, 1)) (Get-Date).AddDays(-20)
Write-UsageFile $projM 'chat2.jsonl' @((New-UsageRecord 'msg_5' 'req_5' $cuNoon.AddMinutes(1) $projM 1000, 500, 0, 0)) (Get-Date)
if (-not $suiteCli) { Write-Host '  skip  chatusage: what the command prints - no -Cli <exe> given' -ForegroundColor Yellow }
else {
$cuHomeWas = $script:ChatClaudeHome
try {
    $script:ChatClaudeHome = $cuHome
    $cuOut = (chatusage -Days 7 6>&1 | Out-String -Width 200)
    $cuCodex = (chatusage -Provider codex 6>&1 | Out-String -Width 200)
    $cuNone = (chatusage -Days 7 -Provider claude -AllProjects 6>&1 | Out-String -Width 200)
}
finally { $script:ChatClaudeHome = $cuHomeWas }
Check 'chatusage: prints a line per day and a total, in compact counts' (
    $cuOut -match [regex]::Escape($cuNoon.ToString('yyyy-MM-dd')) -and $cuOut -match 'total\s+311\s+157\s+1\.0k\s+7\.0k\s+4' -and $cuOut -match 'no cost') $cuOut
Check 'chatusage: -Provider codex says it has no figures' ($cuCodex -like '*not read*' -and $cuCodex -notlike '*total*') $cuCodex
Check 'chatusage: -AllProjects total takes both projects' ($cuNone -match 'total\s+1\.3k') $cuNone
}
Remove-Item -LiteralPath $cuHome -Recurse -Force -EA SilentlyContinue

# chatcache: when each chat's prompt cache runs out, from fake transcripts and
# the clock seam. One project with a chat for each case, a sibling project
# whose slug has this one's as a prefix, and the time moved with
# $script:ChatqClockSeam. Replies are given by minutes before $ccNow.
$ccHome = Join-Path $sb 'cache-claude'
$ccProj = Join-Path $work 'projCc'
$ccOther = Join-Path $work 'projCcOther'
foreach ($d in $ccProj, $ccOther) { $null = New-Item -ItemType Directory -Path $d -Force }
$ccNow = Get-Date
function New-CacheReply([datetime]$At, [int]$Read, [int]$Made, [int]$H1 = 0, [string]$Cwd, [switch]$Side, [string]$Model = 'claude-opus-5') {
    ConvertTo-NodeJson ([ordered]@{ type = 'assistant'; isSidechain = [bool]$Side; requestId = "req_$([guid]::NewGuid().ToString('N'))"; timestamp = $At.ToUniversalTime().ToString('o'); cwd = $Cwd
            message = [ordered]@{ id = "msg_$([guid]::NewGuid().ToString('N'))"; model = $Model; role = 'assistant'; content = @([ordered]@{ type = 'text'; text = 'x' })
                usage = [ordered]@{ input_tokens = 6; output_tokens = 40; cache_creation_input_tokens = $Made; cache_read_input_tokens = $Read
                    cache_creation = [ordered]@{ ephemeral_5m_input_tokens = ($Made - $H1); ephemeral_1h_input_tokens = $H1 } } } })
}
function New-CacheChat([string]$Proj, [string]$Id, [string]$Title, [string[]]$Replies, [datetime]$Written, [int]$PadBytes = 0, [switch]$Crlf) {
    $dir = Join-Path (Join-Path $ccHome 'projects') (Get-Slug $Proj)
    $null = New-Item -ItemType Directory -Path $dir -Force
    $p = Join-Path $dir "$Id.jsonl"
    $lines = [System.Collections.Generic.List[string]]::new()
    $lines.Add((ConvertTo-NodeJson ([ordered]@{ type = 'user'; isSidechain = $false; timestamp = $Written.AddHours(-1).ToUniversalTime().ToString('o'); cwd = $Proj; sessionId = $Id
                    message = [ordered]@{ role = 'user'; content = "ask for $Title" } })))
    if ($PadBytes) {
        $lines.Add((ConvertTo-NodeJson ([ordered]@{ type = 'user'; isSidechain = $false; timestamp = $Written.AddHours(-1).ToUniversalTime().ToString('o'); sessionId = $Id
                        message = [ordered]@{ role = 'user'; content = @([ordered]@{ type = 'tool_result'; content = ('y' * $PadBytes) }) } })))
    }
    # each reply's request sent by a tool result at the reply's own time,
    # unless the case gives the user record before it itself
    $prev = ''
    foreach ($r in $Replies) {
        if ($r.StartsWith('{"type":"assistant"') -and -not $prev.StartsWith('{"type":"user"')) {
            $lines.Add((ConvertTo-NodeJson ([ordered]@{ type = 'user'; isSidechain = $r.Contains('"isSidechain":true'); timestamp = [regex]::Match($r, '"timestamp":"([^"]*)"').Groups[1].Value; sessionId = $Id
                            message = [ordered]@{ role = 'user'; content = @([ordered]@{ type = 'tool_result'; content = 'ok' }) } })))
        }
        $lines.Add($r)
        $prev = $r
    }
    $lines.Add((ConvertTo-NodeJson ([ordered]@{ type = 'ai-title'; aiTitle = $Title; sessionId = $Id })))
    $nl = if ($Crlf) { "`r`n" } else { "`n" }
    [System.IO.File]::WriteAllText($p, ($lines -join $nl) + $nl, $utf8)
    (Get-Item -LiteralPath $p).LastWriteTime = $Written
}
$ccAgo = { param($m) $ccNow.AddMinutes(-$m) }
$ccId = { param($n) ('cc{0:000000}-0000-4000-8000-{0:000000000000}' -f $n) }
# A: 5 min cache, 3 min ago: 2 min left, 100k cached
New-CacheChat $ccProj (& $ccId 1) 'Cache A five minute' @((New-CacheReply (& $ccAgo 3) 98000 2000 0 $ccProj)) (& $ccAgo 3)
# B: 18 min ago it only read, but an earlier reply wrote the 1 h cache: 1 h, 42 min left
New-CacheChat $ccProj (& $ccId 2) 'Cache B kept one hour' @((New-CacheReply (& $ccAgo 40) 10000 40000 40000 $ccProj), (New-CacheReply (& $ccAgo 18) 50000 0 0 $ccProj)) (& $ccAgo 18)
# C: the last reply wrote the 1 h cache: 50 min left
New-CacheChat $ccProj (& $ccId 3) 'Cache C wrote one hour' @((New-CacheReply (& $ccAgo 10) 20000 3000 3000 $ccProj)) (& $ccAgo 10)
# D: 5 min cache, 9 min ago: cold, 7k that a resume sends again
New-CacheChat $ccProj (& $ccId 4) 'Cache D cold' @((New-CacheReply (& $ccAgo 9) 6000 1000 0 $ccProj)) (& $ccAgo 9)
# E: 3 hours ago: cold, and not opened
New-CacheChat $ccProj (& $ccId 5) 'Cache E long cold' @((New-CacheReply (& $ccAgo 180) 6000 1000 0 $ccProj)) (& $ccAgo 180)
# F: 12 min ago on the 5 min cache - cold, but a session at work now: busy
New-CacheChat $ccProj (& $ccId 6) 'Cache F at work' @((New-CacheReply (& $ccAgo 12) 30000 500 0 $ccProj)) (& $ccAgo 12)
# G: a real reply 4 min ago, then a subagent's and a limit notice after it: neither counts
New-CacheChat $ccProj (& $ccId 7) 'Cache G notices after' @(
    (New-CacheReply (& $ccAgo 4) 70000 500 0 $ccProj),
    (New-CacheReply (& $ccAgo 2) 999000 1000 1000 $ccProj -Side),
    (New-CacheReply (& $ccAgo 1) 0 0 0 $ccProj -Model '<synthetic>')) (& $ccAgo 1)
# H: a reply that cached nothing is no cache to run out
New-CacheChat $ccProj (& $ccId 8) 'Cache H nothing cached' @((New-CacheReply (& $ccAgo 1) 0 0 0 $ccProj)) (& $ccAgo 1)
# I: more than a day ago: not listed at all
New-CacheChat $ccProj (& $ccId 9) 'Cache I a day gone' @((New-CacheReply (& $ccAgo 1800) 6000 1000 0 $ccProj)) (& $ccAgo 1800)
# K: a tool input keyed a and A (5.1's parser throws on it): read off the text
New-CacheChat $ccProj (& $ccId 10) 'Cache K keys a and A' @((New-CacheReply (& $ccAgo 2) 60000 800 0 $ccProj).Replace('"content":', '"zz":{"a":1,"A":2},"content":')) (& $ccAgo 2)
# L: a long record before the reply, so the tail read starts inside one
New-CacheChat $ccProj (& $ccId 11) 'Cache L long file' @((New-CacheReply (& $ccAgo 1) 80000 100 0 $ccProj)) (& $ccAgo 1) -PadBytes 700000
# M: the 1 h cache written 30 min ago, then 25 replies that only read it (a long run of
# tool calls): the last 20 replies hold no write, the chat is still on the 1 h cache
New-CacheChat $ccProj (& $ccId 13) 'Cache M long read run' @(
    (New-CacheReply (& $ccAgo 30) 10000 40000 40000 $ccProj)
    foreach ($i in 0..24) { New-CacheReply (& $ccAgo (29 - $i * 0.5)) 60000 0 0 $ccProj }) (& $ccAgo 17)
# N: at work, but nothing of its reply is in the transcript yet
New-CacheChat $ccProj (& $ccId 14) 'Cache N no reply yet' @() (& $ccAgo 2)
# O: the 5 min cache, its reply exactly 5 min ago: out at this very second, so cold
New-CacheChat $ccProj (& $ccId 15) 'Cache O on the second' @((New-CacheReply (& $ccAgo 5) 4000 1000 0 $ccProj)) (& $ccAgo 5)
# P: the 5 min cache, 59 min ago: cold, but opened for what a resume sends again
New-CacheChat $ccProj (& $ccId 16) 'Cache P nearly an hour' @((New-CacheReply (& $ccAgo 59) 8000 2000 0 $ccProj)) (& $ccAgo 59)
# Q: written with CRLF line ends, and a tool input keyed a and A: read off the text with a \r on each line
New-CacheChat $ccProj (& $ccId 17) 'Cache Q crlf lines' @((New-CacheReply (& $ccAgo 2) 40000 500 500 $ccProj).Replace('"content":', '"zz":{"a":1,"A":2},"content":')) (& $ccAgo 2) -Crlf
# R: a long answer - its request sent 3 min ago, the reply written 1 min ago: the
# 5 min cache counts from the request, 2 min left, not 4
New-CacheChat $ccProj (& $ccId 18) 'Cache R long answer' @(
    (ConvertTo-NodeJson ([ordered]@{ type = 'user'; isSidechain = $false; timestamp = (& $ccAgo 3).ToUniversalTime().ToString('o'); sessionId = (& $ccId 18)
            message = [ordered]@{ role = 'user'; content = 'write it all out' } })),
    (New-CacheReply (& $ccAgo 1) 30000 2000 0 $ccProj)) (& $ccAgo 1)
# the sibling project
New-CacheChat $ccOther (& $ccId 12) 'Cache other project' @((New-CacheReply (& $ccAgo 2) 9000 100 0 $ccOther)) (& $ccAgo 2)

if (-not $suiteCli) { Write-Host '  skip  chatcache: what the command prints - no -Cli <exe> given' -ForegroundColor Yellow }
else {
$ccHomeWas = $script:ChatClaudeHome
try {
    $script:ChatClaudeHome = $ccHome
    Push-Location -LiteralPath $ccProj
    try {
        $ccOut = (chatcache 6>&1 | Out-String -Width 200)
        $ccOutAll = (chatcache -AllProjects 6>&1 | Out-String -Width 200)
        $ccCodex = (chatcache -Provider codex 6>&1 | Out-String -Width 200)
    }
    finally { Pop-Location }
    # a project whose one chat went cold long ago
    $ccColdProj = Join-Path $work 'projCcCold'
    $null = New-Item -ItemType Directory -Path $ccColdProj -Force
    New-CacheChat $ccColdProj (& $ccId 30) 'Cache long cold' @((New-CacheReply (& $ccAgo 90) 5000 100 0 $ccColdProj)) (& $ccAgo 90)
    Push-Location -LiteralPath $ccColdProj
    try { $ccOutCold = (chatcache 6>&1 | Out-String -Width 200) }
    finally { Pop-Location }
}
finally { $script:ChatClaudeHome = $ccHomeWas }
# chatcache runs in chatq-cli, on the machine's clock and process table: a chat
# at work (F and N, cold here) is the vector cli-cache's and cmd::cache's
Check 'chatcache: lists the warm ones with time left, cache and size, soonest first, and counts the cold' (
    $ccOut -like '*Codex is not covered*' -and $ccOut -like '*warm * left (5m cache)*Cache G*' -and
    $ccOut -like '*warm 1m left (5m cache)*100k*Cache A*' -and $ccOut -like '*warm 4?m left (1h cache)*50.0k*Cache B*' -and $ccOut -like '*warm 4?m left (1h cache)*Cache C*' -and
    $ccOut.IndexOf('Cache G') -lt $ccOut.IndexOf('Cache A') -and $ccOut.IndexOf('Cache A') -lt $ccOut.IndexOf('Cache B') -and
    $ccOut -like '*warm 4?m left (1h cache)*60.0k*Cache M*' -and
    $ccOut -match '(?m)^  7 cold - a resume sends the whole prompt again\s*$' -and $ccOut -notlike '*Cache D*' -and $ccOut -notlike '*other project*') $ccOut
Check 'chatcache -AllProjects adds the other project' ($ccOutAll -like '*Cache other project*' -and $ccOutAll -like '*projCcOther*') $ccOutAll
Check 'chatcache -Provider codex says it is not covered and lists nothing' ($ccCodex -like '*Codex is not covered*' -and $ccCodex -notlike '*warm*' -and $ccCodex -notlike '*cold*') $ccCodex
Check 'chatcache: where nothing is warm it says so and counts the cold' (
    $ccOutCold -like '*no chat has a warm cache*' -and $ccOutCold -match '(?m)^  1 cold - ') $ccOutCold
}
Check 'chatcache is on the cheat sheet, has help, and the lazy shell has a stand-in for it' (
    (-not $suiteCli -or (chat *>&1 | Out-String -Width 300).Contains('chatcache [-AllProjects]')) -and (Get-Help chatcache).Synopsis -like 'Which chats*prompt cache*' -and 'chatcache' -in $script:ChatShellCommands) ''
Remove-Item -LiteralPath $ccHome -Recurse -Force -EA SilentlyContinue

# chatchanges: the files each turn of a chat changed, from fake transcripts -
# an edit that failed, a Write that made a file, a MultiEdit, a prompt with a
# reminder beside it, a command's echo that is no turn, a notebook, a path
# outside the project, one file under two spellings, a subagent's edit, a
# call written twice, and a record 5.1's parser throws on
Section 'chatchanges'
$tcProj = Join-Path $work 'projTc'
$null = New-Item -ItemType Directory -Path $tcProj -Force
$tcId = '18181818-1818-4181-8181-181818181818'
$tcBase = (Get-Date).ToUniversalTime().AddHours(-3)
$tcAt = { param([int]$Min) $tcBase.AddMinutes($Min).ToString('o') }
$tcSid = $tcId
function New-TcUser($Content, [int]$Min) {
    ConvertTo-NodeJson ([ordered]@{ parentUuid = $null; isSidechain = $false; type = 'user'; message = [ordered]@{ role = 'user'; content = $Content }
            uuid = [guid]::NewGuid().ToString(); timestamp = (& $tcAt $Min); cwd = $tcProj; sessionId = $tcSid })
}
function New-TcCall([string]$Id, [string]$Name, $In, [int]$Min, [switch]$Side) {
    ConvertTo-NodeJson ([ordered]@{ parentUuid = $null; isSidechain = [bool]$Side; type = 'assistant'
            message = [ordered]@{ model = 'claude-opus-5'; id = "msg_$Id"; type = 'message'; role = 'assistant'
                content = @([ordered]@{ type = 'tool_use'; id = $Id; name = $Name; input = $In }) }
            uuid = [guid]::NewGuid().ToString(); timestamp = (& $tcAt $Min); cwd = $tcProj; sessionId = $tcSid })
}
function New-TcResult([string]$Id, [string]$Text, [int]$Min, [switch]$Err) {
    $b = [ordered]@{ tool_use_id = $Id; type = 'tool_result'; content = $Text }
    if ($Err) { $b.is_error = $true }
    ConvertTo-NodeJson ([ordered]@{ parentUuid = $null; isSidechain = $false; type = 'user'; message = [ordered]@{ role = 'user'; content = @($b) }
            uuid = [guid]::NewGuid().ToString(); timestamp = (& $tcAt $Min); cwd = $tcProj; sessionId = $tcSid })
}
$tcA = Join-Path $tcProj 'src\a.ps1'
$tcB = Join-Path $tcProj 'src\b.ps1'
$tcC = Join-Path $tcProj 'src\c.ps1'
$tcNew = Join-Path $tcProj 'docs\new.md'
$tcNb = Join-Path $tcProj 'nb\x.ipynb'
$tcOut = 'C:/Users/someone/plans/p.md'
$tcFlip = if ($tcProj[0] -cmatch '[A-Z]') { $tcProj.Substring(0, 1).ToLower() + $tcProj.Substring(1) } else { $tcProj.Substring(0, 1).ToUpper() + $tcProj.Substring(1) }
$tcNew2 = ($tcFlip -replace '\\', '/') + '/docs/new2.md'
$tcNew2Same = Join-Path $tcProj 'docs\new2.md'
$tcCase = (New-TcCall 'toolu_c1' 'Edit' ([ordered]@{ file_path = $tcB; old_string = 'x'; new_string = 'y' }) 33).Replace('"content":', '"zz":{"a":1,"A":2},"content":')
$tcEdit3 = New-TcCall 'toolu_30' 'Edit' ([ordered]@{ file_path = $tcA; old_string = 'q'; new_string = 'r' }) 21
$tcLines = @(
    (New-TcCall 'toolu_00' 'Read' ([ordered]@{ file_path = $tcA }) 0),
    (New-TcUser "add the parser`nand its second line, which is not shown" 1),
    (New-TcCall 'toolu_10' 'Edit' ([ordered]@{ file_path = $tcA; old_string = 'a'; new_string = 'b' }) 2),
    (New-TcResult 'toolu_10' 'The file has been updated successfully.' 2),
    (New-TcCall 'toolu_11' 'Edit' ([ordered]@{ file_path = $tcA; old_string = 'zzz'; new_string = 'b' }) 3),
    (New-TcResult 'toolu_11' 'String to replace not found in file.' 3 -Err),
    (New-TcCall 'toolu_12' 'Write' ([ordered]@{ file_path = $tcNew; content = 'hello' }) 4),
    (New-TcResult 'toolu_12' 'File created successfully at: docs/new.md' 4),
    (New-TcCall 'toolu_13' 'MultiEdit' ([ordered]@{ file_path = $tcB; edits = @([ordered]@{ old_string = '1'; new_string = '2' }, [ordered]@{ old_string = '3'; new_string = '4' }, [ordered]@{ old_string = '5'; new_string = '6' }) }) 5),
    (New-TcResult 'toolu_13' 'Applied 3 edits.' 5),
    (New-TcUser 'what does it do?' 10),
    (New-TcCall 'toolu_20' 'Read' ([ordered]@{ file_path = $tcB }) 11),
    (New-TcUser @([ordered]@{ type = 'text'; text = 'fix the rest' }, [ordered]@{ type = 'text'; text = '<system-reminder>a hook said so</system-reminder>' }) 20),
    $tcEdit3, $tcEdit3,
    (New-TcResult 'toolu_30' 'The file has been updated successfully.' 21),
    (New-TcCall 'toolu_31' 'Write' ([ordered]@{ file_path = $tcC; content = 'again' }) 22),
    (New-TcResult 'toolu_31' 'The file /x/src/c.ps1 has been updated successfully.' 22),
    (New-TcCall 'toolu_32' 'NotebookEdit' ([ordered]@{ notebook_path = $tcNb; new_source = 's'; cell_id = 'c1' }) 23),
    (New-TcCall 'toolu_33' 'Edit' ([ordered]@{ file_path = $tcOut; old_string = 'a'; new_string = 'b' }) 24),
    (New-TcCall 'toolu_34' 'Bash' ([ordered]@{ command = 'sed -i s/a/b/ src/a.ps1' }) 25),
    (New-TcUser '<command-name>/model</command-name><command-args>opus</command-args>' 28),
    (New-TcUser 'ship it' 30),
    (New-TcCall 'toolu_40' 'Write' ([ordered]@{ file_path = $tcNew2; content = 'n' }) 31),
    (New-TcResult 'toolu_40' 'File created successfully at: docs/new2.md' 31),
    (New-TcCall 'toolu_41' 'Edit' ([ordered]@{ file_path = $tcNew2Same; old_string = 'n'; new_string = 'm' }) 32),
    $tcCase,
    (ConvertTo-NodeJson ([ordered]@{ type = 'ai-title'; aiTitle = 'Changes ledger'; sessionId = $tcSid }))
)
$tcPath = Join-Path (Join-Path (Join-Path $claudeHome 'projects') (Get-Slug $tcProj)) "$tcId.jsonl"
$null = New-Item -ItemType Directory -Path (Split-Path $tcPath -Parent) -Force
[System.IO.File]::WriteAllText($tcPath, ($tcLines -join "`n") + "`n", $utf8)
# the subagent's own transcript: an edit of a.ps1 in the third turn, and one
# before the first prompt, which no turn owns
$tcSub = Join-Path (Join-Path (Split-Path $tcPath -Parent) $tcId) 'subagents\workflows\wf_1\agent-a1.jsonl'
$null = New-Item -ItemType Directory -Path (Split-Path $tcSub -Parent) -Force
[System.IO.File]::WriteAllText($tcSub, ((
            (New-TcCall 'toolu_s0' 'Edit' ([ordered]@{ file_path = $tcA; old_string = 'e'; new_string = 'f' }) -5 -Side),
            (New-TcCall 'toolu_s1' 'Edit' ([ordered]@{ file_path = $tcA; old_string = 'g'; new_string = 'h' }) 26 -Side)) -join "`n") + "`n", $utf8)
[System.IO.File]::WriteAllText((Join-Path (Split-Path $tcSub -Parent) 'journal.jsonl'), '{"event":"x","name":"Edit"}' + "`n", $utf8)

$tcWas = $PWD.Path
try {
    Set-Location -LiteralPath $tcProj
    if ($suiteCli) {
        $tcOut1 = (chatchanges 6>&1 | Out-String -Width 200)
        $tcOut2 = (chatchanges 'Changes ledger' -Turns 1 6>&1 | Out-String -Width 200)
        $tcOut3 = (chatchanges 'Changes ledger' -Since 10m 6>&1 | Out-String -Width 200)
        $tcOut4 = (chatchanges 'Changes ledger' -Since 12h 6>&1 | Out-String -Width 200)
        $tcOut5 = (chatchanges -Since soon 6>&1 | Out-String -Width 200)
        $tcOut6 = (chatchanges 'Codex gitignore thread' 6>&1 | Out-String -Width 200)
    }
    # the completer reads the index, which the chatchanges run above brings up
    # to date only where there is a chatq-cli
    Sync-ChatIndex
    $tcTabOut = @((TabExpansion2 -inputScript 'chatchanges Chang' -cursorColumn 17).CompletionMatches | ForEach-Object CompletionText)
}
finally { Set-Location -LiteralPath $tcWas }
$tcDot = [regex]::Escape($script:ChatqDot)
if (-not $suiteCli) { Write-Host '  skip  chatchanges: what the command prints - no -Cli <exe> given' -ForegroundColor Yellow }
else {
Check 'chatchanges: with no target, the newest Claude chat of this project - its turns, each file with its count' (
    $tcOut1 -match "(?m)^  Changes ledger  $tcDot  3 turns with file changes\s*$" -and
    $tcOut1 -match '(?m)^  \d\d-\d\d \d\d:\d\d  add the parser\s*$' -and $tcOut1 -match '(?m)^  \d\d-\d\d \d\d:\d\d  ship it\s*$' -and
    $tcOut1 -match '(?m)^      src/a\.ps1 +1 edit\s*$' -and $tcOut1 -match '(?m)^      docs/new\.md +created\s*$' -and $tcOut1 -match '(?m)^      src/b\.ps1 +3 edits\s*$') $tcOut1
Check 'chatchanges: a subagent''s edit is marked, a created file that was edited again says both' (
    $tcOut1 -match '(?m)^      src/a\.ps1 +2 edits \(1 by subagent\)\s*$' -and $tcOut1 -match '(?m)^      docs/new2\.md +created, 1 edit\s*$') $tcOut1
Check 'chatchanges: the turns are oldest first, newest last' (
    $tcOut1.IndexOf('add the parser') -lt $tcOut1.IndexOf('fix the rest') -and $tcOut1.IndexOf('fix the rest') -lt $tcOut1.IndexOf('ship it')) $tcOut1
Check 'chatchanges -Turns 1 shows the newest turn and says how many are left' (
    $tcOut2 -match "  $tcDot  1 turn with" -and $tcOut2 -like '*ship it*' -and $tcOut2 -notlike '*add the parser*' -and $tcOut2 -match '(?m)^  \+ 2 earlier turns changed files') $tcOut2
Check 'chatchanges -Since says so when nothing changed in that time, and takes every turn since a long one' (
    $tcOut3 -like '*0 turns with file changes*' -and $tcOut3 -like '*no file changes recorded in that time*' -and $tcOut4 -like '*3 turns with file changes*') "$tcOut3 / $tcOut4"
Check 'chatchanges refuses a -Since it cannot read, in one line' ($tcOut5 -match "^\s*-Since 'soon': use 1d, 12h, 90m or a time like 09:00\s*$") $tcOut5
Check 'chatchanges: a Codex chat says it is not read yet' ($tcOut6 -like '*Codex chats not yet*') $tcOut6
}
Check 'chatchanges is on the cheat sheet, has help, completes a title, and the lazy shell has a stand-in for it' (
    (-not $suiteCli -or (chat *>&1 | Out-String -Width 300).Contains('chatchanges ["title"]')) -and (Get-Help chatchanges).Synopsis -like 'The files each turn*' -and
    ($tcTabOut -join ',') -like "*Changes ledger*" -and 'chatchanges' -in $script:ChatShellCommands) ($tcTabOut -join ',')
if ($suiteCli) {
$tcOut7 = ''
try {
    Set-Location -LiteralPath $tcProj
    $tcOut7 = (chatchanges 'Changes ledger' -Since 12h -Turns 2 6>&1 | Out-String -Width 200)
}
finally { Set-Location -LiteralPath $tcWas }
Check 'chatchanges -Since with -Turns keeps the count, and says how many earlier turns are left' (
    $tcOut7 -match "  $tcDot  2 turns with" -and $tcOut7 -notlike '*add the parser*' -and $tcOut7 -match '(?m)^  \+ 1 earlier turn changed files') $tcOut7

}
Remove-Item -LiteralPath $tcPath -Force -EA SilentlyContinue
Remove-Item -LiteralPath (Join-Path (Split-Path $tcPath -Parent) $tcId) -Recurse -Force -EA SilentlyContinue
