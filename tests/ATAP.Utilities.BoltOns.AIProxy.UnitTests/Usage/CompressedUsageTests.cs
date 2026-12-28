#if AIPROXY_INTERNALS_VISIBLE
using System;
using System.Collections.Generic;
using System.IO;
using System.IO.Compression;
using System.Linq;
using System.Net;
using System.Net.Http;
using System.Net.Sockets;
using System.Reflection;
using System.Runtime.CompilerServices;
using System.Text;
using System.Threading;
using System.Threading.Tasks;
using ATAP.Utilities.BoltOns.AIProxy.UnitTests.TestSupport;
using FluentAssertions;
using Titanium.Web.Proxy;
using Titanium.Web.Proxy.EventArguments;
using Titanium.Web.Proxy.Http;
using Titanium.Web.Proxy.Models;
using Xunit;
using static ATAP.Utilities.BoltOns.AIProxy.AiProxyWebSocketAdapterTests;

namespace ATAP.Utilities.BoltOns.AIProxy.UnitTests.Usage;

/// <summary>Token counts from compressed HTTP responses: through the observer alone, and through a real local proxy.</summary>
public sealed class CompressedUsageTests
{
    private const int Maximum = 64 * 1024;
    private const BindingFlags Members = BindingFlags.Instance | BindingFlags.Public | BindingFlags.NonPublic;
    private static readonly ProxyRouteMatch Claude = new("anthropic", "/v1/messages", "Conversation");
    private static readonly ProxyRouteMatch Codex = new("openai-chatgpt", "/backend-api/codex/responses", "Conversation");
    private static readonly AiProxyCaptureSettings Active = new(Guid.Parse("10000000-0000-0000-0000-000000000139"));

    private const string ClaudeJson = """{"type":"message","id":"msg-1","usage":{"input_tokens":5,"output_tokens":8,"cache_read_input_tokens":2}}""";
    private const string ClaudeSse =
        "event: message_start\ndata: {\"type\":\"message_start\",\"message\":{\"id\":\"msg-1\",\"usage\":{\"input_tokens\":5,\"cache_read_input_tokens\":2,\"cache_creation\":null,\"output_tokens\":1}}}\n\n" +
        "event: ping\ndata: {\"type\":\"ping\"}\n\n" +
        "event: content_block_delta\ndata: {\"type\":\"content_block_delta\",\"index\":0,\"delta\":{\"type\":\"text_delta\",\"text\":\"synthetic \u00e9\"}}\n\n" +
        "event: message_delta\ndata: {\"type\":\"message_delta\",\"delta\":{\"stop_reason\":\"end_turn\"},\"usage\":{\"output_tokens\":8}}\n\n" +
        "event: message_stop\ndata: {\"type\":\"message_stop\"}\n\n";
    private const string CodexJson = """{"id":"resp-1","object":"response","status":"completed","usage":{"input_tokens":7,"output_tokens":8,"input_tokens_details":{"cached_tokens":2}}}""";
    private const string CodexSse = "event: response.completed\ndata: {\"type\":\"response.completed\",\"response\":" + CodexJson + "}\n\n";

    public static TheoryData<string, bool, bool> EveryEncoding()
    {
        var data = new TheoryData<string, bool, bool>();
        foreach (var encoding in new[] { "", "identity", "gzip", "GZIP", "x-gzip", "br", "deflate", "deflate-raw", "identity, gzip" })
            foreach (var codex in new[] { false, true })
                foreach (var stream in new[] { false, true })
                    data.Add(encoding, codex, stream);
        return data;
    }

    [Theory]
    [MemberData(nameof(EveryEncoding))]
    public void CompleteResponse_GivesTheTokenCounts(string encoding, bool codex, bool stream)
    {
        var body = Compress(encoding, Text(codex, stream));

        var usage = Observe(codex ? Codex : Claude, stream, Header(encoding), Split(body, 7)).Usage!;

        ShouldBeComplete(usage);
    }

    [Theory]
    [InlineData(1)]
    [InlineData(3)]
    [InlineData(1000)]
    public void SplitChunks_AreReadAsOneStreamAndNotChanged(int size)
    {
        var chunks = Split(Compress("gzip", ClaudeSse), size);
        var before = chunks.Select(chunk => chunk.ToArray()).ToArray();

        var observed = Observe(Claude, true, "gzip", chunks);

        ShouldBeComplete(observed.Usage!);
        chunks.Should().BeEquivalentTo(before, options => options.WithStrictOrdering(), "these arrays are what the client gets");
        observed.Response.Status.Should().Be("Stored");
        observed.Response.ObservedBytes.Should().Be(before.Sum(chunk => chunk.Length), "the size is the size on the wire");
    }

