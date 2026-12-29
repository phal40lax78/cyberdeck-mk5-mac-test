# tests/sections/ask.ps1: dot-sourced by tests/run-tests.ps1 in its turn,
# never on its own - it uses what the runner and the sections before it set.
#
# Claude's questions on the phone, the part PowerShell keeps (src/ask.ps1):
# the pending AskUserQuestion call read from a transcript, what the phone is
# shown of it, the live needs input alert's whole answer, the request as the
# view reads it, and the plugin chatq-ask - installed and removed by Claude
# Code's CLI, its hooks block, version and want - with the lines the
# checkpoint's command runs in bash. The hooks, the watcher's part, the
# board and chatnotify's switches are chatqd's, and tested there. A phone is
# paired here by writing its key; no Join, ntfy or down traffic leaves.
# Everything changed is put back at the end.

Section 'questions on the phone'
$akCfgWas = Read-TestFile $script:ChatqConfigPath
$akWas = @{ Join = $script:ChatqJoinSeam; Down = $script:ChatqDownSeam }
$script:AkDown = [System.Collections.Generic.List[object]]::new()
$script:ChatqDownSeam = { param($m, $u, $h, $b) $script:AkDown.Add([pscustomobject]@{ Method = $m; Url = $u; Headers = $h; Body = $b }); $null }
$script:ChatqJoinSeam = { param($u) $null }
Remove-Item -LiteralPath $script:ChatqReplyPath -Force -EA SilentlyContinue

$akProj = Join-Path (Join-Path $sb 'work') 'projAsk'
$null = New-Item -ItemType Directory -Path $akProj -Force
$akId = 'a5a5a5a5-a5a5-4a5a-8a5a-a5a5a5a5a5a5'
$akNow = (Get-Date).ToUniversalTime()
$akRecord = {
    param([string]$Type, $Content, [switch]$Side)
    $o = [ordered]@{ parentUuid = $null; isSidechain = [bool]$Side; type = $Type; uuid = [guid]::NewGuid().ToString(); timestamp = $akNow.ToString('o'); cwd = $akProj; sessionId = $akId }
    $o['message'] = if ($Type -eq 'user') { [ordered]@{ role = 'user'; content = $Content } } else { [ordered]@{ model = 'claude-opus-5'; role = 'assistant'; content = $Content } }
    ($o | ConvertTo-Json -Compress -Depth 12)
}
$akQ = {
    param([string]$Q, [string]$H, [string[]]$Labels, [switch]$Multi, [string]$Desc = 'what it means')
    [ordered]@{ question = $Q; header = $H; multiSelect = [bool]$Multi; options = @(foreach ($l in $Labels) { [ordered]@{ label = $l; description = "$l - $Desc" } }) }
}
$akCall = {
    param([string]$Id, [object[]]$Questions, [switch]$Side)
    & $akRecord 'assistant' @([ordered]@{ type = 'text'; text = 'One thing first.' }, [ordered]@{ type = 'tool_use'; id = $Id; name = 'AskUserQuestion'; input = [ordered]@{ questions = @($Questions) } }) -Side:$Side
}
$akResult = { param([string]$Id) & $akRecord 'user' @([ordered]@{ type = 'tool_result'; tool_use_id = $Id; content = 'Your questions have been answered' }) }
$hangul = [string][char]0xD55C + [char]0xAE00
$qLog = & $akQ "stability.log is the only always-on record. Which way? $hangul" 'Stability log' @('Integrate (recommended)', 'Just delete it', 'Leave it alone')
$qReach = & $akQ 'Where are the gateways?' 'Reach' @('Bench', 'Site fleet') -Multi
# a transcript of its own for each case: -N picks the chat's id, 0 the one the
# board and the alert are about
$akIdOf = { param([int]$N) if ($N) { 'a5a5a5a5-a5a5-4a5a-8a5a-a5a5a5a5a5' + $N.ToString('00') } else { $akId } }
$akWrite = { param([int]$N, [string[]]$Lines) $p = New-FakeChat $akProj (& $akIdOf $N) 'Feed test' 0.1 @('look at the feed') -Mode 'acceptEdits'; [System.IO.File]::AppendAllText($p, ($Lines -join "`n") + "`n", $utf8); $script:ChatqAskCache = @{}; $p }

# --- the pending call ------------------------------------------------------------------
$pA = & $akWrite 1 @((& $akCall 'toolu_askone' @($qLog, $qReach)))
$gotA = Get-ChatqPendingAsk $pA
Check 'a question pending: the call''s id, both questions in order, every option, Hangul intact, the chat''s mode' ($gotA -and $gotA.ToolUseId -eq 'toolu_askone' -and
    @($gotA.Questions).Count -eq 2 -and $gotA.Questions[0].t -ceq $qLog.question -and $gotA.Questions[0].h -eq 'Stability log' -and @($gotA.Questions[0].o).Count -eq 3 -and
    $gotA.Questions[0].o[0].l -eq 'Integrate (recommended)' -and $gotA.Questions[0].o[0].d -eq 'Integrate (recommended) - what it means' -and $gotA.Questions[1].m -and
    -not $gotA.Questions[0].m -and $gotA.Mode -eq 'acceptEdits' -and $gotA.At) "$($gotA | ConvertTo-Json -Compress -Depth 6)"
$script:ChatqAskCache[$pA].Result | Add-Member -NotePropertyName 'FromCache' -NotePropertyValue $true -Force
$gotAgain = Get-ChatqPendingAsk $pA
Check 'looked at again unchanged: the same answer, from the cache' ($gotAgain.FromCache -eq $true) ''
$pB = & $akWrite 2 @((& $akCall 'toolu_asktwo' @($qLog)), (& $akResult 'toolu_asktwo'))
Check 'answered - a tool_result for it follows: nothing pending' ($null -eq (Get-ChatqPendingAsk $pB)) ''
$pC = & $akWrite 3 @((& $akCall 'toolu_askthree' @($qLog)), (& $akRecord 'user' 'never mind, do it the other way'))
Check 'a prompt typed after it: nothing pending' ($null -eq (Get-ChatqPendingAsk $pC)) ''
$pD = & $akWrite 4 @((& $akCall 'toolu_askmain' @($qReach)), (& $akCall 'toolu_askside' @($qLog) -Side))
$gotD = Get-ChatqPendingAsk $pD
Check 'a side chain''s call is not the chat''s: the chat''s own is the one pending' ($gotD -and $gotD.ToolUseId -eq 'toolu_askmain' -and $gotD.Questions[0].h -eq 'Reach') "$($gotD.ToolUseId)"
$pE = & $akWrite 5 @((& $akCall 'toolu_askold' @($qReach)), (& $akResult 'toolu_askold'), (& $akRecord 'assistant' @([ordered]@{ type = 'text'; text = 'Done.' })))
Check 'an old call answered and the turn over: nothing pending' ($null -eq (Get-ChatqPendingAsk $pE)) ''
# far back in a long transcript: the tail starts inside a line
$pad = & $akRecord 'user' @([ordered]@{ type = 'tool_result'; tool_use_id = 'toolu_pad'; content = ('z' * 1500000) })
$pF = & $akWrite 6 @($pad, (& $akCall 'toolu_askfar' @($qLog)))
$gotF = Get-ChatqPendingAsk $pF
Check 'a transcript over 1 MB: the tail begins mid-line, and the call is still found' ((Get-Item -LiteralPath $pF).Length -gt 1MB -and $gotF -and $gotF.ToolUseId -eq 'toolu_askfar') "$($gotF.ToolUseId)"
Check 'no transcript, or none there: nothing, and no error' ($null -eq (Get-ChatqPendingAsk '') -and $null -eq (Get-ChatqPendingAsk (Join-Path $akProj 'none.jsonl'))) ''

# --- what the phone is shown ------------------------------------------------------------
$emoji = [char]::ConvertFromUtf32(0x1F600)
$qMany = [ordered]@{ question = 'Pick'; header = 'Many'; multiSelect = $false; options = @(1..5 | ForEach-Object { [ordered]@{ label = "L$_"; description = "D$_" } }) }
$longD = ('x' * 1999) + $emoji + ('y' * 600)
$qLong = [ordered]@{ question = 'Long'; header = 'Long'; multiSelect = $false; options = @([ordered]@{ label = 'A'; description = $longD }, [ordered]@{ label = 'B'; description = 'short' }) }
$shown = Get-ChatqAskShown @(ConvertTo-ChatqAskQuestions ([ordered]@{ questions = @($qMany, $qLong) }))
$sd = $shown.Questions[1].o[0].d
Check 'shown: 4 options at most, the rest counted; a 2600-character description cut at 2000, never through an emoji, marked' (@($shown.Questions[0].o).Count -eq 4 -and $shown.More -eq 1 -and
    $shown.Cut -and $shown.Questions[1].o[0].x -eq 1 -and $sd.Length -le 2000 -and -not [char]::IsHighSurrogate($sd[$sd.Length - 2]) -and -not $shown.Questions[1].o[1].Contains('x')) "$($sd.Length)"
