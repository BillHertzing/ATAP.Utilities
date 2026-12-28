# Whole sessions with the module as it is packaged, on temporary repositories. Git is real; gh is a stand-in.
BeforeAll {
  . "$PSScriptRoot\PlanningSessionTestHelpers.ps1"

  # The setting of a normal session. With 'Stop', as a test runner can have it, a write that fails unnoticed
  # in real use would stop here, and the tests would not see the difference.
  $script:ErrorSetting = $global:ErrorActionPreference
  $global:ErrorActionPreference = 'Continue'

  # Its own lock name, so that a test run never holds up real use.
  $script:Sprint = '2-Sprint-0002-work-items'
  $global:SessionTest = @{ LockName = "Global\ATAP-Test-$([guid]::NewGuid().ToString('N'))"; LockSource = "$PSScriptRoot\..\..\private\Enter-ScopeCreepLock.ps1"; RealGit = (Get-Command git -CommandType Application | Select-Object -First 1).Source }

  # Real Git, except that a command line that matches Fail fails without running, and that Before runs once,
  # just before the first command line that matches it.
  function global:git {
    $line = "$args"
    $global:SessionTest.Git += $line
    if ($global:SessionTest.Fail -and $line -match $global:SessionTest.Fail) { $global:LASTEXITCODE = 1; return 'simulated failure' }
    if ($global:SessionTest.Before -and $line -match $global:SessionTest.Before.Match) {
      $action = $global:SessionTest.Before.Run
      $global:SessionTest.Before = $null
      & $action | Out-Null
    }
    if ($line -like '* add -A') { $global:SessionTest.LockDuringAdd = Get-LockState }
    & $global:SessionTest.RealGit @args
  }
  # Whether another caller could take the lock now.
  function global:Get-LockState {
    Start-ThreadJob -ArgumentList $global:SessionTest.LockSource, $global:SessionTest.LockName -ScriptBlock {
      param($Source, $LockName)
      . $Source
      try { $other = Enter-ScopeCreepLock -Name $LockName -TimeoutSeconds 1; $other.ReleaseMutex(); $other.Dispose(); 'free' } catch { 'held' }
    } | Receive-Job -Wait -AutoRemoveJob
  }
  function global:gh {
    $line = "$args"
    $global:SessionTest.Gh += [pscustomobject]@{ Line = $line; Folder = (Get-Location).Path }
    if ($global:SessionTest.Fail -and "gh $line" -match $global:SessionTest.Fail) { $global:LASTEXITCODE = 1; return 'simulated failure' }
    $global:LASTEXITCODE = 0
    if ($line -like 'repo view*') { return 'example/none' }
    if ($line -like 'issue create*') { return 'https://example.invalid/issues/7' }
  }
  function global:Assert-LockFilesClean { param($RepoPath, [switch]$ThrowOnFailure) if ($global:SessionTest.LockFilesDirty) { throw 'lock files are dirty' } }

  Import-Module (New-InstalledModule (Join-Path $TestDrive 'Modules') $global:SessionTest.LockName) -Force

  # As in real use: a stable _Planning folder on main, a sprint worktree of it on its own branch, and an origin.
  function New-Repository {
    $repos = Join-Path $TestDrive ([guid]::NewGuid().ToString('N'))
    $stable = "$repos\_Planning"
    $root = "$repos\_Planning-wt-2-Sprint-0002-work-items"
    New-Item -ItemType Directory -Path $stable, "$repos\Other", "$repos\Elsewhere" | Out-Null
    [System.IO.File]::WriteAllText("$stable\Notes.md", "one`ntwo`n")
    [System.IO.File]::WriteAllText("$stable\Board.md", "board`n")
    [System.IO.File]::WriteAllText("$stable\.gitignore", "*.log`n")
    $items = 1..9 | ForEach-Object { "## SC-000$_`n- **Title**: Idea $_`n- **Status**: Inbox`n- **Description**: >`n  Text`n`n" }
    New-PlanningCopy -Root $stable -InboxText ("# Inbox`n`n" + (-join $items))
    $real = $global:SessionTest.RealGit
    & $real -C $stable branch -M main
    & $real init --quiet --bare "$repos\origin.git"
    & $real -C $stable remote add origin "$repos\origin.git"
    & $real -C $stable worktree add --quiet $root -b $script:Sprint 2>&1 | Out-Null
    & $real -C $stable push --quiet origin main $script:Sprint 2>&1 | Out-Null
    & $real -C $stable symbolic-ref refs/remotes/origin/HEAD refs/remotes/origin/main
    Set-Content -LiteralPath "$repos\Overview.Sprint.0002.code-workspace" -Value '{"folders":[{"path":"_Planning-wt-2-Sprint-0002-work-items"}]}'
    foreach ($name in 'Gh', 'Git') { $global:SessionTest.$name = @() }
    foreach ($name in 'Fail', 'Before', 'LockFilesDirty') { $global:SessionTest.$name = $null }
    return $repos
  }
  # Starts a session and marks SC-0001 as adopted.
  function Start-TestSession {
    param([string]$Repos)
    Push-Location -LiteralPath "$Repos\Other"
    try { PlanningSessionUnderTest\Start-PlanningSession -SessionDate '2026-12-21' -SkipVSCode -Confirm:$false } finally { Pop-Location }
    $file = (Get-ChildItem "$Repos\_Planning-ws-*\ReplanningNotebooks\*-Session.md" | Sort-Object LastWriteTime | Select-Object -Last 1).FullName
    [System.IO.File]::WriteAllText($file, [regex]::new('\[ \] Adopt').Replace([System.IO.File]::ReadAllText($file), '[x] Adopt', 1))
    return $file
  }
  function Complete-FromElsewhere {
    param([string]$Repos, [string]$File, [hashtable]$Options = @{})
    Push-Location -LiteralPath "$Repos\Elsewhere"
    try { PlanningSessionUnderTest\Complete-PlanningSession -SessionFile $File -Confirm:$false @Options } finally { Pop-Location }
  }
  function Invoke-RealGit { & $global:SessionTest.RealGit @args 2>&1 }
  # Everything in the sprint worktree that a stopped run must leave alone: commit, index, status, stash and file contents.
  function Get-SprintState {
    param([string]$Root)
    @(
      Invoke-RealGit -C $Root rev-parse HEAD
      Invoke-RealGit -C $Root branch --show-current
      Invoke-RealGit -C $Root ls-files --stage
      Invoke-RealGit -C $Root status --porcelain --untracked-files=all --ignored
      Invoke-RealGit -C $Root stash list
      Get-ChildItem -LiteralPath $Root -Recurse -File -Force | Where-Object Name -NE '.git' | ForEach-Object { "$($_.FullName) $((Get-FileHash -LiteralPath $_.FullName).Hash)" }
    ) -join "`n"
  }
  function Save-ByOther {
    param([string]$Root, [string]$Path, [string]$Old, [string]$New, [switch]$Commit)
    $file = Join-Path $Root $Path
    $text = [System.IO.File]::ReadAllText($file)
    if (-not $text.Contains($Old)) { throw "'$Old' is not in $Path" }
    [System.IO.File]::WriteAllText($file, $text.Replace($Old, $New))
    if ($Commit) { Invoke-RealGit -C $Root commit --quiet -m 'by another chat' -- $Path | Out-Null }
  }
  function Get-AdoptedCount {
    param([string]$Root)
    [regex]::Matches([System.IO.File]::ReadAllText("$Root\ScopeCreepManagement\ScopeCreep-Adopted.md"), '(?m)^### SC-0001 ').Count
  }
}

