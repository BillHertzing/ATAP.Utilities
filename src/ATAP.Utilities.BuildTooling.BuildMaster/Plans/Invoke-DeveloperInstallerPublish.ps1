#Requires -Version 7.5
<#
.SYNOPSIS
Publish one already signed, verified Developer Installer package to the Experimental release-bundle feed.
.DESCRIPTION
Run with pwsh -File from DeveloperInstaller-Publish (D18-08A). The stage never builds or signs. It
reads the verified evidence of the signing build named by SourceBuildId (DeveloperInstaller-2Stage),
checks the recorded hash chain, the signature and inventory binding and the exact package bytes, then
places those bytes on releasebundle-experimental. Same bytes already on the feed is success; different
bytes, a missing proof or an ambiguous feed response is a refusal. The signing build folder is only
read. The publish build writes its own request and receipt once, under its own folder.
Dot-sourcing defines functions only; the guarded block at the bottom runs only under pwsh -File.
#>
[CmdletBinding(SupportsShouldProcess)]
param(
  [string]$BuildToolingSourcePath,
  [string]$ToolingCommit,
  [string]$SourceOutputRoot,
  [string]$SourceBuildId,
  [string]$ReleaseVersion,
  [string]$ExpectedPackageSha256,
  [string]$PublishOutputRoot,
  [string]$BuildMasterBuildId,
  [string]$ProGetUrl,
  [string]$ProGetApiKeySecretName
)

function Get-DeveloperInstallerPublishPolicy {
  # Fixed target and identity of this route. The feed is decided (D18-08A); hop by hop, Experimental only.
  [CmdletBinding()]
  [OutputType([pscustomobject])]
  param()
  [pscustomobject]@{
    ProductId = 'AceOutpost.Installer'
    Feed = 'releasebundle-experimental'
    ProGetUrl = 'https://utat022:50000'
    ApiKeySecretName = 'ProGet.BuildMaster.API.Key.utat022'
    HostName = 'UTAT022'
    SignerHostName = 'utat022'
    Identity = 'UTAT022\SvcBuildmaster'
    ArtifactsRoot = 'D:\ATAPArtifacts\'
  }
}

function Assert-DeveloperInstallerPublishIdentity {
  [CmdletBinding()]
  param()
  $policy = Get-DeveloperInstallerPublishPolicy
  if ([Environment]::MachineName -ine $policy.HostName -or
      [Security.Principal.WindowsIdentity]::GetCurrent().Name -ine $policy.Identity) {
    throw 'Only the UTAT022 BuildMaster service identity can publish the Developer Installer.'
  }
}

function Assert-DeveloperInstallerPublishTooling {
  # The runner must come from a frozen, clean clone at the commit the release names.
  [CmdletBinding()]
  param(
    [Parameter(Mandatory)][string]$Path,
    [Parameter(Mandatory)][ValidatePattern('\A[0-9a-f]{40}\z')][string]$Commit
  )
  $head = git -C $Path rev-parse HEAD
  if ($LASTEXITCODE -or $head -cne $Commit) { throw 'Publish tooling commit mismatch.' }
  $dirty = git -C $Path status --porcelain --untracked-files=all
  if ($LASTEXITCODE -or $dirty) { throw 'Publish tooling checkout must be clean.' }
}

function Get-DeveloperInstallerPublishRoot {
  # A fully qualified folder under the ATAP Artifacts root, reached without links.
  [CmdletBinding()]
  [OutputType([string])]
  param(
    [Parameter(Mandatory)][string]$Root,
    [Parameter(Mandatory)][ValidatePattern('\A(Build|Publish)-[1-9][0-9]*\z')][string]$Leaf
  )
  $policy = Get-DeveloperInstallerPublishPolicy
  if (![IO.Path]::IsPathFullyQualified($Root) -or
      ![IO.Path]::GetFullPath($Root).StartsWith($policy.ArtifactsRoot, [StringComparison]::OrdinalIgnoreCase)) {
    throw 'Developer Installer publication folders must be under D:\ATAPArtifacts on UTAT022.'
  }
  $directory = [IO.DirectoryInfo]::new([IO.Path]::GetFullPath($Root))
  for ($ancestor = $directory; $null -ne $ancestor; $ancestor = $ancestor.Parent) {
    if ($ancestor.Exists -and ($ancestor.Attributes -band [IO.FileAttributes]::ReparsePoint)) {
      throw 'Linked Developer Installer publication folders are not allowed.'
    }
  }
  Join-Path $directory.FullName $Leaf
}

