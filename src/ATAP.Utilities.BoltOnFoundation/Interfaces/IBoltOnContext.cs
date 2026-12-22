using System;
using Microsoft.Extensions.Configuration;

namespace ATAP.Utilities.BoltOnFoundation;

/// <summary>
/// Host facts about one selected BoltOn. The host registers it in that BoltOn's container before the
/// container is built, so the BoltOn's services can take it as a dependency.
/// </summary>
public interface IBoltOnContext
{
  /// <summary>Gets the publisher-qualified product code, from the verified release manifest.</summary>
  string ProductCode { get; }

  /// <summary>Gets the selected release version as SemVer 2 text.</summary>
  string Version { get; }

  /// <summary>Gets the catalog identity of the product, from the verified release manifest.</summary>
  Guid CatalogProductId { get; }

  /// <summary>Gets the tier the host runs in, for example <c>Experimental</c> or <c>Production</c>.</summary>
  string Tier { get; }

  /// <summary>Gets the installation identity of the host device.</summary>
  Guid DeviceInstallationId { get; }

  /// <summary>Gets this BoltOn's own configuration section only. Host keys and other BoltOns' sections are absent.</summary>
  IConfiguration Configuration { get; }

  /// <summary>
  /// Gets the Windows service name of the tier the host runs in, for example <c>AceOutpostServiceExpWhertzing</c>,
  /// from the Installer-written tier file. Added in Interfaces 0.1.2.
  /// </summary>
  string TierServiceName { get; }

  /// <summary>
  /// Gets the bare SAM name of the local account the tier's service runs as, for example <c>SvcAOExpWhertzing</c>,
  /// with no machine or domain prefix. It is a name only: the host never hands a BoltOn the account's password or its
  /// secret name. Added in Interfaces 0.1.2.
  /// </summary>
  string TierAccountName { get; }

  /// <summary>
  /// Gets this BoltOn's settings for the running tier, as <c>Name</c>/<c>Value</c> pairs from this BoltOn's own
  /// <c>TierSetting(TierKey, Name, Value)</c> table, for example <c>Port</c> for the AI Proxy. The rows are seed data
  /// in the BoltOn's own migrations. <c>TierKey</c> holds a tier level (<c>Experimental</c>, <c>Development</c>,
  /// <c>Integration</c>, <c>QA</c> or <c>Production</c>), and the host selects the rows for the running tier's level
  /// only; there is no tier-name match. Other BoltOns' settings are absent. Never null. A BoltOn whose store has no
  /// <c>TierSetting</c> table gets an empty value and starts. A BoltOn whose table has no row for the level is not
  /// started, and the host logs the reason. The BoltOn decides whether a missing name is an error. Added in
  /// Interfaces 0.1.2.
  /// </summary>
  IConfiguration BoltOnSettings { get; }

  /// <summary>
  /// Gets the host's secret reader for this BoltOn. It serves only the SecretNames this BoltOn declares in
  /// <see cref="IBoltOnDescriptor.SecretNames"/>; the host chooses the secret store from its own configuration. This is
  /// the only way a BoltOn reads a secret. Added in Interfaces 0.1.2.
  /// </summary>
  IBoltOnSecrets Secrets { get; }

  /// <summary>
  /// Gets the consents a person accepted for this BoltOn at the running tier level, answered from the host's own record.
  /// An answer can change while the BoltOn runs; see <see cref="IBoltOnConsents"/>. Only the declarations in
  /// <see cref="IBoltOnDescriptor.Consents"/> can be asked about. Added in Interfaces 0.1.2.
  /// </summary>
  IBoltOnConsents Consents { get; }
}