function Get-PkiCaConfigurationInfo {
  <#
  .SYNOPSIS
  Reads the identity and file locations of a CA from a ca.cnf rendered by New-PkiCaConfiguration.
  .DESCRIPTION
  Parses the rendered header (role, organization token, CA file stem) and the CA_default values
  (dir, certificate, private_key, default_crl_days). Refuses a configuration that was not rendered
  by New-PkiCaConfiguration, so revocation and CRL commands never act on a hand-made file.
  .PARAMETER ConfigurationPath
  Rendered ca.cnf.
  .OUTPUTS
  System.Management.Automation.PSCustomObject
  #>
  [CmdletBinding()]
  [OutputType([PSCustomObject])]
  param(
    [Parameter(Mandatory)] [ValidateScript({ Test-Path -LiteralPath $_ -PathType Leaf })] [string] $ConfigurationPath
  )
  begin {
    $fn = 'Get-PkiCaConfigurationInfo'
    $mn = 'ATAP.Utilities.Security.PKI.PowerShell'
  }
  process {
    $text = [System.IO.File]::ReadAllText($ConfigurationPath)
    $header = [regex]::Match($text, '(?m)^# Rendered by New-PkiCaConfiguration from PkiCaTemplate\.cnf\. Role: (Root|Issuing)\. CA: ([a-z0-9-]+)/([a-z0-9-]+)\.$')
    if (-not $header.Success) {
      throw "The configuration '$ConfigurationPath' was not rendered by New-PkiCaConfiguration."
    }
    $value = {
      param([string] $Name)
      $match = [regex]::Match($text, "(?m)^$Name = (.+)$")
      if (-not $match.Success) { throw "The configuration '$ConfigurationPath' has no '$Name' value." }
      $match.Groups[1].Value.Trim()
    }
    $directory = [System.IO.Path]::GetFullPath((& $value 'dir'))
    [PSCustomObject]@{
      ConfigurationPath = [System.IO.Path]::GetFullPath($ConfigurationPath)
      Role = $header.Groups[1].Value
      OrganizationToken = $header.Groups[2].Value
      CaFileStem = $header.Groups[3].Value
      CaDirectory = $directory
      DatabasePath = Join-Path $directory 'index.txt'
      NewCertificatesPath = Join-Path $directory 'newcerts'
      SecretsPath = Join-Path $directory 'secrets'
      CrlDirectory = Join-Path $directory 'crl'
      CaCertificatePath = [System.IO.Path]::GetFullPath((& $value 'certificate'))
      CaPrivateKeyPath = [System.IO.Path]::GetFullPath((& $value 'private_key'))
      CrlValidityDays = [int](& $value 'default_crl_days')
    }
  }
  end {}
}
