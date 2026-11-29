<#
.SYNOPSIS
  Drives a single BuildMaster stage of a database change package 5-tier pipeline.

.DESCRIPTION
  Eponymous entry-point script for the database change package pipeline.
  Mirrors the C# package runner pattern (Invoke-CSharpPackageBuildMasterStage):
  the OtterScript plan stays tiny and this script owns stage/context branching,
  per-tier idempotent completion markers, run-context JSON, ProGet API-key
  resolution, ceiling-clamp enforcement, and the publish/promote loop.

  For Experimental the script calls Get-DatabasePackageBuildContext to resolve
  the canonical Database/<App>/ source folder, then calls
  New-DatabaseChangePackage to produce the .nupkg and
  Publish-DatabaseChangePackageToProGet to push it to the
  database-experimental feed. It then rehearses that exact immutable package
  against a backup/restore clone before applying it to Experimental.

  For Development/Integration/QA/Production it promotes the captured immutable
  version from the previous tier's feed to the destination feed via
  Promote-DatabaseChangePackage with feed-direction enforcement and ceiling
  policy. Completion markers make reruns within a single BuildMaster build id
  idempotent.

  Designed to be invoked from an OtterScript plan via 'Exec pwsh -File'.

.PARAMETER BuildToolingModulePath
  Path to the ATAP.Utilities.BuildTooling.PowerShell module manifest or folder.

.PARAMETER SourcePath
  Working copy / repository root. _generated/buildmaster lives beneath this.

.PARAMETER BuildMasterBuildId
  BuildMaster build id used as the per-build run-context folder name.

.PARAMETER BuildNumber
  Optional BuildMaster build number for traceability.

.PARAMETER ExecutionId
  Optional BuildMaster execution identifier for traceability.

.PARAMETER ApplicationName
  The BuildMaster application name, e.g. ATAPUtilitiesDatabase.

.PARAMETER DatabaseApplication
  The source application name used to locate Database/<DatabaseApplication>/.
  E.g. 'ATAPUtilities' or 'AceCommander'.

.PARAMETER DatabaseStream
  Optional database stream name. Empty for a single-stream package id
  '<DatabaseApplication>.Database'. When supplied, the package id becomes
  '<DatabaseApplication>.<DatabaseStream>.Database'.

.PARAMETER Branch
  Optional source-branch label.

.PARAMETER Stage
  BuildMaster pipeline stage name; one of Experimental, Development,
  Integration, QA, Production.

.PARAMETER ProGetUrl
  Base URL of the ProGet server hosting the database feeds.

.PARAMETER ExperimentalFeed
.PARAMETER DevelopmentFeed
.PARAMETER IntegrationFeed
.PARAMETER QAFeed
.PARAMETER ProductionFeed
  Database feed names per tier.

.PARAMETER ExperimentalDatabaseDBConnectionStringSecretName
.PARAMETER DevelopmentDatabaseDBConnectionStringSecretName
.PARAMETER IntegrationDatabaseDBConnectionStringSecretName
.PARAMETER QADatabaseDBConnectionStringSecretName
.PARAMETER ProductionDatabaseDBConnectionStringSecretName
  Per-tier Bitwarden secret names whose values are SQL connection strings for
  that tier's database. Supplied by the BuildMaster Application as variables
  (see SprintInfrastructure-Naming.md section 4, e.g.
  'dbConnectionString-ATAPUtilities-localhost-Integration'). When a tier's
  secret name is supplied, the runner enforces a Flyway rehearsal before
  promoting into that tier and applies the package to that tier's real
  database after the stage's promotion/publish. The secret value is never
  accepted as a parameter and never echoed; Invoke-FlywayRehearsal /
  Invoke-Flyway resolve it from Bitwarden by name.

.PARAMETER ExperimentalDatabaseDeploymentSqlInstance
.PARAMETER DevelopmentDatabaseDeploymentSqlInstance
.PARAMETER IntegrationDatabaseDeploymentSqlInstance
.PARAMETER QADatabaseDeploymentSqlInstance
.PARAMETER ProductionDatabaseDeploymentSqlInstance
.PARAMETER DatabaseDeploymentExpectedHostName
.PARAMETER DatabaseDeploymentServiceAccount
.PARAMETER DatabaseDeploymentExpectedAccountSid
.PARAMETER DatabaseDeploymentAllowedInstanceNames
.PARAMETER DatabaseDeploymentApprovedDatabaseNames
  Fail-closed deployment-principal audit policy. The five SQL-instance values
  are explicit Server\Instance targets selected by the current pipeline stage.
  The account and SID identify
  the local BuildMaster service identity. Allowed instances and approved
  package-target databases are semicolon-delimited exact names. The runner
  audits the current target before any package publish, promotion, or apply;
  it does not grant permissions.

.PARAMETER SkipRehearsal
  Bypasses the rehearsal-before-promotion gate even when a tier connection
  secret name is supplied. Intended for disaster recovery and audited manual
  promotions only; logged as a warning. Experimental rejects this switch
  because its exact-package rehearsal is mandatory before apply.

.PARAMETER BlockOnDatabaseUnitTestFailure
  Experimental only. Before building the package, the stage runs the offline Database Unit test suite
  (tests/ATAP.Utilities.Database.Tests/Unit, -ExcludeTag RequiresSql) in a child pwsh. Gate G-T is an open
  operator decision, so by default a failed suite is WARN-ONLY (logged and traced; the stage continues).
  With this switch a failed suite blocks the stage before any build or publish. The 5-Stage .otter plan does
  not pass it, so BuildMaster runs warn-only until the operator decides G-T.

.PARAMETER SkipApply
  Retained for caller compatibility but rejected by the stage preflight.
  A ProGet tier cannot pass unless the exact package is applied to its
  corresponding database.

.OUTPUTS
  None. Side effects: New-DatabaseChangePackage, ProGet publish/promote,
  exact-package Flyway rehearsal before Experimental apply and before each
  later-tier promotion, apply/migrate against the tier database, run-context JSON / state
  files / completion markers under
  _generated/buildmaster/<BuildMasterBuildId>.

.EXAMPLE
  pwsh -File Invoke-DatabasePackageBuildMasterStage.ps1 `
    -BuildToolingModulePath C:\src\repo\src\ATAP.Utilities.BuildTooling.PowerShell\ATAP.Utilities.BuildTooling.PowerShell.psd1 `
    -SourcePath C:\src\repo `
    -BuildMasterBuildId 12345 `
    -ApplicationName ATAPUtilitiesDatabase `
    -DatabaseApplication ATAPUtilities `
    -DatabaseStream '' `
    -Stage Experimental `
    -ProGetUrl https://utat022:50000

.NOTES
  AI assisted using Powershell.instructions.md as guidelines.
  Task: TASKS_V4-DBA2.md DBA2-T03 / V4-E08.

.LINK
  BuildMasterRunContext.Common.ps1

.LINK
  Invoke-CSharpPackageBuildMasterStage.ps1
#>

#Requires -Version 7.0
[CmdletBinding(SupportsShouldProcess, ConfirmImpact = 'Medium')]
param(
  [Parameter(Mandatory)]
  [ValidateNotNullOrEmpty()]
  [string]$BuildToolingModulePath,

  [Parameter(Mandatory)]
  [ValidateNotNullOrEmpty()]
  [string]$SourcePath,

  [Parameter(Mandatory)]
  [ValidateNotNullOrEmpty()]
  [string]$BuildMasterBuildId,

  [AllowEmptyString()]
  [string]$BuildNumber = '',

  [AllowEmptyString()]
  [string]$ExecutionId = '',

  [Parameter(Mandatory)]
  [ValidateNotNullOrEmpty()]
  [string]$ApplicationName,

  [Parameter(Mandatory)]
  [ValidateNotNullOrEmpty()]
  [string]$DatabaseApplication,

  [AllowEmptyString()]
  [string]$DatabaseStream = '',

  [AllowEmptyString()]
  [string]$ExcludedMigrationFileNames = '',

  [AllowEmptyString()]
  [string]$Branch = '',

  [Parameter(Mandatory)]
  [ValidateSet('Experimental', 'Development', 'Integration', 'QA', 'Production')]
  [string]$Stage,

  [Parameter(Mandatory)]
  [ValidateNotNullOrEmpty()]
  [string]$ProGetUrl,

  [ValidateNotNullOrEmpty()]
  [string]$ProGetApiKeySecretName = 'ProGet.BuildMaster.API.Key',

  [string]$ExperimentalFeed = 'database-experimental',
  [string]$DevelopmentFeed = 'database-development',
  [string]$IntegrationFeed = 'database-integration',
  [string]$QAFeed = 'database-qa',
  [string]$ProductionFeed = 'database-stable',

  [AllowEmptyString()]
  [string]$ExperimentalDatabaseDBConnectionStringSecretName = '',

  [AllowEmptyString()]
  [string]$DevelopmentDatabaseDBConnectionStringSecretName = '',

  [AllowEmptyString()]
  [string]$IntegrationDatabaseDBConnectionStringSecretName = '',

  [AllowEmptyString()]
  [string]$QADatabaseDBConnectionStringSecretName = '',

  [AllowEmptyString()]
  [string]$ProductionDatabaseDBConnectionStringSecretName = '',

  [AllowEmptyString()]
  [string]$ExperimentalDatabaseDeploymentSqlInstance = '',

  [AllowEmptyString()]
  [string]$DevelopmentDatabaseDeploymentSqlInstance = '',

  [AllowEmptyString()]
  [string]$IntegrationDatabaseDeploymentSqlInstance = '',

  [AllowEmptyString()]
  [string]$QADatabaseDeploymentSqlInstance = '',

  [AllowEmptyString()]
  [string]$ProductionDatabaseDeploymentSqlInstance = '',

  [AllowEmptyString()]
  [string]$DatabaseDeploymentExpectedHostName = '',

  [AllowEmptyString()]
  [string]$DatabaseDeploymentServiceAccount = '',

  [AllowEmptyString()]
  [string]$DatabaseDeploymentExpectedAccountSid = '',

  [AllowEmptyString()]
  [string]$DatabaseDeploymentAllowedInstanceNames = '',

  [AllowEmptyString()]
  [string]$DatabaseDeploymentApprovedDatabaseNames = '',

  [ValidateSet('Normal','Capture','Resume')]
  [string]$LFReleasePhase = 'Normal',
  [AllowEmptyString()][string]$LFReleaseApprovalPath = '',
  [AllowEmptyString()][string]$LFReleaseApprovalSha256 = '',

  [switch]$SkipRehearsal,

  [switch]$BlockOnDatabaseUnitTestFailure,

  [switch]$SkipApply
)

$ErrorActionPreference = 'Stop'
# BuildMaster invokes this runner non-interactively via 'pwsh -NoProfile -File'.
# A High-impact ShouldProcess would otherwise block the pipeline waiting for a
# confirmation that can never be answered. Suppress confirmation here; the
# rehearsal/apply gates still fail loud (throw) on real errors, which is the
# safety mechanism that matters for an unattended pipeline.
$ConfirmPreference = 'None'

if (-not (Get-Command -Name Write-PSFMessage -CommandType Function, Cmdlet -ErrorAction SilentlyContinue)) {
  function Write-PSFMessage {
    param(
      [string]$FunctionName,
      [string]$ModuleName,
      [string]$Level,
      [string]$Message,
      [string[]]$Tag
    )
    if ($Level -in @('Important', 'Warning', 'Error')) {
      Write-Output "$Level [$FunctionName] $Message"
    }
  }
}

. (Join-Path -Path $PSScriptRoot -ChildPath 'BuildMasterRunContext.Common.ps1')
Initialize-LocalHostSettings -SourcePath $SourcePath

function Get-DatabaseFeedForTier {
  <#
  .SYNOPSIS
    Returns the canonical database-* feed name for a tier.
  .NOTES
    AI assisted using Powershell.instructions.md as guidelines
  #>
  [CmdletBinding()]
  [OutputType([string])]
  param(
    [Parameter(Mandatory)]
    [ValidateSet('Experimental', 'Development', 'Integration', 'QA', 'Production')]
    [string]$Tier,
    [Parameter(Mandatory)][string]$ExperimentalFeed,
    [Parameter(Mandatory)][string]$DevelopmentFeed,
    [Parameter(Mandatory)][string]$IntegrationFeed,
    [Parameter(Mandatory)][string]$QAFeed,
    [Parameter(Mandatory)][string]$ProductionFeed
  )

  BEGIN {
    $fn = 'Get-DatabaseFeedForTier'
    $mn = 'ATAP.Utilities.BuildTooling.BuildMaster'
    Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Debug -Message "Starting $fn (Tier='$Tier')"
  }

  PROCESS {
    switch ($Tier) {
      'Experimental' { return $ExperimentalFeed }
      'Development'  { return $DevelopmentFeed }
      'Integration'  { return $IntegrationFeed }
      'QA'           { return $QAFeed }
      'Production'   { return $ProductionFeed }
    }
  }

  END {
    Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Debug -Message "Finished $fn"
  }
}

