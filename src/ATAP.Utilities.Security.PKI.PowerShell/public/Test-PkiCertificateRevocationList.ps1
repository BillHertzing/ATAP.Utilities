function Test-PkiCertificateRevocationList {
  <#
  .SYNOPSIS
  Parses a CRL and checks its signature, issuer, AKI, number and nextUpdate against a CA certificate.
  .DESCRIPTION
  Returns a typed result rather than throwing, so publishers and health checks can report each
  failure separately. IsValid is true only when every check passes:

  - the CRL parses (DER or PEM) and is a version 2 CRL;
  - its signature verifies with the given CA certificate;
  - its issuer equals the CA certificate's subject;
  - it carries an Authority Key Identifier equal to the CA certificate's Subject Key Identifier;
  - it has a CRL number, and the number is greater than PreviousCrlPath's when that is given;
  - its nextUpdate is in the future, with at least MinimumRemainingDays left when that is given.
  .PARAMETER CrlPath
  CRL to check (DER or PEM).
  .PARAMETER CaCertificatePath
  Certificate of the CA expected to have signed the CRL (DER or PEM). It is handed to OpenSSL as a
  temporary PEM copy, so the result does not depend on which OpenSSL version is first on PATH.
  .PARAMETER PreviousCrlPath
  Optional earlier CRL of the same CA; the new CRL number must be greater.
  .PARAMETER MinimumRemainingDays
  Optional minimum days left before nextUpdate.
  .OUTPUTS
  System.Management.Automation.PSCustomObject
  .EXAMPLE
  Test-PkiCertificateRevocationList -CrlPath 'C:\ProgramData\ATAP\PKI\Publish\pki\foundation\issuing-r2-1.crl' -CaCertificatePath 'C:\ProgramData\ATAP\PKI\Publish\pki\foundation\issuing-r2-1.crt'
  .NOTES
  Uses OpenSSL for signature verification and parsing.
  .LINK
  https://github.com/whertzing/ATAP.Utilities
  #>
  [CmdletBinding()]
  [OutputType([PSCustomObject])]
  param(
    [Parameter(Mandatory, ValueFromPipelineByPropertyName)] [ValidateScript({ Test-Path -LiteralPath $_ -PathType Leaf })] [string] $CrlPath,
    [Parameter(Mandatory)] [ValidateScript({ Test-Path -LiteralPath $_ -PathType Leaf })] [string] $CaCertificatePath,
    [ValidateScript({ Test-Path -LiteralPath $_ -PathType Leaf })] [string] $PreviousCrlPath,
    [ValidateRange(0, 3650)] [int] $MinimumRemainingDays = 0
  )
  begin {
    $fn = 'Test-PkiCertificateRevocationList'
    $mn = 'ATAP.Utilities.Security.PKI.PowerShell'
    Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Debug -Message 'Entering function.' -Tag 'Trace'

    $caCertificate = [System.Security.Cryptography.X509Certificates.X509Certificate2]::new($CaCertificatePath)
    $caSki = ($caCertificate.Extensions | Where-Object { $_ -is [System.Security.Cryptography.X509Certificates.X509SubjectKeyIdentifierExtension] } | Select-Object -First 1)
    $caSkiHex = if ($caSki) { $caSki.SubjectKeyIdentifier.ToUpperInvariant() } else { $null }

    $getInform = {
      param([string] $Path)
      $head = [System.IO.File]::ReadAllBytes($Path) | Select-Object -First 10
      if ([System.Text.Encoding]::ASCII.GetString([byte[]]$head) -like '-----BEG*') { 'PEM' } else { 'DER' }
    }
    $readCrl = {
      param([string] $Path)
      $inform = & $getInform $Path
      $fields = Invoke-OpenSslCommand -Operation 'read CRL fields' -ArgumentList @('crl', '-inform', $inform, '-in', $Path, '-noout', '-issuer', '-lastupdate', '-nextupdate', '-crlnumber')
      $text = Invoke-OpenSslCommand -Operation 'read CRL text' -ArgumentList @('crl', '-inform', $inform, '-in', $Path, '-noout', '-text', '-nameopt', 'RFC2253')
      [PSCustomObject]@{ Inform = $inform; Fields = ($fields.Output -join "`n"); Text = ($text.Output -join "`n") }
    }
    $parseDate = {
      param([string] $Value)
      $normalized = ($Value -replace '\s+', ' ').Trim()
      [datetime]::ParseExact($normalized, 'MMM d HH:mm:ss yyyy \G\M\T', [System.Globalization.CultureInfo]::InvariantCulture,
        [System.Globalization.DateTimeStyles]::AssumeUniversal -bor [System.Globalization.DateTimeStyles]::AdjustToUniversal)
    }
    $parseNumber = {
      param([string] $Fields)
      $match = [regex]::Match($Fields, '(?m)^crlNumber=0x([0-9A-Fa-f]+)\s*$')
      if (-not $match.Success) { return $null }
      [System.Numerics.BigInteger]::Parse('0' + $match.Groups[1].Value, [System.Globalization.NumberStyles]::HexNumber)
    }
  }
  process {
    $failures = [System.Collections.Generic.List[string]]::new()
    $result = [ordered]@{
      CrlPath = [System.IO.Path]::GetFullPath($CrlPath)
      CaCertificatePath = [System.IO.Path]::GetFullPath($CaCertificatePath)
      Encoding = $null
      Parsed = $false
      SignatureValid = $false
      IssuerMatches = $false
      AuthorityKeyIdentifierMatches = $false
      CrlNumber = $null
      CrlNumberHex = $null
      NumberIncremented = $null
      ThisUpdate = $null
      NextUpdate = $null
      RemainingDays = $null
      IsExpired = $null
      RevokedSerialNumbers = @()
      Sha256 = (Get-FileHash -LiteralPath $CrlPath -Algorithm SHA256).Hash
      Failures = $null
      IsValid = $false
    }

    try {
      $crl = & $readCrl $CrlPath
      $result.Encoding = $crl.Inform
      $result.Parsed = $true
    } catch {
      $failures.Add("The CRL does not parse: $($_.Exception.Message)")
    }

    if ($result.Parsed) {
      if ($crl.Text -notmatch 'Version 2 \(0x1\)') { $failures.Add('The CRL is not a version 2 CRL.') }

      # -CAfile gets a temporary PEM copy: OpenSSL 3.1 cannot read a DER CAfile (later versions can),
      # and published .crt files and store-CA state folders are DER. The copy holds public data only.
      $caPem = Join-Path ([System.IO.Path]::GetTempPath()) ('pki-crl-ca-{0}.pem' -f [guid]::NewGuid().ToString('N'))
      try {
        [System.IO.File]::WriteAllText($caPem, $caCertificate.ExportCertificatePem(), [System.Text.Encoding]::ASCII)
        $verifyOutput = @(& (Get-Command -Name 'openssl' -CommandType Application | Select-Object -First 1).Source crl -inform $crl.Inform -in $CrlPath -noout -CAfile $caPem 2>&1 | ForEach-Object { [string]$_ })
        $result.SignatureValid = ($LASTEXITCODE -eq 0) -and [bool]($verifyOutput -match '^verify OK')
      } finally {
        Remove-Item -LiteralPath $caPem -Force -ErrorAction SilentlyContinue -WhatIf:$false -Confirm:$false
      }
      if (-not $result.SignatureValid) { $failures.Add('The CRL signature does not verify with the CA certificate.') }

      $issuerMatch = [regex]::Match($crl.Text, '(?m)^\s*Issuer: (.+)$')
      $crlIssuer = if ($issuerMatch.Success) { $issuerMatch.Groups[1].Value.Trim() } else { '' }
      $caSubject = $caCertificate.SubjectName.Format($false) -replace ', ', ','
      $result.IssuerMatches = ($crlIssuer -replace ', ', ',') -eq $caSubject -or ($crlIssuer -replace ',\s*', ', ') -eq $caCertificate.Subject
      if (-not $result.IssuerMatches) { $failures.Add("The CRL issuer '$crlIssuer' differs from the CA subject '$($caCertificate.Subject)'.") }

      $akiMatch = [regex]::Match($crl.Text, '(?ms)X509v3 Authority Key Identifier:\s*\n\s*(?:keyid:)?([0-9A-Fa-f:]+)')
      if (-not $akiMatch.Success) {
        $failures.Add('The CRL has no Authority Key Identifier (crl_ext missing).')
      } elseif ($null -eq $caSkiHex) {
        $failures.Add('The CA certificate has no Subject Key Identifier to compare with the CRL AKI.')
      } else {
        $result.AuthorityKeyIdentifierMatches = ($akiMatch.Groups[1].Value -replace ':', '').ToUpperInvariant() -eq $caSkiHex
        if (-not $result.AuthorityKeyIdentifierMatches) { $failures.Add('The CRL Authority Key Identifier differs from the CA Subject Key Identifier.') }
      }

      $number = & $parseNumber $crl.Fields
      if ($null -eq $number) {
        $failures.Add('The CRL has no CRL number.')
      } else {
        $result.CrlNumber = [string]$number
        $result.CrlNumberHex = $number.ToString('X')
        if ($PreviousCrlPath) {
          $previousNumber = $null
          try { $previousNumber = & $parseNumber (& $readCrl $PreviousCrlPath).Fields } catch { $previousNumber = $null }
          if ($null -eq $previousNumber) {
            $failures.Add('The previous CRL has no readable CRL number.')
          } else {
            $result.NumberIncremented = $number -gt $previousNumber
            if (-not $result.NumberIncremented) { $failures.Add("The CRL number $number is not greater than the previous CRL's $previousNumber.") }
          }
        }
      }

      $lastUpdate = [regex]::Match($crl.Fields, '(?m)^lastUpdate=(.+)$')
      $nextUpdate = [regex]::Match($crl.Fields, '(?m)^nextUpdate=(.+)$')
      if ($lastUpdate.Success) { $result.ThisUpdate = & $parseDate $lastUpdate.Groups[1].Value }
      if (-not $nextUpdate.Success -or $nextUpdate.Groups[1].Value.Trim() -eq 'NONE') {
        $failures.Add('The CRL has no nextUpdate.')
      } else {
        $result.NextUpdate = & $parseDate $nextUpdate.Groups[1].Value
        $result.RemainingDays = [math]::Round(($result.NextUpdate - [datetime]::UtcNow).TotalDays, 2)
        $result.IsExpired = $result.NextUpdate -le [datetime]::UtcNow
        if ($result.IsExpired) { $failures.Add("The CRL expired at $($result.NextUpdate.ToString('u')).") }
        elseif ($result.RemainingDays -lt $MinimumRemainingDays) { $failures.Add("The CRL has $($result.RemainingDays) days left, fewer than $MinimumRemainingDays.") }
      }

      $result.RevokedSerialNumbers = @([regex]::Matches($crl.Text, '(?m)^\s*Serial Number: ([0-9A-Fa-f]+)\s*$') | ForEach-Object { $_.Groups[1].Value.ToUpperInvariant() })
    }

    $result.Failures = @($failures)
    $result.IsValid = $failures.Count -eq 0
    Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Debug -Message "CRL '$CrlPath' checked: valid=$($result.IsValid), failures=$($failures.Count)." -Tag 'Crl'
    [PSCustomObject]$result
  }
  end {
    Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Debug -Message 'Leaving function.' -Tag 'Trace'
  }
}
