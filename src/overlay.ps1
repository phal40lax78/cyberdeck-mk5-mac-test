# Cyberdeck Mk.5, src/overlay.ps1: dot-sourced by Chat-Session-Agent-Mk5.ps1
# in its turn, never on its own - see the list there.

#region overlay: the command ---------------------------------------------------

function Test-ChatOverlayAlive {
    return (Test-ChatqLockHeld $script:ChatOverlayLockPath)
}

function Test-ChatOverlayAutoStart {
    # on a system with a panel to draw, unless cyberdeck -AutoStart off -
    # on by default on Windows (Get-ChatOverlayConfig), so a missing
    # config.json, or one with no such key, reads as on there too. One that
    # is there but does not read is off: it may be the file that says off,
    # and a panel nobody wanted is worse than one not started.
    if (-not $script:ChatqIsWindows -and -not $script:ChatIsMac) { return $false }
    if (Test-Path -LiteralPath $script:ChatqConfigPath) {
        $cfg = Read-ChatqJson $script:ChatqConfigPath
        if ($null -eq $cfg) { return $false }
        return [bool](Get-ChatOverlayConfig $cfg).autoStart
    }
    return [bool](Get-ChatOverlayConfig).autoStart
}

function Test-ChatOverlayVsCodeOnly {
    # cyberdeck -AutoStart vscode: autoStart kept as that word, which
    # every other reader takes as on - [bool] of a non-empty string, as
    # config.rs's flag and the extension do - so a VS Code window starts the
    # overlay and a shell's start (Start-ChatShellDuties, Test-ChatShellDuty)
    # leaves it be.
    Set-StrictMode -Off
    if (-not (Test-Path -LiteralPath $script:ChatqConfigPath)) { return $false }
    $cfg = Read-ChatqJson $script:ChatqConfigPath
    return ("$($cfg.overlay.autoStart)" -eq 'vscode')
}

function Start-ChatOverlayAuto {
    <#
    The overlay started if it should be and is not running: what a new shell
    and every VS Code window (the extension, through setup.js) do as they
    open. Prints exactly one line for the caller to read - started, running,
    off (not to start here, -AutoStart off, no chatq-overlay.exe for this
    version, or closed by hand since this sign-in) or failed - and nothing else, so the launch's own words are
    kept off stdout. Those words say why a launch failed, so they go to
    overlay.log instead: nobody sees a shell's start or the extension's call.
    A close by hand is off rather than a word of its own: the extension
    takes these four, and to it both mean the same - nothing to start.
    #>
    $say = 'failed'
    $why = $null
    try {
        if (-not (Test-ChatOverlayAutoStart)) { $say = 'off' }
        elseif (Test-ChatOverlayAlive) { $say = 'running' }
        # the x, the tray's Quit or cyberdeck -Stop, since this sign-in:
        # closed until the next, or until cyberdeck starts it
        elseif (Test-ChatOverlayClosedByHand) { $say = 'off' }
        else {
            # Write-Host is the information stream: taken apart from what
            # the launch returns
            $out = @(Start-ChatOverlayProcess 6>&1)
            $said = @($out | Where-Object { $_ -is [System.Management.Automation.InformationRecord] } | ForEach-Object { ([string]$_.MessageData).Trim() } | Where-Object { $_ })
            $ok = @($out | Where-Object { $_ -isnot [System.Management.Automation.InformationRecord] })
            if ($ok.Count -and $ok[-1] -eq $true) { $say = 'started' }
            # no chatq-overlay.exe for this version: nothing to start, said
            # once a version in overlay.log (Start-ChatOverlayProcess), not a failure
            elseif ($script:ChatOverlayNoExe) { $say = 'off' }
            else { $why = if ($said.Count) { $said -join ' / ' } else { 'the launch gave no reason' } }
        }
    }
    catch { $say = 'failed'; $why = $_.Exception.Message }
    if ($say -eq 'failed') { Write-ChatOverlayLog "auto-start failed: $why" }
    Write-Output $say
}

