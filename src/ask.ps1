# Claude's questions on the phone.
#
# Seen: a chat you run yourself that asks with AskUserQuestion shows the
# question, every option and its description on the board and on its needs
# input alert's page. The transcript holds the whole pending call while the
# dialog is open, so this reads nothing the overlay does not read already.
#
# Answered (ask.on, on by default): a Claude Code PermissionRequest hook of
# chatq's, matcher AskUserQuestion, installed as a plugin (Install-ChatqAskHook)
# - Start-ChatqAskHook. Claude Code runs it beside the dialog, not in front
# of it: whichever answers first, the dialog or the hook, is the answer, and
# a hook killed at its timeout changes nothing. It writes a request into
# data/ask/, waits for the phone's sealed answer the watcher drops beside it,
# opens that answer itself with the phone's key, and prints the one decision
# line. Every failure is silence: no output, exit 0, the dialog as it was. It
# never denies. This rests on CLI behaviour the docs do not describe (spec
# S46), so the watcher checks every answer landed (Test-ChatqAskLanded).

# the last look at each transcript, by path: its length and write time, and
# what was pending then - a board built every 10 s parses nothing new
$script:ChatqAskCache = @{}
# the hook's requests; one file each, <rid>.req.json, and the phone's answer
# beside it, <rid>.ans.json
$script:ChatqAskDir = Join-Path $script:ChatqData 'ask'
# the CLI answers were first seen taken on (spec S46 part 1); older says no
$script:ChatqAskMin = '2.1.283'
# the watcher's answers sent, by rid, until Test-ChatqAskLanded has looked
$script:ChatqAskSent = @{}
# Test-ChatqAskHookAlive's answer per pid and start: a command line from CIM
# costs a tenth of a second
$script:ChatqAskAliveCache = @{}
$script:ChatqAskAliveSeam = $null   # tests: { param($Req) $true|$false }
$script:ChatqAskCliSeam = $null     # tests: { param([string[]]$ArgList) @{ Code; Out } }
$script:ChatqAskPluginName = 'chatq-ask'
$script:ChatqAskMarketName = 'chatq-local'

# what the phone is shown of a question - never what Claude gets, which is
# not cut at all. A question's parts past 16 KB lose their longest
# descriptions first, down to 300 characters.
$script:ChatqAskCaps = @{ Question = 2000; Header = 60; Label = 300; Description = 2000; Total = 16384; Squeeze = 300 }

function ConvertFrom-ChatqAskJson {
    # a transcript line or a request's questions, parsed: in pwsh 7.5 and
    # later with -DateKind String, since pwsh 7 turns a label that looks like
    # a time into [datetime] and back into other text. 5.1 never does; pwsh
    # 7.0-7.4 have no way to stop it (the hook itself runs in 5.1)
    param([string]$Text)
    if ($null -eq $script:ChatqAskDateKind) { $script:ChatqAskDateKind = [bool]((Get-Command ConvertFrom-Json).Parameters.ContainsKey('DateKind')) }
    if ($script:ChatqAskDateKind) { return ($Text | ConvertFrom-Json -DateKind String) }
    return ($Text | ConvertFrom-Json)
}

function ConvertTo-ChatqAskCut {
    # a text cut to -Max characters, never through a surrogate pair:
    # @{ S; Cut }
    param([string]$Text, [int]$Max)
    $t = [string]$Text
    if ($t.Length -le $Max) { return @{ S = $t; Cut = $false } }
    $n = $Max
    if ($n -gt 0 -and [char]::IsHighSurrogate($t[$n - 1])) { $n-- }
    return @{ S = $t.Substring(0, $n).TrimEnd() + $script:ChatqEllipsis; Cut = $true }
}

function ConvertTo-ChatqAskQuestions {
    <#
    The questions of a call's input, whole and in order: @(@{ t; h; m; o =
    @(@{ l; d }) }). What the phone is shown and what an answer is checked
    against both start here - Test-ChatqAskSame compares these, before any
    cut.
    #>
    param($CallInput)
    $qs = Get-ChatField $CallInput 'questions'
    return @(foreach ($q in @($qs)) {
            if (-not $q) { continue }
            @{
                t = [string](Get-ChatField $q 'question'); h = [string](Get-ChatField $q 'header'); m = [bool](Get-ChatField $q 'multiSelect')
                o = @(foreach ($o in @(Get-ChatField $q 'options')) { if ($o) { @{ l = [string](Get-ChatField $o 'label'); d = [string](Get-ChatField $o 'description') } } })
            }
        })
}

