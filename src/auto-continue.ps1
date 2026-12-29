# Cyberdeck Mk.5, src/auto-continue.ps1: dot-sourced by
# Chat-Session-Agent-Mk5.ps1 in its turn, never on its own - see the list there.

#region auto-continue: settings, markers, states -----------------------------
# config autoContinue "on", the mode you choose: a chat the usage limit cut
# off gets "Continue from where you left off." queued for it by itself, a
# minute after the limit resets. The default, "ask", waits for your word
# instead (Get-ChatqResetAsk, in src/queue.ps1); "off" only marks the chats.
# Each chat can also be set to always or never, whatever the switch says.
# The overlay scans once a minute, the watcher
# every 5 minutes while it runs; nothing else ever queues one. Only for chats
# chatq did not start: a prompt you queued that the limit cuts off mid-run
# comes back as a continue anyway, whatever the switch says.
# Both modes keep one marker per cut-off in data/auto (Get-ChatqCutKey): the
# ask's answer or this mode's job, so neither acts on a cut-off the other
# already has.
# This file stays pure ASCII, as every .ps1 here does (see src/queue.ps1).

$script:ChatqAutoPath = Join-Path $script:ChatqData 'auto-continue.json'
# a chat open in a VS Code panel: the run waits this long past the reset, so
# the panel's own auto-continue - if it has one (spike A1: none was seen on
# 2.1.282-2.1.283, but no controlled run has settled it) - can go first
$script:ChatqAutoHoldMinutes = 5
# a cut-off older than this, or whose reset is further than this past it,
# is left to you - a weekly limit days out, as Claude Code leaves it
$script:ChatqAutoMaxAgeHours = 12
$script:ChatqAutoMaxResetHours = 24
# first seen this long after its reset: you came back to it, it is yours
$script:ChatqAutoLateMinutes = 30
# auto-continues in a row that failed before it stops trying - Claude Code's
# own wait gives up after the same number
$script:ChatqAutoStreakCap = 2
$script:ChatqAutoMarkerDays = 8
# Get-ChatqAutoConfig's copy, and which cut-offs were said not to be queued
# already (once each per process, not once a minute)
$script:ChatqAutoCache = $null
$script:ChatqAutoSaid = @{}

function Get-ChatqAutoStamp {
    # a file's write time and length, 0 when it is not there
    param([string]$Path)
    try {
        $f = [System.IO.FileInfo]::new($Path)
        if (-not $f.Exists) { return '0' }
        return "$($f.LastWriteTimeUtc.Ticks)|$($f.Length)"
    }
    catch { return '-1' }
}

function Get-ChatqAutoConfig {
    <#
    config.json's autoContinue - Mode, on / ask / off (Get-ChatqAutoContinue),
    and On when it is on - and data/auto-continue.json: since, the chats set
    to always or never, the streak of failed auto-continues per chat, and
    whether the notices were shown. Read again only when either file's
    write time moved: the overlay asks every pass.
    #>
    param([switch]$Fresh)
    $sig = "$(Get-ChatqAutoStamp $script:ChatqConfigPath)|$(Get-ChatqAutoStamp $script:ChatqAutoPath)|$script:ChatqAutoPath"
    $c = $script:ChatqAutoCache
    if (-not $Fresh -and $c -and $c.Sig -eq $sig) { return $c.Value }
    $mode = Get-ChatqAutoContinue (Get-ChatqConfig)
    $st = Read-ChatqJson $script:ChatqAutoPath
    $get = { param($n) if ($st -and $st.PSObject.Properties[$n]) { $st.$n } else { $null } }
    $chats = @{}
    $cs = & $get 'chats'
    if ($cs) {
        foreach ($p in $cs.PSObject.Properties) {
            $a = [string](Get-ChatField $p.Value 'auto')
            if ($a -in 'always', 'never') {
                $chats[$p.Name] = [pscustomobject]@{ auto = $a; at = [string](Get-ChatField $p.Value 'at'); title = [string](Get-ChatField $p.Value 'title') }
            }
        }
    }
    $streak = @{}
    $ss = & $get 'streak'
    if ($ss) {
        foreach ($p in $ss.PSObject.Properties) {
            # a bare number is the spec's first shape; { n, uuid } says which
            # cut-off the last failure left, so a turn in between starts over
            if ($p.Value -is [ValueType]) { $streak[$p.Name] = [pscustomobject]@{ n = [int]$p.Value; uuid = $null } }
            elseif ($p.Value) { $streak[$p.Name] = [pscustomobject]@{ n = [int](Get-ChatField $p.Value 'n'); uuid = [string](Get-ChatField $p.Value 'uuid') } }
        }
    }
    $v = [pscustomobject]@{
        Mode = $mode; On = ($mode -eq 'on'); Since = (ConvertTo-ChatqDate (& $get 'since')); Chats = $chats; Streak = $streak
        Noticed = [bool](& $get 'noticed'); Told = [bool](& $get 'told'); Exists = [bool]$st
    }
    $script:ChatqAutoCache = @{ Sig = $sig; Value = $v }
    return $v
}

