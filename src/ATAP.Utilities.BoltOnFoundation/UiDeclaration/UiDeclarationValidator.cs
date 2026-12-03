using System;
using System.Collections.Frozen;
using System.Collections.Generic;
using System.Globalization;
using System.Linq;
using System.Security.Cryptography;
using System.Text.Json;
using System.Text.RegularExpressions;

namespace ATAP.Utilities.BoltOnFoundation.UiDeclaration;

/// <summary>
/// The strict validator for a BoltOn's <c>ui.json</c> (BoltOn UI design §2.3, §3, §4.2 and the eight admission checks
/// of §8). The boltons-release pack, the Installer and Core all call it, so they cannot drift apart. A failure blocks
/// the whole BoltOn (Bill, Q4). The validator is a pure function of its inputs: it reads no file, clock or setting.
/// </summary>
public static class UiDeclarationValidator
{
  /// <summary>The largest accepted file, in bytes (check 2).</summary>
  public const int MaximumFileBytes = 64 * 1024;

  /// <summary>The <c>uiSchemaVersion</c> values this validator, and so its callers, support.</summary>
  public static FrozenSet<int> SupportedUiSchemaVersions { get; } = new[] { 1 }.ToFrozenSet();

  /// <summary>The tier level names a writable setting may list (check 7).</summary>
  public static IReadOnlyList<string> KnownLevels { get; } =
    ["Experimental", "Development", "Integration", "QA", "Production"];

  internal const int MaximumDepth = 16;
  internal const int MaximumScreens = 8;
  internal const int MaximumSectionsPerScreen = 16;
  internal const int MaximumControlsPerSection = 32;
  internal const int MaximumDeclarations = 64;
  internal const int MaximumTexts = 64;
  internal const int MaximumRenamedFrom = 16;
  internal const int MaximumTitleLength = 128;
  internal const int MaximumHelpLength = 1024;
  internal const int MaximumTextLength = 4096;
  internal const int MaximumPatternLength = 256;
  internal const int MaximumEqualsLength = 128;

  private const RegexOptions PatternOptions = RegexOptions.CultureInvariant | RegexOptions.NonBacktracking;

  private static readonly Regex IdPattern = new(@"\A[a-z][A-Za-z0-9]{0,47}\z", PatternOptions);

  private static readonly Regex NamePattern = new(@"\A[A-Za-z_][A-Za-z0-9_]{0,127}\z", PatternOptions);

  // The same form as the manifest reader's product code (Composition BoltOnManifestReader).
  private static readonly Regex ProductCodePattern = new(
    @"\A[a-z0-9]+(?:-[a-z0-9]+)*(?:\.[a-z0-9]+(?:-[a-z0-9]+)*)+\z", PatternOptions);

  // The same form as the manifest reader's consent id.
  private static readonly Regex ConsentIdPattern = new(@"\A[a-z0-9-]{1,64}\z", PatternOptions);

  /// <summary>True when <paramref name="uiSchemaVersion"/> is in <see cref="SupportedUiSchemaVersions"/>.</summary>
  public static bool IsSupported(int uiSchemaVersion) => SupportedUiSchemaVersions.Contains(uiSchemaVersion);

  /// <summary>Validates the exact bytes of <c>ui.json</c>.</summary>
  /// <exception cref="ArgumentNullException">An argument is null.</exception>
  /// <exception cref="ArgumentException">The context's expected hash is not 64 hexadecimal characters.</exception>
  public static UiValidationResult Validate(byte[] utf8Json, UiValidationContext context)
  {
    ArgumentNullException.ThrowIfNull(utf8Json);
    return Validate(new ReadOnlyMemory<byte>(utf8Json), context);
  }

