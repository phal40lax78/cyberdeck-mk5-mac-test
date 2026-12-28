# tests/vectors/index-describe.ps1: native/vectors/index-describe.json, the
# gemini, copilotcli, antigravity and (VS Code) copilot providers of the index
# (native/overlay/collect/src/index/gemini.rs, copilotcli.rs, antigravity.rs
# and copilot.rs,
# their runner describe_vectors.rs beside them): Discover, Describe and
# Test-ChatIndexRowCurrent. Two kinds:
#
# - chats: input {provider, zone, files, after, remove}. The files are written
#   under a home of the case's own (.copilot, code-user, else .gemini); found is what the
#   provider's Discover lists, as paths under that home; csv is what
#   Sync-ChatIndexPs -Provider <it> leaves in data/chat-index.csv, so Describe's
#   whole row is pinned, an empty Cwd apart from a missing one (null where
#   nothing was saved). Then after's files are written and remove's taken
#   away, and current is Test-ChatIndexRowCurrent of each of those rows, in
#   the file's order. An antigravity case has dbs and afterDbs too, made as
#   files and after are: {store, mtime, [walMtime], db, wal} is the SQL of
#   <store>/conversation_summaries.db and of what is in its -wal only, over the
#   db maker of agy-info.ps1; {store, mtime, text} a file that is no db.
# - workspace: input {file} (none: no workspace.yaml); the answer is
#   Read-CopilotCliWorkspace's map as [key in lower case, value] pairs, sorted
#   ordinally: chatq_core::copilot::workspace, which the auto scan, a job's
#   folder and the permission hook read with too.
#
# A file is {at, mtime, lines, [eol, bom]} or {at, mtime, hex}: at its path
# under the home, lines joined by eol (LF unless given) with a final one, each
# a string or a recipe {head, repeat, count, tail}; hex the file's bytes. With
# {via, viaMtime} a second name is linked to the file, and via is appended
# and viaMtime set through that name: NTFS leaves the first name's folder
# entry as it was, as it does while a writer holds a file open, so a size or a
# time taken from a listing is not the file's.
#
# Under pwsh 7 Export-Csv writes no byte-order mark: the Core answer is
# without it, and the runner leaves it off what Rust writes.

function Get-NvIddZone { [ordered]@{ id = 'Korea Standard Time'; utcOffsetMinutes = 540 } }

function New-NvIddFile([string]$At, $Lines, [string]$Mtime = '2026-11-02T00:00:00Z', $O = @{}) {
    $f = [ordered]@{ at = $At; mtime = $Mtime; lines = @($Lines) }
    # sorted: a hashtable's key order differs between 5.1 and pwsh 7
    foreach ($key in @($O.Keys | Sort-Object)) { $f[$key] = $O[$key] }
    return $f
}

function New-NvIddBytes([string]$At, [object[]]$Parts, [string]$Mtime = '2026-11-02T00:00:00Z') {
    # Parts: a string (its UTF-8) or a byte
    $bytes = New-Object System.Collections.Generic.List[byte]
    foreach ($p in $Parts) {
        if ($p -is [string]) { $bytes.AddRange([byte[]]$script:NvUtf8.GetBytes($p)) } else { $bytes.Add([byte]$p) }
    }
    return [ordered]@{ at = $At; mtime = $Mtime; hex = (ConvertTo-NvHex $bytes.ToArray()) }
}

function New-NvIddChats([string]$Name, [string]$Provider, $Files, $After = @(), $Remove = @()) {
    [ordered]@{ name = $Name; input = [ordered]@{ kind = 'chats'; provider = $Provider; zone = (Get-NvIddZone); files = @($Files); after = @($After); remove = @($Remove) } }
}

function New-NvIddWorkspace([string]$Name, $File) {
    $in = [ordered]@{ kind = 'workspace' }
    if ($File) { $in['file'] = $File }
    [ordered]@{ name = $Name; input = $in }
}

# --- Gemini CLI's lines -------------------------------------------------------
function Get-NvIddMeta([string]$Id = '11111111-2222-3333-4444-555555555555', [string]$Extra = '') {
    '{"sessionId":"' + $Id + '","projectHash":"h","startTime":"2026-11-01T00:59:00.000Z","kind":"main"' + $Extra + '}'
}
function Get-NvIddGem([string]$Text, [string]$At = '2026-11-01T01:00:00.000Z') {
    '{"id":"m","timestamp":"' + $At + '","type":"user","content":[{"text":"' + $Text + '"}]}'
}
function Get-NvIddSet([string]$Summary) { '{"$set":{"summary":"' + $Summary + '"}}' }
function Get-NvIddChat([string]$Slug = 'proj', [string]$Name = 'session-2026-11-01T01-00-0a1b2c3d') { "tmp/$Slug/chats/$Name.jsonl" }
function Get-NvIddProjects([string]$Json, [string]$Mtime = '2026-11-01T00:00:00Z') { New-NvIddFile 'projects.json' @($Json) $Mtime }

