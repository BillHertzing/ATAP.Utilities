function Test-PkiIssuingCaReadiness {
  <#
  .SYNOPSIS
  Checks that each issuing CA can sign a CRL: files present, chain to its root, key decrypts and matches the certificate.
  .DESCRIPTION
  The read-only preflight of plan L-7 (formerly Invoke-L7-IssuingCrls.ps1 -CheckOnly and
  L7-Preflight-Probe.ps1), made repeatable. For each organization (Pki.Organizations, or
  -Organization) and its issuing CA folder <CaBasePath>\<token>\<issuing stem>:

  1. The CA certificate, the encrypted key and the root certificate
     (<PublicStagingPath>\<token>\<root stem>.crt) are present.
  2. The CA certificate equals the public copy <PublicStagingPath>\<token>\<issuing stem>.crt.
  3. The CA certificate chains to the root with openssl verify -x509_strict.
  4. The key decrypts in memory with the organization's IssuingPassphraseSecretName and its
     public key equals the certificate's.
  5. ca.cnf exists (required to re-sign a CRL).

  The current CRL (crl\<stem>.crl) is reported (number, nextUpdate, days left, validity) but is
  not a readiness failure: an expired CRL is exactly what a renewal fixes.

  Nothing in the CA folder is written. The passphrase is resolved into a transient, ACL-restricted
  file in a restricted working folder that is zero-overwritten and removed at the end; no key is
  decrypted to disk and no secret value is returned or logged.
  .PARAMETER Organization
  Organization entries instead of the Pki.Organizations setting (same shape).
  .PARAMETER CaBasePath
  Root of the CA folders. Default: the Pki.CaBasePath setting.
  .PARAMETER PublicStagingPath
  Folder holding the public copies as <token>\<stem>.crt (the ceremony public\pki folder).
  .PARAMETER WorkingDirectory
  Parent for the restricted working folder. Default: the system temporary folder.
  .PARAMETER SecretStoreType
  Secret store selector passed to Get-SecretATAP.
  .PARAMETER EvidencePath
  Optional folder for a JSON evidence file (PkiIssuingCaReadiness-<UTC stamp>.json).
  .OUTPUTS
  System.Management.Automation.PSCustomObject, one per issuing CA, with Checks, Failures and IsReady.
  .EXAMPLE
  Test-PkiIssuingCaReadiness -PublicStagingPath 'C:\ProgramData\ATAP\PKI\Ceremony\public\pki'
  .EXAMPLE
  Test-PkiIssuingCaReadiness -PublicStagingPath $staging -EvidencePath 'D:\ATAPArtifacts\AgentWork\Sprint0017\PKI\Evidence' | Where-Object { -not $_.IsReady }
  .NOTES
  Reads the issuing passphrases; run elevated as an account that can read them. Writes nothing in the CA folders.
  .LINK
  https://github.com/whertzing/ATAP.Utilities
  #>
  [CmdletBinding()]
  [OutputType([PSCustomObject])]
  param(
    [object[]] $Organization,
    [string] $CaBasePath,
    [Parameter(Mandatory)] [ValidateScript({ Test-Path -LiteralPath $_ -PathType Container })] [string] $PublicStagingPath,
    [string] $WorkingDirectory = [System.IO.Path]::GetTempPath(),
    [ValidateNotNullOrEmpty()] [string] $SecretStoreType = 'BitwardenSecretsManager',
    [string] $EvidencePath
  )
  begin {
    $fn = 'Test-PkiIssuingCaReadiness'
    $mn = 'ATAP.Utilities.Security.PKI.PowerShell'
    Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Debug -Message 'Entering function.' -Tag 'Trace'
    # A read-only check: a caller's -WhatIf (Invoke-PkiIssuingCrlRenewal -WhatIf) must not skip the
    # working folder or, worse, the deletion of the transient passphrase file.
    $WhatIfPreference = $false
    $caRoot = if ($PSBoundParameters.ContainsKey('CaBasePath')) { $CaBasePath } else { [string](Resolve-PkiSetting -Member 'CaBasePath') }
    if ([string]::IsNullOrWhiteSpace($caRoot)) { throw 'No CaBasePath: pass -CaBasePath or set the Pki.CaBasePath host setting.' }
    $organizations = if ($PSBoundParameters.ContainsKey('Organization')) { @(Get-PkiOrganizationSetting -Organization $Organization) } else { @(Get-PkiOrganizationSetting) }
    if ($organizations.Count -eq 0) { throw 'No organizations: pass -Organization or set Pki.Organizations.' }
    if ($EvidencePath) { $null = New-Item -ItemType Directory -Path $EvidencePath -Force }
    $stamp = [datetime]::UtcNow.ToString('yyyyMMddTHHmmss')
    $results = [System.Collections.Generic.List[object]]::new()
  }
  process {
    $work = New-PkiRestrictedDirectory -Path (Join-Path $WorkingDirectory "PkiReadiness-$stamp-$([guid]::NewGuid().ToString('N').Substring(0, 8))")
    try {
      foreach ($org in $organizations) {
        $stem = $org.IssuingCaFileStem
        $dir = Join-Path $caRoot "$($org.Token)\$stem"
        $crt = Join-Path $dir "$stem.crt"
        $key = Join-Path $dir "private\$stem.key.pem"
        $cnf = Join-Path $dir 'ca.cnf'
        $crl = Join-Path $dir "crl\$stem.crl"
        $rootCrt = Join-Path $PublicStagingPath "$($org.Token)\$($org.RootCaFileStem).crt"
        $publicCrt = Join-Path $PublicStagingPath "$($org.Token)\$stem.crt"
        $checks = [ordered]@{}
        $record = [ordered]@{
          OrganizationToken = $org.Token; CaFileStem = $stem; CaDirectory = $dir; ConfigurationPath = $cnf
          Subject = $null; Thumbprint = $null; NotAfter = $null; Checks = $checks; CurrentCrl = $null; Failures = @(); IsReady = $false
        }
        try {
          $checks.CertificatePresent = Test-Path -LiteralPath $crt -PathType Leaf
          $checks.KeyPresent = Test-Path -LiteralPath $key -PathType Leaf
          $checks.RootCertificatePresent = Test-Path -LiteralPath $rootCrt -PathType Leaf
          $checks.ConfigurationPresent = Test-Path -LiteralPath $cnf -PathType Leaf
          if (-not ($checks.CertificatePresent -and $checks.KeyPresent -and $checks.RootCertificatePresent)) { throw 'Required files are missing; later checks were not run.' }

          $cert = [System.Security.Cryptography.X509Certificates.X509Certificate2]::new($crt)
          $record.Subject = $cert.Subject; $record.Thumbprint = $cert.Thumbprint; $record.NotAfter = $cert.NotAfter.ToUniversalTime().ToString('u')
          $checks.PublicCopyMatches = (Test-Path -LiteralPath $publicCrt -PathType Leaf) -and
            ([System.Security.Cryptography.X509Certificates.X509Certificate2]::new($publicCrt).Thumbprint -eq $cert.Thumbprint)

          # PEM copies (public data): OpenSSL 3.1 cannot read a DER -CAfile.
          $crtPem = Join-Path $work "$($org.Token)-$stem.pem"
          $rootPem = Join-Path $work "$($org.Token)-$($org.RootCaFileStem).pem"
          [System.IO.File]::WriteAllText($crtPem, $cert.ExportCertificatePem(), [System.Text.Encoding]::ASCII)
          [System.IO.File]::WriteAllText($rootPem, [System.Security.Cryptography.X509Certificates.X509Certificate2]::new($rootCrt).ExportCertificatePem(), [System.Text.Encoding]::ASCII)
          $verify = Invoke-PkiOpenSslProbe -Operation 'verify issuing certificate chain' -ArgumentList @('verify', '-x509_strict', '-CAfile', $rootPem, $crtPem)
          $checks.ChainsToRoot = $verify.ExitCode -eq 0 -and $verify.Text -match ': OK\s*$'

          if ([string]::IsNullOrWhiteSpace($org.IssuingPassphraseSecretName)) { throw "Pki.Organizations entry '$($org.Token)' has no IssuingPassphraseSecretName." }
          $pass = New-PkiTransientPassphraseFile -SecretName $org.IssuingPassphraseSecretName -SecretStoreType $SecretStoreType -Directory $work
          try {
            $keyPub = Invoke-PkiOpenSslProbe -Operation 'decrypt issuing key in memory' -ArgumentList @('pkey', '-in', $key, '-passin', "file:$pass", '-pubout')
          } finally {
            Remove-PkiTransientPassphraseFile -Path $pass
          }
          $certPub = Invoke-PkiOpenSslProbe -Operation 'read certificate public key' -ArgumentList @('x509', '-in', $crtPem, '-noout', '-pubkey')
          $checks.KeyDecrypts = $keyPub.ExitCode -eq 0
          $checks.KeyMatchesCertificate = $checks.KeyDecrypts -and $certPub.ExitCode -eq 0 -and $keyPub.Text.Trim() -eq $certPub.Text.Trim()

          if (Test-Path -LiteralPath $crl -PathType Leaf) {
            $current = Test-PkiCertificateRevocationList -CrlPath $crl -CaCertificatePath $crt
            $record.CurrentCrl = [ordered]@{ Path = $crl; CrlNumberHex = $current.CrlNumberHex; NextUpdate = $(if ($current.NextUpdate) { $current.NextUpdate.ToString('u') }); RemainingDays = $current.RemainingDays; IsValid = $current.IsValid; Failures = $current.Failures }
          } else {
            $record.CurrentCrl = [ordered]@{ Path = $crl; CrlNumberHex = $null; NextUpdate = $null; RemainingDays = $null; IsValid = $false; Failures = @('No CRL yet.') }
          }
        } catch {
          $record.Failures = @("Error: $($_.Exception.Message)")
        }
        $record.Failures = @($checks.GetEnumerator() | Where-Object { $_.Value -ne $true } | ForEach-Object { $_.Key }) + @($record.Failures)
        $record.IsReady = $record.Failures.Count -eq 0
        $level = if ($record.IsReady) { 'Verbose' } else { 'Important' }
        Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level $level -Message "$($org.Token)/$($stem): ready=$($record.IsReady) $(if (-not $record.IsReady) { 'failures: ' + ($record.Failures -join '; ') })" -Tag 'Readiness'
        $out = [PSCustomObject]$record
        $results.Add($out)
        $out
      }
    } finally {
      $null = Remove-PkiSensitiveTree -Path $work
    }
  }
  end {
    if ($EvidencePath) {
      $json = Join-Path $EvidencePath "PkiIssuingCaReadiness-$stamp.json"
      [ordered]@{ Check = 'IssuingCaReadiness'; Host = $env:COMPUTERNAME; RunAtUtc = $stamp; Passed = -not ($results | Where-Object { -not $_.IsReady }); Results = $results } |
        ConvertTo-Json -Depth 6 | Set-Content -LiteralPath $json -Encoding utf8
      Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Important -Message "Evidence written to '$json'." -Tag 'Evidence'
    }
    Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Debug -Message 'Leaving function.' -Tag 'Trace'
  }
}
