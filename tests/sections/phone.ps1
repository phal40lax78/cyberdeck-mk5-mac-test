# tests/sections/phone.ps1: dot-sourced by tests/run-tests.ps1 in its turn,
# never on its own - it uses what the runner and the sections before it set.
#
# What PowerShell keeps of the phone (src/phone.ps1, src/alerts.ps1): the
# keys config.json holds, an alert's reply link and what is registered with
# it, its buttons, and replies.json. Pairing and the replies themselves are
# chatqd's (native/crates): a paired phone is written into config.json here.
# Join pushes land in the Join seam. No Join or ntfy traffic, no real
# watcher. Everything changed - config, seams, the jobs and chats made here -
# is put back at the end.

Section 'phone replies'
$phCfgWas = Read-TestFile $script:ChatqConfigPath
$phWas = @{ Spawn = $script:ChatqSpawn; Join = $script:ChatqJoinSeam; Idle = $script:ChatqIdleSeam; Foreground = $script:ChatqForeground }
$phJobsBefore = @(Get-ChatqJobs | ForEach-Object { [string]$_.id })
$script:ChatqIdleSeam = 99999
# a watcher loop run -Foreground earlier leaves its log echoing to the host
$script:ChatqForeground = $false
$script:PhJoins = [System.Collections.Generic.List[string]]::new()
$script:ChatqJoinSeam = { param($u) $script:PhJoins.Add($u); $null }
$script:PhSpawns = 0
$script:ChatqSpawn = { $script:PhSpawns++; $true }
$phLastJoin = {
    # the last Join push: its query, and its link's fragment, as hashtables
    Get-JoinPush $script:PhJoins[$script:PhJoins.Count - 1]
}
$phLog = { $p = Join-Path $script:ChatqLogDir 'replies.log'; if (Test-Path -LiteralPath $p) { [System.IO.File]::ReadAllText($p, $utf8) } else { '' } }
# config.json read, changed by the block and saved
$phEdit = { param([scriptblock]$PhChange) $c = Get-ChatqConfig; & $PhChange $c; Save-ChatqJson $script:ChatqConfigPath $c -Private }
# a value as config.json holds a key or a topic
$phPlain = { param([string]$V) [pscustomobject]@{ value = $V; protected = $false } }

# --- the wire format, against Node's own crypto --------------------------------
# tests/fixtures/reply-vector.json is made by tests/fixtures/make-reply-vector.js
# with Node's crypto module; docs/reply.html is held to the same file by
# tests/reply-page-check.js. Read as UTF-8: the payload holds Hangul.
$fx = [System.IO.File]::ReadAllText((Join-Path (Join-Path $here 'fixtures') 'reply-vector.json'), $utf8) | ConvertFrom-Json
$fxMaster = ConvertFrom-ChatqB64Url $fx.master
$fxK = ConvertTo-ChatqB64Url (Get-ChatqReplyKeys $fxMaster $fx.aid).K
Check 'the test vector: the per-alert key, byte for byte' ($fxK -ceq $fx.k) ''
# the pick tag (i= of an alert link): the vector's, when the fixture has one, and
# .NET's own HMAC-SHA256 over 'chatq-pick:' + aid, mapped as the down topic is
$fxHm = [System.Security.Cryptography.HMACSHA256]::new($fxMaster)
try { $fxHash = $fxHm.ComputeHash([System.Text.Encoding]::UTF8.GetBytes('chatq-pick:' + $fx.aid)) } finally { $fxHm.Dispose() }
$fxPickNet = -join (0..7 | ForEach-Object { 'abcdefghijklmnopqrstuvwxyz234567'[$fxHash[$_] % 32] })
$fxPick = Get-ChatqPickTag $fxMaster $fx.aid
$fxHasPick = [bool]$fx.PSObject.Properties['pick']
Check 'the pick tag: 8 letters of a-z2-7, .NET''s HMAC gives the same, and the vector''s when it has one; none for a short key or a bad id' ($fxPick -cmatch '^[a-z2-7]{8}$' -and
    $fxPick -ceq $fxPickNet -and (-not $fxHasPick -or $fxPick -ceq $fx.pick) -and $null -eq (Get-ChatqPickTag ([byte[]](1..31)) $fx.aid) -and
    $null -eq (Get-ChatqPickTag $fxMaster 'abcdefghi') -and $null -eq (Get-ChatqPickTag $fxMaster 'ABCDEFGHIJ') -and $null -eq (Get-ChatqPickTag $fxMaster 'abcdefghi1') -and
    $null -eq (Get-ChatqPickTag $null $fx.aid)) "$fxPick | $fxPickNet | $(if ($fxHasPick) { $fx.pick } else { 'no pick in the fixture' })"
# --- a paired phone, as config.json holds one ----------------------------------
Remove-Item -LiteralPath $script:ChatqReplyPath -Force -EA SilentlyContinue
$phTopic = 'chatq-phonetestaaaaaaaaaaaaaaaa'
$phKey = ConvertTo-ChatqB64Url (New-ChatqRandomBytes 32)
& $phEdit { param($c)
    Set-ChatqProp $c 'join' ([pscustomobject]@{ apiKey = (& $phPlain '0123456789abcdef0123456789abcdef'); device = 'group.phone' })
    Set-ChatqProp $c 'ntfy' ([pscustomobject]@{ topic = (& $phPlain 'chatq-alert-topic-phone'); server = 'https://ntfy.sh' })
    Set-ChatqProp $c 'reply' ([pscustomobject]@{ on = $true; topic = (& $phPlain $phTopic); key = (& $phPlain $phKey); phone = 'Pixel 8 - Chrome'; pairedAt = (Get-Date).ToUniversalTime().ToString('o') })
}
$rc = Get-ChatqReplyConfig

