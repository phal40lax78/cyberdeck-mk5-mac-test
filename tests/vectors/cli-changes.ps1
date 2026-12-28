# tests/vectors/cli-changes.ps1: native/vectors/cli-changes.json, the files
# each turn of a Claude chat changed (Get-ChatTurnChanges, which
# native/overlay/cli/src/cmd/changes.rs answers and replays).
#
# input {files: [{at, lines}], path, [since]} -> [[turn, at, prompt, edits,
# [[path, full path, edits, created, by agent]]]].

function Invoke-NvCch($In, [string]$Data) {
    foreach ($f in @($In.files)) {
        $p = Join-Path $Data ([string]$f.at)
        $null = New-Item -ItemType Directory -Path (Split-Path $p -Parent) -Force
        [IO.File]::WriteAllText($p, ((@($f.lines) -join "`n") + "`n"), $script:NvUtf8)
    }
    $path = Join-Path $Data ([string]$In.path)
    $since = [datetime]::MinValue
    if (Get-NvHas $In 'since') { $since = [datetime]::Parse([string]$In.since, $script:NvInv, [System.Globalization.DateTimeStyles]::RoundtripKind).ToLocalTime() }
    $turns = @(Get-ChatTurnChanges -Path $path -Since $since)
    return , [object[]]@(foreach ($t in $turns) {
            $files = [object[]]@(foreach ($f in @($t.Files)) {
                    , [object[]]@([string]$f.Path, [string]$f.FullPath, [int]$f.Edits, [bool]$f.Created, [int]$f.ByAgent)
                })
            , [object[]]@([int]$t.Turn, $t.At.ToString('yyyy-MM-dd HH:mm:ss'), [string]$t.Prompt, [int]$t.Edits, $files)
        })
}

Register-NvVector 'cli-changes' 'chatchanges: Get-ChatTurnChanges: native/overlay/cli/src/cmd/changes.rs (tests/vectors/cli-changes.ps1)' -Cases {
    function prompt($at, $text, $extra = '') { "{`"type`":`"user`",$extra`"cwd`":`"D:\\work\\app`",`"timestamp`":`"$at`",`"message`":{`"role`":`"user`",`"content`":`"$text`"}}" }
    function call($at, $id, $name, $in) { "{`"type`":`"assistant`",`"timestamp`":`"$at`",`"message`":{`"role`":`"assistant`",`"content`":[{`"type`":`"tool_use`",`"id`":`"$id`",`"name`":`"$name`",`"input`":$in}]}}" }
    function done($id, $said, $extra = '') { "{`"type`":`"user`",`"message`":{`"role`":`"user`",`"content`":[{`"type`":`"tool_result`",`"tool_use_id`":`"$id`",$extra`"content`":`"$said`"}]}}" }
    $main = @(
        (call '2026-11-02T00:00:00Z' 'before' 'Edit' '{"file_path":"D:\\work\\app\\early.txt"}'),
        (prompt '2026-11-02T00:01:00Z' 'first   turn\n\nwith more'),
        (call '2026-11-02T00:01:10Z' 'w1' 'Write' '{"file_path":"D:\\work\\app\\src\\new.rs"}'),
        (done 'w1' 'File created successfully at: x'),
        (call '2026-11-02T00:01:20Z' 'e1' 'Edit' '{"file_path":"d:/work/app/src/NEW.rs"}'),
        (done 'e1' 'ok'),
        (call '2026-11-02T00:01:30Z' 'm1' 'MultiEdit' '{"file_path":"D:\\work\\app\\a.txt","edits":[{"old_string":"a"},{"old_string":"b"},{"old_string":"c"}]}'),
        (call '2026-11-02T00:01:40Z' 'x1' 'Edit' '{"file_path":"D:\\work\\app\\refused.txt"}'),
        (done 'x1' 'refused' '"is_error":true,'),
        (call '2026-11-02T00:01:50Z' 'r1' 'Read' '{"file_path":"D:\\work\\app\\read.txt"}'),
        (prompt '2026-11-02T00:02:00Z' 'no change here'),
        (prompt '2026-11-02T00:02:30Z' '<system-reminder>noise</system-reminder>'),
        (prompt '2026-11-02T00:02:40Z' 'a meta one' '"isMeta":true,'),
        (prompt '2026-11-02T00:03:00Z' 'third turn'),
        (call '2026-11-02T00:03:10Z' 'n1' 'NotebookEdit' '{"notebook_path":"E:\\else\\note.ipynb"}'),
        (call '2026-11-02T00:03:10Z' 'n1' 'NotebookEdit' '{"notebook_path":"E:\\else\\note.ipynb"}'),
        ('{"type":"assistant","message":{"content":[{"type":"tool_use","id":"cut1","name":"Edit","input":{"file_path":"D:\\work\\app\\cut.txt","old_string":"x"}}]},"timestamp":"2026-11-02T00:03:20Z"'),
        ('{"type":"api-request-shape","x":{"type":"tool_use","name":"Edit"},"y":{"type":"assistant"}}'))
    $agent = @(
        '{"type":"user","timestamp":"2026-11-02T00:01:15Z","message":{"role":"user","content":"the agent''s task"}}',
        (call '2026-11-02T00:01:16Z' 'a1' 'Edit' '{"file_path":"D:\\work\\app\\a.txt"}'),
        (call '2026-11-02T00:03:30Z' 'a2' 'Write' '{"file_path":"D:\\work\\app\\late.txt"}'),
        (done 'a2' 'File created successfully at: y'))
    $files = @(
        [ordered]@{ at = 'D--work-app/s1.jsonl'; lines = $main },
        [ordered]@{ at = 'D--work-app/s1/subagents/agent-one.jsonl'; lines = $agent })
    [ordered]@{ name = 'turns, their files and what a subagent did'; input = [ordered]@{ files = $files; path = 'D--work-app/s1.jsonl' } }
    [ordered]@{ name = 'only the calls since then'; input = [ordered]@{ files = $files; path = 'D--work-app/s1.jsonl'; since = '2026-11-02T00:01:30Z' } }
    [ordered]@{ name = 'no prompt, no turn'; input = [ordered]@{ files = @([ordered]@{ at = 'p/s2.jsonl'; lines = @((call '2026-11-02T00:00:00Z' 'z' 'Edit' '{"file_path":"D:\\z.txt"}')) }); path = 'p/s2.jsonl' } }
} -Expect {
    param($In, $Name)
    $data = Enter-NvData $Name
    $clock = Get-NvCfdClock
    Use-NvCulture 'en-US' { Use-NvTimeZone $clock.zone { Invoke-NvCch $In $data } }
}
