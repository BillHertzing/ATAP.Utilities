using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using System.Text.Json;
using System.Text.RegularExpressions;

namespace ATAP.Utilities.BoltOnFoundation.Composition;

/// <summary>
/// Reads the <c>boltOn</c> object of a release manifest. Every field is required except the optional <c>ui</c>
/// reference, the optional <c>uploadStreams</c> list and a private data file's <c>provisioningBinding</c>; unknown or duplicate fields are refused, and every value is checked for type and form. A failure throws <see cref="InvalidDataException"/>.
/// </summary>
public static class BoltOnManifestReader
{
  private const int MaximumEntries = 64;

  private const string UiPath = "ui/ui.json";

  private static readonly Regex ProductCodePattern = new(
    @"\A[a-z0-9]+(?:-[a-z0-9]+)*(?:\.[a-z0-9]+(?:-[a-z0-9]+)*)+\z",
    RegexOptions.CultureInvariant | RegexOptions.NonBacktracking);

  private static readonly Regex DottedNamePattern = new(
    @"\A[A-Za-z_][A-Za-z0-9_]*(?:\.[A-Za-z_][A-Za-z0-9_]*)*\z",
    RegexOptions.CultureInvariant | RegexOptions.NonBacktracking);

  private static readonly Regex ServiceNamePattern = new(
    @"\A[a-z0-9]+(?:-[a-z0-9]+)*\z", RegexOptions.CultureInvariant | RegexOptions.NonBacktracking);

  private static readonly Regex FileNamePattern = new(
    @"\A[A-Za-z0-9_][A-Za-z0-9_.-]{0,127}\z", RegexOptions.CultureInvariant | RegexOptions.NonBacktracking);

  private static readonly Regex TemplateSegmentPattern = new(
    @"\A[A-Za-z0-9_][A-Za-z0-9_.-]{0,127}\z", RegexOptions.CultureInvariant | RegexOptions.NonBacktracking);

  private static readonly Regex Sha256Pattern = new(
    @"\A[0-9A-F]{64}\z", RegexOptions.CultureInvariant | RegexOptions.NonBacktracking);

  private static readonly Regex ConsentIdPattern = new(
    @"\A[a-z0-9-]{1,64}\z", RegexOptions.CultureInvariant | RegexOptions.NonBacktracking);

  private static readonly Regex ConsentVersionPattern = new(
    @"\A[A-Za-z0-9.-]{1,32}\z", RegexOptions.CultureInvariant | RegexOptions.NonBacktracking);

  private static readonly Regex StreamCodePattern = new(
    @"\A[A-Z][A-Za-z0-9]{0,63}\z", RegexOptions.CultureInvariant | RegexOptions.NonBacktracking);

  private static readonly Regex BindingNamePattern = new(
    @"\A[A-Za-z_][A-Za-z0-9_]{0,127}\z", RegexOptions.CultureInvariant | RegexOptions.NonBacktracking);

