<#
Cyberdeck Mk.5 - find, delete and queue prompts for local AI chats.

INSTALL
    iex (irm https://raw.githubusercontent.com/phal40lax78/cyberdeck-mk5/main/install.ps1)
  or, with this file and the src/ beside it already on disk
    . "$HOME\Tools\Chat-Session-Agent-Mk5\Chat-Session-Agent-Mk5.ps1"
    chatinstall

  The leading dot matters: `. file.ps1` loads the commands into this shell,
  `& file.ps1` or a double-click throws them away again as it exits.

Then type chat for the cheat sheet. Everything else is in README.md.
#>

# Bump this in the same commit that changes behaviour - chatinstall compares it
# against data/version.txt to say whether a reinstall actually landed anything,
# and raw.githubusercontent.com serves a stale copy for minutes after a push, so
# "updated" vs "unchanged" is the only way to tell a real upgrade from the CDN
# handing back what you already had. extension/package.json carries the same
# version: the extension installs this copy by it, and extension/build.js
# refuses to pack the two apart.
$script:ChatVersion = '1.6.48'

# The tool's folder and this file, read here once and never inside a function:
# data/ sits in that folder, and the profile line, the watcher and the overlay
# all load this file by that path. $PSScriptRoot and $PSCommandPath inside a
# function name the file that function is written in, which need not be this
# one. Empty under iex, where no file is behind the code.
$script:ChatRoot = $PSScriptRoot
$script:ChatScriptPath = $PSCommandPath

# The rest is in src/, loaded below in the order the one file had: each
# part's top level runs as it loads, and may use what an earlier one set.
# Dot-sourced into this file's own scope, so everything lands where a
# dot-source of this file puts it.
if (-not $PSScriptRoot) {
    Write-Host '  Cyberdeck Mk.5 loads its parts from src/ beside it, so it has to' -ForegroundColor Yellow
    Write-Host '  be loaded from its file:  . "C:\path\to\Chat-Session-Agent-Mk5.ps1"' -ForegroundColor DarkGray
    return
}
# Said, and the load goes on: the commands are there to say it too
if ($ExecutionContext.SessionState.PSVariable.GetValue('IsLinux')) {
    Write-Host '  Cyberdeck Mk.5 runs on Windows and Mac only for now - not on Linux.' -ForegroundColor Yellow
}
$chatParts = 'core', 'shell', 'providers', 'chatrm', 'discoverability', 'queue', 'live-chats', 'alerts', 'phone', 'phone-extras', 'permit', 'ask', 'phone-down', 'phone-board', 'watcher', 'commands', 'overlay-data', 'overlay', 'auto-continue', 'host-work', 'thin'
# .NET's own file test, not Test-Path: the cmdlet loads a module of its
# own, a few MB a profile's load (below) would not otherwise spend
$chatMissing = @($chatParts | Where-Object { -not [System.IO.File]::Exists([System.IO.Path]::Combine($PSScriptRoot, 'src', "$_.ps1")) })
if ($chatMissing) {
    # before any part loads: half the commands would fail in ways that
    # point nowhere near a missing file
    Write-Host "  Cyberdeck Mk.5: missing from $(Join-Path $PSScriptRoot 'src'): $(@($chatMissing | ForEach-Object { "$_.ps1" }) -join ', ')" -ForegroundColor Yellow
    Write-Host '  the script is this file and the src folder beside it - copy both, or run the installer again, then open a new terminal' -ForegroundColor DarkGray
    Remove-Variable chatParts, chatMissing -EA SilentlyContinue
    return
}
# A profile's load, in a shell a person types in: most such shells never run
# a command of this tool, so they take shell.ps1 alone - a stand-in for each
# command, the aliases, the key handlers and the checks a shell makes as it
# opens - and the rest loads the first time one is used (Enter-ChatShell,
# Import-ChatTool). The same tests as the shell-start duties below, and the
# processes that set CHATQ_ALLPARTS load as before. A profile's
# dot-source only: one at the prompt asks for the tool now, and a profile
# dot-sourcing it into a shell that has it already reloads it whole.
if ($MyInvocation.InvocationName -eq '.' -and -not $env:CHATQ_WATCHER -and -not $env:CHATQ_OVERLAY -and
    -not $env:CHATQ_ALLPARTS -and -not $env:CLAUDECODE -and [Environment]::UserInteractive -and
    $Host.Name -in 'ConsoleHost', 'Visual Studio Code Host' -and
    -not $ExecutionContext.SessionState.InvokeProvider.Item.Exists('function:\Get-ChatqJobs')) {
    # Asked of the session itself, here and below, not through Test-Path and
    # Get-Variable: each cmdlet loads its module, MBs a start like this does
    # not otherwise spend. $PROFILE and its four names read in a try: under
    # StrictMode a shell with none would throw, and the load with it.
    $chatProfile = $ExecutionContext.SessionState.PSVariable.GetValue('PROFILE')
    $chatProfiles = @("$chatProfile") + @(try { $chatProfile.AllUsersAllHosts, $chatProfile.AllUsersCurrentHost, $chatProfile.CurrentUserAllHosts, $chatProfile.CurrentUserCurrentHost } catch {})
    $chatLazy = $MyInvocation.ScriptName -and $chatProfiles -contains $MyInvocation.ScriptName
    Remove-Variable chatProfile, chatProfiles -EA SilentlyContinue
    if ($chatLazy) {
        . ([System.IO.Path]::Combine($PSScriptRoot, 'src', 'shell.ps1'))
        if (Enter-ChatShell) {
            Remove-Variable chatParts, chatMissing, chatLazy -EA SilentlyContinue
            return
        }
    }
    Remove-Variable chatLazy -EA SilentlyContinue
}
# All 21 are looked for above, so a broken copy still shows.
foreach ($chatPart in $chatParts) { . (Join-Path (Join-Path $PSScriptRoot 'src') "$chatPart.ps1") }
Remove-Variable chatParts, chatMissing, chatPart -EA SilentlyContinue
# A copy from before - an overlay restarting itself onto this one, a terminal
# opened before it - starts the overlay with CHATQ_OVERLAY and calls its host
# by name: Start-ChatOverlayHost (src/overlay.ps1) starts the Rust host, and
# the name of the Mac's JXA host, which is gone, is it too. CHATQ_ALLPARTS is
# not asked: that overlay's launch text sets both. A second load in that
# terminal's 10 s wait, which on a PC short of memory may say the overlay did
# not start just before it does.
if ($env:CHATQ_OVERLAY) {
    function Start-ChatOverlayMacHost { Start-ChatOverlayHost }
}
# A PowerShell watcher from before, restarting itself onto these scripts,
# calls its loop by name. There is none: chatqd is started in its place,
# once, unless one holds the lock already, and this process ends.
if ($env:CHATQ_WATCHER) {
    function Invoke-ChatqWatchLoop {
        if (-not (Test-ChatqWatcherAlive)) { [void](Start-ChatqWatcherProcess) }
    }
}

$script:ChatqJobCompleter = {
    param($cmd, $param, $word)
    Get-ChatCliCompletion jobs $word
}
Register-ArgumentCompleter -CommandName chatqrm, chatqrun, chatqlog -ParameterName Ref -ScriptBlock $script:ChatqJobCompleter


# a shell opened after the delete picks the watch back up
if (Test-Path -LiteralPath $script:ChatTombPath) { Start-ChatGhostWatch }

# Run instead of dot-sourced - & file.ps1, powershell -File, a double-click.
# Everything above was defined in a scope about to be thrown away, leaving a
# shell with no chat command and nothing said about why. InvocationName is '.'
# for a real dot-source, at the prompt and from inside a profile alike, and the
# path or '&' otherwise, so this cannot fire on a legitimate load.
if ($MyInvocation.InvocationName -ne '.') {
    Write-Host ''
    Write-Host '  nothing was loaded - this file has to be dot-sourced' -ForegroundColor Yellow
    Write-Host '  a dot and a space in front of the path is the whole difference:' -ForegroundColor DarkGray
    # iex has no file behind it, so PSCommandPath is empty there - printing
    # . "" would be advice nobody can follow, and is how an empty dot-source
    # line ends up pasted into a profile in the first place
    $shown = if ($PSCommandPath) { $PSCommandPath } else { 'C:\path\to\Chat-Session-Agent-Mk5.ps1' }
    Write-Host "      . `"$shown`"" -ForegroundColor Cyan
    Write-Host '  then chatinstall, to have every new shell do it for you' -ForegroundColor DarkGray
    Write-Host ''
}
elseif (-not $env:CHATQ_WATCHER -and -not $env:CHATQ_OVERLAY -and -not $env:CLAUDECODE -and [Environment]::UserInteractive -and
    $Host.Name -in 'ConsoleHost', 'Visual Studio Code Host' -and -not $ExecutionContext.SessionState.PSVariable.GetValue('global:ChatShellLazy') -and
    -not (Test-ChatShellScripted)) {
    # The watcher and the overlay back after a reboot, and the phone's
    # listening (Start-ChatShellDuties). Not in a lazy shell: it ran them as
    # it opened (Enter-ChatShell), and this is its first use loading the tool.
    # Asked of the session, not Get-Variable, which files a miss in $Error.
    # Not in a shell started to run a command (Test-ChatShellScripted).
    if (Test-ChatShellDuty) { Start-ChatShellDuties }
}
