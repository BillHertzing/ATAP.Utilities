#Requires -Version 7.5
# Pester 6 tests for the BoltOn release pipeline: boundary, verifier, plan/runner contract.
# Nothing here signs, uploads, promotes or calls BuildMaster or ProGet.
# The integration checks read already-released signed files when they exist on this host and skip otherwise.

BeforeDiscovery {
  $script:Released017 = 'D:\ATAPArtifacts\AgentWork\Sprint0017\DayPlan-20261208\Four-Tier-Readiness\AIProxy-017-Foundation-Sign-01'
  $script:HasBoltOnEvidence = @(
    'AceOutpost.BoltOn.CoordinatorCommunications\0.2.0\bm21782', 'AceOutpost.BoltOn.Orchestrator\0.2.0\bm21786', 'ATAP.Utilities.BoltOns.AIProxy\0.1.23\bm21809'
  ).Where({ -not (Test-Path -LiteralPath "D:\ATAPArtifacts\BoltOnRelease\$_\Sign\Signed") }).Count -eq 0
  $script:HasReleased017 = (Test-Path -LiteralPath "$script:Released017\Output\ATAP.Utilities.BoltOns.AIProxy.dll") -and (Test-Path -LiteralPath 'Cert:\LocalMachine\My\DDB684D5B2BB3198350CE78B912719BEE84D4514')
}

BeforeAll {
  $script:Plans = Split-Path -Parent $PSScriptRoot
  Import-Module PSFramework -ErrorAction Stop
  . (Join-Path $script:Plans 'ApplicationReleaseAuthenticodeSigning.ps1')
  . (Join-Path $script:Plans 'BoltOnReleaseAuthenticodeSigning.ps1')
  . (Join-Path $script:Plans 'BoltOnReleaseVerification.ps1')
  $script:Otter = Get-Content -LiteralPath (Join-Path $script:Plans 'BoltOnRelease-5Stage.otter') -Raw
  $script:Pipeline = Get-Content -LiteralPath (Join-Path $script:Plans 'BoltOnRelease-5Stage.pipeline.json') -Raw | ConvertFrom-Json -Depth 12
  $script:RunnerPath = Join-Path $script:Plans 'Invoke-BoltOnReleaseBuildMasterStage.ps1'
  $script:RunnerText = Get-Content -LiteralPath $script:RunnerPath -Raw
  $script:Released017 = 'D:\ATAPArtifacts\AgentWork\Sprint0017\DayPlan-20261208\Four-Tier-Readiness\AIProxy-017-Foundation-Sign-01'

  function New-TestPeBytes {
    # Minimal PE32+ image: headers only, enough for the layout parser.
    param([int]$Length = 1024)
    $bytes = [byte[]]::new($Length)
    $bytes[0] = 0x4D; $bytes[1] = 0x5A
    [BitConverter]::GetBytes([int]0x80).CopyTo($bytes, 0x3C)
    [BitConverter]::GetBytes([uint32]0x00004550).CopyTo($bytes, 0x80)
    [BitConverter]::GetBytes([uint16]0x20B).CopyTo($bytes, 0x80 + 24)
    for ($i = 0x200; $i -lt $Length; $i++) { $bytes[$i] = [byte]($i % 251) }
    , $bytes
  }

  function New-TestSignedPeBytes {
    # Appends a fake certificate table and sets checksum and directory entry, as SignTool would.
    param([byte[]]$Unsigned, [int]$TableSize = 64)
    $offset = [int]([math]::Ceiling($Unsigned.Length / 8) * 8)
    $signed = [byte[]]::new($offset + $TableSize)
    [Array]::Copy($Unsigned, $signed, $Unsigned.Length)
    $optional = 0x80 + 24
    [BitConverter]::GetBytes([uint32]3735928559).CopyTo($signed, $optional + 64)
    [BitConverter]::GetBytes([uint32]$offset).CopyTo($signed, $optional + 112 + 32)
    [BitConverter]::GetBytes([uint32]$TableSize).CopyTo($signed, $optional + 112 + 36)
    for ($i = $offset; $i -lt $signed.Length; $i++) { $signed[$i] = 0x5A }
    , $signed
  }
}

Describe 'BoltOn release boundary' {
  It 'admits AIProxy with the Foundation signer and exactly one file to sign' {
    $p = Get-BoltOnReleaseProduct -ProductId 'ATAP.Utilities.BoltOns.AIProxy'
    $p.Owner | Should -BeExactly 'Foundation'
    @($p.SignedFiles) | Should -Be @('app/ATAP.Utilities.BoltOns.AIProxy.dll')
    @($p.RetainedSignedFiles) | Should -Be @('app/ATAP.Utilities.BoltOnFoundation.Interfaces.dll')
    @($p.AppFiles).Count | Should -Be 17
    (Get-ApplicationReleaseOwnerSigner -Owner $p.Owner).Thumbprint | Should -BeExactly 'DDB684D5B2BB3198350CE78B912719BEE84D4514'
  }

  It 'refuses <ProductId> until its release route is admitted' -ForEach @(
    @{ ProductId = 'AceOutpost.Installer' }
  ) {
    { Get-BoltOnReleaseProduct -ProductId $ProductId } | Should -Throw '*not admitted*'
  }

  It 'refuses an unknown product and a product id in another case' {
    { Get-BoltOnReleaseProduct -ProductId 'Some.Other.Product' } | Should -Throw '*not a BoltOn release product*'
    { Get-BoltOnReleaseProduct -ProductId 'atap.utilities.boltons.aiproxy' } | Should -Throw '*not a BoltOn release product*'
  }

  It 'allows <Stage> under ceiling <Ceiling>' -ForEach @(
    @{ Stage = 'Experimental'; Ceiling = 'Experimental' }
    @{ Stage = 'Development'; Ceiling = 'QA' }
    @{ Stage = 'QA'; Ceiling = 'QA' }
  ) {
    { Assert-BoltOnReleaseStageAllowed -Stage $Stage -CeilingTier $Ceiling } | Should -Not -Throw
  }

  It 'refuses <Stage> under ceiling <Ceiling>' -ForEach @(
    @{ Stage = 'Development'; Ceiling = 'Experimental'; Message = '*above the approved ceiling*' }
    @{ Stage = 'QA'; Ceiling = 'Integration'; Message = '*above the approved ceiling*' }
    @{ Stage = 'Production'; Ceiling = 'QA'; Message = '*is held*' }
    @{ Stage = 'Experimental'; Ceiling = 'Production'; Message = '*is held*' }
    @{ Stage = 'Experimental'; Ceiling = ''; Message = '*is not one of*' }
    @{ Stage = 'Experimental'; Ceiling = 'qa'; Message = '*is not one of*' }
    @{ Stage = 'Staging'; Ceiling = 'QA'; Message = '*Unknown stage*' }
  ) {
    { Assert-BoltOnReleaseStageAllowed -Stage $Stage -CeilingTier $Ceiling } | Should -Throw $Message
  }

  It 'allows <Stage> under a Production ceiling for the admitted AIProxy route' -ForEach @(
    @{ Stage = 'Experimental' }
    @{ Stage = 'QA' }
    @{ Stage = 'Production' }
  ) {
    { Assert-BoltOnReleaseStageAllowed -Stage $Stage -CeilingTier 'Production' -ProductId 'ATAP.Utilities.BoltOns.AIProxy' } | Should -Not -Throw
  }

  It 'still stops the AIProxy route at a lower ceiling' {
    { Assert-BoltOnReleaseStageAllowed -Stage 'Production' -CeilingTier 'QA' -ProductId 'ATAP.Utilities.BoltOns.AIProxy' } | Should -Throw '*above the approved ceiling*'
  }

  It 'reports <Stage> under ceiling <Ceiling> as above the ceiling: <Expected>' -ForEach @(
    @{ Stage = 'Experimental'; Ceiling = 'Experimental'; ProductId = ''; Expected = $false }
    @{ Stage = 'Development'; Ceiling = 'Experimental'; ProductId = ''; Expected = $true }
    @{ Stage = 'QA'; Ceiling = 'QA'; ProductId = ''; Expected = $false }
    @{ Stage = 'Production'; Ceiling = 'QA'; ProductId = ''; Expected = $true }
    @{ Stage = 'Production'; Ceiling = 'QA'; ProductId = 'ATAP.Utilities.BoltOns.AIProxy'; Expected = $true }
    @{ Stage = 'Production'; Ceiling = 'Production'; ProductId = 'ATAP.Utilities.BoltOns.AIProxy'; Expected = $false }
  ) {
    Test-BoltOnReleaseStageAboveCeiling -Stage $Stage -CeilingTier $Ceiling -ProductId $ProductId | Should -BeExactly $Expected
  }

  It 'still refuses an invalid release when asked whether a stage is above the ceiling (<Message>)' -ForEach @(
    @{ Stage = 'Staging'; Ceiling = 'QA'; ProductId = ''; Message = '*Unknown stage*' }
    @{ Stage = 'Production'; Ceiling = ''; ProductId = ''; Message = '*is not one of*' }
    @{ Stage = 'Production'; Ceiling = 'qa'; ProductId = ''; Message = '*is not one of*' }
    @{ Stage = 'Development'; Ceiling = 'Production'; ProductId = 'AceOutpost.Installer'; Message = '*is held*' }
  ) {
    { Test-BoltOnReleaseStageAboveCeiling -Stage $Stage -CeilingTier $Ceiling -ProductId $ProductId } | Should -Throw $Message
  }

  It 'has the runner end a stage above the ceiling quietly, before any feed or marker work' {
    $runner = Get-Content -LiteralPath (Join-Path $script:Plans 'Invoke-BoltOnReleaseBuildMasterStage.ps1') -Raw
    $runner | Should -Match '\$aboveCeiling = \$Stage -cne ''Prepare'' -and \(Test-BoltOnReleaseStageAboveCeiling -Stage \$Stage -CeilingTier \$CeilingTier -ProductId \$ProductId\)'
    $block = [regex]::Match($runner, 'if \(\$aboveCeiling\) \{\r?\n')
    $block.Success | Should -BeTrue
    $quiet = $block.Index
    $quiet | Should -BeGreaterThan $runner.IndexOf('PROCESS {')
    $quiet | Should -BeLessThan $runner.IndexOf("if (`$Stage -ceq 'Prepare') {")
    $runner.Substring($quiet, 900) | Should -Match 'AboveCeiling = \$true; NothingPromoted = \$true'
    $runner.Substring($quiet, 900) | Should -Match 'return \[pscustomobject\]'
  }

  It 'keeps Production held for product <ProductId>' -ForEach @(
    @{ ProductId = '' }
    @{ ProductId = 'atap.utilities.boltons.aiproxy' }
    @{ ProductId = 'aceoutpost.boltOn.coordinatorcommunications' }
    @{ ProductId = 'AceOutpost.BoltOn.orchestrator' }
    @{ ProductId = 'AceOutpost.Installer' }
  ) {
    Get-BoltOnReleaseHeldTiers -ProductId $ProductId | Should -Contain 'Production'
    { Assert-BoltOnReleaseStageAllowed -Stage 'Production' -CeilingTier 'Production' -ProductId $ProductId } | Should -Throw '*is held*'
    { Assert-BoltOnReleaseStageAllowed -Stage 'Experimental' -CeilingTier 'Production' -ProductId $ProductId } | Should -Throw '*is held*'
    $path = Join-Path $TestDrive "held-$([guid]::NewGuid().ToString('N'))\version.json"
    $null = New-Item -ItemType Directory -Path (Split-Path -Parent $path) -Force
    Set-Content -LiteralPath $path -Value '{ "version": "0.1.11", "tier": "Production" }' -Encoding utf8NoBOM
    { Assert-BoltOnReleaseVersionTier -VersionJsonPath $path -CeilingTier 'Production' -ReleaseVersion '0.1.11' -ProductId $ProductId } | Should -Throw '*is not one of*'
  }

  It 'admits exactly AIProxy, Communications and Orchestrator to Production' {
    @(Get-BoltOnReleaseProductionProducts) | Should -BeExactly @('ATAP.Utilities.BoltOns.AIProxy', 'AceOutpost.BoltOn.CoordinatorCommunications', 'AceOutpost.BoltOn.Orchestrator')
    foreach ($id in Get-BoltOnReleaseProductionProducts) { @(Get-BoltOnReleaseHeldTiers -ProductId $id).Count | Should -Be 0 }
  }

  It 'lets <ProductId> run every stage under a Production ceiling, accepts its Production version.json, and still stops it at a lower ceiling' -ForEach @(
    @{ ProductId = 'AceOutpost.BoltOn.CoordinatorCommunications' }
    @{ ProductId = 'AceOutpost.BoltOn.Orchestrator' }
  ) {
    foreach ($stage in 'Experimental', 'Development', 'Integration', 'QA', 'Production') {
      { Assert-BoltOnReleaseStageAllowed -Stage $stage -CeilingTier 'Production' -ProductId $ProductId } | Should -Not -Throw
    }
    { Assert-BoltOnReleaseStageAllowed -Stage 'Production' -CeilingTier 'QA' -ProductId $ProductId } | Should -Throw '*above the approved ceiling*'
    $path = Join-Path $TestDrive "coord-$([guid]::NewGuid().ToString('N'))\version.json"
    $null = New-Item -ItemType Directory -Path (Split-Path -Parent $path) -Force
    Set-Content -LiteralPath $path -Value '{ "version": "0.1.3", "tier": "Production" }' -Encoding utf8NoBOM
    Assert-BoltOnReleaseVersionTier -VersionJsonPath $path -CeilingTier 'Production' -ReleaseVersion '0.1.3' -ProductId $ProductId | Should -BeExactly 'Production'
  }

  It 'accepts a Production version.json for AIProxy and still requires equality (<Case>)' -ForEach @(
    @{ Case = 'equal'; Tier = 'Production'; Ceiling = 'Production'; Version = '0.1.11'; Message = $null }
    @{ Case = 'file QA, ceiling Production'; Tier = 'QA'; Ceiling = 'Production'; Version = '0.1.11'; Message = '*They must be equal*' }
    @{ Case = 'file Production, ceiling QA'; Tier = 'Production'; Ceiling = 'QA'; Version = '0.1.11'; Message = '*They must be equal*' }
    @{ Case = 'another version'; Tier = 'Production'; Ceiling = 'Production'; Version = '0.1.10'; Message = '*ReleaseVersion is*They must be equal*' }
    @{ Case = 'production in another case'; Tier = 'production'; Ceiling = 'Production'; Version = '0.1.11'; Message = '*is not one of*' }
  ) {
    $path = Join-Path $TestDrive "prod-$([guid]::NewGuid().ToString('N'))\version.json"
    $null = New-Item -ItemType Directory -Path (Split-Path -Parent $path) -Force
    Set-Content -LiteralPath $path -Value (@{ version = $Version; tier = $Tier } | ConvertTo-Json) -Encoding utf8NoBOM
    $call = { Assert-BoltOnReleaseVersionTier -VersionJsonPath $path -CeilingTier $Ceiling -ReleaseVersion '0.1.11' -ProductId 'ATAP.Utilities.BoltOns.AIProxy' }
    if ($Message) { $call | Should -Throw $Message } else { & $call | Should -BeExactly 'Production' }
  }

  It 'has the runner pass the product to every ceiling and version check' {
    $runner = Get-Content -LiteralPath (Join-Path $script:Plans 'Invoke-BoltOnReleaseBuildMasterStage.ps1') -Raw
    ([regex]::Matches($runner, 'Assert-BoltOnReleaseStageAllowed -Stage \S+ -CeilingTier \$CeilingTier -ProductId \$ProductId')).Count | Should -Be 2
    ([regex]::Matches($runner, 'Assert-BoltOnReleaseStageAllowed -Stage')).Count | Should -Be 2
    $runner | Should -Match '-ReleaseVersion \$ReleaseVersion -ProductId \$ProductId'
  }

  It 'accepts a version.json whose tier and version equal the release variables (<Tier>)' -ForEach @(
    @{ Tier = 'Experimental' }
    @{ Tier = 'QA' }
  ) {
    $path = Join-Path $TestDrive "ok-$Tier\version.json"
    $null = New-Item -ItemType Directory -Path (Split-Path -Parent $path) -Force
    Set-Content -LiteralPath $path -Value (@{ version = '0.1.10'; tier = $Tier } | ConvertTo-Json) -Encoding utf8NoBOM
    Assert-BoltOnReleaseVersionTier -VersionJsonPath $path -CeilingTier $Tier -ReleaseVersion '0.1.10' | Should -BeExactly $Tier
  }

  It 'refuses version.json: <Case>' -ForEach @(
    @{ Case = 'no tier property'; Json = '{ "version": "0.1.10" }'; Ceiling = 'QA'; Message = '*has no "tier" property*' }
    @{ Case = 'property in another case'; Json = '{ "version": "0.1.10", "Tier": "QA" }'; Ceiling = 'QA'; Message = '*has no "tier" property*' }
    @{ Case = 'the retired atapCeilingTier name only (SC-0606)'; Json = '{ "version": "0.1.10", "atapCeilingTier": "QA" }'; Ceiling = 'QA'; Message = '*has no "tier" property*' }
    @{ Case = 'empty tier'; Json = '{ "version": "0.1.10", "tier": "" }'; Ceiling = 'QA'; Message = '*is not one of*' }
    @{ Case = 'tier in another case'; Json = '{ "version": "0.1.10", "tier": "qa" }'; Ceiling = 'QA'; Message = '*is not one of*' }
    @{ Case = 'unknown tier'; Json = '{ "version": "0.1.10", "tier": "Stable" }'; Ceiling = 'QA'; Message = '*is not one of*' }
    @{ Case = 'tier is not a string'; Json = '{ "version": "0.1.10", "tier": 4 }'; Ceiling = 'QA'; Message = '*is not one of*' }
    @{ Case = 'Production, even with a Production ceiling'; Json = '{ "version": "0.1.10", "tier": "Production" }'; Ceiling = 'Production'; Message = '*is not one of*' }
    @{ Case = 'tier below the ceiling'; Json = '{ "version": "0.1.10", "tier": "Experimental" }'; Ceiling = 'QA'; Message = '*CeilingTier is*They must be equal*' }
    @{ Case = 'tier above the ceiling'; Json = '{ "version": "0.1.10", "tier": "QA" }'; Ceiling = 'Experimental'; Message = '*CeilingTier is*They must be equal*' }
    @{ Case = 'empty ceiling'; Json = '{ "version": "0.1.10", "tier": "QA" }'; Ceiling = ''; Message = '*CeilingTier is*They must be equal*' }
    @{ Case = 'another version'; Json = '{ "version": "0.1.9", "tier": "QA" }'; Ceiling = 'QA'; Message = '*ReleaseVersion is*They must be equal*' }
    @{ Case = 'version with a suffix'; Json = '{ "version": "0.1.10-beta", "tier": "QA" }'; Ceiling = 'QA'; Message = '*ReleaseVersion is*They must be equal*' }
    @{ Case = 'no version'; Json = '{ "tier": "QA" }'; Ceiling = 'QA'; Message = '*ReleaseVersion is*They must be equal*' }
    @{ Case = 'not JSON'; Json = 'tier: QA'; Ceiling = 'QA'; Message = '*cannot be read as JSON*' }
    @{ Case = 'not an object'; Json = '[ "QA" ]'; Ceiling = 'QA'; Message = '*not a JSON object*' }
  ) {
    $path = Join-Path $TestDrive "bad-$([guid]::NewGuid().ToString('N'))\version.json"
    $null = New-Item -ItemType Directory -Path (Split-Path -Parent $path) -Force
    Set-Content -LiteralPath $path -Value $Json -Encoding utf8NoBOM
    { Assert-BoltOnReleaseVersionTier -VersionJsonPath $path -CeilingTier $Ceiling -ReleaseVersion '0.1.10' } | Should -Throw $Message
  }

  It 'refuses a missing version.json' {
    { Assert-BoltOnReleaseVersionTier -VersionJsonPath (Join-Path $TestDrive 'absent\version.json') -CeilingTier 'QA' -ReleaseVersion '0.1.10' } | Should -Throw '*is missing*'
  }

  It 'has the runner check version.json in Prepare, after the ceiling check and before any build' {
    $runner = Get-Content -LiteralPath (Join-Path $script:Plans 'Invoke-BoltOnReleaseBuildMasterStage.ps1') -Raw
    $check = $runner.IndexOf('Assert-BoltOnReleaseVersionTier -VersionJsonPath')
    $check | Should -BeGreaterThan $runner.IndexOf("Assert-BoltOnReleaseStageAllowed -Stage 'Experimental' -CeilingTier")
    $check | Should -BeGreaterThan $runner.IndexOf("if (`$Stage -ceq 'Prepare') {")
    $check | Should -BeLessThan $runner.IndexOf('[IO.Directory]::CreateDirectory($prepareRoot)')
    $runner | Should -Match "'version\.json'\)\) -CeilingTier \`$CeilingTier -ReleaseVersion \`$ReleaseVersion -ProductId \`$ProductId"
    $runner | Should -Match 'versionJsonTier = \$versionTier'
  }

  It 'keeps Production held when no product is named' {
    Get-BoltOnReleaseHeldTiers | Should -Contain 'Production'
  }

  It 'maps tiers to the releasebundle feeds' {
    Get-BoltOnReleaseFeed -Tier 'Experimental' | Should -BeExactly 'releasebundle-experimental'
    Get-BoltOnReleaseFeed -Tier 'QA' | Should -BeExactly 'releasebundle-qa'
  }

  It 'builds the SignTool argument list with the machine store, SHA-256 and the pinned RFC 3161 authority' {
    $arguments = Get-BoltOnReleaseSignToolArguments -Thumbprint ('A' * 40) -Path 'X:\f.dll'
    ($arguments -join ' ') | Should -BeExactly "sign /sm /s My /sha1 $('A' * 40) /fd SHA256 /tr http://timestamp.digicert.com /td SHA256 /v X:\f.dll"
  }

  It 'pins the two-second tolerance of decisions A2 and A13' {
    (Get-BoltOnReleaseTimestampPolicy).ToleranceSeconds | Should -Be 2
  }

  It 'names a committed win-x64 lock file beside the AIProxy project' {
    $p = Get-BoltOnReleaseProduct -ProductId 'ATAP.Utilities.BoltOns.AIProxy'
    $repositoryRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $script:Plans))
    $lock = Join-Path $repositoryRoot $p.NuGetLockFile
    (Split-Path -Parent $p.NuGetLockFile) | Should -BeExactly (Split-Path -Parent $p.ProjectPath)
    $lock | Should -Exist
    (Get-Content -LiteralPath $lock -Raw | ConvertFrom-Json -AsHashtable).dependencies.Keys | Should -Contain 'net10.0-windows7.0/win-x64'
  }

  It 'gives the AIProxy unit tests their fixture folder variable, and the runner sets it for the test step' {
    (Get-BoltOnReleaseProduct -ProductId 'ATAP.Utilities.BoltOns.AIProxy').TestFixtureRootVariable | Should -BeExactly 'ATAP_DEV_AIPROXY_K01_FIXTURE_ROOT'
    $runner = Get-Content -LiteralPath (Join-Path $script:Plans 'Invoke-BoltOnReleaseBuildMasterStage.ps1') -Raw
    $runner | Should -Match '\$stepEnvironment\[\$product\.TestFixtureRootVariable\] = \$fixtureRoot'
  }

  It 'stops dotnet adding a per-run tools folder to the user PATH, in the build and the test environment' {
    $runner = Get-Content -LiteralPath (Join-Path $script:Plans 'Invoke-BoltOnReleaseBuildMasterStage.ps1') -Raw
    # Every table that is handed to dotnet must carry the switch: the build table, which sets a
    # per-run DOTNET_CLI_HOME, and the separate table the Test step uses.
    $tables = [regex]::Matches($runner, '(?s)@\{[^{}]*DOTNET_NOLOGO[^{}]*\}')
    $tables.Count | Should -Be 2
    foreach ($table in $tables) { $table.Value | Should -Match "DOTNET_ADD_GLOBAL_TOOLS_TO_PATH = '0'" }
    ([regex]::Matches($runner, 'DOTNET_CLI_HOME\s*=')).Count | Should -Be 1
  }

  It 'pins the pack library files as they are on disk' {
    $pins = Get-BoltOnReleasePackLibraryPins
    foreach ($name in $pins.Keys) {
      (Get-FileHash -LiteralPath (Join-Path $script:Plans "BoltOnPack\$name") -Algorithm SHA256).Hash | Should -BeExactly $pins[$name]
    }
  }
}

