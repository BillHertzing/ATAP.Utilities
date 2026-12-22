#if AIPROXY_SQLITE_PINNED && AIPROXY_INTERNALS_VISIBLE
using System;
using System.Collections.Generic;
using System.Data.Common;
using System.Security.Cryptography;
using System.Text;
using System.Text.Json;
using System.Threading;
using System.Threading.Channels;
using System.Threading.Tasks;
using ATAP.Utilities.BoltOnFoundation;
using FluentAssertions;
using Microsoft.Extensions.Logging.Abstractions;
using ATAP.Utilities.BoltOns.AIProxy.UnitTests.TestSupport;
using Xunit;
using static ATAP.Utilities.BoltOns.AIProxy.UnitTests.Sqlite.SqliteScratch;

namespace ATAP.Utilities.BoltOns.AIProxy.UnitTests.Sqlite;

public sealed class AiProxyOutboxRelayTests : IDisposable
{
    private const string FileName = "OutboxRelay.sqlite";
    private static readonly DateTimeOffset Now = new(2026, 12, 15, 16, 0, 0, TimeSpan.Zero);
    private static readonly Guid Device = Guid.Parse("10000000-0000-0000-0000-000000000250");
    private static readonly AiProxyCaptureSettings Active = new(Device);
    private readonly SqliteScratch scratch = new();
    private readonly FixtureTimeProvider time = new();

    public void Dispose() => scratch.Dispose();

    [Fact]
    public async Task CaptureReplay_EnqueuesSanitizedBytesAndPersistsReceiptBeforeRelease()
    {
        var host = new FixtureOutbox();
        var factory = new ScratchFactory(scratch);
        await CaptureAsync(factory);
        var relay = NewRelay(factory, host);

        await relay.ReconcileAsync(default);

        var sent = Assert.Single(host.Batches);
        sent.StreamCode.Should().Be("AISupervisorExchange");
        sent.PayloadSchemaVersion.Should().Be(1);
        sent.RowId.Should().NotBeEmpty();
        sent.IdempotencyKey.Should().NotBeEmpty();
        sent.PayloadSha256.ToArray().Should().Equal(SHA256.HashData(sent.Payload.Span));
        var json = Encoding.UTF8.GetString(sent.Payload.Span);
        json.Should().Contain("[REDACTED:secretassignment]");
        json.Should().NotContain("FixturePassword").And.NotContain("fixture-response-text").And.NotContain("provider-response-id");
        Read("SELECT StateCode FROM AISupervisorUpload").Should().Be("Pending");
        Read("SELECT count(*) FROM AISupervisorRequest WHERE BodyBytes IS NOT NULL").Should().Be(0L);
        Read("SELECT count(*) FROM AISupervisorResponse WHERE BodyBytes IS NOT NULL").Should().Be(0L);
        host.BeforeRelease = () =>
        {
            Read("SELECT StateCode FROM AISupervisorUpload").Should().Be("Acknowledged");
            Read("SELECT ReceiptAtUtc FROM AISupervisorUpload").Should().NotBeNull();
        };
        host.State = BoltOnUploadState.Acknowledged;
        time.Advance(TimeSpan.FromSeconds(6));

        await NewRelay(factory, host).ReconcileAsync(default);
        await NewRelay(factory, host).ReconcileAsync(default);

        host.Batches.Should().ContainSingle();
        host.ReleaseCalls.Should().Be(1);
        Read("SELECT count(*) FROM AISupervisorUpload WHERE ReleasedAtUtc IS NOT NULL").Should().Be(1L);
    }

    [Fact]
    public void UploadStatus_LegacyAttemptCountStillDeserializes()
    {
        const string json = """
            {"idempotencyKey":"10000000-0000-0000-0000-000000000250","state":2,"attemptCount":3,
             "lastAttemptAtUtc":null,"receiptAtUtc":null,"reasonCode":null,"nextAttemptAtUtc":null}
            """;
        var status = JsonSerializer.Deserialize<BoltOnUploadStatus>(json, JsonSerializerOptions.Web)!;
        status.AttemptCount.Should().Be(3);
        status.State.Should().Be(BoltOnUploadState.Sent);
        JsonSerializer.SerializeToElement(status, JsonSerializerOptions.Web).GetProperty("attemptCount").GetInt32().Should().Be(3);
    }

