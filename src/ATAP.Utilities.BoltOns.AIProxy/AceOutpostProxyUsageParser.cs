using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using System.Text.Json;

namespace ATAP.Utilities.BoltOns.AIProxy;

internal sealed record ProxyUsageMetric(string MetricCode, long Value, string SourceField);

internal sealed record ProxyUsageObservation(
    long? RequestTokens, long? ResponseTokens, long? CacheTokens, string AvailabilityCode,
    string? AvailabilityReason, bool ProviderReported, IReadOnlyList<ProxyUsageMetric> Metrics);

/// <summary>Interprets a bounded, already classified, single logical provider response.</summary>
internal static class AceOutpostProxyUsageParser
{
    // Not below AiProxyAdmissionLifecycle.CaptureMaximumBytes, or a captured answer would lose its token counts.
    internal const int MaximumCharacters = 4 * 1024 * 1024;
    private const int MaximumSegments = 8192;
    private static readonly JsonDocumentOptions JsonOptions = new() { MaxDepth = 32 };

    internal static ProxyUsageObservation Parse(string provider, string format, string[] segments)
    {
        bool anthropic = provider == "AnthropicMessages";
        if (provider is not ("AnthropicMessages" or "OpenAiResponses" or "CodexResponses") ||
            format is not ("Json" or "Sse" or "WebSocketMessages") ||
            (format == "WebSocketMessages" && provider != "CodexResponses"))
        {
            return Missing("UnsupportedFormat");
        }

        if (segments.Length == 0)
        {
            return Missing("EmptyResponse");
        }

        if (segments.Length > MaximumSegments || segments.Sum(segment => (long)segment.Length) > MaximumCharacters)
        {
            return Missing("BodyTooLarge");
        }

        try
        {
            if (format == "Json")
            {
                using var document = JsonDocument.Parse(string.Concat(segments), JsonOptions);
                var root = document.RootElement;
                if (anthropic)
                {
                    return Match(root, "type", "message")
                        ? ReadAnthropicUsage(root, "usage").ToObservation(anthropic: true)
                        : Missing("UnsupportedEnvelope");
                }

                if (!Match(root, "object", "response"))
                {
                    return Missing("UnsupportedEnvelope");
                }

                return Match(root, "status", "completed")
                    ? ReadOpenAiUsage(root, "usage", provider == "CodexResponses").ToObservation()
                    : Missing("IncompleteResponse");
            }

            var observation = new StreamObservation(anthropic, provider == "CodexResponses");
            if (format == "Sse")
            {
                if (!ReadSse(string.Concat(segments), observation))
                {
                    return Missing("IncompleteResponse");
                }
            }
            else
            {
                foreach (string message in segments)
                {
                    observation.Accept(message, null);
                }
            }

            return observation.Complete();
        }
        catch (AmbiguousExchangeException)
        {
            return Missing("AmbiguousExchange");
        }
        catch (Exception error) when (error is JsonException or FormatException or OverflowException)
        {
            return Missing("InvalidEnvelope");
        }
    }

    internal static ProxyUsageObservation Missing(string reason) =>
        new(null, null, null, "Missing", reason, false, []);

    private static bool ReadSse(string text, StreamObservation observation)
    {
        using var reader = new StringReader(text);
        var data = new System.Text.StringBuilder();
        string? eventName = null;
        bool hasData = false;
        while (reader.ReadLine() is { } line)
        {
            if (line.Length == 0)
            {
                if (hasData)
                {
                    observation.Accept(data.ToString(), eventName);
                }

                eventName = null;
                data.Clear();
                hasData = false;
                continue;
            }

            if (line.StartsWith("event:", StringComparison.Ordinal))
            {
                eventName = line[6..].TrimStart(' ');
            }
            else if (line.StartsWith("data:", StringComparison.Ordinal))
            {
                if (hasData)
                {
                    data.Append('\n');
                }

                data.Append(line.AsSpan(line.Length > 5 && line[5] == ' ' ? 6 : 5));
                hasData = true;
            }
        }

        // An SSE event is dispatched only after a blank line.
        return !hasData;
    }

