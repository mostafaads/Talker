function Get-TalkerUsbSigningKey {
    param([System.Security.Cryptography.X509Certificates.X509Certificate2] $Certificate)

    $key = [System.Security.Cryptography.X509Certificates.ECDsaCertificateExtensions]::GetECDsaPrivateKey($Certificate)
    try {
        if ($null -eq $key -or $key.ExportParameters($false).Curve.Oid.Value -ne '1.2.840.10045.3.1.7') {
            throw 'The paired desktop signing certificate needs a P-256 private key.'
        }
        return $key
    } catch {
        if ($key) { $key.Dispose() }
        throw
    }
}

function Get-TalkerUsbKeyId {
    param([byte[]] $SubjectPublicKeyInfo)

    return [Convert]::ToHexString(
        [System.Security.Cryptography.SHA256]::HashData($SubjectPublicKeyInfo)
    ).ToLowerInvariant()
}

function New-TalkerUsbSignedEnvelope {
    param(
        [System.Security.Cryptography.ECDsa] $Key,
        [string] $Domain,
        [string] $Payload
    )

    $utf8 = [System.Text.Encoding]::UTF8
    $message = $utf8.GetBytes($Domain + [char]10 + $Payload)
    $signature = $Key.SignData(
        $message,
        [System.Security.Cryptography.HashAlgorithmName]::SHA256,
        [System.Security.Cryptography.DSASignatureFormat]::Rfc3279DerSequence
    )
    [ordered] @{
        payload_b64 = [Convert]::ToBase64String($utf8.GetBytes($Payload))
        signature_b64 = [Convert]::ToBase64String($signature)
    } | ConvertTo-Json -Compress
}
