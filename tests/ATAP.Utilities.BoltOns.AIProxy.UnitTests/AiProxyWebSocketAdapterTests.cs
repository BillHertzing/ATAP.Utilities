#if AIPROXY_INTERNALS_VISIBLE
using System;
using System.Buffers.Binary;
using System.Collections.Generic;
using System.IO;
using System.IO.Compression;
using System.Linq;
using System.Net;
using System.Reflection;
using System.Runtime.CompilerServices;
using System.Text;
using Microsoft.Extensions.Logging;
using Titanium.Web.Proxy.EventArguments;
using Titanium.Web.Proxy.Http;
using ATAP.Utilities.BoltOns.AIProxy.UnitTests.TestSupport;
using Xunit;

namespace ATAP.Utilities.BoltOns.AIProxy;

/// <summary>
/// The actual Titanium session and data-tap methods without a proxy, socket or service.
/// Mirrors the D20-104 signed-binary session fixture, then admits through the public product seam.
/// </summary>
public sealed class AiProxyWebSocketAdapterTests
{
    private const BindingFlags PrivateInstance = BindingFlags.Instance | BindingFlags.Public | BindingFlags.NonPublic;
    private const string Extension = "permessage-deflate; client_no_context_takeover; server_no_context_takeover";
    private static readonly ProxyRouteMatch Route = new("openai-chatgpt-websocket", "/backend-api/codex/responses", "Conversation");
    private static readonly Type SessionBase = typeof(SessionEventArgs).BaseType!;
    private const string RequestText = """{"type":"response.create","input":[{"role":"user","content":"synthetic adapter test"}]}""";
    private const string CreatedText = """{"type":"response.created","response":{"id":"fixture-response"}}""";
    private const string CompleteText = """{"type":"response.completed","response":{"id":"fixture-response","status":"completed","usage":{"input_tokens":7,"output_tokens":3,"total_tokens":10}}}""";

    [Theory]
    [InlineData(false)]
    [InlineData(true)]
    public void CaptureHandshakeDeclinesAllOffersAndObservesUncompressedCodexConversation(bool http2)
    {
        var session = CreateSession(http2, http2 ? 200 : 101, null);
        var request = session.HttpClient.Request;
        request.Headers.AddHeader("Sec-WebSocket-Extensions", "permessage-deflate");
        request.Headers.AddHeader("sec-websocket-extensions", "synthetic-other");
        request.Headers.AddHeader("Authorization", "synthetic-auth-marker");
        request.Headers.AddHeader("Sec-WebSocket-Protocol", "synthetic-subprotocol");
        session.HttpClient.Response.Headers.AddHeader("X-Test-Response", "synthetic-response-marker");
        var observer = new AiProxyCaptureObserver(4096, 2, 4, static (_, _) => true, TestConsent.Yes);

        TitaniumAceOutpostProxyRuntime.PrepareCaptureHandshake(session, "codex", Route, observer);

        Assert.Empty(request.Headers.GetHeaders("Sec-WebSocket-Extensions") ?? []);
        Assert.Equal("synthetic-auth-marker", request.Headers.GetFirstHeader("Authorization")!.Value);
        Assert.Equal("synthetic-subprotocol", request.Headers.GetFirstHeader("Sec-WebSocket-Protocol")!.Value);
        Assert.Equal("synthetic-response-marker", session.HttpClient.Response.Headers.GetFirstHeader("X-Test-Response")!.Value);
        Assert.True(request.UpgradeToWebSocket);
        Assert.Equal(1, observer.Active);
        observer.SocketUpgrade(session);
        Assert.True(Attached(session));
        Tap(session, false, """{"type":"codex.rate_limits","synthetic":"not capture content"}""", false);
        Tap(session, true, RequestText, false);
        Tap(session, false, """{"type":"codex.response.metadata","response_id":"not-the-conversation"}""", false);
        Tap(session, false, """{"type":"response.metadata","response_id":"not-the-conversation","private":"never retained"}""", false);
        Tap(session, false, CreatedText, false);
        Tap(session, false, """{"type":"responsesapi.websocket_timing","timing_metrics":{"private":"never retained"}}""", false);
        Tap(session, false, """{"type":"codex.rate_limits","synthetic":"not capture content"}""", false);
        Tap(session, false, CompleteText, false);

        Assert.True(observer.Completed.TryRead(out var result));
        Assert.Equal("fixture-response", result!.ResponseId);
        Assert.Equal(http2 ? "WebSocketHttp2" : "WebSocketHttp1", result.Protocol);
        Assert.Equal(7L, result.Usage!.RequestTokens);
        Assert.Equal(3L, result.Usage.ResponseTokens);
        Assert.Equal(new[] {CreatedText, CompleteText}, result.Response.Messages.Select(Encoding.UTF8.GetString).ToArray());
        var settings = new AiProxyCaptureSettings(Guid.NewGuid());
        var mapped = AiProxyCaptureMapper.Map(result, settings, DateTimeOffset.UtcNow);
        Assert.Equal("synthetic adapter test", mapped.Prompt!.SanitizedPrompt);
        Assert.False(observer.Completed.TryRead(out _));
        observer.CompleteHttp(session);
        observer.Stop();
    }

