function New-SprintEndHandoff {
  <#
  .SYNOPSIS
  Generates the non-interactive SprintEnd handoff file.

  .DESCRIPTION
  Writes an atomic, sprint-specific handoff with an explicit working directory,
  safe worktree removal order, non-interactive stable synchronization,
  database-only cleanup, BuildMaster variable cleanup, boundary verification,
  and self-removal. Bitwarden secret deletion and SQL-instance removal are
  deliberately absent.

  .PARAMETER EvidenceRoot
  Caller-bound absolute working root outside repository worktrees. Required before
  adapter reset or handoff generation; the generated boundary command retains it.

  .PARAMETER GitRoot
  Parent directory containing stable repositories and sprint worktrees.

  .PARAMETER WorktreePaths
  Sprint worktrees to remove. _Planning is ordered last.

  .PARAMETER SprintNumber
  Closing sprint number. Defaults from WorktreePaths when omitted.

  .PARAMETER OutputPath
  Handoff path. Defaults to <GitRoot>/HANDOFF.SprintNNNN.md.

  .PARAMETER ProfiledRemotingPolicy
  Policy embedded in the pre-removal stable boundary reset. Defaults to Auto.

  .PARAMETER DatabaseCleanupTargets
  Optional exact cleanup records containing InstanceName and Databases. Omit to
  retain the cleanup command's default targeting; an explicit empty value is invalid.

  .PARAMETER HostDisposition
      Explicit operator-approved host and identity disposition. Allows only the declared
      personal BW_SESSION scopes and login-task mode; omission retains strict defaults.

  .OUTPUTS
  FileInfo for the generated handoff, or a planned result under WhatIf.

  .PARAMETER RetainedGeneratedArtifacts
  Writes a handoff that removes no sprint worktree or branch and runs the final
  check with the retained _generated folders. Requires -GeneratedArtifactArchive.

  .PARAMETER GeneratedArtifactArchive
  Folder of the checked copy of the sprint _generated folders.

  .EXAMPLE
  New-SprintEndHandoff -GitRoot C:\Repos -WorktreePaths $paths -EvidenceRoot $OutputRoot

  .NOTES
  AI assisted using Powershell.instructions.md as guidelines.
  #>
  [CmdletBinding(SupportsShouldProcess, ConfirmImpact = 'Medium')]
  [OutputType([PSCustomObject])]
  param(
    [Parameter()]
    [string]$EvidenceRoot,

    [Parameter(Mandatory)]
    [ValidateScript({ Test-Path -LiteralPath $_ -PathType Container })]
    [string]$GitRoot,

    [Parameter()]
    [AllowNull()]
    [AllowEmptyCollection()]
    [string[]]$WorktreePaths = @(),

    [Parameter()]
    [ValidatePattern('^\d{1,4}$')]
    [string]$SprintNumber,

    [Parameter()]
    [string]$OutputPath,

    [Parameter()]
    [ValidateSet('Disabled', 'Auto', 'Required')]
    [string]$ProfiledRemotingPolicy = 'Auto',

    [Parameter()]
    [switch]$RetainedGeneratedArtifacts,

    [Parameter()]
    [string]$GeneratedArtifactArchive,

    [Parameter()]
    [AllowNull()]
    [AllowEmptyCollection()]
    [object[]]$DatabaseCleanupTargets,

    [Parameter()]
    [AllowNull()]
    [object]$HostDisposition
  )

  begin {
    if (-not $WhatIfPreference) {
      if ([string]::IsNullOrWhiteSpace($EvidenceRoot) -or -not [IO.Path]::IsPathFullyQualified($EvidenceRoot)) {
        throw 'New-SprintEndHandoff requires an explicit absolute EvidenceRoot before requested effects.'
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

    $fn = 'New-SprintEndHandoff'
    $mn = 'ATAP.Utilities.BuildTooling.PowerShell'
    Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Debug -Message 'Function started'
  }

  process {
    # Do not mark this collection Mandatory. PowerShell treats an explicitly
    # empty mandatory array as missing and prompts for input; a noninteractive
    # BuildMaster worker then waits forever. Validate explicitly so omitted,
    # null, empty, and blank entries all fail immediately without host input.
    if (@($WorktreePaths).Count -eq 0) {
      throw 'New-SprintEndHandoff requires at least one WorktreePaths entry.'
    }
    if ($RetainedGeneratedArtifacts -and [string]::IsNullOrWhiteSpace($GeneratedArtifactArchive)) {
      throw '-RetainedGeneratedArtifacts requires -GeneratedArtifactArchive.'
    }
    if (@($WorktreePaths | Where-Object { [string]::IsNullOrWhiteSpace($_) }).Count -gt 0) {
      throw 'New-SprintEndHandoff WorktreePaths entries must not be null, empty, or whitespace.'
    }

    function ConvertTo-SprintEndHandoffSingleQuotedLiteral {
      param(
        [Parameter(Mandatory)]
        [AllowEmptyString()]
        [string]$Value
      )
      return "'" + ($Value -replace "'", "''") + "'"
    }

    $databaseTargetLines = [System.Collections.Generic.List[string]]::new()
    if ($PSBoundParameters.ContainsKey('DatabaseCleanupTargets')) {
      if (@($DatabaseCleanupTargets).Count -eq 0 -or $null -eq $DatabaseCleanupTargets) {
        throw 'DatabaseCleanupTargets must contain at least one exact target record when supplied.'
      }
      foreach ($target in $DatabaseCleanupTargets) {
        $instanceName = [string]$target.InstanceName
        $databases = @($target.Databases)
        if ([string]::IsNullOrWhiteSpace($instanceName) -or $databases.Count -eq 0 -or
          @($databases | Where-Object { $_ -isnot [string] -or [string]::IsNullOrWhiteSpace($_) }).Count -gt 0) {
          throw 'Every DatabaseCleanupTargets record requires InstanceName and nonempty exact Databases names.'
        }
        $instanceLiteral = ConvertTo-SprintEndHandoffSingleQuotedLiteral -Value $instanceName
        $databaseLiterals = @($databases | ForEach-Object { ConvertTo-SprintEndHandoffSingleQuotedLiteral -Value $_ })
        $databaseTargetLines.Add("    @{ InstanceName = $instanceLiteral; Databases = @($($databaseLiterals -join ', ')) }")
      }
    }

    $gitRootFull = [IO.Path]::GetFullPath($GitRoot)
    if ([string]::IsNullOrWhiteSpace($SprintNumber)) {
      $sprintNumbers = @($WorktreePaths | ForEach-Object {
          $leaf = Split-Path -Path $_ -Leaf
          if ($leaf -match '-Sprint-(\d{4})-work-items$') { $Matches[1] }
        } | Select-Object -Unique)
      if ($sprintNumbers.Count -eq 1) {
        $SprintNumber = $sprintNumbers[0]
      } elseif ($sprintNumbers.Count -gt 1) {
        throw "WorktreePaths contain multiple sprint numbers: $($sprintNumbers -join ', '). Pass -SprintNumber explicitly."
      } elseif ([string]::IsNullOrWhiteSpace($OutputPath)) {
        throw 'Could not infer SprintNumber from WorktreePaths. Pass -SprintNumber or -OutputPath.'
      }
    }
    if (-not [string]::IsNullOrWhiteSpace($SprintNumber)) {
      $SprintNumber = '{0:D4}' -f [int]$SprintNumber
    }
    if ([string]::IsNullOrWhiteSpace($OutputPath)) {
      $OutputPath = Join-Path $gitRootFull "HANDOFF.Sprint$SprintNumber.md"
    }
    $outputPathFull = [IO.Path]::GetFullPath($OutputPath)
    $gitRootLiteral = ConvertTo-SprintEndHandoffSingleQuotedLiteral -Value $gitRootFull
    $outputPathLiteral = ConvertTo-SprintEndHandoffSingleQuotedLiteral -Value $outputPathFull
    $orderedWorktrees = @($WorktreePaths | Sort-Object {
        $leaf = Split-Path -Path $_ -Leaf
        if ($leaf -like '_Planning*') { 3 }
        elseif ($leaf -like 'SharedVSCode*') { 2 }
        else { 1 }
      }, { Split-Path -Path $_ -Leaf })

    $lines = [System.Collections.Generic.List[string]]::new()
    $lines.Add('# Agent Handoff - Resume SprintEnd')
    $lines.Add('')
    $lines.Add("Run these commands from ``$gitRootFull`` in PowerShell 7 with profiles enabled.")
    $lines.Add('')
    $lines.Add('```powershell')
    $lines.Add("Set-Location -LiteralPath $gitRootLiteral")
    $lines.Add("`$env:GIT_EDITOR = 'true'")
    $lines.Add("`$env:GIT_MERGE_AUTOEDIT = 'no'")
    $lines.Add("Import-Module ATAP.Utilities.BuildTooling.PowerShell -Force")
    $lines.Add("Import-Module ATAP.Utilities.BuildTooling.SprintLifecycle.PowerShell -Force")
    $lines.Add('')

    $lines.Add('$hostDispositionParameters = @{}')
    if ($hostDispositionParameters.ContainsKey('HostDisposition')) {
      $dispositionJson = $hostDispositionParameters.HostDisposition | ConvertTo-Json -Depth 10 -Compress
      $dispositionLiteral = ConvertTo-SprintEndHandoffSingleQuotedLiteral -Value $dispositionJson
      $lines.Add("`$hostDispositionParameters.HostDisposition = ConvertFrom-Json -InputObject $dispositionLiteral")
    }
    $lines.Add('')

    # CP06-D01/D02 (Sprint 0012 close incident, Task 13.20.a): the boundary
    # reset must run BEFORE any worktree is removed, and must carry the actual
    # sprint WorktreePaths captured by this function's own -WorktreePaths
    # parameter -- never a disk rescan performed after worktrees are gone, and
    # never a stable repository root substituted for a missing sprint
    # worktree. Retargeting junctions/adapters back to stable while each
    # sprint worktree still exists on disk is what makes per-repository
    # retargeting completable; deferring this call until after removal (the
    # pre-fix ordering) left it with nothing to retarget and forced an unsafe
    # stable-root substitution during the Sprint 0012 live close.
    $lines.Add('# Reset the boundary for every sprint worktree BEFORE any worktree is removed.')
    $lines.Add('# WorktreePaths below are the actual sprint worktrees carried from this')
    $lines.Add('# handoff''s own generation-time parameters (Task 13.20.a; CP06-D01/D02) --')
    $lines.Add('# never rescan GitRoot for worktrees at resume time, and never substitute a')
    $lines.Add('# stable repository path for a sprint worktree.')
    $lines.Add('$boundaryParams = @{')
    $lines.Add("  Boundary = 'End'")
    $lines.Add("  EvidenceRoot = $(ConvertTo-SprintEndHandoffSingleQuotedLiteral -Value $EvidenceRoot)")
    $lines.Add("  SharedVSCodeWorktreePath = Join-Path $gitRootLiteral 'SharedVSCode'")
    $lines.Add("  ProfiledRemotingPolicy = '$ProfiledRemotingPolicy'")
    $lines.Add('  WorktreePaths = @(')
    for ($worktreeIndex = 0; $worktreeIndex -lt $orderedWorktrees.Count; $worktreeIndex++) {
      $worktreeLiteral = ConvertTo-SprintEndHandoffSingleQuotedLiteral -Value ([IO.Path]::GetFullPath($orderedWorktrees[$worktreeIndex]))
      $trailingComma = if ($worktreeIndex -lt $orderedWorktrees.Count - 1) { ',' } else { '' }
      $lines.Add("    $worktreeLiteral$trailingComma")
    }
    $lines.Add('  )')
    $lines.Add('  Confirm = $false')
    $lines.Add('}')
    $lines.Add('$boundaryResetResult = Set-SprintBoundaryContext @boundaryParams @hostDispositionParameters')
    $lines.Add('if (@($boundaryResetResult.Errors).Count -gt 0) {')
    $lines.Add('  throw "Boundary reset reported errors before worktree removal: $($boundaryResetResult.Errors -join ''; '')"')
    $lines.Add('}')
    $lines.Add('')

    if ($RetainedGeneratedArtifacts) {
      $lines.Add('# The sprint worktrees and their branches are kept: their _generated folders are')
      $lines.Add('# retained. Do not remove them until the operator says so. Only the local')
      $lines.Add('# branches are kept: the merge deletes the sprint branches on GitHub.')
      $lines.Add('')
    }
    foreach ($worktreePath in @($RetainedGeneratedArtifacts ? @() : $orderedWorktrees)) {
      $full = [IO.Path]::GetFullPath($worktreePath)
      $leaf = Split-Path -Path $full -Leaf
      $stableName = $leaf -replace '-wt-\d+-Sprint-\d{4}-work-items$', ''
      $stablePath = Join-Path $gitRootFull $stableName
      $branchName = $leaf.Substring($stableName.Length + 4)
      $fullLiteral = ConvertTo-SprintEndHandoffSingleQuotedLiteral -Value $full
      $stablePathLiteral = ConvertTo-SprintEndHandoffSingleQuotedLiteral -Value $stablePath
      $branchNameLiteral = ConvertTo-SprintEndHandoffSingleQuotedLiteral -Value $branchName
      $lines.Add("# Remove $leaf")
      $lines.Add("`$teardownResult = Remove-SprintWorktreeSafely -RepositoryPath $stablePathLiteral -WorktreePath $fullLiteral -MaxAttempts 3 -RetryDelayMilliseconds 500 -ThrowOnFailure -Confirm:`$false")
      $lines.Add("if (-not `$teardownResult.Ok) { throw 'Worktree teardown did not complete; preserve the generated minimal teardown handoff and resume only that step.' }")
      $lines.Add("if (git -C $stablePathLiteral branch --list $branchNameLiteral) { git -C $stablePathLiteral branch -D $branchNameLiteral }")
      $lines.Add('')
    }
    $lines.Add('# Synchronize stable worktrees without opening an editor.')
    foreach ($worktreePath in $orderedWorktrees) {
      $leaf = Split-Path -Path $worktreePath -Leaf
      $stableName = $leaf -replace '-wt-\d+-Sprint-\d{4}-work-items$', ''
      $stablePath = Join-Path $gitRootFull $stableName
      $stablePathLiteral = ConvertTo-SprintEndHandoffSingleQuotedLiteral -Value $stablePath
      $lines.Add("Test-SprintEndPullOverlap -RepoPath $stablePathLiteral -Fetch -ThrowOnOverlap")
      $lines.Add("git -C $stablePathLiteral pull --ff-only origin main")
    }
    $lines.Add('')
    $lines.Add('# Infrastructure cleanup: databases only; never SQL instances or Bitwarden secrets.')
    $lines.Add('$cleanupParams = @{')
    $lines.Add("  GitRoot = $gitRootLiteral")
    $lines.Add("  EvidenceRoot = $(ConvertTo-SprintEndHandoffSingleQuotedLiteral -Value $EvidenceRoot)")
    $lines.Add('  DeveloperNames = @($env:USERNAME)')
    $lines.Add('  Apply = $true')
    $lines.Add('  Confirm = $false')
    $lines.Add("  ProfiledRemotingPolicy = '$ProfiledRemotingPolicy'")
    if ($PSBoundParameters.ContainsKey('DatabaseCleanupTargets')) {
      $lines.Add('  DatabaseCleanupTargets = @(')
      foreach ($targetLine in $databaseTargetLines) { $lines.Add($targetLine) }
      $lines.Add('  )')
    }
    $lines.Add('}')
    $lines.Add('$cleanupResult = Invoke-SprintEndInfrastructureCleanup @cleanupParams @hostDispositionParameters')
    $lines.Add('if ($null -eq $cleanupResult -or -not $cleanupResult.Ok -or -not $cleanupResult.Applied -or @($cleanupResult.Failures).Count -gt 0) {')
    $lines.Add('  throw "Infrastructure cleanup did not meet acceptance; retain this handoff. Failures: $($cleanupResult.Failures -join ''; '')"')
    $lines.Add('}')
    $lines.Add('$boundaryTestParams = @{')
    $lines.Add("  GitRoot = $gitRootLiteral")
    $lines.Add('  TestFreshShell = $true')
    $lines.Add('  ThrowOnFailure = $true')
    $lines.Add('}')
    if ($RetainedGeneratedArtifacts) {
      $archiveLiteral = ConvertTo-SprintEndHandoffSingleQuotedLiteral -Value ([IO.Path]::GetFullPath($GeneratedArtifactArchive))
      $retainedLiterals = @($orderedWorktrees | ForEach-Object { ConvertTo-SprintEndHandoffSingleQuotedLiteral -Value ([IO.Path]::GetFullPath($_)) })
      $lines.Add('$boundaryTestParams.RetainedGeneratedArtifacts = $true')
      $lines.Add("`$boundaryTestParams.GeneratedArtifactArchive = $archiveLiteral")
      $lines.Add("`$boundaryTestParams.WorktreePaths = @($($retainedLiterals -join ', '))")
    }
    $lines.Add('Test-SprintEndBoundaryState @boundaryTestParams @hostDispositionParameters')
    $lines.Add('')
    $lines.Add('# Remove this handoff only after every command above succeeds.')
    $lines.Add('$handoffRemovalParams = @{')
    $lines.Add("  LiteralPath = $outputPathLiteral")
    $lines.Add('  Force = $true')
    $lines.Add('}')
    $lines.Add('Remove-Item @handoffRemovalParams')
    $lines.Add('```')
    $content = $lines -join [Environment]::NewLine

    $changed = -not (Test-Path -LiteralPath $outputPathFull -PathType Leaf) -or
      ((Get-Content -Raw -LiteralPath $outputPathFull) -ne $content)
    if ($changed -and $PSCmdlet.ShouldProcess($outputPathFull, 'Atomically write SprintEnd handoff')) {
      $directory = Split-Path -Path $outputPathFull -Parent
      if (-not (Test-Path -LiteralPath $directory -PathType Container)) {
        New-Item -ItemType Directory -Path $directory -Force | Out-Null
      }
      $tempPath = Join-Path $directory ('.' + [IO.Path]::GetFileName($outputPathFull) + '.' + [guid]::NewGuid().ToString('N') + '.tmp')
      try {
        [IO.File]::WriteAllText($tempPath, $content, [Text.UTF8Encoding]::new($false))
        Move-Item -LiteralPath $tempPath -Destination $outputPathFull -Force
      } finally {
        if (Test-Path -LiteralPath $tempPath) {
          Remove-Item -LiteralPath $tempPath -Force -ErrorAction SilentlyContinue
        }
      }
    }

    return [PSCustomObject]@{
      HostDisposition = $hostDispositionParameters['HostDisposition']
      Path             = $outputPathFull
      Changed          = $changed
      SprintNumber     = $SprintNumber
      WorktreeCount    = $orderedWorktrees.Count
      ContainsSecretsDeletion = $false
      ContainsInstanceRemoval = $false
      WorkingDirectory = $gitRootFull
    }
  }

  end {
    Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Debug -Message 'Function completed'
  }
}
