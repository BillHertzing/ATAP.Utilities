using System;
using System.Collections.Generic;
using System.Text.Json;

namespace ATAP.Utilities.BoltOns.AIProxy;

internal enum AiProxyWebSocketPhase { Idle, AwaitingStart, Bound, Prewarm, Discarding }
internal enum AiProxyWebSocketDirection { Incoming, Outgoing }
internal enum AiProxyWebSocketRejection
{
    InvalidJson,
    InvalidEnvelope,
    DuplicateField,
    InvalidSessionControl,
    InvalidGenerateFlag,
    InvalidCancellation,
    InvalidInterruption,
    UnknownOutgoing,
    OverlappingCreate,
    UnknownIncoming,
    ProviderError,
    OrphanResponse,
    InvalidIdentity,
    ConflictingIdentity,
    ForeignIdentity,
    MissingStartIdentity,
    DuplicateStart,
    MissingTerminalIdentity,
    UnboundTerminal,
    InvalidCompletion,
    InvalidAbort,
    ProjectionFailed,
    UnexpectedFailure,
}

internal sealed class AiProxyWebSocketMessageException(AiProxyWebSocketRejection reason) : Exception
{
    internal AiProxyWebSocketRejection Reason { get; } = reason;
}

internal sealed record AiProxyWebSocketCompletion(
    string ResponseId, ProxyObservedBody Request, ProxyObservedBody Response, DateTimeOffset StartedAtUtc, byte[] Terminal);

internal readonly record struct AiProxyWebSocketExchangeStep(
    AiProxyCaptureEvent? Diagnostic = null, AiProxyWebSocketCompletion? Completion = null,
    AiProxyWebSocketRejection? Rejection = null);

/// <summary>
/// A socket can carry successive Responses exchanges. Retain at most one attributable exchange and never
/// retain a prewarm, interrupted or ambiguous exchange. A known bound exchange can be discarded until
/// its own validated terminal; an unbound or overlapping request has no safe recovery boundary.
/// A request or answer above the size limit loses only its text: the terminal message still gives the token counts.
/// </summary>
internal sealed class AiProxyWebSocketExchange(int maximumBytes)
{
    private const int MaximumMessages = 2048;
    private const int MaximumResponseIdLength = 256;
    private const int RecentTerminalLimit = 128;
    private readonly List<byte[]> responses = new();
    private readonly Queue<string> terminalOrder = new();
    private readonly HashSet<string> terminalIds = new(StringComparer.Ordinal);
    private bool pending;
    private bool discarded;
    private bool prewarm;
    private bool sawCreated;
    private bool sawUnboundResponse;
    private bool interruptRequested;
    private byte[]? request;
    private string? responseId;
    private DateTimeOffset startedAt;
    private long responseBytes;
    private long requestBytes;
    private bool responseSkipped;
    private bool generates;
    private bool lostIncoming;
    private string? requestReason;
    private string? responseReason;

    internal bool Pending => pending;

    /// <summary>Memory held by the text of the current exchange.</summary>
    internal long HeldBytes => (request?.Length ?? 0) + (responseSkipped ? 0 : responseBytes);

    /// <summary>Gives up the text of the current exchange. Its sizes and token counts can still be published.</summary>
    internal bool ReleaseText()
    {
        if (HeldBytes == 0)
        {
            return false;
        }

        if (request is not null)
        {
            request = null;
            requestReason = ProxyObservedBody.MemoryLimit;
        }

        if (responses.Count != 0)
        {
            SkipResponse(ProxyObservedBody.MemoryLimit);
        }

        return true;
    }

    internal AiProxyWebSocketPhase Phase => !pending ? AiProxyWebSocketPhase.Idle :
        prewarm ? AiProxyWebSocketPhase.Prewarm :
        discarded ? AiProxyWebSocketPhase.Discarding :
        responseId is null ? AiProxyWebSocketPhase.AwaitingStart : AiProxyWebSocketPhase.Bound;

