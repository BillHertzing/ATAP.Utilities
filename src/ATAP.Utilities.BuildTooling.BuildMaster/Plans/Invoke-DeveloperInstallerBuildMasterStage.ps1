#Requires -Version 7.5
<#
.SYNOPSIS
Build, test, sign and verify one immutable Developer Installer package on UTAT022.
.DESCRIPTION
Run with pwsh -File from DeveloperInstaller-1Stage. The Ace entry point verifies both
fixture digests, builds the installer, checks its tests, and packages the signed tree.
Failures preserve the build directory for investigation. Correct forward with a new
build ID. Only a completed verification receipt qualifies for separate publication.
#>
[CmdletBinding(SupportsShouldProcess)]
param(
  [string]$SourcePath,
  [ValidatePattern('\A[0-9a-f]{40}\z')][string]$SourceCommit,
  [string]$ReleaseVersion,
  [ValidateRange(1,2147483647)][int]$BuildMasterBuildId,
  [string]$SignToolPath,
  [string]$OutputRoot,
  [string]$CoordinatorFoundationFixture,
  [string]$Core0131BundleFixture
)

function Assert-DeveloperInstallerBuildIdentity {
  if ([Environment]::MachineName -ine 'UTAT022' -or
      [Security.Principal.WindowsIdentity]::GetCurrent().Name -ine 'UTAT022\SvcBuildmaster') {
    throw 'Only the UTAT022 BuildMaster service identity can run this signing stage.'
  }
}

function Assert-DeveloperInstallerSource {
  [CmdletBinding()]
  param([string]$SourcePath, [string]$SourceCommit, [string]$ReleaseVersion, [string]$EntryPoint)

  # Verify the checkout before evaluating any script from it.
  $head = git -C $SourcePath rev-parse HEAD
  if ($LASTEXITCODE -or $head -cne $SourceCommit) { throw 'Installer source commit mismatch.' }
  $dirty = git -C $SourcePath status --porcelain --untracked-files=all
  if ($LASTEXITCODE -or $dirty) { throw 'Installer source must be clean.' }
  $null = git -C $SourcePath ls-files --error-unmatch -- $EntryPoint
  if ($LASTEXITCODE) { throw 'Untracked installer entry point.' }
  $version = Get-Content -LiteralPath "$SourcePath/AceOutpost.DeveloperInstaller/version.json" -Raw | ConvertFrom-Json
  if ($version.version -cne $ReleaseVersion) { throw 'Installer release version mismatch.' }
}

