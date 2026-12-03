# ATAP.Utilities.ConfigRootKeys.PowerShell

Builds `$global:configRootKeys` — the host-invariant vocabulary of settings-key
**name** constants used throughout the ATAP PowerShell ecosystem to index
`$global:settings`. This is **Tier 1** of the two-tier global-settings pattern; see
[`SolutionDocumentation/ConfigRootKeys-and-HostSettings.md`](../../SolutionDocumentation/ConfigRootKeys-and-HostSettings.md)
for the full design.

## Usage

```powershell
Import-Module ATAP.Utilities.ConfigRootKeys.PowerShell
Set-GlobalConfigRootKeys     # creates and fully populates $global:configRootKeys
```

The module has no `private/` folder today. Its module entry point treats that
folder as optional, so profile-time `Import-Module` works from an AllUsers
PowerShell 7 profile without requiring an empty placeholder directory (Task 12.63).

`Set-GlobalConfigRootKeys` is the single entry point. It invokes each section
function — `Set-CoreConfigRootKeys`, `Set-OrchestrationConfigRootKeys`, then
`Add-DatabasesConfigRootKeys` (which in turn
invokes the per-database `Set-Databases*ConfigRootKeys` functions),
`Set-SqlInstanceTopologyConfigRootKeys`, `Set-SystemParityMonitorConfigRootKeys`,
`Set-PackageOwnershipConfigRootKeys`, `Set-BuildMasterConfigRootKeys`,
`Set-RulesManagementConfigRootKeys`, `Set-ContentSummaryConfigRootKeys`,
`Add-PackageRepositoriesConfigRootKeys`, and `Set-PkiConfigRootKeys` — **by name, in a
fixed order**.

`Set-PkiConfigRootKeys` (0.1.21) adds `PkiConfigRootKey` → `Pki` and seventeen member names
for the two-tier PKI with revocation. They cover CRL delivery host, alias, port and
publication folder; the issuing host and CA path; CRL validity, cadence and health
thresholds; flush hosts; and per-organization CA data. Consumers read a leaf by dotted path,
for example `Pki.CrlDeliveryHost`. `CrlDeliveryHost` and `CrlDeliveryAddress` (its LAN address,
written to each host's `atap-pki` hosts-file line) are the values to change when CRL delivery
moves to another host (DPOM). Keep the section and nested values as plain hashtables, which
`Get-PVal` walks; it does not walk ordered dictionaries. `CrlAlias` and `CrlServerPort` are compiled into every issued
certificate, so changing them means re-issuing every certificate. The ATAP.IAC fragment
`HostSettings.IAC.Fragment.Pki.ps1` supplies the values.

0.1.22 adds an eighteenth member, `PkiStoreCasConfigRootKey` → `StoreCas`: the CAs whose key is a
non-exportable key in `LocalMachine\My` (the ATAP Consulting device issuing CAs), each entry an
`OrganizationToken`, `CaFileStem` and `Thumbprint`. `Invoke-PkiCrlPublisher` signs and publishes
their CRLs on the same run as the issuing CAs.

`Set-ContentSummaryConfigRootKeys` (0.1.21) adds `KeywordDictionaryConfigRootKey` →
`KeywordDictionary`. That one settings entry is a nested hashtable (`Path`,
`KeywordsPath`, `RepositoryRoots`) so that `Get-PVal` resolves each leaf by dotted path,
for example `KeywordDictionary.Path`. The ATAP.IAC fragment
`HostSettings.IAC.Fragment.ContentSummary.ps1` supplies the values, and the
ContentSummary module's keyword dictionary functions consume them.

The orchestration section defines seventeen flat setting-name constants immediately
after Core. This is a **source candidate only, not deployed**. It supplies no
host settings, defaults, measured bounds, custody choices or producer admission.
Direct calls require an initialized Hashtable; matching repeat calls are safe,
and conflicting mappings are refused before any additions. `-WhatIf` does not
mutate the dictionary.

The SQL topology section defines only host-invariant schema keys. ATAP.IAC's
`HostSettings.IAC.Fragment.SqlInstanceTopology.ps1` remains the single source of
truth for current/planned hosts, instance names, filesystem paths, and TCP ports.

The package-ownership section defines three keys only: the section root
`PackageOwnership`, its `SchemaVersion`, and `ManagerOwnership`. This is the
narrow contract of WinGet Plan r21 section R19.4. ATAP.IAC's
`HostSettings.IAC.Fragment.PackageOwnership.ps1` supplies the values; on both
hosts, WinGet owns `SQLite.SQLite` and `PDQ.PDQInventory`, and Chocolatey ids
matching `^sqlite$` or `^pdq-inventory$` are excluded. Consumers read
`$global:settings[$crk['PackageOwnershipConfigRootKey']][$crk['PackageOwnershipManagerOwnershipConfigRootKey']]`.
The broader plan's `DotNetBaseline` key is deliberately not registered yet.

The package-repository section also defines canonical settings keys for ProGet
credential **SecretName references**: `ProGetAdminApiKeySecretName` and
`ProGetBuildMasterApiKeySecretName`. ATAP.IAC supplies names such as
`ProGet.Admin.API.Key`; neither ConfigRootKeys nor host settings contain secret
values. Older environment-variable-name keys remain compatibility-only while
Sprint 0013 Task 13.62.c/d migrates callers.

## Design rules

- **Eponymous functions only.** Every file in `public/` defines exactly one advanced
  function (cmdlet shape, `begin`/`process`/`end`) named for the file. No top-level
  executable code runs at import time.
- **Explicit loading, no discovery.** Each set of ConfigRootKeys is an explicitly named
  `Set-*ConfigRootKeys` / `Add-*ConfigRootKeys` function listed in the manifest and in
  the orchestrator's ordered invocation list. There is no `*.ConfigRootKeys.ps1`
  fragment scan.
- **In-module sibling resolution.** When run from source, each orchestrator dot-sources
  its callees from their co-located source files so the in-development sprint-worktree
  version wins over any installed production module that autoloading might otherwise
  resolve. In a built module the merged `.psm1` functions are used instead.

See [`INDEX.md`](INDEX.md) for the file map, the explicit-loading rules, the
sibling-resolution guard, and how to add a new section.

## Tests

```powershell
Import-Module Pester -RequiredVersion 6.2.0
Invoke-Pester -Path ./tests/Unit -Output Minimal
```

- Version bumped to 0.1.4 in Sprint 11

## Functional area

Environment / Workstation Setup - START HERE: SolutionDocumentation\NewComputerSetup.md (see also ConfigRootKeys-and-HostSettings.md) (link-up added 2026-07-07, Sprint 0012 Task 12.46.f)
