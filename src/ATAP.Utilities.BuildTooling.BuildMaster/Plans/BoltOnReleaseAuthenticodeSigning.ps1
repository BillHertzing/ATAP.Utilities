Set-StrictMode -Version Latest

# BoltOn release signing boundary (BoltOnRelease-5Stage).
#
# This file is the only place that says which BoltOn and installer products the BuildMaster service
# identity may sign, which files of each product are signed, which already-signed files are kept byte
# for byte, which owner's leaf signs them, and which tiers a release may reach. It is dot-sourced by
# the stage runner (Invoke-BoltOnReleaseBuildMasterStage.ps1). Functions only, no side effects, no
# secrets. Every lookup fails closed: an unknown product, a product not yet admitted, an unknown tier
# or a stage above the ceiling is a throw, never a fallback.
#
# What it protects: Authenticode release signing of code shipped to customers, which Bill decided
# needs his own approval for each release (one approval that names the highest tier).
#
# STANDING RULE (Bill, 2026-12-10): no AI chat may call Approve-BuildMasterStage, or use
# Start-BuildMasterDeployment -Force, on this pipeline or its applications. Only Bill approves the
# gated Experimental stage, in BuildMaster. The rule is discipline; the admin API key can do both.
#
# The owner leaves and their chain pins are read from <Owner>CodeSigningSigner.json beside this file
# through Get-ApplicationReleaseOwnerSigner, so a reissue stays a one-file change.

