# tests/vectors/permit-cli-hooks.ps1: native/vectors/permit-cli-hooks.json.
# Codex's and Copilot CLI's hook files as Sync-ChatqPermitCliHooks
# (src/permit.ps1) leaves them, round after round: both files' text, both
# .bak and the lines said. chatq_core::permitclifile is the native side, run
# by native/crates/chatq-core/tests/permit_cli_vectors.rs.
#
# input.codex and input.copilot are a file's text, its bytes as a list, or
# null for none. input.rounds are config.json as each run finds it;
# input.exe is chatqd's path, empty where chatqd is not in use. Windows only,
# as the hooks' decision is.

function New-NvPcCase {
    param([string]$Name, $Codex = $null, $Copilot = $null, [string[]]$Rounds = @('on', 'on', 'off'), [string]$Exe = 'C:\chat q\bin\chatqd.exe', [string]$Root = 'C:\chat q\', $In = @('codex', 'copilotcli'))
    $cfgs = @(foreach ($r in $Rounds) {
            $p = [ordered]@{ chats = ($r -ne 'off') }
            # 'none': chatsIn no longer names them, permit.chats still on
            if ($r -eq 'none') { $p['chatsIn'] = @() } else { $p['chatsIn'] = @($In) }
            [ordered]@{ permit = $p }
        })
    return [ordered]@{ name = $Name; input = [ordered]@{ codex = $Codex; copilot = $Copilot; rounds = $cfgs; exe = $Exe; root = $Root } }
}

function Get-NvPcText([string]$Path) {
    if (-not (Test-Path -LiteralPath $Path)) { return $null }
    # GetString keeps a BOM as U+FEFF
    return [System.Text.Encoding]::UTF8.GetString([System.IO.File]::ReadAllBytes($Path))
}

Register-NvVector -Name 'permit-cli-hooks' -About 'Sync-ChatqPermitCliHooks (src/permit.ps1): Codex''s hooks.json and Copilot CLI''s chatq-permit.json after each run, the .bak beside each and the lines said.' -Cases {
    $mine = "{`n  `"description`": `"mine`",`n  `"hooks`": {`n    `"PermissionRequest`": [`n      {`n        `"matcher`": `"Bash`",`n        `"hooks`": [ { `"type`": `"command`", `"command`": `"a.cmd \`"[`\`"`" } ]`n      }`n    ],`n    `"Stop`": []`n  }`n}`n"
    $crlf = "{`r`n    `"hooks`": {`r`n        `"Stop`": []`r`n    }`r`n}`r`n"
    $none = "{`n  `"description`": `"d`"`n}`n"
    $line = '{"hooks":{"PermissionRequest":[{"hooks":[]}]}}'
    $tabs = "{`n`t`"hooks`": {`n`t`t`"PermissionRequest`": [`n`t`t`t{`"hooks`": [{`"type`": `"command`", `"command`": `"x`"}]}`n`t`t]`n`t}`n}"
    $wide = "{`n        `"hooks`": {}`n}`n"
    $old = 'cmd.exe /d /c call \"C:\\old\\chatqd.exe\" permit-hook --root \"C:\\old\" --provider codex'
    $ours = "{`"type`":`"command`",`"command`":`"$old`",`"timeout`":1}"
    $among = "{`n  `"hooks`": {`n    `"PermissionRequest`": [`n      {`n        `"matcher`": `"*`",`n        `"hooks`": [`n          {`"type`": `"command`", `"command`": `"first`"},`n          $ours,`n          {`"type`": `"command`", `"command`": `"last`"}`n        ]`n      }`n    ]`n  }`n}`n"
    $twice = "{`n  `"hooks`": {`n    `"PermissionRequest`": [`n      {`"hooks`": [$ours, $ours]},`n      {`"hooks`": [{`"type`": `"command`", `"command`": `"keep`"}]},`n      $ours`n    ]`n  }`n}`n"
    $alone = "{`"hooks`":{`"PermissionRequest`":[{`"matcher`":`"*`",`"hooks`":[$ours]}]}}"

    New-NvPcCase 'no files'
    New-NvPcCase 'no files, chats off from the start' -Rounds 'off'
    New-NvPcCase 'the user''s hook in the same event' $mine
    New-NvPcCase 'CRLF and other events alone' $crlf
    New-NvPcCase 'no hooks at all' $none
    New-NvPcCase 'one line' $line
    New-NvPcCase 'tabs, no newline at the end' $tabs
    New-NvPcCase 'an indent wider than four' $wide
    New-NvPcCase 'a BOM' ([string][char]0xFEFF + $none)
    New-NvPcCase 'a blank file' " `r`n "
    New-NvPcCase 'an empty object' '{}'
    New-NvPcCase 'ours among others in one group' $among
    New-NvPcCase 'ours twice, and a flat one' $twice
    New-NvPcCase 'an older exe''s entry renewed, alone in the file' $alone
    New-NvPcCase 'chatsIn emptied takes it out' $mine -Rounds 'on', 'none'
    New-NvPcCase 'codex alone' $mine -In @('codex')
    New-NvPcCase 'copilot alone, another''s hook beside' -Copilot "{`n  `"version`": 1,`n  `"hooks`": {`n    `"permissionRequest`": [`n      {`"type`": `"command`", `"exec`": `"C:\\mine.exe`"}`n    ]`n  }`n}`n" -In @('copilotcli')
    New-NvPcCase 'copilot file of the user''s with no hooks' -Copilot '{"version":1,"x":true}' -In @('copilotcli')
    New-NvPcCase 'copilot''s own file with an older entry' -Copilot "{`n  `"version`": 1,`n  `"hooks`": {`n    `"permissionRequest`": [`n      {`"type`": `"command`", `"exec`": `"C:\\old\\chatqd.exe`", `"args`": [`"permit-hook`", `"--root`", `"r`", `"--provider`", `"copilotcli`"]}`n    ]`n  }`n}`n" -In @('copilotcli')
    New-NvPcCase 'another tool''s entry for the other provider stays' $alone.Replace('--provider codex', '--provider copilotcli') -In @('codex')
    New-NvPcCase 'not a JSON object' '[1]' -Rounds 'on'
    New-NvPcCase 'hooks no object' '{"hooks":[]}' -Rounds 'on'
    New-NvPcCase 'the event no list' '{"hooks":{"PermissionRequest":{}}}' -Rounds 'on'
    New-NvPcCase 'copilot''s event no list' -Copilot '{"hooks":{"permissionRequest":1}}' -Rounds 'on'
    New-NvPcCase 'a folder Codex cannot be given' -Rounds 'on' -Exe 'C:\a&b\chatqd.exe'
    New-NvPcCase 'characters 5.1 escapes, and Hangul' -Exe "C:\it's <q> $([string][char]0xD55C)\chatqd.exe" -Root "C:\it's <q> $([string][char]0xD55C)" -In @('copilotcli') -Rounds 'on'
    New-NvPcCase 'chatsIn with chats off' $alone -Rounds 'off'
    New-NvPcCase 'no chatqd' $alone -Rounds 'on' -Exe ''
    New-NvPcCase 'off, a broken file that names no hook' '{ "hooks": ' -Rounds 'off'
} -Expect {
    param($In, $Name)
    $dir = Enter-NvData $Name
    $aside = @{ Hooks = $env:CHATQ_ENGINE_HOOKS; Chatqd = $env:CHATQ_CHATQD; Root = $script:ChatRoot; Codex = $script:ChatCodexHome; Copilot = $script:ChatCopilotCliHome }
    try {
        $script:ChatCodexHome = Join-Path $dir 'codex'
        $script:ChatCopilotCliHome = Join-Path $dir 'copilot'
        foreach ($d in $script:ChatCodexHome, (Join-Path $script:ChatCopilotCliHome 'hooks'), (Split-Path -Parent $script:ChatqConfigPath)) { $null = New-Item -ItemType Directory -Path $d -Force }
        $script:ChatRoot = [string]$In.root
        if ($In.exe) { $env:CHATQ_ENGINE_HOOKS = 'native'; $env:CHATQ_CHATQD = [string]$In.exe }
        else { $env:CHATQ_ENGINE_HOOKS = 'ps'; Remove-Item env:CHATQ_CHATQD -EA SilentlyContinue }
        function Select-ChatqNativeBinary { param([string]$Ver, [switch]$NoStrike) @{ Exe = $env:CHATQ_CHATQD; Why = ''; Struck = $false } }

        $files = [ordered]@{ codex = (Join-Path $script:ChatCodexHome 'hooks.json'); copilot = (Join-Path (Join-Path $script:ChatCopilotCliHome 'hooks') 'chatq-permit.json') }
        foreach ($k in @($files.Keys)) {
            $v = $In.$k
            if ($null -eq $v) { continue }
            $bytes = if ($v -is [string]) { [System.Text.Encoding]::UTF8.GetBytes($v) } else { [byte[]]@($v) }
            [System.IO.File]::WriteAllBytes($files[$k], $bytes)
        }
        $out = @(foreach ($cfg in @($In.rounds)) {
                [System.IO.File]::WriteAllText($script:ChatqConfigPath, (ConvertTo-NvJson $cfg), (New-Object System.Text.UTF8Encoding $false))
                $lines = @(Sync-ChatqPermitCliHooks | ForEach-Object {
                        $tone = switch ([string]$_.Color) { 'Green' { 'ok' } 'Yellow' { 'warn' } default { 'dim' } }
                        [ordered]@{ text = ([string]$_.Text).Replace($script:ChatCodexHome, '<codex>').Replace($script:ChatCopilotCliHome, '<copilot>'); tone = $tone; code = $(if ($_.Code) { [string]$_.Code } else { $null }) }
                    })
                $r = [ordered]@{ lines = $lines }
                foreach ($k in @($files.Keys)) {
                    $r[$k] = Get-NvPcText $files[$k]
                    $r["$($k)Bak"] = Get-NvPcText "$($files[$k]).bak"
                }
                $r
            })
        return [ordered]@{ rounds = $out }
    }
    finally {
        [Environment]::SetEnvironmentVariable('CHATQ_ENGINE_HOOKS', $aside.Hooks)
        [Environment]::SetEnvironmentVariable('CHATQ_CHATQD', $aside.Chatqd)
        $script:ChatRoot = $aside.Root
        $script:ChatCodexHome = $aside.Codex
        $script:ChatCopilotCliHome = $aside.Copilot
    }
}
