function Set-DatabaseBackupPrincipal {
  <#
  .SYNOPSIS
    Gives the SQL Server service account permission to back up one database, and nothing more.

  .DESCRIPTION
    The scheduled backup tasks run as <machine>\SvcSQLServer. Recreating a database removes
    its users, so that account can no longer back it up. This function puts the access back:

      1. reads the machine name from SQL Server, never from the caller;
      2. creates the database user for <machine>\SvcSQLServer if it is missing;
      3. adds it to db_backupoperator with Set-SqlDatabaseRoleMembership; and
      4. reads the result back and throws if it is not correct.

    db_backupoperator can back the database up but cannot read its tables. The function never
    grants db_owner, a server role or an object permission, and never creates a login.

    db_owner in the database is enough to run it. SQL Server would let db_owner create the
    user even when the account has no login, and backups would still fail, so the function
    throws when the login is missing.

  .PARAMETER SqlConnection
    An open connection to use. The caller keeps ownership of it.

  .PARAMETER DBConnectionStringSecretName
    SecretName of the connection string to use.

  .PARAMETER DatabaseName
    The database to give access to. It must already exist.

  .PARAMETER AuditOnly
    Reports the current state and changes nothing.

  .OUTPUTS
    PSCustomObject with DatabaseName, Account, DatabaseUser, LoginExists, UserExists, SidMatches,
    IsBackupOperator, IsCompliant and Status (Audited, AlreadyCompliant, Granted or WhatIf).

  .EXAMPLE
    Set-DatabaseBackupPrincipal -DBConnectionStringSecretName $secretName -DatabaseName 'ATAPUtilities' -AuditOnly

  .LINK
    Set-SqlDatabaseRoleMembership
  .LINK
    Test-DatabaseBackupHealth
  #>
  [CmdletBinding(SupportsShouldProcess, ConfirmImpact = 'Medium', DefaultParameterSetName = 'DBConnectionStringSecretName')]
  [OutputType([PSCustomObject])]
  param(
    [Parameter(Mandatory, ParameterSetName = 'SqlConnection')]
    [ValidateNotNull()][object] $SqlConnection,

    [Parameter(Mandatory, ParameterSetName = 'DBConnectionStringSecretName')]
    [ValidateNotNullOrEmpty()][string] $DBConnectionStringSecretName,

    [Parameter(Mandatory)][ValidateNotNullOrEmpty()][string] $DatabaseName,

    [switch] $AuditOnly
  )

  begin {
    $fn = 'Set-DatabaseBackupPrincipal'
    $mn = 'ATAP.Utilities.DatabaseManagement.Powershell'
    $serviceAccountName = 'SvcSQLServer'
    $roleName = 'db_backupoperator'
    foreach ($helper in 'Resolve-DatabaseSqlConnection', 'Set-SqlDatabaseRoleMembership') {
      if (-not (Get-Command -Name $helper -CommandType Function -ErrorAction SilentlyContinue)) {
        . (Join-Path $PSScriptRoot "$helper.ps1")
      }
    }

    # Looks the user up by account SID, because its name can differ from the account name.
    $readState = {
      param($Connection)
      $command = $Connection.CreateCommand()
      try {
        $command.CommandText = @"
USE [$($DatabaseName.Replace(']', ']]'))];
DECLARE @account sysname = CAST(SERVERPROPERTY('MachineName') AS nvarchar(128)) + N'\$serviceAccountName';
DECLARE @user sysname = (
  SELECT TOP (1) [name] FROM sys.database_principals
  WHERE [sid] = SUSER_SID(@account) OR [name] = @account
  ORDER BY CASE WHEN [sid] = SUSER_SID(@account) THEN 0 ELSE 1 END);
SELECT CONCAT_WS(N'|',
  CASE WHEN SUSER_ID(@account) IS NULL THEN 0 ELSE 1 END,
  CASE WHEN @user IS NULL THEN 0 ELSE 1 END,
  CASE WHEN EXISTS (SELECT 1 FROM sys.database_principals WHERE [name] = @user AND [sid] = SUSER_SID(@account)) THEN 1 ELSE 0 END,
  CASE WHEN EXISTS (
    SELECT 1 FROM sys.database_role_members AS m
    JOIN sys.database_principals AS r ON r.principal_id = m.role_principal_id
    JOIN sys.database_principals AS u ON u.principal_id = m.member_principal_id
    WHERE r.[name] = N'$roleName' AND u.[name] = @user) THEN 1 ELSE 0 END,
  @account,
  ISNULL(@user, N''));
"@
        $text = [string]$command.ExecuteScalar()
      }
      finally {
        $command.Dispose()
      }
      $parts = $text.Split('|')
      if ($parts.Count -ne 6) { throw "SQL Server did not report the backup account state for '$DatabaseName'." }
      [PSCustomObject]@{
        DatabaseName     = $DatabaseName
        Account          = $parts[4]
        DatabaseUser     = $parts[5]
        LoginExists      = $parts[0] -eq '1'
        UserExists       = $parts[1] -eq '1'
        SidMatches       = $parts[2] -eq '1'
        IsBackupOperator = $parts[3] -eq '1'
        IsCompliant      = ($parts[0] -eq '1' -and $parts[1] -eq '1' -and $parts[2] -eq '1' -and $parts[3] -eq '1')
        Status           = 'Audited'
      }
    }
  }

  process {
    $connection = $null
    $ownsConnection = $false
    try {
      if ($PSCmdlet.ParameterSetName -eq 'SqlConnection') {
        $connection = $SqlConnection
      }
      else {
        $resolution = Resolve-DatabaseSqlConnection -OriginalPSBoundParameters $PSBoundParameters `
          -DBConnectionStringSecretName $DBConnectionStringSecretName -DatabaseName $DatabaseName -ErrorAction Stop
        $connection = $resolution.Connection
        $ownsConnection = -not [bool]$resolution.IsCallerOwned
      }

      $state = & $readState $connection
      if ($AuditOnly) { return $state }
      if ($state.IsCompliant) {
        $state.Status = 'AlreadyCompliant'
        Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Verbose -Message "'$($state.Account)' already has $roleName in '$DatabaseName'."
        return $state
      }
      if (-not $state.LoginExists) {
        throw "'$($state.Account)' has no login on this SQL Server, so it could not run backups. Create the login first."
      }
      if ($state.UserExists -and -not $state.SidMatches) {
        throw "Database user '$($state.DatabaseUser)' in '$DatabaseName' belongs to a different account than '$($state.Account)'. Correct it by hand."
      }
      if (-not $PSCmdlet.ShouldProcess("$DatabaseName", "Give '$($state.Account)' the role $roleName")) {
        $state.Status = 'WhatIf'
        return $state
      }

      if (-not $state.UserExists) {
        $command = $connection.CreateCommand()
        try {
          $command.CommandText = "USE [$($DatabaseName.Replace(']', ']]'))]; CREATE USER [$($state.Account.Replace(']', ']]'))];"
          [void]$command.ExecuteNonQuery()
        }
        finally {
          $command.Dispose()
        }
      }
      $null = Set-SqlDatabaseRoleMembership -SqlConnection $connection -DatabaseName $DatabaseName `
        -DatabasePrincipal $state.Account -RoleName $roleName -Ensure Present -Confirm:$false

      $state = & $readState $connection
      if (-not $state.IsCompliant) {
        throw "'$($state.Account)' does not have $roleName in '$DatabaseName' after the grant."
      }
      $state.Status = 'Granted'
      Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Important -Message "Gave '$($state.Account)' $roleName in '$DatabaseName'."
      return $state
    }
    catch {
      Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Error -Message "Setting backup access for '$DatabaseName' failed: $($_.Exception.Message)"
      throw
    }
    finally {
      if ($ownsConnection -and $null -ne $connection) { $connection.Dispose() }
    }
  }

  end {
    Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Debug -Message "Leaving $fn"
  }
}
