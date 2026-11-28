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

    internal int Port { get; }
}
