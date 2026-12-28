<#
.SYNOPSIS
    Finalize a planning session: update status files, generate amendments, commit,
    merge into the sprint branch on this computer, and remove the worktree.

.DESCRIPTION
    Reads a completed planning session notebook (Decision fields filled in),
    then automates the post-session artifact updates per Explainer 0000.

    The 6-phase planning process (Status Capture, AI Conversation Analysis,
    Scope Creep Review, Cross-Phase Reconciliation, Sprint Planning, and
    Conversation Bookmark) is performed by the facilitator. This cmdlet
    handles the mechanical file updates and Git operations afterward:

      1. Reads Session, BranchName, IssueNumber, WorktreePath, PlanningRoot and StartBranch
         from the notebook header
      2. Updates Status in ScopeCreep-Inbox.md for every decided idea
      3. Appends adopted ideas to ScopeCreep-Adopted.md (table row + full entry)
      4. Appends deferred ideas to ScopeCreep-Deferred.md (with TriggerCondition)
      5. Generates amendment blocks → ReplanningNotebooks\YYYY-MM-DD-Amendments.md
      6. Discovers all planning artifacts (Modernization Plan, TASKS.md, the
         sprint task HTML set, Sprint-Duration-Log.md, AI Conversation Analysis,
         Conversation Bookmark, README.md) and includes them in the commit
      7. Stages and commits ALL changes in the session worktree
      8. Merges the session branch into the branch the session started from, in the
         sprint _Planning worktree. Nothing is pushed, and no pull request is made
      9. Closes the session's GitHub issue
     10. Removes the session worktree, if it holds no changed or new files. Its branch is kept.
         Files that Git ignores are deleted with it
     11. Prints next-step instructions

    All edits target the session worktree. The sprint _Planning worktree is not touched until
    the merge, and the merge changes only the files that the session changed. It never
    stashes, resets or commits other work there. The function stops before the merge, changes
    nothing in the sprint worktree and keeps the session worktree if:
      - a file that the merge would change has uncommitted changes there, is read-only, or is
        open in another program;
      - the sprint branch has new commits that conflict with the session;
      - the merged scope-creep lists would hold an SC number twice, or lack one or a decision;
      - another branch is checked out there, or it moves to another commit during the merge.
    The error names the files. When the cause is solved, run the same command again: decisions
    are recorded only once, and the second run continues with the commit and merge.
.PARAMETER SessionFile
    Full path to the completed session doc, or its file name. A file name is looked up in the
    current folder, in the session's own worktree beside the _Planning folder, and then in the
    _Planning folder.

.PARAMETER PlanningRoot
    Explicit _Planning folder. By default the function uses the one recorded in the session doc.
    Needed for a session doc written before that was recorded.

.PARAMETER PlanFile
    Modernization Plan path (AceCommander-Modernization-Plan.md). Used for display/instructions text only.

.PARAMETER SkipGitHub
    Do not close the session's GitHub issue. Nothing else uses GitHub.

.PARAMETER SkipWorktreeRemove
    Leave the worktree in place after the merge (useful for post-session review).
.PARAMETER SkipLockFileGuard
    Explicitly bypasses Assert-LockFilesClean before the commit. Use
    only when packages.lock.json drift has been separately reviewed and the
    bypass reason is recorded in the session notes.

.PARAMETER GhRepo
    GitHub repo owner/name. Auto-detected via gh repo view if omitted.

.OUTPUTS
    [void]

.EXAMPLE
    Complete-PlanningSession -SessionFile 2026-03-16-Session.md
    # Full run: commit → local merge → close the issue → cleanup.

.EXAMPLE
    Complete-PlanningSession -SessionFile 2026-03-16-Session.md -SkipGitHub
    # The same, but the GitHub issue is left open.

.EXAMPLE
    Complete-PlanningSession -SessionFile 2026-03-16-Session.md -WhatIf
    # Dry run — shows what would change.

.NOTES
    AI assisted using Powershell.instructions.md as guidelines

.LINK
    https://github.com/whertzing/ATAP.Utilities
