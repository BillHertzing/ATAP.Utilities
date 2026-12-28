# Release notes

## 0.1.69

- Take the default folder of the repositories from the setting `GitRoot` (then `GitHubRoot`) of
  the host. The functions no longer contain a fixed folder. Without the setting they stop with a
  clear message; a given parameter still comes first.
- Take the shared folder of `PrimaryRole.json` from the Dropbox setting, not from the folder above
  the repositories. The repositories can now be outside Dropbox. The function stops when the
  setting or the Dropbox account folder is missing, instead of reporting that no marker exists.
- `New-SprintStage1` reads the GitHub owner from the same folder that it uses for the start.
  Its result names `gitRoot` and `primaryRoleStatePath`, also in a dry run.
- A dry run of `New-SprintStage1` and `New-SprintStage2` uses the settings of the host. Before, it
  ignored them and showed the built-in defaults, while a real start used the settings.
- `Set-SprintBoundaryContext` names the marker folder as `TargetPath`, also with `-WhatIf`.
- The profile test accepts a source on `main`, so that the module can be released between sprints.
- `Save-SprintWorkSession` loads helpers from its own source tree.

## 0.1.68

- Add `-RetainedGeneratedArtifacts` to `Invoke-SprintEndLifecycle`, `New-SprintEndHandoff`
  and `Test-SprintEndBoundaryState`. It keeps the sprint `_generated` folders, worktrees and
  local branches. It requires `-GeneratedArtifactArchive`; the lifecycle refuses it
  together with `-ClearGeneratedArtifacts`.
- Add `-GeneratedArtifactArchive`, the folder of a checked copy of the `_generated` folders.
  Cited files that the copy holds unchanged no longer block the close.
- With `-GeneratedArtifactArchive`, the close stops if any `_generated` file, cited or not, is
  missing from the copy or has changed since. `Clear-SprintGeneratedArtifacts` accepts it too.
- `-WriteHandoff` with `-GeneratedArtifactArchive` now needs either `-RetainedGeneratedArtifacts`
  or `-ClearGeneratedArtifacts`.
- With retention, check the copy before the boundary reset. A dry run also reports which
  `_generated` references will fail the final check and which other files still hold sprint paths.
- Let a dry run that includes `-ApplyBoundary` pass while the settings link still points to
  this sprint's SharedVSCode worktree. The result is marked `Pending`.
- Remove the `BWS_ACCESS_TOKEN` environment variable reliably, also in a dry run.
- Write stable paths into the MCP files (`.mcp.json` and the user-level MCP entries) at the close.
  They kept the sprint worktree paths before.

## 0.1.49

- Recover only the exact Git255 permission-denied result for an empty worktree
  administrative slot captured before native removal. Revalidate the owning
  repository, slot creation identity, absent registration/pointer and preserved
  HEAD before each nonrecursive deletion; retain the original failed Git result.
- Bound empty-slot deletion to six attempts for Windows errors 5/32/33. Never
  repeat deregistered Git removal, prune unrelated slots or accept unknown errors.
- Require captured identity and cleanup-completion evidence when resuming these
  receipts. Changed contents, links, recovery refs or recreated pointers fail closed.
- Retain the settings-pointer and atomic receipt-replacement repairs from 0.1.48.

## 0.1.48

- Retry only atomic worktree-recovery receipt replacement after transient Windows
  access-denied, sharing-violation or lock-violation errors. Six attempts use bounded
  50/100/200/400/800 ms delays; persistent or other failures still stop cleanup.
- Keep the same serialized receipt and temporary file through retries. Never
  repeat Git removal, delete an existing receipt, change access permissions, or
  clear file attributes to force replacement.
- Retain the 0.1.47 settings-fixture repair. Its immutable release passed
  Development but stopped at Integration on a transient receipt rename denial.

## 0.1.47

- Retain the transactional settings-pointer fix prepared in 0.1.46: Start selects
  the actual Shared sprint root; End selects readable stable settings and checks
  them independently before cleanup. The immutable 0.1.46 attempt failed its
  Development unit-test gate and was not installed.
- Isolate settings audits in four unrelated SprintEnd unit fixtures, and make
  lock-file-runner discovery deterministic. Test doubles refuse settings mutation;
  real settings-helper and lifecycle gate regressions remain active.
- Task 16.12 targets UTAT022 only; UTAT01 acceptance remains Task 16.64.

## 0.1.45

- Isolate the authentic installed 0.1.43 recovery fixture with a uniquely prefixed
  import and exact exported-command provenance checks. An already loaded promoted
  remover cannot substitute for the legacy command under test.