  /// <summary>Validates the exact bytes of <c>ui.json</c>.</summary>
  /// <exception cref="ArgumentNullException"><paramref name="context"/> is null.</exception>
  /// <exception cref="ArgumentException">The context's expected hash is not 64 hexadecimal characters.</exception>
  public static UiValidationResult Validate(ReadOnlyMemory<byte> utf8Json, UiValidationContext context)
  {
    ArgumentNullException.ThrowIfNull(context);
    context.EnsureUsable();
    var errors = new List<UiValidationError>();

    // Check 1: the bytes are the signed bytes. Nothing else is parsed if they are not.
    var actual = Convert.ToHexString(SHA256.HashData(utf8Json.Span));
    if (!string.Equals(actual, context.ExpectedSha256, StringComparison.OrdinalIgnoreCase))
    {
      errors.Add(new UiValidationError(1, UiValidationCode.HashMismatch, string.Empty,
        "The file's SHA-256 does not match the manifest's ui.sha256."));
      return new UiValidationResult(null, errors);
    }

    // Check 2: strict JSON.
    if (utf8Json.Length > MaximumFileBytes)
    {
      errors.Add(new UiValidationError(2, UiValidationCode.FileTooLarge, string.Empty,
        $"The file is {utf8Json.Length} bytes; the limit is {MaximumFileBytes}."));
      return new UiValidationResult(null, errors);
    }

    if (utf8Json.Span.StartsWith((ReadOnlySpan<byte>)[0xEF, 0xBB, 0xBF]))
    {
      errors.Add(new UiValidationError(2, UiValidationCode.ByteOrderMark, string.Empty,
        "The file starts with a UTF-8 byte order mark; it must not."));
      return new UiValidationResult(null, errors);
    }

    JsonDocument document;
    try
    {
      document = JsonDocument.Parse(utf8Json, new JsonDocumentOptions
      {
        AllowTrailingCommas = false,
        CommentHandling = JsonCommentHandling.Disallow,
        MaxDepth = MaximumDepth,
      });
    }
    catch (JsonException exception)
    {
      // Position only; the exception's own text is never passed on.
      errors.Add(new UiValidationError(2, UiValidationCode.MalformedJson, string.Empty,
        $"The file is not strict JSON (line {(exception.LineNumber ?? 0) + 1}, byte {(exception.BytePositionInLine ?? 0) + 1})."));
      return new UiValidationResult(null, errors);
    }

    using (document)
    {
      // JsonDocument.Parse does not decode strings; GetString would throw later on bad UTF-8 or a lone surrogate
      // escape. Decode every name and string once here, so content can never make the validator throw.
      FindUndecodableText(document.RootElement, string.Empty, errors);
      if (errors.Count > 0)
      {
        return new UiValidationResult(null, errors);
      }

      FindDuplicateKeys(document.RootElement, string.Empty, errors);
      if (errors.Count > 0)
      {
        return new UiValidationResult(null, errors);
      }

      // Check 3, first part: the schema version decides which schema applies.
      var root = document.RootElement;
      if (root.ValueKind != JsonValueKind.Object)
      {
        errors.Add(new UiValidationError(3, UiValidationCode.WrongType, string.Empty, "The file must be a JSON object."));
        return new UiValidationResult(null, errors);
      }

      if (!root.TryGetProperty("uiSchemaVersion", out var versionElement) ||
          versionElement.ValueKind != JsonValueKind.Number ||
          !versionElement.TryGetInt32(out var version) ||
          !IsSupported(version))
      {
        errors.Add(new UiValidationError(3, UiValidationCode.UnsupportedUiSchemaVersion, "/uiSchemaVersion",
          "uiSchemaVersion is missing, not an integer, or not supported (supported: " +
          string.Join(", ", SupportedUiSchemaVersions.Order()) + ")."));
        return new UiValidationResult(null, errors);
      }

      // Check 5 applies to every string in the file, whatever the schema says.
      FindForbiddenText(root, string.Empty, errors);

      var parser = new Version1Parser(errors);
      var declaration = parser.Parse(root, version);
      if (declaration is not null)
      {
        CheckReferences(declaration, parser, context, errors);
      }

      var ordered = errors.OrderBy(static error => error.Check).ToList();
      return new UiValidationResult(ordered.Count == 0 ? declaration : null, ordered);
    }
  }

  private static void FindUndecodableText(JsonElement element, string path, List<UiValidationError> errors)
  {
    const string message = "A name or string is not valid UTF-8, or has an unpaired surrogate escape.";
    switch (element.ValueKind)
    {
      case JsonValueKind.Object:
        var index = 0;
        foreach (var property in element.EnumerateObject())
        {
          string name;
          try
          {
            name = property.Name;
          }
          catch (InvalidOperationException)
          {
            errors.Add(new UiValidationError(2, UiValidationCode.MalformedJson, Pointer(path, "#" + index.ToString(CultureInfo.InvariantCulture)), message));
            index++;
            continue;
          }

          FindUndecodableText(property.Value, Pointer(path, name), errors);
          index++;
        }

        break;
      case JsonValueKind.Array:
        var i = 0;
        foreach (var item in element.EnumerateArray())
        {
          FindUndecodableText(item, Pointer(path, i++), errors);
        }

        break;
      case JsonValueKind.String:
        try
        {
          _ = element.GetString();
        }
        catch (InvalidOperationException)
        {
          errors.Add(new UiValidationError(2, UiValidationCode.MalformedJson, path, message));
        }

        break;
    }
  }

  private static void FindDuplicateKeys(JsonElement element, string path, List<UiValidationError> errors)
  {
    switch (element.ValueKind)
    {
      case JsonValueKind.Object:
        var seen = new HashSet<string>(StringComparer.Ordinal);
        foreach (var property in element.EnumerateObject())
        {
          var child = Pointer(path, property.Name);
          if (!seen.Add(property.Name))
          {
            errors.Add(new UiValidationError(2, UiValidationCode.DuplicateKey, child, "A member name is repeated."));
          }

          FindDuplicateKeys(property.Value, child, errors);
        }

        break;
      case JsonValueKind.Array:
        var index = 0;
        foreach (var item in element.EnumerateArray())
        {
          FindDuplicateKeys(item, Pointer(path, index++), errors);
        }

        break;
    }
  }

