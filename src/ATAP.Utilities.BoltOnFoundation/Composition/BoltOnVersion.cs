using System;
using System.Diagnostics.CodeAnalysis;
using System.Globalization;
using System.Linq;

namespace ATAP.Utilities.BoltOnFoundation.Composition;

/// <summary>A SemVer 2 version without build metadata, ordered by SemVer 2 precedence.</summary>
public sealed record BoltOnVersion(int Major, int Minor, int Patch, string? Prerelease = null) : IComparable<BoltOnVersion>
{
  /// <summary>Gets a value indicating whether the version has a prerelease label.</summary>
  public bool IsPrerelease => Prerelease is not null;

  /// <summary>Parses canonical SemVer 2 text such as <c>0.1.2</c> or <c>0.1.2-rc.1</c>.</summary>
  public static BoltOnVersion Parse(string text) =>
    TryParse(text, out var version) ? version : throw new FormatException($"'{text}' is not a canonical SemVer 2 version.");

  /// <summary>Tries to parse canonical SemVer 2 text without build metadata.</summary>
  public static bool TryParse(string? text, [NotNullWhen(true)] out BoltOnVersion? version)
  {
    version = null;
    if (string.IsNullOrEmpty(text) || text.Length > 128)
    {
      return false;
    }

    var dash = text.IndexOf('-');
    var core = dash < 0 ? text : text[..dash];
    var parts = core.Split('.');
    if (parts.Length != 3 || !parts.All(IsNumericIdentifier))
    {
      return false;
    }

    string? prerelease = null;
    if (dash >= 0)
    {
      prerelease = text[(dash + 1)..];
      var identifiers = prerelease.Split('.');
      if (identifiers.Any(static part => part.Length == 0 ||
          !part.All(static c => char.IsAsciiLetterOrDigit(c) || c == '-') ||
          (part.All(char.IsAsciiDigit) && !IsNumericIdentifier(part))))
      {
        return false;
      }
    }

    if (!int.TryParse(parts[0], NumberStyles.None, CultureInfo.InvariantCulture, out var major) ||
        !int.TryParse(parts[1], NumberStyles.None, CultureInfo.InvariantCulture, out var minor) ||
        !int.TryParse(parts[2], NumberStyles.None, CultureInfo.InvariantCulture, out var patch))
    {
      return false;
    }

    version = new BoltOnVersion(major, minor, patch, prerelease);
    return true;
  }

  /// <inheritdoc />
  public int CompareTo(BoltOnVersion? other)
  {
    if (other is null)
    {
      return 1;
    }

    var result = Major.CompareTo(other.Major);
    if (result == 0) result = Minor.CompareTo(other.Minor);
    if (result == 0) result = Patch.CompareTo(other.Patch);
    if (result != 0) return result;
    if (Prerelease is null || other.Prerelease is null)
    {
      return Prerelease is null ? (other.Prerelease is null ? 0 : 1) : -1;
    }

    var left = Prerelease.Split('.');
    var right = other.Prerelease.Split('.');
    for (var i = 0; i < Math.Min(left.Length, right.Length); i++)
    {
      var leftNumeric = left[i].All(char.IsAsciiDigit);
      var rightNumeric = right[i].All(char.IsAsciiDigit);
      result = (leftNumeric, rightNumeric) switch
      {
        (true, true) => left[i].Length != right[i].Length
          ? left[i].Length.CompareTo(right[i].Length)
          : string.CompareOrdinal(left[i], right[i]),
        (true, false) => -1,
        (false, true) => 1,
        _ => string.CompareOrdinal(left[i], right[i]),
      };
      if (result != 0)
      {
        return result;
      }
    }

    return left.Length.CompareTo(right.Length);
  }

  /// <summary>Gets a value indicating whether the two versions have the same major, minor and patch numbers.</summary>
  public bool SameCore(BoltOnVersion other) => Major == other.Major && Minor == other.Minor && Patch == other.Patch;

  /// <summary>Gets a value indicating whether the two versions are on the same major and minor line.</summary>
  public bool SameLine(BoltOnVersion other) => Major == other.Major && Minor == other.Minor;

  /// <summary>Compares two versions by precedence.</summary>
  public static bool operator <(BoltOnVersion left, BoltOnVersion right) => left.CompareTo(right) < 0;

