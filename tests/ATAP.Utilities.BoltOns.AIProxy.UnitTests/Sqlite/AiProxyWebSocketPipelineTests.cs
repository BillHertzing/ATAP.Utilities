#if AIPROXY_SQLITE_PINNED && AIPROXY_INTERNALS_VISIBLE
using System;
using System.Buffers.Binary;
using System.Collections.Generic;
using System.Data.Common;
using System.IO;
using System.Linq;
using System.Security.Cryptography;
using System.Text;
using System.Text.Json;
using System.Threading;
using System.Threading.Channels;
using System.Threading.Tasks;
using ATAP.Utilities.BoltOnFoundation;
using Microsoft.Data.Sqlite;
using Microsoft.Extensions.Logging.Abstractions;
using ATAP.Utilities.BoltOns.AIProxy.UnitTests.TestSupport;
using Xunit;
using static ATAP.Utilities.BoltOns.AIProxy.UnitTests.Sqlite.SqliteScratch;

namespace ATAP.Utilities.BoltOns.AIProxy.UnitTests.Sqlite;

/// <summary>Actual passive frame reader and exchange attribution, followed by the K01 capture and Core outbox boundary.</summary>
public sealed class AiProxyWebSocketPipelineTests
{
    private static readonly Guid Device = Guid.Parse("10000000-0000-0000-0000-000000000321");
    private static readonly AiProxyCaptureSettings Active = new(Device);
    private static readonly DateTimeOffset Start = new(2026, 12, 1, 0, 0, 0, TimeSpan.Zero);
    private static readonly ProxyRouteMatch Route = new("openai-chatgpt-websocket", "/backend-api/codex/responses", "Conversation");
    private const string FirstPrompt = "lunar basil [REDACTED:secretassignment]";
    private const string SecondPrompt = "grow moon lettuce";
    private const string FirstId = "fixture-provider-first-id";
    private const string AbortedId = "fixture-provider-aborted-id";
    private const string SecondId = "fixture-provider-second-id";
    private const string RawResponse = "fixture-raw-provider-output";