function ConvertFrom-ChatOverlayHotkey {
    <#
    'Ctrl+Alt+Shift+O' -> @{ Mods; Vk; Text } for RegisterHotKey, and 'none'
    -> $null. Throws on anything it cannot read, so a typo shows when it is
    set rather than when the overlay next starts.
    #>
    param([string]$Text)
    $t = ([string]$Text).Trim()
    if (-not $t -or $t -eq 'none') { return $null }
    $mods = 0
    $vk = $null
    foreach ($p in @($t -split '\+' | ForEach-Object { $_.Trim() })) {
        if ($p -match '^(ctrl|control)$') { $mods = $mods -bor 2 }
        elseif ($p -eq 'alt') { $mods = $mods -bor 1 }
        elseif ($p -eq 'shift') { $mods = $mods -bor 4 }
        elseif ($p -match '^win(dows)?$') { $mods = $mods -bor 8 }
        elseif ($p -match '^f([1-9]|1[0-9]|2[0-4])$') { $vk = 0x6F + [int]$Matches[1] }
        elseif ($p -match '^[a-z]$') { $vk = [int][char]$p.ToUpperInvariant() }
        elseif ($p -match '^[0-9]$') { $vk = 0x30 + [int]$p }
        else { throw "cannot read '$p' in hotkey '$t' - use e.g. Ctrl+Alt+Shift+O, Ctrl+Win+F9 or none" }
    }
    if ($null -eq $vk) { throw "hotkey '$t' names no key - e.g. Ctrl+Alt+Shift+O" }
    if (-not $mods) { throw "hotkey '$t' needs Ctrl, Alt, Shift or Win with the key" }
    return @{ Mods = $mods; Vk = $vk; Text = $t }
}

function Get-ChatOverlayLaunch {
    <#
    How a hidden PowerShell starts the Rust host where the exe cannot be its
    own launcher: @{ Exe; Args; Command }. Windows PowerShell, which every
    Windows has. The command carries the environment it needs, and a failure
    before the log function exists still reaches the log. CHATQ_OVERLAY marks
    the process as the overlay's - no key bindings, no watches - and stays,
    for every process it starts to inherit. The command starts the exe -UiExe
    first, before anything is loaded, so it keeps the caller's environment
    and starts as fast as ever, keeps its process, then loads the loader and
    runs Watch-ChatOverlayRustStart: an exe that exits before it takes the
    lock is a line in overlay.log. The process is hidden and ends with the
    watch. -Open console: the console opens as it starts - a command left for
    it now would be swept away as it takes its lock. A Mac is started by the
    exe's launcher alone.
    #>
    param([string]$Path = $script:ChatqScriptPath, [ValidateSet('', 'console')][string]$Open = '', [string]$UiExe = '')
    $q = { param($s) "'" + [System.Management.Automation.Language.CodeGeneration]::EscapeSingleQuotedStringContent([string]$s) + "'" }
    $first = '$p = $null; try { $p = Start-Process -FilePath ' + (& $q $UiExe) + ' -ArgumentList ' + (& $q (Get-ChatOverlayRustArgs $Open)) +
    ' -WindowStyle Hidden -WorkingDirectory ' + (& $q ([WildcardPattern]::Escape($HOME))) + ' -PassThru -EA Stop; $null = $p.Handle } catch { $p = $_.Exception.Message }; '
    $pre = '$env:CHATQ_OVERLAY=''1''; '
    foreach ($n in @('HomeEnv', 'ExeEnv' | ForEach-Object { $k = $_; $script:ChatProviders.Values | ForEach-Object { Get-ChatField $_ $k } } | Where-Object { $_ }) + 'CHATQ_GH') {
        $v = [Environment]::GetEnvironmentVariable($n)
        if ($v) { $pre += "`$env:$n=$(& $q $v); " }
    }
    $entry = "[void](Watch-ChatOverlayRustStart `$p -UiExe $(& $q $UiExe) -Open '$Open')"
    $log = Join-Path $script:ChatqLogDir 'overlay.log'
    $cmd = $first + $pre + "try { . $(& $q $Path); Remove-Item -LiteralPath 'env:CHATQ_ALLPARTS' -EA SilentlyContinue; $entry } catch { try { [void][IO.Directory]::CreateDirectory($(& $q $script:ChatqLogDir)); " +
    "[IO.File]::AppendAllText($(& $q $log), (Get-Date).ToString('o') + '  overlay failed to start: ' + `$_.Exception.Message + [char]10) } catch {} }"
    $enc = [Convert]::ToBase64String([System.Text.Encoding]::Unicode.GetBytes($cmd))
    $root = if ($env:SystemRoot) { $env:SystemRoot } else { 'C:\Windows' }
    $exe = Join-Path $root 'System32\WindowsPowerShell\v1.0\powershell.exe'
    return [pscustomobject]@{ Exe = $exe; Args = @('-NoProfile', '-NonInteractive', '-STA', '-EncodedCommand', $enc); Command = $cmd }
}

