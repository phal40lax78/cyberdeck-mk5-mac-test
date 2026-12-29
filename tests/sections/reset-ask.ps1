# tests/sections/reset-ask.ps1: dot-sourced by tests/run-tests.ps1 in its turn,
# never on its own - it uses what the runner and the sections before it set.
#
# The reset ask's setting (config autoContinue), a cut-off's key, chatq
# -AutoContinue, the words a cut-off row and a usage line say, and how a
# continue sits in the queue. The ask itself is the Rust host's. Config,
# seams, jobs, markers and the chats made here are put back at the end.
# $acOf and $raMs are used by later sections.

Section 'reset ask'
$raCfgWas = Read-TestFile $script:ChatqConfigPath
$raSpawnWas = $script:ChatqSpawn
$raJobsBefore = @(Get-ChatqJobs | ForEach-Object { [string]$_.id })
$script:ChatqSpawn = { $true }
Remove-Item -LiteralPath $script:ChatqAutoDir -Recurse -Force -EA SilentlyContinue
$raInv = [System.Globalization.CultureInfo]::InvariantCulture
$raMs = { param([datetime]$d) [DateTimeOffset]::new($d).ToUnixTimeMilliseconds() }
$raPaths = [System.Collections.Generic.List[string]]::new()

# --- the setting ----------------------------------------------------------------
$acOf = { param($v) Get-ChatqAutoContinue ([pscustomobject]@{ autoContinue = $v }) }
Check 'autoContinue: ask unless off or on - false and "false" read as off, "on" as the automatic mode; missing, true and anything else as ask' (
    (Get-ChatqAutoContinue ([pscustomobject]@{ other = 1 })) -eq 'ask' -and (& $acOf 'off') -eq 'off' -and (& $acOf ' OFF ') -eq 'off' -and (& $acOf $false) -eq 'off' -and
    (& $acOf 'false') -eq 'off' -and (& $acOf $true) -eq 'ask' -and (& $acOf 'on') -eq 'on' -and (& $acOf 'sideways') -eq 'ask' -and (& $acOf 'ask') -eq 'ask') "$(& $acOf $false) $(& $acOf 'on')"
$null = chatq -AutoContinue off *>&1
$acTop = (Get-ChatqConfig).autoContinue
$acOv = (Get-ChatOverlayConfig).autoContinue
$acCfg = Get-ChatqConfig
$acUnder = [bool]($acCfg.PSObject.Properties['overlay'] -and $acCfg.overlay -and $acCfg.overlay.PSObject.Properties['autoContinue'])
$null = chatq -AutoContinue ask *>&1
Check 'chatq -AutoContinue: config.json''s top level, never under overlay; the overlay''s config reads it from there' (
    $acTop -eq 'off' -and $acOv -eq 'off' -and $acCfg.autoContinue -eq 'off' -and -not $acUnder -and (Get-ChatOverlayConfig).autoContinue -eq 'ask') "$acTop $acOv $($acCfg.autoContinue) $acUnder"

# --- one cut-off, one key ------------------------------------------------------------
$ckAt = [datetime]::new(2026, 9, 27, 12, 0, 0, [DateTimeKind]::Local)
$ckT = $ckAt.ToUniversalTime().Ticks
$ck1 = Get-ChatqCutKey ([pscustomobject]@{ Id = 'a5a5-1'; LimitUuid = 'u-1'; At = $ckAt })
$ck2 = Get-ChatqCutKey ([pscustomobject]@{ Id = 'a5a5-1'; At = $ckAt })
$ck3 = Get-ChatqCutKey ([pscustomobject]@{ Id = 'a5a5-1'; LimitUuid = $null; At = $ckAt.ToUniversalTime().ToString('o') })
$ck4 = Get-ChatqCutKey ([pscustomobject]@{ Id = 'a5a5-1' })
$ck5 = Get-ChatqCutKey ([pscustomobject]@{ Title = 'no id'; LimitUuid = 'u-1' })
$ck6 = Get-ChatqCutKey ([pscustomobject]@{ Id = 'a5a5-1'; LimitUuid = '..\x' })
$ck7 = Get-ChatqCutKey ([pscustomobject]@{ Id = 'a5 a5'; LimitUuid = 'u-1' })
Check 'a cut-off''s key: the chat and its limit record''s uuid; with none, the record''s time; none when there is neither, no id, or it would not make a file name' (
    $ck1 -eq 'a5a5-1_u-1' -and $ck2 -eq "a5a5-1_$ckT" -and $ck3 -eq $ck2 -and $null -eq $ck4 -and $null -eq $ck5 -and $null -eq $ck6 -and $null -eq $ck7) "$ck1 $ck2 $ck3 $ck4 $ck5 $ck6 $ck7"
