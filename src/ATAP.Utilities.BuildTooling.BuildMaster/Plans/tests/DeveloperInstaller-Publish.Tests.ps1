#Requires -Version 7.5
# Offline tests for the separate Developer Installer publication route (D18-08A).
# No BuildMaster, ProGet, certificate, git or secret store is reached: every such call is mocked.
BeforeAll {
  Import-Module PSFramework -ErrorAction Stop
  $plans = Split-Path $PSScriptRoot
  . "$plans/ApplicationReleaseAuthenticodeSigning.ps1"
  . "$plans/DeveloperInstallerVerification.ps1"
  . "$plans/Invoke-DeveloperInstallerPublish.ps1"
  # Stand-in so the secret resolver can be mocked; the real one is never loaded here.
  function Get-SecretATAP { param($SecretName, $SecretStoreType) throw 'Get-SecretATAP must be mocked.' }

  $script:Leaf = (Get-ApplicationReleaseOwnerSigner -Owner Consulting).Thumbprint
  $script:Legacy = '3B5E16C0498E1F5A92F95B9AA17FD6A40E9C406E'

  function Get-TestSha256 { param([byte[]]$Bytes) [Convert]::ToHexString([Security.Cryptography.SHA256]::HashData($Bytes)) }

  function New-HttpError {
    param([int]$Status)
    [Microsoft.PowerShell.Commands.HttpResponseException]::new('synthetic', [Net.Http.HttpResponseMessage]::new([Net.HttpStatusCode]$Status))
  }

  function Write-TestPackage {
    param([string]$Path, [Collections.Specialized.OrderedDictionary]$Payload, [Collections.Specialized.OrderedDictionary]$Metadata)
    $zip = [IO.Compression.ZipFile]::Open($Path, 'Create')
    try {
      $stream = $zip.CreateEntry('upack.json').Open()
      try { $stream.Write([Text.Encoding]::UTF8.GetBytes(($Metadata | ConvertTo-Json))) } finally { $stream.Dispose() }
      foreach ($name in $Payload.Keys) {
        $stream = $zip.CreateEntry("package/app/$name").Open()
        try { $stream.Write($Payload[$name]) } finally { $stream.Dispose() }
      }
    } finally { $zip.Dispose() }
  }

  function New-PublishFixture {
    # A signing build folder with a real .upack, signed inventory and hash-chained receipts.
    param([string]$Root, [string]$Mutation = 'None')
    $buildRoot = (New-Item -ItemType Directory -Path (Join-Path $Root 'Source\Build-42') -Force).FullName
    $names = (Get-DeveloperInstallerSigningContract -ReleaseVersion '0.1.13').SignedFileNames
    $payload = [ordered]@{}
    foreach ($name in @($names) + 'ATAP.Example.dll' + 'file.txt' + 'sub/data.json') {
      $payload[$name] = [Text.Encoding]::UTF8.GetBytes("synthetic $name")
    }
    $inventory = @(foreach ($name in $payload.Keys) { [ordered]@{ Path = $name; Sha256 = (Get-TestSha256 $payload[$name]) } })
    if ($Mutation -eq 'DuplicateEntry') { $inventory += $inventory[0] }
    if ($Mutation -eq 'Traversal') { $inventory[-1].Path = '../outside.json' }
    $inventoryPath = Join-Path $buildRoot 'Installer-After.json'
    ConvertTo-Json -InputObject $inventory -Depth 3 | Set-Content -LiteralPath $inventoryPath
    $inventorySha = (Get-FileHash -LiteralPath $inventoryPath).Hash
    if ($Mutation -eq 'Inventory') { Add-Content -LiteralPath $inventoryPath -Value ' ' }

    $packed = [ordered]@{}
    foreach ($name in $payload.Keys) { $packed[$name] = $payload[$name] }
    if ($Mutation -eq 'Extra') { $packed['extra.txt'] = [Text.Encoding]::UTF8.GetBytes('extra') }
    if ($Mutation -eq 'Changed') { $packed['file.txt'] = [Text.Encoding]::UTF8.GetBytes('changed') }
    $metadata = [ordered]@{ name = 'AceOutpost.Installer'; version = '0.1.13' }
    if ($Mutation -eq 'Group') { $metadata.group = 'unexpected' }
    $packagePath = Join-Path $buildRoot 'AceOutpost.Installer-0.1.13.upack'
    Write-TestPackage -Path $packagePath -Payload $packed -Metadata $metadata
    $packageSha = (Get-FileHash -LiteralPath $packagePath).Hash
    if ($Mutation -eq 'Tamper') { [IO.File]::AppendAllText($packagePath, 'x') }

    $preparedPath = Join-Path $buildRoot 'Installer-Prepared.json'
    [ordered]@{ Result = 'Prepared'; BuildMasterBuildId = 42; ProductId = 'AceOutpost.Installer'; ReleaseVersion = '0.1.13'; SourceCommit = ('a' * 40) } |
      ConvertTo-Json | Set-Content -LiteralPath $preparedPath
    $proof = [ordered]@{ BuildMasterBuildId = 42; PreparedSha256 = (Get-FileHash -LiteralPath $preparedPath).Hash; ReceiptSha256 = ('1' * 64); TrxSha256 = ('2' * 64) }
    if ($Mutation -eq 'Prepared') { Add-Content -LiteralPath $preparedPath -Value ' ' }
    $signing = [ordered]@{} + $proof
    if ($Mutation -eq 'Signing') { $signing.ReceiptSha256 = '3' * 64 }
    $signing | ConvertTo-Json | Set-Content -LiteralPath (Join-Path $buildRoot 'Installer-Signing.json')

    $verification = [ordered]@{
      Result = 'Verified'; Utc = '2026-12-17T23:23:18Z'; BuildMasterBuildId = 42; ProductId = 'AceOutpost.Installer'
      ReleaseVersion = '0.1.13'; SourceCommit = ('a' * 40)
      Signed = @(foreach ($name in $names) {
          [ordered]@{ Name = $name; Sha256 = (Get-TestSha256 $payload[$name]); SignerThumbprint = $script:Leaf; TimestampThumbprint = ('5' * 40); TimestampGenTimeUtc = '2026-12-17T23:23:07Z' }
        })
      Retained = @([ordered]@{
          Path = 'ATAP.Example.dll'; Admission = 'Historical'
          Signature = [ordered]@{ Name = 'ATAP.Example.dll'; Sha256 = (Get-TestSha256 $payload['ATAP.Example.dll']); SignerThumbprint = $script:Legacy; TimestampThumbprint = ('5' * 40) }
        })
      Package = [ordered]@{ PackagePath = $packagePath; Sha256 = $packageSha; InventoryPath = $inventoryPath }
      Proof = $proof; InventorySha256 = $inventorySha; PayloadCount = $payload.Count; Published = $false
    }
    switch ($Mutation) {
      'NotVerified' { $verification.Result = 'Failed' }
      'Published' { $verification.Published = $true }
      'Version' { $verification.ReleaseVersion = '0.1.7' }
      'Build' { $verification.BuildMasterBuildId = 43 }
      'Count' { $verification.PayloadCount = $payload.Count + 1 }
      'Location' { $verification.Package.PackagePath = Join-Path $Root 'Elsewhere.upack' }
      'Signer' { $verification.Signed[0].SignerThumbprint = '0' * 40 }
      'SignedHash' { $verification.Signed[1].Sha256 = '0' * 64 }
      'SignedSet' { $verification.Signed = @($verification.Signed[0..5]) }
      'RetainedSigner' { $verification.Retained[0].Signature.SignerThumbprint = '0' * 40 }
      'RetainedSet' { $verification.Retained = @() }
      'DuplicateEntry' { $verification.PayloadCount = $inventory.Count }
    }
    $verification | ConvertTo-Json -Depth 8 | Set-Content -LiteralPath (Join-Path $buildRoot 'Installer-Verification.json')
    if ($Mutation -eq 'Missing') { Remove-Item -LiteralPath (Join-Path $buildRoot 'Installer-Signing.json') }
    [pscustomobject]@{ BuildRoot = $buildRoot; PackagePath = $packagePath; Sha256 = $packageSha }
  }

  function Get-TreeState {
    param([string]$Root)
    @(Get-ChildItem -LiteralPath $Root -Recurse -File | Sort-Object FullName | ForEach-Object { "$($_.FullName)=$((Get-FileHash -LiteralPath $_.FullName).Hash)" }) -join "`n"
  }
}

