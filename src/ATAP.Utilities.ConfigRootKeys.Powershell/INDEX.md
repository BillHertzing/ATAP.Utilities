# ATAP.Utilities.ConfigRootKeys.PowerShell — INDEX

This module bootstraps `$global:configRootKeys`, the canonical hashtable of key
**name** constants used throughout the ATAP codebase to look values up in
`$global:settings`.

The module is loaded early in the PowerShell profile so that subsequent settings
fragments and consumers can refer to keys by their well-known constant names
rather than hard-coding strings.

## Module Files

| File                                          | Role                                                                                |
| --------------------------------------------- | ----------------------------------------------------------------------------------- |
| `ATAP.Utilities.ConfigRootKeys.PowerShell.psd1` | Module manifest                                                                     |
| `ATAP.Utilities.ConfigRootKeys.PowerShell.psm1` | Module entry point (dot-sources `public/` scripts)                                  |
| `ReadMe.md`                                   | Module overview                                                                     |
| `version.json`                                | NBGV version configuration                                                          |
| `tests/Unit/`                                 | Pester 6.2.0 tests: orchestration, in-module sibling resolution, and the no-top-level-code / eponymous-function structural rules |

The module entry point makes its `private/` directory optional. This preserves
normal profile-time imports while the module has only public functions (Task 12.63).

## Public Scripts

Every file in `public/` is an **eponymous advanced function** (cmdlet shape with
`begin`/`process`/`end`) — there is **no top-level executable code** and there are
**no `*.ConfigRootKeys.ps1` fragments**. The invocation order is fixed and made
**explicit** by `Set-GlobalConfigRootKeys`; nothing is discovered by a directory scan.

| File                                                  | Order | Role                                                                                              |
| ----------------------------------------------------- | ----- | ------------------------------------------------------------------------------------------------- |
| `public/Set-GlobalConfigRootKeys.ps1`                 |  —    | Entry-point orchestrator. Invokes the section functions below, by name, in a fixed order.         |
| `public/Set-CoreConfigRootKeys.ps1`                   |  1    | Bootstrap. Creates `$global:configRootKeys` and registers core/non-domain keys. Must run first.   |
| `public/Set-OrchestrationConfigRootKeys.ps1` | 2 | Seventeen flat orchestration name constants; source candidate only, no host settings or defaults. |
| `public/Add-DatabasesConfigRootKeys.ps1`              |  3    | Adds database connection key constants, then invokes the per-database section functions by name.  |
| `public/Set-DatabasesATAPUtilitiesConfigRootKeys.ps1` |  3a   | Per-database section function for the ATAPUtilities database name key.                             |
| `public/Set-DatabasesAceCommanderConfigRootKeys.ps1`  |  3b   | Per-database section function for the AceCommander database name key.                              |
| `public/Set-SqlInstanceTopologyConfigRootKeys.ps1`    |  4    | Host-invariant schema keys for the ATAP.IAC SQL host/instance topology map (identity, lifecycle, paths, and fixed TCP port fields). |
| `public/Set-SystemParityMonitorConfigRootKeys.ps1` | 5 | SystemParityMonitor schema and package-profile key constants. |
| `public/Set-PackageOwnershipConfigRootKeys.ps1` | 6 | Package-manager ownership key constants: `PackageOwnershipConfigRootKey` → `PackageOwnership`, `PackageOwnershipSchemaVersionConfigRootKey` → `SchemaVersion`, `PackageOwnershipManagerOwnershipConfigRootKey` → `ManagerOwnership` (WinGet Plan r21 R19.4 narrow contract; no DotNetBaseline key yet). Values come from ATAP.IAC `HostSettings.IAC.Fragment.PackageOwnership.ps1`. |
| `public/Set-BuildMasterConfigRootKeys.ps1`            |  7    | BuildMaster automation paths, endpoint, and the module→application map (`BuildMasterApplicationByModuleConfigRootKey`) key constants. |
| `public/Set-RulesManagementConfigRootKeys.ps1`        |  8    | Rules-Management framework key constants.                                                          |
| `public/Set-ContentSummaryConfigRootKeys.ps1`         |  9    | ContentSummary keyword dictionary: `KeywordDictionaryConfigRootKey` → `KeywordDictionary`, a nested settings entry (`Path`, `KeywordsPath`, `RepositoryRoots`) resolved by `Get-PVal` dotted paths. Values come from ATAP.IAC `HostSettings.IAC.Fragment.ContentSummary.ps1`. |
| `public/Add-PackageRepositoriesConfigRootKeys.ps1`    | 10    | **Single source of truth** for ProGet / NuGet / PowerShellGet feed key constants, including canonical ProGet admin and BuildMaster API-key SecretName setting keys. Five-tier canonical set (Experimental / Development / Integration / QA / Stable). Loads no sub-fragments. |
| `public/Set-PkiConfigRootKeys.ps1` | 11 | PKI with revocation (Sprint 0017): `PkiConfigRootKey` → `Pki`, plus eighteen member names (`SchemaVersion`, `CrlDeliveryHost`, `CrlDeliveryAddress`, `CrlAlias`, `CrlServerPort`, `CrlPublishPath`, `IssuingHost`, `CaBasePath`, `IssuingCrlValidityDays`, `RootCrlValidityDays`, `InterceptionCrlValidityDays`, `CrlCadence`, `CrlResignIntervalDays`, `CrlWarningDays`, `CrlCriticalDays`, `CrlFlushHosts`, `Organizations`, and since 0.1.22 `StoreCas`) resolved by `Get-PVal` dotted paths such as `Pki.CrlDeliveryHost`. Values come from ATAP.IAC `HostSettings.IAC.Fragment.Pki.ps1`. |

