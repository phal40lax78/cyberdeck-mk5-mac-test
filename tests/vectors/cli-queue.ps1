# tests/vectors/cli-queue.ps1: native/vectors/cli-queue.json, what chatq
# reads from the prompt file its editor tab saved (Read-ChatqEditorSlot,
# which native/overlay/cli/src/cmd/chatq.rs answers), in each encoding a
# mark names. A file with no mark that is not UTF-8 is not here: PowerShell
# queued U+FFFD for it, chatq-cli reads it in the system's code page or
# refuses it.
#
# input {bytes} -> the prompt, or null where nothing is queued.

Register-NvVector 'cli-queue' 'the prompt read from an editor tab''s file: Read-ChatqEditorSlot: native/overlay/cli/src/cmd/chatq.rs (tests/vectors/cli-queue.ps1)' -Cases {
    $head = "<!-- chatq: #1 'a chat'`r`n     save and close -->`r`n`r`n"
    $text = $head + (U 'fix the build \uD55C\uAE00 \uD83D\uDE00') + "`r`nand the tests`r`n"
    $plain = New-Object System.Text.UTF8Encoding $false
    $marked = New-Object System.Text.UTF8Encoding $true
    foreach ($c in @(
            , @('UTF-8', $plain, $text)
            , @('UTF-8 with its mark', $marked, $text)
            , @('UTF-16 with its mark', [System.Text.Encoding]::Unicode, $text)
            , @('UTF-16 big-endian with its mark', [System.Text.Encoding]::BigEndianUnicode, $text)
            , @('UTF-32 with its mark', [System.Text.Encoding]::UTF32, $text)
            , @('no header', $plain, "  just words`n`n")
            , @('the header alone', $plain, $head)
            , @('the header alone, in UTF-16', [System.Text.Encoding]::Unicode, $head)
            , @('a comment that is not the header stays', $plain, "<!-- keep -->`nwords")
        )) {
        $bytes = @($c[1].GetPreamble()) + @($c[1].GetBytes([string]$c[2]))
        [ordered]@{ name = $c[0]; input = [ordered]@{ bytes = [int[]]$bytes } }
    }
    [ordered]@{ name = 'an empty file'; input = [ordered]@{ bytes = @() } }
} -Expect {
    param($In, $Name)
    $data = Enter-NvData $Name
    $path = Join-Path $data 'slot.md'
    [IO.File]::WriteAllBytes($path, [byte[]]@($In.bytes | ForEach-Object { $_ }))
    Read-ChatqEditorSlot ([pscustomobject]@{ Path = $path; Dir = (Join-Path $data 'slot') }) 6>$null
}