function Get-ChatOverlayPanelVersion {
    # the version the script on disk says - a restart onto new code is that
    # code's - else this process's own
    $ver = Get-ChatqLoaderVersion $script:ChatqScriptPath
    if (-not $ver) { $ver = $script:ChatVersion }
    return [string]$ver
}

function Get-ChatOverlayPanelLeaf {
    # under bin/<version>/: this system's folder and exe. Literals, not
    # $ChatqNativeTarget: a shell may not have loaded src/watcher.ps1's values
    if ($script:ChatIsMac -and -not $script:ChatqIsWindows) { return 'universal-apple-darwin/chatq-overlay' }
    return 'x86_64-pc-windows-msvc\chatq-overlay.exe'
}

# Deferred: DEFERRED.md "Signing chatq-overlay.exe"
function Get-ChatOverlayPanelExe {
    <#
    The overlay's exe on Windows: chatq-overlay.exe staged beside the script
    under bin/<version>/x86_64-pc-windows-msvc/, as the VSIX puts it there
    and as chatqd is looked for (Get-ChatqNativePath) - the version the
    script on disk says, so a restart onto new code starts the new code's
    exe. Only that one: a checkout's own cargo build is never started, so a
    working-tree build cannot sit unstaged looking like the release -
    powershell -File native\stage.ps1 builds and stages it. On a Mac,
    bin/<version>/universal-apple-darwin/chatq-overlay. '' on any other
    system, or where it is not there - Start-ChatOverlayProcess says so
    (Get-ChatOverlayPanelMissing).
    #>
    if (-not $script:ChatRoot) { return '' }
    if (-not $script:ChatqIsWindows -and -not $script:ChatIsMac) { return '' }
    return (Find-ChatOverlayPanelExe $script:ChatRoot (Get-ChatOverlayPanelVersion))
}

function Get-ChatOverlayExeVersion {
    # what -Path says to --version, `<name> <version>`
    # (native/overlay/src/main.rs, and chatq-cli's): '' where it will not
    # start, says none or has not ended in 10 s, when it is ended
    param([string]$Path, [string]$Name = 'chatq-overlay')
    try {
        $si = New-Object System.Diagnostics.ProcessStartInfo
        $si.FileName = $Path
        $si.Arguments = '--version'
        $si.UseShellExecute = $false
        $si.CreateNoWindow = $true
        $si.RedirectStandardOutput = $true
        $p = [System.Diagnostics.Process]::Start($si)
        $out = $p.StandardOutput.ReadToEndAsync()
        if (-not $p.WaitForExit(10000)) { $p.Kill(); return '' }
        if ($out.Wait(1000) -and $out.Result -match "^$Name (\d+\.\d+\.\d+)") { return $Matches[1] }
    }
    catch {}
    return ''
}

