#Requires -Version 7.5
BeforeAll {
  $plans = Split-Path $PSScriptRoot
  . "$plans/ApplicationReleaseAuthenticodeSigning.ps1"
  . "$plans/DeveloperInstallerVerification.ps1"
  . "$plans/Invoke-DeveloperInstallerBuildMasterStage.ps1"
  $policy = Get-DeveloperInstallerSigningContract -ReleaseVersion '0.1.8'
}

Describe 'Developer Installer release contract' {
  It 'targets the dedicated Experimental build, with no publication, activation or profile suppression' {
    $pipeline = Get-Content -LiteralPath "$plans/DeveloperInstaller-1Stage.pipeline.json" -Raw | ConvertFrom-Json
    $pipeline.Stages.Count | Should -Be 1
    $pipeline.Stages[0].Targets[0].ScriptId | Should -BeExactly 'global::DeveloperInstaller-1Stage.otter'
    $pipeline.Stages[0].Targets[0].EnvironmentName | Should -BeExactly 'Experimental'
    $pipeline.Stages[0].AllowMultipleActiveBuilds | Should -BeFalse
    $plan = Get-Content -LiteralPath "$plans/DeveloperInstaller-1Stage.otter" -Raw
    $plan | Should -Match 'Invoke-DeveloperInstallerBuildMasterStage\.ps1'
    $plan | Should -Match '\$BuildMasterId\(build\)'
    $plan | Should -Not -Match 'NoProfile|ProGet|Decrypt|BoltOn|Install-Service'
    foreach ($parameter in 'SourcePath','SourceCommit','ReleaseVersion','OutputRoot','SignToolPath','CoordinatorFoundationFixture','Core0131BundleFixture') {
      $plan.Contains('-' + $parameter + ' "$' + $parameter + '"') | Should -BeTrue
    }
  }

  It 'binds the product to the current Consulting leaf and the dedicated 0.1.8 entry point' {
    $policy.ProductId | Should -BeExactly 'AceOutpost.Installer'
    $policy.PublishEntryPoint | Should -BeExactly 'Deployment/InstallerRelease/New-DeveloperInstallerPackage.ps1'
    $policy.BundleEntryPoint | Should -BeExactly $policy.PublishEntryPoint
    Assert-DeveloperInstallerSignedSet -Names $policy.SignedFileNames
    Get-ApplicationReleaseProductOwner -ProductId $policy.ProductId | Should -BeExactly 'Consulting'
    Get-ApplicationReleaseAdmittedSignerThumbprint -HostName utat022 -ProductId $policy.ProductId |
      Should -BeExactly (Get-ApplicationReleaseOwnerSigner -Owner Consulting).Thumbprint
    { Get-DeveloperInstallerSigningContract -ReleaseVersion '0.1.7' } | Should -Throw
    { Get-ApplicationReleaseAuthenticodeContract -ProductId $policy.ProductId } | Should -Throw
  }

  It 'rejects aliases, extra files, missing files, case drift and duplicates' {
    $names = $policy.SignedFileNames
    foreach ($invalid in 'sub/AceETW.dll','ACEETW.dll','AceOutpost.Database.dll','ATAP.Retained.dll') {
      { Assert-DeveloperInstallerSignedSet -Names (@($invalid) + $names[1..6]) } | Should -Throw
    }
    { Assert-DeveloperInstallerSignedSet -Names $names[1..6] } | Should -Throw
    { Assert-DeveloperInstallerSignedSet -Names ($names + 'AceOther.dll') } | Should -Throw
  }

  It 'enforces the mapped build root before creating a fresh build folder' {
    Get-DeveloperInstallerBuildRoot -OutputRoot 'D:\ATAPArtifacts\Installer' -BuildMasterBuildId 42 |
      Should -BeExactly 'D:\ATAPArtifacts\Installer\Build-42'
    { Get-DeveloperInstallerBuildRoot -OutputRoot 'D:\ATAPArtifacts\..\Other' -BuildMasterBuildId 42 } | Should -Throw
  }

  It 'does not follow an output junction into a different directory' -Skip:(!$env:TEMP.StartsWith('D:\ATAPArtifacts\', [StringComparison]::OrdinalIgnoreCase)) {
    $target = New-Item -ItemType Directory -Path "$TestDrive/Other"
    $link = New-Item -ItemType Junction -Path "$TestDrive/Linked" -Target $target.FullName
    try {
      { Get-DeveloperInstallerBuildRoot -OutputRoot "$($link.FullName)/Child" -BuildMasterBuildId 42 } |
        Should -Throw '*Linked Developer Installer*'
      "$($target.FullName)/Child" | Should -Not -Exist
    } finally {
      [IO.Directory]::Delete($link.FullName)
    }
  }

  It 'refuses an unapproved retained signer before accepting any Authenticode result' {
    Mock Get-ApplicationReleasePeSignedCms { @{SignerInfos=@(@{Certificate=@{Thumbprint=('0'*40)}})} }
    { Test-DeveloperInstallerRetainedSignatures -PublishRoot $TestDrive -Files @{'ATAP.Example.dll'='test'} } |
      Should -Throw '*not admitted*'
  }
}

Describe 'Developer Installer stage with an isolated publisher and simulated signing' {
  BeforeEach {
    # Only the synthetic publisher writes files. No certificate, build, network or service calls.
    $caseRoot = (New-Item -ItemType Directory -Path "$TestDrive/Case-$((Get-ChildItem -LiteralPath $TestDrive -Directory | Measure-Object).Count)").FullName
    $source = (New-Item -ItemType Directory -Path "$caseRoot/Source").FullName
    $null = New-Item -ItemType Directory -Path "$source/Deployment/InstallerRelease"
    $stub = @'
param($Mode,$SourcePath,$SourceCommit,$ReleaseVersion,$PublishRoot,$OutputRoot)
if ($env:ATAP_COORDINATOR_FOUNDATION_FIXTURE -ne 'foundation' -or $env:ATAP_CORE_0131_BUNDLE_FIXTURE -ne 'core') {
  throw 'Fixture binding failed.'
}
$names = (Get-DeveloperInstallerSigningContract -ReleaseVersion $ReleaseVersion).SignedFileNames
$mutation = Get-Content -LiteralPath "$SourcePath/Mode.txt"
if ($Mode -eq 'Publish') {
  $null = New-Item -ItemType Directory -Path $PublishRoot
  foreach ($name in $names + 'ATAP.Example.dll' + 'file.txt') {
    Set-Content -LiteralPath "$PublishRoot/$name" -Value $name
  }
  if ($mutation -eq 'Extra') { Set-Content -LiteralPath "$PublishRoot/AceExtra.dll" -Value 'extra' }
} elseif ($mutation -eq 'Drift') {
  Set-Content -LiteralPath "$PublishRoot/file.txt" -Value 'drift'
}
$inventory = "$OutputRoot/$Mode.json"
Get-ChildItem -LiteralPath $PublishRoot -File | ForEach-Object {
  [pscustomobject]@{Path=$_.Name;Sha256=(Get-FileHash -LiteralPath $_.FullName).Hash}
} | ConvertTo-Json | Set-Content -LiteralPath $inventory
if ($Mode -eq 'Publish') {
  if ($mutation -eq 'Alias') { $names[0]='alias.dll' }
  if ($mutation -eq 'Manifest') { Set-Content -LiteralPath $inventory -Value '[]' }
  return [pscustomobject]@{SignedFiles=$names;InventoryPath=$inventory}
}
$archivePath = "$OutputRoot/AceOutpost.Installer-$ReleaseVersion.upack"
$zip = [IO.Compression.ZipFile]::Open($archivePath,'Create')
try {
  if ($mutation -eq 'Version') { $ReleaseVersion='0.1.7' }
  $meta = $zip.CreateEntry('upack.json').Open()
  $metadata=@{name='AceOutpost.Installer';version=$ReleaseVersion}
  if ($mutation -eq 'Metadata') { $metadata.group='unexpected' }
  try { $meta.Write([Text.Encoding]::UTF8.GetBytes(($metadata | ConvertTo-Json))) }
  finally { $meta.Dispose() }
  foreach ($file in Get-ChildItem -LiteralPath $PublishRoot -File) {
    if ($mutation -eq 'Missing' -and $file.Name -eq 'file.txt') { continue }
    $inputPath = $file.FullName
    if ($mutation -eq 'Tamper' -and $file.Name -eq 'file.txt') { $inputPath=$inventory }
    $null = [IO.Compression.ZipFileExtensions]::CreateEntryFromFile($zip,$inputPath,"package/app/$($file.Name)")
  }
  if ($mutation -eq 'Duplicate') { $null=$zip.CreateEntry('package/app/file.txt') }
} finally { $zip.Dispose() }
$hash = (Get-FileHash -LiteralPath $archivePath).Hash
if ($mutation -eq 'Digest') { $hash='0'*64 }
[pscustomobject]@{PackagePath=$archivePath;Sha256=$hash;InventoryPath=$inventory}
'@
    Set-Content -LiteralPath "$source/$($policy.PublishEntryPoint)" -Value $stub
    Set-Content -LiteralPath "$source/Mode.txt" -Value 'Happy'
    $options = @{
      BuildMasterBuildId=42; SourcePath=$source; SourceCommit=('a'*40); ReleaseVersion='0.1.8'
      OutputRoot=$caseRoot; SignToolPath='mock'; CoordinatorFoundationFixture='foundation'; Core0131BundleFixture='core'
    }
    Mock Get-DeveloperInstallerBuildRoot { Join-Path $OutputRoot "Build-$BuildMasterBuildId" }
    Mock Assert-DeveloperInstallerSource {}
    Mock Assert-DeveloperInstallerBuildIdentity {}
    Mock Test-ApplicationReleaseSignerAdmitted { $Thumbprint }
    Mock Resolve-ApplicationReleaseSignTool { [pscustomobject]@{ Path='mock' } }
    Mock Get-ApplicationReleasePeSignedCms {
      @{SignerInfos=@(@{Certificate=@{Thumbprint='3B5E16C0498E1F5A92F95B9AA17FD6A40E9C406E'}})}
    }
    Mock Assert-ApplicationReleaseSignedFile {
      [pscustomobject]@{Sha256=(Get-FileHash -LiteralPath $Path).Hash; SignerThumbprint=$ExpectedSignerThumbprint}
    }
    Mock Invoke-ApplicationReleaseSignTool {
      Assert-DeveloperInstallerSignedSet -Names @($FilePath | ForEach-Object { [IO.Path]::GetFileName($_) })
      foreach ($path in $FilePath) { Add-Content -LiteralPath $path -Value 'simulated' }
      [pscustomobject]@{ SignedCount=$FilePath.Count }
    }
  }

  It 'verifies the exact archive and leaves a receipt, with no repeat signing' {
    $before = $env:ATAP_COORDINATOR_FOUNDATION_FIXTURE
    $result = Invoke-DeveloperInstallerBuildMasterStage @options
    $result.Result | Should -BeExactly 'Verified'
    $result.Signed.Count | Should -Be 7
    $result.Retained.Count | Should -Be 1
    $result.Retained[0].Admission | Should -BeExactly 'Historical'
    $result.Published | Should -BeFalse
    "$caseRoot/Build-42/Installer-Verification.json" | Should -Exist
    $env:ATAP_COORDINATOR_FOUNDATION_FIXTURE | Should -BeExactly $before
    { Invoke-DeveloperInstallerBuildMasterStage @options } | Should -Throw '*already exists*'
    Should -Invoke Invoke-ApplicationReleaseSignTool -Exactly -Times 1
  }

  It 'does not touch signing, fixtures or output during preview' {
    Invoke-DeveloperInstallerBuildMasterStage @options -WhatIf
    "$caseRoot/Build-42" | Should -Not -Exist
    Should -Invoke Test-ApplicationReleaseSignerAdmitted -Exactly -Times 0
    Should -Invoke Invoke-ApplicationReleaseSignTool -Exactly -Times 0
  }

  It 'rejects an identity mismatch before signing or creating output' {
    Mock Assert-DeveloperInstallerBuildIdentity { throw 'Wrong service identity' }
    { Invoke-DeveloperInstallerBuildMasterStage @options } | Should -Throw '*identity*'
    "$caseRoot/Build-42" | Should -Not -Exist
    Should -Invoke Invoke-ApplicationReleaseSignTool -Exactly -Times 0
  }

  It 'rejects <Mutation> before signing' -ForEach @(
    @{Mutation='Extra';ErrorText='*seven top-level*'}
    @{Mutation='Alias';ErrorText='*seven top-level*'}
    @{Mutation='Manifest';ErrorText='*Incomplete*inventory*'}
  ) {
    Set-Content -LiteralPath "$source/Mode.txt" -Value $Mutation
    { Invoke-DeveloperInstallerBuildMasterStage @options } | Should -Throw $ErrorText
    Should -Invoke Invoke-ApplicationReleaseSignTool -Exactly -Times 0
  }

  It 'rejects an invalid retained signature before signing and preserves the published tree' {
    Mock Assert-ApplicationReleaseSignedFile { throw 'Invalid retained signature' }
    { Invoke-DeveloperInstallerBuildMasterStage @options } | Should -Throw '*Invalid retained signature*'
    "$caseRoot/Build-42/Publish" | Should -Exist
    "$caseRoot/Build-42/Installer-Verification.json" | Should -Not -Exist
    Should -Invoke Invoke-ApplicationReleaseSignTool -Exactly -Times 0
  }

  It 'rejects partial signing and preserves the failed tree' {
    Mock Invoke-ApplicationReleaseSignTool { [pscustomobject]@{SignedCount=6} }
    { Invoke-DeveloperInstallerBuildMasterStage @options } | Should -Throw '*Incomplete*signing*'
    "$caseRoot/Build-42/Publish" | Should -Exist
    "$caseRoot/Build-42/Installer-Verification.json" | Should -Not -Exist
  }

  It 'detects <Mutation> during packaging and issues no receipt' -ForEach @(
    @{Mutation='Drift';ErrorText='*Unexpected change*'}
    @{Mutation='Tamper';ErrorText='*Payload bytes*'}
    @{Mutation='Version';ErrorText='*identity mismatch*'}
    @{Mutation='Metadata';ErrorText='*identity mismatch*'}
    @{Mutation='Missing';ErrorText='*Incomplete*package*'}
    @{Mutation='Duplicate';ErrorText='*duplicate package entry*'}
    @{Mutation='Digest';ErrorText='*hash or extension*'}
  ) {
    $before = $env:ATAP_CORE_0131_BUNDLE_FIXTURE
    Set-Content -LiteralPath "$source/Mode.txt" -Value $Mutation
    { Invoke-DeveloperInstallerBuildMasterStage @options } | Should -Throw $ErrorText
    "$caseRoot/Build-42/Installer-Verification.json" | Should -Not -Exist
    $env:ATAP_CORE_0131_BUNDLE_FIXTURE | Should -BeExactly $before
  }
}