$qBig = @(1..4 | ForEach-Object { [ordered]@{ question = "Q$_"; header = "H$_"; multiSelect = $false; options = @(1..4 | ForEach-Object { [ordered]@{ label = "L$_"; description = ('d' * (1200 + $_)) } }) } })
$big = Get-ChatqAskShown @(ConvertTo-ChatqAskQuestions ([ordered]@{ questions = $qBig }))
$bigLen = 0; foreach ($q in $big.Questions) { $bigLen += $q.t.Length + $q.h.Length; foreach ($o in $q.o) { $bigLen += $o.l.Length + $o.d.Length } }
$cutN = @($big.Questions | ForEach-Object { $_.o } | Where-Object { $_.Contains('x') }).Count
Check 'past 16 KB in all: the longest descriptions cut to 300 first, only as many as it takes' ($bigLen -le 16384 -and $big.Cut -and $cutN -gt 0 -and $cutN -lt 16) "$bigLen / $cutN cut"
# past the total even with every description at 300: it still ends
$qHuge = @(1..4 | ForEach-Object { [ordered]@{ question = ('q' * 2500); header = "H$_"; multiSelect = $false; options = @(1..4 | ForEach-Object { [ordered]@{ label = ('l' * 400); description = ('d' * 600) } }) } })
$huge = Get-ChatqAskShown @(ConvertTo-ChatqAskQuestions ([ordered]@{ questions = $qHuge }))
$hugeD = @($huge.Questions | ForEach-Object { $_.o } | ForEach-Object { $_.d.Length } | Sort-Object -Descending)[0]
Check 'a question too big even once every description is squeezed: the squeeze still ends, every description at 300 at most' ($huge.Cut -and $hugeD -le 300) "$hugeD"

$ab = @(ConvertTo-ChatqAskQuestions ([ordered]@{ questions = @($qLog, $qReach) }))
$ab2 = @(ConvertTo-ChatqAskQuestions ([ordered]@{ questions = @($qLog, $qReach) }))
$qSwap = & $akQ $qLog.question 'Stability log' @('Just delete it', 'Integrate (recommended)', 'Leave it alone')
$qDesc = & $akQ $qLog.question 'Stability log' @('Integrate (recommended)', 'Just delete it', 'Leave it alone') -Desc 'another meaning'
Check 'the same questions: equal place by place; a swapped pair of options, or one description changed, is not' ((Test-ChatqAskSame $ab $ab2) -and
    -not (Test-ChatqAskSame $ab @(ConvertTo-ChatqAskQuestions ([ordered]@{ questions = @($qSwap, $qReach) }))) -and
    -not (Test-ChatqAskSame $ab @(ConvertTo-ChatqAskQuestions ([ordered]@{ questions = @($qDesc, $qReach) }))) -and -not (Test-ChatqAskSame $ab @($ab[0]))) ''
$view = Get-ChatqAskView $akId $pA
Check 'the view: the call id''s last 12, when, the questions as shown' ($view.k -eq 'toolu_askone' -and $view.at -and @($view.q).Count -eq 2 -and $view.more -eq 0) "$($view.k)"
Check 'the view of a two-question call: both questions, every option, nothing cut' (@($view.q).Count -eq 2 -and $view.q[0].o[2].l -eq 'Leave it alone' -and -not $view.cut) "$($view.q | ConvertTo-Json -Compress -Depth 4)"

# --- a live needs input alert's whole answer ------------------------------------------------
$pG = & $akWrite 0 @((& $akCall 'toolu_askboard' @($qLog)))
$akD = New-ChatqRandomBytes 32
$akKey = ConvertTo-ChatqB64Url $akD
$cfg = Get-ChatqConfig
# Approvals in your own chats are on by default once a phone is paired and a
# chatqd is there (-Chatqd), and would keep the plugin where the checks below
# expect it removed: off here, and the block at the end has its own.
Set-ChatqProp $cfg 'permit' ([pscustomobject]@{ chats = $false })
# under a cap of acceptEdits, so the mode gate has one to decline by: there
# is none by default (keep, tests/sections/phone.ps1)
$akSecret = { param([string]$s) [pscustomobject]@{ protected = $false; value = $s } }
Set-ChatqProp $cfg 'reply' ([pscustomobject]@{ on = $true; topic = (& $akSecret 'chatq-asktopicasktopicasktopic'); key = (& $akSecret $akKey); phone = 'Ask phone'; pairedAt = (Get-ChatqStamp)
        maxMode = 'acceptEdits' })
Set-ChatqProp $cfg 'join' ([pscustomobject]@{ apiKey = (& $akSecret '0123456789abcdef0123456789abcdef'); device = 'group.phone' })
foreach ($k in 'ntfy') { if ($cfg.PSObject.Properties[$k]) { $cfg.PSObject.Properties.Remove($k) } }
Save-ChatqJson $script:ChatqConfigPath $cfg
$akRc = Get-ChatqReplyConfig
$live = [pscustomobject]@{ sessionId = $akId; title = 'Feed test'; path = $pG; cwd = $akProj; provider = 'claude' }
# what the phone does with the last message posted: its MAC checked, opened, inflated
$akOpen = { param($aid)
    $d = @($script:AkDown)[-1]
    if (-not $d) { return $null }
    $p = ([string]$d.Body).Split('.')
    if ($p.Count -ne 5 -or $p[0] -cne 'chatq3d' -or $p[1] -cne $aid) { return $null }
    $ks = Get-ChatqLabelKeys $akD 'chatq-down:' $aid
    if ((ConvertTo-ChatqB64Url (Get-ChatqHmac $ks.Mac ($utf8.GetBytes(($p[0..3] -join '.'))))) -cne $p[4]) { return $null }
    $in = [System.IO.MemoryStream]::new([byte[]](Invoke-ChatqAes $ks.Enc (ConvertFrom-ChatqB64Url $p[2]) (ConvertFrom-ChatqB64Url $p[3])))
    $z = [System.IO.Compression.DeflateStream]::new($in, [System.IO.Compression.CompressionMode]::Decompress)
    $plain = [System.IO.MemoryStream]::new()
    try { $z.CopyTo($plain) } finally { $z.Dispose() }
    $utf8.GetString($plain.ToArray()) | ConvertFrom-Json }
$akFull = { param([bool]$On) $c = Get-ChatqConfig; Set-ChatqProp $c.reply 'full' $On; Save-ChatqJson $script:ChatqConfigPath $c }
$null = Use-ChatqReplyState { param($st) $st.down = @{ day = (Get-Date).ToString('yyyy-MM-dd', [System.Globalization.CultureInfo]::InvariantCulture); full = 0; other = 0 } }
$script:AkDown.Clear()
$okFull = Send-ChatqReplyText $akRc 'askalertaa' 'needs input' $live
$rf = & $akOpen 'askalertaa'
Check 'needs input, whole answers on: the turn and the question it waits on, together' ($okFull -and $rf.kind -eq 'reply' -and @($rf.parts).Count -ge 1 -and
    $rf.ask.q[0].h -eq 'Stability log' -and @($rf.ask.q[0].o).Count -eq 3 -and [int](Get-ChatqReplyState).down.full -eq 1) "$($rf | ConvertTo-Json -Compress -Depth 7)"
& $akFull $false
$akRc = Get-ChatqReplyConfig
$script:AkDown.Clear()
$okAlone = Send-ChatqReplyText $akRc 'askalertbb' 'needs input' $live
$ra = & $akOpen 'askalertbb'
$stA = Get-ChatqReplyState
Check 'whole answers off: the question goes alone - no parts - counted with the boards, not the whole answers' ($okAlone -and $ra.kind -eq 'reply' -and @($ra.parts).Count -eq 0 -and
    $ra.ask.q[0].t -ceq $qLog.question -and [int]$stA.down.full -eq 1 -and [int]$stA.down.other -eq 1 -and $stA.downSent['askalertbb']) "$($ra | ConvertTo-Json -Compress -Depth 7)"
