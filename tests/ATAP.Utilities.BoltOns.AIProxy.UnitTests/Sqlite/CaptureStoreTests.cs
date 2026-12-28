#if AIPROXY_SQLITE_PINNED
using System;
using System.Linq;
using System.Security.Cryptography;
using System.Text;
using System.Threading;
using System.Threading.Tasks;
using FluentAssertions;
using Microsoft.Data.Sqlite;
using Xunit;
using static ATAP.Utilities.BoltOns.AIProxy.UnitTests.Sqlite.SqliteScratch;

namespace ATAP.Utilities.BoltOns.AIProxy.UnitTests.Sqlite;

/// <summary>
/// ProxyCaptureStoreVerification converted to xUnit. Each test owns a fresh temporary schema-version-3 SQLite file, built from the shipped scripts.
/// Differences from the harness: the engine is Microsoft.Data.Sqlite's bundled SQLite rather than the signed
/// AceOutpost 0.1.23 sqlite3mc payload, and the writer is called directly instead of by reflection.
/// </summary>
public sealed class CaptureStoreTests : IDisposable
{
    private static readonly DateTimeOffset At = DateTimeOffset.Parse("2026-11-24T00:00:00Z");
    private static readonly byte[] Body = [0, 39, 128, 255];
    private static readonly byte[] Response = [255, 0, 128, 65];
    private const string Prompt = "Fixture's approved prompt";

    private readonly SqliteScratch scratch = new();
    private readonly SqliteConnection db;

    public CaptureStoreTests()
    {
        db = scratch.Open("WriterCapture.sqlite");
        ApplyLineage(db);
    }

    public void Dispose()
    {
        db.Dispose();
        scratch.Dispose();
    }

    [Fact]
    public async Task WriteAsync_FirstUnit_WritesAtomicExchangePromptTagsAttemptExactBodiesUsageAndMetrics()
    {
        // Act
        var result = await WriteAsync(db, Unit(1));

        // Assert
        result.Should().Be(ProxyCaptureWriteResult.Captured, "first transaction");
        Counts(db).Should().Be("1,1,1,1,1,1,2,2,2", "complete exchange unit");
        Hex(db, "SELECT BodyBytes FROM AISupervisorRequest").Should().Be("002780FF", "request bytes");
        Hex(db, "SELECT BodySha256 FROM AISupervisorRequest").Should().Be(Convert.ToHexString(SHA256.HashData(Body)), "request digest");
        Hex(db, "SELECT BodyBytes FROM AISupervisorResponse").Should().Be("FF008041", "response bytes");
        Hex(db, "SELECT BodySha256 FROM AISupervisorResponse").Should().Be(Convert.ToHexString(SHA256.HashData(Response)), "response digest");
        Scalar(db, "SELECT StoredByteCount FROM AISupervisorResponse").Should().Be(4L, "derived byte count");
        Scalar(db, "SELECT RequestTokens FROM AISupervisorUsage").Should().Be(0L, "reported input zero");
        Scalar(db, "SELECT CacheTokens FROM AISupervisorUsage").Should().Be(0L, "reported cache zero");
        Scalar(db, "SELECT ResponseTokens FROM AISupervisorUsage").Should().Be(DBNull.Value, "unknown output");
        Scalar(db, "SELECT SanitizedPrompt FROM AISupervisorPrompt").Should().Be(Prompt, "approved prompt");
        Hex(db, "SELECT PromptHash FROM AISupervisorPrompt").Should().Be(Convert.ToHexString(SHA256.HashData(Encoding.UTF8.GetBytes(Prompt))), "prompt digest");
        Scalar(db, "SELECT DeviceInstallationId FROM AISupervisorExchange").Should().Be(Key(250).ToString("D"), "device installation");
        Scalar(db, "SELECT SourceDeviceDatabaseFileId FROM AISupervisorExchange").Should().Be(Key(251).ToString("D"), "adopted file");
        Scalar(db, "SELECT length(CanonicalEnvelopeHash) + (SELECT length(CanonicalAttemptHash) FROM AISupervisorAttempt) FROM AISupervisorExchange")
            .Should().Be(64L, "canonical digests");
        Scalar(db, """
            SELECT Harness || '|' || HarnessVersion || '|' || Provider || '|' || Model || '|' || ModelVersion || '|'
                || Effort || '|' || ConversationId || '|' || SessionId || '|' || CorrelationId || '|'
                || EndpointClassification || '|' || ConsentVersion
            FROM AISupervisorExchange
            """).Should().Be("codex|fixture-harness|openai|fixture-model|fixture-v|medium|fixture-conversation|fixture-session|fixture-1|Conversation|fixture-policy-v1",
            "legacy exchange descriptors");
        Scalar(db, "SELECT OutcomeCode || '|' || ProviderStatusCode || '|' || ResponseByteCount || '|' || ResponseChunkCount FROM AISupervisorAttempt")
            .Should().Be("Completed|200|4|1", "legacy attempt outcome");
        Scalar(db, "SELECT AvailabilityCode || '|' || AvailabilityReason || '|' || ProviderReported FROM AISupervisorUsage")
            .Should().Be("Partial|PartialUsage|1", "legacy availability fields");
        Scalar(db, "SELECT DirectionCode || '|' || NumericValue || '|' || SourceField || '|' || ProviderReported FROM AISupervisorMetric WHERE MetricCode = 'cache_read_tokens'")
            .Should().Be("Response|0|usage.cache|1", "legacy metric direction and source");
        Scalar(db, "SELECT ExchangeId || '|' || IdempotencyKey || '|' || StateCode || '|' || AttemptCount || '|' || (PayloadSha256 IS NULL) FROM AISupervisorUpload")
            .Should().Be($"{Key(1):D}|{Key(301):D}|NotEnqueued|0|1", "upload row keyed by the exchange's idempotency key");
    }

