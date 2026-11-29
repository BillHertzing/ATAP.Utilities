using System;

namespace ATAP.Utilities.BoltOns.AIProxy;

/// <summary>
/// The capture gate (Bill, 2026-11-29). Capture is off unless the operator sets <c>CaptureEnabled = true</c> and
/// <c>CaptureConsentVersion</c> equal to <see cref="CurrentConsentVersion"/> in the BoltOn's own configuration section.
/// The consent version names the capture terms this code applies: the sanitized last-turn prompt and the exchange,
/// attempt, usage and metric rows are uploaded; raw request and response bodies never leave the device; V6 keeps
/// prompts 90 days and the other rows 400 days. When the terms change, the constant moves to the next version and
/// capture stops until the operator knowingly updates the setting. Every captured row stores the version.
/// Capture also needs the device installation ID from IBoltOnContext (Core 0.1.27, Interfaces 0.1.1).
/// </summary>
internal sealed record AiProxyCaptureSettings(bool Enabled, string? ConsentVersion, Guid DeviceInstallationId)
{
    internal const string CurrentConsentVersion = "AIProxyCapture.v1";
    internal const string EnabledKey = "CaptureEnabled";
    internal const string ConsentVersionKey = "CaptureConsentVersion";

    internal static AiProxyCaptureSettings Disabled { get; } = new(false, null, Guid.Empty);

    /// <summary>Null when capture runs; otherwise a short reason code, safe to log.</summary>
    internal string? InactiveReason => !Enabled
        ? "CaptureDisabled"
        : !string.Equals(ConsentVersion, CurrentConsentVersion, StringComparison.Ordinal)
            ? "ConsentVersionMismatch"
            : DeviceInstallationId == Guid.Empty
                ? "DeviceInstallationUnavailable"
                : null;

    internal bool IsActive => InactiveReason is null;
}
