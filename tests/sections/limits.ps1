# tests/sections/limits.ps1: dot-sourced by tests/run-tests.ps1 in its turn,
# never on its own - it uses what the runner and the sections before it set.

Section 'limits'
$b = Get-ChatqClaudeBlock $claudeHome
Check 'future reset found, past one ignored' ($b -and [Math]::Abs(($b.Until - [DateTimeOffset]::FromUnixTimeSeconds($future).LocalDateTime).TotalSeconds) -lt 2) $b
Check 'the record''s own time comes with it' ($b -and $b.At -and $b.At -lt (Get-Date)) $b.At
$x = Get-ChatqCodexBlock $codexHome
Check 'codex full window found' ($x -and $x.Type -eq 'five_hour') $x
$cut = @(Get-ChatqCutOffChats @())
Check 'cut-off chats listed' (@($cut | Where-Object { $_.Id -eq $idFw }).Count -eq 1) ($cut | ForEach-Object Title)
# the chat the limit just stopped is the one most likely to be missing from the
# index, and a uuid is not what "chatq '<title>' -Continue" below asks for
Save-ChatIndex @(Get-ChatIndex | Where-Object { $_.Path -ne $pFw })
$row = @(Get-ChatqCutOffChats @() | Where-Object { $_.Id -eq $idFw })[0]
Check 'one missing from the index still shows its title' ($row -and $row.Title -eq 'Parser rewrite and plugin unification') "$($row.Title)"
$null = Sync-ChatIndex
# the title is read from the transcript: the index, loaded for it, would stay
# parsed for the overlay's life
$script:ChatIndexCache = $null; $script:ChatIndexStamp = $null
$row = @(Get-ChatqCutOffChats @() | Where-Object { $_.Id -eq $idFw })[0]
Check 'and with the chat in the index, the cut-off scan leaves the index unread' ($row.Title -eq 'Parser rewrite and plugin unification' -and $null -eq $script:ChatIndexStamp) "$($row.Title) / $($script:ChatIndexStamp)"

# agy's usage as overlay.json header.usage[] holds it, from `agy usage`
$agNow = Get-Date
$agMs = { param($d) [DateTimeOffset]::new($d).ToUnixTimeMilliseconds() }
$agReset = $agNow.AddDays(3)
$agEntry = { param($pct, $reset = $agReset, $label = 'week', $ago = 2, $stale = $false)
    [pscustomobject]@{ provider = 'Antigravity'; source = 'live'; stale = $stale; at = (& $agMs $agNow.AddMinutes(-$ago))
        windows = @([pscustomobject]@{ label = $label; percent = $pct; resetsAt = $(if ($reset) { & $agMs $reset }); limited = ($pct -ge 100) }) } }
# the reserve covers agy's weekly bucket with no code of its own: the week window, the provider matched case-blind
$agRsv = @{ week = 15 }
$agHold = Get-ChatqReserveHold -Usage @(& $agEntry 85) -Reserve $agRsv -Provider 'antigravity' -JobHome '' -Now $agNow
$agBelow = Get-ChatqReserveHold -Usage @(& $agEntry 84) -Reserve $agRsv -Provider 'antigravity' -JobHome '' -Now $agNow
$agFive = Get-ChatqReserveHold -Usage @(& $agEntry 85) -Reserve @{ '5h' = 20 } -Provider 'antigravity' -JobHome '' -Now $agNow
$agClaude = Get-ChatqReserveHold -Usage @(& $agEntry 85) -Reserve $agRsv -Provider 'claude' -JobHome '' -Now $agNow
Check 'antigravity: usage.reserve.week holds an agy job at or past 100 minus it, until the reset and a minute; not under it, not for a 5h-only reserve, not a Claude job' (
    $agHold -and [Math]::Abs(($agHold.Until - $agReset.AddSeconds(60)).TotalSeconds) -lt 1 -and $agHold.Why -eq 'keeps 15% of week' -and -not $agBelow -and -not $agFive -and -not $agClaude) "$($agHold | ConvertTo-Json -Compress) / $agBelow / $agFive / $agClaude"
