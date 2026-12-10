#Requires -Modules @{ ModuleName = 'Pester'; ModuleVersion = '6.2.0' }
# Contract-mode manifest selection in Invoke-DatabasePackageRehearsal (schemaVersion 2, V6). Offline: the
# manifest reader and Invoke-FlywayRehearsal are mocked. A synthetic contract and package
# (RehearsalContractFixture.ps1) are read for real; one case uses the committed V6 contract.
BeforeAll {
  $repositoryRoot = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '../../../..'))
  $public = Join-Path $repositoryRoot 'src/ATAP.Utilities.DatabaseManagement.Powershell/public'
  $private = Join-Path $repositoryRoot 'src/ATAP.Utilities.DatabaseManagement.Powershell/private'
  Import-Module PSFramework -ErrorAction Stop
  . (Join-Path $private 'Get-FlywayMigrationChecksum.ps1')
  . (Join-Path $private 'Read-RehearsalBoundaryContract.ps1')
  . (Join-Path $PSScriptRoot 'RehearsalContractFixture.ps1')
  foreach ($file in @('Invoke-FlywayRehearsal.ps1', 'Invoke-DatabasePackageRehearsal.ps1', 'Get-DatabasePackageManifest.ps1', 'Expand-DatabaseChangePackage.ps1')) {
    . (Join-Path $public $file)
  }
  function New-Manifest([string[]]$Names, [string]$Target, [string]$Version = 'synthetic-param-0128') {
    [pscustomobject]@{ dbChangeUnit = 'ATAPUtilities.Database'; appVersion = $Version; flywayTargetVersion = $Target
      files = @($Names | ForEach-Object { [pscustomobject]@{ kind = 'migration'; path = 'db/migrations/' + $_ } }) }
  }
  function Initialize-PackageShell([string]$PackagePath) {
    $null = New-Item -ItemType Directory -Path (Join-Path $PackagePath 'db/seeds') -Force
    [IO.File]::WriteAllText((Join-Path $PackagePath 'flyway.toml'), '')
  }
}