    [Theory]
    [InlineData("gzip")]
    [InlineData("br")]
    [InlineData("deflate")]
    [InlineData("deflate-raw")]
    public void CutOffStream_GivesNoCountsAndKeepsTheRecord(string encoding)
    {
        var body = Compress(encoding, ClaudeSse);

        for (int length = 0; length < body.Length; length++)
        {
            var observed = Observe(Claude, true, Header(encoding), [body[..length]]);

            if (length > body.Length - 20 && observed.Usage!.AvailabilityCode == "Complete")
            {
                // Only closing bytes are missing; the whole text, with its end marker, is there.
                ShouldBeComplete(observed.Usage);
                continue;
            }

            observed.Usage!.AvailabilityCode.Should().Be("Missing", "{0} of {1} bytes arrived", length, body.Length);
            observed.Usage.AvailabilityReason.Should().BeOneOf("IncompleteResponse", "InvalidEncoding", "InvalidEnvelope");
            observed.Usage.RequestTokens.Should().BeNull();
        }
    }

    [Theory]
    [InlineData("gzip")]
    [InlineData("br")]
    [InlineData("deflate")]
    [InlineData("deflate-raw")]
    public void OversizedAfterDecompression_StopsAtTheLimit(string encoding)
    {
        var body = Compress(encoding, new string(' ', 32 * 1024 * 1024));
        body.Length.Should().BeLessThan(Maximum, "only the decompressed size is over the limit");

        ShouldBeMissing(Observe(Claude, false, Header(encoding), [body]).Usage, "BodyTooLarge");
        AiProxyResponseDecoder.Decode(body, [Header(encoding)], Maximum, out var decoded).Should().Be("BodyTooLarge");
        decoded.Should().BeEmpty();
    }

    [Theory]
    [InlineData("gzip")]
    [InlineData("br")]
    [InlineData("deflate-raw")]
    public void LimitIsExact(string encoding)
    {
        var body = Compress(encoding, new string('x', Maximum));

        AiProxyResponseDecoder.Decode(body, [Header(encoding)], Maximum, out var decoded).Should().BeNull();
        decoded.Should().HaveCount(Maximum);
        AiProxyResponseDecoder.Decode(body, [Header(encoding)], Maximum - 1, out _).Should().Be("BodyTooLarge");
    }

    [Theory]
    [InlineData("zstd")]
    [InlineData("compress")]
    [InlineData("gzip, br")]
    [InlineData("gzip, gzip")]
    public void UnknownOrDoubleEncoding_IsNamed(string encoding) =>
        ShouldBeMissing(Observe(Claude, false, encoding, [Encoding.UTF8.GetBytes(ClaudeJson)]).Usage, "UnsupportedEncoding");

    [Fact]
    public void TwoEncodingHeaders_AreADoubleEncoding() =>
        ShouldBeMissing(Observe(Claude, false, "gzip", [Compress("gzip", ClaudeJson)], secondEncoding: "br").Usage, "UnsupportedEncoding");

    [Theory]
    [InlineData("gzip")]
    [InlineData("br")]
    [InlineData("deflate")]
    public void BrokenData_IsNamedAndKeepsTheRecord(string encoding)
    {
        // Not compressed at all, although the header says so.
        var observed = Observe(Claude, false, encoding, [Encoding.UTF8.GetBytes(ClaudeJson)]);

        ShouldBeMissing(observed.Usage, "InvalidEncoding");
        var unit = AiProxyCaptureMapper.Map(observed, Active, DateTimeOffset.UtcNow);
        unit.Prompt!.SanitizedPrompt.Should().Be("hello");
        unit.Usage.AvailabilityReason.Should().Be("InvalidEncoding");
        unit.Response!.Payload.CaptureStatusCode.Should().Be("PolicyOmitted");
        unit.Response.Payload.BodyBytes.Should().BeNull();
    }

    [Fact]
    public void WrongText_CostsOnlyTheCounts()
    {
        // Compressed data without its header is no valid text.
        ShouldBeMissing(Observe(Claude, false, "", [Compress("gzip", ClaudeJson)]).Usage, "InvalidEncoding");
    }

    [Fact]
    public void StoredRow_HasCountsButNoBody()
    {
        var unit = AiProxyCaptureMapper.Map(Observe(Claude, true, "gzip", [Compress("gzip", ClaudeSse)]), Active, DateTimeOffset.UtcNow);

        unit.Usage.AvailabilityCode.Should().Be("Complete");
        unit.Usage.AvailabilityReason.Should().BeNull();
        unit.Response!.Payload.CaptureStatusCode.Should().Be("PolicyOmitted");
        unit.Response.Payload.BodyBytes.Should().BeNull();
    }