function Get-DatabasePackageStageCompletionMarkerPath {
  <#
  .SYNOPSIS
    Returns the per-package, per-tier completion marker file path for a database package.
  .NOTES
    AI assisted using Powershell.instructions.md as guidelines
  #>
  [CmdletBinding()]
  [OutputType([string])]
  param(
    [Parameter(Mandatory)][ValidateNotNullOrEmpty()][string]$ContextDirectory,
    [Parameter(Mandatory)][ValidateNotNullOrEmpty()][string]$DatabasePackageId,
    [Parameter(Mandatory)][ValidateNotNullOrEmpty()][string]$Tier
  )

  BEGIN {
    $fn = 'Get-DatabasePackageStageCompletionMarkerPath'
    $mn = 'ATAP.Utilities.BuildTooling.BuildMaster'
    Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Debug -Message "Starting $fn"
  }

  PROCESS {
    return (Join-Path -Path $ContextDirectory -ChildPath "$DatabasePackageId.$Tier.completed.tmp")
  }

  END {
    Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Debug -Message "Finished $fn"
  }
}

function Set-DatabasePackageStageCompleted {
  <#
  .SYNOPSIS
    Writes a completion marker JSON for a given database package/tier/version.
  .NOTES
    AI assisted using Powershell.instructions.md as guidelines
  #>
  [CmdletBinding(SupportsShouldProcess, ConfirmImpact = 'Low')]
  param(
    [Parameter(Mandatory)][ValidateNotNullOrEmpty()][string]$ContextDirectory,
    [Parameter(Mandatory)][ValidateNotNullOrEmpty()][string]$DatabasePackageId,
    [Parameter(Mandatory)][ValidateNotNullOrEmpty()][string]$Tier,
    [Parameter(Mandatory)][ValidateNotNullOrEmpty()][string]$PackageVersion
  )

  BEGIN {
    $fn = 'Set-DatabasePackageStageCompleted'
    $mn = 'ATAP.Utilities.BuildTooling.BuildMaster'
    Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Verbose -Message "Starting $fn (Tier='$Tier'; Version='$PackageVersion')"
  }

  PROCESS {
    $markerPath = Get-DatabasePackageStageCompletionMarkerPath -ContextDirectory $ContextDirectory -DatabasePackageId $DatabasePackageId -Tier $Tier
    $payload = [ordered]@{
      Tier              = $Tier
      DatabasePackageId = $DatabasePackageId
      PackageVersion    = $PackageVersion
      CompletedUtc      = [datetime]::UtcNow.ToString('o')
    }
    if ($PSCmdlet.ShouldProcess($markerPath, 'Write stage completion marker')) {
      $payload | ConvertTo-Json -Depth 4 | Set-Content -LiteralPath $markerPath -Encoding utf8
    }
  }

  END {
    Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Debug -Message "Finished $fn"
  }
}

function Test-DatabasePackageStageCompleted {
  <#
  .SYNOPSIS
    Returns $true if the completion marker for a database package/tier exists.
  .NOTES
    AI assisted using Powershell.instructions.md as guidelines
  #>
  [CmdletBinding()]
  [OutputType([bool])]
  param(
    [Parameter(Mandatory)][ValidateNotNullOrEmpty()][string]$ContextDirectory,
    [Parameter(Mandatory)][ValidateNotNullOrEmpty()][string]$DatabasePackageId,
    [Parameter(Mandatory)][ValidateNotNullOrEmpty()][string]$Tier
  )

  BEGIN {
    $fn = 'Test-DatabasePackageStageCompleted'
    $mn = 'ATAP.Utilities.BuildTooling.BuildMaster'
    Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Debug -Message "Starting $fn"
  }

  PROCESS {
    $markerPath = Get-DatabasePackageStageCompletionMarkerPath -ContextDirectory $ContextDirectory -DatabasePackageId $DatabasePackageId -Tier $Tier
    return (Test-Path -LiteralPath $markerPath -PathType Leaf)
  }

  END {
    Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Debug -Message "Finished $fn"
  }
}

function Get-PreviousDatabaseTier {
  <#
  .SYNOPSIS
    Returns the tier immediately preceding $Tier in the canonical tier order.
  .NOTES
    AI assisted using Powershell.instructions.md as guidelines
  #>
  [CmdletBinding()]
  [OutputType([string])]
  param(
    [Parameter(Mandatory)]
    [ValidateSet('Development', 'Integration', 'QA', 'Production')]
    [string]$Tier
  )

  BEGIN {
    $fn = 'Get-PreviousDatabaseTier'
    $mn = 'ATAP.Utilities.BuildTooling.BuildMaster'
    Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Debug -Message "Starting $fn (Tier='$Tier')"
  }

  PROCESS {
    $tierOrder = @('Experimental', 'Development', 'Integration', 'QA', 'Production')
    $tierIndex = $tierOrder.IndexOf($Tier)
    if ($tierIndex -le 0) {
      throw "Database tier '$Tier' does not have a previous promotion tier."
    }
    return $tierOrder[$tierIndex - 1]
  }

  END {
    Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Debug -Message "Finished $fn"
  }
}

function Add-DatabasePackagePublishTrace {
  <#
  .SYNOPSIS
    Appends a UTC-timestamped line to a per-tier publish/promote trace file.
  .NOTES
    AI assisted using Powershell.instructions.md as guidelines
  #>
  [CmdletBinding()]
  param(
    [Parameter(Mandatory)][ValidateNotNullOrEmpty()][string]$Path,
    [Parameter(Mandatory)][ValidateNotNullOrEmpty()][string]$Message
  )

  BEGIN {
    $fn = 'Add-DatabasePackagePublishTrace'
    $mn = 'ATAP.Utilities.BuildTooling.BuildMaster'
    Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Debug -Message "Starting $fn"
  }

  PROCESS {
    $line = '{0:u} {1}' -f [datetime]::UtcNow, $Message
    Add-Content -LiteralPath $Path -Value $line -Encoding utf8
  }

  END {
    Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Debug -Message "Finished $fn"
  }
}

function Get-DatabaseTierEnvironment {
  <#
  .SYNOPSIS
    Maps a BuildMaster pipeline stage/tier name to the Flyway Environment name
    that Invoke-Flyway / Invoke-FlywayRehearsal understand.
  .DESCRIPTION
    The Flyway wrapper accepts only Production, Testing, Development, and
    Experimental as Environment values. The pipeline's QA and Integration
    tiers both map to the 'Testing' Flyway environment; Production maps to
    'Production'; Development and Experimental map to themselves.
  .NOTES
    AI assisted using Powershell.instructions.md as guidelines
  #>
  [CmdletBinding()]
  [OutputType([string])]
  param(
    [Parameter(Mandatory)]
    [ValidateSet('Experimental', 'Development', 'Integration', 'QA', 'Production')]
    [string]$Tier
  )

  BEGIN {
    $fn = 'Get-DatabaseTierEnvironment'
    $mn = 'ATAP.Utilities.BuildTooling.BuildMaster'
    Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Debug -Message "Starting $fn (Tier='$Tier')"
  }

  PROCESS {
    switch ($Tier) {
      'Experimental' { return 'Experimental' }
      'Development'  { return 'Development' }
      'Integration'  { return 'Testing' }
      'QA'           { return 'Testing' }
      'Production'   { return 'Production' }
    }
  }

  END {
    Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Debug -Message "Finished $fn"
  }
}

function Resolve-DatabaseTierConnectionSecretName {
  <#
  .SYNOPSIS
    Returns the Bitwarden connection-string secret name configured for a tier,
    or an empty string when the tier has no secret name configured.
  .NOTES
    AI assisted using Powershell.instructions.md as guidelines
  #>
  [CmdletBinding()]
  [OutputType([string])]
  param(
    [Parameter(Mandatory)]
    [ValidateSet('Experimental', 'Development', 'Integration', 'QA', 'Production')]
    [string]$Tier,
    [AllowEmptyString()][string]$ExperimentalSecretName = '',
    [AllowEmptyString()][string]$DevelopmentSecretName = '',
    [AllowEmptyString()][string]$IntegrationSecretName = '',
    [AllowEmptyString()][string]$QASecretName = '',
    [AllowEmptyString()][string]$ProductionSecretName = ''
  )

  BEGIN {
    $fn = 'Resolve-DatabaseTierConnectionSecretName'
    $mn = 'ATAP.Utilities.BuildTooling.BuildMaster'
    Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Debug -Message "Starting $fn (Tier='$Tier')"
  }

  PROCESS {
    $name = switch ($Tier) {
      'Experimental' { $ExperimentalSecretName }
      'Development'  { $DevelopmentSecretName }
      'Integration'  { $IntegrationSecretName }
      'QA'           { $QASecretName }
      'Production'   { $ProductionSecretName }
    }
    if ([string]::IsNullOrWhiteSpace($name)) { return '' }
    return $name.Trim()
  }

  END {
    Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Debug -Message "Finished $fn"
  }
}

function Get-DatabasePackageApplyMarkerPath {
  <#
  .SYNOPSIS
    Returns the per-package, per-tier apply completion marker path.
  .NOTES
    AI assisted using Powershell.instructions.md as guidelines
  #>
  [CmdletBinding()]
  [OutputType([string])]
  param(
    [Parameter(Mandatory)][ValidateNotNullOrEmpty()][string]$ContextDirectory,
    [Parameter(Mandatory)][ValidateNotNullOrEmpty()][string]$DatabasePackageId,
    [Parameter(Mandatory)][ValidateNotNullOrEmpty()][string]$Tier
  )

  BEGIN {
    $fn = 'Get-DatabasePackageApplyMarkerPath'
    $mn = 'ATAP.Utilities.BuildTooling.BuildMaster'
    Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Debug -Message "Starting $fn"
  }

  PROCESS {
    return (Join-Path -Path $ContextDirectory -ChildPath "$DatabasePackageId.$Tier.applied.tmp")
  }

  END {
    Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Debug -Message "Finished $fn"
  }
}

function Resolve-DatabaseTierDeploymentSqlInstance {
  [CmdletBinding()]
  param(
    [Parameter(Mandatory)]
    [ValidateSet('Experimental', 'Development', 'Integration', 'QA', 'Production')]
    [string]$Tier,

    [AllowEmptyString()][string]$ExperimentalSqlInstance = '',
    [AllowEmptyString()][string]$DevelopmentSqlInstance = '',
    [AllowEmptyString()][string]$IntegrationSqlInstance = '',
    [AllowEmptyString()][string]$QASqlInstance = '',
    [AllowEmptyString()][string]$ProductionSqlInstance = ''
  )

  switch ($Tier) {
    'Experimental' { return $ExperimentalSqlInstance }
    'Development'  { return $DevelopmentSqlInstance }
    'Integration'  { return $IntegrationSqlInstance }
    'QA'           { return $QASqlInstance }
    'Production'   { return $ProductionSqlInstance }
  }
}

