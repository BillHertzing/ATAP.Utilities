# INDEX — ATAP.Utilities.SystemParityMonitor.PowerShell

| Path | Description |
| --- | --- |
| `ReadMe.md` | Module purpose, public-function table, layout, deployment notes |
| `ATAP.Utilities.SystemParityMonitor.PowerShell.psd1` | Module manifest (exports the ten public functions) |
| `ATAP.Utilities.SystemParityMonitor.PowerShell.psm1` | Root module; dot-sources `public\` and `private\` |
| `version.json` | Nerdbank.GitVersioning version file (module packaging) |
| `ReleaseNotes.md` | Deployed 0.1.8 baseline, unreleased next-release behavior, and historical version notes |
| `public\` | Exported functions: Add-ParityChangeEntry, Get-ParityPrimaryRole, Set-ParityPrimaryRole, Get-PeerPendingChanges, Confirm-ParityChangeApplied, Invoke-ParityAudit, Invoke-SharedDotNetToolConsumerProbe, Compare-ParityAudits, Update-HostPackageFromDriftReport, Register-ParityConsumerProbeTasks |
| `private\` | Internal helpers (journal/ack/snapshot paths, atomic JSON and JSONL IO, surface map, whitelist, SQL, package-manager, shared .NET tool and required-change evidence collection, normalized-name conflict detection, native-command adapter, logging shim) |
| `private\Get-WinGetParitySurfaces.ps1` | Unreleased module-first WinGet inventory; signed explicit fallback with finite export/cleanup waits, canonical output containment and scalar-string validation |
| `private\ConvertTo-ParityWinGetSurfaces.ps1` | Validates inventory and emits canonical newest-version, `/Installed` and status rows; refuses ambiguous names/versions |
| `private\Get-ParityManagerOwnership.ps1` | Validates explicit policy or explicitly selected nested registered schema-1 PackageOwnership settings; missing/invalid policy refuses remediation |
| `tests\Unit\Get-PackageManagerParitySurfaces.WinGet.Tests.ps1` | Mocked inventory, export, normalization, version and integration checks; no live collection |
| `tests\Unit\Update-HostPackageFromDriftReport.Ownership.Tests.ps1` | Unsupported-manager and Chocolatey-exclusion refusal checks, without package/credential/remoting effects |
| `tests\Unit\WinGetJournalKeys.Tests.ps1` | Canonical WinGet keys and `/Installed` companion correlation with unchanged journal semantics |
| `scripts\ParityScheduledTask.Common.ps1` | Shared scheduled-task helper for event-log failure reporting |
| `scripts\Invoke-ParityScheduledAuditTask.ps1` | Token-free local scheduled audit wrapper; imports this module, writes a snapshot, and records metadata-only task-result JSON with `SecretAccessRequired = false` |
| `scripts\Invoke-ParityScheduledCompareTask.ps1` | Token-free primary-host scheduled compare wrapper; reads local + peer snapshots, writes a drift report, records metadata-only task-result JSON, and flags stale snapshots using the cadence threshold |
| `scripts\Invoke-ParityTaskAndWait.ps1` | Interactive first-run helper; starts one parity task, waits for a newly recorded run, and fails on timeout or a non-zero Task Scheduler result |
| `scripts\Invoke-ParityConsumerProbeTask.ps1` | Trigger-less consumer probe task action (one EvidenceFile identity per task). It refreshes that identity's shared .NET tool evidence fail-closed and writes a result record under `TaskResults\`. It is started by the AceOutpost ParityProbe scheduler through a dispatcher written by `Register-ParityConsumerProbeTasks`. |
| `tests\Unit\ParityConsumerProbeRefresh.Tests.ps1` | Start-right SDDL rule, dispatcher content, task registration (S4U/Password, WhatIf, trusted dispatcher root) and fail-closed task-script tests |
| `scripts\Register-ParityScheduledTasks.ps1` | Registers scheduled tasks, or uses `ConfigurationOnly` to update mappings in an existing profile configuration without changing tasks or dispatchers |
| `tests\Unit\Parity.Tests.ps1` | Pester suite (journal round-trip, audit snapshot, Chocolatey/pip/npm/NuGet collection, cross-manager conflicts, drift comparison, stale snapshots, token-free wrapper guards, scheduled-task registration contracts) |
| `tests\Support\Invoke-ParityIsolatedDesktopAuditTask.ps1` | Repository-only, process-owned fixture diagnostic for the two selected UTAT022 desktop products; retained for the next few builds and excluded from normal runtime staging |
| `tests\Unit\ParityIsolatedDesktopAuditTask.Tests.ps1` | Existing synthetic tests for the isolated desktop diagnostic, its fixture ownership and result publication |
| `tests\Unit\Task15167SharedDotNetTools.Tests.ps1` | Focused shared .NET tool, consumer identity/evidence, required journal acknowledgement, public comparison, and scheduled-alert regressions |
| `tests\Unit\PrimaryRole.Tests.ps1` | Focused Pester coverage for canonical DPOM marker creation, validation, idempotence, exit, and WhatIf behavior |
| `Documentation\Overview.md` | Concept overview: parity journal, audit snapshots, coverage limits, identity-explicit package paths, drift classes, and D-6 alert state |
| `Documentation\InstallationAndTroubleshooting.md` | Windows 10/11 token-free deployment contract, proposed least-privilege matrix, profile-path semantics, cadence gate, alert thresholds, first-run proof, and troubleshooting |
| `Documentation\images\` | Images referenced by module documentation |
