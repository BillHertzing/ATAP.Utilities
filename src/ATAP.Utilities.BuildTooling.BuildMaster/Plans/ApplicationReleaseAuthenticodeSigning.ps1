Set-StrictMode -Version Latest

# Application-release Authenticode approval boundary (Task 15.196.q / SC-0443, unit q.1).
#
# This file is the ONLY place that says which application binaries the BuildMaster service
# identity may sign, which signer leaf is admitted on which host, and which publish/bundle
# entry points produce the bytes. It is modelled on CSharpPackageAuthenticodeSigning.ps1:
# dot-sourced by the stage runner (Invoke-ApplicationBuildMasterStage.ps1, unit q.2), pure
# functions, no side effects, no secrets. Every lookup fails closed: an unknown product, an
# unknown host, or a thumbprint not admitted for that host is a throw, never a fallback.
#
# Row grammar (pipe-separated, in order):
#   ProductId | ProductRecordPath | PublishEntryPoint | BundleEntryPoint | InstallerRelativePath
#   | ArtifactKind | SignedFileNames (semicolon-separated exact names under the publish root: a leaf name, or
#     one folder and a leaf joined by '/', such as tray/AceOutpostTray.exe; never rooted, '..', or a backslash)
#
# SignedFileNames describe the current exact ATAP-owned signing contracts. Ace Outpost releases
# before 0.1.19 retain the historical six files without AceOutpost.Database.Sqlite.dll, and releases before 0.1.28
# retain those seven without Core's registration and licensing assemblies (AceOutpost.Enrolment.Client.dll,
# AceOutpost.Core.Registration.dll, AceOutpost.Core.Licensing.dll), which ship from c4548dc onward. Releases from
# 0.1.37 also carry the tray under tray/ (framework-dependent publish: its app host, its assembly and its own copy of
# the local console contracts), so 15 owned files; earlier releases keep no tray/ files.
# TC-2 (reviewer 05r addendum 3): the Installer admits the repeated contracts name only when both copies are
# byte-identical (TB-3b), and two separate signatures never are (each carries its own RFC 3161 token). So the
# tray copy is never signed: the root copy is signed once and its signed bytes are copied over the tray copy,
# after both unsigned copies are shown identical. 15 signed paths, 14 signing operations, 1 verified copy.
# Third-party assemblies in the publish root are never signed by us and are deliberately absent.
# AceCommander's product record declares only AceCommander.dll and AceCommander.Client.dll; the
# four additional owned assemblies were signed in COMMANDER02 and are kept here so that the
# boundary describes what ships, not what the record under-declares. Tests assert the record's
# declared assemblies are a subset of this list.

function Get-ApplicationReleaseAuthenticodeContractRows {
  [CmdletBinding()]
  [OutputType([string[]])]
  param()
  return @(
    'AceOutpost|AceOutpost.Windows/ApplicationRecords/AceOutpost.application.json|Build/Invoke-DeterministicApplicationPublish.ps1|AceOutpost.Windows/Deployment/New-AceOutpostReleaseBundle.ps1|AceOutpost.Windows/Deployment/Install-AceOutpostRelease.ps1|WindowsApplicationOrService|AceOutpostService.exe;AceOutpostService.dll;AceOutpost.Database.dll;AceOutpost.Database.Sqlite.dll;AceOutpost.Instrumentation.dll;AceCommon.dll;AceETW.dll;AceOutpost.Enrolment.Client.dll;AceOutpost.Core.Registration.dll;AceOutpost.Core.Licensing.dll;AceOutpost.Windows.LocalConsole.Client.dll;AceOutpost.Windows.LocalConsole.Contracts.dll;tray/AceOutpostTray.exe;tray/AceOutpostTray.dll;tray/AceOutpost.Windows.LocalConsole.Contracts.dll'
    'AceCommander|AceCommander/ApplicationRecords/AceCommander.application.json|Build/Invoke-DeterministicApplicationPublish.ps1|BuildTooling::New-CommanderReleaseBundle|AceCommander/Deployment/Install-AceCommanderRelease.ps1|HostedWebApplication|AceCommander.dll;AceCommander.Client.dll;AceCommander.Server.DefaultConfiguration.dll;AceCommander.Server.StringConstants.dll;AceCommander.Shared.dll;AceCommon.dll'
  )
}

function Get-ApplicationReleaseAuthenticodeProductIds {
  [CmdletBinding()]
  [OutputType([string[]])]
  param()
  return @(Get-ApplicationReleaseAuthenticodeContractRows | ForEach-Object { ($_ -split '\|', 2)[0] })
}

function Test-ApplicationReleaseAceOutpostSqliteCutover {
  [CmdletBinding()]
  [OutputType([bool])]
  param(
    [Parameter(Mandatory)]
    [ValidatePattern('\A(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)(?:\+[0-9A-Za-z-]+(?:\.[0-9A-Za-z-]+)*)?\z')]
    [string]$ReleaseVersion
  )

  $major, $minor, $patch = (($ReleaseVersion -split '\+', 2)[0] -split '\.') |
    ForEach-Object { [Numerics.BigInteger]::Parse($_) }
  return ($major -gt 0 -or $minor -gt 1 -or ($minor -eq 1 -and $patch -ge 19))
}

function Test-ApplicationReleaseAceOutpostRegistrationCutover {
  # Ace Outpost releases from 0.1.28 carry Core's registration and licensing assemblies. The 0.1.27 bundle built
  # from dbfb27a does not, and keeps its seven-file signing set.
  [CmdletBinding()]
  [OutputType([bool])]
  param(
    [Parameter(Mandatory)]
    [ValidatePattern('\A(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)(?:\+[0-9A-Za-z-]+(?:\.[0-9A-Za-z-]+)*)?\z')]
    [string]$ReleaseVersion
  )

  $major, $minor, $patch = (($ReleaseVersion -split '\+', 2)[0] -split '\.') |
    ForEach-Object { [Numerics.BigInteger]::Parse($_) }
  return ($major -gt 0 -or $minor -gt 1 -or ($minor -eq 1 -and $patch -ge 28))
}

function Test-ApplicationReleaseAceOutpostLocalConsoleCutover {
  # Ace Outpost releases from 0.1.32 carry the local console's client and contracts assemblies (Ace 00dbb60 onward).
  # Releases 0.1.28 to 0.1.31 keep their ten-file signing set.
  [CmdletBinding()]
  [OutputType([bool])]
  param(
    [Parameter(Mandatory)]
    [ValidatePattern('\A(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)(?:\+[0-9A-Za-z-]+(?:\.[0-9A-Za-z-]+)*)?\z')]
    [string]$ReleaseVersion
  )

  $major, $minor, $patch = (($ReleaseVersion -split '\+', 2)[0] -split '\.') |
    ForEach-Object { [Numerics.BigInteger]::Parse($_) }
  return ($major -gt 0 -or $minor -gt 1 -or ($minor -eq 1 -and $patch -ge 32))
}

function Test-ApplicationReleaseAceOutpostTrayCutover {
  # Ace Outpost releases from 0.1.37 carry the tray in Core's signed bundle under tray/ (N5 and N10, 2026-12-14; tray
  # plan Tray-Shipping-Plan-02 section 1, reviewer 05j). Releases 0.1.32 to 0.1.36 keep their twelve-file signing set.
  [CmdletBinding()]
  [OutputType([bool])]
  param(
    [Parameter(Mandatory)]
    [ValidatePattern('\A(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)(?:\+[0-9A-Za-z-]+(?:\.[0-9A-Za-z-]+)*)?\z')]
    [string]$ReleaseVersion
  )

  $major, $minor, $patch = (($ReleaseVersion -split '\+', 2)[0] -split '\.') |
    ForEach-Object { [Numerics.BigInteger]::Parse($_) }
  return ($major -gt 0 -or $minor -gt 1 -or ($minor -eq 1 -and $patch -ge 37))
}

function Test-ApplicationReleaseAceOutpostSqlEvidenceRetirement {
  # Ace Outpost releases from 0.1.31 keep Core's data in the SQLite host file, so they take no live Production
  # ATAPUtilities SQL evidence (Bill, 2026-12-11: "Remove the requirement for Core 0.1.31 and later"). Earlier
  # releases keep the V00150 evidence contract they were built under.
  [CmdletBinding()]
  [OutputType([bool])]
  param(
    [Parameter(Mandatory)]
    [ValidatePattern('\A(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)(?:\+[0-9A-Za-z-]+(?:\.[0-9A-Za-z-]+)*)?\z')]
    [string]$ReleaseVersion
  )

  $major, $minor, $patch = (($ReleaseVersion -split '\+', 2)[0] -split '\.') |
    ForEach-Object { [Numerics.BigInteger]::Parse($_) }
  return ($major -gt 0 -or $minor -gt 1 -or ($minor -eq 1 -and $patch -ge 31))
}

