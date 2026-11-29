using System;
using System.Collections.Generic;
using System.Linq;

namespace ATAP.Utilities.BoltOnFoundation.Composition;

/// <summary>One BoltOn of the signed selection, with its verified manifest section.</summary>
/// <param name="ProductCode">The product code recorded in the selection.</param>
/// <param name="ReleaseVersion">The release version recorded in the selection.</param>
/// <param name="Manifest">The verified <c>boltOn</c> section of its release manifest.</param>
/// <param name="PayloadAssemblyNames">The assembly names (file names without <c>.dll</c>) of its <c>app/</c> payload.</param>
public sealed record BoltOnPlanCandidate(
  string ProductCode, BoltOnVersion ReleaseVersion, BoltOnManifestSection Manifest, IReadOnlyCollection<string> PayloadAssemblyNames);

/// <summary>Why a selection was refused.</summary>
public enum BoltOnPlanRefusalKind
{
  /// <summary>The selection lists a product more than once.</summary>
  DuplicateProduct = 1,

  /// <summary>The manifest describes a different product than the selection entry.</summary>
  ProductMismatch = 2,

  /// <summary>The host's interfaces version is outside the BoltOn's host contract range.</summary>
  HostContract = 3,

  /// <summary>A required product is not in the selection.</summary>
  MissingDependency = 4,

  /// <summary>A required product is selected at a version outside the required range.</summary>
  DependencyVersion = 5,

  /// <summary>An import names a product the BoltOn does not require.</summary>
  ImportNotRequired = 6,

  /// <summary>A required import has no matching export.</summary>
  ImportUnresolved = 7,

  /// <summary>An import's contract version is outside the owner's <c>compatibleFrom</c> to version span.</summary>
  ContractVersion = 8,

  /// <summary>Two selected BoltOns own the same shared assembly.</summary>
  SharedAssemblyConflict = 9,

  /// <summary>A shared assembly shadows a host-shared or platform assembly.</summary>
  SharedAssemblyReserved = 10,

  /// <summary>A BoltOn ships a copy of a contract assembly another BoltOn owns.</summary>
  SharedAssemblyCopy = 11,

  /// <summary>The selected set contains a dependency cycle.</summary>
  DependencyCycle = 12,
}

/// <summary>One reason a selection was refused.</summary>
public sealed record BoltOnPlanRefusal(BoltOnPlanRefusalKind Kind, string ProductCode, string? Related, string Message)
{
  /// <inheritdoc />
  public override string ToString() => $"{Kind}: {Message}";
}

/// <summary>An import resolved against the selected set.</summary>
/// <param name="Declaration">The import as the importer declared it.</param>
/// <param name="Exporter">The exporting candidate, or null when an optional import has no exporter.</param>
public sealed record BoltOnPlannedImport(BoltOnImportDeclaration Declaration, BoltOnPlanCandidate? Exporter);

/// <summary>
/// The plan of a selected set: either start levels (every node in a level depends only on lower levels) or a
/// refusal with every reason found. There is no partial plan.
/// </summary>
public sealed class BoltOnPlan
{
  internal BoltOnPlan(
    IReadOnlyList<IReadOnlyList<BoltOnPlanCandidate>> levels,
    IReadOnlyList<BoltOnPlanRefusal> refusals,
    IReadOnlyDictionary<string, IReadOnlyList<BoltOnPlannedImport>> imports,
    IReadOnlyDictionary<string, BoltOnPlanCandidate> sharedOwners)
  {
    Levels = levels;
    Refusals = refusals;
    Imports = imports;
    SharedAssemblyOwners = sharedOwners;
  }

  /// <summary>Gets the start levels, in start order. Empty when the plan is refused.</summary>
  public IReadOnlyList<IReadOnlyList<BoltOnPlanCandidate>> Levels { get; }

  /// <summary>Gets every reason the selection was refused. Empty when the plan is valid.</summary>
  public IReadOnlyList<BoltOnPlanRefusal> Refusals { get; }

  /// <summary>Gets the resolved imports of each selected product, by product code.</summary>
  public IReadOnlyDictionary<string, IReadOnlyList<BoltOnPlannedImport>> Imports { get; }

  /// <summary>Gets the owner of each shared contract assembly in the selected set, by assembly name (case-insensitive).</summary>
  public IReadOnlyDictionary<string, BoltOnPlanCandidate> SharedAssemblyOwners { get; }

