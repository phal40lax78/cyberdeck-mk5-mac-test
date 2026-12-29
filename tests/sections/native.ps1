# tests/sections/native.ps1: dot-sourced by tests/run-tests.ps1 in its turn,
# never on its own - it uses what the runner and the sections before it set.

# --- the native watcher's launch (native/SPEC.md 4.1, 4.2) -------------------
Section 'native watcher launch'

# Each check runs in a throwaway root of its own, never the sandbox's tool/:
# the paths the launch reads and writes are pointed there and put back.
$nvKeys = 'ChatRoot', 'ChatqData', 'ChatqLockPath', 'ChatqPidPath', 'ChatqConfigPath', 'ChatqLogDir', 'ChatqScriptPath', 'ChatVersion', 'ChatqSpawn'
$nvWas = @{}
foreach ($k in $nvKeys) { $nvWas[$k] = Get-Variable -Name $k -Scope Script -ValueOnly }
$nvFnWas = @{}
foreach ($k in 'Test-ChatqNativeAlive', 'Invoke-ChatqNativePreflight', 'Send-ChatqAlert', 'Get-ChatqConfig', 'Read-ChatqJson', 'Get-ChatqLoaderVersion') { $nvFnWas[$k] = (Get-Item "function:$k").ScriptBlock }

function Enter-NvRoot([string]$Name, [string]$Version) {
    # a root with a fake loader of $Version, as native/crates/chatqd/tests/watch.rs makes one
    $r = Join-Path (Join-Path $sb 'native') $Name
    if (Test-Path -LiteralPath $r) { Remove-Item -LiteralPath $r -Recurse -Force }
    $null = New-Item -ItemType Directory -Path (Join-Path $r 'data') -Force
    $l = Join-Path $r 'Chat-Session-Agent-Mk5.ps1'
    [IO.File]::WriteAllText($l, "# a fake loader`r`n`$script:ChatVersion = '$Version'`r`n", $utf8)
    $d = Join-Path $r 'data'
    $script:ChatRoot = $r
    $script:ChatqData = $d
    $script:ChatqLockPath = Join-Path $d 'watcher.lock'
    $script:ChatqPidPath = Join-Path $d 'watcher.pid'
    $script:ChatqConfigPath = Join-Path $d 'config.json'
    $script:ChatqLogDir = Join-Path $d 'logs'
    $script:ChatqScriptPath = $l
    $script:ChatVersion = $Version
    return $r
}
function Exit-NvRoot {
    foreach ($k in $nvKeys) { Set-Variable -Name $k -Scope Script -Value $nvWas[$k] }
    foreach ($k in $nvFnWas.Keys) { Set-Item "function:$k" $nvFnWas[$k] }
    foreach ($n in 'CHATQ_CHATQD', 'CHATQ_ENGINE', 'CHATQ_ENGINE_HOOKS', 'CHATQ_NATIVE_SEAMS') { Remove-Item "env:$n" -EA SilentlyContinue }
}
function Write-NvJson([string]$Path, $Value) {
    $null = New-Item -ItemType Directory -Path (Split-Path $Path -Parent) -Force
    [IO.File]::WriteAllText($Path, ($Value | ConvertTo-Json -Depth 6 -Compress), $utf8)
}
function Read-NvShared([string]$Path) {
    # a log chatqd may be appending to: ReadAllText shares it for reading
    # only, and an append that meets that fails, its line lost
    $s = [IO.File]::Open($Path, 'Open', 'Read', 'ReadWrite, Delete')
    try { (New-Object IO.StreamReader($s, $utf8)).ReadToEnd() } finally { $s.Dispose() }
}
function Get-NvAgo([double]$Seconds) { (Get-Date).ToUniversalTime().AddSeconds(-$Seconds).ToString('o') }
function Wait-Nv([scriptblock]$What, [int]$Secs = 15) {
    $until = (Get-Date).AddSeconds($Secs)
    while (-not (& $What)) { if ((Get-Date) -gt $until) { return $false }; Start-Sleep -Milliseconds 100 }
    return $true
}
function Get-NvWhys { @((Get-ChatqNativeFuse).Strikes | ForEach-Object { [string]$_.why }) }
# what the probes see, set per check: pids that are a live chatqd, and pids
# alive as something else
$script:nvLive = @()
$script:nvAlive = @()
$nvAliveFake = { param($ProcessId, [switch]$Chatqd) $n = [long]$ProcessId; if ($Chatqd) { $script:nvLive -contains $n } else { ($script:nvLive + $script:nvAlive) -contains $n } }

