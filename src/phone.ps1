# Cyberdeck Mk.5, src/phone.ps1: dot-sourced by Chat-Session-Agent-Mk5.ps1
# in its turn, never on its own - see the list there.

#region phone: replies from the phone ------------------------------------------
# A phone alert carries a link to a static page (docs/reply.html). What is
# typed there is sealed on the phone - AES-256-CBC under an HMAC - and posted
# to an ntfy.sh topic, which the watcher polls outbound. Nothing listens on
# this PC.
#
# The key is the phone's own. Pairing (chatnotify -Pair) sends one push whose
# link holds an RSA public key made for the occasion; the page makes 32 random
# bytes D, keeps them, and sends them back encrypted to that public key. That
# answer pairs nothing by itself: the public key is in a push that others may
# read too (an ntfy alert topic is often public), so anyone could answer. It
# becomes a candidate with a six-digit code worked out from D, which the
# phone shows as well, and the phone is paired only when you confirm at the
# PC the candidate whose code matches (chatnotify -Confirm, or the setup
# dialog). After that no push carries a secret: an alert's link names the
# alert and nothing else, so neither Join (whose push is a GET, logged in
# full) nor whoever reads an ntfy alert topic can answer one. Only a message
# whose MAC checks out does anything, and a job made or requeued by one runs
# in the chat's own mode - never above reply.maxMode, once you set one.
#
# The wire format, which docs/reply.html must match byte for byte:
#   k      = HMAC-SHA256(D, "chatq-alert:" + aid)          one key per alert
#   enc    = HMAC-SHA256(k, "enc"), mac = HMAC-SHA256(k, "mac")
#   head   = "chatq1." + aid + "." + b64url(iv) + "." + b64url(AES-CBC(enc, iv, json))
#   message = head + "." + b64url(HMAC-SHA256(mac, head))
# and for pairing: "chatq2p." + pid + "." + b64url(RSA-OAEP-SHA256(json)),
# confirmed by code(D) = the first 4 bytes of HMAC-SHA256(D, "chatq-confirm")
# as a big-endian number, mod 1000000, six digits shown as "123 456".

$script:ChatqReplyPath = Join-Path $script:ChatqData 'replies.json'
$script:ChatqReplyLockPath = Join-Path $script:ChatqData 'replies.lock'
# the alerts about chats you run yourself (Update-ChatqLiveAlerts) wait here
# for the hidden process that sends them, which holds the lock while it runs
$script:ChatqOutboxDir = Join-Path $script:ChatqData 'outbox'
$script:ChatqOutboxLockPath = Join-Path $script:ChatqData 'outbox.lock'
$script:ChatqReplyPage ='https://phal40lax78.github.io/cyberdeck-mk5/reply.html'
$script:ChatqReplyServer = 'https://ntfy.sh'
# v is the start of the file's git hash (git hash-object extension/icon.png): a
# phone keeps an icon by its address, so a new picture needs a new one
$script:ChatqJoinIcon = 'https://raw.githubusercontent.com/phal40lax78/cyberdeck-mk5/main/extension/icon.png?v=663fd86c'
# the events chatnotify -Events and the setup dialog can hold back from the
# phone; 'test', 'reply' and 'pair' always go
$script:ChatqPhoneEvents = @('started', 'needs input', 'done', 'failed', 'limited', 'overloaded', 'waiting')
# Claude's permission modes from least to most allowed. A mode not on it
# counts as above any cap: a new mode is not trusted until it is placed here.
$script:ChatqModeLadder = @('plan', 'default', 'manual', 'acceptEdits', 'auto', 'dontAsk', 'bypassPermissions')
# reply.maxMode unset: no cap - a phone job keeps the chat's own mode, and
# a Codex chat its sandbox, as the PC would run it. A mode on the ladder set
# there caps it (Limit-ChatqPhoneMode, Test-ChatqPhoneSandbox).
$script:ChatqKeepMode = 'keep'
# the Codex sandboxes a capped phone job may keep; anything else runs
# workspace-write
$script:ChatqSafeSandboxes = @('read-only', 'workspace-write')
# How long after the phone sealed it a reply to an alert is still taken: ten
# minutes for a look, an hour for anything else - the board's own ages
# (ChatqComposeActs). The alert itself lives reply.hours; a reply that waited
# on the way - the watcher down, the phone offline and sent on later - would
# otherwise run hours late into a chat that went on meanwhile.
$script:ChatqReplyActAge = @{ status = 600; ping = 600; read = 600 }
$script:ChatqReplyActAgeDefault = 3600
# this process's own throttles: when it last polled, when it last logged a poll
# that failed or a message with a strange id, when it last saved lastPolledAt
$script:ChatqReplyPolledAt = $null
$script:ChatqReplyErrAt = $null
$script:ChatqReplyBadIdAt = $null
$script:ChatqReplySavedAt = $null
# Junk refused, per stage (format, mac, pairing): when it was last logged and
# how many went unlogged since. The reply topic is no secret once a pairing
# push has gone out, so whoever reads that push can fill the log otherwise.
$script:ChatqReplyJunkLog = @{}
# What this process has already handled, for its whole life: the nonces, and
# the topic|id of every message it recorded. Looked at before the file, so a
# file that lags - a save that failed after the fact, a copy put back from
# elsewhere - never makes the watcher do one thing twice.
$script:ChatqReplySeen = @{}
$script:ChatqReplyHandled = @{}
# The phone's messages the relay kept (tools/relay/worker.js, /up): the last
# one recorded, asked on from; a new process asks for all it still has, and
# those done before go by their nonce. Then until when the relay is not asked,
# after one that failed, and when that was last logged.
$script:ChatqReplyKeptId = ''
$script:ChatqReplyKeptRest = $null
$script:ChatqReplyKeptErrAt = $null

