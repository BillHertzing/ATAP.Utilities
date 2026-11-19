#Requires -Modules @{ModuleName='Pester';ModuleVersion='6.2.0'}

BeforeAll {
  $moduleRoot = Join-Path $PSScriptRoot '../..'
  function Write-ParityMessage { param($FunctionName, $ModuleName, $Level, $Message) }
  function Write-PSFMessage { param($FunctionName, $ModuleName, $Level, $Message) }
  function Test-ParityAdministrator { [CmdletBinding()] param() throw 'Unexpected token query' }
  function Get-SecretATAP { param($SecretName, $SecretField) throw 'Unexpected secret lookup' }
  . (Join-Path $moduleRoot 'private/Get-ParityManagerOwnership.ps1')
  . (Join-Path $moduleRoot 'public/Update-HostPackageFromDriftReport.ps1')
}

Describe 'WinGet ownership remediation boundaries' -Tag Unit, WinGetPreparation {
  BeforeEach {
    Mock Test-ParityAdministrator { $true }
    Mock Write-ParityMessage { }
    Mock Write-PSFMessage { }
    Mock Get-SecretATAP { throw 'Unexpected secret lookup' }
    Mock Invoke-Command { throw 'Unexpected remoting' }
    Mock Test-Path { throw 'Unexpected report access' }
    Mock Get-Content { throw 'Unexpected report read' }
    $script:policy = @{ WinGet = @('SQLite.SQLite'); ChocolateyExcluded = @('^sqlite$') }
  }

  It 'refuses unsupported manager <Manager> before report access, secrets or remoting' -ForEach @(
    @{ Manager = 'WinGet' }, @{ Manager = 'npm' }, @{ Manager = 'pip' }, @{ Manager = 'NuGet' }, @{ Manager = 'PowerShellGet' }
  ) {
    { Update-HostPackageFromDriftReport -ReportPath fixture -PackageManager $Manager -ManagerOwnership $policy -WhatIf } | Should -Throw '*no supported remediation*'
    Should -Invoke Test-Path -Times 0 -Exactly
    Should -Invoke Get-Content -Times 0 -Exactly
    Should -Invoke Get-SecretATAP -Times 0 -Exactly
    Should -Invoke Invoke-Command -Times 0 -Exactly
  }

  It 'refuses malformed ownership before any report or package effects' -ForEach @(
    @{ Policy = @{} },
    @{ Policy = @{ WinGet = @('SQLite.SQLite'); ChocolateyExcluded = @() } },
    @{ Policy = @{ WinGet = @('SQLite.SQLite'); ChocolateyExcluded = '^sqlite$' } },
    @{ Policy = @{ WinGet = @('SQLite.SQLite'); ChocolateyExcluded = @('[') } }
  ) {
    { Update-HostPackageFromDriftReport -ReportPath fixture -ManagerOwnership $Policy } | Should -Throw
    Should -Invoke Test-Path -Times 0 -Exactly
    Should -Invoke Get-SecretATAP -Times 0 -Exactly
    Should -Invoke Invoke-Command -Times 0 -Exactly
  }

  It 'refuses missing ownership rather than inventing IAC configuration' {
    $oldKeys = $global:configRootKeys; $oldSettings = $global:settings
    try {
      $global:configRootKeys = @{}; $global:settings = @{}
      { Update-HostPackageFromDriftReport -ReportPath fixture } | Should -Throw '*not configured*'
      Should -Invoke Test-Path -Times 0 -Exactly
    } finally { $global:configRootKeys = $oldKeys; $global:settings = $oldSettings }
  }

  It 'reads an already registered ownership value without creating or changing keys' {
    $oldKeys = $global:configRootKeys; $oldSettings = $global:settings
    try {
      $global:configRootKeys = @{ PackageOwnershipConfigRootKey = 'PackageOwnership'; PackageOwnershipSchemaVersionConfigRootKey = 'SchemaVersion'; PackageOwnershipManagerOwnershipConfigRootKey = 'ManagerOwnership' }
      $global:settings = @{ PackageOwnership = [ordered]@{ SchemaVersion = 1; ManagerOwnership = $policy }; ManagerOwnership = @{ WinGet = @('Wrong.Flat'); ChocolateyExcluded = @('.*') } }
      $result = Get-ParityManagerOwnership -UseRegisteredSettings
      $result.WinGet | Should -Contain 'SQLite.SQLite'
      $result.ExclusionPatterns[0].IsMatch('SQLITE') | Should -BeTrue
      $global:configRootKeys.Count | Should -Be 3
      $global:settings.Count | Should -Be 2
    } finally { $global:configRootKeys = $oldKeys; $global:settings = $oldSettings }
  }

  It 'does not consume registered settings without opt-in and refuses conflicting inputs' {
    $oldKeys = $global:configRootKeys; $oldSettings = $global:settings
    try {
      $global:configRootKeys = @{ PackageOwnershipConfigRootKey = 'PackageOwnership'; PackageOwnershipSchemaVersionConfigRootKey = 'SchemaVersion'; PackageOwnershipManagerOwnershipConfigRootKey = 'ManagerOwnership' }
      $global:settings = @{ PackageOwnership = [ordered]@{ SchemaVersion = 1; ManagerOwnership = $policy } }
      { Get-ParityManagerOwnership } | Should -Throw '*not configured*'
      { Get-ParityManagerOwnership -ManagerOwnership $policy -UseRegisteredSettings } | Should -Throw '*not both*'
    } finally { $global:configRootKeys = $oldKeys; $global:settings = $oldSettings }
  }

  It 'rejects wrong nested schema versions and types' -ForEach @(
    @{ Schema = 0 }, @{ Schema = 2 }, @{ Schema = '1' }, @{ Schema = $true }, @{ Schema = $null }
  ) {
    $oldKeys = $global:configRootKeys; $oldSettings = $global:settings
    try {
      $global:configRootKeys = @{ PackageOwnershipConfigRootKey = 'PackageOwnership'; PackageOwnershipSchemaVersionConfigRootKey = 'SchemaVersion'; PackageOwnershipManagerOwnershipConfigRootKey = 'ManagerOwnership' }
      $global:settings = @{ PackageOwnership = [ordered]@{ SchemaVersion = $Schema; ManagerOwnership = $policy } }
      { Get-ParityManagerOwnership -UseRegisteredSettings } | Should -Throw '*schema version 1*'
    } finally { $global:configRootKeys = $oldKeys; $global:settings = $oldSettings }
  }

  It 'does not accept a flat top-level publication or a missing registered root key' -ForEach @(
    @{ MissingRootKey = $false }, @{ MissingRootKey = $true }
  ) {
    $oldKeys = $global:configRootKeys; $oldSettings = $global:settings
    try {
      $global:configRootKeys = @{ PackageOwnershipConfigRootKey = 'PackageOwnership'; PackageOwnershipSchemaVersionConfigRootKey = 'SchemaVersion'; PackageOwnershipManagerOwnershipConfigRootKey = 'ManagerOwnership' }
      if ($MissingRootKey) { $global:configRootKeys.Remove('PackageOwnershipConfigRootKey') }
      $global:settings = @{ ManagerOwnership = $policy }
      { Get-ParityManagerOwnership -UseRegisteredSettings } | Should -Throw
    } finally { $global:configRootKeys = $oldKeys; $global:settings = $oldSettings }
  }

  It 'refuses excluded <Package> even when explicitly selected, without reaching package execution' -ForEach @(
    @{ Package = 'sqlite'; Pattern = '^sqlite$' },
    @{ Package = 'pdq-inventory'; Pattern = '^pdq-inventory$' },
    @{ Package = 'dotnet-10-0-sdk'; Pattern = '^dotnet(core)?-' },
    @{ Package = 'dotnetcore-runtime'; Pattern = '^dotnet(core)?-' },
    @{ Package = 'dotnet-sdk'; Pattern = '^dotnet-sdk$' },
    @{ Package = 'dotnet-desktopruntime'; Pattern = '^dotnet-desktopruntime$' },
    @{ Package = 'ilspy'; Pattern = '^ilspy$' },
    @{ Package = 'linqpad9.install'; Pattern = '^linqpad' },
    @{ Package = 'powershell-core'; Pattern = '^powershell-core$' },
    @{ Package = 'nodejs.install'; Pattern = '^nodejs(\.install)?$' }
  ) {
    Mock Test-Path { $true }
    $script:reportPackage = $Package
    Mock Get-Content {
      @('# Parity Drift Report: fixture-a vs fixture-b', '## Undeclared Drift',
        "- PackageManager/Machine/Chocolatey/${script:reportPackage}: fixture-a='<missing>' vs fixture-b='1.0.0'")
    }
    $result = @(Update-HostPackageFromDriftReport -ReportPath fixture -PackageNames $Package -TargetHosts fixture-a -ManagerOwnership @{ WinGet = @('SQLite.SQLite'); ChocolateyExcluded = @($Pattern) } -Confirm:$false)
    $result | Should -HaveCount 1
    $result[0].Action | Should -Be 'OwnedByOtherManager'
    $result[0].Success | Should -BeFalse
    Should -Invoke Get-SecretATAP -Times 0 -Exactly
    Should -Invoke Invoke-Command -Times 0 -Exactly
  }

  It 'preserves an allowed Chocolatey WhatIf under explicit policy' {
    Mock Test-Path { $true }
    Mock Get-Content {
      @('# Parity Drift Report: fixture-a vs fixture-b', '## Undeclared Drift',
        "- PackageManager/Machine/Chocolatey/dotnetfx: fixture-a='<missing>' vs fixture-b='4.8.0'")
    }
    $result = @(Update-HostPackageFromDriftReport -ReportPath fixture -PackageManager chocolatey -TargetHosts fixture-a -ManagerOwnership $policy -WhatIf)
    $result[0].Action | Should -Be 'Skipped'
    $result[0].TargetVersion | Should -Be '4.8.0'
    Should -Invoke Get-SecretATAP -Times 0 -Exactly
    Should -Invoke Invoke-Command -Times 0 -Exactly
  }
}
