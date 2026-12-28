# Pester 6.2+ static-contract and gate tests for Task 15.196.q (SC-0443):
# ApplicationBuild-1Stage.otter must be a thin runner plan whose argument list
# satisfies every mandatory parameter of Invoke-ApplicationBuildMasterStage.ps1,
# and the runner must refuse before any compile when the approval boundary says no.

BeforeAll {
  $script:PlansDir     = Join-Path $PSScriptRoot '..'
  $script:PlanPath     = Join-Path $script:PlansDir 'ApplicationBuild-1Stage.otter'
  $script:PipelinePath = Join-Path $script:PlansDir 'ApplicationBuild-1Stage.pipeline.json'
  $script:RunnerPath   = Join-Path $script:PlansDir 'Invoke-ApplicationBuildMasterStage.ps1'
  $script:PlanText     = Get-Content -LiteralPath $script:PlanPath -Raw
  $script:RunnerText   = Get-Content -LiteralPath $script:RunnerPath -Raw
  $script:FixtureRoot = [IO.Path]::GetFullPath((Join-Path $script:PlansDir '..\..\..\_generated\Sprint0017\17.65\StageEvidence\Fixtures'))

  function Remove-StageFixture {
    param([string]$Path)
    $resolved = [IO.Path]::GetFullPath($Path)
    if (-not $resolved.StartsWith($script:FixtureRoot + [IO.Path]::DirectorySeparatorChar, [StringComparison]::OrdinalIgnoreCase)) {
      throw "Refusing fixture cleanup outside $script:FixtureRoot"
    }
    Remove-Item -LiteralPath $resolved -Recurse -Force -ErrorAction SilentlyContinue
  }

  if (-not (Get-Command Write-PSFMessage -ErrorAction SilentlyContinue)) {
    function global:Write-PSFMessage { param([Parameter(ValueFromRemainingArguments = $true)]$Rest) }
  }
  . $script:RunnerPath
}

Describe 'Versioned application signing contract routing' {
  It 'uses the release version for both the product contract and the exact signing list' {
    $script:RunnerText | Should -Match ([regex]::Escape('Get-ApplicationReleaseAuthenticodeContract -ProductId $ProductId -ReleaseVersion $ReleaseVersion'))
    $script:RunnerText | Should -Match ([regex]::Escape('Get-ApplicationReleaseSignedFileContract -ProductId $ProductId -PublishRoot $signedRoot -ReleaseVersion $ReleaseVersion'))
    $receiptGate = $script:RunnerText.IndexOf('The signing receipt does not match the exact owned binary set.', [StringComparison]::Ordinal)
    $inventoryWrite = $script:RunnerText.IndexOf('signed-publish-inventory.json', [StringComparison]::Ordinal)
    $receiptGate | Should -BeGreaterThan -1
    $inventoryWrite | Should -BeGreaterThan $receiptGate
  }
}

Describe 'Source-owned per-execution evidence routing' {
  BeforeAll {
    $tokens = $null; $parseErrors = $null
    $runnerAst = [Management.Automation.Language.Parser]::ParseFile($script:RunnerPath, [ref]$tokens, [ref]$parseErrors)
    if ($parseErrors.Count) { throw 'Runner parse failed.' }
    $publishNode = @($runnerAst.FindAll({ param($n)
      $n -is [Management.Automation.Language.AssignmentStatementAst] -and $n.Left.Extent.Text -eq '$publish'
    }, $true))
    if ($publishNode.Count -ne 1) { throw 'Expected one publisher assignment.' }
    $script:PublishFragment = [scriptblock]::Create($publishNode[0].Extent.Text)
    $switchNode = @($runnerAst.FindAll({ param($n)
      $n -is [Management.Automation.Language.SwitchStatementAst] -and $n.Condition.Extent.Text -eq '$contract.BundleEntryPointKind'
    }, $true))
    if ($switchNode.Count -ne 1) { throw 'Expected one bundle dispatch switch.' }
    $script:BundleFragment = [scriptblock]::Create($switchNode[0].Extent.Text)
  }

  It 'uses the source sprint and isolates product/build/execution without creating directories: <Product>' -ForEach @(
    @{ Product = 'AceOutpost' }, @{ Product = 'AceCommander' }
  ) {
    $source = Join-Path $script:FixtureRoot 'space parent\Ace-wt-9-Sprint-0021-work-items'
    $actual = Get-ApplicationBuildSourceEvidencePath -SourcePath $source -ProductId $Product -BuildMasterBuildId 101 -ExecutionId 202
    $actual | Should -BeExactly (Join-Path $source "_generated\Sprint0021\ApplicationBuild\$Product\101\202")
    $actual | Should -Not -Exist
    $actual | Should -Not -Be (Get-ApplicationBuildSourceEvidencePath -SourcePath $source -ProductId $Product -BuildMasterBuildId 101 -ExecutionId 203)
    $actual | Should -Not -Be (Get-ApplicationBuildSourceEvidencePath -SourcePath $source -ProductId $Product -BuildMasterBuildId 102 -ExecutionId 202)
  }

  It 'rejects unsafe path segments: <Key>' -ForEach @(
    @{ Key = 'ProductId'; Value = '..\outside' },
    @{ Key = 'BuildMasterBuildId'; Value = '../101' },
    @{ Key = 'ExecutionId'; Value = "202`n" }
  ) {
    $parameters = @{ SourcePath = (Join-Path $script:FixtureRoot 'Ace-wt-49-Sprint-0017-work-items'); ProductId = 'AceOutpost'; BuildMasterBuildId = '101'; ExecutionId = '202' }
    $parameters[$Key] = $Value
    { Get-ApplicationBuildSourceEvidencePath @parameters } | Should -Throw
  }

  It 'fails closed when the source sprint cannot be resolved' {
    { Get-ApplicationBuildSourceEvidencePath -SourcePath (Join-Path $script:FixtureRoot 'Ace') -ProductId AceOutpost -BuildMasterBuildId 101 -ExecutionId 202 } | Should -Throw
  }

  It 'forwards publisher evidence while preserving payload routing: <Product>' -ForEach @(
    @{ Product = 'AceOutpost' }, @{ Product = 'AceCommander' }
  ) {
    # Execute only the real child-command assignment; the process function is a capture stub.
    function Invoke-ApplicationStageProcess {
      param($FilePath, $WorkingDirectory, $ArgumentList)
      [pscustomobject]@{ FilePath = $FilePath; WorkingDirectory = $WorkingDirectory; ArgumentList = $ArgumentList }
    }
    $SourcePath = Join-Path $script:FixtureRoot 'Ace-wt-49-Sprint-0017-work-items'
    $ProductId = $Product; $BuildMasterBuildId = '101'; $ExecutionId = '202'
    $sourceEvidence = Get-ApplicationBuildSourceEvidencePath -SourcePath $SourcePath -ProductId $ProductId -BuildMasterBuildId $BuildMasterBuildId -ExecutionId $ExecutionId
    $publishEvidence = Join-Path $sourceEvidence 'publish'
    $publishScript = 'publisher.ps1'; $publishRecord = 'product.json'; $publishExecutionId = 'bm101-202'
    $ArtifactsRoot = 'D:\ATAPArtifacts'; $WorktreeId = 'sprint0017-ace'
    . $script:PublishFragment
    $publish.FilePath | Should -BeExactly 'pwsh'
    $publish.WorkingDirectory | Should -BeExactly $SourcePath
    @($publish.ArgumentList | Where-Object { $_ -eq '-EvidencePath' }).Count | Should -Be 1
    $publish.ArgumentList[[array]::IndexOf($publish.ArgumentList, '-EvidencePath') + 1] | Should -BeExactly $publishEvidence
    $publish.ArgumentList[[array]::IndexOf($publish.ArgumentList, '-ArtifactsRoot') + 1] | Should -BeExactly $ArtifactsRoot
    $publish.ArgumentList[[array]::IndexOf($publish.ArgumentList, '-WorktreeId') + 1] | Should -BeExactly $WorktreeId
  }

  It 'splats bundle evidence only to the selected AceOutpost repository branch: <Product>' -ForEach @(
    @{ Product = 'AceOutpost'; Kind = 'RepositoryScript'; ExpectedEvidence = $true },
    @{ Product = 'AceCommander'; Kind = 'BuildToolingFunction'; ExpectedEvidence = $false }
  ) {
    $fixture = Join-Path $script:FixtureRoot ([guid]::NewGuid().ToString('N'))
    try {
      $SourcePath = Join-Path $fixture 'Ace-wt-49-Sprint-0017-work-items'
      $buildToolingRoot = Join-Path $fixture 'tooling'
      $entry = Join-Path $SourcePath 'bundle.ps1'
      $toolEntry = Join-Path $buildToolingRoot 'src\ATAP.Utilities.BuildTooling.PowerShell\public\New-CommanderReleaseBundle.ps1'
      New-Item -ItemType Directory -Path $SourcePath, (Split-Path $toolEntry -Parent) -Force | Out-Null
      # These fixture entrypoints contain capture functions only. No real bundler is loaded.
      Set-Content -LiteralPath $entry -Value 'function New-AceOutpostReleaseBundle { param($EvidencePath) [pscustomobject]@{ EvidencePath = $EvidencePath; HasEvidence = $PSBoundParameters.ContainsKey("EvidencePath") } }'
      Set-Content -LiteralPath $toolEntry -Value 'function New-CommanderReleaseBundle { param($EvidencePath) [pscustomobject]@{ EvidencePath = $EvidencePath; HasEvidence = $PSBoundParameters.ContainsKey("EvidencePath") } }'
      $provenancePath = Join-Path $fixture 'provenance.json'; Set-Content -LiteralPath $provenancePath -Value '{}'
      function Write-StageJson { param($Path, $Object) 'fixture-hash' }
      function Invoke-RestMethod { throw 'Network prohibited.' }
      function Invoke-WebRequest { throw 'Network prohibited.' }
      function Get-SecretATAP { throw 'Secrets prohibited.' }
      $ProductId = $Product
      $sourceEvidence = Get-ApplicationBuildSourceEvidencePath -SourcePath $SourcePath -ProductId $ProductId -BuildMasterBuildId 101 -ExecutionId 202
      $contract = @{ BundleEntryPointKind = $Kind; BundleEntryPoint = 'bundle.ps1'; BundleFunctionName = 'New-CommanderReleaseBundle' }
      $bundleParameters = @{ PublishRoot = 'D:\ATAPArtifacts\publish'; OutputRoot = 'D:\ATAPArtifacts\bundles' }
      $DatabaseEvidencePath = 'fixture-db'; $DatabaseEvidenceSha256 = 'fixture-hash'; $signer = 'fixture-signer'
      $buildEvidence = Join-Path $fixture 'stage'; $inventory = @(); $ProGetUrl = 'https://example.invalid'
      . $script:BundleFragment
      $bundle.HasEvidence | Should -Be $ExpectedEvidence
      if ($ExpectedEvidence) { $bundle.EvidencePath | Should -BeExactly (Join-Path $sourceEvidence 'bundle') }
      $bundleParameters.PublishRoot | Should -BeExactly 'D:\ATAPArtifacts\publish'
      $bundleParameters.OutputRoot | Should -BeExactly 'D:\ATAPArtifacts\bundles'
    } finally { Remove-StageFixture -Path $fixture }
  }
}

