# tests/sections/watcher.ps1: dot-sourced by tests/run-tests.ps1 in its turn,
# never on its own - it uses what the runner and the sections before it set.

Section 'jobs and the watcher'
function Lock-Queue([scriptblock]$Do) {
    # a held lock is what a running watcher looks like: chatq queues, starts none
    New-ChatqDir $script:ChatqData
    $lk = [System.IO.File]::Open($script:ChatqLockPath, 'OpenOrCreate', 'ReadWrite', 'None')
    try { & $Do } finally { $lk.Dispose() }
}
function New-TestJob([string]$Target, [string]$PromptText, [switch]$Continue, [string]$Cwd) {
    # the real chatq command, with the watcher kept from starting. -Cwd runs it
    # from that folder, as typing chatq there does
    if ($Cwd) { Push-Location -LiteralPath $Cwd }
    # the job that was not there before: numbers restart once nothing is
    # open (New-ChatqSeq), so the highest is not always the newest
    $had = @{}; foreach ($x in @(Get-ChatqJobs)) { $had[[string]$x.id] = $true }
    Lock-Queue { if ($Continue) { chatq $Target -Continue *> $null } else { chatq $Target -Prompt $PromptText *> $null } }
    $made = @(Get-ChatqJobs | Where-Object { -not $had[[string]$_.id] })[-1]
    if ($Cwd) { Pop-Location }
    return $made
}
$j = New-TestJob 'card redesign' (U 'level the heights \uC120\uD0DD')
Check 'chatq queues with the chat''s cwd and mode' ($j.sessionId -eq $idCard -and $j.cwd -eq $projA -and $j.modeAtQueue -eq 'acceptEdits') "$($j.sessionId) $($j.cwd) $($j.modeAtQueue)"
Check 'prompt kept in its own .md' ((Read-ChatqPrompt $j) -eq (U 'level the heights \uC120\uD0DD')) (Read-ChatqPrompt $j)
Check 'the prompt file is named after the chat' ($j.promptFile -like "#$($j.seq) $tSel card UI redesign.md") $j.promptFile

$null = Remove-ChatqJob $j 'test'
$alertsLog = Join-Path $script:ChatqLogDir 'alerts.log'

$ghost = (New-ChatqJob -Row (Get-ChatqRowById $idOld) -Prompt 'ghost').Job
$null = Remove-ChatqJob $ghost 'test'
$ghostSaved = Save-ChatqJob $ghost -Existing
Check 'Save-ChatqJob -Existing makes no file for a job removed, and leaves no copy aside' (
    $ghostSaved -eq $false -and -not (Test-Path -LiteralPath (Join-Path $script:ChatqQueueDir "$($ghost.id).json")) -and
    -not (Test-Path -LiteralPath (Join-Path $script:ChatqQueueDir "$($ghost.id).json.tmp"))) "$ghostSaved"

# a job left running with no watcher: chatqrm -Force fails it itself
if (-not $suiteCli) { Write-Host '  skip  watcher: chatqrm runs in chatq-cli - no -Cli <exe> given' -ForegroundColor Yellow }
else {
    $j = New-TestJob 'Mode far back' 'x'
    $other = (Get-Process | Where-Object { $_.Id -ne $PID -and $_.Id -gt 4 } | Select-Object -First 1).Id
    Set-ChatqProp $j 'runnerPid' $other; Set-ChatqProp $j 'startedAt' (Get-ChatqStamp); Set-ChatqJobState $j 'running' 'test'
    chatqrm $j.seq -Force *> $null
    $j = Find-ChatqJob $j.id
    Check 'chatqrm -Force with no watcher fails it at once, leaves no cancel file' ($j.state -eq 'failed' -and -not (Test-Path -LiteralPath (Join-Path $script:ChatqQueueDir "$($j.id).cancel"))) $j.state
}
$lk = [System.IO.File]::Open($script:ChatqLockPath, 'OpenOrCreate', 'ReadWrite', 'None')
$null = Start-ChatqWatcher -Wake 'now'
$lk.Dispose()
Check '-Now reaches a running watcher intact' ((Get-Content -LiteralPath $script:ChatqWakePath -Raw).Trim() -eq 'now')

