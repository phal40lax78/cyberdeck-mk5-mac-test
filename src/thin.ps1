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

$script:ChatRunCompleter = {
    param($cmd, $param, $word)
    Get-ChatCliCompletion runs $word
}
# -ParameterName takes one name
foreach ($chatRunParam in 'Stop', 'Wait', 'Go', 'Refuse') { Register-ArgumentCompleter -CommandName chatrun -ParameterName $chatRunParam -ScriptBlock $script:ChatRunCompleter }
Remove-Variable chatRunParam -EA SilentlyContinue
