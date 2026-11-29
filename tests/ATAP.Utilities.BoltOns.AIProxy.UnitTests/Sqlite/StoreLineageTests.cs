#if AIPROXY_SQLITE_PINNED && AIPROXY_INTERNALS_VISIBLE
using System;
using System.IO;
using System.Linq;
using System.Security.Cryptography;
using System.Text;
using System.Text.Json;
using System.Threading;
using System.Threading.Tasks;
using FluentAssertions;
using Microsoft.Data.Sqlite;
using Xunit;
using static ATAP.Utilities.BoltOns.AIProxy.UnitTests.Sqlite.SqliteScratch;

namespace ATAP.Utilities.BoltOns.AIProxy.UnitTests.Sqlite;

/// <summary>
/// Schema version 3 (0.1.5, Option A): the migrator-managed scripts, the V6 field list, the startup validation, the
/// device-only upload table and the canonical upload payload.
/// </summary>
public sealed class StoreLineageTests : IDisposable
{
    private static readonly DateTimeOffset At = DateTimeOffset.Parse("2026-11-29T01:02:03.4567891Z");
    private readonly SqliteScratch scratch = new();
    private int files;

    public void Dispose() => scratch.Dispose();

    [Fact]
    public void Scripts_MatchTheirPinnedHashesInRunOrder()
    {
        foreach (var (name, sha256) in AiProxyStoreSchema.Scripts)
        {
            Convert.ToHexString(SHA256.HashData(File.ReadAllBytes(LineageScript(name)))).Should().Be(sha256, name);
        }

        AiProxyStoreSchema.Scripts.Select(script => script.Name).Should().BeInAscendingOrder(StringComparer.Ordinal,
            "the migrator reads the history ordered by name");
    }

    [Fact]
    public void Lineage_FreshFile_HasMarkersHistoryTablesAndSeeds()
    {
        using var db = Fresh();

        Scalar(db, "PRAGMA application_id").Should().Be(0x41545058L);
        Scalar(db, "PRAGMA user_version").Should().Be(3L);
        Scalar(db, "PRAGMA integrity_check").Should().Be("ok");
        Scalar(db, "SELECT count(*) FROM pragma_foreign_key_check").Should().Be(0L);
        Scalar(db, "SELECT count(*) FROM pragma_table_list WHERE schema = 'main' AND strict = 1").Should().Be(13L,
            "history, 11 capture tables and the upload table");
        Scalar(db, "SELECT count(*) FROM SchemaMigrationHistory").Should().Be(2L);
        Scalar(db, "SELECT count(*) FROM AISupervisorMetricCatalog").Should().Be(12L);
        Scalar(db, "SELECT NamespaceCode FROM AceTagNamespace").Should().Be("aisupervisor-classified");
    }

    [Fact]
    public void Lineage_ExchangeColumns_FollowTheV6FieldList()
    {
        using var db = Fresh();

        Names(db, "AISupervisorExchange").Should().Equal(
            "ExchangeId", "IdempotencyKey", "CanonicalEnvelopeHash", "Harness", "HarnessVersion", "Provider", "Model",
            "ModelVersion", "Effort", "ConversationId", "SessionId", "CorrelationId", "EndpointClassification",
            "ConsentVersion", "StartedAtUtc", "RecordedAtUtc", "DeviceInstallationId", "SourceDeviceDatabaseFileId");
        Names(db, "AISupervisorUpload").Should().Equal(
            "ExchangeId", "IdempotencyKey", "StateCode", "PayloadSha256", "AttemptCount", "CreatedAtUtc",
            "LastAttemptAtUtc", "NextAttemptAtUtc", "ReceiptAtUtc", "RefusalCode", "ReleasedAtUtc");
        foreach (var table in new[] { "AISupervisorExchange", "AISupervisorPrompt", "AISupervisorAttempt", "AISupervisorUpload" })
        {
            Names(db, table).Should().NotContain(["OrganizationId", "OwnerOrganizationId", "HostId", "RuntimeSessionId"],
                "AceCommander derives these at upload: " + table);
        }
    }