$liveNone = [pscustomobject]@{ sessionId = $akId; title = 'Feed test'; path = $pB; cwd = $akProj; provider = 'claude' }
$script:AkDown.Clear()
$okNone = Send-ChatqReplyText $akRc 'askalertcc' 'needs input' $liveNone
Check 'whole answers off and no question: nothing sent, as before, and why' (-not $okNone -and $script:AkDown.Count -eq 0 -and $script:ChatqReplyTextWhy -like 'whole answers are off*') "$($script:ChatqReplyTextWhy)"
$script:AkDown.Clear()
$okDone = Send-ChatqReplyText $akRc 'askalertdd' 'done' $live
Check 'a done alert carries no question, even with one pending' (-not $okDone -and $script:AkDown.Count -eq 0) ''
$queuedJob = [pscustomobject]@{ id = 'askqueuedjob'; provider = 'claude'; path = $pG; sessionId = $akId; title = 'Feed test' }
$script:AkDown.Clear()
$okJob = Send-ChatqReplyText $akRc 'askalertee' 'needs input' $queuedJob
Check 'a queued job''s alert: its runs cannot ask, so no question is looked for' (-not $okJob -and $script:AkDown.Count -eq 0) ''
$script:AkDown.Clear()
$okAgain = Send-ChatqReplyText $akRc 'askalertbb' 'needs input' $live -Again
Check 'asked again (act read) within 3 hours of an inline one: not sent twice - the page reloads it' (-not $okAgain -and $script:ChatqReplyTextWhy -like 'it went at*') "$($script:ChatqReplyTextWhy)"
& $akFull $true
$akRc = Get-ChatqReplyConfig
$script:AkDown.Clear()
$okLim = Send-ChatqReplyText $akRc 'askalertff' 'limited' $live
$rl = & $akOpen 'askalertff'
Check 'a limited alert about a chat (a turn the limit ended): the whole answer goes as a done does, no question with it' ($okLim -and $rl.kind -eq 'reply' -and $rl.event -eq 'limited' -and @($rl.parts).Count -ge 1 -and -not $rl.ask) "$($rl | ConvertTo-Json -Compress -Depth 7)"
$script:AkDown.Clear()
$okLimNo = Send-ChatqReplyText $akRc 'askalertgg' 'limited' $null
Check 'a limited alert about no chat (the reset ask): nothing sent, and why' (-not $okLimNo -and $script:AkDown.Count -eq 0 -and $script:ChatqReplyTextWhy -ceq 'that alert is not about a chat') "$($script:ChatqReplyTextWhy)"


# --- the request, as the view reads it -----------------------------------------------------
$cfg = Get-ChatqConfig; Set-ChatqProp $cfg 'ask' ([pscustomobject]@{ on = $true }); Save-ChatqJson $script:ChatqConfigPath $cfg
$script:ChatqAskAliveSeam = { param($Req) [string]$Req.rid -ne 'deadhookaa' }
New-ChatqDir $script:ChatqAskDir
$pH = & $akWrite 7 @((& $akCall 'toolu_askheld' @($qLog, $qReach)))
$idH = & $akIdOf 7
$callRaw = (@($qLog, $qReach) | ConvertTo-Json -Compress -Depth 10)
$akReq = {
    param([string]$Rid, [string]$State = 'open', [string]$Tid = 'toolu_askheld', [string]$Raw = $callRaw, [int]$Min = 60, [hashtable]$More, [datetime]$At = (Get-Date))
    $o = [ordered]@{ v = 1; rid = $Rid; state = $State; why = $null; session = $idH; cwd = $akProj; mode = 'default'; questionsRaw = $Raw; toolUseId = $Tid
        qh = (Get-ChatqAskDigest $Rid $idH $Raw); at = $At.ToUniversalTime().ToString('o'); until = $At.AddMinutes($Min).ToUniversalTime().ToString('o'); hookPid = $PID; cliPid = 1; changedAt = (Get-ChatqStamp) }
    if ($More) { foreach ($k in $More.Keys) { $o[$k] = $More[$k] } }
    Save-ChatqJson (Join-Path $script:ChatqAskDir "$Rid.req.json") $o
}
$viewOf = { $script:ChatqAskCache = @{}; Get-ChatqAskView $idH $pH }
$vNone = & $viewOf
& $akReq 'heldaaaaaa'
$vCan = & $viewOf
Check 'no request for it: can not, hook; one open, its hook alive: can - the rid, the digest made again, until' ($vNone.can -eq $false -and $vNone.why -eq 'hook' -and
    $vCan.can -eq $true -and $vCan.rid -eq 'heldaaaaaa' -and $vCan.qh -eq (Get-ChatqAskDigest 'heldaaaaaa' $idH $callRaw) -and $vCan.until) "$($vNone | ConvertTo-Json -Compress -Depth 2) / $($vCan.why)"
& $akReq 'deadhookaa' -At (Get-Date).AddSeconds(5)
$vDead = & $viewOf
& $akReq 'modeaaaaaa' 'declined' -At (Get-Date).AddSeconds(10) -More @{ why = 'mode'; mode = 'bypassPermissions' }
$vMode = & $viewOf
Check 'the newest request decides: its hook dead - late, with until; declined for the mode - mode, the chat''s and the cap' ($vDead.can -eq $false -and $vDead.why -eq 'late' -and $vDead.until -and
    $vMode.why -eq 'mode' -and $vMode.mode -eq 'bypassPermissions' -and $vMode.cap -eq 'acceptEdits') "$($vDead.why) / $($vMode | ConvertTo-Json -Compress -Depth 2)"
Remove-Item -LiteralPath (Join-Path $script:ChatqAskDir 'modeaaaaaa.req.json'), (Join-Path $script:ChatqAskDir 'deadhookaa.req.json') -Force
$otherRaw = (@($qReach, $qLog) | ConvertTo-Json -Compress -Depth 10)
& $akReq 'otherqsaaa' -Raw $otherRaw -At (Get-Date).AddSeconds(20)
& $akReq 'othertidaa' -Tid 'toolu_other' -At (Get-Date).AddSeconds(20)
$vOther = & $viewOf
Check 'a request with other questions, or another call''s id, is never the question''s: the open one stands' ($vOther.can -eq $true -and $vOther.rid -eq 'heldaaaaaa') "$($vOther.rid) $($vOther.why)"
Remove-Item -LiteralPath (Join-Path $script:ChatqAskDir 'otherqsaaa.req.json'), (Join-Path $script:ChatqAskDir 'othertidaa.req.json') -Force
$cfg = Get-ChatqConfig; $cfg.ask.on = $false; Save-ChatqJson $script:ChatqConfigPath $cfg
$vOff = & $viewOf
$cfg = Get-ChatqConfig; $cfg.ask.on = $true; Save-ChatqJson $script:ChatqConfigPath $cfg
Check 'answers from the phone off: can not, off' ($vOff.can -eq $false -and $vOff.why -eq 'off') "$($vOff.why)"


# --- liveness by the lock (M8, section 3) ----------------------------------------------------------
# the seam off: the lock is read for real. hookPid is a pid nobody has, so only
# the lock can make a request alive
$script:ChatqAskAliveSeam = $null
$akLock = { param($Rid) [System.IO.FileStream]::new((Join-Path $script:ChatqAskDir "$Rid.lock"), [System.IO.FileMode]::OpenOrCreate, [System.IO.FileAccess]::ReadWrite, [System.IO.FileShare]::None, 1, [System.IO.FileOptions]::DeleteOnClose) }
$akLockReq = { param($Rid, [datetime]$At = (Get-Date), [hashtable]$More = @{}) & $akReq $Rid -At $At -More (@{ lock = $true; hookPid = 2147483000 } + $More) }
$lkReq = Join-Path $script:ChatqAskDir 'lockedaaaa.lock'
& $akLockReq 'lockedaaaa' (Get-Date).AddMinutes(2)
$lkReqObj = { @(Get-ChatqAskRequests) | Where-Object { $_.rid -eq 'lockedaaaa' } }
$lkNoFile = Test-ChatqAskHookAlive (& $lkReqObj)
$lkFs = & $akLock 'lockedaaaa'
$lkHeld = Test-ChatqAskHookAlive (& $lkReqObj)
$lkView = & $viewOf
Check 'a request with lock: no lock file - dead at once; the lock held - alive, whatever the pid, and the board''s view can, with its rid' (
    -not $lkNoFile -and $lkHeld -and $lkView.can -eq $true -and $lkView.rid -eq 'lockedaaaa') "$lkNoFile $lkHeld $($lkView.can) $($lkView.rid)"
