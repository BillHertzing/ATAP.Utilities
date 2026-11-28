# ATAP.Utilities.BoltOnFoundation

BoltOn Foundation defines the contracts an Ace Outpost host uses to load and
operate a BoltOn. The facade groups the Foundation projects. Hosts and BoltOns
that need only the shared contracts can reference
`ATAP.Utilities.BoltOnFoundation.Interfaces` directly.

The three Release 2 interfaces are implemented and published as
`ATAP.Utilities.BoltOnFoundation.Interfaces` 0.1.0, which the AIProxy BoltOn
consumes. The remaining Foundation projects provide scaffolding for the broader
design; their publication and full Foundation review are pending.

## Release 2 interfaces

- `IBoltOnDescriptor` supplies product identity, version, and host compatibility
  information and registers services for the BoltOn.
- `IBoltOnLifecycle` starts and stops the selected BoltOn.
- `IBoltOnHostFileConnectionFactory` opens a connection to the provisioned
  host file owned by the selected BoltOn.

## What a BoltOn is

A BoltOn is a product that adds a capability to an Ace Outpost. Its publisher
and product codes identify it in manifests and paths. It has an owner and a
version. The Foundation design covers its host file, optional user files,
installation, updates, and reporting to Ace Commander.

A plugin is an interchangeable provider that a component selects by
configuration. BoltOns can use plugins for capabilities such as database
persistence. The SQLite shims are the first planned providers. See
`ATAP.Utilities.Plugin`.

## Projects

| Project (prefix `ATAP.Utilities.BoltOnFoundation`) | Folder | Purpose |
| --- | --- | --- |
| *(facade)* | `.` | Groups the main Foundation packages and leaves ORM adapters separate |
| `.StringConstants` | `StringConstants` | String constants |
| `.Enumerations` | `Enumerations` | Enumerations |
| `.Interfaces` | `Interfaces` | Contracts that define a BoltOn and how a host interacts with one |
| `.Model` | `Model` | Types that implement the contracts |
| `.DefaultConfiguration` | `DefaultConfiguration` | Default configuration values |
| `.Registry` | `Registry` | Foundation of the registry of publisher and product-code identifiers |
| `.Persistence` | `Persistence` | File layout, connections, transactions, and schema application |
| `.Orm.EFCore` | `Orm\EFCore` | EF Core adapter |
| `.Orm.EFCore.Sqlite` | `Orm\EFCore\Sqlite` | SQLite provider for the EF Core adapter |
| `.Orm.Dapper` | `Orm\Dapper` | Dapper adapter |
| `.Shim` | `Shim` | Facade for the persistence shims |
| `.Shim.Sqlite` | `Shim\Sqlite` | SQLite persistence shim |
| `.Installer` | `Installer` | Reads a BoltOn's schema files and creates its host files |
| `.Installer.Shim` | `Installer\Shim` | Facade for the installer's database-specific shims |
| `.Installer.Shim.Sqlite` | `Installer\Shim\Sqlite` | SQLite shim for the installer |
| `.Updater` | `Updater` | Applies a BoltOn's schema revisions to its host files |
| `.Updater.Shim` | `Updater\Shim` | Facade for the updater's database-specific shims |
| `.Updater.Shim.Sqlite` | `Updater\Shim\Sqlite` | SQLite shim for the updater |

Each project has its own package and `version.json`.

## Choosing an ORM

The design places EF Core and Dapper adapters above `.Persistence`. A BoltOn
references its chosen adapter explicitly. The facade keeps both adapters out of
its dependency graph.

## Tests

Twelve xUnit projects under `tests/` cover assembly wiring. Project names follow
`<Project>.UnitTests`, and assertions use FluentAssertions.

## Constraints

- ATAP.Utilities is a leaf library. Hosts depend on Foundation.
- The shared contracts use .NET abstractions, including
  `Microsoft.Extensions.DependencyInjection.Abstractions`.
- The database and ORM adapters remain scaffolding pending the broader review
  and their dependency pins.

## Documentation

In the source checkout, `INDEX.md` links to the Interfaces project, its contracts,
and the `Documentation/` index.
