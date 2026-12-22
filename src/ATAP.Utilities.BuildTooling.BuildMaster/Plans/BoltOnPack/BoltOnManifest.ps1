#Requires -Version 7.0

function Get-BoltOnManifestNames {
  param([int]$ManifestSchema, [string]$ProductId, [string]$Version)

  if ($ManifestSchema -ge 2) { 'ReleaseManifest.json' }
  if ($ManifestSchema -ne 2) { "$ProductId-$Version-ReleaseManifest.json" }
}

function Assert-BoltOnManifestSchema3 {
  param([string]$ProductId, [string]$Version, [string]$RuntimeIdentifier, [string]$BuildProductVersion,
    [string]$CertificateSha256, [string]$RootSha256, [object[]]$Rows, [System.Collections.IDictionary]$Section,
    [hashtable]$CoordinatorPolicy, [switch]$ActiveCoordinator020)

  $expectedProduct = if ($CoordinatorPolicy) { $CoordinatorPolicy.productId } else { 'AceOutpost.BoltOn.CoordinatorCommunications' }
  $expectedCode = if ($CoordinatorPolicy) { $CoordinatorPolicy.code } else { 'atap-consulting.coordinator-communications' }
  $expectedCatalog = if ($CoordinatorPolicy) { $CoordinatorPolicy.catalog } else { '3dfbff4a-e472-4b83-bb7f-fd64e3b71ca8' }
  $expectedStore = if ($CoordinatorPolicy) { $CoordinatorPolicy.store } else { 'atap-consulting.coordinator-communications.Host.sqlite' }
  $expectedBinding = if ($null -ne $CoordinatorPolicy) { $CoordinatorPolicy.binding } else { 'CommunicationsProvisioning' }
  # Only the release runner passes the switch, and it loads BoltOnReleaseAuthenticodeSigning.ps1 first.
  $successor = $ActiveCoordinator020 -and (Test-BoltOnReleaseCoordinator02x -ProductId $ProductId -ReleaseVersion $Version)
  if ($ProductId -cne $expectedProduct -or $RuntimeIdentifier -cne 'win-x64' -or
      ($Version -cnotmatch '\A0\.1\.(?:0|[1-9][0-9]*)\z' -and -not $successor) -or
      $BuildProductVersion -cnotmatch ('\A' + [regex]::Escape($Version) + '(?:\.(?:0|[1-9][0-9]*))?(?:\+[0-9A-Za-z-]+(?:\.[0-9A-Za-z-]+)*)?\z')) {
    throw 'Schema 3 requires matching Communications release/build versions and win-x64.'
  }
  if ($CertificateSha256 -cnotmatch '\A[0-9A-F]{64}\z' -or $RootSha256 -cnotmatch '\A[0-9A-F]{64}\z') {
    throw 'Schema 3 requires canonical publisher and root digests.'
  }

  $keys = 'schemaVersion', 'productCode', 'catalogProductId', 'entryAssembly', 'descriptorType', 'privateData',
    'requires', 'sharedAssemblies', 'exports', 'imports', 'consents'
  $optionalKeys = @('uploadStreams')
  $entryPath = "app/$ProductId.dll"
  if ($null -eq $Section -or @($keys | Where-Object { -not $Section.Contains($_) }).Count -or
      @($Section.Keys | Where-Object { $_ -cnotin $keys -and $_ -cnotin $optionalKeys }).Count -or
      ($Section.schemaVersion -isnot [long] -and $Section.schemaVersion -isnot [int]) -or $Section.schemaVersion -ne 2 -or
      $Section.productCode -cne $expectedCode -or
      $Section.catalogProductId -cne $expectedCatalog -or $Section.entryAssembly -cne $entryPath) {
    throw 'Schema 3 requires the exact nested-2 Communications identity and members.'
  }
  # uploadStreams: optional; present exactly when the policy lists streams, and then equal to that list.
  $expectedStreams = @(if ($CoordinatorPolicy -and $CoordinatorPolicy.ContainsKey('uploadStreams')) { $CoordinatorPolicy.uploadStreams })
  if ($Section.Contains('uploadStreams')) {
    $streams = $Section['uploadStreams']
    if ($null -eq $streams -or $streams -is [string] -or $streams -is [Collections.IDictionary] -or $streams -isnot [Collections.IEnumerable] -or
        @($streams).Count -eq 0 -or @($streams).Count -gt 16 -or
        @(@($streams) | Where-Object { $_ -isnot [string] -or $_ -cnotmatch '\A[A-Z][A-Za-z0-9]{0,63}\z' }).Count -or
        (@($streams) -join "`n") -cne ($expectedStreams -join "`n")) {
      throw 'Schema 3 requires uploadStreams to be the non-empty, valid list the product declares.'
    }
  } elseif ($expectedStreams.Count) {
    throw 'Schema 3 requires the uploadStreams the product declares.'
  }
  $stores = @($Section.privateData)
  if ($stores.Count -ne 1 -or $stores[0].file -cne $expectedStore -or
      $stores[0].provisioningBinding -cne $expectedBinding -or -not $stores[0].schemaScripts -or
      ($CoordinatorPolicy -and $null -eq $expectedBinding -and $stores[0].Contains('provisioningBinding'))) {
    throw 'Schema 3 requires the Communications private store and provisioning binding.'
  }

  $inventory = [Collections.Generic.Dictionary[string, object]]::new([StringComparer]::OrdinalIgnoreCase)
  $directories = [Collections.Generic.Dictionary[string, string]]::new([StringComparer]::OrdinalIgnoreCase)
  foreach ($row in $Rows) {
    $p = $row.path
    if ($p -cnotmatch '\A(?:app|templates|consents)/(?:[A-Za-z0-9_.-]+/)*[A-Za-z0-9_.-]+\z' -or $p.Length -gt 240 -or
        @($p.Split('/') | Where-Object { $_ -in '.', '..' -or $_.EndsWith('.') -or
            $_.Split('.')[0] -match '\A(?:CON|PRN|AUX|NUL|COM[0-9]|LPT[0-9])\z' }).Count -or
        $row.sizeBytes -lt 0 -or $row.checksumSha256 -cnotmatch '\A[0-9A-F]{64}\z' -or
        ($row.timestampCertificateSha256 -and $row.timestampCertificateSha256 -cnotmatch '\A[0-9A-F]{64}\z') -or
        $directories.ContainsKey($p) -or -not $inventory.TryAdd($p, $row)) {
      throw "Schema 3 has an invalid or duplicate payload member: $p"
    }
    $parent = $p.Substring(0, $p.LastIndexOf('/'))
    while ($parent) {
      if ($inventory.ContainsKey($parent) -or ($directories.ContainsKey($parent) -and $directories[$parent] -cne $parent)) {
        throw "Schema 3 has a conflicting directory or case alias: $parent"
      }
      $directories[$parent] = $parent
      $parent = if ($parent.Contains('/')) { $parent.Substring(0, $parent.LastIndexOf('/')) }
    }
  }
  if (-not $inventory.ContainsKey($entryPath) -or $inventory[$entryPath].path -cne $entryPath -or
      -not $inventory[$entryPath].timestampCertificateSha256) {
    throw 'Schema 3 requires the exact timestamp-marked Communications entry.'
  }

  foreach ($required in @($stores[0].schemaScripts) + @($Section.consents | ForEach-Object {
      @{ path = $_.termsPackagePath; sha256 = $_.termsSha256 }
    })) {
    if (-not $inventory.ContainsKey($required.path) -or $inventory[$required.path].path -cne $required.path -or
        $inventory[$required.path].checksumSha256 -cne $required.sha256) {
      throw "Schema 3 script or terms differ from payload: $($required.path)"
    }
  }
  $termPaths = @($Section.consents | ForEach-Object { $_.termsPackagePath })
  if (@($Rows | Where-Object { $_.path.StartsWith('consents/', [StringComparison]::Ordinal) -and $_.path -cnotin $termPaths }).Count) {
    throw 'Schema 3 contains undeclared consent terms.'
  }
  if ($successor) {
    . (Join-Path $PSScriptRoot 'CoordinatorBoltOnPublisherPolicy.ps1')
    Assert-Coordinator020ReleaseSection -ProductId $ProductId -Section $Section -Rows $Rows
  }
}

