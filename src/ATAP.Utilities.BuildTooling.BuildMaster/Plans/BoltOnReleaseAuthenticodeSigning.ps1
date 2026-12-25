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
    PrivateDataFile, TargetFramework, EmbeddedSqlResourcePrefix, SectionPath, ProjectLockFiles, UploadStreams and Reason.
    ProjectLockFiles 'Product' passes NuGetLockFile as the global NuGetLockFilePath and builds the project alone
    (BuildProjectReferences=false). 'EachProject' is for a product with project references: its repository gives each
    project in the restore graph its own committed win-x64 lock file, so no global lock path is passed and the
    referenced projects are built.
    TargetFramework is the framework the product is built for. BuildOutputFolder is its folder under the artifacts
    bin\<project>\ folder: release_<TargetFramework>_win-x64 for a project that declares TargetFrameworks, and
    release_win-x64 for one that declares a single TargetFramework (the SDK artifacts layout leaves the framework out).
    EmbeddedSqlResourcePrefix is the manifest-resource prefix of each templates/*.sql embedded in the entry assembly.
    SectionPath, when set, is the product repository's committed boltOn section (section schema 2). Prepare freezes
    it into the approval request after checking it against this row and the payload, and the package uses it with
    the schema script hashes filled in. When it is null the runner writes the minimal section (no requires, shared
    assemblies, exports, imports or provisioning binding), as it does for AIProxy.
    UploadStreams lists the upload streams the BoltOn declares to Core (Bill's C5 option A). The package's boltOn section
    carries them as the optional member uploadStreams, in ordinal order; the member is left out when the list is empty,
    which means the BoltOn uploads nothing. A committed section must declare exactly the row's list. Core refuses
    activation for a stream it does not know, so the runner does not keep its own list of valid streams.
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
      TargetFramework     = 'net10.0-windows'
      BuildOutputFolder   = 'release_net10.0-windows_win-x64'
      EmbeddedSqlResourcePrefix = 'ATAP.Utilities.BoltOns.AIProxy.'
      SectionPath         = $null
      ProjectLockFiles    = 'Product'
      UploadStreams       = @('AISupervisorExchange')
      Reason              = $null
    }
    [pscustomobject]@{
      # Admitted for 0.1.3 (Bill, 2026-12-13: "the two 0.1.3 BoltOns should be released Through the BuildMaster BoltOn
      # release pipeline"). Consulting owns it. The Consulting leaf 49A8C6D1 signs the entry and the two Contracts
      # assemblies it ships and shares (the rule in Ace Deployment/BoltOnRelease/BoltOnSignerPolicy.ps1); the
      # Foundation-signed Interfaces is kept byte for byte.
      ProductId           = 'AceOutpost.BoltOn.CoordinatorCommunications'
      Status              = 'Admitted'
      Owner               = 'Consulting'
      Repository          = 'Ace'
      ProjectPath         = 'AceOutpost.BoltOn.CoordinatorCommunications/AceOutpost.BoltOn.CoordinatorCommunications.csproj'
      TestProjectPath     = 'AceOutpost.BoltOn.CoordinatorCommunications/tests/AceOutpost.BoltOn.CoordinatorCommunications.Tests/AceOutpost.BoltOn.CoordinatorCommunications.Tests.csproj'
      NuGetLockFile       = 'AceOutpost.BoltOn.CoordinatorCommunications/packages.win-x64.lock.json'
      TestFixtureRootVariable = $null
      EntryFile           = 'app/AceOutpost.BoltOn.CoordinatorCommunications.dll'
      SignedFiles         = @(
        'app/AceOutpost.BoltOn.CoordinationLifecycle.Contracts.dll'
        'app/AceOutpost.BoltOn.CoordinatorCommunications.Contracts.dll'
        'app/AceOutpost.BoltOn.CoordinatorCommunications.dll'
      )
      RetainedSignedFiles = @($foundationInterfaces)
      # The app/ members of the released 0.1.2 package, exactly. Everything else in the build output is host-provided.
      AppFiles            = @(
        'ATAP.Utilities.BoltOnFoundation.Interfaces.dll'
        'ATAP.Utilities.Sqlite.MigrationContract.dll'
        'AceOutpost.BoltOn.CoordinationLifecycle.Contracts.dll'
        'AceOutpost.BoltOn.CoordinationLifecycle.Contracts.pdb'
        'AceOutpost.BoltOn.CoordinatorCommunications.Contracts.dll'
        'AceOutpost.BoltOn.CoordinatorCommunications.Contracts.pdb'
        'AceOutpost.BoltOn.CoordinatorCommunications.deps.json'
        'AceOutpost.BoltOn.CoordinatorCommunications.dll'
        'AceOutpost.BoltOn.CoordinatorCommunications.pdb'
        'Microsoft.Data.Sqlite.dll'
        'Microsoft.EntityFrameworkCore.Abstractions.dll'
        'Microsoft.EntityFrameworkCore.Relational.dll'
        'Microsoft.EntityFrameworkCore.Sqlite.dll'
        'Microsoft.EntityFrameworkCore.dll'
        'Microsoft.Extensions.Caching.Abstractions.dll'
        'Microsoft.Extensions.Caching.Memory.dll'
        'Microsoft.Extensions.Configuration.Abstractions.dll'
        'Microsoft.Extensions.DependencyInjection.Abstractions.dll'
        'Microsoft.Extensions.DependencyInjection.dll'
        'Microsoft.Extensions.DependencyModel.dll'
        'Microsoft.Extensions.Logging.Abstractions.dll'
        'Microsoft.Extensions.Logging.dll'
        'Microsoft.Extensions.Options.dll'
        'Microsoft.Extensions.Primitives.dll'
        'SQLitePCLRaw.core.dll'
        'System.IO.Hashing.dll'
      )
      ProductCode         = 'atap-consulting.coordinator-communications'
      CatalogProductId    = '3dfbff4a-e472-4b83-bb7f-fd64e3b71ca8'
      DescriptorType      = 'AceOutpost.BoltOn.CoordinatorCommunications.CoordinatorCommunicationsBoltOnDescriptor'
      PrivateDataFile     = 'atap-consulting.coordinator-communications.Host.sqlite'
      TargetFramework     = 'net10.0'
      BuildOutputFolder   = 'release_win-x64'
      EmbeddedSqlResourcePrefix = 'Communications.Schema.'
      SectionPath         = 'Deployment/BoltOnRelease/Sections/Communications-boltOn-Final.json'
      ProjectLockFiles    = 'EachProject'
      UploadStreams       = @()
      Reason              = $null
    }
    [pscustomobject]@{
      # Admitted 2026-12-13: Bill, "the two 0.1.3 BoltOns should be released Through the BuildMaster BoltOn release
      # pipeline". The app/ list is the released, signed 0.1.2 manifest's (stream 9, Orchestrator-Admission-Facts.md).
      ProductId = 'AceOutpost.BoltOn.Orchestrator'; Status = 'Admitted'; Owner = 'Consulting'; Repository = 'Ace'
      ProjectPath = 'AceOutpost.BoltOn.Orchestrator/AceOutpost.BoltOn.Orchestrator.csproj'
      TestProjectPath = 'AceOutpost.BoltOn.Orchestrator/tests/AceOutpost.BoltOn.Orchestrator.UnitTests/AceOutpost.BoltOn.Orchestrator.UnitTests.csproj'
      NuGetLockFile = 'AceOutpost.BoltOn.Orchestrator/packages.win-x64.lock.json'; TestFixtureRootVariable = $null
      EntryFile = 'app/AceOutpost.BoltOn.Orchestrator.dll'
      SignedFiles = @('app/AceOutpost.BoltOn.Orchestrator.Contracts.dll', 'app/AceOutpost.BoltOn.Orchestrator.dll')
      RetainedSignedFiles = @($foundationInterfaces)
      AppFiles = @(
        'ATAP.Utilities.BoltOnFoundation.Interfaces.dll', 'ATAP.Utilities.Sqlite.MigrationContract.dll', 'AceOutpost.BoltOn.Orchestrator.Contracts.dll',
        'AceOutpost.BoltOn.Orchestrator.deps.json', 'AceOutpost.BoltOn.Orchestrator.dll', 'Microsoft.Data.Sqlite.dll',
        'Microsoft.EntityFrameworkCore.Abstractions.dll', 'Microsoft.EntityFrameworkCore.Relational.dll', 'Microsoft.EntityFrameworkCore.Sqlite.dll',
        'Microsoft.EntityFrameworkCore.dll', 'Microsoft.Extensions.Caching.Abstractions.dll', 'Microsoft.Extensions.Caching.Memory.dll',
        'Microsoft.Extensions.Configuration.Abstractions.dll', 'Microsoft.Extensions.DependencyInjection.Abstractions.dll', 'Microsoft.Extensions.DependencyInjection.dll',
        'Microsoft.Extensions.DependencyModel.dll', 'Microsoft.Extensions.Logging.Abstractions.dll', 'Microsoft.Extensions.Logging.dll',
        'Microsoft.Extensions.Options.dll', 'Microsoft.Extensions.Primitives.dll', 'SQLitePCLRaw.core.dll', 'System.IO.Hashing.dll')
      ProductCode = 'atap-consulting.coordinator-orchestrator'; CatalogProductId = 'f8706e39-837d-4e6f-9502-d9e09d837dfa'
      DescriptorType = 'AceOutpost.BoltOn.Orchestrator.OrchestratorBoltOnDescriptor'; PrivateDataFile = 'atap-consulting.coordinator-orchestrator.Host.sqlite'
      TargetFramework = 'net10.0'; BuildOutputFolder = 'release_win-x64'; EmbeddedSqlResourcePrefix = 'Orchestrator.Migrations.'; SectionPath = 'Deployment/BoltOnRelease/Sections/Orchestrator-boltOn-Final.json'; ProjectLockFiles = 'EachProject'; UploadStreams = @()
      Reason = $null
    }
    [pscustomobject]@{
      ProductId = 'AceOutpost.Installer'; Status = 'NotAdmitted'; Owner = 'Consulting'; Repository = 'Ace'
      ProjectPath = 'AceOutpost.DeveloperInstaller/AceOutpost.DeveloperInstaller.csproj'; TestProjectPath = $null; NuGetLockFile = $null; TestFixtureRootVariable = $null
      EntryFile = 'app/AceOutpost.DeveloperInstaller.exe'; SignedFiles = @(); RetainedSignedFiles = @(); AppFiles = @()
      ProductCode = $null; CatalogProductId = $null; DescriptorType = $null; PrivateDataFile = $null
      TargetFramework = $null; BuildOutputFolder = $null; EmbeddedSqlResourcePrefix = $null; SectionPath = $null; ProjectLockFiles = $null; UploadStreams = @()
      Reason = 'No committed publish, sign, pack or feed route exists for the Developer Installer; its pack script is uncommitted and was tested only synthetically.'
    }
  )
}

function Get-BoltOnReleaseLibraryRule {
  # The ATAP libraries that a BoltOn package may leave unmarked. The same data as UnmarkedOlderKey and UnmarkedUntil in
  # Ace Deployment/InstallerReleaseRules.ps1: BoltOnRelease-5Stage.Tests.ps1 compares the two, and Ace's tests compare
  # that file with the Installer. Change all three together.
  [ordered]@{
    # AIProxy still ships these with the older Foundation key. Remove a name when its library is signed again.
    UnmarkedOlderKey = @(
      'ATAP.Utilities.ETW.dll', 'ATAP.Utilities.Plugin.Interfaces.dll',
      'ATAP.Utilities.Secrets.BitwardenSecretsManager.dll', 'ATAP.Utilities.Secrets.BitwardenSecretsManager.Windows.dll',
      'ATAP.Utilities.Secrets.Enumerations.dll', 'ATAP.Utilities.Secrets.Interfaces.dll',
      'ATAP.Utilities.Secrets.Model.dll', 'ATAP.Utilities.Secrets.StringConstants.dll')
    # Signed with the current key, but not marked up to and including these releases. Get-BoltOnReleaseProduct adds the
    # file to RetainedSignedFiles for every later release.
    UnmarkedUntil    = [ordered]@{
      File = 'ATAP.Utilities.Sqlite.MigrationContract.dll'
      'atap-foundation.ai-proxy' = '0.1.24'
      'atap-consulting.coordinator-communications' = '0.2.1'
      'atap-consulting.coordinator-orchestrator' = '0.2.1'
    }
  }
}

function Get-BoltOnReleaseProduct {
  <#
  .SYNOPSIS
    Returns the admitted product row for ProductId, or throws.
  .DESCRIPTION
    With ReleaseVersion, RetainedSignedFiles is the list for that release: after the last unmarked release of
    Get-BoltOnReleaseLibraryRule it also holds ATAP.Utilities.Sqlite.MigrationContract.dll. The file is Foundation-signed
    in its NuGet package. Earlier releases keep the shorter list, so their approval requests can still be verified.
    Without ReleaseVersion the row is as in the table; the library check then refuses the files of a later release.
  .PARAMETER ProductId
    Exact, case-sensitive product id.
  .PARAMETER ReleaseVersion
    The release version. The runner and the independent verification must pass it.
  .OUTPUTS
    PSCustomObject (one row of Get-BoltOnReleaseProductRows).
  .EXAMPLE
    Get-BoltOnReleaseProduct -ProductId 'ATAP.Utilities.BoltOns.AIProxy' -ReleaseVersion '0.1.25'
  #>
  [CmdletBinding()]
  [OutputType([pscustomobject])]
  param(
    [Parameter(Mandatory)][ValidateNotNullOrEmpty()][string]$ProductId,
    [ValidateNotNullOrEmpty()][string]$ReleaseVersion
  )
  $rows = @(Get-BoltOnReleaseProductRows | Where-Object { $_.ProductId -ceq $ProductId })
  if ($rows.Count -ne 1) { throw "Product '$ProductId' is not a BoltOn release product. Known: $((Get-BoltOnReleaseProductRows).ProductId -join ', ')." }
  if ($rows[0].Status -cne 'Admitted') { throw "Product '$ProductId' is not admitted to the BoltOn release pipeline: $($rows[0].Reason)" }
  if ($PSBoundParameters.ContainsKey('ReleaseVersion')) {
    Assert-BoltOnReleaseVersionAllowed -ProductId $ProductId -ReleaseVersion $ReleaseVersion
    $until = (Get-BoltOnReleaseLibraryRule).UnmarkedUntil
    if ([version]$ReleaseVersion -gt [version]$until[$rows[0].ProductCode]) {
      $rows[0].RetainedSignedFiles = @($rows[0].RetainedSignedFiles) + "app/$($until.File)"
    }
  }
  return $rows[0]
}

function Test-BoltOnReleaseCoordinator02x {
  <#
  .SYNOPSIS
    Says whether this is a 0.2.x release of one of the two Coordinator BoltOns.
  .DESCRIPTION
    The one place that decides it. Such a release must pass the strict contract, dependency-range and migration
    checks (Assert-Coordinator020ReleaseSection), at Prepare, at every later stage and when the manifest is written.
    Communications and Orchestrator may have different patch numbers; the declared ranges and contract versions
    decide whether they fit together. No other product and no 0.3.0 qualifies.
  .PARAMETER ProductId
    Exact, case-sensitive product id.
  .PARAMETER ReleaseVersion
    The release version.
  .OUTPUTS
    System.Boolean
  .EXAMPLE
    Test-BoltOnReleaseCoordinator02x -ProductId 'AceOutpost.BoltOn.Orchestrator' -ReleaseVersion '0.2.1'
  #>
  [CmdletBinding()]
  [OutputType([bool])]
  param(
    [Parameter(Mandatory)][AllowEmptyString()][string]$ProductId,
    [Parameter(Mandatory)][AllowEmptyString()][string]$ReleaseVersion
  )
  return ($ReleaseVersion -cmatch '\A0\.2\.(?:0|[1-9][0-9]*)\z' -and
    $ProductId -cin 'AceOutpost.BoltOn.CoordinatorCommunications', 'AceOutpost.BoltOn.Orchestrator')
}

function Assert-BoltOnReleaseVersionAllowed {
  <#
  .SYNOPSIS
    Throws unless the version is 0.1.N, or 0.2.N for a Coordinator BoltOn.
  .PARAMETER ProductId
    Exact, case-sensitive product id.
  .PARAMETER ReleaseVersion
    The release version.
  .EXAMPLE
    Assert-BoltOnReleaseVersionAllowed -ProductId 'ATAP.Utilities.BoltOns.AIProxy' -ReleaseVersion '0.1.24'
  #>
  [CmdletBinding()]
  param(
    [Parameter(Mandatory)][AllowEmptyString()][string]$ProductId,
    [Parameter(Mandatory)][AllowEmptyString()][string]$ReleaseVersion
  )
  if ($ReleaseVersion -cmatch '\A0\.1\.(?:0|[1-9][0-9]*)\z') { return }
  if (Test-BoltOnReleaseCoordinator02x -ProductId $ProductId -ReleaseVersion $ReleaseVersion) { return }
  throw "Release version '$ReleaseVersion' is not allowed for '$ProductId'. Allowed: 0.1.N, and 0.2.N for the reviewed Coordinator products only."
}

function Assert-BoltOnReleaseRetainedUnchanged {
  <#
  .SYNOPSIS
    Throws unless every retained signed file about to be packed has the hash frozen at Prepare.
  .DESCRIPTION
    Prepare checks who signed each retained file (Test-BoltOnReleaseRetainedFile) and freezes its hash in the
    approval request. This is the matching check on the bytes that go into the package.
  .PARAMETER RetainedPaths
    The product row's RetainedSignedFiles.
  .PARAMETER Inventory
    The approval request's inventory rows (path, sha256).
  .PARAMETER Payload
    Dictionary from payload path to the bytes about to be packed.
  .EXAMPLE
    Assert-BoltOnReleaseRetainedUnchanged -RetainedPaths $product.RetainedSignedFiles -Inventory $request.inventory -Payload $payload
  #>
  [CmdletBinding()]
  param(
    [Parameter(Mandatory)][AllowEmptyCollection()][string[]]$RetainedPaths,
    [Parameter(Mandatory)][object[]]$Inventory,
    [Parameter(Mandatory)][Collections.IDictionary]$Payload
  )
  foreach ($retained in $RetainedPaths) {
    $frozen = @($Inventory | Where-Object { $_.path -ceq $retained })
    if ($frozen.Count -ne 1 -or $null -eq $Payload[$retained]) { throw "Retained file '$retained' is not in the approval request and the payload exactly once." }
    $actual = [Convert]::ToHexString([Security.Cryptography.SHA256]::HashData([byte[]]$Payload[$retained]))
    if ([string]$frozen[0].sha256 -cne $actual) { throw "Retained file '$retained' changed since Prepare." }
  }
}

function Assert-BoltOnReleaseUploadStreamList {
  <#
  .SYNOPSIS
    Throws unless a list of upload stream names is well formed.
  .DESCRIPTION
    At most 16 names. Each is a string of an upper-case letter followed by up to 63 letters or digits (exact case; the contract in Outpost-Core\C5-uploadStreams-Contract-Proposal.md). No name may
    repeat, and the list must be in ordinal order, so the manifest bytes do not depend on how the list was written.
    An empty list is valid here; a committed section refuses an empty array separately.
  .PARAMETER Streams
    The names.
  .PARAMETER Label
    Where the list came from, for the error message.
  .EXAMPLE
    Assert-BoltOnReleaseUploadStreamList -Streams @('AISupervisorExchange') -Label 'The product row'
  #>
  [CmdletBinding()]
  param(
    [Parameter(Mandatory)][AllowEmptyCollection()][object[]]$Streams,
    [Parameter(Mandatory)][string]$Label
  )
  if ($Streams.Count -gt 16) { throw "$Label declares $($Streams.Count) upload streams; at most 16 are allowed." }
  foreach ($name in $Streams) {
    if ($name -isnot [string] -or $name -cnotmatch '\A[A-Z][A-Za-z0-9]{0,63}\z') { throw "$Label has upload stream '$name', which is not a name of an upper-case letter followed by up to 63 letters or digits." }
  }
  $unique = [Collections.Generic.HashSet[string]]::new([string[]]$Streams, [StringComparer]::Ordinal)
  if ($unique.Count -ne $Streams.Count) { throw "$Label lists an upload stream more than once: $($Streams -join ', ')." }
  $sorted = [string[]]$Streams.Clone(); [Array]::Sort($sorted, [StringComparer]::Ordinal)
  if (($sorted -join "`n") -cne ($Streams -join "`n")) { throw "$Label must list its upload streams in ordinal order: $($sorted -join ', ')." }
}

function Get-BoltOnReleaseUploadStreams {
  <#
  .SYNOPSIS
    Returns the product row's upload streams, checked; an empty array when the BoltOn declares none.
  .PARAMETER Product
    The product row (Get-BoltOnReleaseProduct).
  .OUTPUTS
    System.String[]
  .EXAMPLE
    @(Get-BoltOnReleaseUploadStreams -Product (Get-BoltOnReleaseProduct -ProductId 'ATAP.Utilities.BoltOns.AIProxy'))
  #>
  [CmdletBinding()]
  [OutputType([string[]])]
  param([Parameter(Mandatory)]$Product)
  $property = $Product.PSObject.Properties['UploadStreams']
  $streams = @(if ($null -ne $property -and $null -ne $property.Value) { $property.Value })
  Assert-BoltOnReleaseUploadStreamList -Streams $streams -Label "The product row of '$($Product.ProductId)'"
  return [string[]]$streams
}

function Resolve-BoltOnReleaseSection {
  <#
  .SYNOPSIS
    Checks a product's committed boltOn section against its product row and payload, and returns it with the schema
    script hashes filled in.
  .DESCRIPTION
    Used for a product whose row names a SectionPath. The section must be section schema 2 with exactly the eleven
    members the schema-3 manifest carries, plus the optional uploadStreams. uploadStreams, when present, is a
    non-empty JSON array equal to the row's UploadStreams (Get-BoltOnReleaseUploadStreams); it must be present when the
    row lists streams and absent when it lists none. Its identity must equal the product row. It must have one private store,
    the row's PrivateDataFile, whose schemaScripts name exactly the payload's templates/*.sql (in the declared run
    order). A declared script hash must equal the payload's. Every shared assembly must be a payload member. The
    consents list must be empty, because the runner packs no consent terms and the descriptor check requires none.
    Fails closed on anything else.
  .PARAMETER Section
    The section as an ordered dictionary (ConvertFrom-Json -AsHashtable).
  .PARAMETER Product
    The product row (Get-BoltOnReleaseProduct).
  .PARAMETER PayloadHashes
    Dictionary of payload member path to its SHA-256 (upper-case hex), for every payload member.
  .OUTPUTS
    System.Collections.Specialized.OrderedDictionary: the section in canonical member order, each schema script as
    path and sha256.
  .EXAMPLE
    Resolve-BoltOnReleaseSection -Section $section -Product $product -PayloadHashes $hashes
  #>
  [CmdletBinding()]
  [OutputType([System.Collections.Specialized.OrderedDictionary])]
  param(
    [Parameter(Mandatory)][Collections.IDictionary]$Section,
    [Parameter(Mandatory)]$Product,
    [Parameter(Mandatory)][Collections.IDictionary]$PayloadHashes
  )
  $members = 'schemaVersion', 'productCode', 'catalogProductId', 'entryAssembly', 'descriptorType', 'privateData',
    'requires', 'sharedAssemblies', 'exports', 'imports', 'consents'
  $optional = @('uploadStreams')
  $keys = @($Section.Keys)
  if (@($members | Where-Object { $keys -cnotcontains $_ }).Count -or @($keys | Where-Object { $members -cnotcontains $_ -and $optional -cnotcontains $_ }).Count) {
    throw "The boltOn section must have exactly these members: $($members -join ', '), and optionally $($optional -join ', '). It has: $($keys -join ', ')."
  }
  $rowStreams = @(Get-BoltOnReleaseUploadStreams -Product $Product)
  $streams = $null
  if ($keys -ccontains 'uploadStreams') {
    $declared = $Section['uploadStreams']
    if ($null -eq $declared -or $declared -is [string] -or $declared -is [Collections.IDictionary] -or $declared -isnot [Collections.IEnumerable]) { throw "The boltOn section's uploadStreams must be a JSON array." }
    $streams = @($declared)
    if ($streams.Count -eq 0) { throw "The boltOn section's uploadStreams is empty. Leave the member out when the BoltOn uploads nothing." }
    Assert-BoltOnReleaseUploadStreamList -Streams $streams -Label 'The boltOn section'
    if (($streams -join "`n") -cne ($rowStreams -join "`n")) { throw "The boltOn section's uploadStreams ($($streams -join ', ')) differ from the product row ($($rowStreams -join ', '))." }
  } elseif ($rowStreams.Count) {
    throw "The product row lists upload streams ($($rowStreams -join ', ')) but the boltOn section has no uploadStreams."
  }
  if (($Section['schemaVersion'] -isnot [long] -and $Section['schemaVersion'] -isnot [int]) -or $Section['schemaVersion'] -ne 2) { throw 'The boltOn section must be section schema 2.' }
  foreach ($pair in @(@('productCode', $Product.ProductCode), @('catalogProductId', $Product.CatalogProductId), @('entryAssembly', $Product.EntryFile), @('descriptorType', $Product.DescriptorType))) {
    if ($Section[$pair[0]] -isnot [string] -or $Section[$pair[0]] -cne $pair[1]) { throw "The boltOn section's $($pair[0]) '$($Section[$pair[0]])' differs from the product row ('$($pair[1])')." }
  }
  foreach ($list in 'privateData', 'requires', 'sharedAssemblies', 'exports', 'imports', 'consents') {
    if ($null -eq $Section[$list] -or $Section[$list] -is [string] -or $Section[$list] -is [Collections.IDictionary] -or $Section[$list] -isnot [Collections.IEnumerable]) { throw "The boltOn section's $list must be a JSON array." }
  }
  if (@($Section['consents']).Count -ne 0) { throw 'The boltOn section declares consents; this route packs no consent terms.' }
  $stores = @($Section['privateData'])
  if ($stores.Count -ne 1 -or $stores[0] -isnot [Collections.IDictionary] -or $stores[0]['file'] -cne $Product.PrivateDataFile) { throw "The boltOn section must declare exactly one private store, '$($Product.PrivateDataFile)'." }
  $storeKeys = @($stores[0].Keys)
  if (@($storeKeys | Where-Object { $_ -cnotin 'file', 'schemaScripts', 'provisioningBinding' }).Count -or $storeKeys -cnotcontains 'schemaScripts') { throw "The private store has members other than file, schemaScripts and provisioningBinding, or no schemaScripts: $($storeKeys -join ', ')." }
  if ($storeKeys -ccontains 'provisioningBinding' -and ($stores[0]['provisioningBinding'] -isnot [string] -or $stores[0]['provisioningBinding'] -cnotmatch '\A[A-Za-z_][A-Za-z0-9_]{0,127}\z')) { throw 'The provisioningBinding is not an identifier.' }
  $templates = @($PayloadHashes.Keys | Where-Object { ([string]$_).StartsWith('templates/', [StringComparison]::Ordinal) })
  $filled = [Collections.Generic.List[object]]::new()
  foreach ($script in @($stores[0]['schemaScripts'])) {
    if ($script -isnot [Collections.IDictionary] -or @($script.Keys | Where-Object { $_ -cnotin 'path', 'sha256' }).Count -or $script['path'] -isnot [string]) { throw 'Each schema script must be an object with path and an optional sha256.' }
    $path = $script['path']
    if (-not $path.StartsWith('templates/', [StringComparison]::Ordinal) -or -not $PayloadHashes.Contains($path)) { throw "Schema script '$path' is not a templates/ member of the payload." }
    if (@($filled | Where-Object { $_.path -ceq $path }).Count) { throw "Schema script '$path' is listed twice." }
    if ($script.Contains('sha256') -and $script['sha256'] -cne $PayloadHashes[$path]) { throw "Schema script '$path' declares a hash that differs from the payload." }
    $filled.Add([ordered]@{ path = $path; sha256 = [string]$PayloadHashes[$path] })
  }
  $declared = [Collections.Generic.HashSet[string]]::new([string[]]@($filled | ForEach-Object { $_.path }), [StringComparer]::Ordinal)
  if ($filled.Count -eq 0 -or -not $declared.SetEquals([string[]]$templates)) { throw "The schema scripts ($(@($filled | ForEach-Object { $_.path }) -join ', ')) differ from the payload's templates ($($templates -join ', '))." }
  foreach ($shared in @($Section['sharedAssemblies'])) {
    if ($shared -isnot [Collections.IDictionary] -or $shared['path'] -isnot [string] -or -not $PayloadHashes.Contains($shared['path'])) { throw "Shared assembly '$($shared['path'])' is not a payload member." }
  }
  $store = [ordered]@{ file = $stores[0]['file']; schemaScripts = $filled.ToArray() }
  if ($storeKeys -ccontains 'provisioningBinding') { $store['provisioningBinding'] = $stores[0]['provisioningBinding'] }
  $result = [ordered]@{}
  foreach ($m in $members) { $result[$m] = ($m -ceq 'privateData') ? @($store) : $Section[$m] }
  foreach ($list in 'requires', 'sharedAssemblies', 'exports', 'imports', 'consents') { $result[$list] = @($result[$list]) }
  if ($null -ne $streams) { $result['uploadStreams'] = [string[]]$streams }
  return $result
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
    ("Production, change pipeline") admits the AIProxy route. Bill's decision of 2026-12-13
    ("Communications & orchestrator should be admitted to production") admits the Coordinator
    Communications and Orchestrator routes. Adding a product id to this list is a reviewed change to this
    file and needs Bill's decision for that product.
  .OUTPUTS
    System.String[]
  .EXAMPLE
    Get-BoltOnReleaseProductionProducts
  #>
  [CmdletBinding()]
  [OutputType([string[]])]
  param()
  return @('ATAP.Utilities.BoltOns.AIProxy', 'AceOutpost.BoltOn.CoordinatorCommunications', 'AceOutpost.BoltOn.Orchestrator')
}

function Get-BoltOnReleaseSourceInputPaths {
  <#
  .SYNOPSIS
    Returns the repository-relative paths whose committed bytes a BoltOn release builds from.
  .DESCRIPTION
    The Prepare stage refuses a release while any of these paths has uncommitted or untracked changes. They are:
    - the folder of every project in the ProjectReference closure of the product and of its test project (the
      Contracts projects included);
    - the product's section file and NuGet lock file, when it has them;
    - every file those projects bring in by an explicit <Import Project="..."/>, transitively (SDK imports skipped);
    - the MSBuild and SDK inputs that apply to those projects: Directory.Build.props, Directory.Build.targets,
      Directory.Packages.props, global.json, NuGet.config and .editorconfig at the repository root and in every
      folder between the root and each project, whether or not they exist yet (a new untracked one changes the
      build too);
    - the pipeline files (src/ATAP.Utilities.BuildTooling.BuildMaster/Plans). This pathspec only matters for a
      product whose repository is ATAP.Utilities; in another repository it matches nothing.
    A ProjectReference or Import outside the repository is refused, as is an Import whose path uses an MSBuild
    property, item or wildcard, or names a missing file.
  .PARAMETER SourceRoot
    The product repository's committed worktree.
  .PARAMETER Product
    One row from Get-BoltOnReleaseProduct.
  .OUTPUTS
    System.String[] (ordinal-sorted, '/' separated)
  .EXAMPLE
    Get-BoltOnReleaseSourceInputPaths -SourceRoot D:\ATAPArtifacts\FrozenWorktrees\BoltOnRelease-Ace-60f9412 -Product (Get-BoltOnReleaseProduct -ProductId 'AceOutpost.BoltOn.Orchestrator')
  #>
  [CmdletBinding()]
  [OutputType([string[]])]
  param([Parameter(Mandatory)][string]$SourceRoot, [Parameter(Mandatory)][object]$Product)
  $root = [IO.Path]::GetFullPath($SourceRoot).TrimEnd('\', '/')
  $paths = [Collections.Generic.SortedSet[string]]::new([StringComparer]::Ordinal)
  $folders = [Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
  $seen = [Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
  $pending = [Collections.Generic.Queue[string]]::new()
  function Get-ProductValue([string]$Name) { $property = $Product.PSObject.Properties[$Name]; if ($null -eq $property) { $null } else { [string]$property.Value } }
  foreach ($start in @((Get-ProductValue 'ProjectPath'), (Get-ProductValue 'TestProjectPath'))) {
    if (-not [string]::IsNullOrEmpty($start)) { $pending.Enqueue([IO.Path]::GetFullPath((Join-Path $root $start))) }
  }
  function ConvertTo-RepositoryPath([string]$Full) {
    if (-not $Full.StartsWith("$root\", [StringComparison]::OrdinalIgnoreCase)) { throw "Release input '$Full' is outside the repository '$root'." }
    $Full.Substring($root.Length + 1).Replace('\', '/')
  }
  # DC-1: follow explicit <Import Project="..."/> in each project and, transitively, in each imported file. An SDK
  # import (Sdk attribute) is skipped; a Project value with an MSBuild property or item reference cannot be resolved
  # here and is refused, as is one outside the repository or missing.
  $importsSeen = [Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
  function Add-ImportClosure([string]$File, [xml]$Xml) {
    foreach ($import in @($Xml.SelectNodes('//*[local-name()="Import"]'))) {
      if ($import.HasAttribute('Sdk')) { continue }
      $project = $import.GetAttribute('Project')
      if ([string]::IsNullOrWhiteSpace($project)) { throw "An Import without Project in '$(ConvertTo-RepositoryPath $File)'." }
      if ($project -match '[$@%]\(' -or $project -match '[*?]') { throw "Import '$project' in '$(ConvertTo-RepositoryPath $File)' uses a property, item or wildcard and cannot be resolved; the release refuses it." }
      $full = [IO.Path]::GetFullPath((Join-Path (Split-Path -Parent $File) $project.Replace('\', [IO.Path]::DirectorySeparatorChar)))
      $relative = ConvertTo-RepositoryPath $full
      if (-not (Test-Path -LiteralPath $full -PathType Leaf)) { throw "Imported file is absent: $relative" }
      $null = $paths.Add($relative)
      if ($importsSeen.Add($full)) { Add-ImportClosure -File $full -Xml ([xml](Get-Content -LiteralPath $full -Raw)) }
    }
  }
  while ($pending.Count) {
    $csproj = $pending.Dequeue()
    if (-not $seen.Add($csproj)) { continue }
    $relative = ConvertTo-RepositoryPath $csproj
    if (-not (Test-Path -LiteralPath $csproj -PathType Leaf)) { throw "Referenced project is absent: $relative" }
    $folder = Split-Path -Parent $relative
    if ([string]::IsNullOrEmpty($folder)) { throw "Project '$relative' is at the repository root; its folder would cover the whole repository." }
    $null = $folders.Add($folder.Replace('\', '/'))
    $xml = [xml](Get-Content -LiteralPath $csproj -Raw)
    foreach ($reference in @($xml.SelectNodes('//*[local-name()="ProjectReference"]/@Include'))) {
      $pending.Enqueue([IO.Path]::GetFullPath((Join-Path (Split-Path -Parent $csproj) $reference.Value.Replace('\', [IO.Path]::DirectorySeparatorChar))))
    }
    Add-ImportClosure -File $csproj -Xml $xml
  }
  $buildInputs = @('Directory.Build.props', 'Directory.Build.targets', 'Directory.Packages.props', 'global.json', 'NuGet.config', '.editorconfig')
  foreach ($name in $buildInputs) { $null = $paths.Add($name) }
  foreach ($folder in $folders) {
    $null = $paths.Add($folder)
    $parts = $folder.Split('/')
    for ($i = 1; $i -lt $parts.Count; $i++) {
      $ancestor = ($parts[0..($i - 1)] -join '/')
      foreach ($name in $buildInputs) { $null = $paths.Add("$ancestor/$name") }
    }
  }
  foreach ($extra in @((Get-ProductValue 'SectionPath'), (Get-ProductValue 'NuGetLockFile'))) {
    if (-not [string]::IsNullOrEmpty($extra)) { $null = $paths.Add((ConvertTo-RepositoryPath ([IO.Path]::GetFullPath((Join-Path $root $extra))))) }
  }
  $null = $paths.Add('src/ATAP.Utilities.BuildTooling.BuildMaster/Plans')
  return [string[]]@($paths)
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
    property "tier", the highest tier that version may be released to (SC-0606 restored this name; the
    former prefixed name is refused). A release is refused when the file or the property is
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
  $names = @($document.Keys | Where-Object { $_ -ceq 'tier' })
  if ($names.Count -ne 1) { throw "version.json '$VersionJsonPath' has no ""tier"" property (exact case). Add the highest tier this version may be released to." }
  $tier = $document['tier']
  $held = @(Get-BoltOnReleaseHeldTiers -ProductId $ProductId)
  $tiers = @(Get-BoltOnReleaseTiers | Where-Object { $held -cnotcontains $_ })
  if ($tier -isnot [string] -or $tiers -cnotcontains $tier) { throw "version.json '$VersionJsonPath' names tier '$tier', which is not one of: $($tiers -join ', ')." }
  if ($tier -cne $CeilingTier) { throw "version.json names tier '$tier' but the release variable CeilingTier is '$CeilingTier'. They must be equal." }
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
    The library files are the byte-identical files that packed AIProxy 0.1.7 and 0.1.8, except BoltOnManifest.ps1,
    which since the uploadStreams change also accepts and checks the optional boltOn member uploadStreams, and
    CoordinatorBoltOnPublisherPolicy.ps1. Both accept 0.2.x Coordinator releases with any Interfaces file that the
    runner admitted by its signature. The pins catch an accidental edit: a deliberate change updates the pin in the
    same commit.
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
    'BoltOnManifest.ps1'                   = '8BF5B4277AC44040340D52D57A519FDBDFC799B104F38B8A7D6790471E43CAC1'
    'CoordinatorBoltOnPublisherPolicy.ps1' = '5A00EC34FDA93809B44E55DBACDBF00D3552D78E6274EF4FEFB10621C432E617'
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
