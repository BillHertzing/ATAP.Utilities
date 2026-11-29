#Requires -Version 7.0
#Requires -Modules @{ ModuleName = 'Pester'; ModuleVersion = '6.2.0' }
# A zip cannot hold an empty folder, so a package with no seed files expands without db\seeds.
# The rehearsal stands in an empty db\seeds only in a folder it expanded itself and only when the
# manifest lists no seed files; every other missing-seeds case keeps the hard failure.
BeforeAll {
  $publicDir = Join-Path (Split-Path -Parent (Split-Path -Parent $PSScriptRoot)) 'public'
  . (Join-Path $publicDir 'Invoke-DatabasePackageRehearsal.ps1')
  . (Join-Path $publicDir 'Invoke-FlywayRehearsal.ps1')
  . (Join-Path $publicDir 'Get-DatabasePackageManifest.ps1')
  . (Join-Path $publicDir 'Expand-DatabaseChangePackage.ps1')
  if (-not (Get-Command Write-PSFMessage -ErrorAction SilentlyContinue)) {
    function global:Write-PSFMessage { param([Parameter(ValueFromRemainingArguments = $true)]$rest) }
  }
  function script:New-ExpandedFixture {
    param([string]$Name)
    $root = Join-Path $TestDrive $Name
    New-Item -ItemType Directory -Path (Join-Path $root 'db\migrations') -Force | Out-Null
    Set-Content -LiteralPath (Join-Path $root 'db\migrations\V00010__Fixture.sql') -Value 'SELECT 1;'
    Set-Content -LiteralPath (Join-Path $root 'flyway.toml') -Value '[flyway]'
    $root
  }
}

Describe 'Invoke-DatabasePackageRehearsal missing db\seeds' -Tag 'Unit' {
  BeforeEach {
    $script:seenDataPathExisted = $null
    $script:nupkg = Join-Path $TestDrive 'Fixture.Database.0.1.0.nupkg'
    Set-Content -LiteralPath $script:nupkg -Value 'not a real archive; expansion is mocked'
    Mock Write-PSFMessage {}
    Mock Invoke-FlywayRehearsal {
      $script:seenDataPathExisted = Test-Path -LiteralPath $FlywayDataPath -PathType Container
      [pscustomobject]@{ Success = $true; ValidateOutput = 'ok'; MigrateOutput = 'ok'; ElapsedSeconds = 1 }
    }
  }

  It 'creates an empty db\seeds in its own expansion when the manifest lists no seeds' {
    $script:expanded = New-ExpandedFixture -Name 'noSeeds'
    Mock Expand-DatabaseChangePackage { $script:expanded }
    Mock Get-DatabasePackageManifest {
      [pscustomobject]@{ dbChangeUnit = 'Fixture.Database'; files = @([pscustomobject]@{ path = 'db/migrations/V00010__Fixture.sql'; kind = 'migration' }) }
    }
    $result = Invoke-DatabasePackageRehearsal -NupkgPath $script:nupkg -BuildId '1' -Confirm:$false
    $result.Success | Should -BeTrue
    $script:seenDataPathExisted | Should -BeTrue
    Should -Invoke Invoke-FlywayRehearsal -Times 1 -Exactly
    Test-Path -LiteralPath $script:expanded | Should -BeFalse -Because 'the owned expansion is still cleaned up'
  }

  It 'still fails when the manifest lists seed files (<Label>)' -ForEach @(
    @{ Label = 'kind seed'; Entry = [pscustomobject]@{ path = 'db/seeds/Data1.csv'; kind = 'seed' } }
    @{ Label = 'seeds path only'; Entry = [pscustomobject]@{ path = 'db\seeds\Data1.csv'; kind = 'other' } }
  ) {
    $script:expanded = New-ExpandedFixture -Name "listed$($Label -replace ' ', '')"
    $script:entry = $Entry
    Mock Expand-DatabaseChangePackage { $script:expanded }
    Mock Get-DatabasePackageManifest { [pscustomobject]@{ dbChangeUnit = 'Fixture.Database'; files = @($script:entry) } }
    { Invoke-DatabasePackageRehearsal -NupkgPath $script:nupkg -BuildId '1' -Confirm:$false } |
      Should -Throw '*not deployable*db\seeds*'
    Should -Invoke Invoke-FlywayRehearsal -Times 0 -Exactly
  }

  It 'does not create db\seeds in a caller-supplied package folder' {
    $folder = New-ExpandedFixture -Name 'callerOwned'
    Mock Expand-DatabaseChangePackage { throw 'Expansion must not occur' }
    Mock Get-DatabasePackageManifest { [pscustomobject]@{ dbChangeUnit = 'Fixture.Database'; files = @() } }
    { Invoke-DatabasePackageRehearsal -PackagePath $folder -BuildId '1' -Confirm:$false } |
      Should -Throw '*not deployable*db\seeds*'
    Test-Path -LiteralPath (Join-Path $folder 'db\seeds') | Should -BeFalse
    Should -Invoke Invoke-FlywayRehearsal -Times 0 -Exactly
  }

  It 'leaves an existing db\seeds untouched' {
    $script:expanded = New-ExpandedFixture -Name 'hasSeeds'
    New-Item -ItemType Directory -Path (Join-Path $script:expanded 'db\seeds') | Out-Null
    Set-Content -LiteralPath (Join-Path $script:expanded 'db\seeds\Data1.csv') -Value 'a,b'
    Mock Expand-DatabaseChangePackage { $script:expanded }
    Mock Get-DatabasePackageManifest {
      [pscustomobject]@{ dbChangeUnit = 'Fixture.Database'; files = @([pscustomobject]@{ path = 'db/seeds/Data1.csv'; kind = 'seed' }) }
    }
    (Invoke-DatabasePackageRehearsal -NupkgPath $script:nupkg -BuildId '1' -Confirm:$false).Success | Should -BeTrue
    Should -Invoke Invoke-FlywayRehearsal -Times 1 -Exactly
  }
}
