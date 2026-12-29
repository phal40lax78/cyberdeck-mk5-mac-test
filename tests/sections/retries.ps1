# tests/sections/retries.ps1: dot-sourced by tests/run-tests.ps1 in its turn,
# never on its own - it uses what the runner and the sections before it set.

Section 'retries and failures'
# the status line of a lane whose login was refused, from what the watcher
# (chatqd) keeps in state.json for it
$planWords = "This account$([char]0x2019)s plan does not include Claude Code. (403)"
$Wa = @{ blocked = @{ claude = [pscustomobject]@{ Until = (Get-Date).AddMinutes(15); Type = 'login needed'; Source = 'login refused: OAuth token has expired. (401)' } } }
Check 'and so does the status line' ((Get-ChatqStatusLine @() $Wa.blocked) -like '*Claude login refused: OAuth token has expired. (401) - log in or check the subscription*') (Get-ChatqStatusLine @() $Wa.blocked)
$old = @{ claude = [pscustomobject]@{ Until = (Get-Date).AddMinutes(9); Type = 'login needed'; Source = 'probe' } }
Check 'a watcher from before the words were kept still reads right' ((Get-ChatqStatusLine @() $old) -like '*Claude login refused - log in*') (Get-ChatqStatusLine @() $old)
$Wp = @{ blocked = @{ claude = [pscustomobject]@{ Until = (Get-Date).AddMinutes(15); Type = 'login needed'; Source = "login refused: $planWords" } } }
Check 'and the status line' ((Get-ChatqStatusLine @() $Wp.blocked) -like "*login refused: $planWords - log in*") (Get-ChatqStatusLine @() $Wp.blocked)
