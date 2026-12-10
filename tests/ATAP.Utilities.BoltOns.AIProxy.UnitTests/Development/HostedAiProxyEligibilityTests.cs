#if AIPROXY_INTERNALS_VISIBLE && AIPROXY_SQLITE_PINNED
using System;
using System.Collections.Generic;
using System.Data.Common;
using System.Text.Json;
using System.Text.Json.Nodes;
using System.Threading;
using System.Threading.Tasks;
using ATAP.Utilities.BoltOnFoundation;
using ATAP.Utilities.BoltOns.AIProxy.UnitTests.Sqlite;
using Microsoft.Extensions.Configuration;
using Microsoft.Extensions.DependencyInjection;
using Microsoft.Extensions.DependencyInjection.Extensions;
using Microsoft.Extensions.Logging;
using Moq;
using Xunit;

namespace ATAP.Utilities.BoltOns.AIProxy.UnitTests.Development;

public sealed class HostedAiProxyEligibilityTests
{
    [Fact]
    public async Task StartAsync_SelectedHeldBindingValidatesStoreBeforeBorrowAndUsesInertEffects()
    {
        var store = await CreateStoreAsync();
        var fixture = new DevActivationFixture(() => store.OpenCount);
        await using var provider = fixture.CreateProvider(store);
        var lifecycle = fixture.RequireHeldLifecycle(provider);

        await DevActivationFixture.ExpectRefusalAsync(lifecycle);

        Assert.Equal(1, store.OpenCount);
        Assert.Equal(1, fixture.BorrowCount);
        Assert.Equal(1, fixture.OpenCountAtBorrow);
        Assert.Equal(1, fixture.InertEffectsCount);
        Assert.Equal(1, fixture.BorrowCountAtEffects);
        Assert.True(fixture.BorrowToken.CanBeCanceled);
        Assert.Equal(fixture.BorrowToken, fixture.EffectsToken);
        Assert.False(lifecycle.IsCaptureActive);
        Assert.Equal(50057, provider.GetRequiredService<AceOutpostProxyOptions>().Port);
        Assert.Equal(0, fixture.ReadyCount);
    }

    [Theory]
    [InlineData("Tier")]
    [InlineData("Service")]
    [InlineData("Account")]
    [InlineData("Product")]
    [InlineData("Release")]
    [InlineData("MissingPort")]
    [InlineData("WrongPort")]
    public async Task StartAsync_InvalidSelectedContextRefusesBeforeAnyEffects(string mismatch)
    {
        var store = new UnopenedStore();
        var fixture = new DevActivationFixture(() => store.OpenCount);
        var valid = fixture.SelectedContext;
        var invalid = mismatch switch
        {
            "Tier" => valid with { Tier = "DevWhertzing-Other" },
            "Service" => valid with { Service = "OtherService" },
            "Account" => valid with { Account = "OtherService" },
            "Product" => valid with { Product = "atap-foundation.other" },
            "Release" => valid with { Release = "9.9.9" },
            "MissingPort" => valid with { Port = null },
            "WrongPort" => valid with { Port = "50055" },
            _ => throw new ArgumentException(nameof(mismatch)),
        };
        await using var provider = fixture.CreateProvider(store, context: invalid);

        Assert.Throws<InvalidOperationException>(() => provider.GetRequiredService<IBoltOnLifecycle>());

        Assert.Equal(0, store.OpenCount);
        Assert.Equal(0, fixture.WitnessResolutionCount);
        AssertNoTrustEffects(fixture);
    }

    [Fact]
    public async Task StartAsync_MissingWitnessRefusesAfterK01BeforeAcquisition()
    {
        var store = await CreateStoreAsync();
        var clock = new AdmissionClock();
        var fixture = new DevActivationFixture(() => store.OpenCount, clock);
        await using var provider = fixture.CreateProvider(store, includeWitness: false);
        var trust = Assert.IsType<AceOutpostProxyProductionTrust>(provider.GetRequiredService<IAceOutpostProxyTrustAdmission>());
        Assert.False(trust.IsHeldDevelopment);

        await DevActivationFixture.ExpectRefusalAsync(provider.GetRequiredService<IBoltOnLifecycle>());

        Assert.Equal(1, store.OpenCount);
        Assert.Equal(0, clock.TimerCount);
        AssertNoTrustEffects(fixture);
    }

