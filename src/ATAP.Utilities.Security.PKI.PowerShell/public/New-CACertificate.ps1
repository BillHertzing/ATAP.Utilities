function New-CACertificate {
  <#
  .SYNOPSIS
  Creates a self-signed root CA certificate from an existing encrypted private key.
  .DESCRIPTION
  Requires an explicit subject descriptor, applies the selected extension profile, and never
  exports or logs private-key material. Use -ExtensionProfile v3_root with a root configuration
  rendered by New-PkiCaConfiguration for the two-tier roots (pathlen 1). The default v3_ca keeps
  the behaviour of the flat roots built from AUdefault.cnf (pathlen 0).
  .PARAMETER DistinguishedNameHash
  CA subject object returned by New-DistinguishedNameHash.
  .PARAMETER EncryptedPrivateKeyPath
  Existing encrypted CA private key.
  .PARAMETER EncryptionKeyPassPhrasePath
  Existing CA passphrase file.
  .PARAMETER ValidityPeriod
  Numeric validity period.
  .PARAMETER ValidityPeriodUnits
  days, weeks, or years.
  .PARAMETER CertificatePath
  Destination CA certificate path.
  .PARAMETER CertificateRequestConfigPath
  OpenSSL CA configuration path.
  .PARAMETER ExtensionProfile
  v3_ca (flat root, AUdefault.cnf) or v3_root (two-tier root, rendered PkiCaTemplate.cnf).
  .PARAMETER Force
  Allows replacement of an existing CA certificate file.
  .OUTPUTS
  System.IO.FileInfo
  .EXAMPLE
  New-CACertificate -DistinguishedNameHash $caDn -EncryptedPrivateKeyPath 'E:/root/private/root-r2.key.pem' -EncryptionKeyPassPhrasePath 'E:/root/secrets/pass.tmp' -ValidityPeriod 15 -ValidityPeriodUnits years -CertificatePath 'E:/root/root-r2.crt' -CertificateRequestConfigPath 'E:/root/ca.cnf' -ExtensionProfile v3_root
  .NOTES
  Root CA key creation and use require explicit human authorization and an offline, ACL-restricted location.
  .LINK
  https://github.com/whertzing/ATAP.Utilities
  #>
  [CmdletBinding(SupportsShouldProcess = $true, ConfirmImpact = 'High')]
  [OutputType([System.IO.FileInfo])]
  param(
    [Parameter(Mandatory, ValueFromPipelineByPropertyName)] [PSObject] $DistinguishedNameHash,
    [Parameter(Mandatory, ValueFromPipelineByPropertyName)] [ValidateScript({ Test-Path -LiteralPath $_ -PathType Leaf })] [string] $EncryptedPrivateKeyPath,
    [Parameter(Mandatory, ValueFromPipelineByPropertyName)] [ValidateScript({ Test-Path -LiteralPath $_ -PathType Leaf })] [string] $EncryptionKeyPassPhrasePath,
    [Parameter(Mandatory, ValueFromPipelineByPropertyName)] [ValidateRange(1, 1000)] [int] $ValidityPeriod,
    [Parameter(Mandatory, ValueFromPipelineByPropertyName)] [ValidateSet('days', 'weeks', 'years')] [string] $ValidityPeriodUnits,
    [Parameter(Mandatory, ValueFromPipelineByPropertyName)] [string] $CertificatePath,
    [Parameter(Mandatory, ValueFromPipelineByPropertyName)] [ValidateScript({ Test-Path -LiteralPath $_ -PathType Leaf })] [string] $CertificateRequestConfigPath,
    [Parameter(ValueFromPipelineByPropertyName)] [ValidateSet('v3_ca', 'v3_root')] [string] $ExtensionProfile = 'v3_ca',
    [switch] $Force
  )
  begin { $fn = 'New-CACertificate'; $mn = 'ATAP.Utilities.Security.PKI.PowerShell' }
  process {
    $parentPath = Split-Path -Path $CertificatePath -Parent
    if (-not (Test-Path -LiteralPath $parentPath -PathType Container)) { throw "The CA certificate parent directory does not exist: '$parentPath'." }
    if ((Test-Path -LiteralPath $CertificatePath -PathType Leaf) -and -not $Force) { throw "The CA certificate already exists: '$CertificatePath'. Use -Force to replace it." }
    if ([string]::IsNullOrWhiteSpace($DistinguishedNameHash.DNAsParameter)) { throw 'DistinguishedNameHash must contain DNAsParameter.' }
    $configText = [System.IO.File]::ReadAllText($CertificateRequestConfigPath)
    if ($configText -notmatch "(?m)^\[ $ExtensionProfile \]") { throw "The configuration '$CertificateRequestConfigPath' has no [ $ExtensionProfile ] section." }
    $validityDays = ConvertTo-CertificateValidityDays -ValidityPeriod $ValidityPeriod -ValidityPeriodUnits $ValidityPeriodUnits
    if (-not $PSCmdlet.ShouldProcess($CertificatePath, "Create self-signed CA certificate ($ExtensionProfile) for '$($DistinguishedNameHash.CN)'")) { return }

    # AUdefault.cnf names its CA database files through ATAP_PKI_CA_* environment variables, and
    # OpenSSL refuses to load a configuration that references an unset variable, even for 'req'.
    # Give each unset variable a value for this call only and restore the environment afterwards.
    $environmentNames = @('ATAP_PKI_CA_DATABASE', 'ATAP_PKI_CA_NEW_CERTS', 'ATAP_PKI_CA_SERIAL', 'ATAP_PKI_CA_CRLNUMBER', 'ATAP_PKI_CA_CERTIFICATE', 'ATAP_PKI_CA_PRIVATE_KEY')
    $savedEnvironment = @{}
    foreach ($name in $environmentNames) { $savedEnvironment[$name] = [Environment]::GetEnvironmentVariable($name, 'Process') }
    try {
      foreach ($name in $environmentNames) {
        if ([string]::IsNullOrEmpty($savedEnvironment[$name]) -and $configText -match "\`$ENV::$name\b") {
          [Environment]::SetEnvironmentVariable($name, $CertificatePath, 'Process')
        }
      }
      Invoke-OpenSslCommand -Operation 'create self-signed CA certificate' -ArgumentList @(
        'req', '-x509', '-new', '-batch', '-sha384', '-config', $CertificateRequestConfigPath,
        '-extensions', $ExtensionProfile, '-subj', [string]$DistinguishedNameHash.DNAsParameter,
        '-days', [string]$validityDays, '-key', $EncryptedPrivateKeyPath,
        '-passin', "file:$EncryptionKeyPassPhrasePath", '-out', $CertificatePath
      ) | Out-Null
    } finally {
      foreach ($name in $environmentNames) { [Environment]::SetEnvironmentVariable($name, $savedEnvironment[$name], 'Process') }
    }
    Get-Item -LiteralPath $CertificatePath
  }
  end { Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Debug -Message 'Leaving function.' -Tag 'Trace' }
}
