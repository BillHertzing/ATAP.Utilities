#if AIPROXY_INTERNALS_VISIBLE
using System;
using System.IO;
using System.Linq;
using System.Security.Cryptography;
using System.Text;
using FluentAssertions;
using Xunit;

namespace ATAP.Utilities.BoltOns.AIProxy.UnitTests.Sanitizer;

/// <summary>
/// SanitizerV1 (design revision 2, section 5.4): one positive and one near-miss fixture per redaction kind, the
/// user-profile path rule, normalization, the 8,192 cut, the four classification codes, and last-turn extraction.
/// Every secret below is synthetic.
/// </summary>
public sealed class PromptSanitizerTests
{
    public static TheoryData<string, string, string> Positives() => new()
    {
        { "pem", "key -----BEGIN RSA PRIVATE KEY-----\nMIIEfixture\n-----END RSA PRIVATE KEY----- done", "key [REDACTED:pem] done" },
        { "pem unterminated", "key -----BEGIN PRIVATE KEY-----\nMIIEfixture never ends", "key [REDACTED:pem]" },
        // The last pair's value may contain spaces, so the match runs to the end of the line: over-redaction by design.
        { "connectionstring", "use Server=db01;Database=Fixture;User Id=sa;Password=Fixture1! now", "use [REDACTED:connectionstring]" },
        { "connectionstring line", "use Server=db01;Password=Fixture1!\nnext line", "use [REDACTED:connectionstring]\nnext line" },
        { "jwt", "token eyJhbGciOiJIUzI1NiJ9.eyJzdWIiOiJmaXh0dXJlIn0.c2lnbmF0dXJlZml4 end", "token [REDACTED:jwt] end" },
        { "apikey anthropic", "k sk-ant-api03-FIXTUREfixture0123456789 x", "k [REDACTED:apikey] x" },
        { "apikey openai", "k sk-proj-FIXTUREfixture0123456789 x", "k [REDACTED:apikey] x" },
        { "apikey github", "k ghp_FIXTUREfixture0123456789abcd x", "k [REDACTED:apikey] x" },
        { "apikey github pat", "k github_pat_FIXTURE_fixture0123456789 x", "k [REDACTED:apikey] x" },
        { "apikey aws", "k AKIAFIXTUREA01234567 x", "k [REDACTED:apikey] x" },
        { "apikey slack", "k xoxb-123-456-FIXTUREfixture x", "k [REDACTED:apikey] x" },
        { "apikey bws", "k 0.48c78342-1635-48a6-accd-afbe01336365.FixtureSecretAb:FixtureKeyAbCd== x", "k [REDACTED:apikey] x" },
        { "bearer", "header Bearer abcdEFGH12345678.xyz end", "header [REDACTED:bearer] end" },
        { "uriuserinfo", "clone https://fixture:hunter2@example.invalid/repo", "clone [REDACTED:uriuserinfo]example.invalid/repo" },
        { "secretquery", "get https://example.invalid/a?id=1&api_key=FIXTURE123&b=2", "get https://example.invalid/a?id=1[REDACTED:secretquery]&b=2" },
        { "secretassignment", "set Password=Fixture1! and go", "set [REDACTED:secretassignment] and go" },
        { "secretassignment json", "{\"token\": \"FIXTUREvalue\"}", "{[REDACTED:secretassignment]}" },
        { "email", "mail fixture.person@example.invalid please", "mail [REDACTED:email] please" },
        { "sid", "owner S-1-5-21-1004336348-1177238915-682003330-1001 here", "owner [REDACTED:sid] here" },
        { "user profile path", @"open C:\Users\fixtureuser\Documents\a.txt", @"open %USERPROFILE%\Documents\a.txt" },
        { "user profile forward slash", "open d:/users/Fixture.User/x", "open %USERPROFILE%/x" },
    };

    [Theory]
    [MemberData(nameof(Positives))]
    public void Sanitize_SensitiveText_IsRedactedAndClassifiedRedacted(string kind, string input, string expected)
    {
        // Act
        var result = AiProxyPromptSanitizer.Sanitize(input);

        // Assert
        result.Should().NotBeNull(kind);
        result!.Text.Should().Be(expected, kind);
        result.ClassificationCode.Should().Be(AiProxyPromptSanitizer.Redacted, kind);
        AiProxyPromptSanitizer.ContainsSensitive(result.Text).Should().BeFalse("the AceCommander re-check finds nothing: " + kind);
    }

