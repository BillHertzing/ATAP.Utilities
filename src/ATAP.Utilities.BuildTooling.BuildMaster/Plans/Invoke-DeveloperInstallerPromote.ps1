<#
.SYNOPSIS
Promote one published Developer Installer package from its release-bundle feed to the next one.
.DESCRIPTION
Run with pwsh -File from DeveloperInstaller-Promote (CL-D23-42). One stage is one hop: Development, Integration, QA
or Production. The stage never builds, signs or uploads. It checks the evidence of the signing build, downloads the
package from every lower feed and compares the bytes, asks ProGet to promote it, and downloads it again from the
target feed. A lower feed without the package, other bytes anywhere, a version that a later feed already holds, or an
unclear feed answer is a refusal. The evidence functions come from Invoke-DeveloperInstallerPublish.ps1.
Dot-sourcing defines functions only; the guarded block at the bottom runs only under pwsh -File.
#>
[CmdletBinding(SupportsShouldProcess)]
param(
  [string]$BuildToolingSourcePath,
  [string]$ToolingCommit,
  [string]$Stage,
  [string]$SourceOutputRoot,
  [string]$SourceBuildId,
  [string]$ReleaseVersion,
  [string]$ExpectedPackageSha256,
  [string]$PromoteOutputRoot,
  [string]$BuildMasterBuildId,
  [string]$ReviewReceiptPath,
  [string]$ReviewReceiptSha256,
  [string]$ProGetUrl,
  [string]$ProGetApiKeySecretName
)

function Get-DeveloperInstallerPromoteTiers {
  # The five tiers in promotion order. A stage's lower feeds are all the tiers before it.
  [CmdletBinding()]
  [OutputType([string[]])]
  param()
  'Experimental', 'Development', 'Integration', 'QA', 'Production'
}

function Get-DeveloperInstallerPromoteFeed {
  [CmdletBinding()]
  [OutputType([string])]
  param([Parameter(Mandatory)][string]$Tier)
  if ((Get-DeveloperInstallerPromoteTiers) -cnotcontains $Tier) { throw "Unknown tier '$Tier'." }
  "releasebundle-$($Tier.ToLowerInvariant())"
}

function Assert-DeveloperInstallerReviewReceipt {
  # Production only: the PASS of another chat for exactly this package.
  [CmdletBinding()]
  param(
    [AllowEmptyString()][string]$Path,
    [AllowEmptyString()][string]$Sha256,
    [Parameter(Mandatory)][string]$ReleaseVersion,
    [Parameter(Mandatory)][string]$PackageSha256
  )
  $policy = Get-DeveloperInstallerPublishPolicy
  if ([string]::IsNullOrWhiteSpace($Path) -or $Sha256 -notmatch '\A[0-9A-Fa-f]{64}\z') {
    throw 'Production needs an independent review receipt and its SHA-256.'
  }
  if (![IO.Path]::IsPathFullyQualified($Path) -or !(Test-Path -LiteralPath $Path -PathType Leaf)) { throw 'The review receipt does not exist.' }
  if ((Get-FileHash -LiteralPath $Path -Algorithm SHA256).Hash -ine $Sha256) { throw 'The review receipt differs from its SHA-256.' }
  try { $receipt = Get-Content -LiteralPath $Path -Raw | ConvertFrom-Json } catch { throw 'The review receipt is not valid JSON.' }
  $value = @{}
  foreach ($name in 'Result', 'Action', 'ProductId', 'ReleaseVersion', 'PackageSha256', 'Reviewer') {
    $property = if ($receipt -is [pscustomobject]) { $receipt.PSObject.Properties[$name] }
    if ($null -eq $property -or $property.Value -isnot [string] -or [string]::IsNullOrWhiteSpace($property.Value)) {
      throw "The review receipt has no $name."
    }
    $value[$name] = $property.Value
  }
  if ($value.Result -cne 'PASS' -or $value.Action -cne 'PromoteToProduction' -or $value.ProductId -cne $policy.ProductId -or
      $value.ReleaseVersion -cne $ReleaseVersion -or $value.PackageSha256 -ine $PackageSha256) {
    throw 'The review receipt is not a PASS for promoting exactly this package to Production.'
  }
}

