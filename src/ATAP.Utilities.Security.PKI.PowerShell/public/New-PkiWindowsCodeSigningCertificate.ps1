function New-PkiWindowsCodeSigningCertificate {
  <#
  .SYNOPSIS
  Issues and installs a non-exportable Windows RSA code-signing certificate, in one run or in three stages across hosts.
  .DESCRIPTION
  The signing host creates a machine-key PKCS#10 request with certreq (non-exportable RSA-3072,
  KeySpec Signature), an ATAP CA signs it with OpenSSL, and the signing host accepts the issued
  certificate into LocalMachine My, grants selected principals read access to the private key,
  updates the canonical public certificate, and distributes TrustedPublisher trust.

  -Stage selects how much runs here:

  - Request (signing host): writes the certreq INF and creates the request. No CA file or secret.
  - Sign (issuing host): signs -RequestPath with the CA. The CA passphrase is resolved by
    SecretName into a transient restricted file that is deleted afterwards.
  - Accept (signing host): accepts -CertificatePath into the machine key, checks the key, sets
    the ACL, copies the canonical certificate and distributes TrustedPublisher trust. No CA file
    or secret.
  - All (default): the three stages in one run on a host that holds both the key and the CA files.

  The stages exist because a signing host no longer reads the CA files from Dropbox; only public
  request and certificate files move between hosts.

  The CA is either a two-tier issuing CA (-CAConfigurationPath, a ca.cnf rendered by
  New-PkiCaConfiguration; the certificate then carries the CA's CDP and AIA) or a flat CA folder
  (-CARootPath with the relative file names, defaulting to the legacy layout).

  Issuing a new code-signing certificate overrides the standing rule "no new code-signing
  certificate"; Bill authorized it for all three organizations on 2026-11-29 (design D-11). Each
  live issuance is still a HITL step (plan S-1 to S-5).
  .PARAMETER Stage
  All, Request, Sign or Accept.
  .PARAMETER OrganizationName
  Publisher organization written to the certificate subject (Request, All).
  .PARAMETER CAConfigurationPath
  Rendered issuing-CA configuration (Sign, All).
  .PARAMETER CARootPath
  Flat CA directory, instead of -CAConfigurationPath (Sign, All).
  .PARAMETER CAPrivateKeyRelativePath
  CA key path under -CARootPath.
  .PARAMETER CACertificateRelativePath
  CA certificate path under -CARootPath.
  .PARAMETER CADatabaseRelativePath
  CA database path under -CARootPath.
  .PARAMETER CAConfigRelativePath
  OpenSSL configuration path under -CARootPath.
  .PARAMETER CodeSigningRootPath
  Organization code-signing directory containing requests, public, secrets, and archive data.
  .PARAMETER CAPassphraseSecretName
  SecretName of the CA passphrase (Sign, All), resolved through Get-SecretATAP into a transient
  restricted file.
  .PARAMETER RequestPath
  Request to sign (Sign). Default for Request and All: a timestamped file under requests\.
  .PARAMETER CertificatePath
  Issued certificate to accept (Accept), or the destination of Sign. Default: a timestamped file under public\.
  .PARAMETER CommonName
  Publisher common name. Defaults to '<OrganizationName> PowerShell Code Signing'.
  .PARAMETER OrganizationUnit
  Optional certificate subject organization unit.
  .PARAMETER Country
  Two-letter certificate subject country code.
  .PARAMETER PrivateKeyReader
  Windows principals granted read access to the non-exportable machine private key.
  .PARAMETER TrustedPublisherComputerName
  Hosts that receive the public certificate in LocalMachine TrustedPublisher (Accept, All).
  .PARAMETER SessionConfigurationName
  PowerShell 7 remoting endpoint passed to Install-PkiTrustCertificate for remote TrustedPublisher
  hosts (R-39: remoting never falls back to the default Windows PowerShell endpoint). Defaults to the
  managed ATAP profiled endpoint, the same default as Install-PkiTrustCertificate.
  .PARAMETER ValidityDays
  Leaf validity in days. Default 730 (2 years, design section 4.2).
  .PARAMETER SecretStoreType
  Secret store selector passed to Get-SecretATAP.
  .PARAMETER ResumeInstalledThumbprint
  Continues ACL, canonical-public-certificate, and TrustedPublisher steps for an already issued
  LocalMachine certificate. No new key, request, certificate, or secret access occurs.
  .OUTPUTS
  System.Management.Automation.PSCustomObject
  .EXAMPLE
  New-PkiWindowsCodeSigningCertificate -Stage Request -OrganizationName 'Example Organization' -CodeSigningRootPath 'C:\ProgramData\ATAP\PKI\CodeSigning\example'
  .EXAMPLE
  New-PkiWindowsCodeSigningCertificate -Stage Sign -CAConfigurationPath 'C:\ProgramData\ATAP\PKI\CA\example\issuing-r2-1\ca.cnf' -CAPassphraseSecretName 'PKI.IssuingCA.Passphrase.Example.A' -RequestPath '.\CodeSigning.csr' -CertificatePath '.\CodeSigning.crt'
  .EXAMPLE
  New-PkiWindowsCodeSigningCertificate -Stage Accept -CodeSigningRootPath 'C:\ProgramData\ATAP\PKI\CodeSigning\example' -CertificatePath '.\CodeSigning.crt' -PrivateKeyReader 'SvcBuild' -TrustedPublisherComputerName 'host01', 'host02' -WhatIf
  .NOTES
  Run Request and Accept elevated on the signing host. This function intentionally does not export
  a PFX. The Windows machine key is created non-exportable with KeySpec Signature for Authenticode use.
  .LINK
  https://github.com/whertzing/ATAP.Utilities
  #>
  [CmdletBinding(SupportsShouldProcess = $true, ConfirmImpact = 'High')]
  [OutputType([PSCustomObject])]
  param(
    [ValidateSet('All', 'Request', 'Sign', 'Accept')]
    [string] $Stage = 'All',

    [ValidatePattern('^[^"\r\n]+$')]
    [string] $OrganizationName,

    [string] $CAConfigurationPath,

    [string] $CARootPath,
    [string] $CAPrivateKeyRelativePath = 'private\root-ca.key.pem',
    [string] $CACertificateRelativePath = 'public\root-ca.crt',
    [string] $CADatabaseRelativePath = 'database\index.txt',
    [string] $CAConfigRelativePath = 'config\AUdefault.cnf',

    [string] $CodeSigningRootPath,

    [string] $CAPassphraseSecretName,

    [string] $RequestPath,
    [string] $CertificatePath,

    [ValidatePattern('^[^"\r\n]+$')]
    [string] $CommonName,

    [ValidatePattern('^[^"\r\n]+$')]
    [string] $OrganizationUnit = 'Software Release Engineering',

    [ValidatePattern('^[A-Z]{2}$')]
    [string] $Country = 'US',

    [string[]] $PrivateKeyReader = @(),

    [string[]] $TrustedPublisherComputerName,

    [ValidateNotNullOrEmpty()]
    [string] $SessionConfigurationName = 'ATAP.PS7.Profiled',

    [ValidateRange(1, 825)]
    [int] $ValidityDays = 730,

    [ValidateNotNullOrEmpty()]
    [string] $SecretStoreType = 'BitwardenSecretsManager',

    [ValidatePattern('^[A-Fa-f0-9]{40}$')]
    [string] $ResumeInstalledThumbprint
  )

  begin {
    $fn = 'New-PkiWindowsCodeSigningCertificate'
    $mn = 'ATAP.Utilities.Security.PKI.PowerShell'
    Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Debug -Message "Entering function (stage $Stage)." -Tag 'Trace'

    $isResume = -not [string]::IsNullOrWhiteSpace($ResumeInstalledThumbprint)
    $doRequest = $Stage -in @('All', 'Request') -and -not $isResume
    $doSign = $Stage -in @('All', 'Sign') -and -not $isResume
    $doAccept = $Stage -in @('All', 'Accept')
    if ($isResume -and $Stage -notin @('All', 'Accept')) { throw '-ResumeInstalledThumbprint applies to the All or Accept stage.' }

    $missing = [System.Collections.Generic.List[string]]::new()
    if (($doRequest -or $doAccept) -and [string]::IsNullOrWhiteSpace($CodeSigningRootPath)) { $missing.Add('-CodeSigningRootPath') }
    if ($doRequest -and [string]::IsNullOrWhiteSpace($OrganizationName)) { $missing.Add('-OrganizationName') }
    if ($doSign -and [string]::IsNullOrWhiteSpace($CAPassphraseSecretName)) { $missing.Add('-CAPassphraseSecretName') }
    if ($doSign -and [string]::IsNullOrWhiteSpace($CAConfigurationPath) -and [string]::IsNullOrWhiteSpace($CARootPath)) { $missing.Add('-CAConfigurationPath or -CARootPath') }
    if ($doAccept -and @($TrustedPublisherComputerName | Where-Object { $_ }).Count -eq 0) { $missing.Add('-TrustedPublisherComputerName') }
    if ($Stage -eq 'Sign' -and [string]::IsNullOrWhiteSpace($RequestPath)) { $missing.Add('-RequestPath') }
    if ($Stage -eq 'Sign' -and [string]::IsNullOrWhiteSpace($CertificatePath) -and [string]::IsNullOrWhiteSpace($CodeSigningRootPath)) { $missing.Add('-CertificatePath') }
    if ($Stage -eq 'Accept' -and -not $isResume -and [string]::IsNullOrWhiteSpace($CertificatePath)) { $missing.Add('-CertificatePath') }
    if ($missing.Count -gt 0) { throw "Stage $Stage needs $($missing -join ', ')." }
    if (-not [string]::IsNullOrWhiteSpace($CAConfigurationPath) -and -not [string]::IsNullOrWhiteSpace($CARootPath)) { throw 'Pass -CAConfigurationPath or -CARootPath, not both.' }

    if ($doSign) {
      if ($CAConfigurationPath) {
        if (-not (Test-Path -LiteralPath $CAConfigurationPath -PathType Leaf)) { throw "The CA configuration was not found: '$CAConfigurationPath'." }
        $caInfo = Get-PkiCaConfigurationInfo -ConfigurationPath $CAConfigurationPath
        if ($caInfo.Role -ne 'Issuing') { throw "The CA configuration '$CAConfigurationPath' is a $($caInfo.Role) configuration; code signing certificates come from an issuing CA." }
        $ca = [PSCustomObject]@{ Key = $caInfo.CaPrivateKeyPath; Certificate = $caInfo.CaCertificatePath; Database = $caInfo.DatabasePath; Config = $caInfo.ConfigurationPath; Secrets = $caInfo.SecretsPath }
      } else {
        $ca = [PSCustomObject]@{
          Key = Join-Path $CARootPath $CAPrivateKeyRelativePath
          Certificate = Join-Path $CARootPath $CACertificateRelativePath
          Database = Join-Path $CARootPath $CADatabaseRelativePath
          Config = Join-Path $CARootPath $CAConfigRelativePath
          Secrets = Join-Path $CARootPath 'secrets'
        }
      }
      foreach ($requiredPath in @($ca.Key, $ca.Certificate, $ca.Database, $ca.Config)) {
        if (-not (Test-Path -LiteralPath $requiredPath -PathType Leaf)) { throw "Required CA file was not found: '$requiredPath'." }
      }
    }
  }

  process {
    if (-not $IsWindows -and ($doRequest -or $doAccept)) {
      throw 'Windows code-signing certificate requests and installation are supported only on Windows.'
    }
    if ([string]::IsNullOrWhiteSpace($CommonName) -and $OrganizationName) {
      $CommonName = "$OrganizationName PowerShell Code Signing"
    }

    $timestamp = [datetime]::UtcNow.ToString('yyyyMMdd-HHmmss')
    $requestDirectory = if ($CodeSigningRootPath) { Join-Path $CodeSigningRootPath 'requests' } else { Split-Path -Parent ([System.IO.Path]::GetFullPath($RequestPath)) }
    $publicDirectory = if ($CodeSigningRootPath) { Join-Path $CodeSigningRootPath 'public' } else { Split-Path -Parent ([System.IO.Path]::GetFullPath($CertificatePath)) }
    $archiveDirectory = if ($CodeSigningRootPath) { Join-Path $CodeSigningRootPath 'archive' } else { $null }
    $requestInfPath = Join-Path $requestDirectory "CodeSigning-windows-signature-$timestamp.inf"
    if ([string]::IsNullOrWhiteSpace($RequestPath)) { $RequestPath = Join-Path $requestDirectory "CodeSigning-windows-signature-$timestamp.csr" }
    if ([string]::IsNullOrWhiteSpace($CertificatePath)) { $CertificatePath = Join-Path $publicDirectory "CodeSigning-windows-signature-$timestamp.crt" }
    $canonicalCertificatePath = if ($CodeSigningRootPath) { Join-Path $publicDirectory 'CodeSigning.crt' } else { $null }

    $operation = if ($isResume) {
      "Resume installed Windows RSA code-signing certificate $ResumeInstalledThumbprint"
    } else {
      "Stage $($Stage): " + (@($(if ($doRequest) { 'create a non-exportable machine-key request' }), $(if ($doSign) { 'sign it with the CA' }), $(if ($doAccept) { 'accept, restrict and distribute trust' }) | Where-Object { $_ }) -join ', ')
    }
    if (-not $PSCmdlet.ShouldProcess($(if ($CommonName) { $CommonName } else { $CertificatePath }), $operation)) {
      return [PSCustomObject]@{
        Stage = $Stage
        OrganizationName = $OrganizationName
        CommonName = $CommonName
        RequestPath = $RequestPath
        CertificatePath = $CertificatePath
        PublicCertificatePath = $canonicalCertificatePath
        PrivateKeyReader = @($PrivateKeyReader)
        TrustedPublisherComputerName = @($TrustedPublisherComputerName)
        ResumeInstalledThumbprint = $ResumeInstalledThumbprint
        Preview = $true
      }
    }

    $passphrase = $null
    try {
      foreach ($directory in @($requestDirectory, $publicDirectory, $archiveDirectory) | Where-Object { $_ }) {
        $null = New-Item -ItemType Directory -Path $directory -Force
      }

      if ($doRequest) {
        $subjectParts = @("CN=$CommonName")
        if (-not [string]::IsNullOrWhiteSpace($OrganizationUnit)) { $subjectParts += "OU=$OrganizationUnit" }
        $subjectParts += "O=$OrganizationName"
        $subjectParts += "C=$Country"
        $subject = $subjectParts -join ','
        $infContent = @"
[Version]
Signature="`$Windows NT`$"

[NewRequest]
Subject="$subject"
MachineKeySet=TRUE
Exportable=FALSE
KeyLength=3072
KeySpec=2
KeyUsage=0x80
ProviderName="Microsoft Enhanced RSA and AES Cryptographic Provider"
ProviderType=24
RequestType=PKCS10
HashAlgorithm=sha256
FriendlyName="$CommonName"

[EnhancedKeyUsageExtension]
OID=1.3.6.1.5.5.7.3.3
"@
        [System.IO.File]::WriteAllText($requestInfPath, $infContent, [System.Text.UTF8Encoding]::new($false))
        $certReq = Invoke-PkiCertReq -ArgumentList @('-new', '-q', $requestInfPath, $RequestPath)
        if ($certReq.ExitCode -ne 0) {
          throw "certreq failed to create the machine Signature-key request: $(($certReq.Output | Select-Object -Last 5) -join [Environment]::NewLine)"
        }
        if ($Stage -eq 'Request') {
          return [PSCustomObject]@{
            Stage = $Stage
            Subject = $subject
            RequestPath = (Get-Item -LiteralPath $RequestPath).FullName
            RequestSha256 = (Get-FileHash -LiteralPath $RequestPath -Algorithm SHA256).Hash
            Preview = $false
          }
        }
      }

      if ($doSign) {
        if (-not (Test-Path -LiteralPath $RequestPath -PathType Leaf)) { throw "The request to sign was not found: '$RequestPath'." }
        $passphrase = Get-PkiPassphraseFile -SecretName $CAPassphraseSecretName -SecretStoreType $SecretStoreType -Directory $ca.Secrets
        New-SignedCertificate `
          -CertificateRequestPath $RequestPath `
          -CACertificatePath $ca.Certificate `
          -CAEncryptedPrivateKeyPath $ca.Key `
          -CAEncryptionKeyPassPhrasePath $passphrase.Path `
          -CASigningCertificatesCertificatesIssuedDBPath $ca.Database `
          -CertificateRequestConfigPath $ca.Config `
          -CertificateProfile CodeSigning `
          -ValidityPeriod $ValidityDays `
          -ValidityPeriodUnits days `
          -CertificatePath $CertificatePath `
          -Confirm:$false | Out-Null
        Remove-PkiTransientPassphraseFile -Path $passphrase.Path
        $passphrase = $null

        $signed = [System.Security.Cryptography.X509Certificates.X509Certificate2]::new($CertificatePath)
        $ekuOids = @($signed.Extensions | Where-Object { $_.Oid.Value -eq '2.5.29.37' } | ForEach-Object { $_.EnhancedKeyUsages | ForEach-Object Value })
        if ('1.3.6.1.5.5.7.3.3' -notin $ekuOids) { throw "The signed certificate '$CertificatePath' has no Code Signing EKU." }
        if ($Stage -eq 'Sign') {
          return [PSCustomObject]@{
            Stage = $Stage
            Subject = $signed.Subject
            Issuer = $signed.Issuer
            SerialNumber = $signed.SerialNumber
            ThumbprintSha1 = $signed.Thumbprint
            ThumbprintSha256 = [Convert]::ToHexString([System.Security.Cryptography.SHA256]::HashData($signed.RawData))
            NotBefore = $signed.NotBefore
            NotAfter = $signed.NotAfter
            HasCrlDistributionPoint = [bool]($signed.Extensions | Where-Object { $_.Oid.Value -eq '2.5.29.31' })
            CertificatePath = (Get-Item -LiteralPath $CertificatePath).FullName
            Preview = $false
          }
        }
      }

      # Accept.
      if ($isResume) {
        $installedCertificate = Get-Item -LiteralPath "Cert:\LocalMachine\My\$ResumeInstalledThumbprint" -ErrorAction Stop
        $issuedCertificateFile = Get-ChildItem -LiteralPath $publicDirectory -Filter '*.crt' -File |
          Where-Object { $_.Name -ne 'CodeSigning.crt' -and ([System.Security.Cryptography.X509Certificates.X509Certificate2]::new($_.FullName)).Thumbprint -eq $installedCertificate.Thumbprint } |
          Select-Object -First 1
        if ($null -eq $issuedCertificateFile) {
          throw "Issued public certificate was not found for resume thumbprint '$ResumeInstalledThumbprint'."
        }
        $CertificatePath = $issuedCertificateFile.FullName
        $RequestPath = $null
      } else {
        if (-not (Test-Path -LiteralPath $CertificatePath -PathType Leaf)) { throw "The issued certificate was not found: '$CertificatePath'." }
        $publicCertificate = [System.Security.Cryptography.X509Certificates.X509Certificate2]::new($CertificatePath)
        $ekuOids = @($publicCertificate.Extensions | Where-Object { $_.Oid.Value -eq '2.5.29.37' } | ForEach-Object { $_.EnhancedKeyUsages | ForEach-Object Value })
        if ('1.3.6.1.5.5.7.3.3' -notin $ekuOids) { throw "The certificate '$CertificatePath' has no Code Signing EKU; refusing to accept it." }
        if ($Stage -eq 'Accept') {
          $acceptDirectory = $publicDirectory
          $localCopy = Join-Path $acceptDirectory (Split-Path -Leaf $CertificatePath)
          if ([System.IO.Path]::GetFullPath($localCopy) -ne [System.IO.Path]::GetFullPath($CertificatePath)) { Copy-Item -LiteralPath $CertificatePath -Destination $localCopy -Force; $CertificatePath = $localCopy }
        }
        $certReq = Invoke-PkiCertReq -ArgumentList @('-accept', '-q', $CertificatePath)
        if ($certReq.ExitCode -ne 0) {
          throw "certreq failed to associate the issued certificate with its machine key: $(($certReq.Output | Select-Object -Last 5) -join [Environment]::NewLine)"
        }
        $installedCertificate = Get-Item -LiteralPath "Cert:\LocalMachine\My\$($publicCertificate.Thumbprint)" -ErrorAction Stop
      }
      if (-not $installedCertificate.HasPrivateKey -or $installedCertificate.PublicKey.Oid.Value -ne '1.2.840.113549.1.1.1') {
        throw 'The issued code-signing certificate is not an installed RSA certificate with a private key.'
      }

      $privateKeyAcl = $null
      if ($PrivateKeyReader.Count -gt 0) {
        $privateKeyAcl = Grant-PkiPrivateKeyReadAccess -Certificate $installedCertificate -Principal $PrivateKeyReader
      }

      if (Test-Path -LiteralPath $canonicalCertificatePath -PathType Leaf) {
        $priorCertificate = [System.Security.Cryptography.X509Certificates.X509Certificate2]::new($canonicalCertificatePath)
        $priorArchiveDirectory = Join-Path $archiveDirectory $priorCertificate.Thumbprint
        $null = New-Item -ItemType Directory -Path $priorArchiveDirectory -Force
        Copy-Item -LiteralPath $canonicalCertificatePath -Destination (Join-Path $priorArchiveDirectory 'CodeSigning.crt') -Force
      }
      Copy-Item -LiteralPath $CertificatePath -Destination $canonicalCertificatePath -Force

      $publisherTrust = @(Install-PkiTrustCertificate -Path $canonicalCertificatePath `
          -CertificateRole TrustedPublisher -ComputerName $TrustedPublisherComputerName -SessionConfigurationName $SessionConfigurationName -Confirm:$false)

      $privateKey = [System.Security.Cryptography.X509Certificates.RSACertificateExtensions]::GetRSAPrivateKey($installedCertificate)
      try {
        $keySize = $privateKey.KeySize
        if ($privateKey.GetType().FullName -eq 'System.Security.Cryptography.RSACryptoServiceProvider') {
          $keySpec = [string]$privateKey.CspKeyContainerInfo.KeyNumber
          $providerName = $privateKey.CspKeyContainerInfo.ProviderName
          $exportable = $privateKey.CspKeyContainerInfo.Exportable
          if ($privateKey.CspKeyContainerInfo.KeyNumber -ne [System.Security.Cryptography.KeyNumber]::Signature) {
            throw "Expected KeySpec Signature; found '$keySpec'."
          }
        } else {
          $keySpec = [string]$privateKey.Key.KeyUsage
          $providerName = $privateKey.Key.Provider.Provider
          $exportable = $privateKey.Key.ExportPolicy -ne [System.Security.Cryptography.CngExportPolicies]::None
          if (($privateKey.Key.KeyUsage -band [System.Security.Cryptography.CngKeyUsages]::Signing) -eq 0) {
            throw "Expected CNG signing usage; found '$keySpec'."
          }
        }
      } finally {
        $privateKey.Dispose()
      }
      if ($exportable) {
        throw 'The installed code-signing private key is exportable.'
      }

      [PSCustomObject]@{
        Stage = $Stage
        OrganizationName = $OrganizationName
        Subject = $installedCertificate.Subject
        Issuer = $installedCertificate.Issuer
        ThumbprintSha1 = $installedCertificate.Thumbprint
        ThumbprintSha256 = [Convert]::ToHexString(
          [System.Security.Cryptography.SHA256]::HashData($installedCertificate.RawData)
        )
        NotBefore = $installedCertificate.NotBefore
        NotAfter = $installedCertificate.NotAfter
        KeySize = $keySize
        KeySpec = $keySpec
        ProviderName = $providerName
        PrivateKeyExportable = $exportable
        PrivateKeyPath = $privateKeyAcl.PrivateKeyPath
        PrivateKeyReader = @($PrivateKeyReader)
        RequestPath = $RequestPath
        PublicCertificatePath = $canonicalCertificatePath
        TrustedPublisher = @($publisherTrust)
        Resumed = $isResume
        Preview = $false
      }
    } catch {
      Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Error -Message "Code-signing certificate stage $Stage failed: $($_.Exception.Message)"
      throw
    } finally {
      if ($passphrase -and $passphrase.IsTransient) { Remove-PkiTransientPassphraseFile -Path $passphrase.Path }
    }
  }

  end {
    Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Debug -Message 'Windows code-signing certificate issuance operation completed.' -Tag 'Trace'
  }
}
