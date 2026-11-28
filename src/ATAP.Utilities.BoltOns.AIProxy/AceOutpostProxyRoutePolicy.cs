using System;
using System.Collections.Generic;
using System.Globalization;
using System.IO;
using System.Linq;
using System.Net;
using System.Text.Json;
using System.Text.Json.Serialization;

namespace ATAP.Utilities.BoltOns.AIProxy;

internal enum ProxyRequestMethod
{
    Get,
    Post,
    Put,
    Connect,
}

internal enum ProxyRequestTransport
{
    Http,
    WebSocket,
}

internal readonly record struct ProxyRouteMatch(string Provider, string PathFamily, string TrafficClass);

/// <summary>Matches requests from identities already authenticated by the proxy adapter.</summary>
internal sealed class AceOutpostProxyRoutePolicy
{
    internal const string ResourceName = "ATAP.Utilities.BoltOns.AIProxy.HistoricalProxyPolicy.json";

    private readonly PolicyDocument document;

    private AceOutpostProxyRoutePolicy(PolicyDocument document)
    {
        this.document = document;
    }

    internal static AceOutpostProxyRoutePolicy LoadEmbedded()
    {
        using var resource = typeof(AceOutpostProxyRoutePolicy).Assembly.GetManifestResourceStream(ResourceName)
            ?? throw new InvalidDataException("The historical AI Proxy policy is missing.");
        return Read(resource);
    }

    internal static AceOutpostProxyRoutePolicy Read(Stream resource)
    {
        var options = new JsonSerializerOptions { UnmappedMemberHandling = JsonUnmappedMemberHandling.Disallow };
        options.Converters.Add(new JsonStringEnumConverter<ProxyRequestMethod>(allowIntegerValues: false));
        options.Converters.Add(new JsonStringEnumConverter<ProxyRequestTransport>(allowIntegerValues: false));
        var loaded = JsonSerializer.Deserialize<PolicyDocument>(resource, options)
            ?? throw new InvalidDataException("The historical AI Proxy policy is empty.");
        return new AceOutpostProxyRoutePolicy(loaded);
    }

    internal bool TryMatchProvider(
        string? authenticatedClient,
        string? absoluteTarget,
        ProxyRequestMethod method,
        ProxyRequestTransport transport,
        long bodyByteCount,
        string? validatedRedirectTarget,
        out ProxyRouteMatch match)
    {
        match = default;
        if (!IsAuthenticatedClient(authenticatedClient) || bodyByteCount < 0 ||
            !IsSupportedRequest(method, transport, bodyByteCount) ||
            !TryParseProviderTarget(absoluteTarget, out var target))
        {
            return false;
        }

        var startup = document.StartupException;
        if (target.Host == startup.Host && target.Port == startup.Port && target.Path == startup.Path &&
            method == startup.Method && transport == startup.Transport)
        {
            if (authenticatedClient != startup.Client || bodyByteCount != 0 ||
                validatedRedirectTarget is not null || absoluteTarget != $"https://{startup.Host}{startup.Path}")
            {
                return false;
            }

            return TryMatchStartupProvider(startup, out match);
        }

        ProviderRule? selected = null;
        string? selectedFamily = null;
        foreach (var provider in document.Providers)
        {
            if (!MatchesProvider(provider, target, method, transport))
            {
                continue;
            }

            var families = provider.PathFamilies.Where(family => PathMatches(family, target.Path)).Take(2).ToArray();
            if (families.Length != 1 || selected is not null)
            {
                return false;
            }

            selected = provider;
            selectedFamily = families[0];
        }

        if (selected is null || selectedFamily is null ||
            !selected.PathFamilyTrafficClasses.TryGetValue(selectedFamily, out var trafficClass))
        {
            return false;
        }

        if (validatedRedirectTarget is not null &&
            (!TryParseProviderTarget(validatedRedirectTarget, out var redirect) ||
             !MatchesProvider(selected, redirect, method, transport)))
        {
            return false;
        }

        match = new ProxyRouteMatch(selected.Name, selectedFamily, trafficClass);
        return true;
    }

    internal bool IsTunnelAllowed(string? authenticatedClient, string? authority)
    {
        return IsAuthenticatedClient(authenticatedClient) &&
               TryParseConnectAuthority(authority, out var host, out var port) &&
               !document.Providers.Any(rule => rule.Host == host) &&
               document.TunnelHosts.Count(rule =>
                   rule.Host == host && rule.Ports.Contains(port) &&
                   rule.Clients.Contains(authenticatedClient, StringComparer.Ordinal)) == 1;
    }