Describe 'ApplicationBuild-1Stage.otter is a thin runner plan' {
  It 'plan, pipeline and runner exist' {
    $script:PlanPath | Should -Exist
    $script:PipelinePath | Should -Exist
    $script:RunnerPath | Should -Exist
  }

  It 'contains exactly one Exec block invoking all-users PowerShell with profiles and no interactive prompt' {
    ([regex]::Matches($script:PlanText, '(?im)^\s*(InedoCore::)?Exec\s*\(')).Count | Should -Be 1
    $script:PlanText | Should -Match 'FileName:\s*C:\\Program Files\\PowerShell\\7\\pwsh[.]exe,'
    $code = (($script:PlanText -split "`r?`n" | Where-Object { $_ -notmatch '^\s*#' }) -join "`n")
    $arguments = @([regex]::Matches($code, '(?im)^\s*Arguments:\s*>>(?<args>.*?)>>'))
    $arguments.Count | Should -Be 1
    $arguments[0].Groups['args'].Value | Should -Match '(?i)(?:^|\s)-File\s+"\$InvokeApplicationBuildStageScript"(?:\s|$)'
    $arguments[0].Groups['args'].Value | Should -Not -Match '(?i)(?:^|\s)-NoProfile(?:\s|$)'
    $arguments[0].Groups['args'].Value | Should -Match '(?i)(?:^|\s)-NonInteractive(?:\s|$)'
  }

  It 'contains no Decrypt call, no API key value and no inline -Command (comment prose excluded)' {
    $code = (($script:PlanText -split "`r?`n" | Where-Object { $_ -notmatch '^\s*#' }) -join "`n")
    $code | Should -Not -Match '\$Decrypt\('
    $code | Should -Not -Match '(?i)-ProGetApiKey\b'
    $code | Should -Not -Match '(?i)-Command\s'
    $code | Should -Match '-ProGetApiKeySecretName\s+"\$ProGetApiKeySecretName"'
  }

  It 'reads the product, signer and host binding from application variables, never literals' {
    $script:PlanText | Should -Match '-ProductId\s+"\$ProductId"'
    $script:PlanText | Should -Match '-CodeSigningCertificateThumbprint\s+"\$CodeSigningCertificateThumbprint"'
    $script:PlanText | Should -Match '-ExpectedHostName\s+"\$ApplicationBuildExpectedHostName"'
    $script:PlanText | Should -Not -Match '[0-9A-F]{40}'
  }

  It 'maps database evidence path and hash exactly once into the runner' {
    ([regex]::Matches($script:PlanText, '-DatabaseEvidencePath\s+"\$DatabaseEvidencePath"')).Count | Should -Be 1
    ([regex]::Matches($script:PlanText, '-DatabaseEvidenceSha256\s+"\$DatabaseEvidenceSha256"')).Count | Should -Be 1
  }

  It 'passes every mandatory runner parameter (the silent-hang guard)' {
    $tokens = $null; $errors = $null
    $ast = [System.Management.Automation.Language.Parser]::ParseFile($script:RunnerPath, [ref]$tokens, [ref]$errors)
    $errors.Count | Should -Be 0
    $function = $ast.FindAll({ param($n) $n -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq 'Invoke-ApplicationBuildMasterStage' }, $true)[0]
    $mandatory = @($function.Body.ParamBlock.Parameters | Where-Object {
        $_.Attributes | Where-Object { $_ -is [System.Management.Automation.Language.AttributeAst] -and $_.TypeName.Name -eq 'Parameter' -and ($_.NamedArguments | Where-Object { $_.ArgumentName -eq 'Mandatory' -and ($_.ExpressionOmitted -or $_.Argument.Extent.Text -match '\$true') }) }
      } | ForEach-Object { $_.Name.VariablePath.UserPath })
    $mandatory.Count | Should -BeGreaterThan 15
    $arguments = [regex]::Match($script:PlanText, 'Arguments:\s*>>(.*?)>>', 'Singleline').Groups[1].Value
    $passed = @([regex]::Matches($arguments, '(?:^|\s)-([A-Za-z][A-Za-z0-9]*)\b') | ForEach-Object { $_.Groups[1].Value })
    foreach ($name in $mandatory) { $passed | Should -Contain $name }
    # And nothing the runner does not declare.
    $declared = @($function.Body.ParamBlock.Parameters | ForEach-Object { $_.Name.VariablePath.UserPath })
    foreach ($name in ($passed | Where-Object { $_ -notin 'NonInteractive', 'File' })) { $declared | Should -Contain $name }
  }

  It 'pipeline JSON is global, single-stage, targets this plan and declares no listeners' {
    $pipeline = Get-Content -LiteralPath $script:PipelinePath -Raw | ConvertFrom-Json
    $pipeline.Name | Should -Be 'ApplicationBuild-1Stage'
    @($pipeline.Stages).Count | Should -Be 1
    $pipeline.Stages[0].Name | Should -Be 'Build'
    $pipeline.Stages[0].Targets[0].ScriptId | Should -Be 'global::ApplicationBuild-1Stage.otter'
    @($pipeline.EventListeners).Count | Should -Be 0
  }

  It 'runner bootstraps host settings and reads the boundary and the shared signer from source' {
    $script:RunnerText | Should -Match 'Initialize-LocalHostSettings'
    $script:RunnerText | Should -Match 'ApplicationReleaseAuthenticodeSigning\.ps1'
    $script:RunnerText | Should -Not -Match 'Set-AuthenticodeFileSignature'
    $script:RunnerText | Should -Match 'Resolve-ApplicationReleaseSignTool -SignToolPath'
    $script:RunnerText | Should -Match 'Invoke-ApplicationReleaseSignTool -SignTool'
    $script:RunnerText | Should -Match 'Assert-ApplicationReleaseSignedFile'
    $script:RunnerText | Should -Match 'Test-ApplicationReleaseSignerAdmitted'
    $script:RunnerText | Should -Match ([regex]::Escape('Test-ApplicationReleaseSignerAdmitted -HostName $hostName -Thumbprint $CodeSigningCertificateThumbprint -ProductId $ProductId'))
    $script:RunnerText | Should -Not -Match 'Set-AuthenticodeSignature\s'
    $script:RunnerText | Should -Not -Match '\$Decrypt\('
  }

  It 'forwards database evidence only through the repository-script bundle branch' {
    $repositoryBranch = [regex]::Match(
      $script:RunnerText,
      "(?s)'RepositoryScript'\s*\{(?<body>.*?)\n\s*\}\s*'BuildToolingFunction'"
    ).Groups['body'].Value
    $buildToolingBranch = [regex]::Match(
      $script:RunnerText,
      "(?s)'BuildToolingFunction'\s*\{(?<body>.*?)\n\s*\}\s*default"
    ).Groups['body'].Value

    $repositoryBranch | Should -Match '\$bundleParameters\.DatabaseEvidencePath\s*=\s*\$DatabaseEvidencePath'
    $repositoryBranch | Should -Match '\$bundleParameters\.DatabaseEvidenceSha256\s*=\s*\$DatabaseEvidenceSha256'
    $buildToolingBranch | Should -Not -Match 'DatabaseEvidence(?:Path|Sha256)'
  }
}

