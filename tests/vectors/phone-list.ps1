# The phone's list of chats and folders chatqd builds (kind list):
# Get-ChatqPhoneListAnswer -Quick over fixed files - the list, the handles it
# registers in data/replies.json and its header - at 2026-10-15T12:00:00Z in
# UTC, each handle given back as the key it stands for. Uses the file helpers of
# phone-board.ps1. Loaded by tests\vectors.ps1.

$script:NvListT0 = [datetime]::SpecifyKind([datetime]'2026-10-15T10:00:00', 'Utc')

function Get-NvPhoneListSid([int]$N) {
    return ('0c0c1234-0c0c-40c0-80c0-{0:d12}' -f $N)
}

function Get-NvPhoneListIndex($Rows) {
    # data/chat-index.csv with no field quoted, so a rewrite of it shows
    $cols = 'Provider', 'Path', 'Size', 'Mtime', 'Id', 'Title', 'Titled', 'Group', 'Hidden', 'When', 'First', 'Last', 'Cwd', 'NoCwd'
    $lines = @($cols -join ',')
    foreach ($r in @($Rows)) {
        $lines += (@(foreach ($c in $cols) { [string]$r[$c] }) -join ',')
    }
    return (Get-NvPhoneBoardFile 'data/chat-index.csv' (($lines -join "`r`n") + "`r`n"))
}

function Get-NvPhoneListRow([string]$Provider, [string]$Id, [string]$Path, [int]$Minutes, $More) {
    $r = @{ Provider = $Provider; Id = $Id; Path = $Path; Size = 1; Mtime = $script:NvListT0.AddMinutes($Minutes).Ticks
        Title = "chat $Id"; When = (Get-NvPhoneBoardStamp $Minutes); Hidden = 'False' }
    if ($More) { foreach ($k in @($More.Keys)) { $r[$k] = $More[$k] } }
    return $r
}

function Get-NvPhoneListClaude([int]$N, [int]$Minutes, $More) {
    $sid = Get-NvPhoneListSid $N
    return (Get-NvPhoneListRow 'claude' $sid "%ROOT%/claude/projects/%SLUG%/$sid.jsonl" $Minutes $More)
}

function Get-NvPhoneListChat([int]$N, [string]$Mode, [string]$Cwd = '%ROOT%/work', [string]$In = '%SLUG%') {
    $sid = Get-NvPhoneListSid $N
    $rec = [ordered]@{ type = 'user'; cwd = $Cwd; sessionId = $sid; timestamp = '2026-10-15T09:30:00.000Z'
        message = [ordered]@{ role = 'user'; content = "prompt of chat $N" } }
    if ($Mode) { $rec['permissionMode'] = $Mode }
    return (Get-NvPhoneBoardFile "data/claude/projects/$In/$sid.jsonl" ((ConvertTo-NvJson $rec -Compress) + "`n"))
}

function Get-NvPhoneListRollout([string]$Name, [string]$Cwd, [string]$Sandbox) {
    $meta = [ordered]@{ type = 'session_meta'; payload = [ordered]@{ cwd = $Cwd } }
    $text = (ConvertTo-NvJson $meta -Compress) + "`n"
    if ($Sandbox) {
        $turn = [ordered]@{ type = 'turn_context'; payload = [ordered]@{ cwd = $Cwd; sandbox_policy = [ordered]@{ type = $Sandbox } } }
        $text += (ConvertTo-NvJson $turn -Compress) + "`n"
    }
    return (Get-NvPhoneBoardFile "data/codex/$Name.jsonl" $text)
}

function New-NvPhoneListCase([string]$Name, $Rows, $Files, $Dirs, $Live, $Cap = 'auto') {
    $config = [ordered]@{ reply = [ordered]@{ on = $true; maxMode = $Cap } }
    $files = @(@($Files) + (Get-NvPhoneBoardFile 'data/config.json' $config))
    if ($null -ne $Rows) { $files += (Get-NvPhoneListIndex $Rows) }
    return [ordered]@{ name = $Name; input = [ordered]@{ kind = 'list'; cid = 'klmnopqrst'; files = $files
            dirs = @(@('work') + @($Dirs) | Where-Object { $_ }); live = @(@($Live) | Where-Object { $_ }) } }
}

