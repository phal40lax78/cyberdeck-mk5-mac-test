# Cyberdeck Mk.5, src/overlay-data.ps1: dot-sourced by Chat-Session-Agent-Mk5.ps1
# in its turn, never on its own - see the list there.

#region overlay: configuration -------------------------------------------------
# cyberdeck: a small always-on-top panel with usage live at the top, then
# every open Claude chat - project, title, newest prompt, and whether it is
# working, waiting on you or idle - the queue under them, and the newest
# chats not open under those. A collector with
# no UI builds a snapshot, and a renderer draws it: the Rust overlay, which
# ports the collector, and -Print. Looking changes nothing - no chat, job or config; the
# files a pass writes are its own, below. What you answer does: the reset
# ask (Complete-ChatqResetAsk) queues continues and writes its markers in
# data/auto, and the settings box writes the config.

$script:ChatOverlayPath = Join-Path $script:ChatqData 'overlay.json'
$script:ChatOverlayStatePath = Join-Path $script:ChatqData 'overlay-state.json'
$script:ChatOverlayLockPath = Join-Path $script:ChatqData 'overlay.lock'
$script:ChatOverlayPidPath = Join-Path $script:ChatqData 'overlay.pid'
$script:ChatOverlayCmdPath = Join-Path $script:ChatqData 'overlay-cmd'
# overlay-cmd there and the last pass could not take it (Receive-ChatOverlayCommands)
$script:ChatOverlayCmdStuck = $false
# VS Code windows' Claude tabs with no process, one file a window
# (Read-ChatOpenTabs)
$script:ChatOverlayOpenTabsDir = Join-Path $script:ChatqData 'open-tabs'
# Claude's usage endpoint: what /usage and the panel's usage view ask
$script:ChatOverlayUsageUrl = 'https://api.anthropic.com/api/oauth/usage'
# how far back a first read of one transcript goes looking for its prompt
$script:ChatOverlayScanBudget = 16MB
# how long one pass may spend reading transcripts before it leaves the rest
# for the next: the Windows panel draws on the same thread
$script:ChatOverlaySliceMs = 250
$script:ChatOverlayStopWaitMs = 8000
# How long a Rust host's start is watched for it to take overlay.lock
# (Wait-ChatOverlayRustStart): the host tries the lock first (5 tries 200 ms
# apart), so longer is an exe that is not working; the margin is an antivirus
# scan on a first run
$script:ChatOverlayRustWatchMs = 15000
# How long a start waits for the exe's own launcher (Start-ChatOverlayLauncher):
# it ends as soon as the host holds the lock, and one that cannot do its work -
# a stale exe with no --launch, a missing DLL - ends well inside this
$script:ChatOverlayLauncherMs = 1000
# A row's prompt line while its chat runs a command not yet written down.
# Nothing on disk names it until it ends, so it is not guessed at.
# Deferred: DEFERRED.md "Naming a command while it runs"
$script:ChatOverlayPendingText = 'command running'
$script:ChatOverlayLogSeen = @{}
# tests: bytes the transcript reader took, a stand-in launch, a stand-in
# usage endpoint
$script:ChatOverlayBytesRead = 0
# tests: how many times a hover card read a transcript (Read-ChatOverlayCardTail)
$script:ChatOverlayCardReads = 0
$script:ChatOverlaySpawn = $null
# tests: a stand-in start of the Rust host's exe, given its exe and -Open;
# returns what stands for the process (HasExited, ExitCode, Id) or the
# message of a start that failed
$script:ChatOverlayRustSpawnSeam = $null
# tests: a stand-in for the exe's launcher, given its exe and -Open; returns
# Start-ChatOverlayLauncher's answer
$script:ChatOverlayLauncherSeam = $null
# set by every Start-ChatOverlayProcess: whether it started nothing for want of
# chatq-overlay.exe for this version (Start-ChatOverlayAuto says off, not failed)
$script:ChatOverlayNoExe = $false
$script:ChatOverlayUsageSeam = $null
# tests: a stand-in for gh's answer about Copilot
$script:ChatOverlayCopilotSeam = $null
# tests: a stand-in for codex app-server's answer about Codex's windows,
# given the Codex home it was asked under (Start-ChatqCodexUsageFetch)
$script:ChatOverlayCodexUsageSeam = $null
# tests: a stand-in for agy usage --json's answer (Start-ChatqAgyUsageFetch)
$script:ChatOverlayAgyUsageSeam = $null
# tests: the pid whose window is in front (Get-ChatForegroundPid)
$script:ChatForegroundSeam = $null
# tests: the processes the unread rule walks chats' parents in, shaped as
# Windows' list hands them back (Get-ChatProcessTable); $null out of it is
# a list that could not be had
$script:ChatProcessTableSeam = $null
# tests: whether a Recent chat's folder is there (Test-ChatOverlayFolder),
# and whether a drive letter is a network drive
$script:ChatOverlayFolderSeam = $null
$script:ChatOverlayNetDriveSeam = $null
# how long whether a Recent chat's folder is there is taken as known
$script:ChatOverlayFolderTtlSeconds = 180
# tests: when this sign-in began (Get-ChatqSignInAt)
$script:ChatqSignInSeam = $null
# tests: stand-ins for Windows' commit figures, @{ Limit; Free } in bytes
# or $null (Get-ChatMemoryCommit), for the programs holding the most
# memory (Get-ChatMemoryTop), and for each program's bytes summed by name
# with each of its processes', @{ <name> = @{ Bytes; Procs = @{ <pid> =
# bytes } } } (Get-ChatMemorySums), or under that for Windows' processes
# themselves, each with ProcessName, Id, PrivateMemorySize64 and Dispose
$script:ChatMemorySeam = $null
$script:ChatMemoryTopSeam = $null
$script:ChatMemorySumsSeam = $null
$script:ChatMemoryProcsSeam = $null

function Get-ChatOverlayConfig {
    # config.json -> overlay, with the defaults filled in and every number
    # held to a range the panel can draw. What the user chose lives here:
    # shell commands write it, and the panel's settings box its opacity and
    # theme. Where the panel sits is overlay-state.json.
    param($Cfg)
    if (-not $Cfg) { $Cfg = Get-ChatqConfig }
    $o = if ($Cfg.PSObject.Properties['overlay'] -and $Cfg.overlay) { $Cfg.overlay } else { [pscustomobject]@{} }
    $get = { param($n, $d) if ($o.PSObject.Properties[$n] -and $null -ne $o.$n) { $o.$n } else { $d } }
    $clamp = { param($v, $lo, $hi) [Math]::Max($lo, [Math]::Min($hi, $v)) }
    $theme = ([string](& $get 'theme' 'vscode')).ToLowerInvariant()
    $anim = ([string](& $get 'animations' 'on')).ToLowerInvariant()
    $lines = ([string](& $get 'panelLines' 'off')).ToLowerInvariant()
    $view = ([string](& $get 'usageView' 'lines')).ToLowerInvariant()
    $panel = ([string](& $get 'panel' '')).ToLowerInvariant()
    # not $host: that is PowerShell's own
    $hostDef = if ($script:ChatqIsWindows -or $script:ChatIsMac) { 'rust' } else { 'ps' }
    $hostWord = ([string](& $get 'host' $hostDef)).ToLowerInvariant()
    [pscustomobject]@{
        width        = [int](& $clamp ([int](& $get 'width' 380)) 260 800)
        maxRows      = [int](& $clamp ([int](& $get 'maxRows' 8)) 1 30)
        opacity      = [double](& $clamp ([double](& $get 'opacity' 0.94)) 0.3 1.0)
        # Character view's HUD size, %: the panel takes 50, 100, 150 or 200
        hudSize      = [int](& $clamp ([int](& $get 'hudSize' 150)) 50 200)
        # Character view's character size, %: the stage and its bar, as hudSize
        characterSize = [int](& $clamp ([int](& $get 'characterSize' 150)) 50 200)
        # the native panel's motion: on, off, or windows - Windows' own
        # "Animation effects", which the panel otherwise ignores
        animations   = $(if ($anim -in 'on', 'off', 'windows') { $anim } else { 'on' })
        # the native panel's foot: on writes the skin's line out, folded or in Panel view
        panelLines   = $(if ($lines -in 'on', 'off') { $lines } else { 'off' })
        # dark, light, system - Windows' own app mode, or macOS's - or vscode,
        # VS Code's colour theme. vscode
        # where none is set, dark for a word not known
        theme        = $(if ($theme -in 'dark', 'light', 'system', 'vscode') { $theme } else { 'dark' })
        # false: compact rows, one line a chat with no prompt under it
        prompts      = [bool](& $get 'prompts' $true)
        # how long the pointer rests on a row before the open chip comes
        chipDelayMs  = [int](& $clamp ([int](& $get 'chipDelayMs' 400)) 100 3000)
        hotkey      = [string](& $get 'hotkey' 'Ctrl+Alt+Shift+O')
        # the one that opens the console
        consoleHotkey = [string](& $get 'consoleHotkey' 'Ctrl+Alt+Shift+Q')
        # the one that opens the next chat that needs you
        nextHotkey   = [string](& $get 'nextHotkey' 'Ctrl+Alt+Shift+U')
        # on unless -AutoStart off, where there is a tested panel to draw:
        # a chat clicked in it opens as a tab, which is the way in now
        autoStart    = [bool](& $get 'autoStart' $script:ChatqIsWindows)
        # a Mac keeps the login in the keychain, whose first read by another
        # program puts up a password prompt - so there only when asked for
        liveUsage    = [bool](& $get 'liveUsage' (-not $script:ChatIsMac))
        usageSeconds = [int](& $clamp ([int](& $get 'usageSeconds' 300)) 60 3600)
        # usage as one line per provider, or the bars with reset countdowns
        usageView    = $(if ($view -in 'lines', 'bars') { $view } else { 'lines' })
        # Copilot's monthly quota through the GitHub CLI, where there is one
        copilotUsage = [bool](& $get 'copilotUsage' $true)
        # Codex's windows asked of codex app-server, no turn spent; off, the
        # figure only from what Codex wrote in its rollouts
        codexUsage   = [bool](& $get 'codexUsage' $true)
        # Antigravity's weekly bucket asked of agy usage --json, no turn spent
        antigravityUsage = [bool](& $get 'antigravityUsage' $true)
        # chats the limit or a 529 stopped, marked, and a row for one not open
        cutOff       = [bool](& $get 'cutOff' $true)
        # how many of the newest chats not open go under the open ones; 0 is
        # no Recent section at all
        recent       = [int](& $clamp ([int](& $get 'recent' 5)) 0 20)
        # ask or off: from config.json's top level, not overlay - it is not
        # the panel's alone, and the watcher will read it too once its
        # automatic mode exists. Set-ChatOverlayConfig never writes it;
        # Set-ChatqAutoContinue does.
        autoContinue = (Get-ChatqAutoContinue $Cfg)
        # the chats a VS Code restart cut off, continued by themselves
        # (Invoke-ChatqCrashContinue): on unless turned off. Top level
        # too; Set-ChatqAutoContinueCrash writes it.
        autoContinueCrash = (Get-ChatqAutoContinueCrash $Cfg)
        # the reset ask unanswered this many seconds continues the chats by
        # itself, the native HUD's timer running to it; 0 is never
        # (Update-ChatOverlayAskTimer)
        askAutoSeconds = [int](& $clamp ([int](& $get 'askAutoSeconds' 0)) 0 3600)
        # Windows' memory - RAM and the page file - this much used, in
        # percent, says so on the panel and in the tray; 0 is never
        # (Update-ChatOverlayMemory)
        memoryWarn   = [int](& $clamp ([int](& $get 'memoryWarn' 95)) 0 99)
        # a process grown this many GB in 10 minutes says its program
        # grows, low or not; 0 is never (Update-ChatOverlayLeaks)
        leakGB       = [double](& $clamp ([double](& $get 'leakGB' 2)) 0.0 64.0)
        # the overlay's own private MB after a compaction at which it starts
        # again, given back; 0 is never (Update-ChatOverlayRestartDue)
        restartMB    = [int](& $clamp ([int](& $get 'restartMB' 300)) 0 4096)
        # the Windows panel: native (the default since 0.11.1) -
        # chatq-overlay.exe, where one is staged for this version, or a
        # checkout's build says it (Get-ChatOverlayPanelExe) - or ps, the
        # WPF one, which Windows ignores since 0.12.0 (config.rs reads the
        # same words, so they stay; Write-ChatOverlayPsHostNote). Anything
        # else reads as the default.
        panel        = $(if ($panel -in 'ps', 'native') { $panel } else { 'native' })
        # whether config.json names the panel itself
        panelChosen  = [bool]($panel -in 'ps', 'native')
        # rust (the default on Windows and a Mac): chatq-overlay the host; ps:
        # the default on Linux, which starts no overlay - Windows and a Mac
        # ignore it (Write-ChatOverlayPsHostNote)
        # (Write-ChatOverlayPsHostNote); shadow: the Rust collector run beside
        # PowerShell's, ignored on Windows too. Anything else reads as the
        # default.
        host         = $(if ($hostWord -in 'ps', 'shadow', 'rust') { $hostWord } else { $hostDef })
        # config usage.at, as the usage heads-ups read it (Get-ChatqUsageAlertConfig:
        # one to three whole percents, ascending, else 90): the character's
        # u75 and u90 lines follow it (events.rs), a list even for one
        usageAt      = @((Get-ChatqUsageAlertConfig $Cfg).At)
    }
}