function Get-ApplicationReleaseAuthenticodeContract {
  <#
  .SYNOPSIS
    Returns the signing contract for one admitted product, or throws.
  .DESCRIPTION
    Case-sensitive product lookup. A product that is not in the allowlist is a throw, not a
    null: the stage runner must not be able to proceed past this call with a product the
    boundary does not describe.
  #>
  [CmdletBinding()]
  [OutputType([pscustomobject])]
  param(
    [Parameter(Mandatory)][ValidateNotNullOrEmpty()][string]$ProductId,
    [ValidateNotNullOrEmpty()][string]$ReleaseVersion = '0.1.18'
  )

  $row = @(Get-ApplicationReleaseAuthenticodeContractRows | Where-Object { ($_ -split '\|', 2)[0] -ceq $ProductId })
  if ($row.Count -ne 1) {
    throw "Product '$ProductId' is not admitted by the application-release Authenticode boundary. Admitted: $((Get-ApplicationReleaseAuthenticodeProductIds) -join ', ')."
  }
  $parts = $row[0] -split '\|', 7
  if ($parts.Count -ne 7) { throw "Application-release contract row for '$ProductId' is malformed (expected 7 fields, found $($parts.Count))." }
  $signedFileNames = @($parts[6] -split ';' | ForEach-Object { $_.Trim() } | Where-Object { $_ })
  if ($ProductId -ceq 'AceOutpost' -and -not (Test-ApplicationReleaseAceOutpostSqliteCutover -ReleaseVersion $ReleaseVersion)) {
    $signedFileNames = @($signedFileNames | Where-Object { $_ -cne 'AceOutpost.Database.Sqlite.dll' })
  }
  if ($ProductId -ceq 'AceOutpost' -and -not (Test-ApplicationReleaseAceOutpostRegistrationCutover -ReleaseVersion $ReleaseVersion)) {
    $registration = @('AceOutpost.Enrolment.Client.dll', 'AceOutpost.Core.Registration.dll', 'AceOutpost.Core.Licensing.dll')
    $signedFileNames = @($signedFileNames | Where-Object { $registration -cnotcontains $_ })
  }
  if ($ProductId -ceq 'AceOutpost' -and -not (Test-ApplicationReleaseAceOutpostLocalConsoleCutover -ReleaseVersion $ReleaseVersion)) {
    $localConsole = @('AceOutpost.Windows.LocalConsole.Client.dll', 'AceOutpost.Windows.LocalConsole.Contracts.dll')
    $signedFileNames = @($signedFileNames | Where-Object { $localConsole -cnotcontains $_ })
  }
  if ($ProductId -ceq 'AceOutpost' -and -not (Test-ApplicationReleaseAceOutpostTrayCutover -ReleaseVersion $ReleaseVersion)) {
    $signedFileNames = @($signedFileNames | Where-Object { -not $_.StartsWith('tray/', [StringComparison]::Ordinal) })
  }
  if ($signedFileNames.Count -eq 0) { throw "Application-release contract row for '$ProductId' declares no signed files." }
  foreach ($name in $signedFileNames) {
    # A leaf, or exactly one folder and a leaf joined by '/'. Each segment starts with a letter or digit and holds only
    # letters, digits, '.', '-' and '_', so no '..', no rooted or drive path, no backslash and no empty segment.
    if ($name -cnotmatch '\A(?:[A-Za-z0-9][A-Za-z0-9._-]*/)?[A-Za-z0-9][A-Za-z0-9._-]*\.(?:dll|exe)\z' -or $name.Contains('..')) {
      throw "Application-release contract row for '$ProductId' has an invalid signed file name '$name': a leaf name, or one folder and a leaf joined by '/', ending in .dll or .exe."
    }
  }
  if (@($signedFileNames | Sort-Object -Unique -CaseSensitive).Count -ne $signedFileNames.Count -or
      @($signedFileNames | ForEach-Object { $_.ToUpperInvariant() } | Sort-Object -Unique).Count -ne $signedFileNames.Count) {
    throw "Application-release contract row for '$ProductId' names a signed file twice (names are compared without case)."
  }
  # TC-2: signed paths that receive another signed path's bytes instead of their own signature.
  $signOnceCopies = @()
  if ($ProductId -ceq 'AceOutpost' -and (Test-ApplicationReleaseAceOutpostTrayCutover -ReleaseVersion $ReleaseVersion)) {
    $signOnceCopies = @([pscustomobject]@{ Target = 'tray/AceOutpost.Windows.LocalConsole.Contracts.dll'; Source = 'AceOutpost.Windows.LocalConsole.Contracts.dll' })
  }
  foreach ($copy in $signOnceCopies) {
    if ($signedFileNames -cnotcontains $copy.Target -or $signedFileNames -cnotcontains $copy.Source -or $copy.Target -ceq $copy.Source -or
        [IO.Path]::GetFileName($copy.Target) -cne [IO.Path]::GetFileName($copy.Source) -or
        @($signOnceCopies | Where-Object { $_.Source -ceq $copy.Target -or $_.Target -ceq $copy.Source }).Count) {
      throw "Application-release contract for '$ProductId' has an invalid sign-once copy '$($copy.Source)' to '$($copy.Target)'."
    }
  }
  $bundleEntryPoint = $parts[3]
  $bundleKind = if ($bundleEntryPoint -like 'BuildTooling::*') { 'BuildToolingFunction' } else { 'RepositoryScript' }
  return [pscustomobject]@{
    ProductId             = $parts[0]
    ProductRecordPath     = $parts[1]
    PublishEntryPoint     = $parts[2]
    BundleEntryPoint      = $bundleEntryPoint
    BundleEntryPointKind  = $bundleKind
    BundleFunctionName    = if ($bundleKind -eq 'BuildToolingFunction') { $bundleEntryPoint.Substring('BuildTooling::'.Length) } else { $null }
    InstallerRelativePath = $parts[4]
    ArtifactKind          = $parts[5]
    SignedFileNames       = $signedFileNames
    SignOnceCopies        = $signOnceCopies
  }
}

function Get-DeveloperInstallerSigningContract {
  # This WinUI tool has a dedicated build stage and is never part of the Commander/Core bundle.
  # One release version at a time: 0.1.23 is built, signed and published, so only 0.1.24 is
  # admitted (SC-0632). \A and \z anchor the whole string: '$' would also accept a trailing newline.
  [CmdletBinding()]
  param([Parameter(Mandatory)][ValidatePattern('\A0[.]1[.]24\z')][string]$ReleaseVersion)
  $entry = 'Deployment/InstallerRelease/New-DeveloperInstallerPackage.ps1'
  [pscustomobject]@{
    ProductId = 'AceOutpost.Installer'
    ReleaseVersion = $ReleaseVersion
    PublishEntryPoint = $entry
    BundleEntryPoint = $entry
    SignedFileNames = @(
      'AceETW.dll', 'AceOutpost.Database.dll', 'AceOutpost.Database.Sqlite.dll',
      'AceOutpost.DeveloperInstaller.dll', 'AceOutpost.DeveloperInstaller.exe',
      'AceOutpost.Enrolment.Client.dll', 'AceOutpost.Instrumentation.dll'
    )
  }
}

function Get-ApplicationReleaseProductOwner {
  <#
  .SYNOPSIS
    Returns the owner ('Consulting' or 'Foundation') whose code-signing leaf signs a product.
  .DESCRIPTION
    Bill, 2026-12-03 (PKI addendum ProductOwnership-20261203): ATAP Consulting owns AceCommander.
    Bill, 2026-12-13: "sign AceOutpost Core with the Foundation key" (reviewer 03r, option A), so
    AceOutpost is signed by the Foundation leaf from Core 0.1.33, matching the Installer's
    Foundation-only publisher trust for Core. The standalone Developer Installer also belongs to Consulting. Other products are ATAP
    Foundation's. Case-sensitive: a product id in another case falls to Foundation, but the
    release contract refuses it first.
  #>
  [CmdletBinding()]
  [OutputType([string])]
  param([Parameter(Mandatory)][ValidateNotNullOrEmpty()][string]$ProductId)
  if ($ProductId -cin @('AceCommander','AceOutpost.Installer')) { return 'Consulting' }
  return 'Foundation'
}

