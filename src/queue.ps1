# Cyberdeck Mk.5, src/queue.ps1: dot-sourced by Chat-Session-Agent-Mk5.ps1
# in its turn, never on its own - see the list there.

#region queue: configuration --------------------------------------------

$script:ChatqIsWindows = [System.Environment]::OSVersion.Platform -eq 'Win32NT'

# Every runtime file lives in data/ beside the script, never in AppData or
# TEMP - the folder is the whole installation, and deleting it is the uninstall.
$script:ChatqData = Join-Path $script:ChatRoot 'data'
$script:ChatqQueueDir = Join-Path $script:ChatqData 'queue'
$script:ChatqLogDir = Join-Path $script:ChatqData 'logs'
$script:ChatqConfigPath = Join-Path $script:ChatqData 'config.json'
$script:ChatqStatePath = Join-Path $script:ChatqData 'state.json'
$script:ChatqLockPath = Join-Path $script:ChatqData 'watcher.lock'
$script:ChatqPidPath = Join-Path $script:ChatqData 'watcher.pid'
$script:ChatqWakePath = Join-Path $script:ChatqData 'wake'
$script:ChatqStopPath = Join-Path $script:ChatqData 'stop'
$script:ChatqBoardPath = Join-Path $script:ChatqData 'queue.md'
# held while a new job takes its number and id (New-ChatqJobSlot): a
# shell, the overlay and the watcher all make jobs
$script:ChatqSeqLockPath = Join-Path $script:ChatqData 'job-numbers.lock'
# one file per cut-off the reset ask answered or announced (Get-ChatqResetAsk)
$script:ChatqAutoDir = Join-Path $script:ChatqData 'auto'
# written by chatinstall: a running watcher hands over to the new code
$script:ChatqRestartPath = Join-Path $script:ChatqData 'restart'
# a queued run's own --settings, <jobId>.json, while it runs: Ultracode as
# its chat had it (Invoke-ChatqRun)
$script:ChatqRunSettingsDir = Join-Path $script:ChatqData 'run-settings'
# the console's own state, its folders among it - which the phone's board
# offers too, in a process that never loads the console's part
$script:ChatConsoleStatePath = Join-Path $script:ChatqData 'console-state.json'
# tests only: a scriptblock that stands in for launching a real watcher
$script:ChatqSpawn = $null
$script:ChatqScriptPath = $script:ChatScriptPath

# This file stays pure ASCII. Windows PowerShell 5.1 reads a .ps1 without a BOM
# in the ANSI code page - 949 on a Korean machine - so a literal middle dot or
# Hangul in a string here is mangled before a line of it runs. Non-ASCII text
# is built from code points instead; everything read from disk says UTF-8.
$script:ChatqDot = [string][char]0x00B7
$script:ChatqEllipsis = [string][char]0x2026

# What Claude Code itself sends when it resumes a turn the limit cut off - an
# isMeta user message with exactly this text. -Continue sends the same words.
$script:ChatqContinueText = 'Continue from where you left off.'

# The checkpoint before the usage limit (chatq -Checkpoint, below): its gate
# and told markers live in data/checkpoint/; a chat's note starts with the
# mark, is quoted up to NoteMax characters, and the usage figure is looked at
# every LookSeconds at most.
$script:ChatqCheckpointMark = '[chatq checkpoint]'
$script:ChatqCheckpointNoteMax = 2000
$script:ChatqCheckpointLookSeconds = 300

# Claude's public status page. The "Claude Code" component is what a run
# stopped by "API Error: 529 Overloaded" waits on before it is tried again.
$script:ChatqStatusUrl = 'https://status.claude.com/api/v2/components.json'
$script:ChatqStatusComponent = 'Claude Code'

# Caches and flags, set here so a caller's Set-StrictMode -Version Latest -
# which this dot-sourced file inherits - never meets one unset.
$script:ChatqCliVersions = @{}
# Where the VS Code extensions are looked for in place of $HOME, which a
# test cannot move: the copy a PATH one is compared with (Get-ChatqCliReport)
$script:ChatqExtHomeSeam = $null
$script:ChatqAwake = $false
$script:ChatqAwakeProc = $null
$script:ChatqLastAlertError = $null
$script:ChatqForeground = $false
$script:ChatqAlertReport = $null   # what each channel did with the last alert
$script:ChatqLastPairVia = @()     # the channels the last pairing push's link was tried on
$script:ChatqAlertJob = $null      # "#n" of the job an alert is about, for the hook
# seams the tests set: no real toast, no real network, no real idle clock
$script:ChatqToastSeam = $null
$script:ChatqNtfySeam = $null
# Join's push ($url -> $null or the error), the reply topic's poll ($url ->
# the NDJSON text) and Join's device list ($url -> the JSON text)
$script:ChatqJoinSeam = $null
$script:ChatqReplyPollSeam = $null
$script:ChatqJoinDevicesSeam = $null
# the down topic's POST or PUT ($method, $url, $headers, $body -> $null or
# the error): src/phone-down.ps1, Invoke-ChatqDownRequest
$script:ChatqDownSeam = $null
# a live chat's alert (Send-ChatqLiveAlert), handed here instead of to the
# hidden process that sends it
$script:ChatqLiveSendSeam = $null
$script:ChatqIdleSeam = $null
$script:ChatqHookTimeoutSec = $null
$script:ChatqAliveSeam = $null
# the name of the process a Copilot CLI lock file names, by pid
# (Test-ChatqCopilotCliOpen)
$script:ChatqProcessNameSeam = $null
# and for showing a chat fresh: a chat process's parent, ending one, the code
# CLI and the Code.exe it is found beside, the window titles (and the
# windows with their handles) and profile names, the overlay's child - none
# of them real in a test
$script:ChatParentSeam = $null
$script:ChatStopSeam = $null
$script:ChatCodeSeam = $null
$script:ChatCodeExesSeam = $null
$script:ChatWindowTitlesSeam = $null
$script:ChatCodeProfilesSeam = $null
$script:ChatShowSpawnSeam = $null
# a helper step of chatqd (native/SPEC.md 3.6), set by src/native-step.ps1:
# the watcher's pid and start stamp for state.json, the pid a run names as
# its runner (Get-ChatqRunnerPid), and the parent test, a scriptblock that
# is $true while chatqd lives. All $null in a PowerShell watcher, so every
# site keeps $PID.
$script:ChatqWatcherPid = $null
$script:ChatqWatcherStartedAt = $null
$script:ChatqRunnerPid = $null
$script:ChatqStepParent = $null

#endregion

#region queue: readers only the queue needs ----------------------------

function Read-ChatqTail {
    # The last $Size bytes as text. Cutting mid-character only garbles the first
    # few bytes, which a caller looking for whole JSON lines skips anyway.
    param([string]$Path, [int64]$Size)
    try { $fs = Open-ChatRead $Path } catch { return $null }
    try {
        $n = [int][Math]::Min($Size, $fs.Length)
        if ($n -le 0) { return '' }
        return (Read-ChatTextAt $fs (-$n) $n End)
    }
    finally { $fs.Dispose() }
}

function Find-ChatqTailString {
    # The last value of a JSON string key, looking back from the end in growing
    # windows. The permission mode is written on user records only, and in a
    # 7 MB chat the last one sat 240 KB from the end - past any fixed chunk.
    param([string]$Path, [string]$Key)
    $len = try { ([System.IO.FileInfo]::new($Path)).Length } catch { 0 }
    foreach ($size in 65536, 1048576, 8388608, 67108864) {
        $t = Read-ChatqTail $Path $size
        $v = Get-ChatJsonString $t $Key
        if ($v) { return $v }
        if ($size -ge $len) { break }
    }
    return $null
}

