function Resolve-PlanningWorktreeRoot {
  <#
  .SYNOPSIS
    Resolve the _Planning worktree root that the ScopeCreep ledgers live under,
    fail-safe against silently writing to the stable (main) worktree.
  .DESCRIPTION
    Resolution order:
      1. Explicit -PlanningRoot (validated to contain
         ScopeCreepManagement\ScopeCreep-Inbox.md). Honored for sprint OR stable.
      2. Sprint context: detect a '<repo>-wt-<issue>-Sprint-<NNNN>-work-items'
         segment in one of the -ContextPath entries (current location, caller's
         script root). The Sprint token - NOT the issue number - is the stable
         anchor across repos (e.g. ATAP.Utilities-wt-110-... pairs with
         _Planning-wt-18-... because both end in 'Sprint-0009-work-items'). When a
         sprint context is detected, locate a sibling
         '_Planning*-wt-*-Sprint-<NNNN>-work-items' worktree in the repos parent,
         and failing that a widened 'OverView*.code-workspace' fallback that yields
         a sprint _Planning worktree. If a sprint context is detected but NO sprint
         _Planning worktree can be found, THROW with remediation rather than fall
         back to the stable _Planning (main) worktree.
      3. No sprint path context: take the Overview workspace file of the highest
        sprint number (Overview.SprintNNNN.code-workspace, older spellings
        accepted) and use the sprint _Planning worktree that it names. THROW when
        that file is unreadable or conflicts with a second file of the same
        sprint; never use an older sprint. When there is no such file, or it names
        no sprint _Planning worktree with an inbox, use Overview.code-workspace
        and finally <ReposParent>\_Planning for stable maintenance.
  .PARAMETER PlanningRoot
    Explicit _Planning worktree root supplied by the caller. Overrides all
    auto-resolution.
  .PARAMETER ContextPath
    Candidate paths used to detect the active sprint context (typically the
    current location and the caller's $PSScriptRoot).
  .PARAMETER ReposParent
    Fallback GitHub repos-parent folder used when no sprint context is detected
    or when the detected context does not yield a parent.
  .OUTPUTS
    PSCustomObject with PlanningRoot, Method, IsSprint, SprintToken.
  .NOTES
    AI assisted using Powershell.instructions.md as guidelines
  .LINK
    Add-ScopeCreepIdea
  #>
  [CmdletBinding()]
  [OutputType([pscustomobject])]
  param(
    [string]$PlanningRoot,

    [string[]]$ContextPath = @(),

    [string]$ReposParent
  )

  begin {
    $fn = $MyInvocation.MyCommand.Name
    $mn = 'ATAP.Utilities.BuildTooling.GitWorktree.PowerShell'
    Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Debug -Message "Entering function $fn"
    Set-StrictMode -Version Latest

    function Test-PlanningRootHasInbox {
      param([string]$Root)
      if (-not $Root) { return $false }
      $candidate = Join-Path -Path $Root -ChildPath 'ScopeCreepManagement\ScopeCreep-Inbox.md'
      return [bool](Test-Path -LiteralPath $candidate -PathType Leaf)
    }

    function Get-SprintContext {
      param([string[]]$Paths)
      foreach ($p in $Paths) {
        if (-not $p) { continue }
        $segments = $p -split '[\\/]'
        for ($i = $segments.Count - 1; $i -ge 0; $i--) {
          if ($segments[$i] -match '^(?<repo>.+)-wt-(?<issue>.+?)-(?<sprint>Sprint-\d+-work-items)$') {
            $sep = [System.IO.Path]::DirectorySeparatorChar
            $parent = if ($i -ge 1) { ($segments[0..($i - 1)] -join $sep) } else { '' }
            return [pscustomobject]@{
              SprintToken = $Matches['sprint']
              ReposParent = $parent
            }
          }
        }
      }
      return $null
    }

    # Finds the Overview workspace file of the highest sprint (SC-0278). Names are matched without
    # case and sprints compared as numbers; file time and name order never decide. Returns $null
    # when no such file exists. Throws when a file of the highest sprint is unreadable, belongs to
    # another sprint, or names other folders than a second file of the same sprint, so a caller
    # never gets an older sprint instead.
    function Get-HighestSprintOverview {
      param([string]$Path)
      if (-not (Test-Path -LiteralPath $Path -PathType Container)) { return $null }

      $preference = @{ '.sprint' = 0; '.sprint.' = 1; '-wt-sprint' = 2; 'sprint' = 3 }
      $candidates = @(
        foreach ($file in Get-ChildItem -LiteralPath $Path -File -Force -ErrorAction Stop) {
          $name = Split-Path -Path $file.FullName -Leaf
          $nameMatch = [regex]::Match($name,
            '^Overview(?<Spelling>\.Sprint\.|\.Sprint|-wt-sprint|Sprint)(?<Digits>[0-9]+)\.code-workspace$',
            'IgnoreCase, CultureInvariant')
          if ($nameMatch.Success) {
            [pscustomobject]@{
              FullName   = $file.FullName
              Name       = $name
              Sprint     = [bigint]::Parse($nameMatch.Groups['Digits'].Value)
              Preference = $preference[$nameMatch.Groups['Spelling'].Value.ToLowerInvariant()]
            }
          }
        }
      )
      if ($candidates.Count -eq 0) { return $null }

      $sprint = ($candidates | Sort-Object Sprint -Descending | Select-Object -First 1).Sprint
      $selected = $null
      foreach ($candidate in @($candidates | Where-Object Sprint -EQ $sprint | Sort-Object Preference, Name)) {
        try {
          $content = Get-Content -LiteralPath $candidate.FullName -Raw -ErrorAction Stop
          if ([string]::IsNullOrWhiteSpace($content)) { throw 'it is empty.' }
          # Workspace files may carry trailing commas, which ConvertFrom-Json rejects.
          $data = $content -replace ',\s*([}\]])', '$1' | ConvertFrom-Json -AsHashtable -ErrorAction Stop

          $folders = @(
            foreach ($folder in $data['folders']) {
              $folderPath = [string]$folder['path']
              if ([string]::IsNullOrWhiteSpace($folderPath)) { throw 'a folder path is empty.' }
              [System.IO.Path]::TrimEndingDirectorySeparator([System.IO.Path]::GetFullPath($folderPath, (Split-Path -Path $candidate.FullName -Parent)))
            }
          )
          if ($folders.Count -eq 0) { throw 'it has no folders section.' }

          # The sprint is stated by sprintEphemeral.sprintNumber or, without it, by the folder names.
          $stated = @(
            if ($data['sprintEphemeral']) { [string]$data['sprintEphemeral']['sprintNumber'] }
            foreach ($folder in $folders) {
              if ($folder -match '-Sprint-(?<Digits>[0-9]+)-work-items$') { $Matches['Digits'] }
            }
          )
          if ($stated.Count -eq 0) { throw 'it does not state its sprint.' }
          foreach ($value in $stated) {
            $number = [bigint]::Zero
            if (-not [bigint]::TryParse($value, [ref]$number) -or $number -ne $sprint) {
              throw "it states sprint '$value', expected $sprint."
            }
          }
        } catch {
          throw "Resolve-PlanningWorktreeRoot: invalid Overview workspace file of the highest sprint ${sprint}, '$($candidate.FullName)': $($_.Exception.Message) Correct it or pass -PlanningRoot explicitly."
        }

        $binding = @($folders | ForEach-Object { $_.ToUpperInvariant() } | Sort-Object -Unique) -join "`n"
        if (-not $selected) {
          $selected = [pscustomobject]@{ FullName = $candidate.FullName; Folders = $folders; Binding = $binding }
        } elseif ($binding -cne $selected.Binding) {
          throw "Resolve-PlanningWorktreeRoot: Overview workspace conflict for Sprint ${sprint}: '$($selected.FullName)' and '$($candidate.FullName)' name different folders. Correct or remove one of them, or pass -PlanningRoot explicitly."
        }
      }
      return $selected
    }

    # Finds the _Planning folder that workspace files name, for the sprint of the caller's folder
    # (-SprintToken) or, without it, the stable one.
    function Resolve-FromWorkspace {
      param(
        [string]$WorkspaceReposParent,
        [string]$SprintToken,
        [string]$WorkspaceFilter = 'OverView*.code-workspace'
      )
      if (-not $WorkspaceReposParent) { return $null }
      $found = @(
        foreach ($wsFile in @(Get-ChildItem -Path $WorkspaceReposParent -Filter $WorkspaceFilter -File -ErrorAction SilentlyContinue)) {
          $wsContent = Get-Content -LiteralPath $wsFile.FullName -Raw -ErrorAction SilentlyContinue
          if (-not $wsContent) { continue }
          foreach ($match in [regex]::Matches($wsContent, '"path"\s*:\s*"(?<Path>[^"]+)"')) {
            $candidate = $match.Groups['Path'].Value -replace '\\\\', '\' -replace '/', '\'
            if (-not [System.IO.Path]::IsPathRooted($candidate)) {
              $candidate = Join-Path -Path $WorkspaceReposParent -ChildPath $candidate
            }
            $leaf = Split-Path -Path $candidate -Leaf
            if ($leaf -notlike '_Planning*') { continue }
            $candidateSprintToken = if ($leaf -match '-wt-.*-(?<sprint>Sprint-\d+-work-items)$') { $Matches['sprint'] } else { '' }
            if ($candidateSprintToken -ne $SprintToken) { continue }
            if (Test-PlanningRootHasInbox -Root $candidate) {
              $resolved = Resolve-Path -LiteralPath $candidate -ErrorAction SilentlyContinue
              $(if ($resolved) { $resolved.Path } else { $candidate }).TrimEnd('\')
            }
          }
        }
      )
      $roots = @($found | Sort-Object -Unique)
      if ($roots.Count -gt 1) {
        throw "Resolve-PlanningWorktreeRoot: the workspace files in '$WorkspaceReposParent' name different _Planning worktrees for '$SprintToken': $($roots -join ', '). Pass -PlanningRoot explicitly."
      }
      if ($roots.Count -eq 1) { return $roots[0] }
      return $null
    }
  }

  process {
    # 1. Explicit override - honored for sprint or stable; only requires a valid inbox.
    if ($PlanningRoot) {
      if (-not (Test-PlanningRootHasInbox -Root $PlanningRoot)) {
        throw "Resolve-PlanningWorktreeRoot: explicit -PlanningRoot '$PlanningRoot' does not contain ScopeCreepManagement\ScopeCreep-Inbox.md."
      }
      $resolved = Resolve-Path -LiteralPath $PlanningRoot -ErrorAction SilentlyContinue
      $rootPath = $(if ($resolved) { $resolved.Path } else { $PlanningRoot })
      $leaf = Split-Path -Path $rootPath -Leaf
      Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Debug -Message "Resolved _Planning worktree from explicit -PlanningRoot: $rootPath"
      return [pscustomobject]@{
        PlanningRoot = $rootPath
        Method       = 'ExplicitPlanningRoot'
        IsSprint     = [bool]($leaf -match '-wt-.*-Sprint-\d+-work-items$')
        SprintToken  = $null
      }
    }

    # 2. Sprint context detection.
    $ctx = Get-SprintContext -Paths $ContextPath
    if ($ctx) {
      $sprintToken = $ctx.SprintToken
      $ctxReposParent = if ($ctx.ReposParent) { $ctx.ReposParent } elseif ($ReposParent) { $ReposParent } else { '' }

      # 2a. Sibling '_Planning*-wt-*-<sprintToken>' worktree in the repos parent.
      if ($ctxReposParent) {
        $siblings = @(
          Get-ChildItem -Path $ctxReposParent -Directory -ErrorAction SilentlyContinue |
            Where-Object { $_.Name -like "_Planning*-wt-*-$sprintToken" }
        )
        foreach ($sib in @($siblings | Sort-Object Name)) {
          if (Test-PlanningRootHasInbox -Root $sib.FullName) {
            Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Debug -Message "Resolved sprint _Planning worktree via sibling scan: $($sib.FullName)"
            return [pscustomobject]@{
              PlanningRoot = $sib.FullName
              Method       = 'SprintSiblingWorktree'
              IsSprint     = $true
              SprintToken  = $sprintToken
            }
          }
        }
      }

      # 2b. Widened workspace-file fallback - must yield a SPRINT _Planning worktree.
      $sprintFromWs = Resolve-FromWorkspace -WorkspaceReposParent $ctxReposParent -SprintToken $sprintToken
      if ($sprintFromWs) {
        Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Debug -Message "Resolved sprint _Planning worktree via workspace file: $sprintFromWs"
        return [pscustomobject]@{
          PlanningRoot = $sprintFromWs
          Method       = 'SprintWorkspaceFile'
          IsSprint     = $true
          SprintToken  = $sprintToken
        }
      }

      # 2c. Refuse to silently fall back to the stable (main) worktree in a sprint context.
      throw @"
Resolve-PlanningWorktreeRoot: detected sprint context '$sprintToken' but could not locate a sprint _Planning worktree under '$ctxReposParent'.
Refusing to fall back to the stable _Planning (main) worktree for sprint work.
Remediation: pass -PlanningRoot '<reposParent>\_Planning-wt-<issue>-$sprintToken' explicitly, or create the sprint _Planning worktree before capturing scope-creep ideas.
"@
    }

    # 3. No sprint path context detected - use the Overview workspace of the highest sprint, then stable maintenance.
    $stableParent = if ($ReposParent) { $ReposParent } else { @($ContextPath | Where-Object { $_ } | Select-Object -First 1) }
    if ($stableParent) {
      $overview = Get-HighestSprintOverview -Path $stableParent
      $sprintPlanning = @(if ($overview) {
          $overview.Folders | Where-Object { (Split-Path -Path $_ -Leaf) -match '^_Planning.*-wt-.*-Sprint-\d+-work-items$' }
        })
      $planning = $sprintPlanning | Where-Object { Test-PlanningRootHasInbox -Root $_ } | Select-Object -First 1
      if ($planning) {
        Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Important -Message "Resolved sprint _Planning worktree from sprint overview workspace file: $planning"
        return [pscustomobject]@{
          PlanningRoot = $planning
          Method       = 'SprintOverviewWorkspaceFile'
          IsSprint     = $true
          SprintToken  = [regex]::Match($planning, 'Sprint-\d+-work-items$').Value
        }
      }
      if ($sprintPlanning.Count -gt 0) {
        # Not an older sprint: callers recognize the stable result by IsSprint = $false.
        Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Warning -Message "'$($overview.FullName)' names '$($sprintPlanning -join "', '")', which has no ScopeCreepManagement\ScopeCreep-Inbox.md. Looking for the stable _Planning worktree."
      }

      $fromWs = Resolve-FromWorkspace -WorkspaceReposParent $stableParent -WorkspaceFilter 'OverView.code-workspace'
      if ($fromWs) {
        Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Important -Message "Resolved stable _Planning worktree from overview workspace file: $fromWs"
        return [pscustomobject]@{
          PlanningRoot = $fromWs
          Method       = 'StableWorkspaceFile'
          IsSprint     = $false
          SprintToken  = $null
        }
      }

      $stable = Join-Path -Path $stableParent -ChildPath '_Planning'
      if (Test-PlanningRootHasInbox -Root $stable) {
        Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Important -Message "Resolved stable _Planning worktree (no sprint context detected): $stable"
        return [pscustomobject]@{
          PlanningRoot = $stable
          Method       = 'StableReposParent'
          IsSprint     = $false
          SprintToken  = $null
        }
      }
    }

    throw "Resolve-PlanningWorktreeRoot: could not resolve any _Planning worktree (no sprint context, no workspace match, and no '_Planning\ScopeCreepManagement\ScopeCreep-Inbox.md' under '$stableParent'). Pass -PlanningRoot explicitly."
  }

  end {
    Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Debug -Message "Leaving function $fn in module $mn"
  }
}
