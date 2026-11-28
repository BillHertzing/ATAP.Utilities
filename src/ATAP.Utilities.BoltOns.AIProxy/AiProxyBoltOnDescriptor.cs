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
    public int RequiredHostContractVersion => 1;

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
            Version));
    }
}
