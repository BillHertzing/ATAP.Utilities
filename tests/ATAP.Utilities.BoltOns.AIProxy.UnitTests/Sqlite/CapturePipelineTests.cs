#if AIPROXY_SQLITE_PINNED && AIPROXY_INTERNALS_VISIBLE
using System;
using System.Collections.Generic;
using System.Data.Common;
using System.IO;
using System.Linq;
using System.Text;
using System.Text.Json;
using System.Threading;
using System.Threading.Channels;
using System.Threading.Tasks;
using ATAP.Utilities.BoltOnFoundation;
using FluentAssertions;
using Microsoft.Data.Sqlite;
using Microsoft.Extensions.Logging.Abstractions;
using Xunit;
using static ATAP.Utilities.BoltOns.AIProxy.UnitTests.Sqlite.SqliteScratch;

namespace ATAP.Utilities.BoltOns.AIProxy.UnitTests.Sqlite;

/// <summary>The capture gate, the observation-to-unit mapping and the consumer, against a temporary version-3 store.</summary>
public sealed class CapturePipelineTests : IDisposable
{
    private static readonly Guid Device = Guid.Parse("10000000-0000-0000-0000-000000000250");
    private static readonly AiProxyCaptureSettings Active = new(true, AiProxyCaptureSettings.CurrentConsentVersion, Device, true);
    private static readonly DateTimeOffset Start = DateTimeOffset.Parse("2026-11-29T01:00:00Z");

    private readonly SqliteScratch scratch = new();

    public void Dispose() => scratch.Dispose();

    [Theory]
    [InlineData(false, "AIProxyCapture.v2", true, "CaptureDisabled")]
    [InlineData(true, null, true, "ConsentVersionMismatch")]
    [InlineData(true, "AIProxyCapture.v0", true, "ConsentVersionMismatch")]
    [InlineData(true, "aiproxycapture.v2", true, "ConsentVersionMismatch")]
    [InlineData(true, "AIProxyCapture.v2", false, "DeviceInstallationUnavailable")]
    [InlineData(true, "AIProxyCapture.v2", true, null)]
    public void Settings_CaptureRunsOnlyWhenEnabledWithTheCurrentConsentVersionAndADevice(
        bool enabled, string? consent, bool device, string? reason)
    {
        var settings = new AiProxyCaptureSettings(enabled, consent, device ? Device : Guid.Empty, true);

        settings.InactiveReason.Should().Be(reason);
        settings.IsActive.Should().Be(reason is null);
        AiProxyCaptureSettings.Disabled.IsActive.Should().BeFalse("capture is off by default");
    }

    [Fact]
    public void Map_HttpConversation_SanitizesTheLastTurnAndOmitsBodies()
    {
        var unit = AiProxyCaptureMapper.Map(Http(), Active, Start.AddSeconds(5));

        unit.Exchange.Harness.Should().Be("claude-code");
        unit.Exchange.Provider.Should().Be("anthropic");
        unit.Exchange.Model.Should().BeNull("provider body text is not stored as metadata");
        unit.Exchange.EndpointClassification.Should().Be("Conversation:/v1/messages");
        unit.Exchange.ConsentVersion.Should().Be("AIProxyCapture.v2", "every row records the terms it was captured under");
        unit.Exchange.DeviceInstallationId.Should().Be(Device);
        unit.Exchange.SourceDeviceDatabaseFileId.Should().BeNull();
        unit.Prompt!.SanitizedPrompt.Should().Be("deploy with [REDACTED:secretassignment]");
        unit.Prompt.ClassificationCode.Should().Be(AiProxyPromptSanitizer.Redacted);
        unit.Request!.Payload.CaptureStatusCode.Should().Be("PolicyOmitted");
        unit.Request.Payload.BodyBytes.Should().BeNull();
        unit.Response!.Payload.BodyBytes.Should().BeNull();
        unit.Request.Payload.HeaderMetadataJson.Should().BeNull("no headers are stored");
        unit.Attempt.ProviderStatusCode.Should().Be(200);
        unit.Attempt.AttemptId.Should().NotBeEmpty();
        unit.Attempt.Ordinal.Should().Be(0);
        unit.Tags.Should().BeEmpty();
        unit.Usage.AvailabilityCode.Should().Be("Complete");
        unit.Metrics.Should().ContainSingle(metric => metric.MetricCode == "total_tokens");
    }

    [Fact]
    public void Map_TooLargeBodies_StoreNoBytesAndGiveAReason()
    {
        var observed = Http() with
        {
            Request = new ProxyObservedBody("TooLarge", 2_000_000, []),
            Response = new ProxyObservedBody("Incomplete", 10, []),
            Usage = null,
        };

        var unit = AiProxyCaptureMapper.Map(observed, Active, Start.AddSeconds(5));

        unit.Prompt.Should().BeNull("no stored request means no prompt row");
        unit.Request!.Payload.BodyBytes.Should().BeNull();
        unit.Request.Payload.CaptureReasonCode.Should().Be("TooLarge");
        unit.Response!.Payload.CaptureStatusCode.Should().Be("Incomplete");
        unit.Usage.AvailabilityCode.Should().Be("Missing");
        unit.Usage.AvailabilityReason.Should().Be("UsageUnavailable");
    }

