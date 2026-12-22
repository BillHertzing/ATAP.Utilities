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
    [InlineData("Experimental", "AceOutpostServiceExpWhertzing", "experimental", 50056)]
    [InlineData("Development", "AceOutpostServiceDevWhertzing", "development", 50057)]
    [InlineData("Integration", "AceOutpostServiceIntegration", "integration", 50058)]
    [InlineData("QA", "AceOutpostServiceQA", "qa", 50059)]
    [InlineData("Production", "AceOutpostService", "production", 50055)]
    public async Task IssuedTier_UsesItsOwnStoreAndBindingAndStopsTheRuntime(
        string tier, string account, string key, int port)
    {
        string path = await DevelopmentAiProxyK01Tests.CreateStoreAsync();
        byte[] before = System.IO.File.ReadAllBytes(path);

        var store = new DevelopmentAiProxyK01Tests.ReadOnlyStoreFactory(path);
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
    [InlineData("Production", "AceOutpostService", false)]
    [InlineData("Production", "AceOutpostServiceQA", true)]
    [InlineData("QA", "AceOutpostService", true)]
    [InlineData("Experimental", "AceOutpostServiceDevWhertzing", true)]
    [InlineData("Experimental", "AceOutpostServiceExpWhertzing", false)]
    public async Task UnissuedOrCrossedService_RefusesBeforeOpeningTheStore(string tier, string service, bool issued)
    {
        string path = await DevelopmentAiProxyK01Tests.CreateStoreAsync();
        var store = new DevelopmentAiProxyK01Tests.ReadOnlyStoreFactory(path);
        var fixture = new DevActivationFixture(() => store.OpenCount);
        // Each tier gets its own port, so only the service or the missing catalog id can cause the refusal.
        var port = AceOutpostProxyOptions.HostedPortFor(tier.ToLowerInvariant()).ToString(System.Globalization.CultureInfo.InvariantCulture);
        var context = fixture.SelectedContext with
        {
            Tier = tier, Service = service, Account = service, Port = port, Catalog = issued ? null : Guid.Empty,
        };
        await using var provider = fixture.CreateProvider(store, context: context);
        Assert.Throws<InvalidOperationException>(() => provider.GetRequiredService<IBoltOnLifecycle>());
        Assert.Equal(0, store.OpenCount);
        Assert.Equal(0, fixture.BorrowCount);
    }

    [Theory]
    [InlineData("Experimental", "AceOutpostServiceExpWhertzing", "50057")]
    [InlineData("Integration", "AceOutpostServiceIntegration", "50059")]
    [InlineData("QA", "AceOutpostServiceQA", "50056")]
    [InlineData("QA", "AceOutpostServiceQA", "50060")]
    [InlineData("QA", "AceOutpostServiceQA", "50055")]
    [InlineData("Production", "AceOutpostService", "50056")]
    [InlineData("Production", "AceOutpostService", "50059")]
    [InlineData("Production", "AceOutpostService", "050055")]
    [InlineData("Development", "AceOutpostServiceDevWhertzing", "50058")]
    [InlineData("Experimental", "AceOutpostServiceExpWhertzing", "50055")]
    [InlineData("Experimental", "AceOutpostServiceExpWhertzing", "050056")]
    // The 0.1.7 ports (before decision A21) are refused for every tier.
    [InlineData("Experimental", "AceOutpostServiceExpWhertzing", "50360")]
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

    // 0.1.9 (option B): the pre-0.1.9 developer tier names are refused even with the right service, account and port,
    // so a Core that was not renamed fails closed instead of matching. Level-cased spellings are refused too.
    [Theory]
    [InlineData("ExpWhertzing", "AceOutpostServiceExpWhertzing", "50056")]
    [InlineData("DevWhertzing", "AceOutpostServiceDevWhertzing", "50057")]
    [InlineData("experimental", "AceOutpostServiceExpWhertzing", "50056")]
    [InlineData("DEVELOPMENT", "AceOutpostServiceDevWhertzing", "50057")]
    [InlineData("production", "AceOutpostService", "50055")]
    public async Task PreRenameTierNames_RefusedBeforeOpeningTheStore(string tier, string service, string port)
    {
        var fixture = new DevActivationFixture(() => throw new InvalidOperationException("No store access expected."));
        var context = fixture.SelectedContext with { Tier = tier, Service = service, Account = service, Port = port };

        var store = new Moq.Mock<IBoltOnHostFileConnectionFactory>(Moq.MockBehavior.Strict);
        await using var provider = fixture.CreateProvider(store.Object, context: context);

        var refused = Assert.Throws<InvalidOperationException>(() => provider.GetRequiredService<AiProxyHostedTier>());
        Assert.Equal("AI Proxy is unavailable for this tier.", refused.Message);
        store.VerifyNoOtherCalls();
        Assert.Equal(0, fixture.BorrowCount);
    }

    // Bill, 2026-12-22: capture may be chosen on every tier. It stays off without both the opt-in and the accepted terms.
    [Theory]
    [InlineData("Experimental")]
    [InlineData("Development")]
    [InlineData("Integration")]
    [InlineData("QA")]
    [InlineData("Production")]
    public void Capture_NeedsTheOptInAndTheAcceptedTermsOnEveryTier(string tier)
    {
        Assert.True(IsActive("true", accepted: true));
        Assert.False(IsActive("true", accepted: false));
        Assert.False(IsActive("false", accepted: true));
        Assert.False(IsActive(null, accepted: true));

        bool IsActive(string? enabled, bool accepted)
        {
            var consents = new Moq.Mock<IBoltOnConsents>(Moq.MockBehavior.Strict);
            consents.Setup(value => value.IsAccepted("capture")).Returns(accepted);
            var configuration = new Moq.Mock<Microsoft.Extensions.Configuration.IConfiguration>();
            configuration.SetupGet(value => value[AiProxyCaptureSettings.EnabledKey]).Returns(enabled);
            var context = new Moq.Mock<IBoltOnContext>();
            context.SetupGet(value => value.Tier).Returns(tier);
            context.SetupGet(value => value.DeviceInstallationId).Returns(Guid.NewGuid());
            context.SetupGet(value => value.Configuration).Returns(configuration.Object);
            context.SetupGet(value => value.Consents).Returns(consents.Object);
            return AiProxyBoltOnDescriptor.CaptureSettings(context.Object).IsActive;
        }
    }

    [Fact]
    public void HostedPorts_MatchDecisionA21AndRefuseOtherTiersPorts()
    {
        Assert.Equal(50056, AceOutpostProxyOptions.HostedPortFor("experimental"));
        Assert.Equal(50057, AceOutpostProxyOptions.HostedPortFor("development"));
        Assert.Equal(50058, AceOutpostProxyOptions.HostedPortFor("integration"));
        Assert.Equal(50059, AceOutpostProxyOptions.HostedPortFor("qa"));
        Assert.Equal(50055, AceOutpostProxyOptions.HostedPortFor("production"));
        Assert.Throws<InvalidOperationException>(() => AceOutpostProxyOptions.HostedPortFor("unknown"));
        Assert.Throws<ArgumentOutOfRangeException>(() => AceOutpostProxyOptions.ForHostedTier("production", 50059));
        Assert.Throws<ArgumentOutOfRangeException>(() => new AceOutpostProxyOptions(port: 50360));
        Assert.Throws<ArgumentOutOfRangeException>(() => AceOutpostProxyOptions.ForHostedTier("experimental", 50057));
        Assert.Throws<ArgumentOutOfRangeException>(() => AceOutpostProxyOptions.ForHostedTier("experimental", 50360));
        Assert.Equal(50056, AceOutpostProxyOptions.ForHostedTier("experimental", 50056).Port);
    }
}
