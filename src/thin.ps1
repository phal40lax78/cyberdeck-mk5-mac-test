# Cyberdeck Mk.5, src/thin.ps1: dot-sourced by Chat-Session-Agent-Mk5.ps1
# in its turn, never on its own - see the list there.

# Commands whose work is chatq-cli's (native/overlay/cli). Each is its help,
# its param block - so binding, Tab and Get-Help stay PowerShell's - and one
# line. The param blocks and the exe's own table are held to each other by
# tests/sections/thin.ps1.

function Get-ChatCliPath {
    # The version-stable copy, else this version's own, beside the script.
    # CHATQ_CLI names another exe, for the tests.
    if ($env:CHATQ_CLI) { return $env:CHATQ_CLI }
    $leaf = if ($script:ChatqIsWindows) { 'chatq-cli.exe' } else { 'chatq-cli' }
    $own = $null
    foreach ($v in 'current', $script:ChatVersion) {
        $own = [System.IO.Path]::Combine([string]$script:ChatRoot, 'bin', $v, [string]$script:ChatqNativeTarget, $leaf)
        if (Test-ChatqNativeRunnable $own) { return $own }
    }
    return $own
}

function ConvertTo-ChatCliRequest {
    # The request as JSON: what was typed, and where from. A switch goes as
    # true or false, a list as a list; PowerShell's common parameters stay
    # here.
    param([string]$Command, [System.Collections.IDictionary]$Bound)
    $a = [ordered]@{}
    if ($Bound) {
        foreach ($k in @($Bound.Keys)) {
            if ([System.Management.Automation.PSCmdlet]::CommonParameters -contains $k) { continue }
            $v = $Bound[$k]
            if ($v -is [System.Management.Automation.SwitchParameter]) { $a[$k] = [bool]$v.IsPresent }
            elseif ($v -is [array]) { $a[$k] = [string[]]$v }
            elseif ($v -is [int]) { $a[$k] = [int]$v }
            else { $a[$k] = [string]$v }
        }
    }
    return ([ordered]@{
            v = 1; cmd = $Command; args = $a
            cwd = $ExecutionContext.SessionState.Path.CurrentFileSystemLocation.ProviderPath
            loader = [string]$script:ChatVersion; root = [string]$script:ChatRoot
            claude = [string]$script:ChatClaudeHome
            ps = $(if ($PSVersionTable.PSVersion.Major -ge 6) { 'core' } else { 'desktop' })
        } | ConvertTo-Json -Compress -Depth 4)
}

function Get-ChatCliArgs {
    # The request as arguments: base64url, so no quoting of PowerShell's can
    # change it, and in a file past what a command line holds.
    param([string]$Json)
    $bytes = [System.Text.Encoding]::UTF8.GetBytes($Json)
    $text = [Convert]::ToBase64String($bytes).TrimEnd('=').Replace('+', '-').Replace('/', '_')
    if ($text.Length -le 24000) { return '--req', $text }
    $dir = [System.IO.Path]::Combine([string]$script:ChatRoot, 'data', 'native', 'req')
    [void][System.IO.Directory]::CreateDirectory($dir)
    $file = [System.IO.Path]::Combine($dir, [guid]::NewGuid().ToString('N') + '.json')
    [System.IO.File]::WriteAllBytes($file, $bytes)
    return '--req-file', $file
}

function Write-ChatCliMissing {
    param([string]$Exe, [string]$Why)
    $global:LASTEXITCODE = 1
    # a Mac is told of its own ways, never of Windows: no file, no exec bit,
    # or a download's quarantine
    $said = if (-not $script:ChatIsMac) {
        $leaf = if ($script:ChatqIsWindows) { 'chatq-cli.exe' } else { 'chatq-cli' }
        "$leaf is missing or Windows blocked it (it is not signed). Nothing was done. See 'Windows blocks the program' in the guide, or run chatdoctor."
    }
    elseif ($Why -eq 'no such file') { 'chatq-cli is missing. Nothing was done. Reinstall the extension, or run install.ps1 again.' }
    elseif ($Why -match 'Permission denied') { "$Exe is not executable. Nothing was done. Run: chmod 755 $Exe" }
    else { "macOS did not run $Exe. Nothing was done. If it was downloaded in a browser, run: xattr -d com.apple.quarantine $Exe" }
    Write-Host "  $said" -ForegroundColor Yellow
    Write-Host "  ${Exe}: $Why" -ForegroundColor DarkGray
}