function Find-ChatOverlayPanelExe {
    # the panel's exe for -Version under -Root: the one staged in bin/, else
    # ''. A start (Get-ChatOverlayPanelExe) and a restart onto new code (the
    # Rust host's, through Start-ChatOverlayProcess) both ask here, so they
    # agree.
    param([string]$Root, [string]$Version)
    # a Mac's wants its exec bit too, and is asked its version: it may be put
    # there by hand, and the host one of another version starts restarts on the
    # loader's for ever
    $exe = [System.IO.Path]::Combine($Root, 'bin', $Version, (Get-ChatOverlayPanelLeaf))
    if (-not [System.IO.File]::Exists($exe)) { return '' }
    if ($script:ChatIsMac -and -not $script:ChatqIsWindows -and
        (-not (Test-ChatqNativeRunnable $exe) -or (Get-ChatOverlayExeVersion $exe) -cne $Version)) { return '' }
    return $exe
}

function Get-ChatOverlayPanelMissing {
    <#
    Why there is no overlay for -Version, and what to do: @{ Log; Fix }.
    overlay.log's line, with the paths - on Windows what is there instead too,
    other versions' exes under bin/, a bump nothing staged for - and the
    what-to-do alone, for the shell. Windows: in a git checkout
    native\stage.ps1, which builds and stages it, else the VS Code extension
    or the exe's path (install.ps1 says itself that running it again tries
    again). A Mac's says what was found - no file, no exec bit, one that says
    no version, one of another version - and the one thing that mends it.
    #>
    param([string]$Version)
    $leaf = Get-ChatOverlayPanelLeaf
    $bin = Join-Path ([string]$script:ChatRoot) 'bin'
    $want = Join-Path (Join-Path $bin $Version) $leaf
    $repo = [System.IO.File]::Exists([System.IO.Path]::Combine([string]$script:ChatRoot, 'native', 'overlay', 'Cargo.toml'))
    if ($script:ChatIsMac -and -not $script:ChatqIsWindows) {
        $again = if ($repo) { "Build it again from $($script:ChatRoot): sh native/stage-mac.sh" } else { 'Reinstall the extension, or run install.ps1 again.' }
        $fix = if (-not [System.IO.File]::Exists($want)) { "The overlay's program is missing: $want. $again" }
        elseif (-not (Test-ChatqNativeRunnable $want)) { "$want is not executable. Run: chmod 755 $want" }
        else {
            $says = Get-ChatOverlayExeVersion $want
            if (-not $says) { "macOS did not run $want. If it was downloaded in a browser, run: xattr -d com.apple.quarantine $want" }
            else { "$want is version $says, this copy is $Version. $again" }
        }
        return [pscustomobject]@{ Log = "no overlay for $Version - $fix"; Fix = $fix }
    }
    $others = @(Get-ChildItem -LiteralPath $bin -Directory -EA SilentlyContinue | Where-Object { $_.Name -cne $Version -and [System.IO.File]::Exists((Join-Path $_.FullName $leaf)) } | ForEach-Object { $_.Name })
    $cmd = 'powershell -File native\stage.ps1'
    $had = @()
    if ($others.Count) { $had += "bin has $($others -join ', ')" }
    $fix = if ($repo) { "build and stage it from $($script:ChatRoot): $cmd" } else { "install the VS Code extension, or put chatq-overlay.exe at $want" }
    return [pscustomobject]@{
        Log = "no overlay for $Version - $want is not there$(if ($had.Count) { " and $($had -join '; ')" }) - $fix"
        Fix = $fix
    }
}

function Clear-ChatOverlayHostFuse {
    # cyberdeck started by name: the Rust host's unclean starts forgotten
    # (host-starts.json), so a start asked for always tries - it would
    # otherwise give up at once on the 3 it counted (native/overlay/collect/src/host)
    Remove-Item -LiteralPath (Get-ChatqNativeFile 'host-starts.json') -Force -EA SilentlyContinue
}

