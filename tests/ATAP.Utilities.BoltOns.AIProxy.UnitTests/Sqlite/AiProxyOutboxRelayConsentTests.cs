#if AIPROXY_SQLITE_PINNED && AIPROXY_INTERNALS_VISIBLE
using System;
using System.Collections.Generic;
using System.Data.Common;
using System.Linq;
using System.Text;
using System.Threading;
using System.Threading.Tasks;
using ATAP.Utilities.BoltOnFoundation;
using ATAP.Utilities.BoltOns.AIProxy.UnitTests.TestSupport;
using FluentAssertions;
using Microsoft.Extensions.Logging.Abstractions;
using Xunit;
using static ATAP.Utilities.BoltOns.AIProxy.UnitTests.Sqlite.SqliteScratch;

namespace ATAP.Utilities.BoltOns.AIProxy.UnitTests.Sqlite;

/// <summary>Handing over needs consent; clearing what Core already has does not. Neither job blocks the other.</summary>
public sealed class AiProxyOutboxRelayConsentTests : IDisposable
{
    private const string FileName = "RelayConsent.sqlite";
    private const string OldTerms = "AIProxyCapture.v2";
    private static readonly DateTimeOffset Now = new(2026, 12, 22, 16, 0, 0, TimeSpan.Zero);
    private static readonly AiProxyCaptureSettings Active = new(Guid.Parse("10000000-0000-0000-0000-000000000254"));
    private readonly SqliteScratch scratch = new();
    private readonly TestConsent core = new();
    private readonly Outbox outbox = new();
    private readonly Clock clock = new();
    private readonly Factory factory;

    public AiProxyOutboxRelayConsentTests() => factory = new Factory(scratch);

    public void Dispose() => scratch.Dispose();

    [Fact]
    public async Task WithoutConsent_RowsAreKeptAndHandedOverAfterANewAcceptance()
    {
        await AddAsync(3);
        core.Withdraw();
        await RelayAsync();
        outbox.Enqueued.Should().BeEmpty();
        Count("StateCode = 'NotEnqueued' AND PayloadSha256 IS NULL").Should().Be(3);

        core.Accept();
        await RelayAsync();

        outbox.Enqueued.Should().HaveCount(3);
    }

    [Fact]
    public async Task WithdrawnBetweenTwoRows_TheSecondIsNotHandedOver()
    {
        await AddAsync(3);
        outbox.AfterEnqueue = core.Withdraw;

        await RelayAsync();

        outbox.Enqueued.Should().ContainSingle();
        Count("StateCode = 'Pending'").Should().Be(1);
        Count("StateCode = 'NotEnqueued'").Should().Be(2);
    }

    [Fact]
    public async Task WithdrawnBeforeASecondHandover_IsHeldForAnHourAndThenSentAfterAcceptance()
    {
        var key = Assert.Single(await AddAsync(1));
        outbox.Throttle = true;
        await RelayAsync();
        outbox.Enqueued.Should().ContainSingle();
        outbox.Throttle = false;
        core.Withdraw();
        clock.Advance(TimeSpan.FromMinutes(1));

        await RelayAsync();
        outbox.Enqueued.Should().ContainSingle("consent was withdrawn before the second handover");

        core.Accept();
        await RelayAsync();
        outbox.Enqueued.Should().ContainSingle("a held row is looked at again after at most one hour");
        clock.Advance(TimeSpan.FromHours(1));
        await RelayAsync();
        outbox.Enqueued.Should().Equal(key, key);
        Count("StateCode = 'Pending'").Should().Be(1);
    }

    [Theory]
    [InlineData(false)]
    [InlineData(true)]
    public async Task EarlierTerms_AreNeverHandedOverButTheirCopiesAreCleared(bool accepted)
    {
        if (!accepted) core.Withdraw();
        await AddAsync(1, OldTerms);
        var known = Assert.Single(await AddAsync(1, OldTerms));
        SetHandedOver([known], "Pending");
        outbox.States[known] = BoltOnUploadState.Acknowledged;

        await RelayAsync();

        outbox.Enqueued.Should().BeEmpty();
        outbox.Released.Should().Equal(known);
        Count("StateCode = 'Acknowledged' AND ReceiptAtUtc IS NOT NULL AND ReleasedAtUtc IS NOT NULL").Should().Be(1);
        Count("StateCode = 'NotEnqueued'").Should().Be(1);
    }