    [Fact]
    public async Task StartAsync_PlainTrustOverrideRefusesBeforeAcquisition()
    {
        var store = await CreateStoreAsync();
        var trust = new RefusingTrust();
        var fixture = new DevActivationFixture(() => store.OpenCount);
        await using var provider = fixture.CreateProvider(store, includeWitness: false, trustOverride: trust);

        Assert.Throws<InvalidOperationException>(() => provider.GetRequiredService<IBoltOnLifecycle>());

        Assert.Equal(0, store.OpenCount);
        Assert.Equal(0, trust.AcquireCount);
        AssertNoTrustEffects(fixture);
    }

    [Theory]
    [InlineData("WitnessSid")]
    [InlineData("LeafSid")]
    [InlineData("Release")]
    [InlineData("Schema1")]
    [InlineData("Empty")]
    [InlineData("RepeatedCallback")]
    public async Task StartAsync_InvalidHeldBindingRefusesBeforePostParseEffects(string mismatch)
    {
        var store = await CreateStoreAsync();
        var fixture = new DevActivationFixture(() => store.OpenCount);
        const string expectedSid = DevActivationFixture.DevelopmentSid;
        const string wrongSid = "S-1-5-21-1-2-3-1001";
        var deliverySid = mismatch == "WitnessSid" ? wrongSid : expectedSid;
        // Matching wrong bytes and witness must still fail the selected C-05 SID check.
        var leafSid = mismatch == "LeafSid" ? wrongSid : deliverySid;
        var bytes = mismatch == "Empty" ? Array.Empty<byte>() : fixture.BindingBytes(
            leafSid, mismatch == "Release" ? "9.9.9" : null, mismatch == "Schema1" ? 1 : 2);
        var duplicateRejected = false;
        await using var provider = fixture.CreateProvider(store, borrow: (_, deliver) =>
        {
            deliver(bytes, deliverySid);
            if (mismatch == "RepeatedCallback")
            {
                // Even a host double that suppresses the second error cannot cause acquisition.
                try { deliver(bytes, deliverySid); }
                catch (InvalidOperationException) { duplicateRejected = true; }
            }
        });

        await DevActivationFixture.ExpectRefusalAsync(fixture.RequireHeldLifecycle(provider));

        Assert.Equal(1, store.OpenCount);
        Assert.Equal(1, fixture.BorrowCount);
        Assert.Equal(mismatch == "RepeatedCallback", duplicateRejected);
        Assert.Equal(0, fixture.InertEffectsCount);
        Assert.Equal(0, fixture.ReadyCount);
    }

    [Fact]
    public async Task StartAsync_EscapedCallbackRefuses()
    {
        var store = await CreateStoreAsync();
        var fixture = new DevActivationFixture(() => store.OpenCount);
        Action<ReadOnlyMemory<byte>, string>? escaped = null;
        await using var provider = fixture.CreateProvider(store, borrow: (_, deliver) => escaped = deliver);

        await DevActivationFixture.ExpectRefusalAsync(fixture.RequireHeldLifecycle(provider));

        Assert.NotNull(escaped);
        Assert.Throws<InvalidOperationException>(() =>
            escaped!(fixture.BindingBytes(), DevActivationFixture.DevelopmentSid));
        Assert.Equal(1, fixture.BorrowCount);
        Assert.Equal(0, fixture.InertEffectsCount);
        Assert.Equal(0, fixture.ReadyCount);
    }

    [Fact]
    public async Task StartAsync_CallerCancellationRefusesBeforePostParseEffects()
    {
        using var caller = new CancellationTokenSource();
        var store = await CreateStoreAsync();
        var fixture = new DevActivationFixture(() => store.OpenCount);
        await using var provider = fixture.CreateProvider(store, borrow: (_, deliver) =>
        {
            caller.Cancel();
            deliver(fixture.BindingBytes(), DevActivationFixture.DevelopmentSid);
        });

        await DevActivationFixture.ExpectRefusalAsync(fixture.RequireHeldLifecycle(provider), caller.Token);

        Assert.Equal(1, fixture.BorrowCount);
        Assert.True(fixture.BorrowToken.IsCancellationRequested);
        Assert.Equal(0, fixture.InertEffectsCount);
        Assert.Equal(0, fixture.ReadyCount);
    }

