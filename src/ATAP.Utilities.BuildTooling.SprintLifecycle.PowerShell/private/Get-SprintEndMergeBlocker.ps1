function Get-SprintEndMergeBlocker {
  <#
  .SYNOPSIS
  Reports why GitHub would refuse, or lose, one worktree's sprint-close merge.

  .DESCRIPTION
  Read-only. Compares the local commit, the branch on GitHub and the pull
  request, so the lifecycle can check every repository before the first merge.
  When the worktree has moved to another branch, that branch must contain every
  commit of the sprint branch named by the worktree folder.
  A failed or unreadable git or gh call throws; callers treat that as a refusal.

  .PARAMETER RepoPath
  Sprint worktree to check.

  .PARAMETER CreateIfMissing
  A missing pull request will be created, which also pushes the branch.

  .PARAMETER Merge
  Also checks conflicts, reviews and required checks on an open pull request.

  .PARAMETER RequireMerged
  Accepts only a worktree whose current commit has already merged. For teardown.

  .OUTPUTS
  PSCustomObject with Reason ($null when nothing blocks) and NeedsPullRequest.
  #>
  [CmdletBinding()]
  [OutputType([PSCustomObject])]
  param(
    [Parameter(Mandatory)]
    [string]$RepoPath,

    [switch]$CreateIfMissing,

    [switch]$Merge,

    [switch]$RequireMerged
  )

  begin {
    $fn = 'Get-SprintEndMergeBlocker'
    $mn = 'ATAP.Utilities.BuildTooling.PowerShell'
    Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Debug -Message 'Function started'

    function Get-NativeText([string]$FilePath, [string[]]$ArgumentList) {
      ((Invoke-SprintEndNativeCommand -FilePath $FilePath -ArgumentList $ArgumentList).Output -join [Environment]::NewLine).Trim()
    }
    function Test-NativeSuccess([string[]]$ArgumentList) {
      (Invoke-SprintEndNativeCommand -FilePath git -ArgumentList $ArgumentList -AllowNonZeroExitCode).Succeeded
    }
    # A commit that is not in this repository also counts as not contained.
    function Test-Contained([string]$Commit) {
      Test-NativeSuccess @('-C', $RepoPath, 'merge-base', '--is-ancestor', $Commit, $head)
    }
    function New-Blocker([string]$Reason, [bool]$NeedsPullRequest) {
      [PSCustomObject]@{ Reason = if ($Reason) { $Reason } else { $null }; NeedsPullRequest = $NeedsPullRequest }
    }
  }

  process {
    # A login prompt would leave an unattended close waiting forever.
    $promptSettings = @{ GIT_TERMINAL_PROMPT = '0'; GCM_INTERACTIVE = 'never'; GH_PROMPT_DISABLED = '1' }
    $savedSettings = @{}
    foreach ($name in $promptSettings.Keys) {
      $savedSettings[$name] = [Environment]::GetEnvironmentVariable($name)
      [Environment]::SetEnvironmentVariable($name, $promptSettings[$name])
    }
    try {
      $head = Get-NativeText git @('-C', $RepoPath, 'rev-parse', 'HEAD')
      $branch = Get-NativeText git @('-C', $RepoPath, 'branch', '--show-current')
      if (-not $branch) { return New-Blocker 'no branch is checked out' }
      if ($branch -notmatch '^(?<issue>\d+)-') { return New-Blocker "branch '$branch' does not start with its issue number" }
      $issue = $Matches.issue

      # Recovery work continues on another branch. The sprint branch named by the
      # folder is the one teardown deletes, so its commits must be on this one.
      $leaf = Split-Path -Path $RepoPath -Leaf
      $sprintBranch = if ($leaf -match '-wt-(?<name>\d+-Sprint-\d{4}-.+)$') { $Matches.name } else { $branch }

      # Ask the remote itself: a local tracking ref can be out of date.
      # The low-speed settings end a stalled transfer after 30 seconds.
      $remoteText = Get-NativeText git (@('-c', 'http.lowSpeedLimit=1', '-c', 'http.lowSpeedTime=30', '-C', $RepoPath, 'ls-remote', 'origin') +
        @(@($branch, $sprintBranch) | Select-Object -Unique | ForEach-Object { "refs/heads/$_" }))
      $remoteHead = $null
      $remoteSprintHead = $null
      foreach ($line in ($remoteText -split '\r?\n')) {
        if ($line -match '^(?<oid>[0-9a-f]{40,64})\s+(?<ref>\S+)$') {
          if ($Matches.ref -ceq "refs/heads/$branch") { $remoteHead = $Matches.oid }
          if ($Matches.ref -ceq "refs/heads/$sprintBranch") { $remoteSprintHead = $Matches.oid }
        }
      }

      $origin = Get-NativeText git @('-C', $RepoPath, 'config', '--get', 'remote.origin.url')
      if ($origin -notmatch '(?i)(?:github\.com[:/])(?<repo>[^/]+/.+?)(?:\.git)?/?$') { return New-Blocker 'origin is not a GitHub repository' }
      $repository = $Matches.repo

      $listText = Get-NativeText gh @('pr', 'list', '--repo', $repository, '--head', $branch, '--state', 'all', '--json', 'number,state,headRefOid,baseRefName')
      if (-not $listText.StartsWith('[')) { throw 'gh did not return a pull request list.' }
      $pullRequests = @($listText | ConvertFrom-Json)

      # A squash merge does not leave the old branch usable: GitHub ignores later
      # pushes to a merged pull request, and one branch may have only one here.
      $newBranch = "$sprintBranch-r$(Get-Date -Format 'yyyyMMddHHmmss')"
      if ($pullRequests.Count -gt 1) {
        return New-Blocker ("branch '$branch' has $($pullRequests.Count) pull requests, and the close accepts one. If none of them merged, move the work to a new branch " +
          "(git switch -c $newBranch), push it, then re-run with -CreatePullRequests. If one merged, make the new branch from origin/main, " +
          "run 'git merge --no-edit -s ours' with the commit that merged, then merge '$branch' into it")
      }
      $pullRequest = $pullRequests | Select-Object -First 1
      if ($pullRequest.baseRefName -and $pullRequest.baseRefName -ne 'main') {
        return New-Blocker "pull request #$($pullRequest.number) goes to '$($pullRequest.baseRefName)', not to main"
      }
      $mergedHead = if ($pullRequest -and $pullRequest.state -eq 'MERGED') { [string]$pullRequest.headRefOid }

      # Prove by ancestry that nothing is left behind. Comparing patches would
      # skip merge commits, and trusting the recovery steps would prove nothing.
      $missing = [System.Collections.Generic.List[string]]::new()
      if ($mergedHead -and $mergedHead -ne $head) {
        if (-not (Test-NativeSuccess @('-C', $RepoPath, 'cat-file', '-e', "$mergedHead^{commit}"))) {
          return New-Blocker ("pull request #$($pullRequest.number) merged commit $($mergedHead.Substring(0, 9)), which is not in this repository yet. " +
            "In '$RepoPath', run: git fetch origin refs/pull/$($pullRequest.number)/head. Then re-run")
        }
        if (Test-NativeSuccess @('-C', $RepoPath, 'merge-base', '--is-ancestor', $head, $mergedHead)) {
          return New-Blocker ("the worktree is behind: pull request #$($pullRequest.number) merged newer commits than $($head.Substring(0, 9)), and nothing here is missing from it. " +
            "In '$RepoPath', run: git merge --ff-only $mergedHead. Then re-run")
        }
        [void]$missing.Add($branch)
      }
      if ($mergedHead -and $remoteHead -and -not (Test-Contained $remoteHead)) { [void]$missing.Add($remoteHead) }
      if ($sprintBranch -ne $branch) {
        if (-not (Test-NativeSuccess @('-C', $RepoPath, 'show-ref', '--verify', '--quiet', "refs/heads/$sprintBranch"))) {
          return New-Blocker "the worktree is on '$branch' and the sprint branch '$sprintBranch' no longer exists here, so its commits cannot be checked. Restore it at its last commit (git branch $sprintBranch <commit>), then re-run"
        }
        if (-not (Test-Contained "refs/heads/$sprintBranch")) { [void]$missing.Add($sprintBranch) }
        if ($remoteSprintHead -and -not (Test-Contained $remoteSprintHead)) { [void]$missing.Add($remoteSprintHead) }
      }
      if ($missing.Count -gt 0) {
        $target = if ($mergedHead) { $newBranch } else { $branch }
        $steps = @('git fetch origin')
        if ($mergedHead) {
          # Main already has the merged commit's content. Recording that lets Git
          # bring over only what came later, merge commits included.
          $steps += "git switch --no-track -c $target origin/main", "git merge --no-edit -s ours $mergedHead"
        }
        $steps += $missing | Select-Object -Unique | ForEach-Object { "git merge --no-edit $_" }
        # Naming the branch keeps a failed switch from publishing the old one again.
        $steps += "git push -u origin $target"
        $problem = if ($mergedHead) {
          "pull request #$($pullRequest.number) already merged without every commit of $($missing -join ', '). Pushing to '$branch' again cannot add them"
        } else {
          "branch '$branch' does not contain every commit of $($missing -join ', '), and teardown would delete that branch"
        }
        return New-Blocker (@("$problem. With a clean worktree, run these in '$RepoPath' one at a time, and stop at the first error:") + ($steps | ForEach-Object { "    $_" }) +
          'If a merge reports conflicts, resolve and commit them, or undo that merge with: git merge --abort' +
          'Then re-run with -CreatePullRequests' -join [Environment]::NewLine)
      }
      if ($mergedHead) { return New-Blocker }
      if ($RequireMerged) {
        return New-Blocker "commit $($head.Substring(0, 9)) on '$branch' is not in main, because its pull request has not merged. Merge it before the teardown steps"
      }

      if ($pullRequest -and $pullRequest.state -ne 'OPEN') {
        return New-Blocker "pull request #$($pullRequest.number) was closed without merging; restore its branch if GitHub removed it, reopen it, then re-run"
      }
      if ($remoteHead -and $remoteHead -ne $head) {
        return New-Blocker "branch '$branch' is at $($head.Substring(0, 9)) here but at $($remoteHead.Substring(0, 9)) on GitHub; push it first"
      }

      # The close reads this issue before it merges, and expects the merge to close it.
      [void](Get-NativeText gh @('issue', 'view', $issue, '--repo', $repository, '--json', 'number,state'))

      if (-not $pullRequest) {
        if ($CreateIfMissing) { return New-Blocker $null $true }
        if ($remoteHead) { return New-Blocker "branch '$branch' has no pull request; re-run with -CreatePullRequests" }
        return New-Blocker "branch '$branch' has never been pushed"
      }
      if ([string]$pullRequest.headRefOid -ne $head) {
        return New-Blocker "pull request #$($pullRequest.number) does not show $($head.Substring(0, 9)) yet; wait a moment, then re-run"
      }
      if (-not $Merge) { return New-Blocker }

      # GitHub works out conflicts in the background, mostly just after a push.
      for ($attempt = 1; $attempt -le 5; $attempt++) {
        $view = Get-NativeText gh @('pr', 'view', "$($pullRequest.number)", '--repo', $repository, '--json', 'mergeable,reviewDecision') | ConvertFrom-Json
        if ($view.mergeable -ne 'UNKNOWN') { break }
        if ($attempt -lt 5) { Start-Sleep -Seconds 3 }
      }
      if ($view.mergeable -eq 'CONFLICTING') { return New-Blocker "pull request #$($pullRequest.number) has conflicts with main" }
      if ($view.mergeable -ne 'MERGEABLE') { return New-Blocker "GitHub has not confirmed that pull request #$($pullRequest.number) can merge; wait a moment, then re-run" }
      if ($view.reviewDecision -in 'CHANGES_REQUESTED', 'REVIEW_REQUIRED') {
        return New-Blocker "pull request #$($pullRequest.number) is waiting for a review ($($view.reviewDecision))"
      }

      # gh exits non-zero both for unfinished checks and when no check is required.
      $checkText = ((Invoke-SprintEndNativeCommand -FilePath gh -AllowNonZeroExitCode -ArgumentList @(
            'pr', 'checks', "$($pullRequest.number)", '--repo', $repository, '--required', '--json', 'bucket,name')).Output -join [Environment]::NewLine).Trim()
      if ($checkText -notmatch '^no (required )?checks reported') {
        if (-not $checkText.StartsWith('[')) { throw "gh did not return the required checks: $checkText" }
        $unfinished = @($checkText | ConvertFrom-Json | Where-Object { $_.bucket -notin 'pass', 'skipping' })
        if ($unfinished.Count -gt 0) {
          return New-Blocker "pull request #$($pullRequest.number) has required checks that have not passed: $(@($unfinished | ForEach-Object { "$($_.name) ($($_.bucket))" }) -join ', ')"
        }
      }
      return New-Blocker
    } finally {
      # A plain $null would reach .NET as an empty string and leave the variable set.
      foreach ($name in $savedSettings.Keys) { [Environment]::SetEnvironmentVariable($name, ($savedSettings[$name] ?? [NullString]::Value)) }
    }
  }

  end {
    Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Debug -Message 'Function completed'
  }
}
