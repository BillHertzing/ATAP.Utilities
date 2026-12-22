#Requires -Version 7.0

function Get-CoordinatorFoundationMember {
  [ordered]@{
    path = 'app/ATAP.Utilities.BoltOnFoundation.Interfaces.dll'
    sizeBytes = 27080
    checksumSha256 = '4C4607C8DF4E46BAE74171C7D425DFCCE05A05F744D2273443EA9903DF4A37EE'
    packageId = 'ATAP.Utilities.BoltOnFoundation.Interfaces'
    packageVersion = '0.1.2'
    packageSha256 = 'E06F32384F8CD55B4C4BB3270DB92E316B26DF2888A2C178AF4F0542C01BCCBA'
    sourceMember = 'lib/net10.0/ATAP.Utilities.BoltOnFoundation.Interfaces.dll'
    role = 'PreservedFoundationDependency'
    leaf = 'E4FBCB6F52DA5BF995F8B641DEDACEB3B7DB8B32B77C70C3C8C69F7689BB766B'
    issuer = '62137AA09ACCB7985ACA708983623C6EB4FCB0C41527BB6773305769F3B29163'
    root = 'F6069AFD83DA38B353BC2C94F9B26AAE6C685065D6136E5A18E613585650E7E6'
    timestampProtocol = 'RFC3161-SHA256'
    timestampUtc = '2026-12-03T14:06:53Z'
    timestampPolicyOid = '2.16.840.1.114412.7.1'
    timestampCertificateSha256 = '2DA09DA7F4131F9FE72DB6C5E6E9C9656755AF043F1EA742CC0D2120E141EBFC'
    timestampIssuer = 'CA0B1554ECD901EA19DCAD8749E9F2648C8D6DFCEA1ADD9D2C2109415BB82CCD'
    timestampRoot = '552F7BDCF1A7AF9E6CE672017F4F12ABF77240C78E761AC203D1D9D20AC89988'
    timestampTokenSha256 = '7B1E6A1001E8927F1143F0A1AE5CDAFCE68EA9E87F42ED39D34AFD733B2EBE6E'
  }
}

function Get-CoordinatorProductPolicy {
  param([string]$ProductId)

  $communications = 'AceOutpost.BoltOn.CoordinatorCommunications'
  $orchestrator = 'AceOutpost.BoltOn.Orchestrator'
  $providerContracts = @(
    'AceOutpost.BoltOn.CoordinatorCommunications.Contracts'
    'AceOutpost.BoltOn.CoordinationLifecycle.Contracts'
  )
  $providerTypes = @('ICoordinatorCommunicationsBo2Provider', 'ICoordinatorLifecycleTransportProvider')
  $providerCode = 'atap-consulting.coordinator-communications'
  $providerPaths = @($providerContracts | ForEach-Object { "app/$_.dll" })
  $entry = "app/$ProductId.dll"
  switch -CaseSensitive ($ProductId) {
    $communications {
      return @{
        productId = $communications
        code = $providerCode
        catalog = '3dfbff4a-e472-4b83-bb7f-fd64e3b71ca8'
        entry = $entry
        owned = @($entry) + $providerPaths
        forbiddenContracts = @()
        store = "$providerCode.Host.sqlite"
        binding = 'CommunicationsProvisioning'
        scripts = @('templates/V0001__Communications_Tables.sql', 'templates/V0002__Communications_Seed.sql')
        exports = @(
          @{ contractAssembly = $providerContracts[0]; type = "$($providerContracts[0]).ICoordinatorCommunicationsService"; name = 'default' }
          @{ contractAssembly = $providerContracts[0]; type = "$($providerContracts[0]).$($providerTypes[0])"; name = 'default' }
          @{ contractAssembly = $providerContracts[1]; type = "$($providerContracts[1]).$($providerTypes[1])"; name = 'default' }
        )
        provider = $null
      }
    }
    $orchestrator {
      $code = 'atap-consulting.coordinator-orchestrator'
      return @{
        productId = $orchestrator
        code = $code
        catalog = 'f8706e39-837d-4e6f-9502-d9e09d837dfa'
        entry = $entry
        owned = @($entry, "app/$orchestrator.Contracts.dll")
        forbiddenContracts = @($providerContracts | ForEach-Object { "$_.dll" })
        store = "$code.Host.sqlite"
        binding = $null
        scripts = @('templates/V0001__Orchestrator_Tables.sql', 'templates/V0002__Orchestrator_Seed.sql')
        exports = @()
        provider = @{
          productId = $communications; productCode = $providerCode
          memberPaths = $providerPaths
          imports = @(for ($index = 0; $index -lt $providerContracts.Count; $index++) {
            @{
              productCode = $providerCode; contractAssembly = $providerContracts[$index]; contractVersion = '0.1.0'
              type = "$($providerContracts[$index]).$($providerTypes[$index])"; name = 'default'; required = $true
            }
          })
        }
      }
    }
    default { throw 'The explicit Coordinator route requires an exact supported product ID.' }
  }
}

