using System;
using System.Linq;
using System.Text;
using FluentAssertions;
using Xunit;
using static ATAP.Utilities.BoltOnFoundation.UiDeclaration.UnitTests.UiDeclarationFixtures;

namespace ATAP.Utilities.BoltOnFoundation.UiDeclaration.UnitTests;

public class UiDeclarationValidatorTests
{
  private static void ShouldFail(UiValidationResult result, int check, UiValidationCode code, string? path = null)
  {
    result.IsValid.Should().BeFalse();
    result.Declaration.Should().BeNull();
    result.Errors.Should().Contain(e => e.Check == check && e.Code == code && (path == null || e.Path == path),
      "expected check {0} {1}{2}; got: {3}", check, code, path is null ? string.Empty : " at " + path,
      string.Join(" | ", result.Errors));
  }

  // ----- Valid file and model -----

  [Fact]
  public void TheDesignExampleIsValidAndFullyModelled()
  {
    var result = Validate(ValidJson);

    result.Errors.Should().BeEmpty();
    result.IsValid.Should().BeTrue();
    result.FirstFailedCheck.Should().BeNull();
    var d = result.Declaration!;
    d.UiSchemaVersion.Should().Be(1);
    d.ProductCode.Should().Be(ProductCode);
    d.Settings.Should().HaveCount(3);
    d.Settings[0].Should().BeEquivalentTo(new
    {
      Name = "CaptureEnabled",
      Type = UiSettingType.Bool,
      Applies = UiApplies.Restart,
      Default = (object)false,
    });
    d.Settings[0].Surfaces.Should().Equal(UiSurface.Local, UiSurface.Commander);
    d.Settings[0].Levels.Should().HaveCount(5);
    d.Settings[1].Default.Should().Be(50L);
    d.Settings[2].RenamedFrom.Should().Equal("OldLabel");
    d.Statuses.Single().Name.Should().Be("CaptureState");
    d.Actions.Single().Surfaces.Should().Equal(UiSurface.Local, UiSurface.Commander);
    d.Texts.Should().ContainKey("flushConfirm");

    var controls = d.Screens.Single().Sections.Single().Controls;
    controls.Select(c => c.Kind).Should().Equal(
      UiControlKind.Switch, UiControlKind.Status, UiControlKind.Action, UiControlKind.Number, UiControlKind.Text);
    controls[0].RequiresConsent.Should().Be("capture");
    controls[2].EnabledWhen.Should().Be(new UiEnabledWhen("CaptureState", "Active"));
    controls[2].Confirm.Should().Be(new UiConfirm("flushConfirm"));
    controls[3].Should().BeEquivalentTo(new { Min = 1L, Max = 500L, Step = 1L });
    controls[4].Should().BeEquivalentTo(new { MaxLength = 32, Pattern = "[a-z0-9-]+" });
  }

  [Fact]
  public void TheSupportedSetIsExactlyVersionOne()
  {
    UiDeclarationValidator.SupportedUiSchemaVersions.Should().BeEquivalentTo([1]);
    UiDeclarationValidator.IsSupported(1).Should().BeTrue();
    UiDeclarationValidator.IsSupported(2).Should().BeFalse();
    UiDeclarationValidator.IsSupported(0).Should().BeFalse();
  }

  [Fact]
  public void AMinimalFileWithOneStatusIsValid()
  {
    const string json = """
      { "uiSchemaVersion": 1, "productCode": "atap-foundation.ai-proxy",
        "statuses": [ { "name": "State" } ],
        "screens": [ { "id": "s", "title": "S", "sections": [ { "id": "a", "title": "A",
          "controls": [ { "id": "c", "kind": "status", "label": "State", "binding": { "status": "State" } } ] } ] } ] }
      """;
    Validate(json).IsValid.Should().BeTrue();
  }

  // ----- Context (caller errors, not ui.json failures) -----

  [Theory]
  [InlineData("")]
  [InlineData("ABC")]
  [InlineData("ZZ00000000000000000000000000000000000000000000000000000000000000")]
  public void AnUnusableExpectedHashIsACallerError(string expected)
  {
    var act = () => UiDeclarationValidator.Validate(Encoding.UTF8.GetBytes(ValidJson),
      new UiValidationContext(ProductCode, expected, Consents));
    act.Should().Throw<ArgumentException>();
  }