#>
  function Complete-PlanningSession {
    [CmdletBinding(SupportsShouldProcess = $true, ConfirmImpact = 'Medium')]
    [OutputType([void])]
    param(
      [Parameter(Mandatory = $true, Position = 0)]
      [ValidateNotNullOrEmpty()]
      [string] $SessionFile,

      [Parameter(Mandatory = $false)]
      [string] $PlanFile,

      [Parameter(Mandatory = $false)]
      [switch] $SkipGitHub,

      [Parameter(Mandatory = $false)]
      [switch] $SkipWorktreeRemove,

      [Parameter(Mandatory = $false)]
      [switch] $SkipLockFileGuard,

      [Parameter(Mandatory = $false)]
      [string] $GhRepo = '',

      [Parameter(Mandatory = $false)]
      [string] $PlanningRoot
    )

    begin {
      $fn = $MyInvocation.MyCommand.Name
      $mn = $MyInvocation.MyCommand.ModuleName

      Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Debug -Message 'Entering function'

      # Check and populate simple parameter (snippet: CheckAndPopulateSimpleParameter, param: SessionFile)
      $SessionFile = Get-PVal -ParameterName SessionFile -originalPSBoundParameters $PSBoundParameters -dottedPath SessionFile -DefaultValue $SessionFile

      # Check and populate simple parameter (snippet: CheckAndPopulateSimpleParameter, param: PlanFile)
      $PlanFile = Get-PVal -ParameterName PlanFile -originalPSBoundParameters $PSBoundParameters -dottedPath PlanFile -DefaultValue $PlanFile

      # Check and populate simple parameter (snippet: CheckAndPopulateSimpleParameter, param: GhRepo)
      $GhRepo = Get-PVal -ParameterName GhRepo -originalPSBoundParameters $PSBoundParameters -dottedPath GhRepo -DefaultValue $GhRepo

      # ── Private helpers ────────────────────────────────────────────────────────

      function invokeGit {
        param([string]$WorkDir, [string[]]$GitArgs)
        if ($WhatIfPreference) {
          Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Debug -Message "[WhatIf] git -C '$WorkDir' $($GitArgs -join ' ')"
          return
        }
        $result = & git -C $WorkDir @GitArgs 2>&1
        if ($LASTEXITCODE -ne 0) { throw "git $($GitArgs -join ' ') failed`n$result" }
        return $result
      }

      # Runs gh in the _Planning folder, because gh looks at the repository of the current folder.
      function invokeGh {
        param([string[]]$GhArgs)
        Push-Location -LiteralPath $planningRoot
        try { $result = & gh @GhArgs 2>&1 } finally { Pop-Location }
        if ($LASTEXITCODE -ne 0) { throw "gh $($GhArgs[0..1] -join ' ') failed`n$result" }
        return $result
      }

      # The SC numbers in the headings of each scope-creep list in a commit.
      function getListIds {
        param([string]$Commit)
        $ids = @{ Inbox = @(); Adopted = @(); Deferred = @() }
        $lines = & git -C $planningRoot grep --no-line-number --no-column --no-color -E '^#+[[:space:]]+SC-[0-9]+' $Commit -- ScopeCreepManagement 2>&1
        if ($LASTEXITCODE -gt 1) { throw "git grep failed`n$lines" }
        foreach ($line in $lines) {
          if ("$line" -match '/ScopeCreep-(Inbox|Adopted|Deferred)\.md:#+\s+(SC-\d+\S*)') { $ids[$Matches[1]] += $Matches[2] }
        }
        return $ids
      }

      # A merge without a text conflict can still spoil the lists: the same number added on both sides,
      # or an item that one side moved and the other changed. Throws if the result has such a fault.
      function assertListsMerged {
        param([string]$StartHead, [string]$SessionHead, [string]$Target)
        $base = "$(invokeGit $planningRoot @('merge-base', $StartHead, $SessionHead))".Trim()
        $before, $start, $session, $result = $base, $StartHead, $SessionHead, $Target | ForEach-Object { getListIds $_ }
        $faults = @(
          foreach ($list in 'Inbox', 'Adopted', 'Deferred') {
            foreach ($group in @($result[$list] | Group-Object -CaseSensitive | Where-Object Count -GT 1)) {
              # Older lists hold some numbers twice, and a session can defer an item again. A session adds nothing to the inbox.
              $known = @($start[$list] -ceq $group.Name).Count
              if ($list -ne 'Inbox') { $known = [Math]::Max($known, @($session[$list] -ceq $group.Name).Count) }
              if ($group.Count -gt [Math]::Max(1, $known)) { "$($group.Name) is $($group.Count) times in ScopeCreep-$list.md" }
            }
            foreach ($id in @($start[$list] | Select-Object -Unique)) {
              if ($id -cnotin $result[$list]) { "$id is missing from ScopeCreep-$list.md" }
            }
            # The sprint branch may have moved an item to another list.
            foreach ($id in @($session[$list] | Select-Object -Unique)) {
              if ($id -cnotin $start[$list] -and $id -cnotin @($result.Values | ForEach-Object { $_ })) { "$id is missing from the lists" }
            }
          }
          $old = @($before.Values | ForEach-Object { $_ })
          $sessionIds = @($session.Values | ForEach-Object { $_ })
          foreach ($id in @($start.Values | ForEach-Object { $_ } | Select-Object -Unique)) {
            if ($id -cnotin $old -and $id -cin $sessionIds) { "$id was added on both sides" }
          }
          # Every decision must be in the merged inbox. It is not if the sprint branch gave the item
          # another number, or if it was ticked after the decisions were recorded.
          $statuses = @{}
          $current = ''
          foreach ($line in @(invokeGit $planningRoot @('show', "${Target}:ScopeCreepManagement/ScopeCreep-Inbox.md"))) {
            if ("$line" -match '^#+\s+(SC-\d+\S*)') { $current = $Matches[1] }
            elseif ($current -and "$line" -match '^- \*\*Status\*\*:\s*(\w+)') { $statuses[$current] = @($statuses[$current]) + $Matches[1] }
          }
          $names = @{ Adopt = 'Adopted'; Defer = 'Deferred'; Reject = 'Rejected' }
          foreach ($item in $decided) {
            $wanted = $names[$item.Decision]
            if ($wanted -notin $statuses[$item.ScId]) { "$($item.ScId) is $wanted in the session document but not in ScopeCreep-Inbox.md" }
          }
        )
        if ($faults) {
          throw "The merged scope-creep lists would be wrong: $(($faults | Select-Object -Unique) -join '; '). To solve that, run: git -C '$workDir' merge '$startBranch', correct the lists or the session document there, and commit."
        }
      }

      # Merges the session branch into the start branch, in the sprint worktree. The result is made
      # first, without touching any folder. The folder is then only moved forward to it, which leaves
      # every other file, staged or not, as it is. Throws, with that folder unchanged, if it cannot.
      function mergeSession {
        $current = "$(invokeGit $planningRoot @('branch', '--show-current'))".Trim()
        if ($current -cne $startBranch) { throw "'$planningRoot' is on branch '$current', not on '$startBranch'." }
        $startHead = "$(invokeGit $planningRoot @('rev-parse', 'HEAD'))".Trim()
        $sessionHead = "$(invokeGit $workDir @('rev-parse', 'HEAD'))".Trim()
        $target = $sessionHead

        & git -C $planningRoot merge-base --is-ancestor $target $startHead 2>&1 | Out-Null
        if ($LASTEXITCODE -eq 0) { return }   # merged by an earlier run

        & git -C $planningRoot merge-base --is-ancestor $startHead $target 2>&1 | Out-Null
        if ($LASTEXITCODE -ne 0) {
          # The start branch has new commits since the session began.
          $merged = @(& git -c core.quotepath=false -C $planningRoot merge-tree --write-tree --name-only --no-messages $startHead $target 2>$null)
          if ($LASTEXITCODE -eq 1) {
            throw "These files have conflicting changes in '$startBranch': $(($merged | Select-Object -Skip 1) -join ', '). To solve that, run: git -C '$workDir' merge '$startBranch', edit the files, and commit there."
          }
          if ($LASTEXITCODE -ne 0) { throw "Git could not combine the session with '$startBranch' (git merge-tree, exit code $LASTEXITCODE)." }
          $target = "$(invokeGit $planningRoot @('commit-tree', $merged[0], '-p', $startHead, '-p', $target, '-m', "plan($sessionId): merge $branchName into $startBranch"))".Trim()
        }

        assertListsMerged -StartHead $startHead -SessionHead $sessionHead -Target $target
        $files = @(invokeGit $planningRoot @('-c', 'core.quotepath=false', 'diff', '--name-only', '--no-renames', $startHead, $target))
        if ($files.Count -eq 0) { return }
        $status = @('-c', 'core.quotepath=false', '--literal-pathspecs', 'status', '--porcelain', '--untracked-files=all', '--ignored', '--') + $files
        # A save in progress must not fall between the check and the merge.
        $lock = Enter-ScopeCreepLock
        try {
          $uncommitted = @(invokeGit $planningRoot $status)
          if ($uncommitted) {
            throw "These files have uncommitted changes in '$planningRoot': $(($uncommitted | ForEach-Object { "$_".Substring(3) }) -join ', '). Commit them, or ask the chat that made them to."
          }
          # Git replaces the files one by one, and stops half way if another program holds one of them.
          $inUse = @(foreach ($file in $files) {
              $path = Join-Path $planningRoot $file
              if (Test-Path -LiteralPath $path -PathType Leaf) {
                try { [System.IO.File]::Open($path, 'Open', 'ReadWrite', 'None').Dispose() } catch { $file }
              }
            })
          if ($inUse) { throw "These files in '$planningRoot' are read-only or open in another program: $($inUse -join ', ')." }
          # The result fits only the commit and the branch that it was made for. Git itself refuses
          # if a commit is added after this check.
          $nowBranch = "$(invokeGit $planningRoot @('branch', '--show-current'))".Trim()
          $nowHead = "$(invokeGit $planningRoot @('rev-parse', 'HEAD'))".Trim()
          if ($nowBranch -cne $startBranch -or $nowHead -cne $startHead) {
            throw "'$planningRoot' changed to another commit or branch during the merge; now it is on '$nowBranch' at $nowHead."
          }
          try {
            invokeGit $planningRoot @('merge', '--ff-only', '--no-autostash', $target) | Out-Null
          } catch {
            $partial = @(invokeGit $planningRoot $status)
            throw "Git refused the last step: $_$(if ($partial) { "`nThese files in '$planningRoot' now differ from the last commit: $(($partial | ForEach-Object { "$_".Substring(3) }) -join ', '). If they hold only this session's changes, Git stopped half way: undo or commit those changes. Otherwise another chat changed them." })"
          }
          # Another branch can have been checked out just before the last step.
          & git -C $planningRoot merge-base --is-ancestor $target "refs/heads/$startBranch" 2>&1 | Out-Null
          if ($LASTEXITCODE -ne 0) {
            throw "The last step changed branch '$("$(invokeGit $planningRoot @('branch', '--show-current'))".Trim())' instead, because it was checked out in '$planningRoot' at that moment."
          }
        } finally {
          $lock.ReleaseMutex()
          $lock.Dispose()
        }
      }

      # Stops after the decisions are recorded but before they are merged.
      function stopBeforeMerge {
        param([string]$Problem)
        throw ("The decisions are recorded in '$workDir', but they are not merged into '$startBranch'. $Problem`n" +
          'The session worktree was kept. When this is solved, run the same command again; the decisions will not be recorded twice.')
      }

      # Source-only fallbacks; a normal module import has loaded these.
      if (-not (Get-Command -Name 'Resolve-PlanningWorktreeRoot' -ErrorAction SilentlyContinue)) {
        Import-Module ATAP.Utilities.BuildTooling.GitWorktree.PowerShell -MinimumVersion 0.1.3 -ErrorAction Stop
      }
      foreach ($helper in @('Test-ByteArrayEqual', 'Save-FileIfUnchanged', 'Enter-ScopeCreepLock', 'Get-ScopeCreepItemLayout', 'Resolve-SessionPlanningRoot')) {
        if (-not (Get-Command -Name $helper -ErrorAction SilentlyContinue)) {
          . (Join-Path -Path $PSScriptRoot -ChildPath "..\private\$helper.ps1")
        }
      }

      # Set the status of every decided item in one save. Nothing is saved if any item is unclear.
      function updateStatusesInFile {
        [CmdletBinding(SupportsShouldProcess)]
        param(
          [string] $FilePath,
          [object[]] $Updates   # ScId, NewStatus, and optionally ExtraField with ExtraValue
        )

        $lock = Enter-ScopeCreepLock
        try {
          $originalBytes = [System.IO.File]::ReadAllBytes($FilePath)
          $encoding = [System.Text.UTF8Encoding]::new($false, $true)
          $text = $encoding.GetString($originalBytes)

          foreach ($update in $Updates) {
            if ($text -notmatch "(?m)^##\s+$([regex]::Escape($update.ScId))(?![\w-])") {
              Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Important -Tag 'Warning' -Message "$($update.ScId) is not in $FilePath; its status was not recorded there."
              continue
            }
            $layout = Get-ScopeCreepItemLayout -Text $text -ItemId $update.ScId
            $statusFields = @($layout.Fields | Where-Object { $_.Name -ceq 'Status' })
            if ($statusFields.Count -ne 1) {
              throw "$($update.ScId) has $($statusFields.Count) Status fields in $FilePath; expected one. Nothing was changed."
            }
            $field = $statusFields[0]
            $extraFields = @($layout.Fields | Where-Object { $update.ExtraField -and $_.Name -ceq $update.ExtraField })
            if ($extraFields.Count -gt 1) {
              throw "$($update.ScId) has $($extraFields.Count) $($update.ExtraField) fields in $FilePath; expected at most one. Nothing was changed."
            }
            $lines = [regex]::new('^(- \*\*Status\*\*:)[ \t]*\w*').Replace($field.Raw, { param($match) "$($match.Groups[1].Value) $($update.NewStatus)" })
            if ($extraFields.Count -eq 0 -and $update.ExtraField -and $update.ExtraValue) {
              $newLine = if ($text.IndexOf("`r`n", $field.Start) -eq $text.IndexOf("`n", $field.Start) - 1) { "`r`n" } else { "`n" }
              $lines += "$newLine- **$($update.ExtraField)**: $($update.ExtraValue)"
            }
            $edits = @([pscustomobject]@{ Start = $field.Start; Length = $field.Raw.Length; Text = $lines })
            if ($extraFields.Count -eq 1 -and $update.ExtraValue) {
              # An earlier session's answer: replace it, with its indented lines. A blank new answer leaves it.
              $old = [regex]::Match($extraFields[0].Raw, '\A[^\r\n]*(?:\r?\n[ \t]+[^\s][^\r\n]*)*')
              $edits += [pscustomobject]@{ Start = $extraFields[0].Start; Length = $old.Length; Text = "- **$($update.ExtraField)**: $($update.ExtraValue)" }
            }
            foreach ($edit in @($edits | Sort-Object Start -Descending)) {
              $text = $text.Remove($edit.Start, $edit.Length).Insert($edit.Start, $edit.Text)
            }
          }

          $summary = @($Updates | ForEach-Object { "$($_.ScId) → $($_.NewStatus)" }) -join ', '
          if ($PSCmdlet.ShouldProcess($FilePath, "Update Status: $summary")) {
            Save-FileIfUnchanged -Path $FilePath -ExpectedBytes $originalBytes -NewBytes $encoding.GetBytes($text)
          }
        } finally {
          $lock.ReleaseMutex()
          $lock.Dispose()
        }
      }
    }

    process {
      try {
        Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Important -Message 'COMPLETE PLANNING SESSION'

        # ════════════════════════════════════════════════════════════════════════
        # 1.  Locate the _Planning repo and resolve the session file
        # ════════════════════════════════════════════════════════════════════════

        if (-not (Test-Path -LiteralPath $SessionFile -PathType Leaf) -and -not [System.IO.Path]::IsPathRooted($SessionFile)) {
          $searchRoot = (Resolve-SessionPlanningRoot -PlanningRoot $PlanningRoot -ScriptRoot $PSScriptRoot).PlanningRoot
          # Start-PlanningSession gives the document and the session's worktree the same date and time.
          $suffix = if ((Split-Path $SessionFile -Leaf) -match '^(\d{4})-(\d{2})-(\d{2})(-\d{6})?-Session\.md$') { "$($Matches[1])$($Matches[2])$($Matches[3])$($Matches[4])" }
          $folders = @(
            if ($suffix) { Join-Path (Split-Path $searchRoot -Parent) "_Planning-ws-$suffix" 'ReplanningNotebooks' }
            Join-Path $searchRoot 'ReplanningNotebooks'
            $searchRoot
          )
          $found = $folders | ForEach-Object { Join-Path $_ $SessionFile } | Where-Object { Test-Path -LiteralPath $_ -PathType Leaf } | Select-Object -First 1
          if (-not $found) { throw "Session file not found: $SessionFile. Looked in the current folder and in: $($folders -join '; '). Give its full path." }
          $SessionFile = $found
        }

        if (-not (Test-Path -LiteralPath $SessionFile -PathType Leaf)) {
          throw "Session file not found: $SessionFile"
        }
        $SessionFile = (Resolve-Path -LiteralPath $SessionFile).ProviderPath

        Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Verbose -Message "Session file: $SessionFile"
        $sessionContent = Get-Content -LiteralPath $SessionFile -Raw -ErrorAction Stop

        # ── Extract Git metadata from session doc header ────────────────────────
        function getHeaderField([string]$Field) {
          if ($sessionContent -match "\|\s*\*\*$Field\*\*\s*\|\s*([^|`n]+)") {
            return $Matches[1].Trim()
          }
          return ''
        }

        $sessionId = getHeaderField 'Session'
        if (-not $sessionId) { $sessionId = getHeaderField 'SessionId' }
        $sessionDate = getHeaderField 'Date'
        if (-not $sessionDate) {
          $sessionDate = if ($SessionFile -match '(\d{4}-\d{2}-\d{2})') { $Matches[1] } else { Get-Date -Format 'yyyy-MM-dd' }
        }
        $branchName = getHeaderField 'BranchName'
        $issueNumber = [int](getHeaderField 'IssueNumber')
        $worktreePath = getHeaderField 'WorktreePath'
        $prevEnd = (getHeaderField 'PreviousProjectEnd') -replace '_.*_', '' | ForEach-Object { $_.Trim() }
        if (-not $prevEnd) { $prevEnd = 'Week 23' }

        Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Debug -Message "SessionId=$sessionId  Branch=$(if ($branchName) { $branchName } else { '(not set)' })  Issue=$(if ($issueNumber -gt 0) { "#$issueNumber" } else { 'none' })  Worktree=$(if ($worktreePath) { $worktreePath } else { '(not set)' })"

        # ── Resolve paths ─────────────────────────────────────────────────────────
        if (-not $PlanningRoot) { $PlanningRoot = getHeaderField 'PlanningRoot' }
        if (-not $PlanningRoot) {
          throw "'$SessionFile' does not record its _Planning folder. Nothing was changed. Pass -PlanningRoot with the folder that the session was started from."
        }
        $planningRoot = (Resolve-SessionPlanningRoot -PlanningRoot $PlanningRoot -ScriptRoot $PSScriptRoot).PlanningRoot
        $recordedRoot = getHeaderField 'PlanningRoot'
        if ($recordedRoot -and [System.IO.Path]::GetFullPath("$recordedRoot\") -ne [System.IO.Path]::GetFullPath("$planningRoot\")) {
          throw "The session was started from '$recordedRoot', not from '$planningRoot'. Nothing was changed."
        }

        $startBranch = getHeaderField 'StartBranch'
        if (-not $startBranch) {
          throw "'$SessionFile' does not record the branch that the session started from. Nothing was changed."
        }

        # Without its worktree there is nowhere safe to work: the _Planning folder itself can hold other work.
        if (-not $worktreePath -or -not (Test-Path -LiteralPath $worktreePath -PathType Container)) {
          throw "The session worktree '$worktreePath' named in '$SessionFile' was not found. Nothing was changed."
        }
        $workDir = $worktreePath
        $documentName = [System.IO.Path]::GetRelativePath($workDir, $SessionFile).Replace('\', '/')
        if ([System.IO.Path]::IsPathRooted($documentName) -or $documentName.StartsWith('../')) {
          throw "'$SessionFile' is not in its session worktree '$workDir'. Nothing was changed. Use the document in that worktree."
        }
        if ($branchName) {
          $workBranch = "$(& git -C $workDir branch --show-current 2>$null)".Trim()
          if ($workBranch -cne $branchName) {
            throw "The session worktree '$workDir' is on branch '$workBranch', not on '$branchName'. Nothing was changed."
          }
          $currentBranch = "$(& git -C $planningRoot branch --show-current 2>$null)".Trim()
          if ($currentBranch -cne $startBranch) {
            throw "'$planningRoot' is on branch '$currentBranch', not on '$startBranch', where the session started. Nothing was changed."
          }
          $unsolved = @(& git -c core.quotepath=false -C $workDir diff --name-only --diff-filter=U 2>$null)
          if ($unsolved) {
            throw "The session worktree '$workDir' has unsolved merge conflicts: $($unsolved -join ', '). Nothing was changed. Solve and commit them, and run the same command again."
          }
        }

        # An earlier run may have recorded the decisions, and may even have merged them. The document
        # reaches the start branch only with the merge.
        $alreadyRecorded = [bool](getHeaderField 'DecisionsRecorded')
        $alreadyMerged = $false
        if ($alreadyRecorded -and $branchName) {
          & git -C $planningRoot cat-file -e "refs/heads/${startBranch}:$documentName" 2>&1 | Out-Null
          $alreadyMerged = $LASTEXITCODE -eq 0
        }

        $inboxPath = Join-Path $workDir 'ScopeCreepManagement' 'ScopeCreep-Inbox.md'
        $adoptedPath = Join-Path $workDir 'ScopeCreepManagement' 'ScopeCreep-Adopted.md'
        $deferredPath = Join-Path $workDir 'ScopeCreepManagement' 'ScopeCreep-Deferred.md'
        $sessionsDirWt = Join-Path $workDir 'ReplanningNotebooks'
        if (-not (Test-Path $sessionsDirWt)) { New-Item -ItemType Directory -Path $sessionsDirWt | Out-Null }

        if (-not $PlanFile) {
          $found = Get-ChildItem $workDir -Filter 'AceCommander-Modernization-Plan.md' -ErrorAction SilentlyContinue |
            Select-Object -First 1
          $PlanFile = if ($found) { $found.FullName } else { Join-Path $workDir 'AceCommander-Modernization-Plan.md' }
        }

        # ════════════════════════════════════════════════════════════════════════
        # 2.  Parse decisions from the session doc
        # ════════════════════════════════════════════════════════════════════════

        Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Verbose -Message 'Parsing decisions...'

        $blocks = [regex]::Split($sessionContent, '(?m)(?=^### SC-\d{4})')

        # Start-PlanningSession copies each description into the document, so a description can
        # contain what looks like another item, or a decision. A generated item starts with a
        # SuggestedBy line and its last section is "If Deferred"; a bare heading before that section
        # is description text.
        $generated = '\A### SC-\d{4}[^\n]*\n\s*> \*\*SuggestedBy\*\*'
        $decisionLine = '(?m)^\*\*Decision\*\*:'
        $lastSection = '(?m)^\*\*If Deferred\*\*:'
        $itemBlocks = [System.Collections.Generic.List[string]]::new()
        foreach ($block in @($blocks | Where-Object { $_ -match '\A### SC-\d{4}' })) {
          $insideDescription = $itemBlocks.Count -gt 0 -and $itemBlocks[-1] -match $generated -and
            $itemBlocks[-1] -notmatch $lastSection -and $block -notmatch $generated
          if ($insideDescription) { $itemBlocks[-1] += $block } else { $itemBlocks.Add($block) }
        }

        if (-not $itemBlocks) {
          Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Important -Tag 'Warning' -Message 'No SC-NNNN blocks found. If this is a TASKS.md-only session, continue.'
        }

        $decisions = foreach ($block in @($itemBlocks)) {
          if ($block -notmatch '\A### (SC-\d{4}) — ([^\n]+?)(?:\s*🔁[^\n]*)?(?:\n|\z)') { continue }
          $scId = $Matches[1]
          $title = $Matches[2].Trim()

          # In a generated item, read answers only from the last Decision line onwards, which is
          # after the description, and the decision itself only up to the next heading.
          $answers = $block
          $decisionText = $block
          if ($block -match $generated) {
            $decisionLines = [regex]::Matches($block, $decisionLine)
            $answers = if ($decisionLines.Count -gt 0) { $block.Substring($decisionLines[-1].Index) } else { '' }
            $decisionText = [regex]::Split($answers, '(?m)^\*\*(?!Decision\*\*:)')[0]
          }
          # An answer is on the same line as its label. One left empty, or still showing only the
          # form's _(hint)_, is blank.
          $F = { param([string]$Label)
            $value = if ($answers -match "- ${Label}:[ \t]*([^\r\n]+)") { $Matches[1].Trim() } else { '' }
            if ($value -match '^_\(.*\)_$') { '' } else { $value }
          }
          # A rationale may also start below its label, but the form's next line is not a rationale.
          $rationale = if ($answers -match '\*\*Rationale\*\*:(?>\s*)(?!\*\*If (?:Adopted|Deferred)\*\*:|- (?:InsertAt|ImpactWeeks|MilestonesAffected|NewProjectEnd|TasksAdded|Context|DeferredReason|DeferredUntil|TriggerCondition):|---[ \t]*(?:\r?\n|\z)|#+[ \t])([^\r\n]+)') { $Matches[1].Trim() } else { '' }

          $decision = ''
          if ($decisionText -match '\[x\]\s*Adopt') { $decision = 'Adopt' }
          elseif ($decisionText -match '\[x\]\s*Defer') { $decision = 'Defer' }
          elseif ($decisionText -match '\[x\]\s*Reject') { $decision = 'Reject' }
          elseif ($decisionText -match '\*\*Decision\*\*:\s*`?([A-Za-z]+)') { $decision = $Matches[1] }

          [PSCustomObject]@{
            ScId               = $scId
            Title              = $title
            Decision           = $decision
            Rationale          = $rationale
            InsertAt           = & $F 'InsertAt'
            ImpactWeeks        = & $F 'ImpactWeeks'
            MilestonesAffected = & $F 'MilestonesAffected'
            NewProjectEnd      = & $F 'NewProjectEnd'
            TasksAdded         = & $F 'TasksAdded'
            Context            = & $F 'Context'
            DeferredReason     = & $F 'DeferredReason'
            DeferredUntil      = & $F 'DeferredUntil'
            TriggerCondition   = & $F 'TriggerCondition'
            SuggestedBy        = if ($block -match '\*\*SuggestedBy\*\*:[ \t]*([^|\r\n]+)') { $Matches[1].Trim() } else { '' }
            SuggestedDate      = if ($block -match '\*\*Date\*\*:[ \t]*([^|\r\n]+)') { $Matches[1].Trim() } else { '' }
            Repo               = if ($block -match '\*\*Repo\*\*:[ \t]*([^|\r\n]+)') { $Matches[1].Trim() } else { '' }
            InitialSize        = if ($block -match '\*\*Size\*\*:[ \t]*([^|\r\n]+)') { $Matches[1].Trim() } else { '' }
            AdoptedDate        = $sessionDate
            SessionId          = $sessionId
          }
        }

        $undecided = @($decisions | Where-Object { $_.Decision -notin @('Adopt', 'Defer', 'Reject') })
        $decided = @($decisions | Where-Object { $_.Decision -in @('Adopt', 'Defer', 'Reject') })
        $adopted = @($decided | Where-Object Decision -EQ 'Adopt')
        $deferred = @($decided | Where-Object Decision -EQ 'Defer')
        $rejected = @($decided | Where-Object Decision -EQ 'Reject')

        if ($undecided) {
          Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Important -Tag 'Warning' -Message "Undecided (skipped): $(($undecided | ForEach-Object { $_.ScId }) -join ', ') — mark with [x] in the session doc and re-run if needed."
        }

        Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Important -Message "Adopted: $($adopted.Count)  Deferred: $($deferred.Count)  Rejected: $($rejected.Count)  Skipped: $($undecided.Count)"

        # Before anything is written, so that a failure here changes nothing.
        if (-not $SkipLockFileGuard) {
          Assert-LockFilesClean -RepoPath $workDir -ThrowOnFailure | Out-Null
        } else {
          Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Warning -Message 'Skipping Assert-LockFilesClean before planning commit by explicit caller request.'
        }

        # ════════════════════════════════════════════════════════════════════════
        # 3.  Apply decisions to files in the worktree
        # ════════════════════════════════════════════════════════════════════════

        Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Verbose -Message 'Updating status files...'

        $amendmentBlocks = [System.Text.StringBuilder]::new()
        $adoptedTableRows = [System.Text.StringBuilder]::new()
        $modifiedFiles = [System.Collections.Generic.List[string]]::new()

        $newlyAdopted, $newlyDeferred, $newlyRejected = $adopted, $deferred, $rejected
        if ($alreadyRecorded) {
          Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Important -Message 'An earlier run recorded the decisions; they are not recorded again.'
          $newlyAdopted, $newlyDeferred, $newlyRejected = @(), @(), @()
        }

        # A second session of the same day has the time in its document name, and so in this one.
        $amendmentsPrefix = if ((Split-Path $SessionFile -Leaf) -match '^(\d{4}-\d{2}-\d{2}(?:-\d{6})?)-Session\.md$') { $Matches[1] } else { $sessionDate }
        $amendmentsFile = Join-Path $sessionsDirWt "$amendmentsPrefix-Amendments.md"

        # All or nothing: if one of these files cannot be written, the others are put back as they were.
        $lock = Enter-ScopeCreepLock
        $originals = @{}
        try {
          foreach ($file in @($inboxPath, $adoptedPath, $deferredPath, $amendmentsFile, $SessionFile)) {
            # Null means that the file did not exist, and it is deleted again after a failure. A file that
            # exists but cannot be read must therefore get no entry at all.
            if (Test-Path -LiteralPath $file -PathType Leaf) {
              $originals[$file] = [System.IO.File]::ReadAllBytes($file)
            } else {
              $originals[$file] = $null
            }
          }

          # Statuses first: if an item is unclear, stop before anything has been written.
          $statusUpdates = @(
            foreach ($item in $newlyAdopted) { @{ ScId = $item.ScId; NewStatus = 'Adopted'; ExtraField = ''; ExtraValue = '' } }
            foreach ($item in $newlyDeferred) { @{ ScId = $item.ScId; NewStatus = 'Deferred'; ExtraField = 'DeferredReason'; ExtraValue = $item.DeferredReason } }
            foreach ($item in $newlyRejected) { @{ ScId = $item.ScId; NewStatus = 'Rejected'; ExtraField = ''; ExtraValue = '' } }
          )
          if ($statusUpdates.Count -gt 0) {
            updateStatusesInFile -FilePath $inboxPath -Updates $statusUpdates
            $modifiedFiles.Add($inboxPath)
          }

          foreach ($item in $newlyAdopted) {
            Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Important -Tag 'Adopt' -Message "ADOPT  $($item.ScId) — $($item.Title)"

            $adoptedEntry = @"

### $($item.ScId) — $($item.Title)

- **SuggestedBy**: $($item.SuggestedBy)
- **Context**: $($item.Context)
- **Rationale for adoption**: $($item.Rationale)
- **InsertedAt**: $($item.InsertAt)
- **ImpactWeeks**: $($item.ImpactWeeks)
- **MilestonesAffected**: $($item.MilestonesAffected)

---
"@
            if ($PSCmdlet.ShouldProcess($adoptedPath, "Append $($item.ScId)")) {
              Add-Content -LiteralPath $adoptedPath -Value $adoptedEntry -Encoding UTF8 -ErrorAction Stop
            }
            if ($adoptedPath -notin $modifiedFiles) { $modifiedFiles.Add($adoptedPath) }

            $projectEnd = if ($item.NewProjectEnd) { $item.NewProjectEnd } else { $prevEnd }
            $null = $adoptedTableRows.AppendLine(
              "| $($item.ScId) | $($item.Title) | $($item.SuggestedBy) | $($item.SuggestedDate) | " +
              "$($item.AdoptedDate) | $($item.SessionId) | $($item.InsertAt) | $($item.ImpactWeeks) | $projectEnd |")

            $milestoneLine = if ($item.MilestonesAffected -and $item.MilestonesAffected -notmatch '^\(') {
              "| MilestonesAffected | $($item.MilestonesAffected) |"
            } else { '' }
            $tasksAddedLine = if ($item.TasksAdded -and $item.TasksAdded -notmatch '^\(') {
              "| TasksAdded | $($item.TasksAdded) |"
            } else { '' }

            $null = $amendmentBlocks.AppendLine(@"

### ◈ $($item.ScId) — $($item.Title)

| Field | Value |
|-------|-------|
| SuggestedBy | $($item.SuggestedBy) |
| SuggestedDate | $($item.SuggestedDate) |
| AdoptedDate | $($item.AdoptedDate) |
| AdoptedIn | $($item.SessionId) ($sessionDate) |
| InsertedAt | $($item.InsertAt) |
| ImpactWeeks | $($item.ImpactWeeks) |
| PreviousProjectEnd | $prevEnd |
| NewProjectEnd | $($item.NewProjectEnd) |
$(if ($milestoneLine)  { $milestoneLine  + "`n" })$(if ($tasksAddedLine) { $tasksAddedLine + "`n" })
**Rationale:** $($item.Rationale)

**What Changed in the Plan:**

_(Fill in specific task additions and week shifts after editing the plan body)_

---
"@)
          }

          foreach ($item in $newlyDeferred) {
            Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Important -Tag 'Defer' -Message "DEFER  $($item.ScId) — $($item.Title)"

            $deferredEntry = @"

### $($item.ScId) — $($item.Title)

- **SuggestedBy**: $($item.SuggestedBy)
- **SuggestedDate**: $($item.SuggestedDate)
- **DeferredDate**: $sessionDate
- **DeferredIn**: $($item.SessionId)
- **Repo**: $($item.Repo)
- **InitialSize**: $($item.InitialSize)
- **DeferredUntil**: $($item.DeferredUntil)
- **DeferredReason**: $($item.DeferredReason)
- **TriggerCondition**: $($item.TriggerCondition)

---
"@
            if ($PSCmdlet.ShouldProcess($deferredPath, "Append $($item.ScId)")) {
              Add-Content -LiteralPath $deferredPath -Value $deferredEntry -Encoding UTF8 -ErrorAction Stop
            }
            if ($deferredPath -notin $modifiedFiles) { $modifiedFiles.Add($deferredPath) }
          }

          foreach ($item in $newlyRejected) {
            Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Important -Tag 'Reject' -Message "REJECT $($item.ScId) — $($item.Title)"
          }

          # ── Update adopted summary table ─────────────────────────────────────────
          if ($newlyAdopted.Count -gt 0 -and $adoptedTableRows.Length -gt 0 -and $PSCmdlet.ShouldProcess($adoptedPath, 'Update adopted summary table')) {
            $rows = $adoptedTableRows.ToString().TrimEnd()
            $current = Get-Content -LiteralPath $adoptedPath -Raw -ErrorAction Stop
            $newContent = $current -replace '\|\s*_\(none yet\)_\s*\|[^\n]*\n', ''
            $newContent = $newContent -replace '(<!-- Full entries appended)', "$rows`n`$1"
            Set-Content -LiteralPath $adoptedPath -Value $newContent -Encoding UTF8 -ErrorAction Stop
          }

          # ── Write amendments file ────────────────────────────────────────────────

          if ($newlyAdopted.Count -gt 0) {
            $planLeaf = if ($PlanFile) { Split-Path $PlanFile -Leaf } else { 'AceCommander-Modernization-Plan.md' }
            $amendHeader = @"
# Plan Amendments — $sessionDate ($sessionId)

Paste the blocks below into the ``## Scope-Creep Amendments`` section at the end of:
``$planLeaf``

After pasting, fill in **What Changed in the Plan** under each ◈ block with the
specific task additions and sprint-number shifts you made in the plan body.

---
"@
            $fullAmendments = $amendHeader + $amendmentBlocks.ToString()
            if ($PSCmdlet.ShouldProcess($amendmentsFile, 'Write amendments file')) {
              Set-Content -LiteralPath $amendmentsFile -Value $fullAmendments -Encoding UTF8 -ErrorAction Stop
              Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Important -Message "Amendments file: $amendmentsFile"
            }
            $modifiedFiles.Add($amendmentsFile)
          }

          # ── Mark session Complete ────────────────────────────────────────────────
          $updatedSession = $sessionContent -replace '(\| \*\*Status\*\* \| )In-Progress', '${1}Complete'
          if (-not $alreadyRecorded) {
            $updatedSession = [regex]::new('(?m)^(\| \*\*StartBranch\*\* \|[^\n]*\n)').Replace($updatedSession, "`$1| **DecisionsRecorded** | $(Get-Date -Format 'yyyy-MM-dd HH:mm') |`n", 1)
          }
          if (-not $alreadyRecorded -and $PSCmdlet.ShouldProcess($SessionFile, 'Mark session Complete')) {
            Set-Content -LiteralPath $SessionFile -Value $updatedSession -Encoding UTF8 -ErrorAction Stop
          }
        } catch {
          $cause = $_
          $notRestored = @(foreach ($file in $originals.Keys) {
              try {
                if ($null -eq $originals[$file]) {
                  if (Test-Path -LiteralPath $file) { [System.IO.File]::Delete($file) }
                } elseif (-not (Test-ByteArrayEqual $originals[$file] ([System.IO.File]::ReadAllBytes($file)))) {
                  [System.IO.File]::WriteAllBytes($file, $originals[$file])
                }
              } catch { $file }
            })
          if ($notRestored) {
            throw "The decisions could not be recorded: $cause`nThese files are only partly updated: $($notRestored -join ', '). Restore them with Git in '$workDir' before you run this command again. Nothing was merged."
          }
          throw "The decisions could not be recorded, and every file was put back as it was: $cause`nNothing was merged. When this is solved, run the same command again."
        } finally {
          $lock.ReleaseMutex()
          $lock.Dispose()
        }
        if ($SessionFile -notin $modifiedFiles) { $modifiedFiles.Add($SessionFile) }

        # ── Include all planning artifacts that may have been updated ────────────
        $planningArtifacts = @(
          (Join-Path $workDir 'TASKS.md'),
          (Join-Path $workDir 'TASKS.html'),
          (Join-Path $workDir 'Tasks.Accomplished.html'),
          (Join-Path $workDir 'Tasks.ProceduralDetails.html'),
          (Join-Path $workDir 'README.md'),
          (Join-Path $workDir 'AceCommander-Modernization-Plan.md'),
          (Join-Path $workDir 'Sprint-Duration-Log.md')
        )

        if (Test-Path -LiteralPath $workDir -PathType Container) {
          Get-ChildItem -LiteralPath $workDir -Filter 'TASKS_V*.html' -File -ErrorAction SilentlyContinue |
            ForEach-Object { $planningArtifacts += $_.FullName }
        }

        $aiAnalysisDir = Join-Path $workDir 'AI-ConversationAnalysis'
        if (Test-Path $aiAnalysisDir) {
          Get-ChildItem $aiAnalysisDir -Filter 'SprintWorkSession-*AI Conversation Analysis.md' |
            ForEach-Object { $planningArtifacts += $_.FullName }
        }

        Get-ChildItem $workDir -Filter 'AceCommander_Project_State_Conversation_Bookmark_*.md' |
          ForEach-Object { $planningArtifacts += $_.FullName }

        foreach ($artifact in $planningArtifacts) {
          if ((Test-Path $artifact) -and $artifact -notin $modifiedFiles) {
            $modifiedFiles.Add($artifact)
          }
        }

        Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Important -Message "File updates complete ($($modifiedFiles.Count) files)"

        # ════════════════════════════════════════════════════════════════════════
        # 4.  Commit everything in the worktree
        # ════════════════════════════════════════════════════════════════════════

        Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Verbose -Message "Committing in worktree ($workDir)..."

        $adoptedIds = ($adopted | ForEach-Object { $_.ScId }) -join ', '
        $commitTitle = "plan($sessionId): adopt $($adopted.Count), defer $($deferred.Count), reject $($rejected.Count)"
        $commitBody = if ($adoptedIds) { "Adopted: $adoptedIds" } else { 'No ideas adopted this session.' }
        if ($issueNumber -gt 0) { $commitBody += "`n`nPlanning issue: #$issueNumber" }

        try {
          if ($alreadyMerged) {
            Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Important -Message 'An earlier run merged the decisions; changes made in the worktree since then are not committed.'
          } else {
            # A save by another caller uses a temporary file that Git must not pick up.
            $lock = Enter-ScopeCreepLock
            try { invokeGit $workDir @('add', '-A') | Out-Null } finally {
              $lock.ReleaseMutex()
              $lock.Dispose()
            }
            if (invokeGit $workDir @('diff', '--cached', '--name-only')) {
              invokeGit $workDir @('commit', '-m', $commitTitle, '-m', $commitBody) | Out-Null
              Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Important -Message "Committed: $commitTitle"
            } else {
              Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Important -Message 'Nothing to commit.'
            }
          }
        } catch {
          stopBeforeMerge "The commit failed: $_"
        }

        # ════════════════════════════════════════════════════════════════════════
        # 5.  Merge into the start branch, on this computer
        # ════════════════════════════════════════════════════════════════════════

        # The session branch is not pushed: the merge is local, and its commits reach GitHub with
        # the start branch. A pushed copy would only have to be deleted again.
        # Steps after the merge that did not work are reported as an error at the end.
        $unfinished = [System.Collections.Generic.List[string]]::new()
        $merged = $false

        if (-not $branchName) {
          Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Important -Tag 'Warning' -Message 'The session document names no session branch, so nothing is merged and the worktree is kept.'
        } elseif ($PSCmdlet.ShouldProcess($planningRoot, "Merge $branchName into $startBranch")) {
          try { mergeSession } catch { stopBeforeMerge "$_" }
          $merged = $true
          Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Important -Message "Merged $branchName into $startBranch in $planningRoot. Nothing was pushed."
        }

        # ════════════════════════════════════════════════════════════════════════
        # 6.  Close the GitHub issue
        # ════════════════════════════════════════════════════════════════════════

        if ($merged -and $issueNumber -gt 0 -and -not $SkipGitHub -and $PSCmdlet.ShouldProcess("#$issueNumber", 'Close GitHub issue')) {
          try {
            if (-not $GhRepo) { $GhRepo = invokeGh @('repo', 'view', '--json', 'nameWithOwner', '-q', '.nameWithOwner') }
            invokeGh @('issue', 'close', "$issueNumber", '--repo', "$GhRepo") | Out-Null
            Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Important -Message "Issue #$issueNumber closed"
          } catch {
            $unfinished.Add("GitHub issue #$issueNumber was not closed. Close it by hand. $_")
          }
        }

        # ════════════════════════════════════════════════════════════════════════
        # 7.  Remove the worktree
        # ════════════════════════════════════════════════════════════════════════

        if ($merged -and -not $SkipWorktreeRemove) {
          Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Verbose -Message 'Removing worktree...'
          try {
            if ($PSCmdlet.ShouldProcess($worktreePath, 'Remove worktree')) {
              $lastCommit = "$(invokeGit $workDir @('rev-parse', 'HEAD'))".Trim()
              & git -C $planningRoot merge-base --is-ancestor $lastCommit "refs/heads/$startBranch" 2>&1 | Out-Null
              if ($LASTEXITCODE -ne 0) { throw "Its last commit $lastCommit is not in '$startBranch'." }
              # A folder that is the current folder of this process or of git cannot be deleted.
              $inWorktree = [regex]::Escape([System.IO.Path]::GetFullPath("$worktreePath\"))
              if ("$((Get-Location -PSProvider FileSystem).ProviderPath)\" -match "^$inWorktree") { Set-Location -LiteralPath $planningRoot }
              if ("$([Environment]::CurrentDirectory)\" -match "^$inWorktree") { [Environment]::CurrentDirectory = $planningRoot }
              # Without --force, Git refuses if the worktree holds changed or new files.
              invokeGit $planningRoot @('worktree', 'remove', $worktreePath) | Out-Null
              if (Test-Path -LiteralPath $worktreePath) { throw 'Git removed the worktree, but its folder is still there.' }
              Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Important -Message "Worktree removed: $worktreePath"
            }
          } catch {
            $unfinished.Add("The worktree was not removed. Close programs that use it, check it for work you want to keep, then run: git -C '$planningRoot' worktree remove '$worktreePath'. If Git says that it is not a working tree, delete the remaining folder by hand. $_")
          }
        }

        # ════════════════════════════════════════════════════════════════════════
        # 8.  Next-step instructions
        # ════════════════════════════════════════════════════════════════════════

        Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Important -Message 'NEXT STEPS'

        if ($adopted.Count -gt 0) {
          Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Important -Message "1. Paste amendments into the plan document: $(if ($merged) { Join-Path $planningRoot 'ReplanningNotebooks' "$amendmentsPrefix-Amendments.md" } else { $amendmentsFile }) — open the plan, go to '## Scope-Creep Amendments', paste each ◈ block and fill in 'What Changed in the Plan'."
          Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Important -Message '2. Review the active sprint board (`TASKS.html` or highest `TASKS_V*.html`) and confirm it matches `TASKS.md`.'
          Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Important -Message '3. Verify `Tasks.Accomplished.html` and `Tasks.ProceduralDetails.html` were created or updated as needed for the adopted work.'
          Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Important -Message '4. Verify Conversation Bookmark was generated: AceCommander_Project_State_Conversation_Bookmark_NNN.md'
          Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Important -Message '5. Commit later edits to the planning artifacts in the sprint worktree.'
        } else {
          Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Verbose -Message 'No ideas were adopted. Check TASKS.md, the active task board, and the companion task HTML files for any manual edits.'
        }

        if ($unfinished.Count -gt 0) {
          throw "The decisions of planning session $sessionId are merged into '$startBranch', but not every later step worked.`n$($unfinished -join "`n")"
        }
        Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Important -Message "Planning session $sessionId $(if ($merged) { 'complete.' } else { 'is not merged.' })"
      } catch {
        $errorMessage = "Complete-PlanningSession failed. Exception: $($_.Exception.Message)"
        Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Error -Message $errorMessage
        throw
      }
    }

    end {
      Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Debug -Message 'Leaving function'
    }
  }
