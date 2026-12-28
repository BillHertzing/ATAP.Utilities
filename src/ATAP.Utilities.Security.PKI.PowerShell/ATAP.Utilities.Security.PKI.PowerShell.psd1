@{
  RootModule = 'ATAP.Utilities.Security.PKI.PowerShell.psm1'
  ModuleVersion = '0.1.14'
  GUID = '6529747a-4cf9-4b31-9c0e-8c9d85ab7f41'
  Author = 'Bill Hertzing for ATAP Foundation'
  CompanyName = 'ATAP Foundation'
  Copyright = '(c) 2018 - 2026 Bill Hertzing. All rights reserved. All code is under the MIT license'
  Description = 'Certificate authority, certificate lifecycle, distinguished-name, and protected key-file functions for ATAP.'
  PowerShellVersion = '7.0'
  CompatiblePSEditions = @('Core')
  RequiredModules = @('PSFramework')
  FunctionsToExport = @(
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
    'Invoke-PkiIssuingCrlRenewal'
    'Invoke-PkiRootRestoreRehearsal'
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
    'New-PkiStoreCaCertificateRevocationList'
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
    'Test-PkiCrlServer'
    'Test-PkiCrlServerBootStart'
    'Test-PkiIssuingCaReadiness'
    'Uninstall-PkiTrustCertificate'
    'Unregister-PkiCrlServer'
    'Update-KeySecurestringFile'
    'Update-MasterPasswordSecureStringFile'
  )
  CmdletsToExport = @()
  VariablesToExport = @()
  AliasesToExport = @()
  PrivateData = @{
    PSData = @{
      Tags = @('ATAP', 'Security', 'PKI', 'Certificates', 'TLS')
      ProjectUri = 'https://github.com/whertzing/ATAP.Utilities'
      ReleaseNotes = '0.1.14: temporary-file cleanup is no longer skipped under -WhatIf or prompted under -Confirm. 0.1.13: Invoke-PkiIssuingCrlRenewal renews store-key CAs too (-IncludeStoreCa, -StoreCaOnly, -StoreCa, -StoreCaCrlValidityDays), with the same checks, staging rollback protection and evidence. 0.1.12: Documentation/PKIForNewOrg.md ships again (only Documentation/PkiWithCrl is left out); test fix for promoted-tier runs. 0.1.11: repeatable PKI-with-CRL operations as functions: Test-PkiIssuingCaReadiness, Invoke-PkiIssuingCrlRenewal, Test-PkiCrlServer, Test-PkiCrlServerBootStart, Invoke-PkiRootRestoreRehearsal. 0.1.10: test isolation from the host Pki.StoreCas setting; first release of the 0.1.9 changes. 0.1.9: CRLs for store-key CAs (New-PkiStoreCaCertificateRevocationList, Invoke-PkiCrlPublisher -StoreCa / Pki.StoreCas), DER CA certificates verify under any OpenSSL, R-39 endpoint passthrough in New-PkiWindowsCodeSigningCertificate. 0.1.7: New-PkiCaConfiguration finds its default template in the installed layout. 0.1.6: Two-tier PKI with revocation: per-CA configurations with CDP and AIA, subordinate-CA signing, client and e-mail profiles, 730-day TLS leaves. See ReleaseNotes.md.'
    }
  }
}
