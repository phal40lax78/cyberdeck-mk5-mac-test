# Cyberdeck Mk.5, src/watcher.ps1: dot-sourced by Chat-Session-Agent-Mk5.ps1
# in its turn, never on its own - see the list there.

#region the watcher -----------------------------------------------------------
# One per machine, a hidden PowerShell that loads this same file. It sleeps
# until a queued job's provider is free, checks with a probe, runs the job, and
# exits when nothing is left - unless a phone alert out there can still be
# answered, when it stays to poll for the reply (src/phone.ps1). Nothing is
# registered with the OS: loading the profile starts it again if jobs are
# pending or a reply is awaited, which covers a reboot.

function Get-ChatqLane {
    # What a limit or an overload applies to: the provider, and the account
    # when the job names its own config dir. Two accounts do not share a limit.
    param($Job)
    if ($Job.home) { return "$($Job.provider)|$($Job.home)" }
    return [string]$Job.provider
}

function Format-ChatqLane {
    param([string]$Lane)
    $p, $h = $Lane -split '\|', 2
    $name = if ($p -eq 'copilotcli') { 'Copilot CLI' } else { (Get-Culture).TextInfo.ToTitleCase([string]$p) }
    if ($h) { return "$name ($h)" }
    return $name
}

function Format-ChatqProvider {
    # Claude or Codex, from a provider or a lane - the name an outage's words
    # give, so a Codex outage never says it waits for Claude
    param([string]$Lane)
    $p = ([string]$Lane -split '\|', 2)[0]
    if (-not $p) { $p = 'claude' }
    if ($p -eq 'copilotcli') { return 'Copilot CLI' }
    return (Get-Culture).TextInfo.ToTitleCase($p)
}

function Write-ChatqWatchLog {
    param([string]$Text)
    try {
        Add-ChatqLogLine 'watcher.log' $Text
        if ($script:ChatqForeground) { Write-Host "  $((Get-Date).ToString('HH:mm:ss'))  $Text" -ForegroundColor DarkGray }
    }
    catch {}
}

function Test-ChatqClaudeProcess {
    # Before chatq ends a process it believes is a chat's idle claude: is it
    # one? A registry file can outlive its process and the pid be reused.
    param($Process, $ProcStart)
    if (-not $Process -or $Process.ProcessName -notmatch '^(claude|node)') { return $false }
    # a FILETIME on Windows; macOS writes a date string, which says nothing
    # this comparison could use
    if ([string]$ProcStart -match '^\d{17,}$') {
        try {
            if ([Math]::Abs($Process.StartTime.ToFileTimeUtc() - [int64]$ProcStart) -gt 30000000) { return $false }
        }
        catch {}
    }
    return $true
}

function Complete-ChatqJob {
    # the one way a job leaves the queue for good. -Existing: not for a job
    # removed meanwhile (Set-ChatqJobState), and says whether it ended it
    param($Job, [string]$State, $Result, [string]$Why, [switch]$Existing)
    Set-ChatqProp $Job 'result' $Result
    Set-ChatqProp $Job 'endedAt' (Get-ChatqStamp)
    # its chat's transcript length then: what a phone reply finds written
    # after it is the chat going on since (Get-ChatqMovedOn)
    $endLen = $null
    $endPath = [string](Get-ChatField $Job 'path')
    if ($endPath) { try { $fi = [System.IO.FileInfo]::new($endPath); if ($fi.Exists) { $endLen = [int64]$fi.Length } } catch {} }
    Set-ChatqProp $Job 'endLen' $endLen
    Set-ChatqProp $Job 'runnerPid' $null
    # a repeating job's next copy (Add-ChatqRepeat; chatqd's own is
    # chatq-core's repeat::add). The catch: a job already ended must not throw
    # for want of its next copy (a part set without commands.ps1, say).
    $again = { if ($State -in 'done', 'failed' -and (Get-ChatField $Job 'every')) { try { Add-ChatqRepeat $Job $Why } catch {} } }
    if ($Existing) {
        $moved = Set-ChatqJobState $Job $State $Why -Existing
        if ($moved) { & $again }
        return $moved
    }
    Set-ChatqJobState $Job $State $Why
    & $again
}

# a test's stand-in for setsid
$script:ChatqSetSidSeam = $null

function Send-ChatqWake {
    param([string]$What = 'poke')
    New-ChatqDir $script:ChatqData
    Set-Content -LiteralPath $script:ChatqWakePath -Value $What -Encoding ASCII
}

function Start-ChatqWatcher {
    # A hidden PowerShell of the same flavour, loading this same file. The
    # environment it needs is written into the command itself: a process
    # started this way does not have to share the calling shell's variables.
    # -Wake is what a running watcher is told: 'poke' (look again) or 'now'
    # (chatqrun -Now: stop waiting) - one write, so neither overwrites the other.
    param([string]$Wake = 'poke')
    if (Test-ChatqWatcherAlive) {
        Send-ChatqWake $Wake
        # it may have been on its way out - checked the queue, found nothing,
        # not yet let go of the lock. Give it a moment, then look again.
        Start-Sleep -Milliseconds 1500
        if (Test-ChatqWatcherAlive) { return $true }
    }
    elseif ($Wake -eq 'now') { Send-ChatqWake 'now' }
    if (-not (Start-ChatqWatcherProcess)) { return $false }
    for ($i = 0; $i -lt 40; $i++) {
        Start-Sleep -Milliseconds 250
        if (Test-ChatqWatcherAlive) { return $true }
    }
    # an empty queue ends it at once, so not seeing it is not always a failure
    return (Test-ChatqWatcherAlive)
}

