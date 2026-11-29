using System;
using System.Collections.Generic;
using System.IO;
using System.Net;
using System.Security.Cryptography;
using System.Text;
using System.Text.Json;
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
    DateTimeOffset StartedAtUtc = default, DateTimeOffset CompletedAtUtc = default);

/// <summary>Bounded, optional observations of traffic already admitted by the runtime.</summary>
internal sealed class AiProxyCaptureObserver
{
    private static readonly UTF8Encoding StrictUtf8 = new(false, true);
    private readonly object gate = new();
    private readonly Dictionary<SessionEventArgs, Observation> sessions = new();
    private readonly Channel<ProxyObservedConversation> completed;
    private readonly Func<string, ProxyRouteMatch, bool> allows;
    private readonly int maximumBytes;
    private readonly int maximumSessions;
    private bool stopped;

    internal AiProxyCaptureObserver(int maximumBytes, int maximumSessions, int queueCapacity,
        Func<string, ProxyRouteMatch, bool> allows)
    {
        ArgumentOutOfRangeException.ThrowIfNegativeOrZero(maximumBytes);
        ArgumentOutOfRangeException.ThrowIfNegativeOrZero(maximumSessions);
        ArgumentNullException.ThrowIfNull(allows);
        this.maximumBytes = maximumBytes;
        this.maximumSessions = maximumSessions;
        this.allows = allows;
        completed = Channel.CreateBounded<ProxyObservedConversation>(new BoundedChannelOptions(queueCapacity)
        {
            FullMode = BoundedChannelFullMode.Wait,
            AllowSynchronousContinuations = false,
        });
    }

    internal ChannelReader<ProxyObservedConversation> Completed => completed.Reader;
    internal int Dropped { get; private set; }
    internal int Active { get { lock (gate) { return sessions.Count; } } }

    internal void Admit(SessionEventArgs session, string harness, ProxyRouteMatch route)
    {
        lock (gate)
        {
            if (stopped || route.TrafficClass != "Conversation" || sessions.ContainsKey(session))
            {
                return;
            }

            try
            {
                if (!allows(harness, route))
                {
                    return;
                }

                if (sessions.Count >= maximumSessions)
                {
                    Dropped++;
                    return;
                }

                var request = session.HttpClient.Request;
                bool websocket = request.UpgradeToWebSocket;
                bool h2 = request.HttpVersion == HttpVersion.Version20;
                string protocol = websocket
                    ? h2 ? "WebSocketHttp2" : "WebSocketHttp1"
                    : h2 ? "Http2" : "Http1";
                var state = new Observation(harness, route, protocol, websocket, maximumBytes);
                sessions.Add(session, state);
            }
            catch (Exception)
            {
                Drop(session);
            }
        }
    }

    internal void SocketUpgrade(SessionEventArgs session)
    {
        lock (gate)
        {
            if (!sessions.TryGetValue(session, out var state) || !state.WebSocket || state.Sent is not null)
            {
                return;
            }

            var response = session.HttpClient.Response;
            var expectedStatus = state.Protocol == "WebSocketHttp2" ? 200 : 101;
            if (response.StatusCode != expectedStatus ||
                response.Headers.GetFirstHeader("Sec-WebSocket-Extensions") is not null)
            {
                Remove(session);
                return;
            }

            // Attaching after upstream negotiation also leaves Titanium's extension offer intact.
            state.Sent = (_, bytes) => ObserveSocket(session, bytes, true);
            state.Received = (_, bytes) => ObserveSocket(session, bytes, false);
            session.DataSent += state.Sent;
            session.DataReceived += state.Received;
        }
    }

    internal void BodyWritten(BeforeBodyWriteEventArgs args, bool request)
    {
        lock (gate)
        {
            if (!sessions.TryGetValue(args.Session, out var state) || state.WebSocket)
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
            if (!sessions.TryGetValue(session, out var state))
            {
                return;
            }

            Remove(session);
            if (state.WebSocket || session.Exception is not null)
            {
                return;
            }

            var request = session.HttpClient.Request;
            var response = session.HttpClient.Response;
            if (response.StatusCode is < 100 or 407)
            {
                return;
            }

            var sent = state.Request.Finish(request.HasBody, request.ContentLength);
            var received = state.Response.Finish(response.HasBody, response.ContentLength);
            try
            {
                string? encoding = response.Headers.GetFirstHeader("Content-Encoding")?.Value;
                string? contentType = response.ContentType?.Split(';', 2)[0];
                string? format = contentType switch
                {
                    "application/json" => "Json",
                    "text/event-stream" => "Sse",
                    _ => null,
                };
                var usage = received.Status == "Stored" && format is not null &&
                            (string.IsNullOrEmpty(encoding) || string.Equals(encoding, "identity", StringComparison.OrdinalIgnoreCase))
                    ? Parse(state.Route.Provider, format, received.Messages)
                    : null;
                Publish(new(state.Harness, state.Route, state.Protocol, response.StatusCode, null, sent, received, usage,
                    state.StartedAtUtc, DateTimeOffset.UtcNow));
            }
            catch (Exception)
            {
                Dropped++;
            }
        }
    }

    internal void Stop()
    {
        lock (gate)
        {
            stopped = true;
            foreach (var session in new List<SessionEventArgs>(sessions.Keys))
            {
                Drop(session);
            }

            completed.Writer.TryComplete();
        }
    }