    [Fact]
    public async Task StartAsync_ShutdownCancelsBorrowBeforePostParseEffects()
    {
        using var caller = new CancellationTokenSource();
        var store = await CreateStoreAsync();
        var fixture = new DevActivationFixture(() => store.OpenCount);
        var entered = new TaskCompletionSource<CancellationToken>(TaskCreationOptions.RunContinuationsAsynchronously);
        var cancellationObservedInBorrow = false;
        await using var provider = fixture.CreateProvider(store, borrow: (deadline, deliver) =>
        {
            entered.TrySetResult(deadline);
            cancellationObservedInBorrow = deadline.WaitHandle.WaitOne(TimeSpan.FromSeconds(5));
            deliver(fixture.BindingBytes(), DevActivationFixture.DevelopmentSid);
        });
        var lifecycle = fixture.RequireHeldLifecycle(provider);
        var start = DevActivationFixture.ExpectRefusalAsync(lifecycle, caller.Token);
        var observed = await entered.Task.WaitAsync(TimeSpan.FromSeconds(5));

        await lifecycle.StopAsync(CancellationToken.None).AsTask().WaitAsync(TimeSpan.FromSeconds(5));
        await start.WaitAsync(TimeSpan.FromSeconds(5));

        Assert.False(caller.IsCancellationRequested);
        Assert.True(observed.IsCancellationRequested);
        Assert.True(cancellationObservedInBorrow);
        Assert.Equal(1, fixture.BorrowCount);
        Assert.Equal(0, fixture.InertEffectsCount);
        Assert.Equal(0, fixture.ReadyCount);
    }

    [Theory]
    [InlineData(false)]
    [InlineData(true)]
    public async Task StartAsync_AdmissionDeadlineCancelsBeforeCallbackOrOnUnwind(bool expireOnUnwind)
    {
        using var caller = new CancellationTokenSource();
        var store = await CreateStoreAsync();
        var clock = new AdmissionClock();
        var fixture = new DevActivationFixture(() => store.OpenCount, clock);
        var callbackCompleted = false;
        await using var provider = fixture.CreateProvider(store, borrow: (_, deliver) =>
        {
            if (!expireOnUnwind)
            {
                clock.Expire();
            }

            deliver(fixture.BindingBytes(), DevActivationFixture.DevelopmentSid);
            callbackCompleted = true;
            clock.Expire();
        });

        await DevActivationFixture.ExpectRefusalAsync(fixture.RequireHeldLifecycle(provider), caller.Token);

        Assert.False(caller.IsCancellationRequested);
        Assert.Equal(TimeSpan.FromSeconds(24), clock.AdmissionDueTime);
        Assert.True(fixture.BorrowToken.IsCancellationRequested);
        Assert.Equal(expireOnUnwind, callbackCompleted);
        Assert.Contains("\"reasonCode\":\"TIMEOUT\"", fixture.AdmissionLog);
        Assert.Equal(0, fixture.InertEffectsCount);
        Assert.Equal(0, fixture.ReadyCount);
    }

    private static void AssertNoTrustEffects(DevActivationFixture fixture)
    {
        Assert.Equal(0, fixture.BorrowCount);
        Assert.Equal(0, fixture.InertEffectsCount);
        Assert.Equal(0, fixture.ReadyCount);
    }

    private static async Task<DevWhertzingAiProxyK01Tests.ReadOnlyStoreFactory> CreateStoreAsync() =>
        new(await DevWhertzingAiProxyK01Tests.CreateStoreAsync());

    private sealed class UnopenedStore : IBoltOnHostFileConnectionFactory
    {
        internal int OpenCount { get; private set; }

        public ValueTask<DbConnection> OpenAsync(CancellationToken cancellationToken)
        {
            OpenCount++;
            throw new InvalidOperationException("This fixture must never open a store.");
        }
    }

    private sealed class RefusingTrust : IAceOutpostProxyTrustAdmission
    {
        internal int AcquireCount { get; private set; }

        public ValueTask<ProxyTrustResult> AcquireAsync(string releaseVersion, CancellationToken cancellationToken)
        {
            AcquireCount++;
            return ValueTask.FromResult(new ProxyTrustResult(null, "BINDING_INVALID", ["SKIP", "SKIP", "SKIP"], false));
        }
    }

    private sealed class AdmissionClock(bool denyTimerCreation = false) : TimeProvider
    {
        private AdmissionTimer? timer;

        internal int TimerCount { get; private set; }
        internal TimeSpan? AdmissionDueTime { get; private set; }