    [Theory]
    [InlineData("codex", "openai-chatgpt-websocket", "/backend-api/codex/responses", "Conversation", false, true)]
    [InlineData("claude-code", "openai-chatgpt-websocket", "/backend-api/codex/responses", "Conversation", true, true)]
    [InlineData("codex", "openai-chatgpt-mcp", "/backend-api/ps/mcp", "Conversation", true, true)]
    [InlineData("codex", "openai-chatgpt-websocket", "/backend-api/codex/responses/other", "Conversation", true, true)]
    [InlineData("codex", "openai-chatgpt-websocket", "/backend-api/codex/responses", "Telemetry", true, true)]
    [InlineData("codex", "openai-chatgpt-websocket", "/backend-api/codex/responses", "Conversation", true, false)]
    public void CaptureHandshakeIgnoresOtherClientsRoutesAndNonobservedRequests(string client, string provider,
        string path, string trafficClass, bool allowed, bool websocket)
    {
        var session = CreateSession(false, 101, Extension);
        var request = session.HttpClient.Request;
        if (!websocket)
        {
            request.Headers.RemoveHeader("Connection");
            request.Headers.RemoveHeader("Upgrade");
            typeof(Request).GetProperty("Method", PrivateInstance)!.SetValue(request, "POST");
            Assert.False(request.UpgradeToWebSocket);
        }

        var observer = new AiProxyCaptureObserver(4096, 2, 4, (_, _) => allowed, TestConsent.Yes);
        TitaniumAceOutpostProxyRuntime.PrepareCaptureHandshake(session, client, new(provider, path, trafficClass), observer);

        Assert.Equal(Extension, request.Headers.GetFirstHeader("Sec-WebSocket-Extensions")!.Value);
        Assert.Equal(Extension, session.HttpClient.Response.Headers.GetFirstHeader("Sec-WebSocket-Extensions")!.Value);
        observer.Stop();
    }

    [Fact]
    public void CaptureHandshakeLeavesOfferWhenObservationCapacityIsExhausted()
    {
        var observer = new AiProxyCaptureObserver(4096, 1, 4, static (_, _) => true, TestConsent.Yes);
        Assert.True(observer.Admit(CreateSession(false, 101, null), "codex", Route));
        var session = CreateSession(false, 101, Extension);
        TitaniumAceOutpostProxyRuntime.PrepareCaptureHandshake(session, "codex", Route, observer);

        Assert.Equal(Extension, session.HttpClient.Request.Headers.GetFirstHeader("Sec-WebSocket-Extensions")!.Value);
        Assert.Equal(1, observer.Active);
        observer.Stop();
    }

