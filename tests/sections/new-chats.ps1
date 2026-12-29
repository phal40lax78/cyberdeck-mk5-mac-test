# tests/sections/new-chats.ps1: dot-sourced by tests/run-tests.ps1 in its turn,
# never on its own - it uses what the runner and the sections before it set.

Section 'new chats'
$newDir = Join-Path $sb 'work\fresh project'
$null = New-Item -ItemType Directory -Path $newDir -Force
$nn = New-ChatqJob -Kind new -Cwd $newDir -Prompt "set up the build`nwith tests"
$nj = $nn.Job
$slugNew = ($newDir -replace '[^A-Za-z0-9]', '-')
Check 'a new chat''s job: its session id chosen now, its transcript''s path known, named by the first line' (
    $nj.kind -eq 'new' -and $nj.sessionId -match '^[0-9a-f-]{36}$' -and $nj.title -eq 'set up the build' -and $nj.rule -eq 'new' -and
    $nj.path -eq (Join-Path (Join-Path (Join-Path $claudeHome 'projects') $slugNew) "$($nj.sessionId).jsonl") -and $nj.cwd -eq $newDir -and -not (Test-Path -LiteralPath $nj.path)) "$($nj.title) $($nj.path)"
# the chat as its first run would leave it
$newPath = New-FakeChat $newDir $nj.sessionId 'set up the build' 1 @("set up the build`nwith tests")
$newRow = Get-ChatqRowById $nj.sessionId -Path $nj.path
$follow = (New-ChatqJob -Row $newRow -Prompt 'now the tests' -Rule 'picked').Job
Check 'the chat it made is a chat like any other: found by id and named, and the next prompt is queued into it' (
    $newPath -eq $nj.path -and $newRow.Title -eq 'set up the build' -and $follow.sessionId -eq $nj.sessionId -and $follow.path -eq $nj.path) "$($newRow.Title) $($follow.sessionId)"
$noDir = New-ChatqJob -Kind new -Cwd (Join-Path $sb 'no such folder') -Prompt 'x'
$noText = New-ChatqJob -Kind new -Cwd $newDir -Prompt ' '
$cutOk = try { $null = Get-ChatqCutOffChats (@(Get-ChatqJobs) + @([pscustomobject]@{ state = 'queued'; sessionId = $null })); $true } catch { $false }
Check 'a folder that is not there, or no prompt, makes no job; a job with no session never breaks the cut-off list' (
    $noDir.Code -eq 'info' -and $noText.Code -eq 'empty' -and $cutOk) "$($noDir.Error) / $($noText.Code) / $cutOk"
