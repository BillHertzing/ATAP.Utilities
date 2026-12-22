# Release notes

## 0.1.5

- Added `Update-ScopeCreepIdea` to amend one inbox item and record the previous
  text (SC-0294).
- `Add-ScopeCreepIdea`, `Update-ScopeCreepIdea` and `Complete-PlanningSession`
  share one lock per computer, so overlapping calls cannot lose a change.
- `Complete-PlanningSession` writes a deferral reason only into the deferred
  item, matches item headings only at the start of a line, and keeps blank
  answers blank.
- `Start-PlanningSession` copies whole descriptions, and stops before calling
  `gh` or `git` when it cannot find the inbox.
- Known limit: the session functions still look for `_Planning` relative to the
  module folder. From an installed module, `Start-PlanningSession` stops, and
  the last steps of `Complete-PlanningSession` (updating main and removing the
  worktree) do not work.

## 0.1.2

- Made the public contract test honor `ATAP_PROMOTED_MODULE_MANIFEST` so tier
  gates test the supplied immutable package rather than the source copy.
- Proved child import preserves the compatibility parent's pre-existing load
  state instead of assuming a clean BuildMaster host.
- Replaces burned 0.1.1, whose Development promoted test exposed the
  host-contamination assumption.

## 0.1.1

- Declared an explicit empty `VariablesToExport` contract required by packaged
  manifest generation.
- Added regression coverage for all empty non-function export collections.
- Replaces burned 0.1.0, whose first Experimental build failed before package
  publication.

## 0.1.0

- Created the child scaffold and moved the three frozen PlanningSession commands.
- Declared GitWorktree 0.1.3 for Planning-root resolution and
  ATAP.Utilities.Powershell 0.1.23 for `Get-PVal`.
- Split resolver coverage to GitWorktree ownership while retaining the four
  `Add-ScopeCreepIdea` functional contexts in PlanningSession.
- Corrected the pre-existing nested wrapper around `Complete-PlanningSession`
  so its public parameter contract is active.