    [Theory]
    [InlineData(false, false)]
    [InlineData(false, true)]
    [InlineData(true, false)]
    [InlineData(true, true)]
    public void ActualSessionTapsObserveBothDirectionsWithoutChangingBorrowedBuffers(bool http2, bool compressed)
    {
        var session = CreateSession(http2, http2 ? 200 : 101, compressed ? Extension : null);
        var observer = new AiProxyCaptureObserver(4096, 2, 4, static (_, _) => true, TestConsent.Yes);

        observer.Admit(session, "codex", Route);
        Assert.Equal(1, observer.Active);
        Assert.False(Attached(session));
        observer.SocketUpgrade(session);
        Assert.True(Attached(session));

        Tap(session, true, RequestText, compressed);
        Tap(session, false, CreatedText, compressed);
        Tap(session, false, CompleteText, compressed);
        Assert.True(observer.Completed.TryRead(out var result));
        Assert.Equal(http2 ? "WebSocketHttp2" : "WebSocketHttp1", result!.Protocol);
        Assert.Equal(http2 ? 200 : 101, result.StatusCode);
        Assert.Equal("fixture-response", result.ResponseId);
        Assert.Equal(Encoding.UTF8.GetBytes(RequestText), Assert.Single(result.Request.Messages));
        Assert.Equal(new[] { CreatedText, CompleteText }, result.Response.Messages.Select(value => Encoding.UTF8.GetString(value)).ToArray());
        Assert.Equal(7, result.Usage!.RequestTokens);
        Assert.Equal(3, result.Usage.ResponseTokens);
        Assert.False(observer.Completed.TryRead(out _));
        Assert.Equal(0, observer.Dropped);
        Assert.Equal(1, observer.Active);

        observer.CompleteHttp(session);
        Assert.Equal(0, observer.Active);
        Assert.False(Attached(session));
        Tap(session, true, RequestText, compressed);
        Tap(session, false, CompleteText, compressed);
        Assert.False(observer.Completed.TryRead(out _));
        observer.Stop();
    }

    [Theory]
    [InlineData(false, 200, null)]
    [InlineData(true, 101, null)]
    [InlineData(false, 101, "permessage-deflate")]
    [InlineData(true, 200, "permessage-deflate")]
    public void InvalidHandshakeOrUnsupportedNegotiationNeverAttachesTaps(bool http2, int status, string? extension)
    {
        var observer = new AiProxyCaptureObserver(4096, 2, 4, static (_, _) => true, TestConsent.Yes);
        var session = CreateSession(http2, status, extension);
        observer.Admit(session, "codex", Route);
        Assert.Equal(1, observer.Active);
        observer.SocketUpgrade(session);
        Assert.Equal(0, observer.Active);
        Assert.Equal(1, observer.Dropped);
        Assert.False(Attached(session));
        Tap(session, true, RequestText, false);
        Tap(session, false, CompleteText, false);
        Assert.False(observer.Completed.TryRead(out _));
        observer.Stop();
    }

    [Theory]
    [InlineData(false)]
    [InlineData(true)]
    public void InactiveConsentAndCloseDiscardPendingWithoutPublishing(bool http2)
    {
        var denied = CreateSession(http2, http2 ? 200 : 101, null);
        var inactive = new AiProxyCaptureObserver(4096, 2, 4, static (_, _) => true, TestConsent.No);
        inactive.Admit(denied, "codex", Route);
        inactive.SocketUpgrade(denied);
        Assert.Equal(0, inactive.Active);
        Assert.False(Attached(denied));
        inactive.Stop();

        var session = CreateSession(http2, http2 ? 200 : 101, null);
        var observer = new AiProxyCaptureObserver(4096, 2, 4, static (_, _) => true, TestConsent.Yes);
        observer.Admit(session, "codex", Route);
        observer.SocketUpgrade(session);
        Tap(session, true, RequestText, false);
        Tap(session, false, """{"type":"response.metadata","response_id":"not-the-conversation","private":"never retained"}""", false);
        Tap(session, false, CreatedText, false);
        Tap(session, false, """{"type":"responsesapi.websocket_timing","timing_metrics":{"private":"never retained"}}""", false);
        SendBorrowed(session, false, Frame([0x03, 0xE8], false, false, 8));
        Assert.Equal(0, observer.Active);
        Assert.False(Attached(session));
        Tap(session, false, CompleteText, false);
        observer.CompleteHttp(session);
        Assert.False(observer.Completed.TryRead(out _));
        observer.Stop();
    }

