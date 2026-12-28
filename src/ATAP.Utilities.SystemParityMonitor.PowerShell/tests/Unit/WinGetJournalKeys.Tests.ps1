#Requires -Modules @{ModuleName='Pester';ModuleVersion='6.2.0'}

BeforeAll {
  $privateRoot = Join-Path $PSScriptRoot '../../private'
  function Write-ParityMessage { param($FunctionName, $ModuleName, $Level, $Message) }
  . (Join-Path $privateRoot 'ConvertTo-ParityPackageName.ps1')
  . (Join-Path $privateRoot 'ConvertTo-ParityWinGetSurfaces.ps1')
  . (Join-Path $privateRoot 'Test-ParityJournalCorrelation.ps1')
}

Describe 'WinGet inventory and existing journal contract' -Tag Unit, WinGetPreparation {
  It 'correlates both emitted canonical keys without rewriting journal history' {
    $rows = @(ConvertTo-ParityWinGetSurfaces -Source fixture -Packages @(@{ Id = 'SQLite.SQLite'; Version = '3.54.1' }))
    foreach ($row in @($rows | Where-Object Category -EQ PackageManager)) {
      $entry = [pscustomobject]@{ Id = 'fixture'; Category = 'PackageManager'; Item = $row.Item; Status = 'Recorded' }
      (Test-ParityJournalCorrelation -JournalEntries @($entry) -Category $row.Category -Item $row.Item).Id | Should -Be fixture
    }
    ($rows | Where-Object Item -EQ 'Machine/WinGet/sqlite-sqlite/Installed').Value | Should -Be '3.54.1'
  }

  It 'does not treat dotted IDs or the Chocolatey key as the WinGet journal key' {
    $entries = @(
      [pscustomobject]@{ Category = 'PackageManager'; Item = 'Machine/WinGet/sqlite.sqlite'; Status = 'Recorded' },
      [pscustomobject]@{ Category = 'PackageManager'; Item = 'Machine/Chocolatey/sqlite'; Status = 'Recorded' }
    )
    Test-ParityJournalCorrelation -JournalEntries $entries -Category PackageManager -Item 'Machine/WinGet/sqlite-sqlite' | Should -BeNullOrEmpty
    $entries[0].Item | Should -Be 'Machine/WinGet/sqlite.sqlite'
  }

  It 'requires a separate declaration for the Installed companion' {
    $entry = [pscustomobject]@{ Category = 'PackageManager'; Item = 'Machine/WinGet/sqlite-sqlite'; Status = 'Applied' }
    Test-ParityJournalCorrelation -JournalEntries @($entry) -Category PackageManager -Item 'Machine/WinGet/sqlite-sqlite/Installed' | Should -BeNullOrEmpty
  }
}