function Test-ChatqKeptId {
    # an id the relay gave, not ntfy.sh: polling ntfy.sh never starts from one
    param([string]$Id)
    return [bool]($Id -cmatch '^keep[0-9a-f]{28}$')
}

function New-ChatqRandomBytes {
    param([int]$Count)
    $b = New-Object byte[] $Count
    $r = [System.Security.Cryptography.RandomNumberGenerator]::Create()
    try { $r.GetBytes($b) } finally { $r.Dispose() }
    return , $b
}

function New-ChatqRandomName {
    # [a-z2-7]: 32 letters, so a byte's value mod 32 picks one without bias
    param([int]$Length)
    $abc = 'abcdefghijklmnopqrstuvwxyz234567'
    $b = New-ChatqRandomBytes $Length
    return (-join @(foreach ($x in $b) { $abc[$x % 32] }))
}

function ConvertTo-ChatqB64Url {
    param([byte[]]$Bytes)
    return ([Convert]::ToBase64String($Bytes)).TrimEnd('=').Replace('+', '-').Replace('/', '_')
}

function ConvertFrom-ChatqB64Url {
    # the bytes, or $null for anything that is not base64url
    param([string]$Text)
    if ($null -eq $Text -or $Text -cnotmatch '^[A-Za-z0-9_-]*$') { return $null }
    $s = $Text.Replace('-', '+').Replace('_', '/')
    switch ($s.Length % 4) {
        1 { return $null }
        2 { $s += '==' }
        3 { $s += '=' }
    }
    try { return , [Convert]::FromBase64String($s) } catch { return $null }
}

function ConvertTo-ChatqUriPart {
    # EscapeDataString throws on half a surrogate pair - an emoji cut in two
    # by a trim - so that half becomes a ? instead. Only that half: a whole
    # pair is an emoji the phone can show.
    param([string]$Text)
    try { return [Uri]::EscapeDataString([string]$Text) }
    catch {
        $fixed = [string]$Text -replace '[\uD800-\uDBFF](?![\uDC00-\uDFFF])|(?<![\uD800-\uDBFF])[\uDC00-\uDFFF]', '?'
        return [Uri]::EscapeDataString($fixed)
    }
}

function Get-ChatqHmac {
    param([byte[]]$Key, [byte[]]$Data)
    $h = [System.Security.Cryptography.HMACSHA256]::new($Key)
    try { return , $h.ComputeHash($Data) } finally { $h.Dispose() }
}

function Invoke-ChatqAes {
    # AES-256-CBC with PKCS7 padding, what WebCrypto's AES-CBC does
    param([byte[]]$Key, [byte[]]$Iv, [byte[]]$Data, [switch]$Encrypt)
    $a = [System.Security.Cryptography.Aes]::Create()
    try {
        $a.Mode = [System.Security.Cryptography.CipherMode]::CBC
        $a.Padding = [System.Security.Cryptography.PaddingMode]::PKCS7
        $a.Key = $Key
        $a.IV = $Iv
        $t = if ($Encrypt) { $a.CreateEncryptor() } else { $a.CreateDecryptor() }
        try { return , $t.TransformFinalBlock($Data, 0, $Data.Length) } finally { $t.Dispose() }
    }
    finally { $a.Dispose() }
}

function Get-ChatqReplyKeys {
    # One alert's keys: k from the phone's key D and the alert's id, then the
    # encryption and MAC keys from k. -K instead of -Master starts from k.
    param([byte[]]$Master, [string]$Aid, [byte[]]$K)
    $u = New-Object System.Text.UTF8Encoding $false
    if (-not $K) { $K = Get-ChatqHmac $Master ($u.GetBytes("chatq-alert:$Aid")) }
    [pscustomobject]@{
        K = $K
        Enc = (Get-ChatqHmac $K ($u.GetBytes('enc')))
        Mac = (Get-ChatqHmac $K ($u.GetBytes('mac')))
    }
}

#endregion

#region phone: settings ---------------------------------------------------------

function ConvertTo-ChatqRelayUrl {
    # the one rule for reply.relay, read and written alike (as the page's
    # serverOf): https, no userinfo, query or hash, no final slash. The clean
    # address, or $null for anything else.
    param($Value)
    $s = ([string]$Value).Trim()
    $ru = $null
    if ([Uri]::TryCreate($s, 'Absolute', [ref]$ru) -and $ru.Scheme -eq 'https' -and -not $ru.UserInfo -and
        $ru.Query -eq '' -and $ru.Fragment -eq '' -and $s -notmatch '[?#]') {
        return $ru.GetLeftPart('Authority') + $ru.AbsolutePath.TrimEnd('/')
    }
    return $null
}