function Assert-DatabasePackageDeploymentPrincipal {
  <#
  .SYNOPSIS
    Fails closed unless the BuildMaster identity has the approved database role.
  .DESCRIPTION
    Audits one explicit tier instance and the current package-target database.
    The audit is read-only and deliberately does not repair permissions during
    a deployment. Remediation is an independently authorized operator action.
  #>
  [CmdletBinding()]
  [OutputType([PSCustomObject])]
  param(
    [Parameter(Mandatory)][ValidateNotNullOrEmpty()][string]$SqlInstance,
    [Parameter(Mandatory)][ValidateNotNullOrEmpty()][string]$ExpectedHostName,
    [Parameter(Mandatory)][ValidateNotNullOrEmpty()][string]$ServiceAccount,
    [Parameter(Mandatory)][ValidateNotNullOrEmpty()][string]$ExpectedAccountSid,
    [Parameter(Mandatory)][ValidateNotNullOrEmpty()][string[]]$AllowedInstanceName,
    [Parameter(Mandatory)][ValidateNotNullOrEmpty()][string[]]$ApprovedDatabaseName,
    [Parameter(Mandatory)][ValidateNotNullOrEmpty()][string]$DatabaseApplication
  )

  BEGIN {
    $fn = 'Assert-DatabasePackageDeploymentPrincipal'
    $mn = 'ATAP.Utilities.BuildTooling.BuildMaster'
    Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Verbose `
      -Message "Auditing BuildMaster database deployment principal for '$SqlInstance/$DatabaseApplication'."
  }

  PROCESS {
    if ($DatabaseApplication -notin $ApprovedDatabaseName) {
      throw "Database package target '$DatabaseApplication' is not explicitly admitted by DatabaseDeploymentApprovedDatabaseNames."
    }

    $auditRows = @(Get-SqlServiceLoginGrantTarget `
        -SqlInstance $SqlInstance `
        -ExpectedHostName $ExpectedHostName `
        -ServiceAccount $ServiceAccount `
        -ExpectedAccountSid $ExpectedAccountSid `
        -AllowedInstanceName $AllowedInstanceName `
        -ApprovedDatabaseName $ApprovedDatabaseName)
    $targetRows = @($auditRows | Where-Object { $_.DatabaseName -ceq $DatabaseApplication })
    if ($targetRows.Count -ne 1) {
      throw "BuildMaster deployment-principal audit returned $($targetRows.Count) rows for approved target '$DatabaseApplication' on '$SqlInstance'; expected exactly one."
    }

    $target = $targetRows[0]
    if (-not [bool]$target.Include -or -not [bool]$target.IsCompliant) {
      $detail = @($target.ExclusionReason, $target.DriftReason) |
        Where-Object { -not [string]::IsNullOrWhiteSpace([string]$_) }
      throw "BuildMaster deployment-principal audit FAILED for '$DatabaseApplication' on '$SqlInstance': $($detail -join '; '). Package publication, promotion, and apply are blocked."
    }

    Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Important `
      -Message "BuildMaster deployment-principal audit PASSED for '$DatabaseApplication' on '$SqlInstance'."
    return $target
  }
}

function Get-DatabasePackageExpectedCatalogParameters {
  [CmdletBinding()]
  param(
    [Parameter(Mandatory)][string]$DatabaseApplication,
    [Parameter(Mandatory)][string]$DatabasePackageId,
    [AllowEmptyString()][string]$DatabaseStream = '',
    [AllowNull()][object]$CapturedContext
  )
  # Validate every resume identity before deciding whether generic omission applies.
  if ($null -ne $CapturedContext) {
    foreach ($key in @('DatabaseApplication', 'DatabasePackageId', 'DatabaseStream')) {
      if ($CapturedContext.PSObject.Properties.Name -notcontains $key -or
          $CapturedContext.$key -isnot [string]) { throw 'Captured database identity is incomplete.' }
    }
    if ($CapturedContext.DatabaseApplication -ceq 'ATAPUtilities' -and
        $CapturedContext.DatabasePackageId -ceq 'ATAPUtilities.Database' -and
        $CapturedContext.DatabaseStream.Length -gt 0 -and
        [string]::IsNullOrWhiteSpace($CapturedContext.DatabaseStream)) {
      throw 'Captured database identity cannot use a whitespace-only stream.'
    }
  }
  if ($DatabaseApplication -ceq 'ATAPUtilities' -and $DatabasePackageId -ceq 'ATAPUtilities.Database' -and
      $DatabaseStream.Length -gt 0 -and [string]::IsNullOrWhiteSpace($DatabaseStream)) {
    throw 'Selected database identity cannot use a whitespace-only stream.'
  }
  $selected = $DatabaseApplication -ceq 'ATAPUtilities' -and
    $DatabasePackageId -ceq 'ATAPUtilities.Database' -and $DatabaseStream -ceq ''
  $capturedSelected = $null -ne $CapturedContext -and
    @('DatabaseApplication', 'DatabasePackageId', 'DatabaseStream' | Where-Object { $CapturedContext.PSObject.Properties.Name -notcontains $_ }).Count -eq 0 -and
    $CapturedContext.DatabaseApplication -ceq 'ATAPUtilities' -and
    $CapturedContext.DatabasePackageId -ceq 'ATAPUtilities.Database' -and
    $CapturedContext.DatabaseStream -is [string] -and $CapturedContext.DatabaseStream -ceq ''
  if (($selected -or $capturedSelected) -and $null -ne $CapturedContext) {
    if ($CapturedContext.DatabaseApplication -cne $DatabaseApplication -or
        $CapturedContext.DatabasePackageId -cne $DatabasePackageId -or
        $CapturedContext.DatabaseStream -cne $DatabaseStream) { throw 'Captured database identity changed.' }
  }
  if ($selected) { return @{ ExpectedDatabaseName = 'ATAPUtilities' } }
  return @{}
}

function Get-DatabasePackageFixtureRehearsalParameters {
  [CmdletBinding()]
  param([string]$SourcePath, [object]$ExpectedPackageName, [object]$ExpectedPackageVersion)
  begin {
    $fn = 'Get-DatabasePackageFixtureRehearsalParameters'
    $mn = 'ATAP.Utilities.BuildTooling.BuildMaster'
  }
  process {
    if ([string]::IsNullOrWhiteSpace($SourcePath) -or $SourcePath -cne $SourcePath.Trim() -or
        -not [IO.Path]::IsPathFullyQualified($SourcePath)) {
      throw 'Selected fixture rehearsal requires an absolute trim-exact SourcePath.'
    }
    if ($ExpectedPackageName -isnot [string] -or $ExpectedPackageName -cne 'ATAPUtilities.Database') {
      throw 'Selected fixture rehearsal requires the exact existing package identity.'
    }
    if ($ExpectedPackageVersion -isnot [string] -or [string]::IsNullOrWhiteSpace($ExpectedPackageVersion) -or
        $ExpectedPackageVersion -cne $ExpectedPackageVersion.Trim()) {
      throw 'Selected fixture rehearsal requires an actual nonempty trim-exact package version.'
    }
    return @{ SourcePath = $SourcePath; ExpectedPackageName = $ExpectedPackageName; ExpectedPackageVersion = $ExpectedPackageVersion }
  }
  end {}
}

function Invoke-DatabasePackageTierRehearsal {
  <#
  .SYNOPSIS
    Runs the package-aware Flyway rehearsal that must pass before a database
    package is applied to Experimental or promoted into a later tier.
  .DESCRIPTION
    Wraps Invoke-DatabasePackageRehearsal so the BuildMaster stage runner can
    enforce exact-package rehearsal in code. Throws when the rehearsal does
    not report Success, so the caller aborts before Experimental apply or
    later-tier promotion.
  .PARAMETER SourcePath
    Explicit source root for selected verifier paths and private definitions.
    Requires ExpectedDatabaseName and exact ExpectedPackageName/ExpectedPackageVersion.
  .PARAMETER ExpectedPackageName
    Exact existing package identity for selected fixture rehearsal only.
  .PARAMETER ExpectedPackageVersion
    Actual raw immutable version, validated before selected wrapper invocation.
  .OUTPUTS
    [PSCustomObject] the rehearsal result (Success/PackagePath/...).
  .NOTES
    AI assisted using Powershell.instructions.md as guidelines
  #>
  [CmdletBinding(SupportsShouldProcess, ConfirmImpact = 'Medium')]
  [OutputType([PSCustomObject])]
  param(
    [Parameter(Mandatory)][ValidateNotNullOrEmpty()][string]$NupkgPath,
    [Parameter(Mandatory)][ValidateNotNullOrEmpty()][string]$Application,
    [Parameter(Mandatory)][ValidateNotNullOrEmpty()][string]$Tier,
    [Parameter(Mandatory)][ValidateNotNullOrEmpty()][string]$BuildId,
    [Parameter(Mandatory)][ValidateNotNullOrEmpty()][string]$ConnectionStringSecretName,
    [AllowEmptyString()][string]$LogPath = '',
    [ValidateNotNullOrEmpty()][string]$ExpectedDatabaseName,
    [string]$SourcePath,
    [object]$ExpectedPackageName,
    [object]$ExpectedPackageVersion
  )

  BEGIN {
    $fn = 'Invoke-DatabasePackageTierRehearsal'
    $mn = 'ATAP.Utilities.BuildTooling.BuildMaster'
    Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Verbose -Message "Starting $fn (Tier='$Tier')"
    $fixtureParameters = @{}
    if (-not $PSBoundParameters.ContainsKey('ExpectedDatabaseName') -and
        ($PSBoundParameters.ContainsKey('SourcePath') -or $PSBoundParameters.ContainsKey('ExpectedPackageName') -or
         $PSBoundParameters.ContainsKey('ExpectedPackageVersion'))) {
      throw 'Fixture rehearsal metadata requires explicit ExpectedDatabaseName.'
    }
    if ($PSBoundParameters.ContainsKey('ExpectedDatabaseName')) {
      if ($ExpectedDatabaseName -cne 'ATAPUtilities' -or $Application -cne $ExpectedDatabaseName) {
        throw 'Expected rehearsal catalog does not match the selected application.'
      }
      $validatedFixture = Get-DatabasePackageFixtureRehearsalParameters -SourcePath $SourcePath `
        -ExpectedPackageName $ExpectedPackageName -ExpectedPackageVersion $ExpectedPackageVersion
      $fixtureParameters = @{
        FixtureContractPath = Join-Path $validatedFixture.SourcePath 'Database/Verify/RehearsalBoundaries.json'
        ExpectedPackageName = $validatedFixture.ExpectedPackageName
        ExpectedPackageVersion = $validatedFixture.ExpectedPackageVersion
      }
    }
  }

  PROCESS {
    if (-not (Test-Path -LiteralPath $NupkgPath -PathType Leaf)) {
      throw "Cannot rehearse '$Application' for tier '$Tier': package '$NupkgPath' not found."
    }

    $rehearsalParameters = @{
      NupkgPath                    = $NupkgPath
      Application                  = $Application
      BuildId                      = ('{0}-{1}' -f $BuildId, $Tier)
      DBConnectionStringSecretName = $ConnectionStringSecretName
    }
    if ($PSBoundParameters.ContainsKey('ExpectedDatabaseName')) {
      $rehearsalParameters.ExpectedSourceDatabaseName = $ExpectedDatabaseName
      $rehearsalParameters.FlywayAdditionalArgs = @('-defaultSchema=dbo', '-table=flyway_schema_history')
      foreach ($fixtureKey in $fixtureParameters.Keys) { $rehearsalParameters[$fixtureKey] = $fixtureParameters[$fixtureKey] }
    }
    if (-not [string]::IsNullOrWhiteSpace($LogPath)) {
      $rehearsalParameters['LogPath'] = $LogPath
    }

    if ($PSCmdlet.ShouldProcess("$Application ($Tier)", 'Invoke-DatabasePackageRehearsal')) {
      if ($PSBoundParameters.ContainsKey('ExpectedDatabaseName')) {
        $fixturePrivateRoot = Join-Path $SourcePath 'src/ATAP.Utilities.DatabaseManagement.Powershell/private'
        foreach ($fixtureSource in @(
            @{ File = 'DatabaseSqlConnection.Helpers.ps1'; Commands = @('Assert-DatabaseSqlConnectionIsOpen') }
            @{ File = 'DatabaseSqlCommand.Helpers.ps1'; Commands = @('New-DatabaseSqlCommand', 'Invoke-DatabaseSqlQuery') }
            # V6 rehearsal contract (schemaVersion 2) sources; the pre-V6 Login/Decrypt sequence was retired.
            @{ File = 'Get-FlywayMigrationChecksum.ps1'; Commands = @('Get-FlywayMigrationChecksum') }
            @{ File = 'Read-RehearsalBoundaryContract.ps1'; Commands = @('Read-RehearsalBoundaryContract') }
          )) {
          $fixtureSourcePath = Join-Path $fixturePrivateRoot $fixtureSource.File
          if (-not (Test-Path -LiteralPath $fixtureSourcePath -PathType Leaf)) { throw 'Selected fixture source helper is missing.' }
          $priorBindingErrorAction = $ErrorActionPreference
          try {
            $ErrorActionPreference = 'Stop'
            . $fixtureSourcePath
          } finally { $ErrorActionPreference = $priorBindingErrorAction }
          foreach ($fixtureCommandName in $fixtureSource.Commands) {
            $fixtureCommand = Get-Command $fixtureCommandName -CommandType Function -ErrorAction Stop
            if (-not [string]::Equals([IO.Path]::GetFullPath($fixtureCommand.ScriptBlock.File),
                [IO.Path]::GetFullPath($fixtureSourcePath), [StringComparison]::OrdinalIgnoreCase)) {
              throw 'Selected fixture helper did not bind from the explicit source root.'
            }
          }
        }
      }
      $rehearsalOutput = @(Invoke-DatabasePackageRehearsal @rehearsalParameters)
      $structuredResults = @($rehearsalOutput | Where-Object {
          $null -ne $_ -and $_.PSObject.Properties.Name -contains 'Success'
        })
      if ($structuredResults.Count -ne 1) {
        throw "Exact-package Flyway rehearsal returned $($structuredResults.Count) structured results from $($rehearsalOutput.Count) output records for '$Application' tier '$Tier'; expected exactly one."
      }
      $result = $structuredResults[0]
      if (-not [bool]$result.Success) {
        $summary = if ($null -ne $result) { $result.ValidateOutput } else { '<no result>' }
        throw "Exact-package Flyway rehearsal FAILED for '$Application' tier '$Tier'; stage action blocked. Detail: $summary"
      }
      Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Important `
        -Message "Exact-package rehearsal PASSED for '$Application' tier '$Tier'." | Out-Null
      return $result
    }
  }

  END {
    Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Debug -Message "Finished $fn"
  }
}