function Get-BoltOnReleaseProductRows {
  <#
  .SYNOPSIS
    Returns the product table of the BoltOn release pipeline.
  .DESCRIPTION
    Status 'Admitted' products can be released through the pipeline. Status 'NotAdmitted' products are
    listed so that the gap is visible; the runner refuses them with the recorded reason.
  .OUTPUTS
    PSCustomObject[] with ProductId, Status, Owner, Repository, ProjectPath, TestProjectPath, NuGetLockFile, EntryFile,
    SignedFiles, RetainedSignedFiles, AppFiles, ProductCode, CatalogProductId, DescriptorType,
    PrivateDataFile and Reason.
  .EXAMPLE
    Get-BoltOnReleaseProductRows | Where-Object Status -eq 'Admitted'
  #>
  [CmdletBinding()]
  [OutputType([pscustomobject[]])]
  param()
  $foundationInterfaces = 'app/ATAP.Utilities.BoltOnFoundation.Interfaces.dll'
  return @(
    [pscustomobject]@{
      ProductId           = 'ATAP.Utilities.BoltOns.AIProxy'
      Status              = 'Admitted'
      Owner               = 'Foundation'
      Repository          = 'ATAP.Utilities'
      ProjectPath         = 'src/ATAP.Utilities.BoltOns.AIProxy/ATAP.Utilities.BoltOns.AIProxy.csproj'
      TestProjectPath     = 'tests/ATAP.Utilities.BoltOns.AIProxy.UnitTests/ATAP.Utilities.BoltOns.AIProxy.UnitTests.csproj'
      # The win-x64 lock file the release build restores against; committed beside the project.
      NuGetLockFile       = 'src/ATAP.Utilities.BoltOns.AIProxy/packages.win-x64.lock.json'
      # Environment variable the unit tests read for their disposable SQLite fixture folder. The runner
      # points it at a new, empty folder under the build's artifact root.
      TestFixtureRootVariable = 'ATAP_DEV_AIPROXY_K01_FIXTURE_ROOT'
      EntryFile           = 'app/ATAP.Utilities.BoltOns.AIProxy.dll'
      SignedFiles         = @('app/ATAP.Utilities.BoltOns.AIProxy.dll')
      RetainedSignedFiles = @($foundationInterfaces)
      # The shipped application files, exactly. Everything else in the build output is host-provided or symbols.
      AppFiles            = @(
        'ATAP.Utilities.BoltOnFoundation.Interfaces.dll'
        'ATAP.Utilities.BoltOns.AIProxy.deps.json'
        'ATAP.Utilities.BoltOns.AIProxy.dll'
        'ATAP.Utilities.ETW.dll'
        'ATAP.Utilities.Plugin.Interfaces.dll'
        'ATAP.Utilities.Secrets.BitwardenSecretsManager.dll'
        'ATAP.Utilities.Secrets.BitwardenSecretsManager.Windows.dll'
        'ATAP.Utilities.Secrets.Enumerations.dll'
        'ATAP.Utilities.Secrets.Interfaces.dll'
        'ATAP.Utilities.Secrets.Model.dll'
        'ATAP.Utilities.Secrets.StringConstants.dll'
        'ATAP.Utilities.Sqlite.MigrationContract.dll'
        'BouncyCastle.Cryptography.dll'
        'System.IO.Hashing.dll'
        'System.Security.Cryptography.ProtectedData.dll'
        'Titanium.Web.Proxy.Abstractions.dll'
        'Titanium.Web.Proxy.dll'
      )
      ProductCode         = 'atap-foundation.ai-proxy'
      CatalogProductId    = '78c470a2-663a-45a9-848a-2fc8ffaa9038'
      DescriptorType      = 'ATAP.Utilities.BoltOns.AIProxy.AiProxyBoltOnDescriptor'
      PrivateDataFile     = 'AiProxy.Host.sqlite'
      Reason              = $null
    }
    [pscustomobject]@{
      ProductId = 'AceOutpost.BoltOn.CoordinatorCommunications'; Status = 'NotAdmitted'; Owner = 'Consulting'; Repository = 'Ace'
      ProjectPath = 'AceOutpost.BoltOn.CoordinatorCommunications/AceOutpost.BoltOn.CoordinatorCommunications.csproj'; TestProjectPath = $null; NuGetLockFile = $null; TestFixtureRootVariable = $null
      EntryFile = 'app/AceOutpost.BoltOn.CoordinatorCommunications.dll'; SignedFiles = @(); RetainedSignedFiles = @($foundationInterfaces); AppFiles = @()
      ProductCode = 'atap-consulting.coordinator-communications'; CatalogProductId = '3dfbff4a-e472-4b83-bb7f-fd64e3b71ca8'; DescriptorType = $null; PrivateDataFile = $null
      Reason = 'The Ace sign and release scripts require an elevated caller, write into the worktree by default and emit manifest schema 1 or 2; they must be made callable by the BuildMaster service identity first.'
    }
    [pscustomobject]@{
      ProductId = 'AceOutpost.BoltOn.Orchestrator'; Status = 'NotAdmitted'; Owner = 'Consulting'; Repository = 'Ace'
      ProjectPath = 'AceOutpost.BoltOn.Orchestrator/AceOutpost.BoltOn.Orchestrator.csproj'; TestProjectPath = $null; NuGetLockFile = $null; TestFixtureRootVariable = $null
      EntryFile = 'app/AceOutpost.BoltOn.Orchestrator.dll'; SignedFiles = @(); RetainedSignedFiles = @($foundationInterfaces); AppFiles = @()
      ProductCode = 'atap-consulting.coordinator-orchestrator'; CatalogProductId = 'f8706e39-837d-4e6f-9502-d9e09d837dfa'; DescriptorType = $null; PrivateDataFile = $null
      Reason = 'The Ace sign and release scripts require an elevated caller, write into the worktree by default and emit manifest schema 1 or 2; they must be made callable by the BuildMaster service identity first.'
    }
    [pscustomobject]@{
      ProductId = 'AceOutpost.Installer'; Status = 'NotAdmitted'; Owner = 'Consulting'; Repository = 'Ace'
      ProjectPath = 'AceOutpost.DeveloperInstaller/AceOutpost.DeveloperInstaller.csproj'; TestProjectPath = $null; NuGetLockFile = $null; TestFixtureRootVariable = $null
      EntryFile = 'app/AceOutpost.DeveloperInstaller.exe'; SignedFiles = @(); RetainedSignedFiles = @(); AppFiles = @()
      ProductCode = $null; CatalogProductId = $null; DescriptorType = $null; PrivateDataFile = $null
      Reason = 'No committed publish, sign, pack or feed route exists for the Developer Installer; its pack script is uncommitted and was tested only synthetically.'
    }
  )
}

