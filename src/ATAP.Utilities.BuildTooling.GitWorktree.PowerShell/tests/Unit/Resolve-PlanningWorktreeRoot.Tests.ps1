BeforeAll {
  if (-not (Get-Command Write-PSFMessage -ErrorAction SilentlyContinue)) {
    function global:Write-PSFMessage { param([Parameter(ValueFromRemainingArguments = $true)]$Rest) }
  }

  . "$PSScriptRoot\..\..\public\Resolve-PlanningWorktreeRoot.ps1"
}

Describe 'Resolve-PlanningWorktreeRoot' -Tag 'Unit' {
  BeforeEach {
    # A path inside the ATAP.Utilities sprint worktree. Note the issue number (110)
    # differs from the _Planning worktree's issue number (18) - the Sprint token is
    # the cross-repo anchor.
    $script:sprintContext = 'C:\Repos\ATAP.Utilities-wt-110-Sprint-0009-work-items\src\ATAP.Utilities.BuildTooling.PowerShell\public'
    $script:reposParent = 'C:\Repos'
    $script:sprintPlanning = 'C:\Repos\_Planning-wt-18-Sprint-0009-work-items'
    $script:stablePlanning = 'C:\Repos\_Planning'

    Mock Get-ChildItem { @() }
  }

  It 'resolves the sprint _Planning sibling worktree by the Sprint token (not the issue number)' {
    Mock Get-ChildItem {
      [pscustomobject]@{ Name = '_Planning-wt-18-Sprint-0009-work-items'; FullName = $script:sprintPlanning }
    } -ParameterFilter { $Directory }
    Mock Test-Path { $true }

    $res = Resolve-PlanningWorktreeRoot -ContextPath @($script:sprintContext) -ReposParent $script:reposParent

    $res.PlanningRoot | Should -Be $script:sprintPlanning
    $res.Method | Should -Be 'SprintSiblingWorktree'
    $res.IsSprint | Should -BeTrue
    $res.SprintToken | Should -Be 'Sprint-0009-work-items'
  }

  It 'REFUSES to fall back to the stable _Planning worktree when a sprint context is detected but no sprint worktree exists' {
    Mock Get-ChildItem { @() } -ParameterFilter { $Directory }
    Mock Get-ChildItem { @() } -ParameterFilter { $Filter -eq 'OverView*.code-workspace' }
    # Even if a stable inbox exists, the resolver must NOT silently choose it.
    Mock Test-Path { $true }

    { Resolve-PlanningWorktreeRoot -ContextPath @($script:sprintContext) -ReposParent $script:reposParent } |
      Should -Throw '*Refusing to fall back to the stable*'
  }

  It 'resolves a sprint _Planning worktree from a widened OverView*.code-workspace fallback' {
    Mock Get-ChildItem { @() } -ParameterFilter { $Directory }
    Mock Get-ChildItem {
      [pscustomobject]@{ FullName = 'C:\Repos\OverView.code-workspace'; LastWriteTime = Get-Date }
    } -ParameterFilter { $Filter -eq 'OverView*.code-workspace' }
    Mock Get-Content {
      '{ "folders": [ { "path": "C:/Repos/_Planning-wt-18-Sprint-0009-work-items" } ] }'
    } -ParameterFilter { $LiteralPath -eq 'C:\Repos\OverView.code-workspace' }
    Mock Test-Path { $true }
    Mock Resolve-Path { [pscustomobject]@{ Path = $script:sprintPlanning } }

    $res = Resolve-PlanningWorktreeRoot -ContextPath @($script:sprintContext) -ReposParent $script:reposParent

    $res.PlanningRoot | Should -Be $script:sprintPlanning
    $res.Method | Should -Be 'SprintWorkspaceFile'
    $res.IsSprint | Should -BeTrue
  }

  It 'falls back to stable _Planning from Overview.code-workspace when no sprint overview exists' {
    $outsideSprintContext = 'C:\Tools\scratch'
    Mock Get-ChildItem { @() } -ParameterFilter { $Filter -eq 'OverView.Sprint*.code-workspace' }
    Mock Get-ChildItem {
      [pscustomobject]@{ FullName = 'C:\Repos\Overview.code-workspace'; LastWriteTime = Get-Date }
    } -ParameterFilter { $Filter -eq 'OverView.code-workspace' }
    Mock Get-Content {
      '{ "folders": [ { "path": "_Planning" } ] }'
    } -ParameterFilter { $LiteralPath -eq 'C:\Repos\Overview.code-workspace' }
    Mock Test-Path { $true }
    Mock Resolve-Path { [pscustomobject]@{ Path = $script:stablePlanning } }

    $res = Resolve-PlanningWorktreeRoot -ContextPath @($outsideSprintContext) -ReposParent $script:reposParent

    $res.PlanningRoot | Should -Be $script:stablePlanning
    $res.Method | Should -Be 'StableWorkspaceFile'
    $res.IsSprint | Should -BeFalse
  }

  It 'does NOT accept a stable-only OverView workspace folder when a sprint context is detected' {
    Mock Get-ChildItem { @() } -ParameterFilter { $Directory }
    Mock Get-ChildItem {
      [pscustomobject]@{ FullName = 'C:\Repos\OverView.code-workspace'; LastWriteTime = Get-Date }
    } -ParameterFilter { $Filter -eq 'OverView*.code-workspace' }
    # Workspace lists only the stable _Planning folder (the real-world bug).
    Mock Get-Content {
      '{ "folders": [ { "path": "_Planning" } ] }'
    } -ParameterFilter { $LiteralPath -eq 'C:\Repos\OverView.code-workspace' }
    Mock Test-Path { $true }

    { Resolve-PlanningWorktreeRoot -ContextPath @($script:sprintContext) -ReposParent $script:reposParent } |
      Should -Throw '*Refusing to fall back to the stable*'
  }

  It 'honors an explicit -PlanningRoot override' {
    Mock Test-Path { $true }
    Mock Resolve-Path { [pscustomobject]@{ Path = $script:sprintPlanning } }

    $res = Resolve-PlanningWorktreeRoot -PlanningRoot $script:sprintPlanning

    $res.PlanningRoot | Should -Be $script:sprintPlanning
    $res.Method | Should -Be 'ExplicitPlanningRoot'
    $res.IsSprint | Should -BeTrue
  }

  It 'throws when an explicit -PlanningRoot has no ScopeCreep-Inbox.md' {
    Mock Test-Path { $false }

    { Resolve-PlanningWorktreeRoot -PlanningRoot 'C:\Repos\NotAPlanningRoot' } |
      Should -Throw '*does not contain*'
  }

  It 'falls back to the stable _Planning worktree only when NO sprint context is present' {
    $stableContext = 'C:\Repos\ATAP.Utilities\src\ATAP.Utilities.BuildTooling.PowerShell\public'
    Mock Get-ChildItem { @() } -ParameterFilter { $Filter -eq 'OverView*.code-workspace' }
    Mock Test-Path { $true }

    $res = Resolve-PlanningWorktreeRoot -ContextPath @($stableContext) -ReposParent $script:reposParent

    $res.PlanningRoot | Should -Be $script:stablePlanning
    $res.Method | Should -Be 'StableReposParent'
    $res.IsSprint | Should -BeFalse
  }
}

