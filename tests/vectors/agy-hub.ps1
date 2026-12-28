# tests/vectors/agy-hub.ps1: native/vectors/agy-hub.json, the live hub of an
# Antigravity home (Get-ChatAgyHub, src/agyhub.ps1) that agy_hub
# (native/crates/chatq-core/src/runpre.rs) finds the same. Input {files,
# procs}: the files of <home>\daemon, each {name, text, mtime} with mtime in
# Unix seconds (none: no daemon folder), and the running processes as pid ->
# start in Unix seconds. Answer {found, port, pid}: the newest file by write
# time whose JSON is a hub's (subclientType hub, a pid and an httpPort) and
# whose pid runs and started no later than the file's write.
#
# Input {kind: run | cancel} is the run through the hub
# (Invoke-ChatAgyHubRun, Invoke-ChatAgyHubCancel) that hubrun.rs answers the
# same: the hub, the clock and the send's note are scripted. {port (the
# launch's), hubPort (the live hub's, null for none), id, prompt, answers
# [{value | throw, times}] the hub's calls take in turn, noteBefore, noteDir
# (false: a file stands where the note's folder goes)} -> {code, lines, calls
# [{method, body, sec}], note (the file's name), noted (it is there after),
# waited (seconds slept)}; a cancel answers {took, calls, note, noted}. Read
# by native/crates/chatq-core/tests/agy_hub_vectors.rs.

function New-NvHubText([int]$ProcId, [int]$Port, [string]$Type = 'hub') {
    # what a hub writes; the token is a made-up one
    return (ConvertTo-NvJson ([ordered]@{ pid = $ProcId; httpPort = $Port; csrfToken = 'fake-csrf-0000'; subclientType = $Type }) -Compress)
}

function New-NvHubRunCases {
    # an answer of GetCascadeTrajectory: a status and the chat's steps
    $t = { param($status, $steps) $v = [ordered]@{ trajectory = [ordered]@{ steps = @($steps) } }; if ($status) { $v['status'] = "CASCADE_RUN_STATUS_$status" }; [ordered]@{ value = $v } }
    $reply = { param($text) [ordered]@{ type = 'CORTEX_STEP_TYPE_PLANNER_RESPONSE'; plannerResponse = [ordered]@{ response = $text } } }
    $user = [ordered]@{ type = 'CORTEX_STEP_TYPE_USER_INPUT' }
    $err = { param($short) [ordered]@{ type = 'CORTEX_STEP_TYPE_ERROR_MESSAGE'; errorMessage = [ordered]@{ error = [ordered]@{ shortError = $short } } } }
    $ok = [ordered]@{ value = [ordered]@{} }
    $throw = { param($why) [ordered]@{ throw = $why } }
    $times = { param($a, $n) $c = [ordered]@{}; foreach ($k in $a.Keys) { $c[$k] = $a[$k] }; $c['times'] = $n; $c }
    $idle = & $t 'IDLE' @()
    $busy = & $t 'RUNNING' @($user)
    $end = & $t 'IDLE' @($user, (& $reply 'done it'))
    $run = {
        param($name, $answers, $over)
        $in = [ordered]@{ kind = 'run'; port = 5000; hubPort = 5000; id = '22222222-2222-4222-8222-222222222222'; prompt = 'Fix the build.'; answers = @($answers); noteBefore = $false; noteDir = $true }
        if ($over) { foreach ($k in @($over.Keys | Sort-Object)) { $in[$k] = $over[$k] } }
        [ordered]@{ name = "run: $name"; input = $in }
    }
    & $run 'one reply' @($idle, $ok, $busy, $end)
    & $run 'a prompt with Hangul and lines' @($idle, $ok, $end) @{ prompt = (U '\ud55c\uad6d\uc5b4 "q" <a&b>\r\n\ub450 \uc904') }
    & $run 'the user''s own turn is waited out, and its steps are not ours' @((& $t 'RUNNING' @($user)), (& $t 'RUNNING' @($user, (& $reply 'theirs'))), (& $t 'IDLE' @($user, (& $reply 'theirs'))), $ok, (& $t 'IDLE' @($user, (& $reply 'theirs'), $user, (& $reply 'ours'))))
    & $run 'a reply is whole once a later step exists' @($idle, $ok, (& $t 'RUNNING' @($user, (& $reply 'first'))), (& $t 'RUNNING' @($user, (& $reply 'first'), (& $reply 'sec'))), (& $t 'IDLE' @($user, (& $reply 'first'), (& $reply 'second'))))
    & $run 'an empty last reply keeps the one before' @($idle, $ok, (& $t 'IDLE' @($user, (& $reply 'kept'), (& $reply ''))))
    & $run 'idle with a reply, never seen busy' @($idle, $ok, $idle, $end)
    & $run 'a status left out is idle, a null step is none' @([ordered]@{ value = [ordered]@{ trajectory = [ordered]@{ steps = @($null) } } }, $ok, [ordered]@{ value = [ordered]@{ trajectory = [ordered]@{ steps = @($user, $null, (& $reply 'r')) } } })
    & $run 'an empty answer reads as an idle chat with no steps' @([ordered]@{ value = $null }, $ok, $end)
    & $run 'an error step' @($idle, $ok, $busy, (& $t 'IDLE' @($user, (& $err 'quota reached'))))
    & $run 'an error step with no words' @($idle, $ok, (& $t 'IDLE' @($user, [ordered]@{ type = 'CORTEX_STEP_TYPE_ERROR_MESSAGE' })))
    & $run 'an error by its message alone, after a reply' @($idle, $ok, (& $t 'IDLE' @($user, (& $reply 'half'), [ordered]@{ errorMessage = [ordered]@{} })))
    & $run 'a long error is cut at 200' @($idle, $ok, (& $t 'IDLE' @($user, (& $err ('e' * 250)))))
    & $run 'no hub' @() @{ hubPort = $null }
    & $run 'the hub has another port' @() @{ hubPort = 5001 }
    & $run 'the chat cannot be read before the send' @((& $throw 'the Antigravity sidebar answered HTTP 500')) @{ noteBefore = $true }
    & $run 'the send is refused' @($idle, (& $throw 'the Antigravity sidebar answered HTTP 403'))
    & $run 'the send goes unanswered: said, not sent again' @($idle, (& $throw 'the Antigravity sidebar did not answer'))
    & $run 'the note cannot be written: nothing sent' @($idle) @{ noteDir = $false }
    & $run 'two misses, then on' @($idle, $ok, $busy, (& $throw 'x'), (& $throw 'x'), $busy, $end)
    & $run 'three misses in a row' @($idle, $ok, $busy, (& $throw 'x'), (& $throw 'x'), (& $throw 'x'), $end)
    & $run 'the turn never starts' @($idle, $ok, (& $times $idle 40))
    & $run 'a turn that starts late' @($idle, $ok, (& $times $idle 28), $busy, $end)
    $cancel = {
        param($name, $noted, $hubPort, $answers)
        [ordered]@{ name = "cancel: $name"; input = [ordered]@{ kind = 'cancel'; port = 5000; hubPort = $hubPort; id = 'a-1_b.c d'; noteBefore = $noted; noteDir = $true; answers = @($answers) } }
    }
    & $cancel 'a prompt was sent' $true 5000 @($ok)
    & $cancel 'nothing sent: nothing cancelled' $false 5000 @($ok)
    & $cancel 'the hub refuses' $true 5000 @((& $throw 'the Antigravity sidebar answered HTTP 500'))
    & $cancel 'the hub moved' $true 5001 @($ok)
}