    [Fact]
    public async Task ReceiptAfterWithdrawal_IsStillRecordedAndCleared()
    {
        var key = Assert.Single(await AddAsync(1));
        await RelayAsync();
        core.Withdraw();
        outbox.States[key] = BoltOnUploadState.Acknowledged;
        clock.Advance(TimeSpan.FromSeconds(6));

        await RelayAsync();

        outbox.Released.Should().Equal(key);
        Count("StateCode = 'Acknowledged' AND ReceiptAtUtc IS NOT NULL AND ReleasedAtUtc IS NOT NULL").Should().Be(1);
    }

    [Fact]
    public async Task FortyWaitingRows_DoNotBlockClearing()
    {
        core.Withdraw();
        await AddAsync(40);
        clock.Advance(TimeSpan.FromMinutes(1));
        var known = Assert.Single(await AddAsync(1));
        SetHandedOver([known], "Sent");
        outbox.States[known] = BoltOnUploadState.Acknowledged;

        await RelayAsync();

        outbox.Released.Should().Equal(known);
        Count("StateCode = 'NotEnqueued'").Should().Be(40);
    }

    [Fact]
    public async Task FortyUnconfirmedRowsInCore_DoNotBlockHandingOver()
    {
        var waiting = await AddAsync(40, OldTerms);
        SetHandedOver(waiting, "Pending");
        foreach (var key in waiting) outbox.States[key] = BoltOnUploadState.Pending;
        clock.Advance(TimeSpan.FromMinutes(1));
        var fresh = Assert.Single(await AddAsync(1));

        await RelayAsync();

        outbox.Enqueued.Should().Equal(fresh);
    }

    [Fact]
    public async Task FortyRowsCoreDoesNotHave_DoNotBlockAConfirmedOne()
    {
        core.Withdraw();
        SetHandedOver(await AddAsync(40), "Pending");
        clock.Advance(TimeSpan.FromMinutes(1));
        var known = Assert.Single(await AddAsync(1));
        SetHandedOver([known], "Pending");
        outbox.States[known] = BoltOnUploadState.Acknowledged;

        await RelayAsync();
        clock.Advance(TimeSpan.FromSeconds(6));
        await RelayAsync();

        outbox.Released.Should().Equal(known);
        outbox.Enqueued.Should().BeEmpty();
    }

    [Fact]
    public async Task FortyRefusedRows_AreReleasedTogetherWithAConfirmedOne()
    {
        core.Withdraw();
        var refused = await AddAsync(40);
        SetHandedOver(refused, "Pending");
        foreach (var key in refused) outbox.States[key] = BoltOnUploadState.RefusedFinal;
        clock.Advance(TimeSpan.FromMinutes(1));
        var known = Assert.Single(await AddAsync(1));
        SetHandedOver([known], "Pending");
        outbox.States[known] = BoltOnUploadState.Acknowledged;

        await RelayAsync();
        clock.Advance(TimeSpan.FromSeconds(6));
        await RelayAsync();

        outbox.Released.Should().HaveCount(41).And.Contain(known);
    }

    [Theory]
    [InlineData(false)]
    [InlineData(true)]
    public async Task StoppedAfterCoresCommit_IsClearedEvenWhenThePayloadCanNoLongerBeRebuilt(bool accepted)
    {
        if (!accepted) core.Withdraw();
        var key = Assert.Single(await AddAsync(1));
        SetHandedOver([key], "NotEnqueued"); // a pinned hash that no rebuilt payload matches
        outbox.States[key] = BoltOnUploadState.Acknowledged;

        await RelayAsync();

        outbox.Released.Should().Equal(key);
        outbox.Enqueued.Should().BeEmpty();
        Count("StateCode = 'Acknowledged' AND RefusalCode IS NULL AND ReleasedAtUtc IS NOT NULL").Should().Be(1);
    }

    [Fact]
    public async Task ManyRowsBeforeIt_ACopyCoreHasIsStillFoundBeforeThePayloadIsCompared()
    {
        var waiting = await AddAsync(40, OldTerms);
        SetHandedOver(waiting, "Pending");
        foreach (var other in waiting) outbox.States[other] = BoltOnUploadState.Pending;
        clock.Advance(TimeSpan.FromMinutes(1));
        var key = Assert.Single(await AddAsync(1));
        SetHandedOver([key], "NotEnqueued"); // outside the first clearing batch, inside the first handover batch
        outbox.States[key] = BoltOnUploadState.Acknowledged;

        await RelayAsync();

        outbox.Released.Should().Equal(key);
        outbox.Enqueued.Should().BeEmpty();
    }

