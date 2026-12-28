#if AIPROXY_SQLITE_PINNED && AIPROXY_INTERNALS_VISIBLE
using System;
using System.Linq;
using System.Net.NetworkInformation;
using System.Reflection;
using System.Threading;
using System.Threading.Tasks;
using ATAP.Utilities.BoltOnFoundation;
using ATAP.Utilities.BoltOns.AIProxy.UnitTests.Development;
using ATAP.Utilities.BoltOns.AIProxy.UnitTests.Sqlite;
using ATAP.Utilities.BoltOns.AIProxy.UnitTests.TestSupport;
using FluentAssertions;
using Microsoft.Extensions.Logging.Abstractions;
using Moq;
using Xunit;
using static ATAP.Utilities.BoltOns.AIProxy.AiProxyWebSocketAdapterTests;
using static ATAP.Utilities.BoltOns.AIProxy.UnitTests.TestSupport.BindingFixture;

namespace ATAP.Utilities.BoltOns.AIProxy.UnitTests.Admission;

/// <summary>
/// What <see cref="AiProxyAdmissionLifecycle"/> connects when it starts capture (CL-D22-79, section 2). The lifecycle really
/// starts, on a free loopback port with an in-memory CA; nothing connects to it. The tests use the observer it made itself.
/// </summary>
public sealed class AdmissionLifecycleCaptureTests
{
    private static readonly ProxyRouteMatch Conversation =
        new("openai-chatgpt-websocket", "/backend-api/codex/responses", "Conversation");

    [Fact]
    public async Task StartedLifecycle_DoesNotObserveCodexConnectorCalls()
    {
        AceOutpostProxyRoutePolicy.LoadEmbedded().TryMatchProvider("codex", "https://chatgpt.com/backend-api/ps/mcp",
            ProxyRequestMethod.Post, ProxyRequestTransport.Http, 1, null, out var connector).Should().BeTrue("connector calls are forwarded");
        connector.TrafficClass.Should().Be("Conversation", "otherwise the traffic class alone would refuse the call");
        using var trust = new Trust();
        await using var lifecycle = await StartAsync(trust, new TestConsent());
        var observer = ObserverOf(lifecycle);

        observer.Admit(CreateSession(false, 101, null), "codex", connector).Should().BeFalse("the terms say connector calls are not recorded");
        observer.Active.Should().Be(0);
        observer.Admit(CreateSession(false, 101, null), "codex", Conversation).Should().BeTrue("capture itself is on");
    }

    [Fact]
    public async Task StartedLifecycle_AsksForConsentRegularly_AndDropsAnOpenConversationWithoutTraffic()
    {
        var core = new TestConsent();
        using var trust = new Trust();
        await using var lifecycle = await StartAsync(trust, core);
        var observer = ObserverOf(lifecycle);
        observer.Admit(CreateSession(false, 101, null), "codex", Conversation).Should().BeTrue();

        core.Withdraw();
        core.Accept(); // accepted again before anything asked

        for (var i = 0; i < 100 && observer.Active != 0; i++)
        {
            await Task.Delay(100);
        }

        observer.Active.Should().Be(0, "only the regular question can notice this without traffic");
    }

    private static async Task<AiProxyAdmissionLifecycle> StartAsync(Trust trust, TestConsent core)
    {
        var lifecycle = new AiProxyAdmissionLifecycle(trust,
            new DevelopmentAiProxyK01Tests.ReadOnlyStoreFactory(await DevelopmentAiProxyK01Tests.CreateStoreAsync()),
            new AceOutpostProxyOptions(port: FreePort()), AceOutpostProxyRoutePolicy.LoadEmbedded(),
            NullLogger<AiProxyAdmissionLifecycle>.Instance, FixtureReleaseVersion,
            new("development", 50057, DevActivationFixture.DevelopmentSid), new AiProxyCaptureSettings(Guid.NewGuid()),
            core.Consent, Mock.Of<IBoltOnUploadOutbox>(), TimeProvider.System);
        await lifecycle.StartAsync(CancellationToken.None);
        return lifecycle;
    }

    // The lifecycle keeps its observer private: lifecycle -> owned runtime -> Titanium runtime -> observer.
    private static AiProxyCaptureObserver ObserverOf(AiProxyAdmissionLifecycle lifecycle)
    {
        var owned = lifecycle.GetType().GetField("active", BindingFlags.Instance | BindingFlags.NonPublic)!.GetValue(lifecycle)!;
        return Held<AiProxyCaptureObserver>(Held<TitaniumAceOutpostProxyRuntime>(owned));
    }

    private static T Held<T>(object owner) => (T)owner.GetType().GetFields(BindingFlags.Instance | BindingFlags.NonPublic)
        .Single(field => field.FieldType == typeof(T)).GetValue(owner)!;

    // Above the ports of the tiers. The other lifecycle tests look at ports up to 50019.
    private static int FreePort()
    {
        var used = IPGlobalProperties.GetIPGlobalProperties().GetActiveTcpListeners().Select(static listener => listener.Port).ToHashSet();
        return Enumerable.Range(50060, 40).First(port => !used.Contains(port));
    }

    private sealed class Trust : IAceOutpostProxyTrustAdmission, IAceOutpostProxyClientAuthenticator, IAsyncDisposable, IDisposable
    {
        private readonly System.Security.Cryptography.X509Certificates.X509Certificate2 authority = TestPki.CreateRoot();

        public ValueTask<ProxyTrustResult> AcquireAsync(string releaseVersion, CancellationToken cancellationToken) =>
            ValueTask.FromResult(new ProxyTrustResult(new ProxyOwnedTrust(new AceOutpostProxyTrustAdapters(this, authority), this),
                "OK", ["PASS", "PASS", "PASS"], true));

        // No client is ever admitted.
        public ValueTask<string?> AuthenticateAsync(string userName, string password, CancellationToken cancellationToken) =>
            ValueTask.FromResult<string?>(null);

        public ValueTask DisposeAsync() => ValueTask.CompletedTask;

        public void Dispose() => authority.Dispose();
    }
}
#endif