function Get-ChatqCultureArg {
    # this shell's culture as chatqd's --culture takes it (native/SPEC.md 2.11)
    $ci = [System.Globalization.CultureInfo]::CurrentCulture
    $cj = [ordered]@{ name = $ci.Name; timeSep = $ci.DateTimeFormat.TimeSeparator; groupSep = $ci.NumberFormat.NumberGroupSeparator
        groupSizes = @($ci.NumberFormat.NumberGroupSizes) } | ConvertTo-Json -Compress
    return [Convert]::ToBase64String([System.Text.Encoding]::UTF8.GetBytes($cj)).TrimEnd('=').Replace('+', '-').Replace('/', '_')
}

function Get-ChatqWatcherLaunch {
    <#
    How the watcher starts: @{ Exe; Args; Id }. -Native the chatqd to start
    (Get-ChatqWatcherEngine), given the root, the script, the PowerShell this
    runs in, which it uses for every PowerShell it starts, and this shell's
    culture, which it renders times in for life (native/SPEC.md 2.11, 4.1).
    #>
    param([string]$Path = $script:ChatqScriptPath, [Parameter(Mandatory)][string]$Native)
    $b64 = Get-ChatqCultureArg
    # this launch's id: the record it writes before the start, and the ack by
    # which the child deletes it (launch.rs write_pending_id)
    $id = [guid]::NewGuid().ToString()
    $argv = @('watch', '--root', $script:ChatRoot, '--script', $Path, '--ps', (Get-Process -Id $PID).Path, '--culture', $b64, '--launch-id', $id)
    return [pscustomobject]@{ Exe = $Native; Args = $argv; Id = $id }
}

function Start-ChatqWatcherProcess {
    # just the launch: Start-ChatqWatcher decides whether one is needed, and a
    # watcher handing over to a newer copy of itself calls this directly.
    # The watcher is chatqd; where none can start, the reason is said and
    # nothing runs.
    $path = $script:ChatqScriptPath
    if (-not $script:ChatqSpawn -and (-not $path -or -not (Test-Path -LiteralPath $path))) {
        Write-Host '  cannot start the watcher: this shell does not know where Chat-Session-Agent-Mk5.ps1 is' -ForegroundColor Yellow
        return $false
    }
    $eng = Get-ChatqWatcherEngine $path
    # one strike is not the fuse's three, and there is nothing else to start:
    # asked once more, as chatqd's own respawn does
    if ($eng.Why -eq 'a strike was just recorded' -and -not (Test-ChatqNativeFuseBlown $eng.Version)) { $eng = Get-ChatqWatcherEngine $path }
    $why = $eng.Why
    if ($eng.Engine -eq 'native') {
        $started = Start-ChatqNativeProcess (Get-ChatqWatcherLaunch $path -Native $eng.Exe) $eng.Version
        if ($null -ne $started) { return $started }
        $why = "chatqd did not start - see $(Join-Path $script:ChatqLogDir 'chatqd.log')"
    }
    Write-Host "  cannot start the watcher: $why" -ForegroundColor Yellow
    return $false
}

#endregion

#region the native watcher's launch ------------------------------------------
# chatqd, the native watcher (native/SPEC.md), runs from CHATQ_CHATQD when
# that is set; else from R/bin/current/<target>/ when the copy there says
# this version; else from R/bin/<version>/<target>/. The VS Code
# extension, install.ps1 and native/stage.ps1 fill those two folders. The
# decision, its records in data/native/ and the fuse are held equal to
# native/crates/chatq-core/src/launch.rs by the cases in
# native/vectors/launch.json (tests/sections/native.ps1). With no binary a
# launch costs a look for data/native and one for
# bin/ more than it did, and reads and writes nothing.

# the bin/ folder's name, not the compiled triple: both slices of the Mac's
# universal binary say universal-apple-darwin. None on Linux: no watcher
# runs there.
$script:ChatqNativeTarget = if ($script:ChatqIsWindows) { 'x86_64-pc-windows-msvc' } elseif ($script:ChatIsMac) { 'universal-apple-darwin' } else { $null }

function Get-ChatqNativeFile {
    # data/native/<Name>: pending.json, last.json, verified.json, missed.json,
    # fuse.json
    param([string]$Name)
    Join-Path (Join-Path $script:ChatqData 'native') $Name
}

