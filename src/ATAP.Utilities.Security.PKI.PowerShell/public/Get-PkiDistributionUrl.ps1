function Get-PkiDistributionUrl {
  <#
  .SYNOPSIS
  Returns the CRL (CDP) and certificate (AIA caIssuers) URLs of one CA.
  .DESCRIPTION
  This is the single function that turns settings into distribution URLs. The CA configuration
  renderer, the publisher, the CRL server tests and the health check all call it, so the URL that
  is compiled into a certificate and the URL that is served cannot drift apart (test T-1).

  The URLs are plain HTTP on a stable alias, for example
  http://atap-pki/pki/foundation/issuing-r2-1.crl. Port 80 is omitted from the URL. HTTP is
  deliberate: an HTTPS CDP would make chain validation depend on the CRL server's own
  certificate. A CRL is signed, so it needs no transport confidentiality.

  Alias and Port default to the Pki.CrlAlias and Pki.CrlServerPort host settings. Both are
  compiled into every certificate a CA issues, so the function fails closed when neither a
  parameter nor a setting supplies them.
  .PARAMETER OrganizationToken
  URL token of the organization: lowercase letters, digits and inner hyphens (consulting,
  foundation, hhertz).
  .PARAMETER CaFileStem
  File stem of the CA, for example root-r2, issuing-r2-1 or interception-r2-utat022.
  .PARAMETER Alias
  Host name placed in the URLs. Defaults to the Pki.CrlAlias setting.
  .PARAMETER Port
  CRL server port. Defaults to the Pki.CrlServerPort setting. 80 is omitted from the URLs.
  .OUTPUTS
  System.Management.Automation.PSCustomObject with CrlUrl, CertificateUrl, CrlRelativePath,
  CertificateRelativePath, Alias and Port.
  .EXAMPLE
  Get-PkiDistributionUrl -OrganizationToken foundation -CaFileStem issuing-r2-1 -Alias atap-pki -Port 80
  .NOTES
  The relative paths use forward slashes and start with pki/, matching the CRL server's URL
  layout under its publication folder.
  .LINK
  https://github.com/whertzing/ATAP.Utilities
  #>
  [CmdletBinding()]
  [OutputType([PSCustomObject])]
  param(
    [Parameter(Mandatory, ValueFromPipelineByPropertyName)]
    [ValidatePattern('(?-i)^[a-z0-9]+(-[a-z0-9]+)*$')]
    [string] $OrganizationToken,

    [Parameter(Mandatory, ValueFromPipelineByPropertyName)]
    [ValidatePattern('(?-i)^[a-z0-9]+(-[a-z0-9]+)*$')]
    [string] $CaFileStem,

    [ValidatePattern('^[A-Za-z0-9]([A-Za-z0-9-]{0,61}[A-Za-z0-9])?(\.[A-Za-z0-9]([A-Za-z0-9-]{0,61}[A-Za-z0-9])?)*$')]
    [string] $Alias,

    [ValidateRange(1, 65535)]
    [int] $Port
  )
  begin {
    $fn = 'Get-PkiDistributionUrl'
    $mn = 'ATAP.Utilities.Security.PKI.PowerShell'
    Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Debug -Message 'Entering function.' -Tag 'Trace'

    # Resolved values go into new variables: assigning to a validated parameter re-runs its
    # validation, which would turn a missing setting into an unhelpful validation error.
    $resolvedAlias = $Alias
    if (-not $PSBoundParameters.ContainsKey('Alias')) {
      $resolvedAlias = [string](Resolve-PkiSetting -Member 'CrlAlias')
      if ([string]::IsNullOrWhiteSpace($resolvedAlias)) {
        throw 'No CRL alias: pass -Alias or set the Pki.CrlAlias host setting. The alias is compiled into every certificate, so no default is assumed.'
      }
      if ($resolvedAlias -notmatch '^[A-Za-z0-9]([A-Za-z0-9-]{0,61}[A-Za-z0-9])?(\.[A-Za-z0-9]([A-Za-z0-9-]{0,61}[A-Za-z0-9])?)*$') {
        throw "The Pki.CrlAlias setting '$resolvedAlias' is not a valid host name."
      }
    }
    $resolvedPort = $Port
    if (-not $PSBoundParameters.ContainsKey('Port')) {
      $configuredPort = Resolve-PkiSetting -Member 'CrlServerPort'
      if ($null -eq $configuredPort) {
        throw 'No CRL server port: pass -Port or set the Pki.CrlServerPort host setting. The port is compiled into every certificate, so no default is assumed.'
      }
      $resolvedPort = 0
      if (-not [int]::TryParse([string]$configuredPort, [ref]$resolvedPort) -or $resolvedPort -lt 1 -or $resolvedPort -gt 65535) {
        throw "The Pki.CrlServerPort setting '$configuredPort' is not a valid port."
      }
    }
    $resolvedAlias = $resolvedAlias.ToLowerInvariant()
    $authority = if ($resolvedPort -eq 80) { $resolvedAlias } else { "$($resolvedAlias):$resolvedPort" }
  }
  process {
    $crlRelative = "pki/$OrganizationToken/$CaFileStem.crl"
    $certificateRelative = "pki/$OrganizationToken/$CaFileStem.crt"
    [PSCustomObject]@{
      OrganizationToken = $OrganizationToken
      CaFileStem = $CaFileStem
      Alias = $resolvedAlias
      Port = $resolvedPort
      CrlUrl = "http://$authority/$crlRelative"
      CertificateUrl = "http://$authority/$certificateRelative"
      CrlRelativePath = $crlRelative
      CertificateRelativePath = $certificateRelative
    }
  }
  end {
    Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Debug -Message 'Leaving function.' -Tag 'Trace'
  }
}
