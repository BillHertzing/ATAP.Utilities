#Requires -Version 7.0
# Unit tests for the private rehearsal boundary contract loader (schemaVersion 2, V6).
BeforeAll {
  $script:moduleRoot = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
  $script:repoRoot = [IO.Path]::GetFullPath((Join-Path $script:moduleRoot '../..'))
  . (Join-Path $script:moduleRoot 'private/Get-FlywayMigrationChecksum.ps1')
  . (Join-Path $script:moduleRoot 'private/Read-RehearsalBoundaryContract.ps1')
  . (Join-Path $PSScriptRoot 'RehearsalContractFixture.ps1')
  $script:realContract = Join-Path $script:repoRoot 'Database/Verify/RehearsalBoundaries.json'
  $script:realSql = Join-Path $script:repoRoot 'Database/Flyway/SQL'
  $script:realNames = @(Get-ChildItem -LiteralPath $script:realSql -Filter 'V*.sql' -File | ForEach-Object Name)
  $script:v1Contract = Join-Path $script:repoRoot 'Database/Verify/Archive/Legacy-0.1.26-Pre-V6/RehearsalBoundaries.v1.json'
  function New-Fixture([scriptblock]$Mutate) {
    New-SyntheticRehearsalContract -Root (Join-Path $TestDrive ([guid]::NewGuid().ToString('N'))) -MutateContract $Mutate
  }
}