  /// <summary>Gets a value indicating whether the selection was refused.</summary>
  public bool IsRefused => Refusals.Count > 0;
}

/// <summary>
/// Plans a selected set of BoltOns. It looks only at the candidates it is given: a product that is not in the
/// selection is never searched for. The Installer, the updater and the host run the same planner, so a selection the
/// host would refuse is refused before it is written.
/// </summary>
public static class BoltOnCompositionPlanner
{
  /// <summary>Plans <paramref name="selected"/>.</summary>
  /// <param name="selected">The BoltOns of the signed selection, and only those.</param>
  /// <param name="hostInterfacesVersion">The version of <c>ATAP.Utilities.BoltOnFoundation.Interfaces</c> the host loads.</param>
  /// <param name="reservedAssemblyNames">Assembly names the host shares from its own context, plus platform names.</param>
  public static BoltOnPlan Plan(
    IReadOnlyList<BoltOnPlanCandidate> selected,
    BoltOnVersion hostInterfacesVersion,
    IReadOnlySet<string> reservedAssemblyNames)
  {
    ArgumentNullException.ThrowIfNull(selected);
    ArgumentNullException.ThrowIfNull(hostInterfacesVersion);
    ArgumentNullException.ThrowIfNull(reservedAssemblyNames);

    var refusals = new List<BoltOnPlanRefusal>();
    var byCode = new Dictionary<string, BoltOnPlanCandidate>(StringComparer.Ordinal);
    foreach (var candidate in selected)
    {
      if (!byCode.TryAdd(candidate.ProductCode, candidate))
      {
        refusals.Add(new(BoltOnPlanRefusalKind.DuplicateProduct, candidate.ProductCode, null,
          $"{candidate.ProductCode} is selected more than once."));
      }
    }

    foreach (var candidate in byCode.Values)
    {
      if (candidate.Manifest.ProductCode != candidate.ProductCode)
      {
        refusals.Add(new(BoltOnPlanRefusalKind.ProductMismatch, candidate.ProductCode, candidate.Manifest.ProductCode,
          $"The manifest of {candidate.ProductCode} describes {candidate.Manifest.ProductCode}."));
      }

      if (!candidate.Manifest.HostContractRange.Contains(hostInterfacesVersion))
      {
        refusals.Add(new(BoltOnPlanRefusalKind.HostContract, candidate.ProductCode, null,
          $"{candidate.ProductCode} needs host interfaces {candidate.Manifest.HostContractRange}; the host has {hostInterfacesVersion}."));
      }
    }

    // Shared contract ownership, within the selected set only.
    var owners = new Dictionary<string, BoltOnPlanCandidate>(StringComparer.OrdinalIgnoreCase);
    var shared = new Dictionary<string, BoltOnSharedAssembly>(StringComparer.OrdinalIgnoreCase);
    foreach (var candidate in byCode.Values.OrderBy(static c => c.ProductCode, StringComparer.Ordinal))
    {
      foreach (var assembly in candidate.Manifest.SharedAssemblies)
      {
        if (reservedAssemblyNames.Contains(assembly.Name))
        {
          refusals.Add(new(BoltOnPlanRefusalKind.SharedAssemblyReserved, candidate.ProductCode, assembly.Name,
            $"{candidate.ProductCode} shares {assembly.Name}, which the host already shares."));
        }
        else if (owners.TryGetValue(assembly.Name, out var other))
        {
          refusals.Add(new(BoltOnPlanRefusalKind.SharedAssemblyConflict, candidate.ProductCode, other.ProductCode,
            $"{assembly.Name} is owned by both {other.ProductCode} and {candidate.ProductCode}."));
        }
        else
        {
          owners.Add(assembly.Name, candidate);
          shared.Add(assembly.Name, assembly);
        }
      }
    }

    foreach (var candidate in byCode.Values)
    {
      foreach (var name in candidate.PayloadAssemblyNames)
      {
        if (owners.TryGetValue(name, out var owner) && owner != candidate)
        {
          refusals.Add(new(BoltOnPlanRefusalKind.SharedAssemblyCopy, candidate.ProductCode, owner.ProductCode,
            $"{candidate.ProductCode} ships its own copy of {name}, which {owner.ProductCode} owns."));
        }
      }
    }

    // Dependency edges and imports, within the selected set only.
    var dependencies = byCode.Keys.ToDictionary(static code => code, static _ => new HashSet<string>(StringComparer.Ordinal),
      StringComparer.Ordinal);
    var imports = new Dictionary<string, IReadOnlyList<BoltOnPlannedImport>>(StringComparer.Ordinal);
    foreach (var candidate in byCode.Values)
    {
      foreach (var requirement in candidate.Manifest.Requires)
      {
        if (!byCode.TryGetValue(requirement.ProductCode, out var dependency))
        {
          refusals.Add(new(BoltOnPlanRefusalKind.MissingDependency, candidate.ProductCode, requirement.ProductCode,
            $"{candidate.ProductCode} requires {requirement.ProductCode}, which is not selected."));
          continue;
        }

        if (!requirement.Range.Contains(dependency.ReleaseVersion))
        {
          refusals.Add(new(BoltOnPlanRefusalKind.DependencyVersion, candidate.ProductCode, requirement.ProductCode,
            $"{candidate.ProductCode} requires {requirement.ProductCode} {requirement.Range}; {dependency.ReleaseVersion} is selected."));
        }

        dependencies[candidate.ProductCode].Add(requirement.ProductCode);
      }

      var planned = new List<BoltOnPlannedImport>();
      foreach (var import in candidate.Manifest.Imports)
      {
        if (!candidate.Manifest.Requires.Any(requirement => requirement.ProductCode == import.ProductCode))
        {
          refusals.Add(new(BoltOnPlanRefusalKind.ImportNotRequired, candidate.ProductCode, import.ProductCode,
            $"{candidate.ProductCode} imports {import.Type} from {import.ProductCode} without requiring it."));
          continue;
        }

        byCode.TryGetValue(import.ProductCode, out var exporter);
        var matched = exporter?.Manifest.Exports.Any(export => export.ContractAssembly == import.ContractAssembly &&
          export.Type == import.Type && export.Name == import.Name) == true;
        if (!matched)
        {
          if (import.Required && exporter is not null)
          {
            refusals.Add(new(BoltOnPlanRefusalKind.ImportUnresolved, candidate.ProductCode, import.ProductCode,
              $"{import.ProductCode} does not export {import.Type}/{import.Name}, which {candidate.ProductCode} requires."));
          }

          planned.Add(new(import, null));
          continue;
        }

        if (!shared.TryGetValue(import.ContractAssembly, out var contract) || owners[import.ContractAssembly] != exporter)
        {
          refusals.Add(new(BoltOnPlanRefusalKind.ImportUnresolved, candidate.ProductCode, import.ProductCode,
            $"{import.ContractAssembly} is not a shared contract owned by {import.ProductCode}."));
          planned.Add(new(import, null));
          continue;
        }

        if (!contract.Version.SameLine(import.ContractVersion) ||
            import.ContractVersion < contract.CompatibleFrom || import.ContractVersion > contract.Version)
        {
          refusals.Add(new(BoltOnPlanRefusalKind.ContractVersion, candidate.ProductCode, import.ProductCode,
            $"{candidate.ProductCode} was built against {import.ContractAssembly} {import.ContractVersion}; " +
            $"{import.ProductCode} ships {contract.Version}, compatible from {contract.CompatibleFrom}."));
        }

        planned.Add(new(import, exporter));
      }

      imports.Add(candidate.ProductCode, planned);
    }

    // Kahn's algorithm over the selected set.
    var levels = new List<IReadOnlyList<BoltOnPlanCandidate>>();
    var placed = new HashSet<string>(StringComparer.Ordinal);
    while (placed.Count < byCode.Count)
    {
      var level = byCode.Values
        .Where(candidate => !placed.Contains(candidate.ProductCode) &&
          dependencies[candidate.ProductCode].All(placed.Contains))
        .OrderBy(static candidate => candidate.ProductCode, StringComparer.Ordinal)
        .ToArray();
      if (level.Length == 0)
      {
        var members = byCode.Keys.Where(code => !placed.Contains(code)).OrderBy(static code => code, StringComparer.Ordinal).ToArray();
        refusals.Add(new(BoltOnPlanRefusalKind.DependencyCycle, members[0], string.Join(", ", members),
          $"The selected BoltOns {string.Join(", ", members)} form a dependency cycle."));
        break;
      }

      levels.Add(level);
      placed.UnionWith(level.Select(static candidate => candidate.ProductCode));
    }

    return refusals.Count > 0
      ? new BoltOnPlan([], refusals, imports, owners)
      : new BoltOnPlan(levels, [], imports, owners);
  }
}