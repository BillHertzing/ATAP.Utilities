#Requires -Version 7.0

BeforeAll {
  . (Join-Path $PSScriptRoot '../../private/Get-SprintGeneratedArtifactState.ps1')
  # Settings behavior is covered by SettingsLinkLifecycle.Sprint0016.Tests.ps1;
  # keep this suite isolated from the host settings entry.
  function Set-UserSettingsSymlink {
    [CmdletBinding(SupportsShouldProcess)]
    param([string]$SharedVSCodeWorktreePath, [switch]$CheckOnly, [string[]]$WorktreePaths)
    [PSCustomObject]@{ Ok = $true; Planned = $false; Changed = $false }
  }
  # Task 15.208: isolate login maintenance from the host Task Scheduler.
  function Set-SprintLoginScheduledTaskTarget {
    [CmdletBinding(SupportsShouldProcess)]
    param([string]$Boundary, [string]$ATAPUtilitiesRoot, [string]$GitRoot,
      [string]$LoginScriptPath, [string[]]$WorktreePaths, [switch]$CheckOnly)
    [PSCustomObject]@{ Ok = $true; Boundary = $Boundary; SelectionMode = 'SprintDefault';
      TargetPath = $LoginScriptPath; TargetHash = 'fixture'; Planned = [bool]$WhatIfPreference;
      Changed = $false; Tasks = @(); Rollback = @{ Attempted = $false; Succeeded = $true; Failures = @() }; Failures = @() }
  }
  if (-not (Get-Command Write-PSFMessage -ErrorAction SilentlyContinue)) {
    function global:Write-PSFMessage { param([Parameter(ValueFromRemainingArguments = $true)]$Rest) }
  }
  function Get-DbaDatabase {
    [CmdletBinding()]
    param([string]$SqlInstance, [string]$Database, [switch]$EnableException)
    throw 'Database absence verification requires an isolated mock.'
  }

  $moduleRoot = Join-Path $PSScriptRoot '..\..'
  . (Join-Path $moduleRoot 'private\Invoke-SprintEndNativeCommand.ps1')
  function Resolve-ProfileTestIacRoot {
    [CmdletBinding()]
    param([Parameter(Mandatory)][string]$UtilitiesRoot)

    function normalizedProfilePath([string]$Path) {
      [IO.Path]::GetFullPath($Path).Replace('\', '/').TrimEnd('/')
    }
    function profileWorktrees([string[]]$Output) {
      $records = [Collections.Generic.List[object]]::new()
      $record = $null
      foreach ($field in (($Output -join [Environment]::NewLine) -split '\x00|\r?\n')) {
        if ($field.StartsWith('worktree ', [StringComparison]::Ordinal)) {
          if ($null -ne $record) { $records.Add($record) }
          $record = [pscustomobject]@{ Path = $field.Substring(9); Head = ''; Branch = ''; Prunable = $false }
        } elseif ($field.StartsWith('HEAD ', [StringComparison]::Ordinal) -and $null -ne $record) {
          $record.Head = $field.Substring(5)
        } elseif ($field.StartsWith('branch ', [StringComparison]::Ordinal) -and $null -ne $record) {
          $record.Branch = $field.Substring(7)
        } elseif ($field.StartsWith('prunable', [StringComparison]::Ordinal) -and $null -ne $record) {
          $record.Prunable = $true
        }
      }
      if ($null -ne $record) { $records.Add($record) }
      $records.ToArray()
    }
    function profileSprint([string]$Branch) {
      $matches = [regex]::Matches($Branch, '(?i)(?:^|[-/])Sprint-(?<Sprint>\d{4})(?:-|$)')
      if ($matches.Count -gt 1) { throw 'ProfileDependency.AmbiguousSprintBranch' }
      if ($matches.Count -eq 1) { $matches[0].Groups['Sprint'].Value }
    }

    $common = Invoke-SprintEndNativeCommand -FilePath git -ArgumentList @('-C', $UtilitiesRoot, 'rev-parse', '--path-format=absolute', '--git-common-dir')
    $commonPaths = @($common.Output | Where-Object { -not [string]::IsNullOrWhiteSpace($_) })
    if ($commonPaths.Count -ne 1) { throw 'ProfileDependency.MissingCommonDirectory' }
    $commonPath = normalizedProfilePath $commonPaths[0]
    if ([IO.Path]::GetFileName($commonPath) -ne '.git') { throw 'ProfileDependency.UnrecognizedCommonDirectory' }
    $repositoryParent = Split-Path (Split-Path $commonPath -Parent) -Parent
    $iacAnchor = Join-Path $repositoryParent 'ATAP.IAC'
    $headResult = Invoke-SprintEndNativeCommand -FilePath git -ArgumentList @('-C', $UtilitiesRoot, 'rev-parse', 'HEAD')
    $heads = @($headResult.Output | Where-Object { -not [string]::IsNullOrWhiteSpace($_) })
    if ($heads.Count -ne 1) { throw 'ProfileDependency.MissingHead' }
    $head = $heads[0].Trim()
    $utilitiesResult = Invoke-SprintEndNativeCommand -FilePath git -ArgumentList @('-C', $UtilitiesRoot, 'worktree', 'list', '--porcelain', '-z')
    $utilities = @(profileWorktrees $utilitiesResult.Output)
    $current = @($utilities | Where-Object { -not $_.Prunable -and (normalizedProfilePath $_.Path) -ieq (normalizedProfilePath $UtilitiesRoot) })
    if ($current.Count -ne 1 -or $current[0].Head -ine $head) { throw 'ProfileDependency.CurrentWorktreeChangedOrMissing' }

    $sprint = profileSprint $current[0].Branch
    $mode = 'CurrentRegisteredBranch'
    # A source on main belongs to ATAP.IAC on main. Between two sprints no Sprint branch exists.
    $stable = -not $sprint -and $current[0].Branch -ceq 'refs/heads/main'
    if ($stable) {
      $mode = 'CurrentStableBranch'
    } elseif (-not $sprint) {
      # A clean detached build checkout can live on another volume. Bind only
      # to a unique Sprint branch registered at its exact source revision.
      $sprints = @(@(foreach ($worktree in $utilities) {
        if (-not $worktree.Prunable -and $worktree.Head -ieq $head) { profileSprint $worktree.Branch }
      }) | Sort-Object -Unique)
      if (@($sprints).Count -eq 0) { throw 'ProfileDependency.MissingSprintAuthority' }
      if (@($sprints).Count -ne 1) { throw 'ProfileDependency.AmbiguousSprintAuthority' }
      $sprint = @($sprints)[0]
      $mode = 'ExactHeadRegisteredSprintBranch'
    }
    $iacResult = Invoke-SprintEndNativeCommand -FilePath git -ArgumentList @('-C', $iacAnchor, 'worktree', 'list', '--porcelain', '-z')
    $candidates = @(profileWorktrees $iacResult.Output | Where-Object {
        -not $_.Prunable -and $(if ($stable) { $_.Branch -ceq 'refs/heads/main' } else { (profileSprint $_.Branch) -eq $sprint })
      })
    if ($candidates.Count -eq 0) { throw 'ProfileDependency.MissingMatchingSprintIac' }
    if ($candidates.Count -ne 1) { throw 'ProfileDependency.AmbiguousMatchingSprintIac' }
    [pscustomobject]@{ IacRoot = normalizedProfilePath $candidates[0].Path; SprintNumber = $sprint; Binding = $mode; CommonGitDirectory = $commonPath }
  }
  # Load the complete child-module public surface. A partial hand-maintained list
  # let commands already present in an interactive developer session mask missing
  # mock targets; the clean BuildMaster process correctly rejected those mocks.
  foreach ($publicFunction in Get-ChildItem -LiteralPath (Join-Path $moduleRoot 'public') -Filter '*.ps1' -File) {
    . $publicFunction.FullName
  }
  function Set-SprintBuildMasterPathVariables { [CmdletBinding(SupportsShouldProcess)] param([hashtable]$RepositoryRoots, [string]$BuildMasterBaseUrl) [pscustomobject]@{ errors = @() } }
  . (Join-Path $moduleRoot 'private\Get-SprintBuildMasterApplicationMap.ps1')
}

Describe 'SprintEnd typed lifecycle' -Tag 'Unit' {
  BeforeEach {
    Mock Set-SprintLoginScheduledTaskTarget { [PSCustomObject]@{ Ok = $true; Planned = $false; Changed = $false; Tasks = @(); Failures = @() } }
  }
  Context 'Test-SprintEndCommandSurface' {
    It 'returns one structured failure for a missing parameter contract' {
      function Test-Task106Command { param([string]$Present) }
      $result = Test-SprintEndCommandSurface -CommandContracts @{
        'Test-Task106Command' = @('Present', 'Missing')
      }

      $result.Ok | Should -BeFalse
      $result.Commands.Count | Should -Be 1
      $result.Commands[0].MissingParameters | Should -Be @('Missing')
      $result.Failures[0] | Should -Match 'Missing parameter'
    }

    It 'requires the profiled-remoting policy on the boundary command' {
      $result = Test-SprintEndCommandSurface -CommandContracts @{
        'Set-SprintBoundaryContext' = @('ProfiledRemotingPolicy')
      }

      $result.Ok | Should -BeTrue
      $result.Commands[0].MissingParameters | Should -BeNullOrEmpty
    }
  }

  Context 'Test-SprintEndWorktreeState' {
    BeforeEach {
      $script:repo = Join-Path $TestDrive 'repo'
      New-Item -ItemType Directory -Path $script:repo -Force | Out-Null
      git -C $script:repo init --quiet --initial-branch=48-Sprint-0010-work-items
      git -C $script:repo config user.email 'test@example.invalid'
      git -C $script:repo config user.name 'SprintEnd Test'
      Set-Content -LiteralPath (Join-Path $script:repo 'README.md') -Value 'seed'
      git -C $script:repo add .
      git -C $script:repo commit --quiet -m seed
    }

    It 'accepts a clean worktree' {
      $result = Test-SprintEndWorktreeState -WorktreePaths @($script:repo)
      $result.Ok | Should -BeTrue
      $result.PerWorktree[0].IsClean | Should -BeTrue
    }

    It 'classifies an expected workspace mutation separately' {
      Set-Content -LiteralPath (Join-Path $script:repo 'Repo.code-workspace') -Value '{}'
      $result = Test-SprintEndWorktreeState -WorktreePaths @($script:repo)
      $result.Ok | Should -BeTrue
      $result.PerWorktree[0].ExpectedChanges.Path | Should -Contain 'Repo.code-workspace'
      $result.PerWorktree[0].UnexpectedChanges | Should -BeNullOrEmpty
    }

    It 'blocks an unexpected user change' {
      Add-Content -LiteralPath (Join-Path $script:repo 'README.md') -Value 'user change'
      $result = Test-SprintEndWorktreeState -WorktreePaths @($script:repo)
      $result.Ok | Should -BeFalse
      $result.PerWorktree[0].UnexpectedChanges.Path | Should -Contain 'README.md'
    }
  }

  Context 'New-SprintEndHandoff' {
    It 'writes an idempotent sprint-specific handoff without secret or instance deletion' {
      $gitRoot = Join-Path $TestDrive 'gitroot'
      $worktree = Join-Path $gitRoot 'App-wt-42-Sprint-0010-work-items'
      New-Item -ItemType Directory -Path $worktree -Force | Out-Null
      $output = Join-Path $gitRoot 'HANDOFF.Sprint0010.md'

      $first = New-SprintEndHandoff -GitRoot $gitRoot -WorktreePaths @($worktree) -EvidenceRoot (Join-Path $TestDrive 'Evidence') -Confirm:$false
      $second = New-SprintEndHandoff -GitRoot $gitRoot -WorktreePaths @($worktree) -EvidenceRoot (Join-Path $TestDrive 'Evidence') -Confirm:$false
      $text = Get-Content -Raw -LiteralPath $output
      $code = [regex]::Match($text, '(?s)```powershell\s*(.*?)\s*```').Groups[1].Value
      $tokens = $null
      $errors = $null
      [System.Management.Automation.Language.Parser]::ParseInput($code, [ref]$tokens, [ref]$errors) | Out-Null

      $first.Changed | Should -BeTrue
      $second.Changed | Should -BeFalse
      $first.Path | Should -Be $output
      $first.SprintNumber | Should -Be '0010'
      $errors | Should -BeNullOrEmpty
      $text | Should -Match 'Remove-SprintWorktreeSafely'
      $text | Should -Not -Match 'git -C .* worktree remove'
      $text | Should -Match 'pull --ff-only'
      $text | Should -Match 'Test-SprintEndPullOverlap'
      $text | Should -Match 'branch -D'
      $text | Should -Match 'Invoke-SprintEndInfrastructureCleanup'
      $text | Should -Not -Match 'Remove-SprintDatabases'
      $text | Should -Match 'Set-SprintBoundaryContext @boundaryParams'
      $text | Should -Match "ProfiledRemotingPolicy = 'Auto'"
      $text | Should -Match 'Test-SprintEndBoundaryState @boundaryTestParams'
      $text | Should -Not -Match 'Remove-SprintBitwardenSecrets'
      $text | Should -Not -Match 'Remove-DeveloperSqlServerInstances'
      $text | Should -Match 'Remove-Item @handoffRemovalParams'
      $text | Should -Match ([regex]::Escape("LiteralPath = '$output'"))
    }

    It 'carries the actual sprint WorktreePaths into the boundary reset call, BEFORE any worktree is removed (CP06-D01/D02, Task 13.20.a)' {
      # Regression for the Sprint 0012 close incident (CP06-D01): the generated
      # handoff previously omitted -WorktreePaths from the embedded
      # Set-SprintBoundaryContext call, so the resumed command had nothing to
      # retarget. It must now carry the exact worktree list this function was
      # called with, and the reset must happen before worktree removal so the
      # sprint worktrees still exist on disk when it runs.
      $gitRoot = Join-Path $TestDrive 'gitroot-worktreepaths'
      $worktreeOne = Join-Path $gitRoot 'App-wt-42-Sprint-0011-work-items'
      $worktreeTwo = Join-Path $gitRoot 'Other-wt-43-Sprint-0011-work-items'
      New-Item -ItemType Directory -Path $worktreeOne, $worktreeTwo -Force | Out-Null
      $output = Join-Path $gitRoot 'HANDOFF.Sprint0011.md'

      $result = New-SprintEndHandoff -GitRoot $gitRoot -WorktreePaths @($worktreeOne, $worktreeTwo) -EvidenceRoot (Join-Path $TestDrive 'Evidence') -Confirm:$false
      $text = Get-Content -Raw -LiteralPath $output
      $code = [regex]::Match($text, '(?s)```powershell\s*(.*?)\s*```').Groups[1].Value
      $tokens = $null
      $parseErrors = $null
      [System.Management.Automation.Language.Parser]::ParseInput($code, [ref]$tokens, [ref]$parseErrors) | Out-Null

      $result.Changed | Should -BeTrue
      $parseErrors | Should -BeNullOrEmpty

      # Both worktree paths must appear as literal entries inside the embedded
      # $boundaryParams.WorktreePaths array -- never omitted, never rediscovered
      # by a disk rescan.
      $text | Should -Match ([regex]::Escape("'$worktreeOne'"))
      $text | Should -Match ([regex]::Escape("'$worktreeTwo'"))
      $text | Should -Match 'WorktreePaths\s*=\s*@\('
      $text | Should -Match '\$boundaryResetResult = Set-SprintBoundaryContext @boundaryParams'
      $text | Should -Match 'if \(@\(\$boundaryResetResult\.Errors\)\.Count -gt 0\)'

      # Ordering: the boundary reset block must appear in the script BEFORE the
      # first safe teardown command.
      $boundaryResetIndex = $code.IndexOf('Set-SprintBoundaryContext @boundaryParams')
      $firstRemoveIndex = $code.IndexOf('Remove-SprintWorktreeSafely')
      $boundaryResetIndex | Should -BeGreaterThan -1
      $firstRemoveIndex | Should -BeGreaterThan -1
      $boundaryResetIndex | Should -BeLessThan $firstRemoveIndex
    }

    It 'requires WorktreePaths and rejects an omitted/empty list rather than silently generating a handoff with nothing to retarget (CP06-D01, Task 13.20.a)' {
      $gitRoot = Join-Path $TestDrive 'gitroot-omitted-worktreepaths'
      New-Item -ItemType Directory -Path $gitRoot -Force | Out-Null

      $worktreeParameter = (Get-Command New-SprintEndHandoff).Parameters['WorktreePaths']
      $parameterAttributes = @($worktreeParameter.Attributes | Where-Object { $_ -is [System.Management.Automation.ParameterAttribute] })
      @($parameterAttributes | Where-Object Mandatory).Count | Should -Be 0

      { New-SprintEndHandoff -GitRoot $gitRoot -EvidenceRoot (Join-Path $TestDrive 'Evidence') -Confirm:$false } | Should -Throw '*requires at least one WorktreePaths entry*'
      { New-SprintEndHandoff -GitRoot $gitRoot -WorktreePaths @() -EvidenceRoot (Join-Path $TestDrive 'Evidence') -Confirm:$false } | Should -Throw '*requires at least one WorktreePaths entry*'
      { New-SprintEndHandoff -GitRoot $gitRoot -WorktreePaths @('') -EvidenceRoot (Join-Path $TestDrive 'Evidence') -Confirm:$false } | Should -Throw '*must not be null, empty, or whitespace*'
    }
  }

  Context 'Test-SprintEndPullOverlap' {
    It 'blocks a stable pull when a local path also changed remotely' {
      Mock Invoke-SprintEndNativeCommand {
        $argsText = $ArgumentList -join ' '
        $output = switch -Regex ($argsText) {
          'status --porcelain' { @(' M claude-settings.json', '?? local-only.txt'); break }
          'diff --name-only' { @('claude-settings.json', 'remote-only.txt'); break }
          default { @() }
        }
        [PSCustomObject]@{
          FilePath = $FilePath; ArgumentList = $ArgumentList; ExitCode = 0
          Output = $output; Succeeded = $true
        }
      }

      $repo = Join-Path $TestDrive 'stable'
      New-Item -ItemType Directory -Path $repo -Force | Out-Null
      $result = Test-SprintEndPullOverlap -RepoPath $repo

      $result.Ok | Should -BeFalse
      $result.Overlap | Should -Be @('claude-settings.json')
      $result.LocalPaths | Should -Contain 'local-only.txt'
    }
  }

  Context 'Invoke-SprintEndOverviewClose' {
    BeforeEach {
      Mock Update-OverviewWorkspaceStableInfo {
        [PSCustomObject]@{ errors = @(); wasChanged = $true }
      }
      Mock Remove-OverviewSprintWorkspace {
        [PSCustomObject]@{ WasArchived = $true; SourceRemoved = $true }
      }
    }

    It 'uses the parent overview files and real cmdlet contracts' {
      $planning = Join-Path $TestDrive '_Planning-wt-20-Sprint-0010-work-items'
      New-Item -ItemType Directory -Path $planning -Force | Out-Null
      Set-Content -LiteralPath (Join-Path $TestDrive 'Overview.Sprint0010.code-workspace') -Value '{}'

      $result = Invoke-SprintEndOverviewClose `
        -GitRoot $TestDrive -PlanningRoot $planning -SprintNumber 10 -Confirm:$false

      $result.Ok | Should -BeTrue
      $result.SourceWorkspacePath | Should -Be (Join-Path $TestDrive 'Overview.Sprint0010.code-workspace')
      Should -Invoke Update-OverviewWorkspaceStableInfo -Times 1 -ParameterFilter {
        $RootWorkspacePath -eq (Join-Path $TestDrive 'Overview.code-workspace') -and
        $SourceWorkspacePath -eq (Join-Path $TestDrive 'Overview.Sprint0010.code-workspace')
      }
      Should -Invoke Remove-OverviewSprintWorkspace -Times 1 -ParameterFilter {
        $SprintNumber -eq 10 -and $ArchiveDirectoryPath -like '*SprintRetrospective*WorkspaceArchive'
      }
    }

    It 'prefers the exact closing sprint workspace and ignores stale older overview artifacts' {
      $planning = Join-Path $TestDrive '_Planning-wt-52-Sprint-0011-work-items'
      New-Item -ItemType Directory -Path $planning -Force | Out-Null
      Set-Content -LiteralPath (Join-Path $TestDrive 'Overview.Sprint0011.code-workspace') -Value '{}'
      Set-Content -LiteralPath (Join-Path $TestDrive 'OverviewSprint0008.code-workspace') -Value '{}'

      $result = Invoke-SprintEndOverviewClose `
        -GitRoot $TestDrive -PlanningRoot $planning -SprintNumber 11 -Confirm:$false

      $result.SourceWorkspacePath | Should -Be (Join-Path $TestDrive 'Overview.Sprint0011.code-workspace')
      Should -Invoke Update-OverviewWorkspaceStableInfo -Times 1 -ParameterFilter {
        $SourceWorkspacePath -eq (Join-Path $TestDrive 'Overview.Sprint0011.code-workspace')
      }
      Should -Invoke Remove-OverviewSprintWorkspace -Times 1 -ParameterFilter {
        $SourceWorkspacePath -eq (Join-Path $TestDrive 'Overview.Sprint0011.code-workspace')
      }
    }
  }

  Context 'Invoke-SprintEndOverviewClose archive and resume' {
    BeforeEach {
      $script:overviewRoot = Join-Path $TestDrive ([guid]::NewGuid().ToString('N').Substring(0, 8))
      $script:overviewPlanning = Join-Path $overviewRoot '_Planning-wt-20-Sprint-0010-work-items'
      $script:overviewSource = Join-Path $overviewRoot 'Overview.Sprint0010.code-workspace'
      $script:overviewCopy = Join-Path $overviewPlanning 'SprintRetrospective\WorkspaceArchive\Overview.Sprint0010.code-workspace'
      $null = New-Item -ItemType Directory -Path $overviewPlanning -Force
      Set-Content -LiteralPath $overviewSource -Value '{"folders":[]}'
      $script:overviewParameters = @{ GitRoot = $overviewRoot; PlanningRoot = $overviewPlanning; SprintNumber = 10; Confirm = $false }
      $script:updateErrors = @()
      Mock Update-OverviewWorkspaceStableInfo { [PSCustomObject]@{ errors = $script:updateErrors; wasChanged = $true } }
    }

    It 'copies the workspace without touching the originals, then finishes and can be repeated' {
      (Invoke-SprintEndOverviewClose @overviewParameters -ArchiveOnly -WhatIf).ArchiveWorkspacePath | Should -Be $overviewCopy
      $overviewCopy | Should -Not -Exist
      1..2 | ForEach-Object { (Invoke-SprintEndOverviewClose @overviewParameters -ArchiveOnly).Ok | Should -BeTrue }
      $overviewCopy | Should -Exist
      $overviewSource | Should -Exist
      Should -Invoke Update-OverviewWorkspaceStableInfo -Times 0 -Exactly

      (Invoke-SprintEndOverviewClose @overviewParameters).Ok | Should -BeTrue
      $overviewSource | Should -Not -Exist
      (Invoke-SprintEndOverviewClose @overviewParameters).AlreadyClosed | Should -BeTrue
      (Invoke-SprintEndOverviewClose @overviewParameters -ArchiveOnly).AlreadyClosed | Should -BeTrue
      Should -Invoke Update-OverviewWorkspaceStableInfo -Times 1 -Exactly
    }

    It 'refuses an archive copy that no longer matches the workspace' {
      $null = Invoke-SprintEndOverviewClose @overviewParameters -ArchiveOnly
      Add-Content -LiteralPath $overviewSource -Value ' '
      { Invoke-SprintEndOverviewClose @overviewParameters -ArchiveOnly } | Should -Throw '*differs from*'
      $overviewSource | Should -Exist
    }

    It 'keeps the workspace when the parent workspace could not be updated' {
      $script:updateErrors = @('locked')
      (Invoke-SprintEndOverviewClose @overviewParameters).Ok | Should -BeFalse
      $overviewSource | Should -Exist
    }
  }

  Context 'Save-SprintHistoryArtifacts' {
    It 'archives the dotted artifact set and is idempotent' {
      $planning = Join-Path $TestDrive '_Planning-wt-20-Sprint-0010-work-items'
      New-Item -ItemType Directory -Path $planning -Force | Out-Null
      foreach ($name in @(
          'Tasks.Sprint0010.md',
          'Tasks.Sprint0010.html',
          'Tasks.Sprint0010.Accomplished.html',
          'Tasks.Sprint0010.ProceduralDetails.html'
        )) {
        Set-Content -LiteralPath (Join-Path $planning $name) -Value $name
      }

      $first = Save-SprintHistoryArtifacts -PlanningRoot $planning -SprintNumber 10 -Confirm:$false
      $second = Save-SprintHistoryArtifacts -PlanningRoot $planning -SprintNumber 10 -Confirm:$false

      $first.Ok | Should -BeTrue
      $first.Files.Count | Should -Be 4
      @($first.Files | Where-Object Copied).Count | Should -Be 4
      @($second.Files | Where-Object Copied).Count | Should -Be 0
    }
  }

  Context 'Restore-SprintHistoryArtifacts' {
    It 'restores explicit historical content and preserves a different existing file' {
      $planning = Join-Path $TestDrive 'history-planning'
      New-Item -ItemType Directory -Path $planning -Force | Out-Null
      git -C $planning init --quiet --initial-branch=main
      git -C $planning config user.email 'test@example.invalid'
      git -C $planning config user.name 'Sprint History Test'
      Set-Content -LiteralPath (Join-Path $planning 'TASKS.md') -Value 'historical board'
      Set-Content -LiteralPath (Join-Path $planning 'Tasks.Accomplished.html') -Value 'historical accomplished'
      Set-Content -LiteralPath (Join-Path $planning 'TASKS_V2.md') -Value 'historical variant'
      git -C $planning add .
      git -C $planning commit --quiet -m seed
      $sourceRef = (git -C $planning rev-parse HEAD).Trim()

      $first = Restore-SprintHistoryArtifacts `
        -PlanningRoot $planning `
        -SprintNumber 9 `
        -SourceRef $sourceRef `
        -SourcePath @('TASKS.md', 'Tasks.Accomplished.html') `
        -NotebookPath 'SprintRetrospective/Sprint0009.ipynb' `
        -Confirm:$false

      $first.Ok | Should -BeTrue
      @($first.Files | Where-Object Status -eq 'Restored').Count | Should -Be 2
      Test-Path -LiteralPath $first.ManifestPath | Should -BeTrue

      $variant = Restore-SprintHistoryArtifacts `
        -PlanningRoot $planning `
        -SprintNumber 9 `
        -SourceRef $sourceRef `
        -SourcePath @('TASKS_V2.md') `
        -NotebookPath 'SprintRetrospective/Sprint0009.ipynb' `
        -Confirm:$false
      $variant.Ok | Should -BeTrue
      $variant.Files[0].Status | Should -Be 'Restored'
      $manifest = Get-Content -Raw -LiteralPath $first.ManifestPath | ConvertFrom-Json
      $manifest.SourcePaths.Count | Should -Be 3

      Set-Content -LiteralPath (Join-Path $first.HistoryRoot 'TASKS.md') -Value 'preserve me'
      $second = Restore-SprintHistoryArtifacts `
        -PlanningRoot $planning `
        -SprintNumber 9 `
        -SourceRef $sourceRef `
        -SourcePath @('TASKS.md') `
        -NotebookPath 'SprintRetrospective/Sprint0009.ipynb' `
        -Confirm:$false

      $second.Ok | Should -BeFalse
      $second.Files[0].Status | Should -Be 'PreservedConflict'
      Get-Content -Raw -LiteralPath (Join-Path $first.HistoryRoot 'TASKS.md') |
        Should -Match 'preserve me'
    }
  }

  Context 'Test-SprintCheckpointCoverage' {
    It 'discovers a final checkpoint using canonical Planning paths only' {
      $planning = Join-Path $TestDrive 'checkpoint-planning'
      $conversationRoot = Join-Path $planning 'SprintWorkSessionConversations'
      $rosterRoot = Join-Path $planning 'SprintWorkSessionRoster'
      $worktree = Join-Path $TestDrive 'SharedVSCode-wt-48-Sprint-0010-work-items'
      New-Item -ItemType Directory -Path $conversationRoot, $rosterRoot, $worktree -Force | Out-Null
      $archive = Join-Path $conversationRoot 'checkpoint.7z'
      Set-Content -LiteralPath $archive -Value 'reachable archive'
      $entry = [ordered]@{
        SprintN = '0010'
        RecordedAt = '2026-06-20T17:00:00-06:00'
        Agent = 'Codex'
        WorktreeName = Split-Path -Path $worktree -Leaf
        ConversationArchivePath = $archive
        ConversationArchiveSha256 = 'CONVERSATION-HASH'
        MemorySnapshotCreated = $false
        MemorySkipReason = 'Agent has no on-disk memory store.'
      }
      $entry | ConvertTo-Json -Compress |
        Set-Content -LiteralPath (Join-Path $rosterRoot 'SprintWorkSessionRoster-0010.jsonl')

      $evidence = @([pscustomobject]@{
          WorktreeName = $entry.WorktreeName
          CheckpointRecordedAt = $entry.RecordedAt
          ManifestRecordedAtUtc = $entry.RecordedAt
          Artifacts = @([pscustomobject]@{
              Kind = 'Conversation'
              ArchiveSha256 = 'CONVERSATION-HASH'
              Replicas = @(
                [pscustomobject]@{ Kind = 'Primary'; Path = 'C:\CorpusFixture\checkpoint.7z'; Status = 'Present'; VerifiedSha256 = 'CONVERSATION-HASH'; VerifiedAtUtc = $entry.RecordedAt },
                [pscustomobject]@{ Kind = 'DropboxMirror'; Path = 'C:\CorpusMirrorFixture\checkpoint.7z'; Status = 'CopiedLocally'; VerifiedSha256 = 'CONVERSATION-HASH'; VerifiedAtUtc = $entry.RecordedAt }
              )
            })
        })
      $result = Test-SprintCheckpointCoverage `
        -PlanningRoot $planning -SprintNumber 10 -WorktreePaths @($worktree) `
        -ExternalDurabilityEvidence $evidence

      $result.Ok | Should -BeTrue
      $result.PerWorktree[0].Agent | Should -Be 'Codex'
      $result.PerWorktree[0].ConversationArchiveReachable | Should -BeTrue
      $result.PerWorktree[0].MemoryState | Should -Be 'AgentHasNoMemorySnapshot'
      $result.PerWorktree[0].ExternalDurabilityState | Should -Be 'Verified'
      $result.PerWorktree[0].GitDurability | Should -Be 'RosterMetadataOnly'
      $result.PerWorktree[0].RawArtifactsGitTracked | Should -BeFalse
      ($result | ConvertTo-Json -Depth 6) | Should -Not -Match '\\.codex|\\.claude|\\.gemini'
    }
  }

  Context 'Save-SprintEndSessionTail' {
    It 'commits only roster metadata when git add succeeds and leaves ignored raw archives outside git' {
      $planning = Join-Path $TestDrive 'stable-planning'
      New-Item -ItemType Directory -Path $planning -Force | Out-Null
      $script:tailNativeCalls = [System.Collections.Generic.List[string]]::new()
      Mock Save-SprintWorkSession {
        [pscustomobject]@{
          ConversationArchiveCreated = $true
          ConversationArchiveSha256 = 'CONVERSATION-HASH'
          ConversationFileCount = 3
          ConversationArchiveEntryCount = 4
          MemorySnapshotCreated = $false
          MemorySkipKind = 'None'
        }
      }
      Mock Invoke-SprintEndNativeCommand {
        $argsText = $ArgumentList -join ' '
        [void]$script:tailNativeCalls.Add($argsText)
        $output = switch -Regex ($argsText) {
          'branch --show-current' { @('main'); break }
          'status --porcelain' { @('?? SprintWorkSessionRoster/entry.jsonl'); break }
          'rev-parse HEAD' { @('abc123'); break }
          default { @('ok') }
        }
        [PSCustomObject]@{
          FilePath = $FilePath
          ArgumentList = $ArgumentList
          ExitCode = 0
          Output = $output
          Succeeded = $true
        }
      }

      $result = Save-SprintEndSessionTail `
        -PlanningRoot $planning `
        -SprintNumber 10 `
        -Agent Codex `
        -SessionId 'session-id' `
        -Confirm:$false

      $result.Ok | Should -BeTrue
      $result.Committed | Should -BeTrue
      $result.CommitHash | Should -Be 'abc123'
      $result.Pushed | Should -BeFalse
      $result.GitDurability | Should -Be 'RosterMetadataOnly'
      $result.RawArtifactsGitTracked | Should -BeFalse
      $result.ExternalDurabilityState | Should -Be 'PendingEvidence'
      $result.Checkpoint.ConversationFileCount | Should -Be 3
      Should -Invoke Save-SprintWorkSession -Times 1 -ParameterFilter {
        $Agent -eq 'Codex' -and
        $SprintN -eq '0010' -and
        $PlanningRoot -eq $planning -and
        $AllowMainFallback
      }
      ($script:tailNativeCalls -join "`n") |
        Should -Match 'add -- SprintWorkSessionRoster'
      ($script:tailNativeCalls -join "`n") |
        Should -Not -Match 'add -- .*SprintWorkSessionConversations|add -- .*SprintWorkSessionMemorys'
      ($script:tailNativeCalls -join "`n") | Should -Not -Match 'push'
    }

    It 'rejects a final-tail checkpoint whose sidecar-aware entry count is incomplete' {
      $planning = Join-Path $TestDrive 'stable-planning-incomplete'
      New-Item -ItemType Directory -Path $planning -Force | Out-Null
      Mock Save-SprintWorkSession {
        [pscustomobject]@{
          ConversationArchiveCreated = $true
          ConversationArchiveSha256 = 'CONVERSATION-HASH'
          ConversationFileCount = 3
          ConversationArchiveEntryCount = 3
          MemorySnapshotCreated = $false
        }
      }
      Mock Invoke-SprintEndNativeCommand {
        [pscustomobject]@{ ExitCode = 0; Output = @('main'); Succeeded = $true }
      }

      {
        Save-SprintEndSessionTail -PlanningRoot $planning -SprintNumber 10 -Agent Codex -SessionId 'session-id' -Confirm:$false
      } | Should -Throw '*complete sidecar-aware checkpoint result*'
    }
  }

  Context 'Test-SprintEndBoundaryState' {
    It 'reports a prohibited process environment variable without exposing its value' {
      $name = 'TASK106_FAKE_SECRET'
      try {
        [Environment]::SetEnvironmentVariable($name, 'do-not-report', 'Process')
        $result = Test-SprintEndBoundaryState `
          -GitRoot $TestDrive `
          -SearchRoots @() `
          -ProfilePaths @() `
          -ProhibitedEnvironmentVariableNames @($name)

        $result.Ok | Should -BeFalse
        $result.Failures | Should -Contain 'SecretEnvironmentVariables'
        $result.SecretEnvironmentVariables[0].Name | Should -Be $name
        ($result | ConvertTo-Json -Depth 6) | Should -Not -Match 'do-not-report'
      } finally {
        [Environment]::SetEnvironmentVariable($name, $null, 'Process')
      }
    }

    It 'keeps secret-bearing settings out of the process-environment profile' -Tag 'RelocatedProfile49' {
      $resolvedModuleRoot = (Resolve-Path -LiteralPath $moduleRoot).Path
      $profileRoot = Join-Path (Split-Path $resolvedModuleRoot -Parent) 'ATAP.Utilities.PowerShell\Profiles'
      $environmentProfile = Get-Content -Raw -LiteralPath (Join-Path $profileRoot 'global_EnvironmentVariables.ps1')
      $utilitiesRepoRoot = Split-Path (Split-Path $resolvedModuleRoot -Parent) -Parent
      $dependency = Resolve-ProfileTestIacRoot -UtilitiesRoot $utilitiesRepoRoot
      $iacRoot = $dependency.IacRoot
      $userProfile = Get-Content -Raw -LiteralPath (Join-Path $iacRoot 'Windows\ProfileTemplates\CurrentUserAllHostsV7CoreProfile.ps1')

      foreach ($secretKey in @(
          'DropboxAccessTokenConfigRootKey',
          'JENKINS_API_TOKENConfigRootKey',
          'BW_APP_PASSWORDConfigRootKey',
          'BW_MASTER_PASSWORDConfigRootKey',
          'VAULT_TOKENConfigRootKey',
          'CHATGPT_API_TOKENConfigRootKey',
          'PERPLEXITY_API_KEYConfigRootKey',
          'HYDRUS_ACCESS_KEYConfigRootKey'
        )) {
        $environmentProfile | Should -Not -Match ([regex]::Escape("['$secretKey']"))
      }
      $userProfile | Should -Match 'ATAP\.Utilities\.PowerShell'
      $userProfile | Should -Match 'Process environment setup was skipped'
    }

    Context 'profile dependency source resolution' -Tag 'RelocatedProfile49' {
      BeforeEach {
        $artifactRoot = [Environment]::GetEnvironmentVariable('ARTIFACTS_PATH', 'Process')
        if (-not $artifactRoot) { $artifactRoot = [Environment]::GetEnvironmentVariable('ARTIFACTS_PATH', 'User') }
        if (-not $artifactRoot) { throw 'ARTIFACTS_PATH is required for profile metadata cases.' }
        $script:p49Root = Join-Path $artifactRoot 'Sprint0017/Task17.66.c/RelocatedProfile49/Run01/MetadataOnly'
        $script:p49Source = Join-Path $script:p49Root 'repositories/ATAP.Utilities-source'
        $script:p49Detached = Join-Path $script:p49Root 'artifacts/ReleaseCheckout'
        $script:p49Common = Join-Path $script:p49Root 'repositories/ATAP.Utilities/.git'
        $script:p49Anchor = Join-Path $script:p49Root 'repositories/ATAP.IAC'
        $script:p49Iac = Join-Path $script:p49Root 'dependencies/IAC source with spaces'
        $script:p49Head = 'a' * 40
        $script:p49Utilities = @(
          "worktree $script:p49Source", "HEAD $script:p49Head",
          'branch refs/heads/source-Sprint-0042-work-items', '',
          "worktree $script:p49Detached", "HEAD $script:p49Head", 'detached', ''
        ) -join [char]0
        $script:p49IacMetadata = @(
          "worktree $script:p49Anchor", ('HEAD ' + ('b' * 40)), 'branch refs/heads/main', '',
          "worktree $script:p49Iac", ('HEAD ' + ('c' * 40)), 'branch refs/heads/iac-Sprint-0042-work-items', ''
        ) -join [char]0

        Mock Invoke-SprintEndNativeCommand {
          if ($FilePath -ne 'git' -or $ArgumentList.Count -lt 3 -or $ArgumentList[0] -ne '-C') {
            throw 'Unexpected fixture native command.'
          }
          $requestedRoot = [IO.Path]::GetFullPath($ArgumentList[1])
          $tail = $ArgumentList[2..($ArgumentList.Count - 1)] -join ' '
          $answer = if ($requestedRoot -ieq [IO.Path]::GetFullPath($script:p49Source) -or
                        $requestedRoot -ieq [IO.Path]::GetFullPath($script:p49Detached)) {
            switch ($tail) {
              'rev-parse --path-format=absolute --git-common-dir' { $script:p49Common }
              'rev-parse HEAD' { $script:p49Head }
              'worktree list --porcelain -z' { $script:p49Utilities }
              default { throw 'Unexpected fixture Utilities Git query.' }
            }
          } elseif ($requestedRoot -ieq [IO.Path]::GetFullPath($script:p49Anchor) -and $tail -eq 'worktree list --porcelain -z') {
            $script:p49IacMetadata
          } else { throw 'Unexpected fixture dependency Git query.' }
          [pscustomobject]@{ Output = @($answer); ExitCode = 0; Succeeded = $true }
        }
      }

      It 'selects the current registered Sprint dependency without relying on a checkout leaf' {
        $result = Resolve-ProfileTestIacRoot -UtilitiesRoot $script:p49Source

        $result.SprintNumber | Should -Be '0042'
        $result.Binding | Should -Be 'CurrentRegisteredBranch'
        $result.IacRoot | Should -Be ($script:p49Iac.Replace('\', '/'))
      }

      It 'selects ATAP.IAC on main for a source on main, also when no Sprint branch exists' {
        $script:p49Utilities = $script:p49Utilities.Replace('branch refs/heads/source-Sprint-0042-work-items', 'branch refs/heads/main')

        $result = Resolve-ProfileTestIacRoot -UtilitiesRoot $script:p49Source

        $result.Binding | Should -Be 'CurrentStableBranch'
        $result.SprintNumber | Should -BeNullOrEmpty
        $result.IacRoot | Should -Be ($script:p49Anchor.Replace('\', '/'))
      }

      It 'resolves a detached relocated checkout through its common repository and exact source revision' {
        $result = Resolve-ProfileTestIacRoot -UtilitiesRoot $script:p49Detached

        $result.IacRoot | Should -Be ($script:p49Iac.Replace('\', '/'))
        $result.Binding | Should -Be 'ExactHeadRegisteredSprintBranch'
        Should -Invoke Invoke-SprintEndNativeCommand -Times 1 -Exactly -ParameterFilter {
          [IO.Path]::GetFullPath($ArgumentList[1]) -ieq [IO.Path]::GetFullPath($script:p49Anchor)
        }
      }

      It 'refuses a missing or prunable Sprint dependency instead of selecting the stable profile' {
        $script:p49IacMetadata += ('prunable fixture dependency unavailable' + [char]0)

        { Resolve-ProfileTestIacRoot -UtilitiesRoot $script:p49Detached } |
          Should -Throw '*ProfileDependency.MissingMatchingSprintIac*'
      }

      It 'refuses two registered IAC dependencies for the selected Sprint' {
        $second = Join-Path $script:p49Root 'dependencies/another IAC'
        $script:p49IacMetadata += (@(
          "worktree $second", ('HEAD ' + ('d' * 40)), 'branch refs/heads/another-Sprint-0042-work-items', ''
        ) -join [char]0)

        { Resolve-ProfileTestIacRoot -UtilitiesRoot $script:p49Detached } |
          Should -Throw '*ProfileDependency.AmbiguousMatchingSprintIac*'
      }

      It 'refuses ambiguous Sprint authority for a detached source revision' {
        $other = Join-Path $script:p49Root 'repositories/other source'
        $script:p49Utilities += (@(
          "worktree $other", "HEAD $script:p49Head", 'branch refs/heads/source-Sprint-0043-work-items', ''
        ) -join [char]0)

        { Resolve-ProfileTestIacRoot -UtilitiesRoot $script:p49Detached } |
          Should -Throw '*ProfileDependency.AmbiguousSprintAuthority*'
        Should -Invoke Invoke-SprintEndNativeCommand -Times 0 -Exactly -ParameterFilter {
          [IO.Path]::GetFullPath($ArgumentList[1]) -ieq [IO.Path]::GetFullPath($script:p49Anchor)
        }
      }

      It 'refuses a detached source revision with no registered Sprint authority' {
        $script:p49Utilities = $script:p49Utilities.Replace('branch refs/heads/source-Sprint-0042-work-items', 'detached')

        { Resolve-ProfileTestIacRoot -UtilitiesRoot $script:p49Detached } |
          Should -Throw '*ProfileDependency.MissingSprintAuthority*'
      }
    }

    It 'verifies managed developer and service-account profiles when ProfilePaths is not supplied' {
      $gitRoot = Join-Path $TestDrive 'gitroot-managed-profiles'
      $utilRoot = Join-Path $gitRoot 'ATAP.Utilities'
      $iacRoot = Join-Path $gitRoot 'ATAP.IAC'
      $developerHome = Join-Path $TestDrive 'alice-home'
      $serviceHome = Join-Path $TestDrive 'svc-home'
      $developerSource = Join-Path $iacRoot 'Windows\ProfileTemplates\CurrentUserAllHostsV7CoreProfile.ps1'
      $serviceSource = Join-Path $iacRoot 'Windows\ProfileTemplates\ProfileForServiceAccountUsers.ps1'
      $developerProfile = Join-Path $developerHome 'Documents\PowerShell\profile.ps1'
      $serviceProfile = Join-Path $serviceHome 'Documents\PowerShell\profile.ps1'
      New-Item -ItemType Directory -Path (Split-Path $developerSource -Parent), (Split-Path $developerProfile -Parent), (Split-Path $serviceProfile -Parent) -Force | Out-Null
      Set-Content -LiteralPath $developerSource -Value '# developer stable profile' -Encoding UTF8
      Set-Content -LiteralPath $serviceSource -Value '# service stable profile' -Encoding UTF8
      try {
        # Symbolic-link creation needs elevation or Developer Mode; restricted
        # accounts (e.g. SvcBuildmaster) cannot do it (Task 12.46 / exec 17480).
        New-Item -ItemType SymbolicLink -Path $developerProfile -Target $developerSource -Force -ErrorAction Stop | Out-Null
        New-Item -ItemType SymbolicLink -Path $serviceProfile -Target $serviceSource -Force -ErrorAction Stop | Out-Null
      } catch {
        Set-ItResult -Skipped -Because "symbolic-link creation is unavailable for this account: $($_.Exception.Message)"
        return
      }

      Mock Set-SprintBoundaryUserProfiles {
        [PSCustomObject]@{
          Ok = $true
          Profiles = @(
            [PSCustomObject]@{
              Kind = 'Developer'; Identity = 'alice'; ProfilePath = $developerProfile; SourcePath = $developerSource; Skipped = $false; Warning = $null
            },
            [PSCustomObject]@{
              Kind = 'ServiceAccount'; Identity = 'SvcBuildmaster'; ProfilePath = $serviceProfile; SourcePath = $serviceSource; Skipped = $false; Warning = $null
            }
          )
          Warnings = @()
          Failures = @()
        }
      }

      $result = Test-SprintEndBoundaryState `
        -GitRoot $gitRoot `
        -SearchRoots @() `
        -ATAPUtilitiesRoot $utilRoot `
        -ATAPIACRoot $iacRoot `
        -ProhibitedEnvironmentVariableNames @()

      $result.Ok | Should -BeTrue
      @($result.Profiles | Where-Object Kind -NE 'General').Count | Should -Be 2
      $result.ManagedProfileFailures | Should -BeNullOrEmpty
      Test-Path -LiteralPath (Join-Path $utilRoot 'src\ATAP.Utilities.PowerShell\Profiles') |
        Should -BeFalse
    }
  }

  Context 'Invoke-SprintEndInfrastructureCleanup' {
    BeforeEach {
      # SC-0288 / Task 13.66.b: the cleanup cmdlet's BuildMaster admin SecretName
      # is host-suffixed from the placement map and fails closed when placement
      # is unknown, so this context must declare placement.
      $script:oldConfigRootKeys = $global:configRootKeys
      $script:oldSettings = $global:Settings
      $global:configRootKeys = @{ ServicePlacementMapConfigRootKey = 'ServicePlacementMap' }
      $global:Settings = @{ ServicePlacementMap = @{ BuildMaster = 'utat022'; ProGet = 'utat022' } }

      Mock Test-SprintInfrastructureHealth {
        [PSCustomObject]@{ AllOk = $true; Failures = @() }
      }
      Mock Remove-SprintDatabases {
        foreach ($developer in $DeveloperNames) {
          foreach ($instance in @("Dev$developer", "Exp$developer")) {
            foreach ($database in @('ATAPUtilities', 'AceCommander')) {
              [PSCustomObject]@{ instanceName = $instance; database = $database; instanceReady = $true;
                dropped = $true; skipped = $false; dryRun = $false; error = $null }
            }
          }
        }
      }
      Mock Get-DbaDatabase { }
      Mock Clear-BuildMasterSprintVariables {
        [PSCustomObject]@{ variablesCleared = @('App/SprintNumber'); errors = @() }
      }
      Mock Set-SprintBoundaryContext {
        [PSCustomObject]@{ Errors = @() }
      }
    }

    AfterEach {
      $global:configRootKeys = $script:oldConfigRootKeys
      $global:Settings = $script:oldSettings
    }

    It 'runs database and BuildMaster cleanup but never secret or instance removal' {
      $result = Invoke-SprintEndInfrastructureCleanup -GitRoot $TestDrive -Apply -ProfiledRemotingPolicy Disabled -EvidenceRoot (Join-Path $TestDrive 'Evidence') -Confirm:$false

      $result.Ok | Should -BeTrue
      $result.BitwardenSecretsRemoved | Should -BeFalse
      $result.DatabaseCleanupMode | Should -Be 'SprintDatabasesOnly'
      $result.SqlInstancesRetained | Should -BeTrue
      Should -Invoke Remove-SprintDatabases -Times 1
      Should -Invoke Clear-BuildMasterSprintVariables -Times 1
      Should -Invoke Set-SprintBoundaryContext -Times 1 -ParameterFilter { $ProfiledRemotingPolicy -eq 'Disabled' }
    }

    It 'keeps ambient WhatIf out of read-only health and reports cleanup as planned' {
      $script:healthWhatIfPreference = $null
      $script:healthHasBwsAccessToken = $null
      $priorProcessBwsAccessToken = [Environment]::GetEnvironmentVariable('BWS_ACCESS_TOKEN', 'Process')
      [Environment]::SetEnvironmentVariable('BWS_ACCESS_TOKEN', 'fixture-process-token', 'Process')
      Mock Test-SprintInfrastructureHealth {
        $script:healthWhatIfPreference = [bool]$WhatIfPreference
        $script:healthHasBwsAccessToken = [Environment]::GetEnvironmentVariables().Contains('BWS_ACCESS_TOKEN')
        [PSCustomObject]@{ AllOk = $true; Failures = @() }
      }

      try {
        $result = Invoke-SprintEndInfrastructureCleanup -GitRoot $TestDrive -Apply -WhatIf -Confirm:$false

        $script:healthWhatIfPreference | Should -BeFalse
        $script:healthHasBwsAccessToken | Should -BeFalse
        [Environment]::GetEnvironmentVariable('BWS_ACCESS_TOKEN', 'Process') | Should -Be 'fixture-process-token'
        $result.Ok | Should -BeTrue
        $result.Applied | Should -BeFalse
        $result.Planned | Should -BeTrue
        Should -Invoke Remove-SprintDatabases -Times 0
        Should -Invoke Clear-BuildMasterSprintVariables -Times 0
        Should -Invoke Set-SprintBoundaryContext -Times 0
      } finally {
        [Environment]::SetEnvironmentVariable('BWS_ACCESS_TOKEN', ($priorProcessBwsAccessToken ?? [NullString]::Value), 'Process')
      }
    }
  }

  Context 'Invoke-SprintEndGitHubClose' {
    It 'derives the issue from the branch and adds a closing keyword' {
      $script:editCalled = $false
      Mock Invoke-SprintEndNativeCommand {
        $argsText = $ArgumentList -join ' '
        $output = switch -Regex ($argsText) {
          '^api -i rate_limit$' { @('HTTP/1.1 200 OK', 'X-OAuth-Scopes: repo, read:org', '', '{}'); break }
          'branch --show-current' { @('48-Sprint-0010-work-items'); break }
          'remote get-url origin' { @('https://github.com/BillHertzing/SharedVSCode.git'); break }
          'issue view 48' { @('{"number":48,"state":"OPEN","title":"Sprint 0010","url":"https://example/48"}'); break }
          'pr list' { @('[{"number":50,"state":"OPEN","title":"Sprint","body":"Summary","url":"https://example/pr/50","mergeable":"MERGEABLE","mergedAt":null}]'); break }
          'pr edit 50' { $script:editCalled = $true; @('ok'); break }
          'pr view 50' { @('{"number":50,"state":"OPEN","mergeable":"MERGEABLE","reviewDecision":"","isDraft":false,"statusCheckRollup":[{"name":"CodeSee Maps","conclusion":"SUCCESS","detailsUrl":"https://example/codesee"}],"url":"https://example/pr/50","headRefOid":"abc123"}'); break }
          'pr checks 50' { @('[]'); break }
          default { @('ok') }
        }
        [PSCustomObject]@{
          FilePath = $FilePath; ArgumentList = $ArgumentList; ExitCode = 0
          Output = $output; Succeeded = $true
        }
      }

      $repo = Join-Path $TestDrive 'SharedVSCode-wt-48-Sprint-0010-work-items'
      New-Item -ItemType Directory -Path $repo -Force | Out-Null
      $result = Invoke-SprintEndGitHubClose -RepoPath $repo -Confirm:$false

      $result.IssueNumber | Should -Be 48
      $result.Repository | Should -Be 'BillHertzing/SharedVSCode'
      $script:editCalled | Should -BeTrue
      $result.Actions | Should -Contain 'Added Closes #48.'
      $result.FinalCommit | Should -Be 'abc123'
      $result.CodeSee[0].Classification | Should -Be 'PlanningSignal'
      $result.PlanningPayload.CodeSeeClassification | Should -Be 'PlanningSignal'
    }

    It 'derives a repository whose name contains dots from origin' {
      Mock Invoke-SprintEndNativeCommand {
        $argsText = $ArgumentList -join ' '
        $output = switch -Regex ($argsText) {
          '^api -i rate_limit$' { @('HTTP/1.1 200 OK', 'X-OAuth-Scopes: repo, read:discussion', '', '{}'); break }
          'branch --show-current' { @('11-Sprint-0010-work-items'); break }
          'remote get-url origin' { @('https://github.com/BillHertzing/ATAP.IAC.git'); break }
          'issue view 11' { @('{"number":11,"state":"OPEN","title":"Sprint 0010","url":"https://example/11"}'); break }
          'pr list' { @('[]'); break }
          default { @('ok') }
        }
        [PSCustomObject]@{
          FilePath = $FilePath; ArgumentList = $ArgumentList; ExitCode = 0
          Output = $output; Succeeded = $true
        }
      }

      $repo = Join-Path $TestDrive 'ATAP.IAC-wt-11-Sprint-0010-work-items'
      New-Item -ItemType Directory -Path $repo -Force | Out-Null
      $result = Invoke-SprintEndGitHubClose -RepoPath $repo -Confirm:$false

      $result.Repository | Should -Be 'BillHertzing/ATAP.IAC'
      $result.IssueNumber | Should -Be 11
    }

    It 'fails early with remediation when the gh token lacks the supplemental GraphQL scopes' {
      Mock Invoke-SprintEndNativeCommand {
        $argsText = $ArgumentList -join ' '
        $output = switch -Regex ($argsText) {
          'branch --show-current' { @('11-Sprint-0011-work-items'); break }
          'remote get-url origin' { @('https://github.com/BillHertzing/SharedVSCode.git'); break }
          '^api -i rate_limit$' { @('HTTP/1.1 200 OK', 'X-OAuth-Scopes: repo', '', '{}'); break }
          default { @('ok'); break }
        }
        [PSCustomObject]@{
          FilePath = $FilePath; ArgumentList = $ArgumentList; ExitCode = 0
          Output = $output; Succeeded = $true
        }
      }

      $repo = Join-Path $TestDrive 'SharedVSCode-wt-11-Sprint-0011-work-items'
      New-Item -ItemType Directory -Path $repo -Force | Out-Null

      {
        Invoke-SprintEndGitHubClose -RepoPath $repo -Confirm:$false
      } | Should -Throw '*read:org*read:discussion*'
    }
  }

  # Task 14.10: fixtures in this context uniquify by ISSUE NUMBER, never by a
  # decorative suffix. Invoke-SprintEndLifecycle now gates its close plan with
  # Test-SprintEndWriteTarget, which classifies anything that does not match
  # '<repo>-wt-<issue>-Sprint-<nnnn>-work-items' as a stable worktree and blocks
  # it. A name like 'SharedVSCode-wt-48-Sprint-0010-work-items-recovery' is not
  # a sprint worktree name, and the gate is right to refuse it.
  Context 'Invoke-SprintEndLifecycle' {
    BeforeEach {
      Mock Get-SprintEndContext {
        [PSCustomObject]@{
          Ok = $true; ClosedSprintNumber = '0010'; NextSprintNumber = '0011'; Detail = 'fixture'
        }
      }
      Mock Test-SprintEndCommandSurface { [PSCustomObject]@{ Ok = $true; Failures = @() } }
      Mock Test-SprintPrerequisites { [PSCustomObject]@{ AllOk = $true; Failures = @() } }
      Mock Test-SprintEndWorktreeState { [PSCustomObject]@{ Ok = $true; Failures = @() } }
      # Task 16.91.b: lifecycle fixtures are not git repositories; the gate has its own suite.
      Mock Get-SprintGeneratedArtifactState { [PSCustomObject]@{ Ok = $true; TrackedPaths = @(); CitedPaths = @(); Failures = @() } }
      Mock Test-SprintCheckpointCoverage { [PSCustomObject]@{ Ok = $true; Failures = @() } }
    }

    It 'returns a non-mutating dry-run contract with safety invariants' {
      $planning = Join-Path $TestDrive '_Planning-wt-20-Sprint-0010-work-items'
      $shared = Join-Path $TestDrive 'SharedVSCode-wt-48-Sprint-0010-work-items'
      New-Item -ItemType Directory -Path $planning, $shared -Force | Out-Null
      New-Item -ItemType Directory -Path (Join-Path $planning 'SprintRetrospective') -Force | Out-Null
      Set-Content -LiteralPath (Join-Path $planning 'SprintRetrospective\Notebook-SprintWorkSession-0010-End.md') -Value '# Sprint 0010 End'

      $result = Invoke-SprintEndLifecycle `
        -GitRoot $TestDrive `
        -PlanningRoot $planning `
        -SharedVSCodeWorktreePath $shared `
        -WorktreePaths @($planning, $shared) `
        -WhatIf

      $result.Ok | Should -BeTrue
      $result.DryRun | Should -BeTrue
      $result.ClosedSprintNumber | Should -Be '0010'
      $result.NextSprintNumber | Should -Be '0011'
      $result.BitwardenSecretsRemoved | Should -BeFalse
      $result.DatabaseCleanupMode | Should -Be 'SprintDatabasesOnly'
      $result.SqlInstancesRetained | Should -BeTrue
      $result.SyntheticTaskCompleted | Should -BeFalse
      $result.Phases.ClosePlan.WorktreePath | Should -Contain $planning
      $result.Phases.FinalBoundary.Skipped | Should -BeTrue
    }

    It 'plans every selected mutation phase in a full-switch WhatIf run' {
      $planning = Join-Path $TestDrive '_Planning-wt-21-Sprint-0010-work-items'
      $shared = Join-Path $TestDrive 'SharedVSCode-wt-49-Sprint-0010-work-items'
      New-Item -ItemType Directory -Path $planning, $shared -Force | Out-Null
      New-Item -ItemType Directory -Path (Join-Path $planning 'SprintRetrospective') -Force | Out-Null
      Set-Content -LiteralPath (Join-Path $planning 'SprintRetrospective\Notebook-SprintWorkSession-0010-End.md') -Value '# Sprint 0010 End'
      foreach ($workspaceRoot in @($planning, $shared)) {
        @{
          folders = @(@{ path = '.' })
          settings = @{ 'atap.sharedVSCode.templateRef' = 'SharedVSCode-wt-48-Sprint-0010-work-items' }
        } | ConvertTo-Json -Depth 10 | Set-Content -LiteralPath (Join-Path $workspaceRoot 'Fixture.code-workspace') -Encoding UTF8
      }
      Mock Set-SprintBoundaryContext { [PSCustomObject]@{ Errors = @() } }
      Mock Assert-MainBranchTemplateRef -ParameterFilter { $WhatIf } {
        [PSCustomObject]@{
          # The reset is already committed: a pending one refuses the pull request phase.
          Ok = $true
          WhatIf = $true
          WouldThrow = $false
          Violations = @()
        }
      }
      Mock Assert-MainBranchTemplateRef -ParameterFilter { -not $WhatIf } {
        throw 'TemplateRef assertion was invoked live during a WhatIf lifecycle run.'
      }
      Mock Invoke-SprintEndGitHubClose {
        [PSCustomObject]@{
          Ok = $false
          Repository = (Split-Path -Path $RepoPath -Leaf)
          PullRequest = $null
          Actions = @('Would create draft PR.')
        }
      }
      Mock Save-SprintHistoryArtifacts { [PSCustomObject]@{ Ok = $true; Files = @() } }
      Mock Invoke-SprintEndOverviewClose { [PSCustomObject]@{ Ok = $true } }
      Mock New-SprintEndHandoff { [PSCustomObject]@{ Changed = $false; Planned = $true } }
      Mock Invoke-SprintEndInfrastructureCleanup {
        [PSCustomObject]@{
          Ok = $true
          DatabaseCleanupMode = 'SprintDatabasesOnly'
          SqlInstancesRetained = $true
        }
      }

      $result = Invoke-SprintEndLifecycle `
        -GitRoot $TestDrive `
        -PlanningRoot $planning `
        -SharedVSCodeWorktreePath $shared `
        -WorktreePaths @($planning, $shared) `
        -ApplyBoundary `
        -CreatePullRequests `
        -MergePullRequests `
        -ArchiveHistory `
        -VerifyCheckpoints `
        -CloseOverview `
        -WriteHandoff `
        -CleanupInfrastructure `
        -ProfiledRemotingPolicy Disabled `
        -TestFreshShell `
        -WhatIf

      $result.Ok | Should -BeTrue
      $result.DryRun | Should -BeTrue
      $result.Phases.CheckpointCoverage.Ok | Should -BeTrue
      $result.Phases.BoundaryReset.Errors | Should -BeNullOrEmpty
      $result.Phases.TemplateRef.Count | Should -Be 2
      $result.Phases.TemplateRef.PlannedAfterBoundary | Should -Not -Contain $false
      $result.Phases.TemplateRef.CurrentStateWouldThrow | Should -Not -Contain $true
      $result.Phases.GitHub.Count | Should -Be 2
      $result.Phases.GitHub.PlannedAfterDryRun | Should -Not -Contain $false
      $result.Phases.GitHub.CurrentStateOk | Should -Not -Contain $true
      $result.Phases.GitHub.Actions | Should -Contain 'Would create draft PR.'
      $result.Phases.History.Ok | Should -BeTrue
      $result.Phases.Overview.Ok | Should -BeTrue
      $result.Phases.Handoff.Planned | Should -BeTrue
      $result.Phases.InfrastructureCleanup.SqlInstancesRetained | Should -BeTrue
      $result.Phases.FinalBoundary.Planned | Should -BeTrue
      $result.Phases.FinalBoundary.TestFreshShell | Should -BeTrue
      Should -Invoke Set-SprintBoundaryContext -Times 1 -ParameterFilter {
        $ProfiledRemotingPolicy -eq 'Disabled' -and
        $AllowUserGlobalWrite -and
        $CheckpointConfirmed
      }
      Should -Invoke New-SprintEndHandoff -Times 1 -ParameterFilter { $ProfiledRemotingPolicy -eq 'Disabled' }
      Should -Invoke Invoke-SprintEndInfrastructureCleanup -Times 1 -ParameterFilter { $ProfiledRemotingPolicy -eq 'Disabled' }
    }

    It 'fails closed before boundary mutation when checkpoint coverage was not requested' {
      $planning = Join-Path $TestDrive '_Planning-wt-22-Sprint-0010-work-items'
      $shared = Join-Path $TestDrive 'SharedVSCode-wt-50-Sprint-0010-work-items'
      New-Item -ItemType Directory -Path $planning, $shared -Force | Out-Null
      New-Item -ItemType Directory -Path (Join-Path $planning 'SprintRetrospective') -Force | Out-Null
      Set-Content -LiteralPath (Join-Path $planning 'SprintRetrospective\Notebook-SprintWorkSession-0010-End.md') -Value '# Sprint 0010 End'
      Mock Set-SprintBoundaryContext { throw 'boundary must not run without checkpoint coverage' }

      $result = Invoke-SprintEndLifecycle `
        -GitRoot $TestDrive `
        -PlanningRoot $planning `
        -SharedVSCodeWorktreePath $shared `
        -WorktreePaths @($planning, $shared) `
        -ApplyBoundary `
        -WhatIf

      $result.Ok | Should -BeFalse
      $result.Failures | Should -Contain 'CheckpointCoverageRequiredForBoundary'
      Should -Invoke Set-SprintBoundaryContext -Times 0
    }

    It 'blocks handoff generation and cleanup when external durability evidence is unavailable' {
      $planning = Join-Path $TestDrive '_Planning-wt-25-Sprint-0010-work-items'
      $shared = Join-Path $TestDrive 'SharedVSCode-wt-53-Sprint-0010-work-items'
      New-Item -ItemType Directory -Path $planning, $shared -Force | Out-Null
      New-Item -ItemType Directory -Path (Join-Path $planning 'SprintRetrospective') -Force | Out-Null
      Set-Content -LiteralPath (Join-Path $planning 'SprintRetrospective\Notebook-SprintWorkSession-0010-End.md') -Value '# Sprint 0010 End'
      Mock Test-SprintCheckpointCoverage {
        [pscustomobject]@{
          Ok = $false
          Failures = @('external durability evidence is unavailable')
          PerWorktree = @([pscustomobject]@{ ExternalDurabilityState = 'Failed' })
        }
      }
      Mock New-SprintEndHandoff { throw 'handoff must not be generated before durability verification' }
      Mock Invoke-SprintEndInfrastructureCleanup { throw 'cleanup must not run before durability verification' }

      $result = Invoke-SprintEndLifecycle `
        -GitRoot $TestDrive -PlanningRoot $planning -SharedVSCodeWorktreePath $shared `
        -WorktreePaths @($planning, $shared) -VerifyCheckpoints -WriteHandoff -CleanupInfrastructure `
        -ExternalDurabilityEvidence @() -WhatIf

      $result.Ok | Should -BeFalse
      $result.Failures | Should -Contain 'CheckpointCoverage'
      $result.Failures | Should -Contain 'ExternalDurabilityRequiredForTeardown'
      $result.Phases.Handoff | Should -BeNullOrEmpty
      $result.Phases.InfrastructureCleanup | Should -BeNullOrEmpty
      Should -Invoke New-SprintEndHandoff -Times 0
      Should -Invoke Invoke-SprintEndInfrastructureCleanup -Times 0
    }

    It 'adds the Planning worktree to the SprintEnd close plan when omitted by the caller' {
      $planning = Join-Path $TestDrive '_Planning-wt-23-Sprint-0010-work-items'
      $shared = Join-Path $TestDrive 'SharedVSCode-wt-51-Sprint-0010-work-items'
      New-Item -ItemType Directory -Path $planning, $shared -Force | Out-Null
      New-Item -ItemType Directory -Path (Join-Path $planning 'SprintRetrospective') -Force | Out-Null
      Set-Content -LiteralPath (Join-Path $planning 'SprintRetrospective\Notebook-SprintWorkSession-0010-End.md') -Value '# Sprint 0010 End'
      Mock Invoke-SprintEndGitHubClose {
        [PSCustomObject]@{ Ok = $true; Repository = (Split-Path -Path $RepoPath -Leaf) }
      }
      Mock New-SprintEndHandoff {
        [PSCustomObject]@{
          Changed = $false
          Planned = $true
          Path = Join-Path $GitRoot 'HANDOFF.Sprint0010.md'
          WorktreePaths = $WorktreePaths
        }
      }

      $result = Invoke-SprintEndLifecycle `
        -GitRoot $TestDrive `
        -PlanningRoot $planning `
        -SharedVSCodeWorktreePath $shared `
        -WorktreePaths @($shared) `
        -CreatePullRequests `
        -MergePullRequests `
        -VerifyCheckpoints `
        -WriteHandoff `
        -WhatIf

      $result.Ok | Should -BeTrue
      $planningPlan = @($result.Phases.ClosePlan | Where-Object IsPlanningWorktree)
      $planningPlan.Count | Should -Be 1
      $planningPlan[0].PullRequestClosePlanned | Should -BeTrue
      $planningPlan[0].PullRequestMergePlanned | Should -BeTrue
      $planningPlan[0].BranchDeletePlanned | Should -BeTrue
      $planningPlan[0].WorktreeRemovalPlanned | Should -BeTrue
      $result.Phases.GitHub.Count | Should -Be 2
      $result.Phases.Handoff.WorktreePaths | Should -Contain $planning
    }

    It 'keeps a partial close resumable through generated safe teardown and idempotent re-entry' {
      $planning = Join-Path $TestDrive '_Planning-wt-24-Sprint-0010-work-items'
      $shared = Join-Path $TestDrive 'SharedVSCode-wt-52-Sprint-0010-work-items'
      New-Item -ItemType Directory -Path $planning, $shared -Force | Out-Null
      New-Item -ItemType Directory -Path (Join-Path $planning 'SprintRetrospective') -Force | Out-Null
      Set-Content -LiteralPath (Join-Path $planning 'SprintRetrospective\Notebook-SprintWorkSession-0010-End.md') -Value '# Sprint 0010 End'

      # First live pass simulates a crash after the boundary reset but before handoff completion.
      Mock Set-SprintBoundaryContext { [PSCustomObject]@{ Errors = @() } }
      Mock Set-SprintBoundaryUserProfiles {
        [PSCustomObject]@{ Ok = $true; Profiles = @(); Warnings = @(); Failures = @() }
      }
      Mock Invoke-SprintEndInfrastructureCleanup {
        [PSCustomObject]@{ Ok = $true; DatabaseCleanupMode = 'SprintDatabasesOnly'; SqlInstancesRetained = $true }
      }
      Mock New-SprintEndHandoff { throw 'simulated process crash during handoff write' }

      $partial = Invoke-SprintEndLifecycle `
        -GitRoot $TestDrive -PlanningRoot $planning -SharedVSCodeWorktreePath $shared `
        -WorktreePaths @($planning, $shared) -ApplyBoundary -VerifyCheckpoints -WriteHandoff -CleanupInfrastructure `
        -EvidenceRoot (Join-Path $TestDrive 'Evidence')

      $partial.Ok | Should -BeFalse
      $partial.Phases.BoundaryReset.Errors | Should -BeNullOrEmpty
      $partial.Phases.InfrastructureCleanup | Should -BeNullOrEmpty

      # Resume uses the same inputs and only mocked destructive integrations.
      $handoffPath = Join-Path $TestDrive 'HANDOFF.Sprint0010.md'
      Mock New-SprintEndHandoff {
        [PSCustomObject]@{
          Changed = $true; Planned = $false; Path = $handoffPath
          WorktreePaths = $WorktreePaths
        }
      }
      Mock Test-SprintEndBoundaryState { [PSCustomObject]@{ Ok = $true; Failures = @() } }

      $resumed = Invoke-SprintEndLifecycle `
        -GitRoot $TestDrive -PlanningRoot $planning -SharedVSCodeWorktreePath $shared `
        -WorktreePaths @($shared) -ApplyBoundary -VerifyCheckpoints -WriteHandoff -CleanupInfrastructure `
        -EvidenceRoot (Join-Path $TestDrive 'Evidence')

      $resumed.Ok | Should -BeTrue
      $resumed.Phases.ClosePlan.WorktreePath | Should -Contain $planning
      $resumed.Phases.Handoff.WorktreePaths | Should -Contain $planning
      Should -Invoke Set-SprintBoundaryContext -Times 2
      Should -Invoke Invoke-SprintEndInfrastructureCleanup -Times 1
      Should -Invoke New-SprintEndHandoff -Times 2

      # The physical-teardown recipe is generated, bounded, and self-deletes only last.
      $handoffSource = Get-Content -Raw -LiteralPath (Join-Path $moduleRoot 'public\New-SprintEndHandoff.ps1')
      $handoffSource | Should -Match 'Remove-SprintWorktreeSafely'
      $handoffSource | Should -Not -Match 'worktree remove.*--force'
      $handoffSource | Should -Match 'pull --ff-only origin main'
      $handoffSource | Should -Match 'Invoke-SprintEndInfrastructureCleanup'
      $handoffSource | Should -Not -Match 'Remove-SprintDatabases'
      $handoffSource | Should -Match 'Set-SprintBoundaryContext'
      $handoffSource | Should -Match 'Remove-Item @handoffRemovalParams'
    }
  }

  Context 'Invoke-SprintEndLifecycle merge readiness' {
    BeforeAll {
      $sourceRoot = Join-Path $moduleRoot '..'
      . (Join-Path $moduleRoot 'private\Get-SprintEndMergeBlocker.ps1')
      $script:realNativeCommand = ${function:Invoke-SprintEndNativeCommand}
      . (Join-Path $sourceRoot 'ATAP.Utilities.BuildTooling.GitWorktree.PowerShell\public\Assert-MainBranchTemplateRef.ps1')
      foreach ($helper in 'Resolve-WorkspaceFiles', 'Get-WorkspaceJson') {
        . (Get-ChildItem -Path (Join-Path $sourceRoot 'ATAP.Utilities.BuildTooling.Common.PowerShell') -Recurse -Filter "$helper.ps1" | Select-Object -First 1).FullName
      }
      function Invoke-FixtureGit {
        $output = & git -c user.name=fixture -c user.email=fixture@example.invalid @args 2>&1
        if ($LASTEXITCODE -ne 0) { throw "git $args failed: $output" }
        $output
      }
      function Set-FixtureWorkspace([string]$Worktree, [switch]$Main) {
        $settings = if ($Main) {
          [ordered]@{ 'atap.sharedVSCode.repoRoot' = 'C:/Repos/SharedVSCode'; 'atap.sharedVSCode.templateRef' = 'main'; 'atap.sharedVSCode.profile' = 'default' }
        } else {
          $leaf = 'SharedVSCode-wt-48-Sprint-0010-work-items'
          [ordered]@{ 'atap.sharedVSCode.repoRoot' = "C:/Repos/$leaf"; 'atap.sharedVSCode.templateRef' = $leaf; 'atap.sharedVSCode.profile' = 'sprint-0010' }
        }
        [ordered]@{ folders = @(@{ path = '.' }); settings = $settings } | ConvertTo-Json -Depth 5 |
          Set-Content -LiteralPath (Join-Path $Worktree 'Fixture.code-workspace')
      }
      function Publish-FixtureReset([string[]]$Worktree, [switch]$KeepLocal) {
        foreach ($path in $Worktree) {
          Set-FixtureWorkspace $path -Main
          $null = Invoke-FixtureGit -C $path commit --quiet -a -m reset
          if (-not $KeepLocal) { $null = Invoke-FixtureGit -C $path push --quiet origin HEAD }
        }
      }
      function Set-FixturePullRequest([string]$State = 'OPEN', [string]$Head, [int]$Index = 0, [string]$Mergeable = 'MERGEABLE', [string]$Review = '', [string]$Check = 'pass') {
        $script:pullRequests[(Split-Path $closeWorktrees[$Index] -Leaf) -replace '-wt-.*$'] = @{ State = $State; Head = $Head; Mergeable = $Mergeable; Review = $Review; Check = $Check }
      }
      function Get-FixtureSnapshot {
        foreach ($path in $closeWorktrees) {
          (Invoke-FixtureGit -C $path status --porcelain) -join '|'
          Invoke-FixtureGit -C $path rev-parse HEAD
          (Get-FileHash -LiteralPath (Join-Path $path 'Fixture.code-workspace')).Hash
        }
      }
    }

    BeforeEach {
      $script:root = Join-Path $TestDrive ([guid]::NewGuid().ToString('N').Substring(0, 8))
      $script:remotes = Join-Path $script:root 'remotes'
      $script:closeWorktrees = foreach ($name in 'SharedVSCode', '_Planning') {
        $stable = Join-Path $script:root $name
        $bare = Join-Path $script:remotes "$name.git"
        $worktree = "$stable-wt-20-Sprint-0010-work-items"
        $null = New-Item -ItemType Directory -Path $stable, $bare -Force
        $null = Invoke-FixtureGit init --quiet --bare --initial-branch=main $bare
        $null = Invoke-FixtureGit -C $stable init --quiet --initial-branch=main
        # A GitHub address redirected to a local folder, so the fixture never uses the network.
        $null = Invoke-FixtureGit -C $stable config "url.$($script:remotes.Replace('\', '/'))/.insteadOf" 'https://github.com/fixture/'
        $null = Invoke-FixtureGit -C $stable remote add origin "https://github.com/fixture/$name.git"
        $null = Invoke-FixtureGit -C $stable commit --quiet --allow-empty -m seed
        $null = Invoke-FixtureGit -C $stable worktree add --quiet -b '20-Sprint-0010-work-items' $worktree
        Set-FixtureWorkspace $worktree
        $null = New-Item -ItemType Directory -Path (Join-Path $worktree 'SprintRetrospective')
        Set-Content -LiteralPath (Join-Path $worktree 'SprintRetrospective\Notebook-SprintWorkSession-0010-End.md') -Value 'fixture'
        $null = Invoke-FixtureGit -C $worktree add .
        $null = Invoke-FixtureGit -C $worktree commit --quiet -m sprint
        $null = Invoke-FixtureGit -C $worktree push --quiet origin HEAD
        $worktree
      }
      $script:closeParameters = @{
        GitRoot                     = $script:root
        PlanningRoot                = $script:closeWorktrees[1]
        SharedVSCodeWorktreePath    = $script:closeWorktrees[0]
        WorktreePaths               = $script:closeWorktrees
        EvidenceRoot                = Join-Path $script:root 'Evidence'
        ApplyBoundary               = $true
        VerifyCheckpoints           = $true
        MergePullRequests           = $true
        MergeAuthorizationConfirmed = $true
        Confirm                     = $false
      }
      # Each repository has an open pull request that shows its pushed branch, unless a test changes it.
      $script:pullRequests = @{}
      0..1 | ForEach-Object { Set-FixturePullRequest -Index $_ }
      $script:ghCalls = [System.Collections.Generic.List[string]]::new()
      Mock Start-Sleep { }
      Mock Get-SprintEndContext { [PSCustomObject]@{ Ok = $true; ClosedSprintNumber = '0010'; NextSprintNumber = '0011' } }
      Mock Test-SprintEndCommandSurface { [PSCustomObject]@{ Ok = $true; Failures = @() } }
      Mock Test-SprintPrerequisites { [PSCustomObject]@{ AllOk = $true; Failures = @() } }
      Mock Get-SprintGeneratedArtifactState { [PSCustomObject]@{ Ok = $true; TrackedPaths = @(); CitedPaths = @(); Failures = @() } }
      Mock Test-SprintCheckpointCoverage { [PSCustomObject]@{ Ok = $true; Failures = @() } }
      Mock Test-SprintEndBoundaryState { [PSCustomObject]@{ Ok = $true; Failures = @() } }
      Mock Set-SprintBoundaryContext {
        if (-not $WhatIf) { foreach ($path in $WorktreePaths) { Set-FixtureWorkspace $path -Main } }
        [PSCustomObject]@{ Errors = @() }
      }
      Mock Invoke-SprintEndGitHubClose { [PSCustomObject]@{ Ok = $true; Repository = (Split-Path $RepoPath -Leaf) } }
      # Git runs for real against the fixture; only gh is replaced.
      Mock Invoke-SprintEndNativeCommand {
        & $script:realNativeCommand -FilePath $FilePath -ArgumentList $ArgumentList -AllowNonZeroExitCode:$AllowNonZeroExitCode
      }
      Mock Invoke-SprintEndNativeCommand -ParameterFilter { $FilePath -eq 'gh' } {
        $verb = "$($ArgumentList[0]) $($ArgumentList[1])"
        $name = ($ArgumentList[[array]::IndexOf($ArgumentList, '--repo') + 1] -split '/')[-1]
        $script:ghCalls.Add("$name $verb")
        $pr = $script:pullRequests[$name]
        $oid = if ($pr) { $pr.Head }
        if ($pr -and -not $oid) {
          $oid = [string](& git --git-dir (Join-Path $script:remotes "$name.git") rev-parse 'refs/heads/20-Sprint-0010-work-items')
        }
        $value = switch ($verb) {
          'pr list' { if ($pr) { , @(@(@{ number = 1; state = $pr.State; title = 't'; body = 'Closes #20'; headRefOid = $oid }) * ($pr.Copies ?? 1)) } else { , @() } }
          'pr view' { @{ number = 1; state = $pr.State; isDraft = $false; mergeable = $pr.Mergeable; reviewDecision = $pr.Review; statusCheckRollup = @(); headRefOid = $oid } }
          'pr checks' { , @(@{ bucket = $pr.Check; name = 'build' }) }
          'issue view' { @{ number = 20; state = 'CLOSED' } }
        }
        [PSCustomObject]@{ Succeeded = $true; ExitCode = 0; Output = @(ConvertTo-Json -InputObject $value -Depth 5 -Compress) }
      }
    }

    It 'refuses every merge when the same run leaves its resets uncommitted' {
      $result = Invoke-SprintEndLifecycle @closeParameters

      $result.Ok | Should -BeFalse
      foreach ($name in 'SharedVSCode', '_Planning') {
        @($result.Failures -like "MergeReadiness: $name has uncommitted changes: Fixture.code-workspace.*") | Should -HaveCount 1
      }
      Should -Invoke Invoke-SprintEndGitHubClose -Times 0 -Exactly
      { Invoke-SprintEndLifecycle @closeParameters -ThrowOnFailure } | Should -Throw '*_Planning has uncommitted changes: Fixture.code-workspace*'
    }

    It 'merges both repositories once the resets are committed and pushed' {
      Publish-FixtureReset $closeWorktrees
      $result = Invoke-SprintEndLifecycle @closeParameters

      $result.Failures | Should -BeNullOrEmpty
      $result.Phases.MergeReadiness.Ok | Should -BeTrue
      Should -Invoke Invoke-SprintEndGitHubClose -Times 2 -Exactly
    }

    It 'touches no pull request when only the last repository has <Change> (<Switch>)' -ForEach @(
      @{ Change = 'a modified file'; File = 'Fixture.code-workspace'; Switch = 'MergePullRequests' }
      @{ Change = 'a modified file'; File = 'Fixture.code-workspace'; Switch = 'CreatePullRequests' }
      @{ Change = 'an untracked file'; File = 'New-Adapter.md'; Switch = 'MergePullRequests' }
    ) {
      Publish-FixtureReset $closeWorktrees
      # The boundary step makes the change, after the first state gate has passed.
      Mock Set-SprintBoundaryContext {
        Add-Content -LiteralPath (Join-Path $closeWorktrees[1] $File) -Value ' '
        [PSCustomObject]@{ Errors = @() }
      }
      $closeParameters.Remove('MergePullRequests')
      $closeParameters[$Switch] = $true
      $result = Invoke-SprintEndLifecycle @closeParameters

      $result.Failures | Should -Contain "MergeReadiness: _Planning has uncommitted changes: $File. Commit and push them, then re-run."
      ($result.Failures -join ' ') | Should -Not -Match 'SharedVSCode has|SharedVSCode is'
      Should -Invoke Invoke-SprintEndGitHubClose -Times 0 -Exactly
    }

    It 'refuses a reset that is committed but not pushed (create: <Create>)' -ForEach @(@{ Create = $false }, @{ Create = $true }) {
      Publish-FixtureReset $closeWorktrees[0]
      Publish-FixtureReset $closeWorktrees[1] -KeepLocal
      $result = Invoke-SprintEndLifecycle @closeParameters -CreatePullRequests:$Create

      $result.Failures | Should -HaveCount 1
      $result.Failures[0] | Should -BeLike 'MergeReadiness: _Planning is not ready to merge: *push it first.'
      Should -Invoke Invoke-SprintEndGitHubClose -Times 0 -Exactly
    }

    It 'asks the remote instead of trusting a stale tracking ref' {
      Publish-FixtureReset $closeWorktrees
      Set-FixturePullRequest -Head ([string](Invoke-FixtureGit -C $closeWorktrees[0] rev-parse HEAD))
      $branch = 'refs/heads/20-Sprint-0010-work-items'
      $null = Invoke-FixtureGit -C (Join-Path $remotes 'SharedVSCode.git') update-ref $branch "$branch~1"
      $result = Invoke-SprintEndLifecycle @closeParameters

      $result.Failures | Should -HaveCount 1
      $result.Failures[0] | Should -BeLike 'MergeReadiness: SharedVSCode is not ready to merge: *'
      Should -Invoke Invoke-SprintEndGitHubClose -Times 0 -Exactly
    }

    It 'refuses when the remote cannot be read' {
      Publish-FixtureReset $closeWorktrees
      Remove-Item -LiteralPath (Join-Path $remotes 'SharedVSCode.git') -Recurse -Force
      $result = Invoke-SprintEndLifecycle @closeParameters

      $result.Failures | Should -HaveCount 1
      $result.Failures[0] | Should -BeLike 'MergeReadiness: SharedVSCode*could not be checked*'
      Should -Invoke Invoke-SprintEndGitHubClose -Times 0 -Exactly
    }

    It 'handles a missing remote branch: <Case>' -ForEach @(
      @{ Case = 'first pull request, which pushes it'; Create = $true; State = $null; Same = $false; Allowed = $true }
      @{ Case = 'never pushed'; Create = $false; State = $null; Same = $false; Allowed = $false }
      @{ Case = 'already merged by an earlier partial close'; Create = $true; State = 'MERGED'; Same = $true; Allowed = $true }
      @{ Case = 'merged without the latest commit'; Create = $true; State = 'MERGED'; Same = $false; Allowed = $false }
      @{ Case = 'pull request closed without a merge'; Create = $true; State = 'CLOSED'; Same = $true; Allowed = $false }
    ) {
      Publish-FixtureReset $closeWorktrees
      $null = Invoke-FixtureGit -C $closeWorktrees[0] push --quiet origin --delete '20-Sprint-0010-work-items'
      $script:pullRequests.Remove('SharedVSCode')
      if ($State) {
        $oid = if ($Same) { [string](Invoke-FixtureGit -C $closeWorktrees[0] rev-parse HEAD) } else { '0' * 40 }
        Set-FixturePullRequest -State $State -Head $oid
      }
      Mock Invoke-SprintEndGitHubClose -ParameterFilter { $CreateIfMissing -and -not $Merge } {
        $null = Invoke-FixtureGit -C $RepoPath push --quiet origin HEAD
        Set-FixturePullRequest
        [PSCustomObject]@{ Ok = $true; Repository = 'SharedVSCode' }
      }
      $result = Invoke-SprintEndLifecycle @closeParameters -CreatePullRequests:$Create

      $result.Ok | Should -Be $Allowed
      Should -Invoke Invoke-SprintEndGitHubClose -ParameterFilter { $Merge } -Times ($Allowed ? 2 : 0) -Exactly
      Should -Invoke Invoke-SprintEndGitHubClose -ParameterFilter { -not $Merge } -Times (($Allowed -and -not $State) ? 1 : 0) -Exactly
    }

    It 'reports under -WhatIf the refusal a live run would give: <Case>' -ForEach @(
      @{ Case = 'reset not applied yet' }
      @{ Case = 'reset applied but not committed' }
      @{ Case = 'reset committed but not pushed' }
    ) {
      if ($Case -like '*not committed') { foreach ($path in $closeWorktrees) { Set-FixtureWorkspace $path -Main } }
      if ($Case -like '*not pushed') { Publish-FixtureReset $closeWorktrees -KeepLocal }
      $before = Get-FixtureSnapshot
      $planned = Invoke-SprintEndLifecycle @closeParameters -WhatIf
      Get-FixtureSnapshot | Should -Be $before
      $live = Invoke-SprintEndLifecycle @closeParameters

      $planned.DryRun | Should -BeTrue
      $planned.Failures | Should -HaveCount 2
      $live.Failures | Should -HaveCount 2
      if ($Case -like '*not applied yet') {
        $planned.Failures[0] | Should -BeLike 'MergeReadiness: SharedVSCode still needs its boundary reset*Fixture.code-workspace - templateRef is*repoRoot is*'
      } else {
        $planned.Failures | Should -Be $live.Failures
      }
      Should -Invoke Invoke-SprintEndGitHubClose -Times 0 -Exactly
    }

    # CL-D21-33 findings F1, F2, F4 and F5.
    It 'refuses sprint settings when -ApplyBoundary is left out (WhatIf: <Dry>)' -ForEach @(@{ Dry = $false }, @{ Dry = $true }) {
      $closeParameters.Remove('ApplyBoundary')
      $result = Invoke-SprintEndLifecycle @closeParameters -WhatIf:$Dry

      $result.Failures | Should -HaveCount 2
      $result.Failures[0] | Should -BeLike 'MergeReadiness: SharedVSCode still needs its boundary reset*templateRef is*repoRoot is*'
      $result.Phases.MergeReadiness.Blockers | Should -HaveCount 2
      Should -Invoke Invoke-SprintEndGitHubClose -Times 0 -Exactly
    }

    It 'merges a clean reset when -ApplyBoundary is left out' {
      Publish-FixtureReset $closeWorktrees
      $closeParameters.Remove('ApplyBoundary')
      (Invoke-SprintEndLifecycle @closeParameters).Failures | Should -BeNullOrEmpty
      Should -Invoke Invoke-SprintEndGitHubClose -Times 2 -Exactly
    }

    It 'blocks the first merge, live and in a dry run, when only the last repository has a problem' {
      Publish-FixtureReset $closeWorktrees
      $cases = @(
        @{ Case = 'conflicts'; Pr = @{ Mergeable = 'CONFLICTING' }; Expected = 'has conflicts with main' }
        @{ Case = 'an unknown merge state'; Pr = @{ Mergeable = 'UNKNOWN' }; Expected = 'has not confirmed' }
        @{ Case = 'a failed required check'; Pr = @{ Check = 'fail' }; Expected = 'build (fail)' }
        @{ Case = 'a pending required check'; Pr = @{ Check = 'pending' }; Expected = 'build (pending)' }
        @{ Case = 'a requested change'; Pr = @{ Review = 'CHANGES_REQUESTED' }; Expected = 'waiting for a review' }
        @{ Case = 'a closed pull request'; Pr = @{ State = 'CLOSED' }; Expected = 'closed without merging' }
        @{ Case = 'a pull request at another commit'; Pr = @{ Head = '1' * 40 }; Expected = 'does not show' }
        @{ Case = 'two pull requests'; Pr = @{ }; Copies = 2; Expected = '2 pull requests' }
        @{ Case = 'no pull request'; None = $true; Expected = 'has no pull request' }
      )
      foreach ($case in $cases) {
        if ($case.None) { $script:pullRequests.Remove('_Planning') } else { $pr = $case.Pr; Set-FixturePullRequest -Index 1 @pr }
        if ($case.Copies) { $script:pullRequests['_Planning'].Copies = $case.Copies }
        foreach ($dry in $false, $true) {
          $result = Invoke-SprintEndLifecycle @closeParameters -WhatIf:$dry
          $because = "of $($case.Case) (WhatIf: $dry): $($result.Failures -join '; ')"
          $result.Failures | Should -HaveCount 1 -Because $because
          $result.Failures[0] | Should -BeLike 'MergeReadiness: _Planning is not ready to merge: *' -Because $because
          $result.Failures[0].Contains($case.Expected) | Should -BeTrue -Because $because
        }
      }
      Should -Invoke Invoke-SprintEndGitHubClose -Times 0 -Exactly
    }

    It 'waits for GitHub to finish working out conflicts, and accepts a repository with no required checks' {
      Publish-FixtureReset $closeWorktrees
      $script:views = 0
      Mock Invoke-SprintEndNativeCommand -ParameterFilter { $FilePath -eq 'gh' -and "$ArgumentList" -like 'pr view*' } {
        $script:views++
        [PSCustomObject]@{ Succeeded = $true; ExitCode = 0; Output = @('{"mergeable":"' + ($script:views -eq 1 ? 'UNKNOWN' : 'MERGEABLE') + '","reviewDecision":""}') }
      }
      Mock Invoke-SprintEndNativeCommand -ParameterFilter { $FilePath -eq 'gh' -and "$ArgumentList" -like 'pr checks*' } {
        [PSCustomObject]@{ Succeeded = $false; ExitCode = 1; Output = @("no required checks reported on the '20-Sprint-0010-work-items' branch") }
      }
      (Invoke-SprintEndLifecycle @closeParameters).Failures | Should -BeNullOrEmpty
      Should -Invoke Start-Sleep -Times 1 -Exactly
    }

    It 'refuses when gh gives an unreadable answer to <Verb>' -ForEach @(@{ Verb = 'pr list' }, @{ Verb = 'pr checks' }) {
      Publish-FixtureReset $closeWorktrees
      Mock Invoke-SprintEndNativeCommand -ParameterFilter { $FilePath -eq 'gh' -and "$ArgumentList" -like "$Verb*" } {
        [PSCustomObject]@{ Succeeded = $true; ExitCode = 0; Output = @('something else') }
      }
      $result = Invoke-SprintEndLifecycle @closeParameters
      $result.Failures | Should -HaveCount 2
      $result.Failures[0] | Should -BeLike '*GitHub could not be checked*'
      Should -Invoke Invoke-SprintEndGitHubClose -Times 0 -Exactly
    }

    It 'merges nothing when a pull request it just created has conflicts' {
      Publish-FixtureReset $closeWorktrees
      $script:pullRequests.Remove('_Planning')
      Mock Invoke-SprintEndGitHubClose -ParameterFilter { -not $Merge } { Set-FixturePullRequest -Index 1 -Mergeable CONFLICTING }
      $result = Invoke-SprintEndLifecycle @closeParameters -CreatePullRequests

      $result.Failures | Should -HaveCount 1
      $result.Failures[0] | Should -BeLike '*_Planning*has conflicts with main*'
      $result.Phases.MergeReadiness.Ok | Should -BeFalse
      Should -Invoke Invoke-SprintEndGitHubClose -ParameterFilter { $Merge } -Times 0 -Exactly
    }

    It 'stops at the first repository that fails to merge' {
      Publish-FixtureReset $closeWorktrees
      Mock Invoke-SprintEndGitHubClose { throw 'merge failed' }
      $result = Invoke-SprintEndLifecycle @closeParameters

      $result.Ok | Should -BeFalse
      $result.Phases.GitHub[1].Skipped | Should -BeTrue
      Should -Invoke Invoke-SprintEndGitHubClose -Times 1 -Exactly
    }

    It 'restores the prompt settings it changes' {
      $before = $env:GIT_TERMINAL_PROMPT
      try {
        $env:GIT_TERMINAL_PROMPT = $null
        $null = Get-SprintEndMergeBlocker -RepoPath $closeWorktrees[0] -Merge
        Test-Path Env:GIT_TERMINAL_PROMPT | Should -BeFalse
      } finally { $env:GIT_TERMINAL_PROMPT = $before }
    }

    # CL-D21-53 findings 1, 3 and 4. Git is real; GitHub's squash merge is played by the local remote.
    Context 'commits made after the pull request merged' {
      BeforeAll {
        function Add-FixtureCommit([string]$Name, [string]$Value = $Name) {
          Set-Content -LiteralPath (Join-Path $lateWorktree $Name) -Value $Value
          $null = Invoke-FixtureGit -C $lateWorktree add .
          $null = Invoke-FixtureGit -C $lateWorktree commit --quiet -m $Name
        }
        function Get-FixtureHead([string]$Ref = 'HEAD') { [string](Invoke-FixtureGit -C $lateWorktree rev-parse $Ref) }
        function Merge-FixtureBranch {
          $branch = [string](Invoke-FixtureGit -C $lateWorktree branch --show-current)
          $null = Invoke-FixtureGit -C $lateWorktree push --quiet origin HEAD
          $tree = Invoke-FixtureGit --git-dir $lateRemote merge-tree --write-tree --allow-unrelated-histories refs/heads/main $branch
          $commit = Invoke-FixtureGit --git-dir $lateRemote commit-tree @($tree)[0] -p refs/heads/main -m squash
          $null = Invoke-FixtureGit --git-dir $lateRemote update-ref refs/heads/main $commit
          Set-FixturePullRequest -State MERGED -Head (Get-FixtureHead)
          $null = Invoke-FixtureGit -C $lateWorktree push --quiet origin --delete $branch
        }
        function Get-PrintedStep([object]$Result) {
          $Result.Failures | Should -HaveCount 1
          @($Result.Failures[0] -split '\r?\n' | Where-Object { $_ -like '    git *' } | ForEach-Object Trim)
        }
        # Runs the printed lines unchanged. -IgnoreErrors is a person who pastes them all at once.
        function Invoke-PrintedStep([string[]]$Step, [switch]$IgnoreErrors) {
          $Step | Should -Not -BeNullOrEmpty
          foreach ($line in $Step) {
            try { $null = Invoke-FixtureGit -C $lateWorktree @(($line -split ' ') | Select-Object -Skip 1) } catch { if (-not $IgnoreErrors) { throw } }
          }
        }
        function Get-MainFile([string]$Name) { Invoke-FixtureGit --git-dir $lateRemote show "main:$Name" }
        function Invoke-FixtureClose { Invoke-SprintEndLifecycle @closeParameters -CreatePullRequests }
      }

      BeforeEach {
        $script:lateWorktree = $closeWorktrees[0]
        $script:lateRemote = Join-Path $remotes 'SharedVSCode.git'
        $script:sprintBranch = '20-Sprint-0010-work-items'
        # Main starts from the shared seed commit, as on GitHub.
        $null = Invoke-FixtureGit -C $lateWorktree push --quiet origin 'main:main'
        Publish-FixtureReset $closeWorktrees
        Add-FixtureCommit 'Shared.md' "one`ntwo"
        Merge-FixtureBranch
        # A recovery branch gets its own pull request.
        Mock Invoke-SprintEndGitHubClose -ParameterFilter { $CreateIfMissing -and -not $Merge } { Set-FixturePullRequest -Head (Get-FixtureHead) }
      }

      It 'prints steps that bring <Case> into main' -ForEach @(
        @{ Case = 'an ordinary commit' }, @{ Case = 'a merge commit' }, @{ Case = 'a commit made after the refusal' }
      ) {
        # The same line that already merged is changed again.
        Add-FixtureCommit 'Shared.md' "one`ntwo again"
        if ($Case -eq 'a merge commit') {
          $null = Invoke-FixtureGit -C $lateWorktree branch side HEAD~1
          $null = Invoke-FixtureGit -C $lateWorktree switch --quiet side
          Add-FixtureCommit 'Side.md'
          $null = Invoke-FixtureGit -C $lateWorktree switch --quiet $sprintBranch
          $null = Invoke-FixtureGit -C $lateWorktree merge --quiet --no-ff --no-commit side
          # Content that exists only in the merge commit itself.
          Add-FixtureCommit 'OnlyInMerge.md'
          Get-FixtureHead 'HEAD^2' | Should -Not -BeNullOrEmpty
        }
        $refused = Invoke-FixtureClose
        $steps = Get-PrintedStep $refused
        $refused.Failures[0] | Should -BeLike 'MergeReadiness: SharedVSCode is not ready to merge: pull request #1 already merged without every commit of*'
        if ($Case -eq 'a commit made after the refusal') { Add-FixtureCommit 'OtherChat.md' }

        Invoke-PrintedStep $steps
        $script:pullRequests.Remove('SharedVSCode')
        (Invoke-FixtureClose).Failures | Should -BeNullOrEmpty
        Should -Invoke Invoke-SprintEndGitHubClose -ParameterFilter { $Merge } -Times 2 -Exactly
        Merge-FixtureBranch
        Get-MainFile 'Shared.md' | Should -Be 'one', 'two again'
        if ($Case -eq 'a merge commit') { Get-MainFile 'Side.md' | Should -Be 'Side.md'; Get-MainFile 'OnlyInMerge.md' | Should -Be 'OnlyInMerge.md' }
        if ($Case -eq 'a commit made after the refusal') { Get-MainFile 'OtherChat.md' | Should -Be 'OtherChat.md' }
      }

      It 'refuses a commit another chat adds to the sprint branch after the recovery (<Where>, new pull request merged: <Merged>)' -ForEach @(
        @{ Where = 'here'; Merged = $false }, @{ Where = 'here'; Merged = $true }, @{ Where = 'on GitHub only'; Merged = $false }, @{ Where = 'on GitHub only'; Merged = $true }
      ) {
        Add-FixtureCommit 'Late.md'
        Invoke-PrintedStep (Get-PrintedStep (Invoke-FixtureClose))
        $script:pullRequests.Remove('SharedVSCode')
        if ($Merged) { Merge-FixtureBranch }
        $other = Join-Path $root 'other'
        $null = Invoke-FixtureGit -C $lateWorktree worktree add --quiet --detach $other $sprintBranch
        Set-Content -LiteralPath (Join-Path $other 'OtherChat.md') -Value 'other'
        $null = Invoke-FixtureGit -C $other add .
        $null = Invoke-FixtureGit -C $other commit --quiet -m other
        if ($Where -eq 'here') { $null = Invoke-FixtureGit -C $other branch -f $sprintBranch HEAD }
        else { $null = Invoke-FixtureGit -C $other push --quiet origin "HEAD:refs/heads/$sprintBranch" }

        $refused = Invoke-FixtureClose
        $steps = Get-PrintedStep $refused
        Should -Invoke Invoke-SprintEndGitHubClose -Times 0 -Exactly
        # Teardown alone would delete the branch, so it must refuse too.
        $teardown = $closeParameters.Clone()
        $teardown.Remove('MergePullRequests')
        $reason = @((Invoke-SprintEndLifecycle @teardown -WriteHandoff).Failures -like 'TeardownReadiness: SharedVSCode is not ready for teardown: *')
        $reason | Should -HaveCount 1
        $reason[0] | Should -BeLike '*every commit of*'

        # Two recoveries within one second would share a name; a person never does that.
        if ($Merged) { $steps = $steps -replace '(-r\d{14})', '$1b' }
        Invoke-PrintedStep $steps
        if ($Merged) { $script:pullRequests.Remove('SharedVSCode') }
        (Invoke-FixtureClose).Failures | Should -BeNullOrEmpty
        Merge-FixtureBranch
        Get-MainFile 'OtherChat.md' | Should -Be 'other'
        Get-MainFile 'Late.md' | Should -Be 'Late.md'
      }

      It 'refuses an incomplete copy, whatever commands made it' {
        $merged = Get-FixtureHead
        Add-FixtureCommit 'Late1.md'
        $null = Invoke-FixtureGit -C $lateWorktree branch side $merged
        $null = Invoke-FixtureGit -C $lateWorktree switch --quiet side
        Add-FixtureCommit 'Side.md'
        $null = Invoke-FixtureGit -C $lateWorktree switch --quiet $sprintBranch
        $null = Invoke-FixtureGit -C $lateWorktree merge --quiet --no-ff --no-edit side
        Add-FixtureCommit 'Late2.md'
        # The commands printed before CL-D21-53, which stop at the merge commit.
        Invoke-PrintedStep -IgnoreErrors @('git fetch origin', "git switch --no-track -c $sprintBranch-r1 origin/main", "git cherry-pick $merged..$(Get-FixtureHead)", 'git push -u origin HEAD')
        $script:pullRequests.Remove('SharedVSCode')

        (Test-SprintEndWorktreeState -WorktreePaths $lateWorktree).PerWorktree[0].InProgress | Should -Contain 'sequencer'
        (Invoke-FixtureClose).Failures | Should -Be 'WorktreeState'
        $null = Invoke-FixtureGit -C $lateWorktree cherry-pick --quit
        $refused = Invoke-FixtureClose
        $refused.Failures[0] | Should -BeLike "*branch '$sprintBranch-r1' does not contain every commit of $sprintBranch*"
        Should -Invoke Invoke-SprintEndGitHubClose -Times 0 -Exactly

        # The printed steps also finish a copy that was started another way.
        Invoke-PrintedStep (Get-PrintedStep $refused)
        (Invoke-FixtureClose).Failures | Should -BeNullOrEmpty
        Merge-FixtureBranch
        foreach ($name in 'Late1.md', 'Side.md', 'Late2.md') { Get-MainFile $name | Should -Be $name }
      }

      It 'refuses when the sprint branch is gone or the pull request goes elsewhere' {
        $null = Invoke-FixtureGit -C $lateWorktree branch -m "$sprintBranch-renamed"
        (Invoke-FixtureClose).Failures | Should -BeLike '*no longer exists here*'
        $null = Invoke-FixtureGit -C $lateWorktree branch -m $sprintBranch
        Mock Invoke-SprintEndNativeCommand -ParameterFilter { $FilePath -eq 'gh' -and "$ArgumentList" -like 'pr list*fixture/SharedVSCode*' } {
          [PSCustomObject]@{ Succeeded = $true; ExitCode = 0; Output = @(ConvertTo-Json -Compress -InputObject @(@{ number = 1; state = 'MERGED'; headRefOid = (Get-FixtureHead); baseRefName = 'develop' })) }
        }
        (Invoke-FixtureClose).Failures | Should -BeLike "*goes to 'develop', not to main*"
        Should -Invoke Invoke-SprintEndGitHubClose -Times 0 -Exactly
      }

      It 'says how to update a worktree that is behind the merged commit' {
        $merged = Get-FixtureHead
        $null = Invoke-FixtureGit -C $lateWorktree reset --quiet --hard HEAD~1
        $refused = Invoke-FixtureClose
        $refused.Failures | Should -HaveCount 1
        $refused.Failures[0] | Should -BeLike '*the worktree is behind*nothing here is missing*'
        $refused.Failures[0] -match 'run: (?<step>git merge --ff-only [0-9a-f]{40})\. Then re-run' | Should -BeTrue
        Invoke-PrintedStep $Matches.step
        Get-FixtureHead | Should -Be $merged
        (Invoke-FixtureClose).Failures | Should -BeNullOrEmpty

        # Another computer pushed and merged it, so the commit is not in this repository.
        Set-FixturePullRequest -State MERGED -Head ('1' * 40)
        (Invoke-FixtureClose).Failures[0] | Should -BeLike '*not in this repository yet*run: git fetch origin refs/pull/1/head. Then re-run*'
      }

      It 'leaves nothing half-finished when <Case> and every line is run anyway' -ForEach @(
        @{ Case = 'another chat edit blocks the switch' }, @{ Case = 'the new branch name exists' }
      ) {
        # Main has moved on, so switching to it has to change the edited file.
        $null = Invoke-FixtureGit -C $lateWorktree fetch --quiet origin
        $null = Invoke-FixtureGit -C $lateWorktree switch --quiet --detach origin/main
        Add-FixtureCommit 'Shared.md' 'from main'
        $null = Invoke-FixtureGit -C $lateWorktree push --quiet origin HEAD:main
        $null = Invoke-FixtureGit -C $lateWorktree switch --quiet $sprintBranch
        Add-FixtureCommit 'Late.md'
        $head = Get-FixtureHead
        $steps = Get-PrintedStep (Invoke-FixtureClose)
        if ($Case -like 'another*') { Set-Content -LiteralPath (Join-Path $lateWorktree 'Shared.md') -Value 'unsaved edit' }
        else { $null = Invoke-FixtureGit -C $lateWorktree branch (($steps -match ' switch ')[0] -split ' ')[4] origin/main }

        Invoke-PrintedStep $steps -IgnoreErrors
        Get-FixtureHead | Should -Be $head
        [string](Invoke-FixtureGit -C $lateWorktree branch --show-current) | Should -Be $sprintBranch
        (Test-SprintEndWorktreeState -WorktreePaths $lateWorktree).PerWorktree[0].InProgress | Should -BeNullOrEmpty
        Invoke-FixtureGit -C $lateWorktree ls-remote origin "refs/heads/$sprintBranch" | Should -BeNullOrEmpty
        if ($Case -like 'another*') { Get-Content -LiteralPath (Join-Path $lateWorktree 'Shared.md') | Should -Be 'unsaved edit' }
      }
    }

    Context 'with the history and overview archive' {
      BeforeEach {
        foreach ($suffix in 'md', 'html', 'Accomplished.html', 'ProceduralDetails.html') { Set-Content (Join-Path $closeWorktrees[1] "Tasks.Sprint0010.$suffix") 'x' }
        $null = Invoke-FixtureGit -C $closeWorktrees[1] add .
        Publish-FixtureReset $closeWorktrees
        $script:overviewSource = Join-Path $root 'Overview.Sprint0010.code-workspace'
        Set-Content -LiteralPath $overviewSource -Value '{"folders":[]}'
        $script:archiveNames = @('SprintHistory/Sprint0010/Tasks.Sprint0010.md', 'SprintRetrospective/WorkspaceArchive/Overview.Sprint0010.code-workspace')
        $closeParameters.ArchiveHistory = $true
        $closeParameters.CloseOverview = $true
        Mock Update-OverviewWorkspaceStableInfo { [PSCustomObject]@{ errors = @() } }
        Mock New-SprintEndHandoff { [PSCustomObject]@{ Ok = $true } }
        Mock Invoke-SprintEndInfrastructureCleanup { [PSCustomObject]@{ Ok = $true } }
        # Like GitHub: the merge removes the remote branch.
        Mock Invoke-SprintEndGitHubClose {
          $index = [array]::IndexOf($closeWorktrees, $RepoPath)
          Set-FixturePullRequest -Index $index -State MERGED -Head ([string](Invoke-FixtureGit -C $RepoPath rev-parse HEAD))
          if (Invoke-FixtureGit -C $RepoPath ls-remote origin 'refs/heads/20-*') { $null = Invoke-FixtureGit -C $RepoPath push --quiet origin --delete '20-Sprint-0010-work-items' }
          [PSCustomObject]@{ Ok = $true; Repository = (Split-Path $RepoPath -Leaf) }
        }
      }

      It 'puts the archive in the merged commit, and a close that stops after the merge can resume' {
        $apply = $closeParameters.Clone()
        $apply.Remove('MergePullRequests')
        $first = Invoke-SprintEndLifecycle @apply
        $first.Failures | Should -BeNullOrEmpty
        $first.Phases.Overview.Deferred | Should -BeTrue
        $overviewSource | Should -Exist
        $null = Invoke-FixtureGit -C $closeWorktrees[1] add .
        $null = Invoke-FixtureGit -C $closeWorktrees[1] commit --quiet -m archive
        $null = Invoke-FixtureGit -C $closeWorktrees[1] push --quiet origin HEAD
        # Repeating the first step keeps the workspace other chats still use.
        (Invoke-SprintEndLifecycle @apply).Phases.Overview.Deferred | Should -BeTrue

        $script:handoffs = 0
        Mock New-SprintEndHandoff { if (++$script:handoffs -eq 1) { throw 'stopped' }; [PSCustomObject]@{ Ok = $true } }
        $stopped = Invoke-SprintEndLifecycle @closeParameters -CreatePullRequests -WriteHandoff
        $stopped.Failures | Should -Be 'Handoff'
        $overviewSource | Should -Not -Exist
        $merged = Invoke-FixtureGit -C $closeWorktrees[1] ls-tree -r --name-only $script:pullRequests['_Planning'].Head
        foreach ($name in $archiveNames) { $merged | Should -Contain $name }

        $resumed = Invoke-SprintEndLifecycle @closeParameters -CreatePullRequests -WriteHandoff
        $resumed.Failures | Should -BeNullOrEmpty
        $resumed.Phases.Overview.AlreadyClosed | Should -BeTrue
        Invoke-FixtureGit -C $closeWorktrees[1] status --porcelain | Should -BeNullOrEmpty
      }

      It 'refuses the merge while the archive is <Case>' -ForEach @(@{ Case = 'not written'; Dry = $true }, @{ Case = 'not committed'; Dry = $false }) {
        $result = Invoke-SprintEndLifecycle @closeParameters -WhatIf:$Dry
        $result.Failures | Should -Not -BeNullOrEmpty
        $result.Failures | Should -BeLike 'MergeReadiness: *'
        foreach ($name in $archiveNames) { ($result.Failures -join '; ').Contains($name) | Should -BeTrue }
        Should -Invoke Invoke-SprintEndGitHubClose -Times 0 -Exactly
        $overviewSource | Should -Exist
        Test-Path (Join-Path $closeWorktrees[1] $archiveNames[0]) | Should -Be (-not $Dry)
      }

      It 'does not start teardown with an uncommitted archive' {
        $closeParameters.Remove('MergePullRequests')
        $result = Invoke-SprintEndLifecycle @closeParameters -WriteHandoff -CleanupInfrastructure
        $result.Failures | Should -HaveCount 1
        $result.Failures[0] | Should -BeLike 'ArchiveNotCommitted: *'
        Should -Invoke New-SprintEndHandoff -Times 0 -Exactly
        $overviewSource | Should -Exist
      }

      # CL-D21-53 finding 2.
      It 'does not tear down, or remove the overview workspace, until the archive has merged' {
        $closeParameters.Remove('MergePullRequests')
        $null = Invoke-SprintEndLifecycle @closeParameters
        $null = Invoke-FixtureGit -C $closeWorktrees[1] add .
        $null = Invoke-FixtureGit -C $closeWorktrees[1] commit --quiet -m archive
        $closeParameters.Remove('ApplyBoundary')
        Set-FixturePullRequest -State MERGED -Head ([string](Invoke-FixtureGit -C $closeWorktrees[0] rev-parse HEAD))
        foreach ($state in 'committed', 'pushed') {
          if ($state -eq 'pushed') { $null = Invoke-FixtureGit -C $closeWorktrees[1] push --quiet origin HEAD }
          foreach ($dry in $false, $true) {
            $result = Invoke-SprintEndLifecycle @closeParameters -WriteHandoff -CleanupInfrastructure -WhatIf:$dry
            $result.Failures | Should -HaveCount 1 -Because "the archive is only $state"
            $result.Failures[0] | Should -BeLike 'TeardownReadiness: _Planning is not ready for teardown: *has not merged*'
          }
          (Invoke-SprintEndLifecycle @closeParameters).Phases.Overview.Deferred | Should -BeTrue
          $overviewSource | Should -Exist
        }
        Should -Invoke New-SprintEndHandoff -Times 0 -Exactly
        Should -Invoke Invoke-SprintEndInfrastructureCleanup -Times 0 -Exactly

        # Creating pull requests is not merging them.
        (Invoke-SprintEndLifecycle @closeParameters -CreatePullRequests -WriteHandoff).Failures | Should -BeLike 'TeardownReadiness: *'
        Set-FixturePullRequest -Index 1 -State MERGED -Head ([string](Invoke-FixtureGit -C $closeWorktrees[1] rev-parse HEAD))
        $done = Invoke-SprintEndLifecycle @closeParameters -WriteHandoff -CleanupInfrastructure
        $done.Failures | Should -BeNullOrEmpty
        $overviewSource | Should -Not -Exist
        Should -Invoke New-SprintEndHandoff -Times 1 -Exactly
      }

      It 'reports a changed board or a missing workspace instead of throwing' {
        $history = Join-Path $closeWorktrees[1] 'SprintHistory\Sprint0010'
        $null = New-Item -ItemType Directory -Path $history
        Set-Content (Join-Path $history 'Tasks.Sprint0010.md') 'older'
        $null = Invoke-FixtureGit -C $closeWorktrees[1] add .
        $null = Invoke-FixtureGit -C $closeWorktrees[1] commit --quiet -m older
        (Invoke-SprintEndLifecycle @closeParameters).Failures[0] | Should -BeLike 'History: *different content*'
        $closeParameters.Remove('ArchiveHistory')
        Remove-Item -LiteralPath $overviewSource
        (Invoke-SprintEndLifecycle @closeParameters).Failures[0] | Should -BeLike 'Overview: Required closing-sprint workspace*'
        Should -Invoke Invoke-SprintEndGitHubClose -Times 0 -Exactly
      }
    }
  }
}
