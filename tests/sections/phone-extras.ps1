# tests/sections/phone-extras.ps1: dot-sourced by tests/run-tests.ps1 in its turn,
# never on its own - it uses what the runner and the sections before it set.
#
# What PowerShell keeps of the phone's smaller features (src/phone-extras.ps1,
# src/alerts.ps1): the usage heads-ups' config, a task alert's look, quiet
# hours and their summary, and the line Join reads aloud. The page's text=
# prefill is tests/reply-page-check.js's. Join pushes land in a seam of this
# section's, the clock quiet hours read is moved by $script:ChatqClockSeam,
# and nothing reaches a network. Everything changed is put back at the end.

Section 'phone extras'
$xCfgWas = Read-TestFile $script:ChatqConfigPath
$xWas = @{ Join = $script:ChatqJoinSeam; Idle = $script:ChatqIdleSeam; Foreground = $script:ChatqForeground }
$script:ChatqIdleSeam = 99999
$script:ChatqForeground = $false
$script:XJoins = [System.Collections.Generic.List[string]]::new()
$script:XJoinErr = $null
$script:ChatqJoinSeam = { param($u) $script:XJoins.Add($u); $script:XJoinErr }
$xLast = { if ($script:XJoins.Count) { Get-JoinPush $script:XJoins[$script:XJoins.Count - 1] } else { [pscustomobject]@{ Url = ''; Q = @{}; F = @{} } } }
$xClean = {
    foreach ($p in $script:ChatqHeldPath, $script:ChatqReplyPath) { Remove-Item -LiteralPath $p -Force -EA SilentlyContinue }
    Remove-Item -Path (Join-Path $script:ChatqData 'held-*.sending') -Force -EA SilentlyContinue
}
& $xClean
$script:ChatqSummaryTriedAt = $null; $script:ChatqClockSeam = $null
# config.json read, changed by the block and saved
$xEdit = { param([scriptblock]$XChange) $c = Get-ChatqConfig; & $XChange $c; Save-ChatqJson $script:ChatqConfigPath $c -Private }
$xPlain = { param([string]$V) [pscustomobject]@{ value = $V; protected = $false } }
# Join set up, and a phone paired as config.json holds one: a key and replies
# on, so alerts carry links
$xD = New-ChatqRandomBytes 32
& $xEdit { param($c)
    Set-ChatqProp $c 'join' ([pscustomobject]@{ apiKey = (& $xPlain '0123456789abcdef0123456789abcdef'); device = 'group.phone' })
    $c.PSObject.Properties.Remove('phoneEvents')
    Set-ChatqProp $c 'reply' ([pscustomobject]@{ on = $true; topic = (& $xPlain 'chatq-extrastopicextrastopic'); key = (& $xPlain (ConvertTo-ChatqB64Url $xD)) })
}
Check 'extras: a phone paired for these checks, and usage is a phone event' ((Get-ChatqReplyConfig).Links -and $script:ChatqPhoneEvents -contains 'usage' -and
    (Test-ChatqPhoneEvent (Get-ChatqConfig) 'summary')) ($script:ChatqPhoneEvents -join ',')

# --- usage heads-ups: the config ------------------------------------------------
$xT = @(
    ((ConvertTo-ChatqUsageThresholds '75,90') -join ','), ((ConvertTo-ChatqUsageThresholds @(90, '75')) -join ','), ((ConvertTo-ChatqUsageThresholds ' 90 ') -join ',')
)
$xTBad = @('0', '100', 'x', '1,2,3,4', '', '9.5', '-5' | Where-Object { $null -ne (ConvertTo-ChatqUsageThresholds $_) })
Check 'usage thresholds: one to three whole percents from 1 to 99, ascending; anything else none' (($xT -join ' ') -eq '75,90 75,90 90' -and -not $xTBad.Count) "$($xT -join ' ') / bad let by: $($xTBad -join ',')"
$xuc = Get-ChatqUsageAlertConfig ([pscustomobject]@{})
$xucBad = Get-ChatqUsageAlertConfig ([pscustomobject]@{ usage = [pscustomobject]@{ alerts = 'yes'; at = @(0, 150); reset = $false; soonMinutes = 'x' } })
Check 'usage config: no block is every default; bad values fall back to theirs' ($xuc.Alerts -and ($xuc.At -join ',') -eq '90' -and $xuc.Reset -and $xuc.SoonMinutes -eq 10 -and
    $xucBad.Alerts -and ($xucBad.At -join ',') -eq '90' -and -not $xucBad.Reset -and $xucBad.SoonMinutes -eq 10) "$($xucBad | ConvertTo-Json -Compress)"
