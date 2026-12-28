#Requires -Modules @{ ModuleName = 'Pester'; ModuleVersion = '6.2.0' }
# Contract-mode rehearsal chain (schemaVersion 2, V6). Offline: every resolver, SQL, copy and Flyway
# boundary is mocked or replaced by a recording double. A synthetic contract (RehearsalContractFixture.ps1)
# exercises every boundary kind (Baseline, Plain, BeforeAfter), the empty baseline and the refused
# lineage independently of the repository's real migrations. One case runs the real committed contract.
BeforeAll {
  $repositoryRoot = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '../../../..'))
  $public = Join-Path $repositoryRoot 'src/ATAP.Utilities.DatabaseManagement.Powershell/public'
  $private = Join-Path $repositoryRoot 'src/ATAP.Utilities.DatabaseManagement.Powershell/private'
  Import-Module PSFramework -ErrorAction Stop
  . (Join-Path $private 'DatabaseSqlConnection.Helpers.ps1')
  . (Join-Path $private 'DatabaseSqlCommand.Helpers.ps1')
  . (Join-Path $private 'Get-FlywayMigrationChecksum.ps1')
  . (Join-Path $private 'Read-RehearsalBoundaryContract.ps1')
  . (Join-Path $PSScriptRoot 'RehearsalContractFixture.ps1')
  foreach ($file in @('Resolve-DatabaseSqlConnection.ps1', 'Invoke-FlywayRehearsal.ps1')) { . (Join-Path $public $file) }
  function Connect-DbaInstance { param($SqlInstance, [switch]$TrustServerCertificate, [switch]$AllowTrustServerCertificate) throw 'Unmocked connection forbidden' }
  function Copy-DbaDatabase { [CmdletBinding(SupportsShouldProcess)] param($Source, $Destination, $Database, $NewName, [switch]$BackupRestore, $SharedPath, [switch]$WithReplace, [switch]$Force, [switch]$EnableException) throw 'Unmocked copy forbidden' }
  # The rehearsal invokes the captured Invoke-Flyway CommandInfo, which a Pester mock does not
  # intercept, so this double records each call and simulates the clone history it would leave.
  function Invoke-Flyway {
    [CmdletBinding(SupportsShouldProcess)]
    param([object]$SqlConnection, $DatabaseName, $ExpectedDatabaseName, $Environment, $FlywayCommand,
      $FlywayBasePath, $FlywaySqlMigrationsPath, $FlywayDataPath, $FlywayTomlPath, $PackageName, $PackageVersion,
      [string[]]$FlywayAdditionalArgs, $FlywayExecutablePath)
    $script:flywayCalls.Add([pscustomobject]@{ Command = $FlywayCommand; Arguments = @($FlywayAdditionalArgs)
        ExpectedDatabaseName = $ExpectedDatabaseName; PackageVersion = $PackageVersion; SqlConnection = $SqlConnection })
    $script:events.Add($FlywayCommand)
    $target = @($FlywayAdditionalArgs | Where-Object { $_ -like '-target=*' })
    if ($FlywayCommand -ceq 'migrate' -and $target.Count -eq 1 -and $script:fault -cne 'MigrateLeavesHistory') {
      $version = $target[0].Substring(8)
      $script:historyCount = @($script:pins | Where-Object { [string]::CompareOrdinal($_.Version, $version) -le 0 }).Count
    }
    if ($script:fault -ceq "SessionChangeOn$FlywayCommand") { $SqlConnection.ClientConnectionId = [guid]::NewGuid() }
    [pscustomobject]@{ Success = ($script:fault -cne "Fail$FlywayCommand") }
  }
  function Set-Baseline([string]$Version) {
    $script:historyCount = if ($Version -ceq 'empty') { 0 } else { @($script:pins | Where-Object { [string]::CompareOrdinal($_.Version, $Version) -le 0 }).Count }
  }
  # Maps the real committed V6 verifier text to its phase tag (session-context key -> contract phaseTag).
  function Get-V6VerifierTag([string]$Text) {
    if ($Text.Contains("SESSION_CONTEXT(N'ATAP.V6Baseline34.ExpectedCatalog')")) { return 'V6B' }
    if ($Text.Contains("SESSION_CONTEXT(N'ATAP.V6Operational37.ExpectedCatalog')")) { return 'V6O37' }
    if ($Text.Contains("SESSION_CONTEXT(N'ATAP.V6ProductCatalog46.ExpectedCatalog')")) { return 'V6PC46' }
    if ($Text.Contains("SESSION_CONTEXT(N'ATAP.V6ProductIssuance47.ExpectedCatalog')")) { return 'V6PI47' }
    if ($Text.Contains("SESSION_CONTEXT(N'ATAP.V6ReleaseSidecar48.ExpectedCatalog')")) { return 'V6RS48' }
    if ($Text.Contains("SESSION_CONTEXT(N'ATAP.V6DeviceClaimRejection49.ExpectedCatalog')")) { return 'V6DR49' }
    if ($Text.Contains("SESSION_CONTEXT(N'ATAP.V6OrganizationCompleteness50.ExpectedCatalog')")) { return 'V6OC50' }
    if ($Text.Contains("SESSION_CONTEXT(N'ATAP.V6OrganizationTierSafeguards51.ExpectedCatalog')")) { return 'V6TS51' }
    if ($Text.Contains("SESSION_CONTEXT(N'ATAP.V6CommanderOwnProfile52.ExpectedCatalog')")) { return 'V6OP52' }
    if ($Text.Contains("SESSION_CONTEXT(N'ATAP.V6ClaimCodeGeneration53.ExpectedCatalog')")) { return 'V6CG53' }
    if ($Text.Contains("SESSION_CONTEXT(N'ATAP.V6ConfirmLicenseMetadata54.ExpectedCatalog')")) { return 'V6CL54' }
    if ($Text.Contains("SESSION_CONTEXT(N'ATAP.V6LicenseAuthority55.ExpectedCatalog')")) { return 'V6LA55' }
    if ($Text.Contains("SESSION_CONTEXT(N'ATAP.V6FirstDeviceLicense56.ExpectedCatalog')")) { return 'V6FL56' }
    if ($Text.Contains("SESSION_CONTEXT(N'ATAP.V6SuspendedAccountRoles57.ExpectedCatalog')")) { return 'V6SA57' }
    if ($Text.Contains("SESSION_CONTEXT(N'ATAP.V6DeveloperHostCheck58.ExpectedCatalog')")) { return 'V6DH58' }
    if ($Text.Contains("SESSION_CONTEXT(N'ATAP.V6RemoveUserDirectory59.ExpectedCatalog')")) { return 'V6RD59' }
    if ($Text.Contains("SESSION_CONTEXT(N'ATAP.V6OrganizationSeed60.ExpectedCatalog')")) { return 'V6OS60' }
    throw 'Unexpected verifier text'
  }
  function Set-PackageNames([string[]]$Names) {
    foreach ($file in @(Get-ChildItem -LiteralPath $script:fixture.MigrationsPath -File)) {
      if ($file.Name -cnotin $Names) { Remove-Item -LiteralPath $file.FullName }
    }
  }
}

