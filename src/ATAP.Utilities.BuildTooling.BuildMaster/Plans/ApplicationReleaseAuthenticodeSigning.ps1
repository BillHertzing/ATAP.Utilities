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
#   | ArtifactKind | SignedFileNames (semicolon-separated exact leaf names under the publish root)
#
# SignedFileNames describe the current exact ATAP-owned signing contracts. Ace Outpost releases
# before 0.1.19 retain the historical six files without AceOutpost.Database.Sqlite.dll.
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
    'AceOutpost|AceOutpost.Windows/ApplicationRecords/AceOutpost.application.json|Build/Invoke-DeterministicApplicationPublish.ps1|AceOutpost.Windows/Deployment/New-AceOutpostReleaseBundle.ps1|AceOutpost.Windows/Deployment/Install-AceOutpostRelease.ps1|WindowsApplicationOrService|AceOutpostService.exe;AceOutpostService.dll;AceOutpost.Database.dll;AceOutpost.Database.Sqlite.dll;AceOutpost.Instrumentation.dll;AceCommon.dll;AceETW.dll'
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
  if ($signedFileNames.Count -eq 0) { throw "Application-release contract row for '$ProductId' declares no signed files." }
  foreach ($name in $signedFileNames) {
    if ($name -match '[\\/]' -or $name -notmatch '\.(dll|exe)$') {
      throw "Application-release contract row for '$ProductId' has an invalid signed file name '$name': leaf names ending in .dll or .exe only."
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
  }
}

function Get-ApplicationReleaseSignerAdmissions {
  <#
  .SYNOPSIS
    Returns the admitted (placement host -> code-signing leaf thumbprint) pairs.
  .DESCRIPTION
    Both leaves are already admitted by the Ace install gates (Ace 2861256). The BuildMaster
    application variable supplies the thumbprint the stage signs with; this table is what
    that value is checked AGAINST, so a variable pointing at any other certificate - even a
    valid code-signing certificate - is refused. utat022's leaf is the interactive-user key
    that signed every release to date (rollback signer on utat01); utat01's leaf is custodied
    by SvcBuildMaster (Task 15.196.g) and is the reason SC-0443 exists.
  #>
  [CmdletBinding()]
  [OutputType([pscustomobject[]])]
  param()
  return @(
    [pscustomobject]@{ HostName = 'utat022'; Thumbprint = '3B5E16C0498E1F5A92F95B9AA17FD6A40E9C406E'; Custodian = 'interactive user (whertzing)'; Role = 'legacy signer; rollback signer on utat01' }
    [pscustomobject]@{ HostName = 'utat01';  Thumbprint = 'D4C19B2224C80F19D4BAF5609BCD6255A83D3BC7'; Custodian = 'SvcBuildMaster (LocalMachine\My)'; Role = 'release signer (Task 15.196.g)' }
  )
}

function Get-ApplicationReleaseAdmittedSignerThumbprint {
  [CmdletBinding()]
  [OutputType([string])]
  param([Parameter(Mandatory)][ValidateNotNullOrEmpty()][string]$HostName)

  $normalizedHost = $HostName.Trim().ToLowerInvariant()
  $match = @(Get-ApplicationReleaseSignerAdmissions | Where-Object { $_.HostName -ceq $normalizedHost })
  if ($match.Count -ne 1) {
    throw "Host '$HostName' has no admitted application-release signer. Admitted hosts: $((Get-ApplicationReleaseSignerAdmissions | ForEach-Object HostName) -join ', ')."
  }
  return $match[0].Thumbprint
}