  /// <summary>Compares two versions by precedence.</summary>
  public static bool operator >(BoltOnVersion left, BoltOnVersion right) => left.CompareTo(right) > 0;

  /// <summary>Compares two versions by precedence.</summary>
  public static bool operator <=(BoltOnVersion left, BoltOnVersion right) => left.CompareTo(right) <= 0;

  /// <summary>Compares two versions by precedence.</summary>
  public static bool operator >=(BoltOnVersion left, BoltOnVersion right) => left.CompareTo(right) >= 0;

  /// <inheritdoc />
  public override string ToString() =>
    Prerelease is null ? $"{Major}.{Minor}.{Patch}" : $"{Major}.{Minor}.{Patch}-{Prerelease}";

  private static bool IsNumericIdentifier(string part) =>
    part.Length is > 0 and <= 9 && part.All(char.IsAsciiDigit) && (part.Length == 1 || part[0] != '0');
}

/// <summary>
/// A NuGet-style interval of versions: <c>[0.1.0,0.2.0)</c>, <c>[0.1.1]</c>, <c>(0.1.0,]</c>. A prerelease version is
/// inside the range only when a bound names a prerelease of the same major, minor and patch.
/// </summary>
public sealed record BoltOnVersionRange(BoltOnVersion? Minimum, bool MinimumInclusive, BoltOnVersion? Maximum, bool MaximumInclusive)
{
  /// <summary>Parses interval notation.</summary>
  public static BoltOnVersionRange Parse(string text) =>
    TryParse(text, out var range) ? range : throw new FormatException($"'{text}' is not a supported version range.");

  /// <summary>Tries to parse interval notation.</summary>
  public static bool TryParse(string? text, [NotNullWhen(true)] out BoltOnVersionRange? range)
  {
    range = null;
    if (string.IsNullOrEmpty(text) || text.Length is < 3 or > 300 || text.Any(char.IsWhiteSpace))
    {
      return false;
    }

    var open = text[0];
    var close = text[^1];
    if (open is not ('[' or '(') || close is not (']' or ')'))
    {
      return false;
    }

    var body = text[1..^1];
    var comma = body.IndexOf(',');
    if (comma < 0)
    {
      if (open != '[' || close != ']' || !BoltOnVersion.TryParse(body, out var exact))
      {
        return false;
      }

      range = new BoltOnVersionRange(exact, true, exact, true);
      return true;
    }

    if (body.IndexOf(',', comma + 1) >= 0)
    {
      return false;
    }

    var lowText = body[..comma];
    var highText = body[(comma + 1)..];
    BoltOnVersion? low = null;
    BoltOnVersion? high = null;
    if ((lowText.Length > 0 && !BoltOnVersion.TryParse(lowText, out low)) ||
        (highText.Length > 0 && !BoltOnVersion.TryParse(highText, out high)) ||
        (low is null && high is null) ||
        (low is null && open == '[') || (high is null && close == ']'))
    {
      return false;
    }

    if (low is not null && high is not null && (low > high || (low == high && (open == '(' || close == ')'))))
    {
      return false;
    }

    range = new BoltOnVersionRange(low, open == '[', high, close == ']');
    return true;
  }

  /// <summary>Gets a value indicating whether <paramref name="version"/> is inside the range.</summary>
  public bool Contains(BoltOnVersion version)
  {
    if (Minimum is not null && (MinimumInclusive ? version < Minimum : version <= Minimum))
    {
      return false;
    }

    if (Maximum is not null && (MaximumInclusive ? version > Maximum : version >= Maximum))
    {
      return false;
    }

    return !version.IsPrerelease ||
      (Minimum is { IsPrerelease: true } && Minimum.SameCore(version)) ||
      (Maximum is { IsPrerelease: true } && Maximum.SameCore(version));
  }

  /// <inheritdoc />
  public override string ToString() =>
    Minimum is not null && Maximum is not null && Minimum == Maximum && MinimumInclusive && MaximumInclusive
      ? $"[{Minimum}]"
      : $"{(MinimumInclusive ? '[' : '(')}{Minimum},{Maximum}{(MaximumInclusive ? ']' : ')')}";
}