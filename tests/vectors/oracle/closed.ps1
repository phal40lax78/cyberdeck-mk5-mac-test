# tests/vectors/oracle/closed.ps1: a restarting host's stamp and a starting
# host's lifting of a hide, FROZEN here when the Mac's PowerShell overlay,
# the last host that called them, was removed. Each
# function is a verbatim copy from src/overlay-data.ps1. They are the oracle
# of the start and handoff kinds of native/vectors/overlay-closed.json
# (tests/vectors/overlay-closed.ps1); the Rust host answers them in
# native/overlay/collect/src/host/close.rs.
#
# Dot-sourced by the generator after the tool is loaded; not edited.


function Set-ChatOverlayHandoff {
    <#
    A host about to restart: the epoch ms as 'handoff' in overlay-state.json,
    every other key kept, so the next host keeps a hide
    (Show-ChatOverlayAtStart) - the macOS host's twin of the Rust host's
    close::hand_off. A file that is missing or no object is left.
    #>
    param([int64]$At = [DateTimeOffset]::UtcNow.ToUnixTimeMilliseconds())
    $s = Read-ChatqJson $script:ChatOverlayStatePath
    if ($s -isnot [System.Management.Automation.PSCustomObject]) { return }
    $was = @($s.PSObject.Properties | Where-Object { $_.Name -ceq 'handoff' })[0]
    if ($was) { $was.Value = $At } else { $s | Add-Member -NotePropertyName 'handoff' -NotePropertyValue $At }
    Save-ChatOverlayState $s
}

function Show-ChatOverlayAtStart {
    <#
    A host starting at -Now (epoch ms): 'hidden' set to false unless a
    'handoff' within 2 minutes (10 s ahead allowed) says this is a restart's,
    the stamp dropped either way, every other key kept - close::start_shown's
    twin. The panel reads 'hidden' as it starts, so a hide would outlive
    every start and show nothing; an update's restart is no start of the
    user's and must not pop the panel up. $true where the file was written.
    #>
    param([int64]$Now = [DateTimeOffset]::UtcNow.ToUnixTimeMilliseconds())
    $s = Read-ChatqJson $script:ChatOverlayStatePath
    if ($s -isnot [System.Management.Automation.PSCustomObject]) { return $false }
    # the names as the panel writes them, in this case only, as the Rust host
    # reads them; any 'hidden' but null and false is a hide
    $stamp = @($s.PSObject.Properties | Where-Object { $_.Name -ceq 'handoff' })[0]
    $fresh = $false
    if ($stamp) {
        try { $d = $Now - [int64]$stamp.Value; $fresh = $d -ge -10000 -and $d -le 120000 } catch {}
        $s.PSObject.Properties.Remove($stamp.Name)
    }
    $h = @($s.PSObject.Properties | Where-Object { $_.Name -ceq 'hidden' })[0]
    $hide = -not $fresh -and $h -and $null -ne $h.Value -and -not ($h.Value -is [bool] -and -not $h.Value)
    if ($hide) { $h.Value = $false }
    if (-not $stamp -and -not $hide) { return $false }
    Save-ChatOverlayState $s
    return $true
}