    [Fact]
    public async Task WriteAsync_ReplayAndSecondAttempt_KeepOneUploadRowPerExchange()
    {
        // Arrange
        await WriteAsync(db, Unit(1));

        // Act
        await WriteAsync(db, Unit(1));
        await WriteAsync(db, Unit(1, ordinal: 1, opaque: true));

        // Assert
        Scalar(db, "SELECT count(*) FROM AISupervisorUpload").Should().Be(1L, "one upload row per exchange");
    }

    [Fact]
    public async Task WriteAsync_UnknownClassificationCode_IsRefusedByTheStore()
    {
        // Arrange
        var unit = Unit(20);
        unit = unit with { Prompt = unit.Prompt! with { ClassificationCode = "fixture-class" } };

        // Act
        var write = async () => await WriteAsync(db, unit);

        // Assert
        (await write.Should().ThrowAsync<SqliteException>()).Which.SqliteErrorCode.Should().Be(19);
        Scalar(db, "SELECT count(*) FROM AISupervisorExchange").Should().Be(0L, "no partial exchange");
    }

    [Fact]
    public async Task WriteAsync_ReplayAndConflicts_AreIdempotentAndImmutable()
    {
        // Arrange
        await WriteAsync(db, Unit(1));
        var frozen = Counts(db);

        // Act and Assert
        (await WriteAsync(db, Unit(1, reverse: true, offsetTime: true))).Should().Be(ProxyCaptureWriteResult.ExactReplay, "reordered exact replay");
        Counts(db).Should().Be(frozen, "same records after replay");
        (await WriteAsync(db, Unit(1, requestBody: [0, 39, 128, 254]))).Should().Be(ProxyCaptureWriteResult.Conflict, "same-size changed request");
        (await WriteAsync(db, Unit(1, responseBody: [255, 0, 128, 66]))).Should().Be(ProxyCaptureWriteResult.Conflict, "same-size changed response");
        (await WriteAsync(db, Unit(1, promptText: "different approved prompt"))).Should().Be(ProxyCaptureWriteResult.Conflict, "changed prompt");
        (await WriteAsync(db, Unit(1, cache: 1))).Should().Be(ProxyCaptureWriteResult.Conflict, "changed usage");
        (await WriteAsync(db, Unit(1, metricValue: "1"))).Should().Be(ProxyCaptureWriteResult.Conflict, "changed metric");
        (await WriteAsync(db, Unit(1, alternateKey: 99))).Should().Be(ProxyCaptureWriteResult.Conflict, "exchange ID with different key");
        (await WriteAsync(db, Unit(4, alternateKey: 1))).Should().Be(ProxyCaptureWriteResult.Conflict, "idempotency key with different exchange ID");
        (await WriteAsync(db, Unit(1, sameOrdinalNewAttempt: true))).Should().Be(ProxyCaptureWriteResult.Conflict, "duplicate ordinal with different attempt");
        Counts(db).Should().Be(frozen, "conflicts leave stable counts");
        Hex(db, "SELECT BodyBytes FROM AISupervisorRequest").Should().Be("002780FF", "conflict bodies unchanged");
    }

    [Fact]
    public async Task WriteAsync_SecondAttemptAndOpaquePayload_AppendWithoutDuplicatingExchangeFields()
    {
        // Arrange
        await WriteAsync(db, Unit(1));

        // Act and Assert
        (await WriteAsync(db, Unit(1, ordinal: 1, opaque: true))).Should().Be(ProxyCaptureWriteResult.Captured, "append second attempt");
        (await WriteAsync(db, Unit(1, ordinal: 1, opaque: true))).Should().Be(ProxyCaptureWriteResult.ExactReplay, "second attempt replay");
        Counts(db).Should().Be("1,2,2,2,2,1,2,4,2", "exchange fields do not duplicate");
        Scalar(db, "SELECT count(*) FROM AISupervisorResponse WHERE CaptureStatusCode='Opaque' AND BodyBytes IS NULL AND StoredByteCount IS NULL AND BodySha256 IS NULL")
            .Should().Be(1L, "opaque metadata without payload");
    }