  private static void FindForbiddenText(JsonElement element, string path, List<UiValidationError> errors)
  {
    switch (element.ValueKind)
    {
      case JsonValueKind.Object:
        foreach (var property in element.EnumerateObject())
        {
          FindForbiddenText(property.Value, Pointer(path, property.Name), errors);
        }

        break;
      case JsonValueKind.Array:
        var index = 0;
        foreach (var item in element.EnumerateArray())
        {
          FindForbiddenText(item, Pointer(path, index++), errors);
        }

        break;
      case JsonValueKind.String:
        var reason = ForbiddenTextReason(element.GetString()!);
        if (reason is not null)
        {
          errors.Add(new UiValidationError(5, UiValidationCode.ForbiddenText, path, reason));
        }

        break;
    }
  }

  /// <summary>
  /// The check 5 rule for one string: the reason it is refused, or <c>null</c> when allowed. Renderers may reuse it
  /// for values typed by an operator.
  /// </summary>
  public static string? ForbiddenTextReason(string text)
  {
    ArgumentNullException.ThrowIfNull(text);
    for (var i = 0; i < text.Length; i++)
    {
      var c = text[i];
      if (c is '<' or '>')
      {
        return "The text contains '<' or '>'.";
      }

      if (char.IsControl(c))
      {
        return "The text contains a control character.";
      }

      if (char.IsHighSurrogate(c))
      {
        if (i + 1 >= text.Length || !char.IsLowSurrogate(text[i + 1]))
        {
          return "The text contains invalid Unicode.";
        }

        i++;
      }
      else if (char.IsLowSurrogate(c))
      {
        return "The text contains invalid Unicode.";
      }
    }

    return text.Contains("://", StringComparison.Ordinal) ? "The text contains a URL scheme ('://')." : null;
  }

  private static void CheckReferences(
    UiDeclarationDocument declaration,
    Version1Parser parser,
    UiValidationContext context,
    List<UiValidationError> errors)
  {
    // Check 6.
    if (!string.Equals(declaration.ProductCode, context.ExpectedProductCode, StringComparison.Ordinal))
    {
      errors.Add(new UiValidationError(6, UiValidationCode.ProductCodeMismatch, "/productCode",
        "productCode differs from the manifest section's."));
    }

    // Check 7.
    for (var s = 0; s < declaration.Settings.Count; s++)
    {
      var levels = declaration.Settings[s].Levels;
      for (var l = 0; l < levels.Count; l++)
      {
        if (!KnownLevels.Contains(levels[l], StringComparer.Ordinal))
        {
          errors.Add(new UiValidationError(7, UiValidationCode.UnknownLevel, $"/settings/{s}/levels/{l}",
            "The level is not a known level name (" + string.Join(", ", KnownLevels) + ")."));
        }
      }
    }

    // Checks 4 and 8.
    var settings = declaration.Settings.ToDictionary(static s => s.Name, StringComparer.Ordinal);
    var statuses = declaration.Statuses.Select(static s => s.Name).ToHashSet(StringComparer.Ordinal);
    var actions = declaration.Actions.Select(static a => a.Name).ToHashSet(StringComparer.Ordinal);
    var consents = context.DeclaredConsentIds.ToHashSet(StringComparer.Ordinal);
    var boundSettings = new HashSet<string>(StringComparer.Ordinal);
    var boundActions = new HashSet<string>(StringComparer.Ordinal);

    foreach (var (control, path) in parser.ControlPaths)
    {
      var binding = control.Binding;
      switch (control.Kind)
      {
        case UiControlKind.Switch or UiControlKind.Text or UiControlKind.Number:
          if (!settings.TryGetValue(binding.Setting!, out var setting))
          {
            errors.Add(new UiValidationError(4, UiValidationCode.UnresolvedBinding, path + "/binding/setting",
              "The binding names a setting that is not declared in settings."));
            break;
          }

          if (!boundSettings.Add(setting.Name))
          {
            errors.Add(new UiValidationError(4, UiValidationCode.DuplicateBinding, path + "/binding/setting",
              "The setting is already bound by another control."));
          }

          CheckSettingFit(control, setting, path, errors);
          break;
        case UiControlKind.Status:
          if (!statuses.Contains(binding.Status!))
          {
            errors.Add(new UiValidationError(4, UiValidationCode.UnresolvedBinding, path + "/binding/status",
              "The binding names a status that is not declared in statuses."));
          }

          break;
        case UiControlKind.Action:
          if (!actions.Contains(binding.Action!))
          {
            errors.Add(new UiValidationError(4, UiValidationCode.UnresolvedBinding, path + "/binding/action",
              "The binding names an action that is not declared in actions."));
          }
          else if (!boundActions.Add(binding.Action!))
          {
            errors.Add(new UiValidationError(4, UiValidationCode.DuplicateBinding, path + "/binding/action",
              "The action is already bound by another control."));
          }

          if (control.EnabledWhen is not null && !statuses.Contains(control.EnabledWhen.Status))
          {
            errors.Add(new UiValidationError(4, UiValidationCode.UnresolvedBinding, path + "/enabledWhen/status",
              "enabledWhen names a status that is not declared in statuses."));
          }

          if (control.Confirm is not null && !declaration.Texts.ContainsKey(control.Confirm.TextKey))
          {
            errors.Add(new UiValidationError(4, UiValidationCode.UnresolvedTextKey, path + "/confirm/textKey",
              "confirm names a text key that is not in texts."));
          }

          break;
      }

      if (control.RequiresConsent is not null && !consents.Contains(control.RequiresConsent))
      {
        errors.Add(new UiValidationError(8, UiValidationCode.UndeclaredConsent, path + "/requiresConsent",
          "requiresConsent names a consent the manifest does not declare."));
      }
    }
  }

