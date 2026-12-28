#if AIPROXY_INTERNALS_VISIBLE
using System;
using System.Collections.Generic;
using System.Linq;
using System.Text;
using ATAP.Utilities.BoltOns.AIProxy.UnitTests.TestSupport;
using ATAP.Utilities.BoltOns.AIProxy.UnitTests.Usage;
using Microsoft.Extensions.Logging;
using Titanium.Web.Proxy.EventArguments;
using Xunit;
using static ATAP.Utilities.BoltOns.AIProxy.AiProxyWebSocketAdapterTests;

namespace ATAP.Utilities.BoltOns.AIProxy.UnitTests;

/// <summary>Captured text never holds more than its limits, and losing text for memory keeps the token counts.</summary>
public sealed class CaptureMemoryLimitTests
{
    private const int MiB = 1024 * 1024;
    private static readonly ProxyRouteMatch Claude = new("anthropic", "/v1/messages", "Conversation");
    private static readonly ProxyRouteMatch Codex = new("openai-chatgpt-websocket", "/backend-api/codex/responses", "Conversation");
    private static readonly AiProxyCaptureSettings Active = new(Guid.Parse("10000000-0000-0000-0000-000000000139"));
    private const string Answer = """{"type":"message","id":"msg-1","usage":{"input_tokens":5,"output_tokens":8,"cache_read_input_tokens":2}}""";

    [Fact]
    public void ProductLimits_Are64MiBInTotal_AndEachHoldsTheLargestConversation()
    {
        Assert.Equal(64L * MiB, AiProxyAdmissionLifecycle.CaptureMaximumRunningBytes + AiProxyAdmissionLifecycle.CaptureMaximumWaitingBytes);
        Assert.True(AiProxyAdmissionLifecycle.CaptureMaximumWaitingBytes >= 2L * AiProxyAdmissionLifecycle.CaptureMaximumBytes);
        Assert.True(AiProxyAdmissionLifecycle.CaptureMaximumRunningBytes >= 2L * AiProxyAdmissionLifecycle.CaptureMaximumBytes);
    }

    /// <summary>A store that does not take anything: the product's own limits, with requests of the largest size.</summary>
    [Fact]
    public void StalledStore_KeepsTheLimitAndAllTokenCounts_AndRecovers()
    {
        var log = new CounterLog();
        using var diagnostics = new AiProxyCaptureDiagnostics(log, TimeProvider.System);
        var observer = new AiProxyCaptureObserver(AiProxyAdmissionLifecycle.CaptureMaximumBytes, 8, 256,
            AiProxyCaptureSettings.Observes, TestConsent.Yes, diagnostics);
        for (int i = 0; i < 8; i++)
        {
            Exchange(observer, Request(4 * MiB));
            Assert.InRange(observer.WaitingBytes, 1, AiProxyAdmissionLifecycle.CaptureMaximumWaitingBytes);
            Assert.Equal(0, observer.RunningBytes);
        }

        diagnostics.Flush();
        Assert.Contains("Anthropic/Http1/QueueFull=5", log.Text);
        Assert.Equal(0, observer.Dropped);
        var items = ReadAll(observer);
        Assert.Equal(0, observer.WaitingBytes);
        Assert.Equal(8, items.Count);
        Assert.All(items, AssertHttpTokens);
        Assert.Equal(3, items.Count(item => item.Request.Status == "Stored"));
        Assert.All(items.Skip(3), item =>
        {
            Assert.Equal(4 * MiB, item.Request.ObservedBytes);
            var row = AiProxyCaptureMapper.Map(item, Active, DateTimeOffset.UtcNow);
            Assert.Null(row.Prompt);
            Assert.Equal("TooLarge", row.Request!.Payload.CaptureStatusCode);
            Assert.Equal("CaptureMemoryLimit", row.Request.Payload.CaptureReasonCode);
            Assert.Equal("Complete", row.Usage.AvailabilityCode);
        });

        // Space is free again.
        Exchange(observer, Request(4 * MiB));
        Assert.Equal("Stored", Assert.Single(ReadAll(observer)).Request.Status);
        observer.Stop();
    }

    [Fact]
    public void FullQueue_StillDropsTheWholeConversation_AndKeepsTheCountRight()
    {
        var observer = new AiProxyCaptureObserver(MiB, 8, 1, AiProxyCaptureSettings.Observes, TestConsent.Yes);
        Exchange(observer, Request(1_000));
        long one = observer.WaitingBytes;
        Exchange(observer, Request(1_000));

        Assert.Equal(1, observer.Dropped);
        Assert.Equal(one, observer.WaitingBytes);
        Assert.Single(ReadAll(observer));
        Assert.Equal(0, observer.WaitingBytes);
        observer.Stop();
    }

