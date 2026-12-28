#Requires -Version 7.0

BeforeAll {
  # Never inspect workstation settings or scheduled tasks from a unit test.
  function Set-UserSettingsSymlink {
    [CmdletBinding(SupportsShouldProcess)]
    param([string]$SharedVSCodeWorktreePath, [switch]$CheckOnly, [string[]]$WorktreePaths)
    throw 'Unmocked settings audit'
  }
  function Set-SprintLoginScheduledTaskTarget {
    [CmdletBinding(SupportsShouldProcess)]
    param([string]$Boundary, [string]$ATAPUtilitiesRoot, [string]$GitRoot,
      [string]$LoginScriptPath, [string[]]$WorktreePaths, [switch]$CheckOnly)
    throw 'Unmocked scheduled task audit'
  }
  if (-not (Get-Command Write-PSFMessage -ErrorAction SilentlyContinue)) {
    function global:Write-PSFMessage { param([Parameter(ValueFromRemainingArguments = $true)]$Rest) }
  }
  $moduleRoot = Split-Path (Split-Path $PSScriptRoot -Parent) -Parent
  . (Join-Path $moduleRoot 'private/Get-SprintGeneratedArtifactState.ps1')
  . (Join-Path $moduleRoot 'private/Invoke-SprintEndNativeCommand.ps1')
  foreach ($publicFunction in Get-ChildItem -LiteralPath (Join-Path $moduleRoot 'public') -Filter '*.ps1' -File) {
    . $publicFunction.FullName
  }

  $script:reference = '{"root":"Ace-wt-45-Sprint-0015-work-items"}'
  function New-RetentionFixture {
    $root = Join-Path $TestDrive ([guid]::NewGuid().ToString('N'))
    $planning = Join-Path $root '_Planning-wt-35-Sprint-0015-work-items'
    $ace = Join-Path $root 'Ace-wt-45-Sprint-0015-work-items'
    $archive = Join-Path $root 'archive'
    foreach ($directory in @($planning, (Join-Path $ace '_generated'), $archive, (Join-Path $root 'Ace/_generated'))) {
      New-Item -ItemType Directory -Path $directory -Force | Out-Null
    }
    Set-Content -LiteralPath (Join-Path $archive 'manifest.csv') -Value 'Repository,RelativePath,Bytes,SHA256,SourceLastWriteUtc,CopiedRun'
    Set-Content -LiteralPath (Join-Path $ace '_generated/receipt.json') -Value $script:reference
    @{ Root = $root; Planning = $planning; Ace = $ace; Archive = $archive; Worktrees = @($ace, $planning) }
  }
  function Add-RetentionNotebook {
    param([string]$Planning)
    New-Item -ItemType Directory -Path (Join-Path $Planning 'SprintRetrospective') -Force | Out-Null
    Set-Content -LiteralPath (Join-Path $Planning 'SprintRetrospective/Notebook-SprintWorkSession-0015-End.md') -Value 'fixture'
  }
  function Invoke-RetentionBoundary {
    param($Fixture, [hashtable]$Extra = @{})
    Test-SprintEndBoundaryState -GitRoot $Fixture.Root -WorktreePaths $Fixture.Worktrees -ProfilePaths @() `
      -ProhibitedEnvironmentVariableNames @() @Extra
  }
  function Add-RetentionReference {
    param([string]$Path)
    New-Item -ItemType Directory -Path (Split-Path $Path -Parent) -Force | Out-Null
    Set-Content -LiteralPath $Path -Value $script:reference
  }
}

Describe 'SprintEnd boundary check with retained _generated folders' -Tag 'Unit' {
  BeforeEach {
    Mock Write-PSFMessage {}
    Mock Set-UserSettingsSymlink { [PSCustomObject]@{ Ok = $true } }
    Mock Set-SprintLoginScheduledTaskTarget { [PSCustomObject]@{ Ok = $true; Failures = @() } }
    $script:fixture = New-RetentionFixture
    $script:retain = @{ RetainedGeneratedArtifacts = $true; GeneratedArtifactArchive = $script:fixture.Archive }
  }

  It 'still fails on a _generated reference without the switch' {
    $result = Invoke-RetentionBoundary $script:fixture
    $result.Failures | Should -Be @('GeneratedArtifactReferences')
  }

  It 'lists a worktree _generated reference as retained and passes' {
    $result = Invoke-RetentionBoundary $script:fixture $script:retain
    $result.Ok | Should -BeTrue
    $result.RetainedGeneratedArtifactReferences.Count | Should -Be 1
    $result.RetainedGeneratedArtifactReferences[0].Classification | Should -Be 'RetainedGeneratedArtifact'
    $result.GeneratedArtifactReferences | Should -BeNullOrEmpty
    $result.StaleReferences.Count | Should -Be 1
  }

  It 'still fails for the same reference outside _generated' {
    Add-RetentionReference (Join-Path $script:fixture.Ace 'config/settings.json')
    $result = Invoke-RetentionBoundary $script:fixture $script:retain
    $result.Failures | Should -Be @('StaleSprintReferences')
    $result.RetainedGeneratedArtifactReferences.Count | Should -Be 1
  }

  It 'still fails for a _generated reference the archive does not cover at <Path>' -ForEach @(
    @{ Path = 'Ace/_generated/stable.json' },
    @{ Path = 'Ace-wt-45-Sprint-0015-work-items/src/_generated/nested.json' },
    @{ Path = 'Other-wt-1-Sprint-0015-work-items/_generated/unlisted.json' }
  ) {
    Add-RetentionReference (Join-Path $script:fixture.Root $Path)
    $result = Invoke-RetentionBoundary $script:fixture $script:retain
    $result.Failures | Should -Be @('GeneratedArtifactReferences')
    $result.GeneratedArtifactReferences.Count | Should -Be 1
  }

  It 'refuses the switch without <Missing>' -ForEach @(
    @{ Missing = 'the archive folder' }, @{ Missing = 'an archive manifest' }, @{ Missing = 'worktree paths' }
  ) {
    $extra = @{ RetainedGeneratedArtifacts = $true; GeneratedArtifactArchive = $script:fixture.Archive }
    if ($Missing -eq 'the archive folder') { $extra.Remove('GeneratedArtifactArchive') }
    if ($Missing -eq 'an archive manifest') { $extra.GeneratedArtifactArchive = $script:fixture.Planning }
    if ($Missing -eq 'worktree paths') { $script:fixture.Worktrees = @() }
    { Invoke-RetentionBoundary $script:fixture $extra } | Should -Throw '*RetainedGeneratedArtifacts requires*'
  }
}

Describe 'SprintEnd lifecycle keeping _generated folders' -Tag 'Unit' {
  BeforeEach {
    Mock Write-PSFMessage {}
    Mock Set-UserSettingsSymlink { [PSCustomObject]@{ Ok = $true } }
    Mock Set-SprintLoginScheduledTaskTarget { [PSCustomObject]@{ Ok = $true; Failures = @(); Tasks = @() } }
    Mock Get-SprintEndContext {
      [PSCustomObject]@{ Ok = $true; ClosedSprintNumber = '0015'; NextSprintNumber = '0016'; Detail = 'fixture' }
    }
    Mock Test-SprintEndCommandSurface { [PSCustomObject]@{ Ok = $true; Failures = @() } }
    Mock Test-SprintPrerequisites { [PSCustomObject]@{ AllOk = $true; Failures = @() } }
    Mock Test-SprintEndWorktreeState { [PSCustomObject]@{ Ok = $true; Failures = @() } }
    Mock Test-SprintEndWriteTarget { [PSCustomObject]@{ Ok = $true; BlockedPaths = @(); Failures = @() } }
    Mock Get-SprintGeneratedArtifactState { [PSCustomObject]@{ Ok = $true; Failures = @() } }
    Mock Clear-SprintGeneratedArtifacts { throw 'The clear must not run.' }
    Mock New-SprintEndHandoff { [PSCustomObject]@{ Planned = $true } }
    Mock Invoke-SprintEndInfrastructureCleanup { [PSCustomObject]@{ Ok = $true } }
    Mock Test-SprintCheckpointCoverage { [PSCustomObject]@{ Ok = $true; Failures = @() } }
    $script:fixture = New-RetentionFixture
    Add-RetentionNotebook $script:fixture.Planning
    $script:parameters = @{
      VerifyCheckpoints = $true
      GitRoot = $script:fixture.Root
      PlanningRoot = $script:fixture.Planning
      SharedVSCodeWorktreePath = $script:fixture.Ace
      WorktreePaths = $script:fixture.Worktrees
      EvidenceRoot = Join-Path $script:fixture.Root 'evidence'
      RetainedGeneratedArtifacts = $true
      GeneratedArtifactArchive = $script:fixture.Archive
    }
  }

  It 'refuses the switch together with ClearGeneratedArtifacts' {
    { Invoke-SprintEndLifecycle @script:parameters -ClearGeneratedArtifacts -WhatIf } |
      Should -Throw '*cannot be used together with -ClearGeneratedArtifacts*'
    Should -Invoke Get-SprintGeneratedArtifactState -Times 0
  }

  It 'refuses the switch without the archive folder' {
    $script:parameters.Remove('GeneratedArtifactArchive')
    { Invoke-SprintEndLifecycle @script:parameters -WhatIf } | Should -Throw '*requires -GeneratedArtifactArchive*'
  }

  It 'shows in the dry run what the final check will say about the retained files' {
    $result = Invoke-SprintEndLifecycle @script:parameters -CleanupInfrastructure -WhatIf
    $result.Ok | Should -BeTrue
    $result.Phases.FinalBoundary.Skipped | Should -BeTrue
    $result.Phases.FinalBoundary.RetainedGeneratedArtifactReferences.Count | Should -Be 1
    $result.Phases.FinalBoundary.GeneratedArtifactReferences | Should -BeNullOrEmpty
    Should -Invoke Get-SprintGeneratedArtifactState -Times 1
  }

  It 'fails the dry run for a _generated reference the archive does not cover' {
    Add-RetentionReference (Join-Path $script:fixture.Ace 'src/_generated/nested.json')
    $result = Invoke-SprintEndLifecycle @script:parameters -CleanupInfrastructure -WhatIf
    $result.Ok | Should -BeFalse
    $result.Failures | Should -Contain 'FinalBoundary'
    $result.Phases.FinalBoundary.GeneratedArtifactReferences.Count | Should -Be 1
  }

  It 'checks the copy before the boundary reset changes a file under _generated' {
    $receipt = Join-Path $script:fixture.Ace '_generated/receipt.json'
    Mock Set-SprintBoundaryContext { Add-Content -LiteralPath $receipt -Value ' '; [PSCustomObject]@{ Errors = @() } }
    Mock Assert-MainBranchTemplateRef { [PSCustomObject]@{ Ok = $true; WouldThrow = $false; Violations = @() } }
    $copied = (Get-Item -LiteralPath $receipt).Length
    Mock Get-SprintGeneratedArtifactState {
      $same = (Get-Item -LiteralPath $receipt).Length -eq $copied
      [PSCustomObject]@{ Ok = $same; Failures = @($same ? @() : 'UnarchivedGeneratedArtifacts') }
    }
    Mock Test-SprintEndBoundaryState { [PSCustomObject]@{ Ok = $true; Failures = @() } }
    $result = Invoke-SprintEndLifecycle @script:parameters -ApplyBoundary -Confirm:$false
    Should -Invoke Set-SprintBoundaryContext -Times 1 -Exactly
    $result.Failures | Should -Not -Contain 'GeneratedArtifacts'
    Should -Invoke Get-SprintGeneratedArtifactState -Times 1 -Exactly
    Should -Invoke Test-SprintEndBoundaryState -Times 1 -ParameterFilter { $RetainedGeneratedArtifacts }
  }

  It 'applies no boundary reset when the gate fails' {
    Mock Set-SprintBoundaryContext { [PSCustomObject]@{ Errors = @() } }
    Mock Get-SprintGeneratedArtifactState { [PSCustomObject]@{ Ok = $false; Failures = @('UnarchivedGeneratedArtifacts') } }
    Mock Test-SprintEndBoundaryState { [PSCustomObject]@{ Ok = $true; Failures = @() } }
    $result = Invoke-SprintEndLifecycle @script:parameters -ApplyBoundary -Confirm:$false
    $result.Failures | Should -Contain 'GeneratedArtifacts'
    Should -Invoke Set-SprintBoundaryContext -Times 0
  }

  It 'lists other referring files in the dry run without failing, and says what it did not search' {
    $output = Join-Path $script:fixture.Ace 'obj/Debug/rpswa.dswa.cache.json'
    Add-RetentionReference $output
    $result = Invoke-SprintEndLifecycle @script:parameters -CleanupInfrastructure -WhatIf
    $result.Ok | Should -BeTrue
    $result.Phases.FinalBoundary.LiveStaleReferenceFiles | Should -Be @([IO.Path]::GetFullPath($output))
    $result.Phases.FinalBoundary.Detail | Should -Match '1 other file'
    $result.Phases.FinalBoundary.Detail | Should -Match 'sprint worktrees only'
  }

  It 'refuses a handoff with the copy but neither the retain nor the clear switch' {
    $script:parameters.Remove('RetainedGeneratedArtifacts')
    { Invoke-SprintEndLifecycle @script:parameters -WriteHandoff -WhatIf } |
      Should -Throw '*-RetainedGeneratedArtifacts or -ClearGeneratedArtifacts*'
  }

  It 'plans no worktree removal and passes the switch to the handoff' {
    $result = Invoke-SprintEndLifecycle @script:parameters -WriteHandoff -WhatIf
    $result.Phases.ClosePlan.WorktreeRemovalPlanned | Should -Not -Contain $true
    $result.Phases.ClosePlan.BranchDeletePlanned | Should -Not -Contain $true
    Should -Invoke New-SprintEndHandoff -Times 1 -ParameterFilter {
      $RetainedGeneratedArtifacts -and $GeneratedArtifactArchive -eq $script:fixture.Archive
    }
  }

  It 'passes the switch to the live final check only when the gate passes' {
    Mock Set-SprintBoundaryContext { [PSCustomObject]@{ Errors = @() } }
    Mock Test-SprintEndBoundaryState { [PSCustomObject]@{ Ok = $true; Failures = @() } }
    $null = Invoke-SprintEndLifecycle @script:parameters -CleanupInfrastructure -Confirm:$false
    Should -Invoke Test-SprintEndBoundaryState -Times 1 -ParameterFilter {
      $RetainedGeneratedArtifacts -and $GeneratedArtifactArchive -eq $script:fixture.Archive
    }

    Mock Get-SprintGeneratedArtifactState { [PSCustomObject]@{ Ok = $false; Failures = @('UnarchivedGeneratedArtifacts') } }
    $result = Invoke-SprintEndLifecycle @script:parameters -CleanupInfrastructure -Confirm:$false
    $result.Failures | Should -Contain 'GeneratedArtifacts'
    Should -Invoke Test-SprintEndBoundaryState -Times 1 -Exactly -ParameterFilter { $RetainedGeneratedArtifacts }
  }
}

Describe 'SprintEnd handoff keeping _generated folders' -Tag 'Unit' {
  BeforeEach {
    Mock Write-PSFMessage {}
    $script:fixture = New-RetentionFixture
    $script:parameters = @{
      GitRoot = $script:fixture.Root
      WorktreePaths = $script:fixture.Worktrees
      EvidenceRoot = Join-Path $script:fixture.Root 'evidence'
      OutputPath = Join-Path $script:fixture.Root 'HANDOFF.Sprint0015.md'
      Confirm = $false
    }
    function Get-RetentionHandoffCode {
      param([hashtable]$Extra = @{})
      $result = New-SprintEndHandoff @script:parameters @Extra
      $code = [regex]::Match((Get-Content -LiteralPath $result.Path -Raw), '(?s)```powershell\r?\n(.*?)\r?\n```').Groups[1].Value
      $tokens = $null
      $parseErrors = $null
      $null = [System.Management.Automation.Language.Parser]::ParseInput($code, [ref]$tokens, [ref]$parseErrors)
      @($parseErrors).Count | Should -Be 0
      $code
    }
  }

  It 'removes the worktrees without the switch' {
    Get-RetentionHandoffCode | Should -Match 'Remove-SprintWorktreeSafely'
  }

  It 'removes no worktree or branch and tells the final check about the retained files' {
    $code = Get-RetentionHandoffCode -Extra @{ RetainedGeneratedArtifacts = $true; GeneratedArtifactArchive = $script:fixture.Archive }
    $code | Should -Not -Match 'Remove-SprintWorktreeSafely|worktree remove|branch -D'
    $code | Should -Match 'pull --ff-only'
    $code | Should -Match 'merge deletes the sprint branches on GitHub'
    $code | Should -Match '\$boundaryTestParams\.RetainedGeneratedArtifacts = \$true'
    $code | Should -Match ([regex]::Escape($script:fixture.Archive))
  }

  It 'refuses the switch without the archive folder' {
    { New-SprintEndHandoff @script:parameters -RetainedGeneratedArtifacts } |
      Should -Throw '*requires -GeneratedArtifactArchive*'
  }
}
