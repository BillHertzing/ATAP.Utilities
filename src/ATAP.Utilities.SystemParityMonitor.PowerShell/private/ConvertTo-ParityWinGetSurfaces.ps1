function ConvertTo-ParityWinGetSurfaces {
  [CmdletBinding()]
  param(
    [Parameter(Mandatory)]
    [AllowEmptyCollection()]
    [object[]] $Packages,

    [Parameter(Mandatory)]
    [string] $Source
  )

  begin {
    $fn = 'ConvertTo-ParityWinGetSurfaces'
    $mn = 'ATAP.Utilities.SystemParityMonitor.PowerShell'
    Write-ParityMessage -FunctionName $fn -ModuleName $mn -Level Debug -Message 'Normalizing WinGet installed package inventory.'

    function Compare-WinGetInstalledVersion([string] $Left, [string] $Right) {
      if ($Left -ceq $Right) { return 0 }
      $pattern = '^v?(?<Core>\d+(?:\.\d+)*)(?:-(?<Pre>[0-9A-Za-z.-]+))?(?:\+[0-9A-Za-z.-]+)?$'
      $leftMatch = [regex]::Match($Left, $pattern)
      $rightMatch = [regex]::Match($Right, $pattern)
      if (-not $leftMatch.Success -or -not $rightMatch.Success) {
        throw 'WinGet installed versions cannot be ordered safely; no newest version was inferred.'
      }
      $leftParts = $leftMatch.Groups['Core'].Value.Split('.')
      $rightParts = $rightMatch.Groups['Core'].Value.Split('.')
      for ($i = 0; $i -lt [Math]::Max($leftParts.Length, $rightParts.Length); $i++) {
        $a = if ($i -lt $leftParts.Length) { [Numerics.BigInteger]::Parse($leftParts[$i], [Globalization.CultureInfo]::InvariantCulture) } else { [Numerics.BigInteger]::Zero }
        $b = if ($i -lt $rightParts.Length) { [Numerics.BigInteger]::Parse($rightParts[$i], [Globalization.CultureInfo]::InvariantCulture) } else { [Numerics.BigInteger]::Zero }
        $comparison = $a.CompareTo($b)
        if ($comparison -ne 0) { return $comparison }
      }
      $leftPre = $leftMatch.Groups['Pre'].Value
      $rightPre = $rightMatch.Groups['Pre'].Value
      if ($leftPre -and -not $rightPre) { return -1 }
      if ($rightPre -and -not $leftPre) { return 1 }
      $leftParts = @($leftPre.Split('.'))
      $rightParts = @($rightPre.Split('.'))
      for ($i = 0; $i -lt [Math]::Min($leftParts.Length, $rightParts.Length); $i++) {
        $a = $leftParts[$i]; $b = $rightParts[$i]
        if ($a -match '^\d+$' -and $b -match '^\d+$') {
          $comparison = ([Numerics.BigInteger]::Parse($a)).CompareTo([Numerics.BigInteger]::Parse($b))
        } elseif ($a -match '^\d+$') { $comparison = -1
        } elseif ($b -match '^\d+$') { $comparison = 1
        } else { $comparison = [string]::CompareOrdinal($a, $b) }
        if ($comparison -ne 0) { return $comparison }
      }
      $comparison = $leftParts.Length.CompareTo($rightParts.Length)
      if ($comparison -ne 0) { return $comparison }
      # Equivalent numeric versions still have a stable spelling/order in /Installed.
      [string]::CompareOrdinal($Left, $Right)
    }
  }

  process {
    $groups = @{}
    foreach ($package in $Packages) {
      $id = ([string]$package.Id).Trim()
      $version = ([string]$package.Version).Trim()
      if ([string]::IsNullOrWhiteSpace($id) -or $id -match '[\s/\\:;]' -or
        [string]::IsNullOrWhiteSpace($version) -or $version -match '^(?i)(unknown|<unknown>)$' -or $version -match '[;\r\n]') {
        throw 'WinGet inventory contains a missing or invalid package identifier/installed version.'
      }
      $name = ConvertTo-ParityPackageName -Name $id
      if (-not $name) { throw 'WinGet package identifier normalizes to an empty key.' }
      if (-not $groups.ContainsKey($name)) {
        $groups[$name] = [pscustomobject]@{ Id = $id; Versions = [Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal) }
      } elseif ($groups[$name].Id -ine $id) {
        throw "Distinct WinGet identifiers normalize to the same journal key '$name'."
      }
      $null = $groups[$name].Versions.Add($version)
    }

    # Validate and order the entire inventory before emitting any successful rows.
    $surfaces = [Collections.Generic.List[object]]::new()
    foreach ($name in @($groups.Keys | Sort-Object)) {
      $versions = [Collections.Generic.List[string]]::new()
      foreach ($version in $groups[$name].Versions) { $versions.Add($version) }
      $versions.Sort([Comparison[string]]{ param($a, $b) Compare-WinGetInstalledVersion $a $b })
      $item = "Machine/WinGet/$name"
      $surfaces.Add([pscustomobject]@{ Category = 'PackageManager'; Item = $item; Value = $versions[$versions.Count - 1]; Source = $Source })
      $surfaces.Add([pscustomobject]@{ Category = 'PackageManager'; Item = "$item/Installed"; Value = ($versions -join ';'); Source = $Source })
    }
    $surfaces.Add([pscustomobject]@{ Category = 'PackageManagerStatus'; Item = 'Machine/WinGet'; Value = "Available;PackageCount=$($groups.Count)"; Source = $Source })
    $surfaces.ToArray()
  }

  end {
  }
}
