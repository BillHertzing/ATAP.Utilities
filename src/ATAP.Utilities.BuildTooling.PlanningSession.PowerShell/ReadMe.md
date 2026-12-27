# ATAP.Utilities.BuildTooling.PlanningSession.PowerShell

This child owns scope-creep capture and the start/complete planning-session
workflow. `Add-ScopeCreepIdea` remains a global compatibility contract during
the family migration.

`Update-ScopeCreepIdea` amends one existing item in `ScopeCreep-Inbox.md`:

```powershell
Update-ScopeCreepIdea -Id SC-0294 -AmendedBy Bill -AddText 'More detail.'
Update-ScopeCreepIdea -Id SC-0294 -AmendedBy Bill -ReplaceText 'old text' -NewText 'new text'
Update-ScopeCreepIdea -Id SC-0294 -AmendedBy Bill -RemoveText 'wrong text' -WhatIf
```

It never prompts, records the previous text in an `Amended` line, and leaves every
byte outside the item unchanged. Decided items accept `-AddText` only. The rules are
in `ScopeCreepManagement/ScopeCreep-Process.md` in the `_Planning` repository.

`Close-ScopeCreepIdea` marks one finished item as Completed:

```powershell
Close-ScopeCreepIdea -Id SC-0294 -ClosedBy Bill -Reason 'Released with version 0.1.5.'
```

It accepts only items with Status Inbox, records the person and the reason, and changes nothing
else in the file.

`Add-ScopeCreepIdea`, `Update-ScopeCreepIdea`, `Close-ScopeCreepIdea` and
`Complete-PlanningSession` share one lock, so their changes cannot overwrite each other on one computer. A
caller waits up to 30 seconds and then fails with an error. `Start-PlanningSession`
takes the same lock while it looks for the folder and reads the inbox. The lock does not cover
hand edits, or changes that arrive from another computer.

`Start-PlanningSession` and `Complete-PlanningSession` find the `_Planning` folder with
`Resolve-PlanningWorktreeRoot`, from the current folder, or take it from `-PlanningRoot`.
The session document records that folder and the branch the session started from.
`Complete-PlanningSession` uses both, so it can run from any folder when it is given the
full path of the document. A document without the folder needs `-PlanningRoot`.

A session starts from the sprint `_Planning` worktree and its current branch, and
`Complete-PlanningSession` merges it back into that branch on the same computer. Nothing
is pushed and main is never used. Without a sprint worktree, `Start-PlanningSession` stops
before it creates anything. It also stops when the inbox is missing or empty, or when the
inbox, adopted or deferred list has uncommitted changes.

Other uncommitted and staged files in the sprint worktree are left as they are.
`Complete-PlanningSession` stops before the merge, names the cause, and keeps the session
worktree when:

- the merge would change a file that has uncommitted changes, is read-only, or is open in
  another program;
- new commits on the sprint branch conflict with the session;
- the merged lists would hold an SC number twice, or lack one or a decision;
- the sprint worktree is on another branch, or moves to another commit during the merge.

When that is solved, run the same command again: the decisions are recorded only once. If
a list cannot be written, every file is put back as it was. The session branch is kept.
The session worktree is removed only when it holds no changed or new files, but files that
Git ignores are deleted with it.
The child requires GitWorktree 0.1.3 or later for
`Resolve-PlanningWorktreeRoot`. It has no top-level executable code and no
`Write-Host` debt in its frozen Task 13.72.2 scope.

`Start-PlanningSession` and `Complete-PlanningSession` resolve configuration
through `Get-PVal`, so the manifest also declares
`ATAP.Utilities.Powershell` 0.1.23 through 0.999.999 explicitly.

## Functional area

PowerShell Build & Packaging - START HERE: `SolutionDocumentation/PowerShell-Modules-Build-Process.md`.
