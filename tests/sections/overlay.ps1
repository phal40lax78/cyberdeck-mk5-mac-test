# tests/sections/overlay.ps1: dot-sourced by tests/run-tests.ps1 in its turn,
# never on its own - it uses what the runner and the sections before it set.

Section 'overlay'
# Nothing reaches the real process list: a stand-in for "is that process still
# the session". The clock is read here, not taken from sandbox.ps1's $now: a run
# that reached this section long after it began read the rows' reset times as
# past
$now = [DateTimeOffset]::UtcNow
$script:ChatqAliveSeam = { param($e) $e.Pid -ne 444 }

# transcripts written the way Claude Code writes them: a last-prompt and an
# ai-title record every turn, then a few more records after them
$projO = Join-Path $work 'projO'
$null = New-Item -ItemType Directory -Path $projO -Force
function New-OverlayChat([string]$Id, [string[]]$Lines, [string]$Proj = $projO) {
    $dir = Join-Path (Join-Path $claudeHome 'projects') (Get-Slug $Proj)
    $null = New-Item -ItemType Directory -Path $dir -Force
    $path = Join-Path $dir "$Id.jsonl"
    [System.IO.File]::WriteAllText($path, ($Lines -join "`n") + "`n", $utf8)
    return $path
}
function OvUser([string]$Text) { [ordered]@{ type = 'user'; message = [ordered]@{ role = 'user'; content = $Text }; uuid = [guid]::NewGuid().ToString() } | ConvertTo-Json -Compress -Depth 5 }
function OvReply { '{"type":"assistant","message":{"role":"assistant","content":[{"type":"text","text":"done"}]}}' }
function OvLast([string]$Text) { [ordered]@{ type = 'last-prompt'; lastPrompt = $Text; sessionId = 'x' } | ConvertTo-Json -Compress }
function OvTitle([string]$Text) { [ordered]@{ type = 'ai-title'; aiTitle = $Text; sessionId = 'x' } | ConvertTo-Json -Compress }
function OvTail { '{"type":"system","subtype":"turn_duration","durationMs":1234}' }
function OvPad([int]$Bytes) { '{"type":"user","message":{"role":"user","content":[{"type":"tool_result","content":"' + ('y' * $Bytes) + '"}]}}' }
$idO1 = '0a0a0a0a-0a0a-40a0-80a0-0a0a0a0a0a01'
$idO2 = '0a0a0a0a-0a0a-40a0-80a0-0a0a0a0a0a02'
$idO3 = '0a0a0a0a-0a0a-40a0-80a0-0a0a0a0a0a03'
$idO4 = '0a0a0a0a-0a0a-40a0-80a0-0a0a0a0a0a04'
$idO5 = '0a0a0a0a-0a0a-40a0-80a0-0a0a0a0a0a05'
$idO6 = '0a0a0a0a-0a0a-40a0-80a0-0a0a0a0a0a06'
$idO7 = '0a0a0a0a-0a0a-40a0-80a0-0a0a0a0a0a07'
$idO8 = '0a0a0a0a-0a0a-40a0-80a0-0a0a0a0a0a08'
$pO1 = New-OverlayChat $idO1 @((OvUser 'the very first ask'), (OvReply), (OvPad 3000000), (OvUser 'fix the loader'), (OvReply), (OvLast 'fix the loader'), (OvTitle 'Loader fixes'), (OvTail), (OvTail), (OvTail))
$pO2 = New-OverlayChat $idO2 @((OvUser 'a prompt from before the pad'), (OvReply), (OvPad 3000000), (OvTitle 'Deep chat'), (OvTail))
$pO3 = New-OverlayChat $idO3 @((OvUser 'the real ask'), (OvReply), (OvLast '<command-name>/compact</command-name>'), (OvTitle 'Noisy chat'), (OvTail))
$tCustom = "$tSel custom name"
$null = New-OverlayChat $idO4 @((OvUser 'rename me'), (OvReply), (OvLast 'rename me'), (OvTitle 'Auto title'),
    ([ordered]@{ type = 'custom-title'; customTitle = $tCustom; sessionId = $idO4 } | ConvertTo-Json -Compress), (OvTail))

$script:ChatOverlayBytesRead = 0
$r = Find-ChatTailRecords $pO1
Check 'the newest prompt and title come from the last 256 KB of a 3 MB chat' ($r.Prompt -eq 'fix the loader' -and $r.PromptKind -eq 'last' -and $r.AiTitle -eq 'Loader fixes' -and $script:ChatOverlayBytesRead -le 262144) "$($r.Prompt) / $($r.AiTitle) / $($script:ChatOverlayBytesRead) bytes"
$r = Find-ChatTailRecords $pO2
Check 'with no record after a 3 MB line, it reads back past it' ($r.Prompt -eq 'a prompt from before the pad' -and $r.PromptKind -eq 'user' -and $r.AiTitle -eq 'Deep chat') "$($r.Prompt) / $($r.AiTitle)"
$r = Find-ChatTailRecords $pO2 -Budget 1MB
Check 'a budget stops it, keeping the title it found' (-not $r.Prompt -and $r.AiTitle -eq 'Deep chat' -and $r.Scanned -le 1MB + 262144) "$($r.Prompt) / $($r.Scanned)"
$r = Find-ChatTailRecords $pO3
Check 'a last-prompt that is machinery falls back to the real prompt' ($r.Prompt -eq 'the real ask') $r.Prompt
# a Hangul prompt cut by the first block's edge one byte into a character
$hg = (U '\uD55C\uAE00') * 300
$lead = '{"type":"last-prompt","lastPrompt":"'
$lpLine = $lead + $hg + '","sessionId":"x"}'
$ttLine = OvTitle 'Boundary'
$fill = 262144 - ($utf8.GetByteCount($lpLine) + 1 - ($utf8.GetByteCount($lead) + 1)) - ($utf8.GetByteCount($ttLine) + 1)
$padLine = '{"type":"system","pad":"' + ('z' * ($fill - 27)) + '"}'
$pO5 = New-OverlayChat $idO5 @((OvUser 'earlier'), (OvReply), $lpLine, $ttLine, $padLine)
$r = Find-ChatTailRecords $pO5
Check 'a UTF-8 character cut by a block edge is put back together' ($r.Prompt -eq $hg -and $r.AiTitle -eq 'Boundary' -and $r.Scanned -gt 262144) "$($r.Prompt.Length) chars, $($r.Scanned) bytes"

# a slash command, the way /compact goes: taken off the queue with no record
# while it runs, then written after the fact - and the last-prompt records
# after it go on naming the prompt before. Written by hand: 5.1's
# ConvertTo-Json would escape the angle brackets Claude Code writes as is.
function OvQueue([string]$Op, [datetime]$At) { '{"type":"queue-operation","operation":"' + $Op + '","timestamp":"' + $At.ToUniversalTime().ToString('o') + '","sessionId":"x"}' }
function OvStamp($At) { if ($At) { ',"timestamp":"' + ([datetime]$At).ToUniversalTime().ToString('o') + '"' } else { '' } }
function OvCommand([string]$Name, [string]$Rest = '', $At = $null) { '{"type":"user","message":{"role":"user","content":"<command-name>/' + $Name + '</command-name>\n            <command-message>' + $Name + '</command-message>\n            <command-args>' + $Rest + '</command-args>"},"uuid":"' + [guid]::NewGuid() + '"' + (OvStamp $At) + '}' }
function OvUserAt([string]$Text, $At) { '{"type":"user","message":{"role":"user","content":"' + $Text + '"},"uuid":"' + [guid]::NewGuid() + '"' + (OvStamp $At) + '}' }
$idO9 = '0a0a0a0a-0a0a-40a0-80a0-0a0a0a0a0a09'
$tq = (Get-Date).AddSeconds(-40)
$pO9 = New-OverlayChat $idO9 @((OvUser 'continue'), (OvReply), (OvLast 'continue'), (OvTitle 'Compacting chat'), (OvTail), (OvQueue 'enqueue' $tq), (OvQueue 'dequeue' $tq))
$r = Find-ChatTailRecords $pO9
Check 'while a command runs, what it took off the queue is marked pending' ($r.Prompt -eq 'continue' -and $r.Pending -and [Math]::Abs($r.Pending - [DateTimeOffset]::new($tq).ToUnixTimeMilliseconds()) -lt 1000) "$($r.Prompt) / $($r.Pending)"
$cx9 = New-ChatOverlayContext
$s9 = [pscustomobject]@{ SessionId = $idO9; Cwd = $projO }
Update-ChatOverlayText $cx9 $s9
# a message queued meanwhile: what was added holds no dequeue, and nothing
# that ends one
[System.IO.File]::AppendAllText($pO9, (OvQueue 'enqueue' (Get-Date)) + "`n", $utf8)
Update-ChatOverlayText $cx9 $s9
Check 'and stays pending while the transcript grows by records that end nothing' (
    $cx9.Text[$idO9].Pending -and [Math]::Abs($cx9.Text[$idO9].Pending - [DateTimeOffset]::new($tq).ToUnixTimeMilliseconds()) -lt 1000) "$($cx9.Text[$idO9].Pending)"
$after = @((OvLast 'continue'), (OvTitle 'Compacting chat'), '{"type":"system","subtype":"compact_boundary","content":"Conversation compacted"}',
    '{"type":"user","isCompactSummary":true,"isVisibleInTranscriptOnly":true,"message":{"role":"user","content":"This session is being continued from a previous conversation."}}',
    '{"type":"user","isMeta":true,"message":{"role":"user","content":"<local-command-caveat>Caveat: the messages below were generated by the user</local-command-caveat>"}}',
    (OvCommand 'compact' '' $tq), '{"type":"user","message":{"role":"user","content":"<local-command-stdout>Compacted </local-command-stdout>"}}',
    (OvLast 'continue'), (OvTitle 'Compacting chat'), (OvTail), ('{"type":"system","pad":"' + ('z' * 100000) + '"}'))
[System.IO.File]::AppendAllText($pO9, (($after -join "`n") + "`n"), $utf8)
$r = Find-ChatTailRecords $pO9
Check 'once it ends, the command is the newest thing sent - not the summary, not the prompt before' ($r.Prompt -eq '/compact' -and $r.PromptKind -eq 'command' -and -not $r.Pending) "$($r.Prompt) / $($r.PromptKind) / $($r.Pending)"
Update-ChatOverlayText $cx9 $s9
# 100 KB on, the command is far behind the next read, which takes only what
# was added: from where the last whole line read ended
$grew = (((OvLast 'continue'), (OvTail)) -join "`n") + "`n"
[System.IO.File]::AppendAllText($pO9, $grew, $utf8)
$script:ChatOverlayBytesRead = 0
Update-ChatOverlayText $cx9 $s9
Check 'and stays so while only the old last-prompt is written again, read alone' (
    $cx9.Text[$idO9].Prompt -eq '/compact' -and -not $cx9.Text[$idO9].Pending -and $script:ChatOverlayBytesRead -eq $utf8.GetByteCount($grew)) (
    "$($cx9.Text[$idO9].Prompt) / $($script:ChatOverlayBytesRead) bytes read, $($utf8.GetByteCount($grew)) added")
# the same words as the prompt before, typed again: newer by its timestamp
[System.IO.File]::AppendAllText($pO9, (((OvUserAt 'continue' (Get-Date)), (OvReply), (OvLast 'continue'), (OvTail)) -join "`n") + "`n", $utf8)
Update-ChatOverlayText $cx9 $s9
Check 'the prompt before, typed again, takes the command''s place' ($cx9.Text[$idO9].Prompt -eq 'continue' -and $cx9.Text[$idO9].PromptKind -ne 'command') "$($cx9.Text[$idO9].Prompt) / $($cx9.Text[$idO9].PromptKind)"
[System.IO.File]::AppendAllText($pO9, (((OvUser 'next ask'), (OvReply), (OvLast 'next ask'), (OvTail)) -join "`n") + "`n", $utf8)
Update-ChatOverlayText $cx9 $s9
Check 'until a prompt is typed after it' ($cx9.Text[$idO9].Prompt -eq 'next ask') $cx9.Text[$idO9].Prompt
# a command read with no last-prompt beside it: the next read's, naming the
# prompt before as ever, is matched against the one read before the command
$idO13 = '0a0a0a0a-0a0a-40a0-80a0-0a0a0a0a0a13'
$pO13 = New-OverlayChat $idO13 @((OvUser 'continue'), (OvReply), (OvLast 'continue'), (OvTitle 'Command chat'), (OvTail))
$cx13 = New-ChatOverlayContext
$s13 = [pscustomobject]@{ SessionId = $idO13; Cwd = $projO }
Update-ChatOverlayText $cx13 $s13
[System.IO.File]::AppendAllText($pO13, (((OvCommand 'compact' '' $tq), '{"type":"user","message":{"role":"user","content":"<local-command-stdout>Compacted </local-command-stdout>"}}') -join "`n") + "`n", $utf8)
Update-ChatOverlayText $cx13 $s13
$cmd13 = $cx13.Text[$idO13].Prompt
[System.IO.File]::AppendAllText($pO13, (((OvLast 'continue'), (OvTail)) -join "`n") + "`n", $utf8)
Update-ChatOverlayText $cx13 $s13
Check 'a command read alone stays the newest thing sent as the old last-prompt is written after it' (
    $cmd13 -eq '/compact' -and $cx13.Text[$idO13].Prompt -eq '/compact' -and $cx13.Text[$idO13].PromptKind -eq 'command') (
    "$cmd13 / $($cx13.Text[$idO13].Prompt) / $($cx13.Text[$idO13].PromptKind)")
# a line still being written as a read comes: the next read starts at its
# beginning, and takes it whole
$idO12 = '0a0a0a0a-0a0a-40a0-80a0-0a0a0a0a0a12'
$pO12 = New-OverlayChat $idO12 @((OvUser 'first ask'), (OvReply), (OvLast 'first ask'), (OvTitle 'Cut chat'), (OvTail))
$cx12 = New-ChatOverlayContext
$s12 = [pscustomobject]@{ SessionId = $idO12; Cwd = $projO }
Update-ChatOverlayText $cx12 $s12
$cutLine = OvLast 'second ask'
[System.IO.File]::AppendAllText($pO12, $cutLine.Substring(0, 20), $utf8)
Update-ChatOverlayText $cx12 $s12
$cutHalf = $cx12.Text[$idO12].Prompt
[System.IO.File]::AppendAllText($pO12, $cutLine.Substring(20) + "`n", $utf8)
Update-ChatOverlayText $cx12 $s12
Check 'a line still being written as one read comes is taken whole by the next' ($cutHalf -eq 'first ask' -and $cx12.Text[$idO12].Prompt -eq 'second ask') "$cutHalf / $($cx12.Text[$idO12].Prompt)"
# when the chat was last at work: its newest timestamped record's time -
# not the records with none that opening it writes after
$idO14 = '0a0a0a0a-0a0a-40a0-80a0-0a0a0a0a0a14'
$tSaid = (Get-Date).AddMinutes(-70)
$pO14 = New-OverlayChat $idO14 @((OvUserAt 'old ask' $tSaid.AddSeconds(-30)),
    ('{"type":"assistant","message":{"role":"assistant","content":[{"type":"text","text":"done"}]}' + (OvStamp $tSaid) + '}'),
    (OvLast 'old ask'), (OvTitle 'Old chat'), (OvTail))
$saidMs = [DateTimeOffset]::new($tSaid).ToUnixTimeMilliseconds()
$r = Find-ChatTailRecords $pO14
Check 'ActiveAt is the newest timestamped record''s time' ($r.ActiveAt -and [Math]::Abs($r.ActiveAt - $saidMs) -lt 1000) "$($r.ActiveAt) vs $saidMs"
$cx14 = New-ChatOverlayContext
$s14 = [pscustomobject]@{ SessionId = $idO14; Cwd = $projO }
Update-ChatOverlayText $cx14 $s14
[System.IO.File]::AppendAllText($pO14, (((OvLast 'old ask'), '{"type":"cost-state","sessionId":"x"}', '{"type":"mode","mode":"normal","sessionId":"x"}') -join "`n") + "`n", $utf8)
Update-ChatOverlayText $cx14 $s14
Check 'and stays so as reopening the chat writes records with no time' (
    $cx14.Text[$idO14].ActiveAt -and [Math]::Abs($cx14.Text[$idO14].ActiveAt - $saidMs) -lt 1000) "$($cx14.Text[$idO14].ActiveAt) vs $saidMs"
# a chat opened with nothing sent has no transcript yet: looked for again
# every 30 s - and every 2 s once at work, as its first prompt writes one,
# which the window's note of it waits on
$idO15 = '0a0a0a0a-0a0a-40a0-80a0-0a0a0a0a0a15'
$cx15 = New-ChatOverlayContext
$s15 = [pscustomobject]@{ SessionId = $idO15; Cwd = $projO; Status = 'idle' }
Update-ChatOverlayText $cx15 $s15
$miss15 = $cx15.Missing.ContainsKey($idO15) -and -not $cx15.Text[$idO15].Path
$null = New-OverlayChat $idO15 @((OvUser 'first prompt'), (OvLast 'first prompt'))
$cx15.Missing[$idO15] = (Get-Date).AddSeconds(-3)
Update-ChatOverlayText $cx15 $s15
$idle15 = $cx15.Text[$idO15].Path
$s15.Status = 'busy'
Update-ChatOverlayText $cx15 $s15
Check 'a chat with no transcript yet: looked for again every 30 s, and every 2 s once at work' (
    $miss15 -and -not $idle15 -and $cx15.Text[$idO15].Path -and $cx15.Text[$idO15].Prompt -eq 'first prompt' -and -not $cx15.Missing.ContainsKey($idO15)) (
    "$miss15 / $idle15 / $($cx15.Text[$idO15].Path) / $($cx15.Text[$idO15].Prompt)")
$pO10 = New-OverlayChat '0a0a0a0a-0a0a-40a0-80a0-0a0a0a0a0a10' @((OvUser 'first'), (OvCommand 'model' 'opus[1m]'), (OvUser 'after the switch'), (OvReply), (OvLast 'after the switch'), (OvTitle 'Switched'), (OvTail))
$r = Find-ChatTailRecords $pO10
Check 'a prompt after a command wins, arguments read with the command' ($r.Prompt -eq 'after the switch' -and $r.After -and (Read-ClaudeSlashCommand (OvCommand 'model' 'opus[1m]')) -eq '/model opus[1m]') "$($r.Prompt) / $($r.After)"
# 2.1.334 writes a command typed with its message tag first, marked typed,
# and the skill's text after it
$pO16 = New-OverlayChat '0a0a0a0a-0a0a-40a0-80a0-0a0a0a0a0a16' @((OvUser 'push'), (OvReply), (OvLast 'push'), (OvTitle 'Typed command'),
    '{"type":"user","message":{"role":"user","content":"<command-message>clean-thread</command-message>\n<command-name>/clean-thread</command-name>"},"origin":{"kind":"human"},"uuid":"c16"}',
    '{"type":"user","isMeta":true,"message":{"role":"user","content":[{"type":"text","text":"Base directory for this skill: C:\\x"}]},"uuid":"m16"}',
    (OvLast 'push'), (OvTail))
$r = Find-ChatTailRecords $pO16
Check 'a command typed, its message tag first and marked typed, is the newest thing sent' ($r.Prompt -eq '/clean-thread' -and $r.PromptKind -eq 'command' -and -not $r.After) "$($r.Prompt) / $($r.PromptKind) / $($r.After)"
Check 'a skill the model loads is no command typed' ($null -eq (Read-ClaudeSlashCommand '{"type":"user","message":{"role":"user","content":"<command-message>workflow-authoring</command-message>\n<command-name>workflow-authoring</command-name>"}}'))
$pend = @{ Path = 'x'; AiTitle = 't'; Prompt = 'continue'; PromptKind = 'last'; Pending = [DateTimeOffset]::new((Get-Date).AddSeconds(-30)).ToUnixTimeMilliseconds() }
$mkS = { param($st) [pscustomobject]@{ SessionId = 'p1'; Pid = 1; Status = $st; Cwd = 'C:\p\one'; StatusUpdatedAt = 1 } }
$rb = @(Get-ChatOverlayRows -Sessions @(& $mkS 'busy') -Texts @{ p1 = $pend })[0]
$ri = @(Get-ChatOverlayRows -Sessions @(& $mkS 'idle') -Texts @{ p1 = $pend })[0]
Check 'a chat working on a command not yet written says so, not the prompt before' ($rb.prompt -eq $script:ChatOverlayPendingText -and $rb.promptKind -eq 'pending' -and $ri.prompt -eq 'continue') "$($rb.prompt) / $($ri.prompt)"
$tqMs = [DateTimeOffset]::new($tq).ToUnixTimeMilliseconds()
Check 'what was last typed into an open chat is kept: the prompt typed after the command, not the command' (
    $cx9.Text[$idO9].TypedAt -and [int64]$cx9.Text[$idO9].TypedAt -gt $tqMs + 30000) "$($cx9.Text[$idO9].TypedAt) vs $tqMs"