    public static TheoryData<string, string> UploadViolations() => new()
    {
        { "unknown state", "UPDATE AISupervisorUpload SET StateCode='Uploaded'" },
        { "pending without hash", "UPDATE AISupervisorUpload SET StateCode='Pending'" },
        { "short hash", "UPDATE AISupervisorUpload SET StateCode='Pending', PayloadSha256=x'01'" },
        { "acknowledged without receipt", "UPDATE AISupervisorUpload SET StateCode='Acknowledged', PayloadSha256=zeroblob(32)" },
        { "receipt while pending", "UPDATE AISupervisorUpload SET StateCode='Pending', PayloadSha256=zeroblob(32), ReceiptAtUtc='2026-11-29T00:00:00.0000000Z'" },
        { "refusal without code", "UPDATE AISupervisorUpload SET StateCode='RefusedFinal', PayloadSha256=zeroblob(32)" },
        { "code without refusal", "UPDATE AISupervisorUpload SET RefusalCode='Conflict'" },
        { "released while pending", "UPDATE AISupervisorUpload SET StateCode='Pending', PayloadSha256=zeroblob(32), ReleasedAtUtc='2026-11-29T00:00:00.0000000Z'" },
        { "key differs from the exchange", "UPDATE AISupervisorUpload SET IdempotencyKey='99999999-9999-9999-9999-999999999999'" },
        { "negative attempts", "UPDATE AISupervisorUpload SET AttemptCount=-1" },
        { "unknown classification", "UPDATE AISupervisorPrompt SET ClassificationCode='fixture-class'" },
    };

    [Theory]
    [MemberData(nameof(UploadViolations))]
    public async Task Upload_And_Prompt_RefuseInvalidStates(string label, string sql)
    {
        using var db = Fresh();
        await CaptureAsync(db, Unit(1));

        ExpectConstraint(() => Exec(db, sql), label);
    }

    [Fact]
    public async Task Upload_AllowsTheDocumentedTransitions()
    {
        using var db = Fresh();
        await CaptureAsync(db, Unit(1));

        Exec(db, "UPDATE AISupervisorUpload SET StateCode='Pending', PayloadSha256=zeroblob(32), AttemptCount=1");
        Exec(db, "UPDATE AISupervisorUpload SET StateCode='RefusedRetryable', RefusalCode='SessionNotYetReceived', NextAttemptAtUtc='2026-11-29T01:00:00.0000000Z'");
        Exec(db, "UPDATE AISupervisorUpload SET StateCode='Acknowledged', RefusalCode=NULL, ReceiptAtUtc='2026-11-29T02:00:00.0000000Z', ReleasedAtUtc='2026-11-29T02:00:01.0000000Z'");
        Scalar(db, "SELECT StateCode FROM AISupervisorUpload").Should().Be("Acknowledged");
    }

    [Fact]
    public async Task Validate_AcceptsTheShippedLineage()
    {
        using var db = Fresh();

        await AiProxyStoreSchema.ValidateAsync(db, CancellationToken.None);
    }

    [Fact]
    public async Task Validate_RefusesAnOldEmptyV1File()
    {
        scratch.CreateV1Template("OldV1.sqlite");
        using var db = scratch.Open("OldV1.sqlite");

        var validate = async () => await AiProxyStoreSchema.ValidateAsync(db, CancellationToken.None);

        await validate.Should().ThrowAsync<InvalidDataException>();
    }

    [Fact]
    public async Task Validate_RefusesAPartialHistory()
    {
        using var db = scratch.Open("Partial.sqlite");
        ApplyLineage(db, count: 1);

        var validate = async () => await AiProxyStoreSchema.ValidateAsync(db, CancellationToken.None);

        (await validate.Should().ThrowAsync<InvalidDataException>()).Which.Message.Should().Contain("history");
    }

    [Fact]
    public async Task Validate_RefusesAChangedScriptHash()
    {
        using var db = Fresh();
        Exec(db, "UPDATE SchemaMigrationHistory SET ScriptSha256='" + new string('A', 64) + "' WHERE ScriptName='0002-Seed.sql'");

        var validate = async () => await AiProxyStoreSchema.ValidateAsync(db, CancellationToken.None);

        await validate.Should().ThrowAsync<InvalidDataException>();
    }

