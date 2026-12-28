#Requires -Version 7.0
# Executable BuildMaster adapter; dot-sourcing defines functions only.
[CmdletBinding()]
param(
  [string]$ContextPath,
  [string]$ExpectedContextSha256,
  [string]$Stage,
  [string]$BuildId
)

function Resolve-ApplicationReleaseSecret {
  <#
  .SYNOPSIS
    Resolves one release-stage secret through Get-SecretATAP with bounded Bitwarden 429 backoff.
  .DESCRIPTION
    Every UTAT022 account shares one Bitwarden machine-account token, and therefore one rate-limit
    budget, so a stage resolves its ProGet key once and retries only on HTTP 429 (Task 16.88.c).
    The wait honours the "Try again in N(s|m)" hint plus a 5-second margin, defaulting to 60 seconds.
    Any other failure, or the last attempt, rethrows. The secret value is never logged.
  .PARAMETER SecretName
    SecretName to resolve.
  .PARAMETER MaxAttempts
    Total attempts, including the first.
  .PARAMETER Sleep
    Wait implementation; injected by tests.
  .OUTPUTS
    The secret value as a string.
  #>
  [CmdletBinding()]
  param(
    [Parameter(Mandatory)][string]$SecretName,
    [ValidateRange(1, 5)][int]$MaxAttempts = 3,
    [scriptblock]$Sleep = { param([int]$Seconds) Start-Sleep -Seconds $Seconds }
  )
  $fn = 'Resolve-ApplicationReleaseSecret'
  $mn = 'ATAP.Utilities.BuildTooling.BuildMaster'
  for ($attempt = 1; ; $attempt++) {
    try {
      return [string](Get-SecretATAP -SecretName $SecretName -SecretStoreType BitwardenSecretsManager -ErrorAction Stop)
    } catch {
      $text = [string]$_.Exception.Message
      if ($attempt -ge $MaxAttempts -or $text -notmatch '429|Too Many Requests') { throw }
      $hint = [regex]::Match($text, 'Try again in (?<n>\d+)\s*(?<u>[sm])')
      $wait = 5 + $(if ($hint.Success) { [int]$hint.Groups['n'].Value * $(if ($hint.Groups['u'].Value -eq 'm') { 60 } else { 1 }) } else { 60 })
      Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Important -Message "Bitwarden rate limit (429) resolving '$SecretName'; attempt $attempt of $MaxAttempts, waiting $wait s." -Tag 'bws-429'
      & $Sleep $wait
    }
  }
}

