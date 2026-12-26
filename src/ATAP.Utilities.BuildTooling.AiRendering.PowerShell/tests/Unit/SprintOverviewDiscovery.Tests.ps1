# Sprint Overview workspace discovery shared by the four instruction builders (SC-0278).
BeforeAll {
  Import-Module PSFramework -ErrorAction Stop
  $script:moduleRoot = (Resolve-Path "$PSScriptRoot/../..").Path
  $manifest = Join-Path $script:moduleRoot 'ATAP.Utilities.BuildTooling.AiRendering.PowerShell.psd1'
  # A promoted-module run supplies the installed manifest; otherwise test this source tree.
  if (-not [string]::IsNullOrWhiteSpace($env:ATAP_PROMOTED_MODULE_MANIFEST)) {
    $manifest = $env:ATAP_PROMOTED_MODULE_MANIFEST
  }
  $script:module = Import-Module $manifest -Force -PassThru -ErrorAction Stop

  function New-SprintFixture {
    # Creates the two sprint worktrees that a workspace file of this sprint names.
    param([string]$Root, [int]$Sprint)
    $tag = $Sprint.ToString('0000')
    $shared = Join-Path $Root "SharedVSCode-wt-1-Sprint-$tag-work-items"
    $repo = Join-Path $Root "Example-wt-2-Sprint-$tag-work-items"
    New-Item -ItemType Directory -Path (Join-Path $shared '.github'), $repo -Force | Out-Null
    foreach ($name in 'CLAUDE-base.md', 'AGENTS-base.md', 'GEMINI.md', '.github/copilot-instructions.md') {
      Set-Content -LiteralPath (Join-Path $shared $name) -Value "# Rules of sprint $tag. Core instructions live in AGENTS.md." -Encoding utf8
    }
    $repo
  }

  function New-OverviewFile {
    param(
      [string]$Root,
      [string]$Name,
      [int]$Sprint,
      [object]$SprintNumber = $Sprint.ToString('0000'),
      [string[]]$Folders,
      [datetime]$Written = [datetime]::new(2026, 1, 1)
    )
    $tag = $Sprint.ToString('0000')
    if (-not $Folders) {
      $Folders = "SharedVSCode-wt-1-Sprint-$tag-work-items", "Example-wt-2-Sprint-$tag-work-items"
    }
    $data = [ordered]@{ folders = @($Folders | ForEach-Object { @{ path = $_ } }) }
    if ($null -ne $SprintNumber) { $data.sprintEphemeral = @{ sprintNumber = $SprintNumber } }
    $path = Join-Path $Root "$Name.code-workspace"
    $data | ConvertTo-Json -Depth 5 | Set-Content -LiteralPath $path -Encoding utf8
    (Get-Item -LiteralPath $path).LastWriteTime = $Written
    $path
  }

  function Invoke-Builder {
    # Build-AIInstructionsPerRepository reports errors in its result, the others throw.
    param([string]$Name, [string]$WorktreeRoot, [switch]$Write)
    $result = & $Name -WorktreeRoot $WorktreeRoot -WhatIf:(-not $Write) -Confirm:$false
    if ($result.Errors.Count -gt 0) { throw ($result.Errors -join '; ') }
    $result
  }
}

AfterAll {
  Remove-Module -ModuleInfo $script:module -Force -ErrorAction SilentlyContinue
}

