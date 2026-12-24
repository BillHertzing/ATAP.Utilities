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

  .PARAMETER GeneratedArtifactArchive
  Optional folder of a checked copy of the sprint's _generated folders, passed
  to each clear guard. Cited files and folders that the copy holds unchanged no
  longer block the close.

  .PARAMETER CreatePullRequests
  Creates missing draft PRs and ensures closing keywords. Like every close
  effect, it first requires the GeneratedArtifacts gate (Task 16.91.b): no
  tracked `_generated/` file in any selected worktree, and no board or
  InformationForTheFuture citation of an existing `_generated/` path.

  .PARAMETER MergePullRequests
  Merges ready PRs and verifies originating issues close. Creating or merging
  PRs is refused for every repository while any selected worktree has
  uncommitted files, sprint settings, commits that its GitHub branch or merged
  PR does not have, or a PR that cannot merge. WhatIf reports the same refusals.
  When both PR switches are used, missing PRs are created and checked before
  the first merge. A failed merge stops the remaining ones.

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
  Copies dotted sprint task artifacts into SprintHistory before any PR work.
  New copies must be committed and pushed before a merge or teardown, so run
  this together with -ApplyBoundary, commit, then run the merge.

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
    Archives the selected Overview.SprintNNNN.code-workspace before any PR work.
    Updating Overview.code-workspace and removing the sprint workspace wait for
    the merge, or for a run without boundary or PR work, and for the archived
    copy to be committed.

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

  .PARAMETER RetainedGeneratedArtifacts
  Keeps the sprint _generated folders and worktrees. Requires
  -GeneratedArtifactArchive and a passing GeneratedArtifacts gate, and cannot be
  used with -ClearGeneratedArtifacts. A -WhatIf run reports in
  Phases.FinalBoundary what the final check will say about _generated.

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
    [string]$GeneratedArtifactArchive,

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
    [switch]$RetainedGeneratedArtifacts,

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
    if ($RetainedGeneratedArtifacts) {
      if ($ClearGeneratedArtifacts) { throw '-RetainedGeneratedArtifacts cannot be used together with -ClearGeneratedArtifacts.' }
      if ([string]::IsNullOrWhiteSpace($GeneratedArtifactArchive)) { throw '-RetainedGeneratedArtifacts requires -GeneratedArtifactArchive.' }
    }
    # The choice is not remembered between runs: a later handoff without either
    # switch would remove worktrees whose _generated folders were copied to keep.
    if ($WriteHandoff -and -not [string]::IsNullOrWhiteSpace($GeneratedArtifactArchive) -and
        -not $RetainedGeneratedArtifacts -and -not $ClearGeneratedArtifacts) {
      throw '-WriteHandoff with -GeneratedArtifactArchive requires -RetainedGeneratedArtifacts or -ClearGeneratedArtifacts.'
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

    if (-not (Get-Command -Name 'Get-SprintEndMergeBlocker' -ErrorAction SilentlyContinue)) {
      . (Join-Path $PSScriptRoot '../private/Get-SprintEndMergeBlocker.ps1')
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
        BranchDeletePlanned      = [bool]($WriteHandoff -and -not $RetainedGeneratedArtifacts)
        WorktreeRemovalPlanned   = [bool]($WriteHandoff -and -not $RetainedGeneratedArtifacts)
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

    # Built here: inside the script block $PSBoundParameters would be the block's own.
    $generatedParameters = @{ WorktreePaths = $worktreeFullPaths; PlanningRoot = $planningRootFull }
    if ($PSBoundParameters.ContainsKey('GeneratedArtifactDisposition')) { $generatedParameters.GeneratedArtifactDisposition = $GeneratedArtifactDisposition }
    if ($PSBoundParameters.ContainsKey('GeneratedArtifactArchive')) { $generatedParameters.GeneratedArtifactArchive = $GeneratedArtifactArchive }
    $runGeneratedArtifactGate = {
      try {
        if (-not (Get-Command -Name 'Get-SprintGeneratedArtifactState' -ErrorAction SilentlyContinue)) {
          . (Join-Path $PSScriptRoot '../private/Get-SprintGeneratedArtifactState.ps1')
        }
        $phases.GeneratedArtifacts = Get-SprintGeneratedArtifactState @generatedParameters
        if (-not $phases.GeneratedArtifacts.Ok) { [void]$failures.Add('GeneratedArtifacts') }
      } catch {
        $phases.GeneratedArtifacts = [PSCustomObject]@{ Ok = $false; Failures = @($_.Exception.Message) }
        [void]$failures.Add('GeneratedArtifacts')
      }
    }
    # With retention, check the copy before the boundary reset: the reset rewrites
    # its own receipt under _generated. Nothing is deleted, so the earlier result
    # stands for this run.
    if ($failures.Count -eq 0 -and $RetainedGeneratedArtifacts) {
      . $runGeneratedArtifactGate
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
        if ($null -eq $phases.SettingsPreCleanup -or -not $phases.SettingsPreCleanup.Ok) {
          # A dry run cannot apply the boundary reset, so when this command would apply it, a link that still
          # points to this close's SharedVSCode sprint worktree is expected. Otherwise the live command refuses too.
          $pending = $WhatIfPreference -and $ApplyBoundary -and -not $SkipSharedVSCodeSettings -and "$($phases.SettingsPreCleanup.Error)" -like 'Settings target mismatch:*' -and
            [IO.Path]::GetFullPath([string]@($phases.SettingsPreCleanup.Before.Target)[0], (Split-Path -Path $phases.SettingsPreCleanup.Before.Path -Parent)) -eq
            [IO.Path]::GetFullPath((Join-Path $SharedVSCodeWorktreePath 'UserSettings.jsonc'))
          if (-not $pending) { throw 'Settings must target readable stable SharedVSCode before closing sprint worktrees.' }
          $message = 'pending: settings still point to the sprint worktree'
          $phases.SettingsPreCleanup | Add-Member -NotePropertyMembers @{ Pending = $true; Message = $message }
          Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Important -Tag 'Warning' -Message $message
        }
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
      $WriteHandoff -or $CleanupInfrastructure -or $RetainedGeneratedArtifacts)
    if ($failures.Count -eq 0 -and $closeEffectRequested -and -not $phases.Contains('GeneratedArtifacts')) {
      . $runGeneratedArtifactGate
    }
    if (-not $phases.Contains('GeneratedArtifacts')) { $phases.GeneratedArtifacts = $null }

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
      if ($PSBoundParameters.ContainsKey('GeneratedArtifactArchive')) { $clearParameters.GeneratedArtifactArchive = $GeneratedArtifactArchive }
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

    # The history and overview copies belong in the Planning pull request. Written
    # after the merge they would never reach main, and teardown would remove them.
    $phases.History = $null
    $phases.OverviewArchive = $null
    $archiveFiles = [System.Collections.Generic.List[string]]::new()
    if ($failures.Count -eq 0 -and $ArchiveHistory -and $phases.Context.Ok) {
      $historyParameters = @{
        PlanningRoot = $planningRootFull
        SprintNumber = [int]$phases.Context.ClosedSprintNumber
        Confirm = $false
      }
      if ($WhatIfPreference) { $historyParameters.WhatIf = $true }
      try {
        $phases.History = Save-SprintHistoryArtifacts @historyParameters
        if (-not $phases.History.Ok) { [void]$failures.Add('History') }
        foreach ($file in @($phases.History.Files | Where-Object { $_ })) { [void]$archiveFiles.Add([string]$file.Destination) }
      } catch {
        $phases.History = [PSCustomObject]@{ Ok = $false; Error = $_.Exception.Message }
        [void]$failures.Add("History: $($_.Exception.Message)")
      }
    }
    if ($failures.Count -eq 0 -and $CloseOverview -and $phases.Context.Ok) {
      $overviewParameters = @{
        GitRoot       = $gitRootFull
        PlanningRoot  = $planningRootFull
        SprintNumber  = [int]$phases.Context.ClosedSprintNumber
        Confirm       = $false
      }
      if ($WhatIfPreference) { $overviewParameters.WhatIf = $true }
      try {
        $phases.OverviewArchive = Invoke-SprintEndOverviewClose @overviewParameters -ArchiveOnly
        if (-not $phases.OverviewArchive.Ok) { [void]$failures.Add('Overview') }
        if ($phases.OverviewArchive.ArchiveWorkspacePath) { [void]$archiveFiles.Add([string]$phases.OverviewArchive.ArchiveWorkspacePath) }
      } catch {
        $phases.OverviewArchive = [PSCustomObject]@{ Ok = $false; Error = $_.Exception.Message }
        [void]$failures.Add("Overview: $($_.Exception.Message)")
      }
    }
    $archiveMissing = @($archiveFiles | Where-Object { -not (Test-Path -LiteralPath $_ -PathType Leaf) } |
        ForEach-Object { [IO.Path]::GetRelativePath($planningRootFull, $_).Replace('\', '/') })
    $archiveWritten = @($archiveFiles | Where-Object { Test-Path -LiteralPath $_ -PathType Leaf })
    $archiveUncommitted = @()
    if ($failures.Count -eq 0 -and $archiveWritten.Count -gt 0) {
      try {
        # --ignored: an ignored copy would never be committed either.
        $archiveStatus = Invoke-SprintEndNativeCommand -FilePath 'git' -ArgumentList (
          @('-C', $planningRootFull, 'status', '--porcelain=v1', '--untracked-files=all', '--ignored', '--') + $archiveWritten)
        $archiveUncommitted = @($archiveStatus.Output | Where-Object { $_ -match '^[ MADRCUT?!]{2} ' } | ForEach-Object { $_.Substring(3).Trim('"') })
      } catch {
        [void]$failures.Add("ArchiveState: $($_.Exception.Message)")
      }
    }
    $phases.ArchivePending = @($archiveMissing + $archiveUncommitted)
    if (-not $WhatIfPreference -and $phases.ArchivePending.Count -gt 0 -and
      ($WriteHandoff -or $CleanupInfrastructure) -and -not ($CreatePullRequests -or $MergePullRequests)) {
      [void]$failures.Add("ArchiveNotCommitted: $($phases.ArchivePending -join ', '). Commit, push and merge these before the teardown steps.")
    }

    # Teardown removes the worktrees, and closing the overview removes its original.
    # Without a merge in this run, both need the current commits to be in main already.
    $phases.TeardownReadiness = $null
    $overviewUnmerged = $null
    $teardownRequested = [bool]($WriteHandoff -or $CleanupInfrastructure)
    if ($failures.Count -eq 0 -and -not $MergePullRequests -and ($teardownRequested -or $CloseOverview)) {
      $teardownFailures = [System.Collections.Generic.List[string]]::new()
      foreach ($worktreePath in @($teardownRequested ? $worktreeFullPaths : $planningRootFull)) {
        # The state check above already refuses a folder that is not a Git worktree.
        if (-not (Test-Path -LiteralPath (Join-Path $worktreePath '.git'))) { continue }
        try {
          $reason = (Get-SprintEndMergeBlocker -RepoPath $worktreePath -RequireMerged).Reason
        } catch {
          $reason = "GitHub could not be checked: $($_.Exception.Message)"
        }
        if ($reason) {
          $repositoryName = @($phases.ClosePlan | Where-Object WorktreePath -EQ $worktreePath)[0].RepositoryName
          [void]$teardownFailures.Add("$repositoryName is not ready for teardown: $reason.")
          if ($worktreePath -eq $planningRootFull) { $overviewUnmerged = $reason }
        }
      }
      if ($teardownRequested) {
        $phases.TeardownReadiness = [PSCustomObject]@{ Ok = ($teardownFailures.Count -eq 0); Failures = $teardownFailures.ToArray() }
        foreach ($teardownFailure in $teardownFailures) {
          [void]$failures.Add("TeardownReadiness: $teardownFailure")
          Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Error -Message "Teardown refused for all repositories. $teardownFailure"
        }
      }
    }

    # The GitHub merge takes what is on the remote branch, so anything that is
    # uncommitted or unpushed would be lost. Every worktree is checked before the
    # first pull request is touched.
    $phases.MergeReadiness = $null
    $needsPullRequest = [System.Collections.Generic.List[string]]::new()
    if ($failures.Count -eq 0 -and ($CreatePullRequests -or $MergePullRequests)) {
      # Blockers need a person to act. Pending items are earlier steps of this close.
      $readinessBlockers = [System.Collections.Generic.List[string]]::new()
      $readinessPending = [System.Collections.Generic.List[string]]::new()
      $readinessState = $null
      try {
        # Every change counts here, including the paths this check calls expected.
        $readinessState = Test-SprintEndWorktreeState -WorktreePaths $worktreeFullPaths
        if (-not $readinessState.Ok) {
          foreach ($stateFailure in @($readinessState.Failures)) { [void]$readinessBlockers.Add([string]$stateFailure) }
          if ($readinessBlockers.Count -eq 0) { [void]$readinessBlockers.Add('The worktree state could not be confirmed.') }
        }
      } catch {
        [void]$readinessBlockers.Add("The worktree state could not be read: $($_.Exception.Message)")
      }
      if ($archiveMissing.Count -gt 0) {
        [void]$readinessPending.Add("_Planning still needs its sprint archive, which must be committed and pushed before the merge: $($archiveMissing -join ', '). Run the same archive switches without pull request switches first.")
      }
      foreach ($worktreePath in $worktreeFullPaths) {
        $repositoryName = @($phases.ClosePlan | Where-Object WorktreePath -EQ $worktreePath)[0].RepositoryName
        $entry = @($readinessState.PerWorktree | Where-Object { $_ -and $_.Path -eq $worktreePath }) | Select-Object -First 1
        # Not 'ForEach-Object Path': that form obeys WhatIf and would return nothing in a dry run.
        $changedFiles = @(@(@($entry.ExpectedChanges) + @($entry.UnexpectedChanges) | Where-Object { $_ }).Path | Where-Object { $_ })
        if ($changedFiles.Count -gt 0) {
          $shown = ($changedFiles | Select-Object -First 20) -join ', '
          if ($changedFiles.Count -gt 20) { $shown += " and $($changedFiles.Count - 20) more" }
          [void]$readinessBlockers.Add("$repositoryName has uncommitted changes: $shown. Commit and push them, then re-run.")
        }
        # Checked even without -ApplyBoundary, which is when a forgotten reset would go unseen.
        $workspaceFiles = @(Get-ChildItem -LiteralPath $worktreePath -Filter '*.code-workspace' -File -ErrorAction SilentlyContinue).FullName
        if ($workspaceFiles) {
          try {
            # -WhatIf makes this command return its findings instead of throwing; it never writes.
            $settingsCheck = Assert-MainBranchTemplateRef -WorkspaceFiles $workspaceFiles -WhatIf
            if ($settingsCheck.WouldThrow) {
              $settingsMessage = "$repositoryName still needs its boundary reset, which must be committed and pushed before the merge: $(@($settingsCheck.Violations) -join '; '). Run -ApplyBoundary without pull request switches first."
              if ($ApplyBoundary) { [void]$readinessPending.Add($settingsMessage) } else { [void]$readinessBlockers.Add($settingsMessage) }
            }
          } catch {
            [void]$readinessBlockers.Add("$repositoryName settings could not be checked: $($_.Exception.Message)")
          }
        }
        # The state check above already refuses a folder that is not a Git worktree.
        if (Test-Path -LiteralPath (Join-Path $worktreePath '.git')) {
          try {
            $mergeBlocker = Get-SprintEndMergeBlocker -RepoPath $worktreePath -CreateIfMissing:$CreatePullRequests -Merge:$MergePullRequests
            if ($mergeBlocker.Reason) { [void]$readinessBlockers.Add("$repositoryName is not ready to merge: $($mergeBlocker.Reason).") }
            if ($mergeBlocker.NeedsPullRequest) { [void]$needsPullRequest.Add($worktreePath) }
          } catch {
            [void]$readinessBlockers.Add("$repositoryName is not ready to merge: GitHub could not be checked: $($_.Exception.Message).")
          }
        }
      }
      $readinessFailures = @($readinessBlockers) + @($readinessPending)
      $phases.MergeReadiness = [PSCustomObject]@{
        Ok               = ($readinessFailures.Count -eq 0)
        Failures         = $readinessFailures
        Blockers         = $readinessBlockers.ToArray()
        # Conflicts and checks cannot be read until these pull requests exist.
        NeedsPullRequest = $needsPullRequest.ToArray()
        WorktreeState    = $readinessState
      }
      foreach ($readinessFailure in $readinessFailures) {
        [void]$failures.Add("MergeReadiness: $readinessFailure")
        Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Error -Message "Pull request work refused for all repositories. $readinessFailure"
      }
    }

    # Create missing pull requests first, and check them too, so a conflict in the
    # last repository is found before the first one merges.
    if ($failures.Count -eq 0 -and -not $WhatIfPreference -and $MergePullRequests -and $needsPullRequest.Count -gt 0) {
      foreach ($worktreePath in $needsPullRequest) {
        $repositoryName = @($phases.ClosePlan | Where-Object WorktreePath -EQ $worktreePath)[0].RepositoryName
        try {
          [void](Invoke-SprintEndGitHubClose -RepoPath $worktreePath -CreateIfMissing -Confirm:$false)
          $reason = (Get-SprintEndMergeBlocker -RepoPath $worktreePath -Merge).Reason
        } catch {
          $reason = $_.Exception.Message
        }
        if ($reason) {
          $message = "$repositoryName is not ready to merge: $reason."
          $phases.MergeReadiness.Ok = $false
          $phases.MergeReadiness.Failures += $message
          $phases.MergeReadiness.Blockers += $message
          [void]$failures.Add("MergeReadiness: $message")
          Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Error -Message "No pull request was merged. $message"
        }
      }
    }

    $githubResults = [System.Collections.Generic.List[object]]::new()
    if ($failures.Count -eq 0 -and ($CreatePullRequests -or $MergePullRequests)) {
      foreach ($worktreePath in $worktreeFullPaths) {
        if ($failures.Count -gt 0 -and -not $WhatIfPreference) {
          [void]$githubResults.Add([PSCustomObject]@{
              RepoPath = $worktreePath; Ok = $false; Skipped = $true; Error = 'Not attempted because an earlier repository failed.'
            })
          continue
        }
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

    # The sprint workspace stays in place until its archived copy is committed and
    # the merge is done, because other steps and chats still read it.
    $phases.Overview = $null
    if ($failures.Count -eq 0 -and $CloseOverview -and $phases.Context.Ok) {
      if ($phases.ArchivePending.Count -gt 0 -or (-not $MergePullRequests -and ($ApplyBoundary -or $CreatePullRequests -or $overviewUnmerged))) {
        $phases.Overview = [PSCustomObject]@{ Ok = $true; Deferred = $true; Detail = 'The archive copy is written. The sprint workspace is removed after the merge.' }
      } else {
        try {
          $phases.Overview = Invoke-SprintEndOverviewClose @overviewParameters
          if (-not $phases.Overview.Ok) { [void]$failures.Add('Overview') }
        } catch {
          $phases.Overview = [PSCustomObject]@{ Ok = $false; Error = $_.Exception.Message }
          [void]$failures.Add("Overview: $($_.Exception.Message)")
        }
      }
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
      if ($RetainedGeneratedArtifacts) {
        $handoffParameters.RetainedGeneratedArtifacts = $true
        $handoffParameters.GeneratedArtifactArchive = $GeneratedArtifactArchive
      }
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

    # Retention applies only after the GeneratedArtifacts gate has passed.
    $retainGenerated = [bool]($RetainedGeneratedArtifacts -and $phases.GeneratedArtifacts -and $phases.GeneratedArtifacts.Ok)
    if (-not $WhatIfPreference -and ($ApplyBoundary -or $CleanupInfrastructure)) {
      $finalBoundaryParameters = @{
        GitRoot = $gitRootFull
        SearchRoots = $worktreeFullPaths
        WorktreePaths = $worktreeFullPaths
        TestFreshShell = [bool]$TestFreshShell
      }
      if ($PSBoundParameters.ContainsKey('LoginScriptPath')) { $finalBoundaryParameters.LoginScriptPath = $LoginScriptPath }
      if ($retainGenerated) {
        $finalBoundaryParameters.RetainedGeneratedArtifacts = $true
        $finalBoundaryParameters.GeneratedArtifactArchive = $GeneratedArtifactArchive
      }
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
      # The live final check runs after the merges, so a dry run reports now what
      # it will say about _generated. Other references are expected until the
      # boundary reset and are not judged here.
      if ($WhatIfPreference -and $retainGenerated) {
        if (-not (Get-Command -Name 'Get-SprintStaleReference' -ErrorAction SilentlyContinue)) {
          . (Join-Path $PSScriptRoot '../private/Get-SprintStaleReference.ps1')
        }
        $preview = @(Get-SprintStaleReference -SearchRoots $worktreeFullPaths -RetainedWorktreePaths $worktreeFullPaths)
        $retainedPreview = @($preview | Where-Object Classification -EQ 'RetainedGeneratedArtifact')
        $failingPreview = @($preview | Where-Object Classification -EQ 'GeneratedArtifact')
        $phases.FinalBoundary | Add-Member -NotePropertyName RetainedGeneratedArtifactReferences -NotePropertyValue $retainedPreview
        $phases.FinalBoundary | Add-Member -NotePropertyName GeneratedArtifactReferences -NotePropertyValue $failingPreview
        $liveFiles = @($preview | Where-Object Classification -EQ 'LiveConfiguration' | ForEach-Object { $_.Path } | Sort-Object -Unique)
        $phases.FinalBoundary | Add-Member -NotePropertyName LiveStaleReferenceFiles -NotePropertyValue $liveFiles
        $phases.FinalBoundary.Detail = "Final check preview: $($retainedPreview.Count) retained _generated reference(s); $($failingPreview.Count) _generated reference(s) that will fail it; $($liveFiles.Count) other file(s) with references, which fail it unless the boundary reset rewrites them (LiveStaleReferenceFiles). This preview searched the sprint worktrees only; the handoff and standalone checks search the whole GitRoot."
        Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Important -Message $phases.FinalBoundary.Detail
        if ($failingPreview.Count -gt 0) {
          $phases.FinalBoundary.Ok = $false
          [void]$failures.Add('FinalBoundary')
        }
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
