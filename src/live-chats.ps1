# Cyberdeck Mk.5, src/live-chats.ps1: dot-sourced by Chat-Session-Agent-Mk5.ps1
# in its turn, never on its own - see the list there.

#region live chats ------------------------------------------------------------
# Each VS Code window keeps a claude process alive for every chat opened in it,
# not just the one on screen, and clicking a chat in the history list switches
# back to that live process rather than re-reading the transcript. A run
# delivered from outside lands in the transcript that process never re-reads.

function Get-ChatqLiveSessions {
    # claude agents --json lists them all, panel tabs included, with no TTY.
    # ~/.claude/sessions/<pid>.json is the registry behind it - the fallback.
    # -RegistryOnly goes straight to it: a click waiting on an answer should
    # not wait up to 30 s for a CLI to start.
    param([string]$ConfigDir, [switch]$RegistryOnly)
    $exe = if ($RegistryOnly) { $null } else { Find-ChatqExe claude }
    if ($exe) {
        $buf = [System.Collections.Generic.List[string]]::new()
        try {
            $null = Invoke-ChatqProcess -Exe $exe -ArgList @('agents', '--json') -StdIn '' -TimeoutSec 30 `
                -SetEnv @{ CLAUDE_CONFIG_DIR = $ConfigDir } -OnLine { param($l) $buf.Add($l) }
            $list = ($buf -join "`n") | ConvertFrom-Json
            if ($null -ne $list) {
                return @($list | ForEach-Object {
                        $ep = if ($_.PSObject.Properties['entrypoint']) { [string]$_.entrypoint } else { $null }
                        $s = [pscustomobject]@{ SessionId = $_.sessionId; Pid = $_.pid; Status = $_.status; Kind = $_.kind; WaitingFor = $_.waitingFor; ProcStart = $null; StartedAt = $_.startedAt; Entrypoint = $ep; Version = [string](Get-ChatField $_ 'version'); StatusWord = '' }
                        Set-ChatqStatusWord $s $_.status
                        $s
                    })
            }
        }
        catch {}
    }
    # A registry file can outlive its process, and the pid be reused by
    # something else - only a claude that started when the file says counts.
    $dir = Join-Path (Get-ChatqHomeDir 'claude' $ConfigDir) 'sessions'
    return @(Read-ChatqSessionRegistry $dir | Where-Object { Test-ChatqSessionAlive $_ } | ForEach-Object {
            [pscustomobject]@{ SessionId = $_.SessionId; Pid = $_.Pid; Status = $_.Status; Kind = $_.Kind; WaitingFor = $_.WaitingFor; ProcStart = $_.ProcStart; StartedAt = $_.StartedAt; Entrypoint = $_.Entrypoint; Version = $_.Version; StatusWord = [string](Get-ChatField $_ 'StatusWord') }
        })
}

# The status words this version knows: busy, waiting and idle, which Claude
# Code documents, and shell - at the prompt with a background shell still out -
# which its own list has beside them (the VS Code extension 2.1.358; claude
# agents --json says busy for it). Rust twin: STATUS_WORDS (registry.rs)
$script:ChatqStatusWords = 'busy', 'waiting', 'idle', 'shell'

function Set-ChatqStatusWord {
    # A word outside them reads busy, so nothing takes a chat at some new work
    # for one at rest; the word as written is kept beside it as StatusWord.
    # Absent, empty and anything that is no string read as they did.
    param($Entry, $Word)
    if ($Word -isnot [string] -or -not $Word -or $Word -in $script:ChatqStatusWords) { return }
    $Entry.Status = 'busy'
    $Entry | Add-Member -NotePropertyName StatusWord -NotePropertyValue $Word -Force
}

