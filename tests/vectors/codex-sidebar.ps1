# tests/vectors/codex-sidebar.ps1: native/vectors/codex-sidebar.json, the
# process half of the Codex sidebar test (Test-ChatCodexSidebarProc,
# src/codex-appserver.ps1) that codex_sidebar_of
# (native/crates/chatq-core/src/live/procs.rs) answers the same. Input
# {processes}: [{pid, parent, name}], the names as the table is read, with or
# without .exe. Answer {sidebar}: a process named codex whose parent is
# named Code or Code - Insiders runs (names case-blind, one .exe cut).
#
# Input {kind: run | cancel} is the run through the sidebar
# (Invoke-ChatCodexSidebarRun, Remove-ChatCodexQueued) that sidebarrun.rs
# answers the same: the rollout is a real file, and the clock, the hold on it,
# its write time, the app-server and the headless codex are scripted. {prompt,
# rollout [lines at the start], held, stale (the file was written an hour
# ago), ticks [{append, held}] applied one per sleep, rpc [{ok: false} |
# {error} | {result}] taken in turn, headless (its exit code)} -> {code,
# lines, rpc [{method, params}], slept (seconds)}; a cancel answers {removed,
# rpc}. Read by native/crates/chatq-core/tests/codex_sidebar_vectors.rs.