        public override ITimer CreateTimer(TimerCallback callback, object? state, TimeSpan dueTime, TimeSpan period)
        {
            TimerCount++;
            if (denyTimerCreation)
            {
                throw new InvalidOperationException("This fixture must never create an admission timer.");
            }

            AdmissionDueTime = dueTime;
            timer = new AdmissionTimer(callback, state);
            return timer;
        }

        internal void Expire() => timer!.Fire();

        private sealed class AdmissionTimer(TimerCallback callback, object? state) : ITimer
        {
            private bool disposed;

            internal void Fire()
            {
                if (!disposed)
                {
                    callback(state);
                }
            }

            public bool Change(TimeSpan dueTime, TimeSpan period) => !disposed;

            public void Dispose() => disposed = true;

            public ValueTask DisposeAsync()
            {
                Dispose();
                return ValueTask.CompletedTask;
            }
        }
    }
}

/// <summary>Registers the real selected trust path with an in-memory held witness and terminal synthetic effects.</summary>
internal sealed class DevActivationFixture(Func<int> countCompletedOpens, TimeProvider? clock = null)
{
    private const string ServiceName = "AceOutpostServiceDevWhertzing";
    internal const string DevelopmentSid = "S-1-5-80-594350336-2374564405-769651856-538887440-2654510419";
    internal static AiProxyHostedTier Development => new("development", 50057, DevelopmentSid);
    private readonly AiProxyBoltOnDescriptor descriptor = new();
    private readonly AdmissionLogger logger = new();

    internal sealed record ContextSelection(string Tier, string Service, string Account, string Product, string Release, string? Port, Guid? Catalog = null);

    internal ContextSelection SelectedContext =>
        new("DevWhertzing", ServiceName, ServiceName, descriptor.ProductCode, descriptor.Version, "50057");

    internal int WitnessResolutionCount { get; private set; }
    internal int BorrowCount { get; private set; }
    internal int? OpenCountAtBorrow { get; private set; }
    internal int InertEffectsCount { get; private set; }
    internal int? BorrowCountAtEffects { get; private set; }
    internal CancellationToken BorrowToken { get; private set; }
    internal CancellationToken EffectsToken { get; private set; }
    internal int ReadyCount => logger.ReadyCount;
    internal string AdmissionLog => logger.AdmissionLog;

    internal ServiceProvider CreateProvider(
        IBoltOnHostFileConnectionFactory store,
        ContextSelection? context = null,
        Action<CancellationToken, Action<ReadOnlyMemory<byte>, string>>? borrow = null,
        bool includeWitness = true,
        IAceOutpostProxyTrustAdmission? trustOverride = null)
    {
        var services = new ServiceCollection();
        var hostContext = CreateContext(context ?? SelectedContext);
        services.AddSingleton(hostContext);
        services.AddSingleton(store);
        services.AddSingleton<ILogger<AiProxyAdmissionLifecycle>>(logger);
        if (includeWitness)
        {
            services.AddSingleton<Action<CancellationToken, Action<ReadOnlyMemory<byte>, string>>>(_ =>
            {
                WitnessResolutionCount++;
                return (deadline, deliver) =>
                {
                    BorrowCount++;
                    OpenCountAtBorrow = countCompletedOpens();
                    BorrowToken = deadline;
                    if (borrow is null)
                    {
                        string sid = descriptor.RequireHostedTier(hostContext).ServiceSid;
                        deliver(BindingBytes(sid), sid);
                    }
                    else
                    {
                        borrow(deadline, deliver);
                    }
                };
            });
        }

        descriptor.ConfigureServicesForSyntheticActivation(services, clock ?? TimeProvider.System, ObserveInertEffects);
        if (trustOverride is not null)
        {
            services.RemoveAll<IAceOutpostProxyTrustAdmission>();
            services.AddSingleton(trustOverride);
        }

        return services.BuildServiceProvider();
    }

    internal AiProxyAdmissionLifecycle RequireHeldLifecycle(IServiceProvider provider)
    {
        var actual = Assert.IsType<AceOutpostProxyProductionTrust>(provider.GetRequiredService<IAceOutpostProxyTrustAdmission>());
        Assert.True(actual.CanAcquireHeldDevelopment(descriptor.Version));
        return Assert.IsType<AiProxyAdmissionLifecycle>(provider.GetRequiredService<IBoltOnLifecycle>());
    }

