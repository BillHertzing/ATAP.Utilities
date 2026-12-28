#Requires -Version 7.5
# Independent verification entry point for BoltOnRelease-5Stage.
#
# Started by the stage runner as a separate process after signing. It reads only closed files (the
# approval request, the signing record, the frozen unsigned payload and the signed payload), uses no
# private key and no secret, and writes one verification record. It shares no code with the signing
# step: the checks are in BoltOnReleaseVerification.ps1.
# Dot-sourcing defines one function; `pwsh -File` runs the guarded block at the bottom.
[CmdletBinding()]
param(
  [string]$RequestPath,
  [string]$SignaturesPath,
  [string]$UnsignedRoot,
  [string]$SignedRoot,
  [string]$OutputPath
)

function Invoke-BoltOnReleaseVerification {
  <#
  .SYNOPSIS
    Verifies a signed BoltOn release payload and writes the verification record.
  .DESCRIPTION
    Resolves the product and its pinned signer from the boundary, takes each file's signing window from the
    signing record, and runs Test-BoltOnReleaseSignedOutput. The record is written whether verification
    passes or fails; status is 'Verified' or 'Failed'.
  .PARAMETER RequestPath
    The closed approval request written by the Prepare stage.
  .PARAMETER SignaturesPath
    The closed signing record written by the signing step.
  .PARAMETER UnsignedRoot
    Folder holding the frozen unsigned payload.
  .PARAMETER SignedRoot
    Folder holding the signed payload.
  .PARAMETER OutputPath
    Verification record to write; must not exist.
  .OUTPUTS
    PSCustomObject with status and the record path.
  .EXAMPLE
    Invoke-BoltOnReleaseVerification -RequestPath $r -SignaturesPath $s -UnsignedRoot $u -SignedRoot $o -OutputPath $v
  .NOTES
    Runs as the BuildMaster service identity (Bill, 2026-12-10).
  .LINK
    Plans/BoltOnReleaseVerification.ps1
  #>
  [CmdletBinding()]
  [OutputType([pscustomobject])]
  param(
    [Parameter(Mandatory)][ValidateScript({ Test-Path -LiteralPath $_ -PathType Leaf })][string]$RequestPath,
    [Parameter(Mandatory)][ValidateScript({ Test-Path -LiteralPath $_ -PathType Leaf })][string]$SignaturesPath,
    [Parameter(Mandatory)][ValidateScript({ Test-Path -LiteralPath $_ -PathType Container })][string]$UnsignedRoot,
    [Parameter(Mandatory)][ValidateScript({ Test-Path -LiteralPath $_ -PathType Container })][string]$SignedRoot,
    [Parameter(Mandatory)][ValidateNotNullOrEmpty()][string]$OutputPath
  )

  BEGIN {
    $fn = 'Invoke-BoltOnReleaseVerification'
    $mn = 'ATAP.Utilities.BuildTooling.BuildMaster'
    Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Verbose -Message "Entering $fn"
    . (Join-Path $PSScriptRoot 'ApplicationReleaseAuthenticodeSigning.ps1')
    . (Join-Path $PSScriptRoot 'BoltOnReleaseAuthenticodeSigning.ps1')
    . (Join-Path $PSScriptRoot 'BoltOnReleaseVerification.ps1')
    if (Test-Path -LiteralPath $OutputPath) { throw "Verification record '$OutputPath' already exists." }
  }

  PROCESS {
    $record = [ordered]@{
      documentType = 'BoltOnReleaseVerification'; schemaVersion = 1; status = 'Failed'
      verifiedBy = "$env:USERDOMAIN\$env:USERNAME"; processId = $PID
      requestSha256 = (Get-FileHash -LiteralPath $RequestPath -Algorithm SHA256).Hash
      signaturesSha256 = (Get-FileHash -LiteralPath $SignaturesPath -Algorithm SHA256).Hash
    }
    try {
      $request = Get-Content -LiteralPath $RequestPath -Raw | ConvertFrom-Json -Depth 14 -DateKind String
      $signatures = Get-Content -LiteralPath $SignaturesPath -Raw | ConvertFrom-Json -Depth 14 -DateKind String
      $product = Get-BoltOnReleaseProduct -ProductId ([string]$request.productId) -ReleaseVersion ([string]$request.releaseVersion)
      $signer = Get-ApplicationReleaseOwnerSigner -Owner $product.Owner
      # Retained files are Foundation libraries, whoever owns the product.
      $foundation = Get-ApplicationReleaseOwnerSigner -Owner Foundation
      $policy = Get-BoltOnReleaseTimestampPolicy
      $record.productId = $product.ProductId
      $record.releaseVersion = [string]$request.releaseVersion
      $record.pins = [ordered]@{ leaf = $signer.LeafSha256; issuingCa = $signer.IssuingCaSha256; root = $signer.RootSha256; retainedLeaf = $foundation.LeafSha256; retainedIssuingCa = $foundation.IssuingCaSha256; retainedRoot = $foundation.RootSha256; timestampResponder = $policy.ResponderSha256; toleranceSeconds = $policy.ToleranceSeconds }
      if ($signatures.status -cne 'SignedPendingIndependentVerification' -or $signatures.requestSha256 -cne $record.requestSha256 -or
          $signatures.productId -cne $request.productId -or $signatures.releaseVersion -cne $request.releaseVersion) {
        throw 'The signing record does not belong to this approval request, or signing did not complete.'
      }
      $windows = @{}
      foreach ($file in $signatures.files) {
        if ([int]$file.exit -ne 0) { throw "The signing record shows a failed SignTool call for '$($file.path)'." }
        $windows[[string]$file.path] = [pscustomobject]@{
          signStartUtc = [DateTimeOffset]::Parse([string]$file.signStartUtc, [Globalization.CultureInfo]::InvariantCulture).UtcDateTime
          signEndUtc   = [DateTimeOffset]::Parse([string]$file.signEndUtc, [Globalization.CultureInfo]::InvariantCulture).UtcDateTime
        }
      }
      if (Compare-Object -ReferenceObject @($product.SignedFiles) -DifferenceObject @($windows.Keys) -CaseSensitive) {
        throw 'The files the signing record names are not exactly the files the boundary allows.'
      }
      $result = Test-BoltOnReleaseSignedOutput -UnsignedRoot $UnsignedRoot -SignedRoot $SignedRoot -Inventory @($request.inventory) `
        -SignedFileNames @($product.SignedFiles) -RetainedSignedFileNames @($product.RetainedSignedFiles) -RetainedSigner $foundation -SigningWindows $windows `
        -Signer $signer -TimestampSignerSha256 $policy.ResponderSha256 -ToleranceSeconds $policy.ToleranceSeconds
      $record.signedFiles = @($result.signedFiles)
      $record.retainedFiles = @($result.retainedFiles)
      $record.unchangedFileCount = $result.unchangedFileCount
      $record.status = 'Verified'
    } catch {
      $record.error = $_.Exception.Message
      Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Error -Message "Verification failed: $($_.Exception.Message)"
    }
    $record.completedUtc = [DateTimeOffset]::UtcNow.ToString('o')
    [IO.Directory]::CreateDirectory((Split-Path -Parent $OutputPath)) | Out-Null
    $text = (ConvertTo-Json -InputObject $record -Depth 10).Replace("`r`n", "`n") + "`n"
    $file = [IO.File]::Open($OutputPath, [IO.FileMode]::CreateNew, [IO.FileAccess]::Write, [IO.FileShare]::None)
    try { $bytes = [Text.UTF8Encoding]::new($false).GetBytes($text); $file.Write($bytes, 0, $bytes.Length); $file.Flush($true) } finally { $file.Dispose() }
    [pscustomobject]@{ Status = $record.status; Path = $OutputPath; Error = $record['error'] }
  }

  END { Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Verbose -Message "Leaving $fn" }
}

if ($MyInvocation.InvocationName -ne '.' -and $MyInvocation.InvocationName -ne '&') {
  $ErrorActionPreference = 'Stop'
  Import-Module PSFramework -ErrorAction Stop
  try {
    $bound = @{}
    foreach ($name in $PSBoundParameters.Keys) { $bound[$name] = $PSBoundParameters[$name] }
    $outcome = Invoke-BoltOnReleaseVerification @bound
    $outcome | ConvertTo-Json -Depth 4
    if ($outcome.Status -cne 'Verified') { exit 2 }
    exit 0
  } catch {
    [Console]::Error.WriteLine($_.Exception.Message)
    exit 1
  }
}