# --- the decision table, case by case as launch.rs runs it -------------------
# native/vectors/launch.json, which crates/chatq-core/tests/launch_vectors.rs
# reads too: one table, so the two launchers cannot drift apart
$nvVec = [IO.File]::ReadAllText((Join-Path $root 'native\vectors\launch.json'), $utf8) | ConvertFrom-Json
$nvBad = @()
$nvN = 0
$nvPsSaid = 0
try {
    # the watcher's cases, then the hooks' set (Get-ChatqHookEngine: no strike, no fuse)
    foreach ($c in @($nvVec.cases) + @($nvVec.hooks)) {
        $nvN++
        $nvHooks = $nvN -gt @($nvVec.cases).Count
        $g = $c.given
        $e = $c.expect
        # a case an engine word of ps decides is Rust's alone to replay
        # (launch_vectors.rs): PowerShell reads none of those words now.
        # The watcher's word is CHATQ_ENGINE over config watcher; the hooks'
        # CHATQ_ENGINE_HOOKS, else config hooks
        if ($nvHooks) {
            $nvWord = "$($g.hooksEnv)".Trim()
            if ($nvWord -ne 'native' -and $nvWord -ne 'ps') { $nvWord = "$($g.config.hooks)".Trim() }
        }
        else {
            $nvWord = "$($g.engine)".Trim()
            if (-not $nvWord) { $nvWord = "$($g.config.watcher)".Trim() }
        }
        if ($nvWord -eq 'ps') { $nvPsSaid++; continue }
        $r = Enter-NvRoot "v$nvN" $nvVec.version
        $nd = Join-Path $script:ChatqData 'native'
        $script:nvLive = @($g.live | Where-Object { $null -ne $_ } | ForEach-Object { [long]$_ })
        $script:nvAlive = @($g.alive | Where-Object { $null -ne $_ } | ForEach-Object { [long]$_ })
        $script:nvPreRan = $false
        $script:nvAsked = $false
        $script:nvPreFail = ($g.preflight -eq 'fail')
        $script:nvCurOther = ($g.stable -eq 'other')
        $script:nvAlerts = 0
        $cur = Get-ChatqNativeStablePath
        # the stable copy's look and the binary's preflight are one call, told
        # apart by the file asked
        $script:nvCurFull = [IO.Path]::GetFullPath($cur)
        Set-Item function:Test-ChatqNativeAlive $nvAliveFake
        Set-Item function:Invoke-ChatqNativePreflight {
            param($Exe, $Version)
            if ($Exe -eq $script:nvCurFull) { $script:nvAsked = $true; $no = $script:nvCurOther } else { $script:nvPreRan = $true; $no = $script:nvPreFail }
            if ($no) { "exit 2, said 'chatqd 0.0.0 x'" } else { $null }
        }
        Set-Item function:Send-ChatqAlert { $script:nvAlerts++; $true }
        if ($null -ne $g.engine) { $env:CHATQ_ENGINE = $g.engine } else { Remove-Item env:CHATQ_ENGINE -EA SilentlyContinue }
        if ($null -ne $g.hooksEnv) { $env:CHATQ_ENGINE_HOOKS = $g.hooksEnv } else { Remove-Item env:CHATQ_ENGINE_HOOKS -EA SilentlyContinue }
        if ($g.config) { Write-NvJson $script:ChatqConfigPath $g.config }
        if ($g.binary) {
            $bin = Join-Path $r 'chatqd-under-test.exe'
            [IO.File]::WriteAllText($bin, 'not a real binary', $utf8)
            $env:CHATQ_CHATQD = $bin
        }
        else {
            Remove-Item env:CHATQ_CHATQD -EA SilentlyContinue
            $bin = Get-ChatqNativePath $nvVec.version
        }
        foreach ($f in @(if ($g.versioned) { $bin }) + @(if ($g.stable) { $cur })) {
            $null = New-Item -ItemType Directory -Path (Split-Path $f -Parent) -Force
            [IO.File]::WriteAllText($f, 'not a real binary', $utf8)
        }
        $passed = @(foreach ($k in @(@($g.verified, $bin), @($g.stableVerified, $cur))) {
                if (-not $k[0]) { continue }
                $id = Get-ChatqNativeIdentity $k[1]
                $size = if ($k[0] -eq 'stale') { $id.size + 1 } else { $id.size }
                $x = [ordered]@{ path = $id.path; size = $size; mtime = $id.mtime; at = Get-NvAgo 60 }
                if ($k[0] -eq 'otherVersion') { $x.version = '0.9.0' } elseif ($k[0] -ne 'noVersion') { $x.version = $nvVec.version }
                $x
            })
        if ($passed.Count) { Write-NvJson (Join-Path $nd 'verified.json') @{ passed = $passed } }
        if ($g.stableMissed) {
            $id = Get-ChatqNativeIdentity $cur
            $size = if ($g.stableMissed -eq 'stale') { $id.size + 1 } else { $id.size }
            Write-NvJson (Join-Path $nd 'missed.json') ([ordered]@{ path = $id.path; size = $size; mtime = $id.mtime; version = $(if ($g.stableMissed -eq 'otherVersion') { '0.9.0' } else { $nvVec.version }); at = Get-NvAgo 60 })
        }
        if ($g.pending) {
            # id and pid only where the case has them: no id is an older
            # launcher's record, no pid a launcher between its two writes
            $pj = [ordered]@{}
            if ($null -ne $g.pending.id) { $pj.id = $g.pending.id }
            if ($null -ne $g.pending.pid) { $pj.pid = $g.pending.pid }
            $pj.version = $g.pending.version
            if ($null -ne $g.pending.ageSeconds) { $pj.at = Get-NvAgo $g.pending.ageSeconds }
            Write-NvJson (Join-Path $nd 'pending.json') $pj
        }
        foreach ($s in @($g.steps)) {
            if ($null -eq $s) { continue }
            if ($s.ack) { Remove-ChatqNativePending ([string]$s.ack.id) ([long]$s.ack.pid) }
            else { Add-ChatqNativePendingPid ([string]$s.addPid.id) ([long]$s.addPid.pid) }
        }
        if ($g.last) { Write-NvJson (Join-Path $nd 'last.json') ([ordered]@{ pid = $g.last.pid; version = $g.last.version; engine = $g.last.engine; state = $g.last.state; at = Get-NvAgo 60 }) }
        if ($g.pidFile) { [IO.File]::WriteAllText($script:ChatqPidPath, "$($g.last.pid)`r`n", $utf8) }
        $before = 0
        if ($g.fuse) {
            $st = @(foreach ($s in $g.fuse.strikes) { [ordered]@{ at = Get-NvAgo ($s.hoursAgo * 3600); why = $s.why; pid = $s.pid } })
            Write-NvJson (Join-Path $nd 'fuse.json') ([ordered]@{ version = $g.fuse.version; strikes = $st; alerted = [bool]$g.fuse.alerted })
            if ($g.fuse.version -ceq $nvVec.version) { $before = $st.Count }
        }
        $lock = if ($g.lockHeld) { [IO.File]::Open($script:ChatqLockPath, 'OpenOrCreate', 'ReadWrite', 'None') } else { $null }
        $fuseFile = Join-Path $nd 'fuse.json'
        $fuseBefore = if (Test-Path -LiteralPath $fuseFile) { [IO.File]::ReadAllText($fuseFile, $utf8) } else { $null }
        try { $got = if ($nvHooks) { Get-ChatqHookEngine } else { Get-ChatqWatcherEngine } }
        finally { if ($lock) { $lock.Dispose() } }
        $fuseAfter = if (Test-Path -LiteralPath $fuseFile) { [IO.File]::ReadAllText($fuseFile, $utf8) } else { $null }
        $whys = @(Get-NvWhys)
        $new = @(if ($whys.Count -gt $before) { $whys[$before..($whys.Count - 1)] })
        # verified.json holds the file's identity for this version, in one
        # entry for its path
        $nvVerOf = {
            param($F)
            $id = Get-ChatqNativeIdentity $F
            if (-not $id) { return $false }
            $v = Read-ChatqJson (Join-Path $nd 'verified.json')
            (Test-ChatqNativeVerified $id $nvVec.version) -and @($v.passed | Where-Object { [string]$_.path -eq $id.path }).Count -eq 1
        }
        $exeWant = if ($e.exe) { [string]$e.exe } elseif ($g.binary) { 'env' } else { 'versioned' }
        $exeAt = Get-ChatqNativeIdentity $(if ($exeWant -eq 'stable') { $cur } else { $bin })
        $have = [ordered]@{ engine = $got.Engine; strikes = ($new -join '|'); preflight = $script:nvPreRan; asked = $script:nvAsked
            exe = $(if ($got.Engine -ne 'native') { '' } elseif ($exeAt -and $got.Exe -eq $exeAt.path) { $exeWant } else { "$($got.Exe)" })
            pending = (Test-Path -LiteralPath (Join-Path $nd 'pending.json')); pid = $(if ($e.PSObject.Properties['pid']) { $pl = Read-ChatqJson (Join-Path $nd 'pending.json'); if ($pl -and $null -ne $pl.pid) { [string]$pl.pid } else { '' } } else { '-' }); verified = (& $nvVerOf $bin); alert = ($script:nvAlerts -eq 1)
            stableVerified = $(if ($g.stable) { & $nvVerOf $cur } else { $false })
            stableMissed = $(if ($g.stable) { $cid = Get-ChatqNativeIdentity $cur; [bool]($cid -and (Test-ChatqNativeMissed $cid $nvVec.version)) } else { $false })
        }
        $want = [ordered]@{ engine = $e.engine; strikes = (@($e.strikes) -join '|'); preflight = [bool]$e.preflight; asked = [bool]$e.asked
            exe = $(if ($e.engine -ne 'native') { '' } else { $exeWant })
            pending = [bool]$e.pending; pid = $(if (-not $e.PSObject.Properties['pid']) { '-' } elseif ($null -eq $e.pid) { '' } else { [string]$e.pid }); verified = [bool]$e.verified; alert = [bool]$e.alert
            stableVerified = $(if ($g.stable) { [bool]$e.stableVerified } else { $false })
            stableMissed = $(if ($g.stable) { [bool]$e.stableMissed } else { $false })
        }
        $diff = @(foreach ($k in $want.Keys) { if ([string]$have[$k] -ne [string]$want[$k]) { "$k=$($have[$k]) not $($want[$k])" } })
        if ($script:nvAlerts -gt 1) { $diff += "$($script:nvAlerts) alerts" }
        if ($e.fuseUntouched -and $fuseAfter -cne $fuseBefore) { $diff += 'fuse.json changed' }
        if ($e.alert -and -not (Get-ChatqNativeFuse).Alerted) { $diff += 'fuse.json not marked alerted' }
        if ($diff) { $nvBad += "'$($c.name)': $($diff -join ', ') ($($got.Why))" }
        Exit-NvRoot
    }
}
finally { Exit-NvRoot }
Check "the engine decision: the $($nvN - $nvPsSaid) cases of native/vectors/launch.json that no engine word of ps decides, as launch.rs decides them" ($nvN - $nvPsSaid -ge 77 -and $nvPsSaid -eq 10 -and @($nvVec.hooks).Count -ge 20 -and -not $nvBad) "$nvN cases, $nvPsSaid said ps; $($nvBad -join '; ')"

# --- with no binary, nothing is started --------------------------------------
# the sandbox's own root, which has no bin/: no config read, no JSON read,
# no loader read, nothing written, and no start asked of the seam.
# Under run-tests.ps1 -Chatqd that root has a bin/, and a data/native from
# its preflight: both out of the way until the check is done
$nvAside = @(if ($suiteChatqd) {
        @{ At = (Join-Path $script:ChatRoot 'bin'); Aside = (Join-Path $sb 'nv-aside-bin') }
        @{ At = (Join-Path $script:ChatqData 'native'); Aside = (Join-Path $sb 'nv-aside-native') }
    })
foreach ($a in $nvAside) { Move-Item -LiteralPath $a.At -Destination $a.Aside }
$script:nvCfgReads = 0
$script:nvJsonReads = 0
$script:nvLoaderReads = 0
# each file as it is, and each folder by its name alone: a C# compile
# anywhere in the run makes and removes a folder of its own in data/tmp
# (Invoke-ChatCompile), which moves that folder's time and nothing else
$nvFiles = { @(Get-ChildItem -LiteralPath $script:ChatqData -Recurse -Force -EA SilentlyContinue | ForEach-Object { if ($_.PSIsContainer) { $_.FullName } else { "$($_.FullName)|$($_.Length)|$($_.LastWriteTimeUtc.Ticks)" } }) -join "`n" }
$nvBefore = & $nvFiles
try {
    $script:nvSpawns = 0
    $script:ChatqSpawn = { param($l) $script:nvSpawns++; $true }
    Set-Item function:Get-ChatqConfig { $script:nvCfgReads++; & $nvFnWas['Get-ChatqConfig'] }
    Set-Item function:Read-ChatqJson { $script:nvJsonReads++; & $nvFnWas['Read-ChatqJson'] @args }
    Set-Item function:Get-ChatqLoaderVersion { $script:nvLoaderReads++; & $nvFnWas['Get-ChatqLoaderVersion'] @args }
    $nvOk = Start-ChatqWatcherProcess
    $nvCfgAt = $script:nvCfgReads
    $nvJsonAt = $script:nvJsonReads
    $nvLoaderAt = $script:nvLoaderReads
    $nvAfter = & $nvFiles
}
finally { Exit-NvRoot }
Check 'with no chatqd, nothing is started, and it reads and writes nothing' ($nvOk -eq $false -and $script:nvSpawns -eq 0 -and
    $nvCfgAt -eq 0 -and $nvJsonAt -eq 0 -and $nvLoaderAt -eq 0 -and
    -not (Test-Path -LiteralPath (Join-Path $script:ChatqData 'native')) -and $nvAfter -eq $nvBefore) "started $nvOk, spawns $($script:nvSpawns), config read $nvCfgAt, json read $nvJsonAt, loader read $nvLoaderAt, changed: $(@(Compare-Object @($nvBefore -split "`n") @($nvAfter -split "`n") | ForEach-Object { "$($_.SideIndicator) $($_.InputObject)" }) -join '; ')"
foreach ($a in $nvAside) { Remove-Item -LiteralPath $a.At -Recurse -Force -EA SilentlyContinue; Move-Item -LiteralPath $a.Aside -Destination $a.At }

