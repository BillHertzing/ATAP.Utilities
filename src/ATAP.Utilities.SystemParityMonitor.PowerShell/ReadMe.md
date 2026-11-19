# ATAP.Utilities.SystemParityMonitor.PowerShell

System parity journal and audit tooling for host-pair operations. A pair of
workstations (for example `utat022` and `utat01`) each record intentional
configuration changes in a parity journal, take periodic audit snapshots of their
configuration surfaces, and compare snapshots to detect undeclared drift between the
two machines.

Moved from ATAP.IAC `Windows\Parity` (module `ATAP.IAC.Parity.PowerShell`) in
Sprint 0012 Task 12.46; public function names are unchanged.

## Public functions

| Function | Purpose |
| --- | --- |
| `Add-ParityChangeEntry` | Append an intentional-change entry to the local parity journal |
| `Get-ParityPrimaryRole` | Read and validate the local Task 12.59 `PrimaryRole.json` marker |
| `Set-ParityPrimaryRole` | Atomically write the human-authorized local DPOM entry or exit marker |
| `Get-PeerPendingChanges` | List peer journal entries not yet acknowledged locally |
| `Confirm-ParityChangeApplied` | Acknowledge a peer change as applied locally |
| `Invoke-ParityAudit` | Capture local configuration surfaces, including Chocolatey, pip, npm, and NuGet-managed package versions and cross-manager ownership conflicts |
| `Compare-ParityAudits` | Compare two hosts' snapshots and classify drift (declared / whitelisted / undeclared / stale) |
| `Register-ParityConsumerProbeTasks` | Register one trigger-less task per shared .NET tool EvidenceFile consumer, running as that consumer, plus its dispatcher, and grant the scheduler identity (AceOutpost) start-only rights (SC-0518) |

## Layout

- `public\`, `private\` — one function per file; no top-level executable code
- `scripts\` — scheduled-task wrappers (`Invoke-ParityScheduledAuditTask.ps1`,
  `Invoke-ParityScheduledCompareTask.ps1`), interactive first-run helper
  `Invoke-ParityTaskAndWait.ps1`, shared scheduled-task helper
  `ParityScheduledTask.Common.ps1`, and `Register-ParityScheduledTasks.ps1` (the
  executable scripts are dual-purpose and `&`-proof guarded)
- `tests\Unit\` — Pester suite
- `Documentation\` — module documentation (see `Documentation\Overview.md`); images in
  `Documentation\images\`

Start with `Documentation\InstallationAndTroubleshooting.md` for the deployed-layout
contract, Windows 10/11 prerequisites, registration commands, first-run proof, and
known live-registration failure modes.

## DPOM role marker

`Set-ParityPrimaryRole` implements the Task 12.59 schema without remoting. It writes
one canonical record at
`C:\Dropbox\whertzing\ATAP\ParityState\PrimaryRole.json`. Run it once on either
host only after a human authorizes the entry or exit and `Add-ParityChangeEntry`
returns the journal ID referenced by the marker. Wait for Dropbox to report
`Up to date` before shutting down or disconnecting the other host. Never run
simultaneous marker writes on both hosts.

```powershell
$entry = Add-ParityChangeEntry `
  -Category Runbook `
  -Item 'DPOM primary role' `
  -OldValue 'utat022' `
  -NewValue 'utat01' `
  -PeerHostName 'utat022' `
  -PeerActionKind Manual `
  -PeerAction 'Write the matching authorized PrimaryRole.json marker.' `
  -Reason 'first Class A test'

Set-ParityPrimaryRole `
  -PrimaryRole 'utat01' `
  -PlannedAbsenceHostName 'utat022' `
  -Reason 'first Class A test' `
  -AuthorizedBy 'Bill Hertzing' `
  -JournalEntryId $entry.Id
```

The sprint-boundary workflow validates this stable operational path. It can
migrate a lone legacy marker from `C:\ProgramData\ATAP\ParityState` when no
shared marker exists, but it refuses to choose between differing local and
shared markers.

An exit marker restores the normal primary and has no planned absence:

```powershell
Set-ParityPrimaryRole `
  -PrimaryRole 'utat022' `
  -Reason 'DPOM exit' `
  -AuthorizedBy 'Bill Hertzing' `
  -JournalEntryId $exitEntry.Id
```

## Deployment notes

- State root: `C:\ProgramData\ATAP\ParityState` (journal, acks, audit snapshots,
  task results); peer state is read over an SMB share (default `\\utat01\ParityState`).
