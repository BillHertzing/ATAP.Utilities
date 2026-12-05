function Invoke-PkiCrlPublisher {
  <#
  .SYNOPSIS
  One run of the CRL publisher: re-signs each issuing CA's CRL when due, publishes it, forwards the interception CRL, then checks health.
  .DESCRIPTION
  The \ATAP\PKI\CrlPublisher task (Register-PkiCrlPublisher) runs this daily and after startup.

  For each organization in Pki.Organizations (skipped with -ForwardOnly), using the issuing CA's
  configuration <CaBasePath>\<token>\<issuing stem>\ca.cnf:

  1. Decide whether a new CRL is due. Cadence Daily: always. Cadence OnRevocationPlusResign
     (design option B, recommended): when there is no valid current CRL, when it has fewer than
     (validity - re-sign interval) days left, or when the CA database changed after the CRL was
     signed (a revocation that was not published).
  2. If due, sign it with New-PkiCertificateRevocationList; the passphrase comes from the
     organization's IssuingPassphraseSecretName. Failure: ATAP.PKI event 4101.
  3. Publish the CRL and CA certificate with Publish-PkiCertificateRevocationList to the delivery
     host (local, or PS7 remoting when Pki.CrlDeliveryHost is another host) and the mirror.
     Failure: event 4102.

  Then, for each store-key CA in Pki.StoreCas (H30: the ATAP Consulting device issuing CAs, whose
  keys are non-exportable CNG keys in LocalMachine\My), the same due test is applied to the state
  folder <CaBasePath>\<token>\<stem> (a changed revoked.json counts as an unpublished revocation),
  New-PkiStoreCaCertificateRevocationList signs it with the store key (no passphrase), and the CRL
  and CA certificate are published the same way. Failures raise events 4101 and 4102, as above.

  With -InterceptionOutboxPath, the interception CRL written by the AIProxy service is forwarded
  after it verifies against the pinned interception CA certificate (design section 6.3a).

  Finally Get-PkiCrlHealth checks what is served (skip with -SkipHealthCheck).

  One CA's failure never stops the others.
  .PARAMETER CaBasePath
  Root of the issuing-CA folders. Default: the Pki.CaBasePath setting.
  .PARAMETER PublishPath
  Publication folder on the delivery host. Default: the Pki.CrlPublishPath setting.
  .PARAMETER MirrorPath
  Optional local mirror folder.
  .PARAMETER DeliveryHost
  Host that runs the CRL server. Default: the Pki.CrlDeliveryHost setting.
  .PARAMETER Cadence
  Daily or OnRevocationPlusResign. Default: the Pki.CrlCadence setting.
  .PARAMETER ResignIntervalDays
  Cadence B re-sign interval. Default: the Pki.CrlResignIntervalDays setting.
  .PARAMETER Organization
  Organization entries instead of the Pki.Organizations setting.
  .PARAMETER StoreCa
  Store-key CA entries (OrganizationToken, CaFileStem, Thumbprint) instead of the Pki.StoreCas setting.
  .PARAMETER C3RevocationAggregation
  Optional explicit store-CA aggregation binding. Supply MaxFeedAge and FutureClockTolerance as
  TimeSpan values and a Groups dictionary keyed by NonProduction and/or Production. Each group
  supplies OutputPath (the absolute revoked.json path for a selected store CA),
  IssuerCertificateSha256, and EnabledFeeds (canonical tier names mapped to absolute feed paths).
  Omit disabled tiers. The selected aggregates run before the corresponding store-CA due checks.
  .PARAMETER ForwardOnly
  Forward the interception CRL only (an AceOutpost host that is not the issuing host).
  .PARAMETER InterceptionOutboxPath
  The AIProxy service's crl-outbox folder.
  .PARAMETER InterceptionCaCertificatePath
  Pinned interception CA certificate.
  .PARAMETER InterceptionCaFileStem
  File stem of the interception CA, for example interception-r2-utat022.
  .PARAMETER InterceptionOrganizationToken
  Organization of the interception CA.
  .PARAMETER SkipHealthCheck
  Do not run Get-PkiCrlHealth at the end.
  .OUTPUTS
  System.Management.Automation.PSCustomObject, one per CA, then the health results.
  .EXAMPLE
  Invoke-PkiCrlPublisher
  .EXAMPLE
  Invoke-PkiCrlPublisher -ForwardOnly -InterceptionOutboxPath 'C:\ProgramData\ATAP\AceOutpostService\boltOnData\atap-foundation.ai-proxy\crl-outbox' -InterceptionCaCertificatePath 'C:\ProgramData\ATAP\PKI\Pins\interception-r2-utat022.crt' -InterceptionCaFileStem interception-r2-utat022
  .NOTES
  Uses the issuing-CA keys. Runs as SvcPkiPublisher on the issuing host.
  .LINK
  https://github.com/whertzing/ATAP.Utilities
  #>
  [CmdletBinding(SupportsShouldProcess = $true, ConfirmImpact = 'Medium')]
  [OutputType([PSCustomObject])]
  param(
    [string] $CaBasePath,
    [string] $PublishPath,
    [string] $MirrorPath,
    [string] $DeliveryHost,
    [ValidateSet('Daily', 'OnRevocationPlusResign')] [string] $Cadence,
    [ValidateRange(1, 365)] [int] $ResignIntervalDays,
    [object[]] $Organization,
    [object[]] $StoreCa,
    [switch] $ForwardOnly,
    [string] $InterceptionOutboxPath,
    [string] $InterceptionCaCertificatePath,
    [ValidatePattern('(?-i)^[a-z0-9]+(-[a-z0-9]+)*$')] [string] $InterceptionCaFileStem,
    [ValidatePattern('(?-i)^[a-z0-9]+(-[a-z0-9]+)*$')] [string] $InterceptionOrganizationToken = 'foundation',
    [switch] $SkipHealthCheck,
    [hashtable] $C3RevocationAggregation
  )
  begin {
    $fn = 'Invoke-PkiCrlPublisher'
    $mn = 'ATAP.Utilities.Security.PKI.PowerShell'
    Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Debug -Message 'Entering function.' -Tag 'Trace'

    $functionBound = $PSBoundParameters
    $setting = {
      param([string] $Bound, [string] $Member, [bool] $Required)
      $value = if ($functionBound.ContainsKey($Bound)) { $functionBound[$Bound] } else { Resolve-PkiSetting -Member $Member }
      if ($Required -and ($null -eq $value -or [string]::IsNullOrWhiteSpace([string]$value))) { throw "No $($Member): pass -$Bound or set the Pki.$Member host setting." }
      $value
    }
    $publishRoot = [string](& $setting 'PublishPath' 'CrlPublishPath' $true)
    $delivery = [string](& $setting 'DeliveryHost' 'CrlDeliveryHost' $true)
    $deliveryIsLocal = $delivery -in @('.', 'localhost', $env:COMPUTERNAME) -or $delivery -eq [System.Net.Dns]::GetHostName()
    $c3ByOutput = @{}
    $wantsC3 = $PSBoundParameters.ContainsKey('C3RevocationAggregation')
    if ($wantsC3 -and $ForwardOnly) { throw '-C3RevocationAggregation requires store CA processing.' }
    if (-not $ForwardOnly) {
      $caRoot = [string](& $setting 'CaBasePath' 'CaBasePath' $true)
      $cadenceValue = [string](& $setting 'Cadence' 'CrlCadence' $true)
      if ($cadenceValue -notin @('Daily', 'OnRevocationPlusResign')) { throw "The Pki.CrlCadence setting '$cadenceValue' is neither Daily nor OnRevocationPlusResign." }
      $resign = if ($cadenceValue -eq 'OnRevocationPlusResign') { [int](& $setting 'ResignIntervalDays' 'CrlResignIntervalDays' $true) } else { 0 }
      $organizations = if ($PSBoundParameters.ContainsKey('Organization')) { @(Get-PkiOrganizationSetting -Organization $Organization) } else { @(Get-PkiOrganizationSetting) }
      $storeCas = @(if ($PSBoundParameters.ContainsKey('StoreCa')) { $StoreCa } else { Resolve-PkiSetting -Member 'StoreCas' }) | Where-Object { $null -ne $_ }
      foreach ($entry in $storeCas) {
        $get = { param([string] $Name) if ($entry -is [System.Collections.IDictionary]) { $entry[$Name] } else { $entry.$Name } }
        if ([string](& $get 'OrganizationToken') -notmatch '(?-i)^[a-z0-9]+(-[a-z0-9]+)*$' -or [string](& $get 'CaFileStem') -notmatch '(?-i)^[a-z0-9]+(-[a-z0-9]+)*$' -or [string](& $get 'Thumbprint') -notmatch '^[0-9A-Fa-f]{40}$') {
          throw 'Each Pki.StoreCas entry needs OrganizationToken, CaFileStem (lowercase tokens) and a 40-hex Thumbprint.'
        }
      }
    }
    if ($wantsC3) {
      $config = $C3RevocationAggregation
      if ($null -eq $config -or $config.MaxFeedAge -isnot [timespan] -or $config.MaxFeedAge -le [timespan]::Zero -or
          $config.FutureClockTolerance -isnot [timespan] -or $config.FutureClockTolerance -lt [timespan]::Zero -or
          $config.Groups -isnot [System.Collections.IDictionary] -or $config.Groups.Count -eq 0) {
        throw 'C3 requires a positive MaxFeedAge, nonnegative FutureClockTolerance, and at least one explicitly bound group.'
      }
      $allowedTiers = @{
        NonProduction = @('Experimental', 'Development', 'Integration', 'QA')
        Production = @('Production')
      }
      $paths = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
      $issuers = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
      $storeOutputs = @($storeCas | ForEach-Object {
        [IO.Path]::GetFullPath((Join-Path $caRoot $_.OrganizationToken $_.CaFileStem 'revoked.json'))
      })
      foreach ($name in $config.Groups.Keys) {
        $group = $config.Groups[$name]
        if ($name -cnotin $allowedTiers.Keys -or $group -isnot [System.Collections.IDictionary] -or
            $group.OutputPath -isnot [string] -or -not [IO.Path]::IsPathFullyQualified($group.OutputPath) -or
            $group.IssuerCertificateSha256 -isnot [string] -or $group.IssuerCertificateSha256 -notmatch '^[0-9A-Fa-f]{64}$' -or
            $group.IssuerCertificateSha256 -match '^0{64}$' -or $group.EnabledFeeds -isnot [System.Collections.IDictionary] -or
            $group.EnabledFeeds.Count -eq 0) {
          throw "C3 group '$name' needs an absolute output path, an issuer SHA-256, and enabled feeds."
        }
        $output = [IO.Path]::GetFullPath($group.OutputPath)
        if (@($storeOutputs -eq $output).Count -ne 1 -or -not $paths.Add($output) -or
            -not $issuers.Add($group.IssuerCertificateSha256)) {
          throw "C3 group '$name' must bind to one selected store CA with a distinct output path and issuer."
        }
        $feeds = @{}
        foreach ($tier in $group.EnabledFeeds.Keys) {
          $path = $group.EnabledFeeds[$tier]
          if ($tier -cnotin $allowedTiers[$name] -or $path -isnot [string] -or -not [IO.Path]::IsPathFullyQualified($path)) {
            throw "C3 group '$name' has an invalid enabled tier or feed path for '$tier'."
          }
          $path = [IO.Path]::GetFullPath($path)
          if ($path -in $storeOutputs -or -not $paths.Add($path)) {
            throw "C3 tier '$tier' must use a distinct input path outside the store CA output paths."
          }
          $feeds.Add($tier, $path)
        }
        $c3ByOutput.Add($output, @{ IssuerCertificateSha256 = $group.IssuerCertificateSha256; EnabledFeeds = $feeds })
      }
    }
    $wantsInterception = $PSBoundParameters.ContainsKey('InterceptionOutboxPath')
    if ($wantsInterception -and (-not $InterceptionCaCertificatePath -or -not $InterceptionCaFileStem)) {
      throw '-InterceptionOutboxPath needs -InterceptionCaCertificatePath and -InterceptionCaFileStem.'
    }
    if ($ForwardOnly -and -not $wantsInterception) { throw '-ForwardOnly needs -InterceptionOutboxPath.' }

    $publishCommon = @{ PublishPath = $publishRoot; Confirm = $false }
    if ($MirrorPath) { $publishCommon.MirrorPath = $MirrorPath }
    if (-not $deliveryIsLocal) { $publishCommon.ComputerName = $delivery }
  }
  process {
    if (-not $ForwardOnly) {
      foreach ($organization in $organizations) {
        $record = [ordered]@{ OrganizationToken = $organization.Token; CaFileStem = $organization.IssuingCaFileStem; Due = $false; Reason = $null; Signed = $false; Published = $false; Status = $null; Error = $null }
        try {
          $configuration = Join-Path $caRoot "$($organization.Token)\$($organization.IssuingCaFileStem)\ca.cnf"
          if (-not (Test-Path -LiteralPath $configuration -PathType Leaf)) { throw "The issuing CA configuration does not exist: '$configuration'." }
          $ca = Get-PkiCaConfigurationInfo -ConfigurationPath $configuration
          $current = Join-Path $ca.CrlDirectory "$($ca.CaFileStem).crl"

          if ($cadenceValue -eq 'Daily') {
            $record.Due = $true; $record.Reason = 'Daily cadence'
          } elseif (-not (Test-Path -LiteralPath $current -PathType Leaf)) {
            $record.Due = $true; $record.Reason = 'No CRL yet'
          } else {
            $check = Test-PkiCertificateRevocationList -CrlPath $current -CaCertificatePath $ca.CaCertificatePath
            # Compare with the CRL file's own write time, not thisUpdate: thisUpdate has whole-second
            # precision, so a database written in the same second would always look newer.
            $databaseChanged = (Get-Item -LiteralPath $ca.DatabasePath).LastWriteTimeUtc -gt (Get-Item -LiteralPath $current).LastWriteTimeUtc
            if (-not $check.IsValid) { $record.Due = $true; $record.Reason = "Current CRL invalid: $($check.Failures -join ' ')" }
            elseif ($databaseChanged) { $record.Due = $true; $record.Reason = 'CA database changed after the CRL was signed' }
            elseif ($check.RemainingDays -lt ($ca.CrlValidityDays - $resign)) { $record.Due = $true; $record.Reason = "$($check.RemainingDays) days left, re-sign below $($ca.CrlValidityDays - $resign)" }
            else { $record.Reason = "Not due: $($check.RemainingDays) days left" }
          }

          if ($record.Due) {
            if (-not $PSCmdlet.ShouldProcess("$($ca.OrganizationToken)/$($ca.CaFileStem)", "Sign a new CRL ($($record.Reason))")) {
              $record.Status = 'WouldSign'
              [PSCustomObject]$record
              continue
            }
            try {
              if ([string]::IsNullOrWhiteSpace($organization.IssuingPassphraseSecretName)) { throw "Pki.Organizations entry '$($organization.Token)' has no IssuingPassphraseSecretName." }
              $null = New-PkiCertificateRevocationList -ConfigurationPath $configuration -PassPhraseSecretName $organization.IssuingPassphraseSecretName -Confirm:$false
              $record.Signed = $true
            } catch {
              Write-PkiEvent -EventId 4101 -EntryType Error -Message "CRL regeneration failed for $($ca.OrganizationToken)/$($ca.CaFileStem): $($_.Exception.Message)"
              throw
            }
          }

          try {
            $null = Publish-PkiCertificateRevocationList -CrlPath $current -CaCertificatePath $ca.CaCertificatePath -OrganizationToken $ca.OrganizationToken `
              -CaFileStem $ca.CaFileStem -IncludeCaCertificate @publishCommon
            $record.Published = $true
          } catch {
            Write-PkiEvent -EventId 4102 -EntryType Error -Message "CRL publication failed for $($ca.OrganizationToken)/$($ca.CaFileStem): $($_.Exception.Message)"
            throw
          }
          $record.Status = 'Succeeded'
        } catch {
          $record.Status = 'Failed'
          $record.Error = $_.Exception.Message
          Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Error -Message "Publisher run failed for $($organization.Token)/$($organization.IssuingCaFileStem): $($_.Exception.Message)"
        }
        [PSCustomObject]$record
      }
    }

    if (-not $ForwardOnly) {
      foreach ($entry in $storeCas) {
        $get = { param([string] $Name) if ($entry -is [System.Collections.IDictionary]) { $entry[$Name] } else { $entry.$Name } }
        $token = [string](& $get 'OrganizationToken'); $stem = [string](& $get 'CaFileStem'); $thumbprint = [string](& $get 'Thumbprint')
        $record = [ordered]@{ OrganizationToken = $token; CaFileStem = $stem; Due = $false; Reason = $null; Signed = $false; Published = $false; Status = $null; Error = $null }
        try {
          $statePath = Join-Path $caRoot "$token\$stem"
          $current = Join-Path $statePath "crl\$stem.crl"
          $caCertificate = Join-Path $statePath "$stem.crt"
          $revoked = Join-Path $statePath 'revoked.json'
          $c3Changed = $false
          if ($wantsC3) {
            $c3Output = [IO.Path]::GetFullPath($revoked)
            $aggregate = $c3ByOutput[$c3Output]
            if ($null -ne $aggregate) {
              $aggregation = Update-PkiC3RevocationAggregate @aggregate -OutputPath $c3Output -MaxFeedAge $config.MaxFeedAge -FutureClockTolerance $config.FutureClockTolerance
              $record['C3Status'] = $aggregation.Status
              $record['C3AffectedTier'] = $aggregation.AffectedTier
              $record['C3Detail'] = $aggregation.Detail
              $c3Changed = $aggregation.Status -eq 'Updated'
              if (-not $aggregation.HasOutput) {
                $record.Status = 'AwaitingRevocationAggregate'
                $record.Reason = 'No last-good C3 aggregate is available.'
                [PSCustomObject]$record
                continue
              }
            }
          }
          $validity = [int]$(if ($null -ne (Resolve-PkiSetting -Member 'IssuingCrlValidityDays')) { Resolve-PkiSetting -Member 'IssuingCrlValidityDays' } else { 30 })

          if ($cadenceValue -eq 'Daily') {
            $record.Due = $true; $record.Reason = 'Daily cadence'
          } elseif (-not (Test-Path -LiteralPath $current -PathType Leaf) -or -not (Test-Path -LiteralPath $caCertificate -PathType Leaf)) {
            $record.Due = $true; $record.Reason = 'No CRL yet'
          } else {
            $check = Test-PkiCertificateRevocationList -CrlPath $current -CaCertificatePath $caCertificate
            $revocationChanged = $c3Changed -or ((Test-Path -LiteralPath $revoked -PathType Leaf) -and
              (Get-Item -LiteralPath $revoked).LastWriteTimeUtc -gt (Get-Item -LiteralPath $current).LastWriteTimeUtc)
            if (-not $check.IsValid) { $record.Due = $true; $record.Reason = "Current CRL invalid: $($check.Failures -join ' ')" }
            elseif ($revocationChanged) { $record.Due = $true; $record.Reason = 'revoked.json changed after the CRL was signed' }
            elseif ($check.RemainingDays -lt ($validity - $resign)) { $record.Due = $true; $record.Reason = "$($check.RemainingDays) days left, re-sign below $($validity - $resign)" }
            else { $record.Reason = "Not due: $($check.RemainingDays) days left" }
          }

          if ($record.Due) {
            if (-not $PSCmdlet.ShouldProcess("$token/$stem", "Sign a new CRL with the store key ($($record.Reason))")) {
              $record.Status = 'WouldSign'
              [PSCustomObject]$record
              continue
            }
            try {
              $null = New-PkiStoreCaCertificateRevocationList -CaThumbprint $thumbprint -CaFileStem $stem -StatePath $statePath -CrlValidityDays $validity -Confirm:$false
              $record.Signed = $true
            } catch {
              Write-PkiEvent -EventId 4101 -EntryType Error -Message "CRL regeneration failed for $token/$($stem): $($_.Exception.Message)"
              throw
            }
          }

          try {
            $null = Publish-PkiCertificateRevocationList -CrlPath $current -CaCertificatePath $caCertificate -OrganizationToken $token `
              -CaFileStem $stem -IncludeCaCertificate @publishCommon
            $record.Published = $true
          } catch {
            Write-PkiEvent -EventId 4102 -EntryType Error -Message "CRL publication failed for $token/$($stem): $($_.Exception.Message)"
            throw
          }
          $record.Status = 'Succeeded'
        } catch {
          $record.Status = 'Failed'
          $record.Error = $_.Exception.Message
          Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Error -Message "Publisher run failed for $token/$($stem): $($_.Exception.Message)"
        }
        [PSCustomObject]$record
      }
    }

    if ($wantsInterception) {
      $record = [ordered]@{ OrganizationToken = $InterceptionOrganizationToken; CaFileStem = $InterceptionCaFileStem; Due = $false; Reason = 'Forwarded (signed by the AIProxy service)'; Signed = $false; Published = $false; Status = $null; Error = $null }
      try {
        $null = Publish-PkiCertificateRevocationList -ForwardFrom $InterceptionOutboxPath -CaCertificatePath $InterceptionCaCertificatePath `
          -OrganizationToken $InterceptionOrganizationToken -CaFileStem $InterceptionCaFileStem -IncludeCaCertificate @publishCommon
        $record.Published = $true
        $record.Status = 'Succeeded'
      } catch {
        $record.Status = 'Failed'
        $record.Error = $_.Exception.Message
        Write-PkiEvent -EventId 4102 -EntryType Error -Message "Interception CRL forwarding failed for $InterceptionOrganizationToken/$($InterceptionCaFileStem): $($_.Exception.Message)"
      }
      [PSCustomObject]$record
    }

    if (-not $SkipHealthCheck) {
      $healthParameters = @{}
      if ($ForwardOnly) { $healthParameters.Target = @() }
      $additional = @()
      if (-not $ForwardOnly) { $additional += @($storeCas | ForEach-Object { $e = $_; [PSCustomObject]@{ OrganizationToken = $(if ($e -is [System.Collections.IDictionary]) { $e['OrganizationToken'] } else { $e.OrganizationToken }); CaFileStem = $(if ($e -is [System.Collections.IDictionary]) { $e['CaFileStem'] } else { $e.CaFileStem }); Kind = 'Issuing' } }) }
      if ($wantsInterception) { $additional += [PSCustomObject]@{ OrganizationToken = $InterceptionOrganizationToken; CaFileStem = $InterceptionCaFileStem; Kind = 'Interception' } }
      if ($additional.Count -gt 0) { $healthParameters.AdditionalTarget = $additional }
      Get-PkiCrlHealth @healthParameters
    }
  }
  end {
    Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Debug -Message 'Leaving function.' -Tag 'Trace'
  }
}
