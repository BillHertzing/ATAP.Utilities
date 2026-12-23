using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using System.Net;
using System.Security.Cryptography;
using System.Text;
using System.Threading.Channels;
using Titanium.Web.Proxy;
using Titanium.Web.Proxy.EventArguments;
using Titanium.Web.Proxy.StreamExtended.Network;

namespace ATAP.Utilities.BoltOns.AIProxy;

internal sealed record ProxyObservedBody(string Status, long ObservedBytes, IReadOnlyList<byte[]> Messages)
{
    internal string Digest(int index) => Convert.ToHexString(SHA256.HashData(Messages[index]));
}

internal sealed record ProxyObservedConversation(
    string Harness, ProxyRouteMatch Route, string Protocol, int StatusCode, string? ResponseId,
    ProxyObservedBody Request, ProxyObservedBody Response, ProxyUsageObservation? Usage,
    DateTimeOffset StartedAtUtc = default, DateTimeOffset CompletedAtUtc = default, long ConsentNumber = 0);

/// <summary>
/// Bounded, optional observations of traffic already admitted by the runtime. Consent is asked at every step; a
/// conversation that sees a "no" is dropped without a count, and its traffic is not touched. Lock order: this gate first,
/// then the lock in <see cref="AiProxyCaptureConsent"/>.
/// </summary>
internal sealed class AiProxyCaptureObserver
{
    private static readonly UTF8Encoding StrictUtf8 = new(false, true);
    private readonly object gate = new();
    private readonly Dictionary<SessionEventArgs, Observation> sessions = new();
    private readonly Channel<ProxyObservedConversation> completed;
    private readonly Func<string, ProxyRouteMatch, bool> allows;
    private readonly AiProxyCaptureConsent consent;
    private readonly int maximumBytes;
    private readonly int maximumSessions;
    private readonly AiProxyCaptureDiagnostics? diagnostics;
    private bool stopped;

    internal AiProxyCaptureObserver(int maximumBytes, int maximumSessions, int queueCapacity,
        Func<string, ProxyRouteMatch, bool> allows, AiProxyCaptureConsent consent,
        AiProxyCaptureDiagnostics? diagnostics = null)
    {
        ArgumentOutOfRangeException.ThrowIfNegativeOrZero(maximumBytes);
        ArgumentOutOfRangeException.ThrowIfNegativeOrZero(maximumSessions);
        ArgumentNullException.ThrowIfNull(allows);
        ArgumentNullException.ThrowIfNull(consent);
        this.maximumBytes = maximumBytes;
        this.maximumSessions = maximumSessions;
        this.allows = allows;
        this.consent = consent;
        this.diagnostics = diagnostics;
        completed = Channel.CreateBounded<ProxyObservedConversation>(new BoundedChannelOptions(queueCapacity)
        {
            FullMode = BoundedChannelFullMode.Wait,
            AllowSynchronousContinuations = false,
        });
    }

    internal ChannelReader<ProxyObservedConversation> Completed => completed.Reader;
    internal int Dropped { get; private set; }
    internal int Active { get { lock (gate) { return sessions.Count; } } }

    internal bool Admit(SessionEventArgs session, string harness, ProxyRouteMatch route)
    {
        lock (gate)
        {
            // Consent comes before any count, so no counter runs while capture is off.
            if (stopped || sessions.ContainsKey(session) || !consent.Ask(out long consentNumber))
            {
                return false;
            }

            try
            {
                var request = session.HttpClient.Request;
                bool websocket = request.UpgradeToWebSocket;
                bool h2 = request.HttpVersion == HttpVersion.Version20;
                string protocol = websocket
                    ? h2 ? "WebSocketHttp2" : "WebSocketHttp1"
                    : h2 ? "Http2" : "Http1";
                if (route.TrafficClass != "Conversation" || !allows(harness, route))
                {
                    diagnostics?.Record(route, protocol, AiProxyCaptureEvent.RouteExcluded);
                    return false;
                }

                if (sessions.Count >= maximumSessions)
                {
                    Dropped++;
                    diagnostics?.Record(route, protocol, AiProxyCaptureEvent.SessionLimit);
                    return false;
                }

                var state = new Observation(harness, route, protocol, websocket, maximumBytes, consentNumber);
                sessions.Add(session, state);
                diagnostics?.Record(route, protocol, AiProxyCaptureEvent.Admitted);
                return true;
            }
            catch (Exception)
            {
                diagnostics?.Record(route, null, AiProxyCaptureEvent.AdmissionRefused);
                Remove(session);
                Dropped++;
                return false;
            }
        }
    }

