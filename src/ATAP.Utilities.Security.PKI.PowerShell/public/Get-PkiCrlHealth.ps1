function Get-PkiCrlHealth {
  <#
  .SYNOPSIS
  Fetches each served CRL over HTTP through the alias and reports its health with a distinct signal per failure.
  .DESCRIPTION
  For each CA, the CRL and the CA certificate are fetched from their CDP and AIA URLs
  (Get-PkiDistributionUrl), exactly as a Windows client would, and the CRL is checked with
  Test-PkiCertificateRevocationList. Fetching over HTTP proves the endpoint is reachable from
  this host, not only that a file exists (design section 6.4).

  Status and ATAP.PKI event per CA, most serious first:
    FetchFailed  4103   the CRL or certificate could not be fetched
    Invalid      4104   signature, issuer, AKI or number check failed
    Critical     4106   expired, or fewer days left than the critical threshold
    Warning      4105   fewer days left than the warning threshold
    Healthy      4100

  Thresholds per kind (Root, Issuing, Interception) come from Pki.CrlWarningDays and
  Pki.CrlCriticalDays; the design defaults (Issuing 21/7, Root 120/30, Interception 4/2) apply to
  any kind the settings leave out.
  .PARAMETER Target
  CAs to check: objects with OrganizationToken, CaFileStem and Kind. Default: the root and issuing
  CA of every organization in Pki.Organizations.
  .PARAMETER AdditionalTarget
  More CAs to check, for example the interception CA of an AceOutpost host (Kind Interception).
  .PARAMETER Alias
  Passed to Get-PkiDistributionUrl.
  .PARAMETER Port
  Passed to Get-PkiDistributionUrl.
  .PARAMETER WarningDays
  Hashtable of warning thresholds by kind.
  .PARAMETER CriticalDays
  Hashtable of critical thresholds by kind.
  .PARAMETER TimeoutSec
  HTTP timeout per fetch.
  .PARAMETER NoEvent
  Return the results without writing ATAP.PKI events.
  .OUTPUTS
  System.Management.Automation.PSCustomObject, one per CA.
  .EXAMPLE
  Get-PkiCrlHealth
  .EXAMPLE
  Get-PkiCrlHealth -AdditionalTarget @{ OrganizationToken = 'foundation'; CaFileStem = 'interception-r2-utat022'; Kind = 'Interception' }
  .NOTES
  Reads public data only. Runs daily on every host through Register-PkiCrlHealthTask, and at the
  end of every publisher run.
  .LINK
  https://github.com/whertzing/ATAP.Utilities
  #>
  [CmdletBinding()]
  [OutputType([PSCustomObject])]
  param(
    [object[]] $Target,
    [object[]] $AdditionalTarget = @(),
    [string] $Alias,
    [int] $Port,
    [hashtable] $WarningDays,
    [hashtable] $CriticalDays,
    [ValidateRange(1, 300)] [int] $TimeoutSec = 15,
    [switch] $NoEvent
  )
  begin {
    $fn = 'Get-PkiCrlHealth'
    $mn = 'ATAP.Utilities.Security.PKI.PowerShell'
    Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Debug -Message 'Entering function.' -Tag 'Trace'

    $defaultWarning = @{ Issuing = 21; Root = 120; Interception = 4 }
    $defaultCritical = @{ Issuing = 7; Root = 30; Interception = 2 }
    $warning = @{} + $defaultWarning
    $critical = @{} + $defaultCritical
    $configuredWarning = if ($PSBoundParameters.ContainsKey('WarningDays')) { $WarningDays } else { Resolve-PkiSetting -Member 'CrlWarningDays' }
    $configuredCritical = if ($PSBoundParameters.ContainsKey('CriticalDays')) { $CriticalDays } else { Resolve-PkiSetting -Member 'CrlCriticalDays' }
    if ($configuredWarning -is [System.Collections.IDictionary]) { foreach ($key in $configuredWarning.Keys) { $warning[[string]$key] = [double]$configuredWarning[$key] } }
    if ($configuredCritical -is [System.Collections.IDictionary]) { foreach ($key in $configuredCritical.Keys) { $critical[[string]$key] = [double]$configuredCritical[$key] } }

    $targets = [System.Collections.Generic.List[object]]::new()
    if ($PSBoundParameters.ContainsKey('Target')) {
      foreach ($item in $Target) { $targets.Add($item) }
    } else {
      foreach ($organization in Get-PkiOrganizationSetting) {
        $targets.Add([PSCustomObject]@{ OrganizationToken = $organization.Token; CaFileStem = $organization.RootCaFileStem; Kind = 'Root' })
        $targets.Add([PSCustomObject]@{ OrganizationToken = $organization.Token; CaFileStem = $organization.IssuingCaFileStem; Kind = 'Issuing' })
      }
    }
    foreach ($item in $AdditionalTarget) { $targets.Add($item) }

    $urlParameters = @{}
    if ($PSBoundParameters.ContainsKey('Alias')) { $urlParameters.Alias = $Alias }
    if ($PSBoundParameters.ContainsKey('Port')) { $urlParameters.Port = $Port }
    $work = Join-Path ([System.IO.Path]::GetTempPath()) ('PkiCrlHealth-{0}' -f [guid]::NewGuid().ToString('N'))
  }
  process {
    $null = New-Item -ItemType Directory -Path $work -Force
    try {
      foreach ($item in $targets) {
        $get = { param([string] $Name) if ($item -is [System.Collections.IDictionary]) { $item[$Name] } else { $item.$Name } }
        $token = [string](& $get 'OrganizationToken')
        $stem = [string](& $get 'CaFileStem')
        $kind = [string](& $get 'Kind')
        if ($kind -notin @('Root', 'Issuing', 'Interception')) { throw "Target $token/$stem has an invalid Kind '$kind'." }
        $urls = Get-PkiDistributionUrl -OrganizationToken $token -CaFileStem $stem @urlParameters

        $result = [ordered]@{
          OrganizationToken = $token
          CaFileStem = $stem
          Kind = $kind
          CrlUrl = $urls.CrlUrl
          Status = $null
          EventId = $null
          RemainingDays = $null
          NextUpdate = $null
          CrlNumberHex = $null
          WarningDays = $warning[$kind]
          CriticalDays = $critical[$kind]
          Message = $null
        }

        $crlFile = Join-Path $work "$token-$stem.crl"
        $certificateFile = Join-Path $work "$token-$stem.crt"
        $fetchError = $null
        foreach ($fetch in @(@{ Uri = $urls.CrlUrl; Path = $crlFile }, @{ Uri = $urls.CertificateUrl; Path = $certificateFile })) {
          Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Debug -Message "Calling $($fetch.Uri)" -Tag 'WebRequestCall'
          try {
            $null = Invoke-WebRequest -Uri $fetch.Uri -OutFile $fetch.Path -TimeoutSec $TimeoutSec -NoProxy -ErrorAction Stop
            Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Debug -Message "Successfully returned from $($fetch.Uri)" -Tag 'WebRequestCall'
          } catch {
            $fetchError = "$($fetch.Uri): $($_.Exception.Message)"
            break
          }
        }

        if ($fetchError) {
          $result.Status = 'FetchFailed'; $result.EventId = 4103
          $result.Message = "CRL fetch failed for $token/$stem ($kind): $fetchError"
        } else {
          $check = $null
          try { $check = Test-PkiCertificateRevocationList -CrlPath $crlFile -CaCertificatePath $certificateFile } catch { $check = $null; $fetchError = $_.Exception.Message }
          if ($null -ne $check) {
            $result.RemainingDays = $check.RemainingDays
            $result.NextUpdate = $check.NextUpdate
            $result.CrlNumberHex = $check.CrlNumberHex
          }
          $structural = if ($null -eq $check) { @("the served CA certificate could not be read: $fetchError") } else { @($check.Failures | Where-Object { $_ -notmatch 'expired|days left' }) }
          if ($structural.Count -gt 0) {
            $result.Status = 'Invalid'; $result.EventId = 4104
            $result.Message = "CRL for $token/$stem ($kind) is invalid: $($structural -join ' ')"
          } elseif ($check.IsExpired -or $check.RemainingDays -lt $critical[$kind]) {
            $result.Status = 'Critical'; $result.EventId = 4106
            $result.Message = "CRL for $token/$stem ($kind) has $($check.RemainingDays) days left (critical under $($critical[$kind])); nextUpdate $($check.NextUpdate.ToString('u'))."
          } elseif ($check.RemainingDays -lt $warning[$kind]) {
            $result.Status = 'Warning'; $result.EventId = 4105
            $result.Message = "CRL for $token/$stem ($kind) has $($check.RemainingDays) days left (warning under $($warning[$kind])); nextUpdate $($check.NextUpdate.ToString('u'))."
          } else {
            $result.Status = 'Healthy'; $result.EventId = 4100
            $result.Message = "CRL for $token/$stem ($kind) is healthy: $($check.RemainingDays) days left."
          }
        }

        if (-not $NoEvent) {
          $entryType = @{ Healthy = 'Information'; Warning = 'Warning'; Critical = 'Error'; Invalid = 'Error'; FetchFailed = 'Error' }[$result.Status]
          Write-PkiEvent -EventId $result.EventId -EntryType $entryType -Message $result.Message
        }
        [PSCustomObject]$result
      }
    } finally {
      Remove-Item -LiteralPath $work -Recurse -Force -ErrorAction SilentlyContinue -WhatIf:$false -Confirm:$false
    }
  }
  end {
    Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Debug -Message 'Leaving function.' -Tag 'Trace'
  }
}
