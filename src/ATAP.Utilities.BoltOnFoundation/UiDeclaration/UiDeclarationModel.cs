using System.Collections.Generic;

namespace ATAP.Utilities.BoltOnFoundation.UiDeclaration;

/// <summary>The kind of a v1 control (BoltOn UI design §3).</summary>
public enum UiControlKind
{
  /// <summary>A boolean setting.</summary>
  Switch,

  /// <summary>A string setting.</summary>
  Text,

  /// <summary>A 64-bit integer setting.</summary>
  Number,

  /// <summary>A read-only status value.</summary>
  Status,

  /// <summary>A button that invokes a declared action.</summary>
  Action,
}

/// <summary>The value type of a writable setting.</summary>
public enum UiSettingType
{
  /// <summary><c>bool</c>, stored as <c>true</c> or <c>false</c>.</summary>
  Bool,

  /// <summary><c>string</c>, at most 4096 characters.</summary>
  String,

  /// <summary><c>integer</c>, a 64-bit integer in the invariant culture.</summary>
  Integer,
}

/// <summary>A renderer on which a setting or action may be changed or run.</summary>
public enum UiSurface
{
  /// <summary>R-L, the Core loopback page.</summary>
  Local,

  /// <summary>R-C, the AceCommander device pages.</summary>
  Commander,
}

/// <summary>When a changed setting takes effect in the BoltOn.</summary>
public enum UiApplies
{
  /// <summary>The BoltOn reads the setting through the reload token.</summary>
  Live,

  /// <summary>The BoltOn reads the setting once at start.</summary>
  Restart,
}

/// <summary>A writable setting declared in <c>settings</c>.</summary>
public sealed record UiSettingDeclaration(
  string Name,
  UiSettingType Type,
  IReadOnlyList<string> Levels,
  IReadOnlyList<UiSurface> Surfaces,
  UiApplies Applies,
  string? Description,
  object? Default,
  IReadOnlyList<string> RenamedFrom);

/// <summary>A status value declared in <c>statuses</c>.</summary>
public sealed record UiStatusDeclaration(string Name, string? Description);

/// <summary>An action declared in <c>actions</c>.</summary>
public sealed record UiActionDeclaration(string Name, IReadOnlyList<UiSurface> Surfaces, string? Description);

/// <summary>What a control is bound to: exactly one of a setting, a status or an action.</summary>
public sealed record UiBinding(string? Setting, string? Status, string? Action);

/// <summary>An action's enable condition: the named status equals a value.</summary>
public sealed record UiEnabledWhen(string Status, string EqualsValue);

/// <summary>An action's confirmation text, by key into <c>texts</c>.</summary>
public sealed record UiConfirm(string TextKey);

/// <summary>A control in a section.</summary>
public sealed record UiControl(
  string Id,
  UiControlKind Kind,
  string Label,
  string? Help,
  UiBinding Binding,
  string? RequiresConsent,
  int? MaxLength,
  string? Pattern,
  long? Min,
  long? Max,
  long? Step,
  UiConfirm? Confirm,
  UiEnabledWhen? EnabledWhen);

/// <summary>A section of a screen.</summary>
public sealed record UiSection(string Id, string Title, IReadOnlyList<UiControl> Controls);

/// <summary>A screen.</summary>
public sealed record UiScreen(string Id, string Title, IReadOnlyList<UiSection> Sections);

/// <summary>A validated <c>ui.json</c> declaration.</summary>
public sealed record UiDeclarationDocument(
  int UiSchemaVersion,
  string ProductCode,
  IReadOnlyList<UiSettingDeclaration> Settings,
  IReadOnlyList<UiStatusDeclaration> Statuses,
  IReadOnlyList<UiActionDeclaration> Actions,
  IReadOnlyList<UiScreen> Screens,
  IReadOnlyDictionary<string, string> Texts);
