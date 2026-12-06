#requires -Version 7.2
[CmdletBinding()]
param(
    [Parameter(Mandatory)]
    [System.Security.Cryptography.X509Certificates.X509Certificate2] $SigningCertificate,
    [Parameter(Mandatory)]
    [string] $OutputDirectory
)

$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'usb_archive_signing_key.ps1')

$directory = Get-Item -LiteralPath $OutputDirectory
if ($directory -isnot [System.IO.DirectoryInfo]) {
    throw 'Choose an existing filesystem directory for the identity file.'
}
$destination = Join-Path $directory.FullName 'desktop-identity.json'
$staging = Join-Path $directory.FullName ('.talker-identity-' + [guid]::NewGuid().ToString('N'))
$key = Get-TalkerUsbSigningKey -Certificate $SigningCertificate
try {
    # Exercise the selected private key without exporting it or signing a receipt.
    $probe = [System.Text.Encoding]::ASCII.GetBytes('Talker USB identity capability v1')
    $null = $key.SignData($probe, [System.Security.Cryptography.HashAlgorithmName]::SHA256)
    $spki = $key.ExportSubjectPublicKeyInfo()
    $keyId = Get-TalkerUsbKeyId -SubjectPublicKeyInfo $spki
    $identity = [ordered] @{
        type = 'talker.usb.identity.v1'
        spki_b64 = [Convert]::ToBase64String($spki)
        key_id = $keyId
    } | ConvertTo-Json -Compress
    [System.IO.File]::WriteAllText($staging, $identity)
    [System.IO.File]::Move($staging, $destination)
    $display = $keyId -replace '(.{4})(?=.)', '$1 '
    Write-Output "SHA-256 fingerprint: $display"
} finally {
    $key.Dispose()
    [System.IO.File]::Delete($staging)
}