  [Fact]
  public void NullArgumentsThrow()
  {
    var context = new UiValidationContext(ProductCode, new string('0', 64), Consents);
    ((Action)(() => UiDeclarationValidator.Validate((byte[])null!, context))).Should().Throw<ArgumentNullException>();
    ((Action)(() => UiDeclarationValidator.Validate(Array.Empty<byte>(), null!))).Should().Throw<ArgumentNullException>();
  }

  // ----- Check 1 -----

  [Fact]
  public void Check1AWrongHashStopsBeforeParsing()
  {
    var bytes = Encoding.UTF8.GetBytes("this is not json");
    var result = UiDeclarationValidator.Validate(bytes, new UiValidationContext(ProductCode, new string('A', 64), Consents));

    result.Errors.Should().ContainSingle().Which.Should().Be(
      new UiValidationError(1, UiValidationCode.HashMismatch, string.Empty, "The file's SHA-256 does not match the manifest's ui.sha256."));
    result.FirstFailedCheck.Should().Be(1);
  }

  [Fact]
  public void Check1HashCaseDoesNotMatter()
  {
    var bytes = Encoding.UTF8.GetBytes(ValidJson);
    var result = UiDeclarationValidator.Validate(bytes, new UiValidationContext(ProductCode, Sha256(bytes).ToLowerInvariant(), Consents));
    result.IsValid.Should().BeTrue();
  }

  // ----- Check 2 -----

  [Fact]
  public void Check2AFileOver64KiBIsRefused()
  {
    var padded = ValidJson.Replace("\"texts\": {", "\"texts\": { \"pad\": \"" + new string('x', 4000) + "\",", StringComparison.Ordinal);
    var big = Encoding.UTF8.GetBytes(padded + new string(' ', UiDeclarationValidator.MaximumFileBytes));
    ShouldFail(Validate(big), 2, UiValidationCode.FileTooLarge);
  }

  [Fact]
  public void Check2ExactlyTheLimitIsAccepted()
  {
    var bytes = Encoding.UTF8.GetBytes(ValidJson);
    var padded = new byte[UiDeclarationValidator.MaximumFileBytes];
    Array.Fill(padded, (byte)' ');
    bytes.CopyTo(padded, 0);
    Validate(padded).IsValid.Should().BeTrue();
  }

  [Fact]
  public void Check2AByteOrderMarkIsRefused()
  {
    var bytes = Encoding.UTF8.GetPreamble().Concat(Encoding.UTF8.GetBytes(ValidJson)).ToArray();
    ShouldFail(Validate(bytes), 2, UiValidationCode.ByteOrderMark);
  }

  [Theory]
  [InlineData("\"uiSchemaVersion\": 1,", "\"uiSchemaVersion\": 1, // comment\n")]
  [InlineData("\"uiSchemaVersion\": 1,", "/* c */ \"uiSchemaVersion\": 1,")]
  [InlineData("\"texts\": { \"flushConfirm\": \"Upload every pending row now?\" }", "\"texts\": { \"flushConfirm\": \"Upload every pending row now?\", }")]
  [InlineData("\"screens\": [", "\"screens\": [ ,")]
  [InlineData("\"uiSchemaVersion\": 1,", "'uiSchemaVersion': 1,")]
  public void Check2NonStrictJsonIsRefused(string from, string to) =>
    ShouldFail(Validate(Variant(from, to)), 2, UiValidationCode.MalformedJson);

  [Fact]
  public void Check2InvalidUtf8IsRefused()
  {
    var bytes = Encoding.UTF8.GetBytes(Variant("\"title\": \"Capture\",", "\"title\": \"Capture__\","));
    var index = Encoding.UTF8.GetString(bytes).IndexOf("__", StringComparison.Ordinal);
    bytes[index] = 0xC3;
    bytes[index + 1] = 0x28;
    ShouldFail(Validate(bytes), 2, UiValidationCode.MalformedJson);
  }

  [Fact]
  public void Check2DepthOver16IsRefused()
  {
    var deep = string.Concat(Enumerable.Repeat("[", 20)) + string.Concat(Enumerable.Repeat("]", 20));
    ShouldFail(Validate(Variant("\"uiSchemaVersion\": 1,", "\"uiSchemaVersion\": 1, \"x\": " + deep + ",")), 2, UiValidationCode.MalformedJson);
  }

