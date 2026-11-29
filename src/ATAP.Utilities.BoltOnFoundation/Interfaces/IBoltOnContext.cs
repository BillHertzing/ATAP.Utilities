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
}