function Get-BoltOnReleaseProduct {
  <#
  .SYNOPSIS
    Returns the admitted product row for ProductId, or throws.
  .PARAMETER ProductId
    Exact, case-sensitive product id.
  .OUTPUTS
    PSCustomObject (one row of Get-BoltOnReleaseProductRows).
  .EXAMPLE
    Get-BoltOnReleaseProduct -ProductId 'ATAP.Utilities.BoltOns.AIProxy'
  #>
  [CmdletBinding()]
  [OutputType([pscustomobject])]
  param([Parameter(Mandatory)][ValidateNotNullOrEmpty()][string]$ProductId)
  $rows = @(Get-BoltOnReleaseProductRows | Where-Object { $_.ProductId -ceq $ProductId })
  if ($rows.Count -ne 1) { throw "Product '$ProductId' is not a BoltOn release product. Known: $((Get-BoltOnReleaseProductRows).ProductId -join ', ')." }
  if ($rows[0].Status -cne 'Admitted') { throw "Product '$ProductId' is not admitted to the BoltOn release pipeline: $($rows[0].Reason)" }
  return $rows[0]
}

function Get-BoltOnReleaseTiers {
  <#
  .SYNOPSIS
    Returns the five tiers in promotion order.
  .OUTPUTS
    System.String[]
  .EXAMPLE
    Get-BoltOnReleaseTiers
  #>
  [CmdletBinding()]
  [OutputType([string[]])]
  param()
  return @('Experimental', 'Development', 'Integration', 'QA', 'Production')
}

function Get-BoltOnReleaseProductionProducts {
  <#
  .SYNOPSIS
    Returns the product ids whose release route may name Production as its ceiling.
  .DESCRIPTION
    Production is held for every product except the ones listed here. Bill's decision of 2026-12-11
    ("Production, change pipeline") admits the AIProxy route only. Adding a product id to this list is a
    reviewed change to this file and needs Bill's decision for that product.
  .OUTPUTS
    System.String[]
  .EXAMPLE
    Get-BoltOnReleaseProductionProducts
  #>
  [CmdletBinding()]
  [OutputType([string[]])]
  param()
  return @('ATAP.Utilities.BoltOns.AIProxy')
}

function Get-BoltOnReleaseHeldTiers {
  <#
  .SYNOPSIS
    Returns the tiers a release may not reach, whatever the ceiling says.
  .DESCRIPTION
    Production stays held (Bill) for every product that Get-BoltOnReleaseProductionProducts does not
    list. Without ProductId, or with an id in another case, Production is held.
  .PARAMETER ProductId
    The product being released. Optional; omit it to get the default held tiers.
  .OUTPUTS
    System.String[]
  .EXAMPLE
    Get-BoltOnReleaseHeldTiers -ProductId ATAP.Utilities.BoltOns.AIProxy
  #>
  [CmdletBinding()]
  [OutputType([string[]])]
  param([AllowEmptyString()][string]$ProductId)
  if (-not [string]::IsNullOrEmpty($ProductId) -and @(Get-BoltOnReleaseProductionProducts) -ccontains $ProductId) { return @() }
  return @('Production')
}

function Get-BoltOnReleaseFeed {
  <#
  .SYNOPSIS
    Returns the ProGet universal feed of a tier.
  .PARAMETER Tier
    One of the five tiers.
  .OUTPUTS
    System.String
  .EXAMPLE
    Get-BoltOnReleaseFeed -Tier QA
  #>
  [CmdletBinding()]
  [OutputType([string])]
  param([Parameter(Mandatory)][string]$Tier)
  if ((Get-BoltOnReleaseTiers) -cnotcontains $Tier) { throw "Unknown tier '$Tier'." }
  return 'releasebundle-' + $Tier.ToLowerInvariant()
}