$raIdU = 'a5a50000-0000-4000-8000-00000000000a'
$raUuidU = 'c5c50000-0000-4000-8000-00000000000a'
$raPaths.Add((New-FakeChat $projA $raIdU 'Uuid carrier' 3 @('carry it') -CutOff -ResetsAt ([DateTimeOffset]::UtcNow.AddHours(-2).ToUnixTimeSeconds()) -LimitUuid $raUuidU))
$raScanU = @(Get-ChatqCutOffChats @() -Hours 168 | Where-Object { $_.Id -eq $raIdU })
Check 'the cut-off scan''s rows carry the limit record''s uuid' ($raScanU.Count -eq 1 -and $raScanU[0].LimitUuid -eq $raUuidU -and (Get-ChatqCutKey $raScanU[0]) -eq "${raIdU}_$raUuidU") "$($raScanU.Count) $($raScanU[0].LimitUuid)"

# --- chatq -AutoContinue ---------------------------------------------------------------
Remove-Item -LiteralPath $script:ChatOverlayCmdPath -Force -EA SilentlyContinue
$acOffSaid = @(chatq -AutoContinue off 6>&1 | ForEach-Object { "$_" })
$acOffCfg = (Get-ChatqConfig).autoContinue
$acAskSaid = @(chatq -AutoContinue ask 6>&1 | ForEach-Object { "$_" })
$acAskCfg = (Get-ChatqConfig).autoContinue
$acOffLine = "  auto-continue: off - chats the limit cuts off are only marked; chatq '<title>' -Continue queues one"
$acAskLine = '  auto-continue: ask - once the limit is over, the overlay says how many chats it cut off, and continues them if you say so'
Check 'chatq -AutoContinue off, then ask: kept and said; ask with no overlay running says nothing asks until one does' (
    $acOffCfg -eq 'off' -and ($acOffSaid -join '|') -eq $acOffLine -and $acAskCfg -eq 'ask' -and
    ($acAskSaid -join '|') -eq "$acAskLine|    nothing asks while no overlay runs - cyberdeck starts it") "$($acOffSaid -join '|') / $($acAskSaid -join '|')"
$ovLock = [System.IO.File]::Open($script:ChatOverlayLockPath, 'OpenOrCreate', 'ReadWrite', 'None')
try { $acRunSaid = @(chatq -AutoContinue off 6>&1 | ForEach-Object { "$_" }); $acCmds = [System.IO.File]::ReadAllText($script:ChatOverlayCmdPath) } finally { $ovLock.Dispose() }
Remove-Item -LiteralPath $script:ChatOverlayCmdPath -Force -EA SilentlyContinue
Check 'with an overlay running it is told to reload' (($acRunSaid -join '|') -eq $acOffLine -and $acCmds -match ' reload\n') "$($acRunSaid -join '|') / $acCmds"
$acJobs = @(Get-ChatqJobs).Count
$acT = @(chatq 'Parser rewrite' -AutoContinue ask *>&1 | ForEach-Object { "$_" })
$acP = @(chatq -AutoContinue ask -First *>&1 | ForEach-Object { "$_" })
$acRef = '  -AutoContinue sets a switch and queues nothing - run it on its own'
$acRefT = '  -AutoContinue on|ask|off is the switch for every chat - for this one, always|never|default'
$acW = @(chatq -AutoContinue ask -WhatIf *>&1 | ForEach-Object { "$_" })
Check 'refused with a title or another parameter - nothing saved, nothing queued; -WhatIf says what it would set and saves nothing' (
    ($acT -join '|') -eq $acRefT -and ($acP -join '|') -eq $acRef -and (Get-ChatqConfig).autoContinue -eq 'off' -and @(Get-ChatqJobs).Count -eq $acJobs -and
    ($acW -join '|') -eq "  -WhatIf: $($acAskLine.TrimStart())") "$($acT -join '|') / $($acP -join '|') / $($acW -join '|')"
