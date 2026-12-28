param([string] $FixtureRoot)

BeforeAll {
  $moduleRoot = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
  # Unload every copy first (for example the packaged module a promoted-tier run already imported);
  # two same-named modules make Pester refuse the -ModuleName mocks below.
  Get-Module -Name 'ATAP.Utilities.Security.PKI.PowerShell' -All | Remove-Module -Force -ErrorAction SilentlyContinue
  $script:c3Module = Import-Module (Join-Path $moduleRoot 'ATAP.Utilities.Security.PKI.PowerShell.psm1') -Force -PassThru -ErrorAction Stop -DisableNameChecking
  $script:publisher = Get-Command Invoke-PkiCrlPublisher -Module $script:c3Module.Name
  $script:fixtureBase = if ($FixtureRoot) { $FixtureRoot } else { $TestDrive }

  function Write-C3TestFeed {
    param($Fixture, [string] $Tier, [string[]] $Serials, [datetime] $Generated = [datetime]::UtcNow)
    $issuer = if ($Tier -eq 'Production') { 'B' * 64 } else { 'A' * 64 }
    $envelope = @{
      schemaVersion = 1
      tier = $Tier
      issuerCertificateSha256 = $issuer
      generatedUtc = $Generated.ToString('o')
      entries = @($Serials | ForEach-Object {
        @{ SerialNumberHex = $_; RevokedUtc = '2026-01-01T00:00:00Z'; Reason = 'KeyCompromise' }
      })
    }
    $path = Join-Path $Fixture.Feeds "$Tier.json"
    ConvertTo-Json -InputObject $envelope -Depth 5 | Set-Content -LiteralPath $path -Encoding utf8NoBOM
    $path
  }

  function Get-C3TestSnapshot {
    param([string] $Path)
    [pscustomobject]@{
      Bytes = [Convert]::ToBase64String([IO.File]::ReadAllBytes($Path))
      Hash = (Get-FileHash -LiteralPath $Path -Algorithm SHA256).Hash
      LastWrite = [IO.File]::GetLastWriteTimeUtc($Path)
    }
  }

  function Assert-C3TestSnapshot {
    param([string] $Path, $Expected)
    $actual = Get-C3TestSnapshot $Path
    $actual.Bytes | Should -BeExactly $Expected.Bytes
    $actual.Hash | Should -BeExactly $Expected.Hash
    $actual.LastWrite | Should -Be $Expected.LastWrite
  }

  function Invoke-C3TestPublisher {
    param($Fixture)
    $arguments = $Fixture.Arguments
    & $script:publisher @arguments
  }
}

AfterAll {
  if ($script:c3Module) { Remove-Module -ModuleInfo $script:c3Module -ErrorAction SilentlyContinue }
}

