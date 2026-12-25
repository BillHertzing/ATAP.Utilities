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
    public void Accept_LargeAnswerLosesOnlyItsText_AndNextTurnCanCapture()
    {
        var exchange = new AiProxyWebSocketExchange(512);
        Send(exchange, Create, true);
        Send(exchange, Created("fixture1"), false);
        string delta = "{\"type\":\"response.output_text.delta\",\"delta\":\"" + new string('a', 400) + "\"}";
        Assert.Equal(AiProxyCaptureEvent.ExchangeLimit, Send(exchange, delta, false).Diagnostic);
        var large = Send(exchange, Completed("fixture1"), false).Completion!;
        Assert.Equal(Create, Encoding.UTF8.GetString(large.Request.Messages[0]));
        Assert.Equal("TooLarge", large.Response.Status);
        Assert.Empty(large.Response.Messages);
        Assert.Equal(Completed("fixture1"), Encoding.UTF8.GetString(large.Terminal));
        Assert.False(exchange.Pending);
        var next = Complete(exchange, "fixture2");
        Assert.Equal("fixture2", next.ResponseId);
        Assert.Equal("Stored", next.Response.Status);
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


    [InlineData("""{"type":"session.updated","response_id":"fixture1"}""", false)]
    [InlineData("""{"type":"response.cancel","response_id":"different"}""", true)]
    public void Accept_AmbiguousOrUnsupportedMessage_FailsClosed(string message, bool outgoing)
    {
        var exchange = new AiProxyWebSocketExchange(1024);
        Send(exchange, Create, true);
        Send(exchange, Created("fixture1"), false);
        Assert.Throws<AiProxyWebSocketMessageException>(() => Send(exchange, message, outgoing));
    }

    [Fact]
    public void Accept_NewTurnTerminalWithoutFreshIdentity_FailsClosed()
    {
        var exchange = new AiProxyWebSocketExchange(1024);
        Complete(exchange, "fixture1");
        Send(exchange, Create, true);
        Assert.Throws<AiProxyWebSocketMessageException>(() => Send(exchange, Completed("fixture2"), false));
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
        var settings = new AiProxyCaptureSettings(Guid.NewGuid());
        var capture = AiProxyCaptureMapper.Map(observed, settings, Now);
        Assert.Equal("synthetic marker", capture.Prompt!.SanitizedPrompt);
        Assert.Equal(3L, capture.Usage.ResponseTokens);
        Assert.Equal(7L, capture.Usage.RequestTokens);
    }

    [Fact]
    public void Accept_TaggedCodexMetadataAndTimingNeverBindOrRetain()
    {
        var exchange = new AiProxyWebSocketExchange(4096);
        string[] controls =
        [
            """{"type":"response.metadata","response_id":"unrelated","metadata":{"private":"synthetic-private"}}""",
            """{"type":"responsesapi.websocket_timing","timing_metrics":{"private":"synthetic-private"}}""",
        ];
        foreach (string control in controls)
            Assert.Equal(AiProxyCaptureEvent.ControlIgnored, Send(exchange, control, false).Diagnostic);
        Send(exchange, Create, true);
        foreach (string control in controls)
            Assert.Equal(AiProxyCaptureEvent.ControlIgnored, Send(exchange, control, false).Diagnostic);
        Send(exchange, Created("fixture1"), false);
        foreach (string control in controls)
            Assert.Equal(AiProxyCaptureEvent.ControlIgnored, Send(exchange, control, false).Diagnostic);
        var completion = Send(exchange, Completed("fixture1"), false).Completion!;
        Assert.Equal(2, completion.Response.Messages.Count);
        Assert.All(completion.Response.Messages, bytes => Assert.DoesNotContain("synthetic-private", Encoding.UTF8.GetString(bytes)));
        Assert.Equal("fixture2", Complete(exchange, "fixture2").ResponseId);
    }

    [Theory]
    [InlineData("""{"type":"response.create","generate":false,"input":"private prewarm history"}""")]
    [InlineData("""{"type":"response.create","response":{"generate":false,"input":"private prewarm history"}}""")]
    public void Accept_ExplicitPrewarmNeverPublishesAndNextGenerationIsIndependent(string warmup)
    {
        var exchange = new AiProxyWebSocketExchange(1024);
        Assert.Equal(AiProxyCaptureEvent.ControlIgnored, Send(exchange, warmup, true).Diagnostic);
        Assert.Equal(AiProxyWebSocketPhase.Prewarm, exchange.Phase);
        Send(exchange, Created("warmup"), false);
        Assert.Null(Send(exchange, Completed("warmup"), false).Completion);
        Assert.False(exchange.Pending);
        var generation = Complete(exchange, "generation");
        Assert.Equal("generation", generation.ResponseId);
        Assert.Equal(Create, Encoding.UTF8.GetString(generation.Request.Messages[0]));
    }

    [Fact]
    public void Accept_FirstPrewarmWithOnlyValidTerminalDoesNotCreateObservation()
    {
        var exchange = new AiProxyWebSocketExchange(1024);
        Send(exchange, """{"type":"response.create","generate":false,"input":[]}""", true);
        Assert.Null(Send(exchange, Completed("warmup"), false).Completion);
        Assert.Equal("generation", Complete(exchange, "generation").ResponseId);
    }

    [Theory]
    [InlineData("""{"type":"response.create","generate":false,"generate":true}""", "DuplicateField")]
    [InlineData("""{"type":"response.create","generate":"false"}""", "InvalidGenerateFlag")]
    [InlineData("""{"type":"response.create","generate":null}""", "InvalidGenerateFlag")]
    [InlineData("""{"type":"response.create","generate":true,"response":{"generate":false}}""", "InvalidGenerateFlag")]
    [InlineData("""{"type":"response.create","response":{"generate":false,"generate":true}}""", "DuplicateField")]
    public void Accept_AmbiguousPrewarmFlagsFailBeforeRetention(string request, string reason)
    {
        var exchange = new AiProxyWebSocketExchange(1024);
        var exception = Assert.Throws<AiProxyWebSocketMessageException>(() => Send(exchange, request, true));
        Assert.Equal(reason, exception.Reason.ToString());
        Assert.False(exchange.Pending);
    }

    [Fact]
    public void Accept_OverlappingWarmupAndGenerationIsNotAttributed()
    {
        var exchange = new AiProxyWebSocketExchange(1024);
        Send(exchange, """{"type":"response.create","generate":false}""", true);
        Send(exchange, Created("warmup"), false);
        var error = Assert.Throws<AiProxyWebSocketMessageException>(() => Send(exchange, Create, true));
        Assert.Equal(AiProxyWebSocketRejection.OverlappingCreate, error.Reason);
    }

    [Theory]
    [InlineData("response.unknown", "UnknownIncoming")]
    [InlineData("response.done", "UnknownIncoming")]
    [InlineData("error", "ProviderError")]
    public void Accept_BadBoundMessageDiscardsUntilMatchingTerminal_ThenAllowsNext(string name, string reason)
    {
        var exchange = new AiProxyWebSocketExchange(1024);
        Send(exchange, Create, true);
        Send(exchange, Created("fixture1"), false);
        var rejected = Send(exchange, JsonSerializer.Serialize(new { type = name, response_id = "fixture1", data = "synthetic-private" }), false);
        Assert.Equal(AiProxyCaptureEvent.MessageRejected, rejected.Diagnostic);
        Assert.Equal(reason, rejected.Rejection.ToString());
        Assert.Equal(AiProxyWebSocketPhase.Discarding, exchange.Phase);
        Assert.Null(rejected.Completion);
        Assert.Null(Send(exchange, Completed("fixture1"), false).Completion);
        var next = Complete(exchange, "fixture2");
        Assert.Equal("fixture2", next.ResponseId);
        Assert.All(next.Response.Messages, bytes => Assert.DoesNotContain("synthetic-private", Encoding.UTF8.GetString(bytes)));
    }

    [Theory]
    [InlineData("""{"type":"error"}""", "ProviderError")]
    [InlineData("""{"type":"response.unknown","response_id":"other"}""", "UnknownIncoming")]
    public void Accept_UnboundErrorOrForeignUnknownCannotEstablishRecovery(string inbound, string reason)
    {
        var exchange = new AiProxyWebSocketExchange(1024);
        Send(exchange, Create, true);
        Send(exchange, Created("fixture1"), false);
        var exception = Assert.Throws<AiProxyWebSocketMessageException>(() => Send(exchange, inbound, false));
        Assert.Equal(reason, exception.Reason.ToString());
    }

    [Fact]
    public void Accept_DiscardingExchangeCannotResetOnForeignTerminalOrOverlappingCreate()
    {
        var exchange = new AiProxyWebSocketExchange(1024);
        Send(exchange, Create, true);
        Send(exchange, Created("fixture1"), false);
        Send(exchange, """{"type":"response.unknown","response_id":"fixture1"}""", false);
        var foreign = Assert.Throws<AiProxyWebSocketMessageException>(() => Send(exchange, Completed("other"), false));
        Assert.Equal(AiProxyWebSocketRejection.ForeignIdentity, foreign.Reason);
        var overlap = Assert.Throws<AiProxyWebSocketMessageException>(() => Send(exchange, Create, true));
        Assert.Equal(AiProxyWebSocketRejection.OverlappingCreate, overlap.Reason);
    }

    [Fact]
    public void Accept_TaggedInterruptIsNoncapturingUntilOwnTerminalIncludingLateAcknowledgement()
    {
        var exchange = new AiProxyWebSocketExchange(1024);
        Send(exchange, Create, true);
        Send(exchange, Created("fixture1"), false);
        var control = Send(exchange, """{"type":"response.interrupt","response_id":"fixture1","mode":"discard_partial_items"}""", true);
        Assert.Equal(AiProxyCaptureEvent.ControlIgnored, control.Diagnostic);
        Assert.Equal(AiProxyWebSocketPhase.Discarding, exchange.Phase);
        Assert.Null(Send(exchange, """{"type":"response.interrupt.accepted","response_id":"fixture1"}""", false).Completion);
        Assert.True(exchange.Pending);
        Assert.Null(Send(exchange, """{"type":"response.incomplete","response":{"id":"fixture1","incomplete_details":{"reason":"interrupted"}}}""", false).Completion);
        Send(exchange, Create, true);
        Assert.Equal(AiProxyCaptureEvent.ControlIgnored, Send(exchange, """{"type":"response.interrupt.accepted","response_id":"fixture1"}""", false).Diagnostic);
        Send(exchange, Created("fixture2"), false);
        Assert.Equal("fixture2", Send(exchange, Completed("fixture2"), false).Completion!.ResponseId);
    }

    [Theory]
    [InlineData("""{"type":"response.interrupt","response_id":"other","mode":"discard_partial_items"}""", true)]
    [InlineData("""{"type":"response.interrupt","response_id":"fixture1","mode":"other"}""", true)]
    [InlineData("""{"type":"response.interrupt.accepted","response_id":"fixture1"}""", false)]
    public void Accept_UnsolicitedOrUnattributableInterruptIsRejected(string message, bool outgoing)
    {
        var exchange = new AiProxyWebSocketExchange(1024);
        Send(exchange, Create, true);
        Send(exchange, Created("fixture1"), false);
        Assert.Equal(AiProxyWebSocketRejection.InvalidInterruption,
            Assert.Throws<AiProxyWebSocketMessageException>(() => Send(exchange, message, outgoing)).Reason);
    }

    [Theory]
    [InlineData("[]", false, "InvalidEnvelope")]
    [InlineData("{", true, "InvalidJson")]
    [InlineData("""{"type":"response.created","response":{}}""", false, "MissingStartIdentity")]
    [InlineData("""{"type":"response.completed","response_id":"fixture1","response":{"id":"other"}}""", false, "ConflictingIdentity")]
    [InlineData("""{"type":"response.processed"}""", true, "UnknownOutgoing")]
    public void Accept_ExactFixedReasonForMalformedOrUnsupportedMessage(string message, bool outgoing, string reason)
    {
        var exchange = new AiProxyWebSocketExchange(1024);
        Send(exchange, Create, true);
        var exception = Assert.Throws<AiProxyWebSocketMessageException>(() => Send(exchange, message, outgoing));
        Assert.Equal(reason, exception.Reason.ToString());
    }

    [Fact]
    public void Accept_OrphanResponseAndDuplicateStartAreRefused()
    {
        var exchange = new AiProxyWebSocketExchange(1024);
        Assert.Equal(AiProxyWebSocketRejection.OrphanResponse,
            Assert.Throws<AiProxyWebSocketMessageException>(() => Send(exchange, Created("fixture1"), false)).Reason);
        Send(exchange, Create, true);
        Send(exchange, Created("fixture1"), false);
        Assert.Equal(AiProxyWebSocketRejection.DuplicateStart,
            Assert.Throws<AiProxyWebSocketMessageException>(() => Send(exchange, Created("fixture1"), false)).Reason);
    }

    [Theory]
    [InlineData("""{"type":"response.failed","response":{"id":"fixture1","status":"in_progress"}}""")]
    [InlineData("""{"type":"response.incomplete","response":{"id":"fixture1","status":"completed"}}""")]
    [InlineData("""{"type":"response.canceled","response":{"id":"fixture1","status":null}}""")]
    [InlineData("""{"type":"response.cancelled","response_id":"fixture1","status":"failed"}""")]
    [InlineData("""{"type":"response.failed","status":"in_progress","response":{"id":"fixture1","status":"failed"}}""")]
    public void Accept_ContradictoryAbortCannotResetDiscardingExchange(string terminal)
    {
        var exchange = new AiProxyWebSocketExchange(1024);
        Send(exchange, Create, true);
        Send(exchange, Created("fixture1"), false);
        Send(exchange, """{"type":"response.unknown","response_id":"fixture1"}""", false);
        Assert.Equal(AiProxyWebSocketRejection.InvalidAbort,
            Assert.Throws<AiProxyWebSocketMessageException>(() => Send(exchange, terminal, false)).Reason);
        Assert.Equal(AiProxyWebSocketPhase.Discarding, exchange.Phase);
        Assert.Equal(AiProxyWebSocketRejection.OverlappingCreate,
            Assert.Throws<AiProxyWebSocketMessageException>(() => Send(exchange, Create, true)).Reason);
    }

    [Theory]
    [InlineData("""{"type":"response.failed","response":{"id":"fixture1","status":"failed"}}""")]
    [InlineData("""{"type":"response.incomplete","response":{"id":"fixture1","status":"incomplete"}}""")]
    [InlineData("""{"type":"response.cancelled","response":{"id":"fixture1","status":"canceled"}}""")]
    [InlineData("""{"type":"response.canceled","response":{"id":"fixture1"}}""")]
    public void Accept_MatchingAbortStatusOrOmissionPermitsNextAcknowledgedTurn(string terminal)
    {
        var exchange = new AiProxyWebSocketExchange(1024);
        Send(exchange, Create, true);
        Send(exchange, Created("fixture1"), false);
        Send(exchange, """{"type":"response.unknown","response_id":"fixture1"}""", false);
        Assert.Equal(AiProxyCaptureEvent.ExchangeAborted, Send(exchange, terminal, false).Diagnostic);
        Assert.Equal("fixture2", Complete(exchange, "fixture2").ResponseId);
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

