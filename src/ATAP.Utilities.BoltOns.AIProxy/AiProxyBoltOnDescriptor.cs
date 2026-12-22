using System;
using System.Globalization;
using System.Collections.Generic;
using System.Linq;
using System.Security.Cryptography;
using System.Text;
using System.Reflection;
using System.Threading;
using ATAP.Utilities.BoltOnFoundation;
using Microsoft.Extensions.Logging;
using Microsoft.Extensions.DependencyInjection;

namespace ATAP.Utilities.BoltOns.AIProxy;

/// <summary>Identifies the optional Ace Outpost AI Proxy and registers its private services.</summary>
public sealed class AiProxyBoltOnDescriptor : IBoltOnDescriptor
{
    private const string ReleaseVersionMetadataKey = "AceOutpost.BoltOnReleaseVersion";

    /// <inheritdoc />
    public string ProductCode => "atap-foundation.ai-proxy";

    /// <inheritdoc />
    public IReadOnlyList<BoltOnConsentDeclaration> Consents { get; } =
        Array.AsReadOnly(new[] { AiProxyCaptureSettings.Declaration });

    /// <inheritdoc />
    public string Version { get; } = typeof(AiProxyBoltOnDescriptor).Assembly
        .GetCustomAttributes<AssemblyMetadataAttribute>()
        .Single(attribute => attribute.Key == ReleaseVersionMetadataKey).Value
        ?? throw new InvalidOperationException("The AI Proxy release version metadata is missing.");

    /// <inheritdoc />
    public void ConfigureServices(IServiceCollection services) =>
        ConfigureServices(services, TimeProvider.System, null);

    internal void ConfigureServicesForSyntheticActivation(
        IServiceCollection services,
        TimeProvider clock,
        Action<AceOutpostProxyProductionBinding, CancellationToken> inertAfterHeldRead)
    {
        ArgumentNullException.ThrowIfNull(clock);
        ArgumentNullException.ThrowIfNull(inertAfterHeldRead);
        ConfigureServices(services, clock, inertAfterHeldRead);
    }

    private void ConfigureServices(
        IServiceCollection services,
        TimeProvider clock,
        Action<AceOutpostProxyProductionBinding, CancellationToken>? inertAfterHeldRead)
    {
        ArgumentNullException.ThrowIfNull(services);

        services.AddSingleton(provider => RequireHostedTier(provider.GetService<IBoltOnContext>()));
        services.AddSingleton(provider =>
        {
            var tier = provider.GetRequiredService<AiProxyHostedTier>();
            return AceOutpostProxyOptions.ForHostedTier(tier.StoreKey, tier.Port);
        });
        services.AddSingleton(static _ => AceOutpostProxyRoutePolicy.LoadEmbedded());
        services.AddSingleton<IAceOutpostProxyTrustAdmission>(provider =>
            AceOutpostProxyProductionTrust.ForHostedTier(Version, provider.GetRequiredService<AiProxyHostedTier>().ServiceSid,
                provider.GetService<Action<CancellationToken, Action<ReadOnlyMemory<byte>, string>>>(), clock, inertAfterHeldRead));
        services.AddSingleton<IBoltOnLifecycle>(provider =>
        {
            if (provider.GetRequiredService<IAceOutpostProxyTrustAdmission>() is not AceOutpostProxyProductionTrust heldTrust)
                throw new InvalidOperationException("AI Proxy requires the Core-issued trust route.");

            return new AiProxyAdmissionLifecycle(heldTrust,
                provider.GetRequiredService<IBoltOnHostFileConnectionFactory>(),
                provider.GetRequiredService<AceOutpostProxyOptions>(),
                provider.GetRequiredService<AceOutpostProxyRoutePolicy>(),
                provider.GetRequiredService<ILogger<AiProxyAdmissionLifecycle>>(),
                Version, provider.GetRequiredService<AiProxyHostedTier>(),
                CaptureSettings(provider.GetRequiredService<IBoltOnContext>()),
                provider.GetService<IBoltOnUploadOutbox>(), clock);
        });
    }

    internal AiProxyHostedTier RequireHostedTier(IBoltOnContext? context)
    {
        if (context is null || context.ProductCode != ProductCode ||
            context.Version != Version || context.CatalogProductId == Guid.Empty)
        {
            throw new InvalidOperationException("AI Proxy requires an admitted Core activation context.");
        }

        var tier = context.Tier switch
        {
            // 0.1.9 (option B): the tier name is the level; only the service names still carry the developer.
            "Experimental" => ("experimental", "AceOutpostServiceExpWhertzing"),
            "Development" => ("development", "AceOutpostServiceDevWhertzing"),
            "Integration" => ("integration", "AceOutpostServiceIntegration"),
            "QA" => ("qa", "AceOutpostServiceQA"),
            "Production" => ("production", "AceOutpostService"),
            _ => throw new InvalidOperationException("AI Proxy is unavailable for this tier.")
        };

        string? value = context.BoltOnSettings["Port"];
        if (context.TierServiceName != tier.Item2 || context.TierAccountName != tier.Item2 ||
            !int.TryParse(value, NumberStyles.None, CultureInfo.InvariantCulture, out int port) ||
            value != port.ToString(CultureInfo.InvariantCulture) ||
            port != AceOutpostProxyOptions.HostedPortFor(tier.Item1))
        {
            throw new InvalidOperationException("The AI Proxy tier account or Core-approved port does not match.");
        }

        // Windows virtual account SID algorithm. The protected Core reader supplies the observed SID independently.
        byte[] digest = SHA1.HashData(Encoding.Unicode.GetBytes(tier.Item2.ToUpperInvariant()));
        var components = Enumerable.Range(0, 5).Select(index =>
            System.Buffers.Binary.BinaryPrimitives.ReadUInt32LittleEndian(digest.AsSpan(index * 4))
                .ToString(CultureInfo.InvariantCulture));
        return new AiProxyHostedTier(tier.Item1, port, "S-1-5-80-" + string.Join('-', components));
    }

    /// <summary>Enables capture only with BoltOn opt-in and Core acceptance of the declared terms.</summary>
    internal static AiProxyCaptureSettings CaptureSettings(IBoltOnContext? context)
    {
        if (context is null)
        {
            return AiProxyCaptureSettings.Disabled;
        }

        var enabled = bool.TryParse(context.Configuration[AiProxyCaptureSettings.EnabledKey], out var value) && value;
        var accepted = enabled && context.DeviceInstallationId != Guid.Empty &&
            context.Consents.IsAccepted(AiProxyCaptureSettings.ConsentId);
        return new AiProxyCaptureSettings(enabled, AiProxyCaptureSettings.CurrentConsentVersion,
            context.DeviceInstallationId, accepted);
    }
}

internal sealed record AiProxyHostedTier(string StoreKey, int Port, string ServiceSid);
