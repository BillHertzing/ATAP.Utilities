BeforeAll {
  # Task 15.208: isolate login maintenance from the host Task Scheduler.
  function global:Set-SprintLoginScheduledTaskTarget {
    [CmdletBinding(SupportsShouldProcess)]
    param([string]$Boundary, [string]$ATAPUtilitiesRoot, [string]$GitRoot,
      [string]$LoginScriptPath, [string[]]$WorktreePaths, [switch]$CheckOnly)
    [PSCustomObject]@{ Ok = $true; Boundary = $Boundary; SelectionMode = 'SprintDefault';
      TargetPath = $LoginScriptPath; TargetHash = 'fixture'; Planned = [bool]$WhatIfPreference;
      Changed = $false; Tasks = @(); Rollback = @{ Attempted = $false; Succeeded = $true; Failures = @() }; Failures = @() }
  }
  if (-not (Get-Command Write-PSFMessage -ErrorAction SilentlyContinue)) {
    function global:Write-PSFMessage { param([Parameter(ValueFromRemainingArguments = $true)]$Rest) }
  }

  # K04: single tracking list for every external command the dry-run stubs
  # receive. Created before the dot-source so any load-time side effect would be
  # recorded; the stubs also throw, since none of them may run during DryRun.
  $global:dryRunExternalCalls = [System.Collections.Generic.List[string]]::new()
  $script:dryRunStubbedFunctionNames = @(
    'Set-SprintLoginScheduledTaskTarget'
    'Assert-GitAvailable'
    'gh'
    'git'
    'Set-WorktreeJunctions'
    'Initialize-DownstreamSprintFromSharedVSCode'
    'Initialize-SprintAIAdapters'
    'Set-SprintBoundaryContext'
    'Set-ClaudeSettingsSymlink'
    'Set-PowerShell7ProfileSymlink'
    'Set-UserSettingsSymlink'
    'Get-SprintTaskRepositoryNames'
    'Initialize-ATAPConfigurationGlobals'
    'New-DeveloperSqlServerInstances'
    'Reset-SprintDatabases'
    'Set-BuildMasterSprintVariables'
    'New-SprintBitwardenSecrets'
    'Build-AIInstructionsPerRepository'
  )
  $script:dryRunOriginalFunctions = @{}
  foreach ($name in $script:dryRunStubbedFunctionNames) {
    $existing = Get-Command -Name $name -CommandType Function -ErrorAction SilentlyContinue
    if ($existing) {
      $script:dryRunOriginalFunctions[$name] = $existing.ScriptBlock
    }
  }

  function global:Assert-GitAvailable {
    $global:dryRunExternalCalls.Add('Assert-GitAvailable') | Out-Null
    throw 'Assert-GitAvailable should not be called during DryRun.'
  }

  function global:gh {
    $global:dryRunExternalCalls.Add('gh') | Out-Null
    throw 'gh should not be called during DryRun.'
  }

  function global:git {
    $global:dryRunExternalCalls.Add('git') | Out-Null
    throw 'git should not be called during DryRun.'
  }

  function global:Set-WorktreeJunctions {
    $global:dryRunExternalCalls.Add('Set-WorktreeJunctions') | Out-Null
    throw 'Set-WorktreeJunctions should not be called during DryRun.'
  }

  function global:Initialize-DownstreamSprintFromSharedVSCode {
    $global:dryRunExternalCalls.Add('Initialize-DownstreamSprintFromSharedVSCode') | Out-Null
    throw 'Initialize-DownstreamSprintFromSharedVSCode should not be called during DryRun.'
  }

  function global:Initialize-SprintAIAdapters {
    $global:dryRunExternalCalls.Add('Initialize-SprintAIAdapters') | Out-Null
    throw 'Initialize-SprintAIAdapters should not be called during DryRun.'
  }

  # Task 12.2.b: Stage 1/2 provision worktrees via the single Start entry point.
  # ShouldProcess-guarded, so it must never run during DryRun.
  function global:Set-SprintBoundaryContext {
    $global:dryRunExternalCalls.Add('Set-SprintBoundaryContext') | Out-Null
    throw 'Set-SprintBoundaryContext should not be called during DryRun.'
  }

  function global:Get-SprintHistoryReconstruction {
    [PSCustomObject]@{
      LastCompletedSprintNumber = 6
      Warnings                  = @()
    }
  }

  # Required by the Stage 2 autoload-or-throw contract (FSS-11). These are guarded
  # by ShouldProcess so they never run during DryRun; the throwing body is a canary
  # if that ever changes.
  function global:Set-ClaudeSettingsSymlink {
    $global:dryRunExternalCalls.Add('Set-ClaudeSettingsSymlink') | Out-Null
    throw 'Set-ClaudeSettingsSymlink should not be called during DryRun.'
  }

  function global:Set-PowerShell7ProfileSymlink {
    $global:dryRunExternalCalls.Add('Set-PowerShell7ProfileSymlink') | Out-Null
    throw 'Set-PowerShell7ProfileSymlink should not be called during DryRun.'
  }

  function global:Set-UserSettingsSymlink {
    $global:dryRunExternalCalls.Add('Set-UserSettingsSymlink') | Out-Null
    throw 'Set-UserSettingsSymlink should not be called during DryRun.'
  }

  # Repo discovery is pure text parsing (no external side effect) and runs even in
  # DryRun, so this stub returns the repo list rather than throwing.
  function global:Get-SprintTaskRepositoryNames {
    param($TasksContent, $ExcludeRepos)
    , @('ATAP.Utilities')
  }

  function global:Initialize-ATAPConfigurationGlobals {
    [CmdletBinding(SupportsShouldProcess = $true)]
    param([string]$RepositoryRoot)

    $global:dryRunExternalCalls.Add('Initialize-ATAPConfigurationGlobals') | Out-Null
    $global:configRootKeys = @{ DatabasesCollectionConfigRootKey = 'Databases' }
    $global:settings = @{
      Databases = @{
        ATAPUtilities = @{
          DatabaseHost     = 'localhost'
          ConnectionMethod = 'tcp'
        }
      }
    }
    [PSCustomObject]@{
      Initialized         = $true
      ConfigRootKeysCount = 1
      SettingsCount       = 1
    }
  }

  function global:New-DeveloperSqlServerInstances {
    $global:dryRunExternalCalls.Add('New-DeveloperSqlServerInstances') | Out-Null
    throw 'New-DeveloperSqlServerInstances should not be called during DryRun.'
  }

  function global:Reset-SprintDatabases {
    $global:dryRunExternalCalls.Add('Reset-SprintDatabases') | Out-Null
    throw 'Reset-SprintDatabases should not be called during DryRun.'
  }

  function global:Set-BuildMasterSprintVariables {
    $global:dryRunExternalCalls.Add('Set-BuildMasterSprintVariables') | Out-Null
    throw 'Set-BuildMasterSprintVariables should not be called during DryRun.'
  }

  function global:New-SprintBitwardenSecrets {
    $global:dryRunExternalCalls.Add('New-SprintBitwardenSecrets') | Out-Null
    throw 'New-SprintBitwardenSecrets should not be called during DryRun.'
  }

  function global:Build-AIInstructionsPerRepository {
    $global:dryRunExternalCalls.Add('Build-AIInstructionsPerRepository') | Out-Null
    throw 'Build-AIInstructionsPerRepository should not be called during DryRun.'
  }

  # Dot-source the function definitions. Defining the functions must not execute
  # any Stage 1 / Stage 2 work.
  . "$PSScriptRoot\..\..\public\New-SprintStage1.ps1"
  . "$PSScriptRoot\..\..\public\New-SprintStage2Result.ps1"
  . "$PSScriptRoot\..\..\public\New-SprintStage2.ps1"

  # K04: freeze the set of external calls observed up to and including the
  # dot-source. The first test below asserts this stayed empty.
  $script:callsObservedAtLoad = @($global:dryRunExternalCalls)
}

