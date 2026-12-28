# tests/vectors/ask-change.ps1: native/vectors/ask-change.json.
# The setup window's `ask` op and its "permit chats" tick: the real
# Invoke-ChatqPhoneSetupOp ask (src/phone-setup.ps1) over Set-ChatqAskChanges,
# and Set-ChatqPermitChats (src/ask.ps1), with a scripted `claude` that notes
# each command and what config.json said at that moment - the order of CLI
# calls and writes is the contract. And what Sync-ChatqPermitCliHooks does
# with Codex's and Copilot CLI's hook files. chatq_core::askchange is the
# native side, run by native/crates/chatq-core/tests/ask_change_vectors.rs.
#
# input.fail names the command that fails (a prefix of its arguments), its
# exit code and words; input.plugins and input.markets are what the two
# listings print; input.native is the hooks' decision. Windows only, as the
# plugin's other hooks and the setup window are.

function New-NvAkChPair {
    param([bool]$On = $true)
    return [ordered]@{ on = $On; topic = [ordered]@{ value = 'chatq-t'; protected = $false }; key = [ordered]@{ value = ('A' * 43); protected = $false } }
}

function New-NvAkChCase {
    param([string]$Name, [string]$Op, [bool]$On, $Config, [string]$Fail, [int]$FailCode = 1, [string]$FailOut = "boom`nsecond line", [string]$Plugins = '[]', [string]$Markets = '[]', [bool]$Native = $true, [bool]$Saver = $false, [bool]$Managed = $false, [bool]$Mark = $false)
    $in = [ordered]@{ op = $Op; on = $On; config = $Config; plugins = $Plugins; markets = $Markets; native = $Native; saver = $Saver; managed = $Managed; mark = $Mark }
    if ($Fail) { $in['fail'] = [ordered]@{ cmd = $Fail; code = $FailCode; out = $FailOut } }
    return [ordered]@{ name = $Name; input = $in }
}

function New-NvAkChClear {
    param([string]$Name, $Config, $Codex = $null, $Copilot = $null)
    return [ordered]@{ name = $Name; input = [ordered]@{ op = 'clear'; config = $Config; codex = $Codex; copilot = $Copilot } }
}

function Get-NvAkChState {
    # ask.on, ask.manual and permit.chats as config.json has them
    $c = $null
    if (Test-Path -LiteralPath $script:ChatqConfigPath) { try { $c = [System.IO.File]::ReadAllText($script:ChatqConfigPath) | ConvertFrom-Json } catch {} }
    $say = {
        param($block, $key)
        if (-not $c -or -not $c.PSObject.Properties[$block] -or -not $c.$block.PSObject.Properties[$key]) { return 'unset' }
        return ([string]$c.$block.$key).ToLowerInvariant()
    }
    return "on=$(& $say 'ask' 'on') manual=$(& $say 'ask' 'manual') chats=$(& $say 'permit' 'chats')"
}

