using System;
using System.IO;
using System.Linq;
using System.Text.Json.Nodes;
using ATAP.Utilities.BoltOnFoundation.Composition;
using FluentAssertions;
using Xunit;
using static ATAP.Utilities.BoltOnFoundation.Composition.UnitTests.BoltOnManifestFixtures;

namespace ATAP.Utilities.BoltOnFoundation.Composition.UnitTests;

// C5 option A: the optional boltOn.uploadStreams member (Composition 0.1.2).
public sealed class BoltOnManifestUploadStreamsTests
{
  private static JsonObject WithStreams(params JsonNode?[] codes)
  {
    var section = Exporter();
    section["uploadStreams"] = new JsonArray(codes);
    return section;
  }

  private static string[] Codes(int count) =>
    Enumerable.Range(0, count).Select(static index => $"Stream{index:D2}").ToArray();

  [Fact]
  public void Read_WithoutUploadStreams_IsEmpty()
  {
    Read(Exporter()).UploadStreams.Should().NotBeNull().And.BeEmpty();
    Read(Importer()).UploadStreams.Should().BeEmpty();
  }

  [Fact]
  public void Read_OneStream_ReadsIt()
  {
    Read(WithStreams("AISupervisorExchange")).UploadStreams.Should().Equal("AISupervisorExchange");
  }

  [Fact]
  public void Read_AscendingStreams_ReadsThemInOrder()
  {
    // Ordinal order: upper case sorts before lower case and digits before letters.
    Read(WithStreams("A", "A1", "AB", "Ab", "B")).UploadStreams.Should().Equal("A", "A1", "AB", "Ab", "B");
  }

  [Fact]
  public void Read_MaximumStreams_AreAccepted()
  {
    var codes = Codes(BoltOnManifestSection.MaximumUploadStreams);

    Read(WithStreams(codes.Select(static code => (JsonNode?)code).ToArray())).UploadStreams.Should().Equal(codes);
  }

  [Fact]
  public void Read_LongestCode_IsAccepted()
  {
    var code = "A" + new string('z', 63);

    Read(WithStreams(code)).UploadStreams.Should().Equal(code);
  }

  [Fact]
  public void Read_UploadStreamsBesideUi_ReadsBoth()
  {
    var section = WithStreams("AISupervisorExchange");
    section["ui"] = Ui();

    var read = Read(section);

    read.Ui.Should().NotBeNull();
    read.UploadStreams.Should().Equal("AISupervisorExchange");
  }

  [Fact]
  public void Read_UploadStreams_LeaveEveryOtherMemberUnchanged()
  {
    var without = Read(Exporter());
    var with = Read(WithStreams("AISupervisorExchange"));

    with.Should().BeEquivalentTo(without, options => options.Excluding(static section => section.UploadStreams));
  }

  public static TheoryData<string, Func<JsonObject>, string> Invalid() => new()
  {
    { "empty list", () => WithStreams(), "omit it" },
    { "null", () => { var s = Exporter(); s["uploadStreams"] = null; return s; }, "omit it" },
    { "object", () => { var s = Exporter(); s["uploadStreams"] = new JsonObject(); return s; }, "omit it" },
    { "single text", () => { var s = Exporter(); s["uploadStreams"] = "AISupervisorExchange"; return s; }, "omit it" },
    { "too many", () => WithStreams(Codes(BoltOnManifestSection.MaximumUploadStreams + 1).Select(static c => (JsonNode?)c).ToArray()), "omit it" },
    { "duplicate", () => WithStreams("AISupervisorExchange", "AISupervisorExchange"), "more than once" },
    { "descending", () => WithStreams("B", "A"), "ascending" },
    { "lower case before upper case", () => WithStreams("Ab", "AB"), "ascending" },
    { "empty code", () => WithStreams(""), "stream code" },
    { "lower-case first letter", () => WithStreams("aiSupervisorExchange"), "stream code" },
    { "digit first", () => WithStreams("1Stream"), "stream code" },
    { "hyphen", () => WithStreams("AI-Supervisor"), "stream code" },
    { "dot", () => WithStreams("AI.Supervisor"), "stream code" },
    { "space", () => WithStreams("AI Supervisor"), "stream code" },
    { "trailing newline", () => WithStreams("AISupervisorExchange\n"), "stream code" },
    { "non-ASCII letter", () => WithStreams("AÉchange"), "stream code" },
    { "too long", () => WithStreams("A" + new string('z', 64)), "stream code" },
    { "null entry", () => WithStreams((JsonNode?)null), "stream code" },
    { "number entry", () => WithStreams(1), "stream code" },
    { "object entry", () => WithStreams(new JsonObject()), "stream code" },
    { "member name casing", () => { var s = Exporter(); s["UploadStreams"] = new JsonArray("AISupervisorExchange"); return s; }, "Unexpected" },
  };

  [Theory]
  [MemberData(nameof(Invalid))]
  public void Read_InvalidUploadStreams_IsRefused(string because, Func<JsonObject> section, string message)
  {
    var read = () => Read(section());

    read.Should().Throw<InvalidDataException>(because).Which.Message.Should().Contain(message, because);
  }

  [Fact]
  public void Read_DuplicateUploadStreamsMember_IsRefused()
  {
    var json = Exporter().ToJsonString();
    json = json[..^1] + ",\"uploadStreams\":[\"A\"],\"uploadStreams\":[\"B\"]}";
    using var document = System.Text.Json.JsonDocument.Parse(json);

    var read = () => BoltOnManifestReader.Read(document.RootElement);

    read.Should().Throw<InvalidDataException>().WithMessage("*duplicate*");
  }

  [Fact]
  public void Read_UploadStreamsInSectionSchemaOne_IsRefused()
  {
    var section = WithStreams("AISupervisorExchange");
    section["schemaVersion"] = 1;

    var read = () => Read(section);

    read.Should().Throw<InvalidDataException>().WithMessage("*schema version*");
  }

  // Code built against 0.1.1 binds to the eleven-parameter constructor; 0.1.2 must keep it.
  [Fact]
  public void Section_KeepsTheElevenParameterConstructor()
  {
    var constructors = typeof(BoltOnManifestSection).GetConstructors()
      .Where(static constructor => constructor.GetParameters().FirstOrDefault()?.ParameterType == typeof(string))
      .ToArray();

    constructors.Should().ContainSingle().Which.GetParameters().Select(static parameter => parameter.Name).Should().Equal(
      "ProductCode", "CatalogProductId", "EntryAssembly", "DescriptorType", "PrivateData", "Requires",
      "SharedAssemblies", "Exports", "Imports", "Consents", "Ui");
    typeof(BoltOnManifestSection).GetProperty(nameof(BoltOnManifestSection.UploadStreams))!.SetMethod!
      .ReturnParameter.GetRequiredCustomModifiers().Should().Contain(typeof(System.Runtime.CompilerServices.IsExternalInit));
  }
}
