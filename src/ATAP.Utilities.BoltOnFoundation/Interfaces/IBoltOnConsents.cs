namespace ATAP.Utilities.BoltOnFoundation;

/// <summary>
/// The consents a person has accepted for this BoltOn at the running tier level. The host reads them from its own
/// record when the BoltOn starts; a change takes effect at the next service start. A BoltOn never writes this record.
/// Added in Interfaces 0.1.2.
/// </summary>
public interface IBoltOnConsents
{
  /// <summary>
  /// Returns true only when the accepted version and terms hash equal this release's declaration of
  /// <paramref name="consentId"/>. A declared consent with no acceptance, or an acceptance of another version or another
  /// terms text, returns false.
  /// </summary>
  /// <param name="consentId">A <see cref="BoltOnConsentDeclaration.ConsentId"/> this release declares.</param>
  /// <exception cref="System.ArgumentException"><paramref name="consentId"/> is not declared in
  /// <see cref="IBoltOnDescriptor.Consents"/>; this catches a mistyped ID.</exception>
  bool IsAccepted(string consentId);
}