  private static void CheckSettingFit(UiControl control, UiSettingDeclaration setting, string path, List<UiValidationError> errors)
  {
    var expected = control.Kind switch
    {
      UiControlKind.Switch => UiSettingType.Bool,
      UiControlKind.Text => UiSettingType.String,
      _ => UiSettingType.Integer,
    };
    if (setting.Type != expected)
    {
      errors.Add(new UiValidationError(4, UiValidationCode.BindingTypeMismatch, path + "/binding/setting",
        $"A {Lower(control.Kind)} control needs a setting of type {Lower(expected)}."));
      return;
    }

    switch (setting.Default)
    {
      case long number when control.Kind == UiControlKind.Number && (number < control.Min || number > control.Max):
        errors.Add(new UiValidationError(4, UiValidationCode.BindingTypeMismatch, path,
          "The setting's default is outside the control's min and max."));
        break;
      case string text when control.Kind == UiControlKind.Text:
        if (control.MaxLength is { } maxLength && text.Length > maxLength)
        {
          errors.Add(new UiValidationError(4, UiValidationCode.BindingTypeMismatch, path,
            "The setting's default is longer than the control's maxLength."));
        }
        else if (control.Pattern is not null && !AnchoredPattern(control.Pattern).IsMatch(text))
        {
          errors.Add(new UiValidationError(4, UiValidationCode.BindingTypeMismatch, path,
            "The setting's default does not match the control's pattern."));
        }

        break;
    }
  }

  /// <summary>A text control's pattern must match the whole value; this is the form Core and the renderers use.</summary>
  public static Regex AnchoredPattern(string pattern) =>
    new(@"\A(?:" + pattern + @")\z", PatternOptions, TimeSpan.FromSeconds(1));

  internal static string Lower<T>(T value) where T : struct, Enum => value.ToString().ToLowerInvariant();

  internal static string Pointer(string path, string token) =>
    path + "/" + token.Replace("~", "~0", StringComparison.Ordinal).Replace("/", "~1", StringComparison.Ordinal);

  internal static string Pointer(string path, int index) => path + "/" + index.ToString(CultureInfo.InvariantCulture);

  /// <summary>Parses the version 1 schema, reporting check 3 failures. It never throws on content.</summary>
  private sealed class Version1Parser(List<UiValidationError> errors)
  {
    public List<(UiControl Control, string Path)> ControlPaths { get; } = [];