    /// <summary>Asks once, also without open conversations, and drops every conversation a "no" has reached.</summary>
    internal void DropWithdrawn()
    {
        lock (gate)
        {
            bool accepted = consent.Ask(out long number);
            foreach (var (session, state) in sessions.ToArray())
            {
                if (!accepted || state.ConsentNumber != number)
                {
                    Remove(session);
                }
            }
        }
    }

    internal void RecordExtensionOfferDeclined(SessionEventArgs session)
    {
        lock (gate)
        {
            if (sessions.TryGetValue(session, out var state) && !DropIfWithdrawn(session, state))
            {
                Record(state, AiProxyCaptureEvent.ExtensionOfferDeclined);
            }
        }
    }

    internal void SocketUpgrade(SessionEventArgs session)
    {
        lock (gate)
        {
            if (!sessions.TryGetValue(session, out var state) || !state.WebSocket || state.Sent is not null ||
                DropIfWithdrawn(session, state))
            {
                return;
            }

            try
            {
                var response = session.HttpClient.Response;
                var expectedStatus = state.Protocol == "WebSocketHttp2" ? 200 : 101;
                if (response.StatusCode != expectedStatus)
                {
                    Drop(session, state, AiProxyCaptureEvent.HandshakeRefused);
                    return;
                }

                var responseExtensions = ExtensionValues(response.Headers.GetHeaders("Sec-WebSocket-Extensions"));
                if (responseExtensions.Length != 0)
                {
                    Record(state, AiProxyCaptureEvent.ExtensionPresent);
                }

                var requestExtensions = ExtensionValues(session.HttpClient.Request.Headers.GetHeaders("Sec-WebSocket-Extensions"));
                if (!AiProxyWebSocketNegotiation.TryParse(requestExtensions, responseExtensions, out bool compression))
                {
                    Drop(session, state, AiProxyCaptureEvent.ExtensionUnsupported);
                    return;
                }

                state.SentReader = new AiProxyWebSocketReader(maximumBytes, clientToServer: true, compression);
                state.ReceivedReader = new AiProxyWebSocketReader(maximumBytes, clientToServer: false, compression);
                // Attaching after upstream negotiation also leaves Titanium's extension offer intact.
                state.Sent = (_, bytes) => ObserveSocket(session, bytes, true);
                state.Received = (_, bytes) => ObserveSocket(session, bytes, false);
                session.DataSent += state.Sent;
                session.DataReceived += state.Received;
                Record(state, AiProxyCaptureEvent.SocketAttached);
            }
            catch (Exception)
            {
                Drop(session, state, AiProxyCaptureEvent.HandshakeRefused);
            }
        }
    }

    internal void BodyWritten(BeforeBodyWriteEventArgs args, bool request)
    {
        lock (gate)
        {
            if (!sessions.TryGetValue(args.Session, out var state) || state.WebSocket ||
                DropIfWithdrawn(args.Session, state))
            {
                return;
            }

            (request ? state.Request : state.Response).Append(args.BodyBytes, !args.IsChunked || args.IsLastChunk);
        }
    }

    internal void CompleteHttp(SessionEventArgs session)
    {
        lock (gate)
        {
            if (!sessions.TryGetValue(session, out var state) || DropIfWithdrawn(session, state))
            {
                return;
            }

            Remove(session);
            if (state.WebSocket)
            {
                Record(state, state.Exchange.Pending ? AiProxyCaptureEvent.StopPending : AiProxyCaptureEvent.SocketClosed);
                return;
            }

            if (session.Exception is not null)
            {
                Record(state, AiProxyCaptureEvent.HttpFailed);
                return;
            }

            var request = session.HttpClient.Request;
            var response = session.HttpClient.Response;
            if (response.StatusCode is < 100 or 407)
            {
                Record(state, AiProxyCaptureEvent.HttpFailed);
                return;
            }

            var sent = state.Request.Finish(request.HasBody, request.ContentLength);
            var received = state.Response.Finish(response.HasBody, response.ContentLength);
            if (sent.Status == "Incomplete" || received.Status == "Incomplete" ||
                sent.Status == "TooLarge" || received.Status == "TooLarge")
            {
                Record(state, AiProxyCaptureEvent.HttpIncomplete);
            }
            try
            {
                string? contentType = response.ContentType?.Split(';', 2)[0];
                string? format = contentType switch
                {
                    "application/json" => "Json",
                    "text/event-stream" => "Sse",
                    _ => null,
                };
                var encodings = response.Headers.GetHeaders("Content-Encoding")?.Select(header => header.Value) ?? [];
                var usage = received.Status == "Stored" && format is not null
                    ? ReadHttpUsage(state.Route.Provider, format, received.Messages[0], encodings)
                    : null;
                Publish(new(state.Harness, state.Route, state.Protocol, response.StatusCode, null, sent, received, usage,
                    state.StartedAtUtc, DateTimeOffset.UtcNow, state.ConsentNumber));
            }
            catch (Exception)
            {
                Dropped++;
                Record(state, AiProxyCaptureEvent.HttpFailed);
            }
        }
    }