# --- Copilot CLI's lines ------------------------------------------------------
function Get-NvIddSay([string]$Text, [string]$At = '2026-11-01T01:00:00.000Z') {
    '{"type":"user.message","data":{"content":"' + $Text + '","transformedContent":"<current_datetime>x</current_datetime>"},"timestamp":"' + $At + '"}'
}
function Get-NvIddId([int]$N = 1) { '0c0c0c0c-0c0c-40c0-80c0-0c0c0c0c{0:x4}' -f $N }
function Get-NvIddEvents([int]$N = 1) { 'session-state/' + (Get-NvIddId $N) + '/events.jsonl' }
function New-NvIddYaml($Lines, [int]$N = 1, $O = @{}) {
    New-NvIddFile ('session-state/' + (Get-NvIddId $N) + '/workspace.yaml') $Lines '2026-11-02T00:00:00Z' $O
}

# --- Antigravity's lines ------------------------------------------------------
function Get-NvIddAgyId([int]$N = 1) { '0a0a1234-0a0a-40a0-80a0-0a0a0a0a{0:x4}' -f $N }
function Get-NvIddAsk([string]$Text) { '{"type":"USER_INPUT","content":"<USER_REQUEST>\n' + $Text + '\n</USER_REQUEST>"}' }
function New-NvIddAgy([string]$Id, $Lines, [string]$Store = 'antigravity-cli') {
    New-NvIddFile "$Store/brain/$Id/.system_generated/logs/transcript.jsonl" $Lines
}
function New-NvIddDb($Rows, $Wal = $null, [string]$Store = 'antigravity-cli', [string]$Mtime = '2026-11-01T00:00:00Z', [string]$WalMtime = '') {
    $d = [ordered]@{ store = $Store; mtime = $Mtime; db = @(@($script:NvAgyTable) + @($Rows)); wal = $null }
    if ($null -ne $Wal) { $d['wal'] = @($Wal) }
    if ($WalMtime) { $d['walMtime'] = $WalMtime }
    return $d
}

# --- VS Code Copilot's session ------------------------------------------------
function New-NvIddSession([string[]]$Said, [string]$Extra = '', [string]$Hash = 'h1', [string]$Id = 'c0c0', [string]$Mtime = '2026-11-02T00:00:00Z') {
    $requests = (@(foreach ($s in $Said) { '{"requestId":"r","message":{"text":"' + $s + '","parts":[]},"response":[]}' }) -join ',')
    New-NvIddFile "workspaceStorage/$Hash/chatSessions/$Id.json" @('{"version":3,"requests":[' + $requests + ']' + $Extra + '}') $Mtime
}
function New-NvIddFolder([string]$Json, [string]$Hash = 'h1') { New-NvIddFile "workspaceStorage/$Hash/workspace.json" @($Json) }

# --- expansion and answers ----------------------------------------------------
function Write-NvIddFile([string]$Root, $F) {
    $p = $Root
    foreach ($seg in ([string]$F.at -split '/')) { $p = Join-Path $p $seg }
    $null = New-Item -ItemType Directory -Path (Split-Path $p -Parent) -Force
    if (Get-NvHas $F 'hex') { $bytes = ConvertFrom-NvHex ([string]$F.hex) }
    else {
        $eol = if (Get-NvHas $F 'eol') { [string]$F.eol } else { "`n" }
        $lines = @(foreach ($l in @($F.lines)) {
                if ($l -is [string]) { $l } else { ([string]$l.head) + ([string]$l.repeat * [int]$l.count) + ([string]$l.tail) }
            })
        $bytes = [byte[]]$script:NvUtf8.GetBytes(($lines -join $eol) + $eol)
        if ((Get-NvHas $F 'bom') -and $F.bom) { $bytes = [byte[]](@(0xEF, 0xBB, 0xBF) + $bytes) }
    }
    [IO.File]::WriteAllBytes($p, [byte[]]$bytes)
    $at = { param($s) [datetime]::Parse($s, $script:NvInv, [System.Globalization.DateTimeStyles]::RoundtripKind) }
    [IO.File]::SetLastWriteTimeUtc($p, (& $at ([string]$F.mtime)))
    if (Get-NvHas $F 'via') {
        $link = Join-Path $Root ('link-' + [guid]::NewGuid().ToString('N'))
        $null = New-Item -ItemType HardLink -Path $link -Value $p
        [IO.File]::AppendAllText($link, ([string]$F.via + "`n"), $script:NvUtf8)
        [IO.File]::SetLastWriteTimeUtc($link, (& $at ([string]$F.viaMtime)))
    }
}

function Get-NvIddBack([string]$S, [string]$Data) {
    # the case's folder as {D}, whatever the case of its drive letter
    $rest = $Data.Substring(1)
    return $S.Replace($Data.Substring(0, 1).ToUpperInvariant() + $rest, '{D}').Replace($Data.Substring(0, 1).ToLowerInvariant() + $rest, '{D}')
}