function Get-ChatqReplyConfig {
    <#
    config.json's reply block with its secrets opened and its defaults filled
    in. Paired when the phone's key reads back as 32 bytes: a key DPAPI
    cannot open - config.json copied from another user or machine - means
    not paired, not a crash on every alert. On (worth polling) when switched
    on, with a topic, and either paired or a pairing waiting for the phone;
    Links (alerts carry a reply link) only when on and paired. Chosen: reply.on
    exists, true or false - replies were picked one way or the other. Chosen
    false (no reply block, or none with an 'on') is what a first setup looks
    like.
    #>
    param($Cfg)
    if (-not $Cfg) { $Cfg = Get-ChatqConfig }
    $rp = if ($Cfg.PSObject.Properties['reply'] -and $Cfg.reply) { $Cfg.reply } else { [pscustomobject]@{} }
    $has = { param($n) [bool]($rp.PSObject.Properties[$n] -and $null -ne $rp.$n) }
    $topic = if (& $has 'topic') { Unprotect-ChatqSecret $rp.topic } else { $null }
    $key = if (& $has 'key') { Unprotect-ChatqSecret $rp.key } else { $null }
    $master = if ($key) { ConvertFrom-ChatqB64Url $key } else { $null }
    $server = if ((& $has 'server') -and $rp.server) { ([string]$rp.server).TrimEnd('/') } else { $script:ChatqReplyServer }
    $page = if ((& $has 'page') -and $rp.page) { [string]$rp.page } else { $script:ChatqReplyPage }
    # reply.relay: the address the phone's page talks to instead of Server (a
    # relay in front of ntfy.sh): the pairing link carries it, and what goes to
    # the phone is kept there first (Send-ChatqDown, src/phone-down.ps1). Read as
    # the page's serverOf does: https, no userinfo, query or hash, no final
    # slash. A value that fails that is ignored, with no word said.
    $relay = if (& $has 'relay') { ConvertTo-ChatqRelayUrl $rp.relay } else { $null }
    # Keep: where it is kept, which is only where the phone looks. reply.pairedRelay
    # is the relay the pairing link carried ('' none), and one that is not
    # reply.relay means the phone has not heard of this one: ntfy.sh, as before,
    # until it pairs again. A pairing with no note of it is taken to be the relay's
    $keep = if ($relay -and (& $has 'pairedRelay') -and [string](ConvertTo-ChatqRelayUrl $rp.pairedRelay) -cne $relay) { $null } else { $relay }
    $hours = Get-ChatqReplyHours $Cfg
    $wanted = (& $has 'on') -and $rp.on -eq $true
    $paired = [bool]($null -ne $master -and $master.Length -eq 32)
    $pairId = $null
    $pairUntil = $null
    if ((& $has 'pairing') -and $rp.pairing.id) {
        $x = ConvertTo-ChatqDate $rp.pairing.expires
        if ($x -and $x -gt (Get-Date)) { $pairId = [string]$rp.pairing.id; $pairUntil = $x }
    }
    # a mode on the ladder caps; unset, or keep, keeps the chat's own. A
    # hand edit's case and spaces are forgiven, for keep and a mode alike.
    # A word not on the ladder is taken as the strictest step that still
    # lets an edit through, acceptEdits, rather than as no cap at all
    $mm = if ((& $has 'maxMode') -and $rp.maxMode) { ([string]$rp.maxMode).Trim() } else { '' }
    $onLadder = @($script:ChatqModeLadder | Where-Object { $_ -eq $mm })[0]
    $maxMode = if (-not $mm -or $mm -eq $script:ChatqKeepMode) { $script:ChatqKeepMode } elseif ($onLadder) { [string]$onLadder } else { 'acceptEdits' }
    $on = [bool]($wanted -and $topic -and ($paired -or $pairUntil))
    # reply.trustJoin: a pairing push that went through Join alone pairs its
    # first answer (reply.pairing.joinOnly, written once it went out). Read
    # live, so switching it off mid-pairing goes back to the code at once.
    $trustJoin = [bool]((& $has 'trustJoin') -and $rp.trustJoin -eq $true)
    $pairTrusted = [bool]($pairId -and $trustJoin -and $rp.pairing.PSObject.Properties['joinOnly'] -and $rp.pairing.joinOnly -eq $true)
    # a pairing shown as a QR code (chatnotify -Pair -Qr), not sent as a push
    $pairQr = [bool]($pairId -and $rp.pairing.PSObject.Properties['qr'] -and $rp.pairing.qr -eq $true)
    # the PC -> phone channel's settings (src/phone-down.ps1)
    $ds = Get-ChatqDownSettings $rp $master
    [pscustomobject]@{
        On = $on; Wanted = [bool]$wanted; Chosen = [bool](& $has 'on'); Ready = [bool]$topic; Paired = $paired; Links = [bool]($on -and $paired)
        Topic = $topic; Key = $key; Master = $master; Server = $server; Relay = $relay; Keep = $keep; Page = $page; Hours = $hours
        Phone = $(if (& $has 'phone') { [string]$rp.phone } else { $null })
        PairedAt = $(if (& $has 'pairedAt') { ConvertTo-ChatqDate $rp.pairedAt } else { $null })
        PairId = $pairId; PairUntil = $pairUntil; MaxMode = $maxMode
        TrustJoin = $trustJoin; PairTrusted = $pairTrusted; PairQr = $pairQr
        Full = $ds.Full; FullMax = $ds.FullMax; Compose = $ds.Compose; NewMode = $ds.NewMode; Listen = $ds.Listen; DownPerDay = $ds.DownPerDay; DownTopic = $ds.DownTopic
        Tunnel = $ds.Tunnel
    }
}

function Test-ChatqPhoneEvent {
    # config phoneEvents: which events reach the phone. Absent means all;
    # 'test', 'reply' and 'pair' always go - they answer something just done.
    param($Cfg, [string]$Event)
    if ($Event -in 'test', 'reply', 'pair') { return $true }
    # what quiet hours held: every line of it passed this filter already
    if ($Event -eq 'summary') { return $true }
    # a run waits on it, and there is no other way to answer (src/permit.ps1)
    if ($Event -eq 'permission') { return $true }
    if (-not ($Cfg -and $Cfg.PSObject.Properties['phoneEvents'] -and $null -ne $Cfg.phoneEvents)) { return $true }
    return ($Event -in @($Cfg.phoneEvents))
}

#endregion

#region phone: pairing -----------------------------------------------------------