    [Fact]
    public async Task Validate_RefusesForeignKeysOff()
    {
        using var db = Fresh();
        Exec(db, "PRAGMA foreign_keys=OFF");

        var validate = async () => await AiProxyStoreSchema.ValidateAsync(db, CancellationToken.None);

        (await validate.Should().ThrowAsync<InvalidDataException>()).Which.Message.Should().Contain("foreign keys");
    }

    [Fact]
    public async Task Payload_IsCanonicalAndCarriesNoDeviceTagIdsOrBodies()
    {
        using var db = Fresh();
        await CaptureAsync(db, Unit(1, prompt: "say \"hi\" \\ tab\there é 😀 \u0001"));

        var item = await AiProxyUploadPayload.BuildAsync(db, Key(1), CancellationToken.None);
        var text = Encoding.UTF8.GetString(item.Payload);

        item.StreamCode.Should().Be("AISupervisorExchange");
        item.PayloadSchemaVersion.Should().Be(1);
        item.IdempotencyKey.Should().Be(Key(301), "the upload key is the exchange's idempotency key");
        item.PayloadSha256.Should().Equal(SHA256.HashData(item.Payload));
        item.Payload.Take(3).Should().NotEqual(new byte[] { 0xEF, 0xBB, 0xBF }, "no byte-order mark");
        text.Should().NotContain(" :").And.NotContain(": ").And.NotContain("\n", "no insignificant whitespace");
        text.Should().Contain("\"sanitizedPrompt\":\"say \\\"hi\\\" \\\\ tab\\there é 😀 \\u0001\"", "only quote, backslash and controls escape");
        text.Should().NotContain("\\u00e9").And.NotContain("\\ud83d", "non-ASCII stays literal UTF-8");
        text.Should().Contain("\"sourceDeviceDatabaseFileId\":null", "null in payload schema version 1");
        text.Should().Contain("\"namespaceCode\":\"aisupervisor-classified\",\"tagCode\":\"fixture\"");
        text.Should().NotContain("\"tagId\"").And.NotContain("\"tagNamespaceId\"").And.NotContain("odyBytes", "no device tag IDs or bodies");
        text.Should().StartWith("{\"exchangeId\":\"" + Key(1).ToString("D") + "\",\"idempotencyKey\":");
        using var document = JsonDocument.Parse(item.Payload);
        document.RootElement.EnumerateObject().Select(property => property.Name).Should().Equal(
            "exchangeId", "idempotencyKey", "canonicalEnvelopeHash", "harness", "harnessVersion", "provider", "model",
            "modelVersion", "effort", "conversationId", "sessionId", "correlationId", "endpointClassification",
            "consentVersion", "startedAtUtc", "recordedAtUtc", "deviceInstallationId", "sourceDeviceDatabaseFileId",
            "prompt", "tags", "attempts");
        var attempt = document.RootElement.GetProperty("attempts")[0];
        attempt.GetProperty("usage").GetProperty("providerReported").GetBoolean().Should().BeTrue();
        attempt.GetProperty("metrics")[0].GetProperty("numericValue").GetString().Should().Be("0", "decimals are exact text");
        document.RootElement.GetProperty("startedAtUtc").GetString().Should().Be("2026-11-29T01:02:03.4567891Z");
        document.RootElement.GetProperty("canonicalEnvelopeHash").GetString().Should().MatchRegex("^[0-9a-f]{64}$");
    }

    [Fact]
    public async Task Payload_IsByteStableWhenRebuilt()
    {
        using var db = Fresh();
        await CaptureAsync(db, Unit(1));

        var first = await AiProxyUploadPayload.BuildAsync(db, Key(1), CancellationToken.None);
        var second = await AiProxyUploadPayload.BuildAsync(db, Key(1), CancellationToken.None);

        second.Payload.Should().Equal(first.Payload);
    }