    internal AiProxyWebSocketExchangeStep Accept(byte[] message, bool outgoing, DateTimeOffset now)
    {
        ArgumentNullException.ThrowIfNull(message);
        try
        {
            using var document = JsonDocument.Parse(message);
            var root = document.RootElement;
            if (root.ValueKind != JsonValueKind.Object ||
                !TryReadUnique(root, "type", out var type) ||
                type.ValueKind != JsonValueKind.String || string.IsNullOrWhiteSpace(type.GetString()))
            {
                throw new AiProxyWebSocketMessageException(AiProxyWebSocketRejection.InvalidEnvelope);
            }

            var name = type.GetString()!;
            return outgoing ? AcceptRequest(root, name, message, now) : AcceptResponse(root, name, message);
        }
        catch (JsonException)
        {
            throw new AiProxyWebSocketMessageException(AiProxyWebSocketRejection.InvalidJson);
        }
    }

    /// <summary>A text message that was not kept, of which only the size and direction are known.</summary>
    internal AiProxyWebSocketExchangeStep AcceptOversize(long length, bool outgoing, DateTimeOffset now,
        string reason = ProxyObservedBody.OverCaptureLimit)
    {
        if (outgoing)
        {
            // Only response.create carries a conversation, so nothing else is expected at this size.
            if (pending && !ReleaseAfterLostMessage())
            {
                throw new AiProxyWebSocketMessageException(AiProxyWebSocketRejection.OverlappingCreate);
            }

            pending = true;
            startedAt = now;
            requestBytes = length;
            requestReason = reason;
            return new(AiProxyCaptureEvent.ExchangeLimit);
        }

        if (!pending)
        {
            return new(AiProxyCaptureEvent.ControlIgnored);
        }

        // This may have been the terminal message; then the next request is the only sign that the exchange ended.
        lostIncoming = true;
        generates = true;
        responseBytes += length;
        if (!responseSkipped)
        {
            SkipResponse(reason);
        }

        return new(AiProxyCaptureEvent.ExchangeLimit);
    }

    private void SkipResponse(string reason)
    {
        responseSkipped = true;
        responseReason = reason;
        responses.Clear();
    }

    // Safe only with a known identity: later messages of the old exchange are then recognized and ignored.
    private bool ReleaseAfterLostMessage()
    {
        if (!lostIncoming || responseId is null)
        {
            return false;
        }

        Reset(responseId);
        return true;
    }

    private AiProxyWebSocketExchangeStep AcceptRequest(JsonElement root, string name, byte[] message, DateTimeOffset now)
    {
        if (name == "session.update")
        {
            // Session configuration does not identify a new response and contributes no capture contents.
            if (!TryReadUnique(root, "session", out var session) || session.ValueKind != JsonValueKind.Object ||
                ReadResponseId(root) is not null)
            {
                throw new AiProxyWebSocketMessageException(AiProxyWebSocketRejection.InvalidSessionControl);
            }

            return new(AiProxyCaptureEvent.ControlIgnored);
        }

        if (name == "response.cancel")
        {
            var id = ReadResponseId(root);
            if (id is not null && (pending
                    ? !string.Equals(id, responseId, StringComparison.Ordinal)
                    : !terminalIds.Contains(id)))
            {
                throw new AiProxyWebSocketMessageException(AiProxyWebSocketRejection.InvalidCancellation);
            }

            // A cancel request is not itself confirmation of termination. Wait for the matching terminal event.
            return new(AiProxyCaptureEvent.ControlIgnored);
        }

        if (name == "response.interrupt")
        {
            // Codex 0.179.0 sends an explicit bound ID and discard_partial_items mode. No interrupted
            // content is eligible for publication, even if the server subsequently reports completion.
            var id = ReadResponseId(root);
            if (!pending || responseId is null || id != responseId || interruptRequested ||
                !TryReadUnique(root, "mode", out var mode) || mode.ValueKind != JsonValueKind.String ||
                !mode.ValueEquals("discard_partial_items"))
            {
                throw new AiProxyWebSocketMessageException(AiProxyWebSocketRejection.InvalidInterruption);
            }

            interruptRequested = true;
            DiscardCurrent();
            return new(AiProxyCaptureEvent.ControlIgnored);
        }

        if (name != "response.create")
        {
            throw new AiProxyWebSocketMessageException(AiProxyWebSocketRejection.UnknownOutgoing);
        }

        if (pending && !ReleaseAfterLostMessage())
        {
            throw new AiProxyWebSocketMessageException(AiProxyWebSocketRejection.OverlappingCreate);
        }

        // The explicit generate:false request is the Codex v2 prewarm. It can carry history, but it
        // does not generate a conversation. Track its boundary without retaining either message body.
        bool? generate = ReadGenerate(root);
        if (TryReadUnique(root, "response", out var inner))
        {
            if (inner.ValueKind != JsonValueKind.Object)
            {
                throw new AiProxyWebSocketMessageException(AiProxyWebSocketRejection.InvalidEnvelope);
            }

            bool? nested = ReadGenerate(inner);
            if (generate.HasValue && nested.HasValue)
            {
                throw new AiProxyWebSocketMessageException(AiProxyWebSocketRejection.InvalidGenerateFlag);
            }

            generate ??= nested;
        }

        pending = true;
        startedAt = now;
        if (generate == false)
        {
            prewarm = true;
            discarded = true;
            return new(AiProxyCaptureEvent.ControlIgnored);
        }

        generates = true;
        requestBytes = message.Length;
        if (message.Length > maximumBytes)
        {
            requestReason = ProxyObservedBody.OverCaptureLimit;
            return new(AiProxyCaptureEvent.ExchangeLimit);
        }

        request = message;
        return default;
    }

