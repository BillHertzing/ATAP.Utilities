using System;
using System.Diagnostics.CodeAnalysis;
using System.Threading;

namespace ATAP.Utilities.BoltOnFoundation;

/// <summary>
/// A service another selected BoltOn exports. The host registers one per manifest import in the importing
/// BoltOn's container. Acquire a lease for each unit of work; never keep <see cref="IBoltOnServiceLease{T}.Service"/>
/// in a field.
/// </summary>
public interface IBoltOnImport<T> where T : class
{
  /// <summary>Gets the product code of the exporting BoltOn.</summary>
  string ProductCode { get; }

  /// <summary>Gets the current state of the import.</summary>
  BoltOnImportState State { get; }

  /// <summary>Gets a token that is cancelled when the export is revoked.</summary>
  CancellationToken Unavailable { get; }

  /// <summary>Acquires a lease on the exported service, or returns false when it is not available.</summary>
  bool TryAcquire([NotNullWhen(true)] out IBoltOnServiceLease<T>? lease);
}

/// <summary>The state of an import.</summary>
public enum BoltOnImportState
{
  /// <summary>The exporter is running and leases can be acquired.</summary>
  Available = 1,

  /// <summary>The exporter has not started, or the optional import has no exporter.</summary>
  Unavailable = 2,

  /// <summary>The exporter is stopping or stopped; no new lease is granted.</summary>
  Revoked = 3,
}

/// <summary>A short-lived hold on an exported service. Dispose it when the unit of work ends.</summary>
public interface IBoltOnServiceLease<out T> : IDisposable where T : class
{
  /// <summary>Gets the exported service.</summary>
  T Service { get; }

  /// <summary>Gets a token that is cancelled when the export is revoked. Pass it to every call on <see cref="Service"/>.</summary>
  CancellationToken Revoked { get; }
}