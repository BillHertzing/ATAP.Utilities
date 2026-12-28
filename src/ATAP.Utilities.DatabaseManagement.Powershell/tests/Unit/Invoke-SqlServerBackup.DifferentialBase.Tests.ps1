# A differential whose base is not in the backup folder cannot be restored, so
# Invoke-SqlServerBackup must take a full instead. All SQL effects are mocked.

BeforeAll {
  Import-Module dbatools -ErrorAction Stop
  $script:moduleRoot = Split-Path (Split-Path $PSScriptRoot -Parent) -Parent
  . (Join-Path $script:moduleRoot 'private\Get-SqlServerDifferentialBase.ps1')
  . (Join-Path $script:moduleRoot 'private\SqlServerBackupArtifact.Helpers.ps1')
  . (Join-Path $script:moduleRoot 'public\Resolve-DatabaseSqlConnection.ps1')
  . (Join-Path $script:moduleRoot 'public\Invoke-SqlServerBackup.ps1')
  . (Join-Path $script:moduleRoot 'public\Protect-SqlServerBackupArtifact.ps1')
  # One properly encrypted file, copied wherever a test needs a good backup.
  $script:key = 'unit-test-only-secret-material'
  Mock Get-SecretATAP { $script:key }
  $plain = Join-Path $TestDrive 'plain.bak'
  $content = [byte[]]::new(8192)
  [Random]::new(1).NextBytes($content)
  [IO.File]::WriteAllBytes($plain, $content)
  $script:goodFile = (Protect-SqlServerBackupArtifact -InputPath $plain -IterationCount 100000 -Confirm:$false).OutputPath
}

Describe 'Get-SqlServerDifferentialBase' -Tag 'Unit' {
  BeforeEach {
    $script:folder = Join-Path $TestDrive ([guid]::NewGuid().ToString('N'))
    New-Item -ItemType Directory -Path $script:folder | Out-Null
    $script:row = [pscustomobject]@{
      BaseGuid = [guid]::NewGuid(); BackupType = 'D'; IsCopyOnly = $false; BaseFinished = Get-Date
      BaseDevice = 'C:\LocalDBs\PRODUCTION\Backup\Db1\Db1_FULL_20261221_194125.bak'
    }
    Mock Invoke-DbaQuery { $script:row }
    $script:arguments = @{ SqlInstance = 'srv'; DatabaseName = 'Db1'; BackupDirectory = $script:folder; ArtifactSuffix = @('.gz.atapenc') }
    $script:key = 'unit-test-only-secret-material'
    Mock Get-SecretATAP { $script:key }
    $script:baseFile = Join-Path $script:folder 'Db1_FULL_20261221_194125.bak.gz.atapenc'
    Copy-Item -LiteralPath $script:goodFile -Destination $script:baseFile
  }

  It 'accepts a normal full made by this command whose file is in the backup folder' {
    $result = Get-SqlServerDifferentialBase @script:arguments
    $result.Usable | Should -BeTrue
    $result.BaseFile | Should -BeExactly 'Db1_FULL_20261221_194125.bak'
  }

  It 'refuses the base when <Label>' -ForEach @(
    @{ Label = 'the database has none'; Change = { $script:row.BaseGuid = $null }; Reason = '*no full backup*' }
    @{ Label = 'the history does not hold it'; Change = { $script:row.BaseDevice = $null }; Reason = '*not in the backup history*' }
    @{ Label = 'a deployment snapshot moved it'; Change = { $script:row.BaseDevice = 'C:\x\Db1_PREMIG_20261213_123848.bak' }; Reason = '*not made by Invoke-SqlServerBackup*' }
    @{ Label = 'a hand-named full moved it'; Change = { $script:row.BaseDevice = 'C:\x\Db1_FULL_20261221_194125-copy.bak' }; Reason = '*not made by Invoke-SqlServerBackup*' }
    @{ Label = 'its name starts with other text'; Change = { $script:row.BaseDevice = 'C:\x\XDb1_FULL_20261221_194125.bak' }; Reason = '*not made by Invoke-SqlServerBackup*' }
    @{ Label = 'it is copy-only'; Change = { $script:row.IsCopyOnly = $true }; Reason = '*not a normal full*' }
    @{ Label = 'its file is missing'; Change = { Remove-Item (Join-Path $script:folder '*') }; Reason = '*not in the backup folder*' }
    @{ Label = 'its file is empty'; Change = { Clear-Content (Join-Path $script:folder '*.atapenc') }; Reason = '*not in the backup folder*' }
    @{ Label = 'only an unencrypted copy exists'; Change = { Rename-Item (Join-Path $script:folder 'Db1_FULL_20261221_194125.bak.gz.atapenc') 'Db1_FULL_20261221_194125.bak' }; Reason = '*not in the backup folder*' }
    @{ Label = 'SQL Server returns nothing'; Change = { $script:row = $null }; Reason = '*no data file*' }
  ) {
    . $Change
    $result = Get-SqlServerDifferentialBase @script:arguments
    $result.Usable | Should -BeFalse
    $result.Reason | Should -BeLike $Reason
  }

  It 'refuses a base file that <Label>' -ForEach @(
    @{ Label = 'is overwritten with junk'; Damage = { param($f) [IO.File]::WriteAllBytes($f, [byte[]](1..9000 | ForEach-Object { $_ % 251 })) } }
    @{ Label = 'has one changed byte'; Damage = { param($f) $b = [IO.File]::ReadAllBytes($f); $b[$b.Length - 1] = $b[$b.Length - 1] -bxor 1; [IO.File]::WriteAllBytes($f, $b) } }
    @{ Label = 'is cut short'; Damage = { param($f) $b = [IO.File]::ReadAllBytes($f); [IO.File]::WriteAllBytes($f, $b[0..($b.Length - 17)]) } }
    @{ Label = 'was made with another key'; Damage = { $script:key = 'another-made-up-key' } }
  ) {
    & $Damage $script:baseFile
    $result = Get-SqlServerDifferentialBase @script:arguments
    $result.Usable | Should -BeFalse
    $result.Reason | Should -BeLike '*failed its check*'
  }

  It 'refuses the base when the key cannot be read' {
    Mock Get-SecretATAP { throw 'vault refused' }
    Mock Start-Sleep {}
    $result = Get-SqlServerDifferentialBase @script:arguments
    $result.Usable | Should -BeFalse
    $result.Reason | Should -BeLike '*could not be checked*vault refused*'
  }

  It 'accepts a plain or 7-Zip file when the caller does (<Suffix>)' -ForEach @(@{ Suffix = '' }, @{ Suffix = '.7z' }) {
    Set-Content -LiteralPath (Join-Path $script:folder "Db1_FULL_20261221_194125.bak$Suffix") -Value 'x'
    $script:arguments.ArtifactSuffix = @('', '.7z')
    (Get-SqlServerDifferentialBase @script:arguments).Usable | Should -BeTrue
  }
}

