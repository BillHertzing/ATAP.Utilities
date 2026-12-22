using System;
using System.IO;
using System.Security.Cryptography;
using ATAP.Utilities.BoltOnFoundation;

namespace ATAP.Utilities.BoltOns.AIProxy;

/// <summary>
/// The fixed facts of capture for one activation, and the terms this release ships. Whether a person has accepted the
/// terms can change at any time; only <see cref="AiProxyCaptureConsent"/> answers that.
/// </summary>
internal sealed record AiProxyCaptureSettings(Guid DeviceInstallationId)
{
    internal const string CurrentConsentVersion = "AIProxyCapture.v3";
    internal const string ConsentId = "capture";
    internal const string TermsPackagePath = "consents/capture.AIProxyCapture.v3.md";
    private const string TermsResourceName = "ATAP.Utilities.BoltOns.AIProxy.capture.v3.md";
    internal static AiProxyCaptureSettings Disabled { get; } = new(Guid.Empty);

    internal static BoltOnConsentDeclaration Declaration { get; } = CreateDeclaration();

    /// <summary>Every record names its installation, so nothing is captured without one.</summary>
    internal bool IsAvailable => DeviceInstallationId != Guid.Empty;

    /// <summary>
    /// Codex connector calls are forwarded but never observed: the terms say that they are not recorded.
    /// </summary>
    internal static bool Observes(string harness, ProxyRouteMatch route) => route.Provider != "openai-chatgpt-mcp";

    private static BoltOnConsentDeclaration CreateDeclaration()
    {
        using var terms = typeof(AiProxyCaptureSettings).Assembly.GetManifestResourceStream(TermsResourceName)
            ?? throw new InvalidDataException("The AI Proxy capture terms are missing.");
        return new(ConsentId, CurrentConsentVersion, Convert.ToHexString(SHA256.HashData(terms)), TermsPackagePath);
    }
}