function Write-ChatOverlayPsHostNote {
    # Once a version, on Windows and a Mac: config.json's overlay.host ps or
    # shadow, its overlay.panel ps, or CHATQ_RUST_HOST=0 in the shell asks for
    # PowerShell's host or a panel of its own, which are gone - the Rust host
    # is the only one. A log line, not a balloon: nothing is
    # wrong, and config.json (and its vector) stay as they are. The raw
    # words, not Get-ChatOverlayConfig's, which read the default for none.
    # data/native/host-ps-said.json keeps the version said, as
    # panel-missing.json does.
    try {
        if (-not $script:ChatqIsWindows -and -not $script:ChatIsMac) { return }
        $cfg = Get-ChatqConfig
        $o = if ($cfg.PSObject.Properties['overlay'] -and $cfg.overlay) { $cfg.overlay } else { $null }
        $ask = @()
        if ($o -and $o.PSObject.Properties['host']) {
            $w = ([string]$o.host).ToLowerInvariant()
            if ($w -in 'ps', 'shadow') { $ask += "overlay.host $w" }
        }
        if ($o -and $o.PSObject.Properties['panel'] -and ([string]$o.panel).ToLowerInvariant() -eq 'ps') { $ask += 'overlay.panel ps' }
        if ($env:CHATQ_RUST_HOST -eq '0') { $ask += 'CHATQ_RUST_HOST=0' }
        if (-not $ask.Count) { return }
        $path = Get-ChatqNativeFile 'host-ps-said.json'
        $was = Read-ChatqJson $path
        if ($was -and [string]$was.version -ceq [string]$script:ChatVersion) { return }
        Save-ChatqJson $path ([ordered]@{ version = [string]$script:ChatVersion; at = Get-ChatqStamp })
        $here = if ($script:ChatqIsWindows) { 'on Windows since 0.12.0 - the Rust host, chatq-overlay.exe,' } else { 'on a Mac - the Rust host, chatq-overlay,' }
        Write-ChatOverlayLog "$($ask -join ', ') is ignored $here is the only host and panel here" -Always
    }
    catch { Write-ChatOverlayLog "host note: $($_.Exception.Message)" }
}

function Test-ChatOverlayLaunchNative {
    # whether the exe is the launcher: always on a Mac, which has no other
    # start, and on Windows unless CHATQ_ENGINE_LAUNCH=ps
    if (-not $script:ChatqIsWindows) { return [bool]$script:ChatIsMac }
    return (([string]$env:CHATQ_ENGINE_LAUNCH).Trim() -ne 'ps')
}

