#requires -Version 7.2
[CmdletBinding()]
param(
    [Parameter(Mandatory)]
    [string] $ArchiveDb,
    [Parameter(Mandatory)]
    [string] $Folder,
    [Parameter(Mandatory)]
    [string] $ReturnDirectory,
    [Parameter(Mandatory)]
    [System.Security.Cryptography.X509Certificates.X509Certificate2] $SigningCertificate
)

$ErrorActionPreference = 'Stop'
$PSNativeCommandUseErrorActionPreference = $true
$archivePath = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($ArchiveDb)
$folderPath = (Resolve-Path -LiteralPath $Folder).Path
$returnPath = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($ReturnDirectory)

Push-Location -LiteralPath (Split-Path -Parent $PSScriptRoot)
try {
    $batch = python -m desktop.usb_archive --archive-db $archivePath --batch-folder $folderPath --return-directory $returnPath |
        ConvertFrom-Json
} finally {
    Pop-Location
}

$returnParent = [System.IO.Path]::GetDirectoryName($batch.return_directory)
$temporaryName = '.talker-batch-' + [guid]::NewGuid().ToString('N')
$temporaryPath = Join-Path $returnParent $temporaryName
$staging = New-Item -ItemType Directory -Path $temporaryPath
try {
    $signer = Join-Path $PSScriptRoot 'sign_usb_archive_receipt.ps1'
    foreach ($transferId in $batch.transfer_ids) {
        $signed = & $signer -ArchiveDb $archivePath -TransferId $transferId -SigningCertificate $SigningCertificate
        if ([string]::IsNullOrEmpty($signed)) {
            throw "No signed USB receipt for $transferId"
        }
        $receiptPath = Join-Path $staging.FullName "$transferId.receipt.json"
        [System.IO.File]::WriteAllText($receiptPath, $signed)
    }
    [System.IO.Directory]::Move($staging.FullName, $batch.return_directory)
    [ordered] @{
        batch_id = $batch.batch_id
        receipt_count = @($batch.transfer_ids).Count
        return_directory = $batch.return_directory
    } | ConvertTo-Json -Compress
} finally {
    if (Test-Path -LiteralPath $staging.FullName) {
        $resolved = (Resolve-Path -LiteralPath $staging.FullName).Path
        if ([System.IO.Path]::GetDirectoryName($resolved) -eq $returnParent -and
            [System.IO.Path]::GetFileName($resolved) -eq $temporaryName) {
            Remove-Item -LiteralPath $resolved -Recurse -Force
        }
    }
}