# --- the native launch's arguments -------------------------------------------
$nvNl = Get-ChatqWatcherLaunch 'C:\x y\loader.ps1' -Native 'C:\b\chatqd.exe'
$nvCi = [Globalization.CultureInfo]::CurrentCulture
$nvB64 = $nvNl.Args[8].Replace('-', '+').Replace('_', '/')
$nvB64 += '=' * ((4 - $nvB64.Length % 4) % 4)
$nvCj = [Text.Encoding]::UTF8.GetString([Convert]::FromBase64String($nvB64)) | ConvertFrom-Json
$nvNl2 = Get-ChatqWatcherLaunch 'C:\x y\loader.ps1' -Native 'C:\b\chatqd.exe'
Check 'the native launch: watch --root --script --ps --culture --launch-id, its culture this shell''s, base64url with no padding, a new id each time' ($nvNl.Args.Count -eq 11 -and $nvNl.Args[9] -eq '--launch-id' -and $nvNl.Args[10] -match '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' -and
    $nvNl.Args[10] -eq $nvNl.Id -and $nvNl2.Id -ne $nvNl.Id -and
    $nvNl.Exe -eq 'C:\b\chatqd.exe' -and
    ($nvNl.Args[0..6] -join '|') -eq "watch|--root|$($script:ChatRoot)|--script|C:\x y\loader.ps1|--ps|$((Get-Process -Id $PID).Path)" -and
    $nvNl.Args[7] -eq '--culture' -and $nvNl.Args[8] -notmatch '[=+/]' -and $nvCj.name -eq $nvCi.Name -and
    $nvCj.timeSep -eq $nvCi.DateTimeFormat.TimeSeparator -and $nvCj.groupSep -eq $nvCi.NumberFormat.NumberGroupSeparator) ($nvNl.Args -join ' ')

# --- every strike kind, and what the launch that meets it does ---------------
# one strike is not the fuse's three: the same launch asks once more and
# starts chatqd; a failed preflight and a start that throws start nothing
# a stand-in binary already verified, so only the strike decides
function Enter-NvFake([string]$Name) {
    $r = Enter-NvRoot $Name '1.0.0'
    $b = Join-Path $r 'chatqd-under-test.exe'
    [IO.File]::WriteAllText($b, 'not a real binary', $utf8)
    $env:CHATQ_CHATQD = $b
    Add-ChatqNativeVerified (Get-ChatqNativeIdentity $b)
    $script:nvLive = @()
    $script:nvAlive = @()
    $script:nvAlerts = 0
    $script:nvLaunches = @()
    Set-Item function:Test-ChatqNativeAlive $nvAliveFake
    $script:ChatqSpawn = { param($l) $script:nvLaunches += 'native'; $true }
}
$nvNd = { Join-Path $script:ChatqData 'native' }
try {
    Enter-NvFake 'fallback'
    Set-Item function:Send-ChatqAlert { $script:nvAlerts++; $true }
    $nvR = @()
    $nvR += Start-ChatqWatcherProcess                                      # native
    Write-NvJson (Join-Path (& $nvNd) 'pending.json') ([ordered]@{ pid = 4000000001; version = '1.0.0'; at = Get-NvAgo 60 })
    $nvR += Start-ChatqWatcherProcess                                      # no ack
    $nvAckWhys = @(Get-NvWhys)
    $nvR += Start-ChatqWatcherProcess                                      # native again
    Remove-Item -LiteralPath (Join-Path (& $nvNd) 'fuse.json')
    Write-NvJson (Join-Path (& $nvNd) 'last.json') ([ordered]@{ pid = 4000000002; version = '1.0.0'; engine = 'native'; state = 'holding'; at = Get-NvAgo 60 })
    [IO.File]::WriteAllText($script:ChatqPidPath, "4000000002`r`n", $utf8)
    $nvR += Start-ChatqWatcherProcess                                      # crash
    $nvCrashWhys = @(Get-NvWhys)
    Remove-Item -LiteralPath (Join-Path (& $nvNd) 'fuse.json'), (Join-Path (& $nvNd) 'verified.json'), $script:ChatqPidPath
    Set-Item function:Invoke-ChatqNativePreflight { param($Exe) "exit 2, said 'chatqd 9.9.9 x'" }
    $nvR += Start-ChatqWatcherProcess                                      # preflight
    $nvPreWhys = @(Get-NvWhys)
    $nvPreLog = [IO.File]::ReadAllText((Join-Path $script:ChatqLogDir 'chatqd.log'), $utf8)
    Remove-Item -LiteralPath (Join-Path (& $nvNd) 'fuse.json')
    Add-ChatqNativeVerified (Get-ChatqNativeIdentity $env:CHATQ_CHATQD)
    $script:ChatqSpawn = { param($l) throw 'the native start was refused' }
    $nvR += Start-ChatqWatcherProcess                                      # start failed
    $nvStartWhys = @(Get-NvWhys)
}
finally { Exit-NvRoot }
Check 'a launch never acked is a strike, and the same launch starts chatqd again; so does the next' (($nvLaunches[0..2] -join ',') -eq 'native,native,native' -and
    ($nvAckWhys -join ',') -eq 'no ack') "$($nvLaunches -join ','); $($nvAckWhys -join ',')"
Check 'a native watcher dead holding the lock is a strike, and the same launch starts chatqd again' ($nvLaunches[3] -eq 'native' -and ($nvCrashWhys -join ',') -eq 'crash') "$($nvLaunches -join ','); $($nvCrashWhys -join ',')"
Check 'a failed preflight is a strike, said in chatqd.log, and the launch starts nothing' ($nvR[4] -eq $false -and ($nvPreWhys -join ',') -eq 'preflight' -and
    $nvPreLog -like "*fuse strike: preflight failed: exit 2, said 'chatqd 9.9.9 x'*") "$($nvLaunches -join ','); $($nvPreWhys -join ','); returned $($nvR -join ',')"
Check 'a native start that throws is a strike, and the launch says it started nothing' ($nvR[5] -eq $false -and $nvLaunches.Count -eq 4 -and
    ($nvStartWhys -join ',') -eq 'start failed' -and ($nvR -join ',') -eq 'True,True,True,True,False,False' -and $script:nvAlerts -eq 0) "$($nvLaunches -join ','); $($nvStartWhys -join ','); returned $($nvR -join ',')"

# --- the scripts' version on disk, not this process's ------------------------
# a shell or a watcher loaded before an update keeps its old ChatVersion, and
# its launch - a watcher's restart among them - starts the new scripts on
# disk: their bin/ folder, their records, their preflight, as chatqd's
# respawn reads them (launch.rs read_loader_version)
try {
    $r = Enter-NvRoot 'update' '1.0.1'
    $script:ChatVersion = '1.0.0'
    foreach ($v in '1.0.0', '1.0.1') {
        $b = Get-ChatqNativePath $v
        $null = New-Item -ItemType Directory -Path (Split-Path $b -Parent) -Force
        [IO.File]::WriteAllText($b, "chatqd $v", $utf8)
    }
    $nvUpBin = Get-ChatqNativePath '1.0.1'
    $script:nvLive = @()
    $script:nvAlive = @()
    Set-Item function:Test-ChatqNativeAlive $nvAliveFake
    $script:nvPreAsk = @()
    Set-Item function:Invoke-ChatqNativePreflight { param($Exe, $Version) $script:nvPreAsk += "$Version|$Exe"; $null }
    Write-NvJson (Join-Path (& $nvNd) 'pending.json') ([ordered]@{ pid = 4000000005; version = '1.0.1'; at = Get-NvAgo 60 })
    $nvUp1 = Get-ChatqWatcherEngine
    $nvUpFuse = Read-ChatqJson (Join-Path (& $nvNd) 'fuse.json')
    $nvUp2 = Get-ChatqWatcherEngine
    Remove-Item -LiteralPath $script:ChatqScriptPath
    $nvUp3 = Get-ChatqWatcherEngine
}
finally { Exit-NvRoot }
Check 'a launch from a process older than the scripts on disk decides for the scripts: their bin/ folder, strikes and preflight; none readable, PowerShell' ($nvUp1.Engine -eq 'ps' -and
    [string]$nvUpFuse.version -eq '1.0.1' -and @($nvUpFuse.strikes).Count -eq 1 -and $nvUp2.Engine -eq 'native' -and $nvUp2.Exe -eq $nvUpBin -and
    $nvUp2.Version -eq '1.0.1' -and ($script:nvPreAsk -join ',') -eq "1.0.1|$nvUpBin" -and $nvUp3.Engine -eq 'ps' -and $null -eq $nvUp3.Version) "$($nvUp1.Why); fuse $($nvUpFuse | ConvertTo-Json -Compress -Depth 4); $($nvUp2.Engine) $($nvUp2.Exe) $($nvUp2.Version); preflight $($script:nvPreAsk -join ','); $($nvUp3.Engine) $($nvUp3.Why)"

