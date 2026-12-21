#if AIPROXY_INTERNALS_VISIBLE
using System;
using System.IO;
using System.Text;
using System.Text.Json;
using Xunit;

namespace ATAP.Utilities.BoltOns.AIProxy.UnitTests;

public sealed class AiProxyWebSocketExchangeTests
{
    private static readonly DateTimeOffset Now = new(2026, 12, 21, 5, 0, 0, TimeSpan.Zero);
    private const string Create = """{"type":"response.create","input":"synthetic marker"}""";

    [Fact]
    public void Accept_SessionControlsAndSuccessiveResponses_AttributesEachIndependently()
    {
        var exchange = new AiProxyWebSocketExchange(1024);
        Assert.Equal(AiProxyCaptureEvent.ControlIgnored, Send(exchange, """{"type":"session.update","session":{}}""", true).Diagnostic);
        var first = Complete(exchange, "fixture1");
        Assert.Equal("fixture1", first.ResponseId);
        Assert.Equal(Create, Encoding.UTF8.GetString(first.Request.Messages[0]));
        Assert.Equal(2, first.Response.Messages.Count);
        Assert.False(exchange.Pending);

        var second = Complete(exchange, "fixture2");
        Assert.Equal("fixture2", second.ResponseId);
        Assert.False(exchange.Pending);
    }

    [Fact]
    public void Accept_CodexOutOfBandControls_NeitherBindIdentityNorBecomeResponseContent()
    {
        var exchange = new AiProxyWebSocketExchange(1024);
        const string limits = """{"type":"codex.rate_limits","response_id":"not-a-response","synthetic":"not-captured"}""";
        const string metadata = """{"type":"codex.response.metadata","response":{"id":"not-the-response"},"synthetic":"not-captured"}""";
        Assert.Equal(AiProxyCaptureEvent.ControlIgnored, Send(exchange, limits, false).Diagnostic);
        Assert.False(exchange.Pending);
        Send(exchange, Create, true);
        Assert.Equal(AiProxyCaptureEvent.ControlIgnored, Send(exchange, metadata, false).Diagnostic);
        Send(exchange, Created("fixture1"), false);
        Assert.Equal(AiProxyCaptureEvent.ControlIgnored, Send(exchange, limits, false).Diagnostic);
        Assert.Equal(AiProxyCaptureEvent.ControlIgnored, Send(exchange, metadata, false).Diagnostic);
        var result = Send(exchange, Completed("fixture1"), false).Completion!;
        Assert.Equal("fixture1", result.ResponseId);
        Assert.Equal(2, result.Response.Messages.Count);
        Assert.False(exchange.Pending);
        Assert.Equal("fixture2", Complete(exchange, "fixture2").ResponseId);
    }

    [Fact]
    public void Accept_CancelOrFailureWaitsForMatchingTerminal_ThenAllowsNextTurn()
    {
        var exchange = new AiProxyWebSocketExchange(1024);
        Send(exchange, Create, true);
        Send(exchange, Created("fixture1"), false);
        Assert.Equal(AiProxyCaptureEvent.ControlIgnored, Send(exchange, """{"type":"response.cancel","response_id":"fixture1"}""", true).Diagnostic);
        Assert.True(exchange.Pending);
        var cancelled = Send(exchange, """{"type":"response.cancelled","response":{"id":"fixture1"}}""", false);
        Assert.Equal(AiProxyCaptureEvent.ExchangeAborted, cancelled.Diagnostic);
        Assert.Null(cancelled.Completion);
        Assert.False(exchange.Pending);

        Send(exchange, Create, true);
        Send(exchange, Created("fixture2"), false);
        var failed = Send(exchange, """{"type":"response.failed","response":{"id":"fixture2"}}""", false);
        Assert.Equal(AiProxyCaptureEvent.ExchangeAborted, failed.Diagnostic);
        Assert.Equal("fixture3", Complete(exchange, "fixture3").ResponseId);
    }

    [Fact]
    public void Accept_CancelRequestFollowedByActualCompletion_StillCapturesCompletedResponse()
    {
        var exchange = new AiProxyWebSocketExchange(1024);
        Send(exchange, Create, true);
        Send(exchange, Created("fixture1"), false);
        Send(exchange, """{"type":"response.cancel"}""", true);
        Assert.NotNull(Send(exchange, Completed("fixture1"), false).Completion);
    }

    [Fact]
    public void Accept_LateTerminalFromOlderExchange_DoesNotAttributeItToNewTurn()
    {
        var exchange = new AiProxyWebSocketExchange(1024);
        Complete(exchange, "fixture1");
        Complete(exchange, "fixture2");
        Send(exchange, Create, true);
        var duplicate = Send(exchange, Completed("fixture1"), false);
        Assert.Equal(AiProxyCaptureEvent.ControlIgnored, duplicate.Diagnostic);
        Assert.Null(duplicate.Completion);
        Send(exchange, Created("fixture3"), false);
        Assert.Equal("fixture3", Send(exchange, Completed("fixture3"), false).Completion!.ResponseId);
    }