function Start-ChatOverlayLauncher {
    <#
    The start through the exe itself: -Exe given --launch, which starts it as
    the host, watches it until it holds overlay.lock and logs a start that
    died, so no PowerShell stays for that. $true: the launcher has it - done,
    logged, or still watching after ChatOverlayLauncherMs. $false: start it
    the old way (Get-ChatOverlayLaunch -Rust) - it would not start, which
    PowerShell then tries and logs in Windows' own words, or it ended without
    having started a host (any code but 0, 4 and 5). A Mac has no other way
    to start it: there 4 is $false too, and ChatOverlayLauncherWhy says how
    the launcher ended.
    #>
    param([string]$Exe, [string]$Open = '')
    $script:ChatOverlayLauncherWhy = ''
    if ($script:ChatOverlayLauncherSeam) { return (& $script:ChatOverlayLauncherSeam $Exe $Open) }   # tests
    try {
        # a window to hide on Windows alone: pwsh refuses -WindowStyle off it.
        # A Mac's launcher is given files of its own, not the caller's streams:
        # the extension's call would wait for the whole of its watch
        $how = @{}
        if ($script:ChatqIsWindows) { $how.WindowStyle = 'Hidden' }
        else {
            New-ChatqDir $script:ChatqLogDir
            $how.RedirectStandardOutput = Join-Path $script:ChatqLogDir 'overlay-launch.out'
            $how.RedirectStandardError = Join-Path $script:ChatqLogDir 'overlay-launch.err'
        }
        $p = Start-Process -FilePath $Exe -ArgumentList ((Get-ChatOverlayRustArgs $Open) -replace '^--host', '--launch') @how -WorkingDirectory ([WildcardPattern]::Escape($HOME)) -PassThru -EA Stop
        $null = $p.Handle   # Windows PowerShell 5.1 keeps ExitCode only once the handle is taken
        if (-not $p.WaitForExit($script:ChatOverlayLauncherMs)) { return $true }
        $good = if ($script:ChatqIsWindows) { 0, 4, 5 } else { 0, 5 }
        if ($p.ExitCode -in $good) { return $true }
        $script:ChatOverlayLauncherWhy = "its launcher ended with $($p.ExitCode)"
        return $false
    }
    catch {
        $script:ChatOverlayLauncherWhy = $_.Exception.Message
        return $false
    }
}

function Start-ChatOverlayProcess {
    # just the launch; cyberdeck decides whether one is needed. On Windows and
    # a Mac the Rust host: chatq-overlay (Get-ChatOverlayPanelExe) given
    # --host and the data folder, -Open console as --open console, which takes
    # the same lock. Its start is watched until it holds the lock or exits, by
    # the exe's own launcher (Start-ChatOverlayLauncher), waited for
    # ChatOverlayLauncherMs at most, on Windows else by a hidden PowerShell
    # (Get-ChatOverlayLaunch), never waited for; either way an exe that dies
    # first is a line in overlay.log. No exe for this version starts nothing:
    # one line a version and reason in overlay.log, one at the shell, $false -
    # and ChatOverlayNoExe, for Start-ChatOverlayAuto, which says off for it.
    # A Mac's start that the launcher says failed is one line at both too.
    # -UiExe and -Wpf: ignored, there for the launch text of a copy older
    # than 0.12.0 - the Rust host's restart sent -Wpf.
    param([string]$Open = '', [string]$UiExe = '', [switch]$Wpf)
    $script:ChatOverlayNoExe = $false
    $exe = Get-ChatOverlayPanelExe
    if ($script:ChatOverlaySpawn) { return (& $script:ChatOverlaySpawn $Open $exe 'rust') }   # tests: no real process
    if (-not $script:ChatqIsWindows -and -not $script:ChatIsMac) { return $false }
    Write-ChatOverlayPsHostNote
    if (-not $exe) {
        $ver = Get-ChatOverlayPanelVersion
        $miss = Get-ChatOverlayPanelMissing $ver
        try {
            $said = Get-ChatqNativeFile 'panel-missing.json'
            $was = Read-ChatqJson $said
            # again under one version where the reason is another
            $why = if ($was -and $was.PSObject.Properties['why']) { [string]$was.why }
            if (-not ($was -and [string]$was.version -ceq $ver -and $why -ceq $miss.Log)) {
                Save-ChatqJson $said ([ordered]@{ version = $ver; why = $miss.Log; at = Get-ChatqStamp })
                Write-ChatOverlayLog $miss.Log -Always
            }
        }
        catch { Write-ChatOverlayLog "panel missing note: $($_.Exception.Message)" }
        $script:ChatOverlayNoExe = $true
        $say = if ($script:ChatqIsWindows) { "cannot start the overlay: no chatq-overlay.exe for $ver - $($miss.Fix)" } else { $miss.Fix }
        Write-Host "  $say" -ForegroundColor Yellow
        return $false
    }
    $path = $script:ChatqScriptPath
    if (-not $path -or -not (Test-Path -LiteralPath $path)) {
        Write-Host '  cannot start the overlay: this shell does not know where Chat-Session-Agent-Mk5.ps1 is' -ForegroundColor Yellow
        return $false
    }
    # nothing set in the environment first: the exe gets the caller's
    if (Test-ChatOverlayLaunchNative) {
        $from = 0
        try { $from = (New-Object System.IO.FileInfo (Join-Path $script:ChatqLogDir 'overlay.log')).Length } catch {}
        if (Start-ChatOverlayLauncher $exe $Open) { return $true }
        if (-not $script:ChatqIsWindows) {
            $why = Get-ChatOverlayStartWhy $from
            if (-not $why) { $why = if ($script:ChatOverlayLauncherWhy) { $script:ChatOverlayLauncherWhy } else { 'it would not start' } }
            $say = "The overlay did not start ($why). See data/logs/overlay.log"
            Write-ChatOverlayLog $say -Always
            Write-Host "  $say" -ForegroundColor Yellow
            return $false
        }
    }
    $l = Get-ChatOverlayLaunch $path -Open $Open -UiExe $exe
    # in your home folder, never the caller's, escaped, and -EA Stop, for
    # the reasons in Start-ChatqWatcherProcess: the panel outlives the shell
    # or VS Code that started it, and every copy it restarts into.
    # The Rust host's, where its own launcher could not: the hidden
    # PowerShell starts its exe and watches it
    try {
        Start-Process -FilePath $l.Exe -ArgumentList $l.Args -WindowStyle Hidden -WorkingDirectory ([WildcardPattern]::Escape($HOME)) -EA Stop | Out-Null
    }
    catch {
        Write-Host "  cannot start the overlay: $($_.Exception.Message)" -ForegroundColor Yellow
        return $false
    }
    return $true
}

