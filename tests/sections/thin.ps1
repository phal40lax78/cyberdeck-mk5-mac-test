# tests/sections/thin.ps1: dot-sourced by tests/run-tests.ps1 in its turn,
# never on its own - it uses what the runner and the sections before it set.

# --- the thin commands and chatq-cli ------------------------------------------
Section 'thin: the commands chatq-cli runs'
# src/thin.ps1 hands five commands to chatq-cli (native/overlay/cli). Here:
# the request, the exe's table against the param blocks, exit codes, what is
# said with no exe, captured output in both editions, chatqlog, the job
# completion, chatconsole with a stand-in panel, and keys typed into a
# pseudo-console (never the real keyboard or a window of yours). chatrun and
# chatruns are section runs'; chatusage's figures are section usage's.
# Without -Cli the checks that run the exe are skipped, said in yellow.

$tnBase = Join-Path $sb 'thin'
$tnRoot = Join-Path $tnBase 'root'
$null = New-Item -ItemType Directory -Path (Join-Path $tnRoot 'data\queue'), (Join-Path $tnRoot 'data\logs') -Force
$tnNames = 'chatconsole', 'chatqlog', 'chatrun', 'chatruns', 'chatusage'
$tnCliWas = $env:CHATQ_CLI

Check 'the five thin commands keep their help' (
    -not @($tnNames | Where-Object { $tnH = (Get-Help $_).Synopsis; -not $tnH -or $tnH -like "$_*" })) ''

# --- no exe, and an exe that does not start -----------------------------------
$tnSaid = "missing or Windows blocked it (it is not signed). Nothing was done. See 'Windows blocks the program' in the guide, or run chatdoctor."
$tnLeaf = if ($script:ChatqIsWindows) { 'chatq-cli.exe' } else { 'chatq-cli' }
# the whole line with no program, a Mac's its own
$tnGone = if ($script:ChatIsMac) { 'chatq-cli is missing. Nothing was done. Reinstall the extension, or run install.ps1 again.' } else { "$tnLeaf is $tnSaid" }
try {
    $env:CHATQ_CLI = Join-Path $tnBase 'nowhere\chatq-cli.exe'
    $global:LASTEXITCODE = 0
    $tnThrew = $false
    $tnOut = @()
    try { $tnOut = @(chatqlog 1 6>&1 | ForEach-Object { "$_" }) } catch { $tnThrew = $true }
    Check 'with no chatq-cli a command says so, names the path and why, leaves $LASTEXITCODE at 1 and does not throw' (
        -not $tnThrew -and $LASTEXITCODE -eq 1 -and $tnOut.Count -eq 2 -and $tnOut[0] -ceq "  $tnGone" -and
        $tnOut[1] -ceq "  $($env:CHATQ_CLI): no such file") "$LASTEXITCODE $($tnOut -join ' | ')"
    $tnOut = @(Get-ChatCliCompletion jobs '' *>&1)
    Check 'and a Tab completion offers nothing and says nothing' ($tnOut.Count -eq 0) ($tnOut -join ' | ')
    $tnBad = @()
    foreach ($tnDo in { chatqrun -Foreground }, { cyberdeck -Print }) {
        $global:LASTEXITCODE = 0
        $tnOut = @(& $tnDo 6>&1 | ForEach-Object { "$_" })
        if ($LASTEXITCODE -ne 1 -or $tnOut.Count -ne 2 -or $tnOut[0] -cne "  $tnGone") { $tnBad += "$tnDo`: $LASTEXITCODE $($tnOut -join ' | ')" }
    }
    Check 'chatqrun -Foreground and cyberdeck -Print are chatq-cli''s: with none each says so, and PowerShell runs no loop and no pass' (-not $tnBad) ($tnBad -join '; ')

    $env:CHATQ_CLI = Join-Path $tnBase 'broken\chatq-cli.exe'
    $null = New-Item -ItemType Directory -Path (Split-Path $env:CHATQ_CLI -Parent) -Force
    [IO.File]::WriteAllText($env:CHATQ_CLI, 'not an exe', $utf8)
    $tnEnc = [Console]::OutputEncoding.CodePage
    $global:LASTEXITCODE = 0
    $tnThrew = $false
    $tnOut = @()
    try { $tnOut = @(chatruns 6>&1 | ForEach-Object { "$_" }) } catch { $tnThrew = $true }
    if ($script:ChatqIsWindows) {
        Check 'an exe Windows will not start gives the same message with Windows'' reason, and the console''s encoding is put back' (
            -not $tnThrew -and $LASTEXITCODE -eq 1 -and $tnOut.Count -eq 2 -and $tnOut[0] -ceq "  $tnGone" -and
            $tnOut[1].StartsWith("  $($env:CHATQ_CLI): ") -and $tnOut[1] -notlike '*no such file' -and
            [Console]::OutputEncoding.CodePage -eq $tnEnc) "$LASTEXITCODE $($tnOut -join ' | ')"
    }
}
finally { if ($tnCliWas) { $env:CHATQ_CLI = $tnCliWas } else { Remove-Item env:CHATQ_CLI -EA SilentlyContinue } }