Register-NvVector -Name 'ask-change' -About 'The setup window''s ask op and its permit chats tick (src/phone-setup.ps1, src/ask.ps1): the lines said, every claude command with what config.json said as it ran, config.json''s ask and permit blocks afterwards, and the plugin''s hooks as written; and whether Sync-ChatqPermitCliHooks would leave Codex''s and Copilot CLI''s hook files alone and say nothing.' -Cases {
    $plain = [ordered]@{}
    $askOff = [ordered]@{ ask = [ordered]@{ on = $false } }
    $paired = [ordered]@{ reply = (New-NvAkChPair); ask = [ordered]@{ on = $false } }
    $there = '[{"id":"chatq-ask@chatq-local","version":"0.0.0-old"}]'
    $elsewhere = '[{"name":"chatq-local","path":"C:\\somewhere\\else"}]'
    New-NvAkChCase 'on' 'ask' $true $askOff
    New-NvAkChCase 'on, a phone paired' 'ask' $true $paired
    New-NvAkChCase 'on over a manual setting' 'ask' $true ([ordered]@{ ask = [ordered]@{ on = $false; manual = $true; waitMinutes = 30 } })
    New-NvAkChCase 'on with no ask block' 'ask' $true $plain
    New-NvAkChCase 'on, powershell hooks' 'ask' $true $askOff -Native $false
    New-NvAkChCase 'on, a plugin there already' 'ask' $true $askOff -Plugins $there
    New-NvAkChCase 'on, a marketplace elsewhere' 'ask' $true $askOff -Markets $elsewhere
    New-NvAkChCase 'on, the policy allows managed hooks only' 'ask' $true $askOff -Managed $true
    New-NvAkChCase 'on, marketplace add fails' 'ask' $true $askOff -Fail 'plugin marketplace add'
    New-NvAkChCase 'on, marketplace remove fails' 'ask' $true $askOff -Markets $elsewhere -Fail 'plugin marketplace remove'
    New-NvAkChCase 'on, install fails' 'ask' $true $askOff -Fail 'plugin install'
    New-NvAkChCase 'on, install fails with no words' 'ask' $true $askOff -Fail 'plugin install' -FailCode 3 -FailOut ''
    New-NvAkChCase 'on, marketplace update fails' 'ask' $true $askOff -Plugins $there -Fail 'plugin marketplace update'
    New-NvAkChCase 'on, update fails' 'ask' $true $askOff -Plugins $there -Fail 'plugin update'
    New-NvAkChCase 'on, the listings fail' 'ask' $true $askOff -Fail 'plugin list'
    New-NvAkChCase 'off, nothing left' 'ask' $false $plain -Mark $true
    New-NvAkChCase 'off, the manual setting' 'ask' $false ([ordered]@{ ask = [ordered]@{ manual = $true } })
    New-NvAkChCase 'off, the checkpoint left' 'ask' $false ([ordered]@{ usage = [ordered]@{ checkpoint = 90 } })
    New-NvAkChCase 'off, the checkpoint left, powershell hooks' 'ask' $false ([ordered]@{ usage = [ordered]@{ checkpoint = 90 } }) -Native $false
    New-NvAkChCase 'off, the token saver left' 'ask' $false $plain -Saver $true
    New-NvAkChCase 'off, approvals left' 'ask' $false ([ordered]@{ permit = [ordered]@{ chats = $true } })
    New-NvAkChCase 'off, all three left' 'ask' $false ([ordered]@{ usage = [ordered]@{ checkpoint = 90 }; permit = [ordered]@{ chats = $true } }) -Saver $true
    New-NvAkChCase 'off, something left and install fails' 'ask' $false ([ordered]@{ usage = [ordered]@{ checkpoint = 90 } }) -Fail 'plugin install'
    New-NvAkChCase 'off, uninstall says not found' 'ask' $false $plain -Fail 'plugin uninstall' -FailOut 'Plugin "chatq-ask" NOT FOUND' -Mark $true
    New-NvAkChCase 'off, uninstall says not installed' 'ask' $false $plain -Fail 'plugin uninstall' -FailOut 'not installed'
    New-NvAkChCase 'off, uninstall fails' 'ask' $false $plain -Fail 'plugin uninstall' -Mark $true
    New-NvAkChCase 'off, uninstall fails with no words' 'ask' $false $plain -Fail 'plugin uninstall' -FailOut ''
    New-NvAkChCase 'off, marketplace remove says not configured' 'ask' $false $plain -Fail 'plugin marketplace remove' -FailOut 'marketplace not configured'
    New-NvAkChCase 'off, marketplace remove fails' 'ask' $false $plain -Fail 'plugin marketplace remove' -Mark $true

    $p = [ordered]@{ ask = [ordered]@{ on = $false }; reply = (New-NvAkChPair) }
    New-NvAkChCase 'permit on' 'permit' $true $p
    New-NvAkChCase 'permit on, beside the question' 'permit' $true ([ordered]@{ reply = (New-NvAkChPair) })
    New-NvAkChCase 'permit on, not paired' 'permit' $true $askOff
    New-NvAkChCase 'permit on, replies off' 'permit' $true ([ordered]@{ ask = [ordered]@{ on = $false }; reply = (New-NvAkChPair $false) })
    New-NvAkChCase 'permit on, no chatqd' 'permit' $true $p -Native $false
    New-NvAkChCase 'permit on, install fails' 'permit' $true $p -Fail 'plugin install'
    New-NvAkChCase 'permit on, managed hooks only' 'permit' $true $p -Managed $true
    New-NvAkChCase 'permit off, nothing left' 'permit' $false ([ordered]@{ ask = [ordered]@{ on = $false }; permit = [ordered]@{ chats = $true; on = $true } }) -Mark $true
    New-NvAkChCase 'permit off, the question left' 'permit' $false ([ordered]@{ permit = [ordered]@{ chats = $true } })
    New-NvAkChCase 'permit off, something left and install fails' 'permit' $false ([ordered]@{ permit = [ordered]@{ chats = $true } }) -Fail 'plugin install'
    New-NvAkChCase 'permit off, uninstall fails' 'permit' $false $askOff -Fail 'plugin uninstall'
    New-NvAkChCase 'permit off with a phone paired and chats never set' 'permit' $false $p

    $none = [ordered]@{ permit = [ordered]@{ chats = $true } }
    New-NvAkChClear 'clear: no files' $none
    New-NvAkChClear 'clear: files with other hooks' $none -Codex '{"hooks":{"PreToolUse":[]}}' -Copilot '{"version":1}'
    New-NvAkChClear 'clear: chatsIn not a list' ([ordered]@{ permit = [ordered]@{ chats = $true; chatsIn = 'codex' } })
    New-NvAkChClear 'clear: chatsIn empty' ([ordered]@{ permit = [ordered]@{ chatsIn = @() } })
    New-NvAkChClear 'clear: chatsIn another name' ([ordered]@{ permit = [ordered]@{ chatsIn = @('gemini') } })
    New-NvAkChClear 'clear: chatsIn names codex' ([ordered]@{ permit = [ordered]@{ chatsIn = @('codex') } })
    New-NvAkChClear 'clear: chatsIn names Copilot CLI, chats off' ([ordered]@{ permit = [ordered]@{ chats = $false; chatsIn = @('CopilotCLI') } })
    New-NvAkChClear 'clear: codex holds the entry' $none -Codex '{"hooks":{"PermissionRequest":[{"hooks":[{"type":"command","command":"cmd.exe /d /c call \"C:\\x\\chatqd.exe\" permit-hook --provider codex","timeout":1}]}]}}'
    New-NvAkChClear 'clear: copilot file broken and naming the hook' $none -Copilot '{ permit-hook'
    New-NvAkChClear 'clear: codex file not UTF-8' $none -Codex @(123, 255, 125)
} -Expect {
    param($In, $Name)
    $dir = Enter-NvData $Name
    $aside = @{ Hooks = $env:CHATQ_ENGINE_HOOKS; Chatqd = $env:CHATQ_CHATQD; Claude = $script:ChatClaudeHome; Codex = $script:ChatCodexHome; Copilot = $script:ChatCopilotCliHome; Seam = $script:ChatqAskCliSeam }
    try {
        $script:ChatClaudeHome = Join-Path $dir 'claude'
        $script:ChatCodexHome = Join-Path $dir 'codex'
        $script:ChatCopilotCliHome = Join-Path $dir 'copilot'
        foreach ($d in $script:ChatClaudeHome, $script:ChatCodexHome, (Join-Path $script:ChatCopilotCliHome 'hooks'), (Split-Path -Parent $script:ChatqConfigPath), $script:ChatqAskDir) { $null = New-Item -ItemType Directory -Path $d -Force }
        [System.IO.File]::WriteAllText($script:ChatqConfigPath, (ConvertTo-NvJson $In.config), (New-Object System.Text.UTF8Encoding $false))
        $env:CHATQ_ENGINE_HOOKS = 'native'
        if ($In.op -eq 'clear' -or $In.native) { $env:CHATQ_CHATQD = 'C:\Users\me\Chat\bin\chatqd.exe' }
        else { $env:CHATQ_ENGINE_HOOKS = 'ps'; Remove-Item env:CHATQ_CHATQD -EA SilentlyContinue }
        function Select-ChatqNativeBinary { param([string]$Ver, [switch]$NoStrike) @{ Exe = $env:CHATQ_CHATQD; Why = ''; Struck = $false } }

        if ($In.op -eq 'clear') {
            $files = @{ (Join-Path $script:ChatCodexHome 'hooks.json') = $In.codex; (Join-Path (Join-Path $script:ChatCopilotCliHome 'hooks') 'chatq-permit.json') = $In.copilot }
            $before = @{}
            foreach ($f in @($files.Keys)) {
                $v = $files[$f]
                if ($null -eq $v) { continue }
                $bytes = if ($v -is [string]) { [System.Text.Encoding]::UTF8.GetBytes($v) } else { [byte[]]@($v) }
                [System.IO.File]::WriteAllBytes($f, $bytes)
                $before[$f] = [Convert]::ToBase64String($bytes)
            }
            $said = @(Sync-ChatqPermitCliHooks)
            $same = $true
            foreach ($f in @($files.Keys)) {
                $now = if (Test-Path -LiteralPath $f) { [Convert]::ToBase64String([System.IO.File]::ReadAllBytes($f)) } else { $null }
                if ($now -cne $before[$f]) { $same = $false }
            }
            return [ordered]@{ clear = [bool](-not $said.Count -and $same) }
        }

        if ($In.saver) {
            $null = New-Item -ItemType Directory -Path (Join-Path $script:ChatqData 'setup') -Force
            [System.IO.File]::WriteAllText((Join-Path (Join-Path $script:ChatqData 'setup') 'choices.json'), '{"format":1,"tokenSaver":"warn"}')
        }
        if ($In.managed) { [System.IO.File]::WriteAllText((Join-Path $script:ChatClaudeHome 'settings.json'), '{"allowManagedHooksOnly": true}') }
        $mark = Join-Path $script:ChatqAskDir 'hook.json'
        if ($In.mark) { [System.IO.File]::WriteAllText($mark, '{"version":"x"}') }

        $trace = [System.Collections.Generic.List[string]]::new()
        $nvIn = $In
        $script:ChatqAskCliSeam = {
            param([string[]]$ArgList)
            $words = @($ArgList)
            if ($words.Count -gt 3 -and $words[2] -eq 'add') { $words[3] = '<plugin>' }
            $line = $words -join ' '
            $trace.Add("$line | $(Get-NvAkChState)")
            $f = $nvIn.PSObject.Properties['fail']
            if ($f -and $line.StartsWith([string]$f.Value.cmd)) { return [pscustomobject]@{ Code = [int]$f.Value.code; Out = [string]$f.Value.out } }
            $out = ''
            if ($line -eq 'plugin list --json') { $out = [string]$nvIn.plugins }
            elseif ($line -eq 'plugin marketplace list --json') { $out = [string]$nvIn.markets }
            return [pscustomobject]@{ Code = 0; Out = $out }
        }

        $r = [ordered]@{}
        if ($In.op -eq 'ask') {
            function Write-ChatqPhoneSetupLog { }
            $a = Invoke-ChatqPhoneSetupOp ([pscustomobject]@{ op = 'ask'; on = [bool]$In.on })
            $r.ok = [bool]$a.ok
            $r.lines = @(@($a['messages']) | Where-Object { $_ } | ForEach-Object { [ordered]@{ text = $_.text; tone = $_.tone; code = $_.code } })
            $r.on = [bool]$a['on']
        }
        else {
            $r.lines = @(@(Set-ChatqPermitChats ([bool]$In.on)) | ForEach-Object {
                    $tone = switch ([string]$_.Color) { 'Green' { 'ok' } 'Yellow' { 'warn' } default { 'dim' } }
                    [ordered]@{ text = [string]$_.Text; tone = $tone; code = $(if ($_.Code) { [string]$_.Code } else { $null }) }
                })
        }
        $r.trace = @($trace)
        $after = [System.IO.File]::ReadAllText($script:ChatqConfigPath) | ConvertFrom-Json
        $r.ask = $(if ($after.PSObject.Properties['ask']) { $after.ask } else { $null })
        $r.permit = $(if ($after.PSObject.Properties['permit']) { $after.permit } else { $null })
        $plug = Get-ChatqAskPluginDir
        $hooks = @()
        $hj = Join-Path $plug 'chatq-ask\hooks\hooks.json'
        if (Test-Path -LiteralPath $hj) {
            $block = ([System.IO.File]::ReadAllText($hj) | ConvertFrom-Json).hooks
            foreach ($event in 'PermissionRequest', 'PostToolUse', 'PreToolUse') {
                if (-not $block.PSObject.Properties[$event]) { continue }
                foreach ($e in @($block.$event)) {
                    $native = [string]$e.hooks[0].command -match '(ask|permit|checkpoint)-hook --root'
                    $hooks += "$event $($e.matcher) $(if ($native) { 'native' } else { 'other' })"
                }
            }
        }
        $r.hooks = @($hooks)
        $r.plugin = [bool](Test-Path -LiteralPath $plug)
        $r.mark = [bool](Test-Path -LiteralPath $mark)
        return $r
    }
    finally {
        [Environment]::SetEnvironmentVariable('CHATQ_ENGINE_HOOKS', $aside.Hooks)
        [Environment]::SetEnvironmentVariable('CHATQ_CHATQD', $aside.Chatqd)
        $script:ChatClaudeHome = $aside.Claude
        $script:ChatCodexHome = $aside.Codex
        $script:ChatCopilotCliHome = $aside.Copilot
        $script:ChatqAskCliSeam = $aside.Seam
    }
}