$xocNone = Get-ChatOverlayConfig ([pscustomobject]@{})
$xocTwo = Get-ChatOverlayConfig ([pscustomobject]@{ usage = [pscustomobject]@{ at = '90, 60' } })
$xocBad = Get-ChatOverlayConfig ([pscustomobject]@{ usage = [pscustomobject]@{ at = @(0, 150) } })
$xocJson = ($xocTwo, $xocNone | ForEach-Object { ($_ | ConvertTo-Json -Compress) -replace '^.*("usageAt":[^}]*)\}$', '$1' }) -join ' '
Check 'the overlay config carries usage.at as a list (usageAt, last): the character''s u75/u90 lines follow it, 90 by default or when bad' ((@($xocNone.usageAt) -join ',') -eq '90' -and
    (@($xocTwo.usageAt) -join ',') -eq '60,90' -and (@($xocBad.usageAt) -join ',') -eq '90' -and @($xocTwo.PSObject.Properties.Name)[-1] -eq 'usageAt' -and
    $xocJson -eq '"usageAt":[60,90] "usageAt":[90]') $xocJson
# --- a task alert's look ------------------------------------------------------------
$xtd = [string][char]0xB7
$xtDone = "Try $xtd finished, 2m 14s $xtd Mk5"
$xtFail = "Package $xtd failed, exit 1, 41s $xtd Mk5"
# the look: the title is the task's name behind its own mark, the body the rest - no event word, no check
$xtLkD = Get-ChatqAlertLook 'done' $xtDone ([pscustomobject]@{ title = 'Try'; task = $true })
$xtLkF = Get-ChatqAlertLook 'failed' $xtFail ([pscustomobject]@{ title = 'Package'; task = $true })
$xtLkC = Get-ChatqAlertLook 'done' "Try $xtd finished, 2m 14s" ([pscustomobject]@{ title = 'Try' })
Check 'a task alert''s look: the finish flag and the name, the words without an event word; a failed one the cross; a chat''s done keeps the check' ($xtLkD.Title -eq "$([char]::ConvertFromUtf32(0x1F3C1)) Try" -and $xtLkD.Body -eq "finished, 2m 14s $xtd Mk5" -and
    $xtLkF.Title -eq "$([char]0x274C) Package" -and $xtLkF.Body -eq "failed, exit 1, 41s $xtd Mk5" -and
    $xtLkC.Title -eq "$([char]0x2705) Try" -and $xtLkC.Body -eq "done $xtd finished, 2m 14s") "$($xtLkD | ConvertTo-Json -Compress) $($xtLkF | ConvertTo-Json -Compress) $($xtLkC | ConvertTo-Json -Compress)"
# --- quiet hours ----------------------------------------------------------------------
$xDay = (Get-Date).Date
$xQh = { param($f, $t) Get-ChatqQuietHours ([pscustomobject]@{ quietHours = [pscustomobject]@{ from = $f; to = $t } }) }
$qo = & $xQh '23:00' '07:00'
$xIn = @(foreach ($h in '22:59', '23:00', '03:00', '06:59', '07:00') { (Test-ChatqQuietNow $qo $xDay.Add([TimeSpan]::Parse($h))).In })
$u2300 = (Test-ChatqQuietNow $qo $xDay.AddHours(23)).Until
$u0300 = (Test-ChatqQuietNow $qo $xDay.AddHours(3)).Until
$qd = & $xQh '09:00' '12:00'
$xInD = @(foreach ($h in '08:59', '09:00', '11:59', '12:00') { (Test-ChatqQuietNow $qd $xDay.Add([TimeSpan]::Parse($h))).In })
Check 'quiet now: 23:00-07:00 in at 23:00, 03:00, 06:59, out at 22:59 and 07:00, until the right 07:00 either side of midnight; 09:00-12:00 the same by day' (
    ($xIn -join ',') -eq 'False,True,True,True,False' -and $u2300 -eq $xDay.AddDays(1).AddHours(7) -and $u0300 -eq $xDay.AddHours(7) -and
    ($xInD -join ',') -eq 'False,True,True,False' -and $qo.Text -eq '23:00-07:00' -and ($qo.Urgent -join ',') -eq 'failed') "$($xIn -join ',') / $u2300 / $u0300 / $($xInD -join ',')"