function Get-NvPhoneListLive([int]$N, [string]$Status, [string]$Entrypoint = 'claude-vscode', [string]$Kind = 'interactive') {
    return [ordered]@{ sessionId = (Get-NvPhoneListSid $N); status = $Status; kind = $Kind; entrypoint = $Entrypoint }
}

function Invoke-NvPhoneList($In) {
    $dir = Enter-NvData 'phone-list'
    $root = $dir.Replace('\', '/')
    $slug = Get-ChatSlug (Join-Path $dir 'work')
    $was = @($script:ChatClaudeHome, $script:ChatGeminiHome, $script:ChatAgyHome, $script:ChatAgyStores)
    # the registry and its processes are pinned by overlay-registry: the case
    # gives the sessions themselves
    $script:NvPhoneListLive = @(foreach ($s in @($In.live)) {
            [pscustomobject]@{ SessionId = [string]$s.sessionId; Status = [string]$s.status; Kind = [string]$s.kind; Entrypoint = [string]$s.entrypoint }
        })
    function Get-ChatqLiveSessions { $script:NvPhoneListLive }
    try {
        foreach ($d in @($In.dirs)) { $null = New-Item -ItemType Directory -Path (Join-Path $dir $d) -Force }
        foreach ($f in @($In.files)) {
            $name = ([string]$f.name).Replace('%SLUG%', $slug) -replace '^data/', ''
            $path = Join-Path $dir $name
            New-ChatqDir (Split-Path -Parent $path)
            [System.IO.File]::WriteAllText($path, ([string]$f.text).Replace('%ROOT%', $root).Replace('%SLUG%', $slug), $script:NvUtf8)
        }
        $script:ChatClaudeHome = Join-Path $dir 'claude'
        $script:ChatGeminiHome = Join-Path $dir 'gemini'
        $script:ChatAgyHome = Join-Path $script:ChatGeminiHome 'antigravity-cli'
        $script:ChatAgyStores = [ordered]@{ 'antigravity-cli' = $script:ChatAgyHome; antigravity = (Join-Path $script:ChatGeminiHome 'antigravity') }
        $script:ChatIndexStamp = $null
        $script:ChatqPhoneMetaCache = @{}
        $script:ChatAgySums = @{}
        $script:ChatAgySumsAt = @{}
        $script:NvPhoneListGot = $null
        Use-NvTimeZone 'UTC' {
            Use-NvCulture 'en-US' {
                Use-NvClock $script:NvPhoneBoardAt {
                    $rc = Get-ChatqReplyConfig (Get-ChatqConfig)
                    $script:NvPhoneListGot = Get-ChatqPhoneListAnswer $rc ([string]$In.cid) -Quick
                }
            }
        }
        $b = $script:NvPhoneListGot
        if (-not $b.Body) { return (ConvertTo-NvPhoneBoardAnswer ([ordered]@{ error = $b.Error }) $dir) }
        $st = Read-ChatqJson $script:ChatqReplyPath
        $keys = @{}
        $byKey = @{}
        foreach ($p in @($st.picks.PSObject.Properties)) {
            $k = Get-ChatqPickKey $p.Value
            $keys[$p.Name] = $k
            $rec = [ordered]@{}
            foreach ($f in @($p.Value.PSObject.Properties)) {
                if ($f.Name -in 'at', 'expires') { continue }
                $rec[$f.Name] = $f.Value
            }
            $rec['until'] = [int](([datetimeoffset](ConvertTo-ChatqDate $p.Value.expires)).ToUnixTimeMilliseconds() / 1000 - $script:NvPhoneBoardMs / 1000)
            # a transcript names the scratch folder, so its length is this run's
            $at = [string]$p.Value.path
            if ($at -and (Test-Path -LiteralPath $at) -and $p.Value.len -eq (Get-Item -LiteralPath $at).Length) { $rec['len'] = 'size' }
            $byKey[$k] = $rec
        }
        $names = [string[]]@($byKey.Keys)
        [Array]::Sort($names, [StringComparer]::Ordinal)
        $picks = [ordered]@{}
        foreach ($k in $names) { $picks[$k] = $byKey[$k] }
        $body = $b.Body
        foreach ($part in 'chats', 'folders') {
            foreach ($row in @($body[$part])) {
                if ($row) { $row['h'] = $keys[[string]$row['h']] }
            }
        }
        $body['ts'] = 0
        $body['host'] = '%HOST%'
        return (ConvertTo-NvPhoneBoardAnswer ([ordered]@{ body = $body; picks = $picks }) $dir)
    }
    finally {
        $script:ChatClaudeHome, $script:ChatGeminiHome, $script:ChatAgyHome, $script:ChatAgyStores = $was
        $script:ChatIndexStamp = $null
        $script:ChatqPhoneMetaCache = @{}
        $script:NvPhoneListGot = $null
        Exit-NvData
    }
}

Register-NvVector -Name 'phone-list' -About ('kind list: Get-ChatqPhoneListAnswer -Quick (src/phone-board.ps1) at 2026-10-15T12:00:00Z in UTC, ' +
    'en-US. files are written under a scratch folder (%ROOT% in their text is that folder, %SLUG% the project slug of ' +
    '%ROOT%/work, data/x is its data folder) and dirs made there; claude/ and gemini/ are the chats'' homes; live is what ' +
    'the registry says is open. The answer: body with each handle as the key it stands for, ts 0 and host %HOST%; picks, by ' +
    'key, as phone-board''s, len ''size'' where it is the transcript''s own.') -Cases {

    $q = { param($n, $state, $seq, $more)
        $m = @{ sessionId = (Get-NvPhoneListSid $n) }
        if ($more) { foreach ($k in @($more.Keys)) { $m[$k] = $more[$k] } }
        Get-NvPhoneBoardJob $seq $state $m
    }
    $agy1 = '0d0d1234-0d0d-40d0-80d0-000000000001'
    $agy2 = '0d0d1234-0d0d-40d0-80d0-000000000002'
    $agyPath = { param($id) "%ROOT%/gemini/antigravity-cli/brain/$id/.system_generated/logs/transcript.jsonl" }
    $copilot = '%ROOT%/copilot/session-state'
    $gone = Get-NvPhoneListSid 6
    $rows = @(
        (Get-NvPhoneListClaude 1 -5)
        (Get-NvPhoneListClaude 2 -10)
        (Get-NvPhoneListClaude 3 -15)
        (Get-NvPhoneListClaude 4 -1 @{ Hidden = 'True' })
        (Get-NvPhoneListRow 'gemini' 'gm-1' '%ROOT%/nowhere.json' -2)
        (Get-NvPhoneListRow 'claude' '' '%ROOT%/nowhere.jsonl' -2)
        (Get-NvPhoneListRow 'claude' $gone "%ROOT%/claude/projects/old/$gone.jsonl" -20 @{ Title = 'kept in the index' })
        (Get-NvPhoneListRow 'claude' (Get-NvPhoneListSid 7) '%ROOT%/claude/projects/x/none.jsonl' -25)
        (Get-NvPhoneListRow 'codex' 'cx-full' '%ROOT%/codex/full.jsonl' -30)
        (Get-NvPhoneListRow 'codex' 'cx-read' '%ROOT%/codex/read.jsonl' -35)
        (Get-NvPhoneListRow 'codex' 'cx-gone' '%ROOT%/codex/gone.jsonl' -40)
        (Get-NvPhoneListRow 'antigravity' $agy1 (& $agyPath $agy1) -45 @{ Cwd = '%ROOT%/indexed' })
        (Get-NvPhoneListRow 'antigravity' $agy2 (& $agyPath $agy2) -50 @{ Cwd = '%ROOT%/indexed' })
        (Get-NvPhoneListRow 'copilotcli' 'co-1' "$copilot/co-1/events.jsonl" -55)
        (Get-NvPhoneListRow 'copilotcli' 'co-2' "$copilot/co-2/events.jsonl" -60 @{ Cwd = '%ROOT%/indexed' })
        (Get-NvPhoneListClaude 8 -65 @{ When = ''; Title = 'a very long title that goes on and on and on and on and on and on past sixty' })
    )
    $files = @(
        (Get-NvPhoneListChat 1 'bypassPermissions')
        (Get-NvPhoneListChat 2 'plan')
        (Get-NvPhoneListChat 3 '' '%ROOT%/Work2')
        (Get-NvPhoneListChat 6 'acceptEdits' '%ROOT%/work' 'moved')
        (Get-NvPhoneListChat 8 'default' '%ROOT%/nowhere')
        (Get-NvPhoneListRollout 'full' '%ROOT%/cxwork' 'danger-full-access')
        (Get-NvPhoneListRollout 'read' '%ROOT%/cxwork' 'read-only')
        (Get-NvPhoneBoardFile "data/gemini/antigravity-cli/brain/$agy1/.system_generated/logs/transcript.jsonl" "{}`n")
        (Get-NvPhoneBoardFile 'data/gemini/antigravity-cli/cache/last_conversations.json' ('{"%ROOT%/agywork":"' + $agy1 + '"}'))
        (Get-NvPhoneBoardFile 'data/copilot/session-state/co-1/events.jsonl' "{}`n")
        (Get-NvPhoneBoardFile 'data/copilot/session-state/co-1/workspace.yaml' "cwd: %ROOT%/cowork`n")
        (& $q 1 'queued' 1)
        (& $q 1 'queued' 2)
        (& $q 2 'needs-input' 3)
        (& $q 2 'needs-input' 4)
        (& $q 3 'running' 5 @{ cwd = '%ROOT%/jobdir/' })
        (& $q 7 'queued' 6 @{ auto = $true; cwd = '' })
        (Get-NvPhoneBoardFile 'data/console-state.json' ([ordered]@{ folders = @('%ROOT%/console/', '%ROOT%/nowhere', '%ROOT%/WORK', ('%ROOT%/' + [char]0xD55C + 'dir'), '\\nv-server\share\proj', '') }))
    )
    $live = @((Get-NvPhoneListLive 1 'busy'), (Get-NvPhoneListLive 2 'shell'), (Get-NvPhoneListLive 3 'waiting' 'cli'), (Get-NvPhoneListLive 6 'idle' 'claude-vscode' ''))
    $dirs = @('Work2', 'console', ([string][char]0xD55C + 'dir'), 'jobdir', 'cxwork', 'agywork', 'indexed', 'cowork')
    New-NvPhoneListCase 'every provider and kind of chat' $rows $files $dirs $live

    New-NvPhoneListCase 'no chats and no index' $null @()

    $many = @(
        for ($i = 1; $i -le 36; $i++) {
            # some by their write time alone
            $more = if ($i % 5 -eq 0) { @{ When = '' } } else { $null }
            Get-NvPhoneListClaude $i ((($i * 7) % 37) - 100) $more
        }
    )
    New-NvPhoneListCase 'more than thirty' $many @() @() @((Get-NvPhoneListLive 1 'busy'))

    $folders = @(for ($i = 0; $i -lt 18; $i++) { "%ROOT%/f/$i" })
    $files = @((Get-NvPhoneBoardFile 'data/console-state.json' ([ordered]@{ folders = @(@('%ROOT%/f/0', '%ROOT%/gone') + $folders) })))
    New-NvPhoneListCase 'fifteen folders and no more' @() $files @(for ($i = 0; $i -lt 18; $i++) { "f/$i" })

    New-NvPhoneListCase 'a plan cap, Copilot and Claude' @(
        (Get-NvPhoneListClaude 1 -5)
        (Get-NvPhoneListRow 'copilotcli' 'co-1' "$copilot/co-1/events.jsonl" -55 @{ Cwd = '%ROOT%/work' })
        (Get-NvPhoneListRow 'codex' 'cx-full' '%ROOT%/codex/full.jsonl' -30)
    ) @((Get-NvPhoneListChat 1 'acceptEdits'), (Get-NvPhoneListRollout 'full' '%ROOT%/work' 'workspace-write')) @() @() 'plan'

    New-NvPhoneListCase 'an open chat not in the index, in a terminal' @((Get-NvPhoneListClaude 1 -5)) @(
        (Get-NvPhoneListChat 1 'default')
        (Get-NvPhoneListChat 9 'acceptEdits')
    ) @() @((Get-NvPhoneListLive 9 'busy' 'cli'))

    New-NvPhoneListCase 'an open chat not in the index, idle, and a print run' @() @(
        (Get-NvPhoneListChat 9 '')
        (Get-NvPhoneListChat 10 '')
    ) @() @((Get-NvPhoneListLive 9 'idle'), (Get-NvPhoneListLive 10 'busy' 'claude-vscode' 'print'))

} -Expect {
    param($In, $Name)
    return (Invoke-NvPhoneList $In)
}
