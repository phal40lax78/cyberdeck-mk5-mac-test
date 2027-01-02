<#
Writes THIRD-PARTY-NOTICES.html, the licence notices that ship beside
chatq-overlay.exe, with cargo-about (pinned at 0.9.2, so the notices change
only when we change them). The one Windows exe is the panel and the watcher,
so the overlay's graph holds both: overlay/about.toml and about.hbs.
chatq-speech.exe, a workspace of its own, ships in the same folder, so its
crates follow in the same file: speech/about.toml and about.hbs, whose
output is a part of a page, put before the end of the overlay's.
native/stage.ps1 and .github/workflows/test.yml run it.

    powershell -NoProfile -File native\notices.ps1 -Out <file> [-CargoAbout <exe>]

This file is ASCII, for the reason tests/run-tests.ps1 gives.
#>
param(
    [Parameter(Mandatory = $true)][string]$Out,
    [string]$CargoAbout = 'cargo-about'
)
$ErrorActionPreference = 'Stop'
$Out = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($Out)
# a part first: a run that fails leaves no new file that looks whole
$part = "$Out.part"
$text = foreach ($d in 'overlay', 'speech') {
    $f = "$d/Cargo.toml", "$d/about.toml", "$d/about.hbs" | ForEach-Object { Join-Path $PSScriptRoot $_ }
    Write-Host "$CargoAbout generate ($d/Cargo.toml)"
    & $CargoAbout generate --locked --manifest-path $f[0] -c $f[1] $f[2] -o $part | Out-Host
    if ($LASTEXITCODE -ne 0) { throw "cargo-about generate failed for native/$d/Cargo.toml (exit $LASTEXITCODE)" }
    [IO.File]::ReadAllText($part)
}
$end = $text[0].LastIndexOf('</body>')
if ($end -lt 0) { throw 'native/overlay/about.hbs has no </body> to put the speech program''s notices before' }
[IO.File]::WriteAllText($part, $text[0].Insert($end, $text[1]), (New-Object System.Text.UTF8Encoding $false))
Move-Item -LiteralPath $part -Destination $Out -Force
