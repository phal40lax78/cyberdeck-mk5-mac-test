# Cyberdeck Mk.5, src/host-work.ps1: dot-sourced by Chat-Session-Agent-Mk5.ps1
# in its turn, never on its own - see the list there.

#region the chats one VS Code window runs --------------------------------------
# A VS Code window runs its extensions in one process, the extension host, and
# the Claude extension starts a claude process under it for every chat the
# window has open. Restarting that host - which is how a new version of an
# extension gets loaded - or reloading the window ends every one of them: a
# turn in flight, a permission prompt, a workflow or a background agent, all
# gone. It happened twice on 2026-09-27, each time after a new chatq VSIX was
# installed from the command line while chats worked. So before the extension
# restarts its window, or reloads it by itself, it asks here which chats of
# that one window are working.

#endregion

#region the chats a reload stopped ---------------------------------------------
# The look above keeps a reload from going ahead under working chats when
# chatq is asked. But a window still restarts under them - Reload now on the
# update notice, Reload anyway on chatq's own reload, a reload after Later -
# and each chat it cuts off stays cut off, its answer half written, a
# permission prompt or a workflow gone, and nobody told. So every look that
# finds work leaves a note of it (Save-ChatHostWorkNote), one per extension
# host; the overlay's cut-off look finds the notes whose host is gone
# (Get-ChatRestartCutOffs) and offers to continue what it cut off, through
# the reset ask (Get-ChatqResetAsk), as a chat the limit cut off is offered
# - once, on the overlay, the phone and the console. A window that goes
# down with no look before it - out of memory, a crash, Developer: Reload
# Window, another extension's update - leaves the note the Windows
# overlay's own passes keep (Update-ChatHostWorkNotes), and VS Code's own
# log says which it was (Get-ChatHostEndCause). With no overlay running,
# or off Windows, only a look's note is there (DEFERRED.md).

# data/host-work/<host pid>.json: what one extension host's chats were
# doing at its last look that found work
$script:ChatHostWorkDir = Join-Path $script:ChatqData 'host-work'
# how long a note is worth reading: the reset ask offers nothing older
$script:ChatHostWorkHours = 12
# how long a chat a process from before the note seems to hold is kept
# before it counts as another window's (Get-ChatRestartCutOffs): past the
# overlay's 10 s cache of the live processes, with room to spare
$script:ChatHostHeldSeconds = 60
# tests: a scriptblock ($hostPid, $hostStart) standing in for
# Test-ChatHostAlive's look at the process
$script:ChatHostAliveSeam = $null
# the overlay's own notes (Update-ChatHostWorkNotes): how long a chat seen
# working stays in its host's note after it stops, how often a note whose
# chats did not change is written again, and how long a note the
# extension's look wrote - as it waits to reload - is left as it is
$script:ChatHostWorkGraceSeconds = 30
$script:ChatHostWorkRewriteMinutes = 10
$script:ChatHostWorkTheirsSeconds = 60
# tests: a scriptblock standing in for the folders VS Code keeps its logs
# in (Get-ChatHostEndCause)
$script:ChatHostLogRootsSeam = $null
# how long after a look first finds a host gone its chats wait for VS
# Code's log to say why (Get-ChatRestartCutOffs): its lines come a moment
# after the host goes, seconds late while memory runs short - and never
# from a VS Code whose log is elsewhere, or whose own process was ended
$script:ChatHostCauseWaitSeconds = 30
# how long past the 10 s after a renderer's line Get-ChatHostEndCause
# waits before it counts the hosts that exited in them: a VS Code short
# of memory writes another host's exit seconds late
$script:ChatHostLogLagSeconds = 5

function Format-ChatRestartCause {
    # What ended a window's chats (Get-ChatHostEndCause), in the words every
    # surface says it: 'oom' VS Code ran out of memory, 'crash' VS Code
    # crashed, anything else VS Code restarted. Pure.
    param([string]$Cause)
    if ($Cause -eq 'oom') { return 'VS Code ran out of memory' }
    if ($Cause -eq 'crash') { return 'VS Code crashed' }
    return 'VS Code restarted'
}

#endregion
