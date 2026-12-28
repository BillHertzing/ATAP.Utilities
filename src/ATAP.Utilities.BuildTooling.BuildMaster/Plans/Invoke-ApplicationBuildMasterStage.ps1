#Requires -Version 7.0
# Executable BuildMaster stage runner for ApplicationBuild-1Stage.otter (Task 15.196.q, unit q.2).
# Dot-sourcing defines functions only; `pwsh -File` runs the guarded block at the bottom.
#
# One stage, 'Build': deterministic publish of an admitted application from the Ace worktree,
# Authenticode signing of exactly the allowlisted owned files AS THE BUILDMASTER SERVICE IDENTITY
# with the leaf admitted for this host, bundle construction through the product's own bundle
# entry point, upload of the immutable .upack to releasebundle-experimental, and a nonsecret
# release context for the promotion adapter. Nothing here installs, promotes past Experimental,
# applies a database, or touches live configuration.
[CmdletBinding()]
param(
  [string]$BuildToolingModulePath,
  [string]$SourcePath,
  [string]$BuildMasterBuildId,
  [string]$BuildNumber,
  [string]$ExecutionId,
  [string]$ApplicationName,
  [string]$ProductId,
  [string]$Branch,
  [string]$Stage,
  [string]$ArtifactsRoot,
  [string]$ReleaseVersion,
  [string]$SourceTag,
  [string]$ProGetUrl,
  [string]$ProGetApiKeySecretName,
  [string]$CodeSigningCertificateThumbprint,
  [string]$TimestampServerUri,
  [string]$SignToolPath,
  [string]$ReleaseNotes,
  [string]$ExpectedTestsPassed,
  [string]$ConversationId,
  [string]$DatabasePackageId,
  [string]$DatabasePackagePinnedVersion,
  [string]$DatabasePackageCompatibleVersionRange,
  [string]$DatabasePackageLifecycleCeiling,
  [string]$DatabaseEvidencePath,
  [string]$DatabaseEvidenceSha256,
  [string]$ExperimentalFeed,
  [string]$EvidenceRoot,
  [string]$WorktreeId,
  [string]$ExpectedHostName
)

