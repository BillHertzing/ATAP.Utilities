#Requires -Version 7.5
# Executable BuildMaster stage runner for BoltOnRelease-5Stage.otter.
# Dot-sourcing defines functions only; `pwsh -File` runs the guarded block at the bottom.
#
# Stages (one BuildMaster application per product):
#   Prepare       - build from the tagged commit, test, freeze the unsigned payload, write the approval
#                   request. Uses no key and writes to no feed.
#   Experimental  - GATED BY BILL'S MANUAL APPROVAL IN BUILDMASTER. Clock preflight, one SignTool attempt
#                   per allowlisted file AS THE BUILDMASTER SERVICE IDENTITY, independent verification in
#                   a separate process, deterministic package, upload to releasebundle-experimental.
#   Development, Integration, QA - promote the same bytes one hop, only while stage <= CeilingTier.
#   Production    - one more hop for a product Get-BoltOnReleaseProductionProducts admits; refused for every other.
#   A tier stage above CeilingTier ends quietly: it succeeds, promotes nothing and writes no marker.
#
# STANDING RULE (Bill, 2026-12-10): no AI chat may call Approve-BuildMasterStage, or use
# Start-BuildMasterDeployment -Force, on this pipeline or its applications.
#
# Everything that decides WHAT is signed and WITH WHAT comes from BoltOnReleaseAuthenticodeSigning.ps1.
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
  [string]$CeilingTier,
  [string]$ProGetUrl,
  [string]$ProGetApiKeySecretName,
  [string]$SignToolPath,
  [string]$NuGetConfigPath,
  [string]$HostAssemblyDirectories,
  [string]$ExpectedHostName,
  [string]$DryRun
)

function Get-BoltOnReleaseCaptureTerms {
  param([string]$ProductId, [string]$ReleaseVersion)
  if ($ProductId -cne 'ATAP.Utilities.BoltOns.AIProxy') { return }
  # The terms and their hash change together with the text that the release packs.
  if ($ReleaseVersion -ceq '0.1.24') {
    [ordered]@{
      consentId = 'capture'
      version = 'AIProxyCapture.v3'
      termsPackagePath = 'consents/capture.AIProxyCapture.v3.md'
      termsSha256 = 'A51B433AFAD396FE8201CD00058C8B3D8AE743BB0C2C4D864D9EC5A34BDAC66B'
    }
  } elseif ($ReleaseVersion -cin '0.1.13', '0.1.14', '0.1.15', '0.1.16', '0.1.17', '0.1.18', '0.1.19', '0.1.20', '0.1.21', '0.1.22', '0.1.23') {
    [ordered]@{
      consentId = 'capture'
      version = 'AIProxyCapture.v2'
      termsPackagePath = 'consents/capture.AIProxyCapture.v2.md'
      termsSha256 = 'D1EE17C69C086CCC76174E3206AAC73FC318B9897B90EB2ACF7C4B8DC2717E9E'
    }
  }
}

function Assert-BoltOnReleaseCaptureTerms {
  param($Expected, $Descriptor, $Payload)
  $declared = @($Descriptor.Consents)
  $paths = @($Payload.Keys | Where-Object { $_ -like 'consents/*' })
  if ($null -eq $Expected) {
    if ($declared.Count -or $paths.Count) { throw 'Unexpected consent declaration or terms.' }
    return
  }
  if ($Descriptor.ConsentsMemberPresent -ne $true -or $declared.Count -ne 1 -or
      $paths.Count -ne 1 -or $paths[0] -cne $Expected.termsPackagePath -or
      $declared[0].ConsentId -cne $Expected.consentId -or $declared[0].Version -cne $Expected.version -or
      $declared[0].TermsPackagePath -cne $Expected.termsPackagePath -or $declared[0].TermsSha256 -cne $Expected.termsSha256 -or
      [Convert]::ToHexString([Security.Cryptography.SHA256]::HashData([byte[]]$Payload[$paths[0]])) -cne $Expected.termsSha256) {
    throw 'AIProxy capture terms differ from the admitted release, descriptor or payload.'
  }
}

function Get-BoltOnReleaseLibraryRule {
  # The ATAP libraries that a BoltOn package may leave unmarked. The same data as UnmarkedOlderKey and UnmarkedUntil in
  # Ace Deployment/InstallerReleaseRules.ps1: BoltOnRelease-5Stage.Tests.ps1 compares the two, and Ace's tests compare
  # that file with the Installer. Change all three together.
  [ordered]@{
    # AIProxy still ships these with the older Foundation key. Remove a name when its library is signed again.
    UnmarkedOlderKey = @(
      'ATAP.Utilities.ETW.dll', 'ATAP.Utilities.Plugin.Interfaces.dll',
      'ATAP.Utilities.Secrets.BitwardenSecretsManager.dll', 'ATAP.Utilities.Secrets.BitwardenSecretsManager.Windows.dll',
      'ATAP.Utilities.Secrets.Enumerations.dll', 'ATAP.Utilities.Secrets.Interfaces.dll',
      'ATAP.Utilities.Secrets.Model.dll', 'ATAP.Utilities.Secrets.StringConstants.dll')
    # Signed with the current key, but not marked up to and including these releases.
    UnmarkedUntil    = [ordered]@{
      File = 'ATAP.Utilities.Sqlite.MigrationContract.dll'
      'atap-foundation.ai-proxy' = '0.1.24'
      'atap-consulting.coordinator-communications' = '0.2.1'
      'atap-consulting.coordinator-orchestrator' = '0.2.1'
    }
  }
}

function Assert-BoltOnReleaseMarkedLibrary {
  <#
  .SYNOPSIS
    Throws unless every ATAP library of the package sits in app/, is spelled exactly, and is marked as signed.
  .DESCRIPTION
    The Installer refuses any other package. A feed version cannot be reused, so the runner refuses it before the
    upload. A file counts as an ATAP library by its name, in any case. Only the files of Get-BoltOnReleaseLibraryRule
    may be unmarked. ATAP Foundation signs every ATAP library, so a product of another owner may not sign one itself:
    it keeps the Foundation file (RetainedSignedFiles), whose signer Prepare and the independent verification check.
  .PARAMETER Product
    The product row (Get-BoltOnReleaseProduct).
  .PARAMETER ReleaseVersion
    The release version.
  .PARAMETER PayloadFiles
    Rows with path and, for a marked file, timestampCertificateSha256, as in the manifest.
  .EXAMPLE
    Assert-BoltOnReleaseMarkedLibrary -Product $product -ReleaseVersion '0.1.24' -PayloadFiles $rows
  #>
  [CmdletBinding()]
  param(
    [Parameter(Mandatory)]$Product,
    [Parameter(Mandatory)][string]$ReleaseVersion,
    [Parameter(Mandatory)][Collections.IDictionary[]]$PayloadFiles
  )
  $rule = Get-BoltOnReleaseLibraryRule
  foreach ($row in $PayloadFiles) {
    $path = [string]$row['path']
    $file = [IO.Path]::GetFileName($path)
    if ($file -notmatch '\AATAP\.(?:.*\.)?dll\z') { continue }
    $label = "$($Product.ProductCode) ${ReleaseVersion}: $path"
    if ($path -cnotmatch '\Aapp/ATAP\.(?:[^/]*\.)?dll\z') { throw "$label must be app/ATAP.<name>.dll, spelled exactly so." }
    if ($row['timestampCertificateSha256']) {
      if ($Product.Owner -cne 'Foundation' -and @($Product.RetainedSignedFiles) -cnotcontains $path) {
        throw "$label would be signed by $($Product.Owner). ATAP Foundation signs every ATAP library."
      }
      continue
    }
    $olderKey = $Product.ProductCode -ceq 'atap-foundation.ai-proxy' -and $file -cin $rule.UnmarkedOlderKey
    $until = $rule.UnmarkedUntil[[string]$Product.ProductCode]
    $contract = $file -ceq $rule.UnmarkedUntil.File -and $until -and [version]$ReleaseVersion -le [version]$until
    if (-not $olderKey -and -not $contract) {
      throw "$label is not marked as signed. Add it to the product's RetainedSignedFiles, with a file that ATAP Foundation signed."
    }
  }
}

function Assert-BoltOnReleaseLibraryName {
  <#
  .SYNOPSIS
    Throws when a DLL's file name and the assembly name inside it differ, and either one is an ATAP name.
  .DESCRIPTION
    The same rule as RequireOwnNames in the Installer (LibraryCompatibility.cs). A DLL that is not a readable PE file is
    refused too. A native DLL has no assembly name, so it may not have an ATAP file name.
  .PARAMETER Root
    The folder that holds the payload.
  .PARAMETER Paths
    The payload paths. Only DLLs in app/ are read.
  .EXAMPLE
    Assert-BoltOnReleaseLibraryName -Root $unsignedRoot -Paths $inventory.path
  #>
  [CmdletBinding()]
  param(
    [Parameter(Mandatory)][string]$Root,
    [Parameter(Mandatory)][string[]]$Paths
  )
  foreach ($path in $Paths) {
    if ($path -notmatch '\Aapp/.*\.dll\z') { continue }
    $expected = [IO.Path]::GetFileNameWithoutExtension($path)
    $name = $null
    $pe = [Reflection.PortableExecutable.PEReader]::new([IO.MemoryStream]::new([IO.File]::ReadAllBytes((Join-Path $Root $path))))
    try {
      # As a method: PowerShell hides an error from a property and would take a damaged DLL for a native one.
      if ($pe.get_HasMetadata()) {
        $md = [Reflection.Metadata.PEReaderExtensions]::GetMetadataReader($pe)
        if ($md.IsAssembly) { $name = $md.GetString($md.GetAssemblyDefinition().Name) }
      }
    } catch { throw "$path is not a readable DLL: $($_.Exception.Message)" }
    finally { $pe.Dispose() }
    if (($expected -match '\AATAP(?:\.|\z)' -or $name -match '\AATAP\.') -and -not [string]::Equals($name, $expected, [StringComparison]::Ordinal)) {
      throw "$path contains the assembly '$($name ?? '(none)')', not '$expected'."
    }
  }
}

