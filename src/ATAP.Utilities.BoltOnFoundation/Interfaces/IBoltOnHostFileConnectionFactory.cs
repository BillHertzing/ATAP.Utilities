using System.Data.Common;
using System.Threading;
using System.Threading.Tasks;

namespace ATAP.Utilities.BoltOnFoundation;

/// <summary>
/// Opens the provisioned host file bound to the selected BoltOn.
/// </summary>
public interface IBoltOnHostFileConnectionFactory
{
  /// <summary>Opens a connection to the bound file. The caller disposes the connection.</summary>
  ValueTask<DbConnection> OpenAsync(CancellationToken cancellationToken);
}
