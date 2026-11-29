function Get-SprintBuildMasterApplicationMap {
  <#
  .SYNOPSIS
    Returns the BuildMaster applications and path variables that follow a sprint.
  .DESCRIPTION
    The single declaration used by both sprint start and sprint end, so the two
    boundaries always cover the same applications and variables.

    RepositoryApplicationMap keys are repository folder names under the Git root
    (the names sprint start discovers), not BuildMaster application names. The Ace
    repository folder is 'Ace'; 'AceCommander' is one of its applications.

    PathVariables lists every application variable holding a worktree path, with
    the repository whose worktree it follows. That repository can differ from the
    one the application builds: Ace applications take their build tooling from
    ATAP.Utilities.

    Signing inputs (SignToolPath, AuthenticodeApprovalPath) are deliberately not
    listed; sprint boundaries never set them.
  .OUTPUTS
    PSCustomObject with RepositoryApplicationMap (hashtable) and PathVariables
    (objects with Application, Variable, Repository and RelativePath).
  .EXAMPLE
    Get-SprintBuildMasterApplicationMap
  #>
  [CmdletBinding()]
  [OutputType([PSCustomObject])]
  param()

  begin {
    $fn = 'Get-SprintBuildMasterApplicationMap'
    $mn = 'ATAP.Utilities.BuildTooling.SprintLifecycle.PowerShell'
    Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Debug -Message 'Function started'
  }

  process {
    $repositoryApplicationMap = @{
      'ATAP.Utilities' = @('ATAP.Utilities-CSharp', 'ATAP.Utilities-PowerShell', 'ATAPUtilitiesDatabase')
      'Ace'            = @('AceCommander', 'AceCommander-Build', 'AceCommander-ReleaseBundle', 'AceOutpost-ApplicationRelease', 'AceOutpost-Build')
    }

    $releaseRunner = [IO.Path]::Combine('src', 'ATAP.Utilities.BuildTooling.BuildMaster', 'Plans', 'Invoke-ApplicationReleaseStage.ps1')
    $declarations = @(
      @('ATAP.Utilities-CSharp', 'SourcePath', 'ATAP.Utilities', ''),
      @('ATAP.Utilities-CSharp', 'WorkingDirectory', 'ATAP.Utilities', ''),
      @('ATAP.Utilities-PowerShell', 'SourcePath', 'ATAP.Utilities', ''),
      @('ATAP.Utilities-PowerShell', 'WorkingDirectory', 'ATAP.Utilities', ''),
      @('ATAPUtilitiesDatabase', 'SourcePath', 'ATAP.Utilities', ''),
      @('AceCommander', 'SourcePath', 'Ace', ''),
      @('AceCommander-Build', 'SourcePath', 'Ace', ''),
      @('AceCommander-Build', 'BuildToolingSourcePath', 'ATAP.Utilities', ''),
      @('AceOutpost-Build', 'SourcePath', 'Ace', ''),
      @('AceOutpost-Build', 'BuildToolingSourcePath', 'ATAP.Utilities', ''),
      @('AceOutpost-ApplicationRelease', 'ApplicationReleaseWorkingDirectory', 'ATAP.Utilities', ''),
      @('AceOutpost-ApplicationRelease', 'ApplicationReleaseRunner', 'ATAP.Utilities', $releaseRunner)
    )

    [PSCustomObject]@{
      RepositoryApplicationMap = $repositoryApplicationMap
      PathVariables            = @(
        foreach ($declaration in $declarations) {
          [PSCustomObject]@{
            Application  = $declaration[0]
            Variable     = $declaration[1]
            Repository   = $declaration[2]
            RelativePath = $declaration[3]
          }
        }
      )
    }
  }

  end {
    Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Debug -Message 'Function completed'
  }
}
