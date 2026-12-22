BeforeAll {
  . "$PSScriptRoot\PlanningSessionTestHelpers.ps1"
  $script:ModuleRoot = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
  Get-ChildItem -LiteralPath "$script:ModuleRoot\private" -Filter '*.ps1' | ForEach-Object { . $_.FullName }
  # Always pass -PlanningRoot to this copy: without it, it finds the real _Planning folder from its own path.
  . "$script:ModuleRoot\public\Start-PlanningSession.ps1"

  # Give every call in this file its own lock name, so that a test run never holds up real use.
  $script:LockSource = "$script:ModuleRoot\private\Enter-ScopeCreepLock.ps1"
  $script:LockName = "Global\ATAP-Test-$([guid]::NewGuid().ToString('N'))"
  $global:PSDefaultParameterValues['Enter-ScopeCreepLock:Name'] = $script:LockName

  function New-StartCopy {
    param([string]$InboxText)
    $root = Join-Path $TestDrive ([guid]::NewGuid().ToString('N')) '_Planning-wt-2-Sprint-0002-work-items'
    New-Item -ItemType Directory -Path $root | Out-Null
    New-PlanningCopy -Root $root -InboxText $InboxText
    git -C $root branch -M 2-Sprint-0002-work-items
    return $root
  }
  function Get-SessionText {
    param([string]$Root)
    [System.IO.File]::ReadAllText((Join-Path (Split-Path $Root) '_Planning-ws-20261221\ReplanningNotebooks\2026-12-21-Session.md')).Replace("`r`n", "`n")
  }
}

AfterAll { $global:PSDefaultParameterValues.Remove('Enter-ScopeCreepLock:Name') }

