#if AIPROXY_SQLITE_PINNED && AIPROXY_INTERNALS_VISIBLE
using System;
using System.IO;
using System.Security.Cryptography;
using System.Text;
using System.Text.Json;
using System.Threading;
using System.Threading.Tasks;
using FluentAssertions;
using Xunit;
using static ATAP.Utilities.BoltOns.AIProxy.UnitTests.Sqlite.SqliteScratch;

namespace ATAP.Utilities.BoltOns.AIProxy.UnitTests.Sqlite;

/// <summary>
/// The writer rebuilds the shared device-ingest golden payloads byte for byte (wire contract option A, §1.1).
/// The cases are pinned copies of Ace tests/Fixtures/DeviceIngest/v1 at Ace 0437fe7; the expected hashes are pinned
/// here as well, so a changed fixture or a changed writer both fail this test.
/// </summary>
public sealed class IngestFixtureRoundTripTests : IDisposable
{
    private readonly SqliteScratch scratch = new();

    public void Dispose() => scratch.Dispose();

    [Theory]
    [InlineData("exchange-accepted", "323da5e7dcb654a92ef30ec966f8be1fd46c9d2b5575e4b06996924c55a2ff9a")]
    [InlineData("exchange-no-prompt-accepted", "7acaa3b10c1ab50cc5ca2bfa936939636acb519206885f0750517965683ac919")]
    [InlineData("exchange-non-ascii-accepted", "70bd7821921ed461e19a152602b5dedb0b001688975a1261ba5d28d718b35e9e")]
    public async Task Writer_RebuildsTheGoldenPayloadByteForByte(string name, string pinnedSha256)
    {
        var folder = Path.Combine(AppContext.BaseDirectory, "Fixtures", "DeviceIngest", "v1", name);
        var golden = File.ReadAllBytes(Path.Combine(folder, "payload.bin"));
        Convert.ToHexStringLower(SHA256.HashData(golden)).Should().Be(pinnedSha256, "the pinned fixture is unchanged");
        File.ReadAllText(Path.Combine(folder, "sha256.txt")).Trim().Should().Be(pinnedSha256);

        using var envelopeDocument = JsonDocument.Parse(File.ReadAllBytes(Path.Combine(folder, "envelope.json")));
        var envelope = envelopeDocument.RootElement;
        Convert.FromBase64String(envelope.GetProperty("payload").GetString()!).Should().Equal(golden, "the envelope carries payload.bin");

        using var db = scratch.Open("R" + name.Length + name[9] + ".sqlite");
        ApplyLineage(db);
        var exchangeId = LoadGolden(db, golden);

        var item = await AiProxyUploadPayload.BuildAsync(db, exchangeId, CancellationToken.None);

        item.Payload.Should().Equal(golden, name);
        Convert.ToHexStringLower(item.PayloadSha256).Should().Be(pinnedSha256);
        item.StreamCode.Should().Be(envelope.GetProperty("streamCode").GetString());
        item.PayloadSchemaVersion.Should().Be(envelope.GetProperty("payloadSchemaVersion").GetInt32());
        item.RowId.Should().Be(Guid.Parse(envelope.GetProperty("rowId").GetString()!));
        // For AISupervisorExchange the envelope's idempotencyKey must equal the payload's exchange IdempotencyKey.
        using var payloadDocument = JsonDocument.Parse(golden);
        var exchangeKey = Guid.Parse(payloadDocument.RootElement.GetProperty("idempotencyKey").GetString()!);
        Guid.Parse(envelope.GetProperty("idempotencyKey").GetString()!).Should().Be(exchangeKey, "the envelope key is the exchange key");
        item.IdempotencyKey.Should().Be(exchangeKey);
    }