function Invoke-ChatCli {
    # One command run by the exe, which prints; $LASTEXITCODE is its own.
    # Nothing is redirected, so a console stays a console for it: colour, and
    # keys. Captured, its output is UTF-8, which is read as that.
    param([string]$Command, [System.Collections.IDictionary]$Bound)
    Set-StrictMode -Off
    # Windows PowerShell 5.1, under a caller's 'Stop' with errors sent away,
    # throws on a line the exe writes to stderr, and the catch below would
    # call an exe that ran missing
    $ErrorActionPreference = 'Continue'
    # pwsh 7.4+: a caller's $true would add an error of its own to an exit of 1
    $PSNativeCommandUseErrorActionPreference = $false
    if (-not $script:ChatqIsWindows -and -not $script:ChatIsMac) {
        $global:LASTEXITCODE = 1
        Write-Host "  $Command runs on Windows and Mac only for now - not on Linux." -ForegroundColor Yellow
        return
    }
    $exe = Get-ChatCliPath
    if (-not [System.IO.File]::Exists($exe)) { Write-ChatCliMissing $exe 'no such file'; return }
    try { $how = @(Get-ChatCliArgs (ConvertTo-ChatCliRequest $Command $Bound)) }
    catch {
        $global:LASTEXITCODE = 1
        Write-Host "  the request could not be written under $([System.IO.Path]::Combine([string]$script:ChatRoot, 'data', 'native', 'req')) - $($_.Exception.Message). Nothing was done." -ForegroundColor Yellow
        return
    }
    $was = $null
    try {
        try { $was = [Console]::OutputEncoding; [Console]::OutputEncoding = [System.Text.UTF8Encoding]::new($false) } catch {}
        & $exe @how
    }
    catch { Write-ChatCliMissing $exe $_.Exception.Message }
    finally {
        if ($was) { try { [Console]::OutputEncoding = $was } catch {} }
        # the exe removes a request file as it reads it; one it never read
        # holds the command's text
        if ($how[0] -ceq '--req-file') { Remove-Item -LiteralPath $how[1] -Force -EA SilentlyContinue }
    }
}

function Get-ChatCliCompletion {
    # Tab's rows from `chatq-cli complete <What>`; nothing, and silently,
    # where the exe is not there. Its JSON is ASCII, so no encoding is set.
    param([string]$What, [string]$Word)
    Set-StrictMode -Off
    # as in Invoke-ChatCli: the rows stand whatever a caller's preferences are
    $ErrorActionPreference = 'Continue'
    $PSNativeCommandUseErrorActionPreference = $false
    $exe = Get-ChatCliPath
    if (-not [System.IO.File]::Exists($exe)) { return }
    # a Tab is no command: the last one's exit code stays
    $code = $global:LASTEXITCODE
    try {
        $how = Get-ChatCliArgs (ConvertTo-ChatCliRequest 'complete' @{ word = $Word })
        $rows = ((& $exe complete $What @how 2>$null) -join '') | ConvertFrom-Json
    }
    catch { return }
    finally { $global:LASTEXITCODE = $code }
    foreach ($r in $rows) {
        if ($r.value) { [System.Management.Automation.CompletionResult]::new([string]$r.value, [string]$r.text, 'ParameterValue', [string]$r.tip) }
    }
}

function chatqlog {
    <#
    .SYNOPSIS
    What a run did: the reply, the tools it used, how it ended. -Raw for the stream.
    #>
    param([Parameter(Position = 0)][string]$Ref, [switch]$Raw)
    Invoke-ChatCli chatqlog $PSBoundParameters
}

