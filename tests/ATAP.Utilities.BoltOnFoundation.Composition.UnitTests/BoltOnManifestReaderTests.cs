using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using System.Text.Json.Nodes;
using ATAP.Utilities.BoltOnFoundation.Composition;
using FluentAssertions;
using Xunit;
using static ATAP.Utilities.BoltOnFoundation.Composition.UnitTests.BoltOnManifestFixtures;

namespace ATAP.Utilities.BoltOnFoundation.Composition.UnitTests;

public sealed class BoltOnManifestReaderTests
{
  [Fact]
  public void Read_Exporter_ReadsEveryField()
  {
    var section = Read(Exporter());

    section.ProductCode.Should().Be(Communications);
    section.CatalogProductId.Should().Be(Guid.Parse("8e3c1f0a-5b6d-4c7e-9f80-112233445566"));
    section.EntryAssembly.Should().Be("app/AceOutpost.BoltOn.CoordinatorCommunications.dll");
    section.HostContractRange.ToString().Should().Be("[0.1.1,0.2.0)");
    var data = section.PrivateData.Should().ContainSingle().Subject;
    data.File.Should().Be($"{Communications}.Host.sqlite");
    data.DatabaseSchemaVersion.Should().Be(2);
    data.SchemaScripts.Should().Equal(
      new BoltOnSchemaScript("templates/0001-Schema.sql", ScriptSha256),
      new BoltOnSchemaScript("templates/0002-Seed.sql", ScriptSha256));
    data.ProvisioningBinding.Should().Be("CommunicationsProvisioning");
    section.PrivateDirectory.Should().Be($"data/boltons/{Communications}");
    section.SharedAssemblies.Should().ContainSingle().Which.Should().Be(
      new BoltOnSharedAssembly(Contract, BoltOnVersion.Parse("0.1.0"), BoltOnVersion.Parse("0.1.0"), $"app/{Contract}.dll"));
    section.Exports.Should().ContainSingle().Which.Should().Be(new BoltOnExportDeclaration(Contract, Service, "default"));
  }

  [Fact]
  public void Read_OmittedBinding_MeansNoProvisioningValues()
  {
    var section = Exporter();
    section["privateData"]!.AsArray()[0]!.AsObject().Remove("provisioningBinding");

    Read(section).PrivateData.Should().ContainSingle().Which.ProvisioningBinding.Should().BeNull();
  }

  [Fact]
  public void Read_Importer_ReadsTheImport()
  {
    var import = Read(Importer(required: false)).Imports.Should().ContainSingle().Subject;

    import.Should().Be(new BoltOnImportDeclaration(Communications, Contract, BoltOnVersion.Parse("0.1.0"), Service, "default", false));
  }

