# SC-0236 regression: Set-WorktreeJunctions' junction SOURCE SCAN must be filtered
# by -SourceRepoFolderNames at Start, not just the dev-redirect via
# -DevSourceRepoFolderNames. Without it, any junction physically present in a
# downstream stable repo (e.g. a stale .claude/.github junction) would be
# recreated unfiltered in the new sprint worktree. Also guards against the
# stale @('.claude', '.github', '.vscode') JunctionFolderNames default regressing.
# See _generated/Task-12.2-investigation-findings.md.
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
  Remove-Module 'ATAP.Utilities.BuildTooling.SprintLifecycle.PowerShell' -Force -ErrorAction SilentlyContinue
  $script:priorModuleAutoLoad = $global:PSModuleAutoLoadingPreference
  $global:PSModuleAutoLoadingPreference = 'None'

  if (-not (Get-Command Write-PSFMessage -ErrorAction SilentlyContinue)) {
    function global:Write-PSFMessage { param([Parameter(ValueFromRemainingArguments = $true)]$Rest) }
  }

  $script:stubbedFunctionNames = @(
    'Set-SprintLoginScheduledTaskTarget'
    'Assert-GitAvailable',
    'Confirm-WorktreeGitPointerOwnership',
    'gh',
    'git',
    'Set-WorktreeJunctions',
    'Initialize-DownstreamSprintFromSharedVSCode',
    'Invoke-SprintAIAdapterLifecycle',
    'Set-PowerShell7ProfileSymlink',
    'Set-UserSettingsSymlink',
    'Get-SprintTaskRepositoryNames',
    'Initialize-ATAPConfigurationGlobals',
    'Set-BuildMasterSprintVariables',
    'Set-SprintBuildMasterPathVariables',
    'Reset-SprintDatabases',
    'New-OverviewSprintWorkspace',
    'Build-AIInstructionsPerRepository'
  )

  function global:Assert-GitAvailable { }
  function global:Confirm-WorktreeGitPointerOwnership {
    [PSCustomObject]@{ Verified = $true; Repaired = $false }
  }

  function global:gh {
    $global:LASTEXITCODE = 0
    'https://github.com/owner/ATAP.Utilities/issues/321'
  }

  function global:git {
    $addIndex = [Array]::IndexOf($args, 'add')
    if ($addIndex -ge 0 -and $args.Count -gt ($addIndex + 1)) {
      $worktreePath = $args[$addIndex + 1]
      New-Item -ItemType Directory -Path $worktreePath -Force | Out-Null
      Set-Content -LiteralPath (Join-Path $worktreePath '.git') `
        -Value 'gitdir: C:\fixture\worktrees\test' -NoNewline
    }
    $global:LASTEXITCODE = 0
    ''
  }

  function global:Set-WorktreeJunctions {
    param(
      [string]$SourceRepoPath,
      [string]$WorktreePath,
      [string]$DevSourceRepoPath,
      [string[]]$DevSourceRepoFolderNames,
      [string[]]$SourceRepoFolderNames
    )
    $global:stage2JunctionCalls.Add([PSCustomObject]@{
        SourceRepoFolderNames = $SourceRepoFolderNames
      }) | Out-Null
    $global:stage2CallOrder.Add('junctions') | Out-Null
    [PSCustomObject]@{ Success = $true; JunctionsCreated = 3; Errors = @() }
  }

  function global:Initialize-DownstreamSprintFromSharedVSCode { }
  function global:Invoke-SprintAIAdapterLifecycle {
    [CmdletBinding(SupportsShouldProcess = $true)]
    param([string]$Boundary, [string]$TargetRoot, [string]$SharedVSCodeWorktreePath, [switch]$FixtureMode, [switch]$AllowUserGlobalWrite, [switch]$CheckpointConfirmed, [string]$EvidenceRoot, [switch]$OmitSprintWorktrees)
    $global:stage2CallOrder.Add('render') | Out-Null
    $global:stage2AdapterLifecycleCalls.Add([PSCustomObject]@{
        Boundary              = $Boundary
        TargetRoot            = $TargetRoot
        SharedVSCodeWorktreePath = $SharedVSCodeWorktreePath
        AllowUserGlobalWrite  = [bool]$AllowUserGlobalWrite
        CheckpointConfirmed   = [bool]$CheckpointConfirmed
        OmitSprintWorktrees   = [bool]$OmitSprintWorktrees
      }) | Out-Null
    [PSCustomObject]@{ DriftClean = $true; Results = @(); ChangedCount = 0 }
  }
  function global:Set-PowerShell7ProfileSymlink {
    [CmdletBinding(SupportsShouldProcess = $true)]
    param([string]$ATAPUtilitiesRoot, [string]$ATAPIACRoot)
    $global:stage2CallOrder.Add('profile-symlink') | Out-Null
    [PSCustomObject]@{ Ok = $true; Failures = @() }
  }
  function global:Set-UserSettingsSymlink { }

  function global:Get-SprintTaskRepositoryNames {
    param($TasksContent, $ExcludeRepos)
    , @('ATAP.Utilities')
  }

  function global:Initialize-ATAPConfigurationGlobals {
    [CmdletBinding(SupportsShouldProcess = $true)]
    param([string]$RepositoryRoot)
    if (-not ($global:configRootKeys -is [hashtable]) -or $global:configRootKeys.Count -eq 0) {
      $global:configRootKeys = @{ DatabasesCollectionConfigRootKey = 'Databases' }
    }
    if (-not ($global:settings -is [hashtable]) -or $global:settings.Count -eq 0) {
      $global:settings = @{ Databases = @{ ATAPUtilities = @{ DatabaseHost = 'localhost'; ConnectionMethod = 'tcp' } } }
    }
    [PSCustomObject]@{ Initialized = $true }
  }

  function global:Set-BuildMasterSprintVariables {
    [PSCustomObject]@{ variablesSet = @('SprintNumber'); errors = @() }
  }

  function global:Set-SprintBuildMasterPathVariables {
    [PSCustomObject]@{ variablesSet = @(); variablesUnchanged = @(); errors = @() }
  }

  function global:Reset-SprintDatabases {
    [CmdletBinding(SupportsShouldProcess = $true)]
    param([string]$DatabaseHost, [string]$ConnectionMethod, [string]$RepositoryRoot, [string]$ProvisioningScriptsPath)
    @()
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
    $sprintText = '{0:D4}' -f $SprintNumber
    $outputPath = Join-Path $GitRoot ("OverviewSprint{0}.code-workspace" -f $sprintText)
    $ws = [PSCustomObject]@{
      folders = @(
        [PSCustomObject]@{ path = "_Planning-wt-456-Sprint-$sprintText-work-items" }
        [PSCustomObject]@{ path = "ATAP.Utilities-wt-321-Sprint-$sprintText-work-items" }
      )
    }
    Set-Content -LiteralPath $outputPath -Value ($ws | ConvertTo-Json -Depth 10) -Encoding UTF8
    [PSCustomObject]@{ OutputWorkspacePath = $outputPath; SprintNumber = $sprintText; FolderCount = 2 }
  }

  function global:Build-AIInstructionsPerRepository {
    [CmdletBinding(SupportsShouldProcess = $true)]
    param([string]$WorktreeRoot, [string]$WorkspacePath)
    [PSCustomObject]@{
      Success                = $true
      WorkspacePath          = $WorkspacePath
      RepositoriesDiscovered = 2
      Builders               = [PSCustomObject]@{}
      Errors                 = @()
    }
  }

  . "$PSScriptRoot\..\..\public\New-SprintStage2Result.ps1"
  # Task 12.2.b: New-SprintStage2 delegates per-worktree provisioning to the
  # single Start entry point. Dot-source the REAL Set-SprintBoundaryContext so
  # the SC-0236 assertions still flow end-to-end into the Set-WorktreeJunctions
  # stub through the consolidated code path.
  . "$PSScriptRoot\..\..\public\Set-SprintBoundaryContext.ps1"
  . "$PSScriptRoot\..\..\public\New-SprintStage2.ps1"
}

AfterAll {
  foreach ($name in $script:stubbedFunctionNames) {
    Remove-Item -Path "Function:\$name" -Force -ErrorAction SilentlyContinue
  }
  $global:PSModuleAutoLoadingPreference = $script:priorModuleAutoLoad
}

Describe 'New-SprintStage2 junction scan scope (SC-0236)' -Tag 'Unit', 'PromotedModuleHostSensitive' {
  BeforeEach {
    Mock Set-SprintLoginScheduledTaskTarget { [PSCustomObject]@{ Ok = $true; Planned = [bool]$WhatIfPreference; Changed = $false; Tasks = @(); Failures = @() } }
    $global:stage2JunctionCalls = [System.Collections.Generic.List[object]]::new()
    $global:stage2CallOrder = [System.Collections.Generic.List[string]]::new()
    $global:stage2AdapterLifecycleCalls = [System.Collections.Generic.List[object]]::new()

    $script:tempGitRoot = Join-Path ([System.IO.Path]::GetTempPath()) "stage2_junctionscope_$([guid]::NewGuid().ToString('N'))"
    # Live runs require an absolute EvidenceRoot outside every repository worktree.
    $script:evidenceRoot = Join-Path $script:tempGitRoot 'Evidence'
    $repoPath = Join-Path $script:tempGitRoot 'ATAP.Utilities'
    New-Item -ItemType Directory -Path (Join-Path $repoPath '.git') -Force | Out-Null

    $script:tasksPath = Join-Path $script:tempGitRoot 'TASKS.md'
    Set-Content -LiteralPath $script:tasksPath -Encoding UTF8 -Value @(
      '- [ ] **Task 9.1** [ATAP.Utilities] - Test junction scope wiring'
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
    $global:settings = @{ Databases = @{ ATAPUtilities = @{ DatabaseHost = 'localhost'; ConnectionMethod = 'tcp' } } }
  }

  AfterEach {
    $global:configRootKeys = $script:oldConfigRootKeys
    $global:settings = $script:oldSettings
    Remove-Item -LiteralPath $script:tempGitRoot -Recurse -Force -ErrorAction SilentlyContinue
    Remove-Variable -Name stage2JunctionCalls -Scope Global -Force -ErrorAction SilentlyContinue
    Remove-Variable -Name stage2CallOrder -Scope Global -Force -ErrorAction SilentlyContinue
    Remove-Variable -Name stage2AdapterLifecycleCalls -Scope Global -Force -ErrorAction SilentlyContinue
  }

  It 'Passes -SourceRepoFolderNames matching JunctionFolderNames (default .vscode only)' {
    New-SprintStage2 `
      -Stage1Result $script:stage1 `
      -TasksFilePath $script:tasksPath `
      -GitRoot $script:tempGitRoot `
      -Owner 'owner' `
      -EvidenceRoot $script:evidenceRoot `
      -SkipDatabaseReset `
      -SkipPowerShellProfileRetarget `
      -Confirm:$false | Out-Null

    $global:stage2JunctionCalls | Should -HaveCount 1
    (@($global:stage2JunctionCalls[0].SourceRepoFolderNames) -join ',') | Should -Be '.vscode'
  }

  It 'An explicit JunctionFolderNames override flows through to the source scan too' {
    New-SprintStage2 `
      -Stage1Result $script:stage1 `
      -TasksFilePath $script:tasksPath `
      -GitRoot $script:tempGitRoot `
      -Owner 'owner' `
      -EvidenceRoot $script:evidenceRoot `
      -JunctionFolderNames @('.claude', '.github', '.vscode') `
      -SkipDatabaseReset `
      -SkipPowerShellProfileRetarget `
      -Confirm:$false | Out-Null

    $global:stage2JunctionCalls | Should -HaveCount 1
    @($global:stage2JunctionCalls[0].SourceRepoFolderNames) | Should -Contain '.claude'
  }

  It 'Provisions through the single Start entry point with junctions strictly before the adapter render (Task 12.2.b)' {
    New-SprintStage2 `
      -Stage1Result $script:stage1 `
      -TasksFilePath $script:tasksPath `
      -GitRoot $script:tempGitRoot `
      -Owner 'owner' `
      -EvidenceRoot $script:evidenceRoot `
      -SkipDatabaseReset `
      -SkipPowerShellProfileRetarget `
      -Confirm:$false | Out-Null

    @($global:stage2CallOrder) | Should -Contain 'junctions'
    @($global:stage2CallOrder) | Should -Contain 'render'
    $global:stage2CallOrder.IndexOf('junctions') | Should -BeLessThan $global:stage2CallOrder.IndexOf('render')
  }

  It 'registers user-global adapters once after all worktrees exist and forwards both confirmation gates' {
    New-SprintStage2 `
      -Stage1Result $script:stage1 `
      -TasksFilePath $script:tasksPath `
      -GitRoot $script:tempGitRoot `
      -Owner 'owner' `
      -EvidenceRoot $script:evidenceRoot `
      -AllowUserGlobalWrite `
      -CheckpointConfirmed `
      -SkipDatabaseReset `
      -SkipPowerShellProfileRetarget `
      -Confirm:$false | Out-Null

    $userGlobalCalls = @($global:stage2AdapterLifecycleCalls | Where-Object {
        $_.Boundary -eq 'Start' -and $_.TargetRoot -eq $script:stage1.sharedVSCode.worktreePath
      })
    $userGlobalCalls | Should -HaveCount 1
    $userGlobalCalls[0].SharedVSCodeWorktreePath | Should -Be $script:stage1.sharedVSCode.worktreePath
    $userGlobalCalls[0].AllowUserGlobalWrite | Should -BeTrue
    $userGlobalCalls[0].CheckpointConfirmed | Should -BeTrue

    $projectCalls = @($global:stage2AdapterLifecycleCalls | Where-Object {
        $_.TargetRoot -ne $script:stage1.sharedVSCode.worktreePath
      })
    $projectCalls | Should -HaveCount 1
    $projectCalls[0].AllowUserGlobalWrite | Should -BeFalse
    $projectCalls[0].CheckpointConfirmed | Should -BeFalse
  }
}