  [Fact]
  public void Check2ADuplicateKeyIsRefusedEvenWhenNested()
  {
    var result = Validate(Variant("\"label\": \"Capture AI traffic\"", "\"label\": \"Capture AI traffic\", \"label\": \"Again\""));
    ShouldFail(result, 2, UiValidationCode.DuplicateKey, "/screens/0/sections/0/controls/0/label");
    result.Errors.Should().OnlyContain(e => e.Check == 2, "nothing past check 2 is reported once the JSON is not strict");
  }

  [Fact]
  public void Check2ADuplicateUiSchemaVersionIsRefused() =>
    ShouldFail(Validate(Variant("\"uiSchemaVersion\": 1,", "\"uiSchemaVersion\": 1, \"uiSchemaVersion\": 2,")), 2, UiValidationCode.DuplicateKey);

  [Fact]
  public void Check2MalformedJsonMessageCarriesNoExceptionText()
  {
    var result = Validate("{ \"a\": ");
    result.Errors.Single().Message.Should().StartWith("The file is not strict JSON (line ");
  }

  // ----- Check 3: schema version -----

  [Theory]
  [InlineData("\"uiSchemaVersion\": 2,")]
  [InlineData("\"uiSchemaVersion\": 0,")]
  [InlineData("\"uiSchemaVersion\": \"1\",")]
  [InlineData("\"uiSchemaVersion\": 1.0,")]
  [InlineData("\"uiSchemaVersion\": 1e0,")]
  [InlineData("\"uiSchemaVersion\": null,")]
  [InlineData("")]
  public void Check3AnUnsupportedOrMalformedVersionStopsValidation(string replacement)
  {
    var result = Validate(Variant("\"uiSchemaVersion\": 1,", replacement));
    result.Errors.Should().ContainSingle().Which.Code.Should().Be(UiValidationCode.UnsupportedUiSchemaVersion);
    result.Errors[0].Check.Should().Be(3);
  }

  [Fact]
  public void Check3TheRootMustBeAnObject() => ShouldFail(Validate("[]"), 3, UiValidationCode.WrongType, string.Empty);

  // ----- Check 3: schema -----