function Invoke-DeveloperInstallerPromoteRequest {
  # The ProGet promotion call. The key is resolved by SecretName just before the call and cleared after it.
  [CmdletBinding()]
  param(
    [Parameter(Mandatory)][string]$Uri,
    [Parameter(Mandatory)][hashtable]$Body,
    [Parameter(Mandatory)][string]$SecretName
  )
  $fn = 'Invoke-DeveloperInstallerPromoteRequest'
  $mn = 'ATAP.Utilities.BuildTooling.BuildMaster'
  $key = $null
  $headers = $null
  $failure = $null
  try {
    try {
      $key = [string](Get-SecretATAP -SecretName $SecretName -SecretStoreType BitwardenSecretsManager -ErrorAction Stop)
    } catch {
      $key = $null
      $failure = " ($($_.Exception.GetType().Name))"
    }
    if ([string]::IsNullOrEmpty($key)) {
      $exception = [InvalidOperationException]::new("SecretName '$SecretName' did not resolve$failure.")
      $exception.Data['DeveloperInstallerSecretFailure'] = $true
      throw $exception
    }
    $headers = @{ 'X-ApiKey' = $key }
    Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Debug -Message "Calling $Uri" -Tag 'RestCall'
    Invoke-RestMethod -Uri $Uri -Method Post -Body $Body -ContentType 'application/x-www-form-urlencoded' -Headers $headers -MaximumRedirection 0 -TimeoutSec 300 -ErrorAction Stop | Out-Null
    Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Debug -Message "Successfully returned from $Uri" -Tag 'RestCall'
  } finally {
    $key = $null
    $headers = $null
  }
}

