# tests/sections/auto-continue.ps1: dot-sourced by tests/run-tests.ps1 in its
# turn, never on its own - it uses what the runner and the sections before it
# set.
#
# Auto-continue's automatic mode, config autoContinue "on" (src/auto-continue.ps1):
# a chat the limit cut off gets "continue"
# queued by itself. Chats of its own in a project folder of its own, cut off
# minutes ago; the registry's entries made here and handed in; no real
# watcher. Everything changed - the config, auto-continue.json, the markers,
# the jobs and chats made here - is put back at the end. The scan that queues
# is native's (chatqd and cyberdeck, tested there); here, what
# src/auto-continue.ps1 still does. The default, the reset ask, is
# tests/sections/reset-ask.ps1's.

Section 'auto-continue'
$acCfgWas = Read-TestFile $script:ChatqConfigPath
$acStateWas = Read-TestFile $script:ChatqAutoPath
$acJobsBefore = @(Get-ChatqJobs | ForEach-Object { [string]$_.id })
$acWas = @{ Spawn = $script:ChatqSpawn; Join = $script:ChatqJoinSeam; Idle = $script:ChatqIdleSeam; Send = $script:ChatqLiveSendSeam; Hold = $script:ChatShowHoldSeconds }
$script:ChatqSpawn = { $true }
$script:ChatqIdleSeam = 99999
# the sandbox's work folder by its path: the overlay section reuses $work
# for a screen's work area
$projAC = Join-Path (Join-Path $sb 'work') 'projAC'
$null = New-Item -ItemType Directory -Path $projAC -Force
Remove-Item -LiteralPath $script:ChatqAutoPath -Force -EA SilentlyContinue
Remove-Item -LiteralPath $script:ChatqAutoDir -Recurse -Force -EA SilentlyContinue
$script:ChatqAutoSaid = @{}
$script:ChatqAutoCache = $null
$cfg0 = Get-ChatqConfig
if ($cfg0.PSObject.Properties['autoContinue']) { $cfg0.PSObject.Properties.Remove('autoContinue'); Save-ChatqJson $script:ChatqConfigPath $cfg0 }

function Add-AcLimit {
    # the synthetic limit record Claude Code ends a cut-off turn with; its uuid
    param([string]$Path, [string]$Id, [double]$MinutesAgo = 1, [double]$ResetInMin = 60, [string]$Proj = $projAC)
    $u = [guid]::NewGuid().ToString()
    $t = (Get-Date).ToUniversalTime().AddMinutes(-$MinutesAgo)
    $s = [ordered]@{ parentUuid = $null; isSidechain = $false; type = 'assistant'; uuid = $u; timestamp = $t.ToString('o')
        message = [ordered]@{ model = '<synthetic>'; role = 'assistant'; content = @([ordered]@{ type = 'text'; text = "You've hit your session limit" }) }
        quotaLimits = [ordered]@{ status = 'rejected'; resetsAt = [DateTimeOffset]::UtcNow.AddMinutes($ResetInMin).ToUnixTimeSeconds(); rateLimitType = 'five_hour' }
        error = 'rate_limit'; isApiErrorMessage = $true; cwd = $Proj; sessionId = $Id }
    [System.IO.File]::AppendAllText($Path, ($s | ConvertTo-Json -Compress -Depth 8) + "`n", $utf8)
    return $u
}
function New-AcChat {
    # a chat of its own the limit cut off -MinutesAgo, resetting -ResetInMin on
    param([string]$Id, [string]$Title, [double]$MinutesAgo = 1, [double]$ResetInMin = 60, [string]$Mode = 'acceptEdits')
    $p = New-FakeChat $projAC $Id $Title 0.5 @('do the thing') -Mode $Mode
    $u = Add-AcLimit $p $Id $MinutesAgo $ResetInMin
    return [pscustomobject]@{ Path = $p; Id = $Id; Uuid = $u; Title = $Title }
}
# data/auto-continue.json as a run some hours in would hold it: on for three
# hours, and -Chat's switch set (always, never) or dropped (default)
function Set-AcState([string]$Chat, [string]$Value, [switch]$Since) {
    $st = Read-ChatqJson $script:ChatqAutoPath
    if (-not $st) { $st = [pscustomobject]@{ v = 1 } }
    if ($Since) { Set-ChatqProp $st 'since' ((Get-Date).AddHours(-3).ToUniversalTime().ToString('o')) }
    if ($Chat) {
        if (-not $st.PSObject.Properties['chats'] -or -not $st.chats) { Set-ChatqProp $st 'chats' ([pscustomobject]@{}) }
        if ($Value -eq 'default') { $st.chats.PSObject.Properties.Remove($Chat) }
        else { Set-ChatqProp $st.chats $Chat ([pscustomobject]@{ auto = $Value; at = (Get-ChatqStamp); title = 'Auto switched chat' }) }
    }
    Save-ChatqJson $script:ChatqAutoPath $st
    $script:ChatqAutoCache = $null
}
$acPanel = { param($id) [pscustomobject]@{ SessionId = $id; Pid = 4343; Status = 'idle'; Kind = 'interactive'; Entrypoint = 'claude-vscode' } }
$acTerm = { param($id) [pscustomobject]@{ SessionId = $id; Pid = 4344; Status = 'idle'; Kind = 'interactive'; Entrypoint = 'cli' } }
$acPrint = { param($id) [pscustomobject]@{ SessionId = $id; Pid = 4345; Status = 'idle'; Kind = 'print'; Entrypoint = 'claude-vscode' } }