Describe 'Read-RehearsalBoundaryContract' -Tag 'Unit' {
  BeforeEach { Mock Write-PSFMessage {} }

  Context 'the committed contract' {
    It 'is the V6 schemaVersion 2 contract and admits the V00057 package, ends on the V00060 head and pins each V6 boundary' {
      $result = Read-RehearsalBoundaryContract -Path $script:realContract -MigrationNames $script:realNames -MigrationsPath $script:realSql
      $result.PackageId | Should -BeExactly 'ATAPUtilities.Database'
      $result.SourceDatabaseName | Should -BeExactly 'ATAPUtilities'
      $result.Lineage.Name | Should -BeExactly 'V6'
      $result.Lineage.AdmitEmptyDatabase | Should -BeTrue
      $result.TargetVersion | Should -BeExactly '00060'
      ($result.Boundaries.Version -join ',') | Should -BeExactly '00034,00037,00039,00040,00041,00042,00043,00044,00045,00046,00047,00048,00049,00050,00051,00052,00053,00054,00055,00056,00057,00058,00059,00060'
      $result.Boundaries[0].Kind | Should -BeExactly 'Baseline'
      $result.Boundaries[0].NewMigrations.Count | Should -Be 7
      $result.Boundaries[1].Kind | Should -BeExactly 'BeforeAfter'
      $result.Boundaries[1].NewMigrations.Count | Should -Be 3
      ($result.AdmittedBaselines -join ',') | Should -BeExactly '00034,00037,00040,00041,00042,00043,00044,00045,00047,00048,00049,00051,00052,00053,00054,00055,00056,00057,empty'
      foreach ($verifier in @($result.Boundaries.Verifiers)) {
        (Get-FileHash -LiteralPath $verifier.Path -Algorithm SHA256).Hash | Should -BeExactly $verifier.Sha256
        $verifier.Path | Should -BeLike ([IO.Path]::GetFullPath((Join-Path $script:repoRoot 'Database/Verify')) + '*')
      }
    }
    It 'pins every repository migration, in order, with its computed Flyway checksum (no unpinned migration)' {
      $result = Read-RehearsalBoundaryContract -Path $script:realContract
      $sorted = [string[]]@($script:realNames); [Array]::Sort($sorted, [StringComparer]::Ordinal)
      ($result.Migrations.Script -join '|') | Should -BeExactly ($sorted -join '|')
      foreach ($migration in $result.Migrations) {
        Get-FlywayMigrationChecksum -Path ([IO.Path]::GetFullPath((Join-Path $script:realSql $migration.Script))) | Should -Be $migration.Checksum
      }
    }
    It 'pins the V6 rebaseline checksums proven by the draft 12 empty-database test (2026-12-01)' {
      $expected = @{ '00010' = 1773073811; '00020' = 1668672970; '00030' = -348804069; '00031' = -1223118622
        '00032' = 1478705407; '00033' = -707619085; '00034' = 1271854570 }
      $result = Read-RehearsalBoundaryContract -Path $script:realContract
      $baseline = @($result.Migrations | Where-Object { $expected.ContainsKey($_.Version) })
      $baseline.Count | Should -Be 7
      foreach ($migration in $baseline) { $migration.Checksum | Should -Be $expected[$migration.Version] }
    }
    It 'pins the V00035-V00037 checksums proven by the draft 12 empty-database test (2026-12-01)' {
      $expected = [ordered]@{ '00035' = 2066613905; '00036' = 393683781; '00037' = -1947173913 }
      $result = Read-RehearsalBoundaryContract -Path $script:realContract
      $operational = @($result.Migrations | Where-Object { $expected.Contains($_.Version) })
      ($operational.Version -join ',') | Should -BeExactly '00035,00036,00037'
      foreach ($migration in $operational) { $migration.Checksum | Should -Be $expected[$migration.Version] }
    }
    It 'refuses the pre-V6 lineage by the archived V00010 and V00030 checksums' {
      $result = Read-RehearsalBoundaryContract -Path $script:realContract
      $result.RefusedLineages.Count | Should -Be 2
      $result.RefusedLineages[0].Name | Should -BeExactly 'ATAPUtilities-Legacy-0.1.26-Pre-V6'
      (($result.RefusedLineages[0].Fingerprints | ForEach-Object { "$($_.Version)=$($_.Checksum)" }) -join ',') | Should -BeExactly '00010=1708932941,00030=-2126084359'
    }
    It 'refuses the pre-rebaseline 0.1.30 lineage by its archived V00031 and V00035 checksums' {
      $result = Read-RehearsalBoundaryContract -Path $script:realContract
      $result.RefusedLineages[1].Name | Should -BeExactly 'ATAPUtilities-V6-Pre-Rebaseline-0.1.30'
      (($result.RefusedLineages[1].Fingerprints | ForEach-Object { "$($_.Version)=$($_.Checksum)" }) -join ',') | Should -BeExactly '00031=-1902623865,00035=532952976'
    }
    It 'pins V00038 through V00060 and retains the V00045 Plain boundary before the catalog verifiers' {
      $result = Read-RehearsalBoundaryContract -Path $script:realContract
      ($result.Migrations | Where-Object Version -eq '00038').Checksum | Should -Be 1391833724
      ($result.Migrations | Where-Object Version -eq '00039').Checksum | Should -Be 1752665001
      ($result.Migrations | Where-Object Version -eq '00040').Checksum | Should -Be -2109531708
      ($result.Migrations | Where-Object Version -eq '00041').Checksum | Should -Be 1792907788
      ($result.Migrations | Where-Object Version -eq '00042').Checksum | Should -Be 304069067
      ($result.Migrations | Where-Object Version -eq '00043').Checksum | Should -Be 717425336
      ($result.Migrations | Where-Object Version -eq '00044').Checksum | Should -Be 1205587842
      ($result.Migrations | Where-Object Version -eq '00045').Checksum | Should -Be -1268629578
      ($result.Migrations | Where-Object Version -eq '00046').Checksum | Should -Be -581271841
      ($result.Migrations | Where-Object Version -eq '00047').Checksum | Should -Be 1001319086
      ($result.Migrations | Where-Object Version -eq '00048').Checksum | Should -Be -828844519
      ($result.Migrations | Where-Object Version -eq '00049').Checksum | Should -Be -470680439
      ($result.Migrations | Where-Object Version -eq '00050').Checksum | Should -Be -542092628
      ($result.Migrations | Where-Object Version -eq '00051').Checksum | Should -Be 1765097088
      ($result.Migrations | Where-Object Version -eq '00052').Checksum | Should -Be 1552634609
      ($result.Migrations | Where-Object Version -eq '00053').Checksum | Should -Be -428628516
      ($result.Migrations | Where-Object Version -eq '00054').Checksum | Should -Be 1198266095
      ($result.Migrations | Where-Object Version -eq '00055').Checksum | Should -Be -1094406424
      ($result.Migrations | Where-Object Version -eq '00056').Checksum | Should -Be -1385022227
      ($result.Migrations | Where-Object Version -eq '00057').Checksum | Should -Be -1219236494
      ($result.Migrations | Where-Object Version -eq '00058').Checksum | Should -Be 1612347141
      ($result.Migrations | Where-Object Version -eq '00059').Checksum | Should -Be -604757730
      ($result.Migrations | Where-Object Version -eq '00060').Checksum | Should -Be -1020958465
      ($result.Boundaries | Where-Object Version -eq '00045').Kind | Should -BeExactly 'Plain'
      $result.Boundaries[-1].Version | Should -BeExactly '00060'
      $result.Boundaries[-1].Kind | Should -BeExactly 'BeforeAfter'
    }
    It 'binds the V6 baseline verifier to its session key, After marker and the pinned history' {
      $result = Read-RehearsalBoundaryContract -Path $script:realContract
      $boundary = $result.Boundaries[0]
      $boundary.SessionContextKey | Should -BeExactly 'ATAP.V6Baseline34.ExpectedCatalog'
      $boundary.Verifiers[0].Role | Should -BeExactly 'After'
      $boundary.Verifiers[0].Text | Should -Match ([regex]::Escape("SESSION_CONTEXT(N'$($boundary.SessionContextKey)')"))
      $boundary.Verifiers[0].Text | Should -Match ([regex]::Escape("N'After$($boundary.PhaseTag)' AS FixturePhase"))
      foreach ($migration in @($result.Migrations | Where-Object { [string]::CompareOrdinal($_.Version, '00034') -le 0 })) {
        $boundary.Verifiers[0].Text | Should -Match ([regex]::Escape("(N'$($migration.Version)',N'$($migration.Script)',$($migration.Checksum))"))
      }
    }
    It 'binds the V6 operational-data verifier to its session key, Before and After markers and the full pinned history' {
      $result = Read-RehearsalBoundaryContract -Path $script:realContract
      $boundary = $result.Boundaries[1]
      $boundary.Version | Should -BeExactly '00037'
      $boundary.PhaseTag | Should -BeExactly 'V6O37'
      $boundary.SessionContextKey | Should -BeExactly 'ATAP.V6Operational37.ExpectedCatalog'
      $boundary.Verifiers.Count | Should -Be 1
      $boundary.Verifiers[0].Role | Should -BeExactly 'BeforeAfter'
      $boundary.Verifiers[0].Text | Should -Match ([regex]::Escape("SESSION_CONTEXT(N'$($boundary.SessionContextKey)')"))
      $boundary.Verifiers[0].Text | Should -Match ([regex]::Escape("N'Before$($boundary.PhaseTag)'"))
      $boundary.Verifiers[0].Text | Should -Match ([regex]::Escape("N'After$($boundary.PhaseTag)'"))
      $boundary.Verifiers[0].Text | Should -Not -Match '@@CHECKSUM_V\d{5}@@'
      foreach ($migration in @($result.Migrations | Where-Object { [string]::CompareOrdinal($_.Version, $boundary.Version) -le 0 })) {
        $boundary.Verifiers[0].Text | Should -Match ([regex]::Escape("(N'$($migration.Version)',N'$($migration.Script)',$($migration.Checksum))"))
      }
    }
    It 'refuses the archived pre-V6 schemaVersion 1 contract' {
      { Read-RehearsalBoundaryContract -Path $script:v1Contract } | Should -Throw '*schemaVersion 1 describes the pre-V6 lineage*'
    }
  }

  Context 'strict mode (BuildMaster runs the stage under Set-StrictMode -Version Latest)' {
    It 'reads the committed contract under strict mode' {
      Set-StrictMode -Version Latest
      (Read-RehearsalBoundaryContract -Path $script:realContract -MigrationNames $script:realNames -MigrationsPath $script:realSql).TargetVersion | Should -BeExactly '00060'
    }
    It 'reads a synthetic contract with a verifier-less Plain boundary under strict mode' {
      Set-StrictMode -Version Latest
      $fixture = New-Fixture
      $result = Read-RehearsalBoundaryContract -Path $fixture.ContractPath -MigrationNames $fixture.Names -MigrationsPath $fixture.MigrationsPath
      $result.TargetVersion | Should -BeExactly '00040'
      @($result.Boundaries[1].Verifiers).Count | Should -Be 0
    }
  }

  Context 'synthetic contract structure' {
    It 'accepts a valid synthetic contract, derives boundary migrations and defaults phaseTag to the integer version' {
      $fixture = New-Fixture { param($c) $c.boundaries[2].Remove('phaseTag') }
      $result = Read-RehearsalBoundaryContract -Path $fixture.ContractPath -MigrationNames $fixture.Names -MigrationsPath $fixture.MigrationsPath
      $result.TargetVersion | Should -BeExactly '00040'
      ($result.Boundaries[0].NewMigrations -join ',') | Should -BeExactly 'V00010__Syn_One.sql,V00020__Syn_Two.sql'
      ($result.Boundaries[1].NewMigrations -join ',') | Should -BeExactly 'V00030__Syn_Three.sql'
      $result.Boundaries[2].PhaseTag | Should -BeExactly '40'
      $result.Boundaries[1].PhaseTag | Should -BeExactly '30'
    }
    It 'refuses a relative or padded path' {
      { Read-RehearsalBoundaryContract -Path 'Database/Verify/RehearsalBoundaries.json' } | Should -Throw '*absolute and trim-exact*'
      { Read-RehearsalBoundaryContract -Path ($script:realContract + ' ') } | Should -Throw '*absolute and trim-exact*'
    }
    It 'refuses a missing contract' {
      { Read-RehearsalBoundaryContract -Path (Join-Path $TestDrive 'absent.json') } | Should -Throw '*not found*'
    }
    It 'refuses invalid JSON' {
      $path = Join-Path $TestDrive 'bad.json'; [IO.File]::WriteAllText($path, '{ not json')
      { Read-RehearsalBoundaryContract -Path $path } | Should -Throw '*not valid JSON*'
    }
    It 'refuses <Label>' -ForEach @(
      @{ Label = 'an unknown root property'; Expect = '*unknown property*'; Mutate = { param($c) $c.extra = 1 } }
      @{ Label = 'schemaVersion 1'; Expect = '*schemaVersion 1 describes the pre-V6 lineage*'; Mutate = { param($c) $c.schemaVersion = 1 } }
      @{ Label = 'schemaVersion 3'; Expect = '*schemaVersion must be the integer 2*'; Mutate = { param($c) $c.schemaVersion = 3 } }
      @{ Label = 'a string schemaVersion'; Expect = '*schemaVersion*'; Mutate = { param($c) $c.schemaVersion = '2' } }
      @{ Label = 'a v1 floor property'; Expect = '*unknown property*'; Mutate = { param($c) $c.floor = @{ version = '00010'; migrationCount = 1 } } }
      @{ Label = 'a blank packageId'; Expect = '*packageId*'; Mutate = { param($c) $c.packageId = ' ' } }
      @{ Label = 'an unsafe source catalog'; Expect = '*sourceDatabaseName*'; Mutate = { param($c) $c.sourceDatabaseName = 'A;B' } }
      @{ Label = 'a missing lineage'; Expect = "*missing 'lineage'*"; Mutate = { param($c) $c.Remove('lineage') } }
      @{ Label = 'a malformed lineage commit'; Expect = '*baselineCommit*'; Mutate = { param($c) $c.lineage.baselineCommit = '218fd4c2d' } }
      @{ Label = 'a string admitEmptyDatabase'; Expect = '*admitEmptyDatabase must be a boolean*'; Mutate = { param($c) $c.lineage.admitEmptyDatabase = 'true' } }
      @{ Label = 'unsorted migrations'; Expect = '*migrations*strictly ascending*'; Mutate = { param($c) $c.migrations = @($c.migrations[1], $c.migrations[0]) + @($c.migrations[2..3]) } }
      @{ Label = 'a script of another version'; Expect = '*script must be V00030__*'; Mutate = { param($c) $c.migrations[2].script = 'V00031__Syn_Three.sql' } }
      @{ Label = 'a description that is not the Flyway description'; Expect = '*Flyway description*'; Mutate = { param($c) $c.migrations[2].description = 'Syn_Three' } }
      @{ Label = 'a checksum outside Int32'; Expect = '*signed 32-bit integer*'; Mutate = { param($c) $c.migrations[0].checksum = 4294967295 } }
      @{ Label = 'a string checksum'; Expect = '*signed 32-bit integer*'; Mutate = { param($c) $c.migrations[0].checksum = '1' } }
      @{ Label = 'a v1 newMigrations property'; Expect = '*unknown property*'; Mutate = { param($c) $c.boundaries[1].newMigrations = @('V00030__Syn_Three.sql') } }
      @{ Label = 'unsorted boundaries'; Expect = '*boundaries*strictly ascending*'; Mutate = { param($c) $c.boundaries = @($c.boundaries[1], $c.boundaries[0], $c.boundaries[2]) } }
      @{ Label = 'a boundary that is not a migration'; Expect = '*must be a contract migration version*'; Mutate = { param($c) $c.boundaries[1].version = '00035' } }
      @{ Label = 'an unpinned trailing migration'; Expect = '*last boundary must be the last contract migration*'; Mutate = { param($c) $c.boundaries = @($c.boundaries[0], $c.boundaries[1]); $c.admittedBaselines = @('empty') } }
      @{ Label = 'an unknown kind'; Expect = '*not a known kind*'; Mutate = { param($c) $c.boundaries[1].kind = 'plain' } }
      @{ Label = 'the retired LoginDecrypt kind'; Expect = '*not a known kind*'; Mutate = { param($c) $c.boundaries[1].kind = 'LoginDecrypt' } }
      @{ Label = 'a Baseline boundary that is not first'; Expect = '*Baseline) must be the first boundary*'; Mutate = { param($c) $c.boundaries[2].kind = 'Baseline'; $c.boundaries[2].verifiers[0].role = 'After' } }
      @{ Label = 'a Baseline boundary without a session key'; Expect = '*requires sessionContextKey*'; Mutate = { param($c) $c.boundaries[0].Remove('sessionContextKey') } }
      @{ Label = 'a BeforeAfter boundary without a session key'; Expect = '*requires sessionContextKey*'; Mutate = { param($c) $c.boundaries[2].Remove('sessionContextKey') } }
      @{ Label = 'a duplicated session key'; Expect = '*not unique*'; Mutate = { param($c) $c.boundaries[2].sessionContextKey = 'ATAP.SynBase.ExpectedCatalog' } }
      @{ Label = 'a malformed session key'; Expect = '*ATAP.<Name>.ExpectedCatalog*'; Mutate = { param($c) $c.boundaries[2].sessionContextKey = "x'; DROP" } }
      @{ Label = 'a session key on a Plain boundary'; Expect = '*only valid for Baseline and BeforeAfter*'; Mutate = { param($c) $c.boundaries[1].sessionContextKey = 'ATAP.P.ExpectedCatalog' } }
      @{ Label = 'a Baseline boundary without its After verifier'; Expect = '*verifier roles*'; Mutate = { param($c) $c.boundaries[0].Remove('verifiers') } }
      @{ Label = 'a Baseline verifier with the BeforeAfter role'; Expect = '*verifier roles*'; Mutate = { param($c) $c.boundaries[0].verifiers[0].role = 'BeforeAfter' } }
      @{ Label = 'a Plain boundary with a verifier'; Expect = '*verifier roles*'; Mutate = { param($c) $c.boundaries[1].verifiers = @($c.boundaries[2].verifiers[0]) } }
      @{ Label = 'a verifier path escaping the folder'; Expect = '*plain relative path*'; Mutate = { param($c) $c.boundaries[2].verifiers[0].path = '../Role.sql' } }
      @{ Label = 'a rooted verifier path'; Expect = '*plain relative path*'; Mutate = { param($c) $c.boundaries[2].verifiers[0].path = 'C:/Windows/win.ini' } }
      @{ Label = 'a verifier SHA-256 mismatch'; Expect = '*does not match its SHA-256 pin*'; Mutate = { param($c) $c.boundaries[2].verifiers[0].sha256 = ('0' * 64) } }
      @{ Label = 'a lowercase SHA-256 pin'; Expect = '*uppercase hex*'; Mutate = { param($c) $c.boundaries[2].verifiers[0].sha256 = $c.boundaries[2].verifiers[0].sha256.ToLowerInvariant() } }
      @{ Label = 'a missing verifier file'; Expect = '*is missing*'; Mutate = { param($c) $c.boundaries[2].verifiers[0].path = 'Syn/Absent.sql' } }
      @{ Label = 'a verifier reused by two boundaries'; Expect = '*used more than once*'; Mutate = { param($c) $c.boundaries[2].verifiers[0].path = $c.boundaries[0].verifiers[0].path; $c.boundaries[2].verifiers[0].sha256 = $c.boundaries[0].verifiers[0].sha256 } }
      @{ Label = 'an admitted baseline that is not a boundary'; Expect = "*neither 'empty' nor a boundary*"; Mutate = { param($c) $c.admittedBaselines = @('00010') } }
      @{ Label = "'empty' without admitEmptyDatabase"; Expect = '*requires lineage.admitEmptyDatabase*'; Mutate = { param($c) $c.lineage.admitEmptyDatabase = $false } }
      @{ Label = 'a duplicated admitted baseline'; Expect = '*duplicated*'; Mutate = { param($c) $c.admittedBaselines = @('00020', '00020') } }
      @{ Label = 'no refused lineage'; Expect = '*refusedLineages must be a nonempty array*'; Mutate = { param($c) $c.refusedLineages = @() } }
      @{ Label = 'a refused lineage named like the contract lineage'; Expect = '*other than the contract lineage*'; Mutate = { param($c) $c.refusedLineages[0].name = 'SynV6' } }
      @{ Label = 'a refused-lineage archive outside the Database folder'; Expect = '*inside the Database folder*'; Mutate = { param($c) $c.refusedLineages[0].archive = '../../..' } }
      @{ Label = 'a missing archived fingerprint script'; Expect = '*no single archived V00020 script*'; Mutate = { param($c) $c.refusedLineages[0].fingerprints[0].version = '00020' } }
      @{ Label = 'a fingerprint that drifted from the archive'; Expect = '*does not match the archived script*'; Mutate = { param($c) $c.refusedLineages[0].fingerprints[0].checksum = 1 } }
    ) {
      { Read-RehearsalBoundaryContract -Path (New-Fixture $Mutate).ContractPath } | Should -Throw $Expect
    }
    It 'refuses a fingerprint equal to a contract migration' {
      $fixture = New-Fixture
      $legacy = Get-ChildItem -LiteralPath (Join-Path $fixture.Root 'Database/Flyway/Archive/SynLegacy/SQL') -File
      Copy-Item -LiteralPath (Join-Path $fixture.MigrationsPath 'V00010__Syn_One.sql') -Destination $legacy.FullName -Force
      $json = Get-Content -LiteralPath $fixture.ContractPath -Raw | ConvertFrom-Json
      $json.refusedLineages[0].fingerprints[0].checksum = $fixture.Pins[0].Checksum
      [IO.File]::WriteAllText($fixture.ContractPath, ($json | ConvertTo-Json -Depth 10))
      { Read-RehearsalBoundaryContract -Path $fixture.ContractPath } | Should -Throw '*equals a contract migration*'
    }
  }

  Context 'package migration names and files' {
    It 'resolves an earlier head when the package stops at an earlier boundary' {
      $fixture = New-Fixture
      (Read-RehearsalBoundaryContract -Path $fixture.ContractPath -MigrationNames $fixture.Names[0..1]).TargetVersion | Should -BeExactly '00020'
      (Read-RehearsalBoundaryContract -Path $fixture.ContractPath -MigrationNames $fixture.Names[0..2]).TargetVersion | Should -BeExactly '00030'
    }
    It 'refuses <Label>' -ForEach @(
      @{ Label = 'a head that is not a boundary'; Expect = '*does not support this manifest migration boundary*'; Names = @('V00010__Syn_One.sql') }
      @{ Label = 'a head beyond the contract'; Expect = '*does not support this manifest migration boundary*'; Names = @('V00010__Syn_One.sql', 'V00020__Syn_Two.sql', 'V00030__Syn_Three.sql', 'V00040__Syn_Four.sql', 'V00050__Syn_Five.sql') }
      @{ Label = 'a missing middle migration'; Expect = '*not exactly the contract boundary migrations*'; Names = @('V00010__Syn_One.sql', 'V00030__Syn_Three.sql', 'V00040__Syn_Four.sql') }
      @{ Label = 'an extra migration inside a boundary'; Expect = '*not exactly the contract boundary migrations*'; Names = @('V00010__Syn_One.sql', 'V00015__Syn_X.sql', 'V00020__Syn_Two.sql') }
      @{ Label = 'a renamed boundary migration'; Expect = '*not exactly the contract boundary migrations*'; Names = @('V00010__Syn_One.sql', 'V00020__Syn_Renamed.sql') }
      @{ Label = 'a duplicated version'; Expect = '*unique and ascending*'; Names = @('V00010__Syn_One.sql', 'V00010__Syn_Other.sql', 'V00020__Syn_Two.sql') }
      @{ Label = 'a non-versioned file name'; Expect = '*not a versioned migration file name*'; Names = @('V00010__Syn_One.sql', 'R__Repeatable.sql') }
    ) {
      { Read-RehearsalBoundaryContract -Path (New-Fixture).ContractPath -MigrationNames $Names } | Should -Throw $Expect
    }
    It 'refuses an empty migration name list' {
      { Read-RehearsalBoundaryContract -Path (New-Fixture).ContractPath -MigrationNames @() } | Should -Throw
    }
    It 'refuses MigrationsPath without MigrationNames, or a relative MigrationsPath' {
      $fixture = New-Fixture
      { Read-RehearsalBoundaryContract -Path $fixture.ContractPath -MigrationsPath $fixture.MigrationsPath } | Should -Throw '*requires MigrationNames*'
      { Read-RehearsalBoundaryContract -Path $fixture.ContractPath -MigrationNames $fixture.Names -MigrationsPath 'package/db/migrations' } | Should -Throw '*absolute and trim-exact*'
    }
    It 'refuses a package file whose Flyway checksum differs from its pin' {
      $fixture = New-Fixture
      Add-Content -LiteralPath (Join-Path $fixture.MigrationsPath 'V00030__Syn_Three.sql') -Value 'SELECT 1;'
      { Read-RehearsalBoundaryContract -Path $fixture.ContractPath -MigrationNames $fixture.Names -MigrationsPath $fixture.MigrationsPath } |
        Should -Throw "*'V00030__Syn_Three.sql' Flyway checksum*does not match the contract pin*"
    }
    It 'accepts a package file re-saved with CRLF line endings (Flyway checksums ignore line endings)' {
      $fixture = New-Fixture
      $path = Join-Path $fixture.MigrationsPath 'V00030__Syn_Three.sql'
      [IO.File]::WriteAllText($path, ([IO.File]::ReadAllText($path).Replace("`n", "`r`n")))
      (Read-RehearsalBoundaryContract -Path $fixture.ContractPath -MigrationNames $fixture.Names -MigrationsPath $fixture.MigrationsPath).TargetVersion | Should -BeExactly '00040'
    }
    It 'refuses a folder that holds files other than the package migration names' {
      $fixture = New-Fixture
      [IO.File]::WriteAllText((Join-Path $fixture.MigrationsPath 'V00050__Syn_Extra.sql'), '')
      { Read-RehearsalBoundaryContract -Path $fixture.ContractPath -MigrationNames $fixture.Names -MigrationsPath $fixture.MigrationsPath } |
        Should -Throw '*does not hold exactly the package migration files*'
    }
  }
}
