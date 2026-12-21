#if AIPROXY_INTERNALS_VISIBLE
using System;
using System.Collections.Generic;
using Microsoft.Extensions.Logging;
using Xunit;

namespace ATAP.Utilities.BoltOns.AIProxy.UnitTests;

public sealed class AiProxyCaptureDiagnosticsTests
{
    private static readonly ProxyRouteMatch Responses =
        new("openai-chatgpt-websocket", "/backend-api/codex/responses", "Conversation");

    [Fact]
    public void Flush_AggregatesOnlyFixedCategories_AndDoesNotRepeatDrainedCounts()
    {
        var logger = new CapturingLogger(LogLevel.Information);
        using var diagnostics = new AiProxyCaptureDiagnostics(logger, TimeProvider.System);
        diagnostics.Record(Responses, "WebSocketHttp2", AiProxyCaptureEvent.ExtensionPresent);
        diagnostics.Record(Responses, "WebSocketHttp2", AiProxyCaptureEvent.ExtensionUnsupported);
        diagnostics.Record(Responses, "WebSocketHttp2", AiProxyCaptureEvent.ExtensionUnsupported);
        diagnostics.Record(new("synthetic-private-provider", "/synthetic-private-prompt", "synthetic-private-class"),
            "synthetic-private-protocol", AiProxyCaptureEvent.MessageRejected);

        diagnostics.Flush();
        diagnostics.Flush();

        Assert.Equal(2, logger.Entries.Count);
        Assert.Equal(LogLevel.Information, logger.Entries[0].Level);
        Assert.Equal(LogLevel.Warning, logger.Entries[1].Level);
        Assert.Contains("CodexResponses/WebSocketHttp2/ExtensionPresent=1", logger.Entries[0].Text);
        Assert.Contains("CodexResponses/WebSocketHttp2/ExtensionUnsupported=2", logger.Entries[1].Text);
        Assert.Contains("Other/Unknown/MessageRejected=1", logger.Entries[1].Text);
        Assert.All(logger.Entries, entry =>
        {
            Assert.Equal(42113, entry.Id.Id);
            Assert.DoesNotContain("synthetic-private", entry.Text);
        });
    }

    [Fact]
    public void Dispose_WarningOnlyProvider_ReportsCaptureLossButNotNormalControls()
    {
        var logger = new CapturingLogger(LogLevel.Warning);
        using (var diagnostics = new AiProxyCaptureDiagnostics(logger, TimeProvider.System))
        {
            diagnostics.Record(Responses, "WebSocketHttp1", AiProxyCaptureEvent.SocketAttached);
            diagnostics.Record(Responses, "WebSocketHttp1", AiProxyCaptureEvent.ControlIgnored);
            diagnostics.Record(Responses, "WebSocketHttp1", AiProxyCaptureEvent.SocketClosed);
            diagnostics.Record(Responses, "WebSocketHttp1", AiProxyCaptureEvent.ExchangeLimit);
            diagnostics.Record(new("openai-chatgpt-mcp", "/backend-api/ps/mcp", "Conversation"),
                "Http2", AiProxyCaptureEvent.HttpIncomplete);
        }

        var entry = Assert.Single(logger.Entries);
        Assert.Equal(LogLevel.Warning, entry.Level);
        Assert.Contains("CodexResponses/WebSocketHttp1/ExchangeLimit=1", entry.Text);
        Assert.DoesNotContain("SocketAttached", entry.Text);
        Assert.DoesNotContain("ControlIgnored", entry.Text);
        Assert.DoesNotContain("SocketClosed", entry.Text);
        Assert.DoesNotContain("CodexMcp", entry.Text);
    }

    [Fact]
    public void Flush_MessageRejectionDetailsContainOnlyFixedDirectionPhaseReasonAndCounts()
    {
        var logger = new CapturingLogger(LogLevel.Warning);
        using var diagnostics = new AiProxyCaptureDiagnostics(logger, TimeProvider.System);
        diagnostics.RecordMessageRejection(Responses, "WebSocketHttp1", false,
            AiProxyWebSocketPhase.Bound, AiProxyWebSocketRejection.UnknownIncoming);
        diagnostics.RecordMessageRejection(Responses, "WebSocketHttp1", false,
            AiProxyWebSocketPhase.Bound, AiProxyWebSocketRejection.UnknownIncoming);
        diagnostics.RecordMessageRejection(new("private-marker", "/private-marker", "private-marker"),
            "private-marker", true, AiProxyWebSocketPhase.AwaitingStart, AiProxyWebSocketRejection.OverlappingCreate);
        diagnostics.Flush();
        diagnostics.Flush();
        var entry = Assert.Single(logger.Entries);
        Assert.Equal(LogLevel.Warning, entry.Level);
        Assert.Equal(42113, entry.Id.Id);
        Assert.Contains("CodexResponses/WebSocketHttp1/MessageRejected/Incoming/Bound/UnknownIncoming=2", entry.Text);
        Assert.Contains("Other/Unknown/MessageRejected/Outgoing/AwaitingStart/OverlappingCreate=1", entry.Text);
        Assert.DoesNotContain("private-marker", entry.Text);
    }

    private sealed class CapturingLogger(LogLevel threshold) : ILogger
    {
        internal List<(LogLevel Level, EventId Id, string Text)> Entries { get; } = new();
        public IDisposable? BeginScope<TState>(TState state) where TState : notnull => null;
        public bool IsEnabled(LogLevel logLevel) => logLevel >= threshold;
        public void Log<TState>(LogLevel logLevel, EventId eventId, TState state, Exception? exception,
            Func<TState, Exception?, string> formatter)
        {
            if (IsEnabled(logLevel))
            {
                Entries.Add((logLevel, eventId, formatter(state, exception)));
            }
        }
    }
}
#endif

