# tests/sections/phone-board.ps1: dot-sourced by tests/run-tests.ps1 in its
# turn, never on its own - it uses what the runner and the sections before it set.
#
# The PC -> phone channel (src/phone-down.ps1): the wire format against
# Node's vector and zlib, the whole answer read from a transcript and a job's
# log, the down topic's POST and PUT through $script:ChatqDownSeam, the whole
# answer riding ahead of an alert's push, and a relay that keeps it. The
# phone's acts are chatqd's (native/crates), tested there. A phone is paired
# here by writing its key; no Join, ntfy or down traffic leaves. Everything
# changed is put back at the end.

Section 'phone board'
$bdCfgWas = Read-TestFile $script:ChatqConfigPath
$bdWas = @{ Join = $script:ChatqJoinSeam; Down = $script:ChatqDownSeam; Spawn = $script:ChatqSpawn; Alive = $script:ChatqAliveSeam }
$bdJobsBefore = @(Get-ChatqJobs | ForEach-Object { [string]$_.id })
$script:BdOrder = [System.Collections.Generic.List[string]]::new()
$script:BdJoins = [System.Collections.Generic.List[string]]::new()
$script:ChatqJoinSeam = { param($u) $script:BdJoins.Add($u); $script:BdOrder.Add('join'); $null }
$script:BdDown = [System.Collections.Generic.List[object]]::new()
$script:BdDownFail = $null
$script:ChatqDownSeam = {
    param($m, $u, $h, $b)
    $script:BdOrder.Add('down')
    if ($script:BdDownFail) { $e = & $script:BdDownFail $m $u; if ($e) { return $e } }
    $script:BdDown.Add([pscustomobject]@{ Method = $m; Url = $u; Headers = $h; Body = $b })
    $null
}
$script:ChatqSpawn = { $true }
Remove-Item -LiteralPath $script:ChatqReplyPath -Force -EA SilentlyContinue
# what the page does with a down message, for these checks: the MAC under the
# message's own keys, AES-CBC, raw inflate
$bdInflate = {
    param([byte[]]$Z)
    $in = [System.IO.MemoryStream]::new($Z)
    $d = [System.IO.Compression.DeflateStream]::new($in, [System.IO.Compression.CompressionMode]::Decompress)
    $out = [System.IO.MemoryStream]::new()
    try { $d.CopyTo($out) } finally { $d.Dispose() }
    , $out.ToArray()
}
$bdOpen = {
    param([string]$Body, [byte[]]$Master, [string]$Did)
    $p = $Body.Split('.')
    if ($p.Count -ne 5 -or $p[0] -cne 'chatq3d' -or $p[1] -cne $Did) { return [pscustomobject]@{ Ok = $false; Payload = $null } }
    $ks = Get-ChatqLabelKeys $Master 'chatq-down:' $Did
    $mac = ConvertTo-ChatqB64Url (Get-ChatqHmac $ks.Mac ($utf8.GetBytes(($p[0..3] -join '.'))))
    if ($mac -cne $p[4]) { return [pscustomobject]@{ Ok = $false; Payload = $null } }
    $z = Invoke-ChatqAes $ks.Enc (ConvertFrom-ChatqB64Url $p[2]) (ConvertFrom-ChatqB64Url $p[3])
    $json = $utf8.GetString((& $bdInflate $z))
    [pscustomobject]@{ Ok = $true; Payload = ($json | ConvertFrom-Json) }
}
$bdFull = { param([bool]$On) $c = Get-ChatqConfig; Set-ChatqProp $c.reply 'full' $On; Save-ChatqJson $script:ChatqConfigPath $c }
$bdQuiet = { $null = Use-ChatqReplyState { param($st) $st.composeRefusedAt = $null } }

# --- the wire format, against Node's vector and zlib ---------------------------------
# tests/fixtures/down-vector.json, made by tests/fixtures/make-down-vector.js;
# tests/board-page-check.js holds the page to the same file
$dv = [System.IO.File]::ReadAllText((Join-Path (Join-Path $here 'fixtures') 'down-vector.json'), $utf8) | ConvertFrom-Json
$dvMaster = ConvertFrom-ChatqB64Url $dv.master
$dvMsg = Protect-ChatqDownMessage -Master $dvMaster -Did $dv.did -Payload $dv.payload -Iv (ConvertFrom-ChatqB64Url $dv.iv) -Deflated (ConvertFrom-ChatqB64Url $dv.deflated)
Check 'the down vector: the topic of D and the sealed message, byte for byte as Node made them' ((Get-ChatqDownTopic $dvMaster) -ceq $dv.downTopic -and $dvMsg -ceq $dv.message) "$(Get-ChatqDownTopic $dvMaster) | $dvMsg"
$hangulText = (U '\uD55C\uAE00 answer ') * 50
$rt = @(
    (& $bdInflate (Compress-ChatqBytes $utf8.GetBytes($hangulText))),
    (& $bdInflate (Compress-ChatqBytes ([byte[]](New-Object byte[] 1048576))))
)
Check 'our own raw deflate round-trips: Hangul, 1 MB' ($utf8.GetString($rt[0]) -eq $hangulText -and $rt[1].Length -eq 1048576) "$($rt[0].Length) / $($rt[1].Length)"
# Our deflate opened by someone else's inflater: Node's zlib and, as the
# board page opens it (docs/reply.html inflateRaw), DecompressionStream
# 'deflate-raw'. The round trip above cannot tell .NET's stream from a dialect
# only .NET reads.
$ndNode = Get-Command node -CommandType Application -EA SilentlyContinue | Select-Object -First 1
if ($ndNode) {
    $ndRnd = New-Object byte[] 200000
    $ndSeed = [uint32]12345
    for ($i = 0; $i -lt $ndRnd.Length; $i++) { $ndSeed = [uint32](([uint64]$ndSeed * 1103515245 + 12345) % 2147483648); $ndRnd[$i] = [byte](($ndSeed -shr 16) -band 255) }
    $ndRep = [byte[]]::new(1048576); for ($i = 0; $i -lt $ndRep.Length; $i++) { $ndRep[$i] = [byte](65 + ($i % 7)) }
    $ndSets = [ordered]@{
        hangul = $utf8.GetBytes((U '\uD55C\uAE00 answer \uD83D\uDE00 ') * 50)
        empty  = [byte[]]@()
        repeat = $ndRep
        random = $ndRnd
    }
    $ndDir = Join-Path $sb 'inflate'
    $null = New-Item -ItemType Directory -Path $ndDir -Force
    $ndSha = [System.Security.Cryptography.SHA256]::Create()
    # Nothing at all comes out as zero bytes (no final block is written), which
    # no inflater takes as a stream; the board never seals an empty payload, so
    # that one is held to the round trip above and left out here.
    $ndList = foreach ($k in @($ndSets.Keys)) {
        $ndZ = [byte[]](Compress-ChatqBytes ([byte[]]$ndSets[$k]))
        if (-not $ndZ.Length) { $ndSets.Remove($k); continue }
        [System.IO.File]::WriteAllBytes((Join-Path $ndDir "$k.deflate"), $ndZ)
        "$k " + ([System.BitConverter]::ToString($ndSha.ComputeHash([byte[]]$ndSets[$k])) -replace '-', '').ToLowerInvariant()
    }
    $ndJs = @'
const fs = require('fs'), c = require('crypto'), dir = process.argv[2];
const sha = (b) => c.createHash('sha256').update(b).digest('hex');
(async () => {
  for (const line of process.argv.slice(3)) {
    const [k, want] = line.split(' '), raw = fs.readFileSync(dir + '/' + k + '.deflate');
    let a = 'bad', b = 'bad';
    try { a = sha(require('zlib').inflateRawSync(raw)) === want ? 'ok' : 'differs'; } catch (e) { a = 'throws'; }
    try {
      const ds = new DecompressionStream('deflate-raw'), w = ds.writable.getWriter();
      w.write(raw).catch(() => {}); w.close().catch(() => {});
      const rd = ds.readable.getReader(), ch = [];
      for (;;) { const r = await rd.read(); if (r.done) break; ch.push(Buffer.from(r.value)); }
      b = sha(Buffer.concat(ch)) === want ? 'ok' : 'differs';
    } catch (e) { b = 'throws'; }
    console.log(k + ' ' + a + ' ' + b);
  }
})();
'@
    $ndJsPath = Join-Path $ndDir 'inflate.js'
    [System.IO.File]::WriteAllText($ndJsPath, $ndJs, (New-Object System.Text.UTF8Encoding($false)))
    $ndOut = @(& $ndNode.Source $ndJsPath $ndDir @($ndList) 2>&1 | ForEach-Object { [string]$_ })
    Check 'our raw deflate opens in Node''s zlib and in DecompressionStream deflate-raw, byte for byte: Hangul and emoji, 1 MB repeated, 200 KB of noise' (($ndOut -join '|') -ceq (($ndSets.Keys | ForEach-Object { "$_ ok ok" }) -join '|')) ($ndOut -join ' | ')
}
else { Write-Host '  skip  our deflate in Node''s inflaters - no node here' -ForegroundColor Yellow }

