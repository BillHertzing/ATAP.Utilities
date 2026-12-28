#Requires -Version 7.0
#Requires -Modules @{ ModuleName = 'Pester'; ModuleVersion = '6.2.0' }
# DatabaseManagement 0.1.29 rehearsal usability: staging-root resolution (-StagingRoot, then
# ATAP_DATABASE_PACKAGE_STAGING_ROOT, then the provisioned default) and -LogPath naming a directory.
BeforeAll {
  $moduleRoot = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
  . (Join-Path $moduleRoot 'private\Resolve-DatabasePackageStagingRoot.ps1')
  . (Join-Path $moduleRoot 'public\Invoke-FlywayRehearsal.ps1')
  if (-not (Get-Command Write-PSFMessage -ErrorAction SilentlyContinue)) {
    function global:Write-PSFMessage { param([Parameter(ValueFromRemainingArguments = $true)]$rest) }
  }
  $script:stubs = @()
  foreach ($stub in @(
      @{ Name = 'Resolve-DatabaseSqlConnection'; Body = { param([hashtable]$OriginalPSBoundParameters, [object]$SqlConnection, [string]$DBConnectionStringSecretName, [string]$DatabaseHost, [string]$InstanceName, [string]$DatabaseName, [string]$ConnectionMethod, [string]$CredentialsKey, [string]$ApplicationName, [switch]$UseTrustedConnection, [switch]$IntegratedSecurity, [hashtable]$Settings) } }
      @{ Name = 'Invoke-DatabaseSqlNonQuery'; Body = { param([object]$SqlConnection, [string]$CommandText, [hashtable]$Parameters, [int]$CommandTimeout) } }
      @{ Name = 'Invoke-DatabaseSqlScalar'; Body = { param([object]$SqlConnection, [string]$CommandText, [hashtable]$Parameters, [int]$CommandTimeout) } }
      @{ Name = 'Invoke-Flyway'; Body = { param([object]$SqlConnection, [string]$DatabaseName, [string]$Environment, [string]$FlywayCommand, [string]$FlywayBasePath, [string]$FlywaySqlMigrationsPath, [string]$FlywaySharedSqlMigrationsPath, [string]$FlywayDataPath, [string]$FlywayTomlPath, [string[]]$FlywayAdditionalArgs, [string[]]$Files, [string]$PackageName, [string]$PackageVersion, [string]$FlywayExecutablePath, [hashtable]$Settings) } }
      @{ Name = 'Connect-DbaInstance'; Body = { param($SqlInstance, [switch]$TrustServerCertificate, [switch]$AllowTrustServerCertificate) } }
      @{ Name = 'Copy-DbaDatabase'; Body = { param($Source, $Destination, $Database, $NewName, [switch]$BackupRestore, $SharedPath, [switch]$EnableException, [switch]$WithReplace, [switch]$Force, [switch]$Confirm) } }
    )) {
    if (-not (Get-Command $stub.Name -ErrorAction SilentlyContinue)) {
      Set-Item -Path "Function:\global:$($stub.Name)" -Value $stub.Body
      $script:stubs += $stub.Name
    }
  }
}

AfterAll {
  foreach ($name in $script:stubs) { Remove-Item -LiteralPath "Function:\$name" -ErrorAction SilentlyContinue }
}