# a job waiting on you whose chat you went on in yourself: skipped, as a
# reply from the phone skips it - the overlay went on saying "needs you"
$idAn1 = 'a0a0a0a0-0000-4000-8000-0000000000a1'
$idAn2 = 'a0a0a0a0-0000-4000-8000-0000000000a2'
$idAn3 = 'a0a0a0a0-0000-4000-8000-0000000000a3'
$pAn1 = New-FakeChat $projA $idAn1 'Answered in VS Code' 1 @('first ask')
$pAn2 = New-FakeChat $projA $idAn2 'Answered then closed' 1 @('first ask')
$pAn3 = New-FakeChat $projA $idAn3 'Still waiting on you' 1 @('first ask')
$mkAn = {
    param($Id, $Path)
    $j = (New-ChatqJob -Row (Get-ChatqRowById $Id -Path $Path) -Prompt 'from the phone' -Rule 'picked').Job
    Complete-ChatqJob $j 'needs-input' ([pscustomobject]@{ kind = 'needs-input'; reason = 'denied Bash(x)' }) 'test'
    Find-ChatqJob $j.id
}
$jAn1 = & $mkAn $idAn1 $pAn1
$jAn2 = & $mkAn $idAn2 $pAn2
$jAn3 = & $mkAn $idAn3 $pAn3
$endMs = ConvertTo-ChatOverlayMs (ConvertTo-ChatqDate $jAn1.endedAt)
Check 'a job waiting on you is answered only by something typed into its chat after it stopped' (
    -not (Test-ChatqJobAnswered $jAn1 ($endMs - 1000)) -and (Test-ChatqJobAnswered $jAn1 ($endMs + 1000)) -and -not (Test-ChatqJobAnswered $jAn1 $null) -and
    -not (Test-ChatqJobAnswered ([pscustomobject]@{ state = 'done'; endedAt = $jAn1.endedAt }) ($endMs + 1000)))
$cxA = New-ChatOverlayContext
$cxA.Jobs = @(@($jAn1, $jAn2, $jAn3) | ForEach-Object { [pscustomobject]@{ Job = $_; First = 'from the phone' } })
$cxA.Text[$idAn1] = @{ TypedAt = $endMs - 5000 }
$an0 = @(Close-ChatqAnsweredJobs $cxA)
# typed into the open one since; the closed one answered in its transcript
$cxA.Text[$idAn1] = @{ TypedAt = $endMs + 5000 }
[System.IO.File]::AppendAllText($pAn2, (OvUserAt 'answered, then closed' ((Get-Date).AddSeconds(3))) + "`n", $utf8)
$an1 = @(Close-ChatqAnsweredJobs $cxA)
$sAn1 = Find-ChatqJob $jAn1.id
$sAn2 = Find-ChatqJob $jAn2.id
$sAn3 = Find-ChatqJob $jAn3.id
Check 'a job waiting on you whose chat was typed into since - open, or closed again - is skipped as answered in the chat; one nobody answered waits on' (
    $an0.Count -eq 0 -and $an1.Count -eq 2 -and $sAn1.state -eq 'skipped' -and $sAn1.result.reason -eq 'answered in the chat' -and
    $sAn2.state -eq 'skipped' -and $sAn3.state -eq 'needs-input') "$($an0.Count) $($an1.Count) $($sAn1.state) $($sAn2.state) $($sAn3.state)"
# a chat that moved after its job stopped - written to, a title say - with
# nothing typed in it: read, and the job waits on
$idAn5 = 'a0a0a0a0-0000-4000-8000-0000000000a5'
$pAn5 = New-FakeChat $projA $idAn5 'Moved, nobody typed' 1 @('first ask')
$jAn5 = & $mkAn $idAn5 $pAn5
Start-Sleep -Milliseconds 50
[System.IO.File]::AppendAllText($pAn5, (([ordered]@{ type = 'ai-title'; aiTitle = 'Moved, nobody typed'; sessionId = $idAn5 } | ConvertTo-Json -Compress) + "`n"), $utf8)
$movedAn5 = (Get-Item -LiteralPath $pAn5).LastWriteTimeUtc -gt (ConvertTo-ChatqDate $jAn5.endedAt).ToUniversalTime()
$syAn5 = @(Sync-ChatqAnsweredJobs @(Find-ChatqJob $jAn5.id))
$sAn5 = Find-ChatqJob $jAn5.id
Check 'a job whose chat moved since it stopped, with nothing typed into it, is not closed' ($movedAn5 -and $syAn5.Count -eq 0 -and $sAn5.state -eq 'needs-input') "$movedAn5 $($syAn5.Count) $($sAn5.state)"
$null = Remove-ChatqJob $sAn5 'test'
Remove-Item -LiteralPath $pAn5 -Force
# chatqlist the same, before it prints a line
$idAn4 = 'a0a0a0a0-0000-4000-8000-0000000000a4'
$pAn4 = New-FakeChat $projA $idAn4 'Answered before the list' 1 @('first ask')
$jAn4 = & $mkAn $idAn4 $pAn4
[System.IO.File]::AppendAllText($pAn4, (OvUserAt 'answered, then chatqlist' ((Get-Date).AddSeconds(3))) + "`n", $utf8)
$lsAn4 = (Write-ChatqList 6>&1 | Out-String -Width 400)
$sAn4 = Find-ChatqJob $jAn4.id
Check 'with no overlay, chatqlist skips a job answered in its chat before it lists it' (
    $sAn4.state -eq 'skipped' -and $sAn4.result.reason -eq 'answered in the chat' -and
    $lsAn4 -match "#$($jAn4.seq) Answered before the list \S+ answered in the chat" -and
    $lsAn4 -notmatch "Answered before the list[^#]*needs you") "$($sAn4.state) / $lsAn4"
foreach ($x in $jAn1, $jAn2, $jAn3, $jAn4) { $null = Remove-ChatqJob (Find-ChatqJob $x.id) 'test' }
Remove-Item -LiteralPath $pAn1, $pAn2, $pAn3, $pAn4 -Force

# the registry: four sessions and a dead one, and a .key locked the way a
# live session holds it - reading it would throw
$sessDir = Join-Path $claudeHome 'sessions'
$null = New-Item -ItemType Directory -Path $sessDir -Force
$nowMs = [DateTimeOffset]::UtcNow.ToUnixTimeMilliseconds()
function Set-OvSession([int]$ProcId, [string]$Sid, [string]$Status, [double]$MinutesAgo, $WaitingFor = $null, [string]$Name = 'derived-name', [string]$Kind = 'interactive',
    [string]$Entrypoint = 'claude-vscode') {
    $o = [ordered]@{ pid = $ProcId; sessionId = $Sid; cwd = $projO; startedAt = $nowMs - 3600000; procStart = '134346197461820071'; kind = $Kind
        entrypoint = $Entrypoint; pidDomain = "win32:$([Environment]::MachineName)"; name = $Name; status = $Status
        updatedAt = $nowMs - [int64]($MinutesAgo * 60000); statusUpdatedAt = $nowMs - [int64]($MinutesAgo * 60000) }
    if ($WaitingFor) { $o.waitingFor = $WaitingFor }
    [System.IO.File]::WriteAllText((Join-Path $sessDir "$ProcId.json"), ($o | ConvertTo-Json -Compress), $utf8)
}
Set-OvSession 111 $idO1 'waiting' 5 'permission'
Set-OvSession 112 $idO1 'idle' 40
Set-OvSession 222 $idO4 'busy' 1
Set-OvSession 333 $idO3 'idle' 30
Set-OvSession 444 $idO2 'busy' 2
Set-OvSession 555 $idO6 'busy' 2 $null 'fresh-chat-1a'
Set-OvSession 666 $idO7 'idle' 3
Set-OvSession 777 $idO8 'busy' 1 $null 'x' 'print'
$keyFile = Join-Path $sessDir '111.0fb15029164cbeb453ceb405db09b1caeff7424a77491bfef6e933a8e0cc3172.key'
[System.IO.File]::WriteAllText($keyFile, 'secret', $utf8)
$keyLock = [System.IO.File]::Open($keyFile, 'Open', 'ReadWrite', 'None')
try { $reg = @(Read-ChatqSessionRegistry $sessDir @{}) }
finally { $keyLock.Dispose() }
Check 'the registry reads <pid>.json only, never the .key' ($reg.Count -eq 8) "$($reg.Count)"
# the rows the live ones make, their texts read as the transcripts stand. 444 (a
# dead pid) and 777 (a print-mode run) are left out of what goes in
$ctx = New-ChatOverlayContext
$ovRows = {
    $ovS = @(Read-ChatqSessionRegistry $sessDir @{} | Where-Object { $_.Pid -ne 444 -and $_.Pid -ne 777 })
    foreach ($s in $ovS) { Update-ChatOverlayText $ctx $s }
    Get-ChatOverlayRows -Sessions $ovS -Texts $ctx.Text
}
$rows = @(& $ovRows)
$row = { param($id) @($rows | Where-Object { $_.sessionId -eq $id -and $_.kind -eq 'session' })[0] }
$r1 = & $row $idO1
Check 'a chat open in two windows is one row, at its more urgent state' ($r1 -and $r1.status -eq 'waiting' -and @($r1.pids).Count -eq 2 -and $r1.rank -eq 0) "$($r1.status) $(@($r1.pids) -join ',')"
Check 'its row: project, title, newest prompt, what it waits on' ($r1.project -eq 'projO' -and $r1.title -eq 'Loader fixes' -and $r1.prompt -eq 'fix the loader' -and $r1.stateText -like 'permission *') "$($r1.project) | $($r1.title) | $($r1.prompt) | $($r1.stateText)"
Check 'where it runs, from the registry''s entrypoint: a VS Code panel' ($r1.where -eq 'vscode') "$($r1.where)"
# a rewrite that leaves the status alone (a limit reset rewrites them all)
# stamps statusUpdatedAt anew; the timer keeps the time the status began
$suDir = Join-Path $claudeHome 'sessions-su'
$null = New-Item -ItemType Directory -Force $suDir
$suWrite = { param($st, $at, $pad) [System.IO.File]::WriteAllText((Join-Path $suDir '901.json'), (@{ pid = 901; sessionId = 'su1'; status = $st; updatedAt = $at; statusUpdatedAt = $at; name = $pad } | ConvertTo-Json -Compress), $utf8) }
$suCache = @{}
& $suWrite 'busy' 1000 'a'
$su0 = @(Read-ChatqSessionRegistry $suDir $suCache)[0].StatusUpdatedAt
& $suWrite 'busy' 9000 'ab'
$su1 = @(Read-ChatqSessionRegistry $suDir $suCache)[0].StatusUpdatedAt
& $suWrite 'idle' 9500 'abc'
$su2 = @(Read-ChatqSessionRegistry $suDir $suCache)[0].StatusUpdatedAt
Check 'a registry rewrite in the same status keeps its time; a new status takes the new one' ($su0 -eq 1000 -and $su1 -eq 1000 -and $su2 -eq 9500) "$su0 $su1 $su2"
$wS = @(
    [pscustomobject]@{ SessionId = 'e-vs'; Pid = 1; Status = 'idle'; Cwd = 'C:\p\one'; StatusUpdatedAt = 1; Entrypoint = 'claude-vscode' }
    [pscustomobject]@{ SessionId = 'e-cli'; Pid = 2; Status = 'idle'; Cwd = 'C:\p\two'; StatusUpdatedAt = 1; Entrypoint = 'cli' }
    [pscustomobject]@{ SessionId = 'e-none'; Pid = 3; Status = 'idle'; Cwd = 'C:\p\three'; StatusUpdatedAt = 1 }
    # claude -p, chatq's queued prompt among them: a run, not a terminal
    [pscustomobject]@{ SessionId = 'e-sdk'; Pid = 4; Status = 'busy'; Cwd = 'C:\p\five'; StatusUpdatedAt = 1; Entrypoint = 'sdk-cli' }
    [pscustomobject]@{ SessionId = 'e-ts'; Pid = 5; Status = 'busy'; Cwd = 'C:\p\six'; StatusUpdatedAt = 1; Entrypoint = 'sdk-ts' }
    # a run going in beside a window's copy wins the mark, whichever comes first
    [pscustomobject]@{ SessionId = 'e-both'; Pid = 6; Status = 'idle'; Cwd = 'C:\p\seven'; StatusUpdatedAt = 1; Entrypoint = 'claude-vscode' }
    [pscustomobject]@{ SessionId = 'e-both'; Pid = 7; Status = 'busy'; Cwd = 'C:\p\seven'; StatusUpdatedAt = 1; Entrypoint = 'sdk-cli' }
)
$wT = @{ 'e-vs' = @{ Path = 'x'; AiTitle = 'a' }; 'e-cli' = @{ Path = 'x'; AiTitle = 'b' }; 'e-none' = @{ Path = 'x'; AiTitle = 'c' }; 'e-sdk' = @{ Path = 'x'; AiTitle = 'd' }
    'e-ts' = @{ Path = 'x'; AiTitle = 'e' }; 'e-both' = @{ Path = 'x'; AiTitle = 'f' } }
$wJ = @([pscustomobject]@{ First = 'x'; Job = [pscustomobject]@{ id = 'jw'; seq = 1; state = 'queued'; provider = 'claude'; sessionId = 'gone'; title = 't'; cwd = 'C:\p\four'; createdAt = $null } })
$wR = @(Get-ChatOverlayRows -Sessions $wS -Texts $wT -Jobs $wJ)
$wOf = { param($k) [string](@($wR | Where-Object { $_.key -eq $k })[0].where) }
Check 'claude-vscode is a VS Code panel, an SDK entrypoint (claude -p) a run, any other a terminal, none nothing; a run beside a window wins; a job runs nowhere' (
    (& $wOf 's:e-vs') -eq 'vscode' -and (& $wOf 's:e-cli') -eq 'terminal' -and (& $wOf 's:e-none') -eq '' -and (& $wOf 'j:jw') -eq '' -and
    (& $wOf 's:e-sdk') -eq 'run' -and (& $wOf 's:e-ts') -eq 'run' -and (& $wOf 's:e-both') -eq 'run' -and
    (Get-ChatOverlayWhere 'sdk-py') -eq 'run' -and (Get-ChatOverlayWhere 'SDK-CLI') -eq 'terminal') (($wR | ForEach-Object { "$($_.key)=$($_.where)" }) -join ' ')
Check 'a rename wins over the generated title' ((& $row $idO4).title -eq $tCustom) (& $row $idO4).title
Check 'a working chat with no transcript yet shows the registry name' ((& $row $idO6).title -eq 'fresh-chat-1a')
Check 'an idle one with none - a new chat tab - has no row' (-not (& $row $idO7))
$ranks = @($rows | ForEach-Object { [int]$_.rank })
Check 'rows run most urgent first' ((($ranks | Sort-Object) -join ',') -eq ($ranks -join ',')) ($ranks -join ',')
# the transcript grew: only the new part is read
[System.IO.File]::AppendAllText($pO1, ((@((OvUser 'now the tests'), (OvReply), (OvLast 'now the tests'), (OvTitle 'Loader fixes and tests'), (OvTail)) -join "`n") + "`n"), $utf8)
$script:ChatOverlayBytesRead = 0
$rows = @(& $ovRows)
$r1 = & $row $idO1
Check 'a transcript that grew is read from where it was, no further' ($r1.prompt -eq 'now the tests' -and $r1.title -eq 'Loader fixes and tests' -and $script:ChatOverlayBytesRead -lt 70000) "$($r1.prompt) | $($r1.title) | $($script:ChatOverlayBytesRead)"
Remove-Item -LiteralPath (Join-Path $sessDir '112.json')
$rows = @(& $ovRows)
Check 'a window closing leaves the chat''s other one' (@((& $row $idO1).pids).Count -eq 1)

# the watcher's own reader of the registry, when claude agents cannot run
$was = $env:CHATQ_CLAUDE
$env:CHATQ_CLAUDE = Join-Path $sb 'no-such-claude.exe'
$liveS = @(Get-ChatqLiveSessions $claudeHome)
$env:CHATQ_CLAUDE = $was
$w1 = @($liveS | Where-Object { $_.SessionId -eq $idO1 })[0]
Check 'the watcher''s fallback reads the same registry, waitingFor and all' ($w1 -and $w1.WaitingFor -eq 'permission' -and -not @($liveS | Where-Object { $_.SessionId -eq $idO2 })) "$(@($liveS).Count) $($w1.WaitingFor)"

# a status word this version does not know reads busy, the word kept beside it
$swDir = Join-Path $sb 'status-words'
New-Item -ItemType Directory -Force (Join-Path $swDir 'sessions') | Out-Null
$swWords = 'busy', 'waiting', 'idle', 'shell', 'Busy', '', $null, 'compacting'
for ($i = 0; $i -lt $swWords.Count; $i++) {
    $o = [ordered]@{ pid = 700 + $i; sessionId = "sw-$i" }
    if ($null -ne $swWords[$i]) { $o.status = $swWords[$i] }
    [System.IO.File]::WriteAllText((Join-Path $swDir "sessions\$(700 + $i).json"), ($o | ConvertTo-Json -Compress), $utf8)
}
$swGot = (@(Read-ChatqSessionRegistry (Join-Path $swDir 'sessions') | Sort-Object Pid | ForEach-Object { "$($_.Status)/$(Get-ChatField $_ 'StatusWord')" }) -join ' ')
Check 'the registry: a status word not known reads busy, the word kept; busy, waiting, idle, shell, Busy, empty and none as written' ($swGot -ceq 'busy/ waiting/ idle/ shell/ Busy/ / / busy/compacting') $swGot
Set-OvSession 889 $idO3 'compacting' 1
$was = $env:CHATQ_CLAUDE
$env:CHATQ_CLAUDE = Join-Path $sb 'no-such-claude.exe'
$swLive = @(Get-ChatqLiveSessions $claudeHome | Where-Object { $_.Pid -eq 889 })[0]
$env:CHATQ_CLAUDE = $was
Check 'the watcher''s fallback passes the word and the version on' ($swLive.Status -eq 'busy' -and $swLive.StatusWord -eq 'compacting') "$($swLive.Status) $($swLive.StatusWord)"
$env:FAKE_AGENTS = '[{"pid":1,"sessionId":"' + $idO3 + '","kind":"interactive","status":"compacting","version":"2.1.400"}]'
$swAg = @(Get-ChatqLiveSessions $claudeHome)[0]
Remove-Item env:FAKE_AGENTS
Check 'so does what claude agents answers' ($swAg.Status -eq 'busy' -and $swAg.StatusWord -eq 'compacting' -and $swAg.Version -eq '2.1.400') "$($swAg.Status) $($swAg.StatusWord) $($swAg.Version)"
if ($suiteCli) {
    # the exe's process list is procs.json: the chat's process is in it
    $script:CliClaude[889] = $true; Save-CliProcs
    $swDoc = @(Get-DoctorLines | Where-Object { $_.Text -like 'Claude Code says a chat is "compacting"*' })
    Check 'chatdoctor warns of it' ($swDoc.Count -eq 1 -and $swDoc[0].Tag -eq 'warn') "$($swDoc.Count)"
    $script:CliClaude.Remove(889); Save-CliProcs
}
Remove-Item -LiteralPath (Join-Path $sessDir '889.json')
Check 'and says nothing once no chat has such a word' (-not @(Get-DoctorLines | Where-Object { $_.Text -like 'Claude Code says a chat is*' }).Count)

# the same session test, against a real process
$node = Get-Command node -CommandType Application -EA SilentlyContinue | Select-Object -First 1
if ($node) {
    $script:ChatqAliveSeam = $null
    $np = Start-Process -FilePath $node.Source -ArgumentList '-e', '"setTimeout(function () {}, 60000)"' -PassThru -WindowStyle Hidden
    Start-Sleep -Milliseconds 800
    $np.Refresh()
    $ft = $np.StartTime.ToFileTimeUtc()
    $sa = [DateTimeOffset]::new($np.StartTime).ToUnixTimeMilliseconds()
    $mk = { param($ps, $at, $dom = "win32:$([Environment]::MachineName)") [pscustomobject]@{ Pid = $np.Id; ProcStart = $ps; StartedAt = $at; PidDomain = $dom } }
    Check 'a process that started when its entry says is that session' (Test-ChatqSessionAlive (& $mk "$ft" $sa))
    Check 'procStart an hour off is some other process' (-not (Test-ChatqSessionAlive (& $mk "$($ft - 36000000000)" $sa)))
    Check 'so is one started long after the session did - a reused pid' (-not (Test-ChatqSessionAlive (& $mk $null ($sa - 3600000))))
    Check 'a macOS-style date procStart is not held against it' (Test-ChatqSessionAlive (& $mk 'Tue Sep 23 10:00:00 2026' $sa))
    Check 'nor is another machine''s entry this one' (-not (Test-ChatqSessionAlive (& $mk "$ft" $sa 'win32:some-other-host')))
    Stop-Process -Id $np.Id -Force -EA SilentlyContinue
    $script:ChatqAliveSeam = { param($e) $e.Pid -ne 444 }
}
else { Write-Host '  skip  real-process session checks - no node here' -ForegroundColor Yellow }