Describe 'Time limit of the key lookup' -Tag 'Unit' {
  BeforeAll {
    # A harmless program with the name of the vault program, which runs for about 12 seconds.
    $script:slowProgram = Join-Path $TestDrive 'bws.exe'
    Copy-Item -LiteralPath "$env:SystemRoot\System32\PING.EXE" -Destination $script:slowProgram
  }
  BeforeEach {
    $script:key = 'unit-test-only-secret-material'
    $PSDefaultParameterValues['Get-SqlServerBackupEncryptionPasswordBytes:MaxAttempts'] = 1
    Mock Get-SecretATAP {
      & $script:slowProgram -n 13 127.0.0.1 *> $null
      if ($LASTEXITCODE -ne 0) { throw 'native read failed' }
      $script:key
    }
  }

  AfterEach {
    foreach ($name in @($PSDefaultParameterValues.Keys -like '*-SqlServerBackup*')) { $PSDefaultParameterValues.Remove($name) }
  }

  It 'stops a lookup that hangs, then takes the full as for an unavailable key' {
    $folder = Join-Path $TestDrive 'limit'
    New-Item -ItemType Directory -Path $folder -Force | Out-Null
    Copy-Item -LiteralPath $script:goodFile -Destination (Join-Path $folder 'Db1_FULL_20261221_194125.bak.gz.atapenc')
    Mock Invoke-DbaQuery { [pscustomobject]@{ BaseGuid = [guid]::NewGuid(); BackupType = 'D'; IsCopyOnly = $false; BaseFinished = Get-Date; BaseDevice = 'C:\b\Db1_FULL_20261221_194125.bak' } }
    $PSDefaultParameterValues['Get-SqlServerBackupEncryptionPasswordBytes:TimeoutSeconds'] = 2
    $PSDefaultParameterValues['Test-SqlServerBackupArtifact:MaxKeyAttempts'] = 1
    $timer = [Diagnostics.Stopwatch]::StartNew()
    $result = Get-SqlServerDifferentialBase -SqlInstance 'srv' -DatabaseName 'Db1' -BackupDirectory $folder -ArtifactSuffix '.gz.atapenc'
    $timer.Elapsed.TotalSeconds | Should -BeLessThan 9
    $result.Usable | Should -BeFalse
    $result.Reason | Should -BeLike '*could not be checked*longer than 2 seconds*'
    $result.Reason | Should -Not -Match $script:key
  }

  It 'leaves a program of the same name that another process started' {
    $other = Start-Process cmd.exe -ArgumentList '/c', "`"$script:slowProgram`" -n 13 127.0.0.1" -WindowStyle Hidden -PassThru
    try {
      { Get-SqlServerBackupEncryptionPasswordBytes -EncryptionSecretName 'x' -TimeoutSeconds 2 } | Should -Throw '*longer than 2 seconds*'
      $other.HasExited | Should -BeFalse
    }
    finally { if (-not $other.HasExited) { $other.Kill($true) } }
  }

  It 'returns the key when the lookup is in time, and passes other failures on' {
    Mock Get-SecretATAP { $script:key }
    [Text.Encoding]::UTF8.GetString((Get-SqlServerBackupEncryptionPasswordBytes -EncryptionSecretName 'x')) | Should -BeExactly $script:key
    Mock Get-SecretATAP { throw 'vault refused' }
    Mock Start-Sleep {}
    { Get-SqlServerBackupEncryptionPasswordBytes -EncryptionSecretName 'x' } | Should -Throw '*vault refused*'
  }
}

Describe 'Retry of the key lookup' -Tag 'Unit' {
  BeforeEach {
    $script:key = 'unit-test-only-secret-material'
    $script:calls = 0
    $script:failures = 0
    $script:waits = [Collections.Generic.List[int]]::new()
    $script:messages = [Collections.Generic.List[string]]::new()
    Mock Start-Sleep { $script:waits.Add($Seconds) }
    Mock Write-PSFMessage { $script:messages.Add("$Level $Message") }
    # Like the real command: the code of the failed step is only on the inner error.
    $script:innerCode = 'ATAP.SecretRead.Bws.NativeRead'
    function New-LookupError([string]$Code) {
      [Management.Automation.ErrorRecord]::new([InvalidOperationException]::new("Secret read failed [$Code]."), $Code, 'InvalidOperation', $null)
    }
    Mock Get-SecretATAP {
      $script:calls++
      if ($script:calls -le $script:failures) {
        try { throw (New-LookupError $script:innerCode) } catch { throw (New-LookupError 'ATAP.SecretRead.Wrapper.ReadProvider') }
      }
      $script:key
    }
  }

  It 'keeps the differential when the lookup fails <Count> times and then works' -ForEach @(@{ Count = 1 }, @{ Count = 3 }) {
    $script:failures = $Count
    $folder = Join-Path $TestDrive "retry$Count"
    New-Item -ItemType Directory -Path $folder -Force | Out-Null
    Copy-Item -LiteralPath $script:goodFile -Destination (Join-Path $folder 'Db1_FULL_20261221_194125.bak.gz.atapenc')
    Mock Invoke-DbaQuery { [pscustomobject]@{ BaseGuid = [guid]::NewGuid(); BackupType = 'D'; IsCopyOnly = $false; BaseFinished = Get-Date; BaseDevice = 'C:\b\Db1_FULL_20261221_194125.bak' } }
    (Get-SqlServerDifferentialBase -SqlInstance 'srv' -DatabaseName 'Db1' -BackupDirectory $folder -ArtifactSuffix '.gz.atapenc').Usable | Should -BeTrue
    $script:waits | Should -Be @(10, 30, 60)[0..($Count - 1)]
  }

  It 'still encrypts the backup when the first lookup fails' {
    $script:failures = 1
    $source = Join-Path $TestDrive 'retry-source.bak'
    [IO.File]::WriteAllBytes($source, [byte[]](1..200))
    (Protect-SqlServerBackupArtifact -InputPath $source -IterationCount 100000 -Confirm:$false).Success | Should -BeTrue
    $script:calls | Should -Be 2
  }

  It 'gives up after four attempts and logs each one without the key' {
    $script:failures = 99
    { Get-SqlServerBackupEncryptionPasswordBytes -EncryptionSecretName 'x' } | Should -Throw '*ReadProvider*'
    $script:calls | Should -Be 4
    $script:waits | Should -Be @(10, 30, 60)
    $attempts = @($script:messages | Where-Object { $_ -like 'Warning Attempt * of 4 *Bws.NativeRead*' })
    $attempts | Should -HaveCount 4
    $attempts[3] | Should -BeLike '*No attempts are left.'
    $script:messages -join '' | Should -Not -Match $script:key
  }

  It 'gives up at once on <Code>' -ForEach @(
    'Bws.MatchSecret', 'Bws.DiscoverNative', 'Bws.LoadTokenReader', 'Token.LocateCredential' | ForEach-Object { @{ Code = $_ } }
  ) {
    $script:innerCode = "ATAP.SecretRead.$Code"
    $script:failures = 99
    { Get-SqlServerBackupEncryptionPasswordBytes -EncryptionSecretName 'x' } | Should -Throw
    $script:calls | Should -Be 1
    $script:waits | Should -HaveCount 0
    $script:messages -join '' | Should -BeLike "*$Code*Another attempt cannot help.*"
  }

  It 'is not misled by a permanent error from before the lookup' {
    try { throw (New-LookupError 'ATAP.SecretRead.Bws.MatchSecret') } catch { $null = $_ }
    $script:failures = 1
    Get-SqlServerBackupEncryptionPasswordBytes -EncryptionSecretName 'x' | Out-Null
    $script:calls | Should -Be 2
  }

  It 'does not start a wait that would pass the total limit' {
    $script:failures = 99
    { Get-SqlServerBackupEncryptionPasswordBytes -EncryptionSecretName 'x' -TotalTimeoutSeconds 5 } | Should -Throw
    $script:calls | Should -Be 1
    $script:messages -join '' | Should -BeLike '*total limit of 5 seconds*'
  }
}

Describe 'Invoke-SqlServerBackup differential fallback' -Tag 'Unit' {
  BeforeEach {
    $global:ConfigRootKeys = @{
      LocalDBsRootPathConfigRootKey              = 'LocalDBsRootPath'
      DatabaseBackupPublicationRootConfigRootKey = 'DatabaseBackupPublicationRoot'
    }
    Mock Get-PVal { if ($originalPSBoundParameters.ContainsKey($ParameterName)) { $originalPSBoundParameters[$ParameterName] } else { $DefaultValue } }
    Mock Resolve-DatabaseSqlConnection {
      [pscustomobject]@{
        Connection    = [Microsoft.Data.SqlClient.SqlConnection]::new('Data Source=srv;Initial Catalog=Db1;Integrated Security=True')
        IsCallerOwned = $false
      }
    }
    $script:taken = [Collections.Generic.List[object]]::new()
    Mock Backup-DbaDatabase {
      $script:taken.Add([pscustomobject]@{ Type = $Type; Description = $Description; CopyOnly = [bool]$CopyOnly })
      Set-Content -LiteralPath (Join-Path @($Path)[0] $FilePath) -Value 'synthetic backup'
      [pscustomobject]@{ FullName = 'x' }
    }
    $script:backup = @{
      DatabaseName = 'Db1'; SqlInstance = 'srv'; UseTrustedConnection = $true; Confirm = $false; ComputerName = 'HostA'
      LocalDBsRoot = (Join-Path $TestDrive 'local'); DatabaseBackupPublicationRoot = (Join-Path $TestDrive 'published')
    }
  }

  It 'takes the differential when its base is usable' {
    Mock Get-SqlServerDifferentialBase { [pscustomobject]@{ Usable = $true; Reason = 'ok' } }
    $result = Invoke-SqlServerBackup @script:backup -BackupType Differential
    $result.BackupType | Should -BeExactly 'Differential'
    $script:taken[0].Type | Should -BeExactly 'Differential'
    Split-Path $result.BackupFile -Leaf | Should -Match '^Db1_DIFF_\d{8}_\d{6}\.bak$'
    Should -Invoke Get-SqlServerDifferentialBase -Times 1 -Exactly -ParameterFilter {
      $BackupDirectory -eq (Join-Path $TestDrive 'published' 'hosta' 'Db1') -and ($ArtifactSuffix -join '|') -eq '|.7z'
    }
  }

  It 'takes and names a full, and warns, when the base is not usable' {
    Mock Get-SqlServerDifferentialBase { [pscustomobject]@{ Usable = $false; Reason = 'the test says so' } }
    Mock Write-PSFMessage {}
    $result = Invoke-SqlServerBackup @script:backup -BackupType Differential
    $result.BackupType | Should -BeExactly 'Full'
    $result.RequestedBackupType | Should -BeExactly 'Differential'
    $script:taken | Should -HaveCount 1
    $script:taken[0].Type | Should -BeExactly 'Full'
    $script:taken[0].CopyOnly | Should -BeFalse -Because 'the next differential must be able to use it'
    Split-Path $result.BackupFile -Leaf | Should -Match '^Db1_FULL_\d{8}_\d{6}\.bak$'
    Should -Invoke Write-PSFMessage -Times 1 -Exactly -ParameterFilter { $Level -eq 'Warning' -and $Message -like '*the test says so*' }
  }

  It 'takes a full and logs why when the real base file is damaged' {
    Mock Get-SecretATAP { $script:key }
    $published = Join-Path $TestDrive 'published' 'hosta' 'Db1'
    New-Item -ItemType Directory -Path $published -Force | Out-Null
    $file = Join-Path $published 'Db1_FULL_20261221_194125.bak'
    Copy-Item -LiteralPath $script:goodFile -Destination "$file.gz.atapenc"
    Mock Invoke-DbaQuery { [pscustomobject]@{ BaseGuid = [guid]::NewGuid(); BackupType = 'D'; IsCopyOnly = $false; BaseFinished = Get-Date; BaseDevice = 'C:\b\Db1_FULL_20261221_194125.bak' } }
    $script:realCheck = Get-Command Get-SqlServerDifferentialBase -CommandType Function
    # Unprotected test databases accept plain files, so ask for the encrypted one here.
    Mock Get-SqlServerDifferentialBase { & $script:realCheck -SqlInstance $SqlInstance -DatabaseName $DatabaseName -BackupDirectory $BackupDirectory -ArtifactSuffix '.gz.atapenc' -EncryptionSecretName $EncryptionSecretName }
    Mock Write-PSFMessage {}
    (Invoke-SqlServerBackup @script:backup -BackupType Differential).BackupType | Should -BeExactly 'Differential'

    [IO.File]::WriteAllBytes("$file.gz.atapenc", [byte[]]::new(9000))
    (Invoke-SqlServerBackup @script:backup -BackupType Differential).BackupType | Should -BeExactly 'Full'
    Should -Invoke Write-PSFMessage -Times 1 -Exactly -ParameterFilter { $Level -eq 'Warning' -and $Message -like '*failed its check*' }
  }

  It 'takes a full when the base cannot be checked' {
    Mock Get-SqlServerDifferentialBase { throw 'msdb refused' }
    (Invoke-SqlServerBackup @script:backup -BackupType Differential).BackupType | Should -BeExactly 'Full'
  }

  It 'does not check a base for a requested full' {
    Mock Get-SqlServerDifferentialBase { throw 'must not run' }
    (Invoke-SqlServerBackup @script:backup -BackupType Full).BackupType | Should -BeExactly 'Full'
    Should -Invoke Get-SqlServerDifferentialBase -Times 0 -Exactly
  }

  It 'stores the requested type and module version with the backup' {
    Mock Get-SqlServerDifferentialBase { [pscustomobject]@{ Usable = $true; Reason = 'ok' } }
    Invoke-SqlServerBackup @script:backup -BackupType Differential | Out-Null
    $script:taken[0].Description | Should -BeExactly 'Invoke-SqlServerBackup source; requested Differential'
  }

  It 'takes nothing under WhatIf' {
    Mock Get-SqlServerDifferentialBase { [pscustomobject]@{ Usable = $false; Reason = 'none' } }
    $script:backup.Remove('Confirm')
    Invoke-SqlServerBackup @script:backup -BackupType Differential -WhatIf | Out-Null
    Should -Invoke Backup-DbaDatabase -Times 0 -Exactly
  }
}

Describe 'Deployment backups leave the nightly chain alone' -Tag 'Unit' {
  It 'takes a copy-only backup in <File>' -ForEach @(
    @{ File = 'src\ATAP.Utilities.DatabaseManagement.Powershell\public\New-DatabasePreMigrationSnapshot.ps1' }
    @{ File = 'Database\Powershell\public\Reset-DatabaseLadderTier.ps1' }
    @{ File = 'Database\Powershell\public\Export-ProductionDatabaseForSprintInit.ps1' }
  ) {
    $path = Join-Path (Split-Path (Split-Path $script:moduleRoot -Parent) -Parent) $File
    $ast = [Management.Automation.Language.Parser]::ParseFile($path, [ref]$null, [ref]$null)
    $calls = @($ast.FindAll({ param($n) $n -is [Management.Automation.Language.CommandAst] -and $n.GetCommandName() -eq 'Backup-DbaDatabase' }, $true))
    $calls | Should -HaveCount 1
    @($calls[0].CommandElements | Where-Object { $_ -is [Management.Automation.Language.CommandParameterAst] -and $_.ParameterName -eq 'CopyOnly' }) | Should -HaveCount 1
  }
}
