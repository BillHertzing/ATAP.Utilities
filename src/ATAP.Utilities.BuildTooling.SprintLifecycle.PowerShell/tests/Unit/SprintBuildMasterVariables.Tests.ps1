#Requires -Version 7.0

BeforeAll {
  $script:moduleRoot = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
  . (Join-Path $script:moduleRoot 'private/Get-SprintBuildMasterApplicationMap.ps1')
  . (Join-Path $script:moduleRoot 'private/Set-SprintBuildMasterPathVariables.ps1')
  . (Join-Path $script:moduleRoot 'public/Invoke-SprintEndInfrastructureCleanup.ps1')

  function Write-PSFMessage { param($FunctionName, $ModuleName, $Level, $Message, $Tag) }
  function Set-BuildMasterApplicationVariables {
    [CmdletBinding(SupportsShouldProcess)]
    param([string]$ApplicationName, [hashtable]$Variables, [string]$BuildMasterBaseUrl)
    throw 'Unmocked BuildMaster write.'
  }
  function Clear-BuildMasterSprintVariables {
    [CmdletBinding(SupportsShouldProcess)]
    param([hashtable]$RepositoryApplicationMap)
    throw 'Unmocked BuildMaster write.'
  }
  function Set-SprintLoginScheduledTaskTarget {
    [CmdletBinding(SupportsShouldProcess)]
    param($Boundary, $GitRoot, $WorktreePaths, $LoginScriptPath, [switch]$CheckOnly)
  }
  function Test-SprintInfrastructureHealth { param($BuildMasterAdminApiKeySecretName) }
  function Get-DbaDatabase { [CmdletBinding()] param($SqlInstance, $Database, [switch]$EnableException) }
  function Remove-SprintDatabases {
    [CmdletBinding(SupportsShouldProcess)]
    param([string[]]$DeveloperNames, [string[]]$InstanceNames, [string[]]$Databases, [switch]$Force)
  }
  function Set-SprintBoundaryContext {
    [CmdletBinding(SupportsShouldProcess)]
    param($EvidenceRoot, $Boundary, $SharedVSCodeWorktreePath, $GitRoot, $WorktreePaths, [switch]$SkipLoginScheduledTasks, $ProfiledRemotingPolicy)
  }

  function New-FixtureRepository {
    param([string]$Root)
    $runnerDirectory = Join-Path $Root 'src/ATAP.Utilities.BuildTooling.BuildMaster/Plans'
    New-Item -ItemType Directory -Path $runnerDirectory -Force | Out-Null
    Set-Content -LiteralPath (Join-Path $runnerDirectory 'Invoke-ApplicationReleaseStage.ps1') -Value ''
    $Root
  }
}

Describe 'Sprint BuildMaster application map' -Tag 'Unit' {
  BeforeAll {
    Mock Write-PSFMessage {}
    $script:map = Get-SprintBuildMasterApplicationMap
  }

  It 'maps the Database application with ATAP.Utilities' {
    $script:map.RepositoryApplicationMap['ATAP.Utilities'] | Should -Contain 'ATAPUtilitiesDatabase'
  }

  It 'keys the Ace applications by the repository folder Ace' {
    $script:map.RepositoryApplicationMap.ContainsKey('Ace') | Should -BeTrue
    $script:map.RepositoryApplicationMap.ContainsKey('AceCommander') | Should -BeFalse
    @($script:map.RepositoryApplicationMap['Ace'] | Sort-Object) | Should -Be @(
      'AceCommander', 'AceCommander-Build', 'AceCommander-ReleaseBundle', 'AceOutpost-ApplicationRelease', 'AceOutpost-Build')
  }

  It 'declares every path variable for an application in the map' {
    $applications = @($script:map.RepositoryApplicationMap.Values | ForEach-Object { $_ })
    foreach ($spec in $script:map.PathVariables) { $applications | Should -Contain $spec.Application }
  }

  It 'never declares signing inputs' {
    $script:map.PathVariables.Variable | Should -Not -Contain 'SignToolPath'
    $script:map.PathVariables.Variable | Should -Not -Contain 'AuthenticodeApprovalPath'
  }
}

