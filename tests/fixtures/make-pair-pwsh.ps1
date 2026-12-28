# tests/fixtures/pair-pwsh.json: a pairing's private key as src/phone.ps1
# stores it, its PKCS#1 DER as .NET exports it, and a message sealed to it by
# .NET's RSA-OAEP-SHA256, for chatq_core::rsa's tests. Run under pwsh 7:
#     pwsh -NoProfile -File tests/fixtures/make-pair-pwsh.ps1
# The key is made for the fixture and protects nothing.

$root = Split-Path (Split-Path $PSScriptRoot -Parent) -Parent
# phone.ps1 only joins its paths under this as it loads
$script:ChatqData = Join-Path $PSScriptRoot 'unused'
. (Join-Path $root 'src\phone.ps1')

$rsa = New-ChatqRsa -Bits 2048
$p = $rsa.ExportParameters($true)
$key = [ordered]@{}
foreach ($n in 'Modulus', 'Exponent', 'D', 'P', 'Q', 'DP', 'DQ', 'InverseQ') {
    $key[$n] = [Convert]::ToBase64String($p.$n)
}
$plain = 'a made-up answer'
$bytes = [Text.Encoding]::UTF8.GetBytes($plain)
$seal = {
    param($Padding)
    [Convert]::ToBase64String($rsa.Encrypt($bytes, $Padding))
}
$out = [ordered]@{
    about      = 'Made by tests/fixtures/make-pair-pwsh.ps1. A test key only.'
    key        = $key
    pkcs1      = [Convert]::ToBase64String($rsa.ExportRSAPrivateKey())
    plain      = $plain
    sealed     = & $seal ([Security.Cryptography.RSAEncryptionPadding]::OaepSHA256)
    sealedSha1 = & $seal ([Security.Cryptography.RSAEncryptionPadding]::OaepSHA1)
}
$json = ($out | ConvertTo-Json) -replace "`r`n", "`n"
[IO.File]::WriteAllText((Join-Path $PSScriptRoot 'pair-pwsh.json'), "$json`n")