# --- the setting: three values now ------------------------------------------------------
Check 'autoContinue: "on" is the automatic mode; true still reads as ask - nothing written before turns it on; off and false are off' (
    (& $acOf 'on') -eq 'on' -and (& $acOf ' ON ') -eq 'on' -and (& $acOf $true) -eq 'ask' -and (& $acOf 'ask') -eq 'ask' -and (& $acOf $false) -eq 'off' -and (& $acOf 'off') -eq 'off') "$(& $acOf 'on') $(& $acOf $true)"
$null = chatq -AutoContinue on *>&1
$ac0 = Get-ChatqAutoConfig -Fresh
$sinceWas = $ac0.Since
Start-Sleep -Milliseconds 20
$null = chatq -AutoContinue on *>&1
$sinceSame = (Get-ChatqAutoConfig -Fresh).Since -eq $sinceWas
Check 'chatq -AutoContinue on: config.json''s top level says on, and since is written as it turns on - not again while it stays on' (
    (Get-ChatqConfig).autoContinue -eq 'on' -and $ac0.Mode -eq 'on' -and $ac0.On -and $ac0.Since -and ((Get-Date) - $ac0.Since).TotalMinutes -lt 2 -and $sinceSame) "$($ac0.Mode) $($ac0.Since)"

# --- the states, words exact: Get-ChatqAutoState is pure ---------------------------
$tn = [datetime]::new(2026, 9, 27, 12, 41, 0)
$d = [string][char]0xB7
$stCfg = { param([bool]$On = $true, $Chats = @{}, $Streak = @{}, $Since = $tn.AddDays(-1), [bool]$Exists = $true, [string]$Mode = '')
    $m = if ($Mode) { $Mode } elseif ($On) { 'on' } else { 'off' }
    [pscustomobject]@{ Mode = $m; On = $On; Since = $Since; Chats = $Chats; Streak = $Streak; Noticed = $true; Told = $true; Exists = $Exists } }
$stCut = { param([string]$Id = 's1', $At = $tn.AddMinutes(-1), $Reset = $tn.Date.AddHours(13), [string]$Why = 'limit', [string]$Uuid = 'u1')
    [pscustomobject]@{ Id = $Id; Title = 'Parser rewrite'; At = $At; ResetsAt = $Reset; Why = $Why; LimitUuid = $Uuid; Path = ''; Cwd = '' } }