function Get-ChatOverlayStartWhy {
    # why the launcher's host did not start, from the line it logged past
    # -From bytes of overlay.log (native/overlay/collect/src/host/launch.rs);
    # '' where it logged none
    param([long]$From)
    try {
        $f = [System.IO.File]::Open((Join-Path $script:ChatqLogDir 'overlay.log'), 'Open', 'Read', 'ReadWrite')
        try {
            if ($From -gt 0 -and $From -le $f.Length) { [void]$f.Seek($From, 'Begin') }
            $text = (New-Object System.IO.StreamReader($f, [System.Text.Encoding]::UTF8)).ReadToEnd()
        }
        finally { $f.Dispose() }
        $m = [regex]::Matches($text, '(?m)the Rust host did not start \((.*)\) - cyberdeck tries again\r?$')
        if ($m.Count) { return $m[$m.Count - 1].Groups[1].Value }
    }
    catch {}
    return ''
}

function Start-ChatOverlayHost {
    <#
    What an older copy's restart calls by name: a WPF host's (before 0.12.0,
    the launch text it sends names this, with CHATQ_ALLPARTS set), and a Mac's
    JXA overlay's, through the loader's stand-in of its host's name. Both
    hosts are gone: this starts the Rust host (Start-ChatOverlayProcess),
    returns at once and the process ends. Where that starts nothing, it
    throws what was said, for the launcher's catch to put in overlay.log.
    #>
    param([string]$Open)
    Set-StrictMode -Off
    # Write-Host is the information stream: what the launch said, kept apart from what it returns
    $out = @(Start-ChatOverlayProcess -Open $Open 6>&1)
    $ok = @($out | Where-Object { $_ -isnot [System.Management.Automation.InformationRecord] })
    if ($ok.Count -and $ok[-1] -eq $true) { return }
    $said = @($out | Where-Object { $_ -is [System.Management.Automation.InformationRecord] } | ForEach-Object { ([string]$_.MessageData).Trim() } | Where-Object { $_ })
    throw $(if ($said.Count) { $said -join ' / ' } else { 'the Rust host did not start' })
}