function Write-NvIddDb([string]$Home_, $D, [string]$Data) {
    $dir = Join-Path $Home_ ([string]$D.store)
    $null = New-Item -ItemType Directory -Path $dir -Force
    $db = Join-Path $dir 'conversation_summaries.db'
    $at = { param($s) [datetime]::Parse($s, $script:NvInv, [System.Globalization.DateTimeStyles]::RoundtripKind) }
    if (Get-NvHas $D 'text') { [IO.File]::WriteAllText($db, [string]$D.text, $script:NvUtf8) }
    else {
        Add-NvAgySqlite
        # a -wal is there only while a connection is: built aside and copied
        # out while it is open, as agy leaves it
        $made = Join-Path $Data ('build-' + [guid]::NewGuid().ToString('N'))
        $null = New-Item -ItemType Directory -Path $made -Force
        $file = Join-Path $made 'conversation_summaries.db'
        $h = [NvAgySqlite]::Open($file)
        try {
            [NvAgySqlite]::Exec($h, 'PRAGMA journal_mode=WAL;')
            foreach ($s in @($D.db)) { [NvAgySqlite]::Exec($h, [string]$s) }
        }
        finally { [NvAgySqlite]::Close($h) }
        $h = [NvAgySqlite]::Open($file)
        try {
            if ($null -ne $D.wal) { foreach ($s in @($D.wal)) { [NvAgySqlite]::Exec($h, [string]$s) } }
            foreach ($f in $file, "$file-wal") { if (Test-Path -LiteralPath $f) { Copy-Item -LiteralPath $f -Destination $dir -Force } }
        }
        finally { [NvAgySqlite]::Close($h) }
    }
    [IO.File]::SetLastWriteTimeUtc($db, (& $at ([string]$D.mtime)))
    if (Test-Path -LiteralPath "$db-wal") {
        $wal = if (Get-NvHas $D 'walMtime') { [string]$D.walMtime } else { [string]$D.mtime }
        [IO.File]::SetLastWriteTimeUtc("$db-wal", (& $at $wal))
    }
}