$stJob = { param([string]$State = 'queued') [pscustomobject]@{ id = 'j12'; seq = 12; sessionId = 's1'; state = $State; auto = $true; cutUuid = 'u1'; title = 'Parser rewrite' } }
$S = { param($c, $j = @(), $l = @(), $cfg = (& $stCfg), $m = @{}, $e = @{}) Get-ChatqAutoState $c $j $l $cfg $m $tn $e }
$ready = & $S (& $stCut)
$armed = & $S (& $stCut) @(& $stJob) -e @{ j12 = '13:01' }
$armedNext = & $S (& $stCut) @(& $stJob) -e @{ j12 = 'next' }
$due = & $S (& $stCut -Reset $tn.AddMinutes(-11)) @(& $stJob) -e @{ j12 = '13:05 (open in VS Code)' }
$dueAfter = & $S (& $stCut -Reset $tn.AddMinutes(-11)) @(& $stJob) -e @{ j12 = 'after #3' }
$running = & $S (& $stCut) @(& $stJob 'running')
# behind a continue that waits for the same reset: after it, one at a time;
# behind a run in progress, the reset still ahead: at the reset
$armedTied = & $S (& $stCut) @((& $stJob), [pscustomobject]@{ id = 'j11'; seq = 11; sessionId = 's0'; state = 'queued' }) -e @{ j11 = '13:01'; j12 = 'after #11' }
$armedBusy = & $S (& $stCut) @((& $stJob), [pscustomobject]@{ id = 'j3'; seq = 3; sessionId = 's0'; state = 'running' }) -e @{ j3 = 'running'; j12 = 'after #3' }
$off = & $S (& $stCut) -cfg (& $stCfg $false)
$askSt = & $S (& $stCut) -cfg (& $stCfg $false -Mode 'ask')
$always = & $S (& $stCut) -cfg (& $stCfg $false @{ s1 = [pscustomobject]@{ auto = 'always' } })
$never = & $S (& $stCut) -cfg (& $stCfg $true @{ s1 = [pscustomobject]@{ auto = 'never' } })
$term = & $S (& $stCut) -l @(& $acTerm 's1')
$print = & $S (& $stCut) -l @(& $acPrint 's1')
$panel = & $S (& $stCut) -l @(& $acPanel 's1')
$stopped = & $S (& $stCut) -cfg (& $stCfg $true @{} @{ s1 = [pscustomobject]@{ n = 2; uuid = 'u1' } })
$stoppedOld = & $S (& $stCut) -cfg (& $stCfg $true @{} @{ s1 = [pscustomobject]@{ n = 2; uuid = 'u0' } })
$declined = & $S (& $stCut) -m @{ 's1_u1' = [pscustomobject]@{ jobId = 'gone'; seq = @(9) } }
$failedJ = & $S (& $stCut) @([pscustomobject]@{ id = 'jf'; seq = 9; sessionId = 's1'; state = 'failed'; result = [pscustomobject]@{ reason = 'gave up: 5 tries' } }) -m @{ 's1_u1' = [pscustomobject]@{ jobId = 'jf'; seq = @(9) } }
$failedE = & $S (& $stCut) -m @{ 's1_u1' = [pscustomobject]@{ error = 'the chat could not be read' } }
$farSince = & $S (& $stCut -At $tn.AddDays(-2).AddHours(1))
$far12 = & $S (& $stCut -At $tn.AddHours(-13) -Reset $tn.AddMinutes(20))
$far24 = & $S (& $stCut -Reset $tn.AddHours(30))
$farNoSince = & $S (& $stCut) -cfg (& $stCfg $true @{} @{} $null $false)
$late = & $S (& $stCut -At $tn.AddHours(-2) -Reset $tn.AddMinutes(-45))
$over = & $S (& $stCut -Why 'overloaded' -Reset $null) -cfg (& $stCfg $false)
$farDay = & $S (& $stCut -Reset $tn.AddHours(30))
$ws = { param($x) "$($x.State)|$($x.Words)|$($x.Long)" }
Check 'the states: ready, armed, due, running - words exact, short on the row and in full beside it' (
    (& $ws $ready) -eq "ready|resets 13:00|cut off - resets 13:00 $d auto-continue queues it" -and
    (& $ws $armed) -eq 'armed|#12 auto 13:01|#12 auto-continues 13:01' -and (& $ws $armedNext) -eq 'armed|#12 auto 13:01|#12 auto-continues 13:01' -and
    (& $ws $due) -eq 'due|#12 auto 13:05|#12 auto-continues 13:05 (open in VS Code)' -and (& $ws $dueAfter) -eq 'due|#12 auto after #3|#12 auto-continues after #3' -and
    (& $ws $running) -eq 'running|#12 running|#12 running' -and $armed.Seq -eq 12 -and $armed.JobId -eq 'j12' -and $armed.At -eq '13:01' -and
    (& $ws $armedTied) -eq 'armed|#12 auto after #11|#12 auto-continues after #11' -and $armedTied.Why -like '*sends "continue" after #11' -and
    (& $ws $armedBusy) -eq 'armed|#12 auto 13:01|#12 auto-continues 13:01') (
    @($ready, $armed, $armedNext, $due, $dueAfter, $running, $armedTied, $armedBusy) | ForEach-Object { & $ws $_ }) -join ' / '
