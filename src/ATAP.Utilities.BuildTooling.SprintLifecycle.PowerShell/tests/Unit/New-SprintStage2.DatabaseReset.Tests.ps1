BeforeAll {
  function global:Confirm-WorktreeGitPointerOwnership { [CmdletBinding(SupportsShouldProcess)] param([string]$WorktreePath) [PSCustomObject]@{ Verified = $true; Repaired = $false } }
  # Task 15.208: isolate login maintenance from the host Task Scheduler.
  function global:Set-SprintLoginScheduledTaskTarget {
    [CmdletBinding(SupportsShouldProcess)]
    param([string]$Boundary, [string]$ATAPUtilitiesRoot, [string]$GitRoot,
      [string]$LoginScriptPath, [string[]]$WorktreePaths, [switch]$CheckOnly)
    [PSCustomObject]@{ Ok = $true; Boundary = $Boundary; SelectionMode = 'SprintDefault';
      TargetPath = $LoginScriptPath; TargetHash = 'fixture'; Planned = [bool]$WhatIfPreference;
      Changed = $false; Tasks = @(); Rollback = @{ Attempted = $false; Succeeded = $true; Failures = @() }; Failures = @() }
  }
  $script:priorModuleAutoLoad = $global:PSModuleAutoLoadingPreference
  $global:PSModuleAutoLoadingPreference = 'None'
  Remove-Module 'ATAP.Utilities.BuildTooling.SprintLifecycle.PowerShell' -Force -ErrorAction SilentlyContinue
  if (-not (Get-Command Write-PSFMessage -ErrorAction SilentlyContinue)) {
    function global:Write-PSFMessage { param([Parameter(ValueFromRemainingArguments = $true)]$Rest) }
  }

  $script:stubbedFunctionNames = @(
    'Set-SprintLoginScheduledTaskTarget'
    'Confirm-WorktreeGitPointerOwnership'
    'Assert-GitAvailable',
    'gh',
    'git',
    'Set-WorktreeJunctions',
    'Initialize-DownstreamSprintFromSharedVSCode',
    'Initialize-SprintAIAdapters',
    'Invoke-SprintAIAdapterLifecycle',
    'Set-SprintBoundaryContext',
    'Set-ClaudeSettingsSymlink',
    'Set-PowerShell7ProfileSymlink',
    'Set-UserSettingsSymlink',
    'Get-SprintTaskRepositoryNames',
    'Initialize-ATAPConfigurationGlobals',
    'Set-BuildMasterSprintVariables',
    'Set-SprintBuildMasterPathVariables',
    'New-SprintBitwardenSecrets',
    'Reset-SprintDatabases',
    'New-DeveloperSqlServerInstances',
    'New-OverviewSprintWorkspace',
    'Build-AIInstructionsPerRepository'
  )

  function global:Assert-GitAvailable {
    $global:stage2DatabaseResetCalls.Add('Assert-GitAvailable') | Out-Null
  }

  function global:gh {
    $global:stage2DatabaseResetCalls.Add('gh') | Out-Null
    $global:LASTEXITCODE = 0
    'https://github.com/owner/ATAP.Utilities/issues/321'
  }

  function global:git {
    $global:stage2DatabaseResetCalls.Add("git:$($args -join ' ')") | Out-Null
    $addIndex = [Array]::IndexOf($args, 'add')
    if ($addIndex -ge 0 -and $args.Count -gt ($addIndex + 1)) {
      New-Item -ItemType Directory -Path $args[$addIndex + 1] -Force | Out-Null
    }
    $global:LASTEXITCODE = 0
    ''
  }

  function global:Set-WorktreeJunctions {
    $global:stage2DatabaseResetCalls.Add('Set-WorktreeJunctions') | Out-Null
    [PSCustomObject]@{ Success = $true; JunctionsCreated = 3; Errors = @() }
  }

  function global:Initialize-DownstreamSprintFromSharedVSCode {
    $global:stage2DatabaseResetCalls.Add('Initialize-DownstreamSprintFromSharedVSCode') | Out-Null
  }

  function global:Initialize-SprintAIAdapters {
    $global:stage2DatabaseResetCalls.Add('Initialize-SprintAIAdapters') | Out-Null
  }

  # New-SprintStage2 now invokes the generic lifecycle once after all worktrees
  # exist. Keep this fixture isolated while preserving its successful contract.
  function global:Invoke-SprintAIAdapterLifecycle {
    [CmdletBinding(SupportsShouldProcess = $true)]
    param(
      [string]$Boundary,
      [string]$TargetRoot,
      [string]$SharedVSCodeWorktreePath,
      [switch]$FixtureMode,
      [switch]$AllowUserGlobalWrite,
      [switch]$CheckpointConfirmed,
      [string]$EvidenceRoot,
      [switch]$OmitSprintWorktrees
    )
    [PSCustomObject]@{ DriftClean = $true; Results = @(); ChangedCount = 0; Idempotent = $true }
  }

  # Task 12.2.b: New-SprintStage2 provisions each worktree via the single Start
  # entry point. Healthy recording fake so the stage continues into the
  # database-reset steps under test.
  function global:Set-SprintBoundaryContext {
    [CmdletBinding(SupportsShouldProcess = $true)]
    param(
      [string]$Boundary, [string]$SharedVSCodeWorktreePath, [string[]]$WorktreePaths = @(),
      [string]$TemplateRef, [string]$Profile, [string[]]$JunctionFolderNames,
      [string[]]$StableJunctionFolderNames, [string]$GitRoot,
      [switch]$SkipSharedVSCodeSettings, [switch]$SkipProfileSymlinks, [switch]$SkipLoginScheduledTasks,
      [switch]$AllowUserGlobalWrite, [switch]$CheckpointConfirmed, [switch]$SkipAIAdapterLifecycle,
      [string]$EvidenceRoot
    )
    $global:stage2DatabaseResetCalls.Add('Set-SprintBoundaryContext') | Out-Null
    [PSCustomObject]@{
      Boundary = $Boundary; DryRun = $false; Concerns = @(); Errors = @()
      PerWorktree = @(foreach ($wt in $WorktreePaths) {
        [PSCustomObject]@{
          WorktreePath = $wt; StableRepoPath = $null
          JunctionsRetargeted = $true; ContextRetargeted = $true
          AISettingsProcessed = $true; AISettingsDriftClean = $true
          JunctionError = $null; ContextError = $null; AdapterError = $null; Error = $null
        }
      })
    }
  }

  function global:Set-ClaudeSettingsSymlink {
    $global:stage2DatabaseResetCalls.Add('Set-ClaudeSettingsSymlink') | Out-Null
  }

  function global:Set-PowerShell7ProfileSymlink {
    [CmdletBinding(SupportsShouldProcess = $true)]
    param(
      [string]$ATAPUtilitiesRoot,
      [string]$ATAPIACRoot
    )
    $global:stage2DatabaseResetCalls.Add('Set-PowerShell7ProfileSymlink') | Out-Null
    [PSCustomObject]@{
      Ok       = $true
      Failures = @()
    }
  }

  function global:Set-UserSettingsSymlink {
    $global:stage2DatabaseResetCalls.Add('Set-UserSettingsSymlink') | Out-Null
  }

  function global:Get-SprintTaskRepositoryNames {
    param($TasksContent, $ExcludeRepos)
    $global:stage2DatabaseResetCalls.Add('Get-SprintTaskRepositoryNames') | Out-Null
    , @('ATAP.Utilities')
  }

  function global:Initialize-ATAPConfigurationGlobals {
    [CmdletBinding(SupportsShouldProcess = $true)]
    param([string]$RepositoryRoot)

    $global:stage2DatabaseResetCalls.Add('Initialize-ATAPConfigurationGlobals') | Out-Null
    if (-not ($global:configRootKeys -is [hashtable]) -or $global:configRootKeys.Count -eq 0) {
      $global:configRootKeys = @{ DatabasesCollectionConfigRootKey = 'Databases' }
    }
    if (-not ($global:settings -is [hashtable]) -or $global:settings.Count -eq 0) {
      $global:settings = @{
        Databases = @{
          ATAPUtilities = @{
            DatabaseHost     = 'localhost'
            ConnectionMethod = 'tcp'
          }
        }
      }
    }

    [PSCustomObject]@{
      Initialized         = $true
      ConfigRootKeysCount = $global:configRootKeys.Count
      SettingsCount       = $global:settings.Count
    }
  }

  function global:Set-BuildMasterSprintVariables {
    param($SprintNumber, $Username, $SprintBranchNames, $Applications, $RepositoryApplicationMap, $BuildMasterBaseUrl, [switch]$WhatIf)
    $global:stage2DatabaseResetCalls.Add('Set-BuildMasterSprintVariables') | Out-Null
    [PSCustomObject]@{ variablesSet = @('SprintNumber'); errors = @() }
  }

  function global:New-SprintBitwardenSecrets {
    $global:stage2DatabaseResetCalls.Add('New-SprintBitwardenSecrets') | Out-Null
    @([PSCustomObject]@{ Name = 'connection-string-secret'; Created = $true })
  }

  function global:Set-SprintBuildMasterPathVariables {
    param($RepositoryRoots, $BuildMasterBaseUrl, [switch]$WhatIf, [switch]$Confirm)
    [PSCustomObject]@{ variablesSet = @(); variablesUnchanged = @(); errors = @() }
  }

  function global:Reset-SprintDatabases {
    [CmdletBinding(SupportsShouldProcess = $true)]
    param(
      [string]$DatabaseHost,
      [string]$ConnectionMethod,
      [string]$RepositoryRoot,
      [string]$ProvisioningScriptsPath
    )
    $global:stage2DatabaseResetCalls.Add('Reset-SprintDatabases') | Out-Null
    $global:stage2DatabaseResetParameters = @{}
    foreach ($key in $PSBoundParameters.Keys) {
      $global:stage2DatabaseResetParameters[$key] = $PSBoundParameters[$key]
    }
    @(
      [PSCustomObject]@{ instanceName = 'Devtester'; database = 'ATAPUtilities'; reset = $true; migrated = $true; error = $null }
      [PSCustomObject]@{ instanceName = 'Exptester'; database = 'ATAPUtilities'; reset = $true; migrated = $true; error = $null }
    )
  }

  function global:New-DeveloperSqlServerInstances {
    $global:stage2DatabaseResetCalls.Add('New-DeveloperSqlServerInstances') | Out-Null
    throw 'New-SprintStage2 must not call New-DeveloperSqlServerInstances.'
  }

  function global:Build-AIInstructionsPerRepository {
    [CmdletBinding(SupportsShouldProcess = $true)]
    param([string]$WorktreeRoot, [string]$WorkspacePath)
    $global:stage2DatabaseResetCalls.Add('Build-AIInstructionsPerRepository') | Out-Null
    [PSCustomObject]@{
      Success                = $true
      WorkspacePath          = $WorkspacePath
      RepositoriesDiscovered = 1
      Builders               = [PSCustomObject]@{}
      Errors                 = @()
    }
  }

  function global:New-OverviewSprintWorkspace {
    [CmdletBinding(SupportsShouldProcess = $true)]
    param(
      [int]$SprintNumber,
      [string]$GitRoot,
      [string]$DeveloperUsername,
      [string]$BuildMasterBaseUrl,
      [string]$ProGetBaseUrl
    )
    $global:stage2DatabaseResetCalls.Add('New-OverviewSprintWorkspace') | Out-Null
    $sprintText = '{0:D4}' -f $SprintNumber
    $outputPath = Join-Path $GitRoot ("OverviewSprint{0}.code-workspace" -f $sprintText)
    $workspace = [PSCustomObject]@{
      folders = @([PSCustomObject]@{ path = "ATAP.Utilities-wt-1-Sprint-$sprintText-work-items" })
    }
    Set-Content -LiteralPath $outputPath -Value ($workspace | ConvertTo-Json -Depth 10) -Encoding UTF8
    [PSCustomObject]@{
      OutputWorkspacePath = $outputPath
      SprintNumber        = $sprintText
      FolderCount         = 1
    }
  }

  . "$PSScriptRoot\..\..\private\Confirm-WorktreeGitPointerOwnership.ps1"
  . "$PSScriptRoot\..\..\public\New-SprintStage2Result.ps1"
  . "$PSScriptRoot\..\..\public\New-SprintStage2.ps1"
}

