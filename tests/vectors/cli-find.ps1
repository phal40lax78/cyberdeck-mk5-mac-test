# tests/vectors/cli-find.ps1: native/vectors/cli-find.json, chatfind as
# chatq-cli answers it (native/overlay/cli/src/cmd/find.rs, which replays it):
# which rows of the index match, in what order, and each object's fields.
#
# input {cwd, needle, [deep], [all], [allProjects], chats: [{at, provider, id,
# group, [cwd], title, [titled], [hidden], ago, mtimeAgo, [first], [last],
# [lines], [pad], [gone]}]}: a chat is its index row, its file at `at` (lines,
# then pad bytes; none where gone), and how many seconds before now it was
# (ago) and was written (mtimeAgo). now and the zone are Get-NvCfdClock's.
# The answer is the objects' values in the objects' order of names.
#
# Find-ChatSessions is the oracle. The object around each of its matches was
# chatfind's own, gone with its body: Invoke-NvCfdFind keeps it.

function Get-NvCfdClock { [ordered]@{ now = '2026-11-02T03:00:00Z'; zone = 'Korea Standard Time' } }

function New-NvCfdChat([string]$At, [string]$Title, $O = @{}) {
    $c = [ordered]@{ at = $At; provider = 'claude'; id = ($At -replace '[^a-z0-9]', ''); group = 'D--work-app'; title = $Title; ago = 7200; mtimeAgo = 3600 }
    # sorted: a hashtable's key order differs between 5.1 and pwsh 7
    foreach ($k in @($O.Keys | Sort-Object)) { $c[$k] = $O[$k] }
    return $c
}

function New-NvCfdCase([string]$Name, [string]$Needle, $Chats, $O = @{}) {
    $in = [ordered]@{ cwd = 'D:\work\app'; needle = $Needle }
    foreach ($k in @($O.Keys | Sort-Object)) { $in[$k] = $O[$k] }
    $in['chats'] = @($Chats)
    [ordered]@{ name = $Name; input = $in }
}

function New-NvCfdRows($In, [string]$Data, [datetime]$now) {
    # the case's index rows, its files made under $Data
    $rows = @(foreach ($c in @($In.chats)) {
            $p = Join-Path $Data ([string]$c.at)
            if (-not (Get-NvHas $c 'gone')) {
                $null = New-Item -ItemType Directory -Path (Split-Path $p -Parent) -Force
                $text = ''
                if (Get-NvHas $c 'lines') { $text = (@($c.lines) -join "`n") + "`n" }
                if (Get-NvHas $c 'pad') { $text += 'x' * [int]$c.pad }
                [IO.File]::WriteAllText($p, $text, $script:NvUtf8)
                [IO.File]::SetLastWriteTimeUtc($p, $now.ToUniversalTime().AddSeconds(-[int]$c.mtimeAgo))
            }
            [pscustomobject]@{
                Provider = [string]$c.provider; Path = $p; Id = [string]$c.id; Title = [string]$c.title
                Titled = $(if (Get-NvHas $c 'titled') { [string]$c.titled } else { 'first prompt' })
                Group = [string]$c.group; Cwd = $(if (Get-NvHas $c 'cwd') { [string]$c.cwd } else { '' })
                Hidden = [bool](Get-NvHas $c 'hidden'); When = $now.AddSeconds(-[int]$c.ago).ToString('o')
                First = @(if (Get-NvHas $c 'first') { $c.first }); Last = @(if (Get-NvHas $c 'last') { $c.last })
            }
        })
    return , $rows
}

function Invoke-NvCfdFind($In, [string]$Data) {
    $clock = Get-NvCfdClock
    $now = [datetime]::Parse($clock.now, $script:NvInv, [System.Globalization.DateTimeStyles]::RoundtripKind).ToLocalTime()
    $rows = New-NvCfdRows $In $Data $now
    # the index as the case has it, the case's folder as this one, and an age
    # counted from the case's now
    function Sync-ChatIndex { param([string[]]$Provider, [switch]$Force) $rows }
    $select = ${function:Select-ChatInProject}
    function Select-ChatInProject { param([object[]]$Rows, [switch]$AllProjects) & $select $Rows -AllProjects:$AllProjects -Cwd ([string]$In.cwd) }
    $age = ${function:Get-ChatAge}
    function Get-ChatAge { param([datetime]$When) & $age ($When.ToLocalTime().AddTicks(([datetime]::Now - $now).Ticks)) }
    $found = @(Find-ChatSessions -Needle ([string]$In.needle) -Deep:(Get-NvHas $In 'deep') -All:(Get-NvHas $In 'all') -AllProjects:(Get-NvHas $In 'allProjects'))
    $objects = @(foreach ($m in $found) {
            $r = $m.Record
            , [object[]]@(
                [string]$r.Title, [string]$r.TitleSource, [string]$m.Provider, [string]$r.Id, [string]$r.Group,
                (Get-ChatAge $r.When), $r.When.ToString('yyyy-MM-dd HH:mm'), (Get-ChatAge $m.File.LastWriteTime),
                [double][math]::Round($m.File.Length / 1MB, 2), [string](Format-ChatMessages $r.First),
                $(if (($r.First -join "`n") -eq ($r.Last -join "`n")) { '(same)' } else { [string](Format-ChatMessages $r.Last) }))
        })
    return , $objects
}