  /// <summary>Reads and validates a <c>boltOn</c> object.</summary>
  public static BoltOnManifestSection Read(JsonElement section)
  {
    var fields = Fields(section,
      ["schemaVersion", "productCode", "catalogProductId", "entryAssembly", "descriptorType",
        "privateData", "requires", "sharedAssemblies", "exports", "imports", "consents"],
      ["ui", "uploadStreams"]);
    if (fields["schemaVersion"].ValueKind != JsonValueKind.Number ||
        fields["schemaVersion"].GetRawText() != BoltOnManifestSection.SchemaVersion.ToString(System.Globalization.CultureInfo.InvariantCulture))
    {
      throw new InvalidDataException("Unsupported boltOn section schema version.");
    }

    var productCode = ProductCode(fields["productCode"]);
    var catalogText = Text(fields["catalogProductId"]);
    if (!Guid.TryParseExact(catalogText, "D", out var catalogProductId) || catalogProductId == Guid.Empty ||
        catalogText != catalogProductId.ToString("D"))
    {
      throw new InvalidDataException("The boltOn catalogProductId must be a lowercase non-empty GUID.");
    }

    var entryAssembly = AppAssemblyPath(fields["entryAssembly"]);
    var descriptorType = DottedName(fields["descriptorType"]);

    var privateData = Array(fields["privateData"], item =>
    {
      var row = Fields(item, ["file", "schemaScripts"], ["provisioningBinding"]);
      var file = Text(row["file"]);
      if (!FileNamePattern.IsMatch(file) || file.EndsWith('.') || file.Contains("..", StringComparison.Ordinal))
      {
        throw new InvalidDataException("A boltOn private data file name is invalid.");
      }

      var scripts = Array(row["schemaScripts"], script =>
      {
        var scriptRow = Fields(script, "path", "sha256");
        return new BoltOnSchemaScript(TemplatePath(scriptRow["path"]), Sha256(scriptRow["sha256"]));
      });
      if (scripts.Count == 0)
      {
        throw new InvalidDataException("A boltOn private data file must list at least one schema script.");
      }

      Unique(scripts.Select(static script => script.Path), StringComparer.OrdinalIgnoreCase, "schema script");

      // Optional: omitted when no script reads provisioning values. When present it must be a name; null is refused.
      string? binding = null;
      if (row.TryGetValue("provisioningBinding", out var bindingElement))
      {
        binding = Text(bindingElement);
        if (!BindingNamePattern.IsMatch(binding))
        {
          throw new InvalidDataException("A boltOn provisioning binding name is invalid.");
        }
      }

      return new BoltOnPrivateData(file, scripts, binding);
    });

    var requires = Array(fields["requires"], item =>
    {
      var row = Fields(item, "productCode", "range");
      return new BoltOnRequirement(ProductCode(row["productCode"]), Range(row["range"]));
    });

    var shared = Array(fields["sharedAssemblies"], item =>
    {
      var row = Fields(item, "name", "version", "compatibleFrom", "path");
      var name = DottedName(row["name"]);
      var version = Release(row["version"]);
      var compatibleFrom = Release(row["compatibleFrom"]);
      var path = AppAssemblyPath(row["path"]);
      if (!compatibleFrom.SameLine(version) || compatibleFrom > version)
      {
        throw new InvalidDataException("A shared assembly's compatibleFrom must be on its version line and not above it.");
      }

      if (path != $"app/{name}.dll")
      {
        throw new InvalidDataException("A shared assembly path must be app/<name>.dll.");
      }

      return new BoltOnSharedAssembly(name, version, compatibleFrom, path);
    });

    var exports = Array(fields["exports"], item =>
    {
      var row = Fields(item, "contractAssembly", "type", "name");
      return new BoltOnExportDeclaration(DottedName(row["contractAssembly"]), DottedName(row["type"]), ServiceName(row["name"]));
    });

    var imports = Array(fields["imports"], item =>
    {
      var row = Fields(item, "productCode", "contractAssembly", "contractVersion", "type", "name", "required");
      var required = row["required"].ValueKind switch
      {
        JsonValueKind.True => true,
        JsonValueKind.False => false,
        _ => throw new InvalidDataException("A boltOn import's required flag must be a JSON boolean."),
      };
      return new BoltOnImportDeclaration(ProductCode(row["productCode"]), DottedName(row["contractAssembly"]),
        Release(row["contractVersion"]), DottedName(row["type"]), ServiceName(row["name"]), required);
    });

    var consents = Array(fields["consents"], item =>
    {
      var row = Fields(item, "consentId", "version", "termsSha256", "termsPackagePath");
      var consentId = Text(row["consentId"]);
      if (!ConsentIdPattern.IsMatch(consentId))
      {
        throw new InvalidDataException("A boltOn consentId must be 1 to 64 characters of a-z, 0-9 and '-'.");
      }

      var version = Text(row["version"]);
      if (!ConsentVersionPattern.IsMatch(version))
      {
        throw new InvalidDataException("A boltOn consent version must be 1 to 32 characters of A-Z, a-z, 0-9, '.' and '-'.");
      }

      return new BoltOnManifestConsent(consentId, version, Sha256(row["termsSha256"]), ConsentPath(row["termsPackagePath"]));
    });

    // Optional: omitted when the BoltOn has no screens. When present it must be an object; null is refused.
    BoltOnManifestUi? ui = fields.TryGetValue("ui", out var uiElement) ? Ui(uiElement) : null;

    // Optional: omitted when the BoltOn uploads nothing. When present it is a non-empty array; [] and null are refused.
    IReadOnlyList<string> uploadStreams = fields.TryGetValue("uploadStreams", out var streamsElement)
      ? UploadStreams(streamsElement)
      : [];

    Unique(privateData.Select(static item => item.File), StringComparer.OrdinalIgnoreCase, "private data file");
    Unique(requires.Select(static item => item.ProductCode), StringComparer.Ordinal, "requirement");
    Unique(shared.Select(static item => item.Name), StringComparer.OrdinalIgnoreCase, "shared assembly");
    Unique(exports.Select(static item => $"{item.Type}/{item.Name}"), StringComparer.Ordinal, "export");
    Unique(imports.Select(static item => $"{item.ProductCode}/{item.Type}/{item.Name}"), StringComparer.Ordinal, "import");
    Unique(consents.Select(static item => item.ConsentId), StringComparer.Ordinal, "consent");
    Unique(consents.Select(static item => item.TermsPackagePath), StringComparer.OrdinalIgnoreCase, "consent terms file");
    if (requires.Any(item => item.ProductCode == productCode) || imports.Any(item => item.ProductCode == productCode))
    {
      throw new InvalidDataException("A BoltOn cannot require or import from itself.");
    }

    if (exports.Any(export => !shared.Any(owned => owned.Name == export.ContractAssembly)))
    {
      throw new InvalidDataException("A boltOn export must name a contract assembly the BoltOn owns.");
    }

    if (shared.Any(owned => owned.Path == entryAssembly))
    {
      throw new InvalidDataException("The entry assembly cannot be a shared contract.");
    }

    return new BoltOnManifestSection(productCode, catalogProductId, entryAssembly, descriptorType,
      privateData, requires, shared, exports, imports, consents, ui)
    {
      UploadStreams = uploadStreams,
    };
  }

