#Requires -Version 7.0
function Resolve-DatabasePackageStagingRoot {
  <#
.SYNOPSIS
    Resolves the shared staging directory used for package expansion and clone backup/restore.

.DESCRIPTION
    Resolution order, first match wins:
      1. -StagingRoot, when supplied.
      2. The ATAP_DATABASE_PACKAGE_STAGING_ROOT environment variable, when set. BuildMaster sets it,
         so a pipeline run resolves exactly as it did before -StagingRoot existed.
      3. The provisioned default C:\ProgramData\ATAP\DatabasePackageStaging, when it exists. This lets an
         interactive shell rehearse without setting the environment variable first.
    An explicit value (1 or 2) that is not an existing directory fails closed; it never falls through to
    the default. When nothing resolves the function throws, or returns $null with -AllowUnresolved.

.PARAMETER StagingRoot
    Optional explicit staging directory.

.PARAMETER DefaultStagingRoot
    The provisioned default directory. Overridable for tests.

.PARAMETER AllowUnresolved
    Return $null instead of throwing when no value is supplied and the default does not exist.

.OUTPUTS
    [string] The full path of the staging directory, or $null with -AllowUnresolved.

.NOTES
    Sprint 0017, DatabaseManagement 0.1.29 rehearsal usability.
#>
  [CmdletBinding()]
  [OutputType([string])]
  param(
    [AllowEmptyString()][AllowNull()][string]$StagingRoot,
    [ValidateNotNullOrEmpty()][string]$DefaultStagingRoot = 'C:\ProgramData\ATAP\DatabasePackageStaging',
    [switch]$AllowUnresolved
  )

  begin {
    $fn = 'Resolve-DatabasePackageStagingRoot'
    $mn = 'ATAP.Utilities.DatabaseManagement.Powershell'
  }

  process {
    $environmentValue = $env:ATAP_DATABASE_PACKAGE_STAGING_ROOT
    foreach ($candidate in @(
        @{ Source = '-StagingRoot'; Value = $StagingRoot }
        @{ Source = 'ATAP_DATABASE_PACKAGE_STAGING_ROOT'; Value = $environmentValue }
      )) {
      if ([string]::IsNullOrWhiteSpace($candidate.Value)) { continue }
      if (-not (Test-Path -LiteralPath $candidate.Value -PathType Container)) {
        throw "Database package staging root from $($candidate.Source) does not exist as a directory: '$($candidate.Value)'."
      }
      Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Debug -Message "Staging root from $($candidate.Source): '$($candidate.Value)'" -Tag 'Config'
      return [IO.Path]::GetFullPath($candidate.Value)
    }
    if (Test-Path -LiteralPath $DefaultStagingRoot -PathType Container) {
      Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Debug -Message "Staging root from the provisioned default: '$DefaultStagingRoot'" -Tag 'Config'
      return [IO.Path]::GetFullPath($DefaultStagingRoot)
    }
    if ($AllowUnresolved) { return $null }
    throw "No database package staging root: pass -StagingRoot, set ATAP_DATABASE_PACKAGE_STAGING_ROOT, or provision '$DefaultStagingRoot'."
  }

  end { }
}
