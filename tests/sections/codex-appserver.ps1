# tests/sections/codex-appserver.ps1: dot-sourced by tests/run-tests.ps1 in its turn,
# never on its own - it uses what the runner and the sections before it set.

Section 'codex usage, asked live'
# a rollout's snake_case windows by length too: a month is no 5 h window
$cuSnake = @(ConvertFrom-ChatqCodexLimits ('{"primary":{"used_percent":3,"window_minutes":43200,"resets_at":1793507078}}' | ConvertFrom-Json))
Check 'codex usage: a 43200-minute window from a rollout reads month as well' ($cuSnake.Count -eq 1 -and $cuSnake[0].Label -eq 'month' -and $cuSnake[0].Type -eq 'monthly') "$($cuSnake | ConvertTo-Json -Compress)"