function Assert-BoltOnReleaseStageAllowed {
  <#
  .SYNOPSIS
    Throws unless Stage is a known tier, not held, and not above CeilingTier.
  .DESCRIPTION
    The ceiling is the release variable CeilingTier that Bill's approval of the gated Experimental
    stage covers. A ceiling that is itself held, or unknown, is refused as well. Production is held
    unless ProductId is a product admitted by Get-BoltOnReleaseProductionProducts.
  .PARAMETER Stage
    The tier about to be published or promoted to.
  .PARAMETER CeilingTier
    The highest tier this release may reach.
  .PARAMETER ProductId
    The product being released. Optional; without it Production is held.
  .OUTPUTS
    System.Int32. The zero-based position of Stage in the tier order.
  .EXAMPLE
    Assert-BoltOnReleaseStageAllowed -Stage Integration -CeilingTier QA
  #>
  [CmdletBinding()]
  [OutputType([int])]
  param(
    [Parameter(Mandatory)][string]$Stage,
    [Parameter(Mandatory)][AllowEmptyString()][string]$CeilingTier,
    [AllowEmptyString()][string]$ProductId
  )
  $tiers = @(Get-BoltOnReleaseTiers)
  $held = @(Get-BoltOnReleaseHeldTiers -ProductId $ProductId)
  $position = [Array]::IndexOf($tiers, $Stage)
  $ceiling = [Array]::IndexOf($tiers, $CeilingTier)
  if ($position -lt 0) { throw "Unknown stage '$Stage'." }
  if ($ceiling -lt 0) { throw "CeilingTier '$CeilingTier' is not one of: $($tiers -join ', '). Set the release variable CeilingTier to the tier Bill named." }
  if ($held -ccontains $CeilingTier) { throw "CeilingTier '$CeilingTier' is held; no release may name it." }
  if ($held -ccontains $Stage) { throw "Stage '$Stage' is held; nothing is published or promoted there." }
  if ($position -gt $ceiling) { throw "Stage '$Stage' is above the approved ceiling '$CeilingTier'; nothing is promoted." }
  return $position
}

function Test-BoltOnReleaseStageAboveCeiling {
  <#
  .SYNOPSIS
    Says whether a tier stage lies above the approved ceiling of a release.
  .DESCRIPTION
    The pipeline starts every stage after the one before it succeeds. A stage above the ceiling has
    nothing to do: the runner ends it quietly, promoting nothing, instead of failing it. This
    function only answers for a valid release: an unknown stage, an unknown ceiling and a held
    ceiling still throw, exactly as Assert-BoltOnReleaseStageAllowed does.
  .PARAMETER Stage
    The tier stage that is running.
  .PARAMETER CeilingTier
    The highest tier this release may reach.
  .PARAMETER ProductId
    The product being released. Optional; without it Production is held.
  .OUTPUTS
    System.Boolean. True when Stage is above CeilingTier.
  .EXAMPLE
    Test-BoltOnReleaseStageAboveCeiling -Stage Production -CeilingTier QA
  #>
  [CmdletBinding()]
  [OutputType([bool])]
  param(
    [Parameter(Mandatory)][string]$Stage,
    [Parameter(Mandatory)][AllowEmptyString()][string]$CeilingTier,
    [AllowEmptyString()][string]$ProductId
  )
  $tiers = @(Get-BoltOnReleaseTiers)
  $position = [Array]::IndexOf($tiers, $Stage)
  $ceiling = [Array]::IndexOf($tiers, $CeilingTier)
  if ($position -lt 0) { throw "Unknown stage '$Stage'." }
  if ($ceiling -lt 0) { throw "CeilingTier '$CeilingTier' is not one of: $($tiers -join ', '). Set the release variable CeilingTier to the tier Bill named." }
  if (@(Get-BoltOnReleaseHeldTiers -ProductId $ProductId) -ccontains $CeilingTier) { throw "CeilingTier '$CeilingTier' is held; no release may name it." }
  return ($position -gt $ceiling)
}