function Get-ApplicationReleaseOwnerSigner {
  <#
  .SYNOPSIS
    Reads and validates <Owner>CodeSigningSigner.json beside this file: the owner's one leaf and its chain pins.
  .DESCRIPTION
    The leaf and its issuing-CA and root pins are recorded only in that file (Foundation: S-1
    DDB684D5; Consulting: S-1C C7E6877A), so a reissue is a one-file change. A missing file or a
    malformed pin fails closed.
  #>
  [CmdletBinding()]
  [OutputType([pscustomobject])]
  param([Parameter(Mandatory)][ValidateSet('Foundation', 'Consulting')][string]$Owner)
  $path = Join-Path $PSScriptRoot "${Owner}CodeSigningSigner.json"
  if (-not (Test-Path -LiteralPath $path -PathType Leaf)) { throw "The $Owner code-signing signer file '$path' is missing." }
  $signer = Get-Content -LiteralPath $path -Raw -ErrorAction Stop | ConvertFrom-Json -Depth 5 -ErrorAction Stop
  $sha1 = @('sha1Thumbprint', 'issuingCaSha1Thumbprint', 'rootSha1Thumbprint')
  $sha256 = @('sha256Fingerprint', 'issuingCaSha256Fingerprint', 'rootSha256Fingerprint')
  foreach ($name in $sha1) {
    if ([string]$signer.$name -cnotmatch '\A[0-9A-F]{40}\z') { throw "The $Owner code-signing signer file '$path' has a malformed $name." }
  }
  foreach ($name in $sha256) {
    if ([string]$signer.$name -cnotmatch '\A[0-9A-F]{64}\z') { throw "The $Owner code-signing signer file '$path' has a malformed $name." }
  }
  if ([string]$signer.releaseHostName -cne 'utat022') {
    throw "The $Owner code-signing signer file '$path' must name release host 'utat022'."
  }
  return [pscustomobject]@{
    Owner              = $Owner
    HostName           = [string]$signer.releaseHostName
    Thumbprint         = [string]$signer.sha1Thumbprint
    LeafSha256         = [string]$signer.sha256Fingerprint
    IssuingCaSha256    = [string]$signer.issuingCaSha256Fingerprint
    RootSha256         = [string]$signer.rootSha256Fingerprint
    Store              = [string]$signer.store
  }
}

function Get-ApplicationReleaseSignerAdmissions {
  <#
  .SYNOPSIS
    Returns the admitted (placement host, owner -> code-signing leaf thumbprint) rows.
  .DESCRIPTION
    The BuildMaster application variable supplies the thumbprint the stage signs with; this
    table is what that value is checked AGAINST, so a variable pointing at any other
    certificate - even a valid code-signing certificate - is refused. Each host has at most
    one Current leaf per owner and may keep Historical leaves that stay admitted.

    Owner is 'Consulting', 'Foundation' or '*' (a legacy leaf admitted for any owner).
    utat022 Current: the S-1 Foundation leaf and the S-1C Consulting leaf, each read from its
    <Owner>CodeSigningSigner.json beside this file, with the issuing-CA and root pins the chain
    check uses. utat022 Historical: the interactive-user leaf 3B5E16C0 that signed every release
    before S-1 (Ace 2861256 install gates; rollback signer on utat01). utat01 Current: the
    SvcBuildMaster leaf from Task 15.196.g, the reason SC-0443 exists.
  #>
  [CmdletBinding()]
  [OutputType([pscustomobject[]])]
  param()
  $rows = foreach ($owner in @('Foundation', 'Consulting')) {
    $s = Get-ApplicationReleaseOwnerSigner -Owner $owner
    [pscustomobject]@{ HostName = $s.HostName; Owner = $owner; Thumbprint = $s.Thumbprint; Status = 'Current'; Custodian = 'SvcBuildmaster (LocalMachine\My)'; Role = "$owner release signer"; IssuingCaSha256 = $s.IssuingCaSha256; RootSha256 = $s.RootSha256 }
  }
  return @(
    $rows
    [pscustomobject]@{ HostName = 'utat022'; Owner = '*'; Thumbprint = '3B5E16C0498E1F5A92F95B9AA17FD6A40E9C406E'; Status = 'Historical'; Custodian = 'interactive user (whertzing)'; Role = 'legacy signer; rollback signer on utat01'; IssuingCaSha256 = $null; RootSha256 = $null }
    [pscustomobject]@{ HostName = 'utat01'; Owner = '*'; Thumbprint = 'D4C19B2224C80F19D4BAF5609BCD6255A83D3BC7'; Status = 'Current'; Custodian = 'SvcBuildMaster (LocalMachine\My)'; Role = 'release signer (Task 15.196.g)'; IssuingCaSha256 = $null; RootSha256 = $null }
  )
}

function Get-ApplicationReleaseSignerOwners {
  # The owners a signer check covers: the named product's owner, or - when no product is named -
  # every owner of the products the release contract admits (Consulting and Foundation from
  # 2026-12-13). With two owners, utat022 has two Current leaves, so a product-less lookup there
  # fails closed; callers name the product.
  [CmdletBinding()]
  [OutputType([string[]])]
  param([string]$ProductId)
  if (-not [string]::IsNullOrEmpty($ProductId)) {
    if ($ProductId -cne 'AceOutpost.Installer') { $null = Get-ApplicationReleaseAuthenticodeContract -ProductId $ProductId }
    return @(Get-ApplicationReleaseProductOwner -ProductId $ProductId)
  }
  return @(Get-ApplicationReleaseAuthenticodeProductIds | ForEach-Object { Get-ApplicationReleaseProductOwner -ProductId $_ } | Sort-Object -Unique)
}

function Get-ApplicationReleaseAdmittedSignerThumbprint {
  [CmdletBinding()]
  [OutputType([string])]
  param(
    [Parameter(Mandatory)][ValidateNotNullOrEmpty()][string]$HostName,
    [string]$ProductId
  )

  # Returns the single Current leaf for the host and owner; Historical leaves are admitted but never the default.
  $normalizedHost = $HostName.Trim().ToLowerInvariant()
  $owners = @(Get-ApplicationReleaseSignerOwners -ProductId $ProductId)
  $match = @(Get-ApplicationReleaseSignerAdmissions | Where-Object {
    $_.HostName -ceq $normalizedHost -and $_.Status -ceq 'Current' -and ($_.Owner -ceq '*' -or $owners -ccontains $_.Owner)
  })
  if ($match.Count -ne 1) {
    throw "Host '$HostName' has no single admitted application-release signer for owner '$($owners -join ', ')'. Admitted hosts: $((@(Get-ApplicationReleaseSignerAdmissions).HostName | Sort-Object -Unique) -join ', ')."
  }
  return $match[0].Thumbprint
}

function Test-ApplicationReleaseSignerChain {
  <#
  .SYNOPSIS
    Throws unless the leaf in LocalMachine\My chains, with the code-signing EKU, to the pinned issuing CA and root.
  .DESCRIPTION
    Read-only: opens the store read-only and builds the chain without downloading certificates.
    Revocation is checked online; an offline revocation result is a throw.
  #>
  [CmdletBinding()]
  [OutputType([bool])]
  param(
    [Parameter(Mandatory)][ValidatePattern('\A[0-9A-F]{40}\z')][string]$Thumbprint,
    [Parameter(Mandatory)][ValidatePattern('\A[0-9A-F]{64}\z')][string]$IssuingCaSha256,
    [Parameter(Mandatory)][ValidatePattern('\A[0-9A-F]{64}\z')][string]$RootSha256
  )
  $store = [System.Security.Cryptography.X509Certificates.X509Store]::new('My', 'LocalMachine')
  $chain = $null
  try {
    $store.Open([System.Security.Cryptography.X509Certificates.OpenFlags]'ReadOnly, OpenExistingOnly')
    $found = $store.Certificates.Find([System.Security.Cryptography.X509Certificates.X509FindType]::FindByThumbprint, $Thumbprint, $false)
    if ($found.Count -ne 1) { throw "Signer '$Thumbprint' is not present exactly once in Cert:\LocalMachine\My." }
    $chain = [System.Security.Cryptography.X509Certificates.X509Chain]::new()
    $chain.ChainPolicy.RevocationMode = [System.Security.Cryptography.X509Certificates.X509RevocationMode]::Online
    $chain.ChainPolicy.RevocationFlag = [System.Security.Cryptography.X509Certificates.X509RevocationFlag]::ExcludeRoot
    $chain.ChainPolicy.DisableCertificateDownloads = $true
    $null = $chain.ChainPolicy.ApplicationPolicy.Add([System.Security.Cryptography.Oid]::new('1.3.6.1.5.5.7.3.3'))
    if (-not $chain.Build($found[0])) {
      throw "Signer '$Thumbprint' does not build a valid code-signing chain: $(@($chain.ChainStatus.Status) -join ', ')."
    }
    $sha = @($chain.ChainElements | ForEach-Object { [Convert]::ToHexString([System.Security.Cryptography.SHA256]::HashData($_.Certificate.RawData)) })
    if ($sha.Count -ne 3 -or $sha[1] -cne $IssuingCaSha256 -or $sha[2] -cne $RootSha256) {
      throw "Signer '$Thumbprint' chains to issuing CA '$($sha[1])' and root '$($sha[-1])', not the pinned '$IssuingCaSha256' and '$RootSha256'."
    }
    return $true
  } finally {
    if ($null -ne $chain) { $chain.Dispose() }
    $store.Dispose()
  }
}

