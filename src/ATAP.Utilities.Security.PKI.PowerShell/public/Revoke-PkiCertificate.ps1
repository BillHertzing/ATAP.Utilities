function Revoke-PkiCertificate {
  <#
  .SYNOPSIS
  Revokes a certificate in its issuing CA's database, and optionally publishes the new CRL and flushes host caches.
  .DESCRIPTION
  Identifies the certificate exactly: by its certificate file, or by a thumbprint that is resolved
  to one certificate in the CA's newcerts copies. A bare serial number is never accepted, because a
  mistyped serial would revoke the wrong certificate.

  Before revoking, the function checks that the CA issued the certificate (issuer name, Authority
  Key Identifier and a 'V' row for its serial in index.txt). A certificate that is already revoked
  is reported as AlreadyRevoked and nothing changes.

  keyCompromise and CACompromise take -CompromiseTime, recorded as the invalidity date.

  -Publish then signs a new CRL (New-PkiCertificateRevocationList) and publishes it
  (Publish-PkiCertificateRevocationList), which is cadence B: publish on every revocation.
  -FlushHost then runs Clear-PkiCrlCache on those hosts, so they stop using their cached CRL
  before its nextUpdate (design section 6.4).
  .PARAMETER ConfigurationPath
  The issuing CA's ca.cnf rendered by New-PkiCaConfiguration.
  .PARAMETER CertificatePath
  The certificate to revoke (public certificate file).
  .PARAMETER Thumbprint
  SHA-1 thumbprint of the certificate to revoke, resolved in the CA's newcerts folder.
  .PARAMETER Reason
  RFC 5280 reason.
  .PARAMETER CompromiseTime
  Time of compromise, for keyCompromise or CACompromise.
  .PARAMETER PassPhraseSecretName
  SecretName of the CA passphrase.
  .PARAMETER SecretStoreType
  Secret store selector passed to Get-SecretATAP.
  .PARAMETER EncryptionKeyPassPhrasePath
  Existing passphrase file, instead of a SecretName.
  .PARAMETER Publish
  Sign and publish a new CRL after revoking.
  .PARAMETER PublishPath
  Publication folder passed to Publish-PkiCertificateRevocationList. Default: the Pki.CrlPublishPath setting.
  .PARAMETER MirrorPath
  Optional mirror folder passed to Publish-PkiCertificateRevocationList.
  .PARAMETER FlushHost
  Hosts whose CRL caches Clear-PkiCrlCache flushes after publishing. Requires -Publish.
  .OUTPUTS
  System.Management.Automation.PSCustomObject
  .EXAMPLE
  Revoke-PkiCertificate -ConfigurationPath 'C:\ProgramData\ATAP\PKI\CA\foundation\issuing-r2-1\ca.cnf' -CertificatePath '.\old-server.crt' -Reason superseded -PassPhraseSecretName 'PKI.IssuingCA.Passphrase.ATAPFoundation.R2-1' -Publish -FlushHost 'utat022', 'utat01'
  .NOTES
  Revoking a live certificate is a HITL step.
  .LINK
  https://github.com/whertzing/ATAP.Utilities
  #>
  [CmdletBinding(SupportsShouldProcess = $true, ConfirmImpact = 'High', DefaultParameterSetName = 'Certificate')]
  [OutputType([PSCustomObject])]
  param(
    [Parameter(Mandatory)] [ValidateScript({ Test-Path -LiteralPath $_ -PathType Leaf })] [string] $ConfigurationPath,
    [Parameter(Mandatory, ParameterSetName = 'Certificate')] [ValidateScript({ Test-Path -LiteralPath $_ -PathType Leaf })] [string] $CertificatePath,
    [Parameter(Mandatory, ParameterSetName = 'Thumbprint')] [ValidatePattern('^[0-9A-Fa-f]{40}$')] [string] $Thumbprint,
    [Parameter(Mandatory)] [ValidateSet('unspecified', 'keyCompromise', 'CACompromise', 'affiliationChanged', 'superseded', 'cessationOfOperation')] [string] $Reason,
    [datetime] $CompromiseTime,
    [string] $PassPhraseSecretName,
    [ValidateNotNullOrEmpty()] [string] $SecretStoreType = 'BitwardenSecretsManager',
    [string] $EncryptionKeyPassPhrasePath,
    [switch] $Publish,
    [string] $PublishPath,
    [string] $MirrorPath,
    [string[]] $FlushHost
  )
  begin {
    $fn = 'Revoke-PkiCertificate'
    $mn = 'ATAP.Utilities.Security.PKI.PowerShell'
    Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Debug -Message 'Entering function.' -Tag 'Trace'
    if ($PSBoundParameters.ContainsKey('CompromiseTime') -and $Reason -notin @('keyCompromise', 'CACompromise')) {
      throw '-CompromiseTime applies only to keyCompromise and CACompromise.'
    }
    if ($FlushHost -and -not $Publish) { throw '-FlushHost requires -Publish: flushing caches before the new CRL is published has no effect.' }
    $ca = Get-PkiCaConfigurationInfo -ConfigurationPath $ConfigurationPath
    $caCertificate = [System.Security.Cryptography.X509Certificates.X509Certificate2]::new($ca.CaCertificatePath)
  }
  process {
    if ($PSCmdlet.ParameterSetName -eq 'Thumbprint') {
      $wanted = $Thumbprint.ToUpperInvariant()
      $found = @(Get-ChildItem -LiteralPath $ca.NewCertificatesPath -Filter '*.pem' -File -ErrorAction SilentlyContinue | Where-Object {
          try { [System.Security.Cryptography.X509Certificates.X509Certificate2]::new($_.FullName).Thumbprint -eq $wanted } catch { $false }
        })
      if ($found.Count -ne 1) { throw "Thumbprint $wanted matches $($found.Count) certificates issued by this CA; exactly one is required." }
      $CertificatePath = $found[0].FullName
    }

    $certificate = [System.Security.Cryptography.X509Certificates.X509Certificate2]::new($CertificatePath)
    if ($certificate.Issuer -ne $caCertificate.Subject) { throw "The certificate was issued by '$($certificate.Issuer)', not by this CA ('$($caCertificate.Subject)')." }
    $aki = $certificate.Extensions | Where-Object { $_.Oid.Value -eq '2.5.29.35' } | Select-Object -First 1
    $caSki = $caCertificate.Extensions | Where-Object { $_ -is [System.Security.Cryptography.X509Certificates.X509SubjectKeyIdentifierExtension] } | Select-Object -First 1
    if ($aki -and $caSki) {
      $akiKeyId = [System.Security.Cryptography.X509Certificates.X509AuthorityKeyIdentifierExtension]::new($aki.RawData, $false).KeyIdentifier
      if ($null -ne $akiKeyId -and [Convert]::ToHexString($akiKeyId.ToArray()) -ne $caSki.SubjectKeyIdentifier.ToUpperInvariant()) {
        throw 'The certificate Authority Key Identifier does not match this CA key.'
      }
    }

    $serial = $certificate.SerialNumber.ToUpperInvariant()
    $rows = @(Get-Content -LiteralPath $ca.DatabasePath | Where-Object { $_ -match '\S' } | ForEach-Object { , ($_ -split "`t") } |
        Where-Object { $_.Count -ge 4 -and $_[3].ToUpperInvariant().TrimStart('0') -eq $serial.TrimStart('0') })
    if ($rows.Count -ne 1) { throw "Serial $serial has $($rows.Count) rows in '$($ca.DatabasePath)'; exactly one is required." }

    $output = [ordered]@{
      SerialNumber = $serial
      Subject = $certificate.Subject
      Thumbprint = $certificate.Thumbprint
      Reason = $Reason
      CompromiseTime = $null
      Status = $null
      Crl = $null
      Publication = $null
      Flush = $null
    }

    if ($rows[0][0] -eq 'R') {
      $output.Status = 'AlreadyRevoked'
      Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Important -Message "Serial $serial is already revoked; nothing changed." -Tag 'Revocation'
      return [PSCustomObject]$output
    }
    if ($rows[0][0] -ne 'V') { throw "Serial $serial has status '$($rows[0][0])' in the CA database; only a valid certificate can be revoked." }

    if (-not $PSCmdlet.ShouldProcess("$($certificate.Subject) (serial $serial)", "Revoke with reason $Reason")) { return }

    $arguments = @('ca', '-batch', '-config', $ca.ConfigurationPath, '-revoke', $CertificatePath)
    if ($PSBoundParameters.ContainsKey('CompromiseTime')) {
      $stamp = $CompromiseTime.ToUniversalTime().ToString('yyyyMMddHHmmss') + 'Z'
      $arguments += @((@{ keyCompromise = '-crl_compromise'; CACompromise = '-crl_CA_compromise' }[$Reason]), $stamp)
      $output.CompromiseTime = $CompromiseTime.ToUniversalTime()
    } else {
      $arguments += @('-crl_reason', $Reason)
    }

    $passphrase = $null
    try {
      $passphrase = Get-PkiPassphraseFile -SecretName $PassPhraseSecretName -SecretStoreType $SecretStoreType -Path $EncryptionKeyPassPhrasePath -Directory $ca.SecretsPath
      Invoke-OpenSslCommand -Operation 'revoke certificate' -ArgumentList ($arguments + @('-passin', "file:$($passphrase.Path)")) | Out-Null
      $output.Status = 'Revoked'
      Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Important -Message "Revoked serial $serial ($($certificate.Subject)) with reason $Reason." -Tag 'Revocation'

      if ($Publish) {
        $crlParameters = @{ ConfigurationPath = $ca.ConfigurationPath; Confirm = $false }
        if ($passphrase.IsTransient) { $crlParameters.EncryptionKeyPassPhrasePath = $passphrase.Path } else { $crlParameters.EncryptionKeyPassPhrasePath = $EncryptionKeyPassPhrasePath }
        $output.Crl = New-PkiCertificateRevocationList @crlParameters
      }
    } finally {
      if ($passphrase -and $passphrase.IsTransient) { Remove-PkiTransientPassphraseFile -Path $passphrase.Path }
    }

    if ($Publish) {
      $publishParameters = @{
        CrlPath = $output.Crl.CrlPath
        CaCertificatePath = $ca.CaCertificatePath
        OrganizationToken = $ca.OrganizationToken
        CaFileStem = $ca.CaFileStem
        Confirm = $false
      }
      if ($PublishPath) { $publishParameters.PublishPath = $PublishPath }
      if ($MirrorPath) { $publishParameters.MirrorPath = $MirrorPath }
      $output.Publication = @(Publish-PkiCertificateRevocationList @publishParameters)
      if ($FlushHost) { $output.Flush = @(Clear-PkiCrlCache -ComputerName $FlushHost -Confirm:$false) }
    }
    [PSCustomObject]$output
  }
  end {
    Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Debug -Message 'Leaving function.' -Tag 'Trace'
  }
}