function New-ManifestBytes {
  param([int]$ManifestSchema, $ProductId, $Version, $RuntimeIdentifier, $BuildProductVersion,
    $SizeBytes, $ArchiveSha256, $CertificateSha256, $RootSha256, $Rows, $BoltOn,
    [System.Collections.IDictionary]$CoordinatorFixtureReceipt)

  if ($PSBoundParameters.ContainsKey('CoordinatorFixtureReceipt') -and
      ($ManifestSchema -ne 3 -or $null -eq $CoordinatorFixtureReceipt)) {
    throw 'Coordinator fixture receipt requires explicit schema 3 and complete fixture evidence.'
  }
  if ($ManifestSchema -eq 3) {
    $productPolicy = $null
    if ($null -ne $CoordinatorFixtureReceipt) {
      . (Join-Path $PSScriptRoot 'CoordinatorBoltOnPublisherPolicy.ps1')
      $productPolicy = Get-CoordinatorProductPolicy $ProductId
    }
    Assert-BoltOnManifestSchema3 $ProductId $Version $RuntimeIdentifier $BuildProductVersion $CertificateSha256 $RootSha256 $Rows $BoltOn $productPolicy
    if ($null -ne $productPolicy) {
      Assert-CoordinatorFixtureReceipt $productPolicy $Version $CoordinatorFixtureReceipt $Rows $BoltOn $CertificateSha256 $RootSha256
    }
    if ($SizeBytes -le 0 -or $ArchiveSha256 -cnotmatch '\A[0-9A-F]{64}\z') {
      throw 'Schema 3 requires the closed archive size and canonical digest.'
    }
    $package = [ordered]@{ format = 'upack'; sizeBytes = $SizeBytes; checksumSha256 = $ArchiveSha256 }
  } else {
    # Keep the original key order and URL for the two legacy envelopes.
    $package = [ordered]@{ format = 'upack'
      downloadUrl = "https://utat022:50000/upack/releasebundle-production/download/$ProductId/$Version"
      sizeBytes = $SizeBytes; checksumSha256 = $ArchiveSha256 }
  }
  ConvertTo-BoltOnManifestDocumentBytes $ManifestSchema $ProductId $Version $RuntimeIdentifier $BuildProductVersion $package $CertificateSha256 $RootSha256 $Rows $BoltOn
}