    public static TheoryData<string, string> NearMisses() => new()
    {
        { "pem", "a line of -----dashes----- and BEGIN END words" },
        { "connectionstring", "the server = up; it works" },
        { "jwt", "eyJ is a prefix and eyJabc.eyJ is short" },
        { "apikey", "sk-short and ghp_short and AKIA123 and xox-nope" },
        { "bearer", "the bearer bond is short" },
        { "uriuserinfo", "https://example.invalid/path and user@ alone" },
        { "secretquery", "https://example.invalid/a?id=1&page=2" },
        { "secretassignment", "the password policy and a tokenizer" },
        { "email", "fixture@localhost and @handle" },
        { "sid", "S-1 and S-1-5 and version S-2-5-21" },
        { "user profile path", @"C:\Program Files\Users\x and the Users folder" },
    };

    [Theory]
    [MemberData(nameof(NearMisses))]
    public void Sanitize_NearMiss_IsLeftCleanAndUnchanged(string kind, string input)
    {
        var result = AiProxyPromptSanitizer.Sanitize(input);

        result!.Text.Should().Be(input, kind);
        result.ClassificationCode.Should().Be(AiProxyPromptSanitizer.Clean, kind);
    }

    [Fact]
    public void Sanitize_IsIdempotent()
    {
        var once = AiProxyPromptSanitizer.Sanitize("mail fixture.person@example.invalid with Password=x1 at C:\\Users\\fixture\\a")!;

        var twice = AiProxyPromptSanitizer.Sanitize(once.Text)!;

        twice.Text.Should().Be(once.Text);
        twice.ClassificationCode.Should().Be(AiProxyPromptSanitizer.Clean, "a sanitized row has nothing left to redact");
    }

    [Fact]
    public void Sanitize_NormalizesToNfcLfAndTrims()
    {
        var result = AiProxyPromptSanitizer.Sanitize("  e\u0301\r\nline\rnext\t  ")!;

        result.Text.Should().Be("\u00e9\nline\nnext");
        result.ClassificationCode.Should().Be(AiProxyPromptSanitizer.Clean);
    }

    [Fact]
    public void Sanitize_LoneSurrogate_BecomesReplacementCharacterSoHashedAndUploadedBytesMatch()
    {
        var result = AiProxyPromptSanitizer.Sanitize("a\uD800b")!;

        result.Text.Should().Be("a\uFFFDb");
        var utf8 = Encoding.UTF8.GetBytes(result.Text);
        new UTF8Encoding(false, true).GetString(utf8).Should().Be(result.Text, "strict round trip");
    }

    [Fact]
    public void Sanitize_LongText_IsCutAt8192AndClassifiedTruncated()
    {
        var result = AiProxyPromptSanitizer.Sanitize(new string('a', 9000))!;

        result.Text.Length.Should().Be(8192);
        result.ClassificationCode.Should().Be(AiProxyPromptSanitizer.Truncated);
    }

    [Fact]
    public void Sanitize_CutAtASurrogatePair_DoesNotSplitIt()
    {
        var input = new string('a', 8191) + "\U0001F600" + "tail";

        var result = AiProxyPromptSanitizer.Sanitize(input)!;

        result.Text.Should().Be(new string('a', 8191), "the pair that would straddle the cut is dropped whole");
        result.ClassificationCode.Should().Be(AiProxyPromptSanitizer.Truncated);
    }

    [Fact]
    public void Sanitize_RedactedAndLong_IsRedactedTruncated()
    {
        var result = AiProxyPromptSanitizer.Sanitize("Password=x1 " + new string('b', 9000))!;

        result.Text.Should().StartWith("[REDACTED:secretassignment] ");
        result.Text.Length.Should().Be(8192);
        result.ClassificationCode.Should().Be(AiProxyPromptSanitizer.RedactedTruncated);
    }

    [Fact]
    public void Sanitize_CutThatWouldExposeAMatch_IsRescanned()
    {
        // The address only becomes a match once the cut removes the trailing word characters.
        var input = new string('a', 8192 - "x fixture@example.cc".Length) + "x fixture@example.ccc_tail";

        var result = AiProxyPromptSanitizer.Sanitize(input)!;

        AiProxyPromptSanitizer.ContainsSensitive(result.Text).Should().BeFalse();
        result.Text.Length.Should().BeLessThanOrEqualTo(8192);
    }

    [Theory]
    [InlineData(null)]
    [InlineData("")]
    [InlineData(" \r\n\t ")]
    public void Sanitize_NothingLeft_ReturnsNullSoNoRowIsWritten(string? input) =>
        AiProxyPromptSanitizer.Sanitize(input).Should().BeNull();

