# PlanningSession child module index

- `public/` owns `Add-ScopeCreepIdea`, `Update-ScopeCreepIdea`,
  `Start-PlanningSession`, and `Complete-PlanningSession`.
- `private/` owns `Enter-ScopeCreepLock`, the per-computer lock that every function writing
  the inbox takes before reading it; `Get-ScopeCreepItemLayout`, which finds an item
  and its fields; and `Save-FileIfUnchanged`, which swaps in new file content only when
  nobody else changed the file, with its comparison helper `Test-ByteArrayEqual`.
- `tests/Unit/` owns the scaffold/dependency and public-surface contracts plus
  the functional tests of `Add-ScopeCreepIdea`, `Update-ScopeCreepIdea`,
  `Start-PlanningSession`, `Complete-PlanningSession` and the inbox lock.
- The module depends on GitWorktree 0.1.3 or later for the public
  `Resolve-PlanningWorktreeRoot` contract.
- The compatibility parent re-exports the three original PlanningSession commands;
  it does not re-export `Update-ScopeCreepIdea` or the resolver.