Describe 'Resolve-DatabasePackageStagingRoot' -Tag 'Unit' {
  BeforeEach {
    $script:oldStaging = [Environment]::GetEnvironmentVariable('ATAP_DATABASE_PACKAGE_STAGING_ROOT', 'Process')
    $script:paramRoot = (New-Item -ItemType Directory -Path (Join-Path $TestDrive 'param') -Force).FullName
    $script:envRoot = (New-Item -ItemType Directory -Path (Join-Path $TestDrive 'env') -Force).FullName
    $script:defaultRoot = (New-Item -ItemType Directory -Path (Join-Path $TestDrive 'default') -Force).FullName
    Mock Write-PSFMessage {}
  }
  AfterEach { [Environment]::SetEnvironmentVariable('ATAP_DATABASE_PACKAGE_STAGING_ROOT', $script:oldStaging, 'Process') }

  It '-StagingRoot wins over the environment variable and the default' {
    $env:ATAP_DATABASE_PACKAGE_STAGING_ROOT = $script:envRoot
    Resolve-DatabasePackageStagingRoot -StagingRoot $script:paramRoot -DefaultStagingRoot $script:defaultRoot | Should -BeExactly $script:paramRoot
  }

  It 'the environment variable wins over the default (BuildMaster behavior unchanged)' {
    $env:ATAP_DATABASE_PACKAGE_STAGING_ROOT = $script:envRoot
    Resolve-DatabasePackageStagingRoot -DefaultStagingRoot $script:defaultRoot | Should -BeExactly $script:envRoot
  }

  It 'falls back to the provisioned default when nothing is set' {
    $env:ATAP_DATABASE_PACKAGE_STAGING_ROOT = $null
    Resolve-DatabasePackageStagingRoot -DefaultStagingRoot $script:defaultRoot | Should -BeExactly $script:defaultRoot
  }

  It 'fails closed on an explicit <Source> that is not a directory, never falling to the default' -ForEach @(
    @{ Source = 'parameter' }
    @{ Source = 'environment variable' }
  ) {
    $missing = Join-Path $TestDrive 'missing'
    if ($Source -eq 'parameter') {
      $env:ATAP_DATABASE_PACKAGE_STAGING_ROOT = $null
      { Resolve-DatabasePackageStagingRoot -StagingRoot $missing -DefaultStagingRoot $script:defaultRoot } | Should -Throw '*-StagingRoot does not exist*'
    } else {
      $env:ATAP_DATABASE_PACKAGE_STAGING_ROOT = $missing
      { Resolve-DatabasePackageStagingRoot -DefaultStagingRoot $script:defaultRoot } | Should -Throw '*ATAP_DATABASE_PACKAGE_STAGING_ROOT does not exist*'
    }
  }

  It 'names all three sources when nothing resolves, or returns $null with -AllowUnresolved' {
    $env:ATAP_DATABASE_PACKAGE_STAGING_ROOT = $null
    $absentDefault = Join-Path $TestDrive 'no-default'
    { Resolve-DatabasePackageStagingRoot -DefaultStagingRoot $absentDefault } | Should -Throw '*-StagingRoot*ATAP_DATABASE_PACKAGE_STAGING_ROOT*no-default*'
    Resolve-DatabasePackageStagingRoot -DefaultStagingRoot $absentDefault -AllowUnresolved | Should -BeNullOrEmpty
  }
}