# --- the whole answer: a transcript's last turn, a job's last run ----------------------
# by $sb: $work was taken for a screen rect in the overlay section
$bdProj = Join-Path (Join-Path $sb 'work') 'projBoard'
$null = New-Item -ItemType Directory -Path $bdProj -Force
$idBa = 'b0b0b0b0-b0b0-4b0b-8b0b-b0b0b0b0b0b0'
$idBb = 'b1b1b1b1-b1b1-4b1b-8b1b-b1b1b1b1b1b1'
$idBc = 'b2b2b2b2-b2b2-4b2b-8b2b-b2b2b2b2b2b2'
$idBr = 'b4b4b4b4-b4b4-4b4b-8b4b-b4b4b4b4b4b4'
$pBa = New-FakeChat $bdProj $idBa (U 'Parser \uD55C\uAE00 rewrite') 0.2 @('first question') -Mode 'bypassPermissions'
$pBb = New-FakeChat $bdProj $idBb 'Radar viewer' 0.3 @('look at the radar') -Mode 'default'
$pBc = New-FakeChat $bdProj $idBc 'Plugin unification' 0.4 @('unify the plugins') -CutOff -ResetsAt ([DateTimeOffset]::UtcNow.AddHours(2).ToUnixTimeSeconds())
$emoji = [char]::ConvertFromUtf32(0x1F600)
$now = (Get-Date).ToUniversalTime()
$bdRecord = {
    param([string]$Type, $Content, [switch]$Side, [switch]$Meta, [string]$Model = 'claude-opus-5')
    $o = [ordered]@{ parentUuid = $null; isSidechain = [bool]$Side; type = $Type; uuid = [guid]::NewGuid().ToString(); timestamp = $now.ToString('o'); cwd = $bdProj; sessionId = $idBa }
    if ($Meta) { $o['isMeta'] = $true }
    $o['message'] = if ($Type -eq 'user') { [ordered]@{ role = 'user'; content = $Content } } else { [ordered]@{ model = $Model; role = 'assistant'; content = $Content } }
    ($o | ConvertTo-Json -Compress -Depth 10)
}
$turnLines = @(
    (& $bdRecord 'user' 'second question')
    (& $bdRecord 'assistant' @([ordered]@{ type = 'text'; text = 'Looking.' }, [ordered]@{ type = 'tool_use'; id = 't1'; name = 'Bash'; input = [ordered]@{ command = "git status`nand more" } }))
    (& $bdRecord 'user' @([ordered]@{ type = 'tool_result'; tool_use_id = 't1'; content = 'clean' }))
    (& $bdRecord 'assistant' @([ordered]@{ type = 'text'; text = 'side work' }) -Side)
    (& $bdRecord 'assistant' @([ordered]@{ type = 'text'; text = "Done: all good $emoji" }))
    (& $bdRecord 'assistant' @([ordered]@{ type = 'text'; text = "You've hit your session limit" }) -Model '<synthetic>')
    (& $bdRecord 'user' 'Continue from where you left off.' -Meta)
)
[System.IO.File]::AppendAllText($pBa, ($turnLines -join "`n") + "`n", $utf8)
$tt = Get-ChatqTurnText $pBa
$ttShape = @($tt.Parts | ForEach-Object { "$($_.t):$($_.s)" }) -join ' | '
Check 'the last turn: back to the last real prompt - not a tool result, not Claude Code''s own - in order, a tool as one line, a side chat left out, the limit a note' (
    $ttShape -eq "text:Looking. | tool:Bash git status | text:Done: all good $emoji | note:You've hit your session limit" -and $tt.Cut -eq 0 -and $tt.At) $ttShape
$sel = Select-ChatqPartsTail @([ordered]@{ t = 'text'; s = 'old part' }, [ordered]@{ t = 'text'; s = "ab$($emoji)cd" }) 3
Check 'over -Max the front goes: whole parts first, then the first kept cut - never between an emoji''s halves' (@($sel.Parts).Count -eq 1 -and $sel.Parts[0].s -eq 'cd' -and $sel.Cut -eq 12) "$(@($sel.Parts | ForEach-Object { $_.s }) -join '|') cut $($sel.Cut)"
$ttCut = Get-ChatqTurnText $pBa -Max 40
Check 'Get-ChatqTurnText -Max: the end kept, Cut how much went' ($ttCut.Cut -gt 0 -and @($ttCut.Parts)[-1].t -eq 'note' -and ((@($ttCut.Parts | ForEach-Object { $_.s }) -join '').Length) -le 40) "cut $($ttCut.Cut)"
$bdJobLog = { param($j, [string[]]$Lines) New-ChatqDir $script:ChatqLogDir; [System.IO.File]::WriteAllText((Join-Path $script:ChatqLogDir "$($j.id).jsonl"), ($Lines -join "`n") + "`n", $utf8) }
$jl = [pscustomobject]@{ id = 'bdlogjob1'; provider = 'claude'; path = $pBa; sessionId = $idBa; endedAt = $now.ToString('o') }
& $bdJobLog $jl @(
    '{"type":"system","subtype":"init","session_id":"s","model":"m","permissionMode":"default"}'
    '{"type":"assistant","message":{"content":[{"type":"text","text":"run one"}]}}'
    '{"type":"result","subtype":"success","num_turns":1}'
    '{"type":"system","subtype":"init","session_id":"s","model":"m","permissionMode":"default"}'
    '{"type":"assistant","message":{"content":[{"type":"text","text":"run two"},{"type":"tool_use","name":"Read","input":{"file_path":"C:\\x.txt"}}]}}'
    '{"type":"result","subtype":"success","num_turns":1}'
)
$jc = [pscustomobject]@{ id = 'bdlogjob2'; provider = 'codex'; path = $null; sessionId = 'c0dec0de'; endedAt = $now.ToString('o') }
& $bdJobLog $jc @('{"type":"item.completed","item":{"type":"agent_message","text":"codex says"}}', '{"type":"item.completed","item":{"type":"command_execution","command":"ls -la"}}')
$jt = Get-ChatqJobTurnText $jl
$jtc = Get-ChatqJobTurnText $jc
Check 'a job''s last run from its own log: after its last init only; Codex''s lines as well' ((@($jt.Parts | ForEach-Object { "$($_.t):$($_.s)" }) -join '|') -eq 'text:run two|tool:Read C:\x.txt' -and
    (@($jtc.Parts | ForEach-Object { "$($_.t):$($_.s)" }) -join '|') -eq 'text:codex says|tool:ls -la') "$(@($jt.Parts | ForEach-Object { $_.s }) -join '|') / $(@($jtc.Parts | ForEach-Object { $_.s }) -join '|')"
Remove-Item -LiteralPath (Join-Path $script:ChatqLogDir 'bdlogjob1.jsonl'), (Join-Path $script:ChatqLogDir 'bdlogjob2.jsonl') -Force -EA SilentlyContinue
# a long run: its start 9 MB of tool output back, a reply longer than the
# reader's 40 KB piece, a line over 1 MB, one ended \r\n
$jb = [pscustomobject]@{ id = 'bdlogjob3'; provider = 'claude'; path = $null; sessionId = 'b16b16'; endedAt = $now.ToString('o') }
$bdOut = 'x' * 900000
$bdWide = 'w' * 50000
& $bdJobLog $jb @(
    '{"type":"system","subtype":"init","session_id":"s","model":"m","permissionMode":"default"}'
    '{"type":"assistant","message":{"content":[{"type":"text","text":"begun"}]}}'
    foreach ($i in 1..10) { '{"type":"user","message":{"content":[{"type":"tool_result","content":"' + $bdOut + '"}]}}' }
    '{"type":"assistant","message":{"content":[{"type":"text","text":"' + ('y' * 1100000) + '"}]}}'
    '{"type":"assistant","message":{"content":[{"type":"text","text":"' + $bdWide + '"}]}}' + "`r"
    '{"type":"assistant","message":{"content":[{"type":"text","text":"ended"}]}}'
)
$jbt = Get-ChatqJobTurnText $jb -Max 100000
$jbLen = (Get-Item -LiteralPath (Join-Path $script:ChatqLogDir 'bdlogjob3.jsonl')).Length
Check 'a long run''s last turn from its start, past its log''s last 8 MB: the tool output and a line over 1 MB passed over, a reply longer than a piece kept whole' (
    $jbLen -gt 9MB -and (@($jbt.Parts | ForEach-Object { $_.s }) -join '|') -eq "begun|$bdWide|ended" -and $jbt.Cut -eq 0) "$([math]::Round($jbLen / 1MB, 1)) MB: $(@($jbt.Parts | ForEach-Object { if ($_.s.Length -gt 20) { "$($_.s.Length) chars" } else { $_.s } }) -join '|')"
Remove-Item -LiteralPath (Join-Path $script:ChatqLogDir 'bdlogjob3.jsonl') -Force -EA SilentlyContinue

# --- a phone, paired by its key ------------------------------------------------------
$bdD = New-ChatqRandomBytes 32
$bdKey = ConvertTo-ChatqB64Url $bdD
$cfg = Get-ChatqConfig
# under a cap of acceptEdits, so the board's caps show: there is none by
# default (keep, tests/sections/phone.ps1)
Set-ChatqProp $cfg 'reply' ([pscustomobject]@{ on = $true; topic = [pscustomobject]@{ value = 'chatq-boardtopicboardtopicboar'; protected = $false }; key = [pscustomobject]@{ value = $bdKey; protected = $false }; phone = 'Board phone'; pairedAt = (Get-ChatqStamp)
        maxMode = 'acceptEdits' })
foreach ($k in 'ntfy') { if ($cfg.PSObject.Properties[$k]) { $cfg.PSObject.Properties.Remove($k) } }
Set-ChatqProp $cfg 'join' ([pscustomobject]@{ apiKey = [pscustomobject]@{ value = '0123456789abcdef0123456789abcdef'; protected = $false }; device = 'group.phone' })
Save-ChatqJson $script:ChatqConfigPath $cfg
$bdRc = Get-ChatqReplyConfig
$bdTopic = Get-ChatqDownTopic $bdD
Check 'paired: whole answers on, the board on, a new chat in default, listening while an alert is out, 150 a day - and the down topic of the phone''s key' ($bdRc.Links -and $bdRc.Full -and
    $bdRc.Compose -and $bdRc.NewMode -eq 'default' -and $bdRc.Listen -eq 'alerts' -and $bdRc.DownPerDay -eq 150 -and $bdRc.FullMax -eq 30000 -and $bdRc.DownTopic -ceq $bdTopic -and
    $bdTopic -cmatch '^chatq-[a-z2-7]{24}$') "$($bdRc.DownTopic)"

