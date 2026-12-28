using System;
using System.Threading;

namespace ATAP.Utilities.BoltOns.AIProxy;

/// <summary>Parses the exact tier binding during Core's synchronous protected read.</summary>
internal sealed class AceOutpostProxyHostedBindingReader(
    string releaseVersion,
    string expectedServiceSid,
    Action<CancellationToken, Action<ReadOnlyMemory<byte>, string>> borrow)
{
    internal string ReleaseVersion { get; } = releaseVersion;

    internal static bool IsCanonicalVersion(string version) =>
        Version.TryParse(version, out var parsed) && parsed.Build >= 0 && parsed.Revision == -1 &&
        string.Equals(parsed.ToString(3), version, StringComparison.Ordinal);

    internal AceOutpostProxyProductionBinding Read(CancellationToken deadline)
    {
        deadline.ThrowIfCancellationRequested();
        var callingThread = Environment.CurrentManagedThreadId;
        var accepting = 1;
        var attempts = 0;
        AceOutpostProxyProductionBinding? parsed = null;

        try
        {
            try
            {
                borrow(deadline, (bytes, sid) =>
                {
                    var attempt = Interlocked.Increment(ref attempts);
                    if (Volatile.Read(ref accepting) == 0 || attempt != 1 ||
                        Environment.CurrentManagedThreadId != callingThread ||
                        !string.Equals(sid, expectedServiceSid, StringComparison.Ordinal))
                    {
                        throw InvalidBinding();
                    }

                    deadline.ThrowIfCancellationRequested();
                    parsed = AceOutpostProxyProductionBinding.Parse(bytes, sid, ReleaseVersion);
                });
            }
            finally
            {
                Volatile.Write(ref accepting, 0);
            }

            deadline.ThrowIfCancellationRequested();
            return Volatile.Read(ref attempts) == 1 && parsed is not null ? parsed : throw InvalidBinding();
        }
        finally
        {
            // A rejected later callback cannot retain the parsed binding through its closure.
            parsed = null;
        }
    }

    private static InvalidOperationException InvalidBinding() =>
        new("The held AI Proxy tier binding is invalid.");
}