    private AiProxyWebSocketExchangeStep AcceptResponse(JsonElement root, string name, byte[] message)
    {
        // Codex 0.179.0 handles these independent metadata and engine timing notifications. None is
        // a response start, terminal or content event. Do not read their identity or retain payloads.
        if (name is "codex.rate_limits" or "codex.response.metadata" or "response.metadata" or
            "responsesapi.websocket_timing")
        {
            return new(AiProxyCaptureEvent.ControlIgnored);
        }

        if (name is "session.created" or "session.updated" or "rate_limits.updated")
        {
            if (ReadResponseId(root) is not null)
            {
                throw new AiProxyWebSocketMessageException(AiProxyWebSocketRejection.InvalidSessionControl);
            }

            return new(AiProxyCaptureEvent.ControlIgnored);
        }

        var id = ReadResponseId(root);
        bool completed = name == "response.completed";
        bool aborted = name is "response.failed" or "response.incomplete" or "response.cancelled" or "response.canceled";
        bool interruption = name is "response.interrupt.accepted" or "response.interrupt.failed";
        if (interruption)
        {
            // The acknowledgement may follow the actual terminal. A previously finished identity
            // cannot advance another exchange.
            if (id is not null && terminalIds.Contains(id))
            {
                return new(AiProxyCaptureEvent.ControlIgnored);
            }

            if (!interruptRequested || id is null || id != responseId)
            {
                throw new AiProxyWebSocketMessageException(AiProxyWebSocketRejection.InvalidInterruption);
            }

            return new(AiProxyCaptureEvent.ControlIgnored);
        }

        if (!IsResponseEvent(name))
        {
            var reason = name == "error" ? AiProxyWebSocketRejection.ProviderError : AiProxyWebSocketRejection.UnknownIncoming;
            if (pending && responseId is not null && id == responseId)
            {
                // This message cannot contribute to a known good capture. Retain just the established
                // identity and wait for its actual terminal. Never infer a boundary from an unknown event.
                DiscardCurrent();
                return new(AiProxyCaptureEvent.MessageRejected, Rejection: reason);
            }

            throw new AiProxyWebSocketMessageException(reason);
        }

        // Do not associate a late terminal or delta from a previous turn with a new turn.
        if (id is not null && terminalIds.Contains(id))
        {
            return new(AiProxyCaptureEvent.ControlIgnored);
        }

        if (!pending)
        {
            throw new AiProxyWebSocketMessageException(AiProxyWebSocketRejection.OrphanResponse);
        }

        if (id is not null && responseId is not null &&
            !string.Equals(id, responseId, StringComparison.Ordinal))
        {
            throw new AiProxyWebSocketMessageException(AiProxyWebSocketRejection.ForeignIdentity);
        }

        bool start = name is "response.created" or "response.queued" or "response.in_progress";
        if (start)
        {
            if (id is null)
            {
                throw new AiProxyWebSocketMessageException(AiProxyWebSocketRejection.MissingStartIdentity);
            }

            if (name == "response.created")
            {
                if (sawCreated)
                {
                    throw new AiProxyWebSocketMessageException(AiProxyWebSocketRejection.DuplicateStart);
                }

                sawCreated = true;
            }

            responseId ??= id;
        }
        else if (responseId is null)
        {
            // An arbitrary item/delta is not a response-start acknowledgement. Drop it rather than
            // binding the pending request to a potentially late event from the prior exchange.
            if (completed || aborted)
            {
                if (terminalOrder.Count != 0 || sawUnboundResponse || id is null)
                {
                    throw new AiProxyWebSocketMessageException(AiProxyWebSocketRejection.UnboundTerminal);
                }

                responseId = id;
            }
            else
            {
                sawUnboundResponse = true;
                return new(AiProxyCaptureEvent.UnboundMessageIgnored);
            }
        }

        if (completed || aborted)
        {
            if (id is null || responseId is null)
            {
                throw new AiProxyWebSocketMessageException(AiProxyWebSocketRejection.MissingTerminalIdentity);
            }

            if (aborted)
            {
                ValidateAbortedStatus(root, name);
                Reset(id);
                return new(AiProxyCaptureEvent.ExchangeAborted);
            }

            ValidateCompletedStatus(root);
        }

        bool reachedLimit = false;
        generates |= !start && !completed;
        if (!discarded)
        {
            responseBytes += message.Length;
            if (!responseSkipped &&
                (responses.Count >= MaximumMessages || responseBytes > maximumBytes - (request?.Length ?? 0)))
            {
                SkipResponse(ProxyObservedBody.OverCaptureLimit);
                reachedLimit = true;
            }

            if (!responseSkipped)
            {
                responses.Add(message);
            }
        }

        if (!completed)
        {
            return reachedLimit ? new(AiProxyCaptureEvent.ExchangeLimit) : default;
        }

        AiProxyWebSocketCompletion? result = null;
        bool wasPrewarm = prewarm;

        // A skipped request may have been a prewarm, which cannot be read any more. A prewarm generates no output,
        // so publish a skipped request only when output was seen.
        if (!discarded && generates)
        {
            result = new(id!,
                request is null ? ProxyObservedBody.WithoutText(requestBytes, requestReason!) : new("Stored", requestBytes, [request]),
                responseSkipped ? ProxyObservedBody.WithoutText(responseBytes, responseReason!) : new("Stored", responseBytes, responses.ToArray()),
                startedAt, message);
        }

        Reset(id!);
        return new(reachedLimit ? AiProxyCaptureEvent.ExchangeLimit :
            wasPrewarm ? AiProxyCaptureEvent.ControlIgnored : null, result);
    }