# Real folders: the search outside a sprint folder must follow the sprint number (SC-0278).
Describe 'Resolve-PlanningWorktreeRoot outside a sprint folder' -Tag 'Unit' {
  BeforeAll {
    function New-PlanningFolder {
      param([string]$Name)
      $folder = Join-Path $script:repos $Name
      New-Item -ItemType Directory -Path "$folder\ScopeCreepManagement" -Force | Out-Null
      Set-Content -LiteralPath "$folder\ScopeCreepManagement\ScopeCreep-Inbox.md" -Value '# Inbox'
      $folder
    }
    function New-Overview {
      param([string]$Name, [string[]]$Folder, [object]$SprintNumber, [datetime]$Written = [datetime]::new(2026, 1, 1))
      $data = [ordered]@{ folders = @($Folder | ForEach-Object { @{ path = $_ } }) }
      if ($null -ne $SprintNumber) { $data.sprintEphemeral = @{ sprintNumber = $SprintNumber } }
      $path = Join-Path $script:repos "$Name.code-workspace"
      $data | ConvertTo-Json -Depth 5 | Set-Content -LiteralPath $path
      (Get-Item -LiteralPath $path).LastWriteTime = $Written
    }
    function Resolve-Outside {
      Resolve-PlanningWorktreeRoot -ContextPath (Join-Path $TestDrive 'Elsewhere') -ReposParent $script:repos
    }
    $script:name17 = '_Planning-wt-44-Sprint-0017-work-items'
    $script:name18 = '_Planning-wt-50-Sprint-0018-work-items'
    $script:newest = [datetime]::new(2026, 6, 1)
  }

  BeforeEach {
    $script:repos = Join-Path $TestDrive ([guid]::NewGuid().ToString('N').Substring(0, 8))
    New-Item -ItemType Directory -Path $script:repos | Out-Null
    $script:planning17 = New-PlanningFolder $name17
    $script:planning18 = New-PlanningFolder $name18
    $script:stable = New-PlanningFolder '_Planning'
  }

  It 'chooses Sprint 18 although the Sprint 17 file has the old spelling and is newer' {
    New-Overview 'Overview.Sprint.0017' $name17 '0017' -Written $newest
    New-Overview 'Overview.Sprint0018' $name18 '0018'
    $res = Resolve-Outside
    $res.PlanningRoot | Should -Be $planning18
    $res.Method | Should -Be 'SprintOverviewWorkspaceFile'
    $res.IsSprint | Should -BeTrue
    $res.SprintToken | Should -Be 'Sprint-0018-work-items'
  }

  It 'chooses Sprint 18 when both files have the old spelling and Sprint 17 is newer' {
    New-Overview 'Overview.Sprint.0017' $name17 '0017' -Written $newest
    New-Overview 'Overview.Sprint.0018' $name18 '0018'
    (Resolve-Outside).PlanningRoot | Should -Be $planning18
  }

  It 'resolves from a single file named <_>' -ForEach @(
    'Overview.Sprint0018', 'Overview.Sprint.0018', 'Overview-wt-sprint0018', 'OverviewSprint0018', 'OVERVIEW.sprint0018'
  ) {
    New-Overview $_ $name18 '0018'
    (Resolve-Outside).PlanningRoot | Should -Be $planning18
  }

  It 'compares sprint numbers as numbers: 9 against 10' {
    $planning10 = New-PlanningFolder '_Planning-wt-2-Sprint-0010-work-items'
    New-PlanningFolder '_Planning-wt-1-Sprint-0009-work-items' | Out-Null
    New-Overview 'Overview.Sprint9' '_Planning-wt-1-Sprint-0009-work-items' '9' -Written $newest
    New-Overview 'Overview.Sprint10' '_Planning-wt-2-Sprint-0010-work-items' '10'
    (Resolve-Outside).PlanningRoot | Should -Be $planning10
  }

  It 'accepts both spellings of Sprint 18 when they name the same folders' {
    New-Overview 'Overview.Sprint.0018' "$name18/", 'Other' '0018' -Written $newest
    New-Overview 'Overview.Sprint0018' (Join-Path $repos 'other'), $name18 18
    (Resolve-Outside).PlanningRoot | Should -Be $planning18
  }

  It 'reports a conflict when both spellings of Sprint 18 name different folders' {
    New-Overview 'Overview.Sprint.0018' $name18, 'Other' '0018'
    New-Overview 'Overview.Sprint0018' $name18 '0018'
    { Resolve-Outside } | Should -Throw -ExpectedMessage '*conflict*Sprint 18*'
  }

  It 'reports a highest file that <Case>, and uses neither Sprint 17 nor stable' -ForEach @(
    @{ Case = 'is not valid JSON'; Text = '{ "folders": [' }
    @{ Case = 'is empty'; Text = '' }
    @{ Case = 'has no folders'; Text = '{ "sprintEphemeral": { "sprintNumber": "0018" } }' }
    @{ Case = 'declares another sprint'; Text = '{ "folders": [ { "path": "_Planning" } ], "sprintEphemeral": { "sprintNumber": "0017" } }' }
    @{ Case = 'lists a worktree of another sprint'; Text = '{ "folders": [ { "path": "_Planning-wt-44-Sprint-0017-work-items" } ], "sprintEphemeral": { "sprintNumber": "0018" } }' }
    @{ Case = 'does not say which sprint it describes'; Text = '{ "folders": [ { "path": "_Planning" } ] }' }
  ) {
    New-Overview 'Overview.Sprint.0017' $name17 '0017'
    Set-Content -LiteralPath (Join-Path $repos 'Overview.Sprint0018.code-workspace') -Value $Text -NoNewline
    { Resolve-Outside } | Should -Throw -ExpectedMessage '*Overview.Sprint0018.code-workspace*'
  }

  It 'returns stable, never Sprint 17, when the _Planning worktree of the highest file has no inbox' {
    New-Overview 'Overview.Sprint.0017' $name17 '0017'
    New-Overview 'Overview.Sprint0018' '_Planning-wt-99-Sprint-0018-work-items' '0018'
    $res = Resolve-Outside
    $res.PlanningRoot | Should -Be $stable
    $res.IsSprint | Should -BeFalse
  }

  It 'accepts a file without sprintEphemeral when its folder names show the sprint' {
    New-Overview 'Overview.Sprint0018' $name18
    (Resolve-Outside).PlanningRoot | Should -Be $planning18
  }

  It 'uses the stable _Planning folder when the highest sprint file lists stable folders only' {
    New-Overview 'Overview.Sprint.0015' '_Planning' '0015'
    $res = Resolve-Outside
    $res.PlanningRoot | Should -Be $stable
    $res.IsSprint | Should -BeFalse
  }

  It 'ignores conflicted copies and other file names' {
    New-Overview 'Overview.Sprint0018' $name18 '0018'
    Set-Content -LiteralPath (Join-Path $repos 'Overview.Sprint0019 (conflicted copy).code-workspace') -Value 'not json'
    (Resolve-Outside).PlanningRoot | Should -Be $planning18
  }

  It 'keeps the sprint of the current folder even when a higher sprint exists' {
    New-Overview 'Overview.Sprint0018' $name18 '0018'
    $inside = Join-Path $repos 'ATAP.Utilities-wt-150-Sprint-0017-work-items\src'
    (Resolve-PlanningWorktreeRoot -ContextPath $inside -ReposParent $repos).PlanningRoot | Should -Be $planning17
  }

  It 'reports two workspace files that name different _Planning folders for the sprint of the current folder' {
    # The folders are outside the repositories folder, so only the workspace files can name them.
    foreach ($number in 1, 2) {
      $folder = Join-Path $repos "Far$number\_Planning-wt-$number-Sprint-0020-work-items"
      New-PlanningFolder "Far$number\_Planning-wt-$number-Sprint-0020-work-items" | Out-Null
      New-Overview "OverView.Copy$number" $folder '0020'
    }
    $inside = Join-Path $repos 'ATAP.Utilities-wt-150-Sprint-0020-work-items\src'
    { Resolve-PlanningWorktreeRoot -ContextPath $inside -ReposParent $repos } | Should -Throw -ExpectedMessage '*different _Planning worktrees*'
  }
}