function Invoke-NvIddChats($In, [string]$Data) {
    $provider = [string]$In.provider
    $at = Join-Path $Data $(if ($provider -eq 'copilotcli') { '.copilot' } elseif ($provider -eq 'copilot') { 'code-user' } else { '.gemini' })
    $null = New-Item -ItemType Directory -Path $at -Force
    $wasGemini = $script:ChatGeminiHome
    $wasCopilot = $script:ChatCopilotCliHome
    $wasCode = $script:ChatCodeUser
    $wasAgy = @($script:ChatAgyHome, $script:ChatAgyStores)
    $out = @{}
    try {
        $script:ChatGeminiHome = $at
        $script:ChatCopilotCliHome = $at
        $script:ChatCodeUser = $at
        $script:ChatWorkspaceNames = @{}
        $script:ChatAgyHome = Join-Path $at 'antigravity-cli'
        $script:ChatAgyStores = [ordered]@{ 'antigravity-cli' = $script:ChatAgyHome; antigravity = (Join-Path $at 'antigravity') }
        $script:ChatAgySums = @{}
        $script:ChatAgySumsAt = @{}
        Use-NvCulture 'en-US' {
            Use-NvTimeZone ([string]$In.zone.id) {
                foreach ($f in @($In.files)) { Write-NvIddFile $at $f }
                if (Get-NvHas $In 'dbs') { foreach ($d in @($In.dbs)) { Write-NvIddDb $at $d $Data } }
                $script:ChatGeminiRoots = $null
                $script:ChatGeminiRootsAt = 0
                $script:ChatIndexStamp = $null
                $script:ChatIndexCache = $null
                $out.found = @(& $script:ChatProviders[$provider].Discover | ForEach-Object { $_.FullName.Substring($at.Length + 1).Replace('\', '/') })
                $null = Sync-ChatIndexPs -Provider $provider
                $out.csv = $null
                if (Test-Path -LiteralPath $script:ChatIndexPath) {
                    $out.csv = Get-NvIddBack ($script:NvUtf8.GetString([IO.File]::ReadAllBytes($script:ChatIndexPath))) $Data
                }
                foreach ($f in @($In.after)) { Write-NvIddFile $at $f }
                foreach ($r in @($In.remove)) { Remove-Item -LiteralPath (Join-Path $at ([string]$r)) -Force }
                if (Get-NvHas $In 'afterDbs') { foreach ($d in @($In.afterDbs)) { Write-NvIddDb $at $d $Data } }
                $script:ChatAgySums = @{}
                $script:ChatAgySumsAt = @{}
                $script:ChatIndexStamp = $null
                $script:ChatIndexCache = $null
                $out.current = @(foreach ($row in @(Get-ChatIndex)) { [bool](Test-ChatIndexRowCurrent $row) })
            }
        }
    }
    finally {
        $script:ChatGeminiHome = $wasGemini
        $script:ChatCopilotCliHome = $wasCopilot
        $script:ChatCodeUser = $wasCode
        $script:ChatWorkspaceNames = @{}
        $script:ChatAgyHome, $script:ChatAgyStores = $wasAgy
        $script:ChatAgySums = @{}
        $script:ChatAgySumsAt = @{}
        $script:ChatGeminiRoots = $null
        $script:ChatGeminiRootsAt = 0
        $script:ChatIndexStamp = $null
        $script:ChatIndexCache = $null
    }
    return [ordered]@{ found = [string[]]$out.found; csv = $out.csv; current = [object[]]$out.current }
}

function Invoke-NvIddWorkspace($In, [string]$Data) {
    if (Get-NvHas $In 'file') { Write-NvIddFile $Data $In.file }
    $map = Read-CopilotCliWorkspace (Join-Path $Data 'events.jsonl')
    $keys = [string[]]@($map.Keys | ForEach-Object { ([string]$_).ToLowerInvariant() })
    [Array]::Sort($keys, [StringComparer]::Ordinal)
    return [ordered]@{ map = [object[]]@(foreach ($k in $keys) { , [string[]]@($k, [string]$map[$k]) }) }
}

# --- the vector ---------------------------------------------------------------
Register-NvVector 'index-describe' 'Discover, Describe and Test-ChatIndexRowCurrent of the gemini, copilotcli and antigravity providers, and Read-CopilotCliWorkspace: native/overlay/collect/src/index/gemini.rs, copilotcli.rs and antigravity.rs, chatq_core::copilot::workspace (tests/vectors/index-describe.ps1)' -Cases {
    $hangul = U '\uD55C\uAE00 \uC81C\uBAA9'
    $bom = [string][char]0xFEFF
    $meta = Get-NvIddMeta
    $chat = Get-NvIddChat
    $work = Get-NvIddProjects '{"projects":{"D:\\work\\app":"proj"}}'
    $hi = Get-NvIddGem 'hello gemini'
    $gem = { param($name, $lines, $more = @()) New-NvIddChats "gemini: $name" 'gemini' (@(New-NvIddFile $chat $lines) + @($more)) }

    # --- gemini: Discover -----------------------------------------------------
    New-NvIddChats 'gemini: no tmp folder, no chats' 'gemini' @()
    New-NvIddChats 'gemini: only tmp/<project>/chats/session-*.jsonl is listed' 'gemini' @(
        (New-NvIddFile (Get-NvIddChat 'a') @($meta, (Get-NvIddGem 'in a'))),
        (New-NvIddFile 'tmp/a/chats/SESSION-upper.JSONL' @((Get-NvIddGem 'upper')) '2026-11-02T01:00:00Z'),
        (New-NvIddFile 'tmp/a/chats/session-old.json' @((Get-NvIddGem 'old form'))),
        (New-NvIddFile 'tmp/a/chats/session-x.jsonl.tmp-12' @((Get-NvIddGem 'half written'))),
        (New-NvIddFile 'tmp/a/chats/session-x.jsonl.unreadable-1' @((Get-NvIddGem 'unreadable'))),
        (New-NvIddFile 'tmp/a/chats/notes.jsonl' @((Get-NvIddGem 'not a session'))),
        (New-NvIddFile 'tmp/a/chats/sub/session-deep.jsonl' @((Get-NvIddGem 'a subagent'))),
        (New-NvIddFile 'tmp/a/logs/session-elsewhere.jsonl' @((Get-NvIddGem 'not in chats'))),
        (New-NvIddFile 'tmp/b/logs.json' @('[]')),
        (New-NvIddFile 'tmp/session-top.jsonl' @((Get-NvIddGem 'at the top'))),
        (New-NvIddFile (Get-NvIddChat 'c') @($meta, (Get-NvIddGem 'in c'))))

    # --- gemini: the id ---------------------------------------------------------
    & $gem 'the id is line 1''s sessionId' @($meta, $hi)
    & $gem 'no sessionId, the 8 hex digits the name ends in' @('{"kind":"main"}', $hi)
    & $gem 'line 1 is no JSON, the name''s hex digits' @('{"sessionId":"cut', $hi)
    & $gem 'a mark before line 1 is no JSON' @(($bom + $meta), $hi)
    New-NvIddChats 'gemini: a name with no hex digits is the id' 'gemini' @(New-NvIddFile (Get-NvIddChat 'proj' 'session-none') @($hi))
    & $gem 'CRLF line ends' @($meta, $hi, (Get-NvIddSet 'Over CRLF'))

    # --- gemini: the title ------------------------------------------------------
    & $gem 'the last $set summary is the title' @((Get-NvIddMeta -Extra ',"summary":"On line one"'), $hi, (Get-NvIddSet 'First summary'), (Get-NvIddSet 'Last summary'))
    & $gem 'line 1''s summary where no $set has one' @((Get-NvIddMeta -Extra ',"summary":"On line one"'), $hi)
    & $gem 'an empty or blank $set summary is passed over' @($meta, $hi, (Get-NvIddSet 'The one kept'), (Get-NvIddSet ''), (Get-NvIddSet '   '), '{"$set":{"summary":7}}', '{"$set":{"other":"x"}}')
    & $gem 'a summary outside a $set line is not one' @($meta, $hi, '{"id":"t","type":"gemini","toolCalls":[{"args":{"summary":"of a tool"}}]}', ' {"$set":{"summary":"led by a space"}}')
    & $gem 'a summary on a line holding a skip word is read' @($meta, $hi, (Get-NvIddSet 'Fix the system-reminder of \"tool_result\"'))
    & $gem 'a $set line that is no JSON is passed over' @($meta, $hi, (Get-NvIddSet 'Good'), '{"$set":{"summary":"cut')
    & $gem 'a long Hangul summary is cut at 60' @($meta, $hi, (Get-NvIddSet (($hangul + ' ') * 12)))
    & $gem 'a summary of white space runs' @($meta, $hi, (Get-NvIddSet '  spaced \t out\nsummary  '))
    $big = [ordered]@{ head = '{"type":"gemini","content":"'; repeat = 'y'; count = 190000; tail = '"}' }
    & $gem 'a split file, the tail''s summary over the head''s' @(@($meta, $hi, (Get-NvIddSet 'In the head')) + @($big, $big, $big, $big, $big, $big) + @((Get-NvIddSet 'In the tail'), $hi))
    & $gem 'a split file, a summary in the head only' @(@($meta, $hi, (Get-NvIddSet 'Head only')) + @($big, $big, $big, $big, $big, $big) + @((Get-NvIddGem 'the end')))

    # --- gemini: the prompts ----------------------------------------------------
    & $gem 'displayContent over content' @($meta, '{"type":"user","content":"what the model got","displayContent":"what was shown"}')
    & $gem 'content as a string' @($meta, '{"type":"user","content":"  a   plain string  "}')
    & $gem 'content as parts, strings and objects' @($meta, '{"type":"user","content":["one",{"text":"two"},{"inlineData":"x"},"",{"text":""},"three"]}')
    & $gem 'displayContent as parts, an empty one falls to content' @($meta, '{"type":"user","content":"fell back","displayContent":[]}', '{"type":"user","content":"not read","displayContent":[{"text":"shown part"}]}')
    & $gem 'noise, other types and no text are no prompts' @($meta, '{"type":"user","content":"<hint>"}', '{"type":"user","content":"Caveat: below"}', '{"type":"user"}', '{"type":"info","content":"not \"type\":\"user\""}', '{"type":"user","content":[{"inlineData":"x"}]}', '{"type":"user","content":"a system-reminder"}', (Get-NvIddGem 'the real one'))
    & $gem 'no prompt at all is (empty)' @($meta)
    & $gem 'a title from the first prompt, and the last three' @($meta, (Get-NvIddGem 'one'), (Get-NvIddGem 'two'), (Get-NvIddGem 'three'), (Get-NvIddGem 'four' '2026-11-01T05:00:00.000Z'))

    # --- gemini: the folder -----------------------------------------------------
    & $gem 'the folder projects.json names for the slug' @($meta, $hi) @($work)
    & $gem 'the slug is matched in any case, the last folder of two wins' @($meta, $hi) @(Get-NvIddProjects '{"Projects":{"D:\\work\\first":"proj","D:\\work\\Second\\":"PROJ","D:\\x":""}}')
    & $gem 'projects.json over .project_root' @($meta, $hi) @($work, (New-NvIddFile 'tmp/proj/.project_root' @('D:\other\root')))
    & $gem 'the .project_root, trimmed, with a mark' @($meta, $hi) @(New-NvIddFile 'tmp/proj/.project_root' @('  D:\marked\root\  ') '2026-11-02T00:00:00Z' @{ bom = $true })
    & $gem 'an empty .project_root is an empty Cwd' @($meta, $hi) @(New-NvIddFile 'tmp/proj/.project_root' @(' '))
    & $gem 'no projects.json and no .project_root: no Cwd' @($meta, $hi)
    & $gem 'keys differing only in case empty the whole map' @($meta, $hi) @((Get-NvIddProjects '{"projects":{"D:\\work\\app":"proj","d:\\work\\app":"other"}}'), (New-NvIddFile 'tmp/proj/.project_root' @('D:\marker')))
    & $gem 'a projects.json that is no JSON is passed over' @($meta, $hi) @(Get-NvIddProjects '{"projects":')
    & $gem 'a Hangul folder' @($meta, $hi) @(Get-NvIddProjects ('{"projects":{"D:\\work\\' + $hangul + '":"proj"}}'))

    # --- gemini: whether a row is current ---------------------------------------
    $bare = New-NvIddFile $chat @($meta, $hi)
    New-NvIddChats 'gemini: current, no Cwd and a newer projects.json' 'gemini' @($bare) @(Get-NvIddProjects '{"projects":{}}' '2026-11-03T00:00:00Z')
    New-NvIddChats 'gemini: current, no Cwd and projects.json as old as the chat' 'gemini' @($bare) @(Get-NvIddProjects '{"projects":{}}' '2026-11-02T00:00:00Z')
    New-NvIddChats 'gemini: current, no Cwd and no projects.json' 'gemini' @($bare)
    New-NvIddChats 'gemini: current, a Cwd whatever projects.json says' 'gemini' @($bare, $work) @(Get-NvIddProjects '{"projects":{}}' '2026-11-03T00:00:00Z')
    New-NvIddChats 'gemini: current, an empty Cwd and a newer projects.json' 'gemini' @($bare, (New-NvIddFile 'tmp/proj/.project_root' @(''))) @(Get-NvIddProjects '{}' '2026-11-03T00:00:00Z')

    # --- copilot (VS Code) ------------------------------------------------------
    $folder = New-NvIddFolder '{"folder":"file:///d%3A/work/My%20App"}'
    $chatOf = { param($name, $session, $more = @()) New-NvIddChats "copilot: $name" 'copilot' (@($session) + @($more)) }
    New-NvIddChats 'copilot: no workspaceStorage, no chats' 'copilot' @()
    New-NvIddChats 'copilot: only <hash>/chatSessions/*.json is listed' 'copilot' @(
        (New-NvIddSession @('in one')),
        (New-NvIddSession @('in two') '' 'h2' 'beef'),
        (New-NvIddFile 'workspaceStorage/h1/chatSessions/newer.jsonl' @('{"kind":0}')),
        (New-NvIddFile 'workspaceStorage/h1/other.json' @('{}')),
        (New-NvIddFile 'workspaceStorage/h3/chatSessions/sub/deep.json' @('{}')))
    & $chatOf 'the first prompt is the title, three first and three last' (New-NvIddSession @('one', 'two', 'two', 'three', 'four', 'five') ',"creationDate":1793500000000,"lastMessageDate":1793503600000') @($folder)
    & $chatOf 'a custom title' (New-NvIddSession @('hello') ',"customTitle":"Named \"here\"","creationDate":1793500000000') @($folder)
    & $chatOf 'noise and blanks are no prompts, white space runs' (New-NvIddSession @('<hint>', '   ', 'Caveat: below', '  the \t real\n one  ')) @($folder)
    & $chatOf 'no request: (empty), the file''s time' (New-NvIddSession @()) @($folder)
    & $chatOf 'no workspace.json: the storage folder''s name' (New-NvIddSession @((U '\uD55C\uAE00')))
    & $chatOf 'a workspace.json with no folder' (New-NvIddSession @('x')) @(New-NvIddFolder '{"workspace":"file:///d%3A/a.code-workspace"}')
    & $chatOf 'a workspace.json that is no JSON' (New-NvIddSession @('x')) @(New-NvIddFolder '{"folder":')
    & $chatOf 'a Hangul folder, percent encoded' (New-NvIddSession @('x')) @(New-NvIddFolder '{"folder":"file:///d%3A/work/%ED%95%9C%EA%B8%80"}')
    $fill = [ordered]@{ head = '{"response":"'; repeat = 'y'; count = 600000; tail = '",' }
    & $chatOf 'a split file, the first prompts in the head and the last in the tail' (New-NvIddFile 'workspaceStorage/h1/chatSessions/big.json' @(
            '{"requests":[{"message":{"text":"at the start"}},', $fill, '"x":1},', $fill, $fill, '"y":1},{"message":{"text":"at the end"}}],"customTitle":"In the tail"}')) @($folder)
    & $chatOf 'a split file with no prompt in its head is read whole' (New-NvIddFile 'workspaceStorage/h1/chatSessions/big.json' @(
            '{"requests":[', $fill, '"x":1},{"message":{"text":"only after the head"}},', $fill, $fill, '"x":1}]}')) @($folder)

    # --- copilotcli -------------------------------------------------------------
    $events = Get-NvIddEvents
    $say = Get-NvIddSay 'hello copilot'
    $plain = New-NvIddFile $events @($say)
    $named = New-NvIddYaml @('id: x', 'cwd: D:\work\app', 'name: Named by the CLI', 'user_named: false')
    $cop = { param($name, $yaml, $after = @(), $remove = @()) New-NvIddChats "copilotcli: $name" 'copilotcli' (@($plain) + @($yaml)) $after $remove }

    New-NvIddChats 'copilotcli: no session-state folder, no chats' 'copilotcli' @()
    New-NvIddChats 'copilotcli: a dot folder, an empty one and a stray file are no chats' 'copilotcli' @(
        $plain,
        (New-NvIddFile 'session-state/.hidden/events.jsonl' @($say)),
        (New-NvIddFile 'session-state/empty/workspace.yaml' @('name: no events')),
        (New-NvIddFile 'session-state/events.jsonl' @($say)),
        (New-NvIddFile 'session-state/deeper/sub/events.jsonl' @($say)),
        (New-NvIddFile 'session-state/Second.Chat/events.jsonl' @((Get-NvIddSay 'second'))))
    & $cop 'named by the CLI' $named
    & $cop 'renamed by the user' (New-NvIddYaml @('cwd: D:\work\app', 'name: My name', 'user_named: true'))
    & $cop 'user_named in capitals is renamed too' (New-NvIddYaml @('Name: My name', 'User_Named: TRUE', 'CWD: D:\work\App\'))
    & $cop 'no workspace.yaml' @()
    & $cop 'no name yet: the first prompt' (New-NvIddYaml @('cwd: D:\work\app', 'user_named: true'))
    & $cop 'an empty name: the first prompt' (New-NvIddYaml @('name: ""', 'cwd: ""'))
    & $cop 'no cwd is no Cwd' (New-NvIddYaml @('name: No folder'))
    & $cop 'an empty cwd is an empty Cwd' (New-NvIddYaml @('name: Empty folder', 'cwd:'))
    & $cop 'quoted values' (New-NvIddYaml @('name: "Say: \"hi\", then go"', "cwd: 'D:\it''s\'"))
    & $cop 'a long Hangul name is cut at 60' (New-NvIddYaml @('name: ' + (($hangul + ' ') * 12)))
    & $cop 'a name that is not UTF-8' (New-NvIddBytes ('session-state/' + (Get-NvIddId) + '/workspace.yaml') @('name: caf', 0xE9, ' ', 0xE0, 0x80, 0x80, "`ncwd: D:\work`n"))
    & $cop 'lines ended by a lone CR' (New-NvIddYaml @('cwd: D:\work\cr', 'name: Split by CR', 'user_named: true') 1 @{ eol = "`r" })
    & $cop 'a mark and CRLF' (New-NvIddYaml @('name: Marked', 'cwd: D:\work\app') 1 @{ eol = "`r`n"; bom = $true })
    New-NvIddChats 'copilotcli: prompts, noise and other types' 'copilotcli' @(
        New-NvIddFile $events @(
            '{"type":"session.start","data":{"context":{"cwd":"D:\\x"}},"timestamp":"2026-11-01T00:00:00.000Z"}',
            (Get-NvIddSay '<current_datetime>'), '{"type":"user.message","data":{"content":7}}', '{"type":"user.message","data":{}}',
            (Get-NvIddSay 'one'), (Get-NvIddSay '  two   words  '), (Get-NvIddSay 'three'), (Get-NvIddSay 'four' '2026-11-01T05:00:00.000Z')))
    New-NvIddChats 'copilotcli: no prompt and no name is (empty)' 'copilotcli' @(New-NvIddFile $events @('{"type":"session.start"}'))
    New-NvIddChats 'copilotcli: a time past the file''s write time is the file''s' 'copilotcli' @(New-NvIddFile $events @(Get-NvIddSay 'late' '2026-11-09T00:00:00.000Z'))
    New-NvIddChats 'copilotcli: size and time are the file''s own, not the folder''s listing' 'copilotcli' @(
        New-NvIddFile $events @($say) '2026-11-02T00:00:00Z' @{ via = (Get-NvIddSay 'added later' '2026-11-02T06:00:00.000Z'); viaMtime = '2026-11-03T00:00:00Z' })

    # --- copilotcli: whether a row is current -----------------------------------
    & $cop 'current, nothing moved' $named
    & $cop 'current, a rename that moves only the yaml' $named (New-NvIddYaml @('cwd: D:\work\app', 'name: Renamed since', 'user_named: true'))
    & $cop 'current, a rename of case only' $named (New-NvIddYaml @('name: NAMED BY THE CLI'))
    & $cop 'current, the name gone from the yaml' $named (New-NvIddYaml @('cwd: D:\work\app'))
    & $cop 'current, the yaml gone' $named @() @('session-state/' + (Get-NvIddId) + '/workspace.yaml')
    & $cop 'current, a name of white space runs' (New-NvIddYaml @('name: "two   words"'))
    & $cop 'current, a first-prompt row that gets a name' @() $named

    # --- antigravity ------------------------------------------------------------
    $id = Get-NvIddAgyId
    $two = Get-NvIddAgyId 2
    $uri = '["file:///c:/work/app"]'
    $ask = Get-NvIddAsk 'hello agy'
    $chatA = New-NvIddAgy $id @($ask)
    $row = { param($title = 'Fix the build', $uris = $uri, $killed = 0, $at = '2026-10-19 09:00:00.1234567+00:00', $rowId = $id)
        New-NvAgyRow $uris $title $rowId -At $at -Killed $killed }
    $agy = { param($name, $files, $dbs = @(), $more = @{})
        $case = New-NvIddChats "antigravity: $name" 'antigravity' @($files)
        $case.input['dbs'] = @($dbs)
        foreach ($k in @($more.Keys | Sort-Object)) { $case.input[$k] = @($more[$k]) }
        $case }
    $lastIs = { param($folder, $rowId = $id) New-NvIddFile 'antigravity-cli/cache/last_conversations.json' @('{"' + $folder.Replace('\', '\\') + '":"' + $rowId + '"}') }

    New-NvIddChats 'antigravity: no stores, no chats' 'antigravity' @()
    & $agy 'only brain/<guid>/.system_generated/logs/transcript.jsonl is listed' @(
        $chatA,
        (New-NvIddFile 'antigravity-cli/brain/not-a-guid/.system_generated/logs/transcript.jsonl' @($ask)),
        (New-NvIddFile "antigravity-cli/brain/$two/.system_generated/logs/transcript_full.jsonl" @($ask)),
        (New-NvIddFile "antigravity-cli/$two/.system_generated/logs/transcript.jsonl" @($ask)))
    & $agy 'agy''s title, folder and time' @($chatA) @(New-NvIddDb (& $row))
    & $agy 'a plan run''s title' @($chatA) @(New-NvIddDb (& $row '/plan  Fix it '))
    & $agy 'no title, so the first prompt' @($chatA) @(New-NvIddDb (& $row ''))
    & $agy 'no title and no prompt is (empty)' @(New-NvIddAgy $id @('{"type":"PLANNER_RESPONSE"}')) @(New-NvIddDb (& $row ''))
    & $agy 'a long title is cut at 60' @($chatA) @(New-NvIddDb (& $row (($hangul + ' ') * 12)))
    & $agy 'a killed chat is no row' @($chatA, (New-NvIddAgy $two @($ask))) @(New-NvIddDb (& $row -killed 1))
    & $agy 'a time that does not parse: the file''s' @($chatA) @(New-NvIddDb (& $row -at ''))
    & $agy 'no folder' @($chatA) @(New-NvIddDb (& $row -uris '[]'))
    # a drive's root is no case here: Split-Path 'c:' -Leaf answers by the
    # current folder (antigravity.rs' own test)
    & $agy 'the folder from last_conversations alone' @($chatA, (& $lastIs 'C:\work\last')) @(New-NvIddDb (& $row -uris '[]'))
    & $agy 'a chat only last_conversations holds' @($chatA, (& $lastIs 'C:\work\last')) @(New-NvIddDb (& $row -rowId $two))
    & $agy 'two rows of one id, the last wins' @($chatA) @(New-NvIddDb @((& $row 'The first' -rowId $id.ToUpperInvariant()), (& $row 'The last' '["file:///c:/two"]')))
    & $agy 'only in the -wal' @($chatA) @(New-NvIddDb @() (& $row))
    & $agy 'no db' @($chatA)
    & $agy 'a db that does not read' @($chatA, (& $lastIs 'C:\work\last')) @([ordered]@{ store = 'antigravity-cli'; mtime = '2026-11-01T00:00:00Z'; text = 'not a database, and longer than its header' })
    & $agy 'an id in capitals' @(New-NvIddAgy $id.ToUpperInvariant() @($ask)) @(New-NvIddDb (& $row))
    & $agy 'both stores, each by its own db' @($chatA, (New-NvIddAgy $two @((Get-NvIddAsk 'from the sidebar')) 'antigravity')) @(
        (New-NvIddDb (& $row 'Of the CLI')),
        (New-NvIddDb (& $row 'Of the sidebar' '["file:///c:/side"]' -rowId $two) -Store 'antigravity'))
    & $agy 'a prompt shaped like a date' @(New-NvIddAgy $id @((Get-NvIddAsk '2026-11-01T01:00:00Z')))

    # --- antigravity: whether a row is current ----------------------------------
    $none = & $row -uris '[]'
    $newer = '2026-11-03T00:00:00Z'
    & $agy 'current, a folder though the db is newer' @($chatA) @(New-NvIddDb (& $row)) @{ afterDbs = (New-NvIddDb (& $row) -Mtime $newer) }
    & $agy 'current, no folder and the db older' @($chatA) @(New-NvIddDb $none)
    & $agy 'current, no folder and the db newer' @($chatA) @(New-NvIddDb $none) @{ afterDbs = (New-NvIddDb $none -Mtime $newer) }
    & $agy 'current, no folder and only the -wal newer' @($chatA) @(New-NvIddDb $none) @{ afterDbs = (New-NvIddDb $none "UPDATE conversation_summaries SET title = 'x';" -WalMtime $newer) }
    & $agy 'current, killed since' @($chatA) @(New-NvIddDb (& $row)) @{ afterDbs = (New-NvIddDb (& $row -killed 1)) }
    & $agy 'current, killed since by the sidebar''s own db' @(New-NvIddAgy $two @($ask) 'antigravity') @(New-NvIddDb (& $row -rowId $two) -Store 'antigravity') @{ afterDbs = (New-NvIddDb (& $row -rowId $two -killed 1) -Store 'antigravity') }
    & $agy 'current, no folder and no db' @($chatA)

    # --- Read-CopilotCliWorkspace itself ----------------------------------------
    $ws = { param($name, $lines, $o = @{}) New-NvIddWorkspace "workspace: $name" (New-NvIddFile 'workspace.yaml' $lines '2026-11-02T00:00:00Z' $o) }
    New-NvIddWorkspace 'workspace: no file' $null
    & $ws 'plain keys and values' @('id: a6171c72-fd75-4010-955e-f96f12b1b7c5', 'cwd: C:\_Workspace\work', 'created_at: 2026-12-24T15:31:47.659Z', 'name:nospace', 'empty:', 'two:  trailing   ')
    & $ws 'quotes and escapes' @('a: "Say: \"hi\""', 'b: ''it''''s''', 'c: "C:\Users\x"', 'd: "tab\there"', 'e: "', 'f: ''', 'g: "a" "b"', 'h: "\u00e9\ud55c"', 'i: ''"x"''')
    & $ws 'lines that are no key: value' @(' indented: x', 'a-b: x', 'k2: x', 'no colon', ': x', '# c: x', '- d: x', 'ok: x')
    & $ws 'keys are case-blind, the last one wins' @('name: first', 'Name: second', 'NAME: third', 'User_Named: true')
    & $ws 'a lone CR ends a line' @('name: a', 'cwd: b', 'user_named: c') @{ eol = "`r" }
    & $ws 'CRLF, a mark' @('name: a', 'cwd: b') @{ eol = "`r`n"; bom = $true }
    & $ws 'two marks: line 1 is no key' @(($bom + 'name: a'), 'cwd: b') @{ bom = $true }
    & $ws 'white space beyond ASCII around a value' @((U 'name: \u00a0\u3000spaced\u2003'), (U 'cwd: \u0085x'))
    New-NvIddWorkspace 'workspace: bytes that are not UTF-8, and a sequence the file ends in' (New-NvIddBytes 'workspace.yaml' @('name: a', 0xC3, "b`ncwd: ", 0xE0, 0x80, 0x80, ' ', 0xED, 0xA0, 0x80, ' ', 0xF0, 0x80, 0x80, 0x80, "`nx: ", 0xE2, 0x82))
    New-NvIddWorkspace 'workspace: a UTF-16 file' ([ordered]@{ at = 'workspace.yaml'; mtime = '2026-11-02T00:00:00Z'; hex = (ConvertTo-NvHex ([byte[]](@(0xFF, 0xFE) + [System.Text.Encoding]::Unicode.GetBytes("name: wide`r`ncwd: D:\w`r`n")))) })
} -Expect {
    param($In, $Name)
    $data = Enter-NvData $Name
    if ([string]$In.kind -eq 'workspace') { return Invoke-NvIddWorkspace $In $data }
    return Invoke-NvIddChats $In $data
}