function Test-ChatqLinkChannel {
    # Can any phone channel carry a link a tap opens? Join always can; ntfy
    # only over https (Send-ChatqNtfy leaves the link out otherwise); your
    # command when it is given the link (Test-ChatqCommandLinks); Web Push
    # can too, but not the pairing link (-NoPush): pairing drops its phones.
    param($Cfg, [switch]$NoPush)
    if (-not $Cfg) { $Cfg = Get-ChatqConfig }
    if (-not $NoPush -and (Test-ChatqPushReady $Cfg)) { return $true }
    if ($Cfg.PSObject.Properties['join'] -and $Cfg.join -and $Cfg.join.apiKey -and $Cfg.join.device) { return $true }
    if (Test-ChatqCommandLinks $Cfg) { return $true }
    if ($Cfg.PSObject.Properties['ntfy'] -and $Cfg.ntfy -and $Cfg.ntfy.topic) {
        $server = if ($Cfg.ntfy.server) { [string]$Cfg.ntfy.server } else { 'https://ntfy.sh' }
        return ($server -match '^https://')
    }
    return $false
}

function Test-ChatqPhoneChannel {
    # Is any phone channel set up at all: Join, ntfy, Web Push, or your command when
    # it carries the reply link and so goes where they go (Send-ChatqAlert)
    param($Cfg)
    if (-not $Cfg) { $Cfg = Get-ChatqConfig }
    return [bool](($Cfg.PSObject.Properties['join'] -and $Cfg.join) -or ($Cfg.PSObject.Properties['ntfy'] -and $Cfg.ntfy) -or (Test-ChatqPushReady $Cfg) -or (Test-ChatqCommandLinks $Cfg))
}

# Forget and Cancel (chatnotify -Forget, -CancelPair; the setup window's ops
# forget and cancel). Lock order, as Set-ChatqNotifyConfig and
# Start-ChatqReplyPairing keep it: config.json's lock (Lock-ChatqConfig) is
# taken, read, edited, saved and released first; only then replies.json
# (Use-ChatqReplyState), only then any reset. No two locks are ever held at
# once, and nothing that resets, sends or waits runs inside config.json's.

#endregion

#region phone: the pairing link as a QR code --------------------------------------
# chatnotify -Pair -Qr: the pairing link of Get-ChatqPairLink, drawn in the
# console for the phone's camera instead of sent as a push. A QR encoder of
# our own, since nothing may be downloaded and no Rust crate for it is in the
# tree: byte mode, error correction L (a screen takes no print damage), the
# versions 1 to 20 (858 bytes), a quiet zone of 4. Held to a known encoder's
# symbols bit for bit by tests/fixtures/qr-vector.json (make-qr-vector.py).

# per version 1..20, index 0 unused: error correction codewords per block,
# blocks, all codewords - the data ones are what is left (ISO 18004, level L)
$script:ChatqQrEcc = @(0, 7, 10, 15, 20, 26, 18, 20, 24, 30, 18, 20, 24, 26, 30, 22, 24, 28, 30, 28, 28)
$script:ChatqQrBlocks = @(0, 1, 1, 1, 1, 1, 2, 2, 2, 2, 4, 4, 4, 4, 4, 6, 6, 6, 6, 7, 8)
$script:ChatqQrRaw = @(0, 26, 44, 70, 100, 134, 172, 196, 242, 292, 346, 404, 466, 532, 581, 655, 733, 815, 901, 991, 1085)
# the centres of the alignment patterns, as the standard's table has them
$script:ChatqQrAlign = @('', '', '6 18', '6 22', '6 26', '6 30', '6 34', '6 22 38', '6 24 42', '6 26 46', '6 28 50', '6 30 54', '6 32 58', '6 34 62',
    '6 26 46 66', '6 26 48 70', '6 26 50 74', '6 30 54 78', '6 30 56 82', '6 30 58 86', '6 34 62 90')
$script:ChatqQrMaxVersion = 20
$script:ChatqQrMaxBytes = 858
# GF(256) with the polynomial 0x11D, for the Reed-Solomon codes
$script:ChatqQrExp = New-Object 'int[]' 512
$script:ChatqQrLog = New-Object 'int[]' 256
$qrX = 1
for ($qrI = 0; $qrI -lt 255; $qrI++) {
    $script:ChatqQrExp[$qrI] = $qrX
    $script:ChatqQrLog[$qrX] = $qrI
    $qrX = $qrX -shl 1
    if ($qrX -band 0x100) { $qrX = $qrX -bxor 0x11D }
}
for ($qrI = 255; $qrI -lt 512; $qrI++) { $script:ChatqQrExp[$qrI] = $script:ChatqQrExp[$qrI - 255] }
Remove-Variable qrX, qrI

# the console seam of Test-ChatqQrConsole (tests): a scriptblock that gives
# @{ Redirected; Width; Height; Wide }, in place of the real console
$script:ChatqQrConsoleSeam = $null

#endregion

#region phone: the reply registry ------------------------------------------------
# data/replies.json: every alert that can be answered, what it was about, the
# nonces already used, and where polling got to. Its own file, not state.json
# - the watcher rewrites that one whole. The watcher and a shell sending an
# alert both change it, always through Use-ChatqReplyState.