function Read-ChatOverlayState {
    # where the panel sits and how it was left - written by the panel, and by
    # cyberdeck while it is not running. closedSignIn: closed by hand
    # during that sign-in (Set-ChatOverlayClosed). skin: the native panel's
    # Skin menu pick (App::skin_verb), kept through a save made here; no
    # key where none was picked. disguise, disguiseAt: its Panel view, on
    # or off (App::disguise), and since when, kept the same way, no key
    # where the panel wrote none. locked is the WPF panel's (the native panel
    # has no lock and drops it). unmask, unmaskAt: the earlier 0.11.11 build's
    # disguise, kept for the native panel to read as the pack picked
    # (app.read_place) - else a save here would lose the pack under it.
    $s = Read-ChatqJson $script:ChatOverlayStatePath
    $p = { param($n, $d) if ($s -and $s.PSObject.Properties[$n] -and $null -ne $s.$n) { $s.$n } else { $d } }
    $o = [pscustomobject]@{ x = & $p 'x' $null; y = & $p 'y' $null; locked = [bool](& $p 'locked' $true); hidden = [bool](& $p 'hidden' $false)
        collapsed = [bool](& $p 'collapsed' $false); closedSignIn = & $p 'closedSignIn' $null }
    $skin = & $p 'skin' $null
    if ($skin) { Set-ChatqProp $o 'skin' ([string]$skin) }
    $disguise = & $p 'disguise' $null
    if ($null -ne $disguise) {
        Set-ChatqProp $o 'disguise' ([bool]$disguise)
        $at = & $p 'disguiseAt' $null
        if ($null -ne $at) { Set-ChatqProp $o 'disguiseAt' ([int64]$at) }
    }
    $unmask = & $p 'unmask' $null
    if ($unmask) {
        Set-ChatqProp $o 'unmask' ([string]$unmask)
        Set-ChatqProp $o 'unmaskAt' ([int64](& $p 'unmaskAt' 0))
    }
    $o
}

function Save-ChatOverlayState {
    param($State)
    try { Save-ChatqJson $script:ChatOverlayStatePath $State } catch {}
}

# Deferred: DEFERRED.md "A close on macOS does not hold"
function Get-ChatqSignInAt {
    <#
    When this sign-in to Windows began, in epoch milliseconds: the start of
    this session's sihost.exe, the shell host Windows starts once a sign-in
    and keeps to its end - Explorer's, restarted when it crashes, only where
    there is no sihost. $null where neither can be read, and off Windows,
    where no such process has been looked for. A session id alone will not
    do: Windows gives the next sign-in the same one.
    #>
    if ($script:ChatqSignInSeam) { return (& $script:ChatqSignInSeam) }
    if (-not $script:ChatqIsWindows) { return $null }
    # the reading itself in shell.ps1: a lazy shell asks it before the tool
    # loads (Test-ChatShellDuty)
    return (Get-ChatShellSignInAt)
}

function Clear-ChatOverlayClosed {
    # the overlay asked for by name, or starting: no close by hand holds now
    param($State)
    if (-not $State) { $State = Read-ChatOverlayState }
    if ($null -eq (Get-ChatField $State 'closedSignIn')) { return }
    Set-ChatqProp $State 'closedSignIn' $null
    Save-ChatOverlayState $State
}

# Deferred: DEFERRED.md "A close on macOS does not hold"
function Test-ChatOverlayClosedByHand {
    # closed by hand during this sign-in: one from a sign-in before, or where
    # this one cannot be told, holds nothing
    $was = (Read-ChatOverlayState).closedSignIn
    if ($null -eq $was) { return $false }
    $now = Get-ChatqSignInAt
    if (-not $now) { return $false }
    try { return ([Math]::Abs([int64]$now - [int64]$was) -lt 2000) } catch { return $false }
}

function Write-ChatOverlayLog {
    # data/logs/overlay.log, rolled at 1 MB. The same line at most once in
    # 5 minutes: a pass runs every 2 s, and one lasting fault would otherwise
    # fill the file with itself. -Always skips that: what someone clicked is
    # logged every time, or two opens of one chat would read as one. Past
    # 500 lines held, the ones 5 minutes old go - they hold nothing back, and
    # a line naming a chat or a time is new each time, so an overlay up for
    # weeks kept them all. [datetime]::Now, not Get-Date: Get-Date's carries
    # a note property, some 1 KB held a line where the plain one is 0.2.
    param([string]$Text, [switch]$Always)
    try {
        if (-not $Always) {
            $now = [datetime]::Now
            $seen = $script:ChatOverlayLogSeen
            $last = $seen[$Text]
            if ($last -and ($now - $last).TotalMinutes -lt 5) { return }
            if ($seen.Count -ge 500) {
                foreach ($k in @($seen.Keys)) { if (($now - $seen[$k]).TotalMinutes -ge 5) { $seen.Remove($k) } }
            }
            $seen[$Text] = $now
        }
        Add-ChatqLogLine 'overlay.log' $Text
    }
    catch {}
}

function ConvertTo-ChatOverlayMs {
    # epoch milliseconds, which is what the snapshot carries for every time -
    # the one form both renderers read the same way
    param($When)
    if ($null -eq $When -or '' -eq $When) { return $null }
    if ($When -is [datetime]) { return [DateTimeOffset]::new($When).ToUnixTimeMilliseconds() }
    try { return [int64]$When } catch { return $null }
}

#endregion

#region overlay: usage ---------------------------------------------------------
# Usage for the top of the overlay. Claude's comes live from its usage
# endpoint: Claude Code caches the same answer in .claude.json, but only when
# something asks for /usage, and that copy was hours old while the account
# climbed from 55% to 79%. The cache stays the fallback, marked with its age.
# Codex's comes live from codex app-server (account/rateLimits/read: no
# model turn, and Codex's own login, never handed to chatq), or from the
# snapshot Codex writes into its rollout every turn - the newer of the two.

function ConvertFrom-ChatqUtilization {
    <#
    One Claude account's usage windows, from what the usage endpoint answers -
    live, or as Claude Code cached it, which is the same shape. limits[] is
    the server's own list, with its own reading of each row (severity), so the
    colour is never guessed here; the older five_hour / seven_day fields stand
    in when it is absent.
    #>
    param($U)
    $out = [System.Collections.Generic.List[object]]::new()
    if (-not $U) { return @() }
    if ($U.PSObject.Properties['limits'] -and $U.limits) {
        foreach ($l in @($U.limits)) {
            if (-not $l) { continue }
            $p = [double]$l.percent
            $scoped = $l.PSObject.Properties['scope'] -and $l.scope
            $label = switch ([string]$l.kind) {
                'session' { '5h' }
                'five_hour' { '5h' }
                { $_ -in 'weekly_all', 'seven_day', 'weekly' } { 'week' }
                default {
                    # one model's weekly window - worth a line only once used
                    if ($scoped -and $p -gt 0 -and $l.scope.model -and $l.scope.model.display_name) { "$($l.scope.model.display_name) week" }
                }
            }
            if (-not $label) { continue }
            $sev = if ($l.PSObject.Properties['severity']) { [string]$l.severity } else { '' }
            $out.Add([pscustomobject]@{ Label = [string]$label; Percent = $p; ResetsAt = (ConvertTo-ChatqResetDate $l.resets_at); Severity = $sev })
        }
        return $out.ToArray()
    }
    foreach ($w in @(@{ Name = 'five_hour'; Label = '5h' }, @{ Name = 'seven_day'; Label = 'week' })) {
        $v = if ($U.PSObject.Properties[$w.Name]) { $U.($w.Name) } else { $null }
        if (-not $v -or $null -eq $v.utilization) { continue }
        $out.Add([pscustomobject]@{ Label = $w.Label; Percent = [double]$v.utilization; ResetsAt = (ConvertTo-ChatqResetDate $v.resets_at); Severity = '' })
    }
    return $out.ToArray()
}

# Deferred: DEFERRED.md "Usage heads-ups without the overlay"
function Read-ChatqClaudeUsageCache {
    # what Claude Code last cached of the usage endpoint's answer, and when
    # (Read-ChatqCachedUtilization: only that block of .claude.json is read)
    param([string]$Path)
    $u = Read-ChatqCachedUtilization $Path
    if (-not $u) { return $null }
    $w = @(ConvertFrom-ChatqUtilization $u.utilization)
    if (-not $w) { return $null }
    return [pscustomobject]@{ Windows = $w; At = [System.DateTimeOffset]::FromUnixTimeMilliseconds([int64]$u.fetchedAtMs).LocalDateTime }
}

function Format-ChatOverlayWhen {
    # a time for a line of the panel: 14:05 today, Fri 14:05 this week, and
    # the date past that - a weekday alone read six months old as last Friday
    param([datetime]$At, [datetime]$Now)
    $inv = [System.Globalization.CultureInfo]::InvariantCulture
    if ($At.Date -eq $Now.Date) { return $At.ToString('HH:mm', $inv) }
    if (($Now - $At).TotalDays -lt 6) { return $At.ToString('ddd HH:mm', $inv) }
    return $At.ToString('MMM d', $inv)
}

#endregion

#region overlay: collecting ----------------------------------------------------

function Find-ChatRecordBack {
    # The last line of $Text holding $Marker that $Take turns into a value,
    # walking back one match at a time, at most $Tries lines: @{ Value; At }.
    # Index lookups rather than a split - this runs over megabytes.
    param([string]$Text, [string]$Marker, [scriptblock]$Take, [int]$Tries = 8)
    $i = $Text.LastIndexOf($Marker, [StringComparison]::Ordinal)
    while ($i -ge 0 -and $Tries -gt 0) {
        $Tries--
        $s = $Text.LastIndexOf([char]10, $i) + 1
        $e = $Text.IndexOf([char]10, $i)
        if ($e -lt 0) { $e = $Text.Length }
        $v = & $Take ($Text.Substring($s, $e - $s))
        if ($v) { return @{ Value = $v; At = $s } }
        $i = if ($s -ge 2) { $Text.LastIndexOf($Marker, $s - 2, [StringComparison]::Ordinal) } else { -1 }
    }
    return $null
}

function Get-ChatLineStamp {
    # The "timestamp" of the transcript line starting at $At, as epoch ms. A
    # timestamp quoted inside a message is escaped, so only the record's own
    # matches.
    param([string]$Text, [int]$At)
    $t = Get-ChatqRecordTime $Text $At
    if ($t) { return ConvertTo-ChatOverlayMs $t }
    return $null
}

function Test-ChatPromptAfter {
    # whether a line after the one at $At in $Text is one $Take accepts
    param([string]$Text, [int]$At, [scriptblock]$Take)
    $i = $Text.IndexOf([char]10, $At)
    while ($i -ge 0) {
        $i = $Text.IndexOf('"type":"user"', $i, [StringComparison]::Ordinal)
        if ($i -lt 0) { return $false }
        $s = $Text.LastIndexOf([char]10, $i) + 1
        $e = $Text.IndexOf([char]10, $i)
        if ($e -lt 0) { $e = $Text.Length }
        if (& $Take ($Text.Substring($s, $e - $s))) { return $true }
        $i = $e
    }
    return $false
}