# --- the down topic: inline, an attachment, and cut to fit --------------------------------
$script:BdDown.Clear()
$r1 = Send-ChatqDown $bdRc 'abcdefghij' ([ordered]@{ v = 3; kind = 'ack'; ref = 'abcdefghij'; ok = $true; say = 'fine' })
$d1 = $script:BdDown[0]
Check 'a short one: a POST to the down topic, text/plain, titled with its did, kept from Google, priority 1' ($r1.Ok -and -not $r1.Attached -and $d1.Method -eq 'POST' -and
    $d1.Url -eq "https://ntfy.sh/$bdTopic" -and $d1.Headers['X-Title'] -eq 'abcdefghij' -and $d1.Headers['X-Firebase'] -eq 'no' -and $d1.Headers['X-Priority'] -eq '1' -and
    (& $bdOpen $d1.Body $bdD 'abcdefghij').Payload.say -eq 'fine') "$($d1.Method) $($d1.Url)"
$bigText = [Convert]::ToBase64String((New-ChatqRandomBytes 20000))
$bigBody = { [ordered]@{ v = 3; kind = 'reply'; ref = 'bcdefghijk'; ts = 1; event = 'done'; title = 't'; at = $null; cut = 0; parts = @([ordered]@{ t = 'text'; s = 'the start' }, [ordered]@{ t = 'text'; s = $bigText }, [ordered]@{ t = 'text'; s = 'the conclusion' }) } }
$script:BdDown.Clear()
$r2 = Send-ChatqDown $bdRc 'bcdefghijk' (& $bigBody)
$d2 = $script:BdDown[0]
Check 'a long one: one PUT, an attachment named <did>.txt, the whole of it' ($r2.Ok -and $r2.Attached -and $d2.Method -eq 'PUT' -and $d2.Headers['X-Filename'] -eq 'bcdefghijk.txt' -and
    $d2.Headers['X-Title'] -eq 'bcdefghijk' -and (& $bdOpen $d2.Body $bdD 'bcdefghijk').Payload.parts[1].s -eq $bigText) "$($d2.Method) $($d2.Body.Length)"
$script:BdDownFail = { param($m) if ($m -eq 'PUT') { 'HTTP 413 Payload Too Large' } }
$script:BdDown.Clear()
$b3 = & $bigBody
$b3['ref'] = 'cdefghijkl'
$r3 = Send-ChatqDown $bdRc 'cdefghijkl' $b3
$script:BdDownFail = $null
$d3 = @($script:BdDown)[0]
$u3 = if ($d3) { & $bdOpen $d3.Body $bdD 'cdefghijkl' } else { $null }
$o3 = if ($u3) { $u3.Payload } else { $null }
Check 'a server that refuses the attachment: cut from the front until it fits inline, and cut says how much' ($r3.Ok -and $d3.Method -eq 'POST' -and $d3.Body.Length -le 3900 -and
    [int]$o3.cut -gt 0 -and @($o3.parts)[-1].s -eq 'the conclusion') "$($d3.Method) $($d3.Body.Length) cut $($o3.cut) $($u3.Stage) $($u3.Error) $($r3 | ConvertTo-Json -Compress)"
$script:BdDownFail = { param($m) if ($m -eq 'PUT') { 'HTTP 400 attachments not allowed' } }
$script:BdDown.Clear()
$rows60 = @(1..60 | ForEach-Object { [ordered]@{ h = 'abcdef'; t = [Convert]::ToBase64String((New-ChatqRandomBytes 60)); f = 'x' } })
$r4 = Send-ChatqDown $bdRc 'defghijklm' ([ordered]@{ v = 3; kind = 'board'; ref = 'defghijklm'; open = @(); recent = $rows60; more = 0 })
$script:BdDownFail = $null
$d4 = @($script:BdDown)[0]
$o4 = if ($d4) { (& $bdOpen $d4.Body $bdD 'defghijklm').Payload } else { $null }
Check 'a board too long, and no attachment taken: its recent rows halved until it fits, "more" counting them' ($r4.Ok -and -not $r4.Attached -and $d4.Body.Length -le 3900 -and
    [int]$o4.more -gt 0 -and @($o4.recent).Count + [int]$o4.more -eq 60) "attached $($r4.Attached) more $($o4.more) $($r4.Error)"

# --- the whole answer with an alert --------------------------------------------------
$env:CHATQ_WATCHER = '1'
$rowA = Get-ChatqRowById -Id $idBa -Provider claude
$jobA = (New-ChatqJob -Row $rowA -Prompt 'do it' -Kind prompt).Job
Complete-ChatqJob $jobA 'done' ([pscustomobject]@{ kind = 'done'; reason = 'finished' }) 'finished'
$bdLastJoin = { Get-JoinPush $script:BdJoins[$script:BdJoins.Count - 1] }
$script:BdOrder.Clear(); $script:BdDown.Clear()
$t0 = [DateTimeOffset]::UtcNow.ToUnixTimeSeconds()
$sentA = Send-ChatqAlert 'done' 'finished' 1 -Job $jobA
$jA = & $bdLastJoin
$dA = $script:BdDown[0]
$oA = if ($dA) { (& $bdOpen $dA.Body $bdD $jA.F['a']).Payload } else { $null }
Check 'a done alert: the whole answer to the down topic first, then the push, whose link says f=1 and o= its time' ($sentA -and ($script:BdOrder -join ',') -eq 'down,join' -and
    $jA.F['f'] -eq '1' -and [int64]$jA.F['o'] -ge $t0 -and $oA.kind -eq 'reply' -and $oA.event -eq 'done' -and $oA.ref -eq $jA.F['a'] -and $dA.Headers['X-Title'] -eq $jA.F['a'] -and
    (@($oA.parts | ForEach-Object { $_.s }) -join '|') -like '*Done: all good*') "$($script:BdOrder -join ',') / $($jA.Q['url'])"
$script:BdDownFail = { param($m) 'offline' }
$script:BdOrder.Clear()
$sentB = Send-ChatqAlert 'failed' 'broke' 2 -Job $jobA
$script:BdDownFail = $null
$jB = & $bdLastJoin
Check 'the down topic failing: no f=1, and the push goes all the same' ($sentB -and ($script:BdOrder -join ',') -eq 'down,join' -and -not $jB.F.ContainsKey('f') -and -not $jB.F.ContainsKey('o')) "$($jB.Q['url'])"
$script:BdDown.Clear()
$sentC = Send-ChatqAlert 'started' 'going' 0 -Job $jobA
Check 'a started alert: no whole answer' ($sentC -and $script:BdDown.Count -eq 0 -and -not (& $bdLastJoin).F.ContainsKey('f')) ''
& $bdFull $false
$script:BdDown.Clear()
$sentD = Send-ChatqAlert 'done' 'finished' 1 -Job $jobA
& $bdFull $true
Check 'reply.full off: no whole answer goes; on again' ($sentD -and $script:BdDown.Count -eq 0 -and (Get-ChatqReplyConfig).Full) ''
$cfg = Get-ChatqConfig; Set-ChatqProp $cfg.reply 'downPerDay' 1; Save-ChatqJson $script:ChatqConfigPath $cfg
$null = Use-ChatqReplyState { param($st) $st.down = @{ day = (Get-Date).ToString('yyyy-MM-dd', [System.Globalization.CultureInfo]::InvariantCulture); full = 0; other = 0 } }
$script:BdDown.Clear()
$null = Send-ChatqAlert 'done' 'one' 1 -Job $jobA
$null = Send-ChatqAlert 'done' 'two' 1 -Job $jobA
$afterTwo = $script:BdDown.Count
$null = Use-ChatqReplyState { param($st) $st.down.day = '2000-01-01' }
$null = Send-ChatqAlert 'done' 'three' 1 -Job $jobA
Check 'reply.downPerDay reached: no more whole answers today - and a new day counts afresh' ($afterTwo -eq 1 -and $script:BdDown.Count -eq 2 -and
    (Get-ChatqReplyState).down.full -eq 1 -and (Get-ChatqReplyState).down.day -ne '2000-01-01') "$afterTwo then $($script:BdDown.Count)"
$cfg = Get-ChatqConfig; $cfg.reply.PSObject.Properties.Remove('downPerDay'); Save-ChatqJson $script:ChatqConfigPath $cfg
$bdRc = Get-ChatqReplyConfig

# --- a chat the phone made keeps its neutral title -------------------------------------
$jHeld = (New-ChatqJob -Kind new -Cwd $bdProj -Prompt 'rotate the prod keys' -Title 'phone chat 10:00' -Set @{ titleHeld = $true }).Job
# the run made the chat, with no title of Claude's yet: as its row has it,
# the prompt's first line is the chat's title
$pHeld = New-FakeChat $jHeld.cwd $jHeld.sessionId '' 0.01 @('rotate the prod keys')
Set-ChatqProp $jHeld 'path' $pHeld
$rowH0 = Get-ChatqRowById $jHeld.sessionId -Path $pHeld
$jH2 = (New-ChatqJob -Row $rowH0 -Prompt 'and the staging ones' -Kind prompt).Job
Check 'until then: the job keeps it, and a later job into that chat takes it too, not the row''s first line' ($jHeld.title -like 'phone chat *' -and
    $rowH0.Titled -eq 'first message' -and $jH2.title -eq $jHeld.title -and $jH2.titleHeld -eq $true) "$($rowH0.Titled) $($jH2.title)"