Describe 'Set-SprintBuildMasterPathVariables' -Tag 'Unit' {
  BeforeEach {
    $script:utilities = New-FixtureRepository (Join-Path $TestDrive 'ATAP.Utilities-wt-1')
    $script:ace = New-FixtureRepository (Join-Path $TestDrive 'Ace-wt-2')
    $script:writes = @{}
    Mock Write-PSFMessage {}
    Mock Set-BuildMasterApplicationVariables {
      $script:writes[$ApplicationName] = $Variables
      [pscustomobject]@{ Changed = @($Variables.Keys | ForEach-Object { "$ApplicationName/$_" }); Unchanged = @(); Errors = @() }
    }
  }

  It 'points each variable at the worktree of the repository it follows' {
    $result = Set-SprintBuildMasterPathVariables -RepositoryRoots @{ 'ATAP.Utilities' = $script:utilities; 'Ace' = $script:ace }

    $result.errors.Count | Should -Be 0
    $result.variablesSet.Count | Should -Be 12
    $script:writes['ATAPUtilitiesDatabase']['SourcePath'] | Should -Be $script:utilities
    $script:writes['AceCommander']['SourcePath'] | Should -Be $script:ace
    $script:writes['AceOutpost-Build']['SourcePath'] | Should -Be $script:ace
    $script:writes['AceOutpost-Build']['BuildToolingSourcePath'] | Should -Be $script:utilities
    $script:writes['AceOutpost-ApplicationRelease']['ApplicationReleaseRunner'] |
      Should -Be (Join-Path $script:utilities 'src\ATAP.Utilities.BuildTooling.BuildMaster\Plans\Invoke-ApplicationReleaseStage.ps1')
    $script:writes.ContainsKey('AceCommander-ReleaseBundle') | Should -BeFalse
  }

  It 'leaves variables of a repository outside the sprint alone' {
    Set-SprintBuildMasterPathVariables -RepositoryRoots @{ 'Ace' = $script:ace } | Out-Null

    $script:writes.ContainsKey('ATAP.Utilities-CSharp') | Should -BeFalse
    $script:writes['AceCommander-Build'].Keys | Should -Be @('SourcePath')
  }

  It 'reports a missing path and does not write it' {
    $result = Set-SprintBuildMasterPathVariables -RepositoryRoots @{ 'Ace' = (Join-Path $TestDrive 'gone') }

    $result.errors.Count | Should -Be 3
    Should -Invoke Set-BuildMasterApplicationVariables -Times 0 -Exactly
  }

  It 'writes nothing under WhatIf' {
    $result = Set-SprintBuildMasterPathVariables -RepositoryRoots @{ 'Ace' = (Join-Path $TestDrive 'not-yet-created') } -WhatIf

    $result.errors.Count | Should -Be 0
    Should -Invoke Set-BuildMasterApplicationVariables -Times 0 -Exactly
  }

  It 'carries errors returned or thrown by the BuildMaster writer' {
    Mock Set-BuildMasterApplicationVariables {
      if ($ApplicationName -eq 'AceCommander') { throw 'refused' }
      [pscustomobject]@{ Changed = @(); Unchanged = @(); Errors = @("failed $ApplicationName") }
    }

    $result = Set-SprintBuildMasterPathVariables -RepositoryRoots @{ 'Ace' = $script:ace }

    $result.errors.Count | Should -Be 3
    ($result.errors -join ' ') | Should -Match 'refused'
  }
}

Describe 'SprintEnd returns BuildMaster variables to the stable worktrees' -Tag 'Unit' {
  BeforeEach {
    $script:gitRoot = Join-Path $TestDrive 'git'
    New-FixtureRepository (Join-Path $script:gitRoot 'ATAP.Utilities') | Out-Null
    New-FixtureRepository (Join-Path $script:gitRoot 'Ace') | Out-Null
    $script:parameters = @{
      GitRoot = $script:gitRoot; EvidenceRoot = (Join-Path $TestDrive 'evidence')
      BuildMasterAdminApiKeySecretName = 'fixture'; Apply = $true; Confirm = $false; DeveloperNames = @('WHERTZING')
    }
    $script:writes = @{}
    Mock Write-PSFMessage {}
    Mock Set-SprintLoginScheduledTaskTarget { [pscustomobject]@{ Ok = $true } }
    Mock Test-SprintInfrastructureHealth { [pscustomobject]@{ AllOk = $true; Failures = @() } }
    Mock Get-DbaDatabase { }
    Mock Remove-SprintDatabases {
      foreach ($instance in @('DevWHERTZING', 'ExpWHERTZING')) {
        foreach ($database in @('ATAPUtilities', 'AceCommander')) {
          [pscustomobject]@{ instanceName = $instance; database = $database; instanceReady = $true; dropped = $true; skipped = $false; dryRun = $false; error = $null }
        }
      }
    }
    Mock Clear-BuildMasterSprintVariables { [pscustomobject]@{ variablesCleared = @('fixture'); errors = @() } }
    Mock Set-SprintBoundaryContext { [pscustomobject]@{ Errors = @() } }
    Mock Set-BuildMasterApplicationVariables {
      $script:writes[$ApplicationName] = $Variables
      [pscustomobject]@{ Changed = @(); Unchanged = @(); Errors = @() }
    }
  }

  It 'clears sprint variables for every mapped application and repoints paths' {
    $result = Invoke-SprintEndInfrastructureCleanup @script:parameters

    $result.Ok | Should -BeTrue
    Should -Invoke Clear-BuildMasterSprintVariables -Times 1 -Exactly -ParameterFilter {
      $RepositoryApplicationMap['ATAP.Utilities'] -contains 'ATAPUtilitiesDatabase' -and
      $RepositoryApplicationMap['Ace'] -contains 'AceOutpost-Build'
    }
    $script:writes['ATAPUtilitiesDatabase']['SourcePath'] | Should -Be (Join-Path $script:gitRoot 'ATAP.Utilities')
    $script:writes['AceCommander']['SourcePath'] | Should -Be (Join-Path $script:gitRoot 'Ace')
  }

  It 'fails and keeps the boundary when a path variable cannot be set' {
    Mock Set-BuildMasterApplicationVariables { [pscustomobject]@{ Changed = @(); Unchanged = @(); Errors = @('refused') } }

    $result = Invoke-SprintEndInfrastructureCleanup @script:parameters

    $result.Ok | Should -BeFalse
    ($result.Failures -join ' ') | Should -Match 'BuildMasterPathVariables'
    Should -Invoke Set-SprintBoundaryContext -Times 0 -Exactly
  }

  It 'does not repoint paths when clearing the sprint variables fails' {
    Mock Clear-BuildMasterSprintVariables { [pscustomobject]@{ variablesCleared = @(); errors = @('delete failed') } }

    $result = Invoke-SprintEndInfrastructureCleanup @script:parameters

    $result.Ok | Should -BeFalse
    Should -Invoke Set-BuildMasterApplicationVariables -Times 0 -Exactly
  }
}
