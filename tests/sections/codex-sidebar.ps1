# tests/sections/codex-sidebar.ps1: dot-sourced by tests/run-tests.ps1 in its turn,
# never on its own - it uses what the runner and the sections before it set.

Section 'codex: the sidebar as a delivery target (chatqd sidebar-run)'
# chatqd's own words for a run into a thread the Codex sidebar holds, against
# Start-FakeCodexSidebar (sandbox.ps1), which holds the rollout as the sidebar
# does and works a fake queue (FAKE_CODEX_QUEUE, which the fake app-server of
# fake-agent.ps1 also reads and writes). chatqd reads its waits from the
# CHATQ_NATIVE_SEAMS file (codexTakeSec and the like). Every case has a fresh
# FAKE_RECORD folder: no prompt in its stdin.bin means codex exec was never
# run (Test-CsExecRan). All of it needs -Chatqd.
if ($suiteChatqd) {
    $csRec = Join-Path $sb 'codex-sidebar-rec'
    $csQueue = Join-Path $sb 'codex-queue.json'
    $csSeams = Join-Path $sb 'codex-seams.json'
    $csMade = [System.Collections.Generic.List[object]]::new()
    function New-CsThread([string]$Tag) {
        $id = [guid]::NewGuid().ToString()
        $o = [pscustomobject]@{ Id = $id; Title = "sidebar throwaway $Tag"; Path = (Join-Path $cxDir "rollout-2026-09-20T11-00-00-$id.jsonl") }
        $ts = $now.AddHours(-1).ToString('o')
        $lines = @(
            ([ordered]@{ timestamp = $ts; type = 'session_meta'; payload = [ordered]@{ session_id = $id; id = $id; cwd = $projA; originator = 'codex_vscode' } } | ConvertTo-Json -Compress -Depth 6)
            ([ordered]@{ timestamp = $ts; type = 'response_item'; payload = [ordered]@{ type = 'message'; role = 'user'; content = @([ordered]@{ type = 'input_text'; text = "first prompt of $Tag" }) } } | ConvertTo-Json -Compress -Depth 6)
        )
        [System.IO.File]::WriteAllText($o.Path, ($lines -join "`n") + "`n", $utf8)
        [System.IO.File]::AppendAllText((Join-Path $codexHome 'session_index.jsonl'), ([ordered]@{ id = $id; thread_name = $o.Title; updated_at = $now.ToString('o') } | ConvertTo-Json -Compress) + "`n", $utf8)
        $csMade.Add($o)
        return $o
    }
    function Use-CsQueue([scriptblock]$Do) {
        # the queue file under its lock, as the fake sidebar and the fake
        # app-server take it: touched past it, a sharing violation can end the
        # sidebar, and every case after that finds no thread held
        $l = $null
        for ($i = 0; $i -lt 400 -and -not $l; $i++) {
            try { $l = [System.IO.File]::Open("$csQueue.lock", 'OpenOrCreate', 'ReadWrite', 'None') } catch { Start-Sleep -Milliseconds 25 }
        }
        if (-not $l) { throw "the fake queue's lock was never free" }
        try { & $Do } finally { $l.Dispose() }
    }
    function Set-CsCase([string]$Name, [hashtable]$Seams = @{}) {
        # a fresh record folder and an empty queue; the bridge's waits down to seconds
        $env:FAKE_RECORD = Join-Path $csRec $Name
        Remove-Item -LiteralPath $env:FAKE_RECORD -Recurse -Force -EA SilentlyContinue
        $null = New-Item -ItemType Directory -Path $env:FAKE_RECORD -Force
        Remove-Item -LiteralPath "$csQueue.race" -Force -EA SilentlyContinue
        Use-CsQueue { [System.IO.File]::WriteAllText($csQueue, '[]', $utf8) }
        $s = [ordered]@{ codexTakeSec = 3; codexPollSec = 0.5; codexGoneSec = 2; codexRpcSec = 4 }
        foreach ($k in $Seams.Keys) { $s[$k] = $Seams[$k] }
        [System.IO.File]::WriteAllText($csSeams, ($s | ConvertTo-Json), $utf8)
        return $env:FAKE_RECORD
    }
    function Get-CsRpc([string]$Rec) {
        $p = Join-Path $Rec 'appserver.jsonl'
        if (-not (Test-Path -LiteralPath $p)) { return @() }
        return @([System.IO.File]::ReadAllLines($p, $utf8) | Where-Object { $_.Trim() } | ForEach-Object { $_ | ConvertFrom-Json })
    }
    function Test-CsExecRan([string]$Rec) {
        # codex exec ran: it was given a prompt on stdin (a --version run leaves an empty stdin.bin)
        $p = Join-Path $Rec 'stdin.bin'
        return ((Test-Path -LiteralPath $p) -and (Get-Item -LiteralPath $p).Length -gt 0)
    }
    function Get-CsQueue { $t = ([string](Use-CsQueue { [System.IO.File]::ReadAllText($csQueue, $utf8) })).Trim(); $r = if ($t) { ConvertFrom-Json $t }; if ($null -ne $r) { $r } }

    $csA = New-CsThread 'A'; $csB = New-CsThread 'B'; $csJ = New-CsThread 'J'
    $null = Sync-ChatIndex -Provider codex
    $csWas = @{}
    foreach ($n in 'FAKE_RECORD', 'FAKE_SCENARIO', 'FAKE_VERSION', 'FAKE_CODEX_QUEUE', 'CHATQ_NATIVE_SEAMS') { $csWas[$n] = [Environment]::GetEnvironmentVariable($n) }
    $env:FAKE_CODEX_QUEUE = $csQueue
    $env:FAKE_VERSION = 'codex-cli 0.159.2'
    $env:FAKE_SCENARIO = Join-Path $here 'fixtures\stream\codex-done.jsonl'
    $csSide = Start-FakeCodexSidebar -Queue $csQueue -Threads @{
        $csA.Id = @{ Rollout = $csA.Path; Take = $true }
        $csB.Id = @{ Rollout = $csB.Path }
        $csJ.Id = @{ Rollout = $csJ.Path }
    }
    Start-Sleep -Milliseconds 600
    try {
        $env:CHATQ_NATIVE_SEAMS = $csSeams
        function Invoke-CsNative($Thread, [string]$MsgId, [string]$Prompt, [switch]$Cancel) {
            $line = ConvertTo-ChatqArgLine @('exec', 'resume', '--json', '--skip-git-repo-check', '-c', 'sandbox_mode=workspace-write', $Thread.Id, '-') -Exe (Find-ChatqExe codex)
            $a = @('sidebar-run', '--root', [string]$script:ChatRoot, '--thread', $Thread.Id, '--rollout', $Thread.Path, '--msg-id', $MsgId,
                '--exe', (Find-ChatqExe codex), '--arg-line', [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes($line)))
            if ($Cancel) { $a += '--cancel' }
            $got = [System.Collections.Generic.List[string]]::new()
            $p = Invoke-ChatqProcess -Exe (Join-Path $suiteBin 'chatqd.exe') -ArgList $a -WorkDir $projA -StdIn $Prompt -OnLine { param($x) $got.Add($x) } -TimeoutSec 90
            [pscustomobject]@{ Code = $p.ExitCode; Lines = @($got); Text = "exit $($p.ExitCode): $($got -join ' | ') $($p.StdErr)" }
        }
        $r = Set-CsCase 'native-taken'
        $csN = Invoke-CsNative $csA 'chatq-native-1' 'native prompt'
        $csNo = @($csN.Lines | ForEach-Object { $_ | ConvertFrom-Json })
        Check 'chatqd sidebar-run, taken: the lines codex exec --json would write, led by the route, exit 0 - one add, codex exec never ran' (
            $csN.Code -eq 0 -and ($csNo.type -join ',') -eq 'chatq.sidebar,thread.started,turn.started,item.completed,turn.completed' -and $csNo[0].route -eq 'sidebar' -and
            $csNo[1].thread_id -eq $csA.Id -and $csNo[3].item.text -eq 'fake sidebar reply: native prompt' -and
            @(Get-CsRpc $r | Where-Object { $_.method -eq 'thread/queue/add' }).Count -eq 1 -and -not (Test-CsExecRan $r)) $csN.Text
        $r = Set-CsCase 'native-headless' @{ codexTakeSec = 1 }
        $csN = Invoke-CsNative $csB 'chatq-native-2' 'native nobody takes'
        $csStdin = if (Test-CsExecRan $r) { [System.IO.File]::ReadAllText((Join-Path $r 'stdin.bin'), $utf8) } else { '' }
        $csFixture = @([System.IO.File]::ReadAllLines((Join-Path $here 'fixtures\stream\codex-done.jsonl'), $utf8) | Where-Object { $_.Trim() } | ForEach-Object { $_.Replace('{{SESSION}}', '00000000-0000-4000-8000-000000000000') })
        Check 'chatqd sidebar-run, not taken: taken back, then the headless codex with the prompt on stdin, its lines through whole, its exit code' (
            $csN.Code -eq 0 -and $csN.Lines[0] -eq '{"type":"chatq.sidebar","route":"headless","why":"not taken"}' -and
            (($csN.Lines | Select-Object -Skip 1) -join "`n") -eq ($csFixture -join "`n") -and @(Get-CsQueue).Count -eq 0 -and $csStdin -eq 'native nobody takes') "$($csN.Text) [$csStdin]"
        $r = Set-CsCase 'native-cancel'
        # the item as the app-server's thread/queue/add leaves it
        Use-CsQueue { [System.IO.File]::WriteAllText($csQueue, ('[' + (([ordered]@{ id = 'q-1'; threadId = $csJ.Id; clientUserMessageId = 'chatq-native-3'; input = @([ordered]@{ type = 'text'; text = 'queued'; text_elements = @() }) }) | ConvertTo-Json -Compress -Depth 6) + ']'), $utf8) }
        $csHadItem = @(Get-CsQueue).Count
        $csN = Invoke-CsNative $csJ 'chatq-native-3' '' -Cancel
        Check 'chatqd sidebar-run --cancel takes the queued item back, runs no turn, writes nothing, exits 0' (
            $csHadItem -eq 1 -and @(Get-CsQueue).Count -eq 0 -and $csN.Code -eq 0 -and $csN.Lines.Count -eq 0 -and -not (Test-CsExecRan $r)) "had $csHadItem now $(@(Get-CsQueue).Count) $($csN.Text)"
        # the whole way: the native watcher queues the job through its own
        # words, and a cancel takes the item back
        $r = Set-CsCase 'native-watch' @{ codexTakeSec = 120 }
        # the sandbox's own Codex rollout is at 100% of its 5h window, which the
        # watcher waits out: this chat's newer figures lift it
        $csFig = $utf8.GetBytes([string](([ordered]@{ timestamp = (Get-Date).ToUniversalTime().ToString('o'); type = 'event_msg'; payload = [ordered]@{ type = 'token_count'; rate_limits = [ordered]@{ limit_id = 'codex'; primary = [ordered]@{ used_percent = 1.0; window_minutes = 300; resets_at = $now.AddHours(2).ToUnixTimeSeconds() }; secondary = [ordered]@{ used_percent = 12.0; window_minutes = 10080; resets_at = $now.AddDays(3).ToUnixTimeSeconds() } } } } | ConvertTo-Json -Compress -Depth 6) + "`n"))
        # the fake sidebar still has the rollout open: shared for writing
        $csFs = [System.IO.FileStream]::new($csJ.Path, 'Append', 'Write', 'ReadWrite')
        try { $csFs.Write($csFig, 0, $csFig.Length) } finally { $csFs.Dispose() }
        $csQ = New-TestJob $csJ.Title 'watched, then cancelled'
        $csW = Invoke-NativeWatcherCancel 'codex' $csQ.id @{ codexTakeSec = 120; codexPollSec = 0.5; codexGoneSec = 2; codexRpcSec = 4; codexSidebarProcs = $true } {
            @(Get-CsQueue).Count -eq 1
        }
        Check 'a native watcher''s sidebar job, cancelled: queued once, then deleted; the job failed as cancelled, codex exec never ran, no PowerShell started' (
            $csW.Asked -and $csW.Exited -and $csW.Job.state -eq 'failed' -and $csW.Job.result.reason -eq 'cancelled' -and -not $csW.ScriptRan -and @(Get-CsQueue).Count -eq 0 -and
            @(Get-CsRpc $r | Where-Object { $_.method -eq 'thread/queue/add' }).Count -eq 1 -and
            @(Get-CsRpc $r | Where-Object { $_.method -eq 'thread/queue/delete' }).Count -ge 1 -and -not (Test-CsExecRan $r)) "queue $(@(Get-CsQueue).Count); $((Get-CsRpc $r | ForEach-Object method) -join ','); $($csW.Text)"
    }
    finally {
        Stop-FakeCodexSidebar $csSide
        foreach ($n in $csWas.Keys) { if ($null -eq $csWas[$n]) { Remove-Item "env:$n" -EA SilentlyContinue } else { Set-Item "env:$n" $csWas[$n] } }
        # the throwaway threads leave the sandbox as they came
        foreach ($o in $csMade) { Remove-Item -LiteralPath $o.Path -Force -EA SilentlyContinue }
        $csIdx = Join-Path $codexHome 'session_index.jsonl'
        [System.IO.File]::WriteAllText($csIdx, ((@([System.IO.File]::ReadAllLines($csIdx, $utf8)) | Where-Object { $_ -and $_ -notlike '*sidebar throwaway*' }) -join "`n") + "`n", $utf8)
        foreach ($j in @(Get-ChatqJobs | Where-Object { $_.title -like 'sidebar throwaway*' -or "$($_.path)" -like '*rollout-2026-09-20T11-00-00-*' })) { $null = Remove-ChatqJob $j 'test' }
        $null = Sync-ChatIndex -Provider codex
    }
}