    private static UsageFields ReadAnthropicUsage(JsonElement envelope, string source)
    {
        var usage = ObjectProperty(envelope, "usage");
        var fields = new UsageFields
        {
            Input = Count(usage, "input_tokens"),
            Output = Count(usage, "output_tokens"),
            Read = Count(usage, "cache_read_input_tokens"),
            Written = Count(usage, "cache_creation_input_tokens"),
        };

        fields.SetMetric("input_tokens", fields.Input, source + ".input_tokens");
        fields.SetMetric("cache_read_tokens", fields.Read, source + ".cache_read_input_tokens");
        fields.SetMetric("cache_write_tokens", fields.Written, source + ".cache_creation_input_tokens");
        var cache = ObjectProperty(usage, "cache_creation");
        fields.SetMetric("cache_write_5m_tokens", Count(cache, "ephemeral_5m_input_tokens"), source + ".cache_creation.ephemeral_5m_input_tokens");
        fields.SetMetric("cache_write_1h_tokens", Count(cache, "ephemeral_1h_input_tokens"), source + ".cache_creation.ephemeral_1h_input_tokens");
        fields.SetMetric("total_tokens", Count(usage, "total_tokens"), source + ".total_tokens");
        fields.SetMetric("reasoning_tokens", Count(usage, "reasoning_tokens"), source + ".reasoning_tokens");
        fields.SetMetric("tool_tokens", Count(usage, "tool_tokens"), source + ".tool_tokens");
        return fields;
    }

    private static UsageFields ReadOpenAiUsage(JsonElement envelope, string source, bool codex)
    {
        var usage = ObjectProperty(envelope, "usage");
        var input = ObjectProperty(usage, "input_tokens_details");
        var output = ObjectProperty(usage, "output_tokens_details");
        var writes = ObjectProperty(input, "cache_write_tokens_details");
        var fields = new UsageFields
        {
            Input = Count(usage, "input_tokens"),
            Output = Count(usage, "output_tokens"),
            Read = Count(input, "cached_tokens"),
            Written = Count(input, "cache_write_tokens"),
        };
        long? reasoning = Count(output, "reasoning_tokens");
        if (fields.Read > fields.Input || fields.Written > fields.Input || reasoning > fields.Output ||
            (codex && fields.Input is { } totalInput &&
             fields.Read.GetValueOrDefault() > totalInput - fields.Written.GetValueOrDefault()))
        {
            throw new FormatException("Provider details exceed the applicable token count.");
        }

        fields.SetMetric("cache_read_tokens", fields.Read, source + ".input_tokens_details.cached_tokens");
        fields.SetMetric("cache_write_tokens", fields.Written, source + ".input_tokens_details.cache_write_tokens");
        fields.SetMetric("cache_write_30m_tokens", Count(writes, "ttl_30m_tokens"), source + ".input_tokens_details.cache_write_tokens_details.ttl_30m_tokens");
        fields.SetMetric("cache_write_12h_tokens", Count(writes, "ttl_12h_tokens"), source + ".input_tokens_details.cache_write_tokens_details.ttl_12h_tokens");
        fields.SetMetric("total_tokens", Count(usage, "total_tokens"), source + ".total_tokens");
        fields.SetMetric("reasoning_tokens", reasoning, source + ".output_tokens_details.reasoning_tokens");
        fields.SetMetric("tool_tokens", Count(output, "tool_tokens"), source + ".output_tokens_details.tool_tokens");
        return fields;
    }

    private static bool Match(JsonElement owner, string name, string expected) =>
        Property(owner, name) is { ValueKind: JsonValueKind.String } value && value.ValueEquals(expected);

    private static long? Count(JsonElement owner, string name)
    {
        var value = Property(owner, name);
        if (value.ValueKind is JsonValueKind.Undefined or JsonValueKind.Null)
        {
            return null;
        }

        return value.ValueKind == JsonValueKind.Number && value.TryGetInt64(out long number) && number >= 0
            ? number
            : throw new FormatException("Invalid provider counter.");
    }

    private static JsonElement ObjectProperty(JsonElement owner, string name)
    {
        var value = Property(owner, name);
        return value.ValueKind switch
        {
            JsonValueKind.Object => value,
            JsonValueKind.Undefined or JsonValueKind.Null => default,
            _ => throw new FormatException("Invalid provider object."),
        };
    }

    private static JsonElement Property(JsonElement owner, string name)
    {
        if (owner.ValueKind == JsonValueKind.Undefined)
        {
            return default;
        }

        if (owner.ValueKind != JsonValueKind.Object)
        {
            throw new FormatException("Invalid provider envelope.");
        }

        JsonElement result = default;
        foreach (var property in owner.EnumerateObject())
        {
            if (!property.NameEquals(name))
            {
                continue;
            }

            if (result.ValueKind != JsonValueKind.Undefined)
            {
                throw new FormatException("Ambiguous provider field.");
            }

            result = property.Value;
        }

        return result;
    }

    private sealed class AmbiguousExchangeException : Exception;

    private sealed class StreamObservation(bool anthropic, bool codex)
    {
        private UsageFields? usage;
        private string? responseId;
        private bool stopped;
        private bool sawAnthropicDelta;
        private bool failed;