Describe 'Invoke-ApplicationBuildMasterStage fails closed before any compile' {
  BeforeEach {
    $script:tmp = Join-Path $script:FixtureRoot "appbuild_$([guid]::NewGuid().ToString('N'))"
    New-Item -ItemType Directory -Path (Join-Path $script:tmp 'src\ATAP.Utilities.BuildTooling.PowerShell') -Force | Out-Null
    New-Item -ItemType Directory -Path (Join-Path $script:tmp 'ace') -Force | Out-Null
    $script:manifest = Join-Path $script:tmp 'src\ATAP.Utilities.BuildTooling.PowerShell\ATAP.Utilities.BuildTooling.PowerShell.psd1'
    Set-Content -LiteralPath $script:manifest -Value '@{}'
    $script:databaseEvidencePath = Join-Path $script:tmp '_generated\database\release-evidence.json'
    New-Item -ItemType Directory -Path (Split-Path -Parent $script:databaseEvidencePath) -Force | Out-Null
    Set-Content -LiteralPath $script:databaseEvidencePath -Value '{"version":"0.1.17"}'
    $script:databaseEvidenceSha256 = (Get-FileHash -LiteralPath $script:databaseEvidencePath -Algorithm SHA256).Hash
    # The runner derives the ATAP.Utilities worktree root from the manifest path and reads the
    # shared signer from there; give the fake root a copy so the dot-source resolves.
    $signerDir = Join-Path $script:tmp 'src\ATAP.Utilities.BuildTooling.ProGet.PowerShell\public'
    New-Item -ItemType Directory -Path $signerDir -Force | Out-Null
    Copy-Item -Path (Join-Path $script:PlansDir '..\..\ATAP.Utilities.BuildTooling.ProGet.PowerShell\public\Set-AuthenticodeFileSignature.ps1') -Destination $signerDir
    if (-not (Get-Command Get-SecretATAP -ErrorAction SilentlyContinue)) { function global:Get-SecretATAP { param([Parameter(ValueFromRemainingArguments = $true)]$Rest) 'stub' } }
    . (Join-Path $script:PlansDir 'ApplicationReleaseAuthenticodeSigning.ps1')
    # Gate tests run on either admitted host; the admitted leaf for THIS host is the valid input.
    # AceOutpost is Foundation-signed from 0.1.33 (Bill, 2026-12-13); name the product, since utat022 has one Current leaf per owner.
    $script:hostLeaf = Get-ApplicationReleaseAdmittedSignerThumbprint -HostName $env:COMPUTERNAME -ProductId 'AceOutpost'
    $script:common = @{
      BuildToolingModulePath = $script:manifest; SourcePath = (Join-Path $script:tmp 'ace')
      BuildMasterBuildId = '1'; BuildNumber = '1'; ExecutionId = '1'; ApplicationName = 'AceOutpost-Build'; Branch = 'b'; Stage = 'Build'
      ArtifactsRoot = 'C:\ATAPArtifacts'; ReleaseVersion = '0.1.3+abcdef1234'; SourceTag = 'AceOutpost/v0.1.3+abcdef1'
      ProGetUrl = 'https://utat01:50000'; ProGetApiKeySecretName = 'ProGet.BuildMaster.API.Key.utat01'
      ReleaseNotes = 'n'; ExpectedTestsPassed = 1; ConversationId = '01a0a0b5-f9cf-7b83-8096-f3fdd7138ae0'
      DatabasePackagePinnedVersion = '0.1.13'; DatabasePackageCompatibleVersionRange = '[0.1.13,0.1.14)'; DatabasePackageLifecycleCeiling = 'database-experimental'
      DatabaseEvidencePath = $script:databaseEvidencePath; DatabaseEvidenceSha256 = $script:databaseEvidenceSha256
      EvidenceRoot = (Join-Path $script:tmp '_generated\q'); WorktreeId = 'sprint0017-ace'
      SignToolPath = 'X:\SignTool\signtool.exe'
    }
    # The pin check itself is tested in ApplicationReleaseAuthenticodeSigning.Tests.ps1; these gates run on any host.
    Mock Resolve-ApplicationReleaseSignTool { [pscustomobject]@{ Path = 'X:\SignTool\signtool.exe'; Version = 'test'; Sha256 = 'test' } }
  }
  AfterEach { Remove-StageFixture -Path $script:tmp }

  It 'refuses a product the boundary does not admit' {
    { Invoke-ApplicationBuildMasterStage @script:common -ProductId 'AceMobile' -CodeSigningCertificateThumbprint $script:hostLeaf -Confirm:$false } | Should -Throw -ExpectedMessage '*not admitted*'
  }

  It 'refuses the other owner''s leaf for AceOutpost on utat022' {
    if (([Environment]::MachineName).ToLowerInvariant() -cne 'utat022') { Set-ItResult -Skipped -Because 'utat022 holds one Current leaf per owner'; return }
    $consulting = Get-ApplicationReleaseAdmittedSignerThumbprint -HostName 'utat022' -ProductId 'AceCommander'
    { Invoke-ApplicationBuildMasterStage @script:common -ProductId 'AceOutpost' -CodeSigningCertificateThumbprint $consulting -Confirm:$false } | Should -Throw -ExpectedMessage "*current admitted leaf is '$($script:hostLeaf)'*"
  }

  It 'refuses a signer leaf that is not admitted for this host' {
    { Invoke-ApplicationBuildMasterStage @script:common -ProductId 'AceOutpost' -CodeSigningCertificateThumbprint ('A' * 40) -Confirm:$false } | Should -Throw -ExpectedMessage '*not admitted*'
  }

  It 'refuses to run on a host other than the one the application is bound to' {
    { Invoke-ApplicationBuildMasterStage @script:common -ProductId 'AceOutpost' -CodeSigningCertificateThumbprint $script:hostLeaf -ExpectedHostName 'ncat-ltb1' -Confirm:$false } | Should -Throw -ExpectedMessage '*bound to host*'
  }

  It 'refuses a timestamp authority other than the pinned one' {
    { Invoke-ApplicationBuildMasterStage @script:common -ProductId 'AceOutpost' -CodeSigningCertificateThumbprint $script:hostLeaf -TimestampServerUri 'http://timestamp.example.test' -Confirm:$false } | Should -Throw -ExpectedMessage '*not the pinned authority*'
  }

  It 'refuses to start without a SignToolPath, before any compile' {
    $params = $script:common.Clone(); $params.Remove('SignToolPath')
    { Invoke-ApplicationBuildMasterStage @params -ProductId 'AceOutpost' -CodeSigningCertificateThumbprint $script:hostLeaf -Confirm:$false } | Should -Throw -ExpectedMessage '*SignToolPath is required*'
    Should -Invoke Resolve-ApplicationReleaseSignTool -Times 0 -Exactly
  }

  It 'refuses an evidence root outside _generated' {
    # Rejected input only: this location is never created or written.
    $params = $script:common.Clone(); $params.EvidenceRoot = (Join-Path $script:PlansDir 'elsewhere')
    { Invoke-ApplicationBuildMasterStage @params -ProductId 'AceOutpost' -CodeSigningCertificateThumbprint $script:hostLeaf -Confirm:$false } | Should -Throw -ExpectedMessage '*_generated*'
  }

  It 'requires non-empty database evidence for the repository-script product' {
    $params = $script:common.Clone(); $params.DatabaseEvidencePath = ''; $params.DatabaseEvidenceSha256 = ''
    { Invoke-ApplicationBuildMasterStage @params -ProductId 'AceOutpost' -CodeSigningCertificateThumbprint $script:hostLeaf -Confirm:$false } | Should -Throw -ExpectedMessage '*DatabaseEvidencePath is required*'
  }

  It 'refuses database evidence outside _generated' {
    $params = $script:common.Clone()
    # Use an existing read-only source file outside the generated fixture ancestry.
    $params.DatabaseEvidencePath = $script:RunnerPath
    $params.DatabaseEvidenceSha256 = (Get-FileHash -LiteralPath $script:RunnerPath -Algorithm SHA256).Hash
    { Invoke-ApplicationBuildMasterStage @params -ProductId 'AceOutpost' -CodeSigningCertificateThumbprint $script:hostLeaf -Confirm:$false } | Should -Throw -ExpectedMessage '*must be under a _generated folder*'
  }

  It 'refuses a malformed database evidence hash' {
    $params = $script:common.Clone(); $params.DatabaseEvidenceSha256 = 'not-a-sha256'
    { Invoke-ApplicationBuildMasterStage @params -ProductId 'AceOutpost' -CodeSigningCertificateThumbprint $script:hostLeaf -Confirm:$false } | Should -Throw -ExpectedMessage '*exactly 64 hexadecimal characters*'
  }

  It 'refuses a database evidence hash that does not match the file' {
    $params = $script:common.Clone(); $params.DatabaseEvidenceSha256 = ('A' * 64)
    { Invoke-ApplicationBuildMasterStage @params -ProductId 'AceOutpost' -CodeSigningCertificateThumbprint $script:hostLeaf -Confirm:$false } | Should -Throw -ExpectedMessage '*does not match DatabaseEvidenceSha256*'
  }

  It 'still requires database evidence for AceOutpost 0.1.30' {
    $params = $script:common.Clone(); $params.ReleaseVersion = '0.1.30+abcdef1234'; $params.DatabaseEvidencePath = ''; $params.DatabaseEvidenceSha256 = ''
    { Invoke-ApplicationBuildMasterStage @params -ProductId 'AceOutpost' -CodeSigningCertificateThumbprint $script:hostLeaf -Confirm:$false } | Should -Throw -ExpectedMessage '*DatabaseEvidencePath is required*'
  }

  It 'refuses database evidence supplied for AceOutpost <Release>' -ForEach @(
    @{ Release = '0.1.31+abcdef1234' }, @{ Release = '0.1.32' }, @{ Release = '0.2.0' }
  ) {
    $params = $script:common.Clone(); $params.ReleaseVersion = $Release
    { Invoke-ApplicationBuildMasterStage @params -ProductId 'AceOutpost' -CodeSigningCertificateThumbprint $script:hostLeaf -Confirm:$false } | Should -Throw -ExpectedMessage '*takes no Production ATAPUtilities database evidence*'
  }

  It 'refuses a lone database evidence hash for AceOutpost 0.1.31' {
    $params = $script:common.Clone(); $params.ReleaseVersion = '0.1.31+abcdef1234'; $params.DatabaseEvidencePath = ''
    { Invoke-ApplicationBuildMasterStage @params -ProductId 'AceOutpost' -CodeSigningCertificateThumbprint $script:hostLeaf -Confirm:$false } | Should -Throw -ExpectedMessage '*takes no Production ATAPUtilities database evidence*'
  }

  It 'passes the evidence gate for AceOutpost 0.1.31 with no database evidence' {
    $params = $script:common.Clone(); $params.ReleaseVersion = '0.1.31+abcdef1234'; $params.DatabaseEvidencePath = ''; $params.DatabaseEvidenceSha256 = ''
    $message = ''
    try { Invoke-ApplicationBuildMasterStage @params -ProductId 'AceOutpost' -CodeSigningCertificateThumbprint $script:hostLeaf -Confirm:$false } catch { $message = $_.Exception.Message }
    # A later gate may still stop this fixture; the evidence gate must not be the one that does.
    $message | Should -Not -BeLike '*DatabaseEvidence*'
    $message | Should -Not -BeLike '*database evidence*'
  }

  It 'refuses an unversioned or malformed release version' {
    $params = $script:common.Clone(); $params.ReleaseVersion = '0.1.3-beta'
    { Invoke-ApplicationBuildMasterStage @params -ProductId 'AceOutpost' -CodeSigningCertificateThumbprint $script:hostLeaf -Confirm:$false } | Should -Throw
  }
}

Describe 'Task 16.78 build runner sprint defaults and release-context reconciliation' {
  It 'carries no Sprint0015 literals' {
    $script:RunnerText | Should -Not -Match '(?i)sprint0015|Task15\.196\\q'
  }
  It 'derives the sprint number only from sprint worktree folder names: <Leaf>' -ForEach @(
    @{ Leaf = 'Ace-wt-47-Sprint-0016-work-items'; Expected = '0016' },
    @{ Leaf = 'ATAP.Utilities-wt-146-Sprint-0016-work-items'; Expected = '0016' },
    @{ Leaf = 'Ace-wt-9-Sprint-0021'; Expected = '0021' }
  ) {
    Get-ApplicationBuildSprintNumber -Path (Join-Path $TestDrive $Leaf) -ParameterName 'WorktreeId' | Should -BeExactly $Expected
  }
  It 'refuses to derive from a non-sprint checkout: <Leaf>' -ForEach @(
    @{ Leaf = 'Ace' }, @{ Leaf = 'Ace-release-0.1.16' }, @{ Leaf = 'Ace-wt-47-Sprint-16' }
  ) {
    { Get-ApplicationBuildSprintNumber -Path (Join-Path $TestDrive $Leaf) -ParameterName 'WorktreeId' } | Should -Throw '*pass -WorktreeId explicitly*'
  }
  It 'writes the fields the release stage reads into the release context' {
    $contextBlock = [regex]::Match($script:RunnerText, '(?s)\$context = \[ordered\]@\{(?<body>.*?)\r?\n    \}').Groups['body'].Value
    $contextBlock | Should -Not -BeNullOrEmpty
    foreach ($name in @('tooling', 'bundleVerifier', 'manifestSchema', 'evidenceRoot', 'bundleSha256', 'proGetBaseUrl', 'feedVersion', 'databasePackageReference', 'ceilingTier')) {
      $contextBlock | Should -Match "\b$name\s*="
    }
    $script:RunnerText | Should -Match '\$contextDatabaseReference\.nupkgSha256\s*=\s*\$databasePackageSha'
  }
  It 'the release stage reads every reconciled context field the runner writes' {
    $releaseText = Get-Content -LiteralPath (Join-Path $script:PlansDir 'Invoke-ApplicationReleaseStage.ps1') -Raw
    foreach ($name in @('nupkgSha256', 'feedVersion', 'bundleVerifier', 'manifestSchema', 'tooling', 'evidenceRoot')) {
      $releaseText | Should -Match ([regex]::Escape($name))
    }
  }
  It 'refuses a non-sprint Ace checkout without an explicit WorktreeId before any compile' {
    $tmp = Join-Path $script:FixtureRoot "appbuild_$([guid]::NewGuid().ToString('N'))"
    try {
      New-Item -ItemType Directory -Path (Join-Path $tmp 'src\ATAP.Utilities.BuildTooling.PowerShell'), (Join-Path $tmp 'ace'), (Join-Path $tmp '_generated\database') -Force | Out-Null
      $manifest = Join-Path $tmp 'src\ATAP.Utilities.BuildTooling.PowerShell\ATAP.Utilities.BuildTooling.PowerShell.psd1'; Set-Content -LiteralPath $manifest -Value '@{}'
      $signerDir = Join-Path $tmp 'src\ATAP.Utilities.BuildTooling.ProGet.PowerShell\public'; New-Item -ItemType Directory -Path $signerDir -Force | Out-Null
      Copy-Item -Path (Join-Path $script:PlansDir '..\..\ATAP.Utilities.BuildTooling.ProGet.PowerShell\public\Set-AuthenticodeFileSignature.ps1') -Destination $signerDir
      if (-not (Get-Command Get-SecretATAP -ErrorAction SilentlyContinue)) { function global:Get-SecretATAP { param([Parameter(ValueFromRemainingArguments = $true)]$Rest) 'stub' } }
      $evidence = Join-Path $tmp '_generated\database\release-evidence.json'; Set-Content -LiteralPath $evidence -Value '{}'
      . (Join-Path $script:PlansDir 'ApplicationReleaseAuthenticodeSigning.ps1')
      $params = @{
        BuildToolingModulePath = $manifest; SourcePath = (Join-Path $tmp 'ace'); BuildMasterBuildId = '1'; BuildNumber = '1'; ExecutionId = '1'
        ApplicationName = 'AceOutpost-Build'; ProductId = 'AceOutpost'; Branch = 'b'; Stage = 'Build'; ArtifactsRoot = 'C:\ATAPArtifacts'
        ReleaseVersion = '0.1.16'; SourceTag = 'AceOutpost/v0.1.16'; ProGetUrl = 'https://utat022:50000'; ProGetApiKeySecretName = 'ProGet.BuildMaster.API.Key.utat022'
        CodeSigningCertificateThumbprint = (Get-ApplicationReleaseAdmittedSignerThumbprint -HostName $env:COMPUTERNAME -ProductId 'AceOutpost')
        ReleaseNotes = 'n'; ExpectedTestsPassed = 1; ConversationId = '01a0a0b5-f9cf-7b83-8096-f3fdd7138ae0'
        DatabasePackagePinnedVersion = '0.1.17'; DatabasePackageCompatibleVersionRange = '[0.1.17,0.1.18)'; DatabasePackageLifecycleCeiling = 'database-stable'
        DatabaseEvidencePath = $evidence; DatabaseEvidenceSha256 = (Get-FileHash -LiteralPath $evidence -Algorithm SHA256).Hash
        EvidenceRoot = (Join-Path $tmp '_generated\q'); SignToolPath = 'X:\SignTool\signtool.exe'
      }
      Mock Resolve-ApplicationReleaseSignTool { [pscustomobject]@{ Path = 'X:\SignTool\signtool.exe'; Version = 'test'; Sha256 = 'test' } }
      { Invoke-ApplicationBuildMasterStage @params -WhatIf } | Should -Throw '*pass -WorktreeId explicitly*'
      { Invoke-ApplicationBuildMasterStage @params -WorktreeId 'sprint0016-ace' -WhatIf } | Should -Not -Throw
    } finally { Remove-StageFixture -Path $tmp }
  }
}

