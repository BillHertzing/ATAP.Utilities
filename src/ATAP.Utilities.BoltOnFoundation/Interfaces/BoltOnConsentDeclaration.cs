namespace ATAP.Utilities.BoltOnFoundation;

/// <summary>
/// One consent a BoltOn release needs before the named behaviour may run, declared in
/// <see cref="IBoltOnDescriptor.Consents"/>. The release manifest and the BoltOns sidecar carry the same list, so the
/// Installer can check it without loading code. Any change to <paramref name="Version"/> or to the terms text means the
/// terms changed, and a person must accept the new version before <see cref="IBoltOnConsents.IsAccepted"/> is true
/// again. Added in Interfaces 0.1.2.
/// </summary>
/// <param name="ConsentId">Stable within the product, for example <c>capture</c>; 1 to 64 characters of <c>[a-z0-9-]</c>.</param>
/// <param name="Version">The terms version, for example <c>v1</c>; 1 to 32 characters of <c>[A-Za-z0-9.-]</c>.</param>
/// <param name="TermsSha256">The upper-case hex SHA-256 of the terms text shipped in the package.</param>
/// <param name="TermsPackagePath">The package member that holds the terms text, for example <c>consents/capture.v1.md</c>.</param>
public sealed record BoltOnConsentDeclaration(string ConsentId, string Version, string TermsSha256, string TermsPackagePath);
