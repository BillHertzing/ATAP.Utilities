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
