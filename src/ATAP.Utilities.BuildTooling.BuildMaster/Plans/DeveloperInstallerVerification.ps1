function Assert-DeveloperInstallerSignedSet {
  [CmdletBinding()]
  param([Parameter(Mandatory)][string[]]$Names)

  # This narrows the broker contract. It never grants signing authority.
  $expected = @('AceETW.dll', 'AceOutpost.Database.dll', 'AceOutpost.Database.Sqlite.dll',
    'AceOutpost.DeveloperInstaller.dll', 'AceOutpost.DeveloperInstaller.exe',
    'AceOutpost.Enrolment.Client.dll', 'AceOutpost.Instrumentation.dll')
  if ($Names.Count -ne $expected.Count -or @($expected | Where-Object { $Names -cnotcontains $_ }).Count) {
    throw 'Expected exactly the seven top-level Developer Installer signing targets.'
  }
}

function Get-DeveloperInstallerInventory {
  [CmdletBinding()]
  param(
    [Parameter(Mandatory)][string]$PublishRoot,
    [string]$InventoryPath,
    [switch]$TestTree
  )

  $files = @{}
  $root = Get-Item -LiteralPath $PublishRoot -Force -ErrorAction Stop
  if (-not $root.PSIsContainer -or $root.Attributes -band [IO.FileAttributes]::ReparsePoint) {
    throw 'Expected an ordinary Developer Installer publish directory.'
  }
  foreach ($item in Get-ChildItem -LiteralPath $PublishRoot -Force -Recurse -ErrorAction Stop) {
    if ($item.Attributes -band [IO.FileAttributes]::ReparsePoint) { throw "Reparse point in publish tree at '$($item.Name)'." }
    if ($item.PSIsContainer) { continue }
    $relative = [IO.Path]::GetRelativePath($PublishRoot, $item.FullName).Replace('\', '/')
    $files.Add($relative, (Get-FileHash -LiteralPath $item.FullName -Algorithm SHA256 -ErrorAction Stop).Hash)
  }
  if ($TestTree) {
    if ($files.Keys -cnotcontains 'AceOutpost.DeveloperInstaller.Verification.Tests.dll') {
      throw 'Compiled Developer Installer verification tests are missing.'
    }
  } else {
    Assert-DeveloperInstallerSignedSet -Names @($files.Keys | Where-Object { $_ -match '(^|/)Ace[^/]*\.(dll|exe)$' })
  }
  if ($InventoryPath) {
    $entries = @(Get-Content -LiteralPath $InventoryPath -Raw -ErrorAction Stop | ConvertFrom-Json -ErrorAction Stop)
    $seen = @{}
    foreach ($entry in $entries) {
      $key = [string]$entry.Path
      if ($seen.ContainsKey($key) -or $files.Keys -cnotcontains $key -or $files[$key] -ine [string]$entry.Sha256) {
        throw "Inventory mismatch at '$key'."
      }
      $seen[$key] = $true
    }
    if ($seen.Count -ne $files.Count) { throw 'Incomplete Developer Installer inventory.' }
  }
  return $files
}

function Assert-DeveloperInstallerExecutable {
  [CmdletBinding()]
  param([string]$PublishRoot, [string]$SourceCommit, [string]$ReleaseVersion)

  $version = (Get-Item -LiteralPath "$PublishRoot/AceOutpost.DeveloperInstaller.exe" -ErrorAction Stop).VersionInfo.ProductVersion
  if (!$version -or !$version.StartsWith("$ReleaseVersion.") -or !$version.Contains($SourceCommit.Substring(0,10))) {
    throw 'Prepared executable does not identify the frozen installer release.'
  }
}

function Assert-DeveloperInstallerBuildPath {
  [CmdletBinding()]
  param([string]$BuildRoot, [Parameter(Mandatory)][string]$Path)

  $full = [IO.Path]::GetFullPath($Path)
  if (![IO.Path]::IsPathFullyQualified($Path) -or !$full.StartsWith("$BuildRoot\", [StringComparison]::OrdinalIgnoreCase)) {
    throw 'Expected a path beneath the current installer build root.'
  }
  while ($full -ine $BuildRoot) {
    $item = Get-Item -LiteralPath $full -Force -ErrorAction Stop
    if ($item.Attributes -band [IO.FileAttributes]::ReparsePoint) { throw 'Linked installer evidence is not allowed.' }
    $full = [IO.Path]::GetDirectoryName($full)
  }
}

function Get-DeveloperInstallerPreparedInputs {
  [CmdletBinding()]
  param([string]$BuildRoot, [string]$SourceCommit, [string]$ReleaseVersion, [pscustomobject]$Published)

  $publishRoot = Join-Path $BuildRoot 'Publish'
  Assert-DeveloperInstallerSignedSet -Names $Published.SignedFiles
  foreach ($file in $Published.InventoryPath, $Published.TestRoot, $Published.TestInventoryPath) {
    Assert-DeveloperInstallerBuildPath -BuildRoot $BuildRoot -Path $file
  }
  $payload = Get-DeveloperInstallerInventory -PublishRoot $publishRoot -InventoryPath $Published.InventoryPath
  $tests = Get-DeveloperInstallerInventory -PublishRoot $Published.TestRoot -InventoryPath $Published.TestInventoryPath -TestTree
  Assert-DeveloperInstallerExecutable -PublishRoot $publishRoot -SourceCommit $SourceCommit -ReleaseVersion $ReleaseVersion
  [pscustomobject]@{
    InventorySha256 = (Get-FileHash -LiteralPath $Published.InventoryPath).Hash
    TestInventorySha256 = (Get-FileHash -LiteralPath $Published.TestInventoryPath).Hash
    ExecutableSha256 = $payload['AceOutpost.DeveloperInstaller.exe']
    TestAssemblySha256 = $tests['AceOutpost.DeveloperInstaller.Verification.Tests.dll']
    Files = $payload
  }
}

function Test-DeveloperInstallerRetainedSignatures {
  [CmdletBinding()]
  param(
    [Parameter(Mandatory)][string]$PublishRoot,
    [Parameter(Mandatory)][hashtable]$Files
  )

  # Previously released ATAP dependencies keep their original signatures and timestamps.
  $admissions = @(Get-ApplicationReleaseSignerAdmissions | Where-Object {
    $_.HostName -ceq 'utat022' -and $_.Status -cin @('Current','Historical')
  })
  $retained = @($Files.Keys | Where-Object { $_ -match '(^|/)ATAP\.[^/]*\.dll$' } | Sort-Object)
  if (-not $retained.Count) { throw 'No retained ATAP dependencies found.' }
  foreach ($relative in $retained) {
    $path = Join-Path $PublishRoot $relative
    $cms = Get-ApplicationReleasePeSignedCms -Path $path
    $thumbprint = $cms.SignerInfos[0].Certificate.Thumbprint
    $match = @($admissions | Where-Object { $_.Thumbprint -ceq $thumbprint })
    if ($match.Count -ne 1) { throw "Retained signer is not admitted for '$relative'." }
    $signed = Assert-ApplicationReleaseSignedFile -Path $path -ExpectedSignerThumbprint $thumbprint
    if ($signed.Sha256 -ine $Files[$relative]) { throw "Retained dependency changed at '$relative'." }
    [pscustomobject]@{ Path=$relative; Admission=$match[0].Status; Signature=$signed }
  }
}

function Assert-DeveloperInstallerPackage {
  [CmdletBinding()]
  param(
    [Parameter(Mandatory)][string]$PackagePath,
    [Parameter(Mandatory)][string]$ReleaseVersion,
    [Parameter(Mandatory)][string]$ExpectedSha256,
    [Parameter(Mandatory)][hashtable]$Files
  )

  if ([IO.Path]::GetExtension($PackagePath) -cne '.upack' -or
      (Get-FileHash -LiteralPath $PackagePath -Algorithm SHA256 -ErrorAction Stop).Hash -ine $ExpectedSha256) {
    throw 'Developer Installer package hash or extension mismatch.'
  }
  $archive = [IO.Compression.ZipFile]::OpenRead($PackagePath)
  try {
    $expected = @{}
    foreach ($name in $Files.Keys) { $expected.Add("package/app/$name", $Files[$name]) }
    $metadata = $false
    foreach ($entry in $archive.Entries) {
      $name = $entry.FullName
      if ($name -ceq 'upack.json' -and -not $metadata) {
        $reader = [IO.StreamReader]::new($entry.Open())
        try { $manifest = $reader.ReadToEnd() | ConvertFrom-Json -ErrorAction Stop } finally { $reader.Dispose() }
        if ($manifest -isnot [pscustomobject] -or @($manifest.PSObject.Properties).Count -ne 2 -or
            $manifest.PSObject.Properties.Name -cnotcontains 'name' -or
            $manifest.PSObject.Properties.Name -cnotcontains 'version' -or
            $manifest.name -cne 'AceOutpost.Installer' -or $manifest.version -cne $ReleaseVersion) {
          throw 'Developer Installer package identity mismatch.'
        }
        $metadata = $true
        continue
      }
      if ($expected.Keys -cnotcontains $name) { throw "Unexpected or duplicate package entry '$name'." }
      $stream = $entry.Open()
      try { $digest = [Convert]::ToHexString([Security.Cryptography.SHA256]::HashData($stream)) } finally { $stream.Dispose() }
      if ($digest -ine $expected[$name]) { throw "Payload bytes changed at '$name'." }
      $expected.Remove($name)
    }
    if (-not $metadata -or $expected.Count) { throw 'Incomplete Developer Installer package.' }
  } finally {
    $archive.Dispose()
  }
}
