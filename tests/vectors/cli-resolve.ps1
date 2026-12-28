# tests/vectors/cli-resolve.ps1: native/vectors/cli-resolve.json, which chat
# a typed target means (Resolve-ChatqTarget, which
# native/overlay/cli/src/cmd/resolve.rs answers for chatchanges and replays).
#
# input {cwd, target, [allProjects], chats (cli-find.ps1's)} -> the chat's id,
# or why there is none.

function Invoke-NvCrs($In, [string]$Data) {
    $clock = Get-NvCfdClock
    $now = [datetime]::Parse($clock.now, $script:NvInv, [System.Globalization.DateTimeStyles]::RoundtripKind).ToLocalTime()
    $rows = New-NvCfdRows $In $Data $now
    function Sync-ChatIndex { param([string[]]$Provider, [switch]$Force) $rows }
    $scope = ${function:Get-ChatProjectScope}
    function Get-ChatProjectScope { & $scope ([string]$In.cwd) }
    $res = Resolve-ChatqTarget -Target ([string]$In.target) -AllProjects:(Get-NvHas $In 'allProjects')
    if ($res.Error) { return [string]$res.Error }
    return [string]$res.Row.Id
}

Register-NvVector 'cli-resolve' 'a typed target''s chat: Resolve-ChatqTarget: native/overlay/cli/src/cmd/resolve.rs (tests/vectors/cli-resolve.ps1)' -Cases {
    $hangul = U '\uCE74\uB4DC \uB9AC\uB354\uB97C \uACE0\uCCD0'
    $nfd = $hangul.Normalize([System.Text.NormalizationForm]::FormD)
    $chats = @(
        (New-NvCfdChat 'r/old.jsonl' 'Fix the brownout' @{ id = 'facade11-0000'; ago = 500000 }),
        (New-NvCfdChat 'r/new.jsonl' 'Brownout on boot, again' @{ id = 'facade22-0000'; ago = 100000; first = @('the board resets') }),
        (New-NvCfdChat 'r/long.jsonl' 'A very long title the index has clipped...' @{ id = 'beef0001'; ago = 200000 }),
        (New-NvCfdChat 'r/near1.jsonl' 'radar range test' @{ id = 'aaaa0001'; ago = 1000; first = @('measure the distance'); last = @('log the echo') }),
        (New-NvCfdChat 'r/near2.jsonl' 'radar page layout' @{ id = 'aaaa0002'; ago = 2000; first = @('css for the page'); last = @('move the header') }),
        (New-NvCfdChat 'r/hangul.jsonl' $hangul @{ id = 'cafe0001'; ago = 300000 }),
        (New-NvCfdChat 'r/copilot.jsonl' 'copilot only words' @{ id = 'c0c00001'; provider = 'copilot'; group = 'app'; ago = 50 }),
        (New-NvCfdChat 'r/gemini.jsonl' 'gemini only words' @{ id = 'dddd0001'; provider = 'gemini'; group = 'app'; ago = 60 }),
        (New-NvCfdChat 'r/other.jsonl' 'Elsewhere: the deploy script' @{ id = 'eeee0001'; group = 'D--other'; ago = 70 }),
        (New-NvCfdChat 'r/empty.jsonl' '(empty)' @{ id = 'eeee0002'; ago = 1 }))
    $n = 0
    foreach ($t in @('facade11', 'facade', 'fac', 'beef0001', 'Fix the brownout', '"brownout"', 'boot brownout', 'A very long title the index has clipped to sixty',
            'radar', $nfd, 'copilot only', 'gemini only', 'deploy script', 'nothing at all like it', ' ', 'the page')) {
        $n++
        [ordered]@{ name = "target $n"; input = [ordered]@{ cwd = 'D:\work\app'; target = $t; chats = $chats } }
    }
    [ordered]@{ name = 'no project: a miss is refused'; input = [ordered]@{ cwd = 'D:\nowhere'; target = 'zzz'; chats = $chats } }
    [ordered]@{ name = 'no project, -AllProjects guesses'; input = [ordered]@{ cwd = 'D:\nowhere'; target = 'zzz'; allProjects = $true; chats = $chats } }
    [ordered]@{ name = 'no chats'; input = [ordered]@{ cwd = 'D:\work\app'; target = 'x'; chats = @() } }
} -Expect {
    param($In, $Name)
    $data = Enter-NvData $Name
    $clock = Get-NvCfdClock
    Use-NvCulture 'en-US' { Use-NvTimeZone $clock.zone { Invoke-NvCrs $In $data } }
}