    /// <summary>Writes the golden payload's rows into a schema-version-3 store, as the capture store would have.</summary>
    private static Guid LoadGolden(Microsoft.Data.Sqlite.SqliteConnection db, byte[] golden)
    {
        using var document = JsonDocument.Parse(golden);
        var root = document.RootElement;
        string S(JsonElement e, string p) => e.GetProperty(p).GetString()!;
        object N(JsonElement e, string p) => e.GetProperty(p).ValueKind == JsonValueKind.Null ? DBNull.Value : e.GetProperty(p).GetInt64();
        object T(JsonElement e, string p) => e.GetProperty(p).ValueKind == JsonValueKind.Null ? DBNull.Value : e.GetProperty(p).GetString()!;
        byte[] H(JsonElement e, string p) => Convert.FromHexString(e.GetProperty(p).GetString()!);

        root.GetProperty("sourceDeviceDatabaseFileId").ValueKind.Should().Be(JsonValueKind.Null);
        var ex = S(root, "exchangeId");
        Exec(db, """
            INSERT INTO AISupervisorExchange (ExchangeId, IdempotencyKey, CanonicalEnvelopeHash, Harness, HarnessVersion, Provider, Model,
              ModelVersion, Effort, ConversationId, SessionId, CorrelationId, EndpointClassification, ConsentVersion, StartedAtUtc,
              RecordedAtUtc, DeviceInstallationId)
            VALUES ($a,$b,$c,$d,$e,$f,$g,$h,$i,$j,$k,$l,$m,$n,$o,$p,$q)
            """, ("$a", ex), ("$b", S(root, "idempotencyKey")), ("$c", H(root, "canonicalEnvelopeHash")), ("$d", S(root, "harness")),
            ("$e", T(root, "harnessVersion")), ("$f", S(root, "provider")), ("$g", T(root, "model")), ("$h", T(root, "modelVersion")),
            ("$i", T(root, "effort")), ("$j", T(root, "conversationId")), ("$k", T(root, "sessionId")), ("$l", S(root, "correlationId")),
            ("$m", S(root, "endpointClassification")), ("$n", S(root, "consentVersion")), ("$o", S(root, "startedAtUtc")),
            ("$p", S(root, "recordedAtUtc")), ("$q", S(root, "deviceInstallationId")));

        if (root.GetProperty("prompt").ValueKind == JsonValueKind.Object)
        {
            var pr = root.GetProperty("prompt");
            SHA256.HashData(Encoding.UTF8.GetBytes(S(pr, "sanitizedPrompt"))).Should().Equal(H(pr, "promptHash"),
                "promptHash covers the exact sanitized UTF-8 text");
            Exec(db, "INSERT INTO AISupervisorPrompt VALUES ($a,$b,$c,$d,$e)", ("$a", ex), ("$b", S(pr, "sanitizedPrompt")),
                ("$c", H(pr, "promptHash")), ("$d", S(pr, "classificationCode")), ("$e", S(pr, "recordedAtUtc")));
        }

        foreach (var tag in root.GetProperty("tags").EnumerateArray())
        {
            var tagId = Guid.NewGuid().ToString("D");
            Exec(db, "INSERT INTO AceTag SELECT $a, TagNamespaceId, $c, '2026-01-01T00:00:00.0000000Z' FROM AceTagNamespace WHERE NamespaceCode=$b",
                ("$a", tagId), ("$b", S(tag, "namespaceCode")), ("$c", S(tag, "tagCode")));
            Exec(db, "INSERT INTO AISupervisorExchangeTag VALUES ($a,$b,$c,$d,$e)", ("$a", S(tag, "exchangeTagId")), ("$b", ex),
                ("$c", tag.GetProperty("ordinal").GetInt64()), ("$d", tagId), ("$e", S(tag, "submittedTagText")));
        }

        foreach (var at in root.GetProperty("attempts").EnumerateArray())
        {
            var id = S(at, "attemptId");
            Exec(db, "INSERT INTO AISupervisorAttempt VALUES ($a,$b,$c,$d,$e,$f,$g,$h,$i,$j)", ("$a", id), ("$b", ex),
                ("$c", at.GetProperty("attemptOrdinal").GetInt64()), ("$d", H(at, "canonicalAttemptHash")), ("$e", S(at, "outcomeCode")),
                ("$f", N(at, "providerStatusCode")), ("$g", S(at, "startedAtUtc")), ("$h", S(at, "completedAtUtc")),
                ("$i", N(at, "responseByteCount")), ("$j", N(at, "responseChunkCount")));
            var u = at.GetProperty("usage");
            Exec(db, "INSERT INTO AISupervisorUsage VALUES ($a,$b,$c,$d,$e,$f,$g,$h)", ("$a", id), ("$b", N(u, "requestTokens")),
                ("$c", N(u, "responseTokens")), ("$d", S(u, "availabilityCode")), ("$e", T(u, "availabilityReason")),
                ("$f", u.GetProperty("providerReported").GetBoolean() ? 1 : 0), ("$g", S(u, "recordedAtUtc")), ("$h", N(u, "cacheTokens")));
            foreach (var m in at.GetProperty("metrics").EnumerateArray())
            {
                Exec(db, "INSERT INTO AISupervisorMetric VALUES ($a,$b,$c,$d,$e,$f,$g,$h,$i)", ("$a", S(m, "metricId")), ("$b", id),
                    ("$c", m.GetProperty("metricOrdinal").GetInt64()), ("$d", S(m, "directionCode")), ("$e", S(m, "metricCode")),
                    ("$f", S(m, "numericValue")), ("$g", T(m, "sourceField")), ("$h", m.GetProperty("providerReported").GetBoolean() ? 1 : 0),
                    ("$i", S(m, "recordedAtUtc")));
            }
        }

        return Guid.Parse(ex);
    }
}
#endif