function Test-ApplicationReleaseSignerAdmitted {
  <#
  .SYNOPSIS
    Throws unless Thumbprint is exactly a leaf (Current or Historical) admitted for HostName and the product's owner.
  .DESCRIPTION
    Returns the normalized thumbprint on success so callers sign with the checked value, not
    the raw input. Never returns $false: an inadmissible signer is a stop, not a branch.
    Without ProductId the check covers every owner of the admitted products (Consulting and
    Foundation), which on utat022 has no single Current leaf and so refuses; the build stage
    passes ProductId. When HostName is this computer and the admitted row carries chain pins, the
    leaf must also chain to its owner's issuing CA and root (Test-ApplicationReleaseSignerChain).
  #>
  [CmdletBinding()]
  [OutputType([string])]
  param(
    [Parameter(Mandatory)][ValidateNotNullOrEmpty()][string]$HostName,
    [Parameter(Mandatory)][ValidatePattern('^[0-9A-Fa-f]{40}$')][string]$Thumbprint,
    [string]$ProductId
  )

  $current = Get-ApplicationReleaseAdmittedSignerThumbprint -HostName $HostName -ProductId $ProductId
  $normalizedHost = $HostName.Trim().ToLowerInvariant()
  $owners = @(Get-ApplicationReleaseSignerOwners -ProductId $ProductId)
  $normalized = $Thumbprint.Trim().ToUpperInvariant()
  # Member access and Where-Object, not 'ForEach-Object Thumbprint': the latter honours -WhatIf and returns nothing.
  $row = @(Get-ApplicationReleaseSignerAdmissions | Where-Object {
    $_.HostName -ceq $normalizedHost -and ($_.Owner -ceq '*' -or $owners -ccontains $_.Owner) -and $_.Thumbprint -ceq $normalized
  })
  if ($row.Count -ne 1) {
    throw "Signer '$normalized' is not admitted for application releases on '$HostName'; the current admitted leaf is '$current'. Refusing to sign."
  }
  if ($normalizedHost -ceq ([Environment]::MachineName).ToLowerInvariant() -and $null -ne $row[0].RootSha256) {
    $null = Test-ApplicationReleaseSignerChain -Thumbprint $normalized -IssuingCaSha256 $row[0].IssuingCaSha256 -RootSha256 $row[0].RootSha256
  }
  return $normalized
}

function Get-ApplicationReleaseTimestampServerUri {
  [CmdletBinding()]
  [OutputType([uri])]
  param()
  # The same authority every shipped Ace release used; kept here so the stage cannot drift to a
  # different TSA silently. Since Core 0.1.32 it is called through SignTool's RFC 3161 switch
  # (/tr ... /td SHA256), never as a legacy Authenticode timestamp server.
  return [uri]'http://timestamp.digicert.com'
}

function Get-ApplicationReleaseSignToolPins {
  <#
  .SYNOPSIS
    Returns the approved signtool.exe product versions and their SHA-256 pins.
  .DESCRIPTION
    Same table as Ace Deployment\BoltOnRelease\Resolve-ApprovedSignTool.ps1 and
    Get-BoltOnReleaseSignToolPins. An accident check: it stops a different or stale SignTool
    being used, nothing more. Add a version only with its approval, in all three places.
  .OUTPUTS
    System.Collections.Hashtable from ProductVersion to SHA-256.
  .EXAMPLE
    (Get-ApplicationReleaseSignToolPins)['10.0.26100.9457']
  #>
  [CmdletBinding()]
  [OutputType([hashtable])]
  param()
  return @{
    '10.0.26100.9457' = '0D0189AF3356554A462C2A60D0D59F6006B68D743F5C0CC93C530B083706F075'
    '10.0.28000.2957' = 'C8AC2561B1E75031EE864CCA3FB2B4CD06630E3EEA42D86AB80A573BCF8B9472'
  }
}

function Resolve-ApplicationReleaseSignTool {
  <#
  .SYNOPSIS
    Checks the given signtool.exe against the approved pins and returns what will run.
  .DESCRIPTION
    Fails closed, in order: the file is named signtool.exe and exists; its ProductVersion is in
    the approved table; its SHA-256 equals that version's pin; its Authenticode status is Valid
    with a Microsoft Corporation signer.
  .PARAMETER SignToolPath
    The signtool.exe the BuildMaster application variable names.
  .OUTPUTS
    PSCustomObject with Path, Version and Sha256.
  .EXAMPLE
    Resolve-ApplicationReleaseSignTool -SignToolPath $SignToolPath
  #>
  [CmdletBinding()]
  [OutputType([pscustomobject])]
  param([Parameter(Mandatory)][ValidateNotNullOrEmpty()][string]$SignToolPath)
  if ([IO.Path]::GetFileName($SignToolPath) -cne 'signtool.exe' -or -not (Test-Path -LiteralPath $SignToolPath -PathType Leaf)) {
    throw "SignToolPath '$SignToolPath' is not an existing signtool.exe."
  }
  $full = (Get-Item -LiteralPath $SignToolPath).FullName
  $version = [Diagnostics.FileVersionInfo]::GetVersionInfo($full).ProductVersion
  $pin = if ($version) { (Get-ApplicationReleaseSignToolPins)[$version] }
  if (-not $pin) { throw "SignTool $version at '$full' is not an approved version." }
  $sha = (Get-FileHash -LiteralPath $full -Algorithm SHA256).Hash
  if ($sha -cne $pin) { throw "SignTool $version at '$full' has SHA-256 $sha, not its pin $pin." }
  $signature = Get-AuthenticodeSignature -LiteralPath $full
  if ($signature.Status -ne 'Valid' -or $signature.SignerCertificate.Subject -notmatch '^CN=Microsoft Corporation,') {
    throw "SignTool at '$full' is not Valid-signed by Microsoft Corporation ($($signature.Status))."
  }
  return [pscustomobject]@{ Path = $full; Version = $version; Sha256 = $sha }
}

function Get-ApplicationReleaseSignToolArguments {
  <#
  .SYNOPSIS
    Returns the exact SignTool argument list for one file: SHA-256 digest, RFC 3161 timestamp.
  .DESCRIPTION
    The same form BoltOnRelease-5Stage and CSharpPackage-5Stage use. /tr with /td SHA256 asks
    the pinned authority for an RFC 3161 token; the legacy /t switch (and PowerShell's
    Set-AuthenticodeSignature -TimestampServer) writes a PKCS #9 countersignature instead,
    which the AceOutpost Developer Installer refuses (Q17). The signer leaf is taken from the
    machine store, where the admitted leaf and its key live.
  .PARAMETER Thumbprint
    SHA-1 thumbprint of the admitted leaf.
  .PARAMETER Path
    The file to sign.
  .OUTPUTS
    System.String[]
  .EXAMPLE
    Get-ApplicationReleaseSignToolArguments -Thumbprint $signer -Path $dll
  #>
  [CmdletBinding()]
  [OutputType([string[]])]
  param(
    [Parameter(Mandatory)][ValidatePattern('\A[0-9A-F]{40}\z')][string]$Thumbprint,
    [Parameter(Mandatory)][ValidateNotNullOrEmpty()][string]$Path
  )
  $tsa = (Get-ApplicationReleaseTimestampServerUri).OriginalString
  return @('sign', '/sm', '/s', 'My', '/sha1', $Thumbprint, '/fd', 'SHA256', '/tr', $tsa, '/td', 'SHA256', '/v', $Path)
}

