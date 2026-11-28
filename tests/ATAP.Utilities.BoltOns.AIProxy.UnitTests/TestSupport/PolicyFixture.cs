using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using System.Text.Json;
using ATAP.Utilities.BoltOns.AIProxy;
using Method = ATAP.Utilities.BoltOns.AIProxy.ProxyRequestMethod;
using Transport = ATAP.Utilities.BoltOns.AIProxy.ProxyRequestTransport;

namespace ATAP.Utilities.BoltOns.AIProxy.UnitTests.TestSupport;

/// <summary>
/// The archived effective policy (R2-Proxy-Legacy-Allowlist handoff, EffectivePolicy) that the embedded
/// product policy must equal, plus helpers shared by the route policy tests.
/// </summary>
internal static class PolicyFixture
{
    internal const string Messages = "https://api.anthropic.com/v1/messages";
    internal const string Startup = "https://api.anthropic.com/api/hello";
    internal const string Responses = "https://chatgpt.com/backend-api/codex/responses";

    private static readonly Lazy<JsonDocument> ArchivedDocument = new(() =>
        JsonDocument.Parse(File.ReadAllBytes(Path.Combine(AppContext.BaseDirectory, "Fixtures", "ArchivedEffectivePolicy.json"))));

    internal static JsonElement Archived => ArchivedDocument.Value.RootElement;

    internal static JsonDocument ReadEmbedded()
    {
        using var stream = typeof(AceOutpostProxyRoutePolicy).Assembly.GetManifestResourceStream(AceOutpostProxyRoutePolicy.ResourceName)
            ?? throw new InvalidDataException("Embedded policy resource missing.");
        return JsonDocument.Parse(stream);
    }

    internal static bool Allows(
        AceOutpostProxyRoutePolicy policy,
        string target,
        Method method,
        Transport transport = Transport.Http,
        string? client = "codex",
        long bodyBytes = 0,
        string? redirect = null) =>
        policy.TryMatchProvider(client, target, method, transport, bodyBytes, redirect, out _);

    /// <summary>One row per archived provider path family × method × transport (the harness VerifyAllFamilies loop).</summary>
    internal static IEnumerable<object[]> ProviderFamilyRows()
    {
        foreach (var provider in Archived.GetProperty("Providers").EnumerateArray())
        {
            var name = provider.GetProperty("Name").GetString()!;
            foreach (var path in provider.GetProperty("PathFamilies").EnumerateArray().Select(value => value.GetString()!))
            {
                foreach (var method in provider.GetProperty("Methods").EnumerateArray().Select(value => value.GetString()!))
                {
                    foreach (var transport in provider.GetProperty("Transports").EnumerateArray().Select(value => value.GetString()!))
                    {
                        yield return [name, method, transport, path];
                    }
                }
            }
        }
    }

    internal static IEnumerable<object[]> TunnelHostRows() =>
        Archived.GetProperty("TunnelHosts").EnumerateArray().Select(tunnel => new object[] { tunnel.GetProperty("Host").GetString()! });

    internal static JsonElement Provider(string name) =>
        Archived.GetProperty("Providers").EnumerateArray().Single(provider => provider.GetProperty("Name").GetString() == name);
}