function Get-ApplicationBuildSprintNumber {
  <#
  .SYNOPSIS
    Returns the four-digit sprint number from a sprint worktree folder name, or throws.
  .DESCRIPTION
    Task 16.78: source of the EvidenceRoot and WorktreeId defaults, replacing the hard-coded prior-sprint literals.
    Only <Repo>-wt-<n>-Sprint-<NNNN>[-...] leaf names match; anything else must be passed explicitly.
  #>
  [CmdletBinding()]
  [OutputType([string])]
  param([Parameter(Mandatory)][string]$Path, [Parameter(Mandatory)][string]$ParameterName)
  $leaf = Split-Path -Leaf ([IO.Path]::GetFullPath($Path).TrimEnd([char[]]@([char]'\', [char]'/')))
  $match = [regex]::Match($leaf, '-wt-[0-9]+-Sprint-(?<sprint>[0-9]{4})(?:-|\z)')
  if (-not $match.Success) { throw "Cannot derive $ParameterName from '$leaf' (not a sprint worktree); pass -$ParameterName explicitly." }
  $match.Groups['sprint'].Value
}

function Get-ApplicationBuildSourceEvidencePath {
  <#
  .SYNOPSIS
    Returns the source-owned evidence directory for one application build execution.
  .DESCRIPTION
    Derives the sprint from the source worktree name without creating directories.
    Stage-owned logs remain under the separate BuildTooling EvidenceRoot.
  #>
  [CmdletBinding()]
  [OutputType([string])]
  param(
    [Parameter(Mandatory)][string]$SourcePath,
    [Parameter(Mandatory)][ValidateSet('AceOutpost', 'AceCommander')][string]$ProductId,
    [Parameter(Mandatory)][ValidatePattern('\A[0-9]+\z')][string]$BuildMasterBuildId,
    [Parameter(Mandatory)][ValidatePattern('\A[0-9]+\z')][string]$ExecutionId
  )
  $sourceSprint = Get-ApplicationBuildSprintNumber -Path $SourcePath -ParameterName 'SourcePath'
  Join-Path ([IO.Path]::GetFullPath($SourcePath)) "_generated\Sprint$sourceSprint\ApplicationBuild\$ProductId\$BuildMasterBuildId\$ExecutionId"
}

function Invoke-ApplicationBuildMasterStage {
  <#
  .SYNOPSIS
    Builds, signs and bundles one admitted application as the BuildMaster service identity.
  .DESCRIPTION
    Runs the single Build stage of ApplicationBuild-1Stage. Every input that decides WHAT is
    signed or WITH WHAT comes from Plans/ApplicationReleaseAuthenticodeSigning.ps1 (the approval
    boundary), never from this runner's parameters: the parameters only say which admitted
    product, which source coordinates, and which BuildMaster build. The signer thumbprint the
    application variable supplies is checked against the boundary's admitted leaf for this host
    and refused otherwise. Retry-safe: an .upack already present on the Experimental feed with
    the same bytes is accepted; different bytes under the same version fail closed.
  .PARAMETER BuildToolingModulePath
    Path to ATAP.Utilities.BuildTooling.PowerShell.psd1 in the committed ATAP.Utilities worktree;
    the worktree root (bundle primitives, Plans, evidence root) is derived from it.
  .PARAMETER SourcePath
    Committed Ace worktree whose HEAD must equal the commit SourceTag peels to.
  .PARAMETER ProductId
    Admitted product id (AceOutpost or AceCommander).
  .PARAMETER ArtifactsRoot
    Host artifact root (C:\ATAPArtifacts on utat01, D:\ATAPArtifacts on utat022); must be outside
    the repository and outside Dropbox, which the publisher itself enforces.
  .PARAMETER ReleaseVersion
    Immutable release version, e.g. 0.1.3+abcdef1234 (AceOutpost) or 0.1.2 (AceCommander).
  .PARAMETER SourceTag
    Git tag that peels exactly to the Ace worktree HEAD, e.g. AceOutpost/v0.1.3+abcdef1.
  .PARAMETER CodeSigningCertificateThumbprint
    Signer leaf from the BuildMaster application variable; refused unless admitted for this host.
  .PARAMETER SignToolPath
    signtool.exe named by the BuildMaster application variable SignToolPath. Its version and SHA-256
    must match an approved pin (Resolve-ApplicationReleaseSignTool); checked before any compile.
    Signing uses SignTool's RFC 3161 form (/tr ... /td SHA256), never a legacy countersignature.
  .PARAMETER EvidenceRoot
    Stage evidence root under _generated. Empty derives <ATAP.Utilities worktree>\_generated\SprintNNNN\ApplicationBuild\<ProductId>
    from the sprint number in the ATAP.Utilities worktree folder name; a non-sprint checkout must pass it explicitly.
  .PARAMETER WorktreeId
    Artifact-tree worktree segment handed to the deterministic publisher. Empty derives sprintNNNN-ace from the
    sprint number in the Ace worktree folder name; a non-sprint checkout must pass it explicitly.
  .OUTPUTS
    PSCustomObject describing the signed publish, the bundle, the feed state and the context path.
  .EXAMPLE
    Invoke-ApplicationBuildMasterStage -BuildToolingModulePath ... -SourcePath ... -ProductId AceOutpost ...
  .NOTES
    Task 15.196.q / SC-0443. Signing happens under whichever identity runs this script; under
    BuildMaster that is SvcBuildMaster, which is the entire point.
  .LINK
    Plans/ApplicationReleaseAuthenticodeSigning.ps1
  #>
  [CmdletBinding(SupportsShouldProcess = $true)]
  [OutputType([PSCustomObject])]
  param(
    [Parameter(Mandatory)][ValidateScript({ Test-Path -LiteralPath $_ -PathType Leaf })][string]$BuildToolingModulePath,
    [Parameter(Mandatory)][ValidateScript({ Test-Path -LiteralPath $_ -PathType Container })][string]$SourcePath,
    [Parameter(Mandatory)][ValidatePattern('^[0-9]+$')][string]$BuildMasterBuildId,
    [Parameter(Mandatory)][ValidatePattern('^[0-9]+$')][string]$BuildNumber,
    [Parameter(Mandatory)][ValidatePattern('^[0-9]+$')][string]$ExecutionId,
    [Parameter(Mandatory)][ValidateNotNullOrEmpty()][string]$ApplicationName,
    [Parameter(Mandatory)][ValidateNotNullOrEmpty()][string]$ProductId,
    [Parameter(Mandatory)][ValidateNotNullOrEmpty()][string]$Branch,
    [Parameter(Mandatory)][ValidateSet('Build', 'Experimental')][string]$Stage,
    [Parameter(Mandatory)][ValidateNotNullOrEmpty()][string]$ArtifactsRoot,
    [Parameter(Mandatory)][ValidatePattern('^(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)(\+[0-9A-Za-z-]+(\.[0-9A-Za-z-]+)*)?$')][string]$ReleaseVersion,
    [Parameter(Mandatory)][ValidateNotNullOrEmpty()][string]$SourceTag,
    [Parameter(Mandatory)][ValidateNotNullOrEmpty()][string]$ProGetUrl,
    [Parameter(Mandatory)][ValidateNotNullOrEmpty()][string]$ProGetApiKeySecretName,
    [Parameter(Mandatory)][ValidatePattern('^[0-9A-Fa-f]{40}$')][string]$CodeSigningCertificateThumbprint,
    [AllowEmptyString()][string]$TimestampServerUri = '',
    [AllowEmptyString()][string]$SignToolPath = '',
    [Parameter(Mandatory)][ValidateNotNullOrEmpty()][string]$ReleaseNotes,
    [Parameter(Mandatory)][ValidateRange(1, [int]::MaxValue)][int]$ExpectedTestsPassed,
    [Parameter(Mandatory)][ValidatePattern('\A(?-i:[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12})\z')][string]$ConversationId,
    [string]$DatabasePackageId = 'ATAPUtilities.Database',
    [Parameter(Mandatory)][ValidateNotNullOrEmpty()][string]$DatabasePackagePinnedVersion,
    [Parameter(Mandatory)][ValidateNotNullOrEmpty()][string]$DatabasePackageCompatibleVersionRange,
    [Parameter(Mandatory)][ValidateNotNullOrEmpty()][string]$DatabasePackageLifecycleCeiling,
    [Parameter(Mandatory)][AllowEmptyString()][string]$DatabaseEvidencePath,
    [Parameter(Mandatory)][AllowEmptyString()][string]$DatabaseEvidenceSha256,
    [string]$ExperimentalFeed = 'releasebundle-experimental',
    [AllowEmptyString()][string]$EvidenceRoot = '',
    [AllowEmptyString()][ValidatePattern('\A(?:[a-z0-9][a-z0-9-]{0,62})?\z')][string]$WorktreeId = '',
    [AllowEmptyString()][string]$ExpectedHostName = ''
  )

  BEGIN {
    $fn = 'Invoke-ApplicationBuildMasterStage'
    $mn = 'ATAP.Utilities.BuildTooling.BuildMaster'
    Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Verbose -Message "Starting $fn for BuildId='$BuildMasterBuildId'; Product='$ProductId'; Version='$ReleaseVersion'; Stage='$Stage'"

    $plansRoot = $PSScriptRoot
    $buildToolingRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $BuildToolingModulePath))
    if (-not (Test-Path -LiteralPath (Join-Path $buildToolingRoot 'src') -PathType Container)) {
      throw "BuildToolingModulePath '$BuildToolingModulePath' does not sit under <worktree>\src\<module>\; cannot derive the ATAP.Utilities worktree root."
    }

    # The approval boundary and the shared signer are read from the SAME source tree as this
    # runner, never from an installed module, so the boundary that ships with the plan is the
    # boundary that runs.
    . (Join-Path $plansRoot 'ApplicationReleaseAuthenticodeSigning.ps1')
    if (-not (Get-Command -Name Get-SecretATAP -ErrorAction SilentlyContinue)) {
      . (Join-Path $buildToolingRoot 'src\ATAP.Utilities.BuildTooling.Secrets.PowerShell\public\Get-SecretATAP.ps1')
    }

    $hostName = if ([string]::IsNullOrWhiteSpace($ExpectedHostName)) { $env:COMPUTERNAME } else { $ExpectedHostName }
    if ($hostName -ine $env:COMPUTERNAME) { throw "This stage is bound to host '$hostName' but is running on '$env:COMPUTERNAME'." }

    # Bind the Commander 0.1.37 releases to their exact database routes before effects.
    $isCommander037Release = $ProductId -ceq 'AceCommander' -and ($ReleaseVersion -split '\+', 2)[0] -cin @('0.1.19', '0.1.20')
    $isCommander020 = $ProductId -ceq 'AceCommander' -and $ReleaseVersion -ceq '0.1.20'
    $isDatabase037 = $DatabasePackagePinnedVersion -ceq '0.1.37'
    if ($isCommander037Release -or $isDatabase037) {
      if ($ProductId -cne 'AceCommander' -or $ReleaseVersion -cnotin @('0.1.19', '0.1.20') -or -not $isDatabase037) {
        throw 'Database 0.1.37 requires exact AceCommander release 0.1.19 or 0.1.20, and those releases require that pin.'
      }
      if ($Stage -cne 'Build' -or $ExperimentalFeed -cne 'releasebundle-experimental') {
        throw 'AceCommander database 0.1.37 permits only the Experimental Build route.'
      }
      $requiredCeiling = if ($isCommander020) { 'database-production' } else { 'database-experimental' }
      if ($DatabasePackageId -cne 'ATAPUtilities.Database' -or
          $DatabasePackageCompatibleVersionRange -cne '[0.1.37]' -or
          $DatabasePackageLifecycleCeiling -cne $requiredCeiling) {
        $tier = if ($isCommander020) { 'Production' } else { 'Experimental' }
        throw "AceCommander $ReleaseVersion requires the exact $tier database 0.1.37 reference."
      }
    }
    # AceCommander 0.1.23, 0.1.24, 0.1.25, 0.1.26, 0.1.27 and 0.1.28 pair with database 0.1.43 (deployed to Experimental, Development, Integration and QA).
    $isCommander043Release = $ProductId -ceq 'AceCommander' -and $ReleaseVersion -cin @('0.1.23', '0.1.24', '0.1.25', '0.1.26', '0.1.27', '0.1.28')
    $isCommander043ReleaseBase = $ProductId -ceq 'AceCommander' -and ($ReleaseVersion -split '[+-]', 2)[0] -cin @('0.1.23', '0.1.24', '0.1.25', '0.1.26', '0.1.27', '0.1.28')
    $isDatabase043 = [string]::Equals($DatabasePackagePinnedVersion, '0.1.43', [StringComparison]::Ordinal)
    if ($isCommander043ReleaseBase -or $isDatabase043) {
      if (-not ($isCommander043Release -and $isDatabase043)) {
        throw 'AceCommander 0.1.23, 0.1.24, 0.1.25, 0.1.26, 0.1.27 or 0.1.28 and database 0.1.43 must be selected together at exact versions.'
      }
      if ($Stage -cne 'Build' -or $ExperimentalFeed -cne 'releasebundle-experimental') {
        throw 'AceCommander database 0.1.43 permits only the Experimental Build route.'
      }
      if ($DatabasePackageId -cne 'ATAPUtilities.Database' -or
          $DatabasePackageCompatibleVersionRange -cne '[0.1.43]' -or
          $DatabasePackageLifecycleCeiling -cne 'database-production') {
        throw "AceCommander $ReleaseVersion requires the exact Production database 0.1.43 reference."
      }
    }
    # V00052 remains pinned for 0.1.29 through 0.1.35. V00053 requires 0.1.36 and V00054 requires 0.1.37. V00055 requires 0.1.38 and V00057 requires 0.1.39. V00060 requires 0.1.40.
    $commanderDatabaseVersions = @('0.1.29', '0.1.30', '0.1.31', '0.1.32', '0.1.33', '0.1.34', '0.1.35', '0.1.36', '0.1.37', '0.1.38', '0.1.39', '0.1.40')
    $releaseBase = ($ReleaseVersion -split '[+-]', 2)[0]
    $isCommanderProductionDatabase = $ProductId -ceq 'AceCommander' -and $releaseBase -cin $commanderDatabaseVersions
    if ($isCommanderProductionDatabase -or $DatabasePackagePinnedVersion -cin @('0.1.44', '0.1.45', '0.1.46', '0.1.47', '0.1.49', '0.1.50')) {
      $expectedDatabaseVersion = if ($releaseBase -ceq '0.1.40') { '0.1.50' } elseif ($releaseBase -ceq '0.1.39') { '0.1.49' } elseif ($releaseBase -ceq '0.1.38') { '0.1.47' } elseif ($releaseBase -ceq '0.1.37') { '0.1.46' } elseif ($releaseBase -ceq '0.1.36') { '0.1.45' } else { '0.1.44' }
      if (-not $isCommanderProductionDatabase -or $ReleaseVersion -cne $releaseBase -or
          $DatabasePackagePinnedVersion -cne $expectedDatabaseVersion) {
        throw 'AceCommander 0.1.29 through 0.1.35 require database 0.1.44. AceCommander 0.1.36 requires database 0.1.45. AceCommander 0.1.37 requires database 0.1.46. AceCommander 0.1.38 requires database 0.1.47. AceCommander 0.1.39 requires database 0.1.49. AceCommander 0.1.40 requires database 0.1.50. Select exact versions.'
      }
      if ($Stage -cne 'Build' -or $ExperimentalFeed -cne 'releasebundle-experimental') {
        throw "AceCommander database $expectedDatabaseVersion permits only the Experimental Build route."
      }
      if ($DatabasePackageId -cne 'ATAPUtilities.Database' -or
          $DatabasePackageCompatibleVersionRange -cne "[$expectedDatabaseVersion]" -or
          $DatabasePackageLifecycleCeiling -cne 'database-production') {
        throw "AceCommander $ReleaseVersion requires the exact Production database $expectedDatabaseVersion reference."
      }
    }
    if ($ProductId -ceq 'AceCommander') {
      $isCommander015 = $ReleaseVersion -ceq '0.1.15'
      $isDatabase027 = $DatabasePackagePinnedVersion -ceq '0.1.27'
      if ($isCommander015 -ne $isDatabase027) {
        throw 'AceCommander 0.1.15 and database 0.1.27 must be selected together.'
      }
      if ($isDatabase027 -and ($Stage -cne 'Build' -or $ExperimentalFeed -cne 'releasebundle-experimental')) {
        throw 'AceCommander database 0.1.27 permits only the Experimental Build route.'
      }
      $isCommander028Release = $ReleaseVersion -cin @('0.1.16', '0.1.17')
      $isDatabase028 = $DatabasePackagePinnedVersion -ceq '0.1.28'
      if ($isCommander028Release -ne $isDatabase028) {
        throw 'AceCommander 0.1.16 or 0.1.17 and database 0.1.28 must be selected together.'
      }
      if ($isDatabase028 -and ($Stage -cne 'Build' -or $ExperimentalFeed -cne 'releasebundle-experimental')) {
        throw 'AceCommander database 0.1.28 permits only the Experimental Build route.'
      }
      $isCommander018 = $ReleaseVersion -ceq '0.1.18'
      $isDatabase036 = $DatabasePackagePinnedVersion -ceq '0.1.36'
      if ($isCommander018 -ne $isDatabase036) {
        throw 'AceCommander 0.1.18 and database 0.1.36 must be selected together.'
      }
      if ($isDatabase036 -and ($Stage -cne 'Build' -or $ExperimentalFeed -cne 'releasebundle-experimental')) {
        throw 'AceCommander database 0.1.36 permits only the Experimental Build route.'
      }
    } elseif ($DatabasePackagePinnedVersion -ceq '0.1.28') {
      throw 'Database 0.1.28 permits only the AceCommander 0.1.16 and 0.1.17 Experimental Build routes.'
    } elseif ($DatabasePackagePinnedVersion -ceq '0.1.36') {
      throw 'Database 0.1.36 permits only the AceCommander 0.1.18 Experimental Build route.'
    }

    $contract = Get-ApplicationReleaseAuthenticodeContract -ProductId $ProductId -ReleaseVersion $ReleaseVersion
    # Repository-owned bundle entry points may require database release evidence that is not
    # part of the product-neutral BuildToolingFunction contract. Validate it before any
    # publish, compile, or signing work, then forward it only to the repository script.
    # Ace Outpost 0.1.31 and later take no such evidence (Core uses its SQLite host file); a supplied
    # value is refused rather than silently ignored.
    $sqlEvidenceRetired = $ProductId -ceq 'AceOutpost' -and
      (Test-ApplicationReleaseAceOutpostSqlEvidenceRetirement -ReleaseVersion $ReleaseVersion)
    if ($contract.BundleEntryPointKind -eq 'RepositoryScript' -and $sqlEvidenceRetired) {
      if (-not [string]::IsNullOrWhiteSpace($DatabaseEvidencePath) -or -not [string]::IsNullOrWhiteSpace($DatabaseEvidenceSha256)) {
        throw "AceOutpost $ReleaseVersion takes no Production ATAPUtilities database evidence (retired from 0.1.31: Core uses its SQLite host file). Leave DatabaseEvidencePath and DatabaseEvidenceSha256 empty."
      }
    } elseif ($contract.BundleEntryPointKind -eq 'RepositoryScript') {
      if ([string]::IsNullOrWhiteSpace($DatabaseEvidencePath)) {
        throw "DatabaseEvidencePath is required for product '$ProductId'."
      }
      if ($DatabaseEvidencePath -notmatch '[\\/]_generated[\\/]') {
        throw "DatabaseEvidencePath '$DatabaseEvidencePath' must be under a _generated folder (SC-0033)."
      }
      if (-not (Test-Path -LiteralPath $DatabaseEvidencePath -PathType Leaf)) {
        throw "DatabaseEvidencePath '$DatabaseEvidencePath' does not identify an existing file."
      }
      if ($DatabaseEvidenceSha256 -notmatch '\A[0-9A-Fa-f]{64}\z') {
        throw 'DatabaseEvidenceSha256 must be exactly 64 hexadecimal characters.'
      }
      $actualDatabaseEvidenceSha256 = (Get-FileHash -LiteralPath $DatabaseEvidencePath -Algorithm SHA256).Hash
      if ($actualDatabaseEvidenceSha256 -ine $DatabaseEvidenceSha256) {
        throw "Database evidence SHA-256 '$actualDatabaseEvidenceSha256' does not match DatabaseEvidenceSha256 '$DatabaseEvidenceSha256'."
      }
    }
    # The signer must be the owner's leaf for THIS product (AceCommander: Consulting; AceOutpost: Foundation from 0.1.33).
    $signer = Test-ApplicationReleaseSignerAdmitted -HostName $hostName -Thumbprint $CodeSigningCertificateThumbprint -ProductId $ProductId
    $tsa = if ([string]::IsNullOrWhiteSpace($TimestampServerUri)) { Get-ApplicationReleaseTimestampServerUri } else { [uri]$TimestampServerUri }
    if ($tsa.AbsoluteUri -cne (Get-ApplicationReleaseTimestampServerUri).AbsoluteUri) {
      throw "Timestamp authority '$($tsa.AbsoluteUri)' is not the pinned authority '$((Get-ApplicationReleaseTimestampServerUri).AbsoluteUri)'."
    }
    # Core 0.1.32: sign with the approved SignTool and an RFC 3161 timestamp. The PowerShell signing
    # cmdlet writes a legacy countersignature, which the Installer refuses. Checked here, before any compile.
    if ([string]::IsNullOrWhiteSpace($SignToolPath)) { throw 'SignToolPath is required: the approved signtool.exe that applies the RFC 3161 timestamp.' }
    $signTool = Resolve-ApplicationReleaseSignTool -SignToolPath $SignToolPath

    # Task 16.78: no sprint literals. Defaults derive from the sprint worktree folder names
    # (<Repo>-wt-<n>-Sprint-<NNNN>-...); any other checkout must pass the value explicitly.
    if ([string]::IsNullOrWhiteSpace($EvidenceRoot)) {
      $evidenceSprint = Get-ApplicationBuildSprintNumber -Path $buildToolingRoot -ParameterName 'EvidenceRoot'
      $EvidenceRoot = Join-Path $buildToolingRoot "_generated\Sprint$evidenceSprint\ApplicationBuild\$ProductId"
    }
    if ($EvidenceRoot -notmatch '[\\/]_generated[\\/]') { throw "EvidenceRoot '$EvidenceRoot' must be under a _generated folder (SC-0033)." }
    if ([string]::IsNullOrWhiteSpace($WorktreeId)) {
      $WorktreeId = 'sprint' + (Get-ApplicationBuildSprintNumber -Path $SourcePath -ParameterName 'WorktreeId') + '-ace'
    }
    $buildEvidence = Join-Path $EvidenceRoot $BuildMasterBuildId

    function Invoke-ApplicationStageProcess {
      param([Parameter(Mandatory)][string]$FilePath, [Parameter(Mandatory)][string[]]$ArgumentList, [string]$WorkingDirectory)
      $startInfo = [Diagnostics.ProcessStartInfo]::new()
      $startInfo.FileName = $FilePath
      $startInfo.UseShellExecute = $false
      $startInfo.CreateNoWindow = $true
      $startInfo.RedirectStandardOutput = $true
      $startInfo.RedirectStandardError = $true
      if ($WorkingDirectory) { $startInfo.WorkingDirectory = $WorkingDirectory }
      foreach ($a in $ArgumentList) { [void]$startInfo.ArgumentList.Add($a) }
      $process = [Diagnostics.Process]::new()
      $process.StartInfo = $startInfo
      try {
        if (-not $process.Start()) { throw "Failed to start '$FilePath'." }
        # R-34: drain both streams before waiting.
        $stdoutTask = $process.StandardOutput.ReadToEndAsync()
        $stderrTask = $process.StandardError.ReadToEndAsync()
        [void]$process.WaitForExitAsync().GetAwaiter().GetResult()
        [pscustomobject]@{ ExitCode = $process.ExitCode; StdOut = $stdoutTask.GetAwaiter().GetResult(); StdErr = $stderrTask.GetAwaiter().GetResult() }
      } finally { $process.Dispose() }
    }

    function Write-StageJson {
      param([Parameter(Mandatory)]$Object, [Parameter(Mandatory)][string]$Path)
      [IO.Directory]::CreateDirectory((Split-Path -Parent $Path)) | Out-Null
      # -InputObject keeps a one-element array an array (piping would unwrap it to an object).
      [IO.File]::WriteAllText($Path, (ConvertTo-Json -InputObject $Object -Depth 12), [Text.UTF8Encoding]::new($false))
      (Get-FileHash -LiteralPath $Path -Algorithm SHA256).Hash
    }
  }

  PROCESS {
    if (-not $PSCmdlet.ShouldProcess("$ProductId $ReleaseVersion", "Build, sign as $signer, bundle and upload to $ExperimentalFeed")) { return }
    [IO.Directory]::CreateDirectory($buildEvidence) | Out-Null

    # 1. Source identity - fail before any compile if the coordinates are not exact.
    $head = (& git -C $SourcePath rev-parse HEAD | Out-String).Trim()
    if ($LASTEXITCODE -ne 0 -or $head -notmatch '^[0-9a-f]{40}$') { throw "Cannot resolve HEAD of '$SourcePath'." }
    $tagCommit = (& git -C $SourcePath rev-parse "$SourceTag^{commit}" 2>$null | Out-String).Trim()
    if ($LASTEXITCODE -ne 0 -or $tagCommit -ine $head) { throw "SourceTag '$SourceTag' does not peel to HEAD '$head' of '$SourcePath'." }
    $sourceCommit = $head.ToLowerInvariant()

    # Publish/bundle reports belong to the source repository, independently of payload
    # artifacts and the BuildTooling-owned stage logs/inventory/context.
    $sourceEvidence = Get-ApplicationBuildSourceEvidencePath -SourcePath $SourcePath -ProductId $ProductId `
      -BuildMasterBuildId $BuildMasterBuildId -ExecutionId $ExecutionId
    $publishEvidence = Join-Path $sourceEvidence 'publish'

    # 2. Deterministic publish, as a child process so the publisher's own guards apply unchanged.
    $publishRecord = Join-Path $SourcePath $contract.ProductRecordPath
    $publishScript = Join-Path $SourcePath $contract.PublishEntryPoint
    $publishExecutionId = "bm$BuildMasterBuildId-$ExecutionId"
    Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Important -Message "Publishing '$ProductId' from '$SourcePath' (execution '$publishExecutionId')."
    $publish = Invoke-ApplicationStageProcess -FilePath 'pwsh' -WorkingDirectory $SourcePath -ArgumentList @(
      '-NoLogo', '-NonInteractive', '-File', $publishScript,
      '-ProductRecord', $publishRecord, '-ExecutionId', $publishExecutionId, '-ArtifactsRoot', $ArtifactsRoot, '-WorktreeId', $WorktreeId,
      '-EvidencePath', $publishEvidence)
    Set-Content -LiteralPath (Join-Path $buildEvidence 'publish.stdout.txt') -Value $publish.StdOut
    Set-Content -LiteralPath (Join-Path $buildEvidence 'publish.stderr.txt') -Value $publish.StdErr
    if ($publish.ExitCode -ne 0) { throw "Deterministic publish failed (exit $($publish.ExitCode)): $($publish.StdErr)" }
    $publishResult = $publish.StdOut.Substring($publish.StdOut.IndexOf('{')) | ConvertFrom-Json -Depth 12
    if (-not $publishResult.success -or $publishResult.planned) { throw 'Deterministic publish did not report a completed publish.' }
    $publishRoot = [string]$publishResult.publishPath
    $provenancePath = [string]$publishResult.provenancePath

    $verifyDatabaseBeforeSigning = $ProductId -ceq 'AceCommander' -and $DatabasePackagePinnedVersion -cin @('0.1.28', '0.1.36', '0.1.37', '0.1.43', '0.1.44', '0.1.45', '0.1.46', '0.1.47', '0.1.49', '0.1.50')
    $signRelease = {
      # 3. Sign exactly the allowlisted owned files, on a copy, as the running identity.
      $signedRoot = Join-Path (Split-Path -Parent (Split-Path -Parent $publishRoot)) "signed\$ProductId"
      if (Test-Path -LiteralPath $signedRoot) { Remove-Item -LiteralPath $signedRoot -Recurse -Force }
      [IO.Directory]::CreateDirectory($signedRoot) | Out-Null
      Copy-Item -Path (Join-Path $publishRoot '*') -Destination $signedRoot -Recurse -Force
      $toSign = @(Get-ApplicationReleaseSignedFileContract -ProductId $ProductId -PublishRoot $signedRoot -ReleaseVersion $ReleaseVersion)
      # TC-2: a sign-once copy target (Ace Outpost 0.1.37 tray/ contracts) is never signed itself. Its unsigned bytes
      # must equal its source's before signing; afterwards it receives the source's signed bytes, verified.
      $signOnce = @(Assert-ApplicationReleaseSignOnceInput -File $toSign)
      $signOperations = @($toSign | Where-Object { -not $_.CopyOf })
      Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Important -Message "Signing $($signOperations.Count) owned files and copying $($signOnce.Count) signed copies as '$signer' ($env:USERNAME)."
      $signing = Invoke-ApplicationReleaseSignTool -SignTool $signTool -Thumbprint $signer -FilePath @($signOperations.Path)
      if ($signing.SignedCount -ne $signOperations.Count) { throw "Signed $($signing.SignedCount) of $($signOperations.Count) allowlisted files." }
      $copied = @(foreach ($target in @($toSign | Where-Object { $_.CopyOf })) {
          $source = @($signOperations | Where-Object { $_.Name -ceq $target.CopyOf })[0]
          Copy-ApplicationReleaseSignedFile -SourcePath $source.Path -TargetPath $target.Path -ExpectedSignerThumbprint $signer
        })
      if ($copied.Count -ne $signOnce.Count) { throw "Copied $($copied.Count) of $($signOnce.Count) sign-once files." }
      $signedFiles = @($signing.Files) + @($copied)
      # Match by full path: two owned files may share a leaf name (Ace Outpost 0.1.37 tray/ keeps its own contracts copy).
      $signedPaths = @($signedFiles | ForEach-Object { $_.Path })
      $toSignPaths = @($toSign | ForEach-Object { [IO.Path]::GetFullPath($_.Path) })
      if ($signedPaths.Count -ne $toSign.Count -or @($signedPaths | Sort-Object -Unique).Count -ne $toSign.Count -or
          @($toSignPaths | Where-Object { $signedPaths -cnotcontains $_ }).Count) {
        throw 'The signing receipt does not match the exact owned binary set.'
      }
      # Independent re-verification of every file in the signed tree that we own.
      # Every owned file must carry exactly one RFC 3161 token and no legacy countersignature.
      foreach ($f in $toSign) { $null = Assert-ApplicationReleaseSignedFile -Path $f.Path -ExpectedSignerThumbprint $signer }
      $inventory = @(Get-ChildItem -LiteralPath $signedRoot -Recurse -File -Force | Sort-Object FullName | ForEach-Object {
        [ordered]@{ path = [IO.Path]::GetRelativePath($signedRoot, $_.FullName).Replace('\', '/'); size = $_.Length; sha256 = (Get-FileHash -LiteralPath $_.FullName -Algorithm SHA256).Hash.ToLowerInvariant() }
      })
      $inventoryPath = Join-Path $buildEvidence 'signed-publish-inventory.json'
      $inventorySha = Write-StageJson -Path $inventoryPath -Object ([ordered]@{ schemaVersion = '1.0'; releaseVersion = $ReleaseVersion; files = $inventory; taskId = '15.196.q'; buildId = $BuildMasterBuildId })
      $signaturesPath = Join-Path $buildEvidence 'signatures.json'
      $null = Write-StageJson -Path $signaturesPath -Object ([ordered]@{
        schemaVersion = '1.0'; signerThumbprint = $signer; signedBy = "$env:USERDOMAIN\$env:USERNAME"; timestampAuthority = $tsa.AbsoluteUri; taskId = '15.196.q'; buildId = $BuildMasterBuildId
        files = @($signedFiles | ForEach-Object { [ordered]@{ name = $_.Name; path = [IO.Path]::GetRelativePath($signedRoot, $_.Path).Replace('\', '/'); sha256 = $_.Sha256.ToLowerInvariant(); signerThumbprint = $_.SignerThumbprint; timestamperThumbprint = $_.TimestampThumbprint; timestamped = $true; timestampForm = 'RFC3161'; timestampGenTimeUtc = $_.TimestampGenTimeUtc.ToString('o')
              copiedFrom = $(if ($_.PSObject.Properties['CopiedFrom']) { [IO.Path]::GetRelativePath($signedRoot, $_.CopiedFrom).Replace('\', '/') } else { $null }) } })
        signingOperations = $signing.SignedCount; signOnceCopies = @($signOnce | ForEach-Object { [ordered]@{ target = $_.Target; source = $_.Source; bytes = $_.Bytes; unsignedSha256 = $_.UnsignedSha256.ToLowerInvariant() } })
        signTool = [ordered]@{ path = $signTool.Path; version = $signTool.Version; sha256 = $signTool.Sha256 }
      })
    }
    if (-not $verifyDatabaseBeforeSigning) { . $signRelease }

    # 4. Bind the admitted database bytes BEFORE any bundler/archive/upload boundary.
    $databaseAdmission = Get-ApplicationReleaseDatabaseAdmission -ProductId $ProductId -DatabasePackagePinnedVersion $DatabasePackagePinnedVersion -ReleaseVersion $ReleaseVersion
    $isCommanderDatabase043 = $ProductId -ceq 'AceCommander' -and $DatabasePackagePinnedVersion -ceq '0.1.43'
    $isCommanderDatabase044 = $ProductId -ceq 'AceCommander' -and $DatabasePackagePinnedVersion -ceq '0.1.44'
    $isCommanderDatabase045 = $ProductId -ceq 'AceCommander' -and $DatabasePackagePinnedVersion -ceq '0.1.45'
    $isCommanderDatabase046 = $ProductId -ceq 'AceCommander' -and $DatabasePackagePinnedVersion -ceq '0.1.46'
    $isCommanderDatabase047 = $ProductId -ceq 'AceCommander' -and $DatabasePackagePinnedVersion -ceq '0.1.47'
    $isCommanderDatabase049 = $ProductId -ceq 'AceCommander' -and $DatabasePackagePinnedVersion -ceq '0.1.49'
    $isCommanderDatabase050 = $ProductId -ceq 'AceCommander' -and $DatabasePackagePinnedVersion -ceq '0.1.50'
    if ($DatabasePackageId -cne $databaseAdmission.Id -or $DatabasePackagePinnedVersion -cne $databaseAdmission.PinnedVersion -or
        ($databaseAdmission.CompatibleVersionRange -and $DatabasePackageCompatibleVersionRange -cne $databaseAdmission.CompatibleVersionRange) -or
        ($databaseAdmission.LifecycleCeiling -and $DatabasePackageLifecycleCeiling -cne $databaseAdmission.LifecycleCeiling) -or
        (-not ($isCommander020 -or $isCommanderDatabase043 -or $isCommanderDatabase044 -or $isCommanderDatabase045 -or $isCommanderDatabase046 -or $isCommanderDatabase047 -or $isCommanderDatabase049 -or $isCommanderDatabase050) -and $DatabasePackageLifecycleCeiling -cne $databaseAdmission.Feed)) {
      throw 'Database reference is outside the admitted application release pin.'
    }
    $applicationCeiling = 'Production'
    if ($ProductId -ceq 'AceCommander' -and $databaseAdmission.PinnedVersion -ceq '0.1.27') {
      if ($databaseAdmission.Id -cne 'ATAPUtilities.Database' -or
          $databaseAdmission.CompatibleVersionRange -cne '[0.1.27]' -or
          $databaseAdmission.LifecycleCeiling -cne 'database-experimental' -or
          $databaseAdmission.Feed -cne 'database-experimental' -or
          $databaseAdmission.NupkgSha256 -ine '104BA39E6ACF4546A9E1575BF69EB6614AD86E251EF95DFE710016D9869BE7DB') {
        throw 'AceCommander 0.1.15 requires the exact source-adopted Experimental 0.1.27 database admission.'
      }
      $applicationCeiling = 'Experimental'
    } elseif ($ProductId -ceq 'AceCommander' -and $databaseAdmission.PinnedVersion -ceq '0.1.28') {
      if ($databaseAdmission.Id -cne 'ATAPUtilities.Database' -or
          $databaseAdmission.CompatibleVersionRange -cne '[0.1.28]' -or
          $databaseAdmission.LifecycleCeiling -cne 'database-experimental' -or
          $databaseAdmission.Feed -cne 'database-experimental' -or
          $databaseAdmission.NupkgSha256 -ine 'BBD286110090E3AF3F5475C8B60644ABB8F1A438EE12C00BE5480968910B8292') {
        throw 'AceCommander 0.1.16 and 0.1.17 require the exact source-adopted Experimental 0.1.28 database admission.'
      }
      $applicationCeiling = 'Experimental'
    } elseif ($ProductId -ceq 'AceCommander' -and $databaseAdmission.PinnedVersion -ceq '0.1.36') {
      if ($databaseAdmission.Id -cne 'ATAPUtilities.Database' -or
          $databaseAdmission.CompatibleVersionRange -cne '[0.1.36]' -or
          $databaseAdmission.LifecycleCeiling -cne 'database-experimental' -or
          $databaseAdmission.Feed -cne 'database-experimental' -or
          $databaseAdmission.NupkgSha256 -ine 'CA2AAE9F2391C3D30A12F251FD0022FA3CC14B06D742111269B3E9E68775BF6B') {
        throw 'AceCommander 0.1.18 requires the exact source-adopted Experimental 0.1.36 database admission.'
      }
      $applicationCeiling = 'Experimental'
    } elseif ($ProductId -ceq 'AceCommander' -and $databaseAdmission.PinnedVersion -ceq '0.1.37') {
      $requiredFeed = if ($isCommander020) { 'database-stable' } else { 'database-experimental' }
      $requiredCeiling = if ($isCommander020) { 'database-production' } else { 'database-experimental' }
      $applicationCeiling = if ($isCommander020) { 'Production' } else { 'Experimental' }
      if ($databaseAdmission.Id -cne 'ATAPUtilities.Database' -or
          $databaseAdmission.CompatibleVersionRange -cne '[0.1.37]' -or
          $databaseAdmission.LifecycleCeiling -cne $requiredCeiling -or $databaseAdmission.Feed -cne $requiredFeed -or
          $databaseAdmission.NupkgSha256 -ine '844355FA8A75FC515FBDF040365DD79A0F3D16F8E2BDD766B135717F049B0C36') {
        throw "AceCommander $ReleaseVersion requires the exact source-adopted $applicationCeiling 0.1.37 database admission."
      }
    } elseif ($isCommanderDatabase043) {
      # 0.1.43 is not on database-stable yet, so the build retrieves it from its Experimental origin feed.
      if ($databaseAdmission.Id -cne 'ATAPUtilities.Database' -or
          $databaseAdmission.PinnedVersion -cne '0.1.43' -or
          $databaseAdmission.CompatibleVersionRange -cne '[0.1.43]' -or
          $databaseAdmission.LifecycleCeiling -cne 'database-production' -or
          $databaseAdmission.Feed -cne 'database-experimental' -or
          $databaseAdmission.NupkgSha256 -ine 'E51B80DA3F003BBC5DF1865EA7F0994C9410616BD165B379DDE3E74107CAC0C2') {
        throw "AceCommander $ReleaseVersion requires the exact source-adopted Production database 0.1.43 admission."
      }
    } elseif ($isCommanderDatabase044) {
      # 0.1.44 is not on database-stable, so the build retrieves it from its Experimental origin feed.
      if ($databaseAdmission.Id -cne 'ATAPUtilities.Database' -or
          $databaseAdmission.PinnedVersion -cne '0.1.44' -or
          $databaseAdmission.CompatibleVersionRange -cne '[0.1.44]' -or
          $databaseAdmission.LifecycleCeiling -cne 'database-production' -or
          $databaseAdmission.Feed -cne 'database-experimental' -or
          $databaseAdmission.NupkgSha256 -ine 'DEEE8CC9A9441F5BC1E44677D73B48DFE8F5BB354545821E4DB8C1CA062B6C24') {
        throw "AceCommander $ReleaseVersion requires the exact source-adopted Production database 0.1.44 admission."
      }
    } elseif ($isCommanderDatabase045) {
      if ($databaseAdmission.Id -cne 'ATAPUtilities.Database' -or
          $databaseAdmission.PinnedVersion -cne '0.1.45' -or
          $databaseAdmission.CompatibleVersionRange -cne '[0.1.45]' -or
          $databaseAdmission.LifecycleCeiling -cne 'database-production' -or
          $databaseAdmission.Feed -cne 'database-experimental' -or
          [string]$databaseAdmission.NupkgSha256 -notmatch '\A[0-9a-fA-F]{64}\z') {
        throw 'AceCommander 0.1.36 requires the exact source-adopted Production database 0.1.45 admission.'
      }
    } elseif ($isCommanderDatabase046) {
      if ($databaseAdmission.Id -cne 'ATAPUtilities.Database' -or
          $databaseAdmission.PinnedVersion -cne '0.1.46' -or
          $databaseAdmission.CompatibleVersionRange -cne '[0.1.46]' -or
          $databaseAdmission.LifecycleCeiling -cne 'database-production' -or
          $databaseAdmission.Feed -cne 'database-experimental' -or
          [string]$databaseAdmission.NupkgSha256 -notmatch '\A[0-9a-fA-F]{64}\z') {
        throw 'AceCommander 0.1.37 requires the exact source-adopted Production database 0.1.46 admission.'
      }
    } elseif ($isCommanderDatabase047) {
      if ($databaseAdmission.Id -cne 'ATAPUtilities.Database' -or
          $databaseAdmission.PinnedVersion -cne '0.1.47' -or
          $databaseAdmission.CompatibleVersionRange -cne '[0.1.47]' -or
          $databaseAdmission.LifecycleCeiling -cne 'database-production' -or
          $databaseAdmission.Feed -cne 'database-experimental' -or
          [string]$databaseAdmission.NupkgSha256 -notmatch '\A[0-9a-fA-F]{64}\z') {
        throw 'AceCommander 0.1.38 requires the exact source-adopted Production database 0.1.47 admission.'
      }
    } elseif ($isCommanderDatabase050) {
      if ($databaseAdmission.Id -cne 'ATAPUtilities.Database' -or
          $databaseAdmission.PinnedVersion -cne '0.1.50' -or
          $databaseAdmission.CompatibleVersionRange -cne '[0.1.50]' -or
          $databaseAdmission.LifecycleCeiling -cne 'database-production' -or
          $databaseAdmission.Feed -cne 'database-experimental' -or
          [string]$databaseAdmission.NupkgSha256 -notmatch '\A[0-9a-fA-F]{64}\z') {
        throw 'AceCommander 0.1.40 requires the exact source-adopted Production database 0.1.50 admission.'
      }
    } elseif ($isCommanderDatabase049) {
      if ($databaseAdmission.Id -cne 'ATAPUtilities.Database' -or
          $databaseAdmission.PinnedVersion -cne '0.1.49' -or
          $databaseAdmission.CompatibleVersionRange -cne '[0.1.49]' -or
          $databaseAdmission.LifecycleCeiling -cne 'database-production' -or
          $databaseAdmission.Feed -cne 'database-experimental' -or
          [string]$databaseAdmission.NupkgSha256 -notmatch '\A[0-9a-fA-F]{64}\z') {
        throw 'AceCommander 0.1.39 requires the exact source-adopted Production database 0.1.49 admission.'
      }
    } elseif ($ProductId -ceq 'AceCommander' -and $databaseAdmission.PinnedVersion -ceq '0.1.19-Sprint.1') {
      if ($databaseAdmission.Id -cne 'ATAPUtilities.Database' -or $databaseAdmission.PinnedVersion -cne '0.1.19-Sprint.1' -or
          $databaseAdmission.CompatibleVersionRange -cne '[0.1.19-Sprint.1]' -or $databaseAdmission.LifecycleCeiling -cne 'database-experimental' -or
          $databaseAdmission.Feed -cne 'database-experimental' -or
          $databaseAdmission.NupkgSha256 -ine 'BA6ACB51DA41103D52A99C676096E9F1A35BBD1C9A4016F99633D96CE7828A2D') { throw 'AceCommander requires the exact source-adopted Experimental database admission.' }
      $applicationCeiling = 'Experimental'
    } elseif ($ProductId -ceq 'AceCommander') {
      $lfCandidateAdmission = [string]::Equals($databaseAdmission.PinnedVersion, '0.1.21', [StringComparison]::Ordinal)
      $requiredDatabaseVersion = if ($lfCandidateAdmission) { '0.1.21' } else { '0.1.20' }
      $requiredDatabaseRange = if ($lfCandidateAdmission) { '[0.1.21]' } else { '[0.1.20]' }
      $requiredDatabaseHash = if ($lfCandidateAdmission) { 'PENDING_VERIFIED_0_1_21_DATABASE_STABLE_SHA256' } else { '33850F533FA266705EC017778BD45A35E9067CC57860E798139992C3C674CFF7' }
      if ($databaseAdmission.Id -cne 'ATAPUtilities.Database' -or
          -not [string]::Equals($databaseAdmission.PinnedVersion, $requiredDatabaseVersion, [StringComparison]::Ordinal) -or
          $databaseAdmission.CompatibleVersionRange -cne $requiredDatabaseRange -or $databaseAdmission.LifecycleCeiling -cne 'database-stable' -or
          $databaseAdmission.Feed -cne 'database-stable' -or
          $databaseAdmission.NupkgSha256 -ine $requiredDatabaseHash) {
        throw 'AceCommander requires the exact source-adopted Production database admission.'
      }
    }
    if ($databaseAdmission.NupkgSha256 -and $databaseAdmission.NupkgSha256 -notmatch '\A[0-9a-fA-F]{64}\z') { throw 'Invalid admitted database package hash.' }
    $baseUrl = $ProGetUrl.TrimEnd('/')
    $databasePackageLower = $DatabasePackageId.ToLowerInvariant()
    $databaseFeed = [string]$databaseAdmission.Feed
    $databasePackageUrl = "$baseUrl/nuget/$databaseFeed/v3/flatcontainer/$databasePackageLower/$DatabasePackagePinnedVersion/$databasePackageLower.$DatabasePackagePinnedVersion.nupkg"
    $databasePackagePath = Join-Path $buildEvidence 'database-reference.nupkg'
    $apiKey = [string](Get-SecretATAP -SecretName $ProGetApiKeySecretName -SecretStoreType BitwardenSecretsManager -ErrorAction Stop)
    try {
      $headers = @{ 'X-ApiKey' = $apiKey }
      Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Debug -Message "Calling $databasePackageUrl" -Tag 'RestCall'
      Invoke-WebRequest -Uri $databasePackageUrl -Headers $headers -OutFile $databasePackagePath -MaximumRedirection 0 -ErrorAction Stop | Out-Null
      Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Debug -Message "Successfully returned from $databasePackageUrl" -Tag 'RestCall'
    } finally { $apiKey = $null; $headers = $null }
    $databasePackageSha = (Get-FileHash -LiteralPath $databasePackagePath -Algorithm SHA256).Hash.ToLowerInvariant()
    if ($databasePackageSha -notmatch '\A[0-9a-f]{64}\z' -or
        ($databaseAdmission.NupkgSha256 -and $databasePackageSha -ine $databaseAdmission.NupkgSha256)) { throw 'Database package hash disagrees with the admitted pin.' }
    $databaseArchive = [IO.Compression.ZipFile]::OpenRead($databasePackagePath)
    try {
      $specs = @($databaseArchive.Entries | Where-Object { $_.FullName -match '\A[^/\\]+\.nuspec\z' })
      if ($specs.Count -ne 1) { throw 'Database package requires exactly one root nuspec.' }
      $specStream = $specs[0].Open()
      try {
        $xmlSettings = [Xml.XmlReaderSettings]::new(); $xmlSettings.DtdProcessing = [Xml.DtdProcessing]::Prohibit; $xmlSettings.XmlResolver = $null
        $specReader = [Xml.XmlReader]::Create($specStream, $xmlSettings)
        try {
          $spec = [Xml.XmlDocument]::new(); $spec.XmlResolver = $null; $spec.Load($specReader)
          $metadata = @($spec.SelectNodes('/*[local-name()="package"]/*[local-name()="metadata"]'))
          if ($metadata.Count -ne 1) { throw 'Invalid database package metadata.' }
          $ids = @($metadata[0].SelectNodes('*[local-name()="id"]')); $versions = @($metadata[0].SelectNodes('*[local-name()="version"]'))
          if ($ids.Count -ne 1 -or $versions.Count -ne 1 -or $ids[0].InnerText -cne $databaseAdmission.Id -or
              $versions[0].InnerText -cne $databaseAdmission.PinnedVersion) { throw 'Database package identity/version disagrees with the admitted pin.' }
        } finally { $specReader.Dispose() }
      } finally { $specStream.Dispose() }
    } finally { $databaseArchive.Dispose() }

    # 4b. Bundle through the product's own entry point using only the closed manifest reference.
    # Enrollment release requires the immutable database bytes before the signing effect.
    if ($verifyDatabaseBeforeSigning) { . $signRelease }
    $outputRoot = Join-Path (Split-Path -Parent (Split-Path -Parent $publishRoot)) "bundles\$ProductId"
    $databaseReference = @{ id = $DatabasePackageId; pinnedVersion = $DatabasePackagePinnedVersion; compatibleVersionRange = $DatabasePackageCompatibleVersionRange; lifecycleCeiling = $DatabasePackageLifecycleCeiling }
    $bundleParameters = @{
      RepoRoot = $SourcePath; BuildToolingRoot = $buildToolingRoot; PublishRoot = $signedRoot; OutputRoot = $outputRoot
      Version = $ReleaseVersion; SourceCommit = $sourceCommit; SourceTag = $SourceTag; Branch = $Branch
      DatabasePackageReference = $databaseReference; ReleaseNotes = $ReleaseNotes; ExpectedTestsPassed = $ExpectedTestsPassed; ConversationId = $ConversationId
      SignedInventoryPath = $inventoryPath; SignedInventorySha256 = $inventorySha
      ApplicationProvenancePath = $provenancePath
    }
    if ($ProductId -ceq 'AceCommander') { $bundleParameters.CeilingTier = $applicationCeiling }
    switch ($contract.BundleEntryPointKind) {
      'RepositoryScript' {
        . (Join-Path $SourcePath $contract.BundleEntryPoint)
        if ($ProductId -eq 'AceOutpost') {
          $bundleParameters.EvidencePath = Join-Path $sourceEvidence 'bundle'
        }
        if (-not $sqlEvidenceRetired) {
          $bundleParameters.DatabaseEvidencePath = $DatabaseEvidencePath
          $bundleParameters.DatabaseEvidenceSha256 = $DatabaseEvidenceSha256
        }
        $bundleParameters.ApplicationProvenanceSha256 = (Get-FileHash -LiteralPath $provenancePath -Algorithm SHA256).Hash
        $bundleParameters.BuildUtc = [DateTime]::UtcNow.ToString('o')
        $bundleParameters.ExpectedSignerThumbprint = $signer
        $bundleCommand = "New-$ProductId" + 'ReleaseBundle'
        if (-not (Get-Command -Name $bundleCommand -ErrorAction SilentlyContinue)) { throw "Bundle entry point '$($contract.BundleEntryPoint)' did not define '$bundleCommand'." }
        $bundle = & $bundleCommand @bundleParameters -Confirm:$false
      }
      'BuildToolingFunction' {
        . (Join-Path $buildToolingRoot "src\ATAP.Utilities.BuildTooling.PowerShell\public\$($contract.BundleFunctionName).ps1")
        $bundleParameters.ProGetBaseUrl = $ProGetUrl
        # New-CommanderReleaseBundle reads SignedInventoryPath as a bare array of
        # { path, size, sha256 } — one element per file under PublishRoot — not the
        # wrapped { files = [...] } document written above (execution 246 failed
        # 'inventory 1, publish 1349'). Hand it the flat form on its own file.
        $flatInventoryPath = Join-Path $buildEvidence 'signed-publish-inventory.flat.json'
        $flatInventorySha = Write-StageJson -Path $flatInventoryPath -Object $inventory
        $bundleParameters.SignedInventoryPath = $flatInventoryPath
        $bundleParameters.SignedInventorySha256 = $flatInventorySha
        $bundle = & $contract.BundleFunctionName @bundleParameters -Confirm:$false
      }
      default { throw "Unknown bundle entry point kind '$($contract.BundleEntryPointKind)'." }
    }
    $bundlePath = [string]$bundle.BundlePath
    $bundleSha = (Get-FileHash -LiteralPath $bundlePath -Algorithm SHA256).Hash.ToLowerInvariant()
    if ($bundle.PSObject.Properties['BundleSha256'] -and ([string]$bundle.BundleSha256).ToLowerInvariant() -cne $bundleSha) { throw 'Bundle hash reported by the bundler disagrees with the file on disk.' }
    $null = Write-StageJson -Path (Join-Path $buildEvidence 'bundle-result.json') -Object $bundle

    # 5. Upload to the Experimental feed, retry-safe on identical bytes.
    $baseUrl = $ProGetUrl.TrimEnd('/')
    # ProGet universal feeds key a package by its base version: '0.1.2+7cf4be82e0' uploads
    # with the full string but is addressed and made immutable as '0.1.2'. Two releases that
    # differ only in build metadata therefore COLLIDE on the feed; the probe below is what
    # turns that into a fail-closed refusal instead of a silent overwrite.
    $feedVersion = ($ReleaseVersion -split '\+', 2)[0]
    $downloadUrl = "$baseUrl/upack/$ExperimentalFeed/download/$ProductId/$feedVersion"
    $existingPath = Join-Path $buildEvidence 'feed-existing.upack'
    $feedState = 'uploaded'
    $apiKey = [string](Get-SecretATAP -SecretName $ProGetApiKeySecretName -SecretStoreType BitwardenSecretsManager -ErrorAction Stop)
    try {
      $headers = @{ 'X-ApiKey' = $apiKey }
      # -OutFile still throws on a 404 even with -SkipHttpErrorCheck, so probe into memory.
      $probe = Invoke-WebRequest -Uri $downloadUrl -Headers $headers -SkipHttpErrorCheck -ErrorAction Stop
      if ($probe.StatusCode -eq 200) {
        [IO.File]::WriteAllBytes($existingPath, [byte[]]$probe.Content)
        $existingSha = (Get-FileHash -LiteralPath $existingPath -Algorithm SHA256).Hash.ToLowerInvariant()
        if ($existingSha -cne $bundleSha) { throw "Feed '$ExperimentalFeed' already holds $ProductId $feedVersion (feed versions ignore '+' build metadata) with different bytes ($existingSha); versions are immutable. Bump the base version or have the operator remove the orphaned package." }
        $feedState = 'already-present-identical'
      } elseif ($probe.StatusCode -ne 404) {
        throw "Feed probe of '$downloadUrl' returned HTTP $($probe.StatusCode)."
      } else {
        Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Debug -Message "Calling $baseUrl/upack/$ExperimentalFeed/upload" -Tag 'RestCall'
        Invoke-RestMethod -Uri "$baseUrl/upack/$ExperimentalFeed/upload" -Method Post -InFile $bundlePath -ContentType 'application/zip' -Headers $headers -MaximumRedirection 0 -TimeoutSec 300 -ErrorAction Stop | Out-Null
        Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Debug -Message "Successfully returned from $baseUrl/upack/$ExperimentalFeed/upload" -Tag 'RestCall'
        $verifyPath = Join-Path $buildEvidence 'feed-verified.upack'
        Invoke-WebRequest -Uri $downloadUrl -Headers $headers -OutFile $verifyPath -ErrorAction Stop | Out-Null
        if ((Get-FileHash -LiteralPath $verifyPath -Algorithm SHA256).Hash.ToLowerInvariant() -cne $bundleSha) { throw 'Bytes downloaded from the feed do not equal the uploaded bundle.' }
        Remove-Item -LiteralPath $verifyPath -Force
      }
    } finally { $apiKey = $null; $headers = $null }

    # Task 16.78: the release stage verifies every tier with a hash-bound bundle verifier and
    # manifest schema. Reuse the bundler's own snapshot when its context carries one
    # (New-CommanderReleaseBundle); otherwise snapshot the committed primitives here.
    $bundleContext = $null
    if ($bundle.PSObject.Properties['ContextPath'] -and $bundle.ContextPath -and (Test-Path -LiteralPath ([string]$bundle.ContextPath) -PathType Leaf)) {
      $bundleContext = Get-Content -LiteralPath ([string]$bundle.ContextPath) -Raw | ConvertFrom-Json -Depth 12
    }
    if ($bundleContext -and $bundleContext.PSObject.Properties['tooling'] -and $bundleContext.PSObject.Properties['bundleVerifier'] -and $bundleContext.PSObject.Properties['manifestSchema']) {
      $tooling = @($bundleContext.tooling | ForEach-Object { [ordered]@{ path = [string]$_.path; sha256 = ([string]$_.sha256).ToLowerInvariant() } })
      $bundleVerifier = [string]$bundleContext.bundleVerifier
      $manifestSchema = [string]$bundleContext.manifestSchema
    } else {
      $toolingSnapshot = Join-Path $buildEvidence 'tooling'
      [IO.Directory]::CreateDirectory($toolingSnapshot) | Out-Null
      $tooling = @(foreach ($relative in @('src/ATAP.Utilities.BuildTooling.PowerShell/public/New-ReleaseBundle.ps1', 'SolutionDocumentation/schemas/manifest.schema.json')) {
          if (@(& git -C $buildToolingRoot status --porcelain -- $relative).Count) { throw "Release verification tooling must be committed: $relative" }
          $target = Join-Path $toolingSnapshot (Split-Path -Leaf $relative)
          Copy-Item -LiteralPath (Join-Path $buildToolingRoot $relative) -Destination $target -Force
          [ordered]@{ path = $target; sha256 = (Get-FileHash -LiteralPath $target -Algorithm SHA256).Hash.ToLowerInvariant(); sourcePath = $relative }
        })
      $bundleVerifier = [string]$tooling[0].path
      $manifestSchema = [string]$tooling[1].path
    }
    foreach ($item in $tooling) {
      if ((Get-FileHash -LiteralPath $item.path -Algorithm SHA256).Hash -ine $item.sha256) { throw "Release verification tooling hash mismatch: $($item.path)" }
    }

    # 6. Nonsecret release context + stage evidence for the promotion adapter.
    $contextDatabaseReference = $databaseReference.Clone()
    $contextDatabaseReference.nupkgSha256 = $databasePackageSha
    $contextDatabaseReference.feed = $databaseFeed
    $context = [ordered]@{
      schemaVersion = '1.0'; productId = $ProductId; version = $ReleaseVersion; artifactKind = $contract.ArtifactKind
      sourceCommit = $sourceCommit; sourceTag = $SourceTag; branch = $Branch
      bundlePath = $bundlePath; bundleSha256 = $bundleSha; bundleContextPath = [string]$bundle.ContextPath
      signerThumbprint = $signer; signedBy = "$env:USERDOMAIN\$env:USERNAME"; signedFiles = @($toSign.Name); timestampAuthority = $tsa.AbsoluteUri
      signedInventoryPath = $inventoryPath; signedInventorySha256 = $inventorySha.ToLowerInvariant()
      proGetBaseUrl = $baseUrl; experimentalFeed = $ExperimentalFeed; feedVersion = $feedVersion; feedState = $feedState
      databasePackageReference = $contextDatabaseReference; ceilingTier = $applicationCeiling
      installerRelativePath = $contract.InstallerRelativePath; evidenceRoot = $EvidenceRoot
      tooling = $tooling; bundleVerifier = $bundleVerifier; manifestSchema = $manifestSchema; worktreeId = $WorktreeId
      buildMaster = @{ applicationName = $ApplicationName; buildId = $BuildMasterBuildId; buildNumber = $BuildNumber; executionId = $ExecutionId; host = $env:COMPUTERNAME }
      builtUtc = [DateTime]::UtcNow.ToString('o')
    }
    $contextPath = Join-Path $buildEvidence 'release-context.json'
    $contextSha = Write-StageJson -Path $contextPath -Object $context
    $null = Write-StageJson -Path (Join-Path $buildEvidence 'Experimental.json') -Object ([ordered]@{ success = $true; stage = 'Experimental'; buildId = $BuildMasterBuildId; contextSha256 = $contextSha.ToLowerInvariant(); bundleSha256 = $bundleSha; feed = $ExperimentalFeed; feedState = $feedState })

    Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Important -Message "Built, signed and $feedState : $ProductId $ReleaseVersion ($bundleSha) on $ExperimentalFeed; context $contextPath"
    [pscustomobject]@{
      Succeeded = $true; ProductId = $ProductId; Version = $ReleaseVersion; SourceCommit = $sourceCommit; SourceTag = $SourceTag
      Signer = $signer; SignedBy = "$env:USERDOMAIN\$env:USERNAME"; SignedCount = $signedFiles.Count; SigningOperations = $signing.SignedCount
      PublishRoot = $publishRoot; SignedRoot = $signedRoot; BundlePath = $bundlePath; BundleSha256 = $bundleSha
      Feed = $ExperimentalFeed; FeedState = $feedState; ContextPath = $contextPath; ContextSha256 = $contextSha; EvidenceRoot = $buildEvidence
    }
  }

  END { Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Verbose -Message "Leaving $fn" }
}

if ($MyInvocation.InvocationName -ne '.' -and $MyInvocation.InvocationName -ne '&') {
  $ErrorActionPreference = 'Stop'
  $ConfirmPreference = 'None'
  Import-Module PSFramework -ErrorAction Stop
  try {
    # BuildMaster runs this with -NoProfile: bootstrap $global:settings from the ATAP.Utilities
    # worktree exactly as the other stage runners do, so Get-SecretATAP can resolve the vault.
    if ([string]::IsNullOrWhiteSpace($BuildToolingModulePath)) { throw 'BuildToolingModulePath is required.' }
    $bootstrapRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $BuildToolingModulePath))
    . (Join-Path -Path $PSScriptRoot -ChildPath 'BuildMasterRunContext.Common.ps1')
    Initialize-LocalHostSettings -SourcePath $bootstrapRoot
    $bound = @{}
    foreach ($name in $PSBoundParameters.Keys) { $bound[$name] = $PSBoundParameters[$name] }
    if ($bound.ContainsKey('ExpectedTestsPassed')) { $bound['ExpectedTestsPassed'] = [int]$bound['ExpectedTestsPassed'] }
    $result = Invoke-ApplicationBuildMasterStage @bound -Confirm:$false
    $result | ConvertTo-Json -Depth 6
    exit 0
  } catch {
    [Console]::Error.WriteLine($_.Exception.Message)
    [Console]::Error.WriteLine($_.ScriptStackTrace)
    exit 1
  }
}