Describe 'BoltOn release verifier' {
  Context 'timestamp window (+/- 2 seconds)' {
    BeforeAll {
      $script:Start = [datetime]::new(2026, 12, 9, 15, 47, 55, [DateTimeKind]::Utc)
      $script:End = $script:Start.AddSeconds(0.2)
    }
    It 'accepts genTime <Offset> s from the window start' -ForEach @(
      @{ Offset = 0.1 }, @{ Offset = -1.04 }, @{ Offset = -2.0 }, @{ Offset = 2.2 }
    ) {
      { Test-BoltOnReleaseTimestampWindow -GenTimeUtc $script:Start.AddSeconds($Offset) -SignStartUtc $script:Start -SignEndUtc $script:End } | Should -Not -Throw
    }
    It 'refuses genTime <Offset> s from the window start' -ForEach @(
      @{ Offset = -2.01 }, @{ Offset = -3 }, @{ Offset = 2.21 }, @{ Offset = 60 }
    ) {
      { Test-BoltOnReleaseTimestampWindow -GenTimeUtc $script:Start.AddSeconds($Offset) -SignStartUtc $script:Start -SignEndUtc $script:End } | Should -Throw '*outside the recorded signing window*'
    }
    It 'refuses a window that ends before it starts' {
      { Test-BoltOnReleaseTimestampWindow -GenTimeUtc $script:Start -SignStartUtc $script:End -SignEndUtc $script:Start } | Should -Throw '*ends before it starts*'
    }
  }

  Context 'PE equivalence' {
    BeforeAll {
      $script:Unsigned = New-TestPeBytes -Length 1021
      $script:UnsignedPath = Join-Path $TestDrive 'u.dll'
      [IO.File]::WriteAllBytes($script:UnsignedPath, $script:Unsigned)
    }
    It 'accepts a file that differs only in checksum, directory entry and appended table' {
      $path = Join-Path $TestDrive 'ok.dll'
      [IO.File]::WriteAllBytes($path, (New-TestSignedPeBytes -Unsigned $script:Unsigned))
      Test-BoltOnReleasePeEquivalence -UnsignedPath $script:UnsignedPath -SignedPath $path | Should -BeTrue
    }
    It 'refuses one changed byte in the body' {
      $signed = New-TestSignedPeBytes -Unsigned $script:Unsigned
      $signed[0x300] = $signed[0x300] -bxor 1
      $path = Join-Path $TestDrive 'changed.dll'
      [IO.File]::WriteAllBytes($path, $signed)
      { Test-BoltOnReleasePeEquivalence -UnsignedPath $script:UnsignedPath -SignedPath $path } | Should -Throw '*differs from the unsigned input*'
    }
    It 'refuses bytes after the certificate table' {
      $signed = New-TestSignedPeBytes -Unsigned $script:Unsigned
      $path = Join-Path $TestDrive 'trailing.dll'
      [IO.File]::WriteAllBytes($path, [byte[]]($signed + [byte[]](1, 2, 3)))
      { Test-BoltOnReleasePeEquivalence -UnsignedPath $script:UnsignedPath -SignedPath $path } | Should -Throw '*bytes after its certificate table*'
    }
    It 'refuses an unsigned input that already carries a certificate table' {
      $path = Join-Path $TestDrive 'ok2.dll'
      [IO.File]::WriteAllBytes($path, (New-TestSignedPeBytes -Unsigned $script:Unsigned))
      { Test-BoltOnReleasePeEquivalence -UnsignedPath $path -SignedPath $path } | Should -Throw '*already carries a certificate table*'
    }
    It 'refuses a signed file with no certificate table' {
      { Test-BoltOnReleasePeEquivalence -UnsignedPath $script:UnsignedPath -SignedPath $script:UnsignedPath } | Should -Throw '*carries no certificate table*'
    }
    It 'refuses a file that is not a PE image' {
      { Get-BoltOnReleasePeLayout -Bytes ([byte[]]::new(512)) } | Should -Throw '*Not a PE image*'
    }
  }

  Context 'released AIProxy 0.1.7 file (read-only)' -Skip:(-not $script:HasReleased017) {
    BeforeAll {
      $script:Signer = Get-ApplicationReleaseOwnerSigner -Owner Foundation
      $script:Tsa = (Get-BoltOnReleaseTimestampPolicy).ResponderSha256
      $script:A = [DateTimeOffset]::Parse('2026-12-09T15:47:55.0398155+00:00', [Globalization.CultureInfo]::InvariantCulture).UtcDateTime
      $script:B = [DateTimeOffset]::Parse('2026-12-09T15:47:55.2557084+00:00', [Globalization.CultureInfo]::InvariantCulture).UtcDateTime
      $script:SignedDll = "$script:Released017\Output\ATAP.Utilities.BoltOns.AIProxy.dll"
      $script:UnsignedDll = "$script:Released017\Input\ATAP.Utilities.BoltOns.AIProxy.dll"
    }
    It 'verifies with its recorded signing window' {
      $r = Test-BoltOnReleaseSignedFile -Path $script:SignedDll -UnsignedPath $script:UnsignedDll -Signer $script:Signer -SignStartUtc $script:A -SignEndUtc $script:B -TimestampSignerSha256 $script:Tsa
      $r.sha256 | Should -BeExactly 'b4a418bd6d4fde512928065f20647d740e3f67d10025f14c78f642e38507cd06'
      $r.secondsAfterStart | Should -Be -1.04
      $r.peEquivalent | Should -BeTrue
    }
    It 'refuses a signing window shifted by three seconds' {
      { Test-BoltOnReleaseSignedFile -Path $script:SignedDll -Signer $script:Signer -SignStartUtc $script:A.AddSeconds(3) -SignEndUtc $script:B.AddSeconds(3) -TimestampSignerSha256 $script:Tsa } | Should -Throw '*outside the recorded signing window*'
    }
    It 'refuses the unsigned input' {
      { Test-BoltOnReleaseSignedFile -Path $script:UnsignedDll -Signer $script:Signer -SignStartUtc $script:A -SignEndUtc $script:B -TimestampSignerSha256 $script:Tsa } | Should -Throw '*Authenticode status*'
    }
    It 'refuses another owner''s leaf as the pinned signer' {
      $other = Get-ApplicationReleaseOwnerSigner -Owner Consulting
      { Test-BoltOnReleaseSignedFile -Path $script:SignedDll -Signer $other -SignStartUtc $script:A -SignEndUtc $script:B -TimestampSignerSha256 $script:Tsa } | Should -Throw '*not the pinned*'
    }
    It 'refuses a different timestamp responder pin' {
      { Test-BoltOnReleaseSignedFile -Path $script:SignedDll -Signer $script:Signer -SignStartUtc $script:A -SignEndUtc $script:B -TimestampSignerSha256 ('0' * 64) } | Should -Throw '*not the pinned responder*'
    }
  }
}