# --- a relative CHATQ_CHATQD -------------------------------------------------
# against the process's folder, as launch.rs's std::path::absolute resolves
# it, never PowerShell's location, which a shell moves on its own
$nvCwdWas = [Environment]::CurrentDirectory
try {
    $r = Enter-NvRoot 'relative' '1.0.0'
    $nvCwd = Join-Path $r 'cwd'
    $nvLoc = Join-Path $r 'loc'
    foreach ($d in $nvCwd, $nvLoc) {
        $null = New-Item -ItemType Directory -Path $d -Force
        [IO.File]::WriteAllText((Join-Path $d 'chatqd-under-test.exe'), $d, $utf8)
    }
    Push-Location -LiteralPath $nvLoc
    [Environment]::CurrentDirectory = $nvCwd
    $env:CHATQ_CHATQD = 'chatqd-under-test.exe'
    Set-Item function:Invoke-ChatqNativePreflight { param($Exe, $Version) $null }
    $nvRelPath = Get-ChatqNativePath
    $nvRel = Get-ChatqWatcherEngine
    $nvRelV = Read-ChatqJson (Join-Path (& $nvNd) 'verified.json')
}
finally {
    [Environment]::CurrentDirectory = $nvCwdWas
    Pop-Location
    Exit-NvRoot
}
$nvRelWant = Join-Path $nvCwd 'chatqd-under-test.exe'
Check 'a relative CHATQ_CHATQD is the process folder''s binary, as chatqd resolves it, not the one at PowerShell''s location' ($nvRelPath -eq $nvRelWant -and
    $nvRel.Engine -eq 'native' -and $nvRel.Exe -eq $nvRelWant -and @($nvRelV.passed).Count -eq 1 -and [string]$nvRelV.passed[0].path -eq $nvRelWant) "path $nvRelPath; $($nvRel.Engine) $($nvRel.Exe) $($nvRel.Why); verified $($nvRelV | ConvertTo-Json -Compress -Depth 4)"

# --- the fuse: 3 strikes in a day, alerted once ------------------------------
# through the real Send-ChatqAlert, whose toast the sandbox's seam catches
$nvToasts = $script:Toasts.Count
try {
    Enter-NvFake 'fuse'
    Write-NvJson (Join-Path (& $nvNd) 'pending.json') ([ordered]@{ pid = 4000000003; version = '1.0.0'; at = Get-NvAgo 60 })
    $nvFr = @(Start-ChatqWatcherProcess)
    Write-NvJson (Join-Path (& $nvNd) 'last.json') ([ordered]@{ pid = 4000000004; version = '1.0.0'; engine = 'native'; state = 'holding'; at = Get-NvAgo 60 })
    [IO.File]::WriteAllText($script:ChatqPidPath, "4000000004`r`n", $utf8)
    $nvFr += Start-ChatqWatcherProcess
    $nvToasts2 = $script:Toasts.Count
    $script:ChatqSpawn = { param($l) throw 'refused' }
    $nvFr += Start-ChatqWatcherProcess
    $nvToasts3 = $script:Toasts.Count
    $nvFuse = Get-ChatqNativeFuse
    $nvEng = Get-ChatqWatcherEngine
    $script:ChatqSpawn = { param($l) $script:nvLaunches += 'native'; $true }
    $nvFr += Start-ChatqWatcherProcess
    $nvToasts4 = $script:Toasts.Count
    $nvFuseLog = [IO.File]::ReadAllText((Join-Path $script:ChatqLogDir 'chatqd.log'), $utf8)
    $nvAlertLog = try { [IO.File]::ReadAllText((Join-Path $script:ChatqLogDir 'alerts.log'), $utf8) } catch { '' }
}
finally { Exit-NvRoot }
Check 'the third strike in a day blows the fuse: nothing is started, one failed alert, said in chatqd.log, and no second alert' (($nvLaunches -join ',') -eq 'native,native' -and ($nvFr -join ',') -eq 'True,True,False,False' -and
    $nvToasts2 -eq $nvToasts -and $nvToasts3 -eq $nvToasts + 1 -and $nvToasts4 -eq $nvToasts3 -and $nvFuse.Alerted -and @($nvFuse.Strikes).Count -eq 3 -and
    $nvEng.Engine -eq 'ps' -and $nvEng.Why -like '*failed 3 times for 1.0.0' -and $nvAlertLog -like '*failed*the watcher failed 3 times*' -and
    $nvFuseLog -like '*chatqd failed 3 times for 1.0.0 and is not started again*') "$($nvLaunches -join ','); returned $($nvFr -join ','); toasts $nvToasts/$nvToasts2/$nvToasts3/$nvToasts4; alerted $($nvFuse.Alerted); $($nvEng.Why)"

# --- the launch records under launch.lock ------------------------------------
# (a) pending.json holds {id, version, at} and no pid when Start-Process runs,
# and the pid is added after, only to the record of the same id; (b) of two
# callers of Send-ChatqNativeFuseAlert on a blown fuse, one sends; (c) a strike
# waits for launch.lock, then writes
try {
    Enter-NvFake 'records'
    $script:ChatqSpawn = $null
    $script:nvOrderFile = Join-Path (& $nvNd) 'pending.json'
    $script:nvAtStart = $null
    Set-Item function:Start-Process {
        [CmdletBinding()] param($FilePath, $ArgumentList, $WindowStyle, $WorkingDirectory, [switch]$PassThru, $RedirectStandardOutput, $RedirectStandardError)
        $script:nvAtStart = Read-ChatqJson $script:nvOrderFile
        [pscustomobject]@{ Id = 4000000009 }
    }
    $nvOl = [pscustomobject]@{ Id = 'order-id-1'; Exe = 'C:\b\chatqd.exe'; Args = @('watch', '--launch-id', 'order-id-1') }
    $nvOk = Start-ChatqNativeProcess $nvOl '1.0.0'
    $nvAfter = Read-ChatqJson $script:nvOrderFile
    Add-ChatqNativePendingPid 'another-id' 5
    $nvAfterOther = Read-ChatqJson $script:nvOrderFile
    Add-ChatqNativePendingPid 'order-id-1' 4000000009
    Remove-Item function:Start-Process
    # (b)
    $script:nvAlerts = 0
    Set-Item function:Send-ChatqAlert { $script:nvAlerts++; $true }
    Write-NvJson (Join-Path (& $nvNd) 'fuse.json') ([ordered]@{ version = '1.0.0'; alerted = $false; strikes = @(1..3 | ForEach-Object { [ordered]@{ at = Get-NvAgo 60; why = 'no ack'; pid = $_ } }) })
    Send-ChatqNativeFuseAlert '1.0.0'
    Send-ChatqNativeFuseAlert '1.0.0'
    $nvOnce = $script:nvAlerts
    $nvOnceFuse = Get-ChatqNativeFuse '1.0.0'
    # (c)
    Remove-Item -LiteralPath (Join-Path (& $nvNd) 'fuse.json')
    $nvHold = Join-Path $sb 'hold-lock.ps1'
    $nvHeld = Join-Path $sb 'hold-lock.up'
    [IO.File]::WriteAllText($nvHold, 'param($Lock, $Up) $h = [IO.File]::Open($Lock, ''OpenOrCreate'', ''ReadWrite'', ''None''); [IO.File]::WriteAllText($Up, ''1''); Start-Sleep -Milliseconds 1500; $h.Dispose()', $utf8)
    $nvHolder = Start-Process -FilePath (Get-Process -Id $PID).Path -ArgumentList (ConvertTo-ChatqArgLine @('-NoProfile', '-NonInteractive', '-ExecutionPolicy', 'Bypass', '-File', $nvHold, (Join-Path (& $nvNd) 'launch.lock'), $nvHeld)) -WindowStyle Hidden -PassThru
    $nvUpBy = (Get-Date).AddSeconds(30)
    while (-not (Test-Path -LiteralPath $nvHeld) -and (Get-Date) -lt $nvUpBy) { Start-Sleep -Milliseconds 100 }
    $nvT0 = Get-Date
    Add-ChatqNativeStrike 'no ack' 1 'held' '1.0.0'
    $nvWaited = ((Get-Date) - $nvT0).TotalMilliseconds
    $nvHeldFuse = Get-ChatqNativeFuse '1.0.0'
    $null = $nvHolder.WaitForExit(10000)
}
finally {
    if (Test-Path function:Start-Process) { Remove-Item function:Start-Process }
    Exit-NvRoot
}
Check 'a native launch writes pending.json with its id and no pid before the start, and the pid after, to the same id only' ($nvOk -eq $true -and
    [string]$nvAtStart.id -ceq 'order-id-1' -and [string]$nvAtStart.version -eq '1.0.0' -and $nvAtStart.at -and -not $nvAtStart.PSObject.Properties['pid'] -and
    [string]$nvAfter.id -ceq 'order-id-1' -and $nvAfter.pid -eq 4000000009 -and $nvAfterOther.pid -eq 4000000009) "at start $($nvAtStart | ConvertTo-Json -Compress); after $($nvAfter | ConvertTo-Json -Compress); other $($nvAfterOther | ConvertTo-Json -Compress)"
Check 'two callers of the fuse alert on a blown fuse: one sends, the fuse says alerted' ($nvOnce -eq 1 -and $nvOnceFuse.Alerted) "alerts $nvOnce; alerted $($nvOnceFuse.Alerted)"
Check 'a strike waits for launch.lock held by another process, then writes' ($nvWaited -ge 500 -and @($nvHeldFuse.Strikes).Count -eq 1) "waited $nvWaited ms; strikes $(@($nvHeldFuse.Strikes).Count)"