# merging and order, on the pure function
$tnow = Get-Date
$ago = { param($m) [DateTimeOffset]::new($tnow.AddMinutes(-$m)).ToUnixTimeMilliseconds() }
$S = @(
    [pscustomobject]@{ SessionId = 'w-old'; Pid = 1; Status = 'waiting'; Cwd = 'C:\p\one'; StatusUpdatedAt = (& $ago 30) }
    [pscustomobject]@{ SessionId = 'w-new'; Pid = 2; Status = 'waiting'; Cwd = 'C:\p\two'; StatusUpdatedAt = (& $ago 5) }
    [pscustomobject]@{ SessionId = 'b-old'; Pid = 3; Status = 'busy'; Cwd = 'C:\p\three'; StatusUpdatedAt = (& $ago 20) }
    [pscustomobject]@{ SessionId = 'b-new'; Pid = 4; Status = 'busy'; Cwd = 'C:\p\four'; StatusUpdatedAt = (& $ago 2) }
    [pscustomobject]@{ SessionId = 'i-1'; Pid = 5; Status = 'idle'; Cwd = 'C:\p\five'; StatusUpdatedAt = (& $ago 60) }
    [pscustomobject]@{ SessionId = 'i-2'; Pid = 6; Status = 'idle'; Cwd = 'C:\p\six'; StatusUpdatedAt = (& $ago 10) }
    [pscustomobject]@{ SessionId = 'i-2'; Pid = 7; Status = 'busy'; Cwd = 'C:\p\six'; StatusUpdatedAt = (& $ago 1) }
)
$T = @{}
foreach ($k in 'w-old', 'w-new', 'b-old', 'b-new', 'i-1', 'i-2') { $T[$k] = @{ Path = 'x'; AiTitle = "title $k"; Prompt = "prompt $k" } }
$stamp = { param($m) $tnow.AddMinutes(-$m).ToUniversalTime().ToString('o') }
$J = @(
    [pscustomobject]@{ First = 'for an open chat'; Job = [pscustomobject]@{ id = 'j1'; seq = 1; state = 'queued'; provider = 'claude'; sessionId = 'i-1'; title = 'title i-1'; cwd = 'C:\p\five'; createdAt = (& $stamp 50) } }
    [pscustomobject]@{ First = 'for a closed one'; Job = [pscustomobject]@{ id = 'j2'; seq = 2; state = 'queued'; provider = 'claude'; sessionId = 'closed-1'; title = 'Closed chat'; cwd = 'C:\p\seven'; createdAt = (& $stamp 40) } }
    [pscustomobject]@{ First = 'for codex'; Job = [pscustomobject]@{ id = 'j3'; seq = 3; state = 'queued'; provider = 'codex'; sessionId = 'cx'; title = 'Codex chat'; cwd = 'C:\p\eight'; createdAt = (& $stamp 30) } }
    [pscustomobject]@{ First = 'parked'; Job = [pscustomobject]@{ id = 'j4'; seq = 4; state = 'needs-input'; provider = 'claude'; sessionId = 'closed-2'; title = 'Parked'; cwd = 'C:\p\nine'; endedAt = (& $stamp 15); result = [pscustomobject]@{ reason = 'asked to edit' } } }
    [pscustomobject]@{ First = 'running'; Job = [pscustomobject]@{ id = 'j5'; seq = 5; state = 'running'; provider = 'claude'; sessionId = 'closed-3'; title = 'Running one'; cwd = 'C:\p\ten'; startedAt = (& $stamp 3) } }
)
$R = @(Get-ChatOverlayRows -Sessions $S -Texts $T -Jobs $J -Eta @{ j1 = '17:10'; j2 = 'after #1'; j3 = 'next' } -Now $tnow)
$want = 's:w-old,j:j4,s:w-new,s:i-2,s:b-new,s:b-old,j:j5,s:i-1,j:j2,j:j3'
Check 'waiting oldest first, then working, running, idle newest first, queued in order' (($R.key -join ',') -eq $want) ($R.key -join ',')
$ri1 = @($R | Where-Object { $_.key -eq 's:i-1' })[0]
Check 'a prompt queued for an open chat rides on its row' ($ri1.job.seq -eq 1 -and $ri1.stateText -like '#1 sends 17:10*idle*' -and -not @($R | Where-Object { $_.key -eq 'j:j1' })) $ri1.stateText
$ri2 = @($R | Where-Object { $_.key -eq 's:i-2' })[0]
Check 'the second window''s state wins when it is the more urgent' ($ri2.status -eq 'busy' -and (@($ri2.pids) -join ',') -eq '6,7') "$($ri2.status) $(@($ri2.pids) -join ',')"
Check 'a job row says what it is and carries its first line' ((@($R | Where-Object { $_.key -eq 'j:j2' })[0].stateText -eq '#2 after #1') -and (@($R | Where-Object { $_.key -eq 'j:j2' })[0].prompt -eq 'for a closed one'))
# an old chat just opened: its new process's entry says a minute ago, its
# transcript last said anything 70 minutes ago - an idle row's time is that;
# a working one keeps the entry's
$ROp = @(Get-ChatOverlayRows -Now $tnow -Texts @{ 'o-1' = @{ Path = 'x'; AiTitle = 'Old'; ActiveAt = (& $ago 70) }; 'o-2' = @{ Path = 'x'; AiTitle = 'Busy'; ActiveAt = (& $ago 70) } } -Sessions @(
        [pscustomobject]@{ SessionId = 'o-1'; Pid = 11; Status = 'idle'; Cwd = 'C:\p\old'; StatusUpdatedAt = (& $ago 1) }
        [pscustomobject]@{ SessionId = 'o-2'; Pid = 12; Status = 'busy'; Cwd = 'C:\p\old'; StatusUpdatedAt = (& $ago 1) }))
$ro1 = @($ROp | Where-Object { $_.key -eq 's:o-1' })[0]
$ro2 = @($ROp | Where-Object { $_.key -eq 's:o-2' })[0]
Check 'an old chat just opened is idle since it last said anything, not since its process started' (
    $ro1.since -eq (& $ago 70) -and $ro2.since -eq (& $ago 1)) "$($ro1.since) / $($ro2.since) vs $(& $ago 70)"
# cut off by the limit or a 529: an open idle chat takes the state, one not
# open gets a row, one a job is queued for leaves it to the job
$resetAt = $tnow.AddMinutes(90)
$C = @(
    [pscustomobject]@{ Id = 'i-1'; Title = 'title i-1'; Why = 'limit'; ResetsAt = $resetAt; At = $tnow.AddMinutes(-60); Cwd = 'C:\p\five' }
    [pscustomobject]@{ Id = 'b-new'; Title = 'title b-new'; Why = 'limit'; ResetsAt = $resetAt; At = $tnow.AddMinutes(-2); Cwd = 'C:\p\four' }
    [pscustomobject]@{ Id = 'gone-1'; Title = 'Stopped at the limit'; Why = 'limit'; ResetsAt = $resetAt; At = $tnow.AddMinutes(-30); Cwd = 'C:\p\eleven'; Path = 'C:\x.jsonl' }
    [pscustomobject]@{ Id = 'gone-2'; Title = 'Stopped by a 529'; Why = 'overloaded'; ResetsAt = $null; At = $tnow.AddMinutes(-20); Cwd = 'C:\p\twelve' }
    [pscustomobject]@{ Id = 'closed-1'; Title = 'Closed chat'; Why = 'limit'; ResetsAt = $resetAt; At = $tnow.AddMinutes(-45); Cwd = 'C:\p\seven' }
)
$S2 = @($S | Where-Object { $_.SessionId -ne 'i-1' }) + @([pscustomobject]@{ SessionId = 'i-3'; Pid = 8; Status = 'idle'; Cwd = 'C:\p\five'; StatusUpdatedAt = (& $ago 60) })
$C[0].Id = 'i-3'
$T['i-3'] = @{ Path = 'x'; AiTitle = 'title i-3'; Prompt = 'prompt i-3' }
$RC = @(Get-ChatOverlayRows -Sessions $S2 -Texts $T -Jobs $J -Eta @{ j1 = '17:10'; j2 = 'after #1'; j3 = 'next' } -Now $tnow -CutOff $C)
$r3 = @($RC | Where-Object { $_.key -eq 's:i-3' })[0]
$rg1 = @($RC | Where-Object { $_.key -eq 'c:gone-1' })[0]
$rg2 = @($RC | Where-Object { $_.key -eq 'c:gone-2' })[0]
$rbn = @($RC | Where-Object { $_.key -eq 's:b-new' })[0]
$firstCut = [array]::IndexOf(@($RC.key), 'c:gone-2')
# run after 22:30, the reset falls on tomorrow, and says its day
$resetSays = if ($resetAt.Date -eq $tnow.Date) { $resetAt.ToString('HH:mm', [System.Globalization.CultureInfo]::InvariantCulture) } else { $resetAt.ToString('ddd HH:mm', [System.Globalization.CultureInfo]::InvariantCulture) }
Check 'cut off: an open idle chat says when the limit resets; a working one has moved on' (
    $r3.status -eq 'cutoff' -and $r3.rank -eq 0.5 -and $r3.stateText -eq "cut off - resets $resetSays" -and $rbn.status -eq 'busy') "$($r3.status) $($r3.stateText) / $($rbn.status)"
Check 'one not open gets a row of its own - a 529 says what it waits on - and a queued continue replaces it' (
    $rg1.kind -eq 'cutoff' -and $rg1.project -eq 'eleven' -and $rg2.stateText -eq '529 - waits for Claude' -and -not @($RC | Where-Object { $_.key -eq 'c:closed-1' }) -and
    $firstCut -gt [array]::IndexOf(@($RC.key), 's:w-new') -and $firstCut -lt [array]::IndexOf(@($RC.key), 's:b-new')) ($RC.key -join ',')
Check 'and when the limit is over it says so' ((Format-ChatOverlayCutOff ([pscustomobject]@{ Why = 'limit'; ResetsAt = $tnow.AddMinutes(-5) }) $tnow) -eq 'cut off - limit over')
# native/vectors/overlay-events.json, written by hand: the rows each pass
# of Get-ChatOverlayRows makes - a cut-off's stop among them - which the
# native panel's events.rs reads its lines' events from (cargo test there)
$evAt = { param($v) if ($null -eq $v) { $null } else { [DateTimeOffset]::FromUnixTimeMilliseconds([int64]$v).UtcDateTime } }
$evVec = [IO.File]::ReadAllText((Join-Path $root 'native\vectors\overlay-events.json'), $utf8) | ConvertFrom-Json
$evBad = New-Object System.Collections.Generic.List[string]
$evN = 0
foreach ($evC in @($evVec.cases)) {
    foreach ($evSide in 'before', 'after') {
        $evN++
        $evIn = $evC.input.$evSide
        $evS = @(foreach ($evX in @($evIn.sessions)) { if ($evX) { $evO = [pscustomobject]@{ SessionId = $evX.SessionId; Pid = [int]$evX.Pid; Status = $evX.Status; Cwd = $evX.Cwd; StatusUpdatedAt = [int64]$evX.StatusUpdatedAt; Name = $evX.Name; WaitingFor = $evX.WaitingFor }; $evO } })
        $evCut = @(foreach ($evX in @($evIn.cutOff)) { if ($evX) { [pscustomobject]@{ Id = $evX.Id; Title = $evX.Title; Why = $evX.Why; Cause = $evX.Cause; At = (& $evAt $evX.At); ResetsAt = (& $evAt $evX.ResetsAt); Cwd = $evX.Cwd } } })
        $evJ = @(foreach ($evX in @($evIn.jobs)) {
                if ($evX) {
                    $evJob = $evX.Job
                    [pscustomobject]@{ First = $evX.First; Job = [pscustomobject]@{ id = $evJob.id; seq = [int]$evJob.seq; state = $evJob.state; provider = $evJob.provider; sessionId = $evJob.sessionId; cwd = $evJob.cwd; title = $evJob.title
                            createdAt = (& $evAt $evJob.createdAt); startedAt = (& $evAt $evJob.startedAt); endedAt = $null } }
                }
            })
        $evRows = @(Get-ChatOverlayRows -Sessions $evS -CutOff $evCut -Jobs $evJ -Now (& $evAt $evIn.now))
        $evWant = @($evC.expect.$evSide)
        $evGot = @(foreach ($evR in $evRows) {
                $evSeq = if ($evR.job) { [int]$evR.job.seq } else { $null }
                $evStop = if ($evR.PSObject.Properties['stop']) { [string]$evR.stop } else { $null }
                "$($evR.key) $($evR.status) $([int64]$evR.since) stop=$evStop seq=$evSeq" + $(if ($evR.status -eq 'waiting') { " detail=$($evR.detail)" } else { '' }) + $(if ($evR.status -eq 'cutoff') { " resetsAt=$($evR.resetsAt)" } else { '' })
            })
        $evWantS = @(foreach ($evW in $evWant) {
                "$($evW.key) $($evW.status) $([int64]$evW.since) stop=$($evW.stop) seq=$($evW.seq)" + $(if ($evW.status -eq 'waiting') { " detail=$($evW.detail)" } else { '' }) + $(if ($evW.status -eq 'cutoff') { " resetsAt=$($evW.resetsAt)" } else { '' })
            })
        if (($evGot -join '|') -cne ($evWantS -join '|')) { $evBad.Add("$($evC.name) $($evSide): $($evGot -join '|') / want $($evWantS -join '|')") }
    }
}
Check "the rows of all $evN passes of native/vectors/overlay-events.json, a cut-off's stop among them, as the file says" ($evN -ge 20 -and -not $evBad.Count) ($evBad -join '; ')
# rows with each queued job's send time (Get-ChatqEta -SendAt)
$sendAt = $tnow.AddMinutes(12)
$RS = @(Get-ChatOverlayRows -Sessions $S2 -Texts $T -Jobs $J -Eta @{ j1 = '17:10'; j2 = 'after #1'; j3 = '17:22' } -Now $tnow -CutOff $C -SendAt @{ j3 = $sendAt })
$rsOf = { param($k) @($RS | Where-Object { $_.key -eq $k })[0] }
$resetMs = ConvertTo-ChatOverlayMs $resetAt
# and the words beside it: the state text with no age
$wB = & $rsOf 's:b-new'
$wJ = & $rsOf 'j:j2'
$wC = & $rsOf 's:i-3'
Check 'every row carries its state words: its state text with no age, a queued prompt it carries in them' (
    $wB.stateWords -eq 'working' -and $wB.stateText -like 'working ?*' -and $wJ.stateWords -eq '#2 after #1' -and $wJ.stateText -eq '#2 after #1' -and
    $wC.stateWords -eq "cut off - resets $resetSays" -and $wC.stateText -eq $wC.stateWords -and $ri1.stateWords -like '#1 sends 17:10 * idle' -and
    $ri1.stateText.StartsWith("$($ri1.stateWords) ") -and $ri1.stateText.Length -gt $ri1.stateWords.Length + 1) "'$($wB.stateWords)' '$($wJ.stateWords)' '$($wC.stateWords)' '$($ri1.stateWords)' / '$($ri1.stateText)'"
Check 'a cut-off''s reset for its clock: the limit''s, none for a 529 or a restart' (
    (Get-ChatOverlayCutOffReset $C[2]) -eq $resetMs -and $null -eq (Get-ChatOverlayCutOffReset $C[3]) -and
    $null -eq (Get-ChatOverlayCutOffReset ([pscustomobject]@{ Why = 'restart'; ResetsAt = $resetAt })))
# VS Code tabs with no process (the open-tabs files): each a row as an idle
# open chat's once its transcript was found - none where a process holds its
# chat, or with no transcript - and taking a cut-off and a job as that would
$tbT = $T.Clone()
$tbAt = $tnow.AddMinutes(-7)
$tbT['t-1'] = @{ Path = 'x'; AiTitle = 'title t-1'; Prompt = 'prompt t-1'; PromptKind = 'last'; Mode = 'plan'; Mtime = $tnow.AddMinutes(-1); ActiveAt = (ConvertTo-ChatOverlayMs $tbAt) }
$tbT['t-2'] = @{ Path = $null; Mtime = $null }
$tbT['t-3'] = @{ Path = 'x'; AiTitle = 'title t-3'; Mtime = $tnow.AddMinutes(-90) }
$tbT['closed-1'] = @{ Path = 'x'; AiTitle = 'Closed chat'; Mtime = $tnow.AddMinutes(-40) }
$tbTab = { param($sid, $cwd) [pscustomobject]@{ SessionId = $sid; Cwd = $cwd; Label = "label $sid"; Window = 'projT'; HostPid = 1 } }
$tbTabs = @((& $tbTab 't-1' 'C:\p\tabbed'), (& $tbTab 't-2' 'C:\p\tabbed'), (& $tbTab 'i-2' 'C:\p\six'), (& $tbTab 't-3' 'C:\p\cut'), (& $tbTab 't-4' 'C:\p\none'),
    (& $tbTab 'closed-1' 'C:\p\seven'))
$tbC = @([pscustomobject]@{ Id = 't-3'; Title = 'title t-3'; Why = 'limit'; ResetsAt = $resetAt; At = $tnow.AddMinutes(-90); Cwd = 'C:\p\cut' })
$TR = @(Get-ChatOverlayRows -Sessions $S -Texts $tbT -Jobs $J -Eta @{ j1 = '17:10'; j2 = 'after #1'; j3 = 'next' } -Now $tnow -CutOff $tbC -Tabs $tbTabs)
$tr1 = @($TR | Where-Object { $_.key -eq 's:t-1' })[0]
Check 'a VS Code tab with no process: a row as an idle open chat''s - no pids, where vscode, its time when the transcript last said anything (not its write time), its text, and tab' (
    $tr1 -and $tr1.kind -eq 'session' -and $tr1.status -eq 'idle' -and $tr1.chat -eq 'idle' -and $tr1.rank -eq 3 -and @($tr1.pids).Count -eq 0 -and $tr1.where -eq 'vscode' -and
    $tr1.tab -eq $true -and $tr1.since -eq (ConvertTo-ChatOverlayMs $tbAt) -and $tr1.title -eq 'title t-1' -and $tr1.prompt -eq 'prompt t-1' -and $tr1.mode -eq 'plan' -and
    $tr1.project -eq 'tabbed' -and $tr1.cwd -eq 'C:\p\tabbed' -and -not $tr1.unread -and $tr1.stateText -like 'idle*' -and
    [array]::IndexOf(@($TR.key), 's:t-1') -lt [array]::IndexOf(@($TR.key), 's:i-1')) ($tr1 | ConvertTo-Json -Compress -Depth 4)
$tri2 = @($TR | Where-Object { $_.sessionId -eq 'i-2' })
Check 'a tab whose chat a process holds keeps that one''s row; one with no transcript found, or none looked for, gets none' (
    $tri2.Count -eq 1 -and (@($tri2[0].pids) -join ',') -eq '6,7' -and -not (Get-ChatField $tri2[0] 'tab') -and
    -not @($TR | Where-Object { $_.sessionId -in 't-2', 't-4' }).Count) ($TR.key -join ',')
$tr3 = @($TR | Where-Object { $_.key -eq 's:t-3' })[0]
$trC = @($TR | Where-Object { $_.key -eq 's:closed-1' })[0]
Check 'a tab''s row takes a cut-off and a queued prompt as an idle open chat''s does: the cut-off its state, the job on it' (
    $tr3.status -eq 'cutoff' -and $tr3.rank -eq 0.5 -and $tr3.stateText -eq "cut off - resets $resetSays" -and $tr3.tab -and -not @($TR | Where-Object { $_.key -eq 'c:t-3' }).Count -and
    $trC.job.seq -eq 2 -and $trC.tab -and $trC.status -eq 'idle' -and -not @($TR | Where-Object { $_.key -eq 'j:j2' }).Count) ($TR.key -join ',')