    [Fact]
    public void RunningConversations_TheLargestLosesItsText_AndEveryoneKeepsTokens()
    {
        var observer = new AiProxyCaptureObserver(MiB, 8, 8, AiProxyCaptureSettings.Observes, TestConsent.Yes,
            maximumRunningBytes: 200_000);
        var large = Open(observer);
        CompressedUsageTests.Write(observer, large, [Request(150_000)], request: true);
        var small = Open(observer);
        CompressedUsageTests.Write(observer, small, [Request(100_000)], request: true);
        Assert.InRange(observer.RunningBytes, 100_000, 200_000);

        foreach (var session in new[] { large, small })
        {
            CompressedUsageTests.Write(observer, session, [Encoding.UTF8.GetBytes(Answer)], request: false);
            observer.CompleteHttp(session);
        }

        Assert.Equal(0, observer.RunningBytes);
        var items = ReadAll(observer);
        Assert.Equal(2, items.Count);
        Assert.All(items, AssertHttpTokens);
        Assert.Equal(("TooLarge", ProxyObservedBody.MemoryLimit, 150_000L),
            (items[0].Request.Status, items[0].Request.Reason, items[0].Request.ObservedBytes));
        Assert.Equal("Stored", items[1].Request.Status);
        observer.Stop();
    }

    [Fact]
    public void RunningAnswersAboveTheLimit_AreReleasedToo_AndLateDataIsNotKept()
    {
        var observer = new AiProxyCaptureObserver(MiB, 8, 8, AiProxyCaptureSettings.Observes, TestConsent.Yes,
            maximumRunningBytes: 50_000);
        var session = Open(observer);
        CompressedUsageTests.Write(observer, session, [Request(1_000)], request: true);
        var part = new byte[30_000];
        CompressedUsageTests.Write(observer, session, [part, part, part, part], request: false);
        Assert.InRange(observer.RunningBytes, 0, 50_000);
        observer.CompleteHttp(session);

        var item = Assert.Single(ReadAll(observer));
        Assert.Equal((ProxyObservedBody.MemoryLimit, 120_000L), (item.Response.Reason, item.Response.ObservedBytes));
        Assert.Equal("BodyTooLarge", item.Usage!.AvailabilityReason);
        observer.Stop();
    }

    [Fact]
    public void SocketAboveTheLimit_LosesOnlyText_AndTheConnectionStaysObserved()
    {
        var observer = new AiProxyCaptureObserver(MiB, 8, 8, static (_, _) => true, TestConsent.Yes, maximumRunningBytes: 20_000);
        var session = Socket(observer);
        Turn(session, "r1", 30_000);
        Turn(session, "r2", 1_000);

        var items = ReadAll(observer);
        Assert.Equal(["r1", "r2"], items.Select(item => item.ResponseId));
        Assert.All(items, item => Assert.Equal(7L, item.Usage!.RequestTokens));
        Assert.Equal(("TooLarge", ProxyObservedBody.MemoryLimit), (items[0].Request.Status, items[0].Request.Reason));
        Assert.True(items[0].Request.ObservedBytes > 30_000);
        Assert.Equal("Stored", items[1].Request.Status);
        Assert.True(Attached(session));
        Assert.Equal(0, observer.RunningBytes);
        observer.Stop();
    }

    /// <summary>The request is complete and readable, so it is no warm-up, also when no output message follows.</summary>
    [Fact]
    public void ReleasedExchange_IsPublishedWithItsReasonAndSizes()
    {
        var exchange = new AiProxyWebSocketExchange(MiB);
        Assert.False(exchange.ReleaseText());
        byte[] create = Encoding.UTF8.GetBytes("""{"type":"response.create","input":"text"}""");
        exchange.Accept(create, outgoing: true, DateTimeOffset.UtcNow);
        Assert.Equal(create.Length, exchange.HeldBytes);
        Assert.True(exchange.ReleaseText());
        Assert.Equal(0, exchange.HeldBytes);
        exchange.Accept(Encoding.UTF8.GetBytes(Created("r1")), outgoing: false, DateTimeOffset.UtcNow);
        var completion = exchange.Accept(Encoding.UTF8.GetBytes(Completed("r1")), outgoing: false, DateTimeOffset.UtcNow).Completion!;
        Assert.Equal((ProxyObservedBody.MemoryLimit, (long)create.Length), (completion.Request.Reason, completion.Request.ObservedBytes));
        Assert.Equal("Stored", completion.Response.Status);
    }