    [Fact]
    public async Task DelayedPoll_CopiesCoreUploadReservationsWithoutMultiplyingProviderAttempts()
    {
        var host = new FixtureOutbox();
        var factory = new ScratchFactory(scratch);
        await CaptureAsync(factory);
        await NewRelay(factory, host).ReconcileAsync(default);
        Read("SELECT AttemptCount FROM AISupervisorUpload").Should().Be(0L);

        host.State = BoltOnUploadState.RefusedRetryable;
        time.Advance(TimeSpan.FromSeconds(6));
        await NewRelay(factory, host).ReconcileAsync(default);
        Read("SELECT AttemptCount FROM AISupervisorUpload").Should().Be(1L);
        Read("SELECT COUNT(*) FROM AISupervisorUpload WHERE ReceiptAtUtc IS NOT NULL").Should().Be(0L);

        // Core makes two more reservations before the next poll. The relay must copy three directly.
        host.UploadAttemptCount = 3;
        host.State = BoltOnUploadState.Acknowledged;
        await NewRelay(factory, host).ReconcileAsync(default);
        Read("SELECT AttemptCount FROM AISupervisorUpload").Should().Be(1L);
        time.Advance(TimeSpan.FromSeconds(6));
        await NewRelay(factory, host).ReconcileAsync(default);

        Read("SELECT AttemptCount FROM AISupervisorUpload WHERE ReleasedAtUtc IS NOT NULL").Should().Be(3L);
        Read("SELECT COUNT(*) FROM AISupervisorExchange").Should().Be(1L);
        Read("SELECT COUNT(DISTINCT AttemptId) FROM AISupervisorAttempt").Should().Be(1L);
        host.Batches.Should().ContainSingle();
        host.ReleaseCalls.Should().Be(1);
    }

    [Fact]
    public async Task CanceledAfterCoreCommit_RestartFindsCoresCopyInsteadOfHandingOverAgain()
    {
        using var stop = new CancellationTokenSource();
        var host = new FixtureOutbox { AfterFirstCommit = stop.Cancel };
        var factory = new ScratchFactory(scratch);
        await CaptureAsync(factory);

        var stopped = () => NewRelay(factory, host).ReconcileAsync(stop.Token);
        await stopped.Should().ThrowAsync<OperationCanceledException>();

        Read("SELECT StateCode FROM AISupervisorUpload").Should().Be("NotEnqueued");
        Read("SELECT length(PayloadSha256) FROM AISupervisorUpload").Should().Be(32L);
        await NewRelay(factory, host).ReconcileAsync(default);

        host.Batches.Should().ContainSingle("Core is asked first, and it already has the copy");
        var providerAttemptId = Guid.Parse(Assert.IsType<string>(Read("SELECT AttemptId FROM AISupervisorAttempt")));
        foreach (var batch in host.Batches)
        {
            using var document = JsonDocument.Parse(batch.Payload);
            var exchange = document.RootElement;
            exchange.GetProperty("exchangeId").GetGuid().Should().Be(host.Batches[0].RowId);
            exchange.GetProperty("tags").GetArrayLength().Should().Be(0);
            var attempt = Assert.Single(exchange.GetProperty("attempts").EnumerateArray());
            attempt.GetProperty("attemptId").GetGuid().Should().Be(providerAttemptId);
            attempt.GetProperty("attemptOrdinal").GetInt32().Should().Be(0);
        }
        Read("SELECT StateCode FROM AISupervisorUpload").Should().Be("Pending");
    }

    [Fact]
    public async Task ThrottledAndRetryable_RespectsCoreRetryTimingAndKeepsHostOwnership()
    {
        var host = new FixtureOutbox { ThrottleFirst = true };
        var factory = new ScratchFactory(scratch);
        await CaptureAsync(factory);
        var relay = NewRelay(factory, host);

        await relay.ReconcileAsync(default);
        time.Advance(TimeSpan.FromSeconds(20));
        await relay.ReconcileAsync(default);
        host.Batches.Should().ContainSingle();
        Read("SELECT StateCode FROM AISupervisorUpload").Should().Be("NotEnqueued");

        time.Advance(TimeSpan.FromSeconds(11));
        await relay.ReconcileAsync(default);
        host.State = BoltOnUploadState.RefusedRetryable;
        time.Advance(TimeSpan.FromSeconds(6));
        await relay.ReconcileAsync(default);

        Read("SELECT StateCode FROM AISupervisorUpload").Should().Be("RefusedRetryable");
        host.Batches.Should().HaveCount(2);
        host.Batches[1].IdempotencyKey.Should().Be(host.Batches[0].IdempotencyKey);
        host.Batches[1].Payload.ToArray().Should().Equal(host.Batches[0].Payload.ToArray());
        host.ReleaseCalls.Should().Be(0);
    }