  [Theory]
  [InlineData("\"uiSchemaVersion\": 1,", "\"uiSchemaVersion\": 1, \"extra\": true,", UiValidationCode.UnknownMember, "/extra")]
  [InlineData("\"productCode\": \"atap-foundation.ai-proxy\",", "", UiValidationCode.MissingMember, "/productCode")]
  [InlineData("\"productCode\": \"atap-foundation.ai-proxy\",", "\"productCode\": \"AIProxy\",", UiValidationCode.InvalidValue, "/productCode")]
  [InlineData("\"secret\": false", "\"maxLength\": 10", UiValidationCode.DuplicateKey, null)]
  [InlineData("\"requiresConsent\": \"capture\"", "\"requiresConsent\": \"capture\", \"maxLength\": 5", UiValidationCode.UnknownMember, "/screens/0/sections/0/controls/0/maxLength")]
  [InlineData("\"secret\": false", "\"secret\": true", UiValidationCode.InvalidValue, "/screens/0/sections/0/controls/4/secret")]
  [InlineData("\"secret\": false", "\"secret\": \"no\"", UiValidationCode.WrongType, "/screens/0/sections/0/controls/4/secret")]
  [InlineData("\"min\": 1, \"max\": 500", "\"min\": 500, \"max\": 1", UiValidationCode.InvalidValue, "/screens/0/sections/0/controls/3/max")]
  [InlineData("\"min\": 1, \"max\": 500", "\"max\": 500", UiValidationCode.MissingMember, "/screens/0/sections/0/controls/3/min")]
  [InlineData("\"min\": 1, \"max\": 500", "\"min\": 1.5, \"max\": 500", UiValidationCode.InvalidValue, "/screens/0/sections/0/controls/3/min")]
  [InlineData("\"step\": 1 }", "\"step\": 0 }", UiValidationCode.InvalidValue, "/screens/0/sections/0/controls/3/step")]
  [InlineData("\"maxLength\": 32", "\"maxLength\": 4097", UiValidationCode.InvalidValue, "/screens/0/sections/0/controls/4/maxLength")]
  [InlineData("\"maxLength\": 32", "\"maxLength\": 0", UiValidationCode.InvalidValue, "/screens/0/sections/0/controls/4/maxLength")]
  [InlineData("\"pattern\": \"[a-z0-9-]+\"", "\"pattern\": \"(a)\\\\1\"", UiValidationCode.InvalidValue, "/screens/0/sections/0/controls/4/pattern")]
  [InlineData("\"pattern\": \"[a-z0-9-]+\"", "\"pattern\": \"(?=a)a\"", UiValidationCode.InvalidValue, "/screens/0/sections/0/controls/4/pattern")]
  [InlineData("\"pattern\": \"[a-z0-9-]+\"", "\"pattern\": \"[a-\"", UiValidationCode.InvalidValue, "/screens/0/sections/0/controls/4/pattern")]
  [InlineData("\"id\": \"batchSize\"", "\"id\": \"BatchSize\"", UiValidationCode.InvalidValue, "/screens/0/sections/0/controls/3/id")]
  [InlineData("\"id\": \"label\"", "\"id\": \"batchSize\"", UiValidationCode.DuplicateName, "/screens/0/sections/0/controls")]
  [InlineData("\"name\": \"Label\"", "\"name\": \"captureenabled\"", UiValidationCode.DuplicateName, "/settings")]
  [InlineData("\"renamedFrom\": [\"OldLabel\"]", "\"renamedFrom\": [\"UploadBatchSize\"]", UiValidationCode.DuplicateName, "/settings/2/renamedFrom")]
  [InlineData("\"renamedFrom\": [\"OldLabel\"]", "\"renamedFrom\": []", UiValidationCode.CountOutOfRange, "/settings/2/renamedFrom")]
  [InlineData("\"surfaces\": [\"local\"], \"applies\": \"live\", \"default\": 50", "\"surfaces\": [\"web\"], \"applies\": \"live\", \"default\": 50", UiValidationCode.InvalidValue, "/settings/1/surfaces/0")]
  [InlineData("\"surfaces\": [\"local\"], \"applies\": \"live\", \"default\": 50", "\"surfaces\": [], \"applies\": \"live\", \"default\": 50", UiValidationCode.CountOutOfRange, "/settings/1/surfaces")]
  [InlineData("\"surfaces\": [\"local\"], \"applies\": \"live\", \"default\": 50", "\"surfaces\": [\"local\", \"local\"], \"applies\": \"live\", \"default\": 50", UiValidationCode.DuplicateName, "/settings/1/surfaces")]
  [InlineData("\"surfaces\": [\"local\"], \"applies\": \"live\", \"default\": 50", "\"applies\": \"live\", \"default\": 50", UiValidationCode.MissingMember, "/settings/1/surfaces")]
  [InlineData("\"surfaces\": [\"local\"], \"applies\": \"live\", \"default\": 50", "\"surfaces\": [\"local\"], \"applies\": \"soon\", \"default\": 50", UiValidationCode.InvalidValue, "/settings/1/applies")]
  [InlineData("\"surfaces\": [\"local\"], \"applies\": \"live\", \"default\": 50", "\"surfaces\": [\"local\"], \"applies\": \"live\", \"default\": \"50\"", UiValidationCode.WrongType, "/settings/1/default")]
  [InlineData("\"default\": \"dev-1\"", "\"default\": 7", UiValidationCode.WrongType, "/settings/2/default")]
  [InlineData("\"levels\": [\"Experimental\", \"Development\"],", "\"levels\": [],", UiValidationCode.CountOutOfRange, "/settings/1/levels")]
  [InlineData("\"levels\": [\"Experimental\", \"Development\"],", "\"levels\": [\"Development\", \"Development\"],", UiValidationCode.DuplicateName, "/settings/1/levels")]
  [InlineData("\"binding\": { \"setting\": \"CaptureEnabled\" }", "\"binding\": { \"status\": \"CaptureState\" }", UiValidationCode.UnknownMember, "/screens/0/sections/0/controls/0/binding/status")]
  [InlineData("\"binding\": { \"setting\": \"CaptureEnabled\" }", "\"binding\": { \"setting\": \"CaptureEnabled\", \"action\": \"FlushUploads\" }", UiValidationCode.UnknownMember, "/screens/0/sections/0/controls/0/binding/action")]
  [InlineData("\"label\": \"Capture AI traffic\"", "\"label\": \"   \"", UiValidationCode.InvalidValue, "/screens/0/sections/0/controls/0/label")]
  [InlineData("\"title\": \"Capture\",", "\"title\": 5,", UiValidationCode.WrongType, "/screens/0/sections/0/title")]
  [InlineData("\"textKey\": \"flushConfirm\"", "\"textKey\": \"Flush\"", UiValidationCode.InvalidValue, "/screens/0/sections/0/controls/2/confirm/textKey")]
  [InlineData("{ \"status\": \"CaptureState\", \"equals\": \"Active\" }", "{ \"status\": \"CaptureState\" }", UiValidationCode.MissingMember, "/screens/0/sections/0/controls/2/enabledWhen/equals")]
  [InlineData("\"texts\": { \"flushConfirm\": \"Upload every pending row now?\" }", "\"texts\": { \"Flush-Confirm\": \"x\", \"flushConfirm\": \"y\" }", UiValidationCode.InvalidValue, "/texts/Flush-Confirm")]
  [InlineData("\"texts\": { \"flushConfirm\": \"Upload every pending row now?\" }", "\"texts\": []", UiValidationCode.WrongType, "/texts")]
  [InlineData("\"requiresConsent\": \"capture\"", "\"requiresConsent\": \"Capture\"", UiValidationCode.InvalidValue, "/screens/0/sections/0/controls/0/requiresConsent")]
  public void Check3SchemaViolationsAreReported(string from, string to, UiValidationCode code, string? path)
  {
    var result = Validate(Variant(from, to));
    var check = code == UiValidationCode.DuplicateKey ? 2 : 3;
    ShouldFail(result, check, code, path);
  }

