# tests/sections/agy-hub.ps1: dot-sourced by tests/run-tests.ps1 in its turn,
# never on its own - it uses what the runner and the sections before it set.

Section 'antigravity: the sidebar store, and its hub'
# The sidebar's chats are antigravity\brain\<id> beside the CLI's (sandbox.ps1
# has the one chat of it that is listed, $agHub, and Start-FakeAgyHub, a hub of
# made-up token fake-csrf-0000 on a loopback port). Every chat used here is one of
# its own that is deleted at the end, so the sections after this one count the
# sandbox's Antigravity chats as they always did. The fake CLI records each run
# in a fresh FAKE_RECORD folder: no argv.txt there means agy was never run.
$hbRec = Join-Path $sb 'agy-hub-rec'
$hbMade = [System.Collections.Generic.List[object]]::new()
function New-HbChat([string]$Tag) {
    $id = [guid]::NewGuid().ToString()
    $path = New-FakeAgy $id @((Get-AgUser 0 "hub throwaway $Tag" 0)) 4 -Root $agSide
    $o = [pscustomobject]@{
        Id = $id; Path = $path; Brain = (Join-Path $agSide "brain\$id"); Db = (Join-Path $agSide "conversations\$id.db")
        Lock = (Join-Path $agSide "presence\$id.lock"); Title = "hub throwaway $Tag"
    }
    $null = New-Item -ItemType Directory -Path (Join-Path $agSide 'presence') -Force
    [System.IO.File]::WriteAllText($o.Db, 'the sidebar chat', $utf8)
    [System.IO.File]::WriteAllText($o.Lock, '', $utf8)
    # a job needs the folder it runs in: the sidebar's db names it
    $h = [ChatTestSqlite]::Open((Join-Path $agSide 'conversation_summaries.db'))
    try { [ChatTestSqlite]::Exec($h, (Get-AgRowSql $id $o.Title "hub throwaway $Tag" 4 @($projA) -AppDir 'antigravity')) } finally { [ChatTestSqlite]::Close($h) }
    $hbMade.Add($o)
    return $o
}
function Set-HbRec([string]$Name) { $env:FAKE_RECORD = Join-Path $hbRec $Name; return $env:FAKE_RECORD }
function Get-HbRow($Chat) { $null = Sync-ChatIndex -Provider antigravity; @(Get-ChatIndex | Where-Object { $_.Id -eq $Chat.Id })[0] }
function Get-HbSeen($Hub, $Chat) { @($Hub.Seen.ToArray() | Where-Object { $_.body -like "*$($Chat.Id)*" }) }
$hbA = New-HbChat 'A'
$hbDel = New-HbChat 'Del'
$hbKeep = New-HbChat 'Keep'
$hbNat = New-HbChat 'Native'
$hbNoStart = New-HbChat 'NoStart'
$hbDead = New-HbChat 'Dead'
$hbCliDel = New-HbChat 'CliDel'
$hbWatch = New-HbChat 'Watched'
$hub = Start-FakeAgyHub -AgyHome $agSide -Chats @{
    $hbA.Id = @{}; $hbDel.Id = @{}; $hbKeep.Id = @{ FailDelete = $true }
    $hbNat.Id = @{ BusyFirst = 1 }; $hbNoStart.Id = @{ NoStart = $true }; $hbWatch.Id = @{ RunPolls = 100000 }
}
# the note chatqd leaves of a prompt it sent: data\agy-hub-sent\<id>
$hbSentDir = Join-Path $script:ChatRoot 'data\agy-hub-sent'
$hbOut1 = ''
$hbOut2 = ''
try {
    Check 'the CLI''s own store is never a hub''s: no hub for the antigravity-cli home, and the sandbox''s sidebar chats have the store {Home, Id, AppDataDir antigravity}' (
        (Get-ChatAgyStore $hbA.Path).AppDataDir -eq 'antigravity' -and (Get-ChatAgyStore $hbA.Path).Home -eq $agSide -and -not (Get-ChatAgyStore $agPathB).AppDataDir) ''

    # --- chatrm: the hub deletes its chat -------------------------------------------
    if (-not $suiteCli) { Write-Host '  skip  agy-hub: chatrm runs in chatq-cli - no -Cli <exe> given' -ForegroundColor Yellow }
    else {
        $r = Set-HbRec 'rm-hub'
        $null = Get-HbRow $hbDel
        $hbOut1 = ((chatrm $hbDel.Id -NoWait *>&1 | Out-String) -replace '\r?\n', '')
        $hbDelSeen = @($hub.Seen.ToArray() | Where-Object { $_.method -eq 'DeleteCascadeTrajectory' -and $_.body -like "*$($hbDel.Id)*" })
        $hbTomb = if (Test-Path -LiteralPath $script:ChatTombPath) { [System.IO.File]::ReadAllText($script:ChatTombPath, $utf8) } else { '' }
        Check 'chatrm of a sidebar chat while its hub runs: the hub is asked DeleteCascadeTrajectory with the id, agy is not run, the files are gone, the row dropped, a tombstone kept' (
            $hbDelSeen.Count -eq 1 -and $hbDelSeen[0].tokenOk -and $hbOut1 -like "*deleted*$($hbDel.Title)*" -and -not (Test-Path -LiteralPath (Join-Path $r 'argv.txt')) -and
            -not (Test-Path -LiteralPath $hbDel.Brain) -and -not (Test-Path -LiteralPath $hbDel.Db) -and -not (Test-Path -LiteralPath $hbDel.Lock) -and
            -not @(Get-ChatIndex | Where-Object { $_.Id -eq $hbDel.Id }).Count -and $hbTomb.Contains($hbDel.Path)) $hbOut1
        $r = Set-HbRec 'rm-keep'
        $null = Get-HbRow $hbKeep
        $hbOut2 = ((chatrm $hbKeep.Id -NoWait *>&1 | Out-String) -replace '\r?\n', '')
        # the files are in the bin before the hub is asked, so its failure is only said
        Check 'and a hub that answers 500: the chat is deleted, the sidebar''s entry said to be left, agy not run' (
            $hbOut2 -like "*deleted*$($hbKeep.Title)*" -and $hbOut2 -like '*the Antigravity sidebar may still list it*' -and -not (Test-Path -LiteralPath $hbKeep.Path) -and -not (Test-Path -LiteralPath $hbKeep.Db) -and
            -not @(Get-ChatIndex | Where-Object { $_.Id -eq $hbKeep.Id }).Count -and -not (Test-Path -LiteralPath (Join-Path $r 'argv.txt'))) $hbOut2
    }

    # --- chatqd's own words for the same run (run-tests.ps1 -Chatqd) ----------------
    # what the native watcher starts for a sidebar chat, against the same hub
    $hbNatOut = ''
    if ($suiteChatqd) {
        $hbWasSeams = $env:CHATQ_NATIVE_SEAMS
        $hbSeams = Join-Path $sb 'agy-hub-seams.json'
        [IO.File]::WriteAllText($hbSeams, (@{ agyHubPollSec = 0.2; agyHubStartSec = 1 } | ConvertTo-Json), $utf8)
        $env:CHATQ_NATIVE_SEAMS = $hbSeams
        function Invoke-HbNative([string]$Id, [int]$Port, [string]$Prompt, [switch]$Cancel) {
            $a = @('hub-run', '--root', [string]$script:ChatRoot, '--home', $agSide, '--port', [string]$Port, '--id', $Id)
            if ($Cancel) { $a += '--cancel' }
            $got = [System.Collections.Generic.List[string]]::new()
            $p = Invoke-ChatqProcess -Exe (Join-Path $suiteBin 'chatqd.exe') -ArgList $a -WorkDir $sb -StdIn $Prompt -OnLine { param($x) $got.Add($x) } -TimeoutSec 60
            [pscustomobject]@{ Code = $p.ExitCode; Lines = @($got); Objs = @($got | ForEach-Object { $_ | ConvertFrom-Json }); Text = "exit $($p.ExitCode): $($got -join ' | ') $($p.StdErr)" }
        }
        try {
            $hbPrompt = "native prompt $([char]0xD55C) `"q`""
            $hbSeenAt = $hub.Seen.Count
            $hbN = Invoke-HbNative $hbNat.Id $hub.Port $hbPrompt
            $hbNatOut += $hbN.Text
            $hbNs = @($hub.Seen.ToArray() | Select-Object -Skip $hbSeenAt)
            $hbNsend = @($hbNs | Where-Object { $_.method -eq 'SendUserCascadeMessage' })
            Check 'chatqd hub-run: init, a step_update with the reply, a SUCCESS result, exit 0 - the prompt sent once, whole, each call with the token' (
                $hbN.Code -eq 0 -and $hbN.Objs.Count -eq 3 -and $hbN.Objs[0].event -eq 'init' -and $hbN.Objs[0].conversation_id -eq $hbNat.Id -and
                $hbN.Objs[1].step_update.text_delta -eq "fake reply: $hbPrompt" -and $hbN.Objs[2].result.status -eq 'SUCCESS' -and $hbN.Objs[2].result.response -eq "fake reply: $hbPrompt" -and
                $hbNsend.Count -eq 1 -and ($hbNsend[0].body | ConvertFrom-Json).items[0].text -eq $hbPrompt -and @($hbNs | Where-Object { -not $_.tokenOk }).Count -eq 0) $hbN.Text
            $hbN = Invoke-HbNative $hbNoStart.Id $hub.Port 'never started'
            $hbNatOut += $hbN.Text
            Check 'chatqd hub-run on a hub that never starts the turn: "did not start the turn", exit 1' (
                $hbN.Code -eq 1 -and $hbN.Objs[-1].result.error -eq 'the Antigravity sidebar did not start the turn') $hbN.Text
            $hbSeenAt = $hub.Seen.Count
            $hbN = Invoke-HbNative $hbNat.Id ($hub.Port + 1) 'wrong port'
            Check 'chatqd hub-run with a port that is not the live hub''s: one ERROR line, nothing sent' (
                $hbN.Code -eq 1 -and $hbN.Lines.Count -eq 1 -and $hbN.Objs[0].result.error -eq 'the Antigravity sidebar closed before the prompt was sent' -and $hub.Seen.Count -eq $hbSeenAt) $hbN.Text
            # the first run's note stays
            $hbNote = Join-Path $hbSentDir $hbNat.Id
            Remove-Item -LiteralPath $hbNote -Force -EA SilentlyContinue
            $hbSeenAt = $hub.Seen.Count
            $hbN = Invoke-HbNative $hbNat.Id $hub.Port '' -Cancel
            Check 'chatqd hub-run --cancel with no note of a send: the hub is asked nothing' ($hbN.Code -eq 0 -and $hbN.Lines.Count -eq 0 -and $hub.Seen.Count -eq $hbSeenAt) $hbN.Text
            $null = New-Item -ItemType Directory -Path $hbSentDir -Force
            [IO.File]::WriteAllText($hbNote, '')
            $hbSeenAt = $hub.Seen.Count
            $hbN = Invoke-HbNative $hbNat.Id $hub.Port '' -Cancel
            $hbNc = @($hub.Seen.ToArray() | Select-Object -Skip $hbSeenAt)
            Check 'chatqd hub-run --cancel where PowerShell''s note says a prompt was sent: one CancelCascadeInvocation with the token, the note gone' (
                $hbN.Code -eq 0 -and $hbNc.Count -eq 1 -and $hbNc[0].method -eq 'CancelCascadeInvocation' -and $hbNc[0].tokenOk -and ($hbNc[0].body | ConvertFrom-Json).cascadeId -eq $hbNat.Id -and
                -not (Test-Path -LiteralPath $hbNote)) (($hbNc | ForEach-Object method) -join ',')
            # the whole way: the native watcher runs the job through its own
            # words, and a cancel reaches the hub
            $hbQ = New-ChatqJob -Row (Get-HbRow $hbWatch) -Prompt 'watched, then cancelled'
            $hbSeenAt = $hub.Seen.Count
            $hbW = Invoke-NativeWatcherCancel 'agy' $hbQ.Job.id @{ agyHubPollSec = 0.2; agyHubStartSec = 5 } {
                @($hub.Seen.ToArray() | Select-Object -Skip $hbSeenAt | Where-Object { $_.method -eq 'SendUserCascadeMessage' }).Count -gt 0
            }
            $hbNatOut += $hbW.Text
            $hbWs = @(Get-HbSeen $hub $hbWatch)
            Check 'a native watcher''s hub job, cancelled: the prompt sent once, then CancelCascadeInvocation; the job failed as cancelled, no PowerShell started' (
                $hbW.Asked -and $hbW.Exited -and $hbW.Job.state -eq 'failed' -and $hbW.Job.result.reason -eq 'cancelled' -and -not $hbW.ScriptRan -and
                @($hbWs | Where-Object { $_.method -eq 'SendUserCascadeMessage' }).Count -eq 1 -and
                @($hbWs | Where-Object { $_.method -eq 'CancelCascadeInvocation' -and $_.tokenOk }).Count -eq 1) "$(($hbWs | ForEach-Object method | Group-Object | ForEach-Object { "$($_.Name) $($_.Count)" }) -join ', '); $($hbW.Text)"
        }
        finally { if ($null -eq $hbWasSeams) { Remove-Item env:CHATQ_NATIVE_SEAMS -EA SilentlyContinue } else { $env:CHATQ_NATIVE_SEAMS = $hbWasSeams } }
    }

    # --- the token is a secret: in no file chatq wrote and in no output ---------------
    $hbTok = $script:FakeHubToken
    $hbLeaks = @(Get-ChildItem -LiteralPath $script:ChatqData -Recurse -File -EA SilentlyContinue | Where-Object {
            try { [System.IO.File]::ReadAllText($_.FullName, $utf8).Contains($hbTok) } catch { $false }
        })
    Check 'the hub''s token is in no file under data\ - no log, job, alert or history - and in no command output above' (
        $hbLeaks.Count -eq 0 -and -not $hbOut1.Contains($hbTok) -and -not $hbOut2.Contains($hbTok) -and -not $hbNatOut.Contains($hbTok)) (($hbLeaks | ForEach-Object FullName) -join ', ')
}
finally { Stop-FakeAgyHub $hub }

# --- the hub is gone: chatrm alone --------------------------------------------
if ($suiteCli) {
    $null = Get-HbRow $hbDead
    # a hub file whose port nobody listens on: the sidebar is not answering
    $hbProbe = [System.Net.Sockets.TcpListener]::new([System.Net.IPAddress]::Loopback, 0)
    $hbProbe.Start()
    $hbDeadPort = $hbProbe.LocalEndpoint.Port
    $hbProbe.Stop()
    $null = New-Item -ItemType Directory -Path (Join-Path $agSide 'daemon') -Force
    [System.IO.File]::WriteAllText((Join-Path $agSide "daemon\hub_$hbDeadPort.json"), (([ordered]@{ pid = $PID; httpPort = $hbDeadPort; csrfToken = 'fake-csrf-0000'; subclientType = 'hub' }) | ConvertTo-Json -Compress), $utf8)
    try {
        $r = Set-HbRec 'dead'
        # chatrm with that dead hub: deleted, and the words say what is left
        $hbDeadOut = ((chatrm $hbDead.Id -NoWait *>&1 | Out-String) -replace '\r?\n', '')
        Check 'and chatrm of a chat then deletes it, saying the sidebar may still list it' (
            $hbDeadOut -like '*deleted*' -and $hbDeadOut -like '*the Antigravity sidebar may still list it*' -and -not (Test-Path -LiteralPath $hbDead.Path)) $hbDeadOut
    }
    finally { Remove-Item -LiteralPath (Join-Path $agSide 'daemon') -Recurse -Force -EA SilentlyContinue }

    # no hub: agy cleans the sidebar's chat itself, told its folder first
    $r = Set-HbRec 'rm-cli'
    $null = Get-HbRow $hbCliDel
    $hbOut3 = ((chatrm $hbCliDel.Id -NoWait *>&1 | Out-String) -replace '\r?\n', '')
    Check 'chatrm of a sidebar chat with no hub: agy --app_data_dir=antigravity conversations clean --yes <id>, and the chat is deleted' (
        (Read-TestFile (Join-Path $r 'argv.txt')) -eq "--app_data_dir=antigravity`nconversations`nclean`n--yes`n$($hbCliDel.Id)" -and
        $hbOut3 -like "*deleted*$($hbCliDel.Title)*" -and -not (Test-Path -LiteralPath $hbCliDel.Brain) -and -not (Test-Path -LiteralPath $hbCliDel.Db) -and
        -not @(Get-ChatIndex | Where-Object { $_.Id -eq $hbCliDel.Id }).Count) $hbOut3
}

# --- what the sections after this one count ---------------------------------------------
Remove-Item env:FAKE_RECORD -EA SilentlyContinue
foreach ($c in $hbMade) {
    Remove-Item -LiteralPath $c.Brain -Recurse -Force -EA SilentlyContinue
    Remove-Item -LiteralPath $c.Db, $c.Lock -Force -EA SilentlyContinue
}
foreach ($j in @(Get-ChatqJobs | Where-Object { $_.provider -eq 'antigravity' -and $_.sessionId -in @($hbMade | ForEach-Object Id) })) { Remove-ChatqJob $j | Out-Null }
$h = [ChatTestSqlite]::Open((Join-Path $agSide 'conversation_summaries.db'))
try { foreach ($c in $hbMade) { [ChatTestSqlite]::Exec($h, "DELETE FROM conversation_summaries WHERE conversation_id = '$($c.Id)';") } } finally { [ChatTestSqlite]::Close($h) }
$null = Sync-ChatIndex -Provider antigravity
Check 'the sandbox''s Antigravity chats are as they were: the CLI''s three and the sidebar''s one' (
    @(Get-ChatIndex | Where-Object { $_.Provider -eq 'antigravity' }).Count -eq 4) "$(@(Get-ChatIndex | Where-Object { $_.Provider -eq 'antigravity' }).Count)"