function Assert-BoltOnReleaseVersionTier {
  <#
  .SYNOPSIS
    Throws unless the product's version.json names this release version and a ceiling tier equal to CeilingTier.
  .DESCRIPTION
    Bill's decision of 2026-12-11: the committed version.json of a BoltOn carries a top-level string
    property "atapCeilingTier", the highest tier that version may be released to. The atap prefix keeps
    it clear of Nerdbank.GitVersioning's own keys. A release is refused when the file or the property is
    missing, when the value is not a releasable tier name (exact case; a held tier is never valid, and
    Production is held unless ProductId is admitted by Get-BoltOnReleaseProductionProducts), when it
    differs from the release variable CeilingTier, or when the file's "version" differs from
    ReleaseVersion.
  .PARAMETER ProductId
    The product being released. Optional; without it Production is held.
  .PARAMETER VersionJsonPath
    The version.json beside the product's project, in the tagged source.
  .PARAMETER CeilingTier
    The release variable CeilingTier.
  .PARAMETER ReleaseVersion
    The release variable ReleaseVersion.
  .OUTPUTS
    System.String. The tier named by version.json.
  .EXAMPLE
    Assert-BoltOnReleaseVersionTier -VersionJsonPath D:\src\Product\version.json -CeilingTier QA -ReleaseVersion 0.1.10
  #>
  [CmdletBinding()]
  [OutputType([string])]
  param(
    [Parameter(Mandatory)][string]$VersionJsonPath,
    [Parameter(Mandatory)][AllowEmptyString()][string]$CeilingTier,
    [Parameter(Mandatory)][AllowEmptyString()][string]$ReleaseVersion,
    [AllowEmptyString()][string]$ProductId
  )
  if (-not (Test-Path -LiteralPath $VersionJsonPath -PathType Leaf)) { throw "version.json '$VersionJsonPath' is missing; it must name the release ceiling tier." }
  try { $document = Get-Content -LiteralPath $VersionJsonPath -Raw -ErrorAction Stop | ConvertFrom-Json -AsHashtable -ErrorAction Stop }
  catch { throw "version.json '$VersionJsonPath' cannot be read as JSON: $($_.Exception.Message)" }
  if ($document -isnot [Collections.IDictionary]) { throw "version.json '$VersionJsonPath' is not a JSON object." }
  $names = @($document.Keys | Where-Object { $_ -ceq 'atapCeilingTier' })
  if ($names.Count -ne 1) { throw "version.json '$VersionJsonPath' has no ""atapCeilingTier"" property (exact case). Add the highest tier this version may be released to." }
  $tier = $document['atapCeilingTier']
  $held = @(Get-BoltOnReleaseHeldTiers -ProductId $ProductId)
  $tiers = @(Get-BoltOnReleaseTiers | Where-Object { $held -cnotcontains $_ })
  if ($tier -isnot [string] -or $tiers -cnotcontains $tier) { throw "version.json '$VersionJsonPath' names atapCeilingTier '$tier', which is not one of: $($tiers -join ', ')." }
  if ($tier -cne $CeilingTier) { throw "version.json names atapCeilingTier '$tier' but the release variable CeilingTier is '$CeilingTier'. They must be equal." }
  $version = $document['version']
  if ($version -isnot [string] -or $version -cne $ReleaseVersion) { throw "version.json names version '$version' but the release variable ReleaseVersion is '$ReleaseVersion'. They must be equal." }
  return $tier
}

function Get-BoltOnReleaseTimestampPolicy {
  <#
  .SYNOPSIS
    Returns the pinned RFC 3161 authority, its responder certificate pin, the tolerance and the clock limit.
  .DESCRIPTION
    ToleranceSeconds is decision A2 and A13 (+/- 2 seconds between genTime and the recorded SignTool window).
    MaximumClockOffsetSeconds is the preflight limit: signing is refused when this host's clock differs from
    the reference time source by more than that, so a drifting clock stops the release before any key use.
  .OUTPUTS
    PSCustomObject with Uri, ResponderSha256, ToleranceSeconds, MaximumClockOffsetSeconds, ReferenceTimeServer.
  .EXAMPLE
    (Get-BoltOnReleaseTimestampPolicy).Uri
  #>
  [CmdletBinding()]
  [OutputType([pscustomobject])]
  param()
  return [pscustomobject]@{
    Uri                       = [uri]'http://timestamp.digicert.com'
    ResponderSha256           = '2DA09DA7F4131F9FE72DB6C5E6E9C9656755AF043F1EA742CC0D2120E141EBFC'
    ToleranceSeconds          = 2.0
    MaximumClockOffsetSeconds = 1.0
    ReferenceTimeServer       = 'time.windows.com'
  }
}