        internal void Accept(string data, string? eventName)
        {
            // Some SSE transports emit a sentinel after their structured completion.
            if (data == "[DONE]")
            {
                return;
            }

            using var document = JsonDocument.Parse(data, JsonOptions);
            var root = document.RootElement;
            var type = Property(root, "type");
            if (type.ValueKind != JsonValueKind.String)
            {
                throw new FormatException("Invalid provider event type.");
            }

            if (!string.IsNullOrEmpty(eventName) && !type.ValueEquals(eventName))
            {
                throw new FormatException("SSE event name and body disagree.");
            }

            string name = type.GetString()!;
            if (name == "error" || (!anthropic && name is "response.failed" or "response.incomplete"))
            {
                failed = true;
            }
            else if (anthropic)
            {
                AcceptAnthropic(root, name);
            }
            else if (name == "response.completed")
            {
                var response = ObjectProperty(root, "response");
                string id = ReadId(response);
                if (responseId is not null && !string.Equals(responseId, id, StringComparison.Ordinal))
                {
                    throw new AmbiguousExchangeException();
                }

                var next = ReadOpenAiUsage(response, "response.usage", codex);
                if (usage is not null && !usage.HasSameCounts(next))
                {
                    throw new FormatException("Repeated provider completion disagrees.");
                }

                if (Property(response, "status").ValueKind != JsonValueKind.Undefined &&
                    !Match(response, "status", "completed"))
                {
                    throw new FormatException("Completion status disagrees with event.");
                }

                usage = next;
                responseId = id;
                stopped = true;
            }
        }

        internal ProxyUsageObservation Complete() =>
            failed || !stopped || (anthropic && !sawAnthropicDelta)
                ? Missing("IncompleteResponse")
                : usage!.ToObservation(anthropic);

        private void AcceptAnthropic(JsonElement root, string name)
        {
            if (name == "message_start")
            {
                var message = ObjectProperty(root, "message");
                string id = ReadId(message);
                if (responseId is not null)
                {
                    if (!string.Equals(responseId, id, StringComparison.Ordinal))
                    {
                        throw new AmbiguousExchangeException();
                    }

                    throw new FormatException("Repeated message start.");
                }

                responseId = id;
                usage = ReadAnthropicUsage(message, "message.usage");
            }
            else if (name == "message_delta")
            {
                if (usage is null || stopped)
                {
                    throw new FormatException("Message delta out of order.");
                }

                usage.ApplyCumulative(ReadAnthropicUsage(root, "usage"));
                sawAnthropicDelta = true;
            }
            else if (name == "message_stop")
            {
                if (usage is null || stopped)
                {
                    throw new FormatException("Message stop out of order.");
                }

                stopped = true;
            }
        }

        private static string ReadId(JsonElement envelope)
        {
            var value = Property(envelope, "id");
            return value.ValueKind == JsonValueKind.String && value.GetString() is { Length: > 0 and <= 256 } id
                ? id
                : throw new FormatException("Missing provider response identity.");
        }
    }

    private sealed class UsageFields
    {
        private readonly Dictionary<string, ProxyUsageMetric> metrics = new(StringComparer.Ordinal);
        internal long? Input { get; set; }
        internal long? Output { get; set; }
        internal long? Read { get; set; }
        internal long? Written { get; set; }

        internal void SetMetric(string code, long? value, string source)
        {
            if (value is { } observed)
            {
                metrics[code] = new(code, observed, source);
            }
        }

        internal void ApplyCumulative(UsageFields newer)
        {
            Input = Advance(Input, newer.Input);
            Output = Advance(Output, newer.Output);
            Read = Advance(Read, newer.Read);
            Written = Advance(Written, newer.Written);
            foreach (var metric in newer.metrics.Values)
            {
                if (metrics.TryGetValue(metric.MetricCode, out var prior))
                {
                    _ = Advance(prior.Value, metric.Value);
                }

                metrics[metric.MetricCode] = metric;
            }
        }

        internal bool HasSameCounts(UsageFields other) =>
            Input == other.Input && Output == other.Output && Read == other.Read && Written == other.Written &&
            metrics.Count == other.metrics.Count &&
            metrics.Values.All(metric => other.metrics.TryGetValue(metric.MetricCode, out var match) && match == metric);

        internal ProxyUsageObservation ToObservation(bool anthropic = false)
        {
            long? request = Input;
            if (anthropic && Input is { } input)
            {
                request = checked(input + Read.GetValueOrDefault() + Written.GetValueOrDefault());
            }

            bool complete = request is not null && Output is not null;
            bool partial = (request is null) != (Output is null);
            return new(request, Output, Read, complete ? "Complete" : partial ? "Partial" : "Missing",
                complete ? null : partial ? "PartialUsage" : "MissingUsage",
                request is not null || Output is not null || metrics.Count > 0,
                metrics.Values.ToArray());
        }

        private static long? Advance(long? prior, long? newer) =>
            newer < prior ? throw new FormatException("Provider cumulative counter decreased.") : newer ?? prior;
    }
}
