BeforeAll {
  Get-Module -Name 'ATAP.Utilities.BuildTooling.PowerShell' -All |
    Remove-Module -Force -ErrorAction SilentlyContinue
  Get-Module -Name 'ATAP.Utilities.BuildTooling.SprintLifecycle.PowerShell' -All |
    Remove-Module -Force -ErrorAction SilentlyContinue
  $script:parentModuleRoot = Join-Path $PSScriptRoot '..' '..' '..' 'ATAP.Utilities.BuildTooling.PowerShell'
  . (Join-Path $script:parentModuleRoot 'private\Set-UserSettingsSymlink.ps1')
  . (Join-Path $script:parentModuleRoot 'public\Set-PowerShell7ProfileSymlink.ps1')
  Set-Item -LiteralPath 'Function:\global:Set-UserSettingsSymlink' -Value ${function:Set-UserSettingsSymlink}
  Set-Item -LiteralPath 'Function:\global:Set-PowerShell7ProfileSymlink' -Value ${function:Set-PowerShell7ProfileSymlink}
  # Import the module from THIS worktree (tests/Unit -> module root) so the test
  # exercises the worktree's source rather than a stable-repo copy on PSModulePath.
  $script:rootModulePath = Join-Path $PSScriptRoot '..' '..' 'ATAP.Utilities.BuildTooling.SprintLifecycle.PowerShell.psm1'
  Import-Module $script:rootModulePath -Force
}