Describe 'Database bytes are admitted before the immutable application boundary' -Tag 'Admission1729' {
  BeforeAll {
    $bindingText = [regex]::Match($script:RunnerText, '(?s)# 4\. Bind the admitted database bytes[^\r\n]*(?:\r\n|\n|\r)(?<body>.*?)# 4b\. Bundle').Groups['body'].Value
    if (-not $bindingText) { throw 'Expected the production prearchive binding block.' }
    $script:DatabaseBindingFragment = [scriptblock]::Create($bindingText)
    # Exercise the production sequence through both signing call sites with only the
    # signing body substituted. Package parsing and the decision order are untouched.
    $timing = [regex]::Match($script:RunnerText, '(?ms)^    \$verifyDatabaseBeforeSigning = .*?(?=^    \$outputRoot = )').Value
    $signerBody = [regex]::Match($timing, '(?ms)^    \$signRelease = \{.*?^    \}').Value
    if (-not $timing -or -not $signerBody) { throw 'Expected the production signing and database verification sequence.' }
    $script:DatabaseSigningFragment = [scriptblock]::Create(
      $timing.Replace($signerBody, '    $signRelease = { Set-AuthenticodeFileSignature }'))
    $parametersText = [regex]::Match($script:RunnerText, '(?s)(\$databaseReference = @\{.*?)(?=    switch \(\$contract.BundleEntryPointKind\))').Groups[1].Value
    if (-not $parametersText) { throw 'Expected the production manifest and bundle parameter block.' }
    $script:DatabaseParametersFragment = [scriptblock]::Create($parametersText)
    $contextText = [regex]::Match($script:RunnerText, '(?s)(\$contextDatabaseReference = \$databaseReference.Clone\(\).*?)(?=    \$context =)').Groups[1].Value
    if (-not $contextText) { throw 'Expected the production outer-context reference block.' }
    $script:DatabaseContextFragment = [scriptblock]::Create($contextText)
    function Get-ApplicationReleaseDatabaseAdmission { param($ProductId, $DatabasePackagePinnedVersion, $ReleaseVersion) $script:dbAdmission }
    function Get-SecretATAP { param($SecretName, $SecretStoreType) throw 'Unmocked secret resolution prohibited.' }
    function Set-AuthenticodeFileSignature { throw 'Unmocked signing prohibited.' }
    function Invoke-DatabaseBoundaryFixture {
      # Execute the actual parser/binding and parameter code, with no production bundler loaded.
      $ProductId = 'AceCommander'; $DatabasePackageId = 'ATAPUtilities.Database'
      $DatabasePackagePinnedVersion = '0.1.19-Sprint.1'; $DatabasePackageCompatibleVersionRange = '[0.1.19-Sprint.1]'
      $DatabasePackageLifecycleCeiling = 'database-experimental'
      if ($script:dbProduction) {
        $DatabasePackagePinnedVersion = '0.1.20'; $DatabasePackageCompatibleVersionRange = '[0.1.20]'
        $DatabasePackageLifecycleCeiling = 'database-stable'
      }
      if ($script:dbDatabase036) {
        $DatabasePackagePinnedVersion = '0.1.36'; $DatabasePackageCompatibleVersionRange = '[0.1.36]'
        $DatabasePackageLifecycleCeiling = 'database-experimental'
      }
      $isCommander020 = $script:dbSuccessor
      $ReleaseVersion = '0.1.12'
      if ($script:dbDatabase037) {
        $DatabasePackagePinnedVersion = '0.1.37'; $DatabasePackageCompatibleVersionRange = '[0.1.37]'
        $ReleaseVersion = if ($isCommander020) { '0.1.20' } else { '0.1.19' }
        if ($isCommander020) { $DatabasePackageLifecycleCeiling = 'database-production' }
      }
      if ($script:dbDatabase044) {
        $DatabasePackagePinnedVersion = $script:dbAdmission.PinnedVersion
        $DatabasePackageCompatibleVersionRange = "[$DatabasePackagePinnedVersion]"
        $DatabasePackageLifecycleCeiling = 'database-production'
        $ReleaseVersion = if ($script:dbCommander044Release) { $script:dbCommander044Release } else { '0.1.29' }
      }
      if ($script:dbDatabase043) {
        $DatabasePackagePinnedVersion = '0.1.43'; $DatabasePackageCompatibleVersionRange = '[0.1.43]'
        $DatabasePackageLifecycleCeiling = 'database-production'; $ReleaseVersion = '0.1.23'
      }
      if ($script:dbVariant -eq 'WrongRange') { $DatabasePackageCompatibleVersionRange = '[0.1.20,0.1.21)' }
      if ($script:dbVariant -eq 'WrongLifecycle') { $DatabasePackageLifecycleCeiling = 'database-experimental' }
      if ($script:dbVariant -eq 'WrongReferenceId') { $DatabasePackageId = 'Other.Database' }
      if ($script:dbVariant -eq 'WrongReference') { $DatabasePackagePinnedVersion = '0.1.6' }
      if ($script:dbVariant -eq 'RetiredReference') {
        $DatabasePackagePinnedVersion = '0.1.18-Sprint.1'
        $DatabasePackageCompatibleVersionRange = '[0.1.18-Sprint.1]'
      }
      $ProGetUrl = 'https://example.invalid'; $ProGetApiKeySecretName = 'SYNTHETIC.KEY'
      $buildEvidence = $script:dbFixture; $fn = 'fixture'; $mn = 'fixture'
      if ($script:dbDatabase037 -or $script:dbDatabase043 -or $script:dbDatabase044) { . $script:DatabaseSigningFragment }
      else { . $script:DatabaseBindingFragment }
      $SourcePath = 'synthetic-source'; $buildToolingRoot = 'synthetic-tooling'; $signedRoot = 'synthetic-signed'; $outputRoot = 'synthetic-output'
      $sourceCommit = 'synthetic'; $SourceTag = 'synthetic'; $Branch = 'synthetic'
      $ReleaseNotes = 'synthetic'; $ExpectedTestsPassed = 1; $ConversationId = 'synthetic'
      $inventoryPath = 'synthetic'; $inventorySha = 'synthetic'; $provenancePath = 'synthetic'
      . $script:DatabaseParametersFragment
      # Sentinels represent effects after the real binding block; static ordering below also
      # checks the actual production dispatch/upload positions, independently of this harness.
      $script:dbEvents.Add('bundler'); $script:dbBundlerCalls++
      $script:dbEvents.Add('archive'); $script:dbArchiveCalls++
      $script:dbEvents.Add('upload'); $script:dbUploadCalls++
      . $script:DatabaseContextFragment
      [pscustomobject]@{ Reference = $databaseReference; Parameters = $bundleParameters; ContextReference = $contextDatabaseReference; Ceiling = $applicationCeiling }
    }
    function Write-DatabaseFixturePackage {
      param($Path, $Id, $Version, $EntryName = 'ATAPUtilities.Database.nuspec')
      $zip = [IO.Compression.ZipFile]::Open($Path, [IO.Compression.ZipArchiveMode]::Create)
      try {
        $entry = $zip.CreateEntry($EntryName)
        $writer = [IO.StreamWriter]::new($entry.Open())
        try { $writer.Write('<package xmlns="http://schemas.microsoft.com/packaging/2013/05/nuspec.xsd"><metadata><id>' + $Id + '</id><version>' + $Version + '</version></metadata></package>') }
        finally { $writer.Dispose() }
      } finally { $zip.Dispose() }
    }
    function Set-ProductionDatabaseFixture {
      $script:dbProduction = $true
      Remove-Item -LiteralPath $script:dbPackage -Force
      Write-DatabaseFixturePackage $script:dbPackage 'ATAPUtilities.Database' '0.1.20'
      $script:dbAdmission = [pscustomobject]@{ Id='ATAPUtilities.Database'; PinnedVersion='0.1.20'; CompatibleVersionRange='[0.1.20]'; LifecycleCeiling='database-stable'; Feed='database-stable'; NupkgSha256='33850F533FA266705EC017778BD45A35E9067CC57860E798139992C3C674CFF7' }
    }
    function Set-Database037Fixture {
      param([switch]$Successor)
      $script:dbDatabase037 = $true
      $script:dbSuccessor = [bool]$Successor
      Remove-Item -LiteralPath $script:dbPackage -Force
      Write-DatabaseFixturePackage $script:dbPackage 'ATAPUtilities.Database' '0.1.37'
      $script:dbAdmission = [pscustomobject]@{
        Id = 'ATAPUtilities.Database'; PinnedVersion = '0.1.37'; CompatibleVersionRange = '[0.1.37]'
        LifecycleCeiling = 'database-experimental'; Feed = 'database-experimental'
        NupkgSha256 = '844355FA8A75FC515FBDF040365DD79A0F3D16F8E2BDD766B135717F049B0C36'
      }
      if ($Successor) {
        $script:dbAdmission.LifecycleCeiling = 'database-production'
        $script:dbAdmission.Feed = 'database-stable'
      }
    }
    function Set-Database044Fixture {
      param([string]$Database = '0.1.44')
      $script:dbDatabase044 = $true
      Remove-Item -LiteralPath $script:dbPackage -Force
      Write-DatabaseFixturePackage $script:dbPackage 'ATAPUtilities.Database' $Database
      $fixtureHash = if ($Database -ceq '0.1.45') { '79FEB3E2E45C9838E4789D9D08DAD8BB259266E5307EF3362A9D37852826AF04' } else { 'DEEE8CC9A9441F5BC1E44677D73B48DFE8F5BB354545821E4DB8C1CA062B6C24' }
      $script:dbAdmission = [pscustomobject]@{
        Id = 'ATAPUtilities.Database'; PinnedVersion = $Database; CompatibleVersionRange = "[$Database]"
        LifecycleCeiling = 'database-production'; Feed = 'database-experimental'
        NupkgSha256 = $fixtureHash
      }
    }
    function Set-Database043Fixture {
      # AceCommander 0.1.23 binds database 0.1.43 from its Experimental origin feed with a Production ceiling.
      $script:dbDatabase043 = $true
      Remove-Item -LiteralPath $script:dbPackage -Force
      Write-DatabaseFixturePackage $script:dbPackage 'ATAPUtilities.Database' '0.1.43'
      $script:dbAdmission = [pscustomobject]@{
        Id = 'ATAPUtilities.Database'; PinnedVersion = '0.1.43'; CompatibleVersionRange = '[0.1.43]'
        LifecycleCeiling = 'database-production'; Feed = 'database-experimental'
        NupkgSha256 = 'E51B80DA3F003BBC5DF1865EA7F0994C9410616BD165B379DDE3E74107CAC0C2'
      }
    }
    function Set-Database036Fixture {
      # B1: AceCommander 0.1.18 binds the Experimental database 0.1.36 (carries V00043).
      $script:dbDatabase036 = $true
      Remove-Item -LiteralPath $script:dbPackage -Force
      Write-DatabaseFixturePackage $script:dbPackage 'ATAPUtilities.Database' '0.1.36'
      $script:dbAdmission = [pscustomobject]@{ Id='ATAPUtilities.Database'; PinnedVersion='0.1.36'; CompatibleVersionRange='[0.1.36]'; LifecycleCeiling='database-experimental'; Feed='database-experimental'; NupkgSha256='CA2AAE9F2391C3D30A12F251FD0022FA3CC14B06D742111269B3E9E68775BF6B' }
    }
  }
  BeforeEach {
    $script:dbFixture = Join-Path $script:FixtureRoot ('database_' + [guid]::NewGuid().ToString('N'))
    $null = New-Item -ItemType Directory -Path $script:dbFixture -Force
    $script:dbPackage = Join-Path $script:dbFixture 'synthetic.nupkg'
    Write-DatabaseFixturePackage $script:dbPackage 'ATAPUtilities.Database' '0.1.19-Sprint.1'
    $script:dbAdmission = [pscustomobject]@{ Id = 'ATAPUtilities.Database'; PinnedVersion = '0.1.19-Sprint.1'; CompatibleVersionRange = '[0.1.19-Sprint.1]'; LifecycleCeiling = 'database-experimental'; Feed = 'database-experimental'; NupkgSha256 = 'BA6ACB51DA41103D52A99C676096E9F1A35BBD1C9A4016F99633D96CE7828A2D' }
    $script:dbProduction = $false; $script:dbDatabase036 = $false; $script:dbDatabase037 = $false
    $script:dbSuccessor = $false; $script:dbDatabase043 = $false; $script:dbDatabase044 = $false; $script:dbCommander044Release = $null
    $script:dbVariant = ''; $script:dbEvents = [Collections.Generic.List[string]]::new()
    $script:dbBundlerCalls = 0; $script:dbArchiveCalls = 0; $script:dbUploadCalls = 0
    Mock Get-ApplicationReleaseDatabaseAdmission { $script:dbAdmission }
    Mock Get-SecretATAP { 'SYNTHETIC-NOT-A-CREDENTIAL' }
    Mock Set-AuthenticodeFileSignature { $script:dbEvents.Add('sign') }
    Mock Invoke-WebRequest {
      $script:dbEvents.Add('download')
      $Uri | Should -BeExactly "https://example.invalid/nuget/$($script:dbAdmission.Feed)/v3/flatcontainer/ataputilities.database/$($script:dbAdmission.PinnedVersion)/ataputilities.database.$($script:dbAdmission.PinnedVersion).nupkg"
      if ($script:dbVariant -ne 'MissingPackage') { Copy-Item -LiteralPath $script:dbPackage -Destination $OutFile -Force }
    }
    Mock Get-FileHash {
      $script:dbEvents.Add('hash')
      if (-not [IO.File]::Exists($LiteralPath)) { throw 'Synthetic package missing.' }
      $hash = switch ($script:dbVariant) {
        'WrongBytes' { [Convert]::ToHexString([Security.Cryptography.SHA256]::HashData([IO.File]::ReadAllBytes($LiteralPath))) }
        'WrongHash' { 'A' * 64 }
        default { $script:dbAdmission.NupkgSha256 }
      }
      [pscustomobject]@{ Hash = $hash }
    } -ParameterFilter { $LiteralPath -eq (Join-Path $script:dbFixture 'database-reference.nupkg') }
    # Positive anchor must reach all three boundary sentinels before each mutation.
    $baseline = Invoke-DatabaseBoundaryFixture
    $baseline.Ceiling | Should -BeExactly 'Experimental'
    $script:dbBundlerCalls | Should -Be 1; $script:dbArchiveCalls | Should -Be 1; $script:dbUploadCalls | Should -Be 1
    Remove-Item -LiteralPath (Join-Path $script:dbFixture 'database-reference.nupkg') -Force
    $script:dbEvents.Clear(); $script:dbBundlerCalls = 0; $script:dbArchiveCalls = 0; $script:dbUploadCalls = 0
  }
  AfterEach { Remove-StageFixture -Path $script:dbFixture }

  It 'checks 037 feed bytes and the root nuspec before signing 0.1.19 with an Experimental ceiling' {
    Set-Database037Fixture
    $actual = Invoke-DatabaseBoundaryFixture
    $actual.Parameters.Version | Should -BeExactly '0.1.19'
    $actual.Parameters.CeilingTier | Should -BeExactly 'Experimental'
    $actual.ContextReference.pinnedVersion | Should -BeExactly '0.1.37'
    $actual.ContextReference.compatibleVersionRange | Should -BeExactly '[0.1.37]'
    $actual.ContextReference.lifecycleCeiling | Should -BeExactly 'database-experimental'
    $actual.ContextReference.feed | Should -BeExactly 'database-experimental'
    $actual.ContextReference.nupkgSha256 | Should -BeExactly $script:dbAdmission.NupkgSha256.ToLowerInvariant()
    ($script:dbEvents -join ',') | Should -BeExactly 'download,hash,sign,bundler,archive,upload'
    Should -Invoke Set-AuthenticodeFileSignature -Times 1 -Exactly
  }

  It 'verifies stable 0.1.37 bytes and nuspec before the 0.1.20 signing, bundle, and upload boundaries' {
    Set-Database037Fixture -Successor
    $actual = Invoke-DatabaseBoundaryFixture
    $actual.Parameters.Version | Should -BeExactly '0.1.20'
    $actual.Parameters.CeilingTier | Should -BeExactly 'Production'
    $actual.Reference.lifecycleCeiling | Should -BeExactly 'database-production'
    $actual.Reference.ContainsKey('feed') | Should -BeFalse
    $actual.ContextReference.feed | Should -BeExactly 'database-stable'
    $actual.ContextReference.nupkgSha256 | Should -BeExactly $script:dbAdmission.NupkgSha256.ToLowerInvariant()
    ($script:dbEvents -join ',') | Should -BeExactly 'download,hash,sign,bundler,archive,upload'
    Should -Invoke Get-ApplicationReleaseDatabaseAdmission -Times 1 -Exactly -ParameterFilter {
      $ReleaseVersion -ceq '0.1.20' -and $DatabasePackagePinnedVersion -ceq '0.1.37'
    }
    Should -Invoke Set-AuthenticodeFileSignature -Times 1 -Exactly
  }

  It 'verifies Experimental-origin 0.1.43 bytes and nuspec before the 0.1.23 signing, bundle, and upload boundaries' {
    Set-Database043Fixture
    $actual = Invoke-DatabaseBoundaryFixture
    $actual.Parameters.Version | Should -BeExactly '0.1.23'
    $actual.Parameters.CeilingTier | Should -BeExactly 'Production'
    $actual.Reference.pinnedVersion | Should -BeExactly '0.1.43'
    $actual.Reference.compatibleVersionRange | Should -BeExactly '[0.1.43]'
    $actual.Reference.lifecycleCeiling | Should -BeExactly 'database-production'
    $actual.Reference.ContainsKey('feed') | Should -BeFalse
    $actual.ContextReference.feed | Should -BeExactly 'database-experimental'
    $actual.ContextReference.nupkgSha256 | Should -BeExactly $script:dbAdmission.NupkgSha256.ToLowerInvariant()
    ($script:dbEvents -join ',') | Should -BeExactly 'download,hash,sign,bundler,archive,upload'
    Should -Invoke Get-ApplicationReleaseDatabaseAdmission -Times 1 -Exactly -ParameterFilter {
      $ReleaseVersion -ceq '0.1.23' -and $DatabasePackagePinnedVersion -ceq '0.1.43'
    }
    Should -Invoke Set-AuthenticodeFileSignature -Times 1 -Exactly
  }

  It 'verifies Experimental-origin admitted database bytes and nuspec before the <_> signing, bundle, and upload boundaries' -ForEach @('0.1.29', '0.1.30', '0.1.31', '0.1.32', '0.1.33', '0.1.34', '0.1.35', '0.1.36', '0.1.37', '0.1.38', '0.1.39', '0.1.40') {
    $expectedDatabaseVersion = if ($_ -ceq '0.1.40') { '0.1.50' } elseif ($_ -ceq '0.1.39') { '0.1.49' } elseif ($_ -ceq '0.1.38') { '0.1.47' } elseif ($_ -ceq '0.1.37') { '0.1.46' } elseif ($_ -ceq '0.1.36') { '0.1.45' } else { '0.1.44' }
    Set-Database044Fixture -Database $expectedDatabaseVersion
    $script:dbCommander044Release = $_
    $actual = Invoke-DatabaseBoundaryFixture
    $script:dbCommander044Release = $null
    $actual.Parameters.Version | Should -BeExactly $_
    $actual.Parameters.CeilingTier | Should -BeExactly 'Production'
    $actual.Reference.pinnedVersion | Should -BeExactly $expectedDatabaseVersion
    $actual.Reference.compatibleVersionRange | Should -BeExactly "[$expectedDatabaseVersion]"
    $actual.Reference.lifecycleCeiling | Should -BeExactly 'database-production'
    $actual.ContextReference.feed | Should -BeExactly 'database-experimental'
    $actual.ContextReference.nupkgSha256 | Should -BeExactly $script:dbAdmission.NupkgSha256.ToLowerInvariant()
    ($script:dbEvents -join ',') | Should -BeExactly 'download,hash,sign,bundler,archive,upload'
    Should -Invoke Set-AuthenticodeFileSignature -Times 1 -Exactly
  }

  It 'refuses corrupt 0.1.45 input <Variant> before 0.1.36 signing or packaging' -ForEach @(
    @{ Variant = 'WrongBytes'; Message = '*package hash disagrees*' },
    @{ Variant = 'WrongNuspec'; Message = '*package identity/version disagrees*' },
    @{ Variant = 'WrongFeed'; Message = '*exact source-adopted Production database 0.1.45 admission*' }
  ) {
    Set-Database044Fixture -Database '0.1.45'
    $script:dbCommander044Release = '0.1.36'
    $script:dbVariant = $Variant
    if ($Variant -ceq 'WrongNuspec') {
      Remove-Item -LiteralPath $script:dbPackage -Force
      Write-DatabaseFixturePackage $script:dbPackage 'ATAPUtilities.Database' '0.1.44'
    }
    if ($Variant -ceq 'WrongFeed') { $script:dbAdmission.Feed = 'database-qa' }
    { Invoke-DatabaseBoundaryFixture } | Should -Throw -ExpectedMessage $Message
    Should -Invoke Set-AuthenticodeFileSignature -Times 0 -Exactly
    $script:dbEvents | Should -Not -Contain 'bundler'
    $script:dbEvents | Should -Not -Contain 'upload'
  }
  It 'refuses 0.1.29 with bad 0.1.44 package or admission <Variant> before signing or further effects' -ForEach @(
    @{ Variant = 'WrongBytes'; Message = '*package hash disagrees*' },
    @{ Variant = 'WrongNuspec'; Message = '*package identity/version disagrees*' },
    @{ Variant = 'WrongFeed'; Message = '*exact source-adopted Production database 0.1.44 admission*' },
    @{ Variant = 'WrongAdmissionHash'; Message = '*exact source-adopted Production database 0.1.44 admission*' },
    @{ Variant = 'PendingToken'; Message = '*exact source-adopted Production database 0.1.44 admission*' }
  ) {
    Set-Database044Fixture
    $script:dbVariant = $Variant
    if ($Variant -ceq 'WrongNuspec') {
      Remove-Item -LiteralPath $script:dbPackage -Force
      Write-DatabaseFixturePackage $script:dbPackage 'ATAPUtilities.Database' '0.1.43'
    }
    if ($Variant -ceq 'WrongFeed') { $script:dbAdmission.Feed = 'database-stable' }
    if ($Variant -ceq 'WrongAdmissionHash') { $script:dbAdmission.NupkgSha256 = 'E51B80DA3F003BBC5DF1865EA7F0994C9410616BD165B379DDE3E74107CAC0C2' }
    if ($Variant -ceq 'PendingToken') { $script:dbAdmission.NupkgSha256 = 'PENDING_' + 'VERIFIED_0_1_44_DATABASE_SHA256' }
    { Invoke-DatabaseBoundaryFixture } | Should -Throw -ExpectedMessage $Message
    Should -Invoke Set-AuthenticodeFileSignature -Times 0 -Exactly
    $script:dbBundlerCalls | Should -Be 0
    $script:dbArchiveCalls | Should -Be 0
  }

  It 'refuses 0.1.23 with bad 0.1.43 package or admission <Variant> before signing or further effects' -ForEach @(
    @{ Variant = 'WrongBytes'; Message = '*package hash disagrees*' },
    @{ Variant = 'WrongNuspec'; Message = '*package identity/version disagrees*' },
    @{ Variant = 'WrongFeed'; Message = '*exact source-adopted Production database 0.1.43 admission*' },
    @{ Variant = 'WrongAdmissionCeiling'; Message = '*outside the admitted application release pin*' },
    @{ Variant = 'WrongAdmissionHash'; Message = '*exact source-adopted Production database 0.1.43 admission*' }
  ) {
    Set-Database043Fixture
    $script:dbVariant = $Variant
    if ($Variant -ceq 'WrongNuspec') {
      Remove-Item -LiteralPath $script:dbPackage -Force
      Write-DatabaseFixturePackage $script:dbPackage 'ATAPUtilities.Database' '0.1.37'
    }
    if ($Variant -ceq 'WrongFeed') { $script:dbAdmission.Feed = 'database-stable' }
    if ($Variant -ceq 'WrongAdmissionCeiling') { $script:dbAdmission.LifecycleCeiling = 'database-experimental' }
    if ($Variant -ceq 'WrongAdmissionHash') { $script:dbAdmission.NupkgSha256 = '844355FA8A75FC515FBDF040365DD79A0F3D16F8E2BDD766B135717F049B0C36' }
    { Invoke-DatabaseBoundaryFixture } | Should -Throw -ExpectedMessage $Message
    Should -Invoke Set-AuthenticodeFileSignature -Times 0 -Exactly
    $script:dbBundlerCalls | Should -Be 0
    $script:dbArchiveCalls | Should -Be 0
    $script:dbUploadCalls | Should -Be 0
  }

  It 'refuses 0.1.20 with bad stable package <Variant> before signing or further effects' -ForEach @(
    @{ Variant = 'WrongBytes'; Message = '*package hash disagrees*' },
    @{ Variant = 'WrongNuspec'; Message = '*package identity/version disagrees*' },
    @{ Variant = 'WrongFeed'; Message = '*exact source-adopted Production 0.1.37*' }
  ) {
    Set-Database037Fixture -Successor
    $script:dbVariant = $Variant
    if ($Variant -ceq 'WrongNuspec') {
      Remove-Item -LiteralPath $script:dbPackage -Force
      Write-DatabaseFixturePackage $script:dbPackage 'ATAPUtilities.Database' '0.1.36'
    }
    if ($Variant -ceq 'WrongFeed') { $script:dbAdmission.Feed = 'database-experimental' }
    { Invoke-DatabaseBoundaryFixture } | Should -Throw -ExpectedMessage $Message
    Should -Invoke Set-AuthenticodeFileSignature -Times 0 -Exactly
    $script:dbBundlerCalls | Should -Be 0
    $script:dbArchiveCalls | Should -Be 0
    $script:dbUploadCalls | Should -Be 0
  }

  It 'refuses 037 <Variant> with zero signing, bundle, or upload effects' -ForEach @(
    @{ Variant = 'WrongBytes'; Message = '*package hash disagrees*' },
    @{ Variant = 'WrongNuspecId'; Message = '*package identity/version disagrees*' },
    @{ Variant = 'WrongNuspecVersion'; Message = '*package identity/version disagrees*' },
    @{ Variant = 'NestedNuspec'; Message = '*exactly one root nuspec*' },
    @{ Variant = 'WrongAdmissionHash'; Message = '*exact source-adopted Experimental 0.1.37*' }
  ) {
    Set-Database037Fixture
    $script:dbVariant = $Variant
    switch ($Variant) {
      'WrongNuspecId' {
        Remove-Item -LiteralPath $script:dbPackage -Force
        Write-DatabaseFixturePackage $script:dbPackage 'Other.Database' '0.1.37'
      }
      'WrongNuspecVersion' {
        Remove-Item -LiteralPath $script:dbPackage -Force
        Write-DatabaseFixturePackage $script:dbPackage 'ATAPUtilities.Database' '0.1.36'
      }
      'NestedNuspec' {
        Remove-Item -LiteralPath $script:dbPackage -Force
        Write-DatabaseFixturePackage $script:dbPackage 'ATAPUtilities.Database' '0.1.37' 'content/ATAPUtilities.Database.nuspec'
      }
      'WrongAdmissionHash' { $script:dbAdmission.NupkgSha256 = 'B' * 64 }
    }
    { Invoke-DatabaseBoundaryFixture } | Should -Throw -ExpectedMessage $Message
    Should -Invoke Set-AuthenticodeFileSignature -Times 0 -Exactly
    $script:dbBundlerCalls | Should -Be 0
    $script:dbArchiveCalls | Should -Be 0
    $script:dbUploadCalls | Should -Be 0
  }

  It 'binds exact 036 Experimental bytes and keeps an Experimental ceiling (B1, AceCommander 0.1.18)' {
    Set-Database036Fixture
    $actual = Invoke-DatabaseBoundaryFixture
    $actual.Ceiling | Should -BeExactly 'Experimental'
    $actual.Parameters.CeilingTier | Should -BeExactly 'Experimental'
    $actual.ContextReference.pinnedVersion | Should -BeExactly '0.1.36'
    $actual.ContextReference.feed | Should -BeExactly 'database-experimental'
    $actual.ContextReference.nupkgSha256 | Should -BeExactly 'ca2aae9f2391c3d30a12f251fd0022fa3cc14b06d742111269b3e9e68775bf6b'
    ($script:dbEvents -join ',') | Should -BeExactly 'download,hash,bundler,archive,upload'
    Should -Invoke Get-ApplicationReleaseDatabaseAdmission -Times 1 -Exactly -ParameterFilter { $ProductId -ceq 'AceCommander' -and $DatabasePackagePinnedVersion -ceq '0.1.36' }
  }
  It 'refuses 036 database variant <Variant> before bundle/archive/upload' -ForEach @(
    @{Variant='OtherAdmissionHash'}, @{Variant='WrongHash'}, @{Variant='WrongRange'}, @{Variant='StableFeed'}, @{Variant='WrongVersion'}
  ) {
    Set-Database036Fixture
    if ($Variant -eq 'OtherAdmissionHash') { $script:dbAdmission.NupkgSha256 = 'B' * 64 }
    elseif ($Variant -eq 'StableFeed') { $script:dbAdmission.Feed = 'database-stable'; $script:dbAdmission.LifecycleCeiling = 'database-stable' }
    elseif ($Variant -eq 'WrongVersion') {
      Remove-Item -LiteralPath $script:dbPackage -Force
      Write-DatabaseFixturePackage $script:dbPackage 'ATAPUtilities.Database' '0.1.35'
    }
    else { $script:dbVariant = $Variant }
    { Invoke-DatabaseBoundaryFixture } | Should -Throw
    $script:dbBundlerCalls | Should -Be 0; $script:dbArchiveCalls | Should -Be 0; $script:dbUploadCalls | Should -Be 0
  }
  It 'binds exact 020 stable bytes and passes a Production ceiling to the bundler and context' {
    Set-ProductionDatabaseFixture
    $actual = Invoke-DatabaseBoundaryFixture
    $actual.Ceiling | Should -BeExactly 'Production'
    $actual.Parameters.CeilingTier | Should -BeExactly 'Production'
    $actual.ContextReference.pinnedVersion | Should -BeExactly '0.1.20'
    $actual.ContextReference.feed | Should -BeExactly 'database-stable'
    $actual.ContextReference.nupkgSha256 | Should -BeExactly $script:dbAdmission.NupkgSha256.ToLowerInvariant()
    ($script:dbEvents -join ',') | Should -BeExactly 'download,hash,bundler,archive,upload'
    Should -Invoke Get-ApplicationReleaseDatabaseAdmission -Times 1 -Exactly -ParameterFilter { $ProductId -ceq 'AceCommander' -and $DatabasePackagePinnedVersion -ceq '0.1.20' }
  }
  It 'refuses Production database variant <Variant> before bundle/archive/upload' -ForEach @(
    @{Variant='WrongRange'}, @{Variant='WrongLifecycle'}, @{Variant='WrongReferenceId'},
    @{Variant='MissingAdmissionHash'}, @{Variant='WrongHash'}, @{Variant='MissingPackage'},
    @{Variant='WrongFeed'}, @{Variant='WrongIdentity'}, @{Variant='WrongVersion'}
  ) {
    Set-ProductionDatabaseFixture
    $script:dbVariant = $Variant
    if ($Variant -eq 'MissingAdmissionHash') { $script:dbAdmission.NupkgSha256 = $null }
    if ($Variant -eq 'WrongFeed') { $script:dbAdmission.Feed = 'database-experimental' }
    if ($Variant -in @('WrongIdentity','WrongVersion')) {
      Remove-Item -LiteralPath $script:dbPackage -Force
      $id = if ($Variant -eq 'WrongIdentity') { 'Other.Database' } else { 'ATAPUtilities.Database' }
      $version = if ($Variant -eq 'WrongVersion') { '0.1.19-Sprint.1' } else { '0.1.20' }
      Write-DatabaseFixturePackage $script:dbPackage $id $version
    }
    { Invoke-DatabaseBoundaryFixture } | Should -Throw
    $script:dbBundlerCalls | Should -Be 0; $script:dbArchiveCalls | Should -Be 0; $script:dbUploadCalls | Should -Be 0
  }
  It 'binds before bundle/archive/upload and keeps the manifest reference closed' {
    $actual = Invoke-DatabaseBoundaryFixture
    ($script:dbEvents -join ',') | Should -BeExactly 'download,hash,bundler,archive,upload'
    (@($actual.Parameters.DatabasePackageReference.Keys | Sort-Object) -join ',') | Should -BeExactly 'compatibleVersionRange,id,lifecycleCeiling,pinnedVersion'
    $actual.Reference.Count | Should -Be 4
    $actual.Parameters.CeilingTier | Should -BeExactly 'Experimental'; $actual.Ceiling | Should -BeExactly 'Experimental'
    $actual.ContextReference.feed | Should -BeExactly 'database-experimental'
    $actual.ContextReference.nupkgSha256 | Should -BeExactly $script:dbAdmission.NupkgSha256.ToLowerInvariant()
    $actual.ContextReference.Count | Should -Be 6
    [object]::ReferenceEquals($actual.Reference, $actual.ContextReference) | Should -BeFalse
  }
  It 'refuses <Variant> with zero bundler/archive/upload effects' -ForEach @(
    @{ Variant = 'WrongReference' }, @{ Variant = 'MissingAdmissionHash' }, @{ Variant = 'WrongHash' },
    @{ Variant = 'MissingPackage' }, @{ Variant = 'WrongIdentity' }, @{ Variant = 'WrongVersion' },
    @{ Variant = 'RetiredReference' }) {
    param($Variant)
    $script:dbVariant = $Variant
    if ($Variant -eq 'MissingAdmissionHash') { $script:dbAdmission.NupkgSha256 = $null }
    if ($Variant -in @('WrongIdentity', 'WrongVersion')) {
      Remove-Item -LiteralPath $script:dbPackage -Force
      $id = if ($Variant -eq 'WrongIdentity') { 'Other.Database' } else { 'ATAPUtilities.Database' }
      $version = if ($Variant -eq 'WrongVersion') { '0.1.6' } else { '0.1.19-Sprint.1' }
      Write-DatabaseFixturePackage $script:dbPackage $id $version
    }
    { Invoke-DatabaseBoundaryFixture } | Should -Throw
    $script:dbBundlerCalls | Should -Be 0; $script:dbArchiveCalls | Should -Be 0; $script:dbUploadCalls | Should -Be 0
  }
  It 'places actual production binding before bundle dispatch and upload with no late first binding' {
    $script:RunnerText.IndexOf('$databasePackageSha =') | Should -BeLessThan $script:RunnerText.IndexOf('switch ($contract.BundleEntryPointKind)')
    $script:RunnerText.IndexOf('$spec.Load($specReader)') | Should -BeLessThan $script:RunnerText.IndexOf('switch ($contract.BundleEntryPointKind)')
    $script:RunnerText.IndexOf('$spec.Load($specReader)') | Should -BeLessThan $script:RunnerText.IndexOf('Invoke-RestMethod -Uri "$baseUrl/upack/$ExperimentalFeed/upload"')
    ([regex]::Matches($script:RunnerText, 'Invoke-WebRequest -Uri \$databasePackageUrl')).Count | Should -Be 1
    $script:RunnerText | Should -Match 'databasePackageReference = \$contextDatabaseReference; ceilingTier = \$applicationCeiling'
    $script:RunnerText | Should -Match '\$applicationCeiling = ''Production'''
  }
}

