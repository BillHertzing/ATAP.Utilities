function Invoke-DatabaseProvisioningDeploymentPrincipal {
  <#
  .SYNOPSIS
    Re-grants the BuildMaster database-package deployment principal after a database is provisioned.

  .DESCRIPTION
    A full reset drops and recreates the database (DatabaseProvisioning -Force), which also
    drops every database user. CreateLoginAndUser.sql recreates only the application login
    named in the provisioning connection string, so the BuildMaster service account lost its
    db_owner user in the recreated database and the next database-package deployment failed
    with "Cannot open database ... Login failed for user '<host>\SvcBuildMaster'"
    (ATAPUtilities.Database 0.1.29, BuildMaster execution 23074, 2026-11-28).

    This function runs from DatabaseProvisioning after the provisioning scripts succeed. It:

      1. reads the SQL Server machine name and named-instance name from the provisioning
         connection (SERVERPROPERTY), never from caller text;
      2. resolves the host-local service account (default SvcBuildMaster) and its SID on this
         host, or uses an explicit expected SID;
      3. delegates to Set-SqlDatabasePackageDeploymentPrincipal for exactly this one database
         and this one instance (machine-name, SID and allow-list gates; db_owner only; no
         server role; the existing login is reused when present), then re-audits and
         requires compliance.

    Modes:
      IfAccountExists (default) - grant when the account exists on this host; on a host without
                                  it (no BuildMaster), return Status 'Skipped' with a warning.
      Required                  - throw if the account, instance or grant cannot be completed.
      Skip                      - do nothing and return Status 'Skipped'.

  .PARAMETER SqlConnection
    The open provisioning connection (to master) used to read SERVERPROPERTY values.

  .PARAMETER DatabaseName
    The database that was just provisioned. It is the only database granted.

  .PARAMETER Mode
    IfAccountExists, Required or Skip. See the description.

  .PARAMETER ServiceAccountName
    Host-local account name without the host prefix. Defaults to SvcBuildMaster.

  .PARAMETER ExpectedAccountSid
    Optional frozen SID. When omitted, the SID of <MachineName>\<ServiceAccountName> is resolved
    on this host; SQL Server must resolve the same SID or the grant is refused.

  .PARAMETER Encrypt
    Encrypt option for the grant connection: Optional, Mandatory or Strict.

  .PARAMETER TrustServerCertificate
    Trust the local server certificate on the grant connection.

  .OUTPUTS
    PSCustomObject with Mode, Status (Granted, AlreadyCompliant, Skipped, WhatIf), Reason,
    SqlInstance, ServiceAccount, AccountSid, DatabaseName, DatabaseUser and IsDbOwner.

  .EXAMPLE
    Invoke-DatabaseProvisioningDeploymentPrincipal -SqlConnection $conn -DatabaseName 'ATAPUtilities' `
      -Encrypt Mandatory -TrustServerCertificate -Confirm:$false

  .NOTES
    Claim S0017-DatabaseRebuild-20261128-01. The BuildMaster database runner deliberately
    never grants (it only audits with Assert-DatabasePackageDeploymentPrincipal); the grant
    belongs to the reset that removed the user.

  .LINK
    Set-SqlDatabasePackageDeploymentPrincipal
  .LINK
    DatabaseProvisioning
  #>
  [CmdletBinding(SupportsShouldProcess, ConfirmImpact = 'Medium')]
  [OutputType([pscustomobject])]
  param(
    [Parameter(Mandatory)][object]$SqlConnection,
    [Parameter(Mandatory)][ValidateNotNullOrEmpty()][string]$DatabaseName,
    [ValidateSet('IfAccountExists', 'Required', 'Skip')][string]$Mode = 'IfAccountExists',
    [ValidateNotNullOrEmpty()][string]$ServiceAccountName = 'SvcBuildMaster',
    [AllowEmptyString()][string]$ExpectedAccountSid = '',
    [ValidateSet('Optional', 'Mandatory', 'Strict')][string]$Encrypt = 'Mandatory',
    [switch]$TrustServerCertificate
  )

  begin {
    $fn = 'Invoke-DatabaseProvisioningDeploymentPrincipal'
    $mn = 'ATAP.Utilities.DatabaseManagement.Powershell'
    Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Debug -Message "Entering function $fn"
    foreach ($helper in 'Get-SqlServiceLoginGrantTarget', 'Set-SqlDatabasePackageDeploymentPrincipal') {
      if (-not (Test-Path -LiteralPath "Function:\$helper")) {
        . (Join-Path $PSScriptRoot "$helper.ps1")
      }
    }
  }

  process {
    $result = [ordered]@{
      Mode = $Mode; Status = $null; Reason = $null; SqlInstance = $null; ServiceAccount = $null
      AccountSid = $null; DatabaseName = $DatabaseName; DatabaseUser = $null; IsDbOwner = $false
    }
    function Skip-OrThrow([string]$Reason) {
      if ($Mode -eq 'Required') {
        Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Error -Message $Reason
        throw $Reason
      }
      Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Warning -Message "$Reason The BuildMaster deployment principal was not granted; database-package deployments to this database will fail until Set-SqlDatabasePackageDeploymentPrincipal is run."
      $result.Status = 'Skipped'
      $result.Reason = $Reason
      return [pscustomobject]$result
    }

    if ($Mode -eq 'Skip') {
      $result.Status = 'Skipped'
      $result.Reason = 'DeploymentPrincipalMode is Skip.'
      Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Verbose -Message $result.Reason
      return [pscustomobject]$result
    }

    $machineName = [string](Invoke-DatabaseSqlScalar -SqlConnection $SqlConnection -CommandText "SELECT CAST(SERVERPROPERTY('MachineName') AS nvarchar(128));" -CommandTimeout 30)
    $instanceName = [string](Invoke-DatabaseSqlScalar -SqlConnection $SqlConnection -CommandText "SELECT CAST(SERVERPROPERTY('InstanceName') AS nvarchar(128));" -CommandTimeout 30)
    if ([string]::IsNullOrWhiteSpace($machineName)) { return (Skip-OrThrow 'SQL Server did not report SERVERPROPERTY(''MachineName'').') }
    if ([string]::IsNullOrWhiteSpace($instanceName)) { return (Skip-OrThrow "SQL Server on '$machineName' is a default instance; the deployment principal is granted only on named instances.") }

    $account = "$machineName\$ServiceAccountName"
    $result.SqlInstance = "$machineName\$instanceName"
    $result.ServiceAccount = $account

    $sid = $ExpectedAccountSid
    if ([string]::IsNullOrWhiteSpace($sid)) {
      try {
        $sid = ([System.Security.Principal.NTAccount]::new($machineName, $ServiceAccountName)).Translate([System.Security.Principal.SecurityIdentifier]).Value
      } catch {
        return (Skip-OrThrow "Windows account '$account' was not found on this host.")
      }
    }
    $result.AccountSid = $sid

    $principalParameters = @{
      SqlInstance = $result.SqlInstance; ExpectedHostName = $machineName; ServiceAccount = $account
      ExpectedAccountSid = $sid; AllowedInstanceName = @($instanceName); ApprovedDatabaseName = @($DatabaseName)
      Encrypt = $Encrypt; TrustServerCertificate = $TrustServerCertificate
    }

    if (-not $PSCmdlet.ShouldProcess("$($result.SqlInstance) / $DatabaseName", "Grant db_owner to deployment principal $account")) {
      $result.Status = 'WhatIf'
      return [pscustomobject]$result
    }

    try {
      Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Verbose -Message "Granting the deployment principal '$account' db_owner on '$($result.SqlInstance)/$DatabaseName'."
      $before = @(Set-SqlDatabasePackageDeploymentPrincipal @principalParameters -AuditOnly -ErrorAction Stop | Where-Object DatabaseName -ceq $DatabaseName)
      $alreadyCompliant = $before.Count -eq 1 -and [bool]$before[0].IsCompliant
      if (-not $alreadyCompliant) {
        $null = Set-SqlDatabasePackageDeploymentPrincipal @principalParameters -Ensure Present -Confirm:$false -ErrorAction Stop
      }
      $after = @(Set-SqlDatabasePackageDeploymentPrincipal @principalParameters -AuditOnly -ErrorAction Stop | Where-Object DatabaseName -ceq $DatabaseName)
    } catch {
      $message = "Granting the deployment principal '$account' on '$($result.SqlInstance)/$DatabaseName' failed: $($_.Exception.Message)"
      Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Error -Message $message
      throw $message
    }
    if ($after.Count -ne 1 -or -not $after[0].IsCompliant -or -not $after[0].IsDbOwner) {
      $message = "The deployment principal '$account' on '$($result.SqlInstance)/$DatabaseName' is not compliant after the grant."
      Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Error -Message $message
      throw $message
    }
    $result.Status = if ($alreadyCompliant) { 'AlreadyCompliant' } else { 'Granted' }
    $result.DatabaseUser = [string]$after[0].DatabaseUserName
    $result.IsDbOwner = [bool]$after[0].IsDbOwner
    Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Important -Message "Deployment principal '$account' is db_owner on '$($result.SqlInstance)/$DatabaseName' ($($result.Status))."
    return [pscustomobject]$result
  }

  end {
    Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Debug -Message "Leaving function $fn"
  }
}
