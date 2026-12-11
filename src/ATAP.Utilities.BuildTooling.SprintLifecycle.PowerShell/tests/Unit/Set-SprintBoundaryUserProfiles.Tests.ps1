#Requires -Version 7.0

BeforeAll {
  $script:originalConfigRootKeys = $global:configRootKeys
  $script:originalSettings = $global:settings

  $script:addedGetLocalUserShim = $false
  if (-not (Get-Command -Name Get-LocalUser -ErrorAction SilentlyContinue)) {
    function global:Get-LocalUser {
      param([string]$Name)
      return $null
    }
    $script:addedGetLocalUserShim = $true
  }

  $script:setUserScopeProfilePath = Join-Path $PSScriptRoot '..' '..' '..' `
    'ATAP.Utilities.BuildTooling.PowerShell' 'public' 'Set-UserScopeProfile.ps1'
  # Load the installed BuildTooling first (no version pin: 0.1.73 is no longer installed) so its
  # required SprintLifecycle >= 0.1.5 copy is resident BEFORE the worktree copy (manifest 0.1.0) is
  # imported. Otherwise the first autoloaded BuildTooling command loads the installed SprintLifecycle
  # as a second copy and Pester 6 rejects every Mock -ModuleName. The Remove-Module below then
  # leaves only the worktree copy; the order matters.
  Import-Module ATAP.Utilities.BuildTooling.PowerShell
  $script:manifestPath = Join-Path $PSScriptRoot '..' '..' 'ATAP.Utilities.BuildTooling.SprintLifecycle.PowerShell.psd1'
  Get-Module -Name ATAP.Utilities.BuildTooling.SprintLifecycle.PowerShell -All |
    Remove-Module -Force -ErrorAction SilentlyContinue
  Import-Module $script:manifestPath -Force
}

AfterAll {
  $global:configRootKeys = $script:originalConfigRootKeys
  $global:settings = $script:originalSettings

  if ($script:addedGetLocalUserShim) {
    Remove-Item -LiteralPath 'Function:\global:Get-LocalUser' -ErrorAction SilentlyContinue
  }
}

Describe 'Set-SprintBoundaryUserProfiles [public]' {
  BeforeAll {
    $script:testRoot = Join-Path ([IO.Path]::GetTempPath()) "sbup_test_$([guid]::NewGuid().ToString('N'))"
    $script:gitRoot = Join-Path $script:testRoot 'git'
    $script:utilRoot = Join-Path $script:gitRoot 'ATAP.Utilities-wt-118-Sprint-0011-work-items'
    $script:iacRoot = Join-Path $script:gitRoot 'ATAP.IAC-wt-13-Sprint-0011-work-items'
    $script:developerHome = Join-Path $script:testRoot 'DeveloperHome'
    $script:serviceHome = Join-Path $script:testRoot 'SvcHome'
    $templateDir = Join-Path $script:iacRoot 'Windows\ProfileTemplates'
    New-Item -ItemType Directory -Path $templateDir, $script:developerHome, $script:serviceHome -Force | Out-Null
    $setUserScopeProfileTarget = Join-Path $script:utilRoot `
      'src\ATAP.Utilities.BuildTooling.PowerShell\public\Set-UserScopeProfile.ps1'
    New-Item -ItemType Directory -Path (Split-Path -Parent $setUserScopeProfileTarget) -Force | Out-Null
    Copy-Item -LiteralPath $script:setUserScopeProfilePath -Destination $setUserScopeProfileTarget
    @'
# ATAP-Managed-UserScopeProfile: v1
# developer profile payload
'@ | Set-Content -LiteralPath (Join-Path $templateDir 'CurrentUserAllHostsV7CoreProfile.ps1') -Encoding UTF8 -NoNewline
    @'
# ATAP-Managed-UserScopeProfile: v1
Set-StrictMode -Version Latest
'@ | Set-Content -LiteralPath (Join-Path $templateDir 'ProfileForServiceAccountUsers.ps1') -Encoding UTF8 -NoNewline

    $script:overviewPath = Join-Path $script:gitRoot 'Overview.Sprint.0011.code-workspace'
    @{
      folders = @(@{ path = 'ATAP.Utilities-wt-118-Sprint-0011-work-items' })
      developers = @(
        @{
          username = 'alice'
          host = $env:COMPUTERNAME
        }
      )
    } | ConvertTo-Json -Depth 6 | Set-Content -LiteralPath $script:overviewPath -Encoding UTF8
  }

  AfterAll {
    Remove-Item -LiteralPath $script:testRoot -Recurse -Force -ErrorAction SilentlyContinue
  }

  BeforeEach {
    Mock -ModuleName ATAP.Utilities.BuildTooling.SprintLifecycle.PowerShell Initialize-ATAPConfigurationGlobals {
      $global:configRootKeys = @{
        DatabasesCollectionConfigRootKey = 'DatabasesCollection'
        BuildMasterServiceAccountConfigRootKey = 'BuildMasterServiceAccount'
        BuildMasterServiceAccountUserHomeDirectoryConfigRootKey = 'BuildMasterServiceAccountUserHomeDirectory'
      }
      $global:settings = @{
        DatabasesCollection = @{ ATAPUtilities = @{} }
        BuildMasterServiceAccount = 'SvcBuildmaster'
        BuildMasterServiceAccountUserHomeDirectory = 'C:\Users\SvcBuildmaster'
      }
      [PSCustomObject]@{ Initialized = $true }
    }
    Mock -ModuleName ATAP.Utilities.BuildTooling.SprintLifecycle.PowerShell Add-ParityChangeEntry { [PSCustomObject]@{ Id = 'journal-entry' } }
    Remove-Item -LiteralPath (Join-Path $script:developerHome 'Documents'), (Join-Path $script:serviceHome 'Documents') -Recurse -Force -ErrorAction SilentlyContinue
  }

  It 'discovers and validates the canonical developer profile without requiring a cross-account write' {
    Mock -ModuleName ATAP.Utilities.BuildTooling.SprintLifecycle.PowerShell Get-LocalUser {
      if ($Name -eq 'SvcBuildmaster') {
        [PSCustomObject]@{ Name = 'SvcBuildmaster'; Enabled = $false }
      }
    }

    $result = Set-SprintBoundaryUserProfiles `
      -ATAPUtilitiesRoot $script:utilRoot `
      -ATAPIACRoot $script:iacRoot `
      -GitRoot $script:gitRoot `
      -OverviewWorkspacePath $script:overviewPath `
      -HomeDirectoryOverrides @{ alice = $script:developerHome } `
      -WhatIf `
      -Confirm:$false

    $result.Failures | Should -BeNullOrEmpty
    $result.Ok | Should -BeTrue
    $developerProfile = Join-Path $script:developerHome 'Documents\PowerShell\profile.ps1'
    $developerResult = $result.Profiles | Where-Object Kind -EQ 'Developer'
    $developerResult.Action | Should -Be 'WouldCreated'
    Test-Path -LiteralPath $developerProfile | Should -BeFalse
    $developerResult.SourcePath |
      Should -Be (Join-Path $script:iacRoot 'Windows\ProfileTemplates\CurrentUserAllHostsV7CoreProfile.ps1')
    Get-Content -LiteralPath $developerResult.SourcePath -Raw |
      Should -Match 'developer profile payload'
    Test-Path -LiteralPath (Join-Path $script:utilRoot 'src\ATAP.Utilities.PowerShell\Profiles') |
      Should -BeFalse
  }

  It 'discovers and validates the canonical service-account profile without requiring a credential or cross-account write' {
    Mock -ModuleName ATAP.Utilities.BuildTooling.SprintLifecycle.PowerShell Get-LocalUser {
      if ($Name -eq 'SvcBuildmaster') {
        [PSCustomObject]@{ Name = 'SvcBuildmaster'; Enabled = $true }
      }
    }

    $result = Set-SprintBoundaryUserProfiles `
      -ATAPUtilitiesRoot $script:utilRoot `
      -ATAPIACRoot $script:iacRoot `
      -GitRoot $script:gitRoot `
      -OverviewWorkspacePath $script:overviewPath `
      -HomeDirectoryOverrides @{ alice = $script:developerHome; SvcBuildmaster = $script:serviceHome } `
      -WhatIf `
      -Confirm:$false

    $result.Ok | Should -BeTrue
    $serviceProfile = Join-Path $script:serviceHome 'Documents\PowerShell\profile.ps1'
    $serviceResult = $result.Profiles | Where-Object Kind -EQ 'ServiceAccount'
    $serviceResult.Action | Should -Be 'WouldCreated'
    Test-Path -LiteralPath $serviceProfile | Should -BeFalse
    $serviceResult.SourcePath |
      Should -Be (Join-Path $script:iacRoot 'Windows\ProfileTemplates\ProfileForServiceAccountUsers.ps1')
    Get-Content -LiteralPath $serviceResult.SourcePath -Raw |
      Should -Match 'Set-StrictMode'
    Test-Path -LiteralPath (Join-Path $script:utilRoot 'src\ATAP.Utilities.PowerShell\Profiles') |
      Should -BeFalse
  }

  It 'does not replace an installed helper command with a stale stable-source fallback' {
    Mock -ModuleName ATAP.Utilities.BuildTooling.SprintLifecycle.PowerShell Get-LocalUser { $null }
    $fallbackPath = Join-Path $script:utilRoot `
      'src\ATAP.Utilities.BuildTooling.PowerShell\public\Set-UserScopeProfile.ps1'
    $originalFallback = Get-Content -LiteralPath $fallbackPath -Raw
    try {
      @'
function Set-UserScopeProfile {
  [CmdletBinding(SupportsShouldProcess)]
  param([string] $AccountName)
}
'@ | Set-Content -LiteralPath $fallbackPath -Encoding UTF8

      $result = Set-SprintBoundaryUserProfiles `
        -ATAPUtilitiesRoot $script:utilRoot `
        -ATAPIACRoot $script:iacRoot `
        -GitRoot $script:gitRoot `
        -OverviewWorkspacePath $script:overviewPath `
        -HomeDirectoryOverrides @{ alice = $script:developerHome } `
        -WhatIf `
        -Confirm:$false

      $result.Ok | Should -BeTrue
      ($result.Profiles | Where-Object Kind -EQ 'Developer').Action | Should -Be 'WouldCreated'
    }
    finally {
      Set-Content -LiteralPath $fallbackPath -Value $originalFallback -Encoding UTF8 -NoNewline
    }
  }

  It 'merges approved local service accounts when ConfigRootKeys do not describe them' {
    Mock -ModuleName ATAP.Utilities.BuildTooling.SprintLifecycle.PowerShell Initialize-ATAPConfigurationGlobals {
      $global:configRootKeys = @{
        DatabasesCollectionConfigRootKey = 'DatabasesCollection'
      }
      $global:settings = @{
        DatabasesCollection = @{ ATAPUtilities = @{} }
      }
      [PSCustomObject]@{ Initialized = $true }
    }
    Mock -ModuleName ATAP.Utilities.BuildTooling.SprintLifecycle.PowerShell Get-LocalUser {
      if ($Name -in @('SvcBuildMaster', 'SvcProGet', 'SvcSQLServer')) {
        [PSCustomObject]@{ Name = $Name; Enabled = $true }
      }
    }

    $buildMasterHome = Join-Path $script:testRoot 'SvcBuildMasterHome'
    $proGetHome = Join-Path $script:testRoot 'SvcProGetHome'
    $sqlServerHome = Join-Path $script:testRoot 'SvcSQLServerHome'
    New-Item -ItemType Directory -Path $buildMasterHome, $proGetHome, $sqlServerHome -Force | Out-Null

    $result = Set-SprintBoundaryUserProfiles `
      -ATAPUtilitiesRoot $script:utilRoot `
      -ATAPIACRoot $script:iacRoot `
      -GitRoot $script:gitRoot `
      -OverviewWorkspacePath $script:overviewPath `
      -HomeDirectoryOverrides @{
        alice = $script:developerHome
        SvcBuildMaster = $buildMasterHome
        SvcProGet = $proGetHome
        SvcSQLServer = $sqlServerHome
      } `
      -WhatIf `
      -Confirm:$false

    $result.Ok | Should -BeTrue
    $serviceResults = @($result.Profiles | Where-Object Kind -EQ 'ServiceAccount')
    $serviceResults.Count | Should -Be 3
    @($serviceResults.Identity | Sort-Object) |
      Should -Be @('SvcBuildMaster', 'SvcProGet', 'SvcSQLServer')
    @($serviceResults.Action | Select-Object -Unique) | Should -Be @('WouldCreated')
    @($serviceResults.RequiresSecret | Select-Object -Unique) | Should -Be @($true)
  }
  It 'prevents an approved service identity from managing peer service-account profiles' {
    Mock -ModuleName ATAP.Utilities.BuildTooling.SprintLifecycle.PowerShell Initialize-ATAPConfigurationGlobals {
      $global:configRootKeys = @{}
      $global:settings = @{}
      [PSCustomObject]@{ Initialized = $true }
    }
    Mock -ModuleName ATAP.Utilities.BuildTooling.SprintLifecycle.PowerShell Get-LocalUser {
      if ($Name -in @('SvcBuildMaster', 'SvcProGet', 'SvcSQLServer')) {
        [PSCustomObject]@{ Name = $Name; Enabled = $true }
      }
    }

    $oldUsername = $env:USERNAME
    try {
      $env:USERNAME = 'SvcBuildMaster'
      $buildMasterHome = Join-Path $script:testRoot 'SvcBuildMasterOwnHome'
      $proGetHome = Join-Path $script:testRoot 'SvcProGetPeerHome'
      $sqlServerHome = Join-Path $script:testRoot 'SvcSQLServerPeerHome'
      New-Item -ItemType Directory -Path $buildMasterHome, $proGetHome, $sqlServerHome -Force | Out-Null

      $result = Set-SprintBoundaryUserProfiles `
        -ATAPUtilitiesRoot $script:utilRoot `
        -ATAPIACRoot $script:iacRoot `
        -GitRoot $script:gitRoot `
        -OverviewWorkspacePath $script:overviewPath `
        -HomeDirectoryOverrides @{
          alice = $script:developerHome
          SvcBuildMaster = $buildMasterHome
          SvcProGet = $proGetHome
          SvcSQLServer = $sqlServerHome
        } `
        -CurrentIdentityName 'UTAT022\SvcBuildMaster' `
        -WhatIf `
        -Confirm:$false

      $result.Ok | Should -BeTrue
      ($result.Profiles | Where-Object Identity -EQ 'SvcBuildMaster').Action | Should -Be 'WouldCreated'
      @(
        $result.Profiles |
          Where-Object { $_.Identity -in @('SvcProGet', 'SvcSQLServer') } |
          Select-Object -ExpandProperty Action -Unique
      ) | Should -Be @('Skipped')
      (($result.Profiles | Where-Object { $_.Identity -in @('SvcProGet', 'SvcSQLServer') }).Warning -join ';') |
        Should -Match 'cross-account profile management is skipped'
    } finally {
      $env:USERNAME = $oldUsername
    }
  }
  It 'selects the current-host assignment and deploys only the redirected loaded profile idempotently' {
    Mock -ModuleName ATAP.Utilities.BuildTooling.SprintLifecycle.PowerShell Get-LocalUser { $null }
    $currentHome = Join-Path $script:testRoot 'CurrentDeveloperHome'
    $redirectedProfile = Join-Path $script:testRoot 'Dropbox\CurrentDeveloper\PowerShell\profile.ps1'
    $multiHostOverview = Join-Path $script:gitRoot 'Overview.Sprint.0013.MultiHost.code-workspace'
    @{
      folders = @()
      developers = @(
        @{ username = $env:USERNAME; host = 'not-this-host' }
        @{ username = $env:USERNAME; host = $env:COMPUTERNAME }
      )
    } | ConvertTo-Json -Depth 6 | Set-Content -LiteralPath $multiHostOverview -Encoding UTF8

    $parameters = @{
      ATAPUtilitiesRoot = $script:utilRoot
      ATAPIACRoot = $script:iacRoot
      GitRoot = $script:gitRoot
      OverviewWorkspacePath = $multiHostOverview
      HomeDirectoryOverrides = @{ $env:USERNAME = $currentHome }
      CurrentUserAllHostsProfilePath = $redirectedProfile
      Confirm = $false
    }

    $first = Set-SprintBoundaryUserProfiles @parameters
    $second = Set-SprintBoundaryUserProfiles @parameters

    $developerProfiles = @($second.Profiles | Where-Object Kind -EQ 'Developer')
    $developerProfiles.Count | Should -Be 1
    $developerProfiles[0].Host | Should -Be $env:COMPUTERNAME
    $developerProfiles[0].Action | Should -Be 'AlreadyCurrent'
    $developerProfiles[0].ProfilePath | Should -Be ([IO.Path]::GetFullPath($redirectedProfile))
    Test-Path -LiteralPath $redirectedProfile -PathType Leaf | Should -BeTrue
    Test-Path -LiteralPath (Join-Path $currentHome 'Documents\PowerShell\profile.ps1') | Should -BeFalse
    $first.Ok | Should -BeTrue
    $second.Ok | Should -BeTrue
  }

  It 'skips a missing or disabled service account with an explicit warning' {
    Mock -ModuleName ATAP.Utilities.BuildTooling.SprintLifecycle.PowerShell Get-LocalUser { $null }

    $result = Set-SprintBoundaryUserProfiles `
      -ATAPUtilitiesRoot $script:utilRoot `
      -ATAPIACRoot $script:iacRoot `
      -GitRoot $script:gitRoot `
      -OverviewWorkspacePath $script:overviewPath `
      -HomeDirectoryOverrides @{ alice = $script:developerHome } `
      -WhatIf `
      -Confirm:$false

    $result.Ok | Should -BeTrue
    $result.Warnings | Should -Match 'Service account ''SvcBuildmaster'' is not present'
    ($result.Profiles | Where-Object Kind -EQ 'ServiceAccount').Action | Should -Be 'Skipped'
  }

  It 'does not mutate the filesystem under WhatIf while still returning the planned profiles' {
    Mock -ModuleName ATAP.Utilities.BuildTooling.SprintLifecycle.PowerShell Get-LocalUser {
      if ($Name -eq 'SvcBuildmaster') {
        [PSCustomObject]@{ Name = 'SvcBuildmaster'; Enabled = $true }
      }
    }

    $result = Set-SprintBoundaryUserProfiles `
      -ATAPUtilitiesRoot $script:utilRoot `
      -ATAPIACRoot $script:iacRoot `
      -GitRoot $script:gitRoot `
      -OverviewWorkspacePath $script:overviewPath `
      -HomeDirectoryOverrides @{ alice = $script:developerHome; SvcBuildmaster = $script:serviceHome } `
      -WhatIf `
      -Confirm:$false

    $result.Ok | Should -BeTrue
    ($result.Profiles | Where-Object Identity -EQ 'alice').Action | Should -Match '^Would'
    Test-Path -LiteralPath (Join-Path $script:serviceHome 'Documents\PowerShell\profile.ps1') | Should -BeFalse
  }

  It 'falls back to the current user Documents profile when the automatic PROFILE path is empty' {
    $currentUserOverview = Join-Path $script:gitRoot 'Overview.Sprint.0011.CurrentUser.code-workspace'
    @{
      folders = @()
      developers = @(@{ username = $env:USERNAME; host = $env:COMPUTERNAME })
    } | ConvertTo-Json -Depth 6 | Set-Content -LiteralPath $currentUserOverview -Encoding UTF8

    $result = Set-SprintBoundaryUserProfiles `
      -ATAPUtilitiesRoot $script:utilRoot `
      -ATAPIACRoot $script:iacRoot `
      -GitRoot $script:gitRoot `
      -OverviewWorkspacePath $currentUserOverview `
      -HomeDirectoryOverrides @{ $env:USERNAME = $script:developerHome } `
      -CurrentUserAllHostsProfilePath '' `
      -WhatIf `
      -Confirm:$false

    $result.Ok | Should -BeTrue
    $developer = $result.Profiles | Where-Object Kind -EQ 'Developer' | Select-Object -First 1
    $developer.ProfilePath | Should -Not -BeNullOrEmpty
    $developer.ProfilePath | Should -Match '[\\/]PowerShell[\\/]profile\.ps1$'
  }

  It 'ignores pre-existing retired ATAP.Utilities template candidates' {
    Mock -ModuleName ATAP.Utilities.BuildTooling.SprintLifecycle.PowerShell Get-LocalUser {
      if ($Name -eq 'SvcBuildmaster') {
        [PSCustomObject]@{ Name = 'SvcBuildmaster'; Enabled = $true }
      }
    }
    $retiredTemplateRoot = Join-Path $script:utilRoot 'src\ATAP.Utilities.PowerShell\Profiles'
    New-Item -ItemType Directory -Path $retiredTemplateRoot -Force | Out-Null
    Set-Content -LiteralPath (Join-Path $retiredTemplateRoot 'CurrentUserAllHostsV7CoreProfile.ps1') `
      -Value '# retired developer payload must not be selected' -Encoding UTF8
    Set-Content -LiteralPath (Join-Path $retiredTemplateRoot 'ProfileForServiceAccountUsers.ps1') `
      -Value '# retired service payload must not be selected' -Encoding UTF8

    $result = Set-SprintBoundaryUserProfiles `
      -ATAPUtilitiesRoot $script:utilRoot `
      -ATAPIACRoot $script:iacRoot `
      -GitRoot $script:gitRoot `
      -OverviewWorkspacePath $script:overviewPath `
      -HomeDirectoryOverrides @{ alice = $script:developerHome; SvcBuildmaster = $script:serviceHome } `
      -WhatIf `
      -Confirm:$false

    $result.Ok | Should -BeTrue
    @($result.Profiles | Where-Object { -not $_.Skipped }).SourcePath |
      Should -Not -Contain (Join-Path $retiredTemplateRoot 'CurrentUserAllHostsV7CoreProfile.ps1')
    @($result.Profiles | Where-Object { -not $_.Skipped }).SourcePath |
      Should -Not -Contain (Join-Path $retiredTemplateRoot 'ProfileForServiceAccountUsers.ps1')
    ($result.Profiles | Where-Object Kind -EQ 'Developer').SourcePath |
      Should -Be (Join-Path $script:iacRoot 'Windows\ProfileTemplates\CurrentUserAllHostsV7CoreProfile.ps1')
    ($result.Profiles | Where-Object Kind -EQ 'ServiceAccount').SourcePath |
      Should -Be (Join-Path $script:iacRoot 'Windows\ProfileTemplates\ProfileForServiceAccountUsers.ps1')
  }
  Context 'numeric overview discovery' {
    BeforeEach {
      Mock -ModuleName ATAP.Utilities.BuildTooling.SprintLifecycle.PowerShell Get-LocalUser { $null }
      $script:selectionRoot = Join-Path $script:testRoot ('Selection-' + [guid]::NewGuid().ToString('N'))
      New-Item -ItemType Directory -Path $script:selectionRoot -Force | Out-Null
    }

    AfterEach {
      Remove-Item -LiteralPath $script:selectionRoot -Recurse -Force -ErrorAction SilentlyContinue
    }

    It 'selects numeric 10 over newer numeric 9 across new and dotted names' {
      foreach ($item in @(
        @{ File = 'Overview.Sprint9.code-workspace'; Number = '9' }
        @{ File = 'Overview.Sprint.10.code-workspace'; Number = '10' }
      )) {
        @{
          folders = @(@{ path = $script:utilRoot })
          developers = @(@{ username = 'alice'; host = $env:COMPUTERNAME })
          sprintEphemeral = @{ sprintNumber = $item.Number }
        } | ConvertTo-Json -Depth 6 | Set-Content -LiteralPath (Join-Path $script:selectionRoot $item.File)
      }
      (Get-Item -LiteralPath (Join-Path $script:selectionRoot 'Overview.Sprint9.code-workspace')).LastWriteTimeUtc = [datetime]'2030-01-01'
      $result = Set-SprintBoundaryUserProfiles -ATAPUtilitiesRoot $script:utilRoot -ATAPIACRoot $script:iacRoot -GitRoot $script:selectionRoot -HomeDirectoryOverrides @{ alice = $script:developerHome } -WhatIf -Confirm:$false
      Split-Path -Leaf $result.OverviewWorkspacePath | Should -Be 'Overview.Sprint.10.code-workspace'
    }

    It 'prefers the new spelling when highest-sprint bindings agree' {
      foreach ($file in @('Overview.Sprint0011.code-workspace', 'Overview.Sprint.0011.code-workspace')) {
        @{
          folders = @(@{ path = $script:utilRoot })
          developers = @(@{ username = 'alice'; host = $env:COMPUTERNAME })
          sprintEphemeral = @{ sprintNumber = '0011' }
        } | ConvertTo-Json -Depth 6 | Set-Content -LiteralPath (Join-Path $script:selectionRoot $file)
      }
      $result = Set-SprintBoundaryUserProfiles -ATAPUtilitiesRoot $script:utilRoot -ATAPIACRoot $script:iacRoot -GitRoot $script:selectionRoot -HomeDirectoryOverrides @{ alice = $script:developerHome } -WhatIf -Confirm:$false
      Split-Path -Leaf $result.OverviewWorkspacePath | Should -Be 'Overview.Sprint0011.code-workspace'
    }

    It 'rejects conflicting highest-sprint folder bindings' {
      foreach ($item in @(
        @{ File = 'Overview.Sprint0011.code-workspace'; Folder = 'first' }
        @{ File = 'Overview.Sprint.0011.code-workspace'; Folder = 'other' }
      )) {
        @{
          folders = @(@{ path = $item.Folder })
          developers = @()
          sprintEphemeral = @{ sprintNumber = '0011' }
        } | ConvertTo-Json -Depth 6 | Set-Content -LiteralPath (Join-Path $script:selectionRoot $item.File)
      }
      { Set-SprintBoundaryUserProfiles -ATAPUtilitiesRoot $script:utilRoot -ATAPIACRoot $script:iacRoot -GitRoot $script:selectionRoot -WhatIf -Confirm:$false } |
        Should -Throw '*Conflicting overview bindings*'
    }

    It 'rejects invalid highest metadata without selecting an older valid sprint' {
      foreach ($item in @(
        @{ File = 'Overview.Sprint0010.code-workspace'; Number = '0010' }
        @{ File = 'Overview.Sprint0011.code-workspace'; Number = '0009' }
      )) {
        @{
          folders = @()
          developers = @()
          sprintEphemeral = @{ sprintNumber = $item.Number }
        } | ConvertTo-Json -Depth 6 | Set-Content -LiteralPath (Join-Path $script:selectionRoot $item.File)
      }
      { Set-SprintBoundaryUserProfiles -ATAPUtilitiesRoot $script:utilRoot -ATAPIACRoot $script:iacRoot -GitRoot $script:selectionRoot -WhatIf -Confirm:$false } |
        Should -Throw '*Invalid highest sprint overview*'
    }

    It 'does not fall back to a valid older sprint when the highest JSON is malformed' {
      @{
        folders = @()
        developers = @()
        sprintEphemeral = @{ sprintNumber = '0010' }
      } | ConvertTo-Json -Depth 6 | Set-Content -LiteralPath (Join-Path $script:selectionRoot 'Overview.Sprint0010.code-workspace')
      '{ invalid json' | Set-Content -LiteralPath (Join-Path $script:selectionRoot 'Overview.Sprint0011.code-workspace')
      { Set-SprintBoundaryUserProfiles -ATAPUtilitiesRoot $script:utilRoot -ATAPIACRoot $script:iacRoot -GitRoot $script:selectionRoot -WhatIf -Confirm:$false } |
        Should -Throw
    }
  }

}
