function New-PkiCaConfiguration {
  <#
  .SYNOPSIS
  Renders one CA's OpenSSL configuration (ca.cnf) from PkiCaTemplate.cnf and initializes the CA directory.
  .DESCRIPTION
  Each CA gets its own ca.cnf, so the CDP and AIA URLs placed in a certificate always belong to
  the CA that signs it. The function:

  1. Resolves the CA's CRL and certificate URLs with Get-PkiDistributionUrl.
  2. Keeps only the template's role block for -Role (Root keeps v3_root and the subordinate-CA
     profiles; Issuing keeps the end-entity profiles) and replaces every {Token}.
  3. Creates the CA directory state idempotently: index.txt, newcerts\, serial (random 64-bit
     start), crlnumber and an empty secrets\ folder for transient passphrase files.
  4. Reads the rendered file back and checks that every CDP and AIA line equals the
     Get-PkiDistributionUrl result byte for byte and that no token is left (test T-1).

  The function creates no key and no certificate.
  .PARAMETER Role
  Root or Issuing.
  .PARAMETER OrganizationToken
  URL token of the organization (consulting, foundation, hhertz).
  .PARAMETER CaFileStem
  File stem of this CA (root-r2, issuing-r2-1). It names this CA's own CRL and certificate URLs.
  .PARAMETER CaDirectory
  CA working directory. Created if missing.
  .PARAMETER CaCertificatePath
  This CA's certificate path (it may not exist yet, for example before a root ceremony).
  .PARAMETER CaPrivateKeyPath
  This CA's encrypted private key path (it may not exist yet).
  .PARAMETER CrlValidityDays
  nextUpdate of this CA's CRL. Defaults to the Pki.RootCrlValidityDays or Pki.IssuingCrlValidityDays setting.
  .PARAMETER IssuingCaExtendedKeyUsage
  Root role only: the EKU upper bound written into issuing CAs this root signs. Default:
  serverAuth, clientAuth, codeSigning and the CMS data-encryption OID.
  .PARAMETER InterceptionExcludedDnsName
  Root role only: DNS names excluded from interception CAs (D-6 option C), for example the
  ATAP host names, the CRL alias and '.lan'.
  .PARAMETER InterceptionExcludedIpRange
  Root role only: CIDR ranges excluded from interception CAs. Default: the IPv4 private and
  loopback ranges and the IPv6 unique-local, link-local and loopback ranges.
  .PARAMETER Alias
  Passed to Get-PkiDistributionUrl.
  .PARAMETER Port
  Passed to Get-PkiDistributionUrl.
  .PARAMETER OutputPath
  Rendered configuration path. Default: <CaDirectory>\ca.cnf.
  .PARAMETER TemplatePath
  Template path. Default: the module's CertificateRequestConfigurations\PkiCaTemplate.cnf.
  .PARAMETER Force
  Replaces an existing rendered configuration.
  .OUTPUTS
  System.Management.Automation.PSCustomObject
  .EXAMPLE
  New-PkiCaConfiguration -Role Issuing -OrganizationToken foundation -CaFileStem issuing-r2-1 -CaDirectory 'C:\ProgramData\ATAP\PKI\CA\foundation\issuing-r2-1' -CaCertificatePath 'C:\ProgramData\ATAP\PKI\CA\foundation\issuing-r2-1\issuing-r2-1.crt' -CaPrivateKeyPath 'C:\ProgramData\ATAP\PKI\CA\foundation\issuing-r2-1\private\issuing-r2-1.key.pem'
  .NOTES
  OpenSSL treats a backslash as an escape and '#' as a comment, so paths are written with forward
  slashes and paths containing '$', '#', '"' or a line break are refused.
  .LINK
  https://github.com/whertzing/ATAP.Utilities
  #>
  [CmdletBinding(SupportsShouldProcess = $true, ConfirmImpact = 'Medium')]
  [OutputType([PSCustomObject])]
  param(
    [Parameter(Mandatory)] [ValidateSet('Root', 'Issuing')] [string] $Role,
    [Parameter(Mandatory)] [ValidatePattern('(?-i)^[a-z0-9]+(-[a-z0-9]+)*$')] [string] $OrganizationToken,
    [Parameter(Mandatory)] [ValidatePattern('(?-i)^[a-z0-9]+(-[a-z0-9]+)*$')] [string] $CaFileStem,
    [Parameter(Mandatory)] [ValidateNotNullOrEmpty()] [string] $CaDirectory,
    [Parameter(Mandatory)] [ValidateNotNullOrEmpty()] [string] $CaCertificatePath,
    [Parameter(Mandatory)] [ValidateNotNullOrEmpty()] [string] $CaPrivateKeyPath,
    [ValidateRange(1, 3650)] [int] $CrlValidityDays,
    [ValidateNotNullOrEmpty()] [string[]] $IssuingCaExtendedKeyUsage = @('serverAuth', 'clientAuth', 'codeSigning', '1.3.6.1.4.1.311.80.1'),
    [ValidatePattern('^\.?[A-Za-z0-9]([A-Za-z0-9-]*[A-Za-z0-9])?(\.[A-Za-z0-9]([A-Za-z0-9-]*[A-Za-z0-9])?)*$')] [string[]] $InterceptionExcludedDnsName = @(),
    [ValidateNotNullOrEmpty()] [string[]] $InterceptionExcludedIpRange = @('10.0.0.0/8', '172.16.0.0/12', '192.168.0.0/16', '127.0.0.0/8', '169.254.0.0/16', 'fc00::/7', 'fe80::/10', '::1/128'),
    [string] $Alias,
    [int] $Port,
    [string] $OutputPath,
    [ValidateScript({ Test-Path -LiteralPath $_ -PathType Leaf })] [string] $TemplatePath,
    [switch] $Force
  )
  begin {
    $fn = 'New-PkiCaConfiguration'
    $mn = 'ATAP.Utilities.Security.PKI.PowerShell'
    Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Debug -Message 'Entering function.' -Tag 'Trace'

    if (-not $TemplatePath) {
      # The module base differs by layout: from source this file is in public\, so the base is its parent; in the
      # installed package the functions are merged into the .psm1, so $PSScriptRoot is the base itself. Prefer the
      # loaded module's ModuleBase, then try both layouts.
      $relative = 'CertificateRequestConfigurations\PkiCaTemplate.cnf'
      $bases = @($MyInvocation.MyCommand.Module.ModuleBase, $PSScriptRoot, (Split-Path -Parent $PSScriptRoot)) | Where-Object { $_ }
      # Resolve into a local first: assigning $null to the validated parameter would fail its ValidateScript.
      $found = $bases | ForEach-Object { Join-Path $_ $relative } | Where-Object { Test-Path -LiteralPath $_ -PathType Leaf } | Select-Object -First 1
      if (-not $found) { throw "PkiCaTemplate.cnf was not found under: $($bases -join '; '). Pass -TemplatePath." }
      $TemplatePath = $found
    }
    if (-not $OutputPath) { $OutputPath = Join-Path $CaDirectory 'ca.cnf' }

    $toConfigPath = {
      param([string] $Path, [string] $Name)
      if ($Path -match '[\$#"\r\n]') { throw "$Name contains a character OpenSSL configuration cannot hold safely ('`$', '#', '`"' or a line break): '$Path'." }
      [System.IO.Path]::GetFullPath($Path).Replace('\', '/')
    }
    $caDirectoryValue = & $toConfigPath $CaDirectory 'CaDirectory'
    $certificateValue = & $toConfigPath $CaCertificatePath 'CaCertificatePath'
    $privateKeyValue = & $toConfigPath $CaPrivateKeyPath 'CaPrivateKeyPath'

    if (-not $PSBoundParameters.ContainsKey('CrlValidityDays')) {
      $settingName = if ($Role -eq 'Root') { 'RootCrlValidityDays' } else { 'IssuingCrlValidityDays' }
      $configured = Resolve-PkiSetting -Member $settingName
      if ($null -eq $configured) { throw "No CRL validity: pass -CrlValidityDays or set the Pki.$settingName host setting." }
      $CrlValidityDays = [int]$configured
      if ($CrlValidityDays -lt 1 -or $CrlValidityDays -gt 3650) { throw "The Pki.$settingName setting '$configured' is outside 1-3650 days." }
    }

    $urlParameters = @{ OrganizationToken = $OrganizationToken; CaFileStem = $CaFileStem }
    if ($PSBoundParameters.ContainsKey('Alias')) { $urlParameters.Alias = $Alias }
    if ($PSBoundParameters.ContainsKey('Port')) { $urlParameters.Port = $Port }
    $urls = Get-PkiDistributionUrl @urlParameters

    foreach ($eku in $IssuingCaExtendedKeyUsage) {
      if ($eku -notmatch '^([a-zA-Z]+|\d+(\.\d+)+)$') { throw "Invalid extended key usage '$eku'." }
    }

    $excludedLines = [System.Collections.Generic.List[string]]::new()
    $dnsIndex = 0
    foreach ($name in $InterceptionExcludedDnsName) {
      $excludedLines.Add("excluded;DNS.$dnsIndex = $($name.ToLowerInvariant())")
      $dnsIndex++
    }
    $ipIndex = 0
    foreach ($range in $InterceptionExcludedIpRange) {
      $parts = $range.Split('/')
      $address = $null
      $prefix = 0
      if ($parts.Count -ne 2 -or -not [System.Net.IPAddress]::TryParse($parts[0], [ref]$address) -or -not [int]::TryParse($parts[1], [ref]$prefix)) {
        throw "Invalid CIDR range '$range'."
      }
      $bitCount = $address.GetAddressBytes().Length * 8
      if ($prefix -lt 0 -or $prefix -gt $bitCount) { throw "Invalid prefix length in '$range'." }
      $maskBytes = [byte[]]::new($bitCount / 8)
      for ($bit = 0; $bit -lt $prefix; $bit++) { $maskBytes[[math]::Floor($bit / 8)] = $maskBytes[[math]::Floor($bit / 8)] -bor (0x80 -shr ($bit % 8)) }
      $networkBytes = $address.GetAddressBytes()
      for ($i = 0; $i -lt $networkBytes.Length; $i++) { $networkBytes[$i] = $networkBytes[$i] -band $maskBytes[$i] }
      $network = [System.Net.IPAddress]::new($networkBytes)
      $mask = [System.Net.IPAddress]::new($maskBytes)
      $excludedLines.Add("excluded;IP.$ipIndex = $network/$mask")
      $ipIndex++
    }
    if ($Role -eq 'Root' -and $excludedLines.Count -eq 0) {
      throw 'A root configuration needs at least one interception excluded subtree (D-6 option C).'
    }
  }
  process {
    if ((Test-Path -LiteralPath $OutputPath -PathType Leaf) -and -not $Force) {
      throw "The CA configuration already exists: '$OutputPath'. Use -Force to replace it."
    }

    $template = [System.IO.File]::ReadAllText($TemplatePath).Replace("`r`n", "`n")
    # Drop the template's own comment lines first: they name the tokens, and a multi-line token
    # value substituted into a comment would leave its later lines as live configuration.
    $template = [regex]::Replace($template, '(?m)^#(?!BEGIN-ROLE:|END-ROLE:)[^\n]*\n', '')
    $header = "# Rendered by New-PkiCaConfiguration from PkiCaTemplate.cnf. Role: $Role. CA: $OrganizationToken/$CaFileStem.`n# Do not edit by hand; re-render instead.`n"
    $template = $header + $template
    $otherRole = if ($Role -eq 'Root') { 'Issuing' } else { 'Root' }
    $template = [regex]::Replace($template, "(?ms)^#BEGIN-ROLE:$otherRole\n.*?^#END-ROLE:$otherRole\n?", '')
    $template = [regex]::Replace($template, "(?m)^#(BEGIN|END)-ROLE:$Role\n", '')
    if ($template -match '(?m)^#(BEGIN|END)-ROLE:') { throw "The template '$TemplatePath' has unbalanced role markers." }

    $tokens = [ordered]@{
      '{CaDirectory}' = $caDirectoryValue
      '{CaCertificatePath}' = $certificateValue
      '{CaPrivateKeyPath}' = $privateKeyValue
      '{CrlValidityDays}' = [string]$CrlValidityDays
      '{CdpUrl}' = $urls.CrlUrl
      '{AiaUrl}' = $urls.CertificateUrl
      '{IssuingCaExtendedKeyUsage}' = ($IssuingCaExtendedKeyUsage -join ',')
      '{InterceptionExcludedSubtrees}' = ($excludedLines -join "`n")
    }
    foreach ($token in $tokens.Keys) { $template = $template.Replace($token, $tokens[$token]) }

    $leftOver = [regex]::Matches($template, '(?m)^[^#\n]*\{[A-Za-z]+\}')
    if ($leftOver.Count -gt 0) { throw "Unreplaced template token: '$($leftOver[0].Value.Trim())'." }

    if (-not $PSCmdlet.ShouldProcess($OutputPath, "Render the $Role CA configuration for $OrganizationToken/$CaFileStem and initialize '$CaDirectory'")) { return }

    foreach ($directory in @($CaDirectory, (Join-Path $CaDirectory 'newcerts'), (Join-Path $CaDirectory 'secrets'), (Split-Path -Parent ([System.IO.Path]::GetFullPath($OutputPath))))) {
      if (-not (Test-Path -LiteralPath $directory -PathType Container)) { $null = New-Item -ItemType Directory -Path $directory -Force }
    }
    $indexPath = Join-Path $CaDirectory 'index.txt'
    $serialPath = Join-Path $CaDirectory 'serial'
    $crlNumberPath = Join-Path $CaDirectory 'crlnumber'
    if (-not (Test-Path -LiteralPath $indexPath -PathType Leaf)) { [System.IO.File]::WriteAllText($indexPath, '') }
    if (-not (Test-Path -LiteralPath $serialPath -PathType Leaf)) {
      $serialBytes = [byte[]]::new(8)
      [System.Security.Cryptography.RandomNumberGenerator]::Fill($serialBytes)
      $serialBytes[0] = ($serialBytes[0] -band 0x3F) -bor 0x10
      [System.IO.File]::WriteAllText($serialPath, ([Convert]::ToHexString($serialBytes) + "`n"))
    }
    if (-not (Test-Path -LiteralPath $crlNumberPath -PathType Leaf)) { [System.IO.File]::WriteAllText($crlNumberPath, "1000`n") }

    [System.IO.File]::WriteAllText($OutputPath, $template, [System.Text.UTF8Encoding]::new($false))

    $rendered = [System.IO.File]::ReadAllText($OutputPath)
    $cdpLines = @([regex]::Matches($rendered, '(?m)^crlDistributionPoints = URI:(\S+)$') | ForEach-Object { $_.Groups[1].Value })
    $aiaLines = @([regex]::Matches($rendered, '(?m)^authorityInfoAccess = caIssuers;URI:(\S+)$') | ForEach-Object { $_.Groups[1].Value })
    if ($cdpLines.Count -eq 0 -or $aiaLines.Count -ne $cdpLines.Count) { throw "The rendered configuration '$OutputPath' has no matching CDP and AIA lines." }
    if (@($cdpLines | Where-Object { $_ -cne $urls.CrlUrl }).Count -gt 0 -or @($aiaLines | Where-Object { $_ -cne $urls.CertificateUrl }).Count -gt 0) {
      throw "The rendered configuration '$OutputPath' holds a CDP or AIA URL that differs from Get-PkiDistributionUrl."
    }

    Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Verbose -Message "Rendered $Role CA configuration '$OutputPath' with CDP '$($urls.CrlUrl)'." -Tag 'Configuration'
    [PSCustomObject]@{
      ConfigurationPath = (Get-Item -LiteralPath $OutputPath).FullName
      Role = $Role
      OrganizationToken = $OrganizationToken
      CaFileStem = $CaFileStem
      CaDirectory = [System.IO.Path]::GetFullPath($CaDirectory)
      CrlUrl = $urls.CrlUrl
      CertificateUrl = $urls.CertificateUrl
      CrlValidityDays = $CrlValidityDays
      ProfileCount = $cdpLines.Count
    }
  }
  end {
    Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Debug -Message 'Leaving function.' -Tag 'Trace'
  }
}