    public static TheoryData<string, bool, bool> ThroughProxy() => new()
    {
        { "gzip", false, true }, { "br", false, true }, { "deflate", false, true }, { "gzip", false, false },
        { "gzip", true, true }, { "br", true, false }, { "zstd", false, true }, { "", false, true },
    };

    /// <summary>A real proxy server and a real local connection: the client gets exactly the bytes the origin sent.</summary>
    [Theory]
    [MemberData(nameof(ThroughProxy))]
    public async Task RealProxy_ClientBytesAreUnchanged(string encoding, bool codex, bool stream)
    {
        var body = encoding == "zstd" ? [0x28, 0xB5, 0x2F, 0xFD, 1, 2, 3, 4] : Compress(encoding, Text(codex, stream));
        var observer = Observer();
        var route = codex ? Codex : Claude;
        using var timeout = new CancellationTokenSource(TimeSpan.FromSeconds(30));
        using var origin = new TcpListener(IPAddress.Loopback, 0);
        origin.Start();
        var serving = ServeOnceAsync(origin, body, encoding, stream, timeout.Token);

        using var server = new ProxyServer(userTrustRootCertificate: false, machineTrustRootCertificate: false);
        server.BlockPrivateNetworkDestinations = false;
        server.ForwardToUpstreamGateway = false;
        server.EnableConnectionPool = false;
        server.BeforeRequest += (_, session) =>
        {
            observer.Admit(session, codex ? "codex" : "claude-code", route);
            return Task.CompletedTask;
        };
        server.OnRequestBodyWrite += (_, args) => { observer.BodyWritten(args, request: true); return Task.CompletedTask; };
        server.OnResponseBodyWrite += (_, args) => { observer.BodyWritten(args, request: false); return Task.CompletedTask; };
        server.AfterResponse += (_, session) => { observer.CompleteHttp(session); return Task.CompletedTask; };
        var endPoint = new ExplicitProxyEndPoint(IPAddress.Loopback, 0, decryptSsl: false);
        server.AddEndPoint(endPoint);
        server.Start(changeSystemProxySettings: false);
        try
        {
            using var handler = new SocketsHttpHandler
            {
                Proxy = new WebProxy($"http://127.0.0.1:{endPoint.Port}", BypassOnLocal: false),
                AutomaticDecompression = DecompressionMethods.None,
            };
            using var client = new HttpClient(handler);
            using var request = new HttpRequestMessage(HttpMethod.Post,
                $"http://127.0.0.1:{((IPEndPoint)origin.LocalEndpoint).Port}{route.PathFamily}")
            {
                Content = new StringContent(Prompt, Encoding.UTF8, "application/json"),
            };
            request.Headers.TryAddWithoutValidation("Accept-Encoding", "gzip, deflate, br, zstd");
            using var response = await client.SendAsync(request, timeout.Token);
            var received = await response.Content.ReadAsByteArrayAsync(timeout.Token);
            await serving;
            var observed = await observer.Completed.ReadAsync(timeout.Token);

            received.Should().Equal(body);
            response.Content.Headers.ContentEncoding.Should().Equal(encoding.Length == 0 ? [] : [encoding]);
            observed.Response.ObservedBytes.Should().Be(body.Length);
            if (encoding == "zstd")
                ShouldBeMissing(observed.Usage, "UnsupportedEncoding");
            else
                ShouldBeComplete(observed.Usage!);
        }
        finally
        {
            server.Stop();
        }
    }

    private const string Prompt = """{"model":"fixture","messages":[{"role":"user","content":"hello"}]}""";

    private static string Text(bool codex, bool stream) => codex ? stream ? CodexSse : CodexJson : stream ? ClaudeSse : ClaudeJson;

    private static string Header(string encoding) => encoding == "deflate-raw" ? "deflate" : encoding;

    private static void ShouldBeComplete(ProxyUsageObservation usage)
    {
        usage.AvailabilityCode.Should().Be("Complete", "reason was {0}", usage.AvailabilityReason);
        usage.RequestTokens.Should().Be(7);
        usage.ResponseTokens.Should().Be(8);
        usage.CacheTokens.Should().Be(2);
    }

    private static void ShouldBeMissing(ProxyUsageObservation? usage, string reason)
    {
        usage!.AvailabilityCode.Should().Be("Missing");
        usage.AvailabilityReason.Should().Be(reason);
        usage.Metrics.Should().BeEmpty();
    }

