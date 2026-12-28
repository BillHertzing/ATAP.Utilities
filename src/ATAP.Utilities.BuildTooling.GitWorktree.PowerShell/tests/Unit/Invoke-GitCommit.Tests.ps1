#Requires -Version 7.0

BeforeAll {
  Import-Module "$PSScriptRoot\..\..\ATAP.Utilities.BuildTooling.GitWorktree.PowerShell.psd1" -Force
  $childModule = Get-Module ATAP.Utilities.BuildTooling.GitWorktree.PowerShell
  & $childModule { function script:Assert-LockFilesClean { } }

  function New-InvokeGitCommitTestRepo {
    $repo = Join-Path -Path $TestDrive -ChildPath ([System.Guid]::NewGuid().ToString('N'))
    New-Item -ItemType Directory -Path $repo -Force | Out-Null

    & git -C $repo init --quiet | Out-Null
    & git -C $repo config user.email 'test@example.invalid' | Out-Null
    & git -C $repo config user.name 'Invoke GitCommit Test' | Out-Null
    # The line-ending rules of the ATAP sprint worktrees.
    & git -C $repo config core.autocrlf false | Out-Null
    Set-Content -LiteralPath (Join-Path -Path $repo -ChildPath '.gitattributes') -Value '* text=auto eol=lf'

    Set-Content -LiteralPath (Join-Path -Path $repo -ChildPath 'README.md') -Value 'seed'
    & git -C $repo add . | Out-Null
    & git -C $repo commit -m 'seed commit' --quiet | Out-Null

    return $repo
  }

  function Add-InvokeGitCommitTestFile {
    param(
      [Parameter(Mandatory)]
      [string] $RepoPath,

      [Parameter(Mandatory)]
      [string] $RelativePath,

      [Parameter(Mandatory)]
      [string] $Content
    )

    $absolutePath = Join-Path -Path $RepoPath -ChildPath $RelativePath
    $parent = Split-Path -Path $absolutePath -Parent
    New-Item -ItemType Directory -Path $parent -Force | Out-Null
    Set-Content -LiteralPath $absolutePath -Value $Content
  }
}