# a job's watch tab (provider, job, state, title, endedAt on the tab): a
# Codex chat's row needs no transcript text and says how the job ended where
# it would say idle; none while a queued or running job holds its chat; a
# Claude one still needs its text. A plain tab has neither watchJob nor ended.
$wtAt = $tnow.AddMinutes(-5)
$wtTab = { param($sid, $cwd, $label, $prov, $job, $state, $title, $endedAt)
    [pscustomobject]@{ SessionId = $sid; Cwd = $cwd; Label = $label; Window = 'projT'; HostPid = 1; Front = $false; Provider = $prov; Job = $job; State = $state; Title = $title; EndedAt = $endedAt } }
$wtJob = { param($id, $seq, $state, $sid, $prov) [pscustomobject]@{ Job = [pscustomobject]@{ id = $id; seq = $seq; state = $state; provider = $prov; sessionId = $sid; title = "job $id"; cwd = 'C:\jobs'; createdAt = $tnow.AddMinutes(-3).ToUniversalTime().ToString('o'); startedAt = $tnow.AddMinutes(-3).ToUniversalTime().ToString('o') }; First = 'x' } }
$wtT = @{ 'wt-cl' = @{ Path = 'x'; AiTitle = 'claude watch title'; Prompt = 'a prompt'; PromptKind = 'last'; Mtime = $tnow.AddMinutes(-1); ActiveAt = (ConvertTo-ChatOverlayMs $tnow.AddMinutes(-20)) }
    'wt-plain' = @{ Path = 'x'; AiTitle = 'plain'; Mtime = $tnow.AddMinutes(-2) }; 'wt-cx' = @{ Path = 'x'; AiTitle = 'never read for a Codex row'; Prompt = 'nor this' } }
$wtTabs = @((& $wtTab 'wt-cx' 'C:\p\codex' 'tab label' 'codex' 'cj1' 'done' 'Codex   job title' (ConvertTo-ChatOverlayMs $wtAt)),
    (& $wtTab 'wt-bare' 'C:\p\bare' 'Only the label' 'codex' 'cj2' 'failed' '' $null),
    (& $wtTab 'wt-nojob' 'C:\p\nojob' 'no job label' 'codex' '' '' 'no job title' $null),
    (& $wtTab 'wt-q' 'C:\p\q' 'queued label' 'codex' 'cj3' 'done' 'queued title' (ConvertTo-ChatOverlayMs $wtAt)),
    (& $wtTab 'wt-r' 'C:\p\r' 'running label' 'codex' 'cj4' 'done' 'running title' (ConvertTo-ChatOverlayMs $wtAt)),
    (& $wtTab 'wt-cl' 'C:\p\cl' 'claude label' 'claude' 'cj5' 'cancelled' 'ignored title' (ConvertTo-ChatOverlayMs $wtAt)),
    (& $wtTab 'wt-plain' 'C:\p\plain' 'plain label' '' '' '' '' $null))
$wtJobs = @((& $wtJob 'q1' 41 'queued' 'wt-q' 'codex'), (& $wtJob 'r1' 42 'running' 'WT-R' 'claude'))
$WR = @(Get-ChatOverlayRows -Sessions @() -Texts $wtT -Jobs $wtJobs -Eta @{} -Now $tnow -Tabs $wtTabs -Unread @{ 'wt-cx' = $true })
$wr1 = @($WR | Where-Object { $_.key -eq 's:wt-cx' })[0]
$wr2 = @($WR | Where-Object { $_.key -eq 's:wt-bare' })[0]
$wr3 = @($WR | Where-Object { $_.key -eq 's:wt-nojob' })[0]
$wrCl = @($WR | Where-Object { $_.key -eq 's:wt-cl' })[0]
$wrPl = @($WR | Where-Object { $_.key -eq 's:wt-plain' })[0]
Check 'a Codex job''s watch tab: a row with no transcript text - provider codex, idle, rank 3, the tab''s title and time, no prompt, tab, watchJob and ended, and the ended word where idle would be' (
    $wr1 -and $wr1.kind -eq 'session' -and $wr1.provider -eq 'codex' -and $wr1.status -eq 'idle' -and $wr1.chat -eq 'idle' -and $wr1.rank -eq 3 -and $wr1.title -eq 'Codex job title' -and
    $null -eq $wr1.prompt -and $null -eq $wr1.promptKind -and $null -eq $wr1.detail -and $null -eq $wr1.mode -and $null -eq $wr1.job -and $wr1.since -eq (ConvertTo-ChatOverlayMs $wtAt) -and
    @($wr1.pids).Count -eq 0 -and $wr1.project -eq 'codex' -and $wr1.cwd -eq 'C:\p\codex' -and $wr1.where -eq 'vscode' -and $wr1.unread -and $wr1.tab -eq $true -and
    $wr1.watchJob -eq 'cj1' -and $wr1.ended -eq 'done' -and $wr1.stateText -match '^done (now|\d+m)$' -and $wr1.stateWords -eq 'done') ($wr1 | ConvertTo-Json -Compress -Depth 4)
Check 'a Codex watch tab with no title says its label, with no endedAt has no time, with no job id has no watchJob and no ended' (
    $wr2.title -eq 'Only the label' -and $null -eq $wr2.since -and $wr2.watchJob -eq 'cj2' -and $wr2.ended -eq 'failed' -and $wr2.stateText -eq 'failed' -and
    $wr3.title -eq 'no job title' -and $null -eq $wr3.since -and -not $wr3.PSObject.Properties['watchJob'] -and -not $wr3.PSObject.Properties['ended'] -and $wr3.stateText -eq 'idle') (
    @($wr2, $wr3) | ConvertTo-Json -Compress -Depth 4)
Check 'a Codex watch tab has no row beside a queued or running job of its chat (a session id in any case) - that job has its own' (
    -not @($WR | Where-Object { $_.key -in 's:wt-q', 's:wt-r' }).Count -and @($WR | Where-Object { $_.key -in 'j:q1', 'j:r1' }).Count -eq 2) ($WR.key -join ',')
Check 'a Claude watch tab still needs its text and says how its job ended; a plain Claude tab carries neither watchJob nor ended' (
    $wrCl.provider -eq 'claude' -and $wrCl.title -eq 'claude watch title' -and $wrCl.prompt -eq 'a prompt' -and $wrCl.watchJob -eq 'cj5' -and $wrCl.ended -eq 'cancelled' -and $wrCl.stateText -match '^cancelled \d+m$' -and
    -not $wrPl.PSObject.Properties['watchJob'] -and -not $wrPl.PSObject.Properties['ended'] -and $wrPl.stateText -like 'idle*' -and
    -not @(Get-ChatOverlayRows -Sessions @() -Texts @{} -Jobs @() -Eta @{} -Now $tnow -Tabs @((& $wtTab 'wt-cl' 'C:\p\cl' 'l' 'claude' 'cj5' 'done' '' $null))).Count) ($WR | ConvertTo-Json -Compress -Depth 3)
# a chat a limit cut, in a folder of its own; its limit record has no cwd
$ovCutDir = Join-Path $work 'cut project'
$null = New-Item -ItemType Directory -Path $ovCutDir -Force
$nlId = [guid]::NewGuid().ToString()
$nlUser = [ordered]@{ type = 'user'; message = [ordered]@{ role = 'user'; content = 'a limited one' }; uuid = [guid]::NewGuid().ToString()
    timestamp = (Get-Date).ToUniversalTime().ToString('o'); cwd = $ovCutDir; sessionId = $nlId } | ConvertTo-Json -Compress -Depth 5
$nlLimit = [ordered]@{ type = 'assistant'; uuid = [guid]::NewGuid().ToString(); timestamp = (Get-Date).ToUniversalTime().ToString('o'); sessionId = $nlId
    message = [ordered]@{ model = '<synthetic>'; role = 'assistant'; content = @([ordered]@{ type = 'text'; text = "You've hit your session limit" }) }
    quotaLimits = [ordered]@{ status = 'rejected'; resetsAt = [DateTimeOffset]::UtcNow.AddHours(2).ToUnixTimeSeconds(); rateLimitType = 'five_hour' }
    error = 'rate_limit'; isApiErrorMessage = $true } | ConvertTo-Json -Compress -Depth 6
$nl = @{ sessionId = $nlId; path = (New-OverlayChat $nlId @($nlUser, $nlLimit) $ovCutDir) }
# the scan the overlay runs every minute reads a transcript again only once it moved
$cutCache = @{}
$script:ChatqCutOffReads = 0
$cut1 = @(Get-ChatqCutOffChats @() -Cache $cutCache)
$reads1 = $script:ChatqCutOffReads
$cut2 = @(Get-ChatqCutOffChats @() -Cache $cutCache)
$reads2 = $script:ChatqCutOffReads - $reads1
$cutNl = @($cut1 | Where-Object { $_.Id -eq $nl.sessionId })[0]
Check 'the cut-off scan reads what moved and nothing else, and says where each chat ran' (
    $cut1.Count -ge 1 -and $cut2.Count -eq $cut1.Count -and $reads1 -ge 1 -and $reads2 -eq 0 -and $cutNl.Path -eq $nl.path -and $cutNl.Cwd -eq $ovCutDir) "$($cut1.Count) chats, $reads1 then $reads2 reads, $($cutNl.Cwd)"
# one working now is neither read nor listed - and, forgotten by the cache,
# is read on the next pass that does not skip it
$r0 = $script:ChatqCutOffReads
$cutSkip = @(Get-ChatqCutOffChats @() -Cache $cutCache -Skip @($nl.sessionId))
$readsSkip = $script:ChatqCutOffReads - $r0
$null = @(Get-ChatqCutOffChats @() -Cache $cutCache)
# it moved on: read again, only it, and off the list
$okRec = [ordered]@{ type = 'assistant'; uuid = [guid]::NewGuid().ToString(); timestamp = (Get-Date).ToUniversalTime().ToString('o'); sessionId = $nl.sessionId
    message = [ordered]@{ model = 'claude-fake-1'; role = 'assistant'; content = @([ordered]@{ type = 'text'; text = 'carried on' }) } } | ConvertTo-Json -Compress -Depth 6
[System.IO.File]::AppendAllText($nl.path, $okRec + "`n", $utf8)
$r0 = $script:ChatqCutOffReads
$cutMoved = @(Get-ChatqCutOffChats @() -Cache $cutCache)
$readsMoved = $script:ChatqCutOffReads - $r0
Check 'one working is neither read nor listed; one that moved on is read once more, and leaves' (
    $readsSkip -eq 0 -and $cutSkip.Count -eq $cut1.Count - 1 -and -not @($cutSkip | Where-Object { $_.Id -eq $nl.sessionId }) -and
    $readsMoved -eq 1 -and $cutMoved.Count -eq $cut1.Count - 1 -and -not @($cutMoved | Where-Object { $_.Id -eq $nl.sessionId })) "skip: $readsSkip reads, $($cutSkip.Count); moved: $readsMoved reads, $($cutMoved.Count) of $($cut1.Count)"

# commands, the lock, and the handoffs
$script:ChatOverlayStopWaitMs = 400
$script:OvSpawned = 0
$script:ChatOverlaySpawn = { $script:OvSpawned++; $true }
Remove-Item -LiteralPath $script:ChatOverlayCmdPath -Force -EA SilentlyContinue
$ovLock = [System.IO.File]::Open($script:ChatOverlayLockPath, 'OpenOrCreate', 'ReadWrite', 'None')
try {
    chatinstall *> $null
    chatuninstall *> $null
    $cmds = [System.IO.File]::ReadAllText($script:ChatOverlayCmdPath)
    # chatinstall's restart is chatq-cli's, so only with -Cli
    Check 'chatinstall and chatuninstall each tell it' (-not $suiteCli -or ($cmds -match ' restart\n' -and $cmds -match ' stop\n')) ($cmds -replace "`n", ' | ')
}
finally { $ovLock.Dispose() }
Remove-Item -LiteralPath $script:ChatOverlayCmdPath -Force -EA SilentlyContinue
$launchC = Get-ChatOverlayLaunch -Open console -UiExe 'C:\x\chatq-overlay.exe'
Check 'a start with the console open passes it on, to the exe and to the watch of the start' (
    $launchC.Command -like '*--open console*' -and $launchC.Command -like "*Watch-ChatOverlayRustStart `$p *-Open 'console'*") "$($launchC.Command)"
# config.json's overlay block written
function Set-OvConfig([hashtable]$Values) {
    $cfg = Get-ChatqConfig
    $o = if ($cfg.PSObject.Properties['overlay'] -and $cfg.overlay) { $cfg.overlay } else { [pscustomobject]@{} }
    foreach ($k in $Values.Keys) { Set-ChatqProp $o $k $Values[$k] }
    Set-ChatqProp $cfg 'overlay' $o
    Save-ChatqJson $script:ChatqConfigPath $cfg -Private
}
# a close by hand as the Rust host keeps it: overlay-state.json, this sign-in
function Set-OvClosed {
    $st = Read-ChatOverlayState
    Set-ChatqProp $st 'closedSignIn' (Get-ChatqSignInAt)
    Save-ChatOverlayState $st
}
Set-OvConfig @{ autoStart = $true }
Check 'autoStart true in config.json is read at shell start' ((Get-ChatqConfig).overlay.autoStart -eq $true -and (Test-ChatOverlayAutoStart))
Set-OvConfig @{ autoStart = $false }
$offKept = (Get-ChatqConfig).overlay.autoStart -eq $false -and -not (Test-ChatOverlayAutoStart)
# Start-ChatOverlayAuto, what a shell and each VS Code window run: one line,
# and the launch's own words kept off it
$script:ChatOverlaySpawn = { $script:OvSpawned++; Write-Host 'launch noise'; $true }
$script:OvSpawned = 0
$auOff = @(Start-ChatOverlayAuto *>&1 | ForEach-Object { "$_" })
$auOffN = $script:OvSpawned
Check 'autoStart false is honoured: off, nothing started' ($offKept -and ($auOff -join '|') -eq 'off' -and $auOffN -eq 0) "$offKept $($auOff -join '|') $auOffN"
# autoStart vscode: kept as the word, on to every reader - a VS Code
# window's Start-ChatOverlayAuto starts it - but a shell's start, which asks
# Test-ChatOverlayVsCodeOnly first (the duty gate's cases are in
# tests/sections/lazy-shell.ps1)
Set-OvConfig @{ autoStart = 'vscode' }
$vsKept = (Get-ChatqConfig).overlay.autoStart
$vsOnly = Test-ChatOverlayVsCodeOnly
$vsOn = (Get-ChatOverlayConfig).autoStart -eq $true -and (Test-ChatOverlayAutoStart)
$vsGo = @(Start-ChatOverlayAuto *>&1 | ForEach-Object { "$_" })
$vsGoN = $script:OvSpawned
Set-OvConfig @{ autoStart = $true }
$vsOnAgain = Test-ChatOverlayVsCodeOnly
Check 'autoStart vscode reads as on, and a VS Code window starts it; true lifts it' (
    $vsKept -eq 'vscode' -and $vsOnly -and $vsOn -and
    ($vsGo -join '|') -eq 'started' -and $vsGoN -eq 1 -and -not $vsOnAgain) "$vsKept $vsOnly $vsOn / $($vsGo -join '|') $vsGoN / $vsOnAgain"
$script:OvSpawned = 0
# a shell started to run a command: none of the duties
$scr = [ordered]@{
    'none' = @(); '-NoLogo' = @('-NoLogo'); '-Command' = @('-Command', 'Get-Date'); '-command lower' = @('-command', 'x')
    '-c' = @('-c', 'x'); '/Command' = @('/Command', 'x'); '-com' = @('-com', 'x'); '-File' = @('-File', 'a.ps1'); '-f' = @('-f', 'a.ps1')
    '-EncodedCommand' = @('-EncodedCommand', 'AA=='); '-ec' = @('-ec', 'AA=='); '-e' = @('-e', 'AA=='); '-enc' = @('-enc', 'AA==')
    '--command' = @('--command', 'x'); '-NoProfile -Command' = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-Command', 'x')
    '-NoExit -Command' = @('-noexit', '-command', 'x'); '-noe -c' = @('-noe', '-c', 'x'); '-Command then -NoExit' = @('-Command', 'x', '-NoExit')
    '-ExecutionPolicy' = @('-ExecutionPolicy', 'Bypass'); '-ex' = @('-ex', 'Bypass'); '-config' = @('-config', 'x'); '-no' = @('-no')
    '-fi' = @('-fi', 'a.ps1'); '-en' = @('-en', 'AA=='); '-co' = @('-co', 'x'); '-NonInteractive' = @('-NonInteractive')
}
$scrWant = 'none=False,-NoLogo=False,-Command=True,-command lower=True,-c=True,/Command=True,-com=True,-File=True,-f=True,-EncodedCommand=True,-ec=True,-e=True,-enc=True,--command=True,-NoProfile -Command=True,-NoExit -Command=False,-noe -c=False,-Command then -NoExit=True,-ExecutionPolicy=False,-ex=False,-config=False,-no=False,-fi=True,-en=True,-co=False,-NonInteractive=False'
$scrGot = @($scr.Keys | ForEach-Object { "$_=$(Test-ChatShellScripted -Arguments $scr[$_])" }) -join ','
Check 'Test-ChatShellScripted: -Command, -File, -EncodedCommand and their short forms are a script, -NoExit before them a shell' ($scrGot -eq $scrWant) $scrGot
Set-OvConfig @{ autoStart = $true }
$ovLock = [System.IO.File]::Open($script:ChatOverlayLockPath, 'OpenOrCreate', 'ReadWrite', 'None')
try { $auRun = @(Start-ChatOverlayAuto *>&1 | ForEach-Object { "$_" }) } finally { $ovLock.Dispose() }
$auRunN = $script:OvSpawned
$auGo = @(Start-ChatOverlayAuto *>&1 | ForEach-Object { "$_" })
$auGoN = $script:OvSpawned
$script:ChatOverlaySpawn = { $script:OvSpawned++; $false }
$auBad = @(Start-ChatOverlayAuto *>&1 | ForEach-Object { "$_" })
$script:ChatOverlaySpawn = { $script:OvSpawned++; $true }
Check 'Start-ChatOverlayAuto: running when it runs, started once through the launch, failed when that fails - one line each' (
    ($auRun -join '|') -eq 'running' -and $auRunN -eq 0 -and ($auGo -join '|') -eq 'started' -and $auGoN -eq 1 -and ($auBad -join '|') -eq 'failed') "$($auRun -join '|') $auRunN / $($auGo -join '|') $auGoN / $($auBad -join '|')"
# why it failed goes to overlay.log - the launch's own words, or what it threw -
# since nobody reads a shell's start or the extension's call
$afTag = "t$([guid]::NewGuid().ToString('N').Substring(0, 8))"
$script:ChatOverlaySpawn = { Write-Host "  cannot start the overlay: $afTag"; $false }
$afSaid = @(Start-ChatOverlayAuto *>&1 | ForEach-Object { "$_" })
$script:ChatOverlaySpawn = { throw "threw $afTag" }
$afThrew = @(Start-ChatOverlayAuto *>&1 | ForEach-Object { "$_" })
$script:ChatOverlaySpawn = { $script:OvSpawned++; $true }
$afLog = @([System.IO.File]::ReadAllLines((Join-Path $script:ChatqLogDir 'overlay.log'), $utf8) | Where-Object { $_ -like "*$afTag*" })
Check 'a failed auto-start leaves one line in overlay.log with the reason, and still says only failed' (
    ($afSaid -join '|') -eq 'failed' -and ($afThrew -join '|') -eq 'failed' -and $afLog.Count -eq 2 -and
    $afLog[0].EndsWith("  auto-start failed: cannot start the overlay: $afTag") -and $afLog[1].EndsWith("  auto-start failed: threw $afTag")) "$($afSaid -join '|') $($afThrew -join '|') / $($afLog -join ' / ')"
# on by default on Windows: no overlay block, or no config.json at all
$cfgOv = [System.IO.File]::ReadAllText($script:ChatqConfigPath, $utf8)
$cfgNoOv = Get-ChatqConfig
$cfgNoOv.PSObject.Properties.Remove('overlay')
Save-ChatqJson $script:ChatqConfigPath $cfgNoOv
$defBlock = (Get-ChatOverlayConfig).autoStart
$defBlockT = Test-ChatOverlayAutoStart
Remove-Item -LiteralPath $script:ChatqConfigPath -Force
$defNone = (Get-ChatOverlayConfig).autoStart
$defNoneT = Test-ChatOverlayAutoStart
$script:OvSpawned = 0
$defGo = @(Start-ChatOverlayAuto *>&1 | ForEach-Object { "$_" })
[System.IO.File]::WriteAllText($script:ChatqConfigPath, $cfgOv, $utf8)
Check 'autoStart on by default on Windows, with no overlay block or no config.json - and started then' (
    $defBlock -eq $script:ChatqIsWindows -and $defNone -eq $script:ChatqIsWindows -and $defBlockT -eq $script:ChatqIsWindows -and $defNoneT -eq $script:ChatqIsWindows -and
    ($defGo -join '|') -eq $(if ($script:ChatqIsWindows) { 'started' } else { 'off' }) -and $script:OvSpawned -eq [int]$script:ChatqIsWindows) "$defBlock $defBlockT $defNone $defNoneT $($defGo -join '|') $($script:OvSpawned)"
