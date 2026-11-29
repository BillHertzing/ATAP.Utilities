# Release Notes — ATAP.Utilities.DatabaseManagement.Powershell

## sprint-0017

- **0.1.28** — A full database reset now re-grants the BuildMaster deployment principal.
  `DatabaseProvisioning -Force` drops and recreates the database, which removes every
  database user, and `CreateLoginAndUser.sql` recreates only the connection's own login.
  So after the 2026-11-26 Experimental reset, `UTAT022\SvcBuildMaster` had no user in
  `ATAPUtilities`, and the 0.1.29 database deployment failed with "Cannot open database"
  (BuildMaster execution 23074).
  - New `Invoke-DatabaseProvisioningDeploymentPrincipal`. It reads the machine and named
    instance from the provisioning connection, resolves the host-local account (default
    `SvcBuildMaster`) and its SID, grants `db_owner` on exactly that database through
    `Set-SqlDatabasePackageDeploymentPrincipal`, and requires a compliant re-audit. It
    changes no server roles.
  - `DatabaseProvisioning` calls it after every provisioning script succeeds. The new
    parameters `DeploymentPrincipalMode` (`IfAccountExists` by default, `Required` or `Skip`),
    `DeploymentServiceAccountName` and `DeploymentServiceAccountSid` resolve from
    `<Database>.<Environment>.*` settings. With `IfAccountExists`, a host without the account
    warns and skips. A failed grant fails provisioning.
  - The rule covers every reset path, because all of them run through `DatabaseProvisioning`:
    `Reset-SprintDatabases`, `Build-DatabaseWithFlyway -Force`, `Rebuild-All-AllInstances`,
    `Rebuild-All` and `Reset-DatabaseLadderTier`.
- **0.1.28** (same unpublished release) — The rehearsal boundary contract now describes the V6
  database baseline. The 2026-11-27 rebaseline (`218fd4c2d`) left
  `Database/Verify/RehearsalBoundaries.json` describing the pre-V6 lineage, so every contract
  rehearsal refused the V6 package. The ATAPUtilities.Database 0.1.29 Experimental stage stopped
  there (execution 23082), and 37 module tests failed.
  - `Read-RehearsalBoundaryContract` reads only contract schemaVersion 2 and refuses
    schemaVersion 1. The contract names its lineage (`V6`). It pins every migration's script,
    Flyway description and Flyway checksum, and derives boundary membership from that list. It
    admits an `empty` baseline (a freshly reset database) and lists refused lineages by checksum
    fingerprint, proved against the archived scripts. With `-MigrationsPath`, it checks each
    package file's Flyway checksum against its pin.
  - New private `Get-FlywayMigrationChecksum` computes Flyway's line-ending-insensitive CRC32.
    It reproduces all seven Experimental `flyway_schema_history` checksums.
  - `Invoke-FlywayRehearsal` reads the full history row (version, description, type, script,
    checksum, success); a missing history table counts as empty. Before any Flyway call, it
    refuses a clone holding a refused lineage, with a message naming the full database reset as
    the fix, and any history that is not the exact contract prefix. The new `Baseline` boundary
    kind runs validate, migrate, validate and then a pinned After verifier
    (`Database/Verify/V6/Verify_V6_Baseline_V00034.sql`, which checks the exact Commander security
    surface). A clone already at the boundary gets validate only, then the verifier.
  - Fixed a strict-mode failure: a boundary without verifiers threw "The property 'Count' cannot
    be found" under `Set-StrictMode -Version Latest`, the mode the BuildMaster stage runs in.
    Fixed a `-WhatIf` failure: member-name `ForEach-Object` honoured WhatIf and returned no
    migration names.
  - Retired the pre-V6 explicit `LoginFixturePath`, `DecryptFixturePath` and
    `OrganizationFixturePath` modes, the `LoginDecrypt` kind and the private
    `Invoke-AceCommanderLoginFixtureSequence`. The archive manifest is
    `tests/Archive/Legacy-0.1.26-Pre-V6/MANIFEST.md`.

## sprint-0014

- Retired `Export-RuleToTextFile` and its example because they consumed the
  superseded pre-V3 Rule and temporal result shape. They are no longer exported
  by the source manifest. No replacement Rule Export command is currently
  supported.

## sprint-0009

- **0.1.6** — Rebuilt and re-promoted to Production (`powershellget-stable`) via the
  BuildMaster `PowerShellModule-5Stage` pipeline. This supersedes the **0.1.4** package,
  which was defective: it shipped only the `.psd1`/`.psm1` and omitted the `public/` +
  `private/` source folders, so its source `.psm1` (which dot-sources
  `$PSScriptRoot\public\*.ps1`) loaded **0 of 32** functions at import. The 0.1.6 package
  is built through `module.build.ps1`, which inlines every function into a self-contained
  `.psm1` (`Build-PSModulePsm1`), so the module exports all of its cmdlets when installed
  from the feed. Install with
  `Install-Module -Name ATAP.Utilities.DatabaseManagement.Powershell -RequiredVersion 0.1.6 -Repository powershellget-stable -Scope AllUsers`.
- Fixed a unit-test bug in `Invoke-FlywayRehearsal.Tests.ps1` ("passes the resolved
  SqlConnection through to Invoke-Flyway") that passed a `[PSCustomObject]` into the real
  `Invoke-Flyway`'s `[Microsoft.Data.SqlClient.SqlConnection]`-typed parameter and failed
  only under the promoted-module tier tests (where the real module assembly is loaded). The
  test now constructs a real unopened `SqlConnection` when the type is available and skips
  cleanly otherwise.

## sprint-0007

- Added Stream J database lifecycle cmdlets: `Resolve-DbInstanceName`, `New-DeveloperScratchDb`, `New-FeatureSharedDb`, `Remove-DeveloperScratchDb`, and `Remove-FeatureSharedDb`.
- Added `Invoke-FlywayRehearsal` to run Flyway against a per-run ephemeral rehearsal database and drop it in `finally`.
- Added `Resolve-DatabaseSqlConnection` to centralize validation for existing SQL connections, Bitwarden connection-string secrets, and `Get-PVal`-resolved connection parts.
- Added mocked unit tests for the lifecycle cmdlets and an opt-in `Integration` test for the `EXPWHERTZING`/Flyway rehearsal path.
- Removed import-time side effects from public scripts so the module can import and export the Stream J cmdlets cleanly.

## sprint-0006

- Moved `Export-RuleToTextFile.ps1` and `Example-RuleExport.ps1` from `Database/Powershell/public/` into this module's `public/` directory. These functions are now packaged and versioned with the module.