function Invoke-DatabaseUnitTestGate {
  <#
  .SYNOPSIS
    Runs the offline Database Unit test suite before the Experimental package build (Sprint 0017, plan section 7.5).
  .DESCRIPTION
    Runs Pester 6.2.0 on <SourcePath>/tests/ATAP.Utilities.Database.Tests/Unit with -ExcludeTag RequiresSql in a
    child pwsh (Pester never runs in the stage process), bounded by a timeout, and writes the summary to SummaryPath.

    The suite fails when the run Result is not Passed, when any test or block failed, or when any container
    failed to load (Result and Containers are checked, never FailedCount alone). A missing suite folder, a missing
    Pester 6.2.0, a child crash or a timeout also count as failure.

    Gate G-T is an open operator decision, so the default is WARN-ONLY: a failed suite is logged and traced and
    the stage continues. Pass -BlockOnDatabaseUnitTestFailure (stage-runner switch of the same name) to make a
    failed suite stop the stage before any package is built or published.
  .PARAMETER SourcePath
    Absolute source root ($SourcePath of the stage).
  .PARAMETER SummaryPath
    Absolute path of the JSON summary written by the child run.
  .PARAMETER TracePath
    Stage trace file (Add-DatabasePackagePublishTrace).
  .PARAMETER TimeoutSeconds
    Upper bound for the child run.
  .PARAMETER BlockOnDatabaseUnitTestFailure
    Throw (block the stage) when the suite fails. Default: warn and continue.
  .OUTPUTS
    [PSCustomObject] Passed, Blocked, Mode, Reason, SummaryPath.
  .NOTES
    AI assisted using Powershell.instructions.md as guidelines
  #>
  [CmdletBinding()]
  [OutputType([PSCustomObject])]
  param(
    [Parameter(Mandatory)][ValidateNotNullOrEmpty()][string]$SourcePath,
    [Parameter(Mandatory)][ValidateNotNullOrEmpty()][string]$SummaryPath,
    [AllowEmptyString()][string]$TracePath = '',
    [ValidateRange(30, 3600)][int]$TimeoutSeconds = 900,
    [switch]$BlockOnDatabaseUnitTestFailure
  )

  BEGIN {
    $fn = 'Invoke-DatabaseUnitTestGate'
    $mn = 'ATAP.Utilities.BuildTooling.BuildMaster'
    Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Debug -Message "Starting $fn"
    $mode = if ($BlockOnDatabaseUnitTestFailure) { 'Block' } else { 'Warn' }
  }

  PROCESS {
    $suitePath = Join-Path $SourcePath 'tests/ATAP.Utilities.Database.Tests/Unit'
    $reason = $null
    if (-not (Test-Path -LiteralPath $suitePath -PathType Container)) {
      $reason = "Database Unit test suite not found at '$suitePath'."
    }
    else {
      $summaryDirectory = Split-Path -Parent $SummaryPath
      if (-not (Test-Path -LiteralPath $summaryDirectory -PathType Container)) { $null = New-Item -ItemType Directory -Path $summaryDirectory -Force }
      if (Test-Path -LiteralPath $SummaryPath) { Remove-Item -LiteralPath $SummaryPath -Force }
      # The child reads its inputs from two environment variables, so no path is ever spliced into script text.
      $childScript = @'
$ErrorActionPreference = 'Stop'
$summary = [ordered]@{ Utc = [DateTime]::UtcNow.ToString('o'); Result = 'NotRun'; Passed = 0; Failed = 0; Skipped = 0; NotRun = 0; FailedBlocks = 0; FailedContainers = @(); FailedTests = @(); Error = $null }
try {
  Import-Module Pester -RequiredVersion 6.2.0 -ErrorAction Stop
  $configuration = New-PesterConfiguration
  $configuration.Run.Path = @($env:ATAP_DATABASE_UNIT_TEST_PATH)
  $configuration.Run.PassThru = $true
  $configuration.Filter.ExcludeTag = @('RequiresSql')
  $configuration.Output.Verbosity = 'Normal'
  $run = Invoke-Pester -Configuration $configuration
  $summary.Result = [string]$run.Result
  $summary.Passed = $run.PassedCount; $summary.Failed = $run.FailedCount; $summary.Skipped = $run.SkippedCount
  $summary.NotRun = $run.NotRunCount; $summary.FailedBlocks = @($run.FailedBlocks).Count
  $summary.FailedContainers = @($run.Containers | Where-Object Result -eq 'Failed' | ForEach-Object { [string]$_.Item })
  $summary.FailedTests = @($run.Failed | Select-Object -First 50 | ForEach-Object { [string]$_.ExpandedPath })
}
catch { $summary.Result = 'Error'; $summary.Error = $_.Exception.Message }
$summary | ConvertTo-Json -Depth 4 | Set-Content -LiteralPath $env:ATAP_DATABASE_UNIT_TEST_SUMMARY -Encoding utf8
'@
      $encoded = [Convert]::ToBase64String([Text.Encoding]::Unicode.GetBytes($childScript))
      $stdout = "$SummaryPath.stdout.log"
      $stderr = "$SummaryPath.stderr.log"
      $priorPath = $env:ATAP_DATABASE_UNIT_TEST_PATH
      $priorSummary = $env:ATAP_DATABASE_UNIT_TEST_SUMMARY
      $process = $null
      try {
        $env:ATAP_DATABASE_UNIT_TEST_PATH = $suitePath
        $env:ATAP_DATABASE_UNIT_TEST_SUMMARY = $SummaryPath
        $pwshPath = (Get-Process -Id $PID).Path
        Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Debug -Message "Running Database Unit suite '$suitePath' in a child pwsh (timeout ${TimeoutSeconds}s)."
        $process = Start-Process -FilePath $pwshPath -ArgumentList @('-NoLogo', '-NonInteractive', '-EncodedCommand', $encoded) `
          -RedirectStandardOutput $stdout -RedirectStandardError $stderr -NoNewWindow -PassThru
        if (-not $process.WaitForExit($TimeoutSeconds * 1000)) {
          try { $process.Kill($true) } catch { $null = $_ }
          $reason = "Database Unit test suite exceeded ${TimeoutSeconds}s and was stopped."
        }
      }
      catch { $reason = "Database Unit test suite could not run: $($_.Exception.Message)" }
      finally {
        $env:ATAP_DATABASE_UNIT_TEST_PATH = $priorPath
        $env:ATAP_DATABASE_UNIT_TEST_SUMMARY = $priorSummary
        if ($null -ne $process) { $process.Dispose() }
      }
      if ($null -eq $reason) {
        if (-not (Test-Path -LiteralPath $SummaryPath -PathType Leaf)) {
          $reason = 'Database Unit test suite wrote no summary (child process failed before Pester ran).'
        }
        else {
          $summary = Get-Content -LiteralPath $SummaryPath -Raw | ConvertFrom-Json
          if ($summary.Result -cne 'Passed' -or [int]$summary.Failed -ne 0 -or [int]$summary.FailedBlocks -ne 0 -or @($summary.FailedContainers).Count -ne 0) {
            $reason = "Database Unit test suite did not pass: Result=$($summary.Result) Passed=$($summary.Passed) Failed=$($summary.Failed) FailedBlocks=$($summary.FailedBlocks) FailedContainers=$(@($summary.FailedContainers).Count)$(if ($summary.Error) { " Error=$($summary.Error)" })."
          }
          else {
            $message = "Database Unit test suite passed: Passed=$($summary.Passed) Skipped=$($summary.Skipped) (mode $mode)."
            Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Important -Message $message
            if (-not [string]::IsNullOrWhiteSpace($TracePath)) { Add-DatabasePackagePublishTrace -Path $TracePath -Message $message }
            return [PSCustomObject]@{ Passed = $true; Blocked = $false; Mode = $mode; Reason = $null; SummaryPath = $SummaryPath }
          }
        }
      }
    }

    if ($BlockOnDatabaseUnitTestFailure) {
      Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Error -Message "BLOCKED: $reason"
      if (-not [string]::IsNullOrWhiteSpace($TracePath)) { Add-DatabasePackagePublishTrace -Path $TracePath -Message "Database Unit test gate BLOCKED the stage: $reason" }
      throw "Database Unit test gate blocked the stage: $reason Summary: '$SummaryPath'."
    }
    Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Important -Message "WARNING (gate G-T is warn-only; stage continues): $reason"
    if (-not [string]::IsNullOrWhiteSpace($TracePath)) { Add-DatabasePackagePublishTrace -Path $TracePath -Message "WARNING Database Unit test gate (warn-only, G-T open): $reason" }
    return [PSCustomObject]@{ Passed = $false; Blocked = $false; Mode = $mode; Reason = $reason; SummaryPath = $SummaryPath }
  }

  END {
    Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Debug -Message "Finished $fn"
  }
}

function Invoke-DatabasePackageTierApply {
  <#
  .SYNOPSIS
    Applies a database change package to a tier's real database via Flyway
    migrate, after that tier's promotion/publish has succeeded.
  .DESCRIPTION
    Expands the immutable .nupkg, derives Flyway parameters from the package
    manifest, takes a pre-migration snapshot for permanent tiers
    (Integration/QA/Production) when New-DatabasePreMigrationSnapshot is
    available, then runs Invoke-Flyway -FlywayCommand migrate against the
    tier database resolved from -ConnectionStringSecretName. Throws when the
    migrate does not succeed so the stage fails loud.
  .OUTPUTS
    [PSCustomObject] @{ Tier; Environment; Applied; SnapshotPath; FlywayResult }
  .NOTES
    AI assisted using Powershell.instructions.md as guidelines
  #>
  [CmdletBinding(SupportsShouldProcess, ConfirmImpact = 'High')]
  [OutputType([PSCustomObject])]
  param(
    [Parameter(Mandatory)][ValidateNotNullOrEmpty()][string]$NupkgPath,
    [Parameter(Mandatory)][ValidateNotNullOrEmpty()][string]$Application,
    [Parameter(Mandatory)][ValidateNotNullOrEmpty()][string]$DatabasePackageId,
    [Parameter(Mandatory)][ValidateNotNullOrEmpty()][string]$PackageVersion,
    [Parameter(Mandatory)]
    [ValidateSet('Experimental', 'Development', 'Integration', 'QA', 'Production')]
    [string]$Tier,
    [Parameter(Mandatory)][ValidateNotNullOrEmpty()][string]$ConnectionStringSecretName,
    [ValidateNotNullOrEmpty()][string]$ExpectedDatabaseName
  )

  BEGIN {
    $fn = 'Invoke-DatabasePackageTierApply'
    $mn = 'ATAP.Utilities.BuildTooling.BuildMaster'
    Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Verbose -Message "Starting $fn (Tier='$Tier'; Version='$PackageVersion')"
  }

  PROCESS {
    if (-not (Test-Path -LiteralPath $NupkgPath -PathType Leaf)) {
      throw "Cannot apply '$DatabasePackageId' to tier '$Tier': package '$NupkgPath' not found."
    }

    $environment = Get-DatabaseTierEnvironment -Tier $Tier
    $permanentTiers = @('Integration', 'QA', 'Production')
    $snapshotPath = $null
    $applied = $false
    $flywayResult = $null
    $expandedPath = $null

    if ($PSBoundParameters.ContainsKey('ExpectedDatabaseName') -and
        ($ExpectedDatabaseName -cne 'ATAPUtilities' -or $Application -cne $ExpectedDatabaseName -or
         $DatabasePackageId -cne 'ATAPUtilities.Database')) {
      throw 'Expected apply catalog does not match the selected package.'
    }

    try {
      $expandedPath = Expand-DatabaseChangePackage -NupkgPath $NupkgPath
      $manifest = Get-DatabasePackageManifest -PackagePath $expandedPath

      # dbChangeUnit is the NuGet package identity (for example,
      # ATAPUtilities.Database), not the SQL database name. The caller passes
      # the canonical database application separately; never replace it with
      # package metadata when constructing the Flyway JDBC databaseName.
      $applicationName = $Application

      # A zip cannot hold an empty folder, so a package with no seed files has no db/seeds,
      # and Invoke-Flyway refuses a missing FlywayDataPath. When the manifest lists no seed
      # files, stand in an empty db\seeds in this disposable expanded folder; the package
      # bytes are unchanged. A manifest that lists seeds with db/seeds absent still fails.
      $packageDataPath = Join-Path $expandedPath 'db\seeds'
      if (-not (Test-Path -LiteralPath $packageDataPath)) {
        $manifestSeedEntries = @($manifest.files | Where-Object {
            $null -ne $_ -and ([string]$_.kind -ceq 'seed' -or ([string]$_.path).Replace('\', '/').StartsWith('db/seeds/', [StringComparison]::OrdinalIgnoreCase))
          })
        if ($manifestSeedEntries.Count -ne 0) {
          throw "Database package is not deployable: manifest lists $($manifestSeedEntries.Count) seed file(s) but '$packageDataPath' is missing."
        }
        New-Item -ItemType Directory -Path $packageDataPath -Force | Out-Null
        Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Important `
          -Message "Package has no seed files; created empty '$packageDataPath' in the disposable expanded folder."
      }

      # Pre-migration snapshot for permanent tiers (rollback point; see
      # Database-Change-Unit-and-Flyway-Promotion.md section 17). Best-effort: a
      # missing snapshot cmdlet must not block the apply on ephemeral tiers,
      # but for permanent tiers a failure is surfaced.
      if ($Tier -in $permanentTiers -and
        (Get-Command -Name New-DatabasePreMigrationSnapshot -ErrorAction SilentlyContinue)) {
        if ($PSCmdlet.ShouldProcess("$applicationName ($Tier)", 'New-DatabasePreMigrationSnapshot')) {
          try {
            $snapshot = New-DatabasePreMigrationSnapshot `
              -DBConnectionStringSecretName $ConnectionStringSecretName `
              -Application $applicationName `
              -DatabaseName $applicationName `
              -RepositoryRoot $SourcePath
            $snapshotPath = if ($null -ne $snapshot) { [string]$snapshot.SnapshotPath } else { $null }
            Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Important `
              -Message "Pre-migration snapshot taken for '$applicationName' tier '$Tier'."
          }
          catch {
            Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Error `
              -Message "Pre-migration snapshot FAILED for '$applicationName' tier '$Tier': $($_.Exception.Message)"
            throw
          }
        }
      }

      $flywayParameters = @{
        DatabaseName                 = $applicationName
        Environment                  = $environment
        FlywayCommand                = 'migrate'
        DBConnectionStringSecretName = $ConnectionStringSecretName
        FlywayBasePath               = $expandedPath
        FlywaySqlMigrationsPath      = (Join-Path $expandedPath 'db\migrations')
        FlywayDataPath               = $packageDataPath
        FlywayTomlPath               = (Join-Path $expandedPath 'flyway.toml')
        PackageName                  = $DatabasePackageId
        PackageVersion               = $PackageVersion
      }
      if ($PSBoundParameters.ContainsKey('ExpectedDatabaseName')) {
        $flywayParameters.ExpectedDatabaseName = $ExpectedDatabaseName
        $flywayParameters.FlywayAdditionalArgs = @('-defaultSchema=dbo', '-table=flyway_schema_history')
        $flywayParameters.FlywaySharedSqlMigrationsPath = ''
      }

      if ($PSCmdlet.ShouldProcess("$applicationName ($Tier / $environment)", 'Invoke-Flyway migrate')) {
        $flywayResult = Invoke-Flyway @flywayParameters
        if ($null -ne $flywayResult -and $flywayResult.PSObject.Properties.Name -contains 'Success' -and
          -not [bool]$flywayResult.Success) {
          throw "Flyway migrate FAILED applying '$DatabasePackageId' '$PackageVersion' to tier '$Tier' (environment '$environment')."
        }
        $applied = $true
        Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Important `
          -Message "Applied '$DatabasePackageId' '$PackageVersion' to tier '$Tier' (environment '$environment')."
      }
    }
    finally {
      if ($expandedPath -and (Test-Path -LiteralPath $expandedPath -PathType Container)) {
        Remove-Item -LiteralPath $expandedPath -Recurse -Force -ErrorAction SilentlyContinue
      }
    }

    return [PSCustomObject]@{
      Tier         = $Tier
      Environment  = $environment
      Applied      = $applied
      SnapshotPath = $snapshotPath
      FlywayResult = $flywayResult
    }
  }

  END {
    Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Debug -Message "Finished $fn"
  }
}

function Invoke-DatabasePackageStageApply {
  <#
  .SYNOPSIS
    Stage-level orchestration of the per-tier apply: decides whether to apply,
    writes the apply completion marker, and traces the outcome.
  .DESCRIPTION
    Centralizes the skip/enforce policy so the Experimental and promotion
    branches of the runner share one code path:
      * No connection-string secret name configured  -> skip (apply not wired
        for this tier; logged at Verbose, not a failure).
      * -SkipApply supplied                           -> skip (logged Warning).
      * Already applied in this build                 -> skip (idempotent).
      * Otherwise                                     -> Invoke-DatabasePackageTierApply
        and write the .applied.tmp marker on success.
  .OUTPUTS
    None.
  .NOTES
    AI assisted using Powershell.instructions.md as guidelines
  #>
  [CmdletBinding(SupportsShouldProcess, ConfirmImpact = 'Low')]
  param(
    [Parameter(Mandatory)][ValidateNotNullOrEmpty()][string]$ContextDirectory,
    [Parameter(Mandatory)][ValidateNotNullOrEmpty()][string]$DatabasePackageId,
    [Parameter(Mandatory)][ValidateNotNullOrEmpty()][string]$DatabaseApplication,
    [Parameter(Mandatory)][ValidateNotNullOrEmpty()][string]$PackageVersion,
    [Parameter(Mandatory)]
    [ValidateSet('Experimental', 'Development', 'Integration', 'QA', 'Production')]
    [string]$Tier,
    [AllowEmptyString()][AllowNull()][string]$NupkgPath = '',
    [AllowEmptyString()][string]$ConnectionStringSecretName = '',
    [switch]$SkipApply,
    [Parameter(Mandatory)][ValidateNotNullOrEmpty()][string]$TracePath,
    [ValidateNotNullOrEmpty()][string]$ExpectedDatabaseName
  )

  BEGIN {
    $fn = 'Invoke-DatabasePackageStageApply'
    $mn = 'ATAP.Utilities.BuildTooling.BuildMaster'
    Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Debug -Message "Starting $fn (Tier='$Tier')"
  }

  PROCESS {
    $expectedCatalogParameters = @{}
    if ($PSBoundParameters.ContainsKey('ExpectedDatabaseName')) {
      if ($ExpectedDatabaseName -cne 'ATAPUtilities' -or $DatabaseApplication -cne $ExpectedDatabaseName -or
          $DatabasePackageId -cne 'ATAPUtilities.Database') { throw 'Expected stage catalog does not match the selected package.' }
      $expectedCatalogParameters.ExpectedDatabaseName = $ExpectedDatabaseName
    }
    if ([string]::IsNullOrWhiteSpace($ConnectionStringSecretName)) {
      throw "Per-tier apply is required for '$DatabasePackageId' tier '$Tier'; its connection-string secret name is not configured."
    }

    if ($SkipApply) {
      throw "Per-tier apply is required for '$DatabasePackageId' tier '$Tier'; -SkipApply cannot be used in a passing BuildMaster stage."
    }

    $applyMarker = Get-DatabasePackageApplyMarkerPath -ContextDirectory $ContextDirectory -DatabasePackageId $DatabasePackageId -Tier $Tier
    if (Test-Path -LiteralPath $applyMarker -PathType Leaf) {
      Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Important `
        -Message "Per-tier apply already completed for '$DatabasePackageId' tier '$Tier' in this build; skipping (idempotent)."
      return
    }

    if ([string]::IsNullOrWhiteSpace($NupkgPath) -or -not (Test-Path -LiteralPath $NupkgPath -PathType Leaf)) {
      throw "Per-tier apply cannot run for '$DatabasePackageId' tier '$Tier': the build's immutable .nupkg was not found (NupkgPath='$NupkgPath')."
    }

    Add-DatabasePackagePublishTrace -Path $TracePath -Message "Applying '$DatabasePackageId' '$PackageVersion' to tier '$Tier' database."
    $applyResult = Invoke-DatabasePackageTierApply `
      @expectedCatalogParameters `
      -NupkgPath $NupkgPath `
      -Application $DatabaseApplication `
      -DatabasePackageId $DatabasePackageId `
      -PackageVersion $PackageVersion `
      -Tier $Tier `
      -ConnectionStringSecretName $ConnectionStringSecretName

    if ($null -ne $applyResult -and [bool]$applyResult.Applied) {
      $payload = [ordered]@{
        Tier              = $Tier
        Environment       = $applyResult.Environment
        DatabasePackageId = $DatabasePackageId
        PackageVersion    = $PackageVersion
        SnapshotPath      = $applyResult.SnapshotPath
        AppliedUtc        = [datetime]::UtcNow.ToString('o')
      }
      if ($PSCmdlet.ShouldProcess($applyMarker, 'Write apply completion marker')) {
        $payload | ConvertTo-Json -Depth 4 | Set-Content -LiteralPath $applyMarker -Encoding utf8
      }
      Add-DatabasePackagePublishTrace -Path $TracePath -Message "Apply complete for tier '$Tier' (environment '$($applyResult.Environment)')."
    }
  }

  END {
    Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Debug -Message "Finished $fn"
  }
}

function Invoke-DatabasePackageBuildMasterStage {
  <#
  .SYNOPSIS
    Eponymous worker that drives one BuildMaster stage of the 5-tier database
    change package pipeline.
  .DESCRIPTION
    Implements the per-stage run loop. Experimental builds and publishes the
    .nupkg; Development/Integration/QA/Production promote the immutable
    package between consecutive database-* feeds with ceiling enforcement.
  .OUTPUTS
    None.
  .NOTES
    AI assisted using Powershell.instructions.md as guidelines
  #>
  [CmdletBinding(SupportsShouldProcess, ConfirmImpact = 'Medium')]
  param(
    [Parameter(Mandatory)][string]$BuildToolingModulePath,
    [Parameter(Mandatory)][string]$SourcePath,
    [Parameter(Mandatory)][string]$BuildMasterBuildId,
    [AllowEmptyString()][string]$BuildNumber = '',
    [AllowEmptyString()][string]$ExecutionId = '',
    [Parameter(Mandatory)][string]$ApplicationName,
    [Parameter(Mandatory)][string]$DatabaseApplication,
    [AllowEmptyString()][string]$DatabaseStream = '',
    [AllowEmptyString()][string]$ExcludedMigrationFileNames = '',
    [AllowEmptyString()][string]$Branch = '',
    [Parameter(Mandatory)][string]$Stage,
    [Parameter(Mandatory)][string]$ProGetUrl,
    [ValidateNotNullOrEmpty()][string]$ProGetApiKeySecretName = 'ProGet.BuildMaster.API.Key',
    [string]$ExperimentalFeed = 'database-experimental',
    [string]$DevelopmentFeed = 'database-development',
    [string]$IntegrationFeed = 'database-integration',
    [string]$QAFeed = 'database-qa',
    [string]$ProductionFeed = 'database-stable',
    [AllowEmptyString()][string]$ExperimentalDatabaseDBConnectionStringSecretName = '',
    [AllowEmptyString()][string]$DevelopmentDatabaseDBConnectionStringSecretName = '',
    [AllowEmptyString()][string]$IntegrationDatabaseDBConnectionStringSecretName = '',
    [AllowEmptyString()][string]$QADatabaseDBConnectionStringSecretName = '',
    [AllowEmptyString()][string]$ProductionDatabaseDBConnectionStringSecretName = '',
    [ValidateSet('Normal','Capture','Resume')][string]$LFReleasePhase = 'Normal',
    [AllowEmptyString()][string]$LFReleaseApprovalPath = '',
    [AllowEmptyString()][string]$LFReleaseApprovalSha256 = '',
    [switch]$SkipRehearsal,
    [switch]$BlockOnDatabaseUnitTestFailure,
    [switch]$SkipApply
  )

  BEGIN {
    $fn = 'Invoke-DatabasePackageBuildMasterStage'
    $mn = 'ATAP.Utilities.BuildTooling.BuildMaster'
    Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Verbose -Message "Starting $fn for BuildId='$BuildMasterBuildId'; Application='$DatabaseApplication'; Stream='$DatabaseStream'; Stage='$Stage'"

    $script:buildToolingRoot = Split-Path -Parent $BuildToolingModulePath
    if ([string]::IsNullOrWhiteSpace($env:ATAP_DATABASE_PACKAGE_STAGING_ROOT)) {
      $env:ATAP_DATABASE_PACKAGE_STAGING_ROOT = Join-Path $env:ProgramData 'ATAP\DatabasePackageStaging'
    }
    if (-not (Test-Path -LiteralPath $env:ATAP_DATABASE_PACKAGE_STAGING_ROOT -PathType Container)) {
      throw "BuildMaster database-package staging root is not provisioned: '$env:ATAP_DATABASE_PACKAGE_STAGING_ROOT'."
    }
  }

  PROCESS {
    function Resolve-BuildToolingFunctionFile {
      [CmdletBinding()]
      [OutputType([string])]
      param(
        [Parameter(Mandatory)][string]$RelativePath,
        [string]$ModuleName = 'ATAP.Utilities.BuildTooling.PowerShell'
      )
      BEGIN { $f = 'Resolve-BuildToolingFunctionFile'; $m = 'ATAP.Utilities.BuildTooling.BuildMaster' }
      PROCESS {
        $moduleRoot = Join-Path -Path (Split-Path -Parent $script:buildToolingRoot) -ChildPath $ModuleName
        $path = Join-Path -Path $moduleRoot -ChildPath $RelativePath
        if (-not (Test-Path -LiteralPath $path -PathType Leaf)) {
          Write-PSFMessage -FunctionName $f -ModuleName $m -Level Error -Message "Required BuildTooling function file not found: $path"
          throw "Required BuildTooling function file not found: $path"
        }
        return $path
      }
      END {}
    }

    # Dot-source the BuildTooling cmdlets the runner depends on. Test runs
    # can stub these by defining functions of the same name in scope first.
    # Get-DatabasePackageBuildContext moved to the DatabasePackaging child module
    # when BuildTooling was split; resolve it there. Check the Function: drive
    # rather than Get-Command: Get-Command autoloads an INSTALLED module, which
    # would let an older installed copy shadow the worktree source this build runs.
    if (-not (Test-Path -LiteralPath 'Function:\Get-DatabasePackageBuildContext')) {
      . (Resolve-BuildToolingFunctionFile -ModuleName 'ATAP.Utilities.BuildTooling.DatabasePackaging.PowerShell' -RelativePath 'public/Get-DatabasePackageBuildContext.ps1')
    }
    # Always bind the source-tree ProGet database commands. The parent
    # BuildTooling module may export older copies whose parameter contracts do
    # not include the explicit ProGetBaseUrl required by service-account runs.
    . (Resolve-BuildToolingFunctionFile -ModuleName 'ATAP.Utilities.BuildTooling.ProGet.PowerShell' -RelativePath 'public/Publish-DatabaseChangePackageToProGet.ps1')
    . (Resolve-BuildToolingFunctionFile -ModuleName 'ATAP.Utilities.BuildTooling.ProGet.PowerShell' -RelativePath 'public/Promote-DatabaseChangePackage.ps1')

    # Several database-management cmdlets declare Microsoft.Data.SqlClient
    # parameter types. BuildMaster starts a clean service-account process, so
    # load dbatools before dot-sourcing those functions to make the assembly
    # available during PowerShell type resolution.
    if ($null -eq ('Microsoft.Data.SqlClient.SqlConnection' -as [type])) {
      try {
        Import-Module -Name dbatools -ErrorAction Stop
      }
      catch {
        throw "Unable to load Microsoft.Data.SqlClient before binding database-management cmdlets. Importing dbatools failed: $($_.Exception.Message)"
      }
    }
    if ($null -eq ('Microsoft.Data.SqlClient.SqlConnection' -as [type])) {
      throw 'Microsoft.Data.SqlClient.SqlConnection remains unavailable after importing dbatools.'
    }

    # New-DatabaseChangePackage and the rehearsal/apply cmdlets live in the
    # DatabaseManagement.Powershell module. Always dot-source their source-tree
    # implementations. A machine-wide older module can otherwise shadow a
    # newer worktree contract and fail only under the BuildMaster service
    # identity.
    $dbModulePublic = Join-Path -Path $SourcePath -ChildPath 'src/ATAP.Utilities.DatabaseManagement.Powershell/public'
    $databaseManagementFunctionFiles = [ordered]@{
      'New-DatabaseChangePackage'      = 'New-DatabaseChangePackage.ps1'
      'Invoke-DatabasePackageRehearsal' = 'Invoke-DatabasePackageRehearsal.ps1'
      'Expand-DatabaseChangePackage'   = 'Expand-DatabaseChangePackage.ps1'
      'Get-DatabasePackageManifest'    = 'Get-DatabasePackageManifest.ps1'
      'Resolve-DatabaseSqlConnection'  = 'Resolve-DatabaseSqlConnection.ps1'
      'Get-SqlServiceLoginGrantTarget' = 'Get-SqlServiceLoginGrantTarget.ps1'
      'Get-FlywaySchemaVersion'        = 'Get-FlywaySchemaVersion.ps1'
      'New-DatabasePreMigrationSnapshot' = 'New-DatabasePreMigrationSnapshot.ps1'
      'Invoke-FlywayRehearsal'         = 'Invoke-FlywayRehearsal.ps1'
      'Invoke-Flyway'                  = 'Invoke-Flyway.ps1'
    }
    foreach ($commandName in $databaseManagementFunctionFiles.Keys) {
      $candidate = Join-Path -Path $dbModulePublic -ChildPath $databaseManagementFunctionFiles[$commandName]
      if (Test-Path -LiteralPath $candidate -PathType Leaf) {
        . $candidate
      }
      else {
        throw "Required database-management cmdlet '$commandName' not found at '$candidate'."
      }
    }

    # LF Capture/Resume retain every historical context; Normal keeps its existing sweep.
    $contextRetentionDays = if ($LFReleasePhase -in @('Capture', 'Resume')) { 0 } else { 14 }
    $contextDirectory = Initialize-BuildMasterRunContextDirectory -SourcePath $SourcePath -BuildMasterBuildId $BuildMasterBuildId -RetentionDays $contextRetentionDays

    # Resolve database build context (this validates that Database/<App>/version.json exists).
    $contextParameters = @{
      Application = $DatabaseApplication
      RepoRoot    = $SourcePath
      Stage       = $Stage
    }
    if (-not [string]::IsNullOrWhiteSpace($DatabaseStream)) {
      $contextParameters['Stream'] = $DatabaseStream
    }
    if (-not [string]::IsNullOrWhiteSpace($Branch)) {
      $contextParameters['Branch'] = $Branch
    }
    else {
      $contextParameters['Branch'] = 'main'
    }

    $context = Get-DatabasePackageBuildContext @contextParameters

    $databasePackageId = [string]$context.DatabasePackageId
    $databasePackageSourcePath = [string]$context.DatabasePackageSourcePath
    $fixtureRehearsalParameters = @{}
    if ($DatabaseApplication -ceq 'ATAPUtilities' -and $databasePackageId -ceq 'ATAPUtilities.Database' -and $DatabaseStream -ceq '') {
      $fixtureRehearsalParameters = Get-DatabasePackageFixtureRehearsalParameters -SourcePath $SourcePath `
        -ExpectedPackageName $databasePackageId -ExpectedPackageVersion $context.ResolvedPackageVersion
    }
    $resolvedVersion = [string]$context.ResolvedPackageVersion
    $prereleaseLabel = [string]$context.PrereleaseLabel
    $effectiveCeilingTier = [string]$context.CeilingTier
    $excludedMigrations = @(
      $ExcludedMigrationFileNames -split ';' |
        ForEach-Object { $_.Trim() } |
        Where-Object { -not [string]::IsNullOrWhiteSpace($_) }
    )

    if ($excludedMigrations.Count -ne (@($excludedMigrations | Select-Object -Unique)).Count) {
      throw 'ExcludedMigrationFileNames contains duplicate file names.'
    }
    foreach ($excludedMigration in $excludedMigrations) {
      if ([System.IO.Path]::GetFileName($excludedMigration) -ne $excludedMigration -or
          -not $excludedMigration.EndsWith('.sql', [System.StringComparison]::OrdinalIgnoreCase)) {
        throw "Excluded migration '$excludedMigration' must be an exact SQL file name without a directory path."
      }
    }

    if ([string]::IsNullOrWhiteSpace($effectiveCeilingTier)) {
      $effectiveCeilingTier = 'Production'
    }

    $existingContext = Read-BuildMasterRunContextJson -ContextDirectory $contextDirectory
    $expectedCatalogParameters = Get-DatabasePackageExpectedCatalogParameters -DatabaseApplication $DatabaseApplication -DatabasePackageId $databasePackageId -DatabaseStream $DatabaseStream -CapturedContext $existingContext
    if ($expectedCatalogParameters.ContainsKey('ExpectedDatabaseName') -and $null -ne $existingContext) {
      $capturedFixtureRehearsalParameters = Get-DatabasePackageFixtureRehearsalParameters -SourcePath $SourcePath `
        -ExpectedPackageName $databasePackageId -ExpectedPackageVersion $existingContext.ResolvedVersion
      if ($Stage -ne 'Experimental') { $fixtureRehearsalParameters = $capturedFixtureRehearsalParameters }
    }
    if ($Stage -ne 'Experimental') {
      if ($null -eq $existingContext -or [string]::IsNullOrWhiteSpace([string]$existingContext.ResolvedVersion)) {
        throw "BuildMaster run context '$contextDirectory' is missing a captured ResolvedVersion for build id '$BuildMasterBuildId'. Run the Experimental stage first or transfer the build-id context folder."
      }
      if (-not [string]::IsNullOrWhiteSpace([string]$existingContext.ResolvedVersion)) {
        $resolvedVersion = [string]$existingContext.ResolvedVersion
      }
      if (-not [string]::IsNullOrWhiteSpace([string]$existingContext.CeilingTier)) {
        $effectiveCeilingTier = [string]$existingContext.CeilingTier
      }
      if (-not [string]::IsNullOrWhiteSpace([string]$existingContext.PrereleaseLabel)) {
        $prereleaseLabel = [string]$existingContext.PrereleaseLabel
      }
    }

    $allowDecisions = Get-BuildMasterAllowDecisions -CeilingTier $effectiveCeilingTier

    if (-not [bool]$allowDecisions[$Stage]) {
      throw "Database stage '$Stage' exceeds version ceiling '$effectiveCeilingTier' for package '$databasePackageId'."
    }

    # Resolve this tier's connection-string secret name once. Every ProGet tier
    # must have a corresponding database target and successful apply.
    $tierConnectionSecretName = Resolve-DatabaseTierConnectionSecretName -Tier $Stage `
      -ExperimentalSecretName $ExperimentalDatabaseDBConnectionStringSecretName `
      -DevelopmentSecretName $DevelopmentDatabaseDBConnectionStringSecretName `
      -IntegrationSecretName $IntegrationDatabaseDBConnectionStringSecretName `
      -QASecretName $QADatabaseDBConnectionStringSecretName `
      -ProductionSecretName $ProductionDatabaseDBConnectionStringSecretName

    if ([string]::IsNullOrWhiteSpace($tierConnectionSecretName)) {
      throw "Database stage '$Stage' cannot publish, promote, or complete package '$databasePackageId': the corresponding connection-string secret name is not configured."
    }
    if ($SkipApply) {
      throw "Database stage '$Stage' cannot publish, promote, or complete package '$databasePackageId' while -SkipApply is supplied."
    }
    if ($Stage -eq 'Experimental' -and $SkipRehearsal) {
      throw "Database stage 'Experimental' cannot build, publish, rehearse, apply, or complete package '$databasePackageId' while -SkipRehearsal is supplied."
    }

    $databaseDeploymentSqlInstance = Resolve-DatabaseTierDeploymentSqlInstance -Tier $Stage `
      -ExperimentalSqlInstance $ExperimentalDatabaseDeploymentSqlInstance `
      -DevelopmentSqlInstance $DevelopmentDatabaseDeploymentSqlInstance `
      -IntegrationSqlInstance $IntegrationDatabaseDeploymentSqlInstance `
      -QASqlInstance $QADatabaseDeploymentSqlInstance `
      -ProductionSqlInstance $ProductionDatabaseDeploymentSqlInstance

    $principalPolicyValues = [ordered]@{
      DatabaseDeploymentSqlInstance        = $databaseDeploymentSqlInstance
      DatabaseDeploymentExpectedHostName   = $DatabaseDeploymentExpectedHostName
      DatabaseDeploymentServiceAccount     = $DatabaseDeploymentServiceAccount
      DatabaseDeploymentExpectedAccountSid = $DatabaseDeploymentExpectedAccountSid
      DatabaseDeploymentAllowedInstanceNames = $DatabaseDeploymentAllowedInstanceNames
      DatabaseDeploymentApprovedDatabaseNames = $DatabaseDeploymentApprovedDatabaseNames
    }
    $missingPrincipalPolicyValues = @($principalPolicyValues.GetEnumerator() |
        Where-Object { [string]::IsNullOrWhiteSpace([string]$_.Value) } |
        ForEach-Object { $_.Key })
    if ($missingPrincipalPolicyValues.Count -gt 0) {
      throw "Database stage '$Stage' cannot publish, promote, or apply because the BuildMaster deployment-principal audit policy is incomplete: $($missingPrincipalPolicyValues -join ', ')."
    }

    $allowedInstanceNames = @($DatabaseDeploymentAllowedInstanceNames -split ';' |
        ForEach-Object { $_.Trim() } |
        Where-Object { -not [string]::IsNullOrWhiteSpace($_) })
    $approvedDatabaseNames = @($DatabaseDeploymentApprovedDatabaseNames -split ';' |
        ForEach-Object { $_.Trim() } |
        Where-Object { -not [string]::IsNullOrWhiteSpace($_) })
    if ($allowedInstanceNames.Count -ne @($allowedInstanceNames | Select-Object -Unique).Count) {
      throw 'DatabaseDeploymentAllowedInstanceNames contains duplicate instance names.'
    }
    if ($approvedDatabaseNames.Count -ne @($approvedDatabaseNames | Select-Object -Unique).Count) {
      throw 'DatabaseDeploymentApprovedDatabaseNames contains duplicate database names.'
    }

    $principalAudit = Assert-DatabasePackageDeploymentPrincipal `
      -SqlInstance $databaseDeploymentSqlInstance `
      -ExpectedHostName $DatabaseDeploymentExpectedHostName `
      -ServiceAccount $DatabaseDeploymentServiceAccount `
      -ExpectedAccountSid $DatabaseDeploymentExpectedAccountSid `
      -AllowedInstanceName $allowedInstanceNames `
      -ApprovedDatabaseName $approvedDatabaseNames `
      -DatabaseApplication $DatabaseApplication

    # Only 0.1.21 uses this exception. No default path may fall through it.
    $lfHelper = Join-Path $PSScriptRoot 'DatabasePackageLFReleaseGate.ps1'
    if (-not (Test-Path -LiteralPath $lfHelper -PathType Leaf)) { throw 'LF release gate source is missing.' }
    . $lfHelper
    if ($WhatIfPreference -and ($resolvedVersion -ceq '0.1.21' -or $LFReleasePhase -cne 'Normal')) {
      throw 'LF capture/resume requires explicit execution; WhatIf performs no receipt or package writes.'
    }
    if ($resolvedVersion -ceq '0.1.21' -and ($excludedMigrations.Count -ne 0 -or $DatabaseStream -cne '' -or $effectiveCeilingTier -cne 'Production')) {
      throw 'LF release requires the complete main database package and Production ceiling.'
    }
    $lfGate = Enter-DatabaseLFReleaseGate -Phase $LFReleasePhase -Version $resolvedVersion -Stage $Stage `
      -DatabasePackageId $databasePackageId -BuildId $BuildMasterBuildId -SourcePath $SourcePath `
      -ContextDirectory $contextDirectory -SqlInstance $databaseDeploymentSqlInstance `
      -ConnectionSecretName $tierConnectionSecretName -ApprovalPath $LFReleaseApprovalPath -ApprovalSha256 $LFReleaseApprovalSha256
    try {
    if ($null -ne $lfGate -and $lfGate.Phase -ceq 'Resume') {
      if ($null -eq $existingContext -or [string]$existingContext.NupkgPath -cne [string]$lfGate.Capture.NupkgPath -or [string]$existingContext.ResolvedVersion -cne '0.1.21') {
        throw 'LF resume context does not bind the exact captured archive.'
      }
    }
    if ($null -ne $lfGate -and $lfGate.Phase -ceq 'Capture' -and $null -ne $existingContext -and -not [string]::IsNullOrWhiteSpace([string]$existingContext.NupkgPath)) {
      throw 'Capture cannot rebuild or adopt an existing archive; require reviewed forward correction.'
    }

    $stateFiles = [ordered]@{
      CeilingTier       = Join-Path -Path $contextDirectory -ChildPath "$databasePackageId.ceiling-tier.tmp"
      CurrentTier       = Join-Path -Path $contextDirectory -ChildPath "$databasePackageId.current-tier.tmp"
      ResolvedVersion   = Join-Path -Path $contextDirectory -ChildPath "$databasePackageId.resolved-version.tmp"
      PrereleaseLabel   = Join-Path -Path $contextDirectory -ChildPath "$databasePackageId.prerelease-label.tmp"
      AllowExperimental = Join-Path -Path $contextDirectory -ChildPath "$databasePackageId.allow-experimental.tmp"
      AllowDevelopment  = Join-Path -Path $contextDirectory -ChildPath "$databasePackageId.allow-development.tmp"
      AllowIntegration  = Join-Path -Path $contextDirectory -ChildPath "$databasePackageId.allow-integration.tmp"
      AllowQA           = Join-Path -Path $contextDirectory -ChildPath "$databasePackageId.allow-qa.tmp"
      AllowProduction   = Join-Path -Path $contextDirectory -ChildPath "$databasePackageId.allow-production.tmp"
    }

    Write-BuildMasterRunStateFiles -StateFiles $stateFiles -Values @{
      CeilingTier       = $effectiveCeilingTier
      CurrentTier       = $Stage
      ResolvedVersion   = $resolvedVersion
      PrereleaseLabel   = $prereleaseLabel
      AllowExperimental = $allowDecisions['Experimental'].ToString().ToLowerInvariant()
      AllowDevelopment  = $allowDecisions['Development'].ToString().ToLowerInvariant()
      AllowIntegration  = $allowDecisions['Integration'].ToString().ToLowerInvariant()
      AllowQA           = $allowDecisions['QA'].ToString().ToLowerInvariant()
      AllowProduction   = $allowDecisions['Production'].ToString().ToLowerInvariant()
    }

    Write-BuildMasterRunContextJson `
      -ContextDirectory $contextDirectory `
      -BuildMasterBuildId $BuildMasterBuildId `
      -BuildNumber $BuildNumber `
      -ExecutionId $ExecutionId `
      -ApplicationName $ApplicationName `
      -Branch $Branch `
      -SourcePath $SourcePath `
      -ProjectPath $databasePackageSourcePath `
      -CurrentTier $Stage `
      -CeilingTier $effectiveCeilingTier `
      -ResolvedVersion $resolvedVersion `
      -PrereleaseLabel $prereleaseLabel `
      -AllowDecisions $allowDecisions `
      -StateFiles $stateFiles `
      -AdditionalData @{
        PipelineKind        = 'DatabaseChangePackage'
        DatabaseApplication = $DatabaseApplication
        DatabaseStream      = $DatabaseStream
        DatabasePackageId   = $databasePackageId
        ExcludedMigrations  = $excludedMigrations
        DeploymentPrincipalAuditPassed = [bool]$principalAudit.IsCompliant
        DeploymentPrincipalSqlInstance = $databaseDeploymentSqlInstance
      } | Out-Null

    if (Test-DatabasePackageStageCompleted -ContextDirectory $contextDirectory -DatabasePackageId $databasePackageId -Tier $Stage) {
      Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Important `
        -Message "Database stage '$Stage' for '$databasePackageId' already completed in build '$BuildMasterBuildId'; skipping (idempotent rerun)."
      return
    }

    $tracePath = Join-Path -Path $contextDirectory -ChildPath "$databasePackageId.$($Stage.ToLowerInvariant()).log"

    if ($Stage -eq 'Experimental') {
      # A prior Experimental execution may have published successfully and
      # failed during the later database apply. The run context is written
      # only after a successful publish, so reuse that exact captured artifact
      # on retry instead of rebuilding or republishing an immutable version.
      $capturedNupkgPath = if ($null -ne $existingContext -and
        $existingContext.PSObject.Properties.Name -contains 'NupkgPath') {
        [string]$existingContext.NupkgPath
      }
      else {
        $null
      }
      if (-not [string]::IsNullOrWhiteSpace($capturedNupkgPath)) {
        if (-not (Test-Path -LiteralPath $capturedNupkgPath -PathType Leaf)) {
          throw "Experimental retry cannot reuse the captured immutable package because it is missing: '$capturedNupkgPath'."
        }
        $capturedPackageName = [System.IO.Path]::GetFileNameWithoutExtension($capturedNupkgPath)
        $expectedPackageName = "$databasePackageId.$resolvedVersion"
        if ($capturedPackageName -cne $expectedPackageName) {
          throw "Experimental retry package drift: captured '$capturedPackageName', expected '$expectedPackageName'."
        }
        $capturedPackageHash = (Get-FileHash -LiteralPath $capturedNupkgPath -Algorithm SHA256).Hash
        Add-DatabasePackagePublishTrace -Path $tracePath `
          -Message "Resume exact published package '$capturedNupkgPath' (SHA256=$capturedPackageHash); build and publish skipped."

        Add-DatabasePackagePublishTrace -Path $tracePath `
          -Message "Rehearsing exact captured package '$capturedNupkgPath' before Experimental apply."
        $rehearsalResult = Invoke-DatabasePackageTierRehearsal `
          @fixtureRehearsalParameters `
          @expectedCatalogParameters `
          -NupkgPath $capturedNupkgPath `
          -Application $DatabaseApplication `
          -Tier $Stage `
          -BuildId $BuildMasterBuildId `
          -ConnectionStringSecretName $tierConnectionSecretName `
          -LogPath $tracePath
        Add-DatabasePackagePublishTrace -Path $tracePath `
          -Message "Experimental exact-package rehearsal passed (elapsed=$($rehearsalResult.ElapsedSeconds)s); apply may proceed."

        Invoke-DatabasePackageStageApply `
          @expectedCatalogParameters `
          -ContextDirectory $contextDirectory `
          -DatabasePackageId $databasePackageId `
          -DatabaseApplication $DatabaseApplication `
          -PackageVersion $resolvedVersion `
          -Tier $Stage `
          -NupkgPath $capturedNupkgPath `
          -ConnectionStringSecretName $tierConnectionSecretName `
          -SkipApply:$SkipApply `
          -TracePath $tracePath

        Set-DatabasePackageStageCompleted -ContextDirectory $contextDirectory -DatabasePackageId $databasePackageId -Tier $Stage -PackageVersion $resolvedVersion
        Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Important `
          -Message "Applied previously published '$databasePackageId' '$resolvedVersion' to Experimental without rebuilding."
        return
      }

      # Offline Database Unit suite before the first build (plan 7.5). Warn-only unless the operator
      # passes -BlockOnDatabaseUnitTestFailure (gate G-T). A resumed Experimental run skips it above.
      $null = Invoke-DatabaseUnitTestGate -SourcePath $SourcePath `
        -SummaryPath (Join-Path $contextDirectory "$databasePackageId.experimental.unit-tests.json") `
        -TracePath $tracePath -BlockOnDatabaseUnitTestFailure:$BlockOnDatabaseUnitTestFailure

      Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Important `
        -Message "Database stage 'Experimental' building and publishing '$databasePackageId' from '$databasePackageSourcePath'."
      Add-DatabasePackagePublishTrace -Path $tracePath -Message "Build and publish '$databasePackageId' version '$resolvedVersion' to '$ExperimentalFeed'."

      $newPackageParameters = @{
        Application    = $DatabaseApplication
        RepositoryRoot = $SourcePath
        PackageVersion = $resolvedVersion
      }
      if (-not [string]::IsNullOrWhiteSpace($DatabaseStream)) {
        $newPackageParameters['Stream'] = $DatabaseStream
      }
      if ($excludedMigrations.Count -gt 0) {
        $newPackageParameters['ExcludedMigrationFileName'] = $excludedMigrations
      }

      $nupkgPath = New-DatabaseChangePackage @newPackageParameters
      if ([string]::IsNullOrWhiteSpace($nupkgPath) -or -not (Test-Path -LiteralPath $nupkgPath -PathType Leaf)) {
        throw "New-DatabaseChangePackage did not return a valid .nupkg path for '$databasePackageId'."
      }
      Add-DatabasePackagePublishTrace -Path $tracePath -Message "Produced .nupkg '$nupkgPath'."

      $publishResult = Publish-DatabaseChangePackageToProGet `
        -NupkgPath $nupkgPath `
        -Feed $ExperimentalFeed `
        -ProGetBaseUrl $ProGetUrl `
        -ProGetApiKeySecretName $ProGetApiKeySecretName
      Add-DatabasePackagePublishTrace -Path $tracePath -Message $publishResult.ResponseSummary

      if (-not [bool]$publishResult.Published) {
        throw "Publish-DatabaseChangePackageToProGet failed: $($publishResult.ResponseSummary)"
      }

      $nupkgFileName = [System.IO.Path]::GetFileNameWithoutExtension($nupkgPath)
      $resolvedFromArtifact = $nupkgFileName.Substring($databasePackageId.Length + 1)
      if (-not [string]::IsNullOrWhiteSpace($resolvedFromArtifact)) {
        $resolvedVersion = $resolvedFromArtifact
      }

      Write-BuildMasterRunContextJson `
        -ContextDirectory $contextDirectory `
        -BuildMasterBuildId $BuildMasterBuildId `
        -BuildNumber $BuildNumber `
        -ExecutionId $ExecutionId `
        -ApplicationName $ApplicationName `
        -Branch $Branch `
        -SourcePath $SourcePath `
        -ProjectPath $databasePackageSourcePath `
        -CurrentTier $Stage `
        -CeilingTier $effectiveCeilingTier `
        -ResolvedVersion $resolvedVersion `
        -PrereleaseLabel $prereleaseLabel `
        -AllowDecisions $allowDecisions `
        -StateFiles $stateFiles `
        -AdditionalData @{
          PipelineKind        = 'DatabaseChangePackage'
          DatabaseApplication = $DatabaseApplication
          DatabaseStream      = $DatabaseStream
          DatabasePackageId   = $databasePackageId
          ExcludedMigrations  = $excludedMigrations
          NupkgPath           = $nupkgPath
          PackageVersion      = $resolvedVersion
        } | Out-Null

      if ($null -ne $lfGate -and $lfGate.Phase -ceq 'Capture') {
        $pendingCapture = Complete-DatabaseLFCapture -Gate $lfGate -NupkgPath $nupkgPath
        Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Important `
          -Message 'LF artifact captured. Pending approved reconciliation; rehearsal/apply and stage completion are held.'
        $pendingCapture
        return
      }

      Add-DatabasePackagePublishTrace -Path $tracePath `
        -Message "Rehearsing exact published package '$nupkgPath' before Experimental apply."
      $rehearsalResult = Invoke-DatabasePackageTierRehearsal `
          @fixtureRehearsalParameters `
        @expectedCatalogParameters `
        -NupkgPath $nupkgPath `
        -Application $DatabaseApplication `
        -Tier $Stage `
        -BuildId $BuildMasterBuildId `
        -ConnectionStringSecretName $tierConnectionSecretName `
        -LogPath $tracePath
      Add-DatabasePackagePublishTrace -Path $tracePath `
        -Message "Experimental exact-package rehearsal passed (elapsed=$($rehearsalResult.ElapsedSeconds)s); apply may proceed."

      # Apply the freshly built package to the Experimental tier database
      # (Database-Change-Unit-and-Flyway-Promotion.md section 5: "Apply migrations
      # against the empty Experimental SQL Server instance"). Enforced only
      # when an Experimental connection-string secret name is configured.
      Invoke-DatabasePackageStageApply `
        @expectedCatalogParameters `
        -ContextDirectory $contextDirectory `
        -DatabasePackageId $databasePackageId `
        -DatabaseApplication $DatabaseApplication `
        -PackageVersion $resolvedVersion `
        -Tier $Stage `
        -NupkgPath $nupkgPath `
        -ConnectionStringSecretName $tierConnectionSecretName `
        -SkipApply:$SkipApply `
        -TracePath $tracePath

      Set-DatabasePackageStageCompleted -ContextDirectory $contextDirectory -DatabasePackageId $databasePackageId -Tier $Stage -PackageVersion $resolvedVersion
      Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Important `
        -Message "Published '$databasePackageId' '$resolvedVersion' to '$ExperimentalFeed'."
      return
    }

    # Promotion tier: Development / Integration / QA / Production.
    $previousTier = Get-PreviousDatabaseTier -Tier $Stage
    $fromFeed = Get-DatabaseFeedForTier -Tier $previousTier `
      -ExperimentalFeed $ExperimentalFeed -DevelopmentFeed $DevelopmentFeed `
      -IntegrationFeed $IntegrationFeed -QAFeed $QAFeed -ProductionFeed $ProductionFeed
    $toFeed = Get-DatabaseFeedForTier -Tier $Stage `
      -ExperimentalFeed $ExperimentalFeed -DevelopmentFeed $DevelopmentFeed `
      -IntegrationFeed $IntegrationFeed -QAFeed $QAFeed -ProductionFeed $ProductionFeed

    # Resolve the immutable .nupkg for this build (captured by the Experimental
    # stage in the shared build-id run-context folder). Needed by both the
    # pre-promotion rehearsal and the post-promotion apply.
    $stageNupkgPath = $null
    if ($null -ne $existingContext -and
      $existingContext.PSObject.Properties.Name -contains 'NupkgPath') {
      $stageNupkgPath = [string]$existingContext.NupkgPath
    }

    # Rehearsal-before-promotion, enforced in code (closes the gap flagged in
    # BuildMaster-Pipeline-Topology.md section 10 / Database-Change-Unit-and-Flyway-
    # Promotion.md section 5). Runs only when this tier has a connection-string secret
    # name configured and -SkipRehearsal was not supplied.
    if (-not [string]::IsNullOrWhiteSpace($tierConnectionSecretName)) {
      if ($SkipRehearsal) {
        Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Warning `
          -Message "Pre-promotion rehearsal BYPASSED (-SkipRehearsal) for '$databasePackageId' tier '$Stage'."
        Add-DatabasePackagePublishTrace -Path $tracePath -Message "Rehearsal bypassed (-SkipRehearsal) for tier '$Stage'."
      }
      elseif ([string]::IsNullOrWhiteSpace($stageNupkgPath) -or -not (Test-Path -LiteralPath $stageNupkgPath -PathType Leaf)) {
        throw "Pre-promotion rehearsal cannot run for '$databasePackageId' tier '$Stage': the build's immutable .nupkg was not found (captured NupkgPath='$stageNupkgPath'). Run the Experimental stage in the same workspace or transfer the build-id context folder."
      }
      else {
        $rehearsalLogPath = Join-Path -Path $contextDirectory -ChildPath "$databasePackageId.$($Stage.ToLowerInvariant()).rehearsal.json"
        Add-DatabasePackagePublishTrace -Path $tracePath -Message "Rehearsing '$databasePackageId' '$resolvedVersion' before promotion to tier '$Stage'."
        $rehearsalResult = Invoke-DatabasePackageTierRehearsal `
          @fixtureRehearsalParameters `
          @expectedCatalogParameters `
          -NupkgPath $stageNupkgPath `
          -Application $DatabaseApplication `
          -Tier $Stage `
          -BuildId $BuildMasterBuildId `
          -ConnectionStringSecretName $tierConnectionSecretName `
          -LogPath $rehearsalLogPath
        Add-DatabasePackagePublishTrace -Path $tracePath -Message "Rehearsal passed for tier '$Stage' (elapsed=$($rehearsalResult.ElapsedSeconds)s)."
      }
    }

    Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Important `
      -Message "Database stage '$Stage' promoting '$databasePackageId' '$resolvedVersion' from '$fromFeed' to '$toFeed' (ceiling='$effectiveCeilingTier')."
    Add-DatabasePackagePublishTrace -Path $tracePath -Message "Promote '$databasePackageId' '$resolvedVersion' from '$fromFeed' to '$toFeed'."

    $promotionResult = Promote-DatabaseChangePackage `
      -PackageId $databasePackageId `
      -Version $resolvedVersion `
      -FromFeed $fromFeed `
      -ToFeed $toFeed `
      -Reason "$Stage gate for $ApplicationName $resolvedVersion on $Branch" `
      -Application $DatabaseApplication `
      -ProGetBaseUrl $ProGetUrl `
      -ProGetApiKeySecretName $ProGetApiKeySecretName `
      -CeilingTier $effectiveCeilingTier
    Add-DatabasePackagePublishTrace -Path $tracePath -Message $promotionResult.ResponseSummary

    if (-not [bool]$promotionResult.Succeeded) {
      throw "Promote-DatabaseChangePackage failed: $($promotionResult.ResponseSummary)"
    }

    # Per-tier apply: the promotion only moved the immutable artifact between
    # feeds. Now migrate the tier's real database from that same artifact.
    Invoke-DatabasePackageStageApply `
      @expectedCatalogParameters `
      -ContextDirectory $contextDirectory `
      -DatabasePackageId $databasePackageId `
      -DatabaseApplication $DatabaseApplication `
      -PackageVersion $resolvedVersion `
      -Tier $Stage `
      -NupkgPath $stageNupkgPath `
      -ConnectionStringSecretName $tierConnectionSecretName `
      -SkipApply:$SkipApply `
      -TracePath $tracePath

    Set-DatabasePackageStageCompleted -ContextDirectory $contextDirectory -DatabasePackageId $databasePackageId -Tier $Stage -PackageVersion $resolvedVersion
    Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Important `
      -Message "Promoted '$databasePackageId' '$resolvedVersion' to '$toFeed'. Ceiling='$effectiveCeilingTier'."
    } finally { if ($null -ne $lfGate -and $null -ne $lfGate.Lock) { $lfGate.Lock.Dispose() } }
  }

  END {
    Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Verbose -Message "Finished $fn for BuildId='$BuildMasterBuildId'."
  }
}

Invoke-DatabasePackageBuildMasterStage `
  -BuildToolingModulePath $BuildToolingModulePath `
  -SourcePath $SourcePath `
  -BuildMasterBuildId $BuildMasterBuildId `
  -BuildNumber $BuildNumber `
  -ExecutionId $ExecutionId `
  -ApplicationName $ApplicationName `
  -DatabaseApplication $DatabaseApplication `
  -DatabaseStream $DatabaseStream `
  -ExcludedMigrationFileNames $ExcludedMigrationFileNames `
  -Branch $Branch `
  -Stage $Stage `
  -ProGetUrl $ProGetUrl `
  -ProGetApiKeySecretName $ProGetApiKeySecretName `
  -ExperimentalFeed $ExperimentalFeed `
  -DevelopmentFeed $DevelopmentFeed `
  -IntegrationFeed $IntegrationFeed `
  -QAFeed $QAFeed `
  -ProductionFeed $ProductionFeed `
  -ExperimentalDatabaseDBConnectionStringSecretName $ExperimentalDatabaseDBConnectionStringSecretName `
  -DevelopmentDatabaseDBConnectionStringSecretName $DevelopmentDatabaseDBConnectionStringSecretName `
  -IntegrationDatabaseDBConnectionStringSecretName $IntegrationDatabaseDBConnectionStringSecretName `
  -QADatabaseDBConnectionStringSecretName $QADatabaseDBConnectionStringSecretName `
  -ProductionDatabaseDBConnectionStringSecretName $ProductionDatabaseDBConnectionStringSecretName `
  -LFReleasePhase $LFReleasePhase `
  -LFReleaseApprovalPath $LFReleaseApprovalPath `
  -LFReleaseApprovalSha256 $LFReleaseApprovalSha256 `
  -SkipRehearsal:$SkipRehearsal `
  -BlockOnDatabaseUnitTestFailure:$BlockOnDatabaseUnitTestFailure `
  -SkipApply:$SkipApply
