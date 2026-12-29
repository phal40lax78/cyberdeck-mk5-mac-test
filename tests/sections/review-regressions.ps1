# tests/sections/review-regressions.ps1: dot-sourced by tests/run-tests.ps1 in its turn,
# never on its own - it uses what the runner and the sections before it set.

Section 'review regressions'
Check 'pwsh-7-style [datetime] input is not shifted' ((ConvertTo-ChatqDate ([datetime]::SpecifyKind([datetime]'2026-09-22 03:00', 'Utc'))) -eq ([datetime]::SpecifyKind([datetime]'2026-09-22 03:00', 'Utc')).ToLocalTime())
Check 'one model''s weekly limit blocks nothing' ($null -eq (Get-ChatqClaudeBlock $claude2))
$e1 = [pscustomobject]@{ id = 'a'; seq = 1; state = 'queued'; provider = 'claude'; home = $null; notBefore = (Get-Date).AddHours(3).ToUniversalTime().ToString('o'); deferUntil = $null }
$e2 = [pscustomobject]@{ id = 'b'; seq = 2; state = 'queued'; provider = 'claude'; home = $null; notBefore = $null; deferUntil = $null }
$eta = Get-ChatqEta @($e1, $e2) @{}
Check 'a free job is not shown "after" a waiting one' ($eta['b'] -eq 'next' -and $eta['a'] -notlike 'after*') "a=$($eta['a']) b=$($eta['b'])"
# the watcher runs one job at a time: of the jobs one reset frees, only the
# first sends then - a Codex job at the same minute too - and the rest each
# after the one before it, a wait's reason kept; a later time is its own
$tu = (Get-Date).AddMinutes(30)
$tb = @{ claude = [pscustomobject]@{ Until = $tu; Type = 'five_hour' }; codex = [pscustomobject]@{ Until = $tu; Type = 'five_hour' } }
$tj = { param([string]$Id, [int]$Seq, [string]$Prov = 'claude', $Nb = $null, $Du = $null) [pscustomobject]@{ id = $Id; seq = $Seq; state = 'queued'; provider = $Prov; home = $null
        notBefore = $(if ($Nb) { ([datetime]$Nb).ToUniversalTime().ToString('o') }); deferUntil = $(if ($Du) { ([datetime]$Du).ToUniversalTime().ToString('o') }); retryAt = $null } }
$te = Get-ChatqEta @((& $tj 't1' 9), (& $tj 't2' 10), (& $tj 't3' 11 'codex'), (& $tj 't4' 12 -Nb $tu.AddHours(2)), (& $tj 't5' 13 -Du $tu.AddMinutes(10)), (& $tj 't6' 14 -Du $tu.AddMinutes(10))) $tb
Check 'one reset''s jobs: the first sends then, each of the rest after the one before it - one at a time' (
    $te['t1'] -match '^(\w{3} )?\d\d:\d\d$' -and $te['t2'] -eq 'after #9' -and $te['t3'] -eq 'after #10' -and $te['t4'] -match '^(\w{3} )?\d\d:\d\d$' -and $te['t4'] -ne $te['t1'] -and
    $te['t5'] -match '^(\w{3} )?\d\d:\d\d \(chat busy\)$' -and $te['t6'] -eq 'after #13 (chat busy)') (@('t1', 't2', 't3', 't4', 't5', 't6' | ForEach-Object { "$_=$($te[$_])" }) -join ' ')
# -SendAt, for the overlay's row clocks: the time each sends, where its
# words are that time - none for one after another, next, or an overload
$tAt = @{}
$null = Get-ChatqEta @((& $tj 't1' 9), (& $tj 't2' 10), (& $tj 't4' 12 -Nb $tu.AddHours(2))) $tb -SendAt $tAt
$tAtN = @{}
$null = Get-ChatqEta @((& $tj 'n1' 20)) @{} -SendAt $tAtN
$tAtO = @{}
$null = Get-ChatqEta @((& $tj 'o1' 21)) @{ claude = [pscustomobject]@{ Until = $tu; Type = 'overloaded' } } -SendAt $tAtO
Check 'the time each job sends, for the row clocks: its clock time''s own, none tied after another, next, or waiting out an overload' (
    $tAt.Count -eq 2 -and $tAt['t1'] -eq $tu.AddMinutes(1) -and $tAt['t4'] -eq $tu.AddHours(2) -and -not $tAtN.Count -and -not $tAtO.Count) (@($tAt.Keys | Sort-Object | ForEach-Object { "$_=$($tAt[$_].ToString('o'))" }) -join ' ')