  [Fact]
  public void Check3AnUnknownControlKindIsRefused() =>
    ShouldFail(Validate(Variant("\"kind\": \"status\"", "\"kind\": \"chart\"")), 3, UiValidationCode.InvalidValue,
      "/screens/0/sections/0/controls/1/kind");

  [Fact]
  public void Check3ScreensMustNotBeEmpty() =>
    ShouldFail(Validate("""{ "uiSchemaVersion": 1, "productCode": "atap-foundation.ai-proxy", "screens": [] }"""),
      3, UiValidationCode.CountOutOfRange, "/screens");

  [Fact]
  public void Check3AtMostEightScreens()
  {
    var screen = """{ "id": "s", "title": "S", "sections": [ { "id": "a", "title": "A", "controls": [ { "id": "c", "kind": "status", "label": "L", "binding": { "status": "State" } } ] } ] }""";
    var screens = string.Join(",", Enumerable.Range(0, 9).Select(i => screen.Replace("\"id\": \"s\"", $"\"id\": \"s{i}\"", StringComparison.Ordinal)));
    var json = $$"""{ "uiSchemaVersion": 1, "productCode": "atap-foundation.ai-proxy", "statuses": [ { "name": "State" } ], "screens": [ {{screens}} ] }""";
    ShouldFail(Validate(json), 3, UiValidationCode.CountOutOfRange, "/screens");
  }

  [Fact]
  public void Check3ALabelOver128CharactersIsRefused() =>
    ShouldFail(Validate(Variant("\"label\": \"Capture AI traffic\"", "\"label\": \"" + new string('a', 129) + "\"")),
      3, UiValidationCode.InvalidValue, "/screens/0/sections/0/controls/0/label");

  [Fact]
  public void Check3ALabelOfExactly128CharactersIsAccepted() =>
    Validate(Variant("\"label\": \"Capture AI traffic\"", "\"label\": \"" + new string('a', 128) + "\"")).IsValid.Should().BeTrue();

  // ----- Check 4 -----