    public UiDeclarationDocument? Parse(JsonElement root, int version)
    {
      var fields = Members(root, string.Empty, ["uiSchemaVersion", "productCode", "screens"], ["settings", "statuses", "actions", "texts"]);
      if (fields is null)
      {
        return null;
      }

      var productCode = fields.TryGetValue("productCode", out var pc) ? Matching(pc, "/productCode", ProductCodePattern, "productCode") : null;

      var settings = fields.TryGetValue("settings", out var se)
        ? List<UiSettingDeclaration>(se, "/settings", 0, MaximumDeclarations, Setting) : [];
      Unique(settings.Select(static s => s.Name), "/settings", "setting name", StringComparer.OrdinalIgnoreCase);
      var current = settings.Select(static s => s.Name).ToHashSet(StringComparer.OrdinalIgnoreCase);
      for (var i = 0; i < settings.Count; i++)
      {
        foreach (var old in settings[i].RenamedFrom.Where(current.Contains))
        {
          errors.Add(new UiValidationError(3, UiValidationCode.DuplicateName, $"/settings/{i}/renamedFrom",
            $"renamedFrom lists '{old}', which is a current setting name."));
        }
      }

      var statuses = fields.TryGetValue("statuses", out var st)
        ? List<UiStatusDeclaration>(st, "/statuses", 0, MaximumDeclarations, Status) : [];
      Unique(statuses.Select(static s => s.Name), "/statuses", "status name", StringComparer.OrdinalIgnoreCase);

      var actions = fields.TryGetValue("actions", out var ac)
        ? List<UiActionDeclaration>(ac, "/actions", 0, MaximumDeclarations, Action) : [];
      Unique(actions.Select(static a => a.Name), "/actions", "action name", StringComparer.OrdinalIgnoreCase);

      var texts = fields.TryGetValue("texts", out var te) ? Texts(te, "/texts") : new Dictionary<string, string>(StringComparer.Ordinal);

      var screens = fields.TryGetValue("screens", out var sc)
        ? List<UiScreen>(sc, "/screens", 1, MaximumScreens, Screen) : [];
      Unique(screens.Select(static s => s.Id), "/screens", "screen id", StringComparer.Ordinal);

      return productCode is null
        ? null
        : new UiDeclarationDocument(version, productCode, settings, statuses, actions, screens, texts);
    }

    private UiSettingDeclaration? Setting(JsonElement element, string path)
    {
      var f = Members(element, path, ["name", "type", "levels", "surfaces", "applies"], ["description", "default", "renamedFrom"]);
      if (f is null)
      {
        return null;
      }

      var name = Get(f, "name", path, (e, p) => Matching(e, p, NamePattern, "setting name"));
      var type = GetValue(f, "type", path, (e, p) => Choice(e, p, SettingTypes));
      var levels = Get(f, "levels", path, (e, p) => Strings(e, p, 1, KnownLevels.Count, MaximumTitleLength));
      var surfaces = Get<List<UiSurface>>(f, "surfaces", path, Surfaces);
      var applies = GetValue(f, "applies", path, (e, p) => Choice(e, p, AppliesValues));
      var description = Optional(f, "description", path, (e, p) => Text(e, p, MaximumHelpLength));
      var renamedFrom = Optional(f, "renamedFrom", path, (e, p) =>
      {
        var names = List<string>(e, p, 1, MaximumRenamedFrom, (item, ip) => Matching(item, ip, NamePattern, "setting name"));
        Unique(names, p, "renamedFrom name", StringComparer.OrdinalIgnoreCase);
        return names;
      }) ?? [];

      object? defaultValue = null;
      if (type is not null && f.TryGetValue("default", out var d))
      {
        defaultValue = Default(d, path + "/default", type.Value);
      }

      Unique(levels ?? [], path + "/levels", "level", StringComparer.Ordinal);

      return name is null || type is null || levels is null || surfaces is null || applies is null
        ? null
        : new UiSettingDeclaration(name, type.Value, levels, surfaces, applies.Value, description, defaultValue, renamedFrom);
    }

    private UiStatusDeclaration? Status(JsonElement element, string path)
    {
      var f = Members(element, path, ["name"], ["description"]);
      if (f is null)
      {
        return null;
      }

      var name = Get(f, "name", path, (e, p) => Matching(e, p, NamePattern, "status name"));
      var description = Optional(f, "description", path, (e, p) => Text(e, p, MaximumHelpLength));
      return name is null ? null : new UiStatusDeclaration(name, description);
    }

    private UiActionDeclaration? Action(JsonElement element, string path)
    {
      var f = Members(element, path, ["name", "surfaces"], ["description"]);
      if (f is null)
      {
        return null;
      }

      var name = Get(f, "name", path, (e, p) => Matching(e, p, NamePattern, "action name"));
      var surfaces = Get<List<UiSurface>>(f, "surfaces", path, Surfaces);
      var description = Optional(f, "description", path, (e, p) => Text(e, p, MaximumHelpLength));
      return name is null || surfaces is null ? null : new UiActionDeclaration(name, surfaces, description);
    }

    private Dictionary<string, string> Texts(JsonElement element, string path)
    {
      var texts = new Dictionary<string, string>(StringComparer.Ordinal);
      if (element.ValueKind != JsonValueKind.Object)
      {
        WrongType(path, "an object");
        return texts;
      }

      var count = 0;
      foreach (var property in element.EnumerateObject())
      {
        var child = Pointer(path, property.Name);
        if (++count > MaximumTexts)
        {
          errors.Add(new UiValidationError(3, UiValidationCode.CountOutOfRange, path, $"texts may hold at most {MaximumTexts} entries."));
          break;
        }

        if (!IdPattern.IsMatch(property.Name))
        {
          errors.Add(new UiValidationError(3, UiValidationCode.InvalidValue, child, "A text key must match ^[a-z][A-Za-z0-9]{0,47}$."));
          continue;
        }

        var value = Text(property.Value, child, MaximumTextLength);
        if (value is not null)
        {
          texts[property.Name] = value;
        }
      }

      return texts;
    }