function Get-ApplicationReleasePeSignedCms {
  <#
  .SYNOPSIS
    Returns the decoded PKCS #7 Authenticode signature embedded in a PE file.
  .DESCRIPTION
    Reads the PE certificate table and decodes its single WIN_CERTIFICATE entry. Throws when the
    file is not a PE image, carries no embedded signature, or carries more than one entry.
  .PARAMETER Path
    The signed PE file.
  .OUTPUTS
    System.Security.Cryptography.Pkcs.SignedCms
  .EXAMPLE
    Get-ApplicationReleasePeSignedCms -Path $dll
  #>
  [CmdletBinding()]
  [OutputType([System.Security.Cryptography.Pkcs.SignedCms])]
  param([Parameter(Mandatory)][ValidateNotNullOrEmpty()][string]$Path)
  $bytes = [IO.File]::ReadAllBytes($Path)
  $name = [IO.Path]::GetFileName($Path)
  if ($bytes.Length -lt 0x100 -or $bytes[0] -ne 0x4D -or $bytes[1] -ne 0x5A) { throw "File '$name' is not a PE image." }
  $pe = [BitConverter]::ToInt32($bytes, 0x3C)
  if ($pe -le 0 -or $pe + 24 + 240 -gt $bytes.Length -or [BitConverter]::ToUInt32($bytes, $pe) -ne 0x00004550) { throw "File '$name' is not a PE image." }
  $optional = $pe + 24
  $directories = switch ([BitConverter]::ToUInt16($bytes, $optional)) { 0x10B { $optional + 96 } 0x20B { $optional + 112 } default { throw "File '$name' has an unknown PE optional header." } }
  $tableOffset = [long][BitConverter]::ToUInt32($bytes, $directories + 32)
  $tableSize = [long][BitConverter]::ToUInt32($bytes, $directories + 36)
  if ($tableSize -le 8 -or $tableOffset + $tableSize -gt $bytes.Length) { throw "File '$name' carries no embedded Authenticode signature." }
  $length = [long][BitConverter]::ToUInt32($bytes, [int]$tableOffset)
  $type = [BitConverter]::ToUInt16($bytes, [int]$tableOffset + 6)
  if ($type -ne 2 -or $length -le 8 -or $length -gt $tableSize) { throw "File '$name' has an unexpected certificate-table entry." }
  if ($tableSize - (($length + 7) -band -bnot 7) -ge 8) { throw "File '$name' carries more than one certificate-table entry." }
  $pkcs = [byte[]]::new($length - 8)
  [Array]::Copy($bytes, $tableOffset + 8, $pkcs, 0, $pkcs.Length)
  $cms = [System.Security.Cryptography.Pkcs.SignedCms]::new()
  $cms.Decode($pkcs)
  return $cms
}

function Test-ApplicationReleaseTimestampForm {
  <#
  .SYNOPSIS
    Refuses any signature that is not one signer with exactly one RFC 3161 timestamp token.
  .DESCRIPTION
    The AceOutpost Developer Installer's admission policy (Q17) requires exactly one RFC 3161
    token (unsigned attribute 1.3.6.1.4.1.311.3.3.1) and no counter-signers. Core 0.1.31 was
    signed with a legacy PKCS #9 countersignature (1.2.840.113549.1.9.6) and could not be
    admitted. This check runs on every signed file before anything is packed, so such output
    never reaches a feed again. Any other unsigned attribute, including a nested signature
    (1.3.6.1.4.1.311.2.4.1), is refused too. The token must decode and must verify against the
    signer's signature.
  .PARAMETER SignedCms
    The decoded Authenticode signature.
  .PARAMETER Name
    The file name, for messages.
  .OUTPUTS
    PSCustomObject with GenTimeUtc, TimestampSignerThumbprint and TimestampSignerSubject.
  .EXAMPLE
    Test-ApplicationReleaseTimestampForm -SignedCms (Get-ApplicationReleasePeSignedCms -Path $dll) -Name 'x.dll'
  #>
  [CmdletBinding()]
  [OutputType([pscustomobject])]
  param(
    [Parameter(Mandatory)][System.Security.Cryptography.Pkcs.SignedCms]$SignedCms,
    [Parameter(Mandatory)][ValidateNotNullOrEmpty()][string]$Name
  )
  if ($SignedCms.SignerInfos.Count -ne 1) { throw "File '$Name' has $($SignedCms.SignerInfos.Count) signers; exactly one is required." }
  $signerInfo = $SignedCms.SignerInfos[0]
  $legacy = @($signerInfo.UnsignedAttributes | Where-Object { $_.Oid.Value -ceq '1.2.840.113549.1.9.6' })
  if ($legacy.Count -gt 0 -or $signerInfo.CounterSignerInfos.Count -gt 0) {
    throw "File '$Name' carries a legacy PKCS #9 countersignature timestamp (signtool /t). An RFC 3161 token (/tr ... /td SHA256) is required."
  }
  $tokens = [Collections.Generic.List[byte[]]]::new()
  foreach ($attribute in $signerInfo.UnsignedAttributes) {
    if ($attribute.Oid.Value -cne '1.3.6.1.4.1.311.3.3.1') { throw "File '$Name' carries an unexpected unsigned attribute $($attribute.Oid.Value)." }
    foreach ($value in $attribute.Values) { $tokens.Add($value.RawData) }
  }
  if ($tokens.Count -ne 1) { throw "File '$Name' carries $($tokens.Count) RFC 3161 timestamp tokens; exactly one is required." }
  $token = $null
  $read = 0
  if (-not [System.Security.Cryptography.Pkcs.Rfc3161TimestampToken]::TryDecode([ReadOnlyMemory[byte]]::new($tokens[0]), [ref]$token, [ref]$read) -or $read -ne $tokens[0].Length) {
    throw "File '$Name' has an RFC 3161 token that does not decode."
  }
  $tsaCertificate = $null
  if (-not $token.VerifySignatureForSignerInfo($signerInfo, [ref]$tsaCertificate)) {
    throw "File '$Name' has an RFC 3161 token that does not verify against its signature."
  }
  return [pscustomobject]@{
    GenTimeUtc                = $token.TokenInfo.Timestamp.UtcDateTime
    TimestampSignerThumbprint = $tsaCertificate.Thumbprint
    TimestampSignerSubject    = $tsaCertificate.Subject
  }
}

function Assert-ApplicationReleaseSignedFile {
  <#
  .SYNOPSIS
    Post-sign check of one file: Valid, signed by the admitted leaf, one RFC 3161 token, no countersignature.
  .PARAMETER Path
    The signed file.
  .PARAMETER ExpectedSignerThumbprint
    The admitted leaf.
  .OUTPUTS
    PSCustomObject with Name, Sha256, SignerThumbprint, TimestampThumbprint and TimestampGenTimeUtc.
  .EXAMPLE
    Assert-ApplicationReleaseSignedFile -Path $dll -ExpectedSignerThumbprint $signer
  #>
  [CmdletBinding()]
  [OutputType([pscustomobject])]
  param(
    [Parameter(Mandatory)][ValidateNotNullOrEmpty()][string]$Path,
    [Parameter(Mandatory)][ValidatePattern('\A[0-9A-F]{40}\z')][string]$ExpectedSignerThumbprint
  )
  $name = [IO.Path]::GetFileName($Path)
  $verified = Get-AuthenticodeSignature -LiteralPath $Path
  # An unsigned file has no signer certificate; read the thumbprint without tripping strict mode.
  $signerThumbprint = if ($null -ne $verified.SignerCertificate) { $verified.SignerCertificate.Thumbprint } else { $null }
  if ($verified.Status -ne 'Valid' -or $signerThumbprint -cne $ExpectedSignerThumbprint) {
    throw "Post-sign check failed for '$name': status $($verified.Status), signer $signerThumbprint."
  }
  $form = Test-ApplicationReleaseTimestampForm -SignedCms (Get-ApplicationReleasePeSignedCms -Path $Path) -Name $name
  return [pscustomobject]@{
    Name                = $name
    Sha256              = (Get-FileHash -LiteralPath $Path -Algorithm SHA256).Hash
    SignerThumbprint    = $verified.SignerCertificate.Thumbprint
    TimestampThumbprint = $form.TimestampSignerThumbprint
    TimestampGenTimeUtc = $form.GenTimeUtc
  }
}