$null = chatq -AutoContinue ask *>&1
$acCheat = @(Write-ChatqCheatSheet 6>&1 | ForEach-Object { "$_" })
Check 'the cheat sheet names it' (@($acCheat | Where-Object { $_ -like '*-AutoContinue ask|on|off*' }).Count -eq 1)

# --- the words ---------------------------------------------------------------------------
$fN = [datetime]::new(2026, 9, 27, 10, 0, 0, [DateTimeKind]::Local)
$fTom = $fN.Date.AddDays(1).AddHours(1.5)
$tomSays = $fTom.ToString('ddd HH:mm', $raInv)
Check 'Format-ChatOverlayResetAt: HH:mm today, with the day past midnight; nothing once passed, or with none' (
    (Format-ChatOverlayResetAt (& $raMs $fN.Date.AddHours(13)) $fN) -eq '13:00' -and (Format-ChatOverlayResetAt (& $raMs $fTom) $fN) -eq $tomSays -and
    (Format-ChatOverlayResetAt (& $raMs $fN.AddMinutes(-1)) $fN) -eq '' -and (Format-ChatOverlayResetAt (& $raMs $fN) $fN) -eq '' -and (Format-ChatOverlayResetAt $null $fN) -eq '') "$(Format-ChatOverlayResetAt (& $raMs $fTom) $fN)"
$fco = { param($why, $r) Format-ChatOverlayCutOff ([pscustomobject]@{ Why = $why; ResetsAt = $r }) $fN }
Check 'a cut-off row still says when it resets, the day too past midnight; over, or a 529, as before' (
    (& $fco 'limit' $fN.Date.AddHours(13)) -eq 'cut off - resets 13:00' -and (& $fco 'limit' $fTom) -eq "cut off - resets $tomSays" -and
    (& $fco 'limit' $fN.AddMinutes(-5)) -eq 'cut off - limit over' -and (& $fco 'limit' $null) -eq 'cut off - limit over' -and (& $fco 'overloaded' $null) -eq '529 - waits for Claude') "$(& $fco 'limit' $fTom)"
$atOf = { param($v) (Get-ChatOverlayConfig ([pscustomobject]@{ overlay = [pscustomobject]@{ askAutoSeconds = $v } })).askAutoSeconds }
Check 'askAutoSeconds: 0 unless set, 0-3600' (
    (Get-ChatOverlayConfig ([pscustomobject]@{})).askAutoSeconds -eq 0 -and (& $atOf 99999) -eq 3600 -and (& $atOf -5) -eq 0 -and (& $atOf 45) -eq 45)

