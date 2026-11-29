using Microsoft.Extensions.DependencyInjection;

namespace ATAP.Utilities.BoltOnFoundation;

/// <summary>
/// Identifies an admitted BoltOn and registers services in its dedicated container. The host adds
/// <see cref="IBoltOnContext"/>, the BoltOn's configuration section, logging, its private file factory and one
/// <see cref="IBoltOnImport{T}"/> per manifest import to that container; the BoltOn must not register them itself.
/// A descriptor whose BoltOn exports services also implements <see cref="IBoltOnExporter"/>.
/// </summary>
public interface IBoltOnDescriptor
{
  /// <summary>Gets the publisher-qualified product code.</summary>
  string ProductCode { get; }

  /// <summary>Gets the installed BoltOn version as SemVer 2 text.</summary>
  string Version { get; }

  /// <summary>
  /// Gets the integer host contract level this BoltOn was built for. Hosts that read the release manifest's
  /// <c>boltOn.hostContract.range</c> (Ace Outpost Core with the BoltOn service-sharing mechanism) decide compatibility from that range and ignore this value.
  /// </summary>
  int RequiredHostContractVersion { get; }

  /// <summary>Registers services in the collection that belongs to this BoltOn.</summary>
  void ConfigureServices(IServiceCollection services);
}