### Explicit loading — no fragment discovery

The previous design dropped `*.ConfigRootKeys.ps1` "fragments" into `public/` and let a
higher-level function **discover** them with `Get-ChildItem` scans. That is no longer
allowed. Every set of ConfigRootKeys must be an **explicitly named** `Set-*ConfigRootKeys`
(or `Add-*ConfigRootKeys`) function, listed in `FunctionsToExport` in the manifest and
named in the ordered invocation list inside `Set-GlobalConfigRootKeys`
(and `Add-DatabasesConfigRootKeys` for the per-database sections). To add a new section:

1. Create `public/Set-<Domain>ConfigRootKeys.ps1` as an eponymous cmdlet that guards on
   `$global:configRootKeys` existing and `.Add(...)`s its keys inside the `process` block.
2. Add the function name to `FunctionsToExport` in the `.psd1`.
3. Add the function name to the ordered list in the appropriate orchestrator
   (`Set-GlobalConfigRootKeys`, or `Add-DatabasesConfigRootKeys` for a database).

### In-module sibling resolution (development-from-source guard)

When a higher-level function (e.g. `Set-GlobalConfigRootKeys`) calls a lower-level
function in the **same module** (e.g. `Set-CoreConfigRootKeys`) while running **from
source** — its `.ps1` dot-sourced individually rather than imported as a built module —
PowerShell command **autoloading** would resolve the first match on `$env:PSModulePath`.
If an **installed, production-grade** copy of this module is present, autoloading loads
*that* version and silently shadows the in-development code in the sprint worktree.

To guarantee the co-located (sprint-worktree) version wins, each orchestrator's `begin`
block dot-sources every section function it invokes from the co-located source file
(`-Path` directory, default `$PSScriptRoot`) **when that file is present**:

- **Running from source** — the sibling `.ps1` exists next to the orchestrator → it is
  dot-sourced into the orchestrator's local scope, so `& <SectionFunction>` resolves the
  worktree version, not an installed one.
- **Built / installed module** — the build merges all `public/*.ps1` into the single
  `.psm1`, so the individual files are absent; the already-loaded module-scoped function
  is used (which, in production, is exactly the installed version you want).
- **Neither present** — an actionable error names the missing function and the path it
  looked for.

