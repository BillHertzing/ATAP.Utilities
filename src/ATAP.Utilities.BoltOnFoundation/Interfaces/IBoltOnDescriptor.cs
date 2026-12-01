using System;
using System.Collections.Generic;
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
  /// Gets the SecretNames this BoltOn reads through <see cref="IBoltOnContext.Secrets"/>. The host refuses every other
  /// name, and does not start a BoltOn whose declared names it cannot serve. A BoltOn that does not override this
  /// declares none. Added in Interfaces 0.1.2.
  /// </summary>
  IReadOnlyCollection<string> SecretNames => Array.Empty<string>();

  /// <summary>Registers services in the collection that belongs to this BoltOn.</summary>
  void ConfigureServices(IServiceCollection services);
}
