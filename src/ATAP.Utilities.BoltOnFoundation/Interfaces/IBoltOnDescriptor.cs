using Microsoft.Extensions.DependencyInjection;

namespace ATAP.Utilities.BoltOnFoundation;

/// <summary>
/// Identifies an admitted BoltOn and registers services in its dedicated container.
/// </summary>
public interface IBoltOnDescriptor
{
  /// <summary>Gets the publisher-qualified product code.</summary>
  string ProductCode { get; }

  /// <summary>Gets the installed BoltOn version as SemVer 2 text.</summary>
  string Version { get; }

  /// <summary>Gets the host contract version required by this BoltOn.</summary>
  int RequiredHostContractVersion { get; }

  /// <summary>Registers services in the collection that belongs to this BoltOn.</summary>
  void ConfigureServices(IServiceCollection services);
}