# --- a continue in the queue -----------------------------------------------------------
$raC1 = 'a5a50001-0000-4000-8000-000000000001'
$raC2 = 'a5a50002-0000-4000-8000-000000000002'
$raC3 = 'a5a50003-0000-4000-8000-000000000003'
$rs30 = [DateTimeOffset]::UtcNow.AddMinutes(-30).ToUnixTimeSeconds()
$raPaths.Add((New-FakeChat $projA $raC1 'Reset ask one' 1 @('first') -CutOff -ResetsAt $rs30 -LimitUuid 'c5c50001-0000-4000-8000-000000000001'))
$raPaths.Add((New-FakeChat $projA $raC2 'Reset ask two' 1.2 @('second') -CutOff -ResetsAt $rs30 -LimitUuid 'c5c50002-0000-4000-8000-000000000002'))
$raPaths.Add((New-FakeChat $projA $raC3 'Reset ask three' 1.3 @('third') -CutOff -ResetsAt $rs30 -LimitUuid 'c5c50003-0000-4000-8000-000000000003'))
$raScan = @(Get-ChatqCutOffChats @() -Hours 168)
$rc1 = @($raScan | Where-Object { $_.Id -eq $raC1 })[0]
$rc2 = @($raScan | Where-Object { $_.Id -eq $raC2 })[0]
$rc3 = @($raScan | Where-Object { $_.Id -eq $raC3 })[0]
# older than the continues: a prompt waiting in turn for another chat, and
# one put first
$raRow3 = Get-ChatqRowById $raC3 'claude' $rc3.Path $rc3.Cwd
$raWait = (New-ChatqJob -Row $raRow3 -Prompt 'waiting in turn').Job
$raFirst = (New-ChatqJob -Row $raRow3 -Prompt 'put first' -First).Job
$raCont = @(foreach ($c in $rc1, $rc2) {
        (New-ChatqJob -Row (Get-ChatqRowById $c.Id 'claude' $c.Path $c.Cwd) -Kind continue -Rule 'continue').Job
    })
$raIds = @($raWait.id, $raFirst.id) + @($raCont | ForEach-Object { $_.id })
$raOrder = @(Get-ChatqJobs | Where-Object { $_.id -in $raIds } | ForEach-Object { [int]$_.seq }) -join ','
$raWant = "$($raFirst.seq),$(@($raCont | ForEach-Object { $_.seq }) -join ','),$($raWait.seq)"
Check 'continues go ahead of a prompt waiting for another chat, in the order Continue all named them; a job put first stays ahead of them' ($raWait -and $raFirst -and $raOrder -eq $raWant) "$raOrder, want $raWant"
foreach ($j in @($raWait, $raFirst)) { if ($j) { $null = Remove-ChatqJob (Find-ChatqJob $j.id) 'test' } }
foreach ($j in $raCont) { $null = Remove-ChatqJob (Find-ChatqJob $j.id) 'test' }
$raMarks = @(Get-ChildItem -LiteralPath $script:ChatqAutoDir -Filter '*.json' -EA SilentlyContinue | ForEach-Object { Read-ChatqJson $_.FullName })
Check 'a waiting continue removed marks its cut-off answered, whoever queued it: auto-continue does not queue it again' (
    $raMarks.Count -eq 2 -and (@($raMarks | ForEach-Object { $_.sessionId } | Sort-Object) -join ',') -eq (@($raC1, $raC2 | Sort-Object) -join ',') -and
    -not @($raMarks | Where-Object { $_.answer -ne 'continue' -or $_.source -ne 'test' }).Count) "$($raMarks | ConvertTo-Json -Compress)"

# --- put it all back ------------------------------------------------------------------
foreach ($j in @(Get-ChatqJobs | Where-Object { [string]$_.id -notin $raJobsBefore })) { $null = Remove-ChatqJob $j 'test' }
foreach ($p in $raPaths) { Remove-Item -LiteralPath $p -Force -EA SilentlyContinue }
Remove-Item -LiteralPath $script:ChatqAutoDir -Recurse -Force -EA SilentlyContinue
foreach ($p in $script:ChatOverlayCmdPath, $script:ChatOverlayPath, $script:ChatqWakePath) { Remove-Item -LiteralPath $p -Force -EA SilentlyContinue }
Restore-TestFile $script:ChatqConfigPath $raCfgWas
$script:ChatqSpawn = $raSpawnWas
