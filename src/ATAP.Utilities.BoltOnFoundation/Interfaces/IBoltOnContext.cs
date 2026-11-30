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
  /// from the Installer-written tier file. Added in Interfaces 0.1.2; a BoltOn that reads it declares host range
  /// <c>[0.1.2,0.2.0)</c>.
  /// </summary>
  string TierServiceName { get; }

  /// <summary>
  /// Gets the bare SAM name of the local account the tier's service runs as, for example <c>SvcAOExpWhertzing</c>,
  /// with no machine or domain prefix. It is a name only: the host never hands a BoltOn the account's password or its
  /// secret name. Added in Interfaces 0.1.2.
  /// </summary>
  string TierAccountName { get; }

  /// <summary>
  /// Gets this BoltOn's tier settings: only the tier row's <c>boltOnSettings."&lt;productCode&gt;"</c> object for this
  /// BoltOn's product, for example <c>Port</c> for the AI Proxy. Other BoltOns' settings are absent. Empty, never
  /// null, when the tier row has no entry for this product; the BoltOn decides whether a missing value is an error.
  /// Added in Interfaces 0.1.2.
  /// </summary>
  IConfiguration BoltOnSettings { get; }
}