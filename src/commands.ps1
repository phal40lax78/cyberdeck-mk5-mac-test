# Cyberdeck Mk.5, src/commands.ps1: dot-sourced by Chat-Session-Agent-Mk5.ps1
# in its turn, never on its own - see the list there.

#region commands --------------------------------------------------------------

function New-ChatqSeq {
    # One past the highest number taken. A number is taken by a job's .json,
    # and by a prompt file in data/queue named for it: a job has that file
    # before its .json - for as long as a chatq editor tab stays open, or its
    # files take to copy - and a number counted from the .json alone went to
    # two jobs, which then shared the one prompt file. Read afresh each time,
    # never from a list read earlier: another process may have queued since.
    # Only open jobs count - the states the lists show - so numbering starts
    # at #1 again once nothing is open; a done job keeps its old number, and
    # Find-ChatqJob prefers the open job when two share one. A prompt file
    # counts while no job's .json claims it (a slot still being filled).
    # A failed job counts for 12 h after it ended, as long as the phone's
    # board shows it: one from weeks ago, in no list, held the numbers past
    # #20 with the queue empty to the eye.
    $max = 0
    $claimed = @{}
    $failedSince = (Get-Date).AddHours(-12)
    foreach ($j in @(Get-ChatqJobs)) {
        $pf = [string](Get-ChatField $j 'promptFile')
        if ($pf) { $claimed[$pf] = $true }
        $open = $j.state -in 'queued', 'running', 'needs-input' -or ($j.state -eq 'failed' -and (ConvertTo-ChatqDate (Get-ChatField $j 'endedAt')) -gt $failedSince)
        if ($open -and [int]$j.seq -gt $max) { $max = [int]$j.seq }
    }
    foreach ($f in @(Get-ChildItem -LiteralPath $script:ChatqQueueDir -Filter '#*' -File -EA SilentlyContinue)) {
        if (-not $claimed[$f.Name] -and $f.Name -match '^#(\d{1,9}) ' -and [int]$Matches[1] -gt $max) { $max = [int]$Matches[1] }
    }
    return $max + 1
}

function Get-ChatqPromptFileName {
    # '#<n> <title>.md', a prompt file's name in data/queue. A done job keeps
    # its file and not its number, so a new job of the same chat can meet its
    # own name there: it is '#1 <title> (2).md' then, (3) and so on, and the
    # number stays. -Own is a slot's file about to be renamed, which is no
    # one else's.
    param([int]$Seq, [string]$Name, [string]$Own)
    $base = "#$Seq $(Get-ChatqSafeName $Name)"
    $file = "$base.md"
    for ($n = 2; $file -ne $Own -and (Test-Path -LiteralPath (Join-Path $script:ChatqQueueDir $file)); $n++) { $file = "$base ($n).md" }
    return $file
}

function ConvertFrom-ChatqWhen {
    # -At 13:00 (today, or tomorrow once that has passed) / -In 90m, 2h, 1d
    param([string]$At, [string]$In)
    if ($In) {
        if ($In -match '^\s*(\d+(?:\.\d+)?)\s*(m|min|h|hr|d)?\s*$') {
            $n = [double]$Matches[1]
            switch -Wildcard ($Matches[2]) {
                'd' { return (Get-Date).AddDays($n) }
                'h*' { return (Get-Date).AddHours($n) }
                default { return (Get-Date).AddMinutes($n) }
            }
        }
        throw "-In '$In': use 90m, 2h or 1d"
    }
    if ($At) {
        $d = [datetime]::MinValue
        if (-not [datetime]::TryParse($At, [ref]$d)) { throw "-At '$At': use a time like 13:00" }
        if ($At -notmatch '\d{4}|/' -and $d -lt (Get-Date)) { $d = $d.AddDays(1) }
        return $d
    }
    return $null
}

function ConvertFrom-ChatqEvery {
    # -Every's schedule, case-blind: 2h / 90m (15 minutes or more), daily
    # 09:00, weekdays 09:00 (Mon-Fri), mon,thu 09:00 (three-letter days).
    # Times are local. Returns @{ Text; Minutes; Days; Time }: Text is the
    # schedule as stored (normalised), Minutes an interval's length, Days
    # (DayOfWeek numbers) and Time (a TimeSpan) the rest. Throws the line
    # chatq prints. Pure.
    param([string]$Text)
    $use = "-Every '$Text': use 2h or 90m (15 minutes or more), daily 09:00, weekdays 09:00 or mon,thu 09:00"
    $s = ([string]$Text).Trim().ToLower()
    if ($s -match '^(\d{1,4})\s*(m|h)$') {
        $n = [int]$Matches[1]
        $unit = $Matches[2]
        $min = if ($unit -eq 'h') { $n * 60 } else { $n }
        if ($min -lt 15) { throw "-Every '$Text': 15 minutes is the shortest" }
        return [pscustomobject]@{ Text = "$n$unit"; Minutes = $min; Days = $null; Time = $null }
    }
    if ($s -notmatch '^(daily|weekdays|[a-z]{3}(?:\s*,\s*[a-z]{3})*)\s+(\d{1,2}):(\d{2})$') { throw $use }
    $what = $Matches[1]
    $h = [int]$Matches[2]
    $m = [int]$Matches[3]
    if ($h -gt 23 -or $m -gt 59) { throw $use }
    $names = 'sun', 'mon', 'tue', 'wed', 'thu', 'fri', 'sat'
    if ($what -eq 'daily') { $days = 0..6; $label = 'daily' }
    elseif ($what -eq 'weekdays') { $days = 1..5; $label = 'weekdays' }
    else {
        $days = @($what -split '\s*,\s*' | ForEach-Object { [array]::IndexOf($names, $_) } | Select-Object -Unique)
        if ($days -contains -1) { throw $use }
        # Monday first, each once
        $days = @($days | Sort-Object { ([int]$_ + 6) % 7 })
        $label = ($days | ForEach-Object { $names[$_] }) -join ','
    }
    [pscustomobject]@{ Text = ('{0} {1:00}:{2:00}' -f $label, $h, $m); Minutes = $null; Days = [int[]]$days; Time = [timespan]::new($h, $m, 0) }
}

function Get-ChatqEveryNext {
    # The first time the schedule falls after $After: an interval adds its
    # length, the others take the next listed day's time on the local clock,
    # so a clock change moves nothing in the schedule. Pure.
    param($Every, [datetime]$After)
    if ($Every.Minutes) { return $After.AddMinutes($Every.Minutes) }
    for ($d = 0; $d -le 7; $d++) {
        $at = $After.Date.AddDays($d).Add($Every.Time)
        if ($at -gt $After -and [int]$at.DayOfWeek -in $Every.Days) { return $at }
    }
}

