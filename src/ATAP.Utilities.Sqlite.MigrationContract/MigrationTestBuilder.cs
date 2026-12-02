using System;
using System.Collections.Generic;
using System.Globalization;
using System.IO;
using System.Threading;
using System.Threading.Tasks;
using Microsoft.Data.Sqlite;

namespace ATAP.Utilities.Sqlite.MigrationContract;

/// <summary>Options for <see cref="MigrationTestBuilder.CreateAsync"/>.</summary>
public sealed record MigrationTestBuilderOptions
{
    /// <summary>The journal mode to set once, before the first transaction. Null: WAL for the Core host file, else DELETE.</summary>
    public string? JournalMode { get; init; }

    /// <summary>The clock for <c>CreatedAtUtc</c> and <c>InstalledAtUtc</c>.</summary>
    public TimeProvider Clock { get; init; } = TimeProvider.System;

    /// <summary>Runs once on the connection before the first transaction, for example to create a provisioning-binding temp table.</summary>
    public Func<SqliteConnection, CancellationToken, Task>? Prepare { get; init; }
}

/// <summary>
/// Creates a new SQLite file exactly as the migrator does (§6.5 steps 1 and 3–7), without the Windows ACL step, so
/// component tests (C-03, B-02 to B-04, U-05c) can build real files. It is the reference for the migrator's create:
/// <list type="number">
/// <item>reserve the name with <c>CreateNew</c> (an existing file is refused, never reused);</item>
/// <item>set the journal mode once;</item>
/// <item>first transaction: create <c>MigrationHistory</c> and <c>MigrationTarget</c>, insert the target row, apply
/// <c>V0001</c> and insert its history row;</item>
/// <item>each later migration in its own transaction with its history row;</item>
/// <item>post-checks: <c>integrity_check</c>, <c>foreign_key_check</c>, history equal to the declared list, objects
/// equal to the reference;</item>
/// <item>on any failure, delete the new file and its companions: the only case where a file is deleted.</item>
/// </list>
/// Every script is linted first.
/// </summary>
public static class MigrationTestBuilder
{
    public static async Task CreateAsync(string path, MigrationTargetIdentity target, IReadOnlyList<MigrationScript> scripts,
        MigrationProvenance provenance, MigrationTestBuilderOptions? options = null, CancellationToken cancellationToken = default)
    {
        ArgumentException.ThrowIfNullOrWhiteSpace(path);
        ArgumentNullException.ThrowIfNull(target);
        ArgumentNullException.ThrowIfNull(provenance);
        options ??= new();
        target.Validate();
        provenance.Validate();
        MigrationScript.ValidateLineage(scripts);
        foreach (var script in scripts)
            MigrationLint.Require(script);
        var journalMode = options.JournalMode ?? (target.Role == MigrationFileRole.CoreHost ? "WAL" : "DELETE");
        if (journalMode is not ("WAL" or "DELETE" or "TRUNCATE" or "PERSIST"))
            throw new MigrationContractException(MigrationContractFailure.InvalidDeclaration, $"Journal mode {journalMode} is not allowed.");

        try
        {
            using (new FileStream(path, FileMode.CreateNew, FileAccess.ReadWrite, FileShare.None))
            {
            }
        }
        catch (IOException) when (File.Exists(path))
        {
            throw new MigrationContractException(MigrationContractFailure.FileExists, $"{path} already exists; a create never reuses a file.");
        }

        try
        {
            await using var connection = new SqliteConnection(new SqliteConnectionStringBuilder
            {
                DataSource = path, Mode = SqliteOpenMode.ReadWrite, Cache = SqliteCacheMode.Private, Pooling = false,
                ForeignKeys = true, DefaultTimeout = 5,
            }.ToString());
            await connection.OpenAsync(cancellationToken).ConfigureAwait(false);
            await ExecuteAsync(connection, null, $"PRAGMA journal_mode = {journalMode};", cancellationToken).ConfigureAwait(false);
            if (options.Prepare is not null)
                await options.Prepare(connection, cancellationToken).ConfigureAwait(false);

            for (var index = 0; index < scripts.Count; index++)
            {
                var script = scripts[index];
                var rank = index + 1;
                Func<SqliteTransaction, CancellationToken, Task>? before = index > 0 ? null : async (transaction, token) =>
                {
                    await ExecuteAsync(connection, transaction, MigrationContractDdl.MigrationHistory + ";", token).ConfigureAwait(false);
                    await ExecuteAsync(connection, transaction, MigrationContractDdl.MigrationTarget + ";", token).ConfigureAwait(false);
                    await using var insert = connection.CreateCommand();
                    insert.Transaction = transaction;
                    insert.CommandText = """
                        INSERT INTO MigrationTarget (TargetKey, FileRole, ComponentCode, FileName, CreatedAtUtc, CreatedByOperation)
                        VALUES (1, $role, $component, $file, $at, $operation);
                        """;
                    insert.Parameters.AddWithValue("$role", target.Role.ToString());
                    insert.Parameters.AddWithValue("$component", target.ComponentCode);
                    insert.Parameters.AddWithValue("$file", target.FileName);
                    insert.Parameters.AddWithValue("$at", Now(options.Clock));
                    insert.Parameters.AddWithValue("$operation", provenance.OperationId);
                    await insert.ExecuteNonQueryAsync(token).ConfigureAwait(false);
                };
                await MigrationScriptRunner.ExecuteInTransactionAsync(connection, script,
                    (transaction, elapsed, token) => InsertHistoryAsync(connection, transaction, rank, script, target, provenance,
                        options.Clock, elapsed, token),
                    cancellationToken, before).ConfigureAwait(false);
            }

            await PostCheckAsync(connection, target, scripts, options.Prepare, cancellationToken).ConfigureAwait(false);
            if (journalMode == "WAL")
                await ExecuteAsync(connection, null, "PRAGMA wal_checkpoint(TRUNCATE);", cancellationToken).ConfigureAwait(false);
        }
        catch
        {
            DeleteWithCompanions(path);
            throw;
        }
    }