  [Theory]
  [InlineData("\"binding\": { \"setting\": \"CaptureEnabled\" }", "\"binding\": { \"setting\": \"Missing\" }", UiValidationCode.UnresolvedBinding, "/screens/0/sections/0/controls/0/binding/setting")]
  [InlineData("\"binding\": { \"setting\": \"CaptureEnabled\" }", "\"binding\": { \"setting\": \"captureEnabled\" }", UiValidationCode.UnresolvedBinding, "/screens/0/sections/0/controls/0/binding/setting")]
  [InlineData("\"binding\": { \"setting\": \"CaptureEnabled\" }", "\"binding\": { \"setting\": \"UploadBatchSize\" }", UiValidationCode.BindingTypeMismatch, "/screens/0/sections/0/controls/0/binding/setting")]
  [InlineData("\"binding\": { \"setting\": \"Label\" }", "\"binding\": { \"setting\": \"CaptureEnabled\" }", UiValidationCode.BindingTypeMismatch, "/screens/0/sections/0/controls/4/binding/setting")]
  [InlineData("\"binding\": { \"action\": \"FlushUploads\" }", "\"binding\": { \"action\": \"Reboot\" }", UiValidationCode.UnresolvedBinding, "/screens/0/sections/0/controls/2/binding/action")]
  [InlineData("{ \"status\": \"CaptureState\", \"equals\": \"Active\" }", "{ \"status\": \"Other\", \"equals\": \"Active\" }", UiValidationCode.UnresolvedBinding, "/screens/0/sections/0/controls/2/enabledWhen/status")]
  [InlineData("\"textKey\": \"flushConfirm\"", "\"textKey\": \"missingText\"", UiValidationCode.UnresolvedTextKey, "/screens/0/sections/0/controls/2/confirm/textKey")]
  [InlineData("\"min\": 1, \"max\": 500", "\"min\": 1, \"max\": 10", UiValidationCode.BindingTypeMismatch, "/screens/0/sections/0/controls/3")]
  [InlineData("\"default\": \"dev-1\"", "\"default\": \"DEV_1\"", UiValidationCode.BindingTypeMismatch, "/screens/0/sections/0/controls/4")]
  [InlineData("\"maxLength\": 32", "\"maxLength\": 3", UiValidationCode.BindingTypeMismatch, "/screens/0/sections/0/controls/4")]
  public void Check4UnresolvedOrMismatchedBindingsAreReported(string from, string to, UiValidationCode code, string path) =>
    ShouldFail(Validate(Variant(from, to)), 4, code, path);

  [Fact]
  public void Check4ASettingBoundTwiceIsRefused() =>
    ShouldFail(Validate(Variant("\"binding\": { \"setting\": \"Label\" }", "\"binding\": { \"setting\": \"Label\" } }, { \"id\": \"label2\", \"kind\": \"text\", \"label\": \"Again\", \"binding\": { \"setting\": \"Label\" }")),
      4, UiValidationCode.DuplicateBinding, "/screens/0/sections/0/controls/5/binding/setting");

  [Fact]
  public void Check4APatternMustMatchTheWholeDefault() =>
    ShouldFail(Validate(Variant("\"pattern\": \"[a-z0-9-]+\"", "\"pattern\": \"[a-z]+\"")), 4, UiValidationCode.BindingTypeMismatch,
      "/screens/0/sections/0/controls/4");

  // ----- Check 5 -----

  [Theory]
  [InlineData("Capture <b>AI</b> traffic")]
  [InlineData("Capture > AI")]
  [InlineData("see https://example.test")]
  [InlineData("line\\nbreak")]
  [InlineData("tab\\there")]
  [InlineData("delete \\u007F char")]
  [InlineData("c1 \\u0085 char")]
  public void Check5ForbiddenTextInAnyStringIsRefused(string label) =>
    ShouldFail(Validate(Variant("\"label\": \"Capture AI traffic\"", $"\"label\": \"{label}\"")), 5, UiValidationCode.ForbiddenText,
      "/screens/0/sections/0/controls/0/label");

  [Theory]
  [InlineData("\"label\": \"bad \\uD800 surrogate\"")]
  [InlineData("\"label\": \"bad \\uDC00 surrogate\"")]
  [InlineData("\"label\": \"ok\", \"\\uD800x\": 1")]
  public void Check2UnpairedSurrogateEscapesAreRefusedWithoutThrowing(string replacement)
  {
    var result = Validate(Variant("\"label\": \"Capture AI traffic\"", replacement));
    ShouldFail(result, 2, UiValidationCode.MalformedJson);
    result.Errors.Should().OnlyContain(e => e.Check == 2);
  }

  [Fact]
  public void Check2InvalidUtf8InAMemberNameIsRefusedWithoutThrowing()
  {
    var bytes = Encoding.UTF8.GetBytes(Variant("\"title\": \"Capture\",", "\"t__\": \"Capture\","));
    var index = Encoding.UTF8.GetString(bytes).IndexOf("__", StringComparison.Ordinal);
    bytes[index] = 0xC3;
    bytes[index + 1] = 0x28;
    ShouldFail(Validate(bytes), 2, UiValidationCode.MalformedJson);
  }

  [Fact]
  public void Check5ARealSurrogatePairIsAllowed() =>
    Validate(Variant("\"label\": \"Capture AI traffic\"", "\"label\": \"ok \\uD83D\\uDE42\"")).IsValid.Should().BeTrue();

