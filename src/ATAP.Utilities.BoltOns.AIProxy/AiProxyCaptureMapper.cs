using System;
using System.Collections.Generic;
using System.Linq;
using System.Text;

namespace ATAP.Utilities.BoltOns.AIProxy;

/// <summary>
/// Maps one completed observation to one capture unit: a new exchange with a single attempt (ordinal 0). The prompt is
/// the SanitizerV1 result of the last user turn; raw bodies go only to the device-only request and response rows; no
/// headers are stored. Only catalog metric codes are kept, at most 36, so a usage row never breaks the metric foreign key.
/// </summary>
internal static class AiProxyCaptureMapper
{
    private static readonly HashSet<string> CatalogMetricCodes = new(StringComparer.Ordinal)
    {
        "cache_read_tokens", "cache_write_tokens", "reasoning_tokens", "response_bytes", "response_chunks", "tool_tokens",
        "input_tokens", "total_tokens", "cache_write_5m_tokens", "cache_write_1h_tokens", "cache_write_30m_tokens",
        "cache_write_12h_tokens",
    };

    internal static ProxyCaptureUnit Map(ProxyObservedConversation observed, AiProxyCaptureSettings settings,
        DateTimeOffset recordedAtUtc, Func<Guid>? newId = null)
    {
        ArgumentNullException.ThrowIfNull(observed);
        if (!settings.IsActive)
        {
            throw new InvalidOperationException("Capture is not active.");
        }

        newId ??= Guid.NewGuid;
        var started = observed.StartedAtUtc == default ? recordedAtUtc : observed.StartedAtUtc;
        var completed = observed.CompletedAtUtc == default ? recordedAtUtc : observed.CompletedAtUtc;
        if (completed < started)
        {
            completed = started;
        }

        if (recordedAtUtc < started)
        {
            recordedAtUtc = started;
        }

        var exchangeId = newId();
        var requestBody = Joined(observed.Request);
        var websocket = observed.Protocol.StartsWith("WebSocket", StringComparison.Ordinal);
        SanitizedPrompt? prompt = null;
        string? model = null;
        if (observed.Request.Status == "Stored" && observed.Request.Messages.Count > 0)
        {
            var source = observed.Request.Messages[^1];
            prompt = AiProxyPromptSanitizer.Sanitize(AiProxyPromptSanitizer.ExtractLastUserText(source));
            model = AiProxyPromptSanitizer.ExtractModel(source);
        }

        var exchange = new ProxyCaptureExchange(
            exchangeId, newId(), Bounded(observed.Harness, 64) ?? "unknown", null, Bounded(observed.Route.Provider, 64) ?? "unknown",
            model, null, null, null, null,
            Bounded(observed.ResponseId, 128) ?? exchangeId.ToString("D"),
            Bounded($"{observed.Route.TrafficClass}:{observed.Route.PathFamily}", 128) ?? "unknown",
            settings.ConsentVersion!, started, recordedAtUtc, settings.DeviceInstallationId, null);
        var attempt = new ProxyCaptureAttempt(newId(), 0, "Completed",
            observed.StatusCode is >= 100 and <= 599 ? observed.StatusCode : null, started, completed,
            observed.Response.ObservedBytes, observed.Response.Messages.Count);

        var usage = observed.Usage is { } parsed
            ? new ProxyCaptureUsage(parsed.RequestTokens, parsed.ResponseTokens, parsed.CacheTokens, parsed.AvailabilityCode,
                parsed.AvailabilityReason, parsed.ProviderReported, completed)
            : new ProxyCaptureUsage(null, null, null, "Missing", "UsageUnavailable", false, completed);
        var metrics = (observed.Usage?.Metrics ?? [])
            .Where(metric => CatalogMetricCodes.Contains(metric.MetricCode))
            .Take(AiProxyUploadPayload.MaximumMetricsPerAttempt)
            .Select((metric, ordinal) => new ProxyCaptureMetric(newId(), ordinal, "Response", metric.MetricCode,
                metric.Value.ToString(System.Globalization.CultureInfo.InvariantCulture), Bounded(metric.SourceField, 128),
                true, completed))
            .ToArray();

        var format = websocket ? "WebSocketMessages" : "HttpEntityBytes";
        var request = new ProxyCaptureRequest(Payload(observed.Protocol, observed.Request, requestBody, format, started),
            null, null, null, null);
        var response = new ProxyCaptureResponse(
            Payload(observed.Protocol, observed.Response, Joined(observed.Response), format, completed),
            observed.StatusCode is >= 100 and <= 599 ? observed.StatusCode : null, Bounded(observed.ResponseId, 256));
        return new ProxyCaptureUnit(exchange, attempt,
            prompt is null ? null : new ProxyCapturePrompt(prompt.Text, prompt.ClassificationCode, recordedAtUtc),
            [], request, response, usage, metrics);
    }

    private static ProxyCapturePayload Payload(string protocol, ProxyObservedBody body, byte[]? bytes, string format,
        DateTimeOffset at) =>
        body.Status == "Stored" && bytes is not null
            ? new ProxyCapturePayload(protocol, null, null, null, format, bytes, body.ObservedBytes, "Stored", null, at)
            : new ProxyCapturePayload(protocol, null, null, null, null, null, body.ObservedBytes,
                body.Status == "Stored" ? "Absent" : body.Status, body.Status == "Stored" ? "NoBody" : body.Status, at);

    /// <summary>HTTP bodies are one entity; WebSocket messages are stored as a JSON array of the JSON messages.</summary>
    private static byte[]? Joined(ProxyObservedBody body)
    {
        if (body.Status != "Stored")
        {
            return null;
        }

        if (body.Messages.Count == 1)
        {
            return body.Messages[0];
        }

        var joined = new List<byte>((int)Math.Min(int.MaxValue, body.ObservedBytes + body.Messages.Count + 2)) { (byte)'[' };
        for (var index = 0; index < body.Messages.Count; index++)
        {
            if (index > 0)
            {
                joined.Add((byte)',');
            }

            joined.AddRange(body.Messages[index]);
        }

        joined.Add((byte)']');
        return joined.ToArray();
    }

    private static string? Bounded(string? value, int maximum)
    {
        var trimmed = value?.Trim();
        return string.IsNullOrEmpty(trimmed) ? null : trimmed.Length <= maximum ? trimmed : trimmed[..maximum].TrimEnd();
    }
}
