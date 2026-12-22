# Covers what counts as a backup, the check of each required file, and the separate
# SQL Server and backup folder results. sqlcmd is mocked.

BeforeAll {
  $moduleRoot = Split-Path (Split-Path $PSScriptRoot -Parent) -Parent
  . (Join-Path $moduleRoot 'public\Test-DatabaseBackupHealth.ps1')
  . (Join-Path $moduleRoot 'public\Protect-SqlServerBackupArtifact.ps1')
  # One properly encrypted file, copied wherever a test needs a good backup.
  $script:key = 'unit-test-only-secret-material'
  Mock Get-SecretATAP { $script:key }
  $plain = Join-Path $TestDrive 'plain.bak'
  $content = [byte[]]::new(8192)
  [Random]::new(1).NextBytes($content)
  [IO.File]::WriteAllBytes($plain, $content)
  $script:goodFile = (Protect-SqlServerBackupArtifact -InputPath $plain -IterationCount 100000 -Confirm:$false).OutputPath
}

Describe 'Test-DatabaseBackupHealth' -Tag 'Unit' {
  BeforeEach {
    $global:ConfigRootKeys = @{
      LocalDBsRootPathConfigRootKey              = 'LocalDBsRootPath'
      DatabaseBackupPublicationRootConfigRootKey = 'DatabaseBackupPublicationRoot'
      FastTempBasePathConfigRootKey              = 'FastTempBasePath'
    }
    Mock Get-PVal { if ($originalPSBoundParameters.ContainsKey($ParameterName)) { $originalPSBoundParameters[$ParameterName] } else { $DefaultValue } }
    $script:key = 'unit-test-only-secret-material'
    Mock Get-SecretATAP { $script:key }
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
      Copy-Item -LiteralPath $script:goodFile -Destination $path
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

  It 'reports a <Kind> file that <Label>, although name, date and size look right' -ForEach @(
    foreach ($kind in 'full', 'differential') {
      foreach ($case in @(
          @{ Label = 'is overwritten with junk'; Damage = { param($f) [IO.File]::WriteAllBytes($f, [byte[]](1..9000 | ForEach-Object { $_ % 251 })) } }
          @{ Label = 'has one changed byte'; Damage = { param($f) $b = [IO.File]::ReadAllBytes($f); $b[$b.Length - 1] = $b[$b.Length - 1] -bxor 1; [IO.File]::WriteAllBytes($f, $b) } }
          @{ Label = 'is cut short'; Damage = { param($f) $b = [IO.File]::ReadAllBytes($f); [IO.File]::WriteAllBytes($f, $b[0..($b.Length - 17)]) } }
        )) { @{ Kind = $kind; Label = $case.Label; Damage = $case.Damage } }
    }
  ) {
    $name = "$($Kind -eq 'full' ? $script:fullFile : $script:diffFile).gz.atapenc"
    $path = Join-Path $script:folder $name
    $time = (Get-Item -LiteralPath $path).LastWriteTime
    & $Damage $path
    (Get-Item -LiteralPath $path).LastWriteTime = $time
    (Get-Item -LiteralPath $path).Length | Should -BeGreaterThan 4096

    $result = Test-DatabaseBackupHealth @script:arguments
    $result.Healthy | Should -BeFalse
    $result.SqlBackup.Healthy | Should -BeTrue
    $result.BackupFolder.Checked | Should -BeTrue
    $result.BackupFolder.Healthy | Should -BeFalse
    $result.BackupFolder.Findings | Should -HaveCount 1
    $result.BackupFolder.Findings[0].Check | Should -BeExactly 'DamagedArtifact'
    $result.BackupFolder.Findings[0].Detail | Should -BeLike "*$name*"
  }

  It 'reports files made with another key' {
    $script:key = 'another-made-up-key'
    $result = Test-DatabaseBackupHealth @script:arguments
    $result.BackupFolder.Healthy | Should -BeFalse
    $result.BackupFolder.Findings.Check | Should -Be @('DamagedArtifact', 'DamagedArtifact')
  }

  It 'reports not checked, never healthy, when <Label>' -ForEach @(
    @{ Label = 'the key cannot be read'; Setup = { Mock Get-SecretATAP { throw 'vault refused' } }; Files = 2 }
    @{ Label = 'the key is empty'; Setup = { $script:key = '' }; Files = 2 }
    @{ Label = 'a file is locked'; Setup = { $script:lock = [IO.File]::Open((Join-Path $script:folder "$script:fullFile.gz.atapenc"), 'Open', 'ReadWrite', 'None') }; Files = 1 }
  ) {
    $script:lock = $null
    try {
      . $Setup
      $result = Test-DatabaseBackupHealth @script:arguments
    }
    finally { if ($script:lock) { $script:lock.Dispose() } }
    $result.Healthy | Should -BeFalse
    $result.BackupFolder.Checked | Should -BeFalse
    $result.BackupFolder.Healthy | Should -BeFalse
    @($result.BackupFolder.Findings.Check) | Should -Be (@('ArtifactNotChecked') * $Files)
    $result.SqlBackup.Healthy | Should -BeTrue
  }

  It 'reads the key once by SecretName, reveals nothing and writes no file' {
    $before = @(Get-ChildItem -LiteralPath $TestDrive -Recurse -File).FullName
    $script:messages = [Collections.Generic.List[string]]::new()
    Mock Write-PSFMessage { $script:messages.Add([string]$Message) }
    $script:key = 'another-made-up-key'
    $result = Test-DatabaseBackupHealth @script:arguments
    Should -Invoke Get-SecretATAP -Times 1 -Exactly -ParameterFilter { $SecretName -eq 'dbEncryption.ATAPUtilities.Production' -and $SecretStoreType -eq 'BitwardenSecretsManager' }
    ($result | ConvertTo-Json -Depth 6) + ($script:messages -join '') | Should -Not -Match 'another-made-up-key'
    @(Get-ChildItem -LiteralPath $TestDrive -Recurse -File).FullName | Should -Be $before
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