function chatrun {
    <#
    .SYNOPSIS
    Run a long command in the background, past this chat: -Wait, -Stop. Not chatqrun, which starts the queue.
    .PARAMETER Command
    The command, one line. It runs through cmd.exe, hidden, and goes on when the
    chat or this shell ends. Its output goes to data/runs/<id>.log.
    .PARAMETER Name
    A name to refer to it by.
    .PARAMETER Cwd
    The folder to run it in; this shell's by default.
    .PARAMETER Wait
    A run's number, id or name: print nothing until it ends, then how it ended.
    The exit code is the run's own (130 stopped, 255 lost).
    .PARAMETER Stop
    A run's number, id or name: end it and its processes.
    .PARAMETER Go
    A run that was asked for (by an MCP tool) and waits for a yes.
    .PARAMETER Refuse
    The same, to say no.
    #>
    param([Parameter(Position = 0)][string]$Command, [string]$Name, [string]$Cwd = (Get-Location).ProviderPath, [string]$Stop, [string]$Wait, [string]$Go, [string]$Refuse)
    Invoke-ChatCli chatrun $PSBoundParameters
}

function chatruns {
    <#
    .SYNOPSIS
    The runs chatrun started: the open ones and those that ended in the last day.
    .PARAMETER All
    Every run, not just the last day's.
    .PARAMETER Json
    The same as JSON.
    #>
    param([switch]$All, [switch]$Json)
    Invoke-ChatCli chatruns $PSBoundParameters
}

function chatconsole {
    <#
    .SYNOPSIS
    The queue beside the overlay's panel: what waits, runs and was cut off, and a prompt into a new chat.
    .DESCRIPTION
    The console is a column beside the overlay's panel, as tall as the panel,
    on the side with more room; the panel stays. It is the queue: a search box
    over one list under its projects - the jobs, VS Code's tasks and the chats
    cut off by the limit (Continue, or Continue all - ahead of the prompts
    waiting). A search looks in every chat too; a chat picked opens its card
    on the panel, to write to it there. A project's + queues a prompt into a
    new chat. A job's box has its outcome, a waiting job's When (Now, Next in
    line, In turn), Cancel and Requeue; a bin on its row removes it.
    It closes with what opened it: the queue button on the panel's bar, the
    tray menu, or Ctrl+Alt+Shift+Q with the column in front (behind another
    window the key brings it forward). Alt+F4 closes it too. Esc never does:
    it shuts the open box, else clears the search. Open or closed is
    remembered, and folding Panel view or hiding the panel takes the column
    with it.
    This starts the overlay if it is not running. Windows only.
    #>
    Invoke-ChatCli chatconsole
}

function chatusage {
    <#
    .SYNOPSIS
    Tokens and turns per day or per project, read from the transcripts.
    .DESCRIPTION
    Adds up what Claude Code's transcripts record for each reply - input and
    output tokens, the cache written and the cache read, and the turns (one
    per reply) - for each of the last days, with a total line. The way
    ccusage does, but from the transcripts this tool already reads. Subagent
    work is counted: it is real spend. A reply Claude Code wrote twice counts
    once. Days are your local days.
    There is no dollar cost: prices change, and a figure that was right when
    this was written is wrong a month on. Multiply by the price you pay.
    Claude only for now: Codex rollouts carry token counts too, but this
    does not read them yet.
    .PARAMETER Days
    How many days back, today included. 7 by default.
    .PARAMETER ByProject
    One line per project folder instead of per day - most useful with
    -AllProjects.
    .PARAMETER AllProjects
    Every project rather than the one this directory belongs to.
    .PARAMETER Provider
    claude (the default) or codex; codex has no figures yet and says so.
    .EXAMPLE
    chatusage
    .EXAMPLE
    chatusage -Days 30 -ByProject -AllProjects
    .LINK
    chatdigest
    #>
    param(
        [ValidateRange(1, 3650)][int]$Days = 7,
        [switch]$ByProject,
        [switch]$AllProjects,
        [ValidateSet('claude', 'codex')][string[]]$Provider
    )
    Invoke-ChatCli chatusage $PSBoundParameters
}

