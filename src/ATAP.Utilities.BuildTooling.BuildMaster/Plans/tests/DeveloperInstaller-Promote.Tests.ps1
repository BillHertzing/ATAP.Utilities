# Offline tests for the Developer Installer promotion route (CL-D23-42).
# No BuildMaster, ProGet, certificate, git or secret store is reached: every such call is mocked.
# While the route is a draft, ATAP_PLANS_FOLDER names the Plans folder with the shared helpers; later they are siblings.
BeforeAll {
  Import-Module PSFramework -ErrorAction Stop
  $drafts = Split-Path $PSScriptRoot
  $plans = if ($env:ATAP_PLANS_FOLDER) { $env:ATAP_PLANS_FOLDER } else { $drafts }
  . "$plans/ApplicationReleaseAuthenticodeSigning.ps1"
  . "$plans/DeveloperInstallerVerification.ps1"
  . "$plans/Invoke-DeveloperInstallerPublish.ps1"
  . "$drafts/Invoke-DeveloperInstallerPromote.ps1"
  function Get-SecretATAP { param($SecretName, $SecretStoreType) throw 'Get-SecretATAP must be mocked.' }

  function New-HttpError([int]$Status) {
    [Microsoft.PowerShell.Commands.HttpResponseException]::new('synthetic', [Net.Http.HttpResponseMessage]::new([Net.HttpStatusCode]$Status))
  }
  function Get-FeedName([string]$Uri) { [regex]::Match($Uri, 'releasebundle-[a-z]+').Value }
  function Set-Feeds([string[]]$Same) { foreach ($tier in $Same) { $script:Feeds["releasebundle-$($tier.ToLowerInvariant())"] = 'Same' } }
}

Describe 'Developer Installer promotion contract' {
  It 'has four stages in tier order, started by hand, one build at a time' {
    $pipeline = Get-Content -LiteralPath "$drafts/DeveloperInstaller-Promote.pipeline.json" -Raw | ConvertFrom-Json
    $pipeline.Name | Should -BeExactly 'DeveloperInstaller-Promote'
    ($pipeline.Stages.Name -join ',') | Should -BeExactly 'Development,Integration,QA,Production'
    $pipeline.EventListeners.Count | Should -Be 0
    foreach ($stage in $pipeline.Stages) {
      $stage.Targets.Count | Should -Be 1
      $stage.Targets[0].ScriptId | Should -BeExactly 'global::DeveloperInstaller-Promote.otter'
      $stage.Targets[0].EnvironmentName | Should -BeExactly $stage.Name
      $stage.Targets[0].ServerNames | Should -BeExactly @('localhost')
      $stage.AutoPromote | Should -BeFalse
      $stage.AllowMultipleActiveBuilds | Should -BeFalse
      $stage.Gate.AutomaticApprovals.Count | Should -Be 0
    }
  }

  It 'passes every mandatory parameter by name, only a SecretName, and names no feed in the plan' {
    $plan = Get-Content -LiteralPath "$drafts/DeveloperInstaller-Promote.otter" -Raw
    $plan | Should -Match '-NonInteractive -File'
    $plan | Should -Not -Match 'NoProfile|Decrypt|Obscure|X-ApiKey|releasebundle-|BoltOn'
    $plan.Contains('-Stage "$PipelineStageName"') | Should -BeTrue
    $plan.Contains('-BuildMasterBuildId "$PromoteBuildId"') | Should -BeTrue
    $arguments = [regex]::Matches($plan, '(?<= )-([A-Za-z0-9]+) "\$') | ForEach-Object { $_.Groups[1].Value } | Where-Object { $_ -cne 'File' }
    $parameters = (Get-Command Invoke-DeveloperInstallerPromote).Parameters
    foreach ($name in $arguments) { $parameters.ContainsKey($name) | Should -BeTrue -Because "the plan passes -$name" }
    $mandatory = @($parameters.Values | Where-Object {
        @($_.Attributes | Where-Object { $_ -is [Management.Automation.ParameterAttribute] -and $_.Mandatory }).Count
      } | ForEach-Object Name)
    $mandatory.Count | Should -Be 11
    foreach ($name in $mandatory + 'ReviewReceiptPath' + 'ReviewReceiptSha256') { $arguments | Should -Contain $name }
  }

  It 'defines functions only, with one pwsh -File guard, and has the same outer parameters' {
    $errors = $null
    $ast = [Management.Automation.Language.Parser]::ParseFile("$drafts/Invoke-DeveloperInstallerPromote.ps1", [ref]$null, [ref]$errors)
    $errors.Count | Should -Be 0
    $other = @($ast.EndBlock.Statements | Where-Object { $_ -isnot [Management.Automation.Language.FunctionDefinitionAst] })
    $other.Count | Should -Be 1
    $other[0].Clauses[0].Item1.Extent.Text | Should -Match 'InvocationName -ne ''\.'''
    $outer = @($ast.ParamBlock.Parameters.Name.VariablePath.UserPath | Sort-Object)
    $common = [Management.Automation.PSCmdlet]::CommonParameters + [Management.Automation.PSCmdlet]::OptionalCommonParameters
    $inner = @((Get-Command Invoke-DeveloperInstallerPromote).Parameters.Keys | Where-Object { $_ -cnotin $common } | Sort-Object)
    ($outer -join ',') | Should -BeExactly ($inner -join ',')
    (Get-Content -LiteralPath "$drafts/Invoke-DeveloperInstallerPromote.ps1" -Raw) | Should -Not -Match 'Write-Host|NoProfile|Operation Upload'
  }
}