function New-NvSidebarRunCases {
    # rollout lines, as codex writes them
    $line = { param($type, $payload, $at) ConvertTo-NvJson ([ordered]@{ timestamp = $(if ($at) { $at } else { '2020-01-01T00:00:00.000Z' }); type = $type; payload = $payload }) -Compress }
    $start = { param($turn, $at) & $line 'event_msg' ([ordered]@{ type = 'task_started'; turn_id = $turn }) $at }
    $done = { param($turn, $last) & $line 'event_msg' ([ordered]@{ type = 'task_complete'; turn_id = $turn; last_agent_message = $last }) }
    $abort = { param($turn) & $line 'event_msg' ([ordered]@{ type = 'turn_aborted'; turn_id = $turn }) }
    $err = { param($msg) & $line 'event_msg' ([ordered]@{ type = 'error'; message = $msg }) }
    $user = { param($text) & $line 'response_item' ([ordered]@{ type = 'message'; role = 'user'; content = @([ordered]@{ type = 'input_text'; text = $text }) }) }
    $agent = { param($text) & $line 'response_item' ([ordered]@{ type = 'message'; role = 'assistant'; content = @([ordered]@{ type = 'output_text'; text = $text }) }) }
    $tool = { param($kind) & $line 'response_item' ([ordered]@{ type = $kind; name = 'x' }) }
    $prompt = 'Fix the build.'
    $mine = @((& $start 'u1'), (& $user $prompt))
    $tick = { param($lines, $held) $t = [ordered]@{ append = @($lines) }; if ($null -ne $held) { $t['held'] = [bool]$held }; $t }
    $added = [ordered]@{ result = [ordered]@{} }
    $queued = [ordered]@{ result = [ordered]@{ data = @([ordered]@{ id = 'q9'; clientUserMessageId = 'CHATQ-J1-1' }) } }
    $empty = [ordered]@{ result = [ordered]@{ data = @() } }
    $deleted = [ordered]@{ result = [ordered]@{ deleted = $true } }
    $kept = [ordered]@{ result = [ordered]@{ deleted = $false } }
    $silent = [ordered]@{ ok = $false }
    $refused = [ordered]@{ error = 'no such method' }
    $run = {
        param($name, $ticks, $rpc, $over)
        $in = [ordered]@{ kind = 'run'; prompt = $prompt; rollout = @(); held = $true; stale = $false; ticks = @($ticks); rpc = @($rpc); headless = 0 }
        if ($over) { foreach ($k in @($over.Keys | Sort-Object)) { $in[$k] = $over[$k] } }
        [ordered]@{ name = "run: $name"; input = $in }
    }
    $whole = & $tick ($mine + @((& $agent 'on it'), (& $tool 'function_call'), (& $agent "done`nnow"), (& $done 'u1' 'done now'))) $null
    & $run 'taken and finished' @($whole) @($added)
    & $run 'taken, then its records one look at a time' @((& $tick $mine $null), (& $tick @((& $agent 'a')) $null), (& $tick @() $null), (& $tick @((& $tool 'custom_tool_call'), (& $tool 'local_shell_call'), (& $tool 'web_search_call'), (& $done 'u1' 'a')) $null)) @($added)
    & $run 'the earlier turn with the same words is history' @($whole) @($added) @{ rollout = @((& $start 'u0'), (& $user $prompt), (& $agent 'old'), (& $done 'u0' 'old')) }
    & $run 'another turn''s records are not ours' @((& $tick @((& $start 'u0'), (& $user 'something else'), (& $agent 'theirs'), (& $done 'u0' 'theirs')) $null), $whole) @($added)
    & $run 'the prompt inside other words and spread over lines' @((& $tick @((& $start 'u1'), (& $user "note: Fix   the`r`n build. thanks"), (& $done 'u1' 'k')) $null)) @($added) @{ prompt = "  Fix the`n`tbuild.  " }
    & $run 'a long prompt is known by its first sixty' @((& $tick @((& $start 'u1'), (& $user ('y' * 70)), (& $done 'u1' 'k')) $null)) @($added) @{ prompt = ('y' * 200) }
    & $run 'a done with no turn id closes ours' @((& $tick ($mine + @((& $done '' 'k'))) $null)) @($added)
    & $run 'a done of another turn does not end ours' @((& $tick ($mine + @((& $done 'u7' 'x'))) $null), (& $tick @((& $start 'u1'), (& $done 'u1' 'k')) $null)) @($added)
    & $run 'lines that are not records' @((& $tick @('{"type":"task_started" broken', '{"timestamp":"x","type":"event_msg","payload":{"type":"token_count"}}', (& $start 'u1'), (([string][char]0xFEFF) + (& $user $prompt)), (& $agent 'says "type":"turn_aborted" in words'), (& $done 'u1' 'k')) $null)) @($added)
    & $run 'an error with no reply fails' @((& $tick ($mine + @((& $err 'usage limit'), (& $done 'u1' ''))) $null)) @($added)
    & $run 'an error with a reply still completes' @((& $tick ($mine + @((& $err 'a warning'), (& $done 'u1' 'k'))) $null)) @($added)
    & $run 'stopped by the user' @((& $tick ($mine + @((& $abort 'u1'))) $null)) @($added)
    & $run 'closed mid-turn' @((& $tick $mine $null), (& $tick @() $false)) @($added)
    & $run 'let go for a moment only' @((& $tick $mine $null), (& $tick @() $false), (& $tick @() $true), (& $tick @() $false), (& $tick @() $null), (& $tick @((& $done 'u1' 'k')) $true)) @($added)
    & $run 'the add refused: headless' @() @($refused) @{ headless = 7 }
    & $run 'not taken, taken back: headless' @() @($added, $queued, $deleted) @{ headless = 3 }
    & $run 'the chat let go before the take: headless' @((& $tick @() $false)) @($added, $queued, $deleted)
    & $run 'unsure add, nothing queued, no turn: headless' @() @($silent, $empty)
    & $run 'unsure add, the item there and taken back: headless' @() @($silent, $queued, $deleted)
    & $run 'unsure add, the turn shows: not sent again' @($whole) @($silent)
    & $run 'gone from the queue, no turn: failed, never headless' @() @($added, $empty)
    & $run 'the delete says false, no turn: failed, never headless' @() @($added, $queued, $kept)
    & $run 'gone from the queue, the turn late' (@(1..25 | ForEach-Object { & $tick @() $null }) + @($whole)) @($added, $empty)
    & $run 'the queue answers at the second try' @() @($added, $silent, $queued, $deleted)
    & $run 'the queue never answers: in doubt' @() @($added, $silent, $silent)
    & $run 'the delete refused twice: in doubt' @() @($added, $queued, $refused, $queued, $refused)
    & $run 'the user''s own turn is waited out' @((& $tick @() $null), (& $tick @((& $done 'u0' 'theirs')) $null), $whole) @($added) @{ rollout = @((& $start 'u0'), (& $user 'mine own')) }
    & $run 'the busy chat let go: headless, nothing queued' @((& $tick @() $false)) @() @{ rollout = @((& $start 'u0')) }
    & $run 'an old open turn is a dead one' @($whole) @($added) @{ rollout = @((& $start 'u0')); stale = $true }
    & $run 'an old file with a fresh record is busy' @((& $tick @((& $done 'u0' 'x')) $null), $whole) @($added) @{ rollout = @((& $start 'u0' '2099-01-01T00:00:00.000Z')); stale = $true }
    & $run 'busy seconds are not counted toward the take' (@((& $tick @((& $start 'u0')) $null)) + @(1..30 | ForEach-Object { & $tick @() $null }) + @((& $tick @((& $done 'u0' 'x')) $null), $whole)) @($added)
    $cancel = { param($name, $rpc) [ordered]@{ name = "cancel: $name"; input = [ordered]@{ kind = 'cancel'; rpc = @($rpc) } } }
    & $cancel 'still queued: deleted' @($queued, $deleted)
    & $cancel 'taken already' @($empty)
    & $cancel 'another''s item alone' @([ordered]@{ result = [ordered]@{ data = @([ordered]@{ id = 'q1'; clientUserMessageId = 'chatq-j2-1' }) } })
    & $cancel 'the list unanswered' @($silent)
    & $cancel 'the delete unanswered' @($queued, $silent)
}