function Read-DeveloperInstallerPublishJson {
  # One closed evidence file beneath the signing build root, with its SHA-256.
  [CmdletBinding()]
  [OutputType([pscustomobject])]
  param([Parameter(Mandatory)][string]$BuildRoot, [Parameter(Mandatory)][string]$Name)
  $path = Join-Path $BuildRoot $Name
  if (!(Test-Path -LiteralPath $path -PathType Leaf)) { throw "Missing proof '$Name' in the signing build." }
  Assert-DeveloperInstallerBuildPath -BuildRoot $BuildRoot -Path $path
  [pscustomobject]@{
    Path = $path
    Sha256 = (Get-FileHash -LiteralPath $path -Algorithm SHA256).Hash
    Object = Get-Content -LiteralPath $path -Raw | ConvertFrom-Json -Depth 20
  }
}

function Get-DeveloperInstallerPublishEvidence {
  # Validates the verified evidence of the signing build and returns the bound package facts.
  [CmdletBinding()]
  [OutputType([pscustomobject])]
  param(
    [Parameter(Mandatory)][string]$SourceBuildRoot,
    [Parameter(Mandatory)][int]$SourceBuildId,
    [Parameter(Mandatory)][string]$ReleaseVersion,
    [Parameter(Mandatory)][ValidatePattern('\A[0-9A-Fa-f]{64}\z')][string]$ExpectedPackageSha256
  )
  $policy = Get-DeveloperInstallerPublishPolicy
  $contract = Get-DeveloperInstallerSigningContract -ReleaseVersion $ReleaseVersion
  if ($contract.ProductId -cne $policy.ProductId) { throw 'Developer Installer signing contract mismatch.' }
  $verification = Read-DeveloperInstallerPublishJson -BuildRoot $SourceBuildRoot -Name 'Installer-Verification.json'
  $prepared = Read-DeveloperInstallerPublishJson -BuildRoot $SourceBuildRoot -Name 'Installer-Prepared.json'
  $signing = Read-DeveloperInstallerPublishJson -BuildRoot $SourceBuildRoot -Name 'Installer-Signing.json'

  $v = $verification.Object
  if ($v.Result -cne 'Verified' -or $v.ProductId -cne $policy.ProductId -or [int]$v.BuildMasterBuildId -ne $SourceBuildId -or
      $v.ReleaseVersion -cne $ReleaseVersion -or [string]$v.SourceCommit -cnotmatch '\A[0-9a-f]{40}\z' -or
      $v.Published -isnot [bool] -or $v.Published) {
    throw 'Signing build verification receipt mismatch.'
  }
  $p = $prepared.Object
  if ($p.Result -cne 'Prepared' -or $p.ProductId -cne $policy.ProductId -or [int]$p.BuildMasterBuildId -ne $SourceBuildId -or
      $p.ReleaseVersion -cne $ReleaseVersion -or $p.SourceCommit -cne $v.SourceCommit -or
      $prepared.Sha256 -cne [string]$v.Proof.PreparedSha256) {
    throw 'Signing build prepared record mismatch.'
  }
  $s = $signing.Object
  if ([int]$v.Proof.BuildMasterBuildId -ne $SourceBuildId -or [int]$s.BuildMasterBuildId -ne $SourceBuildId -or
      [string]$s.PreparedSha256 -cne [string]$v.Proof.PreparedSha256 -or [string]$s.ReceiptSha256 -cne [string]$v.Proof.ReceiptSha256 -or
      [string]$s.TrxSha256 -cne [string]$v.Proof.TrxSha256) {
    throw 'Signing build signing record mismatch.'
  }

  $packagePath = Join-Path $SourceBuildRoot "$($policy.ProductId)-$ReleaseVersion.upack"
  $inventoryPath = Join-Path $SourceBuildRoot 'Installer-After.json'
  if ([IO.Path]::GetFullPath([string]$v.Package.PackagePath) -ine $packagePath -or
      [IO.Path]::GetFullPath([string]$v.Package.InventoryPath) -ine $inventoryPath) {
    throw 'Signing build package location mismatch.'
  }
  if ([string]$v.Package.Sha256 -ine $ExpectedPackageSha256) { throw 'Signing build package hash differs from the expected hash.' }
  foreach ($path in $packagePath, $inventoryPath) {
    if (!(Test-Path -LiteralPath $path -PathType Leaf)) { throw "Missing proof '$([IO.Path]::GetFileName($path))' in the signing build." }
    Assert-DeveloperInstallerBuildPath -BuildRoot $SourceBuildRoot -Path $path
  }
  $inventorySha = (Get-FileHash -LiteralPath $inventoryPath -Algorithm SHA256).Hash
  if ($inventorySha -cne [string]$v.InventorySha256) { throw 'Signed inventory hash mismatch.' }
  $files = @{}
  foreach ($entry in @(Get-Content -LiteralPath $inventoryPath -Raw | ConvertFrom-Json)) {
    $relative = [string]$entry.Path
    if (!$relative -or [IO.Path]::IsPathRooted($relative) -or $relative.Contains('\') -or
        @($relative.Split('/') | Where-Object { $_ -in '', '.', '..' }).Count -or [string]$entry.Sha256 -cnotmatch '\A[0-9A-F]{64}\z') {
      throw "Invalid signed inventory entry '$relative'."
    }
    if ($files.ContainsKey($relative)) { throw "Duplicate signed inventory entry '$relative'." }
    $files.Add($relative, [string]$entry.Sha256)
  }
  if ($files.Count -ne [int]$v.PayloadCount) { throw 'Signed inventory count differs from the verified payload count.' }

  # Signature binding: the seven owned files carry the Consulting leaf; retained ATAP files keep admitted signers.
  $leaf = (Get-ApplicationReleaseOwnerSigner -Owner (Get-ApplicationReleaseProductOwner -ProductId $policy.ProductId)).Thumbprint
  $signed = @($v.Signed)
  Assert-DeveloperInstallerSignedSet -Names @($signed | ForEach-Object { [string]$_.Name })
  foreach ($file in $signed) {
    $name = [string]$file.Name
    if ($files.Keys -cnotcontains $name -or $files[$name] -cne [string]$file.Sha256 -or [string]$file.SignerThumbprint -cne $leaf -or
        [string]$file.TimestampThumbprint -cnotmatch '\A[0-9A-F]{40}\z') {
      throw "Signed file binding mismatch at '$name'."
    }
  }
  $admitted = @(Get-ApplicationReleaseSignerAdmissions | Where-Object {
    $_.HostName -ceq $policy.SignerHostName -and $_.Status -cin @('Current', 'Historical')
  })
  $retained = @($v.Retained)
  $expectedRetained = @($files.Keys | Where-Object { $_ -match '(^|/)ATAP\.[^/]*\.dll$' } | Sort-Object)
  $recordedRetained = @($retained | ForEach-Object { [string]$_.Path } | Sort-Object)
  if (!$expectedRetained.Count -or ($expectedRetained -join '|') -cne ($recordedRetained -join '|')) {
    throw 'Retained dependency set differs from the signed inventory.'
  }
  foreach ($file in $retained) {
    $path = [string]$file.Path
    $match = @($admitted | Where-Object { $_.Thumbprint -ceq [string]$file.Signature.SignerThumbprint })
    if ($files[$path] -cne [string]$file.Signature.Sha256 -or $match.Count -ne 1 -or $match[0].Status -cne [string]$file.Admission -or
        [string]$file.Signature.TimestampThumbprint -cnotmatch '\A[0-9A-F]{40}\z') {
      throw "Retained file binding mismatch at '$path'."
    }
  }

  # Exact bytes: the pinned hash, then the archive identity and every entry against the signed inventory.
  $package = Get-Item -LiteralPath $packagePath
  $packageSha = (Get-FileHash -LiteralPath $packagePath -Algorithm SHA256).Hash
  if ($packageSha -ine $ExpectedPackageSha256) { throw 'Package bytes differ from the expected hash.' }
  Assert-DeveloperInstallerPackage -PackagePath $packagePath -ReleaseVersion $ReleaseVersion -ExpectedSha256 $packageSha -Files $files

  [pscustomobject]@{
    SourceBuildRoot = $SourceBuildRoot; SourceBuildId = $SourceBuildId; SourceCommit = [string]$v.SourceCommit
    ReleaseVersion = $ReleaseVersion; PackagePath = $packagePath; PackageSha256 = $packageSha; PackageBytes = $package.Length
    Files = $files; PayloadCount = $files.Count; SignerThumbprint = $leaf; Signed = $signed; Retained = $retained
    VerificationSha256 = $verification.Sha256; PreparedSha256 = $prepared.Sha256; SigningSha256 = $signing.Sha256
    InventorySha256 = $inventorySha
  }
}

function Test-DeveloperInstallerPublishSignatures {
  # Authenticode on the exact archive bytes, bound to the signing receipt.
  [CmdletBinding()]
  [OutputType([pscustomobject[]])]
  param([Parameter(Mandatory)][pscustomobject]$Evidence, [Parameter(Mandatory)][string]$ScratchRoot)
  if (Test-Path -LiteralPath $ScratchRoot) { throw 'Signature scratch folder already exists.' }
  $null = New-Item -ItemType Directory -Path $ScratchRoot
  $targets = @(
    foreach ($file in $Evidence.Signed) {
      [pscustomobject]@{ Kind = 'Signed'; Path = [string]$file.Name; Sha256 = [string]$file.Sha256
        Signer = [string]$file.SignerThumbprint; Timestamp = [string]$file.TimestampThumbprint }
    }
    foreach ($file in $Evidence.Retained) {
      [pscustomobject]@{ Kind = 'Retained'; Path = [string]$file.Path; Sha256 = [string]$file.Signature.Sha256
        Signer = [string]$file.Signature.SignerThumbprint; Timestamp = [string]$file.Signature.TimestampThumbprint }
    }
  )
  $archive = [IO.Compression.ZipFile]::OpenRead($Evidence.PackagePath)
  try {
    foreach ($target in $targets) {
      $entry = $archive.GetEntry("package/app/$($target.Path)")
      if ($null -eq $entry) { throw "Signed archive entry '$($target.Path)' is missing." }
      $destination = Join-Path $ScratchRoot $target.Path.Replace('/', '\')
      $null = [IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($destination))
      [IO.Compression.ZipFileExtensions]::ExtractToFile($entry, $destination, $false)
      $result = Assert-ApplicationReleaseSignedFile -Path $destination -ExpectedSignerThumbprint $target.Signer
      if ([string]$result.Sha256 -ine $target.Sha256 -or [string]$result.SignerThumbprint -cne $target.Signer -or
          [string]$result.TimestampThumbprint -cne $target.Timestamp) {
        throw "Signature binding mismatch at '$($target.Path)'."
      }
      [pscustomobject]@{
        Kind = $target.Kind; Path = $target.Path; Sha256 = [string]$result.Sha256; SignerThumbprint = [string]$result.SignerThumbprint
        TimestampThumbprint = [string]$result.TimestampThumbprint; TimestampGenTimeUtc = [string]$result.TimestampGenTimeUtc
      }
    }
  } finally {
    $archive.Dispose()
  }
}

function Invoke-DeveloperInstallerFeedRequest {
  # The only place the ProGet key exists: resolved by SecretName just before the call, cleared after it.
  [CmdletBinding()]
  param(
    [Parameter(Mandatory)][ValidateSet('Download', 'Upload')][string]$Operation,
    [Parameter(Mandatory)][string]$Uri,
    [Parameter(Mandatory)][string]$SecretName,
    [Parameter(Mandatory)][string]$Path
  )
  $fn = 'Invoke-DeveloperInstallerFeedRequest'
  $mn = 'ATAP.Utilities.BuildTooling.BuildMaster'
  $key = $null
  $headers = $null
  $failure = $null
  try {
    try {
      $key = [string](Get-SecretATAP -SecretName $SecretName -SecretStoreType BitwardenSecretsManager -ErrorAction Stop)
    } catch {
      $key = $null
      $failure = "($($_.Exception.GetType().Name))"
    }
    if ([string]::IsNullOrEmpty($key)) {
      # Marked so the caller reports a secret failure, never an ambiguous feed answer. No secret text is carried.
      $exception = [InvalidOperationException]::new("SecretName '$SecretName' did not resolve$(if ($failure) { " $failure" }).")
      $exception.Data['DeveloperInstallerSecretFailure'] = $true
      throw $exception
    }
    $headers = @{ 'X-ApiKey' = $key }
    if ($Operation -eq 'Download') {
      Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Debug -Message "Calling $Uri" -Tag 'WebRequestCall'
      Invoke-WebRequest -Uri $Uri -Headers $headers -OutFile $Path -MaximumRedirection 0 -TimeoutSec 300 -ErrorAction Stop | Out-Null
      Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Debug -Message "Successfully returned from $Uri" -Tag 'WebRequestCall'
    } else {
      Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Debug -Message "Calling $Uri" -Tag 'RestCall'
      Invoke-RestMethod -Uri $Uri -Method Post -InFile $Path -ContentType 'application/zip' -Headers $headers -MaximumRedirection 0 -TimeoutSec 600 -ErrorAction Stop | Out-Null
      Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Debug -Message "Successfully returned from $Uri" -Tag 'RestCall'
    }
  } finally {
    $key = $null
    $headers = $null
  }
}

function Get-DeveloperInstallerHttpStatus {
  # The HTTP status of a failed web call, or $null when there was no response.
  [CmdletBinding()]
  [OutputType([object])]
  param([Parameter(Mandatory)][Management.Automation.ErrorRecord]$ErrorRecord)
  $response = $ErrorRecord.Exception.PSObject.Properties['Response']
  if ($null -eq $response -or $null -eq $response.Value) { return $null }
  try { return [int]$response.Value.StatusCode } catch { return $null }
}

function Get-DeveloperInstallerFailureText {
  # Exception type and HTTP status only; response bodies and secrets are never logged.
  [CmdletBinding()]
  [OutputType([string])]
  param([Parameter(Mandatory)][Management.Automation.ErrorRecord]$ErrorRecord)
  $status = Get-DeveloperInstallerHttpStatus -ErrorRecord $ErrorRecord
  "$($ErrorRecord.Exception.GetType().Name), $(if ($null -ne $status) { "HTTP $status" } else { 'no HTTP response' })"
}

function Get-DeveloperInstallerFeedState {
  # 'Present' when the feed holds exactly these bytes, 'Absent' on HTTP 404; anything else is a refusal.
  [CmdletBinding()]
  [OutputType([string])]
  param(
    [Parameter(Mandatory)][string]$Uri,
    [Parameter(Mandatory)][string]$SecretName,
    [Parameter(Mandatory)][string]$OutFile,
    [Parameter(Mandatory)][pscustomobject]$Evidence
  )
  if (Test-Path -LiteralPath $OutFile) { throw "Feed evidence '$OutFile' already exists; never overwrite it." }
  try {
    Invoke-DeveloperInstallerFeedRequest -Operation Download -Uri $Uri -SecretName $SecretName -Path $OutFile
  } catch {
    if ($_.Exception.Data['DeveloperInstallerSecretFailure']) { throw }
    $status = Get-DeveloperInstallerHttpStatus -ErrorRecord $_
    $failure = Get-DeveloperInstallerFailureText -ErrorRecord $_
    if (Test-Path -LiteralPath $OutFile) { Move-Item -LiteralPath $OutFile -Destination "$OutFile.partial" }
    if ($status -eq 404) { return 'Absent' }
    throw "Feed read of '$Uri' was ambiguous ($failure); refusing to publish."
  }
  if (!(Test-Path -LiteralPath $OutFile -PathType Leaf) -or (Get-Item -LiteralPath $OutFile).Length -eq 0) {
    throw "Feed read of '$Uri' returned no package; refusing to publish."
  }
  $sha = (Get-FileHash -LiteralPath $OutFile -Algorithm SHA256).Hash
  if ($sha -ine $Evidence.PackageSha256) {
    throw "The feed already holds this version with different bytes ($sha). Versions are immutable; never overwrite."
  }
  Assert-DeveloperInstallerPackage -PackagePath $OutFile -ReleaseVersion $Evidence.ReleaseVersion -ExpectedSha256 $sha -Files $Evidence.Files
  return 'Present'
}

function Write-DeveloperInstallerPublishJson {
  # Write-once evidence; returns the file's SHA-256.
  [CmdletBinding()]
  [OutputType([string])]
  param([Parameter(Mandatory)][string]$Path, [Parameter(Mandatory)][object]$Object)
  $Object | ConvertTo-Json -Depth 10 | Out-File -LiteralPath $Path -NoClobber
  (Get-FileHash -LiteralPath $Path -Algorithm SHA256).Hash
}

function Invoke-DeveloperInstallerPublish {
  <#
  .SYNOPSIS
    Places the verified, signed Developer Installer package of one signing build on releasebundle-experimental.
  .DESCRIPTION
    Validates the signing build's evidence chain, signature and inventory binding and exact bytes, probes the
    feed, uploads only when the version is absent, reads the package back and records a verified receipt.
  .PARAMETER BuildToolingSourcePath
    Frozen, clean ATAP.Utilities clone that holds this runner; also the source of Get-SecretATAP.
  .PARAMETER ToolingCommit
    The full commit of that clone.
  .PARAMETER SourceOutputRoot
    The output root of the signing build (the folder that holds Build-<SourceBuildId>).
  .PARAMETER SourceBuildId
    The BuildMaster build that prepared and signed the package.
  .PARAMETER ReleaseVersion
    The installer version; no build metadata.
  .PARAMETER ExpectedPackageSha256
    The SHA-256 of the signed package to publish.
  .PARAMETER PublishOutputRoot
    The output root of this publication build.
  .PARAMETER BuildMasterBuildId
    This publication build.
  .PARAMETER ProGetUrl
    https://utat022:50000.
  .PARAMETER ProGetApiKeySecretName
    ProGet.BuildMaster.API.Key.utat022 (a SecretName, never a value).
  .OUTPUTS
    PSCustomObject: the publication receipt, or a preview under -WhatIf.
  .EXAMPLE
    Invoke-DeveloperInstallerPublish -BuildToolingSourcePath $clone -ToolingCommit $commit -SourceOutputRoot 'D:\ATAPArtifacts\BuildMaster\Installer-R5' -SourceBuildId 21771 -ReleaseVersion '0.1.8' -ExpectedPackageSha256 $sha -PublishOutputRoot 'D:\ATAPArtifacts\BuildMaster\Installer-Publish' -BuildMasterBuildId $id -ProGetUrl 'https://utat022:50000' -ProGetApiKeySecretName 'ProGet.BuildMaster.API.Key.utat022'
  .NOTES
    D18-08A / CL-D18-09. No rebuild, no re-sign, no promotion beyond Experimental.
  #>
  [CmdletBinding(SupportsShouldProcess)]
  [OutputType([pscustomobject])]
  param(
    [Parameter(Mandatory)][string]$BuildToolingSourcePath,
    [Parameter(Mandatory)][ValidatePattern('\A[0-9a-f]{40}\z')][string]$ToolingCommit,
    [Parameter(Mandatory)][string]$SourceOutputRoot,
    [Parameter(Mandatory)][ValidateRange(1, 2147483647)][int]$SourceBuildId,
    [Parameter(Mandatory)][ValidatePattern('\A(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\z')][string]$ReleaseVersion,
    [Parameter(Mandatory)][ValidatePattern('\A[0-9A-Fa-f]{64}\z')][string]$ExpectedPackageSha256,
    [Parameter(Mandatory)][string]$PublishOutputRoot,
    [Parameter(Mandatory)][ValidateRange(1, 2147483647)][int]$BuildMasterBuildId,
    [Parameter(Mandatory)][string]$ProGetUrl,
    [Parameter(Mandatory)][string]$ProGetApiKeySecretName
  )

  BEGIN {
    $fn = 'Invoke-DeveloperInstallerPublish'
    $mn = 'ATAP.Utilities.BuildTooling.BuildMaster'
    Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Verbose -Message "Starting $fn for signing build $SourceBuildId, version $ReleaseVersion, publish build $BuildMasterBuildId"
    # Helper-load fallback while running from source; the shared helpers are never edited by this route.
    foreach ($helper in @(
        @{ Command = 'Assert-DeveloperInstallerPackage'; File = 'DeveloperInstallerVerification.ps1' }
        @{ Command = 'Assert-ApplicationReleaseSignedFile'; File = 'ApplicationReleaseAuthenticodeSigning.ps1' }
      )) {
      if (!(Get-Command -Name $helper.Command -ErrorAction SilentlyContinue)) { . (Join-Path $PSScriptRoot $helper.File) }
    }
    $policy = Get-DeveloperInstallerPublishPolicy
    if ($ProGetUrl.TrimEnd('/') -cne $policy.ProGetUrl) { throw "ProGet URL must be $($policy.ProGetUrl)." }
    if ($ProGetApiKeySecretName -cne $policy.ApiKeySecretName) { throw "ProGet SecretName must be $($policy.ApiKeySecretName)." }
    if ($BuildMasterBuildId -eq $SourceBuildId) { throw 'The publication build must not be the signing build.' }
  }

  PROCESS {
    $ErrorActionPreference = 'Stop'
    Set-StrictMode -Version Latest
    Assert-DeveloperInstallerPublishIdentity
    Assert-DeveloperInstallerPublishTooling -Path $BuildToolingSourcePath -Commit $ToolingCommit

    $sourceBuildRoot = Get-DeveloperInstallerPublishRoot -Root $SourceOutputRoot -Leaf "Build-$SourceBuildId"
    if (!(Test-Path -LiteralPath $sourceBuildRoot -PathType Container)) { throw "Missing signing build folder for build $SourceBuildId." }
    if ((Get-Item -LiteralPath $sourceBuildRoot -Force).Attributes -band [IO.FileAttributes]::ReparsePoint) {
      throw 'Linked Developer Installer build folders are not allowed.'
    }
    $publishRoot = Get-DeveloperInstallerPublishRoot -Root $PublishOutputRoot -Leaf "Publish-$BuildMasterBuildId"
    if ($publishRoot.StartsWith("$sourceBuildRoot\", [StringComparison]::OrdinalIgnoreCase)) {
      throw 'The publication folder must not be inside the signing build folder.'
    }
    if (Test-Path -LiteralPath $publishRoot) { throw 'This publication build already ran. Preserve it and use a new build.' }

    $evidence = Get-DeveloperInstallerPublishEvidence -SourceBuildRoot $sourceBuildRoot -SourceBuildId $SourceBuildId `
      -ReleaseVersion $ReleaseVersion -ExpectedPackageSha256 $ExpectedPackageSha256
    $baseUrl = $policy.ProGetUrl
    $downloadUri = "$baseUrl/upack/$($policy.Feed)/download/$($policy.ProductId)/$ReleaseVersion"
    $uploadUri = "$baseUrl/upack/$($policy.Feed)/upload"
    $target = "$($policy.ProductId) $ReleaseVersion ($($evidence.PackageSha256)) on $($policy.Feed)"
    if (!$PSCmdlet.ShouldProcess($target, 'Publish')) {
      return [pscustomobject]@{
        Result = 'Preview'; ProductId = $policy.ProductId; ReleaseVersion = $ReleaseVersion; Feed = $policy.Feed
        PackageSha256 = $evidence.PackageSha256; PayloadCount = $evidence.PayloadCount; SourceBuildId = $SourceBuildId
      }
    }

    $null = New-Item -ItemType Directory -Path $publishRoot
    $feedRoot = (New-Item -ItemType Directory -Path (Join-Path $publishRoot 'Feed')).FullName
    $request = [ordered]@{
      Utc = [datetime]::UtcNow.ToString('o'); BuildMasterBuildId = $BuildMasterBuildId; ToolingCommit = $ToolingCommit
      ProductId = $policy.ProductId; ReleaseVersion = $ReleaseVersion; Feed = $policy.Feed; ProGetUrl = $baseUrl
      ApiKeySecretName = $ProGetApiKeySecretName; SourceBuildId = $SourceBuildId; SourceCommit = $evidence.SourceCommit
      PackagePath = $evidence.PackagePath; PackageSha256 = $evidence.PackageSha256; PackageBytes = $evidence.PackageBytes
      PayloadCount = $evidence.PayloadCount; SourceVerificationSha256 = $evidence.VerificationSha256
      SourcePreparedSha256 = $evidence.PreparedSha256; SourceSigningSha256 = $evidence.SigningSha256
      SourceInventorySha256 = $evidence.InventorySha256
    }
    $requestSha = Write-DeveloperInstallerPublishJson -Path (Join-Path $publishRoot 'Publication-Request.json') -Object $request

    $signatures = @(Test-DeveloperInstallerPublishSignatures -Evidence $evidence -ScratchRoot (Join-Path $publishRoot 'Signatures'))
    if ($signatures.Count -ne (@($evidence.Signed).Count + @($evidence.Retained).Count)) { throw 'Incomplete signature check.' }

    # Helper-load fallback for the secret resolver; the key itself is resolved only inside Invoke-DeveloperInstallerFeedRequest.
    if (!(Get-Command -Name Get-SecretATAP -ErrorAction SilentlyContinue)) {
      . (Join-Path $BuildToolingSourcePath 'src\ATAP.Utilities.BuildTooling.Secrets.PowerShell\public\Get-SecretATAP.ps1')
    }
    $feedArguments = @{ Uri = $downloadUri; SecretName = $ProGetApiKeySecretName; Evidence = $evidence }
    $before = Get-DeveloperInstallerFeedState @feedArguments -OutFile (Join-Path $feedRoot 'Before.upack')
    $uploadError = $null
    if ($before -ceq 'Present') {
      $feedState = 'AlreadyPresentSameBytes'
      $readbackPath = Join-Path $feedRoot 'Before.upack'
    } else {
      try {
        Invoke-DeveloperInstallerFeedRequest -Operation Upload -Uri $uploadUri -SecretName $ProGetApiKeySecretName -Path $evidence.PackagePath
      } catch {
        if ($_.Exception.Data['DeveloperInstallerSecretFailure']) { throw }
        # Never retry blindly: the readback below decides.
        $uploadError = Get-DeveloperInstallerFailureText -ErrorRecord $_
        Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Error -Message "Upload to $($policy.Feed) reported $uploadError; reading the feed back."
      }
      $readbackPath = Join-Path $feedRoot 'After.upack'
      $after = Get-DeveloperInstallerFeedState @feedArguments -OutFile $readbackPath
      if ($after -cne 'Present') {
        throw "The feed does not hold $target after upload$(if ($uploadError) { " ($uploadError)" })."
      }
      $feedState = if ($uploadError) { 'UploadedConfirmedByReadback' } else { 'Uploaded' }
    }

    $receipt = [ordered]@{
      Result = 'Published'; Utc = [datetime]::UtcNow.ToString('o'); BuildMasterBuildId = $BuildMasterBuildId
      ToolingCommit = $ToolingCommit; Identity = [Security.Principal.WindowsIdentity]::GetCurrent().Name
      ProductId = $policy.ProductId; ReleaseVersion = $ReleaseVersion; FeedVersion = $ReleaseVersion
      Feed = $policy.Feed; ProGetUrl = $baseUrl; DownloadUri = $downloadUri; FeedState = $feedState; UploadError = $uploadError
      ApiKeySecretName = $ProGetApiKeySecretName; PackagePath = $evidence.PackagePath; PackageSha256 = $evidence.PackageSha256
      PackageBytes = $evidence.PackageBytes; PayloadCount = $evidence.PayloadCount; ArchiveEntries = $evidence.PayloadCount + 1
      ReadbackPath = $readbackPath; ReadbackSha256 = (Get-FileHash -LiteralPath $readbackPath -Algorithm SHA256).Hash
      SignerThumbprint = $evidence.SignerThumbprint; Signatures = $signatures
      SourceBuildId = $SourceBuildId; SourceCommit = $evidence.SourceCommit; SourceVerificationSha256 = $evidence.VerificationSha256
      SourcePreparedSha256 = $evidence.PreparedSha256; SourceSigningSha256 = $evidence.SigningSha256
      SourceInventorySha256 = $evidence.InventorySha256; RequestSha256 = $requestSha
    }
    if ($receipt.ReadbackSha256 -ine $evidence.PackageSha256) { throw 'Readback bytes differ from the published package.' }
    $null = Write-DeveloperInstallerPublishJson -Path (Join-Path $publishRoot 'Installer-Publication.json') -Object $receipt
    Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Important -Message "Published $target; state $feedState; receipt in $publishRoot."
    [pscustomobject]$receipt
  }

  END {
    Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Verbose -Message "Leaving $fn"
  }
}

if ($MyInvocation.InvocationName -ne '.' -and $MyInvocation.InvocationName -ne '&') {
  $ErrorActionPreference = 'Stop'
  $ConfirmPreference = 'None'
  try {
    Import-Module PSFramework -ErrorAction Stop
    if ([string]::IsNullOrWhiteSpace($BuildToolingSourcePath)) { throw 'BuildToolingSourcePath is required.' }
    # Same bootstrap as the other stage runners, so Get-SecretATAP can resolve the vault under the service identity.
    . (Join-Path $PSScriptRoot 'BuildMasterRunContext.Common.ps1')
    Initialize-LocalHostSettings -SourcePath $BuildToolingSourcePath
    $bound = @{}
    foreach ($name in $PSBoundParameters.Keys) { $bound[$name] = $PSBoundParameters[$name] }
    Invoke-DeveloperInstallerPublish @bound -Confirm:$false | ConvertTo-Json -Depth 8
    exit 0
  } catch {
    [Console]::Error.WriteLine($_.Exception.Message)
    exit 1
  }
}