    [Fact]
    public async Task FragmentedSocketTurns_WithControlsCancelledTurnAndDuplicateTerminal_ProduceTwoPrivateCanonicalUploads()
    {
        var channel = Channel.CreateUnbounded<ProxyObservedConversation>();
        var socket = new SocketFixture(observation => Assert.True(channel.Writer.TryWrite(observation)));
        var path = await DevelopmentAiProxyK01Tests.CreateStoreAsync();
        var factory = new StoreFactory(path);
        var validation = await AiProxyK01StoreValidator.ValidateAsync(factory,
            Development.DevActivationFixture.Development, CancellationToken.None);
        var clock = new FixtureClock(Start.AddSeconds(30));
        var consumer = new AiProxyCaptureConsumer(channel.Reader, factory, Active, TestConsent.Yes, NullLogger.Instance, clock,
            validateStore: validation.ValidateCaptureConnectionAsync);

        // Provider session setup and an unrelated control interleaved with a truly fragmented client message.
        socket.Text("""{"type":"session.update","session":{"metadata":"fixture-session-control"}}""", true, Start);
        socket.Text("""{"type":"session.created","session":{"id":"fixture-provider-session"}}""", false, Start);
        socket.Text(Request("lunar basil password=FixtureOnly123"), true, Start.AddSeconds(1), fragmented: true);
        string firstCreated = Created(FirstId);
        string firstDelta = Delta(FirstId);
        string firstTerminal = Completed(FirstId, 13, 7, 3, 2);
        socket.Text(firstCreated, false, Start.AddSeconds(2));
        socket.Text("""{"type":"rate_limits.updated","rate_limits":[]}""", false, Start.AddSeconds(2));
        socket.Text(firstDelta, false, Start.AddSeconds(3), fragmented: true);
        socket.Text(firstTerminal, false, Start.AddSeconds(4), fragmented: true);
        socket.Text(firstTerminal, false, Start.AddSeconds(5)); // retransmitted terminal must not create another item

        socket.Text(Request("fixture-aborted-prompt"), true, Start.AddSeconds(6));
        socket.Text(Created(AbortedId), false, Start.AddSeconds(7));
        socket.Text(JsonSerializer.Serialize(new { type = "response.cancel", response_id = AbortedId }), true, Start.AddSeconds(8));
        socket.Text(JsonSerializer.Serialize(new { type = "response.cancelled", response = new { id = AbortedId } }), false, Start.AddSeconds(9));

        socket.Text(Request(SecondPrompt), true, Start.AddSeconds(10), fragmented: true);
        // A late terminal from the cancelled turn cannot attach to this new request.
        socket.Text(Completed(AbortedId, 99, 99, 0, 0), false, Start.AddSeconds(11));
        string secondCreated = Created(SecondId);
        string secondDelta = Delta(SecondId);
        string secondTerminal = Completed(SecondId, 31, 11, 5, 4);
        socket.Text(secondCreated, false, Start.AddSeconds(12));
        socket.Text("""{"type":"session.updated","session":{}}""", false, Start.AddSeconds(12));
        socket.Text(secondDelta, false, Start.AddSeconds(13), fragmented: true);
        socket.Text(secondTerminal, false, Start.AddSeconds(14));
        socket.Text(secondTerminal, false, Start.AddSeconds(15));
        channel.Writer.Complete();

        Assert.Equal(2, socket.Published);
        Assert.True(socket.IgnoredControls >= 6);
        Assert.Equal(1, socket.Aborted);
        await consumer.RunAsync(CancellationToken.None);
        Assert.Equal(2, consumer.Captured);
        Assert.Equal(0, consumer.Failed);

        await using var db = (SqliteConnection)await factory.OpenAsync(CancellationToken.None);
        Assert.Equal(2L, Scalar(db, "SELECT count(*) FROM AISupervisorExchange"));
        Assert.Equal(2L, Scalar(db, "SELECT count(*) FROM AISupervisorAttempt"));
        Assert.Equal(2L, Scalar(db, "SELECT count(*) FROM AISupervisorPrompt"));
        Assert.Equal(2L, Scalar(db, "SELECT count(*) FROM AISupervisorUsage WHERE AvailabilityCode='Complete' AND ProviderReported=1"));
        Assert.Equal(2L, Scalar(db, "SELECT count(*) FROM AISupervisorUpload WHERE StateCode='NotEnqueued'"));
        Assert.Equal(0L, Scalar(db, "SELECT count(*) FROM AISupervisorRequest WHERE BodyBytes IS NOT NULL OR HeaderMetadataJson IS NOT NULL"));
        Assert.Equal(0L, Scalar(db, "SELECT count(*) FROM AISupervisorResponse WHERE BodyBytes IS NOT NULL OR HeaderMetadataJson IS NOT NULL OR ProviderRequestId IS NOT NULL"));
        Assert.Equal(2L, Scalar(db, "SELECT count(*) FROM AISupervisorRequest WHERE ProtocolCode='WebSocketHttp2' AND CaptureStatusCode='PolicyOmitted'"));
        Assert.Equal(0L, Scalar(db, "SELECT count(*) FROM AISupervisorPrompt WHERE SanitizedPrompt LIKE '%FixtureOnly123%' OR SanitizedPrompt LIKE '%fixture-aborted%'"));
        Assert.Equal(0L, Scalar(db, "SELECT count(*) FROM AISupervisorExchange WHERE ConversationId IS NOT NULL OR SessionId IS NOT NULL"));

        // The real relay builds the same canonical upload as the Commander contract; only Core's outbox is replaced.
        var outbox = new RecordingOutbox();
        var relay = new AiProxyOutboxRelay(factory, outbox, Active, TestConsent.Yes, NullLogger.Instance, clock);
        await relay.ReconcileAsync(CancellationToken.None);
        await relay.ReconcileAsync(CancellationToken.None); // stable state, no second enqueue
        Assert.Equal(2, outbox.Batches.Count);
        Assert.Equal(2, outbox.Batches.Select(batch => batch.IdempotencyKey).Distinct().Count());
        Assert.Equal(2L, Scalar(db, "SELECT count(*) FROM AISupervisorUpload WHERE StateCode='Pending' AND length(PayloadSha256)=32"));

        var byPrompt = new Dictionary<string, BoltOnUploadBatch>(StringComparer.Ordinal);
        foreach (var batch in outbox.Batches)
        {
            Assert.Equal("AISupervisorExchange", batch.StreamCode);
            Assert.Equal(1, batch.PayloadSchemaVersion);
            Assert.Equal(SHA256.HashData(batch.Payload.Span), batch.PayloadSha256.ToArray());
            var canonical = await AiProxyUploadPayload.BuildAsync(db, batch.RowId, CancellationToken.None);
            Assert.Equal(canonical.Payload, batch.Payload.ToArray());
            Assert.Equal(canonical.IdempotencyKey, batch.IdempotencyKey);
            using var json = JsonDocument.Parse(batch.Payload);
            string prompt = json.RootElement.GetProperty("prompt").GetProperty("sanitizedPrompt").GetString()!;
            byPrompt.Add(prompt, batch);
            string wire = Encoding.UTF8.GetString(batch.Payload.Span);
            foreach (string canary in new[] { FirstId, SecondId, AbortedId, RawResponse, "FixtureOnly123",
                         "fixture-provider-session", "fixture-aborted-prompt", "fixture-private-header", "fixture-private-conversation" })
            {
                Assert.DoesNotContain(canary, wire, StringComparison.Ordinal);
            }
            Assert.False(json.RootElement.TryGetProperty("headers", out _));
            Assert.False(json.RootElement.TryGetProperty("rawResponse", out _));
        }

        Assert.Equal(new[] { SecondPrompt, FirstPrompt }, byPrompt.Keys.Order(StringComparer.Ordinal));
        AssertPayload(byPrompt[FirstPrompt], FirstPrompt, AiProxyPromptSanitizer.Redacted,
            Start.AddSeconds(1), Start.AddSeconds(4), 13, 7, 3, 2,
            ByteCount(firstCreated, firstDelta, firstTerminal), clock.GetUtcNow());
        AssertPayload(byPrompt[SecondPrompt], SecondPrompt, AiProxyPromptSanitizer.Clean,
            Start.AddSeconds(10), Start.AddSeconds(14), 31, 11, 5, 4,
            ByteCount(secondCreated, secondDelta, secondTerminal), clock.GetUtcNow());
    }

