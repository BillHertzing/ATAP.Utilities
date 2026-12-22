function Resolve-SessionPlanningRoot {
  <#
  .SYNOPSIS
    Find the _Planning folder for a planning session.
  .DESCRIPTION
    Calls Resolve-PlanningWorktreeRoot, as Add-ScopeCreepIdea and Update-ScopeCreepIdea do. The
    folder that holds the repositories is the nearest folder above the current location, or above
    ScriptRoot, that contains a _Planning folder or an overview workspace file, so an installed
    module finds it too. Waits for the scope-creep lock, because the search passes over a folder
    whose inbox is being saved. Throws when no folder is found.
  .OUTPUTS
    The object that Resolve-PlanningWorktreeRoot returns.
  #>
  [CmdletBinding()]
  [OutputType([pscustomobject])]
  param(
    [string]$PlanningRoot,

    [string]$ScriptRoot
  )

  process {
    $contextPaths = @((Get-Location -PSProvider FileSystem).ProviderPath, $ScriptRoot | Where-Object { $_ })
    $reposParent = ''
    foreach ($path in $contextPaths) {
      for ($folder = $path; $folder -and -not $reposParent; $folder = Split-Path -Path $folder -Parent) {
        if ((Test-Path -LiteralPath (Join-Path $folder '_Planning') -PathType Container) -or
          (Get-ChildItem -LiteralPath $folder -Filter 'Overview*.code-workspace' -File -ErrorAction SilentlyContinue)) {
          $reposParent = $folder
        }
      }
    }

    $lock = Enter-ScopeCreepLock
    try {
      return Resolve-PlanningWorktreeRoot -PlanningRoot $PlanningRoot -ContextPath $contextPaths -ReposParent $reposParent
    } finally {
      $lock.ReleaseMutex()
      $lock.Dispose()
    }
  }
}