function Get-ChatqReplyState {
    # As hashtables, dates as UTC strings whichever PowerShell read them -
    # pwsh 7 hands ISO strings back as [datetime]. A missing file is a fresh
    # state; one that is there but cannot be read throws, so that nothing
    # ever saves a fresh state over it and wipes the nonces already used.
    $s = @{ openUntil = $null; since = $null; lastId = $null; lastPolledAt = $null; lastReplyAt = $null; alerts = @{}; seen = @{}; refused = @{}; pairCandidates = @() }
    Initialize-ChatqBoardState $s
    if (-not (Test-Path -LiteralPath $script:ChatqReplyPath)) { return $s }
    $j = $null
    $err = $null
    for ($try = 1; $try -le 3; $try++) {
        try {
            $raw = [System.IO.File]::ReadAllText($script:ChatqReplyPath, (New-Object System.Text.UTF8Encoding $false))
            if (-not $raw.Trim()) { return $s }
            $j = $raw | ConvertFrom-Json
            $err = $null
            break
        }
        catch [System.IO.FileNotFoundException] { return $s }
        catch { $err = $_.Exception.Message; Start-Sleep -Milliseconds 100 }
    }
    if ($err -or -not $j) { throw "data/replies.json could not be read: $err" }
    $iso = { param($v) $x = ConvertTo-ChatqDate $v; if ($x) { $x.ToUniversalTime().ToString('o') } else { $null } }
    $s.openUntil = & $iso $j.openUntil
    $s.lastPolledAt = & $iso $j.lastPolledAt
    $s.lastReplyAt = & $iso $j.lastReplyAt
    if ($j.since -as [int64]) { $s.since = [int64]$j.since }
    if ($j.lastId) { $s.lastId = [string]$j.lastId }
    if ($j.alerts) {
        foreach ($p in $j.alerts.PSObject.Properties) {
            $a = $p.Value
            if (-not $a) { continue }
            # a seq or a use count that is no number reads as one not
            # there ($null, 0): an [int] that threw would stop every reply
            $e = @{
                at = & $iso $a.at; expires = & $iso $a.expires; event = [string]$a.event
                jobId = $(if ($a.jobId) { [string]$a.jobId } else { $null }); seq = $(if ($a.seq) { $a.seq -as [int] } else { $null })
                sessionId = $(if ($a.sessionId) { [string]$a.sessionId } else { $null }); provider = $(if ($a.provider) { [string]$a.provider } else { $null })
                title = $(if ($a.title) { [string]$a.title } else { $null }); uses = [int]($a.uses -as [int])
                path = $(if ($a.path) { [string]$a.path } else { $null }); cwd = $(if ($a.cwd) { [string]$a.cwd } else { $null })
            }
            # home only when the entry says: $null there is the default
            # config dir, which is not the same as not knowing
            if ($a.PSObject.Properties['home']) { $e['home'] = $(if ($a.home) { [string]$a.home } else { $null }) }
            # about a chat you run yourself, not a chatq job (Update-ChatqLiveAlerts)
            if ($a.PSObject.Properties['live'] -and $a.live -eq $true) { $e['live'] = $true }
            # a usage alert's kind: a soon one can be answered with Send now
            if ($a.PSObject.Properties['usage'] -and $a.usage) { $e['usage'] = [string]$a.usage }
            # a permission request's: what an answer must match (src/permit.ps1)
            if ($a.PSObject.Properties['permit'] -and $a.permit) { $e['permit'] = ConvertFrom-ChatqPermitEntry $a.permit }
            # the job and the moment the alert showed (Get-ChatqMovedOn)
            if ($a.PSObject.Properties['mark'] -and $a.mark) { $e['mark'] = [string]$a.mark }
            if ($a.PSObject.Properties['seen'] -and $a.seen) { $e['seen'] = & $iso $a.seen }
            if ($a.PSObject.Properties['len'] -and $null -ne ($a.len -as [int64])) { $e['len'] = [int64]$a.len }
            $s.alerts[$p.Name] = $e
        }
    }
    if ($j.seen) { foreach ($p in $j.seen.PSObject.Properties) { $s.seen[$p.Name] = & $iso $p.Value } }
    if ($j.refused) { foreach ($p in $j.refused.PSObject.Properties) { $s.refused[$p.Name] = & $iso $p.Value } }
    # the answers to a pairing, waiting for their code to be confirmed
    if ($j.pairCandidates) {
        $s.pairCandidates = @(foreach ($c in @($j.pairCandidates)) {
                if (-not ($c -and $c.id -and $c.pid -and $c.d)) { continue }
                @{
                    id = [string]$c.id; pid = [string]$c.pid; d = $c.d; label = [string]$c.label; code = [string]$c.code
                    at = & $iso $c.at; expires = & $iso $c.expires
                }
            })
    }
    # the PC -> phone channel's own fields (src/phone-down.ps1)
    Read-ChatqBoardState $s $j
    return $s
}