    private static byte[] Compress(string encoding, string text)
    {
        var bytes = Encoding.UTF8.GetBytes(text);
        using var result = new MemoryStream();
        using (Stream? writer = encoding.ToLowerInvariant() switch
        {
            "gzip" or "x-gzip" or "identity, gzip" => new GZipStream(result, CompressionLevel.Optimal, leaveOpen: true),
            "br" => new BrotliStream(result, CompressionLevel.Optimal, leaveOpen: true),
            "deflate" => new ZLibStream(result, CompressionLevel.Optimal, leaveOpen: true),
            "deflate-raw" => new DeflateStream(result, CompressionLevel.Optimal, leaveOpen: true),
            _ => null,
        })
        {
            if (writer is null)
                return bytes;
            writer.Write(bytes);
        }

        return result.ToArray();
    }

    private static byte[][] Split(byte[] body, int size) => body.Chunk(size).ToArray();

    private static AiProxyCaptureObserver Observer() =>
        new(Maximum, 8, 8, AiProxyCaptureSettings.Observes, TestConsent.Yes);

    private static ProxyObservedConversation Observe(ProxyRouteMatch route, bool stream, string encoding, byte[][] chunks,
        string? secondEncoding = null)
    {
        var observer = Observer();
        var session = HttpSession(stream);
        var response = session.HttpClient.Response;
        if (encoding.Length > 0)
            response.Headers.AddHeader("Content-Encoding", encoding);
        if (secondEncoding is not null)
            response.Headers.AddHeader("Content-Encoding", secondEncoding);

        observer.Admit(session, route == Codex ? "codex" : "claude-code", route).Should().BeTrue();
        Write(observer, session, [Encoding.UTF8.GetBytes(Prompt)], request: true);
        Write(observer, session, chunks, request: false);
        observer.CompleteHttp(session);

        observer.Dropped.Should().Be(0);
        observer.Completed.TryRead(out var observed).Should().BeTrue("the conversation is recorded in every case");
        return observed!;
    }

    internal static SessionEventArgs HttpSession(bool stream)
    {
        var session = CreateSession(false, 200, null);
        var request = session.HttpClient.Request;
        request.Headers.RemoveHeader("Connection");
        request.Headers.RemoveHeader("Upgrade");
        typeof(Request).GetProperty("Method", Members)!.SetValue(request, "POST");
        session.HttpClient.Response.ContentType = stream ? "text/event-stream; charset=utf-8" : "application/json";
        return session;
    }

    internal static void Write(AiProxyCaptureObserver observer, SessionEventArgs session, byte[][] chunks, bool request)
    {
        RequestResponseBase message = request ? session.HttpClient.Request : session.HttpClient.Response;
        message.ContentLength = chunks.Sum(chunk => chunk.Length);
        for (int index = 0; index < chunks.Length; index++)
        {
            // The constructor needs a real client connection, which this fixture does not have.
            var args = (BeforeBodyWriteEventArgs)RuntimeHelpers.GetUninitializedObject(typeof(BeforeBodyWriteEventArgs));
            Set("Session", session);
            Set("BodyBytes", chunks[index]);
            Set("IsChunked", true);
            Set("IsLastChunk", index == chunks.Length - 1);
            observer.BodyWritten(args, request);

            void Set(string property, object value) =>
                typeof(BeforeBodyWriteEventArgs).GetField($"<{property}>k__BackingField", Members)!.SetValue(args, value);
        }
    }

    // One HTTP/1.1 answer in small chunks, as a streaming provider sends it.
    private static async Task ServeOnceAsync(TcpListener origin, byte[] body, string encoding, bool stream, CancellationToken cancellationToken)
    {
        using var client = await origin.AcceptTcpClientAsync(cancellationToken);
        await using var network = client.GetStream();
        var received = new List<byte>();
        var buffer = new byte[4096];
        while (!Encoding.ASCII.GetString(received.ToArray()).Contains(Prompt, StringComparison.Ordinal))
        {
            int read = await network.ReadAsync(buffer, cancellationToken);
            if (read == 0)
                throw new IOException("The request ended early.");
            received.AddRange(buffer[..read]);
        }

        var header = "HTTP/1.1 200 OK\r\nContent-Type: " + (stream ? "text/event-stream" : "application/json") + "\r\n" +
            (encoding.Length == 0 ? "" : $"Content-Encoding: {encoding}\r\n") + "Transfer-Encoding: chunked\r\nConnection: close\r\n\r\n";
        await network.WriteAsync(Encoding.ASCII.GetBytes(header), cancellationToken);
        foreach (var chunk in body.Chunk(11))
        {
            await network.WriteAsync(Encoding.ASCII.GetBytes($"{chunk.Length:x}\r\n"), cancellationToken);
            await network.WriteAsync(chunk, cancellationToken);
            await network.WriteAsync("\r\n"u8.ToArray(), cancellationToken);
            await network.FlushAsync(cancellationToken);
        }

        await network.WriteAsync("0\r\n\r\n"u8.ToArray(), cancellationToken);
    }
}
#endif