$lkFs.Dispose()
$lkGone = Test-ChatqAskHookAlive (& $lkReqObj)
$lkDead = (& $viewOf)
Check 'the hook ends (the lock lets go, and delete-on-close takes the file): dead at once - the board says late' (
    -not $lkGone -and -not (Test-Path -LiteralPath $lkReq) -and $lkDead.can -eq $false -and $lkDead.why -eq 'late') "$lkGone $($lkDead.why)"
# a hook from before the lock: the process match, as it was - a pid that is no
# process is dead, and a live PowerShell that is not an ask-hook is dead too
& $akReq 'oldhookaaa' -At (Get-Date).AddMinutes(3) -More @{ hookPid = 2147483000 }
& $akReq 'oldhookbbb' -At (Get-Date).AddMinutes(3)
$lkOld = @(Test-ChatqAskHookAlive (@(Get-ChatqAskRequests) | Where-Object { $_.rid -eq 'oldhookaaa' }), Test-ChatqAskHookAlive (@(Get-ChatqAskRequests) | Where-Object { $_.rid -eq 'oldhookbbb' }))
Check 'a request without lock is read by its process as before: no such pid dead; a PowerShell that is not an ask-hook dead' (-not $lkOld[0] -and -not $lkOld[1]) ($lkOld -join ' ')
# ... and a live one reads alive: a PowerShell whose command line has ask-hook.ps1, and
# an image named chatqd whose command line has ' ask-hook ' (a copy of powershell.exe)
$lkPs = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
$lkCopyDir = Join-Path $script:ChatqData 'lockless-test'
New-ChatqDir $lkCopyDir
Copy-Item -LiteralPath $lkPs -Destination (Join-Path $lkCopyDir 'chatqd.exe') -Force
$lkP1 = Start-Process -FilePath $lkPs -ArgumentList '-NoProfile', '-Command', '"Start-Sleep 60 #ask-hook.ps1"' -PassThru -WindowStyle Hidden
$lkP2 = Start-Process -FilePath (Join-Path $lkCopyDir 'chatqd.exe') -ArgumentList '-NoProfile', '-Command', '"Start-Sleep 60;#"', 'ask-hook', 'x' -PassThru -WindowStyle Hidden
$lkP3 = Start-Process -FilePath $lkPs -ArgumentList '-NoProfile', '-Command', '"Start-Sleep 60"' -PassThru -WindowStyle Hidden
Start-Sleep -Milliseconds 800
& $akReq 'liveps' -At $lkP1.StartTime -More @{ hookPid = $lkP1.Id }
& $akReq 'livechatqd' -At $lkP2.StartTime -More @{ hookPid = $lkP2.Id }
& $akReq 'notahook' -At $lkP3.StartTime -More @{ hookPid = $lkP3.Id }
$lkLess = @('liveps', 'livechatqd', 'notahook' | ForEach-Object { $rid = $_; [bool](Test-ChatqAskHookAlive (@(Get-ChatqAskRequests) | Where-Object { $_.rid -eq $rid })) })
Stop-Process -Id $lkP1.Id, $lkP2.Id, $lkP3.Id -Force -EA SilentlyContinue
Remove-Item -LiteralPath $lkCopyDir -Recurse -Force -EA SilentlyContinue
Check 'a request without lock, its hook live: a PowerShell running ask-hook.ps1 alive; an image named chatqd with " ask-hook " alive; a PowerShell that is not an ask-hook dead' ($lkLess[0] -and $lkLess[1] -and -not $lkLess[2]) ($lkLess -join ' ')
Remove-Item -LiteralPath $script:ChatqAskDir -Recurse -Force -EA SilentlyContinue