function Get-BoltOnReleaseClockOffset {
  <#
  .SYNOPSIS
    Returns this host's clock offset, in seconds, from an SNTP server.
  .DESCRIPTION
    One SNTP (RFC 4330) client request over UDP 123. Needs no administrative right, unlike
    `w32tm /query /status`, so the BuildMaster service identity can run it. A failed query is a throw:
    the caller must refuse to sign when the clock cannot be checked.
  .PARAMETER Server
    SNTP server name.
  .PARAMETER TimeoutMilliseconds
    Receive timeout.
  .OUTPUTS
    PSCustomObject with Server, OffsetSeconds, RoundTripSeconds, Stratum and ObservedUtc.
  .EXAMPLE
    Get-BoltOnReleaseClockOffset -Server time.windows.com
  #>
  [CmdletBinding()]
  [OutputType([pscustomobject])]
  param(
    [Parameter(Mandatory)][ValidateNotNullOrEmpty()][string]$Server,
    [ValidateRange(500, 30000)][int]$TimeoutMilliseconds = 5000
  )
  $epoch = [datetime]::new(1900, 1, 1, 0, 0, 0, [DateTimeKind]::Utc)
  $toSeconds = {
    param([byte[]]$Buffer, [int]$Offset)
    $whole = ([uint64]$Buffer[$Offset] -shl 24) -bor ([uint64]$Buffer[$Offset + 1] -shl 16) -bor ([uint64]$Buffer[$Offset + 2] -shl 8) -bor [uint64]$Buffer[$Offset + 3]
    $fraction = ([uint64]$Buffer[$Offset + 4] -shl 24) -bor ([uint64]$Buffer[$Offset + 5] -shl 16) -bor ([uint64]$Buffer[$Offset + 6] -shl 8) -bor [uint64]$Buffer[$Offset + 7]
    [double]$whole + ([double]$fraction / 4294967296.0)
  }
  $request = [byte[]]::new(48)
  $request[0] = 0x1B
  $client = [System.Net.Sockets.UdpClient]::new()
  try {
    $client.Client.ReceiveTimeout = $TimeoutMilliseconds
    $client.Connect($Server, 123)
    $t1 = ([datetime]::UtcNow - $epoch).TotalSeconds
    $null = $client.Send($request, $request.Length)
    $remote = $null
    $reply = $client.Receive([ref]$remote)
    $t4 = ([datetime]::UtcNow - $epoch).TotalSeconds
  } finally { $client.Dispose() }
  if ($reply.Length -lt 48) { throw "SNTP reply from '$Server' is too short." }
  $stratum = [int]$reply[1]
  if ($stratum -lt 1 -or $stratum -gt 15) { throw "SNTP server '$Server' is not synchronized (stratum $stratum)." }
  $t2 = & $toSeconds $reply 32
  $t3 = & $toSeconds $reply 40
  [pscustomobject]@{
    Server           = $Server
    OffsetSeconds    = [math]::Round((($t2 - $t1) + ($t3 - $t4)) / 2, 4)
    RoundTripSeconds = [math]::Round(($t4 - $t1) - ($t3 - $t2), 4)
    Stratum          = $stratum
    ObservedUtc      = [datetime]::UtcNow.ToString('o')
  }
}

function Invoke-BoltOnReleaseProcess {
  <#
  .SYNOPSIS
    Runs one child process with both output streams drained (R-34) and returns exit code and output.
  .PARAMETER FilePath
    Executable.
  .PARAMETER ArgumentList
    Arguments, passed without shell interpretation.
  .PARAMETER WorkingDirectory
    Optional working directory.
  .PARAMETER Environment
    Optional environment variables to set for the child.
  .OUTPUTS
    PSCustomObject with ExitCode, StdOut, StdErr, StartUtc and EndUtc.
  .EXAMPLE
    Invoke-BoltOnReleaseProcess -FilePath dotnet -ArgumentList @('--version')
  #>
  [CmdletBinding()]
  [OutputType([pscustomobject])]
  param(
    [Parameter(Mandatory)][string]$FilePath,
    [Parameter(Mandatory)][AllowEmptyCollection()][AllowEmptyString()][string[]]$ArgumentList,
    [string]$WorkingDirectory,
    [hashtable]$Environment = @{}
  )
  $startInfo = [Diagnostics.ProcessStartInfo]::new()
  $startInfo.FileName = $FilePath
  $startInfo.UseShellExecute = $false
  $startInfo.CreateNoWindow = $true
  $startInfo.RedirectStandardOutput = $true
  $startInfo.RedirectStandardError = $true
  if ($WorkingDirectory) { $startInfo.WorkingDirectory = $WorkingDirectory }
  foreach ($a in $ArgumentList) { [void]$startInfo.ArgumentList.Add($a) }
  foreach ($k in $Environment.Keys) { $startInfo.Environment[$k] = [string]$Environment[$k] }
  $process = [Diagnostics.Process]::new()
  $process.StartInfo = $startInfo
  try {
    $start = [DateTimeOffset]::UtcNow
    if (-not $process.Start()) { throw "Failed to start '$FilePath'." }
    $stdoutTask = $process.StandardOutput.ReadToEndAsync()
    $stderrTask = $process.StandardError.ReadToEndAsync()
    [void]$process.WaitForExitAsync().GetAwaiter().GetResult()
    $end = [DateTimeOffset]::UtcNow
    [pscustomobject]@{ ExitCode = $process.ExitCode; StdOut = $stdoutTask.GetAwaiter().GetResult(); StdErr = $stderrTask.GetAwaiter().GetResult(); StartUtc = $start; EndUtc = $end }
  } finally { $process.Dispose() }
}

function Write-BoltOnReleaseFileOnce {
  <#
  .SYNOPSIS
    Writes bytes to a new file, never over an existing one, and returns its facts.
  .PARAMETER Path
    Destination; must not exist.
  .PARAMETER Bytes
    Content.
  .OUTPUTS
    PSCustomObject with path, bytes and sha256.
  .EXAMPLE
    Write-BoltOnReleaseFileOnce -Path $p -Bytes $b
  #>
  [CmdletBinding()]
  [OutputType([pscustomobject])]
  param([Parameter(Mandatory)][string]$Path, [Parameter(Mandatory)][AllowEmptyCollection()][byte[]]$Bytes)
  [IO.Directory]::CreateDirectory((Split-Path -Parent $Path)) | Out-Null
  $file = [IO.File]::Open($Path, [IO.FileMode]::CreateNew, [IO.FileAccess]::Write, [IO.FileShare]::None)
  try { $file.Write($Bytes, 0, $Bytes.Length); $file.Flush($true) } finally { $file.Dispose() }
  [pscustomobject]@{ path = [IO.Path]::GetFullPath($Path); bytes = $Bytes.Length; sha256 = [Convert]::ToHexString([Security.Cryptography.SHA256]::HashData([IO.File]::ReadAllBytes($Path))) }
}

function Write-BoltOnReleaseJsonOnce {
  <#
  .SYNOPSIS
    Serializes an object as UTF-8 JSON (no BOM, LF) to a new file and returns its facts.
  .PARAMETER Path
    Destination; must not exist.
  .PARAMETER Object
    Value to serialize.
  .OUTPUTS
    PSCustomObject with path, bytes and sha256.
  .EXAMPLE
    Write-BoltOnReleaseJsonOnce -Path $p -Object $o
  #>
  [CmdletBinding()]
  [OutputType([pscustomobject])]
  param([Parameter(Mandatory)][string]$Path, [Parameter(Mandatory)]$Object)
  $text = (ConvertTo-Json -InputObject $Object -Depth 14).Replace("`r`n", "`n") + "`n"
  Write-BoltOnReleaseFileOnce -Path $Path -Bytes ([Text.UTF8Encoding]::new($false).GetBytes($text))
}