    // This admits only local TLS inspection. Every resulting request still needs a provider match.
    internal bool MayInspectConnectAuthority(string? authority)
    {
        return TryParseConnectAuthority(authority, out var host, out var port) &&
               !document.TunnelHosts.Any(rule => rule.Host == host) &&
               document.Providers.Any(rule => rule.Host == host && rule.Ports.Contains(port) &&
                                              rule.Schemes.Contains("https", StringComparer.Ordinal));
    }

    // Apply this to the resolved address before a connection, including an opaque tunnel.
    internal static bool IsPublicDestination(IPAddress address)
    {
        if (IPAddress.IsLoopback(address) || address.Equals(IPAddress.Any) || address.Equals(IPAddress.IPv6Any) ||
            address.Equals(IPAddress.None) || address.Equals(IPAddress.IPv6None) ||
            address.IsIPv6LinkLocal || address.IsIPv6Multicast || address.IsIPv6SiteLocal)
        {
            return false;
        }

        var bytes = address.IsIPv4MappedToIPv6 ? address.MapToIPv4().GetAddressBytes() : address.GetAddressBytes();
        if (bytes.Length == 4)
        {
            return bytes[0] is > 0 and < 224 and not (10 or 127) &&
                   !(bytes[0] == 100 && bytes[1] is >= 64 and <= 127) &&
                   !(bytes[0] == 169 && bytes[1] == 254) &&
                   !(bytes[0] == 172 && bytes[1] is >= 16 and <= 31) &&
                   !(bytes[0] == 192 && (bytes[1] == 0 || bytes[1] == 168)) &&
                   !(bytes[0] == 198 && (bytes[1] is 18 or 19 || bytes[1] == 51 && bytes[2] == 100)) &&
                   !(bytes[0] == 203 && bytes[1] == 0 && bytes[2] == 113);
        }

        return (bytes[0] & 0xfe) != 0xfc &&
               !(bytes[0] == 0x20 && bytes[1] == 0x01 && bytes[2] == 0x0d && bytes[3] == 0xb8);
    }

    private bool TryMatchStartupProvider(StartupRule startup, out ProxyRouteMatch match)
    {
        match = default;
        var providers = document.Providers.Where(rule =>
            rule.Host == startup.Host && rule.Ports.Contains(startup.Port) &&
            rule.Schemes.Contains(startup.Scheme, StringComparer.Ordinal) &&
            rule.Modes.Contains(startup.Mode, StringComparer.Ordinal) &&
            rule.Transports.Contains(startup.Transport)).Take(2).ToArray();

        if (providers.Length != 1)
        {
            return false;
        }

        match = new ProxyRouteMatch(providers[0].Name, startup.Path, "Authentication");
        return true;
    }

    private bool IsAuthenticatedClient(string? client) =>
        client is not null && document.AuthenticatedClients.Contains(client, StringComparer.Ordinal);

    private static bool IsSupportedRequest(ProxyRequestMethod method, ProxyRequestTransport transport, long bodyBytes) =>
        transport switch
        {
            ProxyRequestTransport.Http => method is ProxyRequestMethod.Get or ProxyRequestMethod.Post or ProxyRequestMethod.Put,
            ProxyRequestTransport.WebSocket => bodyBytes == 0 && (method is ProxyRequestMethod.Get or ProxyRequestMethod.Connect),
            _ => false,
        };

    private static bool MatchesProvider(
        ProviderRule rule,
        ProviderTarget target,
        ProxyRequestMethod method,
        ProxyRequestTransport transport) =>
        rule.Host == target.Host &&
        rule.Ports.Contains(target.Port) &&
        rule.Schemes.Contains("https", StringComparer.Ordinal) &&
        rule.Modes.Contains("AbsoluteFormHttps", StringComparer.Ordinal) &&
        rule.Transports.Contains(transport) &&
        (rule.Methods.Contains(method) || rule.PathFamilyMethods.Any(
            entry => PathMatches(entry.Key, target.Path) && entry.Value.Contains(method))) &&
        rule.PathFamilies.Any(family => PathMatches(family, target.Path));

    private static bool PathMatches(string family, string path) =>
        path == family || path.StartsWith(family + "/", StringComparison.Ordinal);

    private static bool TryParseConnectAuthority(string? authority, out string host, out int port)
    {
        host = string.Empty;
        port = 0;
        if (string.IsNullOrEmpty(authority))
        {
            return false;
        }

        var separator = authority.LastIndexOf(':');
        return separator > 0 &&
               int.TryParse(authority.AsSpan(separator + 1), NumberStyles.None, CultureInfo.InvariantCulture, out port) &&
               port is >= 1 and <= 65535 &&
               TryCanonicalizeHost(authority[..separator], out host) &&
               authority == FormattableString.Invariant($"{host}:{port}");
    }