function Read-ChatqJsonObjectAt {
    # The {...} that starts at $Start, by brace matching - strings honoured - so
    # one object can be lifted out of a file and parsed without parsing the rest
    param([string]$Text, [int]$Start)
    $depth = 0; $inStr = $false; $esc = $false
    for ($i = $Start; $i -lt $Text.Length; $i++) {
        $c = $Text[$i]
        if ($inStr) {
            if ($esc) { $esc = $false }
            elseif ($c -eq '\') { $esc = $true }
            elseif ($c -eq '"') { $inStr = $false }
            continue
        }
        if ($c -eq '"') { $inStr = $true }
        elseif ($c -eq '{') { $depth++ }
        elseif ($c -eq '}') {
            $depth--
            if ($depth -eq 0) { return $Text.Substring($Start, $i - $Start + 1) }
        }
    }
    return $null
}

function ConvertTo-ChatqDate {
    # Untyped on purpose. pwsh 7's ConvertFrom-Json hands ISO timestamps back
    # as [datetime] already (5.1 keeps them strings); a [string] parameter would
    # flatten that to local wall-clock time with no zone, and ToLocalTime would
    # then shift it a second time by the UTC offset.
    param($Text)
    if (-not $Text) { return $null }
    if ($Text -is [datetime]) {
        if ($Text.Kind -eq [System.DateTimeKind]::Utc) { return $Text.ToLocalTime() }
        return $Text
    }
    try {
        return [datetime]::Parse([string]$Text, [System.Globalization.CultureInfo]::InvariantCulture,
            [System.Globalization.DateTimeStyles]::RoundtripKind).ToLocalTime()
    }
    catch { return $null }
}

function ConvertTo-ChatqResetDate {
    # A resets_at off Claude's usage endpoint, to the nearest minute. The
    # endpoint jitters it around the reset - 12:59:59.855 on one fetch,
    # 13:00:00 on the next - and HH:mm cuts the first down, so one reset read
    # 21:59 and 22:00 by turns. Rounded in UTC: local ticks rebuilt as a new
    # local time lose which pass of a DST fall-back hour they were, an hour
    # off for one of the two.
    param($Text)
    $d = ConvertTo-ChatqDate $Text
    if (-not $d) { return $null }
    $m = [TimeSpan]::TicksPerMinute
    $t = $d.ToUniversalTime().Ticks + [int64]($m / 2)
    return [datetime]::new($t - ($t % $m), [System.DateTimeKind]::Utc).ToLocalTime()
}

#endregion

#region resolver --------------------------------------------------------------
# Runs when you queue, not when the limit resets: you are at the keyboard now
# and gone then, so the pick is printed while a wrong one can still be undone.

$script:ChatqWindowHours = 5    # one usage-limit window

function ConvertTo-ChatqNorm {
    # NFC, because macOS types Hangul decomposed (NFD) and the transcript holds
    # it composed - the same title would otherwise never compare equal
    param([string]$Text)
    if (-not $Text) { return '' }
    $t = $Text.Normalize([System.Text.NormalizationForm]::FormC)
    return ($t -replace '\s+', ' ').Trim()
}

function Get-ChatqBigrams {
    # Character pairs of each word, padded so a word's first and last letters
    # count too. Pairs, not words: Korean glues particles onto nouns (card +
    # object marker is one word), so whole-word matching misses what two-letter
    # overlap catches.
    # Hangul syllables are letters to IsLetterOrDigit, so no language switch.
    param([string]$Text)
    $d = New-Object 'System.Collections.Generic.Dictionary[string,int]'
    if (-not $Text) { return , $d }
    $t = $Text.Normalize([System.Text.NormalizationForm]::FormC).ToLowerInvariant()
    $sb = [System.Text.StringBuilder]::new($t.Length + 2)
    foreach ($ch in $t.ToCharArray()) {
        if ([char]::IsLetterOrDigit($ch)) { [void]$sb.Append($ch) } else { [void]$sb.Append(' ') }
    }
    foreach ($tok in $sb.ToString().Split([char[]]@(' '), [System.StringSplitOptions]::RemoveEmptyEntries)) {
        $p = " $tok "
        for ($i = 0; $i -lt $p.Length - 1; $i++) {
            $k = $p.Substring($i, 2)
            $v = 0
            if ($d.TryGetValue($k, [ref]$v)) { $d[$k] = $v + 1 } else { $d[$k] = 1 }
        }
    }
    return , $d
}

function Get-ChatqCosine {
    param($A, $B)
    if ($null -eq $A -or $null -eq $B -or $A.Count -eq 0 -or $B.Count -eq 0) { return 0.0 }
    $dot = 0.0
    foreach ($k in $A.Keys) {
        $v = 0
        if ($B.TryGetValue($k, [ref]$v)) { $dot += $A[$k] * $v }
    }
    if ($dot -eq 0) { return 0.0 }
    $na = 0.0; foreach ($v in $A.Values) { $na += $v * $v }
    $nb = 0.0; foreach ($v in $B.Values) { $nb += $v * $v }
    return $dot / ([Math]::Sqrt($na) * [Math]::Sqrt($nb))
}

function Get-ChatqRelevance {
    # 0.6 on the title: what was typed was meant as a title. 0.4 on the chat's
    # own opening and latest prompts against what was typed plus the prompt -
    # that is what separates two chats whose titles look alike.
    param($Row, [string]$Typed, [string]$Prompt)
    $title = Get-ChatqCosine (Get-ChatqBigrams $Typed) (Get-ChatqBigrams $Row.Title)
    $q = $Typed
    if ($Prompt) { $q += ' ' + $Prompt.Substring(0, [Math]::Min(2000, $Prompt.Length)) }
    $body = (@($Row.First) + @($Row.Last)) -join ' '
    $content = Get-ChatqCosine (Get-ChatqBigrams $q) (Get-ChatqBigrams $body)
    return [Math]::Round(0.6 * $title + 0.4 * $content, 3)
}

function Test-ChatqTitleEquals {
    # The index clips titles at 60 characters with '...', so a long title typed
    # in full never equals the stored one - its clipped stem has to count
    param([string]$Title, [string]$Typed)
    $t = ConvertTo-ChatqNorm $Title
    if ($t.Equals($Typed, [StringComparison]::OrdinalIgnoreCase)) { return $true }
    if ($t.EndsWith('...') -and $t.Length -gt 10) {
        return $Typed.StartsWith($t.Substring(0, $t.Length - 3), [StringComparison]::OrdinalIgnoreCase)
    }
    return $false
}

function Resolve-ChatqTarget {
    <#
    Which chat a typed target means. The rules are the user's:
      - an id is that chat
      - otherwise exact title, then contains, then every word - this project
        first, every project only when this one has no match at all
      - nothing matched anywhere: every chat in this project is a candidate
      - of several candidates the newest wins, unless others were active
        within 5 h of it - one limit window, so recency cannot tell them
        apart - and then the most relevant one does
    Never guesses across projects on a miss: a prompt landing in the wrong
    repo's chat would act on the wrong repo.
    #>
    param([string]$Target, [string]$Prompt, [string[]]$Provider, [switch]$AllProjects)
    $typed = ConvertTo-ChatqNorm ($Target.Trim().Trim("'", '"'))
    if (-not $typed) { return [pscustomobject]@{ Error = 'no target given' } }
    $all = @(Sync-ChatIndex -Provider $Provider | Where-Object { -not $_.Hidden -and $_.Title -ne '(empty)' })
    if (-not $all) { return [pscustomobject]@{ Error = 'no chats found on this machine' } }
    $when = @{}
    foreach ($r in $all) { $when[$r.Path] = ConvertTo-ChatqDate $r.When }

    $make = {
        param($Row, $Rule, $Tier, $Score, $Runner, $RunnerScore, $Cluster, $Count, $Wide, $NoProject)
        # Copilot chats are searched so that naming one says why it cannot be
        # queued, rather than quietly resolving to some other chat instead
        if ($Row.Provider -eq 'copilot') {
            return [pscustomobject]@{ Error = "'$($Row.Title)' is a Copilot Chat session of VS Code - only a chat started in Copilot CLI can be resumed, so nothing can deliver a prompt to it. Type more of the title to pick a Claude, Codex, Antigravity or Copilot CLI chat." }
        }
        [pscustomobject]@{
            Error = $null; Row = $Row; When = $when[$Row.Path]; Rule = $Rule; Tier = $Tier
            Score = $Score; RunnerUp = $Runner; RunnerUpScore = $RunnerScore
            RunnerUpWhen = if ($Runner) { $when[$Runner.Path] } else { $null }
            Cluster = $Cluster; Candidates = $Count; Wide = $Wide; NoProject = $NoProject; Typed = $typed
        }
    }

    # an id is exact by definition, and never scoped to a project
    if ($typed -match '^[0-9a-fA-F]{6,}(-[0-9a-fA-F-]*)?$') {
        $hit = @($all | Where-Object { $_.Id -like "$typed*" })
        if ($hit.Count -eq 1) { return & $make $hit[0] 'id' 'id' $null $null $null 1 1 $false $false }
        if ($hit.Count -gt 1) {
            return [pscustomobject]@{ Error = "'$typed' starts $($hit.Count) chat ids - type more of it" }
        }
        # no id starts with it: 'facade' is a fine title and valid hex
    }

    $scope = Get-ChatProjectScope
    $mine = if ($AllProjects) { $all } else { @($all | Where-Object { Test-ChatInProject $_ $scope }) }
    $noProject = -not $mine
    if ($noProject) { $mine = $all }
    $pools = @(@{ Rows = $mine; Wide = $false })
    if (-not $AllProjects -and -not $noProject) { $pools += @{ Rows = $all; Wide = $true } }

    $words = @($typed -split ' ' | Where-Object { $_ })
    $cands = @(); $tier = $null; $wide = $false
    foreach ($pool in $pools) {
        foreach ($t in 'exact', 'contains', 'words') {
            $m = @(switch ($t) {
                    'exact' { $pool.Rows | Where-Object { Test-ChatqTitleEquals $_.Title $typed } }
                    'contains' {
                        $pool.Rows | Where-Object { (ConvertTo-ChatqNorm $_.Title).IndexOf($typed, [StringComparison]::OrdinalIgnoreCase) -ge 0 }
                    }
                    'words' {
                        if ($words.Count -gt 1) {
                            $pool.Rows | Where-Object {
                                $ti = ConvertTo-ChatqNorm $_.Title
                                -not @($words | Where-Object { $ti.IndexOf($_, [StringComparison]::OrdinalIgnoreCase) -lt 0 })
                            }
                        }
                    }
                })
            if ($m.Count) { $cands = $m; $tier = $t; $wide = $pool.Wide; break }
        }
        if ($cands.Count) { break }
    }
    if (-not $cands.Count) {
        # A guess is only fair inside one project. Standing somewhere that is
        # no project at all, "the newest chat" would be any repo's on the
        # machine - refuse, unless -AllProjects asked for exactly that.
        if ($noProject -and -not $AllProjects) {
            return [pscustomobject]@{ Error = "no chat title matches '$typed', and this folder is not a project - cd into the project, type more of the title, or add -AllProjects to guess across all of them" }
        }
        # a guess is only a chat a prompt can be queued into: any other
        # (Copilot, Gemini CLI...) could only end in a refusal
        $cands = @($mine | Where-Object { $_.Provider -in 'claude', 'codex', 'antigravity', 'copilotcli' }); $tier = 'nomatch'
        if (-not $cands.Count) { return [pscustomobject]@{ Error = "no chat title matches '$typed', and this project has no Claude, Codex, Antigravity or Copilot CLI chat to guess from" } }
    }

    $sorted = @($cands | Sort-Object { $when[$_.Path] } -Descending)
    $newest = $sorted[0]
    $cluster = @($sorted | Where-Object { ($when[$newest.Path] - $when[$_.Path]).TotalHours -le $script:ChatqWindowHours })
    if ($cluster.Count -eq 1) {
        $rule = if ($sorted.Count -gt 1) { "$tier/newest" } else { $tier }
        $runner = if ($sorted.Count -gt 1) { $sorted[1] } else { $null }
        return & $make $newest $rule $tier $null $runner $null 1 $sorted.Count $wide $noProject
    }
    $scored = @($cluster | ForEach-Object {
            [pscustomobject]@{ Row = $_; Score = (Get-ChatqRelevance $_ $typed $Prompt); When = $when[$_.Path] }
        } | Sort-Object @{ Expression = 'Score'; Descending = $true }, @{ Expression = 'When'; Descending = $true })
    return & $make $scored[0].Row "$tier/relevance" $tier $scored[0].Score $scored[1].Row $scored[1].Score `
        $cluster.Count $sorted.Count $wide $noProject
}

#endregion

#region session metadata ------------------------------------------------------

function Find-ChatqTailMatch {
    # the last match of $Pattern's first group, looking back in growing windows
    param([string]$Path, [string]$Pattern)
    $len = try { ([System.IO.FileInfo]::new($Path)).Length } catch { 0 }
    foreach ($size in 262144, 4194304, 67108864) {
        $t = Read-ChatqTail $Path $size
        if ($t) {
            $m = [regex]::Matches($t, $Pattern)
            if ($m.Count) { return $m[$m.Count - 1].Groups[1].Value }
        }
        if ($size -ge $len) { break }
    }
    return $null
}

function Get-ChatqLastTurn {
    # The last record that carries a message, walking back past the state lines
    # (ai-title, last-prompt, queue-operation) that trail every turn. Tells a
    # chat the limit cut off - its last message is Claude's own synthetic
    # "You've hit your session limit" - from one that finished or moved on.
    # The cut-off scan runs this on every transcript of the last week as the
    # overlay starts: 64 KB read first, where the message nearly always is
    # (65 of 69 in a trial), and the lines found back from the end one at a
    # time, never the window split whole - 69 transcripts in 49 ms, not 219.
    param([string]$Path)
    $len = try { ([System.IO.FileInfo]::new($Path)).Length } catch { return $null }
    foreach ($size in 65536, 262144, 4194304) {
        $t = Read-ChatqTail $Path $size
        if (-not $t) { return $null }
        $cut = $size -lt $len   # the window's first line is cut mid-line
        $end = $t.Length
        while ($end -ge 0) {
            $nl = if ($end -gt 0) { $t.LastIndexOf([char]10, $end - 1) } else { -1 }
            if ($nl -lt 0 -and $cut) { break }
            $s = $nl + 1
            $e = $end
            $end = $nl
            if ($t.IndexOf('"message":', $s, $e - $s, [StringComparison]::Ordinal) -lt 0) { continue }
            # the request Claude Code is waiting on, its messages written again
            # after the turn's own records: no turn, and long (600 KB seen)
            if ([string]::CompareOrdinal($t, $s, '{"type":"api-request-blob"', 0, 26) -eq 0) { continue }
            $line = $t.Substring($s, $e - $s).TrimStart([char]0xFEFF).Trim()
            $o = try { $line | ConvertFrom-Json } catch { $null }
            if (-not $o -or -not $o.message -or $o.isSidechain) { continue }
            # a line Claude Code writes itself when a tab opens or a background
            # task ends (origin.kind task-notification): not the chat going on
            if ($o.origin.kind -eq 'task-notification') { continue }
            $text = ''
            $c = $o.message.content
            if ($c -is [string]) { $text = $c }
            elseif ($c) { $text = (@($c) | Where-Object { $_.type -eq 'text' } | ForEach-Object { $_.text }) -join ' ' }
            $limit = ($o.error -eq 'rate_limit') -or
            ($o.isApiErrorMessage -and $text -match '(?i)hit your .*limit|usage limit')
            # the 529 turn: same synthetic shape, error server_error, apiErrorStatus 529
            $over = (-not $limit) -and $o.isApiErrorMessage -and
            (($o.apiErrorStatus -and [int]$o.apiErrorStatus -ge 500) -or $text -match $script:ChatqOverloadRx)
            $resets = $null
            if ($o.quotaLimits -and $o.quotaLimits.resetsAt) {
                $resets = [System.DateTimeOffset]::FromUnixTimeSeconds([int64]$o.quotaLimits.resetsAt).LocalDateTime
            }
            # where it ran: this record's own, else the last one the tail names -
            # looked for as far back as 256 KB, the first read's size once
            $cwd = if ($o.PSObject.Properties['cwd'] -and $o.cwd) { [string]$o.cwd }
            else {
                $cm = @(Get-ChatCwds $t)
                if (-not $cm.Count -and $cut -and $size -lt 262144) { $cm = @(Get-ChatCwds ([string](Read-ChatqTail $Path 262144))) }
                if ($cm.Count) { $cm[$cm.Count - 1] } else { $null }
            }
            return [pscustomobject]@{
                Uuid = $o.uuid; Type = $o.type; Limit = [bool]$limit; Overloaded = [bool]$over; ResetsAt = $resets
                At = ConvertTo-ChatqDate $o.timestamp; Text = $text; StopReason = $o.message.stop_reason; Cwd = $cwd
            }
        }
        if ($size -ge $len) { break }
    }
    return $null
}

function Get-ChatqClaudeMeta {
    param([string]$Path, [string]$Group)
    $meta = [pscustomobject]@{ Exists = $false; Cwd = $null; Mode = $null; Model = $null; LastTurn = $null }
    if (-not $Path -or -not (Test-Path -LiteralPath $Path)) { return $meta }
    $meta.Exists = $true
    $chunk = Read-ChatChunk $Path 262144
    if ($chunk) {
        # Both d:\ and D:\ turn up for the same folder. The one whose slug is
        # this project's folder name is the one Claude filed the chat under.
        $seen = @(Get-ChatCwds ($chunk.Head + "`n" + $chunk.Tail) | Select-Object -Unique)
        $meta.Cwd = @($seen | Where-Object { (Get-ChatSlug $_) -eq $Group -and (Test-Path -LiteralPath $_) }) |
            Select-Object -First 1
        if (-not $meta.Cwd) { $meta.Cwd = @($seen | Where-Object { Test-Path -LiteralPath $_ }) | Select-Object -First 1 }
    }
    $meta.Mode = Find-ChatqTailString $Path 'permissionMode'
    # the real model sits first in a real assistant message; Claude's own error
    # turns carry <synthetic> and tool inputs carry aliases, neither of which
    # starts '"message":{"model":"claude-'
    $meta.Model = Find-ChatqTailMatch $Path '"message":\{"model":"(claude-[^"]+)"'
    $meta.LastTurn = Get-ChatqLastTurn $Path
    return $meta
}

# The only words codex's sandbox_mode takes (the app-server's SandboxMode
# enum too): a run given any other fails as its config loads, before a turn
# - "unknown variant `managed`" - so nothing else ever reaches -c sandbox_mode=
$script:ChatqCodexSandboxes = @($script:ChatProviders['codex'].Modes.Keys)

function ConvertTo-ChatqCodexSandbox {
    <#
    A sandbox word as codex's sandbox_mode takes it, from whatever a rollout
    or a job holds: the three kebab words as they are, the app-server's
    camelCase (readOnly, workspaceWrite, dangerFullAccess) turned into them.
    Anything else - 'managed', the permission profile newer threads keep in
    Codex's own DB, or 'externalSandbox', which sandbox_mode refuses too -
    runs workspace-write, and Unknown keeps the word so the caller can say
    so. None at all is workspace-write too, as it always was, and no
    Unknown. Returns @{ Sandbox; Unknown }. Pure.
    #>
    param([string]$Value)
    $v = ([string]$Value).Trim()
    if (-not $v) { return [pscustomobject]@{ Sandbox = 'workspace-write'; Unknown = $null } }
    # the camelCase app-server words, the kebab ones whatever their case
    $k = ($v -creplace '([a-z])([A-Z])', '$1-$2').ToLowerInvariant()
    if ($k -cin $script:ChatqCodexSandboxes) { return [pscustomobject]@{ Sandbox = $k; Unknown = $null } }
    return [pscustomobject]@{ Sandbox = 'workspace-write'; Unknown = $v }
}

function Get-ChatqCodexMeta {
    # The chat as its rollout's last turn_context has it. Sandbox is the
    # word as written - Get-ChatqJobInfo makes it one codex takes. Effort:
    # the turn's own level, else the one its collaboration mode names; shown
    # beside the model, never sent - whether exec resume keeps it is
    # FUTURE_WORK's "Carry a Codex chat's effort into its run".
    param([string]$Path)
    $meta = [pscustomobject]@{ Exists = $false; Cwd = $null; Sandbox = $null; Network = $false; Approval = $null; Model = $null; Effort = $null }
    if (-not $Path -or -not (Test-Path -LiteralPath $Path)) { return $meta }
    $meta.Exists = $true
    $chunk = Read-ChatChunk $Path 262144
    if ($chunk) { $meta.Cwd = Get-ChatCwds $chunk.Head | Select-Object -First 1 }
    $text = if ($chunk.Split) { $chunk.Tail } else { $chunk.Head }
    $lines = Get-ChatJsonLines $text @('"type":"turn_context"', '"type": "turn_context"') 1 -FromEnd -Skip @()
    if ($lines.Count) {
        $o = try { $lines[0] | ConvertFrom-Json } catch { $null }
        if ($o.payload) {
            $meta.Sandbox = $o.payload.sandbox_policy.type
            $meta.Network = [bool]$o.payload.sandbox_policy.network_access
            $meta.Approval = $o.payload.approval_policy
            $meta.Model = $o.payload.model
            $meta.Effort = if ($o.payload.effort) { [string]$o.payload.effort }
            elseif ($o.payload.collaboration_mode.settings.reasoning_effort) { [string]$o.payload.collaboration_mode.settings.reasoning_effort }
            else { $null }
            if ($o.payload.cwd) { $meta.Cwd = $o.payload.cwd }
        }
    }
    return $meta
}

function Get-ChatqOwnFolder {
    # The folder a chat is filed under, where the record that cut it off names
    # another. Claude Code writes the shell's folder on each record, so one
    # written after a cd names a subfolder. Of the cwds at the transcript's
    # ends, the first whose slug is the project folder's name $Group; $Cwd
    # itself where none is.
    param([string]$Path, [string]$Group, [string]$Cwd)
    if (-not $Cwd -or (Get-ChatSlug $Cwd) -eq $Group) { return $Cwd }
    $chunk = Read-ChatChunk $Path 262144
    if ($chunk) {
        foreach ($c in @(Get-ChatCwds ($chunk.Head + "`n" + $chunk.Tail))) { if ((Get-ChatSlug $c) -eq $Group) { return $c } }
    }
    return $Cwd
}

# tests: how many transcripts the cut-off scan has read
$script:ChatqCutOffReads = 0

# Deferred: DEFERRED.md "Auto-continue for Codex chats chatq did not run"
function Get-ChatqCutOffChats {
    # Chats the limit - or a 529 Overloaded - stopped mid-task that nothing is
    # queued for: the ones you would otherwise walk round typing "continue"
    # into, one at a time. Only transcripts touched in the last $Hours count.
    # -Cache: the overlay asks every minute, so a transcript is read again
    # only once its length or time moved; the hashtable keeps what it said.
    # -Skip: session ids working right now - they are not cut off, and a
    # working chat's transcript moves all the time, so reading it would miss
    # the cache every minute.
    param([object[]]$Jobs, [int]$Hours = 12, [hashtable]$Cache, [string[]]$Skip)
    $root = Join-Path $script:ChatClaudeHome 'projects'
    if (-not (Test-Path -LiteralPath $root)) { return @() }
    $since = (Get-Date).AddHours(-$Hours).ToUniversalTime()
    $busy = @{}
    # a job with no session - none should have one, but $null is no key
    foreach ($j in $Jobs) { if ($j.state -in 'queued', 'running' -and $j.sessionId) { $busy[[string]$j.sessionId] = $true } }
    foreach ($s in @($Skip)) { if ($s) { $busy[$s] = $true } }
    $seen = @{}
    $dirs = try { @([System.IO.DirectoryInfo]::new($root).EnumerateDirectories()) } catch { @() }
    $out = foreach ($d in $dirs) {
        # a folder gone since the list was taken, or a broken junction, is
        # one folder less - not the whole scan
        $files = try { @($d.EnumerateFiles('*.jsonl')) } catch { @() }
        foreach ($f in $files) {
            if ($f.LastWriteTimeUtc -le $since -or $f.Name.Length -ne 42 -or $f.BaseName -notmatch '^[0-9a-fA-F-]{36}$') { continue }
            if ($busy[$f.BaseName]) { continue }
            $sig = "$($f.Length)|$($f.LastWriteTimeUtc.Ticks)"
            $seen[$f.FullName] = $true
            if ($Cache -and $Cache.ContainsKey($f.FullName) -and $Cache[$f.FullName].Sig -eq $sig) {
                if ($Cache[$f.FullName].Row) { $Cache[$f.FullName].Row }
                continue
            }
            $script:ChatqCutOffReads++
            $last = Get-ChatqLastTurn $f.FullName
            $row = $null
            if ($last -and ($last.Limit -or $last.Overloaded)) {
                # The title from the transcript, as the index reads it - not
                # from the index, which is only as fresh as the last search
                # (a chat the limit has just cut off is exactly the one that
                # may be missing from it) and which, loaded once, stays parsed
                # for the overlay's life: 2 to 4 MB here for one title. Not a
                # uuid either, which is not what the -Continue line below asks
                # for. The row, title and all, is kept in -Cache.
                $rec = try { & $script:ChatProviders['claude'].Describe $f } catch { $null }
                $title = if ($rec -and $rec.Title -and $rec.Title -ne '(empty)') { $rec.Title } else { $f.BaseName }
                # LimitUuid: the limit record's own uuid, which names this one
                # cut-off for good (Get-ChatqCutKey); old records have none
                $row = [pscustomobject]@{
                    Id = $f.BaseName; Title = $title; Group = $d.Name; At = $last.At; ResetsAt = $last.ResetsAt
                    Why = if ($last.Limit) { 'limit' } else { 'overloaded' }; Path = $f.FullName; Cwd = (Get-ChatqOwnFolder $f.FullName $d.Name ([string]$last.Cwd))
                    LimitUuid = $last.Uuid
                }
            }
            if ($Cache) { $Cache[$f.FullName] = @{ Sig = $sig; Row = $row } }
            if ($row) { $row }
        }
    }
    # what fell out of the window, or went, is forgotten
    if ($Cache) { foreach ($k in @($Cache.Keys)) { if (-not $seen[$k]) { $Cache.Remove($k) } } }
    return @($out | Sort-Object At -Descending)
}