    [Fact]
    public async Task WriteAsync_EmptyResponse_IsStoredAsAnEmptyBlobAndCanonicalTagsAreReused()
    {
        // Arrange
        await WriteAsync(db, Unit(1));

        // Act
        var result = await WriteAsync(db, Unit(5, emptyResponse: true));

        // Assert
        result.Should().Be(ProxyCaptureWriteResult.Captured, "empty response unit");
        Scalar(db, "SELECT count(*) FROM AISupervisorResponse WHERE CaptureStatusCode='Stored' AND length(BodyBytes)=0 AND StoredByteCount=0")
            .Should().Be(1L, "stored empty response is not absent");
        Scalar(db, "SELECT count(*) FROM AceTag").Should().Be(2L, "canonical tags reused across exchanges");
    }

    [Fact]
    public async Task WriteAsync_LateForeignKeyFailure_RollsBackBodyUsageAndTagWrites()
    {
        // Arrange
        await WriteAsync(db, Unit(1));
        var frozen = Counts(db);

        // Act
        var write = async () => await WriteAsync(db, Unit(6, unknownMetric: true, customTag: "rollback-only"));

        // Assert
        (await write.Should().ThrowAsync<SqliteException>("a late foreign key failure was required")).Which.SqliteErrorCode.Should().Be(19);
        Counts(db).Should().Be(frozen, "late metric failure rolls back all inserts");
    }

    [Fact]
    public async Task WriteAsync_CanceledAfterRequestInsert_RollsBackAndPermitsRetry()
    {
        // Arrange
        await WriteAsync(db, Unit(1));
        var frozen = Counts(db);
        using var cancellation = new CancellationTokenSource();
        db.CreateFunction("fixture_cancel", () => { cancellation.Cancel(); return 0; });
        Exec(db, "CREATE TEMP TRIGGER FixtureCancel AFTER INSERT ON AISupervisorRequest BEGIN SELECT fixture_cancel(); END");

        // Act
        var write = async () => await WriteAsync(db, Unit(7, customTag: "cancel-only"), cancellation.Token);

        // Assert
        await write.Should().ThrowAsync<OperationCanceledException>("an interrupted write was required");
        cancellation.IsCancellationRequested.Should().BeTrue();
        Counts(db).Should().Be(frozen, "canceled transaction has no partial rows");
        Exec(db, "DROP TRIGGER temp.FixtureCancel");
        (await WriteAsync(db, Unit(7, customTag: "cancel-only"))).Should().Be(ProxyCaptureWriteResult.Captured, "retry after cancellation");
    }

    [Fact]
    public async Task WriteAsync_ConcurrentWritersOnSeparateConnections_CommitOneAttemptPerInput()
    {
        // Act
        var identical = await RaceAsync(Unit(10), Unit(10));
        var conflicting = await RaceAsync(Unit(11), Unit(11, responseBody: [1, 0, 128, 65]));

        // Assert
        identical.Order().Should().Equal([ProxyCaptureWriteResult.Captured, ProxyCaptureWriteResult.ExactReplay], "two identical writers");
        conflicting.Order().Should().Equal([ProxyCaptureWriteResult.Captured, ProxyCaptureWriteResult.Conflict], "two conflicting writers");
        Scalar(db, "SELECT count(*) FROM AISupervisorAttempt WHERE ExchangeId IN (SELECT ExchangeId FROM AISupervisorExchange WHERE CorrelationId IN ('fixture-10','fixture-11'))")
            .Should().Be(2L, "one committed attempt per input race");
    }

    [Fact]
    public async Task WriteAsync_WrongSchemaFile_IsRefusedWithoutProvisioning()
    {
        // Arrange
        using var bad = scratch.Open("Unexpected.sqlite");

        // Act
        var write = async () => await WriteAsync(bad, Unit(12));

        // Assert
        (await write.Should().ThrowAsync<InvalidOperationException>()).Which.Message.Should().Contain("schema version 3");
        Scalar(bad, "SELECT count(*) FROM sqlite_schema").Should().Be(0L, "writer did not provision unknown file");
    }