Describe 'Sprint Overview discovery: <Builder>' -Tag 'Unit' -ForEach @(
  @{ Builder = 'Build-CLAUDEPerRepository' }
  @{ Builder = 'Build-AGENTSPerRepository' }
  @{ Builder = 'Build-AgentSpecificPerRepository' }
  @{ Builder = 'Build-AIInstructionsPerRepository' }
) {
  BeforeEach {
    $script:root = Join-Path $TestDrive ([guid]::NewGuid().ToString('N').Substring(0, 8))
    $script:repo17 = New-SprintFixture -Root $script:root -Sprint 17
    $script:repo18 = New-SprintFixture -Root $script:root -Sprint 18
  }

  It 'builds Sprint 18 when the older Sprint 17 file is newer on disk' {
    New-OverviewFile -Root $root -Name 'Overview.Sprint.0017' -Sprint 17 -Written ([datetime]::new(2026, 6, 1)) | Out-Null
    $expected = New-OverviewFile -Root $root -Name 'Overview.Sprint0018' -Sprint 18

    (Invoke-Builder $Builder $repo18 -Write).WorkspacePath | Should -Be $expected

    $written = @(Get-ChildItem -LiteralPath $repo18 -Recurse -File -Force)
    $written | Should -Not -BeNullOrEmpty
    $written | ForEach-Object { Get-Content -LiteralPath $_.FullName -Raw | Should -Match 'Rules of sprint 0018' }
    Get-ChildItem -LiteralPath $repo17 -Recurse -File -Force | Should -BeNullOrEmpty
  }

  It 'finds a workspace that exists only as <Name>' -ForEach @(
    @{ Name = 'Overview.Sprint0018' }
    @{ Name = 'Overview.Sprint.0018' }
    @{ Name = 'Overview-wt-sprint0018' }
    @{ Name = 'OverviewSprint0018' }
    @{ Name = 'overVIEW.sPRINT0018' }
  ) {
    $expected = New-OverviewFile -Root $root -Name $Name -Sprint 18
    (Invoke-Builder $Builder $repo18).WorkspacePath | Should -Be $expected
  }

  It 'prefers the canonical spelling when both files of Sprint 18 agree' {
    New-OverviewFile -Root $root -Name 'Overview.Sprint.0018' -Sprint 18 -Written ([datetime]::new(2026, 6, 1)) | Out-Null
    $expected = New-OverviewFile -Root $root -Name 'Overview.Sprint0018' -Sprint 18
    (Invoke-Builder $Builder $repo18).WorkspacePath | Should -Be $expected
  }

  It 'reports a conflict when both files of Sprint 18 name different folders' {
    New-OverviewFile -Root $root -Name 'Overview.Sprint.0018' -Sprint 18 -Folders 'SharedVSCode-wt-1-Sprint-0018-work-items' | Out-Null
    New-OverviewFile -Root $root -Name 'Overview.Sprint0018' -Sprint 18 | Out-Null
    { Invoke-Builder $Builder $repo18 } | Should -Throw -ExpectedMessage '*conflict*Sprint 18*'
  }

  It 'compares sprint numbers as numbers: 9 against 10' {
    $repo10 = New-SprintFixture -Root $root -Sprint 10
    New-SprintFixture -Root $root -Sprint 9 | Out-Null
    New-OverviewFile -Root $root -Name 'Overview.Sprint9' -Sprint 9 -Written ([datetime]::new(2026, 6, 1)) | Out-Null
    $expected = New-OverviewFile -Root $root -Name 'Overview.Sprint10' -Sprint 10
    (Invoke-Builder $Builder $repo10).WorkspacePath | Should -Be $expected
  }

  It 'reports an unreadable highest file instead of using the older sprint' {
    New-OverviewFile -Root $root -Name 'Overview.Sprint.0017' -Sprint 17 | Out-Null
    Set-Content -LiteralPath (Join-Path $root 'Overview.Sprint0018.code-workspace') -Value '{ "folders": [' -Encoding utf8
    { Invoke-Builder $Builder $repo18 } | Should -Throw -ExpectedMessage '*Overview.Sprint0018.code-workspace*'
    Get-ChildItem -LiteralPath $repo17 -Recurse -File -Force | Should -BeNullOrEmpty
  }

  It 'uses an explicit WorkspacePath without searching' {
    $explicit = New-OverviewFile -Root $root -Name 'Overview.Sprint.0017' -Sprint 17
    New-OverviewFile -Root $root -Name 'Overview.Sprint0018' -Sprint 18 | Out-Null
    (& $Builder -WorktreeRoot $repo18 -WorkspacePath $explicit -WhatIf).WorkspacePath | Should -Be $explicit
  }

  It 'reports a folder without any sprint workspace' {
    { Invoke-Builder $Builder $repo18 } | Should -Throw -ExpectedMessage '*No Overview sprint code-workspace file found*'
  }
}

