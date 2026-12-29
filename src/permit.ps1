# Cyberdeck Mk.5, src/permit.ps1: dot-sourced by Chat-Session-Agent-Mk5.ps1
# in its turn, never on its own - see the list there.

#region permit: a queued run asks the phone ------------------------------------
# A queued Claude run meets a permission prompt and nobody is at the PC to
# answer it. Before this the run was told no (--permission-prompts none) and
# the job parked as needs input. With permit.on, the run gets a bridge
# instead: an MCP server claude -p starts itself (--permission-prompt-tool),
# which is this same script loaded in a hidden Windows PowerShell and running
# Start-ChatqPermitBridge. Claude hands it each prompt and waits.
#
# The bridge does no network at all. It writes what is asked into
# data/permit/<jobId>/<rid>.req.json and waits. The watcher - the one process
# that polls the reply topic and sends pushes - sees the file on its next
# tick, sends a "permission" push whose link carries the request sealed for
# the phone (a card), and hands the phone's sealed answer back in
# <rid>.ans.json. The bridge believes an allow only when it opens that answer
# itself with the phone's key and it names this very request: anything that
# can write into data/ without the key can only ever make it say no.
#
# An allow is one call, as shown, and nothing more: no "always allow", no
# changed input, no other mode.

$script:ChatqPermitDir = Join-Path $script:ChatqData 'permit'
# a run whose bridge never came up says so here, for chatnotify, until one does
$script:ChatqPermitFailPath = Join-Path $script:ChatqPermitDir 'bridge-failed.json'
$script:ChatqPermitTool = 'mcp__chatqpermit__decide'
# A permission prompt of a chat the user runs, held by `chatqd permit-hook`
# (native/SPEC.md 5.5.9, permitlive.rs): its files, and the word that stands
# where a queued run has its job - a registry entry's permit.run too
$script:ChatqPermitLiveDir = Join-Path $script:ChatqData 'permit-live'
$script:ChatqPermitLive = 'live'
$script:ChatqPermitDefaultTools = @('Bash', 'PowerShell', 'Edit', 'Write', 'MultiEdit', 'NotebookEdit', 'WebFetch')
$script:ChatqPermitProtocols = @('2024-11-05', '2025-03-26', '2025-06-18', '2025-11-25')
# when this process sent each permission push, for the cap of 20 an hour
$script:ChatqPermitAsked = [System.Collections.Generic.List[datetime]]::new()
# tests only: the bridge's deadline in seconds instead of permit.waitMinutes,
# and the exe the launch names instead of Windows PowerShell
$script:ChatqPermitWaitSeconds = $null
$script:ChatqPermitExeSeam = $null
# a guarded folder's long and short forms (Get-ChatqPermitDirForms), by path
$script:ChatqPermitDirForms = @{}

function Get-ChatqPermitConfig {
    # config.json's permit block with its defaults: On (off unless true),
    # WaitMinutes (1-25, 10), Tools (the names and mcp__ patterns the phone
    # may approve), MaxPerRun (10), Chats (approvals in the user's own chats:
    # on by default, and once set for JSON true alone, since a phone's Allow
    # runs a command here), ChatsSet (it was set, on or off)
    param($Cfg)
    if (-not $Cfg) { $Cfg = Get-ChatqConfig }
    $p = if ($Cfg.PSObject.Properties['permit'] -and $Cfg.permit) { $Cfg.permit } else { [pscustomobject]@{} }
    $has = { param($n) [bool]($p.PSObject.Properties[$n] -and $null -ne $p.$n) }
    $wait = 10
    if ((& $has 'waitMinutes') -and ($p.waitMinutes -as [int]) -ge 1) { $wait = [Math]::Min(25, [int]$p.waitMinutes) }
    $tools = @($script:ChatqPermitDefaultTools)
    if ((& $has 'tools') -and @($p.tools).Count) { $tools = @(@($p.tools) | ForEach-Object { [string]$_ } | Where-Object { $_ }) }
    $max = 10
    if ((& $has 'maxPerRun') -and ($p.maxPerRun -as [int]) -ge 1) { $max = [int]$p.maxPerRun }
    $chatsSet = & $has 'chats'
    $chats = [bool](-not $chatsSet -or ($p.chats -is [bool] -and $p.chats))
    [pscustomobject]@{ On = [bool]((& $has 'on') -and $p.on -eq $true); WaitMinutes = $wait; Tools = $tools; MaxPerRun = $max; Chats = $chats; ChatsSet = $chatsSet }
}