function Assert-CoordinatorExactFields {
  param([System.Collections.IDictionary]$Actual, [System.Collections.IDictionary]$Expected, [string]$Label)

  if ($null -eq $Actual -or $Actual.Count -ne $Expected.Count) { throw "$Label has missing or unexpected fields." }
  foreach ($key in $Expected.Keys) {
    if ($key -cnotin $Actual.Keys -or $Actual[$key] -cne $Expected[$key]) { throw "$Label differs at $key." }
  }
}

function Get-Coordinator020ProductPolicy {
  param([string]$ProductId)

  # Keep Get-CoordinatorProductPolicy unchanged for the archived 0.1.x candidate protocol.
  $policy = Get-CoordinatorProductPolicy $ProductId
  if ($null -eq $policy.provider) {
    $policy.scriptHashes = @(
      '61B79417C8CC7CAF6874083EBF854FFBA41C02ADFBE4E3F2D0B38054A9F4E85E',
      '801AD22F1C8A8DA14934CEC8D12DE04CC8AE9E5E6A051BE1C5C548FAB69A9050'
    )
    $policy.shared = @(
      @{ name = 'AceOutpost.BoltOn.CoordinatorCommunications.Contracts'; path = 'app/AceOutpost.BoltOn.CoordinatorCommunications.Contracts.dll'; version = '0.2.0'; compatibleFrom = '0.2.0' },
      @{ name = 'AceOutpost.BoltOn.CoordinationLifecycle.Contracts'; path = 'app/AceOutpost.BoltOn.CoordinationLifecycle.Contracts.dll'; version = '0.1.0'; compatibleFrom = '0.1.0' }
    )
    $policy.requires = @()
    $policy.imports = @()
  } else {
    $policy.scripts += 'templates/V0003__Orchestrator_Exercise.sql'
    $policy.scriptHashes = @(
      '08569BCB2AA24FE822315DE008BAA38B4311D08589E5F289E7E12729682C7A40',
      'BB0E50390699F0F84EE192350D793E8753FB1726A5E7BE29212EB8CAA1125842',
      'CF8BBD9EEF00F3C25D9D3FD8B649D67718DF2A3F29C4BC9FFF0006DDA330CCED'
    )
    # Orchestrator.Contracts is an owned private assembly, not a host-shared export.
    $policy.shared = @()
    $policy.requires = @(@{ productCode = $policy.provider.productCode; range = '[0.2.0,0.3.0)' })
    $policy.provider.imports[0].contractVersion = '0.2.0'
    $policy.imports = $policy.provider.imports
  }
  return $policy
}

