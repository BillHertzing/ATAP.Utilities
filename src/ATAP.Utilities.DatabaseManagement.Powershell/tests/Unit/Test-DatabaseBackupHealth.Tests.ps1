# Covers what counts as a backup, the check of each required file, and the separate
# SQL Server and backup folder results. sqlcmd is mocked.

BeforeAll {
  $moduleRoot = Split-Path (Split-Path $PSScriptRoot -Parent) -Parent
  . (Join-Path $moduleRoot 'public\Test-DatabaseBackupHealth.ps1')
}

Describe 'Test-DatabaseBackupHealth' -Tag 'Unit' {
  BeforeEach {
    $global:ConfigRootKeys = @{
      LocalDBsRootPathConfigRootKey              = 'LocalDBsRootPath'
      DatabaseBackupPublicationRootConfigRootKey = 'DatabaseBackupPublicationRoot'
      FastTempBasePathConfigRootKey              = 'FastTempBasePath'
    }
    Mock Get-PVal { if ($originalPSBoundParameters.ContainsKey($ParameterName)) { $originalPSBoundParameters[$ParameterName] } else { $DefaultValue } }
    $script:exitCode = 0
    $script:query = $null
    Mock sqlcmd {
      $script:query = $args[-1]
      $global:LASTEXITCODE = $script:exitCode
      $script:sqlRow
    }

    $root = Join-Path $TestDrive ([guid]::NewGuid().ToString('N'))
    $script:folder = Join-Path $root 'published' 'hosta' 'ATAPUtilities'
    New-Item -ItemType Directory -Path $script:folder -Force | Out-Null
    $script:arguments = @{
      ComputerName = 'HostA'; LocalDBsRoot = (Join-Path $root 'local')
      DatabaseBackupPublicationRoot = (Join-Path $root 'published'); Settings = @{}
    }

    $script:full = (Get-Date).AddHours(-30)
    $script:diff = (Get-Date).AddHours(-6)
    $script:fullFile = 'ATAPUtilities_FULL_20261220_012001.bak'
    $script:diffFile = 'ATAPUtilities_DIFF_20261221_012001.bak'
    $script:sqlRow = "ATAPUtilities|SIMPLE|$($script:full.ToString('s'))|$($script:diff.ToString('s'))|NULL|100|100|C:\b\$script:fullFile|C:\b\$script:diffFile"
    function Add-PublishedFile([string]$Name, [datetime]$Time) {
      $path = Join-Path $script:folder $Name
      [IO.File]::WriteAllBytes($path, [byte[]]::new(8192))
      (Get-Item -LiteralPath $path).LastWriteTime = $Time
    }
    Add-PublishedFile "$script:fullFile.gz.atapenc" $script:full
    Add-PublishedFile "$script:diffFile.gz.atapenc" $script:diff
  }

  It 'is healthy when both required files are published' {
    $result = Test-DatabaseBackupHealth @script:arguments
    $result.Healthy | Should -BeTrue -Because ($result.Findings.Detail -join '; ')
    $result.SqlBackup.Healthy | Should -BeTrue
    $result.BackupFolder.Healthy | Should -BeTrue
    $result.SqlBackup.Databases[0].LastDifferential.ToString('s') | Should -BeExactly $script:diff.ToString('s')
  }

  It 'reports a missing <Kind> file even though other files are present, as a folder finding only' -ForEach @(
    @{ Kind = 'full'; Name = 'fullFile' }
    @{ Kind = 'differential'; Name = 'diffFile' }
  ) {
    $file = (Get-Variable -Name $Name -Scope Script).Value
    Remove-Item -LiteralPath (Join-Path $script:folder "$file.gz.atapenc")
    $result = Test-DatabaseBackupHealth @script:arguments

    $result.Healthy | Should -BeFalse
    $result.SqlBackup.Healthy | Should -BeTrue
    $result.BackupFolder.Healthy | Should -BeFalse
    $result.BackupFolder.CriticalCount | Should -Be 1
    $result.BackupFolder.Findings[0].Check | Should -BeExactly 'BackupNotPublished'
    $result.BackupFolder.Findings[0].Detail | Should -BeLike "*newest $Kind backup*$file.gz.atapenc*"
  }

  It 'does not accept an unencrypted copy as the published file' {
    Rename-Item -LiteralPath (Join-Path $script:folder "$script:fullFile.gz.atapenc") $script:fullFile
    $result = Test-DatabaseBackupHealth @script:arguments
    $result.BackupFolder.Findings.Check | Should -Contain 'BackupNotPublished'
    $result.BackupFolder.Findings.Check | Should -Contain 'UnencryptedPublishedArtifact'
  }

  It 'does not require the file of a differential from an earlier chain' {
    $script:sqlRow = "ATAPUtilities|SIMPLE|$($script:diff.ToString('s'))|$($script:full.ToString('s'))|NULL|200|100|C:\b\$script:fullFile|C:\b\$script:diffFile"
    Remove-Item -LiteralPath (Join-Path $script:folder "$script:diffFile.gz.atapenc")
    $result = Test-DatabaseBackupHealth @script:arguments
    $result.Healthy | Should -BeTrue -Because ($result.Findings.Detail -join '; ')
    $result.SqlBackup.Databases[0].LastDifferential | Should -BeNullOrEmpty
  }

  It 'puts an old backup in the SQL Server result only' {
    $old = (Get-Date).AddDays(-3)
    $script:sqlRow = "ATAPUtilities|SIMPLE|$($old.ToString('s'))|NULL|NULL|100|NULL|C:\b\$script:fullFile|NULL"
    Remove-Item -LiteralPath (Join-Path $script:folder "$script:diffFile.gz.atapenc")
    (Get-Item -LiteralPath (Join-Path $script:folder "$script:fullFile.gz.atapenc")).LastWriteTime = $old
    $result = Test-DatabaseBackupHealth @script:arguments
    $result.SqlBackup.Findings.Check | Should -BeExactly 'StaleDailyCoverage'
    $result.BackupFolder.Healthy | Should -BeTrue
  }

  It 'never calls the folder healthy when no usable full is on record' {
    $script:sqlRow = 'ATAPUtilities|SIMPLE|NULL|NULL|NULL|NULL|NULL|NULL|NULL'
    $result = Test-DatabaseBackupHealth @script:arguments
    $result.SqlBackup.Findings.Check | Should -Contain 'NoBackupEverRecorded'
    $result.BackupFolder.Checked | Should -BeFalse
    $result.BackupFolder.Healthy | Should -BeFalse
  }

  It 'reports neither part healthy when SQL Server cannot be reached' {
    $script:exitCode = 1
    $result = Test-DatabaseBackupHealth @script:arguments
    foreach ($part in $result.SqlBackup, $result.BackupFolder) {
      $part.Checked | Should -BeFalse
      $part.Healthy | Should -BeFalse
    }
  }

  It 'asks only for backups that can protect the current database' {
    Test-DatabaseBackupHealth @script:arguments | Out-Null
    $script:query | Should -Match "type = 'D'\s+AND is_copy_only = 0 AND backup_finish_date >= d\.create_date"
    $script:query | Should -Match "type = 'I'\s+AND backup_finish_date >= d\.create_date"
  }
}
