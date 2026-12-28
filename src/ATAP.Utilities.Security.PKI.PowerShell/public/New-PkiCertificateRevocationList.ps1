function New-PkiCertificateRevocationList {
  <#
  .SYNOPSIS
  Generates a CA's CRL in DER form and checks it before returning.
  .DESCRIPTION
  Runs openssl ca -gencrl with the CA's rendered configuration, which adds crl_ext (the Authority
  Key Identifier) and increments the CA's crlnumber. The CRL is converted to DER (RFC 5280
  section 4.2.1.13: an HTTP CDP serves DER), written beside the previous CRL atomically, and then
  checked with Test-PkiCertificateRevocationList against the CA certificate and the previous CRL.
  A CRL that fails a check is not left in place: the previous CRL is kept.
  .PARAMETER ConfigurationPath
  The CA's ca.cnf rendered by New-PkiCaConfiguration.
  .PARAMETER CrlValidityDays
  nextUpdate in days. Default: the configuration's default_crl_days.
  .PARAMETER OutputPath
  CRL destination. Default: <CaDirectory>\crl\<CaFileStem>.crl.
  .PARAMETER PassPhraseSecretName
  SecretName of the CA passphrase.
  .PARAMETER SecretStoreType
  Secret store selector passed to Get-SecretATAP.
  .PARAMETER EncryptionKeyPassPhrasePath
  Existing passphrase file, instead of a SecretName.
  .OUTPUTS
  System.Management.Automation.PSCustomObject (the Test-PkiCertificateRevocationList result plus OrganizationToken and CaFileStem).
  .EXAMPLE
  New-PkiCertificateRevocationList -ConfigurationPath 'C:\ProgramData\ATAP\PKI\CA\foundation\issuing-r2-1\ca.cnf' -PassPhraseSecretName 'PKI.IssuingCA.Passphrase.ATAPFoundation.A'
  .NOTES
  Signing a live CA's CRL is part of the publisher's scheduled work or a HITL step (plan L-7).
  .LINK
  https://github.com/whertzing/ATAP.Utilities
  #>
  [CmdletBinding(SupportsShouldProcess = $true, ConfirmImpact = 'Medium')]
  [OutputType([PSCustomObject])]
  param(
    [Parameter(Mandatory)] [ValidateScript({ Test-Path -LiteralPath $_ -PathType Leaf })] [string] $ConfigurationPath,
    [ValidateRange(1, 3650)] [int] $CrlValidityDays,
    [string] $OutputPath,
    [string] $PassPhraseSecretName,
    [ValidateNotNullOrEmpty()] [string] $SecretStoreType = 'BitwardenSecretsManager',
    [string] $EncryptionKeyPassPhrasePath
  )
  begin {
    $fn = 'New-PkiCertificateRevocationList'
    $mn = 'ATAP.Utilities.Security.PKI.PowerShell'
    Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Debug -Message 'Entering function.' -Tag 'Trace'
    $ca = Get-PkiCaConfigurationInfo -ConfigurationPath $ConfigurationPath
    $days = if ($PSBoundParameters.ContainsKey('CrlValidityDays')) { $CrlValidityDays } else { $ca.CrlValidityDays }
    $destination = if ($OutputPath) { [System.IO.Path]::GetFullPath($OutputPath) } else { Join-Path $ca.CrlDirectory "$($ca.CaFileStem).crl" }
    if (-not (Test-Path -LiteralPath $ca.CaCertificatePath -PathType Leaf)) { throw "The CA certificate does not exist: '$($ca.CaCertificatePath)'." }
  }
  process {
    if (-not $PSCmdlet.ShouldProcess($destination, "Sign a $days-day CRL for $($ca.OrganizationToken)/$($ca.CaFileStem)")) { return }

    $destinationDirectory = Split-Path -Parent $destination
    if (-not (Test-Path -LiteralPath $destinationDirectory -PathType Container)) { $null = New-Item -ItemType Directory -Path $destinationDirectory -Force }
    $token = [guid]::NewGuid().ToString('N')
    $pemPath = Join-Path $destinationDirectory "$($ca.CaFileStem).$token.pem.tmp"
    $derPath = Join-Path $destinationDirectory "$($ca.CaFileStem).$token.crl.tmp"
    $previousPath = if (Test-Path -LiteralPath $destination -PathType Leaf) { $destination } else { $null }

    $passphrase = $null
    try {
      $passphrase = Get-PkiPassphraseFile -SecretName $PassPhraseSecretName -SecretStoreType $SecretStoreType -Path $EncryptionKeyPassPhrasePath -Directory $ca.SecretsPath
      Invoke-OpenSslCommand -Operation 'generate CRL' -ArgumentList @(
        'ca', '-gencrl', '-batch', '-config', $ca.ConfigurationPath, '-crldays', [string]$days,
        '-passin', "file:$($passphrase.Path)", '-out', $pemPath
      ) | Out-Null
      Invoke-OpenSslCommand -Operation 'convert CRL to DER' -ArgumentList @('crl', '-in', $pemPath, '-outform', 'DER', '-out', $derPath) | Out-Null

      $testParameters = @{ CrlPath = $derPath; CaCertificatePath = $ca.CaCertificatePath }
      if ($previousPath) { $testParameters.PreviousCrlPath = $previousPath }
      $check = Test-PkiCertificateRevocationList @testParameters
      if (-not $check.IsValid) {
        throw "The new CRL failed its checks and was not installed: $($check.Failures -join ' ')"
      }
      Move-Item -LiteralPath $derPath -Destination $destination -Force
    } finally {
      if ($passphrase -and $passphrase.IsTransient) { Remove-PkiTransientPassphraseFile -Path $passphrase.Path }
      foreach ($temporary in @($pemPath, $derPath)) { Remove-Item -LiteralPath $temporary -Force -ErrorAction SilentlyContinue -WhatIf:$false -Confirm:$false }
    }

    $final = Test-PkiCertificateRevocationList -CrlPath $destination -CaCertificatePath $ca.CaCertificatePath
    Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Important -Message "Signed CRL $($final.CrlNumberHex) for $($ca.OrganizationToken)/$($ca.CaFileStem); nextUpdate $($final.NextUpdate.ToString('u')); $(@($final.RevokedSerialNumbers).Count) revoked." -Tag 'Crl'
    $final | Add-Member -NotePropertyName OrganizationToken -NotePropertyValue $ca.OrganizationToken -PassThru |
      Add-Member -NotePropertyName CaFileStem -NotePropertyValue $ca.CaFileStem -PassThru
  }
  end {
    Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Debug -Message 'Leaving function.' -Tag 'Trace'
  }
}
