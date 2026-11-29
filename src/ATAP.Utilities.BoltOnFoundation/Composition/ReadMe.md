# ATAP.Utilities.BoltOnFoundation.Composition

Plans the load order of a selected set of BoltOns from the `boltOn` section of their release manifests.

- `BoltOnManifestReader.Read` reads and strictly validates a `boltOn` section (release manifest schema 2, section
  schema 1). Every field is required; unknown and duplicate fields are refused.
- `BoltOnCompositionPlanner.Plan` takes only the BoltOns of the signed selection. It refuses the whole selection when a
  selected BoltOn requires one that is not selected, when a selected version is outside a required range, when the
  set has a cycle, when a required import has no export, when a contract version is incompatible, or when shared
  contract ownership conflicts. Otherwise it returns start levels: each BoltOn depends only on lower levels.

The Installer and the updater run the planner before they write a selection; the host runs it again before it
loads any BoltOn assembly.

## The `boltOn` section

```json
"boltOn": {
  "schemaVersion": 1,
  "productCode": "atap-consulting.coordinator-orchestrator",
  "catalogProductId": "00000000-0000-0000-0000-000000000000",
  "entryAssembly": "app/AceOutpost.BoltOn.Orchestrator.dll",
  "descriptorType": "AceOutpost.BoltOn.Orchestrator.OrchestratorBoltOnDescriptor",
  "hostContract": { "assembly": "ATAP.Utilities.BoltOnFoundation.Interfaces", "range": "[0.1.1,0.2.0)" },
  "privateData": [ {
    "file": "atap-consulting.coordinator-orchestrator.Host.sqlite",
    "databaseSchemaVersion": 1,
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
  ]
}
```

An exporter lists each contract it owns in `sharedAssemblies` as
`{ "name", "version", "compatibleFrom", "path": "app/<name>.dll" }` and each exported service in `exports` as
`{ "contractAssembly", "type", "name" }`. An import is compatible when the contract is on the owner's 0.1 line and
`compatibleFrom <= contractVersion <= version`.

Each `privateData` entry names one file under `data/boltons/<productCode>/` and says how the Installer provisions it:

- `databaseSchemaVersion` is the schema version the scripts bring the file to, a whole number of 1 or more.
- `schemaScripts` lists one or more scripts in the order they run.
  - Each `path` is `templates/<name>.sql`, with no traversal.
  - Each `sha256` is 64 upper-case hex digits and must match the release manifest's payload inventory.
- `provisioningBinding` names the temporary table the Installer fills before the scripts run. It holds HostId,
  StoreId, HostName and CreatedAtUtc. It is optional: omit it when no script reads provisioning values. `null` is
  refused. Communications uses `CommunicationsProvisioning`; the Orchestrator omits it.
- The release packer writes `databaseSchemaVersion` from each BoltOn's own source; it does not derive it.