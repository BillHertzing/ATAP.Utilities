#Requires -Version 7.5
BeforeAll {
  $plans = Split-Path $PSScriptRoot
  . "$plans/ApplicationReleaseAuthenticodeSigning.ps1"
  . "$plans/DeveloperInstallerVerification.ps1"
  . "$plans/Invoke-DeveloperInstallerBuildMasterStage.ps1"
  $policy = Get-DeveloperInstallerSigningContract -ReleaseVersion '0.1.24'
}

Describe 'Developer Installer release contract' {
  It 'targets the dedicated Experimental build, with no publication, activation or profile suppression' {
    $pipeline = Get-Content -LiteralPath "$plans/DeveloperInstaller-2Stage.pipeline.json" -Raw | ConvertFrom-Json
    ($pipeline.Stages.Name -join ',') | Should -BeExactly 'Prepare,Sign'
    foreach ($stage in $pipeline.Stages) {
      $stage.Targets[0].ScriptId | Should -BeExactly 'global::DeveloperInstaller-2Stage.otter'
      $stage.Targets[0].EnvironmentName | Should -BeExactly 'Experimental'
      $stage.AllowMultipleActiveBuilds | Should -BeFalse
      $stage.AutoPromote | Should -BeFalse
    }
    $plan = Get-Content -LiteralPath "$plans/DeveloperInstaller-2Stage.otter" -Raw
    $plan.Contains('-Stage "$PipelineStageName"') | Should -BeTrue
    $plan | Should -Match 'Invoke-DeveloperInstallerBuildMasterStage\.ps1'
    $plan | Should -Match '\$BuildMasterId\(build\)'
    $plan | Should -Not -Match 'NoProfile|ProGet|Decrypt|BoltOn|Install-Service'
    foreach ($parameter in 'SourcePath','SourceCommit','ReleaseVersion','OutputRoot','SignToolPath','CoordinatorFoundationFixture','Core0131BundleFixture') {
      $plan.Contains('-' + $parameter + ' "$' + $parameter + '"') | Should -BeTrue
    }
  }

  It 'admits release version 0.1.24 exactly' {
    (Get-DeveloperInstallerSigningContract -ReleaseVersion '0.1.24').ReleaseVersion | Should -BeExactly '0.1.24'
  }

  It 'refuses release version <Value> (<Name>)' -ForEach @(
    @{ Name = 'the published 0.1.23'; Value = '0.1.23' }
    @{ Name = 'the unreleased 0.1.22'; Value = '0.1.22' }
    @{ Name = 'the unreleased 0.1.21'; Value = '0.1.21' }
    @{ Name = 'the published 0.1.20'; Value = '0.1.20' }
    @{ Name = 'the published 0.1.19'; Value = '0.1.19' }
    @{ Name = 'the published 0.1.18'; Value = '0.1.18' }
    @{ Name = 'the published 0.1.17'; Value = '0.1.17' }
    @{ Name = 'the published 0.1.16'; Value = '0.1.16' }
    @{ Name = 'the published 0.1.15'; Value = '0.1.15' }
    @{ Name = 'the published 0.1.14'; Value = '0.1.14' }
    @{ Name = 'the published 0.1.13'; Value = '0.1.13' }
    @{ Name = 'the published 0.1.12'; Value = '0.1.12' }
    @{ Name = 'the published 0.1.11'; Value = '0.1.11' }
    @{ Name = 'the published 0.1.10'; Value = '0.1.10' }
    @{ Name = 'the published 0.1.9'; Value = '0.1.9' }
    @{ Name = 'the published 0.1.8'; Value = '0.1.8' }
    @{ Name = 'an earlier version'; Value = '0.1.7' }
    @{ Name = 'the next patch'; Value = '0.1.25' }
    @{ Name = 'a longer patch'; Value = '0.1.240' }
    @{ Name = 'a leading zero in the major'; Value = '00.1.24' }
    @{ Name = 'a leading zero in the minor'; Value = '0.01.24' }
    @{ Name = 'a minor bump'; Value = '0.2.19' }
    @{ Name = 'a fourth component'; Value = '0.1.24.0' }
    @{ Name = 'a prerelease suffix'; Value = '0.1.24-preview.1' }
    @{ Name = 'build metadata'; Value = '0.1.24+abc' }
    @{ Name = 'a leading v'; Value = 'v0.1.24' }
    @{ Name = 'leading text'; Value = 'x0.1.24' }
    @{ Name = 'trailing text'; Value = '0.1.24x' }
    @{ Name = 'a leading space'; Value = ' 0.1.24' }
    @{ Name = 'a trailing space'; Value = '0.1.24 ' }
    @{ Name = 'a trailing newline'; Value = "0.1.24`n" }
    @{ Name = 'a trailing CRLF'; Value = "0.1.24`r`n" }
    @{ Name = 'other separators'; Value = '0,1,24' }
    @{ Name = 'an empty string'; Value = '' }
  ) {
    { Get-DeveloperInstallerSigningContract -ReleaseVersion $Value } | Should -Throw
  }

  It 'binds the product to the current Consulting leaf and the dedicated 0.1.24 entry point' {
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
  BeforeAll {
    function New-SyntheticFullTests {
      param([string]$Root)
      $null = New-Item -ItemType Directory -Path "$Root/FullTests"
      Set-Content -LiteralPath "$Root/FullTests/Receipt.json" -Value 'synthetic receipt'
      Set-Content -LiteralPath "$Root/FullTests/Installer.trx" -Value 'synthetic trx'
    }
  }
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
Add-Content -LiteralPath "$OutputRoot/Modes.txt" -Value $Mode
if ($Mode -eq 'VerifyTests') {
  if ($mutation -eq 'Refused') { throw 'Unexpected test coverage or skip list.' }
  $proof = [pscustomobject]@{
    Result='Passed'; Passed=1513; Skipped=18; SourceCommit=$SourceCommit; ReleaseVersion=$ReleaseVersion
    ReceiptPath="$OutputRoot/FullTests/Receipt.json"; TrxPath="$OutputRoot/FullTests/Installer.trx"
    InventorySha256=(Get-FileHash -LiteralPath "$OutputRoot/Publish.json").Hash
    TestInventorySha256=(Get-FileHash -LiteralPath "$OutputRoot/Tests.json").Hash
    TrxSha256=(Get-FileHash -LiteralPath "$OutputRoot/FullTests/Installer.trx").Hash
  }
  switch ($mutation) {
    'Failed' { $proof.Result='Failed' }
    'Skipped' { $proof.Skipped=19 }
    'Incomplete' { $proof.Passed=1512 }
    'WrongTrx' { $proof.TrxSha256='wrong' }
    'WrongPath' { $proof.TrxPath="$OutputRoot/Installer.trx" }
    'WrongTests' { $proof.TestInventorySha256='wrong' }
  }
  return $proof
}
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
  $tests = "$OutputRoot/Tests"
  $null = New-Item -ItemType Directory -Path $tests
  $dll = 'AceOutpost.DeveloperInstaller.Verification.Tests.dll'
  Set-Content -LiteralPath "$tests/$dll" -Value 'synthetic tests'
  @(@{Path=$dll;Sha256=(Get-FileHash -LiteralPath "$tests/$dll").Hash}) |
    ConvertTo-Json -AsArray | Set-Content -LiteralPath "$OutputRoot/Tests.json"
  return [pscustomobject]@{SignedFiles=$names;InventoryPath=$inventory;TestRoot=$tests;TestInventoryPath="$OutputRoot/Tests.json"}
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
      BuildMasterBuildId=42; SourcePath=$source; SourceCommit=('a'*40); ReleaseVersion='0.1.24'
      OutputRoot=$caseRoot; SignToolPath='mock'; CoordinatorFoundationFixture='foundation'; Core0131BundleFixture='core'
    }
    Mock Get-DeveloperInstallerBuildRoot { Join-Path $OutputRoot "Build-$BuildMasterBuildId" }
    Mock Assert-DeveloperInstallerSource {}
    Mock Assert-DeveloperInstallerExecutable {}
    $build = "$caseRoot/Build-42"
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
    $prepared = Invoke-DeveloperInstallerBuildMasterStage @options -Stage Prepare
    $prepared.Result | Should -BeExactly 'Prepared'
    $prepared.Published.SignedFiles.Count | Should -Be 7
    "$build/Installer-Prepared.json" | Should -Exist
    Should -Invoke Invoke-ApplicationReleaseSignTool -Exactly -Times 0
    Should -Invoke Resolve-ApplicationReleaseSignTool -Exactly -Times 0
    New-SyntheticFullTests $build
    $result = Invoke-DeveloperInstallerBuildMasterStage @options -Stage Sign
    (Get-Content -LiteralPath "$build/Modes.txt") -join ',' | Should -BeExactly 'Publish,VerifyTests,Package'
    $result.Proof.FullTests.Passed | Should -Be 1513
    Should -Invoke Assert-DeveloperInstallerSource -Exactly -Times 2
    Should -Invoke Assert-DeveloperInstallerExecutable -Exactly -Times 2
    $result.Result | Should -BeExactly 'Verified'
    $result.Signed.Count | Should -Be 7
    $result.Retained.Count | Should -Be 1
    $result.Retained[0].Admission | Should -BeExactly 'Historical'
    $result.Published | Should -BeFalse
    "$caseRoot/Build-42/Installer-Verification.json" | Should -Exist
    $env:ATAP_COORDINATOR_FOUNDATION_FIXTURE | Should -BeExactly $before
    { Invoke-DeveloperInstallerBuildMasterStage @options -Stage Prepare } | Should -Throw '*already exists*'
    { Invoke-DeveloperInstallerBuildMasterStage @options -Stage Sign } | Should -Throw '*already attempted*'
    Should -Invoke Invoke-ApplicationReleaseSignTool -Exactly -Times 1
  }

  It 'does not touch signing, fixtures or output during preview' {
    Invoke-DeveloperInstallerBuildMasterStage @options -Stage Prepare -WhatIf
    "$caseRoot/Build-42" | Should -Not -Exist
    Should -Invoke Test-ApplicationReleaseSignerAdmitted -Exactly -Times 0
    Should -Invoke Invoke-ApplicationReleaseSignTool -Exactly -Times 0
  }

  It 'rejects an identity mismatch before signing or creating output' {
    Mock Assert-DeveloperInstallerBuildIdentity { throw 'Wrong service identity' }
    { Invoke-DeveloperInstallerBuildMasterStage @options -Stage Prepare } | Should -Throw '*identity*'
    "$caseRoot/Build-42" | Should -Not -Exist
    Should -Invoke Invoke-ApplicationReleaseSignTool -Exactly -Times 0
  }

  It 'rejects <Mutation> before signing' -ForEach @(
    @{Mutation='Extra';ErrorText='*seven top-level*'}
    @{Mutation='Alias';ErrorText='*seven top-level*'}
    @{Mutation='Manifest';ErrorText='*Incomplete*inventory*'}
  ) {
    Set-Content -LiteralPath "$source/Mode.txt" -Value $Mutation
    { Invoke-DeveloperInstallerBuildMasterStage @options -Stage Prepare } | Should -Throw $ErrorText
    Should -Invoke Invoke-ApplicationReleaseSignTool -Exactly -Times 0
  }

  It 'cannot sign without a prepared build and the full elevated test evidence' {
    { Invoke-DeveloperInstallerBuildMasterStage @options -Stage Sign } | Should -Throw '*prepared build*'
    $null = Invoke-DeveloperInstallerBuildMasterStage @options -Stage Prepare
    { Invoke-DeveloperInstallerBuildMasterStage @options -Stage Sign } | Should -Throw '*Receipt.json*'
    (Get-Content -LiteralPath "$build/Modes.txt") | Should -BeExactly 'Publish'
    Should -Invoke Invoke-ApplicationReleaseSignTool -Exactly -Times 0
  }

  It 'refuses <Mutation> in the prepared build before any signing' -ForEach @(
    @{Mutation='Payload';ErrorText='*inventory mismatch*'}
    @{Mutation='Tests';ErrorText='*inventory mismatch*'}
    @{Mutation='TestInventory';ErrorText='*TestInventorySha256 mismatch*'}
    @{Mutation='Inventory';ErrorText='*InventorySha256 mismatch*'}
    @{Mutation='Source';ErrorText='*build identity mismatch*'}
    @{Mutation='Build';ErrorText='*build identity mismatch*'}
    @{Mutation='VersionInfo';ErrorText='*executable mismatch*'}
  ) {
    $prepared = Invoke-DeveloperInstallerBuildMasterStage @options -Stage Prepare
    New-SyntheticFullTests $build
    switch ($Mutation) {
      'Payload' { Add-Content -LiteralPath "$build/Publish/file.txt" -Value 'tamper' }
      'Tests' { Add-Content -LiteralPath "$build/Tests/AceOutpost.DeveloperInstaller.Verification.Tests.dll" -Value 'tamper' }
      'TestInventory' { Add-Content -LiteralPath $prepared.Published.TestInventoryPath -Value ' ' }
      'Inventory' { Add-Content -LiteralPath $prepared.Published.InventoryPath -Value ' ' }
      'Source' { $options.SourceCommit='b'*40 }
      'Build' {
        $prepared.BuildMasterBuildId=43
        $prepared | ConvertTo-Json -Depth 5 | Set-Content -LiteralPath "$build/Installer-Prepared.json"
      }
      'VersionInfo' { Mock Assert-DeveloperInstallerExecutable { throw 'executable mismatch' } }
    }
    { Invoke-DeveloperInstallerBuildMasterStage @options -Stage Sign } | Should -Throw $ErrorText
    Should -Invoke Invoke-ApplicationReleaseSignTool -Exactly -Times 0
    "$build/Installer-Signing.json" | Should -Not -Exist
  }

  It 'requires matching elevated evidence for <Mutation> before signer admission' -ForEach @(
    @{Mutation='Refused';ErrorText='*coverage or skip list*'}
    @{Mutation='Failed';ErrorText='*proof mismatch*'}
    @{Mutation='Skipped';ErrorText='*proof mismatch*'}
    @{Mutation='Incomplete';ErrorText='*proof mismatch*'}
    @{Mutation='WrongTrx';ErrorText='*TRX changed*'}
    @{Mutation='WrongPath';ErrorText='*proof mismatch*'}
    @{Mutation='WrongTests';ErrorText='*proof mismatch*'}
  ) {
    Set-Content -LiteralPath "$source/Mode.txt" -Value $Mutation
    $null = Invoke-DeveloperInstallerBuildMasterStage @options -Stage Prepare
    New-SyntheticFullTests $build
    { Invoke-DeveloperInstallerBuildMasterStage @options -Stage Sign } | Should -Throw $ErrorText
    Should -Invoke Test-ApplicationReleaseSignerAdmitted -Exactly -Times 0
    Should -Invoke Invoke-ApplicationReleaseSignTool -Exactly -Times 0
    "$build/Installer-Signing.json" | Should -Not -Exist
  }

  It 'rejects an invalid retained signature before signing and preserves the published tree' {
    Mock Assert-ApplicationReleaseSignedFile { throw 'Invalid retained signature' }
    $null = Invoke-DeveloperInstallerBuildMasterStage @options -Stage Prepare
    New-SyntheticFullTests $build
    { Invoke-DeveloperInstallerBuildMasterStage @options -Stage Sign } | Should -Throw '*Invalid retained signature*'
    "$caseRoot/Build-42/Publish" | Should -Exist
    "$caseRoot/Build-42/Installer-Verification.json" | Should -Not -Exist
    Should -Invoke Invoke-ApplicationReleaseSignTool -Exactly -Times 0
  }

  It 'rejects partial signing and preserves the failed tree' {
    Mock Invoke-ApplicationReleaseSignTool { [pscustomobject]@{SignedCount=6} }
    $null = Invoke-DeveloperInstallerBuildMasterStage @options -Stage Prepare
    New-SyntheticFullTests $build
    { Invoke-DeveloperInstallerBuildMasterStage @options -Stage Sign } | Should -Throw '*Incomplete*signing*'
    { Invoke-DeveloperInstallerBuildMasterStage @options -Stage Sign } | Should -Throw '*already attempted*'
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
    $null = Invoke-DeveloperInstallerBuildMasterStage @options -Stage Prepare
    New-SyntheticFullTests $build
    { Invoke-DeveloperInstallerBuildMasterStage @options -Stage Sign } | Should -Throw $ErrorText
    "$caseRoot/Build-42/Installer-Verification.json" | Should -Not -Exist
    $env:ATAP_CORE_0131_BUNDLE_FIXTURE | Should -BeExactly $before
  }
}