# stage.ps1 builds and stages chatq-cli.exe too; these runs are -NoBuild, so a
# stand-in that says the version stage.ps1 asks for goes where cargo would put
# it (csc.exe is in every Windows, and builds one from either edition)
function New-NvCliStandIn([string]$Path, [string]$Version) {
    $src = "$Path.cs"
    [IO.File]::WriteAllText($src, "static class S { static void Main() { System.Console.WriteLine(`"chatq-cli $Version`"); } }")
    $null = & (Join-Path $env:SystemRoot 'Microsoft.NET\Framework64\v4.0.30319\csc.exe') -nologo -target:exe "-out:$Path" $src
    if ($LASTEXITCODE -or -not (Test-Path -LiteralPath $Path)) { throw "no stand-in chatq-cli at $Path" }
    Remove-Item -LiteralPath $src
}

# --- the real chatqd ---------------------------------------------------------
# a developer's build, never staged in a checkout's bin/: where cargo puts it
# (native/SPEC.md 3.1). With none built, or one built before Cargo.toml's
# version - a version bump not built yet - these checks say so and are
# skipped.
$nvExe = Get-RealChatqd
$nvVer = if (Test-Path -LiteralPath (Join-Path $root 'native\Cargo.toml')) { [regex]::Match([IO.File]::ReadAllText((Join-Path $root 'native\Cargo.toml')), '(?m)^version = "(\d+\.\d+\.\d+)"').Groups[1].Value }
$nvBuilt = $null
if ($script:ChatqIsWindows -and (Test-Path -LiteralPath $nvExe) -and $nvVer) {
    # the build's own version, in its answer to scripts of one no build has
    try {
        $null = Enter-NvRoot 'built' '9.9.9'
        if ((Invoke-ChatqNativePreflight $nvExe) -match "said 'chatqd (\d+\.\d+\.\d+) ") { $nvBuilt = $Matches[1] }
    }
    finally { Exit-NvRoot }
}
if (-not $script:ChatqIsWindows -or -not (Test-Path -LiteralPath $nvExe) -or -not $nvVer) {
    Write-Host "  skip  the real chatqd: no build at native\target\release or native\target\x86_64-pc-windows-msvc\release" -ForegroundColor Yellow
}
elseif ($nvBuilt -and $nvBuilt -ne $nvVer) {
    Write-Host "  skip  the real chatqd: the build at $nvExe is $nvBuilt, native/Cargo.toml $nvVer - build it again (TESTING.md, S55)" -ForegroundColor Yellow
}
else {
    # preflight through the call SPEC 4.2 names: a GUI-subsystem exe, which &
    # would neither wait for nor read
    try {
        $r = Enter-NvRoot 'preflight' $nvVer
        $nvT0 = Get-Date
        $nvPf = Invoke-ChatqNativePreflight $nvExe
        $nvPfMs = ((Get-Date) - $nvT0).TotalMilliseconds
        [IO.File]::WriteAllText($script:ChatqScriptPath, "# a fake loader`r`n`$script:ChatVersion = '9.9.9'`r`n", $utf8)
        $nvPfBad = Invoke-ChatqNativePreflight $nvExe
        $nvPfNone = Invoke-ChatqNativePreflight (Join-Path $r 'no-such-chatqd.exe')
    }
    finally { Exit-NvRoot }
    Check 'preflight runs the real chatqd version and reads its answer, within 5 s' ($null -eq $nvPf -and $nvPfMs -lt 5000) "said '$nvPf' in $nvPfMs ms"
    Check 'preflight fails on scripts of another version (exit 2), and on a binary that will not start' ($nvPfBad -like "exit 2, said 'chatqd $nvVer x86_64-pc-windows-msvc: the scripts are 9.9.9'" -and
        $nvPfNone -like 'did not start: *') "'$nvPfBad'; '$nvPfNone'"

    # native/stage.ps1 -NoBuild: this build put where its cargo build puts
    # one, in a throwaway target folder; never a cargo build here
    try {
        $r = Enter-NvRoot 'stage' $nvVer
        $nvStT = Join-Path $r 'target'
        $nvStSrc = [IO.Path]::Combine($nvStT, 'x86_64-pc-windows-msvc', 'release', 'chatqd.exe')
        $null = New-Item -ItemType Directory -Path (Split-Path $nvStSrc -Parent) -Force
        Copy-Item -LiteralPath $nvExe -Destination $nvStSrc
        $nvStCli = Join-Path (Split-Path $nvStSrc -Parent) 'chatq-cli.exe'
        New-NvCliStandIn $nvStCli $nvVer
        $nvStPs = (Get-Process -Id $PID).Path
        $nvStScript = Join-Path $root 'native\stage.ps1'
        # its refusals are on stderr, which Stop would make this run's error
        $nvStRun = { param([string[]]$More) $ErrorActionPreference = 'Continue'; $o = @(& $nvStPs -NoProfile -NonInteractive -ExecutionPolicy Bypass -File $nvStScript -NoBuild -Root $nvStRoot -TargetDir $nvStT @More 2>&1 | ForEach-Object { "$_" }); [pscustomobject]@{ Code = $LASTEXITCODE; Out = $o -join ' | ' } }
        $nvStRoot = $r
        $nvSt0 = & $nvStRun @()
        $nvSt0Bin = Test-Path -LiteralPath (Join-Path $r 'bin')
        $nvSt1 = & $nvStRun @('-NoOverlay')
        $nvStTo = [IO.Path]::Combine($r, 'bin', $nvVer, 'x86_64-pc-windows-msvc', 'chatqd.exe')
        $nvStLen = if (Test-Path -LiteralPath $nvStTo) { (Get-Item -LiteralPath $nvStTo).Length } else { -1 }
        $nvStCur = [IO.Path]::Combine($r, 'bin', 'current', 'x86_64-pc-windows-msvc', 'chatqd.exe')
        $nvStOld = Join-Path (Split-Path $nvStCur -Parent) 'chatqd.old-1.exe'
        $nvStCurLen = if (Test-Path -LiteralPath $nvStCur) { (Get-Item -LiteralPath $nvStCur).Length } else { -1 }
        $nvStCliGot = @(foreach ($d in (Split-Path $nvStTo -Parent), (Split-Path $nvStCur -Parent)) {
                $x = Join-Path $d 'chatq-cli.exe'
                if ((Test-Path -LiteralPath $x) -and (Get-FileHash -LiteralPath $x).Hash -eq (Get-FileHash -LiteralPath $nvStCli).Hash) { $x } }).Count
        # one of another version, or none, stops it before anything is copied
        Remove-Item -LiteralPath (Join-Path $r 'bin') -Recurse -Force
        New-NvCliStandIn $nvStCli '0.0.1'
        $nvStC1 = & $nvStRun @('-NoOverlay')
        Remove-Item -LiteralPath $nvStCli
        $nvStC2 = & $nvStRun @('-NoOverlay')
        $nvStCBin = Test-Path -LiteralPath (Join-Path $r 'bin')
        New-NvCliStandIn $nvStCli $nvVer
        $null = & $nvStRun @('-NoOverlay')
        # a root that ends in a backslash reaches chatqd whole
        $nvStRoot = $r + '\'
        $nvSt2 = & $nvStRun @('-NoOverlay')
        $nvStRoot = $r
        # a stale copy is replaced; one held open is refused and left as it was
        [IO.File]::WriteAllText($nvStTo, 'stale', $utf8)
        $nvSt4 = & $nvStRun @('-NoOverlay')
        $nvSt4Len = (Get-Item -LiteralPath $nvStTo).Length
        [IO.File]::WriteAllText($nvStTo, 'stale', $utf8)
        $nvStHold = [IO.File]::Open($nvStTo, 'Open', 'Read', 'Read')
        try { $nvSt5 = & $nvStRun @('-NoOverlay') }
        finally { $nvStHold.Dispose() }
        $nvSt5Len = (Get-Item -LiteralPath $nvStTo).Length
        # a stale stable copy held as a running exe holds it - open, with
        # delete shared - is renamed aside and the build copied in its place;
        # the next run deletes the copy set aside once it is let go
        [IO.File]::WriteAllText($nvStCur, 'stale', $utf8)
        $nvStHold = [IO.File]::Open($nvStCur, 'Open', 'Read', 'Read, Delete')
        try {
            $nvSt7 = & $nvStRun @('-NoOverlay')
            $nvSt7Old = (Test-Path -LiteralPath $nvStOld) -and (Get-Item -LiteralPath $nvStOld).Length -eq 5
        }
        finally { $nvStHold.Dispose() }
        $nvSt7Len = (Get-Item -LiteralPath $nvStCur).Length
        $nvSt8 = & $nvStRun @('-NoOverlay')
        $nvSt8Old = Test-Path -LiteralPath $nvStOld
        # one held so it cannot be renamed is refused, and bin/<v> is left
        [IO.File]::WriteAllText($nvStCur, 'stale', $utf8)
        [IO.File]::WriteAllText($nvStTo, 'stale', $utf8)
        $nvStHold = [IO.File]::Open($nvStCur, 'Open', 'Read', 'Read')
        try { $nvSt9 = & $nvStRun @('-NoOverlay') }
        finally { $nvStHold.Dispose() }
        $nvSt9Len = (Get-Item -LiteralPath $nvStCur).Length
        $nvSt9To = (Get-Item -LiteralPath $nvStTo).Length
        $nvSt9Old = Test-Path -LiteralPath $nvStOld
        $null = & $nvStRun @('-NoOverlay')
        # the same stable copy is already staged while a stale bin/<v> is
        # replaced
        [IO.File]::WriteAllText($nvStTo, 'stale', $utf8)
        $nvSt10 = & $nvStRun @('-NoOverlay')
        $nvSt10To = (Get-Item -LiteralPath $nvStTo).Length
        # a copy set aside that still runs - held, delete not shared - is
        # left by the sweep, and the next stale copy goes aside beside it
        $nvStOld2 = Join-Path (Split-Path $nvStCur -Parent) 'chatqd.old-2.exe'
        [IO.File]::WriteAllText($nvStOld, 'held', $utf8)
        [IO.File]::WriteAllText($nvStCur, 'stale', $utf8)
        $nvStHold = [IO.File]::Open($nvStOld, 'Open', 'Read', 'Read')
        try { $nvSt11 = & $nvStRun @('-NoOverlay') }
        finally { $nvStHold.Dispose() }
        $nvSt11Old = (Test-Path -LiteralPath $nvStOld) -and (Test-Path -LiteralPath $nvStOld2)
        $nvSt11Len = (Get-Item -LiteralPath $nvStCur).Length
        $null = & $nvStRun @('-NoOverlay')
        $nvSt11Gone = -not (Test-Path -LiteralPath $nvStOld) -and -not (Test-Path -LiteralPath $nvStOld2)
        # a copy into the stable path cut short - a full disk, played by a
        # Copy-Item that leaves part of a file and throws - removes the part
        # and puts the old copy back, bin/<v> not yet touched
        [IO.File]::WriteAllText($nvStCur, 'stale', $utf8)
        [IO.File]::WriteAllText($nvStTo, 'stale', $utf8)
        $nvStQ = { param([string]$S) "'" + $S.Replace("'", "''") + "'" }
        $nvStCmd = 'function Copy-Item { param([string]$LiteralPath, [string]$Destination, [switch]$Force) if ($Destination -like ''*\current\*'') { [IO.File]::WriteAllText($Destination, ''part''); throw ''the disk is full'' }; Microsoft.PowerShell.Management\Copy-Item -LiteralPath $LiteralPath -Destination $Destination -Force:$Force }; & ' +
            (& $nvStQ $nvStScript) + ' -NoBuild -NoOverlay -Root ' + (& $nvStQ $nvStRoot) + ' -TargetDir ' + (& $nvStQ $nvStT)
        $nvSt12 = & { $ErrorActionPreference = 'Continue'; $o = @(& $nvStPs -NoProfile -NonInteractive -ExecutionPolicy Bypass -Command $nvStCmd 2>&1 | ForEach-Object { "$_" }); [pscustomobject]@{ Code = $LASTEXITCODE; Out = $o -join ' | ' } }
        $nvSt12Cur = [IO.File]::ReadAllText($nvStCur)
        $nvSt12To = (Get-Item -LiteralPath $nvStTo).Length
        $nvSt12Old = Test-Path -LiteralPath $nvStOld
        $null = & $nvStRun @('-NoOverlay')
        # a panel that does not say chatq-overlay <v> is refused
        $nvStPanel = Join-Path (Split-Path $nvStSrc -Parent) 'chatq-overlay.exe'
        Copy-Item -LiteralPath $nvExe -Destination $nvStPanel
        $nvSt6 = & $nvStRun @()
        [IO.File]::WriteAllText($script:ChatqScriptPath, "# a fake loader`r`n`$script:ChatVersion = '9.9.9'`r`n", $utf8)
        $nvSt3 = & $nvStRun @('-NoOverlay')
        $nvSt3Bin = Test-Path -LiteralPath (Join-Path $r 'bin\9.9.9')
    }
    finally { Exit-NvRoot }
    Check 'native/stage.ps1 -NoBuild copies the build into bin/<version>/x86_64-pc-windows-msvc/, then says already staged' ($nvSt1.Code -eq 0 -and
        $nvStLen -eq (Get-Item -LiteralPath $nvExe).Length -and $nvSt1.Out -like "*staged chatqd $nvVer at *" -and
        $nvSt2.Code -eq 0 -and $nvSt2.Out -like '*already staged:*chatqd.exe*' -and $nvSt2.Out -like "*chatqd $nvVer was already staged*") "exit $($nvSt1.Code), size ${nvStLen}:$($nvSt1.Out); again with root\ exit $($nvSt2.Code): $($nvSt2.Out)"
    Check 'native/stage.ps1 stages chatq-cli.exe in bin/<version> and bin/current, and copies nothing with one of another version or none' (
        $nvStCliGot -eq 2 -and $nvStC1.Code -ne 0 -and $nvStC1.Out -like "*is not chatq-cli $nvVer*" -and
        $nvStC2.Code -ne 0 -and $nvStC2.Out -like '*no build at*chatq-cli.exe*' -and -not $nvStCBin) "$nvStCliGot of 2; other: exit $($nvStC1.Code), $($nvStC1.Out); none: exit $($nvStC2.Code), $($nvStC2.Out); bin $nvStCBin"
    Check 'native/stage.ps1 copies chatqd to the stable bin/current/x86_64-pc-windows-msvc/ too, then says it is already staged' ($nvStCurLen -eq (Get-Item -LiteralPath $nvExe).Length -and
        $nvSt1.Out -like '*staged *\bin\current\x86_64-pc-windows-msvc\chatqd.exe*' -and $nvSt2.Out -like '*already staged: *\bin\current\x86_64-pc-windows-msvc\chatqd.exe*') "size $nvStCurLen; $($nvSt1.Out); $($nvSt2.Out)"
    Check 'native/stage.ps1 renames a stale stable copy that runs aside, copies the build, and deletes the old one on the next run' ($nvSt7.Code -eq 0 -and $nvSt7Old -and
        $nvSt7Len -eq (Get-Item -LiteralPath $nvExe).Length -and $nvSt7.Out -like '*set aside *chatqd.old-1.exe*' -and $nvSt8.Code -eq 0 -and -not $nvSt8Old -and
        $nvSt8.Out -like '*removed *chatqd.old-1.exe*') "aside: exit $($nvSt7.Code), old $nvSt7Old, size $nvSt7Len, $($nvSt7.Out); next: exit $($nvSt8.Code), old $nvSt8Old, $($nvSt8.Out)"
    Check 'native/stage.ps1 refuses a stable copy it cannot rename, and copies nothing' ($nvSt9.Code -ne 0 -and $nvSt9.Out -like '*cannot be renamed aside*nothing was copied*' -and
        $nvSt9Len -eq 5 -and $nvSt9To -eq 5 -and -not $nvSt9Old) "exit $($nvSt9.Code), stable $nvSt9Len, bin/<v> $nvSt9To, old $nvSt9Old, $($nvSt9.Out)"
    Check 'native/stage.ps1 says an identical stable copy is already staged and still replaces a stale bin/<version>' ($nvSt10.Code -eq 0 -and
        $nvSt10.Out -like '*already staged: *\bin\current\x86_64-pc-windows-msvc\chatqd.exe*' -and $nvSt10To -eq (Get-Item -LiteralPath $nvExe).Length -and
        $nvSt10.Out -like "*staged chatqd $nvVer at *") "exit $($nvSt10.Code), bin/<v> $nvSt10To, $($nvSt10.Out)"
    Check 'native/stage.ps1 leaves a set-aside copy still held, sets the next aside beside it, and deletes both once let go' ($nvSt11.Code -eq 0 -and $nvSt11Old -and
        $nvSt11Len -eq (Get-Item -LiteralPath $nvExe).Length -and $nvSt11.Out -like '*set aside *chatqd.old-2.exe*' -and $nvSt11Gone) "exit $($nvSt11.Code), both $nvSt11Old, size $nvSt11Len, gone $nvSt11Gone, $($nvSt11.Out)"
    Check 'native/stage.ps1 puts the old stable copy back when the copy over it fails, and leaves bin/<version> untouched' ($nvSt12.Code -ne 0 -and
        $nvSt12.Out -like '*the disk is full*' -and $nvSt12Cur -eq 'stale' -and $nvSt12To -eq 5 -and -not $nvSt12Old) "exit $($nvSt12.Code), stable '$nvSt12Cur', bin/<v> $nvSt12To, old $nvSt12Old, $($nvSt12.Out)"
    Check 'native/stage.ps1 replaces a stale copy, refuses one held open and leaves it, and refuses a panel of another version' ($nvSt4.Code -eq 0 -and
        $nvSt4Len -eq (Get-Item -LiteralPath $nvExe).Length -and $nvSt5.Code -ne 0 -and $nvSt5.Out -like '*cannot be replaced*nothing was copied*' -and
        $nvSt5Len -eq 5 -and $nvSt6.Code -ne 0 -and $nvSt6.Out -like "*is not chatq-overlay $nvVer*") "stale: exit $($nvSt4.Code), size $nvSt4Len; held: exit $($nvSt5.Code), size $nvSt5Len, $($nvSt5.Out); panel: exit $($nvSt6.Code), $($nvSt6.Out)"
    Check 'native/stage.ps1 copies nothing for a loader of another version, or with no panel built' ($nvSt3.Code -ne 0 -and -not $nvSt3Bin -and
        $nvSt3.Out -like '*is not chatqd 9.9.9*' -and $nvSt0.Code -ne 0 -and -not $nvSt0Bin -and $nvSt0.Out -like '*no build at*chatq-overlay.exe*') "9.9.9: exit $($nvSt3.Code), bin $nvSt3Bin, $($nvSt3.Out); no panel: exit $($nvSt0.Code), bin $nvSt0Bin, $($nvSt0.Out)"

    # a real launch: chatqd takes the lock in the throwaway root, finds the
    # queue empty, acks and leaves. Its spawn seam stands in for any watcher
    # it would start after.
    try {
        $r = Enter-NvRoot 'live' $nvVer
        $nvCap = Join-Path $r 'capture'
        $nvSeams = Join-Path $r 'seams.json'
        Write-NvJson $nvSeams ([ordered]@{ spawn = $true; capture = $nvCap })
        $env:CHATQ_NATIVE_SEAMS = $nvSeams
        $env:CHATQ_CHATQD = $nvExe
        $script:ChatqSpawn = $null
        $nvNd2 = Join-Path $script:ChatqData 'native'
        $nvLast = Join-Path $nvNd2 'last.json'
        $nvWl = Join-Path $script:ChatqLogDir 'watcher.log'
        $nvEng = Get-ChatqWatcherEngine
        $nvOk = $nvEng.Engine -eq 'native' -and (Start-ChatqWatcherProcess)
        $nvDone = Wait-Nv { (Test-Path -LiteralPath $nvWl) -and ((Read-NvShared $nvWl) -like '* stopped*') -and -not (Test-ChatqLockHeld $script:ChatqLockPath) }
        $nvL = Read-ChatqJson $nvLast
        $nvV1 = Read-ChatqJson (Join-Path $nvNd2 'verified.json')
        $nvLines = if (Test-Path -LiteralPath $nvWl) { @((Read-NvShared $nvWl) -split '\r?\n' | Where-Object { $_ }) } else { @() }
        $nvPend1 = Test-Path -LiteralPath (Join-Path $nvNd2 'pending.json')
        $nvFuse1 = Test-Path -LiteralPath (Join-Path $nvNd2 'fuse.json')
        $nvCap1 = Test-Path -LiteralPath (Join-Path $nvCap 'spawn-1.json')

        # then a restart: chatqd hands over, and its own decision finds the
        # pass PowerShell cached, and starts the same arguments PowerShell did
        [IO.File]::WriteAllText((Join-Path $script:ChatqData 'restart'), '', $utf8)
        $nvV1raw = [IO.File]::ReadAllText((Join-Path $nvNd2 'verified.json'))
        $nvOk2 = Start-ChatqWatcherProcess
        $nvDone2 = Wait-Nv { (Test-Path -LiteralPath (Join-Path $nvCap 'spawn-1.json')) -and -not (Test-ChatqLockHeld $script:ChatqLockPath) }
        Start-Sleep -Milliseconds 300
        $nvSp = try { [IO.File]::ReadAllText((Join-Path $nvCap 'spawn-1.json')) | ConvertFrom-Json } catch { $null }
        $nvV2raw = [IO.File]::ReadAllText((Join-Path $nvNd2 'verified.json'))
        $nvV2 = $nvV2raw | ConvertFrom-Json
        $nvWant = Get-ChatqWatcherLaunch $script:ChatqScriptPath -Native $nvEng.Exe
        $nvL2 = Read-ChatqJson $nvLast
        $nvPend2 = Test-Path -LiteralPath (Join-Path $nvNd2 'pending.json')
        $nvFuse2 = Test-Path -LiteralPath (Join-Path $nvNd2 'fuse.json')
    }
    finally { Exit-NvRoot }
    Check 'a real native launch: chatqd holds the lock, acks, finds the queue empty and leaves; no strike' ($nvOk -and $nvDone -and
        $nvL.state -eq 'empty' -and $nvL.engine -eq 'native' -and [string]$nvL.version -eq $nvVer -and -not $nvPend1 -and -not $nvFuse1 -and -not $nvCap1 -and
        @($nvV1.passed).Count -eq 1 -and @($nvLines | Where-Object { $_ -like "* started ($nvVer)" }).Count -eq 1 -and
        @($nvLines | Where-Object { $_ -like '*  queue empty' }).Count -eq 1) "started $nvOk, done $nvDone, last $($nvL | ConvertTo-Json -Compress), pending $nvPend1, fuse $nvFuse1; $($nvLines -join ' | ')"
    Check 'its respawn decides as PowerShell does: the pass PowerShell cached, the same arguments, no preflight again' ($nvOk2 -and $nvDone2 -and
        $nvSp.engine -eq 'native' -and $nvSp.exe -eq $nvEng.Exe -and (@($nvSp.args)[0..8] -join '|') -eq (@($nvWant.Args)[0..8] -join '|') -and @($nvSp.args).Count -eq 11 -and $nvSp.args[9] -eq '--launch-id' -and $nvSp.args[10] -match '^[0-9a-f-]{36}$' -and
        $nvL2.state -eq 'handed-over' -and @($nvV2.passed).Count -eq 1 -and $nvV2raw -ceq $nvV1raw -and -not $nvPend2 -and -not $nvFuse2) "started $nvOk2, done $nvDone2, spawn $($nvSp | ConvertTo-Json -Compress -Depth 4); verified $nvV2raw"

    # the contracts no vector file can hold - DPAPI, this PC's own zone -
    # asked of this build (native/SPEC.md 6.1)
    # live.ps1 seals its DPAPI cases as a key was sealed; the script's own
    # sealing went with the PowerShell watcher, Unprotect-ChatqSecret stays
    function Protect-ChatqSecret([string]$Plain) { @{ value = (ConvertFrom-SecureString (ConvertTo-SecureString $Plain -AsPlainText -Force)); protected = $true } }
    . (Join-Path $here 'vectors\live.ps1')
    foreach ($nvLc in @(Invoke-NvLiveChecks $nvExe)) { Check "the real chatqd, live: $($nvLc.name)" ([bool]$nvLc.ok) $nvLc.detail }
}

