# The permission guard's path rule on a Mac, in PowerShell: src/permit.ps1's
# own functions against native/vectors/permit-path-mac.json, the cases
# chatq-core is held to (native/crates/chatq-core/tests/permit_mac_vectors.rs).
# The file was written by hand, as GetFullPath there is the Mac's; this is what
# shows PowerShell answers the same. build.yml's arm64 job runs it. Exit code:
# the cases that differ. Nothing is written and no data folder is touched.
$ErrorActionPreference = 'Stop'
if ([System.Environment]::OSVersion.Platform -eq 'Win32NT') { Write-Host 'not on Windows: the branch under test is the other one'; exit 0 }
$root = Split-Path -Parent $PSScriptRoot
$script:ChatqIsWindows = $false
# permit.ps1 names its folders under this as it loads; none is made
$script:ChatqData = Join-Path ([System.IO.Path]::GetTempPath()) 'chatq-permit-path-mac'
. (Join-Path (Join-Path $root 'src') 'permit.ps1')
$v = Get-Content -LiteralPath (Join-Path $root 'native/vectors/permit-path-mac.json') -Raw | ConvertFrom-Json
function Fill($s) { ([string]$s).Replace('{home}', [string]$HOME) }
$bad = 0
$n = 0
foreach ($c in $v.canon) {
    [Environment]::CurrentDirectory = $c.cwd
    $got = ConvertTo-ChatqPermitPath (Fill $c.path)
    $n++
    if (($null -eq $c.want) -ne ($null -eq $got) -or ($null -ne $got -and $got -cne $c.want)) { $bad++; Write-Host "FAIL canon '$($c.path)': '$got', wanted '$($c.want)'" }
}
foreach ($c in $v.under) {
    [Environment]::CurrentDirectory = $c.cwd
    $script:ChatqPermitDirForms = @{}
    $got = Test-ChatqPermitUnder (Fill $c.path) (Fill $c.dir)
    $n++
    if ($got -ne $c.want) { $bad++; Write-Host "FAIL under '$($c.path)' in '$($c.dir)': $got" }
}
foreach ($c in $v.command) {
    [Environment]::CurrentDirectory = $c.cwd
    $script:ChatqPermitDirForms = @{}
    $got = Test-ChatqPermitCommandDir (Fill $c.command) (Fill $c.dir)
    $n++
    if ($got -ne $c.want) { $bad++; Write-Host "FAIL command '$($c.command)' in '$($c.dir)': $got" }
}
Write-Host "$($n - $bad) of $n cases as the vectors say"
exit $bad
