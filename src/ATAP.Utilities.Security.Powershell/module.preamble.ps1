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

$securityChildFunctions = @()
foreach ($child in $securityChildModules) {
  $sourceManifest = Join-Path $PSScriptRoot '..' $child.Name "$($child.Name).psd1"
  if (Get-Module -ListAvailable -Name $child.Name -ErrorAction SilentlyContinue) {
    Import-Module -Name $child.Name -ErrorAction Stop
  } elseif (Test-Path -LiteralPath $sourceManifest -PathType Leaf) {
    Import-Module -Name $sourceManifest -ErrorAction Stop
  } else {
    throw "Required Security child module '$($child.Name)' was not found on PSModulePath or at '$sourceManifest'."
  }
  $securityChildFunctions += $child.Functions
}
