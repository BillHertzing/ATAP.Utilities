function New-PkiSubordinateCACertificate {
  <#
  .SYNOPSIS
  Signs an issuing-CA, interception-CA or device-issuing-CA request with a root CA.
  .DESCRIPTION
  Used in the root ceremony. Signs the CSR with the root's rendered configuration
  (New-PkiCaConfiguration -Role Root) and the v3_issuing_ca, v3_interception_ca or v3_device_ca
  profile. All three give pathlen 0, an EKU upper bound and the root's CDP and AIA. The
  interception profile adds the excluded name constraints; the device profile limits the EKU to
  clientAuth (design D-17).

  Validity caps: issuing CA 5 years (1825 days, design D-9); interception CA 1 year (365 days,
  because it carries no permitted-name constraint, design D-6 option C); device issuing CA 2 years
  (730 days, design D-19: its key is online and signs unattended).

  After signing, the function checks that the result is a CA certificate with pathlen 0 whose
  issuer is the root's subject, and fails if not. For a device issuing CA it also checks that the
  EKU is exactly clientAuth.
  .PARAMETER CertificateRequestPath
  The subordinate CA's CSR.
  .PARAMETER RootConfigurationPath
  The root's ca.cnf rendered by New-PkiCaConfiguration -Role Root.
  .PARAMETER CaProfile
  IssuingCA, InterceptionCA or DeviceIssuingCA.
  .PARAMETER ValidityPeriod
  Numeric validity period.
  .PARAMETER ValidityPeriodUnits
  days, weeks, or years.
  .PARAMETER CertificatePath
  Destination of the subordinate CA certificate.
  .PARAMETER PassPhraseSecretName
  SecretName of the root passphrase.
  .PARAMETER SecretStoreType
  Secret store selector passed to Get-SecretATAP.
  .PARAMETER EncryptionKeyPassPhrasePath
  Existing root passphrase file, instead of a SecretName (offline ceremony, tests).
  .PARAMETER Force
  Replaces an existing certificate file.
  .OUTPUTS
  System.Management.Automation.PSCustomObject
  .EXAMPLE
  New-PkiSubordinateCACertificate -CertificateRequestPath 'E:\requests\device-production-r2-1.csr' -RootConfigurationPath 'E:\foundation\root-r2\ca.cnf' -CaProfile DeviceIssuingCA -ValidityPeriod 2 -ValidityPeriodUnits years -CertificatePath 'E:\foundation\issued\device-production-r2-1.crt' -PassPhraseSecretName 'PKI.RootCA.Passphrase.ATAPFoundation.B'
  .EXAMPLE
  New-PkiSubordinateCACertificate -CertificateRequestPath 'E:\requests\issuing-r2-1.csr' -RootConfigurationPath 'E:\foundation\root-r2\ca.cnf' -CaProfile IssuingCA -ValidityPeriod 5 -ValidityPeriodUnits years -CertificatePath 'E:\foundation\issued\issuing-r2-1.crt' -EncryptionKeyPassPhrasePath 'E:\foundation\root-r2\secrets\pass.tmp'
  .NOTES
  Signing with a live root key is a HITL step (implementation plan L-5).
  .LINK
  https://github.com/whertzing/ATAP.Utilities
  #>
  [CmdletBinding(SupportsShouldProcess = $true, ConfirmImpact = 'High', DefaultParameterSetName = 'File')]
  [OutputType([PSCustomObject])]
  param(
    [Parameter(Mandatory)] [ValidateScript({ Test-Path -LiteralPath $_ -PathType Leaf })] [string] $CertificateRequestPath,
    [Parameter(Mandatory)] [ValidateScript({ Test-Path -LiteralPath $_ -PathType Leaf })] [string] $RootConfigurationPath,
    [Parameter(Mandatory)] [ValidateSet('IssuingCA', 'InterceptionCA', 'DeviceIssuingCA')] [string] $CaProfile,
    [Parameter(Mandatory)] [ValidateRange(1, 2000)] [int] $ValidityPeriod,
    [Parameter(Mandatory)] [ValidateSet('days', 'weeks', 'years')] [string] $ValidityPeriodUnits,
    [Parameter(Mandatory)] [ValidateNotNullOrEmpty()] [string] $CertificatePath,
    [Parameter(Mandatory, ParameterSetName = 'SecretName')] [ValidateNotNullOrEmpty()] [string] $PassPhraseSecretName,
    [Parameter(ParameterSetName = 'SecretName')] [ValidateNotNullOrEmpty()] [string] $SecretStoreType = 'BitwardenSecretsManager',
    [Parameter(Mandatory, ParameterSetName = 'File')] [ValidateScript({ Test-Path -LiteralPath $_ -PathType Leaf })] [string] $EncryptionKeyPassPhrasePath,
    [switch] $Force
  )
  begin {
    $fn = 'New-PkiSubordinateCACertificate'
    $mn = 'ATAP.Utilities.Security.PKI.PowerShell'
    Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Debug -Message 'Entering function.' -Tag 'Trace'
    $section = @{ IssuingCA = 'v3_issuing_ca'; InterceptionCA = 'v3_interception_ca'; DeviceIssuingCA = 'v3_device_ca' }[$CaProfile]
    $maximumDays = @{ IssuingCA = 1825; InterceptionCA = 365; DeviceIssuingCA = 730 }[$CaProfile]
  }
  process {
    $parent = Split-Path -Path $CertificatePath -Parent
    if (-not (Test-Path -LiteralPath $parent -PathType Container)) { throw "The certificate parent directory does not exist: '$parent'." }
    if ((Test-Path -LiteralPath $CertificatePath -PathType Leaf) -and -not $Force) { throw "The certificate already exists: '$CertificatePath'. Use -Force to replace it." }

    $configText = [System.IO.File]::ReadAllText($RootConfigurationPath)
    if ($configText -notmatch "(?m)^\[ $section \]") {
      throw "The configuration '$RootConfigurationPath' has no [ $section ] section. Use a root configuration rendered by New-PkiCaConfiguration -Role Root."
    }
    $rootCertificateMatch = [regex]::Match($configText, '(?m)^certificate = (.+)$')
    if (-not $rootCertificateMatch.Success) { throw "The configuration '$RootConfigurationPath' names no CA certificate." }
    $rootCertificatePath = $rootCertificateMatch.Groups[1].Value.Trim()
    if (-not (Test-Path -LiteralPath $rootCertificatePath -PathType Leaf)) { throw "The root certificate named by the configuration does not exist: '$rootCertificatePath'." }

    $validityDays = ConvertTo-CertificateValidityDays -ValidityPeriod $ValidityPeriod -ValidityPeriodUnits $ValidityPeriodUnits -MaximumDays $maximumDays
    $rootCertificate = [System.Security.Cryptography.X509Certificates.X509Certificate2]::new($rootCertificatePath)
    if ($rootCertificate.NotAfter -lt [datetime]::Now.AddDays($validityDays)) {
      throw "The root certificate expires $($rootCertificate.NotAfter.ToString('u')), before the requested $validityDays-day subordinate validity would end."
    }

    if (-not $PSCmdlet.ShouldProcess($CertificatePath, "Sign a $CaProfile certificate ($section, $validityDays days) with '$($rootCertificate.Subject)'")) { return }

    $transientPath = $null
    try {
      $passPhrasePath = if ($PSCmdlet.ParameterSetName -eq 'SecretName') {
        $secretsDirectory = Join-Path ([regex]::Match($configText, '(?m)^dir = (.+)$').Groups[1].Value.Trim()) 'secrets'
        $transientPath = New-PkiTransientPassphraseFile -SecretName $PassPhraseSecretName -SecretStoreType $SecretStoreType -Directory $secretsDirectory
        $transientPath
      } else {
        $EncryptionKeyPassPhrasePath
      }
      Invoke-OpenSslCommand -Operation "sign $CaProfile certificate" -ArgumentList @(
        'ca', '-batch', '-notext', '-config', $RootConfigurationPath, '-extensions', $section,
        '-in', $CertificateRequestPath, '-passin', "file:$passPhrasePath",
        '-days', [string]$validityDays, '-out', $CertificatePath
      ) | Out-Null
    } finally {
      if ($transientPath) { Remove-PkiTransientPassphraseFile -Path $transientPath }
    }

    $issued = [System.Security.Cryptography.X509Certificates.X509Certificate2]::new($CertificatePath)
    $basicConstraints = $issued.Extensions | Where-Object { $_ -is [System.Security.Cryptography.X509Certificates.X509BasicConstraintsExtension] } | Select-Object -First 1
    if ($null -eq $basicConstraints -or -not $basicConstraints.CertificateAuthority -or -not $basicConstraints.HasPathLengthConstraint -or $basicConstraints.PathLengthConstraint -ne 0) {
      throw "The issued certificate '$CertificatePath' is not a CA certificate with pathlen 0."
    }
    if ($CaProfile -eq 'DeviceIssuingCA') {
      $ekuValues = @($issued.Extensions | Where-Object { $_ -is [System.Security.Cryptography.X509Certificates.X509EnhancedKeyUsageExtension] } |
          ForEach-Object { $_.EnhancedKeyUsages } | ForEach-Object { $_.Value })
      if ($ekuValues.Count -ne 1 -or $ekuValues[0] -ne '1.3.6.1.5.5.7.3.2') {
        throw "The issued device issuing CA certificate '$CertificatePath' does not carry exactly the clientAuth EKU."
      }
    }
    if ($issued.Issuer -ne $rootCertificate.Subject -or $issued.Subject -eq $issued.Issuer) {
      throw "The issued certificate '$CertificatePath' is not issued by '$($rootCertificate.Subject)'."
    }

    Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Important -Message "Signed $CaProfile '$($issued.Subject)' serial $($issued.SerialNumber) with '$($rootCertificate.Subject)'." -Tag 'Issuance'
    [PSCustomObject]@{
      Profile = $CaProfile
      CertificatePath = (Get-Item -LiteralPath $CertificatePath).FullName
      Subject = $issued.Subject
      Issuer = $issued.Issuer
      SerialNumber = $issued.SerialNumber
      Thumbprint = $issued.Thumbprint
      Sha256 = [Convert]::ToHexString([System.Security.Cryptography.SHA256]::HashData($issued.RawData))
      NotBefore = $issued.NotBefore
      NotAfter = $issued.NotAfter
    }
  }
  end {
    Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Debug -Message 'Leaving function.' -Tag 'Trace'
  }
}