# --- stand-ins that are no exe of ours -----------------------------------------
$tnShells = @()
if ($script:ChatqIsWindows) { $tnShells += Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe' }
$tnShells += Get-Command pwsh -CommandType Application -EA SilentlyContinue | Select-Object -First 1 -ExpandProperty Source
function Invoke-TnShell([string]$Shell, [string]$Body) {
    # $Body in a shell of its own, the tool loaded; what it wrote to $tnTo
    $tnF = Join-Path $tnBase 'child.ps1'
    Remove-Item -LiteralPath $tnTo -Force -EA SilentlyContinue
    [IO.File]::WriteAllText($tnF, ". '$(Join-Path $sb 'tool\Chat-Session-Agent-Mk5.ps1')'`r`nSet-StrictMode -Off`r`n$Body", [Text.UTF8Encoding]::new($true))
    $tnEap = $ErrorActionPreference
    $ErrorActionPreference = 'Continue'
    $null = & $Shell -NoProfile -NonInteractive -ExecutionPolicy Bypass -File $tnF 2>&1
    $ErrorActionPreference = $tnEap
    if (Test-Path -LiteralPath $tnTo) { [IO.File]::ReadAllText($tnTo) } else { '<none>' }
}
$tnTo = Join-Path $tnBase 'said.txt'
if ($script:ChatqIsWindows) {
    $tnFail = Join-Path $tnBase 'fails.cmd'
    [IO.File]::WriteAllText($tnFail, "@echo off`r`necho a note 1>&2`r`necho [{`"value`":`"7`",`"text`":`"t`",`"tip`":`"t`"}]`r`nexit /b 1`r`n", [Text.Encoding]::ASCII)
    try {
        $env:CHATQ_CLI = $tnFail
        $tnBad = @()
        foreach ($tnShell in $tnShells | Where-Object { $_ }) {
            $tnGot = Invoke-TnShell $tnShell @"
`$PSNativeCommandUseErrorActionPreference = `$true
`$ErrorActionPreference = 'Continue'
`$o = @(chatqlog 9 2>&1 6>&1)
`$e = @(`$o | Where-Object { `$_ -is [System.Management.Automation.ErrorRecord] -and "`$_" -notmatch 'a note' })
[IO.File]::WriteAllText('$tnTo', "`$LASTEXITCODE|`$(`$e.Count)|`$e")
"@
            if ($tnGot -cne '1|0|') { $tnBad += "$(Split-Path $tnShell -Leaf): $tnGot" }
        }
        Check 'an exit code of 1 adds no error of PowerShell''s own, under PSNativeCommandUseErrorActionPreference too' (-not $tnBad) ($tnBad -join '; ')
        $tnBad = @()
        foreach ($tnShell in $tnShells | Where-Object { $_ }) {
            $tnGot = Invoke-TnShell $tnShell @"
`$PSNativeCommandUseErrorActionPreference = `$true
`$ErrorActionPreference = 'Stop'
`$r = @(Get-ChatCliCompletion jobs '')
[IO.File]::WriteAllText('$tnTo', "`$(`$r.Count)")
"@
            if ($tnGot -cne '1') { $tnBad += "$(Split-Path $tnShell -Leaf): $tnGot" }
        }
        Check 'a Tab completion gives its rows under a caller''s Stop, whatever the exe wrote to stderr or ended with' (-not $tnBad) ($tnBad -join '; ')

        # --- chatdoctor -------------------------------------------------------------
        $tnDoc = { param($Path) $env:CHATQ_CLI = $Path; @(Get-ChatDoctorChecks | Where-Object { $_.Text -like '*chatq-cli*' }) }
        $tnOk = Join-Path $tnBase 'ok.cmd'
        $tnOld = Join-Path $tnBase 'old.cmd'
        $tnDead = Join-Path $tnBase 'dead.cmd'
        $tnVer = Get-ChatqLoaderVersion $script:ChatqScriptPath
        if (-not $tnVer) { $tnVer = $script:ChatVersion }
        [IO.File]::WriteAllText($tnOk, "@echo off`r`necho chatq-cli $tnVer`r`n", [Text.Encoding]::ASCII)
        [IO.File]::WriteAllText($tnOld, "@echo off`r`necho chatq-cli 0.0.1`r`n", [Text.Encoding]::ASCII)
        [IO.File]::WriteAllText($tnDead, "@echo off`r`nexit /b 1`r`n", [Text.Encoding]::ASCII)
        $tnA = @(& $tnDoc (Join-Path $tnBase 'nowhere\chatq-cli.exe'))
        $tnB = @(& $tnDoc $tnDead)
        $tnC = @(& $tnDoc $tnOld)
        $tnD = @(& $tnDoc $tnOk)
        Check 'chatdoctor says of chatq-cli that it is missing, does not start, is another version, or is there' (
            $tnA.Count -eq 1 -and $tnA[0].Tag -eq 'warn' -and $tnA[0].Text -like 'no chatq-cli*' -and $tnA[0].Hint -and
            $tnB.Count -eq 1 -and $tnB[0].Tag -eq 'fail' -and $tnB[0].Text -like '*does not start*''Windows blocks the program''*' -and $tnB[0].Hint -and
            $tnC.Count -eq 1 -and $tnC[0].Tag -eq 'warn' -and $tnC[0].Text -like "*0.0.1*$tnVer*" -and $tnC[0].Hint -and
            $tnD.Count -eq 1 -and $tnD[0].Tag -eq 'ok') ((@($tnA) + @($tnB) + @($tnC) + @($tnD) | ForEach-Object { "$($_.Tag) $($_.Text)" }) -join ' | ')
    }
    finally { if ($tnCliWas) { $env:CHATQ_CLI = $tnCliWas } else { Remove-Item env:CHATQ_CLI -EA SilentlyContinue } }
}

# --- the request's file, and where these commands run --------------------------
$tnBig = 'x' * 40000
$tnRootWas = $script:ChatRoot
$tnWin = $script:ChatqIsWindows
$tnMac = $script:ChatIsMac
try {
    $env:CHATQ_CLI = Join-Path $tnBase 'broken\chatq-cli.exe'
    $script:ChatRoot = Join-Path $tnBase 'left'
    $tnOut = @(chatrun $tnBig 6>&1 | ForEach-Object { "$_" })
    $tnLeft = @(Get-ChildItem -LiteralPath (Join-Path $script:ChatRoot 'data\native\req') -Filter *.json -EA SilentlyContinue).Count
    Check 'a request file does not stay on disk when the exe cannot start' ($LASTEXITCODE -eq 1 -and $tnLeft -eq 0) "$LASTEXITCODE, $tnLeft left"

    $script:ChatRoot = Join-Path $tnBase 'nowrite'
    $null = New-Item -ItemType Directory -Path (Join-Path $script:ChatRoot 'data\native') -Force
    [IO.File]::WriteAllText((Join-Path $script:ChatRoot 'data\native\req'), 'a file where the folder goes', $utf8)
    $global:LASTEXITCODE = 0
    $tnOut = @(chatrun $tnBig 6>&1 | ForEach-Object { "$_" })
    Check 'a request file that could not be written is said as that, not as a missing exe' (
        $LASTEXITCODE -eq 1 -and ($tnOut -join ' ') -like '*request could not be written*Nothing was done.*' -and ($tnOut -join ' ') -notlike '*blocked*') "$LASTEXITCODE $($tnOut -join ' | ')"

    $script:ChatqIsWindows = $false
    $script:ChatIsMac = $true
    $tnSays = @()
    foreach ($tnWhy in 'no such file', 'Permission denied', 'exec format error') {
        $tnSays += @(Write-ChatCliMissing '/x/chatq-cli' $tnWhy 6>&1 | ForEach-Object { "$_" })[0]
    }
    Check 'a Mac is told that the program is missing, not executable or not run by macOS, never of Windows' (
        $tnSays[0] -ceq '  chatq-cli is missing. Nothing was done. Reinstall the extension, or run install.ps1 again.' -and
        $tnSays[1] -ceq '  /x/chatq-cli is not executable. Nothing was done. Run: chmod 755 /x/chatq-cli' -and
        $tnSays[2] -ceq '  macOS did not run /x/chatq-cli. Nothing was done. If it was downloaded in a browser, run: xattr -d com.apple.quarantine /x/chatq-cli') ($tnSays -join ' | ')

    $script:ChatIsMac = $false
    $global:LASTEXITCODE = 0
    $tnOut = @(chatruns 6>&1 | ForEach-Object { "$_" })
    Check 'on Linux a command says that it runs on Windows and Mac only for now' (
        $LASTEXITCODE -eq 1 -and ($tnOut -join ' ') -ceq '  chatruns runs on Windows and Mac only for now - not on Linux.') "$LASTEXITCODE $($tnOut -join ' | ')"
}
finally {
    $script:ChatRoot = $tnRootWas
    $script:ChatqIsWindows = $tnWin
    $script:ChatIsMac = $tnMac
    if ($tnCliWas) { $env:CHATQ_CLI = $tnCliWas } else { Remove-Item env:CHATQ_CLI -EA SilentlyContinue }
}

if (-not $suiteCli) {
    Write-Host '  skip  thin: every check that runs chatq-cli - no -Cli <exe> given' -ForegroundColor Yellow
    return
}

$tnRootWas = $script:ChatRoot
function Invoke-TnExe([string[]]$ArgList) {
    $tnEap = $ErrorActionPreference
    try {
        $ErrorActionPreference = 'Continue'
        $tnO = @(& $suiteCli @ArgList 2>&1 | ForEach-Object { "$_" })
        [pscustomobject]@{ Code = $LASTEXITCODE; Out = $tnO -join "`n" }
    }
    finally { $ErrorActionPreference = $tnEap }
}
function Get-TnB64([string]$Json) { [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes($Json)).TrimEnd('=').Replace('+', '-').Replace('/', '_') }
function Get-TnEcho([string]$Text) {
    # what the exe read of an argument: probe-echo, there under the test root alone
    $tnJ = @(Invoke-ChatCli 'probe-echo' @{ Command = $Text }) -join ''
    $tnJ | ConvertFrom-Json
}

# --- the exe's table and the param blocks -------------------------------------
$tnDesc = (Invoke-TnExe @('describe')).Out | ConvertFrom-Json
$tnBad = @()
$tnTypes = @{ 'System.String' = 'string'; 'System.Management.Automation.SwitchParameter' = 'switch'; 'System.Int32' = 'int'; 'System.String[]' = 'string[]' }
foreach ($tnN in $tnNames) {
    $tnMine = @{}
    foreach ($tnP in (Get-Command $tnN).Parameters.Values) {
        if ([System.Management.Automation.PSCmdlet]::CommonParameters -contains $tnP.Name) { continue }
        $tnS = $tnTypes[$tnP.ParameterType.FullName]
        foreach ($tnA in $tnP.Attributes) {
            if ($tnA -is [System.Management.Automation.ParameterAttribute] -and $tnA.Position -ge 0) { $tnS += " at $($tnA.Position)" }
            if ($tnA -is [System.Management.Automation.ValidateRangeAttribute]) { $tnS += " $($tnA.MinRange)..$($tnA.MaxRange)" }
            if ($tnA -is [System.Management.Automation.ValidateSetAttribute]) { $tnS += " of $($tnA.ValidValues -join ',')" }
        }
        $tnMine[$tnP.Name] = $tnS
    }
    $tnTheirs = @{}
    foreach ($tnP in @($tnDesc.$tnN | Where-Object { $_ })) {
        $tnS = [string]$tnP.type
        if ($null -ne $tnP.position) { $tnS += " at $($tnP.position)" }
        if ($tnP.range) { $tnS += " $($tnP.range[0])..$($tnP.range[1])" }
        if ($tnP.values) { $tnS += " of $($tnP.values -join ',')" }
        $tnTheirs[$tnP.name] = $tnS
    }
    foreach ($tnK in @($tnMine.Keys) + @($tnTheirs.Keys) | Sort-Object -Unique) {
        if ($tnMine[$tnK] -cne $tnTheirs[$tnK]) { $tnBad += "$tnN -${tnK}: script '$($tnMine[$tnK])', exe '$($tnTheirs[$tnK])'" }
    }
}
$tnHave = @($tnDesc.PSObject.Properties.Name | Sort-Object) -join ','
Check 'chatq-cli describe has the five commands and every parameter of their param blocks: name, type, position, range and set' (
    -not $tnBad -and $tnHave -ceq ($tnNames -join ',')) "$tnHave; $($tnBad -join '; ')"

# --- the request --------------------------------------------------------------
$tnHard = 'say "two words" ' + (U '\ud55c\uae00') + ' ''one'' C:\back\'
$tnGot = Get-TnEcho $tnHard
Check 'a request with Korean, both quotes and a trailing backslash arrives whole, with this folder, root and Claude home' (
    $tnGot.args.Command -ceq $tnHard -and $tnGot.cwd -ceq (Get-Location).ProviderPath -and $tnGot.root -ceq $script:ChatRoot -and
    $tnGot.claude -ceq $script:ChatClaudeHome -and $tnGot.core -eq ($PSVersionTable.PSVersion.Major -ge 6)) ($tnGot | ConvertTo-Json -Compress)
$tnLong = ((U '\ud55c') * 40000) + $tnHard
$tnReqDir = Join-Path $script:ChatRoot 'data\native\req'
$tnHow = @(Get-ChatCliArgs (ConvertTo-ChatCliRequest 'probe-echo' @{ Command = $tnLong }))
$tnFiled = $tnHow[0] -ceq '--req-file' -and (Test-Path -LiteralPath $tnHow[1])
Remove-Item -LiteralPath $tnHow[1] -Force -EA SilentlyContinue
$tnGot = Get-TnEcho $tnLong
Check 'one of 40,000 characters goes in a file under data/native/req, arrives whole, and the file is gone after' (
    $tnFiled -and $tnGot.args.Command -ceq $tnLong -and @(Get-ChildItem -LiteralPath $tnReqDir -Filter *.json -EA SilentlyContinue).Count -eq 0) "filed $tnFiled; $(([string]$tnGot.args.Command).Length)"
$tnReq = ConvertTo-ChatCliRequest 'chatruns' @{ Json = [switch]$true; Verbose = [switch]$true } | ConvertFrom-Json
Check 'a switch goes as true, and PowerShell''s common parameters stay in the shell' (
    $tnReq.args.Json -eq $true -and @($tnReq.args.PSObject.Properties).Count -eq 1) ($tnReq | ConvertTo-Json -Compress)

# --- exit codes ---------------------------------------------------------------
$script:ChatRoot = $tnRoot
try {
    $tnR = [ordered]@{ v = 1; cmd = 'chatqlog'; args = @{ Ref = '99' }; cwd = $tnRoot; loader = $script:ChatVersion; root = $tnRoot; claude = $script:ChatClaudeHome; ps = 'core' }
    $tnSend = { Invoke-TnExe @('--req', (Get-TnB64 ($tnR | ConvertTo-Json -Compress))) }
    $tnA = & $tnSend
    $tnR.loader = '0.0.1'; $tnB = & $tnSend; $tnR.loader = $script:ChatVersion
    $tnR.v = 2; $tnC = & $tnSend; $tnR.v = 1
    $tnR.args = @{ Reff = '1' }; $tnD = & $tnSend; $tnR.args = @{ Ref = '99' }
    $tnE = Invoke-TnExe @('--req', 'not!base64')
    $tnF = Invoke-TnExe @('--version')
    $tnR.root = $env:SystemRoot; $tnG = & $tnSend; $tnR.root = $tnRoot
    Check 'exit codes: 1 for no such job, 3 for another request format, 64 for an unknown argument or a broken request, 0 for --version' (
        $tnA.Code -eq 1 -and $tnA.Out -like '*no such job*' -and $tnC.Code -eq 3 -and $tnD.Code -eq 64 -and $tnE.Code -eq 64 -and
        $tnF.Code -eq 0 -and $tnF.Out -ceq "chatq-cli $($script:ChatVersion)") "$($tnA.Code) $($tnC.Code) $($tnD.Code) $($tnE.Code) $($tnF.Code) $($tnF.Out)"
    Check 'a script of another version gets one line saying so' (
        $tnB.Out -like "*chatq-cli is $($script:ChatVersion) and the script 0.0.1*" -and $tnA.Out -notlike '*and the script*') $tnB.Out
    Check 'under the test variable a root outside the scratch folder ends the exe' ($tnG.Code -eq 1 -and $tnG.Out -like '*test guard*') "$($tnG.Code) $($tnG.Out)"

    $tnR.cmd = 'chatnew'; $tnR.args = @{}
    $tnR.loader = '0.0.1'; $tnB = & $tnSend; $tnR.loader = $script:ChatVersion; $tnA = & $tnSend
    $tnR.cmd = 'chatqlog'; $tnR.args = @{ Ref = '99' }
    Check 'a command an older chatq-cli does not know says the two versions and what to do about it' (
        $tnB.Code -eq 64 -and $tnB.Out -like '*unknown command chatnew*' -and $tnB.Out -like "*chatq-cli is $($script:ChatVersion) and the script 0.0.1. Nothing was done.*run chatdoctor*" -and
        $tnA.Code -eq 64 -and $tnA.Out -notlike '*and the script*') "$($tnB.Code) $($tnB.Out) / $($tnA.Out)"

    # --- chatqlog ---------------------------------------------------------------
    $tnTitle = U '\ud55c\uae00 title'
    $tnId = '20261201-100000-ab12'
    [IO.File]::WriteAllText((Join-Path $tnRoot "data\queue\$tnId.json"), (@{ id = $tnId; seq = 7; title = $tnTitle; state = 'done'; startedAt = '2026-12-01T10:00:00'
                history = @(@{ at = '2026-12-01T10:00:00'; state = 'running'; why = 'first why' }) } | ConvertTo-Json -Depth 5), $utf8)
    $tnReply = U 'the reply \ub2f5'
    $tnLines = @((@{ type = 'assistant'; message = @{ content = @(@{ type = 'text'; text = $tnReply }, @{ type = 'tool_use'; name = 'Bash'; input = @{ command = 'echo tn' } }) } } | ConvertTo-Json -Compress -Depth 6),
        '{"type":"result","subtype":"success","is_error":false,"result":"ok"}')
    [IO.File]::WriteAllText((Join-Path $tnRoot "data\logs\$tnId.jsonl"), ($tnLines -join "`n") + "`n", $utf8)
    $tnOut = @(chatqlog 7)
    $tnC1 = $LASTEXITCODE
    $tnLast = @(chatqlog)
    Check 'chatqlog shows a job''s header, history and reply, by number and as the last started' (
        $tnC1 -eq 0 -and $tnOut -ccontains "  #7 '$tnTitle' $([char]0xB7) done" -and $tnOut -ccontains $tnReply -and
        @($tnOut | Where-Object { $_ -match '^    \d\d-\d\d \d\d:\d\d  running     first why$' }).Count -eq 1 -and
        @($tnOut | Where-Object { $_ -like '  > *echo tn*' }).Count -eq 1 -and ($tnLast -join "`n") -ceq ($tnOut -join "`n")) ($tnOut -join ' | ')
    $tnRaw = @(chatqlog 7 -Raw)
    Check 'chatqlog -Raw gives the log''s lines as they are' ($tnRaw.Count -ge 2 -and $tnRaw[-1] -ceq $tnLines[1] -and $tnRaw[-2] -ceq $tnLines[0]) ($tnRaw -join ' | ')

    $tnM = @((TabExpansion2 -inputScript 'chatqlog -Ref ' -cursorColumn 14).CompletionMatches)
    Check 'chatqlog -Ref <Tab> offers the job by number, with its title and state' (
        $tnM.Count -eq 1 -and $tnM[0].CompletionText -ceq '7' -and $tnM[0].ListItemText -ceq "#7 $tnTitle [done]") (($tnM | ForEach-Object { "$($_.CompletionText) $($_.ListItemText)" }) -join '; ')

    $global:LASTEXITCODE = 7
    $tnM = @(Get-ChatCliCompletion jobs '')
    Check 'a Tab completion leaves $LASTEXITCODE as it was' ($tnM.Count -eq 1 -and $LASTEXITCODE -eq 7) "$($tnM.Count) $LASTEXITCODE"

    # --- chatconsole --------------------------------------------------------------
    if ($script:ChatqIsWindows) {
        Copy-Item -LiteralPath (Join-Path $sb 'tool\Chat-Session-Agent-Mk5.ps1') -Destination $tnRoot -Force
        $tnFrontWas = $env:CHATQ_NOFRONT
        $env:CHATQ_NOFRONT = '1'
        try {
            $tnLock = [IO.File]::Open((Join-Path $tnRoot 'data\overlay.lock'), 'OpenOrCreate', 'ReadWrite', 'None')
            try { $tnOut = @(chatconsole); $tnC1 = $LASTEXITCODE } finally { $tnLock.Dispose() }
            $tnCmd = [IO.File]::ReadAllText((Join-Path $tnRoot 'data\overlay-cmd'))
            Check 'chatconsole tells a running overlay to open the console' (
                $tnC1 -eq 0 -and $tnCmd -match '^\d{4}-\d\d-\d\dT\d\d:\d\d:\d\d\.\d+Z console\n$' -and ($tnOut -join '') -like '*console opens beside the panel*') "$tnC1 $tnCmd $($tnOut -join '|')"
            $tnOut = @(chatconsole)
            Check 'with no overlay and no chatq-overlay.exe it says which is missing and exits 1' (
                $LASTEXITCODE -eq 1 -and ($tnOut -join '') -like "*cannot start the overlay: no chatq-overlay.exe for $($script:ChatVersion)*") "$LASTEXITCODE $($tnOut -join '|')"

            $tnCsc = Join-Path $env:SystemRoot 'Microsoft.NET\Framework64\v4.0.30319\csc.exe'
            if (-not (Test-Path -LiteralPath $tnCsc)) { Write-Host "  skip  thin: no csc.exe at $tnCsc to build a stand-in panel" -ForegroundColor Yellow }
            else {
                $tnFake = Join-Path $tnRoot "bin\$($script:ChatVersion)\x86_64-pc-windows-msvc\chatq-overlay.exe"
                $null = New-Item -ItemType Directory -Path (Split-Path $tnFake -Parent) -Force
                $tnSrc = Join-Path $tnBase 'fake-overlay.cs'
                [IO.File]::WriteAllText($tnSrc, @'
using System;
using System.IO;
static class Fake {
    static int Main(string[] a) {
        File.WriteAllText(Environment.GetEnvironmentVariable("FAKE_OV_REC"), string.Join("|", a));
        File.WriteAllText(Environment.GetEnvironmentVariable("FAKE_OV_REC") + ".pid", System.Diagnostics.Process.GetCurrentProcess().Id.ToString());
        string s = Environment.GetEnvironmentVariable("FAKE_OV_SLEEP");
        if (!string.IsNullOrEmpty(s)) System.Threading.Thread.Sleep(int.Parse(s));
        return int.Parse(Environment.GetEnvironmentVariable("FAKE_OV_EXIT"));
    }
}
'@, $utf8)
                $null = & $tnCsc /nologo /target:winexe "/out:$tnFake" $tnSrc 2>&1
                $env:FAKE_OV_REC = Join-Path $tnBase 'fake-overlay.txt'
                $env:FAKE_OV_EXIT = '0'
                $tnOut = @(chatconsole); $tnC1 = $LASTEXITCODE
                $tnGot = [IO.File]::ReadAllText($env:FAKE_OV_REC)
                $env:FAKE_OV_EXIT = '2'
                $tnOut2 = @(chatconsole); $tnC2 = $LASTEXITCODE
                Check 'else it starts the panel with --launch <data> --open console, and says when that ended at once' (
                    $tnC1 -eq 0 -and $tnGot -ieq "--launch|$(Join-Path $tnRoot 'data')|--open|console" -and ($tnOut -join '') -like '*starting the overlay with its console*' -and
                    $tnC2 -eq 1 -and ($tnOut2 -join '') -like '*ended at once*') "$tnC1 $tnGot $($tnOut -join '|') / $tnC2 $($tnOut2 -join '|')"
                # a panel that lives on must hold nothing of the caller's: an
                # inheritable pipe of this shell's ends when the shell lets go,
                # and so a captured chatconsole returns
                $env:FAKE_OV_EXIT = '0'
                $env:FAKE_OV_SLEEP = '8000'
                Remove-Item -LiteralPath "$($env:FAKE_OV_REC).pid" -Force -EA SilentlyContinue
                $tnPipe = New-Object System.IO.Pipes.AnonymousPipeServerStream ([System.IO.Pipes.PipeDirection]::In), ([System.IO.HandleInheritability]::Inheritable)
                try {
                    $tnOut = @(chatconsole)
                    $tnPipe.DisposeLocalCopyOfClientHandle()
                    $tnRead = $tnPipe.ReadAsync((New-Object byte[] 1), 0, 1)
                    $tnFree = $tnRead.Wait(2000) -and $tnRead.Result -eq 0
                    $tnPid = [int][IO.File]::ReadAllText("$($env:FAKE_OV_REC).pid")
                    $tnLives = [bool](Get-Process -Id $tnPid -EA SilentlyContinue)
                    Check 'the panel chatconsole starts is handed no handle of the shell''s: an inheritable pipe ends while it still runs' (
                        $tnFree -and $tnLives -and ($tnOut -join '') -like '*starting the overlay*') "free $tnFree, panel running $tnLives; $($tnOut -join '|')"
                    # the stand-in ends by itself; its exe is free after
                    $tnP = Get-Process -Id $tnPid -EA SilentlyContinue
                    if ($tnP) { $null = $tnP.WaitForExit(15000) }
                }
                finally { $tnPipe.Dispose(); Remove-Item env:FAKE_OV_SLEEP -EA SilentlyContinue }
                Remove-Item env:FAKE_OV_REC, env:FAKE_OV_EXIT -EA SilentlyContinue
            }
        }
        finally { if ($tnFrontWas) { $env:CHATQ_NOFRONT = $tnFrontWas } else { Remove-Item env:CHATQ_NOFRONT -EA SilentlyContinue } }
    }
}
finally { $script:ChatRoot = $tnRootWas }

# --- captured output, in each edition -----------------------------------------
$tnShells = @()
if ($script:ChatqIsWindows) { $tnShells += Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe' }
$tnShells += Get-Command pwsh -CommandType Application -EA SilentlyContinue | Select-Object -First 1 -ExpandProperty Source
$tnBad = @()
$tnSay = U 'cap \ud55c\uae00 "q"'
foreach ($tnShell in $tnShells | Where-Object { $_ }) {
    $tnF = Join-Path $tnBase 'child.ps1'
    $tnTo = Join-Path $tnBase 'captured.txt'
    Remove-Item -LiteralPath $tnTo -Force -EA SilentlyContinue
    [IO.File]::WriteAllText($tnF, @"
. '$(Join-Path $sb 'tool\Chat-Session-Agent-Mk5.ps1')'
Set-StrictMode -Off
`$was = [Console]::OutputEncoding.CodePage
`$a = (@(Invoke-ChatCli 'probe-echo' @{ Command = '$tnSay' }) -join '' | ConvertFrom-Json).args.Command
`$b = chatusage -Provider codex | Out-String
[IO.File]::WriteAllText('$tnTo', `$a + '|' + `$b.Trim() + '|' + ([Console]::OutputEncoding.CodePage -eq `$was), [Text.UTF8Encoding]::new(`$false))
"@, [Text.UTF8Encoding]::new($true))
    $tnEap = $ErrorActionPreference
    $ErrorActionPreference = 'Continue'
    $null = & $tnShell -NoProfile -NonInteractive -ExecutionPolicy Bypass -File $tnF 2>&1
    $ErrorActionPreference = $tnEap
    $tnGot = if (Test-Path -LiteralPath $tnTo) { [IO.File]::ReadAllText($tnTo, $utf8) } else { '<none>' }
    if (-not ($tnGot.StartsWith("$tnSay|") -and $tnGot -like '*not read*|True')) { $tnBad += "$(Split-Path $tnShell -Leaf): $tnGot" }
}
Check 'captured, the exe''s output is read as UTF-8 in Windows PowerShell 5.1 and pwsh 7 where each is, and the console''s encoding is put back' (-not $tnBad) ($tnBad -join '; ')

# --- 'Stop' and errors sent away -----------------------------------------------
# Windows PowerShell 5.1 makes a native program's stderr line an exception there
$tnBad = @()
foreach ($tnShell in $tnShells | Where-Object { $_ }) {
    $tnF = Join-Path $tnBase 'stop.ps1'
    $tnTo = Join-Path $tnBase 'stopped.txt'
    Remove-Item -LiteralPath $tnTo -Force -EA SilentlyContinue
    [IO.File]::WriteAllText($tnF, @"
. '$(Join-Path $sb 'tool\Chat-Session-Agent-Mk5.ps1')'
Set-StrictMode -Off
# another version's script: the exe says so on stderr, then answers
`$script:ChatVersion = '0.0.1'
`$ErrorActionPreference = 'Stop'
`$a = chatusage -Provider codex 2>`$null 6>&1 | Out-String
[IO.File]::WriteAllText('$tnTo', "`$LASTEXITCODE|" + `$a.Trim(), [Text.UTF8Encoding]::new(`$false))
"@, [Text.UTF8Encoding]::new($true))
    $tnEap = $ErrorActionPreference
    $ErrorActionPreference = 'Continue'
    $null = & $tnShell -NoProfile -NonInteractive -ExecutionPolicy Bypass -File $tnF 2>&1
    $ErrorActionPreference = $tnEap
    $tnGot = if (Test-Path -LiteralPath $tnTo) { [IO.File]::ReadAllText($tnTo, $utf8) } else { '<none>' }
    if (-not ($tnGot -like '0|*not read*' -and $tnGot -notlike '*missing or Windows blocked*')) { $tnBad += "$(Split-Path $tnShell -Leaf): $tnGot" }
}
Check 'under ErrorActionPreference Stop with errors sent away, a line the exe writes to stderr is not taken for a missing exe, in either edition' (-not $tnBad) ($tnBad -join '; ')

# --- keys, through a pseudo-console -------------------------------------------
if (-not $script:ChatqIsWindows) { Write-Host '  skip  thin: the pseudo-console is Windows''' -ForegroundColor Yellow; return }
if (-not ('ChatqTestPty' -as [type])) {
    Add-Type -TypeDefinition @'
using System;
using System.IO;
using System.Text;
using System.Threading;
using System.Diagnostics;
using System.Text.RegularExpressions;
using System.Runtime.InteropServices;
using Microsoft.Win32.SafeHandles;
public sealed class ChatqTestPty : IDisposable {
    [StructLayout(LayoutKind.Sequential)] struct COORD { public short X; public short Y; }
    [StructLayout(LayoutKind.Sequential)] struct STARTUPINFO {
        public int cb; public IntPtr lpReserved, lpDesktop, lpTitle;
        public int dwX, dwY, dwXSize, dwYSize, dwXCountChars, dwYCountChars, dwFillAttribute, dwFlags;
        public short wShowWindow, cbReserved2; public IntPtr lpReserved2, hStdInput, hStdOutput, hStdError;
    }
    [StructLayout(LayoutKind.Sequential)] struct STARTUPINFOEX { public STARTUPINFO StartupInfo; public IntPtr lpAttributeList; }
    [StructLayout(LayoutKind.Sequential)] struct PROCESS_INFORMATION { public IntPtr hProcess, hThread; public int dwProcessId, dwThreadId; }
    [DllImport("kernel32.dll", SetLastError = true)] static extern bool CreatePipe(out IntPtr r, out IntPtr w, IntPtr sa, int size);
    [DllImport("kernel32.dll")] static extern int CreatePseudoConsole(COORD size, IntPtr hIn, IntPtr hOut, uint flags, out IntPtr hpc);
    [DllImport("kernel32.dll")] static extern void ClosePseudoConsole(IntPtr hpc);
    [DllImport("kernel32.dll", SetLastError = true)] static extern bool InitializeProcThreadAttributeList(IntPtr list, int count, int flags, ref IntPtr size);
    [DllImport("kernel32.dll", SetLastError = true)] static extern bool UpdateProcThreadAttribute(IntPtr list, uint flags, IntPtr attr, IntPtr value, IntPtr size, IntPtr prev, IntPtr ret);
    [DllImport("kernel32.dll")] static extern void DeleteProcThreadAttributeList(IntPtr list);
    [DllImport("kernel32.dll", SetLastError = true, CharSet = CharSet.Unicode)] static extern bool CreateProcessW(string app, StringBuilder cmd, IntPtr pa, IntPtr ta, bool inherit, uint flags, IntPtr env, string cwd, ref STARTUPINFOEX si, out PROCESS_INFORMATION pi);
    [DllImport("kernel32.dll")] static extern uint WaitForSingleObject(IntPtr h, uint ms);
    [DllImport("kernel32.dll")] static extern bool GetExitCodeProcess(IntPtr h, out uint code);
    [DllImport("kernel32.dll")] static extern bool TerminateProcess(IntPtr h, uint code);
    [DllImport("kernel32.dll")] static extern bool CloseHandle(IntPtr h);

    IntPtr hpc, process, list;
    readonly FileStream input, output;
    readonly StringBuilder said = new StringBuilder();
    readonly Thread reader;

    public ChatqTestPty(string commandLine, string cwd) {
        IntPtr inRead, inWrite, outRead, outWrite;
        if (!CreatePipe(out inRead, out inWrite, IntPtr.Zero, 0) || !CreatePipe(out outRead, out outWrite, IntPtr.Zero, 0)) throw new InvalidOperationException("pipe");
        COORD size; size.X = 200; size.Y = 50;
        int hr = CreatePseudoConsole(size, inRead, outWrite, 0, out hpc);
        CloseHandle(inRead); CloseHandle(outWrite);
        if (hr != 0) throw new InvalidOperationException("CreatePseudoConsole " + hr);
        input = new FileStream(new SafeFileHandle(inWrite, true), FileAccess.Write);
        output = new FileStream(new SafeFileHandle(outRead, true), FileAccess.Read);
        reader = new Thread(Read); reader.IsBackground = true; reader.Start();
        IntPtr bytes = IntPtr.Zero;
        InitializeProcThreadAttributeList(IntPtr.Zero, 1, 0, ref bytes);
        list = Marshal.AllocHGlobal(bytes);
        if (!InitializeProcThreadAttributeList(list, 1, 0, ref bytes)) throw new InvalidOperationException("attribute list");
        if (!UpdateProcThreadAttribute(list, 0, (IntPtr)0x00020016, hpc, (IntPtr)IntPtr.Size, IntPtr.Zero, IntPtr.Zero)) throw new InvalidOperationException("attribute");
        STARTUPINFOEX si = new STARTUPINFOEX();
        si.StartupInfo.cb = Marshal.SizeOf(typeof(STARTUPINFOEX));
        // no handles of this process's own: the child's are the pseudo-console's
        si.StartupInfo.dwFlags = 0x100;
        si.lpAttributeList = list;
        PROCESS_INFORMATION pi;
        if (!CreateProcessW(null, new StringBuilder(commandLine), IntPtr.Zero, IntPtr.Zero, false, 0x00080000, IntPtr.Zero, cwd, ref si, out pi)) throw new InvalidOperationException("start " + Marshal.GetLastWin32Error());
        process = pi.hProcess; CloseHandle(pi.hThread);
    }

    void Read() {
        byte[] buf = new byte[4096]; char[] chars = new char[8192];
        Decoder d = new UTF8Encoding(false).GetDecoder();
        try {
            int n;
            while ((n = output.Read(buf, 0, buf.Length)) > 0) {
                int c = d.GetChars(buf, 0, n, chars, 0);
                lock (said) said.Append(chars, 0, c);
            }
        }
        catch (IOException) { }
        catch (ObjectDisposedException) { }
    }

    public string Text {
        get { lock (said) return Regex.Replace(said.ToString(), "\u001b\\][^\u0007\u001b]*(\u0007|\u001b\\\\)|\u001b\\[[0-9;?]*[ -/]*[@-~]", ""); }
    }

    public bool WaitFor(string text, int ms) {
        Stopwatch t = Stopwatch.StartNew();
        while (!Text.Contains(text)) { if (t.ElapsedMilliseconds > ms) return false; Thread.Sleep(20); }
        return true;
    }

    public void Send(string keys) {
        byte[] b = new UTF8Encoding(false).GetBytes(keys);
        input.Write(b, 0, b.Length); input.Flush();
        // apart: a lone Esc is one only when nothing follows it at once
        Thread.Sleep(150);
    }

    // the exit code, or -1 while it still runs
    public int Exit(int ms) {
        if (WaitForSingleObject(process, (uint)ms) != 0) return -1;
        uint code; GetExitCodeProcess(process, out code); return (int)code;
    }

    public void Dispose() {
        // only the process this object started
        if (WaitForSingleObject(process, 0) != 0) TerminateProcess(process, 1);
        ClosePseudoConsole(hpc);
        reader.Join(2000);
        input.Dispose(); output.Dispose();
        DeleteProcThreadAttributeList(list); Marshal.FreeHGlobal(list);
        CloseHandle(process);
    }
}
'@
}
function Start-TnPty([string]$Command, $Bound) {
    $tnHow = @(Get-ChatCliArgs (ConvertTo-ChatCliRequest $Command $Bound))
    [ChatqTestPty]::new("`"$suiteCli`" $($tnHow[0]) `"$($tnHow[1])`"", $tnBase)
}

$tnPty = Start-TnPty 'probe-keys' @{}
try {
    $tnOk = $tnPty.WaitFor('probe [y/N]', 15000)
    if ($tnOk) { $tnPty.Send('y'); $tnOk = $tnPty.WaitFor('ready', 10000) }
    if ($tnOk) {
        foreach ($tnK in 'a', (U '\ud55c'), [char]::ConvertFromUtf32(0x1F600), "$([char]27)[A", "$([char]27)[B", "$([char]27)[D", "$([char]27)[C", "$([char]27)", "$([char]3)", "`r") { $tnPty.Send($tnK) }
    }
    $tnCode = $tnPty.Exit(10000)
    $null = $tnPty.WaitFor('key Enter', 3000)
    $tnKeys = @([regex]::Matches($tnPty.Text, 'key (U\+[0-9A-F]+|\w+)') | ForEach-Object { $_.Groups[1].Value }) -join ' '
    Check 'in a pseudo-console a [y/N] takes y, and typed letters, Korean, an emoji, the arrows, Esc, Ctrl+C and Enter each arrive as that key' (
        $tnPty.Text.Contains('yes=true') -and $tnCode -eq 0 -and $tnKeys -ceq 'U+0061 U+D55C U+1F600 Up Down Left Right Esc CtrlC Enter') "exit $tnCode; keys '$tnKeys'; $($tnPty.Text)"
}
finally { $tnPty.Dispose() }

$tnBad = @()
foreach ($tnK in 'n', "`r", "$([char]3)") {
    $tnPty = Start-TnPty 'probe-keys' @{}
    try {
        if ($tnPty.WaitFor('probe [y/N]', 15000)) { $tnPty.Send($tnK) }
        if (-not $tnPty.WaitFor('yes=false', 10000)) { $tnBad += "key $([int][char]$tnK): $($tnPty.Text)" }
    }
    finally { $tnPty.Dispose() }
}
Check 'n, Enter and Ctrl+C at a [y/N] are each no' (-not $tnBad) ($tnBad -join '; ')

$tnHow = @(Get-ChatCliArgs (ConvertTo-ChatCliRequest 'probe-keys' @{}))
$tnEap = $ErrorActionPreference
$ErrorActionPreference = 'Continue'
$tnOut = @('y' | & $suiteCli @tnHow 2>&1 | ForEach-Object { "$_" }) -join "`n"
$tnCode = $LASTEXITCODE
$ErrorActionPreference = $tnEap
Check 'with input redirected a question is not answered by what is piped in: it means no' ($tnOut -like '*yes=false*' -and $tnCode -eq 1) "$tnCode $tnOut"

$tnHow = @(Get-ChatCliArgs (ConvertTo-ChatCliRequest 'probe-keys' @{ Force = [switch]$true }))
$tnErrTo = Join-Path $tnBase 'asked.txt'
Remove-Item -LiteralPath $tnErrTo -Force -EA SilentlyContinue
$tnPty = [ChatqTestPty]::new("cmd.exe /d /s /c `"`"$suiteCli`" $($tnHow[0]) `"$($tnHow[1])`" 2>`"$tnErrTo`"`"", $tnBase)
try {
    $tnOk = $tnPty.WaitFor('yes=false', 10000)
    # it then waits for keys, holding the file: Enter ends it
    if ($tnOk) { $tnPty.Send("`r") }
    $null = $tnPty.Exit(5000)
    $tnGot = $tnPty.Text
}
finally { $tnPty.Dispose() }
$tnErr = if (Test-Path -LiteralPath $tnErrTo) { [IO.File]::ReadAllText($tnErrTo) } else { '<none>' }
Check 'with stderr sent away a question nobody would see is not asked: it means no, and says -Force where the command has it' (
    $tnOk -and $tnErr -like '*probe*not asked*-Force*') "$tnOk; stderr '$tnErr'; $tnGot"

$tnPty = Start-TnPty 'probe-echo' @{ Command = (U 'seen \ud55c\uae00') }
try {
    $tnOk = $tnPty.WaitFor((U 'seen \ud55c\uae00'), 15000)
    Check 'on a console the exe writes Korean as it is, with no code page set' $tnOk $tnPty.Text
}
finally { $tnPty.Dispose() }
