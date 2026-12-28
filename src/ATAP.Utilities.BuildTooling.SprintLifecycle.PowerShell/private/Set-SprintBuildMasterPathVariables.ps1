function Set-SprintBuildMasterPathVariables {
  <#
  .SYNOPSIS
    Points BuildMaster path variables at the supplied repository worktrees.
  .DESCRIPTION
    Applies Get-SprintBuildMasterApplicationMap.PathVariables through
    Set-BuildMasterApplicationVariables. Only variables whose repository appears
    in -RepositoryRoots are written, so a repository outside the sprint keeps its
    current value. A path that does not exist is reported and never written.
  .PARAMETER RepositoryRoots
    Hashtable mapping a repository folder name to the worktree root to use:
    sprint worktrees at sprint start, stable worktrees at sprint end.
  .PARAMETER BuildMasterBaseUrl
    Optional BuildMaster base URL passed to Set-BuildMasterApplicationVariables.
  .OUTPUTS
    PSCustomObject with variablesSet, variablesUnchanged and errors arrays.
  .EXAMPLE
    Set-SprintBuildMasterPathVariables -RepositoryRoots @{ 'Ace' = $aceWorktree } -WhatIf
  #>
  [CmdletBinding(SupportsShouldProcess, ConfirmImpact = 'Medium')]
  [OutputType([PSCustomObject])]
  param(
    [Parameter(Mandatory)]
    [hashtable]$RepositoryRoots,

    [Parameter()]
    [string]$BuildMasterBaseUrl
  )

  begin {
    $fn = 'Set-SprintBuildMasterPathVariables'
    $mn = 'ATAP.Utilities.BuildTooling.SprintLifecycle.PowerShell'
    Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Debug -Message 'Function started'
    if (-not (Get-Command -Name 'Get-SprintBuildMasterApplicationMap' -ErrorAction SilentlyContinue)) {
      . (Join-Path $PSScriptRoot 'Get-SprintBuildMasterApplicationMap.ps1')
    }
  }

  process {
    $variablesSet = [System.Collections.Generic.List[string]]::new()
    $variablesUnchanged = [System.Collections.Generic.List[string]]::new()
    $errors = [System.Collections.Generic.List[string]]::new()
    $variablesByApplication = [ordered]@{}

    foreach ($spec in (Get-SprintBuildMasterApplicationMap).PathVariables) {
      if (-not $RepositoryRoots.ContainsKey($spec.Repository)) { continue }
      $root = [string]$RepositoryRoots[$spec.Repository]
      $value = if ($spec.RelativePath) { Join-Path $root $spec.RelativePath } else { $root }

      # A preview may name a worktree that has not been created yet.
      if (-not $WhatIfPreference -and -not (Test-Path -LiteralPath $value)) {
        $message = "$($spec.Application)/$($spec.Variable) not set: path does not exist: $value"
        Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Error -Message $message
        $errors.Add($message)
        continue
      }
      if (-not $variablesByApplication.Contains($spec.Application)) {
        $variablesByApplication[$spec.Application] = @{}
      }
      $variablesByApplication[$spec.Application][$spec.Variable] = $value
    }

    foreach ($application in $variablesByApplication.Keys) {
      $variables = $variablesByApplication[$application]
      $description = "Set BuildMaster path variables $(@($variables.Keys | Sort-Object) -join ', ')"
      if (-not $PSCmdlet.ShouldProcess($application, $description)) { continue }
      try {
        $parameters = @{ ApplicationName = $application; Variables = $variables; Confirm = $false }
        if (-not [string]::IsNullOrWhiteSpace($BuildMasterBaseUrl)) {
          $parameters.BuildMasterBaseUrl = $BuildMasterBaseUrl
        }
        $result = Set-BuildMasterApplicationVariables @parameters
        if ($null -eq $result) { throw 'Set-BuildMasterApplicationVariables returned no result.' }
        foreach ($name in @($result.Changed)) { if ($name) { $variablesSet.Add($name) } }
        foreach ($name in @($result.Unchanged)) { if ($name) { $variablesUnchanged.Add($name) } }
        foreach ($failure in @($result.Errors)) { if ($failure) { $errors.Add($failure) } }
      } catch {
        $message = "Failed to set BuildMaster path variables for '$application'. Exception: $($_.Exception.Message)"
        Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Error -Message $message
        $errors.Add($message)
      }
    }

    [PSCustomObject]@{
      variablesSet       = $variablesSet.ToArray()
      variablesUnchanged = $variablesUnchanged.ToArray()
      errors             = $errors.ToArray()
    }
  }

  end {
    Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Debug -Message 'Function completed'
  }
}