# a config.json that is there but does not read may be the one that says
# off: off, not the default
[System.IO.File]::WriteAllText($script:ChatqConfigPath, '{"overlay":{"autoStart":fal', $utf8)
$badT = Test-ChatOverlayAutoStart
$script:OvSpawned = 0
$badGo = @(Start-ChatOverlayAuto *>&1 | ForEach-Object { "$_" })
[System.IO.File]::WriteAllText($script:ChatqConfigPath, $cfgOv, $utf8)
Check 'a config.json that does not read: off, not the default - nothing started' (-not $badT -and ($badGo -join '|') -eq 'off' -and $script:OvSpawned -eq 0) "$badT $($badGo -join '|') $($script:OvSpawned)"
# A close by hand holds until the next sign-in: kept in overlay-state.json
# against when this one began (a synthetic sign-in here), and honoured by
# the auto start - off, as -AutoStart off is - but not by the next sign-in
$script:ChatqSignInSeam = { 1700000000000 }
$script:OvSpawned = 0
Set-OvClosed
$chMark = (Read-ChatOverlayState).closedSignIn
$chAuto = @(Start-ChatOverlayAuto *>&1 | ForEach-Object { "$_" })
$chAutoN = $script:OvSpawned
$script:ChatqSignInSeam = { 1700000900000 }
$chNext = @(Start-ChatOverlayAuto *>&1 | ForEach-Object { "$_" })
$chNextN = $script:OvSpawned
Check 'closed by hand: kept against this sign-in; the auto start says off and starts nothing - the next sign-in starts it' (
    [int64]$chMark -eq 1700000000000 -and
    ($chAuto -join '|') -eq 'off' -and $chAutoN -eq 0 -and ($chNext -join '|') -eq 'started' -and $chNextN -eq 1) "$chMark / $($chAuto -join '|') $chAutoN / $($chNext -join '|') $chNextN"
