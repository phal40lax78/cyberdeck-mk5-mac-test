# tests/sections/permit.ps1: dot-sourced by tests/run-tests.ps1 in its turn,
# never on its own - it uses what the runner and the sections before it set.
#
# Permission prompts asked on the phone, the part PowerShell keeps
# (src/permit.ps1): the sealed card and its links, the alert and its entry,
# whether a run can ask, the queue message, the switches and Codex's and
# Copilot CLI's hook files. The bridge, the watcher's ticks and the phone's
# answers are chatqd's, and tested there. No real network. Everything changed
# is put back at the end.

Section 'permissions from the phone'
$pmCfgWas = Read-TestFile $script:ChatqConfigPath
$pmWas = @{ Spawn = $script:ChatqSpawn; Join = $script:ChatqJoinSeam; Idle = $script:ChatqIdleSeam }
$script:ChatqIdleSeam = 99999
$script:ChatqSpawn = { $true }
$env:CHATQ_WATCHER = '1'
$script:PmJoins = [System.Collections.Generic.List[string]]::new()
$script:ChatqJoinSeam = { param($u) $script:PmJoins.Add($u); $null }
Remove-Item -LiteralPath $script:ChatqReplyPath -Force -EA SilentlyContinue
# a phone paired, Join to reach it, permits on; secrets as a config without
# encryption holds them
$pmSecret = { param([string]$s) [pscustomobject]@{ protected = $false; value = $s } }
$pmD = [byte[]](New-ChatqRandomBytes 32)
$pmKey = ConvertTo-ChatqB64Url $pmD
$pmCfg = [pscustomobject]@{
    join = [pscustomobject]@{ apiKey = (& $pmSecret '0123456789abcdef0123456789abcdef'); device = 'group.phone' }
    reply = [pscustomobject]@{ on = $true; topic = (& $pmSecret 'chatq-permittestpermittestpe'); key = (& $pmSecret $pmKey); phone = 'Test phone' }
    permit = [pscustomobject]@{ on = $true }
}
Save-ChatqJson $script:ChatqConfigPath $pmCfg
$pmHan = U '\uD55C\uAE00'

# --- the card, against Node's own crypto ------------------------------------------------
# tests/fixtures/card-vector.json, made by tests/fixtures/make-card-vector.js;
# docs/reply.html opens the same card in tests/reply-page-check.js
$cv = [System.IO.File]::ReadAllText((Join-Path (Join-Path $here 'fixtures') 'card-vector.json'), $utf8) | ConvertFrom-Json
$cvD = ConvertFrom-ChatqB64Url $cv.master
$cvSealed = Protect-ChatqPermitCard -Master $cvD -Aid $cv.aid -Card $cv.card -Iv (ConvertFrom-ChatqB64Url $cv.iv)
Check 'the card vector: sealed byte for byte' ($cvSealed -ceq $cv.sealed) $cvSealed
# a card at its 600 bytes, Hangul all through, in a Join URL with Hangul text
$fakeJob = [pscustomobject]@{ id = 'x'; seq = 12; title = ("Parser $pmHan" * 20); cwd = $projA; provider = 'claude'; sessionId = $idCard; state = 'running' }
$bigHead = '{"v":1,"t":"Bash","w":"'
$bigTail = '","d":"","f":"web","c":"x","n":12,"h":"' + $cv.digest + '","u":1792055400000}'
$bigRoom = 600 - $utf8.GetByteCount($bigHead + $bigTail)
$bigJson = $bigHead + ($pmHan * [Math]::Floor($bigRoom / 6)) + ('x' * ($bigRoom % 6)) + $bigTail
$bigCard = Protect-ChatqPermitCard -Master $pmD -Aid 'abcdefghij' -Card $bigJson
# with the phone's key in the config, so the link carries i= (15 characters of
# the Join URL's 1900) - the card must still come through whole
$bigRc = Get-ChatqReplyConfig
$bigRc.Master = $pmD
$bigLink = Get-ChatqReplyLink $bigRc 'abcdefghij' 'permission' $fakeJob -Card $bigCard
$bigUrl = Get-ChatqJoinUrl '0123456789abcdef0123456789abcdef' 'group.phone' "chatq $([char]0xB7) permission" ((U '\uD55C\uAE00 ') * 300) 2 -Url $bigLink -NotificationId 'chatq-p-abcdefghij' -Icon $script:ChatqJoinIcon -DismissOnTouch
$bigBack = (Get-JoinPush $bigUrl).F['r']
Check 'a card at 600 bytes of UTF-8 stays under ~950 characters, and a Join URL with it and Hangul text stays within 1900, the card whole' (
    $utf8.GetByteCount($bigJson) -eq 600 -and $bigCard.Length -le 950 -and $bigUrl.Length -le 1900 -and $bigBack -ceq $bigCard -and ($bigJson | ConvertFrom-Json).h -eq $cv.digest -and $bigLink -like '*#v=2&a=abcdefghij&i=*' -and $bigUrl -like '*%26i%3D*') "$($utf8.GetByteCount($bigJson)) bytes, card $($bigCard.Length), url $($bigUrl.Length)"