    private UiScreen? Screen(JsonElement element, string path)
    {
      var f = Members(element, path, ["id", "title", "sections"], []);
      if (f is null)
      {
        return null;
      }

      var id = Get(f, "id", path, Id);
      var title = Get(f, "title", path, (e, p) => Text(e, p, MaximumTitleLength));
      var sections = Get(f, "sections", path, (e, p) => List<UiSection>(e, p, 1, MaximumSectionsPerScreen, Section));
      Unique((sections ?? []).Select(static s => s.Id), path + "/sections", "section id", StringComparer.Ordinal);
      return id is null || title is null || sections is null ? null : new UiScreen(id, title, sections);
    }

    private UiSection? Section(JsonElement element, string path)
    {
      var f = Members(element, path, ["id", "title", "controls"], []);
      if (f is null)
      {
        return null;
      }

      var id = Get(f, "id", path, Id);
      var title = Get(f, "title", path, (e, p) => Text(e, p, MaximumTitleLength));
      var controls = Get(f, "controls", path, (e, p) => List<UiControl>(e, p, 1, MaximumControlsPerSection, Control));
      Unique((controls ?? []).Select(static c => c.Id), path + "/controls", "control id", StringComparer.Ordinal);
      return id is null || title is null || controls is null ? null : new UiSection(id, title, controls);
    }

    private UiControl? Control(JsonElement element, string path)
    {
      if (element.ValueKind != JsonValueKind.Object)
      {
        WrongType(path, "an object");
        return null;
      }

      if (!element.TryGetProperty("kind", out var kindElement))
      {
        Missing(path, "kind");
        return null;
      }

      var kind = Choice(kindElement, path + "/kind", ControlKinds);
      if (kind is null)
      {
        return null;
      }

      string[] required = kind switch
      {
        UiControlKind.Number => ["id", "kind", "label", "binding", "min", "max"],
        _ => ["id", "kind", "label", "binding"],
      };
      string[] optional = kind switch
      {
        UiControlKind.Switch => ["help", "requiresConsent"],
        UiControlKind.Text => ["help", "maxLength", "pattern", "secret"],
        UiControlKind.Number => ["help", "step"],
        UiControlKind.Action => ["help", "requiresConsent", "confirm", "enabledWhen"],
        _ => ["help"],
      };
      var f = Members(element, path, required, optional);
      if (f is null)
      {
        return null;
      }

      var id = Get(f, "id", path, Id);
      var label = Get(f, "label", path, (e, p) => Text(e, p, MaximumTitleLength));
      var help = Optional(f, "help", path, (e, p) => Text(e, p, MaximumHelpLength));
      var binding = Get(f, "binding", path, (e, p) => Binding(e, p, kind.Value));
      var requiresConsent = Optional(f, "requiresConsent", path, (e, p) => Matching(e, p, ConsentIdPattern, "consent id"));

      int? maxLength = null;
      string? pattern = null;
      if (kind == UiControlKind.Text)
      {
        if (f.TryGetValue("maxLength", out var ml))
        {
          var value = Int64(ml, path + "/maxLength");
          if (value is < 1 or > MaximumTextLength)
          {
            Invalid(path + "/maxLength", $"maxLength must be 1 to {MaximumTextLength}.");
          }
          else if (value is not null)
          {
            maxLength = (int)value.Value;
          }
        }

        pattern = Optional(f, "pattern", path, Pattern);
        if (f.TryGetValue("secret", out var secret))
        {
          if (secret.ValueKind is not (JsonValueKind.True or JsonValueKind.False))
          {
            WrongType(path + "/secret", "a boolean");
          }
          else if (secret.GetBoolean())
          {
            Invalid(path + "/secret", "Secrets are never a UI setting; secret may only be false.");
          }
        }
      }

      long? min = null, max = null, step = null;
      if (kind == UiControlKind.Number)
      {
        min = GetValue(f, "min", path, Int64);
        max = GetValue(f, "max", path, Int64);
        if (min is not null && max is not null && min > max)
        {
          Invalid(path + "/max", "max must not be below min.");
        }

        if (f.TryGetValue("step", out var stepElement))
        {
          step = Int64(stepElement, path + "/step");
          if (step is < 1)
          {
            Invalid(path + "/step", "step must be at least 1.");
          }
        }
      }

      UiConfirm? confirm = null;
      UiEnabledWhen? enabledWhen = null;
      if (kind == UiControlKind.Action)
      {
        confirm = Optional(f, "confirm", path, (e, p) =>
        {
          var c = Members(e, p, ["textKey"], []);
          var key = c is null ? null : Get(c, "textKey", p, Id);
          return key is null ? null : new UiConfirm(key);
        });
        enabledWhen = Optional(f, "enabledWhen", path, (e, p) =>
        {
          var w = Members(e, p, ["status", "equals"], []);
          if (w is null)
          {
            return null;
          }

          var status = Get(w, "status", p, (s, sp) => Matching(s, sp, NamePattern, "status name"));
          var equalsValue = Get(w, "equals", p, (s, sp) => Text(s, sp, MaximumEqualsLength));
          return status is null || equalsValue is null ? null : new UiEnabledWhen(status, equalsValue);
        });
      }

      if (id is null || label is null || binding is null || (kind == UiControlKind.Number && (min is null || max is null)))
      {
        return null;
      }

      var control = new UiControl(id, kind.Value, label, help, binding, requiresConsent, maxLength, pattern, min, max, step, confirm, enabledWhen);
      ControlPaths.Add((control, path));
      return control;
    }