#endregion

#region queue: the reset ask ------------------------------------------------------
# config autoContinue. ask, the default: once the limit is over, the overlay
# says how many chats it cut off and continues them if you say so. off: they
# are only marked magenta. on, chosen: each is continued by itself, a minute
# after the reset (src/auto-continue.ps1).
# Each cut-off is asked about once: an answer leaves a marker in data/auto,
# which the automatic mode reads too, so a cut-off answered here is never
# queued there - and one it queued is never asked about.

# The wait after a reset before the ask: a chat open in a VS Code panel may
# be continued by Claude Code itself meanwhile, one wait for all keeps it to
# one prompt, and a fresh usage figure is in by then.
$script:ChatqAskAfterMinutes = 5

function Get-ChatqAutoContinue {
    # 'on', 'ask' or 'off'. Only the word "on" is on: true, as the spec
    # once wrote the switch, reads as ask with anything else - missing or
    # unknown - so nothing written before the automatic mode existed turns
    # it on. $false and "false" are off. -Cfg: config.json already read.
    param($Cfg)
    if ($null -eq $Cfg) { $Cfg = Get-ChatqConfig }
    $v = Get-ChatField $Cfg 'autoContinue'
    if ($v -is [bool]) { if ($v) { return 'ask' } else { return 'off' } }
    $w = ([string]$v).Trim().ToLowerInvariant()
    if ($w -in 'off', 'false') { return 'off' }
    if ($w -eq 'on') { return 'on' }
    return 'ask'
}

function Get-ChatqAutoContinueCrash {
    # Whether the chats a VS Code restart cut off - a reload, a window
    # closed, a crash, out of memory - are continued by themselves
    # (Invoke-ChatqCrashContinue; the key is older than its reach):
    # config.json's top-level autoContinueCrash, a bool or the words on,
    # true, off, false. Missing or unknown is on, unless autoContinue is
    # off: Leave chosen for what is cut off is meant for these too.
    # -Cfg: as Get-ChatqAutoContinue's.
    param($Cfg)
    if ($null -eq $Cfg) { $Cfg = Get-ChatqConfig }
    $v = Get-ChatField $Cfg 'autoContinueCrash'
    if ($v -is [bool]) { return $v }
    $w = ([string]$v).Trim().ToLowerInvariant()
    if ($w -in 'on', 'true') { return $true }
    if ($w -in 'off', 'false') { return $false }
    return ((Get-ChatqAutoContinue $Cfg) -ne 'off')
}

# The usage reserve: part of the 5 h and the weekly window kept free for your
# own work. A queued job - yours or auto-continue's, bar one sent now - waits
# while a window is that much used. Percent only climbs inside a window, so a
# held window stays held until it resets (Get-ChatqReserveHold); the hold is
# one more time in Get-ChatqDueTime, as a lane's limit is. The figure is the
# overlay's (data/overlay.json header.usage): none usable, no hold.

function Get-ChatqReserve {
    # config.json's usage.reserve as @{ '5h' = n; week = n }, n the percent
    # kept free: only the windows named with a whole number 1 to 99; $null
    # when none is. -Cfg: config.json already read.
    param($Cfg)
    if ($null -eq $Cfg) { $Cfg = Get-ChatqConfig }
    $r = Get-ChatField (Get-ChatField $Cfg 'usage') 'reserve'
    if (-not $r) { return $null }
    $out = @{}
    foreach ($k in '5h', 'week') {
        $v = Get-ChatField $r $k
        if (($v -is [int] -or $v -is [long]) -and $v -ge 1 -and $v -le 99) { $out[$k] = [int]$v }
    }
    if ($out.Count) { return $out }
    return $null
}

function Read-ChatqOverlayUsage {
    # header.usage[] of data/overlay.json as the overlay wrote it; @() when
    # the file is missing or unreadable
    $s = Read-ChatqJson $script:ChatOverlayPath
    return @(@(Get-ChatField (Get-ChatField $s 'header') 'usage') | Where-Object { $_ })
}

function Get-ChatqUsageFigure {
    # The entry of header.usage[] (-Usage) for -Provider that can be relied
    # on, or $null: none for that provider, a stale one, one over 30 minutes
    # old, or one asked under another home than -JobHome (the lane's, empty
    # for the default one). The reserve's and a job for spare quota's
    # (Get-ChatqSpareHold) one rule. Pure.
    param($Usage, [string]$Provider, [string]$JobHome, [datetime]$Now)
    $e = @(@($Usage) | Where-Object { $_ -and [string](Get-ChatField $_ 'provider') -eq $Provider })[0]
    if (-not $e -or (Get-ChatField $e 'stale') -or -not (Get-ChatField $e 'at')) { return $null }
    $at = [System.DateTimeOffset]::FromUnixTimeMilliseconds([int64]$e.at).LocalDateTime
    if (($Now - $at).TotalMinutes -gt 30) { return $null }
    if ($JobHome) {
        $eh = [string](Get-ChatField $e 'home')
        if (-not $eh -or (Get-ChatqFolderKey $eh) -ne (Get-ChatqFolderKey $JobHome)) { return $null }
    }
    return $e
}

function Get-ChatqReserveHold {
    # Whether the reserve holds a job of -Provider (and -JobHome, when its
    # lane names one) back: $null, or @{ Until = a [datetime]; Why = 'keeps
    # 20% of 5h' }. -Usage: header.usage[] entries; -Reserve:
    # Get-ChatqReserve's. A window holds when its percent is at or past
    # 100 minus its reserve, until its reset and the minute limits wait after
    # it (watcher.ps1's 60 s); the latest of those, the first of two alike.
    # The minute holds with no state: a window is dropped only once its
    # reset + 60 s is past, so a pass at reset + 10 s still holds (the
    # percent is from before the reset and still reads high - that is the
    # minute to hold).
    # Only the '5h' and 'week' windows count - a model's own week limit holds
    # up no other model. No hold on a figure that is stale or over 30 minutes
    # old, one for no such provider, one asked under another home than the
    # lane's, or a window with no reset ahead (reset + 60 s not past). Pure.
    param($Usage, $Reserve, [string]$Provider, [string]$JobHome, [datetime]$Now)
    if (-not $Reserve) { return $null }
    $e = Get-ChatqUsageFigure $Usage $Provider $JobHome $Now
    if (-not $e) { return $null }
    $hold = $null
    foreach ($w in @(Get-ChatField $e 'windows')) {
        if (-not $w) { continue }
        $label = [string](Get-ChatField $w 'label')
        $n = if ($label -in '5h', 'week') { $Reserve[$label.ToLowerInvariant()] } else { $null }
        if (-not $n -or [double](Get-ChatField $w 'percent') -lt (100 - $n) -or -not (Get-ChatField $w 'resetsAt')) { continue }
        $rs = [System.DateTimeOffset]::FromUnixTimeMilliseconds([int64]$w.resetsAt).LocalDateTime
        if ($rs.AddSeconds(60) -le $Now) { continue }
        if (-not $hold -or $rs.AddSeconds(60) -gt $hold.Until) { $hold = @{ Until = $rs.AddSeconds(60); Why = "keeps $n% of $($label.ToLowerInvariant())" } }
    }
    return $hold
}

function Get-ChatqReserveHolds {
    # The hold of each lane of -Jobs: lane -> Get-ChatqReserveHold's answer,
    # none for a lane it does not hold. @{} with no reserve set, before the
    # overlay's file is read. The watch loop keeps it in $W.reserve once a
    # pass (Get-ChatqDueTime); Get-ChatqEta asks for itself.
    param([object[]]$Jobs, [datetime]$Now = (Get-Date))
    $holds = @{}
    $r = Get-ChatqReserve
    if (-not $r -or -not @($Jobs).Count) { return $holds }
    $usage = Read-ChatqOverlayUsage
    $seen = @{}
    foreach ($j in @($Jobs)) {
        $lane = Get-ChatqLane $j
        if ($seen.ContainsKey($lane)) { continue }
        $seen[$lane] = $true
        $h = Get-ChatqReserveHold -Usage $usage -Reserve $r -Provider ([string]$j.provider) -JobHome ([string]$j.home) -Now $Now
        if ($h) { $holds[$lane] = $h }
    }
    return $holds
}

# A checkpoint before the limit (chatq -Checkpoint 90): a turn the usage limit
# cuts off mid tool call often resumes badly, so once the 5 h or weekly window
# is that used, a chat at work is told - once per window - to write a short
# handoff note as a message of its own, and the continue sent after the reset
# quotes it. Claude only: the telling is a Claude Code hook (PostToolUse, the
# plugin chatq-ask's second hook - src/ask.ps1), and chatq installs hooks only
# through `claude plugin`; Codex has no such thing here. The note is a chat
# message, not a file: a Write outside the project asks for permission in the
# default and acceptEdits modes. The figure is the overlay's, as the
# reserve's is: none usable, no chat is told.
#
# data/checkpoint/gate is what keeps the hook cheap: one line, "<next look,
# epoch seconds> <key|->", read by a few lines of bash before any PowerShell
# starts (a PowerShell start costs about 2 s - too slow for every tool call).
# The key - "<5h|week>-<reset in minutes>" - names a window that is armed;
# told/<key>/<session id> marks a chat that was told in it.

function Get-ChatqCheckpoint {
    # config.json's usage.checkpoint: the percent of a usage window (50 to 99,
    # a whole number) at which a chat at work is asked for a handoff note;
    # $null when off, which it is by default. -Cfg: config.json already read.
    param($Cfg)
    if ($null -eq $Cfg) { $Cfg = Get-ChatqConfig }
    $v = Get-ChatField (Get-ChatField $Cfg 'usage') 'checkpoint'
    if (($v -is [int] -or $v -is [long]) -and $v -ge 50 -and $v -le 99) { return [int]$v }
    return $null
}

# Jobs for spare quota (chatq -WhenSpare): a job that runs only in the last N
# minutes of the Claude 5 h usage window while that window still has quota
# left (under the reserve, when one is set), so quota that would reset unused
# gets used. Until then it stays queued and waits - one more time in
# Get-ChatqDueTime, for the job, as the reserve's is for a lane. The figure
# is the reserve's, the overlay's (data/overlay.json header.usage): with none
# fresh the job waits and says why, and looks again every 5 minutes - it
# never runs blind. A figure whose 5 h window has no reset ahead is no open
# window, so the job waits for the next one to show. Claude only: Codex has
# its own limit, which this tool does not read here.

$script:ChatqSpareDefault = 30       # minutes, what -WhenSpare alone means
$script:ChatqSpareRecheck = 5        # minutes between looks for a figure or a window

function Get-ChatqSpareMinutes {
    # A job's whenSpare: a whole number of minutes 5 to 120, else $null - not
    # a job for spare quota (a fraction, text, 0 or a hand edit out of range
    # are none). -Job: a job record.
    param($Job)
    $v = Get-ChatField $Job 'whenSpare'
    if (($v -is [int] -or $v -is [long]) -and $v -ge 5 -and $v -le 120) { return [int]$v }
    return $null
}

function Resolve-ChatqWhenSpare {
    # chatq -WhenSpare [<minutes>]: the minutes, and -Target without them.
    # -WhenSpare is a switch - PowerShell has no option with an optional
    # value - so a number typed after it has been taken for a word of the
    # chat's title. -Line is the command as typed ($MyInvocation.Line) and
    # -Offset where it starts ($MyInvocation.OffsetInLine): the line is parsed,
    # the chatq command with a -WhenSpare in it found (the name or any
    # unambiguous start of it, as PowerShell binds it, so -WhenS too), and a
    # whole number right after the switch is the minutes - taken out of
    # -Target at the place it holds there, wherever in the title it stands.
    # -Parameters: chatq's parameter table (Get-Command chatq).Parameters,
    # which says which parameters take a value. A call that gives no minutes
    # is the default, 30; one whose line cannot be read (a splat, a wrapper)
    # has Note set and is the default too; a number that is there but cannot
    # be told from the title is Error - never a title with the minutes in it.
    # Returns @{ Minutes; Target; Error; Note }; Error also for minutes
    # outside 5 to 120. Pure.
    param([string[]]$Target, [string]$Line, [int]$Offset = 0, $Parameters)
    $words = @($Target | Where-Object { $_ -ne $null })
    $minutes = $script:ChatqSpareDefault
    $err = $null
    $note = $null
    if ($null -eq $Parameters) { $Parameters = (Get-Command chatq -CommandType Function).Parameters }
    $names = @($Parameters.Keys)
    # the parameter a typed name binds to: itself, else the one it starts
    $resolve = {
        param([string]$n)
        $hit = @($names | Where-Object { $_ -eq $n })
        if (-not $hit.Count) { $hit = @($names | Where-Object { $_.StartsWith($n, [System.StringComparison]::OrdinalIgnoreCase) }) }
        if ($hit.Count -eq 1) { return [string]$hit[0] }
        return $null
    }
    $cmds = @()
    if ($Line) {
        $tokens = $null; $perrs = $null
        $tree = [System.Management.Automation.Language.Parser]::ParseInput($Line, [ref]$tokens, [ref]$perrs)
        $cmds = @($tree.FindAll({ param($a) $a -is [System.Management.Automation.Language.CommandAst] }, $true) | Where-Object {
                @($_.CommandElements | Where-Object { $_ -is [System.Management.Automation.Language.CommandParameterAst] -and (& $resolve $_.ParameterName) -eq 'WhenSpare' }).Count })
        # more than one command on the line with the switch: the one that is
        # running starts where the shell says
        if ($cmds.Count -gt 1 -and $Offset -gt 0) { $cmds = @($cmds | Where-Object { $_.Extent.StartColumnNumber -eq $Offset }) }
    }
    if ($cmds.Count -ne 1) {
        if ($cmds.Count -gt 1) { $err = '-WhenSpare is on more than one command in this line - one chatq to a line, then' }
        else { $note = "-WhenSpare gave no minutes to read from this call - $($script:ChatqSpareDefault) used" }
        return @{ Minutes = $minutes; Target = $words; Error = $err; Note = $note }
    }
    $els = @($cmds[0].CommandElements)
    # the words of the title the line gives, counted ahead of the number and
    # after it; a word that is not a plain constant ($title, a call) counts
    # for sure only once the number is out of the way
    $ahead = 0; $aheadKnown = $true; $behind = 0; $behindKnown = $true
    $digits = $null
    for ($i = 1; $i -lt $els.Count; $i++) {
        $e = $els[$i]
        if ($e -is [System.Management.Automation.Language.CommandParameterAst]) {
            $p = & $resolve $e.ParameterName
            if (-not $p) { if ($digits) { $behindKnown = $false } else { $aheadKnown = $false }; continue }
            if ($p -eq 'WhenSpare' -and -not $digits) {
                $nx = if ($i + 1 -lt $els.Count) { $els[$i + 1] }
                if ($nx -is [System.Management.Automation.Language.ConstantExpressionAst]) {
                    $txt = if ($nx -is [System.Management.Automation.Language.StringConstantExpressionAst]) { $nx.Value } else { $nx.Extent.Text }
                    # [0-9], not \d: \d takes other scripts' digits, which [int] refuses
                    if ($txt -match '^[0-9]{1,6}$') { $digits = $txt; $i++; continue }
                }
                break
            }
            # a switch, or -Name:value, takes no word after it; any other does
            if ($null -eq $e.Argument -and -not $Parameters[$p].SwitchParameter) { $i++ }
            continue
        }
        $n = if ($e -is [System.Management.Automation.Language.ConstantExpressionAst]) { 1 }
        elseif ($e -is [System.Management.Automation.Language.ArrayLiteralAst] -and
            @($e.Elements | Where-Object { $_ -isnot [System.Management.Automation.Language.ConstantExpressionAst] }).Count -eq 0) { $e.Elements.Count }
        else { -1 }
        if ($digits) { if ($n -lt 0) { $behindKnown = $false } else { $behind += $n } }
        else { if ($n -lt 0) { $aheadKnown = $false } else { $ahead += $n } }
    }
    if ($digits) {
        $minutes = [int]$digits
        # its place is counted from the front, or - with nothing after it -
        # it is the last word; either way the word has to be the number
        $at = if ($aheadKnown -and $ahead -lt $words.Count -and $words[$ahead] -eq $digits) { $ahead }
        elseif ($behindKnown -and $behind -eq 0 -and $words.Count -and $words[-1] -eq $digits) { $words.Count - 1 }
        else { -1 }
        if ($at -ge 0) { $words = @(for ($i = 0; $i -lt $words.Count; $i++) { if ($i -ne $at) { $words[$i] } }) }
        else { $err = "-WhenSpare $digits - which word of the title it is cannot be told from this line; put -WhenSpare $digits after the title and the other options" }
    }
    if (-not $err -and ($minutes -lt 5 -or $minutes -gt 120)) { $err = "-WhenSpare takes 5 to 120 minutes ($($script:ChatqSpareDefault) when you give none)" }
    return @{ Minutes = $minutes; Target = $words; Error = $err; Note = $note }
}

