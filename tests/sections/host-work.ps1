# tests/sections/host-work.ps1: dot-sourced by tests/run-tests.ps1 in its turn,
# never on its own - it uses what the runner and the sections before it set.

Section 'the chats one window runs'
# The readers of a transcripts fields every part of the tool shares, and the
# overlays settings for a crash, for memory and for its panel.
# the newest record's own time, however the tail begins; a timestamp in a
# record's text is escaped, and never taken for one; none there, the file's
$hwLw = Join-Path $sb 'last-written.jsonl'
$hwOld = (Get-Date).AddHours(-3)
[System.IO.File]::WriteAllText($hwLw, ('x' * 70000) + '","timestamp":"' + $hwOld.ToUniversalTime().ToString('o') + '"}' + "`n" + '{"type":"cost-state"}' + "`n", $utf8)
$lw1 = Get-ChatLastWritten $hwLw
$hwNone2 = Join-Path $sb 'last-written-none.jsonl'
[System.IO.File]::WriteAllText($hwNone2, '{"type":"cost-state"}' + "`n", $utf8)
$lw2 = Get-ChatLastWritten $hwNone2
Check 'when a transcript was last written: its newest record''s timestamp from a tail that begins mid-line; none there, the file''s own time; never later than the file' (
    [Math]::Abs(($lw1 - $hwOld).TotalSeconds) -lt 1 -and $lw2 -eq (Get-Item -LiteralPath $hwNone2).LastWriteTime -and
    (Get-ChatLastWritten $hwLw $hwOld.AddHours(-1)) -eq $hwOld.AddHours(-1) -and $null -eq (Get-ChatLastWritten (Join-Path $sb 'no-such.jsonl'))) "$lw1 / $lw2"
# the one reader of each transcript field every copy now calls, Claude's
# records and Codex's alike: a Codex rollout spaces its colons, Claude's not
$csClaude = '{"type":"user","cwd":"C:\\p\\one","permissionMode":"plan","message":{"role":"user","content":"say \"timestamp\":\"2099-01-01T00:00:00Z\" and \"cwd\":\"C:\\\\fake\""},"timestamp":"2026-01-02T03:04:05.000Z"}' + "`n" +
    '{"type":"user","cwd":"c:\\p\\one","permissionMode":"acceptEdits","timestamp":"2026-01-02T03:05:00.000Z"}' + "`n" + '{"type":"cost-state"}' + "`n" + '{"type":"mode","mode":"normal"}'
$csCodex = '{"timestamp":"2026-02-01T00:00:00.000Z","type":"session_meta","payload":{"cwd": "D:\\work\\x"}}' + "`n" + '{"timestamp":"2026-02-01T00:10:00.000Z","type":"turn_context","payload":{"cwd": "D:\\work\\y"}}'
$csAt = Get-ChatLastStamp $csClaude
$csCwds = @(Get-ChatCwds $csClaude)
Check 'the shared readers: the last timestamp, as local time, never later than a cap; every cwd in order, unescaped; the last mode - none read from a message''s text' (
    $csAt -eq [datetime]::Parse('2026-01-02T03:05:00Z').ToLocalTime() -and (Get-ChatLastStamp $csClaude ([datetime]'2000-01-01')) -eq [datetime]'2000-01-01' -and
    $null -eq (Get-ChatLastStamp '{"type":"mode"}') -and ($csCwds -join '|') -eq 'C:\p\one|c:\p\one' -and (Get-ChatLastMode $csClaude) -eq 'acceptEdits' -and
    $null -eq (Get-ChatLastMode '{"type":"mode"}') -and @(Get-ChatCwds '{"type":"mode"}').Count -eq 0) "$csAt / $($csCwds -join '|') / $(Get-ChatLastMode $csClaude)"
Check 'and a Codex rollout''s, its colons spaced' (
    (Get-ChatLastStamp $csCodex) -eq [datetime]::Parse('2026-02-01T00:10:00Z').ToLocalTime() -and (@(Get-ChatCwds $csCodex) -join '|') -eq 'D:\work\x|D:\work\y') (@(Get-ChatCwds $csCodex) -join '|')


# config autoContinueCrash, on unless turned off, and the memory warning's percent
$ecC0 = Get-ChatOverlayConfig ([pscustomobject]@{ x = 1 })
$ecCrash = { param($v) Get-ChatqAutoContinueCrash ([pscustomobject]@{ autoContinueCrash = $v }) }
Check 'config: the crash continue on and the memory warning at 95% unless chosen, the warning held to 0..99; the crash continue off for false, "off" or "false", and with no key where autoContinue is off' (
    $ecC0.autoContinueCrash -eq $true -and $ecC0.memoryWarn -eq 95 -and
    (Get-ChatOverlayConfig ([pscustomobject]@{ overlay = [pscustomobject]@{ memoryWarn = 150 } })).memoryWarn -eq 99 -and
    (Get-ChatOverlayConfig ([pscustomobject]@{ overlay = [pscustomobject]@{ memoryWarn = -5 } })).memoryWarn -eq 0 -and
    (& $ecCrash $true) -and (& $ecCrash 'on') -and (& $ecCrash ' TRUE ') -and (& $ecCrash 'yes') -and -not (& $ecCrash $false) -and
    -not (& $ecCrash 'off') -and -not (& $ecCrash 'false') -and (Get-ChatqAutoContinueCrash ([pscustomobject]@{ x = 1 })) -and
    -not (Get-ChatqAutoContinueCrash ([pscustomobject]@{ autoContinue = 'off' })) -and
    (Get-ChatqAutoContinueCrash ([pscustomobject]@{ autoContinue = 'off'; autoContinueCrash = $true }))) "$($ecC0.autoContinueCrash) $($ecC0.memoryWarn)"
$ecCo = { param($k, $v) (Get-ChatOverlayConfig ([pscustomobject]@{ overlay = [pscustomobject]@{ $k = $v } })).$k }
Check 'config: the leak warning at 2 GB and the memory restart at 300 MB unless chosen, held to 0..64 and 0..4096; a part of a GB kept' (
    $ecC0.leakGB -eq 2 -and $ecC0.restartMB -eq 300 -and (& $ecCo 'leakGB' 100) -eq 64 -and (& $ecCo 'leakGB' -1) -eq 0 -and (& $ecCo 'leakGB' 0.5) -eq 0.5 -and
    (& $ecCo 'restartMB' 99999) -eq 4096 -and (& $ecCo 'restartMB' -5) -eq 0 -and (& $ecCo 'restartMB' 0) -eq 0) "$($ecC0.leakGB) $($ecC0.restartMB)"
$ecPn = { param($v) Get-ChatOverlayConfig ([pscustomobject]@{ overlay = [pscustomobject]@{ panel = $v } }) }
$ecPs = & $ecPn 'PS'
$ecPj = & $ecPn 'rust'
$ecPv = & $ecPn 'native'
Check 'config: the native panel unless chosen, never chosen; ps chosen stays ps, any case; a panel it does not know native, not chosen' (
    $ecC0.panel -eq 'native' -and $ecC0.panelChosen -eq $false -and $ecPs.panel -eq 'ps' -and $ecPs.panelChosen -eq $true -and
    $ecPj.panel -eq 'native' -and $ecPj.panelChosen -eq $false -and $ecPv.panel -eq 'native' -and $ecPv.panelChosen -eq $true) "$($ecC0.panel) $($ecC0.panelChosen) / $($ecPs.panel) $($ecPs.panelChosen) / $($ecPj.panel) $($ecPj.panelChosen) / $($ecPv.panelChosen)"
