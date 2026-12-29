Section 'overlay host: the panel exe and its launch'
# What is left of the Rust host's side in PowerShell: the panel exe it looks
# for and the command its launch runs.
# the Rust host's exe (Get-ChatOverlayPanelExe): staged beside the script
# as chatqd is, under the version the script on disk says, and only
# there - a checkout's own cargo build under native/overlay/target is
# never picked, however new. None is '', and Start-ChatOverlayProcess
# says why (Get-ChatOverlayPanelMissing).
$hsCb = @{ Root = $script:ChatRoot; Win = $script:ChatqIsWindows }
$hsVer = Get-ChatOverlayPanelVersion
$hsCbRoot = Join-Path $script:ChatqData 'panel-build'
$hsCbExe = [System.IO.Path]::Combine($hsCbRoot, 'bin', $hsVer, 'x86_64-pc-windows-msvc', 'chatq-overlay.exe')
$hsCbBuild = [System.IO.Path]::Combine($hsCbRoot, 'native', 'overlay', 'target', 'x86_64-pc-windows-msvc', 'release', 'chatq-overlay.exe')
try {
    $script:ChatqIsWindows = $true
    $script:ChatRoot = $hsCbRoot
    $hsCbNone = Get-ChatOverlayPanelExe
    # a checkout with a cargo build and nothing staged: none, and the Fix
    # is stage.ps1; the build is no fallback
    New-ChatqDir (Split-Path -Parent $hsCbBuild)
    [System.IO.File]::WriteAllBytes($hsCbBuild, [byte[]]@(1))
    [System.IO.File]::WriteAllText((Join-Path $hsCbRoot 'native\overlay\Cargo.toml'), '')
    $hsCbBuildOnly = Get-ChatOverlayPanelExe
    $hsCbRepoMiss = Get-ChatOverlayPanelMissing $hsVer
    # staged for this version: it, whatever the build's age
    New-ChatqDir (Split-Path -Parent $hsCbExe)
    [System.IO.File]::WriteAllBytes($hsCbExe, [byte[]]@())
    [System.IO.File]::SetLastWriteTimeUtc($hsCbExe, [datetime]::UtcNow.AddMinutes(1))
    $hsCbBin = Get-ChatOverlayPanelExe
    [System.IO.File]::SetLastWriteTimeUtc($hsCbBuild, [datetime]::UtcNow.AddMinutes(5))
    $hsCbBinNewerBuild = Get-ChatOverlayPanelExe
    # none staged for this version, a hand-staged bin/ of the version
    # before: none
    Remove-Item -LiteralPath (Join-Path $hsCbRoot "bin\$hsVer") -Recurse -Force
    $hsCbOldBin = Join-Path $hsCbRoot 'bin\0.0.1\x86_64-pc-windows-msvc\chatq-overlay.exe'
    New-ChatqDir (Split-Path -Parent $hsCbOldBin)
    [System.IO.File]::WriteAllBytes($hsCbOldBin, [byte[]]@())
    $hsCbOldBinGot = Get-ChatOverlayPanelExe
    $hsCbOldBinMiss = Get-ChatOverlayPanelMissing $hsVer
    # another version's bin/ alone, no checkout: said, with where to put one
    Remove-Item -LiteralPath (Join-Path $hsCbRoot 'native') -Recurse -Force
    $hsCbBinOnly = Get-ChatOverlayPanelMissing $hsVer
    # a zip root: no bin/, no build
    Remove-Item -LiteralPath (Join-Path $hsCbRoot 'bin') -Recurse -Force
    $hsCbZip = Get-ChatOverlayPanelExe
    $hsCbZipMiss = Get-ChatOverlayPanelMissing $hsVer
    # not Windows: none, whatever is staged
    New-ChatqDir (Split-Path -Parent $hsCbExe)
    [System.IO.File]::WriteAllBytes($hsCbExe, [byte[]]@())
    $script:ChatqIsWindows = $false
    $hsCbMac = Get-ChatOverlayPanelExe
}
finally {
    $script:ChatRoot = $hsCb.Root
    $script:ChatqIsWindows = $hsCb.Win
    Remove-Item -LiteralPath $hsCbRoot -Recurse -Force -EA SilentlyContinue
}
Check 'a git checkout with a cargo build under native/overlay/target and nothing staged: none - the build is never picked; the Fix is native\stage.ps1' (
    $hsCbNone -eq '' -and $hsCbBuildOnly -eq '' -and
    $hsCbRepoMiss.Fix -eq "build and stage it from $hsCbRoot`: powershell -File native\stage.ps1" -and $hsCbRepoMiss.Log -like "no overlay for $hsVer - * is not there - build and stage it from *") "'$hsCbNone' '$hsCbBuildOnly' / $($hsCbRepoMiss.Log)"
Check 'bin/<version> staged: it, also when a cargo build is newer' (
    $hsCbBin -eq $hsCbExe -and $hsCbBinNewerBuild -eq $hsCbExe) "'$hsCbBin' '$hsCbBinNewerBuild'"
Check 'a hand-staged bin/ of the version before, none for this one: none, and the log line says what bin has' (
    $hsCbOldBinGot -eq '' -and $hsCbOldBinMiss.Log -like "no overlay for $hsVer - * is not there and bin has 0.0.1 - build and stage it from $hsCbRoot`: powershell -File native\stage.ps1") "'$hsCbOldBinGot' / $($hsCbOldBinMiss.Log)"
Check 'another version''s bin/ alone, no checkout: said, with where to put one; a zip root - no bin/, no build - says only that; not Windows, none' (
    $hsCbBinOnly.Log -like "no overlay for $hsVer - * is not there and bin has 0.0.1 - install the VS Code extension, or put chatq-overlay.exe at *" -and
    $hsCbBinOnly.Fix -like 'install the VS Code extension, or put chatq-overlay.exe at *' -and
    $hsCbZip -eq '' -and $hsCbZipMiss.Log -like "no overlay for $hsVer - * is not there - install the VS Code extension*" -and $hsCbZipMiss.Log -notlike '* and *' -and
    $hsCbMac -eq '') "$($hsCbBinOnly.Log) / '$hsCbZip' / $($hsCbZipMiss.Log) / '$hsCbMac'"

# the Rust host's launch loads only the collector's parts: CHATQ_OVERLAY, no CHATQ_ALLPARTS
$hsLu = Get-ChatOverlayLaunch -UiExe 'C:\ui\chatq-overlay.exe'
$hsLc = Get-ChatOverlayLaunch -UiExe 'C:\ui\chatq-overlay.exe' -Open console
Check 'the Rust host''s launch: CHATQ_OVERLAY, no CHATQ_ALLPARTS; chatconsole''s opens the console' (
    $hsLu.Command -like "*`$env:CHATQ_OVERLAY='1'*" -and $hsLu.Command -notlike '*$env:CHATQ_ALLPARTS=*' -and $hsLu.Command -notlike '*--open console*' -and
    $hsLc.Command -like "*Watch-ChatOverlayRustStart `$p -UiExe 'C:\ui\chatq-overlay.exe' -Open 'console')*" -and $hsLc.Command -like '*--open console*' -and
    $hsLc.Command -notlike '*$env:CHATQ_ALLPARTS=*') "$($hsLu.Command) / $($hsLc.Command)"