Describe 'Invoke-FlywayRehearsal contract chain' -Tag 'Unit', 'RehearsalContract' {
  BeforeEach {
    $script:oldStaging = [Environment]::GetEnvironmentVariable('ATAP_DATABASE_PACKAGE_STAGING_ROOT', 'Process')
    $env:ATAP_DATABASE_PACKAGE_STAGING_ROOT = $TestDrive
    $script:fixture = New-SyntheticRehearsalContract -Root (Join-Path $TestDrive ([guid]::NewGuid().ToString('N')))
    $script:pins = @($script:fixture.Pins)
    $script:events = [Collections.Generic.List[string]]::new()
    $script:flywayCalls = [Collections.Generic.List[object]]::new()
    $script:boundKeys = [Collections.Generic.List[string]]::new()
    $script:fault = ''; $script:present = $false; $script:historyFault = ''; $script:historyAbsent = $false
    $script:master = [pscustomobject]@{ State = 'Open'; DataSource = 'synthetic' }
    $script:master | Add-Member ScriptMethod get_ConnectionString { 'Data Source=synthetic;Initial Catalog=master;Integrated Security=True' }
    $script:master | Add-Member ScriptMethod Close { $script:events.Add('MasterClose') }
    $script:master | Add-Member ScriptMethod Dispose { $script:events.Add('MasterDispose') }
    $script:verifier = [pscustomobject]@{ State = 'Closed'; ClientConnectionId = [guid]::NewGuid() }
    $script:verifier | Add-Member ScriptMethod set_ConnectionString { param($value) }
    $script:verifier | Add-Member ScriptMethod Open { $this.State = 'Open'; $script:events.Add('Open') }
    $script:verifier | Add-Member ScriptMethod Close { $this.State = 'Closed'; $script:events.Add('Close') }
    $script:verifier | Add-Member ScriptMethod Dispose { $script:events.Add('Dispose') }
    $package = $script:fixture.PackagePath
    $script:parameters = @{ Application = 'ATAPUtilities'; BuildId = '1700'; SourceDatabaseName = 'ATAPUtilities'
      ExpectedSourceDatabaseName = 'ATAPUtilities'; FixtureContractPath = $script:fixture.ContractPath
      PackageName = 'ATAPUtilities.Database'; PackageVersion = 'synthetic-param-1700'; FlywayBasePath = $package
      FlywaySqlMigrationsPath = $script:fixture.MigrationsPath; FlywayDataPath = (Join-Path $package 'db/seeds')
      FlywayTomlPath = (Join-Path $package 'flyway.toml'); FlywayAdditionalArgs = @('-defaultSchema=dbo', '-table=flyway_schema_history'); Confirm = $false }
    Set-Baseline '00020'
    Mock Write-PSFMessage {}
    Mock Resolve-DatabaseSqlConnection { [pscustomobject]@{ Connection = $script:master; IsCallerOwned = $true } }
    Mock Connect-DbaInstance { 'synthetic-instance' }
    Mock Copy-DbaDatabase { $script:events.Add('Copy') }
    Mock Invoke-DatabaseSqlNonQuery {
      if ($CommandText -notlike '*SET AUTO_CLOSE OFF;') { $script:events.Add('Drop') }
      0
    }
    Mock New-Object { $script:verifier }
    Mock Invoke-DatabaseSqlScalar { $false }
    Mock New-DatabaseSqlCommand {
      $script:boundKeys.Add([string]$Parameters.ContextKey)
      $command = [pscustomobject]@{ Parameters = @{
          '@ContextKey' = [pscustomobject]@{ SqlDbType = $null; Size = 0 }
          '@ExpectedCatalog' = [pscustomobject]@{ SqlDbType = $null; Size = 0 } } }
      $command | Add-Member ScriptMethod ExecuteNonQuery { 0 }
      $command | Add-Member ScriptMethod Dispose { }
      $command
    }
    Mock Invoke-DatabaseSqlQuery {
      if ($null -ne $Parameters -and $Parameters.ContainsKey('CloneName')) { return [pscustomobject]@{ Absent = [int](-not $script:present) } }
      if ($CommandText.Contains("OBJECT_ID(N'dbo.flyway_schema_history', N'U') IS NULL")) {
        $script:events.Add('History')
        if ($script:historyAbsent) { return @() }
        $rows = @(New-SyntheticHistoryRows -Pins $script:pins -Count $script:historyCount)
        switch ($script:historyFault) {
          'WrongVersion' { $rows[1].version = '00025' }
          'FailedRow' { $rows[-1].success = $false }
          'WrongChecksum' { $rows[0].checksum = $rows[0].checksum + 1 }
          'WrongDescription' { $rows[0].description = 'Other' }
          'BaselineType' { $rows[0].type = 'BASELINE' }
          'NullChecksum' { $rows[0].checksum = [DBNull]::Value }
          'RefusedLineage' { $rows[0].checksum = $script:fixture.LegacyChecksum; $rows[0].description = 'Syn Legacy One'; $rows[0].script = 'V00010__Syn_Legacy_One.sql' }
        }
        return $rows
      }
      $phase = if ($CommandText.StartsWith("DECLARE @VerificationPhase nvarchar(8)=N'Before';")) { 'Before' }
        elseif ($CommandText.StartsWith("DECLARE @VerificationPhase nvarchar(8)=N'After';")) { 'After' }
        else { throw 'Unexpected query' }
      $tag = if ($CommandText.Contains("SESSION_CONTEXT(N'ATAP.SynBase.ExpectedCatalog')")) { 'SB' }
        elseif ($CommandText.Contains("SESSION_CONTEXT(N'ATAP.SynBA.ExpectedCatalog')")) { '40' }
        else { throw 'Unexpected verifier text' }
      $script:events.Add("$phase$tag")
      if ($script:fault -ceq "WrongMarker$phase$tag") { return [pscustomobject]@{ FixturePhase = "$phase" + '999' } }
      [pscustomobject]@{ FixturePhase = "$phase$tag" }
    }
  }
  AfterEach {
    $value = $script:oldStaging
    if ($null -eq $value) { $value = [NullString]::Value }
    [Environment]::SetEnvironmentVariable('ATAP_DATABASE_PACKAGE_STAGING_ROOT', $value, 'Process')
  }

  Context 'admitted baselines' {
    It 'walks Baseline, Plain and BeforeAfter from an empty clone (empty history table)' {
      Set-Baseline 'empty'
      $result = Invoke-FlywayRehearsal @script:parameters
      $result.Success | Should -BeTrue
      $result.FlywayResult.BaselineVersion | Should -BeExactly 'empty'
      $result.FlywayResult.TargetVersion | Should -BeExactly '00040'
      $result.FlywayResult.Lineage | Should -BeExactly 'SynV6'
      ($result.FlywayResult.CompletedPhases -join ',') | Should -BeExactly ('validate,migrateSB,validate,afterSB,' +
        'validate,migrate30,validate,before40,validate,migrate40,validate,after40')
      ($script:events -join '|') | Should -BeExactly ('Copy|Open|History|validate|migrate|validate|AfterSB|History|' +
        'validate|migrate|validate|History|Before40|validate|migrate|validate|After40|History|Close|Dispose|Drop')
      ($script:boundKeys -join '|') | Should -BeExactly 'ATAP.SynBase.ExpectedCatalog|ATAP.SynBA.ExpectedCatalog'
      $script:flywayCalls.Count | Should -Be 9
      $expected = @(
        '-target=00020|-ignoreMigrationPatterns=*:pending', '-target=00020', '-target=00020|-ignoreMigrationPatterns=*:pending',
        '-target=00030|-ignoreMigrationPatterns=*:pending', '-target=00030', '-target=00030|-ignoreMigrationPatterns=*:pending',
        '-target=00040|-ignoreMigrationPatterns=*:pending', '-target=00040', '-target=00040|-ignoreMigrationPatterns=')
      for ($i = 0; $i -lt 9; $i++) {
        ($script:flywayCalls[$i].Arguments -join '|') | Should -BeExactly ('-defaultSchema=dbo|-table=flyway_schema_history|' + $expected[$i])
        $script:flywayCalls[$i].ExpectedDatabaseName | Should -BeExactly 'ATAPUtilities-rehearsal-1700'
        $script:flywayCalls[$i].PackageVersion | Should -BeExactly 'synthetic-param-1700'
        [object]::ReferenceEquals($script:flywayCalls[$i].SqlConnection, $script:verifier) | Should -BeTrue
      }
      Should -Invoke Copy-DbaDatabase -Times 1 -Exactly -ParameterFilter { -not $WithReplace -and -not $Force }
      Should -Invoke Invoke-DatabaseSqlNonQuery -Times 1 -Exactly -ParameterFilter { $CommandText -like '*DROP DATABASE*' }
      Should -Invoke Invoke-DatabaseSqlNonQuery -Times 1 -Exactly -ParameterFilter { $CommandText -like '*SET AUTO_CLOSE OFF;' }
      Should -Invoke Invoke-DatabaseSqlNonQuery -Times 2 -Exactly
    }
    It 'admits an absent history table as the empty baseline' {
      $script:historyAbsent = $true
      Set-PackageNames @('V00010__Syn_One.sql', 'V00020__Syn_Two.sql')
      # After the first (absent) read, the double reports the migrated history.
      $script:readCount = 0
      Mock Invoke-DatabaseSqlQuery -ParameterFilter { $CommandText.Contains("OBJECT_ID(N'dbo.flyway_schema_history', N'U') IS NULL") } {
        $script:readCount++
        $script:events.Add('History')
        if ($script:readCount -eq 1) { return @() }
        @(New-SyntheticHistoryRows -Pins $script:pins -Count $script:historyCount)
      }
      Set-Baseline 'empty'
      $result = Invoke-FlywayRehearsal @script:parameters
      $result.FlywayResult.BaselineVersion | Should -BeExactly 'empty'
      ($result.FlywayResult.CompletedPhases -join ',') | Should -BeExactly 'validate,migrateSB,validate,afterSB'
      ($script:flywayCalls[2].Arguments -join '|') | Should -BeExactly '-defaultSchema=dbo|-table=flyway_schema_history|-target=00020|-ignoreMigrationPatterns='
    }
    It 're-verifies a clone already at the Baseline target with validate only (nothing pending)' {
      Set-PackageNames @('V00010__Syn_One.sql', 'V00020__Syn_Two.sql')
      Set-Baseline '00020'
      $result = Invoke-FlywayRehearsal @script:parameters
      ($result.FlywayResult.CompletedPhases -join ',') | Should -BeExactly 'validate,afterSB'
      $script:flywayCalls.Count | Should -Be 1
      $script:flywayCalls[0].Command | Should -BeExactly 'validate'
      ($script:flywayCalls[0].Arguments -join '|') | Should -BeExactly '-defaultSchema=dbo|-table=flyway_schema_history|-target=00020|-ignoreMigrationPatterns='
      ($script:events -join '|') | Should -BeExactly 'Copy|Open|History|validate|AfterSB|History|Close|Dispose|Drop'
    }
    It 're-verifies the Baseline with pending ignored when later boundaries follow, then walks them' {
      Set-Baseline '00020'
      $result = Invoke-FlywayRehearsal @script:parameters
      ($result.FlywayResult.CompletedPhases -join ',') | Should -BeExactly 'validate,afterSB,validate,migrate30,validate,before40,validate,migrate40,validate,after40'
      ($script:flywayCalls[0].Arguments -join '|') | Should -BeExactly '-defaultSchema=dbo|-table=flyway_schema_history|-target=00020|-ignoreMigrationPatterns=*:pending'
    }
    It 'walks only 00040 from a 00030 clone' {
      Set-Baseline '00030'
      $result = Invoke-FlywayRehearsal @script:parameters
      ($result.FlywayResult.CompletedPhases -join ',') | Should -BeExactly 'before40,validate,migrate40,validate,after40'
      $script:boundKeys -join '|' | Should -BeExactly 'ATAP.SynBA.ExpectedCatalog'
    }
    It 're-verifies only the BeforeAfter boundary from an already-00040 clone' {
      Set-Baseline '00040'
      $result = Invoke-FlywayRehearsal @script:parameters
      ($result.FlywayResult.CompletedPhases -join ',') | Should -BeExactly 'before40,validate,migrate40,validate,after40'
      $script:flywayCalls.Count | Should -Be 3
    }
  }

  Context 'fail-closed history and verifier faults (clone always cleaned)' {
    It 'refuses a clone holding the refused lineage before any Flyway call, naming the full reset' {
      $script:historyFault = 'RefusedLineage'
      { Invoke-FlywayRehearsal @script:parameters } | Should -Throw "*refused lineage 'SynLegacy'*full database reset is required*"
      $script:flywayCalls.Count | Should -Be 0
      ($script:events | Select-Object -Last 3) -join '|' | Should -BeExactly 'Close|Dispose|Drop'
    }
    It 'refuses an unadmitted <Label> before any Flyway call' -ForEach @(
      @{ Label = 'one-row (00010) clone'; Count = 1 }
      @{ Label = 'beyond-head clone'; Count = 5 }
    ) {
      $script:historyCount = $Count
      if ($Count -gt 4) { $script:pins = @($script:pins) + [pscustomobject]@{ Version = '00050'; Script = 'V00050__Syn_Five.sql'; Description = 'Syn Five'; Checksum = 5 } }
      { Invoke-FlywayRehearsal @script:parameters } | Should -Throw '*admitted clone baseline*'
      $script:flywayCalls.Count | Should -Be 0
      ($script:events | Select-Object -Last 3) -join '|' | Should -BeExactly 'Close|Dispose|Drop'
    }
    It 'refuses a <Fault> predecessor history before any Flyway call' -ForEach @(
      @{ Fault = 'WrongVersion' }, @{ Fault = 'FailedRow' }, @{ Fault = 'WrongChecksum' }
      @{ Fault = 'WrongDescription' }, @{ Fault = 'BaselineType' }, @{ Fault = 'NullChecksum' }
    ) {
      $script:historyFault = $Fault
      { Invoke-FlywayRehearsal @script:parameters } | Should -Throw '*exact successful predecessor history*'
      $script:flywayCalls.Count | Should -Be 0
      ($script:events | Select-Object -Last 3) -join '|' | Should -BeExactly 'Close|Dispose|Drop'
    }
    It 'stops at <Fault> without running later boundaries' -ForEach @(
      @{ Fault = 'WrongMarkerAfterSB'; Expect = '*00020 post-state verification failed*'; Baseline = 'empty'; NotSeen = 'Before40' }
      @{ Fault = 'WrongMarkerBefore40'; Expect = '*00040 predecessor verification failed*'; Baseline = '00030'; NotSeen = 'After40' }
      @{ Fault = 'WrongMarkerAfter40'; Expect = '*00040 post-state verification failed*'; Baseline = '00030'; NotSeen = '' }
      @{ Fault = 'Failvalidate'; Expect = '*00020 validate failed*'; Baseline = 'empty'; NotSeen = 'AfterSB' }
      @{ Fault = 'Failmigrate'; Expect = '*00020 migrate failed*'; Baseline = 'empty'; NotSeen = 'AfterSB' }
      @{ Fault = 'MigrateLeavesHistory'; Expect = '*00020 must leave exact successful history through 00020*'; Baseline = 'empty'; NotSeen = 'Before40' }
      @{ Fault = 'SessionChangeOnmigrate'; Expect = '*verifier session changed*'; Baseline = 'empty'; NotSeen = 'AfterSB' }
    ) {
      Set-Baseline $Baseline
      $script:fault = $Fault
      { Invoke-FlywayRehearsal @script:parameters } | Should -Throw $Expect
      ($script:events | Select-Object -Last 3) -join '|' | Should -BeExactly 'Close|Dispose|Drop'
      if ($NotSeen) { $script:events | Should -Not -Contain $NotSeen }
    }
    It 'refuses an existing clone name before copy or drop' {
      $script:present = $true
      { Invoke-FlywayRehearsal @script:parameters } | Should -Throw '*previously absent*'
      Should -Invoke Copy-DbaDatabase -Times 0 -Exactly
      Should -Invoke Invoke-DatabaseSqlNonQuery -Times 0 -Exactly
    }
    It 'retires an owned source connection exactly once when an existing clone is refused' {
      $script:present = $true
      Mock Resolve-DatabaseSqlConnection { [pscustomobject]@{ Connection = $script:master; IsCallerOwned = $false } }
      { Invoke-FlywayRehearsal @script:parameters } | Should -Throw '*previously absent*'
      ($script:events -join '|') | Should -BeExactly 'MasterClose|MasterDispose'
      Should -Invoke Invoke-DatabaseSqlNonQuery -Times 0 -Exactly
      Should -Invoke Copy-DbaDatabase -Times 0 -Exactly
    }
    It 'retires an owned source connection exactly once after a successful chain' {
      Mock Resolve-DatabaseSqlConnection { [pscustomobject]@{ Connection = $script:master; IsCallerOwned = $false } }
      (Invoke-FlywayRehearsal @script:parameters).Success | Should -BeTrue
      @($script:events | Where-Object { $_ -ceq 'MasterClose' }).Count | Should -Be 1
      @($script:events | Where-Object { $_ -ceq 'MasterDispose' }).Count | Should -Be 1
      ($script:events | Select-Object -Last 3) -join '|' | Should -BeExactly 'Drop|MasterClose|MasterDispose'
    }
  }

  Context 'begin-block refusals (before resolver, copy or clone)' {
    It 'refuses <Label>' -ForEach @(
      @{ Label = 'a relative contract path'; Expect = '*absolute package and verifier paths*'; Mutate = { param($p) $p.FixtureContractPath = 'Database/Verify/RehearsalBoundaries.json' } }
      @{ Label = 'a package identity that differs from the contract'; Expect = '*does not match the rehearsal boundary contract*'; Mutate = { param($p) $p.PackageName = 'Other.Database' } }
      @{ Label = 'a source catalog that differs from the contract'; Expect = '*does not match the rehearsal boundary contract*'; Mutate = { param($p) $p.ExpectedSourceDatabaseName = 'Other'; $p.SourceDatabaseName = 'Other' } }
      @{ Label = 'a package head that is not a contract boundary'; Expect = '*does not support this manifest migration boundary*'; Mutate = { param($p) [IO.File]::WriteAllText((Join-Path $p.FlywaySqlMigrationsPath 'V00050__Next.sql'), '') } }
      @{ Label = 'a non-versioned file in the migrations folder'; Expect = '*only versioned migrations*'; Mutate = { param($p) [IO.File]::WriteAllText((Join-Path $p.FlywaySqlMigrationsPath 'R__Repeatable.sql'), '') } }
      @{ Label = 'a missing middle migration'; Expect = '*not exactly the contract boundary migrations*'; Mutate = { param($p) Remove-Item -LiteralPath (Join-Path $p.FlywaySqlMigrationsPath 'V00030__Syn_Three.sql') } }
      @{ Label = 'a migration whose content no longer matches its checksum pin'; Expect = '*Flyway checksum*does not match the contract pin*'; Mutate = { param($p) Add-Content -LiteralPath (Join-Path $p.FlywaySqlMigrationsPath 'V00030__Syn_Three.sql') -Value '-- edited' } }
      @{ Label = 'the pre-V6 schemaVersion 1 contract'; Expect = '*schemaVersion 1 describes the pre-V6 lineage*'; Mutate = { param($p) $p.FixtureContractPath = Join-Path $repositoryRoot 'Database/Verify/Archive/Legacy-0.1.26-Pre-V6/RehearsalBoundaries.v1.json' } }
      @{ Label = 'the retired Login/Decrypt/Organization parameters'; Expect = '*LoginFixturePath*'; Mutate = { param($p) $p.LoginFixturePath = 'D:/x/L.sql' } }
    ) {
      & $Mutate $script:parameters
      { Invoke-FlywayRehearsal @script:parameters } | Should -Throw $Expect
      Should -Invoke Resolve-DatabaseSqlConnection -Times 0 -Exactly
      Should -Invoke Copy-DbaDatabase -Times 0 -Exactly
      $script:flywayCalls.Count | Should -Be 0
    }
  }

  Context 'the real committed V6 contract' {
    It 're-verifies the seven-row V6 baseline, walks the 00037 operational-data boundary, the 00039 to 00045 Plain boundaries, then the 00046, 00047, 00048, 00049, 00050, 00051, 00052, 00053, 00054, 00055, 00056, 00057, 00058, 00059 and 00060 BeforeAfter boundaries (repository migrations)' {
      $real = Join-Path $repositoryRoot 'Database/Verify/RehearsalBoundaries.json'
      $realSql = Join-Path $repositoryRoot 'Database/Flyway/SQL'
      $contract = Read-RehearsalBoundaryContract -Path $real -MigrationNames @(Get-ChildItem -LiteralPath $realSql -File | ForEach-Object Name)
      $script:pins = @($contract.PackageMigrations)
      $script:historyCount = 7
      $script:parameters.FixtureContractPath = $real
      $script:parameters.FlywaySqlMigrationsPath = $realSql
      Mock Invoke-DatabaseSqlQuery -ParameterFilter { $CommandText.StartsWith('DECLARE @VerificationPhase nvarchar(8)=N') } {
        $phase = if ($CommandText.StartsWith("DECLARE @VerificationPhase nvarchar(8)=N'Before';")) { 'Before' } else { 'After' }
        $tag = Get-V6VerifierTag $CommandText
        $script:events.Add("$phase$tag")
        [pscustomobject]@{ FixturePhase = "$phase$tag" }
      }
      $result = Invoke-FlywayRehearsal @script:parameters
      $result.Success | Should -BeTrue
      $result.FlywayResult.Lineage | Should -BeExactly 'V6'
      $result.FlywayResult.BaselineVersion | Should -BeExactly '00034'
      $result.FlywayResult.TargetVersion | Should -BeExactly '00060'
      ($result.FlywayResult.CompletedPhases -join ',') | Should -BeExactly ('validate,afterV6B,beforeV6O37,validate,migrateV6O37,validate,afterV6O37,validate,migrateV6A39,validate,validate,migrateV6R40,validate,validate,migrateV6F41,validate,validate,migrateV6C42,validate,validate,migrateV6M43,validate,validate,migrateV6V44,validate,validate,migrateV6L45,validate,' +
        'beforeV6PC46,validate,migrateV6PC46,validate,afterV6PC46,beforeV6PI47,validate,migrateV6PI47,validate,afterV6PI47,beforeV6RS48,validate,migrateV6RS48,validate,afterV6RS48,beforeV6DR49,validate,migrateV6DR49,validate,afterV6DR49,beforeV6OC50,validate,migrateV6OC50,validate,afterV6OC50,beforeV6TS51,validate,migrateV6TS51,validate,afterV6TS51,beforeV6OP52,validate,migrateV6OP52,validate,afterV6OP52,beforeV6CG53,validate,migrateV6CG53,validate,afterV6CG53,beforeV6CL54,validate,migrateV6CL54,validate,afterV6CL54,beforeV6LA55,validate,migrateV6LA55,validate,afterV6LA55,beforeV6FL56,validate,migrateV6FL56,validate,afterV6FL56,beforeV6SA57,validate,migrateV6SA57,validate,afterV6SA57,beforeV6DH58,validate,migrateV6DH58,validate,afterV6DH58,beforeV6RD59,validate,migrateV6RD59,validate,afterV6RD59,beforeV6OS60,validate,migrateV6OS60,validate,afterV6OS60')
      ($script:flywayCalls.Arguments | ForEach-Object { $_ } | Where-Object { $_ -like '-target=*' }) -join ',' | Should -BeExactly '-target=00034,-target=00037,-target=00037,-target=00037,-target=00039,-target=00039,-target=00039,-target=00040,-target=00040,-target=00040,-target=00041,-target=00041,-target=00041,-target=00042,-target=00042,-target=00042,-target=00043,-target=00043,-target=00043,-target=00044,-target=00044,-target=00044,-target=00045,-target=00045,-target=00045,-target=00046,-target=00046,-target=00046,-target=00047,-target=00047,-target=00047,-target=00048,-target=00048,-target=00048,-target=00049,-target=00049,-target=00049,-target=00050,-target=00050,-target=00050,-target=00051,-target=00051,-target=00051,-target=00052,-target=00052,-target=00052,-target=00053,-target=00053,-target=00053,-target=00054,-target=00054,-target=00054,-target=00055,-target=00055,-target=00055,-target=00056,-target=00056,-target=00056,-target=00057,-target=00057,-target=00057,-target=00058,-target=00058,-target=00058,-target=00059,-target=00059,-target=00059,-target=00060,-target=00060,-target=00060'
      ($script:flywayCalls[0].Arguments -join '|') | Should -BeExactly '-defaultSchema=dbo|-table=flyway_schema_history|-target=00034|-ignoreMigrationPatterns=*:pending'
      # 00045 is no longer the head: its closing validate keeps 00046/00047 pending.
      ($script:flywayCalls[24].Arguments -join '|') | Should -BeExactly '-defaultSchema=dbo|-table=flyway_schema_history|-target=00045|-ignoreMigrationPatterns=*:pending'
      ($script:flywayCalls[-1].Arguments -join '|') | Should -BeExactly '-defaultSchema=dbo|-table=flyway_schema_history|-target=00060|-ignoreMigrationPatterns='
      ($script:boundKeys -join '|') | Should -BeExactly 'ATAP.V6Baseline34.ExpectedCatalog|ATAP.V6Operational37.ExpectedCatalog|ATAP.V6ProductCatalog46.ExpectedCatalog|ATAP.V6ProductIssuance47.ExpectedCatalog|ATAP.V6ReleaseSidecar48.ExpectedCatalog|ATAP.V6DeviceClaimRejection49.ExpectedCatalog|ATAP.V6OrganizationCompleteness50.ExpectedCatalog|ATAP.V6OrganizationTierSafeguards51.ExpectedCatalog|ATAP.V6CommanderOwnProfile52.ExpectedCatalog|ATAP.V6ClaimCodeGeneration53.ExpectedCatalog|ATAP.V6ConfirmLicenseMetadata54.ExpectedCatalog|ATAP.V6LicenseAuthority55.ExpectedCatalog|ATAP.V6FirstDeviceLicense56.ExpectedCatalog|ATAP.V6SuspendedAccountRoles57.ExpectedCatalog|ATAP.V6DeveloperHostCheck58.ExpectedCatalog|ATAP.V6RemoveUserDirectory59.ExpectedCatalog|ATAP.V6OrganizationSeed60.ExpectedCatalog'
    }
    It 're-verifies the 00037 BeforeAfter boundary, walks the 00039 to 00045 Plain boundaries, then the 00046, 00047, 00048, 00049, 00050, 00051, 00052, 00053, 00054, 00055, 00056, 00057, 00058, 00059 and 00060 BeforeAfter boundaries, from a clone already at 00037 (repository migrations)' {
      $real = Join-Path $repositoryRoot 'Database/Verify/RehearsalBoundaries.json'
      $realSql = Join-Path $repositoryRoot 'Database/Flyway/SQL'
      $contract = Read-RehearsalBoundaryContract -Path $real -MigrationNames @(Get-ChildItem -LiteralPath $realSql -File | ForEach-Object Name)
      $script:pins = @($contract.PackageMigrations)
      $script:historyCount = 10
      $script:parameters.FixtureContractPath = $real
      $script:parameters.FlywaySqlMigrationsPath = $realSql
      Mock Invoke-DatabaseSqlQuery -ParameterFilter { $CommandText.StartsWith('DECLARE @VerificationPhase nvarchar(8)=N') } {
        $tag = Get-V6VerifierTag $CommandText
        $tag | Should -BeIn @('V6O37', 'V6PC46', 'V6PI47', 'V6RS48', 'V6DR49', 'V6OC50', 'V6TS51', 'V6OP52', 'V6CG53', 'V6CL54', 'V6LA55', 'V6FL56', 'V6SA57', 'V6DH58', 'V6RD59', 'V6OS60')
        $phase = if ($CommandText.StartsWith("DECLARE @VerificationPhase nvarchar(8)=N'Before';")) { 'Before' } else { 'After' }
        $script:events.Add("$phase$tag")
        [pscustomobject]@{ FixturePhase = "$phase$tag" }
      }
      $result = Invoke-FlywayRehearsal @script:parameters
      $result.FlywayResult.BaselineVersion | Should -BeExactly '00037'
      $result.FlywayResult.TargetVersion | Should -BeExactly '00060'
      ($result.FlywayResult.CompletedPhases -join ',') | Should -BeExactly ('beforeV6O37,validate,migrateV6O37,validate,afterV6O37,validate,migrateV6A39,validate,validate,migrateV6R40,validate,validate,migrateV6F41,validate,validate,migrateV6C42,validate,validate,migrateV6M43,validate,validate,migrateV6V44,validate,validate,migrateV6L45,validate,' +
        'beforeV6PC46,validate,migrateV6PC46,validate,afterV6PC46,beforeV6PI47,validate,migrateV6PI47,validate,afterV6PI47,beforeV6RS48,validate,migrateV6RS48,validate,afterV6RS48,beforeV6DR49,validate,migrateV6DR49,validate,afterV6DR49,beforeV6OC50,validate,migrateV6OC50,validate,afterV6OC50,beforeV6TS51,validate,migrateV6TS51,validate,afterV6TS51,beforeV6OP52,validate,migrateV6OP52,validate,afterV6OP52,beforeV6CG53,validate,migrateV6CG53,validate,afterV6CG53,beforeV6CL54,validate,migrateV6CL54,validate,afterV6CL54,beforeV6LA55,validate,migrateV6LA55,validate,afterV6LA55,beforeV6FL56,validate,migrateV6FL56,validate,afterV6FL56,beforeV6SA57,validate,migrateV6SA57,validate,afterV6SA57,beforeV6DH58,validate,migrateV6DH58,validate,afterV6DH58,beforeV6RD59,validate,migrateV6RD59,validate,afterV6RD59,beforeV6OS60,validate,migrateV6OS60,validate,afterV6OS60')
      $script:flywayCalls.Count | Should -Be 69
      ($script:boundKeys -join '|') | Should -BeExactly 'ATAP.V6Operational37.ExpectedCatalog|ATAP.V6ProductCatalog46.ExpectedCatalog|ATAP.V6ProductIssuance47.ExpectedCatalog|ATAP.V6ReleaseSidecar48.ExpectedCatalog|ATAP.V6DeviceClaimRejection49.ExpectedCatalog|ATAP.V6OrganizationCompleteness50.ExpectedCatalog|ATAP.V6OrganizationTierSafeguards51.ExpectedCatalog|ATAP.V6CommanderOwnProfile52.ExpectedCatalog|ATAP.V6ClaimCodeGeneration53.ExpectedCatalog|ATAP.V6ConfirmLicenseMetadata54.ExpectedCatalog|ATAP.V6LicenseAuthority55.ExpectedCatalog|ATAP.V6FirstDeviceLicense56.ExpectedCatalog|ATAP.V6SuspendedAccountRoles57.ExpectedCatalog|ATAP.V6DeveloperHostCheck58.ExpectedCatalog|ATAP.V6RemoveUserDirectory59.ExpectedCatalog|ATAP.V6OrganizationSeed60.ExpectedCatalog'
    }
    It 'runs the V00045 Plain boundary, then the 00046, 00047, 00048, 00049, 00050, 00051, 00052, 00053, 00054, 00055, 00056, 00057, 00058, 00059 and 00060 BeforeAfter boundaries, when the source is already at V00044' {
      $real = Join-Path $repositoryRoot 'Database/Verify/RehearsalBoundaries.json'
      $realSql = Join-Path $repositoryRoot 'Database/Flyway/SQL'
      $contract = Read-RehearsalBoundaryContract -Path $real -MigrationNames @(Get-ChildItem -LiteralPath $realSql -File | ForEach-Object Name)
      $script:pins = @($contract.PackageMigrations)
      Set-Baseline '00044'
      $script:parameters.FixtureContractPath = $real
      $script:parameters.FlywaySqlMigrationsPath = $realSql
      Mock Invoke-DatabaseSqlQuery -ParameterFilter { $CommandText.StartsWith('DECLARE @VerificationPhase nvarchar(8)=N') } {
        $phase = if ($CommandText.StartsWith("DECLARE @VerificationPhase nvarchar(8)=N'Before';")) { 'Before' } else { 'After' }
        $tag = Get-V6VerifierTag $CommandText
        [pscustomobject]@{ FixturePhase = "$phase$tag" }
      }

      $result = Invoke-FlywayRehearsal @script:parameters

      $result.Success | Should -BeTrue
      $result.FlywayResult.BaselineVersion | Should -BeExactly '00044'
      $result.FlywayResult.TargetVersion | Should -BeExactly '00060'
      ($result.FlywayResult.CompletedPhases -join ',') | Should -BeExactly 'validate,migrateV6L45,validate,beforeV6PC46,validate,migrateV6PC46,validate,afterV6PC46,beforeV6PI47,validate,migrateV6PI47,validate,afterV6PI47,beforeV6RS48,validate,migrateV6RS48,validate,afterV6RS48,beforeV6DR49,validate,migrateV6DR49,validate,afterV6DR49,beforeV6OC50,validate,migrateV6OC50,validate,afterV6OC50,beforeV6TS51,validate,migrateV6TS51,validate,afterV6TS51,beforeV6OP52,validate,migrateV6OP52,validate,afterV6OP52,beforeV6CG53,validate,migrateV6CG53,validate,afterV6CG53,beforeV6CL54,validate,migrateV6CL54,validate,afterV6CL54,beforeV6LA55,validate,migrateV6LA55,validate,afterV6LA55,beforeV6FL56,validate,migrateV6FL56,validate,afterV6FL56,beforeV6SA57,validate,migrateV6SA57,validate,afterV6SA57,beforeV6DH58,validate,migrateV6DH58,validate,afterV6DH58,beforeV6RD59,validate,migrateV6RD59,validate,afterV6RD59,beforeV6OS60,validate,migrateV6OS60,validate,afterV6OS60'
    }
    It 'upgrades a V00045 clone through the 00046, 00047, 00048, 00049, 00050, 00051, 00052, 00053, 00054, 00055, 00056, 00057, 00058, 00059 and 00060 BeforeAfter boundaries' {
      $real = Join-Path $repositoryRoot 'Database/Verify/RehearsalBoundaries.json'
      $realSql = Join-Path $repositoryRoot 'Database/Flyway/SQL'
      $contract = Read-RehearsalBoundaryContract -Path $real -MigrationNames @(Get-ChildItem -LiteralPath $realSql -File | ForEach-Object Name)
      $script:pins = @($contract.PackageMigrations)
      Set-Baseline '00045'
      $script:parameters.FixtureContractPath = $real
      $script:parameters.FlywaySqlMigrationsPath = $realSql
      Mock Invoke-DatabaseSqlQuery -ParameterFilter { $CommandText.StartsWith('DECLARE @VerificationPhase nvarchar(8)=N') } {
        $phase = if ($CommandText.StartsWith("DECLARE @VerificationPhase nvarchar(8)=N'Before';")) { 'Before' } else { 'After' }
        $tag = Get-V6VerifierTag $CommandText
        [pscustomobject]@{ FixturePhase = "$phase$tag" }
      }

      $result = Invoke-FlywayRehearsal @script:parameters

      $result.Success | Should -BeTrue
      $result.FlywayResult.BaselineVersion | Should -BeExactly '00045'
      $result.FlywayResult.TargetVersion | Should -BeExactly '00060'
      ($result.FlywayResult.CompletedPhases -join ',') | Should -BeExactly 'beforeV6PC46,validate,migrateV6PC46,validate,afterV6PC46,beforeV6PI47,validate,migrateV6PI47,validate,afterV6PI47,beforeV6RS48,validate,migrateV6RS48,validate,afterV6RS48,beforeV6DR49,validate,migrateV6DR49,validate,afterV6DR49,beforeV6OC50,validate,migrateV6OC50,validate,afterV6OC50,beforeV6TS51,validate,migrateV6TS51,validate,afterV6TS51,beforeV6OP52,validate,migrateV6OP52,validate,afterV6OP52,beforeV6CG53,validate,migrateV6CG53,validate,afterV6CG53,beforeV6CL54,validate,migrateV6CL54,validate,afterV6CL54,beforeV6LA55,validate,migrateV6LA55,validate,afterV6LA55,beforeV6FL56,validate,migrateV6FL56,validate,afterV6FL56,beforeV6SA57,validate,migrateV6SA57,validate,afterV6SA57,beforeV6DH58,validate,migrateV6DH58,validate,afterV6DH58,beforeV6RD59,validate,migrateV6RD59,validate,afterV6RD59,beforeV6OS60,validate,migrateV6OS60,validate,afterV6OS60'
      ($script:flywayCalls.Arguments | ForEach-Object { $_ } | Where-Object { $_ -like '-target=*' }) -join ',' | Should -BeExactly '-target=00046,-target=00046,-target=00046,-target=00047,-target=00047,-target=00047,-target=00048,-target=00048,-target=00048,-target=00049,-target=00049,-target=00049,-target=00050,-target=00050,-target=00050,-target=00051,-target=00051,-target=00051,-target=00052,-target=00052,-target=00052,-target=00053,-target=00053,-target=00053,-target=00054,-target=00054,-target=00054,-target=00055,-target=00055,-target=00055,-target=00056,-target=00056,-target=00056,-target=00057,-target=00057,-target=00057,-target=00058,-target=00058,-target=00058,-target=00059,-target=00059,-target=00059,-target=00060,-target=00060,-target=00060'
      ($script:flywayCalls[2].Arguments -join '|') | Should -BeExactly '-defaultSchema=dbo|-table=flyway_schema_history|-target=00046|-ignoreMigrationPatterns=*:pending'
      ($script:flywayCalls[-1].Arguments -join '|') | Should -BeExactly '-defaultSchema=dbo|-table=flyway_schema_history|-target=00060|-ignoreMigrationPatterns='
      ($script:boundKeys -join '|') | Should -BeExactly 'ATAP.V6ProductCatalog46.ExpectedCatalog|ATAP.V6ProductIssuance47.ExpectedCatalog|ATAP.V6ReleaseSidecar48.ExpectedCatalog|ATAP.V6DeviceClaimRejection49.ExpectedCatalog|ATAP.V6OrganizationCompleteness50.ExpectedCatalog|ATAP.V6OrganizationTierSafeguards51.ExpectedCatalog|ATAP.V6CommanderOwnProfile52.ExpectedCatalog|ATAP.V6ClaimCodeGeneration53.ExpectedCatalog|ATAP.V6ConfirmLicenseMetadata54.ExpectedCatalog|ATAP.V6LicenseAuthority55.ExpectedCatalog|ATAP.V6FirstDeviceLicense56.ExpectedCatalog|ATAP.V6SuspendedAccountRoles57.ExpectedCatalog|ATAP.V6DeveloperHostCheck58.ExpectedCatalog|ATAP.V6RemoveUserDirectory59.ExpectedCatalog|ATAP.V6OrganizationSeed60.ExpectedCatalog'
    }
    It 're-verifies the 00047 BeforeAfter boundary, then applies 00048 to 00060, from a clone already at V00047' {
      $real = Join-Path $repositoryRoot 'Database/Verify/RehearsalBoundaries.json'
      $realSql = Join-Path $repositoryRoot 'Database/Flyway/SQL'
      $contract = Read-RehearsalBoundaryContract -Path $real -MigrationNames @(Get-ChildItem -LiteralPath $realSql -File | ForEach-Object Name)
      $script:pins = @($contract.PackageMigrations)
      Set-Baseline '00047'
      $script:parameters.FixtureContractPath = $real
      $script:parameters.FlywaySqlMigrationsPath = $realSql
      Mock Invoke-DatabaseSqlQuery -ParameterFilter { $CommandText.StartsWith('DECLARE @VerificationPhase nvarchar(8)=N') } {
        $phase = if ($CommandText.StartsWith("DECLARE @VerificationPhase nvarchar(8)=N'Before';")) { 'Before' } else { 'After' }
        $tag = Get-V6VerifierTag $CommandText
        $tag | Should -BeIn @('V6PI47', 'V6RS48', 'V6DR49', 'V6OC50', 'V6TS51', 'V6OP52', 'V6CG53', 'V6CL54', 'V6LA55', 'V6FL56', 'V6SA57', 'V6DH58', 'V6RD59', 'V6OS60')
        [pscustomobject]@{ FixturePhase = "$phase$tag" }
      }

      $result = Invoke-FlywayRehearsal @script:parameters

      $result.Success | Should -BeTrue
      $result.FlywayResult.BaselineVersion | Should -BeExactly '00047'
      $result.FlywayResult.TargetVersion | Should -BeExactly '00060'
      ($result.FlywayResult.CompletedPhases -join ',') | Should -BeExactly 'beforeV6PI47,validate,migrateV6PI47,validate,afterV6PI47,beforeV6RS48,validate,migrateV6RS48,validate,afterV6RS48,beforeV6DR49,validate,migrateV6DR49,validate,afterV6DR49,beforeV6OC50,validate,migrateV6OC50,validate,afterV6OC50,beforeV6TS51,validate,migrateV6TS51,validate,afterV6TS51,beforeV6OP52,validate,migrateV6OP52,validate,afterV6OP52,beforeV6CG53,validate,migrateV6CG53,validate,afterV6CG53,beforeV6CL54,validate,migrateV6CL54,validate,afterV6CL54,beforeV6LA55,validate,migrateV6LA55,validate,afterV6LA55,beforeV6FL56,validate,migrateV6FL56,validate,afterV6FL56,beforeV6SA57,validate,migrateV6SA57,validate,afterV6SA57,beforeV6DH58,validate,migrateV6DH58,validate,afterV6DH58,beforeV6RD59,validate,migrateV6RD59,validate,afterV6RD59,beforeV6OS60,validate,migrateV6OS60,validate,afterV6OS60'
      $script:historyCount | Should -Be 33
      ($script:flywayCalls[-1].Arguments -join '|') | Should -BeExactly '-defaultSchema=dbo|-table=flyway_schema_history|-target=00060|-ignoreMigrationPatterns='
    }
    It 're-verifies the 00055 BeforeAfter boundary, then applies 00056, 00057, 00058, 00059 and 00060, from a clone already at V00055' {
      $real = Join-Path $repositoryRoot 'Database/Verify/RehearsalBoundaries.json'
      $realSql = Join-Path $repositoryRoot 'Database/Flyway/SQL'
      $contract = Read-RehearsalBoundaryContract -Path $real -MigrationNames @(Get-ChildItem -LiteralPath $realSql -File | ForEach-Object Name)
      $script:pins = @($contract.PackageMigrations)
      Set-Baseline '00055'
      $script:parameters.FixtureContractPath = $real
      $script:parameters.FlywaySqlMigrationsPath = $realSql
      Mock Invoke-DatabaseSqlQuery -ParameterFilter { $CommandText.StartsWith('DECLARE @VerificationPhase nvarchar(8)=N') } {
        $phase = if ($CommandText.StartsWith("DECLARE @VerificationPhase nvarchar(8)=N'Before';")) { 'Before' } else { 'After' }
        $tag = Get-V6VerifierTag $CommandText
        $tag | Should -BeIn @('V6LA55', 'V6FL56', 'V6SA57', 'V6DH58', 'V6RD59', 'V6OS60')
        [pscustomobject]@{ FixturePhase = "$phase$tag" }
      }

      $result = Invoke-FlywayRehearsal @script:parameters

      $result.Success | Should -BeTrue
      $result.FlywayResult.BaselineVersion | Should -BeExactly '00055'
      $result.FlywayResult.TargetVersion | Should -BeExactly '00060'
      ($result.FlywayResult.CompletedPhases -join ',') | Should -BeExactly 'beforeV6LA55,validate,migrateV6LA55,validate,afterV6LA55,beforeV6FL56,validate,migrateV6FL56,validate,afterV6FL56,beforeV6SA57,validate,migrateV6SA57,validate,afterV6SA57,beforeV6DH58,validate,migrateV6DH58,validate,afterV6DH58,beforeV6RD59,validate,migrateV6RD59,validate,afterV6RD59,beforeV6OS60,validate,migrateV6OS60,validate,afterV6OS60'
      $script:historyCount | Should -Be 33
      ($script:flywayCalls[-1].Arguments -join '|') | Should -BeExactly '-defaultSchema=dbo|-table=flyway_schema_history|-target=00060|-ignoreMigrationPatterns='
    }
    It 're-verifies the 00056 BeforeAfter boundary, then applies 00057, 00058, 00059 and 00060, from a clone already at V00056' {
      $real = Join-Path $repositoryRoot 'Database/Verify/RehearsalBoundaries.json'
      $realSql = Join-Path $repositoryRoot 'Database/Flyway/SQL'
      $contract = Read-RehearsalBoundaryContract -Path $real -MigrationNames @(Get-ChildItem -LiteralPath $realSql -File | ForEach-Object Name)
      $script:pins = @($contract.PackageMigrations)
      Set-Baseline '00056'
      $script:parameters.FixtureContractPath = $real
      $script:parameters.FlywaySqlMigrationsPath = $realSql
      Mock Invoke-DatabaseSqlQuery -ParameterFilter { $CommandText.StartsWith('DECLARE @VerificationPhase nvarchar(8)=N') } {
        $phase = if ($CommandText.StartsWith("DECLARE @VerificationPhase nvarchar(8)=N'Before';")) { 'Before' } else { 'After' }
        $tag = Get-V6VerifierTag $CommandText
        $tag | Should -BeIn @('V6FL56', 'V6SA57', 'V6DH58', 'V6RD59', 'V6OS60')
        [pscustomobject]@{ FixturePhase = "$phase$tag" }
      }

      $result = Invoke-FlywayRehearsal @script:parameters

      $result.Success | Should -BeTrue
      $result.FlywayResult.BaselineVersion | Should -BeExactly '00056'
      $result.FlywayResult.TargetVersion | Should -BeExactly '00060'
      ($result.FlywayResult.CompletedPhases -join ',') | Should -BeExactly 'beforeV6FL56,validate,migrateV6FL56,validate,afterV6FL56,beforeV6SA57,validate,migrateV6SA57,validate,afterV6SA57,beforeV6DH58,validate,migrateV6DH58,validate,afterV6DH58,beforeV6RD59,validate,migrateV6RD59,validate,afterV6RD59,beforeV6OS60,validate,migrateV6OS60,validate,afterV6OS60'
      $script:historyCount | Should -Be 33
      ($script:flywayCalls[-1].Arguments -join '|') | Should -BeExactly '-defaultSchema=dbo|-table=flyway_schema_history|-target=00060|-ignoreMigrationPatterns='
    }
    It 're-verifies the 00057 BeforeAfter boundary, then applies 00058, 00059 and 00060, from a clone already at V00057' {
      $real = Join-Path $repositoryRoot 'Database/Verify/RehearsalBoundaries.json'
      $realSql = Join-Path $repositoryRoot 'Database/Flyway/SQL'
      $contract = Read-RehearsalBoundaryContract -Path $real -MigrationNames @(Get-ChildItem -LiteralPath $realSql -File | ForEach-Object Name)
      $script:pins = @($contract.PackageMigrations)
      Set-Baseline '00057'
      $script:parameters.FixtureContractPath = $real
      $script:parameters.FlywaySqlMigrationsPath = $realSql
      Mock Invoke-DatabaseSqlQuery -ParameterFilter { $CommandText.StartsWith('DECLARE @VerificationPhase nvarchar(8)=N') } {
        $phase = if ($CommandText.StartsWith("DECLARE @VerificationPhase nvarchar(8)=N'Before';")) { 'Before' } else { 'After' }
        $tag = Get-V6VerifierTag $CommandText
        $tag | Should -BeIn @('V6SA57', 'V6DH58', 'V6RD59', 'V6OS60')
        [pscustomobject]@{ FixturePhase = "$phase$tag" }
      }

      $result = Invoke-FlywayRehearsal @script:parameters

      $result.Success | Should -BeTrue
      $result.FlywayResult.BaselineVersion | Should -BeExactly '00057'
      $result.FlywayResult.TargetVersion | Should -BeExactly '00060'
      ($result.FlywayResult.CompletedPhases -join ',') | Should -BeExactly 'beforeV6SA57,validate,migrateV6SA57,validate,afterV6SA57,beforeV6DH58,validate,migrateV6DH58,validate,afterV6DH58,beforeV6RD59,validate,migrateV6RD59,validate,afterV6RD59,beforeV6OS60,validate,migrateV6OS60,validate,afterV6OS60'
      $script:historyCount | Should -Be 33
      ($script:flywayCalls[-1].Arguments -join '|') | Should -BeExactly '-defaultSchema=dbo|-table=flyway_schema_history|-target=00060|-ignoreMigrationPatterns='
    }
    It 'refuses a pre-V6 tier clone (legacy V00010 checksum) before any Flyway call' {
      $real = Join-Path $repositoryRoot 'Database/Verify/RehearsalBoundaries.json'
      $script:parameters.FixtureContractPath = $real
      $script:parameters.FlywaySqlMigrationsPath = Join-Path $repositoryRoot 'Database/Flyway/SQL'
      Mock Invoke-DatabaseSqlQuery -ParameterFilter { $CommandText.Contains("OBJECT_ID(N'dbo.flyway_schema_history', N'U') IS NULL") } {
        @([pscustomobject]@{ version = '00010'; description = 'Create ATAPUtilities Initial Schema And Seed'; type = 'SQL'
            script = 'V00010__Create_ATAPUtilities_Initial_Schema_And_Seed.sql'; checksum = 1708932941; success = $true })
      }
      { Invoke-FlywayRehearsal @script:parameters } | Should -Throw "*refused lineage 'ATAPUtilities-Legacy-0.1.26-Pre-V6'*full database reset is required*"
      $script:flywayCalls.Count | Should -Be 0
    }
  }
}