function Invoke-NvHubRun($In, [string]$Case) {
    $nvW = @{ Answers = [System.Collections.Generic.Queue[object]]::new(); Calls = [System.Collections.Generic.List[object]]::new(); Now = [datetime]'2026-01-01T00:00:00'; Waited = 0.0; Port = $In.hubPort }
    foreach ($a in @($In.answers)) {
        if ($null -eq $a) { continue }
        $n = if ($a.PSObject.Properties['times']) { [int]$a.times } else { 1 }
        for ($i = 0; $i -lt $n; $i++) { $nvW.Answers.Enqueue($a) }
    }
    function Get-ChatAgyHub { param([string]$AgyHome) if ($null -ne $nvW.Port) { [pscustomobject]@{ Port = [int]$nvW.Port; Pid = 1; File = 'hub.json' } } }
    function Invoke-ChatAgyHub {
        param($Hub, [string]$Method, $Body, [int]$TimeoutSec = 30)
        $b = [ordered]@{}
        foreach ($k in @($Body.Keys | Sort-Object)) {
            if ($k -eq 'items') { $b['items'] = @($Body[$k] | ForEach-Object { [ordered]@{ text = [string]$_.text } }) }
            else { $b[[string]$k] = [string]$Body[$k] }
        }
        $nvW.Calls.Add([ordered]@{ method = $Method; body = $b; sec = $TimeoutSec })
        if (-not $nvW.Answers.Count) { throw 'the script ran out' }
        $a = $nvW.Answers.Dequeue()
        if ($a.PSObject.Properties['throw']) { throw [string]$a.throw }
        return $a.value
    }
    function Start-Sleep { param([int]$Milliseconds, [double]$Seconds) $s = $Seconds + $Milliseconds / 1000.0; $nvW.Now = $nvW.Now.AddSeconds($s); $nvW.Waited += $s }
    function Get-Date { $nvW.Now }
    $data = Enter-NvData $Case
    $script:ChatAgyHubSentDir = Join-Path $data 'agy-hub-sent'
    if (-not $In.noteDir) { [IO.File]::WriteAllText($script:ChatAgyHubSentDir, 'x') }
    $note = Get-ChatAgyHubSentPath $In.id
    if ($In.noteBefore) { $null = New-Item -ItemType Directory -Path $script:ChatAgyHubSentDir -Force; [IO.File]::WriteAllText($note, '') }
    if ($In.kind -eq 'cancel') {
        $took = Invoke-ChatAgyHubCancel -AgyHome (Join-Path $data 'agy') -Port $In.port -Id $In.id
        return [ordered]@{ took = [bool]$took; calls = @($nvW.Calls); note = (Split-Path -Leaf $note); noted = [bool](Test-Path -LiteralPath $note -PathType Leaf) }
    }
    $lines = [System.Collections.Generic.List[object]]::new()
    $code = Invoke-ChatAgyHubRun -AgyHome (Join-Path $data 'agy') -Port $In.port -Id $In.id -Prompt $In.prompt -Emit { param($Line) $lines.Add((ConvertFrom-Json $Line)) }
    # a note that cannot be written: the words are .NET's, chatqd's its own
    if (-not $In.noteDir) { $lines[$lines.Count - 1].result.error = '<the note>' }
    return [ordered]@{ code = [int]$code; lines = @($lines); calls = @($nvW.Calls); note = (Split-Path -Leaf $note); noted = [bool](Test-Path -LiteralPath $note -PathType Leaf); waited = [double]$nvW.Waited }
}

