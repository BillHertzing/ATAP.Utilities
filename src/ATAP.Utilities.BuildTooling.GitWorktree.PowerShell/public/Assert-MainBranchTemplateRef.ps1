function Assert-MainBranchTemplateRef {
  <#
  .SYNOPSIS
    Validates that all workspace files point to SharedVSCode "main".
  .DESCRIPTION
    Reads each workspace file and checks three settings:
      atap.sharedVSCode.templateRef equals "main"
      atap.sharedVSCode.profile equals "default"
      atap.sharedVSCode.repoRoot is set and is not a sprint or issue worktree path
    If any setting is wrong or missing, throws an error listing every offending
    file and setting. Intended for CI/CD gates on PRs targeting downstream main.
  .PARAMETER WorkspaceFiles
    One or more paths to .code-workspace files to validate.
  .EXAMPLE
    Assert-MainBranchTemplateRef -WorkspaceFiles @('.\Planning.code-workspace')
  .NOTES
    Exit code is non-zero (via throw) if validation fails, making this
    suitable for pipeline steps.
  #>
  [CmdletBinding(SupportsShouldProcess, ConfirmImpact = 'High')]
  [OutputType([PSCustomObject])]
  param(
    [Parameter(Mandatory)]
    [ValidateNotNullOrEmpty()]
    [string[]]$WorkspaceFiles
  )

  $resolvedWorkspaceFiles = Resolve-WorkspaceFiles -WorkspaceFiles $WorkspaceFiles
  $violations = [System.Collections.Generic.List[string]]::new()

  foreach ($workspaceFile in $resolvedWorkspaceFiles) {
    $json = Get-WorkspaceJson -WorkspaceFile $workspaceFile

    foreach ($check in @(
        @{ Name = 'templateRef'; Expected = 'main' }
        @{ Name = 'profile'; Expected = 'default' }
        @{ Name = 'repoRoot'; Expected = $null }
      )) {
      $value = if ($json.settings) { $json.settings."atap.sharedVSCode.$($check.Name)" } else { $null }
      if ([string]::IsNullOrWhiteSpace($value)) {
        $violations.Add("$workspaceFile - $($check.Name) is missing or empty")
      }
      elseif ($check.Expected -and $value -ne $check.Expected) {
        $violations.Add("$workspaceFile - $($check.Name) is '$value' (expected '$($check.Expected)')")
      }
      elseif (-not $check.Expected -and $value -match '(?i)-wt-\d+(-|\\|/|$)') {
        # The stable location depends on the host, so reject worktree paths instead of naming one path.
        $violations.Add("$workspaceFile - $($check.Name) is '$value' (expected the stable SharedVSCode path)")
      }
    }
  }

  if ($violations.Count -gt 0) {
    $message = "Merge-gate violation: the following workspace files do not point to SharedVSCode 'main':`n"
    $message += ($violations | ForEach-Object { "  - $_" }) -join "`n"
    if (-not $WhatIfPreference) {
      throw $message
    }
    [void]$PSCmdlet.ShouldProcess(($resolvedWorkspaceFiles -join ', '), "Throw SharedVSCode settings merge-gate violation for $($violations.Count) workspace file(s)")

    return [PSCustomObject]@{
      Ok         = $false
      WhatIf     = $true
      WouldThrow = $true
      Violations = $violations.ToArray()
      Message    = $message
    }
  }

  return [PSCustomObject]@{
    Ok         = $true
    WhatIf     = [bool]$WhatIfPreference
    WouldThrow = $false
    Violations = @()
    Message    = "All workspace files point to SharedVSCode 'main'."
  }
}
