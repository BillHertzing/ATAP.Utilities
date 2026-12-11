function Invoke-PkiIssuingCrlRenewal {
  <#
  .SYNOPSIS
  Re-signs each issuing CA's CRL now, checks it independently, and optionally stages and publishes it, with evidence.
  .DESCRIPTION
  The operator-run renewal of the issuing CRLs (plan L-7 made repeatable; the manual fallback of
  L-11 while the scheduled publisher is not live). Invoke-PkiCrlPublisher remains the scheduled,
  unattended path; this function is for a deliberate, evidenced renewal by an administrator.

  For each organization (Pki.Organizations, or -Organization):

  1. Test-PkiIssuingCaReadiness: files, chain to the root, key matches the certificate, ca.cnf
     present. A CA that is not ready is not signed.
  2. New-PkiCertificateRevocationList with the CA's ca.cnf and IssuingPassphraseSecretName. It
     increments crlnumber, checks the new CRL against the CA certificate and the previous CRL
     (number must increase), and installs it only if every check passes.
  3. An independent openssl crl -CAfile verification, DER encoding, and nextUpdate equal to the
     requested validity (within one day).
  4. With -CopyToStaging, a verified copy to <PublicStagingPath>\<token>\<stem>.crl. A staged
     CRL with the same or a higher CRL number is never replaced (rollback protection).
  5. With -Publish, Publish-PkiCertificateRevocationList (CRL and CA certificate) to -PublishPath
     (default the Pki.CrlPublishPath setting), the optional mirror, or a remote delivery host.

  One CA's failure never stops the others. A first CRL (no ca.cnf yet) is not made here: that is
  the L-7 ceremony, recorded under Documentation\PkiWithCrl\StepRecords.

  Evidence: PkiIssuingCrlRenewal-<UTC stamp>.json in -EvidencePath (not written under -WhatIf).
  .PARAMETER Organization
  Organization entries instead of the Pki.Organizations setting.
  .PARAMETER CaBasePath
  Root of the CA folders. Default: the Pki.CaBasePath setting.
  .PARAMETER PublicStagingPath
  Folder holding the public copies as <token>\<stem>.crt and .crl (the ceremony public\pki folder).
  .PARAMETER EvidencePath
  Folder for the JSON evidence file.
  .PARAMETER CrlValidityDays
  nextUpdate in days. Default: the CA configuration's default_crl_days.
  .PARAMETER CopyToStaging
  Copy each new CRL into PublicStagingPath.
  .PARAMETER Publish
  Publish each new CRL and its CA certificate with Publish-PkiCertificateRevocationList.
  .PARAMETER PublishPath
  Publication folder for -Publish. Default: the Pki.CrlPublishPath setting.
  .PARAMETER MirrorPath
  Optional mirror folder for -Publish.
  .PARAMETER ComputerName
  Delivery host for -Publish when it is not this host (PowerShell 7 remoting).
  .PARAMETER WorkingDirectory
  Parent for the restricted working folder of the readiness check.
  .PARAMETER SecretStoreType
  Secret store selector passed to Get-SecretATAP.
  .OUTPUTS
  System.Management.Automation.PSCustomObject, one per issuing CA.
  .EXAMPLE
  Invoke-PkiIssuingCrlRenewal -PublicStagingPath 'C:\ProgramData\ATAP\PKI\Ceremony\public\pki' -EvidencePath 'D:\ATAPArtifacts\AgentWork\Sprint0017\PKI\Evidence\Renewal' -WhatIf
  .EXAMPLE
  Invoke-PkiIssuingCrlRenewal -PublicStagingPath $staging -EvidencePath $evidence -CopyToStaging -Publish
  .NOTES
  Signs with the issuing-CA keys. A live run is a HITL step: run elevated, as an account that can
  read the issuing passphrases, after Test-PkiIssuingCaReadiness passes.
  .LINK
  https://github.com/whertzing/ATAP.Utilities
  #>
  [CmdletBinding(SupportsShouldProcess = $true, ConfirmImpact = 'High')]
  [OutputType([PSCustomObject])]
  param(
    [object[]] $Organization,
    [string] $CaBasePath,
    [Parameter(Mandatory)] [ValidateScript({ Test-Path -LiteralPath $_ -PathType Container })] [string] $PublicStagingPath,
    [Parameter(Mandatory)] [ValidateNotNullOrEmpty()] [string] $EvidencePath,
    [ValidateRange(1, 3650)] [int] $CrlValidityDays,
    [switch] $CopyToStaging,
    [switch] $Publish,
    [string] $PublishPath,
    [string] $MirrorPath,
    [string] $ComputerName,
    [string] $WorkingDirectory = [System.IO.Path]::GetTempPath(),
    [ValidateNotNullOrEmpty()] [string] $SecretStoreType = 'BitwardenSecretsManager'
  )
  begin {
    $fn = 'Invoke-PkiIssuingCrlRenewal'
    $mn = 'ATAP.Utilities.Security.PKI.PowerShell'
    Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Debug -Message 'Entering function.' -Tag 'Trace'
    if (-not $Publish -and ($PublishPath -or $MirrorPath -or $ComputerName)) { throw '-PublishPath, -MirrorPath and -ComputerName need -Publish.' }
    $readinessParameters = @{ PublicStagingPath = $PublicStagingPath; WorkingDirectory = $WorkingDirectory; SecretStoreType = $SecretStoreType }
    if ($PSBoundParameters.ContainsKey('Organization')) { $readinessParameters.Organization = $Organization }
    if ($PSBoundParameters.ContainsKey('CaBasePath')) { $readinessParameters.CaBasePath = $CaBasePath }
    $organizations = if ($PSBoundParameters.ContainsKey('Organization')) { @(Get-PkiOrganizationSetting -Organization $Organization) } else { @(Get-PkiOrganizationSetting) }
    $publishParameters = @{ Confirm = $false; IncludeCaCertificate = $true }
    if ($PublishPath) { $publishParameters.PublishPath = $PublishPath }
    if ($MirrorPath) { $publishParameters.MirrorPath = $MirrorPath }
    if ($ComputerName) { $publishParameters.ComputerName = $ComputerName }
    $stamp = [datetime]::UtcNow.ToString('yyyyMMddTHHmmss')
    $results = [System.Collections.Generic.List[object]]::new()
    $whatIfRun = [bool]$WhatIfPreference
  }
  process {
    $readiness = @(Test-PkiIssuingCaReadiness @readinessParameters)
    foreach ($ready in $readiness) {
      $org = $organizations | Where-Object Token -EQ $ready.OrganizationToken | Select-Object -First 1
      $checks = [ordered]@{ Ready = [bool]$ready.IsReady }
      $record = [ordered]@{
        OrganizationToken = $ready.OrganizationToken; CaFileStem = $ready.CaFileStem; Status = $null
        PreviousCrlNumberHex = $ready.CurrentCrl.CrlNumberHex; PreviousNextUpdate = $ready.CurrentCrl.NextUpdate
        CrlPath = $null; CrlSha256 = $null; CrlNumberHex = $null; ThisUpdate = $null; NextUpdate = $null; RevokedCount = $null
        StagedPath = $null; Published = @(); Checks = $checks; Failures = @(); ReadinessFailures = @($ready.Failures)
      }
      try {
        if (-not $ready.IsReady) { throw "Not ready: $($ready.Failures -join '; ')" }
        if (-not $PSCmdlet.ShouldProcess("$($ready.OrganizationToken)/$($ready.CaFileStem)", 'Sign a new issuing CRL')) {
          $record.Status = 'WouldSign'
          $out = [PSCustomObject]$record; $results.Add($out); $out
          continue
        }
        $crlParameters = @{ ConfigurationPath = $ready.ConfigurationPath; PassPhraseSecretName = $org.IssuingPassphraseSecretName; SecretStoreType = $SecretStoreType; Confirm = $false }
        if ($PSBoundParameters.ContainsKey('CrlValidityDays')) { $crlParameters.CrlValidityDays = $CrlValidityDays }
        $crl = New-PkiCertificateRevocationList @crlParameters
        $ca = Get-PkiCaConfigurationInfo -ConfigurationPath $ready.ConfigurationPath
        $days = if ($PSBoundParameters.ContainsKey('CrlValidityDays')) { $CrlValidityDays } else { $ca.CrlValidityDays }

        $record.CrlPath = $crl.CrlPath
        $record.CrlSha256 = (Get-FileHash -LiteralPath $crl.CrlPath -Algorithm SHA256).Hash
        $record.CrlNumberHex = $crl.CrlNumberHex
        $record.ThisUpdate = $crl.ThisUpdate.ToString('u'); $record.NextUpdate = $crl.NextUpdate.ToString('u')
        $record.RevokedCount = @($crl.RevokedSerialNumbers).Count
        $checks.ModuleCheckValid = [bool]$crl.IsValid
        $checks.Der = $crl.Encoding -eq 'DER'
        # New-PkiCertificateRevocationList already refused a non-increasing number; this records it independently.
        $parseHex = { param([string] $Hex) [System.Numerics.BigInteger]::Parse('0' + $Hex, [System.Globalization.NumberStyles]::HexNumber) }
        $checks.NumberIncremented = [string]::IsNullOrWhiteSpace($ready.CurrentCrl.CrlNumberHex) -or
          ((& $parseHex $crl.CrlNumberHex) -gt (& $parseHex $ready.CurrentCrl.CrlNumberHex))
        $checks.ValidityAsRequested = [math]::Abs(($crl.NextUpdate - $crl.ThisUpdate).TotalDays - $days) -lt 1

        $caPem = Join-Path ([System.IO.Path]::GetTempPath()) ('pki-renewal-ca-{0}.pem' -f [guid]::NewGuid().ToString('N'))
        try {
          [System.IO.File]::WriteAllText($caPem, [System.Security.Cryptography.X509Certificates.X509Certificate2]::new($ca.CaCertificatePath).ExportCertificatePem(), [System.Text.Encoding]::ASCII)
          $openSsl = Invoke-PkiOpenSslProbe -Operation 'verify renewed CRL' -ArgumentList @('crl', '-inform', 'DER', '-in', $crl.CrlPath, '-CAfile', $caPem, '-noout')
        } finally {
          Remove-Item -LiteralPath $caPem -Force -ErrorAction SilentlyContinue
        }
        $checks.OpenSslVerifies = $openSsl.ExitCode -eq 0 -and $openSsl.Text -match 'verify OK'

        $independentFailures = @($checks.GetEnumerator() | Where-Object { $_.Value -ne $true } | ForEach-Object { $_.Key })
        if ($independentFailures.Count -gt 0) { throw "The renewed CRL failed: $($independentFailures -join ', '). It was not staged or published." }

        if ($CopyToStaging) {
          $staged = Join-Path $PublicStagingPath "$($ready.OrganizationToken)\$($ready.CaFileStem).crl"
          $stagedCertificate = Join-Path $PublicStagingPath "$($ready.OrganizationToken)\$($ready.CaFileStem).crt"
          if (Test-Path -LiteralPath $staged -PathType Leaf) {
            if ((Get-FileHash -LiteralPath $staged -Algorithm SHA256).Hash -ne $record.CrlSha256) {
              $existing = Test-PkiCertificateRevocationList -CrlPath $staged -CaCertificatePath $stagedCertificate
              if ($existing.SignatureValid -and $null -ne $existing.CrlNumber -and [System.Numerics.BigInteger]::Parse($existing.CrlNumber) -ge [System.Numerics.BigInteger]::Parse($crl.CrlNumber)) {
                throw "Refusing to replace '$staged': it holds CRL number $($existing.CrlNumberHex), not lower than $($crl.CrlNumberHex)."
              }
            }
          }
          $hash = Copy-PkiPublicationFile -Bytes ([System.IO.File]::ReadAllBytes($crl.CrlPath)) -Destination $staged
          $checks.StagedCopyMatches = $hash -eq $record.CrlSha256
          if (-not $checks.StagedCopyMatches) { throw "The staged copy '$staged' does not match the renewed CRL." }
          $record.StagedPath = $staged
        }

        if ($Publish) {
          $published = @(Publish-PkiCertificateRevocationList -CrlPath $crl.CrlPath -CaCertificatePath $ca.CaCertificatePath -OrganizationToken $ready.OrganizationToken -CaFileStem $ready.CaFileStem @publishParameters)
          $record.Published = @($published | ForEach-Object { [ordered]@{ Destination = $_.Destination; ComputerName = $_.ComputerName; Kind = $_.Kind; Path = $_.Path; Sha256 = $_.Sha256; Status = $_.Status } })
          $checks.Published = @($published | Where-Object { $_.Status -notin 'Published', 'Unchanged' }).Count -eq 0 -and $published.Count -gt 0
        }
        $record.Status = 'Renewed'
      } catch {
        $record.Status = 'Failed'
        $record.Failures = @("Error: $($_.Exception.Message)")
        Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Error -Message "Issuing CRL renewal failed for $($ready.OrganizationToken)/$($ready.CaFileStem): $($_.Exception.Message)"
      }
      $record.Failures = @($checks.GetEnumerator() | Where-Object { $_.Value -ne $true } | ForEach-Object { $_.Key }) + @($record.Failures)
      if ($record.Status -eq 'Renewed') {
        Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Important -Message "Renewed $($ready.OrganizationToken)/$($ready.CaFileStem): CRL $($record.CrlNumberHex), nextUpdate $($record.NextUpdate), revoked $($record.RevokedCount)." -Tag 'Crl'
      }
      $out = [PSCustomObject]$record
      $results.Add($out)
      $out
    }
  }
  end {
    if (-not $whatIfRun) {
      $null = New-Item -ItemType Directory -Path $EvidencePath -Force -WhatIf:$false
      $json = Join-Path $EvidencePath "PkiIssuingCrlRenewal-$stamp.json"
      [ordered]@{ Step = 'IssuingCrlRenewal'; Host = $env:COMPUTERNAME; RunAtUtc = $stamp; CopyToStaging = [bool]$CopyToStaging; Publish = [bool]$Publish
        Passed = @($results | Where-Object Status -NE 'Renewed').Count -eq 0; Results = $results } |
        ConvertTo-Json -Depth 6 | Set-Content -LiteralPath $json -Encoding utf8 -WhatIf:$false
      Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Important -Message "Evidence written to '$json'." -Tag 'Evidence'
    }
    Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Debug -Message 'Leaving function.' -Tag 'Trace'
  }
}
