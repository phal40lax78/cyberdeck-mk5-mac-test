# Cyberdeck Mk.5, src/phone-extras.ps1: dot-sourced by Chat-Session-Agent-Mk5.ps1
# in its turn, never on its own - see the list there.

#region phone extras: shared ---------------------------------------------------
# Four smaller phone features on top of 0.8.0's:
# usage heads-ups, with a Send now for a reset coming; quiet hours, whose
# held alerts go as one summary; a line Join reads aloud; and a reply typed
# outside the browser, which is the page's (docs/reply.html) and the
# README's recipe. Each hooks into the code that was there at a line or two
# - Send-ChatqAlert, the watcher's loop, the overlay's pass, chatnotify and
# the setup window - and the rest lives here. The rules 0.8.0 set hold for
# all of it: no key in any push, only a reply whose MAC checks out does
# anything, nothing above reply.maxMode, and nothing that sends or waits on
# the network inside a lock.

$script:ChatqUsageAlertPath = Join-Path $script:ChatqData 'usage-alerts.json'
$script:ChatqUsageAlertLockPath = Join-Path $script:ChatqData 'usage-alerts.lock'
# VS Code tasks that ended: one file each, written by the extension
# (watchTasks), taken and sent by Update-ChatqTaskAlerts
$script:ChatqTaskAlertDir = Join-Path $script:ChatqData 'task-alerts'
$script:ChatqHeldPath = Join-Path $script:ChatqData 'held.jsonl'
$script:ChatqHeldLockPath = Join-Path $script:ChatqData 'held.lock'
# 'usage' is an event the phone can be kept from, like the rest: a user whose
# phoneEvents is a list does not get it until it is ticked
if ($script:ChatqPhoneEvents -notcontains 'usage') { $script:ChatqPhoneEvents = @($script:ChatqPhoneEvents) + 'usage' }
# when this process last did a Send now from the phone: a second within two
# minutes only says the first is under way
$script:ChatqPhoneWakeAt = $null
# the usage alerts this process knows went already, so a figure that stays
# over its threshold for hours does not take the lock on every pass
$script:ChatqUsageSent = @{}
# the summary's own Send-ChatqAlert must not go looking for a summary again
$script:ChatqSendingSummary = $false
# a summary that did not go is tried again 5 minutes later at the soonest
$script:ChatqSummaryTriedAt = $null
# a soon alert that could not be recorded is tried again 5 minutes later at
# the soonest, as the summary is (chatqd's step for it dies the same way)
$script:ChatqSoonTriedAt = $null
# tests only: the time quiet hours are judged at, in place of Get-Date
$script:ChatqClockSeam = $null

function Get-ChatqNow {
    # the wall clock quiet hours go by; $script:ChatqClockSeam moves it in tests
    if ($script:ChatqClockSeam) { return [datetime]$script:ChatqClockSeam }
    return (Get-Date)
}

function Invoke-ChatqLocked {
    <#
    Run a block holding a lock file opened with no sharing, as
    Use-ChatqReplyState holds data/replies.lock: up to 3 s of tries, each
    wait a random length so two writers retrying in step do not take turns
    forever. Throws when the lock cannot be had; what the block outputs is
    returned. Nothing that sends or waits on the network belongs inside.
    #>
    # odd names on purpose: the block runs in a scope below this one and
    # would see these in place of its caller's variables of the same name
    param([string]$ChatqLockFile, [scriptblock]$ChatqLockedBlock)
    $chatqLockHandle = Open-ChatqLock $ChatqLockFile
    if (-not $chatqLockHandle) { throw "data/$(Split-Path $ChatqLockFile -Leaf) is held by another process" }
    try { return (& $ChatqLockedBlock) }
    finally { $chatqLockHandle.Dispose() }
}

function Limit-ChatqText {
    # at most -Max characters, never between the two halves of an emoji;
    # -Ellipsis marks a cut
    param([string]$Text, [int]$Max, [switch]$Ellipsis)
    $t = [string]$Text
    if ($t.Length -le $Max) { return $t }
    $n = if ($Ellipsis) { $Max - 1 } else { $Max }
    if ($n -gt 0 -and [char]::IsHighSurrogate($t[$n - 1])) { $n-- }
    $t = $t.Substring(0, [Math]::Max(0, $n))
    if ($Ellipsis) { $t = $t.TrimEnd() + $script:ChatqEllipsis }
    return $t
}