$xOff = @((& $xQh '07:00' '07:00'), (& $xQh '7' '9'), (& $xQh '25:00' '01:00'), (Get-ChatqQuietHours ([pscustomobject]@{})), (Get-ChatqQuietHours ([pscustomobject]@{ quietHours = [pscustomobject]@{ from = '00:00' } })))
$xNoUrgent = Get-ChatqQuietHours ([pscustomobject]@{ quietHours = [pscustomobject]@{ from = '00:00'; to = '07:00'; urgent = @() } })
Check 'quiet hours read as off for 07:00-07:00, 7-9, 25:00, none, or half a window - never a crash; urgent [] is none' (-not @($xOff | Where-Object { $_ }).Count -and
    $xNoUrgent -and @($xNoUrgent.Urgent).Count -eq 0) "$(@($xOff | Where-Object { $_ }).Count)"
$xQuiet = { param($c) Set-ChatqProp $c 'quietHours' ([pscustomobject]@{ from = '00:00'; to = '07:00' }) }
& $xEdit $xQuiet
$xHook = Join-Path $sb 'quiet-hook.txt'
& $xEdit { param($c) Set-ChatqProp $c 'command' "Set-Content -LiteralPath '$xHook' -Value `$env:CHATQ_QUIET" }
$script:ChatqClockSeam = $xDay.AddHours(12)
$null = Send-ChatqAlert 'test' 'noon' 0 -Loud
$qOut = if (Test-Path -LiteralPath $xHook) { (Get-Content -LiteralPath $xHook -Raw).Trim() } else { '' }
& $xEdit { param($c) $c.PSObject.Properties.Remove('command') }
$script:ChatqClockSeam = $xDay.AddHours(3)
$xJobP = [pscustomobject]@{ id = 'xp'; seq = 14; sessionId = $null; provider = 'claude'; title = 'Parser rewrite'; state = 'done' }
$n0 = $script:XJoins.Count
$a0 = @((Get-ChatqReplyState).alerts.Keys).Count
$hDone = Send-ChatqAlert 'done' "Parser rewrite $([char]0xB7) 3m $([char]0xB7) finished" 1 -Job $xJobP
$hRep = @($script:ChatqAlertReport) -join ' | '
$hErr = $script:ChatqLastAlertError
$hLines = @(Get-ChatqHeldItems $script:ChatqHeldPath)
Check 'quiet hours, 03:00: a done is held - no push, one line in held.jsonl, $false, and why - and no reply alert registered' (-not $hDone -and $script:XJoins.Count -eq $n0 -and
    $hLines.Count -eq 1 -and $hLines[0].event -eq 'done' -and $hLines[0].seq -eq 14 -and $hLines[0].title -eq 'Parser rewrite' -and
    $hRep -like '*phone: held - quiet hours until 07:00*' -and $hErr -eq 'quiet hours - held until 07:00' -and @((Get-ChatqReplyState).alerts.Keys).Count -eq $a0) "$hDone $hRep / $hErr / $($hLines.Count)"
$hFail = Send-ChatqAlert 'failed' 'Parser rewrite - boom' 2 -Job $xJobP
$hTest = Send-ChatqAlert 'test' 'a test' 1 -Loud
$script:ChatqIdleSeam = 10
$t0 = $script:Toasts.Count
$hHere = Send-ChatqAlert 'done' 'at the desk' 1
$tHere = $script:Toasts.Count - $t0
$script:ChatqIdleSeam = 99999
& $xEdit { param($c) Set-ChatqProp $c 'phoneEvents' @('done', 'failed') }
$hNot = Send-ChatqAlert 'started' 'not a phone event' 0
& $xEdit { param($c) $c.PSObject.Properties.Remove('phoneEvents') }
Check 'quiet hours: failed (urgent) and a -Loud test go; at the PC the toast alone; an event the phone never gets - none held for any' ($hFail -and $hTest -and
    -not $hHere -and $tHere -eq 1 -and -not $hNot -and @(Get-ChatqHeldItems $script:ChatqHeldPath).Count -eq 1 -and
    $script:XJoins.Count -eq $n0 + 2) "$hFail $hTest $hHere $hNot held $(@(Get-ChatqHeldItems $script:ChatqHeldPath).Count) joins $($script:XJoins.Count - $n0)"