AfterAll {
  foreach ($name in $script:dryRunStubbedFunctionNames) {
    Remove-Item -Path "Function:\$name" -Force -ErrorAction SilentlyContinue
  }
  Remove-Variable -Name dryRunExternalCalls -Scope Global -Force -ErrorAction SilentlyContinue
}

Describe 'New-SprintStage dry-run support' -Tag 'Unit', 'PromotedModuleHostSensitive' {
  BeforeEach {
    Mock Set-SprintLoginScheduledTaskTarget { [PSCustomObject]@{ Ok = $true; Planned = [bool]$WhatIfPreference; Changed = $false; Tasks = @(); Failures = @() } }
    $global:dryRunExternalCalls.Clear()
    $script:tempGitRoot = Join-Path ([System.IO.Path]::GetTempPath()) "sprint_dryrun_$([guid]::NewGuid().ToString('N'))"
    New-Item -ItemType Directory -Path $script:tempGitRoot -Force | Out-Null
  }

  AfterEach {
    Remove-Item -LiteralPath $script:tempGitRoot -Recurse -Force -ErrorAction SilentlyContinue
  }

  It 'dot-sourcing the Stage scripts triggers no external commands at load time (K04)' {
    Get-Command New-SprintStage1 -CommandType Function -ErrorAction SilentlyContinue |
      Should -Not -BeNullOrEmpty
    $script:callsObservedAtLoad | Should -BeNullOrEmpty -Because (
      'loading the function files must only define the functions. ' +
      "Commands observed during dot-source: $($script:callsObservedAtLoad -join ', ')"
    )
  }

  It 'previews Stage 1 without external side effects' {
    $result = New-SprintStage1 -GitRoot $script:tempGitRoot -Owner 'owner' -SprintNumber '0007' -DryRun

    $result.nextSprintNumber | Should -Be '0007'
    $result.previousSprintNumber | Should -Be '0006'
    $result.dryRun | Should -BeTrue
    $result.sharedVSCode.issueNumber | Should -Be 'DRYRUN'
    $result.sharedVSCode.branchName | Should -Be 'DRYRUN-Sprint-0007-work-items'
    $result.sharedVSCode.worktreePath | Should -Be (Join-Path $script:tempGitRoot 'SharedVSCode-wt-DRYRUN-Sprint-0007-work-items')
    $result.sharedVSCode.created | Should -BeFalse
    $result.planning.issueNumber | Should -Be 'DRYRUN'
    $result.planning.branchName | Should -Be 'DRYRUN-Sprint-0007-work-items'
    $result.planning.worktreePath | Should -Be (Join-Path $script:tempGitRoot '_Planning-wt-DRYRUN-Sprint-0007-work-items')
    $result.planning.created | Should -BeFalse
    $result.planning.junctionsCreated | Should -BeFalse
    $global:dryRunExternalCalls.Count | Should -Be 0
  }

  It 'takes the root, the owner and the shared primary-role folder from the settings (Stage 1 dry run)' {
    $boxRoot = Join-Path $script:tempGitRoot 'Box'
    $repos = Join-Path $script:tempGitRoot 'Repos'
    New-Item -ItemType Directory -Path $repos, (Join-Path $boxRoot $env:USERNAME) -Force | Out-Null
    $oldConfigRootKeys = $global:configRootKeys
    $oldSettings = $global:settings
    $oldEnvironment = [Environment]::GetEnvironmentVariable('GitRoot', 'Process')
    try {
      [Environment]::SetEnvironmentVariable('GitRoot', $null, 'Process')
      $global:configRootKeys = @{ DropboxBasePathConfigRootKey = 'DropboxBasePath' }
      $global:settings = @{ GitRoot = $repos; DropboxBasePath = $boxRoot }

      $result = New-SprintStage1 -Owner 'owner' -SprintNumber '0007' -DryRun
      $result.gitRoot | Should -Be $repos
      $result.sharedVSCode.worktreePath | Should -Be (Join-Path $repos 'SharedVSCode-wt-DRYRUN-Sprint-0007-work-items')
      $result.primaryRoleStatePath | Should -Be (Join-Path $boxRoot "$env:USERNAME\ATAP\ParityState")
      $result.primaryRoleStateError | Should -BeNullOrEmpty

      $global:settings.Remove('DropboxBasePath')
      $result = New-SprintStage1 -Owner 'owner' -SprintNumber '0007' -DryRun
      $result.primaryRoleStatePath | Should -BeNullOrEmpty
      $result.primaryRoleStateError | Should -Match 'DropboxBasePathConfigRootKey'

      $global:settings = $null
      { New-SprintStage1 -Owner 'owner' -SprintNumber '0007' -DryRun } | Should -Throw '*No folder was guessed*'
      $global:dryRunExternalCalls.Count | Should -Be 0
    } finally {
      $global:configRootKeys = $oldConfigRootKeys
      $global:settings = $oldSettings
      [Environment]::SetEnvironmentVariable('GitRoot', $oldEnvironment, 'Process')
    }
  }

  It 'uses the settings of the host in a dry run, like in a real start' {
    if (-not (Get-Command -Name 'Get-PVal' -ErrorAction SilentlyContinue)) {
      Set-ItResult -Skipped -Because 'Get-PVal is not available'
      return
    }
    $oldSettings = $global:settings
    $oldEnvironment = [Environment]::GetEnvironmentVariable('GitHubOwner', 'Process')
    try {
      [Environment]::SetEnvironmentVariable('GitHubOwner', $null, 'Process')
      $global:settings = @{ GitRoot = $script:tempGitRoot; GitHubOwner = 'owner-from-settings' }

      $stage1 = New-SprintStage1 -GitRoot $script:tempGitRoot -SprintNumber '0007' -DryRun
      $stage1.owner | Should -Be 'owner-from-settings'
    } finally {
      $global:settings = $oldSettings
      [Environment]::SetEnvironmentVariable('GitHubOwner', $oldEnvironment, 'Process')
    }
  }

  It 'previews Stage 2 without downstream side effects' {
    $tasksPath = Join-Path $script:tempGitRoot 'TASKS.md'
    Set-Content -LiteralPath $tasksPath -Encoding UTF8 -Value @(
      '- [ ] **Task 7.99** [ATAP.Utilities] [Junior] - Test dry run'
    )

    $stage1 = [PSCustomObject]@{
      nextSprintNumber = '0007'
      sharedVSCode     = @{
        issueNumber  = 'DRYRUN'
        branchName   = 'DRYRUN-Sprint-0007-work-items'
        worktreePath = (Join-Path $script:tempGitRoot 'SharedVSCode-wt-DRYRUN-Sprint-0007-work-items')
      }
      planning         = @{
        worktreePath = (Join-Path $script:tempGitRoot '_Planning-wt-DRYRUN-Sprint-0007-work-items')
      }
    }

    $result = New-SprintStage2 -Stage1Result $stage1 -TasksFilePath $tasksPath -GitRoot $script:tempGitRoot -Owner 'owner' -DryRun

    $result.repoResults.Count | Should -Be 1
    $result.dryRun | Should -BeTrue
    $result.repoResults[0].repoName | Should -Be 'ATAP.Utilities'
    $result.repoResults[0].issueNumber | Should -Be 'DRYRUN'
    $result.repoResults[0].branchName | Should -Be 'DRYRUN-Sprint-0007-work-items'
    $result.repoResults[0].worktreePath | Should -Be (Join-Path $script:tempGitRoot 'ATAP.Utilities-wt-DRYRUN-Sprint-0007-work-items')
    $result.repoResults[0].created | Should -BeFalse
    $result.repoResults[0].dryRun | Should -BeTrue
    $result.infrastructure.buildMasterVariablesSet.Count | Should -Be 0
    # connectionStrings field removed (SC-0172 / FSS-30): sprint start creates no secrets.
    $result.infrastructure.PSObject.Properties.Name | Should -Not -Contain 'connectionStrings'
    $result.infrastructure.databaseResets.Count | Should -Be 0
    $global:dryRunExternalCalls.Count | Should -Be 0
  }

  It 'resolves the Tasks.SprintNNNN.md default produced by Stage 1' {
    $planningWorktreePath = Join-Path $script:tempGitRoot '_Planning-wt-DRYRUN-Sprint-0007-work-items'
    New-Item -ItemType Directory -Path $planningWorktreePath -Force | Out-Null
    Set-Content -LiteralPath (Join-Path $planningWorktreePath 'Tasks.Sprint0007.md') -Encoding UTF8 -Value @(
      '- [ ] **Task 7.99** [ATAP.Utilities] [Junior] - Test current sprint filename'
    )

    $stage1 = [PSCustomObject]@{
      nextSprintNumber = '0007'
      sharedVSCode     = @{
        issueNumber  = 'DRYRUN'
        branchName   = 'DRYRUN-Sprint-0007-work-items'
        worktreePath = (Join-Path $script:tempGitRoot 'SharedVSCode-wt-DRYRUN-Sprint-0007-work-items')
      }
      planning         = @{
        worktreePath = $planningWorktreePath
      }
    }

    $result = New-SprintStage2 -Stage1Result $stage1 -GitRoot $script:tempGitRoot -Owner 'owner' -DryRun

    $result.repoResults.Count | Should -Be 1
    $result.repoResults[0].repoName | Should -Be 'ATAP.Utilities'
    $global:dryRunExternalCalls.Count | Should -Be 0
  }

  It 'bootstraps missing configuration globals before the SQL instance guard' {
    $tasksPath = Join-Path $script:tempGitRoot 'TASKS.md'
    Set-Content -LiteralPath $tasksPath -Encoding UTF8 -Value @(
      '- [ ] **Task 7.99** [ATAP.Utilities] [Junior] - Test no-profile guard'
    )

    $stage1 = [PSCustomObject]@{
      nextSprintNumber = '0007'
      sharedVSCode     = @{
        issueNumber  = '123'
        branchName   = '123-Sprint-0007-work-items'
        worktreePath = (Join-Path $script:tempGitRoot 'SharedVSCode-wt-123-Sprint-0007-work-items')
      }
      planning         = @{
        worktreePath = (Join-Path $script:tempGitRoot '_Planning-wt-456-Sprint-0007-work-items')
      }
    }

    $oldConfigRootKeys = $global:configRootKeys
    $oldSettings = $global:settings
    try {
      $global:configRootKeys = $null
      $global:settings = $null
      Mock -CommandName Get-Service -MockWith { $null } -ParameterFilter { $Name -like 'MSSQL$*' }

      {
        New-SprintStage2 `
          -Stage1Result $stage1 `
          -TasksFilePath $tasksPath `
          -GitRoot $script:tempGitRoot `
          -Owner 'owner' `
          -EvidenceRoot (Join-Path $script:tempGitRoot 'Evidence') `
          -SkipPowerShellProfileRetarget
      } | Should -Throw -ExpectedMessage '*developer onboarding SQL Server instance setup*'

      $global:dryRunExternalCalls | Should -Contain 'Initialize-ATAPConfigurationGlobals'
      $global:dryRunExternalCalls | Should -Not -Contain 'gh'
      $global:configRootKeys['DatabasesCollectionConfigRootKey'] | Should -Be 'Databases'
      $global:settings.ContainsKey('Databases') | Should -BeTrue
    } finally {
      $global:configRootKeys = $oldConfigRootKeys
      $global:settings = $oldSettings
    }
  }
}