- Retain the 0.1.44 remover behavior. The immutable 0.1.44 release stopped at its
  Integration test gate and was not installed; 0.1.45 is its release replacement.

## 0.1.44

- `Remove-SprintWorktreeSafely` records exact registration and recovery evidence,
  native results, and residual effects in a versioned receipt outside the target.
  Successful Git deregistration advances to residual handling without retrying
  removal against an absent registration.
- Explicit recovery can import the reviewed 0.1.43 failure contract with pinned
  module provenance, saved pre-removal registration, and reachable recovery refs.
  Current root/editor gates and exact repository/path checks remain required.
- Approved junctions require exact relative paths and target matches and are unlinked
  nonrecursively. Nested junctions require a selected residual directory root.
  Explicitly selected residual directory trees must contain zero
  files and only supported ordinary or cloud-directory entries. Unknown or changed
  entries block cleanup.
- Selected nested worktree registrations carry their owning repository, exact
  path, HEAD, recovery ref, and administrative-slot provenance. Cleanup preserves
  unrelated registrations and uses no global prune.

## 0.1.38

- Task 15.191.c keeps privileged disposable ACL application and exact-SDDL restore
  tests explicit and environment-gated when the test worker is not an administrator.
  Descriptor shape, fail-closed planning, and mocked rollback coverage continue under
  every identity.
- Reconciliation seal-success tests now deterministically exercise the non-administrative
  elevation-broker boundary, including the exact seven-string request contract and source
  movement performed by the simulated elevated action. This closes the promoted-package
  test gap exposed by the immutable failed 0.1.37 Development release.
- Reconciliation counts a seal when the broker reports `succeeded`, while the unelevated
  result continues to leave local-only movement, ACL, and post-move hash observations
  unset. Every other broker status remains a failed primitive.

## 0.1.37

- Task 15.191.c routes validated non-quarantine corpus sealing from a
  non-administrative caller through the pinned `seal-gather-call-record-segment`
  elevation-broker installer. The request contains exactly the seven allowlisted scalar
  values and a SHA-256 computed under exclusive open. Only a broker `succeeded` result is
  accepted; timeout, failure, unavailability, and skipped execution fail closed while
  retaining request, transcript, and error metadata.
- The elevated broker invokes the same public command, which detects its administrative
  token and executes the existing protected ACL, atomic move, verification, and exact-SDDL
  rollback path without a bypass or recursion switch. Builtin Administrators ownership,
  capture denial, and SYSTEM/Administrators/expiry recovery remain unchanged. Explicit
  quarantine remains a direct non-brokered move under the staging root.
- `ExpectedSha256` is an optional public input and is rechecked against exclusive-open
  source bytes both during validation and immediately before ACL application and movement.

## 0.1.36

- Task 15.191.b makes sprint checkpoints complete and self-verifying. Conversation
  bundles include the main transcript, exact sibling subagent transcripts, referenced
  overflow tool results, and a manifest; memory is archived instead of copied as a
  directory. The roster records file counts, byte counts, and SHA-256 identities, and
  incomplete JSONL, dangling references, or incomplete archives fail before publication.
- Task 15.191.c adds a fail-closed corpus boundary for gather-call records. New exports
  `Complete-GatherCallRecordSegment`, `Initialize-CorpusStorageBoundary`, and
  `Invoke-GatherCallRecordReconciliation` validate mutable staging records, seal them by
  same-volume atomic move, reconcile aged staging remnants without overwriting, and
  provision or verify the distinct conversation, sealed-record, and staging roots with
  the approved capture/expiry ACL model. Reparse traversal, ambiguous settings, unsafe
  identities, cross-volume sealing, and ACL drift are rejected.
- Task 15.191.e extends checkpoint coverage with explicit external-durability evidence
  for conversation and memory archives, including current manifest timestamps, matching
  hashes, and complete primary/mirror replica sets. SprintEnd intentionally hard-stops
  while that external evidence producer is unavailable or evidence is stale or partial;
  this is the operational fail-closed contract, not an optional warning or an implicit
  durability claim.

## 0.1.34

- Task 15.183: export `Write-GatherCallRecord`. It records each
  `gather-content-summary` call — the submitted tags, the prompt, the minted
  invocation id, the request/response-pair ordinal, and the conversation id and
  title when the harness exposes them — as one immutable record per call. The
  function has existed in source since Task 15.183.B01, but no released version
  exported it, so no installed module could write a record.