# --- the panel's stable copy, for the token saver's hook (docs/maintenance-spec.md 4.6) ----------
# native/stage.ps1 -NoBuild puts chatq-overlay.exe in bin/current/ as it does chatqd.exe, the same file
# under both names (native/overlay/src/main.rs). The debug build cargo leaves in native/overlay/target/debug
# stands in for a release's, in a throwaway target folder; with it missing, not of the loader's version,
# or from before the panel was the watcher too (its description then another), the checks are skipped
$nvPnVer = if (Test-Path -LiteralPath (Join-Path $root 'native\Cargo.toml')) { [regex]::Match([IO.File]::ReadAllText((Join-Path $root 'native\Cargo.toml')), '(?m)^version = "(\d+\.\d+\.\d+)"').Groups[1].Value }
$nvPnOv = Join-Path $root 'native\overlay\target\debug\chatq-overlay.exe'
$nvPnSaid = if ($script:ChatqIsWindows -and (Test-Path -LiteralPath $nvPnOv)) { (& $nvPnOv --version 2>&1 | Out-String).Trim() }
if (-not $script:ChatqIsWindows -or -not $nvPnVer -or $nvPnSaid -cne "chatq-overlay $nvPnVer" -or (Get-Item -LiteralPath $nvPnOv).VersionInfo.FileDescription -cne 'chatq') {
    Write-Host "  skip  the panel's stable copy: no debug build of chatq-overlay $nvPnVer, watcher and all, beside the sources" -ForegroundColor Yellow
}
else {
    $nvPnBase = Join-Path $sb 'stage-panel'
    $nvPnRoot = Join-Path $nvPnBase 'root'
    $nvPnT = Join-Path $nvPnBase 'target'
    $nvPnOut = [IO.Path]::Combine($nvPnT, 'x86_64-pc-windows-msvc', 'release')
    $null = New-Item -ItemType Directory -Path $nvPnRoot, $nvPnOut -Force
    [IO.File]::WriteAllText((Join-Path $nvPnRoot 'Chat-Session-Agent-Mk5.ps1'), "`$script:ChatVersion = '$nvPnVer'`r`n")
    # what an earlier -NoOverlay build would leave at chatqd's name: cargo's
    # own chatqd, hard linked there
    $nvPnOwn = Join-Path $nvPnOut 'chatqd-cargo.exe'
    [IO.File]::WriteAllText($nvPnOwn, 'stale', $utf8)
    $null = New-Item -ItemType HardLink -Path (Join-Path $nvPnOut 'chatqd.exe') -Value $nvPnOwn
    Copy-Item -LiteralPath $nvPnOv -Destination (Join-Path $nvPnOut 'chatq-overlay.exe')
    [IO.File]::WriteAllText((Join-Path $nvPnOut 'THIRD-PARTY-NOTICES.html'), 'notices')
    New-NvCliStandIn (Join-Path $nvPnOut 'chatq-cli.exe') $nvPnVer
    $nvPnPs = (Get-Process -Id $PID).Path
    $nvPnStage = Join-Path $root 'native\stage.ps1'
    $nvPnRun = { param([string[]]$More) $ErrorActionPreference = 'Continue'; $o = @(& $nvPnPs -NoProfile -NonInteractive -ExecutionPolicy Bypass -File $nvPnStage -NoBuild -Root $nvPnRoot -TargetDir $nvPnT @More 2>&1 | ForEach-Object { "$_" }); [pscustomobject]@{ Code = $LASTEXITCODE; Out = $o -join ' | ' } }
    $nvPnCur = [IO.Path]::Combine($nvPnRoot, 'bin', 'current', 'x86_64-pc-windows-msvc')
    $nvPnLen = (Get-Item -LiteralPath $nvPnOv).Length
    $nvPn1 = & $nvPnRun @()
    if ($nvPn1.Code -ne 0) { Write-Host "  skip  the panel's stable copy: the debug builds were refused ($($nvPn1.Out))" -ForegroundColor Yellow }
    else {
        $nvPn1Has = (Test-Path -LiteralPath (Join-Path $nvPnCur 'chatq-overlay.exe')) -and (Get-Item -LiteralPath (Join-Path $nvPnCur 'chatq-overlay.exe')).Length -eq $nvPnLen -and
        (Test-Path -LiteralPath ([IO.Path]::Combine($nvPnRoot, 'bin', $nvPnVer, 'x86_64-pc-windows-msvc', 'chatq-overlay.exe')))
        $nvPnWant = (Get-FileHash -LiteralPath $nvPnOv).Hash
        $nvPnBoth = @(foreach ($d in $nvPnCur, [IO.Path]::Combine($nvPnRoot, 'bin', $nvPnVer, 'x86_64-pc-windows-msvc')) {
                foreach ($n in 'chatqd.exe', 'chatq-overlay.exe') { $x = Join-Path $d $n; if ((Test-Path -LiteralPath $x) -and (Get-FileHash -LiteralPath $x).Hash -eq $nvPnWant) { $x } }
            }).Count
        $nvPn2 = & $nvPnRun @()
        $nvPnNo = & $nvPnRun @('-NoOverlay')
        # a stale panel copy that runs (open, delete shared) is renamed aside and replaced; the next run deletes the aside
        [IO.File]::WriteAllText((Join-Path $nvPnCur 'chatq-overlay.exe'), 'stale', $utf8)
        $nvPnHold = [IO.File]::Open((Join-Path $nvPnCur 'chatq-overlay.exe'), 'Open', 'Read', 'Read, Delete')
        try {
            $nvPn3 = & $nvPnRun @()
            $nvPn3Old = (Test-Path -LiteralPath (Join-Path $nvPnCur 'chatq-overlay.old-1.exe')) -and (Get-Item -LiteralPath (Join-Path $nvPnCur 'chatq-overlay.old-1.exe')).Length -eq 5
        }
        finally { $nvPnHold.Dispose() }
        $nvPn3Len = (Get-Item -LiteralPath (Join-Path $nvPnCur 'chatq-overlay.exe')).Length
        $nvPn4 = & $nvPnRun @()
        $nvPn4Old = Test-Path -LiteralPath (Join-Path $nvPnCur 'chatq-overlay.old-1.exe')
        # both stale and the panel's held so it cannot be renamed: refused, chatqd's rename put back, nothing copied
        [IO.File]::WriteAllText((Join-Path $nvPnCur 'chatqd.exe'), 'stale', $utf8)
        [IO.File]::WriteAllText((Join-Path $nvPnCur 'chatq-overlay.exe'), 'stale', $utf8)
        $nvPnHold = [IO.File]::Open((Join-Path $nvPnCur 'chatq-overlay.exe'), 'Open', 'Read', 'Read')
        try { $nvPn5 = & $nvPnRun @() }
        finally { $nvPnHold.Dispose() }
        $nvPn5Qd = (Get-Item -LiteralPath (Join-Path $nvPnCur 'chatqd.exe')).Length
        $nvPn5QdOld = Test-Path -LiteralPath (Join-Path $nvPnCur 'chatqd.old-1.exe')
        $nvPn5Ov = (Get-Item -LiteralPath (Join-Path $nvPnCur 'chatq-overlay.exe')).Length
        $nvPn6 = & $nvPnRun @()
        Check 'native/stage.ps1 stages the panel''s build under both names, chatqd.exe byte for byte chatq-overlay.exe, in bin/<version> and bin/current' ($nvPnBoth -eq 4) "$nvPnBoth of 4: $($nvPn1.Out)"
        Check 'native/stage.ps1 leaves the file chatqd.exe was hard linked to as it was' ((Get-Item -LiteralPath $nvPnOwn).Length -eq 5) "$((Get-Item -LiteralPath $nvPnOwn).Length) bytes"
        Check 'native/stage.ps1 copies chatq-overlay to the stable bin/current/x86_64-pc-windows-msvc/ too, says it is already staged, and -NoOverlay leaves the panel out' ($nvPn1.Out -like '*staged *\bin\current\x86_64-pc-windows-msvc\chatq-overlay.exe*' -and $nvPn1Has -and
            $nvPn2.Code -eq 0 -and $nvPn2.Out -like '*already staged: *\bin\current\x86_64-pc-windows-msvc\chatq-overlay.exe*' -and $nvPn2.Out -like "*chatq-overlay $nvPnVer was already staged*" -and
            $nvPnNo.Code -eq 0 -and $nvPnNo.Out -notlike '*chatq-overlay*') "first: $($nvPn1.Out); again: $($nvPn2.Out); -NoOverlay: $($nvPnNo.Out)"
        Check 'native/stage.ps1 renames a stale stable panel that runs aside, copies the build, and deletes the old one on the next run' ($nvPn3.Code -eq 0 -and $nvPn3Old -and $nvPn3Len -eq $nvPnLen -and
            $nvPn3.Out -like '*set aside *chatq-overlay.old-1.exe*' -and $nvPn4.Code -eq 0 -and -not $nvPn4Old -and $nvPn4.Out -like '*removed *chatq-overlay.old-1.exe*') "aside: $($nvPn3.Out); next: $($nvPn4.Out)"
        Check 'native/stage.ps1 refuses a stable panel it cannot rename, puts chatqd''s rename back, copies nothing, and the next run mends both' ($nvPn5.Code -ne 0 -and
            $nvPn5.Out -like '*cannot be renamed aside*nothing was copied*' -and $nvPn5Qd -eq 5 -and -not $nvPn5QdOld -and $nvPn5Ov -eq 5 -and $nvPn6.Code -eq 0 -and
            (Get-Item -LiteralPath (Join-Path $nvPnCur 'chatq-overlay.exe')).Length -eq $nvPnLen) "refused: exit $($nvPn5.Code), $($nvPn5.Out); mended: $($nvPn6.Out)"
    }
}