function Get-BoltOnReleasePeFacts {
  <#
  .SYNOPSIS
    Reads assembly facts from a managed PE file without loading it.
  .PARAMETER Path
    The assembly.
  .OUTPUTS
    PSCustomObject with Mvid, AssemblyVersion, InformationalVersion, Metadata, EmbeddedSql and HasCertificateDirectory.
  .EXAMPLE
    Get-BoltOnReleasePeFacts -Path $dll
  #>
  [CmdletBinding()]
  [OutputType([pscustomobject])]
  param([Parameter(Mandatory)][string]$Path)
  $stream = [IO.MemoryStream]::new([IO.File]::ReadAllBytes($Path))
  $pe = [Reflection.PortableExecutable.PEReader]::new($stream)
  try {
    $md = [Reflection.Metadata.PEReaderExtensions]::GetMetadataReader($pe)
    $asm = $md.GetAssemblyDefinition()
    $meta = [ordered]@{}
    $info = $null
    foreach ($h in $asm.GetCustomAttributes()) {
      $ca = $md.GetCustomAttribute($h)
      if ($ca.Constructor.Kind -ne [Reflection.Metadata.HandleKind]::MemberReference) { continue }
      $ctor = $md.GetMemberReference([Reflection.Metadata.MemberReferenceHandle]$ca.Constructor)
      if ($ctor.Parent.Kind -ne [Reflection.Metadata.HandleKind]::TypeReference) { continue }
      $name = $md.GetString($md.GetTypeReference([Reflection.Metadata.TypeReferenceHandle]$ctor.Parent).Name)
      $blob = $md.GetBlobReader($ca.Value)
      $null = $blob.ReadUInt16()
      if ($name -ceq 'AssemblyMetadataAttribute') { $k = $blob.ReadSerializedString(); $meta[$k] = $blob.ReadSerializedString() }
      elseif ($name -ceq 'AssemblyInformationalVersionAttribute') { $info = $blob.ReadSerializedString() }
    }
    $embedded = [ordered]@{}
    foreach ($rh in $md.ManifestResources) {
      $res = $md.GetManifestResource($rh)
      $rname = $md.GetString($res.Name)
      if ($rname -notlike '*.sql') { continue }
      $section = $pe.GetSectionData($pe.PEHeaders.CorHeader.ResourcesDirectory.RelativeVirtualAddress)
      $reader = $section.GetReader([int]$res.Offset, $section.Length - [int]$res.Offset)
      $data = $reader.ReadBytes($reader.ReadInt32())
      $embedded[$rname] = [Convert]::ToHexString([Security.Cryptography.SHA256]::HashData($data))
    }
    [pscustomobject]@{
      Mvid                    = $md.GetGuid($md.GetModuleDefinition().Mvid).ToString()
      AssemblyVersion         = $asm.Version.ToString()
      InformationalVersion    = $info
      Metadata                = $meta
      EmbeddedSql             = $embedded
      HasCertificateDirectory = ($pe.PEHeaders.PEHeader.CertificateTableDirectory.Size -ne 0)
    }
  } finally { $pe.Dispose(); $stream.Dispose() }
}