    [Fact]
    public async Task WriteAsync_ForeignKeysDisabled_IsRefusedWithZeroWritesAndFinalIntegrityHolds()
    {
        // Arrange
        await WriteAsync(db, Unit(1));
        var frozen = Counts(db);
        Exec(db, "PRAGMA foreign_keys=OFF");

        // Act
        var write = async () => await WriteAsync(db, Unit(13));

        // Assert
        (await write.Should().ThrowAsync<InvalidOperationException>()).Which.Message.Should().Contain("foreign keys");
        Counts(db).Should().Be(frozen, "disabled foreign keys produced zero writes");
        Exec(db, "PRAGMA foreign_keys=ON");
        Scalar(db, "PRAGMA integrity_check").Should().Be("ok", "SQLite integrity");
        Scalar(db, "SELECT count(*) FROM pragma_foreign_key_check").Should().Be(0L, "final foreign keys");
    }

    private static Task<ProxyCaptureWriteResult> WriteAsync(SqliteConnection connection, ProxyCaptureUnit unit,
        CancellationToken token = default) => AiProxyCaptureStore.WriteAsync(connection, unit, token);

    private async Task<ProxyCaptureWriteResult[]> RaceAsync(ProxyCaptureUnit left, ProxyCaptureUnit right)
    {
        using var start = new Barrier(2);
        return await Task.WhenAll(Work(left), Work(right));

        Task<ProxyCaptureWriteResult> Work(ProxyCaptureUnit unit) => Task.Run(async () =>
        {
            using var connection = scratch.Open("WriterCapture.sqlite");
            if (!start.SignalAndWait(TimeSpan.FromSeconds(10)))
            {
                throw new TimeoutException("Fixture writers could not start together.");
            }

            return await WriteAsync(connection, unit);
        });
    }

    private static ProxyCaptureUnit Unit(int seed, int ordinal = 0, int? alternateKey = null, bool reverse = false,
        bool offsetTime = false, bool sameOrdinalNewAttempt = false, byte[]? requestBody = null,
        byte[]? responseBody = null, bool opaque = false, bool emptyResponse = false,
        string promptText = Prompt, long cache = 0, string metricValue = "0",
        bool unknownMetric = false, string? customTag = null)
    {
        var started = offsetTime ? At.ToOffset(TimeSpan.FromHours(2)) : At;
        var done = started.AddSeconds(1);
        var attempt = 1000 + seed * 10 + ordinal + (sameOrdinalNewAttempt ? 4 : 0);
        ProxyCaptureTag[] tags =
        [
            new(Key(seed * 10 + 100), 0, customTag ?? "synthetic", "Synthetic label"),
            new(Key(seed * 10 + 101), 1, "fixture", "Fixture label"),
        ];
        ProxyCaptureMetric[] metrics =
        [
            new(Key(attempt * 10), 0, "Response", unknownMetric ? "nonexistent_fixture_metric" : "cache_read_tokens",
                metricValue, "usage.cache", true, done),
            new(Key(attempt * 10 + 1), 1, "Response", "response_bytes", "4", null, false, done),
        ];
        var requestBytes = requestBody ?? (byte[])Body.Clone();
        var responseBytes = emptyResponse ? Array.Empty<byte>() : responseBody ?? (byte[])Response.Clone();
        return new ProxyCaptureUnit(
            new ProxyCaptureExchange(Key(seed), Key(300 + (alternateKey ?? seed)), "codex", "fixture-harness",
                "openai", "fixture-model", "fixture-v", "medium", "fixture-conversation", "fixture-session",
                $"fixture-{seed}", "Conversation", "fixture-policy-v1", started, started, Key(250), Key(251)),
            new ProxyCaptureAttempt(Key(attempt), ordinal, "Completed", 200, started, done, 4L, 1L),
            new ProxyCapturePrompt(promptText, "SanitizerV1.Clean", started),
            reverse ? tags.Reverse().ToArray() : tags,
            new ProxyCaptureRequest(
                new ProxyCapturePayload("Http2", "{\"accept\":\"application/json\"}", "application/json",
                    "identity", "HttpEntityBytes", requestBytes, requestBytes.LongLength, "Stored", null, started),
                "POST", "https", "fixture.invalid", "/responses"),
            new ProxyCaptureResponse(
                opaque
                    ? new ProxyCapturePayload("WebSocketHttp2", null, null, null, null, null, null, "Opaque", "OpaqueTransport", done)
                    : new ProxyCapturePayload("Http2", null, "application/json", "identity",
                        "HttpEntityBytes", responseBytes, responseBytes.LongLength, "Stored", null, done),
                200, "fixture-response"),
            new ProxyCaptureUsage(0L, null, cache, "Partial", "PartialUsage", true, done),
            reverse ? metrics.Reverse().ToArray() : metrics);
    }

    private static Guid Key(int value) => Guid.Parse($"10000000-0000-0000-0000-{value:D12}");
}
#endif
