# tests/sections/copilot-cli.ps1: dot-sourced by tests/run-tests.ps1 in its turn,
# never on its own - it uses what the runner and the sections before it set.

# --- Copilot CLI: a chat in a sandbox home, run, held, limited, refused --------
# The fake CLI takes copilot's own arguments (tests/fake-agent.ps1) and prints
# lines recorded from copilot 1.0.129. COPILOT_HOME is the sandbox's
# (sandbox.ps1): no case here reads the real ~/.copilot.
Section 'Copilot CLI'

$cpHome = Join-Path $sb 'copilot-cli'
$cpId = '7a819203-7777-4a77-8a77-abababababab'
$cpDir = Join-Path (Join-Path $cpHome 'session-state') $cpId
$null = New-Item -ItemType Directory -Path $cpDir -Force
$cpPath = Join-Path $cpDir 'events.jsonl'
$cpAt = (Get-Date).ToUniversalTime().AddHours(-1).ToString("yyyy-MM-dd'T'HH:mm:ss.fff'Z'")
[System.IO.File]::WriteAllText($cpPath, (([ordered]@{ type = 'user.message'; data = [ordered]@{ content = 'PLAIN hello'; transformedContent = "<current_datetime>x</current_datetime>`n`nPLAIN hello" }; timestamp = $cpAt } | ConvertTo-Json -Compress -Depth 4) + "`n"), $utf8)
[System.IO.File]::WriteAllText((Join-Path $cpDir 'workspace.yaml'), "id: $cpId`ncwd: $projA`nclient_name: github/cli`nname: Copilot gamma title`nuser_named: false`ncreated_at: $cpAt`n", $utf8)
# the CLI's own bookkeeping and a folder with no events.jsonl are no chats
$null = New-Item -ItemType Directory -Path (Join-Path $cpHome 'session-state\.session-operation-locks'), (Join-Path $cpHome 'session-state\empty-one') -Force

$cpRows = @(Sync-ChatIndex -Provider copilotcli)
Check 'a Copilot CLI chat is listed from session-state: its id the folder, its title and folder from workspace.yaml' (
    $cpRows.Count -eq 1 -and $cpRows[0].Id -eq $cpId -and $cpRows[0].Title -eq 'Copilot gamma title' -and $cpRows[0].Cwd -eq $projA) "$($cpRows.Count) $($cpRows | ConvertTo-Json -Compress -Depth 4)"

$cpJ = New-TestJob 'Copilot gamma title' 'copilot plain prompt' -Cwd $projA
Check 'chatq queues it with its folder and the COPILOT_HOME it was queued under' (
    $cpJ.provider -eq 'copilotcli' -and $cpJ.sessionId -eq $cpId -and $cpJ.cwd -eq $projA -and $cpJ.home -eq $cpHome) "$($cpJ.provider) $($cpJ.sessionId) $($cpJ.cwd) $($cpJ.home)"
# the log of a run, as the watcher leaves it: lines copilot 1.0.129 prints
$null = New-Item -ItemType Directory -Path $script:ChatqLogDir -Force
[System.IO.File]::WriteAllText((Join-Path $script:ChatqLogDir "$($cpJ.id).jsonl"), ((@(
                ('{"type":"session.start","data":{"sessionId":"' + $cpId + '","version":1,"producer":"copilot-agent","copilotVersion":"1.0.129","selectedModel":"gpt-4.1"}}')
                '{"type":"assistant.message","data":{"model":"gpt-4.1","content":"ok"}}'
                ('{"type":"result","sessionId":"' + $cpId + '","exitCode":0,"usage":{"premiumRequests":0,"sessionDurationMs":1630}}')) -join "`n") + "`n"), $utf8)
$cpEnts = @(Get-ChatqLogEntries $cpJ)
Check 'its log reads as init, the reply and the result' (
    @($cpEnts | Where-Object { $_.Type -eq 'init' }).Count -eq 1 -and @($cpEnts | Where-Object { $_.Type -eq 'text' -and $_.Text -eq 'ok' }).Count -eq 1 -and
    @($cpEnts | Where-Object { $_.Type -eq 'result' -and $_.Text -like 'exit 0*' }).Count -eq 1) (($cpEnts | ForEach-Object { "$($_.Type): $($_.Text)" }) -join ' | ')
$null = Complete-ChatqJob $cpJ 'skipped' ([pscustomobject]@{ kind = 'skipped'; reason = 'test over' }) 'test over'

# a new chat: the id chosen at queue time, made by its first run
$cpNew = (New-ChatqJob -Kind new -Provider copilotcli -Cwd $projA -Prompt 'copilot a new chat').Job
Check 'a new Copilot CLI chat queues with an id and its events.jsonl path, not there yet' (
    $cpNew.provider -eq 'copilotcli' -and $cpNew.sessionId -match '^[0-9a-f-]{36}$' -and $cpNew.path -eq (Join-Path $cpHome "session-state\$($cpNew.sessionId)\events.jsonl") -and
    -not (Test-Path -LiteralPath $cpNew.path)) ($cpNew | ConvertTo-Json -Compress)
$null = Complete-ChatqJob $cpNew 'skipped' ([pscustomobject]@{ kind = 'skipped'; reason = 'test over' }) 'test over'

# refusals
Check 'a mode Copilot CLI has no flag for, and a Codex sandbox, are refused' (
    (Get-ChatqModeRefusal 'copilotcli' 'acceptEdits') -like '*default, plan or bypassPermissions*' -and (Get-ChatqModeRefusal 'copilotcli' 'read-only') -like '*Codex sandbox*' -and
    -not (Get-ChatqModeRefusal 'copilotcli' 'plan') -and -not (Get-ChatqModeRefusal 'copilotcli' 'bypassPermissions')) ''
$cpSaid = (& { chatrm $cpId -Force -NoWait; chatarchive $cpId -Force -NoWait } *>&1 | Out-String -Width 400)
Check 'chatrm and archive keep a Copilot CLI chat and say where it is deleted' (
    (Test-Path -LiteralPath $cpPath) -and ([regex]::Matches($cpSaid, '/session delete')).Count -eq 2) $cpSaid

# the phone's view of the chat
$cpTalk = Join-Path $sb 'copilot-talk.jsonl'
[System.IO.File]::WriteAllText($cpTalk, ((@(
                '{"type":"user.message","data":{"content":"PLAIN hello"},"timestamp":"2026-12-24T15:31:48.208Z"}'
                '{"type":"tool.execution_start","data":{"toolName":"powershell","arguments":{"command":"dir\nmore"}},"timestamp":"2026-12-24T15:31:49.000Z"}'
                '{"type":"assistant.message","data":{"content":" stub says PLAIN "},"timestamp":"2026-12-24T15:31:50.000Z"}') -join "`n") + "`n"), $utf8)
$cpTurn = Get-ChatqTurnText $cpTalk -Provider copilotcli
$cpSaidParts = (@($cpTurn.Parts) | ForEach-Object { "$($_.t):$($_.s)" }) -join '|'
Check 'the phone reads a Copilot CLI turn: the tool line and the reply' ($cpSaidParts -eq 'tool:powershell dir|text:stub says PLAIN') $cpSaidParts

# gone again: later sections count the sandbox's chats
Remove-Item -LiteralPath $cpHome -Recurse -Force
$null = Sync-ChatIndex -Provider copilotcli