Check 'the states: off - and ask, which says it asks - always with them, never, terminal (a terminal''s claude, any entry not a panel''s), a panel''s is no bar' (
    (& $ws $off) -eq 'off|cut off - resets 13:00|cut off - resets 13:00' -and $off.Why -like 'auto-continue is off*' -and $askSt.State -eq 'off' -and $askSt.Why -like 'auto-continue asks once the limit is over*' -and
    $always.State -eq 'ready' -and
    (& $ws $never) -eq "never|resets 13:00 $d never|cut off - resets 13:00 $d never auto" -and
    (& $ws $term) -eq "terminal|resets 13:00 $d terminal|cut off - resets 13:00 $d in a terminal" -and $print.State -eq 'terminal' -and $panel.State -eq 'ready') (
    @($off, $askSt, $always, $never, $term, $print, $panel) | ForEach-Object { & $ws $_ }) -join ' / '
Check 'the states: stopped on its own cut-off only, declined, failed (its job, or the marker''s error)' (
    (& $ws $stopped) -eq "stopped|resets 13:00 $d stopped|cut off - resets 13:00 $d auto stopped" -and $stoppedOld.State -eq 'ready' -and
    (& $ws $declined) -eq "declined|resets 13:00 $d skipped|cut off - resets 13:00 $d not continued" -and
    (& $ws $failedJ) -eq "failed|resets 13:00 $d failed|cut off - resets 13:00 $d auto-continue failed" -and $failedJ.Why -like '#9 ended failed: gave up*' -and
    $failedE.State -eq 'failed' -and $failedE.Why -like '*the chat could not be read') (
    @($stopped, $stoppedOld, $declined, $failedJ, $failedE) | ForEach-Object { & $ws $_ }) -join ' / '
$rsCuts = @((& $stCut 's1'), (& $stCut 's4' -Why 'overloaded'))
$rsIdle = @{ s1 = (& $S (& $stCut 's1') -cfg (& $stCfg $false -Mode 'ask')) }
# so a cut-off row reads as it did before auto-continue in every mode, and
# has the continue chip all the same; a 529 neither
$rsAll = @(Get-ChatOverlayRows -CutOff @($rsCuts[0], $rsCuts[1]) -Auto $rsIdle -Now $tn)
$rsRows = @(@($rsAll | Where-Object { $_.sessionId -eq 's1' })[0], @($rsAll | Where-Object { $_.sessionId -eq 's4' })[0])
$rsPlain = @(Get-ChatOverlayRows -CutOff @($rsCuts[0]) -Now $tn)[0]
Check 'ask or off: a cut-off row''s words as with no state at all; a 529''s row says it waits for Claude' (
    $rsRows[0].detail -eq $rsPlain.detail -and $rsRows[0].detail -eq 'cut off - resets 13:00' -and $rsRows[0].auto.state -eq 'off' -and
    $rsRows[1].detail -eq '529 - waits for Claude') "$($rsRows[0].detail) / $($rsRows[1].detail)"
# the reset ask's markers are this mode's too: leave is declined, a continue
# whose job failed is failed - its jobs named by number
$askLeave = & $S (& $stCut) -m @{ 's1_u1' = [pscustomobject]@{ at = 'x'; answer = 'leave'; source = 'overlay'; seq = @() } }
$askGo = & $S (& $stCut) @([pscustomobject]@{ id = 'jq'; seq = 14; sessionId = 's1'; state = 'failed' }) -m @{ 's1_u1' = [pscustomobject]@{ at = 'x'; answer = 'continue'; source = 'console'; seq = @(14) } }
$askGoDone = & $S (& $stCut) @([pscustomobject]@{ id = 'jq'; seq = 14; sessionId = 's1'; state = 'done' }) -m @{ 's1_u1' = [pscustomobject]@{ at = 'x'; answer = 'continue'; source = 'console'; seq = @(14) } }
Check 'a cut-off the reset ask answered: leave is declined, never queued here; a continue whose job failed is failed; one that ran, declined' (
    $askLeave.State -eq 'declined' -and $askLeave.Why -like 'left as it was when the reset was asked about*' -and $askGo.State -eq 'failed' -and $askGo.Why -like '#14 ended failed*' -and
    $askGoDone.State -eq 'declined') "$($askLeave.State) $($askGo.State) $($askGoDone.State)"