function Invoke-NvSidebarRun($In, [string]$Case) {
    $nvW = @{ Now = [datetime]'2026-01-01T00:00:00'; Slept = 0.0; Held = $true; Stale = $false; Sleeps = 0; Ticks = @(); Calls = [System.Collections.Generic.List[object]]::new(); Rpc = [System.Collections.Generic.Queue[object]]::new(); Path = '' }
    foreach ($a in @($In.rpc)) { if ($null -ne $a) { $nvW.Rpc.Enqueue($a) } }
    function Test-ChatCodexWriteHeld { param([string]$Path) $nvW.Held }
    function Invoke-ChatqCodexRpc {
        param([string]$Method, $Params, [object[]]$Calls, [string]$CodexHome, [switch]$Experimental, [int]$TimeoutSec = 15)
        $nvW.Calls.Add([ordered]@{ method = $Method; params = $Params })
        $a = if ($nvW.Rpc.Count) { $nvW.Rpc.Dequeue() } else { [pscustomobject]@{ ok = $false } }
        if ($a.PSObject.Properties['ok']) { return [pscustomobject]@{ Ok = $false; Errors = @($null); Results = @($null) } }
        if ($a.PSObject.Properties['error']) { return [pscustomobject]@{ Ok = $true; Errors = @([string]$a.error); Results = @($null) } }
        return [pscustomobject]@{ Ok = $true; Errors = @($null); Results = @($a.result) }
    }
    if ($In.kind -eq 'cancel') {
        $gone = Remove-ChatCodexQueued -Thread 't1' -MsgId 'chatq-j1-1' -CodexHome 'h'
        return [ordered]@{ removed = [string]$gone; rpc = @($nvW.Calls) }
    }
    $nvW.Held = [bool]$In.held; $nvW.Stale = [bool]$In.stale; $nvW.Ticks = @($In.ticks | Where-Object { $null -ne $_ })
    $nvW.Path = Join-Path (Enter-NvData $Case) 'rollout.jsonl'
    [IO.File]::WriteAllText($nvW.Path, (@($In.rollout | ForEach-Object { "$_`n" }) -join ''), $script:NvUtf8)
    function Get-Item { param([string]$LiteralPath) [pscustomobject]@{ LastWriteTimeUtc = $(if ($nvW.Stale) { [datetime]::UtcNow.AddHours(-1) } else { [datetime]::UtcNow }) } }
    function Get-Date { $nvW.Now }
    function Start-Sleep {
        param([int]$Milliseconds, [double]$Seconds)
        $s = $Seconds + $Milliseconds / 1000.0; $nvW.Now = $nvW.Now.AddSeconds($s); $nvW.Slept += $s
        if ($nvW.Sleeps -lt $nvW.Ticks.Count) {
            $t = $nvW.Ticks[$nvW.Sleeps]
            foreach ($l in @($t.append)) { if ($null -ne $l) { [IO.File]::AppendAllText($nvW.Path, "$l`n", $script:NvUtf8) } }
            if ($t.PSObject.Properties['held']) { $nvW.Held = [bool]$t.held }
        }
        $nvW.Sleeps++
        if ($nvW.Sleeps -gt 1000) { throw 'the case runs away' }
    }
    function Invoke-ChatCodexHeadless { param([string]$Exe, [string]$ArgLine, [string]$Prompt, [scriptblock]$Emit) return [int]$In.headless }
    $lines = [System.Collections.Generic.List[object]]::new()
    $code = Invoke-ChatCodexSidebarRun -Thread 't1' -Rollout $nvW.Path -MsgId 'chatq-j1-1' -Exe 'codex' -ArgLine 'exec' -Prompt $In.prompt -CodexHome 'h' -Emit { param($Line) $lines.Add((ConvertFrom-Json $Line)) }
    if ($nvW.Sleeps -gt 1000) { throw 'the case runs away' }
    return [ordered]@{ code = [int]$code; lines = @($lines); rpc = @($nvW.Calls); slept = [double]$nvW.Slept }
}

