using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using System.Text.Json;
using System.Text.Json.Nodes;
using ATAP.Utilities.BoltOnFoundation.Composition;

namespace ATAP.Utilities.BoltOnFoundation.Composition.UnitTests;

internal static class BoltOnManifestFixtures
{
  internal const string Communications = "atap-consulting.coordinator-communications";
  internal const string Orchestrator = "atap-consulting.coordinator-orchestrator";
  internal const string Contract = "AceOutpost.BoltOn.CoordinationLifecycle.Contracts";
  internal const string Service = "AceOutpost.BoltOn.CoordinationLifecycle.Contracts.ICoordinatorLifecycleTransportProvider";
  internal static readonly BoltOnVersion Host = BoltOnVersion.Parse("0.1.1");
  internal static readonly HashSet<string> Reserved = new(StringComparer.OrdinalIgnoreCase)
  {
    "ATAP.Utilities.BoltOnFoundation.Interfaces", "Microsoft.Extensions.DependencyInjection.Abstractions",
  };

  internal const string ScriptSha256 = "0123456789ABCDEF0123456789ABCDEF0123456789ABCDEF0123456789ABCDEF";

  // One complete privateData entry: two ordered schema scripts and the provisioning binding.
  internal static JsonObject PrivateData(string file) => new()
  {
    ["file"] = file,
    ["databaseSchemaVersion"] = 2,
    ["schemaScripts"] = new JsonArray(
      new JsonObject { ["path"] = "templates/0001-Schema.sql", ["sha256"] = ScriptSha256 },
      new JsonObject { ["path"] = "templates/0002-Seed.sql", ["sha256"] = ScriptSha256 }),
    ["provisioningBinding"] = "CommunicationsProvisioning",
  };

  internal static JsonObject Section(string code, string entry = "Fixture") => new()
  {
    ["schemaVersion"] = 1,
    ["productCode"] = code,
    ["catalogProductId"] = "8e3c1f0a-5b6d-4c7e-9f80-112233445566",
    ["entryAssembly"] = $"app/{entry}.dll",
    ["descriptorType"] = $"{entry}.Descriptor",
    ["hostContract"] = new JsonObject
    {
      ["assembly"] = "ATAP.Utilities.BoltOnFoundation.Interfaces", ["range"] = "[0.1.1,0.2.0)",
    },
    ["privateData"] = new JsonArray(PrivateData($"{code}.Host.sqlite")),
    ["requires"] = new JsonArray(),
    ["sharedAssemblies"] = new JsonArray(),
    ["exports"] = new JsonArray(),
    ["imports"] = new JsonArray(),
  };

  internal static JsonObject Exporter(string code = Communications, string version = "0.1.0", string compatibleFrom = "0.1.0")
  {
    var section = Section(code, "AceOutpost.BoltOn.CoordinatorCommunications");
    section["sharedAssemblies"] = new JsonArray(new JsonObject
    {
      ["name"] = Contract, ["version"] = version, ["compatibleFrom"] = compatibleFrom, ["path"] = $"app/{Contract}.dll",
    });
    section["exports"] = new JsonArray(new JsonObject { ["contractAssembly"] = Contract, ["type"] = Service, ["name"] = "default" });
    return section;
  }

  internal static JsonObject Importer(
    string code = Orchestrator, string requires = Communications, string range = "[0.1.0,0.2.0)",
    string contractVersion = "0.1.0", bool required = true)
  {
    var section = Section(code, "AceOutpost.BoltOn.Orchestrator");
    section["requires"] = new JsonArray(new JsonObject { ["productCode"] = requires, ["range"] = range });
    section["imports"] = new JsonArray(new JsonObject
    {
      ["productCode"] = requires, ["contractAssembly"] = Contract, ["contractVersion"] = contractVersion,
      ["type"] = Service, ["name"] = "default", ["required"] = required,
    });
    return section;
  }

  internal static BoltOnManifestSection Read(JsonObject section)
  {
    using var document = JsonDocument.Parse(section.ToJsonString());
    return BoltOnManifestReader.Read(document.RootElement);
  }

  internal static BoltOnPlanCandidate Candidate(JsonObject section, string? version = "0.1.0", params string[] payload)
  {
    var manifest = Read(section);
    return new BoltOnPlanCandidate(manifest.ProductCode, BoltOnVersion.Parse(version!), manifest, payload);
  }

  internal static BoltOnPlan Plan(params BoltOnPlanCandidate[] selected) =>
    BoltOnCompositionPlanner.Plan(selected, Host, Reserved);
}