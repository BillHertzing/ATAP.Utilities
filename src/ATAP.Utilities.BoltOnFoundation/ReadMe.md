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

## Operational-data upload (Interfaces 0.1.2)

`IBoltOnUploadOutbox` lets a BoltOn hand operational data to the host for
upload to Ace Commander. The host owns it and registers one in every BoltOn's
container, bound to that BoltOn's product.

- `EnqueueAsync` commits a `BoltOnUploadBatch` to the host's outbox and returns
  once it is durable. A batch has a stream code, payload schema version, root
  row ID, idempotency key, the canonical payload bytes and their SHA-256. It has
  no device, organization, host or session field.
- `GetStatusAsync` reports each batch's `BoltOnUploadState`. A BoltOn deletes
  its own rows only when a batch is `Acknowledged`.
- `ReleaseAsync` tells the host the BoltOn has recorded an `Acknowledged` or
  `RefusedFinal` outcome, so the host can delete the batch.

Refusals and throttling are returned as outcomes, never thrown. A BoltOn that
uses the upload declares host range `[0.1.2,0.2.0)`.

## Tier settings (Interfaces 0.1.2)

`IBoltOnContext` gains three members, filled by the host from the tier file the
Ace Outpost Installer writes (`AceOutpost.Tier.json`):

- `TierServiceName`: the tier's Windows service name, for example
  `AceOutpostServiceExpWhertzing`.
- `TierAccountName`: the bare SAM name of the tier's local service account, for
  example `SvcAOExpWhertzing`. It is a name only; no password or secret name.
- `BoltOnSettings`: only this BoltOn's entry from the tier row's
  `boltOnSettings`, for example `Port` for the AI Proxy. It is empty, not null,
  when the row has no entry for the product.

0.1.2 only adds members, and the 0.1.1 members are unchanged, so a BoltOn that
declares `[0.1.1,0.2.0)` still loads. A BoltOn that reads the new members
declares `[0.1.2,0.2.0)`. The host decides compatibility from that range;
`IBoltOnDescriptor.RequiredHostContractVersion` is not used for this and stays 1.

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