Register-NvVector -Name 'agy-hub' -About 'Get-ChatAgyHub (src/agyhub.ps1): the live hub of an Antigravity home from its daemon\hub_*.json files and the processes that run: {files [{name, text, mtime}] or null, procs {pid: start}} (times in Unix seconds) -> {found, port, pid}. kind run and cancel: Invoke-ChatAgyHubRun and Invoke-ChatAgyHubCancel over a scripted hub, clock and send note: {port, hubPort, id, prompt, answers [{value | throw, times}], noteBefore, noteDir} -> {code, lines, calls [{method, body, sec}], note, noted, waited} or {took, calls, note, noted}' -Cases {
    $hub = { param($n, $p, $port, $m, $type) [ordered]@{ name = $n; text = (New-NvHubText $p $port $(if ($type) { $type } else { 'hub' })); mtime = $m } }
    $cases = @(
        @('one live hub', @((& $hub 'hub_5000.json' 100 5000 2000)), @{ '100' = 1000 }),
        @('the newest write wins', @((& $hub 'hub_5000.json' 100 5000 2000), (& $hub 'hub_5001.json' 101 5001 3000)), @{ '100' = 1000; '101' = 1000 }),
        @('the newest is stale: a dead pid, the next one', @((& $hub 'hub_5000.json' 100 5000 2000), (& $hub 'hub_5001.json' 101 5001 3000)), @{ '100' = 1000 }),
        @('a pid reused after the file was written', @((& $hub 'hub_5000.json' 100 5000 2000)), @{ '100' = 2500 }),
        @('a start in the same second as the write', @((& $hub 'hub_5000.json' 100 5000 2000)), @{ '100' = 2000 }),
        @('a dead pid', @((& $hub 'hub_5000.json' 100 5000 2000)), @{}),
        @('a subclientType that is not hub', @((& $hub 'hub_5000.json' 100 5000 2000 'agent')), @{ '100' = 1000 }),
        @('a file that is not a hub_ file', @([ordered]@{ name = 'other_5000.json'; text = (New-NvHubText 100 5000); mtime = 2000 }), @{ '100' = 1000 }),
        @('unreadable JSON, then a live hub', @([ordered]@{ name = 'hub_5002.json'; text = '{"pid": 100, "httpPo'; mtime = 3000 }, (& $hub 'hub_5000.json' 100 5000 2000)), @{ '100' = 1000 }),
        @('JSON with no port', @([ordered]@{ name = 'hub_5000.json'; text = '{"pid":100,"subclientType":"hub"}'; mtime = 2000 }), @{ '100' = 1000 }),
        @('an empty folder', @(), @{ '100' = 1000 }),
        @('no daemon folder', $null, @{ '100' = 1000 })
    )
    foreach ($c in $cases) { [ordered]@{ name = $c[0]; input = [ordered]@{ files = $c[1]; procs = $c[2] } } }
    New-NvHubRunCases
} -Expect {
    param($In, $Name)
    if ($In.PSObject.Properties['kind']) { return (Invoke-NvHubRun $In $Name) }
    $agyHome = Join-Path (Enter-NvData $Name) 'agy'
    if ($null -ne $In.files) {
        $dir = Join-Path $agyHome 'daemon'
        $null = New-Item -ItemType Directory -Path $dir -Force
        foreach ($f in @($In.files)) {
            $p = Join-Path $dir $f.name
            [IO.File]::WriteAllText($p, [string]$f.text, $script:NvUtf8)
            (Get-Item -LiteralPath $p).LastWriteTimeUtc = [DateTimeOffset]::FromUnixTimeSeconds([long]$f.mtime).UtcDateTime
        }
    }
    $procs = $In.procs
    $h = Get-ChatAgyHub $agyHome -StartOf {
        param($ProcId)
        $p = $procs.PSObject.Properties[[string]$ProcId]
        if ($p) { [DateTimeOffset]::FromUnixTimeSeconds([long]$p.Value).UtcDateTime } else { $null }
    }
    if (-not $h) { return [ordered]@{ found = $false; port = $null; pid = $null } }
    return [ordered]@{ found = $true; port = $h.Port; pid = $h.Pid }
}
