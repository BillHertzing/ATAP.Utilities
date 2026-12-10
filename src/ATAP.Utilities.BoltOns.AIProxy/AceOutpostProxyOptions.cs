using System;

namespace ATAP.Utilities.BoltOns.AIProxy;

internal sealed class AceOutpostProxyOptions
{
    internal const string DefaultListenAddress = "127.0.0.1";
    internal const int DefaultPort = 50055;

    internal AceOutpostProxyOptions(string listenAddress = DefaultListenAddress, int port = DefaultPort)
    {
        if (!string.Equals(listenAddress, DefaultListenAddress, StringComparison.Ordinal))
        {
            throw new ArgumentException("The AI Proxy listener must use 127.0.0.1.", nameof(listenAddress));
        }

        ArgumentOutOfRangeException.ThrowIfLessThan(port, 50000);
        ArgumentOutOfRangeException.ThrowIfGreaterThan(port, 50099);
        Port = port;
    }

    // The hosted route is limited to the exact ports owned by the four supported tiers (decision A21, 2026-12-09): all sit
    // inside the administered exclusion 50000-50059. Production keeps DefaultPort 50055. V0004 moves the stored rows to match.
    private AceOutpostProxyOptions(int hostedPort) => Port = hostedPort;

    internal static AceOutpostProxyOptions ForHostedTier(string tier, int port)
    {
        if (port != HostedPortFor(tier))
            throw new ArgumentOutOfRangeException(nameof(port), "The AI Proxy port must match its hosted tier.");

        return new AceOutpostProxyOptions(port);
    }

    internal static int HostedPortFor(string tier) => tier switch
    {
        "experimental" => 50056,
        "development" => 50057,
        "integration" => 50058,
        "qa" => 50059,
        _ => throw new InvalidOperationException("AI Proxy is unavailable for this tier."),
    };

    internal int Port { get; }
}