function Get-BoltOnReleaseSignToolPins {
  <#
  .SYNOPSIS
    Returns the approved signtool.exe product versions and their SHA-256 pins.
  .DESCRIPTION
    Same table as Ace Deployment\BoltOnRelease\Resolve-ApprovedSignTool.ps1. An accident check: it stops a
    different or stale SignTool being used, nothing more.
  .OUTPUTS
    System.Collections.Hashtable from ProductVersion to SHA-256.
  .EXAMPLE
    (Get-BoltOnReleaseSignToolPins)['10.0.28000.2957']
  #>
  [CmdletBinding()]
  [OutputType([hashtable])]
  param()
  return @{
    '10.0.26100.9457' = '0D0189AF3356554A462C2A60D0D59F6006B68D743F5C0CC93C530B083706F075'
    '10.0.28000.2957' = 'C8AC2561B1E75031EE864CCA3FB2B4CD06630E3EEA42D86AB80A573BCF8B9472'
  }
}

function Get-BoltOnReleasePackLibraryPins {
  <#
  .SYNOPSIS
    Returns the SHA-256 pins of the pack library files under Plans\BoltOnPack.
  .DESCRIPTION
    The three library files are the byte-identical files that packed AIProxy 0.1.7 and 0.1.8. The pins
    catch an accidental edit: a deliberate change updates the pin in the same commit.
  .OUTPUTS
    System.Collections.Specialized.OrderedDictionary from file name to SHA-256.
  .EXAMPLE
    Get-BoltOnReleasePackLibraryPins
  #>
  [CmdletBinding()]
  [OutputType([System.Collections.Specialized.OrderedDictionary])]
  param()
  return [ordered]@{
    'Pack-CoordinatorReleaseCandidate.ps1' = 'B1BFD29532B96B15921D0693F3BD2528290119583361C24C0BE42EF2F29E84E2'
    'BoltOnManifest.ps1'                   = 'A027590CBAB01741F1907C8DED893E1075FF3508CF3660642B6E3C20EEE10B01'
    'CoordinatorBoltOnPublisherPolicy.ps1' = 'BA8647104326F93FE41D4D37BD1DF78DB16E871022866D008FF06449C5424F2F'
    'Probe-AIProxyDescriptor.ps1'          = '6A851CD35F0457F58D863240FCF980CBDBEA1A2C660AFC42708903C1DCB8120E'
  }
}

function Get-BoltOnReleaseSignToolArguments {
  <#
  .SYNOPSIS
    Returns the exact SignTool argument list for one file.
  .PARAMETER Thumbprint
    SHA-1 thumbprint of the admitted leaf in the machine store.
  .PARAMETER Path
    The file to sign.
  .OUTPUTS
    System.String[]
  .EXAMPLE
    Get-BoltOnReleaseSignToolArguments -Thumbprint $leaf -Path $dll
  #>
  [CmdletBinding()]
  [OutputType([string[]])]
  param(
    [Parameter(Mandatory)][ValidatePattern('\A[0-9A-F]{40}\z')][string]$Thumbprint,
    [Parameter(Mandatory)][ValidateNotNullOrEmpty()][string]$Path
  )
  $policy = Get-BoltOnReleaseTimestampPolicy
  return @('sign', '/sm', '/s', 'My', '/sha1', $Thumbprint, '/fd', 'SHA256', '/tr', $policy.Uri.OriginalString, '/td', 'SHA256', '/v', $Path)
}
