function New-PkiStoreCaCertificateRevocationList {
  <#
  .SYNOPSIS
  Signs a CRL for a CA whose private key is a non-exportable key in the Windows certificate store, and checks it before returning.
  .DESCRIPTION
  New-PkiCertificateRevocationList signs with OpenSSL and a file key plus passphrase. The ATAP
  Consulting device issuing CAs (R2-Production F9732FF9, R2-NonProduction 646E587E) keep their keys
  as non-exportable CNG keys in LocalMachine\My, so OpenSSL cannot use them. This function signs
  with System.Security.Cryptography.X509Certificates.CertificateRevocationListBuilder and the store
  key, which never leaves CNG.

  State lives in -StatePath (one folder per CA, for example
  C:\ProgramData\ATAP\PKI\CA\consulting\device-nonproduction-r2-1):
  - crlnumber: the last CRL number used, decimal. The first CRL is 4096 (0x1000), as with the OpenSSL CAs.
  - revoked.json: the revoked leaves, an array of { SerialNumberHex, RevokedUtc, Reason }.
    Reason is an X509RevocationReason name (KeyCompromise, Superseded, CessationOfOperation,
    Unspecified, ...). A missing file means no revocations.
  - <CaFileStem>.crt: the CA certificate (DER), written on first use, used to check the CRL.

  The new CRL is written to a temporary file, checked with Test-PkiCertificateRevocationList
  against the CA certificate and the previous CRL (signature, AKI, CRL number increase, validity),
  and only then moved into place. crlnumber is updated only after the CRL is in place. A CRL that
  fails a check is not left in place: the previous CRL is kept.
  .PARAMETER CaThumbprint
  Thumbprint of the CA certificate in LocalMachine\My. It must be there exactly once with its key.
  .PARAMETER IssuerCertificate
  The CA certificate with its private key, instead of -CaThumbprint (tests use a throwaway CA).
  .PARAMETER CaFileStem
  File stem of the CA, for example device-nonproduction-r2-1.
  .PARAMETER StatePath
  The CA's state folder (crlnumber, revoked.json, CA certificate).
  .PARAMETER CrlValidityDays
  nextUpdate in days. Default 30 (the Pki.IssuingCrlValidityDays setting when present).
  .PARAMETER OutputPath
  CRL destination. Default: <StatePath>\crl\<CaFileStem>.crl.
  .PARAMETER Now
  The signing time (tests). Default: the current UTC time.
  .OUTPUTS
  System.Management.Automation.PSCustomObject (the Test-PkiCertificateRevocationList result, which carries CrlPath and CaCertificatePath, plus CaFileStem).
  .EXAMPLE
  New-PkiStoreCaCertificateRevocationList -CaThumbprint 646E587E2795A44C0F1C229CFBC33B3D29B10138 -CaFileStem device-nonproduction-r2-1 -StatePath 'C:\ProgramData\ATAP\PKI\CA\consulting\device-nonproduction-r2-1'
  .NOTES
  Signing a live CA's CRL is part of the publisher's scheduled work or a HITL step. The caller
  needs Read on the CA's CNG key file. No passphrase or secret is used.
  .LINK
  https://github.com/whertzing/ATAP.Utilities
  #>
  [CmdletBinding(SupportsShouldProcess = $true, ConfirmImpact = 'Medium', DefaultParameterSetName = 'Store')]
  [OutputType([PSCustomObject])]
  param(
    [Parameter(Mandatory, ParameterSetName = 'Store')] [ValidatePattern('^[0-9A-Fa-f]{40}$')] [string] $CaThumbprint,
    [Parameter(Mandatory, ParameterSetName = 'Certificate')] [System.Security.Cryptography.X509Certificates.X509Certificate2] $IssuerCertificate,
    [Parameter(Mandatory)] [ValidatePattern('(?-i)^[a-z0-9]+(-[a-z0-9]+)*$')] [string] $CaFileStem,
    [Parameter(Mandatory)] [string] $StatePath,
    [ValidateRange(1, 3650)] [int] $CrlValidityDays,
    [string] $OutputPath,
    [datetimeoffset] $Now
  )
  begin {
    $fn = 'New-PkiStoreCaCertificateRevocationList'
    $mn = 'ATAP.Utilities.Security.PKI.PowerShell'
    Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Debug -Message 'Entering function.' -Tag 'Trace'

    if (-not ('System.Security.Cryptography.X509Certificates.CertificateRevocationListBuilder' -as [type])) {
      throw 'CertificateRevocationListBuilder is not available: PowerShell 7.3 (.NET 7) or later is required.'
    }
    $days = if ($PSBoundParameters.ContainsKey('CrlValidityDays')) { $CrlValidityDays } else {
      $configured = $null
      try { $configured = Resolve-PkiSetting -Member 'IssuingCrlValidityDays' } catch { $configured = $null }
      if ($configured) { [int]$configured } else { 30 }
    }
    $state = [System.IO.Path]::GetFullPath($StatePath)
    $destination = if ($OutputPath) { [System.IO.Path]::GetFullPath($OutputPath) } else { Join-Path $state "crl\$CaFileStem.crl" }
    $crlNumberPath = Join-Path $state 'crlnumber'
    $revokedPath = Join-Path $state 'revoked.json'
    $caCertificatePath = Join-Path $state "$CaFileStem.crt"
    $signingTime = if ($PSBoundParameters.ContainsKey('Now')) { $Now.ToUniversalTime() } else { [datetimeoffset]::UtcNow }
    # Whole seconds: CRL times carry no fraction.
    $signingTime = [datetimeoffset]::new($signingTime.UtcTicks - ($signingTime.UtcTicks % [timespan]::TicksPerSecond), [timespan]::Zero)
  }
  process {
    $ownsIssuer = $false
    $issuer = $IssuerCertificate
    try {
      if ($PSCmdlet.ParameterSetName -eq 'Store') {
        $store = [System.Security.Cryptography.X509Certificates.X509Store]::new('My', 'LocalMachine')
        try {
          $store.Open([System.Security.Cryptography.X509Certificates.OpenFlags]'ReadOnly, OpenExistingOnly')
          $found = @($store.Certificates.Find([System.Security.Cryptography.X509Certificates.X509FindType]::FindByThumbprint, $CaThumbprint, $false))
        } finally { $store.Dispose() }
        if ($found.Count -ne 1) { throw "The CA certificate $CaThumbprint is in LocalMachine\My $($found.Count) times, not once." }
        $issuer = $found[0]
        $ownsIssuer = $true
      }
      if (-not $issuer.HasPrivateKey) { throw "The CA certificate $($issuer.Thumbprint) has no private key in this context." }
      $basic = $issuer.Extensions | Where-Object { $_ -is [System.Security.Cryptography.X509Certificates.X509BasicConstraintsExtension] } | Select-Object -First 1
      $usage = $issuer.Extensions | Where-Object { $_ -is [System.Security.Cryptography.X509Certificates.X509KeyUsageExtension] } | Select-Object -First 1
      if (-not $basic -or -not $basic.CertificateAuthority) { throw "The certificate $($issuer.Thumbprint) is not a CA." }
      if (-not $usage -or -not ($usage.KeyUsages -band [System.Security.Cryptography.X509Certificates.X509KeyUsageFlags]::CrlSign)) { throw "The CA certificate $($issuer.Thumbprint) lacks the cRLSign key usage." }
      if ($signingTime.AddDays($days) -gt [datetimeoffset]$issuer.NotAfter.ToUniversalTime()) {
        Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Important -Message "The CRL's nextUpdate would pass the CA's NotAfter $($issuer.NotAfter.ToUniversalTime().ToString('u')); it is capped there." -Tag 'Crl'
      }
      $nextUpdate = [datetimeoffset]::new([math]::Min($signingTime.AddDays($days).UtcTicks, ([datetimeoffset]$issuer.NotAfter.ToUniversalTime()).UtcTicks), [timespan]::Zero)

      if (-not $PSCmdlet.ShouldProcess($destination, "Sign a CRL for $CaFileStem ($($issuer.Thumbprint)) valid to $($nextUpdate.ToString('u'))")) { return }

      foreach ($folder in @($state, (Split-Path -Parent $destination))) {
        if (-not (Test-Path -LiteralPath $folder -PathType Container)) { $null = New-Item -ItemType Directory -Path $folder -Force }
      }
      if (-not (Test-Path -LiteralPath $caCertificatePath -PathType Leaf)) {
        [System.IO.File]::WriteAllBytes($caCertificatePath, $issuer.RawData)
      } elseif (-not [System.Linq.Enumerable]::SequenceEqual([byte[]][System.IO.File]::ReadAllBytes($caCertificatePath), [byte[]]$issuer.RawData)) {
        throw "The state folder's '$CaFileStem.crt' is not the signing CA's certificate: refusing to mix CAs in one state folder."
      }

      # CRL number: one more than both the state file and the CRL in place (never reused, never lower).
      $number = [System.Numerics.BigInteger]::new(4095)
      if (Test-Path -LiteralPath $crlNumberPath -PathType Leaf) { $number = [System.Numerics.BigInteger]::Parse((Get-Content -LiteralPath $crlNumberPath -Raw).Trim()) }
      $previousPath = if (Test-Path -LiteralPath $destination -PathType Leaf) { $destination } else { $null }
      if ($previousPath) {
        $previous = Test-PkiCertificateRevocationList -CrlPath $previousPath -CaCertificatePath $caCertificatePath
        if ($previous.SignatureValid -and $null -ne $previous.CrlNumber) {
          $previousNumber = [System.Numerics.BigInteger]::Parse([string]$previous.CrlNumber)
          if ($previousNumber -gt $number) { $number = $previousNumber }
        }
      }
      $number = $number + 1

      $builder = [System.Security.Cryptography.X509Certificates.CertificateRevocationListBuilder]::new()
      $entries = @()
      if (Test-Path -LiteralPath $revokedPath -PathType Leaf) {
        $entries = @(Get-Content -LiteralPath $revokedPath -Raw | ConvertFrom-Json)
      }
      $seen = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
      foreach ($entry in $entries) {
        $hex = ([string]$entry.SerialNumberHex).Trim()
        if ($hex -notmatch '^([0-9A-Fa-f]{2}){1,20}$') { throw "revoked.json has an invalid SerialNumberHex '$hex'." }
        if (-not $seen.Add($hex)) { throw "revoked.json lists serial $hex twice." }
        $when = [datetimeoffset]::Parse([string]$entry.RevokedUtc, [System.Globalization.CultureInfo]::InvariantCulture, [System.Globalization.DateTimeStyles]::AssumeUniversal)
        $reason = [System.Security.Cryptography.X509Certificates.X509RevocationReason]::Unspecified
        if ($entry.Reason -and -not [enum]::TryParse([System.Security.Cryptography.X509Certificates.X509RevocationReason], [string]$entry.Reason, $true, [ref]$reason)) {
          throw "revoked.json has an unknown Reason '$($entry.Reason)' for serial $hex."
        }
        # RFC 5280 5.3.1: omit reasonCode rather than encode unspecified (0).
        $reasonOrNull = if ($reason -eq [System.Security.Cryptography.X509Certificates.X509RevocationReason]::Unspecified) { $null } else { $reason }
        $builder.AddEntry([Convert]::FromHexString($hex), $when, $reasonOrNull)
      }

      $rsaPadding = if ([System.Security.Cryptography.X509Certificates.RSACertificateExtensions]::GetRSAPublicKey($issuer)) { [System.Security.Cryptography.RSASignaturePadding]::Pkcs1 } else { $null }
      $der = $builder.Build($issuer, $number, $nextUpdate, [System.Security.Cryptography.HashAlgorithmName]::SHA384, $rsaPadding, $signingTime)

      $temporary = Join-Path (Split-Path -Parent $destination) ('{0}.{1}.crl.tmp' -f $CaFileStem, [guid]::NewGuid().ToString('N'))
      try {
        [System.IO.File]::WriteAllBytes($temporary, $der)
        $testParameters = @{ CrlPath = $temporary; CaCertificatePath = $caCertificatePath }
        if ($previousPath) { $testParameters.PreviousCrlPath = $previousPath }
        $check = Test-PkiCertificateRevocationList @testParameters
        if (-not $check.IsValid) { throw "The new CRL failed its checks and was not installed: $($check.Failures -join ' ')" }
        Move-Item -LiteralPath $temporary -Destination $destination -Force
      } finally {
        Remove-Item -LiteralPath $temporary -Force -ErrorAction SilentlyContinue -WhatIf:$false -Confirm:$false
      }
      Set-Content -LiteralPath $crlNumberPath -Value $number.ToString() -NoNewline -Encoding ascii

      $final = Test-PkiCertificateRevocationList -CrlPath $destination -CaCertificatePath $caCertificatePath
      Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Important -Message "Signed CRL $($final.CrlNumberHex) for $CaFileStem ($($issuer.Thumbprint)); nextUpdate $($final.NextUpdate.ToString('u')); $($entries.Count) revoked." -Tag 'Crl'
      # The check result already carries CrlPath and CaCertificatePath.
      $final | Add-Member -NotePropertyName CaFileStem -NotePropertyValue $CaFileStem -PassThru
    } catch {
      Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Error -Message "CRL signing failed for $($CaFileStem): $($_.Exception.Message)" -Tag 'Crl'
      throw
    } finally {
      if ($ownsIssuer -and $issuer) { $issuer.Dispose() }
    }
  }
  end {
    Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Debug -Message 'Leaving function.' -Tag 'Trace'
  }
}
