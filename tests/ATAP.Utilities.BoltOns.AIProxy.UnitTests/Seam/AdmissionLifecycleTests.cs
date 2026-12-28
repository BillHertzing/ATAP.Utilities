#if AIPROXY_INTERNALS_VISIBLE
using System;
using System.Collections.Generic;
using System.Data.Common;
using System.Linq;
using System.Net.NetworkInformation;
using System.Net.Sockets;
using System.Security.Cryptography;
using System.Security.Cryptography.X509Certificates;
using System.Text.Json;
using System.Threading;
using System.Threading.Tasks;
using ATAP.Utilities.BoltOnFoundation;
using ATAP.Utilities.BoltOns.AIProxy.UnitTests.Development;
using ATAP.Utilities.BoltOns.AIProxy.UnitTests.TestSupport;
using FluentAssertions;
using Microsoft.Extensions.Logging;
using Xunit;
using static ATAP.Utilities.BoltOns.AIProxy.UnitTests.TestSupport.BindingFixture;

namespace ATAP.Utilities.BoltOns.AIProxy.UnitTests.Admission;

/// <summary>
/// ProxyAdmissionVerification lifecycle scenarios. Every scenario fails before readiness, so no listener
/// is expected to open; the tests assert that. Trust, admission and SQLite are in-memory fakes, and the
/// certificate is an ephemeral in-process key that is never stored.
/// Compiled only when AIProxyInternalsVisible=true (needs InternalsVisibleTo on the product assembly).
/// </summary>
public sealed class AdmissionLifecycleTests
{
    [Fact]
    public async Task StartAsync_RejectedAdmission_NeverOpensListenerAndSanitizesClientStatus()
    {
        // Arrange
        var store = new ATAP.Utilities.BoltOns.AIProxy.UnitTests.Sqlite.DevelopmentAiProxyK01Tests.ReadOnlyStoreFactory(
            await ATAP.Utilities.BoltOns.AIProxy.UnitTests.Sqlite.DevelopmentAiProxyK01Tests.CreateStoreAsync());
        var logger = new CaptureLogger();
        var port = FindFixturePort();
        var result = new ProxyTrustResult(null, SyntheticRedactionCanary, ["FAIL", SyntheticRedactionCanary, "SKIP"], false);
        await using var lifecycle = NewLifecycle(Admission(_ => ValueTask.FromResult(result)), store, logger, port);

        // Act
        await ExpectSanitizedStartFailureAsync(lifecycle, CancellationToken.None);

        // Assert
        store.OpenCount.Should().Be(1, "store verification precedes trust");
        IsListening(port).Should().BeFalse("rejected admission never opens the listener");
        var gate = ReadEvent(logger, 0, "FAIL", "ADMISSION_UNAVAILABLE");
        gate.GetProperty("clients").EnumerateObject().Select(client => client.Value.GetString())
            .Should().Equal(["FAIL", "SKIP", "SKIP"], "unknown client status is sanitized");
        logger.Events.Should().HaveCount(1, "rejected admission publishes no Ready event");
    }

    [Fact]
    public async Task StartAsync_DatabaseFailurePrecedesTrustAndKeepsListenerClosed()
    {
        var factory = new ThrowingDatabaseFactory();
        var logger = new CaptureLogger();
        var port = FindFixturePort();
        int acquisitions = 0;
        await using var lifecycle = NewLifecycle(Admission(_ =>
        {
            acquisitions++;
            throw new InvalidOperationException("Unexpected trust acquisition");
        }), factory, logger, port);

        await ExpectSanitizedStartFailureAsync(lifecycle, CancellationToken.None);

        factory.Calls.Should().Be(1);
        acquisitions.Should().Be(0);
        IsListening(port).Should().BeFalse();
        ReadEvent(logger, 0, "FAIL", "ADMISSION_UNAVAILABLE");
        logger.Events.Should().HaveCount(1);
    }

    [Fact]
    public async Task StartAsync_CanceledAdmission_StaysClosed()
    {
        // Arrange
        var factory = new ThrowingDatabaseFactory();
        var logger = new CaptureLogger();
        var port = FindFixturePort();
        using var cancellation = new CancellationTokenSource();
        cancellation.Cancel();
        await using var lifecycle = NewLifecycle(Admission(token => ValueTask.FromCanceled<ProxyTrustResult>(token)), factory, logger, port);

        // Act
        await ExpectSanitizedStartFailureAsync(lifecycle, cancellation.Token);

        // Assert
        ReadEvent(logger, 0, "FAIL", "CANCELED");
        factory.Calls.Should().Be(0);
        IsListening(port).Should().BeFalse("canceled admission stays closed");
    }

