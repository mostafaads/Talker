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
$archivePath = (Resolve-Path -LiteralPath $ArchiveDb).Path
$key = [System.Security.Cryptography.X509Certificates.ECDsaCertificateExtensions]::GetECDsaPrivateKey($SigningCertificate)
try {
    if ($null -eq $key -or $key.ExportParameters($false).Curve.Oid.Value -ne '1.2.840.10045.3.1.7') {
        throw 'The paired desktop signing certificate needs a P-256 private key.'
    }
    $keyId = [Convert]::ToHexString(
        [System.Security.Cryptography.SHA256]::HashData($key.ExportSubjectPublicKeyInfo())
    ).ToLowerInvariant()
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
    if ($key) { $key.Dispose() }
}