    [Fact]
    public void FragmentedSocketTerminal_WithDifferentIdentity_RefusesWithoutPublishing()
    {
        var published = new List<ProxyObservedConversation>();
        var socket = new SocketFixture(published.Add);
        socket.Text(Request("fixture-ambiguous-prompt"), true, Start, fragmented: true);
        socket.Text(Created(FirstId), false, Start.AddSeconds(1));

        var error = Assert.Throws<AiProxyWebSocketMessageException>(() =>
            socket.Text(Completed(SecondId, 11, 7, 2, 1), false, Start.AddSeconds(2), fragmented: true));

        Assert.Equal(AiProxyWebSocketRejection.ForeignIdentity, error.Reason);
        Assert.Empty(published);
        Assert.Equal(0, socket.Published);
    }

    [Fact]
    public async Task FragmentedSocketPrewarmAndDiscardedBoundTurn_OnlyLaterGenerationReachesStoreAndOutbox()
    {
        var channel = Channel.CreateUnbounded<ProxyObservedConversation>();
        var socket = new SocketFixture(observation => Assert.True(channel.Writer.TryWrite(observation)));
        var path = await DevelopmentAiProxyK01Tests.CreateStoreAsync();
        var factory = new StoreFactory(path);
        var validation = await AiProxyK01StoreValidator.ValidateAsync(factory,
            Development.DevActivationFixture.Development, CancellationToken.None);
        var clock = new FixtureClock(Start.AddSeconds(30));
        var consumer = new AiProxyCaptureConsumer(channel.Reader, factory, Active, TestConsent.Yes, NullLogger.Instance, clock,
            validateStore: validation.ValidateCaptureConnectionAsync);

        socket.Text("""{"type":"response.create","generate":false,"input":"fixture-warm-private"}""", true, Start, fragmented: true);
        socket.Text("""{"type":"response.metadata","metadata":{"private":"fixture-metadata-private"}}""", false, Start);
        socket.Text(Completed("fixture-warm-id", 99, 0, 0, 0), false, Start.AddSeconds(1), fragmented: true);
        socket.Text(Request("fixture-discard-private"), true, Start.AddSeconds(2), fragmented: true);
        socket.Text(Created(FirstId), false, Start.AddSeconds(3));
        socket.Text(JsonSerializer.Serialize(new { type = "response.unrecognized", response_id = FirstId, private_data = "fixture-rejected-private" }), false, Start.AddSeconds(4));
        socket.Text(Completed(FirstId, 90, 90, 0, 0), false, Start.AddSeconds(5));
        socket.Text(Request(SecondPrompt), true, Start.AddSeconds(6), fragmented: true);
        socket.Text(Created(SecondId), false, Start.AddSeconds(7));
        socket.Text("""{"type":"responsesapi.websocket_timing","timing_metrics":{"private":"fixture-timing-private"}}""", false, Start.AddSeconds(7));
        socket.Text(Delta(SecondId), false, Start.AddSeconds(8), fragmented: true);
        socket.Text(Completed(SecondId, 31, 11, 5, 4), false, Start.AddSeconds(9), fragmented: true);
        channel.Writer.Complete();

        Assert.Equal(1, socket.Published);
        await consumer.RunAsync(CancellationToken.None);
        Assert.Equal(1, consumer.Captured);
        Assert.Equal(0, consumer.Failed);
        await using var db = (SqliteConnection)await factory.OpenAsync(CancellationToken.None);
        Assert.Equal(1L, Scalar(db, "SELECT count(*) FROM AISupervisorExchange"));
        Assert.Equal(1L, Scalar(db, "SELECT count(*) FROM AISupervisorPrompt"));
        Assert.Equal(1L, Scalar(db, "SELECT count(*) FROM AISupervisorUsage WHERE AvailabilityCode='Complete' AND ProviderReported=1"));
        Assert.Equal(0L, Scalar(db, "SELECT count(*) FROM AISupervisorRequest WHERE BodyBytes IS NOT NULL OR HeaderMetadataJson IS NOT NULL"));
        Assert.Equal(0L, Scalar(db, "SELECT count(*) FROM AISupervisorResponse WHERE BodyBytes IS NOT NULL OR HeaderMetadataJson IS NOT NULL OR ProviderRequestId IS NOT NULL"));

        var outbox = new RecordingOutbox();
        var relay = new AiProxyOutboxRelay(factory, outbox, Active, TestConsent.Yes, NullLogger.Instance, clock);
        await relay.ReconcileAsync(CancellationToken.None);
        await relay.ReconcileAsync(CancellationToken.None);
        var batch = Assert.Single(outbox.Batches);
        using var json = JsonDocument.Parse(batch.Payload);
        Assert.Equal(SecondPrompt, json.RootElement.GetProperty("prompt").GetProperty("sanitizedPrompt").GetString());
        var attempt = Assert.Single(json.RootElement.GetProperty("attempts").EnumerateArray());
        var usage = attempt.GetProperty("usage");
        Assert.Equal(31L, usage.GetProperty("requestTokens").GetInt64());
        Assert.Equal(11L, usage.GetProperty("responseTokens").GetInt64());
        string wire = Encoding.UTF8.GetString(batch.Payload.Span);
        foreach (string canary in new[] { "fixture-warm-private", "fixture-warm-id", "fixture-metadata-private",
                     "fixture-discard-private", "fixture-rejected-private", "fixture-timing-private", FirstId, SecondId, RawResponse })
        {
            Assert.DoesNotContain(canary, wire, StringComparison.Ordinal);
        }
    }