Describe 'Invoke-GitCommit' -Tag 'Unit', 'PromotedModuleHostSensitive' {
  BeforeEach {
    $script:repo = New-InvokeGitCommitTestRepo
  }

  It 'creates one commit for a cohesive working tree' {
    Add-InvokeGitCommitTestFile -RepoPath $script:repo -RelativePath 'src/App/app.txt' -Content 'one'
    Add-InvokeGitCommitTestFile -RepoPath $script:repo -RelativePath 'src/App/more.txt' -Content 'two'

    Invoke-GitCommit `
      -RepoPath $script:repo `
      -Message 'feat(app): update app files' `
      -SkipLockFileGuard `
      -Confirm:$false

    $subjects = @(& git -C $script:repo log --format='%s' -2)
    $subjects[0] | Should -Be 'feat(app): update app files'
    $subjects[1] | Should -Be 'seed commit'

    $body = & git -C $script:repo log -1 --format='%B'
    ($body -join "`n") | Should -Match '(?m)^Co-Authored-By:'
  }

  It 'creates separate commits for explicit groups and runs the lock guard for each group' {
    Add-InvokeGitCommitTestFile -RepoPath $script:repo -RelativePath 'src/App/app.txt' -Content 'app change'
    Add-InvokeGitCommitTestFile -RepoPath $script:repo -RelativePath 'docs/readme.md' -Content 'doc change'

    Mock Assert-LockFilesClean { } -ModuleName ATAP.Utilities.BuildTooling.GitWorktree.PowerShell

    Invoke-GitCommit `
      -RepoPath $script:repo `
      -Groups @(
        @{ Paths = @('src/App/**'); Message = 'feat(app): update app flow' },
        @{ Paths = @('docs/**'); Message = 'docs(readme): update docs' }
      ) `
      -Confirm:$false

    Should -Invoke Assert-LockFilesClean -ModuleName ATAP.Utilities.BuildTooling.GitWorktree.PowerShell -Times 2 -Exactly -Scope It

    $log = @(& git -C $script:repo log --format='%H|%s' -2)
    $log[0] | Should -Match '\|docs\(readme\): update docs$'
    $log[1] | Should -Match '\|feat\(app\): update app flow$'

    $docsCommit = ($log[0] -split '\|')[0]
    $appCommit = ($log[1] -split '\|')[0]
    $docsPaths = @(& git -C $script:repo show --name-only --format= $docsCommit | Where-Object { $_ })
    $appPaths = @(& git -C $script:repo show --name-only --format= $appCommit | Where-Object { $_ })

    $docsPaths | Should -Contain 'docs/readme.md'
    $docsPaths | Should -Not -Contain 'src/App/app.txt'
    $appPaths | Should -Contain 'src/App/app.txt'
    $appPaths | Should -Not -Contain 'docs/readme.md'

    $docsBody = & git -C $script:repo log -1 --format='%B' $docsCommit
    ($docsBody -join "`n") | Should -Match '(?m)^Co-Authored-By:'
  }

  It 'refuses to collapse multiple detected scopes into one supplied message by default' {
    Add-InvokeGitCommitTestFile -RepoPath $script:repo -RelativePath 'src/App/app.txt' -Content 'app change'
    Add-InvokeGitCommitTestFile -RepoPath $script:repo -RelativePath 'docs/readme.md' -Content 'doc change'

    {
      Invoke-GitCommit `
        -RepoPath $script:repo `
        -Message 'chore(repo): collapse unrelated changes' `
        -SkipLockFileGuard `
        -Confirm:$false
    } | Should -Throw '*multiple change groups*'
  }

  Context 'staged renames (git mv)' {
    BeforeEach {
      Add-InvokeGitCommitTestFile -RepoPath $script:repo -RelativePath 'src/App/old.txt' -Content 'rename me'
      & git -C $script:repo add . | Out-Null
      & git -C $script:repo commit -m 'add old file' --quiet | Out-Null
    }

    It 'commits both the deletion and the addition of a git mv within one scope' {
      & git -C $script:repo mv 'src/App/old.txt' 'src/App/new.txt' | Out-Null

      Invoke-GitCommit `
        -RepoPath $script:repo `
        -Message 'refactor(app): rename old to new' `
        -SkipLockFileGuard `
        -Confirm:$false

      $nameStatus = @(& git -C $script:repo show --name-status --no-renames --format= HEAD | Where-Object { $_ })
      $nameStatus | Should -Contain "D`tsrc/App/old.txt"
      $nameStatus | Should -Contain "A`tsrc/App/new.txt"
      @(& git -C $script:repo status --porcelain) | Should -BeNullOrEmpty
    }

    It 'keeps a cross-scope git mv in one commit instead of splitting it' {
      New-Item -ItemType Directory -Path (Join-Path -Path $script:repo -ChildPath 'docs') -Force | Out-Null
      & git -C $script:repo mv 'src/App/old.txt' 'docs/moved.txt' | Out-Null

      Invoke-GitCommit `
        -RepoPath $script:repo `
        -Message 'docs(app): move old file into docs' `
        -SkipLockFileGuard `
        -Confirm:$false

      $nameStatus = @(& git -C $script:repo show --name-status --no-renames --format= HEAD | Where-Object { $_ })
      $nameStatus | Should -Contain "D`tsrc/App/old.txt"
      $nameStatus | Should -Contain "A`tdocs/moved.txt"
      @(& git -C $script:repo status --porcelain) | Should -BeNullOrEmpty
    }

    It 'stops and names both paths when an explicit group lists only the <Side>' -ForEach @(
      @{ Side = 'destination'; Listed = 'src/Lib/new.txt' }
      @{ Side = 'source'; Listed = 'src/App/old.txt' }
    ) {
      New-Item -ItemType Directory -Path (Join-Path -Path $script:repo -ChildPath 'src/Lib') -Force | Out-Null
      & git -C $script:repo mv 'src/App/old.txt' 'src/Lib/new.txt' | Out-Null
      $head = & git -C $script:repo rev-parse HEAD
      $before = @(& git -C $script:repo status --porcelain)

      $failure = {
        Invoke-GitCommit -RepoPath $script:repo -SkipLockFileGuard -Confirm:$false `
          -Groups @(@{ Paths = @($Listed); Message = 'refactor(lib): move file into lib' })
      } | Should -Throw -PassThru

      $failure.Exception.Message | Should -BeLike '*src/App/old.txt*'
      $failure.Exception.Message | Should -BeLike '*src/Lib/new.txt*'
      $failure.Exception.Message | Should -BeLike '*-AcceptRenamePartner*'
      $failure.Exception.Message | Should -BeLike "*If it is not yours, unstage the new file with git restore --staged -- 'src/Lib/new.txt', then repeat the call.*"
      (& git -C $script:repo rev-parse HEAD) | Should -Be $head
      @(& git -C $script:repo status --porcelain) | Should -Be $before
    }

    It 'commits both sides with -AcceptRenamePartner when only the destination is listed' {
      New-Item -ItemType Directory -Path (Join-Path -Path $script:repo -ChildPath 'src/Lib') -Force | Out-Null
      & git -C $script:repo mv 'src/App/old.txt' 'src/Lib/new.txt' | Out-Null

      Invoke-GitCommit `
        -RepoPath $script:repo `
        -Groups @(@{ Paths = @('src/Lib/new.txt'); Message = 'refactor(lib): move file into lib' }) `
        -AcceptRenamePartner `
        -SkipLockFileGuard `
        -Confirm:$false

      $nameStatus = @(& git -C $script:repo show --name-status --no-renames --format= HEAD | Where-Object { $_ })
      $nameStatus | Should -Contain "D`tsrc/App/old.txt"
      $nameStatus | Should -Contain "A`tsrc/Lib/new.txt"
      @(& git -C $script:repo status --porcelain) | Should -BeNullOrEmpty
    }

    It 'refuses two groups that each list one side of a rename' {
      New-Item -ItemType Directory -Path (Join-Path -Path $script:repo -ChildPath 'src/Lib') -Force | Out-Null
      & git -C $script:repo mv 'src/App/old.txt' 'src/Lib/new.txt' | Out-Null
      $head = & git -C $script:repo rev-parse HEAD

      {
        Invoke-GitCommit -RepoPath $script:repo -SkipLockFileGuard -Confirm:$false -Groups @(
          @{ Paths = @('src/App/**'); Message = 'chore(app): remove old' },
          @{ Paths = @('src/Lib/**'); Message = 'chore(lib): add new' })
      } | Should -Throw '*one side of a rename*'
      (& git -C $script:repo rev-parse HEAD) | Should -Be $head
    }
  }

  Context 'Git warnings and errors' {
    BeforeEach {
      $script:crlf = "one`r`ntwo`r`nthree`r`nfour`r`n"
      New-Item -ItemType Directory -Path (Join-Path $script:repo 'src/A'), (Join-Path $script:repo 'src/B') -Force | Out-Null
      [IO.File]::WriteAllText((Join-Path $script:repo 'src/A/a.txt'), $script:crlf)
      & git -C $script:repo add . 2>&1 | Out-Null
      & git -C $script:repo commit -m 'add a' --quiet | Out-Null
    }

    It 'commits one edited CRLF file with -Message' {
      [IO.File]::WriteAllText((Join-Path $script:repo 'src/A/a.txt'), "$($script:crlf)five`r`n")

      Invoke-GitCommit -RepoPath $script:repo -Message 'chore(a): edit' -SkipLockFileGuard -Confirm:$false

      @(& git -C $script:repo show --name-only --format= HEAD | Where-Object { $_ }) | Should -Be 'src/A/a.txt'
    }

    It 'still recognizes a rename of a file that was edited with CRLF line endings' {
      & git -C $script:repo mv 'src/A/a.txt' 'src/B/n.txt' 2>&1 | Out-Null
      [IO.File]::WriteAllText((Join-Path $script:repo 'src/B/n.txt'), "$($script:crlf)five`r`n")
      $group = @{ Paths = @('src/B/n.txt'); Message = 'refactor(b): move' }

      { Invoke-GitCommit -RepoPath $script:repo -Groups @($group) -SkipLockFileGuard -Confirm:$false } |
        Should -Throw '*src/A/a.txt*'

      & git -C $script:repo add 'src/B/n.txt' 2>&1 | Out-Null
      Invoke-GitCommit -RepoPath $script:repo -Groups @($group) -AcceptRenamePartner -SkipLockFileGuard -Confirm:$false
      $nameStatus = @(& git -C $script:repo show --name-status --no-renames --format= HEAD | Where-Object { $_ })
      $nameStatus | Should -Contain "D`tsrc/A/a.txt"
      $nameStatus | Should -Contain "A`tsrc/B/n.txt"
    }

    It 'does not take an unlisted deletion that looks like a listed new file' {
      Remove-Item -LiteralPath (Join-Path $script:repo 'src/A/a.txt')
      [IO.File]::WriteAllText((Join-Path $script:repo 'src/B/n.txt'), "one`r`ntwo`r`nthree`r`nother`r`n")
      & git -C $script:repo add 'src/B/n.txt' 2>&1 | Out-Null
      $head = & git -C $script:repo rev-parse HEAD

      {
        Invoke-GitCommit -RepoPath $script:repo -SkipLockFileGuard -Confirm:$false `
          -Groups @(@{ Paths = @('src/B/n.txt'); Message = 'feat(b): add n' })
      } | Should -Throw '*src/A/a.txt*'
      (& git -C $script:repo rev-parse HEAD) | Should -Be $head
    }

    It 'shows the error text of Git when a command fails' {
      $empty = Join-Path $TestDrive ([guid]::NewGuid().ToString('N'))
      & git init --quiet $empty | Out-Null
      Set-Content -LiteralPath (Join-Path $empty 'a.txt') -Value 'a'

      { Invoke-GitCommit -RepoPath $empty -Message 'chore(a): x' -SkipLockFileGuard -Confirm:$false } |
        Should -Throw '*gathering changed paths*fatal*HEAD*'
    }
  }

  Context 'literal file names' {
    BeforeEach {
      New-Item -ItemType Directory -Path (Join-Path $script:repo 'src/A/k[1]'), (Join-Path $script:repo 'src/A/k1') -Force | Out-Null
      foreach ($name in 'x1.txt', 'x[1].txt', 'k[1]/f.txt', 'k1/f.txt') {
        Set-Content -LiteralPath (Join-Path $script:repo "src/A/$name") -Value $name
      }
    }

    It 'commits only <Expected> when a group lists <Listed>' -ForEach @(
      @{ Listed = 'src/A/x[1].txt'; Expected = @('src/A/x[1].txt') }
      @{ Listed = 'src/A/k[1]/f.txt'; Expected = @('src/A/k[1]/f.txt') }
      @{ Listed = 'src/A/k[1]'; Expected = @('src/A/k[1]/f.txt') }
      @{ Listed = 'src/A/x?.txt'; Expected = @('src/A/x1.txt') }
    ) {
      Invoke-GitCommit -RepoPath $script:repo -SkipLockFileGuard -Confirm:$false `
        -Groups @(@{ Paths = @($Listed); Message = 'chore(a): x' })

      @(& git -C $script:repo show --name-only --format= HEAD | Where-Object { $_ }) | Should -Be $Expected
    }

    It 'does not use an existing unchanged bracket name as a glob' {
      & git -C $script:repo --literal-pathspecs add -- 'src/A/x[1].txt' | Out-Null
      & git -C $script:repo commit -m 'add bracket' --quiet | Out-Null
      $head = & git -C $script:repo rev-parse HEAD

      {
        Invoke-GitCommit -RepoPath $script:repo -SkipLockFileGuard -Confirm:$false `
          -Groups @(@{ Paths = @('src/A/x[1].txt'); Message = 'chore(a): x' })
      } | Should -Throw '*did not match any changed paths*'
      (& git -C $script:repo rev-parse HEAD) | Should -Be $head
    }
  }

  Context 'other calls' {
    It 'keeps the staging with -WhatIf' {
      Add-InvokeGitCommitTestFile -RepoPath $script:repo -RelativePath 'b.txt' -Content 'b'
      & git -C $script:repo add 'b.txt' 2>&1 | Out-Null
      $before = @(& git -C $script:repo status --porcelain)

      Invoke-GitCommit -RepoPath $script:repo -Message 'chore(b): x' -SkipLockFileGuard -ForceSingleCommit -WhatIf

      @(& git -C $script:repo status --porcelain) | Should -Be $before
    }

    It 'commits a file whose name has an accented letter' {
      $name = "caf$([char]0xe9).txt"
      Add-InvokeGitCommitTestFile -RepoPath $script:repo -RelativePath "src/A/$name" -Content 'c'

      Invoke-GitCommit -RepoPath $script:repo -Message 'chore(a): x' -SkipLockFileGuard -ForceSingleCommit -Confirm:$false

      @(& git -C $script:repo status --porcelain -uall | Where-Object { $_ -like '*src/*' }) | Should -BeNullOrEmpty
    }

    It 'accepts a subfolder as RepoPath' {
      Add-InvokeGitCommitTestFile -RepoPath $script:repo -RelativePath 'src/A/a.txt' -Content 'a'

      Invoke-GitCommit -RepoPath (Join-Path $script:repo 'src/A') -SkipLockFileGuard -Confirm:$false `
        -Groups @(@{ Paths = @('src/A/a.txt'); Message = 'chore(a): x' })

      @(& git -C $script:repo show --name-only --format= HEAD | Where-Object { $_ }) | Should -Be 'src/A/a.txt'
    }
  }
}