  // The uploadStreams list: 1 to MaximumUploadStreams stream codes, each [A-Z][A-Za-z0-9]{0,63}, strictly ascending
  // (ordinal). The order is required, not just preferred, so a signed section has exactly one byte form. Which codes
  // are accepted is the host's decision, so Composition does not check them against a list.
  private static IReadOnlyList<string> UploadStreams(JsonElement value)
  {
    if (value.ValueKind != JsonValueKind.Array || value.GetArrayLength() is 0 or > BoltOnManifestSection.MaximumUploadStreams)
    {
      throw new InvalidDataException(
        $"The boltOn uploadStreams must be an array of 1 to {BoltOnManifestSection.MaximumUploadStreams} stream codes; omit it when there are none.");
    }

    var codes = value.EnumerateArray().Select(static item =>
    {
      var code = item.ValueKind == JsonValueKind.String ? item.GetString() : null;
      return code is not null && StreamCodePattern.IsMatch(code)
        ? code
        : throw new InvalidDataException("A boltOn upload stream code must match [A-Z][A-Za-z0-9]{0,63}.");
    }).ToArray();

    Unique(codes, StringComparer.Ordinal, "upload stream");
    for (var index = 1; index < codes.Length; index++)
    {
      if (string.CompareOrdinal(codes[index - 1], codes[index]) > 0)
      {
        throw new InvalidDataException("The boltOn uploadStreams must be in ascending ordinal order.");
      }
    }

    return codes;
  }

  // The ui reference: exactly path, sha256 and uiSchemaVersion. The path is exactly ui/ui.json (ordinal), the hash is
  // checked like every other payload hash, and the version is a plain JSON integer of at least 1. Which versions are
  // supported is the UI declaration package's decision, so Composition does not check it.
  private static BoltOnManifestUi Ui(JsonElement value)
  {
    var row = Fields(value, "path", "sha256", "uiSchemaVersion");
    var path = Text(row["path"]);
    if (!string.Equals(path, UiPath, StringComparison.Ordinal))
    {
      throw new InvalidDataException($"The boltOn ui path must be exactly {UiPath}.");
    }

    var versionElement = row["uiSchemaVersion"];
    if (versionElement.ValueKind != JsonValueKind.Number || !versionElement.TryGetInt32(out var version) || version < 1 ||
        versionElement.GetRawText() != version.ToString(System.Globalization.CultureInfo.InvariantCulture))
    {
      throw new InvalidDataException("The boltOn ui uiSchemaVersion must be a JSON integer of at least 1.");
    }

    return new BoltOnManifestUi(path, Sha256(row["sha256"]), version);
  }

  private static Dictionary<string, JsonElement> Fields(JsonElement element, params string[] required) =>
    Fields(element, required, []);

  // Every required field must be present; an optional field may be absent. Any other or repeated field is refused.
  private static Dictionary<string, JsonElement> Fields(JsonElement element, string[] required, string[] optional)
  {
    if (element.ValueKind != JsonValueKind.Object)
    {
      throw new InvalidDataException("A boltOn object has the wrong JSON type.");
    }

    var fields = new Dictionary<string, JsonElement>(StringComparer.Ordinal);
    foreach (var property in element.EnumerateObject())
    {
      if (!(required.Contains(property.Name, StringComparer.Ordinal) || optional.Contains(property.Name, StringComparer.Ordinal)) ||
          !fields.TryAdd(property.Name, property.Value))
      {
        throw new InvalidDataException($"Unexpected or duplicate boltOn field '{property.Name}'.");
      }
    }

    var missing = required.FirstOrDefault(name => !fields.ContainsKey(name));
    if (missing is not null)
    {
      throw new InvalidDataException($"The boltOn field '{missing}' is missing.");
    }

    return fields;
  }

