function Invoke-PkiIssuingCrlRenewal {
  <#
  .SYNOPSIS
  Re-signs each issuing CA's CRL now (and, on request, each store-key CA's CRL), checks it independently, and optionally stages and publishes it, with evidence.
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

  Store-key CAs (0.1.13): with -IncludeStoreCa, -StoreCaOnly or -StoreCa, the CAs whose keys are
  non-exportable keys in LocalMachine\My (Pki.StoreCas, or -StoreCa; the ATAP Consulting device
  issuing CAs) are renewed in the same run. Step 1 and 2 become New-PkiStoreCaCertificateRevocationList
  with the CA's thumbprint and its state folder <CaBasePath>\<token>\<stem>: no passphrase, no
  ca.cnf, and the key never leaves CNG. Steps 3 to 5 are the same as for the issuing CAs,
  including rollback protection in staging. -StoreCaOnly skips the issuing CAs.

  One CA's failure never stops the others. A first CRL (no ca.cnf yet) is not made here: that is
  the L-7 ceremony, recorded under Documentation\PkiWithCrl\StepRecords.

  Evidence: PkiIssuingCrlRenewal-<UTC stamp>.json in -EvidencePath (not written under -WhatIf).
  Each result carries Kind = 'Issuing' or 'StoreCa'.
  .PARAMETER Organization
  Organization entries instead of the Pki.Organizations setting.
  .PARAMETER CaBasePath
  Root of the CA folders. Default: the Pki.CaBasePath setting.
  .PARAMETER PublicStagingPath
  Folder holding the public copies as <token>\<stem>.crt and .crl (the ceremony public\pki folder).
  .PARAMETER EvidencePath
  Folder for the JSON evidence file.
  .PARAMETER CrlValidityDays
  nextUpdate in days for the issuing CAs. Default: the CA configuration's default_crl_days.
  .PARAMETER IncludeStoreCa
  Also renew the store-key CAs (Pki.StoreCas, or -StoreCa).
  .PARAMETER StoreCaOnly
  Renew only the store-key CAs; skip the issuing CAs.
  .PARAMETER StoreCa
  Store-key CA entries (OrganizationToken, CaFileStem, Thumbprint) instead of the Pki.StoreCas
  setting. Implies -IncludeStoreCa.
  .PARAMETER StoreCaCrlValidityDays
  nextUpdate in days for the store-key CAs. Default: -CrlValidityDays when given, else the
  Pki.IssuingCrlValidityDays setting, else 30.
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
  System.Management.Automation.PSCustomObject, one per CA.
  .EXAMPLE
  Invoke-PkiIssuingCrlRenewal -PublicStagingPath 'C:\ProgramData\ATAP\PKI\Ceremony\public\pki' -EvidencePath 'D:\ATAPArtifacts\AgentWork\Sprint0017\PKI\Evidence\Renewal' -WhatIf
  .EXAMPLE
  Invoke-PkiIssuingCrlRenewal -PublicStagingPath $staging -EvidencePath $evidence -CopyToStaging -Publish
  .EXAMPLE
  Invoke-PkiIssuingCrlRenewal -PublicStagingPath $staging -EvidencePath $evidence -IncludeStoreCa -StoreCaCrlValidityDays 30 -CopyToStaging -Publish
  Renews the issuing CAs and the device CAs in one run, the device CRLs with a 30-day nextUpdate.
  .NOTES
  Signs with the issuing-CA keys and, for store-key CAs, the CNG keys in LocalMachine\My. A live
  run is a HITL step: run elevated, as an account that can read the issuing passphrases and the
  store keys, after Test-PkiIssuingCaReadiness passes.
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
    [switch] $IncludeStoreCa,
    [switch] $StoreCaOnly,
    [object[]] $StoreCa,
    [ValidateRange(1, 3650)] [int] $StoreCaCrlValidityDays,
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
    $wantsStoreCa = $IncludeStoreCa -or $StoreCaOnly -or $PSBoundParameters.ContainsKey('StoreCa')
    if ($PSBoundParameters.ContainsKey('StoreCaCrlValidityDays') -and -not $wantsStoreCa) { throw '-StoreCaCrlValidityDays needs -IncludeStoreCa, -StoreCaOnly or -StoreCa.' }
    if ($StoreCaOnly -and $PSBoundParameters.ContainsKey('Organization')) { throw '-StoreCaOnly skips the issuing CAs; do not also pass -Organization.' }

    $readinessParameters = @{ PublicStagingPath = $PublicStagingPath; WorkingDirectory = $WorkingDirectory; SecretStoreType = $SecretStoreType }
    if ($PSBoundParameters.ContainsKey('Organization')) { $readinessParameters.Organization = $Organization }
    if ($PSBoundParameters.ContainsKey('CaBasePath')) { $readinessParameters.CaBasePath = $CaBasePath }
    $organizations = if ($StoreCaOnly) { @() } elseif ($PSBoundParameters.ContainsKey('Organization')) { @(Get-PkiOrganizationSetting -Organization $Organization) } else { @(Get-PkiOrganizationSetting) }

    $storeCas = @()
    if ($wantsStoreCa) {
      $storeCas = @(if ($PSBoundParameters.ContainsKey('StoreCa')) { $StoreCa } else { Resolve-PkiSetting -Member 'StoreCas' }) | Where-Object { $null -ne $_ } | ForEach-Object {
        $entry = $_
        $get = { param([string] $Name) if ($entry -is [System.Collections.IDictionary]) { $entry[$Name] } else { $entry.$Name } }
        [PSCustomObject]@{ OrganizationToken = [string](& $get 'OrganizationToken'); CaFileStem = [string](& $get 'CaFileStem'); Thumbprint = [string](& $get 'Thumbprint') }
      }
      if ($storeCas.Count -eq 0) { throw 'No store-key CA to renew: Pki.StoreCas is empty and -StoreCa was not given.' }
      foreach ($entry in $storeCas) {
        if ($entry.OrganizationToken -cnotmatch '^[a-z0-9]+(-[a-z0-9]+)*$' -or $entry.CaFileStem -cnotmatch '^[a-z0-9]+(-[a-z0-9]+)*$' -or $entry.Thumbprint -notmatch '^[0-9A-Fa-f]{40}$') {
          throw "Each store-key CA entry needs OrganizationToken, CaFileStem (lowercase tokens) and a 40-hex Thumbprint; got '$($entry.OrganizationToken)/$($entry.CaFileStem)'."
        }
      }
      $storeCaRoot = if ($PSBoundParameters.ContainsKey('CaBasePath')) { $CaBasePath } else { Resolve-PkiSetting -Member 'CaBasePath' }
      if ([string]::IsNullOrWhiteSpace($storeCaRoot)) { throw 'No CA base path for the store-key CAs: pass -CaBasePath or set Pki.CaBasePath.' }
      $storeCaDays = if ($PSBoundParameters.ContainsKey('StoreCaCrlValidityDays')) { $StoreCaCrlValidityDays }
      elseif ($PSBoundParameters.ContainsKey('CrlValidityDays')) { $CrlValidityDays }
      else { $settingDays = Resolve-PkiSetting -Member 'IssuingCrlValidityDays'; if ($null -ne $settingDays) { [int]$settingDays } else { 30 } }
    }

    $publishParameters = @{ Confirm = $false; IncludeCaCertificate = $true }
    if ($PublishPath) { $publishParameters.PublishPath = $PublishPath }
    if ($MirrorPath) { $publishParameters.MirrorPath = $MirrorPath }
    if ($ComputerName) { $publishParameters.ComputerName = $ComputerName }
    $stamp = [datetime]::UtcNow.ToString('yyyyMMddTHHmmss')
    $results = [System.Collections.Generic.List[object]]::new()
    $whatIfRun = [bool]$WhatIfPreference

    # Steps 3 to 5, shared by both kinds of CA. $Crl is the signing function's checked result
    # (CrlPath, CrlNumber, CrlNumberHex, ThisUpdate, NextUpdate, RevokedSerialNumbers, IsValid, Encoding).
    # Throws when a check fails, so the CRL is neither staged nor published.
    $completeRenewal = {
      param(
        [System.Collections.IDictionary] $Record, [System.Collections.IDictionary] $Checks, [object] $Crl, [int] $Days,
        [string] $PreviousCrlNumberHex, [string] $CaCertificatePath, [string] $StagingCompareCertificatePath
      )
      $token = $Record.OrganizationToken; $stem = $Record.CaFileStem
      $Record.CrlPath = $Crl.CrlPath
      $Record.CrlSha256 = (Get-FileHash -LiteralPath $Crl.CrlPath -Algorithm SHA256).Hash
      $Record.CrlNumberHex = $Crl.CrlNumberHex
      $Record.ThisUpdate = $Crl.ThisUpdate.ToString('u'); $Record.NextUpdate = $Crl.NextUpdate.ToString('u')
      $Record.RevokedCount = @($Crl.RevokedSerialNumbers).Count
      $Checks.ModuleCheckValid = [bool]$Crl.IsValid
      $Checks.Der = $Crl.Encoding -eq 'DER'
      # The signing function already refused a non-increasing number; this records it independently.
      $parseHex = { param([string] $Hex) [System.Numerics.BigInteger]::Parse('0' + $Hex, [System.Globalization.NumberStyles]::HexNumber) }
      $Checks.NumberIncremented = [string]::IsNullOrWhiteSpace($PreviousCrlNumberHex) -or
        ((& $parseHex $Crl.CrlNumberHex) -gt (& $parseHex $PreviousCrlNumberHex))
      $Checks.ValidityAsRequested = [math]::Abs(($Crl.NextUpdate - $Crl.ThisUpdate).TotalDays - $Days) -lt 1

      $caPem = Join-Path ([System.IO.Path]::GetTempPath()) ('pki-renewal-ca-{0}.pem' -f [guid]::NewGuid().ToString('N'))
      try {
        [System.IO.File]::WriteAllText($caPem, [System.Security.Cryptography.X509Certificates.X509Certificate2]::new($CaCertificatePath).ExportCertificatePem(), [System.Text.Encoding]::ASCII)
        $openSsl = Invoke-PkiOpenSslProbe -Operation 'verify renewed CRL' -ArgumentList @('crl', '-inform', 'DER', '-in', $Crl.CrlPath, '-CAfile', $caPem, '-noout')
      } finally {
        Remove-Item -LiteralPath $caPem -Force -ErrorAction SilentlyContinue -WhatIf:$false -Confirm:$false
      }
      $Checks.OpenSslVerifies = $openSsl.ExitCode -eq 0 -and $openSsl.Text -match 'verify OK'

      $independentFailures = @($Checks.GetEnumerator() | Where-Object { $_.Value -ne $true } | ForEach-Object { $_.Key })
      if ($independentFailures.Count -gt 0) { throw "The renewed CRL failed: $($independentFailures -join ', '). It was not staged or published." }

      if ($CopyToStaging) {
        $staged = Join-Path $PublicStagingPath "$token\$stem.crl"
        if (Test-Path -LiteralPath $staged -PathType Leaf) {
          if ((Get-FileHash -LiteralPath $staged -Algorithm SHA256).Hash -ne $Record.CrlSha256) {
            $existing = Test-PkiCertificateRevocationList -CrlPath $staged -CaCertificatePath $StagingCompareCertificatePath
            if ($existing.SignatureValid -and $null -ne $existing.CrlNumber -and [System.Numerics.BigInteger]::Parse($existing.CrlNumber) -ge [System.Numerics.BigInteger]::Parse($Crl.CrlNumber)) {
              throw "Refusing to replace '$staged': it holds CRL number $($existing.CrlNumberHex), not lower than $($Crl.CrlNumberHex)."
            }
          }
        }
        $hash = Copy-PkiPublicationFile -Bytes ([System.IO.File]::ReadAllBytes($Crl.CrlPath)) -Destination $staged
        $Checks.StagedCopyMatches = $hash -eq $Record.CrlSha256
        if (-not $Checks.StagedCopyMatches) { throw "The staged copy '$staged' does not match the renewed CRL." }
        $Record.StagedPath = $staged
      }

      if ($Publish) {
        $published = @(Publish-PkiCertificateRevocationList -CrlPath $Crl.CrlPath -CaCertificatePath $CaCertificatePath -OrganizationToken $token -CaFileStem $stem @publishParameters)
        $Record.Published = @($published | ForEach-Object { [ordered]@{ Destination = $_.Destination; ComputerName = $_.ComputerName; Kind = $_.Kind; Path = $_.Path; Sha256 = $_.Sha256; Status = $_.Status } })
        $Checks.Published = @($published | Where-Object { $_.Status -notin 'Published', 'Unchanged' }).Count -eq 0 -and $published.Count -gt 0
      }
    }

    $newRecord = {
      param([string] $Kind, [string] $Token, [string] $Stem, [string] $PreviousHex, [object] $PreviousNextUpdate, [System.Collections.IDictionary] $Checks, [object[]] $ReadinessFailures)
      [ordered]@{
        Kind = $Kind; OrganizationToken = $Token; CaFileStem = $Stem; Status = $null
        PreviousCrlNumberHex = $PreviousHex; PreviousNextUpdate = $PreviousNextUpdate
        CrlPath = $null; CrlSha256 = $null; CrlNumberHex = $null; ThisUpdate = $null; NextUpdate = $null; RevokedCount = $null
        StagedPath = $null; Published = @(); Checks = $Checks; Failures = @(); ReadinessFailures = @($ReadinessFailures)
      }
    }
  }
  process {
    $readiness = if ($StoreCaOnly) { @() } else { @(Test-PkiIssuingCaReadiness @readinessParameters) }
    foreach ($ready in $readiness) {
      $org = $organizations | Where-Object Token -EQ $ready.OrganizationToken | Select-Object -First 1
      $checks = [ordered]@{ Ready = [bool]$ready.IsReady }
      $record = & $newRecord 'Issuing' $ready.OrganizationToken $ready.CaFileStem $ready.CurrentCrl.CrlNumberHex $ready.CurrentCrl.NextUpdate $checks $ready.Failures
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
        $stagedCertificate = Join-Path $PublicStagingPath "$($ready.OrganizationToken)\$($ready.CaFileStem).crt"
        & $completeRenewal $record $checks $crl $days $ready.CurrentCrl.CrlNumberHex $ca.CaCertificatePath $stagedCertificate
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

    foreach ($entry in $storeCas) {
      $token = $entry.OrganizationToken; $stem = $entry.CaFileStem
      $statePath = Join-Path $storeCaRoot "$token\$stem"
      $currentCrl = Join-Path $statePath "crl\$stem.crl"
      $caCertificate = Join-Path $statePath "$stem.crt"
      $previous = $null
      $previousFailures = @()
      if ((Test-Path -LiteralPath $currentCrl -PathType Leaf) -and (Test-Path -LiteralPath $caCertificate -PathType Leaf)) {
        try {
          $previous = Test-PkiCertificateRevocationList -CrlPath $currentCrl -CaCertificatePath $caCertificate
          $previousFailures = @($previous.Failures)
        } catch { $previousFailures = @("The current CRL could not be read: $($_.Exception.Message)") }
      } else { $previousFailures = @('No CRL yet.') }
      $checks = [ordered]@{}
      $record = & $newRecord 'StoreCa' $token $stem $previous.CrlNumberHex $previous.NextUpdate $checks $previousFailures
      $record.Thumbprint = $entry.Thumbprint.ToUpperInvariant()
      try {
        if (-not $PSCmdlet.ShouldProcess("$token/$stem", "Sign a new store-key CRL with certificate $($record.Thumbprint)")) {
          $record.Status = 'WouldSign'
          $out = [PSCustomObject]$record; $results.Add($out); $out
          continue
        }
        $crl = New-PkiStoreCaCertificateRevocationList -CaThumbprint $entry.Thumbprint -CaFileStem $stem -StatePath $statePath -CrlValidityDays $storeCaDays -Confirm:$false
        & $completeRenewal $record $checks $crl $storeCaDays $previous.CrlNumberHex $crl.CaCertificatePath $crl.CaCertificatePath
        $record.Status = 'Renewed'
      } catch {
        $record.Status = 'Failed'
        $record.Failures = @("Error: $($_.Exception.Message)")
        Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Error -Message "Store-key CRL renewal failed for $token/$($stem): $($_.Exception.Message)"
      }
      $record.Failures = @($checks.GetEnumerator() | Where-Object { $_.Value -ne $true } | ForEach-Object { $_.Key }) + @($record.Failures)
      if ($record.Status -eq 'Renewed') {
        Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Important -Message "Renewed store-key CA $token/$($stem): CRL $($record.CrlNumberHex), nextUpdate $($record.NextUpdate), revoked $($record.RevokedCount)." -Tag 'Crl'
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
        StoreCa = [bool]$wantsStoreCa; StoreCaOnly = [bool]$StoreCaOnly
        Passed = @($results | Where-Object Status -NE 'Renewed').Count -eq 0; Results = $results } |
        ConvertTo-Json -Depth 6 | Set-Content -LiteralPath $json -Encoding utf8 -WhatIf:$false
      Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Important -Message "Evidence written to '$json'." -Tag 'Evidence'
    }
    Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Debug -Message 'Leaving function.' -Tag 'Trace'
  }
}