    // Hand-written fakes, as in the harness: Moq cannot proxy these internal interfaces without a second
    // InternalsVisibleTo("DynamicProxyGenAssembly2") on the product, which is not worth a product change.
    private static IAceOutpostProxyTrustAdmission Admission(Func<CancellationToken, ValueTask<ProxyTrustResult>> acquire) =>
        new FixtureAdmission(acquire);

    private sealed class FixtureAdmission(Func<CancellationToken, ValueTask<ProxyTrustResult>> acquire) : IAceOutpostProxyTrustAdmission
    {
        public ValueTask<ProxyTrustResult> AcquireAsync(string releaseVersion, CancellationToken cancellationToken) => acquire(cancellationToken);
    }

    private sealed class NeverAuthenticate : IAceOutpostProxyClientAuthenticator
    {
        public ValueTask<string?> AuthenticateAsync(string userName, string password, CancellationToken cancellationToken) =>
            ValueTask.FromResult<string?>(null);
    }

    private static AiProxyAdmissionLifecycle NewLifecycle(IAceOutpostProxyTrustAdmission admission,
        IBoltOnHostFileConnectionFactory factory, CaptureLogger logger, int port) =>
        new(admission, factory, new AceOutpostProxyOptions(port: port), AceOutpostProxyRoutePolicy.LoadEmbedded(), logger, FixtureReleaseVersion, new("development", 50057, DevActivationFixture.DevelopmentSid),
            AiProxyCaptureSettings.Disabled, TestConsent.No, null, TimeProvider.System);

    private static async Task ExpectSanitizedStartFailureAsync(AiProxyAdmissionLifecycle lifecycle, CancellationToken token)
    {
        var start = async () => await lifecycle.StartAsync(token);

        var failure = (await start.Should().ThrowAsync<InvalidOperationException>("the failing admission fixture must not reach readiness")).Which;

        failure.InnerException.Should().BeNull("optional startup failure exposes only a sanitized exception");
        failure.Message.Should().NotContain(SyntheticRedactionCanary);
    }

    private static JsonElement ReadEvent(CaptureLogger logger, int index, string result, string reason)
    {
        const string prefix = "AceOutpost.ProxyAdmission ";
        var entry = logger.Events[index];
        entry.Id.Should().Be(42110);
        entry.Text.Should().StartWith(prefix).And.NotContain(SyntheticRedactionCanary,
            "redacted Application admission event matches the Installer contract");
        using var parsed = JsonDocument.Parse(entry.Text[prefix.Length..]);
        var data = parsed.RootElement;
        data.GetProperty("schemaVersion").GetInt32().Should().Be(1);
        data.GetProperty("processId").GetInt32().Should().Be(Environment.ProcessId);
        data.GetProperty("processStartedUtc").GetDateTimeOffset().Should().BeOnOrBefore(data.GetProperty("occurredUtc").GetDateTimeOffset());
        data.GetProperty("productCode").GetString().Should().Be(AceOutpostProxyProductionBinding.ProductCode);
        data.GetProperty("releaseVersion").GetString().Should().Be(FixtureReleaseVersion);
        data.GetProperty("result").GetString().Should().Be(result);
        data.GetProperty("reasonCode").GetString().Should().Be(reason);
        data.GetProperty("bootstrapDisabled").GetBoolean().Should().BeTrue();
        return data.Clone();
    }

    private static int FindFixturePort()
    {
        // Read-only probe of active listeners; nothing is bound here.
        for (var port = 50019; port >= 50000; port--)
        {
            if (!IsListening(port)) return port;
        }

        throw new InvalidOperationException("No loopback fixture port is free.");
    }

    private static bool IsListening(int port) => IPGlobalProperties.GetIPGlobalProperties().GetActiveTcpListeners()
        .Any(listener => listener.Port == port && listener.AddressFamily == AddressFamily.InterNetwork);

    private sealed class ThrowingDatabaseFactory : IBoltOnHostFileConnectionFactory
    {
        internal int Calls { get; private set; }

        public ValueTask<DbConnection> OpenAsync(CancellationToken cancellationToken)
        {
            Calls++;
            return ValueTask.FromException<DbConnection>(new InvalidOperationException(SyntheticRedactionCanary));
        }
    }

    private sealed class DisposalProbe : IAsyncDisposable
    {
        internal int Calls { get; private set; }

        public ValueTask DisposeAsync()
        {
            Calls++;
            return ValueTask.CompletedTask;
        }
    }

    private sealed class CaptureLogger : ILogger<AiProxyAdmissionLifecycle>
    {
        internal List<(int Id, string Text)> Events { get; } = new();

        public IDisposable? BeginScope<TState>(TState state) where TState : notnull => null;

        public bool IsEnabled(LogLevel logLevel) => true;

        public void Log<TState>(LogLevel logLevel, EventId eventId, TState state, Exception? exception,
            Func<TState, Exception?, string> formatter) => Events.Add((eventId.Id, formatter(state, exception)));
    }
}
#endif
