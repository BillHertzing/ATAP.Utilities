function Invoke-SprintEndLifecycle {
  <#
  .SYNOPSIS
  Orchestrates the typed SprintEnd close workflow.

  .DESCRIPTION
  Coordinates context detection, command contracts, module readiness, one-pass
  worktree inspection, AIAdapter/template boundary reset, GitHub PR/issue close,
  sprint history, sprint-specific handoff generation, infrastructure cleanup,
  and final boundary verification. Destructive phases require explicit switches
  and honor WhatIf.

  This cmdlet removes sprint databases while retaining permanent SQL Server
  instances. It never deletes Bitwarden secrets and never marks a synthetic
  "sprint complete" task.

  .PARAMETER GitRoot
  Parent directory containing repositories and sprint worktrees.

  .PARAMETER PlanningRoot
  Active _Planning sprint worktree.

  .PARAMETER SharedVSCodeWorktreePath
  SharedVSCode sprint worktree used as the canonical boundary source.

  .PARAMETER WorktreePaths
  Sprint worktrees included in the close.

  .PARAMETER BuiltModule
  Modules built during the sprint, each with Name and Version properties.

  .PARAMETER LoginScriptPath
  Invocation-only login script override. The target must survive removal of all
  selected worktrees; an explicitly supplied empty value is invalid.

  .PARAMETER ApplyBoundary
  Applies the SprintEnd AIAdapter/template boundary reset.

  .PARAMETER EvidenceRoot
    Explicit working directory under configured ATAP Artifacts, outside repository
    worktrees. Required before requested boundary, cleanup, or handoff effects and
    forwarded to those routes. Read-only/WhatIf runs do not invent a fallback.

  .PARAMETER SkipSharedVSCodeSettings
  Defers the shared settings render and symlink retarget during the boundary
  pass, for a premerge close. Stable settings must be reasserted after merge;
  this switch does not skip the final stable boundary verification.

  .PARAMETER ProfiledRemotingPolicy
  Controls the profiled-remoting boundary concern. Auto is the safe default;
  Disabled opts out, while Required fails when remoting is unavailable.

  .PARAMETER ClearGeneratedArtifacts
  Clears every selected sprint worktree's `_generated/` before any pull request
  is created or merged (R-38, Task 16.91.a). Refused while the
  GeneratedArtifacts gate fails.
  .PARAMETER GeneratedArtifactDisposition
  Optional path to a generated-artifact disposition passed to each clear guard.

  .PARAMETER CreatePullRequests
  Creates missing draft PRs and ensures closing keywords. Like every close
  effect, it first requires the GeneratedArtifacts gate (Task 16.91.b): no
  tracked `_generated/` file in any selected worktree, and no board or
  InformationForTheFuture citation of an existing `_generated/` path.

  .PARAMETER MergePullRequests
  Merges ready PRs and verifies originating issues close.

  .PARAMETER MergeAuthorizationConfirmed
  Records that the operator already authorized this close's pull-request merge,
  so downstream calls do not re-ask the question the operator answered at the
  dry-run gate. It suppresses duplicate prompts only; it never authorizes a
  merge that was not requested with -MergePullRequests.

  .PARAMETER DelegationMode
  'None' when this orchestrator performs GitHub operations itself, 'Delegated'
  when a PR/version-control agent performs them on its behalf. A delegate must
  relay a named authorization source rather than raising its own prompt.

  .PARAMETER DelegatedAuthorizationSource
  Provenance for the authorization relayed to the delegate, for example
  'Operator:2026-08-03T09:15:00-06:00'. Required when DelegationMode is
  'Delegated'.

  .PARAMETER ArchiveHistory
  Copies dotted sprint task artifacts into SprintHistory.

  .PARAMETER VerifyCheckpoints
  Verifies every selected worktree has a reachable canonical Planning checkpoint
  plus externally durable, hash-verified corpus evidence.

  .PARAMETER ExternalDurabilityEvidence
  Snapshot evidence forwarded to Test-SprintCheckpointCoverage. The lifecycle
  never calls the live corpus or manifest itself.

  .PARAMETER RequiredExternalReplicaKind
  External replica kinds required before any teardown-producing phase proceeds.

  .PARAMETER ExternalDurabilityOverride
  Named operator exception forwarded to checkpoint coverage.

  .PARAMETER WriteHandoff
  Generates HANDOFF.SprintNNNN.md.

  .PARAMETER CloseOverview
    Updates Overview.code-workspace and archives the selected Overview.SprintNNNN.code-workspace.

  .PARAMETER CleanupInfrastructure
  Drops sprint databases, clears BuildMaster variables, and reasserts stable boundary.

  .PARAMETER DatabaseCleanupTargets
  Reviewed exact database targets (InstanceName and Databases) forwarded to the
  infrastructure cleanup and generated handoff. Omission retains helper defaults;
  an explicitly supplied empty list is forwarded for fail-closed validation.

  .PARAMETER TestFreshShell
  Includes profile-enabled fresh-shell verification in the final boundary audit.

  .PARAMETER ThrowOnFailure
  Throws when any required phase fails.

  .PARAMETER HostDisposition
      Explicit operator-approved host and identity disposition. Allows only the declared
      personal BW_SESSION scopes and login-task mode; omission retains strict defaults.

  .OUTPUTS
  PSCustomObject containing compact phase results.

  .EXAMPLE
  Invoke-SprintEndLifecycle -GitRoot C:\Repos -PlanningRoot C:\Repos\_Planning-wt-20-Sprint-0010-work-items `
    -SharedVSCodeWorktreePath C:\Repos\SharedVSCode-wt-48-Sprint-0010-work-items -WorktreePaths $paths -WhatIf

  .NOTES
  AI assisted using Powershell.instructions.md as guidelines.
  #>
  [CmdletBinding(SupportsShouldProcess, ConfirmImpact = 'High')]
  [OutputType([PSCustomObject])]
  param(
    [Parameter(Mandatory)]
    [ValidateScript({ Test-Path -LiteralPath $_ -PathType Container })]
    [string]$GitRoot,

    [Parameter(Mandatory)]
    [ValidateScript({ Test-Path -LiteralPath $_ -PathType Container })]
    [string]$PlanningRoot,

    [Parameter(Mandatory)]
    [ValidateScript({ Test-Path -LiteralPath $_ -PathType Container })]
    [string]$SharedVSCodeWorktreePath,

    [Parameter(Mandatory)]
    [ValidateNotNullOrEmpty()]
    [string[]]$WorktreePaths,

    [Parameter()]
    [object[]]$BuiltModule = @(),

    [ValidateNotNullOrEmpty()]
    [string]$LoginScriptPath,

    [Parameter()]
    [switch]$ApplyBoundary,

    [string]$EvidenceRoot,

    [Parameter()]
    [switch]$SkipSharedVSCodeSettings,

    [Parameter()]
    [ValidateSet('Disabled', 'Auto', 'Required')]
    [string]$ProfiledRemotingPolicy = 'Auto',

    [Parameter()]
    [switch]$ClearGeneratedArtifacts,

    [Parameter()]
    [string]$GeneratedArtifactDisposition,

    [Parameter()]
    [switch]$CreatePullRequests,

    [Parameter()]
    [switch]$MergePullRequests,

    [Parameter()]
    [switch]$MergeAuthorizationConfirmed,

    [Parameter()]
    [ValidateSet('None', 'Delegated')]
    [string]$DelegationMode = 'None',

    [Parameter()]
    [AllowEmptyString()]
    [string]$DelegatedAuthorizationSource,

    [Parameter()]
    [switch]$ArchiveHistory,

    [Parameter()]
    [switch]$VerifyCheckpoints,

    [Parameter()]
    [object[]]$ExternalDurabilityEvidence = @(),

    [Parameter()]
    [ValidateNotNullOrEmpty()]
    [string[]]$RequiredExternalReplicaKind = @('Primary', 'DropboxMirror'),

    [Parameter()]
    [object]$ExternalDurabilityOverride,

    [Parameter()]
    [switch]$WriteHandoff,

    [Parameter()]
    [switch]$CloseOverview,

    [Parameter()]
    [switch]$CleanupInfrastructure,

    [Parameter()]
    [AllowEmptyCollection()]
    [object[]]$DatabaseCleanupTargets,

    [Parameter()]
    [switch]$TestFreshShell,

    [Parameter()]
    [switch]$ThrowOnFailure,

    [Parameter()]
    [AllowNull()]
    [object]$HostDisposition
  )

  begin {
    if (($ApplyBoundary -or $CleanupInfrastructure -or $WriteHandoff) -and -not $WhatIfPreference) {
      if ([string]::IsNullOrWhiteSpace($EvidenceRoot) -or -not [IO.Path]::IsPathFullyQualified($EvidenceRoot)) {
        throw 'Invoke-SprintEndLifecycle requires an explicit absolute EvidenceRoot before requested boundary, cleanup, or handoff effects.'
      }
      $EvidenceRoot = [IO.Path]::GetFullPath($EvidenceRoot)
      for ($ancestor = [IO.DirectoryInfo]::new($EvidenceRoot); $null -ne $ancestor; $ancestor = $ancestor.Parent) {
        if (Test-Path -LiteralPath (Join-Path $ancestor.FullName '.git')) {
          throw "Working EvidenceRoot must be outside repository worktrees: $EvidenceRoot"
        }
      }
    }
    # An invocation-scoped operator disposition is validated before effects.
    # No policy preserves the existing strict task/environment contract.
    $hostDispositionParameters = @{}
    $hostDispositionContext = $null
    if ($PSBoundParameters.ContainsKey('HostDisposition')) {
      if (-not (Get-Command -Name 'Resolve-SprintEndHostDisposition' -ErrorAction SilentlyContinue) -or
          -not (Get-Command -Name 'Test-SprintEndEnvironmentVariablePresent' -ErrorAction SilentlyContinue)) {
        $hostDispositionHelper = Join-Path $PSScriptRoot '../private/Resolve-SprintEndHostDisposition.ps1'
        if (-not (Test-Path -LiteralPath $hostDispositionHelper -PathType Leaf)) { throw 'Required host disposition helper is unavailable.' }
        . $hostDispositionHelper
      }
      if ($PSBoundParameters.ContainsKey('HostDisposition')) {
        $hostDispositionContext = Resolve-SprintEndHostDisposition -HostDisposition $HostDisposition
        $hostDispositionParameters.HostDisposition = $hostDispositionContext.Metadata
      }
    }

    $fn = 'Invoke-SprintEndLifecycle'
    $mn = 'ATAP.Utilities.BuildTooling.PowerShell'
    Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Debug -Message 'Function started'
  }

  process {
    $gitRootFull = [IO.Path]::GetFullPath($GitRoot)
    $planningRootFull = [IO.Path]::GetFullPath($PlanningRoot)
    $worktreeSet = [System.Collections.Generic.List[string]]::new()
    foreach ($worktreePath in @($WorktreePaths) + @($planningRootFull)) {
      $fullPath = [IO.Path]::GetFullPath($worktreePath)
      if (-not @($worktreeSet | Where-Object { [StringComparer]::OrdinalIgnoreCase.Equals($_, $fullPath) })) {
        [void]$worktreeSet.Add($fullPath)
      }
    }
    $worktreeFullPaths = $worktreeSet.ToArray()
    $phases = [ordered]@{}
    $failures = [System.Collections.Generic.List[string]]::new()

    $phases.Context = Get-SprintEndContext -GitRoot $gitRootFull -CurrentPath $planningRootFull
    if (-not $phases.Context.Ok) { [void]$failures.Add('Context') }

    $closePlan = foreach ($worktreePath in $worktreeFullPaths) {
      $leaf = Split-Path -Path $worktreePath -Leaf
      $stableName = $leaf -replace '-wt-\d+-Sprint-\d{4}-work-items$', ''
      [PSCustomObject]@{
        WorktreePath             = $worktreePath
        WorktreeName             = $leaf
        RepositoryName           = $stableName
        IsPlanningWorktree       = [StringComparer]::OrdinalIgnoreCase.Equals($worktreePath, $planningRootFull)
        PullRequestClosePlanned  = [bool]($CreatePullRequests -or $MergePullRequests)
        PullRequestMergePlanned  = [bool]$MergePullRequests
        BranchDeletePlanned      = [bool]$WriteHandoff
        WorktreeRemovalPlanned   = [bool]$WriteHandoff
      }
    }
    $phases.ClosePlan = @($closePlan)

    # Task 14.10. Every worktree this close will mutate must be a sprint
    # worktree. Gate the whole close plan once, before any phase runs, so a
    # stable path substituted into WorktreePaths is rejected up front instead of
    # surfacing incidentally from inside whichever helper happens to touch it
    # first. This is the regression boundary for the Sprint 0013 behavior that
    # wrote remediation changes into stable worktrees.
    $phases.WriteTargetBoundary = Test-SprintEndWriteTarget `
      -Path $worktreeFullPaths `
      -GitRoot $gitRootFull `
      -Operation 'SprintEndClosePlan'
    if (-not $phases.WriteTargetBoundary.Ok) { [void]$failures.Add('WriteTargetBoundary') }

    # Task 14.11. Resolve every approval concern deterministically before any
    # phase asks the operator anything, so a single authorization is recorded
    # once rather than re-evaluated by each layer that can prompt.
    $approvalParameters = @{
      MergePullRequests           = [bool]$MergePullRequests
      MergeAuthorizationConfirmed = [bool]$MergeAuthorizationConfirmed
      DelegationMode              = $DelegationMode
      WorktreePaths               = $worktreeFullPaths
    }
    if ($PSBoundParameters.ContainsKey('DelegatedAuthorizationSource')) {
      $approvalParameters.DelegatedAuthorizationSource = $DelegatedAuthorizationSource
    }
    $phases.ApprovalPlan = Get-SprintEndApprovalPlan @approvalParameters
    if (-not $phases.ApprovalPlan.Ok) { [void]$failures.Add('ApprovalPlan') }

    $phases.CommandSurface = Test-SprintEndCommandSurface
    if (-not $phases.CommandSurface.Ok) { [void]$failures.Add('CommandSurface') }

    $prerequisiteParameters = @{
      RequiredRepoWorktrees = $worktreeFullPaths
      BuiltModule           = $BuiltModule
    }
    # Task 14.11. When no selected worktree tracks a packages.lock.json, the
    # lock-file guard is skipped because it cannot apply -- not because anyone
    # answered a prompt about runner availability.
    $lockFileConcern = @($phases.ApprovalPlan.Concerns | Where-Object Concern -eq 'NuGetLockFileRunner') | Select-Object -First 1
    if ($lockFileConcern -and $lockFileConcern.Decision -eq 'NotApplicable') {
      $prerequisiteParameters.SkipLockFileGuard = $true
    }
    $phases.Prerequisites = Test-SprintPrerequisites @prerequisiteParameters
    if (-not $phases.Prerequisites.AllOk) { [void]$failures.Add('Prerequisites') }

    $phases.WorktreeState = Test-SprintEndWorktreeState -WorktreePaths $worktreeFullPaths
    if (-not $phases.WorktreeState.Ok) { [void]$failures.Add('WorktreeState') }

    if ($VerifyCheckpoints -and $phases.Context.Ok) {
      $coverageParameters = @{
        PlanningRoot               = $planningRootFull
        SprintNumber               = [int]$phases.Context.ClosedSprintNumber
        WorktreePaths              = $worktreeFullPaths
        ExternalDurabilityEvidence = $ExternalDurabilityEvidence
        RequiredExternalReplicaKind = $RequiredExternalReplicaKind
      }
      if ($PSBoundParameters.ContainsKey('ExternalDurabilityOverride')) {
        $coverageParameters.ExternalDurabilityOverride = $ExternalDurabilityOverride
      }
      $phases.CheckpointCoverage = Test-SprintCheckpointCoverage @coverageParameters
      if (-not $phases.CheckpointCoverage.Ok) {
        [void]$failures.Add('CheckpointCoverage')
      }
    } else {
      $phases.CheckpointCoverage = $null
    }

    $checkpointConfirmed = [bool](
      $VerifyCheckpoints -and
      $null -ne $phases.CheckpointCoverage -and
      $phases.CheckpointCoverage.Ok
    )
    if ($ApplyBoundary -and -not $checkpointConfirmed) {
      [void]$failures.Add('CheckpointCoverageRequiredForBoundary')
    }
    if (($WriteHandoff -or $CleanupInfrastructure) -and -not $checkpointConfirmed) {
      [void]$failures.Add('ExternalDurabilityRequiredForTeardown')
    }

    $phases.RetrospectiveNotebook = [PSCustomObject]@{ Ok = $true; Message = 'Notebook check skipped.' }
    if ($phases.Context.Ok) {
      $notebookName = "Notebook-SprintWorkSession-$($phases.Context.ClosedSprintNumber)-End.md"
      $notebookPath = Join-Path $planningRootFull 'SprintRetrospective' | Join-Path -ChildPath $notebookName
      if (-not (Test-Path -LiteralPath $notebookPath -PathType Leaf)) {
        $phases.RetrospectiveNotebook.Ok = $false
        $phases.RetrospectiveNotebook.Message = "Closing sprint retrospective notebook not found at: $notebookPath"
        [void]$failures.Add('RetrospectiveNotebook')
        Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Error -Message $phases.RetrospectiveNotebook.Message
      } else {
        $phases.RetrospectiveNotebook.Message = "Closing sprint retrospective notebook found: $notebookName"
      }
    }

    if ($failures.Count -eq 0 -and $ApplyBoundary) {
      $boundaryParameters = @{
        EvidenceRoot = $EvidenceRoot
        Boundary                    = 'End'
        GitRoot                     = $gitRootFull
        SharedVSCodeWorktreePath    = [IO.Path]::GetFullPath($SharedVSCodeWorktreePath)
        WorktreePaths               = $worktreeFullPaths
        ProfiledRemotingPolicy      = $ProfiledRemotingPolicy
        AllowUserGlobalWrite        = $true
        CheckpointConfirmed         = $checkpointConfirmed
        Confirm                     = $false
      }
      if ($WhatIfPreference) { $boundaryParameters.WhatIf = $true }
      if ($PSBoundParameters.ContainsKey('SkipSharedVSCodeSettings')) {
        $boundaryParameters.SkipSharedVSCodeSettings = [bool]$SkipSharedVSCodeSettings
      }
      if ($PSBoundParameters.ContainsKey('LoginScriptPath')) { $boundaryParameters.LoginScriptPath = $LoginScriptPath }
      $phases.BoundaryReset = Set-SprintBoundaryContext @boundaryParameters @hostDispositionParameters
      if (@($phases.BoundaryReset.Errors).Count -gt 0) { [void]$failures.Add('BoundaryReset') }

      $templateResults = [System.Collections.Generic.List[object]]::new()
      foreach ($worktreePath in $worktreeFullPaths) {
        $workspaceFiles = @(Get-ChildItem -LiteralPath $worktreePath -Filter '*.code-workspace' -File -ErrorAction SilentlyContinue |
            Select-Object -ExpandProperty FullName)
        if ($workspaceFiles.Count -gt 0) {
          try {
            $assertionParameters = @{ WorkspaceFiles = $workspaceFiles }
            if ($WhatIfPreference) { $assertionParameters.WhatIf = $true }
            $assertion = Assert-MainBranchTemplateRef @assertionParameters
            [void]$templateResults.Add([PSCustomObject]@{
                Path = $worktreePath
                Ok = $true
                PlannedAfterBoundary = [bool]$WhatIfPreference
                CurrentStateWouldThrow = [bool]$assertion.WouldThrow
                Result = $assertion
              })
          } catch {
            [void]$templateResults.Add([PSCustomObject]@{ Path = $worktreePath; Ok = $false; Error = $_.Exception.Message })
            [void]$failures.Add('TemplateRef')
          }
        }
      }
      $phases.TemplateRef = $templateResults.ToArray()
    } else {
      $phases.BoundaryReset = $null
      $phases.TemplateRef = @()
    }

    # Independently audit settings before any close effect, even when settings
    # or boundary application was skipped. A post-cleanup audit is too late.
    $phases.SettingsPreCleanup = $null
    if ($failures.Count -eq 0 -and ($CleanupInfrastructure -or $WriteHandoff -or $CreatePullRequests -or $MergePullRequests)) {
      try {
        if (-not (Get-Command -Name 'Set-UserSettingsSymlink' -ErrorAction SilentlyContinue)) {
          . (Join-Path $PSScriptRoot '../private/Set-UserSettingsSymlink.ps1')
        }
        $phases.SettingsPreCleanup = Set-UserSettingsSymlink -SharedVSCodeWorktreePath (Join-Path $gitRootFull 'SharedVSCode') -CheckOnly -WorktreePaths $worktreeFullPaths -Confirm:$false
        if ($null -eq $phases.SettingsPreCleanup -or -not $phases.SettingsPreCleanup.Ok) { throw 'Settings must target readable stable SharedVSCode before closing sprint worktrees.' }
      } catch {
        $phases.SettingsPreCleanup = [PSCustomObject]@{ Ok = $false; Error = $_.Exception.Message }
        [void]$failures.Add('SettingsPreCleanup')
      }
    }
    # Teardown without a boundary application still requires a read-only pair
    # audit before any handoff or infrastructure cleanup can proceed. The final
    # audit alone is too late to protect a target in a removed worktree.
    $phases.LoginScheduledTasksPreCleanup = $null
    if ($failures.Count -eq 0 -and -not $ApplyBoundary -and ($CleanupInfrastructure -or $WriteHandoff -or $CreatePullRequests -or $MergePullRequests)) {
      try {
        if (-not (Get-Command -Name 'Set-SprintLoginScheduledTaskTarget' -ErrorAction SilentlyContinue)) {
          $loginHelperPath = Join-Path $PSScriptRoot '../private/Set-SprintLoginScheduledTaskTarget.ps1'
          if (-not (Test-Path -LiteralPath $loginHelperPath -PathType Leaf)) { throw "Required helper not found: $loginHelperPath" }
          . $loginHelperPath
        }
        $loginAuditParameters = @{
          Boundary = 'End'
          GitRoot = $gitRootFull
          WorktreePaths = $worktreeFullPaths
          CheckOnly = $true
          Confirm = $false
        }
        if ($PSBoundParameters.ContainsKey('LoginScriptPath')) { $loginAuditParameters.LoginScriptPath = $LoginScriptPath }
        $phases.LoginScheduledTasksPreCleanup = Set-SprintLoginScheduledTaskTarget @loginAuditParameters @hostDispositionParameters
        if ($null -eq $phases.LoginScheduledTasksPreCleanup -or -not $phases.LoginScheduledTasksPreCleanup.Ok) {
          [void]$failures.Add('LoginScheduledTasksPreCleanup')
        }
      } catch {
        $phases.LoginScheduledTasksPreCleanup = [PSCustomObject]@{ Ok = $false; Failures = @($_.Exception.Message) }
        [void]$failures.Add('LoginScheduledTasksPreCleanup')
        Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Error -Message "Login pair pre-cleanup audit failed: $($_.Exception.Message)"
      }
    }

    # Task 16.91.b (SC-0470, R-38). Nothing under _generated may reach a stable
    # branch, and cited evidence must be relocated before it can be cleared.
    # This read-only gate guards every close effect, including dry runs.
    $closeEffectRequested = [bool]($ClearGeneratedArtifacts -or $CreatePullRequests -or $MergePullRequests -or
      $WriteHandoff -or $CleanupInfrastructure)
    $phases.GeneratedArtifacts = $null
    if ($failures.Count -eq 0 -and $closeEffectRequested) {
      try {
        if (-not (Get-Command -Name 'Get-SprintGeneratedArtifactState' -ErrorAction SilentlyContinue)) {
          . (Join-Path $PSScriptRoot '../private/Get-SprintGeneratedArtifactState.ps1')
        }
        $generatedParameters = @{ WorktreePaths = $worktreeFullPaths; PlanningRoot = $planningRootFull }
        if ($PSBoundParameters.ContainsKey('GeneratedArtifactDisposition')) { $generatedParameters.GeneratedArtifactDisposition = $GeneratedArtifactDisposition }
        $phases.GeneratedArtifacts = Get-SprintGeneratedArtifactState @generatedParameters
        if (-not $phases.GeneratedArtifacts.Ok) { [void]$failures.Add('GeneratedArtifacts') }
      } catch {
        $phases.GeneratedArtifacts = [PSCustomObject]@{ Ok = $false; Failures = @($_.Exception.Message) }
        [void]$failures.Add('GeneratedArtifacts')
      }
    }

    # Task 16.91.a. Restore the pre-merge clear that the typed-lifecycle
    # rewrite dropped, so sprint _generated never rides into stable.
    $phases.GeneratedClear = $null
    if ($failures.Count -eq 0 -and $ClearGeneratedArtifacts -and $phases.Context.Ok) {
      $clearParameters = @{
        SprintNumber  = ('{0:D4}' -f [int]$phases.Context.ClosedSprintNumber)
        GitRoot       = $gitRootFull
        WorktreePaths = $worktreeFullPaths
        PlanningRoot  = $planningRootFull
        Force         = $true
        Confirm       = $false
      }
      if ($PSBoundParameters.ContainsKey('GeneratedArtifactDisposition')) { $clearParameters.GeneratedArtifactDisposition = $GeneratedArtifactDisposition }
      if ($WhatIfPreference) { $clearParameters.WhatIf = $true }
      try {
        $phases.GeneratedClear = Clear-SprintGeneratedArtifacts @clearParameters
        if ($phases.GeneratedClear.blocked -or @($phases.GeneratedClear.errors).Count -gt 0) {
          [void]$failures.Add('GeneratedClear')
        }
      } catch {
        $phases.GeneratedClear = [PSCustomObject]@{ blocked = $true; errors = @($_.Exception.Message) }
        [void]$failures.Add('GeneratedClear')
      }
    }

    # Task 14.11. A live merge runs only after the operator authorization is
    # recorded. The dry run plans the merge without it, because -WhatIf mutates
    # nothing; a live run refuses rather than raising the prompt a second time
    # from inside a phase the operator has already approved as a whole.
    $mergeAuthorized = [bool]($MergeAuthorizationConfirmed -or $WhatIfPreference)
    if ($MergePullRequests -and -not $mergeAuthorized) {
      [void]$failures.Add('MergeAuthorizationRequired')
      Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Error `
        -Message 'A live pull-request merge was requested without recorded operator authorization. Re-run with -MergeAuthorizationConfirmed after the operator approves the dry run.'
    }

    $githubResults = [System.Collections.Generic.List[object]]::new()
    if ($failures.Count -eq 0 -and ($CreatePullRequests -or $MergePullRequests)) {
      foreach ($worktreePath in $worktreeFullPaths) {
        $githubParameters = @{
          RepoPath        = $worktreePath
          CreateIfMissing = [bool]$CreatePullRequests
          Merge           = [bool]$MergePullRequests
          Confirm         = $false
        }
        if ($WhatIfPreference) { $githubParameters.WhatIf = $true }
        try {
          $githubResult = Invoke-SprintEndGitHubClose @githubParameters
          if ($WhatIfPreference) {
            $githubResult | Add-Member -NotePropertyName PlannedAfterDryRun -NotePropertyValue $true -Force
            $githubResult | Add-Member -NotePropertyName CurrentStateOk -NotePropertyValue ([bool]$githubResult.Ok) -Force
          }
          [void]$githubResults.Add($githubResult)
          if (-not $WhatIfPreference -and -not $githubResult.Ok) {
            [void]$failures.Add("GitHub:$($githubResult.Repository)")
          }
        } catch {
          [void]$githubResults.Add([PSCustomObject]@{
              RepoPath = $worktreePath; Ok = $false; Error = $_.Exception.Message
            })
          [void]$failures.Add("GitHub:$worktreePath")
        }
      }
    }
    $phases.GitHub = $githubResults.ToArray()

    if ($failures.Count -eq 0 -and $ArchiveHistory -and $phases.Context.Ok) {
      $historyParameters = @{
        PlanningRoot = $planningRootFull
        SprintNumber = [int]$phases.Context.ClosedSprintNumber
        Confirm = $false
      }
      if ($WhatIfPreference) { $historyParameters.WhatIf = $true }
      $phases.History = Save-SprintHistoryArtifacts @historyParameters
      if (-not $phases.History.Ok) { [void]$failures.Add('History') }
    } else {
      $phases.History = $null
    }

    if ($failures.Count -eq 0 -and $CloseOverview -and $phases.Context.Ok) {
      $overviewParameters = @{
        GitRoot       = $gitRootFull
        PlanningRoot  = $planningRootFull
        SprintNumber  = [int]$phases.Context.ClosedSprintNumber
        Confirm       = $false
      }
      if ($WhatIfPreference) { $overviewParameters.WhatIf = $true }
      $phases.Overview = Invoke-SprintEndOverviewClose @overviewParameters
      if (-not $phases.Overview.Ok) { [void]$failures.Add('Overview') }
    } else {
      $phases.Overview = $null
    }

    if ($failures.Count -eq 0 -and $WriteHandoff) {
      $handoffParameters = @{
        EvidenceRoot = $EvidenceRoot
        GitRoot       = $gitRootFull
        WorktreePaths = $worktreeFullPaths
        SprintNumber  = $phases.Context.ClosedSprintNumber
        ProfiledRemotingPolicy = $ProfiledRemotingPolicy
        Confirm       = $false
      }
      if ($WhatIfPreference) { $handoffParameters.WhatIf = $true }
      if ($PSBoundParameters.ContainsKey('DatabaseCleanupTargets')) {
        $handoffParameters.DatabaseCleanupTargets = $DatabaseCleanupTargets
      }
      try {
        $phases.Handoff = New-SprintEndHandoff @handoffParameters @hostDispositionParameters
      } catch {
        $phases.Handoff = [PSCustomObject]@{
          Ok = $false
          Error = $_.Exception.Message
          WorktreePaths = $worktreeFullPaths
        }
        [void]$failures.Add('Handoff')
      }
    } else {
      $phases.Handoff = $null
    }

    if ($failures.Count -eq 0 -and $CleanupInfrastructure) {
      $cleanupParameters = @{
        EvidenceRoot = $EvidenceRoot
        GitRoot = $gitRootFull
        WorktreePaths = $worktreeFullPaths
        ProfiledRemotingPolicy = $ProfiledRemotingPolicy
        Apply   = $true
        Confirm = $false
      }
      if ($WhatIfPreference) { $cleanupParameters.WhatIf = $true }
      if ($PSBoundParameters.ContainsKey('DatabaseCleanupTargets')) {
        $cleanupParameters.DatabaseCleanupTargets = $DatabaseCleanupTargets
      }
      if ($PSBoundParameters.ContainsKey('LoginScriptPath')) { $cleanupParameters.LoginScriptPath = $LoginScriptPath }
      $phases.InfrastructureCleanup = Invoke-SprintEndInfrastructureCleanup @cleanupParameters @hostDispositionParameters
      if (-not $phases.InfrastructureCleanup.Ok) { [void]$failures.Add('InfrastructureCleanup') }
    } else {
      $phases.InfrastructureCleanup = $null
    }

    if (-not $WhatIfPreference -and ($ApplyBoundary -or $CleanupInfrastructure)) {
      $finalBoundaryParameters = @{
        GitRoot = $gitRootFull
        SearchRoots = $worktreeFullPaths
        WorktreePaths = $worktreeFullPaths
        TestFreshShell = [bool]$TestFreshShell
      }
      if ($PSBoundParameters.ContainsKey('LoginScriptPath')) { $finalBoundaryParameters.LoginScriptPath = $LoginScriptPath }
      $phases.FinalBoundary = Test-SprintEndBoundaryState @finalBoundaryParameters @hostDispositionParameters
      if (-not $phases.FinalBoundary.Ok) { [void]$failures.Add('FinalBoundary') }
    } else {
      $phases.FinalBoundary = [PSCustomObject]@{
        Ok = $true
        Planned = [bool]($ApplyBoundary -or $CleanupInfrastructure)
        Skipped = $true
        SearchRoots = $worktreeFullPaths
        TestFreshShell = [bool]$TestFreshShell
        Detail = 'Final boundary verification is planned after live mutations are applied.'
      }
    }

    $uniqueFailures = @($failures | Select-Object -Unique)
    $result = [PSCustomObject]@{
      HostDisposition = $hostDispositionParameters['HostDisposition']
      Ok                         = ($uniqueFailures.Count -eq 0)
      DryRun                     = [bool]$WhatIfPreference
      ClosedSprintNumber         = $phases.Context.ClosedSprintNumber
      NextSprintNumber           = $phases.Context.NextSprintNumber
      Phases                     = [PSCustomObject]$phases
      Failures                   = $uniqueFailures
      DatabaseCleanupMode        = 'SprintDatabasesOnly'
      BitwardenSecretsRemoved    = $false
      SqlInstancesRetained       = $true
      SyntheticTaskCompleted     = $false
      StableWorktreeWritesPlanned = @($phases.WriteTargetBoundary.BlockedPaths)
      OperatorPromptsRequired    = @($phases.ApprovalPlan.RequiredPrompts)
    }
    if (-not $result.Ok -and $ThrowOnFailure) {
      throw "SprintEnd lifecycle failed: $($result.Failures -join ', ')."
    }
    return $result
  }

  end {
    Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Debug -Message 'Function completed'
  }
}