function Get-ChatOverlayRustArgs {
    # the Rust host's command line: --host and the data folder, -Open console
    # as --open console. A trailing \ would escape the closing quote.
    param([string]$Open = '')
    return '--host "' + ([string]$script:ChatqData).TrimEnd('\') + '"' + $(if ($Open) { " --open $Open" })
}

function Start-ChatOverlayRustExe {
    # the Rust host's exe, hidden, in your home folder (as Start-ChatOverlayProcess
    # starts a host): its process, or the message of a start that failed. Never throws.
    param([string]$UiExe, [string]$Open = '')
    if ($script:ChatOverlayRustSpawnSeam) { return (& $script:ChatOverlayRustSpawnSeam $UiExe $Open) }   # tests
    try {
        $p = Start-Process -FilePath $UiExe -ArgumentList (Get-ChatOverlayRustArgs $Open) -WindowStyle Hidden -WorkingDirectory ([WildcardPattern]::Escape($HOME)) -PassThru -EA Stop
        $null = $p.Handle   # Windows PowerShell 5.1 keeps ExitCode only once the handle is taken
        return $p
    }
    catch { return $_.Exception.Message }
}

function Wait-ChatOverlayRustStart {
    <#
    Watches the Rust host's start, -Proc (Start-ChatOverlayRustExe), until it
    holds overlay.lock or ends: '' where the start is good, else why not.
    Good: the lock is held (by it, or by a host already running); it exited 0,
    in its own order (it found one running, or gave up on its own count of
    unclean starts); or it exited otherwise after it had written its start
    to host-starts.json - it took the lock and then died, which its own
    count has. Not: it would not start, it exited before it took the lock (a
    missing DLL, an early panic, a quarantine), or took none in -Ms, and is
    then killed.
    #>
    param($Proc, [int]$Ms = $script:ChatOverlayRustWatchMs)
    if ($Proc -is [string]) { return "it would not start: $Proc" }
    $until = (Get-Date).AddMilliseconds($Ms)
    while ($true) {
        if (Test-ChatOverlayAlive) { return '' }
        if ($Proc.HasExited) {
            $code = [int]$Proc.ExitCode
            if ($code -eq 0) { return '' }
            $st = Read-ChatqJson (Get-ChatqNativeFile 'host-starts.json')
            if ($st -and $st.PSObject.Properties['starts'] -and @($st.starts | Where-Object { [string]$_.pid -eq [string]$Proc.Id }).Count) { return '' }
            return "it exited ($code) before it took the lock"
        }
        if ((Get-Date) -ge $until) { break }
        Start-Sleep -Milliseconds 100
    }
    try { $Proc.Kill() } catch {}
    return "it took no lock in $([Math]::Round($Ms / 1000, 1)) s"
}

function Watch-ChatOverlayRustStart {
    # what the hidden watcher runs (Get-ChatOverlayLaunch -Rust): $true where
    # the Rust host started; else a line in overlay.log - cyberdeck or the
    # next shell tries again - and $false. -UiExe, -Open and -Fallback: ignored,
    # there for the launch text of a copy older than 0.12.0, whose failed
    # start fell back to PowerShell's host.
    param($Proc, [string]$UiExe, [string]$Open = '', [switch]$Fallback)
    $why = Wait-ChatOverlayRustStart $Proc
    if (-not $why) { return $true }
    Write-ChatOverlayLog "the Rust host did not start ($why) - cyberdeck tries again" -Always
    return $false
}

function Stop-ChatOverlay {
    # $true once it has let go of its lock
    if (-not (Test-ChatOverlayAlive)) { return $true }
    Send-ChatOverlayCommand 'stop'
    $until = (Get-Date).AddMilliseconds($script:ChatOverlayStopWaitMs)
    while ((Get-Date) -lt $until) {
        Start-Sleep -Milliseconds 200
        if (-not (Test-ChatOverlayAlive)) { return $true }
    }
    return $false
}

#endregion
