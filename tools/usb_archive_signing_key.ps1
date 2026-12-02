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