function Format-ChatqClockTime {
    # 13:00 today, Tue 13:00 any other day
    param([datetime]$When, [datetime]$Now = (Get-Date))
    $fmt = if ($When.Date -eq $Now.Date) { 'HH:mm' } else { 'ddd HH:mm' }
    return $When.ToString($fmt, [System.Globalization.CultureInfo]::InvariantCulture)
}

#endregion

#region phone extras: usage heads-ups --------------------------------------------
# Three alerts under the event 'usage'. threshold: the overlay saw a 5-hour
# or weekly window cross usage.at (90%). soon: the watcher waits out a
# limit with prompts queued in it, and the reset is soonMinutes (10) away -
# with Send now on the page. reset: a lane that was limited probes allowed
# with two or more prompts queued in it. Each goes once: its key is recorded
# in data/usage-alerts.json before anything is sent, so a crash between the
# two loses a heads-up and never sends two.

function ConvertTo-ChatqUsageThresholds {
    # '75, 90', @(75, 90) or 90 as @(75, 90), ascending; $null for anything
    # that is not one to three whole percents from 1 to 99
    param($Value)
    $items = @(@($Value) | ForEach-Object { [string]$_ -split ',' } | ForEach-Object { $_.Trim() } | Where-Object { $_ -ne '' })
    if (-not $items.Count -or $items.Count -gt 3) { return $null }
    $out = @()
    foreach ($i in $items) {
        if ($i -notmatch '^\d{1,2}$') { return $null }
        $n = [int]$i
        if ($n -lt 1 -or $n -gt 99) { return $null }
        if ($out -notcontains $n) { $out += $n }
    }
    return , @($out | Sort-Object)
}

function Get-ChatqUsageAlertConfig {
    # config usage, defaults filled in and bad values dropped:
    # @{ Alerts; At; Reset; SoonMinutes }. A missing block is every default.
    param($Cfg)
    $u = if ($Cfg -and $Cfg.PSObject.Properties['usage'] -and $Cfg.usage) { $Cfg.usage } else { $null }
    $get = { param($n) if ($u -and $u.PSObject.Properties[$n]) { $u.$n } else { $null } }
    $alerts = $true
    $v = & $get 'alerts'
    if ($v -is [bool]) { $alerts = $v }
    $reset = $true
    $v = & $get 'reset'
    if ($v -is [bool]) { $reset = $v }
    $at = @(90)
    $v = & $get 'at'
    if ($null -ne $v) { $p = ConvertTo-ChatqUsageThresholds $v; if ($p) { $at = @($p) } }
    $soon = 10
    $v = & $get 'soonMinutes'
    if ($null -ne $v -and [string]$v -match '^\d{1,3}$' -and [int]$v -le 120) { $soon = [int]$v }
    [pscustomobject]@{ Alerts = [bool]$alerts; At = @($at); Reset = [bool]$reset; SoonMinutes = $soon }
}

#endregion

#region phone extras: quiet hours -----------------------------------------------
# A daily window, this PC's clock, when the phone's alerts are held - not
# dropped - except the urgent ones (failed, unless chosen otherwise). The
# toast, your command (told by CHATQ_QUIET=1) and alerts.log go on as ever.
# When the window is over, whoever sees it first - the next alert, the
# watcher's pass, the overlay's once a minute - sends one summary of what
# was held.

function ConvertTo-ChatqClock {
    # 'HH:mm' as a time of day, or $null; -Loose takes 7:00 too
    param([string]$Text, [switch]$Loose)
    $pat = if ($Loose) { '^([01]?\d|2[0-3]):([0-5]\d)$' } else { '^([01]\d|2[0-3]):([0-5]\d)$' }
    if ([string]$Text -notmatch $pat) { return $null }
    return [TimeSpan]::new([int]$Matches[1], [int]$Matches[2], 0)
}

