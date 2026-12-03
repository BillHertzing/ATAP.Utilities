using System;
using System.Linq;
using System.Reflection;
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
    public string Version { get; } = typeof(AiProxyBoltOnDescriptor).Assembly
        .GetCustomAttributes<AssemblyMetadataAttribute>()
        .Single(attribute => attribute.Key == ReleaseVersionMetadataKey).Value
        ?? throw new InvalidOperationException("The AI Proxy release version metadata is missing.");

    /// <inheritdoc />
    public void ConfigureServices(IServiceCollection services)
    {
        ArgumentNullException.ThrowIfNull(services);

        services.AddSingleton(static _ => new AceOutpostProxyOptions());
        services.AddSingleton(static _ => AceOutpostProxyRoutePolicy.LoadEmbedded());
        services.AddSingleton<IAceOutpostProxyTrustAdmission, AceOutpostProxyProductionTrust>();
        services.AddSingleton<IBoltOnLifecycle>(provider => new AiProxyAdmissionLifecycle(
            provider.GetRequiredService<IAceOutpostProxyTrustAdmission>(),
            provider.GetRequiredService<IBoltOnHostFileConnectionFactory>(),
            provider.GetRequiredService<AceOutpostProxyOptions>(),
            provider.GetRequiredService<AceOutpostProxyRoutePolicy>(),
            provider.GetRequiredService<ILogger<AiProxyAdmissionLifecycle>>(),
            Version,
            CaptureSettings(provider.GetService<IBoltOnContext>())));
    }

    /// <summary>
    /// The capture gate from the BoltOn's own configuration section and the host's device identity. The host
    /// supplies <see cref="IBoltOnContext"/>; without it capture stays off. Malformed values also leave it off.
    /// Moving the gate to BoltOnSettings (TierSetting rows) and IBoltOnConsents is later work (G9, consent note 3.5).
    /// </summary>
    internal static AiProxyCaptureSettings CaptureSettings(IBoltOnContext? context)
    {
        if (context is null)
        {
            return AiProxyCaptureSettings.Disabled;
        }

        var enabled = bool.TryParse(context.Configuration[AiProxyCaptureSettings.EnabledKey], out var value) && value;
        return new AiProxyCaptureSettings(enabled, context.Configuration[AiProxyCaptureSettings.ConsentVersionKey],
            context.DeviceInstallationId);
    }
}