[void](Clear-ChatOverlayClosed)
$script:ChatqSignInSeam = $null
# chatuninstall's stop is no close: a chatinstall after it in the same
# sign-in starts the overlay again
$script:ChatqSignInSeam = { 1700000000000 }
Set-OvClosed
$chUnWas = Test-ChatOverlayClosedByHand
chatuninstall *> $null
$chUn = (Read-ChatOverlayState).closedSignIn
$script:ChatqSignInSeam = $null
Check 'chatuninstall lifts a close by hand: a reinstall in this sign-in is not left closed' ($chUnWas -and (-not $suiteCli -or $null -eq $chUn)) "$chUnWas / $chUn"
# and it takes the Start menu's shortcut the overlay made: this copy's, not
# another folder's of the same name. A shortcut's words are UTF-16 in it, so
# bytes stand in for one here, at an odd offset; the real one is startmenu.rs's test
$smWas = $env:APPDATA
$env:APPDATA = Join-Path $sb 'start-menu'
try {
    $smDir = Join-Path $env:APPDATA 'Microsoft\Windows\Start Menu\Programs'
    [void](New-Item -ItemType Directory -Force $smDir)
    $smLink = Join-Path $smDir 'Cyberdeck Mk.5.lnk'
    $smMade = Get-ChatqNativeFile 'start-menu.json'
    [void](New-Item -ItemType Directory -Force (Split-Path $smMade -Parent))
    $smPut = { param($data) [System.IO.File]::WriteAllBytes($smLink, [byte[]](@(76) + [System.Text.Encoding]::Unicode.GetBytes("x --start `"$data`" y"))) }
    & $smPut (Join-Path $script:ChatRoot 'data')
    chatuninstall *> $null
    $smUnmade = Test-Path -LiteralPath $smLink
    Set-Content -LiteralPath $smMade -Value '{}'
    $smSaid = (chatuninstall *>&1 | Out-String -Width 300)
    $smMine = Test-Path -LiteralPath $smLink
    $smMark = Test-Path -LiteralPath $smMade
    Set-Content -LiteralPath $smMade -Value '{}'
    & $smPut 'C:\another\data'
    chatuninstall *> $null
    $smOther = Test-Path -LiteralPath $smLink
}
finally { $env:APPDATA = $smWas }
Check 'chatuninstall takes the Start menu''s Cyberdeck Mk.5 the overlay made, and says so; one it did not make, or another folder''s, stays' (
    $smUnmade -and -not $smMine -and -not $smMark -and $smOther -and $smSaid -like '*removed Cyberdeck Mk.5 from the Start menu*') "$smUnmade / $smMine $smMark / $smOther / $smSaid"
# the real sign-in, where the seams stand in everywhere else: this
# session's sihost (or Explorer) start - read, the same each time, and
# before this process began. None in a session with neither (over SSH)
if ($script:ChatqIsWindows) {
    $siSess = (Get-Process -Id $PID).SessionId
    $siDesk = @(Get-Process -Name sihost, explorer -EA SilentlyContinue | Where-Object { $_.SessionId -eq $siSess }).Count -gt 0
    $siA = Get-ChatqSignInAt
    $siB = Get-ChatqSignInAt
    $siMe = ConvertTo-ChatOverlayMs (Get-Process -Id $PID).StartTime
    if ($siDesk) {
        Check 'Get-ChatqSignInAt reads this sign-in: there, the same twice, not after this process started' (
            $null -ne $siA -and [int64]$siA -eq [int64]$siB -and [int64]$siA -le [int64]$siMe) "$siA $siB $siMe"
    }
    else { Check 'Get-ChatqSignInAt in a session with no desktop: no sign-in, both times' ($null -eq $siA -and $null -eq $siB) "$siA $siB" }
}
Set-OvConfig @{ autoStart = $false }
# the overlay log: a line once in 5 minutes, unless it is something clicked
$olTag = "open: t$([guid]::NewGuid().ToString('N').Substring(0, 8))"
Write-ChatOverlayLog $olTag
Write-ChatOverlayLog $olTag
Write-ChatOverlayLog "$olTag ended 0" -Always
Write-ChatOverlayLog "$olTag ended 0" -Always
$olLines = @([System.IO.File]::ReadAllLines((Join-Path $script:ChatqLogDir 'overlay.log'), $utf8))
$olOnce = @($olLines | Where-Object { $_.EndsWith("  $olTag") }).Count
$olTwice = @($olLines | Where-Object { $_.EndsWith("  $olTag ended 0") }).Count
Check 'overlay.log: the same line once in 5 minutes; with -Always, every time' ($olOnce -eq 1 -and $olTwice -eq 2) "$olOnce $olTwice"
# past 500 lines held back, those 5 minutes old let go as the next is
# written - a newer one still held back, an old one written again
$olSeen = $script:ChatOverlayLogSeen
$script:ChatOverlayLogSeen = @{}
try {
    $olOld = [datetime]::Now.AddMinutes(-6)
    foreach ($i in 1..600) { $script:ChatOverlayLogSeen["$olTag old $i"] = $olOld }
    foreach ($i in 1..10) { $script:ChatOverlayLogSeen["$olTag new $i"] = [datetime]::Now }
    Write-ChatOverlayLog "$olTag next"
    $olKept = $script:ChatOverlayLogSeen.Count
    Write-ChatOverlayLog "$olTag new 3"
    Write-ChatOverlayLog "$olTag old 7"
}
finally { $script:ChatOverlayLogSeen = $olSeen }
$olLines = @([System.IO.File]::ReadAllLines((Join-Path $script:ChatqLogDir 'overlay.log'), $utf8))
$olNew = @($olLines | Where-Object { $_.EndsWith("  $olTag new 3") }).Count
$olAgain = @($olLines | Where-Object { $_.EndsWith("  $olTag old 7") }).Count
Check 'overlay.log: past 500 lines held back, those 5 minutes old let go - a newer one still held back' ($olKept -eq 11 -and $olNew -eq 0 -and $olAgain -eq 1) "$olKept $olNew $olAgain"
$chkKeys = Get-ChatOverlayConfig
Check 'the hotkeys unless set: Ctrl+Alt+Shift+O, +Q for the console, +U for the next chat' (
    $chkKeys.hotkey -eq 'Ctrl+Alt+Shift+O' -and $chkKeys.consoleHotkey -eq 'Ctrl+Alt+Shift+Q' -and $chkKeys.nextHotkey -eq 'Ctrl+Alt+Shift+U') "$($chkKeys.hotkey) $($chkKeys.consoleHotkey) $($chkKeys.nextHotkey)"
Set-OvConfig @{ theme = 'purple' }
Check 'a theme it does not know draws dark' ((Get-ChatOverlayConfig).theme -eq 'dark')
Set-OvConfig @{ theme = 'vscode' }
Check 'theme vscode is read in its own word' ((Get-ChatOverlayConfig).theme -ceq 'vscode') (Get-ChatOverlayConfig).theme
Set-OvConfig @{ theme = 'dark'; opacity = 0.94 }
# charlie is cyberdeck's name from 0.10.11 to 0.11.10, and a profile, a
# habit or a script may still type it: an alias, the same command
$alCmd = Get-Command charlie -EA SilentlyContinue
$alGlobal = Get-Alias -Name charlie -Scope Global -EA SilentlyContinue
$alHelp = Get-Help charlie -EA SilentlyContinue
Check 'charlie still works: Get-Command finds the alias of cyberdeck, set Global, and Get-Help cyberdeck''s help' (
    $alCmd -and $alCmd.CommandType -eq 'Alias' -and $alCmd.ResolvedCommand.Name -eq 'cyberdeck' -and
    $alGlobal -and $alGlobal.Definition -eq 'cyberdeck' -and
    $alHelp -and $alHelp.Name -eq 'cyberdeck' -and "$($alHelp.Synopsis)" -like 'A small always-on-top panel*') "$($alCmd.CommandType) $($alCmd.Definition) / global $($alGlobal.Definition) / $($alHelp.Name)"
# the name it had before cyberdeck was swapped, not aliased
Check 'chatoverlay, the name before cyberdeck, is no command' (-not (Get-Command chatoverlay -EA SilentlyContinue)) "$((Get-Command chatoverlay -EA SilentlyContinue).CommandType)"
# and nothing else in the code says it: the alias and the help's note of it
# keep it - each matched by its text, wherever it moves - and each is still
# there; and the old extension ID, which Get-ChatExtensionInstalled looks for
$oldKept = 'Set-Alias -Name charlie -Value cyberdeck', 'charlie, its name from', 'charlie-and-the-chat-factory)-'
$oldSeen = @{}
$oldLeft = @(foreach ($oldFile in @(Get-ChildItem -LiteralPath (Join-Path $root 'src') -Filter '*.ps1') + @(Get-Item -LiteralPath (Join-Path $root 'Chat-Session-Agent-Mk5.ps1'))) {
        $oldN = 0
        foreach ($oldRest in [System.IO.File]::ReadAllLines($oldFile.FullName, $utf8)) {
            $oldN++
            foreach ($oldK in $oldKept) { if ($oldRest.Contains($oldK)) { $oldSeen[$oldK] = $true; $oldRest = $oldRest.Replace($oldK, '') } }
            if ($oldRest.Contains('charlie')) { "$($oldFile.Name):$oldN" }
        }
    })
Check 'the code says charlie only in the alias and the help''s note' (
    -not $oldLeft.Count -and $oldSeen.Count -eq $oldKept.Count) "left in $($oldLeft -join ', ') / $($oldSeen.Count) of $($oldKept.Count) kept"
Set-OvConfig @{ width = 5000; maxRows = 0 }
$wrHeld = Get-ChatOverlayConfig
Set-OvConfig @{ width = -3; maxRows = 99 }
$wrHeld2 = Get-ChatOverlayConfig
Check 'a width or row count out of range in config.json is held to it: 260 to 800, 1 to 30' (
    $wrHeld.width -eq 800 -and $wrHeld.maxRows -eq 1 -and $wrHeld2.width -eq 260 -and $wrHeld2.maxRows -eq 30) "$($wrHeld.width) $($wrHeld.maxRows) $($wrHeld2.width) $($wrHeld2.maxRows)"
Set-OvConfig @{ width = 380; maxRows = 8 }
$uvDefault = (Get-ChatOverlayConfig).usageView
$cxuDefault = (Get-ChatOverlayConfig).codexUsage
Set-OvConfig @{ usageView = 'bars'; copilotUsage = $false; codexUsage = $false }
$uvSet = Get-ChatOverlayConfig
Set-OvConfig @{ usageView = 'sideways' }
Check 'usage as lines unless usageView is bars; copilotUsage and codexUsage false read; a view it does not know draws lines' (
    $uvDefault -eq 'lines' -and $uvSet.usageView -eq 'bars' -and -not $uvSet.copilotUsage -and $cxuDefault -and -not $uvSet.codexUsage -and
    (Get-ChatOverlayConfig).usageView -eq 'lines') "$uvDefault $($uvSet.usageView) $($uvSet.copilotUsage) $cxuDefault $($uvSet.codexUsage)"
Set-OvConfig @{ usageView = 'lines'; copilotUsage = $true; codexUsage = $true }
# 0.12.0: Windows has one host and one panel, the Rust ones - cyberdeck has
# no -Panel and no -Host, and what config.json and the shell's environment say
# of PowerShell's host or the WPF panel is read and ignored there (said once a
# version in overlay.log).
$script:ChatOverlaySpawn = { $true }
$ovLogLike = { param($p) try { @([System.IO.File]::ReadAllLines((Join-Path $script:ChatqLogDir 'overlay.log'), $utf8) | Where-Object { $_ -like $p }) } catch { @() } }
$gnPanel = try { cyberdeck -Panel native *> $null; 'took' } catch { 'refused' }
$gnHost = try { cyberdeck -Host rust *> $null; 'took' } catch { 'refused' }
$gnParams = (Get-Command cyberdeck).Parameters
Check 'cyberdeck has no -Panel and no -Host: both refused, no parameter of either name' (
    $gnPanel -eq 'refused' -and $gnHost -eq 'refused' -and -not $gnParams.ContainsKey('Panel') -and -not $gnParams.ContainsKey('HostKind') -and -not $gnParams.ContainsKey('Host')) "$gnPanel $gnHost"
# -ServiceStatus: its help, an example and a line on the cheat sheet (what it
# saves and says is native/overlay/cli/tests/deck.rs)
$ssHelp = (Get-Help cyberdeck -Parameter ServiceStatus | Out-String)
$ssEx = (Get-Help cyberdeck -Examples | Out-String)
if (-not $suiteCli) { Write-Host '  skip  overlay: chat''s cheat sheet is chatq-cli''s - no -Cli <exe> given' -ForegroundColor Yellow }
Check '-ServiceStatus has help and an example, and a line on the cheat sheet' (
    $ssHelp -like '*status.claude.com*' -and $ssEx -like '*cyberdeck -ServiceStatus off*' -and
    (-not $suiteCli -or (chat *>&1 | Out-String) -like '*cyberdeck -ServiceStatus on|off*')) "$ssHelp"
# chatqlist's status line, after the usage line: only while the overlay runs and
# a fresh reading in its header.service has a component not operational; red for
# an outage (the error tone), yellow for degraded or partial, grey for
# maintenance (Set-SvcOverlayFile and its helpers are in find-delete.ps1)
$slWas = Read-TestFile $script:ChatOverlayPath
$slInc = [ordered]@{ name = 'Elevated errors on Claude Code'; status = 'investigating'; impact = 'major'; link = 'https://stspg.io/fx0example'; since = [DateTimeOffset]::UtcNow.AddMinutes(-47).ToUnixTimeMilliseconds() }
$slSince = [DateTimeOffset]::FromUnixTimeMilliseconds($slInc.since).LocalDateTime.ToString('HH:mm')
$slCc = @(@{ name = 'Claude Code'; status = 'partial_outage' }, @{ name = 'Claude API (api.anthropic.com)'; status = 'operational' })
$script:SlSeen = New-Object System.Collections.Generic.List[object]
function Write-Host {
    # no param block: the words and the -ForegroundColor are read out of $args
    $slText = @(); $slColor = ''
    for ($slI = 0; $slI -lt $args.Count; $slI++) {
        $slA = $args[$slI]
        if ($slA -is [string] -and $slA -eq '-ForegroundColor') { $slColor = "$($args[$slI + 1])"; $slI++ }
        elseif ($slA -is [string] -and $slA -in '-NoNewline', '-BackgroundColor') { if ($slA -eq '-BackgroundColor') { $slI++ } }
        else { $slText += "$slA" }
    }
    $script:SlSeen.Add([pscustomobject]@{ Text = ($slText -join ' '); Color = $slColor })
}
$slGot = [ordered]@{}
# a usage line always printed, so "after the usage line" is a real order
$slUsageWas = ${function:Get-ChatqUsage}
try {
    ${function:Get-ChatqUsage} = { @([pscustomobject]@{ Provider = 'Claude'; Parts = @('5h 42%', 'week 18%'); AsOf = '12:00' }) }
    $slRun = {
        param($Name, $Service, [switch]$NoLock)
        Set-SvcOverlayFile $Service
        $script:SlSeen.Clear()
        Invoke-SvcOverlay { $null = Write-ChatqList } -NoLock:$NoLock
        $slGot[$Name] = @($script:SlSeen | Where-Object { $_.Text -like '  status  *' })
        $slGot["$Name-all"] = @($script:SlSeen | ForEach-Object { $_.Text })
    }
    & $slRun 'inc' (New-SvcState @(New-SvcProvider 'Claude' 'https://status.claude.com' 5 $slCc @($slInc)))
    & $slRun 'major' (New-SvcState @(New-SvcProvider 'Claude' 'https://status.claude.com' 5 @(@{ name = 'Claude Code'; status = 'major_outage' })))
    & $slRun 'maint' (New-SvcState @(New-SvcProvider 'Claude' 'https://status.claude.com' 5 @(@{ name = 'Claude Code'; status = 'under_maintenance' })))
    & $slRun 'two' (New-SvcState @((New-SvcProvider 'Claude' 'https://status.claude.com' 5 $slCc @($slInc)), (New-SvcProvider 'Codex' 'https://status.openai.com' 5 @(@{ name = 'CLI'; status = 'degraded_performance' }))))
    & $slRun 'ok' (New-SvcState @(New-SvcProvider 'Claude' 'https://status.claude.com' 5 @(@{ name = 'Claude Code'; status = 'operational' })))
    & $slRun 'stale' (New-SvcState @(New-SvcProvider 'Claude' 'https://status.claude.com' 610 $slCc @($slInc)))
    & $slRun 'off' (New-SvcState @() -On $false -CheckedAgoSec $null)
    & $slRun 'nosvc' $null
    & $slRun 'nolock' (New-SvcState @(New-SvcProvider 'Claude' 'https://status.claude.com' 5 $slCc @($slInc))) -NoLock
}
finally {
    ${function:Get-ChatqUsage} = $slUsageWas
    Remove-Item -LiteralPath Function:\Write-Host -Force -EA SilentlyContinue
    Restore-TestFile $script:ChatOverlayPath $slWas
}
$slL = $slGot.inc | Select-Object -First 1
$slUse = [array]::IndexOf(@($slGot['inc-all']), (@($slGot['inc-all']) | Where-Object { $_ -like '  usage  *' } | Select-Object -First 1))
$slAt = [array]::IndexOf(@($slGot['inc-all']), $slL.Text)
Check 'chatqlist: a status line after the usage line - the component, its words, the title, since HH:mm and the link, yellow for partial; red for a major outage; grey for maintenance; one line a provider' (
    $slGot.inc.Count -eq 1 -and $slL.Text -eq "  status  Claude Code: partial outage - Elevated errors on Claude Code (since $slSince) $($script:ChatqDot) https://stspg.io/fx0example" -and $slL.Color -eq 'Yellow' -and
    $slUse -ge 0 -and $slUse -lt $slAt -and $slGot.major.Count -eq 1 -and $slGot.major[0].Color -eq 'Red' -and $slGot.major[0].Text -eq "  status  Claude Code: major outage $($script:ChatqDot) https://status.claude.com" -and
    $slGot.maint.Count -eq 1 -and $slGot.maint[0].Color -eq 'DarkGray' -and $slGot.two.Count -eq 2 -and $slGot.two[1].Text -like '  status  Codex CLI: degraded performance*' -and $slGot.two[1].Color -eq 'Yellow') "$($slGot.inc.Text) / $($slGot.major.Text) / $($slGot.two.Text -join ' | ') / all: $($slGot['inc-all'] -join ' | ') / $($slGot.inc.Color) $($slGot.major.Color) $($slGot.maint.Color) $($slGot.maint.Count)"
Check 'chatqlist: no status line when all is operational, the reading is over 10 minutes old, the setting is off, the snapshot has no header.service or no overlay runs' (
    -not $slGot.ok.Count -and -not $slGot.stale.Count -and -not $slGot.off.Count -and -not $slGot.nosvc.Count -and -not $slGot.nolock.Count) "$($slGot.ok.Count) $($slGot.stale.Count) $($slGot.off.Count) $($slGot.nosvc.Count) $($slGot.nolock.Count)"
# Windows always starts the Rust host (Start-ChatOverlayProcess): the exe the
# script's version has - staged in a folder of the test's own; the seam is told
# which - whatever config.json says of host and panel, whatever CHATQ_RUST_HOST
# and a hand-over say, whatever fuse files an older version left, and whatever
# a copy older than 0.12.0 passes (-Wpf, -UiExe). -Open console is handed on.
$chKeep = @{ Root = $script:ChatRoot; Env = $env:CHATQ_RUST_HOST; Hand = $env:CHATQ_RUST_HOST_HANDOVER; Win = $script:ChatqIsWindows; Spawn = $script:ChatOverlaySpawn; Cfg = Read-TestFile $script:ChatqConfigPath
    PFuse = Read-TestFile (Get-ChatqNativeFile 'panel-fuse.json'); HFuse = Read-TestFile (Get-ChatqNativeFile 'host-fuse.json') }
$chRoot = Join-Path $script:ChatqData 'chooser-root'
$chGot = [ordered]@{}
$chExe = ''
try {
    $script:ChatRoot = $chRoot
    $chExe = [System.IO.Path]::Combine($chRoot, 'bin', (Get-ChatOverlayPanelVersion), 'x86_64-pc-windows-msvc', 'chatq-overlay.exe')
    New-Item -ItemType Directory -Force -Path ([System.IO.Path]::GetDirectoryName($chExe)) | Out-Null
    [System.IO.File]::WriteAllBytes($chExe, [byte[]]@())
    $script:ChatqIsWindows = $true
    $script:ChatOverlaySpawn = { param($Open, $UiExe, $Kind) $script:ChKind = "$Kind|$UiExe|$Open"; $true }
    $ch = {
        param([string]$Name, [hashtable]$Cfg, [string]$EnvV, [scriptblock]$Call, [string]$Hand = '')
        Set-OvConfig $Cfg
        $env:CHATQ_RUST_HOST = $EnvV
        $env:CHATQ_RUST_HOST_HANDOVER = $Hand
        $script:ChKind = $null
        [void](& $Call)
        $chGot[$Name] = $script:ChKind
    }
    $rp = @{ host = 'rust'; panel = 'native' }
    & $ch 'all' $rp '1' { Start-ChatOverlayProcess }
    & $ch 'unset' $rp '' { Start-ChatOverlayProcess }
    & $ch 'env 0' $rp '0' { Start-ChatOverlayProcess }
    # no host word at all: the default on Windows is the Rust host
    [System.IO.File]::WriteAllText($script:ChatqConfigPath, '{"overlay":{"panel":"native"}}')
    & $ch 'no host word' @{ panel = 'native' } '1' { Start-ChatOverlayProcess }
    & $ch 'host ps' @{ host = 'ps'; panel = 'native' } '1' { Start-ChatOverlayProcess }
    & $ch 'host shadow' @{ host = 'shadow'; panel = 'native' } '1' { Start-ChatOverlayProcess }
    & $ch 'panel ps' @{ host = 'rust'; panel = 'ps' } '1' { Start-ChatOverlayProcess }
    & $ch 'console' $rp '1' { Start-ChatOverlayProcess -Open console }
    # what a copy older than 0.12.0 sends: -Wpf, and an exe of its own finding
    & $ch 'wpf' $rp '1' { Start-ChatOverlayProcess -Wpf }
    & $ch 'given' $rp '1' { Start-ChatOverlayProcess -UiExe 'C:\no\such\chatq-overlay.exe' -Open console }
    # the fuse files an older version left, this version's: nothing reads them
    Save-ChatqJson (Get-ChatqNativeFile 'panel-fuse.json') ([ordered]@{ version = (Get-ChatOverlayPanelVersion); why = 'test'; told = $false })
    Save-ChatqJson (Get-ChatqNativeFile 'host-fuse.json') ([ordered]@{ version = (Get-ChatOverlayPanelVersion); why = 'test'; told = $false })
    & $ch 'fuses' $rp '1' { Start-ChatOverlayProcess }
    # the Rust host's hand-over, which an older exe sets: ignored, this version's or not
    & $ch 'handover this version' $rp '' { Start-ChatOverlayProcess } (Get-ChatOverlayPanelVersion)
    & $ch 'handover other version' $rp '' { Start-ChatOverlayProcess } '0.0.1'
    # none staged: the seam is told no exe, and this is the Rust host's start still
    $script:ChatRoot = Join-Path $script:ChatqData 'chooser-empty-root'
    & $ch 'none staged' $rp '1' { Start-ChatOverlayProcess }
    $script:ChatRoot = $chRoot
    $script:ChatqIsWindows = $false
    & $ch 'not Windows' $rp '1' { Start-ChatOverlayProcess -UiExe $chExe }
}
finally {
    $script:ChatRoot = $chKeep.Root
    $env:CHATQ_RUST_HOST = $chKeep.Env
    $env:CHATQ_RUST_HOST_HANDOVER = $chKeep.Hand
    $script:ChatqIsWindows = $chKeep.Win
    $script:ChatOverlaySpawn = $chKeep.Spawn
    Restore-TestFile $script:ChatqConfigPath $chKeep.Cfg
    Restore-TestFile (Get-ChatqNativeFile 'panel-fuse.json') $chKeep.PFuse
    Restore-TestFile (Get-ChatqNativeFile 'host-fuse.json') $chKeep.HFuse
    Remove-Item -LiteralPath $chRoot -Recurse -Force -EA SilentlyContinue
}
$chWant = [ordered]@{
    'all' = "rust|$chExe|"; 'unset' = "rust|$chExe|"; 'env 0' = "rust|$chExe|"; 'no host word' = "rust|$chExe|"; 'host ps' = "rust|$chExe|"; 'host shadow' = "rust|$chExe|"; 'panel ps' = "rust|$chExe|"
    'console' = "rust|$chExe|console"; 'wpf' = "rust|$chExe|"; 'given' = "rust|$chExe|console"; 'fuses' = "rust|$chExe|"
    'handover this version' = "rust|$chExe|"; 'handover other version' = "rust|$chExe|"
    'none staged' = 'rust||'; 'not Windows' = 'rust||'
}
$chOff = @($chWant.Keys | Where-Object { $chGot[$_] -ne $chWant[$_] } | ForEach-Object { "$_ = $($chGot[$_])" })
$chFn = "${function:Get-ChatOverlayRustArgs}"
$chArgs = Get-ChatOverlayRustArgs 'console'
Check 'Windows always starts the Rust host: the version''s exe given --host and the data folder, and --open console - whatever host or panel config.json says, CHATQ_RUST_HOST, a hand-over, a fuse file left behind, -Wpf or a -UiExe say' (
    -not $chOff -and $chFn.Contains('''--host "'' + ([string]$script:ChatqData).TrimEnd(''\'') + ''"''') -and $chFn.Contains('" --open $Open"') -and
    $chArgs -eq ('--host "' + ([string]$script:ChatqData).TrimEnd('\') + '" --open console') -and (Get-ChatOverlayRustArgs) -notlike '*--open*') "$($chOff -join '; ')"
# the old WPF host's name (a copy older than 0.12.0 restarting onto this code, with
# CHATQ_ALLPARTS set): Start-ChatOverlayHost starts the Rust host, throwing what a
# start that starts nothing said
$ohKeep = @{ Win = $script:ChatqIsWindows; Spawn = $script:ChatOverlaySpawn }
try {
    $script:ChatqIsWindows = $true
    $script:OhGot = @()
    $script:ChatOverlaySpawn = { param($Open, $UiExe, $Kind) $script:OhGot += @("$Kind|$Open"); $true }
    $ohOk = try { Start-ChatOverlayHost -Open console; 'returned' } catch { "threw $($_.Exception.Message)" }
    $ohOpen = @($script:OhGot)
    $script:ChatOverlaySpawn = { Write-Host '  cannot start the overlay: no way'; $false }
    $ohBad = try { Start-ChatOverlayHost; 'returned' } catch { $_.Exception.Message }
    $script:ChatOverlaySpawn = { $false }
    $ohBare = try { Start-ChatOverlayHost; 'returned' } catch { $_.Exception.Message }
}
finally { $script:ChatqIsWindows = $ohKeep.Win; $script:ChatOverlaySpawn = $ohKeep.Spawn }
Check 'Start-ChatOverlayHost, the old WPF host''s name, starts the Rust host and returns; where nothing started it throws what was said, or that the Rust host did not start' (
    $ohOk -eq 'returned' -and ($ohOpen -join ',') -eq 'rust|console' -and $ohBad -eq 'cannot start the overlay: no way' -and $ohBare -eq 'the Rust host did not start') "$ohOk / $($ohOpen -join ',') / $ohBad / $ohBare"
# no exe for this version (a zip install; a checkout not rebuilt since a bump): nothing
# is started - one line a version in overlay.log with what to do, said at the shell
# too, $false, and the auto start says off, not failed. Real launch, a root of the
# test's own with nothing staged. config.json asks for PowerShell's host here, and
# that is said too, once a version (host-ps-said.json).
$neKeep = @{ Root = $script:ChatRoot; Win = $script:ChatqIsWindows; Spawn = $script:ChatOverlaySpawn; Cfg = Read-TestFile $script:ChatqConfigPath; Env = $env:CHATQ_RUST_HOST
    Miss = Read-TestFile (Get-ChatqNativeFile 'panel-missing.json'); Said = Read-TestFile (Get-ChatqNativeFile 'host-ps-said.json'); Starts = Read-TestFile (Get-ChatqNativeFile 'host-starts.json') }
$neRoot = Join-Path $script:ChatqData 'noexe-root'
try {
    New-Item -ItemType Directory -Force -Path $neRoot | Out-Null
    $script:ChatRoot = $neRoot
    $script:ChatqIsWindows = $true
    $script:ChatOverlaySpawn = $null
    $env:CHATQ_RUST_HOST = $null
    Set-OvConfig @{ host = 'ps'; autoStart = $true }
    Clear-ChatOverlayClosed
    Remove-Item -LiteralPath (Get-ChatqNativeFile 'panel-missing.json'), (Get-ChatqNativeFile 'host-ps-said.json') -Force -EA SilentlyContinue
    $neVer = Get-ChatOverlayPanelVersion
    $neN0 = (& $ovLogLike "*no overlay for $neVer - $neRoot*").Count
    $neP0 = (& $ovLogLike '*overlay.host ps is ignored on Windows*').Count
    $neF0 = (& $ovLogLike '*auto-start failed*').Count
    $ne1 = @(Start-ChatOverlayProcess *>&1)
    $neNoExe1 = $script:ChatOverlayNoExe
    $ne2 = @(Start-ChatOverlayProcess -Wpf -UiExe 'C:\old\chatq-overlay.exe' *>&1)
    $neN1 = (& $ovLogLike "*no overlay for $neVer - $neRoot*").Count
    $neP1 = (& $ovLogLike '*overlay.host ps is ignored on Windows*').Count
    $neAuto = @(Start-ChatOverlayAuto *>&1 | ForEach-Object { "$_" })
    $neF1 = (& $ovLogLike '*auto-start failed*').Count
    # another version's: said again; stage.ps1's command where there is a checkout
    [System.IO.File]::WriteAllText((Get-ChatqNativeFile 'panel-missing.json'), '{"version":"0.0.1"}')
    New-Item -ItemType Directory -Force -Path (Join-Path $neRoot 'bin\0.0.1\x86_64-pc-windows-msvc') | Out-Null
    [System.IO.File]::WriteAllBytes((Join-Path $neRoot 'bin\0.0.1\x86_64-pc-windows-msvc\chatq-overlay.exe'), [byte[]]@())
    New-Item -ItemType Directory -Force -Path (Join-Path $neRoot 'native\overlay') | Out-Null
    [System.IO.File]::WriteAllText((Join-Path $neRoot 'native\overlay\Cargo.toml'), '')
    $neRepo = Get-ChatOverlayPanelMissing $neVer
    # a root with nothing at all: the zip install's
    Remove-Item -LiteralPath (Join-Path $neRoot 'bin'), (Join-Path $neRoot 'native') -Recurse -Force
    $neZip = Get-ChatOverlayPanelMissing $neVer
}
finally {
    $script:ChatRoot = $neKeep.Root
    $script:ChatqIsWindows = $neKeep.Win
    $script:ChatOverlaySpawn = $neKeep.Spawn
    $env:CHATQ_RUST_HOST = $neKeep.Env
    Restore-TestFile $script:ChatqConfigPath $neKeep.Cfg
    Restore-TestFile (Get-ChatqNativeFile 'panel-missing.json') $neKeep.Miss
    Restore-TestFile (Get-ChatqNativeFile 'host-ps-said.json') $neKeep.Said
    Restore-TestFile (Get-ChatqNativeFile 'host-starts.json') $neKeep.Starts
    Remove-Item -LiteralPath $neRoot -Recurse -Force -EA SilentlyContinue
}
$neSaid = @($ne1 | Where-Object { $_ -is [System.Management.Automation.InformationRecord] } | ForEach-Object { ([string]$_.MessageData).Trim() })
Check 'no exe for this version: nothing started, $false, said at the shell with what to do and in overlay.log once a version; -Wpf and -UiExe change nothing; the auto start says off and logs no failure' (
    $ne1[-1] -eq $false -and $ne2[-1] -eq $false -and $neNoExe1 -and ($neSaid -join '|') -like "cannot start the overlay: no chatq-overlay.exe for $neVer - install the VS Code extension, or put chatq-overlay.exe at $neRoot\bin\$neVer\x86_64-pc-windows-msvc\chatq-overlay.exe" -and
    $neN1 - $neN0 -eq 1 -and ($neAuto -join '|') -eq 'off' -and $neF1 -eq $neF0) "$($ne1 -join '|') / $($neSaid -join '|') / $neN0 $neN1 / $($neAuto -join '|') $neF0 $neF1"
Check 'no exe, config.json asking for PowerShell''s host: one line a version in overlay.log saying it is ignored on Windows' (
    $neP1 - $neP0 -eq 1) "$neP0 $neP1"
Check 'no exe: the checkout''s stage.ps1 command or the zip install''s own fix, and another version''s folder named in the log line' (
    $neRepo.Fix -eq "build and stage it from $neRoot`: powershell -File native\stage.ps1" -and $neRepo.Log -like "no overlay for $neVer - $neRoot\bin\$neVer\x86_64-pc-windows-msvc\chatq-overlay.exe is not there and bin has 0.0.1 - build and stage it from *" -and
    $neZip.Fix -like "install the VS Code extension, or put chatq-overlay.exe at $neRoot\bin\$neVer\*" -and $neZip.Log -notlike '*bin has*' -and $neZip.Log -notmatch 'WPF') "$($neRepo.Log) / $($neZip.Fix)"
# what config.json and the shell say of PowerShell's host or the WPF panel is
# ignored on Windows, said once a version (Write-ChatOverlayPsHostNote): the
# raw words, so a default says nothing; on a Mac too; not on another system
$pnKeep = @{ Win = $script:ChatqIsWindows; Mac = $script:ChatIsMac; Env = $env:CHATQ_RUST_HOST; Cfg = Read-TestFile $script:ChatqConfigPath; Said = Read-TestFile (Get-ChatqNativeFile 'host-ps-said.json') }
try {
    $script:ChatqIsWindows = $true
    $env:CHATQ_RUST_HOST = $null
    $saidFile = Get-ChatqNativeFile 'host-ps-said.json'
    $pnCount = { (& $ovLogLike '*is ignored on Windows since 0.12.0*').Count }
    Remove-Item -LiteralPath $saidFile -Force -EA SilentlyContinue
    Set-OvConfig @{ host = 'rust'; panel = 'native' }
    $pnA = & $pnCount
    Write-ChatOverlayPsHostNote
    $pnDefault = (& $pnCount) - $pnA
    $pnNoFile = -not [System.IO.File]::Exists($saidFile)
    Set-OvConfig @{ host = 'shadow'; panel = 'ps' }
    $pnB = & $pnCount
    Write-ChatOverlayPsHostNote
    Write-ChatOverlayPsHostNote
    $pnShadow = (& $pnCount) - $pnB
    $pnShadowLine = @(& $ovLogLike '*overlay.host shadow, overlay.panel ps is ignored on Windows since 0.12.0*').Count
    Save-ChatqJson $saidFile ([ordered]@{ version = '0.0.1'; at = 0 })
    $pnC = & $pnCount
    Write-ChatOverlayPsHostNote
    $pnNext = (& $pnCount) - $pnC
    Remove-Item -LiteralPath $saidFile -Force -EA SilentlyContinue
    Set-OvConfig @{ host = 'rust'; panel = 'native' }
    $env:CHATQ_RUST_HOST = '0'
    $pnD = & $pnCount
    Write-ChatOverlayPsHostNote
    $pnEnv = (& $pnCount) - $pnD
    $pnEnvLine = @(& $ovLogLike '*CHATQ_RUST_HOST=0 is ignored on Windows since 0.12.0*').Count
    Remove-Item -LiteralPath $saidFile -Force -EA SilentlyContinue
    $script:ChatqIsWindows = $false
    $script:ChatIsMac = $true
    Remove-Item -LiteralPath $saidFile -Force -EA SilentlyContinue
    $pnE = (& $ovLogLike '*CHATQ_RUST_HOST=0 is ignored on a Mac - the Rust host, chatq-overlay, is the only host and panel here*').Count
    Write-ChatOverlayPsHostNote
    $pnMac = (& $ovLogLike '*CHATQ_RUST_HOST=0 is ignored on a Mac - the Rust host, chatq-overlay, is the only host and panel here*').Count - $pnE
    $script:ChatIsMac = $false
    Remove-Item -LiteralPath $saidFile -Force -EA SilentlyContinue
    $pnF = (& $ovLogLike '*is ignored*').Count
    Write-ChatOverlayPsHostNote
    $pnOther = (& $ovLogLike '*is ignored*').Count - $pnF
}
finally {
    $script:ChatqIsWindows = $pnKeep.Win
    $script:ChatIsMac = $pnKeep.Mac
    $env:CHATQ_RUST_HOST = $pnKeep.Env
    Restore-TestFile $script:ChatqConfigPath $pnKeep.Cfg
    Restore-TestFile (Get-ChatqNativeFile 'host-ps-said.json') $pnKeep.Said
}
Check 'overlay.host ps or shadow, overlay.panel ps and CHATQ_RUST_HOST=0 are ignored on Windows and a Mac and said once a version in overlay.log, by name; the defaults say nothing, nor does another system' (
    $pnDefault -eq 0 -and $pnNoFile -and $pnShadow -eq 1 -and $pnShadowLine -ge 1 -and $pnNext -eq 1 -and $pnEnv -eq 1 -and $pnEnvLine -ge 1 -and $pnMac -eq 1 -and $pnOther -eq 0) "$pnDefault $pnNoFile $pnShadow $pnShadowLine $pnNext $pnEnv $pnEnvLine $pnMac $pnOther"

# The Rust host's start watched (Wait-ChatOverlayRustStart,
# Watch-ChatOverlayRustStart): the lock held, or an exit 0, is a start; an
# exit before the lock, an exe that would not start, or no lock in time is
# not - a line in overlay.log, and nothing else: no fuse, no hand-over, no
# other host started, -Fallback or not.
$rwKeep = @{ Root = $script:ChatRoot; Env = $env:CHATQ_RUST_HOST; Hand = $env:CHATQ_RUST_HOST_HANDOVER; Win = $script:ChatqIsWindows; Spawn = $script:ChatOverlaySpawn
    Ms = $script:ChatOverlayRustWatchMs; Cfg = Read-TestFile $script:ChatqConfigPath
    PFuse = Read-TestFile (Get-ChatqNativeFile 'panel-fuse.json'); HFuse = Read-TestFile (Get-ChatqNativeFile 'host-fuse.json'); Starts = Read-TestFile (Get-ChatqNativeFile 'host-starts.json') }
$rwRoot = Join-Path $script:ChatqData 'watch-root'
$rwGot = [ordered]@{}
try {
    $script:ChatRoot = $rwRoot
    $rwExe = [System.IO.Path]::Combine($rwRoot, 'bin', (Get-ChatOverlayPanelVersion), 'x86_64-pc-windows-msvc', 'chatq-overlay.exe')
    New-Item -ItemType Directory -Force -Path ([System.IO.Path]::GetDirectoryName($rwExe)) | Out-Null
    [System.IO.File]::WriteAllBytes($rwExe, [byte[]]@())
    $script:ChatqIsWindows = $true
    $script:ChatOverlayRustWatchMs = 300
    $env:CHATQ_RUST_HOST = $null
    $env:CHATQ_RUST_HOST_HANDOVER = $null
    Remove-Item -LiteralPath (Get-ChatqNativeFile 'panel-fuse.json'), (Get-ChatqNativeFile 'host-fuse.json') -Force -EA SilentlyContinue
    Set-OvConfig @{ host = 'rust'; panel = 'native' }
    $rwProc = { param($Exited, $Code, $ProcId = 1) [pscustomobject]@{ HasExited = $Exited; ExitCode = $Code; Id = $ProcId } }
    # a start that is good
    $rwLock = [System.IO.File]::Open($script:ChatOverlayLockPath, 'OpenOrCreate', 'ReadWrite', 'None')
    try { $rwGot.held = Wait-ChatOverlayRustStart (& $rwProc $false $null) } finally { $rwLock.Dispose() }
    $rwGot.exit0 = Wait-ChatOverlayRustStart (& $rwProc $true 0)
    # starts that are not
    $rwGot.exit3 = Wait-ChatOverlayRustStart (& $rwProc $true 3)
    $rwGot.string = Wait-ChatOverlayRustStart 'Access is denied'
    $rwT = Get-Date
    $rwGot.late = Wait-ChatOverlayRustStart (& $rwProc $false $null)
    $rwLateMs = ((Get-Date) - $rwT).TotalMilliseconds
    if ($rwKeep.Win) {
        # a real process: the handle taken, as the launcher takes it
        $rwP3 = Start-Process -FilePath 'cmd.exe' -ArgumentList '/c exit 3' -WindowStyle Hidden -PassThru
        $null = $rwP3.Handle
        $rwGot.real3 = Wait-ChatOverlayRustStart $rwP3 -Ms 10000
        $rwP0 = Start-Process -FilePath 'cmd.exe' -ArgumentList '/c exit 0' -WindowStyle Hidden -PassThru
        $null = $rwP0.Handle
        $rwGot.real0 = Wait-ChatOverlayRustStart $rwP0 -Ms 10000
    }
    # the watch: a good start says nothing; a bad one only a line in overlay.log,
    # with -Fallback or without (what a copy older than 0.12.0 sends)
    $script:ChatOverlaySpawn = { param($Open, $UiExe, $Kind) $script:RwSpawn += @("$Kind|$Open") ; $true }
    $script:RwSpawn = @()
    $rwL0 = (& $ovLogLike '*the Rust host did not start (*').Count
    $rwGot.watchGood = Watch-ChatOverlayRustStart (& $rwProc $true 0) -UiExe $rwExe -Open '' -Fallback
    $rwQuiet = (& $ovLogLike '*the Rust host did not start (*').Count -eq $rwL0 -and $script:RwSpawn.Count -eq 0
    $rwGot.watchBad = Watch-ChatOverlayRustStart (& $rwProc $true 3) -UiExe $rwExe -Open 'console' -Fallback
    $rwBadLog = @(& $ovLogLike '*the Rust host did not start (it exited (3) before it took the lock) - cyberdeck tries again')
    $rwGot.watchNoFb = Watch-ChatOverlayRustStart 'boom' -UiExe $rwExe -Open ''
    $rwNoFbLog = @(& $ovLogLike '*the Rust host did not start (it would not start: boom) - cyberdeck tries again')
    $rwNothing = $script:RwSpawn.Count -eq 0 -and -not [System.IO.File]::Exists((Get-ChatqNativeFile 'host-fuse.json')) -and -not [System.IO.File]::Exists((Get-ChatqNativeFile 'panel-fuse.json')) -and -not $env:CHATQ_RUST_HOST_HANDOVER
}
finally {
    $script:ChatRoot = $rwKeep.Root
    $env:CHATQ_RUST_HOST = $rwKeep.Env
    $env:CHATQ_RUST_HOST_HANDOVER = $rwKeep.Hand
    $script:ChatqIsWindows = $rwKeep.Win
    $script:ChatOverlaySpawn = $rwKeep.Spawn
    $script:ChatOverlayRustWatchMs = $rwKeep.Ms
    Restore-TestFile $script:ChatqConfigPath $rwKeep.Cfg
    Restore-TestFile (Get-ChatqNativeFile 'panel-fuse.json') $rwKeep.PFuse
    Restore-TestFile (Get-ChatqNativeFile 'host-fuse.json') $rwKeep.HFuse
    Restore-TestFile (Get-ChatqNativeFile 'host-starts.json') $rwKeep.Starts
    Remove-Item -LiteralPath $rwRoot -Recurse -Force -EA SilentlyContinue
}
Check 'a Rust start is watched: the lock held, or an exit 0, is a start; an exit before the lock, an exe that would not start, or no lock in time is not' (
    $rwGot.held -eq '' -and $rwGot.exit0 -eq '' -and $rwGot.exit3 -eq 'it exited (3) before it took the lock' -and $rwGot.string -eq 'it would not start: Access is denied' -and
    $rwGot.late -eq 'it took no lock in 0.3 s' -and $rwLateMs -ge 250 -and $rwLateMs -lt 5000 -and
    (-not $rwKeep.Win -or ($rwGot.real3 -eq 'it exited (3) before it took the lock' -and $rwGot.real0 -eq ''))) "$($rwGot | ConvertTo-Json -Compress) $rwLateMs"
Check 'a failed Rust start is a line in overlay.log with its why and nothing else - no fuse file, no hand-over, no other host started, with -Fallback or without; a good one says nothing' (
    $rwGot.watchGood -eq $true -and $rwQuiet -and $rwGot.watchBad -eq $false -and $rwBadLog.Count -ge 1 -and $rwGot.watchNoFb -eq $false -and $rwNoFbLog.Count -ge 1 -and $rwNothing) "$($rwGot | ConvertTo-Json -Compress) $rwQuiet $($rwBadLog.Count) $($rwNoFbLog.Count) $rwNothing"
# The exe's own launcher (Start-ChatOverlayLauncher): 0, 4, 5 and one still
# running are its to have; any other code, or an exe that will not start, is a
# start the old way. .cmd files stand for the exe, each writing down the words
# and the CHATQ_OVERLAY it got.
if ($script:ChatqIsWindows) {
    $lnKeep = @{ Ms = $script:ChatOverlayLauncherMs; Overlay = $env:CHATQ_OVERLAY }
    $lnDir = Join-Path $sb 'ov-launcher'
    [void][IO.Directory]::CreateDirectory($lnDir)
    $lnGot = [ordered]@{}
    $lnSaid = ''
    try {
        Remove-Item env:CHATQ_OVERLAY -EA SilentlyContinue
        foreach ($c in 0, 4, 5, 1, 64, 101) {
            $lnCmd = Join-Path $lnDir "exit$c.cmd"
            [IO.File]::WriteAllText($lnCmd, "@echo %* [%CHATQ_OVERLAY%]>`"%~dp0said$c.txt`"`r`n@exit $c`r`n")
            $script:ChatOverlayLauncherMs = 30000
            $lnGot["c$c"] = Start-ChatOverlayLauncher $lnCmd 'console'
        }
        $lnSaid = [string](Get-Content -LiteralPath (Join-Path $lnDir 'said0.txt') -Raw -EA SilentlyContinue)
        $lnSlow = Join-Path $lnDir 'slow.cmd'
        [IO.File]::WriteAllText($lnSlow, "@ping -n 6 127.0.0.1 >nul`r`n@exit 101`r`n")
        $script:ChatOverlayLauncherMs = $lnKeep.Ms
        $lnT = [Diagnostics.Stopwatch]::StartNew()
        $lnGot.slow = Start-ChatOverlayLauncher $lnSlow ''
        $lnMs = $lnT.ElapsedMilliseconds
        $lnEmpty = Join-Path $lnDir 'empty.exe'
        [IO.File]::WriteAllBytes($lnEmpty, [byte[]]@())
        $lnGot.empty = Start-ChatOverlayLauncher $lnEmpty ''
        $lnGot.none = Start-ChatOverlayLauncher (Join-Path $lnDir 'no-such.exe') ''
    }
    finally {
        $script:ChatOverlayLauncherMs = $lnKeep.Ms
        $env:CHATQ_OVERLAY = $lnKeep.Overlay
        Remove-Item -LiteralPath $lnDir -Recurse -Force -EA SilentlyContinue
    }
    Check 'the exe''s launcher has a start it ends with 0, 4 or 5, or still watches after a second; any other code, or an exe that will not start, is left to the old way' (
        $lnGot.c0 -eq $true -and $lnGot.c4 -eq $true -and $lnGot.c5 -eq $true -and $lnGot.c1 -eq $false -and $lnGot.c64 -eq $false -and $lnGot.c101 -eq $false -and
        $lnGot.slow -eq $true -and $lnMs -ge 900 -and $lnMs -lt 4500 -and $lnGot.empty -eq $false -and $lnGot.none -eq $false) "$($lnGot | ConvertTo-Json -Compress) $lnMs"
    Check 'the launcher is given --launch, the data folder and --open console, and a start sets no CHATQ_OVERLAY' (
        $lnSaid -like '--launch "*" --open console `[`]*') "'$lnSaid'"

    # which way Start-ChatOverlayProcess goes, the same answer and words either
    # way: a stand-in Start-Process for the hidden PowerShell's
    $lrKeep = @{ Root = $script:ChatRoot; Spawn = $script:ChatOverlaySpawn; Seam = $script:ChatOverlayLauncherSeam; Cfg = Read-TestFile $script:ChatqConfigPath }
    $lrRoot = Join-Path $script:ChatqData 'launcher-root'
    $lrGot = [ordered]@{}
    try {
        $script:ChatRoot = $lrRoot
        $lrExe = [System.IO.Path]::Combine($lrRoot, 'bin', (Get-ChatOverlayPanelVersion), 'x86_64-pc-windows-msvc', 'chatq-overlay.exe')
        [void][IO.Directory]::CreateDirectory([System.IO.Path]::GetDirectoryName($lrExe))
        [IO.File]::WriteAllBytes($lrExe, [byte[]]@())
        $script:ChatOverlaySpawn = $null
        function Start-Process { param($FilePath, $ArgumentList, $WindowStyle, $WorkingDirectory) $script:LrPs += @([IO.Path]::GetFileName($FilePath)); if ($script:LrThrow) { throw 'no room' } }
        $lrRun = {
            param([string]$Name, [bool]$Takes, [bool]$Throw = $false)
            $script:LrAsked = 0; $script:LrPs = @(); $script:LrThrow = $Throw; $script:LrTakes = $Takes
            $script:ChatOverlayLauncherSeam = { param($Exe, $Open) $script:LrAsked++; $script:LrTakes }
            $out = @(Start-ChatOverlayProcess -Open console *>&1)
            $lrGot[$Name] = "$($script:LrAsked)|$($script:LrPs -join ',')|$(($out | ForEach-Object { "$_".Trim() }) -join '/')"
        }
        & $lrRun 'exe' $true
        & $lrRun 'back' $false
        & $lrRun 'broke' $false $true
    }
    finally {
        Remove-Item function:Start-Process -EA SilentlyContinue
        $script:ChatRoot = $lrKeep.Root
        $script:ChatOverlaySpawn = $lrKeep.Spawn
        $script:ChatOverlayLauncherSeam = $lrKeep.Seam
        Restore-TestFile $script:ChatqConfigPath $lrKeep.Cfg
        Remove-Item -LiteralPath $lrRoot -Recurse -Force -EA SilentlyContinue
    }
    Check 'a start goes through the exe''s launcher, else the hidden PowerShell''s, with the same answer and the same words' (
        $lrGot.exe -eq '1||True' -and $lrGot.back -eq '1|powershell.exe|True' -and
        $lrGot.broke -eq '1|powershell.exe|cannot start the overlay: no room/False') "$($lrGot | ConvertTo-Json -Compress)"
}
# A Mac's host is the Rust one and no other: whatever config.json or
# CHATQ_ENGINE_LAUNCH says, and where there is no exe, or one that does not
# start, it says why and starts nothing.
# Windows' files have no exec bit, so a stand-in answers for it here
$mcKeep = @{ Root = $script:ChatRoot; Win = $script:ChatqIsWindows; Mac = $script:ChatIsMac; Spawn = $script:ChatOverlaySpawn; Seam = $script:ChatOverlayLauncherSeam
    Engine = $env:CHATQ_ENGINE_LAUNCH; Cfg = Read-TestFile $script:ChatqConfigPath; Miss = Read-TestFile (Get-ChatqNativeFile 'panel-missing.json')
    Run = ${function:Test-ChatqNativeRunnable}; Says = ${function:Get-ChatOverlayExeVersion} }
$mcRoot = Join-Path $script:ChatqData 'mac-root'
$mcGot = [ordered]@{}
try {
    $script:ChatRoot = $mcRoot
    $script:ChatqIsWindows = $false
    $script:ChatIsMac = $true
    $env:CHATQ_ENGINE_LAUNCH = $null
    function Test-ChatqNativeRunnable { param([string]$Path) return ($script:McBit -and [System.IO.File]::Exists($Path)) }
    $script:McBit = $true
    $mcVer = Get-ChatOverlayPanelVersion
    # what the empty stand-in would say to --version
    function Get-ChatOverlayExeVersion { param([string]$Path) return $script:McSays }
    $script:McSays = $mcVer
    $mcExe = [System.IO.Path]::Combine($mcRoot, 'bin', $mcVer, 'universal-apple-darwin/chatq-overlay')
    [void][IO.Directory]::CreateDirectory([System.IO.Path]::GetDirectoryName($mcExe))
    [IO.File]::WriteAllBytes($mcExe, [byte[]]@())
    $mcCfg = { param([string]$Text) [System.IO.File]::WriteAllText($script:ChatqConfigPath, $Text, $utf8) }
    $script:ChatOverlaySpawn = { param($Open, $UiExe, $Kind) $script:McKind = "$Kind|$UiExe"; $true }
    $mcPick = {
        param([string]$Name, [string]$Text)
        & $mcCfg $Text
        $script:McKind = ''
        [void](Start-ChatOverlayProcess)
        $mcGot[$Name] = $script:McKind
    }
    & $mcPick 'no host' '{}'
    & $mcPick 'ps' '{"overlay":{"host":"ps"}}'
    & $mcPick 'shadow' '{"overlay":{"host":"shadow"}}'
    & $mcPick 'unreadable' '{'
    Remove-Item -LiteralPath $script:ChatqConfigPath -Force -EA SilentlyContinue
    $script:McKind = ''
    [void](Start-ChatOverlayProcess)
    $mcGot['no config'] = $script:McKind
    # the real launch: the exe's launcher's stand-in, and no other process
    $script:ChatOverlaySpawn = $null
    & $mcCfg '{}'
    Remove-Item -LiteralPath (Get-ChatqNativeFile 'panel-missing.json') -Force -EA SilentlyContinue
    function Start-Process { param($FilePath, $ArgumentList, $WorkingDirectory, $RedirectStandardOutput, $RedirectStandardError) $script:McPs += @([IO.Path]::GetFileName($FilePath)) }
    $mcRun = {
        param([string]$Name, [bool]$Takes, [string]$Logs = '')
        $script:McAsked = 0; $script:McPs = @(); $script:McTakes = $Takes; $script:McLogs = $Logs
        $script:ChatOverlayLauncherSeam = { param($Exe, $Open) $script:McAsked++; if ($script:McLogs) { Write-ChatOverlayLog $script:McLogs -Always }; $script:McTakes }
        $out = @(Start-ChatOverlayProcess *>&1)
        $mcGot[$Name] = "$($script:McAsked)|$($script:McPs -join ',')|$(($out | ForEach-Object { "$_".Trim() }) -join '/')"
    }
    & $mcRun 'takes' $true
    $env:CHATQ_ENGINE_LAUNCH = 'ps'
    & $mcRun 'engine ps' $true
    $env:CHATQ_ENGINE_LAUNCH = $null
    # an older line of the same kind: not this start's reason
    Write-ChatOverlayLog 'the Rust host did not start (it was a while ago) - cyberdeck tries again' -Always
    $mcSaidA = (& $ovLogLike '*The overlay did not start (*). See data/logs/overlay.log').Count
    & $mcRun 'fails' $false
    & $mcRun 'fails and says' $false 'the Rust host did not start (it exited (3) before it took the lock) - cyberdeck tries again'
    $mcSaidN = (& $ovLogLike '*The overlay did not start (*). See data/logs/overlay.log').Count - $mcSaidA
    $script:McBit = $false
    $mcNoBit = Get-ChatOverlayPanelMissing $mcVer
    & $mcRun 'no bit' $true
    $script:McBit = $true
    # an exe of another version in this one's folder would restart without end
    $script:McSays = '0.0.1'
    & $mcRun 'other version' $true
    $script:McSays = ''
    & $mcRun 'no version' $true
    $script:McSays = $mcVer
    Remove-Item -LiteralPath $mcExe -Force
    Remove-Item -LiteralPath (Get-ChatqNativeFile 'panel-missing.json') -Force -EA SilentlyContinue
    $mcMissing = "*no overlay for $mcVer - The overlay's program is missing: *universal-apple-darwin*"
    $mcN0 = (& $ovLogLike $mcMissing).Count
    & $mcRun 'no exe' $true
    & $mcRun 'no exe again' $true
    $mcN1 = (& $ovLogLike $mcMissing).Count
    $mcNoExeFlag = $script:ChatOverlayNoExe
    # a second reason under one version is logged too, once
    [IO.File]::WriteAllBytes($mcExe, [byte[]]@())
    $script:McBit = $false
    $mcNotExec = "*no overlay for $mcVer - *is not executable*"
    $mcB0 = (& $ovLogLike $mcNotExec).Count
    & $mcRun 'then no bit' $true
    & $mcRun 'then no bit again' $true
    $mcB1 = (& $ovLogLike $mcNotExec).Count
    $script:McBit = $true
    Remove-Item -LiteralPath $mcExe -Force
    $mcZip = Get-ChatOverlayPanelMissing $mcVer
    [void][IO.Directory]::CreateDirectory((Join-Path $mcRoot 'native\overlay'))
    [IO.File]::WriteAllText((Join-Path $mcRoot 'native\overlay\Cargo.toml'), '')
    $mcRepo = Get-ChatOverlayPanelMissing $mcVer
    # the launcher itself: no window to hide off Windows, streams of its own,
    # and a launcher's 4 (on Windows: it handed over) is no start here
    $script:ChatOverlayLauncherSeam = $null
    function Start-Process {
        param($FilePath, $ArgumentList, $WindowStyle, $WorkingDirectory, $RedirectStandardOutput, $RedirectStandardError, [switch]$PassThru)
        $script:McArgs = "$ArgumentList|$WindowStyle|$([IO.Path]::GetFileName([string]$RedirectStandardOutput))|$([IO.Path]::GetFileName([string]$RedirectStandardError))"
        $p = [pscustomobject]@{ Handle = 1; ExitCode = $script:McCode }
        $p | Add-Member -MemberType ScriptMethod -Name WaitForExit -Value { param($Ms) $true }
        $p
    }
    [IO.File]::WriteAllText($mcExe, '')
    $mcCodes = @(foreach ($c in 0, 5, 4, 3) { $script:McCode = $c; "$c=$(Start-ChatOverlayLauncher $mcExe '')" })
    $mcWhy = $script:ChatOverlayLauncherWhy
    Remove-Item function:Start-Process
    $script:ChatIsMac = $false
    $mcNeither = Start-ChatOverlayProcess
    $mcNeitherExe = Get-ChatOverlayPanelExe
}
finally {
    Remove-Item function:Start-Process -EA SilentlyContinue
    ${function:Test-ChatqNativeRunnable} = $mcKeep.Run
    if ($mcKeep.Says) { ${function:Get-ChatOverlayExeVersion} = $mcKeep.Says }
    $script:ChatRoot = $mcKeep.Root
    $script:ChatqIsWindows = $mcKeep.Win
    $script:ChatIsMac = $mcKeep.Mac
    $script:ChatOverlaySpawn = $mcKeep.Spawn
    $script:ChatOverlayLauncherSeam = $mcKeep.Seam
    $env:CHATQ_ENGINE_LAUNCH = $mcKeep.Engine
    Restore-TestFile $script:ChatqConfigPath $mcKeep.Cfg
    Restore-TestFile (Get-ChatqNativeFile 'panel-missing.json') $mcKeep.Miss
    Remove-Item -LiteralPath $mcRoot -Recurse -Force -EA SilentlyContinue
}
Check 'a Mac starts the Rust host, with no config, no host named, host ps or shadow, or a config that cannot be read' (
    @($mcGot['no host'], $mcGot['no config'], $mcGot['ps'], $mcGot['shadow'], $mcGot['unreadable'] | Where-Object { $_ -eq "rust|$mcExe" }).Count -eq 5) "$($mcGot | ConvertTo-Json -Compress)"
Check 'a Mac''s start is the exe''s launcher and nothing else, CHATQ_ENGINE_LAUNCH=ps or not' (
    $mcGot['takes'] -eq '1||True' -and $mcGot['engine ps'] -eq '1||True') "$($mcGot['takes']) / $($mcGot['engine ps'])"
Check 'a Mac''s host that did not start: nothing else is started, and one line says why at the shell and in overlay.log - the launcher''s own words where it wrote any since, never an older line''s' (
    $mcGot['fails'] -eq '1||The overlay did not start (it would not start). See data/logs/overlay.log/False' -and
    $mcGot['fails and says'] -eq '1||The overlay did not start (it exited (3) before it took the lock). See data/logs/overlay.log/False' -and $mcSaidN -eq 2) "$($mcGot['fails']) / $($mcGot['fails and says']) / $mcSaidN"
$mcSaid = Join-Path (Join-Path (Join-Path $mcRoot 'bin') $mcVer) 'universal-apple-darwin/chatq-overlay'
Check 'a Mac with no exe or one without its exec bit: nothing started, one line at the shell each time and in overlay.log once a version' (
    $mcGot['no exe'] -eq "0||The overlay's program is missing: $mcSaid. Reinstall the extension, or run install.ps1 again./False" -and $mcGot['no exe again'] -eq $mcGot['no exe'] -and
    $mcGot['no bit'] -eq "0||$mcSaid is not executable. Run: chmod 755 $mcSaid/False" -and
    $mcN1 - $mcN0 -eq 1 -and $mcNoExeFlag -and $mcNoBit.Log -eq "no overlay for $mcVer - $mcSaid is not executable. Run: chmod 755 $mcSaid" -and
    $mcZip.Fix -like "The overlay's program is missing: *universal-apple-darwin*. Reinstall the extension, or run install.ps1 again." -and
    $mcRepo.Fix -like "The overlay's program is missing: *. Build it again from $mcRoot`: sh native/stage-mac.sh") "$($mcGot['no exe']) / $($mcGot['no bit']) / $mcN0 $mcN1 / $($mcZip.Fix) / $($mcRepo.Fix)"
Check 'a Mac with an exe of another version in this one''s folder, or one macOS will not run: nothing started, and the line says which and what mends it' (
    $mcGot['other version'] -eq "0||$mcSaid is version 0.0.1, this copy is $mcVer. Reinstall the extension, or run install.ps1 again./False" -and
    $mcGot['no version'] -eq "0||macOS did not run $mcSaid. If it was downloaded in a browser, run: xattr -d com.apple.quarantine $mcSaid/False") "$($mcGot['other version']) / $($mcGot['no version'])"
Check 'a Mac''s second reason under one version is one more line in overlay.log, and no more' ($mcB1 - $mcB0 -eq 1) "$mcB0 $mcB1"
if ($script:ChatqIsWindows) {
    # the reader itself, over stand-ins Windows can run
    $mvExe = Join-Path $script:ChatqData 'says.cmd'
    [System.IO.File]::WriteAllText($mvExe, "@echo chatq-overlay 1.2.3`r`n")
    $mvSays = Get-ChatOverlayExeVersion $mvExe
    [System.IO.File]::WriteAllText($mvExe, "@exit /b 0`r`n")
    $mvNone = Get-ChatOverlayExeVersion $mvExe
    Remove-Item -LiteralPath $mvExe -Force
    Check 'the version an exe says is read from --version; one that says none, or will not start, gives none' (
        $mvSays -eq '1.2.3' -and $mvNone -eq '' -and (Get-ChatOverlayExeVersion $mvExe) -eq '') "'$mvSays' '$mvNone'"
}
Check 'a Mac''s launcher is given --launch, no window style, and files of its own for its output; only 0 and 5 are a start there' (
    $script:McArgs -like '--launch "*"||overlay-launch.out|overlay-launch.err' -and ($mcCodes -join ' ') -eq '0=True 5=True 4=False 3=False' -and $mcWhy -eq 'its launcher ended with 3') "'$($script:McArgs)' $($mcCodes -join ' ') / $mcWhy"
Check 'neither Windows nor a Mac: no exe, and nothing started' ($mcNeither -eq $false -and $mcNeitherExe -eq '') "$mcNeither '$mcNeitherExe'"
# a Rust host that took the lock and then died wrote its start first: its own
# count of unclean starts has that strike, the watch does not count it again
$rsKeep = @{ Starts = Read-TestFile (Get-ChatqNativeFile 'host-starts.json') }
try {
    [System.IO.File]::WriteAllText((Get-ChatqNativeFile 'host-starts.json'), '{"starts":[{"pid":4242,"version":"x","at":0,"clean":false}]}')
    $rsOwn = Wait-ChatOverlayRustStart ([pscustomobject]@{ HasExited = $true; ExitCode = 7; Id = 4242 })
    $rsOther = Wait-ChatOverlayRustStart ([pscustomobject]@{ HasExited = $true; ExitCode = 7; Id = 4243 })
}
finally { Restore-TestFile (Get-ChatqNativeFile 'host-starts.json') $rsKeep.Starts }
Check 'a Rust host that took the lock and then died (its pid in host-starts.json) is its own count''s strike, not the watch''s' (
    $rsOwn -eq '' -and $rsOther -eq 'it exited (7) before it took the lock') "'$rsOwn' / '$rsOther'"
# no starts file, one that is not JSON, or one with no starts: a plain early exit
$rmKeep = @{ Starts = Read-TestFile (Get-ChatqNativeFile 'host-starts.json') }
$rmDead = [pscustomobject]@{ HasExited = $true; ExitCode = 7; Id = 4242 }
$rmGot = @()
try {
    Remove-Item -LiteralPath (Get-ChatqNativeFile 'host-starts.json') -Force -EA SilentlyContinue
    $rmGot += Wait-ChatOverlayRustStart $rmDead
    [System.IO.File]::WriteAllText((Get-ChatqNativeFile 'host-starts.json'), '{not json')
    $rmGot += Wait-ChatOverlayRustStart $rmDead
    [System.IO.File]::WriteAllText((Get-ChatqNativeFile 'host-starts.json'), '{"other":1}')
    $rmGot += Wait-ChatOverlayRustStart $rmDead
}
finally { Restore-TestFile (Get-ChatqNativeFile 'host-starts.json') $rmKeep.Starts }
Check 'a Rust exit before the lock with no starts file, a broken one or none of starts is a failed start' (
    @($rmGot | Where-Object { $_ -eq 'it exited (7) before it took the lock' }).Count -eq 3) "$($rmGot -join '|')"
# the launch: the exe first, with the caller's environment, its handle kept
$rlExe = 'C:\it''s\bin\chatq-overlay.exe'
$rl = Get-ChatOverlayLaunch -UiExe $rlExe -Open console
$rlDec = [System.Text.Encoding]::Unicode.GetString([Convert]::FromBase64String($rl.Args[-1]))
$rlAt = $rlDec.IndexOf("Start-Process -FilePath 'C:\it''s\bin\chatq-overlay.exe'")
Check 'the Rust launch is a hidden PowerShell that starts the exe first with --host, the data folder and --open console, keeps its handle, then loads the loader and watches it - no -Fallback, no CHATQ_ALLPARTS' (
    $rlDec -eq $rl.Command -and $rlAt -ge 0 -and $rlAt -lt $rlDec.IndexOf('CHATQ_OVERLAY') -and $rlDec.Contains('-PassThru') -and $rlDec.Contains('$p.Handle') -and
    $rlDec.Contains('--host "') -and $rlDec.Contains('--open console') -and $rlDec.Contains('-WindowStyle Hidden') -and
    $rlDec.Contains('Watch-ChatOverlayRustStart $p') -and -not $rlDec.Contains('-Fallback') -and -not $rlDec.Contains('CHATQ_ALLPARTS=') -and
    -not $rlDec.Contains('Start-ChatOverlayHost') -and -not $rlDec.Contains('Start-ChatOverlayHeadlessHost') -and
    $rlDec.IndexOf('-PassThru') -lt $rlDec.IndexOf('Watch-ChatOverlayRustStart')) $rlDec

# and where it starts: your home folder, never the folder of the shell that
# started it, which it would hold for as long as the overlay is open. Started
# for real, from a folder whose [1] Windows PowerShell 5.1 reads as a
# wildcard, with a stand-in script whose host only writes down the folder it
# finds itself in, and the CHATQ_ALLPARTS its load had and its host has. On
# Windows the exe is the version's, staged empty in a folder of the test's own:
# it will not start, and the watch is told so. Started by a process without
# CHATQ_ALLPARTS. Linux has no overlay to start.
$ocwStub = Join-Path $sb 'overlay-stub-cwd.ps1'
[IO.File]::WriteAllText($ocwStub, @'
$global:OcwFile = Join-Path $PSScriptRoot 'overlay-cwd.txt'
$global:OcwAll = [string]$env:CHATQ_ALLPARTS
function Watch-ChatOverlayRustStart { [IO.File]::WriteAllText($global:OcwFile, (@([Environment]::CurrentDirectory, $global:OcwAll, $env:CHATQ_ALLPARTS, $env:CHATQ_OVERLAY) -join '|')) }
'@, $utf8)
$ocwOut = Join-Path $sb 'overlay-cwd.txt'
$ocwFrom = Join-Path $sb 'ov[1]'
$ocwRoot = Join-Path $sb 'ov-root'
[void][IO.Directory]::CreateDirectory($ocwFrom)
if ($script:ChatqIsWindows) {
    $ocwWas = @{ Spawn = $script:ChatOverlaySpawn; Path = $script:ChatqScriptPath; All = $env:CHATQ_ALLPARTS; Root = $script:ChatRoot }
    $script:ChatOverlaySpawn = $null
    $script:ChatqScriptPath = $ocwStub
    Remove-Item env:CHATQ_ALLPARTS -EA SilentlyContinue
    $ocwExe = [System.IO.Path]::Combine($ocwRoot, 'bin', (Get-ChatOverlayPanelVersion), 'x86_64-pc-windows-msvc', 'chatq-overlay.exe')
    [void][IO.Directory]::CreateDirectory([System.IO.Path]::GetDirectoryName($ocwExe))
    [System.IO.File]::WriteAllBytes($ocwExe, [byte[]]@())
    $script:ChatRoot = $ocwRoot
    Push-Location -LiteralPath $ocwFrom
    try { $ocwOk = Start-ChatOverlayProcess }
    finally { Pop-Location; $script:ChatOverlaySpawn = $ocwWas.Spawn; $script:ChatqScriptPath = $ocwWas.Path; $env:CHATQ_ALLPARTS = $ocwWas.All; $script:ChatRoot = $ocwWas.Root }
    $ocwIn = ''
    $ocwUntil = (Get-Date).AddSeconds(60)
    while ($ocwOk -and -not $ocwIn -and (Get-Date) -lt $ocwUntil) {
        Start-Sleep -Milliseconds 200
        $ocwIn = try { [IO.File]::ReadAllText($ocwOut) } catch { '' }
    }
    $ocwAt, $ocwEnv = $ocwIn -split '\|', 2
    Check 'the overlay starts in your home folder, not the folder of the shell that started it, even one with [1] in its name' ($ocwOk -and
        ([string]$ocwAt).TrimEnd('\', '/') -eq $HOME.TrimEnd('\', '/')) "started $ocwOk, in '$ocwAt'"
    Check 'the Rust host''s start loads the collector''s parts alone - no CHATQ_ALLPARTS - and what it starts holds none of it, just the guard, for what that starts' (
        $ocwEnv -eq '||1') "'$ocwEnv'"
}
Remove-Item -LiteralPath $ocwStub, $ocwOut, $ocwFrom, $ocwRoot -Recurse -Force -EA SilentlyContinue
# a job the watcher held back for a reason of its own says that reason, in
# the words every reader shares - while the hold stands, and for a queued
# job only; any other wait is the ETA's
$dfNow = [datetime]'2026-09-28T14:10:00'
# as the watcher writes them: ISO, in UTC
$dfIso = { param([datetime]$d) $d.ToUniversalTime().ToString('o') }
$dfAt = & $dfIso $dfNow.AddMinutes(-8)
$dfJob = { param($why, $untilMin, $state = 'queued', $since = $dfAt)
    [pscustomobject]@{ id = 'df'; seq = 15; state = $state; deferWhy = $why; deferSince = $since; deferNote = 'npm run dev'
        deferUntil = $(if ($null -ne $untilMin) { & $dfIso $dfNow.AddMinutes($untilMin) } else { $null }) } }
$dfBg = Format-ChatOverlayDeferral (& $dfJob 'background' 5) $dfNow
$dfBgOld = Format-ChatOverlayDeferral (& $dfJob 'background' 5 'queued' (& $dfIso ([datetime]'2026-09-25T09:30:00'))) $dfNow
$dfBgNone = Format-ChatOverlayDeferral (& $dfJob 'background' 5 'queued' $null) $dfNow
$dfTab = Format-ChatOverlayDeferral (& $dfJob 'in-use' 1) $dfNow
$dfOthers = @((Format-ChatOverlayDeferral (& $dfJob 'background' -1) $dfNow), (Format-ChatOverlayDeferral (& $dfJob 'in-use' $null) $dfNow),
    (Format-ChatOverlayDeferral (& $dfJob 'vscode' 5) $dfNow), (Format-ChatOverlayDeferral (& $dfJob $null 5) $dfNow),
    (Format-ChatOverlayDeferral (& $dfJob 'background' 5 'running') $dfNow)) | Where-Object { $_ }
Check 'a held job''s reason: waits for a background command (since when), or for you to leave its tab; nothing once the hold is over, for another reason, or not queued' (
    $dfBg -eq 'waits for a background command (since 14:02)' -and $dfBgOld -eq 'waits for a background command (since Fri 09:30)' -and
    $dfBgNone -eq 'waits for a background command' -and $dfTab -eq 'waits for you to leave its tab' -and -not @($dfOthers).Count) "$dfBg | $dfBgOld | $dfBgNone | $dfTab | $(@($dfOthers) -join ',')"
# one maker of the words: the lists' and the history's (Format-ChatqDeferWhy)
# are the panel's, word for word, a wait from last week included; a busy
# chat, a reason of its own now, has no words - its time says it
$dfWeek = & $dfIso ([datetime]'2026-09-19T09:30:00')
$dfSame = @(foreach ($dfA in @(@('background', $dfAt), @('background', (& $dfIso ([datetime]'2026-09-25T09:30:00'))), @('background', $dfWeek), @('background', $null), @('in-use', $dfAt))) {
        $jb = & $dfJob $dfA[0] 5 'queued' $dfA[1]
        if ((Format-ChatqDeferWhy $jb $dfNow) -ne (Format-ChatOverlayDeferral $jb $dfNow)) { "$($dfA[0]) $($dfA[1])" } })
$dfWeekSays = Format-ChatqDeferWhy (& $dfJob 'background' 5 'queued' $dfWeek) $dfNow
$dfBusy = @((Format-ChatqDeferWhy (& $dfJob 'busy' 5) $dfNow), (Format-ChatOverlayDeferral (& $dfJob 'busy' 5) $dfNow)) | Where-Object { $_ }
Check 'a wait''s words come from one formatter: the lists'' and the panel''s the same, a week-old start as its date; busy has none' (
    -not $dfSame.Count -and $dfWeekSays -eq 'waits for a background command (since Sep 19)' -and -not @($dfBusy).Count) "$($dfSame -join ',') | $dfWeekSays | $(@($dfBusy) -join ',')"
# when a time needs its date
$nowS = Get-Date '2026-09-23T22:30:00'
$march = Get-Date '2026-03-13T16:38:00'
Check 'a time six months back shows its date, not a weekday that reads as last week' (
    (Format-ChatOverlayWhen $march $nowS) -eq 'Mar 13' -and (Format-ChatOverlayWhen $nowS.AddDays(-3) $nowS) -eq 'Sun 22:30' -and (Format-ChatOverlayWhen $nowS.AddHours(-1) $nowS) -eq '21:30')
# an open chat nothing has titled shows its first real prompt - read line by
# line, where every line had been read as one and none taken
$idUT = '0a0a0a0a-0a0a-40a0-80a0-0a0a0a0a0a11'
$null = New-OverlayChat $idUT @((OvUser '<command-name>/clear</command-name>'), (OvUser 'untitled first ask'), (OvReply), (OvUser 'a later ask'), (OvReply))
$cxUT = New-ChatOverlayContext
Update-ChatOverlayText $cxUT ([pscustomobject]@{ SessionId = $idUT; Cwd = $projO })
Check 'an open chat nothing has titled shows its first real prompt, past a noisy one' ($cxUT.Text[$idUT].First -eq 'untitled first ask') "$($cxUT.Text[$idUT].First)"
# recent: 5 unless set, 0 is off, held to 0 to 20
Set-OvConfig @{ recent = 0 }
$rcOff = (Get-ChatOverlayConfig).recent
Set-OvConfig @{ recent = 50 }
$rcHeld = (Get-ChatOverlayConfig).recent
Set-OvConfig @{ recent = 5 }
Check 'recent: 0 is off, and held to 0 to 20 in config.json' ($rcOff -eq 0 -and $rcHeld -eq 20 -and (Get-ChatOverlayConfig).recent -eq 5) "$rcOff $rcHeld"

# unread: a row carries its chat's mark
$uA = '0c0c0c0c-0c0c-40c0-80c0-0c0c0c0c0c01'
$uB = '0c0c0c0c-0c0c-40c0-80c0-0c0c0c0c0c02'
$uE = { param($sid) [pscustomobject]@{ SessionId = $sid; Pid = 1; Status = 'idle'; Cwd = $projO; StatusUpdatedAt = 1 } }
$uT = @{}
foreach ($k in $uA, $uB) { $uT[$k] = @{ Path = 'x'; AiTitle = "t $k" } }
$uR = @(Get-ChatOverlayRows -Sessions @((& $uE $uA), (& $uE $uB)) -Texts $uT -Unread @{ $uA = $true })
Check 'unread: a marked chat''s row carries it, one not marked does not' (
    @($uR | Where-Object { $_.unread }).Count -eq 1 -and @($uR | Where-Object { $_.unread })[0].sessionId -eq $uA) (($uR | ForEach-Object { "$($_.sessionId)=$($_.unread)" }) -join ' ')
# config.json's overlay.host, as Get-ChatOverlayConfig reads it
$shH = { param($v) (Get-ChatOverlayConfig ([pscustomobject]@{ overlay = [pscustomobject]@{ host = $v } })).host }
$shWin = $script:ChatqIsWindows
try {
    $script:ChatqIsWindows = $true
    $shW = @((Get-ChatOverlayConfig ([pscustomobject]@{ x = 1 })).host, (& $shH 'Shadow'), (& $shH 'PS'), (& $shH 'rust'), (& $shH 'RUST'), (& $shH 'wpf'), (& $shH $true))
    $script:ChatqIsWindows = $false
    $shMacWas = $script:ChatIsMac
    $script:ChatIsMac = $false
    $shL = @((Get-ChatOverlayConfig ([pscustomobject]@{ x = 1 })).host, (& $shH 'rust'), (& $shH 'wpf'))
    $script:ChatIsMac = $true
    $shM = @((Get-ChatOverlayConfig ([pscustomobject]@{ x = 1 })).host, (& $shH 'PS'), (& $shH 'wpf'))
    $script:ChatIsMac = $shMacWas
}
finally { $script:ChatqIsWindows = $shWin }
Check 'config: overlay.host rust on Windows and a Mac unless ps or shadow is chosen, any case; a word it does not know the default; ps on Linux' (
    ($shW -join ',') -eq 'rust,shadow,ps,rust,rust,rust,rust' -and ($shL -join ',') -eq 'ps,rust,ps' -and ($shM -join ',') -eq 'rust,ps,rust') "$($shW -join ',') / $($shL -join ',') / $($shM -join ',')"
$script:ChatqAliveSeam = $null
Remove-Item -LiteralPath $sessDir -Recurse -Force -EA SilentlyContinue