function Invoke-ApplicationReleaseStage {
  <#
  .SYNOPSIS
    Publishes or promotes a previously prepared, hash-approved application bundle.
  .DESCRIPTION
    Verifies the immutable context, tooling, v2 archive, pinned database package,
    preceding stage evidence, and downloaded destination bytes. Never builds,
    applies a database, installs a service, or publishes external distributions.
    The product must be admitted by ApplicationReleaseAuthenticodeSigning.ps1, which also
    supplies the referenced database pin (Task 16.78). The adopted AceCommander experimental
    database dependency has one exact, Experimental-only context exception.
  .PARAMETER ContextPath
    Operator-approved nonsecret release context JSON.
  .PARAMETER ExpectedContextSha256
    Exact approved context hash bound by the BuildMaster build.
  .PARAMETER Stage
    One stage of the ordered five-tier release ladder.
  .PARAMETER BuildId
    BuildMaster build identity used to isolate stage evidence.
  .OUTPUTS
    PSCustomObject with the verified destination feed and immutable bundle hash.
  .EXAMPLE
    Invoke-ApplicationReleaseStage -ContextPath ./context.json -ExpectedContextSha256 $hash -Stage Experimental -BuildId 42
  .NOTES
    Caller must separately authorize feed mutation; WhatIf performs no I/O mutation.
  .LINK
    New-ReleaseBundle
  #>
  [CmdletBinding(SupportsShouldProcess)]
  param(
    [Parameter(Mandatory)][string]$ContextPath,
    [Parameter(Mandatory)][ValidatePattern('^[a-fA-F0-9]{64}$')][string]$ExpectedContextSha256,
    [Parameter(Mandatory)][ValidateSet('Experimental','Development','Integration','QA','Production')][string]$Stage,
    [Parameter(Mandatory)][ValidatePattern('^[0-9]+$')][string]$BuildId
  )
  begin {
    $fn = 'Invoke-ApplicationReleaseStage'
    $mn = 'ATAP.Utilities.BuildTooling.BuildMaster'
    $tiers = @('Experimental','Development','Integration','QA','Production')
    if ((Get-FileHash -LiteralPath $ContextPath -Algorithm SHA256).Hash -ine $ExpectedContextSha256) { throw 'Release context hash mismatch.' }
    $context = Get-Content -LiteralPath $ContextPath -Raw | ConvertFrom-Json
    $productId = [string]$context.productId
    $contextDatabase = if ($context.PSObject.Properties['databasePackageReference']) { $context.databasePackageReference } else { $null }
    $databaseSelector = @{ ReleaseVersion = [string]$context.version }
    if ($null -ne $contextDatabase -and $contextDatabase.PSObject.Properties['pinnedVersion']) {
      $databaseSelector.DatabasePackagePinnedVersion = [string]$contextDatabase.pinnedVersion
    }
    # Evaluate the approval boundary in a child scope so its Set-StrictMode does not leak here.
    $boundaryPath = Join-Path $PSScriptRoot 'ApplicationReleaseAuthenticodeSigning.ps1'
    $databaseAdmission = & {
      param($Path, $Product, $Selector)
      . $Path
      $null = Get-ApplicationReleaseAuthenticodeContract -ProductId $Product
      Get-ApplicationReleaseDatabaseAdmission -ProductId $Product @Selector
    } $boundaryPath $productId $databaseSelector
    # Stable SemVer only; build metadata is allowed because ProGet keys universal packages by the base version.
    $versionMatch = [regex]::Match([string]$context.version, '\A(?<base>(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*))(\+[0-9A-Za-z-]+(\.[0-9A-Za-z-]+)*)?\z')
    # Experimental Commander dependencies cannot enter the Production route through a changed
    # ceiling, a different database reference, or an omitted context reference.
    $successorCommander = $productId -ceq 'AceCommander' -and $versionMatch.Groups['base'].Value -ceq '0.1.20'
    if ($successorCommander -and ([string]$context.version -cne '0.1.20' -or
        [string]$context.feedVersion -cne '0.1.20' -or $context.ceilingTier -cne 'Production' -or
        [string]$context.experimentalFeed -cne 'releasebundle-experimental' -or
        $databaseAdmission.PinnedVersion -cne '0.1.37' -or $databaseAdmission.LifecycleCeiling -cne 'database-production' -or
        $databaseAdmission.Feed -cne 'database-stable' -or
        $databaseAdmission.NupkgSha256 -ine '844355FA8A75FC515FBDF040365DD79A0F3D16F8E2BDD766B135717F049B0C36')) {
      throw 'AceCommander 0.1.20 requires the exact Production database 0.1.37 admission and Experimental origin feed.'
    }
    # AceCommander 0.1.23, 0.1.24, 0.1.25, 0.1.26, 0.1.27 and 0.1.28 pair with database 0.1.43, retrieved from its Experimental origin feed (not on database-stable).
    $successorCommander043 = $productId -ceq 'AceCommander' -and (
      $versionMatch.Groups['base'].Value -cin @('0.1.23', '0.1.24', '0.1.25', '0.1.26', '0.1.27', '0.1.28') -or $databaseAdmission.PinnedVersion -ceq '0.1.43')
    if ($successorCommander043 -and ([string]$context.version -cnotin @('0.1.23', '0.1.24', '0.1.25', '0.1.26', '0.1.27', '0.1.28') -or
        [string]$context.feedVersion -cne [string]$context.version -or $context.ceilingTier -cne 'Production' -or
        [string]$context.experimentalFeed -cne 'releasebundle-experimental' -or
        $databaseAdmission.PinnedVersion -cne '0.1.43' -or $databaseAdmission.LifecycleCeiling -cne 'database-production' -or
        $databaseAdmission.Feed -cne 'database-experimental' -or
        $databaseAdmission.NupkgSha256 -ine 'E51B80DA3F003BBC5DF1865EA7F0994C9410616BD165B379DDE3E74107CAC0C2')) {
      throw 'AceCommander 0.1.23, 0.1.24, 0.1.25, 0.1.26, 0.1.27 and 0.1.28 require the exact Production database 0.1.43 admission and Experimental origin feed.'
    }
    $commanderDatabaseVersions = @('0.1.29', '0.1.30', '0.1.31', '0.1.32', '0.1.33', '0.1.34', '0.1.35', '0.1.36', '0.1.37', '0.1.38', '0.1.39', '0.1.40')
    $releaseBase = $versionMatch.Groups['base'].Value
    $productionCommander = $productId -ceq 'AceCommander' -and $releaseBase -cin $commanderDatabaseVersions
    if ($productionCommander -or $databaseAdmission.PinnedVersion -cin @('0.1.44', '0.1.45', '0.1.46', '0.1.47', '0.1.49', '0.1.50')) {
      $expectedDatabaseVersion = if ($releaseBase -ceq '0.1.40') { '0.1.50' } elseif ($releaseBase -ceq '0.1.39') { '0.1.49' } elseif ($releaseBase -ceq '0.1.38') { '0.1.47' } elseif ($releaseBase -ceq '0.1.37') { '0.1.46' } elseif ($releaseBase -ceq '0.1.36') { '0.1.45' } else { '0.1.44' }
      if (-not $productionCommander -or [string]$context.version -cne $releaseBase -or
          [string]$context.feedVersion -cne $releaseBase -or $context.ceilingTier -cne 'Production' -or
          [string]$context.experimentalFeed -cne 'releasebundle-experimental' -or
          $databaseAdmission.Id -cne 'ATAPUtilities.Database' -or
          $databaseAdmission.PinnedVersion -cne $expectedDatabaseVersion -or
          $databaseAdmission.CompatibleVersionRange -cne "[$expectedDatabaseVersion]" -or
          $databaseAdmission.LifecycleCeiling -cne 'database-production' -or
          $databaseAdmission.Feed -cne 'database-experimental' -or
          ($expectedDatabaseVersion -ceq '0.1.44' -and
            $databaseAdmission.NupkgSha256 -ine 'DEEE8CC9A9441F5BC1E44677D73B48DFE8F5BB354545821E4DB8C1CA062B6C24')) {
        throw "AceCommander $releaseBase requires the exact Production database $expectedDatabaseVersion admission and Experimental origin feed."
      }
    }
    $commander037 = -not ($successorCommander -or $successorCommander043 -or $productionCommander) -and $productId -ceq 'AceCommander' -and (
      $versionMatch.Groups['base'].Value -ceq '0.1.19' -or $databaseAdmission.PinnedVersion -ceq '0.1.37')
    $experimentalCommander = $commander037 -or ($productId -ceq 'AceCommander' -and (
      $databaseAdmission.PinnedVersion -ceq '0.1.19-Sprint.1' -or
      [string]$contextDatabase.pinnedVersion -ceq '0.1.19-Sprint.1' -or $context.ceilingTier -ceq 'Experimental'))
    if ($experimentalCommander) {
      if ($commander037 -and ([string]$context.version -cne '0.1.19' -or
          [string]$context.experimentalFeed -cne 'releasebundle-experimental')) {
        throw 'AceCommander database 0.1.37 requires release 0.1.19 and the Experimental application feed.'
      }
      $expectedPin = if ($commander037) { '0.1.37' } else { '0.1.19-Sprint.1' }
      $expectedHash = if ($commander037) {
        '844355FA8A75FC515FBDF040365DD79A0F3D16F8E2BDD766B135717F049B0C36'
      } else {
        'BA6ACB51DA41103D52A99C676096E9F1A35BBD1C9A4016F99633D96CE7828A2D'
      }
      if ($context.ceilingTier -cne 'Experimental' -or
          [string]$contextDatabase.id -cne 'ATAPUtilities.Database' -or
          [string]$contextDatabase.pinnedVersion -cne $expectedPin -or
          [string]$contextDatabase.compatibleVersionRange -cne "[$expectedPin]" -or
          [string]$contextDatabase.lifecycleCeiling -cne 'database-experimental' -or
          [string]$contextDatabase.feed -cne 'database-experimental' -or
          [string]$contextDatabase.nupkgSha256 -ine $expectedHash -or
          $databaseAdmission.PinnedVersion -cne $expectedPin -or
          $databaseAdmission.Feed -cne 'database-experimental' -or
          $databaseAdmission.NupkgSha256 -ine $expectedHash) {
        throw 'AceCommander experimental database requires the exact adopted context reference, feed, hash, and Experimental ceiling.'
      }
      if ($Stage -cne 'Experimental') { throw 'AceCommander experimental database dependency permits only the Experimental stage.' }
    }
    if ($productId -ceq 'AceCommander' -and -not $experimentalCommander) {
      if ($null -eq $contextDatabase -or
          (-not ($successorCommander -or $successorCommander043 -or $productionCommander) -and $databaseAdmission.PinnedVersion -cnotin @('0.1.20', '0.1.21')) -or
          [string]$databaseAdmission.NupkgSha256 -notmatch '\A[0-9a-fA-F]{64}\z' -or
          [string]$contextDatabase.id -cne $databaseAdmission.Id -or
          [string]$contextDatabase.pinnedVersion -cne $databaseAdmission.PinnedVersion -or
          [string]$contextDatabase.compatibleVersionRange -cne $databaseAdmission.CompatibleVersionRange -or
          [string]$contextDatabase.lifecycleCeiling -cne $databaseAdmission.LifecycleCeiling -or
          [string]$contextDatabase.feed -cne $databaseAdmission.Feed -or
          [string]$contextDatabase.nupkgSha256 -ine $databaseAdmission.NupkgSha256) {
        throw 'AceCommander Production requires the exact source-adopted database context reference, feed, and hash.'
      }
    }
    if (-not $versionMatch.Success -or (-not $experimentalCommander -and $context.ceilingTier -cne 'Production')) { throw "Expected a stable $productId Production-ceiling context (or its exact admitted Experimental-only dependency)." }
    $feedVersion = $versionMatch.Groups['base'].Value
    if ($context.PSObject.Properties['feedVersion'] -and [string]$context.feedVersion -cne $feedVersion) { throw 'Context feedVersion disagrees with the base of its version.' }
    if ($null -ne $contextDatabase -and ([string]$contextDatabase.id -cne $databaseAdmission.Id -or [string]$contextDatabase.pinnedVersion -cne $databaseAdmission.PinnedVersion -or
        ($databaseAdmission.CompatibleVersionRange -and [string]$contextDatabase.compatibleVersionRange -cne $databaseAdmission.CompatibleVersionRange) -or
        ($databaseAdmission.LifecycleCeiling -and [string]$contextDatabase.lifecycleCeiling -cne $databaseAdmission.LifecycleCeiling))) {
      throw "Context database reference is outside the admitted $productId release pin."
    }
    $contextDatabaseHash = if ($null -ne $contextDatabase -and $contextDatabase.PSObject.Properties['nupkgSha256']) { [string]$contextDatabase.nupkgSha256 } else { '' }
    $databaseHash = if ($databaseAdmission.NupkgSha256) {
      if ($contextDatabaseHash -and $contextDatabaseHash -ine $databaseAdmission.NupkgSha256) { throw 'Context database package hash conflicts with the admitted pin.' }
      [string]$databaseAdmission.NupkgSha256
    } else { $contextDatabaseHash }
    if ($databaseHash -notmatch '^[a-fA-F0-9]{64}$') { throw "No hash-approved database package hash for $productId; the release context must carry databasePackageReference.nupkgSha256." }
    if ([string]$context.bundleSha256 -notmatch '^[a-fA-F0-9]{64}$') { throw 'Invalid bundle hash.' }
    if ((Get-FileHash -LiteralPath $context.bundlePath -Algorithm SHA256).Hash -ine $context.bundleSha256) { throw 'Approved bundle hash mismatch.' }
    if ([string]$context.evidenceRoot -notmatch '[\\/]_generated[\\/]') { throw 'Stage evidence must be under _generated.' }
    foreach ($item in @($context.tooling)) {
      if ((Get-FileHash -LiteralPath $item.path -Algorithm SHA256).Hash -ine $item.sha256) { throw 'Release tooling hash mismatch.' }
    }
    if (@($context.tooling | Where-Object { $_.path -eq $context.bundleVerifier }).Count -ne 1 -or
        @($context.tooling | Where-Object { $_.path -eq $context.manifestSchema }).Count -ne 1) { throw 'Verifier and schema must be hash-bound.' }
    $uri = [uri]$context.proGetBaseUrl
    if ($uri.Scheme -cne 'https' -or $uri.UserInfo -or $uri.Query) { throw 'ProGet must have a credential-free HTTPS base URL.' }
    $position = $tiers.IndexOf($Stage)
    $feed = 'releasebundle-' + $Stage.ToLowerInvariant()
    $runRoot = Join-Path $context.evidenceRoot $BuildId
    if ($position -gt 0) {
      $priorPath = Join-Path $runRoot ($tiers[$position - 1] + '.json')
      $prior = Get-Content -LiteralPath $priorPath -Raw | ConvertFrom-Json
      if (-not $prior.success -or $prior.contextSha256 -ine $ExpectedContextSha256 -or $prior.bundleSha256 -ine $context.bundleSha256 -or $prior.buildId -cne $BuildId -or $prior.stage -cne $tiers[$position - 1]) { throw 'Preceding stage evidence does not match this approved build.' }
    }
  }
  process {
    if (-not $PSCmdlet.ShouldProcess("$productId $($context.version) -> $feed", 'Verify and advance immutable application bundle')) { return }
    Import-Module PSFramework -ErrorAction Stop
    $null = Get-Command Get-SecretATAP -ErrorAction Stop
    . $context.bundleVerifier
    [IO.Directory]::CreateDirectory($runRoot) | Out-Null
    $attemptRoot = Join-Path $runRoot ($Stage + '-' + [guid]::NewGuid().ToString('N'))
    [IO.Directory]::CreateDirectory($attemptRoot) | Out-Null
    Start-Transcript -LiteralPath (Join-Path $attemptRoot 'stage.log') | Out-Null
    try {
      $verified = New-ReleaseBundle -BundlePath $context.bundlePath -VerificationPath (Join-Path $attemptRoot 'local') -ManifestSchema $context.manifestSchema
      if ($verified.ProductId -cne $context.productId -or $verified.BundleVersion -cne $context.version) { throw 'Bundle identity disagrees with context.' }
      $manifest = Get-Content -LiteralPath (Join-Path $verified.VerificationPath.FullName 'manifest.json') -Raw | ConvertFrom-Json
      $manifestDatabase = $manifest.databasePackageReference
      if ($manifestDatabase.id -cne $databaseAdmission.Id -or $manifestDatabase.pinnedVersion -cne $databaseAdmission.PinnedVersion -or
          ($databaseAdmission.CompatibleVersionRange -and $manifestDatabase.compatibleVersionRange -cne $databaseAdmission.CompatibleVersionRange) -or
          ($databaseAdmission.LifecycleCeiling -and $manifestDatabase.lifecycleCeiling -cne $databaseAdmission.LifecycleCeiling)) { throw "Database reference is outside the approved $productId release." }
      foreach ($component in @($manifest.applicationProvenance.root) + @($manifest.applicationProvenance.components)) {
        if ($component.qualityTier -cne 'Production' -or $component.version -notmatch '^\d+\.\d+\.\d+(\.\d+)?(\+[A-Za-z0-9.-]+)?$') { throw 'Prerelease or non-Production application provenance is prohibited.' }
      }
      $placement = $global:settings[$global:configRootKeys['ServicePlacementMapConfigRootKey']]
      $serviceHost = [string]$placement['ProGet']
      if (-not $serviceHost -or $uri.Host -ine $serviceHost) { throw 'ProGet placement does not match release context.' }
      $secretName = "ProGet.BuildMaster.API.Key.$serviceHost"
      # Resolve the ProGet key once per stage: each Get-SecretATAP is a full 'bws secret list'
      # against the shared machine-account budget, and a stage used to resolve it up to five times.
      try { $proGetKey = Resolve-ApplicationReleaseSecret -SecretName $secretName }
      catch { throw "ProGet key resolution failed ($($_.Exception.GetType().Name)); no stage I/O was attempted." }
      function Get-VerifiedReleaseDownload {
        param([string]$Url,[string]$Path,[string]$Hash,[switch]$AllowMissing)
        $key = $null
        try {
          $key = $proGetKey
          Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Debug -Message "Reading $Url" -Tag RestCall
          Invoke-WebRequest -Uri $Url -Headers @{'X-ApiKey'=$key} -OutFile $Path -MaximumRedirection 0 -TimeoutSec 120 -ErrorAction Stop | Out-Null
          Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Debug -Message 'Download completed.' -Tag RestCall
        } catch {
          if ($AllowMissing -and [int]$_.Exception.Response.StatusCode -eq 404) { return $false }
          throw "Release download failed ($($_.Exception.GetType().Name)); no response body logged."
        } finally { $key = $null }
        if ((Get-FileHash -LiteralPath $Path -Algorithm SHA256).Hash -ine $Hash) { throw 'Downloaded artifact hash conflicts with the approved immutable identity.' }
        return $true
      }
      $baseUrl = $context.proGetBaseUrl.TrimEnd('/')
      $databaseId = $databaseAdmission.Id.ToLowerInvariant(); $databaseVersion = $databaseAdmission.PinnedVersion
      $databaseUrl = "$baseUrl/nuget/$($databaseAdmission.Feed)/v3/flatcontainer/$databaseId/$databaseVersion/$databaseId.$databaseVersion.nupkg"
      $null = Get-VerifiedReleaseDownload -Url $databaseUrl -Path (Join-Path $attemptRoot 'database-reference.nupkg') -Hash $databaseHash
      $downloadUrl = "$baseUrl/upack/$feed/download/$productId/$feedVersion"
      $alreadyPresent = Get-VerifiedReleaseDownload -Url $downloadUrl -Path (Join-Path $attemptRoot 'destination-before.upack') -Hash $context.bundleSha256 -AllowMissing
      if (-not $alreadyPresent) {
        if ($position -eq 0) {
          $key = $null
          try {
            $key = $proGetKey
            Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Debug -Message "Publishing approved bytes to $feed" -Tag RestCall
            Invoke-RestMethod -Uri "$baseUrl/upack/$feed/upload" -Method Post -InFile $context.bundlePath -ContentType 'application/zip' -Headers @{'X-ApiKey'=$key} -MaximumRedirection 0 -TimeoutSec 180 -ErrorAction Stop | Out-Null
            Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Debug -Message 'Publication returned.' -Tag RestCall
          } catch { throw "Experimental publication failed ($($_.Exception.GetType().Name)); verify destination before retry." }
          finally { $key = $null }
        } else {
          $sourceFeed = 'releasebundle-' + $tiers[$position - 1].ToLowerInvariant()
          $null = Get-VerifiedReleaseDownload -Url "$baseUrl/upack/$sourceFeed/download/$productId/$feedVersion" -Path (Join-Path $attemptRoot 'source.upack') -Hash $context.bundleSha256
          # The shared package wrapper does not classify releasebundle-* feeds.
          # The fixed five-tier ladder above is the authority for this application.
          $key = $null
          try {
            $key = $proGetKey
            $promotion = @{name=$productId;version=$feedVersion;fromFeed=$sourceFeed;toFeed=$feed;comments="$productId $($context.version) approved stable release; BuildMaster build $BuildId"}
            Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Debug -Message "Promoting approved bytes from $sourceFeed to $feed" -Tag RestCall
            Invoke-RestMethod -Uri "$baseUrl/api/promotions/promote" -Method Post -Body $promotion -ContentType 'application/x-www-form-urlencoded' -Headers @{'X-ApiKey'=$key} -MaximumRedirection 0 -TimeoutSec 60 -ErrorAction Stop | Out-Null
            Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Debug -Message 'Promotion returned; destination verification follows.' -Tag RestCall
          } catch { throw "Application promotion failed ($($_.Exception.GetType().Name)); verify destination before retry." }
          finally { $key = $null }
        }
      }
      $downloadPath = Join-Path $attemptRoot 'destination-verified.upack'
      $null = Get-VerifiedReleaseDownload -Url $downloadUrl -Path $downloadPath -Hash $context.bundleSha256
      $remoteVerified = New-ReleaseBundle -BundlePath $downloadPath -VerificationPath (Join-Path $attemptRoot 'remote') -ManifestSchema $context.manifestSchema
      $result = [pscustomobject]@{ success=$true; stage=$Stage; buildId=$BuildId; contextSha256=$ExpectedContextSha256; bundleSha256=$context.bundleSha256; version=$context.version; feedVersion=$feedVersion; feed=$feed; downloadedPath=$downloadPath; verifiedEntryCount=$remoteVerified.VerifiedEntryCount; databaseReferenceVerified=$true; databaseApplied=$false; completedUtc=[DateTime]::UtcNow.ToString('o') }
      $result | ConvertTo-Json -Depth 5 | Set-Content -LiteralPath (Join-Path $runRoot ($Stage + '.json')) -Encoding utf8
      $result
    } finally { $proGetKey = $null; Stop-Transcript | Out-Null }
  }
  end { }
}

if ($MyInvocation.InvocationName -ne '.' -and $MyInvocation.InvocationName -ne '&') {
  try { Invoke-ApplicationReleaseStage @PSBoundParameters | ConvertTo-Json -Depth 6; exit 0 }
  catch { [Console]::Error.WriteLine($_.Exception.Message); exit 1 }
}
