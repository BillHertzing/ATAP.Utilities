function Resolve-AceOutpostInterceptionEnvironment {
  <#
  .SYNOPSIS
    Resolves the AceOutpost environment a metered launcher should use: its proxy port and
    interception-root PEM.
  .DESCRIPTION
    Reads the environment name from -Environment or, when that is not supplied, from the
    ATAP_ACEOUTPOST_ENVIRONMENT variable (Process scope first, then User scope, because agent
    and taskbar shells often do not carry User-scope variables in their process block). There is
    no default: when no name is available the function throws, and the launcher refuses to start
    (Bill, 2026-11-28).

    The name is looked up in an administrator-protected map file, by default
    C:\ProgramData\ATAP\AceOutpost\Public\InterceptionEnvironments.json:

      {
        "schemaVersion": 1,
        "environments": {
          "Production": {
            "proxyPort": 50055,
            "rootPemPath": "C:\\ProgramData\\ATAP\\AceOutpost\\Public\\Production-Interception-Root-2026.pem",
            "rootCertificateSha256": "<64 hex, SHA-256 of the root's DER>"
          }
        }
      }

    The function fails closed when the map or the PEM is missing, is a reparse point, or can be
    written by an account other than SYSTEM, Administrators or TrustedInstaller; when the map
    has unknown fields; when the port is outside 50000-50099; or when the PEM does not hold
    exactly one currently valid, self-signed CA certificate whose DER SHA-256 equals the pin.
    Adding a tier or rotating a CA is an edit to the map file, not a module release.
  .PARAMETER Environment
    Environment name, following the tier service names: Production, QA, Integration, or a
    per-developer Dev<User> / Exp<User> (for example ExpWhertzing). Any casing; the map's spelling is
    returned. Overrides ATAP_ACEOUTPOST_ENVIRONMENT.
  .PARAMETER MapPath
    Path of the environment map file. The default is the protected Public folder copy.
  .OUTPUTS
    PSCustomObject with Environment, ProxyPort, RootPemPath, RootCertificateSha256,
    RootThumbprint, Source and MapPath.
  .EXAMPLE
    Resolve-AceOutpostInterceptionEnvironment

    Resolves the environment named by ATAP_ACEOUTPOST_ENVIRONMENT.
  .EXAMPLE
    Resolve-AceOutpostInterceptionEnvironment -Environment Production
  .NOTES
    Replaces the fixed C:\ProgramData\ATAP\AceOutpostService\state\AceOutpost-Interception-Root.pem
    path, which no current AceOutpost release writes (AIProxy 0.1.4 deployment, 2026-11-28).
  .LINK
    Start-AceOutpostMeteredHarness
  #>
  [CmdletBinding()]
  [OutputType([PSCustomObject])]
  param(
    [ValidatePattern('^(Production|QA|Integration|(Dev|Exp)[A-Za-z][A-Za-z0-9]{0,31})$')]
    [string]$Environment,

    [ValidateNotNullOrEmpty()]
    [string]$MapPath = 'C:\ProgramData\ATAP\AceOutpost\Public\InterceptionEnvironments.json'
  )

  begin {
    $fn = 'Resolve-AceOutpostInterceptionEnvironment'
    $mn = 'ATAP.Utilities.PowerShell'
    Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Debug -Message 'Function started'
    $selectorName = 'ATAP_ACEOUTPOST_ENVIRONMENT'
    # Environment names follow the AceOutpost tier service names (Bill, 2026-11-28): the shared tiers
    # Production, QA and Integration, and the per-developer tiers Dev<User> and Exp<User>.
    $namePattern = '^(Production|QA|Integration|(Dev|Exp)[A-Za-z][A-Za-z0-9]{0,31})$'
    $nameHint = 'Production, QA, Integration, Dev<User> or Exp<User> (for example ExpWhertzing)'
    # SYSTEM, Administrators, TrustedInstaller may write; nobody else.
    $trustedWriters = @('S-1-5-18', 'S-1-5-32-544', 'S-1-5-80-956008885-3418522649-1831038044-1853292631-2271478464')
    $writeRights = [System.Security.AccessControl.FileSystemRights]'WriteData, AppendData, WriteExtendedAttributes, WriteAttributes, Delete, ChangePermissions, TakeOwnership'

    function Assert-ProtectedFile([string]$Path, [string]$What) {
      if (-not [System.IO.Path]::IsPathFullyQualified($Path)) { throw "The AceOutpost $What path '$Path' is not an absolute path." }
      $item = Get-Item -LiteralPath $Path -Force -ErrorAction SilentlyContinue
      if ($null -eq $item -or $item.PSIsContainer) { throw "The AceOutpost $What was not found at '$Path'." }
      if ($item.Attributes -band [System.IO.FileAttributes]::ReparsePoint) { throw "The AceOutpost $What at '$Path' is a reparse point." }
      $acl = Get-Acl -LiteralPath $Path
      $owner = $acl.GetOwner([System.Security.Principal.SecurityIdentifier]).Value
      if ($owner -notin $trustedWriters) { throw "The AceOutpost $What at '$Path' is not owned by SYSTEM, Administrators or TrustedInstaller." }
      foreach ($rule in $acl.GetAccessRules($true, $true, [System.Security.Principal.SecurityIdentifier])) {
        if ($rule.AccessControlType -eq 'Allow' -and ($rule.FileSystemRights -band $writeRights) -and $rule.IdentityReference.Value -notin $trustedWriters) {
          throw "The AceOutpost $What at '$Path' can be changed by '$($rule.IdentityReference.Value)'."
        }
      }
    }
  }

  process {
    $source = 'Parameter'
    if (-not $PSBoundParameters.ContainsKey('Environment')) {
      $value = [System.Environment]::GetEnvironmentVariable($selectorName, 'Process')
      $source = 'Process'
      if ([string]::IsNullOrWhiteSpace($value)) {
        $value = [System.Environment]::GetEnvironmentVariable($selectorName, 'User')
        $source = 'User'
      }
      if ([string]::IsNullOrWhiteSpace($value)) {
        throw "No AceOutpost environment is selected. Set the User environment variable $selectorName to $nameHint and start the launcher again."
      }
      $value = $value.Trim()
      if ($value -notmatch $namePattern) {
        throw "$selectorName is '$value', which is not an AceOutpost environment name: $nameHint."
      }
      $Environment = $value
    }

    Assert-ProtectedFile -Path $MapPath -What 'environment map'
    $map = Get-Content -LiteralPath $MapPath -Raw -ErrorAction Stop | ConvertFrom-Json -AsHashtable -DateKind String
    if ($map -isnot [System.Collections.IDictionary] -or @($map.Keys | Where-Object { $_ -cnotin 'schemaVersion', 'environments' }).Count -or
        $map['schemaVersion'] -ne 1 -or $map['environments'] -isnot [System.Collections.IDictionary]) {
      throw "The AceOutpost environment map at '$MapPath' does not have the schemaVersion 1 layout."
    }
    $entryKey = @($map['environments'].Keys | Where-Object { $_ -ieq $Environment })
    if ($entryKey.Count -ne 1) {
      throw "The AceOutpost environment map at '$MapPath' has no entry for '$Environment'. That environment has no AceOutpost proxy configured on this host yet."
    }
    if ($entryKey[0] -notmatch $namePattern) { throw "The environment map at '$MapPath' has an invalid environment name '$($entryKey[0])'." }
    # The map's spelling is canonical.
    $Environment = $entryKey[0]
    $entry = $map['environments'][$entryKey[0]]
    if ($entry -isnot [System.Collections.IDictionary] -or
        @($entry.Keys | Where-Object { $_ -cnotin 'proxyPort', 'rootPemPath', 'rootCertificateSha256' }).Count -or $entry.Count -ne 3) {
      throw "The '$Environment' entry in '$MapPath' must have exactly proxyPort, rootPemPath and rootCertificateSha256."
    }
    $port = $entry['proxyPort']
    if ($port -isnot [long] -and $port -isnot [int] -or $port -lt 50000 -or $port -gt 50099) {
      throw "The '$Environment' proxyPort in '$MapPath' must be an integer from 50000 to 50099."
    }
    $pemPath = [string]$entry['rootPemPath']
    $pin = [string]$entry['rootCertificateSha256']
    if ($pin -notmatch '^[0-9A-Fa-f]{64}$') { throw "The '$Environment' rootCertificateSha256 in '$MapPath' is not a SHA-256 value." }
    Assert-ProtectedFile -Path $pemPath -What "interception root for $Environment"

    $certificate = $chain = $null
    try {
      $pem = Get-Content -LiteralPath $pemPath -Raw -ErrorAction Stop
      if (([regex]::Matches($pem, '-----BEGIN CERTIFICATE-----')).Count -ne 1) {
        throw "The interception root at '$pemPath' must hold exactly one certificate."
      }
      $certificate = [System.Security.Cryptography.X509Certificates.X509Certificate2]::CreateFromPem($pem)
      $sha256 = [Convert]::ToHexString([System.Security.Cryptography.SHA256]::HashData($certificate.RawData))
      if ($sha256 -ne $pin.ToUpperInvariant()) {
        throw "The interception root at '$pemPath' does not match the pinned SHA-256 for $Environment."
      }
      $constraints = $certificate.Extensions | Where-Object { $_.Oid.Value -eq '2.5.29.19' } | Select-Object -First 1
      if ($null -eq $constraints -or -not $constraints.CertificateAuthority) { throw "The interception root at '$pemPath' is not a certificate authority." }
      $chain = [System.Security.Cryptography.X509Certificates.X509Chain]::new()
      $chain.ChainPolicy.TrustMode = [System.Security.Cryptography.X509Certificates.X509ChainTrustMode]::CustomRootTrust
      $null = $chain.ChainPolicy.CustomTrustStore.Add($certificate)
      $chain.ChainPolicy.RevocationMode = [System.Security.Cryptography.X509Certificates.X509RevocationMode]::NoCheck
      $chain.ChainPolicy.DisableCertificateDownloads = $true
      if ($certificate.Subject -ne $certificate.Issuer -or -not $chain.Build($certificate)) {
        throw "The interception root at '$pemPath' is not a currently valid self-signed certificate."
      }
      $result = [pscustomobject]@{
        Environment           = $Environment
        ProxyPort             = [int]$port
        RootPemPath           = $pemPath
        RootCertificateSha256 = $sha256
        RootThumbprint        = $certificate.Thumbprint
        Source                = $source
        MapPath               = $MapPath
      }
    } finally {
      if ($null -ne $chain) { $chain.Dispose() }
      if ($null -ne $certificate) { $certificate.Dispose() }
    }
    Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Verbose -Message "AceOutpost environment '$Environment' ($source): port $($result.ProxyPort), root $($result.RootThumbprint)."
    $result
  }

  end {
    Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Debug -Message 'Function completed'
  }
}
