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
    $exporter = Join-Path $PSScriptRoot 'export_usb_desktop_identity.ps1'
    $identityFolder = New-Item -ItemType Directory -Path (Join-Path $work.FullName 'identity')
    $displayed = & $exporter -SigningCertificate $certificate -OutputDirectory $identityFolder.FullName
    $identityPath = Join-Path $identityFolder.FullName 'desktop-identity.json'
    $identityBytes = [System.IO.File]::ReadAllBytes($identityPath)
    $identityJson = [System.Text.Encoding]::UTF8.GetString($identityBytes)
    $identity = $identityJson | ConvertFrom-Json
    if ($identityBytes[0] -ne 123 -or $identityJson -match '\r|\n' -or
        $identity.type -cne 'talker.usb.identity.v1' -or $identity.PSObject.Properties.Name.Count -ne 3) {
        throw 'Invalid compact public identity file'
    }
    $pub = [Convert]::FromBase64String($identity.spki_b64)
    $keyId = [Convert]::ToHexString([System.Security.Cryptography.SHA256]::HashData($pub)).ToLowerInvariant()
    $grouped = [regex]::Matches($keyId, '.{4}').Value -join ' '
    if ($identity.key_id -cne $keyId -or $displayed -cne "SHA-256 fingerprint: $grouped" -or
        $identity.spki_b64 -cne [Convert]::ToBase64String($key.ExportSubjectPublicKeyInfo())) {
        throw 'Public identity fingerprint or SPKI mismatch'
    }
    try {
        $null = & $exporter -SigningCertificate $certificate -OutputDirectory $identityFolder.FullName
        throw 'Existing public identity was overwritten'
    } catch [System.IO.IOException] {
        if ([System.IO.File]::ReadAllText($identityPath) -cne $identityJson) { throw }
    }

    $publicCertificate = [System.Security.Cryptography.X509Certificates.X509Certificate2]::new($certificate.RawData)
    $wrongCurveKey = [System.Security.Cryptography.ECDsa]::Create([System.Security.Cryptography.ECCurve+NamedCurves]::nistP384)
    $wrongRequest = [System.Security.Cryptography.X509Certificates.CertificateRequest]::new('CN=Talker wrong curve', $wrongCurveKey, $hash)
    $wrongCurveCertificate = $wrongRequest.CreateSelfSigned($now.AddMinutes(-1), $now.AddMinutes(10))
    $rejectedFolder = New-Item -ItemType Directory -Path (Join-Path $work.FullName 'rejected-identity')
    try {
        foreach ($rejected in $publicCertificate, $wrongCurveCertificate) {
            try {
                $null = & $exporter -SigningCertificate $rejected -OutputDirectory $rejectedFolder.FullName
                throw 'An unsuitable certificate was exported'
            } catch {
                if ($_.Exception.Message -notmatch 'P-256 private key') { throw }
            }
        }
        if (Get-ChildItem -LiteralPath $rejectedFolder.FullName -Force) { throw 'An invalid identity file was published' }
    } finally {
        $wrongCurveCertificate.Dispose()
        $wrongCurveKey.Dispose()
        $publicCertificate.Dispose()
    }
    Write-Output 'Verified public-only USB identity export, fingerprint display, no overwrite, and certificate rejection.'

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

    $batchFolder = New-Item -ItemType Directory -Path (Join-Path $work.FullName 'copied-batch')
    $first = $fixture.manifest
    $second = [ordered] @{
        transfer_id = [guid]::NewGuid().ToString()
        evidence_id = [guid]::NewGuid().ToString()
        byte_count = $first.byte_count
        sha256 = $first.sha256
    }
    $index = [ordered] @{
        type = 'talker.usb.batch.v1'
        batch_id = [guid]::NewGuid().ToString()
        members = @($first, $second)
    }
    [System.IO.File]::WriteAllText((Join-Path $batchFolder.FullName 'batch.json'), ($index | ConvertTo-Json -Depth 5))
    Copy-Item -LiteralPath $folder.FullName -Destination (Join-Path $batchFolder.FullName $first.transfer_id) -Recurse
    $secondFolder = New-Item -ItemType Directory -Path (Join-Path $batchFolder.FullName $second.transfer_id)
    [System.IO.File]::WriteAllText((Join-Path $secondFolder.FullName 'manifest.json'), ($second | ConvertTo-Json))
    $secondPayload = Join-Path $secondFolder.FullName 'payload.bin'
    [System.IO.File]::WriteAllText($secondPayload, $fixture.payload_utf8.Substring(1))
    $batchCommand = Join-Path $PSScriptRoot 'import_usb_archive_batch.ps1'
    $batchArgs = @{
        ArchiveDb = $archive
        Folder = $batchFolder.FullName
        ReturnDirectory = Join-Path $work.FullName 'return'
        SigningCertificate = $certificate
    }
    try {
        $null = & $batchCommand @batchArgs 2>$null
        throw 'Partial batch was accepted'
    } catch {
        if ($_.Exception.Message -notmatch 'exit code') { throw }
    }
    if (Test-Path -LiteralPath $batchArgs.ReturnDirectory) { throw 'Partial receipt directory published' }
    [System.IO.File]::WriteAllText($secondPayload, $fixture.payload_utf8)

    $publicCertificate = [System.Security.Cryptography.X509Certificates.X509Certificate2]::new($certificate.RawData)
    try {
        $batchArgs.SigningCertificate = $publicCertificate
        $null = & $batchCommand @batchArgs
        throw 'Unsigned batch was accepted'
    } catch {
        if ($_.Exception.Message -notmatch 'P-256 private key') { throw }
    } finally {
        $publicCertificate.Dispose()
    }
    if (Test-Path -LiteralPath $batchArgs.ReturnDirectory) { throw 'Unsigned receipt directory published' }
    $batchArgs.SigningCertificate = $certificate
    $result = & $batchCommand @batchArgs | ConvertFrom-Json
    $files = @(Get-ChildItem -LiteralPath $result.return_directory -File)
    if ($result.batch_id -ne $index.batch_id -or $result.receipt_count -ne 2 -or $files.Count -ne 2) {
        throw 'Batch result differs from the expected member set'
    }
    foreach ($member in $index.members) {
        $file = Join-Path $result.return_directory ($member.transfer_id + '.receipt.json')
        $envelope = Get-Content -LiteralPath $file -Raw | ConvertFrom-Json
        $batchPayload = [System.Text.Encoding]::UTF8.GetString([Convert]::FromBase64String($envelope.payload_b64))
        $batchSignature = [Convert]::FromBase64String($envelope.signature_b64)
        $batchMessage = [System.Text.Encoding]::UTF8.GetBytes("Talker USB receipt v1`n" + $batchPayload)
        $verified = $batchPayload | ConvertFrom-Json
        if ($verified.key_id -cne $keyId -or -not $verifier.VerifyData($batchMessage, $batchSignature, $hash, $der)) {
            throw 'A batch receipt failed signature verification'
        }
        foreach ($field in 'transfer_id', 'evidence_id', 'byte_count', 'sha256') {
            if ($verified.receipt.manifest.$field -cne $member.$field) {
                throw "Signed batch manifest differs in $field"
            }
        }
        if ($member.transfer_id -eq $first.transfer_id -and $verified.receipt.verified_at -ne $status.receipt.verified_at) {
            throw 'The existing receipt timestamp changed on batch retry'
        }
    }
    Write-Output 'Verified batch retry, complete signed return directory, and no output on partial import or signer failure.'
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