Describe 'Developer Installer publication contract' {
  It 'is a separate one-stage Experimental pipeline with no gate, auto-promotion or parallel builds' {
    $pipeline = Get-Content -LiteralPath "$plans/DeveloperInstaller-Publish.pipeline.json" -Raw | ConvertFrom-Json
    $pipeline.Name | Should -BeExactly 'DeveloperInstaller-Publish'
    ($pipeline.Stages.Name -join ',') | Should -BeExactly 'Publish'
    $stage = $pipeline.Stages[0]
    $stage.Targets.Count | Should -Be 1
    $stage.Targets[0].ScriptId | Should -BeExactly 'global::DeveloperInstaller-Publish.otter'
    $stage.Targets[0].EnvironmentName | Should -BeExactly 'Experimental'
    $stage.Targets[0].ServerNames | Should -BeExactly @('localhost')
    $stage.AutoPromote | Should -BeFalse
    $stage.AllowMultipleActiveBuilds | Should -BeFalse
  }

  It 'passes only a SecretName, keeps profiles and names no feed in the plan' {
    $plan = Get-Content -LiteralPath "$plans/DeveloperInstaller-Publish.otter" -Raw
    $plan | Should -Match 'Invoke-DeveloperInstallerPublish\.ps1'
    $plan | Should -Match '\$BuildMasterId\(build\)'
    $plan | Should -Match '-NonInteractive -File'
    $plan | Should -Not -Match 'NoProfile|Decrypt|Obscure|X-ApiKey|BoltOn|Install-Service|-Stage|releasebundle-'
    $plan.Contains('-ProGetApiKeySecretName "$ProGetApiKeySecretName"') | Should -BeTrue
    $plan.Contains('-BuildMasterBuildId "$PublishBuildId"') | Should -BeTrue
    $arguments = [regex]::Matches($plan, '(?<= )-([A-Za-z0-9]+) "\$') | ForEach-Object { $_.Groups[1].Value } | Where-Object { $_ -cne 'File' }
    $parameters = (Get-Command Invoke-DeveloperInstallerPublish).Parameters
    foreach ($name in $arguments) { $parameters.ContainsKey($name) | Should -BeTrue -Because "the plan passes -$name" }
    $mandatory = $parameters.Values | Where-Object {
      @($_.Attributes | Where-Object { $_ -is [Management.Automation.ParameterAttribute] -and $_.Mandatory }).Count
    } | ForEach-Object Name
    @($mandatory).Count | Should -Be 10
    foreach ($name in $mandatory) {
      $arguments | Should -Contain $name
    }
  }

  It 'defines functions only, with one pwsh -File guard' {
    $errors = $null
    $ast = [Management.Automation.Language.Parser]::ParseFile("$plans/Invoke-DeveloperInstallerPublish.ps1", [ref]$null, [ref]$errors)
    $errors.Count | Should -Be 0
    $ast.BeginBlock | Should -BeNullOrEmpty
    $ast.ProcessBlock | Should -BeNullOrEmpty
    $other = @($ast.EndBlock.Statements | Where-Object { $_ -isnot [Management.Automation.Language.FunctionDefinitionAst] })
    $other.Count | Should -Be 1
    $other[0] | Should -BeOfType ([Management.Automation.Language.IfStatementAst])
    $other[0].Clauses[0].Item1.Extent.Text | Should -Match 'InvocationName -ne ''\.'''
    (Get-Content -LiteralPath "$plans/Invoke-DeveloperInstallerPublish.ps1" -Raw) | Should -Not -Match 'Write-Host|NoProfile'
  }

  It 'fixes the feed, URL and SecretName' {
    $policy = Get-DeveloperInstallerPublishPolicy
    $policy.Feed | Should -BeExactly 'releasebundle-experimental'
    $policy.ProGetUrl | Should -BeExactly 'https://utat022:50000'
    $policy.ApiKeySecretName | Should -BeExactly 'ProGet.BuildMaster.API.Key.utat022'
  }

  It 'keeps publication folders under the artifacts root' {
    Get-DeveloperInstallerPublishRoot -Root 'D:\ATAPArtifacts\BuildMaster\Installer-Publish' -Leaf 'Publish-7' |
      Should -BeExactly 'D:\ATAPArtifacts\BuildMaster\Installer-Publish\Publish-7'
    { Get-DeveloperInstallerPublishRoot -Root 'D:\ATAPArtifacts\..\Other' -Leaf 'Publish-7' } | Should -Throw '*D:\ATAPArtifacts*'
    { Get-DeveloperInstallerPublishRoot -Root 'Relative\Path' -Leaf 'Publish-7' } | Should -Throw '*D:\ATAPArtifacts*'
    { Get-DeveloperInstallerPublishRoot -Root 'D:\ATAPArtifacts\X' -Leaf '..\Publish-7' } | Should -Throw
  }

  It 'leaves the historical signing pipeline as Prepare and Sign' {
    $pipeline = Get-Content -LiteralPath "$plans/DeveloperInstaller-2Stage.pipeline.json" -Raw | ConvertFrom-Json
    ($pipeline.Stages.Name -join ',') | Should -BeExactly 'Prepare,Sign'
  }
}