function Get-ChatqUnknownStatusText {
    # What the overlay's note and chatdoctor say of words not known: @(head,
    # rest). -Found is @{ word; version } per live chat that has one; each
    # word and version once, printable characters only, 24 of them. Rust twin:
    # state_text (notes.rs)
    param([object[]]$Found)
    $words = [System.Collections.Generic.List[string]]::new()
    $vers = [System.Collections.Generic.List[string]]::new()
    foreach ($f in $Found) {
        $w, $v = foreach ($x in $f.word, $f.version) {
            $t = [string]$x -replace '[\p{C}\p{Zl}\p{Zp}]', ''
            if ($t.Length -gt 24) { $t.Substring(0, 24) } else { $t }
        }
        if ($w -notin $words) { $words.Add($w) }
        if ($v -and $v -notin $vers) { $vers.Add($v) }
    }
    $said = (@($words | ForEach-Object { "`"$_`"" })) -join ', '
    $by = if ($vers.Count) { "Claude Code $($vers -join ', '). " } else { '' }
    return @("Claude Code says a chat is ${said}: not known here",
        "Taken as working, so nothing is sent into it by itself. ${by}Update Cyberdeck.")
}

function Read-ChatqSessionRegistry {
    <#
    Claude Code's own list of what runs: sessions/<pid>.json, one per process,
    rewritten as its status moves between idle, busy, waiting and shell (any
    other word reads busy, Set-ChatqStatusWord). Only <digits>.json is read.
    The <pid>.<hash>.key beside each one is that session's messaging secret,
    and is never opened - nor is the file's messagingSocketPath taken: only
    the fields below are.
    -Cache (a hashtable kept between calls) re-parses only a file whose length
    or write time moved, which is what lets the overlay list it every 2 s.
    It also carries StatusUpdatedAt across a rewrite that left the status
    where it was: Claude Code stamps that field on every write.
    #>
    param([string]$Dir, [hashtable]$Cache)
    if (-not $Dir -or -not (Test-Path -LiteralPath $Dir)) { return @() }
    $seen = @{}
    $out = foreach ($f in @(Get-ChildItem -LiteralPath $Dir -Filter *.json -File -EA SilentlyContinue)) {
        if ($f.Name -notmatch '^\d+\.json$') { continue }
        $key = "$($f.Length)|$($f.LastWriteTimeUtc.Ticks)"
        $seen[$f.FullName] = $true
        $hit = if ($Cache) { $Cache[$f.FullName] } else { $null }
        if ($hit -and $hit.Key -eq $key) { if ($hit.Entry) { $hit.Entry }; continue }
        # one try, no waiting: a file caught mid-write reads again next pass,
        # and until then the last good copy stands
        $o = try { [System.IO.File]::ReadAllText($f.FullName, [System.Text.Encoding]::UTF8) | ConvertFrom-Json } catch { $null }
        if (-not $o -or -not $o.pid) {
            if ($hit -and $hit.Entry) { $hit.Entry }
            continue
        }
        $e = [pscustomobject]@{
            Pid = [int]$o.pid; SessionId = [string](Get-ChatField $o 'sessionId'); Cwd = [string](Get-ChatField $o 'cwd')
            Status = [string](Get-ChatField $o 'status'); WaitingFor = Get-ChatField $o 'waitingFor'; Name = [string](Get-ChatField $o 'name')
            Kind = [string](Get-ChatField $o 'kind'); ProcStart = Get-ChatField $o 'procStart'; StartedAt = Get-ChatField $o 'startedAt'
            UpdatedAt = Get-ChatField $o 'updatedAt'; StatusUpdatedAt = Get-ChatField $o 'statusUpdatedAt'; PidDomain = [string](Get-ChatField $o 'pidDomain')
            # claude-vscode for a VS Code panel's process, something else for a terminal's
            Entrypoint = [string](Get-ChatField $o 'entrypoint')
            # the CLI's own version: the question hook asks for one it was tried on (src/ask.ps1)
            Version = [string](Get-ChatField $o 'version')
        }
        Set-ChatqStatusWord $e (Get-ChatField $o 'status')
        # statusUpdatedAt moves on every write of the file, not only when the
        # status does - a limit reset rewrites them all at once, and every
        # chat's "busy 40m" would read "busy 0m". The same session still in
        # the same status keeps the time it was first seen in it.
        if ($hit -and $hit.Entry -and $hit.Entry.StatusUpdatedAt -and $hit.Entry.SessionId -eq $e.SessionId -and $hit.Entry.Status -eq $e.Status) {
            $e.StatusUpdatedAt = $hit.Entry.StatusUpdatedAt
        }
        if ($Cache) { $Cache[$f.FullName] = @{ Key = $key; Entry = $e } }
        $e
    }
    if ($Cache) { foreach ($k in @($Cache.Keys)) { if (-not $seen[$k]) { $Cache.Remove($k) } } }
    return @($out)
}

function Test-ChatqSessionAlive {
    <#
    Is the process a registry entry names still that session? The file
    outlives a crash, and Windows hands a pid to something else within
    minutes. So: a claude or node process with that pid, on this machine,
    started when the entry says - to 3 s by procStart where that is a FILETIME,
    and never more than 10 s after startedAt, which is what catches a pid
    reused by a later process.
    -Procs is a pid-keyed snapshot, so a pass over many entries asks the OS once.
    #>
    param($Entry, [hashtable]$Procs)
    if ($script:ChatqAliveSeam) { return [bool](& $script:ChatqAliveSeam $Entry) }   # tests
    if (-not $Entry -or -not $Entry.Pid) { return $false }
    # "win32:<host>": a registry synced in from another machine names its own
    if ($Entry.PidDomain -match '^win32:(.+)$' -and $Matches[1] -ne [Environment]::MachineName) { return $false }
    $pr = if ($Procs) { $Procs[[int]$Entry.Pid] } else { Get-Process -Id $Entry.Pid -EA SilentlyContinue }
    if (-not (Test-ChatqClaudeProcess $pr $Entry.ProcStart)) { return $false }
    if ($Entry.StartedAt) {
        try {
            $began = [System.DateTimeOffset]::FromUnixTimeMilliseconds([int64]$Entry.StartedAt).LocalDateTime
            if (($pr.StartTime - $began).TotalSeconds -gt 10) { return $false }
        }
        catch {}
    }
    return $true
}

# how long a queued run waits on a background shell alone before it goes in
# beside it: a dev server never ends (Resolve-ChatqLiveAction)
$script:ChatqShellWaitMinutes = 20

function Get-ChatField {
    # a property that may be missing, read without tripping StrictMode
    param($Object, [string]$Name)
    if ($null -eq $Object) { return $null }
    if ($Object -is [System.Collections.IDictionary]) { return $Object[$Name] }
    $p = $Object.PSObject.Properties[$Name]
    if ($p) { return $p.Value }
    return $null
}

function Get-ChatqEntryStart {
    # when a live entry's process started: what it says, else the process's own
    param($Entry)
    $at = Get-ChatField $Entry 'StartedAt'
    if ($at) { try { return [DateTimeOffset]::FromUnixTimeMilliseconds([int64]$at).LocalDateTime } catch {} }
    try { return (Get-Process -Id ([int](Get-ChatField $Entry 'Pid')) -EA Stop).StartTime } catch { return [datetime]::MinValue }
}

#region chats Claude Code leaves out of its lists -----------------------------
# Claude Code (2.1.281 to 2.1.283 at least: _j in its VS Code extension, v5o in
# its CLI) takes a chat for one an SDK started, and leaves it out of every
# session list, when the first "entrypoint" in its transcript's first 64 KB -
# else, with none there, the last one in its last 64 KB - is sdk-cli, sdk-ts or
# sdk-py. Such a chat cannot be restored into a tab either: the webview
# declines, and starts a blank chat. claude -p stamps every record sdk-cli, so
# one queued prompt or phone reply hid a chat whose first prompt was a pasted
# screenshot - 64 KB of base64 and no entrypoint. The run goes on stamping
# sdk-cli: an entrypoint of chatq's own would list the chat, but Claude Code
# also keys features on sdk-cli that an unattended run must keep off (the
# Artifact tool, autoDream), and hands the value to every claude the run
# starts (S37). So the chat is listed again as the run ends, by a line of
# chatq's own at its end. The extension mends the same way as it opens a
# chat (ensureListed in extension/extension.js), with the same rule.
$script:ChatSdkEntrypoints = @('sdk-cli', 'sdk-ts', 'sdk-py')
$script:ChatListSpan = 65536

#endregion

# the titles of VS Code's windows, read and nothing else: nothing here moves,
# raises or activates a window. The one place that brings a window to the
# front is the overlay's Grant-ChatOverlayFront (native/overlay/src/open.rs; the WPF overlay's ChatOverlayFront did it before), and only
# after the user's own click on open.
$script:ChatCodeWindowsCode = @'
using System;
using System.Collections.Generic;
using System.Runtime.InteropServices;
using System.Text;

public static class ChatCodeWindows {
    delegate bool EnumProc(IntPtr h, IntPtr l);
    [DllImport("user32.dll")] static extern bool EnumWindows(EnumProc f, IntPtr l);
    [DllImport("user32.dll")] static extern bool IsWindowVisible(IntPtr h);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern int GetWindowText(IntPtr h, StringBuilder s, int n);
    [DllImport("user32.dll")] static extern uint GetWindowThreadProcessId(IntPtr h, out uint pid);
    public static string[] Titles(int[] pids) {
        List<string> found = new List<string>();
        List<uint> want = new List<uint>();
        foreach (int p in pids) { want.Add((uint)p); }
        EnumWindows(delegate (IntPtr h, IntPtr l) {
            uint pid;
            GetWindowThreadProcessId(h, out pid);
            if (want.Contains(pid) && IsWindowVisible(h)) {
                StringBuilder sb = new StringBuilder(512);
                if (GetWindowText(h, sb, 512) > 0) { found.Add(sb.ToString()); }
            }
            return true;
        }, IntPtr.Zero);
        return found.ToArray();
    }
}
'@

#endregion