- Scheduled tasks run under the dedicated `SvcParityAudit` identity by default and
  require no Bitwarden/BWS token, `BW_SESSION`, credential directory, or vault probe.
  Successful task-result JSON records `SecretAccessRequired = false`; the wrappers
  also avoid remoting.
- Register `AuditOnly` on peer hosts and `AuditAndCompare` on the primary host
  (`utat022`). The peer uses `-LogonType S4U` with `RunLevel Limited`. The primary may
  use `-LogonType Password -Credential <PSCredential>` when its compare action needs
  authenticated access to the peer SMB share; that Windows credential is unrelated
  to secret-vault access.
- When an administrator registers an S4U task for a different account, supply that
  account's credential at registration while retaining S4U in the saved principal.
  Version `0.1.3` uses Task Scheduler COM for this credential-backed registration;
  the task definition remains S4U/Limited and does not persist the registration
  password. This is the deployed peer audit topology now that the wrapper has no
  per-user DPAPI or vault dependency. Version `0.1.2` could incorrectly persist a
  Password principal on the peer and must not be used for new S4U registrations.
- The elevation-broker identity, `SvcAnsibleAdmin`, is not a parity-task runtime
  identity. Grant it only native Task Scheduler `TASK_CHANGE` (`0x2`) on the existing
  `\ATAP\ATAP-ParityAudit` task on each host. Do not grant it access to the `\ATAP`
  folder, other tasks, task deletion, task execution, or task security changes. The
  current folder-level re-registration installer requires broader folder access and
  therefore cannot consume this deliberately narrow grant; it must be replaced by a
  direct action-only update path before broker-based repointing is used.
- Version `0.1.10` is the deployed token-free baseline. Its scheduled actions use the
  installed immutable module root and a package-manager profile-configuration path.
  Source version `0.1.12` remains a release candidate and is not a claim about the
  installed tasks.
- The next-release collector accepts explicit records containing `Identity` plus
  `PipPath`, `NpmPrefix`, and `NuGetToolPath`. It never derives those paths from the
  `SvcParityAudit` profile. Rows are identity-qualified; an omitted path produces a
  manager-specific `<profile-path-not-configured>` status, and an entirely omitted
  profile set produces `<profile-paths-not-configured>` without querying pip, npm, or
  dotnet. Chocolatey remains machine-scoped. Conflicts are scoped to identity plus
  normalized package name, so equal names under different identities do not conflict.
- Source version `0.1.27` adds optional `PackageManagerIdentityMappings` records to
  the existing schema-v1 profile configuration. Each record explicitly selects a
  `HostName`, original `Identity`, `Manager` (`pip`, `npm`, or `NuGet`), and
  `ComparisonIdentity`. Only the selected manager's comparison keys change; actual
  accounts, SIDs, source paths, and audit snapshots remain unchanged. Use distinct
  mappings where user and machine package scopes must not compare as equivalent.
  Existing configurations without mappings retain their behavior. Registration
  preserves existing mappings when the argument is omitted; an explicitly empty
  mapping array clears them.
- Version `0.1.27` is installed on both hosts; observed scheduled dispatchers still
  select `0.1.23`. A scheduled mapped comparison remains unverified.
- Source version `0.1.28` adds `ConfigurationOnly` to the registration script. It
  requires an absolute path to an existing profile JSON file and explicit mappings,
  preserving profiles, minimum counts, and unrelated JSON fields. It validates
  before an atomic replacement and does not access or change tasks, credentials,
  or dispatchers. Use `-WhatIf` to validate without writing and coordinate a single
  writer; concurrent updates are not locked. An empty mapping array clears mappings.
  This version is source-only and has not been installed or verified in a live
  scheduled comparison.

  ```powershell
  . 'C:\path\to\0.1.28\scripts\Register-ParityScheduledTasks.ps1'
  $mappings = @(
    @{ HostName='utat022'; Identity='UTAT022\whertzing'; Manager='pip'; ComparisonIdentity='ATAP\Developer' },
    @{ HostName='utat01'; Identity='UTAT01\whertzing'; Manager='pip'; ComparisonIdentity='ATAP\Developer' }
  )
  Register-ParityScheduledTasks -ConfigurationOnly `
    -PackageManagerProfilesPath 'C:\ProgramData\ATAP\ParityState\Configuration\PackageManagerProfiles.v1.json' `
    -PackageManagerIdentityMappings $mappings -WhatIf
  ```

  This example maps only pip; supply each intended manager and host explicitly.
- The next-release audit requires at least one SQL and one `PackageManager` row by
  default. Missing or thin required categories are preserved as
  `AuditCoverageFinding` rows in the diagnostic snapshot before the audit fails.