Describe 'Developer Installer publication from a synthetic signing build' {
  BeforeEach {
    $caseRoot = (New-Item -ItemType Directory -Path "$TestDrive/Case-$((Get-ChildItem -LiteralPath $TestDrive -Directory | Measure-Object).Count)").FullName
    $fixture = New-PublishFixture -Root $caseRoot
    $options = @{
      BuildToolingSourcePath = $caseRoot; ToolingCommit = ('b' * 40); SourceOutputRoot = (Join-Path $caseRoot 'Source'); SourceBuildId = 42
      ReleaseVersion = '0.1.13'; ExpectedPackageSha256 = $fixture.Sha256; PublishOutputRoot = (Join-Path $caseRoot 'Publish')
      BuildMasterBuildId = 77; ProGetUrl = 'https://utat022:50000'; ProGetApiKeySecretName = 'ProGet.BuildMaster.API.Key.utat022'
    }
    $publishRoot = Join-Path $caseRoot 'Publish\Publish-77'
    $script:FeedSim = @{ State = 'Absent'; Bytes = $null; Uploads = 0; UploadStores = $true; UploadThrows = $false; AfterUpload = 'Same' }
    Mock Get-DeveloperInstallerPublishRoot { Join-Path $Root $Leaf }
    Mock Assert-DeveloperInstallerPublishIdentity {}
    Mock Assert-DeveloperInstallerPublishTooling {}
    Mock Get-SecretATAP { 'synthetic-secret-value-7f3a' }
    Mock Assert-ApplicationReleaseSignedFile {
      [pscustomobject]@{ Name = [IO.Path]::GetFileName($Path); Sha256 = (Get-FileHash -LiteralPath $Path).Hash
        SignerThumbprint = $ExpectedSignerThumbprint; TimestampThumbprint = ('5' * 40); TimestampGenTimeUtc = '2026-12-17T23:23:07Z' }
    }
    Mock Invoke-DeveloperInstallerFeedRequest {
      $sim = $script:FeedSim
      if ($Operation -eq 'Upload') {
        $sim.Uploads++
        if ($sim.UploadStores) {
          $sim.State = $sim.AfterUpload
          $sim.Bytes = [IO.File]::ReadAllBytes($Path)
        }
        if ($sim.UploadThrows) { throw [TimeoutException]::new('synthetic timeout') }
        return
      }
      switch ($sim.State) {
        'Absent' { throw (New-HttpError 404) }
        'Error' { throw (New-HttpError 500) }
        'Network' { throw [Net.Http.HttpRequestException]::new('synthetic network failure') }
        'Same' { [IO.File]::WriteAllBytes($Path, $sim.Bytes) }
        'Different' { [IO.File]::WriteAllBytes($Path, [Text.Encoding]::UTF8.GetBytes('other bytes')) }
        'Empty' { [IO.File]::WriteAllBytes($Path, [byte[]]@()) }
      }
    }
  }

  It 'uploads when absent, reads the same bytes back and records a verified receipt without touching the signing build' {
    $before = Get-TreeState $fixture.BuildRoot
    $receipt = Invoke-DeveloperInstallerPublish @options
    $receipt.Result | Should -BeExactly 'Published'
    $receipt.FeedState | Should -BeExactly 'Uploaded'
    $receipt.Feed | Should -BeExactly 'releasebundle-experimental'
    $receipt.DownloadUri | Should -BeExactly 'https://utat022:50000/upack/releasebundle-experimental/download/AceOutpost.Installer/0.1.13'
    $receipt.PackageSha256 | Should -BeExactly $fixture.Sha256
    $receipt.ReadbackSha256 | Should -BeExactly $fixture.Sha256
    $receipt.PayloadCount | Should -Be 10
    $receipt.ArchiveEntries | Should -Be 11
    $receipt.Signatures.Count | Should -Be 8
    $receipt.SourceBuildId | Should -Be 42
    $receipt.BuildMasterBuildId | Should -Be 77
    $script:FeedSim.Uploads | Should -Be 1
    Should -Invoke Invoke-DeveloperInstallerFeedRequest -Exactly -Times 1 -ParameterFilter {
      $Operation -eq 'Upload' -and $Uri -eq 'https://utat022:50000/upack/releasebundle-experimental/upload' -and $Path -eq $fixture.PackagePath
    }
    "$publishRoot/Installer-Publication.json" | Should -Exist
    "$publishRoot/Publication-Request.json" | Should -Exist
    "$publishRoot/Feed/After.upack" | Should -Exist
    (Get-TreeState $fixture.BuildRoot) | Should -BeExactly $before
    { Invoke-DeveloperInstallerPublish @options } | Should -Throw '*already ran*'
  }

  It 'is idempotent when the feed already holds the same bytes' {
    $script:FeedSim.State = 'Same'
    $script:FeedSim.Bytes = [IO.File]::ReadAllBytes($fixture.PackagePath)
    $receipt = Invoke-DeveloperInstallerPublish @options
    $receipt.FeedState | Should -BeExactly 'AlreadyPresentSameBytes'
    $script:FeedSim.Uploads | Should -Be 0
    "$publishRoot/Installer-Publication.json" | Should -Exist
  }

  It 'accepts an upload error only when the readback proves the same bytes' {
    $script:FeedSim.UploadThrows = $true
    $receipt = Invoke-DeveloperInstallerPublish @options
    $receipt.FeedState | Should -BeExactly 'UploadedConfirmedByReadback'
    $receipt.UploadError | Should -Match 'TimeoutException'
    $script:FeedSim.Uploads | Should -Be 1
  }

  It 'refuses when the feed is <AfterUpload> after the upload, without a retry or receipt' -ForEach @(
    @{ AfterUpload = 'Absent'; Throws = $true; ErrorText = '*does not hold*' }
    @{ AfterUpload = 'Absent'; Throws = $false; ErrorText = '*does not hold*' }
    @{ AfterUpload = 'Different'; Throws = $false; ErrorText = '*different bytes*' }
  ) {
    $script:FeedSim.AfterUpload = $AfterUpload
    $script:FeedSim.UploadThrows = $Throws
    { Invoke-DeveloperInstallerPublish @options } | Should -Throw $ErrorText
    $script:FeedSim.Uploads | Should -Be 1
    "$publishRoot/Installer-Publication.json" | Should -Not -Exist
  }

  It 'never overwrites and fails closed when the feed answers <State>' -ForEach @(
    @{ State = 'Different'; ErrorText = '*different bytes*Versions are immutable*' }
    @{ State = 'Error'; ErrorText = '*ambiguous*HTTP 500*' }
    @{ State = 'Network'; ErrorText = '*ambiguous*HttpRequestException*' }
    @{ State = 'Empty'; ErrorText = '*returned no package*' }
  ) {
    $script:FeedSim.State = $State
    { Invoke-DeveloperInstallerPublish @options } | Should -Throw $ErrorText
    $script:FeedSim.Uploads | Should -Be 0
    "$publishRoot/Installer-Publication.json" | Should -Not -Exist
  }

  It 'rejects <Mutation> proof before any folder, secret or feed call' -ForEach @(
    @{ Mutation = 'NotVerified'; ErrorText = '*verification receipt mismatch*' }
    @{ Mutation = 'Published'; ErrorText = '*verification receipt mismatch*' }
    @{ Mutation = 'Version'; ErrorText = '*verification receipt mismatch*' }
    @{ Mutation = 'Build'; ErrorText = '*verification receipt mismatch*' }
    @{ Mutation = 'Prepared'; ErrorText = '*prepared record mismatch*' }
    @{ Mutation = 'Signing'; ErrorText = '*signing record mismatch*' }
    @{ Mutation = 'Missing'; ErrorText = '*Missing proof*Installer-Signing.json*' }
    @{ Mutation = 'Location'; ErrorText = '*package location mismatch*' }
    @{ Mutation = 'Inventory'; ErrorText = '*Signed inventory hash mismatch*' }
    @{ Mutation = 'Count'; ErrorText = '*verified payload count*' }
    @{ Mutation = 'DuplicateEntry'; ErrorText = '*Duplicate signed inventory entry*' }
    @{ Mutation = 'Traversal'; ErrorText = '*Invalid signed inventory entry*' }
    @{ Mutation = 'Signer'; ErrorText = '*Signed file binding mismatch*' }
    @{ Mutation = 'SignedHash'; ErrorText = '*Signed file binding mismatch*' }
    @{ Mutation = 'SignedSet'; ErrorText = '*seven top-level*' }
    @{ Mutation = 'RetainedSigner'; ErrorText = '*Retained file binding mismatch*' }
    @{ Mutation = 'RetainedSet'; ErrorText = '*Retained dependency set*' }
    @{ Mutation = 'Tamper'; ErrorText = '*Package bytes differ*' }
    @{ Mutation = 'Extra'; ErrorText = '*Unexpected or duplicate package entry*' }
    @{ Mutation = 'Changed'; ErrorText = '*Payload bytes changed*' }
    @{ Mutation = 'Group'; ErrorText = '*package identity mismatch*' }
  ) {
    Remove-Item -LiteralPath (Join-Path $caseRoot 'Source') -Recurse -Force
    $fixture = New-PublishFixture -Root $caseRoot -Mutation $Mutation
    $options.ExpectedPackageSha256 = $fixture.Sha256
    { Invoke-DeveloperInstallerPublish @options } | Should -Throw $ErrorText
    $publishRoot | Should -Not -Exist
    Should -Invoke Get-SecretATAP -Exactly -Times 0
    Should -Invoke Invoke-DeveloperInstallerFeedRequest -Exactly -Times 0
  }

  It 'rejects a package whose hash differs from the expected hash' {
    $options.ExpectedPackageSha256 = '0' * 64
    { Invoke-DeveloperInstallerPublish @options } | Should -Throw '*differs from the expected hash*'
    $publishRoot | Should -Not -Exist
  }

  It 'rejects a signature that does not match the signing receipt before any feed call' {
    Mock Assert-ApplicationReleaseSignedFile {
      [pscustomobject]@{ Name = 'x'; Sha256 = (Get-FileHash -LiteralPath $Path).Hash; SignerThumbprint = $ExpectedSignerThumbprint
        TimestampThumbprint = ('6' * 40); TimestampGenTimeUtc = '2026-12-17T23:23:07Z' }
    }
    { Invoke-DeveloperInstallerPublish @options } | Should -Throw '*Signature binding mismatch*'
    Should -Invoke Invoke-DeveloperInstallerFeedRequest -Exactly -Times 0
    "$publishRoot/Installer-Publication.json" | Should -Not -Exist
  }

  It 'refuses an invalid Authenticode result' {
    Mock Assert-ApplicationReleaseSignedFile { throw "Post-sign check failed for 'AceETW.dll': status NotSigned, signer ." }
    { Invoke-DeveloperInstallerPublish @options } | Should -Throw '*Post-sign check failed*'
    Should -Invoke Invoke-DeveloperInstallerFeedRequest -Exactly -Times 0
  }

  It 'rejects <Name> before any check of the evidence' -ForEach @(
    @{ Name = 'another ProGet URL'; Key = 'ProGetUrl'; Value = 'https://utat01:50000'; ErrorText = '*ProGet URL*' }
    @{ Name = 'another SecretName'; Key = 'ProGetApiKeySecretName'; Value = 'ProGet.Admin.API.Key.utat022'; ErrorText = '*SecretName*' }
    @{ Name = 'the signing build as publisher'; Key = 'BuildMasterBuildId'; Value = 42; ErrorText = '*must not be the signing build*' }
    @{ Name = 'build metadata in the version'; Key = 'ReleaseVersion'; Value = '0.1.13+abc'; ErrorText = '*ReleaseVersion*' }
  ) {
    $options[$Key] = $Value
    { Invoke-DeveloperInstallerPublish @options } | Should -Throw $ErrorText
    $publishRoot | Should -Not -Exist
    Should -Invoke Invoke-DeveloperInstallerFeedRequest -Exactly -Times 0
  }

  It 'stops on the wrong identity or tooling before reading the evidence' -ForEach @(
    @{ Command = 'Assert-DeveloperInstallerPublishIdentity'; ErrorText = '*service identity*' }
    @{ Command = 'Assert-DeveloperInstallerPublishTooling'; ErrorText = '*tooling commit*' }
  ) {
    if ($Command -eq 'Assert-DeveloperInstallerPublishIdentity') {
      Mock Assert-DeveloperInstallerPublishIdentity { throw 'Only the UTAT022 BuildMaster service identity can publish the Developer Installer.' }
    } else {
      Mock Assert-DeveloperInstallerPublishTooling { throw 'Publish tooling commit mismatch.' }
    }
    { Invoke-DeveloperInstallerPublish @options } | Should -Throw $ErrorText
    $publishRoot | Should -Not -Exist
    Should -Invoke Assert-ApplicationReleaseSignedFile -Exactly -Times 0
  }

  It 'previews under -WhatIf with no folder, secret or feed call' {
    $preview = Invoke-DeveloperInstallerPublish @options -WhatIf
    $preview.Result | Should -BeExactly 'Preview'
    $preview.PackageSha256 | Should -BeExactly $fixture.Sha256
    $publishRoot | Should -Not -Exist
    Should -Invoke Get-SecretATAP -Exactly -Times 0
    Should -Invoke Invoke-DeveloperInstallerFeedRequest -Exactly -Times 0
  }
}