# Deferred: DEFERRED.md "Quiet hours: one window, this PC's clock"
function Get-ChatqQuietHours {
    <#
    config quietHours as @{ From; To; Urgent; Text }, or $null when off. A
    stored value that is not HH:mm, or a window whose from and to are the
    same, reads as off - never as a crash on every alert. Urgent absent is
    failed alone; an empty list is none (the whole phone held).
    #>
    param($Cfg)
    $q = if ($Cfg -and $Cfg.PSObject.Properties['quietHours'] -and $Cfg.quietHours) { $Cfg.quietHours } else { $null }
    if (-not $q) { return $null }
    $from = ConvertTo-ChatqClock ([string](Get-ChatField $q 'from'))
    $to = ConvertTo-ChatqClock ([string](Get-ChatField $q 'to'))
    if ($null -eq $from -or $null -eq $to -or $from -eq $to) { return $null }
    $urgent = if ($q.PSObject.Properties['urgent'] -and $null -ne $q.urgent) { @(@($q.urgent) | ForEach-Object { [string]$_ } | Where-Object { $_ }) } else { @('failed') }
    [pscustomobject]@{ From = $from; To = $to; Urgent = [string[]]@($urgent); Text = "$($from.ToString('hh\:mm'))-$($to.ToString('hh\:mm'))" }
}

# Deferred: DEFERRED.md "Quiet hours: one window, this PC's clock"
function Test-ChatqQuietNow {
    <#
    Is $Now inside the window? @{ In; Until }: Until the next end of the
    window as a date - today's when the time is before it, else tomorrow's.
    Time-of-day comparisons on the local clock, so a DST night makes the
    window an hour shorter or longer and nothing else.
    #>
    param($Qh, [datetime]$Now)
    if (-not $Qh) { return [pscustomobject]@{ In = $false; Until = $null } }
    $t = $Now.TimeOfDay
    $in = if ($Qh.From -lt $Qh.To) { $t -ge $Qh.From -and $t -lt $Qh.To } else { $t -ge $Qh.From -or $t -lt $Qh.To }
    $until = if ($t -lt $Qh.To) { $Now.Date.Add($Qh.To) } else { $Now.Date.AddDays(1).Add($Qh.To) }
    return [pscustomobject]@{ In = [bool]$in; Until = $until }
}

function Test-ChatqQuietIn {
    # quiet hours on, and now inside them
    param($Cfg)
    $qh = Get-ChatqQuietHours $Cfg
    if (-not $qh) { return $false }
    return [bool](Test-ChatqQuietNow $qh (Get-ChatqNow)).In
}

function Test-ChatqHoldAlert {
    <#
    Send-ChatqAlert's quiet-hours step, for the phone channels, after the
    event filter and presence: $true when the alert is held, and then the
    caller returns $false with nothing registered and no window opened. Not
    held: -Loud (a test), what always goes (test, reply, pair, the summary
    itself), an urgent event, anything outside the window - and an alert
    that could not be written down, which is sent instead: a lost alert is
    worse than a woken user.
    #>
    param($Cfg, [string]$Event, [string]$Text, [int]$Priority, $Job, [switch]$Loud)
    if ($Loud -or $Event -in 'summary', 'test', 'reply', 'pair') { return $false }
    $qh = Get-ChatqQuietHours $Cfg
    if (-not $qh) { return $false }
    $q = Test-ChatqQuietNow $qh (Get-ChatqNow)
    if (-not $q.In -or $Event -in $qh.Urgent) { return $false }
    $until = $q.Until.ToString('HH:mm')
    if (Add-ChatqHeldAlert $Event $Text $Priority $Job $q.Until) {
        if ($script:ChatqAlertReport) { $script:ChatqAlertReport.Add("phone: held - quiet hours until $until") }
        $script:ChatqLastAlertError = "quiet hours - held until $until"
        return $true
    }
    if ($script:ChatqAlertReport) { $script:ChatqAlertReport.Add('phone: could not hold (quiet hours) - sent') }
    return $false
}

