#if AIPROXY_INTERNALS_VISIBLE
using System;
using System.Buffers.Binary;
using System.Collections.Generic;
using System.IO;
using System.Reflection;
using System.Text;
using ATAP.Utilities.BoltOns.AIProxy.UnitTests.TestSupport;
using Titanium.Web.Proxy.EventArguments;
using Xunit;
using static ATAP.Utilities.BoltOns.AIProxy.AiProxyWebSocketAdapterTests;

namespace ATAP.Utilities.BoltOns.AIProxy.UnitTests;

/// <summary>Messages around the product's real size limit, through the actual Titanium session taps.</summary>
public sealed class OversizeSocketMessageTests
{
    private const int Limit = AiProxyAdmissionLifecycle.CaptureMaximumBytes;
    private static readonly ProxyRouteMatch Codex = new("openai-chatgpt-websocket", "/backend-api/codex/responses", "Conversation");
    private static readonly AiProxyCaptureSettings Active = new(Guid.Parse("10000000-0000-0000-0000-000000000139"));

    [Fact]
    public void TokenParser_AcceptsEverythingTheCaptureKeeps() =>
        Assert.True(AceOutpostProxyUsageParser.MaximumCharacters >= Limit);

    [Theory]
    [InlineData(1_600_000, "Stored")]
    [InlineData(Limit, "Stored")]
    [InlineData(Limit + 1, "TooLarge")]
    public void LargeRequest_KeepsItsTokens_AndTheNextRequestIsRecorded(int size, string status)
    {
        var (session, observer) = Open();
        Turn(session, "r1", Request("first", size));
        Assert.True(Attached(session));
        Turn(session, "r2", Request("second", 3_000));

        Assert.True(observer.Completed.TryRead(out var first));
        Assert.Equal("r1", first!.ResponseId);
        Assert.Equal(status, first.Request.Status);
        Assert.Equal(size, first.Request.ObservedBytes);
        AssertTokens(first);
        var row = AiProxyCaptureMapper.Map(first, Active, DateTimeOffset.UtcNow);
        Assert.Equal(status == "Stored" ? "first" : null, row.Prompt?.SanitizedPrompt);
        Assert.Equal(status == "Stored" ? "PolicyOmitted" : ProxyObservedBody.OverCaptureLimit, row.Request!.Payload.CaptureReasonCode);

        Assert.True(observer.Completed.TryRead(out var second));
        Assert.Equal("r2", second!.ResponseId);
        Assert.Equal("Stored", second.Response.Status);
        AssertTokens(second);
        Assert.Equal("second", AiProxyCaptureMapper.Map(second, Active, DateTimeOffset.UtcNow).Prompt!.SanitizedPrompt);
        Assert.False(observer.Completed.TryRead(out _));
        Assert.Equal(0, observer.Dropped);
        observer.Stop();
    }

    [Fact]
    public void LargeAnswerMessage_KeepsPromptAndTokens()
    {
        var (session, observer) = Open();
        Send(session, true, Request("draw", 500));
        Send(session, false, Created("r1"));
        Send(session, false, Delta("r1", Limit + 1));
        Send(session, false, Completed("r1"));

        Assert.True(observer.Completed.TryRead(out var observed));
        AssertTokens(observed!);
        var row = AiProxyCaptureMapper.Map(observed!, Active, DateTimeOffset.UtcNow);
        Assert.Equal("draw", row.Prompt!.SanitizedPrompt);
        Assert.Equal("TooLarge", row.Response!.Payload.CaptureStatusCode);
        Assert.Equal(ProxyObservedBody.OverCaptureLimit, row.Response.Payload.CaptureReasonCode);
        Assert.True(observed!.Response.ObservedBytes > Limit);
        observer.Stop();
    }

    [Fact]
    public void AnswerWithVeryManyMessages_KeepsPromptAndTokens()
    {
        var (session, observer) = Open();
        Send(session, true, Request("long answer", 500));
        Send(session, false, Created("r1"));
        for (int i = 0; i < 3_000; i++)
        {
            Send(session, false, Delta("r1", 100));
        }

        Send(session, false, Completed("r1"));

        Assert.True(observer.Completed.TryRead(out var observed));
        AssertTokens(observed!);
        Assert.Equal("TooLarge", observed!.Response.Status);
        Assert.Equal("long answer", AiProxyCaptureMapper.Map(observed, Active, DateTimeOffset.UtcNow).Prompt!.SanitizedPrompt);
        observer.Stop();
    }

    /// <summary>The one case without tokens: the counts are inside the message that was skipped.</summary>
    [Fact]
    public void LargeTerminalMessage_LosesThatExchangeOnly_AndItsLateMessagesAreNotAttributed()
    {
        var (session, observer) = Open();
        Send(session, true, Request("lost", 500));
        Send(session, false, Created("r1"));
        Send(session, false, Completed("r1", Limit + 1));
        Assert.False(observer.Completed.TryRead(out _));
        Assert.True(Attached(session));

        Send(session, true, Request("next", 500));
        Send(session, false, Completed("r1"));
        Send(session, false, Created("r2"));
        Send(session, false, Completed("r2"));

        Assert.True(observer.Completed.TryRead(out var next));
        Assert.Equal("r2", next!.ResponseId);
        Assert.Equal("next", AiProxyCaptureMapper.Map(next, Active, DateTimeOffset.UtcNow).Prompt!.SanitizedPrompt);
        Assert.False(observer.Completed.TryRead(out _));
        observer.Stop();
    }