    private UiBinding? Binding(JsonElement element, string path, UiControlKind kind)
    {
      var expected = kind switch
      {
        UiControlKind.Status => "status",
        UiControlKind.Action => "action",
        _ => "setting",
      };
      var f = Members(element, path, [expected], []);
      if (f is null)
      {
        return null;
      }

      var name = Get(f, expected, path, (e, p) => Matching(e, p, NamePattern, expected + " name"));
      return name is null
        ? null
        : new UiBinding(expected == "setting" ? name : null, expected == "status" ? name : null, expected == "action" ? name : null);
    }

    private List<UiSurface>? Surfaces(JsonElement element, string path)
    {
      var surfaces = List<UiSurface>(element, path, 1, 2, (e, p) => Choice(e, p, SurfaceValues));
      Unique(surfaces.Select(static s => s.ToString()), path, "surface", StringComparer.Ordinal);
      return element.ValueKind == JsonValueKind.Array && surfaces.Count == element.GetArrayLength() ? surfaces : null;
    }

    private object? Default(JsonElement element, string path, UiSettingType type)
    {
      switch (type)
      {
        case UiSettingType.Bool:
          if (element.ValueKind is JsonValueKind.True or JsonValueKind.False)
          {
            return element.GetBoolean();
          }

          WrongType(path, "a boolean, matching the setting type");
          return null;
        case UiSettingType.String:
          return Text(element, path, MaximumTextLength, allowEmpty: true);
        default:
          return Int64(element, path);
      }
    }

    private string? Pattern(JsonElement element, string path)
    {
      var pattern = Text(element, path, MaximumPatternLength);
      if (pattern is null)
      {
        return null;
      }

      try
      {
        _ = AnchoredPattern(pattern);
        return pattern;
      }
      catch (Exception exception) when (exception is ArgumentException or NotSupportedException)
      {
        Invalid(path, "The pattern is not a valid non-backtracking (RE2-safe) regular expression.");
        return null;
      }
    }

    private string? Id(JsonElement element, string path) => Matching(element, path, IdPattern, "id");

    // ----- Generic helpers -----

    private Dictionary<string, JsonElement>? Members(JsonElement element, string path, string[] required, string[] optional)
    {
      if (element.ValueKind != JsonValueKind.Object)
      {
        WrongType(path, "an object");
        return null;
      }

      var fields = new Dictionary<string, JsonElement>(StringComparer.Ordinal);
      foreach (var property in element.EnumerateObject())
      {
        if (required.Contains(property.Name, StringComparer.Ordinal) || optional.Contains(property.Name, StringComparer.Ordinal))
        {
          fields[property.Name] = property.Value;
        }
        else
        {
          errors.Add(new UiValidationError(3, UiValidationCode.UnknownMember, Pointer(path, property.Name),
            "This member is not allowed here."));
        }
      }

      foreach (var name in required.Where(name => !fields.ContainsKey(name)))
      {
        Missing(path, name);
      }

      return fields;
    }

    private static T? Get<T>(Dictionary<string, JsonElement> fields, string name, string path, Func<JsonElement, string, T?> read)
      where T : class =>
      fields.TryGetValue(name, out var element) ? read(element, Pointer(path, name)) : null;

    private static T? GetValue<T>(Dictionary<string, JsonElement> fields, string name, string path, Func<JsonElement, string, T?> read)
      where T : struct =>
      fields.TryGetValue(name, out var element) ? read(element, Pointer(path, name)) : null;

    private static T? Optional<T>(Dictionary<string, JsonElement> fields, string name, string path, Func<JsonElement, string, T?> read)
      where T : class =>
      Get(fields, name, path, read);