function Save-ChatqReplyState {
    # Pruned on every write: alerts past their expiry, refusals older than
    # the hour that rate-limits them, pairing answers past their pairing's
    # expiry, and never more than 200 alerts, the oldest going first. A
    # spent nonce goes only once nothing could take its message again: older
    # than any alert still out (a reply comes after its alert), and older
    # than twice the timestamp window - a phone clock ahead by the whole
    # window stretches it that far. -Hours is reply.hours, as the timestamp
    # check uses it. Throws when it cannot save. Only Use-ChatqReplyState
    # calls it, holding the lock.
    param($State, [double]$Hours = 12)
    $now = (Get-Date).ToUniversalTime()
    $alerts = [ordered]@{}
    $live = @($State.alerts.GetEnumerator() | Where-Object {
            $x = ConvertTo-ChatqDate $_.Value.expires
            $x -and $x.ToUniversalTime() -gt $now
        } | Sort-Object { [string]$_.Value.at } | Select-Object -Last 200)
    foreach ($e in $live) {
        $a = $e.Value
        $o = [ordered]@{
            at = $a.at; expires = $a.expires; event = $a.event; jobId = $a.jobId; seq = $a.seq
            sessionId = $a.sessionId; provider = $a.provider; title = $a.title; uses = [int]$a.uses; path = $a.path; cwd = $a.cwd
        }
        if ($a.ContainsKey('home')) { $o['home'] = $a['home'] }
        if ($a.ContainsKey('live') -and $a['live']) { $o['live'] = $true }
        if ($a.ContainsKey('usage') -and $a['usage']) { $o['usage'] = [string]$a['usage'] }
        if ($a.ContainsKey('permit') -and $a['permit']) { $o['permit'] = ConvertTo-ChatqPermitEntry $a['permit'] }
        if ($a.ContainsKey('mark') -and $a['mark']) { $o['mark'] = [string]$a['mark'] }
        if ($a.ContainsKey('seen') -and $a['seen']) { $o['seen'] = $a['seen'] }
        if ($a.ContainsKey('len') -and $null -ne $a['len']) { $o['len'] = [int64]$a['len'] }
        $alerts[$e.Key] = $o
    }
    $seen = [ordered]@{}
    $cut = $now.AddSeconds(-2 * ($Hours * 3600 + 600))
    foreach ($e in $live) {
        $x = ConvertTo-ChatqDate $e.Value.at
        if ($x -and $x.ToUniversalTime().AddMinutes(-10) -lt $cut) { $cut = $x.ToUniversalTime().AddMinutes(-10) }
    }
    foreach ($e in $State.seen.GetEnumerator()) {
        $x = ConvertTo-ChatqDate $e.Value
        if ($x -and $x.ToUniversalTime() -gt $cut) { $seen[$e.Key] = $e.Value }
    }
    $refused = [ordered]@{}
    if ($State.refused) {
        foreach ($e in $State.refused.GetEnumerator()) {
            $x = ConvertTo-ChatqDate $e.Value
            if ($x -and $x.ToUniversalTime() -gt $now.AddHours(-1)) { $refused[$e.Key] = $e.Value }
        }
    }
    $cands = @(foreach ($c in @($State.pairCandidates)) {
            if (-not $c) { continue }
            $x = ConvertTo-ChatqDate $c.expires
            if (-not ($x -and $x.ToUniversalTime() -gt $now)) { continue }
            [ordered]@{ id = $c.id; pid = $c.pid; d = $c.d; label = $c.label; code = $c.code; at = $c.at; expires = $c.expires }
        })
    # the PC -> phone channel's own, pruned (src/phone-down.ps1)
    $bs = Get-ChatqBoardState $State $now
    Save-ChatqJson -Private $script:ChatqReplyPath ([ordered]@{
            openUntil = $State.openUntil; since = $State.since; lastId = $State.lastId
            lastPolledAt = $State.lastPolledAt; lastReplyAt = $State.lastReplyAt; alerts = $alerts; seen = $seen; refused = $refused
            pairCandidates = $cands
            picks = $bs.Picks; standing = $bs.Standing; compose = $bs.Compose; down = $bs.Down; downSent = $bs.DownSent; composeRefusedAt = $bs.RefusedAt; hotUntil = $bs.HotUntil
        })
}

function Use-ChatqReplyState {
    <#
    Every change to data/replies.json goes through here. The watcher and a
    shell - or the setup dialog - both write it, and two plain read-then-save
    writers would let one put back what the other just recorded: a spent
    nonce, where polling got to, a use counted. Then one reply runs twice.
    So data/replies.lock is held with no sharing from the read to the save
    (waiting up to 3 s for it). The block gets the state as a hashtable,
    changes it in place, and what it outputs is returned. Throws when the
    lock cannot be had, the file cannot be read or the save fails: the
    caller decides what that means, and never acts as if it had been saved.
    Nothing that sends or waits on the network belongs inside the block.
    #>
    # odd names on purpose: the block runs in a scope below this one and sees
    # these, and would see them instead of its caller's variables of the
    # same name
    param([scriptblock]$ReplyStateBlock, [double]$ReplyStateHours = 0)
    # reply.hours as configured when the caller does not say: pruning with
    # any other number drops nonces the timestamp check would still let by
    if ($ReplyStateHours -le 0) { $ReplyStateHours = Get-ChatqReplyHours }
    $replyStateLock = Open-ChatqLock $script:ChatqReplyLockPath
    if (-not $replyStateLock) { throw 'data/replies.lock is held by another process' }
    try {
        $replyStateNow = Get-ChatqReplyState
        $replyStateLastId = $replyStateNow.lastId
        $replyStateOut = & $ReplyStateBlock $replyStateNow
        # lastId is where ntfy.sh is asked from: the relay's ids mean nothing there
        if (Test-ChatqKeptId $replyStateNow.lastId) { $replyStateNow.lastId = $replyStateLastId }
        Save-ChatqReplyState $replyStateNow $ReplyStateHours
        return $replyStateOut
    }
    finally { $replyStateLock.Dispose() }
}

function Get-ChatqReplyHours {
    # reply.hours, or 12 - read without opening any secret, for every save
    param($Cfg)
    try {
        if (-not $Cfg) { $Cfg = Get-ChatqConfig }
        $rp = if ($Cfg.PSObject.Properties['reply']) { $Cfg.reply } else { $null }
        if ($rp -and $rp.PSObject.Properties['hours'] -and ($rp.hours -as [double]) -gt 0) { return [double]$rp.hours }
    }
    catch {}
    return 12
}

