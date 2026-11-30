# Retired pre-V6 DatabaseManagement test (legacy 0.1.26 lineage)

Retired 2026-11-28 on Bill's direction (claim `S0017-DbLegacyTests-20261128-01`), from commit
`6764a51ea`. This file was the static contract for the legacy migration
`V00220__Create_AceCommander_Role.sql` and its verifier `Database/Verify/AceCommander/Verify_AceCommanderRole_V00220.sql`.
The V6 clean baseline (`218fd4c2d`, database release 0.1.28) moved that migration to
`Database/Flyway/Archive/ATAPUtilities-Legacy-0.1.26-Pre-V6/`. Against V6 all 8 of its tests failed.

It is historical evidence only. It was moved byte for byte and renamed with a `.retired` suffix so
Pester never discovers it. Do not restore it to `Unit/`.

| Original active path | Archived path | Bytes | SHA-256 |
| --- | --- | ---: | --- |
| `src/ATAP.Utilities.DatabaseManagement.Powershell/tests/Unit/Verify_AceCommanderRole_V00220.Tests.ps1` | `Unit/Verify_AceCommanderRole_V00220.Tests.ps1.retired` | 5983 | `F85C5722E8891FB5B49EBE75BF16DFFA16378A265C385E5F2237FFB28BB31691` |

## V6 rehearsal contract retirement (2026-11-29)

Retired on Bill's approval of the V6 rehearsal contract design (2026-11-29: "Retire the old
hard-coded fixture modes and the LoginDecrypt kind"). The rehearsal contract moved to
`Database/Verify/RehearsalBoundaries.json` schemaVersion 2 (lineage V6). The explicit
Login/Decrypt/Organization fixture modes of `Invoke-FlywayRehearsal` and
`Invoke-DatabasePackageRehearsal`, and the `LoginDecrypt` boundary kind, admitted only pre-V6
histories (V00160/V00170/V00210) and were removed. The private sequence helper below served only
those modes. The v1 contract is archived at
`Database/Verify/Archive/Legacy-0.1.26-Pre-V6/RehearsalBoundaries.v1.json`.

The generic clone-safety tests that used those modes as their vehicle were ported to contract mode
(`Invoke-FlywayRehearsal.ExactTarget.Tests.ps1`, `Invoke-DatabasePackageRehearsal.TargetBinding.Tests.ps1`,
`Invoke-FlywayRehearsal.ContractChain.Tests.ps1`); only the pre-V6 routing tests were retired.

| Original active path | Archived path | Bytes | SHA-256 |
| --- | --- | ---: | --- |
| `src/ATAP.Utilities.DatabaseManagement.Powershell/tests/Unit/Invoke-DatabasePackageRehearsal.Incremental.Tests.ps1` | `Unit/Invoke-DatabasePackageRehearsal.Incremental.Tests.ps1.retired` | 16672 | `20BBD6E0372F7C5AF98C175779B765D034A4EC39C6048081413E1679C09BAEC4` |
| `src/ATAP.Utilities.DatabaseManagement.Powershell/tests/Unit/Invoke-AceCommanderLoginFixtureSequence.Tests.ps1` | `Unit/Invoke-AceCommanderLoginFixtureSequence.Tests.ps1.retired` | 34170 | `68A46480038D66FD71397A6C14AE729F58A5A0C44C573C0A2B63EED4916551FF` |
| `src/ATAP.Utilities.DatabaseManagement.Powershell/private/Invoke-AceCommanderLoginFixtureSequence.ps1` | `Source/Invoke-AceCommanderLoginFixtureSequence.ps1.retired` | 18650 | `6367C1E8FF448139D380A1C1A9D61B74D09221FF2C5660FF17C176F743784715` |

The `ExactTarget` contexts `UNIT1745 organization predecessor route` and `V140 baseline` (7 tests)
were removed in place from that file; they routed pre-V6 V140/V150/V170/V210 histories. Their
V6 equivalents (admitted baselines, refused histories, Plain/BeforeAfter boundaries) are in
`Invoke-FlywayRehearsal.ContractChain.Tests.ps1`.

## Pre-V6 verifiers and LF021 release gate retired (2026-11-29)

Retired on Bill's direction (2026-11-29: "retire the four pre-V6 AceCommander verifier files
together with the old 0.1.21-only release gate"). They were deleted rather than archived here,
because none of them is a DatabaseManagement test; git history keeps them at commit `8e81347cb`.

- The `Database/Verify/AceCommander/` folder: `Verify_Login_V00160_ExactCatalog.sql`,
  `Verify_Decrypt_V00170_ExactCatalog.sql`, `Verify_Organization_V00210.sql`,
  `Verify_AceCommanderRole_V00220.sql`, `AceCommanderRole.Contract.json` and
  `Read-AceCommanderTierPostState.ps1`. Every one names a pre-V6 migration, and the V6 contract
  refuses pre-V6 histories permanently.
- From `src/ATAP.Utilities.BuildTooling.BuildMaster/Plans/`: `DatabasePackageLFReleaseGate.ps1`,
  `DatabaseChangePackage-LF021-Gated.pipeline.json` and the six `DatabaseLF021-*.otter` plans.
  The stage runner `Invoke-DatabasePackageBuildMasterStage.ps1` lost its `LFReleasePhase`,
  `LFReleaseApprovalPath` and `LFReleaseApprovalSha256` parameters and the gate calls. Its run-context
  sweep is now always 14 days. `DatabasePackage-5Stage.Tests.ps1` replaced the `LF021NoPrune` cases
  with `RunContextRetention` cases.
- BuildMaster server items (the LF021 pipeline and plans registered on the server) were not changed.
  Removing them needs Bill's separate approval.