Describe 'AceCommander release and Experimental database pairing gate (B1)' -Tag 'Admission1729' {
  BeforeAll {
    $gateText = [regex]::Match($script:RunnerText, '(?s)(    # Bind the Commander 0.1.37 releases to their exact database routes before effects\..*?)(?=    \$contract = Get-ApplicationReleaseAuthenticodeContract)').Groups[1].Value
    if (-not $gateText) { throw 'Expected the production release/database pairing gate.' }
    $script:PairingGate = [scriptblock]::Create($gateText)
    function Invoke-PairingGate {
      param($ProductId, $ReleaseVersion, $DatabasePackagePinnedVersion,
        $Stage = 'Build', $ExperimentalFeed = 'releasebundle-experimental',
        $DatabasePackageId = 'ATAPUtilities.Database', $DatabasePackageCompatibleVersionRange = '[0.1.37]',
        $DatabasePackageLifecycleCeiling = 'database-experimental')
      . $script:PairingGate
      'admitted'
    }
  }
  It 'admits <Product> <Release> with database <Database> on the Experimental Build route' -ForEach @(
    @{ Product = 'AceCommander'; Release = '0.1.18'; Database = '0.1.36' },
    @{ Product = 'AceCommander'; Release = '0.1.16'; Database = '0.1.28' },
    @{ Product = 'AceCommander'; Release = '0.1.17'; Database = '0.1.28' },
    @{ Product = 'AceCommander'; Release = '0.1.15'; Database = '0.1.27' },
    @{ Product = 'AceCommander'; Release = '0.1.19'; Database = '0.1.37' },
    @{ Product = 'AceCommander'; Release = '0.1.20'; Database = '0.1.37'; Ceiling = 'database-production' },
    @{ Product = 'AceCommander'; Release = '0.1.12'; Database = '0.1.19-Sprint.1' },
    @{ Product = 'AceOutpost'; Release = '0.1.18'; Database = '0.1.17' }
  ) {
    $ceiling = if ($Release -ceq '0.1.20') { 'database-production' } else { 'database-experimental' }
    Invoke-PairingGate -ProductId $Product -ReleaseVersion $Release -DatabasePackagePinnedVersion $Database -DatabasePackageLifecycleCeiling $ceiling |
      Should -BeExactly 'admitted'
  }
  It 'refuses <Product> <Release> with database <Database>: <Reason>' -ForEach @(
    @{ Product = 'AceCommander'; Release = '0.1.18'; Database = '0.1.28'; Reason = 'release 0.1.18 needs 0.1.36' },
    @{ Product = 'AceCommander'; Release = '0.1.18'; Database = '0.1.35'; Reason = 'release 0.1.18 needs 0.1.36' },
    @{ Product = 'AceCommander'; Release = '0.1.17'; Database = '0.1.36'; Reason = '0.1.17 stays with 0.1.28' },
    @{ Product = 'AceCommander'; Release = '0.1.16'; Database = '0.1.36'; Reason = '0.1.16 stays with 0.1.28' },
    @{ Product = 'AceCommander'; Release = '0.1.19'; Database = '0.1.36'; Reason = '0.1.36 admits only 0.1.18' },
    @{ Product = 'AceCommander'; Release = '0.1.18+abc'; Database = '0.1.36'; Reason = 'exact release version only' },
    @{ Product = 'AceOutpost'; Release = '0.1.18'; Database = '0.1.36'; Reason = '0.1.36 is Commander only' },
    @{ Product = 'AceOutpost'; Release = '0.1.19'; Database = '0.1.37'; Reason = '0.1.37 is Commander only' },
    @{ Product = 'AceCommander'; Release = '0.1.21'; Database = '0.1.37'; Reason = '0.1.37 requires an admitted release' },
    @{ Product = 'AceCommander'; Release = '0.1.20'; Database = '0.1.20'; Reason = 'the successor requires 0.1.37' },
    @{ Product = 'AceCommander'; Release = '0.1.20+abc'; Database = '0.1.37'; Reason = 'exact successor version only' },
    @{ Product = 'AceCommander'; Release = '0.1.19'; Database = '0.1.20'; Reason = '0.1.19 needs 0.1.37' },
    @{ Product = 'AceCommander'; Release = '0.1.19'; Database = '0.1.19-Sprint.1'; Reason = 'legacy pin cannot substitute' },
    @{ Product = 'AceCommander'; Release = '0.1.19+abc'; Database = '0.1.37'; Reason = 'exact release version only' },
    @{ Product = 'AceCommander'; Release = '0.1.19+abc'; Database = '0.1.20'; Reason = 'build metadata cannot bypass the pin' }
  ) {
    { Invoke-PairingGate -ProductId $Product -ReleaseVersion $Release -DatabasePackagePinnedVersion $Database } | Should -Throw
  }
  It 'refuses Commander 0.1.18 with database 0.1.36 off the Experimental Build route (<Stage>, <Feed>)' -ForEach @(
    @{ Stage = 'Release'; Feed = 'releasebundle-experimental' },
    @{ Stage = 'Build'; Feed = 'releasebundle-stable' }
  ) {
    { Invoke-PairingGate -ProductId 'AceCommander' -ReleaseVersion '0.1.18' -DatabasePackagePinnedVersion '0.1.36' -Stage $Stage -ExperimentalFeed $Feed } |
      Should -Throw '*database 0.1.36 permits only the Experimental Build route*'
  }
  It 'refuses a 037 route variation (<Stage>, <Feed>)' -ForEach @(
    @{ Stage = 'Experimental'; Feed = 'releasebundle-experimental' },
    @{ Stage = 'Build'; Feed = 'releasebundle-stable' }
  ) {
    { Invoke-PairingGate 'AceCommander' '0.1.19' '0.1.37' $Stage $Feed } |
      Should -Throw '*database 0.1.37 permits only the Experimental Build route*'
  }

  It 'refuses a 037 reference variation (<Field>)' -ForEach @(
    @{ Field = 'DatabasePackageId'; Value = 'Other.Database' },
    @{ Field = 'DatabasePackageCompatibleVersionRange'; Value = '[0.1.37,0.1.38)' },
    @{ Field = 'DatabasePackageLifecycleCeiling'; Value = 'database-stable' }
  ) {
    $pairedInputs = @{ ProductId = 'AceCommander'; ReleaseVersion = '0.1.19'; DatabasePackagePinnedVersion = '0.1.37' }
    $pairedInputs[$Field] = $Value
    { Invoke-PairingGate @pairedInputs } | Should -Throw '*exact Experimental database 0.1.37 reference*'
  }

  It 'refuses the successor on the wrong build feed or with the archive feed as the lifecycle ceiling' {
    { Invoke-PairingGate 'AceCommander' '0.1.20' '0.1.37' -ExperimentalFeed 'releasebundle-production' -DatabasePackageLifecycleCeiling 'database-production' } |
      Should -Throw '*permits only the Experimental Build route*'
    { Invoke-PairingGate 'AceCommander' '0.1.20' '0.1.37' -DatabasePackageLifecycleCeiling 'database-stable' } |
      Should -Throw '*exact Production database 0.1.37 reference*'
  }

  It 'admits AceCommander 0.1.23 with the exact Production database 0.1.43 reference on the Experimental Build route' {
    Invoke-PairingGate 'AceCommander' '0.1.23' '0.1.43' -DatabasePackageCompatibleVersionRange '[0.1.43]' -DatabasePackageLifecycleCeiling 'database-production' |
      Should -BeExactly 'admitted'
  }

  It 'refuses <Product> <Release> with database <Database>: <Reason>' -ForEach @(
    @{ Product = 'AceCommander'; Release = '0.1.23'; Database = '0.1.37'; Reason = '0.1.23 needs 0.1.43' },
    @{ Product = 'AceCommander'; Release = '0.1.23'; Database = '0.1.42'; Reason = '0.1.23 needs exactly 0.1.43' },
    @{ Product = 'AceCommander'; Release = '0.1.22'; Database = '0.1.43'; Reason = '0.1.43 admits only 0.1.23, 0.1.24, 0.1.25, 0.1.26, 0.1.27 and 0.1.28' },
    @{ Product = 'AceCommander'; Release = '0.1.20'; Database = '0.1.43'; Reason = '0.1.43 admits only 0.1.23, 0.1.24, 0.1.25, 0.1.26, 0.1.27 and 0.1.28' },
    @{ Product = 'AceCommander'; Release = '0.1.29'; Database = '0.1.43'; Reason = '0.1.43 admits only 0.1.23, 0.1.24, 0.1.25, 0.1.26, 0.1.27 and 0.1.28' },
    @{ Product = 'AceCommander'; Release = '0.1.23+abc'; Database = '0.1.43'; Reason = 'exact release version only' },
    @{ Product = 'AceCommander'; Release = '0.1.23-pre'; Database = '0.1.43'; Reason = 'exact release version only' },
    @{ Product = 'AceOutpost'; Release = '0.1.23'; Database = '0.1.43'; Reason = '0.1.43 is Commander only' }
  ) {
    { Invoke-PairingGate -ProductId $Product -ReleaseVersion $Release -DatabasePackagePinnedVersion $Database `
        -DatabasePackageCompatibleVersionRange "[$Database]" -DatabasePackageLifecycleCeiling 'database-production' } | Should -Throw
  }

  It 'admits AceCommander <_> with its exact Production database reference on the Experimental Build route' -ForEach @('0.1.29', '0.1.30', '0.1.31', '0.1.32', '0.1.33', '0.1.34', '0.1.35', '0.1.36', '0.1.37', '0.1.38', '0.1.39', '0.1.40') {
    $database = if ($_ -ceq '0.1.40') { '0.1.50' } elseif ($_ -ceq '0.1.39') { '0.1.49' } elseif ($_ -ceq '0.1.38') { '0.1.47' } elseif ($_ -ceq '0.1.37') { '0.1.46' } elseif ($_ -ceq '0.1.36') { '0.1.45' } else { '0.1.44' }
    Invoke-PairingGate 'AceCommander' $_ $database -DatabasePackageCompatibleVersionRange "[$database]" -DatabasePackageLifecycleCeiling 'database-production' |
      Should -BeExactly 'admitted'
  }
  It 'refuses nonmatching Commander 0.1.36 and database 0.1.45 coordinates <Product> <Release> <Database>' -ForEach @(
    @{ Product = 'AceCommander'; Release = '0.1.36'; Database = '0.1.44' },
    @{ Product = 'AceCommander'; Release = '0.1.35'; Database = '0.1.45' },
    @{ Product = 'AceCommander'; Release = '0.1.36+metadata'; Database = '0.1.45' },
    @{ Product = 'AceCommander'; Release = '0.1.36-pre'; Database = '0.1.45' },
    @{ Product = 'AceOutpost'; Release = '0.1.36'; Database = '0.1.45' }
  ) {
    { Invoke-PairingGate $Product $Release $Database -DatabasePackageCompatibleVersionRange "[$Database]" -DatabasePackageLifecycleCeiling 'database-production' } |
      Should -Throw '*AceCommander 0.1.36 requires database 0.1.45*'
  }
  It 'refuses 0.1.44 pairing <Product> <Release> with database <Database>: <Reason>' -ForEach @(
    @{ Product = 'AceCommander'; Release = '0.1.29'; Database = '0.1.42'; Reason = '0.1.29 needs exactly 0.1.44' },
    @{ Product = 'AceCommander'; Release = '0.1.29'; Database = '0.1.45'; Reason = '0.1.29 needs exactly 0.1.44' },
    @{ Product = 'AceCommander'; Release = '0.1.30'; Database = '0.1.43'; Reason = '0.1.30 needs exactly 0.1.44' },
    @{ Product = 'AceCommander'; Release = '0.1.31'; Database = '0.1.43'; Reason = '0.1.31 needs exactly 0.1.44' },
    @{ Product = 'AceCommander'; Release = '0.1.32'; Database = '0.1.43'; Reason = '0.1.32 needs exactly 0.1.44' },
    @{ Product = 'AceCommander'; Release = '0.1.32'; Database = '0.1.45'; Reason = '0.1.32 needs exactly 0.1.44' },
    @{ Product = 'AceCommander'; Release = '0.1.28'; Database = '0.1.44'; Reason = '0.1.44 admits only 0.1.29 to 0.1.35' },
    @{ Product = 'AceCommander'; Release = '0.1.37'; Database = '0.1.44'; Reason = '0.1.44 admits only 0.1.29 to 0.1.35' },
    @{ Product = 'AceCommander'; Release = '0.1.33'; Database = '0.1.43'; Reason = '0.1.33 needs exactly 0.1.44' },
    @{ Product = 'AceCommander'; Release = '0.1.34'; Database = '0.1.43'; Reason = '0.1.34 needs exactly 0.1.44' },
    @{ Product = 'AceCommander'; Release = '0.1.35'; Database = '0.1.43'; Reason = '0.1.35 needs exactly 0.1.44' },
    @{ Product = 'AceCommander'; Release = '0.1.36'; Database = '0.1.43'; Reason = '0.1.36 needs exactly 0.1.44' },
    @{ Product = 'AceCommander'; Release = '0.1.34'; Database = '0.1.45'; Reason = '0.1.34 needs exactly 0.1.44' },
    @{ Product = 'AceCommander'; Release = '0.1.35'; Database = '0.1.45'; Reason = '0.1.35 needs exactly 0.1.44' },
    @{ Product = 'AceCommander'; Release = '0.1.34+abc'; Database = '0.1.44'; Reason = 'exact release version only' },
    @{ Product = 'AceCommander'; Release = '0.1.35+abc'; Database = '0.1.44'; Reason = 'exact release version only' },
    @{ Product = 'AceCommander'; Release = '0.1.36+abc'; Database = '0.1.44'; Reason = 'exact release version only' },
    @{ Product = 'AceCommander'; Release = '0.1.34-pre'; Database = '0.1.44'; Reason = 'exact release version only' },
    @{ Product = 'AceCommander'; Release = '0.1.35-pre'; Database = '0.1.44'; Reason = 'exact release version only' },
    @{ Product = 'AceCommander'; Release = '0.1.36-pre'; Database = '0.1.44'; Reason = 'exact release version only' },
    @{ Product = 'AceCommander'; Release = '0.1.30+abc'; Database = '0.1.44'; Reason = 'exact release version only' },
    @{ Product = 'AceCommander'; Release = '0.1.31+abc'; Database = '0.1.44'; Reason = 'exact release version only' },
    @{ Product = 'AceCommander'; Release = '0.1.32+abc'; Database = '0.1.44'; Reason = 'exact release version only' },
    @{ Product = 'AceCommander'; Release = '0.1.32-pre'; Database = '0.1.44'; Reason = 'exact release version only' },
    @{ Product = 'AceCommander'; Release = '0.1.29+abc'; Database = '0.1.44'; Reason = 'exact release version only' },
    @{ Product = 'AceCommander'; Release = '0.1.29-pre'; Database = '0.1.44'; Reason = 'exact release version only' },
    @{ Product = 'AceOutpost'; Release = '0.1.29'; Database = '0.1.44'; Reason = '0.1.44 is Commander only' },
    @{ Product = 'AceOutpost'; Release = '0.1.30'; Database = '0.1.44'; Reason = '0.1.44 is Commander only' },
    @{ Product = 'AceOutpost'; Release = '0.1.31'; Database = '0.1.44'; Reason = '0.1.44 is Commander only' },
    @{ Product = 'AceOutpost'; Release = '0.1.32'; Database = '0.1.44'; Reason = '0.1.44 is Commander only' }
  ) {
    { Invoke-PairingGate -ProductId $Product -ReleaseVersion $Release -DatabasePackagePinnedVersion $Database `
        -DatabasePackageCompatibleVersionRange "[$Database]" -DatabasePackageLifecycleCeiling 'database-production' } | Should -Throw
  }

  It 'refuses a 044 route variation (<Stage>, <Feed>)' -ForEach @(
    @{ Stage = 'Release'; Feed = 'releasebundle-experimental' },
    @{ Stage = 'Build'; Feed = 'releasebundle-production' }
  ) {
    { Invoke-PairingGate 'AceCommander' '0.1.29' '0.1.44' $Stage $Feed -DatabasePackageCompatibleVersionRange '[0.1.44]' -DatabasePackageLifecycleCeiling 'database-production' } |
      Should -Throw '*database 0.1.44 permits only the Experimental Build route*'
  }

  It 'refuses a 044 reference variation (<Field>)' -ForEach @(
    @{ Field = 'DatabasePackageId'; Value = 'Other.Database' },
    @{ Field = 'DatabasePackageCompatibleVersionRange'; Value = '[0.1.44,0.1.45)' },
    @{ Field = 'DatabasePackageLifecycleCeiling'; Value = 'database-experimental' },
    @{ Field = 'DatabasePackageLifecycleCeiling'; Value = 'database-stable' }
  ) {
    $pairedInputs = @{ ProductId = 'AceCommander'; ReleaseVersion = '0.1.29'; DatabasePackagePinnedVersion = '0.1.44'
      DatabasePackageCompatibleVersionRange = '[0.1.44]'; DatabasePackageLifecycleCeiling = 'database-production' }
    $pairedInputs[$Field] = $Value
    { Invoke-PairingGate @pairedInputs } | Should -Throw '*exact Production database 0.1.44 reference*'
  }

  It 'refuses a 043 route variation (<Stage>, <Feed>)' -ForEach @(
    @{ Stage = 'Release'; Feed = 'releasebundle-experimental' },
    @{ Stage = 'Build'; Feed = 'releasebundle-production' }
  ) {
    { Invoke-PairingGate 'AceCommander' '0.1.23' '0.1.43' $Stage $Feed -DatabasePackageCompatibleVersionRange '[0.1.43]' -DatabasePackageLifecycleCeiling 'database-production' } |
      Should -Throw '*database 0.1.43 permits only the Experimental Build route*'
  }

  It 'refuses a 043 reference variation (<Field>)' -ForEach @(
    @{ Field = 'DatabasePackageId'; Value = 'Other.Database' },
    @{ Field = 'DatabasePackageCompatibleVersionRange'; Value = '[0.1.43,0.1.44)' },
    @{ Field = 'DatabasePackageLifecycleCeiling'; Value = 'database-experimental' },
    @{ Field = 'DatabasePackageLifecycleCeiling'; Value = 'database-stable' }
  ) {
    $pairedInputs = @{ ProductId = 'AceCommander'; ReleaseVersion = '0.1.23'; DatabasePackagePinnedVersion = '0.1.43'
      DatabasePackageCompatibleVersionRange = '[0.1.43]'; DatabasePackageLifecycleCeiling = 'database-production' }
    $pairedInputs[$Field] = $Value
    { Invoke-PairingGate @pairedInputs } | Should -Throw '*exact Production database 0.1.43 reference*'
  }

  It 'verifies the selected database bytes before signing 0.1.28, 0.1.36, 0.1.37, 0.1.43, or 0.1.44' {
    $script:RunnerText | Should -Match ([regex]::Escape("`$verifyDatabaseBeforeSigning = `$ProductId -ceq 'AceCommander' -and `$DatabasePackagePinnedVersion -cin @('0.1.28', '0.1.36', '0.1.37', '0.1.43', '0.1.44', '0.1.45', '0.1.46', '0.1.47', '0.1.49', '0.1.50')"))
  }
}
