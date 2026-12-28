#Requires -Version 7.0
function Invoke-FlywayRehearsal {
  <#
.SYNOPSIS
    Runs a Flyway migration rehearsal against an ephemeral database.

.DESCRIPTION
    Creates a per-run rehearsal database, invokes Invoke-Flyway against it, and
    drops the database in a finally block. The default database name is
    <App>-rehearsal-<BuildId>; callers can override it with -RehearsalDb for
    ad-hoc local runs.

.PARAMETER Application
    Application name used for the default rehearsal DB name. Required only when
    -RehearsalDb is omitted.

.PARAMETER BuildId
    Build or pipeline-run identifier used for the default rehearsal DB name.

.PARAMETER RehearsalDb
    Optional explicit database name override.

.PARAMETER SourceDatabaseName
    Optional existing database to clone into the rehearsal database by using a
    same-instance copy-only backup/restore. Use this for mature migration sets
    whose historical scripts contain fixed database context or whose pending
    migrations require existing data. When omitted, an empty rehearsal database
    is created.

.PARAMETER ExpectedSourceDatabaseName
    Optional exact source binding. Omission preserves generic rehearsal behavior.
    When bound, require the exact source and bind Flyway to the captured clone name.
    This parameter grants no execution or copy/drop authority.

.PARAMETER SqlInstance
    SQL Server named instance. Defaults to EXPWHERTZING for the ATAP
    Experimental rehearsal environment.

.PARAMETER DatabaseHost
    SQL Server host used with named-instance values such as EXPWHERTZING.

.PARAMETER BundlePath
    Optional Release Bundle path recorded in the result/log for traceability.

.PARAMETER BackupPath
    Optional previous-production backup path recorded in the result/log for
    traceability. Restoring the backup remains environment-specific; this cmdlet
    owns the ephemeral rehearsal DB lifecycle around the Flyway run.

.PARAMETER LogPath
    Optional path where the rehearsal result summary is written as JSON. When it names an existing
    directory, the summary is written inside it as FlywayRehearsal-<RehearsalDb>.json.

.PARAMETER AllowCodeOutsideContractWorktree
    Contract mode only. When FixtureContractPath is inside a git worktree, the rehearsal code must be
    loaded from that same worktree; otherwise the rehearsal is refused before any clone. This switch
    allows a deliberate run of code from elsewhere, such as an installed module.

.PARAMETER StagingRoot
    Optional shared directory SQL Server can read and write, used for the clone's backup/restore.
    Resolution: -StagingRoot, then ATAP_DATABASE_PACKAGE_STAGING_ROOT (set by BuildMaster), then the
    provisioned default C:\ProgramData\ATAP\DatabasePackageStaging when it exists.

.PARAMETER FixtureContractPath
    Absolute path to the rehearsal boundary contract (Database/Verify/RehearsalBoundaries.json,
    schemaVersion 2). This is the only fixture mode. The package migrations folder must match the
    contract exactly, names and Flyway checksums; its head migration is the Flyway target.
    On one dedicated, nonpooled, MARS-disabled verifier session the rehearsal first reads the
    clone's flyway_schema_history (an absent table counts as empty) and refuses, before any
    Flyway call, a clone holding a refused-lineage fingerprint (pre-V6: a full database reset is
    the fix) or any history that is not the exact successful contract prefix (version,
    description, type SQL, script, checksum). The history length must be an admitted baseline
    ('empty' or a boundary). It then walks every contract boundary up to the target: Baseline
    (validate/migrate/validate, then the pinned After verifier; a clone already at the boundary
    gets validate only, then the After verifier), Plain (validate/migrate/validate) and
    BeforeAfter (Before<tag> verifier, validate/migrate/validate, After<tag> verifier). Exact
    successful history is re-proved after every boundary. Requires ExpectedSourceDatabaseName
    and PackageName equal to the contract's sourceDatabaseName and packageId.
#>
  [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSAvoidUsingPlainTextForPassword', 'CredentialsKey',
    Justification = 'CredentialsKey is a vault lookup key name, not a credential')]
  [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSAvoidDefaultValueSwitchParameter', '',
    Justification = 'IntegratedSecurity defaults to $true for a secure-by-default posture')]
  [CmdletBinding(SupportsShouldProcess = $true, DefaultParameterSetName = 'ConnectionParts')]
  [OutputType([PSCustomObject])]
  param(
    [Parameter(
      Mandatory = $true,
      ValueFromPipeline = $true,
      ValueFromPipelineByPropertyName = $true,
      ParameterSetName = 'SqlConnection')]
    [object]$SqlConnection,

    [Parameter(
      Mandatory = $true,
      ValueFromPipelineByPropertyName = $true,
      ParameterSetName = 'DBConnectionStringSecretName')]
    [Alias('DBConnectionStringSecret', 'SecretName', 'BitwardenSecretName', 'BitwardenSecret')]
    [string]$DBConnectionStringSecretName,

    [Parameter(Mandatory = $false)]
    [string]$Application,

    [Parameter(Mandatory = $false)]
    [ValidateNotNullOrEmpty()]
    [string]$BuildId = $(
      if ($env:BUILDMASTER_BUILD_NUMBER) { $env:BUILDMASTER_BUILD_NUMBER }
      elseif ($env:BUILD_BUILDID) { $env:BUILD_BUILDID }
      else { [DateTime]::UtcNow.ToString('yyyyMMddHHmmss') }
    ),

    [Parameter(Mandatory = $false)]
    [ValidateNotNullOrEmpty()]
    [string]$RehearsalDb,

    [Parameter(Mandatory = $false)]
    [string]$SourceDatabaseName,

    [Parameter(Mandatory = $false)]
    [ValidateNotNullOrEmpty()]
    [ValidatePattern('\A[A-Za-z0-9_-]{1,64}\z')]
    [string]$ExpectedSourceDatabaseName,

    [Parameter(Mandatory = $false, ValueFromPipelineByPropertyName = $true, ParameterSetName = 'ConnectionParts')]
    [string]$SqlInstance = 'EXPWHERTZING',

    [Parameter(Mandatory = $false, ValueFromPipelineByPropertyName = $true, ParameterSetName = 'ConnectionParts')]
    [Alias('HostName', 'ServerInstance')]
    [string]$DatabaseHost = 'localhost',

    [Parameter(Mandatory = $false, ValueFromPipelineByPropertyName = $true, ParameterSetName = 'ConnectionParts')]
    [string]$DatabaseName = 'master',

    [Parameter(Mandatory = $false, ValueFromPipelineByPropertyName = $true, ParameterSetName = 'ConnectionParts')]
    [string]$ConnectionMethod,

    [Parameter(Mandatory = $false, ValueFromPipelineByPropertyName = $true, ParameterSetName = 'ConnectionParts')]
    [string]$CredentialsKey,

    [Parameter(Mandatory = $false, ValueFromPipelineByPropertyName = $true, ParameterSetName = 'ConnectionParts')]
    [string]$ApplicationName,

    [Parameter(Mandatory = $false, ValueFromPipelineByPropertyName = $true, ParameterSetName = 'ConnectionParts')]
    [switch]$UseTrustedConnection,

    [Parameter(Mandatory = $false)]
    [string]$BundlePath,

    [Parameter(Mandatory = $false)]
    [string]$BackupPath,

    [Parameter(Mandatory = $false)]
    [string]$LogPath,

    [Parameter(Mandatory = $false)]
    [string]$StagingRoot,

    [Parameter(Mandatory = $false)]
    [string]$FlywayExecutablePath,

    [Parameter(Mandatory = $false)]
    [string]$FlywayBasePath,

    [Parameter(Mandatory = $false)]
    [string]$FlywaySqlMigrationsPath,

    [Parameter(Mandatory = $false)]
    [string]$FlywaySharedSqlMigrationsPath,

    [Parameter(Mandatory = $false)]
    [string]$FlywayDataPath,

    [Parameter(Mandatory = $false)]
    [string]$FlywayTomlPath,

    [Parameter(Mandatory = $false)]
    [string[]]$FlywayAdditionalArgs,

    [Parameter(Mandatory = $false)]
    [string[]]$Files,

    [Parameter(Mandatory = $false)]
    [object]$PackageName,

    [Parameter(Mandatory = $false)]
    [object]$PackageVersion,

    [string]$FixtureContractPath,

    [switch]$AllowCodeOutsideContractWorktree,

    [Parameter(Mandatory = $false, ValueFromPipelineByPropertyName = $true, ParameterSetName = 'ConnectionParts')]
    [switch]$IntegratedSecurity = $true,

    [Parameter(Mandatory = $false)]
    [hashtable]$Settings
  )

  begin {
    $fn = 'Invoke-FlywayRehearsal'
    $mn = 'ATAP.Utilities.DatabaseManagement.Powershell'
    Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Debug -Message "Entering $fn" -Tag 'Trace'
    # Sibling binding. From source (no module) a dependency must be the sibling source file, dot-sourced
    # when absent or module-backed. Inside a built module (which ships no public/private .ps1 files)
    # it must come from this same module build: name and version equal. Either way a different,
    # older installed copy is refused, which is the guarantee contract mode depends on.
    $ownModule = $MyInvocation.MyCommand.Module
    function Test-RehearsalSiblingCommand {
      param($Command)
      if ($null -eq $Command) { return $false }
      if ($null -eq $ownModule) { return [string]::IsNullOrEmpty($Command.ModuleName) }
      # Name and version can coincide between a source-module import and the installed copy; the
      # module folder cannot.
      return ($null -ne $Command.Module -and $Command.Module.Name -ceq $ownModule.Name -and
        $Command.Module.Version -eq $ownModule.Version -and $Command.Module.ModuleBase -ieq $ownModule.ModuleBase)
    }
    # Returns $true when the caller must dot-source $File (dot-sourcing must happen in the caller's scope).
    function Test-RehearsalSiblingSourceNeeded {
      param([string[]]$Name, [string]$File)
      $missing = @($Name | Where-Object { -not (Test-RehearsalSiblingCommand (Get-Command $_ -CommandType Function -ErrorAction SilentlyContinue)) })
      if ($missing.Count -eq 0) { return $false }
      if ($null -ne $ownModule) {
        throw "Rehearsal requires '$($missing -join "', '")' from this module build ($($ownModule.Name) $($ownModule.Version)); refusing a different copy."
      }
      if (-not (Test-Path -LiteralPath $File -PathType Leaf)) {
        throw "Rehearsal requires the sibling source '$File' for '$($missing -join "', '")'."
      }
      return $true
    }
    # The V6 contract is the only fixture mode; the pre-V6 explicit Login/Decrypt/Organization
    # verifier modes were retired with the V6 rebaseline (Sprint 0017).
    $contractRequested = $PSBoundParameters.ContainsKey('FixtureContractPath')
    $fixtureRequested = $contractRequested
    # Contract rehearsal requires a previously absent, exclusively owned clone.
    $exclusiveCloneRequested = $contractRequested
    if (-not $fixtureRequested) {
      # Use the original string parameter binder, not raw-object truthiness or an array-joining cast.
      function Convert-GenericRehearsalPackageMetadata623 {
        [CmdletBinding()]
        param([string]$PackageName, [string]$PackageVersion)
        @{ PackageName = $PackageName; PackageVersion = $PackageVersion }
      }
      $genericMetadata = Convert-GenericRehearsalPackageMetadata623 -PackageName $PackageName -PackageVersion $PackageVersion -ErrorAction Stop
      $PackageName = $genericMetadata.PackageName
      $PackageVersion = $genericMetadata.PackageVersion
      foreach ($metadataKey in @('PackageName', 'PackageVersion')) {
        if ($PSBoundParameters.ContainsKey($metadataKey)) { $PSBoundParameters[$metadataKey] = $genericMetadata[$metadataKey] }
      }
    }
    if ($fixtureRequested) {
      $fixtureKeys = @('ExpectedSourceDatabaseName', 'PackageName', 'PackageVersion',
        'FlywayBasePath', 'FlywaySqlMigrationsPath', 'FlywayDataPath', 'FlywayTomlPath', 'FixtureContractPath')
      foreach ($fixtureKey in $fixtureKeys) {
        $fixtureValue = $PSBoundParameters[$fixtureKey]
        if (-not $PSBoundParameters.ContainsKey($fixtureKey) -or $fixtureValue -isnot [string] -or
            [string]::IsNullOrWhiteSpace($fixtureValue) -or $fixtureValue -cne $fixtureValue.Trim()) {
          throw "Fixture rehearsal requires explicit nonempty trim-exact '$fixtureKey'."
        }
        if ($fixtureKey -like '*Path' -and -not [IO.Path]::IsPathFullyQualified($fixtureValue)) {
          throw 'Fixture rehearsal requires absolute package and verifier paths.'
        }
      }
      if ($Files -or -not [string]::IsNullOrEmpty($FlywaySharedSqlMigrationsPath)) {
        throw 'Fixture rehearsal cannot use alternate files or shared migration locations.'
      }
      # A contract taken from a git worktree must be rehearsed by code from that same worktree.
      # Otherwise a source run can silently fall onto an installed copy (Sprint 0017 tier reset:
      # the installed 0.1.28 rehearsal ran against the wt-150 contract). Fails loudly unless the
      # caller opts in with -AllowCodeOutsideContractWorktree.
      $contractWorktreeRoot = $null
      $probe = [IO.Path]::GetDirectoryName([IO.Path]::GetFullPath($FixtureContractPath))
      while (-not [string]::IsNullOrEmpty($probe)) {
        $gitMarker = [IO.Path]::Combine($probe, '.git')
        if ([IO.Directory]::Exists($gitMarker) -or [IO.File]::Exists($gitMarker)) { $contractWorktreeRoot = $probe.TrimEnd('\', '/'); break }
        $probe = [IO.Path]::GetDirectoryName($probe)
      }
      $rehearsalCodeRoot = if ($null -ne $ownModule) { $ownModule.ModuleBase } else { [IO.Path]::GetDirectoryName($PSScriptRoot) }
      $rehearsalCodeRoot = [IO.Path]::GetFullPath($rehearsalCodeRoot)
      if ($null -ne $contractWorktreeRoot -and -not $AllowCodeOutsideContractWorktree -and
          -not $rehearsalCodeRoot.StartsWith($contractWorktreeRoot + [IO.Path]::DirectorySeparatorChar, [StringComparison]::OrdinalIgnoreCase)) {
        throw "Contract rehearsal code '$rehearsalCodeRoot' is outside the contract's worktree '$contractWorktreeRoot'. Load the rehearsal functions from that worktree (an installed module may have replaced them), or pass -AllowCodeOutsideContractWorktree."
      }
      if ($PSBoundParameters.ContainsKey('FlywayExecutablePath') -and
          ([string]::IsNullOrWhiteSpace($FlywayExecutablePath) -or
           $FlywayExecutablePath -cne $FlywayExecutablePath.Trim() -or
           -not [IO.Path]::IsPathFullyQualified($FlywayExecutablePath))) {
        throw 'Fixture rehearsal requires an absolute exact Flyway executable path.'
      }
      foreach ($fixtureArg in $FlywayAdditionalArgs) {
        if ($fixtureArg -cne '-defaultSchema=dbo' -and $fixtureArg -cne '-table=flyway_schema_history') {
          throw 'Fixture rehearsal accepts only the exact dbo history arguments.'
        }
      }
      # Bind the sibling private sources when absent or module-backed; no installed fallback.
      foreach ($contractSource in @('Get-FlywayMigrationChecksum', 'Read-RehearsalBoundaryContract')) {
        $contractSourceFile = Join-Path (Split-Path -Parent $PSScriptRoot) "private/$contractSource.ps1"
        if (Test-RehearsalSiblingSourceNeeded -Name $contractSource -File $contractSourceFile) { . $contractSourceFile }
        $null = Get-Command $contractSource -CommandType Function -ErrorAction Stop
      }
      if (-not (Test-Path -LiteralPath $FlywaySqlMigrationsPath -PathType Container)) {
        throw 'Contract rehearsal requires the package migrations folder.'
      }
      $packageMigrationNames = @(Get-ChildItem -LiteralPath $FlywaySqlMigrationsPath -File -ErrorAction Stop | ForEach-Object { $_.Name })
      if ($packageMigrationNames.Count -eq 0 -or @($packageMigrationNames | Where-Object { $_ -cnotmatch '\AV[0-9]{5}__[A-Za-z0-9_]+\.sql\z' }).Count -ne 0) {
        throw 'Contract rehearsal requires a migrations folder that holds only versioned migrations.'
      }
      # The contract proves the folder is exactly the ordered contract migrations with their pinned
      # Flyway checksums; its head is the target.
      $rehearsalContract = Read-RehearsalBoundaryContract -Path $FixtureContractPath -MigrationNames $packageMigrationNames `
        -MigrationsPath $FlywaySqlMigrationsPath -ErrorAction Stop
      if ($rehearsalContract.PackageId -cne $PackageName -or $rehearsalContract.SourceDatabaseName -cne $ExpectedSourceDatabaseName) {
        throw 'Contract rehearsal package or source catalog does not match the rehearsal boundary contract.'
      }
    }

    function Resolve-ServerInstance {
      param(
        [Parameter(Mandatory = $true)][string]$HostName,
        [Parameter(Mandatory = $true)][string]$InstanceName
      )

      if ($InstanceName -match '^(?i)(tcp|np|lpc):') { return $InstanceName }
      if ($InstanceName -match '^(?i)\(localdb\)\\') { return $InstanceName }
      if ($InstanceName -match '^[^\\]+\\[^\\]+$') { return $InstanceName }
      if ([string]::IsNullOrWhiteSpace($HostName)) { return $InstanceName }
      return '{0}\{1}' -f $HostName, $InstanceName
    }

    $privateDir = Join-Path -Path (Split-Path -Parent $PSScriptRoot) -ChildPath 'private'
    if (-not (Get-Command -Name New-DatabaseConnectionParameterMap -CommandType Function -ErrorAction SilentlyContinue)) {
      . (Join-Path -Path $privateDir -ChildPath 'DatabaseSqlConnection.Helpers.ps1')
    }
    if (-not (Get-Command -Name Invoke-DatabaseSqlNonQuery -CommandType Function -ErrorAction SilentlyContinue)) {
      . (Join-Path -Path $privateDir -ChildPath 'DatabaseSqlCommand.Helpers.ps1')
    }
      if ($fixtureRequested -and -not (Get-Command -Name New-DatabaseSqlCommand -CommandType Function -ErrorAction SilentlyContinue)) {
      . (Join-Path -Path $privateDir -ChildPath 'DatabaseSqlCommand.Helpers.ps1')
    }
    if (-not (Get-Command -Name Resolve-DatabaseSqlConnection -CommandType Function -ErrorAction SilentlyContinue)) {
      . (Join-Path -Path $PSScriptRoot -ChildPath 'Resolve-DatabaseSqlConnection.ps1')
    }
    # Engine lookup (not Get-Command) so callers that pin the Get-Command dependency list stay valid.
    $stagingRootHelper = $ExecutionContext.InvokeCommand.GetCommand('Resolve-DatabasePackageStagingRoot', [System.Management.Automation.CommandTypes]::Function)
    if (-not (Test-RehearsalSiblingCommand $stagingRootHelper)) {
      if ($null -ne $ownModule) {
        throw "Rehearsal requires 'Resolve-DatabasePackageStagingRoot' from this module build ($($ownModule.Name) $($ownModule.Version)); refusing a different copy."
      }
      . (Join-Path $privateDir 'Resolve-DatabasePackageStagingRoot.ps1')
    }
    if (-not $fixtureRequested -and -not (Get-Command -Name Invoke-Flyway -CommandType Function -ErrorAction SilentlyContinue)) {
      . (Join-Path -Path $PSScriptRoot -ChildPath 'Invoke-Flyway.ps1')
    }
    if ($fixtureRequested) {
      foreach ($fixtureHelperGroup in @(
          @{ File = 'DatabaseSqlConnection.Helpers.ps1'; Commands = @('Assert-DatabaseSqlConnectionIsOpen') }
          @{ File = 'DatabaseSqlCommand.Helpers.ps1'; Commands = @('New-DatabaseSqlCommand', 'Invoke-DatabaseSqlQuery') }
        )) {
        $fixtureHelperFile = Join-Path $privateDir $fixtureHelperGroup.File
        if (Test-RehearsalSiblingSourceNeeded -Name $fixtureHelperGroup.Commands -File $fixtureHelperFile) { . $fixtureHelperFile }
      }
      $fixtureFlywayCommand = Get-Command Invoke-Flyway -CommandType Function -ErrorAction SilentlyContinue
      if (-not (Test-RehearsalSiblingCommand $fixtureFlywayCommand) -or
          -not $fixtureFlywayCommand.Parameters.ContainsKey('ExpectedDatabaseName') -or
          -not $fixtureFlywayCommand.Parameters.ContainsKey('SqlConnection')) {
        if ($null -ne $ownModule) {
          throw "Fixture rehearsal requires the current sibling Invoke-Flyway source contract from this module build ($($ownModule.Name) $($ownModule.Version)); refusing a different copy."
        }
        $fixtureFlywayFile = Join-Path $PSScriptRoot 'Invoke-Flyway.ps1'
        if (-not (Test-Path -LiteralPath $fixtureFlywayFile -PathType Leaf)) {
          throw "Fixture rehearsal requires the current sibling Invoke-Flyway source contract at '$fixtureFlywayFile'."
        }
        . $fixtureFlywayFile
      }
      # Capture the selected sibling command before clone effects. Later autoloading
      # must not replace the organization calls with an installed, older contract.
      $fixtureFlywayCommand = Get-Command Invoke-Flyway -CommandType Function -ErrorAction Stop
      if (-not (Test-RehearsalSiblingCommand $fixtureFlywayCommand) -or
          -not $fixtureFlywayCommand.Parameters.ContainsKey('ExpectedDatabaseName') -or
          -not $fixtureFlywayCommand.Parameters.ContainsKey('SqlConnection')) {
        throw 'Fixture rehearsal requires the current sibling Invoke-Flyway source contract.'
      }
      foreach ($fixtureDependency in @('Assert-DatabaseSqlConnectionIsOpen', 'New-DatabaseSqlCommand',
          'Invoke-DatabaseSqlQuery')) {
        $null = Get-Command $fixtureDependency -CommandType Function -ErrorAction Stop
      }
    }

    $resolvedSqlConnection = $null
    $resolvedConnectionOwnedByFunction = $false
    $connectionResolvedInBegin = $false
    $connectionDisplayName = $null

    $resolveMasterConnection = {
      $connectionBoundParameters = @{}
      foreach ($key in $PSBoundParameters.Keys) {
        $connectionBoundParameters[$key] = $PSBoundParameters[$key]
      }
      $connectionBoundParameters['DatabaseName'] = 'master'

      Resolve-DatabaseSqlConnection `
        -OriginalPSBoundParameters $connectionBoundParameters `
        -SqlConnection $SqlConnection `
        -DBConnectionStringSecretName $DBConnectionStringSecretName `
        -DatabaseHost $DatabaseHost `
        -InstanceName $SqlInstance `
        -DatabaseName 'master' `
        -ConnectionMethod $ConnectionMethod `
        -CredentialsKey $CredentialsKey `
        -ApplicationName $ApplicationName `
        -UseTrustedConnection:$UseTrustedConnection `
        -IntegratedSecurity:$IntegratedSecurity `
        -Settings $Settings
    }

    $getConnectionDisplayName = {
      param([object]$Connection)

      if ($null -ne $Connection) {
        $dataSourceProperty = $Connection.PSObject.Properties['DataSource']
        if ($dataSourceProperty -and -not [string]::IsNullOrWhiteSpace([string]$dataSourceProperty.Value)) {
          return [string]$dataSourceProperty.Value
        }
      }

      return Resolve-ServerInstance -HostName $DatabaseHost -InstanceName $SqlInstance
    }

    if (-not $MyInvocation.ExpectingInput -or
      $PSBoundParameters.ContainsKey('SqlConnection') -or
      $PSBoundParameters.ContainsKey('DBConnectionStringSecretName')) {
      $resolution = & $resolveMasterConnection
      $resolvedSqlConnection = $resolution.Connection
      $resolvedConnectionOwnedByFunction = -not [bool]$resolution.IsCallerOwned
      $connectionDisplayName = & $getConnectionDisplayName $resolvedSqlConnection
      $connectionResolvedInBegin = $true
    }
  }

  process {
    if (-not $connectionResolvedInBegin) {
      $resolution = & $resolveMasterConnection
      $resolvedSqlConnection = $resolution.Connection
      $resolvedConnectionOwnedByFunction = -not [bool]$resolution.IsCallerOwned
      $connectionDisplayName = & $getConnectionDisplayName $resolvedSqlConnection
    }

    if ([string]::IsNullOrWhiteSpace($RehearsalDb)) {
      if ([string]::IsNullOrWhiteSpace($Application)) {
        throw 'Application is required when RehearsalDb is not supplied.'
      }
      $normalizedBuildId = ($BuildId -replace '[^A-Za-z0-9-]', '-').Trim('-')
      if ([string]::IsNullOrWhiteSpace($normalizedBuildId)) {
        throw "BuildId '$BuildId' cannot be converted to a rehearsal DB name segment."
      }
      $RehearsalDb = '{0}-rehearsal-{1}' -f $Application, $normalizedBuildId
    }
    if ($RehearsalDb.Length -gt 64) {
      throw "RehearsalDb '$RehearsalDb' is $($RehearsalDb.Length) characters; DB names are capped at 64."
    }

    # Refuse source aliases before entering any DROP path, including cleanup.
    if (-not [string]::IsNullOrWhiteSpace($SourceDatabaseName) -and
      [string]::Equals($SourceDatabaseName.TrimEnd([char]32), $RehearsalDb.TrimEnd([char]32),
        [StringComparison]::OrdinalIgnoreCase)) {
      throw 'Rehearsal database must differ from the source database.'
    }
    $hasExpectedSourceDatabaseName = $PSBoundParameters.ContainsKey('ExpectedSourceDatabaseName')
    if ($hasExpectedSourceDatabaseName) {
      if (-not [string]::Equals($SourceDatabaseName, $ExpectedSourceDatabaseName, [StringComparison]::Ordinal)) {
        throw 'SourceDatabaseName does not match ExpectedSourceDatabaseName.'
      }
      if ($RehearsalDb -notmatch '\A[A-Za-z0-9_-]{1,64}\z') {
        throw 'Bound rehearsal database must be a safe exact catalog name.'
      }
    }

    $fixtureConnectionText = $null
    $fixtureAuthentication = @{}
    if ($fixtureRequested) {
      if ($null -ne [Transactions.Transaction]::Current) { throw 'Fixture rehearsal cannot enlist in an ambient transaction.' }
      $fixtureBuilder = [Data.Common.DbConnectionStringBuilder]::new()
      try {
        $fixtureBuilder.set_ConnectionString($resolvedSqlConnection.get_ConnectionString())
        foreach ($authProperty in @('Credential', 'AccessToken', 'AccessTokenCallback')) {
          if ($resolvedSqlConnection.PSObject.Properties.Name -contains $authProperty) {
            $authValue = $resolvedSqlConnection.$authProperty
            if ($null -ne $authValue -and $authValue -cne '') { $fixtureAuthentication[$authProperty] = $authValue }
          }
        }
        $hasIntegratedAuth = $false
        foreach ($authKey in @('Integrated Security', 'Trusted_Connection')) {
          if ($fixtureBuilder.ContainsKey($authKey) -and
              [string]$fixtureBuilder[$authKey] -match '\A(?i:true|sspi|yes)\z') { $hasIntegratedAuth = $true }
        }
        $hasPassword = $false
        foreach ($authKey in @('Password', 'Pwd')) {
          if ($fixtureBuilder.ContainsKey($authKey) -and -not [string]::IsNullOrEmpty([string]$fixtureBuilder[$authKey])) { $hasPassword = $true }
        }
        if (-not $hasIntegratedAuth -and -not $hasPassword -and $fixtureAuthentication.Count -eq 0) {
          throw 'UnrecoverableAuthentication'
        }
        foreach ($catalogKey in @('Database', 'Initial Catalog')) { [void]$fixtureBuilder.Remove($catalogKey) }
        $fixtureBuilder['Initial Catalog'] = $RehearsalDb
        $fixtureBuilder['Pooling'] = 'False'
        $fixtureBuilder['MultipleActiveResultSets'] = 'False'
        $fixtureBuilder['Enlist'] = 'False'
        $fixtureConnectionText = $fixtureBuilder.get_ConnectionString()
      } catch {
        $fixtureAuthentication.Clear()
        throw 'Cannot preserve resolved authentication/settings for a dedicated clone verifier.'
      } finally { $fixtureBuilder.Clear(); $authValue = $null }
    }

    $safeLiteral = $RehearsalDb.Replace("'", "''")
    $safeIdentifier = $RehearsalDb.Replace(']', ']]')
    $serverInstance = $connectionDisplayName
    $created = $false
    $organizationCloneAttempted = $false
    $dropped = $false
    $flywayResult = $null
    $errorText = $null

    try {
      if ($exclusiveCloneRequested) {
        $presence = @(Invoke-DatabaseSqlQuery -SqlConnection $resolvedSqlConnection `
          -CommandText 'SELECT CASE WHEN DB_ID(@CloneName) IS NULL THEN 1 ELSE 0 END AS Absent;' `
          -Parameters @{ CloneName = $RehearsalDb } -ErrorAction Stop)
        if ($presence.Count -ne 1 -or $presence[0].Absent -ne 1) {
          throw 'Contract rehearsal requires a previously absent, exclusively owned clone name.'
        }
      }
      $dropExistingQuery = @"
USE [master];
IF DB_ID(N'$safeLiteral') IS NOT NULL
BEGIN
  ALTER DATABASE [$safeIdentifier] SET SINGLE_USER WITH ROLLBACK IMMEDIATE;
  DROP DATABASE [$safeIdentifier];
END;
"@

      if ($PSCmdlet.ShouldProcess("$serverInstance/$RehearsalDb", 'Prepare ephemeral Flyway rehearsal database')) {
        if (-not [string]::IsNullOrWhiteSpace($SourceDatabaseName)) {
          if (-not $exclusiveCloneRequested) {
            [void](Invoke-DatabaseSqlNonQuery -SqlConnection $resolvedSqlConnection -CommandText $dropExistingQuery)
          }
          # -StagingRoot, then ATAP_DATABASE_PACKAGE_STAGING_ROOT (BuildMaster), then the provisioned default.
          $stagingRoot = Resolve-DatabasePackageStagingRoot -StagingRoot $StagingRoot
          if (-not (Get-Command -Name Copy-DbaDatabase -ErrorAction SilentlyContinue) -or
            -not (Get-Command -Name Connect-DbaInstance -ErrorAction SilentlyContinue)) {
            throw 'Connect-DbaInstance and Copy-DbaDatabase are required for clone-based database rehearsals.'
          }
          $rehearsalServer = Connect-DbaInstance `
            -SqlInstance $serverInstance `
            -TrustServerCertificate `
            -AllowTrustServerCertificate
          $copyParameters = @{ Source = $rehearsalServer; Destination = $rehearsalServer
            Database = $SourceDatabaseName; NewName = $RehearsalDb; BackupRestore = $true
            SharedPath = $stagingRoot; EnableException = $true; Confirm = $false }
          if (-not $exclusiveCloneRequested) { $copyParameters.WithReplace = $true; $copyParameters.Force = $true }
          if ($exclusiveCloneRequested) { $organizationCloneAttempted = $true }
          Copy-DbaDatabase @copyParameters | Out-Null
          # A restored clone keeps the source's AUTO_CLOSE setting.
          [void](Invoke-DatabaseSqlNonQuery -SqlConnection $resolvedSqlConnection `
            -CommandText "ALTER DATABASE [$safeIdentifier] SET AUTO_CLOSE OFF;")
          $autoCloseOn = Invoke-DatabaseSqlScalar -SqlConnection $resolvedSqlConnection `
            -CommandText "SELECT is_auto_close_on FROM sys.databases WHERE name = N'$safeLiteral';"
          if ($null -eq $autoCloseOn -or [bool]$autoCloseOn) {
            throw "AUTO_CLOSE is not read back as OFF for rehearsal clone '$RehearsalDb'."
          }
        }
        else {
          $createQuery = "$dropExistingQuery`nCREATE DATABASE [$safeIdentifier];`nALTER DATABASE [$safeIdentifier] SET AUTO_CLOSE OFF;"
          [void](Invoke-DatabaseSqlNonQuery -SqlConnection $resolvedSqlConnection -CommandText $createQuery)
        }
        $created = $true
      }

      $flywayParams = @{
        DatabaseName = $RehearsalDb
        Environment  = 'Experimental'
        FlywayCommand = 'migrate'
      }
      switch ($PSCmdlet.ParameterSetName) {
        'SqlConnection' {
          $flywayParams.SqlConnection = $resolvedSqlConnection
        }
        'DBConnectionStringSecretName' {
          $flywayParams.DBConnectionStringSecretName = $DBConnectionStringSecretName
        }
        default {
          $flywayParams.DatabaseHost = $DatabaseHost
          $flywayParams.SqlInstance = $SqlInstance
          if ($ConnectionMethod) { $flywayParams.ConnectionMethod = $ConnectionMethod }
          if ($CredentialsKey) { $flywayParams.CredentialsKey = $CredentialsKey }
          if ($ApplicationName) { $flywayParams.ApplicationName = $ApplicationName }
          if ($IntegratedSecurity) { $flywayParams.IntegratedSecurity = $true }
          if ($UseTrustedConnection) { $flywayParams.UseTrustedConnection = $true }
          if ($Settings) { $flywayParams.Settings = $Settings }
        }
      }
      if ($hasExpectedSourceDatabaseName) {
        $flywayParams.ExpectedDatabaseName = $RehearsalDb
      }
      if ($FlywayExecutablePath) { $flywayParams.FlywayExecutablePath = $FlywayExecutablePath }
      if ($FlywayBasePath) { $flywayParams.FlywayBasePath = $FlywayBasePath }
      if ($FlywaySqlMigrationsPath) { $flywayParams.FlywaySqlMigrationsPath = $FlywaySqlMigrationsPath }
      if ($FlywaySharedSqlMigrationsPath) { $flywayParams.FlywaySharedSqlMigrationsPath = $FlywaySharedSqlMigrationsPath }
      if ($FlywayDataPath) { $flywayParams.FlywayDataPath = $FlywayDataPath }
      if ($FlywayTomlPath) { $flywayParams.FlywayTomlPath = $FlywayTomlPath }
      if ($FlywayAdditionalArgs) { $flywayParams.FlywayAdditionalArgs = $FlywayAdditionalArgs }
      if ($Files) { $flywayParams.Files = $Files }
      if ($PackageName) { $flywayParams.PackageName = $PackageName }
      if ($PackageVersion) { $flywayParams.PackageVersion = $PackageVersion }

      if ($PSCmdlet.ShouldProcess($RehearsalDb, 'Run Flyway migrate rehearsal')) {
        if ($fixtureRequested) {
          if (-not $created) { throw 'Fixture sequence requires a successfully created rehearsal clone.' }
          $verifier = $null
          try {
            try {
              $verifier = New-Object -TypeName $resolvedSqlConnection.GetType().AssemblyQualifiedName
              if ([object]::ReferenceEquals($verifier, $resolvedSqlConnection) -or $null -eq $verifier) {
                throw 'DedicatedVerifierRequired'
              }
              if ($verifier.GetType() -ne $resolvedSqlConnection.GetType()) { throw 'VerifierProviderMismatch' }
              $verifier.set_ConnectionString($fixtureConnectionText)
              foreach ($authProperty in $fixtureAuthentication.Keys) { $verifier.$authProperty = $fixtureAuthentication[$authProperty] }
              $fixtureConnectionText = $null
              $fixtureAuthentication.Clear()
              $verifier.Open()
            } catch { throw 'Dedicated clone verifier creation/open failed.' }
            $sequenceParams = @{
              DatabaseName = $RehearsalDb; ExpectedDatabaseName = $RehearsalDb; Environment = 'Experimental'
              FlywayBasePath = $FlywayBasePath; FlywaySqlMigrationsPath = $FlywaySqlMigrationsPath
              FlywayDataPath = $FlywayDataPath; FlywayTomlPath = $FlywayTomlPath
              PackageName = $PackageName; PackageVersion = $PackageVersion
              FlywayAdditionalArgs = @('-defaultSchema=dbo', '-table=flyway_schema_history')
            }
            if ($FlywayExecutablePath) { $sequenceParams.FlywayExecutablePath = $FlywayExecutablePath }
            # Contract chain (V6 schemaVersion 2): every boundary from the clone's admitted baseline
            # up to the package head, on this one dedicated verifier session. No boundary literal
            # lives in code.
            $clientConnectionId = $verifier.ClientConnectionId
            # An absent history table is an empty history (a freshly provisioned database).
            $historyQuery = "IF OBJECT_ID(N'dbo.flyway_schema_history', N'U') IS NULL SELECT TOP (0) CAST(NULL AS nvarchar(50)) AS [version], CAST(NULL AS nvarchar(200)) AS [description], CAST(NULL AS nvarchar(20)) AS [type], CAST(NULL AS nvarchar(1000)) AS [script], CAST(NULL AS int) AS [checksum], CAST(NULL AS bit) AS [success]; ELSE SELECT [version], [description], [type], [script], [checksum], [success] FROM dbo.flyway_schema_history ORDER BY [installed_rank];"
            $contractMigrations = @($rehearsalContract.PackageMigrations)
            $contractTarget = [string]$rehearsalContract.TargetVersion
            $prefixLength = {
              param([string]$Version)
              if ($Version -ceq 'empty') { return 0 }
              @($contractMigrations | Where-Object { [string]::CompareOrdinal($_.Version, $Version) -le 0 }).Count
            }
            $assertHistory = {
              param([object[]]$Rows, [int]$Length, [string]$Message)
              if (@($Rows).Count -ne $Length) { throw $Message }
              for ($historyIndex = 0; $historyIndex -lt $Length; $historyIndex++) {
                $row = $Rows[$historyIndex]
                $pin = $contractMigrations[$historyIndex]
                if ($row.version -isnot [string] -or $row.version -cne $pin.Version -or
                    $row.description -isnot [string] -or $row.description -cne $pin.Description -or
                    $row.type -isnot [string] -or $row.type -cne 'SQL' -or
                    $row.script -isnot [string] -or $row.script -cne $pin.Script -or
                    $row.checksum -isnot [int] -or $row.checksum -ne $pin.Checksum -or
                    $row.success -isnot [bool] -or -not $row.success) {
                  throw $Message
                }
              }
            }
            $assertSession = {
              param([string]$Message)
              if ($verifier.State -cne 'Open' -or $verifier.ClientConnectionId -ne $clientConnectionId) { throw $Message }
            }
            $bindSession = {
              param([object]$Step)
              $bindingCommand = $null
              try {
                $bindingCommand = New-DatabaseSqlCommand -SqlConnection $verifier -CommandText "IF SESSION_CONTEXT(@ContextKey) IS NOT NULL THROW 62911, N'Fresh verifier required.', 1; EXEC sys.sp_set_session_context @key=@ContextKey, @value=@ExpectedCatalog, @read_only=1;" -Parameters @{ ContextKey = $Step.SessionContextKey; ExpectedCatalog = $RehearsalDb } -ErrorAction Stop
                foreach ($bindingParameter in @('@ContextKey', '@ExpectedCatalog')) {
                  $bindingCommand.Parameters[$bindingParameter].SqlDbType = [Data.SqlDbType]::NVarChar
                  $bindingCommand.Parameters[$bindingParameter].Size = 128
                }
                [void]$bindingCommand.ExecuteNonQuery()
              }
              finally { if ($null -ne $bindingCommand) { $bindingCommand.Dispose() } }
            }
            $runVerifier = {
              param([object]$Step, [string]$Role, [string]$Phase, [string]$Message)
              $boundaryVerifier = @($Step.Verifiers | Where-Object Role -CEQ $Role)
              if ($boundaryVerifier.Count -ne 1) { throw "Contract rehearsal boundary $($Step.Version) requires one $Role verifier." }
              # Plain batches keep the verifier's temporary snapshots in this session.
              $marker = @(Invoke-DatabaseSqlQuery -SqlConnection $verifier `
                  -CommandText ("DECLARE @VerificationPhase nvarchar(8)=N'$Phase';" + [Environment]::NewLine + $boundaryVerifier[0].Text) -ErrorAction Stop)
              if ($marker.Count -ne 1 -or $marker[0].FixturePhase -cne ($Phase + $Step.PhaseTag)) { throw $Message }
            }
            $runFlyway = {
              param([object]$Step, [string[]]$Operations, [bool]$IsFinalStep, [bool]$IgnorePendingOnFirst)
              $stepParameters = $sequenceParams.Clone()
              $stepParameters.SqlConnection = $verifier
              $first = $true
              foreach ($operation in $Operations) {
                $stepParameters.FlywayCommand = $operation
                $stepParameters.FlywayAdditionalArgs = @('-defaultSchema=dbo', '-table=flyway_schema_history', ('-target=' + $Step.Version))
                if ($first -and $IgnorePendingOnFirst) {
                  # Only the first validate may ignore this boundary's own pending migrations.
                  $stepParameters.FlywayAdditionalArgs += '-ignoreMigrationPatterns=*:pending'
                }
                elseif ($operation -ceq 'validate') {
                  # Final boundary: clear inherited ignore patterns (nothing may stay pending).
                  # Intermediate boundary: later boundaries' migrations stay pending above the target.
                  $stepParameters.FlywayAdditionalArgs += $(if ($IsFinalStep) { '-ignoreMigrationPatterns=' } else { '-ignoreMigrationPatterns=*:pending' })
                }
                $first = $false
                $summaries = @(& $fixtureFlywayCommand @stepParameters -Confirm:$false -ErrorAction Stop)
                if ($summaries.Count -ne 1 -or $summaries[0].Success -isnot [bool] -or -not $summaries[0].Success) {
                  throw "Contract rehearsal boundary $($Step.Version) $operation failed."
                }
                $completedPhases.Add($(if ($operation -ceq 'migrate') { 'migrate' + $Step.PhaseTag } else { 'validate' }))
              }
            }

            $history = @(Invoke-DatabaseSqlQuery -SqlConnection $verifier -CommandText $historyQuery -ErrorAction Stop)
            # Refused lineages first: overlapping versions never decide it, the checksum does.
            foreach ($refusedLineage in @($rehearsalContract.RefusedLineages)) {
              foreach ($fingerprint in @($refusedLineage.Fingerprints)) {
                $hit = @($history | Where-Object { $_.version -is [string] -and $_.version -ceq $fingerprint.Version -and
                    $_.checksum -is [int] -and $_.checksum -eq $fingerprint.Checksum })
                if ($hit.Count -ne 0) {
                  throw "Contract rehearsal source holds the refused lineage '$($refusedLineage.Name)' (V$($fingerprint.Version) checksum $($fingerprint.Checksum)); the $($rehearsalContract.Lineage.Name) package cannot migrate it. A full database reset is required; nothing was migrated."
                }
              }
            }
            $baselineVersion = $null
            foreach ($candidate in @($rehearsalContract.AdmittedBaselines)) {
              $candidateAdmissible = $candidate -ceq 'empty' -or [string]::CompareOrdinal($candidate, $contractTarget) -le 0
              if ($candidateAdmissible -and (& $prefixLength $candidate) -eq $history.Count) { $baselineVersion = $candidate }
            }
            if ($null -eq $baselineVersion) {
              throw 'Contract rehearsal requires an admitted clone baseline at or below the package target.'
            }
            & $assertHistory $history $history.Count "Contract rehearsal requires exact successful predecessor history ($($rehearsalContract.Lineage.Name) version, description, type, script and checksum)."
            $baselineOrder = if ($baselineVersion -ceq 'empty') { '00000' } else { $baselineVersion }
            # Boundaries above the baseline run in order; a Baseline or BeforeAfter boundary equal to
            # the baseline is re-verified (its verifier admits its own already-applied state).
            $steps = @($rehearsalContract.Boundaries | Where-Object {
                [string]::CompareOrdinal($_.Version, $contractTarget) -le 0 -and
                ([string]::CompareOrdinal($_.Version, $baselineOrder) -gt 0 -or
                 ($_.Version -ceq $baselineOrder -and ($_.Kind -ceq 'BeforeAfter' -or $_.Kind -ceq 'Baseline')))
              })
            if ($steps.Count -eq 0) { throw 'Contract rehearsal has no boundary step from this baseline to the package target.' }
            $completedPhases = [Collections.Generic.List[string]]::new()
            foreach ($step in $steps) {
              $isFinalStep = $step.Version -ceq $contractTarget
              switch -CaseSensitive ($step.Kind) {
                'Baseline' {
                  & $bindSession $step
                  if ($step.Version -ceq $baselineOrder) {
                    # Already at the boundary: validate only (nothing of this boundary is pending).
                    & $runFlyway $step @('validate') $isFinalStep (-not $isFinalStep)
                  }
                  else {
                    & $runFlyway $step @('validate', 'migrate', 'validate') $isFinalStep $true
                  }
                  & $assertSession "Contract rehearsal verifier session changed at boundary $($step.Version)."
                  & $runVerifier $step 'After' 'After' "Contract rehearsal boundary $($step.Version) post-state verification failed."
                  $completedPhases.Add('after' + $step.PhaseTag)
                }
                'Plain' {
                  & $runFlyway $step @('validate', 'migrate', 'validate') $isFinalStep $true
                }
                'BeforeAfter' {
                  & $bindSession $step
                  & $runVerifier $step 'BeforeAfter' 'Before' "Contract rehearsal boundary $($step.Version) predecessor verification failed."
                  $completedPhases.Add('before' + $step.PhaseTag)
                  & $runFlyway $step @('validate', 'migrate', 'validate') $isFinalStep $true
                  & $assertSession "Contract rehearsal verifier session changed at boundary $($step.Version)."
                  & $runVerifier $step 'BeforeAfter' 'After' "Contract rehearsal boundary $($step.Version) post-state verification failed."
                  $completedPhases.Add('after' + $step.PhaseTag)
                }
                default { throw "Contract rehearsal boundary kind '$($step.Kind)' is not supported." }
              }
              & $assertSession "Contract rehearsal verifier session changed at boundary $($step.Version)."
              $history = @(Invoke-DatabaseSqlQuery -SqlConnection $verifier -CommandText $historyQuery -ErrorAction Stop)
              & $assertHistory $history (& $prefixLength $step.Version) "Contract rehearsal boundary $($step.Version) must leave exact successful history through $($step.Version)."
            }
            $flywayResult = [pscustomobject]@{
              Success = $true; CompletedPhases = $completedPhases.ToArray(); Lineage = $rehearsalContract.Lineage.Name
              BaselineVersion = $baselineVersion; TargetVersion = $contractTarget
            }
            if ($null -eq $flywayResult -or $flywayResult.Success -isnot [bool] -or -not $flywayResult.Success) {
              throw 'Fixture sequence did not report success.'
            }
          } finally {
            if ($null -ne $verifier -and -not [object]::ReferenceEquals($verifier, $resolvedSqlConnection)) {
              try { $verifier.Close() } catch { throw 'Dedicated clone verifier close failed.' }
              finally {
                try { $verifier.Dispose() } catch { throw 'Dedicated clone verifier disposal failed.' }
              }
            }
          }
        } else {
          $flywayResult = Invoke-Flyway @flywayParams
        }
      }
    } catch {
      $errorText = $_.Exception.Message
      throw
    } finally {
      $fixtureConnectionText = $null
      $fixtureAuthentication.Clear()
      $dropQuery = @"
USE [master];
IF DB_ID(N'$safeLiteral') IS NOT NULL
BEGIN
  ALTER DATABASE [$safeIdentifier] SET SINGLE_USER WITH ROLLBACK IMMEDIATE;
  DROP DATABASE [$safeIdentifier];
END
"@
      try {
        if ((-not $exclusiveCloneRequested -or $organizationCloneAttempted) -and
            $PSCmdlet.ShouldProcess("$serverInstance/$RehearsalDb", 'Drop ephemeral Flyway rehearsal database')) {
          [void](Invoke-DatabaseSqlNonQuery -SqlConnection $resolvedSqlConnection -CommandText $dropQuery)
          $dropped = $true
        }
      } catch {
        $dropError = $_.Exception.Message
        Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Error -Message "Failed to drop rehearsal database '$RehearsalDb': $dropError"
        if ($null -eq $errorText) { $errorText = $dropError }
      }

      if ($contractRequested -and $resolvedConnectionOwnedByFunction -and $null -ne $resolvedSqlConnection) {
        try { $resolvedSqlConnection.Close() }
        finally { $resolvedSqlConnection.Dispose(); $resolvedSqlConnection = $null }
      }

      if ($LogPath) {
        # An existing directory gets a per-rehearsal file inside it instead of failing at the very end.
        $logFilePath = if (Test-Path -LiteralPath $LogPath -PathType Container) {
          Join-Path $LogPath ('FlywayRehearsal-{0}.json' -f $RehearsalDb)
        } else { $LogPath }
        $logParent = Split-Path -Parent $logFilePath
        if (-not [string]::IsNullOrWhiteSpace($logParent)) {
          New-Item -ItemType Directory -Path $logParent -Force | Out-Null
        }
        [PSCustomObject]@{
          OperationName = $fn
          Application   = $Application
          BuildId       = $BuildId
          RehearsalDb   = $RehearsalDb
          SqlInstance   = $SqlInstance
          ServerInstance = $serverInstance
          BundlePath    = $BundlePath
          BackupPath    = $BackupPath
          Created       = $created
          Dropped       = $dropped
          FlywayResult  = $flywayResult
          Error         = $errorText
          TimestampUtc  = (Get-Date).ToUniversalTime().ToString('o')
        } | ConvertTo-Json -Depth 10 | Set-Content -LiteralPath $logFilePath -Encoding UTF8
      }
    }

    return [PSCustomObject]@{
      OperationName   = $fn
      Application     = $Application
      BuildId         = $BuildId
      RehearsalDb     = $RehearsalDb
      SqlInstance     = $SqlInstance
      ServerInstance  = $serverInstance
      BundlePath      = $BundlePath
      BackupPath      = $BackupPath
      Created         = $created
      Dropped         = $dropped
      FlywayResult    = $flywayResult
      Success         = ($created -and $dropped -and ($null -eq $flywayResult -or $flywayResult.Success -ne $false))
      ResponseSummary = "ran Flyway rehearsal against ephemeral database '$RehearsalDb'"
    }
  }

  end {
    if ($resolvedConnectionOwnedByFunction -and $null -ne $resolvedSqlConnection) {
      try { $resolvedSqlConnection.Close() } catch { $null = $_ }
      try { $resolvedSqlConnection.Dispose() } catch { $null = $_ }
      $resolvedSqlConnection = $null
    }
    Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Debug -Message "Leaving $fn" -Tag 'Trace'
  }
}