function Find-ChatTailRecords {
    <#
    The newest prompt and title in a Claude transcript, read backwards from
    the end: 256 KB, then 1 MB at a time, up to -Budget in all. Claude Code
    writes a last-prompt and an ai-title record every turn, a few dozen lines
    before the end rather than on the last line, so the first block nearly
    always holds both - even in a 20 MB chat. Lines are cut on the newline
    byte, so no UTF-8 character is split, and a line longer than 256 KB - tool
    output, never a record this wants - is skipped whole. -From stops it
    there: after a transcript grows, only the new part is read.
    Also: Last, the newest last-prompt record's text whatever won; After, a
    slash command was found and a prompt came after it; UserAt and
    CommandAt, when the newest typed prompt and slash command found were
    sent; Pending, when something was taken off the chat's queue that has
    left no record yet, and Settled, that a user or assistant record came
    after anything taken off it - a read finding neither says nothing
    either way; ActiveAt, the newest block's last timestamp as epoch ms
    (Get-ChatLastStamp), $null when it holds none; Mode, the newest
    permissionMode in what was read (Get-ChatLastMode) - the mode the chat
    runs in, which a typed prompt's record carries - or $null when
    none was (the phone board's m, Get-ChatqPhoneChatMeta's read); LineEnd,
    where the file's last whole line ends: a grown transcript is read on
    from there (Update-ChatOverlayText), so a line still being written as
    this read comes is read whole by the next.
    -Mode: go on reading back until a mode is found too, within -Budget. A
    turn's tool output can run past the first block after its prompt, and
    the last-prompt record near the end ends the read there without it;
    an open chat's mode is read with its title (Update-ChatOverlayText),
    and the grown part alone after that, so it has to be found now.
    #>
    param([string]$Path, [int64]$From = 0, [int64]$Budget = $script:ChatOverlayScanBudget, [switch]$Mode)
    $out = [pscustomobject]@{ Prompt = $null; PromptKind = $null; Last = $null; After = $false; UserAt = $null; CommandAt = $null; Pending = $null
        Settled = $false; ActiveAt = $null; AiTitle = $null; CustomTitle = $null; Mode = $null; Length = 0; LineEnd = 0; Scanned = 0 }
    try { $fs = Open-ChatRead $Path } catch { return $out }
    $lastPrompt = {
        param($l)
        $o = try { $l | ConvertFrom-Json } catch { $null }
        if ($o -and $o.PSObject.Properties['lastPrompt'] -and $o.lastPrompt) {
            $t = ([string]$o.lastPrompt).Trim()
            if ($t -and -not (Test-ChatNoise $t)) { $t -replace '\s+', ' ' }
        }
    }
    # the summary a compaction leaves is a user record too, and reads like one
    $userPrompt = { param($l) if ($l -notlike '*"isCompactSummary":true*') { Read-ClaudePrompt $l } }
    $slash = { param($l) Read-ClaudeSlashCommand $l }
    $newest = $true
    $field = {
        param($l, $n)
        $o = try { $l | ConvertFrom-Json } catch { $null }
        if ($o -and $o.PSObject.Properties[$n] -and $o.$n) { ([string]$o.$n -replace '\s+', ' ').Trim() }
    }
    try {
        $len = $fs.Length
        $out.Length = $len
        $pos = $len
        $carry = $null      # the start of the block after: the rest of the line this one ends in
        $skip = $false      # inside a line too long to keep
        $block = 262144
        $keep = 262144
        $utf8 = [System.Text.Encoding]::UTF8
        while ($pos -gt $From -and $out.Scanned -lt $Budget) {
            $n = [int][Math]::Min($block, $pos - $From)
            $pos -= $n
            $block = 1048576
            $buf = [byte[]]::new($n)
            [void]$fs.Seek($pos, [System.IO.SeekOrigin]::Begin)
            $got = 0
            while ($got -lt $n) { $r = $fs.Read($buf, $got, $n - $got); if ($r -le 0) { break }; $got += $r }
            $out.Scanned += $got
            $script:ChatOverlayBytesRead += $got
            if ($pos + $n -eq $len) {
                # a last line longer than the block is no record wanted, and
                # the next read starts part way into it
                $nl = [Array]::LastIndexOf($buf, [byte]10)
                $out.LineEnd = if ($nl -ge 0) { $pos + $nl + 1 } else { $pos }
            }
            $atStart = $pos -le $From
            $end = $n
            $tail = $carry
            if ($skip) {
                # this block ends inside the long line: drop that part
                $last = [Array]::LastIndexOf($buf, [byte]10)
                if ($last -lt 0) { continue }
                $end = $last + 1
                $tail = $null
                $skip = $false
            }
            $first = if ($atStart) { -1 } else { [Array]::IndexOf($buf, [byte]10, 0, $end) }
            $tailLen = if ($tail) { $tail.Length } else { 0 }
            if (-not $atStart -and $first -lt 0) {
                # the whole block is the middle of one line
                if ($end + $tailLen -gt $keep) { $skip = $true; $carry = $null; continue }
                $joined = [byte[]]::new($end + $tailLen)
                [Array]::Copy($buf, 0, $joined, 0, $end)
                if ($tailLen) { [Array]::Copy($tail, 0, $joined, $end, $tailLen) }
                $carry = $joined
                continue
            }
            $start = if ($atStart) { 0 } else { $first + 1 }
            if (-not $atStart) {
                if ($first -gt $keep) { $skip = $true; $carry = $null }
                else { $carry = [byte[]]::new($first); [Array]::Copy($buf, 0, $carry, 0, $first) }
            }
            $bytes = [byte[]]::new($end - $start + $tailLen)
            [Array]::Copy($buf, $start, $bytes, 0, $end - $start)
            if ($tailLen) { [Array]::Copy($tail, 0, $bytes, $end - $start, $tailLen) }
            $text = $utf8.GetString($bytes)
            if ($newest) {
                $newest = $false
                # Taken off the queue, and no user or assistant record since:
                # a slash command like /compact writes nothing until it ends.
                # A prompt's own record follows its dequeue within milliseconds.
                $dq = $text.LastIndexOf('"operation":"dequeue"', [StringComparison]::Ordinal)
                $said = [Math]::Max($text.LastIndexOf('"type":"user"', [StringComparison]::Ordinal), $text.LastIndexOf('"type":"assistant"', [StringComparison]::Ordinal))
                if ($dq -gt $said) { $out.Pending = Get-ChatLineStamp $text ($text.LastIndexOf([char]10, $dq) + 1) }
                $out.Settled = $said -gt $dq
                # when the chat was last at work: opening it writes records of
                # its own after, but none with a timestamp
                $active = Get-ChatLastStamp $text
                if ($active) { $out.ActiveAt = ConvertTo-ChatOverlayMs $active }
            }
            if (-not $out.Prompt) {
                $lp = Find-ChatRecordBack $text '"type":"last-prompt"' $lastPrompt
                # further back than the others: a turn's tool results are user
                # records too, and there can be dozens after the prompt
                $up = Find-ChatRecordBack $text '"type":"user"' $userPrompt 64
                $cr = Find-ChatRecordBack $text '"content":"<command-name>/' $slash 4
                # the newer of that and one led by its message tag, as 2.1.334
                # writes a command typed; a skill the model loads is led by it
                # too, so that look goes further back
                $cm = Find-ChatRecordBack $text '"content":"<command-message>' $slash 16
                if ($cm -and (-not $cr -or $cm.At -gt $cr.At)) { $cr = $cm }
                if ($lp) { $out.Last = $lp.Value }
                if ($up) { $out.UserAt = Get-ChatLineStamp $text $up.At }
                if ($cr) { $out.CommandAt = Get-ChatLineStamp $text $cr.At }
                # A slash command is no prompt to Claude Code: the last-prompt
                # records after it go on naming the prompt before. So it is the
                # newest thing sent until a prompt is typed after it. Otherwise
                # whichever is later in the file: a prompt still being answered
                # can be newer than the last last-prompt record.
                if ($cr -and -not (Test-ChatPromptAfter $text $cr.At $userPrompt)) { $out.Prompt = $cr.Value; $out.PromptKind = 'command' }
                elseif ($lp -and (-not $up -or $lp.At -ge $up.At)) { $out.Prompt = $lp.Value; $out.PromptKind = 'last' }
                elseif ($up) { $out.Prompt = $up.Value; $out.PromptKind = 'user' }
                if ($cr -and $out.PromptKind -ne 'command') { $out.After = $true }
            }
            if (-not $out.Mode) {
                $out.Mode = Get-ChatLastMode $text
            }
            if (-not $out.AiTitle) {
                $t = Find-ChatRecordBack $text '"type":"ai-title"' { param($l) & $field $l 'aiTitle' } 2
                if ($t) { $out.AiTitle = $t.Value }
            }
            if (-not $out.CustomTitle) {
                $t = Find-ChatRecordBack $text '"type":"custom-title"' { param($l) & $field $l 'customTitle' } 2
                if ($t) { $out.CustomTitle = $t.Value }
            }
            if ($out.Prompt -and ($out.AiTitle -or $out.CustomTitle) -and ($out.Mode -or -not $Mode)) { break }
        }
    }
    finally { $fs.Dispose() }
    return $out
}

function Find-ChatOverlayTranscript {
    # projects/<slug of cwd>/<id>.jsonl; failing that - the slug's case can
    # differ from the cwd the registry holds, which matters off Windows - the
    # one file of that name in any project
    param([string]$ClaudeHome, [string]$Cwd, [string]$SessionId)
    $root = Join-Path $ClaudeHome 'projects'
    if ($Cwd) {
        $p = Join-Path (Join-Path $root (Get-ChatSlug $Cwd)) "$SessionId.jsonl"
        if (Test-Path -LiteralPath $p) { return $p }
    }
    if (-not (Test-Path -LiteralPath $root)) { return $null }
    foreach ($d in @(Get-ChildItem -LiteralPath $root -Directory -EA SilentlyContinue)) {
        $p = Join-Path $d.FullName "$SessionId.jsonl"
        if (Test-Path -LiteralPath $p) { return $p }
    }
    return $null
}

