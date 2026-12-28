function Resolve-SprintGitRoot {
  <#
  .SYNOPSIS
    Private helper: returns the folder that holds the stable repositories and sprint worktrees.
  .DESCRIPTION
    Reads the value for this host: the process environment variable GitRoot, then the
    settings GitRoot and GitHubRoot. When none has a value, the function stops. It never
    guesses a folder, because a guessed folder can be an old copy of the repositories.
  .OUTPUTS
    System.String
  .EXAMPLE
    if (-not $PSBoundParameters.ContainsKey('GitRoot')) { $GitRoot = Resolve-SprintGitRoot }
  .NOTES
    Call it in a begin block, not in a parameter default: a parameter default runs before
    the begin block can load this file when a function is dot-sourced from source.
    AI assisted using Powershell.instructions.md as guidelines
  .LINK
    Resolve-SprintParityStatePath
  #>
  [CmdletBinding()]
  [OutputType([string])]
  param()

  begin {
    $fn = 'Resolve-SprintGitRoot'
    $mn = 'ATAP.Utilities.BuildTooling.SprintLifecycle.PowerShell'
  }

  process {
    $settingsVariable = Get-Variable -Name settings -Scope Global -ErrorAction SilentlyContinue
    $settings = if ($null -ne $settingsVariable) { $settingsVariable.Value }

    $candidates = @([Environment]::GetEnvironmentVariable('GitRoot', 'Process'))
    if ($settings -is [Collections.IDictionary]) { $candidates += @($settings['GitRoot'], $settings['GitHubRoot']) }

    $value = $candidates | Where-Object { -not [string]::IsNullOrWhiteSpace([string]$_) } | Select-Object -First 1
    if ($null -eq $value) {
      $message = 'The folder of the repositories is unknown: the settings GitRoot and GitHubRoot are missing. ' +
      'Start PowerShell with its profile, or pass the folder as a parameter. No folder was guessed.'
      Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Error -Message $message
      throw $message
    }
    return ([string]$value).Replace('/', '\')
  }
}
