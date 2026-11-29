function DatabaseProvisioning {

  <#
  .SYNOPSIS
  Creates (or recreates) the BuildSets database and associated login/user objects.

  .DESCRIPTION
  Runs one or more SQL scripts (in a defined order) against a target SQL Server instance to provision
  a database. Each script is executed with structured logging and robust error handling.

  Supports two modes of operation:
  1. Connection Parameters: Build connection from individual parameters (DatabaseHost, SqlInstance, etc.)
  2. Existing Connection: Use a pre-existing SQL connection object

  .PARAMETER DatabaseName
  Name of the database to create or update.

  .PARAMETER SqlConnection
  An existing SQL connection object to use. When provided, DatabaseHost, SqlInstance, ConnectionMethod,
  and authentication parameters are ignored. The connection will be tested before use.
  This parameter belongs to the 'SqlConnection' parameter set.

  .PARAMETER Environment
  Name of the environment, which influences the DatabaseHost, SqlInstance and the DatabasePath.
  This parameter belongs to the 'ConnectionParts' parameter set.

  .PARAMETER DatabaseHost
  Computer (host) name of the machine that hosts the database server instance.
  This is usually supplied by an environment variable or from the global settings. but can be overridden here.

  .PARAMETER ConnectionMethod
  How to connect to the SQL instance: 'tcp' (default), 'np' (named pipes), or 'lpc' (shared memory).
  This is usually supplied by an environment variable or from the global settings. but can be overridden here.

  .PARAMETER SqlInstance
  SQL Server instance (local or remote) to target (e.g. '<hostname>\Production').
  This is usually supplied by an environment variable or from the global settings. but can be overridden here.
  If there exists a database with the same name as the database in the DatabaseHost\SqlInstance path, the operation is aborted unless force is true.
  If force is true, the existing database is deleted.

  .PARAMETER DatabasePath
  Path where the database files are to be created.
  This is usually supplied by an environment variable or from the global settings. but can be overridden here.
  If there exists files with the same name as the database in this path, the operation is aborted unless force is true
  If force is true, the existing files are deleted.

  .PARAMETER ProvisioningScriptsPath
  Directory that contains the provisioning SQL scripts and contains the scripts executed by this function.
  This is usually supplied by an environment variable or from the global settings. but can be overridden here.

  .PARAMETER CredentialsKey
  The key used to retrieve the credentials from the vault for a SQL authenticated connection. If not supplied, Windows Integrated Security is used.

  .Parameter GrantDatabaseOwner
  If true, grants the login DBO access to the database
  This is usually supplied by an environment variable or from the global settings. but can be overridden here.

  .PARAMETER GrantBulkAdmin
  If true, grants the login BulkAdmin server role
  This is usually supplied by an environment variable or from the global settings. but can be overridden here.

  .PARAMETER DeploymentPrincipalMode
  After the provisioning scripts succeed, re-grant the BuildMaster database-package deployment
  principal (default <MachineName>\SvcBuildMaster) db_owner on the recreated database through
  Invoke-DatabaseProvisioningDeploymentPrincipal. Dropping and recreating the database removes
  that user, and CreateLoginAndUser.sql recreates only the connection's own login.
  IfAccountExists (default) grants when the account exists on this host and warns otherwise;
  Required fails provisioning if the grant cannot be completed; Skip disables the step.
  Resolved from <DatabaseName>.<Environment>.DeploymentPrincipalMode when not supplied.

  .PARAMETER DeploymentServiceAccountName
  Host-local deployment account name without the host prefix. Defaults to SvcBuildMaster.
  Resolved from <DatabaseName>.<Environment>.DeploymentServiceAccountName when not supplied.

  .PARAMETER DeploymentServiceAccountSid
  Optional frozen SID for the deployment account. When empty, the SID is resolved on this host.
  Resolved from <DatabaseName>.<Environment>.DeploymentServiceAccountSid when not supplied.

  .PARAMETER Force
  If supplied, allow dropping an existing database and removing an existing
  database file folder before provisioning. Without -Force, an existing database
  or database file folder fails fast. The drop, folder removal and folder creation
  each run behind ShouldProcess, so -WhatIf (or a declined -Confirm) changes nothing
  and then runs no provisioning script. Even with -Force, a drive root or a folder
  that holds another database's .mdf/.ndf/.ldf files is never removed.

  .EXAMPLE
  # Using existing connection
  $conn = Resolve-DatabaseSqlConnection -DatabaseHost UTAT01 -DatabaseName master -IntegratedSecurity
  DatabaseProvisioning -DatabaseName PCMSC -SqlConnection $conn -DatabasePath "C:\Data" -ProvisioningScriptsPath "C:\Scripts" -Force

  .EXAMPLE
  # Using connection parameters (legacy mode)
  DatabaseProvisioning -DatabaseName BuildSets -Environment Development

  #>
  [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSAvoidUsingPlainTextForPassword', 'CredentialsKey',
    Justification = 'CredentialsKey is a vault lookup key name, not a credential')]
  [CmdletBinding(SupportsShouldProcess = $true, ConfirmImpact = 'Medium', DefaultParameterSetName = 'ConnectionParts')]
  param(
    # region Database connection parameters
    [Parameter(Mandatory = $true, Position = 0, ValueFromPipelineByPropertyName = $true)]
    [string]$DatabaseName,

    [Parameter(Mandatory = $false, ValueFromPipelineByPropertyName = $true)]
    [string]$Environment,

    [Parameter(Mandatory = $false, ValueFromPipelineByPropertyName = $true, ParameterSetName = 'ConnectionParts')]
    [Alias('HostName')]
    [string]$DatabaseHost,

    [Parameter(Mandatory = $false, ValueFromPipelineByPropertyName = $true, ParameterSetName = 'ConnectionParts')]
    [Alias('InstanceName')]
    [string]$SqlInstance,

    [Parameter(Mandatory = $false, ValueFromPipelineByPropertyName = $true, ParameterSetName = 'ConnectionParts')]
    [string]$ConnectionMethod,

    [Parameter(Mandatory = $false, ValueFromPipelineByPropertyName = $true, ParameterSetName = 'ConnectionParts')]
    [int]$Port,

    [Parameter(Mandatory = $false, ParameterSetName = 'ConnectionParts')]
    [Parameter(Mandatory = $false, ParameterSetName = 'DBConnectionStringSecretName')]
    [switch]$IntegratedSecurity,

    [Parameter(Mandatory = $false, ValueFromPipelineByPropertyName = $true, ParameterSetName = 'ConnectionParts')]
    [string]$CredentialsKey,

    [Parameter(Mandatory = $false, ValueFromPipelineByPropertyName = $true, ParameterSetName = 'ConnectionParts')]
    [string]$ApplicationName,

    [Parameter(Mandatory = $false, ParameterSetName = 'ConnectionParts')]
    [switch]$UseTrustedConnection,

    [Parameter(Mandatory = $true, ValueFromPipeline = $true, ValueFromPipelineByPropertyName = $true, ParameterSetName = 'SqlConnection')]
    [Microsoft.Data.SqlClient.SqlConnection]$SqlConnection,

    [Parameter(Mandatory = $true, ValueFromPipelineByPropertyName = $true, ParameterSetName = 'DBConnectionStringSecretName')]
    [Alias('DBConnectionStringSecret', 'SecretName', 'BitwardenSecretName', 'BitwardenSecret')]
    [string]$DBConnectionStringSecretName,

    [Parameter(Mandatory = $false, ValueFromPipelineByPropertyName = $true)]
    [Alias('DBConnectionStringMasterSecret', 'MasterSecretName', 'DBMasterConnectionStringSecretName')]
    [string]$DBConnectionStringMasterSecretName,

    [Parameter(Mandatory = $false)]
    [hashtable]$Settings,
    # endregion Database connection parameters

    [Parameter(Mandatory = $false, ValueFromPipelineByPropertyName = $true)]
    [string]$DatabasePath,

    [Parameter(Mandatory = $false)]
    [string]$DatabaseLogPath,

    [Parameter(Mandatory = $false)]
    [string]$RepositoryRoot,

    [Parameter(Mandatory = $false, ValueFromPipelineByPropertyName = $true)]
    [string]$ProvisioningScriptsPath,

    [Parameter(Mandatory = $false, ValueFromPipelineByPropertyName = $true)]
    [bool]$GrantDatabaseOwner = $true,

    [Parameter(Mandatory = $false, ValueFromPipelineByPropertyName = $true)]
    [bool]$GrantBulkAdmin = $true,

    [Parameter(Mandatory = $false, ValueFromPipelineByPropertyName = $true)]
    [bool]$ProvisionForFlyway = $true,

    [Parameter(Mandatory = $false)]
    [ValidateSet('IfAccountExists', 'Required', 'Skip')]
    [string]$DeploymentPrincipalMode = 'IfAccountExists',

    [Parameter(Mandatory = $false)]
    [string]$DeploymentServiceAccountName = 'SvcBuildMaster',

    [Parameter(Mandatory = $false)]
    [AllowEmptyString()]
    [string]$DeploymentServiceAccountSid = '',

    [switch]$Force
  )

  begin {
    $fn = 'DatbaseProvisioning'
    $mn = 'ATAP.Utilities.Powershell'
    Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Debug -Message "Entering function $fn (ParameterSet: $($PSCmdlet.ParameterSetName))"

    # Load required helper functions
    try {
      $repositoryRoot = if ([string]::IsNullOrWhiteSpace($RepositoryRoot)) {
        Get-RepositoryRoot
      } else {
        $RepositoryRoot
      }
      if (-not (Get-Command -Name 'Resolve-DatabaseSqlConnection' -CommandType Function -ErrorAction SilentlyContinue)) {
        . (Join-Path $repositoryRoot 'src\ATAP.Utilities.DatabaseManagement.Powershell\public\Resolve-DatabaseSqlConnection.ps1')
      }
      if (-not (Get-Command -Name 'Invoke-DatabaseSqlNonQuery' -CommandType Function -ErrorAction SilentlyContinue)) {
        . (Join-Path $repositoryRoot 'src\ATAP.Utilities.DatabaseManagement.Powershell\private\DatabaseSqlCommand.Helpers.ps1')
      }
      if (-not (Test-Path -LiteralPath 'Function:\Invoke-DatabaseProvisioningDeploymentPrincipal')) {
        . (Join-Path $PSScriptRoot 'Invoke-DatabaseProvisioningDeploymentPrincipal.ps1')
      }
    } catch {
      $errorMessage = "Failed to load required functions. Exception: $($_.Exception.Message)"
      Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Error -Message $errorMessage
      throw
    }

    function ConvertTo-DatabaseProvisioningSqlText {
      param(
        [Parameter(Mandatory = $true)]
        [string]$ScriptText,

        [Parameter(Mandatory = $true)]
        [hashtable]$Variables
      )

      $expandedText = $ScriptText
      foreach ($key in $Variables.Keys) {
        $expandedText = $expandedText.Replace('$(' + $key + ')', [string]$Variables[$key])
      }

      return $expandedText
    }

    function Split-DatabaseProvisioningSqlBatch {
      param(
        [Parameter(Mandatory = $true)]
        [string]$ScriptText
      )

      [regex]::Split($ScriptText, '(?im)^\s*GO\s*(?:--.*)?$') |
        Where-Object { -not [string]::IsNullOrWhiteSpace($_) }
    }

    function Format-DatabaseProvisioningSqlIdentifier {
      param(
        [Parameter(Mandatory = $true)]
        [string]$Identifier
      )

      '[' + ($Identifier -replace ']', ']]') + ']'
    }

    function Invoke-DatabaseProvisioningSqlFile {
      param(
        [Parameter(Mandatory = $true)]
        [object]$Connection,

        [Parameter(Mandatory = $true)]
        [string]$Path,

        [Parameter(Mandatory = $true)]
        [string]$TargetDatabase,

        [Parameter(Mandatory = $true)]
        [hashtable]$Variables
      )

      $scriptText = Get-Content -LiteralPath $Path -Raw
      $expandedText = ConvertTo-DatabaseProvisioningSqlText -ScriptText $scriptText -Variables $Variables
      $databasePrefix = if ([string]::IsNullOrWhiteSpace($TargetDatabase) -or $TargetDatabase -eq 'master') {
        ''
      }
      else {
        'USE ' + (Format-DatabaseProvisioningSqlIdentifier -Identifier $TargetDatabase) + ';' + [Environment]::NewLine
      }

      foreach ($batch in (Split-DatabaseProvisioningSqlBatch -ScriptText $expandedText)) {
        [void](Invoke-DatabaseSqlNonQuery `
            -SqlConnection $Connection `
            -CommandText ($databasePrefix + $batch) `
            -CommandTimeout 0)
      }
    }

    # Validate the parameters that do not depend on the database connection first, so that we can fail fast if there are issues with them

    $databasesCollection = if ($Settings) {
      $Settings
    }
    elseif ($global:settings -and $global:configRootKeys -and $global:configRootKeys['DatabasesCollectionConfigRootKey']) {
      $global:settings[$global:configRootKeys['DatabasesCollectionConfigRootKey']]
    }
    elseif ($global:settings -is [System.Collections.IDictionary] -and $global:settings.Contains('DatabasesCollection')) {
      $global:settings['DatabasesCollection']
    }
    elseif ($global:settings -and $global:settings.PSObject.Properties['DatabasesCollection']) {
      $global:settings.DatabasesCollection
    }
    else {
      $null
    }

    $Environment = Get-PVal -ParameterName 'Environment' -originalPSBoundParameters $PSBoundParameters -DefaultValue $Environment -ValidValues @('Production', 'QA', 'Integration', 'Development', 'Experimental') -AllowMissing
    $DBConnectionStringSecretName = Get-PVal -ParameterName 'DBConnectionStringSecretName' -originalPSBoundParameters $PSBoundParameters -dottedPath "$databaseName.$Environment.DBConnectionStringSecretName" -Settings $databasesCollection -DefaultValue $DBConnectionStringSecretName -AllowMissing
    $DBConnectionStringMasterSecretName = Get-PVal -ParameterName 'DBConnectionStringMasterSecretName' -originalPSBoundParameters $PSBoundParameters -dottedPath "$databaseName.$Environment.DBConnectionStringMasterSecretName" -Settings $databasesCollection -DefaultValue $DBConnectionStringMasterSecretName -AllowMissing
    if ([string]::IsNullOrWhiteSpace($DBConnectionStringMasterSecretName)) {
      $DBConnectionStringMasterSecretName = $DBConnectionStringSecretName
    }
    $ProvisioningScriptsPath = Get-PVal -ParameterName 'ProvisioningScriptsPath' -originalPSBoundParameters $PSBoundParameters -dottedPath "$databaseName.$Environment.ProvisioningScriptsPath" -Settings $databasesCollection -DefaultValue $ProvisioningScriptsPath -AllowMissing
    $DatabasePath = Get-PVal -ParameterName 'DatabasePath' -originalPSBoundParameters $PSBoundParameters -dottedPath "$databaseName.$Environment.DatabasePath" -Settings $databasesCollection -DefaultValue $DatabasePath -AllowMissing
    $DatabaseLogPath = Get-PVal -ParameterName 'DatabaseLogPath' -originalPSBoundParameters $PSBoundParameters -dottedPath "$databaseName.$Environment.DatabaseLogPath" -Settings $databasesCollection -DefaultValue $DatabaseLogPath -AllowMissing

    if ([string]::IsNullOrWhiteSpace($ProvisioningScriptsPath)) {
      $ProvisioningScriptsPath = Join-Path $repositoryRoot 'src\ATAP.Utilities.DatabaseManagement\SharedSQL'
      Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Verbose -Message "ProvisioningScriptsPath was empty; defaulting to '$ProvisioningScriptsPath'"
    }

    if (-not [string]::IsNullOrWhiteSpace($DatabasePath)) {
      $DatabasePath = [System.IO.Path]::GetFullPath($DatabasePath)
    } else {
      $databaseRootPath = 'C:\LocalDBs'
      $DatabasePath = [System.IO.Path]::GetFullPath((Join-Path $databaseRootPath $DatabaseName))
      Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Verbose -Message "DatabasePath was empty; defaulting to '$DatabasePath'"
    }
    if ([string]::IsNullOrWhiteSpace($DatabaseLogPath)) { $DatabaseLogPath = $DatabasePath }
    $DatabaseLogPath = [System.IO.Path]::GetFullPath($DatabaseLogPath)

    $requiredProvisioningScripts = @(
      'DropAndCreateDatabase.sql',
      'CreateLoginAndUser.sql',
      'AddFlywaySchemaHistoryTable.sql'
    )
    $missingScripts = @($requiredProvisioningScripts | Where-Object {
        -not (Test-Path (Join-Path $ProvisioningScriptsPath $_))
      })
    if ($missingScripts.Count -gt 0) {
      $fallbackProvisioningScriptsPath = Join-Path $repositoryRoot 'src\ATAP.Utilities.DatabaseManagement\SharedSQL'
      if ($fallbackProvisioningScriptsPath -ne $ProvisioningScriptsPath) {
        Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Warning -Message "ProvisioningScriptsPath '$ProvisioningScriptsPath' is missing required scripts ($($missingScripts -join ', ')). Falling back to '$fallbackProvisioningScriptsPath'."
        $ProvisioningScriptsPath = $fallbackProvisioningScriptsPath
      }
    }
    # Check and populate optional parameter
    $GrantDatabaseOwner = Get-PVal -ParameterName 'GrantDatabaseOwner' -originalPSBoundParameters $PSBoundParameters -dottedPath "$databaseName.$Environment.GrantDatabaseOwner" -Settings $databasesCollection -DefaultValue $GrantDatabaseOwner -AsType ([bool]) -AllowMissing
    $GrantBulkAdmin = Get-PVal -ParameterName 'GrantBulkAdmin' -originalPSBoundParameters $PSBoundParameters -dottedPath "$databaseName.$Environment.GrantBulkAdmin" -Settings $databasesCollection -DefaultValue $GrantBulkAdmin -AsType ([bool]) -AllowMissing
    $ProvisionForFlyway = Get-PVal -ParameterName 'ProvisionForFlyway' -originalPSBoundParameters $PSBoundParameters -dottedPath "$databaseName.$Environment.ProvisionForFlyway" -Settings $databasesCollection -DefaultValue $ProvisionForFlyway -AsType ([bool]) -AllowMissing
    $DeploymentPrincipalMode = [string](Get-PVal -ParameterName 'DeploymentPrincipalMode' -originalPSBoundParameters $PSBoundParameters -dottedPath "$databaseName.$Environment.DeploymentPrincipalMode" -Settings $databasesCollection -DefaultValue $DeploymentPrincipalMode -AsType ([string]) -AllowMissing)
    if ($DeploymentPrincipalMode -notin @('IfAccountExists', 'Required', 'Skip')) {
      throw "DeploymentPrincipalMode '$DeploymentPrincipalMode' is not one of IfAccountExists, Required or Skip."
    }
    $DeploymentServiceAccountName = [string](Get-PVal -ParameterName 'DeploymentServiceAccountName' -originalPSBoundParameters $PSBoundParameters -dottedPath "$databaseName.$Environment.DeploymentServiceAccountName" -Settings $databasesCollection -DefaultValue $DeploymentServiceAccountName -AsType ([string]) -AllowMissing)
    if ([string]::IsNullOrWhiteSpace($DeploymentServiceAccountName)) { $DeploymentServiceAccountName = 'SvcBuildMaster' }
    $DeploymentServiceAccountSid = [string](Get-PVal -ParameterName 'DeploymentServiceAccountSid' -originalPSBoundParameters $PSBoundParameters -dottedPath "$databaseName.$Environment.DeploymentServiceAccountSid" -Settings $databasesCollection -DefaultValue $DeploymentServiceAccountSid -AsType ([string]) -AllowMissing)


    $errors = [System.Collections.Generic.List[string]]::new()
    $scriptsRun = [System.Collections.Generic.List[string]]::new()
    $resolverBoundParameters = @{}
    foreach ($key in $PSBoundParameters.Keys) {
      $resolverBoundParameters[$key] = $PSBoundParameters[$key]
    }
    $resolverBoundParameters['DatabaseName'] = 'master'

    $resolution = Resolve-DatabaseSqlConnection `
      -OriginalPSBoundParameters $resolverBoundParameters `
      -SqlConnection $SqlConnection `
      -DBConnectionStringSecretName $DBConnectionStringSecretName `
      -DBConnectionStringMasterSecretName $DBConnectionStringMasterSecretName `
      -DatabaseHost $DatabaseHost `
      -InstanceName $SqlInstance `
      -DatabaseName 'master' `
      -ConnectionMethod $ConnectionMethod `
      -CredentialsKey $CredentialsKey `
      -ApplicationName $ApplicationName `
      -UseTrustedConnection:$UseTrustedConnection `
      -IntegratedSecurity:$IntegratedSecurity `
      -Settings $databasesCollection `
      -DatabaseHostDottedPath "$databaseName.$Environment.DatabaseHost" `
      -DBConnectionStringSecretNameDottedPath "$databaseName.$Environment.DBConnectionStringSecretName" `
      -DBConnectionStringMasterSecretNameDottedPath "$databaseName.$Environment.DBConnectionStringMasterSecretName" `
      -InstanceNameDottedPath "$databaseName.$Environment.SqlInstance" `
      -ConnectionMethodDottedPath "$databaseName.$Environment.ConnectionMethod" `
      -CredentialsKeyDottedPath "$databaseName.$Environment.CredentialsKey" `
      -ApplicationNameDottedPath "$databaseName.$Environment.ApplicationName"

    $openSQLConnection = $resolution.Connection
    $isCallerOwnedConnection = [bool]$resolution.IsCallerOwned

    $connectionStringBuilder = [Microsoft.Data.SqlClient.SqlConnectionStringBuilder]::new($openSQLConnection.ConnectionString)
    $serverForConnect = $openSQLConnection.DataSource
    $useIntegratedSecurity = [bool]($connectionStringBuilder.IntegratedSecurity -or $IntegratedSecurity -or $UseTrustedConnection)
    $usingExistingConnection = $PSCmdlet.ParameterSetName -eq 'SqlConnection'
    Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Verbose -Message "Using resolved SQL connection for server: $serverForConnect"

    # Initialize results tracking
    $result = [ordered]@{
      DatabaseName            = $DatabaseName
      Environment             = $Environment
      DatabasePath            = $DatabasePath
      DatabaseLogPath         = $DatabaseLogPath
      SqlInstance             = $serverForConnect
      CredentialsKey          = $CredentialsKey
      GrantDatabaseOwner      = $GrantDatabaseOwner
      DeploymentPrincipal     = $null
      UsingExistingConnection = $usingExistingConnection
      UseIntegratedSecurity   = $useIntegratedSecurity
      ScriptsPlanned          = @()
      ScriptsExecuted         = @()
      Success                 = $false
      Errors                  = @()
      Force                   = [bool]$Force
      TimestampUTC            = (Get-Date).ToUniversalTime()
    }

    # Ordered list of scripts with metadata
    $plannedScripts = @(
      @{
        Name      = 'DropAndCreateDatabase.sql'
        RunDb     = 'master'              # run against master (creates DB)
        NeedsVars = $false
      },
      @{
        Name      = 'CreateLoginAndUser.sql'
        RunDb     = $DatabaseName         # run inside target DB
        NeedsVars = $true                 # pass sqlcmd variables
      },
      @{
        Name      = 'AddFlywaySchemaHistoryTable.sql'
        RunDb     = $DatabaseName         # run inside target DB if ProvisionForFlyway is $true
        NeedsVars = $false                # pass sqlcmd variables
      }

    )

    if ([string]::IsNullOrWhiteSpace($ProvisioningScriptsPath)) {
      $msg = 'ProvisioningScriptsPath is empty after normalization; cannot locate SQL provisioning scripts.'
      Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Error -Message $msg
      throw $msg
    }

    foreach ($entry in $plannedScripts) {
      $full = Join-Path -Path $ProvisioningScriptsPath -ChildPath $entry.Name
      if (-not (Test-Path $full)) {
        $msg = "Planned script not found: $full"
        Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Error -Message $msg
        $errors.Add($msg) | Out-Null
      } else {
        $entry.FullPath = $full
        $result.ScriptsPlanned += $full
      }
    }

    if ($errors.Count -gt 0) {
      Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Error -Message 'Aborting before execution due to missing scripts.'
      throw 'Provisioning aborted; missing scripts.'
    }

    # Test the connection to the SQL instance and check if the database already exists
    $dbExists = $false
    try {
      Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Debug -Message ("Checking for existing database '{0}' on instance '{1}'" -f $DatabaseName, $serverForConnect)

      $safeDbName = $DatabaseName -replace "'", "''"
      $existsQuery = @"
IF DB_ID(N'$safeDbName') IS NULL
  SELECT CAST(0 AS int) AS ExistsFlag;
ELSE
  SELECT CAST(1 AS int) AS ExistsFlag;
"@

      $dbExists = [bool](Invoke-DatabaseSqlScalar `
          -SqlConnection $openSQLConnection `
          -CommandText $existsQuery `
          -CommandTimeout 30)

      if ($dbExists) {
        if (-not $Force) {
          $errorMessage = "Database '$DatabaseName' already exists on '$serverForConnect'. Use -Force to drop and recreate."
          Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Error -Message $errorMessage -Tag 'Validation', 'Error'
          throw $errorMessage
        } else {
          Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Warning -Message "Database '$DatabaseName' already exists on '$serverForConnect'. It will be dropped and recreated because -Force is set." -Tag 'Validation', 'Warning'
        }
      } else {
        Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Debug -Message "Database '$DatabaseName' does not exist on '$serverForConnect'. Proceeding with creation." -Tag 'Validation', 'Info'
      }
    } catch {
      $errorMessage = "Failed checking database existence on '$serverForConnect': $($_.Exception.Message)"
      Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Error -Message $errorMessage -Tag 'Validation', 'Error'
      $errors.Add($errorMessage) | Out-Null
      throw
    }

    # Validate the database and log folders read-only here. Every destructive step (DROP, folder
    # removal, folder creation, leftover-file removal) runs in PROCESS behind ShouldProcess, so
    # -WhatIf and a declined -Confirm change nothing. Before 0.1.29 these ran in BEGIN outside
    # ShouldProcess: -WhatIf -Force still dropped the database and deleted both folders.
    $folderPlan = [System.Collections.Generic.List[hashtable]]::new()
    $ownFileNames = @("$DatabaseName.mdf", "${DatabaseName}_log.ldf")
    $foldersToCheck = @($DatabasePath)
    if ($DatabaseLogPath -ine $DatabasePath) { $foldersToCheck += $DatabaseLogPath }
    foreach ($folder in $foldersToCheck) {
      $label = if ($folder -ieq $DatabasePath) { 'Database folder' } else { 'Database log folder' }
      if (Test-Path -LiteralPath $folder -PathType Leaf) {
        $errorMessage = "$label path '$folder' exists as a file, not a folder."
        Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Error -Message $errorMessage -Tag 'Validation', 'Error'
        $errors.Add($errorMessage) | Out-Null
        throw $errorMessage
      }
      $exists = Test-Path -LiteralPath $folder -PathType Container
      if ($exists) {
        if (-not $Force) {
          $errorMessage = "$label '$folder' already exists. Use -Force to remove it before provisioning."
          Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Error -Message $errorMessage -Tag 'Validation', 'Error'
          $errors.Add($errorMessage) | Out-Null
          throw $errorMessage
        }
        # -Force removes the folder recursively, so it must be this database's own folder.
        if ([string]::IsNullOrEmpty([System.IO.Path]::GetDirectoryName($folder.TrimEnd('\', '/')))) {
          $errorMessage = "$label '$folder' is a drive root; refusing to remove it even with -Force."
          Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Error -Message $errorMessage -Tag 'Validation', 'Error'
          $errors.Add($errorMessage) | Out-Null
          throw $errorMessage
        }
        $foreignDatabaseFiles = @(Get-ChildItem -LiteralPath $folder -Recurse -File -Force -ErrorAction Stop |
            Where-Object { $_.Extension -in @('.mdf', '.ndf', '.ldf') -and $_.Name -notin $ownFileNames })
        if ($foreignDatabaseFiles.Count -gt 0) {
          $errorMessage = "$label '$folder' holds other database files ($((@($foreignDatabaseFiles | Select-Object -First 3 | ForEach-Object Name)) -join ', ')); refusing to remove it even with -Force. Use a per-database folder."
          Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Error -Message $errorMessage -Tag 'Validation', 'Error'
          $errors.Add($errorMessage) | Out-Null
          throw $errorMessage
        }
      }
      $folderPlan.Add(@{ Path = $folder; Label = $label; Exists = $exists })
    }

    # Stash script metadata for PROCESS block
    $PlannedScriptsMetadata = $plannedScripts
    $dbExists = $dbExists
    $ServerForConnect = $serverForConnect
    $ResolvedConnectionStringBuilder = $connectionStringBuilder
    $preparationDone = $false
    $preparationDeclined = $false
    $result['PreparationSkipped'] = $false
  }

  process {

    # Destructive preparation, once, each step behind ShouldProcess. If any step is skipped
    # (-WhatIf or a declined -Confirm), no provisioning script runs: DropAndCreateDatabase.sql
    # would otherwise drop the database and need the folders this step owns.
    if (-not $preparationDone) {
      $preparationDone = $true
      if ($dbExists) {
        if ($PSCmdlet.ShouldProcess("$ServerForConnect / $DatabaseName", 'Drop existing database (-Force)')) {
          try {
            Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Warning -Message ("Dropping existing database '{0}' on instance '{1}'" -f $DatabaseName, $ServerForConnect) -Tag 'Validation', 'Warning'
            $safeDbName = $DatabaseName -replace "'", "''"
            $quotedDbName = Format-DatabaseProvisioningSqlIdentifier -Identifier $DatabaseName
            $dropQuery = @"
IF DB_ID(N'$safeDbName') IS NOT NULL
BEGIN
  ALTER DATABASE $quotedDbName SET SINGLE_USER WITH ROLLBACK IMMEDIATE;
  DROP DATABASE $quotedDbName;
END
"@
            [void](Invoke-DatabaseSqlNonQuery -SqlConnection $openSQLConnection -CommandText $dropQuery -CommandTimeout 0)
            Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Warning -Message "Successfully dropped existing database '$DatabaseName' on '$ServerForConnect'." -Tag 'Validation', 'Warning'
          } catch {
            $errorMessage = "Failed dropping existing database '$DatabaseName' on '$ServerForConnect': $($_.Exception.Message)"
            Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Error -Message $errorMessage -Tag 'Validation', 'Error'
            $errors.Add($errorMessage) | Out-Null
            throw
          }
        } else {
          $preparationDeclined = $true
        }
      }
      foreach ($folder in $folderPlan) {
        if ($preparationDeclined) { break }
        try {
          if ($folder.Exists) {
            if ($PSCmdlet.ShouldProcess($folder.Path, "Remove existing $($folder.Label.ToLowerInvariant()) recursively (-Force)")) {
              Remove-Item -LiteralPath $folder.Path -Recurse -Force -ErrorAction Stop
              Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Warning -Message "Deleted existing $($folder.Label.ToLowerInvariant()) '$($folder.Path)' because -Force is set." -Tag 'Validation', 'Warning'
            } else {
              $preparationDeclined = $true
              break
            }
          }
          if ($PSCmdlet.ShouldProcess($folder.Path, "Create $($folder.Label.ToLowerInvariant())")) {
            New-Item -ItemType Directory -Path $folder.Path -Force -ErrorAction Stop | Out-Null
            Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Verbose -Message "Created $($folder.Label.ToLowerInvariant()) '$($folder.Path)'."
          } else {
            $preparationDeclined = $true
          }
        } catch {
          $errorMessage = "Failed preparing $($folder.Label.ToLowerInvariant()) '$($folder.Path)': $($_.Exception.Message)"
          Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Error -Message $errorMessage -Tag 'Validation', 'Error'
          $errors.Add($errorMessage) | Out-Null
          throw
        }
      }
      if ($preparationDeclined) {
        $result['PreparationSkipped'] = $true
        Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Important -Message 'Preparation was skipped by ShouldProcess; no provisioning script will run.'
      }
    }
    if ($preparationDeclined) { return }

    foreach ($meta in $PlannedScriptsMetadata) {
      $scriptPath = $meta.FullPath
      $scriptLabel = $meta.Name
      $targetDb = $meta.RunDb

      if ($PSCmdlet.ShouldProcess("$($ServerForConnect) / $targetDb", "Execute $scriptLabel")) {
        try {
          Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Verbose -Message "Starting script $scriptLabel"

          try {
            # These variable names must match those used in the SQL script:
            # $(loginPassword), $(DatabaseName), $(DatabasePath), $(LoginName)

            # Determine LoginName and loginPassword from the validated connection string.
            $loginName = ''
            $loginPassword = ''
            if (-not $ResolvedConnectionStringBuilder.IntegratedSecurity) {
              $loginName = $ResolvedConnectionStringBuilder.UserID
              $loginPassword = $ResolvedConnectionStringBuilder.Password
            }

            $sqlVariables = @{
              DatabaseName       = $DatabaseName
              DatabasePath       = $DatabasePath
              DatabaseLogPath    = $DatabaseLogPath
              LoginName          = $loginName
              loginPassword      = $loginPassword
              DBExists           = [int]$dbExists
              GrantDatabaseOwner = [int][bool]$GrantDatabaseOwner
              GrantBulkAdmin     = [int][bool]$GrantBulkAdmin
            }

            Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Debug -Message "Executing provisioning SQL $scriptLabel (DB=$targetDb)"
            Invoke-DatabaseProvisioningSqlFile `
              -Connection $openSQLConnection `
              -Path $scriptPath `
              -TargetDatabase $targetDb `
              -Variables $sqlVariables
            Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Debug -Message "Successfully executed provisioning SQL $scriptLabel"
            $scriptsRun.Add($scriptPath) | Out-Null
          } catch {
            $errorMessage = "Failure executing $scriptLabel. Exception: $($_.Exception.Message)"
            Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Error -Message $errorMessage
            if ($_.Exception.StackTrace) {
              Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Debug -Message "StackTrace: $($_.Exception.StackTrace)"
            }
            $errors.Add($errorMessage) | Out-Null
            throw
          } finally {
            Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Debug -Message "Finished attempt for $scriptLabel"
          }
        } catch {
          continue
        }
      } else {
        Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Important -Message "Skipped script $scriptLabel due to ShouldProcess decision"
      }
    }
  }

  end {
    # Re-grant the BuildMaster deployment principal on the recreated database. Recreating the
    # database removed its database user, and CreateLoginAndUser.sql grants only the
    # connection's own login. Runs only after every provisioning script succeeded.
    if ($errors.Count -eq 0 -and $scriptsRun.Count -eq $PlannedScriptsMetadata.Count) {
      try {
        $encryptText = [string]$ResolvedConnectionStringBuilder.Encrypt
        $principalEncrypt = if ($encryptText -ieq 'Strict') { 'Strict' } elseif ($encryptText -in @('True', 'Mandatory')) { 'Mandatory' } else { 'Optional' }
        $principalParameters = @{
          SqlConnection          = $openSQLConnection
          DatabaseName           = $DatabaseName
          Mode                   = $DeploymentPrincipalMode
          ServiceAccountName     = $DeploymentServiceAccountName
          ExpectedAccountSid     = $DeploymentServiceAccountSid
          Encrypt                = $principalEncrypt
          TrustServerCertificate = [bool]$ResolvedConnectionStringBuilder.TrustServerCertificate
          WhatIf                 = [bool]$WhatIfPreference
          Confirm                = $false
        }
        $result.DeploymentPrincipal = Invoke-DatabaseProvisioningDeploymentPrincipal @principalParameters
      } catch {
        $errorMessage = "Failure granting the deployment principal. Exception: $($_.Exception.Message)"
        Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Error -Message $errorMessage
        $errors.Add($errorMessage) | Out-Null
      }
    }

    $result.ScriptsExecuted = $scriptsRun.ToArray()
    $result.Errors = $errors.ToArray()
    $result.Success = ($errors.Count -eq 0)
    Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Important -Message ('Provisioning {0}' -f ($(if ($result.Success) { 'succeeded' } else { 'failed' })))
    if ($errors.Count -gt 0) {
      Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Error -Message ("Errors:`n {0}" -f ($errors -join [Environment]::NewLine))
    }
    if (-not $isCallerOwnedConnection -and $null -ne $openSQLConnection) {
      try { $openSQLConnection.Close() } catch { $null = $_ }
      try { $openSQLConnection.Dispose() } catch { $null = $_ }
      $openSQLConnection = $null
    }
    Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Debug -Message 'Leaving script DatabaseProvisioning'
    [PSCustomObject]$result
  }
}