Describe 'Developer Installer promotion started as BuildMaster starts it' {
  It 'keeps its own parameters in a new process with nothing loaded, and stops at the service identity' {
    $folder = (New-Item -ItemType Directory -Path "$TestDrive/Plans").FullName
    Copy-Item -Path "$plans/*.ps1" -Destination $folder
    Copy-Item -LiteralPath "$drafts/Invoke-DeveloperInstallerPromote.ps1" -Destination $folder -Force
    $root = (Resolve-Path "$plans/../../..").Path
    $none = "$TestDrive\none"
    $output = & (Get-Process -Id $PID).Path -NonInteractive -File "$folder\Invoke-DeveloperInstallerPromote.ps1" `
      -BuildToolingSourcePath $root -ToolingCommit ('b' * 40) -Stage Development -SourceOutputRoot $none -SourceBuildId 42 `
      -ReleaseVersion 0.1.23 -ExpectedPackageSha256 ('A' * 64) -PromoteOutputRoot $none -BuildMasterBuildId 77 `
      -ReviewReceiptPath none -ReviewReceiptSha256 none -ProGetUrl 'https://utat022:50000' `
      -ProGetApiKeySecretName 'ProGet.BuildMaster.API.Key.utat022' 2>&1 | Out-String
    $LASTEXITCODE | Should -Be 1
    $output | Should -Match 'service identity'
    $none | Should -Not -Exist
  }

  It 'says what to load when the publish functions are missing' {
    Mock Get-Command { $true }
    Mock Get-Command { } -ParameterFilter { $Name -eq 'Get-DeveloperInstallerPublishEvidence' }
    { Invoke-DeveloperInstallerPromote -BuildToolingSourcePath x -ToolingCommit ('b' * 40) -Stage Development -SourceOutputRoot x -SourceBuildId 42 `
        -ReleaseVersion 0.1.23 -ExpectedPackageSha256 ('A' * 64) -PromoteOutputRoot x -BuildMasterBuildId 77 -ProGetUrl x -ProGetApiKeySecretName x } |
      Should -Throw 'Load Invoke-DeveloperInstallerPublish.ps1*'
  }
}

Describe 'Developer Installer promotion' {
  BeforeEach {
    $caseRoot = (New-Item -ItemType Directory -Path "$TestDrive/Case-$([guid]::NewGuid().ToString('N'))").FullName
    $null = New-Item -ItemType Directory -Path "$caseRoot/Source/Build-42"
    $script:Bytes = [Text.Encoding]::UTF8.GetBytes('synthetic signed package')
    $script:Sha = [Convert]::ToHexString([Security.Cryptography.SHA256]::HashData($script:Bytes))
    $script:Feeds = @{}
    foreach ($tier in 'experimental', 'development', 'integration', 'qa', 'production') { $script:Feeds["releasebundle-$tier"] = 'Absent' }
    $script:Sim = @{ Throws = $false; Result = 'Same'; Reads = [Collections.Generic.List[string]]::new() }
    $script:Sentinel = 'synthetic-secret-value-7f3a'
    $options = @{
      BuildToolingSourcePath = $caseRoot; ToolingCommit = ('b' * 40); Stage = 'Development'; SourceOutputRoot = "$caseRoot\Source"; SourceBuildId = 42
      ReleaseVersion = '0.1.23'; ExpectedPackageSha256 = $script:Sha; PromoteOutputRoot = "$caseRoot\Promote"; BuildMasterBuildId = 77
      ReviewReceiptPath = 'none'; ReviewReceiptSha256 = 'none'
      ProGetUrl = 'https://utat022:50000'; ProGetApiKeySecretName = 'ProGet.BuildMaster.API.Key.utat022'
    }
    $stageRoot = "$caseRoot\Promote\Publish-77"
    function New-Receipt([hashtable]$Change = @{}, [string]$Omit) {
      $r = [ordered]@{ Result = 'PASS'; Action = 'PromoteToProduction'; ProductId = 'AceOutpost.Installer'; ReleaseVersion = '0.1.23'; PackageSha256 = $script:Sha; Reviewer = 'another chat' }
      foreach ($k in $Change.Keys) { $r[$k] = $Change[$k] }
      if ($Omit) { $r.Remove($Omit) }
      $path = "$caseRoot\Review-$([guid]::NewGuid().ToString('N')).json"
      $r | ConvertTo-Json | Set-Content -LiteralPath $path
      @{ ReviewReceiptPath = $path; ReviewReceiptSha256 = (Get-FileHash -LiteralPath $path).Hash }
    }
    Mock Get-DeveloperInstallerPublishRoot { Join-Path $Root $Leaf }
    Mock Assert-DeveloperInstallerPublishIdentity {}
    Mock Assert-DeveloperInstallerPublishTooling {}
    Mock Assert-DeveloperInstallerPackage {}
    Mock Get-SecretATAP { $script:Sentinel }
    Mock Get-DeveloperInstallerPublishEvidence {
      if ($ExpectedPackageSha256 -ine $script:Sha) { throw 'Signing build package hash differs from the expected hash.' }
      [pscustomobject]@{ SourceCommit = 'a' * 40; ReleaseVersion = $ReleaseVersion; PackagePath = 'x'; PackageSha256 = $script:Sha; PackageBytes = 24
        Files = @{}; Signed = @(1..7); Retained = @(1..9); SignerThumbprint = '5' * 40; VerificationSha256 = '6' * 64 }
    }
    Mock Test-DeveloperInstallerPublishSignatures { 1..16 }
    Mock Invoke-WebRequest {
      $feed = Get-FeedName $Uri
      $script:Sim.Reads.Add($feed)
      switch ($script:Feeds[$feed]) {
        'Absent' { throw (New-HttpError 404) }
        'Error' { throw (New-HttpError 500) }
        'Same' { [IO.File]::WriteAllBytes($OutFile, $script:Bytes) }
        'Different' { [IO.File]::WriteAllBytes($OutFile, [Text.Encoding]::UTF8.GetBytes('other bytes')) }
      }
    }
    Mock Invoke-RestMethod {
      $script:Feeds[$Body.toFeed] = $script:Sim.Result
      if ($script:Sim.Throws) { throw [TimeoutException]::new("synthetic timeout $($script:Sentinel)") }
    }
  }

  It 'promotes to <Stage> from <From>, checks every lower feed and reads the same bytes back' -ForEach @(
    @{ Stage = 'Development'; From = 'experimental'; Lower = @('Experimental') }
    @{ Stage = 'Integration'; From = 'development'; Lower = @('Experimental', 'Development') }
    @{ Stage = 'QA'; From = 'integration'; Lower = @('Experimental', 'Development', 'Integration') }
    @{ Stage = 'Production'; From = 'qa'; Lower = @('Experimental', 'Development', 'Integration', 'QA') }
  ) {
    Set-Feeds $Lower
    $options.Stage = $Stage
    if ($Stage -eq 'Production') { foreach ($e in (New-Receipt).GetEnumerator()) { $options[$e.Key] = $e.Value } }
    $receipt = Invoke-DeveloperInstallerPromote @options
    $receipt.Result | Should -BeExactly 'Promoted'
    $receipt.FeedState | Should -BeExactly 'Promoted'
    $receipt.FromFeed | Should -BeExactly "releasebundle-$From"
    $receipt.ToFeed | Should -BeExactly "releasebundle-$($Stage.ToLowerInvariant())"
    $receipt.ReadbackSha256 | Should -BeExactly $script:Sha
    $receipt.LowerFeedsChecked | Should -BeExactly @($Lower | ForEach-Object { "releasebundle-$($_.ToLowerInvariant())" })
    $script:Sim.Reads[-1] | Should -BeExactly $receipt.ToFeed
    Should -Invoke Invoke-RestMethod -Exactly -Times 1
    Should -Invoke Invoke-RestMethod -Exactly -Times 1 -ParameterFilter {
      $Uri -ceq 'https://utat022:50000/api/promotions/promote' -and $Method -eq 'Post' -and $MaximumRedirection -eq 0 -and
      $Body.name -ceq 'AceOutpost.Installer' -and $Body.version -ceq '0.1.23' -and $Body.fromFeed -ceq "releasebundle-$From" -and
      $Body.toFeed -ceq "releasebundle-$($Stage.ToLowerInvariant())" -and $Headers['X-ApiKey'] -ceq $script:Sentinel
    }
    "$stageRoot\$Stage\Installer-Promotion.json" | Should -Exist
    foreach ($file in Get-ChildItem -LiteralPath $stageRoot -Recurse -File -Filter *.json) {
      (Get-Content -LiteralPath $file.FullName -Raw).Contains($script:Sentinel) | Should -BeFalse -Because $file.Name
    }
    $copy = "$stageRoot\$Stage\Review-Receipt.json"
    if ($Stage -eq 'Production') {
      (Get-FileHash -LiteralPath $copy).Hash | Should -BeExactly $options.ReviewReceiptSha256
    } else { $copy | Should -Not -Exist }
    { Invoke-DeveloperInstallerPromote @options } | Should -Throw '*already ran*'
  }

  It 'runs the four stages one after another in one build' {
    Set-Feeds 'Experimental'
    foreach ($e in (New-Receipt).GetEnumerator()) { $options[$e.Key] = $e.Value }
    foreach ($stage in 'Development', 'Integration', 'QA', 'Production') {
      $options.Stage = $stage
      (Invoke-DeveloperInstallerPromote @options).FeedState | Should -BeExactly 'Promoted'
    }
    @($script:Feeds.Values | Where-Object { $_ -ne 'Same' }).Count | Should -Be 0
  }

  It 'refuses <Stage> when <Broken> is <State>, before any promotion' -ForEach @(
    @{ Stage = 'Development'; Broken = 'experimental'; State = 'Absent'; ErrorText = '*does not hold*one tier at a time*' }
    @{ Stage = 'Development'; Broken = 'experimental'; State = 'Different'; ErrorText = '*different bytes*' }
    @{ Stage = 'Development'; Broken = 'experimental'; State = 'Error'; ErrorText = '*ambiguous*HTTP 500*' }
    @{ Stage = 'QA'; Broken = 'integration'; State = 'Absent'; ErrorText = '*integration does not hold*' }
    @{ Stage = 'QA'; Broken = 'integration'; State = 'Different'; ErrorText = '*different bytes*' }
    @{ Stage = 'QA'; Broken = 'experimental'; State = 'Different'; ErrorText = '*different bytes*' }
    @{ Stage = 'QA'; Broken = 'development'; State = 'Absent'; ErrorText = '*development does not hold*' }
    @{ Stage = 'QA'; Broken = 'qa'; State = 'Different'; ErrorText = '*Versions are immutable*' }
    @{ Stage = 'QA'; Broken = 'qa'; State = 'Error'; ErrorText = '*ambiguous*' }
    @{ Stage = 'QA'; Broken = 'production'; State = 'Same'; ErrorText = '*A tier was skipped*' }
    @{ Stage = 'QA'; Broken = 'production'; State = 'Different'; ErrorText = '*different bytes*' }
    @{ Stage = 'QA'; Broken = 'production'; State = 'Error'; ErrorText = '*ambiguous*' }
  ) {
    Set-Feeds 'Experimental', 'Development', 'Integration'
    if ($Stage -eq 'Development') { $script:Feeds['releasebundle-development'] = $script:Feeds['releasebundle-integration'] = 'Absent' }
    $script:Feeds["releasebundle-$Broken"] = $State
    $options.Stage = $Stage
    { Invoke-DeveloperInstallerPromote @options } | Should -Throw $ErrorText
    if ($State -ne 'Absent' -and $ErrorText -notlike '*skipped*') {
      $options.BuildMasterBuildId = 78
      { Invoke-DeveloperInstallerPromote @options } | Should -Throw "releasebundle-${Broken}: *"
    }
    Should -Invoke Invoke-RestMethod -Exactly -Times 0
    "$stageRoot\$Stage\Installer-Promotion.json" | Should -Not -Exist
  }

  It 'does nothing when the target feed already holds the same bytes' {
    Set-Feeds 'Experimental', 'Development'
    (Invoke-DeveloperInstallerPromote @options).FeedState | Should -BeExactly 'AlreadyPresentSameBytes'
    Should -Invoke Invoke-RestMethod -Exactly -Times 0
  }

  It 'lets the readback decide when the promotion call fails: feed <Result>' -ForEach @(
    @{ Result = 'Same'; ErrorText = $null }
    @{ Result = 'Absent'; ErrorText = '*does not hold*after the promotion*TimeoutException*' }
    @{ Result = 'Different'; ErrorText = '*different bytes*' }
    @{ Result = 'Error'; ErrorText = '*ambiguous*' }
  ) {
    Set-Feeds 'Experimental'
    $script:Sim.Throws = $true
    $script:Sim.Result = $Result
    if ($ErrorText) {
      { Invoke-DeveloperInstallerPromote @options } | Should -Throw $ErrorText
      "$stageRoot\Development\Installer-Promotion.json" | Should -Not -Exist
    } else {
      $receipt = Invoke-DeveloperInstallerPromote @options
      $receipt.FeedState | Should -BeExactly 'PromotedConfirmedByReadback'
      ($receipt | ConvertTo-Json -Depth 8).Contains($script:Sentinel) | Should -BeFalse
    }
    Should -Invoke Invoke-RestMethod -Exactly -Times 1
  }

  It 'refuses when ProGet reports success but the feed is <Result>' -ForEach @(@{ Result = 'Absent' }, @{ Result = 'Different' }) {
    Set-Feeds 'Experimental'
    $script:Sim.Result = $Result
    { Invoke-DeveloperInstallerPromote @options } | Should -Throw
    "$stageRoot\Development\Installer-Promotion.json" | Should -Not -Exist
  }

  It 'refuses Production with <Name>, before any feed call' -ForEach @(
    @{ Name = 'no receipt'; Kind = 'none' }
    @{ Name = 'an empty receipt path'; Kind = 'empty' }
    @{ Name = 'a missing file'; Kind = 'missing' }
    @{ Name = 'a changed receipt'; Kind = 'changed' }
    @{ Name = 'a receipt that is not JSON'; Kind = 'text' }
    @{ Name = 'a FAIL'; Kind = 'field'; Change = @{ Result = 'FAIL' } }
    @{ Name = 'another action'; Kind = 'field'; Change = @{ Action = 'Sign' } }
    @{ Name = 'another product'; Kind = 'field'; Change = @{ ProductId = 'AceOutpost' } }
    @{ Name = 'another version'; Kind = 'field'; Change = @{ ReleaseVersion = '0.1.22' } }
    @{ Name = 'other bytes'; Kind = 'field'; Change = @{ PackageSha256 = '0' * 64 } }
    @{ Name = 'a list of results'; Kind = 'field'; Change = @{ Result = @('PASS', 'FAIL') } }
    @{ Name = 'no reviewer'; Kind = 'omit' }
  ) {
    Set-Feeds 'Experimental', 'Development', 'Integration', 'QA'
    $options.Stage = 'Production'
    $receipt = switch ($Kind) {
      'none' { @{ ReviewReceiptPath = 'none'; ReviewReceiptSha256 = 'none' } }
      'empty' { @{ ReviewReceiptPath = ''; ReviewReceiptSha256 = '' } }
      'field' { New-Receipt -Change $Change }
      'omit' { New-Receipt -Omit 'Reviewer' }
      default { New-Receipt }
    }
    if ($Kind -eq 'missing') { $receipt.ReviewReceiptPath += '.gone' }
    if ($Kind -eq 'changed') { Add-Content -LiteralPath $receipt.ReviewReceiptPath -Value ' ' }
    if ($Kind -eq 'text') { Set-Content -LiteralPath $receipt.ReviewReceiptPath -Value 'PASS'; $receipt.ReviewReceiptSha256 = (Get-FileHash -LiteralPath $receipt.ReviewReceiptPath).Hash }
    foreach ($e in $receipt.GetEnumerator()) { $options[$e.Key] = $e.Value }
    { Invoke-DeveloperInstallerPromote @options } | Should -Throw '*review receipt*'
    Should -Invoke Invoke-WebRequest -Exactly -Times 0
    Should -Invoke Invoke-RestMethod -Exactly -Times 0
    $stageRoot | Should -Not -Exist
  }

  It 'refuses <Name> before any feed call' -ForEach @(
    @{ Name = 'other expected bytes'; Key = 'ExpectedPackageSha256'; Value = '0' * 64; ErrorText = '*expected hash*' }
    @{ Name = 'another ProGet'; Key = 'ProGetUrl'; Value = 'https://utat01:50000'; ErrorText = '*ProGet URL*' }
    @{ Name = 'another SecretName'; Key = 'ProGetApiKeySecretName'; Value = 'ProGet.Admin.API.Key.utat022'; ErrorText = '*SecretName*' }
    @{ Name = 'the signing build itself'; Key = 'BuildMasterBuildId'; Value = 42; ErrorText = '*must not be the signing build*' }
    @{ Name = 'Experimental as a stage'; Key = 'Stage'; Value = 'Experimental'; ErrorText = '*Stage*' }
    @{ Name = 'a stage in other letters'; Key = 'Stage'; Value = 'production'; ErrorText = '*Stage*' }
    @{ Name = 'a missing signing build'; Key = 'SourceBuildId'; Value = 43; ErrorText = '*Missing signing build*' }
  ) {
    Set-Feeds 'Experimental'
    $options[$Key] = $Value
    { Invoke-DeveloperInstallerPromote @options } | Should -Throw $ErrorText
    Should -Invoke Invoke-WebRequest -Exactly -Times 0
    Should -Invoke Invoke-RestMethod -Exactly -Times 0
  }

  It 'stops on a signature failure, a wrong identity and a missing key' {
    Set-Feeds 'Experimental'
    Mock Get-SecretATAP { '' }
    { Invoke-DeveloperInstallerPromote @options } | Should -Throw '*did not resolve*'
    $options.BuildMasterBuildId = 78
    Mock Test-DeveloperInstallerPublishSignatures { throw 'Signature binding mismatch.' }
    { Invoke-DeveloperInstallerPromote @options } | Should -Throw '*Signature binding*'
    $options.BuildMasterBuildId = 79
    Mock Assert-DeveloperInstallerPublishIdentity { throw 'service identity' }
    { Invoke-DeveloperInstallerPromote @options } | Should -Throw '*service identity*'
    Should -Invoke Invoke-RestMethod -Exactly -Times 0
  }

  It 'previews under -WhatIf without a folder or a feed call' {
    $preview = Invoke-DeveloperInstallerPromote @options -WhatIf
    $preview.Result | Should -BeExactly 'Preview'
    $preview.ToFeed | Should -BeExactly 'releasebundle-development'
    $stageRoot | Should -Not -Exist
    Should -Invoke Invoke-WebRequest -Exactly -Times 0
  }
}