AfterAll {
  $global:ErrorActionPreference = $script:ErrorSetting
  Remove-Module PlanningSessionUnderTest -ErrorAction SilentlyContinue
  Remove-Item Function:\git, Function:\gh, Function:\Get-LockState, Function:\Assert-LockFilesClean -ErrorAction SilentlyContinue
  Remove-Variable SessionTest -Scope Global -ErrorAction SilentlyContinue
}

Describe 'A planning session with the installed module' -Tag 'Unit' {
  BeforeEach {
    $repos = New-Repository
    $root = "$repos\_Planning-wt-2-Sprint-0002-work-items"
    $worktree = "$repos\_Planning-ws-20261221"
    $inbox = "$root\ScopeCreepManagement\ScopeCreep-Inbox.md"
    $inboxName = 'ScopeCreepManagement\ScopeCreep-Inbox.md'
  }

  Context 'when nothing is in the way' {
    It 'changes only the sprint branch, and leaves other chats'' uncommitted files as they are' {
      # A changed file, a staged file, a staged file changed again, an untracked file and an ignored file.
      Save-ByOther $root 'Notes.md' 'one' 'one, edited'
      Save-ByOther $root 'Board.md' 'board' 'board, staged'
      Invoke-RealGit -C $root add Board.md
      Save-ByOther $root 'Board.md' 'staged' 'staged and edited again'
      [System.IO.File]::WriteAllText("$root\Draft.md", 'draft')
      [System.IO.File]::WriteAllText("$root\run.log", 'log')
      $status = Invoke-RealGit -C $root status --porcelain --ignored
      $staged = Invoke-RealGit -C $root diff --cached
      $unstaged = Invoke-RealGit -C $root diff
      $status.Count | Should -Be 4
      $main = Invoke-RealGit -C "$repos\_Planning" rev-parse HEAD
      $origin = Invoke-RealGit -C "$repos\origin.git" for-each-ref

      $file = Start-TestSession $repos
      $header = [System.IO.File]::ReadAllText($file)
      $header | Should -Match "(?m)^\| \*\*PlanningRoot\*\* \| $([regex]::Escape($root)) \|"
      $header | Should -Match "(?m)^\| \*\*StartBranch\*\* \| $script:Sprint \|"
      Complete-FromElsewhere $repos $file | Should -BeNullOrEmpty

      [System.IO.File]::ReadAllText($inbox) | Should -BeLike '*Idea 1*: Adopted*Idea 2*: Inbox*'
      Invoke-RealGit -C $root show "HEAD:$($inboxName.Replace('\', '/'))" | Should -Contain '- **Status**: Adopted'
      Invoke-RealGit -C $root status --porcelain --ignored | Should -Be $status
      Invoke-RealGit -C $root diff --cached | Should -Be $staged
      Invoke-RealGit -C $root diff | Should -Be $unstaged
      # The folder shows the merged files, not the old ones as uncommitted changes.
      $changed = Invoke-RealGit -C $root diff --name-only "origin/$script:Sprint" HEAD
      $changed.Count | Should -Be 4
      foreach ($name in $changed) { Invoke-RealGit -C $root hash-object --no-filters $name | Should -Be (Invoke-RealGit -C $root rev-parse "HEAD:$name") }
      $worktree | Should -Not -Exist
      # main and the origin are untouched, and nothing was pushed, pulled, stashed, reset or checked out
      Invoke-RealGit -C "$repos\_Planning" rev-parse HEAD | Should -Be $main
      Invoke-RealGit -C "$repos\_Planning" status --porcelain | Should -BeNullOrEmpty
      Invoke-RealGit -C "$repos\origin.git" for-each-ref | Should -Be $origin
      $global:SessionTest.Git -match ' (push|pull|fetch|stash|reset|checkout|switch|restore|clean)\b' | Should -BeNullOrEmpty
      @($global:SessionTest.Git -match ' merge --ff-only ') | Should -BeLike '* --no-autostash *'
      # GitHub: the issue only, always for the sprint worktree's repository
      ($global:SessionTest.Gh.Line -replace '(?s)^(\w+ \w+).*', '$1') | Should -Be @('repo view', 'issue create', 'repo view', 'issue close')
      @($global:SessionTest.Gh | Where-Object { $_.Folder -ne $root }).Line | Should -BeLike 'issue create*--repo example/none'
      $global:SessionTest.Gh[-1].Line | Should -Be 'issue close 7 --repo example/none'
      Invoke-RealGit -C $root branch --list 'planning/2026-12-21' | Should -Not -BeNullOrEmpty
    }

    It 'keeps commits that others made on the sprint branch in the meantime' {
      $file = Start-TestSession $repos
      Save-ByOther $root 'Notes.md' 'one' 'one, by another chat' -Commit
      Save-ByOther $root $inboxName '- **Title**: Idea 9' '- **Title**: Idea 9, amended' -Commit
      Save-ByOther $root 'Board.md' 'board' 'board, staged'
      Invoke-RealGit -C $root add Board.md
      $other = Invoke-RealGit -C $root rev-parse HEAD
      Complete-FromElsewhere $repos $file
      [System.IO.File]::ReadAllText($inbox) | Should -BeLike '*Idea 1*: Adopted*Idea 9, amended*'
      Invoke-RealGit -C $root show HEAD:Notes.md | Should -Contain 'one, by another chat'
      Invoke-RealGit -C $root log -1 --format=%P | Should -BeLike "$other *"
      Invoke-RealGit -C $root status --porcelain | Should -Be 'M  Board.md'
      $worktree | Should -Not -Exist
    }

    It 'waits for a save in progress before it adds files to Git, and frees the lock afterwards' {
      $file = Start-TestSession $repos
      Complete-FromElsewhere $repos $file
      $global:SessionTest.LockDuringAdd | Should -Be 'held'
      Get-LockState | Should -Be 'free'
    }

    It 'holds the lock during the merge into the sprint worktree' {
      $file = Start-TestSession $repos
      $global:SessionTest.Before = @{ Match = ' merge --ff-only '; Run = { $global:SessionTest.LockDuringMerge = Get-LockState } }
      Complete-FromElsewhere $repos $file
      $global:SessionTest.LockDuringMerge | Should -Be 'held'
    }

    It 'finds a session document by its name, from a folder beside _Planning' {
      $null = Start-TestSession $repos
      Complete-FromElsewhere $repos '2026-12-21-Session.md'
      [System.IO.File]::ReadAllText($inbox) | Should -BeLike '*: Adopted*'
    }

    It 'uses -PlanningRoot in both functions from a folder that leads nowhere' {
      Push-Location -LiteralPath $TestDrive
      try {
        PlanningSessionUnderTest\Start-PlanningSession -PlanningRoot $root -SessionDate '2026-12-21' -SkipVSCode -Confirm:$false
        PlanningSessionUnderTest\Complete-PlanningSession -PlanningRoot $root -SessionFile '2026-12-21-Session.md' -Confirm:$false
      } finally { Pop-Location }
      $worktree | Should -Not -Exist
    }

    It 'keeps both documents of two sessions on one day, even when the first branch is gone' {
      Complete-FromElsewhere $repos (Start-TestSession $repos)
      Invoke-RealGit -C $root branch -D 'planning/2026-12-21'
      $first = [System.IO.File]::ReadAllText("$root\ReplanningNotebooks\2026-12-21-Session.md")
      $firstAmendments = [System.IO.File]::ReadAllText("$root\ReplanningNotebooks\2026-12-21-Amendments.md")
      Complete-FromElsewhere $repos (Start-TestSession $repos)
      [System.IO.File]::ReadAllText("$root\ReplanningNotebooks\2026-12-21-Session.md") | Should -BeExactly $first
      [System.IO.File]::ReadAllText("$root\ReplanningNotebooks\2026-12-21-Amendments.md") | Should -BeExactly $firstAmendments
      (Get-ChildItem "$root\ReplanningNotebooks").Count | Should -Be 4
    }

    It 'leaves the issue alone with -SkipGitHub, and the worktree with -SkipWorktreeRemove' {
      $file = Start-TestSession $repos
      $global:SessionTest.Gh = @()
      Complete-FromElsewhere $repos $file @{ SkipGitHub = $true; SkipWorktreeRemove = $true }
      $global:SessionTest.Gh | Should -BeNullOrEmpty
      $file | Should -Exist
      [System.IO.File]::ReadAllText($inbox) | Should -BeLike '*: Adopted*'
    }

    It 'writes and sends nothing under -WhatIf' {
      $file = Start-TestSession $repos
      $global:SessionTest.Gh = @()
      $before = Get-SprintState $root
      Complete-FromElsewhere $repos $file @{ WhatIf = $true }
      $global:SessionTest.Gh | Should -BeNullOrEmpty
      Invoke-RealGit -C $worktree status --porcelain -- ScopeCreepManagement | Should -BeNullOrEmpty
      Get-SprintState $root | Should -BeExactly $before
      $worktree | Should -Exist
    }
  }

  Context 'when the merge must not happen' {
    It 'stops at <Name>, names the file, changes nothing, and finishes on a second run' -ForEach @(
      @{ Name = 'an uncommitted change to the inbox'; Named = '*ScopeCreep-Inbox.md*'; Block = { Save-ByOther $root $inboxName 'Idea 9' 'Idea 9, amended' }
        Solve = { Invoke-RealGit -C $root commit --quiet -a -m 'by another chat' } }
      @{ Name = 'a staged change to the inbox'; Named = '*ScopeCreep-Inbox.md*'; Block = { Save-ByOther $root $inboxName 'Idea 9' 'Idea 9, amended'; Invoke-RealGit -C $root add -A }
        Solve = { Invoke-RealGit -C $root commit --quiet -m 'by another chat' } }
      @{ Name = 'an uncommitted change after the sprint branch moved on'; Named = '*ScopeCreep-Adopted.md*'; Block = {
          Save-ByOther $root 'Notes.md' 'one' 'one, by another chat' -Commit
          Save-ByOther $root 'ScopeCreepManagement\ScopeCreep-Adopted.md' '# Adopted' '# Adopted ideas' }
        Solve = { Invoke-RealGit -C $root commit --quiet -a -m 'by another chat' } }
      @{ Name = 'a deleted file'; Named = '*ScopeCreep-Adopted.md*'; Block = { [System.IO.File]::Delete("$root\ScopeCreepManagement\ScopeCreep-Adopted.md") }
        Solve = { Invoke-RealGit -C $root restore ScopeCreepManagement/ScopeCreep-Adopted.md } }
      @{ Name = 'an untracked file with the name of a new file'; Named = '*2026-12-21-Amendments.md*'; Block = { New-Item -ItemType Directory -Force "$root\ReplanningNotebooks"; [System.IO.File]::WriteAllText("$root\ReplanningNotebooks\2026-12-21-Amendments.md", 'mine') }
        Solve = { [System.IO.File]::Move("$root\ReplanningNotebooks\2026-12-21-Amendments.md", "$root\mine.md") } }
      @{ Name = 'an ignored file with the name of a new file'; Named = '*2026-12-21-Amendments.md*'; Block = {
          [System.IO.File]::WriteAllText((Invoke-RealGit -C $root rev-parse --path-format=absolute --git-path info/exclude), "*-Amendments.md`n")
          # The session worktree shares the exclude list, so the session has to add its own file.
          $global:SessionTest.Before = @{ Match = ' diff --cached'; Run = { Invoke-RealGit -C $worktree add --force ReplanningNotebooks/2026-12-21-Amendments.md } }
          New-Item -ItemType Directory -Force "$root\ReplanningNotebooks"; [System.IO.File]::WriteAllText("$root\ReplanningNotebooks\2026-12-21-Amendments.md", 'mine') }
        Solve = { [System.IO.File]::Move("$root\ReplanningNotebooks\2026-12-21-Amendments.md", "$root\mine.md") } }
      @{ Name = 'a file with the name of a new folder'; Named = '*Git refused the last step*ReplanningNotebooks*'; Block = { [System.IO.File]::WriteAllText("$root\ReplanningNotebooks", 'mine') }
        Solve = { [System.IO.File]::Move("$root\ReplanningNotebooks", "$root\mine.md") } }
    ) {
      $file = Start-TestSession $repos
      & $Block | Out-Null
      $before = Get-SprintState $root
      $failure = { Complete-FromElsewhere $repos $file } | Should -Throw -PassThru
      $failure.Exception.Message | Should -BeLike "*not merged*$Named*run the same command again*"
      Get-SprintState $root | Should -BeExactly $before
      $file | Should -Exist
      @($global:SessionTest.Gh.Line -like 'issue close*') | Should -BeNullOrEmpty

      & $Solve | Out-Null
      Complete-FromElsewhere $repos $file
      [System.IO.File]::ReadAllText($inbox) | Should -BeLike '*Idea 1*: Adopted*'
      Get-AdoptedCount $root | Should -Be 1
      $worktree | Should -Not -Exist
    }

    It 'stops at a conflict without touching the sprint worktree, and finishes after it is solved' {
      $file = Start-TestSession $repos
      Save-ByOther $root $inboxName "Idea 1`n- **Status**: Inbox" "Idea 1`n- **Status**: Rejected" -Commit
      $before = Get-SprintState $root
      { Complete-FromElsewhere $repos $file } | Should -Throw "*not merged*conflicting changes in '$script:Sprint': ScopeCreepManagement/ScopeCreep-Inbox.md.*"
      Get-SprintState $root | Should -BeExactly $before
      Invoke-RealGit -C $root rev-parse --verify --quiet MERGE_HEAD | Should -BeNullOrEmpty

      # The merge that the message asks for, first left half done
      Invoke-RealGit -C $worktree merge $script:Sprint | Out-Null
      { Complete-FromElsewhere $repos $file } | Should -Throw '*has unsolved merge conflicts: ScopeCreepManagement/ScopeCreep-Inbox.md*'
      $text = [System.IO.File]::ReadAllText("$worktree\$inboxName")
      [System.IO.File]::WriteAllText("$worktree\$inboxName", ($text -replace '(?s)<<<<<<<[^\n]*\n(.*?)=======.*?>>>>>>>[^\n]*\n', '$1'))
      Invoke-RealGit -C $worktree commit --quiet -a --no-edit | Out-Null
      Complete-FromElsewhere $repos $file
      [System.IO.File]::ReadAllText($inbox) | Should -BeLike '*Idea 1*: Adopted*'
      Get-AdoptedCount $root | Should -Be 1
    }

    It 'loses no commit made while it merges' {
      $file = Start-TestSession $repos
      $global:SessionTest.Before = @{ Match = ' merge --ff-only '; Run = { Save-ByOther $root 'Notes.md' 'one' 'one, at the last moment' -Commit } }
      { Complete-FromElsewhere $repos $file } | Should -Throw '*not merged*Git refused the last step*'
      Invoke-RealGit -C $root show HEAD:Notes.md | Should -Contain 'one, at the last moment'
      Invoke-RealGit -C $root status --porcelain | Should -BeNullOrEmpty
      Complete-FromElsewhere $repos $file
      [System.IO.File]::ReadAllText($inbox) | Should -BeLike '*: Adopted*'
      [System.IO.File]::ReadAllText("$root\Notes.md") | Should -BeLike 'one, at the last moment*'
    }

    It 'loses no edit made between its check and the merge' {
      $file = Start-TestSession $repos
      $global:SessionTest.Before = @{ Match = ' merge --ff-only '; Run = { Save-ByOther $root $inboxName 'Idea 9' 'Idea 9, just now' } }
      { Complete-FromElsewhere $repos $file } | Should -Throw '*not merged*Git refused the last step*now differ from the last commit*ScopeCreep-Inbox.md*'
      [System.IO.File]::ReadAllText($inbox) | Should -BeLike '*Idea 1*: Inbox*Idea 9, just now*'
    }

    It 'keeps the worktree when the commit fails, and records the decisions once' {
      $file = Start-TestSession $repos
      $before = Get-SprintState $root
      $global:SessionTest.Fail = ' commit -m'
      { Complete-FromElsewhere $repos $file } | Should -Throw '*not merged*The commit failed*'
      Get-SprintState $root | Should -BeExactly $before
      $global:SessionTest.Fail = ''
      Complete-FromElsewhere $repos $file
      Get-AdoptedCount $root | Should -Be 1
      $worktree | Should -Not -Exist
    }
  }

  Context 'when the sprint worktree changes between working out the merge and applying it' {
    It 'stops when <Name>, and finishes on a second run' -ForEach @(
      @{ Name = 'a commit was added'; Change = { Save-ByOther $root 'Notes.md' 'one' 'one, just now' -Commit } }
      @{ Name = 'the last commit was taken back'; Change = { Invoke-RealGit -C $root reset --hard --quiet HEAD~1 } }
      @{ Name = 'another branch was checked out'; Change = { Invoke-RealGit -C $root checkout --quiet -b other } }
    ) {
      $file = Start-TestSession $repos
      Save-ByOther $root 'Board.md' 'board' 'board, by another chat' -Commit
      # The check for uncommitted files is the first step after the merge has been worked out.
      $global:SessionTest.Before = @{ Match = ' status --porcelain --untracked-files=all --ignored -- '; Run = { & $Change; $global:SessionTest.Changed = Get-SprintState $root } }
      { Complete-FromElsewhere $repos $file } | Should -Throw "*not merged*changed to another commit or branch during the merge*"
      Get-SprintState $root | Should -BeExactly $global:SessionTest.Changed
      $worktree | Should -Exist

      Invoke-RealGit -C $root checkout --quiet $script:Sprint
      $head = Invoke-RealGit -C $root rev-parse HEAD
      Complete-FromElsewhere $repos $file
      Invoke-RealGit -C $root log -1 --format=%P | Should -BeLike "*$head*"
      [System.IO.File]::ReadAllText($inbox) | Should -BeLike '*: Adopted*'
      Get-AdoptedCount $root | Should -Be 1
    }
  }

  Context 'when another branch is checked out just before the last step' {
    It 'does not report success, keeps the issue and the worktree, and finishes on a second run' {
      $file = Start-TestSession $repos
      $head = Invoke-RealGit -C $root rev-parse HEAD
      $global:SessionTest.Before = @{ Match = ' merge --ff-only '; Run = { Invoke-RealGit -C $root checkout --quiet -b other } }
      { Complete-FromElsewhere $repos $file } | Should -Throw "*not merged*changed branch 'other' instead*"
      Invoke-RealGit -C $root rev-parse $script:Sprint | Should -Be $head
      @($global:SessionTest.Gh.Line -like 'issue close*') | Should -BeNullOrEmpty
      $worktree | Should -Exist
      Invoke-RealGit -C $root checkout --quiet $script:Sprint
      Complete-FromElsewhere $repos $file
      [System.IO.File]::ReadAllText($inbox) | Should -BeLike '*: Adopted*'
      Get-AdoptedCount $root | Should -Be 1
    }
  }

  Context 'when another branch that already holds the session is checked out during a second run' {
    It 'does not take the session for merged, and keeps the issue and the worktree' {
      $file = Start-TestSession $repos
      $global:SessionTest.Fail = ' merge --ff-only '
      { Complete-FromElsewhere $repos $file } | Should -Throw '*not merged*'
      $global:SessionTest.Fail = $null
      $branch = Invoke-RealGit -C $worktree branch --show-current
      $head = Invoke-RealGit -C $root rev-parse HEAD
      # Just after the first look at the branch of the sprint worktree.
      $global:SessionTest.Before = @{ Match = ' --diff-filter=U'; Run = { Invoke-RealGit -C $root checkout --quiet -b other; Invoke-RealGit -C $root merge --quiet --ff-only $branch } }
      { Complete-FromElsewhere $repos $file } | Should -Throw "*not merged*is on branch 'other', not on*"
      Invoke-RealGit -C $root rev-parse $script:Sprint | Should -Be $head
      $global:SessionTest.Gh.Line -like 'issue close*' | Should -BeNullOrEmpty
      $worktree | Should -Exist

      Invoke-RealGit -C $root checkout --quiet $script:Sprint
      Complete-FromElsewhere $repos $file
      Get-AdoptedCount $root | Should -Be 1
      $worktree | Should -Not -Exist
    }
  }

  Context 'when other chats have staged files' {
    It 'does not commit, unstage or change them' {
      Save-ByOther $root 'Notes.md' 'one' 'one, staged'
      [System.IO.File]::WriteAllText("$root\Added.md", 'staged new file')
      [System.IO.File]::WriteAllText("$root\Later.md", 'named with git add -N')
      Invoke-RealGit -C $root add Notes.md Added.md
      Invoke-RealGit -C $root add -N Later.md
      Invoke-RealGit -C $root mv Board.md Renamed.md
      Invoke-RealGit -C $root rm --quiet --cached .gitignore
      Save-ByOther $root 'Added.md' 'new' 'new, edited after staging'
      $read = {
        Invoke-RealGit -C $root diff --cached --raw --no-abbrev --no-renames
        Invoke-RealGit -C $root diff
        Invoke-RealGit -C $root status --porcelain
        'Notes.md', 'Added.md', 'Later.md', 'Renamed.md', '.gitignore' | ForEach-Object { (Get-FileHash -LiteralPath "$root\$_").Hash }
      }
      $before = & $read
      $before.Count | Should -BeGreaterThan 15
      $file = Start-TestSession $repos
      Complete-FromElsewhere $repos $file
      & $read | Should -Be $before
      Invoke-RealGit -C $root diff --name-only $script:Sprint "origin/$script:Sprint" | Should -Be @(
        'ReplanningNotebooks/2026-12-21-Amendments.md', 'ReplanningNotebooks/2026-12-21-Session.md', 'ScopeCreepManagement/ScopeCreep-Adopted.md', 'ScopeCreepManagement/ScopeCreep-Inbox.md')
    }
  }

  Context 'when the merged scope-creep lists would be wrong' {
    BeforeAll {
      function Get-Item9 { param([string]$Id, [string]$Title) "## $Id`n- **Title**: $Title`n- **Status**: Inbox`n- **Description**: >`n  Text`n`n" }
    }
    It 'stops without touching the sprint worktree when <Name>, and finishes after it is corrected' -ForEach @(
      @{ Name = 'both sides added the same number in the inbox'; Fault = '*SC-0010 is 2 times in ScopeCreep-Inbox.md*SC-0010 was added on both sides*'
        Session = { Save-ByOther $worktree $inboxName '## SC-0003' "$(Get-Item9 SC-0010 'From the session')## SC-0003" }
        Sprint = { Save-ByOther $root $inboxName '## SC-0009' "$(Get-Item9 SC-0010 'From another chat')## SC-0009" -Commit }
        Correct = { Save-ByOther $worktree $inboxName "## SC-0010`n- **Title**: From the session" "## SC-0011`n- **Title**: From the session" } }
      @{ Name = 'both sides added the same number, in different lists'; Fault = '*SC-0010 was added on both sides*'
        Session = { Save-ByOther $worktree 'ScopeCreepManagement\ScopeCreep-Deferred.md' '# Deferred' "# Deferred`n`n### SC-0010 — From the session`n" }
        Sprint = { Save-ByOther $root $inboxName '## SC-0009' "$(Get-Item9 SC-0010 'From another chat')## SC-0009" -Commit }
        Correct = { Save-ByOther $worktree 'ScopeCreepManagement\ScopeCreep-Deferred.md' '### SC-0010' '### SC-0011' } }
      @{ Name = 'both sides moved the same item'; Fault = '*SC-0005 is 2 times in ScopeCreep-Inbox.md*'
        Session = { Save-ByOther $worktree $inboxName (Get-Item9 SC-0005 'Idea 5') ''; Save-ByOther $worktree $inboxName '## SC-0003' "$(Get-Item9 SC-0005 'Idea 5')## SC-0003" }
        Sprint = { Save-ByOther $root $inboxName (Get-Item9 SC-0005 'Idea 5') ''; Save-ByOther $root $inboxName '## SC-0008' "$(Get-Item9 SC-0005 'Idea 5')## SC-0008" -Commit }
        Correct = { Save-ByOther $worktree $inboxName "$(Get-Item9 SC-0005 'Idea 5')## SC-0008" '## SC-0008' } }
      @{ Name = 'an item is gone from the inbox'; Fault = '*SC-0008 is missing from ScopeCreep-Inbox.md*'
        Session = { Save-ByOther $worktree $inboxName (Get-Item9 SC-0008 'Idea 8') '' }
        Sprint = { Save-ByOther $root 'Notes.md' 'one' 'one, by another chat' -Commit }
        Correct = { Save-ByOther $worktree $inboxName '## SC-0009' "$(Get-Item9 SC-0008 'Idea 8')## SC-0009" } }
      @{ Name = 'the sprint branch dropped an item that the session has'; Fault = '*SC-0008 is missing from the lists*'
        Session = { }
        Sprint = { Save-ByOther $root $inboxName (Get-Item9 SC-0008 'Idea 8') '' -Commit }
        Correct = { } }   # the merge in the session worktree is the decision to drop it
    ) {
      $file = Start-TestSession $repos
      & $Session
      & $Sprint
      $before = Get-SprintState $root
      { Complete-FromElsewhere $repos $file } | Should -Throw "*not merged*lists would be wrong*$Fault*"
      Get-SprintState $root | Should -BeExactly $before

      Invoke-RealGit -C $worktree merge --no-edit $script:Sprint | Out-Null
      & $Correct
      Complete-FromElsewhere $repos $file
      $ids = [regex]::Matches([System.IO.File]::ReadAllText($inbox), '(?m)^## (SC-\d+)').ForEach({ $_.Groups[1].Value })
      ($ids | Sort-Object -Unique).Count | Should -Be $ids.Count
      Get-AdoptedCount $root | Should -Be 1
    }

    It 'stops when the sprint branch moved an item that the session changed' {
      $file = Start-TestSession $repos
      Save-ByOther $root $inboxName (Get-Item9 SC-0001 'Idea 1') ''
      Save-ByOther $root $inboxName '## SC-0008' "$(Get-Item9 SC-0001 'Idea 1')## SC-0008" -Commit
      $before = Get-SprintState $root
      { Complete-FromElsewhere $repos $file } | Should -Throw '*not merged*ScopeCreep-Inbox.md*'
      Get-SprintState $root | Should -BeExactly $before
    }

    It 'stops when the sprint branch gave a decided item another number, and finishes after the session uses it too' {
      $file = Start-TestSession $repos
      Save-ByOther $root $inboxName '## SC-0001' '## SC-0020' -Commit
      $before = Get-SprintState $root
      { Complete-FromElsewhere $repos $file } | Should -Throw '*not merged*SC-0001 is Adopted in the session document but not in ScopeCreep-Inbox.md*'
      Get-SprintState $root | Should -BeExactly $before
      Invoke-RealGit -C $worktree merge --no-edit $script:Sprint | Out-Null
      foreach ($path in 'ScopeCreepManagement\ScopeCreep-Adopted.md', 'ReplanningNotebooks\2026-12-21-Session.md') { Save-ByOther $worktree $path 'SC-0001' 'SC-0020' }
      Complete-FromElsewhere $repos $file
      [System.IO.File]::ReadAllText($inbox) | Should -BeLike "*## SC-0020`n*Idea 1`n- ``*``*Status``*``*: Adopted*"
    }

    It 'stops when an item was ticked after the decisions were recorded' {
      $file = Start-TestSession $repos
      $global:SessionTest.Fail = ' commit -m'
      { Complete-FromElsewhere $repos $file } | Should -Throw '*The commit failed*'
      $global:SessionTest.Fail = ''
      $text = [System.IO.File]::ReadAllText($file)
      $second = $text.IndexOf('[ ] Defer', $text.IndexOf('### SC-0002'))
      [System.IO.File]::WriteAllText($file, $text.Remove($second, 9).Insert($second, '[x] Defer'))
      { Complete-FromElsewhere $repos $file } | Should -Throw '*not merged*SC-0002 is Deferred in the session document but not in ScopeCreep-Inbox.md*'
      $worktree | Should -Exist
    }

    It 'also checks when the sprint branch did not move' {
      $file = Start-TestSession $repos
      Save-ByOther $worktree $inboxName '## SC-0003' "$(Get-Item9 SC-0009 'A second one')## SC-0003"
      { Complete-FromElsewhere $repos $file } | Should -Throw '*SC-0009 is 2 times in ScopeCreep-Inbox.md*'
    }

    It 'accepts numbers that were there twice before, new numbers, and items that the sprint branch moved to another list' {
      Save-ByOther $root $inboxName '## SC-0003' "$(Get-Item9 SC-0009 'An old double')## SC-0003" -Commit
      Save-ByOther $root 'ScopeCreepManagement\ScopeCreep-Deferred.md' '# Deferred' "# Deferred`n`n### SC-0100 — Old`n`n### SC-0100 — Old, again`n" -Commit
      $file = Start-TestSession $repos
      Save-ByOther $root $inboxName '## SC-0007' "$(Get-Item9 SC-0010 'New')## SC-0007" -Commit
      Save-ByOther $root $inboxName (Get-Item9 SC-0006 'Idea 6') '' -Commit
      Save-ByOther $root 'ScopeCreepManagement\ScopeCreep-Deferred.md' '### SC-0100 — Old, again' "### SC-0100 — Old, again`n`n### SC-0006 — Idea 6" -Commit
      Complete-FromElsewhere $repos $file
      [System.IO.File]::ReadAllText($inbox) | Should -BeLike '*: Adopted*SC-0010*'
      $worktree | Should -Not -Exist
    }
  }

  Context 'when a file cannot be written' {
    It 'puts every file back when <Name> is locked, and records the decisions once on a second run' -ForEach @(
      @{ Name = 'the deferred list'; Locked = 'ScopeCreepManagement\ScopeCreep-Deferred.md' }
      @{ Name = 'the adopted list'; Locked = 'ScopeCreepManagement\ScopeCreep-Adopted.md' }
      @{ Name = 'the session document'; Locked = 'ReplanningNotebooks\2026-12-21-Session.md' }
    ) {
      $file = Start-TestSession $repos
      $text = [System.IO.File]::ReadAllText($file)
      $second = $text.IndexOf('[ ] Defer', $text.IndexOf('### SC-0002'))
      [System.IO.File]::WriteAllText($file, $text.Remove($second, 9).Insert($second, '[x] Defer'))
      $before = Get-SprintState $root
      $files = Get-ChildItem $worktree -Recurse -File | ForEach-Object { "$($_.FullName) $((Get-FileHash $_.FullName).Hash)" }
      # Others can read the file, but not write to it.
      $handle = [System.IO.File]::Open("$worktree\$Locked", 'Open', 'Read', 'Read')
      try {
        { Complete-FromElsewhere $repos $file } | Should -Throw '*could not be recorded, and every file was put back*Nothing was merged*'
      } finally { $handle.Dispose() }
      Get-ChildItem $worktree -Recurse -File | ForEach-Object { "$($_.FullName) $((Get-FileHash $_.FullName).Hash)" } | Should -Be $files
      Get-SprintState $root | Should -BeExactly $before
      Get-LockState | Should -Be 'free'

      Complete-FromElsewhere $repos $file
      Get-AdoptedCount $root | Should -Be 1
      [regex]::Matches([System.IO.File]::ReadAllText("$root\ScopeCreepManagement\ScopeCreep-Deferred.md"), '(?m)^### SC-0002 ').Count | Should -Be 1
    }

    It 'deletes nothing when <Name> cannot be read, and records the decisions once on a second run' -ForEach @(
      @{ Name = 'the inbox'; Locked = 'ScopeCreepManagement\ScopeCreep-Inbox.md' }
      @{ Name = 'the adopted list'; Locked = 'ScopeCreepManagement\ScopeCreep-Adopted.md' }
      @{ Name = 'the deferred list'; Locked = 'ScopeCreepManagement\ScopeCreep-Deferred.md' }
      @{ Name = 'the session document'; Locked = 'ReplanningNotebooks\2026-12-21-Session.md' }
    ) {
      $file = Start-TestSession $repos
      $before = Get-SprintState $root
      $files = Get-ChildItem $worktree -Recurse -File | ForEach-Object { "$($_.FullName) $((Get-FileHash $_.FullName).Hash)" }
      # Another program writes to the file, and lets others delete it.
      $handle = [System.IO.File]::Open("$worktree\$Locked", 'Open', 'ReadWrite', [System.IO.FileShare]'ReadWrite, Delete')
      try {
        { Complete-FromElsewhere $repos $file } | Should -Throw '*Nothing was merged*'
      } finally { $handle.Dispose() }
      Get-ChildItem $worktree -Recurse -File | ForEach-Object { "$($_.FullName) $((Get-FileHash $_.FullName).Hash)" } | Should -Be $files
      Get-SprintState $root | Should -BeExactly $before

      Complete-FromElsewhere $repos $file
      Get-AdoptedCount $root | Should -Be 1
    }

    It 'keeps an empty list when another file cannot be written' {
      $file = Start-TestSession $repos
      $deferred = "$worktree\ScopeCreepManagement\ScopeCreep-Deferred.md"
      [System.IO.File]::WriteAllText($deferred, '')
      $handle = [System.IO.File]::Open($file, 'Open', 'Read', 'Read')
      try {
        { Complete-FromElsewhere $repos $file } | Should -Throw '*could not be recorded, and every file was put back*'
      } finally { $handle.Dispose() }
      $deferred | Should -Exist
      (Get-Item -LiteralPath $deferred).Length | Should -Be 0
    }

    It 'stops before the merge when a program holds a file open in the sprint worktree' {
      $file = Start-TestSession $repos
      $before = Get-SprintState $root
      $handle = [System.IO.File]::Open($inbox, 'Open', 'Read', 'Read')
      try {
        { Complete-FromElsewhere $repos $file } | Should -Throw '*not merged*open in another program: ScopeCreepManagement/ScopeCreep-Inbox.md*'
      } finally { $handle.Dispose() }
      Get-SprintState $root | Should -BeExactly $before
      Complete-FromElsewhere $repos $file
      [System.IO.File]::ReadAllText($inbox) | Should -BeLike '*: Adopted*'
    }
  }

  Context 'when a step after the merge fails' {
    It 'keeps a file that was saved in the session worktree during the merge' {
      $file = Start-TestSession $repos
      $global:SessionTest.Before = @{ Match = ' merge --ff-only '; Run = { [System.IO.File]::WriteAllText("$worktree\Late.md", 'late work') } }
      { Complete-FromElsewhere $repos $file } | Should -Throw '*are merged into*The worktree was not removed*'
      "$worktree\Late.md" | Should -Exist
    }

    It 'keeps a commit that was made in the session worktree during the merge' {
      $file = Start-TestSession $repos
      $global:SessionTest.Before = @{ Match = ' merge --ff-only '; Run = { Invoke-RealGit -C $worktree checkout --quiet --detach; Invoke-RealGit -C $worktree commit --quiet --allow-empty -m late } }
      { Complete-FromElsewhere $repos $file } | Should -Throw '*are merged into*The worktree was not removed*is not in*'
      Invoke-RealGit -C $worktree log -1 --format=%s | Should -Be 'late'
    }

    It 'reports a folder that Git leaves behind' {
      $file = Start-TestSession $repos
      New-Item -ItemType Directory "$repos\Target" | Out-Null
      [System.IO.File]::WriteAllText("$repos\Target\Keep.md", 'keep')
      New-Item -ItemType Junction -Path "$worktree\link.log" -Target "$repos\Target" | Out-Null
      { Complete-FromElsewhere $repos $file } | Should -Throw '*are merged into*The worktree was not removed*delete the remaining folder by hand*'
      "$repos\Target\Keep.md" | Should -Exist
    }

    It 'can run from inside the session worktree' {
      $file = Start-TestSession $repos
      Push-Location -LiteralPath "$worktree\ReplanningNotebooks"
      $process = [Environment]::CurrentDirectory
      try {
        [Environment]::CurrentDirectory = $worktree
        PlanningSessionUnderTest\Complete-PlanningSession -SessionFile '2026-12-21-Session.md' -Confirm:$false
        (Get-Location).Path | Should -Be $root
      } finally { [Environment]::CurrentDirectory = $process; Pop-Location }
      $worktree | Should -Not -Exist
    }

    It 'reports a failed worktree removal as failed, and a second run removes it' {
      $file = Start-TestSession $repos
      $global:SessionTest.Fail = 'worktree remove'
      { Complete-FromElsewhere $repos $file } | Should -Throw '*are merged into*The worktree was not removed*simulated failure*'
      [System.IO.File]::ReadAllText($inbox) | Should -BeLike '*: Adopted*'
      $worktree | Should -Exist
      $global:SessionTest.Fail = ''
      $head = Invoke-RealGit -C $root rev-parse HEAD
      Complete-FromElsewhere $repos $file
      $worktree | Should -Not -Exist
      Invoke-RealGit -C $root rev-parse HEAD | Should -Be $head
    }

    It 'does not delete or commit what was changed in the worktree after the merge' {
      $file = Start-TestSession $repos
      Complete-FromElsewhere $repos $file @{ SkipWorktreeRemove = $true }
      $head = Invoke-RealGit -C $root rev-parse HEAD
      [System.IO.File]::WriteAllText("$worktree\Late.md", 'late work')
      [System.IO.File]::Delete("$worktree\Notes.md")   # as after a removal that stopped half way
      { Complete-FromElsewhere $repos $file } | Should -Throw '*are merged into*The worktree was not removed*'
      "$worktree\Late.md" | Should -Exist
      Invoke-RealGit -C $root rev-parse HEAD | Should -Be $head
      "$root\Notes.md" | Should -Exist
    }

    It 'reports an issue that was not closed, and still removes the worktree' {
      $file = Start-TestSession $repos
      $global:SessionTest.Fail = '^gh issue close'
      { Complete-FromElsewhere $repos $file } | Should -Throw '*are merged into*issue #7 was not closed*'
      $worktree | Should -Not -Exist
    }
  }

  Context 'when a session cannot start or be completed at all' {
    It 'creates nothing when the sprint worktree <Name>' -ForEach @(
      @{ Name = 'is not on a branch'; Message = '*no current branch*'; Break = { Invoke-RealGit -C $root checkout --quiet --detach } }
      @{ Name = 'is on main'; Message = "*is on 'main'*never into main*"; Break = { Invoke-RealGit -C "$repos\_Planning" checkout --quiet -b free; Invoke-RealGit -C $root checkout --quiet main } }
      @{ Name = 'has an uncommitted inbox'; Message = '*uncommitted changes*ScopeCreep-Inbox.md*'; Break = { Save-ByOther $root $inboxName 'Idea 9' 'Idea 9, amended' } }
      @{ Name = 'has an uncommitted adopted list'; Message = '*uncommitted changes*ScopeCreep-Adopted.md*'; Break = { Save-ByOther $root 'ScopeCreepManagement\ScopeCreep-Adopted.md' '# Adopted' '# Adopted ideas' } }
      @{ Name = 'has an uncommitted deferred list'; Message = '*uncommitted changes*ScopeCreep-Deferred.md*'; Break = { Save-ByOther $root 'ScopeCreepManagement\ScopeCreep-Deferred.md' '# Deferred' '# Deferred ideas' } }
      @{ Name = 'does not exist'; Message = '*no sprint _Planning worktree was found, only*\_Planning''*'; Break = { Invoke-RealGit -C "$repos\_Planning" worktree remove $root } }
    ) {
      & $Break | Out-Null
      { Start-TestSession $repos } | Should -Throw "*nothing was created*$Message"
      $global:SessionTest.Gh | Should -BeNullOrEmpty
      $worktree | Should -Not -Exist
      Invoke-RealGit -C "$repos\_Planning" branch --list 'planning/*' | Should -BeNullOrEmpty
    }

    It 'changes nothing when <Name>' -ForEach @(
      @{ Name = 'the lock files are not clean'; Message = '*lock files are dirty*'; Break = { $global:SessionTest.LockFilesDirty = $true } }
      @{ Name = 'the document does not record its _Planning folder'; Message = '*Nothing was changed. Pass -PlanningRoot*'; Break = { [System.IO.File]::WriteAllText($file, ([System.IO.File]::ReadAllText($file) -replace '(?m)^\| \*\*PlanningRoot\*\*.*\n', '')) } }
      @{ Name = 'the document does not record its start branch'; Message = '*does not record the branch*Nothing was changed.*'; Break = { [System.IO.File]::WriteAllText($file, ([System.IO.File]::ReadAllText($file) -replace '(?m)^\| \*\*StartBranch\*\*.*\n', '')) } }
      @{ Name = 'the session worktree has no branch'; Message = '*is on branch '''', not on*Nothing was changed.*'; Break = { Invoke-RealGit -C $worktree checkout --quiet --detach } }
      @{ Name = 'the sprint worktree is on another branch'; Message = '*is on branch ''other''*Nothing was changed.*'; Break = { Invoke-RealGit -C $root checkout --quiet -b other } }
      @{ Name = 'the session worktree is on another branch'; Message = '*is on branch ''stray''*Nothing was changed.*'; Break = { Invoke-RealGit -C $worktree checkout --quiet -b stray } }
    ) {
      $file = Start-TestSession $repos
      & $Break | Out-Null
      $before = Get-SprintState $root
      { Complete-FromElsewhere $repos $file } | Should -Throw $Message
      Invoke-RealGit -C $worktree status --porcelain -- ScopeCreepManagement | Should -BeNullOrEmpty
      [System.IO.File]::ReadAllText($file) | Should -BeLike '*In-Progress*'
      Get-SprintState $root | Should -BeExactly $before
    }

    It 'changes nothing when -PlanningRoot is not the folder that the session started from' {
      $file = Start-TestSession $repos
      $before = Get-SprintState $root
      { Complete-FromElsewhere $repos $file @{ PlanningRoot = "$repos\_Planning" } } | Should -Throw "*was started from '$root', not from '$repos\_Planning'*Nothing was changed.*"
      Invoke-RealGit -C $worktree status --porcelain -- ScopeCreepManagement | Should -BeNullOrEmpty
      Get-SprintState $root | Should -BeExactly $before
      Complete-FromElsewhere $repos $file @{ PlanningRoot = "$root\" }
      $worktree | Should -Not -Exist
    }

    It 'changes nothing for a copy of the document, <Case>' -ForEach @(
      @{ Case = 'when the session worktree is gone'; Gone = $true; Message = '*session worktree*was not found. Nothing was changed.*' }
      @{ Case = 'when the session worktree exists'; Gone = $false; Message = '*is not in its session worktree*Nothing was changed.*' }
    ) {
      $file = Start-TestSession $repos
      Copy-Item -LiteralPath $file -Destination "$repos\Elsewhere"
      if ($Gone) { Invoke-RealGit -C $root worktree remove --force $worktree }
      $before = Get-SprintState $root
      { Complete-FromElsewhere $repos '2026-12-21-Session.md' } | Should -Throw $Message
      Get-SprintState $root | Should -BeExactly $before
    }
  }
}
