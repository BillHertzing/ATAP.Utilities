#Requires -Version 7.5
<#
.SYNOPSIS
Build, test, sign and verify one immutable Developer Installer package on UTAT022.
.DESCRIPTION
Run with pwsh -File from DeveloperInstaller-2Stage. Prepare builds the installer
and freezes its payload and compiled tests. Run the full suite separately under
the elevated test identity before advancing the same BuildMaster build to Sign.
Failures preserve the build directory for investigation. Correct forward with a new
build ID. Only a completed verification receipt qualifies for separate publication.
#>
[CmdletBinding(SupportsShouldProcess)]
param(
  [ValidateSet('Prepare','Sign')][string]$Stage,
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
    [Parameter(Mandatory)][ValidateSet('Prepare','Sign')][string]$Stage,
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
  $preparedPath = Join-Path $buildRoot 'Installer-Prepared.json'
  $signingPath = Join-Path $buildRoot 'Installer-Signing.json'
  if ($Stage -eq 'Prepare') {
    if (Test-Path -LiteralPath $buildRoot) { throw 'Developer Installer build already exists. Preserve it and use a new build ID.' }
  } else {
    if (!(Test-Path -LiteralPath $preparedPath -PathType Leaf)) { throw 'Sign requires a prepared build with this build ID.' }
    if ((Get-Item -LiteralPath $buildRoot -Force).Attributes -band [IO.FileAttributes]::ReparsePoint) {
      throw 'Linked Developer Installer build directories are not allowed.'
    }
    Assert-DeveloperInstallerBuildPath -BuildRoot $buildRoot -Path $preparedPath
    if ((Test-Path -LiteralPath $signingPath) -or (Test-Path -LiteralPath "$buildRoot/Installer-Verification.json")) {
      throw 'Signing was already attempted for this build. Preserve it and use a new build ID.'
    }
  }
  $SourcePath = (Resolve-Path -LiteralPath $SourcePath).Path
  Assert-DeveloperInstallerSource -SourcePath $SourcePath -SourceCommit $SourceCommit -ReleaseVersion $ReleaseVersion -EntryPoint $entry
  if (!$PSCmdlet.ShouldProcess("$product $ReleaseVersion at $SourceCommit", $Stage)) { return }

  Assert-DeveloperInstallerBuildIdentity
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
    $inputChecks = @{ BuildRoot=$buildRoot; SourceCommit=$SourceCommit; ReleaseVersion=$ReleaseVersion }
    if ($Stage -eq 'Prepare') {
      $null = New-Item -ItemType Directory -Path $buildRoot
      $published = & $helper -Mode Publish @arguments
      $inputs = Get-DeveloperInstallerPreparedInputs @inputChecks -Published $published
      $prepared = [pscustomobject]@{
        Result='Prepared'; Utc=[datetime]::UtcNow; BuildMasterBuildId=$BuildMasterBuildId
        ProductId=$product; ReleaseVersion=$ReleaseVersion; SourceCommit=$SourceCommit
        SourcePath=$SourcePath; OutputRoot=$buildRoot; PublishRoot=$publishRoot
        Published=$published; InventorySha256=$inputs.InventorySha256; TestInventorySha256=$inputs.TestInventorySha256
        ExecutableSha256=$inputs.ExecutableSha256; TestAssemblySha256=$inputs.TestAssemblySha256
      }
      $prepared | ConvertTo-Json -Depth 8 | Out-File -LiteralPath $preparedPath -NoClobber
      return $prepared
    }

    $prepared = Get-Content -LiteralPath $preparedPath -Raw | ConvertFrom-Json
    if ($prepared.Result -cne 'Prepared' -or $prepared.ProductId -cne $product -or
        $prepared.BuildMasterBuildId -ne $BuildMasterBuildId -or $prepared.ReleaseVersion -cne $ReleaseVersion -or
        $prepared.SourceCommit -cne $SourceCommit -or $prepared.SourcePath -ine $SourcePath -or
        $prepared.OutputRoot -ine $buildRoot -or $prepared.PublishRoot -ine $publishRoot) {
      throw 'Prepared installer build identity mismatch.'
    }
    $inputs = Get-DeveloperInstallerPreparedInputs @inputChecks -Published $prepared.Published
    foreach ($field in 'InventorySha256','TestInventorySha256','ExecutableSha256','TestAssemblySha256') {
      if ($inputs.$field -cne $prepared.$field) { throw "Prepared installer $field mismatch." }
    }
    $expected = $inputs.Files
    Assert-DeveloperInstallerBuildPath -BuildRoot $buildRoot -Path "$buildRoot/FullTests/Receipt.json"
    Assert-DeveloperInstallerBuildPath -BuildRoot $buildRoot -Path "$buildRoot/FullTests/Installer.trx"
    $full = & $helper -Mode VerifyTests @arguments
    if ($full.Result -cne 'Passed' -or [int]$full.Passed -lt 1513 -or [int]$full.Skipped -ne 18 -or
        $full.SourceCommit -cne $SourceCommit -or $full.ReleaseVersion -cne $ReleaseVersion -or
        $full.InventorySha256 -cne $inputs.InventorySha256 -or $full.TestInventorySha256 -cne $inputs.TestInventorySha256 -or
        [IO.Path]::GetFullPath($full.ReceiptPath) -ine (Join-Path $buildRoot 'FullTests/Receipt.json') -or
        [IO.Path]::GetFullPath($full.TrxPath) -ine (Join-Path $buildRoot 'FullTests/Installer.trx')) {
      throw 'Full elevated installer test proof mismatch.'
    }
    $proof = [pscustomobject]@{
      BuildMasterBuildId=$BuildMasterBuildId; PreparedSha256=(Get-FileHash -LiteralPath $preparedPath).Hash
      FullTests=$full; ReceiptSha256=(Get-FileHash -LiteralPath $full.ReceiptPath).Hash
      TrxSha256=(Get-FileHash -LiteralPath $full.TrxPath).Hash
    }
    if ($proof.TrxSha256 -cne $full.TrxSha256) { throw 'Full elevated installer TRX changed.' }
    $retained = @(Test-DeveloperInstallerRetainedSignatures -PublishRoot $publishRoot -Files $expected)
    $tool = Resolve-ApplicationReleaseSignTool -SignToolPath $SignToolPath
    $current = Get-ApplicationReleaseAdmittedSignerThumbprint -HostName utat022 -ProductId $product
    $signer = Test-ApplicationReleaseSignerAdmitted -HostName utat022 -ProductId $product -Thumbprint $current
    if ($signer -cne (Get-ApplicationReleaseOwnerSigner -Owner Consulting).Thumbprint) { throw 'Expected the current Consulting leaf.' }
    $paths = foreach ($name in $contract.SignedFileNames) { Join-Path $publishRoot $name }
    # One writer per prepared build. A partial signature failure must never be retried in place.
    $proof | ConvertTo-Json -Depth 8 | Out-File -LiteralPath $signingPath -NoClobber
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
      SignTool=$tool; Signed=$checks; Retained=$retained; Package=$package; Proof=$proof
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
    if (!$Stage) { throw 'Specify the Prepare or Sign stage of DeveloperInstaller-2Stage.' }
    . "$PSScriptRoot/ApplicationReleaseAuthenticodeSigning.ps1"
    . "$PSScriptRoot/DeveloperInstallerVerification.ps1"
    Invoke-DeveloperInstallerBuildMasterStage @PSBoundParameters | ConvertTo-Json -Depth 8
    exit 0
  } catch {
    [Console]::Error.WriteLine($_.Exception.Message)
    exit 1
  }
}