    [Fact]
    public async Task SkippedLargeRequest_StoresAndUploadsItsTokensAndStoresTheReason_ThenTheNextTurnIsComplete()
    {
        var channel = Channel.CreateUnbounded<ProxyObservedConversation>();
        var socket = new SocketFixture(observation => Assert.True(channel.Writer.TryWrite(observation)));
        var path = await DevelopmentAiProxyK01Tests.CreateStoreAsync();
        var factory = new StoreFactory(path);
        var validation = await AiProxyK01StoreValidator.ValidateAsync(factory,
            Development.DevActivationFixture.Development, CancellationToken.None);
        var clock = new FixtureClock(Start.AddSeconds(30));
        var consumer = new AiProxyCaptureConsumer(channel.Reader, factory, Active, TestConsent.Yes, NullLogger.Instance, clock,
            validateStore: validation.ValidateCaptureConnectionAsync);

        string large = Request("fixture-large-private " + new string('x', 20_000));
        socket.Text(large, true, Start, fragmented: true);
        socket.Text(Created(FirstId), false, Start.AddSeconds(1));
        socket.Text(Delta(FirstId), false, Start.AddSeconds(2), fragmented: true);
        socket.Text(Completed(FirstId, 13, 7, 3, 2), false, Start.AddSeconds(3));
        socket.Text(Request(SecondPrompt), true, Start.AddSeconds(4));
        socket.Text(Created(SecondId), false, Start.AddSeconds(5));
        socket.Text(Delta(SecondId), false, Start.AddSeconds(6));
        socket.Text(Completed(SecondId, 31, 11, 5, 4), false, Start.AddSeconds(7));
        channel.Writer.Complete();
        await consumer.RunAsync(CancellationToken.None);
        Assert.Equal(2, consumer.Captured);
        Assert.Equal(0, consumer.Failed);

        await using var db = (SqliteConnection)await factory.OpenAsync(CancellationToken.None);
        Assert.Equal(1L, Scalar(db, "SELECT count(*) FROM AISupervisorPrompt"));
        Assert.Equal(1L, Scalar(db, "SELECT count(*) FROM AISupervisorRequest WHERE CaptureStatusCode='TooLarge' " +
            $"AND CaptureReasonCode='OverCaptureLimit' AND BodyBytes IS NULL AND ObservedByteCount={ByteCount(large)}"));
        Assert.Equal(1L, Scalar(db, "SELECT count(*) FROM AISupervisorUsage u JOIN AISupervisorRequest r ON r.AttemptId=u.AttemptId " +
            "WHERE r.CaptureStatusCode='TooLarge' AND u.AvailabilityCode='Complete' AND u.RequestTokens=13 AND u.ResponseTokens=7"));

        var outbox = new RecordingOutbox();
        await new AiProxyOutboxRelay(factory, outbox, Active, TestConsent.Yes, NullLogger.Instance, clock)
            .ReconcileAsync(CancellationToken.None);
        Assert.Equal(2, outbox.Batches.Count);
        var skipped = Assert.Single(outbox.Batches, batch => Prompt(batch).ValueKind == JsonValueKind.Null);
        using var json = JsonDocument.Parse(skipped.Payload);
        var usage = Assert.Single(json.RootElement.GetProperty("attempts").EnumerateArray()).GetProperty("usage");
        Assert.Equal(13L, usage.GetProperty("requestTokens").GetInt64());
        Assert.Equal(7L, usage.GetProperty("responseTokens").GetInt64());
        Assert.All(outbox.Batches, batch =>
            Assert.DoesNotContain("fixture-large-private", Encoding.UTF8.GetString(batch.Payload.Span), StringComparison.Ordinal));

        static JsonElement Prompt(BoltOnUploadBatch batch)
        {
            using var document = JsonDocument.Parse(batch.Payload);
            return document.RootElement.GetProperty("prompt").Clone();
        }
    }