# spike A3: a chat woken before its reset hits the limit again, a new uuid,
# the same reset - a continue removed for the first holds for it
$sibMk = { param($r, $jid = 'gone') @{ 's1_u1' = [pscustomobject]@{ sessionId = 's1'; jobId = $jid; seq = @(9); resetsAt = ([datetime]$r).ToUniversalTime().ToString('o') } } }
$sibSame = & $S (& $stCut -Uuid 'u2') -m (& $sibMk $tn.Date.AddHours(13))
$sibOther = & $S (& $stCut -Uuid 'u2') -m (& $sibMk $tn.Date.AddHours(8))
$sibFailed = & $S (& $stCut -Uuid 'u2') @([pscustomobject]@{ id = 'jf'; seq = 9; sessionId = 's1'; state = 'failed' }) -m (& $sibMk $tn.Date.AddHours(13) 'jf')
$sibAsk = & $S (& $stCut -Uuid 'u2') -m @{ 's1_u1' = [pscustomobject]@{ answer = 'leave'; seq = @(); resetsAt = $tn.Date.AddHours(13).ToUniversalTime().ToString('o') } }
Check 'a new cut-off with the same reset as one whose continue was removed, or that the ask left: declined too; another reset, or a failed one, is not' (
    $sibSame.State -eq 'declined' -and $sibOther.State -eq 'ready' -and $sibFailed.State -eq 'ready' -and $sibAsk.State -eq 'declined') "$($sibSame.State) $($sibOther.State) $($sibFailed.State) $($sibAsk.State)"
Check 'the states: far (before since, over 12 h, reset over 24 h, no since yet), late, and a 529 with the switch off as it was' (
    (& $ws $farSince) -eq "far|resets 13:00 $d by hand|cut off - resets 13:00 $d by hand" -and $farSince.Why -like '*before auto-continue was on*' -and
    $far12.State -eq 'far' -and $far12.Why -like '*over 12 h ago*' -and $far24.State -eq 'far' -and $far24.Why -like '*weekly*' -and
    $farDay.Words -like "resets * $d by hand" -and $farDay.Words -match 'resets [A-Z][a-z]{2} \d\d:\d\d' -and $farNoSince.State -eq 'far' -and
    (& $ws $late) -eq "late|limit over $d by hand|cut off - limit over $d by hand" -and
    (& $ws $over) -eq 'overloaded|529 - waits for Claude|529 - waits for Claude') (
    @($farSince, $far12, $far24, $farDay, $farNoSince, $late, $over) | ForEach-Object { & $ws $_ }) -join ' / '
# a 529 with the switch on: the same checks, no reset - its continue is due
# at once and waits for Claude to be back; late 30 minutes after the 529
$ovCut = { param($At = $tn.AddMinutes(-1)) & $stCut -Why 'overloaded' -Reset $null -At $At }
$ovReady = & $S (& $ovCut)
$ovDue = & $S (& $ovCut) @(& $stJob) -e @{ j12 = 'next' }
$ovBack = & $S (& $ovCut) @(& $stJob) -e @{ j12 = 'when Claude is back' }
$ovAfter = & $S (& $ovCut) @(& $stJob) -e @{ j12 = 'after #3' }
$ovLate = & $S (& $ovCut $tn.AddMinutes(-31))
$ovFar = & $S (& $ovCut $tn.AddHours(-13))
$ovDecl = & $S (& $ovCut) -m @{ 's1_u1' = [pscustomobject]@{ jobId = 'gone'; seq = @(9); why = 'overloaded' } }
$ovAsk = & $S (& $ovCut) -cfg (& $stCfg $false -Mode 'ask')
$ovAlways = & $S (& $ovCut) -cfg (& $stCfg $false @{ s1 = [pscustomobject]@{ auto = 'always' } })
$ovTerm = & $S (& $ovCut) -l @(& $acTerm 's1')
Check 'a 529 with the switch on: ready, then due "when Claude is back" (never a reset time), after the jobs before it; late 30 min after the 529, far, declined for this 529; ask leaves it as it was' (
    (& $ws $ovReady) -eq "ready|529 - waits for Claude|cut off by a 529 $d auto-continue queues it" -and
    (& $ws $ovDue) -eq "due|#12 auto $d 529|#12 auto-continues when Claude is back" -and $ovDue.At -eq 'when Claude is back' -and $ovDue.Why -like 'a 529 cut it off at *, and auto-continue sends "continue" when Claude is back' -and
    (& $ws $ovBack) -eq (& $ws $ovDue) -and (& $ws $ovAfter) -eq 'due|#12 auto after #3|#12 auto-continues after #3' -and
    (& $ws $ovLate) -eq "late|529 $d by hand|cut off by a 529 $d by hand" -and $ovLate.Why -like '*minutes after the 529*' -and
    $ovFar.State -eq 'far' -and $ovFar.Why -like '*over 12 h ago*' -and
    (& $ws $ovDecl) -eq "declined|529 $d skipped|cut off by a 529 $d not continued" -and $ovDecl.Why -like '*not sent for this 529*' -and
    $ovAsk.State -eq 'overloaded' -and $ovAsk.Why -like '*asks after the limit only*' -and $ovAlways.State -eq 'ready' -and $ovTerm.State -eq 'terminal') (
    @($ovReady, $ovDue, $ovAfter, $ovLate, $ovFar, $ovDecl, $ovAsk, $ovAlways, $ovTerm) | ForEach-Object { & $ws $_ }) -join ' / '

