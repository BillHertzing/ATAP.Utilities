using System;
using System.Linq;
using FluentAssertions;
using Xunit;

namespace ATAP.Utilities.BoltOns.AIProxy.UnitTests.Usage;

/// <summary>ProxyResponseUsageVerification converted to xUnit. Fixture names match the harness check names.</summary>
public sealed class UsageParserTests
{
    private const string OpenAi = "OpenAiResponses";
    private const string Codex = "CodexResponses";
    private const string Anthropic = "AnthropicMessages";

    private const string AnthropicJson = """
        {"type":"message","usage":{"input_tokens":2,"output_tokens":7,"cache_read_input_tokens":4,
        "cache_creation_input_tokens":3,"cache_creation":{"ephemeral_5m_input_tokens":1,"ephemeral_1h_input_tokens":2},
        "server_tool_use":{"web_search_requests":9}}}
        """;

    private const string Start = "event: message_start\r\ndata: {\"type\":\"message_start\",\"message\":{\"id\":\"msg-fixture\",\"usage\":{\"input_tokens\":5,\"output_tokens\":1,\"cache_read_input_tokens\":2}}}\r\n\r\n";
    private const string First = "data: {\"type\":\"message_delta\",\"usage\":{\"output_tokens\":3}}\n\n";
    private const string Last = "data: {\"type\":\"message_delta\",\"usage\":{\"output_tokens\":8}}\n\n";
    private const string Stop = "event: message_stop\ndata: {\"type\":\"message_stop\"}\n\n";

    private const string Response = """
        {"id":"resp-A","object":"response","status":"completed","usage":{
        "input_tokens":8,"output_tokens":3,"total_tokens":11,
        "input_tokens_details":{"cached_tokens":2,"cache_write_tokens":4,
          "cache_write_tokens_details":{"ttl_30m_tokens":1,"ttl_12h_tokens":3}},
        "output_tokens_details":{"reasoning_tokens":2}}}
        """;

    private static readonly string Complete = "{\"type\":\"response.completed\",\"response\":" + Response + "}";
    private static readonly string Next = Complete.Replace("resp-A", "resp-B", StringComparison.Ordinal);
    private static readonly string SseEvent = "event: response.completed\ndata: " + Complete.Replace("\n", "\ndata: ", StringComparison.Ordinal) + "\n\n";

    public static TheoryData<string, string, string, long?, long?, long?, string, string?, string[]> Fixtures()
    {
        var data = new TheoryData<string, string, string, long?, long?, long?, string, string?, string[]>
        {
            { "Claude Code JSON", Anthropic, "Json", 9, 7, 4, "Complete", null, [AnthropicJson] },
            { "Claude Desktop Messages-shaped synthetic JSON", Anthropic, "Json", 9, 7, 4, "Complete", null, [AnthropicJson] },
            { "Unknown Desktop envelope", Anthropic, "Json", null, null, null, "Missing", "UnsupportedEnvelope", ["""{"type":"desktop_event","usage":{"input_tokens":91}}"""] },
            { "Claude SSE cumulative across chunks", Anthropic, "Sse", 7, 8, 2, "Complete", null, [Start[..35], Start[35..], First, Last, Stop] },
            { "Missing Anthropic terminal stop", Anthropic, "Sse", null, null, null, "Missing", "IncompleteResponse", [Start, First] },
            { "Missing Anthropic final delta", Anthropic, "Sse", null, null, null, "Missing", "IncompleteResponse", [Start, Stop] },
            { "Decreasing Anthropic cumulative count", Anthropic, "Sse", null, null, null, "Missing", "InvalidEnvelope", [Start, Last, First, Stop] },
            { "Normalized Anthropic overflow", Anthropic, "Json", null, null, null, "Missing", "InvalidEnvelope",
                ["""{"type":"message","usage":{"input_tokens":9223372036854775807,"cache_read_input_tokens":1}}"""] },
            { "OpenAI Responses JSON", OpenAi, "Json", 8, 3, 2, "Complete", null, [Response] },
            { "Codex JSON", Codex, "Json", 8, 3, 2, "Complete", null, [Response] },
            { "Codex SSE multi-line JSON", Codex, "Sse", 8, 3, 2, "Complete", null, [SseEvent, "data: [DONE]\n\n"] },
            { "OpenAI SSE", OpenAi, "Sse", 8, 3, 2, "Complete", null, [SseEvent] },
            { "Codex duplicate completion does not sum", Codex, "WebSocketMessages", 8, 3, 2, "Complete", null, [Complete, Complete] },
            { "Codex next independent logical exchange", Codex, "WebSocketMessages", 8, 3, 2, "Complete", null, [Next] },
            { "Codex mixed logical exchanges", Codex, "WebSocketMessages", null, null, null, "Missing", "AmbiguousExchange", [Complete, Next] },
            { "Codex conflicting duplicate", Codex, "WebSocketMessages", null, null, null, "Missing", "InvalidEnvelope",
                [Complete, Complete.Replace("\"total_tokens\":11", "\"total_tokens\":12", StringComparison.Ordinal)] },
            { "Truncated SSE", Codex, "Sse", null, null, null, "Missing", "IncompleteResponse", [SseEvent.TrimEnd('\n')] },
            { "Nonterminal WebSocket", Codex, "WebSocketMessages", null, null, null, "Missing", "IncompleteResponse",
                ["""{"type":"response.output_text.delta","delta":"fixture"}"""] },
            { "Failed provider response", Codex, "WebSocketMessages", null, null, null, "Missing", "IncompleteResponse", ["""{"type":"response.failed"}"""] },
            { "Wrong provider envelope", OpenAi, "Json", null, null, null, "Missing", "UnsupportedEnvelope", [AnthropicJson] },
            { "Opaque format", Codex, "Opaque", null, null, null, "Missing", "UnsupportedFormat", [Complete] },
            { "Unsupported Anthropic WebSocket", Anthropic, "WebSocketMessages", null, null, null, "Missing", "UnsupportedFormat", [Complete] },
            { "Unknown provider", "Unknown", "Json", null, null, null, "Missing", "UnsupportedFormat", [Response] },
            { "Genuine zero versus absent output", OpenAi, "Json", 0, null, 0, "Partial", "PartialUsage",
                ["""{"object":"response","status":"completed","usage":{"input_tokens":0,"input_tokens_details":{"cached_tokens":0}}}"""] },
            { "No usage", OpenAi, "Json", null, null, null, "Missing", "MissingUsage", ["""{"object":"response","status":"completed","usage":null}"""] },
            { "Duplicate usage field", OpenAi, "Json", null, null, null, "Missing", "InvalidEnvelope",
                ["""{"object":"response","status":"completed","usage":{"input_tokens":0,"input_tokens":2}}"""] },
            { "Empty payload", OpenAi, "Json", null, null, null, "Missing", "EmptyResponse", [] },
            { "Bounded parser", OpenAi, "Json", null, null, null, "Missing", "BodyTooLarge", [new string(' ', AceOutpostProxyUsageParser.MaximumCharacters + 1)] },
        };

        foreach (var invalid in new[] { "-1", "9223372036854775808", "\"7\"", "1.5" })
        {
            data.Add("Malformed, negative or overflowing counter " + invalid, OpenAi, "Json", null, null, null, "Missing", "InvalidEnvelope",
                ["{\"object\":\"response\",\"status\":\"completed\",\"usage\":{\"input_tokens\":" + invalid + "}}"]);
        }

        return data;
    }

