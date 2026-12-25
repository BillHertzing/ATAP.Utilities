using System;
using System.Collections.Generic;
using System.Linq;

namespace ATAP.Utilities.BoltOns.AIProxy;

/// <summary>
/// Maps one completed observation to a new exchange with one provider attempt and empty exchange tags.
/// AttemptOrdinal orders provider calls from zero within the exchange. The prompt is
/// the SanitizerV1 result of the last user turn; request and response rows record only capture status and byte counts. No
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
        if (!settings.IsAvailable || observed.Route.TrafficClass != "Conversation")
        {
            throw new InvalidOperationException("The observation is outside the capture policy.");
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


        SanitizedPrompt? prompt = null;

        if (observed.Request.Status == "Stored" && observed.Request.Messages.Count > 0)
        {
            var source = observed.Request.Messages[^1];
            prompt = AiProxyPromptSanitizer.Sanitize(AiProxyPromptSanitizer.ExtractLastUserText(source));

        }

        var exchange = new ProxyCaptureExchange(
            exchangeId, newId(), Bounded(observed.Harness, 64) ?? "unknown", null, Bounded(observed.Route.Provider, 64) ?? "unknown",
            null, null, null, null, null,
            exchangeId.ToString("D"),
            Bounded($"{observed.Route.TrafficClass}:{observed.Route.PathFamily}", 128) ?? "unknown",
            AiProxyCaptureSettings.CurrentConsentVersion, started, recordedAtUtc, settings.DeviceInstallationId, null);
        var providerAttempt = new ProxyCaptureAttempt(newId(), 0, "Completed",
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
                metric.Value.ToString(System.Globalization.CultureInfo.InvariantCulture), null,
                true, completed))
            .ToArray();


        var request = new ProxyCaptureRequest(Payload(observed.Protocol, observed.Request, started),
            null, null, null, null);
        var response = new ProxyCaptureResponse(
            Payload(observed.Protocol, observed.Response, completed),
            observed.StatusCode is >= 100 and <= 599 ? observed.StatusCode : null, null);
        return new ProxyCaptureUnit(exchange, providerAttempt,
            prompt is null ? null : new ProxyCapturePrompt(prompt.Text, prompt.ClassificationCode, recordedAtUtc),
            [], request, response, usage, metrics);
    }

    private static ProxyCapturePayload Payload(string protocol, ProxyObservedBody body, DateTimeOffset at)
    {
        var status = body.Status == "Stored" ? "PolicyOmitted" : body.Status;
        return new ProxyCapturePayload(protocol, null, null, null, null, null, body.ObservedBytes, status, body.Reason ?? status, at);
    }
    private static string? Bounded(string? value, int maximum)
    {
        var trimmed = value?.Trim();
        return string.IsNullOrEmpty(trimmed) ? null : trimmed.Length <= maximum ? trimmed : trimmed[..maximum].TrimEnd();
    }
}