    [Fact]
    public async Task RevokedStaleOrForeignCapture_IsNeverEnqueued()
    {
        var factory = new ScratchFactory(scratch);
        var host = new FixtureOutbox();
        await using (var db = await factory.OpenAsync(default))
        {
            var stale = AiProxyCaptureMapper.Map(Observation(), Active, Now);
            var foreign = AiProxyCaptureMapper.Map(Observation(), Active, Now);
            await AiProxyCaptureStore.WriteAsync(db,
                stale with { Exchange = stale.Exchange with { ConsentVersion = "AIProxyCapture.v1" } }, default);
            await AiProxyCaptureStore.WriteAsync(db,
                foreign with { Exchange = foreign.Exchange with { DeviceInstallationId = Guid.NewGuid() } }, default);
        }
        await NewRelay(factory, host).ReconcileAsync(default);
        await CaptureAsync(factory);
        await new AiProxyOutboxRelay(factory, host, Active, TestConsent.No, NullLogger.Instance, time)
            .ReconcileAsync(default);

        host.Batches.Should().BeEmpty();
        Read("SELECT count(*) FROM AISupervisorUpload WHERE StateCode='NotEnqueued'").Should().Be(3L);
    }


    [Fact]
    public async Task ReleaseFailure_RestartRetriesReleaseWithoutReenqueue()
    {
        var factory = new ScratchFactory(scratch);
        var host = new FixtureOutbox();
        await CaptureAsync(factory);
        await NewRelay(factory, host).ReconcileAsync(default);
        host.State = BoltOnUploadState.Acknowledged;
        host.FailRelease = true;
        time.Advance(TimeSpan.FromSeconds(6));

        await NewRelay(factory, host).ReconcileAsync(default);

        Read("SELECT StateCode FROM AISupervisorUpload").Should().Be("Acknowledged");
        Read("SELECT count(*) FROM AISupervisorUpload WHERE ReleasedAtUtc IS NULL").Should().Be(1L);
        host.FailRelease = false;
        time.Advance(TimeSpan.FromMinutes(2));
        await NewRelay(factory, host).ReconcileAsync(default);

        host.Batches.Should().ContainSingle();
        host.ReleaseCalls.Should().Be(2);
        Read("SELECT count(*) FROM AISupervisorUpload WHERE ReleasedAtUtc IS NOT NULL").Should().Be(1L);
    }

    [Fact]
    public async Task MismatchedReceiptKey_DoesNotChangeTheLocalState()
    {
        var factory = new ScratchFactory(scratch);
        var host = new FixtureOutbox();
        await CaptureAsync(factory);
        await NewRelay(factory, host).ReconcileAsync(default);
        host.State = BoltOnUploadState.Acknowledged;
        host.WrongStatusKey = true;
        time.Advance(TimeSpan.FromSeconds(6));

        await NewRelay(factory, host).ReconcileAsync(default);

        Read("SELECT StateCode FROM AISupervisorUpload").Should().Be("Pending");
        host.ReleaseCalls.Should().Be(0);
    }

    [Fact]
    public async Task EnqueueConflict_RecordsFinalRefusalWithoutAcknowledgingOrReleasing()
    {
        var factory = new ScratchFactory(scratch);
        var host = new FixtureOutbox { Conflict = true };
        await CaptureAsync(factory);

        await NewRelay(factory, host).ReconcileAsync(default);
        time.Advance(TimeSpan.FromMinutes(2));
        await NewRelay(factory, host).ReconcileAsync(default);

        Read("SELECT StateCode FROM AISupervisorUpload").Should().Be("EnqueueRefused");
        Read("SELECT RefusalCode FROM AISupervisorUpload").Should().Be("CoreEnqueueConflict");
        Read("SELECT count(*) FROM AISupervisorUpload WHERE ReceiptAtUtc IS NOT NULL").Should().Be(0L);
        host.Batches.Should().ContainSingle();
        host.ReleaseCalls.Should().Be(0);
    }

    private object? Read(string sql)
    {
        using var db = scratch.Open(FileName);
        return Scalar(db, sql);
    }

    private AiProxyOutboxRelay NewRelay(ScratchFactory factory, FixtureOutbox host) =>
        new(factory, host, Active, TestConsent.Yes, NullLogger.Instance, time);

    private async Task CaptureAsync(ScratchFactory factory)
    {
        var channel = Channel.CreateUnbounded<ProxyObservedConversation>();
        var consumer = new AiProxyCaptureConsumer(channel.Reader, factory, Active, TestConsent.Yes, NullLogger.Instance, time);
        await channel.Writer.WriteAsync(Observation());
        channel.Writer.Complete();
        await consumer.RunAsync(default);
        consumer.Captured.Should().Be(1);
    }