function Assert-Coordinator020ReleaseSection {
  param([string]$ProductId, [System.Collections.IDictionary]$Section, [object[]]$Rows)

  $policy = Get-Coordinator020ProductPolicy $ProductId
  $store = @($Section.privateData)
  $binding = if ($store.Count -eq 1 -and $store[0].Contains('provisioningBinding')) { $store[0].provisioningBinding }
  if ($Section.productCode -cne $policy.code -or $Section.catalogProductId -cne $policy.catalog -or
      $Section.entryAssembly -cne $policy.entry -or $store.Count -ne 1 -or
      $store[0].file -cne $policy.store -or $binding -cne $policy.binding -or
      @($Section.consents).Count -ne 0 -or $Section.Contains('uploadStreams')) {
    throw 'Coordinator 0.2.0 section identity, store or consent differs.'
  }
  $index = Get-CoordinatorPayloadIndex $Rows $policy -FoundationBySignature
  $scripts = @($Section.privateData[0].schemaScripts)
  if ($scripts.Count -ne $policy.scripts.Count) { throw 'Coordinator 0.2.0 requires the exact historical migration chain.' }
  for ($i = 0; $i -lt $scripts.Count; $i++) {
    $path = $policy.scripts[$i]
    Assert-CoordinatorExactFields $scripts[$i] @{ path = $path; sha256 = $policy.scriptHashes[$i] } 'Coordinator 0.2.0 migration'
    if (-not $index.ContainsKey($path) -or $index[$path].path -cne $path -or $index[$path].checksumSha256 -cne $policy.scriptHashes[$i]) {
      throw 'Coordinator 0.2.0 migration payload hash differs.'
    }
  }
  if (@($Rows | Where-Object { $_.path.StartsWith('templates/', [StringComparison]::Ordinal) }).Count -ne $scripts.Count) {
    throw 'Coordinator 0.2.0 contains an unexpected migration payload.'
  }
  foreach ($shape in @(
      @{ field = 'requires'; expected = $policy.requires }, @{ field = 'sharedAssemblies'; expected = $policy.shared },
      @{ field = 'exports'; expected = $policy.exports }, @{ field = 'imports'; expected = $policy.imports })) {
    $actual = @($Section[$shape.field])
    if ($actual.Count -ne $shape.expected.Count) { throw "Coordinator 0.2.0 $($shape.field) count differs." }
    for ($i = 0; $i -lt $actual.Count; $i++) {
      Assert-CoordinatorExactFields $actual[$i] $shape.expected[$i] "Coordinator 0.2.0 $($shape.field)"
    }
  }
}

function Get-CoordinatorUtc {
  param([string]$Text)

  if ($Text -cnotmatch '\A[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}Z\z') {
    throw 'An exact UTC timestamp is required.'
  }
  [DateTimeOffset]::ParseExact($Text, "yyyy-MM-dd'T'HH:mm:ss'Z'", [Globalization.CultureInfo]::InvariantCulture,
    [Globalization.DateTimeStyles]::AssumeUniversal)
}

function Assert-CoordinatorTimestampPolicy {
  param([System.Collections.IDictionary]$Policy)

  $keys = @('leaf','issuer','root','timestampCertificateSha256','timestampIssuer','timestampRoot',
    'timestampPolicyOid','earliestUtc','latestUtc')
  if ($null -eq $Policy -or $Policy.Count -ne $keys.Count -or @($Policy.Keys | Where-Object { $_ -cnotin $keys }).Count) {
    throw 'The authenticated fixture timestamp policy is incomplete.'
  }
  foreach ($key in $keys[0..5]) {
    if ($Policy[$key] -cnotmatch '\A[0-9A-F]{64}\z') { throw "Malformed policy digest: $key." }
  }
  if ($Policy.timestampPolicyOid -cnotmatch '\A[0-9]+(?:\.[0-9]+)+\z' -or
      (Get-CoordinatorUtc $Policy.earliestUtc) -gt (Get-CoordinatorUtc $Policy.latestUtc)) {
    throw 'The authenticated fixture TSA policy or timestamp window is invalid.'
  }
}

function Assert-CoordinatorOwnedSignature {
  param([System.Collections.IDictionary]$Evidence, [System.Collections.IDictionary]$Policy,
    [System.Collections.IDictionary]$Row)

  $expected = [ordered]@{
    path = $Row.path; sizeBytes = $Row.sizeBytes; checksumSha256 = $Row.checksumSha256
    role = 'PublisherOwned'; leaf = $Policy.leaf; issuer = $Policy.issuer; root = $Policy.root
    timestampProtocol = 'RFC3161-SHA256'; timestampUtc = $Evidence.timestampUtc
    timestampPolicyOid = $Policy.timestampPolicyOid; timestampCertificateSha256 = $Policy.timestampCertificateSha256
    timestampIssuer = $Policy.timestampIssuer; timestampRoot = $Policy.timestampRoot
  }
  Assert-CoordinatorExactFields $Evidence $expected 'Owned signature evidence'
  $time = Get-CoordinatorUtc $Evidence.timestampUtc
  if ($time -lt (Get-CoordinatorUtc $Policy.earliestUtc) -or $time -gt (Get-CoordinatorUtc $Policy.latestUtc)) {
    throw "The member timestamp is outside its own authenticated window: $($Row.path)."
  }
}