# a push from inside a run (-Quick) never waits on the quiet hours' summary,
# which goes as an ordinary alert: its command, three tries a channel
$hsWas = ${function:Send-ChatqHeldSummary}
$hwWas = ${function:Test-ChatqHeldWaiting}
$script:PmSummaries = 0
${function:Send-ChatqHeldSummary} = { $script:PmSummaries++; $true }
${function:Test-ChatqHeldWaiting} = { $true }
try {
    $null = Send-ChatqAlert 'reply' 'from inside a run' 1 -Loud -Quick
    $sumQuick = $script:PmSummaries
    $null = Send-ChatqAlert 'reply' 'an ordinary one' 1 -Loud
    $sumPlain = $script:PmSummaries
}
finally { ${function:Send-ChatqHeldSummary} = $hsWas; ${function:Test-ChatqHeldWaiting} = $hwWas }
Check 'held alerts waiting: a -Quick push goes without sending their summary first; the next ordinary alert sends it' ($sumQuick -eq 0 -and $sumPlain -eq 1) "$sumQuick then $sumPlain"
# ntfy over https too, for the buttons: Allow once and Deny only open the
# page, whose card (the same r=) they keep - the tap there answers, sealed
$btnCfg = Get-ChatqConfig
Set-ChatqProp $btnCfg 'ntfy' ([pscustomobject]@{ topic = (& $pmSecret 'chatq-permit-buttons-test-topic'); server = 'https://ntfy.sh' })
Save-ChatqJson $script:ChatqConfigPath $btnCfg
$btnJson = '{"v":1,"t":"Bash","w":"git push origin main","d":"Push the release","h":"' + $cv.digest + '"}'
$btnN0 = $script:Ntfys.Count
try { $btnSent = Send-ChatqAlert 'permission' 'asks to run a command' 2 -Loud -Quick -Job $fakeJob -Card $btnJson -Permit @{ run = 'r'; rid = 'btnaaaaaaa'; digest = $cv.digest; state = 'open' } -Tag 'chatq-p-btnaaaaaaa' }
finally { Save-ChatqJson $script:ChatqConfigPath $pmCfg }
$btnNb = if ($script:Ntfys.Count -gt $btnN0) { $script:Ntfys[$script:Ntfys.Count - 1].Body | ConvertFrom-Json } else { $null }
$btnJoin = Get-JoinPush $script:PmJoins[$script:PmJoins.Count - 1]
Check 'a permission push on ntfy: Allow once and Deny as view buttons on the click link with do=permit and do=refuse, the card the same r= in each; urgent; Join has none' (
    $btnSent -and $btnNb -and $btnNb.click -like '*&e=permission&*&r=chatq1c.*' -and (@($btnNb.actions | ForEach-Object { $_.label }) -join '|') -ceq 'Allow once|Deny' -and
    -not @($btnNb.actions | Where-Object { $_.action -ne 'view' -or $_.clear -ne $true }).Count -and
    @($btnNb.actions)[0].url -ceq "$($btnNb.click)&do=permit" -and @($btnNb.actions)[1].url -ceq "$($btnNb.click)&do=refuse" -and $btnNb.priority -eq 5 -and
    -not $btnJoin.Q.ContainsKey('actions') -and $btnJoin.Q['url'] -notlike '*do=*') $(if ($btnNb) { $btnNb | ConvertTo-Json -Compress -Depth 4 })
