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
    section.PrivateData.Should().ContainSingle().Which.File.Should().Be($"{Communications}.Host.sqlite");
    section.PrivateDirectory.Should().Be($"data/boltons/{Communications}");
    section.SharedAssemblies.Should().ContainSingle().Which.Should().Be(
      new BoltOnSharedAssembly(Contract, BoltOnVersion.Parse("0.1.0"), BoltOnVersion.Parse("0.1.0"), $"app/{Contract}.dll"));
    section.Exports.Should().ContainSingle().Which.Should().Be(new BoltOnExportDeclaration(Contract, Service, "default"));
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
    { "private traversal", s => s["privateData"] = new JsonArray(new JsonObject { ["file"] = "..\\x" }) },
    { "duplicate private", s => s["privateData"] = new JsonArray(new JsonObject { ["file"] = "a" }, new JsonObject { ["file"] = "A" }) },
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