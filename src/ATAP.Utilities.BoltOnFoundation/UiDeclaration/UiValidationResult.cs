using System;
using System.Collections.Generic;

namespace ATAP.Utilities.BoltOnFoundation.UiDeclaration;

/// <summary>
/// Stable reason codes. Each belongs to one admission check of BoltOn UI design §8; the check number is reported with
/// it. Codes are never renumbered or reused.
/// </summary>
public enum UiValidationCode
{
  /// <summary>Check 1: the file's SHA-256 differs from the manifest's.</summary>
  HashMismatch = 100,

  /// <summary>Check 2: the file is larger than 64 KiB.</summary>
  FileTooLarge = 200,

  /// <summary>Check 2: the file starts with a UTF-8 byte order mark.</summary>
  ByteOrderMark = 201,

  /// <summary>Check 2: the file is not strict JSON (comments, trailing commas, bad UTF-8, too deep, malformed).</summary>
  MalformedJson = 202,

  /// <summary>Check 2: an object repeats a member name.</summary>
  DuplicateKey = 203,

  /// <summary>Check 3: <c>uiSchemaVersion</c> is missing, not an integer, or not in the supported set.</summary>
  UnsupportedUiSchemaVersion = 300,

  /// <summary>Check 3: a value has the wrong JSON type.</summary>
  WrongType = 301,

  /// <summary>Check 3: a required member is missing.</summary>
  MissingMember = 302,

  /// <summary>Check 3: a member is not allowed here.</summary>
  UnknownMember = 303,

  /// <summary>Check 3: a value is outside its allowed form, length or range.</summary>
  InvalidValue = 304,

  /// <summary>Check 3: a list has too few or too many entries.</summary>
  CountOutOfRange = 305,

  /// <summary>Check 3: an id or name is repeated where it must be unique.</summary>
  DuplicateName = 306,

  /// <summary>Check 4: a binding names a setting, status or action that is not declared.</summary>
  UnresolvedBinding = 400,

  /// <summary>Check 4: a control's kind does not fit the bound setting's type, or a default breaks the control's limits.</summary>
  BindingTypeMismatch = 401,

  /// <summary>Check 4: a setting or action is bound by more than one control.</summary>
  DuplicateBinding = 402,

  /// <summary>Check 4: a confirm text key is not in <c>texts</c>.</summary>
  UnresolvedTextKey = 403,

  /// <summary>Check 5: a string contains <c>&lt;</c>, <c>&gt;</c>, a control character, <c>://</c> or invalid Unicode.</summary>
  ForbiddenText = 500,

  /// <summary>Check 6: <c>productCode</c> differs from the manifest section's.</summary>
  ProductCodeMismatch = 600,

  /// <summary>Check 7: a writable level is not a known level name.</summary>
  UnknownLevel = 700,

  /// <summary>Check 8: a <c>requiresConsent</c> names a consent the manifest does not declare.</summary>
  UndeclaredConsent = 800,
}

/// <summary>One failed check. <see cref="Message"/> is plain text and never carries exception text.</summary>
/// <param name="Check">The admission check number, 1 to 8 (design §8).</param>
/// <param name="Code">The stable reason code.</param>
/// <param name="Path">A JSON pointer to the failing value, or empty for the whole file.</param>
/// <param name="Message">A plain-text description.</param>
public sealed record UiValidationError(int Check, UiValidationCode Code, string Path, string Message)
{
  /// <inheritdoc />
  public override string ToString() => $"check {Check} {Code} at '{Path}': {Message}";
}

/// <summary>The outcome of <see cref="UiDeclarationValidator.Validate(byte[], UiValidationContext)"/>.</summary>
public sealed record UiValidationResult
{
  internal UiValidationResult(UiDeclarationDocument? declaration, IReadOnlyList<UiValidationError> errors)
  {
    Declaration = errors.Count == 0 ? declaration : null;
    Errors = errors;
  }

  /// <summary>True when every check passed. A false result blocks the whole BoltOn (design §8, Bill's Q4).</summary>
  public bool IsValid => Errors.Count == 0;

  /// <summary>The parsed declaration, only when <see cref="IsValid"/> is true.</summary>
  public UiDeclarationDocument? Declaration { get; }

  /// <summary>Every failure found, ordered by check number and then by document order.</summary>
  public IReadOnlyList<UiValidationError> Errors { get; }

  /// <summary>The lowest failed check number, or <c>null</c> when valid.</summary>
  public int? FirstFailedCheck => Errors.Count == 0 ? null : Errors[0].Check;
}

/// <summary>What the caller knows from the signed manifest, against which <c>ui.json</c> is checked.</summary>
/// <param name="ExpectedProductCode">The manifest <c>boltOn</c> section's <c>productCode</c> (check 6).</param>
/// <param name="ExpectedSha256">The manifest <c>ui.sha256</c>: 64 hexadecimal characters (check 1).</param>
/// <param name="DeclaredConsentIds">The manifest <c>consents[].consentId</c> values (check 8).</param>
public sealed record UiValidationContext(
  string ExpectedProductCode,
  string ExpectedSha256,
  IReadOnlyCollection<string> DeclaredConsentIds)
{
  /// <summary>Throws when the context itself is unusable. That is a caller error, not a <c>ui.json</c> failure.</summary>
  internal void EnsureUsable()
  {
    ArgumentNullException.ThrowIfNull(ExpectedProductCode);
    ArgumentNullException.ThrowIfNull(ExpectedSha256);
    ArgumentNullException.ThrowIfNull(DeclaredConsentIds);
    if (ExpectedSha256.Length != 64 || !ExpectedSha256.AsSpan().ContainsOnlyHex())
    {
      throw new ArgumentException("ExpectedSha256 must be 64 hexadecimal characters.", nameof(ExpectedSha256));
    }
  }
}

internal static class HexExtensions
{
  public static bool ContainsOnlyHex(this ReadOnlySpan<char> text)
  {
    foreach (var c in text)
    {
      if (!char.IsAsciiHexDigit(c))
      {
        return false;
      }
    }

    return true;
  }
}