function Get-CoordinatorPayloadIndex {
  # FoundationBySignature is the 0.2.x route: the Interfaces file must be present, and the release runner checks its
  # signer, its timestamp and its hash frozen at Prepare. The archived 0.1.x route keeps the exact 0.1.2 bytes.
  param([object[]]$Rows, [hashtable]$Product, [switch]$FoundationBySignature)

  $index = [Collections.Generic.Dictionary[string, object]]::new([StringComparer]::OrdinalIgnoreCase)
  foreach ($row in $Rows) {
    if ($null -eq $row -or $row.path -cnotmatch '\A(?:app|templates|consents)/(?:[A-Za-z0-9_.-]+/)*[A-Za-z0-9_.-]+\z' -or
        ($row.path.Split('/') | Where-Object { $_ -in '.', '..' -or $_.EndsWith('.') }) -or
        ($row.sizeBytes -isnot [int] -and $row.sizeBytes -isnot [long]) -or $row.sizeBytes -lt 0 -or $row.checksumSha256 -cnotmatch '\A[0-9A-F]{64}\z' -or
        -not $index.TryAdd($row.path, $row)) {
      throw 'The fixture payload inventory contains an invalid or duplicate member.'
    }
    $file = $row.path.Split('/')[-1]
    if ($file -in $Product.forbiddenContracts -or
        ($file -imatch '\.Contracts\.dll\z' -and $row.path -cnotin $Product.owned)) {
      throw "The payload contains a foreign or copied provider contract: $($row.path)."
    }
  }
  $dependency = Get-CoordinatorFoundationMember
  foreach ($path in @($Product.owned) + @($dependency.path)) {
    if (-not $index.ContainsKey($path) -or $index[$path].path -cne $path) {
      throw "The required exact payload path is missing: $path."
    }
  }
  $member = $index[$dependency.path]
  if (-not $FoundationBySignature -and ($member.sizeBytes -ne $dependency.sizeBytes -or $member.checksumSha256 -cne $dependency.checksumSha256)) {
    throw 'The preserved Foundation Interfaces bytes differ.'
  }
  return ,$index
}

function Assert-CoordinatorProviderFixture {
  param([hashtable]$Product, [System.Collections.IDictionary]$Provider)

  if ($null -eq $Product.provider) {
    if ($null -ne $Provider) { throw 'Communications cannot select a provider package.' }
    return
  }
  if ($null -eq $Provider -or $Provider.productId -cne $Product.provider.productId -or
      $Provider.productCode -cne $Product.provider.productCode -or $Provider.version -cnotmatch '\A0\.1\.(?:0|[1-9][0-9]*)\z' -or
      $Provider.archiveSha256 -cnotmatch '\A[0-9A-F]{64}\z' -or $Provider.manifestSha256 -cnotmatch '\A[0-9A-F]{64}\z' -or
      @($Provider.members).Count -ne $Product.provider.memberPaths.Count) {
    throw 'Orchestrator requires an exact authenticated Communications provider package.'
  }
  Assert-CoordinatorTimestampPolicy $Provider.timestampPolicy
  foreach ($path in $Product.provider.memberPaths) {
    $member = @($Provider.members | Where-Object { $_.path -ceq $path })
    if ($member.Count -ne 1 -or $member[0].sizeBytes -le 0 -or $member[0].checksumSha256 -cnotmatch '\A[0-9A-F]{64}\z') {
      throw "Provider contract evidence is missing or malformed: $path."
    }
    Assert-CoordinatorOwnedSignature $member[0] $Provider.timestampPolicy $member[0]
  }
}