function Get-DeveloperInstallerBuildRoot {
  [CmdletBinding()]
  param([string]$OutputRoot, [int]$BuildMasterBuildId)

  if (![IO.Path]::IsPathFullyQualified($OutputRoot) -or
      ![IO.Path]::GetFullPath($OutputRoot).StartsWith('D:\ATAPArtifacts\', [StringComparison]::OrdinalIgnoreCase)) {
    throw 'Build output must be under D:\ATAPArtifacts on UTAT022.'
  }
  $directory = [IO.DirectoryInfo]::new([IO.Path]::GetFullPath($OutputRoot))
  for ($ancestor = $directory; $null -ne $ancestor; $ancestor = $ancestor.Parent) {
    if ($ancestor.Exists -and ($ancestor.Attributes -band [IO.FileAttributes]::ReparsePoint)) {
      throw 'Linked Developer Installer output directories are not allowed.'
    }
  }
  Join-Path $directory.FullName "Build-$BuildMasterBuildId"
}

function Invoke-DeveloperInstallerBuildMasterStage {
  [CmdletBinding(SupportsShouldProcess)]
  param(
    [Parameter(Mandatory)][string]$SourcePath,
    [Parameter(Mandatory)][ValidatePattern('\A[0-9a-f]{40}\z')][string]$SourceCommit,
    [Parameter(Mandatory)][string]$ReleaseVersion,
    [Parameter(Mandatory)][ValidateRange(1,2147483647)][int]$BuildMasterBuildId,
    [Parameter(Mandatory)][string]$SignToolPath,
    [Parameter(Mandatory)][string]$OutputRoot,
    [Parameter(Mandatory)][string]$CoordinatorFoundationFixture,
    [Parameter(Mandatory)][string]$Core0131BundleFixture
  )

  $ErrorActionPreference = 'Stop'
  Set-StrictMode -Version Latest
  $contract = Get-DeveloperInstallerSigningContract -ReleaseVersion $ReleaseVersion
  $product = 'AceOutpost.Installer'
  $entry = 'Deployment/InstallerRelease/New-DeveloperInstallerPackage.ps1'
  if ($contract.ProductId -cne $product -or $contract.ReleaseVersion -cne $ReleaseVersion -or
      $contract.PublishEntryPoint -cne $entry -or $contract.BundleEntryPoint -cne $entry -or
      (Get-ApplicationReleaseProductOwner -ProductId $product) -cne 'Consulting') {
    throw 'Developer Installer signing policy mismatch.'
  }
  Assert-DeveloperInstallerSignedSet -Names $contract.SignedFileNames
  $buildRoot = Get-DeveloperInstallerBuildRoot -OutputRoot $OutputRoot -BuildMasterBuildId $BuildMasterBuildId
  if (Test-Path -LiteralPath $buildRoot) { throw 'Developer Installer build already exists. Preserve it and use a new build ID.' }
  $SourcePath = (Resolve-Path -LiteralPath $SourcePath).Path
  Assert-DeveloperInstallerSource -SourcePath $SourcePath -SourceCommit $SourceCommit -ReleaseVersion $ReleaseVersion -EntryPoint $entry
  if (!$PSCmdlet.ShouldProcess("$product $ReleaseVersion at $SourceCommit", 'Build, test, sign and verify')) { return }

  Assert-DeveloperInstallerBuildIdentity
  $tool = Resolve-ApplicationReleaseSignTool -SignToolPath $SignToolPath
  $current = Get-ApplicationReleaseAdmittedSignerThumbprint -HostName utat022 -ProductId $product
  $signer = Test-ApplicationReleaseSignerAdmitted -HostName utat022 -ProductId $product -Thumbprint $current
  if ($signer -cne (Get-ApplicationReleaseOwnerSigner -Owner Consulting).Thumbprint) { throw 'Expected the current Consulting leaf.' }
  $null = New-Item -ItemType Directory -Path $buildRoot
  $publishRoot = Join-Path $buildRoot 'Publish'
  $helper = Join-Path $SourcePath $entry
  $arguments = @{
    SourcePath=$SourcePath; SourceCommit=$SourceCommit; ReleaseVersion=$ReleaseVersion
    OutputRoot=$buildRoot; PublishRoot=$publishRoot
  }
  $previousFoundation = $env:ATAP_COORDINATOR_FOUNDATION_FIXTURE
  $previousCore = $env:ATAP_CORE_0131_BUNDLE_FIXTURE
  try {
    $env:ATAP_COORDINATOR_FOUNDATION_FIXTURE = $CoordinatorFoundationFixture
    $env:ATAP_CORE_0131_BUNDLE_FIXTURE = $Core0131BundleFixture
    $published = & $helper -Mode Publish @arguments
    Assert-DeveloperInstallerSignedSet -Names $published.SignedFiles
    $expected = Get-DeveloperInstallerInventory -PublishRoot $publishRoot -InventoryPath $published.InventoryPath
    $retained = @(Test-DeveloperInstallerRetainedSignatures -PublishRoot $publishRoot -Files $expected)
    $paths = foreach ($name in $contract.SignedFileNames) { Join-Path $publishRoot $name }
    $signed = Invoke-ApplicationReleaseSignTool -SignTool $tool -Thumbprint $signer -FilePath $paths
    if ($signed.SignedCount -ne $paths.Count) { throw 'Incomplete Developer Installer signing.' }
    $checks = foreach ($path in $paths) {
      $result = Assert-ApplicationReleaseSignedFile -Path $path -ExpectedSignerThumbprint $signer
      $name = [IO.Path]::GetFileName($path)
      if ($result.Sha256 -eq $expected[$name]) { throw "No signature change at '$name'." }
      $expected[$name] = $result.Sha256
      $result
    }
    $package = & $helper -Mode Package @arguments
    $actual = Get-DeveloperInstallerInventory -PublishRoot $publishRoot -InventoryPath $package.InventoryPath
    if ($actual.Count -ne $expected.Count) { throw 'Payload membership changed during packaging.' }
    foreach ($key in $expected.Keys) {
      if ($actual[$key] -ne $expected[$key]) { throw "Unexpected change during packaging at '$key'." }
    }
    Assert-DeveloperInstallerPackage -PackagePath $package.PackagePath -ReleaseVersion $ReleaseVersion -ExpectedSha256 $package.Sha256 -Files $expected
    $receipt = [pscustomobject]@{
      Result='Verified'; Utc=[datetime]::UtcNow; BuildMasterBuildId=$BuildMasterBuildId
      ProductId=$product; ReleaseVersion=$ReleaseVersion; SourceCommit=$SourceCommit
      SignTool=$tool; Signed=$checks; Retained=$retained; Package=$package
      InventorySha256=(Get-FileHash -LiteralPath $package.InventoryPath).Hash
      PayloadCount=$expected.Count; Published=$false
    }
    $receipt | ConvertTo-Json -Depth 8 | Out-File -LiteralPath "$buildRoot/Installer-Verification.json" -NoClobber
    return $receipt
  } finally {
    $env:ATAP_COORDINATOR_FOUNDATION_FIXTURE = $previousFoundation
    $env:ATAP_CORE_0131_BUNDLE_FIXTURE = $previousCore
  }
}

if ($MyInvocation.InvocationName -ne '.' -and $MyInvocation.InvocationName -ne '&') {
  try {
    $ErrorActionPreference = 'Stop'
    . "$PSScriptRoot/ApplicationReleaseAuthenticodeSigning.ps1"
    . "$PSScriptRoot/DeveloperInstallerVerification.ps1"
    Invoke-DeveloperInstallerBuildMasterStage @PSBoundParameters | ConvertTo-Json -Depth 8
    exit 0
  } catch {
    [Console]::Error.WriteLine($_.Exception.Message)
    exit 1
  }
}
