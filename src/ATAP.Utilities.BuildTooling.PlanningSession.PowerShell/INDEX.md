# PlanningSession child module index

- `public/` owns `Add-ScopeCreepIdea`, `Update-ScopeCreepIdea`,
  `Close-ScopeCreepIdea`, `Start-PlanningSession`, and `Complete-PlanningSession`.
- `private/` owns `Enter-ScopeCreepLock`, the per-computer lock that every function writing
  the inbox takes before reading it; `Get-ScopeCreepItemLayout`, which finds an item
  and its fields; `Resolve-SessionPlanningRoot`, which finds the `_Planning` folder for
  a session; and `Save-FileIfUnchanged`, which swaps in new file content only when
  nobody else changed the file, with its comparison helper `Test-ByteArrayEqual`.
- `tests/Unit/` owns the scaffold/dependency and public-surface contracts plus
  the functional tests of `Add-ScopeCreepIdea`, `Update-ScopeCreepIdea`,
  `Close-ScopeCreepIdea`, `Start-PlanningSession`, `Complete-PlanningSession`, the inbox lock, and whole sessions
  with the packaged layout (`PlanningSession.FullRun.Tests.ps1`).
- The module depends on GitWorktree 0.1.3 or later for the public
  `Resolve-PlanningWorktreeRoot` contract.
- The compatibility parent re-exports the three original PlanningSession commands;
  it does not re-export `Update-ScopeCreepIdea`, `Close-ScopeCreepIdea` or the resolver.