# chatqrm -Finished or the console's Remove takes every job of the chat: its
# mark in data/held-titles.json keeps the title, for a job and a live alert
foreach ($x in $jHeld, $jH2) { $null = Remove-ChatqJob (Find-ChatqJob $x.id) 'test' }
$jH2b = (New-ChatqJob -Row $rowH0 -Prompt 'and the test ones' -Kind prompt).Job
$liveH = Get-ChatqHeldTitle ([pscustomobject]@{ Provider = 'claude'; Id = $jHeld.sessionId; Titled = $null })
Check 'with its jobs all removed, a later job and a live alert still go by the neutral title, not the prompt' (@(Get-ChatqJobs | Where-Object { $_.sessionId -eq $jHeld.sessionId -and $_.id -ne $jH2b.id }).Count -eq 0 -and
    $jH2b.title -eq $jHeld.title -and $jH2b.titleHeld -eq $true -and $liveH -eq $jHeld.title) "$($jH2b.title) $($jH2b.titleHeld) / $liveH"
[System.IO.File]::AppendAllText($pHeld, (([ordered]@{ type = 'ai-title'; aiTitle = 'Key rotation'; sessionId = $jHeld.sessionId } | ConvertTo-Json -Compress) + "`n"), $utf8)
$rowH1 = Get-ChatqRowById $jHeld.sessionId -Path $pHeld
$jH3 = (New-ChatqJob -Row $rowH1 -Prompt 'and the dev ones' -Kind prompt).Job
Check 'once Claude titles the chat, a job made after takes the chat''s title and holds none' ($jH3.title -eq 'Key rotation' -and -not (Get-ChatField $jH3 'titleHeld')) "$($jH3.title)"
foreach ($x in $jH2b, $jH3) { $null = Remove-ChatqJob (Find-ChatqJob $x.id) 'test' }
Remove-Item -LiteralPath $pHeld -Force
# --- a job's id is its own ----------------------------------------------------------------
$rowB = Get-ChatqRowById -Id $idBb -Provider claude
# a job queued for the same chat in the same second is that id with -2: a
# handle to the first, once it is gone, must never reach the second
$jSib = (New-ChatqJob -Row $rowB -Prompt 'the sibling' -Kind prompt).Job
$sibBase = [string]$jSib.id
Remove-Item -LiteralPath (Join-Path $script:ChatqQueueDir "$sibBase.json") -Force
$jSib.id = "$sibBase-2"
Save-ChatqJob $jSib
$fjs = @([pscustomobject]@{ id = '20260927-101500-ab12-2'; seq = 13 })
Check 'a stored id is only ever its own job: gone, its same-second sibling (-2) is not found in its place; a typed prefix still finds one' (
    $null -eq (Find-ChatqJob $sibBase -Exact) -and (Find-ChatqJob $jSib.id -Exact).state -eq 'queued' -and
    $null -eq (Find-ChatqJob '20260927-101500-ab12' $fjs) -and $null -eq (Find-ChatqJob '20260927-101500-ab12' $fjs -Exact) -and
    (Find-ChatqJob '20260927-1015' $fjs).seq -eq 13 -and (Find-ChatqJob '20260927-101500-ab12-2' $fjs -Exact).seq -eq 13) "$($jSib.id)"
$null = Remove-ChatqJob (Find-ChatqJob $jSib.id -Exact) 'test'

# --- an open chat's mode ------------------------------------------------------------------
$idBo = '7a7a7a7a-7a7a-47a7-87a7-7a7a7a7a7a7a'
$pBo = New-FakeChat $bdProj $idBo 'Mode chat' 0.1 @('begin') -Mode 'acceptEdits' -PadBytes 70000
$boCtx = New-ChatOverlayContext
$boSess = [pscustomobject]@{ SessionId = $idBo; Cwd = $bdProj; Status = 'idle'; Pid = 4848 }
Update-ChatOverlayText $boCtx $boSess
$boM1 = $boCtx.Text[$idBo].Mode
[System.IO.File]::AppendAllText($pBo, (([ordered]@{ parentUuid = $null; isSidechain = $false; type = 'assistant'; uuid = [guid]::NewGuid().ToString(); timestamp = (Get-Date).ToUniversalTime().ToString('o')
                message = [ordered]@{ role = 'assistant'; content = @([ordered]@{ type = 'text'; text = 'more' }) }; cwd = $bdProj; sessionId = $idBo }) | ConvertTo-Json -Compress -Depth 6) + "`n", $utf8)
Update-ChatOverlayText $boCtx $boSess
$boM2 = $boCtx.Text[$idBo].Mode
[System.IO.File]::AppendAllText($pBo, (([ordered]@{ parentUuid = $null; isSidechain = $false; type = 'user'; message = [ordered]@{ role = 'user'; content = 'into plan' }
                uuid = [guid]::NewGuid().ToString(); timestamp = (Get-Date).ToUniversalTime().ToString('o'); permissionMode = 'plan'; cwd = $bdProj; sessionId = $idBo }) | ConvertTo-Json -Compress -Depth 6) + "`n", $utf8)
Update-ChatOverlayText $boCtx $boSess
$boM3 = $boCtx.Text[$idBo].Mode
$boRow = @(Get-ChatOverlayRows -Sessions @($boSess) -Texts $boCtx.Text -Now (Get-Date))[0]
Check 'an open chat''s mode: read with its title, kept while the transcript grows by records naming none, the newest a prompt names, on its overlay row' (
    $boM1 -eq 'acceptEdits' -and $boM2 -eq 'acceptEdits' -and $boM3 -eq 'plan' -and $boRow.mode -eq 'plan') "$boM1 $boM2 $boM3 / $($boRow.mode)"
Remove-Item -LiteralPath $pBo -Force -EA SilentlyContinue
# a turn mid-way when the overlay starts: over 256 KB of tool output since
# the prompt, and the last-prompt record near the end - the first block has
# the prompt and the title but no mode, and the read goes on for it; the
# other readers stop at the prompt and title as ever
$idBl = '7b7b7b7b-7b7b-47b7-87b7-7b7b7b7b7b7b'
$pBl = New-FakeChat $bdProj $idBl 'Long turn' 0.1 @('build it all') -Mode 'plan' -PadBytes 300000
[System.IO.File]::AppendAllText($pBl, (([ordered]@{ type = 'last-prompt'; lastPrompt = 'build it all'; sessionId = $idBl } | ConvertTo-Json -Compress) + "`n"), $utf8)
$blPlain = Find-ChatTailRecords $pBl
$blCtx = New-ChatOverlayContext
Update-ChatOverlayText $blCtx ([pscustomobject]@{ SessionId = $idBl; Cwd = $bdProj; Status = 'busy'; Pid = 4849 })
$blT = $blCtx.Text[$idBl]
Check 'an open chat''s mode on the first read past 256 KB of tool output after its prompt; a read not asking for it stops at prompt and title' (
    $blT.Mode -eq 'plan' -and $blT.Prompt -eq 'build it all' -and $blPlain.Prompt -eq 'build it all' -and -not $blPlain.Mode -and $blPlain.Scanned -le 262144) (
    "$($blT.Mode) $($blT.Prompt) / $($blPlain.Mode) $($blPlain.Scanned)")
Remove-Item -LiteralPath $pBl -Force -EA SilentlyContinue
& $bdQuiet

# --- a link made again as the whole answer goes -------------------------------------------
$liveJob = [pscustomobject]@{ id = $null; seq = $null; sessionId = $idBa; provider = 'claude'; title = 'Parser'; path = $pBa; cwd = $bdProj; home = $claudeHome; state = 'live'; live = $true }
# the link made again as the whole answer goes (Update-ChatqReplyFull) keeps
# what the first one carried: a soon usage alert's w=1, a permission card's r=
$raU = New-ChatqReplyAlert -Event 'usage' -Job $null -Rc $bdRc -UsageKind soon
Update-ChatqReplyFull $bdRc $raU 'usage' $null
$raP = New-ChatqReplyAlert -Event 'permission' -Job $liveJob -Rc $bdRc -Card '{"v":1,"t":"Bash","w":"git push","u":1,"h":"AAAAAAAAAAAAAAAAAAAAAA"}'
$cardWas = [regex]::Match([string]$raP.Link, '[#&]r=([^&]+)').Groups[1].Value
Update-ChatqReplyFull $bdRc $raP 'permission' $liveJob
Check 'a link made again after the whole answer keeps a soon alert''s w=1 and a permission card''s r=, and adds neither to the other' (
    [string]$raU.Link -match '[#&]w=1(&|$)' -and [string]$raU.Link -notmatch '[#&]r=' -and $cardWas -like 'chatq1c.*' -and
    [string]$raP.Link -match ('[#&]r=' + [regex]::Escape($cardWas) + '(&|$)') -and [string]$raP.Link -notmatch '[#&]w=') "$($raU.Link) | $($raP.Link)"
# --- listening all the time, the state's pruning ------------------------------------------
$bdListen = { param([string]$How) $c = Get-ChatqConfig; Set-ChatqProp $c.reply 'listen' $How; Save-ChatqJson $script:ChatqConfigPath $c }
$null = Use-ChatqReplyState { param($st) $st.openUntil = $null; $st.hotUntil = $null; $st.standing = $false }
$openBefore = Test-ChatqReplyOpen
& $bdListen 'always'
$started = Start-ChatqReplyStanding
Check 'reply.listen always: with no alert out, a start marks it standing and the watcher is to listen' (-not $openBefore -and $started -and (Test-ChatqReplyOpen) -and
    (Get-ChatqReplyState).standing -eq $true) "$openBefore $started"