    private static void AssertPayload(BoltOnUploadBatch batch, string prompt, string classification,
        DateTimeOffset started, DateTimeOffset completed, long requestTokens, long responseTokens,
        long cacheTokens, long reasoningTokens, long responseBytes, DateTimeOffset recorded)
    {
        using var document = JsonDocument.Parse(batch.Payload);
        JsonElement root = document.RootElement;
        Assert.Equal(batch.RowId, root.GetProperty("exchangeId").GetGuid());
        Assert.Equal(batch.IdempotencyKey, root.GetProperty("idempotencyKey").GetGuid());
        Assert.Equal(Device, root.GetProperty("deviceInstallationId").GetGuid());
        Assert.Equal("codex", root.GetProperty("harness").GetString());
        Assert.Equal(Route.Provider, root.GetProperty("provider").GetString());
        Assert.Equal("Conversation:/backend-api/codex/responses", root.GetProperty("endpointClassification").GetString());
        Assert.Equal(AiProxyCaptureSettings.CurrentConsentVersion, root.GetProperty("consentVersion").GetString());
        Assert.Equal(started, root.GetProperty("startedAtUtc").GetDateTimeOffset());
        Assert.Equal(recorded, root.GetProperty("recordedAtUtc").GetDateTimeOffset());
        Assert.Equal(JsonValueKind.Null, root.GetProperty("conversationId").ValueKind);
        Assert.Equal(JsonValueKind.Null, root.GetProperty("sessionId").ValueKind);
        Assert.Empty(root.GetProperty("tags").EnumerateArray());
        JsonElement persistedPrompt = root.GetProperty("prompt");
        Assert.Equal(prompt, persistedPrompt.GetProperty("sanitizedPrompt").GetString());
        Assert.Equal(classification, persistedPrompt.GetProperty("classificationCode").GetString());
        Assert.Equal(Convert.ToHexString(SHA256.HashData(Encoding.UTF8.GetBytes(prompt))).ToLowerInvariant(),
            persistedPrompt.GetProperty("promptHash").GetString());

        JsonElement attempt = Assert.Single(root.GetProperty("attempts").EnumerateArray());
        Assert.Equal(0, attempt.GetProperty("attemptOrdinal").GetInt32());
        Assert.Equal("Completed", attempt.GetProperty("outcomeCode").GetString());
        Assert.Equal(200, attempt.GetProperty("providerStatusCode").GetInt32());
        Assert.Equal(started, attempt.GetProperty("startedAtUtc").GetDateTimeOffset());
        Assert.Equal(completed, attempt.GetProperty("completedAtUtc").GetDateTimeOffset());
        Assert.Equal(responseBytes, attempt.GetProperty("responseByteCount").GetInt64());
        Assert.Equal(3L, attempt.GetProperty("responseChunkCount").GetInt64());
        JsonElement usage = attempt.GetProperty("usage");
        Assert.Equal(requestTokens, usage.GetProperty("requestTokens").GetInt64());
        Assert.Equal(responseTokens, usage.GetProperty("responseTokens").GetInt64());
        Assert.Equal(cacheTokens, usage.GetProperty("cacheTokens").GetInt64());
        Assert.Equal("Complete", usage.GetProperty("availabilityCode").GetString());
        Assert.Equal(JsonValueKind.Null, usage.GetProperty("availabilityReason").ValueKind);
        Assert.True(usage.GetProperty("providerReported").GetBoolean());
        var metrics = attempt.GetProperty("metrics").EnumerateArray().ToDictionary(
            metric => metric.GetProperty("metricCode").GetString()!,
            metric => long.Parse(metric.GetProperty("numericValue").GetString()!, System.Globalization.CultureInfo.InvariantCulture),
            StringComparer.Ordinal);
        Assert.Equal(cacheTokens, metrics["cache_read_tokens"]);
        Assert.Equal(reasoningTokens, metrics["reasoning_tokens"]);
        Assert.Equal(requestTokens + responseTokens, metrics["total_tokens"]);
    }

