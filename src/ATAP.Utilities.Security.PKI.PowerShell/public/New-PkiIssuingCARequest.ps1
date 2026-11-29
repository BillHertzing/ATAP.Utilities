function New-PkiIssuingCARequest {
  <#
  .SYNOPSIS
  Creates an issuing CA's encrypted private key and its certificate signing request.
  .DESCRIPTION
  Runs on the issuing host before the root ceremony. It creates an AES-256-encrypted ECDSA P-384
  key and a CSR for the issuing CA's subject. The root signs the CSR later with
  New-PkiSubordinateCACertificate. Neither the key nor the passphrase leaves the issuing host.

  The passphrase comes either from a SecretName, resolved with Get-SecretATAP into a transient,
  ACL-restricted file that is zero-overwritten and deleted afterwards, or from an existing
  passphrase file (offline ceremony or tests).
  .PARAMETER DistinguishedNameHash
  Issuing CA subject object returned by New-DistinguishedNameHash.
  .PARAMETER EncryptedPrivateKeyPath
  Destination of the encrypted private key.
  .PARAMETER CertificateRequestPath
  Destination of the CSR.
  .PARAMETER PassPhraseSecretName
  SecretName of the issuing-CA passphrase (for example PKI.IssuingCA.Passphrase.ATAPFoundation.R2-1).
  .PARAMETER SecretStoreType
  Secret store selector passed to Get-SecretATAP.
  .PARAMETER EncryptionKeyPassPhrasePath
  Existing passphrase file, instead of a SecretName.
  .PARAMETER TransientDirectory
  Directory for the transient passphrase file. Default: the key's directory.
  .PARAMETER ECCurve
  Key curve. Default secp384r1.
  .PARAMETER Force
  Replaces an existing key and CSR.
  .OUTPUTS
  System.Management.Automation.PSCustomObject with the key and CSR paths and the CSR SHA-256.
  .EXAMPLE
  New-PkiIssuingCARequest -DistinguishedNameHash (New-DistinguishedNameHash -CN 'ATAP Foundation Issuing CA R2-1' -O 'ATAP Foundation' -C 'US') -EncryptedPrivateKeyPath 'C:\ProgramData\ATAP\PKI\CA\foundation\issuing-r2-1\private\issuing-r2-1.key.pem' -CertificateRequestPath 'C:\ProgramData\ATAP\PKI\CA\foundation\issuing-r2-1\issuing-r2-1.csr' -PassPhraseSecretName 'PKI.IssuingCA.Passphrase.ATAPFoundation.R2-1'
  .NOTES
  Creating a live issuing-CA key is a HITL step (implementation plan L-4).
  .LINK
  https://github.com/whertzing/ATAP.Utilities
  #>
  [CmdletBinding(SupportsShouldProcess = $true, ConfirmImpact = 'High', DefaultParameterSetName = 'SecretName')]
  [OutputType([PSCustomObject])]
  param(
    [Parameter(Mandatory)] [PSObject] $DistinguishedNameHash,
    [Parameter(Mandatory)] [ValidateNotNullOrEmpty()] [string] $EncryptedPrivateKeyPath,
    [Parameter(Mandatory)] [ValidateNotNullOrEmpty()] [string] $CertificateRequestPath,
    [Parameter(Mandatory, ParameterSetName = 'SecretName')] [ValidateNotNullOrEmpty()] [string] $PassPhraseSecretName,
    [Parameter(ParameterSetName = 'SecretName')] [ValidateNotNullOrEmpty()] [string] $SecretStoreType = 'BitwardenSecretsManager',
    [Parameter(Mandatory, ParameterSetName = 'File')] [ValidateScript({ Test-Path -LiteralPath $_ -PathType Leaf })] [string] $EncryptionKeyPassPhrasePath,
    [string] $TransientDirectory,
    [ValidateSet('secp384r1', 'secp521r1')] [string] $ECCurve = 'secp384r1',
    [switch] $Force
  )
  begin {
    $fn = 'New-PkiIssuingCARequest'
    $mn = 'ATAP.Utilities.Security.PKI.PowerShell'
    Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Debug -Message 'Entering function.' -Tag 'Trace'
    if ([string]::IsNullOrWhiteSpace($DistinguishedNameHash.DNAsParameter)) { throw 'DistinguishedNameHash must contain DNAsParameter.' }
  }
  process {
    foreach ($path in @($EncryptedPrivateKeyPath, $CertificateRequestPath)) {
      $parent = Split-Path -Path $path -Parent
      if (-not (Test-Path -LiteralPath $parent -PathType Container)) { throw "The parent directory does not exist: '$parent'." }
      if ((Test-Path -LiteralPath $path -PathType Leaf) -and -not $Force) { throw "The file already exists: '$path'. Use -Force to replace it." }
    }
    if (-not $TransientDirectory) { $TransientDirectory = Split-Path -Path $EncryptedPrivateKeyPath -Parent }

    if (-not $PSCmdlet.ShouldProcess($EncryptedPrivateKeyPath, "Create an issuing-CA key and CSR for '$($DistinguishedNameHash.CN)'")) { return }

    $transientPath = $null
    try {
      $passPhrasePath = if ($PSCmdlet.ParameterSetName -eq 'SecretName') {
        $transientPath = New-PkiTransientPassphraseFile -SecretName $PassPhraseSecretName -SecretStoreType $SecretStoreType -Directory $TransientDirectory
        $transientPath
      } else {
        $EncryptionKeyPassPhrasePath
      }

      $null = New-EncryptedPrivateKey -EncryptedPrivateKeyPath $EncryptedPrivateKeyPath -EncryptionKeyPassPhrasePath $passPhrasePath -ECCurve $ECCurve -Force:$Force -Confirm:$false
      Invoke-OpenSslCommand -Operation 'create issuing-CA certificate signing request' -ArgumentList @(
        'req', '-new', '-batch', '-sha384', '-key', $EncryptedPrivateKeyPath,
        '-passin', "file:$passPhrasePath", '-subj', [string]$DistinguishedNameHash.DNAsParameter,
        '-out', $CertificateRequestPath
      ) | Out-Null
    } finally {
      if ($transientPath) { Remove-PkiTransientPassphraseFile -Path $transientPath }
    }

    [PSCustomObject]@{
      Subject = [string]$DistinguishedNameHash.DNAsParameter
      EncryptedPrivateKeyPath = (Get-Item -LiteralPath $EncryptedPrivateKeyPath).FullName
      CertificateRequestPath = (Get-Item -LiteralPath $CertificateRequestPath).FullName
      CertificateRequestSha256 = (Get-FileHash -LiteralPath $CertificateRequestPath -Algorithm SHA256).Hash
    }
  }
  end {
    Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Debug -Message 'Leaving function.' -Tag 'Trace'
  }
}
