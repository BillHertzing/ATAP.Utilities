$securityChildModules = @(
  [PSCustomObject]@{
    Name = 'ATAP.Utilities.Security.PKI.PowerShell'
    Functions = @(
      'Clear-PkiCrlCache'
      'Get-DistinguishedNameQualifiedFilePath'
      'Get-PkiCrlHealth'
      'Get-PkiDistributionUrl'
      'Install-CACertificate'
      'Install-CodeSigningCertificate'
      'Install-DataEncryptionCertificate'
      'Install-PkiTrustCertificate'
      'Install-SSLCertificate'
      'Install-TrustedPublisherCertificate'
      'Invoke-PkiCrlPublisher'
      'List-CodeSigningCertificates'
      'New-CACertificate'
      'New-CertificateRequest'
      'New-DataEncryptionCertificateRequest'
      'New-DistinguishedNameHash'
      'New-EncryptedPasswordFile'
      'New-EncryptedPrivateKey'
      'New-PkiCaConfiguration'
      'New-PkiCertificatePfx'
      'New-PkiCertificateRevocationList'
      'New-PkiIssuingCARequest'
      'New-PkiSubordinateCACertificate'
      'New-PkiWindowsCodeSigningCertificate'
      'New-RandomEncryptionKeyToFile'
      'New-RandomPassPhraseToFile'
      'New-SignedCertificate'
      'New-SSLCertificateRequest'
      'Publish-PkiCertificateRevocationList'
      'Register-PkiCrlHealthTask'
      'Register-PkiCrlPublisher'
      'Register-PkiCrlServer'
      'Revoke-PkiCertificate'
      'Start-PkiCrlServer'
      'Test-PkiCertificateRevocationList'
      'Uninstall-PkiTrustCertificate'
      'Unregister-PkiCrlServer'
      'Update-KeySecurestringFile'
      'Update-MasterPasswordSecureStringFile'
    )
  }
  [PSCustomObject]@{
    Name = 'ATAP.Utilities.Security.Secrets.PowerShell'
    Functions = @(
      'Get-BitWardenCredential'
      'Invoke-RotateSecretsATAP'
      'List-BitwardenSecrets'
      'Load-BitwardenBackup'
      'New-BitwardenBackup'
      'Set-BitWardenSecret'
      'Sync-BitWardenDedicatedSecrets'
    )
  }
)

# Each child is imported at the exact version the manifest requires. An import by name alone takes the
# first copy on PSModulePath, which may be older than the one the umbrella needs.
$securityManifest = Import-PowerShellDataFile -LiteralPath (Join-Path $PSScriptRoot 'ATAP.Utilities.Security.Powershell.psd1') -ErrorAction Stop

$securityChildFunctions = @()
foreach ($child in $securityChildModules) {
  $requirement = @($securityManifest.RequiredModules | Where-Object { $_ -isnot [string] -and $_.ModuleName -eq $child.Name })
  $versionText = if ($requirement.Count -eq 1) { [string]($requirement[0].RequiredVersion ?? $requirement[0].ModuleVersion) }
  if (-not $versionText) {
    throw "The umbrella manifest does not name one version for Security child module '$($child.Name)'."
  }
  $requiredVersion = [version]$versionText

  $sourceManifest = Join-Path $PSScriptRoot '..' $child.Name "$($child.Name).psd1"
  $available = @(Get-Module -ListAvailable -Name $child.Name -ErrorAction SilentlyContinue |
      Where-Object { $_.Version -eq $requiredVersion })
  $childManifest = if ($available.Count -gt 0) {
    $available[0].Path
  } elseif ((Test-Path -LiteralPath $sourceManifest -PathType Leaf) -and
    [version](Import-PowerShellDataFile -LiteralPath $sourceManifest).ModuleVersion -eq $requiredVersion) {
    $sourceManifest
  } else {
    throw "Required Security child module '$($child.Name)' version $requiredVersion was not found on PSModulePath or at '$sourceManifest'."
  }
  Import-Module -Name $childManifest -ErrorAction Stop
  $securityChildFunctions += $child.Functions
}