    private static string Request(string prompt) =>
        JsonSerializer.Serialize(new
        {
            type = "response.create",
            response = new
            {
                model = "fixture-model",
                input = new[] { new { role = "user", content = new[] { new { type = "input_text", text = prompt } } } },
                conversation_id = "fixture-private-conversation",
                metadata = new { authorization = "fixture-private-header" },
            },
        });

    private static string Created(string id) =>
        JsonSerializer.Serialize(new { type = "response.created", response = new { id, status = "in_progress" } });

    private static string Delta(string id) =>
        JsonSerializer.Serialize(new { type = "response.output_text.delta", response_id = id, delta = RawResponse });

    private static string Completed(string id, int input, int output, int cached, int reasoning) =>
        JsonSerializer.Serialize(new
        {
            type = "response.completed",
            response = new
            {
                id,
                status = "completed",
                usage = new
                {
                    input_tokens = input,
                    input_tokens_details = new { cached_tokens = cached },
                    output_tokens = output,
                    output_tokens_details = new { reasoning_tokens = reasoning },
                    total_tokens = input + output,
                },
            },
        });

    private static long ByteCount(params string[] messages) => messages.Sum(message => (long)Encoding.UTF8.GetByteCount(message));

    private sealed class SocketFixture(Action<ProxyObservedConversation> publish)
    {
        private readonly AiProxyWebSocketReader send = new(16_384, clientToServer: true, compression: false);
        private readonly AiProxyWebSocketReader receive = new(16_384, clientToServer: false, compression: false);
        private readonly AiProxyWebSocketExchange exchange = new(16_384);
        internal int Published { get; private set; }
        internal int IgnoredControls { get; private set; }
        internal int Aborted { get; private set; }

        internal void Text(string text, bool outgoing, DateTimeOffset now, bool fragmented = false)
        {
            byte[] bytes = Encoding.UTF8.GetBytes(text);
            if (!fragmented)
            {
                Feed(Frame(bytes, outgoing, 1, final: true), outgoing, now);
                return;
            }

            int split = bytes.Length / 2;
            Feed(Frame(bytes.AsSpan(0, split), outgoing, 1, final: false), outgoing, now);
            Feed(Frame([42], outgoing, 9, final: true), outgoing, now); // interleaved RFC 6455 Ping
            Feed(Frame(bytes.AsSpan(split), outgoing, 0, final: true), outgoing, now);
        }

