using System;
using System.Collections.Generic;

namespace ATAP.Utilities.BoltOnFoundation.Composition;

/// <summary>
/// The <c>boltOn</c> object of a release manifest (section schema 2, carried by release manifest schema 3). It is
/// covered by the manifest digest recorded in the signed BoltOn selection, so it needs no signature of its own.
/// </summary>
/// <param name="ProductCode">The publisher-qualified product code, for example <c>atap-consulting.coordinator-orchestrator</c>.</param>
/// <param name="CatalogProductId">The catalog identity of the product.</param>
/// <param name="EntryAssembly">The payload path of the entry assembly, for example <c>app/AceOutpost.BoltOn.Orchestrator.dll</c>.</param>
/// <param name="DescriptorType">The full name of the public <c>IBoltOnDescriptor</c> type in the entry assembly.</param>
/// <param name="PrivateData">The private files the Installer provisions under <c>data/boltons/&lt;productCode&gt;/</c>.</param>
/// <param name="Requires">The other products this BoltOn needs, each with a version range.</param>
/// <param name="SharedAssemblies">The contract assemblies this BoltOn owns and shares with its importers.</param>
/// <param name="Exports">The services this BoltOn exports.</param>
/// <param name="Imports">The services this BoltOn imports from the products it requires.</param>
/// <param name="Consents">
/// The consents this release needs before the named behaviour may run; empty when it needs none. It must equal the
/// consents the BoltOn's descriptor declares, which the release build and the host check.
/// </param>
/// <param name="Ui">
/// The BoltOn's declarative UI file, or <see langword="null"/> when the manifest omits the optional <c>ui</c> member
/// because the BoltOn has no screens.
/// </param>
public sealed record BoltOnManifestSection(
  string ProductCode,
  Guid CatalogProductId,
  string EntryAssembly,
  string DescriptorType,
  IReadOnlyList<BoltOnPrivateData> PrivateData,
  IReadOnlyList<BoltOnRequirement> Requires,
  IReadOnlyList<BoltOnSharedAssembly> SharedAssemblies,
  IReadOnlyList<BoltOnExportDeclaration> Exports,
  IReadOnlyList<BoltOnImportDeclaration> Imports,
  IReadOnlyList<BoltOnManifestConsent> Consents,
  BoltOnManifestUi? Ui = null)
{
  /// <summary>The only supported value of the section's <c>schemaVersion</c>.</summary>
  public const int SchemaVersion = 2;

  /// <summary>The most stream codes the optional <c>uploadStreams</c> member may list.</summary>
  public const int MaximumUploadStreams = 16;

  /// <summary>
  /// Gets the codes of the streams this BoltOn uploads, from the optional <c>uploadStreams</c> member: strictly
  /// ascending (ordinal), so unique, each matching <c>[A-Z][A-Za-z0-9]{0,63}</c>, at most
  /// <see cref="MaximumUploadStreams"/>. It is empty when the manifest omits the member because the BoltOn uploads
  /// nothing. Which codes a host accepts is the host's decision, not Composition's.
  /// </summary>
  /// <remarks>
  /// An init-only property rather than a positional parameter, so the constructor and <c>Deconstruct</c> keep their
  /// 0.1.1 signatures for code built against that version.
  /// </remarks>
  public IReadOnlyList<string> UploadStreams { get; init; } = [];

  /// <summary>Gets the directory, relative to the tier root, that holds this BoltOn's private data.</summary>
  public string PrivateDirectory => $"data/boltons/{ProductCode}";
}

/// <summary>
/// A private data file of a BoltOn, and how the Installer provisions its database schema.
/// </summary>
/// <param name="File">The file name under <c>data/boltons/&lt;productCode&gt;/</c>.</param>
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
  string File, IReadOnlyList<BoltOnSchemaScript> SchemaScripts, string? ProvisioningBinding);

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

/// <summary>
/// One consent a BoltOn release declares. The terms text is the payload file at <paramref name="TermsPackagePath"/>,
/// whose SHA-256 is <paramref name="TermsSha256"/>; the payload inventory, which the reader does not see, must hold that
/// file with that hash. A person accepts an exact <paramref name="Version"/> and terms hash, so any change to the terms
/// needs a new version.
/// </summary>
/// <param name="ConsentId">Stable within the product, for example <c>capture</c>; <c>[a-z0-9-]</c>, 1 to 64 characters.</param>
/// <param name="Version">The terms version, for example <c>v1</c>; <c>[A-Za-z0-9.-]</c>, 1 to 32 characters. Compared for equality only.</param>
/// <param name="TermsSha256">The upper-case hexadecimal SHA-256 of the terms file.</param>
/// <param name="TermsPackagePath">The payload path of the terms file, <c>consents/&lt;name&gt;.md</c>; the release build writes <c>consents/&lt;consentId&gt;.&lt;version&gt;.md</c>.</param>
public sealed record BoltOnManifestConsent(string ConsentId, string Version, string TermsSha256, string TermsPackagePath);

/// <summary>
/// The optional <c>ui</c> member: the BoltOn's declarative UI file. The reader checks only this reference. The payload
/// inventory, which the reader does not see, must hold the file at <paramref name="Path"/> with
/// <paramref name="Sha256"/>, and must hold no file under <c>ui/</c> when the member is absent. The file's own content
/// and the set of supported <paramref name="UiSchemaVersion"/> values belong to the UI declaration package, not to
/// Composition.
/// </summary>
/// <param name="Path">The payload path of the UI file; exactly <c>ui/ui.json</c>.</param>
/// <param name="Sha256">The upper-case hexadecimal SHA-256 of the UI file.</param>
/// <param name="UiSchemaVersion">The format version of the UI file; an integer of at least 1.</param>
public sealed record BoltOnManifestUi(string Path, string Sha256, int UiSchemaVersion);