function Add-ChatqRepeat {
    <#
    A job with an 'every' has ended (Complete-ChatqJob, done or failed): the
    next copy goes in the queue - the same chat, the prompt as its file
    reads now (or, for a job queued with chatq -Use, the saved prompt as it
    is now while it still exists), mode, model and config dir - for the
    schedule's next time after now, or after the job's own notBefore when
    that is later. A run
    that came late (the PC slept) so queues one copy for the next slot, never
    one per slot missed. A cancelled run ends the series, and so does a chat
    that is gone; chatqrm on the waiting copy does too. The ended job keeps
    the id of the copy it made (repeatNext), so one run again by chatqrun
    does not start a second series while that copy is still open.
    #>
    param($Job, [string]$Why)
    $text = [string](Get-ChatField $Job 'every')
    if (-not $text -or $Job.state -notin 'done', 'failed') { return }
    if ($Why -like 'cancelled*' -or [string](Get-ChatField (Get-ChatField $Job 'result') 'reason') -like 'cancelled*') { return }
    $prior = [string](Get-ChatField $Job 'repeatNext')
    if ($prior) {
        $p = Find-ChatqJob $prior -Exact
        if ($p -and $p.state -in 'queued', 'running', 'needs-input') { return }
    }
    # an older run of the series, run again by chatqrun after a newer copy was
    # made, has no repeatNext of its own: an open job of the same chat and
    # schedule is that series still going
    $open = @(Get-ChatqJobs | Where-Object {
            $_.id -ne $Job.id -and $_.state -in 'queued', 'running', 'needs-input' -and
            [string]$_.sessionId -eq [string]$Job.sessionId -and [string]$_.provider -eq [string]$Job.provider -and
            [string](Get-ChatField $_ 'every') -eq $text })
    if ($open.Count) { return }
    $say = { param($t) Write-ChatqJobLog "#$($Job.seq) repeats: $t $($script:ChatqDot) $($Job.title)" }
    try {
        $every = ConvertFrom-ChatqEvery $text
        $row = Get-ChatqRowById ([string]$Job.sessionId) ([string]$Job.provider) ([string](Get-ChatField $Job 'path')) ([string](Get-ChatField $Job 'cwd'))
        $prompt = if ($row) { Read-ChatqPrompt $Job } else { $null }
        # a series made with chatq -Use follows the saved prompt, while it is there
        $use = [string](Get-ChatField $Job 'use')
        $saved = if ($use) { Find-ChatqSavedPrompt $use }
        if ($saved) { $prompt = $saved.Text }
        if (-not $row -or -not $prompt) { & $say 'not queued - its chat or its prompt is gone'; return }
        $from = Get-Date
        $nb = ConvertTo-ChatqDate (Get-ChatField $Job 'notBefore')
        if ($nb -and $nb -gt $from) { $from = $nb }
        # run early from the console's When (Set-ChatqJobWhen): a schedule by
        # the clock counts from the slot it left, or that slot sends it again;
        # an interval counts from now
        $slot = if (-not $every.Minutes) { ConvertTo-ChatqDate (Get-ChatField $Job 'repeatFrom') }
        if ($slot -and $slot -gt $from) { $from = $slot }
        $next = Get-ChatqEveryNext $every $from
        $rset = @{ every = $every.Text }
        if ($use) { $rset.use = $use }
        # a series for spare quota stays one (chatq -WhenSpare)
        $spareMin = Get-ChatqSpareMinutes $Job
        if ($spareMin) { $rset.whenSpare = $spareMin }
        $made = New-ChatqJob -Row $row -Prompt $prompt -Mode ([string](Get-ChatField $Job 'mode')) -Model ([string](Get-ChatField $Job 'runModel')) `
            -NotBefore $next -Typed ([string](Get-ChatField $Job 'typed')) -Rule 'repeat' -JobHome ([string](Get-ChatField $Job 'home')) `
            -Set $rset -LogNote "repeat of #$($Job.seq)"
        if ($made.Error) { & $say "not queued - $($made.Error)"; return }
        Set-ChatqProp $Job 'repeatNext' ([string]$made.Job.id)
        [void](Save-ChatqJob $Job -Existing)
        & $say "queued #$($made.Job.seq) for $(Format-ChatqClockTime $next)"
    }
    catch { & $say "not queued - $($_.Exception.Message)" }
}

function Get-ChatqJobInfo {
    # what the run needs to know about the chat: where it ran, in which mode.
    # A Codex chat's sandbox only as a word codex takes: one it does not -
    # 'managed' - is workspace-write, and SandboxUnknown keeps the word for
    # Write-ChatqJobInfo to say (ConvertTo-ChatqCodexSandbox)
    param($Row)
    if ($Row.Provider -eq 'codex') {
        $m = Get-ChatqCodexMeta $Row.Path
        $c = ConvertTo-ChatqCodexSandbox ([string]$m.Sandbox)
        $sb = $c.Sandbox
        return @{
            Cwd = $m.Cwd; Mode = $sb; Sandbox = $sb; SandboxUnknown = $c.Unknown; Network = $m.Network; Model = $m.Model; Effort = $m.Effort; CutOff = $false
            Error = if (-not $m.Cwd) { "can't tell which folder this Codex chat ran in" } else { $null }
        }
    }
    if ($Row.Provider -eq 'antigravity') {
        # The folder is in agy's summaries db (the row's own is the same read,
        # indexed), never in the transcript; the model is the last step's that
        # names one. No mode is recorded, so a run goes as agy starts one.
        $cwd = $null
        # the summaries of the store the chat is in
        $agyStore = Get-ChatAgyStore ([string]$Row.Path)
        $agyHome = if ($agyStore) { $agyStore.Home } else { $script:ChatAgyHome }
        $sum = if ($Row.Id) { (Get-AgySummaries -AgyHome $agyHome)[[string]$Row.Id] }
        if ($sum -and $sum.Cwd) { $cwd = $sum.Cwd }
        elseif ($Row.PSObject.Properties['Cwd'] -and $Row.Cwd) { $cwd = [string]$Row.Cwd }
        $model = if ($Row.Path -and (Test-Path -LiteralPath $Row.Path)) { Find-ChatqTailMatch $Row.Path '"model"\s*:\s*"([^"]+)"' }
        return @{
            Cwd = $cwd; Mode = 'default'; Sandbox = $null; Network = $false; Model = $model; CutOff = $false
            Error = if (-not $cwd) { "can't tell which folder this Antigravity chat ran in" } else { $null }
        }
    }
    if ($Row.Provider -eq 'copilotcli') {
        # the folder is in workspace.yaml (the row's own is the same read,
        # indexed); the model is the last event's that names one. No mode is
        # recorded, so a run goes as copilot starts one.
        $cwd = (Read-CopilotCliWorkspace ([string]$Row.Path))['cwd']
        if (-not $cwd -and $Row.PSObject.Properties['Cwd'] -and $Row.Cwd) { $cwd = [string]$Row.Cwd }
        $model = if ($Row.Path -and (Test-Path -LiteralPath $Row.Path)) { Find-ChatqTailMatch $Row.Path '"(?:selectedModel|model)"\s*:\s*"([^"]+)"' }
        return @{
            Cwd = $cwd; Mode = 'default'; Sandbox = $null; Network = $false; Model = $model; CutOff = $false
            Error = if (-not $cwd) { "can't tell which folder this Copilot CLI chat ran in" } else { $null }
        }
    }
    $m = Get-ChatqClaudeMeta $Row.Path $Row.Group
    return @{
        Cwd = $m.Cwd; Mode = if ($m.Mode) { $m.Mode } else { 'default' }; Model = $m.Model
        CutOff = [bool]($m.LastTurn -and ($m.LastTurn.Limit -or $m.LastTurn.Overloaded)); Sandbox = $null; Network = $false
        Error = if (-not $m.Exists) { 'that chat''s transcript is gone' }
        elseif (-not $m.Cwd) { "can't tell which folder this chat ran in - its recorded folder no longer exists" }
        else { $null }
    }
}

