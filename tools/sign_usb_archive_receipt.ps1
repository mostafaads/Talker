#requires -Version 7.2
[CmdletBinding()]
param(
    [Parameter(Mandatory)]
    [string] $ArchiveDb,
    [Parameter(Mandatory)]
    [guid] $TransferId,
    [Parameter(Mandatory)]
    [System.Security.Cryptography.X509Certificates.X509Certificate2] $SigningCertificate
)

$ErrorActionPreference = 'Stop'
$PSNativeCommandUseErrorActionPreference = $true
. (Join-Path $PSScriptRoot 'usb_archive_signing_key.ps1')
$archivePath = (Resolve-Path -LiteralPath $ArchiveDb).Path
$key = Get-TalkerUsbSigningKey -Certificate $SigningCertificate
try {
    $keyId = Get-TalkerUsbKeyId -SubjectPublicKeyInfo $key.ExportSubjectPublicKeyInfo()
    Push-Location -LiteralPath (Split-Path -Parent $PSScriptRoot)
    try {
        $receipt = python -m desktop.usb_archive --archive-db $archivePath --receipt-for $TransferId.ToString('D')
    } finally {
        Pop-Location
    }
    $payload = '{"type":"talker.usb.receipt.v1","key_id":"' + $keyId + '","receipt":' + $receipt + '}'
    $message = [System.Text.Encoding]::UTF8.GetBytes("Talker USB receipt v1`n" + $payload)
    $signature = $key.SignData(
        $message,
        [System.Security.Cryptography.HashAlgorithmName]::SHA256,
        [System.Security.Cryptography.DSASignatureFormat]::Rfc3279DerSequence
    )
    [ordered] @{
        payload_b64 = [Convert]::ToBase64String([System.Text.Encoding]::UTF8.GetBytes($payload))
        signature_b64 = [Convert]::ToBase64String($signature)
    } | ConvertTo-Json -Compress
} finally {
    $key.Dispose()
}
