BeforeAll {
  . "$PSScriptRoot\PlanningSessionTestHelpers.ps1"
  $script:ModuleRoot = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
  Get-ChildItem -LiteralPath "$script:ModuleRoot\private" -Filter '*.ps1' | ForEach-Object { . $_.FullName }

  # Give every call in this file its own lock name, so that a test run never holds up real use.
  $script:LockSource = "$script:ModuleRoot\private\Enter-ScopeCreepLock.ps1"
  $script:LockName = "Global\ATAP-Test-$([guid]::NewGuid().ToString('N'))"
  $global:PSDefaultParameterValues['Enter-ScopeCreepLock:Name'] = $script:LockName

  # Start-PlanningSession works on the repository two folders above itself.
  function New-StartCopy {
    param([string]$InboxText)
    $root = Join-Path $TestDrive ([guid]::NewGuid().ToString('N')) '_Planning'
    New-Item -ItemType Directory -Path $root | Out-Null
    New-PlanningCopy -Root $root -InboxText $InboxText
    New-Item -ItemType Directory -Path "$root\Powershell\Public" | Out-Null
    Copy-Item -LiteralPath "$script:ModuleRoot\public\Start-PlanningSession.ps1" -Destination "$root\Powershell\Public"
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
    . "$root\Powershell\Public\Start-PlanningSession.ps1"
    Start-PlanningSession -SessionDate '2026-12-21' -SkipGitHub -SkipVSCode -Confirm:$false
    (Get-SessionText $root).Contains(">`n> $Text`n`n**Decision**:") | Should -BeTrue
  }

  It 'ends a description at a heading with an old-style ID' {
    $root = New-StartCopy "# Inbox`n`n## SC-0001`n- **Title**: One`n- **Status**: Inbox`n- **Description**: >`n  Text`n`n## SC-ACE-001`n- **Title**: Old`n- **Status**: Adopted`n"
    . "$root\Powershell\Public\Start-PlanningSession.ps1"
    Start-PlanningSession -SessionDate '2026-12-21' -SkipGitHub -SkipVSCode -Confirm:$false
    (Get-SessionText $root).Contains(">`n> Text`n`n**Decision**:") | Should -BeTrue
  }

  It 'keeps an empty field empty' {
    $root = New-StartCopy "# Inbox`n`n## SC-0001`n- **Title**: One`n- **Context**:`n- **Status**: Inbox`n- **Description**: >`n  Text`n"
    . "$root\Powershell\Public\Start-PlanningSession.ps1"
    Start-PlanningSession -SessionDate '2026-12-21' -SkipGitHub -SkipVSCode -Confirm:$false
    Get-SessionText $root | Should -Match '(?m)^> \*\*Context\*\*: $'
  }

  It 'waits for a save in progress, and holds the lock only while it reads' {
    $root = New-StartCopy "# Inbox`n`n## SC-0001`n- **Title**: One`n- **Status**: Inbox`n- **Description**: >`n  Text`n"
    . "$root\Powershell\Public\Start-PlanningSession.ps1"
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
      Start-PlanningSession -SessionDate '2026-12-21' -GhRepo 'example/none' -SkipVSCode -Confirm:$false
    } finally { $job | Receive-Job -Wait -AutoRemoveJob }

    Get-SessionText $root | Should -BeLike '*### SC-0001*'
    $script:DuringIssue | Should -Be @('free')
  }

  Context 'when the inbox is not found' {
    BeforeAll {
      # Stand-ins that record every call. Start-PlanningSession catches some errors, so throwing is not enough.
      function global:git { $global:PlanningTestCalls += "git $args" }
      function global:gh { $global:PlanningTestCalls += "gh $args" }
      function global:code { $global:PlanningTestCalls += "code $args" }

      # The packaged module is one .psm1 with every function, in <Modules>\<name>\<version>.
      $script:InstallRoot = Join-Path $TestDrive 'Installed'
      $script:InstalledFolder = Join-Path $script:InstallRoot 'Modules\PlanningSessionUnderTest\0.0.1'
      New-Item -ItemType Directory -Path $script:InstalledFolder | Out-Null
      $functions = Get-ChildItem -Path "$script:ModuleRoot\private\*.ps1", "$script:ModuleRoot\public\*.ps1" | ForEach-Object { [System.IO.File]::ReadAllText($_.FullName) }
      $stub = 'function Get-PVal { param($ParameterName, $originalPSBoundParameters, $dottedPath, $DefaultValue) $DefaultValue }'
      [System.IO.File]::WriteAllText("$script:InstalledFolder\PlanningSessionUnderTest.psm1", ((@($stub) + $functions) -join "`n"))
      Import-Module "$script:InstalledFolder\PlanningSessionUnderTest.psm1" -Force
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
      $failure = { PlanningSessionUnderTest\Start-PlanningSession -SessionDate '2026-12-21' -Confirm:$false @Options } | Should -Throw -PassThru
      $failure.Exception.Message | Should -BeLike "*not found in the folder '$script:InstallRoot\Modules'*from the installed module is not supported yet.*"
      $global:PlanningTestCalls | Should -BeNullOrEmpty
      (Get-ChildItem -LiteralPath $script:InstallRoot -Recurse -Force).FullName | Should -Be $before
    }

    It 'stops before it creates anything in a _Planning folder without an inbox' {
      $root = Join-Path $TestDrive 'NoInbox\_Planning'
      New-Item -ItemType Directory -Path "$root\Powershell\Public" | Out-Null
      Copy-Item -LiteralPath "$script:ModuleRoot\public\Start-PlanningSession.ps1" -Destination "$root\Powershell\Public"
      . "$root\Powershell\Public\Start-PlanningSession.ps1"
      $before = (Get-ChildItem -LiteralPath (Split-Path $root) -Recurse -Force).FullName
      { Start-PlanningSession -SessionDate '2026-12-21' -Confirm:$false } | Should -Throw "*not found in the folder '$root'*"
      $global:PlanningTestCalls | Should -BeNullOrEmpty
      (Get-ChildItem -LiteralPath (Split-Path $root) -Recurse -Force).FullName | Should -Be $before
    }
  }

  It 'creates nothing when the inbox is gone after main has been pulled' {
    $root = New-StartCopy "# Inbox`n"
    . "$root\Powershell\Public\Start-PlanningSession.ps1"
    $realGit = (Get-Command git -CommandType Application | Select-Object -First 1).Source
    $script:GhCalls = 0
    function gh { $script:GhCalls++ }
    # The first Git step stands in for a pull that brings in a main without the inbox.
    function git {
      if ($args -contains 'symbolic-ref') { Remove-Item -LiteralPath "$root\ScopeCreepManagement\ScopeCreep-Inbox.md" }
      & $realGit @args
    }
    { Start-PlanningSession -SessionDate '2026-12-21' -GhRepo 'example/none' -SkipVSCode -Confirm:$false } | Should -Throw '*was not found in the folder*'
    $script:GhCalls | Should -Be 0
    Join-Path (Split-Path $root) '_Planning-ws-20261221' | Should -Not -Exist
    & $realGit -C $root branch --list 'planning/*' | Should -BeNullOrEmpty
  }

  It 'creates nothing when the lock cannot be had' {
    $root = New-StartCopy "# Inbox`n"
    . "$root\Powershell\Public\Start-PlanningSession.ps1"
    function gh { throw 'gh must not be called' }
    function Enter-ScopeCreepLock { throw 'Another process has been updating the scope-creep inbox.' }
    { Start-PlanningSession -SessionDate '2026-12-21' -GhRepo 'example/none' -SkipVSCode -Confirm:$false } | Should -Throw '*Another process*'
    Join-Path (Split-Path $root) '_Planning-ws-20261221' | Should -Not -Exist
  }
}
