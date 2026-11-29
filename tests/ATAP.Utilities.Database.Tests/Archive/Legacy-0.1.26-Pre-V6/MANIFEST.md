# Retired pre-V6 Database unit tests (legacy 0.1.26 lineage)

Retired 2026-11-28 on Bill's direction (claim `S0017-DatabaseRebuild-20261128-01`), from
commit `8cd5e0466`. These 18 files tested the legacy migration lineage (V00010-V00220,
RPRRSBSI-V4, ContentSummary, AISupervisor, Tags), which the V6 clean baseline (`218fd4c2d`, database
release 0.1.28) moved to `Database/Flyway/Archive/ATAPUtilities-Legacy-0.1.26-Pre-V6/`. Against V6 they
failed 145 tests in 18 containers. That blocked the BuildMaster Database unit-test gate for
ATAPUtilities.Database 0.1.29 (build 21643, execution 23078).

They are historical evidence only. Each file was moved byte for byte and renamed with a `.retired`
suffix, so Pester never discovers it, even in a run over the whole test project. Do not restore
them to `Unit/`. Write any V6 contract as a new test.

| Original active path | Archived path | Bytes | SHA-256 |
| --- | --- | ---: | --- |
| `tests/ATAP.Utilities.Database.Tests/Unit/AceAISupervisorCacheTokens.Migration.Tests.ps1` | `Unit/AceAISupervisorCacheTokens.Migration.Tests.ps1.retired` | 4863 | `469BA8AE30674D685D20A38A9F2419BB52AFDDE61B8F6D0F462C6F54462F9DF2` |
| `tests/ATAP.Utilities.Database.Tests/Unit/AceAISupervisorTelemetry.Migration.Tests.ps1` | `Unit/AceAISupervisorTelemetry.Migration.Tests.ps1.retired` | 22072 | `9594C4CB01466E6691ECFDD582F15FEFF94B68F8327599F98AC72CBD065331F4` |
| `tests/ATAP.Utilities.Database.Tests/Unit/AceCommanderRole.Migration.Tests.ps1` | `Unit/AceCommanderRole.Migration.Tests.ps1.retired` | 10197 | `D23C3A77C1FC1D4D6C27039D4223B2A880FE15D00B41C45A8C5D81741CC62E51` |
| `tests/ATAP.Utilities.Database.Tests/Unit/AceGatherContentSubmission.Migration.Tests.ps1` | `Unit/AceGatherContentSubmission.Migration.Tests.ps1.retired` | 17320 | `4633A87BABB60249E60E8B8152CB7FD3CFA41C75F31418781E5F18931BE1A785` |
| `tests/ATAP.Utilities.Database.Tests/Unit/AceOutpostContentSummaryPrototype.Migration.Tests.ps1` | `Unit/AceOutpostContentSummaryPrototype.Migration.Tests.ps1.retired` | 9324 | `041A7F1A2AABC10A50A150D2DB5BA42ADBB4800D9926063CA6331D453166259C` |
| `tests/ATAP.Utilities.Database.Tests/Unit/ContentSummary-Contract.Tests.ps1` | `Unit/ContentSummary-Contract.Tests.ps1.retired` | 7498 | `404A653559A2FF4507D7F3BF600EB5357B4628BF5D78D841FEF40E4CFA14B10C` |
| `tests/ATAP.Utilities.Database.Tests/Unit/CurrentMigrationBaseline.Tests.ps1` | `Unit/CurrentMigrationBaseline.Tests.ps1.retired` | 21373 | `A80181E687E5ECA0845DCFFA3FABD3BCA50E4B085A3A3E572124C5BACD61DF65` |
| `tests/ATAP.Utilities.Database.Tests/Unit/DatabasePackageExpectations.Tests.ps1` | `Unit/DatabasePackageExpectations.Tests.ps1.retired` | 3828 | `D1BCE93F7E0E0F863DF0081B9D8BA4B14F03728BE70ECD8372969A0E909FE4A7` |
| `tests/ATAP.Utilities.Database.Tests/Unit/OrganizationMigrationPackage.Tests.ps1` | `Unit/OrganizationMigrationPackage.Tests.ps1.retired` | 14570 | `AD146CF920FE9600D839A2240F323550FA9776A2966BE023D2296335685270BD` |
| `tests/ATAP.Utilities.Database.Tests/Unit/PhiloteTemporalValidity-Source.Tests.ps1` | `Unit/PhiloteTemporalValidity-Source.Tests.ps1.retired` | 8781 | `EA72F9DB41FF024AA5B48D60D7B158CB474C9196CE322194BDF04ADE2FC61DB8` |
| `tests/ATAP.Utilities.Database.Tests/Unit/PhiloteValidityPeriod-SameIdentityKey.Tests.ps1` | `Unit/PhiloteValidityPeriod-SameIdentityKey.Tests.ps1.retired` | 16152 | `90B9B0060555388B1C2A401038F065CF83777592B7AD113A97A4CFA791324162` |
| `tests/ATAP.Utilities.Database.Tests/Unit/RPRRSBSI-V4-ContentSummaryProvisioning.Migration.Tests.ps1` | `Unit/RPRRSBSI-V4-ContentSummaryProvisioning.Migration.Tests.ps1.retired` | 12501 | `5C2F97C285A391F5BE4B7AE8884D731B7FC6ABDCC04D8174AE209458DEEB57A9` |
| `tests/ATAP.Utilities.Database.Tests/Unit/RPRRSBSI-V4-ContentSummaryRuntimeQueryBoundary.Migration.Tests.ps1` | `Unit/RPRRSBSI-V4-ContentSummaryRuntimeQueryBoundary.Migration.Tests.ps1.retired` | 18640 | `63CA6FC4CBF70A3A03A983D615714985592857F86071767DCA6B116415A26566` |
| `tests/ATAP.Utilities.Database.Tests/Unit/RPRRSBSI-V4-ContentSummaryRuntimeQueryDenialCorrection.Migration.Tests.ps1` | `Unit/RPRRSBSI-V4-ContentSummaryRuntimeQueryDenialCorrection.Migration.Tests.ps1.retired` | 12294 | `A4AB3311F79E06C7E97E7AF3954EC415F6478FE51580CB82163ED60F52CC1112` |
| `tests/ATAP.Utilities.Database.Tests/Unit/RPRRSBSI-V4-ContentSummarySchemaQuery.Migration.Tests.ps1` | `Unit/RPRRSBSI-V4-ContentSummarySchemaQuery.Migration.Tests.ps1.retired` | 17197 | `E4FACACEB313FDA37959712DC0AC4E264FAFD0421B018C814AD3C206FDAEC9AC` |
| `tests/ATAP.Utilities.Database.Tests/Unit/RPRRSBSI-V4-CoreIdentityOverlay.Migration.Tests.ps1` | `Unit/RPRRSBSI-V4-CoreIdentityOverlay.Migration.Tests.ps1.retired` | 33356 | `36F85423DCC19E211EF6FA13357DB26FE32BF520A0581923F5C97CF017704D32` |
| `tests/ATAP.Utilities.Database.Tests/Unit/RPRRSBSI-V4-TagsRelationsAssignments.Migration.Tests.ps1` | `Unit/RPRRSBSI-V4-TagsRelationsAssignments.Migration.Tests.ps1.retired` | 22323 | `1DA514800A3DFF25D8B5CE78B891CA10796623D4A5D980F89B385F7A36A5B5F1` |
| `tests/ATAP.Utilities.Database.Tests/Unit/TagRoot-Source.Tests.ps1` | `Unit/TagRoot-Source.Tests.ps1.retired` | 28040 | `4934BFA3706BD812B5D0C1BD1C174BAD904055118986DCCD4475AAABD4160000` |
