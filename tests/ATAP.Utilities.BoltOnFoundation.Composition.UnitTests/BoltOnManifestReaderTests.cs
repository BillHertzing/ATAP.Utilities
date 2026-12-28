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
    var data = section.PrivateData.Should().ContainSingle().Subject;
    data.File.Should().Be($"{Communications}.Host.sqlite");
    data.SchemaScripts.Should().Equal(
      new BoltOnSchemaScript("templates/0001-Schema.sql", ScriptSha256),
      new BoltOnSchemaScript("templates/0002-Seed.sql", ScriptSha256));
    data.ProvisioningBinding.Should().Be("CommunicationsProvisioning");
    section.PrivateDirectory.Should().Be($"data/boltons/{Communications}");
    section.SharedAssemblies.Should().ContainSingle().Which.Should().Be(
      new BoltOnSharedAssembly(Contract, BoltOnVersion.Parse("0.1.0"), BoltOnVersion.Parse("0.1.0"), $"app/{Contract}.dll"));
    section.Exports.Should().ContainSingle().Which.Should().Be(new BoltOnExportDeclaration(Contract, Service, "default"));
    section.Consents.Should().BeEmpty();
    section.Ui.Should().BeNull();
  }

  [Fact]
  public void Read_Ui_ReadsTheReference()
  {
    var section = Exporter();
    section["ui"] = Ui();

    Read(section).Ui.Should().Be(new BoltOnManifestUi("ui/ui.json", UiSha256, 1));
  }

  [Theory]
  [InlineData(2)]
  [InlineData(int.MaxValue)]
  public void Read_UiSchemaVersionAboveOne_IsAccepted(int uiSchemaVersion)
  {
    // Which UI schema versions are supported is the UI declaration package's decision, not Composition's.
    var section = Exporter();
    section["ui"] = Ui(uiSchemaVersion);

    Read(section).Ui!.UiSchemaVersion.Should().Be(uiSchemaVersion);
  }

  [Fact]
  public void Read_UiInSectionSchemaOne_IsRefused()
  {
    var section = Exporter();
    section["schemaVersion"] = 1;
    section["ui"] = Ui();

    ((Action)(() => Read(section))).Should().Throw<InvalidDataException>();
  }

  [Fact]
  public void Read_Consents_ReadsEveryEntryInOrder()
  {
    var section = Exporter();
    section["consents"] = new JsonArray(Consent("capture", "v2"), Consent("telemetry-upload", "2026.12-a"));

    Read(section).Consents.Should().Equal(
      new BoltOnManifestConsent("capture", "v2", TermsSha256, "consents/capture.v2.md"),
      new BoltOnManifestConsent("telemetry-upload", "2026.12-a", TermsSha256, "consents/telemetry-upload.2026.12-a.md"));
  }

  [Fact]
  public void Read_ConsentInANestedConsentsFolder_IsAccepted()
  {
    var section = Exporter();
    var consent = Consent("capture", "v1");
    consent["termsPackagePath"] = "consents/en/capture.v1.md";
    section["consents"] = new JsonArray(consent);

    Read(section).Consents.Should().ContainSingle().Which.TermsPackagePath.Should().Be("consents/en/capture.v1.md");
  }

  [Fact]
  public void Read_SixtyFourConsents_AreAccepted()
  {
    var section = Exporter();
    section["consents"] = new JsonArray(Enumerable.Range(0, 64).Select(static i => (JsonNode)Consent($"c{i}", "v1")).ToArray());

    Read(section).Consents.Should().HaveCount(64);
  }

  [Fact]
  public void Read_SectionSchemaOne_IsRefused()
  {
    // A section written for Composition 0.1.0: schema 1, hostContract and databaseSchemaVersion, no consents.
    var section = Exporter();
    section["schemaVersion"] = 1;
    section.Remove("consents");
    section["hostContract"] = new JsonObject
    {
      ["assembly"] = "ATAP.Utilities.BoltOnFoundation.Interfaces", ["range"] = "[0.1.1,0.2.0)",
    };
    section["privateData"]![0]!["databaseSchemaVersion"] = 1;

    ((Action)(() => Read(section))).Should().Throw<InvalidDataException>();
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
    { "schema 1", s => s["schemaVersion"] = 1 },
    { "schema 3", s => s["schemaVersion"] = 3 },
    { "schema as text", s => s["schemaVersion"] = "2" },
    { "upper-case product", s => s["productCode"] = "ATAP-Consulting.X" },
    { "single-part product", s => s["productCode"] = "fixture" },
    { "empty catalog id", s => s["catalogProductId"] = Guid.Empty.ToString("D") },
    { "upper-case catalog id", s => s["catalogProductId"] = "8E3C1F0A-5B6D-4C7E-9F80-112233445566" },
    { "entry outside app", s => s["entryAssembly"] = "templates/Fixture.dll" },
    { "entry traversal", s => s["entryAssembly"] = "app/../Fixture.dll" },
    { "host contract (removed in section 2)", s => s["hostContract"] = new JsonObject
        { ["assembly"] = "ATAP.Utilities.BoltOnFoundation.Interfaces", ["range"] = "[0.1.1,0.2.0)" } },
    { "private traversal", s => s["privateData"] = new JsonArray(PrivateData("..\\x")) },
    { "duplicate private", s => s["privateData"] = new JsonArray(PrivateData("a"), PrivateData("A")) },
    { "private without schema fields", s => s["privateData"] = new JsonArray(new JsonObject { ["file"] = "a" }) },
    { "unknown private field", s => s["privateData"]![0]!["extra"] = 1 },
    { "databaseSchemaVersion (removed in section 2)", s => s["privateData"]![0]!["databaseSchemaVersion"] = 1 },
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
    { "consents missing", s => s.Remove("consents") },
    { "consents null", s => s["consents"] = null },
    { "consents as object", s => s["consents"] = new JsonObject() },
    { "65 consents", s => s["consents"] = new JsonArray(Enumerable.Range(0, 65).Select(static i => (JsonNode)Consent($"c{i}", "v1")).ToArray()) },
    { "consent as string", s => s["consents"] = new JsonArray("capture") },
    { "consent unknown member", s => s["consents"] = new JsonArray(With(Consent("capture", "v1"), "accepted", true)) },
    { "consent missing version", s => s["consents"] = new JsonArray(Without(Consent("capture", "v1"), "version")) },
    { "consent missing id", s => s["consents"] = new JsonArray(Without(Consent("capture", "v1"), "consentId")) },
    { "consent missing hash", s => s["consents"] = new JsonArray(Without(Consent("capture", "v1"), "termsSha256")) },
    { "consent missing path", s => s["consents"] = new JsonArray(Without(Consent("capture", "v1"), "termsPackagePath")) },
    { "upper-case consent id", s => s["consents"] = new JsonArray(With(Consent("capture", "v1"), "consentId", "Capture")) },
    { "consent id with a dot", s => s["consents"] = new JsonArray(With(Consent("capture", "v1"), "consentId", "cap.ture")) },
    { "consent id too long", s => s["consents"] = new JsonArray(With(Consent("capture", "v1"), "consentId", new string('a', 65))) },
    { "empty consent id", s => s["consents"] = new JsonArray(With(Consent("capture", "v1"), "consentId", "")) },
    { "consent version with a space", s => s["consents"] = new JsonArray(With(Consent("capture", "v1"), "version", "v 1")) },
    { "consent version with a slash", s => s["consents"] = new JsonArray(With(Consent("capture", "v1"), "version", "v1/2")) },
    { "consent version too long", s => s["consents"] = new JsonArray(With(Consent("capture", "v1"), "version", new string('1', 33))) },
    { "consent version as number", s => s["consents"] = new JsonArray(With(Consent("capture", "v1"), "version", 1)) },
    { "lower-case terms hash", s => s["consents"] = new JsonArray(With(Consent("capture", "v1"), "termsSha256", TermsSha256.ToLowerInvariant())) },
    { "short terms hash", s => s["consents"] = new JsonArray(With(Consent("capture", "v1"), "termsSha256", TermsSha256[..63])) },
    { "terms outside consents", s => s["consents"] = new JsonArray(With(Consent("capture", "v1"), "termsPackagePath", "templates/capture.v1.md")) },
    { "terms at payload root", s => s["consents"] = new JsonArray(With(Consent("capture", "v1"), "termsPackagePath", "capture.v1.md")) },
    { "terms traversal", s => s["consents"] = new JsonArray(With(Consent("capture", "v1"), "termsPackagePath", "consents/../app/x.md")) },
    { "terms backslash", s => s["consents"] = new JsonArray(With(Consent("capture", "v1"), "termsPackagePath", "consents\\capture.v1.md")) },
    { "terms leading slash", s => s["consents"] = new JsonArray(With(Consent("capture", "v1"), "termsPackagePath", "/consents/capture.v1.md")) },
    { "terms empty segment", s => s["consents"] = new JsonArray(With(Consent("capture", "v1"), "termsPackagePath", "consents//capture.v1.md")) },
    { "terms drive colon", s => s["consents"] = new JsonArray(With(Consent("capture", "v1"), "termsPackagePath", "consents/c:capture.v1.md")) },
    { "terms not markdown", s => s["consents"] = new JsonArray(With(Consent("capture", "v1"), "termsPackagePath", "consents/capture.v1.txt")) },
    { "terms upper-case extension", s => s["consents"] = new JsonArray(With(Consent("capture", "v1"), "termsPackagePath", "consents/capture.v1.MD")) },
    { "terms folder only", s => s["consents"] = new JsonArray(With(Consent("capture", "v1"), "termsPackagePath", "consents/.md")) },
    { "duplicate consent id", s => s["consents"] = new JsonArray(Consent("capture", "v1"), Consent("capture", "v2")) },
    { "two consents, one terms file", s => s["consents"] = new JsonArray(Consent("capture", "v1"),
        With(Consent("upload", "v1"), "termsPackagePath", "consents/CAPTURE.v1.md")) },
    { "ui null", s => s["ui"] = null },
    { "ui as array", s => s["ui"] = new JsonArray(Ui()) },
    { "ui as path text", s => s["ui"] = "ui/ui.json" },
    { "ui empty object", s => s["ui"] = new JsonObject() },
    { "ui missing path", s => s["ui"] = Without(Ui(), "path") },
    { "ui missing hash", s => s["ui"] = Without(Ui(), "sha256") },
    { "ui missing version", s => s["ui"] = Without(Ui(), "uiSchemaVersion") },
    { "ui unknown member", s => s["ui"] = With(Ui(), "screens", new JsonArray()) },
    { "ui member name casing", s => s["ui"] = With(Without(Ui(), "path"), "Path", "ui/ui.json") },
    { "ui path upper-case folder", s => s["ui"] = With(Ui(), "path", "UI/ui.json") },
    { "ui path upper-case file", s => s["ui"] = With(Ui(), "path", "ui/UI.json") },
    { "ui path other file", s => s["ui"] = With(Ui(), "path", "ui/screens.json") },
    { "ui path nested", s => s["ui"] = With(Ui(), "path", "ui/en/ui.json") },
    { "ui path dot prefix", s => s["ui"] = With(Ui(), "path", "./ui/ui.json") },
    { "ui path backslash", s => s["ui"] = With(Ui(), "path", "ui\\ui.json") },
    { "ui path leading slash", s => s["ui"] = With(Ui(), "path", "/ui/ui.json") },
    { "ui path trailing space", s => s["ui"] = With(Ui(), "path", "ui/ui.json ") },
    { "ui path empty", s => s["ui"] = With(Ui(), "path", "") },
    { "ui lower-case hash", s => s["ui"] = With(Ui(), "sha256", UiSha256.ToLowerInvariant()) },
    { "ui short hash", s => s["ui"] = With(Ui(), "sha256", UiSha256[..63]) },
    { "ui hash null", s => s["ui"] = With(Ui(), "sha256", null) },
    { "ui version zero", s => s["ui"] = Ui(0) },
    { "ui version negative", s => s["ui"] = Ui(-1) },
    { "ui version fractional", s => s["ui"] = With(Ui(), "uiSchemaVersion", 1.5) },
    { "ui version as text", s => s["ui"] = With(Ui(), "uiSchemaVersion", "1") },
    { "ui version as boolean", s => s["ui"] = With(Ui(), "uiSchemaVersion", true) },
    { "ui version null", s => s["ui"] = With(Ui(), "uiSchemaVersion", null) },
    { "ui version above int", s => s["ui"] = With(Ui(), "uiSchemaVersion", 2147483648L) },
    { "ui version written 1.0", s => s["ui"] = With(Ui(), "uiSchemaVersion", JsonNode.Parse("1.0")) },
    { "ui version written 1e0", s => s["ui"] = With(Ui(), "uiSchemaVersion", JsonNode.Parse("1e0")) },  };

  [Theory]
  [MemberData(nameof(Invalid))]
  public void Read_InvalidSection_IsRefused(string because, Action<JsonObject> mutate)
  {
    var section = Exporter();
    mutate(section);

    var read = () => Read(section);

    read.Should().Throw<InvalidDataException>(because);
  }

  private static JsonObject With(JsonObject item, string name, JsonNode? value)
  {
    item[name] = value;
    return item;
  }

  private static JsonObject Without(JsonObject item, string name)
  {
    item.Remove(name);
    return item;
  }

  [Fact]
  public void Read_ImportRequiredAsText_IsRefused()
  {
    var section = Importer();
    section["imports"]![0]!["required"] = "true";

    ((Action)(() => Read(section))).Should().Throw<InvalidDataException>();
  }
}