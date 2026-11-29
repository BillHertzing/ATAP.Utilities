using System;
using System.Collections.Generic;

namespace ATAP.Utilities.BoltOnFoundation.Composition;

/// <summary>
/// The <c>boltOn</c> object of a release manifest (release manifest schema 2, section schema 1). It is covered by the
/// manifest digest recorded in the signed BoltOn selection, so it needs no signature of its own.
/// </summary>
/// <param name="ProductCode">The publisher-qualified product code, for example <c>atap-consulting.coordinator-orchestrator</c>.</param>
/// <param name="CatalogProductId">The catalog identity of the product.</param>
/// <param name="EntryAssembly">The payload path of the entry assembly, for example <c>app/AceOutpost.BoltOn.Orchestrator.dll</c>.</param>
/// <param name="DescriptorType">The full name of the public <c>IBoltOnDescriptor</c> type in the entry assembly.</param>
/// <param name="HostContractRange">The versions of <c>ATAP.Utilities.BoltOnFoundation.Interfaces</c> the BoltOn runs on.</param>
/// <param name="PrivateData">The private files the Installer provisions under <c>data/boltons/&lt;productCode&gt;/</c>.</param>
/// <param name="Requires">The other products this BoltOn needs, each with a version range.</param>
/// <param name="SharedAssemblies">The contract assemblies this BoltOn owns and shares with its importers.</param>
/// <param name="Exports">The services this BoltOn exports.</param>
/// <param name="Imports">The services this BoltOn imports from the products it requires.</param>
public sealed record BoltOnManifestSection(
  string ProductCode,
  Guid CatalogProductId,
  string EntryAssembly,
  string DescriptorType,
  BoltOnVersionRange HostContractRange,
  IReadOnlyList<BoltOnPrivateData> PrivateData,
  IReadOnlyList<BoltOnRequirement> Requires,
  IReadOnlyList<BoltOnSharedAssembly> SharedAssemblies,
  IReadOnlyList<BoltOnExportDeclaration> Exports,
  IReadOnlyList<BoltOnImportDeclaration> Imports)
{
  /// <summary>The only supported value of the section's <c>schemaVersion</c>.</summary>
  public const int SchemaVersion = 1;

  /// <summary>The assembly the host contract range applies to.</summary>
  public const string HostContractAssembly = "ATAP.Utilities.BoltOnFoundation.Interfaces";

  /// <summary>Gets the directory, relative to the tier root, that holds this BoltOn's private data.</summary>
  public string PrivateDirectory => $"data/boltons/{ProductCode}";
}

/// <summary>
/// A private data file of a BoltOn, and how the Installer provisions its database schema.
/// </summary>
/// <param name="File">The file name under <c>data/boltons/&lt;productCode&gt;/</c>.</param>
/// <param name="DatabaseSchemaVersion">The database schema version the scripts bring the file to; 1 or more.</param>
/// <param name="SchemaScripts">
/// The schema scripts, in the order they run. Each is a payload file under <c>templates/</c> with its SHA-256, which must
/// match the release manifest's payload inventory.
/// </param>
/// <param name="ProvisioningBinding">
/// The name of the temporary table the Installer fills with the provisioning values (HostId, StoreId, HostName and
/// CreatedAtUtc) before it runs the scripts. It is <see langword="null"/> when the manifest omits the field because no
/// script reads provisioning values.
/// </param>
public sealed record BoltOnPrivateData(
  string File, int DatabaseSchemaVersion, IReadOnlyList<BoltOnSchemaScript> SchemaScripts, string? ProvisioningBinding);

/// <summary>A schema script: its payload path under <c>templates/</c> and its upper-case hexadecimal SHA-256.</summary>
public sealed record BoltOnSchemaScript(string Path, string Sha256);

/// <summary>A product dependency.</summary>
public sealed record BoltOnRequirement(string ProductCode, BoltOnVersionRange Range);

/// <summary>
/// A contract assembly owned by the declaring BoltOn. <paramref name="CompatibleFrom"/> is the oldest contract patch an
/// importer may have been built against; the owner raises it when a patch breaks compatibility.
/// </summary>
public sealed record BoltOnSharedAssembly(string Name, BoltOnVersion Version, BoltOnVersion CompatibleFrom, string Path);

/// <summary>An exported service: an interface in a shared contract assembly, and a name.</summary>
public sealed record BoltOnExportDeclaration(string ContractAssembly, string Type, string Name);

/// <summary>
/// An imported service. <paramref name="ContractVersion"/> is the contract version the importer was built against.
/// A required import that cannot be resolved refuses the selection; an optional one starts unavailable.
/// </summary>
public sealed record BoltOnImportDeclaration(
  string ProductCode, string ContractAssembly, BoltOnVersion ContractVersion, string Type, string Name, bool Required);