# Deferred: DEFERRED.md "A relative CHATQ_CHATQD"
function Get-ChatqNativePath {
    # Only ever bin/<Version>/, the scripts' version on disk, so new scripts
    # never start an old binary. None when the shell does not know its
    # folder (iex). CHATQ_CHATQD made absolute against the process's folder,
    # not PowerShell's location, as launch.rs's std::path::absolute does:
    # else a relative one would be two binaries to the two launchers.
    param([string]$Version = $script:ChatVersion)
    if ($env:CHATQ_CHATQD) {
        try { return [System.IO.Path]::GetFullPath([System.IO.Path]::Combine([Environment]::CurrentDirectory, $env:CHATQ_CHATQD)) }
        catch { return $env:CHATQ_CHATQD }
    }
    if (-not $script:ChatRoot -or -not $script:ChatqNativeTarget) { return $null }
    $exe = if ($script:ChatqIsWindows) { 'chatqd.exe' } else { 'chatqd' }
    return [System.IO.Path]::Combine([string]$script:ChatRoot, 'bin', $Version, $script:ChatqNativeTarget, $exe)
}

function Get-ChatqNativeStablePath {
    # The version-stable copy native/stage.ps1 keeps beside each bin/<v>/:
    # R/bin/current/<target>/chatqd(.exe), one path for every release, so
    # one firewall rule by path lasts across them (native/SPEC.md 4.2, 4.7).
    # Taken only when it says the loader's version (Get-ChatqWatcherEngine).
    # Deferred: DEFERRED.md "A cargo build over native/target while chatqd runs from it"
    # None where Get-ChatqNativePath would have no folder; launch.rs
    # stable_path.
    if (-not $script:ChatRoot -or -not $script:ChatqNativeTarget) { return $null }
    $exe = if ($script:ChatqIsWindows) { 'chatqd.exe' } else { 'chatqd' }
    return [System.IO.Path]::Combine([string]$script:ChatRoot, 'bin', 'current', $script:ChatqNativeTarget, $exe)
}

function Test-ChatqNativeRunnable {
    # a file there to run: on a Mac its owner exec bit too, which a VSIX
    # does not keep
    param([string]$Path)
    if (-not $Path -or -not (Test-Path -LiteralPath $Path -PathType Leaf)) { return $false }
    return -not ($script:ChatIsMac -and ([string](Get-Item -LiteralPath $Path).UnixMode)[3] -cnotin 'x', 's')
}

function Get-ChatqLoaderVersion {
    # The version of the scripts a launch starts: the loader on disk, read
    # as extension/setup.js readVersion and launch.rs read_loader_version
    # read it (latin1, the first line that begins with it, after CR or LF).
    # Not this process's $script:ChatVersion, which a shell or a watcher
    # loaded before an update and keeps: its restart would pick the old
    # bin/ folder, or none, for the new scripts. $null when it cannot be read.
    param([string]$Path)
    if (-not $Path) { return $null }
    try { $t = [System.IO.File]::ReadAllText($Path, [System.Text.Encoding]::GetEncoding(28591)) }
    catch { return $null }
    $m = [regex]::Match($t, '(?<![^\r\n])\$script:ChatVersion = ''(\d+\.\d+\.\d+)''')
    if ($m.Success) { return $m.Groups[1].Value }
    return $null
}

function Get-ChatqNativeInt {
    # a JSON integer as launch.rs reads one, else $null: a pid or a size
    # written as text, or as 1.0, is none
    param($Value)
    if (($Value -is [int] -or $Value -is [long]) -and $Value -ge 0) { return [long]$Value }
    return $null
}

function ConvertTo-ChatqNativeStamp {
    # a stamp as it was written: pwsh 7's ConvertFrom-Json makes it a
    # [datetime], which [string] would give back in this culture's words
    param($Value)
    if ($Value -is [datetime]) { return $Value.ToUniversalTime().ToString('o') }
    return [string]$Value
}

function Test-ChatqNativeAlive {
    # a live process at that pid; with -Chatqd, one that is a chatqd, by its
    # name, so a pid reused by something else is never taken for one
    param($ProcessId, [switch]$Chatqd)
    $p = try { Get-Process -Id ([int]$ProcessId) -EA Stop } catch { $null }
    if (-not $p) { return $false }
    return (-not $Chatqd -or $p.ProcessName -eq 'chatqd')
}

function Get-ChatqNativeFuse {
    # fuse.json's strikes and alert flag for this version. Another version's
    # record counts for nothing: a new version starts clean.
    param([string]$Version = $script:ChatVersion)
    $f = Read-ChatqJson (Get-ChatqNativeFile 'fuse.json')
    if ($f -and [string]$f.version -ceq $Version) {
        return [pscustomobject]@{ Strikes = @($f.strikes | Where-Object { $null -ne $_ }); Alerted = [bool]$f.alerted }
    }
    return [pscustomobject]@{ Strikes = @(); Alerted = $false }
}

$script:ChatqNativeLockHeld = $false
function Invoke-ChatqNativeLocked {
    # Runs the block with data/native/launch.lock held, as launch.rs's
    # launch_lock holds it: pending.json and fuse.json are read, changed and
    # written under it, by this launcher, chatqd and the overlay alike. A lock
    # not got in 3 s is not held and the block runs, as every lock here does.
    # Not re-entrant on the file, so a block already inside one just runs.
    param([scriptblock]$Do)
    if ($script:ChatqNativeLockHeld) { return (& $Do) }
    $lk = $null
    try {
        New-ChatqDir (Join-Path $script:ChatqData 'native')
        $lk = Open-ChatqLock (Get-ChatqNativeFile 'launch.lock')
    }
    catch {}
    $script:ChatqNativeLockHeld = $true
    try { return (& $Do) }
    finally {
        $script:ChatqNativeLockHeld = $false
        if ($lk) { $lk.Dispose() }
    }
}