    [Theory]
    [InlineData(false)]
    [InlineData(true)]
    public void ActualSessionPrewarmAndRejectedBoundExchangeDoNotContaminateNextGeneration(bool http2)
    {
        var session = CreateSession(http2, http2 ? 200 : 101, null);
        var observer = new AiProxyCaptureObserver(4096, 2, 4, static (_, _) => true, TestConsent.Yes);
        TitaniumAceOutpostProxyRuntime.PrepareCaptureHandshake(session, "codex", Route, observer);
        observer.SocketUpgrade(session);
        Tap(session, true, """{"type":"response.create","generate":false,"input":"synthetic-private-prewarm"}""", false);
        Tap(session, false, """{"type":"response.completed","response":{"id":"fixture-warmup","status":"completed"}}""", false);
        Assert.False(observer.Completed.TryRead(out _));
        Tap(session, true, """{"type":"response.create","input":"synthetic-private-rejected"}""", false);
        Tap(session, false, """{"type":"response.created","response":{"id":"fixture-rejected"}}""", false);
        Tap(session, false, """{"type":"response.unrecognized","response_id":"fixture-rejected","private":"synthetic-private-data"}""", false);
        Assert.True(Attached(session));
        Tap(session, false, """{"type":"response.completed","response":{"id":"fixture-rejected","status":"completed"}}""", false);
        Assert.False(observer.Completed.TryRead(out _));
        Tap(session, true, RequestText, false);
        Tap(session, false, CreatedText, false);
        Tap(session, false, CompleteText, false);

        Assert.True(observer.Completed.TryRead(out var result));
        Assert.Equal("fixture-response", result!.ResponseId);
        Assert.Equal(RequestText, Encoding.UTF8.GetString(result.Request.Messages[0]));
        Assert.DoesNotContain("synthetic-private", string.Concat(result.Response.Messages.Select(Encoding.UTF8.GetString)));
        Assert.Equal(7L, result.Usage!.RequestTokens);
        Assert.False(observer.Completed.TryRead(out _));
        observer.CompleteHttp(session);
        observer.Stop();
    }

    [Fact]
    public void ActualSessionFailureReportsFixedReasonDirectionAndPhaseAndDetaches()
    {
        var session = CreateSession(false, 101, null);
        var logger = new WarningLogger();
        using var diagnostics = new AiProxyCaptureDiagnostics(logger, TimeProvider.System);
        var observer = new AiProxyCaptureObserver(4096, 2, 4, static (_, _) => true, TestConsent.Yes, diagnostics);
        observer.Admit(session, "codex", Route);
        observer.SocketUpgrade(session);
        Tap(session, true, RequestText, false);
        Tap(session, false, CreatedText, false);
        Tap(session, false, """{"type":"synthetic-private-event","private":"synthetic-private-body"}""", false);

        Assert.False(Attached(session));
        Assert.False(observer.Completed.TryRead(out _));
        diagnostics.Flush();
        Assert.Contains(logger.Entries, entry => entry.Contains("CodexResponses/WebSocketHttp1/MessageRejected/Incoming/Bound/UnknownIncoming=1", StringComparison.Ordinal));
        Assert.All(logger.Entries, entry => Assert.DoesNotContain("synthetic-private", entry));
        observer.Stop();
    }

    private sealed class WarningLogger : ILogger
    {
        internal List<string> Entries { get; } = new();
        public IDisposable? BeginScope<TState>(TState state) where TState : notnull => null;
        public bool IsEnabled(LogLevel logLevel) => logLevel >= LogLevel.Warning;
        public void Log<TState>(LogLevel logLevel, EventId eventId, TState state, Exception? exception,
            Func<TState, Exception?, string> formatter)
        {
            if (IsEnabled(logLevel))
                Entries.Add(formatter(state, exception));
        }
    }