function Get-ChatqReplyLink {
    # The page, told which alert this is and what it is about - nothing
    # secret: the key is on the phone, the topic too. i= tells the page which
    # of the pairings it holds sent this alert (Get-ChatqPickTag): trusted by
    # nobody, it only chooses among keys already on the phone, and is left
    # out when there is no key to make it from. x=1 marks an alert
    # about no chat, where the page offers no prompt box; j=live one about a
    # chat you run yourself, where it offers Send and Status. -TitleChars 0
    # leaves the chat's title out, for a Join URL that will not fit otherwise.
    # w=1 marks a usage alert about a reset coming, where the page offers
    # Send now - trusted by nobody: the watcher goes by the registry.
    # -Card: a permission request's sealed card, as r= (src/permit.ps1) -
    # sealed for the phone, so nothing on the way can read it.
    # -Full: the whole answer went to the down topic (Send-ChatqReplyText):
    # f=1, and o= the alert's time in unix seconds, which tells the page how
    # far back to look for it.
    # -Status: the alert's footer (Get-ChatqAlertFooter), as s= - usage and
    # the chats at work, shown under the title
    # The title is the page's big heading, so it gets the board's 60
    # characters (Format-ChatTitle), marked when cut; Get-ChatqJoinUrl drops
    # c= whole when the URL would not fit.
    param($Rc, [string]$Aid, [string]$Event, $Job, [int]$TitleChars = 60,
        [string]$UsageKind, [string]$Card, [switch]$Full, [int64]$At = 0, [string]$Status)
    $t = if ($Job -and $Job.title) { [string]$Job.title } else { '' }
    $t = Limit-ChatqText $t $TitleChars -Ellipsis
    $pick = Get-ChatqPickTag $Rc.Master $Aid
    $q = [ordered]@{ v = '2'; a = $Aid }
    if ($pick) { $q['i'] = $pick }
    $q['e'] = $Event
    $q += [ordered]@{
        n = $(if ($Job -and $Job.seq) { [string]$Job.seq } else { '' }); c = $t
        p = $(if ($Job -and $Job.provider) { [string]$Job.provider } else { '' })
        j = $(if ($Job -and $Job.state) { [string]$Job.state } else { '' })
    }
    if (-not ($Job -and $Job.sessionId)) { $q['x'] = '1' }
    if ($UsageKind -eq 'soon') { $q['w'] = '1' }
    if ($Card) { $q['r'] = $Card }
    if ($Full) { $q['f'] = '1'; if ($At -gt 0) { $q['o'] = [string]$At } }
    if ($Status) { $q['s'] = $Status }
    return $Rc.Page + '#' + (($q.GetEnumerator() | ForEach-Object { $_.Key + '=' + (ConvertTo-ChatqUriPart $_.Value) }) -join '&')
}

function New-ChatqReplyAlert {
    <#
    One alert that can be answered: a fresh id in the registry, with what it
    is about, and the link to put in it. $null when replies are off or no
    phone is paired - and when the registry cannot be written, since a link
    whose alert is not registered could only ever say "expired". -Permit
    and -Card: a permission request's (src/permit.ps1) - the card's
    plaintext, sealed here for the phone under this alert's own id.
    -UsageKind: a usage alert's kind, kept in the entry (usage).
    What the phone is shown is kept too, for Get-ChatqMovedOn: the job as it
    is now (mark, Get-ChatqJobMark), and -SeenAt, when the alert's words are
    older than the alert - one the outbox held (seen).
    #>
    param([string]$Event, $Job, $Rc, [string]$UsageKind,
        $Permit, [string]$Card, $SeenAt, [string]$Status)
    if (-not $Rc) { $Rc = Get-ChatqReplyConfig }
    if (-not $Rc.Links) { return $null }
    $aid = New-ChatqRandomName 10
    $now = (Get-Date).ToUniversalTime()
    $e = @{
        at = $now.ToString('o'); expires = $now.AddHours($Rc.Hours).ToString('o'); event = $Event
        jobId = $(if ($Job -and $Job.id) { [string]$Job.id } else { $null })
        seq = $(if ($Job -and $Job.seq) { [int]$Job.seq } else { $null })
        sessionId = $(if ($Job -and $Job.sessionId) { [string]$Job.sessionId } else { $null })
        provider = $(if ($Job -and $Job.provider) { [string]$Job.provider } else { $null })
        title = $(if ($Job -and $Job.title) { [string]$Job.title } else { $null })
        path = $(if ($Job -and $Job.path) { [string]$Job.path } else { $null })
        cwd = $(if ($Job -and $Job.cwd) { [string]$Job.cwd } else { $null })
        uses = 0
    }
    # the chat's config dir, for a prompt sent after its job is gone
    if ($Job -and $Job.sessionId) { $e['home'] = $(if ($Job.home) { [string]$Job.home } else { $null }) }
    # a chat you run yourself: no job to retry, skip or stop (Invoke-ChatqReply)
    if (Get-ChatField $Job 'live') { $e['live'] = $true }
    $mark = Get-ChatqJobMark $Job
    if ($mark) { $e['mark'] = $mark }
    $seen = ConvertTo-ChatqDate $SeenAt
    if ($seen -and $seen.ToUniversalTime() -lt $now) { $e['seen'] = $seen.ToUniversalTime().ToString('o') }
    # the transcript's length now: what is written after it is the chat going
    # on. Not for words older than the push - the file grew since them.
    elseif ($e.path) { try { $fi = [System.IO.FileInfo]::new([string]$e.path); if ($fi.Exists) { $e['len'] = [int64]$fi.Length } } catch {} }
    # which usage alert: Invoke-ChatqReplyWake goes by this, never by the link
    if ($UsageKind) { $e['usage'] = $UsageKind }
    if ($Permit) { $e['permit'] = $Permit }
    $sealed = if ($Card) { Protect-ChatqPermitCard -Master $Rc.Master -Aid $aid -Card $Card } else { '' }
    try { $null = Use-ChatqReplyState { param($st) $st.alerts[$aid] = $e } $Rc.Hours }
    catch { return $null }
    # UsageKind, Card and Status kept with it: a link made again after the
    # whole answer went (Update-ChatqReplyFull) keeps its w=, r= and s=
    [pscustomobject]@{ Aid = $aid; Link = (Get-ChatqReplyLink $Rc $aid $Event $Job -UsageKind $UsageKind -Card $sealed -Status $Status); UsageKind = $UsageKind; Card = $sealed; Status = $Status }
}