    [Fact]
    public void Accept_LargeExchangeDiscardsOnlyThatExchange_AndNextTurnCanCapture()
    {
        var exchange = new AiProxyWebSocketExchange(512);
        Send(exchange, Create, true);
        Send(exchange, Created("fixture1"), false);
        string delta = "{\"type\":\"response.output_text.delta\",\"delta\":\"" + new string('a', 400) + "\"}";
        Assert.Equal(AiProxyCaptureEvent.ExchangeLimit, Send(exchange, delta, false).Diagnostic);
        Assert.Null(Send(exchange, Completed("fixture1"), false).Completion);
        Assert.False(exchange.Pending);
        Assert.Equal("fixture2", Complete(exchange, "fixture2").ResponseId);
    }

    [Fact]
    public void Accept_ManyIndependentExchanges_CumulativeSizeDoesNotDropSocket()
    {
        var exchange = new AiProxyWebSocketExchange(512);
        for (int i = 0; i < 64; i++)
        {
            Assert.Equal($"fixture{i}", Complete(exchange, $"fixture{i}").ResponseId);
        }
    }

    [Theory]
    [InlineData("""{"type":"response.create","type":"response.cancel"}""", true)]
    [InlineData("""{"type":"response.completed","response_id":"fixture1","response":{"id":"different"}}""", false)]
    [InlineData("""{"type":"response.completed","response":{"id":"fixture1","id":"different"}}""", false)]
    [InlineData("""{"type":"response.completed","response":{"id":"fixture1","status":"failed"}}""", false)]
    [InlineData("""{"type":"response.done","response":{"id":"fixture1"}}""", false)]
    [InlineData("""{"type":"response.unknown","response_id":"fixture1"}""", false)]
    [InlineData("""{"type":"session.updated","response_id":"fixture1"}""", false)]
    [InlineData("""{"type":"response.cancel","response_id":"different"}""", true)]
    public void Accept_AmbiguousOrUnsupportedMessage_FailsClosed(string message, bool outgoing)
    {
        var exchange = new AiProxyWebSocketExchange(1024);
        Send(exchange, Create, true);
        Send(exchange, Created("fixture1"), false);
        Assert.Throws<InvalidDataException>(() => Send(exchange, message, outgoing));
    }

    [Fact]
    public void Accept_NewTurnTerminalWithoutFreshIdentity_FailsClosed()
    {
        var exchange = new AiProxyWebSocketExchange(1024);
        Complete(exchange, "fixture1");
        Send(exchange, Create, true);
        Assert.Throws<InvalidDataException>(() => Send(exchange, Completed("fixture2"), false));
    }

    [Fact]
    public void Accept_NewRequestWithLateIdlessAndUnboundDeltas_BindsOnlyAtNewStart()
    {
        var exchange = new AiProxyWebSocketExchange(1024);
        Complete(exchange, "fixture1");
        Send(exchange, Create, true);
        Assert.Equal(AiProxyCaptureEvent.UnboundMessageIgnored, Send(exchange,
            """{"type":"response.output_text.delta","delta":"stale"}""", false).Diagnostic);
        Assert.Equal(AiProxyCaptureEvent.UnboundMessageIgnored, Send(exchange,
            """{"type":"response.output_text.delta","response_id":"fixture_unbound","delta":"stale"}""", false).Diagnostic);
        Send(exchange, Created("fixture2"), false);
        var completed = Send(exchange, Completed("fixture2"), false).Completion!;
        Assert.Equal("fixture2", completed.ResponseId);
        Assert.Equal(2, completed.Response.Messages.Count);
        Assert.All(completed.Response.Messages, message => Assert.DoesNotContain("stale", Encoding.UTF8.GetString(message)));
    }

    [Fact]
    public void CreateSocketObservation_RealUsageAndSanitizedPromptProjection()
    {
        var exchange = new AiProxyWebSocketExchange(1024);
        var completed = Complete(exchange, "fixture1");
        var route = new ProxyRouteMatch("openai-chatgpt-websocket", "/backend-api/codex/responses", "Conversation");
        var observed = AiProxyCaptureObserver.CreateSocketObservation("codex", route, "WebSocketHttp2", 200, completed, Now);
        var settings = new AiProxyCaptureSettings(true, AiProxyCaptureSettings.CurrentConsentVersion, Guid.NewGuid(), true);
        var capture = AiProxyCaptureMapper.Map(observed, settings, Now);
        Assert.Equal("synthetic marker", capture.Prompt!.SanitizedPrompt);
        Assert.Equal(3L, capture.Usage.ResponseTokens);
        Assert.Equal(7L, capture.Usage.RequestTokens);
    }

    private static AiProxyWebSocketCompletion Complete(AiProxyWebSocketExchange exchange, string id)
    {
        Send(exchange, Create, true);
        Send(exchange, Created(id), false);
        return Assert.IsType<AiProxyWebSocketCompletion>(Send(exchange, Completed(id), false).Completion);
    }

    private static AiProxyWebSocketExchangeStep Send(AiProxyWebSocketExchange exchange, string text, bool outgoing) =>
        exchange.Accept(Encoding.UTF8.GetBytes(text), outgoing, Now);

    private static string Created(string id) => JsonSerializer.Serialize(new { type = "response.created", response = new { id } });
    private static string Completed(string id) => JsonSerializer.Serialize(new
    {
        type = "response.completed",
        response = new
        {
            id,
            status = "completed",
            usage = new { input_tokens = 7, output_tokens = 3, total_tokens = 10, input_tokens_details = new { cached_tokens = 0 } },
        },
    });
}
#endif

