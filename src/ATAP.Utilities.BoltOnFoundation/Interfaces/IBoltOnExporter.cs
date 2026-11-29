namespace ATAP.Utilities.BoltOnFoundation;

/// <summary>
/// Implemented by a BoltOn descriptor whose BoltOn shares services with other selected BoltOns.
/// </summary>
public interface IBoltOnExporter
{
  /// <summary>
  /// Declares the services this BoltOn exports. The host calls it once, after the BoltOn has started,
  /// and resolves each export from the BoltOn's own container. Every export must also be listed in the
  /// release manifest.
  /// </summary>
  void ConfigureExports(IBoltOnExportBuilder exports);
}

/// <summary>Collects the exports of one BoltOn.</summary>
public interface IBoltOnExportBuilder
{
  /// <summary>
  /// Exports the registered service <typeparamref name="T"/> under <paramref name="name"/>. The type must be an
  /// interface declared in an assembly this BoltOn owns as a shared contract.
  /// </summary>
  IBoltOnExportBuilder Export<T>(string name = BoltOnServiceNames.Default) where T : class;
}

/// <summary>Well-known export names.</summary>
public static class BoltOnServiceNames
{
  /// <summary>The name of an export when a BoltOn exports one service of a type.</summary>
  public const string Default = "default";
}