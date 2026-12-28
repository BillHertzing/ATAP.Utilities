function Resolve-PkiSetting {
  <#
  .SYNOPSIS
  Reads one member of the Pki host-settings section, or returns $null when it is absent.
  .DESCRIPTION
  Builds the Get-PVal dotted path from the ConfigRootKeys names (PkiConfigRootKey plus the member's
  Pki*ConfigRootKey), falling back to the literal section name 'Pki' and the member name when
  $global:configRootKeys does not define them (an older ConfigRootKeys module). A caller that needs
  the value treats $null as "not configured" and fails closed; this helper never invents a default.
  .PARAMETER Member
  Member name without the Pki prefix and ConfigRootKey suffix, for example 'CrlAlias'.
  .OUTPUTS
  System.Object
  #>
  [CmdletBinding()]
  [OutputType([object])]
  param(
    [Parameter(Mandatory)] [ValidatePattern('^[A-Z][A-Za-z]+$')] [string] $Member
  )
  begin {
    $fn = 'Resolve-PkiSetting'
    $mn = 'ATAP.Utilities.Security.PKI.PowerShell'
  }
  process {
    $section = 'Pki'
    $leaf = $Member
    if ($global:configRootKeys -is [System.Collections.IDictionary]) {
      if ($global:configRootKeys.Contains('PkiConfigRootKey')) { $section = [string]$global:configRootKeys['PkiConfigRootKey'] }
      $memberKey = "Pki$($Member)ConfigRootKey"
      if ($global:configRootKeys.Contains($memberKey)) { $leaf = [string]$global:configRootKeys[$memberKey] }
    }
    $dottedPath = "$section.$leaf"
    if (-not (Get-Command -Name 'Get-PVal' -ErrorAction SilentlyContinue)) {
      Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Debug -Message "Get-PVal is unavailable; '$dottedPath' treated as not configured." -Tag 'Settings'
      return $null
    }
    if ($null -eq $global:settings) {
      Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Debug -Message "`$global:settings is not loaded; '$dottedPath' treated as not configured." -Tag 'Settings'
      return $null
    }
    # Get-PVal needs -ParameterName and -originalPSBoundParameters, and walks plain hashtables and
    # PSCustomObjects only (not ordered dictionaries); the Pki section is a plain hashtable.
    $value = Get-PVal -ParameterName "Pki$Member" -originalPSBoundParameters @{} -dottedPath $dottedPath -Settings $global:settings -AllowMissing
    Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Debug -Message "Resolved '$dottedPath' (present: $($null -ne $value))." -Tag 'Settings'
    $value
  }
  end {}
}