Describe 'Invoke-FlywayRehearsal usability' -Tag 'Unit' {
  BeforeEach {
    $script:oldStaging = [Environment]::GetEnvironmentVariable('ATAP_DATABASE_PACKAGE_STAGING_ROOT', 'Process')
    $script:fakeConnection = [pscustomobject]@{ State = 'Open' }
    $script:sharedPath = $null
    Mock Write-PSFMessage {}
    Mock Resolve-DatabaseSqlConnection { [pscustomobject]@{ Connection = $script:fakeConnection; IsCallerOwned = $false } }
    Mock Invoke-DatabaseSqlNonQuery { 0 }
    Mock Invoke-DatabaseSqlScalar { 0 }
    Mock Invoke-Flyway { [pscustomobject]@{ Success = $true; FlywayCommand = 'migrate' } }
    Mock Connect-DbaInstance { 'localhost\FakeInstance' }
    Mock Copy-DbaDatabase { $script:sharedPath = $SharedPath }
  }
  AfterEach { [Environment]::SetEnvironmentVariable('ATAP_DATABASE_PACKAGE_STAGING_ROOT', $script:oldStaging, 'Process') }

  It 'writes FlywayRehearsal-<RehearsalDb>.json inside a -LogPath that is an existing directory' {
    $logDir = (New-Item -ItemType Directory -Path (Join-Path $TestDrive 'logs') -Force).FullName
    Invoke-FlywayRehearsal -Application 'AceCommander' -BuildId '4271' -SqlInstance 'test-sql' -LogPath $logDir | Out-Null
    $logFile = Join-Path $logDir 'FlywayRehearsal-AceCommander-rehearsal-4271.json'
    Test-Path -LiteralPath $logFile -PathType Leaf | Should -BeTrue
    (Get-Content -LiteralPath $logFile -Raw | ConvertFrom-Json).RehearsalDb | Should -Be 'AceCommander-rehearsal-4271'
  }

  It 'still writes a -LogPath file path as given' {
    $logFile = Join-Path $TestDrive 'nested\rehearsal.json'
    Invoke-FlywayRehearsal -Application 'AceCommander' -BuildId '4272' -SqlInstance 'test-sql' -LogPath $logFile | Out-Null
    Test-Path -LiteralPath $logFile -PathType Leaf | Should -BeTrue
  }

  It 'clones through the environment-variable staging root when -StagingRoot is not passed' {
    $envRoot = (New-Item -ItemType Directory -Path (Join-Path $TestDrive 'env-clone') -Force).FullName
    $env:ATAP_DATABASE_PACKAGE_STAGING_ROOT = $envRoot
    Invoke-FlywayRehearsal -Application 'AceCommander' -BuildId '4273' -SqlInstance 'test-sql' -SourceDatabaseName 'AceCommander' -Confirm:$false | Out-Null
    $script:sharedPath | Should -BeExactly $envRoot
  }

  It 'refuses a contract from another git worktree before any connection, unless allowed' {
    # A contract inside a (fake) git worktree that does not hold this rehearsal code.
    $otherWorktree = (New-Item -ItemType Directory -Path (Join-Path $TestDrive 'otherwt') -Force).FullName
    New-Item -ItemType Directory -Path (Join-Path $otherWorktree '.git') -Force | Out-Null
    $contract = Join-Path $otherWorktree 'Database\Verify\RehearsalBoundaries.json'
    New-Item -ItemType Directory -Path (Split-Path -Parent $contract) -Force | Out-Null
    Set-Content -LiteralPath $contract -Value '{}'
    $package = Join-Path $TestDrive 'pkg-absent'
    $contractArgs = @{
      Application = 'ATAPUtilities'; BuildId = '4275'; SqlInstance = 'test-sql'; ExpectedSourceDatabaseName = 'ATAPUtilities'
      PackageName = 'ATAPUtilities.Database'; PackageVersion = '0.1.29'; FixtureContractPath = $contract
      FlywayBasePath = $package; FlywaySqlMigrationsPath = (Join-Path $package 'db\migrations')
      FlywayDataPath = (Join-Path $package 'db\seeds'); FlywayTomlPath = (Join-Path $package 'flyway.toml')
    }
    { Invoke-FlywayRehearsal @contractArgs -Confirm:$false } | Should -Throw "*outside the contract's worktree*-AllowCodeOutsideContractWorktree*"
    Should -Invoke Resolve-DatabaseSqlConnection -Times 0 -Exactly -Scope It
    # Allowed, the run proceeds past the guard and stops at the next contract check (missing package).
    { Invoke-FlywayRehearsal @contractArgs -AllowCodeOutsideContractWorktree -Confirm:$false } | Should -Throw '*requires the package migrations folder*'
    Should -Invoke Resolve-DatabaseSqlConnection -Times 0 -Exactly -Scope It
  }

  It 'clones through -StagingRoot when it is passed' {
    $env:ATAP_DATABASE_PACKAGE_STAGING_ROOT = (New-Item -ItemType Directory -Path (Join-Path $TestDrive 'env-other') -Force).FullName
    $paramRoot = (New-Item -ItemType Directory -Path (Join-Path $TestDrive 'param-clone') -Force).FullName
    Invoke-FlywayRehearsal -Application 'AceCommander' -BuildId '4274' -SqlInstance 'test-sql' -SourceDatabaseName 'AceCommander' -StagingRoot $paramRoot -Confirm:$false | Out-Null
    $script:sharedPath | Should -BeExactly $paramRoot
  }
}