Describe 'Developer Installer feed calls' {
  BeforeEach {
    $caseRoot = (New-Item -ItemType Directory -Path "$TestDrive/Feed-$((Get-ChildItem -LiteralPath $TestDrive -Directory | Measure-Object).Count)").FullName
    $fixture = New-PublishFixture -Root $caseRoot
    $options = @{
      BuildToolingSourcePath = $caseRoot; ToolingCommit = ('b' * 40); SourceOutputRoot = (Join-Path $caseRoot 'Source'); SourceBuildId = 42
      ReleaseVersion = '0.1.13'; ExpectedPackageSha256 = $fixture.Sha256; PublishOutputRoot = (Join-Path $caseRoot 'Publish')
      BuildMasterBuildId = 78; ProGetUrl = 'https://utat022:50000/'; ProGetApiKeySecretName = 'ProGet.BuildMaster.API.Key.utat022'
    }
    $script:Uploaded = $false
    $script:Sentinel = 'synthetic-secret-value-7f3a'
    Mock Get-DeveloperInstallerPublishRoot { Join-Path $Root $Leaf }
    Mock Assert-DeveloperInstallerPublishIdentity {}
    Mock Assert-DeveloperInstallerPublishTooling {}
    Mock Get-SecretATAP { $script:Sentinel }
    Mock Assert-ApplicationReleaseSignedFile {
      [pscustomobject]@{ Name = 'x'; Sha256 = (Get-FileHash -LiteralPath $Path).Hash; SignerThumbprint = $ExpectedSignerThumbprint
        TimestampThumbprint = ('5' * 40); TimestampGenTimeUtc = '2026-12-17T23:23:07Z' }
    }
    Mock Invoke-WebRequest {
      if (!$script:Uploaded) { throw (New-HttpError 404) }
      Copy-Item -LiteralPath $fixture.PackagePath -Destination $OutFile
    }
    Mock Invoke-RestMethod { $script:Uploaded = $true }
  }

  It 'resolves the key by SecretName for each call, sends it only as a header and never writes it' {
    $receipt = Invoke-DeveloperInstallerPublish @options
    $receipt.FeedState | Should -BeExactly 'Uploaded'
    Should -Invoke Get-SecretATAP -Exactly -Times 3 -ParameterFilter {
      $SecretName -ceq 'ProGet.BuildMaster.API.Key.utat022' -and $SecretStoreType -ceq 'BitwardenSecretsManager'
    }
    Should -Invoke Invoke-WebRequest -Exactly -Times 2 -ParameterFilter {
      $Headers['X-ApiKey'] -ceq $script:Sentinel -and $MaximumRedirection -eq 0 -and
      $Uri -ceq 'https://utat022:50000/upack/releasebundle-experimental/download/AceOutpost.Installer/0.1.13'
    }
    Should -Invoke Invoke-RestMethod -Exactly -Times 1 -ParameterFilter {
      $Method -eq 'Post' -and $ContentType -eq 'application/zip' -and $MaximumRedirection -eq 0 -and $InFile -eq $fixture.PackagePath
    }
    foreach ($file in Get-ChildItem -LiteralPath (Join-Path $caseRoot 'Publish') -Recurse -File -Include *.json) {
      (Get-Content -LiteralPath $file.FullName -Raw).Contains($script:Sentinel) | Should -BeFalse -Because $file.Name
    }
    ($receipt | ConvertTo-Json -Depth 8).Contains($script:Sentinel) | Should -BeFalse
  }

  It 'refuses an unresolved SecretName without a feed call' {
    Mock Get-SecretATAP { '' }
    { Invoke-DeveloperInstallerPublish @options } | Should -Throw '*did not resolve*'
    Should -Invoke Invoke-WebRequest -Exactly -Times 0
    Should -Invoke Invoke-RestMethod -Exactly -Times 0
  }

  It 'treats a redirect or other non-404 failure as ambiguous' {
    Mock Invoke-WebRequest { throw (New-HttpError 302) }
    { Invoke-DeveloperInstallerPublish @options } | Should -Throw '*ambiguous*HTTP 302*'
    Should -Invoke Invoke-RestMethod -Exactly -Times 0
  }
}
