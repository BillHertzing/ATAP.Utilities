using System;
using System.Diagnostics;
using System.Threading;
using System.Threading.Tasks;
using Microsoft.Data.Sqlite;

namespace ATAP.Utilities.Sqlite.MigrationContract;

/// <summary>
/// The per-script transaction rule (§6.3 step 7, invariant I6): each script and its history row commit together, or
/// not at all. With <see cref="MigrationScript.ForeignKeysOff"/>, foreign keys are turned off before the transaction
/// (SQLite ignores the pragma inside one), checked with <c>foreign_key_check</c> before commit, and turned back on.
/// The Installer's migrator (U-05) applies each missing migration through this, with its history-row insert as
/// <c>afterScript</c>; the test builder and the reference build use it too, so all three share one rule.
/// </summary>
public static class MigrationScriptRunner
{
    /// <param name="beforeScript">Runs inside the transaction before the script (the create's owned tables and target row).</param>
    /// <param name="afterScript">Runs inside the transaction after the script, with its elapsed milliseconds (the history row).</param>
    public static async Task ExecuteInTransactionAsync(SqliteConnection connection, MigrationScript script,
        Func<SqliteTransaction, long, CancellationToken, Task>? afterScript, CancellationToken cancellationToken,
        Func<SqliteTransaction, CancellationToken, Task>? beforeScript = null)
    {
        if (script.ForeignKeysOff)
            await PragmaAsync(connection, "PRAGMA foreign_keys = OFF;", cancellationToken).ConfigureAwait(false);
        try
        {
            // Not deferred: BEGIN IMMEDIATE.
            await using var transaction = connection.BeginTransaction(deferred: false);
            try
            {
                if (beforeScript is not null)
                    await beforeScript(transaction, cancellationToken).ConfigureAwait(false);

                var watch = Stopwatch.StartNew();
                await using (var command = connection.CreateCommand())
                {
                    command.Transaction = transaction;
                    command.CommandText = script.Text;
                    // Step through every statement, so a later statement's error always surfaces here. With
                    // ExecuteNonQueryAsync at this point, the contract test with a failing second statement saw no
                    // error (twice, 2026-12-01; the cause was not found), which would commit half a script.
                    await using var reader = await command.ExecuteReaderAsync(cancellationToken).ConfigureAwait(false);
                    while (await reader.NextResultAsync(cancellationToken).ConfigureAwait(false))
                    {
                    }
                }
                watch.Stop();

                if (script.ForeignKeysOff)
                {
                    await using var check = connection.CreateCommand();
                    check.Transaction = transaction;
                    check.CommandText = "PRAGMA foreign_key_check;";
                    await using var rows = await check.ExecuteReaderAsync(cancellationToken).ConfigureAwait(false);
                    if (await rows.ReadAsync(cancellationToken).ConfigureAwait(false))
                        throw new MigrationContractException(MigrationContractFailure.ForeignKeyViolation,
                            $"{script.ScriptName} leaves a foreign key violation in table {rows.GetString(0)}.");
                }

                if (afterScript is not null)
                    await afterScript(transaction, watch.ElapsedMilliseconds, cancellationToken).ConfigureAwait(false);
                await transaction.CommitAsync(cancellationToken).ConfigureAwait(false);
            }
            catch (SqliteException error)
            {
                await RollbackQuietlyAsync(transaction).ConfigureAwait(false);
                throw new MigrationContractException(MigrationContractFailure.ScriptFailed,
                    $"{script.ScriptName} failed: {error.Message}");
            }
            catch
            {
                await RollbackQuietlyAsync(transaction).ConfigureAwait(false);
                throw;
            }
        }
        finally
        {
            if (script.ForeignKeysOff)
                await PragmaAsync(connection, "PRAGMA foreign_keys = ON;", CancellationToken.None).ConfigureAwait(false);
        }
    }

    private static async Task PragmaAsync(SqliteConnection connection, string text, CancellationToken cancellationToken)
    {
        await using var command = connection.CreateCommand();
        command.CommandText = text;
        await command.ExecuteNonQueryAsync(cancellationToken).ConfigureAwait(false);
    }

    private static async Task RollbackQuietlyAsync(SqliteTransaction transaction)
    {
        try
        {
            await transaction.RollbackAsync(CancellationToken.None).ConfigureAwait(false);
        }
        catch (Exception error) when (error is SqliteException or InvalidOperationException)
        {
            // SQLite may already have rolled the transaction back on the error; the file is at the previous prefix.
        }
    }
}