Register-NvVector -Name 'codex-sidebar' -About 'Test-ChatCodexSidebarProc (src/codex-appserver.ps1): whether an extension''s Codex app-server runs, from the process list: {processes: [{pid, parent, name}]} -> {sidebar}. kind run and cancel: Invoke-ChatCodexSidebarRun and Remove-ChatCodexQueued over a rollout file and a scripted clock, hold, app-server and headless codex: {prompt, rollout, held, stale, ticks [{append, held}], rpc [{ok} | {error} | {result}], headless} -> {code, lines, rpc [{method, params}], slept} or {removed, rpc}; thread t1, queue item chatq-j1-1' -Cases {
    $p = { param($Id, $Parent, $Name) [ordered]@{ pid = $Id; parent = $Parent; name = $Name } }
    foreach ($c in @(
            @('codex under Code', @((& $p 10 1 'Code.exe'), (& $p 11 10 'codex.exe'))),
            @('codex under Code - Insiders', @((& $p 10 1 'Code - Insiders.exe'), (& $p 11 10 'codex.exe'))),
            @('names in other case', @((& $p 10 1 'CODE.EXE'), (& $p 11 10 'Codex.Exe'))),
            @('names with no .exe', @((& $p 10 1 'Code'), (& $p 11 10 'codex'))),
            @('a terminal''s codex', @((& $p 10 1 'WindowsTerminal.exe'), (& $p 11 10 'pwsh.exe'), (& $p 12 11 'codex.exe'))),
            @('codex under a codex', @((& $p 10 1 'codex.exe'), (& $p 11 10 'codex.exe'))),
            @('a codex.cmd is no codex', @((& $p 10 1 'Code.exe'), (& $p 11 10 'codex.cmd'))),
            @('a longer name is no codex', @((& $p 10 1 'Code.exe'), (& $p 11 10 'codex-helper.exe'))),
            @('a longer name is no Code', @((& $p 10 1 'Code Helper.exe'), (& $p 11 10 'codex.exe'))),
            @('a grandchild of Code', @((& $p 10 1 'Code.exe'), (& $p 11 10 'node.exe'), (& $p 12 11 'codex.exe'))),
            @('a parent that is not listed', @((& $p 11 99 'codex.exe'))),
            @('one of several', @((& $p 10 1 'Code.exe'), (& $p 11 10 'node.exe'), (& $p 12 1 'pwsh.exe'), (& $p 13 12 'codex.exe'), (& $p 14 10 'codex.exe'))),
            @('a codex with no parent pid', @((& $p 11 0 'codex.exe'))),
            @('no processes', @())
        )) {
        [ordered]@{ name = $c[0]; input = [ordered]@{ processes = @($c[1]) } }
    }
    New-NvSidebarRunCases
} -Expect {
    param($In, $Name)
    if ($In.PSObject.Properties['kind']) { return (Invoke-NvSidebarRun $In $Name) }
    $t = @{}
    foreach ($q in @($In.processes)) { $t[[int]$q.pid] = @{ Pid = [int]$q.pid; Parent = [int]$q.parent; Name = [string]$q.name; Start = $null } }
    return [ordered]@{ sidebar = [bool](Test-ChatCodexSidebarProc $t) }
}
