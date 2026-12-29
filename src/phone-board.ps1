# Cyberdeck Mk.5, src/phone-board.ps1: dot-sourced by Chat-Session-Agent-Mk5.ps1
# in its turn, never on its own - see the list there.

#region phone: the board and any chat, from the phone ---------------------------
# The paired phone opens the reply page from a bookmark - no alert - and gets
# the overlay's board on it: usage, the chats waiting, working, cut off and
# idle, the queue and the recent ones.
# It asks for it, and for everything it does there, with a sealed
# message of its own to the reply topic: "chatq3c." + cid, keyed from the
# phone's key D and the message's own id (Unprotect-ChatqComposeMessage), and
# bound to no alert. The PC answers on the down topic (Send-ChatqDown), under
# the request's cid, so the page asks ntfy.sh for exactly its answer.
#
# Nothing the phone sends names a session, a job or a folder: the board hands
# out handles - six random letters, kept in replies.json picks for
# reply.hours - and every act names one. A handle is bound to its kind (a
# chat takes send, read, continue, open, seen, unseen, archive and delete; a
# job now, skip, stop, retry and allow; a folder new), and a send and the last
# five also carry the first 8 of the session id, a job act the job's number,
# so a handle that came to mean something else is refused, not acted on. Every job made or requeued here runs within
# reply.maxMode, as a reply's does; a new chat in reply.newMode, capped too.
#
# The order is Receive-ChatqReply's: a nonce seen before is dropped without a
# word; then what the message uses up - its nonce, how far polling got, the
# act counted for the hour - is saved, and only then is anything done. A
# refusal is answered (the MAC checked out, so it is the phone) at most once
# a minute. Nothing is sent or waited on inside the replies lock.

# per act: how old a message may be (seconds), what it counts against in an
# hour, and the kind of handle it names
$script:ChatqComposeActs = @{
    board = @{ Age = 600; Class = 'board'; Kind = $null }
    list = @{ Age = 600; Class = 'look'; Kind = $null }
    status = @{ Age = 600; Class = 'look'; Kind = $null }
    # Web Push from the page (native/SPEC.md 2.13): chatqd's, answered here
    # only to say so
    push = @{ Age = 600; Class = 'push'; Kind = $null }
    read = @{ Age = 600; Class = 'read'; Kind = 'chat' }
    # a page of the talk before the last answer: its own class, so paging a long chat does not use up read's
    earlier = @{ Age = 600; Class = 'earlier'; Kind = 'chat' }
    send = @{ Age = 3600; Class = 'change'; Kind = 'chat' }
    continue = @{ Age = 3600; Class = 'change'; Kind = 'chat' }
    new = @{ Age = 3600; Class = 'change'; Kind = 'folder' }
    now = @{ Age = 3600; Class = 'change'; Kind = 'job' }
    skip = @{ Age = 3600; Class = 'change'; Kind = 'job' }
    stop = @{ Age = 3600; Class = 'change'; Kind = 'job' }
    retry = @{ Age = 3600; Class = 'change'; Kind = 'job' }
    allow = @{ Age = 3600; Class = 'change'; Kind = 'job' }
    # an answer to the question a chat waits on (src/ask.ps1)
    answer = @{ Age = 3600; Class = 'change'; Kind = 'chat' }
    # the chat itself, as the overlay's chip and the desk device have it. 10
    # minutes and no more: one that waited out a sleep of the PC is not done
    # an hour later, when nobody has it in mind. seen and unseen are the
    # overlay's read and unread: read is the last answer here
    open = @{ Age = 600; Class = 'mark'; Kind = 'chat' }
    seen = @{ Age = 600; Class = 'mark'; Kind = 'chat' }
    unseen = @{ Age = 600; Class = 'mark'; Kind = 'chat' }
    archive = @{ Age = 600; Class = 'remove'; Kind = 'chat' }
    delete = @{ Age = 600; Class = 'remove'; Kind = 'chat' }
}
# how many of each in the last hour: a board is asked every 30 s while the
# page is up, a list or a status now and then; what changes the queue, and
# new chats above all, far less - and what takes a chat away least but those
$script:ChatqComposeLimits = @{ board = 120; look = 30; read = 20; earlier = 60; change = 20; new = 5; mark = 30; remove = 10; push = 20 }
# the acts whose outcome only the page that asked waits for: refused, they are
# not pushed as well. A mark or an open that did not happen loses nothing
$script:ChatqComposeQuiet = @('board', 'list', 'status', 'read', 'earlier', 'open', 'seen', 'unseen', 'push')
# the last board built, and when (At, Body): a board asked again within 10 s
# is sent as it was. A scan's rows are kept 40 s (Scan, ScanAt) and built on
# again, with the queue and each row's jobs read afresh
# (Get-ChatqPhoneBoardAnswer)
$script:ChatqBoardCache = $null
# the scan's cut-off look by transcript, kept between boards
$script:ChatqBoardCutCache = @{}
# a chat's folder and mode as the list read them, by path and write time
$script:ChatqPhoneMetaCache = @{}
# when the phone's 429 count last toasted (Write-ChatqPhoneLimited)
$script:ChatqPhoneLimitedAt = $null

#region handles

function Get-ChatqFolderKey {
    # one folder, however it was written: d:/x and D:\x\ are the same one
    param([string]$Path)
    $p = ([string]$Path).Trim()
    try { $p = [System.IO.Path]::GetFullPath($p) } catch {}
    return $p.TrimEnd('\', '/').ToLowerInvariant()
}

#endregion

#endregion