function Add-ChatqHeldAlert {
    # One held alert, one JSON line in data/held.jsonl, under data/held.lock;
    # 200 at most, the oldest going. $false when it could not be written.
    param([string]$Event, [string]$Text, [int]$Priority, $Job, $Until)
    try {
        $t = Limit-ChatqText ((([string]$Text) -replace '\s+', ' ').Trim()) 300
        $o = [ordered]@{
            at = (Get-ChatqNow).ToUniversalTime().ToString('o'); event = $Event; text = $t; priority = $Priority
            seq = $(if ($Job -and (Get-ChatField $Job 'seq')) { [int](Get-ChatField $Job 'seq') } else { $null })
            title = $(if ($Job -and (Get-ChatField $Job 'title')) { [string](Get-ChatField $Job 'title') } else { $null })
            until = $(if ($Until) { ([datetime]$Until).ToUniversalTime().ToString('o') } else { $null })
        }
        $heldLine = $o | ConvertTo-Json -Compress
        $null = Invoke-ChatqLocked $script:ChatqHeldLockPath {
            $heldLines = @()
            if (Test-Path -LiteralPath $script:ChatqHeldPath) { $heldLines = @([System.IO.File]::ReadAllLines($script:ChatqHeldPath, (New-Object System.Text.UTF8Encoding $false)) | Where-Object { $_.Trim() }) }
            $heldLines = @($heldLines) + $heldLine
            if ($heldLines.Count -gt 200) { $heldLines = @($heldLines | Select-Object -Last 200) }
            [System.IO.File]::WriteAllText($script:ChatqHeldPath, (($heldLines -join "`n") + "`n"), (New-Object System.Text.UTF8Encoding $false))
        }
        return $true
    }
    catch { return $false }
}

function Get-ChatqStaleSending {
    # held-*.sending files a sender claimed more than 10 minutes ago and
    # never cleared: it died
    return @(Get-ChildItem -LiteralPath $script:ChatqData -Filter 'held-*.sending' -File -EA SilentlyContinue |
            Where-Object { ((Get-Date) - $_.LastWriteTime).TotalMinutes -gt 10 })
}

function Test-ChatqHeldWaiting {
    # anything held and not yet summed up: cheap, asked on every alert
    if (Test-Path -LiteralPath $script:ChatqHeldPath) { return $true }
    return [bool](@(Get-ChatqStaleSending).Count)
}

function Get-ChatqHeldItems {
    # the held alerts in a file, oldest first; lines that are not JSON skipped
    param([string]$Path)
    if (-not (Test-Path -LiteralPath $Path)) { return @() }
    $n = 0
    $out = foreach ($l in [System.IO.File]::ReadAllLines($Path, (New-Object System.Text.UTF8Encoding $false))) {
        if (-not $l.Trim()) { continue }
        $o = try { $l | ConvertFrom-Json } catch { $null }
        $n++
        # by time, then the file's own order: two held in one second keep theirs.
        # An 'at' that does not read sorts first and stays in the list, as
        # Get-ChatqHeldSummaryText shows it: --:--
        if ($o -and $o.event) {
            $when = ConvertTo-ChatqDate $o.at
            [pscustomobject]@{ Item = $o; At = $(if ($when) { $when.ToUniversalTime().ToString('o') } else { '' }); N = $n }
        }
    }
    return @($out | Sort-Object At, N | ForEach-Object { $_.Item })
}

function Get-ChatqHeldSummaryText {
    <#
    The summary: "held 00:00-07:00: 2 done, 1 needs input", then one line per
    held alert, oldest first - its time, its event, the job's number and its
    text cut to 80 - and one held more than 24 h ago marked (yesterday).
    700 characters at most, whole lines only, the rest counted: "and 4
    more (data/logs/alerts.log)".
    #>
    param([object[]]$Items, $Qh, [datetime]$Now)
    $d = $script:ChatqDot
    $counts = [ordered]@{}
    foreach ($i in $Items) { $e = [string]$i.event; if ($counts.Contains($e)) { $counts[$e]++ } else { $counts[$e] = 1 } }
    $what = (@($counts.GetEnumerator() | ForEach-Object { "$($_.Value) $($_.Key)" }) -join ', ')
    $head = if ($Qh) { "held $($Qh.Text): $what" } else { "held in quiet hours: $what" }
    $lines = @(foreach ($i in $Items) {
            $at = ConvertTo-ChatqDate $i.at
            $time = if ($at) { $at.ToString('HH:mm') } else { '--:--' }
            if ($at -and ($Now - $at).TotalHours -gt 24) { $time += ' (yesterday)' }
            $n = if ($i.seq) { "#$($i.seq) " } else { '' }
            "$time $($i.event) $d $n$(Limit-ChatqText ([string]$i.text) 80 -Ellipsis)"
        })
    $text = $head
    $shown = 0
    foreach ($l in $lines) {
        $left = $lines.Count - $shown - 1
        $tail = if ($left) { "`n$($script:ChatqEllipsis) and $left more (data/logs/alerts.log)" } else { '' }
        if (($text.Length + 1 + $l.Length + $tail.Length) -gt 700) { break }
        $text += "`n$l"
        $shown++
    }
    if ($shown -lt $lines.Count) { $text += "`n$($script:ChatqEllipsis) and $($lines.Count - $shown) more (data/logs/alerts.log)" }
    return $text
}