Describe 'BoltOnRelease-5Stage plan, pipeline and runner contract' {
  BeforeAll {
    $tokens = $null; $errors = $null
    $ast = [Management.Automation.Language.Parser]::ParseFile($script:RunnerPath, [ref]$tokens, [ref]$errors)
    $script:RunnerErrors = $errors
    $script:ScriptParameters = @($ast.ParamBlock.Parameters | ForEach-Object { $_.Name.VariablePath.UserPath })
    $function = $ast.Find({ param($n) $n -is [Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -ceq 'Invoke-BoltOnReleaseBuildMasterStage' }, $true)
    $script:FunctionParameters = @($function.Body.ParamBlock.Parameters | ForEach-Object { $_.Name.VariablePath.UserPath })
    $script:MandatoryParameters = @($function.Body.ParamBlock.Parameters | Where-Object {
        $_.Attributes | Where-Object { $_ -is [Management.Automation.Language.AttributeAst] -and $_.TypeName.Name -ceq 'Parameter' -and ($_.NamedArguments | Where-Object { $_.ArgumentName -ceq 'Mandatory' }) }
      } | ForEach-Object { $_.Name.VariablePath.UserPath })
    $script:PlanArguments = [regex]::Match($script:Otter, 'Arguments: >>(?<a>.*?)>>', 'Singleline').Groups['a'].Value
  }

  It 'parses without errors' {
    $script:RunnerErrors.Count | Should -Be 0
  }

  It 'passes every mandatory runner parameter from the plan, so no stage can hang on a prompt' {
    foreach ($name in $script:MandatoryParameters) { $script:PlanArguments | Should -Match "(?<![A-Za-z])-$name " }
  }

  It 'passes only parameters the runner declares, at script and function level' {
    $passed = @([regex]::Matches($script:PlanArguments, '(?<![A-Za-z"$])-(?<n>[A-Z][A-Za-z]+) "') | ForEach-Object { $_.Groups['n'].Value } | Where-Object { $_ -cne 'File' })
    $passed.Count | Should -BeGreaterThan 15
    foreach ($name in $passed) {
      $script:ScriptParameters | Should -Contain $name
      $script:FunctionParameters | Should -Contain $name
    }
  }

  It 'runs pwsh non-interactively and with profiles' {
    $script:PlanArguments | Should -Match '-NonInteractive'
    $script:PlanArguments | Should -Not -Match '-NoProfile'
  }

  It 'carries no secret value, only a SecretName' {
    $code = ($script:Otter -split "`n" | Where-Object { $_ -notmatch '^\s*#' }) -join "`n"
    $code | Should -Not -Match '\$Decrypt\('
    $code | Should -Not -Match 'X-ApiKey'
    $script:PlanArguments | Should -Match '-ProGetApiKeySecretName "\$ProGetApiKeySecretName"'
  }

  It 'takes the stage from the pipeline stage name' {
    $script:PlanArguments | Should -Match '-Stage "\$PipelineStageName"'
  }

  It 'states the standing rule in the plan, the boundary and the runner' {
    foreach ($text in @($script:Otter, $script:RunnerText, (Get-Content -LiteralPath (Join-Path $script:Plans 'BoltOnReleaseAuthenticodeSigning.ps1') -Raw))) {
      $text | Should -Match 'Approve-BuildMasterStage'
      $text | Should -Match 'Start-BuildMasterDeployment -Force'
    }
  }

  It 'has Prepare and the five tiers in order, each running this plan' {
    @($script:Pipeline.Stages.Name) | Should -Be @('Prepare', 'Experimental', 'Development', 'Integration', 'QA', 'Production')
    foreach ($stage in $script:Pipeline.Stages) { $stage.Targets[0].ScriptId | Should -BeExactly 'global::BoltOnRelease-5Stage.otter' }
    $script:Pipeline.Stages[0].Targets[0].EnvironmentName | Should -BeExactly 'Experimental'
  }

  It 'configures no automatic approval on any stage' {
    foreach ($stage in $script:Pipeline.Stages) { @($stage.Gate.AutomaticApprovals).Count | Should -Be 0 }
  }

  It 'gates only Experimental, with one user approval' {
    foreach ($stage in $script:Pipeline.Stages) {
      @($stage.Gate.GroupApprovals).Count | Should -Be 0
      @($stage.Gate.UserApprovals).Count | Should -Be ($stage.Name -ceq 'Experimental' ? 1 : 0)
    }
    $approval = @($script:Pipeline.Stages | Where-Object Name -CEQ 'Experimental')[0].Gate.UserApprovals[0]
    $approval.Name | Should -BeExactly 'Admin'
    $approval.Description | Should -BeExactly 'Bill Approves signing'
  }

  It 'sets AutoPromote on every stage so one approval carries the release to its ceiling' {
    foreach ($stage in $script:Pipeline.Stages) { $stage.AutoPromote | Should -BeTrue }
  }

  It 'accepts exactly the pipeline stage names as runner stages' {
    $script:RunnerText | Should -Match "ValidateSet\('Prepare', 'Experimental', 'Development', 'Integration', 'QA', 'Production'\)"
  }

  It 'signs only after the preflight and only outside a dry run' {
    $dryReturn = $script:RunnerText.IndexOf('DRY RUN: nothing signed, uploaded or promoted')
    $firstSign = $script:RunnerText.IndexOf('(single attempt)')
    $clock = $script:RunnerText.IndexOf('Get-BoltOnReleaseClockOffset -Server')
    $clock | Should -BeGreaterThan 0
    $dryReturn | Should -BeGreaterThan $clock
    $firstSign | Should -BeGreaterThan $dryReturn
  }
}

Describe 'Coordinator BoltOn admission (Communications 0.1.3)' {
  BeforeAll {
    # The committed Ace section of Communications 0.1.3 (Ace d290b79), as a literal so the test needs no Ace checkout.
    $script:CommsSectionJson = @"
{
  "schemaVersion": 2,
  "productCode": "atap-consulting.coordinator-communications",
  "catalogProductId": "3dfbff4a-e472-4b83-bb7f-fd64e3b71ca8",
  "entryAssembly": "app/AceOutpost.BoltOn.CoordinatorCommunications.dll",
  "descriptorType": "AceOutpost.BoltOn.CoordinatorCommunications.CoordinatorCommunicationsBoltOnDescriptor",
  "privateData": [
    {
      "file": "atap-consulting.coordinator-communications.Host.sqlite",
      "schemaScripts": [
        { "path": "templates/V0001__Communications_Tables.sql", "sha256": "61B79417C8CC7CAF6874083EBF854FFBA41C02ADFBE4E3F2D0B38054A9F4E85E" },
        { "path": "templates/V0002__Communications_Seed.sql", "sha256": "801AD22F1C8A8DA14934CEC8D12DE04CC8AE9E5E6A051BE1C5C548FAB69A9050" }
      ],
      "provisioningBinding": "CommunicationsProvisioning"
    }
  ],
  "requires": [],
  "sharedAssemblies": [
    { "name": "AceOutpost.BoltOn.CoordinatorCommunications.Contracts", "version": "0.1.0", "compatibleFrom": "0.1.0", "path": "app/AceOutpost.BoltOn.CoordinatorCommunications.Contracts.dll" },
    { "name": "AceOutpost.BoltOn.CoordinationLifecycle.Contracts", "version": "0.1.0", "compatibleFrom": "0.1.0", "path": "app/AceOutpost.BoltOn.CoordinationLifecycle.Contracts.dll" }
  ],
  "exports": [
    { "contractAssembly": "AceOutpost.BoltOn.CoordinatorCommunications.Contracts", "type": "AceOutpost.BoltOn.CoordinatorCommunications.Contracts.ICoordinatorCommunicationsService", "name": "default" }
  ],
  "imports": [],
  "consents": []
}
"@
    $script:Comms = Get-BoltOnReleaseProduct -ProductId 'AceOutpost.BoltOn.CoordinatorCommunications'
    function New-CommsHashes {
      param([string[]]$ExtraTemplates = @())
      $h = [ordered]@{}
      foreach ($f in $script:Comms.AppFiles) { $h["app/$f"] = ('A' * 64) }
      $h['templates/V0001__Communications_Tables.sql'] = '61B79417C8CC7CAF6874083EBF854FFBA41C02ADFBE4E3F2D0B38054A9F4E85E'
      $h['templates/V0002__Communications_Seed.sql'] = '801AD22F1C8A8DA14934CEC8D12DE04CC8AE9E5E6A051BE1C5C548FAB69A9050'
      foreach ($t in $ExtraTemplates) { $h[$t] = ('B' * 64) }
      $h
    }
    function New-CommsSection { $script:CommsSectionJson | ConvertFrom-Json -AsHashtable -DateKind String }
  }

  It 'admits Communications with the Consulting signer 49A8C6D1 and its entry and two Contracts to sign' {
    $script:Comms.Status | Should -BeExactly 'Admitted'
    $script:Comms.Owner | Should -BeExactly 'Consulting'
    $signer = Get-ApplicationReleaseOwnerSigner -Owner $script:Comms.Owner
    $signer.Thumbprint | Should -BeExactly 'C7E6877A2E0FDA79D3FDA98E516E77BC914615A6'
    $signer.LeafSha256 | Should -BeExactly '49A8C6D1BC13C07B1B098BE1CB5544154A94EFD192E3336A99AF806486E51F26'
    @($script:Comms.SignedFiles) | Should -Be @('app/AceOutpost.BoltOn.CoordinationLifecycle.Contracts.dll', 'app/AceOutpost.BoltOn.CoordinatorCommunications.Contracts.dll', 'app/AceOutpost.BoltOn.CoordinatorCommunications.dll')
    @($script:Comms.RetainedSignedFiles) | Should -Be @('app/ATAP.Utilities.BoltOnFoundation.Interfaces.dll')
    @($script:Comms.AppFiles).Count | Should -Be 26
    foreach ($s in @($script:Comms.SignedFiles) + @($script:Comms.RetainedSignedFiles)) { @($script:Comms.AppFiles | ForEach-Object { "app/$_" }) | Should -Contain $s }
    $script:Comms.TargetFramework | Should -BeExactly 'net10.0'
    $script:Comms.BuildOutputFolder | Should -BeExactly 'release_win-x64'
    $script:Comms.ProjectLockFiles | Should -BeExactly 'EachProject'
    $script:Comms.EmbeddedSqlResourcePrefix | Should -BeExactly 'Communications.Schema.'
    $script:Comms.SectionPath | Should -BeExactly 'Deployment/BoltOnRelease/Sections/Communications-boltOn-Final.json'
    $script:Comms.NuGetLockFile | Should -BeExactly 'AceOutpost.BoltOn.CoordinatorCommunications/packages.win-x64.lock.json'
  }

  It 'admits Orchestrator with the Consulting signer, its entry and Contracts to sign, and the 0.1.2 app/ list' {
    $o = Get-BoltOnReleaseProduct -ProductId 'AceOutpost.BoltOn.Orchestrator'
    $o.Status | Should -BeExactly 'Admitted'
    (Get-ApplicationReleaseOwnerSigner -Owner $o.Owner).LeafSha256 | Should -BeExactly '49A8C6D1BC13C07B1B098BE1CB5544154A94EFD192E3336A99AF806486E51F26'
    @($o.SignedFiles) | Should -Be @('app/AceOutpost.BoltOn.Orchestrator.Contracts.dll', 'app/AceOutpost.BoltOn.Orchestrator.dll')
    @($o.RetainedSignedFiles) | Should -Be @('app/ATAP.Utilities.BoltOnFoundation.Interfaces.dll')
    @($o.AppFiles).Count | Should -Be 22
    @($o.AppFiles | Select-Object -Unique).Count | Should -Be 22
    foreach ($s in @($o.SignedFiles) + @($o.RetainedSignedFiles) + @($o.EntryFile)) { @($o.AppFiles | ForEach-Object { "app/$_" }) | Should -Contain $s }
    $o.TestProjectPath | Should -BeExactly 'AceOutpost.BoltOn.Orchestrator/tests/AceOutpost.BoltOn.Orchestrator.UnitTests/AceOutpost.BoltOn.Orchestrator.UnitTests.csproj'
    $o.NuGetLockFile | Should -BeExactly 'AceOutpost.BoltOn.Orchestrator/packages.win-x64.lock.json'
    $o.DescriptorType | Should -BeExactly 'AceOutpost.BoltOn.Orchestrator.OrchestratorBoltOnDescriptor'
    $o.PrivateDataFile | Should -BeExactly 'atap-consulting.coordinator-orchestrator.Host.sqlite'
    $o.TargetFramework | Should -BeExactly 'net10.0'
    $o.BuildOutputFolder | Should -BeExactly 'release_win-x64'
    $o.EmbeddedSqlResourcePrefix | Should -BeExactly 'Orchestrator.Migrations.'
    $o.SectionPath | Should -BeExactly 'Deployment/BoltOnRelease/Sections/Orchestrator-boltOn-Final.json'
    $o.ProjectLockFiles | Should -BeExactly 'EachProject'
  }

  It 'keeps the AIProxy build framework, resource prefix and minimal section' {
    $p = Get-BoltOnReleaseProduct -ProductId 'ATAP.Utilities.BoltOns.AIProxy'
    $p.TargetFramework | Should -BeExactly 'net10.0-windows'
    $p.BuildOutputFolder | Should -BeExactly 'release_net10.0-windows_win-x64'
    $p.ProjectLockFiles | Should -BeExactly 'Product'
    $p.EmbeddedSqlResourcePrefix | Should -BeExactly 'ATAP.Utilities.BoltOns.AIProxy.'
    $p.SectionPath | Should -BeNullOrEmpty
  }

  It 'gives every product row the same members' {
    $names = @((Get-BoltOnReleaseProductRows)[0].PSObject.Properties.Name)
    foreach ($row in Get-BoltOnReleaseProductRows) { @($row.PSObject.Properties.Name) | Should -Be $names }
    $names | Should -Contain 'TargetFramework'
    $names | Should -Contain 'EmbeddedSqlResourcePrefix'
    $names | Should -Contain 'SectionPath'
    $names | Should -Contain 'BuildOutputFolder'
    $names | Should -Contain 'ProjectLockFiles'
  }

  It 'resolves the committed section into exactly the released 0.1.2 boltOn object' {
    $resolved = Resolve-BoltOnReleaseSection -Section (New-CommsSection) -Product $script:Comms -PayloadHashes (New-CommsHashes)
    @($resolved.Keys) | Should -Be @('schemaVersion', 'productCode', 'catalogProductId', 'entryAssembly', 'descriptorType', 'privateData', 'requires', 'sharedAssemblies', 'exports', 'imports', 'consents')
    $resolved.privateData[0].provisioningBinding | Should -BeExactly 'CommunicationsProvisioning'
    @($resolved.privateData[0].schemaScripts | ForEach-Object { $_.path }) | Should -Be @('templates/V0001__Communications_Tables.sql', 'templates/V0002__Communications_Seed.sql')
    $released = 'D:\ATAPArtifacts\AgentWork\Sprint0017\Coordinator-BoltOn-Publisher-20261207\Communications-012-Private-Pack-20261208\Package\AceOutpost.BoltOn.CoordinatorCommunications-0.1.2-ReleaseManifest.json'
    if (Test-Path -LiteralPath $released) {
      # The test literal has one export; compare everything but exports with the released object.
      $expected = (Get-Content -LiteralPath $released -Raw | ConvertFrom-Json -AsHashtable).boltOn
      foreach ($k in 'schemaVersion', 'productCode', 'catalogProductId', 'entryAssembly', 'descriptorType', 'privateData', 'requires', 'sharedAssemblies', 'imports', 'consents') {
        ($resolved[$k] | ConvertTo-Json -Depth 8 -Compress) | Should -BeExactly ($expected[$k] | ConvertTo-Json -Depth 8 -Compress)
      }
    }
  }

  It 'fills a schema script hash the section leaves out' {
    $section = New-CommsSection
    $section.privateData[0].schemaScripts[1].Remove('sha256')
    $resolved = Resolve-BoltOnReleaseSection -Section $section -Product $script:Comms -PayloadHashes (New-CommsHashes)
    $resolved.privateData[0].schemaScripts[1].sha256 | Should -BeExactly '801AD22F1C8A8DA14934CEC8D12DE04CC8AE9E5E6A051BE1C5C548FAB69A9050'
  }

  It 'refuses a section that <Case>' -ForEach @(
    @{ Case = 'is section schema 1'; Edit = { param($s) $s.schemaVersion = 1 }; Extra = @(); Message = '*section schema 2*' }
    @{ Case = 'carries hostContract'; Edit = { param($s) $s.hostContract = @{} }; Extra = @(); Message = '*exactly these members*' }
    @{ Case = 'lacks consents'; Edit = { param($s) $s.Remove('consents') }; Extra = @(); Message = '*exactly these members*' }
    @{ Case = 'names another product'; Edit = { param($s) $s.productCode = 'atap-consulting.coordinator-orchestrator' }; Extra = @(); Message = '*productCode*differs*' }
    @{ Case = 'names another descriptor'; Edit = { param($s) $s.descriptorType = 'X.Y' }; Extra = @(); Message = '*descriptorType*differs*' }
    @{ Case = 'declares consents'; Edit = { param($s) $s.consents = @(@{ consentId = 'c' }) }; Extra = @(); Message = '*declares consents*' }
    @{ Case = 'names another store'; Edit = { param($s) $s.privateData[0].file = 'Other.sqlite' }; Extra = @(); Message = '*exactly one private store*' }
    @{ Case = 'keeps databaseSchemaVersion'; Edit = { param($s) $s.privateData[0].databaseSchemaVersion = 1 }; Extra = @(); Message = '*members other than*' }
    @{ Case = 'has a non-identifier binding'; Edit = { param($s) $s.privateData[0].provisioningBinding = 'temp.Bad' }; Extra = @(); Message = '*not an identifier*' }
    @{ Case = 'declares a wrong script hash'; Edit = { param($s) $s.privateData[0].schemaScripts[0].sha256 = ('C' * 64) }; Extra = @(); Message = '*hash that differs*' }
    @{ Case = 'names a script the payload lacks'; Edit = { param($s) $s.privateData[0].schemaScripts[0].path = 'templates/V0009__Missing.sql' }; Extra = @(); Message = '*not a templates/ member*' }
    @{ Case = 'omits a template the payload ships (a retired script)'; Edit = { param($s) }; Extra = @('templates/0001-Tables.sql'); Message = '*differ from the payload*' }
    @{ Case = 'lists a script twice'; Edit = { param($s) $s.privateData[0].schemaScripts = @($s.privateData[0].schemaScripts[0], $s.privateData[0].schemaScripts[0]) }; Extra = @(); Message = '*listed twice*' }
    @{ Case = 'shares an assembly the payload lacks'; Edit = { param($s) $s.sharedAssemblies[0].path = 'app/Missing.dll' }; Extra = @(); Message = '*not a payload member*' }
    @{ Case = 'has a non-array imports'; Edit = { param($s) $s.imports = 'none' }; Extra = @(); Message = '*must be a JSON array*' }
  ) {
    $section = New-CommsSection
    & $Edit $section
    { Resolve-BoltOnReleaseSection -Section $section -Product $script:Comms -PayloadHashes (New-CommsHashes -ExtraTemplates $Extra) } | Should -Throw $Message
  }

  It 'has the runner build with the row framework and check templates against the row resource prefix' {
    $script:RunnerText | Should -Not -Match "'net10\.0-windows'"
    $script:RunnerText | Should -Match "'--framework', \`$product\.TargetFramework"
    $script:RunnerText.Contains('bin\$(Split-Path -Leaf (Split-Path -Parent $product.ProjectPath))\$($product.BuildOutputFolder)') | Should -BeTrue
    $script:RunnerText | Should -Not -Match 'release_net10'
    $script:RunnerText | Should -Match '\$resource = \$product\.EmbeddedSqlResourcePrefix \+'
  }

  It 'has the runner pass a global lock path only for a single-lock product, and RuntimeIdentifier for an each-project one' {
    $script:RunnerText.Contains("(`$product.ProjectLockFiles -ceq 'EachProject') ? @('-p:RuntimeIdentifier=win-x64') : @(`"-p:NuGetLockFilePath=`$nuGetLockFilePath`")") | Should -BeTrue
    $script:RunnerText.Contains("-p:BuildProjectReferences=`$((`$product.ProjectLockFiles -ceq 'EachProject') ? 'true' : 'false')") | Should -BeTrue
  }

  It 'has the runner freeze the committed section at Prepare and re-resolve it against the packed payload' {
    $prepare = $script:RunnerText.IndexOf("if (`$Stage -ceq 'Prepare') {")
    $freeze = $script:RunnerText.IndexOf('$section = Resolve-BoltOnReleaseSection -Section (Get-Content -LiteralPath $sectionFile')
    $freeze | Should -BeGreaterThan $prepare
    $script:RunnerText | Should -Match 'section = \$section; sectionSource = \$sectionSource'
    $script:RunnerText | Should -Match '\$section = Resolve-BoltOnReleaseSection -Section \(\$Request\.section \| ConvertTo-Json'
    $script:RunnerText | Should -Match 'binding = \$binding'
  }
}

Describe 'BoltOnRelease runner child process arguments' {
  BeforeAll {
    # Dot-sourcing the runner defines its functions only (its entry point runs under pwsh -File).
    . $script:RunnerPath
    $script:EchoScript = Join-Path $TestDrive 'Echo-Arguments.ps1'
    Set-Content -LiteralPath $script:EchoScript -Value 'param($hostDirList) "count=$($args.Count) hostDirList=[$hostDirList]"' -Encoding utf8NoBOM
  }

  It 'passes an empty argument to the child, as the descriptor probe does when HostAssemblyDirectories is empty' {
    # Communications 0.1.3 build 21714 failed packing because '' did not bind to ArgumentList (deployment 23418).
    $run = Invoke-BoltOnReleaseProcess -FilePath ([Environment]::ProcessPath) -ArgumentList @('-NoLogo', '-NonInteractive', '-File', $script:EchoScript, '-hostDirList', '')
    $run.ExitCode | Should -Be 0
    $run.StdOut | Should -Match 'count=0 hostDirList=\[\]'
  }
}

Describe 'BoltOn upload streams (C5 option A)' {
  BeforeAll {
    $script:UsComms = Get-BoltOnReleaseProduct -ProductId 'AceOutpost.BoltOn.CoordinatorCommunications'
    $script:UsSectionJson = @"
{
  "schemaVersion": 2,
  "productCode": "atap-consulting.coordinator-communications",
  "catalogProductId": "3dfbff4a-e472-4b83-bb7f-fd64e3b71ca8",
  "entryAssembly": "app/AceOutpost.BoltOn.CoordinatorCommunications.dll",
  "descriptorType": "AceOutpost.BoltOn.CoordinatorCommunications.CoordinatorCommunicationsBoltOnDescriptor",
  "privateData": [ { "file": "atap-consulting.coordinator-communications.Host.sqlite", "schemaScripts": [ { "path": "templates/V0001__Communications_Tables.sql" } ], "provisioningBinding": "CommunicationsProvisioning" } ],
  "requires": [], "sharedAssemblies": [], "exports": [], "imports": [], "consents": []
}

"@
    function New-UsSection { $script:UsSectionJson | ConvertFrom-Json -AsHashtable -DateKind String }
    function New-UsHashes { [ordered]@{ 'app/AceOutpost.BoltOn.CoordinatorCommunications.dll' = ('A' * 64); 'templates/V0001__Communications_Tables.sql' = ('B' * 64) } }
    function New-UsProduct([object[]]$Streams) {
      $p = $script:UsComms.PSObject.Copy()
      $p.UploadStreams = $Streams
      $p
    }

    # A minimal valid schema-3 manifest input, AIProxy-shaped, for the pinned pack library.
    $script:UsLibrary = Join-Path $script:Plans 'BoltOnPack'
    function Invoke-UsManifest([object]$Streams, [bool]$PolicyHasStreams, [object[]]$PolicyStreams) {
      Set-StrictMode -Off
      . (Join-Path $script:UsLibrary 'BoltOnManifest.ps1')
      $id = 'ATAP.Utilities.BoltOns.AIProxy'
      $rows = @(
        [ordered]@{ path = "app/$id.dll"; sizeBytes = [long]10; checksumSha256 = ('C' * 64); timestampCertificateSha256 = ('D' * 64) }
        [ordered]@{ path = 'templates/V0001__AiProxy.sql'; sizeBytes = [long]5; checksumSha256 = ('E' * 64) }
      )
      $section = [ordered]@{
        schemaVersion = 2; productCode = 'atap-foundation.ai-proxy'; catalogProductId = '78c470a2-663a-45a9-848a-2fc8ffaa9038'
        entryAssembly = "app/$id.dll"; descriptorType = 'ATAP.Utilities.BoltOns.AIProxy.AiProxyBoltOnDescriptor'
        privateData = @([ordered]@{ file = 'AiProxy.Host.sqlite'; schemaScripts = @([ordered]@{ path = 'templates/V0001__AiProxy.sql'; sha256 = ('E' * 64) }) })
        requires = @(); sharedAssemblies = @(); exports = @(); imports = @(); consents = @()
      }
      if ($null -ne $Streams) { $section['uploadStreams'] = $Streams }
      $policy = @{ productId = $id; code = 'atap-foundation.ai-proxy'; catalog = '78c470a2-663a-45a9-848a-2fc8ffaa9038'; store = 'AiProxy.Host.sqlite'; binding = $null; descriptorType = 'X'; scripts = @('templates/V0001__AiProxy.sql') }
      if ($PolicyHasStreams) { $policy['uploadStreams'] = [string[]]$PolicyStreams }
      $bytes = New-CoordinatorCandidateManifestBytes -ProductId $id -Version '0.1.12' -RuntimeIdentifier 'win-x64' -BuildProductVersion '0.1.12.4+abc' `
        -SizeBytes 100 -ArchiveSha256 ('F' * 64) -CertificateSha256 ('1' * 64) -RootSha256 ('2' * 64) -Rows $rows -BoltOn $section -CoordinatorPolicy $policy
      [Text.Encoding]::UTF8.GetString($bytes) | ConvertFrom-Json -AsHashtable
    }
  }

  It 'declares AISupervisorExchange for AIProxy and no streams for every other product' {
    @(Get-BoltOnReleaseUploadStreams -Product (Get-BoltOnReleaseProduct -ProductId 'ATAP.Utilities.BoltOns.AIProxy')) | Should -BeExactly @('AISupervisorExchange')
    foreach ($row in Get-BoltOnReleaseProductRows | Where-Object ProductId -cne 'ATAP.Utilities.BoltOns.AIProxy') {
      $row.PSObject.Properties.Name | Should -Contain 'UploadStreams'
      @(Get-BoltOnReleaseUploadStreams -Product $row).Count | Should -Be 0
    }
  }

  It 'accepts a well-formed stream list (<Case>)' -ForEach @(
    @{ Case = 'empty'; Streams = @() }
    @{ Case = 'one'; Streams = @('AISupervisorExchange') }
    @{ Case = 'ordinal order, capitals before lower case'; Streams = @('AB', 'Aa') }
    @{ Case = 'sixteen'; Streams = @(1..16 | ForEach-Object { 'S{0:D2}' -f $_ }) }
  ) {
    { Assert-BoltOnReleaseUploadStreamList -Streams $Streams -Label 'Test' } | Should -Not -Throw
  }

  It 'refuses a stream list that <Case>' -ForEach @(
    @{ Case = 'has seventeen names'; Streams = @(1..17 | ForEach-Object { 'S{0:D2}' -f $_ }); Message = '*at most 16*' }
    @{ Case = 'has a non-string entry'; Streams = @(4); Message = '*is not a name*' }
    @{ Case = 'has an empty name'; Streams = @(''); Message = '*is not a name*' }
    @{ Case = 'has a name starting with a digit'; Streams = @('1Stream'); Message = '*is not a name*' }
    @{ Case = 'has a name with a hyphen'; Streams = @('AI-Supervisor'); Message = '*is not a name*' }
    @{ Case = 'has a name of 65 characters'; Streams = @('A' * 65); Message = '*is not a name*' }
    @{ Case = 'repeats a name'; Streams = @('AISupervisorExchange', 'AISupervisorExchange'); Message = '*more than once*' }
    @{ Case = 'is out of ordinal order'; Streams = @('Aa', 'AB'); Message = '*ordinal order*' }
    @{ Case = 'has a name starting with a lower-case letter'; Streams = @('aISupervisorExchange'); Message = '*is not a name*' }
  ) {
    { Assert-BoltOnReleaseUploadStreamList -Streams $Streams -Label 'Test' } | Should -Throw $Message
  }

  It 'resolves a section without uploadStreams for a product that declares none, and adds no member' {
    $resolved = Resolve-BoltOnReleaseSection -Section (New-UsSection) -Product $script:UsComms -PayloadHashes (New-UsHashes)
    $resolved.Contains('uploadStreams') | Should -BeFalse
    @($resolved.Keys).Count | Should -Be 11
  }

  It 'resolves a section whose uploadStreams equals the row, as the twelfth member' {
    $section = New-UsSection
    $section['uploadStreams'] = @('AISupervisorExchange')
    $resolved = Resolve-BoltOnReleaseSection -Section $section -Product (New-UsProduct @('AISupervisorExchange')) -PayloadHashes (New-UsHashes)
    @($resolved.Keys)[-1] | Should -BeExactly 'uploadStreams'
    @($resolved.uploadStreams) | Should -BeExactly @('AISupervisorExchange')
    ($resolved | ConvertTo-Json -Depth 8 -Compress) | Should -Match '"uploadStreams":\["AISupervisorExchange"\]'
  }

  It 'refuses a section whose uploadStreams <Case>' -ForEach @(
    @{ Case = 'is present when the row declares none'; Row = @(); Value = @('AISupervisorExchange'); Absent = $false; Message = '*differ from the product row*' }
    @{ Case = 'is absent when the row declares streams'; Row = @('AISupervisorExchange'); Value = $null; Absent = $true; Message = '*has no uploadStreams*' }
    @{ Case = 'is an empty array'; Row = @(); Value = @(); Absent = $false; Message = '*is empty*Leave the member out*' }
    @{ Case = 'is a string, not an array'; Row = @('AISupervisorExchange'); Value = 'AISupervisorExchange'; Absent = $false; Message = '*must be a JSON array*' }
    @{ Case = 'is in another case'; Row = @('AISupervisorExchange'); Value = @('AiSupervisorExchange'); Absent = $false; Message = '*differ from the product row*' }
    @{ Case = 'repeats a stream'; Row = @('AISupervisorExchange'); Value = @('AISupervisorExchange', 'AISupervisorExchange'); Absent = $false; Message = '*more than once*' }
    @{ Case = 'has a non-string entry'; Row = @('AISupervisorExchange'); Value = @(7); Absent = $false; Message = '*is not a name*' }
    @{ Case = 'names a stream the row does not'; Row = @('AISupervisorExchange'); Value = @('AISupervisorExchange', 'Other'); Absent = $false; Message = '*differ from the product row*' }
  ) {
    $section = New-UsSection
    if (-not $Absent) { $section['uploadStreams'] = $Value }
    { Resolve-BoltOnReleaseSection -Section $section -Product (New-UsProduct $Row) -PayloadHashes (New-UsHashes) } | Should -Throw $Message
  }

  It 'refuses the member under another spelling' {
    $section = New-UsSection
    $section['UploadStreams'] = @('AISupervisorExchange')
    { Resolve-BoltOnReleaseSection -Section $section -Product $script:UsComms -PayloadHashes (New-UsHashes) } | Should -Throw '*exactly these members*'
  }

  It 'writes uploadStreams into the signed manifest only when the product declares streams' {
    $with = Invoke-UsManifest -Streams ([string[]]@('AISupervisorExchange')) -PolicyHasStreams $true -PolicyStreams @('AISupervisorExchange')
    @($with.boltOn.uploadStreams) | Should -BeExactly @('AISupervisorExchange')
    @($with.boltOn.Keys)[-1] | Should -BeExactly 'uploadStreams'
    $without = Invoke-UsManifest -Streams $null -PolicyHasStreams $true -PolicyStreams @()
    $without.boltOn.Contains('uploadStreams') | Should -BeFalse
    $legacy = Invoke-UsManifest -Streams $null -PolicyHasStreams $false -PolicyStreams @()
    @($legacy.boltOn.Keys).Count | Should -Be 11
  }

  It 'has the pack library refuse uploadStreams that <Case>' -ForEach @(
    @{ Case = 'the product does not declare'; Streams = [string[]]@('AISupervisorExchange'); Has = $true; Policy = @(); Message = '*non-empty, valid list*' }
    @{ Case = 'arrive with no policy list'; Streams = [string[]]@('AISupervisorExchange'); Has = $false; Policy = @(); Message = '*non-empty, valid list*' }
    @{ Case = 'are missing'; Streams = $null; Has = $true; Policy = @('AISupervisorExchange'); Message = '*requires the uploadStreams*' }
    @{ Case = 'are empty'; Streams = [string[]]@(); Has = $true; Policy = @(); Message = '*non-empty, valid list*' }
    @{ Case = 'differ in case'; Streams = [string[]]@('AiSupervisorExchange'); Has = $true; Policy = @('AISupervisorExchange'); Message = '*non-empty, valid list*' }
    @{ Case = 'hold a non-string'; Streams = @(5); Has = $true; Policy = @('AISupervisorExchange'); Message = '*non-empty, valid list*' }
  ) {
    { Invoke-UsManifest -Streams $Streams -PolicyHasStreams $Has -PolicyStreams $Policy } | Should -Throw $Message
  }

  It 'pins the edited pack library' {
    $pins = Get-BoltOnReleasePackLibraryPins
    foreach ($name in $pins.Keys) { (Get-FileHash -LiteralPath (Join-Path $script:UsLibrary $name) -Algorithm SHA256).Hash | Should -BeExactly $pins[$name] }
  }

  It 'has the runner freeze the streams at Prepare, show them to Bill, recheck them later and pass them to the pack' {
    $script:RunnerText | Should -Match ([regex]::Escape('$uploadStreams = @(Get-BoltOnReleaseUploadStreams -Product $product)'))
    $script:RunnerText | Should -Match ([regex]::Escape('uploadStreams = [string[]]$uploadStreams'))
    $script:RunnerText | Should -Match ([regex]::Escape('- Upload streams declared to Core:'))
    $script:RunnerText | Should -Match ([regex]::Escape("throw 'The upload streams changed since Prepare.'"))
    $script:RunnerText | Should -Match ([regex]::Escape("if (`$streams.Count) { `$section['uploadStreams'] = `$streams }"))
    $script:RunnerText | Should -Match ([regex]::Escape('scripts = $scripts; uploadStreams = $streams }'))
  }

  It 'names version.json tier, not atapCeilingTier, everywhere in the plans (SC-0606)' {
    foreach ($file in Get-ChildItem -LiteralPath $script:Plans -Filter '*BoltOnRelease*.ps1') {
      (Get-Content -LiteralPath $file.FullName -Raw) | Should -Not -Match 'atapCeilingTier'
    }
  }
}

Describe 'BoltOn release source inputs (N10 item 3: wider dirty check)' {
  BeforeAll {
    $script:Repo = Join-Path $TestDrive 'repo'
    function New-Csproj([string]$Relative, [string[]]$References = @()) {
      $full = Join-Path $script:Repo $Relative; New-Item -ItemType Directory -Force -Path (Split-Path -Parent $full) | Out-Null
      $items = ($References | ForEach-Object { "<ProjectReference Include=`"$_`" />" }) -join ''
      Set-Content -LiteralPath $full -Value "<Project Sdk=`"Microsoft.NET.Sdk`"><ItemGroup>$items</ItemGroup></Project>"
    }
    New-Csproj 'Product/Product.csproj' @('..\Product.Contracts\Product.Contracts.csproj', '..\Shared\Shared.csproj')
    New-Csproj 'Product.Contracts/Product.Contracts.csproj' @('..\Shared\Shared.csproj')
    New-Csproj 'Shared/Shared.csproj'
    New-Csproj 'Product/tests/Product.Tests/Product.Tests.csproj' @('..\..\Product.csproj', '..\..\..\TestKit\TestKit.csproj')
    New-Csproj 'TestKit/TestKit.csproj'
    New-Csproj 'Unrelated/Unrelated.csproj'
    $script:Product = [pscustomobject]@{ ProjectPath = 'Product/Product.csproj'; TestProjectPath = 'Product/tests/Product.Tests/Product.Tests.csproj'
      SectionPath = 'Deployment/BoltOnRelease/Sections/Product-boltOn-Final.json'; NuGetLockFile = 'Product/packages.lock.json' }
    $script:Inputs = @(Get-BoltOnReleaseSourceInputPaths -SourceRoot $script:Repo -Product $script:Product)
  }

  It 'covers the whole ProjectReference closure of the product and its tests, and nothing unrelated' {
    foreach ($folder in 'Product', 'Product.Contracts', 'Shared', 'Product/tests/Product.Tests', 'TestKit') { $script:Inputs | Should -Contain $folder }
    $script:Inputs | Should -Not -Contain 'Unrelated'
  }

  It 'covers the section file, the lock file and the pipeline files' {
    $script:Inputs | Should -Contain 'Deployment/BoltOnRelease/Sections/Product-boltOn-Final.json'
    $script:Inputs | Should -Contain 'Product/packages.lock.json'
    $script:Inputs | Should -Contain 'src/ATAP.Utilities.BuildTooling.BuildMaster/Plans'
  }

  It 'covers root and intermediate MSBuild and SDK inputs, existing or not' {
    foreach ($name in 'Directory.Build.props', 'Directory.Build.targets', 'Directory.Packages.props', 'global.json', 'NuGet.config', '.editorconfig') {
      $script:Inputs | Should -Contain $name
      $script:Inputs | Should -Contain "Product/tests/$name"
    }
  }

  It 'returns ordinal-sorted, unique, forward-slash paths' {
    $sorted = [string[]]$script:Inputs.Clone(); [Array]::Sort($sorted, [StringComparer]::Ordinal)
    ($script:Inputs -join '|') | Should -BeExactly ($sorted -join '|')
    @($script:Inputs | Sort-Object -Unique -CaseSensitive).Count | Should -Be $script:Inputs.Count
    $script:Inputs | Where-Object { $_ -match '\\' } | Should -BeNullOrEmpty
  }

  It 'accepts a product row without section, lock or test project properties' {
    $bare = [pscustomobject]@{ ProjectPath = 'Shared/Shared.csproj' }
    @(Get-BoltOnReleaseSourceInputPaths -SourceRoot $script:Repo -Product $bare) | Should -Contain 'Shared'
  }

  It 'refuses a ProjectReference outside the repository' {
    New-Csproj 'Escapes/Escapes.csproj' @('..\..\outside\Outside.csproj')
    { Get-BoltOnReleaseSourceInputPaths -SourceRoot $script:Repo -Product ([pscustomobject]@{ ProjectPath = 'Escapes/Escapes.csproj' }) } | Should -Throw '*outside the repository*'
  }

  It 'refuses a missing referenced project' {
    New-Csproj 'Dangling/Dangling.csproj' @('..\Missing\Missing.csproj')
    { Get-BoltOnReleaseSourceInputPaths -SourceRoot $script:Repo -Product ([pscustomobject]@{ ProjectPath = 'Dangling/Dangling.csproj' }) } | Should -Throw '*absent*Missing/Missing.csproj*'
  }

  It 'follows explicit Imports transitively and skips SDK imports (DC-1)' {
    $p = Join-Path $script:Repo 'Importer/Importer.csproj'; New-Item -ItemType Directory -Force -Path (Split-Path -Parent $p), (Join-Path $script:Repo 'build') | Out-Null
    Set-Content -LiteralPath $p -Value '<Project Sdk="Microsoft.NET.Sdk"><Import Project="..\build\Theme.targets" /><Import Project="Sdk.targets" Sdk="Microsoft.NET.Sdk" /></Project>'
    Set-Content -LiteralPath (Join-Path $script:Repo 'build/Theme.targets') -Value '<Project><Import Project="Inner.props" /></Project>'
    Set-Content -LiteralPath (Join-Path $script:Repo 'build/Inner.props') -Value '<Project />'
    $inputs = @(Get-BoltOnReleaseSourceInputPaths -SourceRoot $script:Repo -Product ([pscustomobject]@{ ProjectPath = 'Importer/Importer.csproj' }))
    $inputs | Should -Contain 'build/Theme.targets'
    $inputs | Should -Contain 'build/Inner.props'
    $inputs | Where-Object { $_ -like '*Sdk.targets' } | Should -BeNullOrEmpty
    $inputs | Should -Contain 'Importer'
  }

  It 'refuses an Import outside the repository, a missing one and an unresolvable one (DC-1)' -TestCases @(
    @{ Name = 'ImportOut'; Import = '..\..\outside\x.targets'; Expect = '*outside the repository*' }
    @{ Name = 'ImportMissing'; Import = 'nothere.props'; Expect = '*absent*nothere.props*' }
    @{ Name = 'ImportProperty'; Import = '$(SolutionDir)x.props'; Expect = '*cannot be resolved*' }
    @{ Name = 'ImportWildcard'; Import = '*.props'; Expect = '*cannot be resolved*' }
  ) {
    $p = Join-Path $script:Repo "$Name/$Name.csproj"; New-Item -ItemType Directory -Force -Path (Split-Path -Parent $p) | Out-Null
    Set-Content -LiteralPath $p -Value "<Project Sdk=`"Microsoft.NET.Sdk`"><Import Project=`"$Import`" /></Project>"
    { Get-BoltOnReleaseSourceInputPaths -SourceRoot $script:Repo -Product ([pscustomobject]@{ ProjectPath = "$Name/$Name.csproj" }) } | Should -Throw $Expect
  }

  It 'is what the runner passes to git status' {
    $script:RunnerText | Should -Match 'Get-BoltOnReleaseSourceInputPaths -SourceRoot \$sourceFull -Product \$product'
    $script:RunnerText | Should -Match 'status --porcelain --untracked-files=all -- \$inputPaths'
  }

  It 'covers the Contracts projects of the frozen Orchestrator 0.1.3 source' -Skip:(-not (Test-Path -LiteralPath 'D:\ATAPArtifacts\FrozenWorktrees\BoltOnRelease-Ace-7625aa5\AceOutpost.BoltOn.Orchestrator\AceOutpost.BoltOn.Orchestrator.csproj')) {
    $inputs = @(Get-BoltOnReleaseSourceInputPaths -SourceRoot 'D:\ATAPArtifacts\FrozenWorktrees\BoltOnRelease-Ace-7625aa5' -Product (Get-BoltOnReleaseProduct -ProductId 'AceOutpost.BoltOn.Orchestrator'))
    $inputs | Should -Contain 'AceOutpost.BoltOn.Orchestrator'
    $inputs | Should -Contain 'AceOutpost.BoltOn.Orchestrator.Contracts'
    $inputs | Should -Contain 'Deployment/BoltOnRelease/Sections/Orchestrator-boltOn-Final.json'
  }
}

Describe 'AIProxy package consent contract' {
  BeforeAll {
    . $script:RunnerPath
  }
  BeforeEach {
    $terms = Get-BoltOnReleaseCaptureTerms 'ATAP.Utilities.BoltOns.AIProxy' '0.1.13'
    $source = Join-Path $script:Plans 'tests/fixtures/capture.AIProxyCapture.v2.md'
    $payload = @{ 'consents/capture.AIProxyCapture.v2.md' = [IO.File]::ReadAllBytes($source) }
    $declared = [pscustomobject]@{ ConsentId = 'capture'; Version = 'AIProxyCapture.v2'
      TermsPackagePath = 'consents/capture.AIProxyCapture.v2.md'; TermsSha256 = (Get-FileHash -LiteralPath $source).Hash }
    $probe = [pscustomobject]@{ ConsentsMemberPresent = $true; Consents = @($declared) }
  }
  It 'requires the committed text, descriptor and exact release to agree' {
    { Assert-BoltOnReleaseCaptureTerms $terms $probe $payload } | Should -Not -Throw
    Get-BoltOnReleaseCaptureTerms 'ATAP.Utilities.BoltOns.AIProxy' '0.1.12' | Should -BeNullOrEmpty
    Get-BoltOnReleaseCaptureTerms 'AceOutpost.BoltOn.Orchestrator' '0.1.13' | Should -BeNullOrEmpty
    { Assert-BoltOnReleaseCaptureTerms $null $probe $payload } | Should -Throw
    { Assert-BoltOnReleaseCaptureTerms $null @{ Consents = @() } @{} } | Should -Not -Throw
  }
  It 'pins the same capture terms for the exact AIProxy <_> release' -ForEach @('0.1.14', '0.1.15', '0.1.16', '0.1.17', '0.1.18', '0.1.19', '0.1.20', '0.1.21', '0.1.22', '0.1.23') {
    $successor = Get-BoltOnReleaseCaptureTerms 'ATAP.Utilities.BoltOns.AIProxy' $_
    $successor.version | Should -BeExactly 'AIProxyCapture.v2'
    { Assert-BoltOnReleaseCaptureTerms $successor $probe $payload } | Should -Not -Throw
    Get-BoltOnReleaseCaptureTerms 'ATAP.Utilities.BoltOns.AIProxy' "$_-pre" | Should -BeNullOrEmpty
    Get-BoltOnReleaseCaptureTerms 'ATAP.Utilities.BoltOns.AIProxy' "$_+metadata" | Should -BeNullOrEmpty
    Get-BoltOnReleaseCaptureTerms 'AceOutpost.BoltOn.Orchestrator' $_ | Should -BeNullOrEmpty
  }
  It 'pins the new capture terms of the AIProxy source for the exact 0.1.24 release' {
    $new = Get-BoltOnReleaseCaptureTerms 'ATAP.Utilities.BoltOns.AIProxy' '0.1.24'
    $path = 'consents/capture.AIProxyCapture.v3.md'
    $bytes = [IO.File]::ReadAllBytes((Join-Path $script:Plans "../../ATAP.Utilities.BoltOns.AIProxy/$path"))
    $newProbe = [pscustomobject]@{ ConsentsMemberPresent = $true; Consents = @([pscustomobject]@{ ConsentId = 'capture'; Version = 'AIProxyCapture.v3'
      TermsPackagePath = $path; TermsSha256 = [Convert]::ToHexString([Security.Cryptography.SHA256]::HashData($bytes)) }) }
    $new.version | Should -BeExactly 'AIProxyCapture.v3'
    { Assert-BoltOnReleaseCaptureTerms $new $newProbe @{ $path = $bytes } } | Should -Not -Throw
    # The earlier terms, the new terms in an earlier release, both texts together and changed bytes are refused.
    { Assert-BoltOnReleaseCaptureTerms $new $probe $payload } | Should -Throw
    { Assert-BoltOnReleaseCaptureTerms $terms $newProbe @{ $path = $bytes } } | Should -Throw
    { Assert-BoltOnReleaseCaptureTerms $new $newProbe (@{ $path = $bytes } + $payload) } | Should -Throw
    $changed = [byte[]]$bytes.Clone(); $changed[0] = 0
    { Assert-BoltOnReleaseCaptureTerms $new $newProbe @{ $path = $changed } } | Should -Throw
    Get-BoltOnReleaseCaptureTerms 'ATAP.Utilities.BoltOns.AIProxy' '0.1.24-pre' | Should -BeNullOrEmpty
    Get-BoltOnReleaseCaptureTerms 'ATAP.Utilities.BoltOns.AIProxy' '0.1.24+metadata' | Should -BeNullOrEmpty
    Get-BoltOnReleaseCaptureTerms 'AceOutpost.BoltOn.Orchestrator' '0.1.24' | Should -BeNullOrEmpty
  }
  It 'gives AIProxy <_> the same terms as 0.1.24' -ForEach @('0.1.25', '0.1.29', '0.1.30', '0.1.99', '0.1.100', '0.1.240') {
    $successor = Get-BoltOnReleaseCaptureTerms 'ATAP.Utilities.BoltOns.AIProxy' $_
    ($successor | ConvertTo-Json) | Should -BeExactly (Get-BoltOnReleaseCaptureTerms 'ATAP.Utilities.BoltOns.AIProxy' '0.1.24' | ConvertTo-Json)
    # The v2 text is refused.
    { Assert-BoltOnReleaseCaptureTerms $successor $probe $payload } | Should -Throw
    Get-BoltOnReleaseCaptureTerms 'AceOutpost.BoltOn.Orchestrator' $_ | Should -BeNullOrEmpty
    Get-BoltOnReleaseCaptureTerms 'AceOutpost.BoltOn.CoordinatorCommunications' $_ | Should -BeNullOrEmpty
  }
  It 'refuses consent declarations on the nonadmitted version <_>' -ForEach @('0.1.2', '0.1.3', '0.1.9', '0.1.12', '0.1.025', '0.1.25-pre', '0.1.25+metadata', "0.1.25`n", ' 0.1.25', '0.1.25.0', '0.2.0', '0.2.25', '1.1.25', '') {
    $unknown = Get-BoltOnReleaseCaptureTerms 'ATAP.Utilities.BoltOns.AIProxy' $_
    $unknown | Should -BeNullOrEmpty
    { Assert-BoltOnReleaseCaptureTerms $unknown $probe $payload } | Should -Throw
  }
  It 'rejects descriptor drift in <_>' -ForEach @('Version','ConsentId','TermsSha256','TermsPackagePath') {
    $declared.$_ = 'wrong'
    { Assert-BoltOnReleaseCaptureTerms $terms $probe $payload } | Should -Throw
  }
  It 'rejects changed bytes, missing terms, extra files and duplicate declarations' {
    { Assert-BoltOnReleaseCaptureTerms $terms $probe @{} } | Should -Throw
    $payload['consents/extra.md'] = [byte[]]@(77)
    { Assert-BoltOnReleaseCaptureTerms $terms $probe $payload } | Should -Throw
    $payload.Remove('consents/extra.md')
    $payload['consents/capture.AIProxyCapture.v2.md'][0] = 0
    { Assert-BoltOnReleaseCaptureTerms $terms $probe $payload } | Should -Throw
    $payload['consents/capture.AIProxyCapture.v2.md'] = [IO.File]::ReadAllBytes($source)
    $probe.Consents = @($declared, $declared)
    { Assert-BoltOnReleaseCaptureTerms $terms $probe $payload } | Should -Throw
  }
}

Describe 'Coordinator breaking 0.2.0 active package policy' {
  BeforeAll {
    . (Join-Path $script:Plans 'BoltOnPack/CoordinatorBoltOnPublisherPolicy.ps1')
    . (Join-Path $script:Plans 'BoltOnPack/BoltOnManifest.ps1')
    function New-020Fixture([string]$Id) {
      $policy = Get-Coordinator020ProductPolicy $Id
      $store = [ordered]@{ file = $policy.store; schemaScripts = @(for ($i = 0; $i -lt $policy.scripts.Count; $i++) {
        [ordered]@{ path = $policy.scripts[$i]; sha256 = $policy.scriptHashes[$i] }
      }) }
      if ($null -ne $policy.binding) { $store.provisioningBinding = $policy.binding }
      $section = [ordered]@{ schemaVersion = 2; productCode = $policy.code; catalogProductId = $policy.catalog
        entryAssembly = $policy.entry; descriptorType = "$Id.Descriptor"; privateData = @($store)
        requires = @($policy.requires); sharedAssemblies = @($policy.shared); exports = @($policy.exports); imports = @($policy.imports); consents = @() }
      $foundation = Get-CoordinatorFoundationMember
      $rows = @(foreach ($path in $policy.owned) { [ordered]@{ path = $path; sizeBytes = [long]5; checksumSha256 = 'A' * 64; timestampCertificateSha256 = 'B' * 64 } })
      $rows += [ordered]@{ path = $foundation.path; sizeBytes = $foundation.sizeBytes; checksumSha256 = $foundation.checksumSha256; timestampCertificateSha256 = $foundation.timestampCertificateSha256 }
      $rows += @(foreach ($script in $store.schemaScripts) { [ordered]@{ path = $script.path; sizeBytes = [long]5; checksumSha256 = $script.sha256 } })
      @{ Policy = $policy; Section = $section; Rows = $rows }
    }
    function New-020Manifest($Fixture, [switch]$Active, [string]$Version = '0.2.0') {
      # The active runner executes the pinned pack library without strict mode.
      Set-StrictMode -Off
      $p = $Fixture.Policy
      New-CoordinatorCandidateManifestBytes -ProductId $p.productId -Version $Version -RuntimeIdentifier 'win-x64' -BuildProductVersion "$Version.1+synthetic" -SizeBytes 100 -ArchiveSha256 ('C' * 64) -CertificateSha256 ('D' * 64) -RootSha256 ('E' * 64) -Rows $Fixture.Rows -BoltOn $Fixture.Section -CoordinatorPolicy $p -ActiveCoordinator020:$Active
    }
  }

  It 'accepts the exact active provider and consumer with their new contract shapes' {
    $comms = New-020Fixture 'AceOutpost.BoltOn.CoordinatorCommunications'
    $orch = New-020Fixture 'AceOutpost.BoltOn.Orchestrator'
    $c = [Text.Encoding]::UTF8.GetString((New-020Manifest $comms -Active)) | ConvertFrom-Json
    $o = [Text.Encoding]::UTF8.GetString((New-020Manifest $orch -Active)) | ConvertFrom-Json
    $c.releaseVersion | Should -BeExactly '0.2.0'
    $c.boltOn.exports.Count | Should -Be 3
    $c.boltOn.sharedAssemblies[0].compatibleFrom | Should -BeExactly '0.2.0'
    $o.boltOn.sharedAssemblies.Count | Should -Be 0
    $o.boltOn.exports.Count | Should -Be 0
    $o.boltOn.imports.contractVersion | Should -BeExactly @('0.2.0','0.1.0')
    $o.boltOn.requires[0].range | Should -BeExactly '[0.2.0,0.3.0)'
    $o.boltOn.privateData[0].schemaScripts.Count | Should -Be 3
  }

  It 'keeps the archived candidate manifest entry point legacy-only' {
    { New-020Manifest (New-020Fixture 'AceOutpost.BoltOn.Orchestrator') } | Should -Throw '*matching Communications release/build versions*'
    (Get-CoordinatorProductPolicy 'AceOutpost.BoltOn.Orchestrator').scripts.Count | Should -Be 2
    (Get-CoordinatorProductPolicy 'AceOutpost.BoltOn.Orchestrator').provider.imports[0].contractVersion | Should -BeExactly '0.1.0'
  }

  It 'accepts <Id> <Version> with Interfaces bytes other than 0.1.2' -ForEach @(
    foreach ($id in 'AceOutpost.BoltOn.CoordinatorCommunications', 'AceOutpost.BoltOn.Orchestrator') { foreach ($v in '0.2.0', '0.2.1', '0.2.10') { @{ Id = $id; Version = $v } } }
  ) {
    $f = New-020Fixture $Id
    $row = $f.Rows | Where-Object path -CEQ 'app/ATAP.Utilities.BoltOnFoundation.Interfaces.dll'
    $row.checksumSha256 = 'F' * 64; $row.sizeBytes = [long]30000
    ([Text.Encoding]::UTF8.GetString((New-020Manifest $f -Active -Version $Version)) | ConvertFrom-Json).releaseVersion | Should -BeExactly $Version
  }

  It 'refuses version <Version> on the active route' -ForEach @(@{ Version = '0.3.0' }, @{ Version = '0.2.01' }, @{ Version = '0.2.1-pre' }, @{ Version = '1.2.0' }) {
    { New-020Manifest (New-020Fixture 'AceOutpost.BoltOn.Orchestrator') -Active -Version $Version } | Should -Throw '*matching Communications release/build versions*'
  }

  It 'still refuses other Interfaces bytes on the archived 0.1.x route, and accepts them only on the 0.2.x route' {
    $f = New-020Fixture 'AceOutpost.BoltOn.Orchestrator'
    { Get-CoordinatorPayloadIndex $f.Rows $f.Policy } | Should -Not -Throw
    ($f.Rows | Where-Object path -CEQ 'app/ATAP.Utilities.BoltOnFoundation.Interfaces.dll').checksumSha256 = 'F' * 64
    { Get-CoordinatorPayloadIndex $f.Rows $f.Policy } | Should -Throw '*preserved Foundation Interfaces bytes differ*'
    { Get-CoordinatorPayloadIndex $f.Rows $f.Policy -FoundationBySignature } | Should -Not -Throw
  }

  It 'refuses a stale import, dependency range, shared contract or migration (<Fault>, <Version>)' -ForEach @(foreach ($case in @(
    @{ Fault = 'import'; ExpectedError = '*imports differs at contractVersion*' }, @{ Fault = 'range'; ExpectedError = '*requires differs at range*' },
    @{ Fault = 'shared'; ExpectedError = '*sharedAssemblies count differs*' }, @{ Fault = 'hash'; ExpectedError = '*script or terms differ from payload*' },
    @{ Fault = 'order'; ExpectedError = '*Coordinator 0.2.0 migration differs*' }, @{ Fault = 'foreign'; ExpectedError = '*foreign or copied provider contract*' },
    @{ Fault = 'retained'; ExpectedError = '*required exact payload path is missing*' }
  )) { foreach ($v in '0.2.0', '0.2.1') { $case + @{ Version = $v } } }) {
    $f = New-020Fixture 'AceOutpost.BoltOn.Orchestrator'
    switch ($Fault) {
      'import' { $f.Section.imports[0].contractVersion = '0.1.1' }
      'range' { $f.Section.requires[0].range = '[0.1.4,0.2.0)' }
      'shared' { $f.Section.sharedAssemblies = @(@{ name = 'AceOutpost.BoltOn.Orchestrator.Contracts'; path = 'app/AceOutpost.BoltOn.Orchestrator.Contracts.dll'; version = '0.2.0'; compatibleFrom = '0.2.0' }) }
      'hash' { $f.Section.privateData[0].schemaScripts[2].sha256 = 'F' * 64 }
      'order' { $f.Section.privateData[0].schemaScripts = $f.Section.privateData[0].schemaScripts[2,0,1] }
      'foreign' { $f.Rows += [ordered]@{ path = 'app/AceOutpost.BoltOn.CoordinatorCommunications.Contracts.dll'; sizeBytes = [long]5; checksumSha256 = 'A' * 64 } }
      'retained' { $f.Rows = @($f.Rows | Where-Object path -CNE 'app/ATAP.Utilities.BoltOnFoundation.Interfaces.dll') }
    }
    { New-020Manifest $f -Active -Version $Version } | Should -Throw $ExpectedError
  }

  It 'refuses the retired relay and an old compatible floor' -ForEach @(@{ Fault = 'relay' }, @{ Fault = 'floor' }) {
    $f = New-020Fixture 'AceOutpost.BoltOn.CoordinatorCommunications'
    if ($Fault -eq 'relay') { $f.Section.exports += @{ contractAssembly = 'AceOutpost.BoltOn.CoordinatorCommunications.Contracts'; type = 'AceOutpost.BoltOn.CoordinatorCommunications.Contracts.ICoordinatorExerciseRelay'; name = 'default' } }
    else { $f.Section.sharedAssemblies[0].compatibleFrom = '0.1.0' }
    { New-020Manifest $f -Active } | Should -Throw $(if ($Fault -eq 'relay') { '*exports count differs*' } else { '*sharedAssemblies differs at compatibleFrom*' })
  }

  It 'has the runner''s own check refuse the same faults for <Id> <Version>' -ForEach @(
    foreach ($id in 'AceOutpost.BoltOn.CoordinatorCommunications', 'AceOutpost.BoltOn.Orchestrator') { foreach ($v in '0.2.0', '0.2.1', '0.2.10') { @{ Id = $id; Version = $v } } }
  ) {
    # The function that Prepare and every later stage call, taken from the runner and run as it is.
    $ast = [Management.Automation.Language.Parser]::ParseFile($script:RunnerPath, [ref]$null, [ref]$null)
    $source = @($ast.FindAll({ param($node) $node -is [Management.Automation.Language.FunctionDefinitionAst] -and $node.Name -ceq 'Assert-Coordinator020Inventory' }, $true))
    $source.Count | Should -Be 1
    . ([scriptblock]::Create($source[0].Extent.Text))
    $plans = $script:Plans; $ProductId = $Id
    $isCoordinator02x = Test-BoltOnReleaseCoordinator02x -ProductId $Id -ReleaseVersion $Version
    $inventory = { param($Fixture) foreach ($row in $Fixture.Rows) { [pscustomobject]@{ path = $row.path; bytes = $row.sizeBytes; sha256 = $row.checksumSha256 } } }
    $good = New-020Fixture $Id
    { Assert-Coordinator020Inventory $good.Section @(& $inventory $good) } | Should -Not -Throw
    $faults = [ordered]@{
      '*identity, store or consent differs*'     = { param($f) $f.Section.catalogProductId = 'other' }
      '*0.2.0 migration differs*'                = { param($f) $f.Section.privateData[0].schemaScripts[0].sha256 = 'F' * 64 }
      '*migration payload hash differs*'         = { param($f) ($f.Rows | Where-Object path -CEQ $f.Policy.scripts[0]).checksumSha256 = 'F' * 64 }
      '*exact historical migration chain*'       = { param($f) $f.Section.privateData[0].schemaScripts = @($f.Section.privateData[0].schemaScripts[0]) }
      '*unexpected migration payload*'           = { param($f) $f.Rows += [ordered]@{ path = 'templates/V0009__Extra.sql'; sizeBytes = [long]5; checksumSha256 = 'A' * 64 } }
      '*requires count differs*'                 = { param($f) $f.Section.requires += @{ productCode = 'other'; range = '[0.2.0,0.3.0)' } }
      '*sharedAssemblies count differs*'         = { param($f) $f.Section.sharedAssemblies += @{ name = 'other' } }
      '*exports count differs*'                  = { param($f) $f.Section.exports += @{ name = 'other' } }
      '*imports count differs*'                  = { param($f) $f.Section.imports += @{ name = 'other' } }
      '*foreign or copied provider contract*'    = { param($f) $f.Rows += [ordered]@{ path = 'app/Other.Contracts.dll'; sizeBytes = [long]5; checksumSha256 = 'A' * 64 } }
      '*required exact payload path is missing*' = { param($f) $f.Rows = @($f.Rows | Where-Object path -CNE 'app/ATAP.Utilities.BoltOnFoundation.Interfaces.dll') }
    }
    foreach ($message in $faults.Keys) {
      $bad = New-020Fixture $Id
      & $faults[$message] $bad
      { Assert-Coordinator020Inventory $bad.Section @(& $inventory $bad) } | Should -Throw $message
    }
  }
}

Describe 'BoltOn release version rule (0.2.x for the Coordinator BoltOns only)' {
  BeforeAll {
    . $script:RunnerPath
    function Get-SecretATAP { throw 'No test may read a secret.' }
    function Invoke-VersionProbe([string]$ProductId, [string]$ReleaseVersion) {
      # The host name can never match, so an admitted version stops at the host check, before any file, key or feed.
      Invoke-BoltOnReleaseBuildMasterStage -BuildToolingModulePath $script:RunnerPath -SourcePath $TestDrive -BuildMasterBuildId 1 -BuildNumber 1 -ExecutionId 1 `
        -ApplicationName 'test' -ProductId $ProductId -Branch 'test' -Stage Prepare -ArtifactsRoot 'none' -ReleaseVersion $ReleaseVersion -SourceTag 'none' -CeilingTier 'QA' `
        -ProGetUrl 'https://none.test' -ProGetApiKeySecretName 'ProGet.BuildMaster.API.Key.none' -SignToolPath 'none' -NuGetConfigPath 'none' -ExpectedHostName 'no-such-host' -Confirm:$false
    }
  }
  It 'lets the runner start <ProductId> <ReleaseVersion>' -ForEach @(
    @{ ProductId = 'AceOutpost.BoltOn.CoordinatorCommunications'; ReleaseVersion = '0.2.0' }
    @{ ProductId = 'AceOutpost.BoltOn.CoordinatorCommunications'; ReleaseVersion = '0.2.1' }
    @{ ProductId = 'AceOutpost.BoltOn.Orchestrator'; ReleaseVersion = '0.2.1' }
    @{ ProductId = 'AceOutpost.BoltOn.Orchestrator'; ReleaseVersion = '0.2.17' }
    @{ ProductId = 'ATAP.Utilities.BoltOns.AIProxy'; ReleaseVersion = '0.1.24' }
  ) {
    { Invoke-VersionProbe $ProductId $ReleaseVersion } | Should -Throw "*but the application is bound to 'no-such-host'*"
  }
  It 'has the runner refuse <ProductId> <ReleaseVersion>' -ForEach @(
    @{ ProductId = 'ATAP.Utilities.BoltOns.AIProxy'; ReleaseVersion = '0.2.0'; Message = '*is not allowed for*' }
    @{ ProductId = 'ATAP.Utilities.BoltOns.AIProxy'; ReleaseVersion = '0.2.1'; Message = '*is not allowed for*' }
    @{ ProductId = 'AceOutpost.BoltOn.CoordinatorCommunications'; ReleaseVersion = '0.3.0'; Message = '*ReleaseVersion*' }
    @{ ProductId = 'AceOutpost.BoltOn.Orchestrator'; ReleaseVersion = '0.2.01'; Message = '*ReleaseVersion*' }
    @{ ProductId = 'AceOutpost.BoltOn.Orchestrator'; ReleaseVersion = "0.2.1`n"; Message = '*ReleaseVersion*' }
    @{ ProductId = 'AceOutpost.BoltOn.Orchestrator'; ReleaseVersion = '0.2.1-pre'; Message = '*ReleaseVersion*' }
  ) {
    { Invoke-VersionProbe $ProductId $ReleaseVersion } | Should -Throw $Message
  }
  It 'decides 0.2.x in one function, so the strict checks cannot be skipped for a later patch' {
    $script:RunnerText | Should -Not -Match "0\.2\.0"
    [regex]::Matches($script:RunnerText, [regex]::Escape('Test-BoltOnReleaseCoordinator02x')).Count | Should -Be 1
    # Section check at Prepare, section check at every later stage, and the manifest switch.
    $script:RunnerText.Contains('if (-not $isCoordinator02x) { return }') | Should -BeTrue
    $script:RunnerText.Contains('if ($isCoordinator02x) {') | Should -BeTrue
    $script:RunnerText.Contains('-ActiveCoordinator020:$isCoordinator02x') | Should -BeTrue
    (Get-Content -LiteralPath (Join-Path $script:Plans 'BoltOnPack/BoltOnManifest.ps1') -Raw) | Should -Match 'Test-BoltOnReleaseCoordinator02x'
  }
}

Describe 'ATAP libraries: marked, placed and spelled as the Installer requires' {
  BeforeDiscovery {
    # Ace of the same sprint beside this worktree, or the stable Ace beside the stable repository.
    $repository = $PSScriptRoot; foreach ($level in 1..4) { $repository = Split-Path -Parent $repository }
    $pattern = ((Split-Path -Leaf $repository) -match '-Sprint-([0-9]{4})-') ? "Ace-wt-*-Sprint-$($Matches[1])-*" : 'Ace'
    $aceTrees = @(Get-ChildItem -LiteralPath (Split-Path -Parent $repository) -Filter $pattern -Directory -ErrorAction Ignore)
    $aceRules = @($aceTrees | ForEach-Object { Join-Path $_.FullName 'Deployment\InstallerReleaseRules.ps1' })
    $aceCase = @{ AceRules = ($aceRules | Select-Object -First 1); AceTrees = $aceTrees.Count }
  }
  BeforeAll {
    . $script:RunnerPath
    # The runner's own step from the approval request to the check, taken from the runner and run as it is.
    $ast = [Management.Automation.Language.Parser]::ParseFile($script:RunnerPath, [ref]$null, [ref]$null)
    $script:MarkedInventory = @($ast.FindAll({ param($node) $node -is [Management.Automation.Language.FunctionDefinitionAst] -and $node.Name -ceq 'Assert-MarkedInventory' }, $true))[0].Extent.Text
    function Invoke-MarkedInventory([string]$ProductId, [string]$ReleaseVersion, [string[]]$Extra = @(), [string[]]$Retained = @(), [string]$Unmarked) {
      . ([scriptblock]::Create($script:MarkedInventory))
      $product = Get-BoltOnReleaseProduct -ProductId $ProductId -ReleaseVersion $ReleaseVersion
      if ($Unmarked) { $product.RetainedSignedFiles = @($product.RetainedSignedFiles | Where-Object { $_ -cne $Unmarked }) }
      $product.RetainedSignedFiles = @($product.RetainedSignedFiles) + $Retained
      $timestampPolicy = Get-BoltOnReleaseTimestampPolicy
      Assert-MarkedInventory @(foreach ($path in @($product.AppFiles | ForEach-Object { "app/$_" }) + $Extra) { [pscustomobject]@{ path = $path } })
    }
    function New-LibraryRow([string]$Path, [bool]$Marked) {
      $row = [ordered]@{ path = $Path }
      if ($Marked) { $row.timestampCertificateSha256 = 'B' * 64 }
      $row
    }
  }

  It 'keeps the list of <ProductId> up to <Last>, and marks MigrationContract from <Next> on' -ForEach @(
    @{ ProductId = 'ATAP.Utilities.BoltOns.AIProxy'; Earlier = '0.1.23'; Last = '0.1.24'; Next = '0.1.25'; Later = '0.1.100' }
    @{ ProductId = 'AceOutpost.BoltOn.CoordinatorCommunications'; Earlier = '0.2.0'; Last = '0.2.1'; Next = '0.2.2'; Later = '0.2.10' }
    @{ ProductId = 'AceOutpost.BoltOn.Orchestrator'; Earlier = '0.2.0'; Last = '0.2.1'; Next = '0.2.2'; Later = '0.2.10' }
  ) {
    $interfaces = 'app/ATAP.Utilities.BoltOnFoundation.Interfaces.dll'; $contract = 'app/ATAP.Utilities.Sqlite.MigrationContract.dll'
    $table = Get-BoltOnReleaseProduct -ProductId $ProductId
    foreach ($version in $Earlier, $Last) {
      (Get-BoltOnReleaseProduct -ProductId $ProductId -ReleaseVersion $version | ConvertTo-Json -Depth 5) | Should -BeExactly ($table | ConvertTo-Json -Depth 5)
      { Invoke-MarkedInventory $ProductId $version } | Should -Not -Throw
    }
    foreach ($version in $Next, $Later) {
      $product = Get-BoltOnReleaseProduct -ProductId $ProductId -ReleaseVersion $version
      @($product.RetainedSignedFiles) | Should -BeExactly @($interfaces, $contract)
      @($product.AppFiles | ForEach-Object { "app/$_" }) | Should -Contain $contract
      $product.RetainedSignedFiles = $table.RetainedSignedFiles
      ($product | ConvertTo-Json -Depth 5) | Should -BeExactly ($table | ConvertTo-Json -Depth 5)
      { Invoke-MarkedInventory $ProductId $version } | Should -Not -Throw
      { Invoke-MarkedInventory $ProductId $version -Unmarked $contract } | Should -Throw "*$contract is not marked as signed*"
    }
  }

  It 'refuses version <Version> for a product row' -ForEach @(
    @{ Version = '0.1.25-pre' }, @{ Version = '0.1.025' }, @{ Version = "0.1.25`n" }, @{ Version = '0.2.2' }, @{ Version = '1.1.25' }
  ) {
    { Get-BoltOnReleaseProduct -ProductId 'ATAP.Utilities.BoltOns.AIProxy' -ReleaseVersion $Version } | Should -Throw '*is not allowed for*'
  }

  It 'has the runner and the independent verification ask for the row of their release' {
    $script:RunnerText | Should -Match ([regex]::Escape('$product = Get-BoltOnReleaseProduct -ProductId $ProductId -ReleaseVersion $ReleaseVersion'))
    $verifier = Get-Content -LiteralPath (Join-Path $script:Plans 'Invoke-BoltOnReleaseVerification.ps1') -Raw
    $verifier | Should -Match ([regex]::Escape('Get-BoltOnReleaseProduct -ProductId ([string]$request.productId) -ReleaseVersion ([string]$request.releaseVersion)'))
    foreach ($text in $script:RunnerText, $verifier) { [regex]::Matches($text, 'Get-BoltOnReleaseProduct -ProductId').Count | Should -Be 1 }
  }

  It 'refuses <Path> in every product' -ForEach @(
    @{ Path = 'app/ATAP.Utilities.New.dll'; Message = '*is not marked as signed*' }
    @{ Path = 'app/ATAP.utilities.ETW.dll'; Message = '*is not marked as signed*' }
    @{ Path = 'app/sub/ATAP.Utilities.New.dll'; Message = '*spelled exactly so*' }
    @{ Path = 'app/sub/ATAP.Utilities.Sqlite.MigrationContract.dll'; Message = '*spelled exactly so*' }
    @{ Path = 'templates/ATAP.Utilities.New.dll'; Message = '*spelled exactly so*' }
    @{ Path = 'APP/ATAP.Utilities.New.dll'; Message = '*spelled exactly so*' }
    @{ Path = 'app/atap.Utilities.New.dll'; Message = '*spelled exactly so*' }
    @{ Path = 'app/ATAP.Utilities.New.DLL'; Message = '*spelled exactly so*' }
  ) {
    foreach ($id in 'ATAP.Utilities.BoltOns.AIProxy', 'AceOutpost.BoltOn.CoordinatorCommunications', 'AceOutpost.BoltOn.Orchestrator') {
      $version = ($id -ceq 'ATAP.Utilities.BoltOns.AIProxy') ? '0.1.24' : '0.2.1'
      { Invoke-MarkedInventory $id $version -Extra $Path } | Should -Throw $Message
    }
  }

  It 'does not let a mark excuse a wrong spelling' {
    { Invoke-MarkedInventory 'ATAP.Utilities.BoltOns.AIProxy' '0.1.24' -Extra 'app/ATAP.Utilities.New.DLL' -Retained 'app/ATAP.Utilities.New.DLL' } | Should -Throw '*spelled exactly so*'
  }

  It 'allows the older-key libraries for AIProxy only' {
    { Invoke-MarkedInventory 'AceOutpost.BoltOn.Orchestrator' '0.2.1' -Extra 'app/ATAP.Utilities.ETW.dll' } | Should -Throw '*is not marked as signed*'
  }

  It 'refuses an ATAP library that a Consulting product would sign itself, and accepts it as a kept Foundation file' {
    $product = Get-BoltOnReleaseProduct -ProductId 'AceOutpost.BoltOn.Orchestrator'
    $path = 'app/ATAP.Utilities.New.dll'
    $product.SignedFiles += $path
    { Assert-BoltOnReleaseMarkedLibrary -Product $product -ReleaseVersion '0.2.1' -PayloadFiles @(New-LibraryRow $path $true) } | Should -Throw '*ATAP Foundation signs every ATAP library*'
    $product.RetainedSignedFiles += $path
    { Assert-BoltOnReleaseMarkedLibrary -Product $product -ReleaseVersion '0.2.1' -PayloadFiles @(New-LibraryRow $path $true) } | Should -Not -Throw
  }

  It 'refuses a DLL whose file name and assembly name differ when either is an ATAP name' {
    $build = Join-Path $TestDrive 'Names'; $app = Join-Path $build 'app'
    $null = New-Item -ItemType Directory -Path $app -Force
    $library = Join-Path $app 'ATAP.Utilities.Probe.dll'
    $probe = [Reflection.Emit.PersistedAssemblyBuilder]::new([Reflection.AssemblyName]::new('ATAP.Utilities.Probe'), [object].Assembly)
    $null = $probe.DefineDynamicModule('ATAP.Utilities.Probe')
    $probe.Save($library)
    Copy-Item -LiteralPath $library -Destination (Join-Path $app 'Other.dll')
    Copy-Item -LiteralPath $library -Destination (Join-Path $app 'ATAP.Utilities.ETW.dll')
    Copy-Item -LiteralPath ([psobject].Assembly.Location) -Destination (Join-Path $app 'Renamed.dll')
    Copy-Item -LiteralPath "$env:SystemRoot\System32\version.dll" -Destination (Join-Path $app 'Native.dll')
    Copy-Item -LiteralPath "$env:SystemRoot\System32\version.dll" -Destination (Join-Path $app 'ATAP.Native.dll')
    [IO.File]::WriteAllBytes((Join-Path $app 'Broken.dll'), [IO.File]::ReadAllBytes([psobject].Assembly.Location)[0..4095])
    { Assert-BoltOnReleaseLibraryName -Root $build -Paths 'app/ATAP.Utilities.Probe.dll', 'app/Renamed.dll', 'app/Native.dll', 'app/missing.pdb' } | Should -Not -Throw
    { Assert-BoltOnReleaseLibraryName -Root $build -Paths 'app/Other.dll' } | Should -Throw "*contains the assembly 'ATAP.Utilities.Probe', not 'Other'*"
    { Assert-BoltOnReleaseLibraryName -Root $build -Paths 'app/ATAP.Utilities.ETW.dll' } | Should -Throw "*not 'ATAP.Utilities.ETW'*"
    { Assert-BoltOnReleaseLibraryName -Root $build -Paths 'app/ATAP.Native.dll' } | Should -Throw "*contains the assembly '(none)'*"
    { Assert-BoltOnReleaseLibraryName -Root $build -Paths 'app/Broken.dll' } | Should -Throw '*is not a readable DLL*'
  }

  It 'has the runner check the names at Prepare and at every later stage, right after the marks' {
    foreach ($inventory in '$inventory', '$request.inventory') {
      $script:RunnerText | Should -Match "Assert-MarkedInventory $([regex]::Escape($inventory))\r?\n +Assert-BoltOnReleaseLibraryName -Root \`$unsignedRoot -Paths @\($([regex]::Escape($inventory))\.path\)"
    }
  }

  It 'has the runner check at Prepare, before a later stage signs or promotes, and on the final manifest rows' {
    $prepare = $script:RunnerText.IndexOf('Assert-MarkedInventory $inventory')
    $prepare | Should -BeGreaterThan $script:RunnerText.IndexOf("if (`$Stage -ceq 'Prepare') {")
    $prepare | Should -BeLessThan $script:RunnerText.IndexOf('$requestFact = Write-BoltOnReleaseJsonOnce -Path $requestPath')
    $later = $script:RunnerText.IndexOf('Assert-MarkedInventory $request.inventory')
    $later | Should -BeGreaterThan $script:RunnerText.IndexOf('$request = Read-ClosedJson -Path $requestPath')
    $later | Should -BeLessThan $script:RunnerText.IndexOf("if (`$Stage -ceq 'Experimental') {")
    $final = $script:RunnerText.IndexOf('-PayloadFiles $rows', $script:RunnerText.IndexOf('function New-ReleasePackage {'))
    $final | Should -BeGreaterThan 0
    $final | Should -BeLessThan $script:RunnerText.IndexOf('$archive = New-CoordinatorCandidateZip')
  }

  Context 'the same rule as Ace Deployment/InstallerReleaseRules.ps1' -Skip:($aceTrees.Count -eq 0) {
    It 'finds exactly one Ace tree, with the rules file' -ForEach $aceCase {
      # No Ace at all (a build of this repository alone) skips. Two trees or a missing file must not pass unseen.
      $AceTrees | Should -Be 1
      $AceRules | Should -Exist
    }

    It 'has the same fixed list, last unmarked releases, signers and timestamp responder' -ForEach $aceCase {
      . $AceRules
      $ace = Get-InstallerReleaseRule
      $own = Get-BoltOnReleaseLibraryRule
      ($own.UnmarkedOlderKey | ConvertTo-Json) | Should -BeExactly ($ace.UnmarkedOlderKey | ConvertTo-Json)
      ($own.UnmarkedUntil | ConvertTo-Json) | Should -BeExactly ($ace.UnmarkedUntil | ConvertTo-Json)
      foreach ($owner in 'Foundation', 'Consulting') {
        $signer = Get-ApplicationReleaseOwnerSigner -Owner $owner
        $chain = $ace["${owner}Chain"]
        @($signer.LeafSha256, $signer.IssuingCaSha256, $signer.RootSha256) | Should -BeExactly @($chain.leaf, $chain.issuer, $chain.root)
      }
      (Get-BoltOnReleaseTimestampPolicy).ResponderSha256 | Should -BeExactly $ace.TimestampAuthority.leaf
    }

    It 'gives the same answer as Assert-MarkedAtapLibrary for every product, release, place, name and mark' -ForEach $aceCase {
      # Ace's scripts run without this file's strict mode.
      Set-StrictMode -Off
      . $AceRules
      $names = @((Get-InstallerReleaseRule).UnmarkedOlderKey) + 'ATAP.Utilities.Sqlite.MigrationContract.dll', 'ATAP.Utilities.BoltOnFoundation.Interfaces.dll',
        'ATAP.Utilities.New.dll', 'ATAP.dll', 'atap.Utilities.ETW.dll', 'ATAP.Utilities.ETW.DLL', 'ATAP.utilities.ETW.dll', 'ATAPX.dll', 'ATAP.Utilities.New.pdb', 'Other.dll'
      $differences = [Collections.Generic.List[string]]::new(); $accepted = 0; $refused = 0
      foreach ($product in @(Get-BoltOnReleaseProductRows | Where-Object Status -CEQ 'Admitted')) {
        foreach ($version in '0.1.23', '0.1.24', '0.1.25', '0.2.0', '0.2.1', '0.2.2', '0.2.10') {
          foreach ($path in @(foreach ($folder in 'app/', 'APP/', 'app/sub/', 'templates/', '') { foreach ($name in $names) { "$folder$name" } })) {
            foreach ($marked in $true, $false) {
              $row = New-LibraryRow $path $marked
              # Who signs a marked file is the pipeline's own rule (tested above); here every marked file is a kept one.
              $product.RetainedSignedFiles = @($path)
              $ours = try { Assert-BoltOnReleaseMarkedLibrary -Product $product -ReleaseVersion $version -PayloadFiles @($row); $true } catch { $false }
              $theirs = try { Assert-MarkedAtapLibrary $product.ProductCode $version @($row); $true } catch { $false }
              if ($ours -ne $theirs) { $differences.Add("$($product.ProductCode) $version $path marked=${marked}: pipeline $ours, Ace $theirs") }
              if ($ours) { $accepted++ } else { $refused++ }
            }
          }
        }
      }
      $differences | Should -BeNullOrEmpty
      $accepted | Should -BeGreaterThan 100
      $refused | Should -BeGreaterThan 100
    }
  }
}

Describe 'Retained signed files: changed after Prepare' {
  BeforeEach {
    $script:Kept = 'app/ATAP.Utilities.BoltOnFoundation.Interfaces.dll'
    $script:KeptPayload = [Collections.Generic.SortedDictionary[string, byte[]]]::new([StringComparer]::Ordinal)
    $script:KeptPayload.Add($script:Kept, [byte[]](1, 2, 3))
    $script:KeptRows = @([pscustomobject]@{ path = $script:Kept; sha256 = [Convert]::ToHexString([Security.Cryptography.SHA256]::HashData([byte[]](1, 2, 3))) })
  }
  It 'accepts the bytes frozen at Prepare' {
    { Assert-BoltOnReleaseRetainedUnchanged -RetainedPaths @($script:Kept) -Inventory $script:KeptRows -Payload $script:KeptPayload } | Should -Not -Throw
  }
  It 'refuses one changed byte' {
    $script:KeptPayload[$script:Kept] = [byte[]](1, 2, 4)
    { Assert-BoltOnReleaseRetainedUnchanged -RetainedPaths @($script:Kept) -Inventory $script:KeptRows -Payload $script:KeptPayload } | Should -Throw '*changed since Prepare*'
  }
  It 'refuses a kept file that is missing from the payload or from the approval request' {
    { Assert-BoltOnReleaseRetainedUnchanged -RetainedPaths @('app/Other.dll') -Inventory $script:KeptRows -Payload $script:KeptPayload } | Should -Throw '*exactly once*'
    $null = $script:KeptPayload.Remove($script:Kept)
    { Assert-BoltOnReleaseRetainedUnchanged -RetainedPaths @($script:Kept) -Inventory $script:KeptRows -Payload $script:KeptPayload } | Should -Throw '*exactly once*'
  }
  It 'has the runner check the signer at Prepare before the approval request is written, and the hash before packing' {
    $check = $script:RunnerText.IndexOf('Test-BoltOnReleaseRetainedFile -Path (Join-Path $unsignedRoot $retained) -Signer $foundationSigner -TimestampSignerSha256 $timestampPolicy.ResponderSha256')
    $check | Should -BeGreaterThan $script:RunnerText.IndexOf("if (`$Stage -ceq 'Prepare') {")
    $check | Should -BeLessThan $script:RunnerText.IndexOf('$requestFact = Write-BoltOnReleaseJsonOnce -Path $requestPath')
    $script:RunnerText.Contains('$foundationSigner = Get-ApplicationReleaseOwnerSigner -Owner Foundation') | Should -BeTrue
    $hash = $script:RunnerText.IndexOf('Assert-BoltOnReleaseRetainedUnchanged -RetainedPaths @($product.RetainedSignedFiles)')
    $hash | Should -BeGreaterThan 0
    $hash | Should -BeLessThan $script:RunnerText.IndexOf('$archive = New-CoordinatorCandidateZip')
  }
}

Describe 'Retained signed files: signer and timestamp, on released files (read-only)' -Skip:(-not $script:HasBoltOnEvidence) {
  BeforeAll {
    $script:Evidence = 'D:\ATAPArtifacts\BoltOnRelease'
    $script:CommsBuild = "$script:Evidence\AceOutpost.BoltOn.CoordinatorCommunications\0.2.0\bm21782"
    $script:ProxyBuild = "$script:Evidence\ATAP.Utilities.BoltOns.AIProxy\0.1.23\bm21809"
    $script:KeptName = 'app/ATAP.Utilities.BoltOnFoundation.Interfaces.dll'
    $script:GoodFile = "$script:CommsBuild\Sign\Signed\$script:KeptName"
    $script:FoundationPin = Get-ApplicationReleaseOwnerSigner -Owner Foundation
    $script:TsaPin = (Get-BoltOnReleaseTimestampPolicy).ResponderSha256
    $script:Bad = @{
      Consulting = "$script:CommsBuild\Sign\Signed\app\AceOutpost.BoltOn.CoordinatorCommunications.dll"
      OlderKey   = "$script:ProxyBuild\Sign\Signed\app\ATAP.Utilities.ETW.dll"
      Unsigned   = "$script:CommsBuild\Prepare\Unsigned\app\AceOutpost.BoltOn.CoordinatorCommunications.dll"
    }
    function New-KeptCopy([string]$Source) {
      # The wrong file under the right name.
      $folder = Join-Path $TestDrive ([guid]::NewGuid().ToString('N')); $null = New-Item -ItemType Directory -Path $folder
      $target = Join-Path $folder 'ATAP.Utilities.BoltOnFoundation.Interfaces.dll'
      [IO.File]::WriteAllBytes($target, [IO.File]::ReadAllBytes($Source)); $target
    }
  }

  It 'accepts the Interfaces file and MigrationContract by signature, not by a fixed hash' {
    $r = Test-BoltOnReleaseRetainedFile -Path $script:GoodFile -Signer $script:FoundationPin -TimestampSignerSha256 $script:TsaPin
    $r.signerSha256 | Should -BeExactly $script:FoundationPin.LeafSha256
    $r.timestampSignerSha256 | Should -BeExactly $script:TsaPin
    { Test-BoltOnReleaseRetainedFile -Path "$script:CommsBuild\Sign\Signed\app\ATAP.Utilities.Sqlite.MigrationContract.dll" -Signer $script:FoundationPin -TimestampSignerSha256 $script:TsaPin } | Should -Not -Throw
  }
  It 'refuses a file signed by Consulting under the right name' {
    { Test-BoltOnReleaseRetainedFile -Path (New-KeptCopy $script:Bad.Consulting) -Signer $script:FoundationPin -TimestampSignerSha256 $script:TsaPin } | Should -Throw '*ATAP Consulting*not the pinned leaf*'
  }
  It 'refuses a file signed by the older Foundation key under the right name' {
    $copy = New-KeptCopy $script:Bad.OlderKey
    [string](Get-AuthenticodeSignature -LiteralPath $copy).Status | Should -BeExactly 'Valid'
    { Test-BoltOnReleaseRetainedFile -Path $copy -Signer $script:FoundationPin -TimestampSignerSha256 $script:TsaPin } | Should -Throw '*ATAP Foundation*CDEB3095*not the pinned leaf*'
  }
  It 'refuses an unsigned file under the right name' {
    { Test-BoltOnReleaseRetainedFile -Path (New-KeptCopy $script:Bad.Unsigned) -Signer $script:FoundationPin -TimestampSignerSha256 $script:TsaPin } | Should -Throw '*does not carry a Valid signature*'
  }
  It 'refuses a changed byte inside the signed file' {
    $copy = New-KeptCopy $script:GoodFile
    $bytes = [IO.File]::ReadAllBytes($copy); $bytes[0x400] = $bytes[0x400] -bxor 1; [IO.File]::WriteAllBytes($copy, $bytes)
    { Test-BoltOnReleaseRetainedFile -Path $copy -Signer $script:FoundationPin -TimestampSignerSha256 $script:TsaPin } | Should -Throw '*does not carry a Valid signature*'
  }
  It 'refuses a timestamp responder other than the pinned one' {
    { Test-BoltOnReleaseRetainedFile -Path $script:GoodFile -Signer $script:FoundationPin -TimestampSignerSha256 ('0' * 64) } | Should -Throw '*not the pinned responder*'
  }
  It 'refuses the right leaf when the pinned <Pin> differs' -ForEach @(@{ Pin = 'IssuingCaSha256' }, @{ Pin = 'RootSha256' }) {
    $other = Get-ApplicationReleaseOwnerSigner -Owner Foundation
    $other.$Pin = '0' * 64
    { Test-BoltOnReleaseRetainedFile -Path $script:GoodFile -Signer $other -TimestampSignerSha256 $script:TsaPin } | Should -Throw '*does not chain to the pinned issuing CA and root*'
  }
  It 'refuses a signed-output check of retained files that names no signer for them' {
    { Test-BoltOnReleaseSignedOutput -UnsignedRoot $TestDrive -SignedRoot $TestDrive -Inventory @(@{ path = 'a'; sha256 = 'b' }) -SignedFileNames @('a') -RetainedSignedFileNames @('b') -SigningWindows @{} -Signer $script:FoundationPin -TimestampSignerSha256 $script:TsaPin } | Should -Throw '*RetainedSigner*'
  }

  Context 'the independent verification, whole' {
    BeforeAll {
      . (Join-Path $script:Plans 'Invoke-BoltOnReleaseVerification.ps1')
      function Invoke-ReleasedVerification([string]$Build, [string]$SignedRoot, [string]$RequestPath, [string]$SignaturesPath) {
        $out = Join-Path $TestDrive "$([guid]::NewGuid().ToString('N')).json"
        $null = Invoke-BoltOnReleaseVerification -RequestPath $RequestPath -SignaturesPath $SignaturesPath -UnsignedRoot "$Build\Prepare\Unsigned" -SignedRoot $SignedRoot -OutputPath $out
        Get-Content -LiteralPath $out -Raw | ConvertFrom-Json -Depth 12
      }
    }
    It 'verifies the released <Release> with the Foundation signer for its retained file' -ForEach @(
      @{ Release = 'AceOutpost.BoltOn.CoordinatorCommunications\0.2.0\bm21782' }, @{ Release = 'AceOutpost.BoltOn.Orchestrator\0.2.0\bm21786' }, @{ Release = 'ATAP.Utilities.BoltOns.AIProxy\0.1.23\bm21809' }
    ) {
      $build = "$script:Evidence\$Release"
      $record = Invoke-ReleasedVerification $build "$build\Sign\Signed" "$build\Prepare\Approval-Request.json" "$build\Sign\signatures.json"
      $record.status | Should -BeExactly 'Verified' -Because ([string]$record.PSObject.Properties['error']?.Value)
      @($record.retainedFiles).Count | Should -Be 1
      $record.retainedFiles[0].signerSha256 | Should -BeExactly $script:FoundationPin.LeafSha256
      $record.pins.retainedLeaf | Should -BeExactly $script:FoundationPin.LeafSha256
    }
    It 'verifies <ProductId> <Next> with both kept files, and fails it when MigrationContract is <Kind>' -ForEach @(
      foreach ($case in @(
          @{ ProductId = 'AceOutpost.BoltOn.CoordinatorCommunications'; Next = '0.2.2'; Release = 'AceOutpost.BoltOn.CoordinatorCommunications\0.2.0\bm21782' }
          @{ ProductId = 'AceOutpost.BoltOn.Orchestrator'; Next = '0.2.2'; Release = 'AceOutpost.BoltOn.Orchestrator\0.2.0\bm21786' }
          @{ ProductId = 'ATAP.Utilities.BoltOns.AIProxy'; Next = '0.1.25'; Release = 'ATAP.Utilities.BoltOns.AIProxy\0.1.23\bm21809' })) {
        foreach ($kind in 'OlderKey', 'Unsigned') { $case + @{ Kind = $kind } }
      }
    ) {
      # The files of a released build, under the version of a later release. Only the two records are changed.
      $build = "$script:Evidence\$Release"; $contract = 'app/ATAP.Utilities.Sqlite.MigrationContract.dll'
      $id = [guid]::NewGuid().ToString('N'); $root = Join-Path $TestDrive "later-$id"
      Copy-Item -LiteralPath "$build\Sign\Signed" -Destination $root -Recurse
      foreach ($bad in $false, $true) {
        $request = Get-Content -LiteralPath "$build\Prepare\Approval-Request.json" -Raw | ConvertFrom-Json -Depth 14 -DateKind String
        $request.releaseVersion = $Next
        if ($bad) {
          [IO.File]::WriteAllBytes("$root\$contract", [IO.File]::ReadAllBytes($script:Bad[$Kind]))
          ($request.inventory | Where-Object path -CEQ $contract).sha256 = (Get-FileHash -LiteralPath $script:Bad[$Kind] -Algorithm SHA256).Hash
        }
        $requestPath = Join-Path $TestDrive "later-request-$id-$bad.json"; $request | ConvertTo-Json -Depth 14 | Set-Content -LiteralPath $requestPath
        $signatures = Get-Content -LiteralPath "$build\Sign\signatures.json" -Raw | ConvertFrom-Json -Depth 14 -DateKind String
        $signatures.releaseVersion = $Next
        $signatures.requestSha256 = (Get-FileHash -LiteralPath $requestPath -Algorithm SHA256).Hash
        $signaturesPath = Join-Path $TestDrive "later-signatures-$id-$bad.json"; $signatures | ConvertTo-Json -Depth 14 | Set-Content -LiteralPath $signaturesPath
        $record = Invoke-ReleasedVerification $build $root $requestPath $signaturesPath
        if ($bad) {
          $record.status | Should -BeExactly 'Failed'
          $record.error | Should -BeLike "Retained signed file 'ATAP.Utilities.Sqlite.MigrationContract.dll'*"
        } else {
          $record.status | Should -BeExactly 'Verified' -Because ([string]$record.PSObject.Properties['error']?.Value)
          @($record.retainedFiles).Count | Should -Be 2
          @($record.retainedFiles.signerSha256 | Select-Object -Unique) | Should -BeExactly @($script:FoundationPin.LeafSha256)
        }
      }
    }
    It 'fails Communications when its kept file is <Kind>, even though the approval request holds that file''s hash' -ForEach @(
      @{ Kind = 'Consulting'; Expected = '*not the pinned leaf*' }, @{ Kind = 'OlderKey'; Expected = '*not the pinned leaf*' }, @{ Kind = 'Unsigned'; Expected = '*does not carry a Valid signature*' }
    ) {
      $root = Join-Path $TestDrive "bad-$Kind"
      Copy-Item -LiteralPath "$script:CommsBuild\Sign\Signed" -Destination $root -Recurse
      [IO.File]::WriteAllBytes("$root\$script:KeptName", [IO.File]::ReadAllBytes($script:Bad[$Kind]))
      $request = Get-Content -LiteralPath "$script:CommsBuild\Prepare\Approval-Request.json" -Raw | ConvertFrom-Json -Depth 14 -DateKind String
      ($request.inventory | Where-Object path -CEQ $script:KeptName).sha256 = (Get-FileHash -LiteralPath $script:Bad[$Kind] -Algorithm SHA256).Hash
      $requestPath = Join-Path $TestDrive "request-$Kind.json"; $request | ConvertTo-Json -Depth 14 | Set-Content -LiteralPath $requestPath
      $signatures = Get-Content -LiteralPath "$script:CommsBuild\Sign\signatures.json" -Raw | ConvertFrom-Json -Depth 14 -DateKind String
      $signatures.requestSha256 = (Get-FileHash -LiteralPath $requestPath -Algorithm SHA256).Hash
      $signaturesPath = Join-Path $TestDrive "signatures-$Kind.json"; $signatures | ConvertTo-Json -Depth 14 | Set-Content -LiteralPath $signaturesPath
      $record = Invoke-ReleasedVerification $script:CommsBuild $root $requestPath $signaturesPath
      $record.status | Should -BeExactly 'Failed'
      $record.error | Should -BeLike $Expected
    }
    It 'fails Communications when its kept file is changed after Prepare' {
      $root = Join-Path $TestDrive 'changed'
      Copy-Item -LiteralPath "$script:CommsBuild\Sign\Signed" -Destination $root -Recurse
      # A good Foundation file, but not the one frozen at Prepare.
      [IO.File]::WriteAllBytes("$root\$script:KeptName", [IO.File]::ReadAllBytes("$root\app\ATAP.Utilities.Sqlite.MigrationContract.dll"))
      $record = Invoke-ReleasedVerification $script:CommsBuild $root "$script:CommsBuild\Prepare\Approval-Request.json" "$script:CommsBuild\Sign\signatures.json"
      $record.status | Should -BeExactly 'Failed'
      $record.error | Should -BeLike '*changed between the unsigned inventory and the signed output*'
    }
  }
}