    /// <summary>A prewarm is no conversation. When it is too large to read, the missing output tells it apart.</summary>
    [Fact]
    public void LargePrewarm_IsNotRecorded_AndTheNextRequestIs()
    {
        var (session, observer) = Open();
        Send(session, true, "{\"type\":\"response.create\",\"generate\":false,\"pad\":\"" + new string('x', Limit) + "\"}");
        Send(session, false, Created("warmup"));
        Send(session, false, Completed("warmup"));
        Assert.False(observer.Completed.TryRead(out _));

        Turn(session, "r1", Request("real", 500));
        Assert.True(observer.Completed.TryRead(out var observed));
        Assert.Equal("r1", observed!.ResponseId);
        observer.Stop();
    }

    [Fact]
    public void OverlappingLargeRequest_IsStillRefused()
    {
        var exchange = new AiProxyWebSocketExchange(1024);
        exchange.AcceptOversize(2_000, outgoing: true, DateTimeOffset.UtcNow);
        Assert.Equal(AiProxyWebSocketRejection.OverlappingCreate, Assert.Throws<AiProxyWebSocketMessageException>(() =>
            exchange.AcceptOversize(2_000, outgoing: true, DateTimeOffset.UtcNow)).Reason);
        Assert.Equal(AiProxyWebSocketRejection.OverlappingCreate, Assert.Throws<AiProxyWebSocketMessageException>(() =>
            exchange.Accept(Encoding.UTF8.GetBytes(Request("overlap", 200)), outgoing: true, DateTimeOffset.UtcNow)).Reason);
    }

    private static (SessionEventArgs Session, AiProxyCaptureObserver Observer) Open()
    {
        var session = CreateSession(http2: false, 101, null);
        var observer = new AiProxyCaptureObserver(Limit, 2, 8, static (_, _) => true, TestConsent.Yes);
        TitaniumAceOutpostProxyRuntime.PrepareCaptureHandshake(session, "codex", Codex, observer);
        observer.SocketUpgrade(session);
        return (session, observer);
    }

    private static void AssertTokens(ProxyObservedConversation observed)
    {
        Assert.Equal("Complete", observed.Usage!.AvailabilityCode);
        Assert.Equal(7L, observed.Usage.RequestTokens);
        Assert.Equal(3L, observed.Usage.ResponseTokens);
    }

    private static void Turn(SessionEventArgs session, string id, string request)
    {
        Send(session, true, request);
        Send(session, false, Created(id));
        Send(session, false, Delta(id, 100));
        Send(session, false, Completed(id));
    }

    private static string Request(string prompt, int size) =>
        Pad("{\"type\":\"response.create\",\"input\":[{\"role\":\"user\",\"content\":\"" + prompt + "\"}],\"pad\":\"", "\"}", size);

    private static string Created(string id) => "{\"type\":\"response.created\",\"response\":{\"id\":\"" + id + "\"}}";

    private static string Delta(string id, int size) =>
        Pad("{\"type\":\"response.output_text.delta\",\"response_id\":\"" + id + "\",\"delta\":\"", "\"}", size);

    private static string Completed(string id, int size = 0) =>
        Pad("{\"type\":\"response.completed\",\"response\":{\"id\":\"" + id +
            "\",\"status\":\"completed\",\"usage\":{\"input_tokens\":7,\"output_tokens\":3,\"total_tokens\":10}},\"pad\":\"", "\"}", size);

    private static string Pad(string head, string tail, int size) =>
        head + new string('x', Math.Max(0, size - head.Length - tail.Length)) + tail;

    private static void Send(SessionEventArgs session, bool outgoing, string text)
    {
        byte[] data = Encoding.UTF8.GetBytes(text);
        byte[] mask = [0x19, 0x26, 0x37, 0x48];
        using var wire = new MemoryStream();
        wire.WriteByte(0x81);
        int masked = outgoing ? 0x80 : 0;
        Span<byte> length = stackalloc byte[8];
        if (data.Length > ushort.MaxValue)
        {
            wire.WriteByte((byte)(masked | 127));
            BinaryPrimitives.WriteUInt64BigEndian(length, (ulong)data.Length);
            wire.Write(length);
        }
        else if (data.Length > 125)
        {
            wire.WriteByte((byte)(masked | 126));
            BinaryPrimitives.WriteUInt16BigEndian(length, (ushort)data.Length);
            wire.Write(length[..2]);
        }
        else
        {
            wire.WriteByte((byte)(masked | data.Length));
        }

        if (outgoing)
        {
            wire.Write(mask);
            for (int i = 0; i < data.Length; i++) data[i] ^= mask[i & 3];
        }

        wire.Write(data);
        var method = typeof(SessionEventArgs).BaseType!.GetMethod(outgoing ? "OnDataSent" : "OnDataReceived",
            BindingFlags.Instance | BindingFlags.Public | BindingFlags.NonPublic)!;
        byte[] bytes = wire.ToArray();
        for (int offset = 0; offset < bytes.Length; offset += 8192)
        {
            method.Invoke(session, [bytes, offset, Math.Min(8192, bytes.Length - offset)]);
        }
    }
}
#endif