# --- the loader's stub for a watcher of before the update --------------------
# A PowerShell watcher from before restarts itself onto these scripts and
# calls Invoke-ChatqWatchLoop by name. A child loads a copy of the loader and
# src/ with CHATQ_WATCHER set, a stand-in counting the starts in place of
# Start-ChatqWatcherProcess: no process of a watcher is made
$nvStub = Join-Path $sb 'stub-loader'
if (Test-Path -LiteralPath $nvStub) { Remove-Item -LiteralPath $nvStub -Recurse -Force }
$null = New-Item -ItemType Directory -Path (Join-Path $nvStub 'src'), (Join-Path $nvStub 'data') -Force
Copy-Item -LiteralPath (Join-Path $root 'Chat-Session-Agent-Mk5.ps1') -Destination $nvStub
Copy-Item -Path (Join-Path $root 'src\*.ps1') -Destination (Join-Path $nvStub 'src')
$nvStubRun = Join-Path $nvStub 'old-watcher.ps1'
[IO.File]::WriteAllText($nvStubRun, (@(
            '$ErrorActionPreference = ''Stop'''
            '$env:CHATQ_WATCHER = ''1'''
            '. (Join-Path $PSScriptRoot ''Chat-Session-Agent-Mk5.ps1'')'
            '$script:starts = 0'
            'function Start-ChatqWatcherProcess { $script:starts++; $true }'
            'Invoke-ChatqWatchLoop'
            '$free = $script:starts'
            '$h = [IO.File]::Open($script:ChatqLockPath, ''OpenOrCreate'', ''ReadWrite'', ''None'')'
            'try { Invoke-ChatqWatchLoop } finally { $h.Dispose() }'
            '"free $free held $($script:starts - $free) lock $($script:ChatqLockPath)"'
        ) -join "`r`n"), $utf8)
