# tests/vectors/overlay-print.ps1: native/vectors/overlay-print.json, what
# cyberdeck -Print writes for one snapshot: each line's pieces and each
# piece's colour, as Write-ChatOverlayPrint (src/overlay-data.ps1) draws
# them. The pass itself is not under test here: the context, the restore and
# the pass are stubs in the Expect scope that hand over the case's snapshot,
# as are the console's width, the task files and Write-Host, which records.
# native/overlay/cli/src/cmd/print.rs checks its lines against it.
# The clock is 2026-10-15T05:00:00Z (14:00 KST).

function New-NvPrintWindow {
    # one usage window; $In is minutes to its reset, $null for none
    param([string]$Label, $Percent, [string]$Severity = 'normal', [bool]$Limited = $false, $In = $null)
    $at = $null
    if ($null -ne $In) { $at = [int64](1792040400000 + [int64]$In * 60000) }
    return [ordered]@{ label = $Label; percent = $Percent; severity = $Severity; limited = $Limited; resetsAt = $at }
}

function New-NvPrintRow {
    param([string]$Status, [string]$Title, [System.Collections.IDictionary]$More)
    $r = [ordered]@{ kind = 'live'; status = $Status; stateText = $Status; project = 'proj'; title = $Title; prompt = ''; rank = 2; where = 'vscode'; auto = $null }
    if ($More) { foreach ($k in @($More.Keys)) { $r[$k] = $More[$k] } }
    return $r
}

function New-NvPrintCase {
    param([string]$Name, [System.Collections.IDictionary]$More)
    $in = [ordered]@{
        now = '2026-10-15T05:00:00Z'; width = 100; tasks = @()
        snap = [ordered]@{
            header = [ordered]@{ usage = @(); notes = @() }
            config = [ordered]@{ usageView = 'lines'; prompts = $false }
            rows = @(); recent = @()
        }
    }
    foreach ($k in @($More.Keys)) {
        if ($k -in 'now', 'width', 'tasks') { $in[$k] = $More[$k] }
        elseif ($k -in 'usage', 'notes') { $in.snap.header[$k] = $More[$k] }
        elseif ($k -in 'usageView', 'prompts') { $in.snap.config[$k] = $More[$k] }
        else { $in.snap[$k] = $More[$k] }
    }
    return [ordered]@{ name = $Name; input = $in }
}

Register-NvVector -Name 'overlay-print' -About 'what cyberdeck -Print writes for a snapshot, line by line, each piece with its colour' -Cases {
    $usage = @(
        [ordered]@{ provider = 'Claude'; stale = $false; status = 'live'; windows = @(
                (New-NvPrintWindow '5h' 42 -In 90), (New-NvPrintWindow '7d' 81 'warning' -In 4000), (New-NvPrintWindow 'Opus' 97 'critical')) }
        [ordered]@{ provider = 'Codex'; stale = $true; status = 'as of 09:12'; windows = @(
                (New-NvPrintWindow '5h' 25 -In -5), (New-NvPrintWindow '7d' 35 -In 1500)) }
        [ordered]@{ provider = 'Copilot'; stale = $false; status = ''; windows = @((New-NvPrintWindow 'month' 100 'critical' $true -In 30000)) }
    )
    $held = @([ordered]@{ provider = 'Claude'; stale = $false; status = 'live'; windows = @(
                (New-NvPrintWindow '5h' 100 'critical' $true -In 1), (New-NvPrintWindow '7d' 100 'critical' $true -In 2000)) })
    $notes = @(
        [ordered]@{ text = 'a quiet note'; tone = 'info' }
        [ordered]@{ text = 'a warning'; tone = 'warn' }
        [ordered]@{ text = 'an error'; tone = 'error' }
    )
    $ko = U '\uD55C\uAE00 \uC81C\uBAA9\uC774 \uC544\uC8FC \uAE34 \uCC44\uD305\uC785\uB2C8\uB2E4 '
    $rows = @(
        (New-NvPrintRow 'waiting' 'asks a question' @{ rank = 0; stateText = 'needs an answer'; prompt = 'which of the two?' })
        (New-NvPrintRow 'needs-input' 'a job that needs input' @{ kind = 'job'; project = ''; where = 'run' })
        (New-NvPrintRow 'cutoff' 'cut off by the limit' @{ stateText = 'cut off'; auto = [ordered]@{ long = 'cut off - continues at 16:00' } })
        (New-NvPrintRow 'busy' ($ko + $ko + $ko) @{ where = 'terminal'; stateText = 'working 3m'; prompt = ($ko + $ko + $ko + $ko) })
        (New-NvPrintRow 'running' 'a queued prompt going in' @{ where = 'run' })
        (New-NvPrintRow 'idle' 'done and quiet' @{ stateText = '2h ago' })
        (New-NvPrintRow 'queued' 'waits its turn' @{ kind = 'job'; stateText = 'queued 2' })
    )
    $recent = @(
        [ordered]@{ project = 'proj'; title = 'an older chat'; stateText = '3d ago' }
        [ordered]@{ project = ''; title = ($ko + $ko + $ko + $ko); stateText = 'Oct 2' }
    )
    $tasks = @([ordered]@{
            running = @([ordered]@{ folder = 'app'; name = 'npm run watch' })
            queued = @([ordered]@{ folder = 'app'; name = 'a very long task name that goes on and on past what the console has room for' })
            ended = @([ordered]@{ folder = 'app'; name = 'build'; exitCode = 0 }, [ordered]@{ folder = 'lib'; name = 'test'; exitCode = 3 })
        })

    New-NvPrintCase 'nothing at all' @{}
    New-NvPrintCase 'usage as lines' @{ usage = $usage; notes = $notes }
    New-NvPrintCase 'usage as bars' @{ usageView = 'bars'; usage = $usage }
    New-NvPrintCase 'two windows at their limit: the later reset' @{ usage = $held }
    New-NvPrintCase 'rows with prompts' @{ prompts = $true; rows = $rows }
    New-NvPrintCase 'rows without prompts, narrow' @{ width = 48; rows = $rows }
    New-NvPrintCase 'tasks and recent' @{ tasks = $tasks; recent = $recent }
    New-NvPrintCase 'narrow tasks and recent' @{ width = 40; tasks = $tasks; recent = $recent }
} -Expect {
    param($In, $Name)
    $opAll = New-Object System.Collections.Generic.List[object]
    $opLine = New-Object System.Collections.Generic.List[object]
    function New-ChatOverlayContext { return [pscustomobject]@{ RecentWhole = $false } }
    function Restore-ChatOverlayUsage { param($Ctx) }
    function Invoke-ChatOverlayCycle { param($Ctx, [switch]$Sync, [switch]$Peek) return $In.snap }
    function Get-ChatqWidth { return [int]$In.width }
    function Read-ChatHostFiles { param($Dir) foreach ($d in @($In.tasks)) { [pscustomobject]@{ Data = $d } } }
    function Write-Host {
        param([Parameter(Position = 0)]$Object, [switch]$NoNewline, $ForegroundColor)
        $opLine.Add(@([string]$Object, [string]$ForegroundColor))
        if (-not $NoNewline) {
            $opAll.Add($opLine.ToArray())
            $opLine.Clear()
        }
    }
    Use-NvTimeZone 'Korea Standard Time' { Use-NvClock $In.now { Write-ChatOverlayPrint } }
    return , $opAll.ToArray()
}