function Save-ChatqNativeFuse {
    param($Strikes, [bool]$Alerted, [string]$Version = $script:ChatVersion)
    foreach ($s in @($Strikes)) { if ($s.PSObject.Properties['at']) { $s.at = ConvertTo-ChatqNativeStamp $s.at } }
    Invoke-ChatqNativeLocked { Save-ChatqJson (Get-ChatqNativeFile 'fuse.json') ([ordered]@{ version = $Version; strikes = @($Strikes); alerted = $Alerted }) }
}

function Add-ChatqNativeStrike {
    # one strike against this version, kept with the ones before it, and
    # said in chatqd.log beside chatqd's own lines. Read, changed and written
    # under launch.lock, so two strikes do not overwrite each other
    param([string]$Why, $ProcessId, [string]$Text, [string]$Version = $script:ChatVersion)
    Invoke-ChatqNativeLocked {
        $f = Get-ChatqNativeFuse $Version
        try { Save-ChatqNativeFuse (@($f.Strikes) + @([pscustomobject]@{ at = Get-ChatqStamp; why = $Why; pid = $ProcessId })) $f.Alerted $Version } catch {}
    }
    try { Add-ChatqLogLine 'chatqd.log' "fuse strike: $Text" } catch {}
}

function Test-ChatqNativeFuseBlown {
    # 3 strikes within 24 h: PowerShell until the version changes, or until
    # data/native/fuse.json is deleted
    param([string]$Version = $script:ChatVersion)
    $day = (Get-Date).AddHours(-24)
    return (@((Get-ChatqNativeFuse $Version).Strikes | Where-Object { $d = ConvertTo-ChatqDate $_.at; $d -and $d -gt $day }).Count -ge 3)
}

function Send-ChatqNativeFuseAlert {
    # Once a fuse is blown, and only from PowerShell: chatqd has no alert of
    # its own yet, so a fuse it blows is said by the next launch from here.
    # Marked before it goes, as a push can take seconds and a launch
    # meanwhile must not say it again: the caller that sets alerted under
    # launch.lock is the one that sends it.
    param([string]$Version = $script:ChatVersion)
    $mine = Invoke-ChatqNativeLocked {
        if (-not (Test-ChatqNativeFuseBlown $Version)) { return $false }
        $f = Get-ChatqNativeFuse $Version
        if ($f.Alerted) { return $false }
        try { $null = Save-ChatqNativeFuse $f.Strikes $true $Version } catch { return $false }
        return $true
    }
    if ($mine -ne $true) { return }
    try { Add-ChatqLogLine 'chatqd.log' "chatqd failed 3 times for $Version and is not started again - nothing is sent until it runs: update Cyberdeck Mk.5, or delete data/native/fuse.json" } catch {}
    try { [void](Send-ChatqAlert 'failed' 'the watcher failed 3 times - nothing is sent until it runs again: update Cyberdeck Mk.5, or delete data/native/fuse.json' -NoReply) } catch {}
}

# Deferred: DEFERRED.md "An unreadable record in data/native"
function Find-ChatqNativeStrikes {
    <#
    The strikes any launch records when it finds them, and what each was:
      no ack  pending.json older than 15 s, its pid no live chatqd: a launch
              that never reached the lock, or never said it found it busy.
              Of another version it is only cleared.
      crash   last.json says a chatqd of this version holds the lock, and it
              is dead, the lock free and watcher.pid still there, which a
              clean exit deletes. Once per pid; a kill by hand counts too.
    #>
    param([string]$Version = $script:ChatVersion)
    # under launch.lock, so a launcher between its two writes is not looked
    # at half-way and a strike is not written over
    return (Invoke-ChatqNativeLocked {
        $found = @()
        $pp = Get-ChatqNativeFile 'pending.json'
        $p = Read-ChatqJson $pp
        if ($p) {
            $n = Get-ChatqNativeInt $p.pid
            $at = ConvertTo-ChatqDate $p.at
            $old = -not $at -or ((Get-Date) - $at).TotalMilliseconds -gt 15000
            if ($old -and -not ($null -ne $n -and (Test-ChatqNativeAlive $n -Chatqd))) {
                if ([string]$p.version -ceq $Version) {
                    $t = "a launch was never acked (pid $([long]$n))"
                    Add-ChatqNativeStrike 'no ack' $n $t $Version
                    $found += $t
                }
                Remove-Item -LiteralPath $pp -Force -EA SilentlyContinue
            }
        }
        $l = Read-ChatqJson (Get-ChatqNativeFile 'last.json')
        $n = if ($l) { Get-ChatqNativeInt $l.pid } else { $null }
        if ($null -ne $n -and $l.engine -eq 'native' -and $l.state -eq 'holding' -and [string]$l.version -ceq $Version -and
            -not (Test-ChatqNativeAlive $n) -and -not (Test-ChatqLockHeld $script:ChatqLockPath) -and (Test-Path -LiteralPath $script:ChatqPidPath)) {
            if (-not @((Get-ChatqNativeFuse $Version).Strikes | Where-Object { $_.why -eq 'crash' -and (Get-ChatqNativeInt $_.pid) -eq $n })) {
                $t = "the native watcher $n died holding the lock"
                Add-ChatqNativeStrike 'crash' $n $t $Version
                $found += $t
            }
        }
        return $found
    })
}

