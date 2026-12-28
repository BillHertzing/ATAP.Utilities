# AI assisted using Powershell.instructions.md as guidelines
# Pester 6.2+ tests for Save-SprintWorkSession — V4-H05 hardening
# Verifies that direct import without full dependency stack (no global:settings,
# no Get-PVal) does NOT emit noisy non-terminating errors when defaults are usable.

BeforeAll {
  $functionName = 'Save-SprintWorkSession'

  # Always dot-source from the source tree to ensure we test the actual file.
  $functionPath = Join-Path $PSScriptRoot '..\..\public\Save-SprintWorkSession.ps1'
  if (-not (Test-Path $functionPath)) {
    throw "Function file not found: $functionPath"
  }

  # PSFramework must be importable so Write-PSFMessage no-ops cleanly in a
  # sparse environment; if it isn't available the test still runs without it.
  if (-not (Get-Module -Name PSFramework -ErrorAction SilentlyContinue)) {
    Import-Module PSFramework -ErrorAction SilentlyContinue
  }

  # -CommandType Application returns EVERY git.exe on PATH (this machine has three:
  # bin\, cmd\ and mingw64in\). Taking .Source off the array yields a space-joined
  # string that is not an executable, so pin the first match.
  $script:realGitPath = @(Get-Command git.exe -CommandType Application -ErrorAction Stop)[0].Source
  function global:git {
    param([Parameter(ValueFromRemainingArguments = $true)]$Arguments)
    & $script:realGitPath @Arguments
  }

  # Build an isolated temp tree that mimics a real sprint layout:
  #   <gitRoot>/
  #     ATAP.Utilities-wt-100-sprint-0007-work-items/   <- git repo
  #     _Planning-wt-14-sprint-0007-work-items/          <- planning root
  $script:gitRoot = Join-Path ([System.IO.Path]::GetTempPath()) ('ssws-test-' + [guid]::NewGuid().ToString('N'))
  New-Item -ItemType Directory -Path $script:gitRoot -Force | Out-Null

  $script:sprintNumber = '0007'
  $script:atapWt = Join-Path $script:gitRoot "ATAP.Utilities-wt-100-sprint-$($script:sprintNumber)-work-items"
  $script:planningWt = Join-Path $script:gitRoot "_Planning-wt-14-sprint-$($script:sprintNumber)-work-items"
  New-Item -ItemType Directory -Path $script:atapWt, $script:planningWt -Force | Out-Null

  # Initialise a git repo in the ATAP worktree so branch detection works.
  $branchName = "100-sprint-$($script:sprintNumber)-work-items"
  & git -C $script:atapWt init --quiet --initial-branch=$branchName 2>$null
  & git -C $script:atapWt config user.email 'test@example.com'
  & git -C $script:atapWt config user.name 'Pester Tester'
  Set-Content -LiteralPath (Join-Path $script:atapWt 'README.md') -Value 'seed' -Encoding UTF8
  & git -C $script:atapWt add . 2>$null | Out-Null
  & git -C $script:atapWt commit --quiet -m 'seed' 2>$null | Out-Null

  # Create a fake Claude projects dir with a JSONL session file for the slug
  # that corresponds to $script:atapWt.
  $slug = ($script:atapWt.Substring(0, 1).ToLower() + $script:atapWt.Substring(1)) `
    -replace ':', '-' -replace '\\', '-' -replace '_', '-' -replace '\.', '-' -replace '^-', ''
  $script:claudeProjectsRoot = Join-Path $script:gitRoot '.claude-projects'
  $script:sessionDir = Join-Path $script:claudeProjectsRoot $slug
  New-Item -ItemType Directory -Path $script:sessionDir -Force | Out-Null
  $script:jsonlPath = Join-Path $script:sessionDir 'fake-session.jsonl'
  Set-Content -LiteralPath $script:jsonlPath -Value '{"role":"user","content":"test"}' -Encoding UTF8
  $memoryDir = Join-Path $script:sessionDir 'memory'
  New-Item -ItemType Directory -Path $memoryDir -Force | Out-Null
  Set-Content -LiteralPath (Join-Path $memoryDir 'memory-note.md') -Value '# memory' -Encoding UTF8

  # Task 13.76.d: the archive contents are now asserted after `7z a`, so this stand-in must
  # model BOTH the add and the bare list. It records what each archive "contains" so `l -ba`
  # can echo a listing in 7-Zip's real bare format (date, time, attrs, size, packed, name).
  # $global:MockSevenZipContents lets a test force an empty or wrong-payload archive.
  $global:MockSevenZipContents = @{}

  function global:7z {
    param(
      [Parameter(ValueFromRemainingArguments = $true)]
      [string[]]$Args
    )

    $action = $Args[0]
    $rest = @($Args | Select-Object -Skip 1 | Where-Object { $_ -notlike '-*' })

    switch ($action) {
      'a' {
        $archivePath = $rest[0]
        $sourcePath = $rest[1]
        New-Item -ItemType Directory -Path (Split-Path -Path $archivePath -Parent) -Force | Out-Null
        Set-Content -LiteralPath $archivePath -Value "mock archive for $sourcePath" -Encoding UTF8
        if (-not $global:MockSevenZipContents.ContainsKey($archivePath)) {
          $sourceRoot = Split-Path -Path $sourcePath -Parent
          $global:MockSevenZipContents[$archivePath] = @(
            Get-ChildItem -LiteralPath $sourceRoot -File -Recurse -Force |
              ForEach-Object { [IO.Path]::GetRelativePath($sourceRoot, $_.FullName) }
          )
        }
      }
      't' {
        # The add action creates a readable stand-in. Integrity failures are
        # exercised through the archive-list completeness assertions below.
      }
      'l' {
        $archivePath = $rest[0]
        # A test may force the listing for every archive (Task 13.76.d assertion cases);
        # otherwise echo whatever `a` recorded for this archive.
        $names = if ($null -ne $global:MockSevenZipForcedEntries) {
          @($global:MockSevenZipForcedEntries)
        }
        elseif ($global:MockSevenZipContents.ContainsKey($archivePath)) {
          @($global:MockSevenZipContents[$archivePath])
        }
        else { @() }
        foreach ($name in $names) {
          if (-not [string]::IsNullOrWhiteSpace($name)) {
            '2026-07-25 10:08:16 ....A            9           13  ' + $name
          }
        }
        if ($null -ne $global:MockSevenZipForcedEntries) {
          Remove-Variable -Name MockSevenZipForcedEntries -Scope Global -ErrorAction SilentlyContinue
        }
      }
      default { throw "Unexpected 7z action: $action" }
    }
  }

  # SC-0327: the ClaudeCode transcript is now selected by session id, preferring
  # $env:CLAUDE_CODE_SESSION_ID. Pester runs INSIDE a real agent session, so that
  # variable leaks in and points at a transcript no fixture here creates. Clear it
  # for the suite so the legacy-fallback contexts below exercise the fallback, and
  # let the SC-0327 context set it deliberately.
  $script:savedClaudeSessionId = $env:CLAUDE_CODE_SESSION_ID
  $env:CLAUDE_CODE_SESSION_ID = $null

  # Re-dot-source after the temp tree is ready.
  . $functionPath
}

AfterAll {
  if (Test-Path -LiteralPath 'Function:\git') {
    Remove-Item -LiteralPath 'Function:\git' -ErrorAction SilentlyContinue
  }
  if (Test-Path -LiteralPath 'Function:\7z') {
    Remove-Item -LiteralPath 'Function:\7z' -ErrorAction SilentlyContinue
  }
  Remove-Variable -Name MockSevenZipContents -Scope Global -ErrorAction SilentlyContinue
  $env:CLAUDE_CODE_SESSION_ID = $script:savedClaudeSessionId
  if (Test-Path $script:gitRoot) {
    Remove-Item -Recurse -Force $script:gitRoot -ErrorAction SilentlyContinue
  }
}

Describe 'Save-SprintWorkSession' {

  It 'function is loaded after dot-sourcing' {
    Get-Command -Name 'Save-SprintWorkSession' -CommandType Function |
      Should -Not -BeNullOrEmpty
  }

  Context 'sparse environment — no global:settings, default parameter values' {

    It 'does NOT emit non-terminating errors when called with explicit parameters' {
      # Save-SprintWorkSession computes the session slug from (Get-Location).Path so we must
      # cd into the fake atap worktree to match the JSONL we seeded there.
      $savedLocation = Get-Location
      Set-Location $script:atapWt
      try {
        $savedSettings = $global:settings
        try {
          $global:settings = $null

          $errorMessages = @()
          Save-SprintWorkSession `
            -SprintN $script:sprintNumber `
            -PlanningRoot $script:planningWt `
            -ClaudeProjectsRoot $script:claudeProjectsRoot `
            -GitHubRoot $script:gitRoot `
            -WhatIf `
            -ErrorVariable ev `
            -ErrorAction SilentlyContinue

          $ev | ForEach-Object { $errorMessages += $_.Exception.Message }
          $errorMessages | Should -BeNullOrEmpty -Because 'defaults are usable; no errors expected'
        } finally {
          $global:settings = $savedSettings
        }
      } finally {
        Set-Location $savedLocation
      }
    }

    It 'does NOT emit non-terminating errors when Get-PVal helper is unavailable' {
      # Simulate a sparse import: remove Get-PVal from session scope and verify
      # the function still runs cleanly using its parameter-declaration defaults.
      $savedLocation = Get-Location
      Set-Location $script:atapWt
      try {
        $savedSettings = $global:settings
        $getPValFunction = Get-Command -Name 'Get-PVal' -CommandType Function -ErrorAction SilentlyContinue
        $getPValTargetFunction = Get-Command -Name 'Get-ParameterValueFromNeoConfigurationRoot' -CommandType Function -ErrorAction SilentlyContinue
        try {
          $global:settings = $null

          if ($null -ne $getPValFunction) {
            Remove-Item -LiteralPath 'Function:\Get-PVal' -ErrorAction SilentlyContinue
          }
          if ($null -ne $getPValTargetFunction) {
            Remove-Item -LiteralPath 'Function:\Get-ParameterValueFromNeoConfigurationRoot' -ErrorAction SilentlyContinue
          }

          $errorMessages = @()
          Save-SprintWorkSession `
            -SprintN $script:sprintNumber `
            -PlanningRoot $script:planningWt `
            -ClaudeProjectsRoot $script:claudeProjectsRoot `
            -GitHubRoot $script:gitRoot `
            -WhatIf `
            -ErrorVariable ev `
            -ErrorAction SilentlyContinue

          $ev | ForEach-Object { $errorMessages += $_.Exception.Message }
          $errorMessages | Should -BeNullOrEmpty -Because 'parameter defaults are usable; Get-PVal absence must not cause errors'
        } finally {
          $global:settings = $savedSettings
          if ($null -ne $getPValFunction) {
            Set-Item -LiteralPath 'Function:\global:Get-PVal' -Value $getPValFunction.ScriptBlock -Force
          }
          if ($null -ne $getPValTargetFunction) {
            Set-Item -LiteralPath 'Function:\global:Get-ParameterValueFromNeoConfigurationRoot' -Value $getPValTargetFunction.ScriptBlock -Force
          }
        }
      } finally {
        Set-Location $savedLocation
      }
    }
  }

  Context 'Bug 2 — slug fallback: stable-repo slug when sprint-worktree slug has no JSONL' {

    It 'falls back to stable slug when sprint-worktree slug directory has no JSONL' {
      # Build a custom ClaudeProjectsRoot that has a JSONL ONLY at the stable slug.
      # The sprint worktree slug directory is absent so the function must fall back.
      $customClaudeRoot = Join-Path ([System.IO.Path]::GetTempPath()) ('ssws-slug-' + [guid]::NewGuid().ToString('N'))
      $customPlanRoot   = Join-Path ([System.IO.Path]::GetTempPath()) ('ssws-plan-' + [guid]::NewGuid().ToString('N'))

      # Compute the stable slug by stripping -wt-.+$ from the actual sprint worktree path.
      # Use the real temp sprint worktree created in BeforeAll (it exists and carries a
      # '-wt-' segment) so Set-Location succeeds regardless of which sprint we are in.
      $actualWt   = $script:atapWt
      $stableCwd  = $actualWt -replace '-wt-.+$', ''  # <gitRoot>\ATAP.Utilities
      $stableSlug = ($stableCwd.Substring(0, 1).ToLower() + $stableCwd.Substring(1)) `
          -replace ':', '-' -replace '\\', '-' -replace '_', '-' -replace '\.', '-' -replace '^-', ''

      $stableSessionDir = Join-Path $customClaudeRoot $stableSlug
      New-Item -ItemType Directory -Path $stableSessionDir, $customPlanRoot -Force | Out-Null
      Set-Content -LiteralPath (Join-Path $stableSessionDir 'stable.jsonl') `
          -Value '{"role":"user","content":"stable"}' -Encoding UTF8

      $savedLocation = Get-Location
      Set-Location $actualWt
      try {
        $savedSettings = $global:settings
        try {
          $global:settings = $null

          $errorMessages = @()
          Save-SprintWorkSession `
            -SprintN '0008' `
            -PlanningRoot $customPlanRoot `
            -ClaudeProjectsRoot $customClaudeRoot `
            -GitHubRoot (Split-Path -Parent $script:atapWt) `
            -WhatIf `
            -ErrorVariable ev `
            -ErrorAction SilentlyContinue

          $ev | ForEach-Object { $errorMessages += $_.Exception.Message }
          $errorMessages | Should -BeNullOrEmpty -Because 'stable slug fallback should find the JSONL silently'
        } finally {
          $global:settings = $savedSettings
        }
      } finally {
        Set-Location $savedLocation
        Remove-Item -Recurse -Force $customClaudeRoot, $customPlanRoot -ErrorAction SilentlyContinue
      }
    }
  }

  Context 'SC-0327 — the invoking session is the one that gets checkpointed' {

    # The defect: transcript selection was newest-by-mtime inside the project store
    # derived from the CWD. Twice observed archiving an unrelated session's transcript
    # and reporting success. Two properties make that heuristic wrong here rather than
    # merely imprecise: several agents write to one store concurrently, and a session
    # rooted in one worktree routinely commits and checkpoints in another, so the
    # invoking session's transcript is frequently not in the searched store at all.
    #
    # These cases pin the selection contract and the close variants that would
    # reintroduce the bug.

    BeforeAll {
      # Builds a Claude projects root in which any newest-by-mtime rule picks the WRONG
      # file: the invoking transcript is the OLDEST, and two newer decoys sit beside it.
      # -CrossStore instead places the invoking transcript under an unrelated third store.
      function script:New-SessionSelectionFixture {
        param(
          [Parameter(Mandatory)][string]$InvokingSessionId,
          [switch]$CrossStore,
          [switch]$OmitInvokingTranscript,
          [switch]$SingleTranscriptOnly
        )

        $claudeRoot = Join-Path ([System.IO.Path]::GetTempPath()) ('ssws-0327-' + [guid]::NewGuid().ToString('N'))
        $planRoot = Join-Path ([System.IO.Path]::GetTempPath()) ('ssws-plan-' + [guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Path $claudeRoot, $planRoot -Force | Out-Null

        $makeSlug = {
          param([string]$p)
          ($p.Substring(0, 1).ToLower() + $p.Substring(1)) `
            -replace ':', '-' -replace '\\', '-' -replace '_', '-' -replace '\.', '-' -replace '^-', ''
        }
        $sprintSlug = & $makeSlug $script:atapWt
        $sprintSessionDir = Join-Path $claudeRoot $sprintSlug
        New-Item -ItemType Directory -Path $sprintSessionDir -Force | Out-Null

        $memoryDir = Join-Path $sprintSessionDir 'memory'
        New-Item -ItemType Directory -Path $memoryDir -Force | Out-Null
        Set-Content -LiteralPath (Join-Path $memoryDir 'note.md') -Value '# memory' -Encoding UTF8

        $invokingPath = $null
        $base = Get-Date '2026-08-14T04:57:00'

        if (-not $OmitInvokingTranscript) {
          $target = if ($CrossStore) {
            $otherStore = Join-Path $claudeRoot 'c--Dropbox-whertzing-GitHub-SomeOtherRepo-wt-99'
            New-Item -ItemType Directory -Path $otherStore -Force | Out-Null
            $otherStore
          } else {
            $sprintSessionDir
          }
          $invokingPath = Join-Path $target "$InvokingSessionId.jsonl"
          Set-Content -LiteralPath $invokingPath -Value '{"role":"user","content":"invoking"}' -Encoding UTF8
          (Get-Item -LiteralPath $invokingPath).LastWriteTime = $base
        }

        # Decoys in the CWD store, always NEWER than the invoking transcript.
        $decoyNames = if ($SingleTranscriptOnly) {
          @()
        } else {
          @('b82d1a05-3f14-4556-98d8-cc90d8dbb085', 'a13db555-8579-422e-a9c4-271499251b3c')
        }
        if ($SingleTranscriptOnly -and ($OmitInvokingTranscript -or $CrossStore)) {
          # The single-transcript cases still need SOMETHING for the fallback to find.
          $decoyNames = @('b82d1a05-3f14-4556-98d8-cc90d8dbb085')
        }
        foreach ($decoy in $decoyNames) {
          $decoyPath = Join-Path $sprintSessionDir "$decoy.jsonl"
          Set-Content -LiteralPath $decoyPath -Value '{"role":"user","content":"decoy"}' -Encoding UTF8
          (Get-Item -LiteralPath $decoyPath).LastWriteTime = $base.AddHours(16)
        }

        return [pscustomobject]@{
          ClaudeRoot   = $claudeRoot
          PlanRoot     = $planRoot
          SprintStore  = $sprintSessionDir
          InvokingPath = $invokingPath
        }
      }

      function script:Invoke-SessionSelectionCheckpoint {
        param(
          [Parameter(Mandatory)]$Fixture,
          [string]$SessionId,
          [string]$EnvSessionId
        )

        $savedLocation = Get-Location
        Set-Location $script:atapWt
        $savedEnv = $env:CLAUDE_CODE_SESSION_ID
        try {
          $env:CLAUDE_CODE_SESSION_ID = $EnvSessionId
          $savedSettings = $global:settings
          try {
            $global:settings = $null
            $splat = @{
              SprintN            = $script:sprintNumber
              PlanningRoot       = $Fixture.PlanRoot
              ClaudeProjectsRoot = $Fixture.ClaudeRoot
              GitHubRoot         = $script:gitRoot
              Confirm            = $false
            }
            if ($SessionId) { $splat.SessionId = $SessionId }
            Save-SprintWorkSession @splat | Out-Null

            $rosterPath = Join-Path $Fixture.PlanRoot "SprintWorkSessionRoster\SprintWorkSessionRoster-$($script:sprintNumber).jsonl"
            return Get-Content -LiteralPath $rosterPath | Select-Object -Last 1 | ConvertFrom-Json
          } finally {
            $global:settings = $savedSettings
          }
        } finally {
          $env:CLAUDE_CODE_SESSION_ID = $savedEnv
          Set-Location $savedLocation
        }
      }
    }

    It 'selects the invoking session from the environment, not the newest transcript' {
      $id = '22b95cb6-ccb6-40de-af6c-f8ceb4b38093'
      $fixture = script:New-SessionSelectionFixture -InvokingSessionId $id
      try {
        $entry = script:Invoke-SessionSelectionCheckpoint -Fixture $fixture -EnvSessionId $id

        $entry.ConversationJsonlPath | Should -Be $fixture.InvokingPath
        $entry.ConversationSelectionRule | Should -Be 'EnvironmentSessionId'
        $entry.ConversationSkipKind | Should -BeNullOrEmpty
        $entry.ConversationArchiveCreated | Should -BeTrue
        # The exact silent-wrong-file failure this contract exists to prevent.
        $entry.ConversationJsonlPath | Should -Not -Match 'a13db555|b82d1a05'
      } finally {
        Remove-Item -Recurse -Force $fixture.ClaudeRoot, $fixture.PlanRoot -ErrorAction SilentlyContinue
      }
    }

    It 'prefers an explicit -SessionId over the environment variable' {
      $wanted = '22b95cb6-ccb6-40de-af6c-f8ceb4b38093'
      $fixture = script:New-SessionSelectionFixture -InvokingSessionId $wanted
      try {
        $entry = script:Invoke-SessionSelectionCheckpoint -Fixture $fixture `
          -SessionId $wanted -EnvSessionId 'a13db555-8579-422e-a9c4-271499251b3c'

        $entry.ConversationJsonlPath | Should -Be $fixture.InvokingPath
        $entry.ConversationSelectionRule | Should -Be 'ExplicitSessionId'
      } finally {
        Remove-Item -Recurse -Force $fixture.ClaudeRoot, $fixture.PlanRoot -ErrorAction SilentlyContinue
      }
    }

    It 'finds the transcript when the session is rooted in a DIFFERENT project store' {
      # The normal shape of cross-repository work here: a session rooted in one
      # worktree commits and checkpoints in another, so its transcript is not in the
      # store derived from the CWD at all.
      $id = '1e1c610f-7197-4cb4-8ed1-54d2295fa985'
      $fixture = script:New-SessionSelectionFixture -InvokingSessionId $id -CrossStore
      try {
        $entry = script:Invoke-SessionSelectionCheckpoint -Fixture $fixture -EnvSessionId $id

        $entry.ConversationJsonlPath | Should -Be $fixture.InvokingPath
        $entry.ConversationSelectionRule | Should -Be 'SessionIdCrossStore'
        $entry.ConversationArchiveCreated | Should -BeTrue
      } finally {
        Remove-Item -Recurse -Force $fixture.ClaudeRoot, $fixture.PlanRoot -ErrorAction SilentlyContinue
      }
    }

    It 'reports a NotFound skip rather than archiving a stranger when the session transcript is absent' {
      $id = 'deadbeef-0000-4000-8000-000000000000'
      $fixture = script:New-SessionSelectionFixture -InvokingSessionId $id -OmitInvokingTranscript
      try {
        $entry = script:Invoke-SessionSelectionCheckpoint -Fixture $fixture -EnvSessionId $id

        $entry.ConversationSkipKind | Should -Be 'NotFound'
        $entry.ConversationSkipReason | Should -Match "$id"
        $entry.ConversationArchiveCreated | Should -BeFalse
        $entry.ConversationJsonlPath | Should -BeNullOrEmpty
        # The roster row is still written, and memory is still captured: a missing
        # transcript must be a reported skip, not a silent success and not a crash.
        $entry.MemorySnapshotCreated | Should -BeTrue
      } finally {
        Remove-Item -Recurse -Force $fixture.ClaudeRoot, $fixture.PlanRoot -ErrorAction SilentlyContinue
      }
    }

    It 'flags the newest-file fallback as Ambiguous when no session id is available' {
      $fixture = script:New-SessionSelectionFixture -InvokingSessionId 'unused-0000-4000-8000-000000000000' -OmitInvokingTranscript
      try {
        $entry = script:Invoke-SessionSelectionCheckpoint -Fixture $fixture -EnvSessionId ''

        $entry.ConversationSelectionRule | Should -Be 'NewestInProjectStore'
        $entry.ConversationSkipKind | Should -Be 'Ambiguous'
        $entry.ConversationSkipReason | Should -Match 'newest modification time'
        # It still archives -- the fallback is retained for runtimes that expose no
        # session id -- but the row can no longer be read as an assertion about WHICH
        # session was captured.
        $entry.ConversationArchiveCreated | Should -BeTrue
      } finally {
        Remove-Item -Recurse -Force $fixture.ClaudeRoot, $fixture.PlanRoot -ErrorAction SilentlyContinue
      }
    }

    It 'does not flag Ambiguous when the store holds exactly one transcript' {
      $id = '22b95cb6-ccb6-40de-af6c-f8ceb4b38093'
      $fixture = script:New-SessionSelectionFixture -InvokingSessionId $id -SingleTranscriptOnly
      try {
        $entry = script:Invoke-SessionSelectionCheckpoint -Fixture $fixture -EnvSessionId ''

        $entry.ConversationSelectionRule | Should -Be 'NewestInProjectStore'
        $entry.ConversationSkipKind | Should -BeNullOrEmpty
        $entry.ConversationArchiveCreated | Should -BeTrue
      } finally {
        Remove-Item -Recurse -Force $fixture.ClaudeRoot, $fixture.PlanRoot -ErrorAction SilentlyContinue
      }
    }

    It 'records the session id as the AgentSessionKey, not just the project slug' {
      # A slug names a STORE, and a store holds many sessions, so a roster row keyed
      # only by slug cannot answer which session it covers.
      $id = '22b95cb6-ccb6-40de-af6c-f8ceb4b38093'
      $fixture = script:New-SessionSelectionFixture -InvokingSessionId $id
      try {
        $entry = script:Invoke-SessionSelectionCheckpoint -Fixture $fixture -EnvSessionId $id
        $entry.AgentSessionKey | Should -Be $id
      } finally {
        Remove-Item -Recurse -Force $fixture.ClaudeRoot, $fixture.PlanRoot -ErrorAction SilentlyContinue
      }
    }
  }

  Context 'Task 14.13 — memory store resolution is independent of transcript resolution' {

    BeforeAll {
      # Mirror of the Bug 2 Context above: there the JSONL is missing at the sprint slug,
      # here the JSONL is PRESENT at the sprint slug while the memory store lives only at
      # the stable slug. Memory must be located on its own rather than inheriting whatever
      # directory the transcript search settled on.
      function script:New-MemoryResolutionFixture {
        param(
          [switch]$SprintMemory,
          [switch]$StableMemory,
          [string]$SprintMemoryFileName = 'sprint-memory.md',
          [string]$StableMemoryFileName = 'stable-memory.md'
        )

        $claudeRoot = Join-Path ([System.IO.Path]::GetTempPath()) ('ssws-1413-' + [guid]::NewGuid().ToString('N'))
        $planRoot = Join-Path ([System.IO.Path]::GetTempPath()) ('ssws-plan-' + [guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Path $claudeRoot, $planRoot -Force | Out-Null

        $makeSlug = {
          param([string]$p)
          ($p.Substring(0, 1).ToLower() + $p.Substring(1)) `
            -replace ':', '-' -replace '\\', '-' -replace '_', '-' -replace '\.', '-' -replace '^-', ''
        }

        $sprintSlug = & $makeSlug $script:atapWt
        $stableSlug = & $makeSlug ($script:atapWt -replace '-wt-.+$', '')

        # The transcript always lives at the SPRINT slug for these cases.
        $sprintSessionDir = Join-Path $claudeRoot $sprintSlug
        New-Item -ItemType Directory -Path $sprintSessionDir -Force | Out-Null
        Set-Content -LiteralPath (Join-Path $sprintSessionDir 'sprint.jsonl') `
          -Value '{"role":"user","content":"sprint"}' -Encoding UTF8

        $sprintMemoryDir = Join-Path $sprintSessionDir 'memory'
        if ($SprintMemory) {
          New-Item -ItemType Directory -Path $sprintMemoryDir -Force | Out-Null
          Set-Content -LiteralPath (Join-Path $sprintMemoryDir $SprintMemoryFileName) `
            -Value '# sprint memory' -Encoding UTF8
        }

        $stableSessionDir = Join-Path $claudeRoot $stableSlug
        $stableMemoryDir = Join-Path $stableSessionDir 'memory'
        if ($StableMemory) {
          New-Item -ItemType Directory -Path $stableMemoryDir -Force | Out-Null
          Set-Content -LiteralPath (Join-Path $stableMemoryDir $StableMemoryFileName) `
            -Value '# stable memory' -Encoding UTF8
        }

        return [pscustomobject]@{
          ClaudeRoot      = $claudeRoot
          PlanRoot        = $planRoot
          SprintMemoryDir = $sprintMemoryDir
          StableMemoryDir = $stableMemoryDir
        }
      }

      function script:Invoke-MemoryResolutionCheckpoint {
        param([Parameter(Mandatory)]$Fixture)

        $savedLocation = Get-Location
        Set-Location $script:atapWt
        try {
          $savedSettings = $global:settings
          try {
            $global:settings = $null
            Save-SprintWorkSession `
              -SprintN $script:sprintNumber `
              -PlanningRoot $Fixture.PlanRoot `
              -ClaudeProjectsRoot $Fixture.ClaudeRoot `
              -GitHubRoot $script:gitRoot `
              -Confirm:$false | Out-Null

            $rosterPath = Join-Path $Fixture.PlanRoot "SprintWorkSessionRoster\SprintWorkSessionRoster-$($script:sprintNumber).jsonl"
            return Get-Content -LiteralPath $rosterPath | Select-Object -Last 1 | ConvertFrom-Json
          } finally {
            $global:settings = $savedSettings
          }
        } finally {
          Set-Location $savedLocation
        }
      }
    }

    It 'Case 1 — copies memory from the stable key when the sprint key has a transcript but no memory' {
      $fixture = script:New-MemoryResolutionFixture -StableMemory
      try {
        $entry = script:Invoke-MemoryResolutionCheckpoint -Fixture $fixture

        $entry.MemorySnapshotCreated | Should -BeTrue -Because 'the store exists at the stable key and must be found'
        $entry.MemoryFileCount | Should -Be 1
        $entry.MemorySourcePath | Should -BeExactly $fixture.StableMemoryDir
        Test-Path -LiteralPath $entry.MemorySnapshotPath -PathType Leaf | Should -BeTrue
        $entry.MemoryArchiveSha256 | Should -Match '^[0-9A-F]{64}$'
        # The roster must record which key the memory actually came from.
        $entry.MemorySourceKey | Should -Match 'ATAP-Utilities$' -Because 'the stable key, not the -wt- sprint key, supplied the memory'
      } finally {
        Remove-Item -Recurse -Force $fixture.ClaudeRoot, $fixture.PlanRoot -ErrorAction SilentlyContinue
      }
    }

    It 'Case 2 — prefers the sprint key when both keys have a memory store' {
      $fixture = script:New-MemoryResolutionFixture -SprintMemory -StableMemory
      try {
        $entry = script:Invoke-MemoryResolutionCheckpoint -Fixture $fixture

        $entry.MemorySnapshotCreated | Should -BeTrue
        $entry.MemorySourcePath | Should -BeExactly $fixture.SprintMemoryDir -Because 'a live sprint store must never be shadowed by a staler stable one'
        Test-Path -LiteralPath $entry.MemorySnapshotPath -PathType Leaf | Should -BeTrue
        $entry.MemoryFileCount | Should -Be 1
        $entry.MemorySourceKey | Should -Match '-wt-100-'
      } finally {
        Remove-Item -Recurse -Force $fixture.ClaudeRoot, $fixture.PlanRoot -ErrorAction SilentlyContinue
      }
    }

    It 'Case 3 — records NotFound, distinct from Codex None, when neither key has a memory store' {
      $fixture = script:New-MemoryResolutionFixture
      try {
        $entry = script:Invoke-MemoryResolutionCheckpoint -Fixture $fixture

        $entry.MemorySnapshotCreated | Should -BeFalse
        $entry.MemoryFileCount | Should -Be 0
        $entry.MemorySkipKind | Should -Be 'NotFound' -Because 'a store was expected and not found — this must not look like an agent that has none'
        $entry.MemorySkipReason | Should -Match 'Memory directory not found'
      } finally {
        Remove-Item -Recurse -Force $fixture.ClaudeRoot, $fixture.PlanRoot -ErrorAction SilentlyContinue
      }
    }

    It 'Case 4 — Codex still records None, not NotFound' {
      $codexRoot = Join-Path ([System.IO.Path]::GetTempPath()) ('ssws-codex-' + [guid]::NewGuid().ToString('N'))
      $planRoot = Join-Path ([System.IO.Path]::GetTempPath()) ('ssws-plan-' + [guid]::NewGuid().ToString('N'))
      $sessionId = [guid]::NewGuid().ToString()
      $dated = Join-Path $codexRoot 'sessions\2026\08\05'
      New-Item -ItemType Directory -Path $dated, $planRoot -Force | Out-Null
      Set-Content -LiteralPath (Join-Path $dated "rollout-2026-08-05T10-00-00-$sessionId.jsonl") `
        -Value '{"role":"user"}' -Encoding UTF8

      $savedLocation = Get-Location
      Set-Location $script:atapWt
      try {
        $savedSettings = $global:settings
        try {
          $global:settings = $null
          Save-SprintWorkSession `
            -Agent Codex -SessionId $sessionId -CodexRoot $codexRoot `
            -SprintN $script:sprintNumber -PlanningRoot $planRoot -GitHubRoot $script:gitRoot `
            -Confirm:$false | Out-Null

          $rosterPath = Join-Path $planRoot "SprintWorkSessionRoster\SprintWorkSessionRoster-$($script:sprintNumber).jsonl"
          $entry = Get-Content -LiteralPath $rosterPath | Select-Object -Last 1 | ConvertFrom-Json

          $entry.MemorySnapshotCreated | Should -BeFalse
          $entry.MemorySkipKind | Should -Be 'None' -Because 'Codex legitimately has no on-disk memory store'
          $entry.MemorySkipReason | Should -Match 'no on-disk memory'
        } finally {
          $global:settings = $savedSettings
        }
      } finally {
        Set-Location $savedLocation
        Remove-Item -Recurse -Force $codexRoot, $planRoot -ErrorAction SilentlyContinue
      }
    }

    It 'Task 14.13.f — finds the stable-key store when that key differs only by drive-letter casing' {
      # Both 'C--' and 'c--' casings occur in the real projects tree. The computed slug is
      # always lowercase, so a stable key that exists on disk with an uppercase leading
      # letter must still resolve.
      $fixture = script:New-MemoryResolutionFixture
      try {
        $stableSessionDir = Split-Path -Parent $fixture.StableMemoryDir
        $stableParent = Split-Path -Parent $stableSessionDir
        $stableLeaf = Split-Path -Leaf $stableSessionDir
        $upperLeaf = $stableLeaf.Substring(0, 1).ToUpper() + $stableLeaf.Substring(1)
        $upperSessionDir = Join-Path $stableParent $upperLeaf
        $upperMemoryDir = Join-Path $upperSessionDir 'memory'
        New-Item -ItemType Directory -Path $upperMemoryDir -Force | Out-Null
        Set-Content -LiteralPath (Join-Path $upperMemoryDir 'stable-memory.md') `
          -Value '# stable memory' -Encoding UTF8

        $entry = script:Invoke-MemoryResolutionCheckpoint -Fixture $fixture

        $entry.MemorySnapshotCreated | Should -BeTrue -Because 'slug casing must not hide an existing store'
        $entry.MemoryFileCount | Should -Be 1
      } finally {
        Remove-Item -Recurse -Force $fixture.ClaudeRoot, $fixture.PlanRoot -ErrorAction SilentlyContinue
      }
    }

    It 'Task 14.13.f — probes only the sprint key when the worktree is not a sprint worktree' {
      # A checkout with no '-wt-' segment has no stable-repo sibling to fall back to.
      # The probe must simply find nothing rather than mangle the path or throw.
      $gitRoot = Join-Path ([System.IO.Path]::GetTempPath()) ('ssws-nowt-' + [guid]::NewGuid().ToString('N'))
      $plainRepo = Join-Path $gitRoot 'ATAP.Utilities'
      $planRoot = Join-Path $gitRoot '_Planning'
      $claudeRoot = Join-Path $gitRoot '.claude-projects'
      New-Item -ItemType Directory -Path $plainRepo, $planRoot, $claudeRoot -Force | Out-Null

      $branchName = "100-sprint-$($script:sprintNumber)-work-items"
      & git -C $plainRepo init --quiet --initial-branch=$branchName 2>$null
      & git -C $plainRepo config user.email 'test@example.com'
      & git -C $plainRepo config user.name 'Pester Tester'
      Set-Content -LiteralPath (Join-Path $plainRepo 'README.md') -Value 'seed' -Encoding UTF8
      & git -C $plainRepo add . 2>$null | Out-Null
      & git -C $plainRepo commit --quiet -m 'seed' 2>$null | Out-Null

      $slug = ($plainRepo.Substring(0, 1).ToLower() + $plainRepo.Substring(1)) `
        -replace ':', '-' -replace '\\', '-' -replace '_', '-' -replace '\.', '-' -replace '^-', ''
      $sessionDir = Join-Path $claudeRoot $slug
      New-Item -ItemType Directory -Path $sessionDir -Force | Out-Null
      Set-Content -LiteralPath (Join-Path $sessionDir 'plain.jsonl') `
        -Value '{"role":"user","content":"plain"}' -Encoding UTF8

      $savedLocation = Get-Location
      Set-Location $plainRepo
      try {
        $savedSettings = $global:settings
        try {
          $global:settings = $null
          $result = Save-SprintWorkSession `
            -SprintN $script:sprintNumber `
            -PlanningRoot $planRoot `
            -ClaudeProjectsRoot $claudeRoot `
            -GitHubRoot $gitRoot `
            -Confirm:$false

          $result.MemorySkipKind | Should -Be 'NotFound'
          # The reported path must be the repo's own key, never a truncated one.
          $result.MemorySourcePath | Should -BeExactly (Join-Path $sessionDir 'memory')
        } finally {
          $global:settings = $savedSettings
        }
      } finally {
        Set-Location $savedLocation
        Remove-Item -Recurse -Force $gitRoot -ErrorAction SilentlyContinue
      }
    }

    It 'surfaces the skip kind in the object the function returns, not only in the roster' {
      $fixture = script:New-MemoryResolutionFixture
      try {
        $savedLocation = Get-Location
        Set-Location $script:atapWt
        try {
          $savedSettings = $global:settings
          try {
            $global:settings = $null
            $result = Save-SprintWorkSession `
              -SprintN $script:sprintNumber `
              -PlanningRoot $fixture.PlanRoot `
              -ClaudeProjectsRoot $fixture.ClaudeRoot `
              -GitHubRoot $script:gitRoot `
              -Confirm:$false

            $result | Should -Not -BeNullOrEmpty -Because 'the operator must see the outcome without reading PSFramework output'
            $result.MemorySkipKind | Should -Be 'NotFound'
          } finally {
            $global:settings = $savedSettings
          }
        } finally {
          Set-Location $savedLocation
        }
      } finally {
        Remove-Item -Recurse -Force $fixture.ClaudeRoot, $fixture.PlanRoot -ErrorAction SilentlyContinue
      }
    }
  }

  Context 'Task 12.29 — Claude project slug directory casing' {

    It 'records and copies memory from the actual on-disk Claude project directory casing' {
      $customClaudeRoot = Join-Path ([System.IO.Path]::GetTempPath()) ('ssws-case-' + [guid]::NewGuid().ToString('N'))
      $customPlanRoot   = Join-Path ([System.IO.Path]::GetTempPath()) ('ssws-plan-' + [guid]::NewGuid().ToString('N'))

      $expectedLowerSlug = ($script:atapWt.Substring(0, 1).ToLower() + $script:atapWt.Substring(1)) `
        -replace ':', '-' -replace '\\', '-' -replace '_', '-' -replace '\.', '-' -replace '^-', ''
      $actualSlug = $expectedLowerSlug.Substring(0, 1).ToUpper() + $expectedLowerSlug.Substring(1)

      $actualSessionDir = Join-Path $customClaudeRoot $actualSlug
      $actualMemoryDir = Join-Path $actualSessionDir 'memory'
      New-Item -ItemType Directory -Path $actualMemoryDir, $customPlanRoot -Force | Out-Null
      Set-Content -LiteralPath (Join-Path $actualSessionDir 'case-test.jsonl') `
        -Value '{"role":"user","content":"case"}' -Encoding UTF8
      Set-Content -LiteralPath (Join-Path $actualMemoryDir 'case-memory.md') `
        -Value '# case memory' -Encoding UTF8

      $savedLocation = Get-Location
      Set-Location $script:atapWt
      try {
        $savedSettings = $global:settings
        try {
          $global:settings = $null

          Save-SprintWorkSession `
            -SprintN $script:sprintNumber `
            -PlanningRoot $customPlanRoot `
            -ClaudeProjectsRoot $customClaudeRoot `
            -GitHubRoot $script:gitRoot `
            -Confirm:$false

          $rosterPath = Join-Path $customPlanRoot "SprintWorkSessionRoster\SprintWorkSessionRoster-$($script:sprintNumber).jsonl"
          $entry = Get-Content -LiteralPath $rosterPath | Select-Object -Last 1 | ConvertFrom-Json
          $entry.MemorySourcePath | Should -BeExactly $actualMemoryDir
          $entry.MemorySnapshotCreated | Should -BeTrue
          Test-Path -LiteralPath $entry.MemorySnapshotPath -PathType Leaf | Should -BeTrue
        } finally {
          $global:settings = $savedSettings
        }
      } finally {
        Set-Location $savedLocation
        Remove-Item -Recurse -Force $customClaudeRoot, $customPlanRoot -ErrorAction SilentlyContinue
      }
    }
  }

  Context 'auto-detection — branch name and planning worktree resolution' {

    It 'auto-detects sprint number from branch name matching ^\d+-sprint-(\d{4})' {
      # cd into the fake ATAP worktree so git rev-parse reads the fake branch and
      # slug computation points to our seeded JSONL.
      $savedLocation = Get-Location
      Set-Location $script:atapWt
      try {
        $savedSettings = $global:settings
        try {
          $global:settings = $null

          $errorMessages = @()
          # Do not pass -SprintN; rely on auto-detection from git branch
          Save-SprintWorkSession `
            -PlanningRoot $script:planningWt `
            -ClaudeProjectsRoot $script:claudeProjectsRoot `
            -GitHubRoot $script:gitRoot `
            -WhatIf `
            -ErrorVariable ev `
            -ErrorAction SilentlyContinue

          $ev | ForEach-Object { $errorMessages += $_.Exception.Message }
          $errorMessages | Should -BeNullOrEmpty -Because 'branch name carries a valid sprint number'
        } finally {
          $global:settings = $savedSettings
        }
      } finally {
        Set-Location $savedLocation
      }
    }

    It 'auto-resolves _Planning sprint worktree from GitHubRoot' {
      # cd into the fake ATAP worktree so (Split-Path -Parent (Get-Location).Path)
      # resolves to $script:gitRoot (not the real GitHub folder), keeping the
      # planning-search results isolated to our temp tree.
      $savedLocation = Get-Location
      Set-Location $script:atapWt
      try {
        $savedSettings = $global:settings
        try {
          $global:settings = $null

          # Passing GitHubRoot=$script:gitRoot; the function should find
          # _Planning-wt-14-sprint-0007-work-items automatically.
          $errorMessages = @()
          Save-SprintWorkSession `
            -SprintN $script:sprintNumber `
            -ClaudeProjectsRoot $script:claudeProjectsRoot `
            -GitHubRoot $script:gitRoot `
            -WhatIf `
            -ErrorVariable ev `
            -ErrorAction SilentlyContinue

          $ev | ForEach-Object { $errorMessages += $_.Exception.Message }
          $errorMessages | Should -BeNullOrEmpty -Because 'GitHubRoot contains a matching _Planning worktree'
        } finally {
          $global:settings = $savedSettings
        }
      } finally {
        Set-Location $savedLocation
      }
    }

    It 'auto-resolves a SINGLE matching _Planning worktree under Set-StrictMode -Version Latest' {
      # Regression: with exactly one match, `Sort-Object FullName -Unique` emits a bare
      # DirectoryInfo rather than an array, so the resolver's `.Count` test threw
      # "The property 'Count' cannot be found on this object." A real /checkpoint died
      # here. Two-or-more and zero matches both build arrays, which is why it survived.
      # The function inherits strict mode from its caller, so the mode must be set here —
      # the sibling test above exercises the same single-match path WITHOUT strict mode
      # and therefore cannot catch this.
      $savedLocation = Get-Location
      Set-Location $script:atapWt
      try {
        $savedSettings = $global:settings
        try {
          $global:settings = $null

          # Guard the fixture precondition this regression depends on: the search roots
          # ($GitHubRoot and the parent of cwd, both $script:gitRoot here) must yield
          # exactly ONE matching planning worktree.
          @(Get-ChildItem $script:gitRoot -Directory |
              Where-Object { $_.Name -match "^_Planning-wt-\d+-sprint-$($script:sprintNumber)(-|$)" }).Count |
            Should -Be 1 -Because 'this test is only meaningful for the single-match case'

          # Part 1 — the resolver itself, under strict mode. -WhatIf is deliberate: the
          # resolver runs before any ShouldProcess-gated archiving, so this reaches the
          # regressed line without entering the archive path. (The suite's global:7z
          # stand-in reads $global:MockSevenZipForcedEntries unconditionally, so a full
          # strict-mode checkpoint would trip the stand-in rather than the function.)
          # Do not pass -PlanningRoot; the auto-resolver must pick the single match.
          {
            Set-StrictMode -Version Latest
            Save-SprintWorkSession `
              -SprintN $script:sprintNumber `
              -ClaudeProjectsRoot $script:claudeProjectsRoot `
              -GitHubRoot $script:gitRoot `
              -WhatIf
          } | Should -Not -Throw -Because 'one match must not collapse to a scalar before .Count'

          # Part 2 — the single match is actually SELECTED, not merely non-throwing.
          # A real (non-WhatIf) run puts the roster under the auto-resolved root.
          $rosterDir = Join-Path $script:planningWt 'SprintWorkSessionRoster'
          $rosterPath = Join-Path $rosterDir "SprintWorkSessionRoster-$($script:sprintNumber).jsonl"
          Remove-Item -LiteralPath $rosterPath -Force -ErrorAction SilentlyContinue

          Save-SprintWorkSession `
            -SprintN $script:sprintNumber `
            -ClaudeProjectsRoot $script:claudeProjectsRoot `
            -GitHubRoot $script:gitRoot `
            -Confirm:$false

          Test-Path -LiteralPath $rosterPath |
            Should -BeTrue -Because 'the auto-resolved planning root is where artifacts land'
        } finally {
          $global:settings = $savedSettings
        }
      } finally {
        Set-Location $savedLocation
      }
    }
  }

  Context 'checkpoint roster logging' {

    It 'writes a roster entry that names the worktree and saved archive' {
      $savedLocation = Get-Location
      Set-Location $script:atapWt
      try {
        $savedSettings = $global:settings
        try {
          $global:settings = $null

          $convDir = Join-Path $script:planningWt 'SprintWorkSessionConversations'
          $memRoot = Join-Path $script:planningWt 'SprintWorkSessionMemorys'
          $rosterDir = Join-Path $script:planningWt 'SprintWorkSessionRoster'
          Remove-Item -LiteralPath $convDir, $memRoot, $rosterDir -Recurse -Force -ErrorAction SilentlyContinue

          Save-SprintWorkSession `
            -SprintN $script:sprintNumber `
            -PlanningRoot $script:planningWt `
            -ClaudeProjectsRoot $script:claudeProjectsRoot `
            -GitHubRoot $script:gitRoot `
            -Confirm:$false

          $rosterPath = Join-Path $rosterDir "SprintWorkSessionRoster-$($script:sprintNumber).jsonl"
          Test-Path -LiteralPath $rosterPath | Should -BeTrue

          $latestEntry = Get-Content -LiteralPath $rosterPath | Select-Object -Last 1 | ConvertFrom-Json
          $latestEntry.WorktreeName | Should -Be (Split-Path -Path $script:atapWt -Leaf)
          $latestEntry.Agent | Should -Be 'ClaudeCode'
          $latestEntry.ConversationArchiveCreated | Should -BeTrue
          $latestEntry.MemorySnapshotCreated | Should -BeTrue
          $latestEntry.MemoryFileCount | Should -Be 1
          # Task 13.20.f: names now carry repo/worktree identity ahead of the branch
          # tag so two repos sharing a branch name cannot collide.
          $expectedRepoTag = (Split-Path -Path $script:atapWt -Leaf) -replace '[^A-Za-z0-9\-]', '-'
          $latestEntry.ConversationArchivePath | Should -Match "SprintWorkSession-0007-Conversation-$([regex]::Escape($expectedRepoTag))-100-sprint-0007-work-items-"
        } finally {
          $global:settings = $savedSettings
        }
      } finally {
        Set-Location $savedLocation
      }
    }
  }

  Context 'Task 13.76.d — archive content assertion' {

    BeforeAll {
      # Runs one checkpoint with the mock 7z forced to report $ArchiveEntries for whatever
      # archive it creates, and returns the terminating error (or $null on success).
      function script:Invoke-CheckpointWithArchiveEntries {
        param([AllowEmptyCollection()][string[]] $ArchiveEntries)

        $savedLocation = Get-Location
        Set-Location $script:atapWt
        try {
          $savedSettings = $global:settings
          $global:settings = $null
          $convDir = Join-Path $script:planningWt 'SprintWorkSessionConversations'
          $rosterDir = Join-Path $script:planningWt 'SprintWorkSessionRoster'
          Remove-Item -LiteralPath $convDir, $rosterDir -Recurse -Force -ErrorAction SilentlyContinue

          $global:MockSevenZipContents = @{}
          $global:MockSevenZipForcedEntries = $ArchiveEntries
          try {
            # Discard the checkpoint result object: this helper's contract is to return
            # the caught error or $null, and since Task 14.13 the function emits a
            # result object that would otherwise leak into that return value.
            Save-SprintWorkSession `
              -SprintN $script:sprintNumber `
              -PlanningRoot $script:planningWt `
              -ClaudeProjectsRoot $script:claudeProjectsRoot `
              -GitHubRoot $script:gitRoot `
              -Confirm:$false | Out-Null
            return $null
          }
          catch {
            return $_
          }
          finally {
            Remove-Variable -Name MockSevenZipForcedEntries -Scope Global -ErrorAction SilentlyContinue
            $global:settings = $savedSettings
          }
        } finally {
          Set-Location $savedLocation
        }
      }
    }

    It 'fails loudly when 7z produced an archive with no entries' {
      # The original defect: Test-Path alone reported ConversationArchiveCreated = $true
      # for an archive that held nothing at all.
      $err = script:Invoke-CheckpointWithArchiveEntries -ArchiveEntries @()

      $err | Should -Not -BeNullOrEmpty
      $err.Exception.Message | Should -Match 'expected entry'
    }

    It 'fails loudly when the archive exists but omits the rollout JSONL' {
      # The close variant: a non-empty archive that captured the wrong payload still
      # means the conversation was not saved.
      $err = script:Invoke-CheckpointWithArchiveEntries -ArchiveEntries @('some-other-file.txt')

      $err | Should -Not -BeNullOrEmpty
      $err.Exception.Message | Should -Match "expected entry 'fake-session\.jsonl'"
    }

    It 'succeeds and records the archive when the rollout JSONL is present' {
      $err = script:Invoke-CheckpointWithArchiveEntries -ArchiveEntries @('fake-session.jsonl', '.checkpoint-manifest.json')
      $err | Should -BeNullOrEmpty

      $rosterPath = Join-Path $script:planningWt "SprintWorkSessionRoster\SprintWorkSessionRoster-$($script:sprintNumber).jsonl"
      $latestEntry = Get-Content -LiteralPath $rosterPath | Select-Object -Last 1 | ConvertFrom-Json
      $latestEntry.ConversationArchiveCreated | Should -BeTrue
    }

    It 'accepts a listing whose entry name is preceded by 7-Zip metadata columns' {
      # Guards the assertion against 7-Zip's real bare-listing shape: the original
      # proposed patch counted entries with '^\s*\d+\s+\S+', which never matches a line
      # beginning with an ISO date, so every checkpoint would have thrown.
      $err = script:Invoke-CheckpointWithArchiveEntries -ArchiveEntries @('fake-session.jsonl', '.checkpoint-manifest.json')
      $err | Should -BeNullOrEmpty
    }

    It 'stages long transcript names under the system temporary directory before calling 7z' {
      # The durable archive name intentionally includes sprint, worktree, branch, and
      # collision data; using that same path for a staging directory exceeded 7-Zip's
      # legacy path limit and produced a 59-byte empty archive with exit code zero.
      $sourcePath = (Get-Command -Name 'Save-SprintWorkSession' -CommandType Function).ScriptBlock.File
      $source = Get-Content -LiteralPath $sourcePath -Raw

      $source | Should -Match '\[IO\.Path\]::GetTempPath\(\)'
      $source | Should -Not -Match '\$snapshotDir = Join-Path \$convDir'
    }
  }

  Context 'Task 9.32 — -Agent parameter surface' {

    It 'declares an -Agent parameter with the four supported values' {
      $cmd = Get-Command -Name 'Save-SprintWorkSession' -CommandType Function
      $cmd.Parameters.ContainsKey('Agent') | Should -BeTrue
      $validateSet = $cmd.Parameters['Agent'].Attributes |
        Where-Object { $_ -is [System.Management.Automation.ValidateSetAttribute] }
      $validateSet.ValidValues | Should -Be @('ClaudeCode', 'Antigravity', 'Codex', 'Copilot')
    }

    It 'declares -ConversationId, -SessionId, -ConversationFile, -AntigravityRoot, -CodexRoot' {
      $cmd = Get-Command -Name 'Save-SprintWorkSession' -CommandType Function
      foreach ($p in 'ConversationId', 'SessionId', 'ConversationFile', 'AntigravityRoot', 'CodexRoot') {
        $cmd.Parameters.ContainsKey($p) | Should -BeTrue -Because "the function must expose -$p"
      }
    }
  }

  Context 'Task 9.32 — Antigravity path' {

    It 'archives transcript_full.jsonl, copies brain artifacts (excluding .system_generated), records the conversation DB' {
      $agRoot = Join-Path ([System.IO.Path]::GetTempPath()) ('ssws-ag-' + [guid]::NewGuid().ToString('N'))
      $convId = [guid]::NewGuid().ToString()
      $brainFolder = Join-Path $agRoot "brain\$convId"
      $logsDir = Join-Path $brainFolder '.system_generated\logs'
      New-Item -ItemType Directory -Path $logsDir -Force | Out-Null
      Set-Content -LiteralPath (Join-Path $logsDir 'transcript_full.jsonl') -Value '{"role":"user"}' -Encoding UTF8
      Set-Content -LiteralPath (Join-Path $brainFolder 'note.md') -Value '# memory note' -Encoding UTF8
      $artifacts = Join-Path $brainFolder 'artifacts'
      New-Item -ItemType Directory -Path $artifacts -Force | Out-Null
      Set-Content -LiteralPath (Join-Path $artifacts 'plan.txt') -Value 'plan' -Encoding UTF8
      $convDbDir = Join-Path $agRoot 'conversations'
      New-Item -ItemType Directory -Path $convDbDir -Force | Out-Null
      Set-Content -LiteralPath (Join-Path $convDbDir "$convId.db") -Value 'sqlite' -Encoding UTF8

      $savedLocation = Get-Location
      Set-Location $script:atapWt
      try {
        $savedSettings = $global:settings
        try {
          $global:settings = $null
          Save-SprintWorkSession `
            -Agent Antigravity `
            -ConversationId $convId `
            -AntigravityRoot $agRoot `
            -SprintN $script:sprintNumber `
            -PlanningRoot $script:planningWt `
            -GitHubRoot $script:gitRoot `
            -Confirm:$false

          $rosterPath = Join-Path $script:planningWt "SprintWorkSessionRoster\SprintWorkSessionRoster-$($script:sprintNumber).jsonl"
          $entry = Get-Content -LiteralPath $rosterPath | Select-Object -Last 1 | ConvertFrom-Json
          $entry.Agent | Should -Be 'Antigravity'
          $entry.AgentSessionKey | Should -Be $convId
          $entry.ConversationArchiveCreated | Should -BeTrue
          $entry.MemorySnapshotCreated | Should -BeTrue
          $entry.MemoryFileCount | Should -BeGreaterThan 0
          $entry.ConversationDbPath | Should -Match ([regex]::Escape("$convId.db"))

          # The two brain artifacts are archived; .system_generated is excluded.
          $entry.MemoryFileCount | Should -Be 2
          Test-Path -LiteralPath $entry.MemorySnapshotPath -PathType Leaf | Should -BeTrue
          $entry.MemoryArchiveSha256 | Should -Match '^[0-9A-F]{64}$'
        } finally {
          $global:settings = $savedSettings
        }
      } finally {
        Set-Location $savedLocation
        Remove-Item -Recurse -Force $agRoot -ErrorAction SilentlyContinue
      }
    }

    It 'falls back to transcript.jsonl when transcript_full.jsonl is absent' {
      $agRoot = Join-Path ([System.IO.Path]::GetTempPath()) ('ssws-ag-' + [guid]::NewGuid().ToString('N'))
      $convId = [guid]::NewGuid().ToString()
      $logsDir = Join-Path $agRoot "brain\$convId\.system_generated\logs"
      New-Item -ItemType Directory -Path $logsDir -Force | Out-Null
      Set-Content -LiteralPath (Join-Path $logsDir 'transcript.jsonl') -Value '{"role":"user"}' -Encoding UTF8

      $savedLocation = Get-Location
      Set-Location $script:atapWt
      try {
        $savedSettings = $global:settings
        try {
          $global:settings = $null
          Save-SprintWorkSession `
            -Agent Antigravity -ConversationId $convId -AntigravityRoot $agRoot `
            -SprintN $script:sprintNumber -PlanningRoot $script:planningWt -GitHubRoot $script:gitRoot `
            -Confirm:$false

          $rosterPath = Join-Path $script:planningWt "SprintWorkSessionRoster\SprintWorkSessionRoster-$($script:sprintNumber).jsonl"
          $entry = Get-Content -LiteralPath $rosterPath | Select-Object -Last 1 | ConvertFrom-Json
          $entry.Agent | Should -Be 'Antigravity'
          $entry.ConversationJsonlPath | Should -Match 'transcript\.jsonl$'
          $entry.ConversationArchiveCreated | Should -BeTrue
        } finally {
          $global:settings = $savedSettings
        }
      } finally {
        Set-Location $savedLocation
        Remove-Item -Recurse -Force $agRoot -ErrorAction SilentlyContinue
      }
    }

    It 'auto-detects the newest brain folder when -ConversationId is omitted' {
      $agRoot = Join-Path ([System.IO.Path]::GetTempPath()) ('ssws-ag-' + [guid]::NewGuid().ToString('N'))
      $convId = [guid]::NewGuid().ToString()
      $logsDir = Join-Path $agRoot "brain\$convId\.system_generated\logs"
      New-Item -ItemType Directory -Path $logsDir -Force | Out-Null
      Set-Content -LiteralPath (Join-Path $logsDir 'transcript_full.jsonl') -Value '{"role":"user"}' -Encoding UTF8

      $savedLocation = Get-Location
      Set-Location $script:atapWt
      try {
        $savedSettings = $global:settings
        try {
          $global:settings = $null
          Save-SprintWorkSession `
            -Agent Antigravity -AntigravityRoot $agRoot `
            -SprintN $script:sprintNumber -PlanningRoot $script:planningWt -GitHubRoot $script:gitRoot `
            -Confirm:$false

          $rosterPath = Join-Path $script:planningWt "SprintWorkSessionRoster\SprintWorkSessionRoster-$($script:sprintNumber).jsonl"
          $entry = Get-Content -LiteralPath $rosterPath | Select-Object -Last 1 | ConvertFrom-Json
          $entry.AgentSessionKey | Should -Be $convId
        } finally {
          $global:settings = $savedSettings
        }
      } finally {
        Set-Location $savedLocation
        Remove-Item -Recurse -Force $agRoot -ErrorAction SilentlyContinue
      }
    }
  }

  Context 'Task 9.32 — Codex path' {

    It 'archives the rollout JSONL for an explicit -SessionId and skips memory' {
      $codexRoot = Join-Path ([System.IO.Path]::GetTempPath()) ('ssws-codex-' + [guid]::NewGuid().ToString('N'))
      $sessionId = [guid]::NewGuid().ToString()
      $dated = Join-Path $codexRoot 'sessions\2026\06\16'
      New-Item -ItemType Directory -Path $dated -Force | Out-Null
      Set-Content -LiteralPath (Join-Path $dated "rollout-2026-06-16T10-00-00-$sessionId.jsonl") -Value '{"role":"user"}' -Encoding UTF8

      $savedLocation = Get-Location
      Set-Location $script:atapWt
      try {
        $savedSettings = $global:settings
        try {
          $global:settings = $null
          Save-SprintWorkSession `
            -Agent Codex -SessionId $sessionId -CodexRoot $codexRoot `
            -SprintN $script:sprintNumber -PlanningRoot $script:planningWt -GitHubRoot $script:gitRoot `
            -Confirm:$false

          $rosterPath = Join-Path $script:planningWt "SprintWorkSessionRoster\SprintWorkSessionRoster-$($script:sprintNumber).jsonl"
          $entry = Get-Content -LiteralPath $rosterPath | Select-Object -Last 1 | ConvertFrom-Json
          $entry.Agent | Should -Be 'Codex'
          $entry.AgentSessionKey | Should -Be $sessionId
          $entry.ConversationArchiveCreated | Should -BeTrue
          $entry.MemorySnapshotCreated | Should -BeFalse
          $entry.MemorySkipReason | Should -Match 'no on-disk memory'
        } finally {
          $global:settings = $savedSettings
        }
      } finally {
        Set-Location $savedLocation
        Remove-Item -Recurse -Force $codexRoot -ErrorAction SilentlyContinue
      }
    }

    It 'auto-detects the newest rollout and recovers the session id from the filename' {
      $codexRoot = Join-Path ([System.IO.Path]::GetTempPath()) ('ssws-codex-' + [guid]::NewGuid().ToString('N'))
      $sessionId = [guid]::NewGuid().ToString()
      $dated = Join-Path $codexRoot 'sessions\2026\06\16'
      New-Item -ItemType Directory -Path $dated -Force | Out-Null
      Set-Content -LiteralPath (Join-Path $dated "rollout-2026-06-16T10-00-00-$sessionId.jsonl") -Value '{"role":"user"}' -Encoding UTF8

      $savedLocation = Get-Location
      Set-Location $script:atapWt
      try {
        $savedSettings = $global:settings
        try {
          $global:settings = $null
          Save-SprintWorkSession `
            -Agent Codex -CodexRoot $codexRoot `
            -SprintN $script:sprintNumber -PlanningRoot $script:planningWt -GitHubRoot $script:gitRoot `
            -Confirm:$false

          $rosterPath = Join-Path $script:planningWt "SprintWorkSessionRoster\SprintWorkSessionRoster-$($script:sprintNumber).jsonl"
          $entry = Get-Content -LiteralPath $rosterPath | Select-Object -Last 1 | ConvertFrom-Json
          $entry.AgentSessionKey | Should -Be $sessionId
        } finally {
          $global:settings = $savedSettings
        }
      } finally {
        Set-Location $savedLocation
        Remove-Item -Recurse -Force $codexRoot -ErrorAction SilentlyContinue
      }
    }

    It 'falls back to archived_sessions when no live rollout matches the session id' {
      $codexRoot = Join-Path ([System.IO.Path]::GetTempPath()) ('ssws-codex-' + [guid]::NewGuid().ToString('N'))
      $sessionId = [guid]::NewGuid().ToString()
      $archived = Join-Path $codexRoot 'archived_sessions'
      New-Item -ItemType Directory -Path $archived -Force | Out-Null
      Set-Content -LiteralPath (Join-Path $archived "rollout-2026-06-15T09-00-00-$sessionId.jsonl") -Value '{"role":"user"}' -Encoding UTF8

      $savedLocation = Get-Location
      Set-Location $script:atapWt
      try {
        $savedSettings = $global:settings
        try {
          $global:settings = $null
          Save-SprintWorkSession `
            -Agent Codex -SessionId $sessionId -CodexRoot $codexRoot `
            -SprintN $script:sprintNumber -PlanningRoot $script:planningWt -GitHubRoot $script:gitRoot `
            -Confirm:$false

          $rosterPath = Join-Path $script:planningWt "SprintWorkSessionRoster\SprintWorkSessionRoster-$($script:sprintNumber).jsonl"
          $entry = Get-Content -LiteralPath $rosterPath | Select-Object -Last 1 | ConvertFrom-Json
          $entry.ConversationJsonlPath | Should -Match 'archived_sessions'
          $entry.ConversationArchiveCreated | Should -BeTrue
        } finally {
          $global:settings = $savedSettings
        }
      } finally {
        Set-Location $savedLocation
        Remove-Item -Recurse -Force $codexRoot -ErrorAction SilentlyContinue
      }
    }
  }

  Context 'Task 9.32 — Copilot path delegation' {

    It 'throws an actionable error when -ConversationFile is omitted' {
      $savedLocation = Get-Location
      Set-Location $script:atapWt
      try {
        { Save-SprintWorkSession `
            -Agent Copilot `
            -SprintN $script:sprintNumber -PlanningRoot $script:planningWt -GitHubRoot $script:gitRoot `
            -Confirm:$false } | Should -Throw -ExpectedMessage '*requires -ConversationFile*'
      } finally {
        Set-Location $savedLocation
      }
    }

    It 'delegates to Save-CopilotCheckpoint when -ConversationFile is supplied' {
      $script:ccCalled = $false
      $script:ccFile = $null
      function global:Save-CopilotCheckpoint {
        param(
          [string]$ConversationFile,
          [string]$SprintN,
          [string]$PlanningRoot,
          [string]$GitHubRoot,
          [switch]$AllowMainFallback
        )
        $script:ccCalled = $true
        $script:ccFile = $ConversationFile
      }
      $tmpConv = Join-Path ([System.IO.Path]::GetTempPath()) ('ssws-cop-' + [guid]::NewGuid().ToString('N') + '.md')
      Set-Content -LiteralPath $tmpConv -Value '# conversation' -Encoding UTF8

      $savedLocation = Get-Location
      Set-Location $script:atapWt
      try {
        Save-SprintWorkSession `
          -Agent Copilot -ConversationFile $tmpConv `
          -SprintN $script:sprintNumber -PlanningRoot $script:planningWt -GitHubRoot $script:gitRoot `
          -Confirm:$false

        $script:ccCalled | Should -BeTrue
        $script:ccFile | Should -Be $tmpConv
      } finally {
        Set-Location $savedLocation
        Remove-Item -LiteralPath $tmpConv -ErrorAction SilentlyContinue
        if (Test-Path -LiteralPath 'Function:\Save-CopilotCheckpoint') {
          Remove-Item -LiteralPath 'Function:\Save-CopilotCheckpoint' -ErrorAction SilentlyContinue
        }
      }
    }

    It 'writes a canonical roster entry through the Copilot checkpoint path' {
      $copilotFunctionPath = Join-Path $PSScriptRoot '..\..\public\Save-CopilotCheckpoint.ps1'
      . $copilotFunctionPath
      $tmpConv = Join-Path ([System.IO.Path]::GetTempPath()) ('ssws-cop-roster-' + [guid]::NewGuid().ToString('N') + '.md')
      $missingMemoryRoot = Join-Path $script:gitRoot 'copilot-memory-does-not-exist'
      Set-Content -LiteralPath $tmpConv -Value '# conversation' -Encoding UTF8

      $savedLocation = Get-Location
      Set-Location $script:atapWt
      try {
        Save-CopilotCheckpoint `
          -ConversationFile $tmpConv `
          -SprintN $script:sprintNumber -PlanningRoot $script:planningWt -GitHubRoot $script:gitRoot `
          -CopilotMemoryRoot $missingMemoryRoot -Confirm:$false

        $rosterPath = Join-Path $script:planningWt "SprintWorkSessionRoster\SprintWorkSessionRoster-$($script:sprintNumber).jsonl"
        $entry = Get-Content -LiteralPath $rosterPath | Select-Object -Last 1 | ConvertFrom-Json
        $entry.Agent | Should -Be 'Copilot'
        $entry.ConversationArchiveCreated | Should -BeTrue
        (Test-Path -LiteralPath $entry.ConversationArchivePath) | Should -BeTrue
        $entry.MemorySnapshotCreated | Should -BeFalse
        $entry.MemorySkipReason | Should -Match 'Memory directory not found'
      } finally {
        Set-Location $savedLocation
        Remove-Item -LiteralPath $tmpConv -ErrorAction SilentlyContinue
        if (Test-Path -LiteralPath 'Function:\Save-CopilotCheckpoint') {
          Remove-Item -LiteralPath 'Function:\Save-CopilotCheckpoint' -ErrorAction SilentlyContinue
        }
      }
    }
  }

  Context 'Task 13.20.f — collision-free checkpoint names across repos/worktrees' {

    BeforeAll {
      $script:checkpointNameHelperPath = Join-Path $PSScriptRoot '..\..\private\New-CheckpointNameComponents.ps1'
      if (-not (Test-Path -LiteralPath $script:checkpointNameHelperPath)) {
        throw "Helper not found: $script:checkpointNameHelperPath"
      }
      . $script:checkpointNameHelperPath
    }

    It 'New-CheckpointNameComponents produces four unique conversation and memory names for four checkpoints fired in the same second, from two different repo identities' {
      # Simulate two stable repos both on branch `main`, checkpointing twice
      # each — four calls total, no artificial delay between them, so all four
      # land in the same wall-clock second (the exact defect this task fixes).
      $calls = @(
        @{ WorktreeName = 'ATAP.Utilities';   Branch = 'main' }
        @{ WorktreeName = 'ATAP.Utilities';   Branch = 'main' }
        @{ WorktreeName = 'AceCommander';     Branch = 'main' }
        @{ WorktreeName = 'AceCommander';     Branch = 'main' }
      )

      $results = foreach ($call in $calls) {
        New-CheckpointNameComponents -SprintN '0013' -WorktreeName $call.WorktreeName -Branch $call.Branch
      }

      ($results | Measure-Object).Count | Should -Be 4

      $convNames = $results | Select-Object -ExpandProperty ConvName
      $memNames  = $results | Select-Object -ExpandProperty MemName

      ($convNames | Select-Object -Unique | Measure-Object).Count | Should -Be 4 -Because 'four checkpoints in the same second must not collide on conversation-archive name'
      ($memNames  | Select-Object -Unique | Measure-Object).Count | Should -Be 4 -Because 'four checkpoints in the same second must not collide on memory-snapshot name'

      # Repo identity must be present so the two 'ATAP.Utilities' entries differ
      # from the two 'AceCommander' entries even though both share branch 'main'.
      $convNames[0] | Should -Match 'ATAP-Utilities'
      $convNames[1] | Should -Match 'ATAP-Utilities'
      $convNames[2] | Should -Match 'AceCommander'
      $convNames[3] | Should -Match 'AceCommander'
    }

    It 'end-to-end: two Save-SprintWorkSession checkpoints from different repo worktrees on the same branch produce distinct archive and memory names' {
      # Build a second fake repo worktree, also on a branch literally named 'main',
      # sitting alongside $script:atapWt (which is on a sprint branch) — mirrors
      # the real defect of two *different* repos both on branch `main`.
      $secondRepoRoot = Join-Path $script:gitRoot 'AceCommander-stable-sim'
      New-Item -ItemType Directory -Path $secondRepoRoot -Force | Out-Null
      & git -C $secondRepoRoot init --quiet --initial-branch=main 2>$null
      & git -C $secondRepoRoot config user.email 'test@example.com'
      & git -C $secondRepoRoot config user.name 'Pester Tester'
      Set-Content -LiteralPath (Join-Path $secondRepoRoot 'README.md') -Value 'seed' -Encoding UTF8
      & git -C $secondRepoRoot add . 2>$null | Out-Null
      & git -C $secondRepoRoot commit --quiet -m 'seed' 2>$null | Out-Null

      # A minimal Claude-projects session for the second repo's slug.
      $secondSlug = ($secondRepoRoot.Substring(0, 1).ToLower() + $secondRepoRoot.Substring(1)) `
        -replace ':', '-' -replace '\\', '-' -replace '_', '-' -replace '\.', '-' -replace '^-', ''
      $secondSessionDir = Join-Path $script:claudeProjectsRoot $secondSlug
      New-Item -ItemType Directory -Path $secondSessionDir -Force | Out-Null
      Set-Content -LiteralPath (Join-Path $secondSessionDir 'second-repo.jsonl') -Value '{"role":"user","content":"second"}' -Encoding UTF8
      $secondMemoryDir = Join-Path $secondSessionDir 'memory'
      New-Item -ItemType Directory -Path $secondMemoryDir -Force | Out-Null
      Set-Content -LiteralPath (Join-Path $secondMemoryDir 'second-memory.md') -Value '# second memory' -Encoding UTF8

      # Also seed $script:atapWt's own branch as 'main' isn't possible (it uses a
      # sprint branch name by design for auto-detect), so instead pass -SprintN
      # explicitly for both calls and rely on the two repos' differing worktree
      # names to prove collision-freedom even when name components otherwise
      # overlap (same SprintN, same PlanningRoot).
      $convDir = Join-Path $script:planningWt 'SprintWorkSessionConversations'
      $memRoot = Join-Path $script:planningWt 'SprintWorkSessionMemorys'
      $rosterDir = Join-Path $script:planningWt 'SprintWorkSessionRoster'
      Remove-Item -LiteralPath $convDir, $memRoot, $rosterDir -Recurse -Force -ErrorAction SilentlyContinue

      $savedLocation = Get-Location
      $savedSettings = $global:settings
      try {
        $global:settings = $null

        Set-Location $script:atapWt
        Save-SprintWorkSession `
          -SprintN $script:sprintNumber `
          -PlanningRoot $script:planningWt `
          -ClaudeProjectsRoot $script:claudeProjectsRoot `
          -GitHubRoot $script:gitRoot `
          -Confirm:$false

        Set-Location $secondRepoRoot
        Save-SprintWorkSession `
          -SprintN $script:sprintNumber `
          -PlanningRoot $script:planningWt `
          -ClaudeProjectsRoot $script:claudeProjectsRoot `
          -GitHubRoot $script:gitRoot `
          -Confirm:$false

        $rosterPath = Join-Path $rosterDir "SprintWorkSessionRoster-$($script:sprintNumber).jsonl"
        $entries = Get-Content -LiteralPath $rosterPath | Select-Object -Last 2 | ForEach-Object { $_ | ConvertFrom-Json }
        ($entries | Measure-Object).Count | Should -Be 2

        $archivePaths = $entries | Select-Object -ExpandProperty ConversationArchivePath
        $memoryPaths  = $entries | Select-Object -ExpandProperty MemorySnapshotPath

        ($archivePaths | Select-Object -Unique | Measure-Object).Count | Should -Be 2 -Because 'two different repo worktrees must not collide on conversation-archive name'
        ($memoryPaths  | Select-Object -Unique | Measure-Object).Count | Should -Be 2 -Because 'two different repo worktrees must not collide on memory-snapshot name'

        # Both archives must actually exist on disk (no overwrite occurred).
        foreach ($p in $archivePaths) { Test-Path -LiteralPath $p | Should -BeTrue }
      } finally {
        $global:settings = $savedSettings
        Set-Location $savedLocation
        Remove-Item -Recurse -Force $secondRepoRoot, $secondSessionDir -ErrorAction SilentlyContinue
      }
    }
  }

  Context 'Task 15.191.b — complete self-verifying checkpoint bundles' {

    BeforeEach {
      $script:sidecarRoot = Join-Path $script:sessionDir 'fake-session'
      Remove-Item -LiteralPath $script:sidecarRoot -Recurse -Force -ErrorAction SilentlyContinue
      Remove-Item -LiteralPath (Join-Path $script:sessionDir 'fake-session-copy') -Recurse -Force -ErrorAction SilentlyContinue
      Remove-Item -LiteralPath (Join-Path $script:planningWt 'SprintWorkSessionConversations') -Recurse -Force -ErrorAction SilentlyContinue
      Remove-Item -LiteralPath (Join-Path $script:planningWt 'SprintWorkSessionMemorys') -Recurse -Force -ErrorAction SilentlyContinue
      Remove-Item -LiteralPath (Join-Path $script:planningWt 'SprintWorkSessionRoster') -Recurse -Force -ErrorAction SilentlyContinue
      Set-Content -LiteralPath $script:jsonlPath -Value '{"role":"user","content":"test"}' -Encoding UTF8
      $global:MockSevenZipContents = @{}
    }

    BeforeAll {
      function Invoke-SidecarCheckpoint {
        $savedLocation = Get-Location
        $savedSettings = $global:settings
        Set-Location $script:atapWt
        try {
          $global:settings = $null
          $parameters = @{
            Agent              = 'ClaudeCode'
            SessionId          = 'fake-session'
            SprintN            = $script:sprintNumber
            PlanningRoot       = $script:planningWt
            ClaudeProjectsRoot = $script:claudeProjectsRoot
            GitHubRoot         = $script:gitRoot
            Confirm            = $false
          }
          Save-SprintWorkSession @parameters
        } finally {
          $global:settings = $savedSettings
          Set-Location $savedLocation
        }
      }
    }

    It 'archives the main transcript, every exact sibling subagent transcript, and each referenced tool result' {
      $subagentsRoot = Join-Path $script:sidecarRoot 'subagents'
      $toolResultsRoot = Join-Path $script:sidecarRoot 'tool-results'
      New-Item -ItemType Directory -Path $subagentsRoot, $toolResultsRoot -Force | Out-Null
      # A genuine overflow reference is the harness-written persistedOutputPath
      # field, nested inside toolUseResult exactly as Claude Code records it.
      $mainRecord = [pscustomobject]@{
        role           = 'assistant'
        toolUseResult  = [pscustomobject]@{
          persistedOutputPath = (Join-Path $toolResultsRoot 'overflow-main.txt')
          persistedOutputSize = 149677
        }
      }
      $mainRecord | ConvertTo-Json -Compress -Depth 5 | Set-Content -LiteralPath $script:jsonlPath -Encoding UTF8
      $subagentPath = Join-Path $subagentsRoot 'agent-a1.jsonl'
      $subagentRecord = [pscustomobject]@{
        role          = 'assistant'
        toolUseResult = [pscustomobject]@{
          persistedOutputPath = (Join-Path $toolResultsRoot 'overflow-agent.txt')
          persistedOutputSize = 98304
        }
      }
      $subagentRecord | ConvertTo-Json -Compress -Depth 5 | Set-Content -LiteralPath $subagentPath -Encoding UTF8
      Set-Content -LiteralPath (Join-Path $toolResultsRoot 'overflow-main.txt') -Value 'main overflow' -Encoding UTF8
      Set-Content -LiteralPath (Join-Path $toolResultsRoot 'overflow-agent.txt') -Value 'agent overflow' -Encoding UTF8

      $expectedBytes = @(
        $script:jsonlPath
        $subagentPath
        (Join-Path $toolResultsRoot 'overflow-main.txt')
        (Join-Path $toolResultsRoot 'overflow-agent.txt')
      ) | Get-Item | Measure-Object -Property Length -Sum | Select-Object -ExpandProperty Sum
      $entry = Invoke-SidecarCheckpoint

      $entry.ConversationArchiveCreated | Should -BeTrue
      $entry.ConversationFileCount | Should -Be 4
      $entry.ConversationArchiveEntryCount | Should -Be 5
      $entry.ConversationByteCount | Should -Be $expectedBytes
      $entry.ConversationArchiveSha256 | Should -Match '^[0-9A-F]{64}$'
      $entry.MemoryArchiveSha256 | Should -Match '^[0-9A-F]{64}$'
    }

    It 'captures a concurrently open sibling subagent transcript through a shared-read handle' {
      $subagentsRoot = Join-Path $script:sidecarRoot 'subagents'
      New-Item -ItemType Directory -Path $subagentsRoot -Force | Out-Null
      $subagentPath = Join-Path $subagentsRoot 'agent-concurrent.jsonl'
      Set-Content -LiteralPath $subagentPath -Value '{"role":"assistant","content":"active"}' -Encoding UTF8
      $stream = [IO.File]::Open($subagentPath, [IO.FileMode]::Open, [IO.FileAccess]::ReadWrite, [IO.FileShare]::ReadWrite)
      try {
        $entry = Invoke-SidecarCheckpoint
      } finally {
        $stream.Dispose()
      }

      $entry.ConversationArchiveCreated | Should -BeTrue
      $entry.ConversationFileCount | Should -Be 2
      $expectedBytes = (Get-Item -LiteralPath $script:jsonlPath).Length + (Get-Item -LiteralPath $subagentPath).Length
      $entry.ConversationByteCount | Should -Be $expectedBytes
    }

    It 'rejects a truncated sibling transcript and publishes no final archive' {
      $subagentsRoot = Join-Path $script:sidecarRoot 'subagents'
      New-Item -ItemType Directory -Path $subagentsRoot -Force | Out-Null
      Set-Content -LiteralPath (Join-Path $subagentsRoot 'agent-truncated.jsonl') -Value '{"role":' -Encoding UTF8

      { Invoke-SidecarCheckpoint } | Should -Throw -ExpectedMessage '*Incomplete or invalid JSONL*'
      @(Get-ChildItem -LiteralPath (Join-Path $script:planningWt 'SprintWorkSessionConversations') -Filter '*.7z' -File -ErrorAction SilentlyContinue).Count | Should -Be 0
    }

    It 'rejects a renamed referenced tool result as a dangling reference' {
      $toolResultsRoot = Join-Path $script:sidecarRoot 'tool-results'
      New-Item -ItemType Directory -Path $toolResultsRoot -Force | Out-Null
      [pscustomobject]@{
        role          = 'assistant'
        toolUseResult = [pscustomobject]@{
          persistedOutputPath = (Join-Path $toolResultsRoot 'original.txt')
          persistedOutputSize = 4096
        }
      } | ConvertTo-Json -Compress -Depth 5 | Set-Content -LiteralPath $script:jsonlPath -Encoding UTF8
      Set-Content -LiteralPath (Join-Path $toolResultsRoot 'renamed.txt') -Value 'renamed' -Encoding UTF8

      { Invoke-SidecarCheckpoint } | Should -Throw -ExpectedMessage '*Dangling overflow tool-result reference*original.txt*'
    }

    It 'ignores a tool-results path that appears only as transcript text' {
      # SC-0328: running this module's own Pester suite writes the dangling-reference
      # failure message -- naming a synthetic fixture's original.txt -- into the
      # session transcript. Transcripts are append-only, so a text match made every
      # later checkpoint for that session fail closed on a file that never existed.
      $toolResultsRoot = Join-Path $script:sidecarRoot 'tool-results'
      New-Item -ItemType Directory -Path $toolResultsRoot -Force | Out-Null
      $quotedFailure = "Dangling overflow tool-result reference 'original.txt'; expected exact file 'C:\fixture\ssws-test-1\fake-session\tool-results\original.txt'."
      @(
        ([pscustomobject]@{ role = 'assistant'; content = $quotedFailure }),
        # The literal field name quoted inside a string value must not count either.
        ([pscustomobject]@{ role = 'user'; content = 'the harness writes {"persistedOutputPath":"C:\fixture\tool-results\quoted.txt"} for overflow' }),
        ([pscustomobject]@{ role = 'user'; toolUse = [pscustomobject]@{ command = "grep -n 'tool-results[\\/]ghost.txt' transcript.jsonl" } })
      ) | ForEach-Object { $_ | ConvertTo-Json -Compress -Depth 5 } |
        Set-Content -LiteralPath $script:jsonlPath -Encoding UTF8

      $entry = Invoke-SidecarCheckpoint

      $entry.ConversationArchiveCreated | Should -BeTrue
      $entry.ConversationFileCount | Should -Be 1 -Because 'no overflow sidecar is genuinely referenced'
    }

    It 'ignores a subagent persistedOutputPath that belongs to another session' {
      # A replayed or fixture transcript can carry a structurally valid reference
      # into a tool-results directory this checkpoint has no claim on.
      $subagentsRoot = Join-Path $script:sidecarRoot 'subagents'
      $toolResultsRoot = Join-Path $script:sidecarRoot 'tool-results'
      New-Item -ItemType Directory -Path $subagentsRoot, $toolResultsRoot -Force | Out-Null
      [pscustomobject]@{
        role          = 'assistant'
        toolUseResult = [pscustomobject]@{
          persistedOutputPath = (Join-Path $script:sessionDir 'other-session\tool-results\foreign.txt')
          persistedOutputSize = 2048
        }
      } | ConvertTo-Json -Compress -Depth 5 |
        Set-Content -LiteralPath (Join-Path $subagentsRoot 'agent-foreign.jsonl') -Encoding UTF8

      $entry = Invoke-SidecarCheckpoint

      $entry.ConversationArchiveCreated | Should -BeTrue
      $entry.ConversationFileCount | Should -Be 2 -Because 'only the two transcripts belong to this bundle'
    }

    It 'still rejects a dangling reference carried by a subagent transcript' {
      $subagentsRoot = Join-Path $script:sidecarRoot 'subagents'
      $toolResultsRoot = Join-Path $script:sidecarRoot 'tool-results'
      New-Item -ItemType Directory -Path $subagentsRoot, $toolResultsRoot -Force | Out-Null
      [pscustomobject]@{
        role          = 'assistant'
        toolUseResult = [pscustomobject]@{
          persistedOutputPath = (Join-Path $toolResultsRoot 'agent-missing.txt')
          persistedOutputSize = 512
        }
      } | ConvertTo-Json -Compress -Depth 5 |
        Set-Content -LiteralPath (Join-Path $subagentsRoot 'agent-dangling.jsonl') -Encoding UTF8

      { Invoke-SidecarCheckpoint } | Should -Throw -ExpectedMessage '*Dangling overflow tool-result reference*agent-missing.txt*'
    }

    It 'ignores absent and close-variant sidecar directories instead of guessing' {
      $closeVariantRoot = Join-Path $script:sessionDir 'fake-session-copy\subagents'
      $singularRoot = Join-Path $script:sidecarRoot 'subagent'
      New-Item -ItemType Directory -Path $closeVariantRoot, $singularRoot -Force | Out-Null
      Set-Content -LiteralPath (Join-Path $closeVariantRoot 'agent-wrong.jsonl') -Value '{"role":' -Encoding UTF8
      Set-Content -LiteralPath (Join-Path $singularRoot 'agent-wrong.jsonl') -Value '{"role":' -Encoding UTF8

      $entry = Invoke-SidecarCheckpoint

      $entry.ConversationArchiveCreated | Should -BeTrue
      $entry.ConversationFileCount | Should -Be 1
    }

    It 'makes a failed dangling-reference retry idempotent once the exact sidecar arrives' {
      $toolResultsRoot = Join-Path $script:sidecarRoot 'tool-results'
      New-Item -ItemType Directory -Path $toolResultsRoot -Force | Out-Null
      [pscustomobject]@{
        role          = 'assistant'
        toolUseResult = [pscustomobject]@{
          persistedOutputPath = (Join-Path $toolResultsRoot 'retry.txt')
          persistedOutputSize = 1024
        }
      } | ConvertTo-Json -Compress -Depth 5 | Set-Content -LiteralPath $script:jsonlPath -Encoding UTF8

      { Invoke-SidecarCheckpoint } | Should -Throw
      Set-Content -LiteralPath (Join-Path $toolResultsRoot 'retry.txt') -Value 'arrived' -Encoding UTF8
      $entry = Invoke-SidecarCheckpoint

      $entry.ConversationArchiveCreated | Should -BeTrue
      $entry.ConversationFileCount | Should -Be 2
      @(Get-ChildItem -LiteralPath (Join-Path $script:planningWt 'SprintWorkSessionConversations') -Filter '*.pending' -File -ErrorAction SilentlyContinue).Count | Should -Be 0
      @(Get-ChildItem -LiteralPath (Join-Path $script:planningWt 'SprintWorkSessionConversations') -Filter '*.7z' -File -ErrorAction SilentlyContinue).Count | Should -Be 1
    }
  }
}
