#requires -Version 7.2
$ErrorActionPreference = 'Stop'
$PSNativeCommandUseErrorActionPreference = $true

$repo = Split-Path -Parent $PSScriptRoot
$tempRoot = (Resolve-Path -LiteralPath ([System.IO.Path]::GetTempPath())).Path
$work = New-Item -ItemType Directory -Path (Join-Path $tempRoot ('talker-usb-' + [guid]::NewGuid().ToString('N')))
$folder = New-Item -ItemType Directory -Path (Join-Path $work.FullName 'copied-folder')
$archive = Join-Path $work.FullName 'archive.sqlite3'
$fixture = Get-Content -LiteralPath (Join-Path $repo 'tests/fixtures/usb_archive.json') -Raw | ConvertFrom-Json
$curve = [System.Security.Cryptography.ECCurve+NamedCurves]::nistP256
$hash = [System.Security.Cryptography.HashAlgorithmName]::SHA256
$der = [System.Security.Cryptography.DSASignatureFormat]::Rfc3279DerSequence
$key = [System.Security.Cryptography.ECDsa]::Create($curve)
$otherKey = [System.Security.Cryptography.ECDsa]::Create($curve)
$request = [System.Security.Cryptography.X509Certificates.CertificateRequest]::new('CN=Talker synthetic USB', $key, $hash)
$now = [DateTimeOffset]::UtcNow
$certificate = $request.CreateSelfSigned($now.AddMinutes(-1), $now.AddMinutes(10))
$verifier = [System.Security.Cryptography.ECDsa]::Create()

try {
    [System.IO.File]::WriteAllText((Join-Path $folder.FullName 'manifest.json'), ($fixture.manifest | ConvertTo-Json -Compress))
    [System.IO.File]::WriteAllText((Join-Path $folder.FullName 'payload.bin'), $fixture.payload_utf8)
    Push-Location -LiteralPath $repo
    try {
        $status = python -m desktop.usb_archive --archive-db $archive --folder $folder.FullName | ConvertFrom-Json
    } finally {
        Pop-Location
    }
    $signingArgs = @{
        ArchiveDb = $archive
        TransferId = $fixture.manifest.transfer_id
        SigningCertificate = $certificate
    }
    $receipt = & (Join-Path $PSScriptRoot 'sign_usb_archive_receipt.ps1') @signingArgs | ConvertFrom-Json
    $payload = [System.Text.Encoding]::UTF8.GetString([Convert]::FromBase64String($receipt.payload_b64))
    $signature = [Convert]::FromBase64String($receipt.signature_b64)
    $signed = $payload | ConvertFrom-Json
    $pub = $key.ExportSubjectPublicKeyInfo()
    $keyId = [Convert]::ToHexString([System.Security.Cryptography.SHA256]::HashData($pub)).ToLowerInvariant()
    $read = 0
    $verifier.ImportSubjectPublicKeyInfo($pub, [ref] $read)
    $message = [System.Text.Encoding]::UTF8.GetBytes("Talker USB receipt v1`n" + $payload)
    if ($signed.type -cne 'talker.usb.receipt.v1' -or $signed.key_id -cne $keyId) {
        throw 'Wrong receipt version or signer ID'
    }
    foreach ($field in 'transfer_id', 'evidence_id', 'byte_count', 'sha256') {
        if ($signed.receipt.manifest.$field -cne $fixture.manifest.$field) {
            throw "Signed manifest differs in $field"
        }
    }
    if ($signed.receipt.verified_at -ne $status.receipt.verified_at -or
        -not $verifier.VerifyData($message, $signature, $hash, $der)) {
        throw 'Archive timestamp or pinned-key signature verification failed'
    }
    $tampered = [System.Text.Encoding]::UTF8.GetBytes("Talker USB receipt v1`n" + $payload.Replace(
        $fixture.manifest.evidence_id, [guid]::NewGuid().ToString()
    ))
    if ($verifier.VerifyData($tampered, $signature, $hash, $der) -or
        $otherKey.VerifyData($message, $signature, $hash, $der)) {
        throw 'Accepted a modified manifest or an unknown signer'
    }
    Write-Output 'Verified offline signed USB receipt, pinned public key, and rejection of tampering and wrong keys.'
} finally {
    $verifier.Dispose()
    $certificate.Dispose()
    $otherKey.Dispose()
    $key.Dispose()
    $resolved = (Resolve-Path -LiteralPath $work.FullName).Path
    if ([System.IO.Path]::GetDirectoryName($resolved) -eq $tempRoot.TrimEnd('\', '/') -and
        [System.IO.Path]::GetFileName($resolved) -match '^talker-usb-[0-9a-f]{32}$') {
        Remove-Item -LiteralPath $resolved -Recurse -Force
    }
}