function Invoke-ApplicationReleaseSignTool {
  <#
  .SYNOPSIS
    Signs each file with one SignTool run (RFC 3161 timestamp), then checks it.
  .DESCRIPTION
    One attempt per file; a non-zero exit or a failed post-sign check throws, and the signed
    tree is then discarded by the caller (correct forward with a new build). Both output
    streams are drained before the wait (R-34).
  .PARAMETER SignTool
    The object Resolve-ApplicationReleaseSignTool returned.
  .PARAMETER Thumbprint
    The admitted leaf.
  .PARAMETER FilePath
    The allowlisted files to sign, in place.
  .OUTPUTS
    PSCustomObject with SignedCount and Files (from Assert-ApplicationReleaseSignedFile, plus SignToolExit).
  .EXAMPLE
    Invoke-ApplicationReleaseSignTool -SignTool $tool -Thumbprint $signer -FilePath $paths
  #>
  [CmdletBinding()]
  [OutputType([pscustomobject])]
  param(
    [Parameter(Mandatory)][pscustomobject]$SignTool,
    [Parameter(Mandatory)][ValidatePattern('\A[0-9A-F]{40}\z')][string]$Thumbprint,
    [Parameter(Mandatory)][string[]]$FilePath
  )
  $files = foreach ($path in $FilePath) {
    if (-not (Test-Path -LiteralPath $path -PathType Leaf)) { throw "File to sign does not exist: '$path'." }
    $startInfo = [Diagnostics.ProcessStartInfo]::new()
    $startInfo.FileName = $SignTool.Path
    foreach ($argument in (Get-ApplicationReleaseSignToolArguments -Thumbprint $Thumbprint -Path $path)) { $startInfo.ArgumentList.Add($argument) }
    $startInfo.UseShellExecute = $false
    $startInfo.RedirectStandardOutput = $true
    $startInfo.RedirectStandardError = $true
    $process = [Diagnostics.Process]::Start($startInfo)
    $stdout = $process.StandardOutput.ReadToEndAsync()
    $stderr = $process.StandardError.ReadToEndAsync()
    $process.WaitForExit()
    if ($process.ExitCode -ne 0) {
      throw "SignTool exited $($process.ExitCode) for '$([IO.Path]::GetFileName($path))': $($stdout.Result) $($stderr.Result)"
    }
    $checked = Assert-ApplicationReleaseSignedFile -Path $path -ExpectedSignerThumbprint $Thumbprint
    $checked | Add-Member -NotePropertyName SignToolExit -NotePropertyValue $process.ExitCode
    # The full path identifies the file: two signed files may share a leaf name (tray/ keeps its own contracts copy).
    $checked | Add-Member -NotePropertyName Path -NotePropertyValue ([IO.Path]::GetFullPath($path)) -PassThru
  }
  $files = @($files)
  return [pscustomobject]@{ SignedCount = $files.Count; Files = $files }
}

function Assert-ApplicationReleaseSignOnceInput {
  <#
  .SYNOPSIS
    TC-2, before signing: each sign-once copy target is byte-identical to its unsigned source.
  .DESCRIPTION
    Takes the objects Get-ApplicationReleaseSignedFileContract returned. For every file with CopyOf,
    the source must be in the same set, and both files must have the same length and SHA-256. This
    proves the copy replaces the tray file with the same program, now signed, and nothing else.
  .PARAMETER File
    The resolved signed-file contract (Name, Path, CopyOf).
  .OUTPUTS
    PSCustomObject per copy with Target, Source, Bytes and UnsignedSha256.
  .EXAMPLE
    Assert-ApplicationReleaseSignOnceInput -File $toSign
  #>
  [CmdletBinding()]
  [OutputType([pscustomobject[]])]
  param([Parameter(Mandatory)][AllowEmptyCollection()][pscustomobject[]]$File)
  $checked = foreach ($target in @($File | Where-Object { $_.CopyOf })) {
    $source = @($File | Where-Object { $_.Name -ceq $target.CopyOf -and -not $_.CopyOf })
    if ($source.Count -ne 1) { throw "Sign-once copy '$($target.Name)' has no signed source '$($target.CopyOf)' in the contract." }
    $s = Get-Item -LiteralPath $source[0].Path; $t = Get-Item -LiteralPath $target.Path
    $sHash = (Get-FileHash -LiteralPath $s.FullName -Algorithm SHA256).Hash; $tHash = (Get-FileHash -LiteralPath $t.FullName -Algorithm SHA256).Hash
    if ($s.Length -ne $t.Length -or $sHash -cne $tHash) {
      throw "Sign-once copy '$($target.Name)' differs from '$($target.CopyOf)' before signing ($($t.Length) bytes $tHash, $($s.Length) bytes $sHash). The publish must produce identical copies."
    }
    [pscustomobject]@{ Target = $target.Name; Source = $target.CopyOf; Bytes = $s.Length; UnsignedSha256 = $sHash }
  }
  return @($checked)
}

function Copy-ApplicationReleaseSignedFile {
  <#
  .SYNOPSIS
    TC-2, after signing: copies a signed file over its sign-once target and verifies both.
  .DESCRIPTION
    The target must already exist: it is the tray's unsigned copy, which Assert-ApplicationReleaseSignOnceInput
    has already compared with the source. After the copy, both files must pass the same post-sign check
    (Valid, admitted leaf, one RFC 3161 token) and have equal length and SHA-256, or the copy throws.
  .PARAMETER SourcePath
    The signed source file.
  .PARAMETER TargetPath
    The sign-once target.
  .PARAMETER ExpectedSignerThumbprint
    The admitted leaf.
  .OUTPUTS
    PSCustomObject as Assert-ApplicationReleaseSignedFile returns for the target, plus Path and CopiedFrom.
  .EXAMPLE
    Copy-ApplicationReleaseSignedFile -SourcePath $root -TargetPath $tray -ExpectedSignerThumbprint $signer
  #>
  [CmdletBinding()]
  [OutputType([pscustomobject])]
  param(
    [Parameter(Mandatory)][ValidateNotNullOrEmpty()][string]$SourcePath,
    [Parameter(Mandatory)][ValidateNotNullOrEmpty()][string]$TargetPath,
    [Parameter(Mandatory)][ValidatePattern('\A[0-9A-F]{40}\z')][string]$ExpectedSignerThumbprint
  )
  $sourceFull = [IO.Path]::GetFullPath($SourcePath); $targetFull = [IO.Path]::GetFullPath($TargetPath)
  if ($sourceFull -ieq $targetFull) { throw "Sign-once copy source and target are the same file: '$sourceFull'." }
  if (-not (Test-Path -LiteralPath $targetFull -PathType Leaf)) { throw "Sign-once copy target does not exist: '$targetFull'." }
  $source = Assert-ApplicationReleaseSignedFile -Path $sourceFull -ExpectedSignerThumbprint $ExpectedSignerThumbprint
  Copy-Item -LiteralPath $sourceFull -Destination $targetFull -Force
  $target = Assert-ApplicationReleaseSignedFile -Path $targetFull -ExpectedSignerThumbprint $ExpectedSignerThumbprint
  if ((Get-Item -LiteralPath $sourceFull).Length -ne (Get-Item -LiteralPath $targetFull).Length -or $target.Sha256 -cne $source.Sha256) {
    throw "Sign-once copy '$targetFull' is not byte-identical to its signed source after the copy."
  }
  $target | Add-Member -NotePropertyName Path -NotePropertyValue $targetFull
  $target | Add-Member -NotePropertyName CopiedFrom -NotePropertyValue $sourceFull -PassThru
}

