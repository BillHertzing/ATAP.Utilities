#Requires -Modules @{ ModuleName = 'Pester'; ModuleVersion = '6.2.0' }
# Unit tests for the private Flyway checksum helper used by the V6 rehearsal contract.
BeforeAll {
  $script:moduleRoot = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
  $script:repoRoot = [IO.Path]::GetFullPath((Join-Path $script:moduleRoot '../..'))
  . (Join-Path $script:moduleRoot 'private/Get-FlywayMigrationChecksum.ps1')
  function New-SqlFile([string]$Text, [switch]$Bom) {
    $path = Join-Path $TestDrive ([guid]::NewGuid().ToString('N') + '.sql')
    [IO.File]::WriteAllText($path, $Text, [Text.UTF8Encoding]::new([bool]$Bom))
    $path
  }
}

Describe 'Get-FlywayMigrationChecksum' -Tag 'Unit' {
  BeforeEach { Mock Write-PSFMessage {} }

  It 'matches the checksum Flyway recorded for the V6 rebaseline (draft 12, empty-database test 2026-12-01) for <Script>' -ForEach @(
    @{ Script = 'V00010__V6_Identity_And_Rule_Core.sql'; Expected = 1773073811 }
    @{ Script = 'V00020__V6_ExpertSystem_Workflow_And_Materialization.sql'; Expected = 1668672970 }
    @{ Script = 'V00030__V6_Tags_And_Dictionary.sql'; Expected = -348804069 }
    @{ Script = 'V00031__V6_Commander_Identity.sql'; Expected = -1223118622 }
    @{ Script = 'V00032__V6_Commander_VerifySignIn.sql'; Expected = 1478705407 }
    @{ Script = 'V00033__V6_Commander_Procedure_Access.sql'; Expected = -707619085 }
    @{ Script = 'V00034__V6_Active_Account_Enrollment.sql'; Expected = 1271854570 }
  ) {
    Get-FlywayMigrationChecksum -Path ([IO.Path]::GetFullPath((Join-Path $script:repoRoot "Database/Flyway/SQL/$Script"))) | Should -Be $Expected
  }
  It 'matches the pre-V6 checksum pinned for the archived <Script>' -ForEach @(
    @{ Script = 'V00010__Create_ATAPUtilities_Initial_Schema_And_Seed.sql'; Expected = 1708932941 }
    @{ Script = 'V00030__Create_AceOutpostContentSummaryPrototype.sql'; Expected = -2126084359 }
  ) {
    Get-FlywayMigrationChecksum -Path ([IO.Path]::GetFullPath((Join-Path $script:repoRoot "Database/Flyway/Archive/ATAPUtilities-Legacy-0.1.26-Pre-V6/SQL/$Script"))) | Should -Be $Expected
  }
  It 'is independent of LF, CRLF and CR line endings and of a UTF-8 byte-order mark' {
    $lf = Get-FlywayMigrationChecksum -Path (New-SqlFile "SELECT 1;`nSELECT 2;`n")
    Get-FlywayMigrationChecksum -Path (New-SqlFile "SELECT 1;`r`nSELECT 2;`r`n") | Should -Be $lf
    Get-FlywayMigrationChecksum -Path (New-SqlFile "SELECT 1;`rSELECT 2;`r") | Should -Be $lf
    Get-FlywayMigrationChecksum -Path (New-SqlFile "SELECT 1;`nSELECT 2;`n" -Bom) | Should -Be $lf
    Get-FlywayMigrationChecksum -Path (New-SqlFile "SELECT 1;`nSELECT 2;") | Should -Be $lf
  }
  It 'changes when the content changes' {
    $a = Get-FlywayMigrationChecksum -Path (New-SqlFile "SELECT 1;`n")
    Get-FlywayMigrationChecksum -Path (New-SqlFile "SELECT 2;`n") | Should -Not -Be $a
  }
  It 'returns 0 for an empty file' {
    Get-FlywayMigrationChecksum -Path (New-SqlFile '') | Should -Be 0
  }
  It 'refuses <Label>' -ForEach @(
    @{ Label = 'a relative path'; Path = 'V00010__X.sql'; Expect = '*absolute and trim-exact*' }
    @{ Label = 'a missing file'; Path = 'C:\Absent\V00010__X.sql'; Expect = '*not found*' }
  ) {
    { Get-FlywayMigrationChecksum -Path $Path } | Should -Throw $Expect
  }
  It 'refuses a file that is not strict UTF-8' {
    $path = Join-Path $TestDrive 'bad.sql'
    [IO.File]::WriteAllBytes($path, [byte[]](0x53, 0xFF, 0xFE, 0x0A))
    { Get-FlywayMigrationChecksum -Path $path } | Should -Throw '*not strict UTF-8*'
  }
}