function Open-ChatqReplyWindow {
    # An alert that can be answered went out: the watcher listens until it
    # expires - or longer, when an earlier one is out longer still (a smaller
    # reply.hours set since must not cut an older link off). A window that
    # had shut starts polling a minute back, not from whatever the topic
    # still holds from before. Throws when the state cannot be saved.
    param($Rc)
    if (-not $Rc) { $Rc = Get-ChatqReplyConfig }
    $hours = $Rc.Hours
    $null = Use-ChatqReplyState {
        param($st)
        $now = Get-Date
        $until = ConvertTo-ChatqDate $st.openUntil
        if (-not $until -or $until -le $now) {
            $st.since = [DateTimeOffset]::UtcNow.ToUnixTimeSeconds() - 60
            $st.lastId = $null
        }
        $want = $now.AddHours($hours)
        if (-not $until -or $until -lt $want) { $st.openUntil = $want.ToUniversalTime().ToString('o') }
    } $hours
}

function Test-ChatqReplyOpen {
    # Is the watcher to keep listening? Replies on, a phone paired or a
    # pairing waiting for one, and an alert out that can still be answered.
    # Cheap - asked on every pass of the watcher's loop - so the secrets are
    # only looked for, not opened.
    param($Cfg)
    try {
        if (-not $Cfg) { $Cfg = Get-ChatqConfig }
        $rp = if ($Cfg.PSObject.Properties['reply']) { $Cfg.reply } else { $null }
        if (-not ($rp -and $rp.on -eq $true -and $rp.topic)) { return $false }
        if (-not $rp.key) {
            $x = if ($rp.pairing) { ConvertTo-ChatqDate $rp.pairing.expires } else { $null }
            if (-not ($x -and $x -gt (Get-Date))) { return $false }
        }
        $st = Read-ChatqJson $script:ChatqReplyPath
        $u = if ($st) { ConvertTo-ChatqDate $st.openUntil } else { $null }
        # or listening all the time: reply.listen always, a phone paired, and
        # no stop since the shell or the overlay last started it
        if ($rp.key -and [string](Get-ChatField $rp 'listen') -eq 'always' -and $st -and (Get-ChatField $st 'standing') -eq $true) { return $true }
        return [bool]($u -and $u -gt (Get-Date))
    }
    catch { return $false }
}

#endregion

#region phone: polling and acting ------------------------------------------------

function Write-ChatqReplyLog {
    # The watcher's log and a log of its own, which is what to read when a
    # reply seemed to go nowhere. One line each, whatever the text holds:
    # an error message with a line break must not pass for a second entry.
    param([string]$Text)
    $Text = $Text -replace '[\r\n]+', ' '
    Write-ChatqWatchLog "phone: $Text"
    try {
        Add-ChatqLogLine 'replies.log' $Text
    }
    catch {}
}

function Get-ChatqJobMark {
    # A job as an alert or a board handle showed it, in one string: how many
    # times it ran, its state, when it last ended - as epoch ms, which the
    # JSON of replies.json keeps as it is, where pwsh 7 would read an ISO
    # string back as a date. $null for no job, or a chat's stand-in for one.
    param($Job)
    if (-not $Job -or -not (Get-ChatField $Job 'id')) { return $null }
    $end = ConvertTo-ChatOverlayMs (ConvertTo-ChatqDate (Get-ChatField $Job 'endedAt'))
    return "$([int](Get-ChatField $Job 'attempts'))|$([string](Get-ChatField $Job 'state'))|$end"
}

function Format-ChatqTimeLeft {
    # 3d4h, 2h10m, 25m: the time until $Until, up to the next minute;
    # $null when there is no such time or it has passed
    param($Until, [datetime]$Now = (Get-Date))
    if (-not $Until -or $Until -le $Now) { return $null }
    $t = [TimeSpan]::FromMinutes([Math]::Ceiling(($Until - $Now).TotalMinutes))
    if ($t.Days) { return "$($t.Days)d$($t.Hours)h" }
    if ($t.Hours) { return "$($t.Hours)h$($t.Minutes)m" }
    return "$($t.Minutes)m"
}

#endregion

#region phone: chats you run yourself ------------------------------------------
# The watcher alerts about what it runs, and nothing else: a chat driven in
# VS Code or a terminal never passes through chatq, so the phone never heard
# that one of those waited on you or finished - a Join set up and never a
# push. The overlay reads every open chat's state each pass anyway, and
# tells the phone from there (Update-ChatqLiveAlerts): only while you are
# known to be away, and never from the overlay's own thread - an alert is
# written to data/outbox and a hidden process sends it (Send-ChatqOutbox),
# as Send-ChatqAlert sends any.

function Write-ChatqOutboxLog {
    # data/logs/outbox.log, rolled at 1 MB: what the sender did with each alert
    param([string]$Text)
    try {
        Add-ChatqLogLine 'outbox.log' ($Text -replace '[\r\n]+', ' ')
    }
    catch {}
}

#endregion
