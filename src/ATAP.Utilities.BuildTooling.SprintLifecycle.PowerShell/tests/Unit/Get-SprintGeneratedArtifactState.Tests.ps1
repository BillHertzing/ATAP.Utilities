#Requires -Version 7.0

# Task 16.91.b (SC-0470): the R-38 gate that keeps _generated out of stable
# branches. Fixtures are real git repositories under TestDrive.

BeforeAll {
  if (-not (Get-Command Write-PSFMessage -ErrorAction SilentlyContinue)) {
    function global:Write-PSFMessage { param([Parameter(ValueFromRemainingArguments = $true)]$Rest) }
  }
  $moduleRoot = Join-Path $PSScriptRoot '..\..'
  . (Join-Path $moduleRoot 'private\Invoke-SprintEndNativeCommand.ps1')
  . (Join-Path $moduleRoot 'private\Get-SprintGeneratedArtifactState.ps1')

  function New-FixtureRepository {
    param([string]$Path)
    New-Item -ItemType Directory -Path $Path -Force | Out-Null
    & git -C $Path init --quiet 2>&1 | Out-Null
    & git -C $Path config user.email 'fixture@example.invalid'
    & git -C $Path config user.name 'Fixture'
    Set-Content -LiteralPath (Join-Path $Path '.gitignore') -Value '_generated/'
    Set-Content -LiteralPath (Join-Path $Path 'readme.md') -Value 'fixture'
    & git -C $Path add -A 2>&1 | Out-Null
    & git -C $Path commit --quiet -m 'init' 2>&1 | Out-Null
    $Path
  }

  function New-FixtureFile {
    param([string]$Path, [string]$Value = 'x')
    New-Item -ItemType Directory -Path (Split-Path -Path $Path -Parent) -Force | Out-Null
    Set-Content -LiteralPath $Path -Value $Value
  }
}