    private static ProxyObservedConversation Observation()
    {
        var request = Encoding.UTF8.GetBytes(
            """{"model":"fixture-model","messages":[{"role":"user","content":"run with password=FixturePassword"}]}""");
        var response = Encoding.UTF8.GetBytes("""{"id":"provider-response-id","text":"fixture-response-text"}""");
        return new ProxyObservedConversation("claude-code", new("anthropic", "/v1/messages", "Conversation"), "Http2",
            200, "provider-response-id", new("Stored", request.Length, [request]), new("Stored", response.Length, [response]),
            null, Now, Now.AddSeconds(1));
    }

    private sealed class ScratchFactory(SqliteScratch scratch) : IBoltOnHostFileConnectionFactory
    {
        private bool provisioned;

        public ValueTask<DbConnection> OpenAsync(CancellationToken cancellationToken)
        {
            cancellationToken.ThrowIfCancellationRequested();
            var connection = scratch.Open(FileName);
            if (!provisioned)
            {
                ApplyLineage(connection);
                provisioned = true;
            }
            return ValueTask.FromResult<DbConnection>(connection);
        }
    }

    private sealed class FixtureTimeProvider : TimeProvider
    {
        private DateTimeOffset now = Now;
        public override DateTimeOffset GetUtcNow() => now;
        internal void Advance(TimeSpan interval) => now += interval;
    }

    private sealed class FixtureOutbox : IBoltOnUploadOutbox
    {
        private BoltOnUploadBatch? durable;
        internal List<BoltOnUploadBatch> Batches { get; } = [];
        internal int ReleaseCalls { get; private set; }
        internal bool ThrottleFirst { get; init; }
        internal bool Conflict { get; init; }
        internal bool FailRelease { get; set; }
        internal bool WrongStatusKey { get; set; }
        internal Action? AfterFirstCommit { get; init; }
        internal Action? BeforeRelease { get; set; }
        internal BoltOnUploadState State { get; set; } = BoltOnUploadState.Pending;
        internal int UploadAttemptCount { get; set; } = 1;

        public ValueTask<BoltOnUploadEnqueueResult> EnqueueAsync(BoltOnUploadBatch batch, CancellationToken token)
        {
            Batches.Add(batch);
            if (Conflict)
            {
                return new(new BoltOnUploadEnqueueResult(BoltOnUploadEnqueueOutcome.Conflict, "FixtureConflict", null));
            }
            if (ThrottleFirst && Batches.Count == 1)
            {
                return new(new BoltOnUploadEnqueueResult(BoltOnUploadEnqueueOutcome.Throttled, "FixtureLimit", TimeSpan.FromSeconds(30)));
            }
            if (durable is { } prior)
            {
                var same = prior.IdempotencyKey == batch.IdempotencyKey &&
                    prior.RowId == batch.RowId && prior.PayloadSha256.Span.SequenceEqual(batch.PayloadSha256.Span);
                return new(new BoltOnUploadEnqueueResult(
                    same ? BoltOnUploadEnqueueOutcome.Duplicate : BoltOnUploadEnqueueOutcome.Conflict, null, null));
            }
            durable = batch;
            AfterFirstCommit?.Invoke();
            token.ThrowIfCancellationRequested();
            return new(new BoltOnUploadEnqueueResult(BoltOnUploadEnqueueOutcome.Accepted, null, null));
        }

        public ValueTask<IReadOnlyList<BoltOnUploadStatus>> GetStatusAsync(IReadOnlyList<Guid> keys, CancellationToken token)
        {
            var key = Assert.Single(keys);
            return new(new[] { new BoltOnUploadStatus(WrongStatusKey ? Guid.NewGuid() : key,
                durable is null ? BoltOnUploadState.NotFound : State, UploadAttemptCount, Now,
                State == BoltOnUploadState.Acknowledged ? Now : null, null, null) });
        }

        public ValueTask<IReadOnlyList<BoltOnUploadStatus>> ReleaseAsync(IReadOnlyList<Guid> keys, CancellationToken token)
        {
            ReleaseCalls++;
            BeforeRelease?.Invoke();
            if (FailRelease)
            {
                throw new System.IO.IOException("Synthetic release interruption.");
            }
            durable = null;
            return new(new[] { new BoltOnUploadStatus(Assert.Single(keys), BoltOnUploadState.NotFound, 0, null, null, null, null) });
        }
    }
}
#endif
