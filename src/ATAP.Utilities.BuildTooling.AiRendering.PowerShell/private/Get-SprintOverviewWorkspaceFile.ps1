<#
.SYNOPSIS
Finds the Overview workspace file of the highest sprint in a folder.

.DESCRIPTION
Single discovery rule for the instruction builders (SC-0278). File names are matched
without case and the sprint digits are compared as a number, so neither the file time nor
the name order decides. Supported spellings, in order of preference:

  1. Overview.SprintNNNN.code-workspace      (canonical)
  2. Overview.Sprint.NNNN.code-workspace     (transition)
  3. Overview-wt-sprintNNNN.code-workspace   (legacy)
  4. OverviewSprintNNNN.code-workspace       (legacy)

Every file of the highest sprint must be readable, carry the same sprint in
sprintEphemeral.sprintNumber, and list no worktree of another sprint. When several files
exist for that sprint they must name the same folders; only then the preferred spelling is
returned. Any violation throws. The function never falls back to an older sprint.

.PARAMETER Path
Folder that holds the Overview workspace files (the parent of the worktrees).

.OUTPUTS
System.IO.FileInfo
The selected workspace file.

.EXAMPLE
Get-SprintOverviewWorkspaceFile -Path $worktreeParent

.NOTES
AI assisted using Powershell.instructions.md as guidelines.
#>
function Get-SprintOverviewWorkspaceFile {
  [CmdletBinding()]
  [OutputType([System.IO.FileInfo])]
  param(
    [Parameter(Mandatory = $true, Position = 0,
      HelpMessage = 'Folder that holds the Overview workspace files')]
    [ValidateNotNullOrEmpty()]
    [string]$Path
  )

  $fn = 'Get-SprintOverviewWorkspaceFile'
  $mn = 'ATAP.Utilities.BuildTooling.AiRendering.PowerShell'
  $namePattern = '^Overview(?<Spelling>\.Sprint\.|\.Sprint|-wt-sprint|Sprint)(?<Digits>[0-9]+)\.code-workspace$'
  $preference = @{ '.sprint' = 0; '.sprint.' = 1; '-wt-sprint' = 2; 'sprint' = 3 }

  $candidates = @(
    foreach ($file in Get-ChildItem -LiteralPath $Path -File -Force -ErrorAction Stop) {
      $nameMatch = [regex]::Match($file.Name, $namePattern, 'IgnoreCase, CultureInvariant')
      if ($nameMatch.Success) {
        [PSCustomObject]@{
          File       = $file
          Sprint     = [bigint]::Parse($nameMatch.Groups['Digits'].Value)
          Preference = $preference[$nameMatch.Groups['Spelling'].Value.ToLowerInvariant()]
        }
      }
    }
  )
  if ($candidates.Count -eq 0) {
    throw "No Overview sprint code-workspace file found in '$Path'"
  }

  $sprint = ($candidates | Sort-Object Sprint -Descending | Select-Object -First 1).Sprint
  $highest = @($candidates | Where-Object Sprint -EQ $sprint | Sort-Object Preference, { $_.File.Name })

  $selectedBinding = $null
  foreach ($candidate in $highest) {
    $filePath = $candidate.File.FullName
    try {
      $content = Get-Content -LiteralPath $filePath -Raw -ErrorAction Stop
      # Workspace files may carry trailing commas, which ConvertFrom-Json rejects.
      $data = $content -replace ',\s*([}\]])', '$1' | ConvertFrom-Json -ErrorAction Stop

      $declaredSprint = [bigint]::Zero
      if (-not [bigint]::TryParse([string]$data.sprintEphemeral.sprintNumber, [ref]$declaredSprint) -or
        $declaredSprint -ne $sprint) {
        throw "sprintEphemeral.sprintNumber is '$($data.sprintEphemeral.sprintNumber)', expected $sprint."
      }
      if (-not $data.folders) { throw 'it has no folders section.' }

      $folders = foreach ($folder in $data.folders) {
        $folderPath = [string]$folder.path
        if ([string]::IsNullOrWhiteSpace($folderPath)) { throw 'a folder path is empty.' }
        if ($folderPath -match '-Sprint-(?<Digits>[0-9]+)-work-items[\\/]*$' -and
          [bigint]::Parse($Matches['Digits']) -ne $sprint) {
          throw "folder '$folderPath' belongs to another sprint."
        }
        [IO.Path]::TrimEndingDirectorySeparator(
          [IO.Path]::GetFullPath($folderPath, $candidate.File.DirectoryName)).ToUpperInvariant()
      }
    } catch {
      throw "Invalid Overview workspace file of the highest sprint ${sprint}, '$filePath': $($_.Exception.Message)"
    }

    $binding = @($folders | Sort-Object -Unique) -join "`n"
    if ($null -eq $selectedBinding) {
      $selectedBinding = $binding
    } elseif ($binding -cne $selectedBinding) {
      throw "Overview workspace conflict for Sprint ${sprint}: '$($highest[0].File.Name)' and '$($candidate.File.Name)' in '$Path' name different folders. Correct or remove one of them."
    }
  }

  if ($candidates.Count -gt 1) {
    Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Important -Message "Multiple Overview workspace files found; using '$($highest[0].File.Name)' of the highest sprint $sprint"
  }
  $highest[0].File
}