function Get-ChatqNativeIdentity {
    # a binary as preflight knows it: its full path as FullName gives it -
    # absolute, / and .. resolved, as launch.rs's Identity.of does -
    # its size and its LastWriteTimeUtc
    param([string]$Path)
    $it = Get-Item -LiteralPath $Path -Force -EA SilentlyContinue
    if (-not $it) { return $null }
    return [pscustomobject]@{ path = $it.FullName; size = [long]$it.Length; mtime = $it.LastWriteTimeUtc.ToString('o') }
}

function Test-ChatqNativeVerified {
    # has this exact build passed preflight before, for scripts of
    # $Version? The path case-blind, as -eq compares it. The version is part
    # of the key: an unchanged binary at one path - the stable copy, or a
    # CHATQ_CHATQD build - is asked again after a bump, and an entry written
    # before entries carried one is asked again once (launch.rs verified)
    param($Id, [string]$Version = $script:ChatVersion)
    $v = Read-ChatqJson (Get-ChatqNativeFile 'verified.json')
    foreach ($e in @($v.passed)) { if (Test-ChatqNativeEntry $e $Id $Version) { return $true } }
    return $false
}

function Test-ChatqNativeEntry {
    # an entry of verified.json or missed.json for this identity and version
    # (launch.rs is_entry)
    param($E, $Id, [string]$Version)
    return [bool]($E -and [string]$E.path -eq $Id.path -and (Get-ChatqNativeInt $E.size) -eq $Id.size -and (ConvertTo-ChatqNativeStamp $E.mtime) -ceq $Id.mtime -and
        $E.PSObject.Properties['version'] -and $E.version -is [string] -and $E.version -ceq $Version)
}

function Test-ChatqNativeMissed {
    # has the stable copy, as it is now, already been asked for $Version and
    # not said it? missed.json holds that one look, so a stale copy - the
    # state between a bump and the next stage - or one that hangs costs one
    # process start (up to the 5 s timeout) per identity and version, not
    # one per launch. A changed file or a bump asks again (launch.rs missed)
    param($Id, [string]$Version)
    return Test-ChatqNativeEntry (Read-ChatqJson (Get-ChatqNativeFile 'missed.json')) $Id $Version
}

function Add-ChatqNativeMissed {
    # the stable copy's look that did not say $Version, in place of any
    # earlier one: one entry, for the one stable path
    param($Id, [string]$Version)
    Save-ChatqJson (Get-ChatqNativeFile 'missed.json') ([ordered]@{ path = $Id.path; size = $Id.size; mtime = $Id.mtime; version = $Version; at = Get-ChatqStamp })
}

function Add-ChatqNativeVerified {
    # a pass for scripts of $Version, in place of any earlier one for the
    # same path - a binary since rebuilt, or a version since bumped - so the
    # file keeps one entry per path and never grows
    param($Id, [string]$Version = $script:ChatVersion)
    $f = Get-ChatqNativeFile 'verified.json'
    $v = Read-ChatqJson $f
    $passed = @(foreach ($e in @($v.passed)) {
            if (-not $e -or [string]$e.path -eq $Id.path) { continue }
            foreach ($k in 'mtime', 'at') { if ($e.PSObject.Properties[$k]) { $e.$k = ConvertTo-ChatqNativeStamp $e.$k } }
            $e
        })
    $passed += [pscustomobject]@{ path = $Id.path; size = $Id.size; mtime = $Id.mtime; version = $Version; at = Get-ChatqStamp }
    Save-ChatqJson $f ([ordered]@{ passed = $passed })
}

function Invoke-ChatqNativePreflight {
    <#
    chatqd version --root R, before a build's first launch: $null when it
    exits 0 within 5 s saying chatqd <version> <target>, else why not. It
    turns what would leave a launch waiting on nothing - an AV block, a
    missing DLL, the wrong architecture, a version mismatch - into a strike
    and the PowerShell watcher, at once.
    chatqd is a GUI-subsystem exe, which & neither waits for nor reads: a
    process of its own, its pipes redirected, waited for before it is read.
    Its one line fits in the pipe, so the wait cannot stall on a full one,
    where reading first would wait past the 5 s.
    #>
    param([string]$Exe, [string]$Version = $script:ChatVersion)
    $want = "chatqd $Version $script:ChatqNativeTarget"
    try { $p = [System.Diagnostics.Process]::Start((New-ChatqProcessStartInfo -Exe $Exe -ArgList @('version', '--root', $script:ChatRoot))) }
    catch { return "did not start: $($_.Exception.Message)" }
    try {
        try { $p.StandardInput.Close() } catch {}
        if (-not $p.WaitForExit(5000)) { try { $p.Kill() } catch {}; return 'no answer within 5 s' }
        $out = $p.StandardOutput.ReadToEnd().TrimEnd([char[]]"`r`n")
        if ($p.ExitCode -eq 0 -and $out -ceq $want) { return $null }
        return "exit $($p.ExitCode), said '$out'"
    }
    finally { $p.Dispose() }
}