  private static IReadOnlyList<T> Array<T>(JsonElement element, Func<JsonElement, T> read)
  {
    if (element.ValueKind != JsonValueKind.Array || element.GetArrayLength() > MaximumEntries)
    {
      throw new InvalidDataException("A boltOn list has the wrong JSON type or too many entries.");
    }

    return element.EnumerateArray().Select(read).ToArray();
  }

  private static void Unique(IEnumerable<string> keys, StringComparer comparer, string what)
  {
    var seen = new HashSet<string>(comparer);
    if (keys.Any(key => !seen.Add(key)))
    {
      throw new InvalidDataException($"The boltOn section lists a {what} more than once.");
    }
  }

  private static string Text(JsonElement value) =>
    value.ValueKind == JsonValueKind.String && value.GetString() is { Length: > 0 and <= 256 } text
      ? text
      : throw new InvalidDataException("A boltOn string is missing, empty or too long.");

  private static string ProductCode(JsonElement value)
  {
    var text = Text(value);
    return text.Length <= 100 && ProductCodePattern.IsMatch(text)
      ? text
      : throw new InvalidDataException("A boltOn product code is invalid.");
  }

  private static string DottedName(JsonElement value)
  {
    var text = Text(value);
    return DottedNamePattern.IsMatch(text) ? text : throw new InvalidDataException("A boltOn type or assembly name is invalid.");
  }

  private static string ServiceName(JsonElement value)
  {
    var text = Text(value);
    return ServiceNamePattern.IsMatch(text) ? text : throw new InvalidDataException("A boltOn service name is invalid.");
  }

  private static string AppAssemblyPath(JsonElement value)
  {
    var text = Text(value);
    if (!text.StartsWith("app/", StringComparison.Ordinal) || !text.EndsWith(".dll", StringComparison.Ordinal) ||
        !DottedNamePattern.IsMatch(text[4..^4]))
    {
      throw new InvalidDataException("A boltOn assembly path must be app/<assembly name>.dll.");
    }

    return text;
  }

  // A schema script path: templates/<segment>[/<segment>...] ending in .sql, with no empty, dot-only or trailing-dot
  // segment, so it can never leave the payload's templates folder.
  private static string TemplatePath(JsonElement value)
  {
    var text = Text(value);
    var segments = text.Split('/');
    if (segments.Length < 2 || segments[0] != "templates" || !text.EndsWith(".sql", StringComparison.Ordinal) ||
        segments.Skip(1).Any(static segment => !TemplateSegmentPattern.IsMatch(segment) || segment.EndsWith('.') ||
          segment.Contains("..", StringComparison.Ordinal)))
    {
      throw new InvalidDataException("A boltOn schema script path must be templates/<name>.sql.");
    }

    return text;
  }

  // A consent terms path: consents/<segment>[/<segment>...] ending in .md, with the same segment rule as a schema
  // script, so it can never leave the payload's consents folder. The release build writes consents/<id>.<version>.md;
  // the reader accepts any safe consents/...md path so a hand-made manifest is still checked.
  private static string ConsentPath(JsonElement value)
  {
    var text = Text(value);
    var segments = text.Split('/');
    if (segments.Length < 2 || segments[0] != "consents" || !text.EndsWith(".md", StringComparison.Ordinal) ||
        segments.Skip(1).Any(static segment => !TemplateSegmentPattern.IsMatch(segment) || segment.EndsWith('.') ||
          segment.Contains("..", StringComparison.Ordinal)))
    {
      throw new InvalidDataException("A boltOn consent terms path must be consents/<name>.md.");
    }

    return text;
  }

  private static string Sha256(JsonElement value)
  {
    var text = Text(value);
    return Sha256Pattern.IsMatch(text) ? text : throw new InvalidDataException("A boltOn SHA-256 must be 64 upper-case hex digits.");
  }

  private static BoltOnVersion Release(JsonElement value) =>
    BoltOnVersion.TryParse(Text(value), out var version) && !version.IsPrerelease
      ? version
      : throw new InvalidDataException("A boltOn contract version must be a release SemVer 2 version.");

  private static BoltOnVersionRange Range(JsonElement value) =>
    BoltOnVersionRange.TryParse(Text(value), out var range)
      ? range
      : throw new InvalidDataException("A boltOn version range is invalid.");
}