function Get-ChatqCutId {
    # A cut-off's identity past its chat, as its job's cutUuid keeps it: the
    # part of its marker's name (Get-ChatqCutKey) after the session id - the
    # limit record's uuid, which nothing rewrites (spike A3: a record copied
    # keeps it), or its time where it has none. $null when there is no key.
    param($Row)
    $k = Get-ChatqCutKey $Row
    if (-not $k) { return $null }
    return $k.Substring($k.IndexOf('_') + 1)
}

function New-ChatqAutoMarker {
    # One marker per cut-off, made before its job with an exclusive create:
    # $true when this caller made it. The overlay and the watcher both scan,
    # and only the one that made the marker queues - so they never both do,
    # a continue that was removed never comes back for the same cut-off, and
    # one the reset ask answered (Save-ChatqAskAnswer, the same folder and
    # the same name) is never queued here.
    param([string]$Key, $Fields)
    if (-not $Key -or $Key -cnotmatch '^[0-9A-Za-z-]+_[0-9A-Za-z-]+$') { return $false }
    New-ChatqDir $script:ChatqAutoDir
    $p = Join-Path $script:ChatqAutoDir "$Key.json"
    $fs = $null
    try { $fs = [System.IO.File]::Open($p, [System.IO.FileMode]::CreateNew, [System.IO.FileAccess]::Write, [System.IO.FileShare]::None) }
    catch { return $false }
    try {
        $b = (New-Object System.Text.UTF8Encoding $false).GetBytes(($Fields | ConvertTo-Json -Depth 4))
        $fs.Write($b, 0, $b.Length)
    }
    finally { $fs.Dispose() }
    return $true
}

function Get-ChatqAutoMarkers {
    # every marker - this mode's and the ask's answers - by its key. -Prune:
    # those over 8 days old go first - their cut-offs are long past being
    # continued by anyone.
    param([switch]$Prune)
    $out = @{}
    if (-not (Test-Path -LiteralPath $script:ChatqAutoDir)) { return $out }
    $old = (Get-Date).ToUniversalTime().AddDays(-$script:ChatqAutoMarkerDays)
    foreach ($f in @(Get-ChildItem -LiteralPath $script:ChatqAutoDir -Filter *.json -File -EA SilentlyContinue)) {
        if ($Prune -and $f.LastWriteTimeUtc -lt $old) { Remove-Item -LiteralPath $f.FullName -Force -EA SilentlyContinue; continue }
        $m = Read-ChatqJson $f.FullName
        # one caught mid-write still counts: it was made, so it is taken
        if (-not $m) { $m = [pscustomobject]@{ at = $null } }
        $out[$f.BaseName] = $m
    }
    return $out
}

function Format-ChatqAutoTime {
    # 13:01 today, Mon 13:01 on another day
    param($When, [datetime]$Now = (Get-Date))
    if (-not $When) { return '' }
    return (Format-ChatqClockTime ([datetime]$When) $Now)
}

function Get-ChatqAutoMarkerJobs {
    # the jobs a marker names: this mode's jobId, or the ask's seq list
    param($Marker, [string]$SessionId, [object[]]$Jobs)
    $id = [string](Get-ChatField $Marker 'jobId')
    if ($id) { return @($Jobs | Where-Object { $_ -and [string]$_.id -eq $id }) }
    $seqs = @(@(Get-ChatField $Marker 'seq') | Where-Object { $null -ne $_ } | ForEach-Object { [int]$_ })
    if (-not $seqs.Count) { return @() }
    return @($Jobs | Where-Object { $_ -and [string]$_.sessionId -eq $SessionId -and [int]$_.seq -in $seqs })
}