$cfgNoKey = Get-ChatqConfig
$cfgNoKey.reply.PSObject.Properties.Remove('key')
Check 'listening all the time with no phone paired: it listens for nothing' ((Test-ChatqReplyOpen) -and -not (Test-ChatqReplyOpen $cfgNoKey)) ''
& $bdListen 'alerts'
Check 'reply.listen alerts: only while an alert is out again' (-not (Test-ChatqReplyOpen) -and (Get-ChatqReplyConfig).Listen -eq 'alerts') ''
$null = Use-ChatqReplyState {
    param($st)
    $st.picks['aaaaaa'] = @{ kind = 'chat'; sessionId = 'x'; at = (Get-ChatqStamp); expires = (Get-Date).AddMinutes(-5).ToUniversalTime().ToString('o') }
    $st.compose = @(@{ at = (Get-Date).AddHours(-2).ToUniversalTime().ToString('o'); act = 'send' }, @{ at = (Get-ChatqStamp); act = 'board' })
}
$stP = Get-ChatqReplyState
Check 'a save prunes picks past their expiry and acts older than the hour they count in' (-not $stP.picks.ContainsKey('aaaaaa') -and @($stP.compose).Count -eq 1) "$(@($stP.compose).Count)"
$rawWas = [System.IO.File]::ReadAllText($script:ChatqReplyPath, $utf8)
[System.IO.File]::WriteAllText($script:ChatqReplyPath, "{`"picks`": [not json", $utf8)
$threw = $false
try { $null = Get-ChatqReplyState } catch { $threw = $true }
[System.IO.File]::WriteAllText($script:ChatqReplyPath, $rawWas, $utf8)
Check 'and a file that cannot be read still throws rather than read as empty' $threw ''
# --- hand-written settings ----------------------------------------------------------------
$tnSet = { param([string]$Name) $c = Get-ChatqConfig; Set-ChatqProp $c.reply 'tunnel' $Name; Save-ChatqJson $script:ChatqConfigPath $c; (Get-ChatqReplyConfig).Tunnel }
$tnGood = & $tnSet 'my-pc_2'
$tnHand = & $tnSet 'evil/../x'
$tnHandNl = & $tnSet "pc`n"
Check 'a tunnel name in config.json that is not one, or one with a newline after it, reads as none' ($tnGood -ceq 'my-pc_2' -and $tnHand -ceq '' -and $tnHandNl -ceq '') "$tnGood|$tnHand|$tnHandNl"
$tnC = Get-ChatqConfig; $tnC.reply.PSObject.Properties.Remove('tunnel'); Save-ChatqJson $script:ChatqConfigPath $tnC
$kpC = Get-ChatqConfig; $kpC.reply.PSObject.Properties.Remove('maxMode'); Save-ChatqJson $script:ChatqConfigPath $kpC
Check 'no cap set: the phone''s cap reads keep' ((Get-ChatqReplyConfig).MaxMode -eq 'keep') ''
$kpC = Get-ChatqConfig; Set-ChatqProp $kpC.reply 'maxMode' 'acceptEdits'; Save-ChatqJson $script:ChatqConfigPath $kpC

# --- the last turn of a transcript: where it began, the three providers ---------------------
# offsets are bytes: the fixtures first line has Hangul in it
$erDir = Join-Path $sb 'earlier'
$null = New-Item -ItemType Directory -Path $erDir -Force
$erTs = '2026-11-02T04:02:00.000Z'
$erHm = [DateTimeOffset]::Parse($erTs, [System.Globalization.CultureInfo]::InvariantCulture).LocalDateTime.ToString('HH:mm', [System.Globalization.CultureInfo]::InvariantCulture)
$erDot = [string][char]0xB7
$erUser = {
    param($Content, [switch]$Meta, [switch]$Summary)
    $o = [ordered]@{ parentUuid = $null; isSidechain = $false; type = 'user' }
    if ($Meta) { $o['isMeta'] = $true }
    if ($Summary) { $o['isCompactSummary'] = $true }
    $o['message'] = [ordered]@{ role = 'user'; content = $Content }
    $o['uuid'] = [guid]::NewGuid().ToString(); $o['timestamp'] = $erTs
    ConvertTo-NodeJson $o 10
}
$erAsst = {
    param($Blocks, [string]$Model = 'claude-opus-5')
    $o = [ordered]@{ parentUuid = $null; isSidechain = $false; type = 'assistant'; message = [ordered]@{ model = $Model; role = 'assistant'; content = @($Blocks) }; uuid = [guid]::NewGuid().ToString(); timestamp = $erTs }
    ConvertTo-NodeJson $o 10
}
$erText = { param([string]$S) & $erAsst @([ordered]@{ type = 'text'; text = $S }) }
$erBound = {
    param($Content, [string]$Trigger)
    $o = [ordered]@{ parentUuid = $null; isSidechain = $false; type = 'system'; subtype = 'compact_boundary' }
    if ($null -ne $Content) { $o['content'] = $Content }
    $o['compactMetadata'] = [ordered]@{ trigger = $Trigger; preTokens = 1000 }
    $o['uuid'] = [guid]::NewGuid().ToString(); $o['timestamp'] = $erTs
    ConvertTo-NodeJson $o 10
}
$erResult = { & $erUser @([ordered]@{ type = 'tool_result'; tool_use_id = 't1'; content = 'ok' }) }
$erWrite = {
    # the lines as a file, and where each one starts: bytes, by the encoder's own count
    param([string]$Path, [string[]]$Lines)
    $off = [System.Collections.Generic.List[int64]]::new()
    $pos = [int64]0
    foreach ($l in $Lines) { $off.Add($pos); $pos += $utf8.GetByteCount($l) + 1 }
    [System.IO.File]::WriteAllText($Path, ($Lines -join "`n") + "`n", $utf8)
    , $off.ToArray()
}
$erShape = { param($p) (@($p.Parts | ForEach-Object { "$($_.t):$($_.s)" }) -join '|') }
$erFile = Join-Path $erDir 'fixture.jsonl'
$erHan = U '\uD55C\uAE00'
$erOff = & $erWrite $erFile @(
    (& $erUser "first question $erHan")
    (& $erText 'Looking around.')
    (& $erAsst @([ordered]@{ type = 'tool_use'; id = 't1'; name = 'Bash'; input = [ordered]@{ command = 'ls -la' } }))
    (& $erBound 'Conversation compacted' 'auto')
    ('{"type":"attachment","attachment":{"type":"file","filename":"a.txt"},"timestamp":"' + $erTs + '"}')
    (& $erUser 'This session is being continued from a previous conversation that ran out of context.' -Summary)
    (& $erText 'After the first compaction.')
    (& $erUser "<command-name>/compact</command-name>`n            <command-message>compact</command-message>`n            <command-args></command-args>")
    (& $erUser '<local-command-caveat>Caveat: the messages below were generated by the user while running local commands.</local-command-caveat>' -Meta)
    (& $erUser '<local-command-stdout>Compacted</local-command-stdout>')
    (& $erBound 'Context cleared by you' 'manual')
    (& $erUser 'This session is being continued from a previous conversation, the second time.' -Summary)
    (& $erUser 'last question')
    (& $erText 'The last answer.')
)
$erLen = (Get-Item -LiteralPath $erFile).Length
$erTt = Get-ChatqTurnText $erFile -From
Check 'Get-ChatqTurnText -From: where the last turn began - the byte before it is a newline and the line there is the prompt, counted in bytes (Hangul above it) - and the result is as it was without the switch' (
    $erTt.From -eq $erOff[12] -and $erTt.From -gt 0 -and (& $erShape $erTt) -eq 'text:The last answer.' -and $erTt.Cut -eq 0 -and
    ((Get-ChatqTurnText $erFile).PSObject.Properties.Name -join ',') -eq 'Parts,Cut,At') "from $($erTt.From) want $($erOff[12])"
$erTc = Get-ChatqTurnText $erFile -Max 10 -From
Check 'Get-ChatqTurnText -From, the front cut: the first kept part''s line, not the prompt''s' ($erTc.Cut -eq 6 -and $erTc.From -eq $erOff[13]) "cut $($erTc.Cut) from $($erTc.From) want $($erOff[13])"
$erNoP = Join-Path $erDir 'noprompt.jsonl'
$erNoPOff = & $erWrite $erNoP @((& $erText 'one'), (& $erText 'two'))
$erTn = Get-ChatqTurnText $erNoP -From
Check 'Get-ChatqTurnText -From, no prompt in a file read whole: the first line, 0' ((& $erShape $erTn) -eq 'text:one|text:two' -and $erTn.From -eq 0) "from $($erTn.From)"
$erSumFile = Join-Path $erDir 'midturn.jsonl'
$erSumOff = & $erWrite $erSumFile @(
    (& $erUser 'real prompt')
    (& $erText 'before the compaction')
    (& $erBound 'Conversation compacted' 'auto')
    (& $erUser 'This session is being continued from a previous conversation.' -Summary)
    (& $erText 'after the compaction')
)
$erS0 = Get-ChatqTurnText $erSumFile -From
$erS1 = Get-ChatqTurnText $erSumFile -From -SkipSummary
Check '-SkipSummary: an auto-compaction in the middle of a turn does not start the answer at its summary - it starts at the prompt that was typed' (
    (& $erShape $erS0) -eq 'text:after the compaction' -and $erS0.From -eq $erSumOff[3] -and
    (& $erShape $erS1) -eq 'text:before the compaction|text:after the compaction' -and $erS1.From -eq 0) "$(& $erShape $erS0) @$($erS0.From) / $(& $erShape $erS1) @$($erS1.From)"

# what the user answered Claude's AskUserQuestion: a tool_result line, shown as a you part holding the answers only
$erAns = {
    param($Result, [switch]$Side, [switch]$Err)
    $blk = [ordered]@{ type = 'tool_result'; tool_use_id = 't9'; content = 'Your questions have been answered' }
    if ($Err) { $blk['is_error'] = $true }
    $o = [ordered]@{ parentUuid = $null; isSidechain = [bool]$Side; type = 'user'; message = [ordered]@{ role = 'user'; content = @($blk) }; toolUseResult = $Result; uuid = [guid]::NewGuid().ToString(); timestamp = $erTs }
    ConvertTo-NodeJson $o 10
}
$erAskQs = @([ordered]@{ question = 'Which?'; header = 'h1'; options = @([ordered]@{ label = 'a'; description = 'd' }); multiSelect = $false }, [ordered]@{ question = 'Which more?'; header = 'h2'; options = @(); multiSelect = $true })
$erAskRes = [ordered]@{ questions = $erAskQs; answers = [ordered]@{ 'Which more?' = 'x, y'; 'Which?' = "do it $erHan`nand then more" }; annotations = [ordered]@{ 'Which?' = [ordered]@{ notes = 'a note' } } }
$erAnsFile = Join-Path $erDir 'answers.jsonl'
$null = & $erWrite $erAnsFile @(
    (& $erUser 'ask me')
    (& $erAsst @([ordered]@{ type = 'tool_use'; id = 't9'; name = 'AskUserQuestion'; input = [ordered]@{ questions = $erAskQs } }))
    (& $erAns $erAskRes)
    (& $erAns ([ordered]@{ answers = [ordered]@{ 'Gone?' = 'z'; 'Other?' = 'y' } }))
    (& $erAns 'User rejected tool use')
    (& $erAns ([ordered]@{ answers = [ordered]@{ 'Which?' = 'a' } }) -Err)
    (& $erAns ([ordered]@{ answers = [ordered]@{ 'Which?' = 'a' } }) -Side)
    (& $erAns ([ordered]@{ questions = $erAskQs; answers = [ordered]@{ 'Which?' = '  ' } }))
    (& $erResult)
    (& $erText 'Thanks.')
)
$erAk = Get-ChatqTurnText $erAnsFile -From
Check 'Get-ChatqTurnText: an AskUserQuestion answer is a you part in its place - the answers only, one a line, in the questions'' order, no question, header or note; one keyed to no question follows in the map''s order; declined, errored, a side chat''s, an empty answer and another tool''s result show nothing' (
    (& $erShape $erAk) -ceq ("tool:AskUserQuestion|you:do it $erHan`nand then more`nx, y|you:z`ny|text:Thanks.") -and $erAk.Cut -eq 0) (& $erShape $erAk)
Check 'Get-ChatqAskAnswerText: a line with no toolUseResult or answers is not looked at; text that only mentions them is none' (
    $null -eq (Get-ChatqAskAnswerText (& $erUser 'the "answers" and "toolUseResult"')) -and $null -eq (Get-ChatqAskAnswerText (& $erResult)) -and $null -eq (Get-ChatqAskAnswerText '{"type":"user"')) ''
Check 'a boundary with no content shows nothing; one with no time has no dot and no time' (
    -not @((Get-ChatqEarlierLineParts (& $erBound $null 'auto'))).Count -and
    (Get-ChatqEarlierLineParts '{"type":"system","subtype":"compact_boundary","content":"Conversation compacted"}').s -ceq 'Conversation compacted' -and
    -not @((Get-ChatqEarlierLineParts '{"type":"system","subtype":"compact_boundary","isSidechain":true,"content":"x"}')).Count) ''

# --- one reader, three providers: a Codex rollout and an Antigravity transcript -----------
# Get-ChatqTalkLine is the per-line parser; the last turn and the earlier pages are the
# Claude ones' (bytes, windows, tail) with -Provider, and Claude's own results are as they were.
$cxFile = Join-Path $erDir 'codex-rollout.jsonl'
$cxN = 0
$cxRec = {
    param([string]$Type, $Payload)
    $script:cxN++
    ConvertTo-NodeJson ([ordered]@{ timestamp = ('2026-12-20T10:00:{0:d2}.000Z' -f $script:cxN); type = $Type; payload = $Payload }) 10
}
$cxMsg = { param([string]$Role, [string[]]$Texts, [string]$Kind = 'output_text') & $cxRec 'response_item' ([ordered]@{ type = 'message'; role = $Role; content = @(foreach ($t in $Texts) { [ordered]@{ type = $Kind; text = $t } }) }) }
$cxOff = & $erWrite $cxFile @(
    (& $cxRec 'session_meta' ([ordered]@{ id = 'x'; cwd = 'C:\p' }))                                                                     # 0 ignored
    (& $cxMsg 'user' @('<environment_context>cwd C:\p</environment_context>') 'input_text')                                              # 1 harness, not a prompt
    (& $cxMsg 'user' @("first codex question $erHan") 'input_text')                                                                      # 2 prompt
    (& $cxRec 'response_item' ([ordered]@{ type = 'reasoning'; summary = @() }))                                                         # 3 ignored
    (& $cxMsg 'assistant' @('Looking around.'))                                                                                          # 4 text
    (& $cxRec 'response_item' ([ordered]@{ type = 'custom_tool_call'; name = 'exec'; input = "ls -la`nsecond line"; call_id = 'c1' }))   # 5 tool
    (& $cxRec 'response_item' ([ordered]@{ type = 'custom_tool_call_output'; call_id = 'c1'; output = 'files' }))                        # 6 ignored
    (& $cxRec 'event_msg' ([ordered]@{ type = 'token_count'; info = $null }))                                                            # 7 ignored
    (& $cxMsg 'assistant' @('First answer.'))                                                                                            # 8 text
    (& $cxMsg 'user' @('last codex question') 'input_text')                                                                              # 9 prompt
    (& $cxMsg 'developer' @('<permissions>on</permissions>') 'input_text')                                                               # 10 ignored
    (& $cxMsg 'assistant' @('Checking one more thing.'))                                                                                 # 11 text
    (& $cxRec 'response_item' ([ordered]@{ type = 'custom_tool_call'; name = 'exec'; input = 'pwd'; call_id = 'c2' }))                   # 12 tool
    (& $cxRec 'response_item' ([ordered]@{ type = 'function_call'; name = 'shell'; arguments = '{"command":"git status\nmore"}'; call_id = 'c3' }))   # 13 tool
    (& $cxRec 'response_item' ([ordered]@{ type = 'function_call'; name = 'exec_command'; arguments = '{"cmd":"dir"}'; call_id = 'c4' }))             # 14 tool
    (& $cxRec 'response_item' ([ordered]@{ type = 'function_call'; name = 'update_plan'; arguments = '{"plan":[]}'; call_id = 'c5' }))               # 15 name alone
    (& $cxRec 'response_item' ([ordered]@{ type = 'local_shell_call'; action = [ordered]@{ type = 'exec'; command = @('bash', '-lc', 'echo hi') } })) # 16 tool
    (& $cxRec 'response_item' ([ordered]@{ type = 'web_search_call'; status = 'completed'; action = [ordered]@{ type = 'search'; query = 'how to x' } })) # 17 tool
    (& $cxRec 'response_item' ([ordered]@{ type = 'function_call_output'; call_id = 'c3'; output = 'ok' }))                              # 18 ignored
    (& $cxMsg 'assistant' @('Done.', 'All good.'))                                                                                       # 19 final, two texts
    (& $cxRec 'event_msg' ([ordered]@{ type = 'agent_message'; message = 'Done.' }))                                                     # 20 ignored
)
$cxWant = "text:Checking one more thing.|tool:exec pwd|tool:shell git status|tool:exec_command dir|tool:update_plan|tool:local_shell bash -lc echo hi|tool:web_search how to x|text:Done.`n`nAll good."
$cxTt = Get-ChatqTurnText $cxFile -From -Provider 'Codex'
Check 'Codex, the last turn: after the last typed prompt - the harness message and the developer one are none - each tool kind as a line (the first line of what it ran, the name alone), the answer''s two texts one part; At the last line''s time; From the prompt''s line' (
    (& $erShape $cxTt) -eq $cxWant -and $cxTt.Cut -eq 0 -and $cxTt.From -eq $cxOff[9] -and
    $cxTt.At.ToUniversalTime() -eq [DateTimeOffset]::Parse('2026-12-20T10:00:20.000Z', [System.Globalization.CultureInfo]::InvariantCulture).UtcDateTime) "$(& $erShape $cxTt) from $($cxTt.From) at $($cxTt.At)"
Check 'Codex: the provider is read case-blind, -SkipSummary changes nothing, and without -From the result is Parts,Cut,At' (
    (& $erShape (Get-ChatqTurnText $cxFile -Provider 'codex' -SkipSummary)) -eq $cxWant -and
    ((Get-ChatqTurnText $cxFile -Provider 'CODEX').PSObject.Properties.Name -join ',') -eq 'Parts,Cut,At') ''
$cxTc = Get-ChatqTurnText $cxFile -Max 30 -From -Provider 'codex'
Check 'Codex, the front cut: the end kept, Cut says how much, From the first kept part''s line' (
    $cxTc.Cut -gt 0 -and (@($cxTc.Parts | ForEach-Object { $_.s.Length } | Measure-Object -Sum).Sum) -eq 30 -and @($cxTc.Parts)[-1].s -eq "Done.`n`nAll good." -and $cxTc.From -gt $cxOff[9]) "cut $($cxTc.Cut) from $($cxTc.From)"
Check 'Codex: a harness user message, a developer one and an event_msg are no prompt and show nothing' (
    -not (Get-ChatqTalkLine 'codex' (Get-Content -LiteralPath $cxFile -Encoding UTF8)[1]).Prompt -and @((Get-ChatqTalkLine 'codex' (Get-Content -LiteralPath $cxFile -Encoding UTF8)[1]).Parts).Count -eq 0 -and
    @((Get-ChatqTalkLine 'codex' (Get-Content -LiteralPath $cxFile -Encoding UTF8)[10]).Parts).Count -eq 0 -and @((Get-ChatqTalkLine 'codex' (Get-Content -LiteralPath $cxFile -Encoding UTF8)[20]).Parts).Count -eq 0) ''

$agFile = Join-Path $erDir 'agy-transcript.jsonl'
$agN = 0
$agStep = {
    param([int]$Index, [string]$Type, [string]$Status = 'DONE', $Extra)
    $script:agN++
    $o = [ordered]@{ step_index = $Index; source = $(if ($Type -eq 'USER_INPUT') { 'USER_EXPLICIT' } else { 'MODEL' }); type = $Type; status = $Status; created_at = ('2026-12-21T09:00:{0:d2}Z' -f $script:agN) }
    foreach ($k in $Extra.Keys) { $o[$k] = $Extra[$k] }
    ConvertTo-NodeJson $o 10
}
$agOff = & $erWrite $agFile @(
    (& $agStep 0 'SYSTEM_MESSAGE' 'DONE' @{ content = 'You are Antigravity.' })                                                                                   # 0 ignored
    (& $agStep 1 'USER_INPUT' 'DONE' @{ content = "<USER_REQUEST>`nfirst agy question $erHan`n</USER_REQUEST>`n<ADDITIONAL_METADATA>x</ADDITIONAL_METADATA>" })     # 1 prompt
    (& $agStep 5 'PLANNER_RESPONSE' 'DONE' @{ content = 'Looking at it.'; thinking = 'hmm'; tool_calls = @([ordered]@{ name = 'run_command'; args = [ordered]@{ CommandLine = '"ls -la\nsecond"' } }) })   # 2 text + tool
    (& $agStep 2 'GENERIC' 'DONE' @{ content = 'files' })                                                                                                       # 3 ignored
    (& $agStep 6 'PLANNER_RESPONSE' 'DONE' @{ content = 'First answer.' })                                                                                      # 4 text
    (& $agStep 7 'USER_INPUT' 'DONE' @{ content = "<USER_REQUEST>`nlast agy question`n</USER_REQUEST>" })                                                       # 5 prompt
    (& $agStep 9 'PLANNER_RESPONSE' 'DONE' @{ content = 'Checking.'; tool_calls = @([ordered]@{ name = 'view_file'; args = [ordered]@{ AbsolutePath = '"C:\\x\\a.txt"'; StartLine = '1' } }, [ordered]@{ name = 'wait_ms'; args = [ordered]@{ n = 5 } }, [ordered]@{ name = 'noop'; args = [ordered]@{} }) })   # 6 text + 3 tools
    (& $agStep 3 'GENERIC' 'ERROR' @{ error = 'boom' })                                                                                                         # 7 ignored
    (& $agStep 4 'PLANNER_RESPONSE' 'CANCELED' @{ thinking = 'cancelled thought' })                                                                             # 8 nothing
    (& $agStep 8 'PLANNER_RESPONSE' 'DONE' @{ content = 'The long answer, cut.'; truncated_fields = @('content') })                                              # 9 text
)
$agWant = 'text:Checking.|tool:view_file C:\x\a.txt|tool:wait_ms 5|tool:noop|text:The long answer, cut.'
$agTt = Get-ChatqTurnText $agFile -From -Provider 'Antigravity'
Check 'Antigravity, the last turn: after the last USER_INPUT, in file order whatever the step_index - text, a tool line for each call (the first argument decoded from its JSON string, a number as it is, the name alone), a thinking-only CANCELED step and the results nothing, a truncated step as it is; At the last shown step''s created_at; From the prompt''s line' (
    (& $erShape $agTt) -eq $agWant -and $agTt.Cut -eq 0 -and $agTt.From -eq $agOff[5] -and
    $agTt.At.ToUniversalTime() -eq [DateTimeOffset]::Parse('2026-12-21T09:00:10Z', [System.Globalization.CultureInfo]::InvariantCulture).UtcDateTime) "$(& $erShape $agTt) from $($agTt.From) at $($agTt.At)"
$erClaudeJson = ConvertTo-Json (Get-ChatqTurnText $erFile -From) -Compress -Depth 6
Check 'Claude is as it was: -Provider ''Claude'' (any case) gives the same turn as no provider, and a Claude file read as codex shows nothing' (
    (ConvertTo-Json (Get-ChatqTurnText $erFile -From -Provider 'Claude') -Compress -Depth 6) -ceq $erClaudeJson -and
    @((Get-ChatqTurnText $erFile -Provider 'codex').Parts).Count -eq 0) ''
$tjOne = Get-ChatqJobTurnText ([pscustomobject]@{ id = 'no-such-log-job'; provider = 'Codex'; path = $cxFile; sessionId = 'x' })
$tjTwo = Get-ChatqJobTurnText ([pscustomobject]@{ id = 'no-such-log-job'; provider = 'antigravity'; path = $agFile; sessionId = 'x' })
Check 'a job with no log falls back on its transcript for Codex and Antigravity too, by the job''s provider' ((& $erShape $tjOne) -eq $cxWant -and (& $erShape $tjTwo) -eq $agWant) "$(& $erShape $tjOne) / $(& $erShape $tjTwo)"
$cxRId = '01900000-0000-7000-8000-0000000000c1'
$cxRoll = Join-Path $erDir "rollout-2026-12-20T10-00-00-$cxRId.jsonl"
Copy-Item -LiteralPath $cxFile -Destination $cxRoll
$agRId = '01900000-0000-7000-8000-0000000000a9'
$agRDir = Join-Path $erDir "agyhome\brain\$agRId\.system_generated\logs"
$null = New-Item -ItemType Directory -Path $agRDir -Force
$agRoll = Join-Path $agRDir 'transcript.jsonl'
Copy-Item -LiteralPath $agFile -Destination $agRoll
$cxMis = Get-ChatqRowById -Id $agRId -Provider 'codex' -Path $agRoll
$cxRow = Get-ChatqRowById -Id $cxRId -Provider 'Codex' -Path $cxRoll
$agRow = Get-ChatqRowById -Id $agRId -Provider 'antigravity' -Path $agRoll
Check 'Get-ChatqRowById: a Codex or Antigravity chat the index lacks is described from its path alone and by its provider; another id, no path or another tool''s is none' (
    $cxRow.Provider -eq 'codex' -and $cxRow.Id -eq $cxRId -and $cxRow.Path -eq $cxRoll -and $agRow.Provider -eq 'antigravity' -and $agRow.Id -eq $agRId -and
    $null -eq $cxMis -and $null -eq (Get-ChatqRowById -Id $cxRId -Provider 'codex') -and $null -eq (Get-ChatqRowById -Id $cxRId -Provider 'gemini' -Path $cxRoll)) "$($cxRow.Provider)/$($agRow.Provider)"

# --- the turn as the file was at a length (-End) ---------------------------------------------
$eaId = 'a5a5a5a5-a5a5-4a5a-8a5a-a5a5a5a5a5a5'
$pEa = New-FakeChat $bdProj $eaId 'Alert chat' 0.5 @('p1', 'p2') -Mode 'default'
$eaAdd = { param([string[]]$Lines) [System.IO.File]::AppendAllText($pEa, (($Lines -join "`n") + "`n"), $utf8) }
$eaLinePrompt = & $erUser 'big prompt'
$eaBigAt = (Get-Item -LiteralPath $pEa).Length + $utf8.GetByteCount($eaLinePrompt) + 1
$eaMax = (Get-ChatqReplyConfig).FullMax
& $eaAdd @($eaLinePrompt, (& $erText ('z' * ($eaMax + 5000))))
$eaTurnAt = (Get-Item -LiteralPath $pEa).Length
& $eaAdd @((& $erUser 'alert prompt'), (& $erText 'alert answer'))
$eaLen = (Get-Item -LiteralPath $pEa).Length
& $eaAdd @((& $erUser 'newer prompt'), (& $erText 'newer answer'))
$eaNow = Get-ChatqTurnText $pEa -From
$eaOld = Get-ChatqTurnText $pEa -From -End $eaLen
$eaZero = Get-ChatqTurnText $pEa -From -End 0
Check 'Get-ChatqTurnText -End: the turn as the file was at that length - the alert''s, not the newer one; its From the alert prompt''s line; -End 0 is the file as it is' (
    (& $erShape $eaNow) -eq 'text:newer answer' -and (& $erShape $eaOld) -eq 'text:alert answer' -and $eaOld.From -eq $eaTurnAt -and
    (& $erShape $eaZero) -eq 'text:newer answer' -and $eaZero.From -eq $eaNow.From) "now $(& $erShape $eaNow) / old $(& $erShape $eaOld) @$($eaOld.From) want $eaTurnAt"
Check 'Get-ChatqTurnText -End past the file''s length is $null (it was rewritten); without -End the result is as it was' (
    $null -eq (Get-ChatqTurnText $pEa -From -End ((Get-Item -LiteralPath $pEa).Length + 1)) -and $null -ne (Get-ChatqTurnText $pEa -From -End ((Get-Item -LiteralPath $pEa).Length)) -and
    ((Get-ChatqTurnText $pEa -End $eaLen).PSObject.Properties.Name -join ',') -eq 'Parts,Cut,At') ''

# --- a relay that keeps what goes to the phone (reply.relay) ------------------------------
$cfg = Get-ChatqConfig; Set-ChatqProp $cfg.reply 'relay' 'https://relay.example.workers.dev'; Save-ChatqJson $script:ChatqConfigPath $cfg
$rlRc = Get-ChatqReplyConfig
$rlTopic = Get-ChatqDownTopic $rlRc.Master
$rlKeep = "https://relay.example.workers.dev/$rlTopic/keep?title="
$rlRefuse = { param($m, $u) if ($u -like '*/keep`?title=*') { 'the relay is out' } }
$rlDay = { $null = Use-ChatqReplyState { param($st) $st.down = @{ day = (Get-Date).ToString('yyyy-MM-dd', [System.Globalization.CultureInfo]::InvariantCulture); full = 0; other = 0 }; $st.compose = @(); $st.composeRefusedAt = $null } }
$rlCounts = { $d = (Get-ChatqReplyState).down; "$([int]$d.full)/$([int]$d.other)" }
$rlJob = (New-ChatqJob -Row (Get-ChatqRowById -Id $idBa -Provider claude) -Prompt 'relay it' -Kind prompt).Job
Complete-ChatqJob $rlJob 'done' ([pscustomobject]@{ kind = 'done'; reason = 'finished' }) 'finished'
& $rlDay
$script:BdOrder.Clear(); $script:BdDown.Clear()
$sentR = Send-ChatqAlert 'done' 'finished' 1 -Job $rlJob
$jR = & $bdLastJoin
$aR = $jR.F['a']
$dR = @($script:BdDown)[0]
$oR = if ($dR) { (& $bdOpen $dR.Body $bdD $aR).Payload } else { $null }
$sR = Get-ChatqDownSent $aR
Check 'a relay keeps the whole answer: one POST to its keep route, nothing to ntfy.sh, nothing counted, f=1 in the link, noted as an attachment is' (
    $sentR -and ($script:BdOrder -join ',') -eq 'down,join' -and $script:BdDown.Count -eq 1 -and $dR.Method -eq 'POST' -and $dR.Url -ceq "$rlKeep$aR" -and
    $oR.kind -eq 'reply' -and $jR.F['f'] -eq '1' -and (& $rlCounts) -eq '0/0' -and $sR.Attached) "$($dR.Method) $($dR.Url) / $(& $rlCounts) / $($jR.Q['url'])"
$script:BdDownFail = $rlRefuse
$script:ChatqDownErrAt = $null
$rlLog = Join-Path $script:ChatqLogDir 'replies.log'
$rlSaid = { @(Get-Content -LiteralPath $rlLog -EA SilentlyContinue | Where-Object { $_ -match 'down: the relay did not keep .* - the relay is out' }).Count }
$said0 = & $rlSaid
$script:BdDown.Clear()
$sentR = Send-ChatqAlert 'done' 'finished' 1 -Job $rlJob
$jR = & $bdLastJoin
$aR = $jR.F['a']
Check 'the relay not keeping it: the whole answer with an alert does not go to ntfy.sh - not counted, not in downSent, no f=1, the push goes, a line in replies.log' (
    $sentR -and $script:BdDown.Count -eq 0 -and (& $rlCounts) -eq '0/0' -and -not (Get-ChatqDownSent $aR) -and -not $jR.F.ContainsKey('f') -and (& $rlSaid) -eq $said0 + 1) "$($script:BdDown.Count) downs / $(& $rlCounts) / $($jR.Q['url'])"
# what the phone's read asks for: the alert's answer again (Send-ChatqReplyText -Again)
$rlRead = {
    $script:BdDown.Clear()
    $script:rlSent = Send-ChatqReplyText (Get-ChatqReplyConfig) $aR 'done' $rlJob -Again
}
& $rlRead
$dR = @($script:BdDown)[0]
$oR = if ($dR) { (& $bdOpen $dR.Body $bdD $aR).Payload } else { $null }
Check 'asked again (-Again): with the relay still refusing it goes through ntfy.sh, and is counted then' (
    $script:BdDown.Count -eq 1 -and $dR.Url -ceq "$($rlRc.Server)/$rlTopic" -and $dR.Headers['X-Title'] -eq $aR -and $oR.kind -eq 'reply' -and (& $rlCounts) -eq '1/0') "$($script:BdDown.Count) downs / $(& $rlCounts)"
# the relay back and the page loaded again: kept there, so the poll has the
# answer and not a refusal that would hide ntfy.sh's copy
$script:BdDownFail = $null
& $rlRead
$dR = @($script:BdDown)[0]
$oR = if ($dR) { (& $bdOpen $dR.Body $bdD $aR).Payload } else { $null }
Check 'asked again after an inline ntfy.sh send, the relay back: the answer kept, no refusal, nothing more counted' (
    $script:BdDown.Count -eq 1 -and $dR.Url -ceq "$rlKeep$aR" -and $oR.kind -eq 'reply' -and (& $rlCounts) -eq '1/0') "$($script:BdDown.Count) downs $($oR.kind) / $(& $rlCounts)"
$script:BdDownFail = $rlRefuse
# the day's whole answers used, the relay still out: today's words, the ack
# itself counted on its way through ntfy.sh
$cfg = Get-ChatqConfig; Set-ChatqProp $cfg.reply 'downPerDay' 1; Save-ChatqJson $script:ChatqConfigPath $cfg
$null = Use-ChatqReplyState { param($st) $st.downSent.Remove($aR) }
& $rlRead
Check 'the relay out and the day''s whole answers used: not sent, today''s words, nothing more counted' (
    -not $script:rlSent -and $script:BdDown.Count -eq 0 -and $script:ChatqReplyTextWhy -eq 'today''s 1 whole answers are used (ntfy.sh''s free limit)' -and (& $rlCounts) -eq '1/0') "$script:ChatqReplyTextWhy / $(& $rlCounts)"
$cfg = Get-ChatqConfig; $cfg.reply.PSObject.Properties.Remove('downPerDay'); Save-ChatqJson $script:ChatqConfigPath $cfg
$rlBoard = {
    # a board's body, with the "left" a board carries, sent down
    $cid = New-ChatqRandomName 10
    $script:BdDown.Clear()
    $null = Send-ChatqDown (Get-ChatqReplyConfig) $cid ([ordered]@{ v = 3; kind = 'board'; ref = $cid; left = 100 }) -Count other
    $ans = @($script:BdDown)[0]
    [pscustomobject]@{ Downs = $script:BdDown.Count; Url = [string]$ans.Url; Cid = $cid; Payload = $(if ($ans) { (& $bdOpen $ans.Body $bdD $cid).Payload } else { $null }) }
}
& $rlDay
$script:BdDownFail = $null
$rb = & $rlBoard
Check 'a board the relay keeps: nothing to ntfy.sh, nothing counted, and no "left" - the page warns of no count it does not spend' (
    $rb.Downs -eq 1 -and $rb.Url -ceq "$rlKeep$($rb.Cid)" -and $rb.Payload.kind -eq 'board' -and @($rb.Payload.PSObject.Properties.Name) -notcontains 'left' -and (& $rlCounts) -eq '0/0') "$($rb.Url) / $(& $rlCounts)"
$script:BdDownFail = $rlRefuse
$rb = & $rlBoard
Check 'the relay not keeping a board: through ntfy.sh as without one, counted once, with its "left"' (
    $rb.Downs -eq 1 -and $rb.Url -ceq "$($rlRc.Server)/$rlTopic" -and $rb.Payload.kind -eq 'board' -and @($rb.Payload.PSObject.Properties.Name) -contains 'left' -and (& $rlCounts) -eq '0/1') "$($rb.Url) / $(& $rlCounts)"
$null = Use-ChatqReplyState { param($st) $st.down.full = $rlRc.DownPerDay; $st.down.other = 50 }
$rb = & $rlBoard
$rlNoneSpent = $rb.Downs -eq 0 -and (& $rlCounts) -eq "$($rlRc.DownPerDay)/50"
$script:BdDownFail = $null
$rb = & $rlBoard
Check 'the day''s count used: nothing through ntfy.sh, while a relay that keeps still answers' ($rlNoneSpent -and $rb.Downs -eq 1 -and $rb.Payload.kind -eq 'board' -and $rb.Url -ceq "$rlKeep$($rb.Cid)") "$rlNoneSpent $($rb.Downs) $($rb.Url)"
# both refusing: the relay's line takes the 10 minutes' one, ntfy.sh's is still written
$script:BdDownFail = { param($m, $u) 'both are out' }
$script:ChatqDownErrAt = $null
$rlBoth = { @(Get-Content -LiteralPath $rlLog -EA SilentlyContinue | Where-Object { $_ -match 'down: .*both are out' }).Count }
$both0 = & $rlBoth
$null = Send-ChatqDown $rlRc 'abcdefghij' ([ordered]@{ v = 3; kind = 'x' })
$null = Send-ChatqDown $rlRc 'abcdefghij' ([ordered]@{ v = 3; kind = 'x' })
Check 'the relay and ntfy.sh both refusing: a line for each, then quiet for 10 minutes' ((& $rlBoth) -eq $both0 + 2) "$((& $rlBoth) - $both0)"
$script:BdDownFail = $null
# a phone paired before the relay was set looks at ntfy.sh: nothing is kept
$cfg = Get-ChatqConfig; Set-ChatqProp $cfg.reply 'pairedRelay' ''; Save-ChatqJson $script:ChatqConfigPath $cfg
& $rlDay
$rb = & $rlBoard
Check 'a relay the phone was not paired through: through ntfy.sh as without one' (
    $rb.Downs -eq 1 -and $rb.Url -ceq "$($rlRc.Server)/$rlTopic") "$($rb.Url)"
$cfg = Get-ChatqConfig; foreach ($k in 'relay', 'pairedRelay') { $cfg.reply.PSObject.Properties.Remove($k) }; Save-ChatqJson $script:ChatqConfigPath $cfg
& $rlDay
$script:ChatqDownErrAt = $null

# --- put it all back ------------------------------------------------------------------------
foreach ($j in @(Get-ChatqJobs | Where-Object { $_.id -notin $bdJobsBefore })) { $j.state = 'skipped'; $null = Remove-ChatqJob $j 'test' }
Remove-Item -LiteralPath $pBa, $pBb, $pBc, $pEa, $cxRoll -Force -EA SilentlyContinue
Remove-Item -LiteralPath (Join-Path $erDir 'agyhome') -Recurse -Force -EA SilentlyContinue
Remove-Item -LiteralPath $bdProj -Recurse -Force -EA SilentlyContinue
Restore-TestFile $script:ChatqConfigPath $bdCfgWas
Remove-Item -LiteralPath $script:ChatqReplyPath -Force -EA SilentlyContinue
$script:ChatqJoinSeam = $bdWas.Join
$script:ChatqDownSeam = $bdWas.Down
$script:ChatqSpawn = $bdWas.Spawn
$script:ChatqAliveSeam = $bdWas.Alive
$env:CHATQ_WATCHER = '1'