    private static bool TryParseProviderTarget(string? raw, out ProviderTarget target)
    {
        target = default;
        if (!Uri.TryCreate(raw, UriKind.Absolute, out var uri) ||
            !string.Equals(uri.Scheme, Uri.UriSchemeHttps, StringComparison.Ordinal) ||
            !string.IsNullOrEmpty(uri.UserInfo) || !string.IsNullOrEmpty(uri.Fragment) ||
            !TryCanonicalizeHost(uri.Host, out var host) || !TryCanonicalizePath(uri.AbsolutePath, out var path))
        {
            return false;
        }

        var port = uri.IsDefaultPort ? 443 : uri.Port;
        var authority = port == 443 ? host : FormattableString.Invariant($"{host}:{port}");
        var queryStart = raw!.IndexOf('?', StringComparison.Ordinal);
        var comparable = queryStart < 0 ? raw : raw[..queryStart];
        if (!string.Equals(comparable.TrimEnd('/'), $"https://{authority}{path}", StringComparison.Ordinal))
        {
            return false;
        }

        target = new ProviderTarget(host, port, path);
        return true;
    }

    private static bool TryCanonicalizeHost(string host, out string canonical)
    {
        canonical = string.Empty;
        if (string.IsNullOrWhiteSpace(host) || host != host.Trim() || host.EndsWith('.') ||
            host.IndexOfAny(['*', '/', ':']) >= 0)
        {
            return false;
        }

        try
        {
            canonical = new IdnMapping().GetAscii(host).ToLowerInvariant();
        }
        catch (ArgumentException)
        {
            return false;
        }

        return Uri.CheckHostName(canonical) == UriHostNameType.Dns &&
               canonical != "localhost" &&
               !canonical.EndsWith(".localhost", StringComparison.Ordinal) &&
               !canonical.EndsWith(".local", StringComparison.Ordinal);
    }

    private static bool TryCanonicalizePath(string path, out string canonical)
    {
        canonical = string.Empty;
        if (!path.StartsWith('/') || path == "/" || path.Contains("//", StringComparison.Ordinal) ||
            path.IndexOfAny(['\\', '?', '#']) >= 0 || path.Any(char.IsControl))
        {
            return false;
        }

        for (var index = 0; index < path.Length; index++)
        {
            if (path[index] != '%')
            {
                continue;
            }

            if (index + 2 >= path.Length || !Uri.IsHexDigit(path[index + 1]) || !Uri.IsHexDigit(path[index + 2]))
            {
                return false;
            }

            var encoded = path.AsSpan(index + 1, 2);
            if (encoded.Equals("2F", StringComparison.OrdinalIgnoreCase) ||
                encoded.Equals("5C", StringComparison.OrdinalIgnoreCase))
            {
                return false;
            }

            index += 2;
        }

        foreach (var segment in path.Split('/', StringSplitOptions.RemoveEmptyEntries))
        {
            var decoded = Uri.UnescapeDataString(segment);
            if (decoded is "." or ".." || decoded.IndexOfAny(['/', '\\']) >= 0)
            {
                return false;
            }
        }

        canonical = path.TrimEnd('/');
        return true;
    }

    private readonly record struct ProviderTarget(string Host, int Port, string Path);

    private sealed class PolicyDocument
    {
        public required string[] AuthenticatedClients { get; init; }
        public required ProviderRule[] Providers { get; init; }
        public required TunnelRule[] TunnelHosts { get; init; }
        public required StartupRule StartupException { get; init; }
    }

    private sealed class ProviderRule
    {
        public required string Name { get; init; }
        public required string Host { get; init; }
        public required string[] Schemes { get; init; }
        public required int[] Ports { get; init; }
        public required string[] PathFamilies { get; init; }
        public required ProxyRequestMethod[] Methods { get; init; }
        public Dictionary<string, ProxyRequestMethod[]> PathFamilyMethods { get; init; } = new(StringComparer.Ordinal);
        public required string[] Modes { get; init; }
        public required Dictionary<string, string> PathFamilyTrafficClasses { get; init; }
        public required ProxyRequestTransport[] Transports { get; init; }
    }

    private sealed class TunnelRule
    {
        public required string Name { get; init; }
        public required string Host { get; init; }
        public required int[] Ports { get; init; }
        public required string[] Clients { get; init; }
    }

    private sealed class StartupRule
    {
        public required string Client { get; init; }
        public required ProxyRequestMethod Method { get; init; }
        public required string Scheme { get; init; }
        public required string Host { get; init; }
        public required int Port { get; init; }
        public required string Path { get; init; }
        public required ProxyRequestTransport Transport { get; init; }
        public required string Mode { get; init; }
    }
}
