function Invoke-GitCommit {
  <#
.SYNOPSIS
    Stages and commits git changes using Conventional Commits format.

.DESCRIPTION
    Consolidates the /git-commit workflow into a callable function that can
    gather context, block sensitive files, run the lock-file guard, stage paths,
    and create commits.

    A cohesive working tree still follows the single-commit path. When multiple
    path scopes are dirty, the function refuses to collapse them into one
    non-interactive message unless -ForceSingleCommit is supplied. Agents can
    pass -Groups to create task-scoped commits without prompts; each group stages
    only its matched paths and receives its own Conventional Commit message.

.PARAMETER Message
    Conventional Commits message for the single-commit path. When supplied the
    interactive prompt is skipped. Format: "<type>(<scope>): <summary>" with an
    optional body separated by a blank line.

.PARAMETER Groups
    Optional task/scope commit plan. Accepts hashtable mappings of path glob to
    message, or group objects/hashtables with Paths and Message properties. Each
    group is committed separately in the order supplied.

.PARAMETER RepoPath
    Path to the git working tree. Defaults to the current directory.

.PARAMETER SkipLockFileGuard
    Explicitly bypasses Assert-LockFilesClean. Use only when the caller has
    separately reviewed packages.lock.json drift and recorded the reason.

.PARAMETER ForceSingleCommit
    Allows a single supplied -Message to commit a working tree that spans more
    than one detected path scope.

.PARAMETER AcceptRenamePartner
    Applies to -Groups. Git pairs a new path with a deleted path that looks like
    it, whether the move was yours or not. When a group lists only one side of
    such a pair, the function stops and names both paths. With this switch it
    adds the unlisted side to the group instead.

.PARAMETER CoAuthorFooter
    Co-authorship footer appended to every commit message when no Co-Authored-By
    footer is already present.

.OUTPUTS
    [void] Writes confirmation lines to the information stream.

.EXAMPLE
    Invoke-GitCommit
    # Interactive: prints context, detects scopes, and prompts for messages.

.EXAMPLE
    Invoke-GitCommit -Message "feat(auth): add OAuth2 token refresh"
    # Non-interactive: creates one commit when the dirty tree is cohesive.

.EXAMPLE
    Invoke-GitCommit -Groups @(
      @{ Paths = @('src/App/**'); Message = 'feat(app): update app flow' },
      @{ Paths = @('docs/**'); Message = 'docs(runbook): update app notes' }
    )
    # Non-interactive: creates one commit per supplied group.

.NOTES
    AI assisted using Powershell.instructions.md as guidelines.
  #>
  [CmdletBinding(SupportsShouldProcess = $true, ConfirmImpact = 'Medium')]
  [OutputType([void])]
  param(
    [Parameter(Mandatory = $false, Position = 0)]
    [string] $Message = '',

    [Parameter(Mandatory = $false)]
    [object[]] $Groups = @(),

    [Parameter(Mandatory = $false)]
    [string] $RepoPath = (Get-Location).Path,

    [Parameter(Mandatory = $false)]
    [switch] $SkipLockFileGuard,

    [Parameter(Mandatory = $false)]
    [switch] $ForceSingleCommit,

    [Parameter(Mandatory = $false)]
    [switch] $AcceptRenamePartner,

    [Parameter(Mandatory = $false)]
    [ValidateNotNullOrEmpty()]
    [string] $CoAuthorFooter = 'Co-Authored-By: AI Commit Agent <ai-commit-agent@users.noreply.github.com>'
  )

  begin {
    $fn = $MyInvocation.MyCommand.Name
    $mn = $MyInvocation.MyCommand.ModuleName
    Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Debug -Message 'Entering function'

    function Invoke-GitCommitQuery {
      # Runs a git command whose output is parsed. Git writes warnings, such as the
      # line-ending warning, to the error stream; they must never become part of a
      # path list. The error text is kept apart and returned for failure messages.
      param(
        [Parameter(Mandatory)]
        [string[]] $Arguments
      )

      $previousEncoding = [Console]::OutputEncoding
      try {
        # Git writes paths as UTF-8.
        [Console]::OutputEncoding = [System.Text.UTF8Encoding]::new($false)
        $records = @(& git @Arguments 2>&1)
        $exitCode = $LASTEXITCODE
      } finally {
        [Console]::OutputEncoding = $previousEncoding
      }

      $output = @($records | Where-Object { $_ -isnot [System.Management.Automation.ErrorRecord] } | ForEach-Object { [string]$_ })
      $errorText = @($records | Where-Object { $_ -is [System.Management.Automation.ErrorRecord] } | ForEach-Object { [string]$_ })

      return [PSCustomObject]@{
        ExitCode = $exitCode
        Output = $output
        ErrorText = ($errorText -join [Environment]::NewLine)
      }
    }

    function ConvertTo-GitCommitRelativePath {
      param(
        [Parameter(Mandatory)]
        [string] $Path
      )

      $normalized = ($Path -replace '\\', '/').Trim()
      while ($normalized.StartsWith('./', [System.StringComparison]::Ordinal)) {
        $normalized = $normalized.Substring(2)
      }
      return $normalized.TrimStart([char[]]@('/'))
    }

    function Test-GitCommitPathPattern {
      param(
        [Parameter(Mandatory)]
        [string] $Path,

        [Parameter(Mandatory)]
        [string] $Pattern
      )

      $relativePath = ConvertTo-GitCommitRelativePath -Path $Path
      $relativePattern = ConvertTo-GitCommitRelativePath -Path $Pattern
      if ([string]::IsNullOrWhiteSpace($relativePattern)) {
        return $false
      }

      if ($relativePattern -notmatch '[*?\[]') {
        return ($relativePath -eq $relativePattern -or $relativePath.StartsWith("$relativePattern/", [System.StringComparison]::OrdinalIgnoreCase))
      }

      return ($relativePath -like $relativePattern)
    }

    function Get-GitCommitChangedPath {
      # --no-renames: with rename detection (git's default) --name-only lists only the
      # destination of a staged `git mv`, so the reset-and-add below would drop the
      # source deletion. Listing both sides keeps the deletion in the commit.
      $trackedChanges = Invoke-GitCommitQuery -Arguments @('diff', '--name-only', '--no-renames', '-z', 'HEAD', '--')
      if ($trackedChanges.ExitCode -ne 0) {
        throw "git diff failed while gathering changed paths. $($trackedChanges.ErrorText)"
      }

      $untrackedChanges = Invoke-GitCommitQuery -Arguments @('ls-files', '--others', '--exclude-standard', '-z')
      if ($untrackedChanges.ExitCode -ne 0) {
        throw "git ls-files failed while gathering untracked paths. $($untrackedChanges.ErrorText)"
      }

      $all = @(((@($trackedChanges.Output) -join "`n") -split "`0") + ((@($untrackedChanges.Output) -join "`n") -split "`0")) |
        Where-Object { -not [string]::IsNullOrWhiteSpace($_) } |
        ForEach-Object { ConvertTo-GitCommitRelativePath -Path ([string]$_) } |
        Sort-Object -Unique

      return @($all)
    }

    function Get-GitCommitRenamePair {
      # Returns Pairs, a case-insensitive map from each side of a detected rename to the
      # other side, and Destinations, the rename targets. A commit group that selects only
      # one side of a pair is refused unless the caller accepts the other side.
      $pairs = @{}
      $destinations = [System.Collections.Generic.List[string]]::new()
      $raw = Invoke-GitCommitQuery -Arguments @('diff', '--name-status', '-M', '-z', 'HEAD', '--')
      if ($raw.ExitCode -ne 0) {
        throw "git diff failed while gathering renamed paths. $($raw.ErrorText)"
      }

      $fields = @((@($raw.Output) -join "`n") -split "`0")
      $index = 0
      while ($index -lt $fields.Count) {
        $statusField = $fields[$index].Trim()
        if ([string]::IsNullOrWhiteSpace($statusField)) {
          $index++
          continue
        }

        if ($statusField -match '^[RC]\d*$') {
          if ($index + 2 -ge $fields.Count) {
            break
          }
          if ($statusField.StartsWith('R')) {
            $source = ConvertTo-GitCommitRelativePath -Path $fields[$index + 1]
            $destination = ConvertTo-GitCommitRelativePath -Path $fields[$index + 2]
            $pairs[$source] = $destination
            $pairs[$destination] = $source
            [void]$destinations.Add($destination)
          }
          $index += 3
        } else {
          $index += 2
        }
      }

      return [PSCustomObject]@{
        Pairs = $pairs
        Destinations = @($destinations)
      }
    }

    function Get-GitCommitScopeName {
      param(
        [Parameter(Mandatory)]
        [string] $Path
      )

      $relative = ConvertTo-GitCommitRelativePath -Path $Path
      $segments = @($relative -split '/' | Where-Object { $_ })
      if ($segments.Count -eq 0) {
        return '.'
      }

      if ($segments[0] -eq 'src' -and $segments.Count -gt 1) {
        return "src/$($segments[1])"
      }

      if ($segments[0] -in @('.ai', '.agents', '.claude', '.codex', '.gemini', '.github') -and $segments.Count -gt 1) {
        return "$($segments[0])/$($segments[1])"
      }

      return $segments[0]
    }

    function Get-GitCommitDictionaryValue {
      param(
        [Parameter(Mandatory)]
        [System.Collections.IDictionary] $Dictionary,

        [Parameter(Mandatory)]
        [string[]] $Names
      )

      foreach ($key in $Dictionary.Keys) {
        foreach ($name in $Names) {
          if ([string]::Equals([string]$key, $name, [System.StringComparison]::OrdinalIgnoreCase)) {
            return $Dictionary[$key]
          }
        }
      }

      return $null
    }

    function ConvertTo-GitCommitGroupSpec {
      param(
        [Parameter(Mandatory)]
        [object[]] $InputGroups
      )

      $specs = [System.Collections.Generic.List[object]]::new()
      foreach ($group in $InputGroups) {
        if ($null -eq $group) {
          continue
        }

        if ($group -is [System.Collections.IDictionary]) {
          $pathsValue = Get-GitCommitDictionaryValue -Dictionary $group -Names @('Paths', 'Path', 'Patterns', 'Pattern')
          $messageValue = Get-GitCommitDictionaryValue -Dictionary $group -Names @('Message')
          $nameValue = Get-GitCommitDictionaryValue -Dictionary $group -Names @('Name')

          if ($null -ne $pathsValue -or $null -ne $messageValue) {
            $paths = @($pathsValue) | Where-Object { -not [string]::IsNullOrWhiteSpace([string]$_) } | ForEach-Object { [string]$_ }
            [void]$specs.Add([PSCustomObject]@{
              Name = if ($nameValue) { [string]$nameValue } else { ($paths -join ', ') }
              Patterns = @($paths)
              Message = if ($messageValue) { [string]$messageValue } else { '' }
            })
            continue
          }

          foreach ($key in $group.Keys) {
            [void]$specs.Add([PSCustomObject]@{
              Name = [string]$key
              Patterns = @([string]$key)
              Message = [string]$group[$key]
            })
          }
          continue
        }

        $properties = $group.PSObject.Properties
        $pathsProperty = @('Paths', 'Path', 'Patterns', 'Pattern') | ForEach-Object { $properties[$_] } | Where-Object { $null -ne $_ } | Select-Object -First 1
        $messageProperty = $properties['Message']
        $nameProperty = $properties['Name']
        $paths = @($pathsProperty.Value) | Where-Object { -not [string]::IsNullOrWhiteSpace([string]$_) } | ForEach-Object { [string]$_ }

        [void]$specs.Add([PSCustomObject]@{
          Name = if ($nameProperty) { [string]$nameProperty.Value } else { ($paths -join ', ') }
          Patterns = @($paths)
          Message = if ($messageProperty) { [string]$messageProperty.Value } else { '' }
        })
      }

      return @($specs)
    }

    function Resolve-GitCommitExplicitGroupPlan {
      param(
        [Parameter(Mandatory)]
        [object[]] $InputGroups,

        [Parameter(Mandatory)]
        [string[]] $ChangedPaths,

        [hashtable] $RenamePairs = @{},

        [string[]] $RenameDestinations = @(),

        [Parameter(Mandatory)]
        [string] $Root
      )

      $specs = @(ConvertTo-GitCommitGroupSpec -InputGroups $InputGroups)
      if ($specs.Count -eq 0) {
        throw 'At least one commit group is required when -Groups is supplied.'
      }

      $assigned = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
      $plans = [System.Collections.Generic.List[object]]::new()

      foreach ($spec in $specs) {
        if ($spec.Patterns.Count -eq 0) {
          throw "Commit group '$($spec.Name)' has no path patterns."
        }
        if ([string]::IsNullOrWhiteSpace($spec.Message)) {
          throw "Commit group '$($spec.Name)' must include a Conventional Commit message."
        }

        # A pattern that names a changed file or folder is taken literally, so that
        # 'x[1].txt' never selects 'x1.txt'. Only other patterns are used as globs.
        $matched = @(foreach ($pattern in $spec.Patterns) {
          $literal = ConvertTo-GitCommitRelativePath -Path $pattern
          $exact = @($ChangedPaths | Where-Object {
            $_ -eq $literal -or $_.StartsWith("$($literal.TrimEnd('/'))/", [System.StringComparison]::OrdinalIgnoreCase)
          })
          if ($exact.Count -gt 0) {
            $exact
          } elseif (-not ($literal -match '\[' -and (Test-Path -LiteralPath (Join-Path $Root $literal)))) {
            $ChangedPaths | Where-Object { Test-GitCommitPathPattern -Path $_ -Pattern $pattern }
          }
        })
        $matched = @($matched | Sort-Object -Unique)

        if ($matched.Count -eq 0) {
          throw "Commit group '$($spec.Name)' did not match any changed paths."
        }

        # A rename is one change, but Git also pairs unrelated files that look alike.
        # Never add an unlisted path without the caller's consent.
        $unlisted = @($matched | Where-Object { $RenamePairs.ContainsKey($_) } |
          Where-Object { $ChangedPaths -contains $RenamePairs[$_] -and $matched -notcontains $RenamePairs[$_] })
        if ($unlisted.Count -gt 0) {
          if (-not $AcceptRenamePartner) {
            $pairList = @($unlisted | ForEach-Object { "listed '$_', not listed '$($RenamePairs[$_])'" }) -join '; '
            $restoreList = @($unlisted | ForEach-Object {
              $newFile = if ($RenameDestinations -contains $_) { $_ } else { $RenamePairs[$_] }
              "git restore --staged -- '$($newFile -replace "'", "''")'"
            }) -join '; '
            throw "Commit group '$($spec.Name)' lists one side of a rename: $pairList. Git pairs files that look alike, so check that the other path is yours. If it is, list both paths or pass -AcceptRenamePartner. If it is not yours, unstage the new file with $restoreList, then repeat the call."
          }
          $partners = @($unlisted | ForEach-Object { $RenamePairs[$_] })
          Write-Information "Adding rename partner(s) to group '$($spec.Name)': $($partners -join ', ')" -InformationAction Continue
          $matched = @(@($matched) + $partners | Sort-Object -Unique)
        }

        foreach ($path in $matched) {
          if ($assigned.Contains($path)) {
            throw "Changed path '$path' matches more than one commit group."
          }
          [void]$assigned.Add($path)
        }

        [void]$plans.Add([PSCustomObject]@{
          Name = if ([string]::IsNullOrWhiteSpace($spec.Name)) { ($spec.Patterns -join ', ') } else { $spec.Name }
          Paths = @($matched)
          Message = [string]$spec.Message
        })
      }

      $unmatched = @($ChangedPaths | Where-Object { -not $assigned.Contains($_) })
      if ($unmatched.Count -gt 0) {
        Write-Information "Leaving $($unmatched.Count) changed path(s) unstaged because they are not in -Groups." -InformationAction Continue
      }

      return @($plans)
    }

    function Resolve-GitCommitAutomaticGroupPlan {
      param(
        [Parameter(Mandatory)]
        [string[]] $ChangedPaths,

        [hashtable] $RenamePairs = @{},

        [string[]] $RenameDestinations = @()
      )

      # Group a rename source with its destination's scope so the move lands in one commit.
      $scopeOf = {
        $path = [string]$_
        if ($RenamePairs.ContainsKey($path) -and $RenameDestinations -notcontains $path) {
          Get-GitCommitScopeName -Path $RenamePairs[$path]
        } else {
          Get-GitCommitScopeName -Path $path
        }
      }

      $plans = foreach ($group in ($ChangedPaths | Group-Object -Property $scopeOf)) {
        [PSCustomObject]@{
          Name = [string]$group.Name
          Paths = @($group.Group | Sort-Object -Unique)
          Message = ''
        }
      }

      return @($plans | Sort-Object -Property Name)
    }

    function Assert-GitCommitNoSensitivePath {
      param(
        [Parameter(Mandatory)]
        [string[]] $CandidatePaths
      )

      $sensitiveFound = @($CandidatePaths | Where-Object {
        $name = [System.IO.Path]::GetFileName($_)
        $name -eq '.env' -or
        $name -like '*.secret' -or
        $name -like '*.key' -or
        $_ -match '(^|[\/])node_modules([\/]|$)' -or
        $_ -match '(^|[\/])bin([\/]|$)' -or
        $_ -match '(^|[\/])obj([\/]|$)'
      })

      if ($sensitiveFound.Count -gt 0) {
        $message = "Commit blocked: sensitive or generated files detected. $($sensitiveFound -join ', ')"
        throw $message
      }
    }

    function Add-GitCommitCoAuthorFooter {
      param(
        [Parameter(Mandatory)]
        [string] $CommitMessage,

        [Parameter(Mandatory)]
        [string] $Footer
      )

      if ($CommitMessage -match '(?im)^Co-Authored-By:') {
        return $CommitMessage
      }

      $trimmed = $CommitMessage.TrimEnd()
      return "$trimmed`n`n$Footer"
    }

    function Read-GitCommitMessage {
      param(
        [Parameter(Mandatory)]
        [string] $Prompt
      )

      Write-Information $Prompt -InformationAction Continue
      Write-Information '  Format: <type>(<scope>): <summary>' -InformationAction Continue
      Write-Information '  Types: feat fix refactor docs test chore style perf ci' -InformationAction Continue
      Write-Information '  Press ENTER on a blank line to finish.' -InformationAction Continue

      $lines = [System.Collections.Generic.List[string]]::new()
      while ($true) {
        $line = Read-Host
        if ($line -eq '') {
          break
        }
        $lines.Add($line)
      }

      return ($lines -join "`n")
    }

    function Assert-GitCommitMessage {
      param(
        [Parameter(Mandatory)]
        [string] $CommitMessage
      )

      if ([string]::IsNullOrWhiteSpace($CommitMessage)) {
        throw 'Commit message cannot be empty.'
      }

      $firstLine = ($CommitMessage -split "`r?`n")[0]
      if ($firstLine.Length -gt 72) {
        Write-Information "Warning: summary line is $($firstLine.Length) chars (max 72)." -InformationAction Continue
      }
    }

    function Invoke-GitCommitLockGuard {
      param(
        [Parameter(Mandatory)]
        [string] $Path
      )

      if (-not $SkipLockFileGuard) {
        Assert-LockFilesClean -RepoPath $Path -ThrowOnFailure | Out-Null
      } else {
        Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Verbose -Message 'Skipping Assert-LockFilesClean by explicit caller request.'
      }
    }

    function Invoke-GitCommitForPlan {
      param(
        [Parameter(Mandatory)]
        [PSCustomObject] $Plan,

        [Parameter(Mandatory)]
        [string] $Path
      )

      $messageToUse = $Plan.Message
      if ([string]::IsNullOrWhiteSpace($messageToUse)) {
        $messageToUse = Read-GitCommitMessage -Prompt "Enter Conventional Commits message for group '$($Plan.Name)'."
      }
      Assert-GitCommitMessage -CommitMessage $messageToUse
      $messageToUse = Add-GitCommitCoAuthorFooter -CommitMessage $messageToUse -Footer $CoAuthorFooter

      Invoke-GitCommitLockGuard -Path $Path

      if ($PSCmdlet.ShouldProcess($Path, "stage and commit group '$($Plan.Name)'")) {
        & git reset --mixed --quiet 2>&1 | Out-Null
        if ($LASTEXITCODE -ne 0) {
          throw "git reset failed before staging group '$($Plan.Name)'."
        }

        # Literal pathspecs: '[' in a file name is not a wildcard.
        & git --literal-pathspecs add -- @($Plan.Paths) 2>&1 | Out-Null
        if ($LASTEXITCODE -ne 0) {
          throw "git add failed for group '$($Plan.Name)'."
        }

        & git diff --cached --quiet --exit-code 2>&1 | Out-Null
        if ($LASTEXITCODE -eq 0) {
          throw "Commit group '$($Plan.Name)' has no staged changes after git add."
        }

        & git commit -m $messageToUse 2>&1 | ForEach-Object { Write-Information $_ -InformationAction Continue }
        if ($LASTEXITCODE -ne 0) {
          throw "git commit failed for group '$($Plan.Name)' with exit code $LASTEXITCODE."
        }

        $commitState.Committed++

        $result = & git log --oneline -1 2>&1
        Write-Information "Committed group '$($Plan.Name)': $result" -InformationAction Continue
      }
    }
  }

  process {
    try {
      Push-Location $RepoPath

      $topLevel = Invoke-GitCommitQuery -Arguments @('rev-parse', '--show-toplevel')
      $repoRoot = ([string](@($topLevel.Output) | Select-Object -First 1)).Trim()
      if ($topLevel.ExitCode -ne 0 -or [string]::IsNullOrWhiteSpace($repoRoot)) {
        throw "RepoPath '$RepoPath' is not inside a git worktree. $($topLevel.ErrorText)"
      }
      # Every path below is relative to the root, also when RepoPath is a subfolder.
      Set-Location -LiteralPath $repoRoot

      $status = & git status --short 2>&1
      $log = & git log --oneline -5 2>&1
      $branch = & git branch --show-current 2>&1
      $changedPaths = @(Get-GitCommitChangedPath)
      # Read renames before any `git reset` below, which would turn a staged rename back
      # into an untracked destination and an unstaged deletion.
      $renameInfo = Get-GitCommitRenamePair

      Write-Information '' -InformationAction Continue
      Write-Information '=== git status --short ===' -InformationAction Continue
      $status | ForEach-Object { Write-Information $_ -InformationAction Continue }
      Write-Information '' -InformationAction Continue
      Write-Information '=== git log (last 5) ===' -InformationAction Continue
      $log | ForEach-Object { Write-Information $_ -InformationAction Continue }
      Write-Information '' -InformationAction Continue
      Write-Information "Current branch: $branch" -InformationAction Continue
      Write-Information '' -InformationAction Continue

      if ($changedPaths.Count -eq 0) {
        throw 'No changed paths found to commit.'
      }

      Assert-GitCommitNoSensitivePath -CandidatePaths $changedPaths

      $hasExplicitGroups = ($Groups.Count -gt 0)
      if ($hasExplicitGroups) {
        $plans = @(Resolve-GitCommitExplicitGroupPlan -InputGroups $Groups -ChangedPaths $changedPaths -RenamePairs $renameInfo.Pairs -RenameDestinations $renameInfo.Destinations -Root $repoRoot)
      } else {
        $plans = @(Resolve-GitCommitAutomaticGroupPlan -ChangedPaths $changedPaths -RenamePairs $renameInfo.Pairs -RenameDestinations $renameInfo.Destinations)
        if ($plans.Count -gt 1 -and -not $ForceSingleCommit) {
          if (-not [string]::IsNullOrWhiteSpace($Message)) {
            $scopeList = ($plans | ForEach-Object { $_.Name }) -join ', '
            throw "Working tree spans multiple change groups ($scopeList). Pass -Groups with one message per group, or pass -ForceSingleCommit to intentionally create one commit."
          }
        }

        if ($plans.Count -eq 1 -or $ForceSingleCommit) {
          $plans = @([PSCustomObject]@{
            Name = if ($plans.Count -eq 1) { $plans[0].Name } else { 'all changes' }
            Paths = @($changedPaths)
            Message = $Message
          })
        }
      }

      $commitState = @{ Committed = 0 }
      foreach ($plan in $plans) {
        Invoke-GitCommitForPlan -Plan $plan -Path $repoRoot
      }

      # Nothing committed (-WhatIf or declined): leave the caller's staging alone.
      if ($commitState.Committed -gt 0) {
        & git reset --mixed --quiet 2>&1 | Out-Null
        if ($LASTEXITCODE -ne 0) {
          throw 'git reset failed after commit completion.'
        }
      }
    } catch {
      $errorMessage = "Invoke-GitCommit failed: $($_.Exception.Message)"
      Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Error -Message $errorMessage
      throw
    } finally {
      Pop-Location
    }
  }

  end {
    Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Debug -Message 'Leaving function'
  }
}
