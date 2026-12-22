#if AIPROXY_SQLITE_PINNED && AIPROXY_INTERNALS_VISIBLE
using System;
using System.Collections.Generic;
using System.Data.Common;
using System.Net;
using System.Reflection;
using System.Runtime.CompilerServices;
using System.Text;
using System.Threading;
using System.Threading.Tasks;
using ATAP.Utilities.BoltOnFoundation;
using ATAP.Utilities.BoltOns.AIProxy.UnitTests.TestSupport;
using FluentAssertions;
using Microsoft.Extensions.Logging;
using Microsoft.Extensions.Logging.Abstractions;
using Titanium.Web.Proxy.EventArguments;
using Titanium.Web.Proxy.Http;
using Xunit;
using static ATAP.Utilities.BoltOns.AIProxy.AiProxyWebSocketAdapterTests;
using static ATAP.Utilities.BoltOns.AIProxy.UnitTests.Sqlite.SqliteScratch;

namespace ATAP.Utilities.BoltOns.AIProxy.UnitTests.Sqlite;

/// <summary>Consent changes while traffic runs: observer, queue, consumer and a temporary store, without a listener.</summary>
public sealed class CaptureConsentLiveTests : IDisposable
{
    private const string FileName = "ConsentLive.sqlite";
    private const BindingFlags Members = BindingFlags.Instance | BindingFlags.Public | BindingFlags.NonPublic;
    private static readonly AiProxyCaptureSettings Active = new(Guid.Parse("10000000-0000-0000-0000-000000000254"));
    private static readonly ProxyRouteMatch HttpRoute = new("anthropic", "/v1/messages", "Conversation");
    private static readonly ProxyRouteMatch SocketRoute = new("openai-chatgpt-websocket", "/backend-api/codex/responses", "Conversation");
    private static readonly ProxyRouteMatch ConnectorRoute = new("openai-chatgpt-mcp", "/backend-api/ps/mcp", "Conversation");
    private readonly SqliteScratch scratch = new();
    private readonly TestConsent core = new();
    private readonly AiProxyCaptureObserver observer;
    private readonly ScratchFactory factory;

    public CaptureConsentLiveTests()
    {
        observer = new AiProxyCaptureObserver(4096, 8, 8, AiProxyCaptureSettings.Observes, core.Consent);
        factory = new ScratchFactory(scratch);
    }

    public void Dispose() => scratch.Dispose();

    [Theory]
    [InlineData(1, false)]
    [InlineData(1, true)]
    [InlineData(2, false)]
    [InlineData(2, true)]
    [InlineData(3, false)]
    [InlineData(3, true)]
    [InlineData(4, false)]
    [InlineData(4, true)]
    public async Task Withdrawal_AtAnyStep_StoresNothingOldAndTheNextConversationIsStored(int step, bool http2)
    {
        var session = HttpSession(http2);
        void WithdrawAt(int at)
        {
            if (at != step) return;
            core.Withdraw();
            core.Accept(); // accepted again before anything asked
        }

        observer.Admit(session, "claude-code", HttpRoute).Should().BeTrue();
        WithdrawAt(1);
        Body(session, "old", request: true);
        WithdrawAt(2);
        Body(session, "old", request: false);
        WithdrawAt(3);
        observer.CompleteHttp(session);
        WithdrawAt(4); // already queued

        observer.Active.Should().Be(0);
        observer.Dropped.Should().Be(0, "a withdrawal is not a failure");
        if (step == 4)
        {
            await StoreAsync(expected: 0);
            return;
        }

        observer.Completed.TryRead(out _).Should().BeFalse();
        Converse("new", http2);
        await StoreAsync(expected: 1);
        Prompt().Should().Be("new");
    }

    [Fact]
    public async Task NoConsentAtStart_ThenAccepted_IsCapturedWithoutARestart()
    {
        core.Withdraw();
        var refused = HttpSession(false);
        observer.Admit(refused, "claude-code", HttpRoute).Should().BeFalse();
        core.Accept();
        Body(refused, "old", request: true);
        Body(refused, "old", request: false);
        observer.CompleteHttp(refused);

        Converse("new", false);

        await StoreAsync(expected: 1);
        Prompt().Should().Be("new");
    }

    [Fact]
    public void ConsentError_CountsAsNoAndEndsOpenConversations()
    {
        var session = HttpSession(false);
        observer.Admit(session, "claude-code", HttpRoute).Should().BeTrue();
        core.Throws = true;
        observer.Admit(HttpSession(false), "claude-code", HttpRoute).Should().BeFalse();
        core.Throws = false;

        Body(session, "old", request: true);

        observer.Active.Should().Be(0, "the error raised the number, so the open conversation is no longer covered");
    }