    internal void Stop()
    {
        lock (gate)
        {
            stopped = true;
            foreach (var (session, state) in sessions.ToArray())
            {
                if (consent.StillCovers(state.ConsentNumber) && (!state.WebSocket || state.Exchange.Pending))
                {
                    Record(state, AiProxyCaptureEvent.StopPending);
                    Dropped++;
                }

                Remove(session);
            }

            completed.Writer.TryComplete();
        }
    }

    private void ObserveSocket(SessionEventArgs session, DataEventArgs args, bool outgoing)
    {
        lock (gate)
        {
            if (!sessions.TryGetValue(session, out var state) || DropIfWithdrawn(session, state))
            {
                return;
            }

            bool messageFailed = false;
            try
            {
                var reader = outgoing ? state.SentReader : state.ReceivedReader;
                if (reader is null)
                {
                    Drop(session, state, AiProxyCaptureEvent.FrameRejected);
                    return;
                }

                reader.Accept(args.Buffer.AsSpan(args.Offset, args.Count), message =>
                {
                    var phase = state.Exchange.Phase;
                    try
                    {
                        ObserveSocketMessage(state, session.HttpClient.Response.StatusCode, message, outgoing, phase);
                    }
                    catch (AiProxyWebSocketMessageException exception)
                    {
                        messageFailed = true;
                        RecordMessageRejection(state, outgoing, phase, exception.Reason);
                        throw;
                    }
                    catch (Exception)
                    {
                        messageFailed = true;
                        RecordMessageRejection(state, outgoing, phase, AiProxyWebSocketRejection.UnexpectedFailure);
                        throw;
                    }
                });

                if (reader.IsClosed)
                {
                    if (state.Exchange.Pending)
                    {
                        Record(state, AiProxyCaptureEvent.StopPending);
                    }

                    Record(state, AiProxyCaptureEvent.SocketClosed);
                    Remove(session);
                }
            }
            catch (Exception)
            {
                Drop(session, state, messageFailed ? AiProxyCaptureEvent.MessageRejected : AiProxyCaptureEvent.FrameRejected);
            }
        }
    }

    private void ObserveSocketMessage(Observation state, int statusCode, byte[] message, bool outgoing,
        AiProxyWebSocketPhase phase)
    {
        var now = DateTimeOffset.UtcNow;
        var step = state.Exchange.Accept(message, outgoing, now);
        if (step.Diagnostic is { } observation)
        {
            Record(state, observation);
        }

        if (step.Rejection is { } rejection)
        {
            RecordMessageRejection(state, outgoing, phase, rejection);
        }

        if (step.Completion is { } completion)
        {
            try
            {
                Publish(CreateSocketObservation(state.Harness, state.Route, state.Protocol, statusCode, completion, now) with
                {
                    ConsentNumber = state.ConsentNumber,
                });
            }
            catch (Exception)
            {
                // Accept established and closed the exchange before projection. No content from this
                // failed completion is queued, and a fresh request must establish its own response.
                Dropped++;
                Record(state, AiProxyCaptureEvent.MessageRejected);
                RecordMessageRejection(state, outgoing, phase, AiProxyWebSocketRejection.ProjectionFailed);
            }
        }
    }

    private void RecordMessageRejection(Observation state, bool outgoing, AiProxyWebSocketPhase phase,
        AiProxyWebSocketRejection reason) =>
        diagnostics?.RecordMessageRejection(state.Route, state.Protocol, outgoing, phase, reason);

    internal static ProxyObservedConversation CreateSocketObservation(string harness, ProxyRouteMatch route,
        string protocol, int statusCode, AiProxyWebSocketCompletion completion, DateTimeOffset completedAtUtc)
    {
        var usage = Parse(route.Provider, "WebSocketMessages", completion.Response.Messages);
        return new(harness, route, protocol, statusCode, completion.ResponseId,
            completion.Request, completion.Response, usage, completion.StartedAtUtc, completedAtUtc);
    }