& $xEdit { param($c) Set-ChatqProp $c 'command' "Set-Content -LiteralPath '$xHook' -Value `$env:CHATQ_QUIET" }
$null = Send-ChatqAlert 'waiting' 'busy' 0
$qIn = if (Test-Path -LiteralPath $xHook) { (Get-Content -LiteralPath $xHook -Raw).Trim() } else { '' }
& $xEdit { param($c) $c.PSObject.Properties.Remove('command') }
Check 'your command runs in quiet hours all the same, told CHATQ_QUIET=1 - and 0 outside them' ($qIn -eq '1' -and $qOut -eq '0') "$qIn / $qOut"

# the summary: at 07:01 the next alert sends it first
$script:ChatqClockSeam = $xDay.AddHours(7).AddMinutes(1)
$held0 = @(Get-ChatqHeldItems $script:ChatqHeldPath).Count
$n0 = $script:XJoins.Count
$sAfter = Send-ChatqAlert 'done' 'after the night' 1
$sj = @($script:XJoins | Select-Object -Skip $n0 | ForEach-Object { Get-JoinPush $_ })
Check 'after quiet hours the next alert sends the summary first - held 00:00-07:00: 1 done, 1 waiting, one line each - then itself; the file is gone' ($held0 -eq 2 -and $sAfter -and
    $sj.Count -eq 2 -and $sj[0].Q['title'] -eq "$([char]::ConvertFromUtf32(0x1F319)) Mk.5 $([char]0xB7) summary" -and $sj[0].Q['text'] -like 'held 00:00-07:00: 1 done, 1 waiting*' -and
    $sj[0].Q['text'] -like "*03:00 done $([char]0xB7) #14 Parser rewrite*" -and $sj[0].Q['priority'] -eq '1' -and $sj[0].F['x'] -eq '1' -and
    $sj[1].Q['title'] -eq "$([char]::ConvertFromUtf32(0x2705)) Mk.5 $([char]0xB7) done" -and -not (Test-Path -LiteralPath $script:ChatqHeldPath) -and
    -not @(Get-ChildItem -LiteralPath $script:ChatqData -Filter 'held-*.sending' -File).Count) "$held0 $($sj.Count) $(@($sj | ForEach-Object { $_.Q['title'] + ': ' + $_.Q['text'] }) -join ' || ')"
# 210 held: 200 kept, a summary of 700 characters at most, the rest counted
$script:ChatqClockSeam = $xDay.AddHours(3)
for ($i = 0; $i -lt 210; $i++) { $null = Add-ChatqHeldAlert 'done' "chat number $i finished a long piece of work and said a good deal about it" 1 $null $xDay.AddHours(7) }
$manyItems = @(Get-ChatqHeldItems $script:ChatqHeldPath)
$script:ChatqClockSeam = $xDay.AddHours(8)
$mt = Get-ChatqHeldSummaryText $manyItems (Get-ChatqQuietHours (Get-ChatqConfig)) $xDay.AddHours(8)
$mOld = Get-ChatqHeldSummaryText @([pscustomobject]@{ at = $xDay.AddDays(-2).ToUniversalTime().ToString('o'); event = 'done'; text = 'old'; seq = $null }) $null $xDay.AddHours(8)
$n0 = $script:XJoins.Count
$sOk = Send-ChatqHeldSummary
$mj = & $xLast
Check 'held: 200 kept of 210; the summary 700 characters at most, whole lines, and "and N more" - sent as one push' ($manyItems.Count -eq 200 -and $sOk -and $script:XJoins.Count -eq $n0 + 1 -and
    $mt.Length -le 700 -and $mt -like 'held 00:00-07:00: 200 done*' -and $mt -match "$([char]0x2026) and \d+ more \(data/logs/alerts\.log\)$" -and
    $mj.Q['title'] -eq "$([char]::ConvertFromUtf32(0x1F319)) Mk.5 $([char]0xB7) summary" -and $mj.Q['text'] -like 'held 00:00-07:00: 200 done*' -and -not (Test-Path -LiteralPath $script:ChatqHeldPath)) "$($manyItems.Count) $($mt.Length) $($mt.Substring([Math]::Max(0, $mt.Length - 60)))"
