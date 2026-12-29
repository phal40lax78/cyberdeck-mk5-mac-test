# tests/sections/show-fresh.ps1: dot-sourced by tests/run-tests.ps1 in its turn,
# never on its own - it uses what the runner and the sections before it set.
#
# What is left here of Show it: the session registry and the print-mode test
# the PowerShell side still uses, and the chip's rest in the config. Showing a
# chat fresh is the Rust host's.

Section 'show fresh'
# live processes in a Claude home of their own: the registry alone lives there
$projS = Join-Path (Join-Path $sb 'work') 'projS'
$idS = '5f5f5f5f-5f5f-4f5f-8f5f-5f5f5f5f5f5f'
$sfHome = Join-Path $sb 'claude-sf'
$sfSess = Join-Path $sfHome 'sessions'
$null = New-Item -ItemType Directory -Path $sfSess -Force
$script:ChatqAliveSeam = { param($e) $true }
$sfStart = [DateTimeOffset]::UtcNow.AddMinutes(-60).ToUnixTimeMilliseconds()
function Set-SfSession([int]$ProcId, [string]$Status = 'idle', [string]$Kind = 'interactive', [string]$Entrypoint = 'claude-vscode', [int64]$StartedAt = $sfStart) {
    $o = [ordered]@{ pid = $ProcId; sessionId = $idS; cwd = $projS; startedAt = $StartedAt; kind = $Kind; entrypoint = $Entrypoint
        pidDomain = "win32:$([Environment]::MachineName)"; status = $Status; updatedAt = $sfStart }
    [System.IO.File]::WriteAllText((Join-Path $sfSess "$ProcId.json"), ($o | ConvertTo-Json -Compress), $utf8)
}
function New-SfLive([int]$ProcId, [string]$Status = 'idle', [string]$Kind = 'interactive', [string]$Entrypoint = 'claude-vscode') {
    [pscustomobject]@{ SessionId = $idS; Pid = $ProcId; Status = $Status; Kind = $Kind; WaitingFor = $null; ProcStart = $null; StartedAt = $sfStart; Entrypoint = $Entrypoint }
}

# the registry: which program a process is, read; its secret never
$keyS = Join-Path $sfSess '901.0fb15029164cbeb453ceb405db09b1caeff7424a77491bfef6e933a8e0cc3172.key'
[System.IO.File]::WriteAllText($keyS, 'secret', $utf8)
Set-SfSession 901 'idle' 'interactive' 'cli'
Set-SfSession 902
$keyHold = [System.IO.File]::Open($keyS, 'Open', 'ReadWrite', 'None')
try { $regS = @(Read-ChatqSessionRegistry $sfSess); $liveR = @(Get-ChatqLiveSessions $sfHome -RegistryOnly) } finally { $keyHold.Dispose() }
Check 'the registry says which program each process is, and its .key is never opened' (
    (@($regS | Where-Object { $_.Pid -eq 901 })[0].Entrypoint -eq 'cli') -and (@($regS | Where-Object { $_.Pid -eq 902 })[0].Entrypoint -eq 'claude-vscode') -and
    $liveR.Count -eq 2 -and (@($liveR | Where-Object { $_.Pid -eq 901 })[0].Entrypoint -eq 'cli')) "$(@($regS | ForEach-Object { "$($_.Pid)=$($_.Entrypoint)" }) -join ' ')"
Remove-Item -LiteralPath $keyS -Force
$seenS = Join-Path $sb 'agents-seen.txt'
$env:FAKE_AGENTS_SEEN = $seenS
$null = Get-ChatqLiveSessions $sfHome -RegistryOnly
$seen0 = Test-Path -LiteralPath $seenS
$null = Get-ChatqLiveSessions $sfHome
$seen1 = Test-Path -LiteralPath $seenS
Remove-Item env:FAKE_AGENTS_SEEN
Check '-RegistryOnly never starts claude agents; without it, it does' (-not $seen0 -and $seen1)
Remove-Item env:FAKE_AGENTS -EA SilentlyContinue
Get-ChildItem -LiteralPath $sfSess -File | Remove-Item -Force

$pl = @((Test-ChatPrintLive @(New-SfLive 1 'busy' 'interactive' 'sdk-cli') $idS), (Test-ChatPrintLive @(New-SfLive 1 'idle' 'interactive' 'sdk-ts') $idS),
    (Test-ChatPrintLive @(New-SfLive 1 'busy' 'interactive' 'claude-vscode') $idS), (Test-ChatPrintLive @(New-SfLive 1 'busy' 'interactive' 'cli') $idS),
    (Test-ChatPrintLive @(New-SfLive 1 'busy' 'interactive' '') $idS), (Test-ChatPrintLive @(New-SfLive 1 'busy' 'interactive' 'SDK-CLI') $idS)) -join ','
Check 'a claude -p registered as interactive, sdk-cli: print-mode all the same; a window''s, a terminal''s or an unnamed one is not' (
    $pl -eq 'True,True,False,False,False,False') "$pl"


# the chip's timing, placing and rows - the pure parts
Check 'the chip''s rest is 400 ms unless set - the config''s default' ((Get-ChatOverlayConfig ([pscustomobject]@{})).chipDelayMs -eq 400)
$cdLo = (Get-ChatOverlayConfig ([pscustomobject]@{ overlay = [pscustomobject]@{ chipDelayMs = 20 } })).chipDelayMs
$cdHi = (Get-ChatOverlayConfig ([pscustomobject]@{ overlay = [pscustomobject]@{ chipDelayMs = 9000 } })).chipDelayMs
$cdSet = (Get-ChatOverlayConfig ([pscustomobject]@{ overlay = [pscustomobject]@{ chipDelayMs = 250 } })).chipDelayMs
Check 'a rest set in config.json: 250 ms as set; held to 100 to 3000' ($cdSet -eq 250 -and $cdLo -eq 100 -and $cdHi -eq 3000) "$cdSet $cdLo $cdHi"

# the seams as the sections after this one have them
$script:ChatqIdleSeam = 99999
$script:ChatqAliveSeam = $null