        private void Feed(byte[] frame, bool outgoing, DateTimeOffset now)
        {
            var reader = outgoing ? send : receive;
            // Split the frame header, mask and body across artificial transport callbacks.
            for (int offset = 0; offset < frame.Length;)
            {
                int count = Math.Min((offset % 7) + 1, frame.Length - offset);
                reader.Accept(frame.AsSpan(offset, count), message => Observe(exchange.Accept(message, outgoing, now)),
                    length => Observe(exchange.AcceptOversize(length, outgoing, now)));
                offset += count;

                void Observe(AiProxyWebSocketExchangeStep step)
                {
                    if (step.Diagnostic == AiProxyCaptureEvent.ControlIgnored) IgnoredControls++;
                    if (step.Diagnostic == AiProxyCaptureEvent.ExchangeAborted) Aborted++;
                    if (step.Completion is { } completion)
                    {
                        publish(AiProxyCaptureObserver.CreateSocketObservation("codex", Route,
                            "WebSocketHttp2", 200, completion, now));
                        Published++;
                    }
                }
            }
        }

        private static byte[] Frame(ReadOnlySpan<byte> payload, bool masked, byte opcode, bool final)
        {
            int extension = payload.Length >= 126 ? 2 : 0;
            int header = 2 + extension + (masked ? 4 : 0);
            byte[] frame = new byte[header + payload.Length];
            frame[0] = (byte)(opcode | (final ? 0x80 : 0));
            frame[1] = (byte)((masked ? 0x80 : 0) | (extension == 0 ? payload.Length : 126));
            if (extension != 0) BinaryPrimitives.WriteUInt16BigEndian(frame.AsSpan(2, 2), checked((ushort)payload.Length));
            ReadOnlySpan<byte> mask = [0x12, 0x34, 0x56, 0x78];
            if (masked) mask.CopyTo(frame.AsSpan(header - 4, 4));
            for (int index = 0; index < payload.Length; index++)
            {
                frame[header + index] = masked ? (byte)(payload[index] ^ mask[index % 4]) : payload[index];
            }
            return frame;
        }
    }

    private sealed class StoreFactory(string path) : IBoltOnHostFileConnectionFactory
    {
        public async ValueTask<DbConnection> OpenAsync(CancellationToken cancellationToken)
        {
            var connection = new SqliteConnection(new SqliteConnectionStringBuilder
            {
                DataSource = path,
                Mode = SqliteOpenMode.ReadWrite,
                Pooling = false,
                ForeignKeys = true,
            }.ConnectionString);
            try
            {
                await connection.OpenAsync(cancellationToken);
                return connection;
            }
            catch
            {
                await connection.DisposeAsync();
                throw;
            }
        }
    }

    private sealed class FixtureClock(DateTimeOffset now) : TimeProvider
    {
        public override DateTimeOffset GetUtcNow() => now;
    }

    private sealed class RecordingOutbox : IBoltOnUploadOutbox
    {
        internal List<BoltOnUploadBatch> Batches { get; } = [];

        public ValueTask<BoltOnUploadEnqueueResult> EnqueueAsync(BoltOnUploadBatch batch, CancellationToken token)
        {
            Assert.DoesNotContain(Batches, prior => prior.IdempotencyKey == batch.IdempotencyKey);
            Batches.Add(batch);
            return new(new BoltOnUploadEnqueueResult(BoltOnUploadEnqueueOutcome.Accepted, null, null));
        }

        public ValueTask<IReadOnlyList<BoltOnUploadStatus>> GetStatusAsync(IReadOnlyList<Guid> keys, CancellationToken token) =>
            new(keys.Select(key => new BoltOnUploadStatus(key, BoltOnUploadState.Pending, 0, null, null, null, null)).ToArray());

        public ValueTask<IReadOnlyList<BoltOnUploadStatus>> ReleaseAsync(IReadOnlyList<Guid> keys, CancellationToken token) =>
            throw new InvalidOperationException("No Commander acknowledgement is simulated.");
    }
}
#endif