Check 'a held alert over a day old is marked (yesterday); with quiet hours off since, the head says in quiet hours' ($mOld -like "held in quiet hours: 1 done`n* (yesterday) done $([char]0xB7) old") $mOld
# a damaged held.jsonl: a line that is not JSON is skipped, one whose 'at' does not read stays (--:--, first)
$hBadPath = Join-Path $sb 'held-damaged.jsonl'
[System.IO.File]::WriteAllText($hBadPath, ('{"at":"2026-01-02T03:00:00.0000000Z","event":"done","text":"good"}', 'not json', '{"at":"never","event":"failed","text":"odd time"}', '{"event":"waiting","text":"no time"}', '') -join "`n", $utf8)
$hBad = try { @(Get-ChatqHeldItems $hBadPath) } catch { $null }
$hBadText = if ($hBad) { Get-ChatqHeldSummaryText $hBad $null (Get-Date) } else { '' }
Check 'held: a line that is not JSON is skipped, an at that does not read (or none) does not stop the list - kept, first, as --:--' ($hBad -and $hBad.Count -eq 3 -and
    $hBad[0].text -eq 'odd time' -and $hBad[1].text -eq 'no time' -and $hBad[2].text -eq 'good' -and $hBadText -like "*`n--:-- failed*`n--:-- waiting*") "$(@($hBad).Count) / $hBadText"
# a push that fails: the lines back, and no second try within 5 minutes
$script:ChatqClockSeam = $xDay.AddHours(3)
$null = Add-ChatqHeldAlert 'done' 'one' 1 $null $null
$null = Add-ChatqHeldAlert 'done' 'two' 1 $null $null
$script:ChatqClockSeam = $xDay.AddHours(8)
$script:XJoinErr = 'join is down'
$n0 = $script:XJoins.Count
$fOk = Send-ChatqHeldSummary
$fBack = @(Get-ChatqHeldItems $script:ChatqHeldPath).Count
$fAgain = Send-ChatqHeldSummary
$fCalls = $script:XJoins.Count - $n0
$script:XJoinErr = $null
$fForce = Send-ChatqHeldSummary -Force
Check 'a summary that did not go: its lines back in held.jsonl, not tried again within 5 min, sent once asked again' (-not $fOk -and $fBack -eq 2 -and -not $fAgain -and $fCalls -eq 1 -and
    $fForce -and -not (Test-Path -LiteralPath $script:ChatqHeldPath)) "$fOk $fBack $fAgain $fCalls $fForce"
# a claim a dead sender left: taken back after 10 minutes
$xDead = Join-Path $script:ChatqData 'held-deadsend.sending'
$script:ChatqClockSeam = $xDay.AddHours(3)
$null = Add-ChatqHeldAlert 'done' 'left behind' 1 $null $null
Move-Item -LiteralPath $script:ChatqHeldPath -Destination $xDead
(Get-Item -LiteralPath $xDead).LastWriteTime = (Get-Date).AddMinutes(-11)
$script:ChatqClockSeam = $xDay.AddHours(8)
$n0 = $script:XJoins.Count
$dOk = Send-ChatqHeldSummary -Force
$dj = & $xLast
Check 'a .sending file 11 minutes old - a sender that died - is taken back and sent' ($dOk -and -not (Test-Path -LiteralPath $xDead) -and $dj.Q['text'] -like '*left behind*') "$dOk $($dj.Q['text'])"
# the rename is the claim: a second sender in the middle of the first finds nothing
$script:ChatqClockSeam = $xDay.AddHours(3)
$null = Add-ChatqHeldAlert 'done' 'claimed once' 1 $null $null
$script:ChatqClockSeam = $xDay.AddHours(8)
$script:XInner = $null
$script:ChatqJoinSeam = {
    param($u)
    $script:XJoins.Add($u)
    if ($null -eq $script:XInner) {
        $script:ChatqSendingSummary = $false
        $script:XInner = [pscustomobject]@{ Sent = (Send-ChatqHeldSummary -Force); Held = (Test-Path -LiteralPath $script:ChatqHeldPath) }
        $script:ChatqSendingSummary = $true
    }
    $null
}
$n0 = $script:XJoins.Count
$cOk = Send-ChatqHeldSummary -Force
$script:ChatqJoinSeam = { param($u) $script:XJoins.Add($u); $script:XJoinErr }
Check 'two senders: the second, while the first is sending, finds nothing to claim - one summary' ($cOk -and $script:XInner -and -not $script:XInner.Sent -and -not $script:XInner.Held -and
    $script:XJoins.Count -eq $n0 + 1) "$cOk $($script:XInner | ConvertTo-Json -Compress) $($script:XJoins.Count - $n0)"