function Select-ChatqNativeBinary {
    <#
    The binary choice the watcher's decision and the hooks' decision share
    (launch.rs choose): @{ Exe; Why; Struck }. The stable copy when it says
    $Ver - asked as a plain look, so one of another version, or one that does
    not answer, is no strike - else bin/<version>/ (Get-ChatqNativePath),
    whose failed preflight records a strike (Struck says so) unless
    -NoStrike: the hooks' call, which a preflight must never be able to
    count toward the watcher's fuse (native/SPEC.md 5.5.4). CHATQ_CHATQD,
    when set, is the binary and the stable copy is not looked at.
    #>
    param([string]$Ver, [switch]$NoStrike)
    Set-StrictMode -Off
    $why = $null
    $struck = $false
    $id = $null
    $not = ''
    $bin = Get-ChatqNativePath $Ver
    $cur = if (-not $env:CHATQ_CHATQD) { Get-ChatqNativeStablePath } else { $null }
    $cid = if (Test-ChatqNativeRunnable $cur) { Get-ChatqNativeIdentity $cur } else { $null }
    if ($cid) {
        if (Test-ChatqNativeVerified $cid $Ver) { $id = $cid }
        elseif (Test-ChatqNativeMissed $cid $Ver) { $not = " (the one at $cur is not $Ver)" }
        else {
            $said = Invoke-ChatqNativePreflight $cid.path $Ver
            if ($said) { try { Add-ChatqNativeMissed $cid $Ver } catch {}; $not = " (the one at $cur is not ${Ver}: $said)" }
            else { try { Add-ChatqNativeVerified $cid $Ver } catch {}; $id = $cid }
        }
    }
    if (-not $id) {
        if (-not (Test-ChatqNativeRunnable $bin)) { $why = "no runnable chatqd at $bin$not" }
        else {
            $id = Get-ChatqNativeIdentity $bin
            if (-not $id) { $why = "cannot read $bin" }
            elseif (-not (Test-ChatqNativeVerified $id $Ver)) {
                $no = Invoke-ChatqNativePreflight $id.path $Ver
                if ($no) {
                    $why = "preflight failed: $no"
                    if (-not $NoStrike) { Add-ChatqNativeStrike 'preflight' $null $why $Ver; $struck = $true }
                }
                else { try { Add-ChatqNativeVerified $id $Ver } catch {} }
            }
        }
    }
    return [pscustomobject]@{ Exe = $(if ($why) { $null } else { $id.path }); Why = $why; Struck = $struck }
}