# Deferred: DEFERRED.md "Spare quota for an Antigravity job"
function Get-ChatqSpareHold {
    # Whether -Job, a job for spare quota, waits: $null when it may run now,
    # else @{ Until; Kind; Soft }. Until is when to look again - the start of
    # its last minutes, the reset and a minute, or 5 minutes from now; Soft
    # is a look and no more (Kind no-figure or no-window): the job runs at no
    # such time, so it holds nothing awake. Kind:
    #   no-figure  no fresh usage figure (Get-ChatqUsageFigure) for the job
    #   no-window  a figure with no 5 h window whose reset is ahead
    #   full       the window is at or past 100 minus the reserve's 5h share:
    #              until its reset and a minute, as the reserve holds
    #   starts     quota is left, the last N minutes begin at Until
    # -Usage: header.usage[] entries; -Reserve: Get-ChatqReserve's. Pure.
    param($Usage, $Reserve, $Job, [datetime]$Now)
    $n = Get-ChatqSpareMinutes $Job
    $provider = [string](Get-ChatField $Job 'provider')
    if (-not $n -or $provider -ne 'claude') { return $null }
    $again = { param($kind) @{ Until = $Now.AddMinutes($script:ChatqSpareRecheck); Kind = $kind; Soft = $true } }
    $e = Get-ChatqUsageFigure $Usage $provider ([string](Get-ChatField $Job 'home')) $Now
    if (-not $e) { return (& $again 'no-figure') }
    $w = @(@(Get-ChatField $e 'windows') | Where-Object { $_ -and [string](Get-ChatField $_ 'label') -eq '5h' })[0]
    $rs = $null
    if ($w -and (Get-ChatField $w 'resetsAt')) { $rs = [System.DateTimeOffset]::FromUnixTimeMilliseconds([int64]$w.resetsAt).LocalDateTime }
    if (-not $rs -or $rs -le $Now) { return (& $again 'no-window') }
    $kept = if ($Reserve -and $Reserve['5h']) { [int]$Reserve['5h'] } else { 0 }
    if ([double](Get-ChatField $w 'percent') -ge (100 - $kept)) { return @{ Until = $rs.AddSeconds(60); Kind = 'full'; Soft = $false } }
    $start = $rs.AddMinutes(-$n)
    if ($start -gt $Now) { return @{ Until = $start; Kind = 'starts'; Soft = $false } }
    return $null
}

function Get-ChatqSpareHolds {
    # The hold of each of -Jobs that is for spare quota and waits: job id ->
    # Get-ChatqSpareHold's answer. @{} with none for spare quota, before the
    # config and the overlay's file are read. The watch loop keeps it in
    # $W.spare once a pass (Get-ChatqDueTime); Get-ChatqEta asks for itself.
    param([object[]]$Jobs, [datetime]$Now = (Get-Date))
    $holds = @{}
    $wanting = @(@($Jobs) | Where-Object { $_ -and (Get-ChatqSpareMinutes $_) })
    if (-not $wanting.Count) { return $holds }
    # a figure or a config that cannot be read is no figure: the job waits
    try {
        $r = Get-ChatqReserve
        $usage = Read-ChatqOverlayUsage
    }
    catch { $r = $null; $usage = @() }
    foreach ($j in $wanting) {
        $h = Get-ChatqSpareHold -Usage $usage -Reserve $r -Job $j -Now $Now
        if ($h) { $holds[[string]$j.id] = $h }
    }
    return $holds
}

function Get-ChatqCutKey {
    # The name of one cut-off: the chat and the limit record that stopped it,
    # so the same chat cut off again later is a new one. Old records have no
    # uuid; the time stands in. $null when it would not make a file name.
    param($Row)
    $id = [string](Get-ChatField $Row 'Id')
    if (-not $id) { return $null }
    $u = [string](Get-ChatField $Row 'LimitUuid')
    if ($u) { $k = "${id}_$u" }
    else {
        $at = Get-ChatField $Row 'At'
        if ($at -isnot [datetime]) { $at = ConvertTo-ChatqDate $at }
        if (-not $at) { return $null }
        $k = "${id}_$($at.ToUniversalTime().Ticks)"
    }
    if ($k -cnotmatch '^[0-9A-Za-z-]+_[0-9A-Za-z-]+$') { return $null }
    return $k
}

#endregion

#region job store -------------------------------------------------------------
# One JSON file per job plus the prompt as its own .md, so the prompt can be
# opened and edited in place - it is read again at send time.
# Ownership, so nothing needs a lock: the shell creates jobs, deletes ones not
# running, and flips failed/needs-input back to queued; every move out of
# queued is the watcher's. Cancelling a running job goes through a flag file.
# The one overlap: the watcher holds a queued job for seconds of checks, and
# the shell, the console or the phone may delete it meanwhile - so what the
# watcher writes after them goes -Existing, and a deleted job stays deleted.

function New-ChatqDir {
    param([string]$Path)
    if (-not (Test-Path -LiteralPath $Path)) { New-Item -ItemType Directory -Path $Path -Force | Out-Null }
}

function Open-ChatqLock {
    # A lock file opened with no sharing, or $null when it cannot be had in
    # 3 s of tries; each caller throws its own words for that. A wait of its
    # own length each time: two writers retrying in step would otherwise let
    # one of them take it every time.
    param([string]$Path)
    New-ChatqDir $script:ChatqData
    $h = $null
    $until = (Get-Date).AddSeconds(3)
    while (-not $h) {
        try { $h = [System.IO.File]::Open($Path, 'OpenOrCreate', 'ReadWrite', 'None') }
        catch {
            if ((Get-Date) -gt $until) { break }
            Start-Sleep -Milliseconds (Get-Random -Minimum 15 -Maximum 60)
        }
    }
    return $h
}

function Invoke-ChatCompile {
    <#
    A C# compile - Add-Type given a type's source - with its working files in
    data/tmp: csc writes them under TEMP as it runs, and nothing of this
    tool goes there. Each compile has a folder of its own there, taken away
    after it: the compiler leaves a folder in TEMP until the process exits,
    and a process killed never takes it away. One killed mid-compile
    leaves its folder in data/tmp, so a compile takes away any there a day
    old - none is in use that long, a compile taking a second. TEMP is put
    back after, as WPF and every process started later take theirs from
    this one. csc cannot work in a TEMP over 210 characters - it fails, and
    past 260 hangs - nor in one with a character this PC's code page
    lacks. A compile's folder past 200 characters or with such a
    character, or one that cannot be made, leaves the compile where it
    always was.
    #>
    param([scriptblock]$Compile)
    $was = $env:TMP, $env:TEMP
    $own = $null
    try {
        $name = [System.IO.Path]::GetFileNameWithoutExtension([System.IO.Path]::GetRandomFileName())
        $dir = [System.IO.Path]::GetFullPath((Join-Path (Join-Path $script:ChatqData 'tmp') $name))
        $ansi = [System.Text.Encoding]::Default
        if ($dir.Length -le 200 -and $ansi.GetString($ansi.GetBytes($dir)) -ceq $dir) {
            # looked for first: a caught throw still lands in the caller's $Error
            $tmp = [System.IO.Path]::GetDirectoryName($dir)
            foreach ($old in @(if ([System.IO.Directory]::Exists($tmp)) { try { [System.IO.Directory]::GetDirectories($tmp) } catch {} })) {
                try { if ([System.IO.Directory]::GetCreationTimeUtc($old) -lt [datetime]::UtcNow.AddDays(-1)) { [System.IO.Directory]::Delete($old, $true) } } catch {}
            }
            $null = [System.IO.Directory]::CreateDirectory($dir)
            $own = $dir
            $env:TMP = $own
            $env:TEMP = $own
        }
    }
    catch {}
    try { & $Compile }
    finally {
        if ($own) {
            $env:TMP = $was[0]
            $env:TEMP = $was[1]
            try { [System.IO.Directory]::Delete($own, $true) } catch {}
        }
    }
}

function Save-ChatqText {
    # UTF-8 without a BOM, written aside and swapped in, so a reader - the
    # watcher, the board preview - never sees half a file. -Private, for a
    # file that holds a key or a topic: off Windows the copy aside is made the
    # owner's alone before a byte goes in (fsx::save_private, chatq-core)
    param([string]$Path, [string]$Text, [switch]$Private)
    New-ChatqDir (Split-Path $Path -Parent)
    $tmp = "$Path.tmp"
    $enc = New-Object System.Text.UTF8Encoding $false
    for ($try = 1; $try -le 5; $try++) {
        try {
            if ($Private -and -not $script:ChatqIsWindows) {
                if (Test-Path -LiteralPath $tmp) { Remove-Item -LiteralPath $tmp -Force }
                [System.IO.File]::Create($tmp).Dispose()
                try { & chmod 600 $tmp } catch {}
            }
            [System.IO.File]::WriteAllText($tmp, $Text, $enc)
            # [NullString]::Value, not $null: PowerShell hands $null to a .NET
            # string parameter as "", and "" is not a legal backup path
            if (Test-Path -LiteralPath $Path) { [System.IO.File]::Replace($tmp, $Path, [NullString]::Value) }
            else { [System.IO.File]::Move($tmp, $Path) }
            return
        }
        catch {
            if ($try -eq 5) { throw }
            Start-Sleep -Milliseconds (100 * $try)
        }
    }
}

function Update-ChatqText {
    # Save-ChatqText over a file that must still be there: File.Replace
    # alone, never the Move, so a file deleted meanwhile stays deleted -
    # $false then, and the copy aside dropped. A reader holding it open is
    # waited out, as there.
    param([string]$Path, [string]$Text)
    $tmp = "$Path.tmp"
    $enc = New-Object System.Text.UTF8Encoding $false
    for ($try = 1; $try -le 5; $try++) {
        try {
            [System.IO.File]::WriteAllText($tmp, $Text, $enc)
            [System.IO.File]::Replace($tmp, $Path, [NullString]::Value)
            return $true
        }
        catch {
            if (-not (Test-Path -LiteralPath $Path)) { Remove-Item -LiteralPath $tmp -Force -EA SilentlyContinue; return $false }
            if ($try -eq 5) { throw }
            Start-Sleep -Milliseconds (100 * $try)
        }
    }
}

function Read-ChatqJson {
    param([string]$Path)
    for ($try = 1; $try -le 3; $try++) {
        try {
            if (-not (Test-Path -LiteralPath $Path)) { return $null }
            return (Get-Content -LiteralPath $Path -Raw -Encoding UTF8 | ConvertFrom-Json)
        }
        catch { Start-Sleep -Milliseconds 100 }
    }
    return $null
}

function Get-ChatqStamp {
    # UTC round-trip, so the strings sort in time order as they are
    (Get-Date).ToUniversalTime().ToString('o')
}

# The file each job object was read from, kept beside the job and not in it:
# a property on it would be written into the JSON. Weak, so a job let go is
# forgotten. Save-ChatqJob writes a job back there, not to <id>.json: a job
# in a file named otherwise, or sharing its id with a twin, would land in the
# wrong file.
$script:ChatqJobFile = New-Object 'System.Runtime.CompilerServices.ConditionalWeakTable[object,object]'

function Get-ChatqJobs {
    # Every file read and parsed each call, each job a new object: of some
    # 40 callers many change what they get, so a cache of parsed jobs would
    # have to hand out copies, and a copy costs what the parse does. 1.2 ms
    # a file in a trial - 24 ms at 20 jobs, 114 at 100 - and the overlay
    # reads it only as a job file changes.
    if (-not (Test-Path -LiteralPath $script:ChatqQueueDir)) { return @() }
    $jobs = foreach ($f in @(Get-ChildItem -LiteralPath $script:ChatqQueueDir -Filter *.json -File -EA SilentlyContinue)) {
        $j = Read-ChatqJson $f.FullName
        if ($j -and $j.id) { $script:ChatqJobFile.Add($j, $f.FullName); $j }
    }
    # The one queue order, which the watcher, the "sends" column, the list and
    # the board all walk: jobs put first (the latest -First ahead), then the
    # continues, then the rest - each oldest first, and by number where two
    # were made within the clock's tick. A continue picks up work the limit
    # cut off, so it never waits behind prompts queued for other chats; the
    # chats Continue all names keep the order it named them in. The continue
    # of a chat a window's restart cut off (rule restart) is a prompt - it
    # says what the restart took (Get-ChatqRestartPrompt) - and goes with
    # the continues all the same. A lane that is waiting is skipped as a
    # whole, so "first" means the front of its own lane.
    # Dates, not strings: pwsh 7 reads the stamps back as [datetime], whose
    # string form does not sort in time order.
    $zero = [datetime]::MinValue
    return @($jobs | Sort-Object @{ Expression = { if ($_.PSObject.Properties['first'] -and $_.first) { 0 } elseif ($_.kind -eq 'continue' -or [string](Get-ChatField $_ 'rule') -eq 'restart') { 1 } else { 2 } } },
        @{ Expression = { $d = if ($_.PSObject.Properties['first']) { ConvertTo-ChatqDate $_.first } else { $null }; if ($d) { $d } else { $zero } }; Descending = $true },
        @{ Expression = { $d = ConvertTo-ChatqDate $_.createdAt; if ($d) { $d } else { $zero } } },
        @{ Expression = { [int]$_.seq } })
}

function Get-ChatqJobPath {
    # the file the job was read from; a job made here, or copied, has none
    # yet and gets <id>.json
    param($Job)
    $path = $null
    $null = $script:ChatqJobFile.TryGetValue($Job, [ref]$path)
    if ($path) { return [string]$path }
    return (Join-Path $script:ChatqQueueDir "$($Job.id).json")
}

function Get-ChatqJobsById {
    # Every job holding this id, read now, each with its file recorded: one
    # is the job; none, it is gone; more, a file was copied by hand and the
    # id finds no one job (Test-ChatqJobFound) - the commands that edit or
    # remove one by id refuse then, as the watcher leaves it queued.
    param([string]$Id)
    return @(Get-ChatqJobs | Where-Object { [string]$_.id -eq $Id })
}

function Save-ChatqJob {
    # -Existing: only over its file, never making it again - for a copy
    # read before seconds of checks, whose job may have been removed
    # meanwhile. Returns whether it saved, then only.
    param($Job, [switch]$Existing)
    $path = Get-ChatqJobPath $Job
    if ($Existing) { return (Update-ChatqText $path ($Job | ConvertTo-Json -Depth 8)) }
    Save-ChatqJson $path $Job
}

