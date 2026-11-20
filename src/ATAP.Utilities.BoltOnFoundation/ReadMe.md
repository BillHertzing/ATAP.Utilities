# ATAP.Utilities.BoltOnFoundation

The BoltOn Foundation is the set of packages every Ace BoltOn, and every host that
accepts BoltOns, builds on. The canonical spelling is **BoltOn**.

**Status: infrastructure only (0.1.0).** The projects, solution entries, filter
entries and test projects exist. No contract types exist yet. The contracts are
designed and reviewed before they are written here.

## What a BoltOn is

A BoltOn is a product that adds a capability to an Ace Outpost. It has a publisher
code and a product code, an owner and a version. Each code is a string with a Philote,
which is a GUID; release 1 manifests and paths carry the string. It owns its host
file and, optionally, user files. It is installed and updated, and it echoes its data
to Ace Commander.

A BoltOn is not a plugin. A plugin is an interchangeable provider behind one contract
inside a component, chosen by configuration. BoltOns *use* plugins: the persistence
layer under a BoltOn is a plugin slot, and the SQLite shims here are the first
providers for it. See `ATAP.Utilities.Plugin`.

## Projects

Dependencies point downward only:
`StringConstants → Enumerations → Interfaces → Model`. No child references the facade.

| Project (prefix `ATAP.Utilities.BoltOnFoundation`) | Folder | Purpose |
| --- | --- | --- |
| *(facade)* | `.` | References every child except the two ORM adapters. Holds no code |
| `.StringConstants` | `StringConstants` | String constants |
| `.Enumerations` | `Enumerations` | Enumerations |
| `.Interfaces` | `Interfaces` | Contracts that define a BoltOn and how a host interacts with one |
| `.Model` | `Model` | Types that implement the contracts |
| `.DefaultConfiguration` | `DefaultConfiguration` | Default configuration values |
| `.Registry` | `Registry` | Foundation of the registry of publisher and product-code identifiers |
| `.Persistence` | `Persistence` | The layer below the ORM: file location and names, connections, transactions and schema application |
| `.Orm.EFCore` | `Orm\EFCore` | EF Core adapter, for a BoltOn that chooses EF Core |
| `.Orm.EFCore.Sqlite` | `Orm\EFCore\Sqlite` | SQLite provider for the EF Core adapter |
| `.Orm.Dapper` | `Orm\Dapper` | Dapper adapter, for a BoltOn that chooses Dapper |
| `.Shim` | `Shim` | Facade for the persistence shims |
| `.Shim.Sqlite` | `Shim\Sqlite` | SQLite persistence shim |
| `.Installer` | `Installer` | Reads a BoltOn's schema files and creates its host files |
| `.Installer.Shim` | `Installer\Shim` | Facade for the installer's database-specific shims |
| `.Installer.Shim.Sqlite` | `Installer\Shim\Sqlite` | SQLite shim for the installer |
| `.Updater` | `Updater` | Applies a BoltOn's schema revisions to its host files |
| `.Updater.Shim` | `Updater\Shim` | Facade for the updater's database-specific shims |
| `.Updater.Shim.Sqlite` | `Updater\Shim\Sqlite` | SQLite shim for the updater |

Each project is its own package and carries its own `version.json`, starting at `0.1.0`.

## Choosing an ORM

A BoltOn chooses its object-relational mapper, EF Core or Dapper, when it is built, and
references only that adapter. The ORM is not a plugin slot; the database is. Both
adapters sit above `.Persistence`, which holds everything that does not depend on the
ORM. The facade leaves the adapters out so that a BoltOn using one ORM does not receive
the other through the facade package.

## Tests

Twelve xUnit projects under `tests\`, named `<Project>.UnitTests`, one for each project
that will hold behaviour. Each currently holds one placeholder test that proves the
reference to its subject is wired. Assertions use FluentAssertions.

## Constraints

- ATAP.Utilities is a leaf library: nothing here may depend on Ace or AceCommander.
- Hosting and dependency-injection *abstractions* are allowed. ASP.NET Core types are not.
- No database or ORM package is referenced yet. The adapter projects are empty until
  the central package pins for EF Core, Dapper and SQLite are in place.
- Nothing is published. Publication waits on the review of the BuildMaster pipeline
  for C# libraries.

## Documentation

Design and implementation documentation goes in the `Documentation` folder as it is
written. See [INDEX.md](INDEX.md).