function Get-ApplicationReleaseSignedFileContract {
  <#
  .SYNOPSIS
    Resolves the exact files to sign under a publish root, failing closed on any absence.
  .DESCRIPTION
    Every allowlisted file must exist at its exact relative name under PublishRoot: at the root,
    or for Ace Outpost 0.1.37 and later also under tray/. A missing file is a throw, because
    signing a subset and shipping would be a partially-signed release. For Ace Outpost, every
    .dll or .exe under tray/ must be allowlisted, at any depth and in any release (a tray/
    folder in an earlier release is refused). Name is the relative name with '/'.
  #>
  [CmdletBinding()]
  [OutputType([pscustomobject[]])]
  param(
    [Parameter(Mandatory)][ValidateNotNullOrEmpty()][string]$ProductId,
    [Parameter(Mandatory)][ValidateNotNullOrEmpty()][string]$PublishRoot,
    [ValidateNotNullOrEmpty()][string]$ReleaseVersion = '0.1.18'
  )

  $contract = Get-ApplicationReleaseAuthenticodeContract -ProductId $ProductId -ReleaseVersion $ReleaseVersion
  if (-not (Test-Path -LiteralPath $PublishRoot -PathType Container)) {
    throw "Publish root '$PublishRoot' for '$ProductId' does not exist."
  }
  if ($ProductId -ceq 'AceOutpost') {
    $unexpected = @(Get-ChildItem -LiteralPath $PublishRoot -File -Force | Where-Object {
      $_.Name -match '\A(?:AceOutpostService|AceOutpost\.[^/]+|AceCommon|AceETW)\.(?:dll|exe)\z' -and
      $contract.SignedFileNames -cnotcontains $_.Name
    })
    if ($unexpected.Count) { throw "Publish root contains unexpected Ace Outpost owned files: $($unexpected.Name -join ', ')." }
    $trayRoot = Join-Path -Path $PublishRoot -ChildPath 'tray'
    if (Test-Path -LiteralPath $trayRoot) {
      $rootFull = (Get-Item -LiteralPath $PublishRoot).FullName
      $strayTray = @(Get-ChildItem -LiteralPath $trayRoot -Recurse -File -Force | Where-Object { $_.Extension -in '.dll', '.exe' } |
        ForEach-Object { [IO.Path]::GetRelativePath($rootFull, $_.FullName).Replace('\', '/') } |
        Where-Object { $contract.SignedFileNames -cnotcontains $_ })
      if ($strayTray.Count) { throw "Publish root contains unexpected Ace Outpost tray files: $($strayTray -join ', ')." }
    }
  }
  $missing = [System.Collections.Generic.List[string]]::new()
  $files = foreach ($name in $contract.SignedFileNames) {
    $path = Join-Path -Path $PublishRoot -ChildPath $name
    if (-not (Test-Path -LiteralPath $path -PathType Leaf)) { $missing.Add($name); continue }
    $copyOf = @($contract.SignOnceCopies | Where-Object { $_.Target -ceq $name } | ForEach-Object { $_.Source })
    [pscustomobject]@{ Name = $name; Path = (Get-Item -LiteralPath $path).FullName; CopyOf = $(if ($copyOf.Count) { $copyOf[0] } else { $null }) }
  }
  if ($missing.Count -gt 0) {
    throw "Publish root '$PublishRoot' for '$ProductId' is missing allowlisted signable files: $($missing -join ', ')."
  }
  return @($files)
}

function Get-ApplicationReleaseDatabaseAdmission {
  <#
  .SYNOPSIS
    Returns the referenced-database pin admitted for one product's release promotion, or throws.
  .DESCRIPTION
    Task 16.78: Invoke-ApplicationReleaseStage.ps1 reads the database pin from here instead of
    literals. A null CompatibleVersionRange or LifecycleCeiling is not compared (AceCommander's
    historical promotion compared only id and pinned version). A null NupkgSha256 means the
    hash comes from the hash-approved release context, which the build runner records from the
    feed bytes at build time; a non-null value additionally pins it. The Feed is the NuGet feed
    the release stage re-downloads the package from at every tier.
  .PARAMETER DatabasePackagePinnedVersion
    Selects one exact source-admitted version. Omission retains the historical
    product default; explicitly blank, unknown, or differently cased values fail.
    Admission does not prove that the package has reached its required feed.
  .PARAMETER ReleaseVersion
    Selects the database 0.1.37 feed and lifecycle ceiling for the exact Commander successor.
    Omission retains the existing Experimental selection for database 0.1.37.
  #>
  [CmdletBinding()]
  [OutputType([pscustomobject])]
  param(
    [Parameter(Mandatory)][ValidateNotNullOrEmpty()][string]$ProductId,
    [AllowNull()][AllowEmptyString()][string]$DatabasePackagePinnedVersion,
    [string]$ReleaseVersion
  )

  $admissions = @(
    [pscustomobject]@{ ProductId = 'AceOutpost'; Id = 'ATAPUtilities.Database'; PinnedVersion = '0.1.17'; CompatibleVersionRange = '[0.1.17,0.1.18)'; LifecycleCeiling = 'database-stable'; Feed = 'database-stable'; NupkgSha256 = $null }
    [pscustomobject]@{ ProductId = 'AceCommander'; Id = 'ATAPUtilities.Database'; PinnedVersion = '0.1.19-Sprint.1'; CompatibleVersionRange = '[0.1.19-Sprint.1]'; LifecycleCeiling = 'database-experimental'; Feed = 'database-experimental'; NupkgSha256 = 'BA6ACB51DA41103D52A99C676096E9F1A35BBD1C9A4016F99633D96CE7828A2D' }
    [pscustomobject]@{ ProductId = 'AceCommander'; Id = 'ATAPUtilities.Database'; PinnedVersion = '0.1.27'; CompatibleVersionRange = '[0.1.27]'; LifecycleCeiling = 'database-experimental'; Feed = 'database-experimental'; NupkgSha256 = '104BA39E6ACF4546A9E1575BF69EB6614AD86E251EF95DFE710016D9869BE7DB' }
    [pscustomobject]@{ ProductId = 'AceCommander'; Id = 'ATAPUtilities.Database'; PinnedVersion = '0.1.28'; CompatibleVersionRange = '[0.1.28]'; LifecycleCeiling = 'database-experimental'; Feed = 'database-experimental'; NupkgSha256 = 'BBD286110090E3AF3F5475C8B60644ABB8F1A438EE12C00BE5480968910B8292' }
    # 0.1.36 carries V00040-V00043 (V00043 Flyway checksum 717425336, deployed to EXPWHERTZING by BuildMaster
    # deployment 23127). Hash read back from the database-experimental feed bytes on 2026-12-03.
    [pscustomobject]@{ ProductId = 'AceCommander'; Id = 'ATAPUtilities.Database'; PinnedVersion = '0.1.36'; CompatibleVersionRange = '[0.1.36]'; LifecycleCeiling = 'database-experimental'; Feed = 'database-experimental'; NupkgSha256 = 'CA2AAE9F2391C3D30A12F251FD0022FA3CC14B06D742111269B3E9E68775BF6B' }
    # V00044 Experimental feed readback: database release 10489, build 21670, execution 23170.
    [pscustomobject]@{ ProductId = 'AceCommander'; Id = 'ATAPUtilities.Database'; PinnedVersion = '0.1.37'; CompatibleVersionRange = '[0.1.37]'; LifecycleCeiling = 'database-experimental'; Feed = 'database-experimental'; NupkgSha256 = '844355FA8A75FC515FBDF040365DD79A0F3D16F8E2BDD766B135717F049B0C36' }
    # 0.1.43: identical bytes read back from database-experimental, -development, -integration and -qa on 2026-12-10;
    # not on database-stable. The lifecycle ceiling matches the AceCommander 0.1.23 release contract.
    [pscustomobject]@{ ProductId = 'AceCommander'; Id = 'ATAPUtilities.Database'; PinnedVersion = '0.1.43'; CompatibleVersionRange = '[0.1.43]'; LifecycleCeiling = 'database-production'; Feed = 'database-experimental'; NupkgSha256 = 'E51B80DA3F003BBC5DF1865EA7F0994C9410616BD165B379DDE3E74107CAC0C2' }
    # 0.1.44: V00052 (V6 AceCommander own profile), 25 migrations, 177,654 bytes. Same route as 0.1.43 (Experimental origin
    # feed, Production ceiling). Hash of the built package, recorded 2026-12-13 from the database build (stream 1).
    [pscustomobject]@{ ProductId = 'AceCommander'; Id = 'ATAPUtilities.Database'; PinnedVersion = '0.1.44'; CompatibleVersionRange = '[0.1.44]'; LifecycleCeiling = 'database-production'; Feed = 'database-experimental'; NupkgSha256 = 'DEEE8CC9A9441F5BC1E44677D73B48DFE8F5BB354545821E4DB8C1CA062B6C24' }
    # V00053 uses the immutable database package built for the Experimental origin feed.
    [pscustomobject]@{ ProductId = 'AceCommander'; Id = 'ATAPUtilities.Database'; PinnedVersion = '0.1.45'; CompatibleVersionRange = '[0.1.45]'; LifecycleCeiling = 'database-production'; Feed = 'database-experimental'; NupkgSha256 = '79FEB3E2E45C9838E4789D9D08DAD8BB259266E5307EF3362A9D37852826AF04' }
    [pscustomobject]@{ ProductId = 'AceCommander'; Id = 'ATAPUtilities.Database'; PinnedVersion = '0.1.46'; CompatibleVersionRange = '[0.1.46]'; LifecycleCeiling = 'database-production'; Feed = 'database-experimental'; NupkgSha256 = '47CA26E2956F45D346B56D2A674ACF91A96FA9D9E282A66BCA790CE6676ACE6B' }
    [pscustomobject]@{ ProductId = 'AceCommander'; Id = 'ATAPUtilities.Database'; PinnedVersion = '0.1.47'; CompatibleVersionRange = '[0.1.47]'; LifecycleCeiling = 'database-production'; Feed = 'database-experimental'; NupkgSha256 = 'B0D7A2E86854074AFBF4D0E9651159CA7FF8DB3E41A816A8255092695CDAECB9' }
    [pscustomobject]@{ ProductId = 'AceCommander'; Id = 'ATAPUtilities.Database'; PinnedVersion = '0.1.49'; CompatibleVersionRange = '[0.1.49]'; LifecycleCeiling = 'database-production'; Feed = 'database-experimental'; NupkgSha256 = '73E52ACBA1C6A09DAB763D9B1408A98FEAB019F71D1CF55D4A54FED839CAE8DB' }
    [pscustomobject]@{ ProductId = 'AceCommander'; Id = 'ATAPUtilities.Database'; PinnedVersion = '0.1.50'; CompatibleVersionRange = '[0.1.50]'; LifecycleCeiling = 'database-production'; Feed = 'database-experimental'; NupkgSha256 = '1F36E1D7156EC171C9C2F6691E0BB2212E15F071B345DE9134C424A6CC971BAA' }
    [pscustomobject]@{ ProductId = 'AceCommander'; Id = 'ATAPUtilities.Database'; PinnedVersion = '0.1.20'; CompatibleVersionRange = '[0.1.20]'; LifecycleCeiling = 'database-stable'; Feed = 'database-stable'; NupkgSha256 = '33850F533FA266705EC017778BD45A35E9067CC57860E798139992C3C674CFF7' }
    [pscustomobject]@{ ProductId = 'AceCommander'; Id = 'ATAPUtilities.Database'; PinnedVersion = '0.1.21'; CompatibleVersionRange = '[0.1.21]'; LifecycleCeiling = 'database-stable'; Feed = 'database-stable'; NupkgSha256 = 'PENDING_VERIFIED_0_1_21_DATABASE_STABLE_SHA256' }
  )
  # Omission preserves legacy callers; an explicitly empty or unknown selector
  # must never fall back to an older, less restrictive database contract.
  $selectedVersion = if ($PSBoundParameters.ContainsKey('DatabasePackagePinnedVersion')) {
    $DatabasePackagePinnedVersion
  } elseif ([string]::Equals($ProductId, 'AceCommander', [StringComparison]::Ordinal)) {
    '0.1.19-Sprint.1'
  } else {
    '0.1.17'
  }
  $match = @($admissions | Where-Object {
    [string]::Equals($_.ProductId, $ProductId, [StringComparison]::Ordinal) -and
    [string]::Equals($_.PinnedVersion, $selectedVersion, [StringComparison]::Ordinal)
  })
  if ($match.Count -ne 1) {
    throw "Product '$ProductId' has no admitted release database pin for version '$selectedVersion'."
  }
  if ([string]::Equals($ProductId, 'AceCommander', [StringComparison]::Ordinal) -and
      [string]::Equals($selectedVersion, '0.1.21', [StringComparison]::Ordinal) -and
      [string]$match[0].NupkgSha256 -notmatch '\A[0-9a-fA-F]{64}\z') {
    throw 'LF-only database 0.1.21 admission awaits the verified immutable database-stable package hash.'
  }
  if ($selectedVersion -ceq '0.1.45') {
    if ($ReleaseVersion -cne '0.1.36') {
      throw 'Database 0.1.45 requires exact AceCommander 0.1.36.'
    }
    if ([string]$match[0].NupkgSha256 -notmatch '\A[0-9a-fA-F]{64}\z') {
      throw 'Database 0.1.45 admission awaits the verified immutable database-experimental package hash.'
    }
  }
  if ($selectedVersion -ceq '0.1.46') {
    if ($ReleaseVersion -cne '0.1.37') {
      throw 'Database 0.1.46 requires exact AceCommander 0.1.37.'
    }
    if ([string]$match[0].NupkgSha256 -notmatch '\A[0-9a-fA-F]{64}\z') {
      throw 'Database 0.1.46 admission awaits the verified immutable database-experimental package hash.'
    }
  }
  if ($selectedVersion -ceq '0.1.47') {
    if ($ReleaseVersion -cne '0.1.38') {
      throw 'Database 0.1.47 requires exact AceCommander 0.1.38.'
    }
    if ([string]$match[0].NupkgSha256 -notmatch '\A[0-9a-fA-F]{64}\z') {
      throw 'Database 0.1.47 admission awaits the verified immutable database-experimental package hash.'
    }
  }
  if ($selectedVersion -ceq '0.1.49') {
    if ($ReleaseVersion -cne '0.1.39') {
      throw 'Database 0.1.49 requires exact AceCommander 0.1.39.'
    }
    if ([string]$match[0].NupkgSha256 -notmatch '\A[0-9a-fA-F]{64}\z') {
      throw 'Database 0.1.49 admission awaits the verified immutable database-experimental package hash.'
    }
  }
  if ($selectedVersion -ceq '0.1.50') {
    if ($ReleaseVersion -cne '0.1.40') {
      throw 'Database 0.1.50 requires exact AceCommander 0.1.40.'
    }
    if ([string]$match[0].NupkgSha256 -notmatch '\A[0-9a-fA-F]{64}\z') {
      throw 'Database 0.1.50 admission awaits the verified immutable database-experimental package hash.'
    }
  }
  if ($ProductId -ceq 'AceCommander' -and $selectedVersion -ceq '0.1.37' -and [string]::Equals($ReleaseVersion, '0.1.20', [StringComparison]::Ordinal)) {
    # Production received the same immutable V00044 package. Its archive feed and
    # the runtime lifecycle assertion serve different boundaries.
    $match[0].Feed = 'database-stable'
    $match[0].LifecycleCeiling = 'database-production'
  }
  return $match[0]
}

function Get-ApplicationReleaseAuthenticodeReleaseContract {
  <#
  .SYNOPSIS
    The whole boundary as one object, with the fixed counts the tests pin.
  #>
  [CmdletBinding()]
  [OutputType([pscustomobject])]
  param([ValidateNotNullOrEmpty()][string]$AceOutpostReleaseVersion = '0.1.18')
  $outpostCount = if (Test-ApplicationReleaseAceOutpostTrayCutover -ReleaseVersion $AceOutpostReleaseVersion) { 15 }
    elseif (Test-ApplicationReleaseAceOutpostLocalConsoleCutover -ReleaseVersion $AceOutpostReleaseVersion) { 12 }
    elseif (Test-ApplicationReleaseAceOutpostRegistrationCutover -ReleaseVersion $AceOutpostReleaseVersion) { 10 }
    elseif (Test-ApplicationReleaseAceOutpostSqliteCutover -ReleaseVersion $AceOutpostReleaseVersion) { 7 } else { 6 }
  $commanderCount = 6
  $products = @(Get-ApplicationReleaseAuthenticodeProductIds | ForEach-Object {
    Get-ApplicationReleaseAuthenticodeContract -ProductId $_ -ReleaseVersion $AceOutpostReleaseVersion
  })
  $signedFiles = @($products | ForEach-Object { $product = $_; $_.SignedFileNames | ForEach-Object { "$($product.ProductId)|$_" } })
  if ($products.Count -ne 2 -or
      @($signedFiles -clike 'AceOutpost|*').Count -ne $outpostCount -or
      @($signedFiles -clike 'AceCommander|*').Count -ne $commanderCount -or
      @($signedFiles | Sort-Object -Unique).Count -ne ($outpostCount + $commanderCount)) {
    throw "The application-release boundary requires exactly $outpostCount distinct Ace Outpost files and $commanderCount distinct AceCommander files."
  }
  return [pscustomobject]@{
    Products    = $products
    SignedFiles = $signedFiles
    Signers     = @(Get-ApplicationReleaseSignerAdmissions)
    TimestampServerUri = Get-ApplicationReleaseTimestampServerUri
  }
}