Describe 'Get-SprintOverviewWorkspaceFile [private]' -Tag 'Unit' {
  BeforeEach {
    $script:root = Join-Path $TestDrive ([guid]::NewGuid().ToString('N').Substring(0, 8))
    New-Item -ItemType Directory -Path $script:root | Out-Null
    New-OverviewFile -Root $root -Name 'Overview.Sprint.0017' -Sprint 17 | Out-Null
    $script:find = { param($Path) Get-SprintOverviewWorkspaceFile -Path $Path }
  }

  It 'rejects a highest file whose sprintNumber is <Value>' -ForEach @(
    @{ Value = '0017' }
    @{ Value = 'eighteen' }
    @{ Value = $null }
  ) {
    New-OverviewFile -Root $root -Name 'Overview.Sprint0018' -Sprint 18 -SprintNumber $Value | Out-Null
    { & $module $find $root } | Should -Throw -ExpectedMessage '*Overview.Sprint0018.code-workspace*sprintNumber*'
  }

  It 'rejects a Sprint 18 file that still lists a Sprint 17 worktree' {
    New-OverviewFile -Root $root -Name 'Overview.Sprint0018' -Sprint 18 -Folders 'SharedVSCode-wt-1-Sprint-0017-work-items' | Out-Null
    { & $module $find $root } | Should -Throw -ExpectedMessage '*belongs to another sprint*'
  }

  It 'rejects an empty highest file' {
    Set-Content -LiteralPath (Join-Path $root 'Overview.Sprint0018.code-workspace') -Value '' -NoNewline
    { & $module $find $root } | Should -Throw -ExpectedMessage '*Overview.Sprint0018.code-workspace*'
  }

  It 'rejects a locked highest file' {
    $path = New-OverviewFile -Root $root -Name 'Overview.Sprint0018' -Sprint 18
    $lock = [IO.File]::Open($path, 'Open', 'Read', 'None')
    try {
      { & $module $find $root } | Should -Throw -ExpectedMessage '*Overview.Sprint0018.code-workspace*'
    } finally {
      $lock.Dispose()
    }
  }

  It 'reports an unreadable second spelling of the highest sprint' {
    New-OverviewFile -Root $root -Name 'Overview.Sprint0018' -Sprint 18 | Out-Null
    Set-Content -LiteralPath (Join-Path $root 'Overview.Sprint.0018.code-workspace') -Value 'not json'
    { & $module $find $root } | Should -Throw -ExpectedMessage '*Overview.Sprint.0018.code-workspace*'
  }

  It 'accepts the same folders in another order, case and path form' {
    New-OverviewFile -Root $root -Name 'Overview.Sprint.0018' -Sprint 18 -Folders (Join-Path $root 'Two'), 'one/' | Out-Null
    $expected = New-OverviewFile -Root $root -Name 'Overview.Sprint0018' -Sprint 18 -SprintNumber 18 -Folders 'One', 'two'
    (& $module $find $root).FullName | Should -Be $expected
  }

  It 'accepts trailing commas and stable folders of repositories without a sprint worktree' {
    $path = Join-Path $root 'Overview.Sprint0018.code-workspace'
    Set-Content -LiteralPath $path -Value '{ "folders": [ { "path": "Stable", }, ], "sprintEphemeral": { "sprintNumber": "0018", }, }'
    (& $module $find $root).FullName | Should -Be $path
  }

  It 'ignores the stable workspace, copies and other file names' {
    foreach ($name in 'OverView', 'Overview.Sprint0019 (conflicted copy)', 'Overview.Sprint0019.Backup', 'MyOverview.Sprint0019') {
      Set-Content -LiteralPath (Join-Path $root "$name.code-workspace") -Value 'not json'
    }
    (& $module $find $root).Name | Should -Be 'Overview.Sprint.0017.code-workspace'
  }
}
