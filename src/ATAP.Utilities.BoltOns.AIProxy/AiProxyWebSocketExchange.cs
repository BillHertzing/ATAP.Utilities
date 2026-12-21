using System;
using System.Collections.Generic;
using System.IO;
using System.Text.Json;

namespace ATAP.Utilities.BoltOns.AIProxy;

internal sealed record AiProxyWebSocketCompletion(
    string ResponseId, ProxyObservedBody Request, ProxyObservedBody Response, DateTimeOffset StartedAtUtc);

internal readonly record struct AiProxyWebSocketExchangeStep(
    AiProxyCaptureEvent? Diagnostic = null, AiProxyWebSocketCompletion? Completion = null);

/// <summary>
/// A socket can carry successive Responses exchanges. Retain at most one attributable exchange, and bound its
/// retained messages independently of the connection lifetime. Ambiguous message sequences stop capture.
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
    private bool sawUnboundResponse;
    private byte[]? request;
    private string? responseId;
    private DateTimeOffset startedAt;
    private long responseBytes;

    internal bool Pending => pending;

    internal AiProxyWebSocketExchangeStep Accept(byte[] message, bool outgoing, DateTimeOffset now)
    {
        ArgumentNullException.ThrowIfNull(message);
        using var document = JsonDocument.Parse(message);
        var root = document.RootElement;
        if (root.ValueKind != JsonValueKind.Object ||
            !TryReadUnique(root, "type", out var type) ||
            type.ValueKind != JsonValueKind.String)
        {
            throw new InvalidDataException("Invalid WebSocket conversation message.");
        }

        var name = type.GetString()!;
        return outgoing ? AcceptRequest(root, name, message, now) : AcceptResponse(root, name, message);
    }

    private AiProxyWebSocketExchangeStep AcceptRequest(JsonElement root, string name, byte[] message, DateTimeOffset now)
    {
        if (name == "session.update")
        {
            // Session configuration does not identify a new response and contributes no capture contents.
            if (!TryReadUnique(root, "session", out var session) || session.ValueKind != JsonValueKind.Object ||
                ReadResponseId(root) is not null)
            {
                throw new InvalidDataException("Invalid WebSocket session control.");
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
                throw new InvalidDataException("Ambiguous WebSocket cancellation.");
            }

            // A cancel request is not itself confirmation of termination. Wait for the matching terminal event.
            return new(AiProxyCaptureEvent.ControlIgnored);
        }

        if (name != "response.create" || pending)
        {
            throw new InvalidDataException("Ambiguous WebSocket conversation request.");
        }

        pending = true;
        startedAt = now;
        if (message.Length > maximumBytes)
        {
            discarded = true;
            return new(AiProxyCaptureEvent.ExchangeLimit);
        }

        request = message;
        return default;
    }

    private AiProxyWebSocketExchangeStep AcceptResponse(JsonElement root, string name, byte[] message)
    {
        // Codex emits these protocol metadata events out of band, sometimes before response.created.
        // They are not response content and never establish identity or advance the pending exchange.
        if (name is "codex.rate_limits" or "codex.response.metadata")
        {
            return new(AiProxyCaptureEvent.ControlIgnored);
        }

        if (name is "session.created" or "session.updated" or "rate_limits.updated")
        {
            if (ReadResponseId(root) is not null)
            {
                throw new InvalidDataException("Response identity in WebSocket session control.");
            }

            return new(AiProxyCaptureEvent.ControlIgnored);
        }

        // Do not associate a late terminal from the previous turn with a new turn.
        var id = ReadResponseId(root);
        bool completed = name == "response.completed";
        bool aborted = name is "response.failed" or "response.incomplete" or "response.cancelled" or "response.canceled";
        if (!IsResponseEvent(name))
        {
            throw new InvalidDataException("Unattributable WebSocket response.");
        }

        if (id is not null && terminalIds.Contains(id))
        {
            return new(AiProxyCaptureEvent.ControlIgnored);
        }

        if (!pending)
        {
            throw new InvalidDataException("Unattributable WebSocket response.");
        }

        if (id is not null && responseId is not null &&
            !string.Equals(id, responseId, StringComparison.Ordinal))
        {
            throw new InvalidDataException("Ambiguous WebSocket response identity.");
        }

        // An arbitrary item/delta is not a response-start acknowledgment. Drop it instead of binding the
        // still-pending request to a potentially late event from the prior exchange.
        if (responseId is null)
        {
            if (name is "response.created" or "response.queued" or "response.in_progress")
            {
                responseId = id ?? throw new InvalidDataException("Missing WebSocket response-start identity.");
            }
            else if (completed || aborted)
            {
                if (terminalOrder.Count != 0 || sawUnboundResponse || id is null)
                {
                    throw new InvalidDataException("Unbound WebSocket terminal response.");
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
                throw new InvalidDataException("Missing WebSocket terminal response identity.");
            }

            if (aborted)
            {
                Reset(id);
                return new(AiProxyCaptureEvent.ExchangeAborted);
            }

            ValidateCompletedStatus(root);
        }

        bool reachedLimit = false;
        if (!discarded)
        {
            if (responses.Count >= MaximumMessages || responseBytes + message.Length > maximumBytes - request!.Length)
            {
                discarded = true;
                reachedLimit = true;
                request = null;
                responses.Clear();
            }
            else
            {
                responses.Add(message);
                responseBytes += message.Length;
            }
        }

        if (!completed)
        {
            return reachedLimit ? new(AiProxyCaptureEvent.ExchangeLimit) : default;
        }

        AiProxyWebSocketCompletion? result = null;
        if (!discarded)
        {
            var capturedRequest = request!;
            result = new(id!, new("Stored", capturedRequest.Length, [capturedRequest]),
                new("Stored", responseBytes, responses.ToArray()), startedAt);
        }

        Reset(id!);
        return new(reachedLimit ? AiProxyCaptureEvent.ExchangeLimit : null, result);
    }

    private void Reset(string terminalId)
    {
        if (terminalOrder.Count == RecentTerminalLimit)
        {
            terminalIds.Remove(terminalOrder.Dequeue());
        }

        terminalOrder.Enqueue(terminalId);
        terminalIds.Add(terminalId);
        pending = false;
        discarded = false;
        sawUnboundResponse = false;
        request = null;
        responseId = null;
        responses.Clear();
        responseBytes = 0;
    }

    private static void ValidateCompletedStatus(JsonElement root)
    {
        if (!TryReadUnique(root, "response", out var response) || response.ValueKind != JsonValueKind.Object ||
            ReadId(response, "id") is null ||
            (TryReadUnique(response, "status", out var status) &&
             (status.ValueKind != JsonValueKind.String || !status.ValueEquals("completed"))))
        {
            throw new InvalidDataException("Invalid WebSocket completion.");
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
                throw new InvalidDataException("Invalid WebSocket response identity.");
            }

            nested = ReadId(response, "id");
        }

        if (direct is not null && nested is not null && !string.Equals(direct, nested, StringComparison.Ordinal))
        {
            throw new InvalidDataException("Conflicting WebSocket response identity.");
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
            throw new InvalidDataException("Invalid WebSocket response identity.");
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
                throw new InvalidDataException("Duplicate WebSocket conversation field.");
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

