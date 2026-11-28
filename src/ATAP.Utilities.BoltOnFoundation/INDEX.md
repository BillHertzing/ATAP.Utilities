# ATAP.Utilities.BoltOnFoundation index

| Item | What it is |
| --- | --- |
| [ReadMe.md](ReadMe.md) | Purpose, project list, constraints, and status |
| [ATAP.Utilities.BoltOnFoundation.csproj](ATAP.Utilities.BoltOnFoundation.csproj) | The facade project |
| [ATAP.Utilities.BoltOnFoundation.Interfaces.csproj](Interfaces/ATAP.Utilities.BoltOnFoundation.Interfaces.csproj) | The separately packaged Release 2 contracts |
| [Documentation/INDEX.md](Documentation/INDEX.md) | Design and implementation documentation, and the keyword dictionary |
| `StringConstants/`, `Enumerations/`, `Model/` | Additional Foundation project scaffolding |
| `DefaultConfiguration/` | Default configuration values |
| `Registry/` | Publisher and product-code registry foundation |
| `Persistence/` | The layer below the ORM |
| `Orm/EFCore/`, `Orm/EFCore/Sqlite/`, `Orm/Dapper/` | ORM adapters |
| `Shim/`, `Shim/Sqlite/` | Persistence shims |
| `Installer/`, `Installer/Shim/`, `Installer/Shim/Sqlite/` | BoltOn installer and its shims |
| `Updater/`, `Updater/Shim/`, `Updater/Shim/Sqlite/` | BoltOn updater and its shims |

## Release 2 interfaces

- [IBoltOnDescriptor](Interfaces/IBoltOnDescriptor.cs)
- [IBoltOnLifecycle](Interfaces/IBoltOnLifecycle.cs)
- [IBoltOnHostFileConnectionFactory](Interfaces/IBoltOnHostFileConnectionFactory.cs)

Tests are in `tests/ATAP.Utilities.BoltOnFoundation*.UnitTests/` at the repository root.