    [Fact]
    public async Task Payload_WorstCaseWithinTheCaps_FitsIn256KiB()
    {
        // Maximal text in every field at 3 UTF-8 bytes per UTF-16 unit, 32 tags, 4 attempts and 36 metrics each.
        using var db = Fresh();
        await CaptureAsync(db, Unit(1, prompt: new string('\u20AC', 8192), harness: new string('\u20AC', 64),
            tags: 32, tagText: new string('\u20AC', 256)));
        for (var ordinal = 1; ordinal < AiProxyUploadPayload.MaximumAttempts; ordinal++)
        {
            await CaptureAsync(db, Unit(1, prompt: new string('\u20AC', 8192), harness: new string('\u20AC', 64),
                tags: 32, tagText: new string('\u20AC', 256), ordinal: ordinal));
        }

        foreach (var attempt in Enumerable.Range(0, AiProxyUploadPayload.MaximumAttempts))
        {
            var attemptId = AttemptKey(1, attempt).ToString("D");
            Exec(db, "DELETE FROM AISupervisorMetric WHERE AttemptId=$a", ("$a", attemptId));
            for (var metric = 0; metric < AiProxyUploadPayload.MaximumMetricsPerAttempt; metric++)
            {
                Exec(db, "INSERT INTO AISupervisorMetric VALUES ($id,$a,$o,'Response','total_tokens','-12345678901234567890123456789.123456789',$s,1,'2026-11-29T01:02:03.4567891Z')",
                    ("$id", Guid.NewGuid().ToString("D")), ("$a", attemptId), ("$o", metric), ("$s", new string('\u20AC', 128)));
            }
        }

        var item = await AiProxyUploadPayload.BuildAsync(db, Key(1), CancellationToken.None);

        item.Payload.Length.Should().BeLessThanOrEqualTo(AiProxyUploadPayload.MaximumPayloadBytes);
    }

    [Fact]
    public async Task Payload_OverTheTagCap_IsRefusedNotTruncated()
    {
        using var db = Fresh();
        await CaptureAsync(db, Unit(1, tags: AiProxyUploadPayload.MaximumTags + 1));

        var build = async () => await AiProxyUploadPayload.BuildAsync(db, Key(1), CancellationToken.None);

        (await build.Should().ThrowAsync<AiProxyUploadLimitException>()).Which.ReasonCode.Should().Be("TooManyTags");
    }

    private SqliteConnection Fresh()
    {
        // Short names: native SQLite on Windows cannot open paths past 260 characters, and the scratch root is deep.
        var db = scratch.Open($"L{Interlocked.Increment(ref files)}.sqlite");
        ApplyLineage(db);
        return db;
    }

    private static Task<ProxyCaptureWriteResult> CaptureAsync(SqliteConnection db, ProxyCaptureUnit unit) =>
        AiProxyCaptureStore.WriteAsync(db, unit, CancellationToken.None);

    private static string[] Names(SqliteConnection db, string table)
    {
        using var command = db.CreateCommand();
        command.CommandText = $"SELECT name FROM pragma_table_info('{table}')";
        using var reader = command.ExecuteReader();
        var names = new System.Collections.Generic.List<string>();
        while (reader.Read())
        {
            names.Add(reader.GetString(0));
        }

        return names.ToArray();
    }

    private static ProxyCaptureUnit Unit(int seed, string prompt = "fixture prompt", string harness = "codex",
        int tags = 1, string tagText = "Fixture label", int ordinal = 0)
    {
        var done = At.AddSeconds(1);
        var tagRows = Enumerable.Range(0, tags)
            .Select(index => new ProxyCaptureTag(Key(10_000 + seed * 100 + index), index, index == 0 ? "fixture" : $"fixture-{index}", tagText))
            .ToArray();
        return new ProxyCaptureUnit(
            new ProxyCaptureExchange(Key(seed), Key(300 + seed), harness, null, "openai", "fixture-model", null, null, null,
                null, $"fixture-{seed}", "Conversation:responses", AiProxyCaptureSettings.CurrentConsentVersion, At, At, Key(250), null),
            new ProxyCaptureAttempt(AttemptKey(seed, ordinal), ordinal, "Completed", 200, At, done, 4L, 1L),
            new ProxyCapturePrompt(prompt, AiProxyPromptSanitizer.Clean, At),
            tagRows,
            null,
            null,
            new ProxyCaptureUsage(0L, null, 0L, "Partial", "PartialUsage", true, done),
            [new ProxyCaptureMetric(Key(20_000 + seed * 10 + ordinal), 0, "Response", "cache_read_tokens", "0", "usage.cache", true, done)]);
    }

    private static Guid AttemptKey(int seed, int ordinal) => Key(1000 + seed * 10 + ordinal);

    private static Guid Key(int value) => Guid.Parse($"10000000-0000-0000-0000-{value:D12}");
}
#endif