    [Fact]
    public void Map_Inactive_IsRefused()
    {
        var map = () => AiProxyCaptureMapper.Map(Http(), AiProxyCaptureSettings.Disabled, Start);

        map.Should().Throw<InvalidOperationException>();
    }

    [Fact]
    public async Task Consumer_WritesEachObservationWithItsUploadRow()
    {
        var factory = new ScratchFactory(scratch, "Pipeline.sqlite");
        var channel = Channel.CreateUnbounded<ProxyObservedConversation>();
        var consumer = new AiProxyCaptureConsumer(channel.Reader, factory, Active, NullLogger.Instance);
        await channel.Writer.WriteAsync(Http());
        await channel.Writer.WriteAsync(WebSocket());
        channel.Writer.Complete();

        await consumer.RunAsync(CancellationToken.None);

        consumer.Captured.Should().Be(2);
        consumer.Failed.Should().Be(0);
        using var db = scratch.Open("Pipeline.sqlite");
        Scalar(db, "SELECT count(*) FROM AISupervisorExchange").Should().Be(2L);
        Scalar(db, "SELECT count(*) FROM AISupervisorUpload WHERE StateCode='NotEnqueued'").Should().Be(2L);
        Scalar(db, "SELECT count(*) FROM AISupervisorRequest WHERE ProtocolCode='WebSocketHttp2' AND CaptureStatusCode='PolicyOmitted' AND BodyBytes IS NULL").Should().Be(1L);
        Scalar(db, "SELECT count(*) FROM AISupervisorResponse WHERE ProviderRequestId IS NOT NULL OR BodyBytes IS NOT NULL").Should().Be(0L);
        Scalar(db, "SELECT count(*) FROM AISupervisorPrompt WHERE SanitizedPrompt LIKE '%Password%'").Should().Be(0L);
    }

    [Theory]
    [InlineData(4, 0)]
    [InlineData(5, 1)]
    public async Task Consumer_ReleaseMigrations_EnableCaptureAndCanonicalUpload(int scriptCount, int expectedCaptures)
    {
        string[] metricCodes =
        [
            "cache_read_tokens", "cache_write_tokens", "reasoning_tokens", "response_bytes", "response_chunks",
            "tool_tokens", "input_tokens", "total_tokens", "cache_write_5m_tokens", "cache_write_1h_tokens",
            "cache_write_30m_tokens", "cache_write_12h_tokens",
        ];
        var release = AiProxyK01StoreValidator.ReadPinnedScripts();
        var scripts = release[..scriptCount];
        var path = await DevelopmentAiProxyK01Tests.CreateStoreAsync(scripts);
        var factory = new ReleaseStoreFactory(path);
        var tier = Development.DevActivationFixture.Development;
        var validatedStore = await AiProxyK01StoreValidator.ValidateAsync(factory, tier, scripts, CancellationToken.None);
        var observation = Http();
        var metrics = metricCodes.Select((code, index) => new ProxyUsageMetric(code, index + 1, code)).ToArray();
        observation = observation with { Usage = observation.Usage! with { Metrics = metrics } };
        var channel = Channel.CreateUnbounded<ProxyObservedConversation>();
        var consumer = new AiProxyCaptureConsumer(channel.Reader, factory, Active, NullLogger.Instance,
            validateStore: validatedStore.ValidateCaptureConnectionAsync);

        await consumer.CaptureOneAsync(observation, CancellationToken.None);

        Assert.Equal(expectedCaptures, consumer.Captured);
        Assert.Equal(1 - expectedCaptures, consumer.Failed);
        await using var db = (SqliteConnection)await factory.OpenAsync(CancellationToken.None);
        Assert.Equal((long)expectedCaptures, Scalar(db, "SELECT count(*) FROM AISupervisorExchange"));
        Assert.Equal((long)expectedCaptures, Scalar(db, "SELECT count(*) FROM AISupervisorUpload WHERE StateCode='NotEnqueued'"));
        Assert.Equal((long)(expectedCaptures * metricCodes.Length), Scalar(db, "SELECT count(*) FROM AISupervisorMetric"));
        if (expectedCaptures == 0)
            return;

        Assert.Equal((long)metricCodes.Length, Scalar(db, "SELECT count(*) FROM AISupervisorMetricCatalog"));
        Assert.Equal("f037455a-ce98-4d9f-8f30-3d8bcc04f6cc",
            Scalar(db, "SELECT TagNamespaceId FROM AceTagNamespace WHERE NamespaceCode='aisupervisor-classified'"));
        var exchangeId = Guid.Parse(Assert.IsType<string>(Scalar(db, "SELECT ExchangeId FROM AISupervisorExchange")));
        var upload = await AiProxyUploadPayload.BuildAsync(db, exchangeId, CancellationToken.None);

        using var json = JsonDocument.Parse(upload.Payload);
        var exchange = json.RootElement;
        Assert.Equal("AIProxyCapture.v2", exchange.GetProperty("consentVersion").GetString());
        Assert.Equal("deploy with [REDACTED:secretassignment]", exchange.GetProperty("prompt").GetProperty("sanitizedPrompt").GetString());
        Assert.Equal(metricCodes, exchange.GetProperty("attempts")[0].GetProperty("metrics").EnumerateArray()
            .Select(metric => metric.GetProperty("metricCode").GetString()));
    }