#region the job core ------------------------------------------------------------
# What chatq, chatqrm, chatqrun and chatqlog do to jobs, apart from what they
# print: the overlay's console does the same things from a window, where
# there is no console to print to and no editor to wait on. Nothing here
# writes to the host or starts the watcher.

function New-ChatqJobSlot {
    # A new job's number, id and file names, and its prompt file, written
    # now with the header alone: that file holds the number (New-ChatqSeq)
    # until the job's .json does. Its folder is made now too, and holds the
    # id the same way; Register-ChatqJob removes it again if no file went
    # in. Both are taken holding data/job-numbers.lock, so a shell, the
    # overlay and the watcher never take one number, or one id, between
    # them; a lock not had within 3 s takes them without it, rather than
    # make no job. A caller that gives the job up removes the prompt file
    # and the folder, and the number is free again.
    # An id is the time to the second and the chat's first four hex digits;
    # one already taken - two jobs for one chat inside a second, which the
    # console can make - gets -2, -3.
    param($Row, [string]$Title)
    New-ChatqDir $script:ChatqQueueDir
    $take = {
        $seq = New-ChatqSeq
        $name = if ($Title) { $Title } else { [string]$Row.Title }
        $hex = if ($Row.Id) { ([string]$Row.Id).Substring(0, [Math]::Min(4, ([string]$Row.Id).Length)) } else { [guid]::NewGuid().ToString('N').Substring(0, 4) }
        $base = '{0}-{1}' -f (Get-Date).ToString('yyyyMMdd-HHmmss'), $hex
        $id = $base
        for ($n = 2; (Test-Path -LiteralPath (Join-Path $script:ChatqQueueDir "$id.json")) -or (Test-Path -LiteralPath (Join-Path $script:ChatqQueueDir $id)); $n++) { $id = "$base-$n" }
        # no run of dashes survives into the comment, so no title can close it early
        $safe = $name -replace '-{2,}', '-'
        $file = Get-ChatqPromptFileName $seq $name
        $slot = [pscustomobject]@{
            Seq = $seq; Id = $id; File = $file; Path = (Join-Path $script:ChatqQueueDir $file); Dir = (Join-Path $script:ChatqQueueDir $id)
            Header = "<!-- chatq: prompt for '$safe' ($($Row.Provider)). Everything after this comment is sent as it is when the limit resets. Save and close the tab to queue it; leave it empty to cancel. -->`n`n"
        }
        New-ChatqDir $slot.Dir
        Save-ChatqText $slot.Path $slot.Header
        $slot
    }
    try { return (Invoke-ChatqLocked $script:ChatqSeqLockPath $take) }
    catch { if ($_.Exception.Message -notlike '* is held by another process') { throw } }
    return (& $take)
}

function New-ChatqJobRecord {
    # The job as data/queue/<id>.json holds it. Pure: nothing is written.
    # -Resolve: how Resolve-ChatqTarget picked the chat, when it did.
    # -JobHome: the config dir the chat lives under, when the caller knows it
    # better than this process's environment does - $null for the default
    # one. Left out, the environment's is taken.
    param($Slot, $Row, $Info, [string]$Kind = 'prompt', [string]$Mode, [string]$Model, $NotBefore,
        [switch]$First, [switch]$SendNow, [string]$Typed, $Resolve, [string]$Rule, [string]$Title, $JobHome)
    $jobHomeGiven = $PSBoundParameters.ContainsKey('JobHome')
    [pscustomobject][ordered]@{
        v = 1
        # set before the prompt, when the files went in - the chat a re-pick
        # lands on does not rename the folder they are in
        id = $Slot.Id
        seq = $Slot.Seq
        provider = $Row.Provider
        sessionId = $(if ($Row.Id) { $Row.Id } else { $null })
        title = $(if ($Title) { $Title } else { $Row.Title })
        group = $Row.Group
        path = $(if ($Row.Path) { $Row.Path } else { $null })
        cwd = $Info.Cwd
        # only when the user set one: pointing CLAUDE_CONFIG_DIR at the default
        # makes Claude look for .claude.json inside it, where it never lives
        home = if ($jobHomeGiven) { if ($JobHome) { [string]$JobHome } else { $null } }
        elseif ($Row.Provider -eq 'codex') { $env:CODEX_HOME }
        # agy has no config-dir variable of its own: its home is found, not chosen
        elseif ($Row.Provider -eq 'antigravity') { $null }
        elseif ($Row.Provider -eq 'copilotcli') { $env:COPILOT_HOME }
        else { $env:CLAUDE_CONFIG_DIR }
        chatWhen = $Row.When
        typed = $(if ($Typed) { $Typed } else { $null })
        rule = $(if ($Resolve) { $Resolve.Rule } elseif ($Rule) { $Rule } else { $null })
        score = $(if ($Resolve) { $Resolve.Score } else { $null })
        runnerUp = if ($Resolve -and $Resolve.RunnerUp) { $Resolve.RunnerUp.Title } else { $null }
        kind = $Kind
        promptFile = $Slot.File
        # for a Codex chat a sandbox word: the job's own pick, while sandbox
        # below stays the chat's (Get-ChatqCodexRunSandbox)
        mode = if ($Mode) { $Mode } else { $null }
        modeAtQueue = $Info.Mode
        # the chat's own model - what the probe asks with - and, apart from it,
        # the one -Model asked this run to use
        model = $Info.Model
        runModel = if ($Model) { $Model.Trim() } else { $null }
        first = if ($First) { Get-ChatqStamp } else { $null }
        sandbox = $Info.Sandbox
        network = $Info.Network
        notBefore = if ($NotBefore) { ([datetime]$NotBefore).ToUniversalTime().ToString('o') } else { $null }
        state = 'queued'
        attempts = 0
        retryAs = 'full'
        # set when the watcher itself turned the job into a "continue" (limit or
        # 529 mid-run); only then is it dropped if the chat moved on meanwhile.
        # Not the auto-continue setting, and not what auto means below.
        autoContinue = $false
        # true for the continue auto-continue queued for a chat the limit cut
        # off (src/auto-continue.ps1), with that cut-off's id past its chat -
        # its limit record's uuid (Get-ChatqCutId)
        auto = $false
        cutUuid = $null
        deferUntil = $null
        # why it waits till deferUntil: vscode, auto-continue's hold for a
        # chat open in a VS Code panel; background, a command the chat's own
        # process started (the watcher adds deferSince and deferNote); in-use,
        # its tab in front of you at the handover; unset, a chat that was busy
        deferWhy = $null
        deferredSince = $null
        busyAlerted = $false
        createdAt = Get-ChatqStamp
        startedAt = $null
        endedAt = $null
        runnerPid = $null
        result = $null
        history = @([pscustomobject]@{ at = (Get-ChatqStamp); state = 'queued'; why = 'added' })
        # sent as Next from the console: a chat busy in VS Code is looked at
        # again every 30 s rather than every 5 minutes
        sendNow = [bool]$SendNow
        # the effort a Codex chat last ran at, for the words beside its model
        # (Format-ChatqRunCarry) - never sent; a Claude chat's is read at
        # its run's start instead (Get-ChatqRunCarry)
        effortAtQueue = if ($Info.Effort) { [string]$Info.Effort } else { $null }
        # the word a Codex chat's sandbox read that codex does not take -
        # 'managed' - while sandbox above holds the workspace-write it runs
        # in: kept so the run can say so in jobs.log (Get-ChatqCodexRunSandbox)
        sandboxUnknown = if ($Info.SandboxUnknown) { [string]$Info.SandboxUnknown } else { $null }
    }
}