    private static async Task PostCheckAsync(SqliteConnection connection, MigrationTargetIdentity target,
        IReadOnlyList<MigrationScript> scripts, Func<SqliteConnection, CancellationToken, Task>? prepare, CancellationToken token)
    {
        await using (var integrity = connection.CreateCommand())
        {
            integrity.CommandText = "PRAGMA integrity_check;";
            if (await integrity.ExecuteScalarAsync(token).ConfigureAwait(false) as string != "ok")
                throw new MigrationContractException(MigrationContractFailure.IntegrityCheckFailed, "integrity_check did not return ok.");
        }
        await using (var foreignKeys = connection.CreateCommand())
        {
            foreignKeys.CommandText = "PRAGMA foreign_key_check;";
            await using var rows = await foreignKeys.ExecuteReaderAsync(token).ConfigureAwait(false);
            if (await rows.ReadAsync(token).ConfigureAwait(false))
                throw new MigrationContractException(MigrationContractFailure.ForeignKeyViolation,
                    $"foreign_key_check reports table {rows.GetString(0)}.");
        }
        await MigrationContractValidator.ValidateCompleteAsync(connection, target, scripts, prepare, token).ConfigureAwait(false);
    }

    private static async Task InsertHistoryAsync(SqliteConnection connection, SqliteTransaction transaction, int rank,
        MigrationScript script, MigrationTargetIdentity target, MigrationProvenance provenance, TimeProvider clock, long elapsed,
        CancellationToken token)
    {
        await using var insert = connection.CreateCommand();
        insert.Transaction = transaction;
        insert.CommandText = """
            INSERT INTO MigrationHistory (InstalledRank, Version, Description, Kind, ScriptName, ScriptSha256, ComponentCode,
                ComponentVersion, SidecarPublisher, SidecarVersion, InstallerVersion, OperationId, InstalledBySid, InstalledAtUtc,
                ExecutionMs)
            VALUES ($rank, $version, $description, $kind, $script, $sha, $component, $componentVersion, $publisher,
                $sidecarVersion, $installerVersion, $operation, $sid, $at, $ms);
            """;
        insert.Parameters.AddWithValue("$rank", rank);
        insert.Parameters.AddWithValue("$version", script.Version);
        insert.Parameters.AddWithValue("$description", script.Description);
        insert.Parameters.AddWithValue("$kind", script.Kind.ToString());
        insert.Parameters.AddWithValue("$script", script.ScriptName);
        insert.Parameters.AddWithValue("$sha", script.Sha256);
        insert.Parameters.AddWithValue("$component", target.ComponentCode);
        insert.Parameters.AddWithValue("$componentVersion", provenance.ComponentVersion);
        insert.Parameters.AddWithValue("$publisher", provenance.SidecarPublisher);
        insert.Parameters.AddWithValue("$sidecarVersion", provenance.SidecarVersion);
        insert.Parameters.AddWithValue("$installerVersion", provenance.InstallerVersion);
        insert.Parameters.AddWithValue("$operation", provenance.OperationId);
        insert.Parameters.AddWithValue("$sid", provenance.InstalledBySid);
        insert.Parameters.AddWithValue("$at", Now(clock));
        insert.Parameters.AddWithValue("$ms", elapsed);
        await insert.ExecuteNonQueryAsync(token).ConfigureAwait(false);
    }

    private static async Task ExecuteAsync(SqliteConnection connection, SqliteTransaction? transaction, string text, CancellationToken token)
    {
        await using var command = connection.CreateCommand();
        command.Transaction = transaction;
        command.CommandText = text;
        await command.ExecuteNonQueryAsync(token).ConfigureAwait(false);
    }

    private static string Now(TimeProvider clock) =>
        clock.GetUtcNow().UtcDateTime.ToString(MigrationContractDdl.InstantFormat, CultureInfo.InvariantCulture);

    private static void DeleteWithCompanions(string path)
    {
        SqliteConnection.ClearAllPools();
        foreach (var file in new[] { path, path + "-wal", path + "-shm", path + "-journal" })
        {
            try
            {
                File.Delete(file);
            }
            catch (Exception error) when (error is IOException or UnauthorizedAccessException)
            {
                // Best effort; the caller's failure is the one reported.
            }
        }
    }
}
