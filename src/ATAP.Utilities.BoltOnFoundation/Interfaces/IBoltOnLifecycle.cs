using System.Threading;
using System.Threading.Tasks;

namespace ATAP.Utilities.BoltOnFoundation;

/// <summary>
/// Controls the runtime of a selected BoltOn.
/// </summary>
public interface IBoltOnLifecycle
{
  /// <summary>Starts the BoltOn and completes when it is ready.</summary>
  ValueTask StartAsync(CancellationToken cancellationToken);

  /// <summary>Stops admitting work and drains the BoltOn before disposal.</summary>
  ValueTask StopAsync(CancellationToken cancellationToken);
}
