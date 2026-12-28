function Update-PkiC3RevocationAggregate {
  [CmdletBinding(SupportsShouldProcess)]
  [OutputType([pscustomobject])]
  param(
    [Parameter(Mandatory)] [string] $OutputPath,
    [Parameter(Mandatory)] [string] $IssuerCertificateSha256,
    [Parameter(Mandatory)] [System.Collections.IDictionary] $EnabledFeeds,
    [Parameter(Mandatory)] [timespan] $MaxFeedAge,
    [Parameter(Mandatory)] [timespan] $FutureClockTolerance
  )
  begin {
    $fn = 'Update-PkiC3RevocationAggregate'
    $mn = 'ATAP.Utilities.Security.PKI.PowerShell'
    $readUtc = {
      param($Value)
      if ($Value -is [datetime] -and $Value.Kind -eq [DateTimeKind]::Utc) {
        return [datetimeoffset]$Value
      }
      $parsed = [datetimeoffset]::MinValue
      if ($Value -isnot [string] -or $Value -cnotmatch '^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}(\.\d{1,7})?(Z|\+00:00)$' -or
          -not [datetimeoffset]::TryParse($Value, [cultureinfo]::InvariantCulture, [System.Globalization.DateTimeStyles]::None, [ref]$parsed)) {
        throw 'Expected a UTC timestamp.'
      }
      $parsed
    }
    $addRecords = {
      param([array] $Entries, [System.Collections.Generic.SortedDictionary[string,object]] $Records)
      $reasons = [enum]::GetNames([System.Security.Cryptography.X509Certificates.X509RevocationReason])
      foreach ($entry in $Entries) {
        if ($entry -isnot [System.Collections.IDictionary] -or $entry.Count -ne 3 -or
            $entry.SerialNumberHex -isnot [string] -or $entry.SerialNumberHex -notmatch '^([0-9A-Fa-f]{2}){1,20}$' -or
            $entry.Reason -isnot [string] -or $entry.Reason -notin $reasons) {
          throw 'Invalid revocation record.'
        }
        $serial = $entry.SerialNumberHex.ToUpperInvariant()
        $reason = $reasons -eq $entry.Reason | Select-Object -First 1
        $revokedUtc = (& $readUtc $entry.RevokedUtc).UtcDateTime.ToString('o', [cultureinfo]::InvariantCulture)
        if ($Records.ContainsKey($serial)) {
          $prior = $Records[$serial]
          if ($prior.RevokedUtc -cne $revokedUtc -or $prior.Reason -cne $reason) {
            throw "Conflicting records for serial $serial."
          }
          continue
        }
        $Records.Add($serial, [ordered]@{ SerialNumberHex = $serial; RevokedUtc = $revokedUtc; Reason = $reason })
      }
    }
  }
  process {
    $result = [pscustomobject]@{
      Status = 'Unchanged'
      AffectedTier = $null
      Detail = $null
      HasOutput = Test-Path -LiteralPath $OutputPath -PathType Leaf -ErrorAction Stop
    }
    $now = [datetimeoffset]::UtcNow
    $records = [System.Collections.Generic.SortedDictionary[string,object]]::new([StringComparer]::Ordinal)
    foreach ($tier in ($EnabledFeeds.Keys | Sort-Object -CaseSensitive)) {
      try {
        $feed = Get-Content -LiteralPath $EnabledFeeds[$tier] -Raw -ErrorAction Stop |
          ConvertFrom-Json -AsHashtable -NoEnumerate -ErrorAction Stop
        if ($feed -isnot [System.Collections.IDictionary] -or
            ($feed.schemaVersion -isnot [int] -and $feed.schemaVersion -isnot [long]) -or $feed.schemaVersion -ne 1 -or
            $feed.tier -cne $tier -or $feed.issuerCertificateSha256 -ne $IssuerCertificateSha256 -or $feed.entries -isnot [array]) {
          throw 'Unexpected schema, tier, issuer hash, or entries array.'
        }
        $generated = & $readUtc $feed.generatedUtc
        if ($generated -gt $now.Add($FutureClockTolerance)) { throw 'Feed timestamp exceeds the future clock tolerance.' }
        if ($generated -lt $now.Subtract($MaxFeedAge)) {
          $result.Status = 'Stale'
          $result.Detail = 'Feed is older than MaxFeedAge.'
          break
        }
        & $addRecords $feed.entries $records
      } catch [System.Management.Automation.ItemNotFoundException] {
        $result.Status = 'Missing'
        $result.Detail = 'Expected feed file was not found.'
        break
      } catch {
        $result.Status = 'Invalid'
        $result.Detail = $_.Exception.Message
        break
      }
    }

    if ($result.Status -ne 'Unchanged') {
      $result.AffectedTier = $tier
      Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Warning -Message "C3 feed for $tier ($($result.Status)): $($result.Detail)"
      return $result
    }

    $candidate = ConvertTo-Json -InputObject @($records.Values) -Depth 4 -Compress
    if ($result.HasOutput) {
      $existingText = Get-Content -LiteralPath $OutputPath -Raw -ErrorAction Stop
      try {
        $existing = ConvertFrom-Json -InputObject $existingText -AsHashtable -NoEnumerate -ErrorAction Stop
        if ($existing -is [array]) {
          $existingRecords = [System.Collections.Generic.SortedDictionary[string,object]]::new([StringComparer]::Ordinal)
          & $addRecords $existing $existingRecords
          $current = ConvertTo-Json -InputObject @($existingRecords.Values) -Depth 4 -Compress
          if ($existingRecords.Count -eq $existing.Count -and $current -ceq $candidate) { return $result }
        }
      } catch {
        Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Warning -Message "Replacing invalid C3 aggregate at '$OutputPath' from fresh feeds."
      }
    }

    if (-not $PSCmdlet.ShouldProcess($OutputPath, 'Replace revocation aggregate')) {
      $result.Status = 'WouldReplace'
      return $result
    }
    $temporary = Join-Path ([IO.Path]::GetDirectoryName($OutputPath)) ('C3-Revocation-' + [guid]::NewGuid().ToString('N') + '.tmp')
    try {
      [IO.File]::WriteAllText($temporary, $candidate + [Environment]::NewLine, [Text.UTF8Encoding]::new($false))
      [IO.File]::Move($temporary, $OutputPath, $true)
    } finally {
      if ([IO.File]::Exists($temporary)) { [IO.File]::Delete($temporary) }
    }
    $result.Status = 'Updated'
    $result.HasOutput = $true
    $result
  }
  end {}
}