Describe 'Set-SprintBoundaryContext [public]' {
  BeforeAll {
    $script:gitRoot = Join-Path ([IO.Path]::GetTempPath()) "sbc_test_$([guid]::NewGuid().ToString('N'))"
    New-Item -ItemType Directory -Path $script:gitRoot -Force | Out-Null
    $script:evidenceRoot = Join-Path $script:gitRoot 'AdapterEvidence'
    $script:previousGitConfigGlobal = $env:GIT_CONFIG_GLOBAL
    $env:GIT_CONFIG_GLOBAL = Join-Path $script:gitRoot 'isolated-global.gitconfig'
    Set-Content -LiteralPath $env:GIT_CONFIG_GLOBAL -Value ''

    # Stable repo + sprint worktree + a workspace file inside the worktree.
    $script:repoName  = 'ATAP.Utilities'
    $script:stableRepo = Join-Path $script:gitRoot $script:repoName
    New-Item -ItemType Directory -Path $script:stableRepo -Force | Out-Null

    $script:worktree = Join-Path $script:gitRoot "$($script:repoName)-wt-100-Sprint-0007-work-items"
    New-Item -ItemType Directory -Path $script:worktree -Force | Out-Null
    $script:wsFile = Join-Path $script:worktree 'Test.code-workspace'
    @{ folders = @(@{ path = '.' }) } | ConvertTo-Json | Set-Content -Path $script:wsFile -Encoding UTF8

    $script:svSprint = Join-Path $script:gitRoot 'SharedVSCode-wt-42-Sprint-0007-work-items'
    New-Item -ItemType Directory -Path $script:svSprint -Force | Out-Null
    $script:svStable = Join-Path $script:gitRoot 'SharedVSCode'
    New-Item -ItemType Directory -Path $script:svStable -Force | Out-Null
  }

  AfterAll {
    $env:GIT_CONFIG_GLOBAL = $script:previousGitConfigGlobal
    # The fixture lives in the system temporary directory, not in a repository, so remove it.
    if ($script:gitRoot -and (Test-Path -LiteralPath $script:gitRoot)) {
      Remove-Item -LiteralPath $script:gitRoot -Recurse -Force -ErrorAction SilentlyContinue
    }
  }

  BeforeEach {
    Mock -ModuleName ATAP.Utilities.BuildTooling.SprintLifecycle.PowerShell Resolve-SprintParityStatePath { 'X:\Box\user\ATAP\ParityState' }
    Mock -ModuleName ATAP.Utilities.BuildTooling.SprintLifecycle.PowerShell Set-AIAgentMemoryJunction { [pscustomobject]@{ Success = $true; Skipped = $false; MemoryRoot = $script:gitRoot; Errors = @() } }
    Mock -ModuleName ATAP.Utilities.BuildTooling.SprintLifecycle.PowerShell Set-SprintLoginScheduledTaskTarget { [PSCustomObject]@{ Ok = $true; Planned = $false; Changed = $false; Tasks = @(); Failures = @() } }
    Mock -ModuleName ATAP.Utilities.BuildTooling.SprintLifecycle.PowerShell Set-WorktreeJunctions { [PSCustomObject]@{ Success = $true; Errors = @() } }
    Mock -ModuleName ATAP.Utilities.BuildTooling.SprintLifecycle.PowerShell Initialize-DownstreamSprintFromSharedVSCode { }
    Mock -ModuleName ATAP.Utilities.BuildTooling.SprintLifecycle.PowerShell Reset-DownstreamToSharedVSCodeMain { }
    Mock -ModuleName ATAP.Utilities.BuildTooling.SprintLifecycle.PowerShell Set-UserSettingsSymlink { [PSCustomObject]@{ Ok = $true; Planned = $false; Changed = $false } }
    Mock -ModuleName ATAP.Utilities.BuildTooling.SprintLifecycle.PowerShell Set-ClaudeSettingsSymlink { }
    Mock -ModuleName ATAP.Utilities.BuildTooling.SprintLifecycle.PowerShell Invoke-SprintAIAdapterLifecycle {
      [PSCustomObject]@{ DriftClean = $true; Results = @(); ChangedCount = 0; Idempotent = $true; UserGlobalIntentLedgerPath = 'intent.json' }
    }
    Mock -ModuleName ATAP.Utilities.BuildTooling.SprintLifecycle.PowerShell Set-PowerShell7ProfileSymlink {
      [PSCustomObject]@{ Ok = $true; Failures = @(); Links = @(); DryRun = $false }
    }
    Mock -ModuleName ATAP.Utilities.BuildTooling.SprintLifecycle.PowerShell Set-SprintOwnedGitSafeDirectory {
      [PSCustomObject]@{ Success = $true; SelectedPaths = @($WorktreePaths); Added = @(); Removed = @(); Unchanged = @(); Before = @(); After = @() }
    }
    Mock -ModuleName ATAP.Utilities.BuildTooling.SprintLifecycle.PowerShell Set-SprintBoundaryUserProfiles {
      [PSCustomObject]@{
        Ok = $true
        Profiles = @(
          [PSCustomObject]@{ Kind = 'Developer'; Identity = 'alice'; Succeeded = $true; Error = $null; Warning = $null; ProfilePath = 'C:\Users\alice\Documents\PowerShell\profile.ps1'; SourcePath = 'C:\Profiles\CurrentUserAllHostsV7CoreProfile.ps1' },
          [PSCustomObject]@{ Kind = 'ServiceAccount'; Identity = 'SvcBuildmaster'; Succeeded = $true; Error = $null; Warning = $null; ProfilePath = 'C:\Users\SvcBuildmaster\Documents\PowerShell\profile.ps1'; SourcePath = 'C:\Profiles\ProfileForServiceAccountUsers.ps1' }
        )
        Warnings = @()
        Failures = @()
      }
    }
    Mock -ModuleName ATAP.Utilities.BuildTooling.SprintLifecycle.PowerShell Get-ProfiledRemotingBoundaryState {
      [PSCustomObject]@{
        ConfigurationName = 'ATAP.PS7.Profiled'
        CommandAvailable = $true
        ProbeSucceeded = $true
        ConfigurationCount = 0
        RemotingSurfacePresent = $false
        ManagedConfigurationPresent = $false
        ManagedRegistryPresent = $false
        ManagedMarkerPresent = $false
        ManagedEndpointStatePresent = $false
        ManagedMarkerPath = $null
        ProbeError = $null
      }
    }
    Mock -ModuleName ATAP.Utilities.BuildTooling.SprintLifecycle.PowerShell Register-ProfiledRemotingEndpoint {
      [PSCustomObject]@{ Ok = $true; Action = 'AlreadyCurrent'; Failures = @() }
    }
    Mock -ModuleName ATAP.Utilities.BuildTooling.SprintLifecycle.PowerShell Sync-SprintBoundaryPrimaryRoleMarker {
      [PSCustomObject]@{
        Boundary = $Boundary
        Action = 'SharedVerified'
        Succeeded = $true
        SharedStatePath = $SharedStatePath
      }
    }
  }

  Context 'Parameter validation' {
    It 'Rejects an invalid Boundary value' {
      { Set-SprintBoundaryContext -EvidenceRoot $script:evidenceRoot -Boundary 'Sideways' -SharedVSCodeWorktreePath $script:svSprint } |
        Should -Throw
    }

    It 'Requires a non-empty SharedVSCodeWorktreePath' {
      { Set-SprintBoundaryContext -EvidenceRoot $script:evidenceRoot -Boundary 'Start' -SharedVSCodeWorktreePath '' } | Should -Throw
    }

    It 'Rejects an invalid ProfiledRemotingPolicy value' {
      { Set-SprintBoundaryContext -EvidenceRoot $script:evidenceRoot -Boundary Start -SharedVSCodeWorktreePath $script:svSprint -ProfiledRemotingPolicy Sometimes } |
        Should -Throw
    }
  }

  Context 'Shared primary-role folder' {
    It 'passes the folder from the Dropbox setting, not the folder above GitRoot' {
      $result = Set-SprintBoundaryContext -EvidenceRoot $script:evidenceRoot -Boundary Start `
        -SharedVSCodeWorktreePath $script:svSprint -GitRoot $script:gitRoot

      ($result.Concerns | Where-Object Concern -EQ 'SharedPrimaryRoleMarker').TargetPath | Should -Be 'X:\Box\user\ATAP\ParityState'
      Should -Invoke -ModuleName ATAP.Utilities.BuildTooling.SprintLifecycle.PowerShell Sync-SprintBoundaryPrimaryRoleMarker -Times 1 -Exactly -Scope It `
        -ParameterFilter { $SharedStatePath -eq 'X:\Box\user\ATAP\ParityState' }
    }

    It 'names the folder under WhatIf without processing the marker' {
      $result = Set-SprintBoundaryContext -Boundary Start -SharedVSCodeWorktreePath $script:svSprint -GitRoot $script:gitRoot -WhatIf

      $concern = $result.Concerns | Where-Object Concern -EQ 'SharedPrimaryRoleMarker'
      $concern.Action | Should -Be 'WhatIf'
      $concern.TargetPath | Should -Be 'X:\Box\user\ATAP\ParityState'
      Should -Invoke -ModuleName ATAP.Utilities.BuildTooling.SprintLifecycle.PowerShell Sync-SprintBoundaryPrimaryRoleMarker -Times 0 -Exactly -Scope It
    }

    It 'reports an error when the folder is unknown' {
      Mock -ModuleName ATAP.Utilities.BuildTooling.SprintLifecycle.PowerShell Resolve-SprintParityStatePath { throw 'folder unknown' }
      $result = Set-SprintBoundaryContext -EvidenceRoot $script:evidenceRoot -Boundary Start `
        -SharedVSCodeWorktreePath $script:svSprint -GitRoot $script:gitRoot

      ($result.Concerns | Where-Object Concern -EQ 'SharedPrimaryRoleMarker').Succeeded | Should -BeFalse
      ($result.Errors -join '; ') | Should -Match 'folder unknown'
    }

    It 'lets an explicit folder win' {
      $result = Set-SprintBoundaryContext -EvidenceRoot $script:evidenceRoot -Boundary Start `
        -SharedVSCodeWorktreePath $script:svSprint -GitRoot $script:gitRoot -PrimaryRoleSharedStatePath 'X:\Given'

      ($result.Concerns | Where-Object Concern -EQ 'SharedPrimaryRoleMarker').TargetPath | Should -Be 'X:\Given'
      Should -Invoke -ModuleName ATAP.Utilities.BuildTooling.SprintLifecycle.PowerShell Resolve-SprintParityStatePath -Times 0 -Exactly -Scope It
    }
  }

  Context 'Profiled remoting boundary policy' {
    It 'Auto reports an absent remoting surface as nonfatal and not applicable' {
      $result = Set-SprintBoundaryContext -EvidenceRoot $script:evidenceRoot -Boundary End `
        -SharedVSCodeWorktreePath $script:svStable `
        -GitRoot $script:gitRoot `
        -ProfiledRemotingPolicy Auto

      $concern = $result.Concerns | Where-Object Concern -EQ 'ProfiledRemotingEndpoint'
      $concern.Action | Should -Be 'NotApplicable'
      $concern.Succeeded | Should -BeTrue
      $concern.Policy | Should -Be 'Auto'
      $concern.Reason | Should -Match 'no PowerShell session configurations'
      $result.Errors | Should -BeNullOrEmpty
      Should -Invoke -ModuleName ATAP.Utilities.BuildTooling.SprintLifecycle.PowerShell Register-ProfiledRemotingEndpoint -Times 0 -Exactly -Scope It
    }

    It 'Auto treats a broken registration as fatal when remoting exists' {
      Mock -ModuleName ATAP.Utilities.BuildTooling.SprintLifecycle.PowerShell Get-ProfiledRemotingBoundaryState {
        [PSCustomObject]@{
          RemotingSurfacePresent = $true
          ManagedEndpointStatePresent = $false
          ProbeError = $null
        }
      }
      Mock -ModuleName ATAP.Utilities.BuildTooling.SprintLifecycle.PowerShell Register-ProfiledRemotingEndpoint {
        [PSCustomObject]@{ Ok = $false; Failures = @('registration broke') }
      }

      $result = Set-SprintBoundaryContext -EvidenceRoot $script:evidenceRoot -Boundary End `
        -SharedVSCodeWorktreePath $script:svStable `
        -GitRoot $script:gitRoot `
        -ProfiledRemotingPolicy Auto

      ($result.Errors -join '; ') | Should -Match 'registration broke'
      ($result.Concerns | Where-Object Concern -EQ 'ProfiledRemotingEndpoint').Succeeded | Should -BeFalse
      Should -Invoke -ModuleName ATAP.Utilities.BuildTooling.SprintLifecycle.PowerShell Register-ProfiledRemotingEndpoint -Times 1 -Exactly -Scope It
    }

    It 'Auto blocks on enabled PowerShell 7 configurations whose plug-in file is missing' {
      Mock -ModuleName ATAP.Utilities.BuildTooling.SprintLifecycle.PowerShell Get-ProfiledRemotingBoundaryState {
        [PSCustomObject]@{
          RemotingSurfacePresent = $true
          ManagedEndpointStatePresent = $false
          BrokenPowerShell7ConfigurationCount = 1
          BrokenPowerShell7Configurations = @([PSCustomObject]@{ Name = 'PowerShell.7' })
          CanonicalPluginPath = 'C:\Program Files\PowerShell\7\pwrshplugin.dll'
          RepairGuidance = @(
            "Set-Item -LiteralPath 'WSMan:\localhost\Plugin\PowerShell.7\Filename' -Value 'C:\Program Files\PowerShell\7\pwrshplugin.dll' -Force",
            'Restart-Service -Name WinRM -Force'
          )
          ProbeError = $null
        }
      }

      $result = Set-SprintBoundaryContext -EvidenceRoot $script:evidenceRoot -Boundary End `
        -SharedVSCodeWorktreePath $script:svStable `
        -GitRoot $script:gitRoot `
        -ProfiledRemotingPolicy Auto

      $concern = $result.Concerns | Where-Object Concern -EQ 'ProfiledRemotingEndpoint'
      $concern.Action | Should -Be 'RepairRequired'
      $concern.Succeeded | Should -BeFalse
      $concern.Error | Should -Match ([regex]::Escape('C:\Program Files\PowerShell\7\pwrshplugin.dll'))
      $concern.Error | Should -Not -Match 'Enable-PSRemoting'
      Should -Invoke -ModuleName ATAP.Utilities.BuildTooling.SprintLifecycle.PowerShell Register-ProfiledRemotingEndpoint -Times 0 -Exactly -Scope It
    }

    It 'Required treats an absent remoting surface as fatal with remediation' {
      $result = Set-SprintBoundaryContext -EvidenceRoot $script:evidenceRoot -Boundary End `
        -SharedVSCodeWorktreePath $script:svStable `
        -GitRoot $script:gitRoot `
        -ProfiledRemotingPolicy Required

      $concern = $result.Concerns | Where-Object Concern -EQ 'ProfiledRemotingEndpoint'
      $concern.Action | Should -Be 'RequiredUnavailable'
      $concern.Succeeded | Should -BeFalse
      $concern.Error | Should -Match 'Enable PowerShell remoting explicitly outside SprintEnd'
      Should -Invoke -ModuleName ATAP.Utilities.BuildTooling.SprintLifecycle.PowerShell Register-ProfiledRemotingEndpoint -Times 0 -Exactly -Scope It
    }

    It 'Disabled neither probes nor invokes registration' {
      $result = Set-SprintBoundaryContext -EvidenceRoot $script:evidenceRoot -Boundary End `
        -SharedVSCodeWorktreePath $script:svStable `
        -GitRoot $script:gitRoot `
        -ProfiledRemotingPolicy Disabled

      $concern = $result.Concerns | Where-Object Concern -EQ 'ProfiledRemotingEndpoint'
      $concern.Action | Should -Be 'NotApplicable'
      $concern.Succeeded | Should -BeTrue
      $concern.Reason | Should -Match 'Disabled'
      Should -Invoke -ModuleName ATAP.Utilities.BuildTooling.SprintLifecycle.PowerShell Get-ProfiledRemotingBoundaryState -Times 0 -Exactly -Scope It
      Should -Invoke -ModuleName ATAP.Utilities.BuildTooling.SprintLifecycle.PowerShell Register-ProfiledRemotingEndpoint -Times 0 -Exactly -Scope It
    }

    It 'WhatIf records the planned refresh without mutating registration' {
      Mock -ModuleName ATAP.Utilities.BuildTooling.SprintLifecycle.PowerShell Get-ProfiledRemotingBoundaryState {
        [PSCustomObject]@{
          RemotingSurfacePresent = $true
          ManagedEndpointStatePresent = $true
          ProbeError = $null
        }
      }

      $result = Set-SprintBoundaryContext -EvidenceRoot $script:evidenceRoot -Boundary End `
        -SharedVSCodeWorktreePath $script:svStable `
        -GitRoot $script:gitRoot `
        -ProfiledRemotingPolicy Auto `
        -WhatIf

      $concern = $result.Concerns | Where-Object Concern -EQ 'ProfiledRemotingEndpoint'
      $concern.Action | Should -Be 'WouldRefresh'
      $concern.Succeeded | Should -BeTrue
      $concern.State.ManagedEndpointStatePresent | Should -BeTrue
      Should -Invoke -ModuleName ATAP.Utilities.BuildTooling.SprintLifecycle.PowerShell Register-ProfiledRemotingEndpoint -Times 0 -Exactly -Scope It
    }

    It 'Auto preserves the current successful refresh behavior when managed state exists' {
      Mock -ModuleName ATAP.Utilities.BuildTooling.SprintLifecycle.PowerShell Get-ProfiledRemotingBoundaryState {
        [PSCustomObject]@{
          RemotingSurfacePresent = $false
          ManagedEndpointStatePresent = $true
          ProbeError = 'No configurations enumerated.'
        }
      }

      $result = Set-SprintBoundaryContext -EvidenceRoot $script:evidenceRoot -Boundary End `
        -SharedVSCodeWorktreePath $script:svStable `
        -GitRoot $script:gitRoot

      $result.Errors | Should -BeNullOrEmpty
      ($result.Concerns | Where-Object Concern -EQ 'ProfiledRemotingEndpoint').Succeeded | Should -BeTrue
      Should -Invoke -ModuleName ATAP.Utilities.BuildTooling.SprintLifecycle.PowerShell Register-ProfiledRemotingEndpoint -Times 1 -Exactly -Scope It
    }
  }

  Context 'Start boundary' {
    It 'Retargets junctions with a dev-redirect to the SharedVSCode sprint worktree' {
      Set-SprintBoundaryContext -EvidenceRoot $script:evidenceRoot -Boundary Start `
        -WorktreePaths @($script:worktree) `
        -SharedVSCodeWorktreePath $script:svSprint `
        -GitRoot $script:gitRoot

      Should -Invoke -ModuleName ATAP.Utilities.BuildTooling.SprintLifecycle.PowerShell Set-WorktreeJunctions -Times 1 -Exactly -Scope It `
        -ParameterFilter { $DevSourceRepoPath -eq $script:svSprint }
    }

    It 'Applies downstream context via Initialize-DownstreamSprintFromSharedVSCode' {
      Set-SprintBoundaryContext -EvidenceRoot $script:evidenceRoot -Boundary Start `
        -WorktreePaths @($script:worktree) `
        -SharedVSCodeWorktreePath $script:svSprint `
        -GitRoot $script:gitRoot

      Should -Invoke -ModuleName ATAP.Utilities.BuildTooling.SprintLifecycle.PowerShell Initialize-DownstreamSprintFromSharedVSCode -Times 1 -Exactly -Scope It
      Should -Invoke -ModuleName ATAP.Utilities.BuildTooling.SprintLifecycle.PowerShell Reset-DownstreamToSharedVSCodeMain -Times 0 -Exactly -Scope It
    }

    It 'uses one authoritative shared lifecycle for user-global registration and preserves the gates' {
      Set-SprintBoundaryContext -EvidenceRoot $script:evidenceRoot -Boundary Start `
        -WorktreePaths @($script:worktree) `
        -SharedVSCodeWorktreePath $script:svSprint `
        -GitRoot $script:gitRoot `
        -AllowUserGlobalWrite `
        -CheckpointConfirmed

      Should -Invoke -ModuleName ATAP.Utilities.BuildTooling.SprintLifecycle.PowerShell Set-UserSettingsSymlink -Times 1 -Exactly -Scope It `
        -ParameterFilter { $SharedVSCodeWorktreePath -eq $script:svSprint }
      Should -Invoke -ModuleName ATAP.Utilities.BuildTooling.SprintLifecycle.PowerShell Set-ClaudeSettingsSymlink -Times 0 -Exactly -Scope It
      Should -Invoke -ModuleName ATAP.Utilities.BuildTooling.SprintLifecycle.PowerShell Invoke-SprintAIAdapterLifecycle -Times 1 -Exactly -Scope It `
        -ParameterFilter {
          $Boundary -eq 'Start' -and $TargetRoot -eq $script:svSprint -and
          [bool]$AllowUserGlobalWrite -and [bool]$CheckpointConfirmed -and
          -not [bool]$OmitSprintWorktrees
        }
      Should -Invoke -ModuleName ATAP.Utilities.BuildTooling.SprintLifecycle.PowerShell Invoke-SprintAIAdapterLifecycle -Times 1 -Exactly -Scope It `
        -ParameterFilter {
          $Boundary -eq 'Start' -and $TargetRoot -eq $script:worktree -and
          -not [bool]$AllowUserGlobalWrite -and -not [bool]$CheckpointConfirmed
        }
      Should -Invoke -ModuleName ATAP.Utilities.BuildTooling.SprintLifecycle.PowerShell Invoke-SprintAIAdapterLifecycle -Times 0 -Exactly -Scope It `
        -ParameterFilter { [bool]$OmitSprintWorktrees }
    }
  }

  Context 'Concrete-adapter regression (SC-0231): .claude/.github are never junctioned' {
    It 'Start never dev-redirects .claude or .github (default JunctionFolderNames is .vscode only)' {
      Set-SprintBoundaryContext -EvidenceRoot $script:evidenceRoot -Boundary Start `
        -WorktreePaths @($script:worktree) `
        -SharedVSCodeWorktreePath $script:svSprint `
        -GitRoot $script:gitRoot

      Should -Invoke -ModuleName ATAP.Utilities.BuildTooling.SprintLifecycle.PowerShell Set-WorktreeJunctions -Times 1 -Exactly -Scope It `
        -ParameterFilter {
          @($DevSourceRepoFolderNames) -notcontains '.claude' -and
          @($DevSourceRepoFolderNames) -notcontains '.github' -and
          (@($DevSourceRepoFolderNames) -join ',') -eq '.vscode'
        }
    }

    It 'End never sources .claude or .github back as junctions (StableJunctionFolderNames is .vscode only)' {
      Set-SprintBoundaryContext -EvidenceRoot $script:evidenceRoot -Boundary End `
        -WorktreePaths @($script:worktree) `
        -SharedVSCodeWorktreePath $script:svStable `
        -GitRoot $script:gitRoot

      Should -Invoke -ModuleName ATAP.Utilities.BuildTooling.SprintLifecycle.PowerShell Set-WorktreeJunctions -Times 1 -Exactly -Scope It `
        -ParameterFilter {
          @($SourceRepoFolderNames) -notcontains '.claude' -and
          @($SourceRepoFolderNames) -notcontains '.github'
        }
    }

    It 'An explicit legacy three-folder request is the ONLY way .claude/.github get dev-redirected (guards the default, not the capability)' {
      Set-SprintBoundaryContext -EvidenceRoot $script:evidenceRoot -Boundary Start `
        -WorktreePaths @($script:worktree) `
        -SharedVSCodeWorktreePath $script:svSprint `
        -GitRoot $script:gitRoot `
        -JunctionFolderNames @('.claude', '.github', '.vscode')

      # Proves the assertion above is about the DEFAULT: when a caller explicitly opts
      # in, the names flow through - so a regression to the old default would be caught
      # by the default-only tests, not masked by the parameter being ignored.
      Should -Invoke -ModuleName ATAP.Utilities.BuildTooling.SprintLifecycle.PowerShell Set-WorktreeJunctions -Times 1 -Exactly -Scope It `
        -ParameterFilter { @($DevSourceRepoFolderNames) -contains '.claude' }
    }
  }

  Context 'SC-0236 regression: Start filters the junction SOURCE SCAN, not just the dev-redirect' {
    It 'Passes -SourceRepoFolderNames matching JunctionFolderNames on Start (default .vscode only)' {
      Set-SprintBoundaryContext -EvidenceRoot $script:evidenceRoot -Boundary Start `
        -WorktreePaths @($script:worktree) `
        -SharedVSCodeWorktreePath $script:svSprint `
        -GitRoot $script:gitRoot

      # Before the SC-0236 fix, Start never bound -SourceRepoFolderNames at all, so
      # Set-WorktreeJunctions' scan was unfiltered and would recreate ANY junction
      # physically present in the stable repo (e.g. a stale .claude/.github junction),
      # independent of DevSourceRepoFolderNames. This asserts the scan filter itself.
      Should -Invoke -ModuleName ATAP.Utilities.BuildTooling.SprintLifecycle.PowerShell Set-WorktreeJunctions -Times 1 -Exactly -Scope It `
        -ParameterFilter {
          (@($SourceRepoFolderNames) -join ',') -eq '.vscode'
        }
    }

    It 'An explicit legacy three-folder request also widens the source scan (guards the default, not the capability)' {
      Set-SprintBoundaryContext -EvidenceRoot $script:evidenceRoot -Boundary Start `
        -WorktreePaths @($script:worktree) `
        -SharedVSCodeWorktreePath $script:svSprint `
        -GitRoot $script:gitRoot `
        -JunctionFolderNames @('.claude', '.github', '.vscode')

      Should -Invoke -ModuleName ATAP.Utilities.BuildTooling.SprintLifecycle.PowerShell Set-WorktreeJunctions -Times 1 -Exactly -Scope It `
        -ParameterFilter { @($SourceRepoFolderNames) -contains '.claude' }
    }
  }

  Context 'Single-entry Start ordering (Task 12.2.b): junctions -> context -> adapter render' {
    BeforeEach {
    Mock -ModuleName ATAP.Utilities.BuildTooling.SprintLifecycle.PowerShell Set-SprintLoginScheduledTaskTarget { [PSCustomObject]@{ Ok = $true; Planned = $false; Changed = $false; Tasks = @(); Failures = @() } }
      $global:sbcCallOrder = [System.Collections.Generic.List[string]]::new()
      Mock -ModuleName ATAP.Utilities.BuildTooling.SprintLifecycle.PowerShell Set-WorktreeJunctions {
        $global:sbcCallOrder.Add('junctions')
        [PSCustomObject]@{ Success = $true; Errors = @() }
      }
      Mock -ModuleName ATAP.Utilities.BuildTooling.SprintLifecycle.PowerShell Initialize-DownstreamSprintFromSharedVSCode {
        $global:sbcCallOrder.Add('context')
      }
      Mock -ModuleName ATAP.Utilities.BuildTooling.SprintLifecycle.PowerShell Invoke-SprintAIAdapterLifecycle {
        $global:sbcCallOrder.Add('render')
        [PSCustomObject]@{ DriftClean = $true; Results = @(); ChangedCount = 0 }
      }
    }

    AfterEach {
      Remove-Variable -Name sbcCallOrder -Scope Global -Force -ErrorAction SilentlyContinue
    }

    It 'Renders adapters only AFTER junction setup and downstream context (junctions-before-render)' {
      Set-SprintBoundaryContext -EvidenceRoot $script:evidenceRoot -Boundary Start `
        -WorktreePaths @($script:worktree) `
        -SharedVSCodeWorktreePath $script:svSprint `
        -GitRoot $script:gitRoot `
        -SkipSharedVSCodeSettings `
        -SkipProfileSymlinks

      @($global:sbcCallOrder) | Should -Be @('junctions', 'context', 'render')
    }

    It 'A junction failure prevents the adapter render for that worktree (render can never precede junctions)' {
      Mock -ModuleName ATAP.Utilities.BuildTooling.SprintLifecycle.PowerShell Set-WorktreeJunctions {
        $global:sbcCallOrder.Add('junctions')
        [PSCustomObject]@{ Success = $false; Errors = @('boom') }
      }

      $result = Set-SprintBoundaryContext -EvidenceRoot $script:evidenceRoot -Boundary Start `
        -WorktreePaths @($script:worktree) `
        -SharedVSCodeWorktreePath $script:svSprint `
        -GitRoot $script:gitRoot `
        -SkipSharedVSCodeSettings `
        -SkipProfileSymlinks

      @($global:sbcCallOrder) | Should -Be @('junctions')
      Should -Invoke -ModuleName ATAP.Utilities.BuildTooling.SprintLifecycle.PowerShell Invoke-SprintAIAdapterLifecycle -Times 0 -Exactly -Scope It
      $result.PerWorktree[0].JunctionError | Should -Match 'Junction retarget failed'
    }

    It 'Reports granular per-concern errors so delegating Stage callers can map severities' {
      Mock -ModuleName ATAP.Utilities.BuildTooling.SprintLifecycle.PowerShell Invoke-SprintAIAdapterLifecycle {
        $global:sbcCallOrder.Add('render')
        throw 'render exploded'
      }

      $result = Set-SprintBoundaryContext -EvidenceRoot $script:evidenceRoot -Boundary Start `
        -WorktreePaths @($script:worktree) `
        -SharedVSCodeWorktreePath $script:svSprint `
        -GitRoot $script:gitRoot `
        -SkipSharedVSCodeSettings `
        -SkipProfileSymlinks

      $result.PerWorktree[0].JunctionsRetargeted | Should -BeTrue
      $result.PerWorktree[0].JunctionError | Should -BeNullOrEmpty
      $result.PerWorktree[0].ContextError | Should -BeNullOrEmpty
      $result.PerWorktree[0].AdapterError | Should -Match 'render exploded'
    }
  }

  Context 'SkipSharedVSCodeSettings (Task 12.2.b): Stage callers own the machine-global settings concern' {
    It 'Skips the shared-settings render and both settings symlinks' {
      $result = Set-SprintBoundaryContext -EvidenceRoot $script:evidenceRoot -Boundary Start `
        -WorktreePaths @($script:worktree) `
        -SharedVSCodeWorktreePath $script:svSprint `
        -GitRoot $script:gitRoot `
        -SkipSharedVSCodeSettings

      Should -Invoke -ModuleName ATAP.Utilities.BuildTooling.SprintLifecycle.PowerShell Set-UserSettingsSymlink -Times 0 -Exactly -Scope It
      Should -Invoke -ModuleName ATAP.Utilities.BuildTooling.SprintLifecycle.PowerShell Set-ClaudeSettingsSymlink -Times 0 -Exactly -Scope It
      Should -Invoke -ModuleName ATAP.Utilities.BuildTooling.SprintLifecycle.PowerShell Invoke-SprintAIAdapterLifecycle -Times 0 -Exactly -Scope It `
        -ParameterFilter { $TargetRoot -eq $script:svSprint }
      ($result.Concerns | Where-Object Concern -EQ 'SharedVSCodeSettings').Action | Should -Be 'Skipped'
      # The per-worktree adapter materialization still runs — only the machine-global concern is skipped.
      Should -Invoke -ModuleName ATAP.Utilities.BuildTooling.SprintLifecycle.PowerShell Invoke-SprintAIAdapterLifecycle -Times 1 -Exactly -Scope It `
        -ParameterFilter { $Boundary -eq 'Start' -and $TargetRoot -eq $script:worktree }
    }
  }

  Context 'End boundary' {
    It 'recovers detected drift by projecting stable-only adapters onto the sprint branch and continues teardown' {
      Mock -ModuleName ATAP.Utilities.BuildTooling.SprintLifecycle.PowerShell Invoke-SprintAIAdapterLifecycle {
        if ($Boundary -eq 'End') {
          [PSCustomObject]@{ DriftClean = $false; Results = @(); ChangedCount = 0 }
        } else {
          [PSCustomObject]@{ DriftClean = $true; Results = @(); ChangedCount = 0; Idempotent = $true; UserGlobalIntentLedgerPath = 'intent.json' }
        }
      }

      $result = Set-SprintBoundaryContext -EvidenceRoot $script:evidenceRoot -Boundary End `
        -WorktreePaths @($script:worktree) `
        -SharedVSCodeWorktreePath $script:svStable `
        -GitRoot $script:gitRoot

      ($result.Errors -join '; ') | Should -Not -Match 'AI adapter lifecycle failed|promote-or-regenerate review'
      $result.PerWorktree[0].AISettingsDriftClean | Should -BeFalse
      $result.PerWorktree[0].StableAdaptersRegenerated | Should -BeTrue
      $result.PerWorktree[0].StableAdapterProjectionApplied | Should -BeTrue
      $result.PerWorktree[0].StableAdapterConverged | Should -BeTrue
      $result.PerWorktree[0].StableAdapterRenderPassCount | Should -Be 2
      $result.PerWorktree[0].StableAdapterSecondPassClean | Should -BeTrue
      $result.PerWorktree[0].StableAdapterIntentLedgerPath | Should -Be 'intent.json'
      Should -Invoke -ModuleName ATAP.Utilities.BuildTooling.SprintLifecycle.PowerShell Invoke-SprintAIAdapterLifecycle -Times 1 -Exactly -Scope It `
        -ParameterFilter { $Boundary -eq 'Start' -and $TargetRoot -eq $script:worktree -and [bool]$OmitSprintWorktrees }
      Should -Invoke -ModuleName ATAP.Utilities.BuildTooling.SprintLifecycle.PowerShell Invoke-SprintAIAdapterLifecycle -Times 0 -Exactly -Scope It `
        -ParameterFilter { $TargetRoot -eq $script:stableRepo }
      Should -Invoke -ModuleName ATAP.Utilities.BuildTooling.SprintLifecycle.PowerShell Set-WorktreeJunctions -Times 1 -Exactly -Scope It
      Should -Invoke -ModuleName ATAP.Utilities.BuildTooling.SprintLifecycle.PowerShell Reset-DownstreamToSharedVSCodeMain -Times 1 -Exactly -Scope It
    }

    It 'Retargets junctions without a dev-redirect (back to stable)' {
      Set-SprintBoundaryContext -EvidenceRoot $script:evidenceRoot -Boundary End `
        -WorktreePaths @($script:worktree) `
        -SharedVSCodeWorktreePath $script:svStable `
        -GitRoot $script:gitRoot

      Should -Invoke -ModuleName ATAP.Utilities.BuildTooling.SprintLifecycle.PowerShell Set-WorktreeJunctions -Times 1 -Exactly -Scope It `
        -ParameterFilter {
          [string]::IsNullOrEmpty($DevSourceRepoPath) -and
          (@($SourceRepoFolderNames) -join ',') -eq '.vscode'
        }
    }

    It 'Resets downstream context via Reset-DownstreamToSharedVSCodeMain' {
      Set-SprintBoundaryContext -EvidenceRoot $script:evidenceRoot -Boundary End `
        -WorktreePaths @($script:worktree) `
        -SharedVSCodeWorktreePath $script:svStable `
        -GitRoot $script:gitRoot

      Should -Invoke -ModuleName ATAP.Utilities.BuildTooling.SprintLifecycle.PowerShell Reset-DownstreamToSharedVSCodeMain -Times 1 -Exactly -Scope It
      Should -Invoke -ModuleName ATAP.Utilities.BuildTooling.SprintLifecycle.PowerShell Initialize-DownstreamSprintFromSharedVSCode -Times 0 -Exactly -Scope It
    }

    It 'Refuses to retarget junctions when the supplied worktree path is identical to the derived stable repo path (CP06-D02, Task 13.20.a regression)' {
      # Regression for the Sprint 0012 close incident (CP06-D02): a stable
      # repository root was substituted for a missing sprint worktree, which
      # made the derived "stable" path identical to the supplied "worktree"
      # path. Previously this only surfaced as an opaque throw deep inside
      # Set-WorktreeJunctions. It must now be rejected explicitly, before any
      # external helper (Set-WorktreeJunctions, adapter lifecycle) is invoked,
      # with a clear message -- and must not abort the whole call: other,
      # valid worktrees still get processed.
      $stableRootAsWorktree = $script:stableRepo

      $result = Set-SprintBoundaryContext -EvidenceRoot $script:evidenceRoot -Boundary End `
        -WorktreePaths @($stableRootAsWorktree, $script:worktree) `
        -SharedVSCodeWorktreePath $script:svStable `
        -GitRoot $script:gitRoot

      # Joined match (not a per-element pipeline match): this environment's
      # Set-SprintBoundaryContext may also record an unrelated, unmocked
      # Register-ProfiledRemotingEndpoint failure in the same Errors array
      # (a pre-existing local-machine condition, reproducible even on a clean
      # checkout with no code changes); the assertion must not depend on
      # every array element matching this specific message.
      ($result.Errors -join '; ') | Should -Match 'identical to the supplied worktree path'
      $badEntry = $result.PerWorktree | Where-Object { $_.WorktreePath -eq $stableRootAsWorktree }
      $badEntry.JunctionError | Should -Match 'identical to the supplied worktree path'
      $badEntry.JunctionsRetargeted | Should -BeFalse

      # Set-WorktreeJunctions must never be invoked for the offending path.
      Should -Invoke -ModuleName ATAP.Utilities.BuildTooling.SprintLifecycle.PowerShell Set-WorktreeJunctions -Times 0 -Exactly -Scope It `
        -ParameterFilter { $WorktreePath -eq $stableRootAsWorktree }

      # The other, legitimate worktree in the same call still gets retargeted.
      $goodEntry = $result.PerWorktree | Where-Object { $_.WorktreePath -eq $script:worktree }
      $goodEntry.JunctionsRetargeted | Should -BeTrue
      Should -Invoke -ModuleName ATAP.Utilities.BuildTooling.SprintLifecycle.PowerShell Set-WorktreeJunctions -Times 1 -Exactly -Scope It `
        -ParameterFilter { $WorktreePath -eq $script:worktree }
    }

    It 'uses End deregistration plus one authoritative gated shared lifecycle, while stable projections remain user-global-free' {
      Set-SprintBoundaryContext -EvidenceRoot $script:evidenceRoot -Boundary End `
        -WorktreePaths @($script:worktree) `
        -SharedVSCodeWorktreePath $script:svStable `
        -GitRoot $script:gitRoot `
        -AllowUserGlobalWrite `
        -CheckpointConfirmed

      Should -Invoke -ModuleName ATAP.Utilities.BuildTooling.SprintLifecycle.PowerShell Invoke-SprintAIAdapterLifecycle -Times 1 -Exactly -Scope It `
        -ParameterFilter { $Boundary -eq 'End' -and $TargetRoot -eq $script:worktree -and -not [bool]$OmitSprintWorktrees }
      Should -Invoke -ModuleName ATAP.Utilities.BuildTooling.SprintLifecycle.PowerShell Invoke-SprintAIAdapterLifecycle -Times 1 -Exactly -Scope It `
        -ParameterFilter {
          $Boundary -eq 'Start' -and $TargetRoot -eq $script:worktree -and
          [bool]$OmitSprintWorktrees -and -not [bool]$AllowUserGlobalWrite -and
          -not [bool]$CheckpointConfirmed
        }
      Should -Invoke -ModuleName ATAP.Utilities.BuildTooling.SprintLifecycle.PowerShell Invoke-SprintAIAdapterLifecycle -Times 0 -Exactly -Scope It `
        -ParameterFilter { $TargetRoot -eq $script:stableRepo }
      Should -Invoke -ModuleName ATAP.Utilities.BuildTooling.SprintLifecycle.PowerShell Invoke-SprintAIAdapterLifecycle -Times 1 -Exactly -Scope It `
        -ParameterFilter {
          $Boundary -eq 'Start' -and $TargetRoot -eq $script:svStable -and
          [bool]$OmitSprintWorktrees -and [bool]$AllowUserGlobalWrite -and
          [bool]$CheckpointConfirmed
        }
      Should -Invoke -ModuleName ATAP.Utilities.BuildTooling.SprintLifecycle.PowerShell Set-ClaudeSettingsSymlink -Times 0 -Exactly -Scope It
    }
  }

  Context 'Return contract' {
    It 'Covers the boundary concerns; profile symlinks are active, ConfigRootKeys stable-by-design' {
      $result = Set-SprintBoundaryContext -EvidenceRoot $script:evidenceRoot -Boundary Start `
        -WorktreePaths @($script:worktree) `
        -SharedVSCodeWorktreePath $script:svSprint `
        -GitRoot $script:gitRoot

      $names = $result.Concerns.Concern
      $names | Should -Contain 'MachineLinks'
      $names | Should -Contain 'SharedVSCodeSettings'
      $names | Should -Contain 'DownstreamContexts'
      $names | Should -Contain 'AIAdapterLifecycle'
      $names | Should -Contain 'PowerShell7ProfileSymlinks'
      $names | Should -Contain 'DeveloperPowerShellProfiles'
      $names | Should -Contain 'ServiceAccountPowerShellProfiles'
      $names | Should -Contain 'SharedPrimaryRoleMarker'
      $names | Should -Contain 'ConfigRootKeys'

      ($result.Concerns | Where-Object Concern -EQ 'PowerShell7ProfileSymlinks').StableByDesign | Should -BeFalse
      ($result.Concerns | Where-Object Concern -EQ 'SharedPrimaryRoleMarker').StableByDesign | Should -BeTrue
      ($result.Concerns | Where-Object Concern -EQ 'ConfigRootKeys').StableByDesign | Should -BeTrue
    }

    It 'validates the stable shared primary-role marker at Start and End' {
      Set-SprintBoundaryContext -EvidenceRoot $script:evidenceRoot -Boundary Start `
        -WorktreePaths @($script:worktree) `
        -SharedVSCodeWorktreePath $script:svSprint `
        -GitRoot $script:gitRoot

      Set-SprintBoundaryContext -EvidenceRoot $script:evidenceRoot -Boundary End `
        -WorktreePaths @($script:worktree) `
        -SharedVSCodeWorktreePath $script:svStable `
        -GitRoot $script:gitRoot

      Should -Invoke -ModuleName ATAP.Utilities.BuildTooling.SprintLifecycle.PowerShell Sync-SprintBoundaryPrimaryRoleMarker -Times 1 -Exactly -Scope It `
        -ParameterFilter { $Boundary -eq 'Start' }
      Should -Invoke -ModuleName ATAP.Utilities.BuildTooling.SprintLifecycle.PowerShell Sync-SprintBoundaryPrimaryRoleMarker -Times 1 -Exactly -Scope It `
        -ParameterFilter { $Boundary -eq 'End' }
    }

    It 'Retargets the PowerShell 7 profile symlinks to the sprint worktree at Start' {
      Set-SprintBoundaryContext -EvidenceRoot $script:evidenceRoot -Boundary Start `
        -WorktreePaths @($script:worktree) `
        -SharedVSCodeWorktreePath $script:svSprint `
        -GitRoot $script:gitRoot

      Should -Invoke -ModuleName ATAP.Utilities.BuildTooling.SprintLifecycle.PowerShell Set-PowerShell7ProfileSymlink -Times 1 -Exactly -Scope It `
        -ParameterFilter { $ATAPUtilitiesRoot -eq $script:worktree }
    }

    It 'Resets the PowerShell 7 profile symlinks to stable repos at End' {
      Set-SprintBoundaryContext -EvidenceRoot $script:evidenceRoot -Boundary End `
        -WorktreePaths @($script:worktree) `
        -SharedVSCodeWorktreePath $script:svStable `
        -GitRoot $script:gitRoot

      Should -Invoke -ModuleName ATAP.Utilities.BuildTooling.SprintLifecycle.PowerShell Set-PowerShell7ProfileSymlink -Times 1 -Exactly -Scope It `
        -ParameterFilter { $ATAPUtilitiesRoot -eq (Join-Path $script:gitRoot 'ATAP.Utilities') -and $ATAPIACRoot -eq (Join-Path $script:gitRoot 'ATAP.IAC') }
    }

    It 'Skips the profile-symlink concern when -SkipProfileSymlinks is set' {
      $result = Set-SprintBoundaryContext -EvidenceRoot $script:evidenceRoot -Boundary End `
        -WorktreePaths @($script:worktree) `
        -SharedVSCodeWorktreePath $script:svStable `
        -GitRoot $script:gitRoot `
        -SkipProfileSymlinks

      Should -Invoke -ModuleName ATAP.Utilities.BuildTooling.SprintLifecycle.PowerShell Set-PowerShell7ProfileSymlink -Times 0 -Exactly -Scope It
      Should -Invoke -ModuleName ATAP.Utilities.BuildTooling.SprintLifecycle.PowerShell Set-SprintBoundaryUserProfiles -Times 0 -Exactly -Scope It
      ($result.Concerns | Where-Object Concern -EQ 'PowerShell7ProfileSymlinks').Action | Should -Be 'Skipped'
    }

    It 'Deploys developer and service-account user profiles from the resolved ATAP roots' {
      Set-SprintBoundaryContext -EvidenceRoot $script:evidenceRoot -Boundary End `
        -WorktreePaths @($script:worktree) `
        -SharedVSCodeWorktreePath $script:svStable `
        -GitRoot $script:gitRoot

      Should -Invoke -ModuleName ATAP.Utilities.BuildTooling.SprintLifecycle.PowerShell Set-SprintBoundaryUserProfiles -Times 1 -Exactly -Scope It `
        -ParameterFilter { $ATAPUtilitiesRoot -eq (Join-Path $script:gitRoot 'ATAP.Utilities') -and $ATAPIACRoot -eq (Join-Path $script:gitRoot 'ATAP.IAC') }
    }

    It 'Reports a per-worktree breakdown with the derived stable repo path' {
      $result = Set-SprintBoundaryContext -EvidenceRoot $script:evidenceRoot -Boundary Start `
        -WorktreePaths @($script:worktree) `
        -SharedVSCodeWorktreePath $script:svSprint `
        -GitRoot $script:gitRoot

      $result.PerWorktree | Should -HaveCount 1
      $result.PerWorktree[0].StableRepoPath | Should -Be $script:stableRepo
      $result.PerWorktree[0].JunctionsRetargeted | Should -BeTrue
      $result.PerWorktree[0].ContextRetargeted | Should -BeTrue
      $result.PerWorktree[0].AISettingsProcessed | Should -BeTrue
      $result.PerWorktree[0].AISettingsDriftClean | Should -BeTrue
    }

    It 'Records a missing worktree as an error and continues' {
      $missing = Join-Path $script:gitRoot 'Nope-wt-1-Sprint-0007-work-items'
      $result = Set-SprintBoundaryContext -EvidenceRoot $script:evidenceRoot -Boundary Start `
        -WorktreePaths @($missing) `
        -SharedVSCodeWorktreePath $script:svSprint `
        -GitRoot $script:gitRoot

      $result.Errors.Count | Should -BeGreaterThan 0
      $result.PerWorktree[0].Error | Should -Match 'not found'
    }
  }

  Context 'Settings-only invocation' {
    It 'Retargets settings symlinks with no worktrees supplied' {
      Set-SprintBoundaryContext -EvidenceRoot $script:evidenceRoot -Boundary End -SharedVSCodeWorktreePath $script:svStable -GitRoot $script:gitRoot

      Should -Invoke -ModuleName ATAP.Utilities.BuildTooling.SprintLifecycle.PowerShell Set-UserSettingsSymlink -Times 1 -Exactly -Scope It
      Should -Invoke -ModuleName ATAP.Utilities.BuildTooling.SprintLifecycle.PowerShell Set-WorktreeJunctions -Times 0 -Exactly -Scope It
      Should -Invoke -ModuleName ATAP.Utilities.BuildTooling.SprintLifecycle.PowerShell Invoke-SprintAIAdapterLifecycle -Times 1 -Exactly -Scope It `
        -ParameterFilter { $Boundary -eq 'Start' -and $TargetRoot -eq $script:svStable -and [bool]$OmitSprintWorktrees }
    }
  }

  Context 'End boundary for the SharedVSCode source worktree' {
    BeforeAll {
      $script:fiveRoot = Join-Path $script:gitRoot 'five'
      $script:fiveNames = 'ATAP.Utilities', 'SharedVSCode', 'ATAP.IAC', '_Planning', 'Ace'
      $script:sprintSuffix = '-wt-70-Sprint-0017-work-items'
      function script:Invoke-FixtureGit {
        $output = & git @args 2>&1
        if ($LASTEXITCODE -ne 0) { throw "git $args failed: $output" }
      }
      foreach ($name in $script:fiveNames) {
        $stable = Join-Path $script:fiveRoot $name
        $null = New-Item -ItemType Directory -Path $stable -Force
        Invoke-FixtureGit -C $stable init --quiet --initial-branch=main
        Invoke-FixtureGit -C $stable -c user.name=fixture -c user.email=fixture@example.invalid commit --quiet --allow-empty -m fixture
        Invoke-FixtureGit -C $stable worktree add --quiet -b sprint "$stable$script:sprintSuffix"
      }
      $script:fiveWorktrees = @($script:fiveNames | ForEach-Object { Join-Path $script:fiveRoot "$_$script:sprintSuffix" })
      $script:sourceWorktree = $script:fiveWorktrees[1]
      $script:sourceStable = Join-Path $script:fiveRoot 'SharedVSCode'
      $script:sourceFile = Join-Path $script:sourceWorktree 'SharedVSCode.code-workspace'
      $script:endParameters = @{
        EvidenceRoot             = $script:evidenceRoot
        Boundary                 = 'End'
        WorktreePaths            = $script:fiveWorktrees
        SharedVSCodeWorktreePath = $script:sourceWorktree
        GitRoot                  = $script:fiveRoot
        SkipSharedVSCodeSettings = $true
      }
    }

    BeforeEach {
      foreach ($worktree in $script:fiveWorktrees) {
        $name = (Split-Path $worktree -Leaf) -replace '-wt-.*$', ''
        $content = [ordered]@{
          folders  = @([ordered]@{ name = 'Root'; path = '.' })
          settings = [ordered]@{
            'powershell.cwd'                = 'Root'
            'atap.sharedVSCode.repoRoot'    = $script:sourceWorktree
            'atap.sharedVSCode.templateRef' = Split-Path $script:sourceWorktree -Leaf
            'atap.sharedVSCode.profile'     = 'sprint-0017'
          }
        }
        $text = ($content | ConvertTo-Json -Depth 5).Replace("`r`n", "`n") + "`n"
        [IO.File]::WriteAllText((Join-Path $worktree "$name.code-workspace"), $text)
      }
    }

    It 'skips only SharedVSCode, sets its three settings to main and records it' {
      $original = [IO.File]::ReadAllText($script:sourceFile)
      $result = Set-SprintBoundaryContext @script:endParameters

      $result.Errors | Should -BeNullOrEmpty
      Should -Invoke -ModuleName ATAP.Utilities.BuildTooling.SprintLifecycle.PowerShell Reset-DownstreamToSharedVSCodeMain -Times 4 -Exactly -Scope It
      foreach ($worktree in $script:fiveWorktrees | Where-Object { $_ -ne $script:sourceWorktree }) {
        Should -Invoke -ModuleName ATAP.Utilities.BuildTooling.SprintLifecycle.PowerShell Reset-DownstreamToSharedVSCodeMain -Times 1 -Exactly -Scope It `
          -ParameterFilter { (Split-Path $WorkspaceFiles[0] -Parent) -eq $worktree }
      }

      $expected = $original.Replace((ConvertTo-Json $script:sourceWorktree), (ConvertTo-Json $script:sourceStable)).
        Replace('"' + (Split-Path $script:sourceWorktree -Leaf) + '"', '"main"').Replace('"sprint-0017"', '"default"')
      [IO.File]::ReadAllText($script:sourceFile) | Should -BeExactly $expected

      $skipped = @($result.PerWorktree | Where-Object ContextResetSkipped)
      $skipped.WorktreePath | Should -Be $script:sourceWorktree
      $skipped.ContextResetSkipReason | Should -Be 'SharedVSCodeSourceRepository'
      $skipped.CommitRequired | Should -BeTrue
      $skipped.SourceWorkspaceSettings[0].Before.'atap.sharedVSCode.repoRoot' | Should -Be $script:sourceWorktree
      $skipped.SourceWorkspaceSettings[0].After.'atap.sharedVSCode.repoRoot' | Should -Be $script:sourceStable
      ($result.Concerns | Where-Object Concern -EQ 'DownstreamContexts').Action | Should -Match 'SharedVSCode source: reset skipped'
    }

    It 'changes nothing on a second run' {
      $null = Set-SprintBoundaryContext @script:endParameters
      $hash = (Get-FileHash -LiteralPath $script:sourceFile).Hash
      $result = Set-SprintBoundaryContext @script:endParameters
      (Get-FileHash -LiteralPath $script:sourceFile).Hash | Should -Be $hash
      $entry = $result.PerWorktree | Where-Object ContextResetSkipped
      $entry.ContextRetargeted | Should -BeTrue
      $entry.CommitRequired | Should -BeFalse
    }

    It 'plans the change for all five worktrees under -WhatIf without changing any workspace file' {
      $files = @($script:fiveWorktrees | ForEach-Object { Get-ChildItem -LiteralPath $_ -Filter '*.code-workspace' })
      $before = @($files | Get-FileHash).Hash
      $result = Set-SprintBoundaryContext @script:endParameters -WhatIf
      @($files | Get-FileHash).Hash | Should -Be $before
      $result.PerWorktree.Count | Should -Be 5
      $entry = @($result.PerWorktree | Where-Object ContextResetSkipped)
      $entry.WorktreePath | Should -Be $script:sourceWorktree
      $entry.SourceWorkspaceSettings[0].ChangeNeeded | Should -BeTrue
      $entry.SourceWorkspaceSettings[0].Applied | Should -BeFalse
      $entry.ContextRetargeted | Should -BeFalse
      $entry.CommitRequired | Should -BeFalse
      Should -Invoke -ModuleName ATAP.Utilities.BuildTooling.SprintLifecycle.PowerShell Reset-DownstreamToSharedVSCodeMain -Times 0 -Exactly -Scope It
    }

    It 'identifies the repository, not the folder name' {
      # A different repository in a look-alike folder still gets the ordinary reset.
      $lookAlike = Join-Path $script:fiveRoot 'SharedVSCode-wt-71-Sprint-0017-work-items'
      $null = New-Item -ItemType Directory -Path $lookAlike -Force
      Invoke-FixtureGit -C $lookAlike init --quiet
      Copy-Item -LiteralPath $script:sourceFile -Destination $lookAlike
      $parameters = $script:endParameters.Clone()
      $parameters.WorktreePaths = @($lookAlike)
      $result = Set-SprintBoundaryContext @parameters
      $result.PerWorktree[0].ContextResetSkipped | Should -BeFalse
      Should -Invoke -ModuleName ATAP.Utilities.BuildTooling.SprintLifecycle.PowerShell Reset-DownstreamToSharedVSCodeMain -Times 1 -Exactly -Scope It
    }

    It 'fails when another SharedVSCode setting still holds a sprint path' {
      $json = Get-Content -LiteralPath $script:sourceFile -Raw | ConvertFrom-Json
      $json.settings | Add-Member -NotePropertyName 'atap.sharedVSCode.other' -NotePropertyValue $script:sourceWorktree
      $json | ConvertTo-Json -Depth 5 | Set-Content -LiteralPath $script:sourceFile
      $result = Set-SprintBoundaryContext @script:endParameters
      ($result.Errors -join ' ') | Should -Match 'still holds .* in atap\.sharedVSCode\.other'
      ($result.Concerns | Where-Object Concern -EQ 'DownstreamContexts').Succeeded | Should -BeFalse
    }
  }

  Context 'WhatIf' {
    It 'Performs no mutation under -WhatIf' {
      Set-SprintBoundaryContext -EvidenceRoot $script:evidenceRoot -Boundary Start `
        -WorktreePaths @($script:worktree) `
        -SharedVSCodeWorktreePath $script:svSprint `
        -GitRoot $script:gitRoot `
        -WhatIf

      Should -Invoke -ModuleName ATAP.Utilities.BuildTooling.SprintLifecycle.PowerShell Set-WorktreeJunctions -Times 0 -Exactly -Scope It
      Should -Invoke -ModuleName ATAP.Utilities.BuildTooling.SprintLifecycle.PowerShell Initialize-DownstreamSprintFromSharedVSCode -Times 0 -Exactly -Scope It
      Should -Invoke -ModuleName ATAP.Utilities.BuildTooling.SprintLifecycle.PowerShell Set-UserSettingsSymlink -Times 0 -Exactly -Scope It
      Should -Invoke -ModuleName ATAP.Utilities.BuildTooling.SprintLifecycle.PowerShell Invoke-SprintAIAdapterLifecycle -Times 0 -Exactly -Scope It
      Should -Invoke -ModuleName ATAP.Utilities.BuildTooling.SprintLifecycle.PowerShell Set-PowerShell7ProfileSymlink -Times 0 -Exactly -Scope It
      Should -Invoke -ModuleName ATAP.Utilities.BuildTooling.SprintLifecycle.PowerShell Set-SprintBoundaryUserProfiles -Times 0 -Exactly -Scope It
      Should -Invoke -ModuleName ATAP.Utilities.BuildTooling.SprintLifecycle.PowerShell Sync-SprintBoundaryPrimaryRoleMarker -Times 0 -Exactly -Scope It
    }
  }

  Context 'SC-0321 service-account Git trust lifecycle' {
    It 'Start delegates exact worktree paths to the service-account trust helper' {
      $configPath = Join-Path $script:gitRoot 'SvcBuildmaster.start.gitconfig'

      $result = Set-SprintBoundaryContext -EvidenceRoot $script:evidenceRoot -Boundary Start `
        -SharedVSCodeWorktreePath $script:svSprint `
        -WorktreePaths @($script:worktree) `
        -GitRoot $script:gitRoot `
        -ServiceAccountGitConfigPath $configPath `
        -SkipSharedVSCodeSettings `
        -SkipProfileSymlinks `
        -SkipAIAdapterLifecycle `
        -ProfiledRemotingPolicy Disabled

      Should -Invoke -ModuleName ATAP.Utilities.BuildTooling.SprintLifecycle.PowerShell `
        Set-SprintOwnedGitSafeDirectory -Times 1 -Exactly -Scope It `
        -ParameterFilter {
          $Boundary -eq 'Start' -and
          $GitConfigPath -eq $configPath -and
          $WorktreePaths.Count -eq 1 -and
          $WorktreePaths[0] -eq $script:worktree
        }
      $concern = $result.Concerns | Where-Object Concern -EQ 'ServiceAccountGitSafeDirectory'
      $concern.Succeeded | Should -BeTrue
      @($result.Errors | Where-Object { $_ -match 'Service-account Git safe.directory' }).Count | Should -Be 0
    }

    It 'End delegates the same exact outgoing worktree paths for removal' {
      $configPath = Join-Path $script:gitRoot 'SvcBuildmaster.end.gitconfig'

      $result = Set-SprintBoundaryContext -EvidenceRoot $script:evidenceRoot -Boundary End `
        -SharedVSCodeWorktreePath $script:svStable `
        -WorktreePaths @($script:worktree) `
        -GitRoot $script:gitRoot `
        -ServiceAccountGitConfigPath $configPath `
        -SkipSharedVSCodeSettings `
        -SkipProfileSymlinks `
        -SkipAIAdapterLifecycle `
        -ProfiledRemotingPolicy Disabled

      Should -Invoke -ModuleName ATAP.Utilities.BuildTooling.SprintLifecycle.PowerShell `
        Set-SprintOwnedGitSafeDirectory -Times 1 -Exactly -Scope It `
        -ParameterFilter {
          $Boundary -eq 'End' -and
          $GitConfigPath -eq $configPath -and
          $WorktreePaths.Count -eq 1 -and
          $WorktreePaths[0] -eq $script:worktree
        }
      $concern = $result.Concerns | Where-Object Concern -EQ 'ServiceAccountGitSafeDirectory'
      $concern.Succeeded | Should -BeTrue
      @($result.Errors | Where-Object { $_ -match 'Service-account Git safe.directory' }).Count | Should -Be 0
    }
  }

  Context 'Task 16.55 interactive-user Git trust lifecycle' {
    BeforeAll {
      $script:gitCheckout = Join-Path $script:gitRoot '_Planning-wt-40-Sprint-0016-work-items'
      New-Item -ItemType Directory -Path $script:gitCheckout -Force | Out-Null
      # Task 16.55.e: Start now requires Git to confirm the checkout (rev-parse --show-toplevel),
      # so the fixture is a real repository. GIT_CONFIG_GLOBAL is already the isolated temp config.
      & git init --quiet $script:gitCheckout
      if ($LASTEXITCODE -ne 0) { throw "git init failed for fixture '$script:gitCheckout'" }
      $script:userConfig = Join-Path $script:gitRoot 'user.gitconfig'
      $script:boundaryArgs = @{
        GitRoot                  = $script:gitRoot
        SkipSharedVSCodeSettings = $true
        SkipProfileSymlinks      = $true
        SkipAIAdapterLifecycle   = $true
        ProfiledRemotingPolicy   = 'Disabled'
      }
    }

    It 'Start delegates an existing checkout to the user global config with all five repositories' {
      $result = Set-SprintBoundaryContext -EvidenceRoot $script:evidenceRoot -Boundary Start @script:boundaryArgs `
        -SharedVSCodeWorktreePath $script:svSprint `
        -WorktreePaths @($script:gitCheckout) `
        -InteractiveUserGitConfigPath $script:userConfig

      Should -Invoke -ModuleName ATAP.Utilities.BuildTooling.SprintLifecycle.PowerShell `
        Set-SprintOwnedGitSafeDirectory -Times 1 -Exactly -Scope It `
        -ParameterFilter {
          $Boundary -eq 'Start' -and
          $GitConfigPath -eq $script:userConfig -and
          $WorktreePaths.Count -eq 1 -and $WorktreePaths[0] -eq $script:gitCheckout -and
          (@('Ace', 'ATAP.Utilities', 'ATAP.IAC', 'SharedVSCode', '_Planning') | Where-Object { $RepositoryNames -notcontains $_ }).Count -eq 0
        }
      $concern = $result.Concerns | Where-Object Concern -EQ 'InteractiveUserGitSafeDirectory'
      $concern.Succeeded | Should -BeTrue
      @($concern.ExcludedPaths).Count | Should -Be 0
    }

    It 'Start excludes a path that is not a Git checkout and makes no user-config call' {
      $result = Set-SprintBoundaryContext -EvidenceRoot $script:evidenceRoot -Boundary Start @script:boundaryArgs `
        -SharedVSCodeWorktreePath $script:svSprint `
        -WorktreePaths @($script:worktree) `
        -InteractiveUserGitConfigPath $script:userConfig

      Should -Invoke -ModuleName ATAP.Utilities.BuildTooling.SprintLifecycle.PowerShell `
        Set-SprintOwnedGitSafeDirectory -Times 0 -Exactly -Scope It `
        -ParameterFilter { $GitConfigPath -eq $script:userConfig }
      $concern = $result.Concerns | Where-Object Concern -EQ 'InteractiveUserGitSafeDirectory'
      $concern.Succeeded | Should -BeTrue
      $concern.ExcludedPaths | Should -Be @($script:worktree)
    }

    It 'Start rejects a folder whose .git is a fake gitdir file and reports the reason' {
      $fakeCheckout = Join-Path $script:gitRoot 'Ace-wt-901-Sprint-0016-work-items'
      New-Item -ItemType Directory -Path $fakeCheckout -Force | Out-Null
      Set-Content -LiteralPath (Join-Path $fakeCheckout '.git') -Value 'gitdir: x' -Encoding utf8NoBOM

      $result = Set-SprintBoundaryContext -EvidenceRoot $script:evidenceRoot -Boundary Start @script:boundaryArgs `
        -SharedVSCodeWorktreePath $script:svSprint `
        -WorktreePaths @($fakeCheckout) `
        -InteractiveUserGitConfigPath $script:userConfig

      Should -Invoke -ModuleName ATAP.Utilities.BuildTooling.SprintLifecycle.PowerShell `
        Set-SprintOwnedGitSafeDirectory -Times 0 -Exactly -Scope It `
        -ParameterFilter { $GitConfigPath -eq $script:userConfig }
      $concern = $result.Concerns | Where-Object Concern -EQ 'InteractiveUserGitSafeDirectory'
      $concern.Succeeded | Should -BeTrue
      $concern.ExcludedPaths | Should -Be @($fakeCheckout)
      @($concern.ExcludedReasons).Count | Should -Be 1
      $concern.ExcludedReasons[0] | Should -Match 'rev-parse --show-toplevel failed'
    }

    It 'Start rejects a subfolder of a real repository because its Git top level differs' {
      $subfolder = Join-Path $script:gitCheckout 'nested-sub'
      New-Item -ItemType Directory -Path $subfolder -Force | Out-Null
      # An empty .git directory passes the existence check but is not a repository, so Git
      # walks up to the parent checkout and only the top-level comparison can reject it.
      New-Item -ItemType Directory -Path (Join-Path $subfolder '.git') -Force | Out-Null

      $result = Set-SprintBoundaryContext -EvidenceRoot $script:evidenceRoot -Boundary Start @script:boundaryArgs `
        -SharedVSCodeWorktreePath $script:svSprint `
        -WorktreePaths @($subfolder) `
        -InteractiveUserGitConfigPath $script:userConfig

      Should -Invoke -ModuleName ATAP.Utilities.BuildTooling.SprintLifecycle.PowerShell `
        Set-SprintOwnedGitSafeDirectory -Times 0 -Exactly -Scope It `
        -ParameterFilter { $GitConfigPath -eq $script:userConfig }
      $concern = $result.Concerns | Where-Object Concern -EQ 'InteractiveUserGitSafeDirectory'
      $concern.ExcludedPaths | Should -Be @($subfolder)
      $concern.ExcludedReasons[0] | Should -Match 'top level .* differs from the candidate path'
    }

    It 'Start accepts a real checkout case-insensitively and with forward slashes, and a repeat call is idempotent' {
      $variant = $script:gitCheckout.ToUpperInvariant().Replace('\', '/')
      $first = Set-SprintBoundaryContext -EvidenceRoot $script:evidenceRoot -Boundary Start @script:boundaryArgs `
        -SharedVSCodeWorktreePath $script:svSprint `
        -WorktreePaths @($variant) `
        -InteractiveUserGitConfigPath $script:userConfig
      $second = Set-SprintBoundaryContext -EvidenceRoot $script:evidenceRoot -Boundary Start @script:boundaryArgs `
        -SharedVSCodeWorktreePath $script:svSprint `
        -WorktreePaths @($variant) `
        -InteractiveUserGitConfigPath $script:userConfig

      Should -Invoke -ModuleName ATAP.Utilities.BuildTooling.SprintLifecycle.PowerShell `
        Set-SprintOwnedGitSafeDirectory -Times 2 -Exactly -Scope It `
        -ParameterFilter { $GitConfigPath -eq $script:userConfig -and $WorktreePaths[0] -eq $variant }
      foreach ($result in @($first, $second)) {
        $concern = $result.Concerns | Where-Object Concern -EQ 'InteractiveUserGitSafeDirectory'
        $concern.Succeeded | Should -BeTrue
        @($concern.ExcludedPaths).Count | Should -Be 0
        @($concern.ExcludedReasons).Count | Should -Be 0
      }
    }

    It 'Start probes with a per-command safe.directory override for the exact candidate only (16.55.f R1)' {
      # Chosen design: a mock seam on git that asserts the exact argument list. A real
      # dubious-ownership refusal needs a different-owner directory plus a non-elevated token,
      # which cannot be made deterministic from an elevated Windows test session.
      $expectedTrust = ([System.IO.Path]::GetFullPath($script:gitCheckout)).Replace('\', '/')
      # Globals carry data across the module/test session-state boundary the mock body runs in.
      $global:Sbc1655fProbeArgs = $null
      $global:Sbc1655fProbeTopLevel = $expectedTrust
      Mock -ModuleName ATAP.Utilities.BuildTooling.SprintLifecycle.PowerShell git {
        $global:LASTEXITCODE = 0
        $global:Sbc1655fProbeArgs = @($args)
        return $global:Sbc1655fProbeTopLevel
      } -ParameterFilter { $args -contains 'rev-parse' }

      $result = Set-SprintBoundaryContext -EvidenceRoot $script:evidenceRoot -Boundary Start @script:boundaryArgs `
        -SharedVSCodeWorktreePath $script:svSprint `
        -WorktreePaths @($script:gitCheckout) `
        -InteractiveUserGitConfigPath $script:userConfig

      Should -Invoke -ModuleName ATAP.Utilities.BuildTooling.SprintLifecycle.PowerShell git -Times 1 -Exactly -Scope It `
        -ParameterFilter { $args -contains 'rev-parse' }
      $probeArgs = $global:Sbc1655fProbeArgs
      Remove-Variable -Name Sbc1655fProbeArgs, Sbc1655fProbeTopLevel -Scope Global -ErrorAction SilentlyContinue
      $probeArgs[0] | Should -Be '-c'
      $probeArgs[1] | Should -Be "safe.directory=$expectedTrust"
      $probeArgs[2] | Should -Be '-C'
      $probeArgs[3] | Should -Be $script:gitCheckout
      @($probeArgs | Where-Object { $_ -like 'safe.directory=*' }).Count | Should -Be 1
      @($probeArgs | Where-Object { $_ -match '[*]' }).Count | Should -Be 0
      $probeArgs[-2..-1] | Should -Be @('rev-parse', '--show-toplevel')
      $concern = $result.Concerns | Where-Object Concern -EQ 'InteractiveUserGitSafeDirectory'
      $concern.Succeeded | Should -BeTrue
      @($concern.ExcludedPaths).Count | Should -Be 0
    }

    It 'Start still excludes a candidate when the overridden probe reports a different top level (16.55.f)' {
      Mock -ModuleName ATAP.Utilities.BuildTooling.SprintLifecycle.PowerShell git {
        $global:LASTEXITCODE = 0
        return 'C:/somewhere/else'
      } -ParameterFilter { $args -contains 'rev-parse' }

      $result = Set-SprintBoundaryContext -EvidenceRoot $script:evidenceRoot -Boundary Start @script:boundaryArgs `
        -SharedVSCodeWorktreePath $script:svSprint `
        -WorktreePaths @($script:gitCheckout) `
        -InteractiveUserGitConfigPath $script:userConfig

      $concern = $result.Concerns | Where-Object Concern -EQ 'InteractiveUserGitSafeDirectory'
      $concern.ExcludedPaths | Should -Be @($script:gitCheckout)
      $concern.ExcludedReasons[0] | Should -Match 'differs from the candidate path'
    }

    It 'End forwards missing checkout paths to the ownership helper for conservative handling' {
      $goneCheckout = Join-Path $script:gitRoot 'Ace-wt-9-Sprint-0016-work-items'
      $result = Set-SprintBoundaryContext -EvidenceRoot $script:evidenceRoot -Boundary End @script:boundaryArgs `
        -SharedVSCodeWorktreePath $script:svStable `
        -WorktreePaths @($goneCheckout) `
        -InteractiveUserGitConfigPath $script:userConfig

      $result.PerWorktree[0].Error | Should -BeNullOrEmpty
      $result.PerWorktree[0].RetargetSkipped | Should -BeTrue
      $result.PerWorktree[0].RetargetSkipReason | Should -Be 'WorktreeAlreadyAbsent'
      $result.PerWorktree[0].JunctionsRetargeted | Should -BeFalse
      Should -Invoke -ModuleName ATAP.Utilities.BuildTooling.SprintLifecycle.PowerShell Set-WorktreeJunctions -Times 0 -Exactly

      Should -Invoke -ModuleName ATAP.Utilities.BuildTooling.SprintLifecycle.PowerShell `
        Set-SprintOwnedGitSafeDirectory -Times 1 -Exactly -Scope It `
        -ParameterFilter { $Boundary -eq 'End' -and $GitConfigPath -eq $script:userConfig -and $WorktreePaths[0] -eq $goneCheckout }
    }

    It 'Resolves GIT_CONFIG_GLOBAL when no explicit path is supplied' {
      $previous = $env:GIT_CONFIG_GLOBAL
      try {
        $env:GIT_CONFIG_GLOBAL = $script:userConfig
        $null = Set-SprintBoundaryContext -EvidenceRoot $script:evidenceRoot -Boundary Start @script:boundaryArgs `
          -SharedVSCodeWorktreePath $script:svSprint `
          -WorktreePaths @($script:gitCheckout)
      } finally {
        $env:GIT_CONFIG_GLOBAL = $previous
      }

      Should -Invoke -ModuleName ATAP.Utilities.BuildTooling.SprintLifecycle.PowerShell `
        Set-SprintOwnedGitSafeDirectory -Times 1 -Exactly -Scope It `
        -ParameterFilter { $GitConfigPath -eq $script:userConfig }
    }

    It 'SkipInteractiveUserGitTrust makes no user-config call and reports Skipped' {
      $result = Set-SprintBoundaryContext -EvidenceRoot $script:evidenceRoot -Boundary Start @script:boundaryArgs `
        -SharedVSCodeWorktreePath $script:svSprint `
        -WorktreePaths @($script:gitCheckout) `
        -InteractiveUserGitConfigPath $script:userConfig `
        -SkipInteractiveUserGitTrust

      Should -Invoke -ModuleName ATAP.Utilities.BuildTooling.SprintLifecycle.PowerShell `
        Set-SprintOwnedGitSafeDirectory -Times 0 -Exactly -Scope It `
        -ParameterFilter { $GitConfigPath -eq $script:userConfig }
      ($result.Concerns | Where-Object Concern -EQ 'InteractiveUserGitSafeDirectory').Action | Should -Be 'Skipped'
    }

    It 'A helper failure is reported on the concern without hiding other concerns' {
      Mock -ModuleName ATAP.Utilities.BuildTooling.SprintLifecycle.PowerShell Set-SprintOwnedGitSafeDirectory {
        throw 'simulated user-config failure'
      } -ParameterFilter { $GitConfigPath -eq $script:userConfig }

      $result = Set-SprintBoundaryContext -EvidenceRoot $script:evidenceRoot -Boundary Start @script:boundaryArgs `
        -SharedVSCodeWorktreePath $script:svSprint `
        -WorktreePaths @($script:gitCheckout) `
        -InteractiveUserGitConfigPath $script:userConfig

      $concern = $result.Concerns | Where-Object Concern -EQ 'InteractiveUserGitSafeDirectory'
      $concern.Succeeded | Should -BeFalse
      @($result.Errors | Where-Object { $_ -match 'Interactive-user Git safe.directory lifecycle failed: simulated' }).Count | Should -Be 1
      ($result.Concerns | Where-Object Concern -EQ 'ServiceAccountGitSafeDirectory').Succeeded | Should -BeTrue
    }
  }
  Context 'caller-bound adapter working roots' {
    It 'refuses missing output binding before any boundary effect' {
      { Set-SprintBoundaryContext -Boundary Start -WorktreePaths @($script:worktree) -SharedVSCodeWorktreePath $script:svSprint -EvidenceRoot $null } |
        Should -Throw '*requires an explicit absolute EvidenceRoot*'
      Should -Invoke -ModuleName ATAP.Utilities.BuildTooling.SprintLifecycle.PowerShell Set-WorktreeJunctions -Times 0
      Should -Invoke -ModuleName ATAP.Utilities.BuildTooling.SprintLifecycle.PowerShell Invoke-SprintAIAdapterLifecycle -Times 0
    }

    It 'forwards a distinct external evidence directory for a supplied worktree' {
      $null = Set-SprintBoundaryContext -Boundary Start -WorktreePaths @($script:worktree) -SharedVSCodeWorktreePath $script:svSprint -GitRoot $script:gitRoot -EvidenceRoot $script:evidenceRoot -SkipSharedVSCodeSettings -SkipProfileSymlinks -SkipLoginScheduledTasks -SkipInteractiveUserGitTrust -SkipServiceAccountGitTrust -Confirm:$false
      $expectedEvidence = Join-Path $script:evidenceRoot ((Split-Path $script:worktree -Leaf) + '-Start')
      Should -Invoke -ModuleName ATAP.Utilities.BuildTooling.SprintLifecycle.PowerShell Invoke-SprintAIAdapterLifecycle -Times 1 -ParameterFilter {
        $TargetRoot -eq $script:worktree -and $EvidenceRoot -eq $expectedEvidence
      }
    }
  }

}