function Register-ChatqJob {
    # Saved, with what the prompt links to in data/queue - an image pasted in
    # the editor tab - brought into its folder, and a line in jobs.log.
    # Returns the files it has and those it could not take in. -NoLinks: the
    # prompt's links are left as text and bring nothing in - a prompt typed
    # on the phone, where nobody at the PC chose a file.
    # -LogNote: more for the jobs.log line - auto-continue's "auto - limit
    # 12:40, resets 13:00"
    param($Job, [switch]$NoLinks, [string]$LogNote)
    Save-ChatqJob $Job
    $missed = if ($NoLinks) { @() } else { @(Sync-ChatqAttachments $Job) }
    $files = @(Get-ChatqAttachments $Job)
    # the folder New-ChatqJobSlot made to hold the id, which the .json holds
    # now; only while empty - Delete refuses a folder with anything in it
    if (-not $files) { try { [System.IO.Directory]::Delete((Get-ChatqAttachDir $Job), $false) } catch {} }
    Write-ChatqJobLog "#$($Job.seq) queued ($($Job.kind)$(if ($LogNote) { ", $LogNote" })$(if ($files) { ", $($files.Count) file$(if ($files.Count -ne 1) { 's' })" })) $($script:ChatqDot) $($Job.title)"
    return [pscustomobject]@{ Files = $files; Missed = $missed }
}

function Format-ChatqNewChatTitle {
    # A new chat's name from its prompt's first line. A control or format
    # character - an ESC or BEL pasted in - becomes a space: the name goes to
    # the console, jobs.log and claude --name. Pure.
    param([string]$Prompt)
    return Format-ChatTitle (((Get-ChatqPromptStats $Prompt).First) -replace '[\p{Cc}\p{Cf}]', ' ') 60
}