    [Theory]
    [MemberData(nameof(Fixtures))]
    public void Parse_Fixture_ReturnsExpectedCountsAndAvailability(
        string name, string provider, string format, long? input, long? output, long? cache,
        string availability, string? reason, string[] segments)
    {
        // Act
        var observed = AceOutpostProxyUsageParser.Parse(provider, format, segments);

        // Assert
        observed.RequestTokens.Should().Be(input, name + ": request");
        observed.ResponseTokens.Should().Be(output, name + ": response");
        observed.CacheTokens.Should().Be(cache, name + ": cache");
        observed.AvailabilityCode.Should().Be(availability, name + ": availability");
        observed.AvailabilityReason.Should().Be(reason, name + ": reason");
        observed.ProviderReported.Should().Be(input.HasValue || output.HasValue || cache.HasValue, name + ": provider reported");
    }

    [Fact]
    public void Fixtures_CoverAllThirtyTwoHarnessChecks()
    {
        Fixtures().Count().Should().Be(32);
    }

    [Theory]
    [InlineData("input_tokens", 2, "usage.input_tokens")]
    [InlineData("cache_write_1h_tokens", 2, "usage.cache_creation.ephemeral_1h_input_tokens")]
    public void Parse_ClaudeCodeJson_ReportsProviderMetric(string metric, long value, string source)
    {
        var observed = AceOutpostProxyUsageParser.Parse(Anthropic, "Json", [AnthropicJson]);

        AssertMetric(observed, metric, value, source);
    }

    [Fact]
    public void Parse_ClaudeCodeJson_DoesNotInventToolTokens()
    {
        var observed = AceOutpostProxyUsageParser.Parse(Anthropic, "Json", [AnthropicJson]);

        observed.Metrics.Should().NotContain(metric => metric.MetricCode == "tool_tokens");
    }

    [Fact]
    public void Parse_ClaudeSse_ReportsCacheReadFromMessageStart()
    {
        var observed = AceOutpostProxyUsageParser.Parse(Anthropic, "Sse", [Start[..35], Start[35..], First, Last, Stop]);

        AssertMetric(observed, "cache_read_tokens", 2, "message.usage.cache_read_input_tokens");
    }

    [Theory]
    [InlineData("total_tokens", 11, "usage.total_tokens")]
    [InlineData("reasoning_tokens", 2, "usage.output_tokens_details.reasoning_tokens")]
    [InlineData("cache_write_12h_tokens", 3, "usage.input_tokens_details.cache_write_tokens_details.ttl_12h_tokens")]
    public void Parse_OpenAiResponsesJson_ReportsProviderMetric(string metric, long value, string source)
    {
        var observed = AceOutpostProxyUsageParser.Parse(OpenAi, "Json", [Response]);

        AssertMetric(observed, metric, value, source);
    }

    [Fact]
    public void Parse_CodexSse_ReportsCacheWriteFromResponseEnvelope()
    {
        var observed = AceOutpostProxyUsageParser.Parse(Codex, "Sse", [SseEvent, "data: [DONE]\n\n"]);

        AssertMetric(observed, "cache_write_tokens", 4, "response.usage.input_tokens_details.cache_write_tokens");
    }

    private static void AssertMetric(ProxyUsageObservation observed, string code, long value, string source)
    {
        var metric = observed.Metrics.Should().ContainSingle(candidate => candidate.MetricCode == code).Subject;
        metric.Value.Should().Be(value);
        metric.SourceField.Should().Be(source);
    }
}