function Test-ChatqAskSame {
    <#
    Two sets of questions the same: as many questions, as many options in
    each, compared place by place - text, header, multiSelect, every label
    and description. Order counts: the phone answers by index.
    #>
    param([object[]]$A, [object[]]$B)
    $a = @($A); $b = @($B)
    if ($a.Count -ne $b.Count) { return $false }
    for ($i = 0; $i -lt $a.Count; $i++) {
        $x = $a[$i]; $y = $b[$i]
        if ([string]$x.t -cne [string]$y.t -or [string]$x.h -cne [string]$y.h -or [bool]$x.m -ne [bool]$y.m) { return $false }
        $xo = @($x.o); $yo = @($y.o)
        if ($xo.Count -ne $yo.Count) { return $false }
        for ($j = 0; $j -lt $xo.Count; $j++) {
            if ([string]$xo[$j].l -cne [string]$yo[$j].l -or [string]$xo[$j].d -cne [string]$yo[$j].d) { return $false }
        }
    }
    return $true
}

function Get-ChatqAskShown {
    <#
    The questions as the phone is shown them: 4 questions of 4 options at
    most, the tool's own limits (More counts the rest), each part capped, and
    once the whole passes 16 KB the longest descriptions cut first, to 300.
    @{ Questions; More; Cut } - a question @{ t; h; m; o = @(@{ l; d; x }) },
    x set on an option whose text was cut.
    #>
    param([object[]]$Questions)
    $caps = $script:ChatqAskCaps
    $more = 0
    $cut = $false
    $qs = @($Questions)
    if ($qs.Count -gt 4) { $more += $qs.Count - 4; $qs = @($qs[0..3]) }
    $shown = [System.Collections.Generic.List[object]]::new()
    foreach ($q in $qs) {
        $os = @($q.o)
        if ($os.Count -gt 4) { $more += $os.Count - 4; $os = @($os[0..3]) }
        $t = ConvertTo-ChatqAskCut $q.t $caps.Question
        $h = ConvertTo-ChatqAskCut $q.h $caps.Header
        if ($t.Cut -or $h.Cut) { $cut = $true }
        $opts = [System.Collections.Generic.List[object]]::new()
        foreach ($o in $os) {
            $l = ConvertTo-ChatqAskCut $o.l $caps.Label
            $d = ConvertTo-ChatqAskCut $o.d $caps.Description
            $x = [ordered]@{ l = $l.S; d = $d.S }
            if ($l.Cut -or $d.Cut) { $x['x'] = 1; $cut = $true }
            $opts.Add($x)
        }
        $shown.Add([ordered]@{ h = $h.S; t = $t.S; m = [bool]$q.m; o = @($opts.ToArray()) })
    }
    # past the total: the longest description first, each cut once, until it
    # fits or none is left to cut - every pass cuts one it has not, so it ends
    $size = { $n = 0; foreach ($q in $shown) { $n += $q.t.Length + $q.h.Length; foreach ($o in $q.o) { $n += $o.l.Length + $o.d.Length } }; $n }
    $squeezed = @{}
    while ((& $size) -gt $caps.Total) {
        $long = $null
        foreach ($q in $shown) { foreach ($o in $q.o) { if (-not $squeezed.ContainsKey($o) -and $o.d.Length -gt $caps.Squeeze -and (-not $long -or $o.d.Length -gt $long.d.Length)) { $long = $o } } }
        if (-not $long) { break }
        $squeezed[$long] = $true
        $long.d = (ConvertTo-ChatqAskCut $long.d ($caps.Squeeze - 1)).S
        $long['x'] = 1
        $cut = $true
    }
    return @{ Questions = @($shown.ToArray()); More = $more; Cut = $cut }
}