- Task 15.183: records land in durable storage by default, beneath
  `_Planning/InformationForTheFuture/Sprint<NNNN>/StreamM/Task15.183/gather-calls/`,
  which survives sprint end. They are deliberately not written to the
  git-ignored `_generated/` tree under the ephemeral sprint worktree, where a
  record would be deleted by the very sprint that produced it. `-StoreTarget
  Generated` still selects the `_generated` layout for a caller that wants it.
- Task 15.183: `-WorktreeRoot` is fail-closed. An omitted, blank, or
  unresolvable value is a terminating error, and the recorder does not walk up
  to a nearest `.git` ancestor to guess one. Every Example in the help binds it
  explicitly, so no example teaches the failure mode.
- Task 15.183: **consumer-facing caveat** — `ordinal` is neither dense nor
  unique. With `-Ordinal` unbound the fallback counts existing records in the
  scope and is therefore racy: in the Task 15.183.e measurement, 30 concurrent
  records in one session scope collapsed onto 11 distinct `ordinal` values,
  gapped as well as duplicated, with two values assigned five times each. No
  record is lost, and total order remains well defined through the contract
  ordering keys whose final tiebreaker is the unique `invocationId`, but a
  consumer must not read a gap as a missing record and must not treat `ordinal`
  as a unique key. Supplying `-Ordinal` avoids the race entirely.

## 0.1.31

- Task 14.13: `Save-SprintWorkSession` no longer resolves the Claude Code memory
  directory as a child of whichever project key the transcript search settled on.
  The store is now located independently — the sprint-worktree key is probed
  first, then the stable-repo key — so a checkpoint whose transcript lives at the
  sprint key and whose memory lives only at the stable key captures memory
  instead of silently reporting success with zero files. The sprint key always
  wins when both exist, so a live sprint store is never shadowed by a staler
  stable one, and the key that supplied the memory is recorded in the roster as
  `MemorySourceKey`.
- Task 14.13: memory skips are now discriminated. `MemorySkipKind` is one of
  `None` (the agent has no on-disk memory store — Codex, correct behavior),
  `NotFound` (a store was expected at a known key and was not there — the defect
  above), or `Empty` (the store existed but held nothing). Previously the only
  machine-readable signal was a boolean, so a failed capture and a correct skip
  produced structurally identical roster rows.
- Task 14.13: **behavior change** — `Save-SprintWorkSession` now returns the
  roster entry as a `PSCustomObject` (`OutputType` changed from `[void]`), so a
  caller sees an unexpected `NotFound` without reading PSFramework output.
  Callers that invoke it as a statement now emit that object to the pipeline;
  suppress with `| Out-Null` where the output is unwanted.
- Task 14.14: `Convert-TasksMdToSprintBoard` derives its default `-OutputPath`
  from the input file name instead of a fixed `TASKS.html`. Regenerating a dotted
  sprint board without an explicit output path now updates
  `Tasks.SprintNNNN.html` rather than writing a stray `TASKS.html` and leaving
  the real board stale while reporting success. Backward compatible: a legacy
  `TASKS.md` still derives `TASKS.html`. `-OutputPath` now accepts an empty
  string (validator relaxed from `ValidateNotNullOrEmpty` to `AllowEmptyString`)
  and treats it, like a whitespace-only value, as "not supplied".

## 0.1.29

- Task 14.10: add Test-SprintEndWriteTarget and New-SprintEndDefectRoute,
  and gate the SprintEnd close plan so a stable worktree substituted into
  WorktreePaths is rejected before any phase runs. Defects discovered during
  a close route to the active sprint worktree or to a durable next-sprint input
  under the _Planning sprint worktree, never to a stable checkout.
- Task 14.11: add Get-SprintEndApprovalPlan. Pull-request merge
  authorization is recorded once through -MergeAuthorizationConfirmed
  instead of re-evaluated by each layer that can prompt; a delegated agent
  relays named authorization provenance or fails closed; and NuGet lock-file
  runner availability becomes a deterministic NotApplicable/Enforced/Blocked
  fact rather than an operator proceed anyway question.
- Task 14.12: add Invoke-SprintEndRehearsal covering the dry-run,
  stable-boundary, crash/resume, and full-close scenarios, with before/after
  stable-worktree snapshots proving the rehearsal changed no stable repository.

## 0.1.27

- Classify committed `SolutionDocumentation/*-Task-N.before.summary.json` and
  `*.after.summary.json` files as historical SprintEnd evidence rather than
  live configuration drift.