AfterAll {
  $global:PSModuleAutoLoadingPreference = $script:priorModuleAutoLoad
  foreach ($name in $script:stubbedFunctionNames) {
    Remove-Item -Path "Function:\$name" -Force -ErrorAction SilentlyContinue
  }
  Remove-Variable -Name stage2DatabaseResetCalls -Scope Global -Force -ErrorAction SilentlyContinue
  Remove-Variable -Name stage2DatabaseResetParameters -Scope Global -Force -ErrorAction SilentlyContinue
}

Describe 'New-SprintStage2 database reset wiring' -Tag 'Unit' {
  BeforeEach {
    Mock Confirm-WorktreeGitPointerOwnership { [PSCustomObject]@{ Verified = $true; Repaired = $false } }
    Mock Set-SprintLoginScheduledTaskTarget { [PSCustomObject]@{ Ok = $true; Planned = [bool]$WhatIfPreference; Changed = $false; Tasks = @(); Failures = @() } }
    $script:priorWhatIf = $WhatIfPreference
    $WhatIfPreference = $false
    $global:stage2DatabaseResetCalls = [System.Collections.Generic.List[string]]::new()
    $global:stage2DatabaseResetParameters = @{}
    $script:tempGitRoot = Join-Path ([System.IO.Path]::GetTempPath()) "stage2_dbreset_$([guid]::NewGuid().ToString('N'))"
    # Working evidence is caller-bound and must sit outside any repository worktree.
    $script:evidenceRoot = Join-Path $script:tempGitRoot 'Stage2Evidence'
    $repoPath = Join-Path $script:tempGitRoot 'ATAP.Utilities'
    New-Item -ItemType Directory -Path (Join-Path $repoPath '.git') -Force | Out-Null

    $script:tasksPath = Join-Path $script:tempGitRoot 'TASKS.md'
    Set-Content -LiteralPath $script:tasksPath -Encoding UTF8 -Value @(
      '- [ ] **Task 8.2** [ATAP.Utilities] - Test database reset wiring'
    )

    $script:stage1 = [PSCustomObject]@{
      nextSprintNumber = '0008'
      sharedVSCode     = @{
        issueNumber  = '123'
        branchName   = '123-Sprint-0008-work-items'
        worktreePath = (Join-Path $script:tempGitRoot 'SharedVSCode-wt-123-Sprint-0008-work-items')
      }
      planning         = @{
        worktreePath = (Join-Path $script:tempGitRoot '_Planning-wt-456-Sprint-0008-work-items')
      }
    }

    $script:oldConfigRootKeys = $global:configRootKeys
    $script:oldSettings = $global:settings
    $global:configRootKeys = @{ DatabasesCollectionConfigRootKey = 'Databases' }
    $global:settings = @{
      Databases = @{
        ATAPUtilities = @{
          DatabaseHost     = 'localhost'
          ConnectionMethod = 'tcp'
        }
      }
    }

    Mock -CommandName Get-Service -MockWith {
      [PSCustomObject]@{ Name = $Name; Status = 'Running' }
    } -ParameterFilter { $Name -like 'MSSQL$*' }
  }

  AfterEach {
    $WhatIfPreference = $script:priorWhatIf
    $global:configRootKeys = $script:oldConfigRootKeys
    $global:settings = $script:oldSettings
    Remove-Item -LiteralPath $script:tempGitRoot -Recurse -Force -ErrorAction SilentlyContinue
  }

  It 'sets BuildMaster variables from the declared map and the sprint worktrees' {
    Mock Set-BuildMasterSprintVariables { [PSCustomObject]@{ variablesSet = @('App/SprintNumber'); skippedRepositories = @(); errors = @() } }
    Mock Set-SprintBuildMasterPathVariables { [PSCustomObject]@{ variablesSet = @('App/SourcePath'); variablesUnchanged = @(); errors = @('missing path') } }

    $result = New-SprintStage2 `
      -Stage1Result $script:stage1 `
      -TasksFilePath $script:tasksPath `
      -GitRoot $script:tempGitRoot `
      -EvidenceRoot $script:evidenceRoot `
      -Owner 'owner' `
      -SkipPowerShellProfileRetarget `
      -SkipDatabaseReset `
      -Confirm:$false `
      -WhatIf:$false

    $worktree = Join-Path $script:tempGitRoot 'ATAP.Utilities-wt-321-Sprint-0008-work-items'
    Should -Invoke Set-BuildMasterSprintVariables -Times 1 -Exactly -ParameterFilter {
      $RepositoryApplicationMap['ATAP.Utilities'] -contains 'ATAPUtilitiesDatabase' -and
      $RepositoryApplicationMap.ContainsKey('Ace') -and $Applications -contains 'ATAP.Utilities'
    }
    Should -Invoke Set-SprintBuildMasterPathVariables -Times 1 -Exactly -ParameterFilter {
      $RepositoryRoots['ATAP.Utilities'] -eq $worktree
    }
    $result | ConvertTo-Json -Depth 6 | Should -Match 'App/SourcePath'
    $result | ConvertTo-Json -Depth 6 | Should -Match 'missing path'
  }

  It 'uses Reset-SprintDatabases and returns per-database reset results' -Tag 'PromotedModuleHostSensitive' {
    $result = New-SprintStage2 `
      -Stage1Result $script:stage1 `
      -TasksFilePath $script:tasksPath `
      -GitRoot $script:tempGitRoot -EvidenceRoot $script:evidenceRoot `
      -Owner 'owner' `
      -SkipPowerShellProfileRetarget `
      -Confirm:$false `
      -WhatIf:$false

    if (-not $WhatIfPreference) {
      $global:stage2DatabaseResetCalls | Should -Contain 'Reset-SprintDatabases'
      $global:stage2DatabaseResetCalls | Should -Not -Contain 'New-DeveloperSqlServerInstances'
      $global:stage2DatabaseResetParameters['RepositoryRoot'] |
        Should -Be (Join-Path $script:tempGitRoot 'ATAP.Utilities-wt-321-Sprint-0008-work-items')
      $global:stage2DatabaseResetParameters['ProvisioningScriptsPath'] |
        Should -Be (Join-Path $script:tempGitRoot 'ATAP.Utilities-wt-321-Sprint-0008-work-items\src\ATAP.Utilities.DatabaseManagement\SharedSQL')
      $global:stage2DatabaseResetParameters['Confirm'] | Should -BeFalse
      $result.infrastructure.PSObject.Properties.Name | Should -Contain 'databaseResets'
      $result.infrastructure.PSObject.Properties.Name | Should -Not -Contain 'databaseInstances'
      $result.infrastructure.databaseResets.Count | Should -Be 2
      $result.infrastructure.databaseResetError | Should -BeNullOrEmpty
    } else {
      $global:stage2DatabaseResetCalls | Should -Not -Contain 'Reset-SprintDatabases'
      $result.infrastructure.databaseResets | Should -BeNullOrEmpty
    }
  }

  It 'fails before downstream side effects when required SQL Server instances are missing' {
    Mock -CommandName Get-Service -MockWith { $null } -ParameterFilter { $Name -like 'MSSQL$*' }

    {
      New-SprintStage2 `
        -Stage1Result $script:stage1 `
        -TasksFilePath $script:tasksPath `
        -GitRoot $script:tempGitRoot -EvidenceRoot $script:evidenceRoot `
        -Owner 'owner' `
        -SkipPowerShellProfileRetarget `
        -Confirm:$false `
        -WhatIf:$false
    } | Should -Throw -ExpectedMessage '*developer onboarding SQL Server instance setup*'

    $global:stage2DatabaseResetCalls | Should -Not -Contain 'gh'
    $global:stage2DatabaseResetCalls | Should -Not -Contain 'Reset-SprintDatabases'
    $global:stage2DatabaseResetCalls | Should -Not -Contain 'New-DeveloperSqlServerInstances'
  }

  It 'bootstraps missing configuration globals before Stage 2 side effects' -Tag 'PromotedModuleHostSensitive' {
    $global:configRootKeys = $null
    $global:settings = $null

    $result = New-SprintStage2 `
      -Stage1Result $script:stage1 `
      -TasksFilePath $script:tasksPath `
      -GitRoot $script:tempGitRoot -EvidenceRoot $script:evidenceRoot `
      -Owner 'owner' `
      -SkipDatabaseReset `
      -SkipPowerShellProfileRetarget `
      -Confirm:$false `
      -WhatIf:$false

    if (-not $WhatIfPreference) {
      $databaseCollectionKey = $global:configRootKeys['DatabasesCollectionConfigRootKey']
      $databaseCollectionKey | Should -Not -BeNullOrEmpty
      $global:settings.ContainsKey($databaseCollectionKey) | Should -BeTrue
    } else {
      $global:stage2DatabaseResetCalls | Should -Not -Contain 'Initialize-ATAPConfigurationGlobals'
    }
    $result.infrastructure.databaseResets | Should -BeNullOrEmpty
  }

  It 'skips the SQL instance guard and reset when SkipDatabaseReset is supplied' {
    Mock -CommandName Get-Service -MockWith { $null } -ParameterFilter { $Name -like 'MSSQL$*' }

    {
      New-SprintStage2 `
        -Stage1Result $script:stage1 `
        -TasksFilePath $script:tasksPath `
        -GitRoot $script:tempGitRoot -EvidenceRoot $script:evidenceRoot `
        -Owner 'owner' `
        -SkipDatabaseReset `
        -SkipPowerShellProfileRetarget `
        -Confirm:$false `
        -WhatIf:$false
    } | Should -Not -Throw

    $global:stage2DatabaseResetCalls | Should -Not -Contain 'Reset-SprintDatabases'
  }

  It 'provisions IncludeRepos entries that are absent from task-board markers' {
    New-Item -ItemType Directory -Path (Join-Path $script:tempGitRoot 'ATAP.IAC\.git') -Force | Out-Null

    $result = New-SprintStage2 `
      -Stage1Result $script:stage1 `
      -TasksFilePath $script:tasksPath `
      -GitRoot $script:tempGitRoot -EvidenceRoot $script:evidenceRoot `
      -Owner 'owner' `
      -IncludeRepos 'ATAP.IAC' `
      -SkipDatabaseReset `
      -SkipPowerShellProfileRetarget `
      -Confirm:$false

    $result.repoResults.repoName | Should -Contain 'ATAP.Utilities'
    $result.repoResults.repoName | Should -Contain 'ATAP.IAC'
    $result.repoResults.Count | Should -Be 2
  }

  It 'maintains login once with the successful Utilities result despite profile skip' {
    Mock Set-SprintLoginScheduledTaskTarget { [PSCustomObject]@{ Ok = $true; Planned = $false; Changed = $false; Failures = @() } }
    Mock Set-SprintBoundaryContext {
      if (-not $SkipLoginScheduledTasks) { throw 'Internal provisioning must skip global login maintenance.' }
      [PSCustomObject]@{ PerWorktree = @([PSCustomObject]@{
          JunctionsRetargeted = $true; ContextError = $null; AdapterError = $null
        }); Errors = @() }
    }
    $result = New-SprintStage2 -Stage1Result $script:stage1 -TasksFilePath $script:tasksPath -GitRoot $script:tempGitRoot -EvidenceRoot $script:evidenceRoot `
      -Owner 'owner' -SkipDatabaseReset -SkipPowerShellProfileRetarget -Confirm:$false
    $result.infrastructure.loginScheduledTaskError | Should -BeNullOrEmpty
    $result.infrastructure.loginScheduledTasks.Ok | Should -BeTrue
    Should -Invoke Set-SprintLoginScheduledTaskTarget -Times 1 -ParameterFilter {
      $Boundary -eq 'Start' -and $ATAPUtilitiesRoot -eq (Join-Path $script:tempGitRoot 'ATAP.Utilities-wt-321-Sprint-0008-work-items') -and
      -not $PesterBoundParameters.ContainsKey('LoginScriptPath')
    }
    Should -Invoke Set-SprintBoundaryContext -Times 1 -ParameterFilter { $SkipLoginScheduledTasks }
  }

  It 'surfaces helper pair failure in Stage2 infrastructure while preserving the structured result' {
    Mock Set-SprintLoginScheduledTaskTarget { [PSCustomObject]@{ Ok = $false; Failures = @('readback mismatch'); Rollback = @{ Attempted = $true; Succeeded = $false } } }
    $result = New-SprintStage2 -Stage1Result $script:stage1 -TasksFilePath $script:tasksPath -GitRoot $script:tempGitRoot -EvidenceRoot $script:evidenceRoot `
      -Owner 'owner' -SkipDatabaseReset -SkipPowerShellProfileRetarget -LoginScriptPath (Join-Path $script:tempGitRoot 'Development/LoginScript.ps1') -Confirm:$false
    $result.infrastructure.loginScheduledTaskError | Should -Match 'readback mismatch'
    $result.infrastructure.loginScheduledTasks.Rollback.Succeeded | Should -BeFalse
    Should -Invoke Set-SprintLoginScheduledTaskTarget -Times 1 -ParameterFilter { $PesterBoundParameters.ContainsKey('LoginScriptPath') }
  }

  It 'reports zero candidates before global maintenance when no downstream repository is selected' {
    Mock Get-SprintTaskRepositoryNames { @() }
    $result = New-SprintStage2 -Stage1Result $script:stage1 -TasksFilePath $script:tasksPath -GitRoot $script:tempGitRoot -EvidenceRoot $script:evidenceRoot `
      -Owner 'owner' -SkipDatabaseReset -SkipPowerShellProfileRetarget -Confirm:$false
    $result.infrastructure.loginScheduledTaskError | Should -Match 'found 0'
    $result.repoResults | Should -BeNullOrEmpty
    Should -Invoke Set-SprintLoginScheduledTaskTarget -Times 0
    $global:stage2DatabaseResetCalls | Should -Not -Contain 'Set-BuildMasterSprintVariables'
  }
}
