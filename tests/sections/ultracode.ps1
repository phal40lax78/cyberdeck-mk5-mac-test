# tests/sections/ultracode.ps1: dot-sourced by tests/run-tests.ps1 in its turn,
# never on its own - it uses what the runner and the sections before it set.
#
# A queued run's Ultracode and session-only level are read and carried by
# chatqd (native/vectors/run-carry.json, run-launch.json, run-start.json).
# Left here: what PowerShell still does with a run's own settings file.

Section 'Ultracode and a session-only level: a queued run starts with them when the chat had them'
$ucDir = Join-Path $sb 'ultracode'
$null = New-Item -ItemType Directory -Path $ucDir -Force
$ucJob = (New-ChatqJob -Kind new -Cwd $ucDir -Prompt 'with the permit' -Title 'uc settings job').Job
# a settings file a watcher that died left goes with the job
$ucStale = Join-Path $script:ChatqRunSettingsDir "$($ucJob.id).json"
New-ChatqDir $script:ChatqRunSettingsDir
Save-ChatqJson $ucStale ([ordered]@{ ultracode = $true })
$ucHad = Test-Path -LiteralPath $ucStale
$null = Remove-ChatqJob (Find-ChatqJob $ucJob.id -Exact) 'test'
Check 'a run''s own settings file left behind goes when its job is removed' ($ucHad -and -not (Test-Path -LiteralPath $ucStale)) $ucStale
Remove-Item -LiteralPath $ucDir -Recurse -Force -EA SilentlyContinue