    [Theory]
    [InlineData(false)]
    [InlineData(true)]
    public void OpenWebSocket_WithdrawnAndAcceptedAgain_IsCapturedOnlyFromTheNextConnection(bool http2)
    {
        var session = CreateSession(http2, http2 ? 200 : 101, null);
        observer.Admit(session, "codex", SocketRoute).Should().BeTrue();
        observer.SocketUpgrade(session);
        Turn(session, "first");
        observer.Completed.TryRead(out _).Should().BeTrue();

        core.Withdraw();
        core.Accept();
        Turn(session, "second");

        observer.Completed.TryRead(out _).Should().BeFalse();
        Attached(session).Should().BeFalse("AI Proxy stops listening; the connection itself is not touched");
        var next = CreateSession(http2, http2 ? 200 : 101, null);
        observer.Admit(next, "codex", SocketRoute).Should().BeTrue();
        observer.SocketUpgrade(next);
        Turn(next, "third");
        observer.Completed.TryRead(out _).Should().BeTrue();
    }

    [Fact]
    public void WebSocketOpenedWithoutConsent_IsNotCapturedAfterAcceptance()
    {
        core.Withdraw();
        var session = CreateSession(false, 101, null);
        observer.Admit(session, "codex", SocketRoute).Should().BeFalse();
        observer.SocketUpgrade(session);
        core.Accept();

        Turn(session, "first");

        Attached(session).Should().BeFalse();
        observer.Completed.TryRead(out _).Should().BeFalse();
    }

    [Fact]
    public async Task NoTraffic_TheRegularQuestionStillDropsOpenConversations()
    {
        observer.Admit(HttpSession(false), "claude-code", HttpRoute).Should().BeTrue();
        using var stop = new CancellationTokenSource();
        var watch = AiProxyAdmissionLifecycle.WatchConsentAsync(observer, TimeProvider.System, stop.Token);
        core.Withdraw();
        core.Accept();

        for (var i = 0; i < 100 && observer.Active != 0; i++)
        {
            await Task.Delay(100);
        }

        observer.Active.Should().Be(0);
        stop.Cancel();
        await watch;
    }

    [Fact]
    public async Task RegularQuestion_UsesUpCoresOneNo_ButQueuedConversationsAreStillDiscarded()
    {
        Converse("old-1", false);
        Converse("old-2", false);
        Converse("old-3", false);
        core.Withdraw();
        core.Accept();
        observer.DropWithdrawn();
        Converse("new", false);

        await StoreAsync(expected: 1);

        Prompt().Should().Be("new");
    }

    [Fact]
    public async Task WithdrawnAfterTheStoreOpened_WritesNothingAndIsNoFailure()
    {
        Converse("old", false);
        factory.AfterOpen = core.Withdraw;

        await StoreAsync(expected: 0);
    }

    [Fact]
    public async Task StopWithConsentWithdrawn_DoesNotWriteWhatIsQueued()
    {
        Converse("old", false);
        observer.Admit(HttpSession(false), "claude-code", HttpRoute).Should().BeTrue();
        core.Withdraw();

        await StoreAsync(expected: 0);

        observer.Dropped.Should().Be(0);
    }

    [Fact]
    public async Task StopWithConsent_StillWritesWhatIsQueued()
    {
        Converse("kept", false);

        await StoreAsync(expected: 1);
    }

    [Fact]
    public void CaptureOff_RunsNoCounters()
    {
        var logger = new AnyLogger();
        using var diagnostics = new AiProxyCaptureDiagnostics(logger, TimeProvider.System);
        core.Withdraw();
        var off = new AiProxyCaptureObserver(4096, 1, 1, AiProxyCaptureSettings.Observes, core.Consent, diagnostics);

        off.Admit(HttpSession(false), "claude-code", HttpRoute).Should().BeFalse();
        off.Admit(HttpSession(false), "codex", ConnectorRoute).Should().BeFalse();
        off.Admit(HttpSession(false), "codex", HttpRoute with { TrafficClass = "Telemetry" }).Should().BeFalse();
        off.Stop();
        diagnostics.Flush();

        logger.Entries.Should().Be(0);
        off.Dropped.Should().Be(0);
    }

    [Fact]
    public void ConnectorCalls_AreNotObserved()
    {
        observer.Admit(HttpSession(true), "codex", ConnectorRoute).Should().BeFalse();
        observer.Active.Should().Be(0);
    }

