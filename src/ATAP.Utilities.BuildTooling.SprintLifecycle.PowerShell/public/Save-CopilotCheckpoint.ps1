function Save-CopilotCheckpoint {
    <#
.SYNOPSIS
    Archives a GitHub Copilot checkpoint conversation and copies memory files
    to the sprint _Planning worktree.

.DESCRIPTION
    Companion to Save-SprintWorkSession for the GitHub Copilot path.  Because
    Copilot does not write an on-disk JSONL, the caller provides a pre-written
    conversation markdown file via -ConversationFile.  The function compresses
    it with 7-zip, runs an optional memory de-duplication check, copies
    new/changed memory files, appends the canonical sprint-session roster entry,
    and reports results.

    Sprint number is auto-detected from the most-recent SharedVSCode sprint
    worktree found under -GitHubRoot.  The _Planning worktree is resolved using
    the same hard-stop logic as Save-SprintWorkSession: throws without
    -AllowMainFallback if no sprint worktree is found, so sprint artifacts
    never silently land in the main _Planning repo.

.PARAMETER ConversationFile
    Path to a markdown file containing the reconstructed Copilot conversation.
    The file must exist before calling this function.  Typically written by the
    AI using the create_file tool in CP-1 of the checkpoint skill.

.PARAMETER SprintN
    Four-digit sprint number (e.g. '0007').  Auto-detected from the most-recent
    SharedVSCode sprint worktree name when omitted.

.PARAMETER PlanningRoot
    Absolute path to the _Planning sprint worktree (or main _Planning repo).
    Auto-resolved from sibling directories under -GitHubRoot when omitted.

.PARAMETER GitHubRoot
    Root directory that contains all sprint worktrees.
    Defaults to the setting GitRoot of this host. Not needed when -SprintN and
    -PlanningRoot are given.

.PARAMETER CopilotMemoryRoot
    Root directory where the Copilot memory tool stores persistent files.
    Defaults to the conventional path C:\Users\<username>\.copilot\memory.
    Skipped gracefully when the directory does not exist.

.PARAMETER AllowMainFallback
    When set, permits writing to the main _Planning repo when no sprint
    worktree is found.  Off by default to prevent silent misrouting.

.OUTPUTS
    [void]

.EXAMPLE
    Save-CopilotCheckpoint -ConversationFile "$env:TEMP\checkpoint-conversation-20260519-143021.md"
    # Auto-detect sprint and _Planning worktree, archive conversation, copy memory.

.EXAMPLE
    Save-CopilotCheckpoint -ConversationFile "$env:TEMP\checkpoint-conversation-20260519-143021.md" -SprintN 0007
    # Override sprint number.

.NOTES
    AI assisted using Powershell.instructions.md as guidelines.
    See H18 in TASKS_V3GPT5.5.md for context.
    Replaces the 6 inline CP-1…CP-6 PowerShell blocks in the checkpoint skill's
    § Copilot section, collapsing them into a single pwsh -File invocation so
    the GitHub Copilot agent requires only one terminal-approval prompt.

.LINK
    https://github.com/BillHertzing/SharedVSCode
#>
    [CmdletBinding(SupportsShouldProcess = $true, ConfirmImpact = 'Medium')]
    [OutputType([void])]
    param(
        [Parameter(Mandatory = $true, Position = 0)]
        [string] $ConversationFile,

        [Parameter(Mandatory = $false)]
        [string] $SprintN = '',

        [Parameter(Mandatory = $false)]
        [string] $PlanningRoot = '',

        [Parameter(Mandatory = $false)]
        [string] $GitHubRoot,

        [Parameter(Mandatory = $false)]
        [string] $CopilotMemoryRoot = (Join-Path $env:USERPROFILE '.copilot\memory'),

        [Parameter(Mandatory = $false)]
        [switch] $AllowMainFallback
    )

    begin {
        $fn = $MyInvocation.MyCommand.Name
        $mn = $MyInvocation.MyCommand.ModuleName
        if (-not $mn) { $mn = 'Save-CopilotCheckpoint' }
        Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Debug -Message 'Entering function'

        if (-not $PSBoundParameters.ContainsKey('GitHubRoot')) {
            if (-not (Get-Command -Name 'Resolve-SprintGitRoot' -ErrorAction SilentlyContinue)) {
                . (Join-Path $PSScriptRoot '..\private\Resolve-SprintGitRoot.ps1')
            }
            try { $GitHubRoot = Resolve-SprintGitRoot } catch {
                if (-not $SprintN -or -not $PlanningRoot) { throw }
                $GitHubRoot = ''
            }
        }

        # Load the collision-free name-composition helper (private\New-CheckpointNameComponents.ps1)
        # when running from source (dot-sourced directly, as the Pester tests do) rather than via
        # module import, where it is already dot-sourced by the .psm1.
        if (-not (Test-Path -LiteralPath 'Function:\New-CheckpointNameComponents')) {
            $checkpointNameHelperPath = Join-Path $PSScriptRoot '..\private\New-CheckpointNameComponents.ps1'
            if (Test-Path -LiteralPath $checkpointNameHelperPath) {
                . $checkpointNameHelperPath
            } else {
                Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Debug `
                    -Message "Helper 'New-CheckpointNameComponents' not found at '$checkpointNameHelperPath'."
            }
        }
    }

    process {
        try {
            # ── Validate conversation file ─────────────────────────────────────────
            if (-not (Test-Path $ConversationFile)) {
                throw "ConversationFile not found: '$ConversationFile'. Write the conversation markdown to this path before calling the script."
            }

            # ── Auto-detect sprint number from SharedVSCode worktree name ──────────
            if (-not $SprintN) {
                $svWt = Get-ChildItem $GitHubRoot -Directory -ErrorAction SilentlyContinue |
                    Where-Object { $_.Name -match '^SharedVSCode-wt-\d+-[Ss]print-(\d{4})-' } |
                    Sort-Object Name -Descending |
                    Select-Object -First 1

                if ($svWt -and $svWt.Name -match '[Ss]print-(\d{4})') {
                    $SprintN = $Matches[1]
                    Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Verbose -Message "Sprint number auto-detected from '$($svWt.Name)': $SprintN"
                } else {
                    throw "Could not auto-detect sprint number from SharedVSCode worktrees under '$GitHubRoot'. Pass -SprintN <NNNN> to override."
                }
            }

            # ── Derive branchTag from SharedVSCode worktree name ───────────────────
            $svWtForTag = @(if ($GitHubRoot) { Get-ChildItem $GitHubRoot -Directory -ErrorAction SilentlyContinue }) |
                Where-Object { $_.Name -match "^SharedVSCode-wt-(.+-[Ss]print-$SprintN-.+)$" } |
                Sort-Object Name -Descending |
                Select-Object -First 1

            $branchTag = if ($svWtForTag -and $svWtForTag.Name -match '^SharedVSCode-wt-(.+)$') {
                $Matches[1]   # e.g. '42-Sprint-0007-work-items'
            } else {
                "copilot-sprint-$SprintN"
            }
            Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Verbose -Message "Branch tag: $branchTag"

            # ── Auto-resolve _Planning worktree (SC-0097 fix) ──────────────────────
            if (-not $PlanningRoot) {
                $mainPlanning = Join-Path $GitHubRoot '_Planning'
                $planningWTs = @(Get-ChildItem $GitHubRoot -Directory -ErrorAction SilentlyContinue |
                    Where-Object { $_.Name -match "^_Planning-wt-\d+-sprint-$SprintN(-|$)" })

                if ($planningWTs.Count -eq 1) {
                    $PlanningRoot = $planningWTs[0].FullName
                    Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Verbose -Message "Planning worktree auto-resolved: $PlanningRoot"
                } elseif ($planningWTs.Count -gt 1) {
                    $candidates = ($planningWTs | ForEach-Object { $_.FullName }) -join ', '
                    throw "Multiple _Planning sprint worktrees matched sprint $SprintN. Pass -PlanningRoot to disambiguate: $candidates"
                } elseif ($AllowMainFallback) {
                    $PlanningRoot = $mainPlanning
                    Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Important -Tag 'Warning' -Message "No _Planning sprint worktree found for sprint $SprintN. -AllowMainFallback set; using main _Planning: $PlanningRoot"
                } else {
                    throw "No _Planning sprint worktree matched ^_Planning-wt-\d+-sprint-$SprintN under '$GitHubRoot'. Sprint artifacts must not land in main _Planning silently. Create the sprint worktree, pass -PlanningRoot explicitly, or re-run with -AllowMainFallback."
                }
            }

            # ── Build name components ──────────────────────────────────────────────
            # Names must be collision-free across multiple stable repositories that
            # are all on branch `main`, checkpointed within the same second — see
            # New-CheckpointNameComponents (repo/worktree identity + second-precision
            # timestamp + PID/high-resolution-tick disambiguator).
            $cwd          = (Get-Location).Path
            $worktreeName = Split-Path -Path $cwd -Leaf
            $nameComponents = New-CheckpointNameComponents -SprintN $SprintN -WorktreeName $worktreeName -Branch $branchTag -AgentTag 'copilot'
            $convName = $nameComponents.ConvName
            $memName  = $nameComponents.MemName

            # ── 1. Compress conversation markdown with 7-zip ───────────────────────
            $convDir = Join-Path $PlanningRoot 'SprintWorkSessionConversations'
            New-Item -ItemType Directory -Path $convDir -Force | Out-Null
            $archive = Join-Path $convDir "$convName.7z"
            $archiveCreated = $false
            $memorySnapshotPath = $null
            $memorySnapshotCreated = $false
            $memoryFileCount = 0
            $memorySkipReason = $null

            if ($PSCmdlet.ShouldProcess($archive, "Archive conversation '$ConversationFile'")) {
                Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Debug -Message "Archiving '$ConversationFile' → '$archive'"
                & 7z a $archive $ConversationFile 2>&1 | Out-Null
                if (Test-Path $archive) {
                    $archiveCreated = $true
                    Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Important -Message "Conversation saved: $archive"
                } else {
                    Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Important -Tag 'Warning' -Message 'Archive not created — verify 7z is on PATH: 7z i'
                }
                Remove-Item $ConversationFile -ErrorAction SilentlyContinue
            }

            # ── 2. Memory de-duplication check and copy ────────────────────────────
            if (-not (Test-Path $CopilotMemoryRoot)) {
                $memorySkipReason = "Memory directory not found: '$CopilotMemoryRoot'"
                Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Important -Tag 'Warning' -Message "$memorySkipReason — memory copy skipped."
            } else {
                $memSnapshotBase = Join-Path $PlanningRoot 'SprintWorkSessionMemorys'
                $lastSnap = Get-ChildItem $memSnapshotBase -Directory -ErrorAction SilentlyContinue |
                    Sort-Object Name -Descending | Select-Object -First 1

                $memoryChanged = $true   # assume changed until proven otherwise
                if ($lastSnap) {
                    $changed = $false
                    Get-ChildItem $CopilotMemoryRoot -File -Recurse | ForEach-Object {
                        $relativeFile = $_.FullName.Substring($CopilotMemoryRoot.Length).TrimStart('\')
                        $prev = Join-Path $lastSnap.FullName $relativeFile
                        if (-not (Test-Path $prev)) {
                            $changed = $true
                        } elseif ((Get-FileHash $_.FullName).Hash -ne (Get-FileHash $prev).Hash) {
                            $changed = $true
                        }
                    }
                    $memoryChanged = $changed
                }

                if ($memoryChanged) {
                    $memorySnapshotPath = Join-Path $memSnapshotBase $memName
                    if ($PSCmdlet.ShouldProcess($memorySnapshotPath, "Copy memory files from '$CopilotMemoryRoot'")) {
                        New-Item -ItemType Directory -Path $memorySnapshotPath -Force | Out-Null
                        Copy-Item -Path "$CopilotMemoryRoot\*" -Destination $memorySnapshotPath -Recurse -Force
                        $memoryFileCount = (Get-ChildItem $memorySnapshotPath -Recurse -File -ErrorAction SilentlyContinue).Count
                        $memorySnapshotCreated = $true
                        Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Important -Message "Memory files saved ($memoryFileCount files): $memorySnapshotPath"
                    }
                } else {
                    $memorySkipReason = 'Memory unchanged since last checkpoint.'
                    Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Important -Message 'Memory unchanged since last checkpoint — skipped.'
                }
            }

            # ── 3. Append the canonical session roster entry ───────────────────────
            $branch = (& git rev-parse --abbrev-ref HEAD 2>$null) -join "`n"
            if ($LASTEXITCODE -ne 0) { $branch = $null }
            $rosterDir = Join-Path $PlanningRoot 'SprintWorkSessionRoster'
            $rosterPath = Join-Path $rosterDir "SprintWorkSessionRoster-$SprintN.jsonl"
            $rosterEntry = [ordered]@{
                SprintN                    = $SprintN
                RecordedAt                 = (Get-Date).ToString('o')
                Agent                      = 'Copilot'
                AgentSessionKey            = $branchTag
                WorktreeName               = Split-Path -Path $cwd -Leaf
                WorktreePath               = $cwd
                Branch                     = $branch
                SessionSlug                = "copilot-$branchTag"
                ConversationJsonlPath      = $ConversationFile
                ConversationArchivePath    = $archive
                ConversationArchiveCreated = $archiveCreated
                ConversationDbPath         = $null
                MemorySourcePath           = $CopilotMemoryRoot
                MemorySnapshotPath         = $memorySnapshotPath
                MemorySnapshotCreated      = $memorySnapshotCreated
                MemoryFileCount            = $memoryFileCount
                MemorySkipReason           = $memorySkipReason
            }

            if ($PSCmdlet.ShouldProcess($rosterPath, "Append sprint session roster entry for '$($rosterEntry.WorktreeName)'")) {
                New-Item -ItemType Directory -Path $rosterDir -Force | Out-Null
                $rosterEntry | ConvertTo-Json -Compress |
                    Add-Content -LiteralPath $rosterPath -Encoding UTF8
                Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Important -Message "Session roster updated: $rosterPath"
            }
        } catch {
            $errorMessage = "Save-CopilotCheckpoint failed. Exception: $($_.Exception.Message)"
            Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Error -Message $errorMessage
            throw
        }
    }

    end {
        Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Debug -Message 'Leaving function'
    }
}