# a permission request whose entry cannot be made goes nowhere: a push that
# opens nothing, for a request its sender declines as not sent
$regLock = [System.IO.File]::Open($script:ChatqReplyLockPath, 'OpenOrCreate', 'ReadWrite', 'None')
$regN = $script:PmJoins.Count
try { $regSent = Send-ChatqAlert 'permission' 'asks to run a command' 2 -Loud -Quick -Job $fakeJob -Card $bigCard -Permit @{ run = 'r'; rid = 'regfailaaa'; digest = 'd'; state = 'open' } -Tag 'chatq-p-regfailaaa' }
finally { $regLock.Dispose() }
Check 'a permission request that could not be registered: no push at all, and the reason said' (-not $regSent -and $script:PmJoins.Count -eq $regN -and
    $script:ChatqLastAlertError -eq 'the permission request could not be registered') "$regSent / $($script:PmJoins.Count - $regN) / $($script:ChatqLastAlertError)"

# --- the registry ---------------------------------------------------------------------
$regAt = (Get-Date).ToUniversalTime()
$null = Use-ChatqReplyState { param($st) $st.alerts['permitregx'] = @{ at = $regAt.ToString('o'); expires = $regAt.AddHours(1).ToString('o'); event = 'permission'; uses = 0
        permit = @{ run = 'runrunrunr'; rid = 'ridridridr'; digest = 'dddd'; until = $regAt.AddMinutes(10).ToString('o'); state = 'open'; tool = 'Bash'; toolUseId = 'toolu_1'; asked = $regAt.ToString('o'); answeredAt = $null } } }
$regBack = (Get-ChatqReplyState).alerts['permitregx']['permit']
Check 'an alert''s permit block survives replies.json - its times as UTC strings on either PowerShell' ($regBack -and $regBack.rid -eq 'ridridridr' -and $regBack.state -eq 'open' -and
    $regBack.toolUseId -eq 'toolu_1' -and $regBack.until -is [string] -and $regBack.until -like '*Z' -and (ConvertTo-ChatqDate $regBack.until) -gt (Get-Date).AddMinutes(9)) ($regBack | ConvertTo-Json -Compress)
$null = Use-ChatqReplyState { param($st) $st.alerts.Remove('permitregx') }

# --- the queue message --------------------------------------------------------------------------
# the queue message's default-mode line, as chatq -WhatIf prints it: denied
# with permits off, the phone only when a run would ask it, the denial and its
# reason when on but not ready; Claude only. "Ready" needs a claude CLI new
# enough, or CHATQ_CLAUDE
$ji = { param([string]$Mode, [string]$Target = $idCard)
    $how = @{ Target = $Target; Prompt = 'x'; WhatIf = $true }
    if ($Mode) { $how.Mode = $Mode }
    (chatq @how *>&1 | ForEach-Object { "$_" } | Out-String -Width 1000) }
$cfgNp = Get-ChatqConfig
$cfgNp.reply.PSObject.Properties.Remove('key')
$cfgOff = Get-ChatqConfig
$cfgOff.permit.on = $false
Save-ChatqJson $script:ChatqConfigPath $cfgOff
$jiOff = & $ji 'default'
Save-ChatqJson $script:ChatqConfigPath $pmCfg
$jiOn = & $ji 'default'
Save-ChatqJson $script:ChatqConfigPath $cfgNp
$jiNp = & $ji 'default'
$jiAuto = & $ji 'auto'
$jiCx = & $ji '' 'Codex gitignore thread'
Check 'queue message: permits off says a request that would ask is denied unattended' ($jiOff -like '*anything that would ask is denied unattended - -Mode auto or acceptEdits lets it edit*') $jiOff
Check 'queue message: permits on and ready says such a request goes to the phone, and no denial' ($jiOn -like '*anything that would ask goes to your phone (permissions from the phone on) - -Mode auto or acceptEdits lets it edit*' -and $jiOn -notlike '*denied*') $jiOn
Check 'queue message: permits on but not ready (no phone paired) says denied unattended, with the reason' ($jiNp -like '*anything that would ask is denied unattended (permissions from the phone: no phone is paired, or replies are off) - -Mode auto or acceptEdits lets it edit*' -and $jiNp -notlike '*goes to your phone*') $jiNp
Check 'queue message: a mode that never asks says neither, and a Codex chat gets no such line' ($jiAuto -like '*WhatIf: nothing queued*' -and $jiCx -like '*WhatIf: nothing queued*' -and $jiAuto -notlike '*anything that would ask*' -and $jiCx -notlike '*anything that would ask*') "$jiAuto | $jiCx"

