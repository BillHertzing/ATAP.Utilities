# ATAP.Utilities.BoltOnFoundation.Composition

Plans the load order of a selected set of BoltOns from the `boltOn` section of their release manifests.

- `BoltOnManifestReader.Read` reads and strictly validates a `boltOn` section (section schema 2, carried by release
  manifest schema 3). Every field is required except the optional `ui` and `uploadStreams`; unknown and duplicate fields are refused.
- `BoltOnCompositionPlanner.Plan` takes only the BoltOns of the signed selection. It refuses the whole selection when a
  selected BoltOn requires one that is not selected, when a selected version is outside a required range, when the
  set has a cycle, when a required import has no export, when a contract version is incompatible, or when shared
  contract ownership conflicts. Otherwise it returns start levels: each BoltOn depends only on lower levels.

The Installer and the updater run the planner before they write a selection; the host runs it again before it
loads any BoltOn assembly.

## The `boltOn` section

```json
"boltOn": {
  "schemaVersion": 2,
  "productCode": "atap-consulting.coordinator-orchestrator",
  "catalogProductId": "00000000-0000-0000-0000-000000000000",
  "entryAssembly": "app/AceOutpost.BoltOn.Orchestrator.dll",
  "descriptorType": "AceOutpost.BoltOn.Orchestrator.OrchestratorBoltOnDescriptor",
  "privateData": [ {
    "file": "atap-consulting.coordinator-orchestrator.Host.sqlite",
    "schemaScripts": [
      { "path": "templates/0001-Tables.sql", "sha256": "<64 upper-case hex>" },
      { "path": "templates/0002-Seed.sql", "sha256": "<64 upper-case hex>" }
    ]
  } ],
  "requires": [ { "productCode": "atap-consulting.coordinator-communications", "range": "[0.1.0,0.2.0)" } ],
  "sharedAssemblies": [],
  "exports": [],
  "imports": [
    { "productCode": "atap-consulting.coordinator-communications",
      "contractAssembly": "AceOutpost.BoltOn.CoordinationLifecycle.Contracts", "contractVersion": "0.1.0",
      "type": "AceOutpost.BoltOn.CoordinationLifecycle.Contracts.ICoordinatorLifecycleTransportProvider",
      "name": "default", "required": true }
  ],
  "consents": []
}
```

An exporter lists each contract it owns in `sharedAssemblies` as
`{ "name", "version", "compatibleFrom", "path": "app/<name>.dll" }` and each exported service in `exports` as
`{ "contractAssembly", "type", "name" }`. An import is compatible when the contract is on the owner's 0.1 line and
`compatibleFrom <= contractVersion <= version`.

Each `privateData` entry names one file under `data/boltons/<productCode>/` and says how the Installer provisions it:

- `schemaScripts` lists one or more scripts in the order they run.
  - Each `path` is `templates/<name>.sql`, with no traversal.
  - Each `sha256` is 64 upper-case hex digits and must match the release manifest's payload inventory.
- `provisioningBinding` names the temporary table the Installer fills before the scripts run. It holds HostId,
  StoreId, HostName and CreatedAtUtc. It is optional: omit it when no script reads provisioning values. `null` is
  refused. Communications uses `CommunicationsProvisioning`; the Orchestrator omits it.
- There is no schema version: the store's `MigrationHistory` is the only record of which scripts have run.

`consents` lists the consents this release needs before the named behaviour may run. It is required; `[]` means none.
Each entry has exactly four members:

| Member | Rule |
| --- | --- |
| `consentId` | 1 to 64 characters of `a-z`, `0-9` and `-`; unique within the BoltOn |
| `version` | 1 to 32 characters of `A-Z`, `a-z`, `0-9`, `.` and `-`; compared for equality only, never ordered |
| `termsSha256` | 64 upper-case hex digits: the SHA-256 of the terms file |
| `termsPackagePath` | `consents/<name>.md`, with no traversal; the release build writes `consents/<consentId>.<version>.md` |

The reader checks form only. It does not see the payload inventory, so the host and the Installer check that the terms
file is in the payload with that hash, and the release build and the host check that the list equals the one the
BoltOn's descriptor declares (`IBoltOnDescriptor.Consents`, Interfaces 0.1.2). Consent acceptance itself is kept by the
host, not in the manifest.

`ui` is optional: omit it when the BoltOn has no screens. When present it is an object, never `null`, with exactly
three members:

| Member | Rule |
| --- | --- |
| `path` | exactly `ui/ui.json` (ordinal, case-sensitive) |
| `sha256` | 64 upper-case hex digits: the SHA-256 of the UI file |
| `uiSchemaVersion` | a JSON integer of at least 1 |

The reader checks only this reference. The host and the Installer check that the file is in the payload with that
hash, and that no payload file sits under `ui/` when `ui` is absent. The UI file's content, and which
`uiSchemaVersion` values are supported, belong to `ATAP.Utilities.BoltOnFoundation.UiDeclaration`, so Composition
accepts any version of at least 1.

`uploadStreams` is optional: omit it when the BoltOn uploads no stream to AceCommander. When present it is a JSON
array, never `null` or `[]`, of 1 to 16 stream codes:

- each code matches `[A-Z][A-Za-z0-9]{0,63}`, for example `AISupervisorExchange`;
- the list is strictly ascending in ordinal order, so it has no duplicates and a signed section has one byte form.

`BoltOnManifestSection.UploadStreams` is the list, or empty when the member is absent. The reader checks form only.
Which codes a host grants, and what it does with an unknown one, is the host's decision. The section schema stays 2:
the member is optional, so sections without it read as before. Readers before 0.1.2 refuse a section that has it.

## Release notes

### 0.1.3

- No code or contract change from 0.1.2. 0.1.3 is 0.1.2's source released through the signed C# package stage, so its
  assembly carries the ATAP Foundation Authenticode signature, as 0.1.1's does.
- 0.1.2 was published with an unsigned assembly and is withdrawn. Pin `[0.1.3]`, not `[0.1.2]`.

### 0.1.2

- Added: the optional `uploadStreams` list (C5 option A). `BoltOnManifestSection.UploadStreams` is an init-only
  property, empty when the member is absent, and `BoltOnManifestSection.MaximumUploadStreams` is 16. The constructor
  and `Deconstruct` are unchanged, so code built against 0.1.1 still binds.
- Unchanged: section schema 2, and every other member. Every section 0.1.1 accepts, 0.1.2 reads the same way.
- A section with `uploadStreams` is refused by 0.1.1, so a BoltOn that declares streams can be admitted and loaded
  only by an Installer and a host on 0.1.2 or later.

### 0.1.1 (breaking; patch number per the 0.1.x rule)

- The `boltOn` section is schema 2. Section schema 1 is refused.
- Removed: `hostContract` (and `BoltOnManifestSection.HostContractRange` and `HostContractAssembly`),
  `privateData[].databaseSchemaVersion` (and `BoltOnPrivateData.DatabaseSchemaVersion`), the planner's host contract
  check and `BoltOnPlanRefusalKind.HostContract` (value 3 is not reused). `BoltOnCompositionPlanner.Plan` no longer
  takes the host interfaces version.
- Added: the required `consents` list and `BoltOnManifestConsent`.
- Added: the optional `ui` reference and `BoltOnManifestUi` (`BoltOnManifestSection.Ui`, `null` when absent).
- Manifests written for 0.1.0 (Communications 0.1.0 and 0.1.1, Orchestrator 0.1.0) are refused by 0.1.1 and need
  section-2 releases before a host on 0.1.1 loads them.