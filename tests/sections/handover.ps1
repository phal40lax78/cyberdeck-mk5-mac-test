# tests/sections/handover.ps1: dot-sourced by tests/run-tests.ps1 in its turn,
# never on its own - it uses what the runner and the sections before it set.

Section 'handover: the run takes the tab''s place'
# The handover is chatqd's; what PowerShell keeps of it is how the lists word
# a job it put off (Get-ChatqEta, Format-ChatqDeferWhy)
$hoNow = (Get-Date).ToUniversalTime()
function New-HoJob([string]$Why, $Since) {
    [pscustomobject]@{ id = "ho-$Why"; seq = 1; state = 'queued'; provider = 'claude'; sessionId = 'ho-chat'; home = $null
        deferWhy = $Why; deferUntil = $hoNow.AddMinutes(5).ToString('o'); deferSince = $Since }
}
$hoTab = New-HoJob 'in-use' $null
$eta2 = (Get-ChatqEta @($hoTab) @{} -Reserve @{} -Spare @{} -Slots 1)[$hoTab.id]
Check 'and every list says what it waits for' ($eta2 -eq 'waits for you to leave its tab') $eta2
$hoBg = New-HoJob 'background' $hoNow.AddMinutes(-5).ToString('o')
$since13 = ConvertTo-ChatqDate $hoBg.deferSince
$words13 = "waits for a background command (since $($since13.ToString('HH:mm', [System.Globalization.CultureInfo]::InvariantCulture)))"
$eta13 = (Get-ChatqEta @($hoBg) @{} -Reserve @{} -Spare @{} -Slots 1)[$hoBg.id]
Check 'and says so where its time shows - not chat busy' ($eta13 -eq $words13) "$eta13 | $words13"