# a drive's root: C:\, not C: - which as a working folder means wherever
# that drive last was - and Claude's slug for it, C--
$driveRoot = [System.IO.Path]::GetPathRoot($sb)
$nroot = (New-ChatqJob -Kind new -Cwd $driveRoot -Prompt 'at the root').Job
$rootSlug = ($driveRoot -replace '[^A-Za-z0-9]', '-')
Check 'a new chat at a drive''s root keeps the root, and the slug Claude gives it' (
    $nroot.cwd -eq $driveRoot -and $nroot.group -eq $rootSlug -and (Get-ChatSlug 'D:\a\b\') -eq 'D--a-b' -and (Get-ChatSlug 'C:\') -eq 'C--') "$($nroot.cwd) $($nroot.group)"
foreach ($x in $nj, $follow, $nroot) { $null = Remove-ChatqJob (Find-ChatqJob $x.id) 'test' }
# chatq -New on the mode and model given, said as a new chat's; a model no
# claude.cmd could be handed refused before anything is queued. Its folder,
# -Continue and a folder not there are tests/sections/attachments.ps1's.
$cnWatch = ${function:Start-ChatqWatcher}
${function:Start-ChatqWatcher} = { param([string]$Wake) $true }
$cnBefore = @(Get-ChatqJobs).Count
try {
    $cnSaid = (chatq -New $newDir 'Parser rewrite' -Prompt 'plan the rewrite first' -Mode plan -Model sonnet *>&1 | ForEach-Object { "$_" } | Out-String -Width 400)
    $cnWhat = (chatq -New $newDir -Prompt 'x' -WhatIf *>&1 | ForEach-Object { "$_" } | Out-String -Width 400)
    $cnModel = (chatq -New $newDir -Prompt 'x' -Model 'sonnet "4"' *>&1 | ForEach-Object { "$_" } | Out-String -Width 400)
}
finally { ${function:Start-ChatqWatcher} = $cnWatch }
$cnJobs = @(Get-ChatqJobs | Where-Object { $_.kind -eq 'new' -and $_.title -eq 'Parser rewrite' })
$cn = $cnJobs[0]
Check 'chatq -New queues a new chat''s first prompt: named, in the mode and on the model given' (
    $cnJobs.Count -eq 1 -and $cn.cwd -eq $newDir -and $cn.mode -eq 'plan' -and $cn.runModel -eq 'sonnet' -and $cn.sessionId -match '^[0-9a-f-]{36}$' -and
    (Read-ChatqPrompt $cn) -eq 'plan the rewrite first' -and $cnSaid -match "queued #$($cn.seq) " -and $cnSaid -like "*plan (given)*$newDir*" -and
    $cnWhat -like "*(as a new chat starts)*$newDir*-WhatIf: nothing queued*") "$cnSaid / $cnWhat"
Check 'chatq -New refuses a model holding a quote, and queues nothing' (
    $cnModel -like "*-Model 'sonnet ""4""': a model's name holds no space, quote or %*" -and
    @(Get-ChatqJobs).Count -eq $cnBefore + 1) "$cnModel"
foreach ($x in $cnJobs) { $null = Remove-ChatqJob $x 'test' }
# chatq -New without -Prompt: the editor tab, its slot taken for the tab
# and given up once read - the job takes a number of its own, and a tab
# left empty queues nothing and holds none. With -Attach the file goes into
# the job's folder by its own name; -Paste's text goes under the prompt given.
$cnEdBefore = @(Get-ChildItem -LiteralPath $script:ChatqQueueDir -Directory -EA SilentlyContinue | ForEach-Object FullName)
$cnAtt = Join-Path $sb 'new-chat-notes.txt'
[System.IO.File]::WriteAllText($cnAtt, 'the notes', $utf8)
${function:Start-ChatqWatcher} = { param([string]$Wake) $true }
Set-CliEditor 'written in the tab'
try {
    $cnEdOut = (chatq -New $newDir 'Edited first' -Mode plan *>&1 | ForEach-Object { "$_" } | Out-String -Width 400)
    Set-CliEditorSay ''
    $cnEdNo = (chatq -New $newDir 'Never queued' *>&1 | ForEach-Object { "$_" } | Out-String -Width 400)
    $cnAttOut = (chatq -New $newDir 'With a file' -Prompt 'read the notes' -Attach $cnAtt *>&1 | ForEach-Object { "$_" } | Out-String -Width 400)
    Set-CliClipboard -Text 'from the clipboard'
    $cnEdCalls = @(Get-CliEditorSaw).Count
    $null = (chatq -New $newDir 'Pasted under' -Prompt 'look:' -Paste *>&1 | ForEach-Object { "$_" } | Out-String -Width 400)
    $cnEdAfter = @(Get-CliEditorSaw).Count
    $cnSaw = @(Get-CliEditorSaw)
}
finally { Clear-CliEditor; ${function:Start-ChatqWatcher} = $cnWatch; Clear-CliClipboard }
$cnBy = { param($t) @(Get-ChatqJobs | Where-Object { $_.kind -eq 'new' -and $_.title -eq $t }) }
$cnSeqOf = { param($p) if ((Split-Path $p -Leaf) -match '^#(\d+) ') { [int]$Matches[1] } else { -1 } }
# @() at each call: a scriptblock's one-job array comes back unrolled, and
# a lone [pscustomobject] has no .Count in Windows PowerShell 5.1
$cnEd = @(& $cnBy 'Edited first')
$cnS1 = $cnSaw[0]; $cnS2 = $cnSaw[1]
$cnD1 = @($cnS1.Dirs | Where-Object { $_ -notin $cnEdBefore })
$cnD2 = @($cnS2.Dirs | Where-Object { $_ -notin $cnEdBefore -and $_ -notin $cnD1 -and $_ -ne (Join-Path $script:ChatqQueueDir $cnEd[0].id) })
# the job takes the slot's number back, and with the same name its prompt
# file is the slot's path again: one file holds that number, the job's -
# besides a done job's, whose number is free again once it ended (New-ChatqSeq)
$cnDone = @{}; foreach ($x in @(Get-ChatqJobs | Where-Object { $_.state -notin 'queued', 'running', 'needs-input', 'failed' })) { $cnDone[[string]$x.promptFile] = $true }
$cnHold = @(Get-ChildItem -LiteralPath $script:ChatqQueueDir -File -Filter "#$($cnEd[0].seq) *" -EA SilentlyContinue | Where-Object { -not $cnDone[$_.Name] })
Check 'chatq -New with no -Prompt opens the editor on a slot of its own, and queues what was written there; the slot''s folder is gone, its number the job''s alone, and no file is said missed' (
    $cnEd.Count -eq 1 -and (Read-ChatqPrompt $cnEd[0]) -eq 'written in the tab' -and $cnEd[0].mode -eq 'plan' -and $cnS1.Was -and $cnD1.Count -eq 1 -and
    $cnHold.Count -eq 1 -and -not (Test-Path -LiteralPath $cnD1[0]) -and $cnEd[0].seq -eq (& $cnSeqOf $cnS1.Path) -and
    $cnEdOut -match "queued #$($cnEd[0].seq) " -and $cnEdOut -notlike '*could not take in*') "$($cnEd.Count) $($cnEd.seq) [$(Read-ChatqPrompt $cnEd[0])] $($cnEd[0].mode) $($cnS1.Was) $(($cnHold | ForEach-Object Name) -join ',') $($cnD1 -join ',') | $cnEdOut"
$cnAj = @(& $cnBy 'With a file')
Check 'a tab left empty queues nothing: its slot''s file and folder go, and the next job takes the number it held' (
    -not @(& $cnBy 'Never queued').Count -and $cnEdNo -like '*cancelled - nothing queued*' -and -not (Test-Path -LiteralPath $cnS2.Path) -and $cnD2.Count -eq 1 -and
    -not (Test-Path -LiteralPath $cnD2[0]) -and $cnAj.Count -eq 1 -and $cnAj[0].seq -eq (& $cnSeqOf $cnS2.Path)) "$cnEdNo | $($cnS2.Path) $($cnD2 -join ',') | $($cnAj.seq)"
$cnPu = @(& $cnBy 'Pasted under')
Check 'chatq -New -Attach keeps the file''s name in the job''s folder; -Paste''s text goes under -Prompt, the editor never opened' (
    $cnAj.Count -eq 1 -and @(Get-ChatqAttachments $cnAj[0]).Count -eq 1 -and @(Get-ChatqAttachments $cnAj[0])[0].Name -eq 'new-chat-notes.txt' -and
    (Read-ChatqPrompt $cnAj[0]) -eq 'read the notes' -and $cnPu.Count -eq 1 -and (Read-ChatqPrompt $cnPu[0]) -eq "look:`n`nfrom the clipboard" -and
    $cnEdCalls -eq 2 -and $cnEdAfter -eq 2) "$cnAttOut | $($cnPu.Count) $cnEdCalls $cnEdAfter"
foreach ($x in @($cnEd) + @($cnAj) + @($cnPu)) { if ($x) { $null = Remove-ChatqJob $x 'test' } }

# chatq -New -Provider antigravity: a new agy chat, made by its first run. The
# job has no id and no path (agy gives the id in its init line, tests/sections/
# watcher.ps1 runs it); the mode is checked against agy's; -Worktree and a mix
# of providers are refused with nothing queued.
${function:Start-ChatqWatcher} = { param([string]$Wake) $true }
# the editor path too (no -Prompt): the tab is the stub above, writing what the case says
Set-CliEditor 'agy written in the tab'
$cnAgN0 = @(Get-ChatqJobs).Count
try {
    $null = (chatq -New $newDir 'Agy editor' -Mode acceptEdits -Provider antigravity *>&1 | ForEach-Object { "$_" } | Out-String -Width 400)
    $null = (chatq -New $newDir 'Agy capitals' -Prompt 'in capitals' -Provider ANTIGRAVITY *>&1 | ForEach-Object { "$_" } | Out-String -Width 400)
    $cnAgSaid = (chatq -New $newDir 'Agy rewrite' -Prompt 'plan it' -Mode plan -Provider antigravity *>&1 | ForEach-Object { "$_" } | Out-String -Width 400)
    $cnAgWt = (chatq -New $newDir -Prompt 'x' -Provider antigravity -Worktree *>&1 | ForEach-Object { "$_" } | Out-String -Width 400)
    $cnAgSpare = (chatq -New $newDir -Prompt 'x' -Provider antigravity -WhenSpare *>&1 | ForEach-Object { "$_" } | Out-String -Width 400)
    $cnAgMode = (chatq -New $newDir -Prompt 'x' -Provider antigravity -Mode bypassPermissions *>&1 | ForEach-Object { "$_" } | Out-String -Width 400)
    $cnAgBox = (chatq -New $newDir -Prompt 'x' -Provider antigravity -Sandbox read-only *>&1 | ForEach-Object { "$_" } | Out-String -Width 400)
    $cnAgMix = (chatq -New $newDir -Prompt 'x' -Provider claude, antigravity *>&1 | ForEach-Object { "$_" } | Out-String -Width 400)
    $cnAgCodex = (chatq -New $newDir -Prompt 'x' -Provider codex *>&1 | ForEach-Object { "$_" } | Out-String -Width 400)
}
finally { Clear-CliEditor; ${function:Start-ChatqWatcher} = $cnWatch }
$cnAg = @(Get-ChatqJobs | Where-Object { $_.kind -eq 'new' -and $_.provider -eq 'antigravity' -and $_.title -eq 'Agy rewrite' })
$cnAgEd = @(Get-ChatqJobs | Where-Object { $_.kind -eq 'new' -and $_.title -eq 'Agy editor' })
$cnAgCap = @(Get-ChatqJobs | Where-Object { $_.kind -eq 'new' -and $_.title -eq 'Agy capitals' })
Check 'chatq -New -Provider antigravity with no -Prompt queues what the editor tab held, as a new agy chat with no id and no path, in the mode given; ANTIGRAVITY in capitals is the same chat' (
    $cnAgEd.Count -eq 1 -and $cnAgEd[0].provider -eq 'antigravity' -and -not $cnAgEd[0].sessionId -and -not $cnAgEd[0].path -and $cnAgEd[0].mode -eq 'acceptEdits' -and
    (Read-ChatqPrompt $cnAgEd[0]) -eq 'agy written in the tab' -and
    $cnAgCap.Count -eq 1 -and $cnAgCap[0].provider -eq 'antigravity' -and -not $cnAgCap[0].sessionId -and -not $cnAgCap[0].path) "$($cnAgEd | ConvertTo-Json -Compress -Depth 3) | $($cnAgCap | ConvertTo-Json -Compress -Depth 3)"
Check 'chatq -New -Provider antigravity queues a new agy chat: kind new, no id, no path, its folder the one given, in the mode given; it says the first run makes the chat' (
    $cnAg.Count -eq 1 -and $cnAg[0].provider -eq 'antigravity' -and -not $cnAg[0].sessionId -and -not $cnAg[0].path -and $cnAg[0].cwd -eq $newDir -and $cnAg[0].mode -eq 'plan' -and
    $cnAgSaid -like '*a new chat*antigravity*' -and $cnAgSaid -like '*its first run makes the chat*') "$cnAgSaid | $($cnAg | ConvertTo-Json -Compress -Depth 3)"
Check 'a worktree, a mode agy has no word for, a Codex sandbox, two providers and Codex are each refused, nothing more queued' (
    $cnAgWt -like '*-Worktree is for a Claude chat - nothing queued*' -and $cnAgMode -like '*not bypassPermissions*nothing queued*' -and
    $cnAgBox -like '*-Sandbox is for a Codex chat*' -and $cnAgMix -like '*one provider*' -and $cnAgCodex -like '*Codex*' -and
    @(Get-ChatqJobs).Count -eq $cnAgN0 + 3) "$cnAgWt | $cnAgMode | $cnAgBox | $cnAgMix | $cnAgCodex | $(@(Get-ChatqJobs).Count) vs $cnAgN0"
Check 'chatq -New -Provider antigravity -WhenSpare is refused, as it is for an existing agy chat (spare quota waits only a Claude job, so the job would have run at once): nothing queued' (
    $cnAgSpare -like '*-WhenSpare is for a Claude chat - Antigravity has its own limit; nothing queued*' -and $cnAgSpare -notlike '*a new chat*' -and
    @(Get-ChatqJobs | Where-Object { $_.kind -eq 'new' -and $_.whenSpare }).Count -eq 0) $cnAgSpare
foreach ($x in @($cnAg) + @($cnAgEd) + @($cnAgCap)) { $null = Remove-ChatqJob $x 'test' }

# chatq -New -Worktree: the job's first run makes a git worktree on a branch of
# its own, beside the repo, and the chat is made - and found again - there.
# Scratch repos under the sandbox; $sb sits inside this tool's own checkout, so
# the refusals that need "no repository" stop git's search at the sandbox.
Section 'chatq -New -Worktree'
$wtRoot = Join-Path $sb 'wt'
$wtRepo = Join-Path $wtRoot 'app'
$wtEmpty = Join-Path $wtRoot 'empty'
$wtConf = Join-Path $wtRoot 'conf'
$wtHomeDir = Join-Path $wtRoot 'app.chatq-worktrees'
$wtId = @('-c', 'user.email=wt@example.invalid', '-c', 'user.name=wt', '-c', 'commit.gpgsign=false')
foreach ($d in (Join-Path $wtRepo 'native'), (Join-Path $wtRepo 'scratch'), $wtEmpty, $wtConf) { $null = New-Item -ItemType Directory -Path $d -Force }
foreach ($d in $wtRepo, $wtEmpty, $wtConf) { & git -c init.defaultBranch=main init -q $d; & git -C $d config core.autocrlf false }
[System.IO.File]::WriteAllText((Join-Path $wtRepo 'a.txt'), "one`n", $utf8)
[System.IO.File]::WriteAllText((Join-Path $wtRepo 'native\n.txt'), "n`n", $utf8)
[System.IO.File]::WriteAllText((Join-Path $wtConf 'c.txt'), "c`n", $utf8)
& git -C $wtRepo add -A
& git -C $wtRepo @wtId commit -q -m seed
& git -C $wtConf add -A
& git -C $wtConf @wtId commit -q -m seed
$wtHead = (& git -C $wtRepo rev-parse HEAD) | Select-Object -First 1
# what is refused, each with nothing queued
$env:GIT_CEILING_DIRECTORIES = $sb
${function:Start-ChatqWatcher} = { param([string]$Wake) $true }
$wtN0 = @(Get-ChatqJobs).Count
$wtSay = { param([scriptblock]$Run) (& $Run *>&1 | ForEach-Object { "$_" } | Out-String -Width 400) }
try {
    $wtNoRepo = & $wtSay { chatq -New $newDir -Prompt 'x' -Worktree }
    $wtNoCommit = & $wtSay { chatq -New $wtEmpty -Prompt 'x' -Worktree }
    $wtUntracked = & $wtSay { chatq -New (Join-Path $wtRepo 'scratch') -Prompt 'x' -Worktree }
    $wtOldChat = & $wtSay { chatq 'card redesign' -Prompt 'x' -Worktree }
    $wtAlone = & $wtSay { chatq -Worktree }
    $wtNumber = & $wtSay { chatq 3 -Worktree }
    $wtEvery = & $wtSay { chatq -New $wtRepo -Prompt 'x' -Every 2h -Worktree }
}
finally { Remove-Item env:GIT_CEILING_DIRECTORIES -EA SilentlyContinue }
$wtOldWhy = "-Worktree is for a new chat - chatq -New <folder> -Worktree. An existing chat is filed under the folder it runs in, so it cannot move to a worktree and stay the same chat; nothing queued"
Check 'chatq -Worktree is refused without a repository, without a commit, for a folder not in HEAD, for an existing chat, alone, by number and with -Every: each said, nothing queued' (
    $wtNoRepo -like "*$newDir is not in a git repository - -Worktree needs one; nothing queued*" -and
    $wtNoCommit -like "*the repository at * has no commit yet - a worktree starts from one; nothing queued*" -and
    $wtUntracked -like '*scratch is not in HEAD (untracked or ignored here) - a worktree holds HEAD''s files only; nothing queued*' -and
    $wtOldChat -like "*$wtOldWhy*" -and $wtAlone -like "*$wtOldWhy*" -and $wtNumber -like "*$wtOldWhy*" -and
    $wtEvery -like '*-Every repeats a prompt for an existing chat*nothing queued*' -and @(Get-ChatqJobs).Count -eq $wtN0) "$wtNoRepo | $wtNoCommit | $wtUntracked | $wtOldChat | $wtAlone | $wtNumber | $wtEvery"

# queued on a repo with changes: said, and the job holds where it starts from
[System.IO.File]::WriteAllText((Join-Path $wtRepo 'a.txt'), "two`n", $utf8)
[System.IO.File]::WriteAllText((Join-Path $wtRepo 'untracked.txt'), "u`n", $utf8)
$wtStatus0 = (@(& git -C $wtRepo status --porcelain) -join '|')
try {
    $wtWhatIf = & $wtSay { chatq -New $wtRepo -Prompt 'x' -Worktree -WhatIf }
    $wtQueued = & $wtSay { chatq -New $wtRepo 'Fix parser' -Prompt 'make the parser tests pass' -Worktree }
}
finally { ${function:Start-ChatqWatcher} = $cnWatch }
$wj = @(Get-ChatqJobs | Where-Object { $_.title -eq 'Fix parser' })[0]
Check 'chatq -New -Worktree says where it starts from and that the changes here stay out; the job holds its folder and repo, no branch yet, its cwd the folder; -WhatIf queues nothing' (
    $wtWhatIf -like '*in a worktree of its own: a new branch chatq/<n>-<name> from HEAD of main (*now), beside the repo in *app.chatq-worktrees*-WhatIf: nothing queued*' -and
    $wtQueued -like '*its 2 uncommitted changes here stay out of it - it starts from HEAD*' -and
    $wtQueued -like '*it runs in a worktree of its own - chatqlist names the branch once it is made*' -and
    $wj -and $wj.kind -eq 'new' -and $wj.cwd -eq $wtRepo -and $wj.worktree.from -eq $wtRepo -and $wj.worktree.repo -eq $wtRepo -and $wj.worktree.sub -eq '' -and
    -not $wj.worktree.PSObject.Properties['branch'] -and @(Get-ChatqJobs | Where-Object { $_.kind -eq 'new' -and $_.worktree }).Count -eq 1) "$wtWhatIf | $wtQueued | $($wj | ConvertTo-Json -Compress -Depth 4)"
$wtListOpen = (& { Write-ChatqList } 6>&1 | Out-String -Width 400)
Check 'chatqlist says a job waits for a worktree of its own' ($wtListOpen -like '*in a new worktree*') $wtListOpen

# a run (chatqd's) is what makes a job's worktree and its chat; here git makes
# them the same way, and the job, the chat and data/worktrees.json are written
# as a run leaves them. -NoChat: a run that failed before the chat existed
$wtMake = {
    param($Job, [string]$Slug, [string]$State = 'done', [switch]$NoChat, $Copied = @())
    $j = Find-ChatqJob $Job.id -Exact
    $repo = [string]$j.worktree.repo
    $name = "$($j.seq)-$Slug"
    $path = Join-Path "$repo.chatq-worktrees" $name
    $head = (& git -C $repo rev-parse HEAD) | Select-Object -First 1
    & git -C $repo worktree add -q -b "chatq/$name" $path HEAD
    $cwd = if ($j.worktree.sub) { Join-Path $path $j.worktree.sub } else { $path }
    $chat = Join-Path (Join-Path (Join-Path $claudeHome 'projects') (Get-Slug $cwd)) "$($j.sessionId).jsonl"
    if (-not $NoChat) { $chat = New-FakeChat $cwd $j.sessionId $j.title 1 @('x') }
    $made = (Get-Date).ToUniversalTime().ToString('o')
    Set-ChatqProp $j 'cwd' $cwd
    Set-ChatqProp $j 'path' $chat
    Set-ChatqProp $j 'group' (Get-Slug $cwd)
    Set-ChatqProp $j 'worktree' ([pscustomobject][ordered]@{ from = $j.worktree.from; repo = $repo; sub = $j.worktree.sub; branch = "chatq/$name"; path = $path; base = $head; baseRef = 'main'; madeAt = $made })
    Set-ChatqProp $j 'state' $State
    if ($State -eq 'done') { Set-ChatqProp $j 'endedAt' $made }
    $null = Save-ChatqJob $j -Existing
    $all = [ordered]@{}
    if (Test-Path -LiteralPath $script:ChatqWorktreesPath) {
        foreach ($p in ([System.IO.File]::ReadAllText($script:ChatqWorktreesPath, $utf8) | ConvertFrom-Json).PSObject.Properties) { $all[$p.Name] = $p.Value }
    }
    $all[$path] = [ordered]@{ repo = $repo; branch = "chatq/$name"; base = $head; jobId = $j.id; seq = $j.seq; title = $j.title; sessionId = $j.sessionId; madeAt = $made; copied = @($Copied) }
    Save-ChatqJson $script:ChatqWorktreesPath $all
    Find-ChatqJob $j.id -Exact
}
$wtState = {
    param($Job, [string]$State)
    $f = Find-ChatqJob $Job.id -Exact
    Set-ChatqProp $f 'state' $State
    $null = Save-ChatqJob $f -Existing
}
$wtEntries = { if (Test-Path -LiteralPath $script:ChatqWorktreesPath) { @(([System.IO.File]::ReadAllText($script:ChatqWorktreesPath, $utf8) | ConvertFrom-Json).PSObject.Properties) } else { @() } }

$wj = & $wtMake $wj 'fix-parser'
$wtName = "$($wj.seq)-fix-parser"
$wtPath = Join-Path $wtHomeDir $wtName
$wtListDone = (& { Write-ChatqList } 6>&1 | Out-String -Width 400)
$wtListWt = (chatqlist -Worktrees 6>&1 | Out-String -Width 400)
Check 'chatqlist names the branch on the finished job, and chatqlist -Worktrees lists the worktree with what it holds' (
    $wtListDone -like "*#$($wj.seq) Fix parser $($script:ChatqDot) branch chatq/$wtName*" -and
    $wtListWt -like "*#$($wj.seq) chatq/$wtName  no commits, clean  done  $wtPath*" -and $wtListWt -like '*chatqrm -Worktrees removes those of finished jobs*') "$wtListDone | $wtListWt"
# work left in it
[System.IO.File]::WriteAllText((Join-Path $wtPath 'b.txt'), "b`n", $utf8)
& git -C $wtPath add b.txt
& git -C $wtPath @wtId commit -q -m 'work'
[System.IO.File]::WriteAllText((Join-Path $wtPath 'c.txt'), "c`n", $utf8)

# a folder under the repo's top, and a repo a job's worktree was never made for
${function:Start-ChatqWatcher} = { param([string]$Wake) $true }
try {
    $null = & $wtSay { chatq -New (Join-Path $wtRepo 'native') 'In native' -Prompt 'work in native' -Worktree }
    $null = & $wtSay { chatq -New $wtRepo 'Taken name' -Prompt 'x' -Worktree }
}
finally { ${function:Start-ChatqWatcher} = $cnWatch }
$wn = @(Get-ChatqJobs | Where-Object { $_.title -eq 'In native' })[0]
Check 'a job for a folder under the repo''s top holds that folder of it' (
    $wn -and $wn.worktree.sub -eq 'native' -and $wn.worktree.repo -eq $wtRepo -and $wn.worktree.from -eq (Join-Path $wtRepo 'native')) "$($wn | ConvertTo-Json -Compress -Depth 4)"
$wn = & $wtMake $wn 'in-native'
$wk = @(Get-ChatqJobs | Where-Object { $_.title -eq 'Taken name' })[0]
$wk = & $wtMake $wk 'taken-name-2'
$wtConfJob = (New-ChatqJob -Kind new -Cwd $wtConf -Prompt 'conflict' -Title 'Conflict' -Set @{ worktree = [pscustomobject][ordered]@{ from = $wtConf; repo = $wtConf; sub = '' } }).Job
Check 'the alert words: done, failed and needs input end with the branch once the worktree is made; nothing before, nothing for another event' (
    (Format-ChatqWorktreeSay 'done' $wj) -eq " $($script:ChatqDot) branch chatq/$wtName" -and (Format-ChatqWorktreeSay 'failed' $wj) -eq " $($script:ChatqDot) branch chatq/$wtName" -and
    (Format-ChatqWorktreeSay 'needs input' $wj) -eq " $($script:ChatqDot) branch chatq/$wtName" -and (Format-ChatqWorktreeSay 'started' $wj) -eq '' -and
    (Format-ChatqWorktreeSay 'done' $wtConfJob) -eq '' -and (Format-ChatqWorktreeSay 'done' $null) -eq '')

# chatqrm <n>: the job goes, its worktree stays
$wtRmSay = (chatqrm $wk.id 6>&1 | Out-String -Width 400)
Check 'chatqrm of a job in a worktree says the worktree stays, with its branch and folder' (
    $wtRmSay -like "*its worktree stays: branch chatq/$($wk.seq)-taken-name-2 in * - chatqrm -Worktrees removes it once clean*") $wtRmSay


# chatqrm -Worktrees, one case each. wj: a commit and a change -> kept for the
# change, then removed with its branch kept for the commit. wk: its job gone,
# no commits, clean -> removed, branch deleted. wn: queued again -> kept, then
# its job removed and its folder deleted by hand -> pruned, branch deleted.
& $wtState $wn 'queued'
$wtKeepSay = (chatqrm -Worktrees *>&1 | ForEach-Object { "$_" } | Out-String -Width 400)
Check 'chatqrm -Worktrees keeps a worktree with an uncommitted change, saying how many and where, and one whose job is queued; removes the clean one and deletes its branch, which had no commits' (
    $wtKeepSay -like "*kept #$($wj.seq) chatq/${wtName}: 1 uncommitted change - commit or discard them in $wtPath*" -and
    $wtKeepSay -like "*kept #$($wn.seq) $($wn.worktree.branch): its job is still queued*" -and (Test-Path -LiteralPath $wn.worktree.path) -and
    $wtKeepSay -like "*removed worktree #$($wk.seq) chatq/$($wk.seq)-taken-name-2 - branch deleted, it had no commits*" -and
    -not (Test-Path -LiteralPath $wk.worktree.path) -and (Test-Path -LiteralPath $wtPath) -and
    -not (& git -C $wtRepo branch --list "chatq/$($wk.seq)-taken-name-2")) $wtKeepSay
Remove-Item -LiteralPath (Join-Path $wtPath 'c.txt') -Force
$null = Remove-ChatqJob (Find-ChatqJob $wn.id) 'test'
# the folder deleted by hand: pruned, the branch (no commits) deleted
Remove-Item -LiteralPath $wn.worktree.path -Recurse -Force
$wtDoneSay = (chatqrm -Worktrees *>&1 | ForEach-Object { "$_" } | Out-String -Width 400)
Check 'chatqrm -Worktrees removes a clean one whose branch has a commit and keeps that branch; prunes one whose folder was deleted' (
    $wtDoneSay -like "*removed worktree #$($wj.seq) chatq/$wtName - branch chatq/$wtName kept: 1 commit*" -and -not (Test-Path -LiteralPath $wtPath) -and
    (& git -C $wtRepo branch --list "chatq/$wtName") -and $wtDoneSay -like "*#$($wn.seq) $($wn.worktree.branch): its folder was gone - pruned, dropped from chatqlist -Worktrees; branch deleted, it had no commits*" -and
    (& $wtEntries).Count -eq 0 -and -not (Test-Path -LiteralPath $wtHomeDir)) "$wtDoneSay | $((& $wtEntries).Count) $(Test-Path -LiteralPath $wtHomeDir)"
$wtNone = (chatqrm -Worktrees *>&1 | ForEach-Object { "$_" } | Out-String -Width 400)
$wtNoneList = (chatqlist -Worktrees 6>&1 | Out-String -Width 400)
Check 'with none left both say so' ($wtNone -like "*no worktrees of chatq's*" -and $wtNoneList -like "*no worktrees of chatq's - chatq -New <folder> -Worktree makes one*") "$wtNone | $wtNoneList"
foreach ($x in $wj, $wk, $wn, $wtConfJob) { $f = Find-ChatqJob $x.id -Exact; if ($f) { $null = Remove-ChatqJob $f 'test' } }

# the second round: a later job of the chat; the editor path; a detached HEAD;
# a folder of another chatq worktree
$wtQueue = {
    param([string]$Dir, [string]$Title)
    ${function:Start-ChatqWatcher} = { param([string]$Wake) $true }
    try { $script:WtQueuedSay = (& $wtSay { chatq -New $Dir $Title -Prompt 'x' -Worktree }) } finally { ${function:Start-ChatqWatcher} = $cnWatch }
    @(Get-ChatqJobs | Where-Object { $_.title -eq $Title })[0]
}
$wl2 = & $wtMake (& $wtQueue $wtRepo 'Retried') 'retried'
$wlJ = $wl2
$wlBranch = "chatq/$($wlJ.seq)-retried"
& $wtState $wlJ 'queued'
$wlOpenList = (& { Write-ChatqList } 6>&1 | Out-String -Width 400)
& $wtState $wlJ 'done'
Check 'chatqlist names the branch of an open job whose worktree is made, not "in a new worktree"' ($wlOpenList -like "*branch $wlBranch*" -and $wlOpenList -notlike '*in a new worktree*') $wlOpenList

# a folder inside another chatq worktree: the job still holds the main checkout
$wlLink = & $wtQueue $wl2.worktree.path 'From a linked one'
Check 'a folder inside a chatq worktree: the job holds its repo as the main checkout' ($wlLink.worktree.repo -eq $wtRepo -and $wlLink.worktree.from -eq $wl2.worktree.path) "$($wlLink | ConvertTo-Json -Compress -Depth 4)"
$wlLink = & $wtMake $wlLink 'from-a-linked-one'

# a detached HEAD: allowed, said so
& git -C $wtRepo checkout -q --detach
$wlDet = & $wtQueue $wtRepo 'Detached one'
$wlDetSay = $script:WtQueuedSay
& git -C $wtRepo checkout -q main
Check 'a detached HEAD is a base too: said when queued' ($wlDet -and $wlDetSay -like '*from a detached HEAD (*') $wlDetSay
$wlDet = & $wtMake $wlDet 'detached-one'

# no -Prompt: the editor path keeps the worktree too
Set-CliEditor 'from the tab'
${function:Start-ChatqWatcher} = { param([string]$Wake) $true }
try { $null = & $wtSay { chatq -New $wtRepo 'Edited wt' -Worktree } }
finally { Clear-CliEditor; ${function:Start-ChatqWatcher} = $cnWatch }
$wlEd = @(Get-ChatqJobs | Where-Object { $_.title -eq 'Edited wt' })[0]
Check 'chatq -New -Worktree with no -Prompt: the job the editor tab makes holds its worktree' (
    $wlEd -and (Read-ChatqPrompt $wlEd) -eq 'from the tab' -and $wlEd.worktree.from -eq $wtRepo -and $wlEd.worktree.repo -eq $wtRepo) "$($wlEd | ConvertTo-Json -Compress -Depth 4)"
$null = Remove-ChatqJob (Find-ChatqJob $wlEd.id) 'test'

# chatqrm -Worktrees with a later job of the chat: the first job gone, a
# follow-up alone holds the worktree while it waits, runs or asks
[System.IO.File]::AppendAllText((Join-Path $wtRepo '.git\info\exclude'), "*.log`n", $utf8)
[System.IO.File]::WriteAllText((Join-Path $wl2.worktree.path 'scratch.log'), "x`n", $utf8)
$wlRow = Get-ChatqRowById $wl2.sessionId -Path $wl2.path
$wlF = (New-ChatqJob -Row $wlRow -Prompt 'more' -Rule 'picked').Job
$null = Remove-ChatqJob (Find-ChatqJob $wlJ.id) 'test'
$wlHeld = @{}
foreach ($s in 'queued', 'running', 'needs-input') {
    $f = Find-ChatqJob $wlF.id
    Set-ChatqProp $f 'state' $s
    $null = Save-ChatqJob $f -Existing
    $wlHeld[$s] = (chatqrm -Worktrees *>&1 | ForEach-Object { "$_" } | Out-String -Width 400)
}
$wlTag = "#$($wlJ.seq) $wlBranch"
Check 'chatqrm -Worktrees keeps a worktree for a later job of its chat that is queued, running or needs input, though the job that made it is gone' (
    $wlHeld['queued'] -like "*kept ${wlTag}: job #$($wlF.seq) of its chat is still queued*" -and $wlHeld['running'] -like "*kept ${wlTag}: job #$($wlF.seq) of its chat is still running*" -and
    $wlHeld['needs-input'] -like "*kept ${wlTag}: job #$($wlF.seq) of its chat needs input*" -and (Test-Path -LiteralPath $wl2.worktree.path) -and
    $wlHeld['queued'] -like "*removed worktree #$($wlLink.seq) $($wlLink.worktree.branch)*" -and $wlHeld['queued'] -like "*removed worktree #$($wlDet.seq) $($wlDet.worktree.branch)*") ($wlHeld.Values -join ' | ')
$f = Find-ChatqJob $wlF.id
Set-ChatqProp $f 'state' 'done'
$null = Save-ChatqJob $f -Existing
# chatq-cli reads the registry itself: an entry of the chat's, held by a node
# that idles, stopped here by its own id
$wlNode = Start-Process -FilePath (Get-Command node).Source -ArgumentList '-e', 'setInterval(function(){},1000)' -PassThru -WindowStyle Hidden
New-ChatqDir (Join-Path $script:ChatClaudeHome 'sessions')
$wlReg = Join-Path (Join-Path $script:ChatClaudeHome 'sessions') "$($wlNode.Id).json"
try {
    Save-ChatqJson $wlReg ([ordered]@{ pid = $wlNode.Id; sessionId = [string]$wl2.sessionId; cwd = $wl2.cwd; startedAt = [DateTimeOffset]::new($wlNode.StartTime).ToUnixTimeMilliseconds()
            procStart = [string]$wlNode.StartTime.ToFileTimeUtc(); kind = 'interactive'; status = 'idle' })
    $wlLive = (chatqrm -Worktrees *>&1 | ForEach-Object { "$_" } | Out-String -Width 400)
}
finally { Remove-Item -LiteralPath $wlReg -Force -EA SilentlyContinue; Stop-Process -Id $wlNode.Id -Force -EA SilentlyContinue }
Check 'chatqrm -Worktrees keeps a worktree whose chat is open' ($wlLive -like "*kept ${wlTag}: its chat is open*" -and (Test-Path -LiteralPath $wl2.worktree.path)) $wlLive
# a failed later job of a chat that exists is no reason; the ignored file is said
$f = Find-ChatqJob $wlF.id
Set-ChatqProp $f 'state' 'failed'
$null = Save-ChatqJob $f -Existing
$wlGone = (chatqrm -Worktrees *>&1 | ForEach-Object { "$_" } | Out-String -Width 400)
Check 'chatqrm -Worktrees removes it once that job is over, and says the ignored file went with the folder' (
    $wlGone -like "*removed worktree ${wlTag} - branch deleted, it had no commits; 1 ignored path went with it*" -and -not (Test-Path -LiteralPath $wl2.worktree.path)) $wlGone
$null = Remove-ChatqJob (Find-ChatqJob $wlF.id) 'test'


# a job that failed before its chat was made keeps its worktree; once it is
# over and its folder gone, the entry is pruned
$wlL = & $wtMake (& $wtQueue $wtRepo 'Lost folder') 'lost-folder' 'failed' -NoChat
$wlKeep = (chatqrm -Worktrees *>&1 | ForEach-Object { "$_" } | Out-String -Width 400)
Check 'chatqrm -Worktrees keeps the worktree of a job that failed before its chat was made, saying chatqrun sends it again there' (
    $wlKeep -like "*kept #$($wlL.seq) $($wlL.worktree.branch): its job failed before its chat was made - chatqrun $($wlL.seq) sends it again there*" -and (Test-Path -LiteralPath $wlL.worktree.path)) $wlKeep
Remove-Item -LiteralPath $wlL.worktree.path -Recurse -Force
& $wtState $wlL 'done'
$wlAll = (chatqrm -Worktrees *>&1 | ForEach-Object { "$_" } | Out-String -Width 400)
Check 'chatqrm -Worktrees clears the rest: the folder-gone one pruned, the others removed, nothing left in data/worktrees.json or beside the repo' (
    $wlAll -like "*#$($wlL.seq) $($wlL.worktree.branch): its folder was gone - pruned*" -and (& $wtEntries).Count -eq 0 -and -not (Test-Path -LiteralPath $wtHomeDir)) $wlAll
# the options it refuses next to it, and none for it alone
$wlOpt1 = (chatqrm -Worktrees *>&1 | ForEach-Object { "$_" } | Out-String -Width 400)
$wlOpt2 = (chatqrm 3 -Worktrees *>&1 | ForEach-Object { "$_" } | Out-String -Width 400)
$wlOpt3 = (chatqrm -Worktrees -Force *>&1 | ForEach-Object { "$_" } | Out-String -Width 400)
$wlOpt4 = (chatqrm -Worktrees -Finished *>&1 | ForEach-Object { "$_" } | Out-String -Width 400)
$wlOn = '*-Worktrees removes worktrees and nothing else - run it on its own*'
Check 'chatqrm -Worktrees on its own runs; with a job number, -Force or -Finished it is refused' (
    $wlOpt1 -notlike $wlOn -and $wlOpt2 -like $wlOn -and $wlOpt3 -like $wlOn -and $wlOpt4 -like $wlOn) "$wlOpt1 | $wlOpt2 | $wlOpt3 | $wlOpt4"
$wlCheat = (Write-ChatqCheatSheet 6>&1 | Out-String -Width 400)
Check 'the cheat sheet names -Worktree and chatqrm -Worktrees' ($wlCheat.Contains('chatq -New <folder> -Worktree [-Prompt s]') -and $wlCheat.Contains('chatqrm -Worktrees')) $wlCheat
foreach ($x in $wlJ, $wlLink, $wlDet, $wlL) { $f = Find-ChatqJob $x.id -Exact; if ($f) { $null = Remove-ChatqJob $f 'test' } }

# .worktreeinclude, in a repo of its own with a space in its name: chatqrm
# -Worktrees over what a run copied in (data/worktrees.json's copied list),
# names with spaces and Hangul kept, a junction out of the repo beside them
$wiRepo = Join-Path $wtRoot 'in c'
$wiOut = Join-Path $wtRoot 'elsewhere'
$wiKo = U '\uD55C\uAE00 \uC124\uC815'
foreach ($d in $wiRepo, $wiOut, (Join-Path $wiRepo 'sub'), (Join-Path $wiRepo 'secrets'), (Join-Path $wiRepo 'with space'), (Join-Path $wiRepo $wiKo)) { $null = New-Item -ItemType Directory -Path $d -Force }
& git -c init.defaultBranch=main init -q $wiRepo
& git -C $wiRepo config core.autocrlf false
$wiW = { param([string]$Rel, [string]$Text) [System.IO.File]::WriteAllText((Join-Path $wiRepo $Rel), $Text, $utf8) }
& $wiW '.gitignore' ".env`nsecrets/`nwith space/`n$wiKo/`nlinked/`n"
& $wiW 'tracked.txt' "committed`n"
& git -C $wiRepo add .gitignore tracked.txt
& git -C $wiRepo @wtId commit -q -m seed
$wiFiles = @('.env', 'sub\.env', 'secrets\s.json', 'with space\a b.txt', "$wiKo\$wiKo .env")
foreach ($f in $wiFiles) { & $wiW $f "secret $f`n" }
[System.IO.File]::WriteAllText((Join-Path $wiOut 'out.txt'), "outside`n", $utf8)
$null = New-Item -ItemType Junction -Path (Join-Path $wiRepo 'linked') -Target $wiOut
$wiJob = (New-ChatqJob -Kind new -Cwd $wiRepo -Prompt 'x' -Title 'Included' -Set @{ worktree = [pscustomobject][ordered]@{ from = $wiRepo; repo = $wiRepo; sub = '' } }).Job
$wiSha = [System.Security.Cryptography.SHA256]::Create()
$wiCopied = @(foreach ($f in $wiFiles) { [ordered]@{ file = $f; sha256 = [Convert]::ToBase64String($wiSha.ComputeHash([System.IO.File]::ReadAllBytes((Join-Path $wiRepo $f)))) } })
$wiJob = & $wtMake $wiJob 'included' -Copied $wiCopied
$wiAt = [string]$wiJob.worktree.path
foreach ($f in $wiFiles) {
    $null = New-Item -ItemType Directory -Path (Split-Path (Join-Path $wiAt $f) -Parent) -Force
    Copy-Item -LiteralPath (Join-Path $wiRepo $f) -Destination (Join-Path $wiAt $f)
}
$wiRead = { param([string]$Rel) $p = Join-Path $wiAt $Rel; if (Test-Path -LiteralPath $p) { [System.IO.File]::ReadAllText($p, $utf8) } else { $null } }
$null = Remove-ChatqJob (Find-ChatqJob $wiJob.id) 'test'
[System.IO.File]::WriteAllText((Join-Path $wiAt "$wiKo\$wiKo .env"), "edited in the worktree`n", $utf8)
$wiSay = (chatqrm -Worktrees *>&1 | ForEach-Object { "$_" } | Out-String -Width 400)
Check 'chatqrm -Worktrees keeps a worktree whose copied file was changed there, naming it' (
    $wiSay -like "*kept #$($wiJob.seq) *: 1 file .worktreeinclude copied in has changed ($wiKo\$wiKo .env) - *$wiAt*" -and
    (& $wiRead "$wiKo\$wiKo .env") -ceq "edited in the worktree`n" -and (Test-Path -LiteralPath (Join-Path $wiAt '.env'))) $wiSay
[System.IO.File]::WriteAllText((Join-Path $wiAt "$wiKo\$wiKo .env"), "secret $wiKo\$wiKo .env`n", $utf8)
Remove-Item -LiteralPath (Join-Path $wiAt 'sub\.env') -Force
$wiSay2 = (chatqrm -Worktrees *>&1 | ForEach-Object { "$_" } | Out-String -Width 400)
Check 'with the copies unchanged, or deleted there, it is removed; the files in the repo and past the junction stay' (
    $wiSay2 -like "*removed worktree #$($wiJob.seq) *" -and -not (Test-Path -LiteralPath $wiAt) -and
    [System.IO.File]::ReadAllText((Join-Path $wiRepo '.env'), $utf8) -ceq "secret .env`n" -and (Test-Path -LiteralPath (Join-Path $wiOut 'out.txt'))) $wiSay2
# the junction goes first: Windows PowerShell's Remove-Item -Recurse walks into one
[System.IO.Directory]::Delete((Join-Path $wiRepo 'linked'), $false)

# chatclean lists again what nothing else will: a chat hidden before 0.8.1,
# neither run into nor opened since. Held while in use; a side transcript,
# which Claude Code never lists, left as it is; a second pass adds nothing
$epl = { param($v) '{"type":"user","entrypoint":"' + $v + '","message":{"role":"user","content":"x"}}' + "`n" }
$ccListed = { param($sid) '{"type":"chatq-listed","entrypoint":"claude-vscode","sessionId":"' + $sid + '"}' }
$ccHidId = 'c1c1c1c1-0000-4000-8000-00000000c1c1'
$ccBusyId = 'c2c2c2c2-0000-4000-8000-00000000c2c2'
$ccSideId = 'c3c3c3c3-0000-4000-8000-00000000c3c3'
$ccPaths = foreach ($x in @(@($ccHidId, 'hidden before 0.8.1'), @($ccBusyId, 'hidden and in use'), @($ccSideId, 'a side transcript'))) {
    $f = New-FakeChat $newDir $x[0] $x[1] 2 @(('A' * 70000), 'and then')
    [System.IO.File]::AppendAllText($f, (& $epl 'sdk-cli'), $utf8)
    $f
}
$ccSide = $ccPaths[2]
[System.IO.File]::WriteAllText($ccSide, ([System.IO.File]::ReadAllText($ccSide, $utf8) -replace '"isSidechain":false', '"isSidechain":true'), $utf8)
$ccBusyBytes = [System.IO.File]::ReadAllBytes($ccPaths[1])
$ccSideBytes = [System.IO.File]::ReadAllBytes($ccSide)
$ccLines = { param($out, $head) @($out -split "`r?`n" | Where-Object { $_ -like "*$head*" }) -join "`n" }
Set-CliChat 4401 $ccBusyId 'busy'
try { $cc1 = (chatclean -Provider claude *>&1 | Out-String) }
finally { Clear-CliChat }
Check 'chatclean: a chat hidden by its tail, never run into or opened since, is listed again; one in use held, untouched, and said; a side transcript passed over' (
    $cc1 -like '*listed again in Claude Code: hidden before 0.8.1*' -and $cc1 -notlike '*listed again in Claude Code: hidden and in use*' -and
    (& $ccLines $cc1 'in use now') -like '*hidden and in use*' -and $cc1 -notlike '*a side transcript*' -and
    @([System.IO.File]::ReadAllLines($ccPaths[0], $utf8))[-1] -ceq (& $ccListed $ccHidId) -and
    [Convert]::ToBase64String([System.IO.File]::ReadAllBytes($ccPaths[1])) -eq [Convert]::ToBase64String($ccBusyBytes) -and
    [Convert]::ToBase64String([System.IO.File]::ReadAllBytes($ccSide)) -eq [Convert]::ToBase64String($ccSideBytes)) $cc1
$cc2 = (chatclean -Provider claude *>&1 | Out-String)
Check 'chatclean lists it again once idle, and says so by its title; the one already listed gains no second line' (
    $cc2 -like '*listed again in Claude Code: hidden and in use*' -and $cc2 -notlike '*listed again in Claude Code: hidden before*' -and
    @([System.IO.File]::ReadAllLines($ccPaths[1], $utf8))[-1] -ceq (& $ccListed $ccBusyId)) $cc2
Remove-Item -LiteralPath $ccPaths -Force -EA SilentlyContinue
