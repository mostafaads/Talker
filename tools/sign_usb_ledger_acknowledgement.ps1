#requires -Version 7.2
[CmdletBinding()]
param(
    [Parameter(Mandatory)]
    [string] $LedgerDb,
    [Parameter(Mandatory)]
    [string] $ReceiptDb,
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
$ledgerPath = (Resolve-Path -LiteralPath $LedgerDb).Path
$receiptPath = (Resolve-Path -LiteralPath $ReceiptDb).Path
$archivePath = (Resolve-Path -LiteralPath $ArchiveDb).Path
$key = Get-TalkerUsbSigningKey -Certificate $SigningCertificate
try {
    $keyId = Get-TalkerUsbKeyId -SubjectPublicKeyInfo $key.ExportSubjectPublicKeyInfo()
    $lookupArgs = @(
        '-m', 'desktop.ledger_archive', '--ledger-db', $ledgerPath, '--receipt-db', $receiptPath,
        '--archive-db', $archivePath, '--acknowledge-transfer', $TransferId.ToString('D'), '--key-id', $keyId
    )
    Push-Location -LiteralPath (Split-Path -Parent $PSScriptRoot)
    try {
        $payload = python @lookupArgs
    } finally {
        Pop-Location
    }
    New-TalkerUsbSignedEnvelope -Key $key -Domain 'Talker USB ledger acknowledgement v1' -Payload $payload
} finally {
    $key.Dispose()
}