function Test-ApplicationReleaseSignerAdmitted {
  <#
  .SYNOPSIS
    Throws unless Thumbprint is exactly the leaf admitted for HostName.
  .DESCRIPTION
    Returns the normalized thumbprint on success so callers sign with the checked value, not
    the raw input. Never returns $false: an inadmissible signer is a stop, not a branch.
  #>
  [CmdletBinding()]
  [OutputType([string])]
  param(
    [Parameter(Mandatory)][ValidateNotNullOrEmpty()][string]$HostName,
    [Parameter(Mandatory)][ValidatePattern('^[0-9A-Fa-f]{40}$')][string]$Thumbprint
  )

  $admitted = Get-ApplicationReleaseAdmittedSignerThumbprint -HostName $HostName
  $normalized = $Thumbprint.Trim().ToUpperInvariant()
  if ($normalized -cne $admitted) {
    throw "Signer '$normalized' is not admitted for application releases on '$HostName'; the admitted leaf is '$admitted'. Refusing to sign."
  }
  return $normalized
}

function Get-ApplicationReleaseTimestampServerUri {
  [CmdletBinding()]
  [OutputType([uri])]
  param()
  # The same authority every shipped Ace release used; kept here so the stage cannot drift to a
  # different TSA silently.
  return [uri]'http://timestamp.digicert.com'
}

function Get-ApplicationReleaseSignedFileContract {
  <#
  .SYNOPSIS
    Resolves the exact files to sign under a publish root, failing closed on any absence.
  .DESCRIPTION
    Every allowlisted file must exist directly under PublishRoot (no recursion - the owned
    assemblies live at the root of a published application). A missing file is a throw,
    because signing a subset and shipping would be a partially-signed release.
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
  }
  $missing = [System.Collections.Generic.List[string]]::new()
  $files = foreach ($name in $contract.SignedFileNames) {
    $path = Join-Path -Path $PublishRoot -ChildPath $name
    if (-not (Test-Path -LiteralPath $path -PathType Leaf)) { $missing.Add($name); continue }
    [pscustomobject]@{ Name = $name; Path = (Get-Item -LiteralPath $path).FullName }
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
  #>
  [CmdletBinding()]
  [OutputType([pscustomobject])]
  param(
    [Parameter(Mandatory)][ValidateNotNullOrEmpty()][string]$ProductId,
    [AllowNull()][AllowEmptyString()][string]$DatabasePackagePinnedVersion
  )

  $admissions = @(
    [pscustomobject]@{ ProductId = 'AceOutpost'; Id = 'ATAPUtilities.Database'; PinnedVersion = '0.1.17'; CompatibleVersionRange = '[0.1.17,0.1.18)'; LifecycleCeiling = 'database-stable'; Feed = 'database-stable'; NupkgSha256 = $null }
    [pscustomobject]@{ ProductId = 'AceCommander'; Id = 'ATAPUtilities.Database'; PinnedVersion = '0.1.19-Sprint.1'; CompatibleVersionRange = '[0.1.19-Sprint.1]'; LifecycleCeiling = 'database-experimental'; Feed = 'database-experimental'; NupkgSha256 = 'BA6ACB51DA41103D52A99C676096E9F1A35BBD1C9A4016F99633D96CE7828A2D' }
    [pscustomobject]@{ ProductId = 'AceCommander'; Id = 'ATAPUtilities.Database'; PinnedVersion = '0.1.27'; CompatibleVersionRange = '[0.1.27]'; LifecycleCeiling = 'database-experimental'; Feed = 'database-experimental'; NupkgSha256 = '104BA39E6ACF4546A9E1575BF69EB6614AD86E251EF95DFE710016D9869BE7DB' }
    [pscustomobject]@{ ProductId = 'AceCommander'; Id = 'ATAPUtilities.Database'; PinnedVersion = '0.1.28'; CompatibleVersionRange = '[0.1.28]'; LifecycleCeiling = 'database-experimental'; Feed = 'database-experimental'; NupkgSha256 = 'BBD286110090E3AF3F5475C8B60644ABB8F1A438EE12C00BE5480968910B8292' }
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
  $outpostCount = if (Test-ApplicationReleaseAceOutpostSqliteCutover -ReleaseVersion $AceOutpostReleaseVersion) { 7 } else { 6 }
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