    private Task RelayAsync() =>
        new AiProxyOutboxRelay(factory, outbox, Active, core.Consent, NullLogger.Instance, clock).ReconcileAsync(default);

    private async Task<List<Guid>> AddAsync(int count, string terms = AiProxyCaptureSettings.CurrentConsentVersion)
    {
        var keys = new List<Guid>();
        await using var db = await factory.OpenAsync(default);
        for (var i = 0; i < count; i++)
        {
            var at = clock.GetUtcNow();
            var request = Encoding.UTF8.GetBytes("""{"messages":[{"role":"user","content":"fixture"}]}""");
            var unit = AiProxyCaptureMapper.Map(new ProxyObservedConversation("claude-code",
                new("anthropic", "/v1/messages", "Conversation"), "Http2", 200, null,
                new("Stored", request.Length, [request]), new("Stored", 0, []), null, at, at), Active, at);
            unit = unit with { Exchange = unit.Exchange with { ConsentVersion = terms } };
            (await AiProxyCaptureStore.WriteAsync(db, unit, default)).Should().Be(ProxyCaptureWriteResult.Captured);
            keys.Add(unit.Exchange.IdempotencyKey);
        }

        return keys;
    }

    private void SetHandedOver(IEnumerable<Guid> keys, string state)
    {
        using var db = scratch.Open(FileName);
        foreach (var key in keys)
        {
            Exec(db, "UPDATE AISupervisorUpload SET StateCode = $state, PayloadSha256 = randomblob(32) WHERE IdempotencyKey = $key",
                ("$state", state), ("$key", key.ToString("D")));
        }
    }

    private long Count(string where)
    {
        using var db = scratch.Open(FileName);
        return (long)Scalar(db, $"SELECT count(*) FROM AISupervisorUpload WHERE {where}")!;
    }

    private sealed class Clock : TimeProvider
    {
        private DateTimeOffset now = Now;
        public override DateTimeOffset GetUtcNow() => now;
        internal void Advance(TimeSpan interval) => now += interval;
    }

    private sealed class Factory(SqliteScratch scratch) : IBoltOnHostFileConnectionFactory
    {
        private bool provisioned;

        public ValueTask<DbConnection> OpenAsync(CancellationToken cancellationToken)
        {
            var connection = scratch.Open(FileName);
            if (!provisioned)
            {
                ApplyLineage(connection);
                provisioned = true;
            }

            return ValueTask.FromResult<DbConnection>(connection);
        }
    }

    private sealed class Outbox : IBoltOnUploadOutbox
    {
        internal Dictionary<Guid, BoltOnUploadState> States { get; } = [];
        internal List<Guid> Enqueued { get; } = [];
        internal List<Guid> Released { get; } = [];
        internal bool Throttle { get; set; }
        internal Action? AfterEnqueue { get; set; }

        public ValueTask<BoltOnUploadEnqueueResult> EnqueueAsync(BoltOnUploadBatch batch, CancellationToken token)
        {
            Enqueued.Add(batch.IdempotencyKey);
            if (Throttle)
            {
                return new(new BoltOnUploadEnqueueResult(BoltOnUploadEnqueueOutcome.Throttled, "FixtureLimit", null));
            }

            States[batch.IdempotencyKey] = BoltOnUploadState.Pending;
            AfterEnqueue?.Invoke();
            return new(new BoltOnUploadEnqueueResult(BoltOnUploadEnqueueOutcome.Accepted, null, null));
        }

        public ValueTask<IReadOnlyList<BoltOnUploadStatus>> GetStatusAsync(IReadOnlyList<Guid> keys, CancellationToken token) =>
            new(keys.Select(Status).ToArray());

        public ValueTask<IReadOnlyList<BoltOnUploadStatus>> ReleaseAsync(IReadOnlyList<Guid> keys, CancellationToken token)
        {
            foreach (var key in keys)
            {
                Released.Add(key);
                States.Remove(key);
            }

            return new(keys.Select(Status).ToArray());
        }

        private BoltOnUploadStatus Status(Guid key)
        {
            var state = States.GetValueOrDefault(key, BoltOnUploadState.NotFound);
            return new(key, state, 1, Now, state == BoltOnUploadState.Acknowledged ? Now : null, null, null);
        }
    }
}
#endif