# config.json's lock, data/config.lock. Another process holds it and saves:
# a saver here waits, then reads the file afresh, so what that process wrote
# stays. Held for good: nothing saved.
# The process says it has the lock in a file of its own: a look by opening
# the lock here could take it in the moment that process tries for it. It
# holds it a second: this side, slow, could reach the lock after a shorter
# hold and wait for nothing; and the saver's 3 s of tries outlast it by two
$lkMark = Join-Path $sb 'config-lock-held.txt'
Remove-Item -LiteralPath $lkMark -Force -EA SilentlyContinue
$cfgLockPath = Join-Path $script:ChatqData 'config.lock'
$cfgProbe = @"
`$h = [System.IO.File]::Open('$cfgLockPath', 'OpenOrCreate', 'ReadWrite', 'None')
if (`$h) { [System.IO.File]::WriteAllText('$lkMark', 'held') }
Start-Sleep -Milliseconds 1000
`$t = [System.IO.File]::ReadAllText('$($script:ChatqConfigPath)')
`$i = `$t.IndexOf('{')
[System.IO.File]::WriteAllText('$($script:ChatqConfigPath)', `$t.Substring(0, `$i + 1) + '"lockProbe":"kept",' + `$t.Substring(`$i + 1))
`$h.Dispose()
"@
$psiLk = New-Object System.Diagnostics.ProcessStartInfo((Get-Process -Id $PID).Path, "-NoProfile -NonInteractive -EncodedCommand $([Convert]::ToBase64String([System.Text.Encoding]::Unicode.GetBytes($cfgProbe)))")
$psiLk.UseShellExecute = $false
$psiLk.CreateNoWindow = $true
$prLk = [System.Diagnostics.Process]::Start($psiLk)
$heldLk = $false
$untilLk = (Get-Date).AddSeconds(20)
while (-not $heldLk -and -not $prLk.HasExited -and (Get-Date) -lt $untilLk) {
    if (Test-Path -LiteralPath $lkMark) { $heldLk = $true } else { Start-Sleep -Milliseconds 20 }
}
$saidLk = (chatq -AutoContinue off *>&1 | ForEach-Object { "$_" } | Out-String -Width 400)
$errLk = if ($saidLk -like '*could not save it*') { $saidLk.Trim() } else { '' }
$null = $prLk.WaitForExit(10000)
$cfgLkNow = Get-ChatqConfig
Check 'config.json''s lock held by another process that saves meanwhile: a saver waits, and what that process wrote stays' ($heldLk -and -not $errLk -and
    (Get-ChatField $cfgLkNow 'lockProbe') -eq 'kept' -and (Get-ChatField $cfgLkNow 'autoContinue') -eq 'off' -and (Get-ChatqReplyConfig).Paired) "$heldLk $errLk $(Get-ChatField $cfgLkNow 'lockProbe')"
$cfgLk = [System.IO.File]::Open($cfgLockPath, 'OpenOrCreate', 'ReadWrite', 'None')
$t0Lk = Get-Date
$errLk2 = ''
try { $errLk2 = (chatq -AutoContinue ask *>&1 | ForEach-Object { "$_" } | Out-String -Width 400).Trim() }
finally { $cfgLk.Dispose() }
$waitedLk = ((Get-Date) - $t0Lk).TotalSeconds
Check 'held for good: a saver saves nothing after 3 s of tries and says config.lock is held' ($errLk2 -like '*could not save it: data/config.lock is held by another process*' -and $waitedLk -ge 2.5 -and
    (Get-ChatField (Get-ChatqConfig) 'autoContinue') -eq 'off') "$errLk2 $waitedLk"
# the probe's key and the switch out again
$cfgN = Get-ChatqConfig
$cfgN.PSObject.Properties.Remove('lockProbe')
$cfgN.PSObject.Properties.Remove('autoContinue')
Save-ChatqJson $script:ChatqConfigPath $cfgN -Private

# replies off: the key stays, and a push goes out as it did before replies
$offAlerts = @((Get-ChatqReplyState).alerts.Keys).Count
& $phEdit { param($c) Set-ChatqProp $c.reply 'on' $false }
$rcOff = Get-ChatqReplyConfig
$n0 = $script:PhJoins.Count
$okOff = Send-ChatqAlert 'done' 'no link' 1
$jOff = & $phLastJoin
Check 'replies off: the phone stays paired, the push carries no link and registers nothing' (-not $rcOff.On -and $rcOff.Paired -and
    $rcOff.Key -eq $rc.Key -and $okOff -and $script:PhJoins.Count -eq $n0 + 1 -and
    -not $jOff.Q.ContainsKey('url') -and -not $jOff.Q.ContainsKey('dismissOnTouch') -and
    @((Get-ChatqReplyState).alerts.Keys).Count -eq $offAlerts) "$offAlerts alerts before"
& $phEdit { param($c) Set-ChatqProp $c.reply 'on' $true }

# --- an alert with a link --------------------------------------------------------
$row = Get-ChatqRowById -Id $idCard -Provider claude
$job = (New-ChatqJob -Row $row -Prompt 'level the cards' -Kind prompt).Job
Complete-ChatqJob $job 'needs-input' ([pscustomobject]@{ kind = 'needs-input'; reason = 'asked to edit' }) 'asked'
$sp0 = $script:PhSpawns
$env:CHATQ_WATCHER = $null
# the watcher is chatqd: an engine stands in, so the spawn seam is reached
$phEngFn = ${function:Get-ChatqWatcherEngine}
${function:Get-ChatqWatcherEngine} = { [pscustomobject]@{ Engine = 'native'; Exe = 'chatqd'; Version = '0'; Why = $null } }
try { $sent = Send-ChatqAlert 'needs input' "$($job.title) - asks" 2 -Job $job }
finally { ${function:Get-ChatqWatcherEngine} = $phEngFn }
$env:CHATQ_WATCHER = '1'
$j1 = & $phLastJoin
Check 'the Join push carries the link, the icon, a notificationId for the chat and dismissOnTouch' ($sent -and $j1.Q['url'] -like "$($script:ChatqReplyPage)#v=2&*" -and
    $j1.Q['icon'] -eq $script:ChatqJoinIcon -and $j1.Q['notificationId'] -eq ('chatq-' + $idCard.Substring(0, 12)) -and $j1.Q['dismissOnTouch'] -eq 'true') $j1.Url
$icB = [IO.File]::ReadAllBytes((Join-Path $PSScriptRoot '..\..\extension\icon.png'))
$icS = [Security.Cryptography.SHA1]::Create()
$icH = -join ($icS.ComputeHash([byte[]]([Text.Encoding]::ASCII.GetBytes("blob $($icB.Length)`0") + $icB)) | ForEach-Object { $_.ToString('x2') })
$icS.Dispose()
Check 'the icon''s address ends in the start of its file''s git hash, so a phone fetches a changed one' ($script:ChatqJoinIcon.EndsWith("/icon.png?v=$($icH.Substring(0, 8))")) "$($script:ChatqJoinIcon) $icH"
$aid = $j1.F['a']
Check 'the link names the alert, the job and the chat - and no key, topic or server' ($aid -cmatch '^[a-z2-7]{10}$' -and $j1.F['e'] -eq 'needs input' -and
    $j1.F['n'] -eq "$($job.seq)" -and $j1.F['p'] -eq 'claude' -and $j1.F['j'] -eq 'needs-input' -and -not $j1.F.ContainsKey('x') -and
    (@($j1.F.Keys | Where-Object { $_ -notin 'f', 'o' } | Sort-Object) -join ',') -eq 'a,c,e,i,j,n,p,v' -and $j1.F['i'] -ceq (Get-ChatqPickTag $rc.Master $aid) -and $j1.Q['url'] -notlike "*$($rc.Topic)*" -and
    $j1.F['c'] -eq $job.title.Substring(0, [Math]::Min(20, $job.title.Length))) (($j1.F.GetEnumerator() | ForEach-Object { "$($_.Key)=$($_.Value)" }) -join ' ')
$st = Get-ChatqReplyState
Check 'the alert is registered with the chat''s config dir, a window opens, and a shell with no watcher starts one' ($st.alerts[$aid].jobId -eq $job.id -and
    $st.alerts[$aid].ContainsKey('home') -and $st.alerts[$aid].home -eq $job.home -and (Test-ChatqReplyOpen) -and $script:PhSpawns -eq $sp0 + 1 -and $st.since) "spawns $($script:PhSpawns - $sp0)"
$nb = $script:Ntfys[$script:Ntfys.Count - 1].Body | ConvertFrom-Json
Check 'Join and ntfy carry the one link' ($nb.click -eq $j1.Q['url']) "ntfy click: $($nb.click)"
# buttons on ntfy's notification: view actions to the same link with do=<act>;
# Join's push stays as it was
$nbAct = @($nb.actions)
Check 'ntfy: a needs input alert carries Continue, Allow edits and Skip, each a view action with clear, opening the alert''s own link with do=' (
    (@($nbAct | ForEach-Object { $_.label }) -join '|') -ceq 'Continue|Allow edits|Skip' -and -not @($nbAct | Where-Object { $_.action -ne 'view' -or $_.clear -ne $true }).Count -and
    (@($nbAct | ForEach-Object { $_.url }) -join ' ') -ceq "$($nb.click)&do=retry $($nb.click)&do=allow $($nb.click)&do=skip") ($nb | ConvertTo-Json -Compress -Depth 4)
Check 'Join carries no buttons: no actions in its query, no do= in its link, no http action anywhere on ntfy' (-not $j1.Q.ContainsKey('actions') -and $j1.Q['url'] -notlike '*do=*' -and
    -not @($nbAct | Where-Object { $_.action -eq 'http' }).Count -and $script:Ntfys[$script:Ntfys.Count - 1].Body -notmatch '"body"')
$hangul = U 'yes, commit it \uD55C\uAE00'
$new = (New-ChatqJob -Row $row -Prompt $hangul -Kind prompt).Job

# --- a chat or a job, as the alert about it keeps it ----------------------------
$idMv = '4a4a4a4a-4a4a-44a4-84a4-4a4a4a4a4a4a'
$pMv = New-FakeChat $projA $idMv 'Moved chat' 2 @('start it') -Mode 'default'
$rowMv = Get-ChatqRowById -Id $idMv -Provider claude -Path $pMv
$jMv = (New-ChatqJob -Row $rowMv -Prompt 'first run' -Kind prompt).Job
Set-ChatqProp $jMv 'mode' 'acceptEdits'
Complete-ChatqJob $jMv 'done' ([pscustomobject]@{ kind = 'done' }) 'finished'
$null = Send-ChatqAlert 'done' 'x' 1 -Job $jMv
$aMv = (& $phLastJoin).F['a']
$eMv = (Get-ChatqReplyState).alerts[$aMv]
Check 'an alert keeps its job as it showed it: how many runs, the state, when it ended' ($eMv.mark -eq "0|done|$(ConvertTo-ChatOverlayMs (ConvertTo-ChatqDate $jMv.endedAt))" -and
    -not $eMv.ContainsKey('seen')) "$($eMv.mark)"
$jAc = (New-ChatqJob -Row $rowMv -Prompt 'edit it' -Kind prompt).Job
Complete-ChatqJob $jAc 'needs-input' ([pscustomobject]@{ kind = 'needs-input'; reason = 'asked' }) 'asked'
Check 'a job''s end keeps its chat''s transcript length (endLen)' ((Find-ChatqJob $jAc.id -Exact).endLen -gt 0 -and
    (Find-ChatqJob $jAc.id -Exact).endLen -le (Get-Item -LiteralPath $pMv).Length) "$((Find-ChatqJob $jAc.id -Exact).endLen)"
$phFresh = {
    param([string]$Id, [string]$Title)
    $p = New-FakeChat $projA $Id $Title 2 @('begin') -Mode 'default'
    $j = (New-ChatqJob -Row (Get-ChatqRowById -Id $Id -Provider claude -Path $p) -Prompt 'the job' -Kind prompt).Job
    Complete-ChatqJob $j 'done' ([pscustomobject]@{ kind = 'done' }) 'finished'
    $null = Send-ChatqAlert 'done' 'x' 1 -Job $j
    [pscustomobject]@{ Path = $p; Job = $j; Aid = (& $phLastJoin).F['a'] }
}
$phNow = { (Get-Date).ToUniversalTime().ToString('o') }
$fq = & $phFresh '4c4c4c4c-4c4c-44c4-84c4-4c4c4c4c4c4c' 'Queued chat'
Check 'an alert keeps its chat''s transcript length (len)' ((Get-ChatqReplyState).alerts[$fq.Aid].len -eq (Get-Item -LiteralPath $fq.Path).Length) "$((Get-ChatqReplyState).alerts[$fq.Aid].len)"
# the words older than the push - an alert the outbox held
$null = Send-ChatqAlert 'done' 'x' 1 -Job $fq.Job -SeenAt (Get-Date).AddMinutes(-10)
$aSn = (& $phLastJoin).F['a']
$seenSn = ConvertTo-ChatqDate (Get-ChatqReplyState).alerts[$aSn].seen
Check 'an alert whose words are older than its push (-SeenAt) keeps when they were' ($seenSn -and [Math]::Abs(((Get-Date).AddMinutes(-10) - $seenSn).TotalSeconds) -lt 60) "$seenSn"
# these chats, written to just now, out of the way of the sections after:
# the phone's list shows the 30 newest
$mvChats = @{ $idMv = $pMv }
$mvChats[[string]$fq.Job.sessionId] = $fq.Path
foreach ($sidX in @($mvChats.Keys)) {
    foreach ($j in @(Get-ChatqJobs | Where-Object { $_.sessionId -eq $sidX })) { $null = Remove-ChatqJob $j 'test' }
    Remove-Item -LiteralPath $mvChats[$sidX] -Force -EA SilentlyContinue
}

# --- a replies.json that cannot be read ------------------------------------------
# a file that is there but cannot be read is never replaced by a fresh one
$phReplyWas = [System.IO.File]::ReadAllText($script:ChatqReplyPath, $utf8)
[System.IO.File]::WriteAllText($script:ChatqReplyPath, 'not json {', $utf8)
$ru = New-ChatqReplyAlert -Event 'done' -Job $new -Rc $rc
$still = [System.IO.File]::ReadAllText($script:ChatqReplyPath, $utf8)
Check 'replies.json unreadable: no link is made, and the file is left as it is' ($null -eq $ru -and $still -eq 'not json {') $still
[System.IO.File]::WriteAllText($script:ChatqReplyPath, $phReplyWas, $utf8)

# --- sending: -Quick, -NoReply, http, a window that only grows ------------------------
$phHook = Join-Path $sb 'phone-hook.txt'
& $phEdit { param($c) Set-ChatqProp $c 'command' "Set-Content -LiteralPath '$phHook' -Value x" }
$null = Send-ChatqAlert 'done' 'quick one' 1 -Quick
$quickReport = @($script:ChatqAlertReport) -join ' | '
& $phEdit { param($c) $c.PSObject.Properties.Remove('command') }
Check '-Quick skips the command and still sends' (-not (Test-Path -LiteralPath $phHook) -and $quickReport -like '*join: sent*' -and $quickReport -notlike '*command*') $quickReport
$nA = @((Get-ChatqReplyState).alerts.Keys).Count
$null = Send-ChatqAlert 'reply' 'no link here' 1 -Loud -NoReply
Check '-NoReply: no link, nothing registered' (-not (& $phLastJoin).Q.ContainsKey('url') -and @((Get-ChatqReplyState).alerts.Keys).Count -eq $nA)
& $phEdit { param($c) Set-ChatqProp $c.ntfy 'server' 'http://ntfy.example' }
$null = Send-ChatqAlert 'done' 'over http' 1 -Job $new
$nbh = $script:Ntfys[$script:Ntfys.Count - 1].Body | ConvertFrom-Json
$null = Send-ChatqAlert 'needs input' 'over http, with buttons to give' 1 -Job $job
$nbh2 = $script:Ntfys[$script:Ntfys.Count - 1].Body | ConvertFrom-Json
& $phEdit { param($c) Set-ChatqProp $c.ntfy 'server' 'https://ntfy.sh' }
Check 'an ntfy server that is not https gets no link and no buttons; Join still does' (-not $nbh.PSObject.Properties['click'] -and (& $phLastJoin).Q['url'] -and
    -not $nbh2.PSObject.Properties['click'] -and -not $nbh2.PSObject.Properties['actions']) ($nbh2 | ConvertTo-Json -Compress)
# --- buttons on ntfy's notification: per alert, the setting, the size limit ---------------
$abFix = [System.IO.File]::ReadAllText((Join-Path (Join-Path $here 'fixtures') 'alert-buttons.json'), $utf8) | ConvertFrom-Json
$abBad = @()
foreach ($c in $abFix.cases) {
    $abJob = if ($c.jobless) { $null } else { [pscustomobject]@{ sessionId = 'sess-1'; provider = [string]$c.provider; state = [string]$c.job } }
    $got = @(Get-ChatqAlertButtons $c.event $abJob $(if ($c.wake) { 'soon' } else { '' }) -Card:([bool]$c.card) | ForEach-Object { $_.Act })
    if (($got -join ',') -cne (@($c.acts) -join ',')) { $abBad += "$($c.name): $($got -join ',') != $(@($c.acts) -join ',')" }
}
Check 'Get-ChatqAlertButtons: every case of tests/fixtures/alert-buttons.json, in order' ($abBad.Count -eq 0 -and @($abFix.cases).Count -ge 15) ($abBad -join ' | ')
$null = Send-ChatqAlert 'done' 'nothing to answer' 1 -Job $new
$nbDone = $script:Ntfys[$script:Ntfys.Count - 1].Body | ConvertFrom-Json
Check 'a done alert: a click, no actions' ($nbDone.click -and -not $nbDone.PSObject.Properties['actions']) ($nbDone | ConvertTo-Json -Compress)
$null = Send-ChatqAlert 'needs input' 'with buttons' 1 -Job $job -NoReply
$nbNo = $script:Ntfys[$script:Ntfys.Count - 1].Body | ConvertFrom-Json
Check '-NoReply: no link, so no buttons' (-not $nbNo.PSObject.Properties['click'] -and -not $nbNo.PSObject.Properties['actions'])
$null = Send-ChatqAlert 'failed' 'broke' 1 -Job $job
$nbFail = $script:Ntfys[$script:Ntfys.Count - 1].Body | ConvertFrom-Json
Check 'a failed alert: Retry and Skip' ((@($nbFail.actions | ForEach-Object { $_.label }) -join '|') -ceq 'Retry|Skip' -and @($nbFail.actions)[0].url -ceq "$($nbFail.click)&do=retry")
# phoneButtons false: no actions key at all, the click as before; taken out again: back
$cfgBtn0 = Read-TestFile $script:ChatqConfigPath
& $phEdit { param($c) Set-ChatqProp $c 'phoneButtons' $false }
$null = Send-ChatqAlert 'needs input' 'buttons off' 1 -Job $job
$nbOff = $script:Ntfys[$script:Ntfys.Count - 1].Body | ConvertFrom-Json
Check 'phoneButtons false: the next push has its click and no actions' ($nbOff.click -and -not $nbOff.PSObject.Properties['actions'] -and -not (Test-ChatqPhoneButtons)) ''
& $phEdit { param($c) $c.PSObject.Properties.Remove('phoneButtons') }
$null = Send-ChatqAlert 'needs input' 'buttons on' 1 -Job $job
$nbOn = $script:Ntfys[$script:Ntfys.Count - 1].Body | ConvertFrom-Json
Check 'phoneButtons taken out again: the buttons back' (@($nbOn.actions).Count -eq 3 -and (Test-ChatqPhoneButtons)) "$(@($nbOn.actions).Count)"
# a push past the size limit goes without its buttons, with its click, and says so
$sizeWith = [System.Text.Encoding]::UTF8.GetByteCount($script:Ntfys[$script:Ntfys.Count - 1].Body)
$maxWas = $script:ChatqNtfyMaxBytes
try {
    $script:ChatqNtfyMaxBytes = $sizeWith - 1
    $null = Send-ChatqAlert 'needs input' 'buttons on' 1 -Job $job
    $nbBig = $script:Ntfys[$script:Ntfys.Count - 1].Body | ConvertFrom-Json
    $bigReport = @($script:ChatqAlertReport) -join ' | '
}
finally { $script:ChatqNtfyMaxBytes = $maxWas }
Check 'a push that would pass the size limit goes without actions, with its click, and the report says so' ($nbBig.click -and -not $nbBig.PSObject.Properties['actions'] -and
    $bigReport -like "*ntfy: buttons left out - the push would pass $($sizeWith - 1) bytes*" -and $bigReport -like '*ntfy: sent*') $bigReport
Check 'the limit is 8000 bytes: ntfy refuses a JSON publish past twice its 4096-byte message limit, and a permission push is far under' ($script:ChatqNtfyMaxBytes -eq 8000 -and $sizeWith -lt 4500) "$sizeWith"
# exactly at the limit still keeps them (the cut is past it, not at it)
try {
    $script:ChatqNtfyMaxBytes = $sizeWith
    $null = Send-ChatqAlert 'needs input' 'buttons on' 1 -Job $job
    $nbEdge = $script:Ntfys[$script:Ntfys.Count - 1].Body | ConvertFrom-Json
}
finally { $script:ChatqNtfyMaxBytes = $maxWas }
Check 'a push exactly at the size limit keeps its actions' (@($nbEdge.actions).Count -eq 3) "$sizeWith"
# a click link without a fragment would take &do= into the page path: no buttons then
$nN0 = $script:Ntfys.Count
$null = Send-ChatqNtfy (Get-ChatqConfig) 'title' 'text' 1 -Click 'https://example.com/reply.html' -Buttons @([pscustomobject]@{ Act = 'skip'; Label = 'Skip' })
$nbNoHash = $script:Ntfys[$script:Ntfys.Count - 1].Body | ConvertFrom-Json
Check 'a click link without a # gets no buttons' ($script:Ntfys.Count -eq $nN0 + 1 -and $nbNoHash.click -and -not $nbNoHash.PSObject.Properties['actions'])
[System.IO.File]::WriteAllText($script:ChatqConfigPath, $cfgBtn0, $utf8)
$u1 = (Get-ChatqReplyState).openUntil
& $phEdit { param($c) Set-ChatqProp $c.reply 'hours' 1 }
$null = Send-ChatqAlert 'done' 'short hours' 1 -Job $new
$u2 = (Get-ChatqReplyState).openUntil
& $phEdit { param($c) Set-ChatqProp $c.reply 'hours' 12 }
Check 'a smaller reply.hours never cuts the window short of an older link' ($u1 -and $u2 -eq $u1) "$u1 -> $u2"
# --- spent nonces are kept as long as their message could be taken ------------------
# reply.hours 24: a nonce 30 h old could still pass the timestamp check (a
# phone clock ahead stretches that window to twice its length), one 50 h
# old could not. A save that names no hours uses the configured ones.
& $phEdit { param($c) Set-ChatqProp $c.reply 'hours' 24 }
$null = Use-ChatqReplyState { param($s) $s.seen['ph-n30'] = (Get-Date).AddHours(-30).ToUniversalTime().ToString('o'); $s.seen['ph-n50'] = (Get-Date).AddHours(-50).ToUniversalTime().ToString('o') }
$null = Use-ChatqReplyState { param($s) }
$seen24 = (Get-ChatqReplyState).seen
# with 12 hours, an alert out since 40 h ago (still unexpired) keeps what
# came after it; nothing older survives
& $phEdit { param($c) Set-ChatqProp $c.reply 'hours' 12 }
$null = Use-ChatqReplyState {
    param($s)
    $s.seen['ph-n35'] = (Get-Date).AddHours(-35).ToUniversalTime().ToString('o')
    $s.alerts['phancient'] = @{ at = (Get-Date).AddHours(-40).ToUniversalTime().ToString('o'); expires = (Get-Date).AddHours(1).ToUniversalTime().ToString('o'); event = 'done'; uses = 0 }
}
$seen12 = (Get-ChatqReplyState).seen
$null = Use-ChatqReplyState { param($s) $s.alerts.Remove('phancient') }
$seen12b = (Get-ChatqReplyState).seen
Check 'spent nonces: kept for twice the timestamp window of the configured hours, and while an older alert is still out - whoever saves' ($seen24.ContainsKey('ph-n30') -and
    -not $seen24.ContainsKey('ph-n50') -and $seen12.ContainsKey('ph-n30') -and $seen12.ContainsKey('ph-n35') -and -not $seen12b.ContainsKey('ph-n30') -and
    -not $seen12b.ContainsKey('ph-n35')) "24: $(@($seen24.Keys) -join ',') / 12 with an old alert: $(@($seen12.Keys) -join ',') / without: $(@($seen12b.Keys) -join ',')"
# --- the reply page's address -------------------------------------------------------
& $phEdit { param($c) Set-ChatqProp $c.reply 'page' 'https://replies.example.org/reply.html' }
$null = Send-ChatqAlert 'done' 'own page' 1 -Job $new
$jp = & $phLastJoin
Check 'reply.page set: the links point there' ((Get-ChatqReplyConfig).Page -eq 'https://replies.example.org/reply.html' -and $jp.Q['url'] -like 'https://replies.example.org/reply.html#v=2&*') ''
& $phEdit { param($c) $c.reply.PSObject.Properties.Remove('page') }

# --- the time left until a reset ------------------------------------------------------
$phNow = Get-Date
$phLeft = @(foreach ($s in 30, 1500, 7800, 273600, 0, -60) { [string](Format-ChatqTimeLeft $phNow.AddSeconds($s) $phNow) }) + [string](Format-ChatqTimeLeft $null $phNow)
Check 'the time left until a reset: minutes, hours, days; none once it passed or with no reset known' (($phLeft -join ',') -eq '1m,25m,2h10m,3d4h,,,') ($phLeft -join ',')
# --- surrogates ---------------------------------------------------------------------
$emo = [char]::ConvertFromUtf32(0x1F600)
$half = "a$emo b$emo" + [char]0xD83D
# 5.1 throws on the half, which becomes ?; pwsh 7 escapes it as U+FFFD itself
Check 'half an emoji becomes ?, the whole ones stay' ((ConvertTo-ChatqUriPart $half) -in @(([Uri]::EscapeDataString("a$emo b$emo") + '%3F'), ([Uri]::EscapeDataString("a$emo b$emo") + '%EF%BF%BD'))) (ConvertTo-ChatqUriPart $half)
$ue = Get-ChatqJoinUrl 'k' 'group.phone' 't' ("x$emo" * 700) 1
$ueText = [uri]::UnescapeDataString(($ue.Substring($ue.IndexOf('text=') + 5) -split '&')[0])
Check 'a Join text cut to fit never cuts an emoji in two' ($ue.Length -le 1900 -and -not $ueText.Contains('?') -and $ueText.Contains($emo)) $ueText.Length

# your command given the link (commandLinks): a phone channel then -
# CHATQ_LINK carries an alert's reply link; at the PC it still runs, with no
# link, as the phones stay quiet
$phCfgMid = [System.IO.File]::ReadAllText($script:ChatqConfigPath, $utf8)
$cmdOut = Join-Path $sb 'cmdlinks.txt'
Remove-Item -LiteralPath $cmdOut -Force -EA SilentlyContinue
& $phEdit { param($c)
    Set-ChatqProp $c 'command' "Add-Content -LiteralPath '$cmdOut' -Encoding UTF8 -Value (`$env:CHATQ_EVENT + '|' + `$env:CHATQ_LINK)"
    Set-ChatqProp $c 'commandLinks' $true
}
Check 'commandLinks on with a command: it is a channel that carries the link, to the phone' ((Test-ChatqCommandLinks) -and
    (Test-ChatqLinkChannel) -and (Test-ChatqPhoneChannel)) ''
$idleCmd = $script:ChatqIdleSeam
$script:ChatqIdleSeam = 30
$okAtCmd = Send-ChatqAlert 'done' 'at the desk' 1
$script:ChatqIdleSeam = 99999
$okAwayCmd = Send-ChatqAlert 'test' 'command links' 1 -Loud
$script:ChatqIdleSeam = $idleCmd
$cmdLines = @(if (Test-Path -LiteralPath $cmdOut) { [System.IO.File]::ReadAllLines($cmdOut, $utf8) })
Check 'with links on, an alert away gives the command the reply link; one at the PC runs it all the same, with none' (-not $okAtCmd -and $okAwayCmd -and
    $cmdLines.Count -eq 2 -and $cmdLines[0] -eq 'done|' -and $cmdLines[1] -like "test|$((Get-ChatqReplyConfig).Page)#*") ($cmdLines -join ' / ')
[System.IO.File]::WriteAllText($script:ChatqConfigPath, $phCfgMid, $utf8)

# --- reply.relay: what Get-ChatqReplyConfig makes of it ----------------------------
# of a made-up config (no file); Server stays what the PC polls and sends on
$rlCfg = { param($Reply) Get-ChatqReplyConfig ([pscustomobject]@{ reply = [pscustomobject]$Reply }) }
$rl0 = & $rlCfg @{ topic = 'x' }
$rl1 = & $rlCfg @{ server = 'https://ntfy.example/'; relay = 'https://relay.example.workers.dev/' }
$rlBad = @(foreach ($b in 'http://relay.example', 'https://u:p@relay.example', 'https://relay.example/?a=1', 'https://relay.example/#x', 'relay.example', '   ') { & $rlCfg @{ server = 'https://ntfy.example'; relay = $b } })
Check 'reply.relay unset: no relay, the server the default' ($null -eq $rl0.Relay -and $rl0.Server -ceq 'https://ntfy.sh') "$($rl0.Server)"
Check 'reply.relay set: trailing slash trimmed; the PC''s Server is still the reply server' ($rl1.Relay -ceq 'https://relay.example.workers.dev' -and
    $rl1.Server -ceq 'https://ntfy.example') "$($rl1.Relay) / $($rl1.Server)"
Check 'reply.relay not https, with userinfo, a query or a hash, no URL, or blank: ignored' ($rlBad.Count -eq 6 -and
    @($rlBad | Where-Object { $null -ne $_.Relay }).Count -eq 0) (@($rlBad | ForEach-Object { "$($_.Relay)" }) -join ' ; ')
$rlKeeps = & $rlCfg @{ relay = 'https://x.example'; pairedRelay = '' }
Check 'a relay set after the pairing keeps nothing: the pairing''s own is noted' ($rlKeeps.Relay -ceq 'https://x.example' -and $null -eq $rlKeeps.Keep) "$($rlKeeps.Relay) / $($rlKeeps.Keep)"

# --- the help and the cheat sheet --------------------------------------------------
Check 'chatnotify''s help has -Qr (a parameter, an example, the paragraph)' ((Get-Help chatnotify -Examples | Out-String) -like '*chatnotify -Pair -Qr*' -and
    (Get-Help chatnotify -Parameter Qr).name -eq 'Qr' -and (Get-Help chatnotify -Full | Out-String) -like '*Pair -Qr (or -Qr alone) pairs by the phone''s camera*') ''
$chC = { param($Reply) (Get-ChatqReplyConfig ([pscustomobject]@{ reply = [pscustomobject]$Reply })).Chosen }
$nwC0 = (Get-ChatqReplyConfig ([pscustomobject]@{})).Chosen
$nwC1 = & $chC @{ topic = 'x' }
$nwC2 = & $chC @{ on = $true }
$nwC3 = & $chC @{ on = $false }
Check 'Get-ChatqReplyConfig.Chosen: false with no reply.on, true for on and for off' (-not $nwC0 -and -not $nwC1 -and $nwC2 -and $nwC3) "$nwC0 $nwC1 $nwC2 $nwC3"
# --- which events reach the phone, and the Join URL's length ---------------------
& $phEdit { param($c) Set-ChatqProp $c 'phoneEvents' @('done', 'needs input') }
$n0 = $script:PhJoins.Count; $t0 = $script:Toasts.Count
$s1 = Send-ChatqAlert 'started' 'x' 0 -Job $new
$s2 = Send-ChatqAlert 'reply' 'y' 1 -Job $new
$s3 = Send-ChatqAlert 'done' 'z' 1 -Job $new
Check 'an event held back skips the phone but not the toast; reply and the named ones go' (-not $s1 -and $s2 -and $s3 -and $script:PhJoins.Count -eq $n0 + 2 -and
    $script:Toasts.Count -ge $t0 + 3) "$s1 $s2 $s3 joins $($script:PhJoins.Count - $n0) toasts $($script:Toasts.Count - $t0)"
& $phEdit { param($c) $c.PSObject.Properties.Remove('phoneEvents') }
$long = [pscustomobject]@{ id = 'x'; seq = 999; sessionId = $idCard; provider = 'claude'; state = 'done'; title = (U '\uD55C\uAE00') * 40 }
$ru = New-ChatqReplyAlert -Event 'done' -Job $long -Rc $rc
$ju = Get-ChatqJoinUrl '0123456789abcdef0123456789abcdef' 'group.phone' "chatq $([char]0xB7) done" ((U '\uD55C\uAE00 ') * 400) 1 -Url $ru.Link -NotificationId 'chatq-123456789012' -Icon $script:ChatqJoinIcon -DismissOnTouch
Check 'a Join URL with a Hangul title, Hangul text and the link stays within 1900' ($ju.Length -le 1900 -and $ju -like '*url=*' -and $ju -like '*icon=*') $ju.Length
$ju2 = Get-ChatqJoinUrl ('k' * 1500) 'group.phone' 't' 'short' 1 -Url $ru.Link -Icon $script:ChatqJoinIcon
Check 'when even 20 characters do not fit: the icon goes, then the title in the link' ($ju2 -notlike '*icon=*' -and $ju2 -like '*c%3D%26*') $ju2.Length
# one phone, several PCs: the link of a paired PC says which one sent it (i=,
# right after a=), and keeps that when the link is made again with the whole
# answer, and when a long Join URL gives up the title
$ruTag = Get-ChatqPickTag $rc.Master $ru.Aid
Check 'a paired PC''s alert link carries i= right after a=, and it is the pick tag of its key and alert id' ($ruTag -cmatch '^[a-z2-7]{8}$' -and
    $ru.Link -like "$($rc.Page)#v=2&a=$($ru.Aid)&i=$ruTag&e=done&*") $ru.Link
$ufFn = ${function:Send-ChatqReplyText}
${function:Send-ChatqReplyText} = { param($Rc, [string]$Aid, [string]$Event, $Job, [switch]$Again) $true }
try {
    $ruFull = [pscustomobject]@{ Aid = $ru.Aid; Link = $ru.Link; UsageKind = $ru.UsageKind; Card = $ru.Card; Status = $ru.Status }
    Update-ChatqReplyFull $rc $ruFull 'done' $long
}
finally { ${function:Send-ChatqReplyText} = $ufFn }
Check 'the link made again with the whole answer keeps the same i=' ($ruFull.Link -ne $ru.Link -and $ruFull.Link -like "$($rc.Page)#v=2&a=$($ru.Aid)&i=$ruTag&e=done&*" -and $ruFull.Link -like '*&f=1*') $ruFull.Link
Check 'a Join URL too long to fit drops the title (c=) and keeps i=' ($ju2 -like "*%26i%3D$ruTag%26e%3Ddone%26*" -and $ju2 -like '*c%3D%26*') $ju2
$plain = Get-ChatqJoinUrl 'k' 'group.phone' 'chatq x' 'hi' 1
Check 'no link, no icon, no id: the Join URL is what it always was' ($plain -eq 'https://joinjoaomgcd.appspot.com/_ah/api/messaging/v1/sendPush?apikey=k&deviceId=group.phone&title=chatq%20x&text=hi&priority=1&group=chatq') $plain
# phoneWhilePresent, as config.json has it
Check 'phoneWhilePresent: read from config.json, on only when the key is there and true' ((Test-ChatqPhoneWhilePresent ([pscustomobject]@{ phoneWhilePresent = $true })) -and
    -not (Test-ChatqPhoneWhilePresent ([pscustomobject]@{ phoneWhilePresent = $false })) -and -not (Test-ChatqPhoneWhilePresent ([pscustomobject]@{}))) ''

# --- a listening watcher's view of the limits --------------------------------------
# The watcher is made to look alive by holding its lock here. Its saved view
# says Claude is limited by something only it could know; while it only
# listens, that view is not trusted and the transcripts are scanned instead.
$phStateWas = Read-TestFile $script:ChatqStatePath
$phState = @{ blocked = @{ claude = @{ until = (Get-Date).AddHours(3).ToString('o'); type = 'phone-test-type'; source = 'test' } }; listening = $false }
$wlk = [System.IO.File]::Open($script:ChatqLockPath, 'OpenOrCreate', 'ReadWrite', 'None')
try {
    [System.IO.File]::WriteAllText($script:ChatqStatePath, ($phState | ConvertTo-Json -Depth 6), $utf8)
    $bRun = Get-ChatqBlocks
    $phState.listening = $true
    [System.IO.File]::WriteAllText($script:ChatqStatePath, ($phState | ConvertTo-Json -Depth 6), $utf8)
    $bListen = Get-ChatqBlocks
    $flag = (Get-ChatqState).listening
}
finally { $wlk.Dispose() }
Restore-TestFile $script:ChatqStatePath $phStateWas
Check 'a running watcher''s view is trusted; a listening one''s is not - the transcripts are read instead' ($bRun['claude'].Type -eq 'phone-test-type' -and $flag -eq $true -and
    (-not $bListen['claude'] -or $bListen['claude'].Type -ne 'phone-test-type')) "$($bRun['claude'].Type) / $($bListen['claude'].Type) / $flag"

# --- Web Push (native/SPEC.md 2.13): what PowerShell does of it -------------------
# the endpoints pushconf.rs's test takes and refuses
$puTake = 'https://fcm.googleapis.com/fcm/send/a', 'https://updates.push.services.mozilla.com/wpush/v2/a',
    'https://x.push.services.mozilla.com/a', 'https://web.push.apple.com/a', 'https://db5.notify.windows.com/w/?t=1',
    'https://FCM.googleapis.com:443/a'
$puRefuse = 'http://fcm.googleapis.com/a', 'https://u@fcm.googleapis.com/a', 'https://fcm.googleapis.com:8443/a',
    'https://fcm.googleapis.com.evil.example/a', 'https://evil.example/fcm.googleapis.com', 'https://push.apple.com/a',
    'https://fcm.googleapis.com\@evil.example/a', 'https://.push.apple.com/a', ''
Check 'push endpoints: the known push services over https on the default port, and no other' (
    @($puTake | Where-Object { Test-ChatqPushEndpoint $_ }).Count -eq $puTake.Count -and
    @($puRefuse | Where-Object { Test-ChatqPushEndpoint $_ }).Count -eq 0) (@($puRefuse | Where-Object { Test-ChatqPushEndpoint $_ }) -join ' ')
$puCfgWas = Read-TestFile $script:ChatqConfigPath
$puEnd = 'https://fcm.googleapis.com/fcm/send/ps-test'
$puPush = @{ on = $true; key = @{ value = 'k'; protected = $false }; subs = @(@{ endpoint = $puEnd; p256dh = 'p'; auth = @{ value = 'a'; protected = $false }; name = 'Test Pixel' }) }
[System.IO.File]::WriteAllText($script:ChatqConfigPath, (@{ push = $puPush; toast = $false } | ConvertTo-Json -Depth 6), $utf8)
Check 'push alone is a phone channel that carries a link, but not the pairing link' ((Test-ChatqPushReady) -and (Test-ChatqPhoneChannel) -and
    (Test-ChatqLinkChannel) -and -not (Test-ChatqLinkChannel -NoPush)) ''
$script:PuSent = @()
$script:ChatqPushSeam = { param($j) $script:PuSent += $j; $null }
$puOk = Send-ChatqAlert 'test' (U 'push \uD55C\uAE00') 1 -Loud
$puJ = if ($script:PuSent.Count) { $script:PuSent[0] | ConvertFrom-Json } else { $null }
Check 'an alert with push alone goes to chatqd push, its Hangul whole' ($puOk -and @($script:ChatqAlertReport) -contains 'push: sent' -and
    $puJ.text -like (U '*push \uD55C\uAE00*') -and $puJ.event -eq 'test' -and $puJ.loud -eq $true) (($script:PuSent -join ' ') + ' | ' + (@($script:ChatqAlertReport) -join '; '))
$script:ChatqPushSeam = { param($j) 'fcm.googleapis.com: the request timed out' }
$puBad = Send-ChatqAlert 'test' 'again' 1 -Loud
Check 'a push that fails is one report line and no sent alert' (-not $puBad -and @($script:ChatqAlertReport) -contains 'push: fcm.googleapis.com: the request timed out') (@($script:ChatqAlertReport) -join '; ')
$script:ChatqPushSeam = $null
Restore-TestFile $script:ChatqConfigPath $puCfgWas

# --- put it all back ------------------------------------------------------------
foreach ($j in @(Get-ChatqJobs | Where-Object { $_.id -notin $phJobsBefore })) { $null = Remove-ChatqJob $j 'test' }
Restore-TestFile $script:ChatqConfigPath $phCfgWas
Remove-Item -LiteralPath $script:ChatqReplyPath -Force -EA SilentlyContinue
$script:ChatqSpawn = $phWas.Spawn
$script:ChatqJoinSeam = $phWas.Join
$script:ChatqIdleSeam = $phWas.Idle
$script:ChatqForeground = $phWas.Foreground
$env:CHATQ_WATCHER = '1'