# --- a chat you run yourself: the switch (native/SPEC.md 5.5.9) ----------------------------------
$lpCfg = { param($v) Get-ChatqPermitConfig ([pscustomobject]@{ permit = [pscustomobject]@{ chats = $v } }) }
$lpUnset = Get-ChatqPermitConfig ([pscustomobject]@{ permit = [pscustomobject]@{ on = $true } })
Check 'permit.chats: on by default, and once set for JSON true alone' ($lpUnset.Chats -and -not $lpUnset.ChatsSet -and (& $lpCfg $null).Chats -and (& $lpCfg $true).Chats -and (& $lpCfg $true).ChatsSet -and
    -not (& $lpCfg $false).Chats -and -not (& $lpCfg 'true').Chats -and -not (& $lpCfg 1).Chats) ''

# --- Codex's and Copilot CLI's chats: the switch and their hook files (native/SPEC.md 5.5.9) ------
$ciCfg = { param($v) @(Get-ChatqPermitChatsIn ([pscustomobject]@{ permit = [pscustomobject]@{ chats = $true; chatsIn = $v } })) }
Check 'permit.chatsIn: a list naming codex and copilotcli, nothing else' (
    ((& $ciCfg @('copilotcli', 'codex', 'gemini')) -join ',') -eq 'codex,copilotcli' -and ((& $ciCfg @('codex')) -join ',') -eq 'codex' -and -not (& $ciCfg 'codex') -and -not (& $ciCfg @()) -and
    -not (Get-ChatqPermitChatsIn ([pscustomobject]@{})))