    [Theory]
    [InlineData("PRAGMA main.user_version = 3")]
    [InlineData("UPDATE MigrationHistory SET ScriptSha256 = hex(zeroblob(32)) WHERE InstalledRank = 5")]
    public async Task CaptureStore_ChangedK01HeaderOrLineageRefusesBeforeWriting(string mutation)
    {
        var path = await DevelopmentAiProxyK01Tests.CreateStoreAsync();
        var factory = new ReleaseStoreFactory(path);
        var tier = Development.DevActivationFixture.Development;
        var validatedStore = await AiProxyK01StoreValidator.ValidateAsync(factory, tier, CancellationToken.None);
        await using var db = (SqliteConnection)await factory.OpenAsync(CancellationToken.None);
        Exec(db, mutation);
        var capture = AiProxyCaptureMapper.Map(Http(), Active, Start.AddSeconds(5));

        await Assert.ThrowsAsync<InvalidDataException>(() =>
            AiProxyCaptureStore.WriteAsync(db, capture, CancellationToken.None, validatedStore.ValidateCaptureConnectionAsync));

        Assert.Equal(0L, Scalar(db, "SELECT count(*) FROM AISupervisorExchange"));
    }

    [Fact]
    public async Task Consumer_StoreFailure_IsCountedAndDoesNotStopTheLoop()
    {
        var factory = new ScratchFactory(scratch, "Unprovisioned.sqlite", provision: false);
        var channel = Channel.CreateUnbounded<ProxyObservedConversation>();
        var consumer = new AiProxyCaptureConsumer(channel.Reader, factory, Active, NullLogger.Instance);
        await channel.Writer.WriteAsync(Http());
        await channel.Writer.WriteAsync(Http());
        channel.Writer.Complete();

        await consumer.RunAsync(CancellationToken.None);

        consumer.Failed.Should().Be(2, "each failed write is counted and the loop carries on");
        consumer.Captured.Should().Be(0);
    }

    [Theory]
    [InlineData("Authentication")]
    [InlineData("Telemetry")]
    [InlineData("Opaque")]
    public void Map_NonConversation_IsRefused(string trafficClass)
    {
        var observed = Http() with { Route = Http().Route with { TrafficClass = trafficClass } };

        var map = () => AiProxyCaptureMapper.Map(observed, Active, Start);

        map.Should().Throw<InvalidOperationException>();
    }

    private static ProxyObservedConversation Http()
    {
        var request = Encoding.UTF8.GetBytes(
            """{"model":"claude-fixture","system":"sys","messages":[{"role":"user","content":"deploy with Password=Fixture1!"}]}""");
        var response = Encoding.UTF8.GetBytes("""{"id":"msg_fixture","usage":{}}""");
        return new ProxyObservedConversation("claude-code", new ProxyRouteMatch("anthropic", "/v1/messages", "Conversation"),
            "Http2", 200, null, new ProxyObservedBody("Stored", request.Length, [request]),
            new ProxyObservedBody("Stored", response.Length, [response]),
            new ProxyUsageObservation(10, 20, 0, "Complete", null, true,
                [new ProxyUsageMetric("total_tokens", 30, "usage.total"), new ProxyUsageMetric("not_in_catalog", 1, "x")]),
            Start, Start.AddSeconds(2));
    }

    private static ProxyObservedConversation WebSocket()
    {
        var request = Encoding.UTF8.GetBytes(
            """{"type":"response.create","response":{"model":"gpt-fixture","input":[{"role":"user","content":[{"type":"input_text","text":"second turn"}]}]}}""");
        byte[][] messages = [Encoding.UTF8.GetBytes("""{"type":"response.created"}"""), Encoding.UTF8.GetBytes("""{"type":"response.completed"}""")];
        return new ProxyObservedConversation("codex", new ProxyRouteMatch("openai-chatgpt-websocket", "/backend-api/codex/responses", "Conversation"),
            "WebSocketHttp2", 200, "resp_fixture", new ProxyObservedBody("Stored", request.Length, [request]),
            new ProxyObservedBody("Stored", messages[0].Length + messages[1].Length, messages), null, Start, Start.AddSeconds(3));
    }

    private sealed class ReleaseStoreFactory(string path) : IBoltOnHostFileConnectionFactory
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

    private sealed class ScratchFactory(SqliteScratch scratch, string name, bool provision = true) : IBoltOnHostFileConnectionFactory
    {
        private bool provisioned;

        public ValueTask<DbConnection> OpenAsync(CancellationToken cancellationToken)
        {
            var connection = scratch.Open(name);
            if (provision && !provisioned)
            {
                ApplyLineage(connection);
                provisioned = true;
            }

            return ValueTask.FromResult<DbConnection>(connection);
        }
    }
}
#endif
