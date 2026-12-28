# A fake connection records the SQL text and returns queued state rows. No SQL Server is used.

BeforeAll {
  $moduleRoot = Split-Path (Split-Path $PSScriptRoot -Parent) -Parent
  Import-Module dbatools -ErrorAction Stop
  . (Join-Path $moduleRoot 'public\Resolve-DatabaseSqlConnection.ps1')
  . (Join-Path $moduleRoot 'public\Set-SqlDatabaseRoleMembership.ps1')
  . (Join-Path $moduleRoot 'public\Set-DatabaseBackupPrincipal.ps1')

  $script:missing = '1|0|0|0|HOSTA\SvcSQLServer|'
  $script:noRole = '1|1|1|0|HOSTA\SvcSQLServer|HOSTA\SvcSQLServer'
  $script:good = '1|1|1|1|HOSTA\SvcSQLServer|HOSTA\SvcSQLServer'
}

Describe 'Set-DatabaseBackupPrincipal' -Tag 'Unit' {
  BeforeEach {
    $script:rows = [Collections.Generic.Queue[string]]::new()
    $script:executed = [Collections.Generic.List[string]]::new()
    $script:disposed = 0
    $script:connection = [pscustomobject]@{}
    $script:connection | Add-Member ScriptMethod CreateCommand {
      $command = [pscustomobject]@{ CommandText = '' }
      $command | Add-Member ScriptMethod ExecuteScalar { $script:rows.Dequeue() }
      $command | Add-Member ScriptMethod ExecuteNonQuery { $script:executed.Add($this.CommandText); 0 }
      $command | Add-Member ScriptMethod Dispose { }
      $command
    }
    $script:connection | Add-Member ScriptMethod Dispose { $script:disposed++ }
    Mock Set-SqlDatabaseRoleMembership { [pscustomobject]@{ Status = 'Success' } }
    $script:arguments = @{ SqlConnection = $script:connection; DatabaseName = 'Db1'; Confirm = $false }
  }

  It 'creates the user, grants only db_backupoperator and reads it back' {
    $script:rows.Enqueue($script:missing); $script:rows.Enqueue($script:good)
    $result = Set-DatabaseBackupPrincipal @script:arguments
    $result.Status | Should -BeExactly 'Granted'
    $result.IsCompliant | Should -BeTrue
    $script:executed | Should -HaveCount 1
    $script:executed[0] | Should -BeExactly 'USE [Db1]; CREATE USER [HOSTA\SvcSQLServer];'
    Should -Invoke Set-SqlDatabaseRoleMembership -Times 1 -Exactly
    Should -Invoke Set-SqlDatabaseRoleMembership -Times 1 -Exactly -ParameterFilter {
      $RoleName -ceq 'db_backupoperator' -and $DatabasePrincipal -ceq 'HOSTA\SvcSQLServer' -and $DatabaseName -ceq 'Db1' -and $Ensure -ceq 'Present'
    }
  }

  It 'does not create a user that exists' {
    $script:rows.Enqueue($script:noRole); $script:rows.Enqueue($script:good)
    (Set-DatabaseBackupPrincipal @script:arguments).Status | Should -BeExactly 'Granted'
    $script:executed | Should -HaveCount 0
  }

  It 'changes nothing when access is already correct' {
    $script:rows.Enqueue($script:good)
    (Set-DatabaseBackupPrincipal @script:arguments).Status | Should -BeExactly 'AlreadyCompliant'
    $script:executed | Should -HaveCount 0
    Should -Invoke Set-SqlDatabaseRoleMembership -Times 0 -Exactly
  }

  It 'only reports under <Mode>' -ForEach @(@{ Mode = 'AuditOnly'; Status = 'Audited' }, @{ Mode = 'WhatIf'; Status = 'WhatIf' }) {
    $script:rows.Enqueue($script:missing)
    $switch = @{ $Mode = $true }
    $result = Set-DatabaseBackupPrincipal @script:arguments @switch
    $result.Status | Should -BeExactly $Status
    $result.IsCompliant | Should -BeFalse
    $script:executed | Should -HaveCount 0
    Should -Invoke Set-SqlDatabaseRoleMembership -Times 0 -Exactly
  }

  It 'throws when <Label>' -ForEach @(
    @{ Label = 'the login is missing'; Rows = @('0|0|0|0|HOSTA\SvcSQLServer|'); Message = '*has no login*'; Changes = 0 }
    @{ Label = 'the user is right but the login is missing'; Rows = @('0|1|1|1|HOSTA\SvcSQLServer|HOSTA\SvcSQLServer'); Message = '*has no login*'; Changes = 0 }
    @{ Label = 'the user belongs to an older account'; Rows = @('1|1|0|0|HOSTA\SvcSQLServer|HOSTA\SvcSQLServer'); Message = '*different account*'; Changes = 0 }
    @{ Label = 'the grant did not take'; Rows = @('1|0|0|0|HOSTA\SvcSQLServer|', '1|1|1|0|HOSTA\SvcSQLServer|HOSTA\SvcSQLServer'); Message = '*after the grant*'; Changes = 1 }
    @{ Label = 'the state cannot be read'; Rows = @(''); Message = '*did not report*'; Changes = 0 }
  ) {
    foreach ($row in $Rows) { $script:rows.Enqueue($row) }
    { Set-DatabaseBackupPrincipal @script:arguments } | Should -Throw $Message
    $script:executed | Should -HaveCount $Changes
  }

  It 'closes a connection it opened and leaves the caller''s open' {
    Mock Resolve-DatabaseSqlConnection { [pscustomobject]@{ Connection = $script:connection; IsCallerOwned = $false } }
    $script:rows.Enqueue($script:good); $script:rows.Enqueue($script:good)
    Set-DatabaseBackupPrincipal @script:arguments | Out-Null
    $script:disposed | Should -Be 0
    Set-DatabaseBackupPrincipal -DBConnectionStringSecretName 'Test.Secret' -DatabaseName 'Db1' | Out-Null
    $script:disposed | Should -Be 1
  }
}
