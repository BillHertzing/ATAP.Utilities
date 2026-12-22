#Requires -Version 7.0
# Both seeding restores set AUTO_CLOSE OFF. All backup, restore and SQL effects are mocked.

BeforeAll {
  . (Join-Path $PSScriptRoot '../../public/Export-ProductionDatabaseForSprintInit.ps1')
  function Write-PSFMessage {}
  function Test-DbaConnection { [CmdletBinding()] param($SqlInstance) throw 'Unmocked connection test' }
  function Backup-DbaDatabase { [CmdletBinding()] param($SqlInstance, $Database, $BackupDirectory, $BackupFileName, $Type, [switch]$CopyOnly, [switch]$CompressBackup) throw 'Unmocked backup' }
  function Restore-DbaDatabase { [CmdletBinding()] param($SqlInstance, $Database, $Path, [switch]$WithReplace) throw 'Unmocked restore' }
  function Invoke-DbaQuery { [CmdletBinding()] param($SqlInstance, $Database, $Query, [switch]$EnableException) throw 'Unmocked query' }
}

Describe 'Export-ProductionDatabaseForSprintInit AUTO_CLOSE' -Tag 'Unit' {
  BeforeEach {
    $script:events = [Collections.Generic.List[string]]::new()
    $script:onInstance = $null
    $script:parameters = @{
      SprintNumber = 17; BackupRootPath = $TestDrive; ProductionSqlInstance = 'prod'
      IntegrationSqlInstance = 'int'; QaSqlInstance = 'qa'; Confirm = $false
    }
    Mock Get-Module { [pscustomobject]@{ Name = 'dbatools' } } -ParameterFilter { $Name -eq 'dbatools' }
    Mock Import-Module {} -ParameterFilter { $Name -eq 'dbatools' }
    Mock Test-DbaConnection { [pscustomobject]@{ ConnectSuccess = $true } }
    Mock Backup-DbaDatabase { Set-Content -LiteralPath (Join-Path $BackupDirectory $BackupFileName) -Value 'synthetic' }
    Mock Restore-DbaDatabase { $script:events.Add("Restore:$SqlInstance") }
    Mock Invoke-DbaQuery {
      $script:events.Add("AutoClose:$SqlInstance")
      [pscustomobject]@{ is_auto_close_on = ($SqlInstance -eq $script:onInstance) }
    }
  }

  It 'sets AUTO_CLOSE OFF after each restore and reads it back' {
    $result = Export-ProductionDatabaseForSprintInit @script:parameters

    $result.IntegrationSeeded | Should -BeTrue
    $result.QASeeded | Should -BeTrue
    ($script:events -join '|') | Should -BeExactly 'Restore:int|AutoClose:int|Restore:qa|AutoClose:qa'
    Should -Invoke Invoke-DbaQuery -Times 2 -Exactly -ParameterFilter {
      $Database -eq 'master' -and
      $Query.Contains('ALTER DATABASE [ATAPUtilities] SET AUTO_CLOSE OFF;') -and
      $Query.Contains("SELECT is_auto_close_on FROM sys.databases WHERE name = N'ATAPUtilities';")
    }
  }

  It 'takes a copy-only backup, so the nightly differential chain is left alone' {
    Export-ProductionDatabaseForSprintInit @script:parameters | Out-Null

    Should -Invoke Backup-DbaDatabase -Times 1 -Exactly -ParameterFilter { $CopyOnly -and $Type -eq 'Full' }
  }

  It 'stops when AUTO_CLOSE reads back ON for <Instance>' -ForEach @(
    @{ Instance = 'int'; Restores = 1 }
    @{ Instance = 'qa'; Restores = 2 }
  ) {
    $script:onInstance = $Instance

    { Export-ProductionDatabaseForSprintInit @script:parameters } | Should -Throw '*AUTO_CLOSE is not read back as OFF*'
    Should -Invoke Restore-DbaDatabase -Times $Restores -Exactly
  }

  It 'changes nothing under WhatIf' {
    $parameters = $script:parameters.Clone()
    $parameters.Remove('Confirm')
    Export-ProductionDatabaseForSprintInit @parameters -WhatIf | Out-Null

    Should -Invoke Restore-DbaDatabase -Times 0 -Exactly
    Should -Invoke Invoke-DbaQuery -Times 0 -Exactly
  }
}
