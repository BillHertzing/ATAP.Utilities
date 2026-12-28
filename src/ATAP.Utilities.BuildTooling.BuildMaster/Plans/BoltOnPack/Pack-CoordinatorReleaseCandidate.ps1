#Requires -Version 7.4
[CmdletBinding()]
param([string] $AuthorityEnvelopePath)

function Get-CoordinatorCandidateHash([byte[]] $Bytes) {
  [Convert]::ToHexString([Security.Cryptography.SHA256]::HashData($Bytes))
}

function Assert-CoordinatorCandidateFields($Value, [string[]] $Fields, [string] $Label) {
  if ($Value -isnot [Collections.IDictionary] -or $Value.Count -ne $Fields.Count) {
    throw "$Label has missing or extra fields."
  }
  foreach ($field in $Fields) {
    if ($field -cnotin $Value.Keys) { throw "$Label is missing $field." }
  }
}

function Assert-CoordinatorCandidateDigest($Value) {
  if ($Value -isnot [string] -or $Value -cnotmatch '\A[0-9A-F]{64}\z') {
    throw 'Expected an exact SHA-256 digest.'
  }
}

function ConvertFrom-CoordinatorCandidateJson([byte[]] $Bytes) {
  function Assert-UniqueJsonNames([Text.Json.JsonElement] $Element) {
    switch ($Element.ValueKind.ToString()) {
      Object {
        $names = [Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
        foreach ($property in $Element.EnumerateObject()) {
          if (-not $names.Add($property.Name)) { throw 'Duplicate JSON property.' }
          Assert-UniqueJsonNames $property.Value
        }
      }
      Array { foreach ($item in $Element.EnumerateArray()) { Assert-UniqueJsonNames $item } }
    }
  }

  $text = [Text.UTF8Encoding]::new($false, $true).GetString($Bytes)
  $document = [Text.Json.JsonDocument]::Parse($text)
  try {
    if ($document.RootElement.ValueKind -ne [Text.Json.JsonValueKind]::Object) {
      throw 'Expected one JSON object.'
    }
    Assert-UniqueJsonNames $document.RootElement
  } finally {
    $document.Dispose()
  }
  ConvertFrom-Json -InputObject $text -AsHashtable -DateKind String -Depth 64
}

function Read-CoordinatorCandidateAuthority([byte[]] $Envelope, [string] $AuthorityCertificateSha256, [datetimeoffset] $Now) {
  Assert-CoordinatorCandidateDigest $AuthorityCertificateSha256
  if ($Envelope.Length -lt 1 -or $Envelope.Length -gt 65536) { throw 'Invalid authority envelope length.' }
  Add-Type -AssemblyName System.Security.Cryptography.Pkcs
  $cms = [Security.Cryptography.Pkcs.SignedCms]::new()
  $cms.Decode($Envelope)
  if ($cms.Detached -or $cms.ContentInfo.ContentType.Value -cne '1.2.840.113549.1.7.1' -or
      $cms.ContentInfo.Content.Length -eq 0 -or $cms.SignerInfos.Count -ne 1 -or $cms.Certificates.Count -ne 1) {
    throw 'Expected a single encapsulated data signer and certificate.'
  }
  $signer = $cms.SignerInfos[0]
  $certificate = $signer.Certificate
  if ($null -eq $certificate -or (Get-CoordinatorCandidateHash $certificate.RawData) -cne $AuthorityCertificateSha256 -or
      $signer.DigestAlgorithm.Value -cne '2.16.840.1.101.3.4.2.1' -or $signer.UnsignedAttributes.Count -ne 0 -or
      $Now.UtcDateTime -lt $certificate.NotBefore.ToUniversalTime() -or
      $Now.UtcDateTime -ge $certificate.NotAfter.ToUniversalTime()) {
    throw 'Candidate authority signer did not match the enrolled certificate and policy.'
  }
  $signer.CheckSignature($true)
  ConvertFrom-CoordinatorCandidateJson $cms.ContentInfo.Content
}

function ConvertTo-CoordinatorCandidateUtc($Value) {
  $date = [datetimeoffset]::MinValue
  if ($Value -isnot [string] -or $Value -cnotmatch '\A[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}(?:\.[0-9]{1,7})?(?:Z|\+00:00)\z' -or
      -not [datetimeoffset]::TryParse($Value, [Globalization.CultureInfo]::InvariantCulture, [Globalization.DateTimeStyles]::None, [ref] $date)) {
    throw 'Expected a canonical UTC time.'
  }
  $date
}

function Assert-CoordinatorCandidateAuthorization($Grant, [datetimeoffset] $Now) {
  Assert-CoordinatorCandidateFields $Grant @('formatVersion', 'documentType', 'audience', 'host', 'authorizationId',
    'notBeforeUtc', 'expiresUtc', 'productId', 'productCode', 'catalogId', 'version', 'universalGroup', 'stageRoot',
    'signer', 'verifier', 'ownedPolicy', 'unsignedStage', 'signerReceipt', 'verifierReceipt', 'metadata', 'section',
    'descriptor', 'provider') 'Candidate authority'
  foreach ($key in @('documentType', 'audience', 'host', 'authorizationId', 'productId', 'productCode', 'catalogId',
      'version', 'universalGroup', 'stageRoot')) {
    if ($Grant[$key] -isnot [string]) { throw 'Candidate authority fields must use their exact scalar types.' }
  }
  $id = [guid]::Empty
  $from = ConvertTo-CoordinatorCandidateUtc $Grant.notBeforeUtc
  $until = ConvertTo-CoordinatorCandidateUtc $Grant.expiresUtc
  if ($Grant.formatVersion -isnot [long] -or $Grant.formatVersion -ne 1 -or
      $Grant.documentType -cne 'CoordinatorSignedCandidateAuthority' -or
      $Grant.audience -cne 'AceOutpost.CoordinatorCandidatePack/V1' -or $Grant.host -cne 'UTAT022' -or
      $Grant.authorizationId -isnot [string] -or -not [guid]::TryParseExact($Grant.authorizationId, 'D', [ref] $id) -or
      $id -eq [guid]::Empty -or $Now -lt $from -or $Now -ge $until -or $until -le $from -or
      $Grant.version -isnot [string] -or $Grant.version -cnotmatch '\A0\.1\.(?:0|[1-9][0-9]*)\z' -or
      $Grant.universalGroup -isnot [string] -or $Grant.universalGroup -cne '' -or
      $Grant.stageRoot -isnot [string]) {
    throw 'Candidate authority purpose, identity or window refused.'
  }
  $policy = Get-CoordinatorProductPolicy $Grant.productId
  if ($Grant.productCode -cne $policy.code -or $Grant.catalogId -cne $policy.catalog -or
      ($null -eq $policy.provider) -ne ($null -eq $Grant.provider)) {
    throw 'Candidate authority product or provider differs.'
  }
  foreach ($binding in @($Grant.signer, $Grant.verifier)) {
    Assert-CoordinatorCandidateFields $binding @('identity', 'toolSha256', 'sourceSha256') 'Independent operation binding'
    if ($binding.identity -isnot [string] -or [string]::IsNullOrWhiteSpace($binding.identity) -or
        $binding.identity.Trim() -cne $binding.identity) { throw 'Missing operation identity.' }
    Assert-CoordinatorCandidateDigest $binding.toolSha256
    Assert-CoordinatorCandidateDigest $binding.sourceSha256
  }
  if ($Grant.signer.identity -ieq $Grant.verifier.identity) { throw 'Independent verification identity is required.' }
  Assert-CoordinatorTimestampPolicy $Grant.ownedPolicy
  foreach ($value in $Grant.ownedPolicy.Values) {
    if ($value -isnot [string]) { throw 'Candidate signature policy must use exact scalar types.' }
  }
  if ($Grant.ownedPolicy.leaf -cne '49A8C6D1BC13C07B1B098BE1CB5544154A94EFD192E3336A99AF806486E51F26' -or
      $Grant.ownedPolicy.issuer -cne 'C61A65C7C686B7FE267BC03046A98C4D0068C6D072CA30B929ACF7FF21E269CB' -or
      $Grant.ownedPolicy.root -cne 'A1D8B354B65E7541A9E1593B341AAAC6AB59E467CB4BDA3F48B918B8909A5BF5') {
    throw 'Only the exact Consulting S-1C chain is eligible.'
  }
  $policy
}

function Assert-CoordinatorCandidateRelativePath([string] $Path) {
  if ($Path -cnotmatch '\A(?:app|templates|consents)/(?:[A-Za-z0-9_.-]+/)*[A-Za-z0-9_.-]+\z' -or
      $Path.Length -gt 240 -or @($Path.Split('/') | Where-Object {
        $_ -in '.', '..' -or $_.EndsWith('.') -or $_.Split('.')[0] -match '\A(?:CON|PRN|AUX|NUL|COM[0-9]|LPT[0-9])\z'
      }).Count) {
    throw 'Invalid candidate payload path.'
  }
}

function Get-CoordinatorCandidateIndex($Rows, [string] $Label) {
  if ($Rows -isnot [array] -or $Rows.Count -lt 1 -or $Rows.Count -gt 256) { throw "$Label has invalid row count." }
  $index = [Collections.Generic.Dictionary[string, object]]::new([StringComparer]::OrdinalIgnoreCase)
  $previous = $null
  foreach ($row in $Rows) {
    Assert-CoordinatorCandidateFields $row @('path', 'sizeBytes', 'checksumSha256') $Label
    if ($row.path -isnot [string] -or $row.sizeBytes -isnot [long] -or $row.sizeBytes -lt 0 -or $row.sizeBytes -gt 67108864) {
      throw "$Label has malformed path or length."
    }
    Assert-CoordinatorCandidateRelativePath $row.path
    Assert-CoordinatorCandidateDigest $row.checksumSha256
    if (($null -ne $previous -and [StringComparer]::Ordinal.Compare($previous, $row.path) -ge 0) -or
        -not $index.TryAdd($row.path, $row)) { throw "$Label has case aliases, duplicate, or unordered rows." }
    $previous = $row.path
  }
  return ,$index
}

function Assert-CoordinatorCandidateReceipt($Receipt, $Grant, $Binding, [string] $Type, [string[]] $Extras) {
  Assert-CoordinatorCandidateFields $Receipt (@('documentType', 'status', 'productId', 'catalogId', 'version',
      'authorizationId', 'identity', 'toolSha256', 'sourceSha256', 'unsignedStageSha256', 'owned') + $Extras) $Type
  foreach ($key in @('documentType', 'status', 'productId', 'catalogId', 'version', 'authorizationId',
      'identity', 'toolSha256', 'sourceSha256', 'unsignedStageSha256') + @($Extras | Where-Object { $_ -like '*Sha256' })) {
    if ($Receipt[$key] -isnot [string]) { throw "$Type has a mistyped receipt field." }
  }
  if ($Receipt.documentType -cne $Type -or $Receipt.status -cne 'Passed' -or $Receipt.productId -cne $Grant.productId -or
      $Receipt.catalogId -cne $Grant.catalogId -or $Receipt.version -cne $Grant.version -or
      $Receipt.authorizationId -cne $Grant.authorizationId -or $Receipt.identity -cne $Binding.identity -or
      $Receipt.toolSha256 -cne $Binding.toolSha256 -or $Receipt.sourceSha256 -cne $Binding.sourceSha256 -or
      $Receipt.unsignedStageSha256 -cne $Grant.unsignedStage.sha256 -or $Receipt.owned -isnot [array]) {
    throw "$Type is not bound to the exact candidate."
  }
}

function Assert-CoordinatorCandidateOwned($Evidence, $Policy, [datetimeoffset] $Now) {
  $required = @('path', 'sizeBytes', 'checksumSha256', 'unsignedSha256', 'unsignedImageSha256', 'signedImageSha256',
    'leaf', 'issuer', 'root', 'timestampCertificateSha256', 'timestampIssuer', 'timestampRoot',
    'timestampPolicyOid', 'timestampUtc', 'timestampProtocol', 'tokenSha256', 'signatureSha256',
    'verificationEvidenceSha256', 'authenticode', 'imprint', 'chainAndRevocation')
  Assert-CoordinatorCandidateFields $Evidence $required 'Independently verified owned signature'
  foreach ($field in @('checksumSha256', 'unsignedSha256', 'unsignedImageSha256', 'signedImageSha256',
      'tokenSha256', 'signatureSha256', 'verificationEvidenceSha256')) {
    Assert-CoordinatorCandidateDigest $Evidence[$field]
  }
  foreach ($field in @('leaf', 'issuer', 'root', 'timestampCertificateSha256', 'timestampIssuer', 'timestampRoot', 'timestampPolicyOid')) {
    if ($Evidence[$field] -cne $Policy[$field]) { throw "Owned signer or timestamp policy differs at $field." }
  }
  foreach ($field in @('path', 'leaf', 'issuer', 'root', 'timestampCertificateSha256', 'timestampIssuer',
      'timestampRoot', 'timestampPolicyOid', 'timestampProtocol', 'authenticode', 'imprint', 'chainAndRevocation')) {
    if ($Evidence[$field] -isnot [string]) { throw 'Owned signature proof has a mistyped field.' }
  }
  $time = ConvertTo-CoordinatorCandidateUtc $Evidence.timestampUtc
  if ($Evidence.timestampProtocol -cne 'RFC3161-SHA256' -or
      $time -lt (ConvertTo-CoordinatorCandidateUtc $Policy.earliestUtc) -or
      $time -gt (ConvertTo-CoordinatorCandidateUtc $Policy.latestUtc) -or $time -gt $Now -or
      $Evidence.unsignedImageSha256 -cne $Evidence.signedImageSha256 -or
      $Evidence.authenticode -cne 'Passed' -or $Evidence.imprint -cne 'Passed' -or
      $Evidence.chainAndRevocation -cne 'Passed') { throw 'Owned signature, image, or timestamp proof refused.' }
}

function Get-CoordinatorCandidateRows($Grant, $Product, $Unsigned, $Signer, $Verifier, $Metadata, $Payload, [datetimeoffset] $Now) {
  Assert-CoordinatorCandidateFields $Unsigned @('documentType', 'productId', 'catalogId', 'version',
    'sourceSha256', 'buildSha256', 'lockSha256', 'rows') 'Unsigned stage'
  if ($Unsigned.documentType -cne 'CoordinatorQualifiedUnsignedStage' -or $Unsigned.productId -cne $Grant.productId -or
      $Unsigned.catalogId -cne $Grant.catalogId -or $Unsigned.version -cne $Grant.version) { throw 'Wrong unsigned release.' }
  foreach ($field in @('sourceSha256', 'buildSha256', 'lockSha256')) {
    Assert-CoordinatorCandidateDigest $Unsigned[$field]
    if ($Metadata[$field] -cne $Unsigned[$field]) { throw 'Independently reviewed build provenance differs.' }
  }
  Assert-CoordinatorCandidateReceipt $Signer $Grant $Grant.signer 'CoordinatorRealSigningReceipt' @()
  Assert-CoordinatorCandidateReceipt $Verifier $Grant $Grant.verifier 'CoordinatorIndependentSignatureVerification' @(
    'signerReceiptSha256', 'metadataSha256', 'foundation', 'postSignRows'
  )
  if ($Verifier.signerReceiptSha256 -cne $Grant.signerReceipt.sha256 -or
      $Verifier.metadataSha256 -cne $Grant.metadata.sha256 -or $Signer.owned.Count -ne $Product.owned.Count -or
      $Verifier.owned.Count -ne $Product.owned.Count) { throw 'Signer, verifier and metadata binding differs.' }
  $foundation = Get-CoordinatorFoundationMember
  Assert-CoordinatorExactFields $Verifier.foundation $foundation 'Preserved Foundation signature'
  $before = Get-CoordinatorCandidateIndex $Unsigned.rows 'Unsigned stage inventory'
  $after = Get-CoordinatorCandidateIndex $Verifier.postSignRows 'Verified inventory'
  if ($before.Count -ne $after.Count -or $after.Count -ne $Payload.Count -or
      ($null -eq $Product.provider -and $after.Count -ne 28)) { throw 'Candidate inventory does not close.' }

  foreach ($path in $Product.owned + @($foundation.path)) {
    if (-not $after.ContainsKey($path) -or $after[$path].path -cne $path) { throw "Required signed member is absent: $path" }
  }
  foreach ($row in $Verifier.postSignRows) {
    $path = $row.path
    if (-not $before.ContainsKey($path) -or $before[$path].path -cne $path -or -not $Payload.ContainsKey($path) -or
        $Payload[$path].Length -ne $row.sizeBytes -or (Get-CoordinatorCandidateHash $Payload[$path]) -cne $row.checksumSha256 -or
        ($path.Split('/')[-1] -iin $Product.forbiddenContracts)) { throw "Payload row does not match its verified role: $path" }
    $newRow = [ordered]@{ path = $path; sizeBytes = $row.sizeBytes; checksumSha256 = $row.checksumSha256 }
    if ($path -cin $Product.owned) {
      $prior = @($Signer.owned | Where-Object path -CEQ $path)
      $actual = @($Verifier.owned | Where-Object path -CEQ $path)
      if ($prior.Count -ne 1 -or $actual.Count -ne 1) { throw 'Expected one signer and one verifier row per owned member.' }
      Assert-CoordinatorCandidateFields $prior[0] @('path', 'unsignedSha256', 'sizeBytes', 'checksumSha256') 'Signer member'
      Assert-CoordinatorCandidateOwned $actual[0] $Grant.ownedPolicy $Now
      if ($prior[0].sizeBytes -isnot [long] -or $actual[0].sizeBytes -isnot [long] -or
          $prior[0].sizeBytes -ne $row.sizeBytes -or $actual[0].sizeBytes -ne $row.sizeBytes -or
          $prior[0].unsignedSha256 -cne $before[$path].checksumSha256 -or
          $actual[0].unsignedSha256 -cne $before[$path].checksumSha256 -or
          $prior[0].checksumSha256 -cne $row.checksumSha256 -or $actual[0].checksumSha256 -cne $row.checksumSha256 -or
          $before[$path].checksumSha256 -ceq $row.checksumSha256) { throw "Owned signature bytes differ: $path" }
      $newRow.timestampCertificateSha256 = $actual[0].timestampCertificateSha256
    } else {
      if ($row.sizeBytes -ne $before[$path].sizeBytes -or $row.checksumSha256 -cne $before[$path].checksumSha256) {
        throw "Non-owned payload bytes changed: $path"
      }
      if ($path -ceq $foundation.path) {
        if ($row.sizeBytes -ne $foundation.sizeBytes -or $row.checksumSha256 -cne $foundation.checksumSha256) {
          throw 'Foundation Interfaces bytes differ.'
        }
        $newRow.timestampCertificateSha256 = $foundation.timestampCertificateSha256
      }
    }
    [pscustomobject] $newRow
  }
}

function Assert-CoordinatorCandidateMetadata($Grant, $Product, $Metadata, $Descriptor, $Section, $Rows, $Payload) {
  Assert-CoordinatorCandidateFields $Metadata @('documentType', 'productId', 'catalogId', 'version', 'runtimeIdentifier',
    'buildProductVersion', 'sourceSha256', 'buildSha256', 'lockSha256', 'graphSha256', 'entrySha256', 'depsSha256',
    'descriptorSha256', 'sectionSha256', 'scripts') 'Product metadata'
  foreach ($key in @('sourceSha256', 'buildSha256', 'lockSha256', 'graphSha256', 'entrySha256', 'depsSha256',
      'descriptorSha256', 'sectionSha256')) { Assert-CoordinatorCandidateDigest $Metadata[$key] }
  if ($Metadata.documentType -cne 'CoordinatorIndependentlyVerifiedProductMetadata' -or $Metadata.productId -cne $Grant.productId -or
      $Metadata.catalogId -cne $Grant.catalogId -or $Metadata.version -cne $Grant.version -or
      $Metadata.runtimeIdentifier -cne 'win-x64' -or $Metadata.descriptorSha256 -cne $Grant.descriptor.sha256 -or
      $Metadata.sectionSha256 -cne $Grant.section.sha256 -or
      $Metadata.entrySha256 -cne (Get-CoordinatorCandidateHash $Payload[$Product.entry])) { throw 'Candidate product metadata differs.' }
  $depsPath = "app/$($Product.productId).deps.json"
  if (-not $Payload.ContainsKey($depsPath) -or $Metadata.depsSha256 -cne (Get-CoordinatorCandidateHash $Payload[$depsPath])) {
    throw 'Candidate dependency metadata does not match verified graph evidence.'
  }
  $names = @{
    'AceOutpost.BoltOn.CoordinatorCommunications' = 'AceOutpost.BoltOn.CoordinatorCommunications.CoordinatorCommunicationsBoltOnDescriptor'
    'AceOutpost.BoltOn.Orchestrator' = 'AceOutpost.BoltOn.Orchestrator.OrchestratorBoltOnDescriptor'
  }
  if ($Descriptor.AssemblyName -cne $Product.productId -or $Descriptor.ProductCode -cne $Product.code -or
      $Descriptor.Version -cne $Grant.version -or $Section.descriptorType -cne $names[$Product.productId] -or $Descriptor.IsPublic -isnot [bool] -or -not $Descriptor.IsPublic -or
      $Descriptor.ConsentsMemberPresent -isnot [bool] -or -not $Descriptor.ConsentsMemberPresent -or
      -not $Descriptor.Contains('Consents')) { throw 'Candidate descriptor identity or consent probe refused.' }
  $store = @($Section.privateData)
  if ($store.Count -ne 1) { throw 'Expected one exact candidate private store.' }
  $storeFields = @('file', 'schemaScripts')
  if ($null -ne $Product.binding) { $storeFields += 'provisioningBinding' }
  Assert-CoordinatorCandidateFields $store[0] $storeFields 'Private store'
  if ($Metadata.scripts -isnot [array] -or $Metadata.scripts.Count -ne $Product.scripts.Count -or
      $store[0].schemaScripts -isnot [array] -or $store[0].schemaScripts.Count -ne $Product.scripts.Count) {
    throw 'Candidate K-01 schema and seed do not close.'
  }
  for ($i = 0; $i -lt $Product.scripts.Count; $i++) {
    $script = $Metadata.scripts[$i]
    $wire = $store[0].schemaScripts[$i]
    Assert-CoordinatorCandidateFields $script @('path', 'sha256', 'kind') 'Typed K-01 evidence'
    Assert-CoordinatorCandidateFields $wire @('path', 'sha256') 'Manifest K-01 evidence'
    if ($script.kind -cne @('Schema', 'Seed')[$i] -or $script.path -cne $Product.scripts[$i] -or
        $wire.path -cne $script.path -or $wire.sha256 -cne $script.sha256 -or
        -not $Payload.ContainsKey($script.path) -or (Get-CoordinatorCandidateHash $Payload[$script.path]) -cne $script.sha256) {
      throw 'Candidate K-01 path, digest, kind or order differs.'
    }
  }
  $arguments = @{
    ProductId = $Product.productId; Version = $Grant.version; RuntimeIdentifier = 'win-x64'
    BuildProductVersion = $Metadata.buildProductVersion; CertificateSha256 = $Grant.ownedPolicy.leaf
    RootSha256 = $Grant.ownedPolicy.root; Rows = $Rows; Section = $Section; CoordinatorPolicy = $Product
  }
  Assert-BoltOnManifestSchema3 @arguments
}

function New-CoordinatorCandidateZip([string] $ProductId, [string] $Version, [object[]] $Rows, $Payload) {
  $stream = [IO.MemoryStream]::new()
  try {
    $archive = [IO.Compression.ZipArchive]::new($stream, [IO.Compression.ZipArchiveMode]::Create, $true)
    $stamp = [datetimeoffset]::new(2000, 1, 1, 0, 0, 0, [TimeSpan]::Zero)
    try {
      $writeEntry = {
        param([string] $Name, [byte[]] $Bytes)
        $entry = $archive.CreateEntry($Name, [IO.Compression.CompressionLevel]::Optimal)
        $entry.LastWriteTime = $stamp
        $entry.ExternalAttributes = 0
        $output = $entry.Open()
        try { $output.Write($Bytes, 0, $Bytes.Length) } finally { $output.Dispose() }
      }
      $identity = [ordered]@{ name = $ProductId; version = $Version } | ConvertTo-Json -Compress
      & $writeEntry 'upack.json' ([Text.UTF8Encoding]::new($false).GetBytes($identity))
      foreach ($row in $Rows) { & $writeEntry "package/$($row.path)" $Payload[$row.path] }
    } finally {
      $archive.Dispose()
    }
    return ,$stream.ToArray()
  } finally {
    $stream.Dispose()
  }
}

function Assert-CoordinatorCandidateZip([byte[]] $Bytes, [string] $ProductId, [string] $Version, [object[]] $Rows) {
  $stream = [IO.MemoryStream]::new($Bytes, $false)
  try {
    $archive = [IO.Compression.ZipArchive]::new($stream, [IO.Compression.ZipArchiveMode]::Read, $true)
    try {
      if ($archive.Entries.Count -ne $Rows.Count + 1 -or $archive.Entries[0].FullName -cne 'upack.json' -or
          $archive.Entries[0].Length -lt 2 -or $archive.Entries[0].Length -gt 4096 -or
          $archive.Entries[0].ExternalAttributes -ne 0) { throw 'Candidate ZIP namespace or identity is invalid.' }
      $memberStream = $archive.Entries[0].Open()
      $identityBytes = [byte[]]::new([int] $archive.Entries[0].Length)
      try { $memberStream.ReadExactly($identityBytes, 0, $identityBytes.Length) } finally { $memberStream.Dispose() }
      $identity = ConvertFrom-CoordinatorCandidateJson $identityBytes
      Assert-CoordinatorCandidateFields $identity @('name', 'version') 'Universal identity'
      if ($identity.name -cne $ProductId -or $identity.version -cne $Version) { throw 'Universal identity differs.' }
      $seen = [Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
      for ($i = 0; $i -lt $Rows.Count; $i++) {
        $entry = $archive.Entries[$i + 1]
        $row = $Rows[$i]
        if ($entry.FullName -cne "package/$($row.path)" -or -not $seen.Add($entry.FullName) -or
            $entry.Length -ne $row.sizeBytes -or $entry.ExternalAttributes -ne 0) { throw 'Candidate ZIP member differs.' }
        $memberStream = $entry.Open()
        try { $sha256 = [Convert]::ToHexString([Security.Cryptography.SHA256]::HashData($memberStream)) } finally { $memberStream.Dispose() }
        if ($sha256 -cne $row.checksumSha256) { throw 'Candidate ZIP member digest differs.' }
      }
    } finally {
      $archive.Dispose()
    }
  } finally {
    $stream.Dispose()
  }
}

function Assert-CoordinatorCandidateContracts($Product, $Section, $Provider) {
  if ($null -eq $Product.provider) {
    if (@($Section.requires).Count -ne 0 -or @($Section.imports).Count -ne 0 -or
        @($Section.exports).Count -ne $Product.exports.Count -or @($Section.sharedAssemblies).Count -ne 2) {
      throw 'Communications contract inventory differs.'
    }
    foreach ($path in @($Product.owned | Where-Object { $_ -cne $Product.entry })) {
      $entries = @($Section.sharedAssemblies | Where-Object path -CEQ $path)
      $name = [IO.Path]::GetFileNameWithoutExtension($path)
      if ($entries.Count -ne 1) { throw 'Missing exact shared Communications contract.' }
      Assert-CoordinatorExactFields $entries[0] @{ name = $name; path = $path; version = '0.1.0'; compatibleFrom = '0.1.0' } 'Shared contract'
    }
    foreach ($expected in $Product.exports) {
      $entries = @($Section.exports | Where-Object type -CEQ $expected.type)
      if ($entries.Count -ne 1) { throw 'Missing exact Communications export.' }
      Assert-CoordinatorExactFields $entries[0] $expected 'Communications export'
    }
  } else {
    if ($null -eq $Provider -or @($Section.requires).Count -ne 1 -or @($Section.sharedAssemblies).Count -ne 0 -or
        @($Section.exports).Count -ne 0 -or @($Section.imports).Count -ne $Product.provider.imports.Count) {
      throw 'Orchestrator provider, dependencies or contract inventory differs.'
    }
    Assert-CoordinatorExactFields $Section.requires[0] @{
      productCode = $Product.provider.productCode; range = "[$($Provider.version)]"
    } 'Exact Communications requirement'
    foreach ($expected in $Product.provider.imports) {
      $entries = @($Section.imports | Where-Object type -CEQ $expected.type)
      if ($entries.Count -ne 1) { throw 'Missing exact Orchestrator import.' }
      Assert-CoordinatorExactFields $entries[0] $expected 'Orchestrator import'
    }
  }
}

function New-CoordinatorCandidateArtifactSet($Grant, $Product, $Metadata, $Section, [object[]] $Rows, $Payload, $Provider) {
  Assert-CoordinatorCandidateContracts $Product $Section $Provider
  $bytes = New-CoordinatorCandidateZip $Product.productId $Grant.version $Rows $Payload
  $repeat = New-CoordinatorCandidateZip $Product.productId $Grant.version $Rows $Payload
  $digest = Get-CoordinatorCandidateHash $bytes
  if ($bytes.Length -ne $repeat.Length -or $digest -cne (Get-CoordinatorCandidateHash $repeat)) {
    throw 'Candidate archive is not deterministic.'
  }
  Assert-CoordinatorCandidateZip $bytes $Product.productId $Grant.version $Rows
  $manifestArguments = @{
    ProductId = $Product.productId; Version = $Grant.version; RuntimeIdentifier = 'win-x64'
    BuildProductVersion = $Metadata.buildProductVersion; SizeBytes = $bytes.Length; ArchiveSha256 = $digest
    CertificateSha256 = $Grant.ownedPolicy.leaf; RootSha256 = $Grant.ownedPolicy.root
    Rows = $Rows; BoltOn = $Section; CoordinatorPolicy = $Product
  }
  $manifest = New-CoordinatorCandidateManifestBytes @manifestArguments
  [ordered]@{ archive = $bytes; archiveSha256 = $digest; manifest = $manifest; manifestSha256 = (Get-CoordinatorCandidateHash $manifest) }
}

function Assert-CoordinatorProviderCandidate($Binding, $Closure, $Manifest, [byte[]] $Archive, [datetimeoffset] $Now) {
  $product = Get-CoordinatorProductPolicy 'AceOutpost.BoltOn.CoordinatorCommunications'
  Assert-CoordinatorCandidateFields $Binding @('version', 'closure', 'archive', 'manifest', 'contracts') 'Bound provider'
  if ($Binding.version -isnot [string] -or $Binding.version -cnotmatch '\A0\.1\.(?:0|[1-9][0-9]*)\z' -or
      $Closure.documentType -cne 'CoordinatorPrivateCandidateClosure' -or $Closure.status -cne 'ClosedPrivateCandidate' -or
      $Closure.productId -cne $product.productId -or $Closure.catalogId -cne $product.catalog -or
      $Closure.version -cne $Binding.version -or $Closure.archiveSha256 -cne $Binding.archive.sha256 -or
      $Closure.manifestSha256 -cne $Binding.manifest.sha256 -or $Closure.archiveBytes -ne $Archive.Length -or
      $Closure.manifestBytes -ne $Binding.manifest.bytes -or $Manifest.productId -cne $product.productId -or
      $Manifest.releaseVersion -cne $Binding.version -or $Manifest.schemaVersion -ne 3 -or $Manifest.package.sizeBytes -ne $Archive.Length -or
      $Manifest.package.checksumSha256 -cne $Binding.archive.sha256 -or $Manifest.package.Contains('downloadUrl') -or
      $Manifest.publisher.certificateSha256 -cne $Closure.ownedPolicy.leaf -or $Manifest.publisher.rootCertificateSha256 -cne $Closure.ownedPolicy.root) {
    throw 'Provider is not the exact closed Communications release.'
  }
  Assert-CoordinatorTimestampPolicy $Closure.ownedPolicy
  if ($Closure.ownedPolicy.leaf -cne '49A8C6D1BC13C07B1B098BE1CB5544154A94EFD192E3336A99AF806486E51F26' -or
      $Closure.ownedPolicy.issuer -cne 'C61A65C7C686B7FE267BC03046A98C4D0068C6D072CA30B929ACF7FF21E269CB' -or
      $Closure.ownedPolicy.root -cne 'A1D8B354B65E7541A9E1593B341AAAC6AB59E467CB4BDA3F48B918B8909A5BF5') {
    throw 'Provider did not use the exact Consulting S-1C chain.'
  }
  Assert-CoordinatorExactFields $Closure.foundation (Get-CoordinatorFoundationMember) 'Provider Foundation signature'
  Assert-CoordinatorCandidateContracts $product $Manifest.boltOn $null
  Assert-CoordinatorCandidateZip $Archive $product.productId $Binding.version $Manifest.payloadFiles
  if ($Binding.contracts -isnot [array] -or $Binding.contracts.Count -ne 2) { throw 'Provider contract identities are incomplete.' }
  foreach ($path in @($product.owned | Where-Object { $_ -cne $product.entry })) {
    $records = @($Binding.contracts | Where-Object path -CEQ $path)
    $signatures = @($Closure.owned | Where-Object path -CEQ $path)
    $rows = @($Manifest.payloadFiles | Where-Object path -CEQ $path)
    if ($records.Count -ne 1 -or $signatures.Count -ne 1 -or $rows.Count -ne 1) { throw 'Provider contract closure is incomplete.' }
    Assert-CoordinatorExactFields $records[0] @{
      path = $path; clrVersion = '0.1.0.0'; apiVersion = '0.1.0'; sizeBytes = $rows[0].sizeBytes; checksumSha256 = $rows[0].checksumSha256
    } 'Provider CLR and API identity'
    Assert-CoordinatorCandidateOwned $signatures[0] $Closure.ownedPolicy $Now
    if ($signatures[0].sizeBytes -ne $rows[0].sizeBytes -or $signatures[0].checksumSha256 -cne $rows[0].checksumSha256 -or
        $signatures[0].timestampCertificateSha256 -cne $rows[0].timestampCertificateSha256) {
      throw 'Provider signature evidence differs from the exact archive member.'
    }
  }
}

function Get-CoordinatorCandidateNativeSource {
  @'
using System;
using System.ComponentModel;
using System.IO;
using System.Runtime.InteropServices;
using Microsoft.Win32.SafeHandles;

namespace ATAP.Release
{
    public static class CandidateFiles
    {
        [StructLayout(LayoutKind.Sequential)]
        private struct Information
        {
            internal uint Attributes;
            internal uint CreatedLow, CreatedHigh, AccessedLow, AccessedHigh, ModifiedLow, ModifiedHigh;
            internal uint VolumeSerial, SizeHigh, SizeLow, LinkCount, IndexHigh, IndexLow;
        }

        [DllImport("kernel32.dll", CharSet = CharSet.Unicode, SetLastError = true, ExactSpelling = true)]
        private static extern SafeFileHandle CreateFileW(string path, uint access, uint share, IntPtr security,
            uint disposition, uint flags, IntPtr template);

        [DllImport("kernel32.dll", SetLastError = true)]
        [return: MarshalAs(UnmanagedType.Bool)]
        private static extern bool GetFileInformationByHandle(SafeFileHandle handle, out Information information);

        [DllImport("kernel32.dll", CharSet = CharSet.Unicode, SetLastError = true, ExactSpelling = true)]
        private static extern bool CreateDirectoryW(string path, IntPtr security);

        [DllImport("kernel32.dll")]
        private static extern uint GetFileType(SafeFileHandle handle);

        public static SafeFileHandle OpenExisting(string path, bool directory)
        {
            const uint readAttributes = 0x80, genericRead = 0x80000000;
            const uint shareRead = 1, shareWrite = 2, openExisting = 3;
            const uint openReparsePoint = 0x00200000, backupSemantics = 0x02000000;
            var handle = CreateFileW(path, directory ? readAttributes : genericRead,
                directory ? shareRead | shareWrite : shareRead, IntPtr.Zero, openExisting,
                openReparsePoint | (directory ? backupSemantics : 0), IntPtr.Zero);
            try
            {
                if (handle.IsInvalid || !GetFileInformationByHandle(handle, out var information))
                    throw new Win32Exception(Marshal.GetLastWin32Error());
                const uint reparse = 0x400, directoryFlag = 0x10;
                if (GetFileType(handle) != 1 || (information.Attributes & reparse) != 0 ||
                    ((information.Attributes & directoryFlag) != 0) != directory ||
                    (!directory && information.LinkCount != 1))
                    throw new IOException("Candidate input is not an ordinary single-link object.");
                return handle;
            }
            catch
            {
                handle.Dispose();
                throw;
            }
        }

        public static void CreateDirectoryNew(string path)
        {
            if (!CreateDirectoryW(path, IntPtr.Zero))
                throw new Win32Exception(Marshal.GetLastWin32Error());
        }
    }
}
'@
}

function Assert-CoordinatorCandidateLocalPath([string] $Path) {
  $sprintRoot = 'D:\ATAPArtifacts\AgentWork\Sprint0017\'
  if ($Path -cnotmatch '\AD:\\[A-Za-z0-9_ .-]+(?:\\[A-Za-z0-9_ .-]+)+\z' -or
      -not $Path.StartsWith($sprintRoot, [StringComparison]::Ordinal) -or
      [IO.Path]::GetFullPath($Path) -cne $Path -or
      @($Path.Substring(3).Split('\') | Where-Object { $_.Trim() -cne $_ -or $_.EndsWith('.') -or
        $_.Split('.')[0] -match '\A(?:CON|PRN|AUX|NUL|COM[0-9]|LPT[0-9])\z' }).Count) {
    throw 'Candidate path is outside the ordinary Sprint 0017 artifact boundary.'
  }
}

function Hold-CoordinatorCandidateDirectory([string] $Path, $Held) {
  if ($Held.ContainsKey($Path)) { return }
  $parent = [IO.Path]::GetDirectoryName($Path)
  if ($parent) { Hold-CoordinatorCandidateDirectory $parent $Held }
  $Held.Add($Path, [ATAP.Release.CandidateFiles]::OpenExisting($Path, $true))
}

function Read-CoordinatorCandidateFile([string] $Path, [long] $Limit, $Held) {
  Assert-CoordinatorCandidateLocalPath $Path
  Hold-CoordinatorCandidateDirectory ([IO.Path]::GetDirectoryName($Path)) $Held
  $handle = [ATAP.Release.CandidateFiles]::OpenExisting($Path, $false)
  try {
    $length = [IO.RandomAccess]::GetLength($handle)
    if ($length -lt 0 -or $length -gt $Limit) { throw 'Candidate input exceeds its byte limit.' }
    $bytes = [byte[]]::new([int] $length)
    # FileStream owns the handle and reads from offset zero. It is retained through output closure.
    $stream = [IO.FileStream]::new($handle, [IO.FileAccess]::Read)
    try {
      $stream.ReadExactly($bytes, 0, $bytes.Length)
      if ($stream.ReadByte() -ne -1) { throw 'Candidate input length changed.' }
      $Held.Add($Path, $stream)
    } catch {
      $stream.Dispose()
      throw
    }
    return ,$bytes
  } catch {
    $handle.Dispose()
    throw
  }
}

function Read-CoordinatorCandidateReference($Reference, [long] $Limit, $Held) {
  Assert-CoordinatorCandidateFields $Reference @('path', 'bytes', 'sha256') 'Candidate file reference'
  Assert-CoordinatorCandidateDigest $Reference.sha256
  if ($Reference.path -isnot [string] -or $Reference.bytes -isnot [long] -or
      $Reference.bytes -lt 1 -or $Reference.bytes -gt $Limit) { throw 'Candidate file reference type or length is invalid.' }
  $bytes = Read-CoordinatorCandidateFile $Reference.path $Reference.bytes $Held
  if ($bytes.Length -ne $Reference.bytes -or (Get-CoordinatorCandidateHash $bytes) -cne $Reference.sha256) {
    throw 'Held input differs from the authenticated file reference.'
  }
  return ,$bytes
}

function Get-CoordinatorCandidateStage([string] $Root, $Index, $Held) {
  Assert-CoordinatorCandidateLocalPath $Root
  Hold-CoordinatorCandidateDirectory $Root $Held
  $pending = [Collections.Generic.Stack[string]]::new()
  $pending.Push($Root)
  $paths = [Collections.Generic.List[string]]::new()
  while ($pending.Count) {
    $directory = $pending.Pop()
    foreach ($entry in [IO.DirectoryInfo]::new($directory).GetFileSystemInfos()) {
      if ($entry.Attributes -band [IO.FileAttributes]::ReparsePoint) { throw 'Candidate stage contains a reparse point.' }
      $relative = [IO.Path]::GetRelativePath($Root, $entry.FullName).Replace('\', '/')
      if ($entry -is [IO.DirectoryInfo]) {
        $prefix = "$relative/"
        if (-not @($Index.Values | Where-Object { $_.path.StartsWith($prefix, [StringComparison]::Ordinal) }).Count) {
          throw 'Candidate stage contains an unlisted directory.'
        }
        Hold-CoordinatorCandidateDirectory $entry.FullName $Held
        $pending.Push($entry.FullName)
      } else {
        if (-not $Index.ContainsKey($relative) -or $Index[$relative].path -cne $relative) { throw 'Candidate stage contains an unlisted file.' }
        $paths.Add($relative)
      }
    }
  }
  $paths.Sort([StringComparer]::Ordinal)
  if ($paths.Count -ne $Index.Count) { throw 'Candidate stage changed or is incomplete.' }
  return ,$paths
}

function Get-CoordinatorCandidateAssemblyIdentity([byte[]] $Bytes) {
  $stream = [IO.MemoryStream]::new($Bytes, $false)
  try {
    $pe = [Reflection.PortableExecutable.PEReader]::new($stream)
    try {
      if (-not $pe.HasMetadata) { throw 'Candidate PE has no managed metadata.' }
      $reader = [Reflection.Metadata.PEReaderExtensions]::GetMetadataReader($pe)
      if (-not $reader.IsAssembly) { throw 'Candidate PE is not an assembly.' }
      $definition = $reader.GetAssemblyDefinition()
      @{ name = $reader.GetString($definition.Name); version = $definition.Version.ToString() }
    } finally {
      $pe.Dispose()
    }
  } finally {
    $stream.Dispose()
  }
}

function Invoke-CoordinatorReleaseCandidate([string] $EnvelopePath) {
  $ErrorActionPreference = 'Stop'
  # PKI and the independent release authority must enroll an exact public DER SHA-256 here.
  # The shipping signer is a separate role. This source review enrolls no authority.
  $candidateAuthorityCertificateSha256 = $null
  if ($null -eq $candidateAuthorityCertificateSha256) { throw 'Coordinator candidate authority is not enrolled.' }
  if (-not $IsWindows -or -not [Environment]::Is64BitProcess -or [Environment]::MachineName -cne 'UTAT022' -or
      [Environment]::ProcessPath -ine 'C:\Program Files\PowerShell\7\pwsh.exe') {
    throw 'Candidate host or profiled executable differs.'
  }

  function Write-CoordinatorCandidateLeaf([string] $Path, [byte[]] $Bytes) {
    $stream = [IO.File]::Open($Path, [IO.FileMode]::CreateNew, [IO.FileAccess]::Write, [IO.FileShare]::None)
    try {
      $stream.Write($Bytes, 0, $Bytes.Length)
      $stream.Flush($true)
    } finally {
      $stream.Dispose()
    }
  }

  $controlRoot = 'D:\ATAPArtifacts\AgentWork\Sprint0017\Coordinator-BoltOn-Publisher-20261207'
  $authorizationRoot = Join-Path $controlRoot 'Candidate-Authority'
  $outputParent = Join-Path $controlRoot 'Release-Candidates-01'
  $leaf = [IO.Path]::GetFileName($EnvelopePath)
  if ([IO.Path]::GetDirectoryName($EnvelopePath) -cne $authorizationRoot -or
      $leaf -cnotmatch '\ACoordinatorCandidate-[0-9a-f-]{36}\.p7m\z') { throw 'Invalid authority envelope location.' }

  if ('ATAP.Release.CandidateFiles' -as [type]) { throw 'A fresh packer process is required.' }
  Add-Type -TypeDefinition (Get-CoordinatorCandidateNativeSource)
  $held = [Collections.Generic.Dictionary[string, IDisposable]]::new([StringComparer]::OrdinalIgnoreCase)
  try {
    $envelope = Read-CoordinatorCandidateFile $EnvelopePath 65536 $held
    $now = [datetimeoffset]::UtcNow
    $grant = Read-CoordinatorCandidateAuthority $envelope $candidateAuthorityCertificateSha256 $now
    . (Join-Path $PSScriptRoot 'BoltOnManifest.ps1')
    . (Join-Path $PSScriptRoot 'CoordinatorBoltOnPublisherPolicy.ps1')
    $product = Assert-CoordinatorCandidateAuthorization $grant $now
    if ($leaf -cne "CoordinatorCandidate-$($grant.authorizationId).p7m") { throw 'Authority envelope name is not bound to its authorization.' }

    $unsigned = ConvertFrom-CoordinatorCandidateJson (Read-CoordinatorCandidateReference $grant.unsignedStage 1048576 $held)
    $signer = ConvertFrom-CoordinatorCandidateJson (Read-CoordinatorCandidateReference $grant.signerReceipt 1048576 $held)
    $verifier = ConvertFrom-CoordinatorCandidateJson (Read-CoordinatorCandidateReference $grant.verifierReceipt 1048576 $held)
    $metadata = ConvertFrom-CoordinatorCandidateJson (Read-CoordinatorCandidateReference $grant.metadata 1048576 $held)
    $section = ConvertFrom-CoordinatorCandidateJson (Read-CoordinatorCandidateReference $grant.section 1048576 $held)
    $descriptor = ConvertFrom-CoordinatorCandidateJson (Read-CoordinatorCandidateReference $grant.descriptor 1048576 $held)

    $index = Get-CoordinatorCandidateIndex $verifier.postSignRows 'Verified inventory'
    $payload = [Collections.Generic.Dictionary[string, byte[]]]::new([StringComparer]::Ordinal)
    $stagePaths = Get-CoordinatorCandidateStage $grant.stageRoot $index $held
    $sum = [long] 0
    foreach ($path in $stagePaths) {
      $sum += $index[$path].sizeBytes
      if ($sum -gt 134217728) { throw 'Candidate payload exceeds its aggregate bound.' }
      $full = Join-Path $grant.stageRoot ($path.Replace('/', '\'))
      $payload.Add($path, (Read-CoordinatorCandidateFile $full $index[$path].sizeBytes $held))
    }
    $rows = @(Get-CoordinatorCandidateRows $grant $product $unsigned $signer $verifier $metadata $payload $now)
    Assert-CoordinatorCandidateMetadata $grant $product $metadata $descriptor $section $rows $payload
    $entry = Get-CoordinatorCandidateAssemblyIdentity $payload[$product.entry]
    $entryVersion = [Diagnostics.FileVersionInfo]::GetVersionInfo((Join-Path $grant.stageRoot ($product.entry.Replace('/', '\'))))
    if ($entry.name -cne $product.productId -or $entryVersion.ProductVersion -cne $metadata.buildProductVersion) {
      throw 'Held entry PE name or ProductVersion differs.'
    }
    if ($null -eq $product.provider) {
      foreach ($path in @($product.owned | Where-Object { $_ -cne $product.entry })) {
        $contract = Get-CoordinatorCandidateAssemblyIdentity $payload[$path]
        if ($contract.version -cne '0.1.0.0' -or $contract.name -cne [IO.Path]::GetFileNameWithoutExtension($path)) {
          throw 'Held Communications contract CLR identity differs.'
        }
      }
    }

    $consentsTool = 'C:\Dropbox\whertzing\GitHub\Ace-wt-49-Sprint-0017-work-items\Deployment\BoltOnRelease\BoltOnConsents.ps1'
    $helper = [IO.File]::ReadAllBytes($consentsTool)
    if ((Get-CoordinatorCandidateHash $helper) -cne '0848E9F87D4A337E3A56BBFD0007BE1EEE0608D3B9A8179491D76B5043471998') {
      throw 'Consent helper differs from its source pin.'
    }
    . ([scriptblock]::Create([Text.UTF8Encoding]::new($false, $true).GetString($helper)))
    $section['consents'] = @(Resolve-BoltOnManifestConsents -Section $section -Rows $rows -SignedRoot $grant.stageRoot -DescriptorConsents @($descriptor.Consents) -DescriptorProbed)

    if ($null -ne $grant.provider) {
      Assert-CoordinatorCandidateFields $grant.provider @('version', 'closure', 'archive', 'manifest', 'contracts') 'Bound provider'
      $providerClosure = ConvertFrom-CoordinatorCandidateJson (Read-CoordinatorCandidateReference $grant.provider.closure 1048576 $held)
      $providerManifest = ConvertFrom-CoordinatorCandidateJson (Read-CoordinatorCandidateReference $grant.provider.manifest 1048576 $held)
      $providerArchive = Read-CoordinatorCandidateReference $grant.provider.archive 134217728 $held
      Assert-CoordinatorProviderCandidate $grant.provider $providerClosure $providerManifest $providerArchive $now
    }

    $set = New-CoordinatorCandidateArtifactSet $grant $product $metadata $section $rows $payload $grant.provider
    $dest = Join-Path $outputParent "$($product.productId)-$($grant.version)"
    Hold-CoordinatorCandidateDirectory $outputParent $held
    if ([IO.Path]::GetFullPath($dest) -cne $dest -or
        ($stagePaths -join [char] 10) -cne ((Get-CoordinatorCandidateStage $grant.stageRoot $index $held) -join [char] 10)) {
      throw 'Stage changed or destination is noncanonical.'
    }
    $null = Assert-CoordinatorCandidateAuthorization $grant ([datetimeoffset]::UtcNow)
    [ATAP.Release.CandidateFiles]::CreateDirectoryNew($dest)
    Hold-CoordinatorCandidateDirectory $dest $held
    $archivePath = Join-Path $dest "$($product.productId)-$($grant.version).upack"
    Write-CoordinatorCandidateLeaf $archivePath $set.archive
    $closedArchive = Read-CoordinatorCandidateFile $archivePath $set.archive.Length $held
    if ($closedArchive.Length -ne $set.archive.Length -or (Get-CoordinatorCandidateHash $closedArchive) -cne $set.archiveSha256) {
      throw 'Closed archive differs.'
    }
    Assert-CoordinatorCandidateZip $closedArchive $product.productId $grant.version $rows
    $sidecars = @(Get-BoltOnManifestNames 3 $product.productId $grant.version)
    foreach ($name in $sidecars) {
      $path = Join-Path $dest $name
      Write-CoordinatorCandidateLeaf $path $set.manifest
      $closedManifest = Read-CoordinatorCandidateFile $path $set.manifest.Length $held
      if ($closedManifest.Length -ne $set.manifest.Length -or (Get-CoordinatorCandidateHash $closedManifest) -cne $set.manifestSha256) {
        throw 'Closed sidecar differs.'
      }
    }
    $expectedLeaves = @([IO.Path]::GetFileName($archivePath)) + $sidecars
    $actualLeaves = @([IO.Directory]::EnumerateFileSystemEntries($dest) | ForEach-Object { [IO.Path]::GetFileName($_) })
    if ($actualLeaves.Count -ne 3 -or @($actualLeaves | Where-Object { $_ -cnotin $expectedLeaves }).Count) {
      throw 'Candidate directory contains unexpected output.'
    }
    $record = [ordered]@{
      documentType = 'CoordinatorPrivateCandidateClosure'; status = 'ClosedPrivateCandidate'
      authorizationId = $grant.authorizationId; authorityEnvelopeSha256 = Get-CoordinatorCandidateHash $envelope
      productId = $product.productId; catalogId = $product.catalog; version = $grant.version; universalGroup = ''
      archive = [IO.Path]::GetFileName($archivePath); archiveSha256 = $set.archiveSha256; archiveBytes = $set.archive.Length
      manifests = $sidecars; manifestSha256 = $set.manifestSha256; manifestBytes = $set.manifest.Length
      signerReceiptSha256 = $grant.signerReceipt.sha256; verifierReceiptSha256 = $grant.verifierReceipt.sha256
      unsignedStageSha256 = $grant.unsignedStage.sha256; metadataSha256 = $grant.metadata.sha256
      sourceSha256 = $metadata.sourceSha256; lockedGraphSha256 = $metadata.graphSha256
      ownedPolicy = $grant.ownedPolicy; owned = $verifier.owned; foundation = $verifier.foundation; provider = $grant.provider
      members = $rows; feedWrites = 0; serviceActions = 0; verifiedUtc = [datetimeoffset]::UtcNow.ToString('o')
    }
    $recordBytes = [Text.UTF8Encoding]::new($false).GetBytes(($record | ConvertTo-Json -Depth 16) + [Environment]::NewLine)
    $recordPath = Join-Path $dest 'Candidate-Verification.json'
    Write-CoordinatorCandidateLeaf $recordPath $recordBytes
    $closedRecord = Read-CoordinatorCandidateFile $recordPath $recordBytes.Length $held
    if ((Get-CoordinatorCandidateHash $closedRecord) -cne (Get-CoordinatorCandidateHash $recordBytes)) {
      throw 'Closed candidate receipt differs.'
    }
    [pscustomobject] $record
  } finally {
    foreach ($resource in $held.Values) { $resource.Dispose() }
  }
}

if ($MyInvocation.InvocationName -ne '.') {
  Invoke-CoordinatorReleaseCandidate $AuthorityEnvelopePath
}
