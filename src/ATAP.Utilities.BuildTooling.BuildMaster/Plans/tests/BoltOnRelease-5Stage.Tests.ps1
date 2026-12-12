#Requires -Version 7.5
# Pester 6 tests for the BoltOn release pipeline: boundary, verifier, plan/runner contract.
# Nothing here signs, uploads, promotes or calls BuildMaster or ProGet.
# The two integration checks read already-released signed files when they exist on this host and skip otherwise.

BeforeDiscovery {
  $script:Released017 = 'D:\ATAPArtifacts\AgentWork\Sprint0017\DayPlan-20261208\Four-Tier-Readiness\AIProxy-017-Foundation-Sign-01'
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
    @{ ProductId = 'AceOutpost.BoltOn.CoordinatorCommunications' }
    @{ ProductId = 'AceOutpost.BoltOn.Orchestrator' }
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
    @{ ProductId = 'AceOutpost.BoltOn.Orchestrator' }
    @{ ProductId = 'AceOutpost.Installer' }
  ) {
    Get-BoltOnReleaseHeldTiers -ProductId $ProductId | Should -Contain 'Production'
    { Assert-BoltOnReleaseStageAllowed -Stage 'Production' -CeilingTier 'Production' -ProductId $ProductId } | Should -Throw '*is held*'
    { Assert-BoltOnReleaseStageAllowed -Stage 'Experimental' -CeilingTier 'Production' -ProductId $ProductId } | Should -Throw '*is held*'
    $path = Join-Path $TestDrive "held-$([guid]::NewGuid().ToString('N'))\version.json"
    $null = New-Item -ItemType Directory -Path (Split-Path -Parent $path) -Force
    Set-Content -LiteralPath $path -Value '{ "version": "0.1.11", "atapCeilingTier": "Production" }' -Encoding utf8NoBOM
    { Assert-BoltOnReleaseVersionTier -VersionJsonPath $path -CeilingTier 'Production' -ReleaseVersion '0.1.11' -ProductId $ProductId } | Should -Throw '*is not one of*'
  }

  It 'admits only AIProxy to Production' {
    @(Get-BoltOnReleaseProductionProducts) | Should -BeExactly @('ATAP.Utilities.BoltOns.AIProxy')
    @(Get-BoltOnReleaseHeldTiers -ProductId 'ATAP.Utilities.BoltOns.AIProxy').Count | Should -Be 0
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
    Set-Content -LiteralPath $path -Value (@{ version = $Version; atapCeilingTier = $Tier } | ConvertTo-Json) -Encoding utf8NoBOM
    $call = { Assert-BoltOnReleaseVersionTier -VersionJsonPath $path -CeilingTier $Ceiling -ReleaseVersion '0.1.11' -ProductId 'ATAP.Utilities.BoltOns.AIProxy' }
    if ($Message) { $call | Should -Throw $Message } else { & $call | Should -BeExactly 'Production' }
  }

  It 'has the runner pass the product to every ceiling and version check' {
    $runner = Get-Content -LiteralPath (Join-Path $script:Plans 'Invoke-BoltOnReleaseBuildMasterStage.ps1') -Raw
    ([regex]::Matches($runner, 'Assert-BoltOnReleaseStageAllowed -Stage \S+ -CeilingTier \$CeilingTier -ProductId \$ProductId')).Count | Should -Be 2
    ([regex]::Matches($runner, 'Assert-BoltOnReleaseStageAllowed -Stage')).Count | Should -Be 2
    $runner | Should -Match '-ReleaseVersion \$ReleaseVersion -ProductId \$ProductId'
  }

  It 'accepts a version.json whose atapCeilingTier and version equal the release variables (<Tier>)' -ForEach @(
    @{ Tier = 'Experimental' }
    @{ Tier = 'QA' }
  ) {
    $path = Join-Path $TestDrive "ok-$Tier\version.json"
    $null = New-Item -ItemType Directory -Path (Split-Path -Parent $path) -Force
    Set-Content -LiteralPath $path -Value (@{ version = '0.1.10'; atapCeilingTier = $Tier } | ConvertTo-Json) -Encoding utf8NoBOM
    Assert-BoltOnReleaseVersionTier -VersionJsonPath $path -CeilingTier $Tier -ReleaseVersion '0.1.10' | Should -BeExactly $Tier
  }

  It 'refuses version.json: <Case>' -ForEach @(
    @{ Case = 'no tier property'; Json = '{ "version": "0.1.10" }'; Ceiling = 'QA'; Message = '*has no "atapCeilingTier" property*' }
    @{ Case = 'property in another case'; Json = '{ "version": "0.1.10", "AtapCeilingTier": "QA" }'; Ceiling = 'QA'; Message = '*has no "atapCeilingTier" property*' }
    @{ Case = 'plain tier property only'; Json = '{ "version": "0.1.10", "tier": "QA" }'; Ceiling = 'QA'; Message = '*has no "atapCeilingTier" property*' }
    @{ Case = 'empty tier'; Json = '{ "version": "0.1.10", "atapCeilingTier": "" }'; Ceiling = 'QA'; Message = '*is not one of*' }
    @{ Case = 'tier in another case'; Json = '{ "version": "0.1.10", "atapCeilingTier": "qa" }'; Ceiling = 'QA'; Message = '*is not one of*' }
    @{ Case = 'unknown tier'; Json = '{ "version": "0.1.10", "atapCeilingTier": "Stable" }'; Ceiling = 'QA'; Message = '*is not one of*' }
    @{ Case = 'tier is not a string'; Json = '{ "version": "0.1.10", "atapCeilingTier": 4 }'; Ceiling = 'QA'; Message = '*is not one of*' }
    @{ Case = 'Production, even with a Production ceiling'; Json = '{ "version": "0.1.10", "atapCeilingTier": "Production" }'; Ceiling = 'Production'; Message = '*is not one of*' }
    @{ Case = 'tier below the ceiling'; Json = '{ "version": "0.1.10", "atapCeilingTier": "Experimental" }'; Ceiling = 'QA'; Message = '*CeilingTier is*They must be equal*' }
    @{ Case = 'tier above the ceiling'; Json = '{ "version": "0.1.10", "atapCeilingTier": "QA" }'; Ceiling = 'Experimental'; Message = '*CeilingTier is*They must be equal*' }
    @{ Case = 'empty ceiling'; Json = '{ "version": "0.1.10", "atapCeilingTier": "QA" }'; Ceiling = ''; Message = '*CeilingTier is*They must be equal*' }
    @{ Case = 'another version'; Json = '{ "version": "0.1.9", "atapCeilingTier": "QA" }'; Ceiling = 'QA'; Message = '*ReleaseVersion is*They must be equal*' }
    @{ Case = 'version with a suffix'; Json = '{ "version": "0.1.10-beta", "atapCeilingTier": "QA" }'; Ceiling = 'QA'; Message = '*ReleaseVersion is*They must be equal*' }
    @{ Case = 'no version'; Json = '{ "atapCeilingTier": "QA" }'; Ceiling = 'QA'; Message = '*ReleaseVersion is*They must be equal*' }
    @{ Case = 'not JSON'; Json = 'atapCeilingTier: QA'; Ceiling = 'QA'; Message = '*cannot be read as JSON*' }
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