function Assert-CoordinatorFixtureReceipt {
  param([hashtable]$Product, [string]$Version, [System.Collections.IDictionary]$Receipt,
    [object[]]$Rows, [System.Collections.IDictionary]$Section, [string]$CertificateSha256, [string]$RootSha256)

  $dependency = Get-CoordinatorFoundationMember
  if ($null -eq $Receipt -or $Receipt.Mode -cne 'SyntheticFixtureOnly' -or
      $Receipt.ProductionOperationsAvailable -isnot [bool] -or $Receipt.ProductionOperationsAvailable -or
      $Receipt.productId -cne $Product.productId -or $Receipt.version -cne $Version -or
      $Receipt.signedMembers.Count -ne ($Product.owned.Count + 1) -or
      $Receipt.ownedPolicy.leaf -cne $CertificateSha256 -or $Receipt.ownedPolicy.root -cne $RootSha256) {
    throw 'The manifest requires matching fixture-only publisher and receipt evidence.'
  }
  $index = Get-CoordinatorPayloadIndex $Rows $Product
  Assert-CoordinatorTimestampPolicy $Receipt.ownedPolicy
  Assert-CoordinatorProviderFixture $Product $Receipt.provider
  foreach ($path in @($Product.owned) + @($dependency.path)) {
    $evidence = @($Receipt.signedMembers | Where-Object { $_.path -ceq $path })
    if ($evidence.Count -ne 1 -or $index[$path].timestampCertificateSha256 -cne $evidence[0].timestampCertificateSha256) {
      throw "The manifest timestamp row differs from fixture evidence: $path."
    }
    if ($path -ceq $dependency.path) {
      Assert-CoordinatorExactFields $evidence[0] $dependency 'Preserved Foundation evidence'
    } else {
      Assert-CoordinatorOwnedSignature $evidence[0] $Receipt.ownedPolicy $index[$path]
    }
  }
  if (@($Rows | Where-Object timestampCertificateSha256).Count -ne $Receipt.signedMembers.Count) {
    throw 'Timestamped inventory differs from the exact member roles.'
  }

  if (($Section.privateData[0].schemaScripts.path -join '|') -cne ($Product.scripts -join '|')) {
    throw 'The exact K-01 schema and seed order is required.'
  }
  if ($null -ne $Product.provider) {
    if (@($Section.requires).Count -ne 1 -or @($Section.imports).Count -ne 2 -or
        @($Section.sharedAssemblies).Count -ne 0 -or @($Section.exports).Count -ne 0) {
      throw 'The exact Orchestrator dependency and import shape is required.'
    }
    Assert-CoordinatorExactFields $Section.requires[0] @{
      productCode = $Product.provider.productCode; range = "[$($Receipt.provider.version)]"
    } 'Communications provider selection'
    foreach ($expected in $Product.provider.imports) {
      $imports = @($Section.imports | Where-Object { $_.type -ceq $expected.type })
      if ($imports.Count -ne 1) { throw 'An exact Communications provider import is required.' }
      Assert-CoordinatorExactFields $imports[0] $expected 'Communications provider import'
    }
  } else {
    $contracts = @($Product.owned | Where-Object { $_ -cne $Product.entry })
    if (@($Section.requires).Count -ne 0 -or @($Section.imports).Count -ne 0 -or
        @($Section.sharedAssemblies).Count -ne $contracts.Count -or @($Section.exports).Count -ne $Product.exports.Count) {
      throw 'The exact Communications provider export shape is required.'
    }
    foreach ($path in $contracts) {
      $rowsForPath = @($Section.sharedAssemblies | Where-Object { $_.path -ceq $path })
      if ($rowsForPath.Count -ne 1) { throw "The exported contract is missing: $path." }
      $name = [IO.Path]::GetFileNameWithoutExtension($path)
      Assert-CoordinatorExactFields $rowsForPath[0] @{
        path = $path; name = $name; version = '0.1.0'; compatibleFrom = '0.1.0'
      } 'Communications shared assembly'
    }
    foreach ($expected in $Product.exports) {
      $exports = @($Section.exports | Where-Object { $_.type -ceq $expected.type })
      if ($exports.Count -ne 1) { throw 'An exact Communications provider export is required.' }
      Assert-CoordinatorExactFields $exports[0] $expected 'Communications provider export'
    }
  }
}