# --- the scan -------------------------------------------------------------------------
# the rest go as if auto-continue had been on for a few hours
Set-AcState -Since


# the marker
$k9 = "ac000009-0000-4000-8000-000000000009_$([guid]::NewGuid())"
$first9 = New-ChatqAutoMarker $k9 @{ at = 'x' }
$second9 = New-ChatqAutoMarker $k9 @{ at = 'y' }
Check 'a marker is made once - the second exclusive create is refused, as is a name no key has' ($first9 -and -not $second9 -and
    -not (New-ChatqAutoMarker '..\x_y' @{ at = 'z' })) "$first9 $second9"
$u9 = [guid]::NewGuid()
$t9 = [datetime]::new(2026, 9, 27, 3, 0, 0, [DateTimeKind]::Utc)
Check 'a cut-off''s id past its chat: its record''s uuid, or its time where it has none' (
    (Get-ChatqCutId ([pscustomobject]@{ Id = 'a1'; At = $t9 })) -eq "$($t9.Ticks)" -and (Get-ChatqCutId ([pscustomobject]@{ Id = 'a1'; LimitUuid = "$u9" })) -eq "$u9" -and
    $null -eq (Get-ChatqCutId ([pscustomobject]@{ Id = 'a/b'; LimitUuid = 'c' }))) ''

# --- chatq -AutoContinue ---------------------------------------------------------------
# chatq's refusals are on stderr: every stream, each record as its own words
$say = { param([scriptblock]$Do) (& $Do *>&1 | ForEach-Object { "$_" } | Out-String) -replace '\r', '' }
$idC1 = 'ac0000c1-0000-4000-8000-0000000000c1'
$cc1 = New-AcChat $idC1 'Autocli target chat' 1 30
$jc1 = (New-ChatqJob -Row (Get-ChatqRowById $idC1 'claude' $cc1.Path) -Kind continue -Rule auto -Set @{ auto = $true; cutUuid = $cc1.Uuid }).Job
$idA5 = 'ac000005-0000-4000-8000-000000000005'
Set-AcState $idA5 always
# chatq -AutoContinue changes data/auto-continue.json under its lock: with
# another writer in the middle of its own, one waits, then fails rather than
# save over it
$alk = [System.IO.File]::Open((Join-Path $script:ChatqData 'auto-continue.lock'), 'OpenOrCreate', 'ReadWrite', 'None')
$lkAt = Get-Date
try { $lkSaid = & $say { chatq 'Autocli target' -AutoContinue never } } finally { $alk.Dispose() }
$lkWaited = ((Get-Date) - $lkAt).TotalSeconds
$lkHeld = [bool](Get-ChatqAutoConfig -Fresh).Chats[$idC1]
$lkKept = [bool]@(Get-ChatqJobs | Where-Object { $_.id -eq $jc1.id }).Count
$null = & $say { chatq 'Autocli target' -AutoContinue always }
$lkSaved = (Get-ChatqAutoConfig -Fresh).Chats[$idC1].auto -eq 'always'
$null = & $say { chatq 'Autocli target' -AutoContinue default }
Check 'data/auto-continue.json changes under its lock: held by another writer, a change waits about 3 s and fails unsaved; free, it saves' (
    $lkSaid -like '*auto-continue.lock is held by another process*' -and -not $lkHeld -and $lkKept -and $lkWaited -ge 2.5 -and $lkSaved -and
    -not (Get-ChatqAutoConfig -Fresh).Chats[$idC1]) "$lkSaid $lkHeld $lkKept $lkWaited $lkSaved"
