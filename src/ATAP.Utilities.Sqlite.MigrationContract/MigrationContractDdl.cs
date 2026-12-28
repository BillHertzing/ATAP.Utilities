using System;
using System.IO;
using System.Reflection;
using System.Text;

namespace ATAP.Utilities.Sqlite.MigrationContract;

/// <summary>
/// The DDL of the two tables the migrator owns in every file (design §4.1, §4.2), as embedded text. The text is the
/// exact <c>sqlite_schema.sql</c> value a correctly created file holds, so a file's own copy is compared byte for byte.
/// </summary>
public static class MigrationContractDdl
{
    /// <summary>The history table's name.</summary>
    public const string HistoryTableName = "MigrationHistory";

    /// <summary>The target table's name.</summary>
    public const string TargetTableName = "MigrationTarget";

    /// <summary>The instant format of every time column: <c>yyyy-MM-ddTHH:mm:ss.fffffffZ</c> (28 characters).</summary>
    public const string InstantFormat = "yyyy-MM-dd'T'HH:mm:ss.fffffff'Z'";

    private static readonly Lazy<string> History = new(() => Load("MigrationHistory.sql"));
    private static readonly Lazy<string> Target = new(() => Load("MigrationTarget.sql"));

    /// <summary><c>CREATE TABLE MigrationHistory (…) STRICT</c>, with LF line ends and no trailing semicolon.</summary>
    public static string MigrationHistory => History.Value;

    /// <summary><c>CREATE TABLE MigrationTarget (…) STRICT</c>, with LF line ends and no trailing semicolon.</summary>
    public static string MigrationTarget => Target.Value;

    /// <summary>True for the migrator's own tables, compared case-insensitively as SQLite compares names.</summary>
    public static bool IsOwnedTable(string? name) =>
        string.Equals(name, HistoryTableName, StringComparison.OrdinalIgnoreCase) ||
        string.Equals(name, TargetTableName, StringComparison.OrdinalIgnoreCase);

    private static string Load(string name)
    {
        var assembly = typeof(MigrationContractDdl).Assembly;
        using var stream = assembly.GetManifestResourceStream($"ATAP.Utilities.Sqlite.MigrationContract.{name}")
            ?? throw new InvalidOperationException($"The embedded contract DDL {name} is missing.");
        using var reader = new StreamReader(stream, new UTF8Encoding(false, true), detectEncodingFromByteOrderMarks: false);
        // The repository stores the files with LF; a CRLF checkout must not change the contract text.
        return reader.ReadToEnd().Replace("\r\n", "\n", StringComparison.Ordinal).TrimEnd('\n');
    }
}