function Invoke-DeveloperInstallerPromote {
  <#
  .SYNOPSIS
    Promotes the published Developer Installer package one feed further, with the same bytes.
  .PARAMETER BuildToolingSourcePath
    Frozen, clean ATAP.Utilities clone that holds this runner; also the source of Get-SecretATAP.
  .PARAMETER ToolingCommit
    The full commit of that clone.
  .PARAMETER Stage
    The tier whose feed receives the package: Development, Integration, QA or Production.
  .PARAMETER SourceOutputRoot
    The output root of the signing build (the folder that holds Build-<SourceBuildId>).
  .PARAMETER SourceBuildId
    The BuildMaster build that prepared and signed the package.
  .PARAMETER ReleaseVersion
    The installer version; no build metadata.
  .PARAMETER ExpectedPackageSha256
    The SHA-256 of the signed package. Every feed must hold exactly these bytes.
  .PARAMETER PromoteOutputRoot
    The output root of the promotion build. Each stage writes once, under Publish-<build>\<Stage>.
  .PARAMETER BuildMasterBuildId
    This promotion build.
  .PARAMETER ReviewReceiptPath
    Production only: the JSON receipt of the independent review.
  .PARAMETER ReviewReceiptSha256
    Production only: the SHA-256 of that receipt.
  .PARAMETER ProGetUrl
    https://utat022:50000.
  .PARAMETER ProGetApiKeySecretName
    ProGet.BuildMaster.API.Key.utat022 (a SecretName, never a value).
  .OUTPUTS
    PSCustomObject: the promotion receipt, or a preview under -WhatIf.
  .EXAMPLE
    Invoke-DeveloperInstallerPromote -Stage Development -BuildToolingSourcePath $clone -ToolingCommit $commit -SourceOutputRoot $signed -SourceBuildId 21827 -ReleaseVersion '0.1.23' -ExpectedPackageSha256 $sha -PromoteOutputRoot $out -BuildMasterBuildId $id -ProGetUrl 'https://utat022:50000' -ProGetApiKeySecretName 'ProGet.BuildMaster.API.Key.utat022'
  .NOTES
    CL-D23-42. No build, no signing, no upload. One hop for each stage.
  #>
  [CmdletBinding(SupportsShouldProcess)]
  [OutputType([pscustomobject])]
  param(
    [Parameter(Mandatory)][string]$BuildToolingSourcePath,
    [Parameter(Mandatory)][ValidatePattern('\A[0-9a-f]{40}\z')][string]$ToolingCommit,
    [Parameter(Mandatory)][ValidateSet('Development', 'Integration', 'QA', 'Production', IgnoreCase = $false)][string]$Stage,
    [Parameter(Mandatory)][string]$SourceOutputRoot,
    [Parameter(Mandatory)][ValidateRange(1, 2147483647)][int]$SourceBuildId,
    [Parameter(Mandatory)][ValidatePattern('\A(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\z')][string]$ReleaseVersion,
    [Parameter(Mandatory)][ValidatePattern('\A[0-9A-Fa-f]{64}\z')][string]$ExpectedPackageSha256,
    [Parameter(Mandatory)][string]$PromoteOutputRoot,
    [Parameter(Mandatory)][ValidateRange(1, 2147483647)][int]$BuildMasterBuildId,
    [AllowEmptyString()][string]$ReviewReceiptPath = '',
    [AllowEmptyString()][string]$ReviewReceiptSha256 = '',
    [Parameter(Mandatory)][string]$ProGetUrl,
    [Parameter(Mandatory)][string]$ProGetApiKeySecretName
  )

  BEGIN {
    $fn = 'Invoke-DeveloperInstallerPromote'
    $mn = 'ATAP.Utilities.BuildTooling.BuildMaster'
    Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Verbose -Message "Starting $fn for stage $Stage, version $ReleaseVersion, promotion build $BuildMasterBuildId"
    # Helper-load fallback while running from source; the shared helpers are never edited by this route.
    foreach ($helper in @(
        @{ Command = 'Assert-DeveloperInstallerPackage'; File = 'DeveloperInstallerVerification.ps1' }
        @{ Command = 'Assert-ApplicationReleaseSignedFile'; File = 'ApplicationReleaseAuthenticodeSigning.ps1' }
      )) {
      if (!(Get-Command -Name $helper.Command -ErrorAction SilentlyContinue)) { . (Join-Path $PSScriptRoot $helper.File) }
    }
    # Never dot-source this one here: its own parameter block would empty the parameters of the same name.
    if (!(Get-Command -Name Get-DeveloperInstallerPublishEvidence -ErrorAction SilentlyContinue)) {
      throw 'Load Invoke-DeveloperInstallerPublish.ps1 before calling Invoke-DeveloperInstallerPromote.'
    }
    $policy = Get-DeveloperInstallerPublishPolicy
    if ($ProGetUrl.TrimEnd('/') -cne $policy.ProGetUrl) { throw "ProGet URL must be $($policy.ProGetUrl)." }
    if ($ProGetApiKeySecretName -cne $policy.ApiKeySecretName) { throw "ProGet SecretName must be $($policy.ApiKeySecretName)." }
    if ($BuildMasterBuildId -eq $SourceBuildId) { throw 'The promotion build must not be the signing build.' }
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
    $stageRoot = Join-Path (Get-DeveloperInstallerPublishRoot -Root $PromoteOutputRoot -Leaf "Publish-$BuildMasterBuildId") $Stage
    if ($stageRoot.StartsWith("$sourceBuildRoot\", [StringComparison]::OrdinalIgnoreCase)) {
      throw 'The promotion folder must not be inside the signing build folder.'
    }
    if (Test-Path -LiteralPath $stageRoot) { throw "Stage $Stage already ran in this promotion build. Preserve it and use a new build." }

    $evidence = Get-DeveloperInstallerPublishEvidence -SourceBuildRoot $sourceBuildRoot -SourceBuildId $SourceBuildId `
      -ReleaseVersion $ReleaseVersion -ExpectedPackageSha256 $ExpectedPackageSha256
    if ($Stage -ceq 'Production') {
      Assert-DeveloperInstallerReviewReceipt -Path $ReviewReceiptPath -Sha256 $ReviewReceiptSha256 -ReleaseVersion $ReleaseVersion -PackageSha256 $evidence.PackageSha256
    }

    $tiers = @(Get-DeveloperInstallerPromoteTiers)
    $position = [Array]::IndexOf($tiers, $Stage)
    $lower = @($tiers[0..($position - 1)])
    $later = @($tiers | Select-Object -Skip ($position + 1))
    $fromFeed = Get-DeveloperInstallerPromoteFeed -Tier $tiers[$position - 1]
    $toFeed = Get-DeveloperInstallerPromoteFeed -Tier $Stage
    $baseUrl = $policy.ProGetUrl
    $target = "$($policy.ProductId) $ReleaseVersion ($($evidence.PackageSha256)) from $fromFeed to $toFeed"
    if (!$PSCmdlet.ShouldProcess($target, 'Promote')) {
      return [pscustomobject]@{
        Result = 'Preview'; Stage = $Stage; ProductId = $policy.ProductId; ReleaseVersion = $ReleaseVersion
        FromFeed = $fromFeed; ToFeed = $toFeed; PackageSha256 = $evidence.PackageSha256; SourceBuildId = $SourceBuildId
      }
    }

    $null = New-Item -ItemType Directory -Path $stageRoot
    if ($Stage -ceq 'Production') {
      # Keep the receipt itself, and prove that the copy is the one that was checked.
      $receiptCopy = Join-Path $stageRoot 'Review-Receipt.json'
      Copy-Item -LiteralPath $ReviewReceiptPath -Destination $receiptCopy
      if ((Get-FileHash -LiteralPath $receiptCopy -Algorithm SHA256).Hash -ine $ReviewReceiptSha256) { throw 'The review receipt changed while it was copied.' }
    }
    $feedRoot = (New-Item -ItemType Directory -Path (Join-Path $stageRoot 'Feed')).FullName
    $requestSha = Write-DeveloperInstallerPublishJson -Path (Join-Path $stageRoot 'Promotion-Request.json') -Object ([ordered]@{
        Utc = [datetime]::UtcNow.ToString('o'); Stage = $Stage; BuildMasterBuildId = $BuildMasterBuildId; ToolingCommit = $ToolingCommit
        ProductId = $policy.ProductId; ReleaseVersion = $ReleaseVersion; FromFeed = $fromFeed; ToFeed = $toFeed; ProGetUrl = $baseUrl
        ApiKeySecretName = $ProGetApiKeySecretName; SourceBuildId = $SourceBuildId; SourceCommit = $evidence.SourceCommit
        PackageSha256 = $evidence.PackageSha256; PackageBytes = $evidence.PackageBytes; SourceVerificationSha256 = $evidence.VerificationSha256
        ReviewReceiptSha256 = if ($Stage -ceq 'Production') { $ReviewReceiptSha256.ToUpperInvariant() } else { $null }
      })
    $signatures = @(Test-DeveloperInstallerPublishSignatures -Evidence $evidence -ScratchRoot (Join-Path $stageRoot 'Signatures'))
    if ($signatures.Count -ne (@($evidence.Signed).Count + @($evidence.Retained).Count)) { throw 'Incomplete signature check.' }

    # Helper-load fallback for the secret resolver; the key itself exists only inside the two request functions.
    if (!(Get-Command -Name Get-SecretATAP -ErrorAction SilentlyContinue)) {
      . (Join-Path $BuildToolingSourcePath 'src\ATAP.Utilities.BuildTooling.Secrets.PowerShell\public\Get-SecretATAP.ps1')
    }
    # 'Present' is only returned for exactly the signed bytes; other bytes and unclear answers throw.
    $read = {
      param([string]$Tier, [string]$Name)
      $feed = Get-DeveloperInstallerPromoteFeed -Tier $Tier
      try {
        Get-DeveloperInstallerFeedState -Uri "$baseUrl/upack/$feed/download/$($policy.ProductId)/$ReleaseVersion" `
          -SecretName $ProGetApiKeySecretName -OutFile (Join-Path $feedRoot "$Name.upack") -Evidence $evidence
      } catch { throw "${feed}: $($_.Exception.Message)" }
    }
    foreach ($tier in $lower) {
      if ((& $read $tier "Lower-$tier") -cne 'Present') {
        throw "$(Get-DeveloperInstallerPromoteFeed -Tier $tier) does not hold $($policy.ProductId) $ReleaseVersion. Promote one tier at a time."
      }
    }
    $promoteError = $null
    if ((& $read $Stage 'Before') -ceq 'Present') {
      $feedState = 'AlreadyPresentSameBytes'
      $readbackPath = Join-Path $feedRoot 'Before.upack'
    } else {
      foreach ($tier in $later) {
        if ((& $read $tier "Later-$tier") -ceq 'Present') {
          throw "$(Get-DeveloperInstallerPromoteFeed -Tier $tier) already holds this version, but $toFeed does not. A tier was skipped; settle that first."
        }
      }
      try {
        Invoke-DeveloperInstallerPromoteRequest -Uri "$baseUrl/api/promotions/promote" -SecretName $ProGetApiKeySecretName -Body @{
          name = $policy.ProductId; version = $ReleaseVersion; fromFeed = $fromFeed; toFeed = $toFeed
          comments = "$($policy.ProductId) $ReleaseVersion; BuildMaster build $BuildMasterBuildId; $Stage"
        }
      } catch {
        if ($_.Exception.Data['DeveloperInstallerSecretFailure']) { throw }
        # Never retry blindly: the readback below decides.
        $promoteError = Get-DeveloperInstallerFailureText -ErrorRecord $_
        Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Error -Message "Promotion to $toFeed reported $promoteError; reading the feed back."
      }
      $readbackPath = Join-Path $feedRoot 'After.upack'
      if ((& $read $Stage 'After') -cne 'Present') {
        throw "$toFeed does not hold $($policy.ProductId) $ReleaseVersion after the promotion$(if ($promoteError) { " ($promoteError)" })."
      }
      $feedState = if ($promoteError) { 'PromotedConfirmedByReadback' } else { 'Promoted' }
    }

    $readbackSha = (Get-FileHash -LiteralPath $readbackPath -Algorithm SHA256).Hash
    if ($readbackSha -ine $evidence.PackageSha256) { throw 'Readback bytes differ from the signed package.' }
    $receipt = [ordered]@{
      Result = 'Promoted'; Utc = [datetime]::UtcNow.ToString('o'); Stage = $Stage; BuildMasterBuildId = $BuildMasterBuildId
      ToolingCommit = $ToolingCommit; Identity = [Security.Principal.WindowsIdentity]::GetCurrent().Name
      ProductId = $policy.ProductId; ReleaseVersion = $ReleaseVersion; FromFeed = $fromFeed; ToFeed = $toFeed; FeedState = $feedState
      PromoteError = $promoteError; PackageSha256 = $evidence.PackageSha256; ReadbackSha256 = $readbackSha
      LowerFeedsChecked = @($lower | ForEach-Object { Get-DeveloperInstallerPromoteFeed -Tier $_ })
      SignaturesChecked = $signatures.Count; SignerThumbprint = $evidence.SignerThumbprint; SourceBuildId = $SourceBuildId
      SourceCommit = $evidence.SourceCommit; ReviewReceiptSha256 = if ($Stage -ceq 'Production') { $ReviewReceiptSha256.ToUpperInvariant() } else { $null }
      RequestSha256 = $requestSha
    }
    $null = Write-DeveloperInstallerPublishJson -Path (Join-Path $stageRoot 'Installer-Promotion.json') -Object $receipt
    Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Important -Message "Promoted $target; state $feedState; receipt in $stageRoot."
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
    # Only now: the parameter block of this script empties the variables of the same name in this scope.
    . (Join-Path $PSScriptRoot 'Invoke-DeveloperInstallerPublish.ps1')
    Invoke-DeveloperInstallerPromote @bound -Confirm:$false | ConvertTo-Json -Depth 8
    exit 0
  } catch {
    [Console]::Error.WriteLine($_.Exception.Message)
    exit 1
  }
}