# Deferred: DEFERRED.md "Question features left out on purpose"
function Get-ChatqPendingAsk {
    <#
    The question a Claude transcript is waiting on: the newest AskUserQuestion
    call that is not a side chain's, with no tool_result for it and no real
    prompt (Test-ChatqRealPrompt) after it. The tail is read - 1 MB, then 4 MB
    when that holds no assistant record at all. @{ ToolUseId; At; Mode;
    Questions (whole, ConvertTo-ChatqAskQuestions); Raw (the call's input as
    parsed) } or $null. Kept by path, length and write time. Never throws.
    #>
    param([string]$Path)
    try {
        if (-not $Path) { return $null }
        $fi = [System.IO.FileInfo]::new($Path)
        if (-not $fi.Exists) { return $null }
        $c = $script:ChatqAskCache[$Path]
        if ($c -and $c.Len -eq $fi.Length -and $c.Mtime -eq $fi.LastWriteTimeUtc.Ticks) { return $c.Result }
        $result = $null
        foreach ($size in 1MB, 4MB) {
            $t = Read-ChatqTail $Path $size
            if (-not $t) { break }
            $lines = $t -split "`n"
            # the first line of a tail is cut in two
            $start = if ($size -lt $fi.Length) { 1 } else { 0 }
            $sawAssistant = $false
            $found = -1
            $call = $null
            $rec = $null
            for ($i = $lines.Count - 1; $i -ge $start; $i--) {
                $l = $lines[$i]
                if ($l.IndexOf('"type":"assistant"', [StringComparison]::Ordinal) -lt 0) { continue }
                $sawAssistant = $true
                if ($l.IndexOf('"AskUserQuestion"', [StringComparison]::Ordinal) -lt 0) { continue }
                $o = try { ConvertFrom-ChatqAskJson $l } catch { $null }
                if (-not $o -or [string]$o.type -ne 'assistant' -or $o.isSidechain -eq $true -or -not $o.message) { continue }
                foreach ($b in @($o.message.content)) {
                    if ($b -and $b.type -eq 'tool_use' -and [string]$b.name -eq 'AskUserQuestion') { $call = $b }
                }
                if ($call) { $found = $i; $rec = $o; break }
            }
            if (-not $call) {
                if (-not $sawAssistant -and $size -lt $fi.Length) { continue }
                break
            }
            $id = [string]$call.id
            $open = $true
            for ($i = $found + 1; $i -lt $lines.Count; $i++) {
                $l = $lines[$i]
                if ($id -and $l.IndexOf('"type":"tool_result"', [StringComparison]::Ordinal) -ge 0 -and $l.IndexOf("`"$id`"", [StringComparison]::Ordinal) -ge 0) { $open = $false; break }
                if (Test-ChatqRealPrompt $l) { $open = $false; break }
            }
            if ($open) {
                $result = [pscustomobject]@{
                    ToolUseId = $id; At = (ConvertTo-ChatqDate $rec.timestamp); Mode = (Get-ChatJsonString $t 'permissionMode')
                    Questions = @(ConvertTo-ChatqAskQuestions $call.input); Raw = $call.input
                }
            }
            break
        }
        $script:ChatqAskCache[$Path] = @{ Len = $fi.Length; Mtime = $fi.LastWriteTimeUtc.Ticks; Result = $result }
        return $result
    }
    catch { return $null }
}

function Get-ChatqAskView {
    <#
    What the board's open row and a needs input alert's page carry about a
    question the chat waits on: @{ k; at; more; cut; q } - k the call id's
    last 12, q the questions as Get-ChatqAskShown gives them - or $null when
    nothing is pending. Then whether the phone may answer it: can, with the
    request's rid, its digest qh and until; or can false and why (spec 5.1)
    - off, hook, term, cli, mode, busy, late - with what the words need.
    -Path is the chat's own transcript, found from its id: never one a
    request names. -Rc: the reply config, read when not given. -Requests:
    data/ask/ as read once for a whole board.
    #>
    param([string]$SessionId, [string]$Path, $Rc, $Cfg, [object[]]$Requests)
    $p = Get-ChatqPendingAsk $Path
    if (-not $p -or -not @($p.Questions).Count) { return $null }
    $s = Get-ChatqAskShown $p.Questions
    $id = [string]$p.ToolUseId
    $v = [ordered]@{
        k = $(if ($id.Length -gt 12) { $id.Substring($id.Length - 12) } else { $id })
        at = $(if ($p.At) { $p.At.ToUniversalTime().ToString('o') } else { $null })
        more = [int]$s.More; cut = [bool]$s.Cut; q = @($s.Questions)
    }
    try {
        if (-not $Cfg) { $Cfg = Get-ChatqConfig }
        if (-not $Rc) { $Rc = Get-ChatqReplyConfig $Cfg }
        if (-not (Get-ChatqAskConfig $Cfg).On -or -not $Rc.Links -or -not (Test-ChatqLinkChannel $Cfg)) { $v['can'] = $false; $v['why'] = 'off'; return $v }
        $req = Get-ChatqAskMatch $SessionId $p $Requests
        # Deferred: DEFERRED.md "A question open before the ask hook loaded"
        if (-not $req) { $v['can'] = $false; $v['why'] = 'hook'; return $v }
        $until = ConvertTo-ChatqDate $req.until
        $state = [string]$req.state
        if ($state -eq 'declined') {
            $v['can'] = $false; $v['why'] = [string]$req.why
            if ($req.why -eq 'mode') { $v['mode'] = [string]$req.mode; $v['cap'] = [string]$Rc.MaxMode }
            if ($req.why -eq 'cli') { $v['cli'] = [string]$req.cli }
            return $v
        }
        if ($state -eq 'open' -and $until -and $until -gt (Get-Date) -and (Test-ChatqAskHookAlive $req)) {
            $v['can'] = $true; $v['rid'] = [string]$req.rid
            $v['qh'] = Get-ChatqAskDigest ([string]$req.rid) ([string]$req.session) ([string]$req.questionsRaw)
            $v['until'] = $until.ToUniversalTime().ToString('o')
            return $v
        }
        $v['can'] = $false; $v['why'] = 'late'
        if ($until) { $v['until'] = $until.ToUniversalTime().ToString('o') }
    }
    catch { $v['can'] = $false; $v['why'] = 'hook' }
    return $v
}

#region answering: the request, the answer, the decision

function Get-ChatqAskConfig {
    # config.json's ask block with its defaults: On (on unless switched off -
    # since v1.2.3; Sync-ChatqAskHook puts the hook in place),
    # WaitMinutes (240; 5 to 720), MaxOpen (5; questions held at once, one
    # hidden PowerShell each)
    param($Cfg)
    if (-not $Cfg) { $Cfg = Get-ChatqConfig }
    $a = if ($Cfg -and $Cfg.PSObject.Properties['ask'] -and $Cfg.ask) { $Cfg.ask } else { [pscustomobject]@{} }
    $g = { param($n) if ($a.PSObject.Properties[$n]) { $a.$n } else { $null } }
    $wait = (& $g 'waitMinutes') -as [int]
    if (-not $wait -or $wait -lt 5 -or $wait -gt 720) { $wait = 240 }
    $max = (& $g 'maxOpen') -as [int]
    if (-not $max -or $max -lt 1 -or $max -gt 20) { $max = 5 }
    [pscustomobject]@{ On = ((& $g 'on') -ne $false); WaitMinutes = $wait; MaxOpen = $max; Manual = ((& $g 'manual') -eq $true) }
}

function Get-ChatqAskDigest {
    # what binds an answer to one question: b64url of the first 16 bytes of
    # SHA-256 over the request id, the chat and the questions as Claude sent
    # them - raw, never re-serialized
    param([string]$Rid, [string]$SessionId, [string]$QuestionsRaw)
    $u = New-Object System.Text.UTF8Encoding $false
    $sha = [System.Security.Cryptography.SHA256]::Create()
    try { $h = $sha.ComputeHash($u.GetBytes("chatq-ask`n$Rid`n$SessionId`n$QuestionsRaw")) } finally { $sha.Dispose() }
    return (ConvertTo-ChatqB64Url ([byte[]]$h[0..15]))
}

function Get-ChatqAskQuestionsOf {
    # the questions of a request's raw JSON, parsed as a transcript's are
    param([string]$QuestionsRaw)
    if (-not $QuestionsRaw) { return @() }
    $o = try { ConvertFrom-ChatqAskJson ('{"questions":' + $QuestionsRaw + '}') } catch { $null }
    if (-not $o) { return @() }
    return @(ConvertTo-ChatqAskQuestions $o)
}

function Get-ChatqAskRequests {
    # every request in data/ask/, each with its file's Path; one that does not
    # read is left out
    if (-not (Test-Path -LiteralPath $script:ChatqAskDir)) { return @() }
    return @(foreach ($f in @(Get-ChildItem -LiteralPath $script:ChatqAskDir -Filter '*.req.json' -File -EA SilentlyContinue)) {
            $o = Read-ChatqJson $f.FullName
            if (-not $o -or -not $o.rid) { continue }
            Add-Member -InputObject $o -NotePropertyName 'Path' -NotePropertyValue $f.FullName -Force
            $o
        })
}

function Test-ChatqAskHookAlive {
    <#
    Is a request's hook still there to take an answer: a Windows PowerShell
    (or pwsh) with that pid, started in the two minutes before the request
    was made, whose command line names ask-hook.ps1. The start and the
    command line both: Windows reuses a pid within minutes. Kept per pid and
    start, since CIM is slow.
    #>
    param($Req)
    if ($script:ChatqAskAliveSeam) { return [bool](& $script:ChatqAskAliveSeam $Req) }   # tests
    # a request with `lock` says its hook holds <rid>.lock: held is alive, a
    # missing file is a hook that ended. One without it (a hook from before
    # the lock) is read by its process, as below
    if ((Get-ChatField $Req 'lock') -eq $true) { return (Test-ChatqLockHeld (Join-Path $script:ChatqAskDir "$([string](Get-ChatField $Req 'rid')).lock")) }
    $hp = (Get-ChatField $Req 'hookPid') -as [int]
    $at = ConvertTo-ChatqDate (Get-ChatField $Req 'at')
    if (-not $hp -or -not $at) { return $false }
    $pr = Get-Process -Id $hp -EA SilentlyContinue
    if (-not $pr -or ($pr.ProcessName -notmatch '^(powershell|pwsh)$' -and $pr.ProcessName -ne 'chatqd')) { return $false }
    $st = try { $pr.StartTime } catch { $null }
    if (-not $st -or $st -gt $at.AddSeconds(5) -or $st -lt $at.AddMinutes(-2)) { return $false }
    $key = "$hp|$($st.Ticks)"
    if ($script:ChatqAskAliveCache.ContainsKey($key)) { return $script:ChatqAskAliveCache[$key] }
    # only a definite answer is kept: a CIM that failed once asks again next
    # time, never marks a live hook dead for the watcher's whole life
    $cim = try { Get-CimInstance Win32_Process -Filter "ProcessId=$hp" -EA Stop } catch { $null }
    if (-not $cim) { return $false }
    $ok = [bool](([string]$cim.CommandLine) -like '*ask-hook.ps1*' -or ([string]$cim.CommandLine) -like '* ask-hook *')
    $script:ChatqAskAliveCache[$key] = $ok
    return $ok
}

function Get-ChatqAskMatch {
    <#
    The request that stands for a pending question, whatever its state: of
    this session, its questions equal the call's (Test-ChatqAskSame, place by
    place), its tool_use id the call's when it has one - else made at or
    after the call - the newest of them. $null when none.
    #>
    param([string]$SessionId, $Pending, [object[]]$Requests)
    if (-not $Pending) { return $null }
    if ($null -eq $Requests) { $Requests = @(Get-ChatqAskRequests) }
    $best = $null
    $bestAt = $null
    foreach ($q in @($Requests)) {
        if (-not $q -or [string]$q.session -ne $SessionId) { continue }
        $tid = [string](Get-ChatField $q 'toolUseId')
        $at = ConvertTo-ChatqDate $q.at
        if ($tid) { if ($tid -ne [string]$Pending.ToolUseId) { continue } }
        elseif ($Pending.At -and $at -and $at -lt $Pending.At.AddSeconds(-5)) { continue }
        if (-not (Test-ChatqAskSame (Get-ChatqAskQuestionsOf ([string]$q.questionsRaw)) $Pending.Questions)) { continue }
        if (-not $best -or ($at -and $bestAt -and $at -gt $bestAt)) { $best = $q; $bestAt = $at }
    }
    return $best
}

#endregion

#region install: the hook as a Claude Code plugin of chatq's own

function Get-ChatqAskPluginDir { Join-Path $script:ChatqData 'claude-plugin' }

# Deferred: DEFERRED.md "The Windows PowerShell path built in eight places"
function Get-ChatqAskHookPsLine {
    # the PowerShell hook's command line: Windows PowerShell and the
    # launcher, absolute, forward slashes, double quotes. It is what the
    # question hook's command is with no chatqd (below), what stands behind
    # the native wrapper, what -Manual prints and what the checkpoint hook
    # starts (native/SPEC.md 5.5.3)
    $ps = Join-Path $(if ($env:SystemRoot) { $env:SystemRoot } else { 'C:\Windows' }) 'System32\WindowsPowerShell\v1.0\powershell.exe'
    if (-not $script:ChatqIsWindows) { $ps = (Get-Process -Id $PID).Path }
    $launcher = Join-Path (Join-Path $script:ChatRoot 'src') 'ask-hook.ps1'
    return ('"' + $ps.Replace('\', '/') + '" -NoLogo -NoProfile -NonInteractive -ExecutionPolicy Bypass -File "' + $launcher.Replace('\', '/') + '"')
}

function Get-ChatqAskHookCommand {
    <#
    The command the plugin's question hook runs. Claude Code on Windows runs
    it in Git Bash. With the hooks' decision native (Get-ChatqHookEngine) it
    is a wrapper: chatqd ask-hook when the exe is there to run, the
    PowerShell line when it is not (quarantined, or its bin/<version> pruned
    by a later update while an old chat still holds this command); no stdin
    is read before either. Otherwise the PowerShell line alone. Paths in
    single quotes, forward slashes, no dollar brace (the plugin's placeholder
    substitution has nothing to take). native/SPEC.md 5.5.3.
    #>
    $ps = Get-ChatqAskHookPsLine
    $eng = Get-ChatqHookEngine
    if ($eng.Engine -ne 'native') { return $ps }
    $exe = ConvertTo-ChatqBashPath $eng.Exe
    return "[ -x $exe ] && exec $exe ask-hook --root $(ConvertTo-ChatqBashPath ([string]$script:ChatRoot)); exec $ps"
}

function ConvertTo-ChatqBashPath {
    # a path as a hook's command has it in Git Bash: forward slashes, single
    # quotes
    param([string]$Path)
    return "'" + $Path.Replace('\', '/').Replace("'", "'\''") + "'"
}

function Get-ChatqPermitHookCommand {
    # the command of the approval hook (native/SPEC.md 5.5.9): chatqd alone,
    # silence when it is not there
    param([string]$Exe)
    $x = ConvertTo-ChatqBashPath $Exe
    return "[ -x $x ] && exec $x permit-hook --root $(ConvertTo-ChatqBashPath ([string]$script:ChatRoot)); exit 0"
}

function Get-ChatqCheckpointHookCommand {
    <#
    The command of the checkpoint's PostToolUse hook (src/queue.ps1, "A
    checkpoint before the limit"). It runs in Git Bash, where Claude Code on
    Windows runs hooks, and costs a tool call a few lines of bash - a
    PowerShell start costs about 2 s - unless the gate says a usage look is
    due or this chat is to be told: then the launcher is started, with the
    chat's id (the first UUID of the hook's input: session_id is written
    first) and whether a subagent made the call: agent_id is looked for in
    the first 4096 characters, and, only when the launcher is about to start,
    in the rest of the input too (a big tool_input before it must not make a
    subagent's call look like the chat's). The gate is
    data/checkpoint/gate, "<next look, epoch seconds> <key|->". No dollar
    brace in it: the plugin's placeholder substitution has nothing to take.
    With the hooks' decision native (Get-ChatqHookEngine), chatqd
    checkpoint-hook does the work in the launcher's place. No exec before it:
    it reads no stdin, so where it is missing, blocked, exits non-zero or is
    ended by timeout (5 s; /usr/bin, never Windows' own timeout.exe) the
    launcher still runs, in the same call. native/SPEC.md 5.5.3.
    #>
    $d = ([string]$script:ChatqData).Replace('\', '/').Replace("'", "'\''")
    $t = @'
g='@D@/checkpoint'; [ -f "$g/gate" ] || exit 0; IFS= read -r -N 4096 h; [[ $h =~ [0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12} ]] || exit 0; s=$BASH_REMATCH; a=0; case $h in *'"agent_id":"'*) a=1;; esac; { read -r t k < "$g/gate"; } 2>/dev/null || exit 0; printf -v n '%(%s)T' -1; d=1; if [ "$n" -lt "$t" ] 2>/dev/null; then d=0; [ "$k" = - ] && exit 0; [ $a = 1 ] && exit 0; [ -e "$g/told/$k/$s" ] && exit 0; fi; if [ $a = 0 ]; then r=$(cat); case $r in *'"agent_id":"'*) a=1;; esac; [ $a = 1 ] && [ $d = 0 ] && exit 0; fi; @NATIVE@exec @HOOK@ -Checkpoint -Session $s -Sub $a
'@
    $native = ''
    $eng = Get-ChatqHookEngine
    if ($eng.Engine -eq 'native') {
        $exe = ConvertTo-ChatqBashPath $eng.Exe
        $native = "[ -x $exe ] && /usr/bin/timeout 5 $exe checkpoint-hook --root $(ConvertTo-ChatqBashPath ([string]$script:ChatRoot)) --session `$s --sub `$a 2>/dev/null && exit 0; "
    }
    return $t.Trim().Replace('@D@', $d).Replace('@NATIVE@', $native).Replace('@HOOK@', (Get-ChatqAskHookPsLine))
}

# Deferred: DEFERRED.md "Signing chatq-overlay.exe"
function Get-ChatqSaverHookCommand {
    <#
    The command of the token saver's PreToolUse hook (docs/maintenance-spec.md
    8.3, ported with chatq-ask): this root's stable copy of
    chatq-overlay.exe, which no release moves (bin/current, spec 4.6), asked
    `hook wait` for this root. Claude Code on Windows runs it in Git Bash:
    forward slashes, double quotes. No dollar brace in it: the plugin's
    placeholder substitution has nothing to take.
    #>
    $root = ([string]$script:ChatRoot).Replace('\', '/').TrimEnd('/')
    return '"' + $root + '/bin/current/x86_64-pc-windows-msvc/chatq-overlay.exe" hook wait --root "' + $root + '"'
}

function Get-ChatqPluginWant {
    <#
    What the plugin chatq-ask is to hold: @{ Ask; Checkpoint; Saver; Permits;
    Any } - Ask the PermissionRequest hook (answers from the phone on and not
    -Manual), Checkpoint the PostToolUse hook (-Checkpoint set, on Windows),
    Saver the PreToolUse hook of the token saver (on Windows, while
    data/setup/choices.json has format 1 and tokenSaver warn or deny; a file
    missing, unreadable or of a newer format is off, as the hook reads it).
    Permits the hook for approvals in the user's own chats (native/SPEC.md
    5.5.9: permit.chats, on Windows, and the hooks' decision names a chatqd -
    there is no PowerShell one). Where permit.chats was never set it is on by
    default, and the hook is wanted once a phone is paired.
    -Cfg: config.json already read. -Ask, -Checkpoint, -Saver and -Permits put
    a value in the setting's place, for a change not saved yet.
    The saver's entry is the one PowerShell addition of
    docs/maintenance-spec.md 8.3, ported with chatq-ask (docs/rust-port-spec.md,
    Sync-ChatqAskHook's row).
    #>
    param($Cfg, $Ask = $null, $Checkpoint = $null, $Saver = $null, $Permits = $null)
    if ($null -eq $Cfg) { $Cfg = Get-ChatqConfig }
    $ac = Get-ChatqAskConfig $Cfg
    $a = if ($null -ne $Ask) { [bool]$Ask } else { [bool]($ac.On -and -not $ac.Manual) }
    $c = if ($null -ne $Checkpoint) { [bool]$Checkpoint } else { [bool](Get-ChatqCheckpoint $Cfg) }
    $c = [bool]($script:ChatqIsWindows -and $c)
    $s = if ($null -ne $Saver) { [bool]$Saver } else {
        $ch = Read-ChatqJson (Join-Path (Join-Path $script:ChatqData 'setup') 'choices.json')
        $fmt = if ($ch) { Get-ChatField $ch 'format' } else { $null }
        [bool]($ch -and ($null -eq $fmt -or ($fmt -as [int]) -le 1) -and ((Get-ChatField $ch 'tokenSaver') -cin 'warn', 'deny'))
    }
    $s = [bool]($script:ChatqIsWindows -and $s)
    $p = if ($null -ne $Permits) { [bool]$Permits } else {
        $pc = Get-ChatqPermitConfig $Cfg
        [bool]($pc.Chats -and ($pc.ChatsSet -or (Get-ChatqReplyConfig $Cfg).Links))
    }
    $p = [bool]($p -and $script:ChatqIsWindows -and (Get-ChatqHookEngine $Cfg).Engine -eq 'native')
    return @{ Ask = $a; Checkpoint = $c; Saver = $s; Permits = $p; Any = ($a -or $c -or $s -or $p) }
}

function Get-ChatqAskHooksBlock {
    # the hooks block, as the plugin's hooks.json and as -Manual prints it: a
    # PermissionRequest hook for AskUserQuestion, its timeout the longest wait
    # plus a minute - the hook's own deadline always comes first - and, when
    # the checkpoint is wanted, a PostToolUse hook for every tool, no status
    # message (it would flicker on every call) and, when the token saver is
    # wanted, a PreToolUse hook for Bash and Monitor. -Want: Get-ChatqPluginWant's.
    # -Manual: the question hook's command is the PowerShell line whatever
    # the hooks' decision says, since the block is for the user's own
    # settings, which Get-ChatqAskHookState -Manual looks in for ask-hook.ps1.
    # Approvals in your own chats are a second PermissionRequest entry, after
    # the question's, and never in the -Manual block (native/SPEC.md 5.5.9).
    param($Want, [switch]$Manual)
    if ($null -eq $Want) { $Want = Get-ChatqPluginWant }
    $b = [ordered]@{}
    if ($Want.Ask) {
        $h = [ordered]@{ type = 'command'; command = $(if ($Manual) { Get-ChatqAskHookPsLine } else { Get-ChatqAskHookCommand }); timeout = 720 * 60 + 60; statusMessage = 'chatq: your phone can answer this too' }
        $b['PermissionRequest'] = @([ordered]@{ matcher = 'AskUserQuestion'; hooks = @($h) })
    }
    if ($Want.Permits -and -not $Manual) {
        $eng = Get-ChatqHookEngine
        if ($eng.Engine -eq 'native') {
            $h = [ordered]@{ type = 'command'; command = (Get-ChatqPermitHookCommand $eng.Exe); timeout = 720 * 60 + 60 }
            $b['PermissionRequest'] = @(@($b['PermissionRequest'] | Where-Object { $_ }) + [ordered]@{ matcher = '*'; hooks = @($h) })
        }
    }
    if ($Want.Checkpoint) {
        $h = [ordered]@{ type = 'command'; command = (Get-ChatqCheckpointHookCommand); timeout = 60 }
        $b['PostToolUse'] = @([ordered]@{ matcher = '*'; hooks = @($h) })
    }
    # the token saver's wait hook (docs/maintenance-spec.md 8.3), no status
    # message either: it would show on every Bash call
    if ($Want.Saver) {
        $h = [ordered]@{ type = 'command'; command = (Get-ChatqSaverHookCommand); timeout = 10 }
        $b['PreToolUse'] = @([ordered]@{ matcher = 'Bash|Monitor'; hooks = @($h) })
    }
    return $b
}

function Get-ChatqAskPluginVersion {
    # chatq's version and a hash of what the hooks block says - its events,
    # matchers, timeouts and commands, as plain text: ConvertTo-Json writes a
    # quote another way in each PowerShell, and a version two of them read
    # differently would be updated back and forth. A chatq moved to another
    # folder, or the checkpoint turned on or off, is a new version, so an
    # update always takes it.
    param($Want)
    $block = Get-ChatqAskHooksBlock $Want
    $text = (@(foreach ($ev in $block.Keys) { foreach ($m in @($block[$ev])) { foreach ($h in @($m.hooks)) { "$ev|$($m.matcher)|$($h.timeout)|$($h.command)" } } }) -join "`n")
    $u = New-Object System.Text.UTF8Encoding $false
    $sha = [System.Security.Cryptography.SHA256]::Create()
    try { $h = $sha.ComputeHash($u.GetBytes($text)) } finally { $sha.Dispose() }
    return "$($script:ChatVersion)-$((-join ($h[0..3] | ForEach-Object { $_.ToString('x2') })))"
}

function Write-ChatqAskPlugin {
    # the local marketplace and its one plugin, in data/claude-plugin/
    param($Want)
    if ($null -eq $Want) { $Want = Get-ChatqPluginWant }
    $root = Get-ChatqAskPluginDir
    $plug = Join-Path $root 'chatq-ask'
    New-ChatqDir (Join-Path $root '.claude-plugin')
    New-ChatqDir (Join-Path $plug '.claude-plugin')
    New-ChatqDir (Join-Path $plug 'hooks')
    $desc = if ($Want.Ask) { "chatq: answer Claude's questions from your phone" }
    elseif ($Want.Saver -and -not $Want.Checkpoint) { 'chatq: every wait a background wait' }
    elseif ($Want.Permits -and -not $Want.Checkpoint) { "chatq: approve Claude's tool calls from your phone" }
    else { 'chatq: a handoff note before the usage limit' }
    Save-ChatqJson (Join-Path (Join-Path $root '.claude-plugin') 'marketplace.json') ([ordered]@{
            name = $script:ChatqAskMarketName; owner = [ordered]@{ name = 'chatq' }
            plugins = @([ordered]@{ name = $script:ChatqAskPluginName; source = './chatq-ask'; description = $desc })
        })
    Save-ChatqJson (Join-Path (Join-Path $plug '.claude-plugin') 'plugin.json') ([ordered]@{ name = $script:ChatqAskPluginName; version = (Get-ChatqAskPluginVersion $Want); description = $desc })
    Save-ChatqJson (Join-Path (Join-Path $plug 'hooks') 'hooks.json') ([ordered]@{ hooks = (Get-ChatqAskHooksBlock $Want) })
    return $root
}

function Invoke-ChatqAskCli {
    <#
    One claude plugin command: @{ Code; Out } - the exit code and what it
    printed. With the config dir of the chats chatq watches, set only when
    it is not the default one: CLAUDE_CONFIG_DIR at ~/.claude would move
    ~/.claude.json. $script:ChatqAskCliSeam for the tests.
    #>
    param([string[]]$ArgList)
    if ($script:ChatqAskCliSeam) { return (& $script:ChatqAskCliSeam $ArgList) }
    $exe = Find-ChatqExe 'claude'
    if (-not $exe) { return [pscustomobject]@{ Code = -1; Out = 'claude is not on PATH' } }
    $buf = [System.Collections.Generic.List[string]]::new()
    $env2 = @{}
    $default = Join-Path $HOME '.claude'
    if ($script:ChatClaudeHome -and -not [string]::Equals(([string]$script:ChatClaudeHome).TrimEnd('\', '/'), $default, [StringComparison]::OrdinalIgnoreCase)) { $env2['CLAUDE_CONFIG_DIR'] = [string]$script:ChatClaudeHome }
    try {
        $r = Invoke-ChatqProcess -Exe $exe -ArgList $ArgList -StdIn '' -TimeoutSec 120 -SetEnv $env2 -OnLine { param($l) $buf.Add($l) }
        return [pscustomobject]@{ Code = [int]$r.ExitCode; Out = ((@($buf) + @($r.StdErr)) -join "`n").Trim() }
    }
    catch { return [pscustomobject]@{ Code = -1; Out = $_.Exception.Message } }
}

function Uninstall-ChatqAskHook {
    # the plugin and its marketplace removed by Claude Code's CLI; the files
    # in data/claude-plugin/ go with them. @{ Ok; Say }
    $id = "$($script:ChatqAskPluginName)@$($script:ChatqAskMarketName)"
    $un = Invoke-ChatqAskCli @('plugin', 'uninstall', $id)
    if ($un.Code -ne 0 -and $un.Out -notmatch 'not (installed|found)') { return [pscustomobject]@{ Ok = $false; Say = "claude plugin uninstall failed: $(($un.Out -split "`n")[0])" } }
    $rm = Invoke-ChatqAskCli @('plugin', 'marketplace', 'remove', $script:ChatqAskMarketName)
    if ($rm.Code -ne 0 -and $rm.Out -notmatch 'not (found|configured)') { return [pscustomobject]@{ Ok = $false; Say = "claude plugin marketplace remove failed: $(($rm.Out -split "`n")[0])" } }
    Remove-Item -LiteralPath (Get-ChatqAskPluginDir) -Recurse -Force -EA SilentlyContinue
    Remove-Item -LiteralPath (Join-Path $script:ChatqAskDir 'hook.json') -Force -EA SilentlyContinue
    return [pscustomobject]@{ Ok = $true; Say = 'the question hook is removed' }
}

#endregion
