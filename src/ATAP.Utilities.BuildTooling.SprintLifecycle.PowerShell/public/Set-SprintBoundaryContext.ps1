function Set-SprintBoundaryContext {
  <#
  .SYNOPSIS
    Orchestrates all sprint-boundary retargeting in a single call: machine links
    (junctions), SharedVSCode settings symlinks, and downstream workspace contexts.
  .DESCRIPTION
    A sprint worktree's pointers and links must point at the SharedVSCode *sprint*
    worktree while the sprint is active, and back at the *stable* SharedVSCode
    worktree once the sprint merges. Until now that retargeting was performed
    piecemeal across New-SprintStage1, New-SprintStage2, and several inline
    SprintStartAgent / SprintEndAgent steps. This cmdlet is the single, testable
    orchestrator that performs (or reverses) the full retarget for one or more
    sprint worktrees.

    SINGLE START ENTRY POINT (Task 12.2.b / SC-0236): this cmdlet is the ONLY
    code path that provisions a sprint worktree at the Start boundary. The
    per-worktree order is fixed and structurally enforced: junctions
    ('.vscode' only) -> downstream context -> full adapter materialization
    (Invoke-SprintAIAdapterLifecycle, all canonical domains). A junction
    failure skips the later steps for that worktree, so adapter rendering can
    never race ahead of junction setup. New-SprintStage1 and New-SprintStage2
    delegate their per-worktree provisioning here (with
    -SkipSharedVSCodeSettings and -SkipProfileSymlinks, because they handle
    those machine-global concerns themselves), and Initialize-SprintAIAdapters
    is a thin delegate over the same Invoke-SprintAIAdapterLifecycle code path.

    It covers the original five V4-H03 concerns plus the AI adapter lifecycle:

      - machine links (NTFS junctions) ........ Set-WorktreeJunctions (per worktree)
      - SharedVSCode settings ................. Invoke-SprintAIAdapterLifecycle + Set-UserSettingsSymlink (once)
      - downstream contexts ................... Initialize-DownstreamSprintFromSharedVSCode (Start)
                                                / Reset-DownstreamToSharedVSCodeMain (End) (per worktree)
                                                At End, the SharedVSCode worktree is the source, not a
                                                consumer: the reset is skipped and its workspace
                                                templateRef, profile and repoRoot are set to their main
                                                values. It is recognized by the Git directory it shares
                                                with the stable SharedVSCode repository, not by name.
                                                These edits are not committed here (see CommitRequired
                                                in PerWorktree); commit them before the PR merges.
      - canonical AI adapters ................. Invoke-SprintAIAdapterLifecycle (per worktree)
      - PowerShell 7 profile + HostSettings ... Set-PowerShell7ProfileSymlink (once)
      - ConfigRootKeys ........................ in-process bootstrap, no symlink

    The machine-wide PowerShell 7 profile payload and HostSettings link are NOT
    stable-by-design: the payload is copied from the selected ATAP.IAC stable or sprint
    worktree, and HostSettings tracks the same boundary (H09/SC-0188, Task 10.13).
    This concern delegates to Set-PowerShell7ProfileSymlink, which also
    removes the now-obsolete global_ConfigRootKeys.ps1 and global_environmentVariables.ps1
    symlinks. ConfigRootKeys remain genuinely stable-by-design: they are bootstrapped
    in-process by Initialize-ATAPConfigurationGlobals (Task 10.5) rather than dot-sourced
    from a worktree symlink, so there is nothing to retarget.

    Every worker is invoked under the cmdlet's own ShouldProcess, so -WhatIf
    previews the full retarget without mutating anything.

    Git trust is tracked separately for each host, caller, configuration and
    exact checkout under the checkout's _generated/SprintGitTrust folder. End
    removes only entries introduced by Start with a valid ownership receipt.
    Pre-existing values and paths with unavailable evidence are preserved.
  .PARAMETER Boundary
    'Start' retargets the supplied worktrees and the machine settings symlinks to
    the SharedVSCode sprint worktree. 'End' retargets them back to the stable
    SharedVSCode worktree.
  .PARAMETER WorktreePaths
    Zero or more downstream sprint worktree paths to retarget (junctions and
    downstream context). Each is expected to contain at least one
    *.code-workspace file. Omit to perform settings-symlink retargeting only.
  .PARAMETER SharedVSCodeWorktreePath
    On 'Start', the SharedVSCode sprint worktree (junction dev-redirect target and
    settings-symlink source). On 'End', the stable SharedVSCode worktree path.
  .PARAMETER TemplateRef
    'Start' only. The SharedVSCode sprint worktree reference written into each
    downstream workspace context (for example
    'SharedVSCode-wt-42-Sprint-0007-work-items'). Defaults to the leaf name of
    SharedVSCodeWorktreePath.
  .PARAMETER Profile
    'Start' only. Profile label applied to each downstream workspace context.
    Defaults to 'default'.
  .PARAMETER JunctionFolderNames
    Names of junction folders whose targets are dev-redirected to the SharedVSCode
    sprint worktree on 'Start'. Ignored on 'End' (junctions follow the stable repo).
    Defaults to '.vscode' only: `.claude`/`.github` are concrete, canonical-rendered
    directories in every repo (SC-0231 decision) and must never be junctioned, even
    for dev-redirect purposes, so they are excluded from this default.
  .PARAMETER StableJunctionFolderNames
    Names of source-repository junction folders that SprintEnd is allowed to
    recreate from the stable repo. Defaults to '.vscode' so obsolete rendered
    `.claude` / `.github` folders are not recreated as junctions during close.
  .PARAMETER GitRoot
    Root directory containing all Git repositories. Used to derive each worktree's
    stable repo path (junction source). Defaults to 'C:\dropbox\whertzing\GitHub'.
  .PARAMETER SharedVSCodeRepoName
    Name of the SharedVSCode repository folder. Passed through to the downstream
    context workers.
  .PARAMETER SharedHooksSubPath
    Relative path under the SharedVSCode root where hooks live. Passed through to
    the downstream context workers.
  .PARAMETER CommitTemplateRelativePath
    Relative path under the SharedVSCode root for the commit template. Passed
    through to the downstream context workers.
  .PARAMETER SkipAIAdapterLifecycle
    Skip project-scope AI adapter materialization/audit. Intended only for
    narrowly scoped repair or diagnostic calls.
  .PARAMETER EvidenceRoot
    Caller-bound working root under configured ATAP Artifacts. Each adapter
    target receives its own subdirectory. Required before requested adapter or
    shared-settings effects; skip and WhatIf do not invent a fallback.
  .PARAMETER ATAPUtilitiesRoot
    Repository or worktree root that owns the profile.ps1 symlink target. Defaults
    to the ATAP.Utilities sprint worktree (from WorktreePaths) on Start and the
    stable '<GitRoot>\ATAP.Utilities' on End.
  .PARAMETER ATAPIACRoot
    Repository or worktree root that owns the HostSettings.ps1 symlink target.
    Defaults to the ATAP.IAC sprint worktree (when one exists) on Start and the
    stable '<GitRoot>\ATAP.IAC' on End.
  .PARAMETER SkipProfileSymlinks
    Skip the machine-wide PowerShell 7 profile-symlink retarget concern. Intended
    only for narrowly scoped repair or diagnostic calls.
  .PARAMETER LoginScriptPath
    Invocation-only development override for the retained login scheduled-task pair.
    Defaults are selected independently of profile root fallback behavior.
  .PARAMETER SkipLoginScheduledTasks
    Skip the global login pair concern for internal per-worktree provisioning or
    isolated diagnostics. A skipped concern supplies no deployed verification.
  .PARAMETER SkipSharedVSCodeSettings
    Skip the machine-global SharedVSCode settings concern (shared-settings
    render and Set-UserSettingsSymlink). Used by
    New-SprintStage1/New-SprintStage2 which orchestrate those machine-global
    concerns once per stage while delegating per-worktree provisioning here
    (Task 12.2.b).
  .PARAMETER AllowUserGlobalWrite
    Permit this boundary operation to update user-global settings files such as
    ~/.claude/settings.json.
  .PARAMETER CheckpointConfirmed
    Confirms the sprint session has been checkpointed before user-global settings
    files are updated.
  .PARAMETER ServiceAccountGitConfigPath
    Explicit Git configuration file for the BuildMaster service account. Defaults
    to C:\Users\SvcBuildmaster\.gitconfig.
  .PARAMETER ServiceAccountGitTrustRepositoryNames
    Repository names whose exact sprint worktrees are lifecycle-managed in the
    service-account safe.directory list. Defaults to Ace and ATAP.Utilities.
  .PARAMETER SkipServiceAccountGitTrust
    Skip SC-0321 service-account Git trust processing. Intended only for isolated
    diagnostics and tests.
  .PARAMETER InteractiveUserGitConfigPath
    Explicit global Git configuration file for the interactive user running the
    boundary (Task 16.55). When omitted it is resolved from GIT_CONFIG_GLOBAL
    (process, then User scope), then the origin reported by
    git config --global --show-origin, then $HOME\.gitconfig. This is the same
    configuration Test-SprintInfrastructureHealth reads for GitSafeDirectory.
  .PARAMETER InteractiveUserGitTrustRepositoryNames
    Repository names whose exact sprint worktrees are lifecycle-managed in the
    interactive user's safe.directory list. Defaults to all five participating
    repositories.
  .PARAMETER SkipInteractiveUserGitTrust
    Skip Task 16.55 interactive-user Git trust processing. Intended only for
    isolated diagnostics and tests.
  .PARAMETER ProfiledRemotingPolicy
    Controls the local ATAP.PS7.Profiled endpoint concern. Disabled never probes or
    registers it. Auto, the safe default, treats a host with no remoting surface and
    no managed endpoint state as not applicable; existing remoting or managed state
    is refreshed strictly. Required requires the remoting surface and managed
    registration. This lifecycle never calls Enable-PSRemoting.
  .PARAMETER PrimaryRoleSharedStatePath
    Optional explicit Dropbox-synchronized ParityState folder for the canonical
    PrimaryRole.json marker. Defaults to the ATAP\ParityState folder beside the
    GitHub folder under the Dropbox account root.
  .PARAMETER HostDisposition
      Explicit operator-approved host and identity disposition. Allows only the declared
      personal BW_SESSION scopes and login-task mode; omission retains strict defaults.

  .OUTPUTS
    PSCustomObject with Boundary, DryRun, a per-concern Concerns array, a
    PerWorktree breakdown, and an aggregate Errors array.
  .EXAMPLE
    # Sprint start — retarget every sprint worktree to the SharedVSCode sprint worktree
    Set-SprintBoundaryContext -Boundary Start `
      -WorktreePaths $worktrees.FullName `
      -SharedVSCodeWorktreePath 'C:\Dropbox\whertzing\GitHub\SharedVSCode-wt-42-Sprint-0007-work-items'
  .EXAMPLE
    # Sprint end — retarget everything back to stable SharedVSCode
    Set-SprintBoundaryContext -Boundary End `
      -WorktreePaths $worktrees.FullName `
      -SharedVSCodeWorktreePath 'C:\Dropbox\whertzing\GitHub\SharedVSCode'
  .NOTES
    AI assisted using ./.claude/Rules/Powershell.md as guidelines.
    Completes V4-H03 (Sprint 0007). See
    SolutionDocumentation/Sprint-Boundary-Retargeting.md.
  .LINK
    Set-WorktreeJunctions
  .LINK
    Initialize-DownstreamSprintFromSharedVSCode
  .LINK
    Reset-DownstreamToSharedVSCodeMain
  #>
  [CmdletBinding(SupportsShouldProcess = $true)]
  param(
    [Parameter(Mandatory)]
    [ValidateSet('Start', 'End')]
    [string]$Boundary,

    [Parameter(Mandatory)]
    [ValidateNotNullOrEmpty()]
    [string]$SharedVSCodeWorktreePath,

    [string[]]$WorktreePaths = @(),

    [string]$TemplateRef,

    [string]$Profile = 'default',

    [string[]]$JunctionFolderNames = @('.vscode'),

    [string[]]$StableJunctionFolderNames = @('.vscode'),

    # Task 13.88. Root of the durable, Dropbox-backed AI agent memory store.
    # When omitted it is derived from DropboxBasePathConfigRootKey as
    # '<DropboxBase>\<user>\ATAP\AIAgentMemory'; when that key is unavailable the
    # memory junction is skipped rather than guessing a path. Start boundary only.
    [Parameter(Mandatory = $false)]
    [string]$AIAgentMemoryRoot,

    [string]$GitRoot = 'C:\dropbox\whertzing\GitHub',

    [string]$SharedVSCodeRepoName = 'SharedVSCode',

    [string]$SharedHooksSubPath = '.githooks',

    [string]$CommitTemplateRelativePath = 'GitTemplates\git.commit.template.txt',

    [string]$ATAPUtilitiesRoot,

    [string]$ATAPIACRoot,

    [switch]$SkipProfileSymlinks,

    [ValidateNotNullOrEmpty()]
    [string]$LoginScriptPath,

    [switch]$SkipLoginScheduledTasks,

    [switch]$SkipSharedVSCodeSettings,

    [switch]$AllowUserGlobalWrite,

    [switch]$CheckpointConfirmed,

    [ValidateNotNullOrEmpty()]
    [string]$ServiceAccountGitConfigPath = 'C:\Users\SvcBuildmaster\.gitconfig',

    [ValidateNotNullOrEmpty()]
    [string[]]$ServiceAccountGitTrustRepositoryNames = @('Ace', 'ATAP.Utilities'),

    [switch]$SkipServiceAccountGitTrust,

    [string]$InteractiveUserGitConfigPath,

    [ValidateNotNullOrEmpty()]
    [string[]]$InteractiveUserGitTrustRepositoryNames = @('Ace', 'ATAP.Utilities', 'ATAP.IAC', 'SharedVSCode', '_Planning'),

    [switch]$SkipInteractiveUserGitTrust,

    [ValidateSet('Disabled', 'Auto', 'Required')]
    [string]$ProfiledRemotingPolicy = 'Auto',

    [string]$PrimaryRoleSharedStatePath,

    [Alias('SkipAISettingsLifecycle')]
    [switch]$SkipAIAdapterLifecycle,

    [string]$EvidenceRoot,

    [Parameter()]
    [AllowNull()]
    [object]$HostDisposition
  )

  begin {
    $adapterEffectsRequested = (-not $SkipAIAdapterLifecycle -and $WorktreePaths.Count -gt 0) -or -not $SkipSharedVSCodeSettings
    if ($adapterEffectsRequested -and -not $WhatIfPreference) {
      if ([string]::IsNullOrWhiteSpace($EvidenceRoot) -or -not [IO.Path]::IsPathFullyQualified($EvidenceRoot)) {
        throw 'Set-SprintBoundaryContext requires an explicit absolute EvidenceRoot before adapter or shared-settings effects.'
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
    if ($null -ne $hostDispositionContext -and $hostDispositionContext.LoginTaskMode -eq 'ExpectedAbsent') {
      if ($Boundary -eq 'Start') {
        throw 'ExpectedAbsent is an End-boundary disposition; future SprintStart requires its own reviewed login contract.'
      }
      if (-not $hostDispositionContext.IsElevated) {
        throw 'ExpectedAbsent requires an elevated host-local task inventory before boundary changes.'
      }
      if ($PSBoundParameters.ContainsKey('LoginScriptPath')) {
        throw 'ExpectedAbsent does not permit a LoginScriptPath override.'
      }
    }

    $fn = $MyInvocation.MyCommand.Name
    $mn = 'ATAP.Utilities.BuildTooling.PowerShell'
    Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Debug -Message "Entering function $fn (Boundary=$Boundary)"

    # When the file is dot-sourced from source (no module import), the private
    # settings-symlink helpers are not yet defined. Load them on demand.
    foreach ($privateHelperName in @('Set-UserSettingsSymlink', 'Set-AIAgentMemoryJunction', 'Set-SprintOwnedGitSafeDirectory')) {
      if (-not (Get-Command -Name $privateHelperName -CommandType Function -ErrorAction SilentlyContinue)) {
        $privateHelperPath = Join-Path $PSScriptRoot '..' 'private' "$privateHelperName.ps1"
        if (Test-Path -LiteralPath $privateHelperPath) {
          . $privateHelperPath
        }
      }
    }

    if (-not (Get-Command -Name 'Set-ServiceAccountGitSafeDirectory' -CommandType Function -ErrorAction SilentlyContinue)) {
      $serviceAccountGitTrustHelperPath = Join-Path $PSScriptRoot 'Set-ServiceAccountGitSafeDirectory.ps1'
      if (Test-Path -LiteralPath $serviceAccountGitTrustHelperPath) {
        . $serviceAccountGitTrustHelperPath
      }
    }

    if (-not $PSBoundParameters.ContainsKey('TemplateRef') -or [string]::IsNullOrWhiteSpace($TemplateRef)) {
      $TemplateRef = Split-Path $SharedVSCodeWorktreePath -Leaf
    }

    function Get-GitCommonDirectory {
      # Returns the shared .git directory of a checkout, or $null when Path is not one.
      param([string]$Path)
      if (-not (Test-Path -LiteralPath $Path -PathType Container)) { return $null }
      $gitResult = Invoke-SprintEndNativeCommand -FilePath 'git' -AllowNonZeroExitCode `
        -ArgumentList @('-C', $Path, 'rev-parse', '--path-format=absolute', '--git-common-dir')
      if (-not $gitResult.Succeeded -or $gitResult.Output.Count -eq 0) { return $null }
      return [IO.Path]::GetFullPath($gitResult.Output[-1].Trim()).TrimEnd('\', '/')
    }

    function Set-SourceWorkspaceToMain {
      # Compares one SharedVSCode workspace file with its main values. Writes only with -Apply.
      param([string]$WorkspaceFile, [string]$StableRoot, [switch]$Apply)
      $expected = [ordered]@{
        'atap.sharedVSCode.templateRef' = 'main'
        'atap.sharedVSCode.profile'     = 'default'
        'atap.sharedVSCode.repoRoot'    = $StableRoot
      }
      $text = [IO.File]::ReadAllText($WorkspaceFile)
      $json = $text | ConvertFrom-Json
      if (-not $json.PSObject.Properties['settings'] -or $null -eq $json.settings) {
        $json | Add-Member -MemberType NoteProperty -Name settings -Value ([PSCustomObject]@{}) -Force
      }
      $before = [ordered]@{}
      $changeNeeded = $false
      foreach ($name in $expected.Keys) {
        $property = $json.settings.PSObject.Properties[$name]
        $before[$name] = if ($property) { $property.Value } else { $null }
        if ($before[$name] -cne $expected[$name]) { $changeNeeded = $true }
        # Assign in place: Add-Member -Force would move the setting to the end of the file.
        if ($property) { $property.Value = $expected[$name] }
        else { $json.settings | Add-Member -MemberType NoteProperty -Name $name -Value $expected[$name] }
      }
      if ($Apply -and $changeNeeded) {
        $newLine = if ($text.Contains("`r`n")) { "`r`n" } else { "`n" }
        $newText = (($json | ConvertTo-Json -Depth 20) -replace '\r?\n', $newLine) + $newLine
        [IO.File]::WriteAllText($WorkspaceFile, $newText, [Text.UTF8Encoding]::new($false))
      }
      if ($Apply) {
        # Assert-MainBranchTemplateRef checks templateRef only, so verify every setting here.
        $written = ([IO.File]::ReadAllText($WorkspaceFile) | ConvertFrom-Json).settings
        foreach ($property in @($written.PSObject.Properties | Where-Object Name -Like 'atap.sharedVSCode.*')) {
          $isWrong = $expected.Contains($property.Name) -and $property.Value -cne $expected[$property.Name]
          if ($isWrong -or [string]$property.Value -match '(?i)-wt-\d+-sprint-\d+') {
            throw "'$WorkspaceFile' still holds '$($property.Value)' in $($property.Name) after the reset to main."
          }
        }
      }
      return [PSCustomObject]@{
        WorkspaceFile = $WorkspaceFile
        Before        = [PSCustomObject]$before
        After         = [PSCustomObject]$expected
        ChangeNeeded  = $changeNeeded
        Applied       = [bool]($Apply -and $changeNeeded)
      }
    }

    $sharedVSCodeStableRoot = Join-Path $GitRoot $SharedVSCodeRepoName
    $sharedVSCodeCommonDirectory = if ($Boundary -eq 'End' -and $WorktreePaths.Count -gt 0) {
      Get-GitCommonDirectory -Path $sharedVSCodeStableRoot
    }

    $concerns = [System.Collections.Generic.List[object]]::new()
    $perWorktree = [System.Collections.Generic.List[object]]::new()
    $errors = [System.Collections.Generic.List[string]]::new()
    # Preserve invocation input before legacy profile resolution can mutate it.
    $loginUtilitiesRootWasBound = $PSBoundParameters.ContainsKey('ATAPUtilitiesRoot')
    $loginUtilitiesRoot = $ATAPUtilitiesRoot
  }

  process {
    # ------------------------------------------------------------------
    # Per-worktree concerns: machine links (junctions) + downstream context
    # ------------------------------------------------------------------
    $junctionsOk = $true
    $contextOk = $true
    $adapterLifecycleOk = $true

    foreach ($worktreePath in $WorktreePaths) {
      $wtEntry = [ordered]@{
        WorktreePath        = $worktreePath
        RetargetSkipped     = $false
        RetargetSkipReason  = $null
        StableRepoPath      = $null
        JunctionsRetargeted  = $false
        ContextRetargeted    = $false
        # End boundary, SharedVSCode source worktree only.
        ContextResetSkipped  = $false
        ContextResetSkipReason = $null
        SourceWorkspaceSettings = @()
        CommitRequired       = $false
        AISettingsProcessed  = $false
        AISettingsDriftClean = $null
        StableAdaptersRegenerated = $false
        StableAdapterSecondPassClean = $null
        StableAdapterProjectionApplied = $false
        StableAdapterConverged = $null
        StableAdapterRenderPassCount = $null
        StableAdapterIntentLedgerPath = $null
        # Granular per-concern errors (Task 12.2.b) so delegating callers
        # (New-SprintStage1/New-SprintStage2) can map severities without
        # parsing the aggregate Error string.
        JunctionError        = $null
        ContextError         = $null
        AdapterError         = $null
        # Task 13.88: durable AI agent memory junction (Start boundary only).
        MemoryJunctionCreated = $false
        MemoryStorePath       = $null
        MemoryJunctionError   = $null
        Error                = $null
      }

      if (-not (Test-Path -LiteralPath $worktreePath -PathType Container)) {
        if ($Boundary -eq 'End') {
          # Infrastructure cleanup repeats End after worktree teardown. Trust
          # processing below still sees the exact path, but cannot infer ownership.
          $wtEntry.RetargetSkipped = $true
          $wtEntry.RetargetSkipReason = 'WorktreeAlreadyAbsent'
          $perWorktree.Add([PSCustomObject]$wtEntry)
          continue
        }
        $wtEntry.Error = "Worktree path not found: '$worktreePath'"
        $errors.Add($wtEntry.Error)
        Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Error -Message $wtEntry.Error
        $perWorktree.Add([PSCustomObject]$wtEntry)
        $junctionsOk = $false
        $contextOk = $false
        continue
      }

      # Derive the stable repo path (junction source) by stripping the sprint suffix.
      $repoName = (Split-Path $worktreePath -Leaf) -replace '-wt-\d+-[Ss]print-\d+-work-items$', ''
      $stableRepoPath = Join-Path $GitRoot $repoName
      $wtEntry.StableRepoPath = $stableRepoPath

      # CP06-D02 (Sprint 0012 close incident, Task 13.20.a): refuse to treat a
      # stable repository root as if it were a sprint worktree. This happens
      # when a caller (or a stale post-deletion disk rescan) substitutes a
      # stable path into WorktreePaths -- the worktree leaf then has no
      # '-wt-<n>-Sprint-<nnnn>-work-items' suffix to strip, so the derived
      # "stable" path and the supplied "worktree" path are identical. Previously
      # this was only caught deep inside Set-WorktreeJunctions, which surfaced
      # as an opaque failure after other retargeting had already started. Reject
      # it here, before any external helper is invoked, with an unambiguous
      # message that names the offending path.
      $normalizedWorktreePath = ([IO.Path]::GetFullPath($worktreePath)).TrimEnd('\')
      $normalizedStableRepoPath = ([IO.Path]::GetFullPath($stableRepoPath)).TrimEnd('\')
      if ([StringComparer]::OrdinalIgnoreCase.Equals($normalizedWorktreePath, $normalizedStableRepoPath)) {
        $samePathError = "Refusing to retarget junctions for '$worktreePath': the derived stable repository path is identical to the supplied worktree path. This is a stable repository root, not a sprint worktree -- pass the actual sprint worktree path (its leaf name must match '-wt-<n>-Sprint-<nnnn>-work-items')."
        $wtEntry.JunctionError = $samePathError
        $wtEntry.Error = $samePathError
        $errors.Add($samePathError)
        Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Error -Message $samePathError
        $perWorktree.Add([PSCustomObject]$wtEntry)
        $junctionsOk = $false
        $contextOk = $false
        continue
      }

      # SprintEnd audits the outgoing worktree first, then materializes the
      # approved stable-only projection into that same sprint worktree. These
      # files must be reviewed and committed on the sprint branch; the stable
      # repository remains read-only until its PR is merged. Post-merge handoff
      # reasserts machine/user-global stable state (Task 13.20.b).
      if ($Boundary -eq 'End' -and -not $SkipAIAdapterLifecycle) {
        try {
          if ($PSCmdlet.ShouldProcess($worktreePath, 'Audit canonical AI adapter drift before teardown')) {
            $adapterLifecycleResult = Invoke-SprintAIAdapterLifecycle `
              -Boundary End `
              -TargetRoot $worktreePath `
              -SharedVSCodeWorktreePath $SharedVSCodeWorktreePath `
              -EvidenceRoot (Join-Path $EvidenceRoot ((Split-Path $worktreePath -Leaf) + '-EndAudit')) `
              -Confirm:$false
            $wtEntry.AISettingsProcessed = $true
            $wtEntry.AISettingsDriftClean = $adapterLifecycleResult.DriftClean
            if (-not $adapterLifecycleResult.DriftClean) {
              Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Important -Message "AI adapter drift detected for '$worktreePath'; applying the approved stable-only projection to its sprint branch."
            }

            $stableRenderResult = Invoke-SprintAIAdapterLifecycle `
              -Boundary Start `
              -TargetRoot $worktreePath `
              -SharedVSCodeWorktreePath $SharedVSCodeWorktreePath `
              -OmitSprintWorktrees `
              -EvidenceRoot (Join-Path $EvidenceRoot ((Split-Path $worktreePath -Leaf) + '-StableProjection')) `
              -Confirm:$false
            if (-not $stableRenderResult.PSObject.Properties['Idempotent'] -or -not $stableRenderResult.Idempotent) {
              throw "Stable-only AI adapter projection did not converge for '$worktreePath'."
            }
            $wtEntry.StableAdaptersRegenerated = $true
            $wtEntry.StableAdapterProjectionApplied = $true
            $wtEntry.StableAdapterConverged = $true
            $wtEntry.StableAdapterSecondPassClean = if ($stableRenderResult.PSObject.Properties['SecondPassChangedCount']) {
              [int]$stableRenderResult.SecondPassChangedCount -eq 0
            } else {
              $true
            }
            $wtEntry.StableAdapterRenderPassCount = if ($stableRenderResult.PSObject.Properties['RenderPassCount']) {
              [int]$stableRenderResult.RenderPassCount
            } else {
              2
            }
            $wtEntry.StableAdapterIntentLedgerPath = $stableRenderResult.UserGlobalIntentLedgerPath
          }
        } catch {
          $adapterLifecycleOk = $false
          $adapterError = "AI adapter lifecycle failed for '$worktreePath': $($_.Exception.Message)"
          $wtEntry.AdapterError = $adapterError
          $wtEntry.Error = $adapterError
          $errors.Add($adapterError)
          Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Error -Message $adapterError
          $perWorktree.Add([PSCustomObject]$wtEntry)
          continue
        }
      }

      # --- machine links (junctions) ---
      try {
        if (-not (Test-Path -LiteralPath $stableRepoPath -PathType Container)) {
          throw "Stable repo path not found: '$stableRepoPath'"
        }
        if ($PSCmdlet.ShouldProcess($worktreePath, "Retarget junctions ($Boundary)")) {
          $junctionParams = @{
            SourceRepoPath = $stableRepoPath
            WorktreePath   = $worktreePath
          }
          if ($Boundary -eq 'Start') {
            # Dev-redirect the junction folders (default '.vscode' only) to the
            # SharedVSCode sprint worktree. `.claude`/`.github` are concrete,
            # canonical-rendered directories (SC-0231) and are intentionally excluded
            # from $JunctionFolderNames so they are never dev-redirected as junctions.
            # SC-0236: also restrict the SOURCE SCAN itself to $JunctionFolderNames —
            # DevSourceRepoFolderNames only controls which recreated junctions get
            # redirected, not which ones are scanned/recreated in the first place. If
            # the stable repo still has `.claude`/`.github` as junctions, an unfiltered
            # scan would recreate them in the new sprint worktree regardless.
            $junctionParams.DevSourceRepoPath        = $SharedVSCodeWorktreePath
            $junctionParams.DevSourceRepoFolderNames = $JunctionFolderNames
            $junctionParams.SourceRepoFolderNames    = $JunctionFolderNames
          } else {
            $junctionParams.SourceRepoFolderNames = $StableJunctionFolderNames
          }
          $junctionResult = Set-WorktreeJunctions @junctionParams
          if ($junctionResult.Success) {
            $wtEntry.JunctionsRetargeted = $true
          } else {
            throw "Set-WorktreeJunctions reported errors: $($junctionResult.Errors -join '; ')"
          }
        }

        # --- AI agent memory junction (Task 13.88) ---------------------
        # Sprint-scoped and easy to forget: without it /checkpoint archives
        # ZERO memory files while still reporting success, because
        # Save-SprintWorkSession treats a missing memory directory as a
        # benign skip. Provision it at Start only; at End the worktree is
        # going away and the durable Dropbox store is what survives.
        # Deliberately NON-FATAL: a missing memory junction must never
        # abort sprint provisioning, so failures are recorded and surfaced
        # rather than thrown.
        if ($Boundary -eq 'Start') {
          try {
            $memoryParams = @{ WorktreePath = $worktreePath }
            if ($PSBoundParameters.ContainsKey('AIAgentMemoryRoot') -and -not [string]::IsNullOrWhiteSpace($AIAgentMemoryRoot)) {
              $memoryParams.AIAgentMemoryRoot = $AIAgentMemoryRoot
            }
            $memoryResult = Set-AIAgentMemoryJunction @memoryParams
            $wtEntry.MemoryJunctionCreated = [bool]$memoryResult.Success -and -not $memoryResult.Skipped
            $wtEntry.MemoryStorePath = $memoryResult.MemoryRoot
            if ($memoryResult.Skipped) {
              $wtEntry.MemoryJunctionError = "skipped: $($memoryResult.SkipReason)"
              Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Important `
                -Message "AI agent memory junction skipped for '$worktreePath': $($memoryResult.SkipReason)"
            } elseif (-not $memoryResult.Success) {
              $wtEntry.MemoryJunctionError = ($memoryResult.Errors -join '; ')
              $errors.Add("AI agent memory junction failed for '$worktreePath': $($wtEntry.MemoryJunctionError)")
            }
          } catch {
            $wtEntry.MemoryJunctionError = $_.Exception.Message
            $errors.Add("AI agent memory junction failed for '$worktreePath': $($_.Exception.Message)")
            Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Error `
              -Message "AI agent memory junction failed for '$worktreePath': $($_.Exception.Message)"
          }
        }
      } catch {
        $junctionsOk = $false
        $wtEntry.JunctionError = "Junction retarget failed for '$worktreePath': $($_.Exception.Message)"
        $wtEntry.Error = $wtEntry.JunctionError
        $errors.Add($wtEntry.Error)
        Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Error -Message $wtEntry.Error
        $perWorktree.Add([PSCustomObject]$wtEntry)
        continue
      }

      # --- downstream context ---
      try {
        $workspaceFiles = @(Get-ChildItem -Path $worktreePath -Filter '*.code-workspace' -ErrorAction SilentlyContinue |
            Select-Object -ExpandProperty FullName)

        if ($workspaceFiles.Count -eq 0) {
          Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Important `
            -Message "No .code-workspace files found in '$worktreePath'; skipping downstream context"
        } elseif ($sharedVSCodeCommonDirectory -and
          [StringComparer]::OrdinalIgnoreCase.Equals($sharedVSCodeCommonDirectory, (Get-GitCommonDirectory -Path $worktreePath))) {
          $wtEntry.ContextResetSkipped = $true
          $wtEntry.ContextResetSkipReason = 'SharedVSCodeSourceRepository'
          $applySettings = $PSCmdlet.ShouldProcess($worktreePath, 'Skip downstream reset; set SharedVSCode workspace templateRef, profile and repoRoot to main values')
          $wtEntry.SourceWorkspaceSettings = @(foreach ($workspaceFile in $workspaceFiles) {
              Set-SourceWorkspaceToMain -WorkspaceFile $workspaceFile -StableRoot $sharedVSCodeStableRoot -Apply:$applySettings
            })
          $wtEntry.ContextRetargeted = $applySettings
          $wtEntry.CommitRequired = @($wtEntry.SourceWorkspaceSettings | Where-Object Applied).Count -gt 0
          Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Important `
            -Message "Downstream reset skipped for SharedVSCode source worktree '$worktreePath'. Workspace settings applied: $applySettings. Commit required before merge: $($wtEntry.CommitRequired)."
        } elseif ($PSCmdlet.ShouldProcess($worktreePath, "Retarget downstream context ($Boundary)")) {
          if ($Boundary -eq 'Start') {
            Initialize-DownstreamSprintFromSharedVSCode `
              -WorkspaceFiles $workspaceFiles `
              -TemplateRef $TemplateRef `
              -Profile $Profile `
              -GitRoot $GitRoot `
              -SharedVSCodeRepoName $SharedVSCodeRepoName `
              -SharedHooksSubPath $SharedHooksSubPath `
              -CommitTemplateRelativePath $CommitTemplateRelativePath
          } else {
            Reset-DownstreamToSharedVSCodeMain `
              -WorkspaceFiles $workspaceFiles `
              -GitRoot $GitRoot `
              -SharedVSCodeRepoName $SharedVSCodeRepoName `
              -SharedHooksSubPath $SharedHooksSubPath `
              -CommitTemplateRelativePath $CommitTemplateRelativePath
          }
          $wtEntry.ContextRetargeted = $true
        }
      } catch {
        $contextOk = $false
        $wtEntry.ContextError = "Downstream context retarget failed for '$worktreePath': $($_.Exception.Message)"
        $wtEntry.Error = $wtEntry.ContextError
        $errors.Add($wtEntry.Error)
        Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Error -Message $wtEntry.Error
      }

      # SprintStart materializes canonical project adapters after the worktree
      # links and downstream context point at the sprint SharedVSCode source.
      if ($Boundary -eq 'Start') {
        try {
          if (-not $SkipAIAdapterLifecycle -and $PSCmdlet.ShouldProcess($worktreePath, 'Start canonical AI adapter lifecycle')) {
            $adapterLifecycleResult = Invoke-SprintAIAdapterLifecycle `
              -Boundary Start `
              -TargetRoot $worktreePath `
              -SharedVSCodeWorktreePath $SharedVSCodeWorktreePath `
              -EvidenceRoot (Join-Path $EvidenceRoot ((Split-Path $worktreePath -Leaf) + '-Start')) `
              -Confirm:$false
            $wtEntry.AISettingsProcessed = $true
            $wtEntry.AISettingsDriftClean = $adapterLifecycleResult.DriftClean
          }
        } catch {
          $adapterLifecycleOk = $false
          $adapterError = "AI adapter lifecycle failed for '$worktreePath': $($_.Exception.Message)"
          $wtEntry.AdapterError = $adapterError
          $wtEntry.Error = @($wtEntry.Error, $adapterError) | Where-Object { $_ } | Join-String -Separator '; '
          $errors.Add($adapterError)
          Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Error -Message $adapterError
        }
      }

      $perWorktree.Add([PSCustomObject]$wtEntry)
    }

    if ($WorktreePaths.Count -gt 0) {
      $concerns.Add([PSCustomObject]@{
          Concern        = 'MachineLinks'
          Action         = "Set-WorktreeJunctions x$($WorktreePaths.Count)"
          StableByDesign = $false
          Succeeded      = $junctionsOk
          Error          = $null
        })
      $concerns.Add([PSCustomObject]@{
          Concern        = 'DownstreamContexts'
          Action         = ($Boundary -eq 'Start' ? 'Initialize-DownstreamSprintFromSharedVSCode' : 'Reset-DownstreamToSharedVSCodeMain') +
            (@($perWorktree | Where-Object ContextResetSkipped).Count -gt 0 ? '; SharedVSCode source: reset skipped, workspace settings set to main' : '')
          StableByDesign = $false
          Succeeded      = $contextOk
          Error          = $null
        })
      $concerns.Add([PSCustomObject]@{
          Concern        = 'AIAdapterLifecycle'
          Action         = ($Boundary -eq 'Start' ? 'Materialize project adapters' : 'Audit outgoing adapters, stable-only regenerate, hash-ledger intent, verify zero-change second pass')
          StableByDesign = $false
          Succeeded      = $adapterLifecycleOk
          Error          = $null
        })
    }

    # ------------------------------------------------------------------
    # Service-account Git trust (SC-0321). Only exact Ace and ATAP.Utilities
    # sprint worktree paths are selected by the helper. Start adds missing
    # values idempotently; End removes only values with Start ownership receipts.
    # ------------------------------------------------------------------
    $serviceAccountGitTrustOk = $true
    $serviceAccountGitTrustError = $null
    $serviceAccountGitTrustResult = $null
    try {
      if (-not $SkipServiceAccountGitTrust -and $WorktreePaths.Count -gt 0) {
        $serviceAccountGitTrustResult = Set-SprintOwnedGitSafeDirectory `
          -Boundary $Boundary `
          -WorktreePaths $WorktreePaths `
          -GitConfigPath $ServiceAccountGitConfigPath `
          -RepositoryNames $ServiceAccountGitTrustRepositoryNames `
          -Confirm:$false `
          -WhatIf:$WhatIfPreference
      }
    } catch {
      $serviceAccountGitTrustOk = $false
      $serviceAccountGitTrustError = "Service-account Git safe.directory lifecycle failed: $($_.Exception.Message)"
      $errors.Add($serviceAccountGitTrustError)
      Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Error -Message $serviceAccountGitTrustError
    }
    $concerns.Add([PSCustomObject]@{
        Concern        = 'ServiceAccountGitSafeDirectory'
        Action         = ($SkipServiceAccountGitTrust ? 'Skipped' : "Set-SprintOwnedGitSafeDirectory ($Boundary)")
        StableByDesign = $false
        Succeeded      = $serviceAccountGitTrustOk
        Error          = $serviceAccountGitTrustError
        Result         = $serviceAccountGitTrustResult
      })

    # ------------------------------------------------------------------
    # Interactive-user Git trust (Task 16.55). Test-SprintInfrastructureHealth
    # checks the current user's global safe.directory list, which the
    # service-account concern above never touches. The same exact-path helper
    # targets the user's resolved global configuration. Start passes only
    # existing Git checkouts; End requires a valid Start ownership receipt.
    # Missing receipts (including torn-down checkouts) preserve trust.
    # ------------------------------------------------------------------
    $interactiveGitTrustOk = $true
    $interactiveGitTrustError = $null
    $interactiveGitTrustResult = $null
    $interactiveGitConfigPath = $InteractiveUserGitConfigPath
    $interactiveGitTrustExcluded = [System.Collections.Generic.List[string]]::new()
    $interactiveGitTrustExcludedReasons = [System.Collections.Generic.List[string]]::new()
    try {
      if (-not $SkipInteractiveUserGitTrust -and $WorktreePaths.Count -gt 0) {
        if ([string]::IsNullOrWhiteSpace($interactiveGitConfigPath)) {
          $interactiveGitConfigPath = $env:GIT_CONFIG_GLOBAL
        }
        if ([string]::IsNullOrWhiteSpace($interactiveGitConfigPath)) {
          $interactiveGitConfigPath = [System.Environment]::GetEnvironmentVariable('GIT_CONFIG_GLOBAL', 'User')
        }
        if ([string]::IsNullOrWhiteSpace($interactiveGitConfigPath)) {
          $originLine = @(& git config --global --show-origin --list 2>$null | Select-Object -First 1)
          if ($LASTEXITCODE -eq 0 -and $originLine.Count -gt 0 -and $originLine[0] -match '^file:(?<origin>[^\t]+)\t') {
            $origin = $Matches['origin'].Trim()
            if ($origin.StartsWith('"') -and $origin.EndsWith('"')) {
              $origin = $origin.Substring(1, $origin.Length - 2).Replace('\\', '\')
            }
            $interactiveGitConfigPath = $origin
          }
        }
        if ([string]::IsNullOrWhiteSpace($interactiveGitConfigPath)) {
          $interactiveGitConfigPath = Join-Path $HOME '.gitconfig'
        }

        $interactiveGitTrustPaths = [System.Collections.Generic.List[string]]::new()
        foreach ($candidatePath in @($WorktreePaths)) {
          if ([string]::IsNullOrWhiteSpace($candidatePath)) { continue }
          if ($Boundary -eq 'Start') {
            # Task 16.55.e: a bare .git entry is not proof of a checkout (a stray
            # 'gitdir: x' file qualified). Trust only a path that Git itself reports
            # as its own top level; fail closed on any other outcome.
            $exclusionReason = $null
            if (-not (Test-Path -LiteralPath (Join-Path $candidatePath '.git'))) {
              $exclusionReason = 'no Git checkout at that path'
            } else {
              # Task 16.55.f / R1: in a non-elevated session with no safe.directory entries, Git
              # refuses a checkout owned by another user ("dubious ownership"), which would make
              # this probe fail closed on a first run. A per-command -c override for this exact
              # candidate only lets the probe run; nothing is written to any Git configuration.
              $probeTrustPath = ([System.IO.Path]::GetFullPath($candidatePath)).Replace('\', '/')
              $reportedTopLevel = @(& git -c "safe.directory=$probeTrustPath" -C $candidatePath rev-parse --show-toplevel 2>$null)
              if ($LASTEXITCODE -ne 0 -or $reportedTopLevel.Count -eq 0 -or [string]::IsNullOrWhiteSpace([string]$reportedTopLevel[0])) {
                $exclusionReason = 'git rev-parse --show-toplevel failed (not a valid Git checkout)'
              } else {
                $normalizedTopLevel = ([System.IO.Path]::GetFullPath(([string]$reportedTopLevel[0]).Trim())).Replace('/', '\').TrimEnd('\')
                $normalizedCandidate = ([System.IO.Path]::GetFullPath($candidatePath)).Replace('/', '\').TrimEnd('\')
                if (-not [string]::Equals($normalizedTopLevel, $normalizedCandidate, [System.StringComparison]::OrdinalIgnoreCase)) {
                  $exclusionReason = "Git top level '$normalizedTopLevel' differs from the candidate path"
                }
              }
            }
            if ($null -ne $exclusionReason) {
              [void]$interactiveGitTrustExcluded.Add($candidatePath)
              [void]$interactiveGitTrustExcludedReasons.Add($exclusionReason)
              Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Verbose -Message "Interactive-user Git trust skipped '$candidatePath': $exclusionReason"
              continue
            }
          }
          [void]$interactiveGitTrustPaths.Add($candidatePath)
        }

        if ($interactiveGitTrustPaths.Count -gt 0) {
          $interactiveGitTrustResult = Set-SprintOwnedGitSafeDirectory `
            -Boundary $Boundary `
            -WorktreePaths $interactiveGitTrustPaths.ToArray() `
            -GitConfigPath $interactiveGitConfigPath `
            -RepositoryNames $InteractiveUserGitTrustRepositoryNames `
            -Confirm:$false `
            -WhatIf:$WhatIfPreference
        }
      }
    } catch {
      $interactiveGitTrustOk = $false
      $interactiveGitTrustError = "Interactive-user Git safe.directory lifecycle failed: $($_.Exception.Message)"
      $errors.Add($interactiveGitTrustError)
      Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Error -Message $interactiveGitTrustError
    }
    $concerns.Add([PSCustomObject]@{
        Concern        = 'InteractiveUserGitSafeDirectory'
        Action         = ($SkipInteractiveUserGitTrust ? 'Skipped' : "Set-SprintOwnedGitSafeDirectory ($Boundary) -> $interactiveGitConfigPath")
        StableByDesign = $false
        Succeeded      = $interactiveGitTrustOk
        Error          = $interactiveGitTrustError
        Result         = $interactiveGitTrustResult
        ExcludedPaths  = $interactiveGitTrustExcluded.ToArray()
        ExcludedReasons = $interactiveGitTrustExcludedReasons.ToArray()
      })

    # ------------------------------------------------------------------
    # Machine-global concern: SharedVSCode settings symlinks (once)
    # ------------------------------------------------------------------
    $settingsOk = $true
    $settingsError = $null
    $settingsResult = $null
    $settingsRoot = if ($Boundary -eq 'End') { Join-Path $GitRoot 'SharedVSCode' } else { $SharedVSCodeWorktreePath }
    if (-not $SkipSharedVSCodeSettings) {
      # Adapter failure must remain visible without preventing settings recovery.
      try {
        if ($PSCmdlet.ShouldProcess($settingsRoot, "Render SharedVSCode adapters ($Boundary)")) {
          $sharedSettingsRenderParameters = @{
            Boundary = 'Start'; TargetRoot = $settingsRoot; SharedVSCodeWorktreePath = $settingsRoot
            Confirm = $false; WhatIf = $WhatIfPreference; AllowUserGlobalWrite = $AllowUserGlobalWrite
            CheckpointConfirmed = $CheckpointConfirmed
            EvidenceRoot = Join-Path $EvidenceRoot ((Split-Path $settingsRoot -Leaf) + '-SharedSettings')
          }
          if ($Boundary -eq 'End') { $sharedSettingsRenderParameters.OmitSprintWorktrees = $true }
          Invoke-SprintAIAdapterLifecycle @sharedSettingsRenderParameters | Out-Null
        }
      } catch {
        $settingsOk = $false
        $settingsError = "Settings adapter lifecycle failed: $($_.Exception.Message)"
        $errors.Add($settingsError)
      }
      try {
        if ($PSCmdlet.ShouldProcess($settingsRoot, "Retarget SharedVSCode settings symlink ($Boundary)")) {
          $settingsResult = Set-UserSettingsSymlink -SharedVSCodeWorktreePath $settingsRoot -Confirm:$false -WhatIf:$WhatIfPreference
          if ($null -eq $settingsResult -or (-not $settingsResult.Ok -and -not ($WhatIfPreference -and $settingsResult.Planned))) {
            throw 'Settings helper did not verify the exact readable destination.'
          }
        }
      } catch {
        $settingsOk = $false
        $settingsError = "Settings symlink retarget failed: $($_.Exception.Message)"
        $errors.Add($settingsError)
        Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Error -Message $settingsError
      }
    }
    $concerns.Add([PSCustomObject]@{
        Concern        = 'SharedVSCodeSettings'
        Action         = ($SkipSharedVSCodeSettings ? 'Skipped' : 'Invoke-SprintAIAdapterLifecycle (authoritative shared and user-global adapter lifecycle) + Set-UserSettingsSymlink')
        StableByDesign = $false
        Succeeded      = $settingsOk
        Result         = $settingsResult
        Error          = $settingsError
      })

    # ------------------------------------------------------------------
    # Machine-global concern: retained login scheduled-task pair (once).
    # Selection belongs to the private helper; profile fallback is never reused.
    # ------------------------------------------------------------------
    $loginScheduledTasks = $null
    $loginScheduledTasksOk = $true
    $loginScheduledTaskError = $null
    if (-not $SkipLoginScheduledTasks) {
      try {
        if (-not (Get-Command -Name 'Set-SprintLoginScheduledTaskTarget' -ErrorAction SilentlyContinue)) {
          $loginHelperPath = Join-Path $PSScriptRoot '../private/Set-SprintLoginScheduledTaskTarget.ps1'
          if (-not (Test-Path -LiteralPath $loginHelperPath -PathType Leaf)) { throw "Required helper not found: $loginHelperPath" }
          . $loginHelperPath
        }
        $loginParameters = @{
          Boundary = $Boundary
          GitRoot = $GitRoot
          WorktreePaths = $WorktreePaths
          Confirm = $false
          WhatIf = [bool]$WhatIfPreference
        }
        if ($loginUtilitiesRootWasBound) { $loginParameters.ATAPUtilitiesRoot = $loginUtilitiesRoot }
        if ($PSBoundParameters.ContainsKey('LoginScriptPath')) { $loginParameters.LoginScriptPath = $LoginScriptPath }
        $loginApproved = $PSCmdlet.ShouldProcess('ATAPLoginScript and Unlock BitWarden', "Maintain retained login scheduled-task pair ($Boundary)")
        $loginParameters.WhatIf = [bool]($WhatIfPreference -or -not $loginApproved)
        $loginScheduledTasks = Set-SprintLoginScheduledTaskTarget @loginParameters @hostDispositionParameters
        if ($null -eq $loginScheduledTasks -or -not $loginScheduledTasks.Ok) {
          throw "Login pair maintenance reported failures: $($loginScheduledTasks.Failures -join '; ')"
        }
      } catch {
        $loginScheduledTasksOk = $false
        $loginScheduledTaskError = "Login scheduled-task maintenance failed: $($_.Exception.Message)"
        $errors.Add($loginScheduledTaskError)
        Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Error -Message $loginScheduledTaskError
      }
    }
    $concerns.Add([PSCustomObject]@{
        Concern = 'LoginScheduledTasks'
        Action = ($SkipLoginScheduledTasks ? 'Skipped' : "Set-SprintLoginScheduledTaskTarget ($Boundary)")
        StableByDesign = $false
        Succeeded = $loginScheduledTasksOk
        Error = $loginScheduledTaskError
        Result = $loginScheduledTasks
      })

    # ------------------------------------------------------------------
    # Machine-global concern: PowerShell 7 profile deployment and HostSettings link (once)
    # profile.ps1 is copied from ATAP.IAC; HostSettings.ps1 links to ATAP.IAC. Formerly
    # 'stable-by-design / no-op'; now actively retargeted per H09/SC-0188 (Task
    # 10.13). The worker also removes the obsolete global_ConfigRootKeys.ps1 and
    # global_environmentVariables.ps1 symlinks.
    # ------------------------------------------------------------------
    $profileSymlinksOk = $true
    $profileSymlinksError = $null
    if (-not $SkipProfileSymlinks) {
      try {
        # Resolve the repo roots used by the compatibility cmdlet. Start tracks the
        # sprint worktrees; End resets to the stable repositories under GitRoot.
        if (-not $PSBoundParameters.ContainsKey('ATAPUtilitiesRoot') -or [string]::IsNullOrWhiteSpace($ATAPUtilitiesRoot)) {
          if ($Boundary -eq 'Start') {
            $utilMatch = @($WorktreePaths | Where-Object { (Split-Path $_ -Leaf) -match '^ATAP\.Utilities-wt-' })
            $ATAPUtilitiesRoot = if ($utilMatch.Count -gt 0) { $utilMatch[0] } else { Join-Path $GitRoot 'ATAP.Utilities' }
          } else {
            $ATAPUtilitiesRoot = Join-Path $GitRoot 'ATAP.Utilities'
          }
        }
        if (-not $PSBoundParameters.ContainsKey('ATAPIACRoot') -or [string]::IsNullOrWhiteSpace($ATAPIACRoot)) {
          if ($Boundary -eq 'Start') {
            $iacMatch = @($WorktreePaths | Where-Object { (Split-Path $_ -Leaf) -match '^ATAP\.IAC-wt-' })
            if ($iacMatch.Count -eq 0) {
              $iacMatch = @(Get-ChildItem -Path $GitRoot -Directory -Filter 'ATAP.IAC-wt-*' -ErrorAction SilentlyContinue |
                  Sort-Object Name | Select-Object -Last 1 -ExpandProperty FullName)
            }
            $ATAPIACRoot = if ($iacMatch.Count -gt 0) { $iacMatch[0] } else { Join-Path $GitRoot 'ATAP.IAC' }
          } else {
            $ATAPIACRoot = Join-Path $GitRoot 'ATAP.IAC'
          }
        }

        if ($PSCmdlet.ShouldProcess($ATAPUtilitiesRoot, "Deploy PowerShell 7 profile and retarget HostSettings ($Boundary)")) {
          $profileSymlinkResult = Set-PowerShell7ProfileSymlink `
            -ATAPUtilitiesRoot $ATAPUtilitiesRoot `
            -ATAPIACRoot $ATAPIACRoot `
            -Confirm:$false
          if (-not $profileSymlinkResult.Ok) {
            $profileSymlinksOk = $false
            $profileSymlinksError = "Profile symlink retarget reported failures: $($profileSymlinkResult.Failures -join '; ')"
            $errors.Add($profileSymlinksError)
            Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Error -Message $profileSymlinksError
          }
        }
      } catch {
        $profileSymlinksOk = $false
        $profileSymlinksError = "Profile symlink retarget failed: $($_.Exception.Message)"
        $errors.Add($profileSymlinksError)
        Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Error -Message $profileSymlinksError
      }
    }
    $concerns.Add([PSCustomObject]@{
        Concern        = 'PowerShell7ProfileSymlinks'
        Action         = ($SkipProfileSymlinks ? 'Skipped' : "Set-PowerShell7ProfileSymlink ($Boundary)")
        StableByDesign = $false
        Succeeded      = $profileSymlinksOk
        Error          = $profileSymlinksError
      })

    # ------------------------------------------------------------------
    # User-profile concerns: developer and service-account profiles (once)
    # Each applicable identity receives Documents\PowerShell\profile.ps1 that
    # tracks the ATAP.Utilities sprint or stable profile source.
    # ------------------------------------------------------------------
    $developerProfilesOk = $true
    $developerProfilesError = $null
    $serviceProfilesOk = $true
    $serviceProfilesError = $null
    try {
      if (-not $SkipProfileSymlinks -and $PSCmdlet.ShouldProcess($ATAPUtilitiesRoot, "Retarget developer and service-account PowerShell profiles ($Boundary)")) {
        $userProfileResult = Set-SprintBoundaryUserProfiles `
          -ATAPUtilitiesRoot $ATAPUtilitiesRoot `
          -ATAPIACRoot $ATAPIACRoot `
          -GitRoot $GitRoot `
          -Confirm:$false `
          -WhatIf:$WhatIfPreference

        foreach ($warning in @($userProfileResult.Warnings)) {
          Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Important -Message $warning
        }

        $developerFailures = @(
          $userProfileResult.Profiles |
            Where-Object { $_.Kind -eq 'Developer' -and -not $_.Succeeded }
        )
        $serviceFailures = @(
          $userProfileResult.Profiles |
            Where-Object { $_.Kind -eq 'ServiceAccount' -and -not $_.Succeeded }
        )

        if ($developerFailures.Count -gt 0) {
          $developerProfilesOk = $false
          $developerProfilesError = "Developer profile deployment reported failures: $((@($developerFailures.Error) | Where-Object { $_ }) -join '; ')"
          $errors.Add($developerProfilesError)
          Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Error -Message $developerProfilesError
        }

        if ($serviceFailures.Count -gt 0) {
          $serviceProfilesOk = $false
          $serviceProfilesError = "Service-account profile deployment reported failures: $((@($serviceFailures.Error) | Where-Object { $_ }) -join '; ')"
          $errors.Add($serviceProfilesError)
          Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Error -Message $serviceProfilesError
        }
      }
    } catch {
      $developerProfilesOk = $false
      $serviceProfilesOk = $false
      $developerProfilesError = "Managed user-profile deployment failed: $($_.Exception.Message)"
      $serviceProfilesError = $developerProfilesError
      $errors.Add($developerProfilesError)
      Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Error -Message $developerProfilesError
    }
    $concerns.Add([PSCustomObject]@{
        Concern        = 'DeveloperPowerShellProfiles'
        Action         = ($SkipProfileSymlinks ? 'Skipped' : "Set-SprintBoundaryUserProfiles ($Boundary)")
        StableByDesign = $false
        Succeeded      = $developerProfilesOk
        Error          = $developerProfilesError
      })
    $concerns.Add([PSCustomObject]@{
        Concern        = 'ServiceAccountPowerShellProfiles'
        Action         = ($SkipProfileSymlinks ? 'Skipped' : "Set-SprintBoundaryUserProfiles ($Boundary)")
        StableByDesign = $false
        Succeeded      = $serviceProfilesOk
        Error          = $serviceProfilesError
      })

    # ------------------------------------------------------------------
    # Local registration of the managed, profiled PowerShell 7 remoting
    # endpoint (SC-0267). This is a local-only, sibling step to the profile
    # deployment above -- it registers/refreshes the WithProfiles.pssc-defined
    # session configuration on THIS host so it reflects whichever profile
    # payloads Set-SprintBoundaryUserProfiles just deployed. Cross-host
    # registration on a peer (for example utat01 from utat022) is a separate,
    # explicit call to Register-ProfiledRemotingEndpoint -ComputerName -Credential,
    # not performed automatically at every boundary.
    # ------------------------------------------------------------------
    $profiledEndpointOk = $true
    $profiledEndpointError = $null
    $profiledEndpointAction = 'NotProcessed'
    $profiledEndpointReason = $null
    $profiledEndpointState = $null
    try {
      if ($SkipProfileSymlinks) {
        $profiledEndpointAction = 'Skipped'
        $profiledEndpointReason = 'Profile deployment and its sibling endpoint concern were skipped.'
      } elseif ($ProfiledRemotingPolicy -eq 'Disabled') {
        $profiledEndpointAction = 'NotApplicable'
        $profiledEndpointReason = 'ProfiledRemotingPolicy is Disabled; endpoint registration was not invoked.'
      } else {
        $profiledEndpointState = Get-ProfiledRemotingBoundaryState
        $remotingAbsent = -not $profiledEndpointState.RemotingSurfacePresent -and -not $profiledEndpointState.ManagedEndpointStatePresent
        if ($remotingAbsent -and $ProfiledRemotingPolicy -eq 'Auto') {
          $profiledEndpointAction = 'NotApplicable'
          $profiledEndpointReason = 'Auto policy found no PowerShell session configurations and no managed endpoint state; endpoint registration is not applicable on this host.'
        } elseif ($remotingAbsent) {
          $profiledEndpointOk = $false
          $profiledEndpointAction = 'RequiredUnavailable'
          $profiledEndpointError = "Required profiled remoting is unavailable: no PowerShell session configurations or managed endpoint state were found. Enable PowerShell remoting explicitly outside SprintEnd, then rerun with -ProfiledRemotingPolicy Required. Probe: $($profiledEndpointState.ProbeError)"
          $errors.Add($profiledEndpointError)
          Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Error -Message $profiledEndpointError
        } elseif ($profiledEndpointState.BrokenPowerShell7ConfigurationCount -gt 0) {
          $profiledEndpointOk = $false
          $profiledEndpointAction = 'RepairRequired'
          $brokenNames = @($profiledEndpointState.BrokenPowerShell7Configurations.Name) -join ', '
          $repairSteps = @($profiledEndpointState.RepairGuidance) -join '; '
          $profiledEndpointError = "Enabled PowerShell 7 session configuration(s) have missing plug-in binaries: $brokenNames. The canonical installed plug-in is '$($profiledEndpointState.CanonicalPluginPath)'. Repair only the existing WSMan Filename values from an elevated, profile-enabled PowerShell 7 session, then restart WinRM and rerun SprintEnd. Suggested commands: $repairSteps"
          $errors.Add($profiledEndpointError)
          Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Error -Message $profiledEndpointError
        } elseif (-not (Get-Command -Name Register-ProfiledRemotingEndpoint -ErrorAction SilentlyContinue)) {
          $profiledEndpointOk = $false
          $profiledEndpointAction = 'RegistrationUnavailable'
          $profiledEndpointError = 'Register-ProfiledRemotingEndpoint (ATAP.Utilities.PowerShell) is required because remoting or managed endpoint state exists, but the command is unavailable.'
          $errors.Add($profiledEndpointError)
          Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Error -Message $profiledEndpointError
        } elseif ($PSCmdlet.ShouldProcess('local', "Register profiled PowerShell 7 remoting endpoint ($Boundary, policy $ProfiledRemotingPolicy)")) {
          $profiledEndpointAction = ($WhatIfPreference ? 'WouldRefresh' : 'Refresh')
          $endpointResult = Register-ProfiledRemotingEndpoint -Confirm:$false -WhatIf:$WhatIfPreference
          if (-not $endpointResult.Ok) {
            $profiledEndpointOk = $false
            $profiledEndpointError = "Profiled remoting endpoint registration reported failures: $($endpointResult.Failures -join '; ')"
            $errors.Add($profiledEndpointError)
            Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Error -Message $profiledEndpointError
          }
        } elseif ($WhatIfPreference) {
          $profiledEndpointAction = 'WouldRefresh'
        }
      }
    } catch {
      $profiledEndpointOk = $false
      $profiledEndpointError = "Profiled remoting endpoint registration failed: $($_.Exception.Message)"
      $errors.Add($profiledEndpointError)
      Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Error -Message $profiledEndpointError
    }
    $concerns.Add([PSCustomObject]@{
        Concern        = 'ProfiledRemotingEndpoint'
        Action         = $profiledEndpointAction
        StableByDesign = $false
        Succeeded      = $profiledEndpointOk
        Error          = $profiledEndpointError
        Policy         = $ProfiledRemotingPolicy
        Reason         = $profiledEndpointReason
        State          = $profiledEndpointState
      })

    # ------------------------------------------------------------------
    # Stable operational concern: the single DPOM PrimaryRole.json marker
    # lives under Dropbox outside every Git worktree. Boundary processing
    # validates the shared marker and may migrate a lone legacy ProgramData
    # marker, but never rewrites role content or chooses between conflicts.
    # ------------------------------------------------------------------
    $primaryRoleMarkerOk = $true
    $primaryRoleMarkerError = $null
    $primaryRoleMarkerAction = 'NotProcessed'
    try {
      $primaryRoleTarget = if ([string]::IsNullOrWhiteSpace($PrimaryRoleSharedStatePath)) {
        Join-Path (Split-Path -Path ([IO.Path]::GetFullPath($GitRoot)) -Parent) 'ATAP\ParityState'
      } else {
        $PrimaryRoleSharedStatePath
      }
      if ($PSCmdlet.ShouldProcess($primaryRoleTarget, "Validate shared DPOM primary-role marker ($Boundary)")) {
        $primaryRoleParameters = @{
          Boundary = $Boundary
          GitRoot = $GitRoot
          Confirm = $false
          WhatIf = $WhatIfPreference
        }
        if (-not [string]::IsNullOrWhiteSpace($PrimaryRoleSharedStatePath)) {
          $primaryRoleParameters.SharedStatePath = $PrimaryRoleSharedStatePath
        }
        $primaryRoleResult = Sync-SprintBoundaryPrimaryRoleMarker @primaryRoleParameters
        $primaryRoleMarkerAction = $primaryRoleResult.Action
      } elseif ($WhatIfPreference) {
        $primaryRoleMarkerAction = 'WhatIf'
      }
    } catch {
      $primaryRoleMarkerOk = $false
      $primaryRoleMarkerError = "Shared DPOM primary-role marker validation failed: $($_.Exception.Message)"
      $errors.Add($primaryRoleMarkerError)
      Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Error -Message $primaryRoleMarkerError
    }
    $concerns.Add([PSCustomObject]@{
        Concern        = 'SharedPrimaryRoleMarker'
        Action         = $primaryRoleMarkerAction
        StableByDesign = $true
        Succeeded      = $primaryRoleMarkerOk
        Error          = $primaryRoleMarkerError
      })

    # ------------------------------------------------------------------
    # Stable-by-design concern: ConfigRootKeys
    # ------------------------------------------------------------------
    $concerns.Add([PSCustomObject]@{
        Concern        = 'ConfigRootKeys'
        Action         = 'None (in-process bootstrap via Initialize-ATAPConfigurationGlobals; legacy symlink removed by profile retarget)'
        StableByDesign = $true
        Succeeded      = $true
        Error          = $null
      })
  }

  end {
    Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Debug -Message "Leaving function $fn ($($errors.Count) error(s))"
    [PSCustomObject]@{
      HostDisposition = $hostDispositionParameters['HostDisposition']
      Boundary    = $Boundary
      DryRun      = [bool]$WhatIfPreference
      Concerns    = $concerns.ToArray()
      PerWorktree = $perWorktree.ToArray()
      Errors      = $errors.ToArray()
      LoginScheduledTasks = $loginScheduledTasks
      LoginScheduledTaskError = $loginScheduledTaskError
    }
  }
}