Describe 'Invoke-PkiCrlPublisher C3 Revision 2' -Tag 'Unit' {
  BeforeEach {
    Mock Get-PkiOrganizationSetting -ModuleName $script:c3Module.Name {}
    Mock Resolve-PkiSetting -ModuleName $script:c3Module.Name { 30 }
    Mock Test-PkiCertificateRevocationList -ModuleName $script:c3Module.Name {
      @{ IsValid = $true; RemainingDays = 29 }
    }
    Mock New-PkiStoreCaCertificateRevocationList -ModuleName $script:c3Module.Name {}
    Mock Publish-PkiCertificateRevocationList -ModuleName $script:c3Module.Name {}
    Mock Write-PkiEvent -ModuleName $script:c3Module.Name {}
    Mock Write-PSFMessage -ModuleName $script:c3Module.Name {}

    $root = Join-Path $script:fixtureBase ('C3-Fixture-' + [guid]::NewGuid().ToString('N'))
    $feeds = Join-Path $root 'Feeds'
    $null = New-Item -ItemType Directory -Force -Path $feeds
    $storeCas = @(
      @{ OrganizationToken = 'test'; CaFileStem = 'nonproduction'; Thumbprint = ('C' * 40) }
      @{ OrganizationToken = 'test'; CaFileStem = 'production'; Thumbprint = ('D' * 40) }
    )
    $groups = @{}
    foreach ($name in @('NonProduction', 'Production')) {
      $stem = $name.ToLowerInvariant()
      $state = Join-Path $root 'test' $stem
      $crlDirectory = Join-Path $state 'crl'
      $crl = Join-Path $crlDirectory "$stem.crl"
      $null = New-Item -ItemType Directory -Force -Path $crlDirectory
      'mock CRL' | Set-Content -LiteralPath $crl
      'mock CA' | Set-Content -LiteralPath (Join-Path $state "$stem.crt")
      [IO.File]::SetLastWriteTimeUtc($crl, [datetime]::UtcNow.AddMinutes(5))
      $groups[$name] = @{
        OutputPath = Join-Path $state 'revoked.json'
        IssuerCertificateSha256 = if ($name -eq 'Production') { 'B' * 64 } else { 'A' * 64 }
        EnabledFeeds = @{}
      }
    }

    $groups.NonProduction.EnabledFeeds.Experimental = Join-Path $feeds 'Experimental.json'
    $groups.Production.EnabledFeeds.Production = Join-Path $feeds 'Production.json'
    $null = New-Item -ItemType Directory -Force -Path (Join-Path $root 'Publish')
    $fixture = @{
      Feeds = $feeds
      NonProduction = $groups.NonProduction
      Production = $groups.Production
      Arguments = @{
        CaBasePath = $root; PublishPath = Join-Path $root 'Publish'; DeliveryHost = 'localhost'
        Cadence = 'OnRevocationPlusResign'; ResignIntervalDays = 7; Organization = @()
        StoreCa = $storeCas; SkipHealthCheck = $true; Confirm = $false
        C3RevocationAggregation = @{
          Groups = $groups; MaxFeedAge = [timespan]::FromHours(3)
          FutureClockTolerance = [timespan]::FromMinutes(5)
        }
      }
    }
  }

  It 'starts with Experimental, enables other tiers, and isolates Production' {
    $null = Write-C3TestFeed $fixture Experimental '11'
    $null = Write-C3TestFeed $fixture Production '99'

    $first = @(Invoke-C3TestPublisher $fixture)
    $first[0].C3Status | Should -Be 'Updated'
    $first[0].C3AffectedTier | Should -BeNullOrEmpty
    $first[0].Due | Should -BeTrue
    $first[0].Reason | Should -Be 'revoked.json changed after the CRL was signed'
    Should -Invoke New-PkiStoreCaCertificateRevocationList -ModuleName $script:c3Module.Name -Exactly -Times 1 -ParameterFilter { $CaFileStem -eq 'nonproduction' }
    (Get-Content -LiteralPath $fixture.NonProduction.OutputPath -Raw | ConvertFrom-Json).SerialNumberHex | Should -Be '11'
    (Get-Content -LiteralPath $fixture.Production.OutputPath -Raw | ConvertFrom-Json).SerialNumberHex | Should -Be '99'
    $production = Get-C3TestSnapshot $fixture.Production.OutputPath

    $expected = @('11')
    $serials = [ordered]@{ Development = '22'; Integration = '33'; QA = '44' }
    foreach ($tier in $serials.Keys) {
      $fixture.NonProduction.EnabledFeeds[$tier] = Write-C3TestFeed $fixture $tier $serials[$tier]
      $expected += $serials[$tier]
      $current = @(Invoke-C3TestPublisher $fixture)
      $current[0].C3Status | Should -Be 'Updated'
      $current[1].C3Status | Should -Be 'Unchanged'
      $entries = Get-Content -LiteralPath $fixture.NonProduction.OutputPath -Raw | ConvertFrom-Json
      ($entries.SerialNumberHex -join ',') | Should -Be ($expected -join ',')
      Assert-C3TestSnapshot $fixture.Production.OutputPath $production
    }
  }

  It 'names the missing or stale enabled tier and retains the last-good aggregate' {
    $null = Write-C3TestFeed $fixture Experimental '11'
    $null = Write-C3TestFeed $fixture Production '99'
    $development = Write-C3TestFeed $fixture Development '22'
    $fixture.NonProduction.EnabledFeeds.Development = $development
    $null = Invoke-C3TestPublisher $fixture
    $baseline = Get-C3TestSnapshot $fixture.NonProduction.OutputPath
    Remove-Item -LiteralPath $development
    $null = Write-C3TestFeed $fixture Experimental @('11', '33')

    $missing = @(Invoke-C3TestPublisher $fixture)
    $missing[0].C3Status | Should -Be 'Missing'
    $missing[0].C3AffectedTier | Should -Be 'Development'
    $missing[0].Due | Should -BeFalse
    $missing[1].C3Status | Should -Be 'Unchanged'
    Assert-C3TestSnapshot $fixture.NonProduction.OutputPath $baseline

    $null = Write-C3TestFeed $fixture Development '22' ([datetime]::UtcNow.AddHours(-4))
    $stale = @(Invoke-C3TestPublisher $fixture)
    $stale[0].C3Status | Should -Be 'Stale'
    $stale[0].C3AffectedTier | Should -Be 'Development'
    Assert-C3TestSnapshot $fixture.NonProduction.OutputPath $baseline

    $null = Write-C3TestFeed $fixture Development '22'
    $recovered = @(Invoke-C3TestPublisher $fixture)
    $recovered[0].C3Status | Should -Be 'Updated'
    $entries = Get-Content -LiteralPath $fixture.NonProduction.OutputPath -Raw | ConvertFrom-Json
    ($entries.SerialNumberHex -join ',') | Should -Be '11,22,33'
  }

  It 'preserves aggregate bytes and last-write time on a timestamp-only refresh' {
    $feed = Write-C3TestFeed $fixture Experimental '11' ([datetime]::UtcNow.AddMinutes(-10))
    $null = Write-C3TestFeed $fixture Production '99'
    $null = Invoke-C3TestPublisher $fixture
    $baseline = Get-C3TestSnapshot $fixture.NonProduction.OutputPath
    $initialFeedTime = [IO.File]::GetLastWriteTimeUtc($feed)

    $null = Write-C3TestFeed $fixture Experimental '11'
    [IO.File]::SetLastWriteTimeUtc($feed, $initialFeedTime.AddSeconds(2))
    $refresh = @(Invoke-C3TestPublisher $fixture)
    $refresh[0].C3Status | Should -Be 'Unchanged'
    $refresh[0].Due | Should -BeFalse
    Assert-C3TestSnapshot $fixture.NonProduction.OutputPath $baseline
  }
}