Register-NvVector 'cli-find' 'chatfind: Find-ChatSessions'' rows and the object made of each: native/overlay/cli/src/cmd/find.rs (tests/vectors/cli-find.ps1)' -Cases {
    $hangul = U '\uD55C\uAE00 \uC81C\uBAA9'
    $three = @(
        (New-NvCfdChat 'a/one.jsonl' 'Fix the Brownout on boot' @{ first = @('why does it reset'); last = @('try a bigger cap') }),
        (New-NvCfdChat 'a/two.jsonl' 'Another chat' @{ first = @('the BROWNOUT again', 'second'); last = @('the brownout again', 'SECOND'); titled = 'renamed' }),
        (New-NvCfdChat 'a/three.jsonl' 'Unrelated' @{ first = @('hello'); last = @('a brownout at the end'); lines = @('{"deep":"only in the file: Watchdog"}') }))
    New-NvCfdCase 'the title or a kept prompt, in any case, in the rows'' order' 'brownout' $three
    New-NvCfdCase 'no match' 'nothing like it' $three
    New-NvCfdCase 'deep: the file''s lines, not the title' 'watchdog' $three @{ deep = $true }
    New-NvCfdCase 'deep: a title no file holds' 'unrelated' $three @{ deep = $true }
    New-NvCfdCase 'the needle is a -like pattern' 'fix*boot' $three
    New-NvCfdCase 'a class in the needle' 'boo[rt]' $three
    New-NvCfdCase 'Hangul' (U '\uC81C\uBAA9') @(New-NvCfdChat 'k/one.jsonl' $hangul @{ first = @($hangul) })
    $hidden = @(
        (New-NvCfdChat 'h/shown.jsonl' 'needle shown'),
        (New-NvCfdChat 'h/hidden.jsonl' 'needle hidden' @{ hidden = $true }),
        (New-NvCfdChat 'h/gone.jsonl' 'needle gone' @{ gone = $true }))
    New-NvCfdCase 'a hidden chat and a file that is gone are left out' 'needle' $hidden
    New-NvCfdCase '-All shows the hidden one' 'needle' $hidden @{ all = $true }
    $mixed = @(
        (New-NvCfdChat 'm/claude.jsonl' 'needle claude'),
        (New-NvCfdChat 'm/claude-other.jsonl' 'needle claude elsewhere' @{ group = 'D--work-app-mobile' }),
        (New-NvCfdChat 'm/codex.jsonl' 'needle codex' @{ provider = 'codex'; group = 'app'; cwd = 'D:\work\APP\' }),
        (New-NvCfdChat 'm/codex-other.jsonl' 'needle codex, same leaf' @{ provider = 'codex'; group = 'app'; cwd = 'D:\other\app' }),
        (New-NvCfdChat 'm/copilot.jsonl' 'needle copilot by leaf' @{ provider = 'copilot'; group = 'App' }),
        (New-NvCfdChat 'm/gemini.jsonl' 'needle gemini without a cwd' @{ provider = 'gemini'; group = 'app' }),
        (New-NvCfdChat 'm/agy.jsonl' 'needle agy, no group' @{ provider = 'antigravity'; group = ''; cwd = 'D:\work\app' }))
    New-NvCfdCase 'this project''s chats only' 'needle' $mixed
    New-NvCfdCase '-AllProjects' 'needle' $mixed @{ allProjects = $true }
    New-NvCfdCase 'a folder no chat is of: all of them' 'needle' $mixed @{ cwd = 'D:\nowhere' }
    New-NvCfdCase 'ages, sizes and long prompts' 'age' @(
        (New-NvCfdChat 's/now.jsonl' 'age now' @{ ago = 20; mtimeAgo = 20; pad = 5242; first = @(('long ' * 30)); last = @('short', ('y' * 101)) }),
        (New-NvCfdChat 's/minutes.jsonl' 'age minutes' @{ ago = 630; mtimeAgo = 90; pad = 1572864 }),
        (New-NvCfdChat 's/days.jsonl' 'age days' @{ ago = 450000; mtimeAgo = 3000000 }),
        (New-NvCfdChat 's/years.jsonl' 'age years' @{ ago = 40000000; mtimeAgo = 2600000; first = @(('z' * 100)) }))
} -Expect {
    param($In, $Name)
    $data = Enter-NvData $Name
    $clock = Get-NvCfdClock
    Use-NvCulture 'en-US' { Use-NvTimeZone $clock.zone { Invoke-NvCfdFind $In $data } }
}