    [Fact]
    public void Sanitize_HashIsOverTheSanitizedTextOnly()
    {
        var result = AiProxyPromptSanitizer.Sanitize("Password=FixtureSecret1")!;
        var stored = SHA256.HashData(Encoding.UTF8.GetBytes(result.Text));

        stored.Should().NotEqual(SHA256.HashData(Encoding.UTF8.GetBytes("Password=FixtureSecret1")), "no raw-text hash");
    }

    [Fact]
    public void PatternFile_MatchesItsPinAndTheShippedCopy()
    {
        var embedded = AiProxyPromptSanitizer.ReadEmbedded();
        var shipped = File.ReadAllBytes(Path.Combine(AppContext.BaseDirectory, "Fixtures", "SanitizerV1.patterns.json"));

        Convert.ToHexString(SHA256.HashData(embedded)).Should().Be(AiProxyPromptSanitizer.PatternSetSha256);
        shipped.Should().Equal(embedded, "the embedded set is byte-identical to the file AceCommander pins");
        AiProxyPromptSanitizer.MaximumLength.Should().Be(8192);
    }

    public static TheoryData<string, string, string?> Extractions() => new()
    {
        { "anthropic string", """{"model":"m","system":"sys","messages":[{"role":"user","content":"first"},{"role":"assistant","content":"reply"},{"role":"user","content":"last typed"}]}""", "last typed" },
        { "anthropic blocks", """{"messages":[{"role":"user","content":[{"type":"text","text":"<system-reminder>injected</system-reminder>"},{"type":"tool_result","tool_use_id":"t","content":"tool output"},{"type":"image","source":{}},{"type":"text","text":"typed text"}]}]}""", "\ntyped text" },
        { "anthropic tool-only turn", """{"messages":[{"role":"user","content":"earlier"},{"role":"assistant","content":"x"},{"role":"user","content":[{"type":"tool_result","tool_use_id":"t","content":"out"}]}]}""", null },
        { "assistant last", """{"messages":[{"role":"user","content":"asked"},{"role":"assistant","content":"answer"}]}""", "asked" },
        { "openai chat", """{"messages":[{"role":"system","content":"s"},{"role":"user","content":[{"type":"text","text":"chat typed"}]}]}""", "chat typed" },
        { "openai responses string", """{"model":"m","instructions":"i","input":"responses typed"}""", "responses typed" },
        { "openai responses items", """{"input":[{"role":"user","content":[{"type":"input_text","text":"one"}]},{"type":"function_call_output","call_id":"c","output":"o"},{"type":"message","role":"user","content":[{"type":"input_text","text":"two"},{"type":"input_image","image_url":"x"}]}]}""", "two" },
        { "codex response.create", """{"type":"response.create","response":{"model":"m","input":[{"role":"user","content":[{"type":"input_text","text":"codex typed <environment_context>cwd</environment_context>"}]}]}}""", "codex typed " },
        { "not json", "plain text body", null },
        { "no turns", """{"model":"m"}""", null },
    };

    [Theory]
    [MemberData(nameof(Extractions))]
    public void ExtractLastUserText_KeepsOnlyTheLastTypedUserText(string label, string body, string? expected) =>
        AiProxyPromptSanitizer.ExtractLastUserText(Encoding.UTF8.GetBytes(body)).Should().Be(expected, label);

    [Theory]
    [InlineData("""{"model":"claude-fixture","messages":[]}""", "claude-fixture")]
    [InlineData("""{"type":"response.create","response":{"model":"gpt-fixture"}}""", "gpt-fixture")]
    [InlineData("""{"model":""}""", null)]
    [InlineData("not json", null)]
    public void ExtractModel_ReadsTheRequestModel(string body, string? expected) =>
        AiProxyPromptSanitizer.ExtractModel(Encoding.UTF8.GetBytes(body)).Should().Be(expected);

    [Fact]
    public void Sanitize_LargeAdversarialInput_CompletesQuickly()
    {
        // NonBacktracking keeps time linear: a near-match repeated many times must not explode.
        var input = string.Concat(Enumerable.Repeat("a@b.c S-1-5- eyJx.eyJ Bearer x ", 40_000));

        var watch = System.Diagnostics.Stopwatch.StartNew();
        var result = AiProxyPromptSanitizer.Sanitize(input);
        watch.Stop();

        result.Should().NotBeNull();
        watch.Elapsed.Should().BeLessThan(TimeSpan.FromSeconds(10));
    }
}
#endif