Describe 'Start-PlanningSession' -Tag 'Unit' {
  It 'copies the whole description, including <Case>, with <Name> line ends' -ForEach @(
    foreach ($ending in @{ Name = 'LF'; NewLine = "`n" }, @{ Name = 'CRLF'; NewLine = "`r`n" }) {
      @{ Case = 'opening lines without a letter n'; Text = "Bill:`nMove it all.`nThen continue."; Name = $ending.Name; NewLine = $ending.NewLine }
      @{ Case = 'blank lines and deeper indentation'; Text = "First.`n`n  - point`n`nLast."; Name = $ending.Name; NewLine = $ending.NewLine }
    }
  ) {
    $inbox = "# Inbox`n`n## SC-0001`n- **Title**: One`n- **Status**: Inbox`n- **Description**: >`n" +
      (($Text -split "`n" | ForEach-Object { if ($_) { "  $_" } else { '' } }) -join "`n") + "`n`n## SC-0002`n- **Title**: Two`n- **Status**: Inbox`n- **Description**: >`n  Other`n"
    $root = New-StartCopy $inbox.Replace("`n", $NewLine)
    Start-PlanningSession -PlanningRoot $root -SessionDate '2026-12-21' -SkipGitHub -SkipVSCode -Confirm:$false
    (Get-SessionText $root).Contains(">`n> $Text`n`n**Decision**:") | Should -BeTrue
  }

  It 'ends a description at a heading with an old-style ID' {
    $root = New-StartCopy "# Inbox`n`n## SC-0001`n- **Title**: One`n- **Status**: Inbox`n- **Description**: >`n  Text`n`n## SC-ACE-001`n- **Title**: Old`n- **Status**: Adopted`n"
    Start-PlanningSession -PlanningRoot $root -SessionDate '2026-12-21' -SkipGitHub -SkipVSCode -Confirm:$false
    (Get-SessionText $root).Contains(">`n> Text`n`n**Decision**:") | Should -BeTrue
  }

  It 'keeps an empty field empty' {
    $root = New-StartCopy "# Inbox`n`n## SC-0001`n- **Title**: One`n- **Context**:`n- **Status**: Inbox`n- **Description**: >`n  Text`n"
    Start-PlanningSession -PlanningRoot $root -SessionDate '2026-12-21' -SkipGitHub -SkipVSCode -Confirm:$false
    Get-SessionText $root | Should -Match '(?m)^> \*\*Context\*\*: $'
  }

  It 'waits for a save in progress, and holds the lock only while it reads' {
    $root = New-StartCopy "# Inbox`n`n## SC-0001`n- **Title**: One`n- **Status**: Inbox`n- **Description**: >`n  Text`n"
    # The first slow step after reading. It reports whether another thread can take the lock.
    $script:DuringIssue = @()
    function gh {
      $script:DuringIssue += Start-ThreadJob -ArgumentList $script:LockSource, $script:LockName -ScriptBlock {
        param($Source, $LockName)
        . $Source
        try { $other = Enter-ScopeCreepLock -Name $LockName -TimeoutSeconds 1; $other.ReleaseMutex(); $other.Dispose(); 'free' } catch { 'held' }
      } | Receive-Job -Wait -AutoRemoveJob
      'https://example.invalid/issues/1'
    }

    $inbox = "$root\ScopeCreepManagement\ScopeCreep-Inbox.md"
    $job = Start-ThreadJob -ArgumentList $script:LockSource, $script:LockName, $inbox -ScriptBlock {
      param($Source, $LockName, $Path)
      . $Source
      $lock = Enter-ScopeCreepLock -Name $LockName
      [System.IO.File]::Move($Path, "$Path.away")
      Start-Sleep -Seconds 4
      [System.IO.File]::Move("$Path.away", $Path)
      $lock.ReleaseMutex(); $lock.Dispose()
    }
    $clock = [System.Diagnostics.Stopwatch]::StartNew()
    while (-not [System.IO.File]::Exists("$inbox.away")) {
      if ($clock.Elapsed.TotalSeconds -gt 40) { throw 'The other caller did not start.' }
      Start-Sleep -Milliseconds 20
    }
    try {
      Start-PlanningSession -PlanningRoot $root -SessionDate '2026-12-21' -GhRepo 'example/none' -SkipVSCode -Confirm:$false
    } finally { $job | Receive-Job -Wait -AutoRemoveJob }

    Get-SessionText $root | Should -BeLike '*### SC-0001*'
    $script:DuringIssue | Should -Be @('free')
  }

  It 'waits for a save that begins after the folder was found' {
    $root = New-StartCopy "# Inbox`n`n## SC-0001`n- **Title**: One`n- **Status**: Inbox`n- **Description**: >`n  Text`n"
    $inbox = "$root\ScopeCreepManagement\ScopeCreep-Inbox.md"
    $realGit = (Get-Command git -CommandType Application | Select-Object -First 1).Source
    $script:SaveJob = $null
    # The first Git step starts the save and returns when the inbox is away.
    function git {
      if (-not $script:SaveJob) {
        $script:SaveJob = Start-ThreadJob -ArgumentList $script:LockSource, $script:LockName, $inbox -ScriptBlock {
          param($Source, $LockName, $Path)
          . $Source
          $lock = Enter-ScopeCreepLock -Name $LockName
          [System.IO.File]::Move($Path, "$Path.away")
          Start-Sleep -Seconds 4
          [System.IO.File]::Move("$Path.away", $Path)
          $lock.ReleaseMutex(); $lock.Dispose()
        }
        $clock = [System.Diagnostics.Stopwatch]::StartNew()
        while (-not [System.IO.File]::Exists("$inbox.away")) {
          if ($clock.Elapsed.TotalSeconds -gt 40) { throw 'The other caller did not start.' }
          Start-Sleep -Milliseconds 20
        }
      }
      & $realGit @args
    }
    try {
      Start-PlanningSession -PlanningRoot $root -SessionDate '2026-12-21' -SkipGitHub -SkipVSCode -Confirm:$false
    } finally { $script:SaveJob | Receive-Job -Wait -AutoRemoveJob }
    Get-SessionText $root | Should -BeLike '*### SC-0001*'
  }
  Context 'when the inbox is not found' {
    BeforeAll {
      # Stand-ins that record every call. Start-PlanningSession catches some errors, so throwing is not enough.
      function global:git { $global:PlanningTestCalls += "git $args" }
      function global:gh { $global:PlanningTestCalls += "gh $args" }
      function global:code { $global:PlanningTestCalls += "code $args" }

      $script:InstallRoot = Join-Path $TestDrive 'Installed'
      Import-Module (New-InstalledModule "$script:InstallRoot\Modules" $script:LockName) -Force
    }
    BeforeEach { $global:PlanningTestCalls = @() }
    AfterAll {
      Remove-Module PlanningSessionUnderTest -ErrorAction SilentlyContinue
      Remove-Item Function:\git, Function:\gh, Function:\code -ErrorAction SilentlyContinue
      Remove-Variable PlanningTestCalls -Scope Global -ErrorAction SilentlyContinue
    }

    It 'stops before it creates anything in an installed module, with <Name>' -ForEach @(
      @{ Name = 'no switches'; Options = @{} }
      @{ Name = 'IncludeDeferred, SkipGitHub and SkipVSCode'; Options = @{ IncludeDeferred = $true; SkipGitHub = $true; SkipVSCode = $true } }
    ) {
      $before = (Get-ChildItem -LiteralPath $script:InstallRoot -Recurse -Force).FullName
      Push-Location -LiteralPath $script:InstallRoot
      try {
        { PlanningSessionUnderTest\Start-PlanningSession -SessionDate '2026-12-21' -Confirm:$false @Options } | Should -Throw '*could not resolve any _Planning worktree*'
      } finally { Pop-Location }
      $global:PlanningTestCalls | Should -BeNullOrEmpty
      (Get-ChildItem -LiteralPath $script:InstallRoot -Recurse -Force).FullName | Should -Be $before
    }

    It 'stops before it creates anything in a _Planning folder without an inbox' {
      $root = Join-Path $TestDrive 'NoInbox\_Planning'
      New-Item -ItemType Directory -Path $root | Out-Null
        $before = (Get-ChildItem -LiteralPath (Split-Path $root) -Recurse -Force).FullName
      { Start-PlanningSession -PlanningRoot $root -SessionDate '2026-12-21' -Confirm:$false } | Should -Throw "*'$root' does not contain*"
      $global:PlanningTestCalls | Should -BeNullOrEmpty
      (Get-ChildItem -LiteralPath (Split-Path $root) -Recurse -Force).FullName | Should -Be $before
    }

    It 'stops before it creates anything when the inbox <Case>' -ForEach @(
      @{ Case = 'has no bytes'; Bytes = [byte[]]@() }
      @{ Case = 'holds only a byte-order mark'; Bytes = [byte[]](0xEF, 0xBB, 0xBF) }
      @{ Case = 'holds only blank lines'; Bytes = [byte[]](13, 10, 32, 10) }
    ) {
      $root = Join-Path $TestDrive ([guid]::NewGuid().ToString('N')) '_Planning-wt-2-Sprint-0002-work-items'
      New-Item -ItemType Directory -Path "$root\ScopeCreepManagement" | Out-Null
      [System.IO.File]::WriteAllBytes("$root\ScopeCreepManagement\ScopeCreep-Inbox.md", $Bytes)
      $before = (Get-ChildItem -LiteralPath (Split-Path $root) -Recurse -Force).FullName
      { Start-PlanningSession -PlanningRoot $root -SessionDate '2026-12-21' -Confirm:$false } | Should -Throw "*nothing was created*ScopeCreep-Inbox.md' is empty*"
      $global:PlanningTestCalls | Should -BeNullOrEmpty
      (Get-ChildItem -LiteralPath (Split-Path $root) -Recurse -Force).FullName | Should -Be $before
    }

    It 'stops before it creates anything when only the stable _Planning folder exists' {
      $root = Join-Path $TestDrive 'Stable\_Planning'
      New-Item -ItemType Directory -Path "$root\ScopeCreepManagement" | Out-Null
      [System.IO.File]::WriteAllText("$root\ScopeCreepManagement\ScopeCreep-Inbox.md", "# Inbox`n")
      { Start-PlanningSession -PlanningRoot $root -SessionDate '2026-12-21' -Confirm:$false } | Should -Throw "*nothing was created*no sprint _Planning worktree was found, only '$root'*"
      $global:PlanningTestCalls | Should -BeNullOrEmpty
    }
  }

  It 'reads an empty deferred list as no items' {
    $root = New-StartCopy "# Inbox`n`n## SC-0001`n- **Title**: One`n- **Status**: Inbox`n- **Description**: >`n  Text`n"
    [System.IO.File]::WriteAllBytes("$root\ScopeCreepManagement\ScopeCreep-Deferred.md", [byte[]]@())
    git -C $root commit --quiet -a -m 'empty list'
    Start-PlanningSession -PlanningRoot $root -SessionDate '2026-12-21' -IncludeDeferred -SkipGitHub -SkipVSCode -Confirm:$false
    Get-SessionText $root | Should -BeLike '*### SC-0001*'
  }

  It 'creates nothing when the inbox is gone after the first check' {
    $root = New-StartCopy "# Inbox`n"
    $realGit = (Get-Command git -CommandType Application | Select-Object -First 1).Source
    $script:GhCalls = 0
    function gh { $script:GhCalls++ }
    # Something removes the inbox while Git is asked for the branch.
    function git {
      if ($args -contains 'symbolic-ref') { Remove-Item -LiteralPath "$root\ScopeCreepManagement\ScopeCreep-Inbox.md" }
      & $realGit @args
    }
    { Start-PlanningSession -PlanningRoot $root -SessionDate '2026-12-21' -GhRepo 'example/none' -SkipVSCode -Confirm:$false } | Should -Throw '*was not found in the folder*'
    $script:GhCalls | Should -Be 0
    Join-Path (Split-Path $root) '_Planning-ws-20261221' | Should -Not -Exist
    & $realGit -C $root branch --list 'planning/*' | Should -BeNullOrEmpty
  }

  It 'creates nothing when the lock cannot be had' {
    $root = New-StartCopy "# Inbox`n"
    function gh { throw 'gh must not be called' }
    function Enter-ScopeCreepLock { throw 'Another process has been updating the scope-creep inbox.' }
    { Start-PlanningSession -PlanningRoot $root -SessionDate '2026-12-21' -GhRepo 'example/none' -SkipVSCode -Confirm:$false } | Should -Throw '*Another process*'
    Join-Path (Split-Path $root) '_Planning-ws-20261221' | Should -Not -Exist
  }
}