# --- the plugin: installed and removed by Claude Code's CLI ----------------------------------
$script:AkCli = [System.Collections.Generic.List[string]]::new()
$script:AkCliFail = $null
$script:ChatqAskCliSeam = {
    param([string[]]$ArgList)
    $line = $ArgList -join ' '
    $script:AkCli.Add($line)
    if ($script:AkCliFail -and $line -like $script:AkCliFail) { return [pscustomobject]@{ Code = 1; Out = 'Error: no network' } }
    if ($line -eq 'plugin list --json') { return [pscustomobject]@{ Code = 0; Out = $script:AkPlugins } }
    if ($line -eq 'plugin marketplace list --json') { return [pscustomobject]@{ Code = 0; Out = $script:AkMarkets } }
    [pscustomobject]@{ Code = 0; Out = '' }
}
$script:AkPlugins = '[]'; $script:AkMarkets = '[]'
$cfg = Get-ChatqConfig; $cfg.ask.on = $false; Save-ChatqJson $script:ChatqConfigPath $cfg
$akOn = { param([bool]$On) $c = Get-ChatqConfig; Set-ChatqProp $c.ask 'on' $On; Set-ChatqProp $c.ask 'manual' $false; Save-ChatqJson $script:ChatqConfigPath $c }
& $akOn $true
$plugDir = Write-ChatqAskPlugin
$hooksJ = Read-ChatqJson (Join-Path $plugDir 'chatq-ask\hooks\hooks.json')
$cmd = [string]$hooksJ.hooks.PermissionRequest[0].hooks[0].command
# under run-tests.ps1 -Chatqd the same line stands behind the wrapper that
# tries the staged chatqd first, and that wrapper is held to the letter
$cmdPre = if ($suiteChatqd) { $akSuSq = (Join-Path $suiteBin 'chatqd.exe').Replace('\', '/').Replace("'", "'\''"); "[ -x '$akSuSq' ] && exec '$akSuSq' ask-hook --root '$(([string]$script:ChatRoot).Replace('\', '/').Replace("'", "'\''"))'; exec " } else { '' }
$cmdPs = if ($cmd.StartsWith($cmdPre, [StringComparison]::Ordinal)) { $cmd.Substring($cmdPre.Length) } else { '' }
Check 'the question hook''s plugin written: the hooks file, its command and the marketplace' (
    $hooksJ.hooks.PermissionRequest[0].matcher -eq 'AskUserQuestion' -and [int]$hooksJ.hooks.PermissionRequest[0].hooks[0].timeout -eq 43260 -and
    $cmdPs -like '"*/WindowsPowerShell/v1.0/powershell.exe" -NoLogo -NoProfile -NonInteractive -ExecutionPolicy Bypass -File "*/src/ask-hook.ps1"' -and
    (Read-ChatqJson (Join-Path $plugDir '.claude-plugin\marketplace.json')).name -eq 'chatq-local') "$cmd"
$sMan = (Get-ChatqAskHooksBlock @{ Ask = $true; Checkpoint = $false; Any = $true } -Manual) | ConvertTo-Json -Depth 8
Check 'the -Manual hooks block: the question hook as the PowerShell line' ($sMan -like '*"PermissionRequest"*ask-hook.ps1*') "$sMan"
# the same with the hooks' decision native (native/SPEC.md 5.5.3): the -Manual block is for the user's own
# settings and keeps the PowerShell line; the plugin's
# question hook is the wrapper, and the checkpoint's tries chatqd before the PowerShell line
$hkOld = $env:CHATQ_CHATQD
$hkExe = Join-Path $sb 'hooks-chatqd.exe'
[System.IO.File]::WriteAllText($hkExe, 'not a real binary')
try {
    $hk = & {
        function Invoke-ChatqNativePreflight { param($Exe, $Version) $null }
        $wA = @{ Ask = $true; Checkpoint = $false; Any = $true }
        # with no chatqd to run first, then with one
        $env:CHATQ_CHATQD = $null
        $ps = & { function Select-ChatqNativeBinary { param($Ver, [switch]$NoStrike) [pscustomobject]@{ Exe = $null; Why = 'not in this check' } }
            @{ Cmd = (Get-ChatqAskHookCommand); Ver = (Get-ChatqAskPluginVersion $wA); Ck = (Get-ChatqCheckpointHookCommand) } }
        $env:CHATQ_CHATQD = $hkExe
        $hkObj = [pscustomobject]@{ Ps = (Get-ChatqAskHookPsLine); PsCmd = $ps.Cmd; PsVer = $ps.Ver; Cmd = (Get-ChatqAskHookCommand); Ver = (Get-ChatqAskPluginVersion $wA)
            Man = (Get-ChatqAskHooksBlock $wA -Manual).PermissionRequest[0].hooks[0].command; Blk = (Get-ChatqAskHooksBlock $wA).PermissionRequest[0].hooks[0].command
            Ck = (Get-ChatqCheckpointHookCommand); PsCk = $ps.Ck }
        $hkObj
    }
}
finally { [Environment]::SetEnvironmentVariable('CHATQ_CHATQD', $hkOld) }
# the -Manual block pasted into the user's settings reads as installed, as
# chatnotify's own status says it
$hkCfgWas = Read-TestFile $script:ChatqConfigPath
$hkSf = Join-Path $script:ChatClaudeHome 'settings.json'
$hkSfWas = Read-TestFile $hkSf
try {
    $c = Get-ChatqConfig
    Set-ChatqProp $c 'ask' ([pscustomobject]@{ on = $true; manual = $true })
    Set-ChatqProp $c 'reply' ([pscustomobject]@{ on = $true; topic = (& $akSecret 'chatq-hk'); key = (& $akSecret ('A' * 43)) })
    Save-ChatqJson $script:ChatqConfigPath $c
    $hkSaid = { (chatnotify *>&1 | ForEach-Object { "$_" } | Where-Object { $_ -like '*questions from the phone:*' }) -join ' ' }
    $hkBefore = & $hkSaid
    [System.IO.File]::WriteAllText($hkSf, ([ordered]@{ hooks = (Get-ChatqAskHooksBlock @{ Ask = $true; Checkpoint = $false; Any = $true } -Manual) } | ConvertTo-Json -Depth 8), $utf8)
    $hkAfter = & $hkSaid
}
finally { Restore-TestFile $hkSf $hkSfWas; Restore-TestFile $script:ChatqConfigPath $hkCfgWas }
Check 'the -Manual block pasted into the user''s settings reads as installed' (
    $hkBefore -like '*the hook is not installed - chatnotify -Ask on -Manual*' -and $hkAfter -like '*on - the phone can answer them*(a hook you added)*') "$hkBefore / $hkAfter"
$hkSq = $hkExe.Replace('\', '/').Replace("'", "'\''")
$hkCkPart = "[ -x '$hkSq' ] && /usr/bin/timeout 5 '$hkSq' checkpoint-hook --root '$(([string]$script:ChatRoot).Replace('\', '/'))' --session `$s --sub `$a 2>/dev/null && exit 0; "
Check 'the hooks decision native: the plugin''s question hook is the wrapper, the checkpoint''s tries chatqd first, the -Manual block stays the PowerShell line, and the version follows the engine' (
    $hk.PsCmd -ceq $hk.Ps -and $hk.Cmd -ceq "[ -x '$hkSq' ] && exec '$hkSq' ask-hook --root '$(([string]$script:ChatRoot).Replace('\', '/'))'; exec $($hk.Ps)" -and
    $hk.Man -ceq $hk.Ps -and $hk.Blk -ceq $hk.Cmd -and $hk.Ck.EndsWith("exec $($hk.Ps) -Checkpoint -Session `$s -Sub `$a") -and $hk.Ver -ne $hk.PsVer -and
    $hk.Ck.Contains($hkCkPart + 'exec "') -and $hk.Ck.Replace($hkCkPart, '') -ceq $hk.PsCk -and -not $hk.Ck.Contains('${') -and
    $hk.Man -notlike '*ask-hook --root*') "$($hk.Cmd) / $($hk.Man) / $($hk.PsVer) $($hk.Ver)"
& $akOn $true
$null = Write-ChatqAskPlugin
$script:AkCli.Clear()
# the extension's chatuninstall -All -Preflight removes nothing: no claude
# run and the plugin's files kept; it refuses only with no claude to remove
# the plugin with, as -All itself would
$pfAk = (chatuninstall -All -Force -ByExtension -Preflight *>&1 | Out-String -Width 300)
$pfAkCli = $script:AkCli.Count
# chatq-cli looks for claude itself: an override that names no file is none
$pfClaudeWas = $env:CHATQ_CLAUDE
$env:CHATQ_CLAUDE = Join-Path $sb 'no-such-claude.exe'
try { $pfNo = (chatuninstall -All -Force -ByExtension -Preflight *>&1 | Out-String -Width 300) }
finally { $env:CHATQ_CLAUDE = $pfClaudeWas }
if (-not $suiteCli) { Write-Host '  skip  chatuninstall -All -Preflight with the hook on - no -Cli <exe> given' -ForegroundColor Yellow }
else { Check 'chatuninstall -All -Preflight with the hook on: preflight ok, no claude run, the plugin''s files kept; with no claude it refuses, as -All would' (
    $pfAk -match '(?m)^preflight ok\s*$' -and $pfAk -notlike '*removed the question hook*' -and $pfAkCli -eq 0 -and (Test-Path -LiteralPath $plugDir) -and
    $pfNo -like '*the question hook could not be removed (claude is not on PATH)*' -and $pfNo -notmatch 'preflight ok') "$pfAk / $pfAkCli / $pfNo" }
$script:AkCli.Clear()
$un = Uninstall-ChatqAskHook
Check 'the hook removed: the plugin uninstalled and its marketplace removed, the files gone' ($un.Ok -and
    ($script:AkCli -join ' | ') -eq 'plugin uninstall chatq-ask@chatq-local | plugin marketplace remove chatq-local' -and -not (Test-Path -LiteralPath $plugDir)) ($script:AkCli -join ' | ')
& $akOn $false
# on by default (v1.2.3)
$cfg = Get-ChatqConfig; $cfg.ask.PSObject.Properties.Remove('on'); $cfg.ask.manual = $false; Save-ChatqJson $script:ChatqConfigPath $cfg
Check 'no ask.on at all counts as on' ((Get-ChatqAskConfig).On) ''
& $akOn $false

# --- the checkpoint's hook, in the same plugin (chatq -Checkpoint) ------------------------------
$wAsk = @{ Ask = $true; Checkpoint = $false; Any = $true }; $wCk = @{ Ask = $false; Checkpoint = $true; Any = $true }; $wBoth = @{ Ask = $true; Checkpoint = $true; Any = $true }
$bAsk = Get-ChatqAskHooksBlock $wAsk; $bCk = Get-ChatqAskHooksBlock $wCk; $bBoth = Get-ChatqAskHooksBlock $wBoth
Check 'the hooks block for each want: the question hook alone, the checkpoint hook alone, both - and the checkpoint command holds no ${ for the plugin''s substitution' (
    @($bAsk.Keys) -join ',' -eq 'PermissionRequest' -and @($bCk.Keys) -join ',' -eq 'PostToolUse' -and @($bBoth.Keys) -join ',' -eq 'PermissionRequest,PostToolUse' -and
    $bCk.PostToolUse[0].matcher -eq '*' -and $bCk.PostToolUse[0].hooks[0].timeout -eq 60 -and -not $bCk.PostToolUse[0].hooks[0].Contains('statusMessage') -and
    $bCk.PostToolUse[0].hooks[0].command.IndexOf('${') -lt 0) "$(@($bAsk.Keys) -join ',') / $(@($bCk.Keys) -join ',') / $(@($bBoth.Keys) -join ',')"
$vAsk = Get-ChatqAskPluginVersion $wAsk; $vCk = Get-ChatqAskPluginVersion $wCk; $vBoth = Get-ChatqAskPluginVersion $wBoth
Check 'the plugin''s version follows what the hooks block says: turning the checkpoint on or off is a new version, the same want the same one' (
    $vAsk -ne $vBoth -and $vAsk -ne $vCk -and $vCk -ne $vBoth -and $vAsk -eq (Get-ChatqAskPluginVersion $wAsk) -and $vAsk -like "$($script:ChatVersion)-*") "$vAsk $vCk $vBoth"
# what Get-ChatqPluginWant makes of the config: questions on (not -Manual), -Checkpoint (Windows only)
$wCfg = Get-ChatqConfig
$wOff = Get-ChatqPluginWant $wCfg
# usage.checkpoint in config.json, set or taken out
$akCk = { param($Percent)
    $c = Get-ChatqConfig
    if (-not $c.PSObject.Properties['usage'] -or -not $c.usage) { Set-ChatqProp $c 'usage' ([pscustomobject]@{}) }
    if ($Percent) { Set-ChatqProp $c.usage 'checkpoint' $Percent } else { $c.usage.PSObject.Properties.Remove('checkpoint') }
    Save-ChatqJson $script:ChatqConfigPath $c
}
$wCfgCk = Get-ChatqConfig; & $akCk 90; $wOn = Get-ChatqPluginWant
$wManual = Get-ChatqConfig; Set-ChatqProp $wManual.ask 'manual' $true; $wManualWant = Get-ChatqPluginWant $wManual
$wCkOnly = Get-ChatqPluginWant (Get-ChatqConfig) $true $false
Check 'the want: questions off and no checkpoint is none; the checkpoint alone wants the plugin, -Manual questions do not, and an override stands in for the setting' (
    -not $wOff.Any -and -not $wOff.Ask -and $wOn.Checkpoint -and -not $wOn.Ask -and $wOn.Any -and $wManualWant.Checkpoint -and -not $wManualWant.Ask -and $wCkOnly.Ask -and -not $wCkOnly.Checkpoint) "$($wOff | ConvertTo-Json -Compress) $($wOn | ConvertTo-Json -Compress)"
# a Mac has a chatqd and the question's hook, but no approvals, checkpoint or saver, whatever is set
$wMacCfg = Get-ChatqConfig
Set-ChatqProp $wMacCfg 'permit' ([pscustomobject]@{ chats = $true })
$wWas = @($script:ChatqIsWindows, $script:ChatqNativeTarget, $env:CHATQ_CHATQD)
try {
    $env:CHATQ_CHATQD = $null
    $script:ChatqIsWindows = $false; $script:ChatqNativeTarget = 'universal-apple-darwin'
    $wMac = Get-ChatqPluginWant $wMacCfg $null $true $true
    $wMacWhy = (Get-ChatqHookEngine $wMacCfg).Why
    $script:ChatqNativeTarget = $null
    $wLinuxWhy = (Get-ChatqHookEngine $wMacCfg).Why
}
finally {
    $script:ChatqIsWindows = $wWas[0]; $script:ChatqNativeTarget = $wWas[1]
    $env:CHATQ_CHATQD = $wWas[2]
}
Check 'on a Mac the hooks may run chatqd, and no approval, checkpoint or saver hook is wanted though each is set; Linux has no chatqd' (
    -not $wMac.Permits -and -not $wMac.Checkpoint -and -not $wMac.Saver -and $wMacWhy -ne 'no native hooks for this system' -and $wLinuxWhy -eq 'no native hooks for this system') "$($wMac | ConvertTo-Json -Compress) / $wMacWhy / $wLinuxWhy"
& $akCk $null
$akCkDir = Join-Path $script:ChatqData 'checkpoint'
Remove-Item -LiteralPath $akCkDir -Recurse -Force -EA SilentlyContinue

# --- the token saver's hook, in the same plugin (docs/maintenance-spec.md 8.3 and 8.4) ----------
# data/setup/choices.json is the sandbox's own (its data/ follows the script); the plugin CLI is the
# seam above, never the real claude
if (-not $script:ChatqIsWindows) { Write-Host '  skip  the token saver''s hook: Windows only' -ForegroundColor DarkGray }
else {
    $svDir = Join-Path $script:ChatqData 'setup'
    $svFile = Join-Path $svDir 'choices.json'
    $svWas = Read-TestFile $svFile
    $svSet = { param([string]$Text) New-ChatqDir $svDir; [System.IO.File]::WriteAllText($svFile, $Text, $utf8) }
    $svWant = [ordered]@{}
    foreach ($m in 'warn', 'deny', 'off') { & $svSet ('{"format":1,"tokenSaver":"' + $m + '"}'); $svWant[$m] = [bool](Get-ChatqPluginWant).Saver }
    Remove-Item -LiteralPath $svFile -Force
    $svWant['missing'] = [bool](Get-ChatqPluginWant).Saver
    & $svSet '{"format":2,"tokenSaver":"deny"}'; $svWant['newer'] = [bool](Get-ChatqPluginWant).Saver
    & $svSet 'not json {'; $svWant['garbage'] = [bool](Get-ChatqPluginWant).Saver
    & $svSet '{"tokenSaver":"deny"}'; $svWant['noformat'] = [bool](Get-ChatqPluginWant).Saver
    & $svSet '{"format":1,"tokenSaver":"Deny"}'; $svWant['case'] = [bool](Get-ChatqPluginWant).Saver
    Check 'the want: the saver is on for warn and deny (a missing format too), off for off, a missing, unreadable or newer file and a mode of another case' (
        $svWant['warn'] -and $svWant['deny'] -and $svWant['noformat'] -and -not $svWant['off'] -and -not $svWant['missing'] -and -not $svWant['newer'] -and -not $svWant['garbage'] -and -not $svWant['case']) (($svWant.Keys | ForEach-Object { "$_=$($svWant[$_])" }) -join ' ')
    $wSv = @{ Ask = $false; Checkpoint = $false; Saver = $true; Any = $true }
    $wAll = @{ Ask = $true; Checkpoint = $true; Saver = $true; Any = $true }
    $bSv = Get-ChatqAskHooksBlock $wSv; $bAll = Get-ChatqAskHooksBlock $wAll
    $svRoot = ([string]$script:ChatRoot).Replace('\', '/').TrimEnd('/')
    $svCmd = [string]$bSv.PreToolUse[0].hooks[0].command
    Check 'the hooks block with the saver: PreToolUse for Bash and Monitor, ten seconds, no status message, the stable copy asked for this root, no ${ in the command - and after the other two when all are wanted' (
        @($bSv.Keys) -join ',' -eq 'PreToolUse' -and $bSv.PreToolUse[0].matcher -ceq 'Bash|Monitor' -and $bSv.PreToolUse[0].hooks[0].timeout -eq 10 -and
        -not $bSv.PreToolUse[0].hooks[0].Contains('statusMessage') -and $svCmd.IndexOf('${') -lt 0 -and
        $svCmd -ceq ('"' + $svRoot + '/bin/current/x86_64-pc-windows-msvc/chatq-overlay.exe" hook wait --root "' + $svRoot + '"') -and
        @($bAll.Keys) -join ',' -eq 'PermissionRequest,PostToolUse,PreToolUse' -and @($bAsk.Keys) -join ',' -eq 'PermissionRequest') "$(@($bSv.Keys) -join ',') / $svCmd / $(@($bAll.Keys) -join ',')"
    $vSv = Get-ChatqAskPluginVersion $wSv
    Check 'the plugin''s version with the saver: turning the saver on or off is a new version, the same want the same one' (
        $vSv -ne $vAsk -and $vSv -ne $vCk -and $vSv -eq (Get-ChatqAskPluginVersion $wSv) -and (Get-ChatqAskPluginVersion $wAll) -ne $vBoth) "$vSv $vAsk $vCk"
    $null = Write-ChatqAskPlugin $wSv
    $svMk = Read-ChatqJson (Join-Path $plugDir '.claude-plugin\marketplace.json')
    Check 'the plugin holding the saver alone says what it does' ($svMk.plugins[0].description -ceq 'chatq: every wait a background wait') $svMk.plugins[0].description
    Remove-Item -LiteralPath $plugDir -Recurse -Force -EA SilentlyContinue
    # chatuninstall with the saver on and the plugin in place: the plain one says it stays, -All -Preflight removes nothing
    # and, with no claude, says the plugin and how to turn it off
    & $svSet '{"format":1,"tokenSaver":"deny"}'
    $script:AkPlugins = '[]'; $script:AkMarkets = '[]'
    $null = Write-ChatqAskPlugin
    $script:AkCli.Clear()
    $svPlain = (chatuninstall -Force -ByExtension -Preflight *>&1 | Out-String -Width 300)
    $svAll = (chatuninstall -All -Force -ByExtension -Preflight *>&1 | Out-String -Width 300)
    $svAllCli = $script:AkCli.Count
    $svClaudeWas = $env:CHATQ_CLAUDE
    $env:CHATQ_CLAUDE = Join-Path $sb 'no-such-claude.exe'
    try { $svNo = (chatuninstall -All -Force -ByExtension -Preflight *>&1 | Out-String -Width 300) }
    finally { $env:CHATQ_CLAUDE = $svClaudeWas }
    if (-not $suiteCli) { Write-Host '  skip  chatuninstall with the saver on - no -Cli <exe> given' -ForegroundColor Yellow }
    else { Check 'chatuninstall with the saver on: the plain one says the saver stays, -All -Preflight runs no claude and removes nothing, and with no claude it names the plugin and Token saver Off in Settings' (
        $svPlain -like '*the token saver stays - turn it Off in Settings > Setup view to remove it*' -and $svPlain -match '(?m)^preflight ok\s*$' -and
        $svAll -match '(?m)^preflight ok\s*$' -and $svAll -notlike '*the token saver stays*' -and $svAllCli -eq 0 -and (Test-Path -LiteralPath $plugDir) -and
        $svNo -like '*the Claude Code plugin chatq-ask could not be removed (claude is not on PATH)*Token saver Off in Settings > Setup view*' -and $svNo -notmatch 'preflight ok') "$svPlain / $svAll / $svNo" }
    # chatnotify -Ask off with the saver on and the checkpoint off: the plugin stays for the saver's hook,
    # updated without the question's, never uninstalled - and the status does not say it may be left over
    # put back as the section found it
    Restore-TestFile $svFile $svWas
    $null = Uninstall-ChatqAskHook
}

# the gate in front of the launcher, in the bash Claude Code runs hooks in: the command's own lines, its
# launcher swapped for an echo - what it lets through, and what it stops
$ckBash = $null
foreach ($c in @($env:CLAUDE_CODE_GIT_BASH_PATH) + @(Get-Command git -All -CommandType Application -EA SilentlyContinue | ForEach-Object { Join-Path (Split-Path -Parent (Split-Path -Parent $_.Source)) 'bin\bash.exe' })) {
    if (-not $ckBash -and $c -and (Test-Path -LiteralPath $c -PathType Leaf)) { $ckBash = $c }
}
if (-not $script:ChatqIsWindows -or -not $ckBash) { Write-Host '  skip  the checkpoint gate in bash: no Git Bash here' -ForegroundColor DarkGray }
else {
    # the gate alone, whether or not this run has a chatqd
    $ckCmd = & { function Select-ChatqNativeBinary { param($Ver, [switch]$NoStrike) [pscustomobject]@{ Exe = $null; Why = 'not in this check' } }
        Get-ChatqCheckpointHookCommand }
    $ckTail = $ckCmd.IndexOf('exec "')
    $ckSh = Join-Path $sb 'ck-gate.sh'
    [System.IO.File]::WriteAllText($ckSh, $ckCmd.Substring(0, $ckTail) + "echo EXEC `$s `$a`n", (New-Object System.Text.UTF8Encoding $false))
    $ckSid = '11111111-2222-4333-8444-555555555555'
    $ckIn = '{"session_id":"' + $ckSid + '","transcript_path":"C:/x/' + $ckSid + '.jsonl","hook_event_name":"PostToolUse","tool_name":"Bash"}'
    $ckInSub = '{"session_id":"' + $ckSid + '","transcript_path":"C:/x","agent_id":"abc123","hook_event_name":"PostToolUse"}'
    $ckRun = { param($in) ((($in | & $ckBash ($ckSh.Replace('\', '/'))) -join '') -replace '\s+$', '') }
    $ckNow = [DateTimeOffset]::UtcNow.ToUnixTimeSeconds()
    # the gate file: "<next look, epoch seconds> <key|->" and an LF
    function Set-CkGate([int64]$Next, [string]$Key) {
        New-ChatqDir $akCkDir
        [System.IO.File]::WriteAllText((Join-Path $akCkDir 'gate'), "$Next $Key`n", (New-Object System.Text.UTF8Encoding $false))
    }
    Remove-Item -LiteralPath $akCkDir -Recurse -Force -EA SilentlyContinue
    $g1 = & $ckRun $ckIn
    Set-CkGate 0 '-'
    $g2 = & $ckRun $ckIn
    Set-CkGate ($ckNow + 300) '-'
    $g3 = & $ckRun $ckIn
    Set-CkGate ($ckNow + 300) '5h-777'
    $g4 = & $ckRun $ckIn
    $g5 = & $ckRun $ckInSub
    New-ChatqDir (Join-Path $akCkDir "told\5h-777")
    [System.IO.File]::WriteAllText((Join-Path $akCkDir "told\5h-777\$ckSid"), '')
    $g6 = & $ckRun $ckIn
    Set-CkGate 0 '5h-777'
    $g7 = & $ckRun $ckIn
    $g8 = & $ckRun $ckInSub
    [System.IO.File]::WriteAllText((Join-Path $akCkDir 'gate'), "garbage`n")
    $g9 = & $ckRun $ckIn
    Set-CkGate 0 '-'
    $g10 = & $ckRun '{"hook_event_name":"PostToolUse"}'
    # agent_id behind a big tool_input, past the 4096 characters the gate reads first: a subagent all the same
    $ckPad = '"tool_input":{"x":"' + ('a' * 6000) + '"}'
    $ckInSubLate = '{"session_id":"' + $ckSid + '","transcript_path":"C:/x",' + $ckPad + ',"agent_id":"abc123","hook_event_name":"PostToolUse"}'
    $ckInBig = '{"session_id":"' + $ckSid + '","transcript_path":"C:/x",' + $ckPad + ',"hook_event_name":"PostToolUse"}'
    Remove-Item -LiteralPath (Join-Path $akCkDir 'told') -Recurse -Force
    Set-CkGate ($ckNow + 300) '5h-777'
    $g11 = & $ckRun $ckInSubLate
    $g12 = & $ckRun $ckInBig
    Set-CkGate 0 '5h-777'
    $g13 = & $ckRun $ckInSubLate
    Check 'the bash gate: a subagent whose agent_id comes after 4096 characters is still one - stopped when armed, passed on as one when a look is due; a big input of the chat''s own starts the launcher' (
        $g11 -eq '' -and $g12 -eq "EXEC $ckSid 0" -and $g13 -eq "EXEC $ckSid 1") "$g11 | $g12 | $g13"
    # a megabyte of tool output into a gate that stops at once: no error, exit 0
    $ckBig = '{"session_id":"' + $ckSid + '","transcript_path":"C:/x","tool_response":"' + ('b' * 1000000) + '"}'
    $ckBigOut = @()
    foreach ($ckGateState in 'none', 'future') {
        Remove-Item -LiteralPath $akCkDir -Recurse -Force -EA SilentlyContinue
        if ($ckGateState -eq 'future') { Set-CkGate ($ckNow + 300) '-' }
        $ckErr = $null
        $o = try { $ckBig | & $ckBash ($ckSh.Replace('\', '/')) 2>&1 } catch { $ckErr = $_.Exception.Message }
        $ckBigOut += "$ckGateState exit $LASTEXITCODE out [$(@($o) -join '')] err [$ckErr]"
    }
    Check 'the bash gate: a megabyte of input read only in part - exit 0, nothing on stderr, whether the gate is absent or says wait' (
        @($ckBigOut | Where-Object { $_ -notmatch '^\w+ exit 0 out \[\] err \[\]$' }).Count -eq 0) ($ckBigOut -join ' / ')
    Remove-Item -LiteralPath $akCkDir -Recurse -Force -EA SilentlyContinue
    Set-CkGate 0 '-'
    Check 'the bash gate: no gate file, the next look in the future, a subagent, a chat told already - all stop at bash' ($g1 -eq '' -and $g3 -eq '' -and $g5 -eq '' -and $g6 -eq '' -and $g10 -eq '') "$g1 | $g3 | $g5 | $g6 | $g10"
    Check 'the bash gate: a look due, an armed window and a chat not told, a garbage gate - the launcher starts with the chat''s id and whether it is a subagent' (
        $g2 -eq "EXEC $ckSid 0" -and $g4 -eq "EXEC $ckSid 0" -and $g7 -eq "EXEC $ckSid 0" -and $g8 -eq "EXEC $ckSid 1" -and $g9 -eq "EXEC $ckSid 0") "$g2 | $g4 | $g7 | $g8 | $g9"
    Remove-Item -LiteralPath $ckSh -Force -EA SilentlyContinue

    # the native part before the launcher: the launcher swapped for an echo, the exe for a stand-in script
    # (no .exe in its name: Windows would load that itself)
    $ckOld = $env:CHATQ_CHATQD
    $ckNvExe = Join-Path $sb 'ck-nv-chatqd.exe'
    [System.IO.File]::WriteAllText($ckNvExe, 'not a real binary')
    try {
        $ckNvCmd = & {
            function Invoke-ChatqNativePreflight { param($Exe, $Version) $null }
            $env:CHATQ_CHATQD = $ckNvExe
            Get-ChatqCheckpointHookCommand
        }
    }
    finally { [Environment]::SetEnvironmentVariable('CHATQ_CHATQD', $ckOld) }
    $ckStand = Join-Path $sb 'ck-standin'
    $ckNoProg = Join-Path $sb 'ck-noprog.exe'
    [System.IO.File]::WriteAllBytes($ckNoProg, [byte[]](0, 1, 255, 254, 2, 128, 0, 3))
    $ckErrFile = Join-Path $sb 'ck-err.txt'
    $ckNvRun = { param($Body, $In, $Exe = $ckStand)
        if ($null -ne $Body) { [System.IO.File]::WriteAllText($ckStand, "#!/bin/sh`n$Body`n", (New-Object System.Text.UTF8Encoding $false)) }
        $text = $ckNvCmd.Substring(0, $ckNvCmd.IndexOf('exec "')).Replace((ConvertTo-ChatqBashPath $ckNvExe), (ConvertTo-ChatqBashPath $Exe))
        [System.IO.File]::WriteAllText($ckSh, "exec 2>$(ConvertTo-ChatqBashPath $ckErrFile)`n" + $text + "echo PS `$s `$a`n", (New-Object System.Text.UTF8Encoding $false))
        return (@($In | & $ckBash ($ckSh.Replace('\', '/'))) -join '|')
    }
    Set-CkGate 0 '-'
    $n1 = & $ckNvRun 'echo "NV $*"; exit 0' $ckIn
    $n2 = & $ckNvRun 'exit 64' $ckIn
    $n3 = & $ckNvRun 'echo half; exit 101' $ckIn
    $n4 = & $ckNvRun $null $ckIn (Join-Path $sb 'ck-gone')
    $n5 = & $ckNvRun $null $ckIn $ckNoProg
    $n5Err = [System.IO.File]::ReadAllText($ckErrFile)
    # longer than the 5 s the command allows; left to end, it would exit 0 and no launcher would run
    $n6 = & $ckNvRun 'exec sleep 9' $ckIn
    $n7 = & $ckNvRun 'echo "NV $*"; exit 0' $ckInSub
    $ckNvRoot = ([string]$script:ChatRoot).Replace('\', '/')
    Check 'the native part: an exe that exits 0 ends the hook, its arguments the chat''s own - a subagent''s call says so' (
        $n1 -ceq "NV checkpoint-hook --root $ckNvRoot --session $ckSid --sub 0" -and $n7 -ceq "NV checkpoint-hook --root $ckNvRoot --session $ckSid --sub 1") "$n1 / $n7"
    Check 'the native part: exit 64, a crash, a missing exe, a file that is no program - the launcher runs once, nothing on stderr' (
        $n2 -ceq "PS $ckSid 0" -and $n3 -ceq "half|PS $ckSid 0" -and $n4 -ceq "PS $ckSid 0" -and $n5 -ceq "PS $ckSid 0" -and $n5Err -eq '') "$n2 / $n3 / $n4 / $n5 / $n5Err"
    Check 'the native part: an exe that hangs is ended by timeout and the launcher runs' ($n6 -ceq "PS $ckSid 0") "$n6"
    Remove-Item -LiteralPath $ckSh, $ckStand, $ckNoProg, $ckErrFile -Force -EA SilentlyContinue
    Remove-Item -LiteralPath $akCkDir -Recurse -Force -EA SilentlyContinue
}
$script:ChatqAskCliSeam = $null

# --- approvals in your own chats, in the same plugin (native/SPEC.md 5.5.9) ----------------------
if (-not $script:ChatqIsWindows) { Write-Host '  skip  approvals in your own chats: Windows only' -ForegroundColor DarkGray }
else {
    $pcOld = $env:CHATQ_CHATQD
    $pcExe = Join-Path $sb 'chats-chatqd.exe'
    [System.IO.File]::WriteAllText($pcExe, 'not a real binary')
    $script:ChatqAskCliSeam = {
        param([string[]]$ArgList)
        $line = $ArgList -join ' '
        $script:AkCli.Add($line)
        $o = if ($line -like '*list --json') { '[]' } else { '' }
        [pscustomobject]@{ Code = 0; Out = $o }
    }
    $cfg = Get-ChatqConfig; $cfg.ask.on = $false; $cfg.ask.manual = $false; $cfg.PSObject.Properties.Remove('checkpoint'); $cfg.PSObject.Properties.Remove('permit'); Save-ChatqJson $script:ChatqConfigPath $cfg
    $cfg = Get-ChatqConfig; $cfg.ask.on = $false; $cfg.ask.manual = $false; $cfg.PSObject.Properties.Remove('checkpoint'); $cfg.PSObject.Properties.Remove('permit'); Save-ChatqJson $script:ChatqConfigPath $cfg
    try {
        $pc = & {
            function Invoke-ChatqNativePreflight { param($Exe, $Version) $null }
            $env:CHATQ_CHATQD = $pcExe
            $o = @{}
            $dfCfg = Get-ChatqConfig
            $dfCfg.PSObject.Properties.Remove('reply')   # a section before this one may have paired a phone
            $o.DfAlone = [bool](Get-ChatqPluginWant $dfCfg).Permits
            Set-ChatqProp $dfCfg 'reply' ([pscustomobject]@{ on = $true; topic = (& $akSecret 'chatq-df'); key = (& $akSecret ('A' * 43)) })
            $o.DfPaired = [bool](Get-ChatqPluginWant $dfCfg).Permits
            Set-ChatqProp $dfCfg 'permit' ([pscustomobject]@{ chats = $false })
            $o.DfOff = [bool](Get-ChatqPluginWant $dfCfg).Permits
            $off = @{ Ask = $true; Checkpoint = $false; Permits = $false; Any = $true }
            $o.SameOff = ((Get-ChatqAskHooksBlock $off | ConvertTo-Json -Depth 8) -ceq (Get-ChatqAskHooksBlock @{ Ask = $true; Checkpoint = $false; Any = $true } | ConvertTo-Json -Depth 8))
            $both = @{ Ask = $true; Checkpoint = $false; Permits = $true; Any = $true }
            $o.Both = @((Get-ChatqAskHooksBlock $both).PermissionRequest)
            $o.Manual = @((Get-ChatqAskHooksBlock $both -Manual).PermissionRequest)
            # approvals on and paired, the questions off: what the plugin holds then
            Set-ChatqProp $dfCfg 'permit' ([pscustomobject]@{ chats = $true })
            Save-ChatqJson $script:ChatqConfigPath $dfCfg
            $null = Write-ChatqAskPlugin
            $o.OnHooks = Read-ChatqJson (Join-Path $plugDir 'chatq-ask\hooks\hooks.json')
            $o.Desc = [string](Read-ChatqJson (Join-Path $plugDir 'chatq-ask\.claude-plugin\plugin.json')).description
            $null = Uninstall-ChatqAskHook
            $o
        }
    }
    finally {
        [Environment]::SetEnvironmentVariable('CHATQ_CHATQD', $pcOld)
        $script:ChatqAskCliSeam = $null
    }
    $pcSq = $pcExe.Replace('\', '/').Replace("'", "'\''")
    $pcCmd = "[ -x '$pcSq' ] && exec '$pcSq' permit-hook --root '$(([string]$script:ChatRoot).Replace('\', '/').Replace("'", "'\''"))'; exit 0"
    Check 'approvals nobody set: the plugin wants the approval hook once a phone is paired, not before, and never after an off' (
        -not $pc.DfAlone -and $pc.DfPaired -and -not $pc.DfOff) "$($pc.DfAlone) | $($pc.DfPaired) | $($pc.DfOff)"
    Check 'the hooks block: switched off it is what it was; on, the approval hook follows the question hook, and -Manual never holds it' (
        $pc.SameOff -and $pc.Both.Count -eq 2 -and $pc.Both[0].matcher -eq 'AskUserQuestion' -and $pc.Both[1].matcher -ceq '*' -and $pc.Both[1].hooks[0].timeout -eq 43260 -and
        -not $pc.Both[1].hooks[0].Contains('statusMessage') -and $pc.Both[1].hooks[0].command -ceq $pcCmd -and $pc.Manual.Count -eq 1) "$($pc.SameOff) $($pc.Both.Count) $($pc.Manual.Count) / $(if ($pc.Both.Count -gt 1) { $pc.Both[1].hooks[0].command })"
    Check 'the plugin wanted for approvals alone: written with that hook only, described as the approval hook' (
        @($pc.OnHooks.hooks.PSObject.Properties.Name) -join ',' -eq 'PermissionRequest' -and
        @($pc.OnHooks.hooks.PermissionRequest).Count -eq 1 -and $pc.OnHooks.hooks.PermissionRequest[0].matcher -ceq '*' -and $pc.Desc -ceq "chatq: approve Claude's tool calls from your phone") "$($pc.Desc)"
}

# --- put it all back ------------------------------------------------------------------------
Remove-Item -LiteralPath $akProj -Recurse -Force -EA SilentlyContinue
Remove-Item -LiteralPath (Join-Path (Join-Path $claudeHome 'projects') (Get-Slug $akProj)) -Recurse -Force -EA SilentlyContinue
Restore-TestFile $script:ChatqConfigPath $akCfgWas
Remove-Item -LiteralPath $script:ChatqReplyPath -Force -EA SilentlyContinue
$script:ChatqJoinSeam = $akWas.Join
$script:ChatqDownSeam = $akWas.Down
$script:ChatqAskCache = @{}
$script:ChatqBoardCache = $null
