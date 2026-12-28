using System;
using System.Globalization;
using System.Text;
using System.Threading;
using Microsoft.Extensions.Logging;

namespace ATAP.Utilities.BoltOns.AIProxy;

internal enum AiProxyCaptureEvent
{
    RouteExcluded,
    AdmissionRefused,
    SessionLimit,
    Admitted,
    HandshakeRefused,
    ExtensionPresent,
    ExtensionOfferDeclined,
    ExtensionUnsupported,
    SocketAttached,
    SocketClosed,
    FrameRejected,
    MessageRejected,
    ControlIgnored,
    UnboundMessageIgnored,
    ExchangeAborted,
    ExchangeLimit,
    HttpFailed,
    HttpIncomplete,
    ObservationCompleted,
    QueueFull,
    StoreWritten,
    StoreRefused,
    StoreFailed,
    StopPending,
}

internal enum AiProxyCaptureRoute { Other, CodexResponses, CodexMcp, OpenAiResponses, Anthropic }
internal enum AiProxyCaptureProtocol { Unknown, Http1, Http2, WebSocketHttp1, WebSocketHttp2 }

/// <summary>Per-activation counters. Only fixed categories and numeric counts may reach the logger.</summary>
internal sealed class AiProxyCaptureDiagnostics : IDisposable
{
    internal static readonly EventId SummaryEvent = new(42113, "AceOutpostProxyCaptureSummary");
    private static readonly TimeSpan Interval = TimeSpan.FromSeconds(15);
    private static readonly AiProxyCaptureRoute[] Routes = Enum.GetValues<AiProxyCaptureRoute>();
    private static readonly AiProxyCaptureProtocol[] Protocols = Enum.GetValues<AiProxyCaptureProtocol>();
    private static readonly AiProxyCaptureEvent[] Events = Enum.GetValues<AiProxyCaptureEvent>();
    private static readonly AiProxyWebSocketDirection[] Directions = Enum.GetValues<AiProxyWebSocketDirection>();
    private static readonly AiProxyWebSocketPhase[] Phases = Enum.GetValues<AiProxyWebSocketPhase>();
    private static readonly AiProxyWebSocketRejection[] Rejections = Enum.GetValues<AiProxyWebSocketRejection>();
    private readonly long[,,] counts = new long[Routes.Length, Protocols.Length, Events.Length];
    private readonly long[,,,,] rejections = new long[Routes.Length, Protocols.Length, Directions.Length,
        Phases.Length, Rejections.Length];
    private readonly Lock flushGate = new();
    private readonly ILogger logger;
    private readonly ITimer timer;
    private bool disposed;

    internal AiProxyCaptureDiagnostics(ILogger logger, TimeProvider clock)
    {
        this.logger = logger;
        timer = clock.CreateTimer(_ => Flush(), null, Interval, Interval);
    }

    internal void Record(ProxyRouteMatch route, string? protocol, AiProxyCaptureEvent outcome)
    {
        Interlocked.Increment(ref counts[(int)RouteCode(route), (int)ProtocolCode(protocol), (int)outcome]);
    }

    internal void RecordMessageRejection(ProxyRouteMatch route, string? protocol, bool outgoing,
        AiProxyWebSocketPhase phase, AiProxyWebSocketRejection reason)
    {
        var direction = outgoing ? AiProxyWebSocketDirection.Outgoing : AiProxyWebSocketDirection.Incoming;
        Interlocked.Increment(ref rejections[(int)RouteCode(route), (int)ProtocolCode(protocol), (int)direction,
            (int)phase, (int)reason]);
    }

    private static AiProxyCaptureRoute RouteCode(ProxyRouteMatch route) => route.Provider switch
    {
        "openai-chatgpt" or "openai-chatgpt-websocket" => AiProxyCaptureRoute.CodexResponses,
        "openai-chatgpt-mcp" => AiProxyCaptureRoute.CodexMcp,
        "openai" => AiProxyCaptureRoute.OpenAiResponses,
        "anthropic" => AiProxyCaptureRoute.Anthropic,
        _ => AiProxyCaptureRoute.Other,
    };

