namespace ATAP.Utilities.BoltOnFoundation;

/// <summary>
/// The consents a person has accepted for this BoltOn at the running tier level, answered from the host's own record. A
/// person can give or withdraw a consent while the BoltOn runs, so ask each time the answer matters and do not keep it.
/// A host that reads its record only when the BoltOn starts reports a change after the next start. A BoltOn never writes
/// this record. Added in Interfaces 0.1.2.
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