function Send-ChatqHeldSummary {
    <#
    What quiet hours held, as one push, once they are over. The file is
    claimed under data/held.lock by renaming it to held-<random>.sending,
    so a second sender finds nothing; the push goes outside the lock, as
    'summary' (priority 1, always a phone event, never held, never -Loud:
    at the PC it is the toast). Sent, or shown at the PC, the claim is
    deleted; a push that failed puts its lines back in front of whatever
    was held since, and is tried again 5 minutes later at the soonest
    (-Force: now). A claim older than 10 minutes belongs to a sender that
    died, and comes back. Returns $true when a summary went; never throws.
    #>
    param([switch]$Force)
    if ($script:ChatqSendingSummary) { return $false }
    try {
        if (-not (Test-ChatqHeldWaiting)) { return $false }
        if (-not $Force -and $script:ChatqSummaryTriedAt -and ((Get-Date) - $script:ChatqSummaryTriedAt).TotalMinutes -lt 5) { return $false }
        $now = Get-ChatqNow
        $cfg = Get-ChatqConfig
        $qh = Get-ChatqQuietHours $cfg
        if ($qh -and (Test-ChatqQuietNow $qh $now).In) { return $false }
        $utf = New-Object System.Text.UTF8Encoding $false
        $claim = Invoke-ChatqLocked $script:ChatqHeldLockPath {
            foreach ($old in @(Get-ChatqStaleSending)) {
                $back = @([System.IO.File]::ReadAllLines($old.FullName, $utf) | Where-Object { $_.Trim() })
                $rest = if (Test-Path -LiteralPath $script:ChatqHeldPath) { @([System.IO.File]::ReadAllLines($script:ChatqHeldPath, $utf) | Where-Object { $_.Trim() }) } else { @() }
                [System.IO.File]::WriteAllText($script:ChatqHeldPath, ((@($back) + @($rest)) -join "`n") + "`n", $utf)
                Remove-Item -LiteralPath $old.FullName -Force
            }
            if (-not (Test-Path -LiteralPath $script:ChatqHeldPath)) { return $null }
            $dest = Join-Path $script:ChatqData "held-$(New-ChatqRandomName 8).sending"
            [System.IO.File]::Move($script:ChatqHeldPath, $dest)
            # the claim's age is its own, not the last held alert's
            [System.IO.File]::SetLastWriteTime($dest, (Get-Date))
            $dest
        }
        if (-not $claim) { return $false }
        $items = @(Get-ChatqHeldItems $claim)
        if (-not $items.Count) { Remove-Item -LiteralPath $claim -Force -EA SilentlyContinue; return $false }
        $text = Get-ChatqHeldSummaryText $items $qh $now
        $script:ChatqSendingSummary = $true
        try { $ok = [bool](Send-ChatqAlert 'summary' $text 1) }
        finally { $script:ChatqSendingSummary = $false }
        $shown = $ok -or $script:ChatqLastAlertError -in @('you are at the PC, so the phone was left alone', 'no phone channel set up')
        if ($shown) {
            Remove-Item -LiteralPath $claim -Force -EA SilentlyContinue
            $script:ChatqSummaryTriedAt = $null
            return $true
        }
        $script:ChatqSummaryTriedAt = Get-Date
        try {
            $null = Invoke-ChatqLocked $script:ChatqHeldLockPath {
                $back = @([System.IO.File]::ReadAllLines($claim, $utf) | Where-Object { $_.Trim() })
                $rest = if (Test-Path -LiteralPath $script:ChatqHeldPath) { @([System.IO.File]::ReadAllLines($script:ChatqHeldPath, $utf) | Where-Object { $_.Trim() }) } else { @() }
                [System.IO.File]::WriteAllText($script:ChatqHeldPath, ((@($back) + @($rest)) -join "`n") + "`n", $utf)
                Remove-Item -LiteralPath $claim -Force
            }
        }
        catch {}
        return $false
    }
    catch { return $false }
}

