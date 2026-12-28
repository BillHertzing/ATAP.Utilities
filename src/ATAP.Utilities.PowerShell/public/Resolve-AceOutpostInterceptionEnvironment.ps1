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
    has unknown fields; when the port is outside 50000-50099; or when the PEM trust bundle is
    not valid.

    The PEM at rootPemPath is a trust bundle. Its first certificate is the self-signed root whose DER
    SHA-256 equals the pin. It may be followed by CA certificates issued under that root, such as an
    interception CA that the proxy does not send in its TLS handshake. Every certificate must be a
    currently valid CA that chains to the pinned root; no other self-signed certificate, leaf, repeated
    certificate or non-certificate PEM block is accepted.
    Adding a tier or rotating a CA is an edit to the map file, not a module release.
  .PARAMETER Environment
    Environment name, following the tier service names: Production, QA, Integration, or a
    per-developer Dev<User> / Exp<User> (for example ExpWhertzing). Any casing; the map's spelling is
    returned. Overrides ATAP_ACEOUTPOST_ENVIRONMENT.
  .PARAMETER MapPath
    Path of the environment map file. The default is the protected Public folder copy.
  .OUTPUTS
    PSCustomObject with Environment, ProxyPort, RootPemPath, RootCertificateSha256,
    RootThumbprint, IntermediateCertificateSha256, Source, MapPath, EnvironmentMapSha256
    and RootPemSha256. Both digests describe the exact bytes read and validated.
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
    $canonicalPorts = @{ Production = 50055; Experimental = 50056; Development = 50057; Integration = 50058; QA = 50059 }

    function Read-ProtectedText([string]$Path) {
      $bytes = [System.IO.File]::ReadAllBytes($Path)
      $stream = [System.IO.MemoryStream]::new($bytes)
      $reader = [System.IO.StreamReader]::new($stream)
      try {
        [pscustomobject]@{
          Text = $reader.ReadToEnd()
          Sha256 = [Convert]::ToHexString([System.Security.Cryptography.SHA256]::HashData($bytes))
        }
      } finally {
        $reader.Dispose()
        $stream.Dispose()
      }
    }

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
    $mapDocument = Read-ProtectedText $MapPath
    $map = $mapDocument.Text | ConvertFrom-Json -AsHashtable -DateKind String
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
    if ($canonicalPorts.ContainsKey($Environment) -and $port -ne $canonicalPorts[$Environment]) {
      throw "The '$Environment' proxy port must be $($canonicalPorts[$Environment]), not $port."
    }
    $pemPath = [string]$entry['rootPemPath']
    $pin = [string]$entry['rootCertificateSha256']
    if ($pin -notmatch '^[0-9A-Fa-f]{64}$') { throw "The '$Environment' rootCertificateSha256 in '$MapPath' is not a SHA-256 value." }
    Assert-ProtectedFile -Path $pemPath -What "interception root for $Environment"

    $certificates = $chain = $null
    try {
      $pemDocument = Read-ProtectedText $pemPath
      $pem = $pemDocument.Text
      $labels = @([regex]::Matches($pem, '-----BEGIN ([^-\r\n]*)-----') | ForEach-Object { $_.Groups[1].Value })
      if (@($labels | Where-Object { $_ -cne 'CERTIFICATE' }).Count) { throw "The interception trust bundle at '$pemPath' must hold only certificates." }
      $certificates = [System.Security.Cryptography.X509Certificates.X509Certificate2Collection]::new()
      $certificates.ImportFromPem($pem)
      if ($certificates.Count -lt 1 -or $certificates.Count -ne $labels.Count) { throw "The interception trust bundle at '$pemPath' does not hold readable certificates." }
      # The pinned root is first: consumers that read one certificate from the file get the root.
      $root = $certificates[0]
      $hashes = @($certificates | ForEach-Object { [Convert]::ToHexString([System.Security.Cryptography.SHA256]::HashData($_.RawData)) })
      $sha256 = $hashes[0]
      if ($sha256 -ne $pin.ToUpperInvariant()) {
        throw "The first certificate in '$pemPath' does not match the pinned SHA-256 for $Environment."
      }
      if (@($hashes | Sort-Object -Unique).Count -ne $hashes.Count) { throw "The interception trust bundle at '$pemPath' repeats a certificate." }
      foreach ($certificate in $certificates) {
        $constraints = $certificate.Extensions | Where-Object { $_.Oid.Value -eq '2.5.29.19' } | Select-Object -First 1
        if ($null -eq $constraints -or -not $constraints.CertificateAuthority) { throw "The interception trust bundle at '$pemPath' holds '$($certificate.Subject)', which is not a certificate authority." }
      }
      # Every certificate in the file becomes trust material for the client, so only the pinned root may be
      # self-signed and everything else must chain to it.
      if ($root.Subject -ne $root.Issuer -or @($certificates | Where-Object { $_.Subject -eq $_.Issuer }).Count -ne 1) {
        throw "The interception trust bundle at '$pemPath' must hold only one self-signed certificate, the pinned root."
      }
      foreach ($certificate in $certificates) {
        $chain = [System.Security.Cryptography.X509Certificates.X509Chain]::new()
        $chain.ChainPolicy.TrustMode = [System.Security.Cryptography.X509Certificates.X509ChainTrustMode]::CustomRootTrust
        $null = $chain.ChainPolicy.CustomTrustStore.Add($root)
        $chain.ChainPolicy.ExtraStore.AddRange($certificates)
        $chain.ChainPolicy.RevocationMode = [System.Security.Cryptography.X509Certificates.X509RevocationMode]::NoCheck
        $chain.ChainPolicy.DisableCertificateDownloads = $true
        if (-not $chain.Build($certificate) -or
            [Convert]::ToHexString([System.Security.Cryptography.SHA256]::HashData($chain.ChainElements[$chain.ChainElements.Count - 1].Certificate.RawData)) -ne $sha256) {
          throw "The certificate '$($certificate.Subject)' in '$pemPath' is not currently valid or does not chain to the pinned root."
        }
        $chain.Dispose()
        $chain = $null
      }
      $result = [pscustomobject]@{
        Environment                   = $Environment
        ProxyPort                     = [int]$port
        RootPemPath                   = $pemPath
        RootCertificateSha256         = $sha256
        RootThumbprint                = $root.Thumbprint
        IntermediateCertificateSha256 = [string[]]@($hashes | Select-Object -Skip 1)
        Source                        = $source
        MapPath                       = $MapPath
        EnvironmentMapSha256          = $mapDocument.Sha256
        RootPemSha256                 = $pemDocument.Sha256
      }
    } finally {
      if ($null -ne $chain) { $chain.Dispose() }
      if ($null -ne $certificates) { foreach ($certificate in $certificates) { $certificate.Dispose() } }
    }
    Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Verbose -Message "AceOutpost environment '$Environment' ($source): port $($result.ProxyPort), root $($result.RootThumbprint)."
    $result
  }

  end {
    Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Debug -Message 'Function completed'
  }
}