Describe 'Get-SprintGeneratedArtifactState' {
  BeforeEach {
    $script:root = Join-Path $TestDrive ([guid]::NewGuid().ToString('N'))
    $script:planning = New-FixtureRepository (Join-Path $script:root '_Planning-wt-40-Sprint-0016-work-items')
    $script:ace = New-FixtureRepository (Join-Path $script:root 'Ace-wt-47-Sprint-0016-work-items')
    $script:worktrees = @($script:planning, $script:ace)
  }

  It 'passes when nothing under _generated is tracked or cited' {
    New-FixtureFile (Join-Path $script:ace '_generated/Sprint0016/scratch.log')
    New-FixtureFile (Join-Path $script:planning 'Tasks.Sprint0016.md') '- [ ] Task 16.1 no evidence yet'

    $result = Get-SprintGeneratedArtifactState -WorktreePaths $script:worktrees -PlanningRoot $script:planning

    $result.Ok | Should -BeTrue
    $result.TrackedPaths.Count | Should -Be 0
    $result.CitedPaths.Count | Should -Be 0
  }

  It 'fails on a force-added _generated file and names it' {
    New-FixtureFile (Join-Path $script:ace '_generated/Sprint0016/evidence.json')
    & git -C $script:ace add -f '_generated/Sprint0016/evidence.json' 2>&1 | Out-Null

    $result = Get-SprintGeneratedArtifactState -WorktreePaths $script:worktrees -PlanningRoot $script:planning

    $result.Ok | Should -BeFalse
    $result.Failures | Should -Contain 'TrackedGeneratedArtifacts'
    $result.TrackedPaths.Count | Should -Be 1
    $result.TrackedPaths[0].Path | Should -Be '_generated/Sprint0016/evidence.json'
    $result.TrackedPaths[0].Worktree | Should -Be ([IO.Path]::GetFullPath($script:ace))
  }

  It 'fails when a board cites an existing _generated file' {
    New-FixtureFile (Join-Path $script:planning '_generated/Sprint0016/Task16.1/Evidence.md')
    New-FixtureFile (Join-Path $script:planning 'Tasks.Sprint0016.md') `
      '- [x] Task 16.1 Evidence: `_generated/Sprint0016/Task16.1/Evidence.md`.'

    $result = Get-SprintGeneratedArtifactState -WorktreePaths $script:worktrees -PlanningRoot $script:planning

    $result.Ok | Should -BeFalse
    $result.Failures | Should -Contain 'CitedGeneratedArtifacts'
    $result.CitedPaths.Count | Should -Be 1
    $result.CitedPaths[0].LineNumber | Should -Be 1
    $result.CitedPaths[0].ResolvedPath |
      Should -Be ([IO.Path]::GetFullPath((Join-Path $script:planning '_generated/Sprint0016/Task16.1/Evidence.md')))
  }

  It 'fails when InformationForTheFuture cites an existing _generated directory with backslashes and a trailing period' {
    New-FixtureFile (Join-Path $script:ace '_generated/Sprint0016/Task16.2/run.json')
    New-FixtureFile (Join-Path $script:planning 'InformationForTheFuture/Sprint0016/Note.md') `
      'Results are in _generated\Sprint0016\Task16.2\.'

    $result = Get-SprintGeneratedArtifactState -WorktreePaths $script:worktrees -PlanningRoot $script:planning

    $result.Ok | Should -BeFalse
    $result.CitedPaths.ResolvedPath |
      Should -Contain ([IO.Path]::GetFullPath((Join-Path $script:ace '_generated/Sprint0016/Task16.2')))
  }

  It 'resolves a JSON-escaped citation in the HTML board' {
    New-FixtureFile (Join-Path $script:planning '_generated/Sprint0016/Task16.3/run.json')
    New-FixtureFile (Join-Path $script:planning 'Tasks.Sprint0016.html') `
      '{"purpose":"Evidence: _generated\\Sprint0016\\Task16.3\\run.json"}'

    $result = Get-SprintGeneratedArtifactState -WorktreePaths $script:worktrees -PlanningRoot $script:planning

    $result.CitedPaths.Count | Should -Be 1
    $result.CitedPaths[0].ResolvedPath |
      Should -Be ([IO.Path]::GetFullPath((Join-Path $script:planning '_generated/Sprint0016/Task16.3/run.json')))
  }

  It 'passes once the cited evidence is relocated, even though the citation text remains' {
    New-FixtureFile (Join-Path $script:planning 'Tasks.Sprint0016.md') `
      '- [x] Task 16.1 Evidence: _generated/Sprint0016/Task16.1/Evidence.md (moved to InformationForTheFuture)'

    $result = Get-SprintGeneratedArtifactState -WorktreePaths $script:worktrees -PlanningRoot $script:planning

    $result.Ok | Should -BeTrue
  }

  It 'resolves a citation that names a worktree folder only against that worktree' {
    New-FixtureFile (Join-Path $script:planning '_generated/Sprint0016/shared.md')
    New-FixtureFile (Join-Path $script:planning 'Tasks.Sprint0016.md') `
      'See C:/Repos/Ace-wt-47-Sprint-0016-work-items/_generated/Sprint0016/shared.md'

    $result = Get-SprintGeneratedArtifactState -WorktreePaths $script:worktrees -PlanningRoot $script:planning

    $result.Ok | Should -BeTrue
  }

  It 'does not resolve wildcard citations' {
    New-FixtureFile (Join-Path $script:planning '_generated/Sprint0016/Task16.1/Evidence.md')
    New-FixtureFile (Join-Path $script:planning 'Tasks.Sprint0016.md') 'Never remove _generated/Sprint0016/Task16.?'

    $result = Get-SprintGeneratedArtifactState -WorktreePaths $script:worktrees -PlanningRoot $script:planning

    $result.CitedPaths.Count | Should -Be 0
  }

  It 'ignores citations in planning files outside the boards and InformationForTheFuture' {
    New-FixtureFile (Join-Path $script:planning '_generated/Sprint0016/Task16.1/Evidence.md')
    New-FixtureFile (Join-Path $script:planning 'Research/Note.md') '_generated/Sprint0016/Task16.1/Evidence.md'

    $result = Get-SprintGeneratedArtifactState -WorktreePaths $script:worktrees -PlanningRoot $script:planning

    $result.Ok | Should -BeTrue
  }

  It 'fails closed when a worktree is not a git repository' {
    $plain = Join-Path $script:root 'NotARepo-wt-1-Sprint-0016-work-items'
    New-Item -ItemType Directory -Path $plain -Force | Out-Null

    $result = Get-SprintGeneratedArtifactState -WorktreePaths @($script:planning, $plain) -PlanningRoot $script:planning

    $result.Ok | Should -BeFalse
    $result.Failures | Should -Contain "GitListFailed:$([IO.Path]::GetFullPath($plain))"
  }

  It 'fails closed when the planning root is missing' {
    $result = Get-SprintGeneratedArtifactState -WorktreePaths @($script:ace) -PlanningRoot (Join-Path $script:root 'missing')

    $result.Ok | Should -BeFalse
    $result.Failures | Should -Contain 'PlanningRootMissing'
  }

  It 'accepts only an exact preserved file while retaining raw citations and unrelated failures' {
    $original = Join-Path $script:planning '_generated/Sprint0016/evidence.txt'
    New-FixtureFile $original 'proof'
    New-FixtureFile (Join-Path $script:planning 'Tasks.Sprint0016.md') '_generated/Sprint0016/evidence.txt'
    $raw = Get-SprintGeneratedArtifactState -WorktreePaths $script:worktrees -PlanningRoot $script:planning
    $proof = Join-Path $script:root 'proof'
    New-Item -ItemType Directory -Path $proof | Out-Null
    $raw | ConvertTo-Json -Depth 10 | Set-Content (Join-Path $proof 'raw.json')
    Copy-Item $original (Join-Path $proof 'preserved.txt')
    $manifest = @{ schemaVersion = '1.0.0'; files = @(@{ worktree = (Split-Path $script:planning -Leaf); relativePath = 'Sprint0016/evidence.txt'; preservedPath = 'preserved.txt'; sha256 = (Get-FileHash $original).Hash; bytes = (Get-Item $original).Length }) }
    $manifest | ConvertTo-Json -Depth 10 | Set-Content (Join-Path $proof 'manifest.json')
    $disposition = @{ schemaVersion = '1.0.0'; SprintNumber = '0016'; GateName = 'CitedGeneratedArtifacts'; RawFailure = @{ path = 'raw.json'; sha256 = (Get-FileHash (Join-Path $proof 'raw.json')).Hash }; ExternalManifest = @{ path = 'manifest.json'; sha256 = (Get-FileHash (Join-Path $proof 'manifest.json')).Hash }; AuthorityReference = 'fixture'; ExpiresAfterSprint = '0016' }
    $record = Join-Path $proof 'disposition.json'
    $disposition | ConvertTo-Json -Depth 10 | Set-Content $record
    $result = Get-SprintGeneratedArtifactState -WorktreePaths $script:worktrees -PlanningRoot $script:planning -GeneratedArtifactDisposition $record
    $result.Ok | Should -BeTrue
    $result.CitedPaths.Count | Should -Be 1
    $result.DispositionedPaths.Count | Should -Be 1
    $result.OriginalFailures | Should -Contain 'CitedGeneratedArtifacts'
    $ephemeralCopy = Join-Path $script:planning '_generated/Sprint0016/copy.txt'
    Copy-Item $original $ephemeralCopy
    Copy-Item (Join-Path $proof 'raw.json') (Join-Path $script:planning 'raw-proof.json')
    $manifest.files[0].preservedPath = '_generated/Sprint0016/copy.txt'
    $manifest | ConvertTo-Json -Depth 10 | Set-Content (Join-Path $script:planning 'manifest-proof.json')
    $ephemeralDisposition = @{ schemaVersion = '1.0.0'; SprintNumber = '0016'; GateName = 'CitedGeneratedArtifacts'; RawFailure = @{ path = 'raw-proof.json'; sha256 = (Get-FileHash (Join-Path $script:planning 'raw-proof.json')).Hash }; ExternalManifest = @{ path = 'manifest-proof.json'; sha256 = (Get-FileHash (Join-Path $script:planning 'manifest-proof.json')).Hash }; AuthorityReference = 'fixture'; ExpiresAfterSprint = '0016' }
    $ephemeralRecord = Join-Path $script:planning 'disposition-proof.json'
    $ephemeralDisposition | ConvertTo-Json -Depth 10 | Set-Content $ephemeralRecord
    $ephemeral = Get-SprintGeneratedArtifactState -WorktreePaths $script:worktrees -PlanningRoot $script:planning -GeneratedArtifactDisposition $ephemeralRecord
    $ephemeral.Ok | Should -BeFalse
    $ephemeral.Failures | Should -Contain 'InvalidGeneratedArtifactDisposition'
    $ephemeral.DispositionError | Should -Be 'NonDurableProofPath'
    $ephemeral.CitedPaths.Count | Should -Be 1
    $ephemeral.DispositionedPaths.Count | Should -Be 0
    New-FixtureFile (Join-Path $script:ace '_generated/Sprint0016/tracked.txt')
    & git -C $script:ace add -f '_generated/Sprint0016/tracked.txt' 2>&1 | Out-Null
    $unrelated = Get-SprintGeneratedArtifactState -WorktreePaths $script:worktrees -PlanningRoot $script:planning -GeneratedArtifactDisposition $record
    $unrelated.Ok | Should -BeFalse
    $unrelated.Failures | Should -Contain 'TrackedGeneratedArtifacts'
    $unrelated.DispositionedPaths.Count | Should -Be 1
    New-FixtureFile (Join-Path $proof 'preserved.txt') 'tampered'
    $bad = Get-SprintGeneratedArtifactState -WorktreePaths $script:worktrees -PlanningRoot $script:planning -GeneratedArtifactDisposition $record
    $bad.Ok | Should -BeFalse
    $bad.Failures | Should -Contain 'CitedGeneratedArtifacts'
    $bad.Failures | Should -Contain 'InvalidGeneratedArtifactDisposition'
    $bad.DispositionedPaths.Count | Should -Be 0
    $legacy = Get-SprintGeneratedArtifactState -WorktreePaths $script:worktrees -PlanningRoot $script:planning
    $legacy.Ok | Should -BeFalse
    $legacy.Failures | Should -Contain 'CitedGeneratedArtifacts'
    $legacy.CitedPaths.Count | Should -Be 1
  }

  It 'rejects nonconforming v1 <Case> while retaining the citation failure' -ForEach @(
    @{ Case = 'numeric sprint and expiry'; RecordSprint = 1234; RecordExpiry = 1234; RawOutcome = $false; ExpectedError = 'InvalidDisposition' }
    @{ Case = 'numeric expiry'; RecordSprint = '0016'; RecordExpiry = 16; RawOutcome = $false; ExpectedError = 'InvalidDisposition' }
    @{ Case = 'non-ASCII sprint and expiry'; RecordSprint = '٠٠١٦'; RecordExpiry = '٠٠١٦'; RawOutcome = $false; ExpectedError = 'InvalidDisposition' }
    @{ Case = 'trailing line feed'; RecordSprint = ('0016' + [char]10); RecordExpiry = ('0016' + [char]10); RawOutcome = $false; ExpectedError = 'InvalidDisposition' }
    @{ Case = 'string false raw outcome'; RecordSprint = '0016'; RecordExpiry = '0016'; RawOutcome = 'false'; ExpectedError = 'InvalidRawFailure' }
  ) {
    $original = Join-Path $script:planning '_generated/Sprint0016/evidence.txt'
    New-FixtureFile $original 'proof'
    New-FixtureFile (Join-Path $script:planning 'Tasks.Sprint0016.md') '_generated/Sprint0016/evidence.txt'
    $raw = Get-SprintGeneratedArtifactState -WorktreePaths $script:worktrees -PlanningRoot $script:planning
    $raw.Ok = $RawOutcome
    $proof = Join-Path $script:root 'proof'
    $rawPath = Join-Path $proof 'raw.json'
    New-FixtureFile $rawPath ($raw | ConvertTo-Json -Depth 10)
    Copy-Item -LiteralPath $original -Destination (Join-Path $proof 'preserved.txt')
    $manifest = @{
      schemaVersion = '1.0.0'
      files = @(@{
        worktree = Split-Path $script:planning -Leaf
        relativePath = 'Sprint0016/evidence.txt'
        preservedPath = 'preserved.txt'
        sha256 = (Get-FileHash -LiteralPath $original).Hash
        bytes = (Get-Item -LiteralPath $original).Length
      })
    }
    $manifestPath = Join-Path $proof 'manifest.json'
    New-FixtureFile $manifestPath ($manifest | ConvertTo-Json -Depth 10)
    $disposition = @{
      schemaVersion = '1.0.0'
      SprintNumber = $RecordSprint
      GateName = 'CitedGeneratedArtifacts'
      RawFailure = @{ path = 'raw.json'; sha256 = (Get-FileHash -LiteralPath $rawPath).Hash }
      ExternalManifest = @{ path = 'manifest.json'; sha256 = (Get-FileHash -LiteralPath $manifestPath).Hash }
      AuthorityReference = 'fixture'
      ExpiresAfterSprint = $RecordExpiry
    }
    $record = Join-Path $proof 'disposition.json'
    New-FixtureFile $record ($disposition | ConvertTo-Json -Depth 10)

    $result = Get-SprintGeneratedArtifactState -WorktreePaths $script:worktrees -PlanningRoot $script:planning -GeneratedArtifactDisposition $record

    $result.Ok | Should -BeFalse
    $result.Failures | Should -Contain 'CitedGeneratedArtifacts'
    $result.Failures | Should -Contain 'InvalidGeneratedArtifactDisposition'
    $result.DispositionError | Should -BeExactly $ExpectedError
    $result.CitedPaths.Count | Should -Be 1
    $result.DispositionedPaths.Count | Should -Be 0
  }

  Context 'checked copy of the _generated folders (CL-D23-39)' -Tag 'Unit' {
    BeforeEach {
      $script:archive = Join-Path $script:root 'Archive'
      $script:fileA = Join-Path $script:ace '_generated/Sprint0016/Task16.1/a.log'
      $script:fileB = Join-Path $script:ace '_generated/Sprint0016/Task16.1/deep/b.log'
      New-FixtureFile $script:fileA 'alpha'
      New-FixtureFile $script:fileB 'bravo'
      New-FixtureFile (Join-Path $script:planning 'Tasks.Sprint0016.md') `
        '- [x] one `Ace-wt-47-Sprint-0016-work-items/_generated/Sprint0016/Task16.1` two `_generated/Sprint0016/Task16.1/a.log`'
      function New-FixtureArchive {
        $source = Join-Path $script:ace '_generated'
        $copy = Join-Path $script:archive 'Generated/Ace'
        New-Item -ItemType Directory -Path $copy -Force | Out-Null
        Copy-Item -Path (Join-Path $source '*') -Destination $copy -Recurse -Force
        Get-ChildItem -LiteralPath $copy -Recurse -File | ForEach-Object {
          [pscustomobject]@{ Repository = 'Ace'; RelativePath = [IO.Path]::GetRelativePath($copy, $_.FullName).Replace('\', '/')
            Bytes = $_.Length; SHA256 = (Get-FileHash -LiteralPath $_.FullName).Hash
            SourceLastWriteUtc = [IO.File]::GetLastWriteTimeUtc((Join-Path $source ([IO.Path]::GetRelativePath($copy, $_.FullName)))).ToString('o') }
        } | Export-Csv -LiteralPath (Join-Path $script:archive 'manifest.csv') -NoTypeInformation
      }
      function Get-FixtureState {
        Get-SprintGeneratedArtifactState -WorktreePaths $script:worktrees -PlanningRoot $script:planning -GeneratedArtifactArchive $script:archive
      }
    }

    It 'accepts a cited folder and a cited file that the copy holds unchanged' {
      New-FixtureArchive
      $result = Get-FixtureState

      $result.Ok | Should -BeTrue
      $result.CitedPaths.Count | Should -Be 2
      $result.ArchivedPaths.Count | Should -Be 2
      $result.OriginalFailures | Should -Contain 'CitedGeneratedArtifacts'
    }

    It 'stays cited when <Case>' -ForEach @(
      @{ Case = 'a file was added after the copy'; Reason = 'NotInArchive'; Accepted = 1 }
      @{ Case = 'a source file changed after the copy'; Reason = 'ChangedSinceCopy'; Accepted = 1 }
      @{ Case = 'a copied file was altered'; Reason = 'CopyMissingOrDifferent'; Accepted = 1 }
      @{ Case = 'a copied file is gone'; Reason = 'CopyMissingOrDifferent'; Accepted = 1 }
    ) {
      New-FixtureArchive
      $copyB = Join-Path $script:archive 'Generated/Ace/Sprint0016/Task16.1/deep/b.log'
      switch ($Case) {
        'a file was added after the copy' { New-FixtureFile (Join-Path $script:ace '_generated/Sprint0016/Task16.1/c.log') }
        'a source file changed after the copy' { Set-Content -LiteralPath $script:fileB -Value 'BRAVO' }
        'a copied file was altered' { Set-Content -LiteralPath $copyB -Value 'BRAVO' }
        'a copied file is gone' { Remove-Item -LiteralPath $copyB }
      }
      $result = Get-FixtureState

      $result.Ok | Should -BeFalse
      $result.Failures | Should -Contain 'CitedGeneratedArtifacts'
      $result.ArchivedPaths.Count | Should -Be $Accepted
      $result.ArchiveShortfall.Count | Should -Be 1
      $result.ArchiveShortfall[0].Reason | Should -Be $Reason
    }

    It 'blocks on an uncited file when <Case>' -ForEach @(
      @{ Case = 'it is new'; Reason = 'NotInArchive' }
      @{ Case = 'it changed after the copy'; Reason = 'ChangedSinceCopy' }
      @{ Case = 'its copy is gone'; Reason = 'CopyMissingOrDifferent' }
    ) {
      $uncited = Join-Path $script:ace '_generated/Sprint0016/other/uncited.log'
      if ($Case -ne 'it is new') { New-FixtureFile $uncited 'first' }
      New-FixtureArchive
      switch ($Case) {
        'it is new' { New-FixtureFile $uncited 'late' }
        'it changed after the copy' { Set-Content -LiteralPath $uncited -Value 'second, longer' }
        'its copy is gone' { Remove-Item -LiteralPath (Join-Path $script:archive 'Generated/Ace/Sprint0016/other/uncited.log') }
      }
      $result = Get-FixtureState

      $result.Ok | Should -BeFalse
      $result.Failures | Should -Be @('UnarchivedGeneratedArtifacts')
      $result.ArchivedPaths.Count | Should -Be 2
      $result.UnarchivedPaths.Count | Should -Be 1
      $result.UnarchivedPaths[0].Reason | Should -Be $Reason
    }

    It 'checks every file when no board cites anything' {
      New-FixtureArchive
      Remove-Item -LiteralPath (Join-Path $script:planning 'Tasks.Sprint0016.md')
      New-FixtureFile (Join-Path $script:ace '_generated/late.log')
      $result = Get-FixtureState

      $result.Ok | Should -BeFalse
      $result.CitedPaths.Count | Should -Be 0
      $result.Failures | Should -Be @('UnarchivedGeneratedArtifacts')
    }

    It 'does not accept a copy folder that links back to the source' {
      New-FixtureArchive
      $copy = Join-Path $script:archive 'Generated/Ace'
      Remove-Item -LiteralPath $copy -Recurse -Force
      New-Item -ItemType Junction -Path $copy -Target (Join-Path $script:ace '_generated') | Out-Null
      $result = Get-FixtureState

      $result.Ok | Should -BeFalse
      $result.ArchivedPaths.Count | Should -Be 0
      $result.Failures | Should -Contain 'CitedGeneratedArtifacts'
      $result.UnarchivedPaths.Reason | Select-Object -Unique | Should -Be 'CopyThroughLink'
    }

    It 'fails closed when the archive path goes through a link' {
      New-FixtureArchive
      $real = $script:archive
      $script:archive = Join-Path $script:root 'ArchiveLink'
      New-Item -ItemType Junction -Path $script:archive -Target $real | Out-Null
      $result = Get-FixtureState

      $result.Ok | Should -BeFalse
      $result.ArchiveError | Should -BeExactly 'LinkedArchive'
    }

    It 'does not require the content behind a link inside a cited folder' {
      New-FixtureFile (Join-Path $script:root 'elsewhere/kept.txt')
      New-FixtureArchive
      New-Item -ItemType Junction -Path (Join-Path $script:ace '_generated/Sprint0016/Task16.1/jump') -Target (Join-Path $script:root 'elsewhere') | Out-Null

      (Get-FixtureState).Ok | Should -BeTrue
    }

    It 'stays cited when the citation reaches its file through a link' {
      New-FixtureArchive
      New-FixtureFile (Join-Path $script:root 'elsewhere/kept.txt')
      New-Item -ItemType Junction -Path (Join-Path $script:ace '_generated/jump') -Target (Join-Path $script:root 'elsewhere') | Out-Null
      New-FixtureFile (Join-Path $script:planning 'Tasks.Sprint0016.md') '- [x] `_generated/jump/kept.txt`'
      $result = Get-FixtureState

      $result.Ok | Should -BeFalse
      $result.ArchiveShortfall[0].Reason | Should -Be 'ReachedThroughLink'
    }

    It 'fails closed when <Case>' -ForEach @(
      @{ Case = 'the manifest is missing'; ExpectedError = 'ArchiveManifestMissing' }
      @{ Case = 'the manifest is malformed'; ExpectedError = 'InvalidArchiveManifest' }
      @{ Case = 'the archive is inside _generated'; ExpectedError = 'NonDurableArchive' }
    ) {
      New-FixtureArchive
      switch ($Case) {
        'the manifest is missing' { Remove-Item -LiteralPath (Join-Path $script:archive 'manifest.csv') }
        'the manifest is malformed' { Set-Content -LiteralPath (Join-Path $script:archive 'manifest.csv') -Value 'x,y', '1,2' }
        'the archive is inside _generated' { $script:archive = Join-Path $script:ace '_generated/Archive' }
      }
      $result = Get-FixtureState

      $result.Ok | Should -BeFalse
      $result.Failures | Should -Contain 'CitedGeneratedArtifacts'
      $result.Failures | Should -Contain 'InvalidGeneratedArtifactArchive'
      $result.ArchiveError | Should -BeExactly $ExpectedError
    }
  }
}