# Deferred: DEFERRED.md "A pass allocates some 20 MB a second"
function Update-ChatOverlayText {
    <#
    The title, newest prompt and mode of one open chat, kept in $Ctx.Text by
    session id. The transcript is read again only when it grew, and then only the new
    part, from the end of the last whole line read (Find-ChatTailRecords'
    LineEnd). It had 64 KB of overlap, which put a string of 130 KB on the
    large object heap for each busy chat every pass; what only that part
    could say is kept from the read before instead: a dequeue stays pending
    until a user or assistant record comes after it, and a command is
    matched against the newest last-prompt seen. One that shrank was
    rewritten, and is read afresh. A chat with no transcript yet (opened,
    nothing sent) is looked for again every 30 s - every 2 s once it is at
    work, as its first prompt writes one: the window's note of it
    (Update-ChatHostWorkNotes) needs the path.
    #>
    param($Ctx, $Session)
    $sid = $Session.SessionId
    $st = $Ctx.Text[$sid]
    if (-not $st) {
        $st = @{ Path = $null; Len = -1; Prompt = $null; PromptKind = $null; Last = $null; CommandAt = $null; Pending = $null; AiTitle = $null; CustomTitle = $null; Sidecar = $null; First = $null; Mtime = $null
            TypedAt = $null; Mode = $null; LineEnd = 0; ActiveAt = $null }
        $Ctx.Text[$sid] = $st
    }
    if (-not $st.Path -or -not (Test-Path -LiteralPath $st.Path)) {
        $miss = $Ctx.Missing[$sid]
        $every = if ($Session.Status -in 'busy', 'waiting') { 2 } else { 30 }
        if ($miss -and ((Get-Date) - $miss).TotalSeconds -lt $every) { return }
        $st.Path = Find-ChatOverlayTranscript $Ctx.ClaudeHome $Session.Cwd $sid
        $st.Len = -1
        if (-not $st.Path) { $Ctx.Missing[$sid] = Get-Date; return }
        $Ctx.Missing.Remove($sid)
    }
    $fi = [System.IO.FileInfo]::new($st.Path)
    if (-not $fi.Exists -or $fi.Length -eq $st.Len) { return }
    $from = 0
    if ($st.Len -gt 0 -and $fi.Length -gt $st.Len) { $from = [Math]::Max($st.LineEnd, $fi.Length - 8MB) }
    else { $st.Prompt = $null; $st.PromptKind = $null; $st.Last = $null; $st.CommandAt = $null; $st.Pending = $null; $st.AiTitle = $null; $st.CustomTitle = $null; $st.First = $null; $st.TypedAt = $null; $st.Mode = $null; $st.ActiveAt = $null }
    # the mode it runs in: the newest the new part names, else the one before
    # (the phone board's chat view says it, ConvertTo-ChatqPhoneBoard) -
    # looked for past the prompt while none is known yet
    $r = Find-ChatTailRecords $st.Path -From $from -Mode:(-not $st.Mode)
    if ($r.Mode) { $st.Mode = $r.Mode }
    # when something was last typed into it - a prompt or a slash command -
    # which a job waiting on you there takes as its answer
    # (Close-ChatqAnsweredJobs)
    $typed = Get-ChatTypedAt $r
    if ($typed -and (-not $st.TypedAt -or $typed -gt [int64]$st.TypedAt)) { $st.TypedAt = $typed }
    if ($r.CustomTitle) { $st.CustomTitle = $r.CustomTitle }
    if ($r.AiTitle) { $st.AiTitle = $r.AiTitle }
    # A command found earlier stays the newest thing sent while the new part
    # holds only a last-prompt record re-written with the prompt before it -
    # Claude Code writes one after every turn, command or not. A prompt typed
    # since, even the same words again, is newer by its own timestamp.
    $typed = $r.UserAt -and $st.CommandAt -and [int64]$r.UserAt -gt [int64]$st.CommandAt
    $keep = $st.PromptKind -eq 'command' -and $r.PromptKind -eq 'last' -and -not $r.After -and $r.Last -eq $st.Last -and -not $typed
    if ($r.Prompt -and -not $keep) { $st.Prompt = $r.Prompt; $st.PromptKind = $r.PromptKind; $st.CommandAt = $r.CommandAt }
    # the newest last-prompt seen, in a part read before too: a command
    # read with none beside it is matched against the one before it
    if ($r.Last) { $st.Last = $r.Last }
    # taken off the queue in a part read before, with nothing since to end it
    if ($r.Pending -or $r.Settled) { $st.Pending = $r.Pending }
    # a part holding only what opening the chat wrote keeps the time before
    if ($r.ActiveAt) { $st.ActiveAt = $r.ActiveAt }
    $st.Len = $r.Length
    $st.LineEnd = $r.LineEnd
    $st.Mtime = $fi.LastWriteTime
    # a rename made in the panel sits beside the transcript
    $side = Join-Path (Join-Path $fi.DirectoryName $sid) 'custom-title.json'
    if (Test-Path -LiteralPath $side) {
        try { $st.Sidecar = [string](([System.IO.File]::ReadAllText($side, [System.Text.Encoding]::UTF8) | ConvertFrom-Json).customTitle) } catch {}
    }
    if (-not $st.CustomTitle -and -not $st.Sidecar -and -not $st.AiTitle -and -not $st.First) {
        # nothing has titled it yet: its first prompt, as the panel would show
        $c = Read-ChatChunk $st.Path 262144
        if ($c) {
            # no @() round it: it hands back one array, which @() would wrap
            # whole, and every line then read as one
            foreach ($l in (Get-ChatJsonLines $c.Head '"type":"user"' 4)) {
                $t = Read-ClaudePrompt $l
                if ($t) { $st.First = $t; break }
            }
        }
    }
}