# where the watcher starts: your home folder, never the folder of the shell
# that started it, which it would hold for as long as it runs. Started for
# real, from a folder whose [1] Windows PowerShell 5.1 reads as a wildcard,
# with a stand-in process in chatqd's place that writes down the folder it
# finds itself in.
$wlCwdOut = Join-Path $sb 'watcher-cwd.txt'
$wlFrom = Join-Path $sb 'wd[1]'
[void][IO.Directory]::CreateDirectory($wlFrom)
$wlCmd = "[IO.File]::WriteAllText('$($wlCwdOut -replace "'", "''")', [Environment]::CurrentDirectory)"
$wlL = [pscustomobject]@{ Id = 'test-cwd'; Exe = (Get-Process -Id $PID).Path
    Args = @('-NoProfile', '-NonInteractive', '-EncodedCommand', [Convert]::ToBase64String([Text.Encoding]::Unicode.GetBytes($wlCmd))) }
$wlNative = Split-Path -Parent (Get-ChatqNativeFile 'pending.json')
$wlNativeWas = Test-Path -LiteralPath $wlNative
$wlSpawnWas = $script:ChatqSpawn
$script:ChatqSpawn = $null
Push-Location -LiteralPath $wlFrom
try { $wlOk = Start-ChatqNativeProcess $wlL }
finally { Pop-Location; $script:ChatqSpawn = $wlSpawnWas }
$wlCwd = ''
$wlUntil = (Get-Date).AddSeconds(60)
while ($wlOk -and -not $wlCwd -and (Get-Date) -lt $wlUntil) {
    Start-Sleep -Milliseconds 200
    $wlCwd = try { [IO.File]::ReadAllText($wlCwdOut) } catch { '' }
}
Check 'the watcher starts in your home folder, not the folder of the shell that started it, even one with [1] in its name' ($wlOk -and
    $wlCwd.TrimEnd('\', '/') -eq $HOME.TrimEnd('\', '/')) "started $wlOk, in '$wlCwd'"
Remove-Item -LiteralPath $wlCwdOut, $wlFrom, (Get-ChatqNativeFile 'pending.json') -Force -EA SilentlyContinue
# a tool with no chatqd has no data/native, and the launch checks count on it
if (-not $wlNativeWas) { Remove-Item -LiteralPath $wlNative -Recurse -Force -EA SilentlyContinue }

Section 'recurring jobs'
$evOk = [ordered]@{
    '2h' = '2h|120'; '90M' = '90m|90'; ' 15m ' = '15m|15'; '02h' = '2h|120'; 'DAILY 9:05' = 'daily 09:05|'; 'Weekdays 09:00' = 'weekdays 09:00|'
    'thu,MON 09:00' = 'mon,thu 09:00|'; 'sat 23:59' = 'sat 23:59|'; 'mon, mon ,fri 00:00' = 'mon,fri 00:00|'
}
$evBadAccept = @(foreach ($k in $evOk.Keys) {
        $r = try { ConvertFrom-ChatqEvery $k } catch { $null }
        $want = $evOk[$k] -split '\|'
        if (-not $r -or $r.Text -ne $want[0] -or ($want[1] -and $r.Minutes -ne [int]$want[1])) { "'$k'" }
    })
Check 'the -Every grammar takes 2h, 90m, daily, weekdays and a day list - any case, normalised' ($evBadAccept.Count -eq 0) ($evBadAccept -join ' ')
$evRefused = @(foreach ($k in '', 'hourly', '10m', '14m', '0h', '2d', '2.5h', 'daily', 'daily 24:00', 'daily 09:60', 'monday 09:00', 'foo 09:00', 'mon,xyz 09:00', '09:00', 'every 2h') {
        $thrown = try { $null = ConvertFrom-ChatqEvery $k; $false } catch { $true }
        if (-not $thrown) { "'$k'" }
    })
Check 'anything else is refused: under 15 minutes, a bad time, a bad day, no time' ($evRefused.Count -eq 0) ($evRefused -join ' ')
$evMsg = try { ConvertFrom-ChatqEvery '10m' } catch { $_.Exception.Message }
$evMsgX = try { ConvertFrom-ChatqEvery 'x' } catch { $_.Exception.Message }
Check 'a refusal says what is allowed' ($evMsg -eq "-Every '10m': 15 minutes is the shortest" -and $evMsgX -like '*use 2h or 90m*weekdays 09:00*mon,thu 09:00') "$evMsg / $evMsgX"

$evFri = [datetime]::new(2026, 12, 4, 10, 0, 0)
$evNext = {
    param($s, $after)
    (Get-ChatqEveryNext (ConvertFrom-ChatqEvery $s) $after).ToString('ddd yyyy-MM-dd HH:mm', [System.Globalization.CultureInfo]::InvariantCulture)
}
$evGot = [ordered]@{
    interval = & $evNext '2h' $evFri
    intervalMinutes = & $evNext '90m' $evFri
    dailyBefore = & $evNext 'daily 11:30' $evFri
    dailyAfter = & $evNext 'daily 09:00' $evFri
    dailyAtTime = & $evNext 'daily 10:00' $evFri
    weekdaysFri = & $evNext 'weekdays 09:00' $evFri
    weekdaysFriEarly = & $evNext 'weekdays 11:00' $evFri
    weekdaysSat = & $evNext 'weekdays 09:00' $evFri.AddDays(1)
    listMonThuFromThu = & $evNext 'mon,thu 09:00' ([datetime]::new(2026, 12, 3, 10, 0, 0))
    listWrap = & $evNext 'mon,thu 09:00' ([datetime]::new(2026, 12, 7, 10, 0, 0))
    listSameDay = & $evNext 'fri 12:00' $evFri
    listWeekAhead = & $evNext 'fri 09:00' $evFri
}
$evWant = [ordered]@{
    interval = 'Fri 2026-12-04 12:00'; intervalMinutes = 'Fri 2026-12-04 11:30'; dailyBefore = 'Fri 2026-12-04 11:30'; dailyAfter = 'Sat 2026-12-05 09:00'
    dailyAtTime = 'Sat 2026-12-05 10:00'; weekdaysFri = 'Mon 2026-12-07 09:00'; weekdaysFriEarly = 'Fri 2026-12-04 11:00'; weekdaysSat = 'Mon 2026-12-07 09:00'
    listMonThuFromThu = 'Mon 2026-12-07 09:00'; listWrap = 'Thu 2026-12-10 09:00'; listSameDay = 'Fri 2026-12-04 12:00'; listWeekAhead = 'Fri 2026-12-11 09:00'
}
$evWrong = @($evWant.Keys | Where-Object { $evGot[$_] -ne $evWant[$_] } | ForEach-Object { "$_ $($evGot[$_]) (want $($evWant[$_]))" })
Check 'the next time after a fixed one: interval, daily before and after, a weekend skipped, a day list wrapping into next week' ($evWrong.Count -eq 0 -and $evFri.DayOfWeek -eq 'Friday') ($evWrong -join '; ')

# chatq -Every queues the job with every and the schedule's next time
$evHad = { $h = @{}; foreach ($x in @(Get-ChatqJobs)) { $h[[string]$x.id] = $true }; $h }
$evNewJob = { param($had) @(Get-ChatqJobs | Where-Object { -not $had[[string]$_.id] })[-1] }
$h0 = & $evHad
$evSay = Lock-Queue { chatq 'card redesign' -Prompt 'weekly digest' -Every 'Weekdays 09:00' -Mode plan -Model sonnet *>&1 | ForEach-Object { "$_" } | Out-String -Width 400 }
$evAfter = Get-Date
$ev1 = & $evNewJob $h0
$ev1Fields = ($ev1.PSObject.Properties | ForEach-Object Name) -join ','
Check 'chatq -Every queues a job with every, for the next weekday 09:00, after the 44 keys it always had' (
    $ev1 -and $ev1.every -eq 'weekdays 09:00' -and $ev1Fields -like '*,sandboxUnknown,every' -and
    (ConvertTo-ChatqDate $ev1.notBefore) -eq (Get-ChatqEveryNext (ConvertFrom-ChatqEvery 'weekdays 09:00') $evAfter.AddSeconds(-5)) -and (ConvertTo-ChatqDate $ev1.notBefore) -gt $evAfter.AddSeconds(-5)) "$($ev1.every) $($ev1.notBefore) $ev1Fields"
Check 'it says so: the schedule and how to stop it' ($evSay -match "queued #$($ev1.seq)\b" -and $evSay -match "repeats weekdays 09:00 - chatqrm $($ev1.seq) or chatqrun -Stop ends the series") $evSay
$evList = (Write-ChatqList 6>&1 | Out-String -Width 400)
Check 'chatqlist shows the repeat under the row' ($evList -match 'repeats weekdays 09:00') $evList

$h0 = & $evHad
$null = Lock-Queue { chatq 'card redesign' -Prompt 'every two hours' -Every 2h *> $null }
$ev2 = & $evNewJob $h0
$h0 = & $evHad
$null = Lock-Queue { chatq 'card redesign' -Prompt 'in half an hour' -Every 'daily 09:00' -In 30m *> $null }
$ev3 = & $evNewJob $h0
Check 'an interval first runs one interval from now; -In or -At put the first run where they say' (
    $ev2.every -eq '2h' -and [math]::Abs(((ConvertTo-ChatqDate $ev2.notBefore) - (Get-Date).AddHours(2)).TotalSeconds) -lt 60 -and
    $ev3.every -eq 'daily 09:00' -and [math]::Abs(((ConvertTo-ChatqDate $ev3.notBefore) - (Get-Date).AddMinutes(30)).TotalSeconds) -lt 60) "$($ev2.notBefore) $($ev3.notBefore)"
foreach ($x in $ev2, $ev3) { $null = Remove-ChatqJob $x 'test' }

# refusals queue nothing
$evJobs0 = @(Get-ChatqJobs).Count
$evRef = foreach ($a in @{ New = $sb }, @{ Continue = $true }, @{ Attach = @($pFw) }, @{ Paste = $true }) {
    Lock-Queue { chatq 'card redesign' -Prompt 'x' -Every 2h @a *>&1 | ForEach-Object { "$_" } | Out-String -Width 400 }
}
$evBad = Lock-Queue { chatq 'card redesign' -Prompt 'x' -Every 'sometimes' *>&1 | ForEach-Object { "$_" } | Out-String -Width 400 }
# chatq <n> only opens a queued prompt: a schedule typed after it was dropped
# without a word, so it is refused, and no editor tab opens. ev1 is queued.
Set-CliEditor ''
try { $evNum = Lock-Queue { chatq $ev1.seq -Every 2h *>&1 | ForEach-Object { "$_" } | Out-String -Width 400 } } finally { Clear-CliEditor }
$evOpened = @(Get-CliEditorSaw).Count
Check 'chatq <n> -Every is refused, as -WhenSpare is there: said, nothing opened, the job left as it was' (
    $evNum -like "*-Every is for a job being queued - chatq $($ev1.seq) only opens one; nothing changed*" -and $evOpened -eq 0 -and
    (Find-ChatqJob $ev1.id).every -eq 'weekdays 09:00' -and @(Get-ChatqJobs).Count -eq $evJobs0) "$evOpened $evNum"
$evShort = Lock-Queue { chatq 'card redesign' -Prompt 'x' -Every '5m' *>&1 | ForEach-Object { "$_" } | Out-String -Width 400 }
Check 'chatq -Every is refused with -New, -Continue, -Attach and -Paste, and for a bad schedule: said in a line, nothing queued' (
    @($evRef | Where-Object { $_ -like '*-Every repeats a prompt for an existing chat - not with -New, -Continue, -Attach or -Paste; nothing queued*' }).Count -eq 4 -and
    $evBad -like "*-Every 'sometimes': use 2h or 90m*nothing queued*" -and $evShort -like "*-Every '5m': 15 minutes is the shortest - nothing queued*" -and @(Get-ChatqJobs).Count -eq $evJobs0) "$($evRef -join ' | ') / $evBad / $evShort"

# a run ends: done queues the next copy, in the same chat with the same prompt, mode and model
$h0 = & $evHad
Complete-ChatqJob (Find-ChatqJob $ev1.id) 'done' ([pscustomobject]@{ kind = 'done' }) 'finished'
$ev1b = & $evNewJob $h0
$evLog = [System.IO.File]::ReadAllText((Join-Path $script:ChatqLogDir 'jobs.log'), $utf8)
$evDone = Find-ChatqJob $ev1.id
$evFrom = Get-Date
$evNb = ConvertTo-ChatqDate $ev1.notBefore
if ($evNb -gt $evFrom) { $evFrom = $evNb }
$evExp = Get-ChatqEveryNext (ConvertFrom-ChatqEvery 'weekdays 09:00') $evFrom
Check 'a repeating job ending done queues its next copy: same chat, prompt, mode, model, the weekday 09:00 after its own' (
    $ev1b -and $evDone.state -eq 'done' -and $ev1b.state -eq 'queued' -and $ev1b.sessionId -eq $ev1.sessionId -and (Read-ChatqPrompt $ev1b) -eq 'weekly digest' -and
    $ev1b.mode -eq 'plan' -and $ev1b.runModel -eq 'sonnet' -and $ev1b.every -eq 'weekdays 09:00' -and $ev1b.provider -eq $ev1.provider -and
    (ConvertTo-ChatqDate $ev1b.notBefore) -eq $evExp -and $evDone.repeatNext -eq $ev1b.id) "$($ev1b.notBefore) want $evExp"
Check 'and logs it in jobs.log' ($evLog -match "#$($ev1.seq) repeats: queued #$($ev1b.seq) for (\w{3} )?\d\d:\d\d") (($evLog -split "`n" | Select-Object -Last 3) -join ' | ')

# the same job ending again while its copy waits starts no second series
Add-ChatqRepeat (Find-ChatqJob $ev1.id) 'finished'
Check 'a job that ends again while its copy is still open queues no second one' (@(Get-ChatqJobs | Where-Object { $_.every -and $_.state -eq 'queued' -and $_.sessionId -eq $ev1.sessionId }).Count -eq 1)

# a missed slot runs late, once: the copy is the next one after now, not one per slot missed
$ev1c = Find-ChatqJob $ev1b.id
Set-ChatqProp $ev1c 'notBefore' ((Get-Date).AddDays(-3).ToUniversalTime().ToString('o'))
$null = Save-ChatqJob $ev1c
$h0 = & $evHad
Complete-ChatqJob $ev1c 'failed' ([pscustomobject]@{ kind = 'failed'; reason = 'boom' }) 'boom'
$ev1d = & $evNewJob $h0
$evExp2 = Get-ChatqEveryNext (ConvertFrom-ChatqEvery 'weekdays 09:00') (Get-Date)
Check 'a run three days late, ending failed, queues one copy for the next slot from now' (
    $ev1d -and $ev1d.state -eq 'queued' -and (ConvertTo-ChatqDate $ev1d.notBefore) -eq $evExp2 -and (Find-ChatqJob $ev1c.id).state -eq 'failed' -and (Find-ChatqJob $ev1c.id).repeatNext -eq $ev1d.id) "$($ev1d.notBefore) want $evExp2"

# the first run, run again by chatqrun: its own copy has ended, but a newer one waits
$h0 = & $evHad
Add-ChatqRepeat (Find-ChatqJob $ev1.id) 'finished'
Check 'an older run ending again while a newer copy of its series waits queues no second series' (-not (& $evNewJob $h0) -and
    @(Get-ChatqJobs | Where-Object { $_.every -and $_.state -eq 'queued' -and $_.sessionId -eq $ev1.sessionId }).Count -eq 1)

# cancelled ends the series; so does chatqrm on the waiting copy; and a chat that is gone
$ev1e = Find-ChatqJob $ev1d.id
$h0 = & $evHad
Complete-ChatqJob $ev1e 'failed' ([pscustomobject]@{ kind = 'failed'; reason = 'cancelled' }) 'cancelled'
Check 'a cancelled run (chatqrun -Stop) queues no copy' (-not (& $evNewJob $h0) -and (Find-ChatqJob $ev1e.id).state -eq 'failed' -and -not (Find-ChatqJob $ev1e.id).repeatNext)

$h0 = & $evHad
$null = Lock-Queue { chatq 'card redesign' -Prompt 'to be removed' -Every 'daily 09:00' *> $null }
$ev4 = & $evNewJob $h0
$h0 = & $evHad
$null = Remove-ChatqJob $ev4 'test'
Check 'chatqrm on the waiting copy removes it, and nothing takes its place' (-not (Find-ChatqJob $ev4.id) -and -not (& $evNewJob $h0))
$h0 = & $evHad
$null = Lock-Queue { chatq 'card redesign' -Prompt 'chat vanishes' -Every 'daily 09:00' *> $null }
$ev5 = & $evNewJob $h0
$ev5g = Find-ChatqJob $ev5.id
Set-ChatqProp $ev5g 'sessionId' 'deadbeef-0000-0000-0000-000000000000'
Set-ChatqProp $ev5g 'path' (Join-Path $sb 'no-such.jsonl')
$h0 = & $evHad
Complete-ChatqJob $ev5g 'done' ([pscustomobject]@{ kind = 'done' }) 'finished'
$evLog = [System.IO.File]::ReadAllText((Join-Path $script:ChatqLogDir 'jobs.log'), $utf8)
Check 'a chat that is gone ends the series, and says so' (-not (& $evNewJob $h0) -and $evLog -match "#$($ev5.seq) repeats: not queued - its chat or its prompt is gone")
$ev6 = New-TestJob 'card redesign' 'no every'
$h0 = & $evHad
Complete-ChatqJob (Find-ChatqJob $ev6.id) 'done' ([pscustomobject]@{ kind = 'done' }) 'finished'
Check 'a job with no every ends as it always did: no copy' (-not (& $evNewJob $h0))

# the end that -Existing reports: still true, and the copy goes in
$h0 = & $evHad
$null = Lock-Queue { chatq 'card redesign' -Prompt 'existing' -Every 'mon,thu 09:00' *> $null }
$ev7 = & $evNewJob $h0
$h0 = & $evHad
$evSaved = Complete-ChatqJob (Find-ChatqJob $ev7.id) 'done' ([pscustomobject]@{ kind = 'done' }) 'finished' -Existing
Check 'Complete-ChatqJob -Existing still says it ended the job, and queues the copy' ($evSaved -eq $true -and (& $evNewJob $h0).every -eq 'mon,thu 09:00') "$evSaved"

# help and the cheat sheets
$evHelp = Get-Help chatq -Parameter Every
$evSheet = (Write-ChatqCheatSheet 6>&1 | Out-String -Width 400)
$evChat = (chat 6>&1 | Out-String -Width 400)
if (-not $suiteCli) { Write-Host '  skip  watcher: chat''s cheat sheet is chatq-cli''s - no -Cli <exe> given' -ForegroundColor Yellow }
Check 'chatq has -Every in its help, an example, and both cheat sheets' (
    $evHelp -and ($evHelp.description.Text -join ' ') -like '*weekdays*' -and ((Get-Help chatq -Examples) | Out-String) -like "*-Every 'weekdays 09:00'*" -and
    $evSheet -match '-Every 2h\|daily 09:00' -and (-not $suiteCli -or $evChat -match '-Every 2h\|daily 09:00')) $evSheet
foreach ($x in @(Get-ChatqJobs | Where-Object { $_.every -or $_.id -eq $ev6.id })) { $null = Remove-ChatqJob $x 'test' }

# --- Antigravity: what chatq queues ------------------------------------------
$agJ = New-TestJob 'Agy beta title' 'agy plain prompt'
Check 'chatq queues an Antigravity chat with its folder and no home of its own' ($agJ.provider -eq 'antigravity' -and $agJ.sessionId -eq $agB -and $agJ.cwd -and -not $agJ.home) "$($agJ.provider) $($agJ.sessionId) $($agJ.cwd) $($agJ.home)"
$agNewJob = (New-ChatqJob -Kind new -Provider antigravity -Cwd $agJ.cwd -Prompt 'agy a new chat').Job
Check 'a new Antigravity chat queues with no id and no path yet, its folder the one given, named by its prompt' (
    $agNewJob.kind -eq 'new' -and $agNewJob.provider -eq 'antigravity' -and -not $agNewJob.sessionId -and -not $agNewJob.path -and $agNewJob.cwd -eq $agJ.cwd -and $agNewJob.title -eq 'agy a new chat') ($agNewJob | ConvertTo-Json -Compress)
foreach ($agX in $agJ, $agNewJob) { $null = Remove-ChatqJob (Find-ChatqJob $agX.id -Exact) 'test' }