function Get-ChatqNewChatTarget {
    <#
    A brand-new Claude chat in -Cwd, before its first run makes it: the row
    and info New-ChatqJob takes for any chat. Its session id is chosen now
    and handed to claude --session-id on the first run (spike S25), so its
    transcript's path is known from the start; -Title names it, else the
    prompt's first line. -Cwd as given, made absolute against the process's
    folder - chatq resolves a relative one against the shell's first.
    -Provider antigravity: a chat agy makes, and names, when its first run
    starts - the row has no id and no path yet (Save-ChatqAgyChat gives the
    job both once the init line has said), and the chat's group is its
    folder's name, as the index's Describe has it.
    -Provider copilotcli: its id is chosen now, as Claude's, and handed to
    copilot --session-id, so its events.jsonl's path is known from the start.
    Returns @{ Error; Row; Info }. Writes nothing.
    #>
    param([string]$Cwd, [string]$Title, [string]$Prompt, [string]$Provider = 'claude')
    $dir = if ($Cwd) { try { [System.IO.Path]::GetFullPath($Cwd) } catch { $null } } else { $null }
    # C:\ stays C:\ - as a working folder C: is wherever that drive last was
    if ($dir -and $dir -ne [System.IO.Path]::GetPathRoot($dir)) { $dir = $dir.TrimEnd('\', '/') }
    if (-not $dir -or -not (Test-Path -LiteralPath $dir -PathType Container)) {
        return [pscustomobject]@{ Error = "no such folder: $Cwd"; Row = $null; Info = $null }
    }
    if (-not $Title) { $Title = Format-ChatqNewChatTitle $Prompt }
    if ($Provider -eq 'antigravity') {
        $row = [pscustomobject]@{
            Provider = 'antigravity'; Id = $null; Title = $Title; Group = (Split-Path $dir.TrimEnd('\', '/') -Leaf); When = $null; Path = $null
        }
        $info = @{ Cwd = $dir; Mode = 'default'; Model = $null; CutOff = $false; Sandbox = $null; Network = $false; Error = $null }
        return [pscustomobject]@{ Error = $null; Row = $row; Info = $info }
    }
    $sid = [guid]::NewGuid().ToString()
    if ($Provider -eq 'copilotcli') {
        $row = [pscustomobject]@{
            Provider = 'copilotcli'; Id = $sid; Title = $Title; Group = (Split-Path $dir.TrimEnd('\', '/') -Leaf); When = $null
            Path = (Join-Path (Join-Path (Join-Path $script:ChatCopilotCliHome 'session-state') $sid) 'events.jsonl')
        }
        $info = @{ Cwd = $dir; Mode = 'default'; Model = $null; CutOff = $false; Sandbox = $null; Network = $false; Error = $null }
        return [pscustomobject]@{ Error = $null; Row = $row; Info = $info }
    }
    $slug = Get-ChatSlug $dir
    $row = [pscustomobject]@{
        Provider = 'claude'; Id = $sid; Title = $Title; Group = $slug; When = $null
        Path = (Join-Path (Join-Path (Join-Path $script:ChatClaudeHome 'projects') $slug) "$sid.jsonl")
    }
    $info = @{ Cwd = $dir; Mode = 'default'; Model = $null; CutOff = $false; Sandbox = $null; Network = $false; Error = $null }
    return [pscustomobject]@{ Error = $null; Row = $row; Info = $info }
}

function Get-ChatqModelRefusal {
    # Why -Model cannot name a model, or $null: a model's name has no space,
    # quote or %. One typed with them could never reach an npm claude.cmd
    # (Get-ChatqCmdArgRefusal), and is turned away as it is queued rather
    # than failing the run hours later. Pure.
    param([string]$Model)
    $m = ([string]$Model).Trim()
    if ($m -and $m -match '[\s"%]') { return "-Model '$m': a model's name holds no space, quote or %" }
    return $null
}

function Get-ChatqModeRefusal {
    # Why a job for a chat of -Provider cannot run in -Mode, or $null: a
    # Codex chat's mode is its sandbox, one of the three words codex takes,
    # and a Claude chat's is never one of those. An older chatq stored a
    # Claude mode for a Codex job and the run ignored it; now it is turned
    # away as it is given. None given is the chat's own. Pure.
    param([string]$Provider, [string]$Mode)
    $m = ([string]$Mode).Trim()
    if (-not $m) { return $null }
    if ($Provider -eq 'codex' -and $m -cnotin $script:ChatqCodexSandboxes) {
        return "a Codex chat runs in a sandbox - -Sandbox read-only, workspace-write or danger-full-access - not in mode $m"
    }
    # agy takes three: its own default, plan and accept-edits. Nothing runs
    # with no asking at all (bypassPermissions), and the run would fail on any
    # other word (New-ChatqRunLaunch), so it is turned away here instead.
    if ($Provider -eq 'antigravity') {
        if ($m -cin $script:ChatqCodexSandboxes) { return "$m is a Codex sandbox - an Antigravity chat takes -Mode" }
        if ($m -cnotin @($script:ChatProviders['antigravity'].Modes.Keys)) { return "an Antigravity chat takes -Mode default, plan or acceptEdits - not $m" }
        return $null
    }
    # copilot takes its default, --plan and --allow-all-tools
    if ($Provider -eq 'copilotcli') {
        if ($m -cin $script:ChatqCodexSandboxes) { return "$m is a Codex sandbox - a Copilot CLI chat takes -Mode" }
        if ($m -cnotin @($script:ChatProviders['copilotcli'].Modes.Keys)) { return "a Copilot CLI chat takes -Mode default, plan or bypassPermissions - not $m" }
        return $null
    }
    if ($Provider -ne 'codex' -and $m -cin $script:ChatqCodexSandboxes) {
        return "$m is a Codex sandbox - a Claude chat takes -Mode"
    }
    return $null
}

function New-ChatqJob {
    <#
    A job from a chat already picked, a prompt and files, in one call and
    without a word to the host - what chatq does once it knows the chat,
    and what the console does on Send. Returns @{ Error; Code; Job; Files;
    Missed }: Error is the line chatq prints, and nothing is left behind.
    Code: provider, kind, empty, info, copy, model, mode. The watcher is not
    started. -Mode: a permission mode for a Claude chat, a sandbox word for
    a Codex one (Get-ChatqModeRefusal).
    -Sources: what Read-ChatqAttachSources gives, or @{ Files; Images }.
    -MoveSources: those files are the console's staged copies; they move in.
    -Kind new, with -Cwd and no -Row: a brand-new chat in that folder
    (Get-ChatqNewChatTarget), Claude's unless -Provider antigravity or
    copilotcli;
    -Title names it, or the prompt's first line does.
    -JobHome: the chat's config dir, $null for the default one (see
    New-ChatqJobRecord). -NoLinks: the prompt's links pull no files in -
    text from the phone, where nobody at the PC chose a file: every "]("
    in it is written "]\(", which no markdown link reads, so neither the
    first sync nor the watcher's before it sends finds one. A link added
    later at the PC (chatq <n>) works as in any job.
    -Set: fields put on the job before it is saved - auto-continue's auto,
    cutUuid, deferUntil and deferWhy - so no watcher ever reads it without
    them. -LogNote goes on its jobs.log line. A job into a phone-made chat
    Claude has not titled yet takes the neutral title it runs under
    (Get-ChatqHeldTitle).
    #>
    param($Row, [string]$Prompt, [ValidateSet('prompt', 'continue', 'new')][string]$Kind = 'prompt', $Info,
        [string]$Mode, [string]$Model, $NotBefore, [switch]$First, [switch]$SendNow, $Sources, [switch]$MoveSources,
        [string]$Typed, $Resolve, [string]$Rule, [string]$Title, [string]$Cwd, $JobHome, [switch]$NoLinks,
        [hashtable]$Set, [string]$LogNote, [string]$Provider)
    $fail = { param($c, $t) [pscustomobject]@{ Error = $t; Code = $c; Job = $null; Files = @(); Missed = @() } }
    $no = Get-ChatqModelRefusal $Model
    if ($no) { return & $fail 'model' "$no - nothing queued" }
    if ($Kind -eq 'new') {
        $nt = Get-ChatqNewChatTarget -Cwd $Cwd -Title $Title -Prompt $Prompt -Provider $(if ($Provider) { $Provider } else { 'claude' })
        if ($nt.Error) { return & $fail 'info' $nt.Error }
        if (-not ([string]$Prompt).Trim()) { return & $fail 'empty' 'empty prompt - nothing queued' }
        $Row = $nt.Row
        $Info = $nt.Info
        $Title = $Row.Title
        if (-not $Rule) { $Rule = 'new' }
    }
    if (-not $Row -or $Row.Provider -notin 'claude', 'codex', 'antigravity', 'copilotcli') {
        return & $fail 'provider' "only a Claude, Codex, Antigravity or Copilot CLI chat can take a prompt - nothing can resume a $(if ($Row) { $Row.Provider } else { 'missing' }) chat"
    }
    $no = Get-ChatqModeRefusal $Row.Provider $Mode
    if ($no) { return & $fail 'mode' "$no - nothing queued" }
    $hasFiles = $Sources -and (@($Sources.Files | Where-Object { $_ }).Count -or $Sources.Image -or ($Sources -is [hashtable] -and @($Sources['Images']).Count))
    if ($Kind -eq 'continue' -and $hasFiles) { return & $fail 'kind' '-Continue sends "continue" and nothing else - give the files with -Prompt instead' }
    if ($Kind -ne 'continue' -and -not ([string]$Prompt).Trim()) { return & $fail 'empty' 'empty prompt - nothing queued' }
    if (-not $Info) { $Info = Get-ChatqJobInfo $Row }
    if ($Info.Error) { return & $fail 'info' $Info.Error }
    # a phone-made chat Claude has not titled yet keeps its neutral title
    if ($Kind -ne 'new' -and -not $Title) {
        $held = Get-ChatqHeldTitle $Row
        if ($held) {
            $Title = $held
            $Set = if ($Set) { $Set.Clone() } else { @{} }
            $Set['titleHeld'] = $true
        }
    }
    $slot = New-ChatqJobSlot $Row $Title
    # the files before the prompt: one that cannot be copied stops the job
    # before anything of it is written, and gives its number back
    if ($hasFiles) {
        try { $null = Save-ChatqAttachSources $slot.Dir $Sources -Move:$MoveSources }
        catch {
            Remove-Item -LiteralPath $slot.Path -Force -EA SilentlyContinue
            return & $fail 'copy' "a file could not be copied - nothing queued: $($_.Exception.Message)"
        }
    }
    if ($NoLinks -and $Kind -ne 'continue') { $Prompt = ([string]$Prompt).Replace('](', ']\(') }
    Save-ChatqText $slot.Path ($slot.Header + $(if ($Kind -eq 'continue') { $script:ChatqContinueText } else { $Prompt }))
    $homeArg = @{}
    if ($PSBoundParameters.ContainsKey('JobHome')) { $homeArg['JobHome'] = $JobHome }
    $job = New-ChatqJobRecord $slot $Row $Info -Kind $Kind -Mode $Mode -Model $Model -NotBefore $NotBefore -First:$First -SendNow:$SendNow -Typed $Typed -Resolve $Resolve -Rule $Rule -Title $Title @homeArg
    if ($Set) { foreach ($k in @($Set.Keys)) { Set-ChatqProp $job $k $Set[$k] } }
    $reg = Register-ChatqJob $job -NoLinks:$NoLinks -LogNote $LogNote
    # the neutral title outlives the job too (Set-ChatqHeldTitleMark)
    if ($Kind -eq 'new' -and (Get-ChatField $job 'titleHeld')) { Set-ChatqHeldTitleMark ([string]$job.sessionId) $Title }
    return [pscustomobject]@{ Error = $null; Code = $null; Job = $job; Files = $reg.Files; Missed = $reg.Missed }
}

function Get-ChatqRowById {
    <#
    The index's row for a chat known by its id: the console picks chats from
    lists, so nothing fuzzy, and no Sync-ChatIndex on the window's thread.
    A Claude chat not in the index yet - one the limit has just cut off often
    is not - is described from its transcript: -Path, or found by -Cwd and
    id. Hidden (sidechain) chats are not rows. A Codex or Antigravity chat
    not in the index is described from -Path alone, when it is the chat -Id
    names.
    A Claude row whose file is gone is described from the transcript as well:
    Claude Code moves a chat's transcript when its project folder is renamed,
    and the index keeps the old path until it is synced again. Only when no
    transcript is found is that row returned, for its caller to say so.
    #>
    param([string]$Id, [string]$Provider, [string]$Path, [string]$Cwd)
    if (-not $Id) { return $null }
    $stale = $null
    foreach ($r in @(Get-ChatIndex)) {
        if ($r.Id -and $r.Id -eq $Id -and (-not $Provider -or $r.Provider -eq $Provider)) {
            if ($r.Hidden) { return $null }
            if ($r.Provider -ne 'claude' -or ($r.Path -and (Test-Path -LiteralPath $r.Path))) { return $r }
            $stale = $r
            break
        }
    }
    # A Codex or Antigravity chat not in the index is described the same way,
    # but only from its -Path (their transcripts do not move, and are not
    # found by folder and id), and only when it is the chat -Id names.
    $prov = if ($Provider) { $Provider.ToLowerInvariant() } else { 'claude' }
    if ($prov -notin 'claude', 'codex', 'antigravity', 'copilotcli') { return $null }
    $hasPath = [bool]($Path -and (Test-Path -LiteralPath $Path))
    if ($prov -ne 'claude' -and -not $hasPath) { return $null }
    $p = if ($hasPath) { $Path } else { Find-ChatOverlayTranscript $script:ChatClaudeHome $Cwd $Id }
    if (-not $p) { return $stale }
    $f = Get-Item -LiteralPath $p -EA SilentlyContinue
    if (-not $f) { return $stale }
    $rec = try { & $script:ChatProviders[$prov].Describe $f } catch { $null }
    if (-not $rec -or $rec.Hidden -or ($prov -ne 'claude' -and [string]$rec.Id -ne $Id)) { return $stale }
    [pscustomobject]@{
        Provider = $prov; Path = $f.FullName; Size = $f.Length; Mtime = $f.LastWriteTimeUtc.Ticks
        Id = $rec.Id; Title = $rec.Title; Titled = $rec.TitleSource; Group = $rec.Group; Hidden = $false
        When = $(if ($rec.When) { $rec.When.ToString('o') } else { $null }); First = @($rec.First); Last = @($rec.Last)
    }
}

function New-ChatqRemovedMark {
    # A waiting continue about to be removed marks the cut-off it was for as
    # answered, so auto-continue does not queue it again. An auto job's
    # marker is there from before its job; one you queued, or a prompt a run
    # left at the limit (retryAs), has none, and the next scan put it back
    # within seconds. The marker's path when this made it, for the caller to
    # take away where the job stays; $null where the chat's last turn is no
    # cut-off, or there is a marker already. Never throws.
    param($Job, [string]$By)
    if ([string]$Job.state -ne 'queued' -or ([string](Get-ChatField $Job 'kind') -ne 'continue' -and [string](Get-ChatField $Job 'retryAs') -ne 'continue')) { return $null }
    if ([string](Get-ChatField $Job 'provider') -notin '', 'claude') { return $null }
    $path = [string](Get-ChatField $Job 'path')
    if (-not $path) { return $null }
    try {
        $last = Get-ChatqLastTurn $path
        if (-not $last -or -not ($last.Limit -or $last.Overloaded)) { return $null }
        $sid = [string](Get-ChatField $Job 'sessionId')
        $cut = [pscustomobject]@{ Id = $sid; LimitUuid = [string]$last.Uuid; At = $last.At }
        $key = Get-ChatqCutKey $cut
        if (-not $key) { return $null }
        $utc = { param($x) if ($x) { $x.ToUniversalTime().ToString('o') } else { $null } }
        $made = New-ChatqAutoMarker $key ([ordered]@{
                at = (Get-ChatqStamp); answer = 'continue'; source = $By; seq = @($Job.seq); sessionId = $sid; cutUuid = (Get-ChatqCutId $cut)
                cutAt = (& $utc $last.At); resetsAt = $(if ($last.Limit) { & $utc $last.ResetsAt } else { $null }); jobId = [string]$Job.id
                why = $(if ($last.Limit) { 'limit' } else { 'overloaded' })
            })
        if ($made) { return (Join-Path $script:ChatqAutoDir "$key.json") }
    }
    catch {}
    return $null
}

function Remove-ChatqJob {
    # A job and everything it has: its file, prompt, log, and the copies of
    # its files - the originals were never touched - and a run's own
    # settings a watcher that died left (Invoke-ChatqRun). Not a running one.
    param($Job, [string]$By = 'chatqrm')
    # its state as the file has it now, not as the caller read it: the
    # watcher may have started it since
    # found by its id, so the file removed is the job's own, whatever it is
    # named; an id two files hold is no one job, and neither is touched
    $same = @(Get-ChatqJobsById ([string]$Job.id))
    if ($same.Count -gt 1) {
        Write-ChatqJobLog "#$($Job.seq) not removed - its id is in $($same.Count) job files $($script:ChatqDot) $($Job.title)"
        return $false
    }
    if ($same.Count) { $Job = $same[0] }
    $file = Get-ChatqJobPath $Job
    if ($Job.state -eq 'running') { return $false }
    # before its file goes: a scan between the two would queue it again
    $mark = New-ChatqRemovedMark $Job $By
    # its file first, and only on: a reader holding it open (the watcher,
    # a board write) is waited out, as Read-ChatqJson waits - and a file
    # that stays is said, never logged as removed
    for ($try = 1; $try -le 3 -and (Test-Path -LiteralPath $file); $try++) {
        Remove-Item -LiteralPath $file -Force -EA SilentlyContinue
        if (Test-Path -LiteralPath $file) { Start-Sleep -Milliseconds 100 }
    }
    if (Test-Path -LiteralPath $file) {
        if ($mark) { Remove-Item -LiteralPath $mark -Force -EA SilentlyContinue }
        return $false
    }
    foreach ($p in @((Get-ChatqPromptPath $Job), (Join-Path $script:ChatqLogDir "$($Job.id).jsonl"),
            (Join-Path $script:ChatqRunSettingsDir "$($Job.id).json"))) {
        # files only: a job with no promptFile names the queue folder
        if (Test-Path -LiteralPath $p -PathType Leaf) { Remove-Item -LiteralPath $p -Force -EA SilentlyContinue }
    }
    $ad = Get-ChatqAttachDir $Job
    if (Test-Path -LiteralPath $ad) { Remove-Item -LiteralPath $ad -Recurse -Force -EA SilentlyContinue }
    Write-ChatqJobLog "#$($Job.seq) removed by $By (was $($Job.state)) $($script:ChatqDot) $($Job.title)"
    return $true
}

# Deferred: DEFERRED.md "Run reply streamed into the console"
function Get-ChatqLogEntries {
    <#
    What a run did, from data/logs/<id>.jsonl, as @{ Type; Text } in order:
    init, denied, text (a reply), tool, result, error. -MaxBytes reads only
    the log's tail - a long run's stream runs to megabytes, and the console
    reads it on the window's thread. The user's own lines are skipped: they
    are the prompt, and tool output fed back.
    The log is read in 40 KB pieces, and a line is made a string only when
    it is kept: the user's lines - most of a long run's bytes - and lines
    over 1 MB are passed over as bytes. Read whole, a 10 MB log was a 20 MB
    string and its lines besides, on the large object heap.
    #>
    param($Job, [int]$MaxBytes = 0)
    $log = Join-Path $script:ChatqLogDir "$($Job.id).jsonl"
    if (-not (Test-Path -LiteralPath $log)) { return @() }
    $user = '{"type":"user"'
    $utf8 = [System.Text.Encoding]::UTF8
    $lines = [System.Collections.Generic.List[string]]::new()
    # not File.ReadLines: it shares only Read, and a running job's log is held
    # open for writing
    $fs = try { Open-ChatRead $log } catch { return @() }
    try {
        $len = $fs.Length
        $start = if ($MaxBytes -gt 0 -and $len -gt $MaxBytes) { $len - $MaxBytes } else { [int64]0 }
        $cutFirst = $start -gt 0   # the first line of a tail is cut in two
        $buf = [byte[]]::new(40KB)
        $at = $start       # where in the file $buf starts
        $lineAt = $start   # where the line being read starts
        $take = {
            # the line from $lineAt to -End, kept as a string or passed over
            param([int64]$End)
            $n = $End - $lineAt
            if ($cutFirst -or $n -le 0 -or $n -gt 1MB) { return }
            if ($lineAt -ge $at) {
                $off = [int]($lineAt - $at)
                if ($n -ge $user.Length -and $utf8.GetString($buf, $off, $user.Length) -eq $user) { return }
                $lines.Add($utf8.GetString($buf, $off, [int]$n))
                return
            }
            # begun in an earlier piece: read again from its start
            $back = $fs.Position
            try {
                if ($n -ge $user.Length -and (Read-ChatTextAt $fs $lineAt $user.Length) -eq $user) { return }
                $lines.Add((Read-ChatTextAt $fs $lineAt ([int]$n)))
            }
            finally { $null = $fs.Seek($back, [System.IO.SeekOrigin]::Begin) }
        }
        $null = $fs.Seek($start, [System.IO.SeekOrigin]::Begin)
        while (($got = $fs.Read($buf, 0, $buf.Length)) -gt 0) {
            # a byte order mark, as Read-ChatAllText's StreamReader dropped it
            if ($at -eq 0 -and $got -ge 3 -and $buf[0] -eq 0xEF -and $buf[1] -eq 0xBB -and $buf[2] -eq 0xBF) { $lineAt = 3 }
            $i = 0
            while ($i -lt $got -and ($nl = [Array]::IndexOf($buf, [byte]10, $i, $got - $i)) -ge 0) {
                . $take ($at + $nl)
                $cutFirst = $false
                $lineAt = $at + $nl + 1
                $i = $nl + 1
            }
            $at += $got
        }
        # the last line, its newline not yet written
        if ($lineAt -lt $at) { . $take $at }
    }
    catch { }
    finally { $fs.Dispose() }
    $d = $script:ChatqDot
    $out = [System.Collections.Generic.List[object]]::new()
    $add = { param($t, $x) $out.Add([pscustomobject]@{ Type = $t; Text = [string]$x }) }
    $agyPending = @{}   # step_index to the fragments of a step not yet DONE
    $copilotTools = @{}   # Copilot CLI's toolCallId to toolName
    foreach ($line in $lines) {
        $o = try { $line.TrimEnd([char]13) | ConvertFrom-Json } catch { continue }
        switch ($o.type) {
            'system' {
                if ($o.subtype -eq 'init') { & $add 'init' "session $($o.session_id) $d $($o.model) $d $($o.permissionMode) $d Claude Code $($o.claude_code_version)" }
                elseif ($o.subtype -eq 'permission_denied') { & $add 'denied' $o.tool_name }
            }
            'assistant' {
                foreach ($c in @($o.message.content)) {
                    if ($c.type -eq 'text' -and $c.text) { & $add 'text' $c.text }
                    elseif ($c.type -eq 'tool_use') {
                        $arg = if ($c.input.command) { $c.input.command } elseif ($c.input.file_path) { $c.input.file_path } elseif ($c.input.pattern) { $c.input.pattern } else { '' }
                        & $add 'tool' "$($c.name) $(([string]$arg -split "`n")[0])"
                    }
                }
            }
            'result' {
                # Copilot CLI's last line is a result too, with an exitCode
                # where Claude's has none
                if ($o.PSObject.Properties['exitCode']) {
                    $ms = Get-ChatField (Get-ChatField $o 'usage') 'sessionDurationMs'
                    $t = if ($ms) { [TimeSpan]::FromMilliseconds($ms).ToString('hh\:mm\:ss') } else { '' }
                    & $add 'result' "exit $($o.exitCode) $d $t"
                }
                else {
                    $t = if ($o.duration_ms) { [TimeSpan]::FromMilliseconds($o.duration_ms).ToString('hh\:mm\:ss') } else { '' }
                    & $add 'result' "$($o.subtype) $d $($o.num_turns) turns $d $t"
                }
            }
            'session.start' { & $add 'init' "session $(Get-ChatField (Get-ChatField $o 'data') 'sessionId') $d $(Get-ChatField (Get-ChatField $o 'data') 'selectedModel') $d Copilot CLI" }
            'session.resume' { & $add 'init' "session resumed $d $(Get-ChatField (Get-ChatField $o 'data') 'selectedModel') $d Copilot CLI" }
            'assistant.message' {
                $t = [string](Get-ChatField (Get-ChatField $o 'data') 'content')
                if ($t.Trim()) { & $add 'text' $t }
            }
            'tool.execution_start' {
                $cd = Get-ChatField $o 'data'
                $name = [string](Get-ChatField $cd 'toolName')
                $copilotTools[[string](Get-ChatField $cd 'toolCallId')] = $name
                $ca = Get-ChatField $cd 'arguments'
                $arg = Get-ChatField $ca 'command'
                if (-not $arg) { $arg = Get-ChatField $ca 'path' }
                $first = ([string]$arg -split "`n")[0]
                & $add 'tool' $(if ($first) { "$name $first" } else { $name })
            }
            'tool.execution_complete' {
                $cd = Get-ChatField $o 'data'
                $ce = Get-ChatField $cd 'error'
                if ([string](Get-ChatField $ce 'code') -eq 'denied') { & $add 'denied' $copilotTools[[string](Get-ChatField $cd 'toolCallId')] }
                elseif (Get-ChatField $ce 'message') { & $add 'error' (Get-ChatField $ce 'message') }
            }
            'session.error' { & $add 'error' (Get-ChatField (Get-ChatField $o 'data') 'message') }
            'item.completed' {
                if ($o.item.type -eq 'agent_message') { & $add 'text' $o.item.text }
                elseif ($o.item.type -eq 'command_execution') { & $add 'tool' $o.item.command }
            }
            'turn.failed' { & $add 'error' $o.error.message }
            'error' { & $add 'error' $o.message }
        }
        # agy's lines have no type: a string `event` (init, step_update,
        # result) keys them, and a Claude stream_event line, whose `event` is
        # an object, stays Claude's. An agent_response's text arrives as
        # fragments over several lines (Get-ChatqAgyStepText), so a step is
        # shown whole when it is DONE; the stream does not carry the prompt
        # (its user_input step has no text) or a duration worth showing
        # (duration_seconds on a resumed chat counts from the chat's last
        # prompt). A run's end names what Get-ChatqAgyOutcome would: timed
        # out, the error, what agy refused; the result entry closes the run.
        $agyEvent = Get-ChatField $o 'event'
        if ($agyEvent -is [string]) {
            switch ($agyEvent) {
                'init' {
                    $agyPending.Clear()
                    & $add 'init' "session $(Get-ChatField $o 'conversation_id') $d $(Get-ChatField (Get-ChatField $o 'init') 'cwd') $d Antigravity"
                }
                'step_update' {
                    $agyStep = Get-ChatField $o 'step_update'
                    $agyType = [string](Get-ChatField $agyStep 'step_type')
                    if ($agyType -eq 'agent_response') {
                        $agyText = Get-ChatqAgyStepText $agyPending $agyStep
                        if ($agyText) { & $add 'text' $agyText }
                    }
                    elseif ($agyType -eq 'tool') {
                        $agyState = [string](Get-ChatField $agyStep 'state')
                        if ($agyState -eq 'DONE' -or $agyState -eq 'ERROR') {
                            $agyInfo = Get-ChatField $agyStep 'tool_info'
                            $agyParams = Get-ChatField $agyInfo 'parameters'
                            $agyArg = Get-ChatField $agyParams 'CommandLine'
                            if (-not $agyArg) { $agyArg = Get-ChatField $agyParams 'Path' }
                            $agyFirst = ([string]$agyArg -split "`n")[0]
                            $agyName = [string](Get-ChatField $agyStep 'tool_name')
                            & $add 'tool' $(if ($agyFirst) { "$agyName $agyFirst" } else { $agyName })
                            $agyWhy = Get-ChatField (Get-ChatField $agyInfo 'error') 'message'
                            if ($agyState -eq 'ERROR' -and $agyWhy) { & $add 'error' $agyWhy }
                        }
                    }
                }
                'result' {
                    $agyRes = Get-ChatField $o 'result'
                    $agyErr = Get-ChatField $agyRes 'error'
                    if ([string](Get-ChatField $agyRes 'finished_reason') -eq 'print_timeout') { & $add 'error' 'timed out' }
                    elseif ($agyErr) { & $add 'error' $agyErr }
                    foreach ($agyName in @(Get-ChatqAgyDenied $agyRes)) { & $add 'denied' $agyName }
                    & $add 'result' "$(Get-ChatField $agyRes 'status') $d $(Get-ChatField $agyRes 'num_turns') turns"
                }
            }
        }
    }
    return $out.ToArray()
}

#endregion

function Get-ChatqPromptsPath { Join-Path $script:ChatqData 'prompts.json' }

function Get-ChatqSavedPrompts {
    # data/prompts.json as a list of @{ Name; Text; Saved } (Saved a local
    # [datetime] or $null), in file order; none when the file is missing or
    # unreadable
    $o = Read-ChatqJson (Get-ChatqPromptsPath)
    if (-not $o) { return }
    foreach ($p in $o.PSObject.Properties) {
        $text = [string](Get-ChatField $p.Value 'text')
        if ($text.Trim()) { [pscustomobject]@{ Name = $p.Name; Text = $text; Saved = (ConvertTo-ChatqDate (Get-ChatField $p.Value 'saved')) } }
    }
}

function Find-ChatqSavedPrompt {
    # one saved prompt by name, case-blind, or $null
    param([string]$Name)
    return (@(Get-ChatqSavedPrompts) | Where-Object { $_.Name -eq $Name } | Select-Object -First 1)
}

function Read-ChatqEditorSlot {
    # the prompt written in a slot's tab, header left out; left empty, the
    # slot's file and folder go, it is said, and $null comes back
    param($Slot)
    $text = Remove-ChatqPromptHeader ([System.IO.File]::ReadAllText($Slot.Path, [System.Text.Encoding]::UTF8))
    if ($text) { return $text }
    Remove-Item -LiteralPath $Slot.Path -Force -EA SilentlyContinue
    Remove-Item -LiteralPath $Slot.Dir -Recurse -Force -EA SilentlyContinue
    Write-Host '  cancelled - nothing queued' -ForegroundColor DarkGray
    return $null
}

function Write-ChatqCheatSheet {
    Write-Host ''
    Write-Host '  chatq <title> [-Prompt s]   queue a prompt for that chat (no -Prompt: editor)' -ForegroundColor Cyan
    Write-Host '  chatq <title> -Prompt s -Every 2h|daily 09:00|weekdays 09:00|mon,thu 09:00  repeat it on a schedule' -ForegroundColor Cyan
    Write-Host '  chatq <title> -Prompt s -WhenSpare [30]  run it only in the last 30 min (5-120) of the 5h window, if quota is left' -ForegroundColor Cyan
    Write-Host '  chatq <title> -Continue     queue "continue" for a chat the limit cut off' -ForegroundColor Cyan
    Write-Host '  chatq -New <folder> [<name>] [-Prompt s]  queue a prompt for a new chat there (. = this folder)' -ForegroundColor Cyan
    Write-Host '  chatq -New <folder> -Worktree [-Prompt s]  a new chat on a branch of its own, in a worktree beside the repo' -ForegroundColor Cyan
    Write-Host '  chatq [<title>] -AutoContinue ask|on|off|never  what the limit cuts off: ask, continue by itself, or leave' -ForegroundColor Cyan
    Write-Host '  chatq -Reserve 5h=20,week=15|off  keep that % of the usage windows free for you: queued jobs wait' -ForegroundColor Cyan
    Write-Host '  chatq -Checkpoint 90|off    near the usage limit, chats at work write a handoff note the continue quotes' -ForegroundColor Cyan
    Write-Host '  chatq <n>                   open queued prompt n' -ForegroundColor Cyan
    Write-Host '  chatqlist [-Board]          the queue; -Board = live board in VS Code' -ForegroundColor Cyan
    Write-Host '  chatqrm <n> [-Force]        drop a job; -Force cancels a running one' -ForegroundColor Cyan
    Write-Host '  chatqrm -Worktrees          remove the clean worktrees of finished jobs' -ForegroundColor Cyan
    Write-Host '  chatqrun [<n>] [-Now]       requeue n / stop waiting and try now' -ForegroundColor Cyan
    Write-Host '  chatqlog <n>                what a run did' -ForegroundColor Cyan
    Write-Host '  chatnotify                  alerts: toast here, Join or ntfy on the phone' -ForegroundColor Cyan
    Write-Host '  cyberdeck                       every open chat, the queue and usage, always on top' -ForegroundColor Cyan
    Write-Host '  chatconsole                 all of the above in a window: write, drop files, new chats' -ForegroundColor Cyan
    Write-Host ''
    Write-Host '  -WhatIf shows the pick only   -Mode auto|acceptEdits|...   -At 13:00 / -In 2h' -ForegroundColor DarkGray
    Write-Host '  -Sandbox read-only|workspace-write|danger-full-access   a Codex chat''s, in place of -Mode' -ForegroundColor DarkGray
    Write-Host '  -Attach a.png, spec.pdf / -Paste   send files, a screenshot or the clipboard with it' -ForegroundColor DarkGray
    Write-Host '  Tab fills in a title from any part of it, like chatrm: chatq card red<Tab>' -ForegroundColor DarkGray
    Write-Host '  chat = every command, find and delete included' -ForegroundColor DarkGray
    $stamp = Get-ChatBuildStamp
    Write-Host "  Cyberdeck Mk.5 $script:ChatVersion$(if ($stamp) { " ($stamp)" }) $($script:ChatqDot) $script:ChatqScriptPath" -ForegroundColor DarkGray
}

#endregion
