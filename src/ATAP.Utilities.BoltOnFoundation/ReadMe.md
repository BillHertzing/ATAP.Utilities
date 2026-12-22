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

Refusals and throttling are returned as outcomes, never thrown.

## Tier settings (Interfaces 0.1.2)

`IBoltOnContext` gains three members:

- `TierServiceName`: the tier's Windows service name, for example
  `AceOutpostServiceExpWhertzing`, from the tier file the Ace Outpost Developer
  Installer writes (`AceOutpost.Tier.json`).
- `TierAccountName`: the bare SAM name of the tier's local service account, for
  example `SvcAOExpWhertzing`, from the same tier file. It is a name only; no
  password or secret name.
- `BoltOnSettings`: this BoltOn's settings for the running tier, from the
  BoltOn's own `TierSetting(TierKey, Name, Value)` table, for example `Port` for
  the AI Proxy. The rows are seed data in the BoltOn's own migrations.
  `TierKey` holds a tier level (`Experimental`, `Development`, `Integration`,
  `QA` or `Production`), and the host selects the rows for the running tier's
  level only.
  - A BoltOn whose store has no `TierSetting` table gets empty settings and
    starts.
  - A BoltOn whose table has no row for the level is not started, and the host
    logs the reason.

## Secrets (Interfaces 0.1.2)

A BoltOn reads secrets only through `IBoltOnContext.Secrets`, an
`IBoltOnSecrets`.

- The BoltOn declares the SecretNames it reads in
  `IBoltOnDescriptor.SecretNames`. A BoltOn that does not override it declares
  none.
- The host serves only declared names. An undeclared, missing or unavailable
  name throws `InvalidOperationException`, whose message names the SecretName and
  the reason, never a value.
- The host chooses the secret store from its own configuration, so the same
  BoltOn works with whichever store a host uses. A BoltOn whose declared names
  the host cannot serve is not started, and the host logs the reason.

## Consents (Interfaces 0.1.2)

A BoltOn that needs a person's consent before some behaviour runs declares it,
and asks the host whether it was accepted. The BoltOn never records consent
itself.

- The BoltOn declares each consent in `IBoltOnDescriptor.Consents`, as a
  `BoltOnConsentDeclaration(ConsentId, Version, TermsSha256, TermsPackagePath)`.
  `TermsPackagePath` names the terms text shipped in the package, and
  `TermsSha256` is that text's upper-case hex SHA-256. A BoltOn that does not
  override `Consents` declares none.
- The release manifest carries the same list. The host does not start a BoltOn
  whose descriptor and manifest disagree.
- The host keeps every accept and revoke in its own host file, per BoltOn,
  tier level and consent, as an append-only history; the latest entry is the
  current state. The Installer, a Core page and AceCommander write it; a BoltOn
  never gets a connection to it.
- `IBoltOnContext.Consents.IsAccepted(consentId)` is true only when the accepted
  version and terms hash equal this release's declaration. A release that
  changes a consent's version or terms therefore reads as not accepted until a
  person accepts the new terms.
- A person can give or withdraw a consent while the BoltOn runs. A BoltOn asks
  each time the answer matters and does not keep it. A host that reads its
  record only when the BoltOn starts reports a change after the next start.
- `IsAccepted` throws `ArgumentException` for an ID the descriptor does not
  declare, which catches a mistyped ID.

## Compatibility

No host-contract version number is used. A BoltOn's compatibility with the host
comes from the exact versions the release sidecars pin, which were released and
tested together, and the .NET loader still refuses a BoltOn built against an
incompatible Interfaces assembly.

- 0.1.2 removes `IBoltOnDescriptor.RequiredHostContractVersion`. A descriptor
  built against 0.1.1 still loads; its own property is no longer read.
- `IBoltOnDescriptor.SecretNames` has a default, so a descriptor built against
  0.1.1 declares no secrets.
- `IBoltOnDescriptor.Consents` has a default, so a descriptor built against
  0.1.1 declares no consents.
- The other 0.1.1 members are unchanged.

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
