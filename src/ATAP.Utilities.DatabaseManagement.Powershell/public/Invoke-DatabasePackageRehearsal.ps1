#Requires -Version 7.0
function Invoke-DatabasePackageRehearsal {
  <#
.SYNOPSIS
    Expands a database change package and runs a full Flyway validate + migrate
    rehearsal against a scratch database.

.DESCRIPTION
    Wraps Expand-DatabaseChangePackage and Invoke-FlywayRehearsal to provide a
    single, package-aware rehearsal entry point.  The caller passes either a
    `.nupkg` path or an already-expanded package folder; the cmdlet:

      1. Expands the package if a `.nupkg` path was supplied (cleans up on exit).
      2. Derives Flyway parameters from the manifest inside the package.
      3. Calls Invoke-FlywayRehearsal, capturing validate and migrate output.
      4. Returns a structured result object.

    This is the rehearsal step of the V4-E database package pipeline.  Running it
    successfully before promoting beyond Experimental is enforced by
    Invoke-DatabasePackageBuildMasterStage.

.PARAMETER NupkgPath
    Path to a `.nupkg` database change package.

.PARAMETER PackagePath
    Path to an already-expanded database change package folder.  Use this when
    you have already called Expand-DatabaseChangePackage separately.

.PARAMETER Application
    Application name passed to Invoke-FlywayRehearsal for naming the rehearsal
    database.  When omitted the cmdlet uses the `dbChangeUnit` field from the
    manifest.

.PARAMETER BuildId
    Build / pipeline-run identifier used by Invoke-FlywayRehearsal to name the
    ephemeral rehearsal database.  Defaults to the BUILDMASTER_BUILD_NUMBER or
    BUILD_BUILDID environment variables, then falls back to a timestamp.

.PARAMETER RehearsalDb
    Optional explicit rehearsal database name override.

.PARAMETER SqlInstance
    SQL Server named instance for the rehearsal database.
    Defaults to EXPWHERTZING.

.PARAMETER DatabaseHost
    SQL Server host.  Defaults to localhost.

.PARAMETER DBConnectionStringSecretName
    Bitwarden secure-note name whose password is a SQL connection string.
    Passed directly to Invoke-FlywayRehearsal.

.PARAMETER FlywayAdditionalArgs
    Optional ordered Flyway arguments forwarded unchanged to the rehearsal.

.PARAMETER ExpectedSourceDatabaseName
    Optional explicit source catalog expectation forwarded to Invoke-FlywayRehearsal
    only when bound. The helper validates the resolved source; this grants no authority.

.PARAMETER LogPath
    Optional path where the rehearsal result summary is written as JSON. An existing directory gets
    FlywayRehearsal-<RehearsalDb>.json inside it.

.PARAMETER StagingRoot
    Optional shared staging directory, forwarded to Invoke-FlywayRehearsal; a -NupkgPath package is
    then expanded under it. Unbound, Invoke-FlywayRehearsal resolves ATAP_DATABASE_PACKAGE_STAGING_ROOT
    (BuildMaster) and then the provisioned default C:\ProgramData\ATAP\DatabasePackageStaging.

.PARAMETER FixtureContractPath
    Absolute path to the rehearsal boundary contract (Database/Verify/RehearsalBoundaries.json,
    schemaVersion 2). This is the only fixture mode (the pre-V6 Login/Decrypt/Organization
    verifier modes were retired with the V6 rebaseline). Requires ExpectedSourceDatabaseName,
    ExpectedPackageName and ExpectedPackageVersion. The manifest migration list must equal the
    contract migrations through a boundary, the package db\migrations folder must hold exactly
    those files with their pinned Flyway checksums, and the manifest flywayTargetVersion must
    equal the contract head; otherwise the rehearsal is refused before any clone exists. The
    package version is never a literal: it is ExpectedPackageVersion, which must equal the
    manifest appVersion.

.PARAMETER AllowCodeOutsideContractWorktree
    Forwarded to Invoke-FlywayRehearsal. Without it, a contract inside a git worktree must be
    rehearsed by code from that worktree.

.PARAMETER ExpectedPackageName
    Actual nonempty trim-exact string expected in raw manifest dbChangeUnit.
    Required only for fixture opt-in; compared Ordinal before invoking the helper.

.PARAMETER ExpectedPackageVersion
    Actual nonempty trim-exact string expected in raw manifest appVersion.
    No version is inferred or normalized for fixture opt-in.

.OUTPUTS
    [PSCustomObject] @{
        Success        = [bool]
        PackagePath    = [string]   # expanded folder used
        ValidateOutput = [string]
        MigrateOutput  = [string]
        ElapsedSeconds = [double]
    }

.EXAMPLE
    Invoke-DatabasePackageRehearsal -NupkgPath 'C:\feeds\ATAPUtilities.Database.1.5.0.nupkg'

.EXAMPLE
    Invoke-DatabasePackageRehearsal -PackagePath 'C:\pkg\ATAPUtilities.Database.1.5.0' `
        -RehearsalDb 'ATAPUtilities-rehearsal-local'

.NOTES
    AI assisted using Powershell.instructions.md as guidelines.
    Task: TASKS_V4-DBA1.md DBA1-T04 / V4-E07.
#>
  [CmdletBinding(SupportsShouldProcess = $true, DefaultParameterSetName = 'PackagePath')]
  [OutputType([PSCustomObject])]
  param(
    [Parameter(Mandatory = $true, ParameterSetName = 'NupkgPath')]
    [ValidateNotNullOrEmpty()]
    [string]$NupkgPath,

    [Parameter(Mandatory = $true, ParameterSetName = 'PackagePath')]
    [ValidateNotNullOrEmpty()]
    [string]$PackagePath,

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
    [string]$RehearsalDb,

    [Parameter(Mandatory = $false)]
    [string]$SqlInstance = 'EXPWHERTZING',

    [Parameter(Mandatory = $false)]
    [Alias('HostName', 'ServerInstance')]
    [string]$DatabaseHost = 'localhost',

    [Parameter(Mandatory = $false)]
    [Alias('DBConnectionStringSecret', 'SecretName', 'BitwardenSecretName', 'BitwardenSecret')]
    [string]$DBConnectionStringSecretName,

    [Parameter(Mandatory = $false)]
    [string]$LogPath,

    [Parameter(Mandatory = $false)]
    [AllowEmptyCollection()]
    [string[]]$FlywayAdditionalArgs,

    [Parameter(Mandatory = $false)]
    [string]$ExpectedSourceDatabaseName,

    [Parameter(Mandatory = $false)]
    [string]$StagingRoot,

    [string]$FixtureContractPath,
    [switch]$AllowCodeOutsideContractWorktree,
    [object]$ExpectedPackageName,
    [object]$ExpectedPackageVersion
  )

  begin {
    $fn = 'Invoke-DatabasePackageRehearsal'
    $mn = 'ATAP.Utilities.DatabaseManagement.Powershell'
    Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Debug -Message "Entering $fn" -Tag 'Trace'
    # Sibling binding. Dot-sourced from source, the commands this wrapper calls must be the sibling
    # sources: otherwise PowerShell auto-imports the installed module and silently runs its older
    # copies. Inside a built module they must come from this same module build (name and version).
    $ownModule = $MyInvocation.MyCommand.Module
    $moduleRoot = Split-Path -Parent $PSScriptRoot
    function Test-PackageRehearsalSiblingSourceNeeded {
      param([string]$Name, [string]$File)
      $command = Get-Command $Name -CommandType Function -ErrorAction SilentlyContinue
      if ($null -eq $ownModule) {
        if ($null -ne $command -and [string]::IsNullOrEmpty($command.ModuleName)) { return $false }
        if (-not (Test-Path -LiteralPath $File -PathType Leaf)) { throw "Rehearsal requires the sibling source '$File' for '$Name'." }
        return $true
      }
      if ($null -ne $command -and $null -ne $command.Module -and $command.Module.Name -ceq $ownModule.Name -and
          $command.Module.Version -eq $ownModule.Version -and $command.Module.ModuleBase -ieq $ownModule.ModuleBase) { return $false }
      throw "Rehearsal requires '$Name' from this module build ($($ownModule.Name) $($ownModule.Version)); refusing a different copy."
    }
    foreach ($siblingName in @('Invoke-FlywayRehearsal', 'Get-DatabasePackageManifest', 'Expand-DatabaseChangePackage')) {
      $siblingFile = Join-Path $PSScriptRoot "$siblingName.ps1"
      if (Test-PackageRehearsalSiblingSourceNeeded -Name $siblingName -File $siblingFile) { . $siblingFile }
    }
    $stagingHelperFile = Join-Path $moduleRoot 'private/Resolve-DatabasePackageStagingRoot.ps1'
    if (Test-PackageRehearsalSiblingSourceNeeded -Name 'Resolve-DatabasePackageStagingRoot' -File $stagingHelperFile) { . $stagingHelperFile }
    $fixtureRequested =$PSBoundParameters.ContainsKey('FixtureContractPath') -or
      $PSBoundParameters.ContainsKey('ExpectedPackageName') -or
      $PSBoundParameters.ContainsKey('ExpectedPackageVersion')
    # The contract is the only fixture mode; package expectations without it are refused below.
    $contractRequested = $fixtureRequested
    if ($fixtureRequested) {
      $requiredFixtureParameters = @('FixtureContractPath', 'ExpectedSourceDatabaseName', 'ExpectedPackageName', 'ExpectedPackageVersion')
      foreach ($fixtureParameter in $requiredFixtureParameters) {
        $fixtureValue = $PSBoundParameters[$fixtureParameter]
        if (-not $PSBoundParameters.ContainsKey($fixtureParameter) -or $fixtureValue -isnot [string] -or
            [string]::IsNullOrWhiteSpace($fixtureValue) -or
            -not [string]::Equals($fixtureValue, $fixtureValue.Trim(), [StringComparison]::Ordinal)) {
          throw "Fixture rehearsal requires explicit nonempty trim-exact '$fixtureParameter'."
        }
      }
      if ($contractRequested) {
        if (-not [IO.Path]::IsPathFullyQualified($FixtureContractPath)) {
          throw 'Contract rehearsal requires an absolute FixtureContractPath.'
        }
        # Bind the sibling private sources when absent or module-backed; no installed fallback.
        foreach ($contractSource in @('Get-FlywayMigrationChecksum', 'Read-RehearsalBoundaryContract')) {
          $contractSourceFile = Join-Path $moduleRoot "private/$contractSource.ps1"
          if (Test-PackageRehearsalSiblingSourceNeeded -Name $contractSource -File $contractSourceFile) { . $contractSourceFile }
          $null = Get-Command $contractSource -CommandType Function -ErrorAction Stop
        }
      }
    }
  }

  process {
    $ownedExpanded  = $false
    $expandedPath   = $null

    # Expand nupkg if needed
    if ($PSCmdlet.ParameterSetName -eq 'NupkgPath') {
      if (-not (Test-Path $NupkgPath)) {
        $PSCmdlet.ThrowTerminatingError(
          [System.Management.Automation.ErrorRecord]::new(
            [System.IO.FileNotFoundException]::new("nupkg not found: '$NupkgPath'"),
            'NupkgNotFound',
            [System.Management.Automation.ErrorCategory]::ObjectNotFound,
            $NupkgPath
          )
        )
      }
      Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Debug `
        -Message "Expanding '$NupkgPath'" -Tag 'Rehearsal'
      $expandParameters = @{ NupkgPath = $NupkgPath }
      if ($PSBoundParameters.ContainsKey('StagingRoot')) {
        # Expand under the same staging root the clone uses, so SQL Server can read the package files.
        $resolvedStagingRoot = Resolve-DatabasePackageStagingRoot -StagingRoot $StagingRoot
        $expandParameters['DestinationPath'] = Join-Path $resolvedStagingRoot "dbpkg-expand-$([guid]::NewGuid().ToString('N'))"
      }
      $expandedPath  = Expand-DatabaseChangePackage @expandParameters
      $ownedExpanded = $true
    } else {
      $expandedPath = $PackagePath
    }

    try {
      # Read manifest to derive Application name if not supplied
      $manifest = Get-DatabasePackageManifest -PackagePath $expandedPath

      if ($fixtureRequested) {
        foreach ($identityField in @('dbChangeUnit', 'appVersion')) {
          if ($null -eq $manifest -or $manifest.PSObject.Properties.Name -notcontains $identityField) {
            throw "Fixture package manifest is missing '$identityField'."
          }
          $identityValue = $manifest.$identityField
          if ($identityValue -isnot [string] -or [string]::IsNullOrWhiteSpace($identityValue) -or
              -not [string]::Equals($identityValue, $identityValue.Trim(), [StringComparison]::Ordinal)) {
            throw "Fixture package manifest '$identityField' must be an actual nonempty trim-exact string."
          }
        }
        if (-not [string]::Equals($manifest.dbChangeUnit, $ExpectedPackageName, [StringComparison]::Ordinal) -or
            -not [string]::Equals($manifest.appVersion, $ExpectedPackageVersion, [StringComparison]::Ordinal)) {
          throw 'Fixture package manifest identity does not match the explicit expectations.'
        }
      }

      if ($contractRequested) {
        # Contract mode: the manifest must be exactly the contract's migrations through a boundary,
        # the package files must carry the pinned Flyway checksums, and the declared target must
        # be the contract head. No migration boundary is a literal here.
        $manifestMigrationNames = @($manifest.files | Where-Object kind -CEQ 'migration' | ForEach-Object { [IO.Path]::GetFileName([string]$_.path) })
        if ($manifestMigrationNames.Count -eq 0) { throw 'Contract rehearsal requires manifest migration entries.' }
        $contractMigrationsPath = [IO.Path]::GetFullPath((Join-Path $expandedPath 'db\migrations'))
        $boundaryContract = Read-RehearsalBoundaryContract -Path $FixtureContractPath -MigrationNames $manifestMigrationNames `
          -MigrationsPath $contractMigrationsPath -ErrorAction Stop
        if ($boundaryContract.PackageId -cne $ExpectedPackageName -or $boundaryContract.SourceDatabaseName -cne $ExpectedSourceDatabaseName) {
          throw 'Contract rehearsal package or source catalog does not match the rehearsal boundary contract.'
        }
        if ($manifest.PSObject.Properties.Name -notcontains 'flywayTargetVersion' -or
            [string]$manifest.flywayTargetVersion -cne $boundaryContract.TargetVersion) {
          throw 'Selected fixture rehearsal does not support this manifest migration boundary.'
        }
      }

      $appName = $Application
      if ([string]::IsNullOrWhiteSpace($appName)) {
        $appName = if ($manifest.PSObject.Properties.Name -contains 'dbChangeUnit') {
          ([string]$manifest.dbChangeUnit -replace '\.Database$', '')
        } else {
          [System.IO.Path]::GetFileName($expandedPath)
        }
      }

      Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Debug `
        -Message "Starting rehearsal for Application='$appName' BuildId='$BuildId'" -Tag 'Rehearsal'

      if ($PSCmdlet.ShouldProcess("$appName (BuildId=$BuildId)", 'Run Flyway rehearsal')) {
        $packageMigrationsPath = Join-Path $expandedPath 'db\migrations'
        $packageDataPath = Join-Path $expandedPath 'db\seeds'
        $packageFlywayTomlPath = Join-Path $expandedPath 'flyway.toml'
        # A zip cannot hold an empty folder, so a package with no seed files has no db/seeds.
        # Only in a folder this cmdlet expanded (disposable), and only when the manifest lists
        # no seed files, stand in an empty db\seeds. A caller-owned folder, or a manifest that
        # lists seeds, keeps the hard failure below. The package bytes are never changed.
        if ($ownedExpanded -and -not (Test-Path -LiteralPath $packageDataPath)) {
          $manifestSeedEntries = @($manifest.files | Where-Object {
              $null -ne $_ -and ([string]$_.kind -ceq 'seed' -or ([string]$_.path).Replace('\', '/').StartsWith('db/seeds/', [StringComparison]::OrdinalIgnoreCase))
            })
          if ($manifestSeedEntries.Count -eq 0) {
            New-Item -ItemType Directory -Path $packageDataPath -Force | Out-Null
            Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Important `
              -Message "Package has no seed files; created empty '$packageDataPath' in the disposable expanded folder." -Tag 'Rehearsal'
          }
        }
        foreach ($requiredPath in @($packageMigrationsPath, $packageDataPath, $packageFlywayTomlPath)) {
          if (-not (Test-Path -LiteralPath $requiredPath)) {
            throw "Database package is not deployable: required path '$requiredPath' is missing."
          }
        }

        $rehearsalParams = @{
          Application                 = $appName
          BuildId                    = $BuildId
          SourceDatabaseName          = $appName
          BundlePath                 = $expandedPath
          FlywayBasePath             = $expandedPath
          FlywaySqlMigrationsPath    = $packageMigrationsPath
          FlywayDataPath             = $packageDataPath
          FlywayTomlPath             = $packageFlywayTomlPath
        }
        if (-not [string]::IsNullOrWhiteSpace($RehearsalDb))        { $rehearsalParams['RehearsalDb']        = $RehearsalDb }
        if (-not [string]::IsNullOrWhiteSpace($DBConnectionStringSecretName)) {
          $rehearsalParams['DBConnectionStringSecretName'] = $DBConnectionStringSecretName
        }
        else {
          $rehearsalParams['SqlInstance'] = $SqlInstance
          $rehearsalParams['DatabaseHost'] = $DatabaseHost
        }
        if (-not [string]::IsNullOrWhiteSpace($LogPath))             { $rehearsalParams['LogPath']             = $LogPath }

        if ($PSBoundParameters.ContainsKey('FlywayAdditionalArgs')) { $rehearsalParams['FlywayAdditionalArgs'] = $FlywayAdditionalArgs }
        if ($PSBoundParameters.ContainsKey('ExpectedSourceDatabaseName')) { $rehearsalParams['ExpectedSourceDatabaseName'] = $ExpectedSourceDatabaseName }
        if ($PSBoundParameters.ContainsKey('StagingRoot')) { $rehearsalParams['StagingRoot'] = $StagingRoot }
        if ($fixtureRequested) {
          $rehearsalParams['FixtureContractPath'] = $FixtureContractPath
          if ($AllowCodeOutsideContractWorktree) { $rehearsalParams['AllowCodeOutsideContractWorktree'] = $true }
          $rehearsalParams['PackageName'] = $manifest.dbChangeUnit
          $rehearsalParams['PackageVersion'] = $manifest.appVersion
        }

        $rehearsalStarted = [datetime]::UtcNow
        $result = Invoke-FlywayRehearsal @rehearsalParams
        $elapsedSeconds = ([datetime]::UtcNow - $rehearsalStarted).TotalSeconds
        $validateOutput = if ($result.PSObject.Properties.Name -contains 'ValidateOutput') {
          $result.ValidateOutput
        }
        else {
          $null
        }
        $migrateOutput = if ($result.PSObject.Properties.Name -contains 'MigrateOutput') {
          $result.MigrateOutput
        }
        elseif ($result.PSObject.Properties.Name -contains 'FlywayResult') {
          $result.FlywayResult
        }
        else {
          $null
        }
        if ($result.PSObject.Properties.Name -contains 'ElapsedSeconds') {
          $elapsedSeconds = [double]$result.ElapsedSeconds
        }

        $output = [PSCustomObject]@{
          Success        = $result.Success
          PackagePath    = $expandedPath
          ValidateOutput = $validateOutput
          MigrateOutput  = $migrateOutput
          ElapsedSeconds = $elapsedSeconds
        }

        Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Debug `
          -Message "Rehearsal complete: Success=$($output.Success)  Elapsed=$($output.ElapsedSeconds)s" -Tag 'Rehearsal'

        Write-Output $output
      }
    } finally {
      if ($ownedExpanded -and $expandedPath -and (Test-Path $expandedPath)) {
        Remove-Item -Recurse -Force $expandedPath -ErrorAction SilentlyContinue
      }
    }
  }

  end {
    Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Debug -Message "Exiting $fn" -Tag 'Trace'
  }
}
