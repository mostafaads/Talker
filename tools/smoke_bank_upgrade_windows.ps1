# Generate and trust a disposable certificate only inside the smoke client.
#requires -Version 7.2
param([switch] $ArchiveOnly)

$ErrorActionPreference = 'Stop'
$PSNativeCommandUseErrorActionPreference = $true

$repo = Split-Path -Parent $PSScriptRoot
$work = New-Item -ItemType Directory -Path (Join-Path ([System.IO.Path]::GetTempPath()) ('talker-ci-tls-' + [guid]::NewGuid().ToString('N')))
$certPath = Join-Path $work.FullName 'loopback.pem'
$keyPath = Join-Path $work.FullName 'loopback.key'
$key = $null
$certificate = $null

try {
    $key = [System.Security.Cryptography.RSA]::Create(2048)
    $request = [System.Security.Cryptography.X509Certificates.CertificateRequest]::new(
        'CN=Talker synthetic CI loopback',
        $key,
        [System.Security.Cryptography.HashAlgorithmName]::SHA256,
        [System.Security.Cryptography.RSASignaturePadding]::Pkcs1
    )
    $san = [System.Security.Cryptography.X509Certificates.SubjectAlternativeNameBuilder]::new()
    $san.AddIpAddress([System.Net.IPAddress]::Loopback)
    $request.CertificateExtensions.Add($san.Build())
    $request.CertificateExtensions.Add(
        [System.Security.Cryptography.X509Certificates.X509BasicConstraintsExtension]::new($true, $true, 0, $true)
    )
    $usage = [System.Security.Cryptography.X509Certificates.X509KeyUsageFlags]::DigitalSignature -bor
             [System.Security.Cryptography.X509Certificates.X509KeyUsageFlags]::KeyCertSign
    $request.CertificateExtensions.Add(
        [System.Security.Cryptography.X509Certificates.X509KeyUsageExtension]::new($usage, $true)
    )
    $request.CertificateExtensions.Add(
        [System.Security.Cryptography.X509Certificates.X509SubjectKeyIdentifierExtension]::new($request.PublicKey, $false)
    )
    $now = [DateTimeOffset]::UtcNow
    $certificate = $request.CreateSelfSigned($now.AddMinutes(-5), $now.AddHours(1))
    [System.IO.File]::WriteAllText($certPath, $certificate.ExportCertificatePem())
    [System.IO.File]::WriteAllText($keyPath, $key.ExportPkcs8PrivateKeyPem())

    Push-Location -LiteralPath $repo
    try {
        if ($ArchiveOnly) {
            $previousCert = $env:TALKER_TEST_TLS_CERT
            $previousKey = $env:TALKER_TEST_TLS_KEY
            try {
                $env:TALKER_TEST_TLS_CERT = $certPath
                $env:TALKER_TEST_TLS_KEY = $keyPath
                python -m unittest discover -s tests -p test_ledger_archive_wireless.py -k windows_archive_tls -v
                if ($LASTEXITCODE -ne 0) { throw "Archive HTTPS smoke exited with code $LASTEXITCODE" }
            } finally {
                $env:TALKER_TEST_TLS_CERT = $previousCert
                $env:TALKER_TEST_TLS_KEY = $previousKey
            }
        } else {
            python -m tools.smoke_bank_upgrade --baseline 8424c27c15330ea7828005000beb74645529c217 --cert $certPath --key $keyPath --ca-cert $certPath
            if ($LASTEXITCODE -ne 0) { throw "Bank upgrade smoke exited with code $LASTEXITCODE" }
        }
    } finally {
        Pop-Location
    }
} finally {
    if ($certificate) { $certificate.Dispose() }
    if ($key) { $key.Dispose() }
    foreach ($file in $certPath, $keyPath) {
        if (Test-Path -LiteralPath $file) { Remove-Item -LiteralPath $file -Force }
    }
    Remove-Item -LiteralPath $work.FullName
}