function Get-ChatqHookEngine {
    <#
    Which engine the two hooks run on (native/SPEC.md 5.5.4), the question
    hook the plugin's command names and the permit bridge mcp.json names:
    @{ Engine; Exe; Why }, Engine native only when all of these hold, else ps:
      - a Windows PC or a Mac, the systems with a chatqd, where both hooks
        exist (Linux has none);
      - a binary the watcher's choice picks (Select-ChatqNativeBinary), for
        this process's ChatVersion, the plugin's own: the stable copy, else
        bin/<ChatVersion>/, preflighted once per build and version.
    No strike is looked for or recorded and no fuse is read: a hook's call
    never counts toward the watcher's, and a failed preflight turns the next
    Sync back to PowerShell. launch.rs hooks_native is the same table
    (native/vectors/launch.json's hooks set). With no bin/ folder and no
    CHATQ_CHATQD - every user until a release carries chatqd - nothing is
    read but that folder.
    #>
    param($Cfg)
    Set-StrictMode -Off
    $none = { param($why) [pscustomobject]@{ Engine = 'ps'; Exe = $null; Why = $why } }
    if (-not $script:ChatqNativeTarget) { return (& $none 'no native hooks for this system') }
    if (-not ($env:CHATQ_CHATQD -or ($script:ChatRoot -and (Test-Path -LiteralPath (Join-Path $script:ChatRoot 'bin') -PathType Container)))) {
        return (& $none 'no chatqd: no bin folder and no CHATQ_CHATQD')
    }
    $pick = Select-ChatqNativeBinary $script:ChatVersion -NoStrike
    if ($pick.Exe) { return [pscustomobject]@{ Engine = 'native'; Exe = $pick.Exe; Why = $null } }
    return (& $none $pick.Why)
}

function Get-ChatqWatcherEngine {
    <#
    Which watcher a launch of the loader at $Path starts (native/SPEC.md
    4.2): @{ Engine; Exe; Why; Strikes; Version }, Engine native only when
    all of these hold, else ps:
      - a Windows PC or a Mac, with the binary there to run - on a Mac its
        owner exec bit too, which a VSIX does not keep;
      - no strike found by this call, and no fuse blown;
      - the build has passed preflight for this version, run once per build
        and version (verified.json).
    The binary is the stable copy (Get-ChatqNativeStablePath) when it says
    this version - asked as a plain look, so one of another version, or one
    that does not answer, is no strike, no fuse and no alert - else
    bin/<version>/ (Get-ChatqNativePath), whose failed preflight strikes.
    CHATQ_CHATQD, when set, is the binary and the stable copy is not looked
    at.
    Strikes are looked for first, by every launch: one found makes this
    launch the PowerShell watcher's, so a broken binary leaves no gap longer
    than the next launch. The binary is looked for before config is read,
    which changes no answer and spares that read where there is none.
    Version is the loader's on disk (Get-ChatqLoaderVersion), as chatqd's
    respawn reads it, for the binary's folder, the records and preflight
    alike; one that cannot be read is the PowerShell watcher. It is read
    only where a binary or a record could be: with no data/native, no bin/
    and no CHATQ_CHATQD, this call is two looks.
    #>
    param([string]$Path = $script:ChatqScriptPath)
    Set-StrictMode -Off
    $seen = Test-Path -LiteralPath (Join-Path $script:ChatqData 'native')
    $look = $seen -or $env:CHATQ_CHATQD -or ($script:ChatRoot -and $script:ChatqNativeTarget -and
        (Test-Path -LiteralPath (Join-Path $script:ChatRoot 'bin') -PathType Container))
    $ver = if ($look) { Get-ChatqLoaderVersion $Path } else { $null }
    $struck = @(if ($seen -and $ver) { Find-ChatqNativeStrikes $ver })
    $why = $null
    $exe = $null
    $bin = if ($ver) { Get-ChatqNativePath $ver } else { $null }
    $cur = if ($ver -and -not $env:CHATQ_CHATQD) { Get-ChatqNativeStablePath } else { $null }
    $curRuns = Test-ChatqNativeRunnable $cur
    $runs = $script:ChatqNativeTarget -and ($curRuns -or (Test-ChatqNativeRunnable $bin))
    if (-not $script:ChatqNativeTarget) { $why = 'no native build for this system' }
    elseif (-not $look) { $why = 'no chatqd: no bin folder and no CHATQ_CHATQD' }
    elseif (-not $ver) { $why = "the scripts' version cannot be read from $Path" }
    elseif (-not $runs) { $why = "no runnable chatqd at $bin" }
    elseif ($struck) { $why = 'a strike was just recorded' }
    elseif (Test-ChatqNativeFuseBlown $ver) { $why = "the native watcher failed 3 times for $ver" }
    else {
        $pick = Select-ChatqNativeBinary $ver
        $why = $pick.Why
        $exe = $pick.Exe
        if ($pick.Struck) { $seen = $true }
    }
    # the alert says the fuse keeps a binary from running: with none to run,
    # a developer's build since deleted, there is nothing for it to say
    if ($why -and $seen -and $runs) { Send-ChatqNativeFuseAlert $ver }
    return [pscustomobject]@{ Engine = $(if ($exe) { 'native' } else { 'ps' }); Exe = $exe; Why = $why; Strikes = $struck; Version = $ver }
}

function Start-ChatqNativeProcess {
    <#
    The native launch (native/SPEC.md 4.1): what the start said, or $null
    when chatqd would not start - a strike, and the caller's launch is the
    PowerShell watcher's. In your home folder, for Start-ChatqWatcherProcess's
    reasons. Every launch leaves pending.json, written with the launch's id
    before the start and given its pid after, which the child deletes as its
    ack (--launch-id) once it holds the lock or finds it busy; still there
    15 s on with no chatqd at its pid, or with no pid, it is a strike
    (Find-ChatqNativeStrikes). $Version is the decision's, which records and
    strikes are kept under.
    #>
    param($Launch, [string]$Version = $script:ChatVersion)
    Set-StrictMode -Off
    $p = $null
    $id = [string]$Launch.Id
    try {
        # tests: no real process, and a seam that throws is a start that failed
        if ($script:ChatqSpawn) { return [bool](& $script:ChatqSpawn $Launch) }
        Write-ChatqNativePending $id $Version
        $wd = [WildcardPattern]::Escape($HOME)
        # one line, quoted here: Start-Process joins a list with spaces and
        # quotes nothing, and the tool's folder may have a space in it
        $line = ConvertTo-ChatqArgLine $Launch.Args
        if ($script:ChatqIsWindows) {
            $p = Start-Process -FilePath $Launch.Exe -ArgumentList $line -WindowStyle Hidden -WorkingDirectory $wd -PassThru -EA Stop
        }
        else {
            New-ChatqDir $script:ChatqLogDir
            $p = Start-Process -FilePath 'nohup' -ArgumentList "$(ConvertTo-ChatqArgLine @($Launch.Exe)) $line" -WorkingDirectory $wd -PassThru -EA Stop `
                -RedirectStandardOutput (Join-Path $script:ChatqLogDir 'watcher.out') `
                -RedirectStandardError (Join-Path $script:ChatqLogDir 'watcher.err')
        }
    }
    catch {
        # a start that failed is no launch waiting for an ack: its own
        # record goes, or this one failure would be a second strike later
        Remove-ChatqNativePending $id
        Add-ChatqNativeStrike 'start failed' $null "chatqd did not start: $($_.Exception.Message)" $Version
        Send-ChatqNativeFuseAlert $Version
        return $null
    }
    if ($p) { Add-ChatqNativePendingPid $id $p.Id }
    return $true
}

function Write-ChatqNativePending {
    # pending.json, before the child exists: {id, version, at}, under
    # launch.lock (launch.rs write_pending_id). The child acks by deleting it
    # under the same id, so a child that finds the lock busy and acks before
    # Start-Process has given this launcher a pid deletes a record that is
    # there, and no false strike follows.
    param([string]$Id, [string]$Version = $script:ChatVersion)
    try {
        Invoke-ChatqNativeLocked { Save-ChatqJson (Get-ChatqNativeFile 'pending.json') ([ordered]@{ id = $Id; version = $Version; at = Get-ChatqStamp }) }
    }
    catch {}
}

function Add-ChatqNativePendingPid {
    # the launcher's second write: the pid added to the record, only if it is
    # still there with this id (launch.rs add_pending_pid). A child that acked
    # first has deleted it, and nothing is written
    param([string]$Id, [long]$ProcessId)
    try {
        Invoke-ChatqNativeLocked {
            $pp = Get-ChatqNativeFile 'pending.json'
            $p = Read-ChatqJson $pp
            if ($p -and $p.PSObject.Properties['id'] -and [string]$p.id -ceq $Id) {
                $r = [ordered]@{ id = $Id; version = [string]$p.version }
                if ($p.PSObject.Properties['at']) { $r.at = ConvertTo-ChatqNativeStamp $p.at }
                $r.pid = $ProcessId
                Save-ChatqJson $pp $r
            }
        }
    }
    catch {}
}

function Remove-ChatqNativePending {
    # the ack (launch.rs ack_pending_id): the record goes when its id is this
    # one, or when it has none - an older launcher's - and this pid. A launch
    # still in flight for another keeps its own
    param([string]$Id, [long]$ProcessId)
    try {
        Invoke-ChatqNativeLocked {
            $pp = Get-ChatqNativeFile 'pending.json'
            $p = Read-ChatqJson $pp
            if (-not $p) { return }
            $named = if ($p.PSObject.Properties['id']) { [string]$p.id -ceq $Id } else { (Get-ChatqNativeInt $p.pid) -eq $ProcessId }
            if ($named) { Remove-Item -LiteralPath $pp -Force -EA SilentlyContinue }
        }
    }
    catch {}
}

#endregion

#region native helper steps ----------------------------------------------------
# chatqd runs the loop itself, and each piece of work still written here
# goes to a helper step: one PowerShell running src/native-step.ps1, one op,
# then gone (native/SPEC.md 3.6). The watch state crosses as `w` in the
# step's In and Out files, the caches nothing native reads in
# data/native/carry.clixml.

# The fields `w` names in each kind of entry, by its key: what is not here
# travels as the JSON scalar it is, or fails the encode
$script:ChatqStepFields = @{
    blocked           = @{ Until = 'date'; Type = 'string'; Source = 'string'; At = 'date' }
    outage            = @{ Since = 'date'; Attempts = 'int'; Status = 'string'; Alerted = 'bool'; Reminded = 'bool'; LastProbe = 'date'; NextCheck = 'date'; AutoJob = 'string' }
    ChatqAskSent      = @{ Rid = 'string'; At = 'date'; ToolUseId = 'string'; Answers = 'answers'; Transcript = 'string'; SessionId = 'string'; Title = 'string' }
    ChatqReplyJunkLog = @{ At = 'date'; Count = 'int' }
}
# w.caches: each name and what it holds - a map of entries or of true, or
# one date
$script:ChatqStepCaches = [ordered]@{
    ChatqReplyHandled = 'bool'; ChatqReplySeen = 'bool'; ChatqAskSent = 'entry'; ChatqReplyJunkLog = 'entry'; ChatqUsageSent = 'bool'
    ChatqReplyPolledAt = 'date'; ChatqReplyErrAt = 'date'; ChatqReplyBadIdAt = 'date'; ChatqReplySavedAt = 'date'; ChatqSummaryTriedAt = 'date'; ChatqSoonTriedAt = 'date'
}
# The process-lifetime caches and throttles nothing native reads, carried
# from step to step in carry.clixml with $W.CutCache, as the PowerShell
# watcher keeps them for its life. The self-test's audit holds the same list.
# Not the index (ChatIndexCache): the file read again costs less than its
# rows carried, ~3 s for 2000 on 5.1.
$script:ChatqStepCarry = 'ChatqBoardCutCache', 'ChatqCliVersions', 'ChatqAskAliveCache', 'ChatqBoardCache', 'ChatqAutoCache', 'ChatAgentDoneCache',
'ChatHostFilesSeen', 'ChatOverlayLogSeen', 'ChatqAskCache', 'ChatqAutoSaid', 'ChatqBoardBgCache', 'ChatqBoardRegCache',
'ChatqPhoneMetaCache', 'ChatShellChildList', 'ChatqDownErrAt', 'ChatqPhoneWakeAt', 'ChatqAskTidiedAt', 'ChatqPhoneLimitedAt',
# Antigravity's summaries (Get-AgySummaries): carried, as without them each
# step that syncs the index would compile the SQLite binding and copy the db
'ChatAgySums', 'ChatAgySumsAt'

#endregion