    internal static SessionEventArgs CreateSession(bool http2, int status, string? extension)
    {
        var request = new Request();
        typeof(Request).GetProperty("Method", PrivateInstance)!.SetValue(request, http2 ? "CONNECT" : "GET");
        typeof(RequestResponseBase).GetProperty("HttpVersion", PrivateInstance)!.SetValue(request,
            http2 ? HttpVersion.Version20 : HttpVersion.Version11);
        if (http2)
            typeof(Request).GetProperty("ExtendedConnectProtocol", PrivateInstance)!.SetValue(request, "websocket");
        else
        {
            request.Headers.AddHeader("Connection", "Upgrade");
            request.Headers.AddHeader("Upgrade", "websocket");
        }
        Assert.True(request.UpgradeToWebSocket);
        if (extension is not null)
            request.Headers.AddHeader("Sec-WebSocket-Extensions", Extension);

        var response = new Response();
        typeof(Response).GetProperty("StatusCode", PrivateInstance)!.SetValue(response, status);
        if (extension is not null)
            response.Headers.AddHeader("Sec-WebSocket-Extensions", extension);

        var client = RuntimeHelpers.GetUninitializedObject(typeof(HttpWebClient));
        typeof(HttpWebClient).GetField("<Request>k__BackingField", PrivateInstance)!.SetValue(client, request);
        typeof(HttpWebClient).GetField("response", PrivateInstance)!.SetValue(client, response);
        var session = (SessionEventArgs)RuntimeHelpers.GetUninitializedObject(typeof(SessionEventArgs));
        SessionBase.GetField("<HttpClient>k__BackingField", PrivateInstance)!.SetValue(session, client);
        return session;
    }

    internal static bool Attached(SessionEventArgs session)
    {
        bool outgoing = SessionBase.GetField("DataSent", PrivateInstance)!.GetValue(session) is not null;
        bool incoming = SessionBase.GetField("DataReceived", PrivateInstance)!.GetValue(session) is not null;
        Assert.Equal(outgoing, incoming);
        return outgoing;
    }

    internal static void Tap(SessionEventArgs session, bool outgoing, string text, bool compressed)
    {
        byte[] payload = Encoding.UTF8.GetBytes(text);
        if (compressed)
        {
            using var stream = new MemoryStream();
            using var deflate = new DeflateStream(stream, CompressionLevel.Fastest, leaveOpen: true);
            deflate.Write(payload);
            deflate.Flush();
            var flushed = stream.ToArray();
            Assert.Equal(new byte[] { 0, 0, 255, 255 }, flushed[^4..]);
            payload = flushed[..^4];
        }

        var wire = Frame(payload, outgoing, compressed);
        // Split header, mask, and payload across separate borrowed buffers.
        foreach (var chunk in wire.Chunk(3))
            SendBorrowed(session, outgoing, chunk);
    }

    private static void SendBorrowed(SessionEventArgs session, bool outgoing, byte[] data)
    {
        byte[] borrowed = Enumerable.Repeat((byte)0xA5, data.Length + 11).ToArray();
        data.CopyTo(borrowed, 5);
        byte[] expected = borrowed.ToArray();
        var method = SessionBase.GetMethod(outgoing ? "OnDataSent" : "OnDataReceived", PrivateInstance)!;
        method.Invoke(session, new object[] { borrowed, 5, data.Length });
        Assert.Equal(expected, borrowed);
        // A real Titanium pooled buffer can be reused after the synchronous callback.
        Array.Fill(borrowed, (byte)0x5A);
    }

    private static byte[] Frame(byte[] data, bool client, bool compressed, byte opcode = 1)
    {
        Assert.True(data.Length <= ushort.MaxValue);
        int extended = data.Length > 125 ? 2 : 0;
        int header = 2 + extended + (client ? 4 : 0);
        byte[] wire = new byte[header + data.Length];
        wire[0] = (byte)(0x80 | (compressed ? 0x40 : 0) | opcode);
        wire[1] = (byte)((client ? 0x80 : 0) | (extended == 0 ? data.Length : 126));
        if (extended != 0)
            BinaryPrimitives.WriteUInt16BigEndian(wire.AsSpan(2), (ushort)data.Length);
        byte[] mask = [0x19, 0x26, 0x37, 0x48];
        if (client) mask.CopyTo(wire, header - 4);
        for (int i = 0; i < data.Length; i++)
            wire[header + i] = client ? (byte)(data[i] ^ mask[i % mask.Length]) : data[i];
        return wire;
    }
}
#endif