    private void DiscardCurrent()
    {
        discarded = true;
        request = null;
        responses.Clear();
        responseBytes = 0;
        requestBytes = 0;
    }

    private void Reset(string terminalId)
    {
        if (terminalOrder.Count == RecentTerminalLimit)
        {
            terminalIds.Remove(terminalOrder.Dequeue());
        }

        terminalOrder.Enqueue(terminalId);
        terminalIds.Add(terminalId);
        DiscardCurrent();
        pending = false;
        discarded = false;
        prewarm = false;
        sawCreated = false;
        sawUnboundResponse = false;
        interruptRequested = false;
        responseSkipped = false;
        generates = false;
        lostIncoming = false;
        requestReason = null;
        responseReason = null;
        responseId = null;
    }

    private static bool? ReadGenerate(JsonElement root)
    {
        if (!TryReadUnique(root, "generate", out var value))
        {
            return null;
        }

        return value.ValueKind switch
        {
            JsonValueKind.True => true,
            JsonValueKind.False => false,
            _ => throw new AiProxyWebSocketMessageException(AiProxyWebSocketRejection.InvalidGenerateFlag),
        };
    }

    private static void ValidateAbortedStatus(JsonElement root, string name)
    {
        // An explicit contradictory or nonstring status cannot establish a safe terminal boundary.
        // An omitted status is permitted because the event type and independently bound identity
        // already establish termination. Check both possible locations if present.
        if ((TryReadUnique(root, "status", out var outerStatus) && !MatchesAbortStatus(outerStatus, name)) ||
            (TryReadUnique(root, "response", out var response) &&
             TryReadUnique(response, "status", out var innerStatus) && !MatchesAbortStatus(innerStatus, name)))
        {
            throw new AiProxyWebSocketMessageException(AiProxyWebSocketRejection.InvalidAbort);
        }
    }

    private static bool MatchesAbortStatus(JsonElement status, string name)
    {
        if (status.ValueKind != JsonValueKind.String)
        {
            return false;
        }

        return name switch
        {
            "response.failed" => status.ValueEquals("failed"),
            "response.incomplete" => status.ValueEquals("incomplete"),
            "response.cancelled" or "response.canceled" => status.ValueEquals("cancelled") || status.ValueEquals("canceled"),
            _ => false,
        };
    }

