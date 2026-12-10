using System;
using System.Threading;
using System.Threading.Tasks;
using ATAP.Utilities.BoltOnFoundation;
using ATAP.Utilities.BoltOns.AIProxy.UnitTests.Sqlite;
using Microsoft.Extensions.DependencyInjection;
using Xunit;

namespace ATAP.Utilities.BoltOns.AIProxy.UnitTests.Development;

public sealed class CoreHostedAiProxyTierTests
{
    [Theory]
    [InlineData("ExpWhertzing", "AceOutpostServiceExpWhertzing", "experimental", 50056)]
    [InlineData("DevWhertzing", "AceOutpostServiceDevWhertzing", "development", 50057)]
    [InlineData("Integration", "AceOutpostServiceIntegration", "integration", 50058)]
    [InlineData("QA", "AceOutpostServiceQA", "qa", 50059)]
    public async Task IssuedTier_UsesItsOwnStoreAndBindingAndStopsTheRuntime(
        string tier, string account, string key, int port)
    {
        string path = await DevWhertzingAiProxyK01Tests.CreateStoreAsync();
        byte[] before = System.IO.File.ReadAllBytes(path);

        var store = new DevWhertzingAiProxyK01Tests.ReadOnlyStoreFactory(path);
        var fixture = new DevActivationFixture(() => store.OpenCount);
        var issued = fixture.SelectedContext with
        {
            Tier = tier, Service = account, Account = account, Port = port.ToString(System.Globalization.CultureInfo.InvariantCulture),
        };
        await using var provider = fixture.CreateProvider(store, context: issued);
        var hosted = provider.GetRequiredService<AiProxyHostedTier>();
        Assert.Equal(key, hosted.StoreKey);
        Assert.Equal(port, hosted.Port);
        Assert.Equal(port, provider.GetRequiredService<AceOutpostProxyOptions>().Port);
        var activation = fixture.RequireHeldLifecycle(provider);
        Assert.False(activation.IsCaptureActive);

        // Real held parser and store validator reach the inert admission boundary, with no listener.
        await DevActivationFixture.ExpectRefusalAsync(activation);
        Assert.Equal(1, fixture.OpenCountAtBorrow);
        Assert.Equal(1, fixture.InertEffectsCount);
        Assert.Equal(0, fixture.ReadyCount);
        await activation.StopAsync(CancellationToken.None);
        await activation.StopAsync(CancellationToken.None);
        var reopened = new DevActivationFixture(() => store.OpenCount);
        await using var nextProvider = reopened.CreateProvider(store, context: issued);
        var next = reopened.RequireHeldLifecycle(nextProvider);
        await DevActivationFixture.ExpectRefusalAsync(next);
        Assert.Equal(1, reopened.BorrowCount);
        await next.StopAsync(CancellationToken.None);

        var validated = await AiProxyK01StoreValidator.ValidateAsync(store, hosted, CancellationToken.None);
        var calls = new System.Collections.Generic.List<string>();
        var runtime = new AiProxyLifecycle(store, validated, _ => calls.Add("start"),
            () => { calls.Add("stop"); return Task.CompletedTask; });
        await runtime.StartAsync(CancellationToken.None);
        await runtime.StopAsync(CancellationToken.None);
        Assert.Equal(new[] { "start", "stop" }, calls);
        Assert.Throws<InvalidOperationException>(() => { _ = runtime.StartAsync(CancellationToken.None); });
        Assert.Equal(before, System.IO.File.ReadAllBytes(path));
    }

    [Theory]
    [InlineData("Production", "AceOutpostService", true)]
    [InlineData("ExpWhertzing", "AceOutpostServiceDevWhertzing", true)]
    [InlineData("ExpWhertzing", "AceOutpostServiceExpWhertzing", false)]
    public async Task UnissuedOrCrossedService_RefusesBeforeOpeningTheStore(string tier, string service, bool issued)
    {
        string path = await DevWhertzingAiProxyK01Tests.CreateStoreAsync();
        var store = new DevWhertzingAiProxyK01Tests.ReadOnlyStoreFactory(path);
        var fixture = new DevActivationFixture(() => store.OpenCount);
        var context = fixture.SelectedContext with
        {
            Tier = tier, Service = service, Account = service, Port = "50056", Catalog = issued ? null : Guid.Empty,
        };
        await using var provider = fixture.CreateProvider(store, context: context);
        Assert.Throws<InvalidOperationException>(() => provider.GetRequiredService<IBoltOnLifecycle>());
        Assert.Equal(0, store.OpenCount);
        Assert.Equal(0, fixture.BorrowCount);
    }

    [Theory]
    [InlineData("ExpWhertzing", "AceOutpostServiceExpWhertzing", "50057")]
    [InlineData("Integration", "AceOutpostServiceIntegration", "50059")]
    [InlineData("QA", "AceOutpostServiceQA", "50056")]
    [InlineData("QA", "AceOutpostServiceQA", "50060")]
    [InlineData("DevWhertzing", "AceOutpostServiceDevWhertzing", "50058")]
    [InlineData("ExpWhertzing", "AceOutpostServiceExpWhertzing", "50055")]
    [InlineData("ExpWhertzing", "AceOutpostServiceExpWhertzing", "050056")]
    // The 0.1.7 ports (before decision A21) are refused for every tier.
    [InlineData("ExpWhertzing", "AceOutpostServiceExpWhertzing", "50360")]
    [InlineData("Integration", "AceOutpostServiceIntegration", "50361")]
    [InlineData("QA", "AceOutpostServiceQA", "50362")]
    public async Task WrongHostedPort_RefusedBeforeOpeningTheStore(string tier, string service, string port)
    {
        var fixture = new DevActivationFixture(() => throw new InvalidOperationException("No store access expected."));
        var context = fixture.SelectedContext with { Tier = tier, Service = service, Account = service, Port = port };

        var store = new Moq.Mock<IBoltOnHostFileConnectionFactory>(Moq.MockBehavior.Strict);
        await using var provider = fixture.CreateProvider(store.Object, context: context);

        Assert.Throws<InvalidOperationException>(() => provider.GetRequiredService<AiProxyHostedTier>());
        store.VerifyNoOtherCalls();
        Assert.Equal(0, fixture.BorrowCount);
    }

    [Fact]
    public void HostedPorts_MatchDecisionA21AndRefuseOtherTiersPorts()
    {
        Assert.Equal(50056, AceOutpostProxyOptions.HostedPortFor("experimental"));
        Assert.Equal(50057, AceOutpostProxyOptions.HostedPortFor("development"));
        Assert.Equal(50058, AceOutpostProxyOptions.HostedPortFor("integration"));
        Assert.Equal(50059, AceOutpostProxyOptions.HostedPortFor("qa"));
        Assert.Equal(50055, AceOutpostProxyOptions.DefaultPort);
        Assert.Throws<InvalidOperationException>(() => AceOutpostProxyOptions.HostedPortFor("production"));
        Assert.Throws<ArgumentOutOfRangeException>(() => new AceOutpostProxyOptions(port: 50360));
        Assert.Throws<ArgumentOutOfRangeException>(() => AceOutpostProxyOptions.ForHostedTier("experimental", 50057));
        Assert.Throws<ArgumentOutOfRangeException>(() => AceOutpostProxyOptions.ForHostedTier("experimental", 50360));
        Assert.Equal(50056, AceOutpostProxyOptions.ForHostedTier("experimental", 50056).Port);
    }
}
