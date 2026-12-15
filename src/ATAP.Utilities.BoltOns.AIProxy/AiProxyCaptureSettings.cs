using System;
using System.IO;
using System.Security.Cryptography;
using ATAP.Utilities.BoltOnFoundation;

namespace ATAP.Utilities.BoltOns.AIProxy;

/// <summary>The BoltOn opt-in and Core's tier acceptance of the exact terms shipped by this activation.</summary>
internal sealed record AiProxyCaptureSettings(bool Enabled, string? ConsentVersion, Guid DeviceInstallationId, bool ConsentAccepted)
{
    internal const string CurrentConsentVersion = "AIProxyCapture.v2";
    internal const string ConsentId = "capture";
    internal const string EnabledKey = "CaptureEnabled";
    internal const string TermsPackagePath = "consents/capture.AIProxyCapture.v2.md";
    private const string TermsResourceName = "ATAP.Utilities.BoltOns.AIProxy.capture.v2.md";
    internal static AiProxyCaptureSettings Disabled { get; } = new(false, null, Guid.Empty, false);

    internal static BoltOnConsentDeclaration Declaration { get; } = CreateDeclaration();

    /// <summary>Null when capture runs; otherwise a short reason code that is safe to log.</summary>
    internal string? InactiveReason =>
        !Enabled ? "CaptureDisabled" :
        !string.Equals(ConsentVersion, CurrentConsentVersion, StringComparison.Ordinal) ? "ConsentVersionMismatch" :
        !ConsentAccepted ? "ConsentNotAccepted" :
        DeviceInstallationId == Guid.Empty ? "DeviceInstallationUnavailable" : null;

    internal bool IsActive => InactiveReason is null;

    private static BoltOnConsentDeclaration CreateDeclaration()
    {
        using var terms = typeof(AiProxyCaptureSettings).Assembly.GetManifestResourceStream(TermsResourceName)
            ?? throw new InvalidDataException("The AI Proxy capture terms are missing.");
        return new(ConsentId, CurrentConsentVersion, Convert.ToHexString(SHA256.HashData(terms)), TermsPackagePath);
    }
}