#endregion

#region permit: the bridge, a stdio MCP server -----------------------------------

function Get-ChatqJsonStringEnd {
    # the index just past the closing quote of the JSON string that opens at
    # $At, or -1: every quote is looked at, and one with an odd run of
    # backslashes before it is inside the string
    param([string]$Json, [int]$At)
    $j = $At + 1
    while ($true) {
        $k = $Json.IndexOf('"', $j)
        if ($k -lt 0) { return -1 }
        $b = 0
        $x = $k - 1
        while ($x -gt $At -and $Json[$x] -eq '\') { $b++; $x-- }
        if (($b % 2) -eq 0) { return $k + 1 }
        $j = $k + 1
    }
}

function Skip-ChatqJsonValue {
    # the index just past the JSON value that starts at $At, or -1. Jumps
    # from one quote or bracket to the next, so a request holding a large
    # file's contents is read in a few steps, not character by character.
    param([string]$Json, [int]$At)
    if ($At -ge $Json.Length) { return -1 }
    $c = $Json[$At]
    if ($c -eq '"') { return (Get-ChatqJsonStringEnd $Json $At) }
    if ($c -eq '{' -or $c -eq '[') {
        $depth = 0
        $j = $At
        $stops = [char[]]@('"', '{', '}', '[', ']')
        while ($true) {
            $k = $Json.IndexOfAny($stops, $j)
            if ($k -lt 0) { return -1 }
            $ch = $Json[$k]
            if ($ch -eq '"') { $e = Get-ChatqJsonStringEnd $Json $k; if ($e -lt 0) { return -1 }; $j = $e; continue }
            if ($ch -eq '{' -or $ch -eq '[') { $depth++ }
            else { $depth--; if ($depth -eq 0) { return $k + 1 } }
            $j = $k + 1
        }
    }
    $k = $Json.IndexOfAny([char[]]@(',', '}', ']', ' ', "`t", "`r", "`n"), $At)
    if ($k -lt 0) { return $Json.Length }
    return $k
}

#endregion

#region permit: the watcher's side ------------------------------------------------

function Get-ChatqPermitCardKeys {
    # the card's own keys: from the phone's key D and the alert's id, as the
    # reply's are, but under "chatq-card:" - the direction PC to phone gets
    # keys of its own
    param([byte[]]$Master, [string]$Aid)
    return (Get-ChatqLabelKeys $Master 'chatq-card:' $Aid)
}

function Protect-ChatqPermitCard {
    <#
    Seal what the phone shows of a request for the phone alone: AES-256-CBC
    and an HMAC over it, under keys from the phone's key and the alert's id.
    "chatq1c." + aid + "." + b64url(iv) + "." + b64url(ciphertext) + "." +
    b64url(mac). Neither Join nor ntfy can read or change it. -Iv fixes it
    for the test vector.
    #>
    param([byte[]]$Master, [string]$Aid, [string]$Card, [byte[]]$Iv)
    $u = New-Object System.Text.UTF8Encoding $false
    $ks = Get-ChatqPermitCardKeys $Master $Aid
    return (Protect-ChatqSealed $ks 'chatq1c' $Aid ($u.GetBytes($Card)) $Iv)
}

function Get-ChatqPermitWaitText {
    # " - asks the phone: Bash, until 10:17" for a running job that waits
    # on the phone, else ''
    param($Job)
    $w = Get-ChatField $Job 'permitWaiting'
    if (-not $w) { return '' }
    $u = ConvertTo-ChatqDate (Get-ChatField $w 'until')
    if (-not $u -or $u -lt (Get-Date)) { return '' }
    return " $($script:ChatqDot) asks the phone: $(Get-ChatField $w 'tool'), until $($u.ToLocalTime().ToString('HH:mm'))"
}

function ConvertFrom-ChatqPermitEntry {
    # an alert's permit block as replies.json holds it, as a hashtable with
    # its times as UTC strings, whichever PowerShell read it
    param($P)
    if (-not $P) { return $null }
    $iso = { param($v) $x = ConvertTo-ChatqDate $v; if ($x) { $x.ToUniversalTime().ToString('o') } else { $null } }
    $s = { param($n) $v = Get-ChatField $P $n; if ($null -ne $v -and '' -ne $v) { [string]$v } else { $null } }
    return @{
        run = & $s 'run'; rid = & $s 'rid'; digest = & $s 'digest'; until = & $iso (Get-ChatField $P 'until')
        state = & $s 'state'; tool = & $s 'tool'; toolUseId = & $s 'toolUseId'
        asked = & $iso (Get-ChatField $P 'asked'); answeredAt = & $iso (Get-ChatField $P 'answeredAt')
    }
}

function ConvertTo-ChatqPermitEntry {
    # and back, in a fixed order, for Save-ChatqReplyState
    param($P)
    return [ordered]@{
        run = $P['run']; rid = $P['rid']; digest = $P['digest']; until = $P['until']; state = $P['state']
        tool = $P['tool']; toolUseId = $P['toolUseId']; asked = $P['asked']; answeredAt = $P['answeredAt']
    }
}

#endregion

#region permit: the hook in Codex's and Copilot CLI's own files (native/SPEC.md 5.5.9) ---
# Only chatnotify and chatuninstall write here. Every other entry of the file
# and its layout stay: the text is cut and pasted, never written from a parse.

function Get-ChatqPermitChatsIn {
    # permit.chatsIn: a list naming codex and copilotcli, else nothing
    param($Cfg)
    if (-not $Cfg) { $Cfg = Get-ChatqConfig }
    $p = if ($Cfg.PSObject.Properties['permit']) { $Cfg.permit } else { $null }
    # assigned inside the if: the value of an if unrolls a list of one
    $v = $null
    if ($p -and $p.PSObject.Properties['chatsIn']) { $v = $p.chatsIn }
    if ($v -isnot [array]) { return @() }
    return @('codex', 'copilotcli' | Where-Object { $v -contains $_ })
}

function Get-ChatqPermitCliName {
    param([string]$Cli)
    if ($Cli -eq 'codex') { 'Codex' } else { 'Copilot CLI' }
}

function Get-ChatqPermitCliFile {
    # Codex's one hooks.json; for Copilot CLI, which reads every file of its
    # hooks folder, one of chatq's own
    param([string]$Cli)
    if ($Cli -eq 'codex') { return (Join-Path $script:ChatCodexHome 'hooks.json') }
    return (Join-Path (Join-Path $script:ChatCopilotCliHome 'hooks') 'chatq-permit.json')
}

function Get-ChatqPermitCliEntry {
    <#
    The entry as the CLI's file holds it, or $null for a path no command line
    can carry. Codex runs a command in the session's shell, PowerShell or
    cmd: `cmd.exe /d /c call` reads the same in both. Copilot CLI takes the
    exe and its arguments with no shell (exec), and its matcher keeps the
    hook to the two tools chatq knows.
    #>
    param([string]$Cli, [string]$Exe)
    $root = ([string]$script:ChatRoot).TrimEnd('\', '/')
    if ($Cli -eq 'codex') {
        if ("$Exe$root" -match '[%$`!^&",;=]') { return $null }
        $cmd = "cmd.exe /d /c call `"$($Exe.Replace('/', '\'))`" permit-hook --root `"$($root.Replace('/', '\'))`" --provider codex"
        return [ordered]@{ matcher = '*'; hooks = @([ordered]@{ type = 'command'; command = $cmd; timeout = 43260 }) }
    }
    return [ordered]@{ type = 'command'; matcher = 'bash|powershell'; exec = $Exe
        args = @('permit-hook', '--root', $root, '--provider', 'copilotcli'); timeoutSec = 43260 }
}

function Test-ChatqPermitCliOurs {
    # is one handler, parsed, chatq's for that CLI
    param($Handler, [string]$Cli)
    if (-not $Handler) { return $false }
    $line = @([string](Get-ChatField $Handler 'command'); [string](Get-ChatField $Handler 'exec')
        @(Get-ChatField $Handler 'args') | ForEach-Object { [string]$_ }) -join ' '
    return ($line -match "chatqd.*\bpermit-hook\b.*--provider $Cli\b")
}

function Get-ChatqJsonParts {
    # the members of the object, or the items of the array, that opens at $At:
    # @{ Key; Start; Value; End } each; $Close is the closing bracket's index
    param([string]$Json, [int]$At, [ref]$Close)
    $ws = { param($i) while ($i -lt $Json.Length -and [char]::IsWhiteSpace($Json[$i])) { $i++ }; $i }
    $isObj = $Json[$At] -eq '{'
    $parts = [System.Collections.Generic.List[object]]::new()
    $i = & $ws ($At + 1)
    while ($i -lt $Json.Length -and $Json[$i] -ne '}' -and $Json[$i] -ne ']') {
        $start = $i; $key = $null
        if ($isObj) {
            $ke = Get-ChatqJsonStringEnd $Json $i
            if ($ke -lt 0) { throw 'not JSON' }
            $key = $Json.Substring($i + 1, $ke - $i - 2)
            $i = & $ws ((& $ws $ke) + 1)
        }
        $end = Skip-ChatqJsonValue $Json $i
        if ($end -le $i) { throw 'not JSON' }
        $parts.Add([pscustomobject]@{ Key = $key; Start = $start; Value = $i; End = $end })
        $i = & $ws $end
        if ($i -lt $Json.Length -and $Json[$i] -eq ',') { $i = & $ws ($i + 1) }
    }
    $Close.Value = $i
    return , $parts.ToArray()
}

function ConvertTo-ChatqIndentedJson {
    # $Value laid out under $Pad by $Unit; on one line when $Unit is ''
    param($Value, [string]$Pad, [string]$Unit, [string]$Eol)
    $deep = $Pad + $Unit
    $items = $null; $open = '['; $shut = ']'
    if ($Value -is [System.Collections.IDictionary]) {
        $open = '{'; $shut = '}'
        $colon = if ($Unit) { ': ' } else { ':' }
        $items = @(foreach ($k in $Value.Keys) { "`"$k`"$colon$(ConvertTo-ChatqIndentedJson $Value[$k] $deep $Unit $Eol)" })
    }
    elseif ($Value -is [array]) { $items = @(foreach ($v in $Value) { ConvertTo-ChatqIndentedJson $v $deep $Unit $Eol }) }
    else { return (ConvertTo-Json -InputObject $Value -Compress) }
    if (-not $Unit) { return "$open$($items -join ',')$shut" }
    return "$open$Eol$deep$($items -join ",$Eol$deep")$Eol$Pad$shut"
}

function Add-ChatqJsonPart {
    # $Json with one more member ($Key) or item at the end of the container at
    # $At, spaced as the one before it
    param([string]$Json, [int]$At, $Value, [string]$Key, [string]$Unit, [string]$Eol)
    $close = 0
    $parts = Get-ChatqJsonParts $Json $At ([ref]$close)
    $lineStart = $Json.LastIndexOf("`n", $At) + 1
    $outer = [regex]::Match($Json.Substring($lineStart, $At - $lineStart), '^[ \t]*').Value
    if ($parts.Count) {
        $last = $parts[$parts.Count - 1]
        $k = $last.Start - 1
        while ($k -gt $At -and [char]::IsWhiteSpace($Json[$k])) { $k-- }
        $gap = $Json.Substring($k + 1, $last.Start - $k - 1)
        if ($gap.Contains("`n")) { $pad = $gap.Substring($gap.LastIndexOf("`n") + 1) }
        else { $pad = ''; $Unit = '' }
    }
    else {
        $pad = $outer + $Unit
        $gap = if ($Unit) { $Eol + $pad } else { '' }
    }
    $text = ConvertTo-ChatqIndentedJson $Value $pad $Unit $Eol
    if ($Key) { $text = "`"$Key`"$(if ($Unit) { ': ' } else { ':' })$text" }
    if ($parts.Count) { return $Json.Insert($parts[$parts.Count - 1].End, ",$gap$text") }
    $after = if ($Unit) { $Eol + $outer } else { '' }
    return $Json.Substring(0, $At + 1) + $gap + $text + $after + $Json.Substring($close)
}

function Remove-ChatqJsonPart {
    # $Json without part $Index of the container at $At; what Add- put is
    # taken back to the byte
    param([string]$Json, [int]$At, [int]$Index)
    $close = 0
    $parts = Get-ChatqJsonParts $Json $At ([ref]$close)
    if ($parts.Count -eq 1) { $from = $At + 1; $to = $close }
    elseif ($Index -eq $parts.Count - 1) { $from = $parts[$Index - 1].End; $to = $parts[$Index].End }
    else { $from = $parts[$Index].Start; $to = $parts[$Index + 1].Start }
    return $Json.Remove($from, $to - $from)
}

function Edit-ChatqPermitCliText {
    <#
    $Json, a hooks file's text, with chatq's handlers for $Cli taken out and,
    given $Entry, that one added at the end of the event's list. A group of
    Codex's that held chatq's handler alone goes with it, and a list or a
    hooks object left empty by that goes too. Throws for a file whose hooks
    are not the shape the CLI reads.
    #>
    param([string]$Json, [string]$Cli, $Entry)
    $ev = if ($Cli -eq 'codex') { 'PermissionRequest' } else { 'permissionRequest' }
    $eol = if ($Json.Contains("`r`n")) { "`r`n" } else { "`n" }
    $m = [regex]::Match($Json, '\n([ \t]+)\S')
    $unit = if ($m.Success) { $m.Groups[1].Value } elseif ($Json.TrimEnd().Contains("`n")) { '  ' } else { '' }
    if ($unit.Length -gt 4) { $unit = '  ' }
    $close = 0
    $find = {
        # the value of member $k of the object at $at, -1 for none
        param($at, $k)
        $i = 0
        foreach ($p in (Get-ChatqJsonParts $Json $at ([ref]$close))) {
            if ($p.Key -ceq $k) { return @{ At = $p.Value; Index = $i } }
            $i++
        }
        return @{ At = -1; Index = -1 }
    }
    $root = $Json.IndexOf('{')
    if ($root -lt 0 -or $Json.Substring(0, $root).Trim([char]0xFEFF, ' ', "`t", "`r", "`n")) { throw 'it is not a JSON object' }
    $hooks = & $find $root 'hooks'
    if ($hooks.At -ge 0 -and $Json[$hooks.At] -ne '{') { throw 'its hooks are no object' }
    $list = if ($hooks.At -ge 0) { & $find $hooks.At $ev } else { @{ At = -1; Index = -1 } }
    if ($list.At -ge 0 -and $Json[$list.At] -ne '[') { throw "its $ev is no list" }

    $removed = $false
    if ($list.At -ge 0) {
        $items = Get-ChatqJsonParts $Json $list.At ([ref]$close)
        for ($i = $items.Count - 1; $i -ge 0; $i--) {
            $o = $Json.Substring($items[$i].Value, $items[$i].End - $items[$i].Value) | ConvertFrom-Json
            if (Test-ChatqPermitCliOurs $o $Cli) { $Json = Remove-ChatqJsonPart $Json $list.At $i; $removed = $true; continue }
            $inner = @(Get-ChatField $o 'hooks')
            $mine = @(for ($j = 0; $j -lt $inner.Count; $j++) { if (Test-ChatqPermitCliOurs $inner[$j] $Cli) { $j } })
            if (-not $mine.Count) { continue }
            $removed = $true
            if ($mine.Count -eq $inner.Count) { $Json = Remove-ChatqJsonPart $Json $list.At $i; continue }
            $at = (& $find $items[$i].Value 'hooks').At
            for ($j = $mine.Count - 1; $j -ge 0; $j--) { $Json = Remove-ChatqJsonPart $Json $at $mine[$j] }
        }
    }
    if ($Entry) {
        if ($hooks.At -lt 0) { return (Add-ChatqJsonPart $Json $root ([ordered]@{ $ev = @($Entry) }) 'hooks' $unit $eol) }
        if ($list.At -lt 0) { return (Add-ChatqJsonPart $Json $hooks.At @($Entry) $ev $unit $eol) }
        return (Add-ChatqJsonPart $Json $list.At $Entry '' $unit $eol)
    }
    if ($removed) {
        if (-not (Get-ChatqJsonParts $Json $list.At ([ref]$close)).Count) {
            $Json = Remove-ChatqJsonPart $Json $hooks.At $list.Index
            if (-not (Get-ChatqJsonParts $Json $hooks.At ([ref]$close)).Count) { $Json = Remove-ChatqJsonPart $Json $root $hooks.Index }
        }
    }
    return $Json
}

function Set-ChatqPermitCliHook {
    <#
    chatq's entry in $Cli's hook file: added or renewed with -Exe, removed
    without. The file as it was is copied beside it as .bak first. One that
    does not read is left alone. @{ Ok; Changed; Why }
    #>
    param([string]$Cli, [string]$Exe)
    $path = Get-ChatqPermitCliFile $Cli
    $r = [pscustomobject]@{ Ok = $true; Changed = $false; Why = $null; Path = $path }
    try {
        $there = Test-Path -LiteralPath $path
        if (-not $there -and -not $Exe) { return $r }
        $entry = $null
        if ($Exe) {
            $entry = Get-ChatqPermitCliEntry $Cli $Exe
            if (-not $entry) { throw "chatq's folder has a character no command line carries" }
        }
        $bom = $false
        $old = if ($Cli -eq 'codex') { '{}' } else { "{`n  `"version`": 1`n}`n" }
        if ($there) {
            $bytes = [System.IO.File]::ReadAllBytes($path)
            $bom = $bytes.Length -ge 3 -and $bytes[0] -eq 0xEF -and $bytes[1] -eq 0xBB -and $bytes[2] -eq 0xBF
            $skip = if ($bom) { 3 } else { 0 }
            $old = (New-Object System.Text.UTF8Encoding $false, $true).GetString($bytes, $skip, $bytes.Length - $skip)
            # off, and nothing of chatq's in it: not read any further
            if (-not $Exe -and $old -notmatch 'permit-hook') { return $r }
            if (-not $old.Trim()) { $old = '{}' }
            $null = $old | ConvertFrom-Json -ErrorAction Stop
        }
        elseif ($Cli -eq 'codex') { $old = "{`n}`n" }
        $new = Edit-ChatqPermitCliText $old $Cli $entry
        $null = $new | ConvertFrom-Json -ErrorAction Stop
        if ($there -and $new -ceq $old) { return $r }
        if ($there) { Copy-Item -LiteralPath $path -Destination "$path.bak" -Force }
        # a file left holding nothing is one chatq made
        $left = $new -replace '\s', ''
        if (-not $entry -and ($left -ceq '{}' -or ($Cli -ne 'codex' -and $left -ceq '{"version":1}'))) { Remove-Item -LiteralPath $path -Force }
        else {
            New-ChatqDir (Split-Path $path -Parent)
            [System.IO.File]::WriteAllText($path, $new, (New-Object System.Text.UTF8Encoding $bom))
        }
        $r.Changed = $true
    }
    catch { $r.Ok = $false; $r.Why = "$path was left alone: $($_.Exception.Message)" }
    return $r
}

#endregion