    private static AiProxyCaptureProtocol ProtocolCode(string? protocol) => protocol switch
    {
        "Http1" => AiProxyCaptureProtocol.Http1,
        "Http2" => AiProxyCaptureProtocol.Http2,
        "WebSocketHttp1" => AiProxyCaptureProtocol.WebSocketHttp1,
        "WebSocketHttp2" => AiProxyCaptureProtocol.WebSocketHttp2,
        _ => AiProxyCaptureProtocol.Unknown,
    };

    internal void Flush()
    {
        lock (flushGate)
        {
            if (!disposed)
            {
                FlushCore();
            }
        }
    }

    private void FlushCore()
    {
        var information = new StringBuilder();
        var warnings = new StringBuilder();
        foreach (var route in Routes)
        {
            foreach (var protocol in Protocols)
            {
                foreach (var outcome in Events)
                {
                    long count = Interlocked.Exchange(ref counts[(int)route, (int)protocol, (int)outcome], 0);
                    if (count == 0)
                    {
                        continue;
                    }

                    var summary = IsCaptureLoss(route, outcome) ? warnings : information;
                    if (summary.Length != 0)
                    {
                        summary.Append(", ");
                    }

                    summary.Append(route).Append('/').Append(protocol).Append('/').Append(outcome)
                        .Append('=').Append(count.ToString(CultureInfo.InvariantCulture));
                }
            }
        }

        Report(LogLevel.Information, information);
        Report(LogLevel.Warning, warnings);
        FlushMessageRejections();
    }

    private void FlushMessageRejections()
    {
        // Keep each Windows event bounded even if all fixed rejection buckets are populated.
        const int MaximumSummaryLength = 3000;
        var summary = new StringBuilder();
        foreach (var route in Routes)
        foreach (var protocol in Protocols)
        foreach (var direction in Directions)
        foreach (var phase in Phases)
        foreach (var reason in Rejections)
        {
            long count = Interlocked.Exchange(ref rejections[(int)route, (int)protocol, (int)direction,
                (int)phase, (int)reason], 0);
            if (count == 0)
            {
                continue;
            }

            var entry = $"{route}/{protocol}/MessageRejected/{direction}/{phase}/{reason}={count.ToString(CultureInfo.InvariantCulture)}";
            if (summary.Length + entry.Length + 2 > MaximumSummaryLength)
            {
                Report(LogLevel.Warning, summary);
                summary.Clear();
            }

            if (summary.Length != 0)
            {
                summary.Append(", ");
            }

            summary.Append(entry);
        }

        Report(LogLevel.Warning, summary);
    }

    private static bool IsCaptureLoss(AiProxyCaptureRoute route, AiProxyCaptureEvent outcome) =>
        outcome is AiProxyCaptureEvent.AdmissionRefused or AiProxyCaptureEvent.SessionLimit or
            AiProxyCaptureEvent.HandshakeRefused or AiProxyCaptureEvent.ExtensionUnsupported or
            AiProxyCaptureEvent.FrameRejected or AiProxyCaptureEvent.MessageRejected or
            AiProxyCaptureEvent.ExchangeLimit or AiProxyCaptureEvent.HttpFailed or AiProxyCaptureEvent.QueueFull or
            AiProxyCaptureEvent.StoreRefused or AiProxyCaptureEvent.StoreFailed or AiProxyCaptureEvent.StopPending ||
        (outcome == AiProxyCaptureEvent.HttpIncomplete && route != AiProxyCaptureRoute.CodexMcp);

    private void Report(LogLevel level, StringBuilder summary)
    {
        if (summary.Length != 0)
        {
            try
            {
                logger.Log(level, SummaryEvent, "AI Proxy capture counters: {Counters}", summary.ToString());
            }
            catch (Exception)
            {
                // Optional diagnostics must never interfere with forwarding, observation or stopping.
            }
        }
    }

    public void Dispose()
    {
        timer.Dispose();
        lock (flushGate)
        {
            if (disposed)
            {
                return;
            }

            disposed = true;
            FlushCore();
        }
    }
}