$offSaid = & $say { chatq -AutoContinue off }
$offCfg = (Get-ChatqConfig).autoContinue
$onSaid = & $say { chatq -AutoContinue on }
$nAuto = @(Get-ChatqAutoJobs).Count
Check 'chatq -AutoContinue off: its line, the continues kept and how to drop one, the chats set to always' ($offCfg -eq 'off' -and
    $offSaid -like "*auto-continue: off - chats the limit cuts off are only marked; chatq '<title>' -Continue queues one*" -and
    $offSaid -like "*$nAuto already queued * kept: #* (chatqrm * drops it)*" -and $offSaid -like '*1 chat set to always is still continued: Auto switched chat*') $offSaid
Check 'chatq -AutoContinue on: its line and how to keep one chat out' ((Get-ChatqConfig).autoContinue -eq 'on' -and
    $onSaid -like '*auto-continue: on - a chat the limit cuts off gets "continue" a minute after the reset*' -and $onSaid -like "*chatq '<title>' -AutoContinue never keeps one out*") $onSaid
Set-AcState -Since
Set-AcState $idA5 default
$bad1 = & $say { chatq 'Autocli target' -AutoContinue on }
$bad2 = & $say { chatq -AutoContinue never }
$bad3 = & $say { chatq 'Autocli target' -AutoContinue never -Prompt 'x' }
Check 'refused: on|ask|off with a title, always|never with none, and with -Prompt' ($bad1 -like '*-AutoContinue on|ask|off is the switch for every chat - for this one, always|never|default*' -and
    $bad2 -like "*-AutoContinue never is for one chat*" -and $bad3 -like '*-AutoContinue sets a switch and queues nothing - run it on its own*' -and
    (Get-ChatqConfig).autoContinue -eq 'on') "$bad1 | $bad2 | $bad3"
$wi = & $say { chatq 'Autocli target' -AutoContinue never -WhatIf }
$wiSet = (Get-ChatqAutoConfig -Fresh).Chats[$idC1]
$mineC = New-ChatqJob -Row (Get-ChatqRowById $idC1 'claude' $cc1.Path) -Prompt 'my own prompt' -Kind prompt
$nv = & $say { chatq 'Autocli target' -AutoContinue never }
$nvSet = (Get-ChatqAutoConfig -Fresh).Chats[$idC1]
# the dropped job looked for by its whole id: yours, queued in the same
# second, is that id with -2 after it, which Find-ChatqJob's prefix takes
Check '-WhatIf shows the pick and saves nothing; never: the pick, its line, its auto continue dropped - your own job kept' ($wi -like "*'Autocli target chat'*-WhatIf: nothing changed*" -and
    -not $wiSet -and $nvSet.auto -eq 'never' -and $nv -like "*'Autocli target chat': never auto-continued*" -and $nv -like "*dropped #$($jc1.seq), its auto-continue*" -and
    -not @(Get-ChatqJobs | Where-Object { $_.id -eq $jc1.id }).Count -and (Find-ChatqJob $mineC.Job.id).state -eq 'queued') "$wi | $nv"
$al = & $say { chatq "$($mineC.Job.seq)" -AutoContinue always }
$df = & $say { chatq 'Autocli target' -AutoContinue default }
$cx = & $say { chatq 'Codex gitignore thread' -AutoContinue never }
Check 'a job number names its chat; always and default say so; a Codex chat is refused and nothing saved' ($al -like "*the chat of #$($mineC.Job.seq)*'Autocli target chat': always auto-continued, even with the switch on ask or off*" -and
    $df -like "*'Autocli target chat': follows the switch - auto-continue is on*" -and -not (Get-ChatqAutoConfig -Fresh).Chats[$idC1] -and
    $cx -like '*auto-continue is for Claude chats - a Codex job chatq runs is continued anyway*' -and -not (Get-ChatqAutoConfig).Chats[$cxId]) "$al | $df | $cx"