$nvStubSaid = & { $ErrorActionPreference = 'Continue'; @(& (Get-Process -Id $PID).Path -NoProfile -NonInteractive -ExecutionPolicy Bypass -File $nvStubRun 2>&1 | ForEach-Object { "$_" }) -join ' | ' }
Check 'the loader''s stub for an old watcher: chatqd is asked to start once when data/watcher.lock is free, and not at all while it is held' ($nvStubSaid -ceq
    "free 1 held 0 lock $([IO.Path]::Combine($nvStub, 'data', 'watcher.lock'))") $nvStubSaid

# --- the contract vectors (native/SPEC.md 6.1) ---------------------------------
Section 'native contract vectors'
# Every native/vectors/*.json made again by this PowerShell, from the
# functions it pins, and compared with the file: tests/vectors.ps1, in a
# process of its own, as its clock, zone and culture stand-ins must not
# outlive it. The Rust runners check chatq-core against the same files.
# Four shards at once, -Shard i/4, each in a sandbox of its own: one
# process took 14 minutes under 5.1. Their reports are put back together.
$nvShards = 4
$nvNoIn = Join-Path $sb 'vectors-in.txt'
[IO.File]::WriteAllText($nvNoIn, '')
$nvVecProcs = foreach ($i in 0..($nvShards - 1)) {
    $nvArgs = '-NoProfile -NonInteractive -ExecutionPolicy Bypass -File "{0}" -Shard {1}/{2} -Report "{3}"' -f (Join-Path $here 'vectors.ps1'), $i, $nvShards, (Join-Path $sb "vectors-report-$i.json")
    Start-Process -FilePath (Get-Process -Id $PID).Path -ArgumentList $nvArgs -NoNewWindow -PassThru -RedirectStandardInput $nvNoIn `
        -RedirectStandardOutput (Join-Path $sb "vectors-out-$i.txt") -RedirectStandardError (Join-Path $sb "vectors-err-$i.txt")
}
foreach ($p in $nvVecProcs) { if (-not $p.WaitForExit(2700000)) { $null = & taskkill.exe /PID $p.Id /T /F 2>&1 } }
$nvVecOut = foreach ($i in 0..($nvShards - 1)) { foreach ($k in 'out', 'err') { Read-TestFile (Join-Path $sb "vectors-$k-$i.txt") } }
$nvVecReps = @(foreach ($i in 0..($nvShards - 1)) { Read-ChatqJson (Join-Path $sb "vectors-report-$i.json") })
$nvVecRep = if ($nvVecReps.Count -eq $nvShards -and -not @($nvVecReps | Where-Object { $null -eq $_ }).Count) {
    [pscustomobject]@{ edition = $nvVecReps[0].edition; files = @($nvVecReps | ForEach-Object { @($_.files) }) }
}
if (-not $nvVecRep -or -not @($nvVecRep.files).Count) { Check 'tests/vectors.ps1 makes the vectors and says how they compare' $false (@($nvVecOut) -join ' | ') }
foreach ($nvVf in @($nvVecRep.files)) {
    Check "vector $($nvVf.name).json: its $($nvVf.cases) cases, as $($nvVecRep.edition) PowerShell answers them" ([bool]$nvVf.ok) (@($nvVf.problems) -join '; ')
}