function Invoke-BoltOnReleaseBuildMasterStage {
  <#
  .SYNOPSIS
    Runs one stage of the BoltOn release pipeline as the BuildMaster service identity.
  .DESCRIPTION
    Prepare builds and freezes the unsigned payload and writes the approval request. Experimental (gated by
    Bill's manual approval in BuildMaster) signs the allowlisted files once, verifies them in a separate
    process, packs deterministically and uploads to releasebundle-experimental. Development, Integration
    and QA promote the same bytes one hop while the stage is not above CeilingTier. Production is one more hop, only for a product that Get-BoltOnReleaseProductionProducts admits; it is refused for every other.
    With DryRun the Experimental stage runs every preflight, writes the exact SignTool argument lists and a
    not-for-release package from the unsigned payload, and signs, uploads and promotes nothing.
  .PARAMETER BuildToolingModulePath
    Path to ATAP.Utilities.BuildTooling.PowerShell.psd1 in the committed ATAP.Utilities worktree.
  .PARAMETER SourcePath
    Committed worktree of the product's repository; HEAD must equal the commit SourceTag peels to.
  .PARAMETER BuildMasterBuildId
    BuildMaster build id; isolates the evidence of one build across its stages.
  .PARAMETER BuildNumber
    BuildMaster build number (recorded).
  .PARAMETER ExecutionId
    BuildMaster execution id (recorded).
  .PARAMETER ApplicationName
    BuildMaster application name (recorded).
  .PARAMETER ProductId
    Admitted product id from the boundary.
  .PARAMETER Branch
    Source branch (recorded).
  .PARAMETER Stage
    Prepare, Experimental, Development, Integration, QA or Production.
  .PARAMETER ArtifactsRoot
    Host artifact root (D:\ATAPArtifacts on utat022, C:\ATAPArtifacts on utat01).
  .PARAMETER ReleaseVersion
    Immutable release version: 0.1.N, or 0.2.N for the Coordinator BoltOns only.
  .PARAMETER SourceTag
    Git tag that peels to HEAD of SourcePath.
  .PARAMETER CeilingTier
    Highest tier this release may reach; the tier Bill named.
  .PARAMETER ProGetUrl
    ProGet base URL, for example https://utat022:50000.
  .PARAMETER ProGetApiKeySecretName
    SecretName only; resolved with Get-SecretATAP immediately before each authenticated call.
  .PARAMETER SignToolPath
    signtool.exe; its version and SHA-256 must be in the boundary's approved table.
  .PARAMETER NuGetConfigPath
    The offline NuGet configuration the product is restored with.
  .PARAMETER HostAssemblyDirectories
    Semicolon-separated folders holding host-provided assemblies for the descriptor probe only.
  .PARAMETER ExpectedHostName
    Host this application is bound to; must equal the signer file's release host.
  .PARAMETER DryRun
    'true' signs nothing, uploads nothing and promotes nothing.
  .OUTPUTS
    PSCustomObject describing the stage result and the evidence folder.
  .EXAMPLE
    Invoke-BoltOnReleaseBuildMasterStage -Stage Prepare -ProductId ATAP.Utilities.BoltOns.AIProxy -ReleaseVersion 0.1.9 ...
  .NOTES
    Evidence: <ArtifactsRoot>\BoltOnRelease\<ProductId>\<ReleaseVersion>\bm<BuildMasterBuildId>.
  .LINK
    Plans/BoltOnReleaseAuthenticodeSigning.ps1
  #>
  [CmdletBinding(SupportsShouldProcess = $true)]
  [OutputType([pscustomobject])]
  param(
    [Parameter(Mandatory)][ValidateScript({ Test-Path -LiteralPath $_ -PathType Leaf })][string]$BuildToolingModulePath,
    [Parameter(Mandatory)][ValidateScript({ Test-Path -LiteralPath $_ -PathType Container })][string]$SourcePath,
    [Parameter(Mandatory)][ValidatePattern('\A[0-9]+\z')][string]$BuildMasterBuildId,
    [Parameter(Mandatory)][ValidatePattern('\A[0-9]+\z')][string]$BuildNumber,
    [Parameter(Mandatory)][ValidatePattern('\A[0-9]+\z')][string]$ExecutionId,
    [Parameter(Mandatory)][ValidateNotNullOrEmpty()][string]$ApplicationName,
    [Parameter(Mandatory)][ValidateNotNullOrEmpty()][string]$ProductId,
    [Parameter(Mandatory)][ValidateNotNullOrEmpty()][string]$Branch,
    [Parameter(Mandatory)][ValidateSet('Prepare', 'Experimental', 'Development', 'Integration', 'QA', 'Production')][string]$Stage,
    [Parameter(Mandatory)][ValidateNotNullOrEmpty()][string]$ArtifactsRoot,
    [Parameter(Mandatory)][ValidatePattern('\A0\.[12]\.(?:0|[1-9][0-9]*)\z')][string]$ReleaseVersion,
    [Parameter(Mandatory)][ValidateNotNullOrEmpty()][string]$SourceTag,
    [Parameter(Mandatory)][AllowEmptyString()][string]$CeilingTier,
    [Parameter(Mandatory)][ValidatePattern('\Ahttps://')][string]$ProGetUrl,
    [Parameter(Mandatory)][ValidatePattern('\AProGet\.BuildMaster\.API\.Key\.[A-Za-z0-9]+\z')][string]$ProGetApiKeySecretName,
    [Parameter(Mandatory)][ValidateNotNullOrEmpty()][string]$SignToolPath,
    [Parameter(Mandatory)][ValidateNotNullOrEmpty()][string]$NuGetConfigPath,
    [string]$HostAssemblyDirectories = '',
    [Parameter(Mandatory)][ValidateNotNullOrEmpty()][string]$ExpectedHostName,
    [string]$DryRun = ''
  )

  BEGIN {
    $fn = 'Invoke-BoltOnReleaseBuildMasterStage'
    $mn = 'ATAP.Utilities.BuildTooling.BuildMaster'
    Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Verbose -Message "Entering $fn ($Stage, $ProductId $ReleaseVersion)"
    $plans = $PSScriptRoot
    . (Join-Path $plans 'ApplicationReleaseAuthenticodeSigning.ps1')
    . (Join-Path $plans 'BoltOnReleaseAuthenticodeSigning.ps1')
    . (Join-Path $plans 'BoltOnReleaseVerification.ps1')

    # Helper-load fallback while running from source: the secret resolver for the feed calls.
    if (-not (Get-Command -Name Get-SecretATAP -ErrorAction SilentlyContinue)) {
      $buildToolingRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent ([IO.Path]::GetFullPath($BuildToolingModulePath))))
      . (Join-Path $buildToolingRoot 'src\ATAP.Utilities.BuildTooling.Secrets.PowerShell\public\Get-SecretATAP.ps1')
    }

    $isDryRun = $DryRun -ieq 'true'
    $product = Get-BoltOnReleaseProduct -ProductId $ProductId
    Assert-BoltOnReleaseVersionAllowed -ProductId $ProductId -ReleaseVersion $ReleaseVersion
    $isCoordinator02x = Test-BoltOnReleaseCoordinator02x -ProductId $ProductId -ReleaseVersion $ReleaseVersion
    function Assert-Coordinator020Inventory($Section, $Inventory) {
      if (-not $isCoordinator02x) { return }
      $policyFile = Join-Path $plans 'BoltOnPack\CoordinatorBoltOnPublisherPolicy.ps1'
      if ((Get-FileHash -LiteralPath $policyFile -Algorithm SHA256).Hash -cne (Get-BoltOnReleasePackLibraryPins)['CoordinatorBoltOnPublisherPolicy.ps1']) {
        throw 'Coordinator 0.2.x publisher policy differs from its pin.'
      }
      . $policyFile
      $rows = @(foreach ($row in $Inventory) {
        [ordered]@{ path = $row.path; sizeBytes = [long]$row.bytes; checksumSha256 = $row.sha256 }
      })
      Assert-Coordinator020ReleaseSection -ProductId $ProductId -Section $Section -Rows $rows
    }
    function Assert-MarkedInventory($Inventory) {
      # The approval request's files, marked as New-ReleasePackage will mark them.
      $marked = @($product.SignedFiles) + @($product.RetainedSignedFiles)
      $rows = @(foreach ($row in $Inventory) {
          [ordered]@{ path = $row.path; timestampCertificateSha256 = (($marked -ccontains $row.path) ? $timestampPolicy.ResponderSha256 : $null) }
        })
      Assert-BoltOnReleaseMarkedLibrary -Product $product -ReleaseVersion $ReleaseVersion -PayloadFiles $rows
    }
    $signer = Get-ApplicationReleaseOwnerSigner -Owner $product.Owner
    $timestampPolicy = Get-BoltOnReleaseTimestampPolicy
    $utf8 = [Text.UTF8Encoding]::new($false)
    $hostName = [Environment]::MachineName.ToLowerInvariant()
    if ($hostName -cne $ExpectedHostName.Trim().ToLowerInvariant() -or $hostName -cne $signer.HostName) {
      throw "This runner is on '$hostName' but the application is bound to '$ExpectedHostName' and the $($product.Owner) signer to '$($signer.HostName)'."
    }
    $artifactsFull = [IO.Path]::GetFullPath($ArtifactsRoot).TrimEnd('\')
    if ($artifactsFull -inotmatch '\A[CD]:\\ATAPArtifacts\z') { throw "ArtifactsRoot '$ArtifactsRoot' is not an approved artifact root." }
    $sourceFull = [IO.Path]::GetFullPath($SourcePath).TrimEnd('\')
    $releaseRoot = Join-Path $artifactsFull "BoltOnRelease\$ProductId\$ReleaseVersion\bm$BuildMasterBuildId"
    $prepareRoot = Join-Path $releaseRoot 'Prepare'
    $signRoot = Join-Path $releaseRoot ($isDryRun ? 'DryRun' : 'Sign')
    $packageRoot = Join-Path $signRoot 'Package'
    $requestPath = Join-Path $prepareRoot 'Approval-Request.json'
    $entryName = Split-Path -Leaf $product.EntryFile
    # A stage above the ceiling ends quietly in PROCESS: nothing is promoted and nothing fails (Bill, 2026-12-12).
    $aboveCeiling = $Stage -cne 'Prepare' -and (Test-BoltOnReleaseStageAboveCeiling -Stage $Stage -CeilingTier $CeilingTier -ProductId $ProductId)
    if ($aboveCeiling) { }
    elseif ($Stage -cne 'Prepare') { $null = Assert-BoltOnReleaseStageAllowed -Stage $Stage -CeilingTier $CeilingTier -ProductId $ProductId }
    elseif (-not [string]::IsNullOrEmpty($CeilingTier)) { $null = Assert-BoltOnReleaseStageAllowed -Stage 'Experimental' -CeilingTier $CeilingTier -ProductId $ProductId }
    else { throw 'CeilingTier is empty. Set the release variable CeilingTier to the tier Bill named before Prepare runs.' }

    function Get-SourceIdentity {
      $head = (& git -C $sourceFull rev-parse HEAD | Out-String).Trim()
      if ($LASTEXITCODE -ne 0 -or $head -notmatch '\A[0-9a-f]{40}\z') { throw "Cannot resolve HEAD of '$sourceFull'." }
      $tagCommit = (& git -C $sourceFull rev-parse "$SourceTag^{commit}" 2>$null | Out-String).Trim()
      if ($LASTEXITCODE -ne 0 -or $tagCommit -cne $head) { throw "SourceTag '$SourceTag' does not peel to HEAD '$head' of '$sourceFull'." }
      # Every committed input of the build: the project closure (Contracts included), section and lock files, the
      # MSBuild/SDK inputs on the way to each project, and the pipeline files (Get-BoltOnReleaseSourceInputPaths).
      $inputPaths = @(Get-BoltOnReleaseSourceInputPaths -SourceRoot $sourceFull -Product $product)
      $dirty = @(& git -C $sourceFull status --porcelain --untracked-files=all -- $inputPaths)
      if ($LASTEXITCODE -ne 0) { throw 'git status failed.' }
      if ($dirty.Count -gt 0) { throw "Uncommitted changes under the product's build inputs or the pipeline files; release only committed bytes: $($dirty -join '; ')" }
      return $head
    }

    function Read-ClosedJson {
      param([Parameter(Mandatory)][string]$Path)
      if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) { throw "Required record '$Path' is missing; run the earlier stage first." }
      Get-Content -LiteralPath $Path -Raw | ConvertFrom-Json -Depth 14 -DateKind String
    }

    function Invoke-FeedCall {
      # One authenticated ProGet call; the key lives only inside this function.
      param([Parameter(Mandatory)][scriptblock]$Call, [Parameter(Mandatory)][string]$What)
      $key = $null
      try {
        $key = [string](Get-SecretATAP -SecretName $ProGetApiKeySecretName -SecretStoreType BitwardenSecretsManager -ErrorAction Stop)
        if ([string]::IsNullOrEmpty($key)) { throw "SecretName '$ProGetApiKeySecretName' did not resolve." }
        Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Debug -Message "Calling $What" -Tag 'RestCall'
        $result = & $Call $key
        Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Debug -Message "Successfully returned from $What" -Tag 'RestCall'
        return $result
      } finally { $key = $null }
    }

    function Test-FeedHasPackage {
      # $true when the feed holds exactly these bytes, $false when it holds nothing, throw when it holds other bytes.
      param([Parameter(Mandatory)][string]$Feed, [Parameter(Mandatory)][string]$Sha256, [Parameter(Mandatory)][string]$Scratch)
      $url = "$($ProGetUrl.TrimEnd('/'))/upack/$Feed/download/$ProductId/$ReleaseVersion"
      [IO.Directory]::CreateDirectory((Split-Path -Parent $Scratch)) | Out-Null
      if (Test-Path -LiteralPath $Scratch) { Remove-Item -LiteralPath $Scratch -Force }
      try {
        Invoke-FeedCall -What $url -Call { param($k) Invoke-WebRequest -Uri $url -Headers @{ 'X-ApiKey' = $k } -OutFile $Scratch -MaximumRedirection 0 -TimeoutSec 120 -ErrorAction Stop | Out-Null }
      } catch {
        $response = $_.Exception.PSObject.Properties['Response']
        if ($null -ne $response -and $null -ne $response.Value -and [int]$response.Value.StatusCode -eq 404) { return $false }
        throw "Reading '$url' failed ($($_.Exception.GetType().Name)); no response body logged."
      }
      if ((Get-FileHash -LiteralPath $Scratch -Algorithm SHA256).Hash -cne $Sha256) { throw "Feed '$Feed' already holds $ProductId $ReleaseVersion with different bytes. Versions are immutable; use the next patch version." }
      return $true
    }

    function New-ReleasePackage {
      # Deterministic .upack and schema-3 manifest from a payload folder, through the pinned pack library.
      param([Parameter(Mandatory)][string]$PayloadRoot, [Parameter(Mandatory)][string]$OutRoot, [Parameter(Mandatory)]$Request, [Parameter(Mandatory)][bool]$Signed)
      # The pinned pack library was written and released without strict mode; keep it byte-identical and run it as released.
      Set-StrictMode -Off
      $library = Join-Path $plans 'BoltOnPack'
      $pins = Get-BoltOnReleasePackLibraryPins
      foreach ($name in $pins.Keys) {
        if ((Get-FileHash -LiteralPath (Join-Path $library $name) -Algorithm SHA256).Hash -cne $pins[$name]) { throw "Pack library file '$name' differs from its pin." }
      }
      . (Join-Path $library 'Pack-CoordinatorReleaseCandidate.ps1')
      . (Join-Path $library 'BoltOnManifest.ps1')
      . (Join-Path $library 'CoordinatorBoltOnPublisherPolicy.ps1')
      $payload = [Collections.Generic.SortedDictionary[string, byte[]]]::new([StringComparer]::Ordinal)
      foreach ($row in $Request.inventory) {
        Assert-CoordinatorCandidateRelativePath $row.path
        $payload.Add([string]$row.path, [IO.File]::ReadAllBytes((Join-Path $PayloadRoot $row.path)))
      }
      # Prepare admitted each retained file by its signer and pinned timestamp responder; these must be those bytes.
      Assert-BoltOnReleaseRetainedUnchanged -RetainedPaths @($product.RetainedSignedFiles) -Inventory @($Request.inventory) -Payload $payload
      $stamped = @($product.SignedFiles) + @($product.RetainedSignedFiles)
      $rows = @(foreach ($path in $payload.Keys) {
          $r = [ordered]@{ path = $path; sizeBytes = [long]$payload[$path].Length; checksumSha256 = (Get-CoordinatorCandidateHash $payload[$path]) }
          if ($stamped -ccontains $path) { $r.timestampCertificateSha256 = $timestampPolicy.ResponderSha256 }
          $r
        })
      Assert-BoltOnReleaseMarkedLibrary -Product $product -ReleaseVersion $ReleaseVersion -PayloadFiles $rows
      $scripts = @($payload.Keys | Where-Object { $_.StartsWith('templates/', [StringComparison]::Ordinal) })
      $binding = $null
      $streams = [string[]]@(Get-BoltOnReleaseUploadStreams -Product $product)
      if ($null -ne $Request.PSObject.Properties['section'] -and $null -ne $Request.section) {
        # The section frozen at Prepare, re-checked against these payload bytes, with the script hashes filled in.
        $hashes = [ordered]@{}; foreach ($path in $payload.Keys) { $hashes[$path] = Get-CoordinatorCandidateHash $payload[$path] }
        $section = Resolve-BoltOnReleaseSection -Section ($Request.section | ConvertTo-Json -Depth 14 | ConvertFrom-Json -AsHashtable -DateKind String) -Product $product -PayloadHashes $hashes
        $scripts = @($section.privateData[0].schemaScripts | ForEach-Object { $_.path })
        if ($section.privateData[0].Contains('provisioningBinding')) { $binding = $section.privateData[0].provisioningBinding }
      } else {
        $section = [ordered]@{
          schemaVersion = 2; productCode = $product.ProductCode; catalogProductId = $product.CatalogProductId
          entryAssembly = $product.EntryFile; descriptorType = $product.DescriptorType
          privateData = @([ordered]@{ file = $product.PrivateDataFile; schemaScripts = @($scripts | ForEach-Object { [ordered]@{ path = $_; sha256 = (Get-CoordinatorCandidateHash $payload[$_]) } }) })
          requires = @(); sharedAssemblies = @(); exports = @(); imports = @(); consents = @()
        }
        if ($streams.Count) { $section['uploadStreams'] = $streams }
      }
      $policy = @{ productId = $ProductId; code = $product.ProductCode; catalog = $product.CatalogProductId; store = $product.PrivateDataFile; binding = $binding; descriptorType = $product.DescriptorType; scripts = $scripts; uploadStreams = $streams }

      # Descriptor probe in a fresh child process on scratch copies of the application assemblies.
      $probeRoot = Join-Path $OutRoot 'Scratch\Descriptor'
      [IO.Directory]::CreateDirectory($probeRoot) | Out-Null
      foreach ($path in $payload.Keys) {
        if ($path.StartsWith('app/', [StringComparison]::Ordinal) -and $path.EndsWith('.dll', [StringComparison]::Ordinal)) {
          [IO.File]::WriteAllBytes((Join-Path $probeRoot ([IO.Path]::GetFileName($path))), $payload[$path])
        }
      }
      $probe = Invoke-BoltOnReleaseProcess -FilePath ([Environment]::ProcessPath) -ArgumentList @(
        '-NoLogo', '-NonInteractive', '-File', (Join-Path $library 'Probe-AIProxyDescriptor.ps1'),
        '-app', $probeRoot, '-entry', $entryName, '-type', $product.DescriptorType, '-hostDirList', $HostAssemblyDirectories)
      if ($probe.ExitCode -ne 0) { throw "Descriptor probe exited $($probe.ExitCode): $($probe.StdErr)" }
      $descriptor = $probe.StdOut.Substring($probe.StdOut.IndexOf('{')) | ConvertFrom-Json -Depth 6
      if ($descriptor.AssemblyName -cne ($entryName -replace '\.dll\z', '') -or $descriptor.ProductCode -cne $product.ProductCode -or
          $descriptor.Version -cne $ReleaseVersion -or -not $descriptor.IsPublic) {
        throw "Entry descriptor differs from the release: $($probe.StdOut.Trim())"
      }
      $terms = Get-BoltOnReleaseCaptureTerms -ProductId $ProductId -ReleaseVersion $ReleaseVersion
      Assert-BoltOnReleaseCaptureTerms -Expected $terms -Descriptor $descriptor -Payload $payload
      if ($null -ne $terms) { $section['consents'] = @($terms) }

      $archive = New-CoordinatorCandidateZip $ProductId $ReleaseVersion $rows $payload
      $repeat = New-CoordinatorCandidateZip $ProductId $ReleaseVersion $rows $payload
      $archiveSha = Get-CoordinatorCandidateHash $archive
      if ($archive.Length -ne $repeat.Length -or $archiveSha -cne (Get-CoordinatorCandidateHash $repeat)) { throw 'Archive is not deterministic.' }
      Assert-CoordinatorCandidateZip $archive $ProductId $ReleaseVersion $rows
      $manifestArgs = @{
        ProductId = $ProductId; Version = $ReleaseVersion; RuntimeIdentifier = 'win-x64'; BuildProductVersion = [string]$Request.informationalVersion
        SizeBytes = $archive.Length; ArchiveSha256 = $archiveSha; CertificateSha256 = $signer.LeafSha256; RootSha256 = $signer.RootSha256
        Rows = $rows; BoltOn = $section; CoordinatorPolicy = $policy
      }
      $manifest = New-CoordinatorCandidateManifestBytes @manifestArgs -ActiveCoordinator020:$isCoordinator02x
      $packageFolder = Join-Path $OutRoot 'Package'
      $archiveFact = Write-BoltOnReleaseFileOnce -Path (Join-Path $packageFolder "$ProductId-$ReleaseVersion.upack") -Bytes $archive
      $manifestFacts = @(foreach ($name in @(Get-BoltOnManifestNames 3 $ProductId $ReleaseVersion)) { Write-BoltOnReleaseFileOnce -Path (Join-Path $packageFolder $name) -Bytes $manifest })
      $receipt = [ordered]@{
        documentType = 'BoltOnReleasePackageReceipt'; notForRelease = (-not $Signed); productId = $ProductId; releaseVersion = $ReleaseVersion
        informationalVersion = [string]$Request.informationalVersion; archive = $archiveFact; manifests = $manifestFacts
        payloadCount = $rows.Count; members = $rows; section = $section; descriptor = $descriptor; libraryPins = $pins
        buildMasterBuildId = $BuildMasterBuildId; observedUtc = [DateTimeOffset]::UtcNow.ToString('o')
      }
      $null = Write-BoltOnReleaseJsonOnce -Path (Join-Path $OutRoot 'Pack-Receipt.json') -Object $receipt
      return [pscustomobject]@{ ArchivePath = $archiveFact.path; ArchiveSha256 = $archiveFact.sha256; ManifestPaths = @($manifestFacts.path) }
    }
  }

  PROCESS {
    if (-not $PSCmdlet.ShouldProcess("$ProductId $ReleaseVersion", "BoltOn release stage $Stage$($isDryRun ? ' (dry run)' : '')")) { return }

    if ($aboveCeiling) {
      Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Important -Message "Stage $Stage is above the approved ceiling $CeilingTier for $ProductId $ReleaseVersion. Nothing is promoted; the release ended at $CeilingTier."
      return [pscustomobject]@{ Succeeded = $true; Stage = $Stage; DryRun = $isDryRun; AboveCeiling = $true; NothingPromoted = $true; ProductId = $ProductId; Version = $ReleaseVersion; CeilingTier = $CeilingTier; EvidenceRoot = $releaseRoot }
    }

    if ($Stage -ceq 'Prepare') {
      if (Test-Path -LiteralPath $releaseRoot) { throw "Release evidence '$releaseRoot' already exists; a build prepares once." }
      $commit = Get-SourceIdentity
      $versionTier = Assert-BoltOnReleaseVersionTier -VersionJsonPath (Join-Path $sourceFull (Join-Path (Split-Path -Parent $product.ProjectPath) 'version.json')) -CeilingTier $CeilingTier -ReleaseVersion $ReleaseVersion -ProductId $ProductId
      $nuGetLockFilePath = Join-Path $sourceFull $product.NuGetLockFile
      foreach ($required in @($nuGetLockFilePath, $NuGetConfigPath)) {
        if (-not (Test-Path -LiteralPath $required -PathType Leaf)) { throw "Build input '$required' is missing." }
      }
      [IO.Directory]::CreateDirectory($prepareRoot) | Out-Null
      $executionName = "bm$BuildMasterBuildId-$ExecutionId"
      $worktreeId = "BoltOnRelease-$($product.ProductId)"
      $buildRoot = Join-Path $artifactsFull "dotnet\$($product.Repository)\$worktreeId\$executionName"
      foreach ($d in 'Cli', 'Tmp', 'NuGet', 'HttpCache') { [IO.Directory]::CreateDirectory((Join-Path $buildRoot $d)) | Out-Null }
      $environment = @{
        DOTNET_CLI_HOME = "$buildRoot\Cli"; TEMP = "$buildRoot\Tmp"; TMP = "$buildRoot\Tmp"; NUGET_PACKAGES = "$buildRoot\NuGet"; NUGET_HTTP_CACHE_PATH = "$buildRoot\HttpCache"
        DOTNET_CLI_TELEMETRY_OPTOUT = '1'; DOTNET_NOLOGO = '1'; DOTNET_CLI_USE_MSBUILD_SERVER = '0'; MSBUILDDISABLENODEREUSE = '1'
        # A per-run DOTNET_CLI_HOME makes the .NET first-run step append '<home>\.dotnet\tools' to the
        # account's persistent user PATH, one dead entry per run. '0' turns that step off.
        DOTNET_ADD_GLOBAL_TOOLS_TO_PATH = '0'
      }
      $project = Join-Path $sourceFull $product.ProjectPath
      $rootForward = $artifactsFull.Replace('\', '/')
      # A product with project references (ProjectLockFiles = 'EachProject') lets its repository give every project in
      # the restore graph its own committed win-x64 lock file; a global NuGetLockFilePath would point them all at one file.
      # Its repository selects that file on RuntimeIdentifier, which 'restore --runtime' does not set (it sets the plural
      # RuntimeIdentifiers), so it is passed explicitly.
      $lockProperty = ($product.ProjectLockFiles -ceq 'EachProject') ? @('-p:RuntimeIdentifier=win-x64') : @("-p:NuGetLockFilePath=$nuGetLockFilePath")
      $common = $lockProperty + @(
        '-p:RestorePackagesWithLockFile=true', '-p:RestoreForceEvaluate=false', '-p:NuGetAudit=false',
        '-p:SelfContained=false', '-p:UseAppHost=false', '-p:CopyLocalLockFileAssemblies=true', '-p:GenerateDependencyFile=true', '-p:GeneratePackageOnBuild=false',
        '-p:PackageLifeCycleStage=Sprint', "-p:ATAPArtifactsRoot=$rootForward", "-p:ATAPArtifactsWorktreeId=$worktreeId", "-p:ATAPArtifactsExecutionId=$executionName",
        '-p:ATAPLoadBearingLockValidation=true')
      $steps = [ordered]@{
        Restore = @('restore', $project, '--runtime', 'win-x64', '--locked-mode', '--disable-build-servers', '--tl:off', '--configfile', $NuGetConfigPath, '--packages', "$buildRoot\NuGet", '--artifacts-path', $buildRoot, '-p:Configuration=Release') + $common
        Build   = @('build', $project, '--configuration', 'Release', '--framework', $product.TargetFramework, '--runtime', 'win-x64', '--no-restore', '--disable-build-servers', '--tl:off', '--artifacts-path', $buildRoot,
          "-p:RestoreConfigFile=$NuGetConfigPath", "-p:RestorePackagesPath=$buildRoot\NuGet", '-p:RestoreLockedMode=true', "-p:BuildProjectReferences=$(($product.ProjectLockFiles -ceq 'EachProject') ? 'true' : 'false')") + $common
      }
      $tests = $null
      if (-not [string]::IsNullOrEmpty($product.TestProjectPath)) {
        $testRoot = Join-Path $artifactsFull "dotnet\$($product.Repository)\$worktreeId\$executionName-tests"
        $trx = Join-Path $prepareRoot 'UnitTests.trx'
        $steps['Test'] = @('test', (Join-Path $sourceFull $product.TestProjectPath), '--configuration', 'Release', '--artifacts-path', $testRoot, '--tl:off',
          '-p:PackageLifeCycleStage=Sprint', "-p:ATAPArtifactsRoot=$rootForward", "-p:ATAPArtifactsWorktreeId=$worktreeId", "-p:ATAPArtifactsExecutionId=$executionName-tests",
          '--logger', "trx;LogFileName=$trx")
      }
      $phases = [ordered]@{}
      foreach ($name in $steps.Keys) {
        Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Important -Message "dotnet $name for $ProductId $ReleaseVersion"
        $stepEnvironment = ($name -ceq 'Test') ? @{ DOTNET_CLI_TELEMETRY_OPTOUT = '1'; DOTNET_NOLOGO = '1'; DOTNET_ADD_GLOBAL_TOOLS_TO_PATH = '0' } : $environment
        if ($name -ceq 'Test' -and -not [string]::IsNullOrEmpty($product.TestFixtureRootVariable)) {
          # The tests refuse to run without a fully qualified, existing, disposable fixture folder.
          $fixtureRoot = "$testRoot-fixtures"
          [IO.Directory]::CreateDirectory($fixtureRoot) | Out-Null
          $stepEnvironment[$product.TestFixtureRootVariable] = $fixtureRoot
        }
        $run = Invoke-BoltOnReleaseProcess -FilePath 'dotnet' -ArgumentList $steps[$name] -WorkingDirectory $sourceFull -Environment $stepEnvironment
        Set-Content -LiteralPath (Join-Path $prepareRoot "$name.log") -Value ($run.StdOut + $run.StdErr)
        $phases[$name] = [ordered]@{ arguments = $steps[$name]; exit = $run.ExitCode }
        if ($run.ExitCode -ne 0) { throw "dotnet $name failed (exit $($run.ExitCode)); see '$prepareRoot\$name.log'." }
      }
      if ($steps.Contains('Test')) {
        $counters = ([xml](Get-Content -LiteralPath $trx -Raw)).TestRun.ResultSummary.Counters
        $tests = [ordered]@{ total = [int]$counters.total; passed = [int]$counters.passed; failed = [int]$counters.failed; notExecuted = [int]$counters.notExecuted }
        if ($tests.total -le 0 -or $tests.failed -ne 0) { throw "Unit tests did not pass: $($tests | ConvertTo-Json -Compress)" }
      }

      # Freeze the unsigned payload: the listed application files plus every templates\*.sql.
      $bin = Join-Path $buildRoot "bin\$(Split-Path -Leaf (Split-Path -Parent $product.ProjectPath))\$($product.BuildOutputFolder)"
      $unsignedRoot = Join-Path $prepareRoot 'Unsigned'
      $members = [Collections.Generic.SortedDictionary[string, string]]::new([StringComparer]::Ordinal)
      foreach ($file in $product.AppFiles) { $members.Add("app/$file", (Join-Path $bin $file)) }
      $templates = Join-Path $bin 'templates'
      if (Test-Path -LiteralPath $templates -PathType Container) {
        foreach ($sql in (Get-ChildItem -LiteralPath $templates -Filter '*.sql' -File)) { $members.Add("templates/$($sql.Name)", $sql.FullName) }
      }
      $terms = Get-BoltOnReleaseCaptureTerms -ProductId $ProductId -ReleaseVersion $ReleaseVersion
      if ($null -ne $terms) {
        $termsSource = Join-Path $bin $terms.termsPackagePath
        if ((Get-FileHash -LiteralPath $termsSource -Algorithm SHA256).Hash -cne $terms.termsSha256) {
          throw 'AIProxy capture terms failed the pinned hash check at Prepare.'
        }
        $members.Add($terms.termsPackagePath, $termsSource)
      }
      $inventory = @(foreach ($path in $members.Keys) {
          if (-not (Test-Path -LiteralPath $members[$path] -PathType Leaf)) { throw "Payload file '$path' is missing from the build output." }
          $target = Join-Path $unsignedRoot $path
          [IO.Directory]::CreateDirectory((Split-Path -Parent $target)) | Out-Null
          Copy-Item -LiteralPath $members[$path] -Destination $target
          $class = if ($product.SignedFiles -ccontains $path) { 'OwnedToSign' } elseif ($product.RetainedSignedFiles -ccontains $path) { 'RetainedSigned' } else { 'Payload' }
          [ordered]@{ path = $path; bytes = (Get-Item -LiteralPath $target).Length; sha256 = (Get-FileHash -LiteralPath $target -Algorithm SHA256).Hash; class = $class }
        })
      Assert-MarkedInventory $inventory
      Assert-BoltOnReleaseLibraryName -Root $unsignedRoot -Paths @($inventory.path)
      foreach ($owned in $product.SignedFiles) {
        if ([string](Get-AuthenticodeSignature -LiteralPath (Join-Path $unsignedRoot $owned)).Status -cne 'NotSigned') { throw "Owned file '$owned' is already signed in the build output." }
      }
      # Retained files are Foundation libraries, whoever owns the product; $signer may be Consulting's.
      $foundationSigner = Get-ApplicationReleaseOwnerSigner -Owner Foundation
      foreach ($retained in $product.RetainedSignedFiles) {
        $null = Test-BoltOnReleaseRetainedFile -Path (Join-Path $unsignedRoot $retained) -Signer $foundationSigner -TimestampSignerSha256 $timestampPolicy.ResponderSha256
      }
      $facts = Get-BoltOnReleasePeFacts -Path (Join-Path $unsignedRoot $product.EntryFile)
      if ($facts.HasCertificateDirectory -or $facts.Metadata['AceOutpost.BoltOnReleaseVersion'] -cne $ReleaseVersion -or
          $facts.Metadata['AceOutpost.BoltOnCatalogProductId'] -cne $product.CatalogProductId -or
          [string]$facts.InformationalVersion -notmatch ('\A' + [regex]::Escape($ReleaseVersion) + '\.[0-9]+\+' + $commit.Substring(0, 10) + '\z')) {
        throw "Entry assembly facts differ from release $ReleaseVersion at $commit : $($facts | ConvertTo-Json -Depth 4 -Compress)"
      }
      foreach ($row in @($inventory | Where-Object { $_.path.StartsWith('templates/') })) {
        $resource = $product.EmbeddedSqlResourcePrefix + [IO.Path]::GetFileName($row.path)
        if (-not $facts.EmbeddedSql.Contains($resource) -or $facts.EmbeddedSql[$resource] -cne $row.sha256) { throw "Template '$($row.path)' differs from the migration embedded in the entry assembly." }
      }
      # A product with a committed boltOn section: freeze it into the request, checked against the row and payload.
      $section = $null; $sectionSource = $null
      $uploadStreams = @(Get-BoltOnReleaseUploadStreams -Product $product)
      if (-not [string]::IsNullOrEmpty($product.SectionPath)) {
        $sectionFile = Join-Path $sourceFull $product.SectionPath
        if (-not (Test-Path -LiteralPath $sectionFile -PathType Leaf)) { throw "The committed boltOn section '$sectionFile' is missing." }
        $hashes = [ordered]@{}; foreach ($row in $inventory) { $hashes[$row.path] = $row.sha256 }
        $section = Resolve-BoltOnReleaseSection -Section (Get-Content -LiteralPath $sectionFile -Raw | ConvertFrom-Json -AsHashtable -DateKind String) -Product $product -PayloadHashes $hashes
        Assert-Coordinator020Inventory $section $inventory
        $sectionSource = [ordered]@{ path = $product.SectionPath; sha256 = (Get-FileHash -LiteralPath $sectionFile -Algorithm SHA256).Hash; commit = $commit }
      }
      $request = [ordered]@{
        documentType = 'BoltOnReleaseApprovalRequest'; schemaVersion = 1
        productId = $ProductId; releaseVersion = $ReleaseVersion; ceilingTier = $CeilingTier; versionJsonTier = $versionTier
        sourceRepository = $product.Repository; sourceCommit = $commit; sourceTag = $SourceTag; branch = $Branch
        informationalVersion = $facts.InformationalVersion; entryMvid = $facts.Mvid
        signer = [ordered]@{ owner = $product.Owner; thumbprint = $signer.Thumbprint; leafSha256 = $signer.LeafSha256; identity = "$env:USERDOMAIN\$env:USERNAME" }
        filesToSign = @($product.SignedFiles); retainedSignedFiles = @($product.RetainedSignedFiles)
        inventory = $inventory; tests = $tests; build = $phases; section = $section; sectionSource = $sectionSource; uploadStreams = [string[]]$uploadStreams
        buildMaster = [ordered]@{ application = $ApplicationName; buildId = $BuildMasterBuildId; buildNumber = $BuildNumber; executionId = $ExecutionId }
        approval = 'Bill approves the Experimental stage of this build in BuildMaster. That approval covers signing these files and promotion up to ceilingTier. No AI chat may call Approve-BuildMasterStage or Start-BuildMasterDeployment -Force on this pipeline.'
        preparedUtc = [DateTimeOffset]::UtcNow.ToString('o')
      }
      $requestFact = Write-BoltOnReleaseJsonOnce -Path $requestPath -Object $request
      $lines = @(
        "# Approval request: $ProductId $ReleaseVersion", '',
        "- BuildMaster: application $ApplicationName, build $BuildNumber (id $BuildMasterBuildId)",
        "- Source: $($product.Repository) commit $commit, tag $SourceTag", "- Build version: $($facts.InformationalVersion)",
        "- Highest tier this approval covers: **$CeilingTier** (version.json tier: $versionTier)", "- Signer: $($product.Owner) leaf $($signer.Thumbprint), as $env:USERDOMAIN\$env:USERNAME",
        "- Files to sign: $($product.SignedFiles -join ', ')", "- Payload files: $($inventory.Count)",
        "- Upload streams declared to Core: $(if ($uploadStreams.Count) { $uploadStreams -join ', ' } else { 'none' })",
        "- Tests: $(if ($tests) { "$($tests.passed) passed, $($tests.failed) failed, $($tests.notExecuted) not run, of $($tests.total)" } else { 'none configured' })",
        "- Request file: $($requestFact.path)", "- Request SHA-256: $($requestFact.sha256)", '',
        'To approve: approve the Experimental stage of this build in BuildMaster. Nothing is signed before that.')
      $null = Write-BoltOnReleaseFileOnce -Path (Join-Path $prepareRoot 'Approval-Request.md') -Bytes $utf8.GetBytes(($lines -join "`n") + "`n")
      Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Important -Message "Prepared $ProductId $ReleaseVersion; approval request $($requestFact.path) ($($requestFact.sha256))"
      return [pscustomobject]@{ Succeeded = $true; Stage = $Stage; ProductId = $ProductId; Version = $ReleaseVersion; CeilingTier = $CeilingTier; RequestPath = $requestFact.path; RequestSha256 = $requestFact.sha256; EvidenceRoot = $releaseRoot }
    }

    # Every later stage works from the closed approval request of this build.
    $request = Read-ClosedJson -Path $requestPath
    $requestSha = (Get-FileHash -LiteralPath $requestPath -Algorithm SHA256).Hash
    if ($request.productId -cne $ProductId -or $request.releaseVersion -cne $ReleaseVersion -or [string]$request.buildMaster.buildId -cne $BuildMasterBuildId) {
      throw 'The approval request belongs to a different product, version or build.'
    }
    if ($request.ceilingTier -cne $CeilingTier) { throw "CeilingTier is now '$CeilingTier' but the approval request Bill read says '$($request.ceilingTier)'. The ceiling cannot change after Prepare." }
    if ($request.signer.thumbprint -cne $signer.Thumbprint) { throw 'The signer leaf changed since Prepare.' }
    $frozenStreams = @(if ($null -ne $request.PSObject.Properties['uploadStreams']) { $request.uploadStreams })
    if (($frozenStreams -join "`n") -cne (@(Get-BoltOnReleaseUploadStreams -Product $product) -join "`n")) { throw 'The upload streams changed since Prepare.' }
    $unsignedRoot = Join-Path $prepareRoot 'Unsigned'
    foreach ($row in $request.inventory) {
      if ((Get-FileHash -LiteralPath (Join-Path $unsignedRoot $row.path) -Algorithm SHA256).Hash -cne $row.sha256) { throw "Frozen unsigned file '$($row.path)' changed since Prepare." }
    }
    Assert-MarkedInventory $request.inventory
    Assert-BoltOnReleaseLibraryName -Root $unsignedRoot -Paths @($request.inventory.path)
    if ($isCoordinator02x) {
      $section = $request.section | ConvertTo-Json -Depth 14 | ConvertFrom-Json -AsHashtable -DateKind String
      Assert-Coordinator020Inventory $section $request.inventory
    }

    if ($Stage -ceq 'Experimental') {
      if (Test-Path -LiteralPath $signRoot) { throw "'$signRoot' already exists. A build signs once; a failed attempt is corrected with a new build and the next patch version." }
      # Preflight, before any key use.
      $tool = Get-Item -LiteralPath $SignToolPath
      $toolVersion = $tool.VersionInfo.ProductVersion
      $toolPins = Get-BoltOnReleaseSignToolPins
      if ($tool.Name -cne 'signtool.exe' -or -not $toolPins.ContainsKey($toolVersion) -or (Get-FileHash -LiteralPath $tool.FullName -Algorithm SHA256).Hash -cne $toolPins[$toolVersion]) {
        throw "SignTool '$SignToolPath' (version '$toolVersion') is not an approved signtool.exe."
      }
      $null = Test-ApplicationReleaseSignerChain -Thumbprint $signer.Thumbprint -IssuingCaSha256 $signer.IssuingCaSha256 -RootSha256 $signer.RootSha256
      $clock = Get-BoltOnReleaseClockOffset -Server $timestampPolicy.ReferenceTimeServer
      if ([math]::Abs($clock.OffsetSeconds) -gt $timestampPolicy.MaximumClockOffsetSeconds) {
        throw "This host's clock is $($clock.OffsetSeconds) s from $($clock.Server); the limit is $($timestampPolicy.MaximumClockOffsetSeconds) s. Nothing was signed."
      }
      $signedRoot = Join-Path $signRoot 'Signed'
      $plan = @(foreach ($owned in $request.filesToSign) {
          [ordered]@{ path = $owned; tool = $tool.FullName; arguments = @(Get-BoltOnReleaseSignToolArguments -Thumbprint $signer.Thumbprint -Path (Join-Path $signedRoot $owned)) }
        })

      if ($isDryRun) {
        $null = Write-BoltOnReleaseJsonOnce -Path (Join-Path $signRoot 'Sign-Plan.json') -Object ([ordered]@{
            documentType = 'BoltOnReleaseDryRunSignPlan'; signed = $false; productId = $ProductId; releaseVersion = $ReleaseVersion; ceilingTier = $CeilingTier
            requestSha256 = $requestSha; signerThumbprint = $signer.Thumbprint; identity = "$env:USERDOMAIN\$env:USERNAME"
            signTool = [ordered]@{ path = $tool.FullName; version = $toolVersion }; clock = $clock; wouldRun = $plan
            wouldUploadTo = (Get-BoltOnReleaseFeed -Tier 'Experimental'); observedUtc = [DateTimeOffset]::UtcNow.ToString('o')
          })
        $dryPackage = New-ReleasePackage -PayloadRoot $unsignedRoot -OutRoot $signRoot -Request $request -Signed $false
        Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Important -Message "DRY RUN: nothing signed, uploaded or promoted. Sign plan and not-for-release package under '$signRoot'."
        return [pscustomobject]@{ Succeeded = $true; Stage = $Stage; DryRun = $true; Signed = $false; ProductId = $ProductId; Version = $ReleaseVersion; SignPlanPath = (Join-Path $signRoot 'Sign-Plan.json'); NotForReleaseArchive = $dryPackage.ArchivePath; EvidenceRoot = $releaseRoot }
      }

      # Sign: copy the frozen payload, then exactly one SignTool attempt per allowlisted file.
      [IO.Directory]::CreateDirectory($signedRoot) | Out-Null
      Copy-Item -Path (Join-Path $unsignedRoot '*') -Destination $signedRoot -Recurse
      $signedFiles = [Collections.Generic.List[object]]::new()
      $failure = $null
      foreach ($item in $plan) {
        $target = Join-Path $signedRoot $item.path
        Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Important -Message "Signing '$($item.path)' with $($signer.Thumbprint) as $env:USERDOMAIN\$env:USERNAME (single attempt)."
        $run = Invoke-BoltOnReleaseProcess -FilePath $tool.FullName -ArgumentList $item.arguments -WorkingDirectory $signedRoot
        $signedFiles.Add([ordered]@{
            path = $item.path; signStartUtc = $run.StartUtc.ToString('o'); signEndUtc = $run.EndUtc.ToString('o'); exit = $run.ExitCode
            unsignedSha256 = [string](@($request.inventory | Where-Object { $_.path -ceq $item.path })[0].sha256)
            signedSha256 = (Get-FileHash -LiteralPath $target -Algorithm SHA256).Hash; toolOutput = @(($run.StdOut + $run.StdErr) -split "`r?`n")
          })
        if ($run.ExitCode -ne 0) { $failure = "SignTool exited $($run.ExitCode) for '$($item.path)'."; break }
      }
      $signaturesPath = Join-Path $signRoot 'signatures.json'
      $null = Write-BoltOnReleaseJsonOnce -Path $signaturesPath -Object ([ordered]@{
          documentType = 'BoltOnReleaseSignatures'; schemaVersion = 1; status = ($failure ? 'Failed' : 'SignedPendingIndependentVerification')
          productId = $ProductId; releaseVersion = $ReleaseVersion; ceilingTier = $CeilingTier; requestSha256 = $requestSha
          signerThumbprint = $signer.Thumbprint; signerLeafSha256 = $signer.LeafSha256; signedBy = "$env:USERDOMAIN\$env:USERNAME"
          timestampAuthority = $timestampPolicy.Uri.OriginalString; signTool = [ordered]@{ path = $tool.FullName; version = $toolVersion; sha256 = $toolPins[$toolVersion] }
          clock = $clock; attemptsPerFile = 1; files = $signedFiles.ToArray()
          buildMaster = [ordered]@{ application = $ApplicationName; buildId = $BuildMasterBuildId; buildNumber = $BuildNumber; executionId = $ExecutionId; gate = 'Manual approval of the Experimental stage in BuildMaster' }
          error = $failure; closedUtc = [DateTimeOffset]::UtcNow.ToString('o')
        })
      if ($failure) { throw "$failure Output is quarantined at '$signRoot'; correct forward with a new build and the next patch version." }

      # Independent verification: a separate process and a separate script that read only closed files.
      $verificationPath = Join-Path $signRoot 'Verification.json'
      $verify = Invoke-BoltOnReleaseProcess -FilePath ([Environment]::ProcessPath) -ArgumentList @(
        '-NoLogo', '-NonInteractive', '-File', (Join-Path $plans 'Invoke-BoltOnReleaseVerification.ps1'),
        '-RequestPath', $requestPath, '-SignaturesPath', $signaturesPath, '-UnsignedRoot', $unsignedRoot, '-SignedRoot', $signedRoot, '-OutputPath', $verificationPath)
      Set-Content -LiteralPath (Join-Path $signRoot 'Verification.log') -Value ($verify.StdOut + $verify.StdErr)
      $verification = (Test-Path -LiteralPath $verificationPath) ? (Read-ClosedJson -Path $verificationPath) : $null
      if ($verify.ExitCode -ne 0 -or $null -eq $verification -or $verification.status -cne 'Verified') {
        throw "Independent verification failed (exit $($verify.ExitCode)). Signed output is quarantined at '$signRoot'; nothing was packed or uploaded."
      }

      $package = New-ReleasePackage -PayloadRoot $signedRoot -OutRoot $signRoot -Request $request -Signed $true
      $feed = Get-BoltOnReleaseFeed -Tier 'Experimental'
      $scratch = Join-Path $signRoot 'Scratch\Feed'
      $present = Test-FeedHasPackage -Feed $feed -Sha256 $package.ArchiveSha256 -Scratch (Join-Path $scratch 'before.upack')
      if (-not $present) {
        $uploadUrl = "$($ProGetUrl.TrimEnd('/'))/upack/$feed/upload"
        try {
          Invoke-FeedCall -What $uploadUrl -Call { param($k) Invoke-RestMethod -Uri $uploadUrl -Method Post -InFile $package.ArchivePath -ContentType 'application/zip' -Headers @{ 'X-ApiKey' = $k } -MaximumRedirection 0 -TimeoutSec 180 -ErrorAction Stop | Out-Null }
        } catch { throw "Upload to '$feed' failed ($($_.Exception.GetType().Name)); read the feed back before any retry." }
        if (-not (Test-FeedHasPackage -Feed $feed -Sha256 $package.ArchiveSha256 -Scratch (Join-Path $scratch 'after.upack'))) { throw "Feed '$feed' does not hold the package after upload." }
      }
      $null = Write-BoltOnReleaseJsonOnce -Path (Join-Path $releaseRoot 'Experimental.json') -Object ([ordered]@{
          success = $true; stage = 'Experimental'; feed = $feed; feedState = ($present ? 'AlreadyPresentSameBytes' : 'Uploaded'); productId = $ProductId; releaseVersion = $ReleaseVersion
          archiveSha256 = $package.ArchiveSha256; archivePath = $package.ArchivePath; manifestPaths = $package.ManifestPaths; requestSha256 = $requestSha; ceilingTier = $CeilingTier
          buildId = $BuildMasterBuildId; executionId = $ExecutionId; completedUtc = [DateTimeOffset]::UtcNow.ToString('o')
        })
      Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Important -Message "Signed, verified, packed and placed $ProductId $ReleaseVersion ($($package.ArchiveSha256)) on $feed; ceiling $CeilingTier."
      return [pscustomobject]@{ Succeeded = $true; Stage = $Stage; DryRun = $false; Signed = $true; ProductId = $ProductId; Version = $ReleaseVersion; ArchivePath = $package.ArchivePath; ArchiveSha256 = $package.ArchiveSha256; Feed = $feed; CeilingTier = $CeilingTier; EvidenceRoot = $releaseRoot }
    }

    # Promotion: the same bytes, one hop, never above the ceiling (asserted in BEGIN).
    $tiers = @(Get-BoltOnReleaseTiers)
    $position = [Array]::IndexOf($tiers, $Stage)
    $previous = $tiers[$position - 1]
    $sourceFeed = Get-BoltOnReleaseFeed -Tier $previous
    $feed = Get-BoltOnReleaseFeed -Tier $Stage
    if ($isDryRun) {
      Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Important -Message "DRY RUN: would promote $ProductId $ReleaseVersion from $sourceFeed to $feed. Nothing promoted."
      return [pscustomobject]@{ Succeeded = $true; Stage = $Stage; DryRun = $true; ProductId = $ProductId; Version = $ReleaseVersion; WouldPromoteFrom = $sourceFeed; WouldPromoteTo = $feed; EvidenceRoot = $releaseRoot }
    }
    $previousMarker = Read-ClosedJson -Path (Join-Path $releaseRoot "$previous.json")
    $archiveSha = [string]$previousMarker.archiveSha256
    $markerPath = Join-Path $releaseRoot "$Stage.json"
    if (Test-Path -LiteralPath $markerPath) { throw "Stage '$Stage' already completed for this build." }
    $scratch = Join-Path $releaseRoot "Scratch\$Stage"
    if (-not (Test-FeedHasPackage -Feed $sourceFeed -Sha256 $archiveSha -Scratch (Join-Path $scratch 'source.upack'))) { throw "Feed '$sourceFeed' does not hold $ProductId $ReleaseVersion; promote hop by hop." }
    $present = Test-FeedHasPackage -Feed $feed -Sha256 $archiveSha -Scratch (Join-Path $scratch 'before.upack')
    if (-not $present) {
      $promoteUrl = "$($ProGetUrl.TrimEnd('/'))/api/promotions/promote"
      $body = @{ name = $ProductId; version = $ReleaseVersion; fromFeed = $sourceFeed; toFeed = $feed; comments = "$ProductId $ReleaseVersion; BuildMaster build $BuildMasterBuildId; ceiling $CeilingTier" }
      try {
        Invoke-FeedCall -What $promoteUrl -Call { param($k) Invoke-RestMethod -Uri $promoteUrl -Method Post -Body $body -ContentType 'application/x-www-form-urlencoded' -Headers @{ 'X-ApiKey' = $k } -MaximumRedirection 0 -TimeoutSec 60 -ErrorAction Stop | Out-Null }
      } catch { throw "Promotion to '$feed' failed ($($_.Exception.GetType().Name)); read the feed back before any retry." }
      if (-not (Test-FeedHasPackage -Feed $feed -Sha256 $archiveSha -Scratch (Join-Path $scratch 'after.upack'))) { throw "Feed '$feed' does not hold the package after promotion." }
    }
    $null = Write-BoltOnReleaseJsonOnce -Path $markerPath -Object ([ordered]@{
        success = $true; stage = $Stage; feed = $feed; fromFeed = $sourceFeed; feedState = ($present ? 'AlreadyPresentSameBytes' : 'Promoted'); productId = $ProductId; releaseVersion = $ReleaseVersion
        archiveSha256 = $archiveSha; requestSha256 = $requestSha; ceilingTier = $CeilingTier; buildId = $BuildMasterBuildId; executionId = $ExecutionId; completedUtc = [DateTimeOffset]::UtcNow.ToString('o')
      })
    Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Important -Message "Promoted $ProductId $ReleaseVersion from $sourceFeed to $feed; ceiling $CeilingTier."
    return [pscustomobject]@{ Succeeded = $true; Stage = $Stage; DryRun = $false; ProductId = $ProductId; Version = $ReleaseVersion; Feed = $feed; ArchiveSha256 = $archiveSha; CeilingTier = $CeilingTier; EvidenceRoot = $releaseRoot }
  }

  END { Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Verbose -Message "Leaving $fn" }
}

if ($MyInvocation.InvocationName -ne '.' -and $MyInvocation.InvocationName -ne '&') {
  $ErrorActionPreference = 'Stop'
  $ConfirmPreference = 'None'
  Import-Module PSFramework -ErrorAction Stop
  try {
    if ([string]::IsNullOrWhiteSpace($BuildToolingModulePath)) { throw 'BuildToolingModulePath is required.' }
    # Same bootstrap as the other stage runners: make $global:settings available so Get-SecretATAP can resolve the vault.
    $bootstrapRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $BuildToolingModulePath))
    . (Join-Path -Path $PSScriptRoot -ChildPath 'BuildMasterRunContext.Common.ps1')
    Initialize-LocalHostSettings -SourcePath $bootstrapRoot
    $bound = @{}
    foreach ($name in $PSBoundParameters.Keys) { $bound[$name] = $PSBoundParameters[$name] }
    if (-not $bound.ContainsKey('CeilingTier')) { $bound['CeilingTier'] = '' }
    $result = Invoke-BoltOnReleaseBuildMasterStage @bound -Confirm:$false
    $result | ConvertTo-Json -Depth 6
    exit 0
  } catch {
    [Console]::Error.WriteLine($_.Exception.Message)
    [Console]::Error.WriteLine($_.ScriptStackTrace)
    exit 1
  }
}