function Save-ChatqJson {
    param([string]$Path, $Object, [switch]$Private)
    Save-ChatqText $Path ($Object | ConvertTo-Json -Depth 8) -Private:$Private
}

function Add-ChatqLogLine {
    # One stamped line onto data/logs/<Name>, the file rolled to <Name>.1
    # past 1 MB; UTF-8 without a BOM. No try of its own: each log's writer
    # keeps its catch, and whatever it does after the write.
    param([string]$Name, [string]$Line)
    New-ChatqDir $script:ChatqLogDir
    $p = Join-Path $script:ChatqLogDir $Name
    if ((Test-Path -LiteralPath $p) -and (Get-Item -LiteralPath $p).Length -gt 1MB) { Move-Item -LiteralPath $p -Destination "$p.1" -Force }
    [System.IO.File]::AppendAllText($p, "$((Get-Date).ToString('o'))  $Line`n", (New-Object System.Text.UTF8Encoding $false))
}

function Write-ChatqJobLog {
    # Every move a job makes, in one file that outlives it. A job's own history
    # goes with its file, so a chatqrm used to leave no trace at all - where a
    # job went could only be guessed from the watcher logging an empty queue.
    # Best effort: the watcher and a shell both append, and a line lost to a
    # collision is better than either of them stopping over a diary.
    param([string]$Text)
    try {
        Add-ChatqLogLine 'jobs.log' $Text
    }
    catch {}
}

function Set-ChatqJobState {
    # -Existing: as Save-ChatqJob's - a job removed meanwhile is left gone,
    # and the diary says nothing of it; returns whether it moved, then only
    param($Job, [string]$State, [string]$Why, [switch]$Existing)
    $Job.state = $State
    $Job.history = @(@($Job.history) + [pscustomobject]@{ at = (Get-ChatqStamp); state = $State; why = $Why })
    if ($Existing) { if (-not (Save-ChatqJob $Job -Existing)) { return $false } }
    else { Save-ChatqJob $Job }
    Write-ChatqJobLog "#$($Job.seq) $State$(if ($Why) { " - $Why" }) $($script:ChatqDot) $($Job.title)"
    if ($Existing) { return $true }
}

function Find-ChatqJob {
    # by the #n shown in lists, or by (a prefix of) the id. A job queued for
    # the same chat in the same second is that id with -2 after it, so a
    # whole id is only ever that job: once it is gone, a prefix match would
    # hand back its sibling, and a skip or a recheck would act on the wrong
    # job. -Exact is for callers that hold a stored id; a ref shaped like a
    # whole id (20260927-101500-ab12, -2 after it or not) is taken exactly
    # too. Prefixes are for what a user types.
    param([string]$Ref, [object[]]$Jobs, [switch]$Exact)
    if (-not $Jobs) { $Jobs = @(Get-ChatqJobs) }
    $r = $Ref.Trim().TrimStart('#')
    if (-not $r) { return $null }
    # a number is reused once nothing is open (New-ChatqSeq): the open job
    # holding it wins over a done one, then the newest
    if (-not $Exact -and $r -match '^\d+$') {
        return @($Jobs | Where-Object { [int]$_.seq -eq [int]$r } |
            Sort-Object @{ Expression = { $_.state -in 'queued', 'running', 'needs-input', 'failed' }; Descending = $true }, @{ Expression = { [string]$_.id }; Descending = $true }) | Select-Object -First 1
    }
    # not $exact: names ignore case, and -Exact is a switch
    $whole = @($Jobs | Where-Object { [string]$_.id -eq $r })
    if ($whole.Count -eq 1) { return $whole[0] }
    if ($Exact -or $r -match '^\d{8}-\d{6}-[0-9A-Za-z]{4}(-\d+)?$') { return $null }
    $hit = @($Jobs | Where-Object { $_.id -like "$r*" })
    if ($hit.Count -eq 1) { return $hit[0] }
    return $null
}

function Get-ChatqPromptPath {
    param($Job)
    Join-Path $script:ChatqQueueDir $Job.promptFile
}

function Read-ChatqPrompt {
    # the file as it is now - edits made after queueing count
    param($Job)
    $p = Get-ChatqPromptPath $Job
    # a file, not there or not one: a job naming no promptFile names the
    # queue folder itself, and reading that threw - no board for any job
    if (-not (Test-Path -LiteralPath $p -PathType Leaf)) { return $null }
    $t = [System.IO.File]::ReadAllText($p, [System.Text.Encoding]::UTF8)
    return (Remove-ChatqPromptHeader $t)
}

function Remove-ChatqPromptHeader {
    param([string]$Text)
    if (-not $Text) { return '' }
    $t = $Text.TrimStart([char]0xFEFF)
    $t = [regex]::Replace($t, '^\s*<!--\s*chatq:.*?-->', '', [System.Text.RegularExpressions.RegexOptions]::Singleline)
    return $t.Trim()
}

function Get-ChatqSafeName {
    # the prompt file is named after the chat, so the editor tab says which chat
    # it is for. % ^ & ! are legal in a filename but code.cmd hands the path
    # through cmd.exe, which would expand or eat them.
    param([string]$Text)
    $t = ($Text -replace '[\\/:*?"<>|%^&!\x00-\x1f]', '_' -replace '\s+', ' ').Trim()
    if ($t.Length -gt 50) { $t = $t.Substring(0, 50) }
    return $t.TrimEnd('.', ' ')
}

#endregion

#region attachments -----------------------------------------------------------
# A job's files live in data/queue/<job id>/, copied there when it is queued:
# the original may move or change in the hours before the job sends, and by
# then the clipboard holds whatever was copied last. What is in that folder
# when the job sends is what goes - delete a file there to drop it.
# A link in the prompt is an attachment only when it points into data/queue/,
# where VS Code saves an image pasted into the prompt tab. A link to any other
# file names that file where it is, for the chat to open or change there.
# Neither CLI needs more than a path for most of it. Claude Code opens an
# image with its own Read tool and sees the picture, and reads text and PDF the
# same way - named in the prompt, from outside the project, in the strictest
# unattended mode (spike S18). Codex also takes images properly, with -i.

$script:ChatqImageExt = @('.png', '.jpg', '.jpeg', '.gif', '.webp')

function Get-ChatqAttachDir {
    param($Job)
    Join-Path $script:ChatqQueueDir $Job.id
}

function Get-ChatqAttachments {
    # in the order they were added: a copy is created when it is made, whatever
    # time its original says
    param($Job)
    $d = Get-ChatqAttachDir $Job
    if (-not (Test-Path -LiteralPath $d)) { return @() }
    return @(Get-ChildItem -LiteralPath $d -File -EA SilentlyContinue | Sort-Object CreationTimeUtc, Name)
}

function Add-ChatqAttachment {
    # One file in, under a name nothing else in the folder has, with no space
    # in it: a markdown link breaks on one. Moved rather than copied when asked
    # - a file VS Code saved beside the prompt belongs to nobody else.
    param([string]$Dir, [string]$Source, [switch]$Move)
    New-ChatqDir $Dir
    $name = ([System.IO.Path]::GetFileName($Source)) -replace '[^\w.\-]+', '-'
    if (-not $name.Trim('.', '-')) { $name = 'file' }
    $base = [System.IO.Path]::GetFileNameWithoutExtension($name)
    $ext = [System.IO.Path]::GetExtension($name)
    $dest = Join-Path $Dir $name
    for ($n = 2; Test-Path -LiteralPath $dest; $n++) { $dest = Join-Path $Dir "$base-$n$ext" }
    # Stop, so a file gone or locked since it was checked throws: both cmdlets
    # otherwise only print their error, and the job would go without the file
    if ($Move) { Move-Item -LiteralPath $Source -Destination $dest -ErrorAction Stop }
    else { Copy-Item -LiteralPath $Source -Destination $dest -ErrorAction Stop }
    # a copy keeps its original's times, and the order goes by when it came in
    $f = Get-Item -LiteralPath $dest -ErrorAction Stop
    try { $f.CreationTimeUtc = [datetime]::UtcNow } catch {}
    return $f
}

function Add-ChatqAttachmentBytes {
    param([string]$Dir, [string]$Name, [byte[]]$Bytes)
    New-ChatqDir $Dir
    $base = [System.IO.Path]::GetFileNameWithoutExtension($Name)
    $ext = [System.IO.Path]::GetExtension($Name)
    $dest = Join-Path $Dir $Name
    for ($n = 2; Test-Path -LiteralPath $dest; $n++) { $dest = Join-Path $Dir "$base-$n$ext" }
    [System.IO.File]::WriteAllBytes($dest, $Bytes)
    return (Get-Item -LiteralPath $dest)
}

function Get-ChatqUnixReadings {
    # Every path a link may mean where paths start with /, for the stray sweep
    # alone, which keeps each file one of them opens: a path or a file: link as
    # written and percent-decoded, each with and without its ? or # tail. A
    # relative one is left for the caller to join. Nothing for another URL.
    # Throws on a file: link that names no path of this computer.
    # (unix_readings, attachsync.rs)
    param([string]$Target)
    $url = $Target -match '^file:'
    if ($url) {
        if ($Target -notmatch '^file:(//(localhost)?(?=/)|(?=/(?!/)))') { throw "a file: link that cannot be read: $Target" }
        $path = $Target.Substring($Matches[0].Length)
    }
    elseif (-not $Target -or $Target -match '^[a-zA-Z][\w+.-]*:') { return }
    else { $path = $Target }
    $all = @($path)
    $bare = ($path -split '[?#]', 2)[0]
    if ($bare) { $all += $bare }
    return @($all + @($all | ForEach-Object { [uri]::UnescapeDataString($_) }) | Select-Object -Unique)
}