    private void ObserveSocket(SessionEventArgs session, DataEventArgs args, bool outgoing)
    {
        lock (gate)
        {
            if (!sessions.TryGetValue(session, out var state))
            {
                return;
            }

            try
            {
                // Bound every byte fed to Titanium's observational decoder for this session.
                state.SocketBytes += args.Count;
                if (state.SocketBytes > maximumBytes ||
                    session.HttpClient.Response.Headers.GetFirstHeader("Sec-WebSocket-Extensions") is not null)
                {
                    Drop(session);
                    return;
                }

                var decoder = outgoing ? session.WebSocketDecoderSend : session.WebSocketDecoderReceive;
                var text = outgoing ? state.SentText : state.ReceivedText;
                foreach (var frame in decoder.Decode(args.Buffer, args.Offset, args.Count))
                {
                    var message = text.Accept(frame);
                    if (message is not null)
                    {
                        ObserveSocketMessage(state, session.HttpClient.Response.StatusCode, message, outgoing);
                    }
                }
            }
            catch (Exception)
            {
                Drop(session);
            }
        }
    }

    private void ObserveSocketMessage(Observation state, int statusCode, byte[] message, bool outgoing)
    {
        using var document = JsonDocument.Parse(message);
        var root = document.RootElement;
        if (!root.TryGetProperty("type", out var type) || type.ValueKind != JsonValueKind.String)
        {
            throw new InvalidDataException("Unknown conversation message.");
        }

        if (outgoing)
        {
            if (!type.ValueEquals("response.create") || state.PendingRequest is not null)
            {
                throw new InvalidDataException("Ambiguous conversation request.");
            }

            state.PendingRequest = message;
            state.MessageStartedAtUtc = DateTimeOffset.UtcNow;
            return;
        }

        if (state.PendingRequest is null)
        {
            // No attributable request. This includes repeated terminal events.
            return;
        }

        string? id = root.TryGetProperty("response", out var response) &&
                     response.ValueKind == JsonValueKind.Object && response.TryGetProperty("id", out var value) &&
                     value.ValueKind == JsonValueKind.String
            ? value.GetString()
            : root.TryGetProperty("response_id", out value) && value.ValueKind == JsonValueKind.String ? value.GetString() : null;
        if (id is not null && state.PendingResponseId is not null && state.PendingResponseId != id)
        {
            throw new InvalidDataException("Ambiguous conversation response.");
        }

        state.PendingResponseId ??= id;
        state.PendingResponses.Add(message);
        if (!type.ValueEquals("response.completed"))
        {
            return;
        }

        if (string.IsNullOrEmpty(id))
        {
            throw new InvalidDataException("Missing terminal response identity.");
        }

        var request = new ProxyObservedBody("Stored", state.PendingRequest.Length, [state.PendingRequest]);
        var messages = state.PendingResponses.ToArray();
        long responseLength = 0;
        foreach (var body in messages)
        {
            responseLength += body.Length;
        }

        var observed = new ProxyObservedBody("Stored", responseLength, messages);
        var usage = Parse(state.Route.Provider, "WebSocketMessages", messages);
        Publish(new(state.Harness, state.Route, state.Protocol, statusCode, id, request, observed, usage,
            state.MessageStartedAtUtc ?? state.StartedAtUtc, DateTimeOffset.UtcNow));
        state.PendingRequest = null;
        state.MessageStartedAtUtc = null;
        state.PendingResponseId = null;
        state.PendingResponses.Clear();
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
        if (!completed.Writer.TryWrite(observation))
        {
            Dropped++;
        }
    }

    private void Drop(SessionEventArgs session)
    {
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

    private sealed class Observation(string harness, ProxyRouteMatch route, string protocol, bool websocket, int maximum)
    {
        internal string Harness { get; } = harness;
        internal ProxyRouteMatch Route { get; } = route;
        internal string Protocol { get; } = protocol;
        internal DateTimeOffset StartedAtUtc { get; } = DateTimeOffset.UtcNow;
        internal DateTimeOffset? MessageStartedAtUtc { get; set; }
        internal bool WebSocket { get; } = websocket;
        internal Body Request { get; } = new(maximum);
        internal Body Response { get; } = new(maximum);
        internal SocketText SentText { get; } = new();
        internal SocketText ReceivedText { get; } = new();
        internal EventHandler<DataEventArgs>? Sent { get; set; }
        internal EventHandler<DataEventArgs>? Received { get; set; }
        internal long SocketBytes { get; set; }
        internal byte[]? PendingRequest { get; set; }
        internal string? PendingResponseId { get; set; }
        internal List<byte[]> PendingResponses { get; } = new();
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

    private sealed class SocketText
    {
        private MemoryStream? fragments;

        internal byte[]? Accept(WebSocketFrame frame)
        {
            if (frame.OpCode is WebsocketOpCode.ConnectionClose or WebsocketOpCode.Ping or WebsocketOpCode.Pong)
            {
                return null;
            }

            if (frame.OpCode == WebsocketOpCode.Text && fragments is null)
            {
                if (frame.IsFinal)
                {
                    return frame.Data.ToArray();
                }

                fragments = new MemoryStream();
                fragments.Write(frame.Data.Span);
                return null;
            }

            if (frame.OpCode != WebsocketOpCode.Continuation || fragments is null)
            {
                throw new InvalidDataException("Unsupported WebSocket message.");
            }

            fragments.Write(frame.Data.Span);
            if (!frame.IsFinal)
            {
                return null;
            }

            var message = fragments.ToArray();
            fragments.Dispose();
            fragments = null;
            return message;
        }
    }
}