function chatrm {
    <#
    .SYNOPSIS
    Delete a local AI chat - into the Recycle Bin, on a Mac the Trash.
    .DESCRIPTION
    A whole id is unambiguous, so it deletes outright. A title, or part of an
    id, can match several chats, so those are walked one by one.

    Titles match on substring, so part of a title is a search, not a choice.
    A single match found that way is shown in full and asked about before
    anything goes - and at the prompt, Enter fills the title in the way Tab
    would instead of running, so the whole of it is on screen before a second
    Enter acts on it. A title typed in full deletes as it always did, and
    -Force skips the asking entirely.

    Tab fills in the whole argument - title or id, quoted or not - from the
    index that chatfind keeps warm; run chatindex to rebuild it.

    Every AI's chat goes to the Recycle Bin or the Trash and nowhere else,
    with what it leaves beside it. A chat the bin will not take is kept, and
    that is said; nothing is ever deleted for good. Its entries also come out
    of the history files its AI keeps for all chats (Claude's and Codex's
    history.jsonl, Codex's session_index.jsonl, Gemini CLI's logs.json), every
    other line left as it was.

    A chat in use is kept: a Claude chat working, open in a terminal or with
    background work; a Codex thread open in Codex, written in the last minute
    or still needed by a fork; an Antigravity chat open in agy. A Copilot CLI
    chat is deleted in Copilot CLI, with /session delete.
    .PARAMETER Target
    One or more ids (part of one is fine), or a chat title.
    .PARAMETER Provider
    Limit to claude, copilot, codex, gemini or antigravity. Defaults to all of
    them.
    .PARAMETER Force
    Skip the confirmation prompts. Part of an id then takes every chat it
    matches, as part of a title does.
    .PARAMETER AllProjects
    Match titles from every project rather than the one this directory belongs
    to. Ids always reach any project.
    .PARAMETER NoWait
    Say whether the window is safe to reload and return, instead of waiting.
    By default, while a VS Code window is up, chatrm waits after deleting until
    nothing in this project's chats has been written for a minute, then says
    the window is safe to reload. A reload restarts the extensions, so one
    taken mid-answer loses that answer. The wait blocks the shell; Ctrl+C
    stops it and deletes nothing back.
    .PARAMETER WaitForIdle
    The default now; still accepted, so scripts that pass it keep working.
    .PARAMETER DropJobs
    A chat with a prompt queued for it by chatq is kept, and the job named.
    -DropJobs drops those jobs first - cancelling one that is running and
    waiting for it to stop - and then deletes.
    .EXAMPLE
    chatrm 44e899d3
    .EXAMPLE
    chatrm "Review uncommitted changes"
    .LINK
    chatfind
    .LINK
    chatarchive
    #>
    param(
        [Parameter(Position = 0, ValueFromRemainingArguments)][string[]]$Target,
        [string[]]$Provider,
        [switch]$Force,
        [switch]$AllProjects,
        [switch]$NoWait,
        [switch]$WaitForIdle,
        [switch]$DropJobs
    )
    Invoke-ChatCli chatrm $PSBoundParameters
    # the window writes some of a deleted chat back: watched for
    if (Test-Path -LiteralPath $script:ChatTombPath) { Start-ChatGhostWatch }
}

