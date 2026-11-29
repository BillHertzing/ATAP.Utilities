using System;
using System.Collections.Generic;
using System.Data.Common;
using System.IO;
using System.Threading;
using System.Threading.Tasks;

namespace ATAP.Utilities.BoltOns.AIProxy;

/// <summary>
/// The private store's migrator-managed schema (Option A, Bill 2026-11-29). The Installer's BoltOnStoreMigrator applies
/// <c>templates/0001-Tables.sql</c> then <c>templates/0002-Seed.sql</c> and records each in SchemaMigrationHistory with
/// the SHA-256 the release manifest pins. The BoltOn only verifies the result; it never creates or upgrades the file.
/// </summary>
internal static class AiProxyStoreSchema
{
    internal const long ApplicationId = 0x41545058;
    internal const long SchemaVersion = 3;

    /// <summary>The shipped scripts in run order (their names also sort in run order, as the migrator reads them).</summary>
    internal static readonly IReadOnlyList<(string Name, string Sha256)> Scripts =
    [
        ("0001-Tables.sql", "2A03FA5171902E48819A09F461C6C7083756E29F5D650BAA19DAF91642F90CA4"),
        ("0002-Seed.sql", "41D4D8C97276ECE7CA42E650DC694BDB8865BC4AC15D59E47B84668B54549EBF"),
    ];

    /// <summary>
    /// Checks integrity, identity, schema version, foreign keys and that the history names exactly the shipped scripts.
    /// Messages carry no file content.
    /// </summary>
    internal static async Task ValidateAsync(DbConnection connection, CancellationToken cancellationToken)
    {
        await using var command = connection.CreateCommand();
        if (await ScalarAsync(command, "PRAGMA main.integrity_check(1)", cancellationToken) is not string status ||
            !string.Equals(status, "ok", StringComparison.Ordinal))
        {
            throw new InvalidDataException("The private AI Proxy SQLite store failed its integrity check.");
        }

        if (await ScalarAsync(command, "PRAGMA main.application_id", cancellationToken) is not ApplicationId ||
            await ScalarAsync(command, "PRAGMA main.user_version", cancellationToken) is not SchemaVersion)
        {
            throw new InvalidDataException("The private AI Proxy SQLite store has an unexpected identity or schema version.");
        }

        if (await ScalarAsync(command, "PRAGMA foreign_keys", cancellationToken) is not 1L)
        {
            throw new InvalidDataException("The private AI Proxy SQLite store must be opened with foreign keys enabled.");
        }

        var recorded = new List<(string, string)>();
        command.CommandText = "SELECT ScriptName, ScriptSha256 FROM main.SchemaMigrationHistory ORDER BY ScriptName";
        try
        {
            await using var reader = await command.ExecuteReaderAsync(cancellationToken).ConfigureAwait(false);
            while (await reader.ReadAsync(cancellationToken).ConfigureAwait(false))
            {
                recorded.Add((reader.GetString(0), reader.GetString(1)));
            }
        }
        catch (DbException exception)
        {
            throw new InvalidDataException("The private AI Proxy SQLite store has no readable schema history.", exception);
        }

        if (recorded.Count != Scripts.Count)
        {
            throw new InvalidDataException("The private AI Proxy SQLite store's schema history differs from this release.");
        }

        for (var index = 0; index < Scripts.Count; index++)
        {
            if (recorded[index] != Scripts[index])
            {
                throw new InvalidDataException("The private AI Proxy SQLite store's schema history differs from this release.");
            }
        }
    }

    private static Task<object?> ScalarAsync(DbCommand command, string sql, CancellationToken cancellationToken)
    {
        command.CommandText = sql;
        return command.ExecuteScalarAsync(cancellationToken);
    }
}