    private static void ValidateCompletedStatus(JsonElement root)
    {
        if (!TryReadUnique(root, "response", out var response) || response.ValueKind != JsonValueKind.Object ||
            ReadId(response, "id") is null ||
            (TryReadUnique(response, "status", out var status) &&
             (status.ValueKind != JsonValueKind.String || !status.ValueEquals("completed"))))
        {
            throw new AiProxyWebSocketMessageException(AiProxyWebSocketRejection.InvalidCompletion);
        }
    }

    private static string? ReadResponseId(JsonElement root)
    {
        string? direct = ReadId(root, "response_id");
        string? nested = null;
        if (TryReadUnique(root, "response", out var response))
        {
            if (response.ValueKind != JsonValueKind.Object)
            {
                throw new AiProxyWebSocketMessageException(AiProxyWebSocketRejection.InvalidIdentity);
            }

            nested = ReadId(response, "id");
        }

        if (direct is not null && nested is not null && !string.Equals(direct, nested, StringComparison.Ordinal))
        {
            throw new AiProxyWebSocketMessageException(AiProxyWebSocketRejection.ConflictingIdentity);
        }

        return nested ?? direct;
    }

    private static string? ReadId(JsonElement root, string property)
    {
        if (!TryReadUnique(root, property, out var value) || value.ValueKind == JsonValueKind.Null)
        {
            return null;
        }

        if (value.ValueKind != JsonValueKind.String || value.GetString() is not { } id ||
            id.Length is 0 or > MaximumResponseIdLength || string.IsNullOrWhiteSpace(id))
        {
            throw new AiProxyWebSocketMessageException(AiProxyWebSocketRejection.InvalidIdentity);
        }

        return id;
    }

    private static bool TryReadUnique(JsonElement root, string name, out JsonElement value)
    {
        bool found = false;
        value = default;
        foreach (var candidate in root.EnumerateObject())
        {
            if (!candidate.NameEquals(name))
            {
                continue;
            }

            if (found)
            {
                throw new AiProxyWebSocketMessageException(AiProxyWebSocketRejection.DuplicateField);
            }

            found = true;
            value = candidate.Value;
        }

        return found;
    }

    private static bool IsResponseEvent(string name) => name is
        "response.created" or "response.queued" or "response.in_progress" or "response.completed" or
        "response.failed" or "response.incomplete" or "response.cancelled" or "response.canceled" or
        "response.output_item.added" or "response.output_item.done" or
        "response.content_part.added" or "response.content_part.done" or
        "response.output_text.delta" or "response.output_text.done" or "response.output_text.annotation.added" or
        "response.refusal.delta" or "response.refusal.done" or
        "response.function_call_arguments.delta" or "response.function_call_arguments.done" or
        "response.custom_tool_call_input.delta" or "response.custom_tool_call_input.done" or
        "response.reasoning_summary_part.added" or "response.reasoning_summary_part.done" or
        "response.reasoning_summary_text.delta" or "response.reasoning_summary_text.done" or
        "response.reasoning_text.delta" or "response.reasoning_text.done" or
        "response.audio.delta" or "response.audio.done" or
        "response.audio.transcript.delta" or "response.audio.transcript.done" or
        "response.web_search_call.in_progress" or "response.web_search_call.searching" or "response.web_search_call.completed" or
        "response.file_search_call.in_progress" or "response.file_search_call.searching" or "response.file_search_call.completed" or
        "response.code_interpreter_call.in_progress" or "response.code_interpreter_call.interpreting" or
        "response.code_interpreter_call.completed" or "response.code_interpreter_call_code.delta" or "response.code_interpreter_call_code.done" or
        "response.mcp_call.in_progress" or "response.mcp_call.completed" or "response.mcp_call.failed" or
        "response.mcp_call_arguments.delta" or "response.mcp_call_arguments.done" or
        "response.mcp_list_tools.in_progress" or "response.mcp_list_tools.completed" or "response.mcp_list_tools.failed" or
        "response.image_generation_call.in_progress" or "response.image_generation_call.generating" or
        "response.image_generation_call.partial_image" or "response.image_generation_call.completed";
}

