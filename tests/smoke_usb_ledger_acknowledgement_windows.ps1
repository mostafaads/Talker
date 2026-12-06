#requires -Version 7.2
param(
    [Parameter(Mandatory)][string] $LedgerDb,
    [Parameter(Mandatory)][string] $ReceiptDb,
    [Parameter(Mandatory)][string] $ArchiveDb
)

$ErrorActionPreference = 'Stop'
$repo = Split-Path -Parent $PSScriptRoot
$utf8 = [System.Text.Encoding]::UTF8
$hash = [System.Security.Cryptography.HashAlgorithmName]::SHA256
$der = [System.Security.Cryptography.DSASignatureFormat]::Rfc3279DerSequence
$domain = 'Talker USB ledger acknowledgement v1' + [char]10
$fixture = Get-Content -LiteralPath (Join-Path $PSScriptRoot 'fixtures/ledger_archive_bundle.json') -Raw |
    ConvertFrom-Json
$frozen = Get-Content -LiteralPath (Join-Path $PSScriptRoot 'fixtures/ledger_archive_acknowledgement.json') -Raw |
    ConvertFrom-Json

function Read-LedgerClaims($Envelope, [System.Security.Cryptography.ECDsa] $PublicKey) {
    $wire = $utf8.GetString([Convert]::FromBase64String($Envelope.payload_b64))
    $signature = [Convert]::FromBase64String($Envelope.signature_b64)
    if (-not $PublicKey.VerifyData($utf8.GetBytes($domain + $wire), $signature, $hash, $der)) {
        throw 'Ledger acknowledgement signature is invalid'
    }
    $claims = $wire | ConvertFrom-Json
    $keyId = [Convert]::ToHexString(
        [System.Security.Cryptography.SHA256]::HashData($PublicKey.ExportSubjectPublicKeyInfo())
    ).ToLowerInvariant()
    if ($claims.type -cne 'talker.usb.ledger.ack.v1' -or $claims.key_id -cne $keyId -or
        $claims.bundle_id -cne $fixture.bundle.bundle_id -or
        ($claims.transaction_ids -join ',') -cne ($fixture.bundle.records.transaction_id -join ',')) {
        throw 'Ledger acknowledgement claims do not match the expected bundle and membership'
    }
    foreach ($field in 'transfer_id', 'evidence_id', 'byte_count', 'sha256') {
        if ($claims.receipt.manifest.$field -cne $fixture.manifest.$field) {
            throw "Ledger acknowledgement differs from the manifest in $field"
        }
    }
    return $claims
}

function Assert-InvalidSignature($Envelope, [System.Security.Cryptography.ECDsa] $PublicKey) {
    try {
        $null = Read-LedgerClaims $Envelope $PublicKey
        throw 'Incorrectly accepted a modified or wrong-kind acknowledgement'
    } catch {
        if ($_.Exception.Message -ne 'Ledger acknowledgement signature is invalid') { throw }
    }
}

$curve = [System.Security.Cryptography.ECCurve+NamedCurves]::nistP256
$key = [System.Security.Cryptography.ECDsa]::Create($curve)
$wrongKey = [System.Security.Cryptography.ECDsa]::Create($curve)
$public = [System.Security.Cryptography.ECDsa]::Create()
$fixturePublic = [System.Security.Cryptography.ECDsa]::Create()
$request = [System.Security.Cryptography.X509Certificates.CertificateRequest]::new('CN=Talker synthetic ledger', $key, $hash)
$now = [DateTimeOffset]::UtcNow
$certificate = $request.CreateSelfSigned($now.AddMinutes(-1), $now.AddMinutes(10))
try {
    $read = 0
    $fixturePublic.ImportSubjectPublicKeyInfo([Convert]::FromBase64String($frozen.desktop_identity.spki_b64), [ref]$read)
    $fixtureClaims = Read-LedgerClaims $frozen.acknowledgement $fixturePublic
    if ($fixtureClaims.key_id -cne $frozen.desktop_identity.key_id) { throw 'Fixture identity mismatch' }

    $public.ImportSubjectPublicKeyInfo($key.ExportSubjectPublicKeyInfo(), [ref]$read)
    $common = @{
        ArchiveDb = $ArchiveDb
        TransferId = $fixture.manifest.transfer_id
        SigningCertificate = $certificate
    }
    $signer = Join-Path $repo 'tools/sign_usb_ledger_acknowledgement.ps1'
    $first = & $signer @common -LedgerDb $LedgerDb -ReceiptDb $ReceiptDb | ConvertFrom-Json
    $second = & $signer @common -LedgerDb $LedgerDb -ReceiptDb $ReceiptDb | ConvertFrom-Json
    $null = Read-LedgerClaims $first $public
    $null = Read-LedgerClaims $second $public
    if ($first.payload_b64 -cne $second.payload_b64) { throw 'Acknowledgement claims changed on replay' }

    $payload = $utf8.GetString([Convert]::FromBase64String($first.payload_b64))
    $changed = $payload.Replace($fixture.bundle.records[0].transaction_id, [guid]::NewGuid().ToString())
    $tampered = @{
        payload_b64 = [Convert]::ToBase64String($utf8.GetBytes($changed))
        signature_b64 = $first.signature_b64
    }
    Assert-InvalidSignature $tampered $public
    Assert-InvalidSignature $first $wrongKey
    $photo = & (Join-Path $repo 'tools/sign_usb_archive_receipt.ps1') @common | ConvertFrom-Json
    Assert-InvalidSignature $photo $public
    Write-Output 'Verified ledger acknowledgement, public fixture, replay, and rejection of wrong key, type and altered membership.'
} finally {
    $certificate.Dispose()
    $fixturePublic.Dispose()
    $public.Dispose()
    $wrongKey.Dispose()
    $key.Dispose()
}