# Deferred: DEFERRED.md "Background work on the overlay: what it leaves out"
function Update-ChatOverlayBackground {
    <#
    The workflows, background agents and background shells each open chat
    started that are still at work, by session id. The turn that starts one
    ends at once, so Claude's registry calls the chat idle while the work
    goes on - in whatever folder the chat is. Judged as Test-ChatIdle and
    the reload wait judge it (Get-ChatBackgroundTasks' reading), shells
    added: only a chat whose every process is idle - busy or waiting says
    enough - and only starts made since its first open process started,
    since the work dies with the process that ran it. None a print-mode run
    made once no such run of the chat is alive (Test-ChatPrintLive, over
    -Alive: every live entry, print mode too). -Live: the pass's
    interactive entries.
    Shells count as many of the newest as there are shells running under
    the chat's processes (Get-ChatShellChildCount) - one stopped from the
    task list leaves nothing in the transcript - or all of them when that
    cannot be told. The reload checks leave shells out, since a dev server
    never ends; the overlay only shows, and says shell, so a server reads as
    what it is.
    Each transcript - the one Update-ChatOverlayText found - is read on from
    where the last pass stopped (Update-ChatBackgroundScan, kept in -Cache
    by path), and not at all while it is untouched since that process
    started. One not yet read to its end counts as none until it is: an
    end further on would take back what the part read says. Past -SliceMs
    on -Watch, the pass's clock, a pass reads one transcript and no more:
    the rest keep what their last reading said. -Whole reads each to its
    end at once, for a caller no next pass follows - cyberdeck -Print,
    the phone board's scan.
    Returns session id -> @{ Count; Workflows; Agents; Shells; Since (epoch
    ms of the oldest start, or $null) }, for Get-ChatOverlayRows.
    #>
    param([hashtable]$Cache, [object[]]$Live, [object[]]$Alive, [hashtable]$Texts, $Watch, [int]$SliceMs = $script:ChatOverlaySliceMs,
        [switch]$Whole)
    $out = @{}
    if ($null -eq $Cache) { return $out }
    if ($Whole) { $Watch = $null }
    $bySid = [ordered]@{}
    foreach ($e in @($Live)) {
        if (-not $e -or -not $e.SessionId) { continue }
        $sid = [string]$e.SessionId
        if (-not $bySid.Contains($sid)) { $bySid[$sid] = [System.Collections.Generic.List[object]]::new() }
        $bySid[$sid].Add($e)
    }
    $keep = @{}
    $work = 0
    foreach ($sid in @($bySid.Keys)) {
        $es = @($bySid[$sid])
        $t = if ($Texts) { $Texts[$sid] } else { $null }
        $path = if ($t) { [string]$t.Path } else { '' }
        if (-not $path) { continue }
        $keep[$path] = $true
        if (@($es | Where-Object { $_.Status -in 'busy', 'waiting' }).Count) { continue }
        $since = [datetime]::MaxValue
        foreach ($e in $es) { $s = Get-ChatqEntryStart $e; if ($s -lt $since) { $since = $s } }
        $fi = [System.IO.FileInfo]::new($path)
        # untouched since its first process started: that has started nothing
        if (-not $fi.Exists -or $fi.LastWriteTime -lt $since) { continue }
        $st = $Cache[$path]
        # one reading a pass whatever the time, as the Recent list takes one:
        # the transcripts before it can use the whole slice pass after pass
        $late = $Watch -and $work -gt 0 -and $Watch.ElapsedMilliseconds -gt $SliceMs
        if (-not $st) {
            if ($late) { continue }
            $st = @{}
            $Cache[$path] = $st
        }
        if (-not $late -and ($fi.Length -ne $st.Offset -or -not $st.Done)) {
            $work++
            Update-ChatBackgroundScan $st $path
            # -Whole: to its end now, a piece at a time - no next pass goes on
            while ($Whole -and -not $st.Done) {
                $was = $st.Offset
                Update-ChatBackgroundScan $st $path
                if ($st.Offset -eq $was) { break }
            }
        }
        if (-not $st.Done) { continue }
        $skip = -not (Test-ChatPrintLive $Alive $sid)
        $open = @(Select-ChatBackgroundOpen $st.Open $since -SkipPrint:$skip -Shells -SessionDir (Get-ChatSessionDir $path))
        $shells = @($open | Where-Object { $_.Kind -eq 'shell' })
        if ($shells.Count) {
            # every process of the chat, a print-mode run's too: its shells
            # are under it. As many of the newest as there are shells there -
            # one stopped from the task list leaves no mark in the transcript
            $pids = @(@($es) + @(@($Alive) | Where-Object { $_ -and [string]$_.SessionId -eq $sid }) |
                ForEach-Object { [int](Get-ChatField $_ 'Pid') } | Where-Object { $_ -gt 0 } | Select-Object -Unique)
            $n = Get-ChatShellChildCount $pids
            if ($null -ne $n -and $n -lt $shells.Count) {
                $gone = @($shells | Select-Object -First ($shells.Count - $n) | ForEach-Object { $_.Id })
                $open = @($open | Where-Object { $_.Id -notin $gone })
            }
        }
        if (-not $open.Count) { continue }
        $first = $null
        foreach ($o in $open) { if ($o.At -and (-not $first -or $o.At -lt $first)) { $first = $o.At } }
        $out[$sid] = [pscustomobject]@{
            Count     = $open.Count
            Workflows = @($open | Where-Object { $_.Kind -eq 'workflow' }).Count
            Agents    = @($open | Where-Object { $_.Kind -eq 'agent' }).Count
            Shells    = @($open | Where-Object { $_.Kind -eq 'shell' }).Count
            Since     = $(if ($first) { ConvertTo-ChatOverlayMs $first } else { $null })
        }
    }
    foreach ($k in @($Cache.Keys)) { if (-not $keep[$k]) { $Cache.Remove($k) } }
    return $out
}

# Windows' own process list, pid, parent and file name alone, in a
# millisecond or two: Toolhelp32. A WMI query costs 0.4 s, far too much for
# the thread the Windows panel draws on.
$script:ChatProcSnapCode = @'
using System;
using System.Collections.Generic;
using System.Runtime.InteropServices;

public static class ChatProcSnap {
    [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
    struct Entry32 {
        public uint dwSize; public uint cntUsage; public uint th32ProcessID; public IntPtr th32DefaultHeapID;
        public uint th32ModuleID; public uint cntThreads; public uint th32ParentProcessID; public int pcPriClassBase;
        public uint dwFlags; [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 260)] public string szExeFile;
    }
    [DllImport("kernel32.dll", SetLastError = true)] static extern IntPtr CreateToolhelp32Snapshot(uint flags, uint pid);
    [DllImport("kernel32.dll", CharSet = CharSet.Unicode)] static extern bool Process32FirstW(IntPtr h, ref Entry32 e);
    [DllImport("kernel32.dll", CharSet = CharSet.Unicode)] static extern bool Process32NextW(IntPtr h, ref Entry32 e);
    [DllImport("kernel32.dll")] static extern bool CloseHandle(IntPtr h);
    // "<parent pid>|<file name>" per process; null when Windows gives none
    public static string[] Children() {
        IntPtr h = CreateToolhelp32Snapshot(2, 0);
        if (h == IntPtr.Zero || h == new IntPtr(-1)) { return null; }
        List<string> found = new List<string>();
        try {
            Entry32 e = new Entry32();
            e.dwSize = (uint)Marshal.SizeOf(typeof(Entry32));
            if (Process32FirstW(h, ref e)) {
                do { found.Add(e.th32ParentProcessID + "|" + e.szExeFile); } while (Process32NextW(h, ref e));
            }
        }
        finally { CloseHandle(h); }
        return found.ToArray();
    }
}
'@
# the last list taken, kept for ChatShellChildTtlSeconds: one serves every
# chat of a pass
$script:ChatShellChildList = $null
$script:ChatShellChildTtlSeconds = 3
# tests: stands in for the process list - given a pid, how many shells are
# under it, or $null
$script:ChatShellChildSeam = $null

# Deferred: DEFERRED.md "Background shells and "safe to reload""
# Deferred: DEFERRED.md "The self-test on a slow machine: what is left"
function Get-ChatShellChildCount {
    <#
    How many shells run straight under these chat processes (-Pids): Claude
    Code's Bash tool starts one for each command, bash.exe on Windows, and a
    background command is one of them for as long as it runs. A chat Claude
    calls idle runs no other command there - but a background agent it
    started runs its own, so the count is an upper bound, not a match.
    Only a shell counts: the console host is always there, and MCP servers
    are node, python, npx or cmd. $null when it cannot be told: off Windows,
    or Windows gave no list.
    #>
    param([int[]]$Pids, [datetime]$Now = (Get-Date))
    $want = @($Pids | Where-Object { $_ -gt 0 })
    if (-not $want.Count) { return $null }
    if ($script:ChatShellChildSeam) {
        $n = 0
        foreach ($p in $want) {
            $c = & $script:ChatShellChildSeam $p
            if ($null -eq $c) { return $null }
            $n += [int]$c
        }
        return $n
    }
    if (-not $script:ChatqIsWindows) { return $null }
    $l = $script:ChatShellChildList
    if (-not $l -or $l.At -gt $Now -or ($Now - $l.At).TotalSeconds -ge $script:ChatShellChildTtlSeconds) {
        $rows = $null
        try {
            if (-not ('ChatProcSnap' -as [type])) { Invoke-ChatCompile { Add-Type -TypeDefinition $script:ChatProcSnapCode } }
            $rows = [ChatProcSnap]::Children()
        }
        catch { $rows = $null }
        $l = @{ At = $Now; Rows = $rows }
        $script:ChatShellChildList = $l
    }
    if ($null -eq $l.Rows) { return $null }
    $n = 0
    foreach ($r in $l.Rows) {
        $bar = $r.IndexOf('|')
        if ($bar -lt 1 -or [int]$r.Substring(0, $bar) -notin $want) { continue }
        if ($r.Substring($bar + 1) -match '^(bash|sh|zsh|dash|fish)(\.exe)?$') { $n++ }
    }
    return $n
}

function Format-ChatOverlayBackground {
    # A row's words for the background work it has out (Update-ChatOverlayBackground):
    # workflow, 2 workflows, agent, 3 agents, shell, 2 shells - or
    # background, for a mix or a start of none of these kinds. Pure.
    param($Info)
    $n = [int](Get-ChatField $Info 'Count')
    if ($n -le 0) { return '' }
    foreach ($k in @(@('Workflows', 'workflow'), @('Agents', 'agent'), @('Shells', 'shell'))) {
        if ([int](Get-ChatField $Info $k[0]) -eq $n) { if ($n -eq 1) { return $k[1] } else { return "$n $($k[1])s" } }
    }
    return 'background'
}

function Get-ChatTypedAt {
    # when the newest thing typed into a chat was sent - a prompt or a slash
    # command - from Find-ChatTailRecords' answer, as epoch ms; $null for none
    param($Records)
    $at = $null
    foreach ($v in @($Records.UserAt, $Records.CommandAt)) { if ($v -and (-not $at -or [int64]$v -gt $at)) { $at = [int64]$v } }
    return $at
}

function Test-ChatqJobAnswered {
    # A job parked on needs-input is answered once something was typed into
    # its chat after it stopped - in VS Code, a terminal, or by a later job.
    # Its own prompt went in before it stopped, so never counts. Pure.
    param($Job, $TypedAt)
    if (-not $Job -or [string]$Job.state -ne 'needs-input' -or -not $TypedAt) { return $false }
    $end = ConvertTo-ChatqDate $Job.endedAt
    if (-not $end) { return $false }
    return [int64]$TypedAt -gt (ConvertTo-ChatOverlayMs $end)
}

function Close-ChatqAnsweredJobs {
    <#
    The jobs parked on needs-input whose chat has been answered since - the
    run could not go on, and you went on in the chat yourself - skipped, as a
    reply from the phone skips one: left as they were, the overlay, chatqlist
    and the phone's status went on saying the chat needs you. An open chat
    answers from what the overlay reads of it anyway ($Ctx.Text); one not
    open, from its transcript's tail, read only once it has changed since the
    job stopped, and at most once a minute ($Ctx.Answered). Each is looked up
    again right before it is skipped: a reply may have requeued it meanwhile.
    The ids skipped.
    #>
    param($Ctx, [datetime]$Now = (Get-Date))
    if (-not $Ctx.Answered) { $Ctx.Answered = @{} }
    $out = [System.Collections.Generic.List[string]]::new()
    foreach ($jw in @($Ctx.Jobs)) {
        $j = if ($jw) { $jw.Job } else { $null }
        if (-not $j -or [string]$j.state -ne 'needs-input' -or $j.provider -ne 'claude' -or -not $j.sessionId) { continue }
        $t = $Ctx.Text[[string]$j.sessionId]
        $typed = if ($t) { $t.TypedAt } else { $null }
        if (-not $typed -and $j.path) {
            $seen = $Ctx.Answered[[string]$j.id]
            $fi = [System.IO.FileInfo]::new([string]$j.path)
            $end = ConvertTo-ChatqDate $j.endedAt
            if ($fi.Exists -and $end -and $fi.LastWriteTime -gt $end -and
                (-not $seen -or ($seen.Len -ne $fi.Length -and ($Now - $seen.At).TotalSeconds -ge 60))) {
                $typed = Get-ChatTypedAt (Find-ChatTailRecords $fi.FullName)
                $Ctx.Answered[[string]$j.id] = @{ Len = $fi.Length; At = $Now; TypedAt = $typed }
            }
            elseif ($seen) { $typed = $seen.TypedAt }
        }
        if (-not (Test-ChatqJobAnswered $j $typed)) { continue }
        $cur = Find-ChatqJob $j.id -Exact
        if (-not $cur -or [string]$cur.state -ne 'needs-input') { continue }
        Complete-ChatqJob $cur 'skipped' ([pscustomobject]@{ kind = 'skipped'; reason = 'answered in the chat' }) 'answered in the chat'
        $Ctx.Answered.Remove([string]$j.id)
        $out.Add([string]$j.id)
    }
    return $out.ToArray()
}

function Sync-ChatqAnsweredJobs {
    <#
    Close-ChatqAnsweredJobs for a reader with no overlay behind it - chatqlist
    and the phone's Status - so either says what the overlay would when the
    overlay is not running: a job whose chat you went on in is skipped before
    it is listed. No open chat is known here, so each needs-input job's
    transcript tail is read, and only for a job whose chat moved after it
    stopped - most never did, and cost a file stat. $Jobs is what the caller
    already read; the ids skipped, or none when anything went wrong - a list
    that stays a little stale beats one that fails.
    #>
    param([object[]]$Jobs)
    $wait = @($Jobs | Where-Object { $_ -and [string]$_.state -eq 'needs-input' })
    if (-not $wait) { return @() }
    $ctx = @{ Jobs = @($wait | ForEach-Object { [pscustomobject]@{ Job = $_; First = '' } }); Text = @{}; Answered = @{} }
    try { return @(Close-ChatqAnsweredJobs $ctx) } catch { return @() }
}

# the process whose window is in front, read, never set: for the headless
# host, which has no ChatOverlayNative (Get-ChatForegroundPid) - a type of
# its own, compiled the first time a chat finishes there
$script:ChatForegroundCode = @'
using System;
using System.Runtime.InteropServices;

public static class ChatForeground {
    [DllImport("user32.dll")] static extern IntPtr GetForegroundWindow();
    [DllImport("user32.dll")] static extern uint GetWindowThreadProcessId(IntPtr h, out uint pid);
    public static int Pid() {
        IntPtr h = GetForegroundWindow();
        if (h == IntPtr.Zero) { return 0; }
        uint pid;
        GetWindowThreadProcessId(h, out pid);
        return (int)pid;
    }
}
'@

# AllowSetForegroundWindow, called by the shell that asks for the console
# (cyberdeck -Console): a type of its own, as only that shell needs it
$script:ChatForegroundGrantCode = @'
using System;
using System.Runtime.InteropServices;

public static class ChatForegroundGrant {
    [DllImport("user32.dll")] static extern bool AllowSetForegroundWindow(uint pid); // allow-input-hijack - a right handed on, for the user's own cyberdeck -Console
    public static bool Allow(int pid) { return AllowSetForegroundWindow((uint)pid); } // allow-input-hijack - as above
}
'@

# Every process with its parent, file name and start, as ChatProcSnap's
# Toolhelp32 list beside the start Windows keeps for each: some 15 ms for
# 370 processes, where the Win32_Process query it stands in for took 0.2 to
# 0.4 s on the thread the Windows panel draws on. A type of its own, not
# more of ChatProcSnap: a process holding that one from an older copy of
# the script would have no such call. The fields are named as
# Win32_Process names them, so either is read the same way.
$script:ChatProcTableCode = @'
using System;
using System.Collections.Generic;
using System.Runtime.InteropServices;

public static class ChatProcTable {
    [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
    struct Entry32 {
        public uint dwSize; public uint cntUsage; public uint th32ProcessID; public IntPtr th32DefaultHeapID;
        public uint th32ModuleID; public uint cntThreads; public uint th32ParentProcessID; public int pcPriClassBase;
        public uint dwFlags; [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 260)] public string szExeFile;
    }
    public class Proc { public int ProcessId; public int ParentProcessId; public string Name; public DateTime? CreationDate; }
    [DllImport("kernel32.dll", SetLastError = true)] static extern IntPtr CreateToolhelp32Snapshot(uint flags, uint pid);
    [DllImport("kernel32.dll", CharSet = CharSet.Unicode)] static extern bool Process32FirstW(IntPtr h, ref Entry32 e);
    [DllImport("kernel32.dll", CharSet = CharSet.Unicode)] static extern bool Process32NextW(IntPtr h, ref Entry32 e);
    [DllImport("kernel32.dll")] static extern bool CloseHandle(IntPtr h);
    [DllImport("kernel32.dll")] static extern IntPtr OpenProcess(uint access, bool inherit, uint pid);
    [DllImport("kernel32.dll")] static extern bool GetProcessTimes(IntPtr h, out long created, out long exited, out long kernel, out long user);
    // every process; null when Windows gives no list
    public static Proc[] List() {
        IntPtr h = CreateToolhelp32Snapshot(2, 0);
        if (h == IntPtr.Zero || h == new IntPtr(-1)) { return null; }
        List<Proc> found = new List<Proc>();
        try {
            Entry32 e = new Entry32();
            e.dwSize = (uint)Marshal.SizeOf(typeof(Entry32));
            if (Process32FirstW(h, ref e)) {
                do {
                    Proc p = new Proc();
                    p.ProcessId = (int)e.th32ProcessID;
                    p.ParentProcessId = (int)e.th32ParentProcessID;
                    p.Name = e.szExeFile;
                    p.CreationDate = Started(e.th32ProcessID);
                    found.Add(p);
                } while (Process32NextW(h, ref e));
            }
        }
        finally { CloseHandle(h); }
        return found.ToArray();
    }
    // when a process started, in local time; null where Windows will not
    // say - System, a process this user may not look at
    static DateTime? Started(uint pid) {
        IntPtr p = OpenProcess(0x1000, false, pid);   // PROCESS_QUERY_LIMITED_INFORMATION
        if (p == IntPtr.Zero) { return null; }
        try {
            long created, exited, kernel, user;
            if (!GetProcessTimes(p, out created, out exited, out kernel, out user) || created <= 0) { return null; }
            return DateTime.FromFileTime(created);
        }
        finally { CloseHandle(p); }
    }
}
'@

# tests: how many transcripts the Recent list has read, and how many times
# it has listed them
$script:ChatOverlayRecentReads = 0
$script:ChatOverlayRecentLists = 0

function Format-ChatOverlayCutOff {
    # what a chat the limit, a 529 or a VS Code window's restart stopped is
    # waiting on - the restart said as what it was, running out of memory
    # or a crash where VS Code's log said so (Format-ChatRestartCause).
    # -Auto: its auto-continue state (Get-ChatqAutoState), whose short
    # words say it
    param($CutOff, [datetime]$Now = (Get-Date), $Auto)
    if ($Auto -and $Auto.Words) { return [string]$Auto.Words }
    if ($CutOff.Why -eq 'overloaded') { return '529 - waits for Claude' }
    if ($CutOff.Why -eq 'restart') { return "cut off - $(Format-ChatRestartCause ([string](Get-ChatField $CutOff 'Cause')))" }
    $at = Format-ChatOverlayResetAt (ConvertTo-ChatOverlayMs $CutOff.ResetsAt) $Now
    if ($at) { return "cut off - resets $at" }
    return 'cut off - limit over'
}

function Format-ChatOverlayResetAt {
    # A reset still ahead as a clock time: HH:mm on today's date, with the
    # day otherwise; '' when there is none or it has passed. Pure.
    param($ResetsAtMs, [datetime]$Now = (Get-Date))
    if (-not $ResetsAtMs) { return '' }
    $at = try { [DateTimeOffset]::FromUnixTimeMilliseconds([int64]$ResetsAtMs).LocalDateTime } catch { $null }
    if (-not $at -or $at -le $Now) { return '' }
    return (Format-ChatqClockTime $at $Now)
}

function Get-ChatOverlayWhere {
    # A registry entry's entrypoint as a row's where: vscode for a VS Code
    # panel; run for a print-mode run (Claude Code's SDK entrypoints, which
    # claude -p stamps - chatq's queued prompts among them), which no one
    # types in, so it is no terminal; terminal for any other; '' for none.
    # Pure.
    param([string]$Entrypoint)
    if (-not $Entrypoint) { return '' }
    if ($Entrypoint -eq 'claude-vscode') { return 'vscode' }
    if ($Entrypoint -cin $script:ChatSdkEntrypoints) { return 'run' }
    return 'terminal'
}

function Format-ChatOverlayDeferral {
    # What a queued job waits on when the watcher held it back for a reason
    # of its own (Invoke-ChatqJob): a background command its chat started -
    # since the oldest one's start - or you, in the chat's tab. The words
    # every reader shares: the panel's rows, the console, the phone - made
    # by Format-ChatqDeferWhy, as the lists' and the history's are, so the
    # two never drift apart. $null for any other wait, which the ETA says,
    # and once the hold has run out: the reason stays on the job after it,
    # and would be read as a later hold's. Pure.
    param($Job, [datetime]$Now = (Get-Date))
    if (-not $Job -or [string](Get-ChatField $Job 'state') -ne 'queued') { return $null }
    $du = ConvertTo-ChatqDate (Get-ChatField $Job 'deferUntil')
    if (-not $du -or $du -le $Now) { return $null }
    return (Format-ChatqDeferWhy $Job $Now)
}

function Get-ChatOverlayStateText {
    # the words at the right of a row: what it is doing, a queued prompt it
    # carries (Get-ChatOverlayStateWords), and for how long
    param($Row, [datetime]$Now = (Get-Date))
    $words = Get-ChatOverlayStateWords $Row
    # the reset, or what it waits on, is what it says - not how long ago
    if ([string]$Row.status -eq 'cutoff') { return $words }
    $age = ''
    if ($Row.since -and $Row.status -ne 'queued') {
        $age = ' ' + (Get-ChatAge ([DateTimeOffset]::FromUnixTimeMilliseconds([int64]$Row.since).LocalDateTime))
    }
    return "$words$age"
}

function Get-ChatOverlayStateWords {
    # a row's state words with no age: what it is doing, and a queued
    # prompt it carries. The Windows panel's rows say these beside a clock
    # (Get-ChatOverlayRowClock), which tells the time. A prompt the watcher
    # holds back for a reason of its own says that reason
    # (Format-ChatOverlayDeferral, the job's wait) where its send time
    # would be. Pure.
    param($Row)
    $what = switch ([string]$Row.status) {
        'waiting' { if ($Row.detail) { [string]$Row.detail } else { 'needs you' } }
        'needs-input' { 'needs you' }
        # a chat's own background work says what it is (Get-ChatOverlayRows)
        'busy' { if ($Row.detail) { [string]$Row.detail } else { 'working' } }
        'running' { 'running' }
        # a chat whose job's watch tab is all that is open says how the job
        # ended (Get-ChatOverlayRows' ended) where it would say idle
        'idle' { if ([string](Get-ChatField $Row 'ended')) { [string](Get-ChatField $Row 'ended') } else { 'idle' } }
        'cutoff' { return [string]$Row.detail }
        default { [string]$Row.status }
    }
    $badge = ''
    if ($Row.job) {
        $j = $Row.job
        $jt = switch ([string]$j.state) {
            'queued' {
                if (Get-ChatField $j 'wait') { [string]$j.wait }
                elseif (-not $j.eta) { 'queued' }
                elseif ([string]$j.eta -match '^(\d|[A-Z][a-z]{2} \d)') { "sends $($j.eta)" }
                else { [string]$j.eta }
            }
            'running' { 'running' }
            'needs-input' { 'needs you' }
            default { [string]$j.state }
        }
        if ($Row.kind -eq 'job' -or $Row.status -eq $j.state) { $what = "#$($j.seq) $jt" }
        else { $badge = "#$($j.seq) $jt $($script:ChatqDot) " }
    }
    return "$badge$what"
}

function Get-ChatOverlayCutOffReset {
    # when a cut-off chat's limit resets, as epoch ms, for its row's clock
    # to count down to (Get-ChatOverlayRowClock); $null for a 529 or a
    # restart, which have none. Pure.
    param($CutOff)
    if ([string](Get-ChatField $CutOff 'Why') -in 'overloaded', 'restart') { return $null }
    return (ConvertTo-ChatOverlayMs (Get-ChatField $CutOff 'ResetsAt'))
}

# Deferred: DEFERRED.md "A chat open in a bare root, and the overlay's rows"
function Get-ChatOverlayRows {
    <#
    One row per chat, most urgent first. A chat open in two windows is one
    row, with the more urgent of their states. A prompt queued for a chat that
    is open rides on that chat's row; any other job gets a row of its own.
    Pure - everything comes in as parameters - so the tests drive it directly.
      rank 0    waiting on you, or a job that needs input  oldest first
      rank 0.5  cut off by the limit or a 529              newest first
      rank 1    working                                    newest first
      rank 2    a job running                              newest first
      rank 3    idle                                       newest first
      rank 4    queued                                     in queue order
    An idle session row's time is when its transcript was last at work
    (-Texts' ActiveAt), else the registry's: opening an old chat starts a
    process whose entry says now.
    -CutOff: Get-ChatqCutOffChats' rows. An open, idle chat among them takes
    the cut-off state; one not open gets a row of its own; one a job is
    queued or running for leaves it to the job.
    A session row's where: vscode, run or terminal, from its registry
    entry's entrypoint (Get-ChatOverlayWhere), empty when it has none; job
    and cut-off rows run nowhere.
    -Unread: session ids that finished a turn while you were elsewhere,
    since you last opened them from the overlay (Update-ChatOverlayUnread);
    their rows carry unread, the rest not.
    A session row's mode: the permissionMode its transcript last named
    (Update-ChatOverlayText), $null when none was read; the phone board
    says it (ConvertTo-ChatqPhoneBoard).
    -Auto: auto-continue's state per cut-off chat's session id
    (Get-ChatqAutoState). A cut-off row carries it as auto - state, words,
    long, why, seq, jobId - and its words at the right. A continue
    auto-continue queued stays on its chat's cut-off row, magenta, instead
    of taking the row away as a job you queued does: it gets no row of its
    own. Running, it is any job's.
    -Background: Update-ChatOverlayBackground's answer. A chat Claude calls
    idle with a workflow, a background agent or a background shell still at
    work reads as working - busy, with those words (workflow, 2 agents,
    shell) where working would be, its time the oldest one's, and
    background - count, workflows, agents, shells - on its row.
    -Tabs: Read-ChatOpenTabs' answer, VS Code's Claude tabs with no process.
    One whose chat has no row from -Sessions and whose transcript -Texts
    found is a row as an idle session's is, with no pids, where vscode, its
    time the transcript's (its ActiveAt, else its write time), and tab:
    cut-offs, jobs and -Background take it
    as they take that one, and Recent leaves it out by its row.
    A tab that is a job's watch tab (Job) also carries watchJob and ended,
    the job's id and state word, and its row says that word where an idle
    one says idle (Get-ChatOverlayStateWords). One of a Codex job's chat
    (Provider codex) has no transcript to wait for: its row is made at once,
    titled by the tab's Title (else its label), its time the job's EndedAt,
    provider codex, no prompt - and none at all while a job of that chat is
    queued or running, which has its own row.
    -SendAt: Get-ChatqEta's own -SendAt, the time each queued job sends; its row
    carries it as sendAt, epoch ms, and a cut-off row its reset as
    resetsAt (Get-ChatOverlayCutOffReset), for the clocks to count down
    to (Get-ChatOverlayRowClock). Every row carries stateWords, its
    stateText with no age.
    A cut-off row carries stop, what stopped it: limit, overloaded (a
    529), or what ended its window's chats - oom, crash, else restart
    (Format-ChatRestartCause). The native panel's lines tell them apart
    (native/overlay/src/events.rs); native/vectors/overlay-events.json
    pins it.
    #>
    param([object[]]$Sessions, [hashtable]$Texts, [object[]]$Jobs, [hashtable]$Eta, [datetime]$Now = (Get-Date), [object[]]$CutOff, [hashtable]$Unread,
        [hashtable]$Auto, [hashtable]$Background, [object[]]$Tabs, [hashtable]$SendAt)
    $rankOf = @{ 'waiting' = 0; 'needs-input' = 0; 'cutoff' = 0.5; 'busy' = 1; 'running' = 2; 'idle' = 3; 'queued' = 4 }
    $ms = { param($v) ConvertTo-ChatOverlayMs $v }
    $nowMs = ConvertTo-ChatOverlayMs $Now
    $bySid = [ordered]@{}
    foreach ($s in @($Sessions)) {
        if (-not $s -or -not $s.SessionId) { continue }
        $st = if ($s.Status -in 'waiting', 'busy') { [string]$s.Status } else { 'idle' }
        $since = $null
        foreach ($v in @($s.StatusUpdatedAt, $s.UpdatedAt, $s.StartedAt)) { if ($v) { $since = & $ms $v; break } }
        $wf = $s.WaitingFor
        $detail = if ($st -ne 'waiting' -or -not $wf) { $null } elseif ($wf -is [string]) { $wf } else { 'needs you' }
        # where it runs: a VS Code panel; a print-mode run - chatq's queued
        # prompt, or someone's claude -p - which no one types in; or a
        # terminal, any other entrypoint
        $where = Get-ChatOverlayWhere ([string](Get-ChatField $s 'Entrypoint'))
        $row = $bySid[$s.SessionId]
        if ($row) {
            $row.pids = @($row.pids) + @($s.Pid)
            # a run going in beside a window's copy is what the chat is
            # doing now, so it wins the mark
            if (-not $row.where -or $where -eq 'run') { $row.where = $where }
            if ($rankOf[$st] -lt $row.rank) { $row.status = $st; $row.chat = $st; $row.rank = $rankOf[$st]; $row.detail = $detail; $row.since = $since }
            continue
        }
        $t = if ($Texts) { $Texts[$s.SessionId] } else { $null }
        # A panel keeps a process for a new chat tab before anything is sent
        # in it: no transcript, nothing to show, and one for every window.
        if ($st -eq 'idle' -and $t -and -not $t.Path) { continue }
        # Idle since its last record, not since the registry last moved:
        # opening an old chat starts a process, which stamps it now.
        if ($st -eq 'idle' -and $t -and $t.ActiveAt) { $since = [int64]$t.ActiveAt }
        $title = $null
        if ($t) { foreach ($c in @($t.CustomTitle, $t.Sidecar, $t.AiTitle, $t.First)) { if ($c) { $title = $c; break } } }
        if (-not $title) { $title = $s.Name }
        if (-not $since -and $t -and $t.Mtime) { $since = & $ms $t.Mtime }
        $leaf = if ($s.Cwd) { Split-Path ([string]$s.Cwd).TrimEnd('\', '/') -Leaf } else { '' }
        $prompt = if ($t -and $t.Prompt) { [string]$t.Prompt } else { $null }
        $kind = if ($t) { $t.PromptKind } else { $null }
        # working on something sent that has left no record for 3 s: not the
        # prompt before it, so that is not what to show
        if ($st -eq 'busy' -and $t -and $t.Pending -and ($nowMs - [int64]$t.Pending) -ge 3000) { $prompt = $script:ChatOverlayPendingText; $kind = 'pending' }
        if ($prompt -and $prompt.Length -gt 240) { $prompt = $prompt.Substring(0, 239) + $script:ChatqEllipsis }
        $bySid[$s.SessionId] = [pscustomobject]@{
            key = "s:$($s.SessionId)"; kind = 'session'; provider = 'claude'; status = $st; chat = $st; rank = $rankOf[$st]
            project = $leaf; title = (Format-ChatTitle $title 80); prompt = $prompt; promptKind = $kind
            detail = $detail; since = $since; sessionId = $s.SessionId; pids = @($s.Pid); cwd = [string]$s.Cwd; job = $null; order = 0; stateText = ''
            where = $where; unread = [bool]($Unread -and $Unread[[string]$s.SessionId])
            mode = $(if ($t -and $t.Mode) { [string]$t.Mode } else { $null })
            # false while the title is still the first prompt: the overlay's
            # NEW QUEST banner waits for the AI's (card::titled)
            titled = [bool](-not $t -or $t.CustomTitle -or $t.Sidecar -or $t.AiTitle)
        }
    }
    # A VS Code tab with no process behind it (Read-ChatOpenTabs): a
    # window's reload brings its Claude tabs back, and none starts one until
    # something is sent in it. Open all the same, so a row as an idle open
    # chat's - no pids, its time the transcript's - once its transcript was
    # found; a chat with a process keeps that one's row.
    # A job's watch tab (Read-ChatOpenTabs' Job) is the same, for a job that
    # has ended: its chat is idle here, and says how the job ended (ended,
    # watchJob) where a row says idle. A Codex or Antigravity job's chat has no Claude
    # transcript, so its row needs no text - title and time are the tab's
    # own - and none while a queued or running job of that chat has the j:
    # row (a job of either provider, a session id in any case).
    $liveJob = @{}
    foreach ($jw in @($Jobs)) {
        if ($jw -and $jw.Job.sessionId -and $jw.Job.state -in 'queued', 'running') { $liveJob[[string]$jw.Job.sessionId] = $true }
    }
    foreach ($tb in @($Tabs)) {
        if (-not $tb -or -not $tb.SessionId -or $bySid[[string]$tb.SessionId]) { continue }
        $sid = [string]$tb.SessionId
        $watch = [string](Get-ChatField $tb 'Job')
        if ([string](Get-ChatField $tb 'Provider') -in 'codex', 'antigravity', 'copilotcli') {
            if ($liveJob[$sid]) { continue }
            $ended = Get-ChatField $tb 'EndedAt'
            $title = if ([string](Get-ChatField $tb 'Title')) { [string](Get-ChatField $tb 'Title') } else { [string]$tb.Label }
            $bySid[$sid] = [pscustomobject]@{
                key = "s:$sid"; kind = 'session'; provider = [string](Get-ChatField $tb 'Provider'); status = 'idle'; chat = 'idle'; rank = $rankOf['idle']
                project = $(if ($tb.Cwd) { Split-Path ([string]$tb.Cwd).TrimEnd('\', '/') -Leaf } else { '' })
                title = (Format-ChatTitle $title 80); prompt = $null; promptKind = $null
                detail = $null; since = $(if ($null -ne $ended) { [int64]$ended } else { $null }); sessionId = $sid; pids = @(); cwd = [string]$tb.Cwd; job = $null; order = 0; stateText = ''
                where = 'vscode'; unread = [bool]($Unread -and $Unread[$sid])
                mode = $null
                tab = $true
            }
            if ($watch) { Set-ChatqProp $bySid[$sid] 'watchJob' $watch; Set-ChatqProp $bySid[$sid] 'ended' ([string](Get-ChatField $tb 'State')) }
            continue
        }
        $t = if ($Texts) { $Texts[$sid] } else { $null }
        if (-not $t -or -not $t.Path) { continue }
        $title = $null
        foreach ($c in @($t.CustomTitle, $t.Sidecar, $t.AiTitle, $t.First, $tb.Label)) { if ($c) { $title = $c; break } }
        $prompt = if ($t.Prompt) { [string]$t.Prompt } else { $null }
        if ($prompt -and $prompt.Length -gt 240) { $prompt = $prompt.Substring(0, 239) + $script:ChatqEllipsis }
        $bySid[$sid] = [pscustomobject]@{
            key = "s:$sid"; kind = 'session'; provider = 'claude'; status = 'idle'; chat = 'idle'; rank = $rankOf['idle']
            project = $(if ($tb.Cwd) { Split-Path ([string]$tb.Cwd).TrimEnd('\', '/') -Leaf } else { '' })
            title = (Format-ChatTitle ([string]$title) 80); prompt = $prompt; promptKind = $t.PromptKind
            detail = $null; since = $(if ($t.ActiveAt) { [int64]$t.ActiveAt } elseif ($t.Mtime) { & $ms $t.Mtime } else { $null }); sessionId = $sid; pids = @(); cwd = [string]$tb.Cwd; job = $null; order = 0; stateText = ''
            where = 'vscode'; unread = [bool]($Unread -and $Unread[$sid])
            mode = $(if ($t.Mode) { [string]$t.Mode } else { $null })
            tab = $true
        }
        if ($watch) { Set-ChatqProp $bySid[$sid] 'watchJob' $watch; Set-ChatqProp $bySid[$sid] 'ended' ([string](Get-ChatField $tb 'State')) }
    }
    # Idle to Claude, but a workflow, a background agent or a background
    # shell it started is still at work (Update-ChatOverlayBackground):
    # working, in its words, for as long as the oldest has run. Never a chat
    # busy or waiting already.
    if ($Background) {
        foreach ($r in $bySid.Values) {
            $bg = $Background[[string]$r.sessionId]
            if (-not $bg -or $r.status -ne 'idle' -or [int](Get-ChatField $bg 'Count') -le 0) { continue }
            $r.status = 'busy'; $r.chat = 'busy'; $r.rank = $rankOf['busy']
            $r.detail = Format-ChatOverlayBackground $bg
            $bs = Get-ChatField $bg 'Since'
            if ($bs) { $r.since = [int64]$bs }
            Set-ChatqProp $r 'background' ([pscustomobject]@{
                    count = [int](Get-ChatField $bg 'Count'); workflows = [int](Get-ChatField $bg 'Workflows'); agents = [int](Get-ChatField $bg 'Agents')
                    shells = [int](Get-ChatField $bg 'Shells')
                })
        }
    }
    $rows = [System.Collections.Generic.List[object]]::new()
    foreach ($r in $bySid.Values) { $rows.Add($r) }
    $taken = @{}
    # a continue auto-continue queued, still waiting: it rides on its
    # chat's cut-off row rather than taking it away - while that row can say
    # so, its state armed or due. With none (the switch turned to ask or
    # off, a chat back from always, the phone's scan with no states at all)
    # the row would read as a plain cut-off, and the job that still runs at
    # the reset would show nowhere: it keeps a row of its own then.
    $autoWaits = @{}
    $onCut = @{}
    $stopOf = {
        param($c)
        $w = [string](Get-ChatField $c 'Why')
        if ($w -ne 'restart') { return $w }
        $k = [string](Get-ChatField $c 'Cause')
        if ($k -in 'oom', 'crash') { return $k }
        return 'restart'
    }
    foreach ($jw in @($Jobs)) {
        if (-not $jw -or -not $jw.Job.sessionId -or $jw.Job.state -notin 'queued', 'running') { continue }
        $jsid = [string]$jw.Job.sessionId
        $as = if ($Auto) { $Auto[$jsid] } else { $null }
        if ($jw.Job.state -eq 'queued' -and (Get-ChatField $jw.Job 'auto') -and $as -and [string]$as.State -in 'armed', 'due') { $autoWaits[$jsid] = $jw.Job }
        else { $taken[$jsid] = $true }
    }
    foreach ($c in @($CutOff)) {
        if (-not $c -or -not $c.Id -or $taken[[string]$c.Id]) { continue }
        $st = if ($Auto) { $Auto[[string]$c.Id] } else { $null }
        $words = Format-ChatOverlayCutOff $c $Now -Auto $st
        $aj = $autoWaits[[string]$c.Id]
        $ai = if ($st) { [pscustomobject]@{ state = [string]$st.State; words = [string]$st.Words; long = [string]$st.Long; why = [string]$st.Why; seq = $st.Seq; jobId = $st.JobId; cutWhy = [string]$c.Why } } else { $null }
        $ji = if ($aj) { [pscustomobject]@{ seq = [int]$aj.seq; state = 'queued'; eta = $(if ($Eta) { $Eta[$aj.id] } else { $null }) } } else { $null }
        $open = $bySid[[string]$c.Id]
        if ($open) {
            # an open chat that is working again has moved on - but not one
            # working only by background work it still has out, a dev server
            # say: the limit cut its turn off all the same, and that is what
            # waits on you
            if ($open.status -eq 'idle' -or ($open.status -eq 'busy' -and (Get-ChatField $open 'background'))) {
                $open.status = 'cutoff'; $open.chat = 'cutoff'; $open.rank = $rankOf['cutoff']; $open.detail = $words
                # counted from the cut-off, as a cut-off row of its own is -
                # not from when its background work began (its clock, the
                # board's age)
                if ($c.At) { $open.since = & $ms $c.At }
                Set-ChatqProp $open 'auto' $ai
                Set-ChatqProp $open 'resetsAt' (Get-ChatOverlayCutOffReset $c)
                Set-ChatqProp $open 'stop' (& $stopOf $c)
                if ($aj) { $open.job = $ji; $onCut[[string]$aj.id] = $true }
            }
            continue
        }
        $rows.Add([pscustomobject]@{
                key = "c:$($c.Id)"; kind = 'cutoff'; provider = 'claude'; status = 'cutoff'; chat = 'cutoff'; rank = $rankOf['cutoff']
                project = $(if ($c.Cwd) { Split-Path ([string]$c.Cwd).TrimEnd('\', '/') -Leaf } else { '' })
                title = (Format-ChatTitle ([string]$c.Title) 80); prompt = $null; promptKind = $null
                detail = $words; since = $(if ($c.At) { & $ms $c.At } else { $null }); sessionId = [string]$c.Id; pids = @(); cwd = [string]$c.Cwd
                job = $ji; order = 0; stateText = ''; path = [string]$c.Path; where = ''; unread = $false; auto = $ai
                resetsAt = (Get-ChatOverlayCutOffReset $c); stop = (& $stopOf $c)
            })
        if ($aj) { $onCut[[string]$aj.id] = $true }
    }
    $order = 0
    foreach ($jw in @($Jobs)) {
        if (-not $jw) { continue }
        # already on its chat's cut-off row
        if ($onCut[[string]$jw.Job.id]) { continue }
        $j = $jw.Job
        $state = [string]$j.state
        if ($null -eq $rankOf[$state]) { continue }
        $info = [pscustomobject]@{ seq = [int]$j.seq; state = $state; eta = $(if ($Eta) { $Eta[$j.id] } else { $null }); wait = (Format-ChatOverlayDeferral $j $Now) }
        $hit = if ($j.provider -eq 'claude' -and $j.sessionId) { $bySid[[string]$j.sessionId] } else { $null }
        if ($hit) {
            if (-not $hit.job -or $rankOf[$state] -lt $rankOf[$hit.job.state]) { $hit.job = $info }
            # needs-input or running pulls the chat up; queued never pushes it down
            if ($rankOf[$state] -lt $hit.rank) { $hit.rank = $rankOf[$state]; $hit.status = $state }
            continue
        }
        $order++
        $when = switch ($state) {
            'running' { $j.startedAt }
            'needs-input' { $j.endedAt }
            default { $j.createdAt }
        }
        $since = & $ms (ConvertTo-ChatqDate $when)
        $detail = if ($state -eq 'needs-input' -and $j.result -and $j.result.reason) { [string]$j.result.reason } else { $null }
        $rows.Add([pscustomobject]@{
                key = "j:$($j.id)"; kind = 'job'; provider = [string]$j.provider; status = $state; rank = $rankOf[$state]
                project = $(if ($j.cwd) { Split-Path ([string]$j.cwd).TrimEnd('\', '/') -Leaf } else { '' })
                chat = $null; title = (Format-ChatTitle ([string]$j.title) 80); prompt = [string]$jw.First; promptKind = 'job'
                detail = $detail; since = $since; sessionId = [string]$j.sessionId; pids = @(); cwd = [string]$j.cwd
                job = $info; order = $order; stateText = ''; where = ''; unread = $false
                sendAt = $(if ($SendAt -and $SendAt[$j.id]) { & $ms $SendAt[$j.id] } else { $null })
            })
    }
    $sorted = @($rows | Sort-Object @{ Expression = { $_.rank } }, @{ Expression = {
                $s = if ($_.since) { [double]$_.since } else { 0 }
                if ($_.rank -eq 0) { $s } elseif ($_.rank -eq 4) { [double]$_.order } else { -1 * $s }
            }
        })
    foreach ($r in $sorted) {
        $r.stateText = Get-ChatOverlayStateText $r $Now
        Set-ChatqProp $r 'stateWords' (Get-ChatOverlayStateWords $r)
    }
    return $sorted
}

# Deferred: DEFERRED.md "More than one Claude account"
function New-ChatOverlayContext {
    # everything the collector keeps between passes. -CodexHome is the home
    # Codex usage is read under, the one chatq lists Codex chats from unless
    # told otherwise.
    param([string]$ClaudeHome = $script:ChatClaudeHome, [string]$CodexHome = $script:ChatCodexHome)
    $never = [datetime]::MinValue
    return @{
        ClaudeHome = $ClaudeHome; CodexHome = $CodexHome; Config = (Get-ChatOverlayConfig); Cycle = 0; Verbs = @()
        Registry = @{}; Alive = @{}; PidSig = $null; AliveAt = $never
        Text = @{}; Missing = @{}
        # each open chat's transcript as far as its background work has been
        # read, by path (Update-ChatOverlayBackground)
        Background = @{}
        Jobs = @(); JobsSig = $null; Blocks = @{}; BlocksAt = $never; Answered = @{}
        Watcher = $false; WatcherAt = $never
        Fetch = $null; Live = $null; LiveWhy = $null; LiveFails = 0; LiveTriedAt = $null; HoldUntil = $never; HoldKind = $null; AuthStamp = $null; Refresh = $null
        CopilotFetch = $null; Copilot = $null; CopilotWhy = $null; CopilotTriedAt = $null
        # NoFetch: none of the four asked live here (Update-ChatOverlayUsage)
        NoFetch = $false
        Cache = $null; CacheStamp = $null; CacheAt = $never
        # each provider's last held usage entry (Set-ChatOverlayUsageSpent)
        Spent = @{}
        Codex = $null; CodexFiles = @(); CodexListAt = $never; CodexStamp = $null; CodexAt = $never
        # Codex asked live (Update-ChatOverlayUsage): the ask out, its last
        # answer, why the last one failed, how many in a row, and the wait
        CodexFetch = $null; CodexLive = $null; CodexWhy = $null; CodexFails = 0; CodexTriedAt = $null; CodexHoldUntil = $never
        # Antigravity asked live the same way (agy usage --json)
        AgyFetch = $null; AgyLive = $null; AgyWhy = $null; AgyFails = 0; AgyTriedAt = $null; AgyHoldUntil = $never
        Commands = [System.Collections.Generic.List[object]]::new(); CommandId = 0
        # CutAgain: a cut-off look due before CutAt's minute is up
        CutOff = @(); CutCache = @{}; CutAt = $never; CutAgain = $null; CutSig = $null
        # The reset ask: CutScan is the whole cut-off look, which CutOff (the
        # magenta rows) is a part of; Ask what Get-ChatqResetAsk found this
        # pass; AskState the answered cut-offs and AskShown the announced
        # ones, each read when first needed. WantAsk: this host announces
        # and acts on it - never cyberdeck -Print. AskNews
        # and AskSaid wait for the host to show them, AskAnswer - an answer's
        # outcome a pass carried out - for it to follow; AskPhone holds keys
        # whose phone alert waits for you to be away; AskSavedKeys are those
        # in the snapshot last saved. AskDue:
        # the ask's timed answer (Update-ChatOverlayAskTimer).
        CutScan = @(); Ask = $null; AskState = $null; AskShown = $null; WantAsk = $false; AskDue = $null
        # the chats a VS Code window's restart cut off (Get-ChatRestartCutOffs),
        # looked for with the cut-off look, and what their transcripts said;
        # and the notes of what each window's chats are doing that the
        # Windows host's passes keep for it (Update-ChatHostWorkNotes)
        RestartScan = @(); RestartCache = @{}; HostWork = $null
        # Windows' memory (Update-ChatOverlayMemory): what it was while low
        # ($null while not), when it was last looked at, when the programs
        # holding the most were; going low for the host to say, whether
        # this time low was said, and when it last was
        MemLow = $null; MemAt = $null; MemTopAt = $null; MemNews = $null; MemSaid = $false; MemToldAt = $null
        # the percent of the last look, low or not, for the panel's status box
        # (header.memoryPct)
        MemPct = $null
        # the programs' bytes by name, each process's with them, and when
        # they were listed, a minute apart at most (Get-ChatOverlayProcessSums);
        # and the leak look (Update-ChatOverlayLeaks): its samples of each
        # process's, 15 minutes kept,
        # when it last took one, the programs growing now, those new for the
        # host's tray, and when each was last said, by name
        Sums = $null; SumsAt = $null
        LeakSamples = @(); LeakAt = $null; Leaks = @(); LeakNews = $null; LeakToldAt = @{}
        AskNews = $null; AskSaid = $null; AskAnswer = $null; AskPhone = @{}; AskSavedKeys = @()
        # the Recent list (Update-ChatOverlayRecent) - built only for a reader
        # that draws it (WantRecent) - and which chats finished a turn unseen,
        # with each chat process's parents (Update-ChatOverlayUnread) -
        # Windows only (WantUnread): in memory alone. Folders: whether each
        # Recent chat's folder is there, and when that was asked.
        # RecentWhole: no slice on the Recent build - cyberdeck -Print's.
        # RecentPool: build 20 whatever overlay.recent says, the rest past it
        # in RecentMore - the Windows host's, which stretches into them.
        Recent = @(); RecentCache = @{}; RecentAt = $never; RecentSig = $null; RecentFiles = $null; RecentListAt = $never; WantRecent = $true
        Folders = @{}; RecentWhole = $false; RecentMore = @(); RecentPool = $false
        # VS Code's Claude tabs with no process (Read-ChatOpenTabs), read
        # every 2 s, with the folders VS Code's windows have open
        # (Read-ChatOpenWindows)
        Tabs = @(); Windows = @(); TabsAt = $never
        LastStatus = @{}; Unread = @{}; Chains = @{}; WantUnread = [bool]$script:ChatqIsWindows
        ViewSig = $null; SavedSig = $null; SavedAt = $never
        # auto-continue's automatic mode (src/auto-continue.ps1): WantAuto,
        # set by a host, lets a pass queue; the states
        # for the rows, the markers and the ended jobs they name, the switch,
        # and what the last pass queued for the host to say
        WantAuto = $false; AutoStates = @{}; AutoMarkers = $null; AutoEnded = @(); AutoOn = $false
        AutoQueued = [System.Collections.Generic.List[object]]::new()
        # the reloads VS Code windows ask about (Read-ChatReloadPending), read
        # every 2 s; ReloadAnswered: "<pid>:<id>" answered here, and when, left
        # out until the window has taken the answer; ReloadSeen: "<pid>:<id>"
        # and when a pass first had it, left out 30 s on
        Reloads = @(); ReloadsAt = $never; ReloadAnswered = @{}; ReloadSeen = @{}
    }
}

function Send-ChatOverlayCommand {
    # a line for the running overlay to act on: "<utc time> <verb>"
    param([string]$Verb)
    New-ChatqDir $script:ChatqData
    [System.IO.File]::AppendAllText($script:ChatOverlayCmdPath, "$(Get-ChatqStamp) $Verb`n", (New-Object System.Text.UTF8Encoding $false))
}

#endregion

#region overlay: the hover card ------------------------------------------------
# What a row's card says while the pointer rests on it (Windows): what the
# chat is doing or waits on, its last few tool calls, your newest prompt and
# the end of Claude's last reply. Read from the transcript's tail as a card
# opens, and again only while one shows and the transcript grew
# - never by a pass of its own.

# The input keys that say what a tool call works on, tried in this order and
# the first one there winning. A key nested deeper - an option's description
# inside a question - comes after the one wanted, so question goes first.
$script:ChatOverlayToolKeys = @('command', 'file_path', 'notebook_path', 'pattern', 'url', 'query', 'question', 'plan',
    'skill', 'subject', 'description', 'summary', 'reason', 'task_id', 'to', 'label')
$script:ChatOverlayToolRx = [regex]'"id":"([^"]+)","name":"([^"]+)","input":'
$script:ChatOverlayTextRx = [regex]'"text":"([^"\\]*(?:\\.[^"\\]*)*)"'
$script:ChatOverlayStringRx = [regex]'\G"([^"\\]*(?:\\.[^"\\]*)*)"'
# the control and format characters a card's title and prompt lose: a bidi
# override would turn the line around. White space stays (a tab or a line
# feed is the words' own, squashed already by the time it reaches a card),
# and the zero-width joiner, which joins an emoji's parts
$script:ChatOverlayControlRx = [regex]'[\p{Cc}\p{Cf}-[\s\u200D]]'
$script:ChatOverlayLastPromptRx = [regex]'"lastPrompt":"([^"\\]*(?:\\.[^"\\]*)*)"'
# a card's talk before the newest prompt and reply (Read-ChatOverlayCardTail):
# ten turns in all, which the card scrolls
$script:ChatOverlayCardTalk = 8
# the tool calls a tail keeps for the chat's stream, the newest of them: they
# join the talk in time order and count nowhere toward its eight. The model
# leaves out the call at work, which the foot shows, so a busy chat's stream
# has 39 of them at most.
$script:ChatOverlayCardCalls = 40

#endregion

#region overlay: memory --------------------------------------------------------
# A VS Code window dies when Windows has no memory left to give it - RAM and
# the page file together, the commit limit - and every chat it ran goes with
# it: "renderer process gone (reason: oom)" in its log, as on 2026-10-14. So
# the panel says when that runs short, while there is time to close
# something.

# Windows' commit figures in one call: what GlobalMemoryStatusEx names
# ullTotalPageFile - the commit limit - and ullAvailPageFile, what is left of
# it. Compiled with the panel's other types (Initialize-ChatOverlayNative (removed at C5)).
$script:ChatMemStatusCode = @'
using System;
using System.Runtime.InteropServices;

public static class ChatMemStatus {
    [StructLayout(LayoutKind.Sequential)]
    class Status {
        public uint dwLength = (uint)Marshal.SizeOf(typeof(Status));
        public uint dwMemoryLoad;
        public ulong ullTotalPhys, ullAvailPhys, ullTotalPageFile, ullAvailPageFile, ullTotalVirtual, ullAvailVirtual, ullAvailExtendedVirtual;
    }
    [DllImport("kernel32.dll")] [return: MarshalAs(UnmanagedType.Bool)] static extern bool GlobalMemoryStatusEx([In, Out] Status s);
    // the commit limit and what is left of it, in bytes; null when Windows will not say
    public static ulong[] Commit() {
        Status s = new Status();
        if (!GlobalMemoryStatusEx(s)) { return null; }
        return new ulong[] { s.ullTotalPageFile, s.ullAvailPageFile };
    }
}
'@

#endregion

#region overlay: the peek step --------------------------------------------------
# The overlay's PowerShell steps (native/SPEC.md 3.9): what the native
# collector starts, as src/overlay-step.ps1, for a piece of the look still
# written in PowerShell. H1 has the shadow's peek look alone.

#endregion
