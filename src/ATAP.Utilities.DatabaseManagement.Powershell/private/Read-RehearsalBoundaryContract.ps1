function Read-RehearsalBoundaryContract {
  <#
  .SYNOPSIS
    Loads and validates a database rehearsal boundary contract (RehearsalBoundaries.json, schemaVersion 2).
  .DESCRIPTION
    Private, read-only source seam for Invoke-DatabasePackageRehearsal and Invoke-FlywayRehearsal.
    The contract names the migration lineage, pins every migration (script, Flyway description and
    Flyway checksum), groups the migrations into rehearsal boundaries, lists the admitted clone
    baselines and names the refused lineages (with checksum fingerprints) that a clone must not
    hold. Every check fails closed (throws).

    schemaVersion 1 (the pre-V6 floor/newMigrations shape) is refused, never reinterpreted.

    Structural checks: exact property names; nonempty packageId and safe sourceDatabaseName; a
    lineage (name, 40-hex baselineCommit, admitEmptyDatabase); migrations with unique ascending
    five-digit versions, a script name of that version, the Flyway description derived from the
    script name and a signed 32-bit checksum; strictly ascending boundaries that are migration
    versions, the last boundary being the last migration; known kinds (Baseline, Plain,
    BeforeAfter) with the verifier roles each kind needs, Baseline only first; unique session
    context keys; admitted baselines that are 'empty' (only with admitEmptyDatabase) or a
    boundary; refused lineages whose archived scripts exist inside the Database folder and whose
    computed checksums equal each fingerprint. Every verifier path is relative, stays inside the
    contract folder, exists, matches its SHA-256 pin before any SQL runs and is strict UTF-8.

    When MigrationNames is supplied (the package's migration file names), the package must be
    exactly the contract migrations through a boundary, which becomes TargetVersion. When
    MigrationsPath is also supplied, that folder must hold exactly those files and each file's
    Flyway checksum must equal its pin.
  .PARAMETER Path
    Absolute, trim-exact path to the contract JSON file.
  .PARAMETER MigrationNames
    Optional package migration file names (for example V00010__Name.sql), in any order.
  .PARAMETER MigrationsPath
    Optional absolute folder holding the package migration files. Requires MigrationNames.
  .OUTPUTS
    [PSCustomObject] Path, PackageId, SourceDatabaseName, Lineage (Name, BaselineCommit,
    AdmitEmptyDatabase), Migrations (Version, Script, Description, Checksum), Boundaries (Version,
    Kind, PhaseTag, SessionContextKey, NewMigrations, Verifiers with Role, Path, Sha256, Text),
    AdmittedBaselines, RefusedLineages (Name, Fingerprints with Version, Checksum); with
    MigrationNames also MigrationNames, MigrationVersions, PackageMigrations and TargetVersion.
  .EXAMPLE
    Read-RehearsalBoundaryContract -Path "$repo\Database\Verify\RehearsalBoundaries.json" -MigrationNames $names -MigrationsPath "$repo\Database\Flyway\SQL"
  .NOTES
    Design: D:\ATAPArtifacts\AgentWork\Sprint0017\V6RehearsalContract-20261129\Design.md (approved by Bill 2026-11-29).
    Strict-mode safe: every collection is wrapped in @() before .Count. Member projection uses
    script blocks, never 'ForEach-Object <Member>', which honours -WhatIf and then yields nothing.
  .LINK
    ../public/Invoke-FlywayRehearsal.ps1
  #>
  [CmdletBinding()]
  [OutputType([PSCustomObject])]
  param(
    [Parameter(Mandatory)][ValidateNotNullOrEmpty()][string]$Path,
    [string[]]$MigrationNames,
    [string]$MigrationsPath
  )
  begin {
    $fn = 'Read-RehearsalBoundaryContract'
    $mn = 'ATAP.Utilities.DatabaseManagement.Powershell'
    Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Debug -Message "Entering $fn" -Tag 'Trace'
    if ($Path -cne $Path.Trim() -or -not [IO.Path]::IsPathFullyQualified($Path)) {
      throw 'Rehearsal boundary contract path must be absolute and trim-exact.'
    }
    if ($PSBoundParameters.ContainsKey('MigrationNames') -and @($MigrationNames).Count -eq 0) {
      throw 'Rehearsal boundary contract migration names must be nonempty when supplied.'
    }
    if ($PSBoundParameters.ContainsKey('MigrationsPath')) {
      if (-not $PSBoundParameters.ContainsKey('MigrationNames')) { throw 'Rehearsal boundary contract MigrationsPath requires MigrationNames.' }
      if ([string]::IsNullOrWhiteSpace($MigrationsPath) -or $MigrationsPath -cne $MigrationsPath.Trim() -or
          -not [IO.Path]::IsPathFullyQualified($MigrationsPath)) {
        throw 'Rehearsal boundary contract MigrationsPath must be absolute and trim-exact.'
      }
    }
    if (-not (Test-Path -LiteralPath 'Function:\Get-FlywayMigrationChecksum')) {
      . (Join-Path $PSScriptRoot 'Get-FlywayMigrationChecksum.ps1')
    }
  }
  process {
    $versionPattern = '\A[0-9]{5}\z'
    $migrationPattern = '\AV([0-9]{5})__([A-Za-z0-9_]+)\.sql\z'
    $kinds = @('Baseline', 'Plain', 'BeforeAfter')
    function assertProperties([object]$Object, [string[]]$Required, [string[]]$Optional, [string]$Where) {
      if ($null -eq $Object -or $Object -isnot [Management.Automation.PSCustomObject]) { throw "Rehearsal boundary contract: $Where must be an object." }
      $names = @($Object.PSObject.Properties.Name)
      foreach ($name in $names) {
        if ($name -cnotin @($Required + $Optional)) { throw "Rehearsal boundary contract: $Where has unknown property '$name'." }
      }
      foreach ($name in $Required) {
        if ($name -cnotin $names) { throw "Rehearsal boundary contract: $Where is missing '$name'." }
      }
    }
    function assertText([object]$Value, [string]$Where) {
      if ($Value -isnot [string] -or [string]::IsNullOrWhiteSpace($Value) -or $Value -cne $Value.Trim()) {
        throw "Rehearsal boundary contract: $Where must be a nonempty trim-exact string."
      }
    }
    function assertArray([object]$Value, [string]$Where) {
      if ($Value -isnot [object[]] -or @($Value).Count -eq 0) { throw "Rehearsal boundary contract: $Where must be a nonempty array." }
    }
    function assertInt32([object]$Value, [string]$Where) {
      if (($Value -isnot [long] -and $Value -isnot [int]) -or $Value -lt [int]::MinValue -or $Value -gt [int]::MaxValue) {
        throw "Rehearsal boundary contract: $Where must be a signed 32-bit integer."
      }
    }
    function migrationVersion([string]$Name, [string]$Where) {
      $match = [regex]::Match($Name, $migrationPattern)
      if (-not $match.Success) { throw "Rehearsal boundary contract: $Where '$Name' is not a versioned migration file name." }
      return $match.Groups[1].Value
    }
    function insideFolder([string]$Root, [string]$Candidate) {
      $prefix = $Root.TrimEnd('\', '/') + [IO.Path]::DirectorySeparatorChar
      return $Candidate.StartsWith($prefix, [StringComparison]::OrdinalIgnoreCase)
    }

    if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) { throw "Rehearsal boundary contract not found: '$Path'." }
    $contractRoot = [IO.Path]::GetFullPath([IO.Path]::GetDirectoryName($Path))
    $databaseRoot = [IO.Path]::GetFullPath([IO.Path]::GetDirectoryName($contractRoot))
    try { $raw = [IO.File]::ReadAllText($Path, [Text.UTF8Encoding]::new($false, $true)) }
    catch { throw "Rehearsal boundary contract is not readable strict UTF-8: '$Path'." }
    try { $contract = $raw | ConvertFrom-Json -ErrorAction Stop }
    catch { throw "Rehearsal boundary contract is not valid JSON: '$Path'." }
    if ($null -eq $contract -or $contract -isnot [Management.Automation.PSCustomObject]) { throw 'Rehearsal boundary contract: root must be an object.' }

    $schemaVersionProperty = $contract.PSObject.Properties['schemaVersion']
    if ($null -ne $schemaVersionProperty -and ($schemaVersionProperty.Value -is [long] -or $schemaVersionProperty.Value -is [int]) -and
        $schemaVersionProperty.Value -eq 1) {
      throw 'Rehearsal boundary contract: schemaVersion 1 describes the pre-V6 lineage; this module reads only schemaVersion 2 (V6) contracts.'
    }
    assertProperties $contract @('schemaVersion', 'packageId', 'sourceDatabaseName', 'lineage', 'migrations', 'boundaries', 'admittedBaselines', 'refusedLineages') @('$comment') 'root'
    if (($contract.schemaVersion -isnot [long] -and $contract.schemaVersion -isnot [int]) -or $contract.schemaVersion -ne 2) {
      throw 'Rehearsal boundary contract: schemaVersion must be the integer 2.'
    }
    assertText $contract.packageId 'packageId'
    assertText $contract.sourceDatabaseName 'sourceDatabaseName'
    if ($contract.sourceDatabaseName -cnotmatch '\A[A-Za-z0-9_-]{1,64}\z') { throw 'Rehearsal boundary contract: sourceDatabaseName must be a safe exact catalog name.' }

    # Lineage.
    assertProperties $contract.lineage @('name', 'baselineCommit', 'admitEmptyDatabase') @() 'lineage'
    assertText $contract.lineage.name 'lineage.name'
    if ($contract.lineage.name -cnotmatch '\A[A-Za-z0-9._-]{1,64}\z') { throw 'Rehearsal boundary contract: lineage.name must be a 1-64 character token.' }
    assertText $contract.lineage.baselineCommit 'lineage.baselineCommit'
    if ($contract.lineage.baselineCommit -cnotmatch '\A[0-9a-f]{40}\z') { throw 'Rehearsal boundary contract: lineage.baselineCommit must be a 40-digit lowercase hex commit.' }
    if ($contract.lineage.admitEmptyDatabase -isnot [bool]) { throw 'Rehearsal boundary contract: lineage.admitEmptyDatabase must be a boolean.' }
    $lineage = [PSCustomObject]@{
      Name = [string]$contract.lineage.name; BaselineCommit = [string]$contract.lineage.baselineCommit
      AdmitEmptyDatabase = [bool]$contract.lineage.admitEmptyDatabase
    }

    # Migrations.
    assertArray $contract.migrations 'migrations'
    $rawMigrations = @($contract.migrations)
    $migrations = [Collections.Generic.List[object]]::new()
    $previousMigration = '00000'
    for ($index = 0; $index -lt $rawMigrations.Count; $index++) {
      $entry = $rawMigrations[$index]
      $where = "migrations[$index]"
      assertProperties $entry @('version', 'script', 'description', 'checksum') @() $where
      assertText $entry.version "$where.version"
      if ($entry.version -cnotmatch $versionPattern) { throw "Rehearsal boundary contract: $where.version must be five digits." }
      if ([string]::CompareOrdinal($entry.version, $previousMigration) -le 0) { throw "Rehearsal boundary contract: $where.version must be strictly ascending." }
      assertText $entry.script "$where.script"
      $scriptMatch = [regex]::Match($entry.script, $migrationPattern)
      if (-not $scriptMatch.Success -or $scriptMatch.Groups[1].Value -cne $entry.version) {
        throw "Rehearsal boundary contract: $where.script must be V$($entry.version)__<Description>.sql."
      }
      assertText $entry.description "$where.description"
      if ($entry.description -cne $scriptMatch.Groups[2].Value.Replace('_', ' ')) {
        throw "Rehearsal boundary contract: $where.description must be the Flyway description of its script."
      }
      assertInt32 $entry.checksum "$where.checksum"
      $migrations.Add([PSCustomObject]@{
          Version = [string]$entry.version; Script = [string]$entry.script
          Description = [string]$entry.description; Checksum = [int]$entry.checksum
        })
      $previousMigration = [string]$entry.version
    }
    $migrationVersions = [string[]]@($migrations | ForEach-Object { $_.Version })

    # Boundaries.
    assertArray $contract.boundaries 'boundaries'
    $rawBoundaries = @($contract.boundaries)
    $boundaries = [Collections.Generic.List[object]]::new()
    $previousVersion = '00000'
    $sessionKeys = [Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
    $verifierPaths = [Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
    $utf8 = [Text.UTF8Encoding]::new($false, $true)
    for ($index = 0; $index -lt $rawBoundaries.Count; $index++) {
      $entry = $rawBoundaries[$index]
      $where = "boundaries[$index]"
      assertProperties $entry @('version', 'kind') @('phaseTag', 'sessionContextKey', 'verifiers') $where
      assertText $entry.version "$where.version"
      if ($entry.version -cnotmatch $versionPattern) { throw "Rehearsal boundary contract: $where.version must be five digits." }
      if ([string]::CompareOrdinal($entry.version, $previousVersion) -le 0) { throw "Rehearsal boundary contract: $where.version must be strictly ascending." }
      if ($entry.version -cnotin $migrationVersions) { throw "Rehearsal boundary contract: $where.version must be a contract migration version." }
      assertText $entry.kind "$where.kind"
      if ($entry.kind -cnotin $kinds) { throw "Rehearsal boundary contract: $where.kind '$($entry.kind)' is not a known kind." }
      if ($entry.kind -ceq 'Baseline' -and $index -ne 0) { throw "Rehearsal boundary contract: $where (Baseline) must be the first boundary." }

      $owned = [string[]]@($migrations | Where-Object {
          [string]::CompareOrdinal($_.Version, $previousVersion) -gt 0 -and [string]::CompareOrdinal($_.Version, $entry.version) -le 0
        } | ForEach-Object { $_.Script })

      $phaseTag = ([int]$entry.version).ToString([Globalization.CultureInfo]::InvariantCulture)
      if ($entry.PSObject.Properties.Name -ccontains 'phaseTag') {
        assertText $entry.phaseTag "$where.phaseTag"
        if ($entry.phaseTag -cnotmatch '\A[A-Za-z0-9]{1,8}\z') { throw "Rehearsal boundary contract: $where.phaseTag must be 1-8 letters or digits." }
        $phaseTag = [string]$entry.phaseTag
      }
      $requiredRoles = @(switch -CaseSensitive ($entry.kind) { 'Baseline' { 'After' } 'BeforeAfter' { 'BeforeAfter' } })
      $sessionKey = $null
      if ($entry.kind -ceq 'BeforeAfter' -or $entry.kind -ceq 'Baseline') {
        if ($entry.PSObject.Properties.Name -cnotcontains 'sessionContextKey') { throw "Rehearsal boundary contract: $where ($($entry.kind)) requires sessionContextKey." }
        assertText $entry.sessionContextKey "$where.sessionContextKey"
        if ($entry.sessionContextKey -cnotmatch '\AATAP\.[A-Za-z0-9]{1,64}\.ExpectedCatalog\z') {
          throw "Rehearsal boundary contract: $where.sessionContextKey must match ATAP.<Name>.ExpectedCatalog."
        }
        if (-not $sessionKeys.Add($entry.sessionContextKey)) { throw "Rehearsal boundary contract: $where.sessionContextKey is not unique." }
        $sessionKey = [string]$entry.sessionContextKey
      }
      elseif ($entry.PSObject.Properties.Name -ccontains 'sessionContextKey') {
        throw "Rehearsal boundary contract: $where.sessionContextKey is only valid for Baseline and BeforeAfter boundaries."
      }

      $verifiers = [Collections.Generic.List[object]]::new()
      $hasVerifiers = $entry.PSObject.Properties.Name -ccontains 'verifiers'
      if ($hasVerifiers -and $entry.verifiers -isnot [object[]]) { throw "Rehearsal boundary contract: $where.verifiers must be an array." }
      $rawVerifiers = @(if ($hasVerifiers) { $entry.verifiers })
      $roles = @($rawVerifiers | ForEach-Object { if ($_ -is [Management.Automation.PSCustomObject] -and $_.PSObject.Properties.Name -ccontains 'role') { $_.role } })
      if ((@($roles) -join '|') -cne (@($requiredRoles) -join '|')) {
        throw "Rehearsal boundary contract: $where ($($entry.kind)) requires verifier roles [$(@($requiredRoles) -join ', ')] in that order."
      }
      for ($verifierIndex = 0; $verifierIndex -lt $rawVerifiers.Count; $verifierIndex++) {
        $verifier = $rawVerifiers[$verifierIndex]
        $verifierWhere = "$where.verifiers[$verifierIndex]"
        assertProperties $verifier @('role', 'path', 'sha256') @() $verifierWhere
        assertText $verifier.path "$verifierWhere.path"
        assertText $verifier.sha256 "$verifierWhere.sha256"
        if ($verifier.sha256 -cnotmatch '\A[0-9A-F]{64}\z') { throw "Rehearsal boundary contract: $verifierWhere.sha256 must be 64 uppercase hex digits." }
        if ([IO.Path]::IsPathRooted($verifier.path) -or $verifier.path -match '(^|[\\/])\.\.?([\\/]|$)' -or $verifier.path -match ':') {
          throw "Rehearsal boundary contract: $verifierWhere.path must be a plain relative path inside the contract folder."
        }
        $fullPath = [IO.Path]::GetFullPath([IO.Path]::Combine($contractRoot, $verifier.path))
        if (-not (insideFolder $contractRoot $fullPath)) { throw "Rehearsal boundary contract: $verifierWhere.path escapes the contract folder." }
        if (-not $verifierPaths.Add($fullPath)) { throw "Rehearsal boundary contract: $verifierWhere.path is used more than once." }
        if (-not (Test-Path -LiteralPath $fullPath -PathType Leaf)) { throw "Rehearsal boundary contract: verifier '$($verifier.path)' is missing." }
        [byte[]]$bytes = [IO.File]::ReadAllBytes($fullPath)
        $actual = [Convert]::ToHexString([Security.Cryptography.SHA256]::HashData($bytes))
        if (-not [string]::Equals($actual, $verifier.sha256, [StringComparison]::Ordinal)) {
          throw "Rehearsal boundary contract: verifier '$($verifier.path)' does not match its SHA-256 pin."
        }
        try { $text = $utf8.GetString($bytes) } catch { throw "Rehearsal boundary contract: verifier '$($verifier.path)' is not strict UTF-8." }
        if ([string]::IsNullOrWhiteSpace($text)) { throw "Rehearsal boundary contract: verifier '$($verifier.path)' is empty." }
        $verifiers.Add([PSCustomObject]@{ Role = [string]$verifier.role; Path = $fullPath; Sha256 = $actual; Text = $text })
      }

      $boundaries.Add([PSCustomObject]@{
          Version = [string]$entry.version; Kind = [string]$entry.kind; PhaseTag = $phaseTag
          SessionContextKey = $sessionKey; NewMigrations = $owned; Verifiers = $verifiers.ToArray()
        })
      $previousVersion = [string]$entry.version
    }
    if ($previousVersion -cne $migrationVersions[$migrationVersions.Count - 1]) {
      throw 'Rehearsal boundary contract: the last boundary must be the last contract migration (every migration belongs to a boundary).'
    }
    $boundaryVersions = [string[]]@($boundaries | ForEach-Object { $_.Version })

    # Admitted baselines.
    assertArray $contract.admittedBaselines 'admittedBaselines'
    $baselineSet = [Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
    foreach ($baseline in @($contract.admittedBaselines)) {
      assertText $baseline 'admittedBaselines entry'
      if ($baseline -ceq 'empty') {
        if (-not $lineage.AdmitEmptyDatabase) { throw "Rehearsal boundary contract: admitted baseline 'empty' requires lineage.admitEmptyDatabase." }
      }
      elseif ($baseline -cnotin $boundaryVersions) { throw "Rehearsal boundary contract: admitted baseline '$baseline' is neither 'empty' nor a boundary." }
      if (-not $baselineSet.Add($baseline)) { throw "Rehearsal boundary contract: admitted baseline '$baseline' is duplicated." }
    }

    # Refused lineages.
    assertArray $contract.refusedLineages 'refusedLineages'
    $refused = [Collections.Generic.List[object]]::new()
    $rawRefused = @($contract.refusedLineages)
    for ($index = 0; $index -lt $rawRefused.Count; $index++) {
      $entry = $rawRefused[$index]
      $where = "refusedLineages[$index]"
      assertProperties $entry @('name', 'archive', 'fingerprints') @() $where
      assertText $entry.name "$where.name"
      if ($entry.name -cnotmatch '\A[A-Za-z0-9._-]{1,64}\z' -or $entry.name -ceq $lineage.Name) {
        throw "Rehearsal boundary contract: $where.name must be a 1-64 character token other than the contract lineage."
      }
      assertText $entry.archive "$where.archive"
      if ([IO.Path]::IsPathRooted($entry.archive) -or $entry.archive -match ':') { throw "Rehearsal boundary contract: $where.archive must be a relative path." }
      $archivePath = [IO.Path]::GetFullPath([IO.Path]::Combine($contractRoot, $entry.archive))
      if (-not (insideFolder $databaseRoot $archivePath) -or -not (Test-Path -LiteralPath $archivePath -PathType Container)) {
        throw "Rehearsal boundary contract: $where.archive must be an existing folder inside the Database folder."
      }
      assertArray $entry.fingerprints "$where.fingerprints"
      $fingerprints = [Collections.Generic.List[object]]::new()
      $rawFingerprints = @($entry.fingerprints)
      for ($fingerprintIndex = 0; $fingerprintIndex -lt $rawFingerprints.Count; $fingerprintIndex++) {
        $fingerprint = $rawFingerprints[$fingerprintIndex]
        $fingerprintWhere = "$where.fingerprints[$fingerprintIndex]"
        assertProperties $fingerprint @('version', 'checksum') @() $fingerprintWhere
        assertText $fingerprint.version "$fingerprintWhere.version"
        if ($fingerprint.version -cnotmatch $versionPattern) { throw "Rehearsal boundary contract: $fingerprintWhere.version must be five digits." }
        assertInt32 $fingerprint.checksum "$fingerprintWhere.checksum"
        $archived = @(Get-ChildItem -LiteralPath $archivePath -File -Filter "V$($fingerprint.version)__*.sql" -ErrorAction Stop)
        if ($archived.Count -ne 1) { throw "Rehearsal boundary contract: $fingerprintWhere has no single archived V$($fingerprint.version) script." }
        if ((Get-FlywayMigrationChecksum -Path $archived[0].FullName) -ne [int]$fingerprint.checksum) {
          throw "Rehearsal boundary contract: $fingerprintWhere checksum does not match the archived script."
        }
        if (@($migrations | Where-Object { $_.Version -ceq $fingerprint.version -and $_.Checksum -eq [int]$fingerprint.checksum }).Count -ne 0) {
          throw "Rehearsal boundary contract: $fingerprintWhere equals a contract migration."
        }
        $fingerprints.Add([PSCustomObject]@{ Version = [string]$fingerprint.version; Checksum = [int]$fingerprint.checksum })
      }
      $refused.Add([PSCustomObject]@{ Name = [string]$entry.name; Fingerprints = $fingerprints.ToArray() })
    }

    $result = [ordered]@{
      Path = [IO.Path]::GetFullPath($Path); PackageId = [string]$contract.packageId
      SourceDatabaseName = [string]$contract.sourceDatabaseName; Lineage = $lineage
      Migrations = $migrations.ToArray(); Boundaries = $boundaries.ToArray()
      AdmittedBaselines = [string[]]@(@($contract.admittedBaselines) | Sort-Object { $_ } -Culture ([Globalization.CultureInfo]::InvariantCulture))
      RefusedLineages = $refused.ToArray()
    }

    if ($PSBoundParameters.ContainsKey('MigrationNames')) {
      $ordered = [string[]]@($MigrationNames)
      foreach ($name in $ordered) { assertText $name 'package migration name' }
      [Array]::Sort($ordered, [StringComparer]::Ordinal)
      $versions = [Collections.Generic.List[string]]::new()
      foreach ($name in $ordered) {
        $versionText = migrationVersion $name 'package migration'
        if ($versions.Count -gt 0 -and [string]::CompareOrdinal($versionText, $versions[$versions.Count - 1]) -le 0) {
          throw "Rehearsal boundary contract: package migration versions must be unique and ascending ('$name')."
        }
        $versions.Add($versionText)
      }
      $head = $versions[$versions.Count - 1]
      if ($head -cnotin $boundaryVersions) {
        throw "Rehearsal boundary contract: package head $head is not a contract boundary; selected fixture rehearsal does not support this manifest migration boundary."
      }
      $packageMigrations = @($migrations | Where-Object { [string]::CompareOrdinal($_.Version, $head) -le 0 })
      if (($ordered -join '|') -cne (@($packageMigrations | ForEach-Object { $_.Script }) -join '|')) {
        throw 'Rehearsal boundary contract: package migrations are not exactly the contract boundary migrations (extra, missing, renamed or reordered file).'
      }
      if ($PSBoundParameters.ContainsKey('MigrationsPath')) {
        if (-not (Test-Path -LiteralPath $MigrationsPath -PathType Container)) { throw "Rehearsal boundary contract: package migrations folder not found: '$MigrationsPath'." }
        $folderNames = [string[]]@(Get-ChildItem -LiteralPath $MigrationsPath -File -ErrorAction Stop | ForEach-Object { $_.Name })
        [Array]::Sort($folderNames, [StringComparer]::Ordinal)
        if ((@($folderNames) -join '|') -cne ($ordered -join '|')) {
          throw 'Rehearsal boundary contract: the package migrations folder does not hold exactly the package migration files.'
        }
        foreach ($migration in $packageMigrations) {
          $actualChecksum = Get-FlywayMigrationChecksum -Path ([IO.Path]::Combine($MigrationsPath, $migration.Script))
          if ($actualChecksum -ne $migration.Checksum) {
            throw "Rehearsal boundary contract: package migration '$($migration.Script)' Flyway checksum $actualChecksum does not match the contract pin $($migration.Checksum)."
          }
        }
      }
      $result.MigrationNames = $ordered
      $result.MigrationVersions = $versions.ToArray()
      $result.PackageMigrations = [object[]]$packageMigrations
      $result.TargetVersion = $head
    }
    [PSCustomObject]$result
  }
  end {
    Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Debug -Message "Exiting $fn" -Tag 'Trace'
  }
}