    // Retain a bounded count plus one sentinel; negotiation rejects an over-limit list.
    private static string[] ExtensionValues(IEnumerable<Titanium.Web.Proxy.Models.HttpHeader>? headers) =>
        headers?.Take(65).Select(header => header.Value).ToArray() ?? [];

    // Works on the observer's copy. An unreadable body costs only the token counts, never the conversation's record.
    private ProxyUsageObservation? ReadHttpUsage(string provider, string format, byte[] body, IEnumerable<string> encodings)
    {
        if (AiProxyResponseDecoder.Decode(body, encodings, maximumBytes, out byte[] decoded) is { } reason)
        {
            return AceOutpostProxyUsageParser.Missing(reason);
        }

        try
        {
            return Parse(provider, format, [decoded]);
        }
        catch (DecoderFallbackException)
        {
            return AceOutpostProxyUsageParser.Missing(AiProxyResponseDecoder.InvalidEncoding);
        }
    }

    private static ProxyUsageObservation? Parse(string provider, string format, IReadOnlyList<byte[]> bodies)
    {
        string? profile = provider switch
        {
            "anthropic" => "AnthropicMessages",
            "openai" => "OpenAiResponses",
            "openai-chatgpt" or "openai-chatgpt-websocket" => "CodexResponses",
            _ => null,
        };
        if (profile is null)
        {
            return null;
        }

        var decoded = new string[bodies.Count];
        for (var i = 0; i < decoded.Length; i++)
        {
            decoded[i] = StrictUtf8.GetString(bodies[i]);
        }

        return AceOutpostProxyUsageParser.Parse(profile, format, decoded);
    }

    private void Publish(ProxyObservedConversation observation)
    {
        if (!consent.StillCovers(observation.ConsentNumber))
        {
            return;
        }

        diagnostics?.Record(observation.Route, observation.Protocol, AiProxyCaptureEvent.ObservationCompleted);
        if (!completed.Writer.TryWrite(observation))
        {
            Dropped++;
            diagnostics?.Record(observation.Route, observation.Protocol, AiProxyCaptureEvent.QueueFull);
        }
    }

    private void Record(Observation state, AiProxyCaptureEvent outcome) =>
        diagnostics?.Record(state.Route, state.Protocol, outcome);

    private bool DropIfWithdrawn(SessionEventArgs session, Observation state)
    {
        if (consent.StillCovers(state.ConsentNumber))
        {
            return false;
        }

        Remove(session);
        return true;
    }

    private void Drop(SessionEventArgs session, Observation state, AiProxyCaptureEvent outcome)
    {
        Record(state, outcome);
        Remove(session);
        Dropped++;
    }

    private void Remove(SessionEventArgs session)
    {
        if (sessions.Remove(session, out var state) && state.WebSocket)
        {
            session.DataSent -= state.Sent;
            session.DataReceived -= state.Received;
        }
    }

    private sealed class Observation(string harness, ProxyRouteMatch route, string protocol, bool websocket, int maximum,
        long consentNumber)
    {
        internal long ConsentNumber { get; } = consentNumber;
        internal string Harness { get; } = harness;
        internal ProxyRouteMatch Route { get; } = route;
        internal string Protocol { get; } = protocol;
        internal DateTimeOffset StartedAtUtc { get; } = DateTimeOffset.UtcNow;
        internal bool WebSocket { get; } = websocket;
        internal Body Request { get; } = new(maximum);
        internal Body Response { get; } = new(maximum);
        internal AiProxyWebSocketExchange Exchange { get; } = new(maximum);
        internal AiProxyWebSocketReader? SentReader { get; set; }
        internal AiProxyWebSocketReader? ReceivedReader { get; set; }
        internal EventHandler<DataEventArgs>? Sent { get; set; }
        internal EventHandler<DataEventArgs>? Received { get; set; }
    }

    private sealed class Body(int maximum)
    {
        private readonly MemoryStream bytes = new();
        private long count;
        private bool ended;

        internal void Append(byte[] data, bool end)
        {
            count += data.Length;
            if (count > maximum)
            {
                bytes.SetLength(0);
            }
            else
            {
                bytes.Write(data);
            }

            ended |= end;
        }

        internal ProxyObservedBody Finish(bool hasBody, long expected)
        {
            if (count > maximum)
            {
                return new("TooLarge", count, []);
            }

            if (!hasBody && count == 0 && !ended)
            {
                return new("Absent", 0, []);
            }

            if (!ended || (expected > 0 && expected != count))
            {
                return new("Incomplete", count, []);
            }

            return new("Stored", count, [bytes.ToArray()]);
        }
    }

}
