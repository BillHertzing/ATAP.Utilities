function Get-PkiOrganizationSetting {
  <#
  .SYNOPSIS
  Returns the organizations of the Pki.Organizations setting with their CA file stems resolved.
  .DESCRIPTION
  Each entry of Pki.Organizations carries Token, OrganizationName, RootCaName, RootGeneration,
  IssuingCaName, RootPassphraseSecretName and IssuingPassphraseSecretName. The file stems are
  RootCaFileStem / IssuingCaFileStem when present; otherwise they are derived:
  'root-' + RootGeneration ('R2' -> 'root-r2') and 'issuing-' + the last word of IssuingCaName
  ('ATAP Foundation Issuing CA R2-1' -> 'issuing-r2-1').
  .PARAMETER Organization
  Organization entries; defaults to the Pki.Organizations setting.
  .OUTPUTS
  System.Management.Automation.PSCustomObject, one per organization.
  #>
  [CmdletBinding()]
  [OutputType([PSCustomObject])]
  param(
    [object[]] $Organization
  )
  begin {
    $fn = 'Get-PkiOrganizationSetting'
    $mn = 'ATAP.Utilities.Security.PKI.PowerShell'
  }
  process {
    $entries = if ($PSBoundParameters.ContainsKey('Organization')) { @($Organization) } else { @(Resolve-PkiSetting -Member 'Organizations') }
    $entries = @($entries | Where-Object { $null -ne $_ })
    if ($entries.Count -eq 0) { throw 'No organizations: set the Pki.Organizations host setting.' }
    foreach ($entry in $entries) {
      $get = { param([string] $Name) if ($entry -is [System.Collections.IDictionary]) { $entry[$Name] } else { $entry.$Name } }
      $token = [string](& $get 'Token')
      if ($token -cnotmatch '^[a-z0-9]+(-[a-z0-9]+)*$') { throw "Pki.Organizations has an invalid Token '$token'." }
      $rootStem = [string](& $get 'RootCaFileStem')
      if ([string]::IsNullOrWhiteSpace($rootStem)) {
        $generation = [string](& $get 'RootGeneration')
        if ([string]::IsNullOrWhiteSpace($generation)) { throw "Pki.Organizations entry '$token' has neither RootCaFileStem nor RootGeneration." }
        $rootStem = 'root-' + $generation.ToLowerInvariant()
      }
      $issuingStem = [string](& $get 'IssuingCaFileStem')
      if ([string]::IsNullOrWhiteSpace($issuingStem)) {
        $issuingName = [string](& $get 'IssuingCaName')
        if ([string]::IsNullOrWhiteSpace($issuingName)) { throw "Pki.Organizations entry '$token' has neither IssuingCaFileStem nor IssuingCaName." }
        $issuingStem = 'issuing-' + ($issuingName.Trim() -split '\s+')[-1].ToLowerInvariant()
      }
      foreach ($stem in @($rootStem, $issuingStem)) {
        if ($stem -cnotmatch '^[a-z0-9]+(-[a-z0-9]+)*$') { throw "Pki.Organizations entry '$token' resolves to an invalid file stem '$stem'." }
      }
      [PSCustomObject]@{
        Token = $token
        OrganizationName = [string](& $get 'OrganizationName')
        RootCaFileStem = $rootStem
        IssuingCaFileStem = $issuingStem
        IssuingPassphraseSecretName = [string](& $get 'IssuingPassphraseSecretName')
      }
    }
  }
  end {}
}
