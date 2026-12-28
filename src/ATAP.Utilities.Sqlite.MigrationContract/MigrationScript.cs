using System;
using System.Collections.Generic;
using System.Globalization;
using System.Text;
using System.Text.RegularExpressions;

namespace ATAP.Utilities.Sqlite.MigrationContract;

/// <summary>A script's kind (design §3.1). Both are versioned and applied exactly once.</summary>
public enum MigrationKind
{
    Schema,
    Seed,
}

/// <summary>A declaration or script that breaks the contract.</summary>
public sealed class MigrationContractException(MigrationContractFailure failure, string message) : Exception(message)
{
    public MigrationContractFailure Failure { get; } = failure;
}

/// <summary>Why the contract refused something. Stable names; callers may switch on them.</summary>
public enum MigrationContractFailure
{
    InvalidScriptName,
    InvalidDeclaration,
    HashMismatch,
    NotContiguous,
    LintViolation,
    MissingTarget,
    TargetMismatch,
    OwnedTableDdlMismatch,
    HistoryGap,
    HistoryDiverged,
    HistoryAhead,
    HistoryBehind,
    ObjectsDiffer,
    ScriptFailed,
    ForeignKeyViolation,
    IntegrityCheckFailed,
    FileExists,
}

/// <summary>
/// One declared migration: <c>V&lt;NNNN&gt;__&lt;Description&gt;.sql</c> with its kind, its exact bytes and its hash.
/// The hash is computed here from the bytes; a declared hash is checked against it.
/// </summary>
public sealed class MigrationScript
{
    private static readonly Regex NamePattern = new(
        @"\AV(?<version>[0-9]{4})__(?<description>[A-Za-z0-9_]{1,128})\.sql\z", RegexOptions.CultureInvariant);

    private readonly byte[] _bytes;

    private MigrationScript(string scriptName, string version, string description, MigrationKind kind, byte[] bytes,
        bool foreignKeysOff)
    {
        ScriptName = scriptName;
        Version = version;
        Description = description;
        Kind = kind;
        _bytes = bytes;
        ForeignKeysOff = foreignKeysOff;
        Sha256 = MigrationHash.Sha256Hex(bytes);
        Text = new UTF8Encoding(false, true).GetString(bytes);
    }

    public string ScriptName { get; }
    public string Version { get; }
    public string Description { get; }
    public MigrationKind Kind { get; }
    public string Sha256 { get; }

    /// <summary>The script text: its bytes as strict UTF-8 (a byte-order mark stays in the text and is hashed).</summary>
    public string Text { get; }

    /// <summary>Declared <c>"foreignKeysOff": true</c>: a table rebuild that runs with foreign keys off (§6.3 step 7).</summary>
    public bool ForeignKeysOff { get; }

    public ReadOnlySpan<byte> Bytes => _bytes;

    /// <summary>The 1-based position this script must hold: its version as a number.</summary>
    public int Rank => int.Parse(Version, NumberStyles.None, CultureInfo.InvariantCulture);

    /// <summary>
    /// Creates a script from its name and exact bytes. <paramref name="declaredSha256"/>, when given, must be well formed
    /// and equal the bytes' hash.
    /// </summary>
    public static MigrationScript Create(string scriptName, MigrationKind kind, ReadOnlySpan<byte> bytes,
        bool foreignKeysOff = false, string? declaredSha256 = null)
    {
        ArgumentNullException.ThrowIfNull(scriptName);
        if (!Enum.IsDefined(kind))
            throw new MigrationContractException(MigrationContractFailure.InvalidDeclaration, $"{scriptName}: unknown kind.");
        var match = NamePattern.Match(scriptName);
        if (!match.Success || match.Groups["version"].Value == "0000")
            throw new MigrationContractException(MigrationContractFailure.InvalidScriptName,
                $"'{scriptName}' is not V<NNNN>__<Description>.sql with NNNN from 0001.");
        if (bytes.Length == 0)
            throw new MigrationContractException(MigrationContractFailure.InvalidDeclaration, $"{scriptName} is empty.");

        MigrationScript script;
        try
        {
            script = new(scriptName, match.Groups["version"].Value, match.Groups["description"].Value, kind,
                bytes.ToArray(), foreignKeysOff);
        }
        catch (DecoderFallbackException)
        {
            throw new MigrationContractException(MigrationContractFailure.InvalidDeclaration, $"{scriptName} is not UTF-8.");
        }

        if (declaredSha256 is not null)
        {
            if (!MigrationHash.IsWellFormed(declaredSha256))
                throw new MigrationContractException(MigrationContractFailure.InvalidDeclaration,
                    $"{scriptName}: the declared SHA-256 is not 64 upper-case hex characters.");
            if (!string.Equals(declaredSha256, script.Sha256, StringComparison.Ordinal))
                throw new MigrationContractException(MigrationContractFailure.HashMismatch,
                    $"{scriptName}: the declared SHA-256 does not match the script bytes.");
        }
        return script;
    }

    /// <summary>
    /// Checks a file's whole declared lineage: versions contiguous from 0001 in list order, names unique (case-insensitive).
    /// </summary>
    public static void ValidateLineage(IReadOnlyList<MigrationScript> scripts)
    {
        ArgumentNullException.ThrowIfNull(scripts);
        if (scripts.Count == 0)
            throw new MigrationContractException(MigrationContractFailure.NotContiguous, "A file declares no migrations.");
        var names = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
        for (var index = 0; index < scripts.Count; index++)
        {
            var script = scripts[index] ?? throw new ArgumentException("A declared script is null.", nameof(scripts));
            if (script.Rank != index + 1)
                throw new MigrationContractException(MigrationContractFailure.NotContiguous,
                    $"{script.ScriptName} is at position {index + 1}; versions must run 0001, 0002, … with no gap.");
            if (!names.Add(script.ScriptName))
                throw new MigrationContractException(MigrationContractFailure.InvalidDeclaration,
                    $"{script.ScriptName} is declared twice.");
        }
    }
}