- `Daily` cadence restarts only after package and SQL collection is trustworthy on
  both hosts. Re-register as `BiWeekly` only after a verified clean month; the prior
  blind period does not count.
- The deployed D-6 behavior writes Windows Application events on the second
  consecutive audit/compare failure and immediately for stale or missing/thin
  comparison coverage. Windows event-source registration and SEQ forwarding remain
  independently unverified.
- BuildMaster: consolidated application `ATAP.Utilities-PowerShell` (see the reviewed
  module map in the ATAP.IAC BuildMaster HostSettings fragment).
- Packaging preserves the `scripts\` and `Documentation\` folders below the installed
  module root. A package missing either folder is not deployable for parity monitoring.
  Version `0.1.2` replaces the temporary manual `scripts\` copy used for 0.1.1.

Task 15.167 source keeps administrator-managed .NET tools in a separate
SharedDotNetTools.v1.json policy. It inspects .store metadata without
dotnet tool list, executes the exact shared launcher under SvcParityAudit,
and consumes fresh schema-v1 evidence for developer and BuildMaster identities.
Logical identities make peer rows comparable; the evidence still records and
validates the exact Windows identity. Missing, inaccessible, wrong-version,
stale, wrong-identity, or user-scoped-only results begin with AuditError=.

Invoke-SharedDotNetToolConsumerProbe creates consumer evidence only when the
current Windows identity exactly matches policy. It does not impersonate,
retrieve secrets, or accept an administrator result for a missing consumer.
Peer comparison also validates the exact Task 15.167 journal entry IDs and
requires the configured acknowledgement status.

This is source behavior, not deployed nightly coverage. The SystemParityMonitor
and protected dispatcher packages must pass normal release gates, the policy
and consumer evidence must be materialized on both hosts, acknowledgements must
reach Verified, and a fresh scheduled comparison must pass before Task 15.100.i
or Task 15.167.c can close.

## WinGet inventory preparation (unreleased)

The November 18 source preparation adds WinGet inventory to the package collector.
It has not been built, released, installed, or exercised by a scheduled account.
The manifest/version files remain unchanged; select a fresh unused version before
the separately approved release. None of this source work authorizes a host change.

The collector first queries `Microsoft.WinGet.Client\Get-WinGetPackage -Source winget`
and reads `InstalledVersion`. If that command is unavailable, it selects the newest
valid Microsoft-signed x64 DesktopAppInstaller `winget.exe` under the explicit
`C:\Program Files\WindowsApps` root. It never uses the PATH alias or parses a
localized `winget list` table. The fallback exports JSON with the winget source,
installed versions and interactivity disabled. It does not accept agreements,
repair sources, install clients or change permissions. Each export is retained in
a unique directory beneath the audit's `StatePath\_generated\WinGetInventory`;
that is operational audit scratch, separate from repository verification evidence.
Scheduled-account access to the client and export root still requires live proof.

The review correction gives the fallback a default 60-second export-process wait
(`ExportTimeoutSeconds`, 1–300). Both redirected streams start draining before
that wait. A timeout returns `AuditError=WinGetExportTimeout;LimitSeconds=N`, attempts
to stop only that invocation's owned process tree, and uses finite 2-second cleanup
and stream waits. Completion is never inferred from a failed stop. A separate
`ExportDiagnostic.json` retains timeout/cleanup flags and separate stdout/stderr
prefixes (at most 4096 characters each). No generic native/Chocolatey helper is
changed. Module-query, filesystem and OS call latency are not a hard wall-clock SLA.
These process behaviors have mocked coverage; no real WinGet timeout was induced.

Export roots and every child output path are canonicalized before any write, then
checked against the exact `_generated` directory boundary. A cancelled boundary
such as `_generated\..\outside` or sibling `_generated-other` is refused. Exported
identifiers and versions must be actual nonempty scalar strings before conversion;
booleans, numbers, arrays, objects and nulls cannot become successful inventory.
A single opaque string version remains supported.

Every returned package, including packages outside the ownership allowlist, emits:

- `PackageManager/Machine/WinGet/<normalized-id>`: newest returned installed version.
- `PackageManager/Machine/WinGet/<normalized-id>/Installed`: unique versions in
  ascending order, joined with `;`.
- `PackageManagerStatus/Machine/WinGet`: `Available;PackageCount=N`,
  `<not-installed>` or `AuditError=...`.

Numeric dotted versions and prereleases are ordered numerically. Unknown/missing
versions, colliding normalized IDs, malformed exports and distinct unorderable
version strings fail collection explicitly. An empty successful query emits a
status row with count zero. Inventory is limited to packages correlated with the
winget source and visible to the running identity. The `Machine` comparison label
does not establish machine-only installer scope, original installer ownership,
complete .NET disk coverage or service-account health.

Journal categories remain unchanged. The SQLite keys use category `PackageManager`
and items `Machine/WinGet/sqlite-sqlite` and
`Machine/WinGet/sqlite-sqlite/Installed`. `SQLite.SQLite` remains the installer's
identifier. Chocolatey's separate item is `Machine/Chocolatey/sqlite`. Each item
needs its own matching declaration. Existing dotted journal items are preserved;
they are not silently rewritten or treated as canonical matches. No live journal
entry was read or appended by this preparation.

`Update-HostPackageFromDriftReport` now refuses every unsupported manager, including
WinGet, before any report/package/credential/remoting work. Chocolatey remediation
also requires an explicit validated ownership contract; it never defaults to an
empty denylist. The proposed contract is:

```powershell
$ownership = @{
  WinGet = @('SQLite.SQLite', 'PDQ.PDQInventory')
  ChocolateyExcluded = @('^sqlite$', '^pdq-inventory$')
}
```

Supply it as `-ManagerOwnership`, or explicitly select
`-UseRegisteredManagerOwnership` to consume the value of an actually registered
root and nested manager fields from global settings. The two
inputs cannot be combined, and there is no automatic settings fallback. This module
does not declare keys or create an IAC policy. C2247 selects
`settings[configRootKeys['PackageOwnershipConfigRootKey']]` as the root, schema field
`configRootKeys['PackageOwnershipSchemaVersionConfigRootKey']` (integer schema 1),
and nested ownership field
`configRootKeys['PackageOwnershipManagerOwnershipConfigRootKey']`. The proposed
values are `PackageOwnership`, `SchemaVersion` and `ManagerOwnership`, respectively.
A flat top-level `settings['ManagerOwnership']` is never consumed. Those configuration
files are owned separately by Claude Senior Dev For Scope Creep (C2245/C2247);
their publication and deployed consumption remain separate prerequisites.
Invalid/missing policy refuses remediation;
matching excluded packages return `OwnedByOtherManager`, even when explicitly
selected or previewed. Only `PowerShell.7` is accepted for later remote remediation.
All unfiltered-remediation, Chocolatey-record-removal, broker, build, installation
and task-change holds remain. The future WinGet installer/broker is a separate slice.

The three new `WinGetPreparation` test files dot-source only the selected functions
and mock client/export/package/credential/remoting boundaries. They do not build or
import the module, query a live package manager, or change tasks. Existing full-suite
fixtures need explicit ownership input and mocked WinGet collection before a later
release run. The excluded dirty StatePath fixtures remain untouched. Per-host SQLite
hash/PATH/pin findings and equal-but-wrong policy reporting are still separate work;
these inventory/key checks do not establish that Phase C may proceed.

## Coverage boundary

The audit covers the surfaces explicitly emitted by `Invoke-ParityAudit`: operating
system, PowerShell engine version, selected services and shares, SQL topology,
Chocolatey, configured pip/npm/NuGet-tool paths, and ParityState file names. It does
**not** inventory installed ATAP PowerShell module names or versions. A clean report
therefore never proves that the same ATAP module versions are installed on both hosts.

## Repository-only desktop diagnostic

`tests/Support/Invoke-ParityIsolatedDesktopAuditTask.ps1` is retained as a repository
support tool for the next few module builds while canonical Antigravity and Copilot
coverage is developed. Its existing tests are in
`tests/Unit/ParityIsolatedDesktopAuditTask.Tests.ps1`.

It reads the two selected UTAT022 desktop installations and writes a case-local
result only from an explicitly owned fixture process. It is not a public module
export or a scheduled audit wrapper, and retaining it does not authorize execution
or production parity-journal changes.

Normal StageContent does not copy `tests/Support`. The next authorized module build
must use fresh staging and inspect the actual archive/signature inventory to ensure
the former `scripts/Invoke-ParityIsolatedDesktopAuditTask.ps1` payload is absent;
relocating source alone cannot clear stale staging. Review retention when accepted
canonical coverage replaces this diagnostic. No automatic build-count deletion
threshold is defined.

## Functional area

Environment / Workstation Setup - START HERE: SolutionDocumentation\NewComputerSetup.md (link-up added 2026-07-07, Sprint 0012 Task 12.46.f)
