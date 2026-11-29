#Requires -Version 7.0
# Restore-DatabaseFromSnapshot sets AUTO_CLOSE OFF after the restore. All SQL effects are mocked.

BeforeAll {
  . (Join-Path $PSScriptRoot '../../public/Restore-DatabaseFromSnapshot.ps1')
  function Write-PSFMessage {}
  function Restore-DbaDatabase { param($SqlInstance, $Path, $DatabaseName, [switch]$WithReplace, [switch]$EnableException) throw 'Unmocked restore' }
  function Invoke-DbaQuery { [CmdletBinding()] param($SqlInstance, $Database, $Query, [switch]$EnableException) throw 'Unmocked query' }
  function Get-FlywaySchemaVersion { [CmdletBinding()] param($SqlInstance, $DatabaseName, [switch]$IntegratedSecurity) throw 'Unmocked history read' }
}

Describe 'Restore-DatabaseFromSnapshot AUTO_CLOSE' -Tag 'Unit' {
  BeforeEach {
    $script:backup = Join-Path $TestDrive 'snapshot.bak'
    Set-Content -LiteralPath $script:backup -Value 'synthetic'
    $script:events = [Collections.Generic.List[string]]::new()
    Mock Restore-DbaDatabase { $script:events.Add('Restore') }
    Mock Invoke-DbaQuery {
      $script:events.Add('AutoClose')
      [pscustomobject]@{ is_auto_close_on = $false }
    }
    Mock Get-FlywaySchemaVersion { [pscustomobject]@{ Success = $true; InstalledRank = 1; Version = '1' } }
  }

  It 'sets AUTO_CLOSE OFF after the restore and reads it back' {
    $result = Restore-DatabaseFromSnapshot -BackupPath $script:backup -DatabaseName 'Sample]Db' -SqlInstance 'fixture'

    $result.Restored | Should -BeTrue
    ($script:events -join '|') | Should -BeExactly 'Restore|AutoClose'
    Should -Invoke Invoke-DbaQuery -Times 1 -Exactly -ParameterFilter {
      $SqlInstance -eq 'fixture' -and $Database -eq 'master' -and
      $Query.Contains('ALTER DATABASE [Sample]]Db] SET AUTO_CLOSE OFF;') -and
      $Query.Contains("SELECT is_auto_close_on FROM sys.databases WHERE name = N'Sample]Db';")
    }
  }

  It 'reports failure when AUTO_CLOSE reads back ON' {
    Mock Invoke-DbaQuery { [pscustomobject]@{ is_auto_close_on = $true } }

    $result = Restore-DatabaseFromSnapshot -BackupPath $script:backup -DatabaseName 'SampleDb' -SqlInstance 'fixture'

    $result.Restored | Should -BeFalse
    ($result.Errors -join ' ') | Should -Match 'AUTO_CLOSE is not read back as OFF'
  }

  It 'reports failure when the read-back returns no row' {
    Mock Invoke-DbaQuery {}

    $result = Restore-DatabaseFromSnapshot -BackupPath $script:backup -DatabaseName 'SampleDb' -SqlInstance 'fixture'

    $result.Restored | Should -BeFalse
  }

  It 'does not change AUTO_CLOSE when the restore fails' {
    Mock Restore-DbaDatabase { throw 'synthetic restore failure' }

    $result = Restore-DatabaseFromSnapshot -BackupPath $script:backup -DatabaseName 'SampleDb' -SqlInstance 'fixture'

    $result.Restored | Should -BeFalse
    Should -Invoke Invoke-DbaQuery -Times 0 -Exactly
  }

  It 'changes nothing under WhatIf' {
    Restore-DatabaseFromSnapshot -BackupPath $script:backup -DatabaseName 'SampleDb' -SqlInstance 'fixture' -WhatIf | Out-Null

    Should -Invoke Restore-DbaDatabase -Times 0 -Exactly
    Should -Invoke Invoke-DbaQuery -Times 0 -Exactly
  }
}