  public static TheoryData<string, Action<JsonObject>> Invalid() => new()
  {
    { "unknown field", s => s["extra"] = 1 },
    { "missing field", s => s.Remove("imports") },
    { "schema 2", s => s["schemaVersion"] = 2 },
    { "schema as text", s => s["schemaVersion"] = "1" },
    { "upper-case product", s => s["productCode"] = "ATAP-Consulting.X" },
    { "single-part product", s => s["productCode"] = "fixture" },
    { "empty catalog id", s => s["catalogProductId"] = Guid.Empty.ToString("D") },
    { "upper-case catalog id", s => s["catalogProductId"] = "8E3C1F0A-5B6D-4C7E-9F80-112233445566" },
    { "entry outside app", s => s["entryAssembly"] = "templates/Fixture.dll" },
    { "entry traversal", s => s["entryAssembly"] = "app/../Fixture.dll" },
    { "other host assembly", s => s["hostContract"]!["assembly"] = "Other" },
    { "bad host range", s => s["hostContract"]!["range"] = "0.1.1" },
    { "private traversal", s => s["privateData"] = new JsonArray(PrivateData("..\\x")) },
    { "duplicate private", s => s["privateData"] = new JsonArray(PrivateData("a"), PrivateData("A")) },
    { "private without schema fields", s => s["privateData"] = new JsonArray(new JsonObject { ["file"] = "a" }) },
    { "unknown private field", s => s["privateData"]![0]!["extra"] = 1 },
    { "schema version zero", s => s["privateData"]![0]!["databaseSchemaVersion"] = 0 },
    { "schema version as text", s => s["privateData"]![0]!["databaseSchemaVersion"] = "2" },
    { "schema version fractional", s => s["privateData"]![0]!["databaseSchemaVersion"] = 2.5 },
    { "no schema scripts", s => s["privateData"]![0]!["schemaScripts"] = new JsonArray() },
    { "script outside templates", s => s["privateData"]![0]!["schemaScripts"]![0]!["path"] = "app/0001-Schema.sql" },
    { "script traversal", s => s["privateData"]![0]!["schemaScripts"]![0]!["path"] = "templates/../app/x.sql" },
    { "script backslash", s => s["privateData"]![0]!["schemaScripts"]![0]!["path"] = "templates\\0001-Schema.sql" },
    { "script empty segment", s => s["privateData"]![0]!["schemaScripts"]![0]!["path"] = "templates//0001-Schema.sql" },
    { "script not sql", s => s["privateData"]![0]!["schemaScripts"]![0]!["path"] = "templates/0001-Schema.txt" },
    { "duplicate script", s => s["privateData"]![0]!["schemaScripts"]![1]!["path"] = "templates/0001-SCHEMA.sql" },
    { "lower-case script hash", s => s["privateData"]![0]!["schemaScripts"]![0]!["sha256"] = ScriptSha256.ToLowerInvariant() },
    { "short script hash", s => s["privateData"]![0]!["schemaScripts"]![0]!["sha256"] = ScriptSha256[..63] },
    { "unknown script field", s => s["privateData"]![0]!["schemaScripts"]![0]!["size"] = 1 },
    { "null binding", s => s["privateData"]![0]!["provisioningBinding"] = null },
    { "binding as number", s => s["privateData"]![0]!["provisioningBinding"] = 1 },
    { "empty binding", s => s["privateData"]![0]!["provisioningBinding"] = "" },
    { "binding with a dot", s => s["privateData"]![0]!["provisioningBinding"] = "temp.Binding" },
    { "binding starting with a digit", s => s["privateData"]![0]!["provisioningBinding"] = "1Binding" },
    { "requires itself", s => s["requires"] = new JsonArray(new JsonObject { ["productCode"] = Communications, ["range"] = "[0.1.0,0.2.0)" }) },
    { "compatibleFrom above version", s => s["sharedAssemblies"]![0]!["compatibleFrom"] = "0.1.1" },
    { "compatibleFrom on another line", s => { s["sharedAssemblies"]![0]!["version"] = "0.2.0"; } },
    { "shared path mismatch", s => s["sharedAssemblies"]![0]!["path"] = "app/Other.dll" },
    { "prerelease contract", s => s["sharedAssemblies"]![0]!["version"] = "0.1.0-rc.1" },
    { "export of unowned contract", s => s["exports"]![0]!["contractAssembly"] = "Other.Contracts" },
    { "duplicate export", s => s["exports"] = new JsonArray(
        new JsonObject { ["contractAssembly"] = Contract, ["type"] = Service, ["name"] = "default" },
        new JsonObject { ["contractAssembly"] = Contract, ["type"] = Service, ["name"] = "default" }) },
    { "upper-case service name", s => s["exports"]![0]!["name"] = "Default" },
    { "list as object", s => s["requires"] = new JsonObject() },
  };

  [Theory]
  [MemberData(nameof(Invalid))]
  public void Read_InvalidSection_IsRefused(string because, Action<JsonObject> mutate)
  {
    var section = Exporter();
    mutate(section);

    var read = () => Read(section);

    read.Should().Throw<InvalidDataException>(because);
  }

  [Fact]
  public void Read_ImportRequiredAsText_IsRefused()
  {
    var section = Importer();
    section["imports"]![0]!["required"] = "true";

    ((Action)(() => Read(section))).Should().Throw<InvalidDataException>();
  }
}