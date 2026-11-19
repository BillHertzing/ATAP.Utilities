# ATAP.Utilities.BoltOnFoundation

The BoltOn Foundation is the set of packages every Ace BoltOn, and every host that
accepts BoltOns, builds on. The canonical spelling is **BoltOn**.

**Status: infrastructure only (0.1.0).** The projects, solution entries, filter
entries and test projects exist. No contract types exist yet. The contracts are
designed and reviewed before they are written here.

## What a BoltOn is

A BoltOn is a product that adds a capability to an Ace Outpost. It has a publisher
identifier and a product code (both GUIDs), an owner and a version. It owns its host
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
| *(facade)* | `.` | References every child. Holds no code |
| `.StringConstants` | `StringConstants` | String constants |
| `.Enumerations` | `Enumerations` | Enumerations |
| `.Interfaces` | `Interfaces` | Contracts that define a BoltOn and how a host interacts with one |
| `.Model` | `Model` | Types that implement the contracts |
| `.DefaultConfiguration` | `DefaultConfiguration` | Default configuration values |
| `.Registry` | `Registry` | Foundation of the registry of publisher and product-code identifiers |
| `.Orm` | `Orm` | Object-relational mapping layer; the only persistence surface a BoltOn sees |
| `.Shim` | `Shim` | Facade for the persistence shims |
| `.Shim.Sqlite` | `Shim\Sqlite` | SQLite persistence shim |
| `.Installer` | `Installer` | Reads a BoltOn's schema files and creates its host files |
| `.Installer.Shim` | `Installer\Shim` | Facade for the installer's database-specific shims |
| `.Installer.Shim.Sqlite` | `Installer\Shim\Sqlite` | SQLite shim for the installer |
| `.Updater` | `Updater` | Applies a BoltOn's schema revisions to its host files |
| `.Updater.Shim` | `Updater\Shim` | Facade for the updater's database-specific shims |
| `.Updater.Shim.Sqlite` | `Updater\Shim\Sqlite` | SQLite shim for the updater |

Each project is its own package and carries its own `version.json`, starting at `0.1.0`.

## Tests

Nine xUnit projects under `tests\`, named `<Project>.UnitTests`, one for each project
that will hold behaviour. Each currently holds one placeholder test that proves the
reference to its subject is wired. Assertions use FluentAssertions.

## Constraints

- ATAP.Utilities is a leaf library: nothing here may depend on Ace or AceCommander.
- Hosting and dependency-injection *abstractions* are allowed. ASP.NET Core types are not.
- The object-relational mapper is not yet chosen; no database package is referenced.
- Nothing is published. Publication waits on the review of the BuildMaster pipeline
  for C# libraries.

## Documentation

Design and implementation documentation goes in the `Documentation` folder as it is
written. See [INDEX.md](INDEX.md).
