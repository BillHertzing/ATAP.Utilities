using System;
using System.Collections.Generic;
using System.Threading;
using System.Threading.Tasks;
using Microsoft.Data.Sqlite;

namespace ATAP.Utilities.Sqlite.MigrationContract;

/// <summary>
/// Reads and checks a file's <c>MigrationTarget</c> and <c>MigrationHistory</c> (§6.3 steps 3–5, §7). All reads; it
/// never writes. Core's startup check and each BoltOn store validator call <see cref="ValidateCompleteAsync"/>; the
/// migrator uses the parts.
/// </summary>
public static class MigrationContractValidator
{
    /// <summary>
    /// Checks that both owned tables exist with exactly the contract DDL text. A file with neither has no target
    /// (<see cref="MigrationContractFailure.MissingTarget"/>); any other difference is
    /// <see cref="MigrationContractFailure.OwnedTableDdlMismatch"/>.
    /// </summary>
    public static async Task RequireOwnedTablesAsync(SqliteConnection connection, CancellationToken cancellationToken,
        SqliteTransaction? transaction = null)
    {
        ArgumentNullException.ThrowIfNull(connection);
        var history = await ReadTableSqlAsync(connection, MigrationContractDdl.HistoryTableName, transaction, cancellationToken).ConfigureAwait(false);
        var target = await ReadTableSqlAsync(connection, MigrationContractDdl.TargetTableName, transaction, cancellationToken).ConfigureAwait(false);
        if (history is null && target is null)
            throw new MigrationContractException(MigrationContractFailure.MissingTarget,
                "The file has no MigrationTarget or MigrationHistory; it was not created by the migrator.");
        if (!string.Equals(history, MigrationContractDdl.MigrationHistory, StringComparison.Ordinal))
            throw new MigrationContractException(MigrationContractFailure.OwnedTableDdlMismatch,
                "The file's MigrationHistory table is missing or differs from the contract DDL.");
        if (!string.Equals(target, MigrationContractDdl.MigrationTarget, StringComparison.Ordinal))
            throw new MigrationContractException(MigrationContractFailure.OwnedTableDdlMismatch,
                "The file's MigrationTarget table is missing or differs from the contract DDL.");
    }

    /// <summary>The single target row, or null when the table has no row. More than one row is refused.</summary>
    public static async Task<MigrationTargetRow?> ReadTargetAsync(SqliteConnection connection, CancellationToken cancellationToken,
        SqliteTransaction? transaction = null)
    {
        ArgumentNullException.ThrowIfNull(connection);
        await using var command = connection.CreateCommand();
        command.Transaction = transaction;
        command.CommandText =
            "SELECT FileRole, ComponentCode, FileName, CreatedAtUtc, CreatedByOperation FROM MigrationTarget;";
        await using var reader = await command.ExecuteReaderAsync(cancellationToken).ConfigureAwait(false);
        if (!await reader.ReadAsync(cancellationToken).ConfigureAwait(false))
            return null;
        if (!Enum.TryParse<MigrationFileRole>(reader.GetString(0), ignoreCase: false, out var role) ||
            !Enum.IsDefined(role))
            throw new MigrationContractException(MigrationContractFailure.TargetMismatch, "MigrationTarget has an unknown FileRole.");
        var row = new MigrationTargetRow(role, reader.GetString(1), reader.GetString(2), reader.GetString(3), reader.GetString(4));
        if (await reader.ReadAsync(cancellationToken).ConfigureAwait(false))
            throw new MigrationContractException(MigrationContractFailure.TargetMismatch, "MigrationTarget has more than one row.");
        return row;
    }

    /// <summary>The history rows ordered by <c>InstalledRank</c>.</summary>
    public static async Task<IReadOnlyList<MigrationHistoryRow>> ReadHistoryAsync(SqliteConnection connection,
        CancellationToken cancellationToken, SqliteTransaction? transaction = null)
    {
        ArgumentNullException.ThrowIfNull(connection);
        await using var command = connection.CreateCommand();
        command.Transaction = transaction;
        command.CommandText = """
            SELECT InstalledRank, Version, Description, Kind, ScriptName, ScriptSha256, ComponentCode, ComponentVersion,
                   SidecarPublisher, SidecarVersion, InstallerVersion, OperationId, InstalledBySid, InstalledAtUtc, ExecutionMs
            FROM MigrationHistory ORDER BY InstalledRank;
            """;
        var rows = new List<MigrationHistoryRow>();
        await using var reader = await command.ExecuteReaderAsync(cancellationToken).ConfigureAwait(false);
        while (await reader.ReadAsync(cancellationToken).ConfigureAwait(false))
        {
            rows.Add(new(reader.GetInt64(0), reader.GetString(1), reader.GetString(2),
                Enum.Parse<MigrationKind>(reader.GetString(3)), reader.GetString(4), reader.GetString(5), reader.GetString(6),
                reader.GetString(7), reader.GetString(8), reader.GetString(9), reader.GetString(10), reader.GetString(11),
                reader.GetString(12), reader.GetString(13), reader.GetInt64(14)));
        }
        return rows;
    }