This is the canonical pattern for "a higher-level function calling a lower-level function
in the same module under development." A scope-creep item tracks propagating it to the
other ATAP PowerShell modules.

## Deprecated / Removed Files

| File                                                       | Status                                                                  |
| ---------------------------------------------------------- | ----------------------------------------------------------------------- |
| `public/BuildMaster.ConfigRootKeys.ps1`                    | **Renamed** to `Set-BuildMasterConfigRootKeys.ps1` (now an eponymous cmdlet). |
| `public/RulesManagement.ConfigRootKeys.ps1`                | **Renamed** to `Set-RulesManagementConfigRootKeys.ps1`.                  |
| `public/Databases.ATAPUtilities.ConfigRootKeys.ps1`        | **Renamed** to `Set-DatabasesATAPUtilitiesConfigRootKeys.ps1`.           |
| `public/Databases.AceCommander.ConfigRootKeys.ps1`         | **Renamed** to `Set-DatabasesAceCommanderConfigRootKeys.ps1`.            |
| `public/PackageRepositories.Nuget.ConfigRootKeys.ps1`      | **Removed (PF cleanup, Sprint 0007).** Consolidated into `Add-PackageRepositoriesConfigRootKeys.ps1`. |
| `public/PackageRepositories.PowershellGet.ConfigRootKeys.ps1` | **Removed (PF cleanup, Sprint 0007).** Consolidated into `Add-PackageRepositoriesConfigRootKeys.ps1`. |

## Key Naming Conventions

- ConfigRootKey constant name: ends with `ConfigRootKey`
  (e.g. `ProGetFeedNuGetExperimentalFeedNameConfigRootKey`).
- The **value** assigned to a ConfigRootKey is the literal string used as a key
  into `$global:settings`
  (e.g. `'ProGetFeedNuGetExperimentalFeedName'`).
- The **value stored at that `$global:settings` key** is the actual runtime data
  — for ProGet feeds, the lowercase canonical feed name
  (e.g. `'nuget-experimental'`, `'powershellget-experimental'`).

## Tier Mapping (Canonical Five-Tier Pipeline)

| Tier         | NBGV label    | NuGet feed name      | PowerShellGet feed name     |
| ------------ | ------------- | -------------------- | --------------------------- |
| Experimental | `-Sprint-`    | `nuget-experimental` | `powershellget-experimental`|
| Development  | `-Alpha-`     | `nuget-development`  | `powershellget-development` |
| Integration  | `-Beta-`      | `nuget-integration`  | `powershellget-integration` |
| QA           | `-QA-`        | `nuget-qa`           | `powershellget-qa`          |
| Stable       | _(no label)_  | `nuget-stable`       | `powershellget-stable`      |

## Related Documentation

- `SolutionDocumentation/Immutable-Build-Strategy.md` — canonical five-tier feed
  dependency / promotion policy (supersedes the retired Explainer 0111 report).
- Feed name and URL defaults are defined in this module's PackageRepositories
  ConfigRootKeys files (the former `ATAP.IAC/constants/FeedConstants.psd1` was
  removed 2026-07-07, Sprint 0012 Task 12.46.d — content had been migrated here).

- Version bumped to 0.1.4 in Sprint 11



## Orchestration source candidate (Task 17.19.a)

`Set-OrchestrationConfigRootKeys` follows Core immediately and registers exactly
the seventeen flat `NConfigRootKey` to `N` mappings selected from the orchestration
configuration catalogue. It requires an initialized Hashtable, checks all conflicts
before adding missing keys, preserves unrelated keys, and permits repeat calls.
`-WhatIf` adds nothing. Importing the module defines functions without registering
these names. A source candidate is not installed or deployed: host values,
measurements, policy approval and producer admission remain separate.

The focused tests cover exact mappings, conflicts, idempotency and `-WhatIf`.
The global and structural suites cover explicit order, repeated initialization,
exports, import nonmutation and a missing section using a disposable fixture under
the repository's `_generated/` directory.