# the hold cannot be written (its lock held): the alert is sent instead
$script:ChatqClockSeam = $xDay.AddHours(3)
$xLk = [System.IO.File]::Open($script:ChatqHeldLockPath, 'OpenOrCreate', 'ReadWrite', 'None')
$n0 = $script:XJoins.Count
try { $wOk = Send-ChatqAlert 'done' 'could not hold' 1; $wRep = @($script:ChatqAlertReport) -join ' | ' }
finally { $xLk.Dispose() }
Check 'a hold that cannot be written: the alert is sent, and the report says so' ($wOk -and $script:XJoins.Count -eq $n0 + 1 -and $wRep -like '*phone: could not hold (quiet hours) - sent*') $wRep
# --- voice -------------------------------------------------------------------------------
$script:ChatqClockSeam = $xDay.AddHours(12)
& $xEdit { param($c) $c.PSObject.Properties.Remove('quietHours'); Set-ChatqProp $c.join 'say' @('needs input') }
$vSay = { param($Ev, $Title, [string]$Text = 'x') $j = [pscustomobject]@{ id = 'v'; seq = 3; sessionId = $null; provider = 'claude'; title = $Title; state = 'x' }; $null = Send-ChatqAlert $Ev $Text 1 -Job $j; & $xLast }
$v1 = & $vSay 'needs input' 'Parser rewrite'
$v2 = & $vSay 'done' 'Parser rewrite'
Check 'voice: join.say needs input - its push says "Parser rewrite needs input" in en, after the text; a done says nothing' ($v1.Q['say'] -eq 'Parser rewrite needs input' -and
    $v1.Q['language'] -eq 'en' -and $v1.Url -match '&text=[^&]*&say=[^&]*&language=en&priority=' -and -not $v2.Q.ContainsKey('say')) $v1.Url
$vHan = U '\uD55C\uAE00 \uCC44\uD305'
$v3 = & $vSay 'needs input' $vHan
& $xEdit { param($c) Set-ChatqProp $c.join 'sayLanguage' 'en' }
$v4 = & $vSay 'needs input' $vHan
& $xEdit { param($c) Set-ChatqProp $c.join 'sayLanguage' 'de-DE' }
$v5 = & $vSay 'needs input' 'Build'
$vc = Get-ChatqConfig; Set-ChatqProp $vc.join 'sayLanguage' 'x y'; Save-ChatqJson $script:ChatqConfigPath $vc
$v6 = & $vSay 'needs input' $vHan
& $xEdit { param($c) $c.join.PSObject.Properties.Remove('sayLanguage') }
Check 'voice: a Hangul title in Korean, ko; sayLanguage en forces English; de-DE sent as it is with English words; a stored "x y" reads as auto' (
    $v3.Q['say'] -eq ($vHan + ' ' + (U '\uC785\uB825\uC744 \uAE30\uB2E4\uB9BD\uB2C8\uB2E4')) -and $v3.Q['language'] -eq 'ko' -and
    $v4.Q['say'] -eq "$vHan needs input" -and $v4.Q['language'] -eq 'en' -and $v5.Q['say'] -eq 'Build needs input' -and $v5.Q['language'] -eq 'de-DE' -and
    $v6.Q['language'] -eq 'ko') "$($v3.Q['say']) $($v3.Q['language']) / $($v4.Q['language']) / $($v5.Q['language']) / $($v6.Q['language'])"
