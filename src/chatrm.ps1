# Cyberdeck Mk.5, src/chatrm.ps1: dot-sourced by Chat-Session-Agent-Mk5.ps1
# in its turn, never on its own - see the list there.

#region search and delete -----------------------------------------------------

function Get-ChatProjectScope {
    # What "this project" means to each tool. Claude names its project folder
    # after the whole path with every non-alphanumeric turned into a dash.
    # Codex records the whole folder too, as each rollout's cwd, and the index
    # keeps it as the row's Cwd. Copilot reaches the index as its workspace
    # folder's leaf name only, as does a Codex row indexed before Cwd was kept.
    param([string]$Path = $PWD.Path)
    $full = $Path.TrimEnd('\', '/')
    [pscustomobject]@{
        Slug   = Get-ChatSlug $full
        Leaf   = Split-Path $full -Leaf
        # from $Path, not $full: D: alone is the drive's current folder. In a
        # share $PWD.Path is 'Microsoft.PowerShell.Core\FileSystem::\\host\x',
        # which GetFullPath refuses - and a rollout's cwd is \\host\x
        Folder = Get-ChatqFolderKey ($Path -replace '^[^:]+::', '')
    }
}

# Deferred: DEFERRED.md "Copilot chats scoped by the folder's leaf name"
function Test-ChatInProject {
    # Exact, never a prefix. Sibling repos nest - the slug for D:\src\app is a
    # prefix of the one for D:\src\app-Mobile - so -like or StartsWith
    # would quietly drag the neighbour in, which is the bug this exists to fix.
    # -eq, not -ceq: the drive letter's case varies between tools.
    # The leaf is the loosest test - D:\a\app and D:\b\app share it - so a
    # Codex, Gemini CLI or Antigravity row is held to its whole folder whenever the index has it.
    param($Row, $Scope)
    if (-not $Row.Group) { return $false }
    if ($Row.Provider -eq 'claude') { return $Row.Group -eq $Scope.Slug }
    $cwd = Get-ChatField $Row 'Cwd'
    if ($Row.Provider -in 'codex', 'gemini', 'antigravity', 'copilotcli' -and $cwd) { return (Get-ChatqFolderKey $cwd) -eq $Scope.Folder }
    return $Row.Group -eq $Scope.Leaf
}

function Select-ChatInProject {
    # Narrow rows to the project being stood in. Returns them untouched when
    # this directory is not a project any tool knows - otherwise running from
    # anywhere else would match nothing at all.
    # -Cwd for the background watcher, whose own folder is your home folder,
    # not the job's
    param([object[]]$Rows, [switch]$AllProjects, [string]$Cwd = $PWD.Path)
    if ($AllProjects -or -not $Rows) { return $Rows }
    $scope = Get-ChatProjectScope $Cwd
    $mine = @($Rows | Where-Object { Test-ChatInProject $_ $scope })
    if ($mine) { return $mine }
    return $Rows
}

function Get-ChatProviderForPath {
    param([string]$Path)
    foreach ($e in $script:ChatProviders.GetEnumerator()) {
        if ($e.Value.Root -and $Path.StartsWith($e.Value.Root, [StringComparison]::OrdinalIgnoreCase)) {
            return $e.Key
        }
    }
    return $null
}

# Test-ChatGhostWatch, Start-ChatGhostWatch and Stop-ChatGhostWatch are in
# shell.ps1: a lazy shell starts the watch before the tool loads.

function Clear-ChatTombstones {
    # The window does not write a deleted session back straight away - it
    # flushes session state when it reloads or closes, minutes later, and the
    # file reappears with a brand new creation time.
    #
    # Start-ChatGhostWatch catches that write as it happens, but only while a
    # shell that loaded this file is open. This is the backstop for the rest:
    # the deletion is remembered, and taken again the next time any of these
    # commands runs, in whatever shell.
    #
    # Only ever removes a file that is still a stub, so resuming one of these
    # sessions for real makes it stop being a tombstone's business.
    if (-not (Test-Path -LiteralPath $script:ChatTombPath)) { return }
    $keep = [System.Collections.Generic.List[string]]::new()
    $took = 0
    $cutoff = (Get-Date).AddDays(-7)
    foreach ($line in @(Get-Content -LiteralPath $script:ChatTombPath -EA SilentlyContinue)) {
        $parts = $line -split "`t", 2
        if ($parts.Count -ne 2) { continue }
        $when = try {
            [datetime]::Parse($parts[0], [System.Globalization.CultureInfo]::InvariantCulture,
                [System.Globalization.DateTimeStyles]::RoundtripKind)
        }
        catch { continue }
        if ($when -lt $cutoff) { continue }        # long gone, stop watching it
        $path = $parts[1]
        if (Test-Path -LiteralPath $path) {
            $file = Get-Item -LiteralPath $path -EA SilentlyContinue
            $name = Get-ChatProviderForPath $path
            $prov = if ($name) { $script:ChatProviders[$name] } else { $null }
            if ($file -and $prov -and $prov.IsEmpty -and (& $prov.IsEmpty $file)) {
                Remove-Item -LiteralPath $path -Force -EA SilentlyContinue
                if (-not (Test-Path -LiteralPath $path)) { $took++ }
            }
            elseif ($file) { continue }            # it has real content now - leave it, drop it
        }
        $keep.Add($line)
    }
    if ($keep.Count) {
        Set-Content -LiteralPath $script:ChatTombPath -Value $keep.ToArray()
        Start-ChatGhostWatch          # a new shell picks the watch back up
    }
    else {
        Remove-Item -LiteralPath $script:ChatTombPath -Force -EA SilentlyContinue
        Stop-ChatGhostWatch           # nothing left to watch for
    }
    if ($took) {
        Write-Host "  took back $took chat$(if ($took -ne 1) { 's' }) the window had rewritten" -ForegroundColor DarkGray
    }
}

#region archive and restore ---------------------------------------------------
# chatarchive puts a chat out of the way without losing it: a Claude chat
# and its leftovers move into data/archive/claude/<id>/ with a manifest of where
# each came from, a Codex thread goes through codex archive (Codex keeps thread
# state in its own databases, so only its CLI can archive one properly). The
# panel's list is left to forget it the same way it forgets a deleted chat.

$script:ChatArchiveDir = Join-Path (Join-Path $script:ChatRoot 'data') 'archive'

function Get-ChatArchive {
    # What chatrestore can bring back: every chat chatarchive put away, plus any
    # thread under -CodexHome's archived_sessions folder, if it keeps one
    # there. A Codex row carries the home it is to be unarchived in: its
    # manifest's, else -CodexHome - an archive from before the manifest
    # kept one was made in the home chatq ran on, which is this default.
    param([string]$CodexHome = $script:ChatCodexHome)
    $rows = [System.Collections.Generic.List[object]]::new()
    $seen = @{}
    if (Test-Path -LiteralPath $script:ChatArchiveDir) {
        foreach ($f in @(Get-ChildItem -LiteralPath $script:ChatArchiveDir -Filter manifest.json -File -Recurse -EA SilentlyContinue)) {
            $m = Read-ChatqJson $f.FullName
            if (-not $m -or -not $m.id) { continue }
            $seen[[string]$m.id] = $true
            $mh = [string](Get-ChatField $m 'home')
            $rows.Add([pscustomobject]@{
                    Provider = $m.provider; Id = [string]$m.id; Title = [string]$m.title; Group = $m.group
                    When = ConvertTo-ChatqDate $m.archivedAt; Dir = $f.DirectoryName; Manifest = $m
                    CodexHome = $(if ($m.provider -ne 'codex') { $null } elseif ($mh) { $mh } else { $CodexHome })
                })
        }
    }
    $cx = Join-Path $CodexHome 'archived_sessions'
    if (Test-Path -LiteralPath $cx) {
        $names = Get-CodexThreadNames
        foreach ($f in @(Get-ChildItem -LiteralPath $cx -Filter 'rollout-*.jsonl' -File -Recurse -EA SilentlyContinue)) {
            $id = if ($f.BaseName -match '([0-9a-fA-F-]{36})$') { $Matches[1] } else { continue }
            if ($seen[$id]) { continue }
            $t = if ($names[$id]) { $names[$id] } else { $id }
            # when it was last at work, as the index has a chat's When
            $rows.Add([pscustomobject]@{ Provider = 'codex'; Id = $id; Title = $t; Group = $null; When = (Get-ChatLastWritten $f.FullName $f.LastWriteTime); Dir = $null; Manifest = $null; CodexHome = $CodexHome })
        }
    }
    return @($rows | Sort-Object When -Descending)
}

#endregion

$script:ChatIdleSeconds = 60

function Get-ChatLastWritten {
    <#
    When a transcript was last written by a chat at work: its tail's newest
    record's timestamp (Get-ChatLastStamp), not the file's LastWriteTime.
    Claude writes an idle chat's file with no turn in it as its process
    starts or ends, so every tab a reload brought back read as written for a
    minute, and the reload a delete asked for next said those idle chats
    would be stopped. Only the last -Size bytes are read. -Wrote: the file's
    LastWriteTime, when the caller has it - also the answer when the tail
    holds no timestamp (an old format, a file that could not be read), and
    never exceeded.
    #>
    param([string]$Path, $Wrote = $null, [int]$Size = 65536)
    if ($null -eq $Wrote) { try { $Wrote = (Get-Item -LiteralPath $Path -EA Stop).LastWriteTime } catch { return $null } }
    $text = try { Read-ChatqTail $Path $Size } catch { return $Wrote }
    $at = Get-ChatLastStamp $text $Wrote
    if ($at) { return $at }
    return $Wrote
}

# the words a transcript line needs for Step-ChatBackgroundLine to have
# anything to do with it: a start, a TaskStop's result, a notification
$script:ChatBackgroundWords = @('"async_launched"', '"resumedAgentId"', '"backgroundTaskId"', '"task_type"', '<task-id>')

function Step-ChatBackgroundLine {
    <#
    One transcript line's part in the background work a chat has out
    (Get-ChatBackgroundTasks): a start puts its task id in -Open, an end
    takes it out. -Open is an ordered dictionary, id to @{ Id; At; Print;
    Kind; Run; Note }: At the start's time ($null when it names none), Print
    whether a print-mode run wrote it (entrypoint sdk-cli), Kind workflow,
    agent, shell - a Bash command sent to the background, by the model or
    by its timeout - or task for a start of none of these, Run a
    workflow's run id, and Note what it is in words, where the start says
    (an agent's description, a workflow's name). A later start of the same id - SendMessage waking the
    agent - stands in for the earlier: the work runs in the process that
    woke it. The ends a line can hold: a <task-notification> naming the id
    (its copies in queued_command and queue-operation records too), and a
    TaskStop result, which stops a task and writes no notification. Which
    starts count - since when, whose, shells or not - and a workflow's run
    record are Select-ChatBackgroundOpen's to judge, so one reading serves
    every caller, the overlay's across its passes. -Cut: the notice Claude
    Code writes as it opens a chat again, for work that "didn't finish
    before the previous session ended", is no end - the cut-off look asks
    what the window took with it (Get-ChatRestartCutOffs).
    #>
    param([System.Collections.Specialized.OrderedDictionary]$Open, [string]$Line, [switch]$Cut)
    # a cheap look first: most lines are none of these, and parsing each one
    # would be the whole cost of a long chat
    $start = $Line.IndexOf('"async_launched"', [StringComparison]::Ordinal) -ge 0 -or
        $Line.IndexOf('"resumedAgentId"', [StringComparison]::Ordinal) -ge 0 -or
        $Line.IndexOf('"backgroundTaskId"', [StringComparison]::Ordinal) -ge 0
    $stop = $Open.Count -and $Line.IndexOf('"task_type"', [StringComparison]::Ordinal) -ge 0
    if ($start -or $stop) {
        $o = try { $Line.TrimStart([char]0xFEFF) | ConvertFrom-Json } catch { $null }
        $r = if ($o -and $o.PSObject.Properties['toolUseResult']) { $o.toolUseResult } else { $null }
        if ($r -isnot [System.Management.Automation.PSCustomObject]) { $r = $null }
        $id = $null
        $kind = 'task'
        $run = $null
        if ($r -and $r.PSObject.Properties['status'] -and $r.status -eq 'async_launched') {
            if ($r.PSObject.Properties['taskId'] -and $r.taskId) {
                $id = $r.taskId
                if (($r.PSObject.Properties['taskType'] -and [string]$r.taskType -eq 'local_workflow') -or $r.PSObject.Properties['workflowName']) { $kind = 'workflow' }
                if ($r.PSObject.Properties['runId'] -and $r.runId) { $run = [string]$r.runId }
            }
            elseif ($r.PSObject.Properties['agentId']) { $id = $r.agentId; $kind = 'agent' }
        }
        elseif ($r -and $r.PSObject.Properties['resumedAgentId']) { $id = $r.resumedAgentId; $kind = 'agent' }
        elseif ($r -and $r.PSObject.Properties['backgroundTaskId'] -and $r.backgroundTaskId) { $id = $r.backgroundTaskId; $kind = 'shell' }
        elseif ($r -and $r.PSObject.Properties['task_id'] -and $r.PSObject.Properties['task_type']) {
            # TaskStop's result: that task is over
            $t = [string]$r.task_id
            if ($Open.Contains($t)) { $Open.Remove($t) }
            return
        }
        if ($id) {
            $id = [string]$id
            $print = [bool]($o.PSObject.Properties['entrypoint'] -and [string]$o.entrypoint -eq 'sdk-cli')
            $at = if ($o.PSObject.Properties['timestamp']) { ConvertTo-ChatqDate $o.timestamp } else { $null }
            # what it is, in words, where the start names it: an agent's
            # description, a workflow's name - a shell's command is only in
            # the call before its result, so none
            $note = $null
            foreach ($n in 'description', 'workflowName', 'command') {
                if ($r.PSObject.Properties[$n] -and $r.$n) { $note = [string]$r.$n; break }
            }
            if ($Open.Contains($id)) { $Open.Remove($id) }
            $Open[$id] = @{ Id = $id; At = $at; Print = $print; Kind = $kind; Run = $run; Note = $note }
            return
        }
    }
    if ($Open.Count -and $Line.IndexOf('<task-id>', [StringComparison]::Ordinal) -ge 0 -and
        -not ($Cut -and $Line.IndexOf('finish before the previous session ended</summary>', [StringComparison]::Ordinal) -ge 0)) {
        foreach ($t in @($Open.Keys)) {
            if ($Line.IndexOf("<task-id>$t</task-id>", [StringComparison]::Ordinal) -ge 0) { $Open.Remove($t) }
        }
    }
}

function Get-ChatSessionDir {
    # The folder Claude Code keeps beside a chat's transcript, named by its
    # id: subagents/, workflows/, tool-results/. Pure.
    param([string]$Path)
    if (-not $Path) { return $null }
    return (Join-Path (Split-Path $Path -Parent) ([System.IO.Path]::GetFileNameWithoutExtension($Path)))
}

# How much of a transcript Get-ChatSessionSettings reads, from the end,
# before it gives up: a switch can sit at the chat's first turn, but a queued
# run must not wait on a 20 MB chat that never had one.
$script:ChatSessionScanBudget = 16777216
# the levels claude --effort takes - a session-only level is carried only as
# one of these
$script:ChatEffortLevels = @('low', 'medium', 'high', 'xhigh', 'max')
# the patterns Read-ChatEffortSay and Get-ChatSessionSettings build on their
# first call
$script:ChatSayRx = $null
$script:ChatSessionRx = $null

# Test-ChatAgentDone's answers by file, length and write time
$script:ChatAgentDoneCache = @{}

function Test-ChatAgentDone {
    <#
    Has a background agent finished, by its own transcript
    (<chat>/subagents/agent-<id>.jsonl)? $true once its last message is the
    model's, stopped with end_turn or stop_sequence - what every unannounced
    finish here ended on; $false otherwise: a tool call, the result owed the
    model, a block still streaming (Claude Code writes those with no stop
    reason), max_tokens, or a refusal, after which Claude Code tries the turn
    again on a fallback model with nothing written between - once for 5
    minutes. $null with no file to tell by, or no whole message in its last
    16 MB. The notification is not enough: an agent whose output the model
    already took (TaskOutput, a resume) can finish and never be announced -
    eleven agent runs in the transcripts here, seven started and four wakes
    of one more, every one of them finished.
    -After: the start being judged. A file untouched since holds only what
    came before it - SendMessage waking the agent has not reached it yet -
    and says nothing of this run: $false.
    #>
    param([string]$Path, $After)
    if (-not $Path) { return $null }
    $fi = [System.IO.FileInfo]::new($Path)
    if (-not $fi.Exists) { return $null }
    if ($After -is [datetime] -and $fi.LastWriteTime -lt $After) { return $false }
    $key = "$Path|$($fi.Length)|$($fi.LastWriteTimeUtc.Ticks)"
    if ($script:ChatAgentDoneCache.ContainsKey($key)) { return $script:ChatAgentDoneCache[$key] }
    $done = Read-ChatLastWord $Path
    if ($null -eq $done) { return $null }   # nothing kept: it is asked again
    if ($script:ChatAgentDoneCache.Count -gt 256) { $script:ChatAgentDoneCache.Clear() }
    $script:ChatAgentDoneCache[$key] = $done
    return $done
}

function Read-ChatLastWord {
    <#
    Test-ChatAgentDone's reading: the transcript's last whole record that
    carries a message, from its end - 64 KB, then 1 MB, then 16 MB back, as
    far as it takes to hold that record whole. An agent's last word can be a
    report of 50 KB, and records of 80 KB can follow it, so no fixed tail
    will do. Read by its words, not parsed: Windows PowerShell's
    ConvertFrom-Json refuses some real records whole (keys that differ only
    in case, in a tool's input). The message's role is the first "role" in
    its line - nothing before the message names one - and its stop reason
    the last "stop_reason", which follows the content; either one inside a
    string is escaped, and so never read. $true done, $false not, $null
    when the last 16 MB hold no whole message record.
    #>
    param([string]$Path)
    $fs = try { Open-ChatRead $Path } catch { $null }
    if (-not $fs) { return $null }
    try {
        $len = $fs.Length
        foreach ($size in 64KB, 1MB, 16MB) {
            $take = [int][Math]::Min([int64]$size, $len)
            $lines = (Read-ChatTextAt $fs ($len - $take) $take) -split "`n"
            # the first line is a piece of one, unless this reached the start
            $low = if ($take -lt $len) { 1 } else { 0 }
            for ($i = $lines.Count - 1; $i -ge $low; $i--) {
                $l = $lines[$i]
                if ($l.IndexOf('"message":{', [StringComparison]::Ordinal) -lt 0) { continue }
                $role = [regex]::Match($l, '"role":"(assistant|user)"')
                if (-not $role.Success) { continue }
                if ($role.Groups[1].Value -eq 'user') { return $false }
                $sr = [regex]::Match($l, '"stop_reason":(?:null|"([a-z_]+)")', [System.Text.RegularExpressions.RegexOptions]::RightToLeft)
                return [bool]($sr.Success -and $sr.Groups[1].Value -in 'end_turn', 'stop_sequence')
            }
            if ($take -ge $len) { return $false }   # the whole file, and not a message in it
        }
        return $null
    }
    catch { return $null }
    finally { $fs.Dispose() }
}

function Select-ChatBackgroundOpen {
    <#
    The starts in -Open (Step-ChatBackgroundLine) that can still be at work:
    made since -Since - the work dies with the process that ran it - and,
    with -SkipPrint, none a print-mode run made. A shell only with -Shells:
    whether one still runs is the process tree's to say (the overlay's
    Get-ChatShellChildCount), since one ended from the task list leaves no
    mark in the transcript. -SessionDir (Get-ChatSessionDir) holds what ends the
    rest when no notification does:
      workflow  workflows/<run id>.json, which Claude Code writes as a run
                ends - completed, failed or killed - and not before; only
                one written since the start counts, as a resumed run keeps
                its run id. Through Claude Code 2.1.283 an interrupt of the
                turn that started one killed it and wrote no notification;
                2.1.291 lets it run on. A run that ended during that turn
                can go unannounced too. Fifteen here, every one with its
                record.
      agent     subagents/agent-<id>.jsonl, finished (Test-ChatAgentDone).
    Oldest first.
    #>
    param([System.Collections.Specialized.OrderedDictionary]$Open, [datetime]$Since = [datetime]::MinValue, [switch]$SkipPrint,
        [switch]$Shells, [string]$SessionDir)
    if (-not $Open) { return }
    foreach ($t in @($Open.Values)) {
        if ($SkipPrint -and $t.Print) { continue }
        if ($t.At -and $t.At -lt $Since) { continue }
        if ($t.Kind -eq 'shell' -and -not $Shells) { continue }
        if ($SessionDir) {
            if ($t.Kind -eq 'workflow' -and $t.Run) {
                # written since this start: a resumed run keeps its run id, and
                # the record of the run it resumes is there all along. A
                # second's slack for the start's own record, stamped just after
                # the run began.
                $rf = [System.IO.FileInfo]::new((Join-Path (Join-Path $SessionDir 'workflows') "$($t.Run).json"))
                if ($rf.Exists -and (-not $t.At -or $rf.LastWriteTime -ge $t.At.AddSeconds(-1))) { continue }
            }
            if ($t.Kind -eq 'agent' -and (Test-ChatAgentDone (Join-Path (Join-Path $SessionDir 'subagents') "agent-$($t.Id).jsonl") $t.At)) { continue }
        }
        $t
    }
}

# Deferred: DEFERRED.md "A cheaper look at a window's chats"
function Update-ChatBackgroundScan {
    <#
    Get-ChatBackgroundTasks' reading, kept up to date a piece at a time:
    -State (a hashtable kept between calls) holds the transcript's path, how
    far it has been read - always to a line's end - and what is out so far
    (Open, as Step-ChatBackgroundLine keeps it). Each call reads on from
    there a piece at a time until it is -MaxBytes on - up to a piece more -
    and a line longer than a piece on to its end. A line still being
    written, with no newline yet, waits for the next call.
    A transcript that shrank, or another path, is read again from the start.
    Done says every whole line of it has been read. A Cut the caller put in
    it is Step-ChatBackgroundLine's -Cut. The overlay asks every 2 s, on
    the thread the Windows panel draws on, so only the lines that can start
    or end something are parsed at all: each piece is searched as one
    string, and a line is taken out only where a word it needs is in it.
    A piece is 40 KB, or -MaxBytes if less, cut at a line's end, so its
    string stays off the large object heap - 85,000 bytes, 42,500
    characters - which only a full collection frees, and which is left in
    holes rather than compacted: one 8 MB piece, the first look at a long
    chat gone idle, left the overlay's 80 MB bigger through every
    collection after. A line longer than a piece is searched a piece at a
    time, and read whole only if a word is in it.
    #>
    param([hashtable]$State, [string]$Path, [int64]$MaxBytes = 8MB)
    if ($State.Path -ne $Path -or $null -eq $State.Open) {
        $State.Path = $Path; $State.Offset = [int64]0; $State.Open = [ordered]@{}; $State.Done = $false
    }
    $fs = try { Open-ChatRead $Path } catch { $null }   # can vanish mid-scan
    if (-not $fs) { return }
    try {
        $len = $fs.Length
        if ($len -lt $State.Offset) { $State.Offset = [int64]0; $State.Open = [ordered]@{} }
        if ($len -le $State.Offset) { $State.Done = $true; return }
        $null = $fs.Seek($State.Offset, [System.IO.SeekOrigin]::Begin)
        $from = $State.Offset
        $keep = 0   # a word cut in two by a piece's end is whole in the next
        foreach ($w in $script:ChatBackgroundWords) { $keep = [Math]::Max($keep, $w.Length - 1) }
        # never so small that what is kept for a cut word leaves no room to move on
        $buf = [byte[]]::new([int][Math]::Max(4 * $keep, [Math]::Min(40KB, $MaxBytes)))
        $starts = [System.Collections.Generic.SortedSet[int]]::new()
        $at = $State.Offset   # where in the file $buf starts
        $have = 0             # and how much of it is read
        $long = [int64]-1     # where a line longer than a piece starts, while in one
        $hit = $false         # and whether a word is in it so far
        $eof = $false
        while (-not $eof -and $State.Offset - $from -lt $MaxBytes) {
            while ($have -lt $buf.Length) {
                $got = $fs.Read($buf, $have, $buf.Length - $have)
                if ($got -le 0) { $eof = $true; break }
                $have += $got
            }
            $cut = if ($have) { [Array]::LastIndexOf($buf, [byte]10, $have - 1, $have) } else { -1 }
            # nothing but a line still being written
            if ($cut -lt 0 -and $eof) { break }
            $first = 0
            if ($cut -lt 0 -or $long -ge 0) {
                # in a line longer than a piece
                if ($long -lt 0) { $long = $at; $hit = $false }
                $end = if ($cut -lt 0) { $have } else { [Array]::IndexOf($buf, [byte]10, 0, $have) }
                if (-not $hit) {
                    $piece = [System.Text.Encoding]::UTF8.GetString($buf, 0, $end)
                    foreach ($w in $script:ChatBackgroundWords) { if ($piece.IndexOf($w, [StringComparison]::Ordinal) -ge 0) { $hit = $true } }
                }
                if ($cut -lt 0) {
                    [Array]::Copy($buf, $have - $keep, $buf, 0, $keep)
                    $at += $have - $keep
                    $have = $keep
                    continue
                }
                if ($hit) {
                    # read again whole: the one string here that can be big
                    $line = Read-ChatTextAt $fs $long ([int]($at + $end - $long))
                    $null = $fs.Seek($at + $have, [System.IO.SeekOrigin]::Begin)
                    Step-ChatBackgroundLine $State.Open ($line.TrimEnd([char]13)) -Cut:([bool]$State.Cut)
                }
                $long = [int64]-1
                $first = $end + 1
            }
            if ($cut -ge $first) {
                # the lines that hold a start, or an end once anything is
                # out, in the order they were written
                $text = [System.Text.Encoding]::UTF8.GetString($buf, $first, $cut + 1 - $first)
                $starts.Clear()
                foreach ($w in $script:ChatBackgroundWords) {
                    $i = 0
                    while (($i = $text.IndexOf($w, $i, [StringComparison]::Ordinal)) -ge 0) {
                        $null = $starts.Add($text.LastIndexOf([char]10, $i) + 1)
                        $i += $w.Length
                    }
                }
                foreach ($s in $starts) {
                    $e = $text.IndexOf([char]10, $s)
                    if ($e -lt 0) { $e = $text.Length }
                    Step-ChatBackgroundLine $State.Open $text.Substring($s, $e - $s).TrimEnd([char]13) -Cut:([bool]$State.Cut)
                }
            }
            $State.Offset = $at + $cut + 1
            $have -= $cut + 1
            [Array]::Copy($buf, $cut + 1, $buf, 0, $have)
            $at = $State.Offset
        }
        # Done: read to the end of the file, but for a last line still being
        # written - which Claude Code leaves only for a moment, and which
        # would otherwise leave nearly every look at a live chat undone
        $State.Done = $fs.Position -ge $len
    }
    finally { $fs.Dispose() }
}

function Test-ChatPrintLive {
    # Is a print-mode claude of this chat alive - a claude -p going into it
    # right now? While one is, what it starts is not dead work, and a window
    # shown the chat fresh would load it part way. Told by a kind that is not
    # interactive, or by an SDK's entrypoint (sdk-cli, sdk-ts, sdk-py) under
    # the kind interactive: Claude Code 2.1.283 registers a claude -p that
    # way (S38 item 5), whoever started it - a queued run, a phone reply, or
    # someone's own script. An entry naming neither is taken for
    # interactive, as everywhere else.
    param([object[]]$Live, [string]$SessionId)
    foreach ($e in @($Live)) {
        if (-not $e -or [string](Get-ChatField $e 'SessionId') -ne $SessionId) { continue }
        $k = [string](Get-ChatField $e 'Kind')
        if ($k -and $k -ne 'interactive') { return $true }
        if ([string](Get-ChatField $e 'Entrypoint') -cin $script:ChatSdkEntrypoints) { return $true }
    }
    return $false
}

# the files Read-ChatHostFiles last read, by folder and then by file
$script:ChatHostFilesSeen = @{}

# What Format-ChatPickTail writes, anchored, so Enter can take it back off.
# It has to come off: "#1/3" alone was a comment and harmless to leave, but
# "(5d)" in front of it is not - PowerShell would run it as an expression.
$script:ChatTailPattern = '\s*(\([^)]*\))?\s*#\d+/\d+\s*$'
# The same tail with more typed after it. Narrow on purpose - only an age as
# Get-ChatAge writes it - so text in a prompt is never mistaken for one.
$script:ChatMidTailPattern = '\s(?:\((?:now|\d+(?:mo|m|h|d|y))\)\s)?#\d+/\d+(?=\s)'

function Format-ChatPickTail {
    # The decoration every path shares: the age, then where you are in the run.
    # Tab puts this straight into the command line, so Enter strips it again
    # before running - see the Enter handler.
    param([string]$Age, [int]$Index, [int]$Count)
    $t = ''
    if ($Age) { $t = " ($Age)" }
    return "$t #$Index/$Count"
}

#endregion