## 0.1.26

- Forward the verified checkpoint and user-global write gates from the typed
  SprintEnd lifecycle into the live and `WhatIf` boundary reset.
- Fail closed before boundary mutation when checkpoint coverage was not
  requested or did not pass.

## 0.1.25

- Replace the remoting-health test fixture's `%windir%`-relative plug-in path
  with an explicitly verified missing path beneath Pester `TestDrive`, removing
  the last service-account host-filesystem dependency from the promoted gate.
- Preserve the 0.1.24 injectable probe seam and the production default provider
  unchanged.

## 0.1.24

- Make the profiled-remoting boundary probe's session-configuration source
  injectable for deterministic tests while preserving
  `Get-PSSessionConfiguration -ErrorAction Stop` as the production default.
- Remove the remoting-health unit fixture's dependency on Pester mocking a core
  remoting cmdlet under the BuildMaster service-account promoted-module host.
- Add adversarial coverage proving the production default remains real and an
  injected provider failure is reported as an unsuccessful probe.

## 0.1.23

- Package the private `Set-UserSettingsSymlink` bridge with SprintLifecycle so
  an exact child-module import can perform the machine settings boundary without
  relying on the umbrella module's private session state.
- Detect enabled PowerShell 7 session configurations whose registered plug-in
  file is missing, resolve the canonical binary from the unversioned
  `$PSHOME\pwrshplugin.dll`, and return bounded repair guidance for the existing
  WSMan entries without enabling remoting or creating another endpoint.

## 0.1.22

- Add `Disabled`, `Auto`, and `Required` profiled-remoting policies to sprint
  boundary orchestration. `Auto` is the safe default and treats hosts without a
  remoting surface or managed endpoint state as not applicable without enabling
  remoting; existing or required endpoint state remains a strict failure gate.
- Propagate the policy through SprintEnd lifecycle, cleanup, handoff generation,
  and structured boundary evidence.

## 0.1.21

- Preserve the compatible installed `Set-UserScopeProfile` command during
  boundary profile deployment; load the stable-source fallback only when the
  command is absent, and fail explicitly when the required parameter contract
  is unavailable.

## 0.1.20

- Keep stable repository worktrees read-only before SprintEnd PR merge by
  materializing stable-only adapter projections into the outgoing sprint
  branches for review and commit.
- Replace the fixed two-render assumption with a bounded five-pass convergence
  gate that records every pass and still fails closed when no clean pass is
  reached.
- Resolve an empty automatic current-user profile path through the Windows
  Documents known folder, with a bounded USERPROFILE fallback.

## 0.1.19

- Project the End-boundary preview's planned process-scoped BWS token removal
  into the cleanup health check, then restore the exact prior process value.
  This prevents a false secret-drift failure while preserving the dry run's
  zero-net-mutation contract.

## 0.1.18

- Keep the SprintEnd cleanup health check read-only and deterministic under a
  lifecycle `-WhatIf`: transient Bitwarden Secrets Manager environment setup
  is cleaned up instead of being mistaken for persistent secret drift, and the
  cleanup result is reported as planned rather than applied. Live cleanup
  health and mutation gates remain strict.

## 0.1.17

- Treat a successful GitHub close preview as planned lifecycle work even when
  the current-state result is not yet `Ok` because its pull request would be
  created by the live run. Live closes continue to fail on any non-OK GitHub
  close result.

## 0.1.16

- Keep the complete SprintEnd lifecycle dry run non-mutating by invoking the
  post-boundary template-reference assertion with `-WhatIf`. Current sprint
  references are reported as a planned-after-boundary preview instead of a
  false dry-run failure; live closes retain the strict merge-gate assertion.

## 0.1.14

- Isolate the SprintEnd resumability unit test from live service-account profile management under the BuildMaster service identity.

## 0.1.13

- Resolve service-account ownership from the authenticated Windows identity token rather than the inheritable USERNAME environment variable.
- Add an explicit current-identity test seam for deterministic least-privilege coverage.

## 0.1.12

- Limit fallback service-account discovery to the three approved ReadOnly identities.
- Prevent an approved service identity from managing peer service-account profiles; operator shells retain the three-account deployment path.

## 0.1.11

- `Set-SprintBoundaryUserProfiles` now loads `Set-UserScopeProfile` from the caller-selected
  ATAP.Utilities worktree, preventing an installed parent module from silently supplying a
  stale implementation during sprint-boundary deployment.