    internal static async Task ExpectRefusalAsync(IBoltOnLifecycle lifecycle, CancellationToken token = default)
    {
        var refusal = await Assert.ThrowsAsync<InvalidOperationException>(() => lifecycle.StartAsync(token).AsTask());
        Assert.Equal("The AI Proxy did not reach protected listener readiness.", refusal.Message);
    }

    internal byte[] BindingBytes(
        string sid = DevActivationFixture.DevelopmentSid, string? release = null, int schema = 2)
    {
        var clients = new JsonArray();
        var index = 0;
        foreach (var label in AceOutpostProxyProductionBinding.ClientLabels)
        {
            clients.Add(new JsonObject
            {
                ["client"] = label,
                ["secretName"] = "synthetic-held-" + label,
                ["secretId"] = $"00000000-0000-4000-8000-{++index:D12}",
            });
        }

        var dto = new JsonObject
        {
            ["schemaVersion"] = schema,
            ["productCode"] = descriptor.ProductCode,
            ["releaseVersion"] = release ?? descriptor.Version,
            ["serviceSid"] = sid,
            ["tokenSlot"] = AceOutpostProxyProductionBinding.TokenSlot,
            ["projectId"] = "00000000-0000-4000-8000-000000000010",
            ["clients"] = clients,
            ["bws"] = new JsonObject
            {
                ["executablePath"] = AceOutpostProxyProductionBinding.BwsPath,
                ["sha256"] = AceOutpostProxyProductionBinding.BwsSha256,
            },
            ["ca"] = new JsonObject
            {
                ["storeLocation"] = "LocalMachine",
                ["storeName"] = "My",
                ["spkiSha256"] = new string('A', 64),
                ["bootstrapEnabled"] = false,
            },
            ["root"] = new JsonObject
            {
                ["storeLocation"] = "LocalMachine",
                ["storeName"] = "Root",
                ["thumbprint"] = new string('B', 40),
                ["derSha256"] = new string('C', 64),
            },
        };
        return JsonSerializer.SerializeToUtf8Bytes(dto);
    }

    private void ObserveInertEffects(AceOutpostProxyProductionBinding binding, CancellationToken deadline)
    {
        InertEffectsCount++;
        BorrowCountAtEffects = BorrowCount;
        EffectsToken = deadline;
    }

    private static IBoltOnContext CreateContext(ContextSelection selection)
    {
        var context = new Mock<IBoltOnContext>();
        context.SetupGet(value => value.Tier).Returns(selection.Tier);
        context.SetupGet(value => value.TierServiceName).Returns(selection.Service);
        context.SetupGet(value => value.TierAccountName).Returns(selection.Account);
        context.SetupGet(value => value.ProductCode).Returns(selection.Product);
        context.SetupGet(value => value.CatalogProductId).Returns(selection.Catalog ?? new Guid("baa84af4-72f0-484d-8a81-258cd257ddf0"));
        context.SetupGet(value => value.Version).Returns(selection.Release);
        var deviceId = Guid.NewGuid();
        context.SetupGet(value => value.DeviceInstallationId).Returns(deviceId);
        context.SetupGet(value => value.Configuration).Returns(new ConfigurationBuilder()
            .AddInMemoryCollection(new Dictionary<string, string?>
            {
                [AiProxyCaptureSettings.EnabledKey] = "true",
                [AiProxyCaptureSettings.ConsentVersionKey] = AiProxyCaptureSettings.CurrentConsentVersion,
            }).Build());
        context.SetupGet(value => value.BoltOnSettings).Returns(new ConfigurationBuilder()
            .AddInMemoryCollection(new Dictionary<string, string?> { ["Port"] = selection.Port }).Build());
        return context.Object;
    }

    private sealed class AdmissionLogger : ILogger<AiProxyAdmissionLifecycle>
    {
        internal int ReadyCount { get; private set; }
        internal string AdmissionLog { get; private set; } = "";

        public bool IsEnabled(LogLevel logLevel) => true;

        public IDisposable? BeginScope<TState>(TState state) where TState : notnull => null;

        public void Log<TState>(LogLevel logLevel, EventId eventId, TState state, Exception? exception,
            Func<TState, Exception?, string> formatter)
        {
            if (eventId == AiProxyAdmissionLifecycle.ReadyEvent)
            {
                ReadyCount++;
            }

            if (eventId == AiProxyAdmissionLifecycle.GateEvent)
            {
                AdmissionLog = formatter(state, exception);
            }
        }
    }
}
#endif