    /// <summary>Refuses a target row that does not name the declared role, component and file name exactly.</summary>
    public static void RequireTarget(MigrationTargetRow? row, MigrationTargetIdentity expected)
    {
        ArgumentNullException.ThrowIfNull(expected);
        expected.Validate();
        if (row is null)
            throw new MigrationContractException(MigrationContractFailure.MissingTarget, "The file has no MigrationTarget row.");
        if (row.Role != expected.Role || !string.Equals(row.ComponentCode, expected.ComponentCode, StringComparison.Ordinal) ||
            !string.Equals(row.FileName, expected.FileName, StringComparison.Ordinal))
            throw new MigrationContractException(MigrationContractFailure.TargetMismatch,
                $"The file is {row.Role} {row.ComponentCode} {row.FileName}, not {expected.Role} {expected.ComponentCode} {expected.FileName}.");
    }

    /// <summary>
    /// §6.3 step 4: ranks must be 1…n with no gap, and each row's version, script name and hash must equal the declared
    /// migration at that position.
    /// </summary>
    public static HistoryComparison CompareHistory(IReadOnlyList<MigrationHistoryRow> history, IReadOnlyList<MigrationScript> declared)
    {
        ArgumentNullException.ThrowIfNull(history);
        ArgumentNullException.ThrowIfNull(declared);
        for (var index = 0; index < history.Count; index++)
        {
            var row = history[index];
            if (row.InstalledRank != index + 1)
                return new(HistoryComparisonOutcome.Diverged, index,
                    $"history rank {row.InstalledRank} is at position {index + 1}: the ranks have a gap");
            if (index >= declared.Count)
                continue;
            var script = declared[index];
            if (!string.Equals(row.Version, script.Version, StringComparison.Ordinal) ||
                !string.Equals(row.ScriptName, script.ScriptName, StringComparison.Ordinal) ||
                !string.Equals(row.ScriptSha256, script.Sha256, StringComparison.Ordinal))
                return new(HistoryComparisonOutcome.Diverged, index,
                    $"history rank {index + 1} is {row.ScriptName} ({row.ScriptSha256}); declared is {script.ScriptName} ({script.Sha256})");
        }

        if (history.Count > declared.Count)
            return new(HistoryComparisonOutcome.Ahead, history.Count,
                $"the file has {history.Count} migrations; only {declared.Count} are declared (a schema downgrade)");
        return history.Count == declared.Count
            ? new(HistoryComparisonOutcome.Same, history.Count, null)
            : new(HistoryComparisonOutcome.Behind, history.Count,
                $"the file is at {(history.Count == 0 ? "no migration" : declared[history.Count - 1].ScriptName)}; {declared[^1].ScriptName} is declared");
    }

    /// <summary>
    /// The read-only check for a component at startup (§7) or a store validator: the owned tables' exact DDL, the target,
    /// a history <b>equal</b> to <paramref name="declared"/>, and objects equal to the reference built from it.
    /// </summary>
    /// <param name="prepare">Passed to the reference build (for example a provisioning-binding temp table).</param>
    /// <param name="transaction">
    /// The connection's pending transaction, when the caller validates inside it (for example Core's write transaction,
    /// so the file it checks is the file it writes). Every read runs in it; the reference is built on its own connection.
    /// </param>
    public static async Task ValidateCompleteAsync(SqliteConnection connection, MigrationTargetIdentity expected,
        IReadOnlyList<MigrationScript> declared, Func<SqliteConnection, CancellationToken, Task>? prepare,
        CancellationToken cancellationToken, SqliteTransaction? transaction = null)
    {
        ArgumentNullException.ThrowIfNull(connection);
        MigrationScript.ValidateLineage(declared);
        await RequireOwnedTablesAsync(connection, cancellationToken, transaction).ConfigureAwait(false);
        RequireTarget(await ReadTargetAsync(connection, cancellationToken, transaction).ConfigureAwait(false), expected);

        var comparison = CompareHistory(await ReadHistoryAsync(connection, cancellationToken, transaction).ConfigureAwait(false), declared);
        switch (comparison.Outcome)
        {
            case HistoryComparisonOutcome.Same:
                break;
            case HistoryComparisonOutcome.Behind:
                throw new MigrationContractException(MigrationContractFailure.HistoryBehind,
                    $"{expected.FileName}: {comparison.Detail}. Run the AceOutpost Installer to upgrade it.");
            case HistoryComparisonOutcome.Ahead:
                throw new MigrationContractException(MigrationContractFailure.HistoryAhead, $"{expected.FileName}: {comparison.Detail}.");
            default:
                throw new MigrationContractException(MigrationContractFailure.HistoryDiverged, $"{expected.FileName}: {comparison.Detail}.");
        }

        var differences = SchemaObjectComparison.Compare(
            await SchemaObjectComparison.ReadAsync(connection, cancellationToken, transaction).ConfigureAwait(false),
            await SchemaObjectComparison.BuildReferenceAsync(declared, prepare, cancellationToken).ConfigureAwait(false));
        if (differences.Count > 0)
            throw new MigrationContractException(MigrationContractFailure.ObjectsDiffer,
                $"{expected.FileName}: its objects differ from the declared migrations: {string.Join("; ", differences)}.");
    }

    private static async Task<string?> ReadTableSqlAsync(SqliteConnection connection, string name, SqliteTransaction? transaction,
        CancellationToken cancellationToken)
    {
        await using var command = connection.CreateCommand();
        command.Transaction = transaction;
        command.CommandText = "SELECT sql FROM main.sqlite_schema WHERE type = 'table' AND name = $name;";
        command.Parameters.AddWithValue("$name", name);
        return await command.ExecuteScalarAsync(cancellationToken).ConfigureAwait(false) as string;
    }
}