$v7 = & $vSay 'needs input' ('abcdefghij' * 9)
$vk = Get-ChatqSayText 'usage' $null 'Claude 5h at 91% - resets 13:00' (Get-ChatqConfig)
$vr = Get-ChatqSayText 'usage' $null 'Codex limit reset - 2 queued' (Get-ChatqConfig)
$vt = Get-ChatqSayText 'test' $null 'x' (Get-ChatqConfig)
$vo = Get-ChatqSayText 'overloaded' ([pscustomobject]@{ provider = 'claude'; title = 'z' }) 'x' (Get-ChatqConfig)
$vn = Get-ChatqSayText 'needs input' $null 'x' (Get-ChatqConfig)
Check 'voice: a 90-character title spoken as its first 40; usage its percent or its reset; test, overloaded, and a chat with no title' ($v7.Q['say'] -eq (('abcdefghij' * 4) + ' needs input') -and
    $vk.Say -eq 'Claude usage at 91 percent' -and $vr.Say -eq 'Codex limit reset' -and $vt.Say -eq 'chatq test' -and $vo.Say -eq 'Claude is overloaded' -and
    $vn.Say -eq 'a chat needs input' -and $v7.Q['say'].Length -le 100) "$($v7.Q['say']) / $($vk.Say) / $($vr.Say) / $($vn.Say)"
# never: quiet hours (even an urgent one), -Quick, reply, pair, summary
& $xEdit $xQuiet
& $xEdit { param($c) Set-ChatqProp $c.join 'say' @('needs input', 'failed', 'test', 'done') }
$script:ChatqClockSeam = $xDay.AddHours(3)
$n1 = & $vSay 'failed' 'Night'
$script:ChatqClockSeam = $xDay.AddHours(12)
$null = Send-ChatqAlert 'needs input' 'quick' 1 -Quick -Job ([pscustomobject]@{ title = 'Quick' }); $n2 = & $xLast
$null = Send-ChatqAlert 'reply' 'answer' 1 -Loud; $n3 = & $xLast
$n4 = Get-ChatqJoinSay (Get-ChatqConfig) 'summary' $null 'x'
$n5 = Get-ChatqJoinSay (Get-ChatqConfig) 'pair' $null 'x'
$n6 = & $vSay 'test' $null
Check 'never read aloud: an urgent alert in quiet hours, a -Quick push, a reply, the pairing push, the summary; a test is, when chosen' (-not $n1.Q.ContainsKey('say') -and
    $n1.Q['title'] -eq "$([char]0x274C) Mk.5 $([char]0xB7) failed" -and -not $n2.Q.ContainsKey('say') -and -not $n3.Q.ContainsKey('say') -and -not $n4 -and -not $n5 -and $n6.Q['say'] -eq 'chatq test') "$($n1.Url) / $($n6.Q['say'])"
& $xEdit { param($c) $c.PSObject.Properties.Remove('quietHours') }
# the URL budget: the text trimmed first, then say dropped, the icon after that
$icon = $script:ChatqJoinIcon
$b0 = (Get-ChatqJoinUrl 'k' 'group.phone' 't' 'short' 1 -Icon $icon).Length
$bKey = 'k' * (1900 - $b0 - 30 + 1)
$bu1 = Get-ChatqJoinUrl $bKey 'group.phone' 't' 'short' 1 -Icon $icon -Say ('x' * 60) -Language 'en'
$b1 = (Get-ChatqJoinUrl 'k' 'group.phone' 't' ('y' * 200) 1 -Icon $icon -Say 'spoken' -Language 'en').Length
$bKey2 = 'k' * (1900 - $b1 + 40)
$bu2 = Get-ChatqJoinUrl $bKey2 'group.phone' 't' ('y' * 200) 1 -Icon $icon -Say 'spoken' -Language 'en'
Check 'a Join URL over budget: the text is trimmed first; with the text at 20 still over, say goes whole before the icon' ($bu1.Length -le 1900 -and $bu1 -notlike '*&say=*' -and
    $bu1 -notlike '*language=*' -and $bu1 -like '*icon=*' -and $bu2.Length -le 1900 -and $bu2 -like '*&say=spoken&language=en*' -and $bu2 -notlike "*$('y' * 200)*") "$($bu1.Length) $($bu2.Length)"
# --- put it all back -------------------------------------------------------------------------
& $xClean
Restore-TestFile $script:ChatqConfigPath $xCfgWas
Remove-Item -LiteralPath $xHook -Force -EA SilentlyContinue
$script:ChatqJoinSeam = $xWas.Join
$script:ChatqIdleSeam = $xWas.Idle
$script:ChatqForeground = $xWas.Foreground
$script:ChatqClockSeam = $null
$script:ChatqSummaryTriedAt = $null; $script:ChatqSendingSummary = $false