function ConvertTo-BoltOnManifestDocumentBytes {
  param([int] $ManifestSchema, $ProductId, $Version, $RuntimeIdentifier, $BuildProductVersion,
    $Package, $CertificateSha256, $RootSha256, $Rows, $BoltOn)

  $doc = [ordered]@{
    schemaVersion = $ManifestSchema; productId = $ProductId; releaseVersion = $Version
    runtimeIdentifier = $RuntimeIdentifier; buildProductVersion = $BuildProductVersion
    package = $Package
    publisher = [ordered]@{ certificateSha256 = $CertificateSha256; rootCertificateSha256 = $RootSha256 }
    payloadFiles = @($Rows | ForEach-Object {
      $r = [ordered]@{ path = $_.path; sizeBytes = [long]$_.sizeBytes; checksumSha256 = $_.checksumSha256 }
      if ($_.timestampCertificateSha256) { $r.timestampCertificateSha256 = $_.timestampCertificateSha256 }
      $r })
  }
  if ($BoltOn) { $doc.boltOn = $BoltOn }
  $text = (($doc | ConvertTo-Json -Depth 10) -replace "`r?`n", "`r`n") + "`r`n"
  return ,([Text.UTF8Encoding]::new($false).GetBytes($text))
}

function New-CoordinatorCandidateManifestBytes {
  param([string] $ProductId, [string] $Version, [string] $RuntimeIdentifier, [string] $BuildProductVersion,
    [long] $SizeBytes, [string] $ArchiveSha256, [string] $CertificateSha256, [string] $RootSha256,
    [object[]] $Rows, [System.Collections.IDictionary] $BoltOn, [hashtable] $CoordinatorPolicy, [switch]$ActiveCoordinator020)

  if ($null -eq $CoordinatorPolicy -or $SizeBytes -le 0 -or $ArchiveSha256 -cnotmatch '\A[0-9A-F]{64}\z') {
    throw 'Candidate manifest requires the selected policy and closed archive.'
  }
  Assert-BoltOnManifestSchema3 $ProductId $Version $RuntimeIdentifier $BuildProductVersion $CertificateSha256 $RootSha256 $Rows $BoltOn $CoordinatorPolicy -ActiveCoordinator020:$ActiveCoordinator020
  $package = [ordered]@{ format = 'upack'; sizeBytes = $SizeBytes; checksumSha256 = $ArchiveSha256 }
  ConvertTo-BoltOnManifestDocumentBytes 3 $ProductId $Version $RuntimeIdentifier $BuildProductVersion $package $CertificateSha256 $RootSha256 $Rows $BoltOn
}