# N jobs side by side (state.json's slots): every words
# of one running job has an N-form, and at 1 stays what it was
$sgState = Read-TestFile $script:ChatqStatePath
$sgSet = { param($Text) if ($null -eq $Text) { Remove-Item -LiteralPath $script:ChatqStatePath -Force -EA SilentlyContinue } else { $null = New-Item -ItemType Directory -Path (Split-Path $script:ChatqStatePath -Parent) -Force; [System.IO.File]::WriteAllText($script:ChatqStatePath, $Text, $utf8) } }
& $sgSet $null; $sg0 = Get-ChatqSlots
& $sgSet '{"slots":3}'; $sg3 = Get-ChatqSlots
& $sgSet '{"slots":5000}'; $sg99 = Get-ChatqSlots
& $sgSet '{"slots":0}'; $sg00 = Get-ChatqSlots
& $sgSet '{"slots":"3"}'; $sgTx = Get-ChatqSlots
& $sgSet '{"slots":2.5}'; $sgFl = Get-ChatqSlots
& $sgSet '{"pid":1}'; $sgNo = Get-ChatqSlots
Check 'the slots are state.json''s whole number 1 to 999, else 1' ($sg0 -eq 1 -and $sg3 -eq 3 -and $sg99 -eq 999 -and $sg00 -eq 1 -and $sgTx -eq 1 -and $sgFl -eq 1 -and $sgNo -eq 1) "$sg0 $sg3 $sg99 $sg00 $sgTx $sgFl $sgNo"
& $sgSet '{"slots":3}'
$sj = { param([int]$Seq, [string]$State, [string]$Sid, $Nb = $null) [pscustomobject]@{ id = "sj$Seq"; seq = $Seq; state = $State; provider = 'claude'; home = $null; sessionId = $Sid; notBefore = $(if ($Nb) { ([datetime]$Nb).ToUniversalTime().ToString('o') }); deferUntil = $null; retryAt = $null } }
$sjJobs = @((& $sj 1 'running' 'a'), (& $sj 2 'running' 'b'), (& $sj 3 'queued' 'c'), (& $sj 4 'queued' 'd'), (& $sj 5 'queued' 'E'), (& $sj 6 'queued' 'A'), (& $sj 7 'queued' ''))
$sjE3 = Get-ChatqEta $sjJobs @{} -Slots 3
$sjE1 = Get-ChatqEta @($sjJobs[1..6]) @{} -Slots 1
$sjEs = Get-ChatqEta $sjJobs @{}
Check 'the ETA with 3 slots: next while a place is free, after the job 3 places ahead, a chat''s own job after its chat; at one slot the old chain; the slots read from state.json when not given' (
    $sjE3['sj3'] -eq 'next' -and $sjE3['sj4'] -eq 'after #1' -and $sjE3['sj5'] -eq 'after #2' -and $sjE3['sj6'] -eq 'after #3' -and $sjE3['sj7'] -eq 'after #4' -and
    $sjE1['sj3'] -eq 'after #2' -and $sjE1['sj4'] -eq 'after #3' -and $sjE1['sj7'] -eq 'after #6' -and $sjEs['sj4'] -eq 'after #1' -and $sjEs['sj1'] -eq 'running') (@('sj3', 'sj4', 'sj5', 'sj6', 'sj7' | ForEach-Object { "$_=$($sjE3[$_])" }) -join ' ')
$sjAt = $tu.AddMinutes(0)
$sjDue = @((& $sj 11 'queued' 'a' $sjAt), (& $sj 12 'queued' 'b' $sjAt), (& $sj 13 'queued' 'c' $sjAt), (& $sj 14 'queued' 'd' $sjAt), (& $sj 15 'queued' 'a' $sjAt))
$sjSend = @{}
$sjD = Get-ChatqEta $sjDue @{} -SendAt $sjSend -Slots 3
Check 'jobs due at one time with 3 slots: the first 3 say the time and get a send time, the rest after the job 3 places before them or their chat''s' (
    $sjD['sj11'] -match '^(\w{3} )?\d\d:\d\d$' -and $sjD['sj12'] -eq $sjD['sj11'] -and $sjD['sj13'] -eq $sjD['sj11'] -and $sjD['sj14'] -eq 'after #11' -and $sjD['sj15'] -eq 'after #12' -and
    $sjSend.Count -eq 3 -and $sjSend.ContainsKey('sj11') -and -not $sjSend.ContainsKey('sj14')) (@('sj11', 'sj12', 'sj13', 'sj14', 'sj15' | ForEach-Object { "$_=$($sjD[$_])" }) -join ' ')
Check 'the status line names every job running at N > 1, the first alone at one' ((Get-ChatqStatusLine $sjJobs @{}) -like '*5 queued*running #1 #2*' -and (Get-ChatqStatusLine @($sjJobs[0], $sjJobs[2]) @{}) -like '*1 queued*running #1 *' -and (Get-ChatqStatusLine $sjJobs @{} -Slots 1) -like '*5 queued*running #1 *' -and (Get-ChatqStatusLine $sjJobs @{} -Slots 1) -notlike '*#2*') (Get-ChatqStatusLine $sjJobs @{})
& $sgSet '{"slots":1}'
Restore-TestFile $script:ChatqStatePath $sgState
Set-Location -LiteralPath $sb
$r = Resolve-ChatqTarget 'zzqx nothing like it'
Check 'no project here and no match: refuse to guess' ($r.Error -like '*not a project*') $r.Error
Set-Location -LiteralPath $projA
$hdr = "<!-- chatq: prompt for '$('A ---> B' -replace '-{2,}', '-')' (claude). tail -->`n`nreal prompt"
Check 'a title full of dashes cannot close the header early' ((Remove-ChatqPromptHeader $hdr) -eq 'real prompt') (Remove-ChatqPromptHeader $hdr)
$smart = "Don$([char]0x2019)t break"
$esc = [System.Management.Automation.Language.CodeGeneration]::EscapeSingleQuotedStringContent($smart)
Check 'completion quotes a typographic apostrophe' ($null -ne [scriptblock]::Create("'$esc'"))
# a profile with StrictMode on: dot-source there, then only what a user types
$exe = (Get-Process -Id $PID).Path
$probe = "Set-StrictMode -Version Latest; `$ErrorActionPreference = 'Stop'; try { . '$(Join-Path $sb 'tool\Chat-Session-Agent-Mk5.ps1')'; Set-Location -LiteralPath '$projA'; chatq plugin -WhatIf *> `$null; chatqlist *> `$null; chatqlog 1 *> `$null; `$r = & `$script:ChatTitleCompleter 'chatq' 'Target' 'Pars' `$null @{}; 'ok' } catch { 'threw: ' + `$_.Exception.Message }"
$strict = (& $exe -NoProfile -NonInteractive -Command $probe | Select-Object -Last 1)
Check 'works from a StrictMode Latest session' ($strict -eq 'ok') $strict
