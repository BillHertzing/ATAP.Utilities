# ATAP.Utilities.Sqlite.MigrationContract

The shared contract for the Flyway-like migrations of the AceOutpost Core host file and the BoltOn stores
(`HostFile-Migration-Design.md`, draft 3). Plan task K-01.

| Part | Type |
| --- | --- |
| The `MigrationHistory` and `MigrationTarget` DDL, as embedded text | `MigrationContractDdl` |
| Upper-case-hex SHA-256 of a script's exact bytes | `MigrationHash` |
| A declared script (`V<NNNN>__<Description>.sql`, kind, bytes, `foreignKeysOff`) and lineage checks | `MigrationScript` |
| The statement lint (§3.3) | `MigrationLint` |
| Owned-table DDL, target and history validation; the complete read-only check (§7) | `MigrationContractValidator` |
| The exact-text object comparison against an in-memory reference (§6.3 step 5) | `SchemaObjectComparison` |
| A test builder that creates a file exactly as the migrator does (§6.5, without the ACL step) | `MigrationTestBuilder` |

Each script and its history row commit in one immediate transaction, or not at all.

The library references `Microsoft.Data.Sqlite.Core` only; each consumer brings its own SQLite engine bundle.