  // Built in code: xUnit attribute data cannot carry an unpaired surrogate intact.
  [Theory]
  [InlineData("a", 0xD800, "b")]
  [InlineData("a", 0xDC00, "b")]
  [InlineData("end", 0xD800, "")]
  public void ForbiddenTextReasonRefusesUnpairedSurrogates(string before, int surrogate, string after) =>
    UiDeclarationValidator.ForbiddenTextReason(before + (char)surrogate + after).Should().Be("The text contains invalid Unicode.");

  [Fact]
  public void Check5AppliesToTextsDescriptionsAndPatterns()
  {
    var result = Validate(Variant("\"texts\": { \"flushConfirm\": \"Upload every pending row now?\" }",
      "\"texts\": { \"flushConfirm\": \"Open ftp://host\" }"));
    ShouldFail(result, 5, UiValidationCode.ForbiddenText, "/texts/flushConfirm");
  }

  [Fact]
  public void Check5AllowsOrdinaryPunctuationAndNonAsciiText() =>
    Validate(Variant("\"label\": \"Capture AI traffic\"", "\"label\": \"Capture: on/off — café 日本 🙂 (50%) & more\"")).IsValid.Should().BeTrue();

  [Theory]
  [InlineData("plain", null)]
  [InlineData("a<b", "The text contains '<' or '>'.")]
  [InlineData("http://x", "The text contains a URL scheme ('://').")]
  [InlineData("a:/b", null)]
  public void ForbiddenTextReasonIsExact(string text, string? reason) =>
    UiDeclarationValidator.ForbiddenTextReason(text).Should().Be(reason);

  // ----- Check 6, 7, 8 -----

  [Fact]
  public void Check6AProductCodeMismatchIsRefused() =>
    ShouldFail(Validate(ValidJson, productCode: "atap-foundation.other"), 6, UiValidationCode.ProductCodeMismatch, "/productCode");

  [Fact]
  public void Check7AnUnknownLevelIsRefused() =>
    ShouldFail(Validate(Variant("\"levels\": [\"Experimental\", \"Development\"],", "\"levels\": [\"Experimental\", \"Staging\"],")),
      7, UiValidationCode.UnknownLevel, "/settings/1/levels/1");

  [Fact]
  public void Check7LevelNamesAreCaseSensitive() =>
    ShouldFail(Validate(Variant("\"levels\": [\"Experimental\", \"Development\"],", "\"levels\": [\"experimental\"],")),
      7, UiValidationCode.UnknownLevel, "/settings/1/levels/0");

  [Fact]
  public void Check8AnUndeclaredConsentIsRefused() =>
    ShouldFail(Validate(ValidJson, consents: ["telemetry"]), 8, UiValidationCode.UndeclaredConsent,
      "/screens/0/sections/0/controls/0/requiresConsent");

  [Fact]
  public void Check8AppliesToActionsToo() =>
    ShouldFail(Validate(Variant("\"binding\": { \"action\": \"FlushUploads\" }", "\"binding\": { \"action\": \"FlushUploads\" }, \"requiresConsent\": \"upload\"")),
      8, UiValidationCode.UndeclaredConsent, "/screens/0/sections/0/controls/2/requiresConsent");

  // ----- Reporting -----

  [Fact]
  public void ErrorsAreOrderedByCheckAndAllAreReported()
  {
    var json = Variant("\"levels\": [\"Experimental\", \"Development\"],", "\"levels\": [\"Staging\"],")
      .Replace("\"Capture AI traffic\"", "\"<b>\"", StringComparison.Ordinal)
      .Replace("\"setting\": \"Label\"", "\"setting\": \"Nope\"", StringComparison.Ordinal);
    var result = Validate(json, productCode: "atap-foundation.other", consents: []);

    result.Errors.Select(e => e.Check).Should().BeInAscendingOrder();
    result.Errors.Select(e => e.Check).Distinct().Should().BeEquivalentTo([4, 5, 6, 7, 8]);
    result.FirstFailedCheck.Should().Be(4);
  }

  [Fact]
  public void AnchoredPatternMatchesOnlyTheWholeValue()
  {
    var regex = UiDeclarationValidator.AnchoredPattern("[a-z]+");
    regex.IsMatch("abc").Should().BeTrue();
    regex.IsMatch("abc1").Should().BeFalse();
    regex.IsMatch("1abc").Should().BeFalse();
  }
}
