# Test helper (dot-sourced by the rehearsal contract tests; not a *.Tests.ps1 file, so Pester does
# not discover it). Builds a synthetic schemaVersion 2 rehearsal contract, its verifier files, a
# refused-lineage archive and a package migrations folder under a test root, so the rehearsal
# logic is tested independently of the repository's real migration lineage. The real committed
# contract is covered separately by Read-RehearsalBoundaryContract.Tests.ps1 ('the committed contract').
#
# Synthetic lineage 'SynV6':
#   V00010__Syn_One   \
#   V00020__Syn_Two    > boundary 00020 kind Baseline    (tag SB, key ATAP.SynBase.ExpectedCatalog, After verifier)
#   V00030__Syn_Three -> boundary 00030 kind Plain
#   V00040__Syn_Four  -> boundary 00040 kind BeforeAfter (tag 40, key ATAP.SynBA.ExpectedCatalog)
#   admittedBaselines: empty, 00020, 00030, 00040
#   refused lineage 'SynLegacy' fingerprint: archived V00010__Syn_Legacy_One (different checksum)
function New-SyntheticRehearsalContract {
  [CmdletBinding()]
  param(
    [Parameter(Mandatory)][string]$Root,
    [scriptblock]$MutateContract
  )
  begin {
    if (-not (Test-Path -LiteralPath 'Function:\Get-FlywayMigrationChecksum')) {
      . (Join-Path $PSScriptRoot '../../private/Get-FlywayMigrationChecksum.ps1')
    }
  }
  process {
    $utf8 = [Text.UTF8Encoding]::new($false)
    $database = Join-Path $Root 'Database'
    $verify = Join-Path $database 'Verify'
    $archive = Join-Path $database 'Flyway/Archive/SynLegacy/SQL'
    $migrations = Join-Path $Root 'package/db/migrations'
    foreach ($folder in @((Join-Path $verify 'Syn'), $archive, $migrations)) { $null = New-Item -ItemType Directory -Path $folder -Force }

    $baselineVerifier = Join-Path $verify 'Syn/Verify_Syn_Baseline.sql'
    $beforeAfterVerifier = Join-Path $verify 'Syn/Verify_Syn_BeforeAfter.sql'
    [IO.File]::WriteAllText($baselineVerifier, "-- SESSION_CONTEXT(N'ATAP.SynBase.ExpectedCatalog')`nSELECT N'AfterSB' AS FixturePhase;`n", $utf8)
    [IO.File]::WriteAllText($beforeAfterVerifier, "-- SESSION_CONTEXT(N'ATAP.SynBA.ExpectedCatalog')`nSELECT @VerificationPhase + N'40' AS FixturePhase;`n", $utf8)

    $legacyPath = Join-Path $archive 'V00010__Syn_Legacy_One.sql'
    [IO.File]::WriteAllText($legacyPath, "CREATE TABLE dbo.LegacyOne (Id int);`n", $utf8)

    $names = @('V00010__Syn_One.sql', 'V00020__Syn_Two.sql', 'V00030__Syn_Three.sql', 'V00040__Syn_Four.sql')
    $pins = foreach ($name in $names) {
      $path = Join-Path $migrations $name
      [IO.File]::WriteAllText($path, "-- $name`nCREATE TABLE dbo.[$($name.Substring(8, 8))] (Id int);`n", $utf8)
      [pscustomobject]@{
        Version = $name.Substring(1, 5); Script = $name
        Description = $name.Substring(8, $name.Length - 12).Replace('_', ' ')
        Checksum = Get-FlywayMigrationChecksum -Path ([IO.Path]::GetFullPath($path))
      }
    }
    $sha = { param($p) [Convert]::ToHexString([Security.Cryptography.SHA256]::HashData([IO.File]::ReadAllBytes($p))) }
    $contract = [ordered]@{
      '$comment' = 'Synthetic test contract.'
      schemaVersion = 2; packageId = 'ATAPUtilities.Database'; sourceDatabaseName = 'ATAPUtilities'
      lineage = [ordered]@{ name = 'SynV6'; baselineCommit = ('ab' * 20); admitEmptyDatabase = $true }
      migrations = @($pins | ForEach-Object { [ordered]@{ version = $_.Version; script = $_.Script; description = $_.Description; checksum = $_.Checksum } })
      boundaries = @(
        [ordered]@{ version = '00020'; kind = 'Baseline'; phaseTag = 'SB'; sessionContextKey = 'ATAP.SynBase.ExpectedCatalog'
          verifiers = @([ordered]@{ role = 'After'; path = 'Syn/Verify_Syn_Baseline.sql'; sha256 = (& $sha $baselineVerifier) }) }
        [ordered]@{ version = '00030'; kind = 'Plain' }
        [ordered]@{ version = '00040'; kind = 'BeforeAfter'; phaseTag = '40'; sessionContextKey = 'ATAP.SynBA.ExpectedCatalog'
          verifiers = @([ordered]@{ role = 'BeforeAfter'; path = 'Syn/Verify_Syn_BeforeAfter.sql'; sha256 = (& $sha $beforeAfterVerifier) }) }
      )
      admittedBaselines = @('empty', '00020', '00030', '00040')
      refusedLineages = @([ordered]@{ name = 'SynLegacy'; archive = '../Flyway/Archive/SynLegacy/SQL'
          fingerprints = @([ordered]@{ version = '00010'; checksum = (Get-FlywayMigrationChecksum -Path ([IO.Path]::GetFullPath($legacyPath))) }) })
    }
    if ($MutateContract) { & $MutateContract $contract }
    $contractPath = [IO.Path]::GetFullPath((Join-Path $verify 'RehearsalBoundaries.json'))
    [IO.File]::WriteAllText($contractPath, ($contract | ConvertTo-Json -Depth 10), $utf8)
    [pscustomobject]@{
      Root = $Root; ContractPath = $contractPath; MigrationsPath = [IO.Path]::GetFullPath($migrations)
      PackagePath = [IO.Path]::GetFullPath((Join-Path $Root 'package'))
      Names = [string[]]$names; Pins = @($pins)
      LegacyChecksum = Get-FlywayMigrationChecksum -Path ([IO.Path]::GetFullPath($legacyPath))
    }
  }
  end {}
}

# History rows as the rehearsal reads them, for the first $Count contract pins.
function New-SyntheticHistoryRows {
  param([object[]]$Pins, [int]$Count)
  @($Pins | Select-Object -First $Count | ForEach-Object {
      [pscustomobject]@{ version = $_.Version; description = $_.Description; type = 'SQL'; script = $_.Script; checksum = [int]$_.Checksum; success = $true }
    })
}
