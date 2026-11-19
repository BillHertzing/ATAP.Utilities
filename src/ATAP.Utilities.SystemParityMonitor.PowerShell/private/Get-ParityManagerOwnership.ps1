function Get-ParityManagerOwnership {
  [CmdletBinding()]
  param(
    [object] $ManagerOwnership,

    [switch] $UseRegisteredSettings
  )

  begin {
    $fn = 'Get-ParityManagerOwnership'
    $mn = 'ATAP.Utilities.SystemParityMonitor.PowerShell'
    Write-ParityMessage -FunctionName $fn -ModuleName $mn -Level Debug -Message 'Validating the declared package-manager ownership contract.'
  }

  process {
    # Explicit policy is also useful for isolated planning/tests. This does not
    # declare or register the future IAC/ConfigRootKeys configuration surface.
    if ($null -ne $ManagerOwnership -and $UseRegisteredSettings) { throw 'Select explicit ManagerOwnership or registered settings, not both.' }
    if ($UseRegisteredSettings) {
      if ($global:configRootKeys -isnot [Collections.IDictionary] -or $global:settings -isnot [Collections.IDictionary]) {
        throw 'Registered PackageOwnership settings are not configured.'
      }
      foreach ($name in @('PackageOwnershipConfigRootKey', 'PackageOwnershipSchemaVersionConfigRootKey', 'PackageOwnershipManagerOwnershipConfigRootKey')) {
        if (-not $global:configRootKeys.Contains($name) -or $global:configRootKeys[$name] -isnot [string] -or
          [string]::IsNullOrWhiteSpace($global:configRootKeys[$name])) { throw "Registered ownership key '$name' is missing or invalid." }
      }
      $rootKey = $global:configRootKeys['PackageOwnershipConfigRootKey']
      $schemaKey = $global:configRootKeys['PackageOwnershipSchemaVersionConfigRootKey']
      $managerKey = $global:configRootKeys['PackageOwnershipManagerOwnershipConfigRootKey']
      $section = $global:settings[$rootKey]
      if ($section -isnot [Collections.IDictionary] -or -not $section.Contains($schemaKey) -or -not $section.Contains($managerKey)) {
        throw 'Registered PackageOwnership must contain nested schema and ManagerOwnership fields.'
      }
      if (($section[$schemaKey] -isnot [int] -and $section[$schemaKey] -isnot [long]) -or $section[$schemaKey] -ne 1) {
        throw 'Registered PackageOwnership requires schema version 1.'
      }
      $ManagerOwnership = $section[$managerKey]
    }
    if ($null -eq $ManagerOwnership) { throw 'ManagerOwnership is not configured; package remediation is refused.' }
    $fields = if ($ManagerOwnership -is [Collections.IDictionary]) { @($ManagerOwnership.Keys) } else { @($ManagerOwnership.PSObject.Properties.Name) }
    if ($fields -notcontains 'WinGet' -or $fields -notcontains 'ChocolateyExcluded' -or
      $null -eq $ManagerOwnership.WinGet -or $null -eq $ManagerOwnership.ChocolateyExcluded) {
      throw 'ManagerOwnership requires explicit WinGet and ChocolateyExcluded arrays.'
    }
    if ($ManagerOwnership.WinGet -is [string] -or $ManagerOwnership.ChocolateyExcluded -is [string]) {
      throw 'ManagerOwnership WinGet and ChocolateyExcluded must be arrays, not scalar strings.'
    }
    $patterns = [Collections.Generic.List[regex]]::new()
    foreach ($pattern in @($ManagerOwnership.ChocolateyExcluded)) {
      if ($pattern -isnot [string] -or [string]::IsNullOrWhiteSpace($pattern)) { throw 'ChocolateyExcluded contains an invalid pattern.' }
      $patterns.Add([regex]::new($pattern, [Text.RegularExpressions.RegexOptions]::IgnoreCase -bor [Text.RegularExpressions.RegexOptions]::CultureInvariant, [TimeSpan]::FromMilliseconds(250)))
    }
    foreach ($id in @($ManagerOwnership.WinGet)) {
      if ($id -isnot [string] -or [string]::IsNullOrWhiteSpace($id) -or $id -match '[\s/\\:;]') { throw 'ManagerOwnership WinGet contains an invalid package identifier/pattern.' }
    }
    if (@($ManagerOwnership.WinGet).Count -gt 0 -and $patterns.Count -eq 0) { throw 'WinGet ownership requires explicit Chocolatey exclusions.' }
    [pscustomobject]@{ WinGet = @($ManagerOwnership.WinGet); ChocolateyExcluded = @($ManagerOwnership.ChocolateyExcluded); ExclusionPatterns = $patterns.ToArray() }
  }

  end {
  }
}