function Get-ChatqPromptLinks {
    # The files a prompt links to inside data/queue/ - ![alt](path) or
    # [text](path), relative to the prompt file, which is what VS Code writes
    # when an image is pasted, or a media file dropped, into the prompt tab.
    # Nothing outside is even looked at. A link to a project file names it
    # where it is: copied, the chat would read and edit a snapshot instead.
    # ../config.json would reach chatq's own data, and testing a \\host path
    # opens an SMB connection to that host.
    # Every occurrence, with where its target sits in the text, so a rewrite
    # touches that link and no other - a plain replace of "(image.png" would
    # also rewrite "(image.png.bak)".
    # -Keep, the sweep's: off Windows every reading of a link, so it keeps more
    # than is ever brought in.
    param([string]$Text, [switch]$Keep)
    if (-not $Text) { return @() }
    $queue = [System.IO.Path]::GetFullPath($script:ChatqQueueDir).TrimEnd('\', '/') + [System.IO.Path]::DirectorySeparatorChar
    # one level of parentheses inside a target: shot(1).png is a name
    $rx = '!?\[[^\]\r\n]*\]\(\s*(<[^>\r\n]+>|(?:[^()\s]|\([^()\s]*\))+)(?:\s+"[^"\r\n]*")?\s*\)'
    $unix = $Keep -and [System.IO.Path]::DirectorySeparatorChar -eq '/'
    return @(foreach ($m in [regex]::Matches($Text, $rx)) {
            $g = $m.Groups[1]
            $p = $g.Value.Trim('<', '>').Trim()
            $cands = @(if ($unix) { Get-ChatqUnixReadings $p | ForEach-Object { if ($_.StartsWith('/')) { $_ } else { Join-Path $script:ChatqQueueDir $_ } } })
            if ($cands.Count) { }
            elseif ($p -match '^[a-zA-Z]:[\\/]') { $cand = $p }                             # a drive path
            elseif ($p -match '^/(?!/)' -and [System.IO.Path]::DirectorySeparatorChar -eq '/') { $cand = $p }   # a full path, off Windows
            elseif ($p -match '^[a-zA-Z][\w+.-]*:' -or $p -match '^[\\/]{2}') { continue }   # a URL, file: too, or a share
            else { $cand = Join-Path $script:ChatqQueueDir ([uri]::UnescapeDataString($p)) }
            if (-not $cands.Count) { $cands = @($cand) }
            # decided on the string alone, before anything touches a disk; an
            # anchor like #top simply names no file in there
            foreach ($c in $cands) {
                $full = try { [System.IO.Path]::GetFullPath($c) } catch { continue }
                if (-not $full.StartsWith($queue, [StringComparison]::OrdinalIgnoreCase)) { continue }
                if (-not (Test-Path -LiteralPath $full -PathType Leaf)) { continue }
                [pscustomobject]@{ Index = $g.Index; Length = $g.Length; Path = $full }
            }
        })
}

function Sync-ChatqAttachments {
    # Bring the files the prompt links to in data/queue/ into the job's own
    # folder, and point each link there. A pasted image belongs to nobody, so
    # it moves - out of a folder VS Code made for it too, which then goes if
    # empty. One in another job's folder is that job's, and is copied. Run when
    # the job is queued and again just before it sends, so an image pasted into
    # a prompt reopened with chatq <n> counts. Returns the files it could not
    # bring in.
    param($Job)
    $pp = Get-ChatqPromptPath $Job
    if (-not (Test-Path -LiteralPath $pp -PathType Leaf)) { return @() }
    $text = [System.IO.File]::ReadAllText($pp, [System.Text.Encoding]::UTF8)
    $dir = [System.IO.Path]::GetFullPath((Get-ChatqAttachDir $Job))
    $queue = [System.IO.Path]::GetFullPath($script:ChatqQueueDir).TrimEnd('\', '/')
    # read once, before anything moves - a moved file is no longer where its
    # link says, and would drop out of a second reading
    $links = @(Get-ChatqPromptLinks $text)
    $new = @{}
    $failed = [System.Collections.Generic.List[string]]::new()
    foreach ($l in $links) {
        # one copy per file, however many times the prompt links it
        $key = $l.Path.ToLowerInvariant()
        if ($new.ContainsKey($key)) { continue }
        # already the job's own
        if ($l.Path.StartsWith($dir + [System.IO.Path]::DirectorySeparatorChar, [StringComparison]::OrdinalIgnoreCase)) { continue }
        $rel = $l.Path.Substring($queue.Length + 1)
        $top = ($rel -split '[\\/]', 2)[0]
        $atRoot = $rel -notmatch '[\\/]'
        # never the queue's own files - a job, its prompt, a cancel
        if ($atRoot -and [System.IO.Path]::GetExtension($rel) -in '.md', '.json', '.cancel') { continue }
        $otherJob = -not $atRoot -and (Test-Path -LiteralPath (Join-Path $script:ChatqQueueDir "$top.json"))
        $f = try { Add-ChatqAttachment $dir $l.Path -Move:(-not $otherJob) } catch { $failed.Add($l.Path); $null }
        if (-not $f) { continue }
        $new[$key] = "$($Job.id)/$($f.Name)"
        if (-not $atRoot -and -not $otherJob) {
            $from = Split-Path -Parent $l.Path
            if (-not @(Get-ChildItem -LiteralPath $from -Force -EA SilentlyContinue).Count) { Remove-Item -LiteralPath $from -Force -EA SilentlyContinue }
        }
    }
    if ($new.Count) {
        # from the end backwards, so each rewrite leaves the earlier positions true
        $sb = [System.Text.StringBuilder]::new($text)
        foreach ($l in @($links | Sort-Object Index -Descending)) {
            $to = $new[$l.Path.ToLowerInvariant()]
            if ($to) { [void]$sb.Remove($l.Index, $l.Length).Insert($l.Index, $to) }
        }
        Save-ChatqText $pp $sb.ToString()
    }
    return @($failed)
}

# How old a file in data/queue/ that no prompt links to must be before the
# sweep takes it (Clear-ChatqStrayFiles)
$script:ChatqStrayHours = 24

function Format-ChatqAttachSummary {
    param([object[]]$Files)
    $n = @($Files).Count
    if (-not $n) { return '' }
    $bytes = ($Files | Measure-Object -Property Length -Sum).Sum
    $mb = if ($bytes -ge 1MB) { '{0:N1} MB' -f ($bytes / 1MB) } else { '{0:N0} KB' -f [Math]::Max(1, $bytes / 1KB) }
    $names = ($Files | Select-Object -First 4 | ForEach-Object { $_.Name }) -join ', '
    if ($n -gt 4) { $names += ", +$($n - 4) more" }
    return "$n file$(if ($n -ne 1) { 's' }) ($mb): $names"
}

function Save-ChatqAttachSources {
    # Into the job's folder; throws when one cannot be copied, having taken
    # back what this call copied - and only that: adding to a queued job, the
    # folder already holds files of its own. -Move: the files are the
    # console's own staged copies, so they move in, and move back on a
    # failure. Images: more than one pasted image, as @{ Name; Bytes }.
    param([string]$Dir, $Got, [switch]$Move)
    $added = [System.Collections.Generic.List[object]]::new()
    try {
        foreach ($s in @($Got.Files)) { if ($s) { $added.Add(@{ To = (Add-ChatqAttachment $Dir $s -Move:$Move).FullName; From = $(if ($Move) { $s }) }) } }
        if ($Got.Image) { $added.Add(@{ To = (Add-ChatqAttachmentBytes $Dir 'clip.png' $Got.Image).FullName }) }
        $more = if ($Got -is [hashtable]) { $Got['Images'] } elseif ($Got.PSObject.Properties['Images']) { $Got.Images } else { $null }
        foreach ($im in @($more)) { if ($im) { $added.Add(@{ To = (Add-ChatqAttachmentBytes $Dir ([string]$im.Name) ([byte[]]$im.Bytes)).FullName }) } }
        return @($added | ForEach-Object { $_.To })
    }
    catch {
        foreach ($a in $added) {
            if ($a.From) { Move-Item -LiteralPath $a.To -Destination $a.From -Force -EA SilentlyContinue }
            else { Remove-Item -LiteralPath $a.To -Force -EA SilentlyContinue }
        }
        if (-not @(Get-ChildItem -LiteralPath $Dir -Force -EA SilentlyContinue).Count) { Remove-Item -LiteralPath $Dir -Force -EA SilentlyContinue }
        throw
    }
}

#endregion

#region external CLIs ---------------------------------------------------------

# Set in every shell a live Claude chat spawns (its Bash tool, a VS Code
# terminal it opened), and so in a watcher one of those started. A child that
# inherits them believes it is part of that session - its messaging socket, its
# session id, its effort - so none of them survive into a run. Some are the
# VS Code extension's own settings for its chats: MCP_CONNECTION_NONBLOCKING
# and CLAUDE_CODE_ENABLE_TASKS, and from Claude Code 2.1.284 the SDK's
# CLAUDE_CODE_SDK_READS_SESSION_STATE (extra stream lines for an SDK host). The
# API keys go too: with one set, claude -p bills the API instead of the
# subscription whose reset this whole tool is waiting for.
$script:ChatqEnvDrop = @(
    'CLAUDECODE', 'CLAUDE_PID', 'CLAUDE_EFFORT', 'CLAUDE_AGENT_SDK_VERSION',
    'CLAUDE_CODE_ENTRYPOINT', 'CLAUDE_CODE_EXECPATH', 'CLAUDE_CODE_SESSION_ID',
    'CLAUDE_CODE_SESSION_ATTENDED', 'CLAUDE_CODE_CHILD_SESSION', 'CLAUDE_CODE_SSE_PORT',
    'CLAUDE_CODE_MESSAGING_SOCKET', 'CLAUDE_CODE_MESSAGING_TOKEN',
    'CLAUDE_CODE_ENABLE_SDK_FILE_CHECKPOINTING', 'CLAUDE_CODE_ENABLE_TASKS',
    'CLAUDE_CODE_SDK_READS_SESSION_STATE', 'MCP_CONNECTION_NONBLOCKING',
    'ANTHROPIC_API_KEY', 'ANTHROPIC_AUTH_TOKEN', 'OPENAI_API_KEY', 'CODEX_API_KEY'
)
$script:ChatqClaudeMin = '2.1.259'   # --permission-prompts none
# The first codex-cli whose app-server is taken to answer what the later
# Codex work needs - thread/list, turn/start, account/rateLimits/read. Only
# 0.159.2's schema was read, so this floor is a guess a spike has to pin
# (FUTURE_WORK, "The Codex app-server floor is a guess"). Start-ChatqCodexRpc
# gates on it: an older codex is never started, so the limit check falls
# back to its codex exec turn and the overlay keeps the rollout's figure -
# raising it turns both off for whatever falls below.
$script:ChatqCodexAppServerMin = '0.159.0'

function Find-ChatqExe {
    # Not cached: VS Code deletes the old extension folder when it updates, so a
    # path found at queue time can be gone by the time the limit resets.
    param([string]$Provider)
    $pick = Get-ChatqExePick $Provider
    if ($pick) { return $pick.Path }
    return $null
}

function Get-ChatqExePick {
    <#
    The claude, codex, agy or copilot chatq runs, and where it was found:
    {Path, From}, From one of CHATQ_CLAUDE / CHATQ_CODEX / CHATQ_ANTIGRAVITY /
    CHATQ_COPILOTCLI (the override; copilot has that or PATH, nothing else),
    'PATH', 'local' (Claude Code's own installer, or agy's own folder) or
    'bundled' (an editor extension's copy), tried in that order. $null when
    there is none. Find-ChatqExe is this, path only; the doctor lines
    (Get-ChatqCliReport) need to know which.
    agy is the override, then ~/.gemini/bin/agy.exe - no PATH lookup, and
    never the extension's own copy, which drives the sidebar's hub store
    rather than the CLI's. Any other provider has no CLI: $null, never the
    claude that this once fell to - a job of a provider chatq cannot run
    must fail as "no <provider> CLI found", not run claude.
    #>
    param([string]$Provider)
    $row = if ($Provider) { $script:ChatProviders[$Provider] }
    $name = Get-ChatField $row 'Exe'
    if (-not $name) { return $null }
    $override = [Environment]::GetEnvironmentVariable($row.ExeEnv)
    if ($override) { return [pscustomobject]@{ Path = $override; From = $row.ExeEnv } }
    $exe = if ($script:ChatqIsWindows) { "$name.exe" } else { $name }
    if ($Provider -eq 'antigravity') {
        $own = Join-Path (Join-Path (Join-Path $HOME '.gemini') 'bin') $exe
        if (Test-Path -LiteralPath $own) { return [pscustomobject]@{ Path = $own; From = 'local' } }
        return $null
    }
    $local = @((Join-Path (Join-Path (Join-Path $HOME '.local') 'bin') $exe),
        (Join-Path (Join-Path $script:ChatClaudeHome 'local') $exe))
    # VS Code's Copilot Chat puts a copilot of its own on PATH, in a folder
    # named copilot-shim: a launcher that asks to install, not the CLI
    $cmd = Get-Command $name -CommandType Application -All -EA SilentlyContinue |
        Where-Object { $Provider -ne 'copilotcli' -or $_.Source -notmatch '[\\/]copilot-shim[\\/]' } | Select-Object -First 1
    if ($cmd) {
        # Claude Code's own installer puts its folder on PATH: that copy is
        # 'local' however it was found - off PATH, it would still be the one
        # picked, so there is no extension's copy to send anyone to
        $isLocal = $name -eq 'claude' -and @($local | Where-Object { [string]::Equals($_, $cmd.Source, [StringComparison]::OrdinalIgnoreCase) }).Count
        return [pscustomobject]@{ Path = $cmd.Source; From = $(if ($isLocal) { 'local' } else { 'PATH' }) }
    }
    foreach ($p in $local) {
        if ($name -eq 'claude' -and (Test-Path -LiteralPath $p)) { return [pscustomobject]@{ Path = $p; From = 'local' } }
    }
    $b = Find-ChatqBundledExe $name
    if ($b) { return [pscustomobject]@{ Path = $b; From = 'bundled' } }
    return $null
}

function Find-ChatqBundledExe {
    # Both VS Code extensions ship their own copy and put none on PATH - on a
    # machine that only ever used the panel this is the only one there is.
    # The newest extension folder's, across VS Code and its forks; $null if
    # there is none. agy's extension copy is never taken (Get-ChatqExePick).
    param([string]$Provider)
    if ($Provider -notin 'claude', 'codex') { return $null }
    $name = if ($Provider -eq 'codex') { 'codex' } else { 'claude' }
    $exe = if ($script:ChatqIsWindows) { "$name.exe" } else { $name }
    $homeDir = if ($script:ChatqExtHomeSeam) { $script:ChatqExtHomeSeam } else { $HOME }
    $pattern = if ($name -eq 'claude') { 'anthropic.claude-code-*' } else { 'openai.chatgpt-*' }
    $best = $null; $bestVer = $null
    foreach ($root in '.vscode', '.vscode-insiders', '.cursor', '.windsurf') {
        $ext = Join-Path (Join-Path $homeDir $root) 'extensions'
        if (-not (Test-Path -LiteralPath $ext)) { continue }
        foreach ($d in @(Get-ChildItem -LiteralPath $ext -Directory -Filter $pattern -EA SilentlyContinue)) {
            if ($d.Name -notmatch '-(\d+(?:\.\d+){1,3})(?:-|$)') { continue }
            $ver = $null
            if (-not [version]::TryParse($Matches[1], [ref]$ver)) { continue }
            $bin = if ($name -eq 'claude') {
                Join-Path (Join-Path (Join-Path $d.FullName 'resources') 'native-binary') $exe
            }
            else {
                $b = Join-Path $d.FullName 'bin'
                if (Test-Path -LiteralPath $b) {
                    Get-ChildItem -LiteralPath $b -Recurse -Filter $exe -File -EA SilentlyContinue |
                        Select-Object -First 1 -ExpandProperty FullName
                }
            }
            if ($bin -and (Test-Path -LiteralPath $bin) -and (-not $bestVer -or $ver -gt $bestVer)) {
                $best = $bin; $bestVer = $ver
            }
        }
    }
    return $best
}

function Get-ChatqCliVersion {
    # Cached by path for the process's life. -Fresh asks again: an upgrade in
    # place - npm's, which keeps the path - is otherwise never seen.
    param([string]$Exe, [switch]$Fresh)
    if (-not $Exe) { return $null }
    if (-not $script:ChatqCliVersions) { $script:ChatqCliVersions = @{} }
    if (-not $Fresh -and $script:ChatqCliVersions.ContainsKey($Exe)) { return $script:ChatqCliVersions[$Exe] }
    $v = $null
    try {
        $out = (& $Exe --version 2>$null | Select-Object -First 1)
        if ("$out" -match '(\d+\.\d+\.\d+)') { $v = $Matches[1] }
    }
    catch {}
    $script:ChatqCliVersions[$Exe] = $v
    return $v
}

function Get-ChatqCliReport {
    <#
    The doctor's view of one CLI: which claude, codex or agy chatq runs, its
    version, where it was found, and a warning when that is stale. A
    codex installed by npm and left on PATH wins over the one the VS Code
    extension keeps current, so every job would run on whatever the old
    one supports - with nothing to say so. Only a PATH pick is compared with
    the extension's copy: CHATQ_CODEX / CHATQ_CLAUDE is a choice made on
    purpose, and the extension's own needs no comparing. A version either
    side will not give is no warning.
    {Provider, Path, From, Where, Version, Bundled, BundledVersion, Older,
    Say, Warn} - Where is From in words, Say the one line chatinstall prints.
    Path $null when there is no CLI. agy is said by where it was found and
    never compared: it has no extension copy chatq would run instead.
    #>
    param([string]$Provider)
    $name = if ($Provider -in 'codex', 'antigravity', 'copilotcli') { $Provider } else { 'claude' }
    $r = [pscustomobject]@{ Provider = $name; Path = $null; From = $null; Where = $null; Version = $null
        Bundled = $null; BundledVersion = $null; Older = $false; Say = $null; Warn = $null
    }
    $pick = Get-ChatqExePick $name
    if (-not $pick) { return $r }
    $r.Path = $pick.Path
    $r.From = $pick.From
    $r.Version = Get-ChatqCliVersion $pick.Path
    $r.Where = switch ($pick.From) {
        'PATH' { 'on PATH' }
        'bundled' { "the VS Code extension's copy" }
        'local' { if ($name -eq 'antigravity') { "agy's own install" } else { "Claude Code's own install" } }
        default { "from $($pick.From)" }
    }
    $r.Say = "$(if ($name -eq 'antigravity') { 'agy' } elseif ($name -eq 'copilotcli') { 'copilot' } else { $name }) $(if ($r.Version) { $r.Version } else { '(version unknown)' }) - $($r.Where)"
    if ($pick.From -ne 'PATH' -or $name -in 'antigravity', 'copilotcli') { return $r }
    $b = Find-ChatqBundledExe $name
    # PATH can lead into the extension's own folder: then it is the same one
    if (-not $b -or [string]::Equals($b, $pick.Path, [StringComparison]::OrdinalIgnoreCase)) { return $r }
    $r.Bundled = $b
    $r.BundledVersion = Get-ChatqCliVersion $b
    if ($r.Version -and $r.BundledVersion -and (Compare-ChatVersion $r.Version $r.BundledVersion) -eq -1) {
        $r.Older = $true
        $r.Warn = "the $name on PATH ($($r.Version)) is older than the VS Code extension's ($($r.BundledVersion)), and chatq runs the one on PATH - update it, or remove it to use the extension's"
    }
    return $r
}

function Test-ChatqCmdExe {
    # an executable Windows runs through cmd.exe: a .cmd or .bat - npm's
    # claude.cmd and codex.cmd among them. Pure.
    param([string]$Exe)
    return [bool]($Exe -match '\.(cmd|bat)$')
}

function Get-ChatqCmdArgRefusal {
    <#
    Why -ArgList cannot go to -Exe on a command line, or $null. Only a .cmd
    or .bat is refused anything: cmd.exe reads its line again, and a " or a
    %NAME% has no escape there at all - a quote ends the argument and hands
    what follows, an & and all, to cmd as a command of its own, and %NAME%
    is replaced by that variable, inside quotes too, whenever one of that
    name is set. A lone %, with no second one after it, is left as it is,
    so a folder named "100%" still goes. A line break ends the command.
    Everything else cmd would take as its own, & | < > ^ ( ), is quoted
    instead (ConvertTo-ChatqArgLine). Pure.
    #>
    param([string]$Exe, [string[]]$ArgList)
    if (-not (Test-ChatqCmdExe $Exe)) { return $null }
    foreach ($a in @($ArgList)) {
        $a = [string]$a
        if ($a -notmatch '["\r\n]|%[^%]+%') { continue }
        $what = if ($a -match '"') { 'a quote' } elseif ($a -match '%[^%]+%') { 'a %name%' } else { 'a line break' }
        $shown = if ($a.Length -gt 60) { $a.Substring(0, 60) + $script:ChatqEllipsis } else { $a }
        return "$(Split-Path $Exe -Leaf) runs through cmd.exe, which cannot be handed $what - not sent: $($shown -replace '[\r\n]+', ' ')"
    }
    return $null
}

function ConvertTo-ChatqArgLine {
    # The Windows command-line rules (backslashes only special before a quote),
    # which is also what .NET applies to Arguments on macOS and Linux - so one
    # string works everywhere, and PS 5.1 has no ArgumentList to fall back on.
    # -Exe a .cmd or .bat: cmd.exe reads the line first, so an argument
    # holding & | < > ^ ( ) is quoted too - inside quotes cmd takes them as
    # they are - and one it cannot carry at all throws
    # (Get-ChatqCmdArgRefusal).
    param([string[]]$ArgList, [string]$Exe)
    $no = Get-ChatqCmdArgRefusal $Exe $ArgList
    if ($no) { throw $no }
    $special = if (Test-ChatqCmdExe $Exe) { '[\s"&|<>^()]' } else { '[\s"]' }
    $parts = foreach ($a in $ArgList) {
        $a = [string]$a
        if ($a -eq '') { '""'; continue }
        if ($a -notmatch $special) { $a; continue }
        $sb = [System.Text.StringBuilder]::new()
        [void]$sb.Append('"')
        $bs = 0
        foreach ($ch in $a.ToCharArray()) {
            if ($ch -eq '\') { $bs++; continue }
            if ($ch -eq '"') { [void]$sb.Append('\' * ($bs * 2 + 1)); [void]$sb.Append('"') }
            else { if ($bs) { [void]$sb.Append('\' * $bs) }; [void]$sb.Append($ch) }
            $bs = 0
        }
        if ($bs) { [void]$sb.Append('\' * ($bs * 2)) }
        [void]$sb.Append('"')
        $sb.ToString()
    }
    return ($parts -join ' ')
}

function Stop-ChatqTree {
    # the CLI starts its own children (shells, MCP servers); take them all
    param($Process)
    try {
        if ($script:ChatqIsWindows) { & taskkill.exe /PID $Process.Id /T /F 2>&1 | Out-Null }
        else { try { $Process.Kill($true) } catch { $Process.Kill() } }
    }
    catch {}
}

function New-ChatqProcessStartInfo {
    <#
    How chatq starts every CLI: no window, all three pipes redirected, UTF-8
    out, the session's own variables dropped (ChatqEnvDrop) and -SetEnv laid
    over what is left. Invoke-ChatqProcess, which runs a CLI to the end, and
    Invoke-ChatqCodexRpc, which holds codex app-server open for a few
    requests, both start from this one, so a fix to either reaches both.
    Throws what ConvertTo-ChatqArgLine throws for an argument cmd.exe
    cannot carry.
    #>
    param([string]$Exe, [string[]]$ArgList, [string]$WorkDir, [hashtable]$SetEnv)
    $utf8 = New-Object System.Text.UTF8Encoding $false
    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = $Exe
    $psi.Arguments = ConvertTo-ChatqArgLine $ArgList -Exe $Exe
    if ($WorkDir) { $psi.WorkingDirectory = $WorkDir }
    $psi.UseShellExecute = $false
    $psi.CreateNoWindow = $true
    $psi.RedirectStandardInput = $true
    $psi.RedirectStandardOutput = $true
    $psi.RedirectStandardError = $true
    $psi.StandardOutputEncoding = $utf8
    $psi.StandardErrorEncoding = $utf8
    $hasInEnc = [bool]$psi.PSObject.Properties['StandardInputEncoding']
    if ($hasInEnc) { $psi.StandardInputEncoding = $utf8 }
    foreach ($k in $script:ChatqEnvDrop) {
        if ($psi.EnvironmentVariables.ContainsKey($k)) { $psi.EnvironmentVariables.Remove($k) }
    }
    # A $null value removes the variable rather than leaving what the watcher
    # inherited: a job queued with no CLAUDE_CONFIG_DIR means the default home,
    # not whichever one the shell that started the watcher had.
    if ($SetEnv) {
        foreach ($k in $SetEnv.Keys) {
            if ($SetEnv[$k]) { $psi.EnvironmentVariables[$k] = [string]$SetEnv[$k] }
            elseif ($psi.EnvironmentVariables.ContainsKey($k)) { $psi.EnvironmentVariables.Remove($k) }
        }
    }
    return $psi
}

function Start-ChatqProcess {
    <#
    Process.Start for a New-ChatqProcessStartInfo, stdin left open: what is
    written to it goes as raw UTF-8 bytes onto StandardInput.BaseStream,
    never through its writer.

    stdin is where Korean went wrong on Windows PowerShell 5.1, three ways at
    once: the console code page here is 949, $OutputEncoding is us-ascii (so
    piping turns Hangul into ?), and 5.1's ProcessStartInfo has no
    StandardInputEncoding at all - Process.Start builds the stdin writer from
    Console.InputEncoding, and under chcp 65001 that writer puts a BOM on the
    pipe the moment it is created. So: the bytes go onto the base stream, and
    the console encoding is swapped to BOM-less UTF-8 for the instant Start
    takes and put back after.
    #>
    param($Psi)
    $utf8 = New-Object System.Text.UTF8Encoding $false
    $oldIn = $null
    if (-not $Psi.PSObject.Properties['StandardInputEncoding']) {
        try { $oldIn = [Console]::InputEncoding; [Console]::InputEncoding = $utf8 } catch { $oldIn = $null }
    }
    try { return [System.Diagnostics.Process]::Start($Psi) }
    finally { if ($oldIn) { try { [Console]::InputEncoding = $oldIn } catch {} } }
}

function Invoke-ChatqProcess {
    <#
    Run a CLI to the end, prompt on stdin, handing each stdout line to $OnLine.
    The prompt is written once and stdin closed after it (Start-ChatqProcess
    says why as bytes): a CLI that reads to the end of its input starts then.
    -TimeoutSec 0 is no deadline. The deadline is counted from the end of the
    prompt's write, and that write is waited for however long it takes -
    but with -TimedStdIn, which counts from before it, so a CLI that never
    reads its stdin is ended too.
    #>
    param(
        [string]$Exe, [string[]]$ArgList, [string]$WorkDir, [string]$StdIn,
        [hashtable]$SetEnv, [string]$LogPath, [scriptblock]$OnLine, [scriptblock]$OnTick,
        [int]$TimeoutSec = 0,
        [switch]$TimedStdIn,
        # run once the process is there: a caller that must not do a thing
        # twice tells a start that threw from anything after it. Not $OnStart:
        # the OnLine of Invoke-ChatqRun finds its own $OnStart up the stack, and
        # a parameter of that name here would hide it. It is handed the process
        [scriptblock]$OnSpawn
    )
    $utf8 = New-Object System.Text.UTF8Encoding $false
    $psi = New-ChatqProcessStartInfo -Exe $Exe -ArgList $ArgList -WorkDir $WorkDir -SetEnv $SetEnv
    $p = Start-ChatqProcess $psi
    if ($OnSpawn) { & $OnSpawn $p }

    $bytes = $utf8.GetBytes([string]$StdIn)
    $deadline = $null
    $stopped = $null
    if ($TimedStdIn -and $TimeoutSec) { $deadline = (Get-Date).AddSeconds($TimeoutSec) }
    try {
        $in = $p.StandardInput.BaseStream
        if ($deadline) {
            # the pipe holds only so much: a write past that waits on the reader
            $left = { [int][Math]::Max(0, ($deadline - (Get-Date)).TotalMilliseconds) }
            if (-not $in.WriteAsync($bytes, 0, $bytes.Length).Wait((& $left)) -or -not $in.FlushAsync().Wait((& $left))) {
                # ended first: that breaks the pipe the write is stuck in, and
                # closing stdin would wait on it
                $stopped = 'timeout'
                Stop-ChatqTree $p
            }
        }
        else {
            $in.Write($bytes, 0, $bytes.Length)
            $in.Flush()
        }
    }
    catch {}
    try { $p.StandardInput.Close() } catch {}
    # a .NET task, not a PowerShell event: those need a runspace the watcher's
    # pipeline thread does not hand out, and a full stderr pipe would hang it
    $errTask = $p.StandardError.ReadToEndAsync()

    $log = $null
    if ($LogPath) {
        New-ChatqDir (Split-Path $LogPath -Parent)
        $log = New-Object System.IO.StreamWriter($LogPath, $true, $utf8)
    }
    if (-not $deadline) { $deadline = (Get-Date).AddSeconds($TimeoutSec) }
    $lastTick = Get-Date
    # cancel, stop and the deadline are looked at every 5 s whether the run is
    # silent or chattering - a stream of quick tool calls must not hide them
    $check = {
        # a helper step whose chatqd died ends at once, as a killed watcher
        # would: the CLI is left running and the next repair says so
        if ($script:ChatqStepParent -and -not (& $script:ChatqStepParent)) { Stop-Process -Id $PID -Force }
        if ($OnTick -and (& $OnTick)) { return 'cancelled' }
        if ($TimeoutSec -and (Get-Date) -gt $deadline) { return 'timeout' }
        return $null
    }
    try {
        while (-not $stopped) {
            $task = $p.StandardOutput.ReadLineAsync()
            while (-not $task.Wait(5000)) {
                $lastTick = Get-Date
                $stopped = . $check
                if ($stopped) { break }
            }
            if ($stopped) { break }
            $line = $task.Result
            if ($null -eq $line) { break }
            if ($log) { $log.WriteLine($line); $log.Flush() }
            if ($OnLine) { & $OnLine $line }
            if (((Get-Date) - $lastTick).TotalSeconds -ge 5) {
                $lastTick = Get-Date
                $stopped = . $check
                if ($stopped) { break }
            }
        }
    }
    finally { if ($log) { $log.Dispose() } }
    if ($stopped) { Stop-ChatqTree $p }
    [void]$p.WaitForExit(15000)
    $err = ''
    try { if ($errTask.Wait(5000)) { $err = $errTask.Result } } catch {}
    $code = try { $p.ExitCode } catch { -1 }
    return [pscustomobject]@{ ExitCode = $code; StdErr = $err; Stopped = $stopped; Pid = $p.Id }
}

#endregion

#region reading a run --------------------------------------------------------
# What the stream-json lines of claude -p say, measured on 2.1.278:
#   system/init             session_id, model, permissionMode, claude_code_version
#   system/permission_denied  tool_name - a prompt nobody could answer
#   rate_limit_event        rate_limit_info {status allowed|allowed_warning|
#                           rejected, resetsAt (epoch s), rateLimitType}
#   assistant               message.content; model <synthetic> is Claude Code's
#                           own error turn, "You've hit your session limit ..."
#   result                  subtype, is_error, result, permission_denials[],
#                           num_turns, duration_ms, total_cost_usd - its "type"
#                           key comes last, so nothing may assume key order
# user lines carry tool results and run to megabytes; they are never parsed.

$script:ChatqLimitRx = '(?i)hit your (session |usage |weekly |opus |sonnet )?limit|usage limit reached|limit (will )?reset'
# "API Error: 529 Overloaded. This is a server-side issue, usually temporary -
# try again in a moment. If it persists, check https://status.claude.com." is
# the 529 as Claude Code prints it; the other 5xx it reports are the same kind
# of trouble - on Anthropic's side, and over when the status page says so.
$script:ChatqOverloadRx = '(?i)API Error:\s*5\d\d|\boverloaded(_error)?\b'
# Codex's own words for the same trouble, as codex-cli 0.159.2 has them:
# "Selected model is at capacity", "We're currently experiencing high
# demand", "Flex capacity unavailable", "exceeded retry limit, last status:
# 503" once its own retries ran out, "unexpected status 502 ...". A 429 is
# left out: Codex's usage limit says so in words of its own, and a throttle
# taken for an outage would loop. Not one of these was seen in a real run
# yet - a wording that misses still fails the job, as before.
$script:ChatqCodexOverloadRx = '(?i)at capacity|high demand|Flex capacity unavailable|(unexpected status|last status:?)\s*5\d\d|\boverloaded\b|server_error'
# "thread/resume failed: thread <id> already has an active writer": the
# Codex extension's app-server holds the thread, and codex exec resume
# cannot take it until that VS Code window is reloaded.
$script:ChatqCodexWriterRx = '(?i)already has an active writer'
# A dropped connection is worth another try; a refused login is not - every
# retry would fail the same way until someone logs in again, or renews the
# subscription, which is refused with the same 401 or 403. Both are only
# ever matched against error text, never against a reply.
$script:ChatqNetworkRx = '(?i)ECONNRESET|ETIMEDOUT|ECONNREFUSED|ENOTFOUND|EAI_AGAIN|socket hang up|Connection error|fetch failed|network error|stream disconnected|error sending request|Premature close|connection reset'
$script:ChatqAuthRx = '(?i)OAuth token (has )?expired|invalid (api key|x-api-key|bearer token)|authentication_error|not logged in|please (run )?/login|401 Unauthorized|403 Forbidden'

# What Claude Code writes as a tool's result when a PreToolUse hook denied
# the call - "PreToolUse:Workflow hook error: Blocked: ...", and "Error: "
# before it in an agent's transcript. The result's permission_denials list
# such a call beside a permission rule's, with no reason: only this tells
# them apart.
$script:ChatqHookDenyRx = '^(Error: )?PreToolUse:\S+ hook error'

# Each St's fragments of the agent_response steps still being written, kept
# beside St, not in it: St's keys are the 23 SPEC 3.8 carries, and a half-
# written step means nothing once the run is over.
$script:ChatqAgyPending = [System.Runtime.CompilerServices.ConditionalWeakTable[object, object]]::new()

function Get-ChatqAgyStepText {
    <#
    One agent_response step_update of agy's stream, into $Pending (step_index
    to the fragments so far): an ACTIVE line adds its text_delta, a DONE line
    adds its own and ends the step, whose whole text - '' for a thinking step
    that had none - is returned and forgotten. $null for any other line. The
    step_index is how a step's lines are told from another's; Update-
    ChatqAgyState and Get-ChatqLogEntries both read a step this way.
    #>
    param($Pending, $U)
    $state = [string](Get-ChatField $U 'state')
    if ($state -ne 'DONE' -and $state -ne 'ACTIVE') { return $null }
    $key = [string](Get-ChatField $U 'step_index')
    $delta = Get-ChatField $U 'text_delta'
    if ($delta) { $Pending[$key] = [string]$Pending[$key] + [string]$delta }
    if ($state -ne 'DONE') { return $null }
    $whole = [string]$Pending[$key]
    $Pending.Remove($key)
    return $whole
}

function Get-ChatqAgyDenied {
    # what agy refused itself in a result ({action, display_name}, e.g.
    # write_file / Edit): each name once, the first three
    param($Res)
    return @(@(Get-ChatField $Res 'denied_actions') | Where-Object { $null -ne $_ } | ForEach-Object {
            $d = [string](Get-ChatField $_ 'display_name')
            if (-not $d) { $d = [string](Get-ChatField $_ 'action') }
            $d
        } | Where-Object { $_ } | Select-Object -Unique -First 3)
}

#endregion

#region when the limit resets -------------------------------------------------

function Get-ChatqHomeDir {
    # The config dir a job's chats live under: the one set when it was queued,
    # else the default. Never the watcher's own - that came from whichever shell
    # happened to start it, and may belong to another account.
    param([string]$Provider, [string]$Override)
    if ($Override) { return $Override }
    if ($Provider -eq 'codex') { return (Join-Path $HOME '.codex') }
    if ($Provider -eq 'claude') { return (Join-Path $HOME '.claude') }
    if ($Provider -eq 'copilotcli') { return (Join-Path $HOME '.copilot') }
    # agy has no config-dir env, and any other provider no home chatq knows:
    # $null, never the claude one it once fell to
    return $null
}

# Limits that stop every chat. Others - seven_day_opus, a weekly_scoped model
# limit - stop one model only, and the probe (asked with the chat's own model)
# is what decides those.
$script:ChatqWideLimits = @('five_hour', 'seven_day', 'session', 'weekly_all', 'weekly')

function Get-ChatqRecordTime {
    # the "timestamp" of the JSONL record that holds position $At in $Text
    param([string]$Text, [int]$At)
    $s = $Text.LastIndexOf("`n", [Math]::Max(0, $At)) + 1
    $e = $Text.IndexOf("`n", $At)
    if ($e -lt 0) { $e = $Text.Length }
    if ($Text.Substring($s, $e - $s) -match '"timestamp":\s*"([^"]+)"') { return ConvertTo-ChatqDate $Matches[1] }
    return $null
}

function Get-ChatqClaudeBlock {
    <#
    The latest future reset among the "rejected" records Claude writes into a
    transcript when it stops one - read from the tails of the most recently
    touched chats, where that record always is. ~/.claude.json's usage cache is
    a hint on top: it is refreshed only when a window asks, and was 11 h stale
    on the machine this was written on. At is when the record was written, so a
    probe that said "allowed" after it wins.
    #>
    param([string]$ConfigDir)
    $now = Get-Date
    $best = $null
    $root = Join-Path (Get-ChatqHomeDir 'claude' $ConfigDir) 'projects'
    if (Test-Path -LiteralPath $root) {
        $since = $now.AddDays(-8)
        $files = @(Get-ChildItem -LiteralPath $root -Directory -EA SilentlyContinue | ForEach-Object {
                Get-ChildItem -LiteralPath $_.FullName -Filter *.jsonl -File -EA SilentlyContinue
            } | Where-Object { $_.LastWriteTime -gt $since } | Sort-Object LastWriteTime -Descending | Select-Object -First 30)
        $recent = $now.AddHours(-6)
        $extra = foreach ($f in $files) {
            $sub = Join-Path (Join-Path $f.DirectoryName $f.BaseName) 'subagents'
            if (Test-Path -LiteralPath $sub) {
                Get-ChildItem -LiteralPath $sub -Filter *.jsonl -File -Recurse -EA SilentlyContinue |
                    Where-Object { $_.LastWriteTime -gt $recent }
            }
        }
        foreach ($f in @($files) + @($extra)) {
            $t = Read-ChatqTail $f.FullName 262144
            if (-not $t) { continue }
            $i = $t.LastIndexOf('"quotaLimits":{', [StringComparison]::Ordinal)
            while ($i -ge 0) {
                $obj = Read-ChatqJsonObjectAt $t ($i + 14)
                $q = if ($obj) { try { $obj | ConvertFrom-Json } catch { $null } } else { $null }
                if ($q -and $q.status -eq 'rejected' -and $q.resetsAt -and
                    (-not $q.rateLimitType -or $script:ChatqWideLimits -contains [string]$q.rateLimitType)) {
                    $until = [System.DateTimeOffset]::FromUnixTimeSeconds([int64]$q.resetsAt).LocalDateTime
                    if ($until -gt $now -and (-not $best -or $until -gt $best.Until)) {
                        $best = [pscustomobject]@{ Until = $until; Type = $q.rateLimitType; Source = 'transcript'; At = (Get-ChatqRecordTime $t $i) }
                    }
                }
                $i = if ($i -gt 0) { $t.LastIndexOf('"quotaLimits":{', $i - 1, [StringComparison]::Ordinal) } else { -1 }
            }
        }
    }
    $hint = Read-ChatqUsageCache $ConfigDir
    if ($hint -and (-not $best -or $hint.Until -gt $best.Until)) { $best = $hint }
    return $best
}

function Read-ChatqCachedUtilization {
    # The cachedUsageUtilization block of the .claude.json at -Path, parsed,
    # or $null - for one with no fetchedAtMs too. Only that block is lifted
    # out and parsed - the rest of the file holds the account and is none of
    # this tool's business. Read by Read-ChatqUsageCache and
    # Read-ChatqClaudeUsageCache.
    param([string]$Path)
    if (-not (Test-Path -LiteralPath $Path)) { return $null }
    $t = try { Read-ChatAllText $Path } catch { return $null }
    $i = $t.IndexOf('"cachedUsageUtilization"', [StringComparison]::Ordinal)
    $j = if ($i -ge 0) { $t.IndexOf('{', $i) } else { -1 }
    $obj = if ($j -ge 0) { Read-ChatqJsonObjectAt $t $j } else { $null }
    $u = if ($obj) { try { $obj | ConvertFrom-Json } catch { $null } } else { $null }
    if (-not $u -or -not $u.fetchedAtMs) { return $null }
    return $u
}

function Read-ChatqUsageCache {
    # a wide limit Claude Code's usage cache (Read-ChatqCachedUtilization)
    # saw full, with its reset still ahead
    param([string]$ConfigDir)
    $path = if ($ConfigDir) { Join-Path $ConfigDir '.claude.json' } else { Join-Path $HOME '.claude.json' }
    $u = Read-ChatqCachedUtilization $path
    if (-not $u) { return $null }
    $fetched = [System.DateTimeOffset]::FromUnixTimeMilliseconds([int64]$u.fetchedAtMs).LocalDateTime
    $now = Get-Date
    $best = $null
    foreach ($l in @($u.utilization.limits)) {
        if (-not $l -or [double]$l.percent -lt 100 -or -not $l.resets_at) { continue }
        # one model's weekly limit ('weekly_scoped', with a scope) is not a wall
        if ($l.PSObject.Properties['scope'] -and $l.scope) { continue }
        if ($l.kind -and $script:ChatqWideLimits -notcontains [string]$l.kind) { continue }
        $until = ConvertTo-ChatqResetDate $l.resets_at
        # full at the time it was fetched, and that fetch was inside the window
        if ($until -and $until -gt $now -and $fetched -gt $until.AddDays(-7)) {
            if (-not $best -or $until -gt $best.Until) {
                $best = [pscustomobject]@{ Until = $until; Type = $l.kind; Source = 'usage cache'; At = $fetched }
            }
        }
    }
    return $best
}

# The key, with whatever spacing the writer used: Codex writes compact JSON
# today, but a key matched as the literal '"rate_limits":{' at a fixed +14
# offset - as three readers once did - finds nothing in '"rate_limits": {'.
# An escaped mention inside a string ('\"rate_limits\"') never matches.
$script:ChatqCodexLimitRx = [regex]'"rate_limits"\s*:\s*\{'

function ConvertFrom-ChatqCodexLimits {
    # Codex's rate_limits: used_percent, window_minutes and resets_at (epoch s)
    # per window - or, as codex app-server's account/rateLimits/read answers
    # (ConvertFrom-ChatqCodexRateLimitsReply), the same in camelCase:
    # usedPercent, windowDurationMins, resetsAt. Which window is primary
    # varies by plan - a free plan's is 43200 minutes, 30 days - so its
    # length is what names it: Label for what is shown, Type for a block. One
    # that gives no length is named by its place, as the windows were before
    # plans differed: primary 5h, secondary week. A window with no used
    # percent is left out.
    param($R)
    $out = [System.Collections.Generic.List[object]]::new()
    if (-not $R) { return $out.ToArray() }
    $field = { param($o, [string[]]$names) foreach ($n in $names) { $pp = $o.PSObject.Properties[$n]; if ($pp -and $null -ne $pp.Value) { return $pp.Value } }; $null }
    foreach ($k in 'primary', 'secondary') {
        $p = $R.PSObject.Properties[$k]
        $w = if ($p) { $p.Value } else { $null }
        if (-not $w) { continue }
        $used = & $field $w 'used_percent', 'usedPercent'
        if ($null -eq $used) { continue }
        $mv = & $field $w 'window_minutes', 'windowDurationMins'
        $m = if ($null -ne $mv) { [int]$mv } else { 0 }
        $short = if ($m) { $m -le 300 } else { $k -eq 'primary' }
        $mid = if ($m) { $m -le 10080 } else { $true }
        $label = if ($short) { '5h' } elseif ($mid) { 'week' } else { 'month' }
        $type = if ($short) { 'five_hour' } elseif ($mid) { 'weekly' } else { 'monthly' }
        $rs = & $field $w 'resets_at', 'resetsAt'
        $at = if ($rs) { try { [System.DateTimeOffset]::FromUnixTimeSeconds([int64]$rs).LocalDateTime } catch { $null } } else { $null }
        $out.Add([pscustomobject]@{ Label = $label; Type = $type; Minutes = $m; Percent = [double]$used; ResetsAt = $at; Severity = '' })
    }
    return $out.ToArray()
}

function Read-ChatqCodexLimitSnapshot {
    <#
    The newest rate_limits snapshot in $Text - a rollout's tail - that has a
    window in it: Limits (ConvertFrom-ChatqCodexLimits), At (the record's own
    timestamp, $null when it has none), PlanType and Reached (Codex's
    rate_limit_reached_type, $null while nothing is reached). $null when
    there is none. Codex logs one in every token_count event.
    Newest first, and on past one that cannot be read: the last line of a
    rollout Codex is still writing can be half there, and a snapshot one
    line up is still this thread's. One with no window at all - nothing a
    caller could show or wait on - is passed over the same way, but for
    -Newest: then it is the answer, Limits empty. A figure to show may be
    an older one, with its age beside it; a lane blocked on one would wait
    out a reset the account has since moved past (Get-ChatqCodexBlock).
    #>
    param([string]$Text, [switch]$Newest)
    if (-not $Text) { return $null }
    $ms = $script:ChatqCodexLimitRx.Matches($Text)
    for ($k = $ms.Count - 1; $k -ge 0; $k--) {
        $m = $ms[$k]
        $obj = Read-ChatqJsonObjectAt $Text ($m.Index + $m.Length - 1)
        $r = if ($obj) { try { $obj | ConvertFrom-Json } catch { $null } } else { $null }
        if (-not $r) { continue }
        $w = @(ConvertFrom-ChatqCodexLimits $r)
        if (-not $w.Count -and -not $Newest) { continue }
        $plan = $r.PSObject.Properties['plan_type']
        $hit = $r.PSObject.Properties['rate_limit_reached_type']
        return [pscustomobject]@{
            Limits = $w; At = (Get-ChatqRecordTime $Text $m.Index)
            PlanType = $(if ($plan -and $plan.Value) { [string]$plan.Value } else { $null })
            Reached = $(if ($hit -and $hit.Value) { [string]$hit.Value } else { $null })
        }
    }
    return $null
}

function Find-ChatqCodexLimitSnapshot {
    <#
    Read-ChatqCodexLimitSnapshot over rollouts, newest first; the first that
    has one wins, with File the rollout it came from. That need not be the
    newest rollout: a thread cut off before its first reply has none. With
    -HomeDir, the ten rollouts Codex wrote to last under that home - the
    usage line and the limit check both list them so; the overlay hands its
    own list in, kept between passes. -Newest goes to
    Read-ChatqCodexLimitSnapshot: a rollout whose newest snapshot has no
    window stops the walk there too.
    #>
    param([object[]]$Files, [string]$HomeDir, [switch]$Newest)
    if ($PSBoundParameters.ContainsKey('HomeDir')) {
        $root = Join-Path $HomeDir 'sessions'
        if (-not (Test-Path -LiteralPath $root)) { return $null }
        $Files = @(Get-ChildItem -LiteralPath $root -Filter *.jsonl -File -Recurse -EA SilentlyContinue |
            Sort-Object LastWriteTime -Descending | Select-Object -First 10)
    }
    foreach ($f in @($Files)) {
        if (-not $f) { continue }
        $s = Read-ChatqCodexLimitSnapshot (Read-ChatqTail $f.FullName 262144) -Newest:$Newest
        if ($s) { return ($s | Add-Member -NotePropertyName File -NotePropertyValue $f -PassThru) }
    }
    return $null
}

function Get-ChatqCodexBlock {
    # A window of the newest rate_limits snapshot that is full and resets
    # later than now. Each window is judged by its own used_percent. The
    # newest one even with no window (-Newest): a turn under another login
    # or plan logs none, and a full window from before it is no longer the
    # account's word - waiting it out held the lane with no probe to clear it.
    param([string]$ConfigDir)
    $s = Find-ChatqCodexLimitSnapshot -HomeDir (Get-ChatqHomeDir 'codex' $ConfigDir) -Newest
    if (-not $s) { return $null }
    $now = Get-Date
    $best = $null
    foreach ($w in @($s.Limits)) {
        if (-not $w.ResetsAt -or $w.Percent -lt 100) { continue }
        if ($w.ResetsAt -gt $now -and (-not $best -or $w.ResetsAt -gt $best.Until)) {
            $best = [pscustomobject]@{ Until = $w.ResetsAt; Type = $w.Type; Source = 'rollout'; At = $s.At }
        }
    }
    return $best
}

#endregion

#region a job in its own worktree ---------------------------------------------
# chatq -New <folder> -Worktree: the new chat's first run starts in a git
# worktree of its own, on a branch of its own, so a job never edits the files
# under a chat that is open in the main checkout. Only for a NEW chat: Claude
# Code files a transcript under the slug of the folder it ran in, and a
# resume by id from another folder is not proved to work in that folder - so
# an existing chat is refused (chatq), and a repeating job for the new chat
# simply finds its folder to be the worktree. Our own `git worktree add`, not
# claude --worktree: that one always makes .claude/worktrees/<name> on a
# worktree-<name> branch, starts from the remote's default branch, and is
# made inside the real CLI, which the fake agent could never stand in for.
# Beside the repo, <main>.chatq-worktrees\<seq>-<slug>, never in data/: a
# worktree is a checkout git records by absolute path in the repo's .git, and
# data/ is a portable tool folder that is moved and cleaned; a chat under it
# would load this tool's CLAUDE.md as well. Not .claude/worktrees either: it
# would show as untracked in the main checkout.
# The job's own `worktree` field: { from, repo, sub } as queued, then branch,
# path, base, baseRef and madeAt once made. data/worktrees.json keeps one
# entry per worktree made, which outlives the job (chatqrm -Worktrees).
$script:ChatqWorktreesPath = Join-Path $script:ChatqData 'worktrees.json'

#endregion

#region running one job -------------------------------------------------------

# sessionId -> the neutral title a phone-made chat runs under, kept apart
# from its jobs: chatqrm -Finished or the console's Remove takes those, and
# with them the title, while the chat may still have none of Claude's own
$script:ChatqHeldTitlesPath = Join-Path $script:ChatqData 'held-titles.json'

function Set-ChatqHeldTitleMark {
    # -Title $null drops the chat's mark. Only the newest 200 are kept: a
    # chat held that long ago and never titled since is one nobody runs.
    # Best effort - a lost mark puts back only the prompt's first line.
    param([string]$SessionId, [string]$Title)
    if (-not $SessionId) { return }
    try {
        $o = Read-ChatqJson $script:ChatqHeldTitlesPath
        $map = [ordered]@{}
        if ($o) { foreach ($p in $o.PSObject.Properties) { if ($p.Value -and $p.Value.title) { $map[$p.Name] = $p.Value } } }
        if (-not $Title) {
            if (-not $map.Contains($SessionId)) { return }
            $map.Remove($SessionId)
        }
        else { $map[$SessionId] = [ordered]@{ title = $Title; at = (Get-ChatqStamp) } }
        $keep = [ordered]@{}
        foreach ($k in @($map.Keys | Sort-Object { [string]$map[$_].at } -Descending | Select-Object -First 200)) { $keep[$k] = $map[$k] }
        if (-not $keep.Count) { Remove-Item -LiteralPath $script:ChatqHeldTitlesPath -Force -EA SilentlyContinue; return }
        New-ChatqDir $script:ChatqData
        Save-ChatqJson $script:ChatqHeldTitlesPath $keep
    }
    catch {}
}

function Get-ChatqHeldTitle {
    # The neutral title a phone-made chat still runs under, for a later job
    # into it and for a live alert about it (Update-ChatqLiveAlerts): until
    # Claude titles the chat its row's title is the prompt's first line
    # (Update-ChatqHeldTitle). A job of it that holds one, else the chat's
    # mark in data/held-titles.json, which outlives its jobs. $null when
    # neither has one, or the row's title is Claude's or yours already.
    param($Row)
    if (-not $Row -or $Row.Provider -ne 'claude' -or -not $Row.Id) { return $null }
    if ((Get-ChatField $Row 'Titled') -in 'auto', 'renamed') { return $null }
    foreach ($j in @(Get-ChatqJobs)) {
        if ([string]$j.sessionId -eq [string]$Row.Id -and (Get-ChatField $j 'titleHeld')) { return [string]$j.title }
    }
    $o = Read-ChatqJson $script:ChatqHeldTitlesPath
    if ($o) {
        $m = $o.PSObject.Properties[[string]$Row.Id]
        if ($m -and $m.Value -and $m.Value.title) { return [string]$m.Value.title }
    }
    return $null
}

# What a queued Claude run is given, each only where the watcher's own
# environment does not set it already (Invoke-ChatqRun). Print mode kills a
# background shell 5 s after the turn ends (Claude Code 2.1.283), so a suite
# the model sent to the background died unseen: background tasks off, and it
# runs in the foreground instead - up to an hour, and 30 minutes when the
# model names no timeout, since with background tasks off a long command is
# never moved to the background by itself either. Print mode waits for a
# workflow or an agent the run started, up to the ceiling: an hour, not the
# 10 minutes it would give, nor for ever - one hung workflow must not hold
# every job behind it, and the run itself has no deadline.
$script:ChatqRunEnv = [ordered]@{
    CLAUDE_CODE_DISABLE_BACKGROUND_TASKS = '1'
    BASH_MAX_TIMEOUT_MS                  = '3600000'
    BASH_DEFAULT_TIMEOUT_MS              = '1800000'
    CLAUDE_CODE_PRINT_BG_WAIT_CEILING_MS = '3600000'
}

# A run's deadline in seconds, 0 for none: a chat has none, and one of 4 h
# only ever killed runs still at work. A run that goes quiet is said instead
# ($script:ChatqRunQuietMinutes). Named for the runTimeout seam, and so the
# native runner has one number to match (run::RUN_TIMEOUT).
$script:ChatqRunTimeoutSec = 0

# A run with no progress for this many minutes is said once, and goes on
# (Send-ChatqRunQuiet, src/watcher.ps1). The longest silence of a healthy run
# measured (2026-12-26) was 34 minutes: a command runs up to 30 with no
# timeout of its own, and says nothing till it ends. The native runner's is
# timers::RUN_QUIET_MINUTES.
$script:ChatqRunQuietMinutes = 45

#endregion