Describe 'Invoke-DatabasePackageRehearsal contract mode' -Tag 'Unit', 'RehearsalContract' {
  BeforeEach {
    $script:fixture = New-SyntheticRehearsalContract -Root (Join-Path $TestDrive ([guid]::NewGuid().ToString('N')))
    Initialize-PackageShell $script:fixture.PackagePath
    $script:allNames = [string[]]$script:fixture.Names
    $script:manifest = New-Manifest $script:allNames '00040'
    $script:forwarded = $null
    $script:parameters = @{ PackagePath = $script:fixture.PackagePath; Application = 'ATAPUtilities'; BuildId = '0128'
      ExpectedSourceDatabaseName = 'ATAPUtilities'; ExpectedPackageName = 'ATAPUtilities.Database'
      ExpectedPackageVersion = 'synthetic-param-0128'; FixtureContractPath = $script:fixture.ContractPath; Confirm = $false }
    Mock Write-PSFMessage {}
    Mock Get-DatabasePackageManifest { $script:manifest }
    Mock Invoke-FlywayRehearsal { $script:forwarded = @{} + $PesterBoundParameters; [pscustomobject]@{ Success = $true } }
  }

  It 'admits the full synthetic manifest (target 00040) and forwards only the contract path' {
    (Invoke-DatabasePackageRehearsal @script:parameters).Success | Should -BeTrue
    $script:forwarded.FixtureContractPath | Should -BeExactly $script:fixture.ContractPath
    foreach ($legacyKey in @('LoginFixturePath', 'DecryptFixturePath', 'OrganizationFixturePath')) { $script:forwarded.ContainsKey($legacyKey) | Should -BeFalse }
    $script:forwarded.ExpectedSourceDatabaseName | Should -BeExactly 'ATAPUtilities'
    $script:forwarded.PackageName | Should -BeExactly 'ATAPUtilities.Database'
    $script:forwarded.PackageVersion | Should -BeExactly 'synthetic-param-0128'
    Should -Invoke Invoke-FlywayRehearsal -Times 1 -Exactly
  }
  It 'admits a manifest that stops at an earlier boundary (00020) through the same contract' {
    foreach ($name in $script:allNames[2..3]) { Remove-Item -LiteralPath (Join-Path $script:fixture.MigrationsPath $name) }
    $script:manifest = New-Manifest $script:allNames[0..1] '00020'
    (Invoke-DatabasePackageRehearsal @script:parameters).Success | Should -BeTrue
  }
  It 'takes the package version only from the parameter and the manifest (<Version>)' -ForEach @(
    @{ Version = '0.1.29' }; @{ Version = '9.9.9-anything' }
  ) {
    $script:manifest = New-Manifest $script:allNames '00040' $Version
    $script:parameters.ExpectedPackageVersion = $Version
    (Invoke-DatabasePackageRehearsal @script:parameters).Success | Should -BeTrue
    $script:forwarded.PackageVersion | Should -BeExactly $Version
  }
  It 'admits the committed V6 contract with a package holding the repository migrations (target 00049)' {
    $package = Join-Path $TestDrive ('v6-' + [guid]::NewGuid().ToString('N'))
    $migrations = Join-Path $package 'db/migrations'
    $null = New-Item -ItemType Directory -Path $migrations -Force
    Initialize-PackageShell $package
    Copy-Item -Path (Join-Path $repositoryRoot 'Database/Flyway/SQL/*.sql') -Destination $migrations
    $script:manifest = New-Manifest @(Get-ChildItem -LiteralPath $migrations -File | ForEach-Object Name) '00049'
    $script:parameters.PackagePath = $package
    $script:parameters.FixtureContractPath = Join-Path $repositoryRoot 'Database/Verify/RehearsalBoundaries.json'
    (Invoke-DatabasePackageRehearsal @script:parameters).Success | Should -BeTrue
    $script:forwarded.FixtureContractPath | Should -BeExactly $script:parameters.FixtureContractPath
  }
  It 'refuses <Label> before any rehearsal' -ForEach @(
    @{ Label = 'a declared target below the package head'; Expect = '*does not support this manifest migration boundary*'; Mutate = { $script:manifest.flywayTargetVersion = '00030' } }
    @{ Label = 'a manifest without a declared target'; Expect = '*does not support this manifest migration boundary*'; Mutate = { $script:manifest = [pscustomobject]@{ dbChangeUnit = 'ATAPUtilities.Database'; appVersion = 'synthetic-param-0128'; files = $script:manifest.files } } }
    @{ Label = 'a head that is not a contract boundary (00050)'; Expect = '*does not support this manifest migration boundary*'; Mutate = { $script:manifest = New-Manifest ($script:allNames + 'V00050__Next.sql') '00050' } }
    @{ Label = 'a head inside the Baseline boundary (00010)'; Expect = '*does not support this manifest migration boundary*'; Mutate = { $script:manifest = New-Manifest $script:allNames[0] '00010' } }
    @{ Label = 'a missing middle migration'; Expect = '*not exactly the contract boundary migrations*'; Mutate = { $script:manifest = New-Manifest @($script:allNames | Where-Object { $_ -notlike 'V00030__*' }) '00040' } }
    @{ Label = 'a package file whose content no longer matches its checksum pin'; Expect = '*Flyway checksum*does not match the contract pin*'; Mutate = { Add-Content -LiteralPath (Join-Path $script:fixture.MigrationsPath 'V00030__Syn_Three.sql') -Value '-- edited' } }
    @{ Label = 'a package folder with a file the manifest does not list'; Expect = '*does not hold exactly the package migration files*'; Mutate = { [IO.File]::WriteAllText((Join-Path $script:fixture.MigrationsPath 'V00045__Stray.sql'), '') } }
    @{ Label = 'a package version that differs from the manifest'; Expect = '*identity does not match*'; Mutate = { $script:parameters.ExpectedPackageVersion = 'synthetic-other' } }
    @{ Label = 'a package identity other than the contract'; Expect = '*does not match the rehearsal boundary contract*'; Mutate = { $script:manifest.dbChangeUnit = 'Other.Database'; $script:parameters.ExpectedPackageName = 'Other.Database' } }
    @{ Label = 'a source catalog other than the contract'; Expect = '*does not match the rehearsal boundary contract*'; Mutate = { $script:parameters.ExpectedSourceDatabaseName = 'Other' } }
    @{ Label = 'the archived pre-V6 schemaVersion 1 contract'; Expect = '*schemaVersion 1 describes the pre-V6 lineage*'; Mutate = { $script:parameters.FixtureContractPath = Join-Path $repositoryRoot 'Database/Verify/Archive/Legacy-0.1.26-Pre-V6/RehearsalBoundaries.v1.json' } }
  ) {
    & $Mutate
    { Invoke-DatabasePackageRehearsal @script:parameters } | Should -Throw $Expect
    Should -Invoke Invoke-FlywayRehearsal -Times 0 -Exactly
  }
  It 'refuses <Label> in the begin block' -ForEach @(
    @{ Label = 'a missing package version'; Expect = "*requires explicit nonempty trim-exact 'ExpectedPackageVersion'*"; Mutate = { $script:parameters.Remove('ExpectedPackageVersion') } }
    @{ Label = 'package expectations without a contract'; Expect = "*requires explicit nonempty trim-exact 'FixtureContractPath'*"; Mutate = { $script:parameters.Remove('FixtureContractPath') } }
    @{ Label = 'a padded contract path'; Expect = "*requires explicit nonempty trim-exact 'FixtureContractPath'*"; Mutate = { $script:parameters.FixtureContractPath = $script:fixture.ContractPath + ' ' } }
    @{ Label = 'a relative contract path'; Expect = '*absolute FixtureContractPath*'; Mutate = { $script:parameters.FixtureContractPath = 'Database/Verify/RehearsalBoundaries.json' } }
    @{ Label = 'the retired Organization parameter'; Expect = '*OrganizationFixturePath*'; Mutate = { $script:parameters.OrganizationFixturePath = 'D:/x/Verify_Organization_V00210.sql' } }
    @{ Label = 'the retired Login/Decrypt parameters'; Expect = '*LoginFixturePath*'; Mutate = { $script:parameters.LoginFixturePath = 'D:/x/L.sql' } }
  ) {
    & $Mutate
    { Invoke-DatabasePackageRehearsal @script:parameters } | Should -Throw $Expect
    Should -Invoke Get-DatabasePackageManifest -Times 0 -Exactly
    Should -Invoke Invoke-FlywayRehearsal -Times 0 -Exactly
  }
}
