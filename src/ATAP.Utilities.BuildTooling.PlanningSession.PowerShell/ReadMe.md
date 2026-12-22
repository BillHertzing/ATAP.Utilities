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

`Add-ScopeCreepIdea`, `Update-ScopeCreepIdea` and `Complete-PlanningSession` share
one lock, so their changes cannot overwrite each other on one computer. A
caller waits up to 30 seconds and then fails with an error. `Start-PlanningSession`
takes the same lock while it reads the inbox. The lock does not cover
hand edits, or changes that arrive from another computer.

**Starting a session from the installed module is not supported yet.**
`Start-PlanningSession` works on the folder two levels above its own file, which must
be the `_Planning` repository. If it does not find the scope-creep inbox there, it
stops with an error that names the folder, before it creates anything.
`Complete-PlanningSession` looks in the same place for a session file given only by name.

The child requires GitWorktree 0.1.3 or later for
`Resolve-PlanningWorktreeRoot`. It has no top-level executable code and no
`Write-Host` debt in its frozen Task 13.72.2 scope.

`Start-PlanningSession` and `Complete-PlanningSession` resolve configuration
through `Get-PVal`, so the manifest also declares
`ATAP.Utilities.Powershell` 0.1.23 through 0.999.999 explicitly.

## Functional area

PowerShell Build & Packaging - START HERE: `SolutionDocumentation/PowerShell-Modules-Build-Process.md`.