$null = Remove-ChatqJob (Find-ChatqJob $mineC.Job.id) 'test'
$sheet = & $say { Write-ChatqCheatSheet }
$help = (Get-Help chatq -Parameter AutoContinue | Out-String)
Check 'the cheat sheet has it, and so does chatq''s help' ($sheet -like '*chatq `[<title>`] -AutoContinue ask|on|off|never*' -and $help -like '*on*always*never*default*') $sheet

# --- chatqlist and the board -------------------------------------------------------------
$idL1 = 'ac0000d1-0000-4000-8000-0000000000d1'
$l1 = New-AcChat $idL1 'Autolist queued chat' 1 30
$jl1 = (New-ChatqJob -Row (Get-ChatqRowById $idL1 'claude' $l1.Path) -Kind continue -Rule auto -Set @{ auto = $true; cutUuid = $l1.Uuid }).Job
$idL2 = 'ac0000d2-0000-4000-8000-0000000000d2'
$null = New-AcChat $idL2 'Autolist never chat' 1 30
Set-AcState $idL2 never
$lsNobody = & $say { Write-ChatqList }
$lk = [System.IO.File]::Open($script:ChatqLockPath, 'OpenOrCreate', 'ReadWrite', 'None')
try { $lsOn = & $say { Write-ChatqList } } finally { $lk.Dispose() }
$null = & $say { chatq -AutoContinue off }
$lsOff = & $say { Write-ChatqList }
$null = & $say { chatq -AutoContinue ask }
$lsAsk = & $say { Write-ChatqList }
$null = & $say { chatq -AutoContinue on }
Set-AcState -Since
# each Write-Host piece of a job's line comes back a line of its own
$lsLine = if ($lsOn -match 'Autolist queued chat[^\n]*\n\s*(continue \(auto\))') { $Matches[1] } else { '' }
Check 'chatqlist: nothing watching, said in yellow; with a watcher, the switch and its counts; off, how to turn it on; ask with no overlay, said' (
    $lsNobody -like '*auto-continue on - but nothing is watching for cut-off chats: cyberdeck starts the overlay*' -and
    $lsOn -match "auto-continue on $d \d+ queued $d 1 chat never" -and $lsOff -like "*auto-continue off $d chatq -AutoContinue ask|on turns it on*" -and
    $lsAsk -like '*auto-continue ask - but no overlay runs to ask about cut-off chats: cyberdeck starts it*') "$lsNobody"
Check 'chatqlist: an auto job reads continue (auto); a cut-off not continued is tagged' ($lsLine -like '*continue (auto)*' -and
    $lsOn -like '*Autolist never chat (limit *, never auto)*') "$lsLine | $lsOn"
Write-ChatqBoard
$board = [System.IO.File]::ReadAllText($script:ChatqBoardPath, $utf8)
Check 'the board: continue (auto) in the prompt column, picked by auto' ($board -like "*| $($jl1.seq) | Autolist queued chat | queued |*| continue (auto) (*" -and
    $board -like "*## #$($jl1.seq) $d Autolist queued chat*picked by auto*") ''

# --- put it all back ------------------------------------------------------------------------
foreach ($j in @(Get-ChatqJobs | Where-Object { [string]$_.id -notin $acJobsBefore })) { $null = Remove-ChatqJob $j 'test' }
Remove-Item -LiteralPath $projAC -Recurse -Force -EA SilentlyContinue
Remove-Item -LiteralPath (Join-Path (Join-Path $claudeHome 'projects') (Get-Slug $projAC)) -Recurse -Force -EA SilentlyContinue
Remove-Item -LiteralPath $script:ChatqAutoDir -Recurse -Force -EA SilentlyContinue
Restore-TestFile $script:ChatqAutoPath $acStateWas
Restore-TestFile $script:ChatqConfigPath $acCfgWas
$script:ChatqAutoCache = $null
$script:ChatqAutoSaid = @{}
$script:ChatqSpawn = $acWas.Spawn
$script:ChatqJoinSeam = $acWas.Join
$script:ChatqIdleSeam = $acWas.Idle
$script:ChatqLiveSendSeam = $acWas.Send
$script:ChatShowHoldSeconds = $acWas.Hold