$ciHomes = @{ Cx = $script:ChatCodexHome; Co = $script:ChatCopilotCliHome }
$script:ChatCodexHome = Join-Path $sb 'hookfiles\codex'
$script:ChatCopilotCliHome = Join-Path $sb 'hookfiles\copilot'
$null = New-Item -ItemType Directory -Path $script:ChatCodexHome, $script:ChatCopilotCliHome -Force
$ciCx = Get-ChatqPermitCliFile 'codex'
$ciCo = Get-ChatqPermitCliFile 'copilotcli'
$ciExe = 'C:\chat q\bin\chatqd.exe'
$ciMine = { param($f) @((Read-ChatqJson $f).hooks.PermissionRequest | ForEach-Object { $_.hooks } | Where-Object { $_.command -like '*permit-hook*' }) }
try {
    Check 'no file and nothing to add: nothing written' ((Set-ChatqPermitCliHook 'codex').Ok -and -not (Test-Path -LiteralPath $ciCx))
    $r = Set-ChatqPermitCliHook 'codex' $ciExe
    $h = @(& $ciMine $ciCx)
    Check 'codex, no hooks.json: written with the one entry, its command good in cmd and PowerShell, and taken away again whole' (
        $r.Changed -and $h.Count -eq 1 -and $h[0].timeout -eq 43260 -and $h[0].command -ceq "cmd.exe /d /c call `"$ciExe`" permit-hook --root `"$(([string]$script:ChatRoot).TrimEnd('\').Replace('/', '\'))`" --provider codex" -and
        (Set-ChatqPermitCliHook 'codex').Changed -and -not (Test-Path -LiteralPath $ciCx)) (Read-TestFile $ciCx)
    foreach ($case in @(
            @{ N = 'hooks of the user''s in the same event'; T = "{`n  `"description`": `"mine`",`n  `"hooks`": {`n    `"PermissionRequest`": [`n      {`n        `"matcher`": `"Bash`",`n        `"hooks`": [ { `"type`": `"command`", `"command`": `"a.cmd \`"[`\`"`" } ]`n      }`n    ],`n    `"Stop`": []`n  }`n}`n" }
            @{ N = 'other events alone, CRLF'; T = "{`r`n    `"hooks`": {`r`n        `"Stop`": []`r`n    }`r`n}`r`n" }
            @{ N = 'no hooks at all'; T = "{`n  `"description`": `"d`"`n}`n" }
            @{ N = 'one line'; T = '{"hooks":{"PermissionRequest":[{"hooks":[]}]}}' }
        )) {
        [System.IO.File]::WriteAllText($ciCx, $case.T, $utf8)
        $on = Set-ChatqPermitCliHook 'codex' $ciExe
        $mid = Read-TestFile $ciCx
        $again = Set-ChatqPermitCliHook 'codex' $ciExe
        $n = @(& $ciMine $ciCx).Count
        $bak = Read-TestFile "$ciCx.bak"
        $off = Set-ChatqPermitCliHook 'codex'
        Check "codex, $($case.N): one entry added once, a .bak of the file as it was, and removed to the byte" (
            $on.Changed -and -not $again.Changed -and $n -eq 1 -and $bak -ceq $case.T -and $off.Changed -and (Read-TestFile $ciCx) -ceq $case.T -and
            ($mid.Contains("`r`n") -eq $case.T.Contains("`r`n"))) "$mid / $(Read-TestFile $ciCx)"
    }
    foreach ($bad in '{ "hooks": ', '[1]', '{"hooks":[]}', '{"hooks":{"PermissionRequest":{}}}') {
        $t = "$bad permit-hook"
        if ($bad -ne '{ "hooks": ') { $t = $bad }
        [System.IO.File]::WriteAllText($ciCx, $t, $utf8)
        $r = Set-ChatqPermitCliHook 'codex' $ciExe
        Check "codex, a file that does not read ($bad): left alone and said" (-not $r.Ok -and $r.Why -like '*left alone*' -and (Read-TestFile $ciCx) -ceq $t) "$($r.Why)"
    }
    Remove-Item -LiteralPath $ciCx, "$ciCx.bak" -Force -EA SilentlyContinue
    $r = Set-ChatqPermitCliHook 'copilotcli' $ciExe
    $j = Read-ChatqJson $ciCo
    $e = @($j.hooks.permissionRequest)
    Check 'copilot: a file of chatq''s own, the exe with no shell, kept to bash and powershell' (
        $r.Changed -and $j.version -eq 1 -and $e.Count -eq 1 -and $e[0].exec -ceq $ciExe -and $e[0].timeoutSec -eq 43260 -and $e[0].matcher -ceq 'bash|powershell' -and
        ($e[0].args -join ' ') -like 'permit-hook --root * --provider copilotcli') (Read-TestFile $ciCo)
    Check 'copilot off: the file chatq made goes' ((Set-ChatqPermitCliHook 'copilotcli').Changed -and -not (Test-Path -LiteralPath $ciCo))
    Check 'a folder no command line can carry: refused, nothing written' (
        -not (Set-ChatqPermitCliHook 'codex' 'C:\a&b\chatqd.exe').Ok -and -not (Test-Path -LiteralPath $ciCx))
}
finally { $script:ChatCodexHome = $ciHomes.Cx; $script:ChatCopilotCliHome = $ciHomes.Co }

# --- put it all back ----------------------------------------------------------------------------
Restore-TestFile $script:ChatqConfigPath $pmCfgWas
Remove-Item -LiteralPath $script:ChatqReplyPath -Force -EA SilentlyContinue
$script:ChatqSpawn = $pmWas.Spawn
$script:ChatqJoinSeam = $pmWas.Join
$script:ChatqIdleSeam = $pmWas.Idle