$script:ChatqHeldKickSeam = $null

#endregion

#region phone extras: voice -----------------------------------------------------
# Join's sendPush takes say, "some text out loud", and language for it;
# the phone's text-to-speech reads it on whatever the audio output is, the
# speaker included - which is why nothing is read aloud until join.say
# names the events. The spoken line is short and says what happened, not
# the alert's text: the end of a reply read out in a room is the wrong
# default. ntfy has no speech.

$script:ChatqSayKo = @{
    # the words written as \uXXXX: every .ps1 here is ASCII, since Windows
    # PowerShell 5.1 reads a file with no BOM in the ANSI code page
    'needs input' = [regex]::Unescape('\uC785\uB825\uC744 \uAE30\uB2E4\uB9BD\uB2C8\uB2E4')
    'done'        = [regex]::Unescape('\uB05D\uB0AC\uC2B5\uB2C8\uB2E4')
    'failed'      = [regex]::Unescape('\uC2E4\uD328\uD588\uC2B5\uB2C8\uB2E4')
    'limited'     = [regex]::Unescape('\uD55C\uB3C4\uC5D0 \uAC78\uB838\uC2B5\uB2C8\uB2E4')
    'overloaded'  = [regex]::Unescape('\uACFC\uBD80\uD558')
    'waiting'     = [regex]::Unescape('\uC544\uC9C1 \uC791\uC5C5 \uC911\uC785\uB2C8\uB2E4')
    'started'     = [regex]::Unescape('\uC2DC\uC791\uD588\uC2B5\uB2C8\uB2E4')
    'usage'       = [regex]::Unescape('\uC0AC\uC6A9\uB7C9')
    'percent'     = [regex]::Unescape('\uD37C\uC13C\uD2B8')
    'reset'       = [regex]::Unescape('\uD55C\uB3C4 \uCD08\uAE30\uD654')
    'soon'        = [regex]::Unescape('\uACE7 \uCD08\uAE30\uD654')
    'test'        = [regex]::Unescape('\uD14C\uC2A4\uD2B8')
    'chat'        = [regex]::Unescape('\uCC44\uD305')
}

function Test-ChatqHangul {
    # Hangul syllables, or its jamo
    param([string]$Text)
    return ([string]$Text -match '[\uAC00-\uD7A3\u1100-\u11FF\u3130-\u318F]')
}

function Get-ChatqSayLanguage {
    <#
    join.sayLanguage for a spoken line about this title: auto (the default)
    is ko when the title holds Hangul, else en; en or ko force one; another
    language code (ja, de-DE) is sent as it is, with the English words. A
    value that is no language code reads as auto.
    #>
    param($Cfg, [string]$Title)
    $want = 'auto'
    $j = if ($Cfg -and $Cfg.PSObject.Properties['join'] -and $Cfg.join) { $Cfg.join } else { $null }
    if ($j -and $j.PSObject.Properties['sayLanguage'] -and $j.sayLanguage) {
        $v = ([string]$j.sayLanguage).Trim()
        if ($v -ceq 'auto' -or $v -cmatch '^[a-z]{2,3}(-[A-Za-z0-9]{2,8})*$') { $want = $v }
    }
    if ($want -eq 'auto') { if (Test-ChatqHangul $Title) { return 'ko' } else { return 'en' } }
    return $want
}