- When ConfigRootKeys do not describe established service identities, discovery merges only
  approved local accounts that actually exist. The fixed policy remains bounded to
  `SvcBuildMaster`, `SvcProGet`, `SvcSQLServer`, `SvcSeq`, and `SvcParityAudit`; absent
  accounts are ignored and no broad local-account enumeration is introduced.
- Added regression coverage proving `SvcBuildMaster`, `SvcProGet`, and `SvcSQLServer` are
  discovered with the required secret policy when configuration discovery omits them.

## 0.1.10

- `Set-SprintBoundaryContext -Boundary Start` now provisions the durable AI agent memory
  junction for every sprint worktree it creates (Task 13.88), via the new private helper
  `Set-AIAgentMemoryJunction`. Because both `New-SprintStage1` and `New-SprintStage2`
  delegate per-worktree provisioning to this function, `_Planning` and every downstream
  repo are covered by the one hook.
- **Why this exists.** Claude Code and the checkpoint tooling resolve DIFFERENT project
  slugs under `~\.claude\projects\`. Claude Code derives its slug from
  `git rev-parse --git-common-dir`, so from a worktree it resolves to the MAIN repository;
  `Save-SprintWorkSession` derives its path from the transcript slug, which IS the sprint
  worktree. Left alone the two never meet, and the failure is **silent** —
  `Save-SprintWorkSession` reports `MemorySnapshotCreated = $false` with reason
  "Memory directory not found" and still exits successfully, so checkpoints look healthy
  while archiving zero memory files. Sprint 0013 lost three consecutive checkpoints to it.
  The helper junctions BOTH slugs' `memory` directories at one canonical store.
- The store lives under Dropbox, outside every git repository, so memory survives sprint
  end, reaches every host via Dropbox sync, stays clear of the stable-worktree boundary
  rule, and is never committed to git. Its root is derived from
  `DropboxBasePathConfigRootKey` as `<DropboxBase>\<user>\ATAP\AIAgentMemory`, or supplied
  explicitly with the new `-AIAgentMemoryRoot` parameter.
- **Fails safe in three directions.** When `DropboxBasePathConfigRootKey` is unavailable
  (an agent shell with no PowerShell profile, where `$global:settings` is empty) it SKIPS
  with a recorded reason instead of guessing a path. A pre-existing REAL memory directory
  is migrated into the store rather than clobbered, and a non-empty one that cannot be
  fully migrated aborts instead of destroying files. And a memory-junction failure is
  non-fatal: it is recorded in the per-worktree result as `MemoryJunctionError` and never
  aborts sprint provisioning.
- `Set-SprintBoundaryContext`'s per-worktree result gains `MemoryJunctionCreated`,
  `MemoryStorePath`, and `MemoryJunctionError`.
- New suite `tests/Unit/Set-AIAgentMemoryJunction.Tests.ps1` passes 8/8 against real git
  repos, real worktrees, and real NTFS junctions, covering both-slug creation, shared
  target with a write/read round trip through opposite junctions, main-repo resolution via
  the git common dir for a repo name containing `.` and `_`, idempotent re-runs that
  preserve stored memory, migration of a pre-existing real directory, the config-missing
  skip, a nonexistent worktree, and `-WhatIf`.

## 0.1.6

- `Save-SprintWorkSession` now asserts the conversation archive's **contents** before
  reporting `ConversationArchiveCreated = $true` (Task 13.76.d). Previously the presence
  of the `.7z` file alone was treated as success, so a `7z a` that produced a zero-entry
  archive was recorded as a saved conversation. The archive must now list at least one
  entry and must contain the rollout JSONL by name; either failure is terminating.
- Note for anyone porting the patch published in
  `_Planning/InformationForTheFuture/CodexMisstepFixes/SaveSprintWorkSession-EmptyArchive-Defect.md`:
  that version's entry-count regex (`^\s*\d+\s+\S+`) never matches real `7z l -ba`
  output, whose lines begin with an ISO date, and would therefore have thrown on every
  checkpoint. The shipped implementation counts non-empty listing lines instead.

## 0.1.5

- Add an explicit Stage 2 profile-retarget bypass for isolated validation.
- Require every mutating Stage 2 test to use that bypass, preventing tests from changing machine-wide PowerShell profile links.

## 0.1.4

- Load the complete SprintLifecycle public command surface in SprintEnd tests so clean promoted-module runs can mock every owned command.
- Stub machine-wide PowerShell profile deployment in all mutating Stage 2 tests and enforce that isolation with a static contract test.

## 0.1.0

- Initial empty scaffold.