function Test-ChatqAutoHeldElsewhere {
    # Held by a process that is not a VS Code panel's: a terminal's claude, a
    # background session, claude -p. Claude Code's own wait continues it
    # there, and a continue queued here would be a second writer.
    param([string]$SessionId, [object[]]$Live)
    return [bool]@($Live | Where-Object {
            $_ -and [string](Get-ChatField $_ 'SessionId') -eq $SessionId -and -not (
                ([string](Get-ChatField $_ 'Kind') -in '', 'interactive') -and [string](Get-ChatField $_ 'Entrypoint') -eq 'claude-vscode')
        }).Count
}

# Deferred: DEFERRED.md "Auto-continue and a registry entry that names no entrypoint"
# Deferred: DEFERRED.md "Auto-continue: what was left out"
function Get-ChatqAutoState {
    <#
    What auto-continue does with one cut-off (a Get-ChatqCutOffChats row),
    as @{ State; Words; Long; Tag; Why; At; Job; Seq; JobId }. Pure: the
    jobs, the live registry entries, the settings (Get-ChatqAutoConfig), the
    markers and -Now come in; -Eta is Get-ChatqEta's answer, for the time a
    queued continue goes. Words are the overlay row's, short: the reason
    they leave out is in Long (the chip's tooltip, the console, -Print,
    chatqlist) and Why. A 529 Overloaded goes through the same checks: it
    has no reset, so its continue is due at once and waits in the watcher
    for Claude to be back (Enter-ChatqAutoOutage), not for a time. The
    checks, in order:
      restart     a VS Code window's restart - or its running out of memory,
                  or a crash - cut it off: never queued here; the reset ask
                  offers it, or Invoke-ChatqCrashContinue continues it
      running / armed / due   a continue auto-continue queued: running, the
                  reset still ahead, or past it and waiting its turn - a
                  529's is due
      never, off  the chat set to never; the switch not on and it not always
                  (off keeps the row's old words: cut off - resets 13:00);
                  a 529's is overloaded then, the row as it always was
      terminal    a live process other than a VS Code panel's holds it
      stopped     2 auto-continues in a row failed, on this cut-off
      failed, declined   its marker: the job failed, or was removed or
                  skipped, or the reset ask was answered leave - or the job
                  could not be made (failed)
      far         before since, over 12 h old, or its reset over 24 h after it
      late        first seen over 30 min after its reset - a 529's, over
                  30 min after it
      ready       none of them: the scan queues it
    #>
    param($CutOff, [object[]]$Jobs, [object[]]$Live, $Config, [hashtable]$Markers, [datetime]$Now = (Get-Date), [hashtable]$Eta)
    $d = $script:ChatqDot
    $sid = [string]$CutOff.Id
    # anything not the limit is the server's trouble: a 529, or another 5xx
    # (Get-ChatqLastTurn) - Claude being back ends it, never a reset
    $ov = [string]$CutOff.Why -ne 'limit'
    $reset = if ($ov) { $null } else { $CutOff.ResetsAt }
    $when = if ($ov) { '529' } elseif ($reset -and $reset -gt $Now) { "resets $(Format-ChatqAutoTime $reset $Now)" } else { 'limit over' }
    $lead = if ($ov) { 'cut off by a 529' } else { "cut off - $when" }
    # the row's words are short - at the panel's default width a long state
    # leaves the title a few letters - so each tag has a one-word form there
    $brief = @{ 'never auto' = 'never'; 'in a terminal' = 'terminal'; 'auto stopped' = 'stopped'; 'auto-continue failed' = 'failed'; 'not continued' = 'skipped'; 'by hand' = 'by hand' }
    $make = {
        param([string]$State, [string]$Short, [string]$Tag, [string]$Why, $Job, [string]$Long, [string]$At)
        $w = if ($Short) { $Short } elseif ($Tag) { "$when $d $($brief[$Tag])" } elseif ($ov) { '529 - waits for Claude' } else { $when }
        $l = if ($Long) { $Long } elseif ($Tag) { "$lead $d $Tag" } else { $lead }
        [pscustomobject]@{
            State = $State; Words = $w; Long = $l; Tag = $Tag; Why = $Why; At = $At; Job = $Job
            Seq = $(if ($Job) { [int]$Job.seq } else { $null }); JobId = $(if ($Job) { [string]$Job.id } else { $null })
        }
    }
    $cutAt = if ($CutOff.At) { " at $(Format-ChatqAutoTime $CutOff.At $Now)" } else { '' }
    # a VS Code window's restart (Get-ChatRestartCutOffs): never queued
    # here - Invoke-ChatqCrashContinue does, or the reset ask offers it.
    # Worded as VS Code's log has it: out of memory, a crash, or a restart.
    if ($CutOff.Why -eq 'restart') {
        $cause = [string](Get-ChatField $CutOff 'Cause')
        $went = "cut off - $(Format-ChatRestartCause $cause)"
        $how = switch ($cause) {
            'oom' { 'VS Code ran out of memory while it worked' }
            'crash' { 'VS Code crashed while it worked' }
            default { 'a VS Code window restarted under it' }
        }
        return (& $make 'restart' $went '' "$how - auto-continue never continues one by itself; the reset ask offers it" $null $went)
    }
    # a continue auto-continue queued for it: running, or waiting
    $job = @($Jobs | Where-Object { $_ -and [string]$_.sessionId -eq $sid -and [string]$_.state -in 'queued', 'running' -and (Get-ChatField $_ 'auto') }) | Select-Object -First 1
    if ($job) {
        if ($job.state -eq 'running') { return (& $make 'running' "#$($job.seq) running" '' 'auto-continue is running it now' $job "#$($job.seq) running") }
        $e = if ($Eta) { [string]$Eta[[string]$job.id] } else { '' }
        $at = ($e -replace '\s*\([^)]*\)$', '').Trim()
        $note = if ($e -match '\(([^)]*)\)$') { $Matches[1] } else { '' }
        if ($ov) {
            # no time to wait for: the watcher sends it once Claude is back -
            # at once when a probe says so, or behind the jobs before it
            if ($at -in '', 'next', 'when Claude is back') { $at = 'when Claude is back' }
            $short = if ($at -eq 'when Claude is back') { "#$($job.seq) auto $d 529" } else { "#$($job.seq) auto $at" }
            $why = "a 529 cut it off$cutAt, and auto-continue sends ""continue"" $(if ($at -match '^\d|^[A-Z][a-z]{2} ') { "at $at" } else { $at })$(if ($note) { " - $note" })"
            return (& $make 'due' $short '' $why $job "#$($job.seq) auto-continues $at$(if ($note) { " ($note)" })" $at)
        }
        # never before its own reset, whatever the queue says - but after a
        # job that itself waits for a time is the truth: one limit's cut-offs
        # all go at its reset, N at a time, one at a time at 1 (Get-ChatqEta)
        $root = $at
        for ($k = 0; $k -lt 50 -and $root -match '^after #(\d+)'; $k++) {
            $n = [int]$Matches[1]
            $before = @($Jobs | Where-Object { $_ -and [int]$_.seq -eq $n -and [string]$_.state -eq 'queued' }) | Select-Object -First 1
            $root = if ($before -and $Eta) { ([string]$Eta[[string]$before.id] -replace '\s*\([^)]*\)$', '').Trim() } else { '' }
        }
        $behindWait = $at -like 'after *' -and $root -match '^\d|^[A-Z][a-z]{2} '
        if ($reset -and $reset -gt $Now -and ($at -in '', 'next' -or ($at -like 'after *' -and -not $behindWait))) { $at = Format-ChatqAutoTime $reset.AddMinutes(1) $Now }
        if (-not $at) { $at = 'next' }
        $state = if ($reset -and $reset -gt $Now) { 'armed' } else { 'due' }
        $why = "the limit cut it off$cutAt, and auto-continue sends ""continue"" $(if ($at -match '^\d|^[A-Z][a-z]{2} ') { "at $at" } else { $at })$(if ($note) { " - $note" })"
        return (& $make $state "#$($job.seq) auto $at" '' $why $job "#$($job.seq) auto-continues $at$(if ($note) { " ($note)" })" $at)
    }
    $pref = if ($Config -and $Config.Chats -and $Config.Chats[$sid]) { [string]$Config.Chats[$sid].auto } else { '' }
    if ($pref -eq 'never') { return (& $make 'never' '' 'never auto' "this chat is set to never auto-continue - chatq '<title>' -AutoContinue default follows the switch again") }
    if ($pref -ne 'always' -and -not ($Config -and $Config.On)) {
        # a 529 with the switch not on: the row it always had - the reset ask
        # is for the limit only, and has nothing to ask about here
        if ($ov) {
            $how = if ($Config -and $Config.Mode -eq 'ask') { 'auto-continue asks after the limit only - Continue queues one now' } else { 'auto-continue is off - Continue queues one' }
            return (& $make 'overloaded' '529 - waits for Claude' '' "Claude was overloaded (a 529) - $how" $null '529 - waits for Claude')
        }
        $how = if ($Config -and $Config.Mode -eq 'ask') { 'auto-continue asks once the limit is over - Continue queues one now' } else { 'auto-continue is off - Continue queues one' }
        # the words the row had before auto-continue, short and long: the
        # state is there for the row's continue chip, not to reword it
        $old = Format-ChatOverlayCutOff $CutOff $Now
        return (& $make 'off' $old '' $how $null $old)
    }
    if (Test-ChatqAutoHeldElsewhere $sid $Live) { return (& $make 'terminal' '' 'in a terminal' 'open in a terminal, or held by another claude - Claude Code''s own wait continues it there') }
    $cut = Get-ChatqCutId $CutOff
    $sk = if ($Config -and $Config.Streak) { $Config.Streak[$sid] } else { $null }
    if ($sk -and [int]$sk.n -ge $script:ChatqAutoStreakCap -and (-not $sk.uuid -or [string]$sk.uuid -eq $cut)) {
        return (& $make 'stopped' '' 'auto stopped' "$([int]$sk.n) auto-continues in a row failed - continue it yourself; -AutoContinue always tries again")
    }
    $mk = if ($Markers -and $cut) { $Markers["${sid}_$cut"] } else { $null }
    # Don't continue is for this reset. A chat woken again before it - a
    # background task's note arriving - hits the limit again under a new
    # uuid with the same reset (spike A3 saw it): a continue removed for the
    # first cut-off holds for that one too. The ask's markers carry the
    # chat and the reset as well.
    if (-not $mk -and $Markers -and $reset) {
        foreach ($k in @($Markers.Keys)) {
            $o = $Markers[$k]
            $osid = [string](Get-ChatField $o 'sessionId')
            if (-not $osid) { $osid = ([string]$k -split '_')[0] }
            if ($osid -ne $sid -or (Get-ChatField $o 'error')) { continue }
            $or = ConvertTo-ChatqDate (Get-ChatField $o 'resetsAt')
            if (-not $or -or [Math]::Abs(($or.ToUniversalTime() - ([datetime]$reset).ToUniversalTime()).TotalSeconds) -gt 60) { continue }
            $oj = @(Get-ChatqAutoMarkerJobs $o $sid $Jobs)
            if (@($oj | Where-Object { [string]$_.state -in 'failed', 'needs-input' }).Count) { continue }
            $mk = $o
            break
        }
    }
    if ($mk) {
        $err = [string](Get-ChatField $mk 'error')
        if ($err) { return (& $make 'failed' '' 'auto-continue failed' "auto-continue could not queue it: $err") }
        $mj = @(Get-ChatqAutoMarkerJobs $mk $sid $Jobs | Where-Object { [string]$_.state -in 'failed', 'needs-input' }) | Select-Object -First 1
        if ($mj) {
            $r = if ($mj.result -and $mj.result.reason) { ": $($mj.result.reason)" } else { '' }
            return (& $make 'failed' '' 'auto-continue failed' "#$($mj.seq) ended $($mj.state)$r")
        }
        if ([string](Get-ChatField $mk 'answer') -eq 'leave') {
            return (& $make 'declined' '' 'not continued' 'left as it was when the reset was asked about - Continue queues one')
        }
        if ($ov) { return (& $make 'declined' '' 'not continued' 'its continue was removed - not sent for this 529; the next cut-off is continued again') }
        return (& $make 'declined' '' 'not continued' 'its continue was removed - not sent after this reset; the next time the limit cuts it off, it is continued again')
    }
    $since = if ($Config -and $Config.Since) { $Config.Since } else { $Now }
    $at0 = $CutOff.At
    $far = if (-not $at0 -or -not $cut) { 'no time was recorded for the cut-off' }
    elseif (-not $ov -and -not $reset) { 'no reset time was recorded' }
    elseif ($since -and $at0 -lt $since) { 'it was cut off before auto-continue was on here' }
    elseif (($Now - $at0).TotalHours -gt $script:ChatqAutoMaxAgeHours) { "it was cut off over $($script:ChatqAutoMaxAgeHours) h ago" }
    elseif (-not $ov -and ($reset - $at0).TotalHours -gt $script:ChatqAutoMaxResetHours) { "its reset is over $($script:ChatqAutoMaxResetHours) h away - a weekly limit" }
    else { $null }
    if ($far) { return (& $make 'far' '' 'by hand' "$far - continue it yourself") }
    # a 529 has no reset: the 30 minutes run from the cut-off itself - one
    # found later was continued by hand, or is past wanting it
    if ($ov -and $at0 -lt $Now.AddMinutes(-$script:ChatqAutoLateMinutes)) {
        return (& $make 'late' '' 'by hand' "first seen over $($script:ChatqAutoLateMinutes) minutes after the 529 - continue it yourself")
    }
    if (-not $ov -and $reset -lt $Now.AddMinutes(-$script:ChatqAutoLateMinutes)) {
        return (& $make 'late' '' 'by hand' "first seen over $($script:ChatqAutoLateMinutes) minutes after its reset - continue it yourself")
    }
    return (& $make 'ready' '' '' 'auto-continue queues "continue" for it at its next look' $null "$lead $d auto-continue queues it")
}

#endregion

#region auto-continue: the switches ---------------------------------------------

function Get-ChatqAutoJobs {
    # the continues auto-continue queued and that have not run yet
    param([object[]]$Jobs, [string]$SessionId)
    if ($null -eq $Jobs) { $Jobs = @(Get-ChatqJobs) }
    return @($Jobs | Where-Object { $_ -and [string]$_.state -eq 'queued' -and (Get-ChatField $_ 'auto') -and (-not $SessionId -or [string]$_.sessionId -eq $SessionId) })
}

#endregion

#region auto-continue: chatqlist and the phone ---------------------------------

function Get-ChatqAutoListStates {
    # the state of each cut-off chatqlist lists, as the overlay would word
    # it: the registry read once, the markers and settings as they are
    param([object[]]$CutOff, [object[]]$Jobs)
    $out = @{}
    if (-not @($CutOff).Count) { return $out }
    $cfg = Get-ChatqAutoConfig
    $live = @(try { Get-ChatqLiveSessions $script:ChatClaudeHome -RegistryOnly } catch { @() })
    $markers = Get-ChatqAutoMarkers
    foreach ($c in @($CutOff)) { if ($c -and $c.Id) { $out[[string]$c.Id] = Get-ChatqAutoState $c $Jobs $live $cfg $markers (Get-Date) } }
    return $out
}

function Write-ChatqAutoLine {
    <#
    chatqlist's line under the usage one: what auto-continue is set to, and
    how many chats are set otherwise - only when there is something to say
    about it: a cut-off chat, a continue it queued, a chat set to always or
    never, or the switch off. What each mode needs running and does not
    have - on: an overlay or a watcher; ask: an overlay - says so, in
    yellow: nothing is continued, or asked, then.
    #>
    param([object[]]$Jobs, [object[]]$CutOff)
    $cfg = Get-ChatqAutoConfig
    $autoJobs = @(Get-ChatqAutoJobs -Jobs $Jobs)
    $never = @($cfg.Chats.Keys | Where-Object { $cfg.Chats[$_].auto -eq 'never' }).Count
    $always = @($cfg.Chats.Keys | Where-Object { $cfg.Chats[$_].auto -eq 'always' }).Count
    if (-not ($cfg.Mode -eq 'off' -or @($CutOff).Count -or $autoJobs.Count -or $never -or $always)) { return }
    $d = $script:ChatqDot
    if ($cfg.Mode -eq 'off') {
        $t = "  auto-continue off $d chatq -AutoContinue ask|on turns it on"
        if ($always) { $t += " $d $always always" }
        Write-Host $t -ForegroundColor DarkGray
        return
    }
    $overlay = Test-ChatqLockHeld $script:ChatOverlayLockPath
    if ($cfg.Mode -eq 'ask' -and -not $overlay -and @($CutOff).Count) {
        Write-Host '  auto-continue ask - but no overlay runs to ask about cut-off chats: cyberdeck starts it' -ForegroundColor Yellow
        return
    }
    if ($cfg.On -and -not ($overlay -or (Test-ChatqWatcherAlive))) {
        Write-Host '  auto-continue on - but nothing is watching for cut-off chats: cyberdeck starts the overlay' -ForegroundColor Yellow
        return
    }
    $bits = @("auto-continue $($cfg.Mode)")
    if ($autoJobs.Count) { $bits += "$($autoJobs.Count) queued" }
    if ($never) { $bits += "$never chat$(if ($never -ne 1) { 's' }) never" }
    if ($always) { $bits += "$always always" }
    Write-Host ('  ' + ($bits -join " $d ")) -ForegroundColor DarkGray
}

function Get-ChatqAutoListTag {
    # a cut-off's tag in chatqlist's "cut off, nothing queued" line
    param($State)
    if (-not $State -or -not $State.Tag) { return '' }
    return ", $($State.Tag)"
}

#endregion