function Get-ChatqSayText {
    <#
    The spoken line for one alert, @{ Say; Language }, or $null for an event
    that has none. <title> is the job's or chat's, 40 characters at most;
    Korean words for language ko (ko-KR too), English for any other. $Text
    is read only for usage, for its percent. 100 characters at most.
    #>
    param([string]$Event, $Job, [string]$Text, $Cfg)
    $title = if ($Job -and (Get-ChatField $Job 'title')) { Limit-ChatqText ((([string](Get-ChatField $Job 'title')) -replace '\s+', ' ').Trim()) 40 } else { '' }
    $lang = Get-ChatqSayLanguage $Cfg $title
    $ko = $lang -match '^ko(-|$)'
    $k = $script:ChatqSayKo
    $t = if ($title) { $title } elseif ($ko) { $k['chat'] } else { 'a chat' }
    $pv = if ($Job -and (Get-ChatField $Job 'provider')) { [string](Get-ChatField $Job 'provider') } else { 'claude' }
    $prov = if ($pv -eq 'copilotcli') { 'Copilot CLI' } else { (Get-Culture).TextInfo.ToTitleCase($pv.ToLower()) }
    $say = switch -Exact ($Event) {
        'needs input' { if ($ko) { "$t $($k['needs input'])" } else { "$t needs input" } }
        'done' { if ($ko) { "$t $($k['done'])" } else { "$t is done" } }
        'failed' { if ($ko) { "$t $($k['failed'])" } else { "$t failed" } }
        'limited' { if ($ko) { "$t $($k['limited'])" } else { "$t hit the limit" } }
        'overloaded' { if ($ko) { "$prov $($k['overloaded'])" } else { "$prov is overloaded" } }
        'waiting' { if ($ko) { "$t $($k['waiting'])" } else { "$t is still busy" } }
        'started' { if ($ko) { "$t $($k['started'])" } else { "$t started" } }
        'test' { if ($ko) { "chatq $($k['test'])" } else { 'chatq test' } }
        'usage' {
            $who = if ([string]$Text -match '^(Claude|Codex)\b') { $Matches[1] } else { 'Claude' }
            if ([string]$Text -match '\b(\d{1,3})%') { if ($ko) { "$who $($k['usage']) $($Matches[1])$($k['percent'])" } else { "$who usage at $($Matches[1]) percent" } }
            elseif ([string]$Text -match '\blimit reset\b') { if ($ko) { "$who $($k['reset'])" } else { "$who limit reset" } }
            elseif ($ko) { "$who $($k['soon'])" }
            else { "$who limit resets soon" }
        }
        default { $null }
    }
    if (-not $say) { return $null }
    return [pscustomobject]@{ Say = (Limit-ChatqText $say 100); Language = $lang }
}

function Get-ChatqJoinSay {
    # The spoken line Send-ChatqJoin adds, or $null: only an event in
    # join.say, never the summary, a reply or the pairing push
    param($Cfg, [string]$Event, $Job, [string]$Text)
    if (-not $Event -or $Event -in 'summary', 'reply', 'pair') { return $null }
    $j = if ($Cfg -and $Cfg.PSObject.Properties['join'] -and $Cfg.join) { $Cfg.join } else { $null }
    if (-not ($j -and $j.PSObject.Properties['say'] -and $null -ne $j.say)) { return $null }
    if ($Event -notin @(@($j.say) | ForEach-Object { [string]$_ })) { return $null }
    return (Get-ChatqSayText $Event $Job $Text $Cfg)
}

#endregion

#region phone extras: settings --------------------------------------------------
# What chatnotify and the setup window change, through Set-ChatqNotifyConfig:
# its keys UsageAlerts, UsageAt, UsageReset, TaskAlerts, TaskMinSeconds,
# QuietHours, Urgent, Say and SayLanguage are read here with every other check - so a bad value saves
# nothing at all - and put into the config just before it is saved.

#endregion

#region phone extras: the setup window ------------------------------------------
# The controls these features add to chatnotify -Setup's window: Read aloud
# under Send test; quiet hours after the quiet-minutes row; the usage and
# reset boxes before the toast. Turned into changes here, with the same keys
# chatnotify's switches use (the window is native, native/overlay/src/phone/;
# its save op runs this through Get-ChatqPhoneSetupChangeSet).

#endregion
