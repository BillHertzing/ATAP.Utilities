function Invoke-SprintEndOverviewClose {
  <#
  .SYNOPSIS
  Updates the parent Overview workspace and archives the closing sprint workspace.

  .DESCRIPTION
  Requires the closing sprint Overview workspace at the Git root, invokes
  Update-OverviewWorkspaceStableInfo with its real RootWorkspacePath contract,
  then archives the sprint workspace beneath the active planning worktree.
  A repeated close succeeds when only the archived copy is left. The sprint
  workspace is kept when the parent workspace could not be updated.

  .PARAMETER GitRoot
  Parent directory containing Overview.code-workspace and the sprint workspace.

  .PARAMETER PlanningRoot
  Active planning sprint worktree that receives the workspace archive.

  .PARAMETER SprintNumber
  Closing sprint number.

  .PARAMETER ArchiveOnly
  Only copies the sprint workspace into the archive, so the copy can be
  committed before the merge. Nothing outside PlanningRoot changes.

  .OUTPUTS
  PSCustomObject containing update and archive results.

  .NOTES
  AI assisted using Powershell.instructions.md as guidelines.
  #>
  [CmdletBinding(SupportsShouldProcess, ConfirmImpact = 'Medium')]
  [OutputType([PSCustomObject])]
  param(
    [Parameter(Mandatory)]
    [ValidateScript({ Test-Path -LiteralPath $_ -PathType Container })]
    [string]$GitRoot,

    [Parameter(Mandatory)]
    [ValidateScript({ Test-Path -LiteralPath $_ -PathType Container })]
    [string]$PlanningRoot,

    [Parameter(Mandatory)]
    [ValidateRange(1, 9999)]
    [int]$SprintNumber,

    [Parameter()]
    [switch]$ArchiveOnly
  )

  begin {
    $fn = 'Invoke-SprintEndOverviewClose'
    $mn = 'ATAP.Utilities.BuildTooling.PowerShell'
    Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Debug -Message 'Function started'
  }

  process {
    $gitRootFull = [IO.Path]::GetFullPath($GitRoot)
    $planningRootFull = [IO.Path]::GetFullPath($PlanningRoot)
    $sprintText = '{0:D4}' -f $SprintNumber
    $sourceWorkspaceCandidates = @(
      (Join-Path $gitRootFull "Overview.Sprint.$sprintText.code-workspace"),
      # Legacy compatibility candidates:
      (Join-Path $gitRootFull "Overview.Sprint$sprintText.code-workspace"),
      (Join-Path $gitRootFull "OverviewSprint$sprintText.code-workspace"),
      (Join-Path $gitRootFull "OverViewSprint$sprintText.code-workspace")
    )
    $sourceWorkspacePath = @(
      $sourceWorkspaceCandidates |
        Where-Object { Test-Path -LiteralPath $_ -PathType Leaf }
    ) | Select-Object -First 1
    $archiveDirectory = Join-Path $planningRootFull 'SprintRetrospective\WorkspaceArchive'
    if (-not $sourceWorkspacePath) {
      $archivedPath = @($sourceWorkspaceCandidates |
          ForEach-Object { Join-Path $archiveDirectory (Split-Path -Path $_ -Leaf) } |
          Where-Object { Test-Path -LiteralPath $_ -PathType Leaf }) | Select-Object -First 1
      if ($archivedPath) {
        return [PSCustomObject]@{
          Ok                   = $true
          SprintNumber         = $sprintText
          AlreadyClosed        = $true
          ArchiveDirectoryPath = $archiveDirectory
          ArchiveWorkspacePath = $archivedPath
        }
      }
      throw "Required closing-sprint workspace does not exist. Tried: $($sourceWorkspaceCandidates -join ', ')."
    }

    $archiveWorkspacePath = Join-Path $archiveDirectory (Split-Path -Path $sourceWorkspacePath -Leaf)
    if ($ArchiveOnly) {
      $sourceHash = (Get-FileHash -LiteralPath $sourceWorkspacePath -Algorithm SHA256).Hash
      if (-not (Test-Path -LiteralPath $archiveWorkspacePath -PathType Leaf) -and
          $PSCmdlet.ShouldProcess($archiveWorkspacePath, "Copy '$sourceWorkspacePath'")) {
        New-Item -ItemType Directory -Path $archiveDirectory -Force | Out-Null
        Copy-Item -LiteralPath $sourceWorkspacePath -Destination $archiveWorkspacePath
      }
      if ((Test-Path -LiteralPath $archiveWorkspacePath -PathType Leaf) -and
          (Get-FileHash -LiteralPath $archiveWorkspacePath -Algorithm SHA256).Hash -ne $sourceHash) {
        throw "The archived workspace '$archiveWorkspacePath' differs from '$sourceWorkspacePath'. Review both, remove the outdated archive copy, then re-run."
      }
      return [PSCustomObject]@{
        Ok                   = $true
        SprintNumber         = $sprintText
        SourceWorkspacePath  = $sourceWorkspacePath
        ArchiveDirectoryPath = $archiveDirectory
        ArchiveWorkspacePath = $archiveWorkspacePath
      }
    }

    $preferredRoot = Join-Path $gitRootFull 'Overview.code-workspace'
    $legacyRoot = Join-Path $gitRootFull 'OverView.code-workspace'
    $rootWorkspacePath = if (Test-Path -LiteralPath $preferredRoot -PathType Leaf) {
      $preferredRoot
    } elseif (Test-Path -LiteralPath $legacyRoot -PathType Leaf) {
      $legacyRoot
    } else {
      $preferredRoot
    }

    $updateParameters = @{
      GitRoot             = $gitRootFull
      RootWorkspacePath   = $rootWorkspacePath
      SourceWorkspacePath = $sourceWorkspacePath
      Confirm             = $false
    }
    if ($WhatIfPreference) { $updateParameters.WhatIf = $true }
    $update = Update-OverviewWorkspaceStableInfo @updateParameters

    $archiveParameters = @{
      SprintNumber        = $SprintNumber
      GitRoot             = $gitRootFull
      SourceWorkspacePath = $sourceWorkspacePath
      ArchiveDirectoryPath = $archiveDirectory
      Confirm             = $false
    }
    if ($WhatIfPreference) { $archiveParameters.WhatIf = $true }
    # Without the parent update, removing the sprint workspace would leave nothing to retry from.
    $archive = if (@($update.errors).Count -eq 0) { Remove-OverviewSprintWorkspace @archiveParameters }

    return [PSCustomObject]@{
      Ok                      = (@($update.errors).Count -eq 0)
      SprintNumber            = $sprintText
      RootWorkspacePath       = $rootWorkspacePath
      SourceWorkspacePath     = $sourceWorkspacePath
      ArchiveDirectoryPath    = $archiveDirectory
      ArchiveWorkspacePath    = $archiveWorkspacePath
      Update                  = $update
      Archive                 = $archive
    }
  }

  end {
    Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Debug -Message 'Function completed'
  }
}