function chatarchive {
    <#
    .SYNOPSIS
    Put a local AI chat out of the way without losing it; chatrestore brings
    it back.
    .DESCRIPTION
    A Claude chat and its leftovers move to data/archive/, with a manifest of
    where each came from; a Codex thread goes through codex archive. Copilot
    chats have an archive of their own in VS Code, Gemini CLI chats are not
    archived yet (chatrm deletes one) and Antigravity CLI chats are kept
    (chatrm deletes one, through agy). A chat at work is kept: a
    Claude chat working or open in a terminal, a Codex thread written in the
    last minute or with a turn that has not ended. An idle Claude chat open
    in a VS Code window is archived and its tab asked to close, as chatrm
    does; where no window names its tab it is kept.

    Picks its chats as chatrm does: a whole id outright, a title by substring,
    shown in full and asked about when only part of it was typed, and Tab
    fills in the whole argument from the index.
    .PARAMETER Target
    One or more ids (part of one is fine), or a chat title.
    .PARAMETER Provider
    Limit to claude, copilot, codex, gemini or antigravity. Defaults to all of
    them; a Copilot, Gemini CLI or Antigravity chat is named and kept.
    .PARAMETER Force
    Skip the confirmation prompts. Part of an id then takes every chat it
    matches, as part of a title does.
    .PARAMETER AllProjects
    Match titles from every project rather than the one this directory belongs
    to. Ids always reach any project.
    .PARAMETER NoWait
    Say whether the window is safe to reload and return, instead of waiting
    for this project's chats to go quiet, as chatrm does.
    .PARAMETER WaitForIdle
    The default; accepted, as chatrm accepts it.
    .PARAMETER DropJobs
    A chat with a prompt queued for it by chatq is kept, and the job named.
    -DropJobs drops those jobs first, then archives.
    .PARAMETER OlderThan
    Days, 1 to 3650. Archives the Claude chats whose transcript has not been
    written for more than that many days, before Claude Code's own cleanup
    (cleanupPeriodDays in its settings.json, 30 unless set) deletes them. The
    target is optional with it, and narrows the chats by title as usual. The
    chats are listed, oldest first, and one question covers them all; -Force
    skips it. Claude chats only: Codex and Copilot keep their own, and Gemini
    CLI and Antigravity chats are not archived.
    .PARAMETER WhatIf
    With -OlderThan, list the chats and change nothing.
    .EXAMPLE
    chatarchive 44e899d3
    .EXAMPLE
    chatarchive "Parser rewrite"
    .EXAMPLE
    chatarchive -OlderThan 25
    .LINK
    chatrestore
    .LINK
    chatrm
    #>
    param(
        [Parameter(Position = 0, ValueFromRemainingArguments)][string[]]$Target,
        [string[]]$Provider,
        [switch]$Force,
        [switch]$AllProjects,
        [switch]$NoWait,
        [switch]$WaitForIdle,
        [switch]$DropJobs,
        [ValidateRange(1, 3650)][int]$OlderThan,
        [switch]$WhatIf
    )
    Invoke-ChatCli chatarchive $PSBoundParameters
    if (Test-Path -LiteralPath $script:ChatTombPath) { Start-ChatGhostWatch }
}

function chatrestore {
    <#
    .SYNOPSIS
    Bring back a chat that chatarchive put away. With nothing typed, list
    the archive.
    .DESCRIPTION
    A Claude chat moves back to where it was, leftovers and all, and shows up in
    the panel after a window reload. A Codex thread goes through codex
    unarchive. Nothing with messages in it is written over. Tab completes the
    archived titles.
    .EXAMPLE
    chatrestore
    .EXAMPLE
    chatrestore 'Parser rewrite'
    .LINK
    chatarchive
    #>
    param([Parameter(Position = 0, ValueFromRemainingArguments)][string[]]$Target)
    Invoke-ChatCli chatrestore $PSBoundParameters
}

function chatclean {
    <#
    .SYNOPSIS
    Delete ghost chats - transcripts that hold no messages at all - and list
    again the Claude chats Claude Code left out of its lists.
    .DESCRIPTION
    Clicking a chat in the VS Code list after its transcript was deleted makes
    the extension write the session back as a stub: a title line, a mode line,
    nothing else. Those stubs then show up as ghost rows, and clicking them
    again makes more. This finds and removes them.

    A file counts as empty only if it is under 64 KB AND contains no user or
    assistant message at all, so a real chat can never match. What goes, goes
    to the Recycle Bin or the Trash, as chatrm's does.

    First, every Claude chat a claude -p run hid from Claude Code's lists by
    its tail is listed again, with the one line a run into it adds as it ends
    - for chats hidden before 0.8.1, or by a watcher that died mid-run. A chat
    in use is left, and said; run chatclean again once it is idle.
    .PARAMETER Force
    Delete every ghost found without asking.
    .EXAMPLE
    chatclean
    #>
    param([Parameter(Position = 0)][string[]]$Provider, [switch]$Force)
    Invoke-ChatCli chatclean $PSBoundParameters
    if (Test-Path -LiteralPath $script:ChatTombPath) { Start-ChatGhostWatch }
}

$script:ChatRunCompleter = {
    param($cmd, $param, $word)
    Get-ChatCliCompletion runs $word
}
# -ParameterName takes one name
foreach ($chatRunParam in 'Stop', 'Wait', 'Go', 'Refuse') { Register-ArgumentCompleter -CommandName chatrun -ParameterName $chatRunParam -ScriptBlock $script:ChatRunCompleter }
Remove-Variable chatRunParam -EA SilentlyContinue
Register-ArgumentCompleter -CommandName chatrestore -ParameterName Target -ScriptBlock {
    param($cmd, $param, $word)
    Get-ChatCliCompletion archived $word
}
