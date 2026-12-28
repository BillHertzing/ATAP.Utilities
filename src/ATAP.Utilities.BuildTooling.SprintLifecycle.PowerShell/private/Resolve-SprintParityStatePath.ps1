function Resolve-SprintParityStatePath {
  <#
  .SYNOPSIS
    Private helper: returns the shared ParityState folder that holds PrimaryRole.json.
  .DESCRIPTION
    The primary-role marker is shared between hosts, so it stays in Dropbox. The folder is
    '<DropboxBasePath>\<user>\ATAP\ParityState'. It does not depend on the folder of the
    repositories, which can be outside Dropbox. The function stops when the Dropbox
    setting is missing or the account folder does not exist. Otherwise a wrong folder
    would look like a host without a marker.
  .OUTPUTS
    System.String
  .EXAMPLE
    $SharedStatePath = Resolve-SprintParityStatePath
  .NOTES
    AI assisted using Powershell.instructions.md as guidelines
  .LINK
    Sync-SprintBoundaryPrimaryRoleMarker
  #>
  [CmdletBinding()]
  [OutputType([string])]
  param()

  begin {
    $fn = 'Resolve-SprintParityStatePath'
    $mn = 'ATAP.Utilities.BuildTooling.SprintLifecycle.PowerShell'
  }

  process {
    $settingsVariable = Get-Variable -Name settings -Scope Global -ErrorAction SilentlyContinue
    $keysVariable = Get-Variable -Name configRootKeys -Scope Global -ErrorAction SilentlyContinue
    $settings = if ($null -ne $settingsVariable) { $settingsVariable.Value }
    $keys = if ($null -ne $keysVariable) { $keysVariable.Value }

    $dropboxBase = $null
    if ($settings -is [Collections.IDictionary] -and $keys -is [Collections.IDictionary]) {
      $settingName = $keys['DropboxBasePathConfigRootKey']
      if (-not [string]::IsNullOrWhiteSpace([string]$settingName)) { $dropboxBase = [string]$settings[$settingName] }
    }

    $message = $null
    if ([string]::IsNullOrWhiteSpace($dropboxBase)) {
      $message = 'The shared ParityState folder is unknown: the setting DropboxBasePathConfigRootKey is missing. ' +
      'Start PowerShell with its profile, or pass the folder as a parameter. No folder was guessed.'
    } else {
      $accountFolder = [IO.Path]::Combine($dropboxBase.Replace('/', '\'), $env:USERNAME)
      if (-not [IO.Directory]::Exists($accountFolder)) {
        $message = "The shared ParityState folder is unknown: the Dropbox folder '$accountFolder' does not exist. " +
        'Pass the folder as a parameter. No folder was guessed.'
      }
    }
    if ($null -ne $message) {
      Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Error -Message $message
      throw $message
    }
    return [IO.Path]::Combine($accountFolder, 'ATAP\ParityState')
  }
}