    [Fact]
    public void EveryNoRaisesTheNumber()
    {
        core.Consent.Ask(out var first).Should().BeTrue();
        core.Withdraw();
        core.Consent.Ask(out _).Should().BeFalse();
        core.Accept();

        core.Consent.IsAccepted().Should().BeTrue();
        core.Consent.StillCovers(first).Should().BeFalse();
    }

    private void Converse(string prompt, bool http2)
    {
        var session = HttpSession(http2);
        observer.Admit(session, "claude-code", HttpRoute).Should().BeTrue();
        Body(session, prompt, request: true);
        Body(session, prompt, request: false);
        observer.CompleteHttp(session);
    }

    private async Task StoreAsync(int expected)
    {
        observer.Stop();
        var consumer = new AiProxyCaptureConsumer(observer.Completed, factory, Active, core.Consent, NullLogger.Instance);
        await consumer.RunAsync(CancellationToken.None);

        consumer.Captured.Should().Be(expected);
        consumer.Failed.Should().Be(0);
        using var db = (Microsoft.Data.Sqlite.SqliteConnection)await factory.OpenAsync(CancellationToken.None);
        Scalar(db, "SELECT count(*) FROM AISupervisorExchange").Should().Be((long)expected);
        Scalar(db, "SELECT count(*) FROM AISupervisorPrompt").Should().Be((long)expected);
        Scalar(db, "SELECT count(*) FROM AISupervisorUpload").Should().Be((long)expected);
    }

    private object? Prompt()
    {
        using var db = scratch.Open(FileName);
        return Scalar(db, "SELECT SanitizedPrompt FROM AISupervisorPrompt");
    }

    private static byte[] Bytes(string prompt, bool request) => Encoding.UTF8.GetBytes(request
        ? $$"""{"model":"fixture","messages":[{"role":"user","content":"{{prompt}}"}]}"""
        : """{"id":"fixture-id","usage":{"input_tokens":1,"output_tokens":1}}""");

    private void Body(SessionEventArgs session, string prompt, bool request)
    {
        var bytes = Bytes(prompt, request);
        RequestResponseBase message = request ? session.HttpClient.Request : session.HttpClient.Response;
        message.ContentLength = bytes.Length;
        // The constructor needs a real client connection, which this fixture does not have.
        var args = (BeforeBodyWriteEventArgs)RuntimeHelpers.GetUninitializedObject(typeof(BeforeBodyWriteEventArgs));
        Set("Session", session);
        Set("BodyBytes", bytes);
        Set("IsLastChunk", true);
        observer.BodyWritten(args, request);

        void Set(string property, object value) =>
            typeof(BeforeBodyWriteEventArgs).GetField($"<{property}>k__BackingField", Members)!.SetValue(args, value);
    }

    private static SessionEventArgs HttpSession(bool http2)
    {
        var session = CreateSession(false, 200, null);
        var request = session.HttpClient.Request;
        request.Headers.RemoveHeader("Connection");
        request.Headers.RemoveHeader("Upgrade");
        typeof(Request).GetProperty("Method", Members)!.SetValue(request, "POST");
        typeof(RequestResponseBase).GetProperty("HttpVersion", Members)!.SetValue(request,
            http2 ? HttpVersion.Version20 : HttpVersion.Version11);
        session.HttpClient.Response.ContentType = "application/json";
        return session;
    }

    private static void Turn(SessionEventArgs session, string id)
    {
        Tap(session, true, $$"""{"type":"response.create","input":[{"role":"user","content":"{{id}}"}]}""", false);
        Tap(session, false, $$$"""{"type":"response.created","response":{"id":"{{{id}}}"}}""", false);
        Tap(session, false, $$$"""{"type":"response.completed","response":{"id":"{{{id}}}","status":"completed"}}""", false);
    }

    private sealed class AnyLogger : ILogger
    {
        internal int Entries { get; private set; }
        public IDisposable? BeginScope<TState>(TState state) where TState : notnull => null;
        public bool IsEnabled(LogLevel logLevel) => true;
        public void Log<TState>(LogLevel logLevel, EventId eventId, TState state, Exception? exception,
            Func<TState, Exception?, string> formatter) => Entries++;
    }

    private sealed class ScratchFactory(SqliteScratch scratch) : IBoltOnHostFileConnectionFactory
    {
        private bool provisioned;
        internal Action? AfterOpen { get; set; }

        public ValueTask<DbConnection> OpenAsync(CancellationToken cancellationToken)
        {
            var connection = scratch.Open(FileName);
            if (!provisioned)
            {
                ApplyLineage(connection);
                provisioned = true;
            }

            AfterOpen?.Invoke();
            return ValueTask.FromResult<DbConnection>(connection);
        }
    }
}
#endif