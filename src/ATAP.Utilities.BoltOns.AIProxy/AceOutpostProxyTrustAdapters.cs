using System;
using System.IO;
using System.Linq;
using System.Security.Cryptography.X509Certificates;
using System.Text;
using System.Threading;
using System.Threading.Tasks;

namespace ATAP.Utilities.BoltOns.AIProxy;

internal interface IAceOutpostProxyClientAuthenticator
{
    ValueTask<string?> AuthenticateAsync(string userName, string password, CancellationToken cancellationToken);
}

/// <summary>Supplies already admitted, process-local trust to the listener.</summary>
internal sealed class AceOutpostProxyTrustAdapters(
    IAceOutpostProxyClientAuthenticator authenticator,
    X509Certificate2 interceptionCa)
{
    private static readonly UTF8Encoding StrictUtf8 = new(encoderShouldEmitUTF8Identifier: false, throwOnInvalidBytes: true);

    internal X509Certificate2 InterceptionCa { get; } = interceptionCa;

    internal void ValidateAtActivation()
    {
        var now = DateTime.UtcNow;
        if (now < InterceptionCa.NotBefore.ToUniversalTime() || now > InterceptionCa.NotAfter.ToUniversalTime() ||
            !InterceptionCa.HasPrivateKey ||
            InterceptionCa.Extensions.OfType<X509BasicConstraintsExtension>().SingleOrDefault() is not { CertificateAuthority: true } ||
            InterceptionCa.Extensions.OfType<X509KeyUsageExtension>().SingleOrDefault() is not { } usage ||
            (usage.KeyUsages & X509KeyUsageFlags.KeyCertSign) == 0)
        {
            throw new InvalidDataException("The admitted AI Proxy CA cannot issue interception certificates.");
        }
    }

    internal ValueTask<string?> AuthenticateAsync(string user, string password, CancellationToken cancellationToken) =>
        authenticator.AuthenticateAsync(user, password, cancellationToken);

    internal async ValueTask<string?> AuthenticateHeaderAsync(string header, CancellationToken cancellationToken)
    {
        const string prefix = "Basic ";
        if (!header.StartsWith(prefix, StringComparison.OrdinalIgnoreCase) || header.Length > 8192)
        {
            return null;
        }

        byte[] decoded;
        try
        {
            decoded = Convert.FromBase64String(header[prefix.Length..]);
        }
        catch (FormatException)
        {
            return null;
        }

        try
        {
            var pair = StrictUtf8.GetString(decoded);
            var boundary = pair.IndexOf(':', StringComparison.Ordinal);
            if (boundary <= 0 || boundary == pair.Length - 1 || pair.Any(char.IsControl))
            {
                return null;
            }

            return await AuthenticateAsync(pair[..boundary], pair[(boundary + 1)..], cancellationToken).ConfigureAwait(false);
        }
        catch (DecoderFallbackException)
        {
            return null;
        }
        finally
        {
            System.Security.Cryptography.CryptographicOperations.ZeroMemory(decoded);
        }
    }
}