    [Fact]
    public void WithdrawnAndStoppedConversations_ReleaseTheirShare()
    {
        var observer = new AiProxyCaptureObserver(MiB, 8, 8, AiProxyCaptureSettings.Observes, TestConsent.Yes);
        CompressedUsageTests.Write(observer, Open(observer), [Request(5_000)], request: true);
        Assert.True(observer.RunningBytes >= 5_000);
        observer.Stop();
        Assert.Equal(0, observer.RunningBytes);
    }

    /// <summary>An HTTP answer above the size limit: the record and the prompt stay, the counts cannot be read.</summary>
    [Theory]
    [InlineData(0, "Complete", null, "PolicyOmitted")]
    [InlineData(1, "Missing", "BodyTooLarge", ProxyObservedBody.OverCaptureLimit)]
    public void HttpAnswerAtAndAbove4MiB(int extra, string availability, string? usageReason, string captureReason)
    {
        const int limit = AiProxyAdmissionLifecycle.CaptureMaximumBytes;
        var observer = new AiProxyCaptureObserver(limit, 8, 8, AiProxyCaptureSettings.Observes, TestConsent.Yes);
        byte[] body = Encoding.UTF8.GetBytes(Answer.PadRight(limit + extra));
        var session = Open(observer);
        CompressedUsageTests.Write(observer, session, [Request(1_000)], request: true);
        CompressedUsageTests.Write(observer, session, body.Chunk(64 * 1024).ToArray(), request: false);
        observer.CompleteHttp(session);

        var row = AiProxyCaptureMapper.Map(Assert.Single(ReadAll(observer)), Active, DateTimeOffset.UtcNow);
        Assert.Equal("synthetic", row.Prompt!.SanitizedPrompt);
        Assert.Equal(body.Length, row.Response!.Payload.ObservedByteCount);
        Assert.Equal(captureReason, row.Response.Payload.CaptureReasonCode);
        Assert.Equal((availability, usageReason), (row.Usage.AvailabilityCode, row.Usage.AvailabilityReason));
        observer.Stop();
    }

    private static void Exchange(AiProxyCaptureObserver observer, byte[] request)
    {
        var session = Open(observer);
        CompressedUsageTests.Write(observer, session, [request], request: true);
        CompressedUsageTests.Write(observer, session, [Encoding.UTF8.GetBytes(Answer)], request: false);
        observer.CompleteHttp(session);
    }

    private static SessionEventArgs Open(AiProxyCaptureObserver observer)
    {
        var session = CompressedUsageTests.HttpSession(stream: false);
        Assert.True(observer.Admit(session, "claude-code", Claude));
        return session;
    }

    private static byte[] Request(int size)
    {
        const string head = """{"messages":[{"role":"user","content":"synthetic"}],"pad":" """;
        return Encoding.UTF8.GetBytes(head + new string('x', size - head.Length - 2) + "\"}");
    }

    private static SessionEventArgs Socket(AiProxyCaptureObserver observer)
    {
        var session = CreateSession(http2: false, 101, null);
        observer.Admit(session, "codex", Codex);
        observer.SocketUpgrade(session);
        return session;
    }

    private static void Turn(SessionEventArgs session, string id, int size)
    {
        Tap(session, true, "{\"type\":\"response.create\",\"input\":\"" + new string('x', size) + "\"}", false);
        Tap(session, false, Created(id), false);
        Tap(session, false, "{\"type\":\"response.output_text.delta\",\"response_id\":\"" + id + "\",\"delta\":\"y\"}", false);
        Tap(session, false, Completed(id), false);
    }

    private static string Created(string id) => "{\"type\":\"response.created\",\"response\":{\"id\":\"" + id + "\"}}";

    private static string Completed(string id) => "{\"type\":\"response.completed\",\"response\":{\"id\":\"" + id +
        "\",\"status\":\"completed\",\"usage\":{\"input_tokens\":7,\"output_tokens\":3,\"total_tokens\":10}}}";

    private static void AssertHttpTokens(ProxyObservedConversation item)
    {
        Assert.Equal("Complete", item.Usage!.AvailabilityCode);
        Assert.Equal((7L, 8L), (item.Usage.RequestTokens!.Value, item.Usage.ResponseTokens!.Value));
    }

    private static List<ProxyObservedConversation> ReadAll(AiProxyCaptureObserver observer)
    {
        var items = new List<ProxyObservedConversation>();
        while (observer.Completed.TryRead(out var item)) items.Add(item);
        return items;
    }

    private sealed class CounterLog : ILogger
    {
        internal string Text { get; private set; } = "";
        public IDisposable? BeginScope<TState>(TState state) where TState : notnull => null;
        public bool IsEnabled(LogLevel logLevel) => true;
        public void Log<TState>(LogLevel logLevel, EventId eventId, TState state, Exception? exception,
            Func<TState, Exception?, string> formatter) => Text += formatter(state, exception) + "\n";
    }
}
#endif