    /// <summary>Reads a list. Entries that fail are reported by <paramref name="read"/> and left out.</summary>
    private List<T> List<T>(JsonElement element, string path, int min, int max, Func<JsonElement, string, object?> read)
    {
      var items = new List<T>();
      if (element.ValueKind != JsonValueKind.Array)
      {
        WrongType(path, "an array");
        return items;
      }

      var count = element.GetArrayLength();
      if (count < min || count > max)
      {
        errors.Add(new UiValidationError(3, UiValidationCode.CountOutOfRange, path, $"The list must hold {min} to {max} entries."));
        if (count > max)
        {
          return items;
        }
      }

      var index = 0;
      foreach (var item in element.EnumerateArray())
      {
        if (read(item, Pointer(path, index++)) is T value)
        {
          items.Add(value);
        }
      }

      return items;
    }

    private List<string>? Strings(JsonElement element, string path, int min, int max, int maxLength)
    {
      var values = List<string>(element, path, min, max, (e, p) => Text(e, p, maxLength));
      return element.ValueKind == JsonValueKind.Array && values.Count == element.GetArrayLength() ? values : null;
    }

    private void Unique(IEnumerable<string> values, string path, string what, StringComparer comparer)
    {
      var seen = new HashSet<string>(comparer);
      foreach (var value in values.Where(value => !seen.Add(value)))
      {
        errors.Add(new UiValidationError(3, UiValidationCode.DuplicateName, path, $"The {what} '{value}' is repeated."));
      }
    }

    private string? Text(JsonElement element, string path, int maxLength, bool allowEmpty = false)
    {
      if (element.ValueKind != JsonValueKind.String)
      {
        WrongType(path, "a string");
        return null;
      }

      var text = element.GetString()!;
      if (text.Length > maxLength)
      {
        Invalid(path, $"The text is longer than {maxLength} characters.");
        return null;
      }

      if (!allowEmpty && string.IsNullOrWhiteSpace(text))
      {
        Invalid(path, "The text must not be empty.");
        return null;
      }

      return text;
    }

    private string? Matching(JsonElement element, string path, Regex pattern, string what)
    {
      var text = Text(element, path, 256);
      if (text is null)
      {
        return null;
      }

      if (!pattern.IsMatch(text))
      {
        Invalid(path, $"The {what} has an invalid form.");
        return null;
      }

      return text;
    }

    private T? Choice<T>(JsonElement element, string path, IReadOnlyDictionary<string, T> choices)
      where T : struct
    {
      var text = Text(element, path, 64);
      if (text is null)
      {
        return null;
      }

      if (choices.TryGetValue(text, out var value))
      {
        return value;
      }

      Invalid(path, "The value must be one of: " + string.Join(", ", choices.Keys.Order(StringComparer.Ordinal)) + ".");
      return null;
    }

    private long? Int64(JsonElement element, string path)
    {
      if (element.ValueKind != JsonValueKind.Number)
      {
        WrongType(path, "an integer");
        return null;
      }

      if (!element.TryGetInt64(out var value))
      {
        Invalid(path, "The value must be a 64-bit integer with no fraction or exponent.");
        return null;
      }

      return value;
    }

    private void WrongType(string path, string expected) =>
      errors.Add(new UiValidationError(3, UiValidationCode.WrongType, path, $"The value must be {expected}."));

    private void Missing(string path, string name) =>
      errors.Add(new UiValidationError(3, UiValidationCode.MissingMember, Pointer(path, name), "This required member is missing."));

    private void Invalid(string path, string message) =>
      errors.Add(new UiValidationError(3, UiValidationCode.InvalidValue, path, message));
  }

  private static readonly FrozenDictionary<string, UiControlKind> ControlKinds = new Dictionary<string, UiControlKind>(StringComparer.Ordinal)
  {
    ["switch"] = UiControlKind.Switch,
    ["text"] = UiControlKind.Text,
    ["number"] = UiControlKind.Number,
    ["status"] = UiControlKind.Status,
    ["action"] = UiControlKind.Action,
  }.ToFrozenDictionary(StringComparer.Ordinal);

  private static readonly FrozenDictionary<string, UiSettingType> SettingTypes = new Dictionary<string, UiSettingType>(StringComparer.Ordinal)
  {
    ["bool"] = UiSettingType.Bool,
    ["string"] = UiSettingType.String,
    ["integer"] = UiSettingType.Integer,
  }.ToFrozenDictionary(StringComparer.Ordinal);

  private static readonly FrozenDictionary<string, UiSurface> SurfaceValues = new Dictionary<string, UiSurface>(StringComparer.Ordinal)
  {
    ["local"] = UiSurface.Local,
    ["commander"] = UiSurface.Commander,
  }.ToFrozenDictionary(StringComparer.Ordinal);

  private static readonly FrozenDictionary<string, UiApplies> AppliesValues = new Dictionary<string, UiApplies>(StringComparer.Ordinal)
  {
    ["live"] = UiApplies.Live,
    ["restart"] = UiApplies.Restart,
  }.ToFrozenDictionary(StringComparer.Ordinal);
}
