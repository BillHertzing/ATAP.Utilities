using System;
using System.Collections.Generic;
using System.Linq;
using System.Threading;
using System.Threading.Tasks;
using Microsoft.Data.Sqlite;

namespace ATAP.Utilities.Sqlite.MigrationContract;

/// <summary>One <c>sqlite_schema</c> row: type, name, table name and the exact <c>sql</c> text (null for automatic indexes).</summary>
public sealed record SchemaObject(string Type, string Name, string TableName, string? Sql);

/// <summary>A difference between a file's objects and the reference.</summary>
public sealed record SchemaObjectDifference(string Type, string Name, string Kind)
{
    public override string ToString() => $"{Type} {Name}: {Kind}";
}

/// <summary>
/// The exact-text object check (§6.3 step 5, §7 item 3): a file's <c>sqlite_schema</c> rows, leaving out the
/// migrator's own tables (and their indexes) and <c>sqlite_%</c> names, must equal those of a reference built by
/// applying the same declared migrations to an in-memory database. No normalisation: whitespace, case and comments
/// count.
/// </summary>
public static class SchemaObjectComparison
{
    /// <summary>The comparable objects of the open database, ordered by type then name (ordinal).</summary>
    /// <param name="transaction">The connection's pending transaction, when the caller reads inside it.</param>
    public static async Task<IReadOnlyList<SchemaObject>> ReadAsync(SqliteConnection connection, CancellationToken cancellationToken,
        SqliteTransaction? transaction = null)
    {
        ArgumentNullException.ThrowIfNull(connection);
        await using var command = connection.CreateCommand();
        command.Transaction = transaction;
        command.CommandText = "SELECT type, name, tbl_name, sql FROM main.sqlite_schema;";
        var objects = new List<SchemaObject>();
        await using var reader = await command.ExecuteReaderAsync(cancellationToken).ConfigureAwait(false);
        while (await reader.ReadAsync(cancellationToken).ConfigureAwait(false))
        {
            var item = new SchemaObject(reader.GetString(0), reader.GetString(1), reader.GetString(2),
                reader.IsDBNull(3) ? null : reader.GetString(3));
            if (item.Name.StartsWith("sqlite_", StringComparison.OrdinalIgnoreCase) ||
                MigrationContractDdl.IsOwnedTable(item.Name) || MigrationContractDdl.IsOwnedTable(item.TableName))
                continue;
            objects.Add(item);
        }
        return objects.OrderBy(o => o.Type, StringComparer.Ordinal).ThenBy(o => o.Name, StringComparer.Ordinal).ToArray();
    }

    /// <summary>
    /// Builds the reference: applies <paramref name="scripts"/> in order to a private in-memory database, without the
    /// migrator's tables, each script in its own transaction, then reads its objects.
    /// </summary>
    /// <param name="prepare">
    /// Optional; runs once on the in-memory connection before the scripts, for example to create a BoltOn's
    /// provisioning-binding temp table, which a seed reads. Temp objects are not compared.
    /// </param>
    public static async Task<IReadOnlyList<SchemaObject>> BuildReferenceAsync(IReadOnlyList<MigrationScript> scripts,
        Func<SqliteConnection, CancellationToken, Task>? prepare, CancellationToken cancellationToken)
    {
        ArgumentNullException.ThrowIfNull(scripts);
        await using var connection = new SqliteConnection(new SqliteConnectionStringBuilder
        {
            DataSource = ":memory:", Mode = SqliteOpenMode.Memory, Cache = SqliteCacheMode.Private, Pooling = false,
            ForeignKeys = true,
        }.ToString());
        await connection.OpenAsync(cancellationToken).ConfigureAwait(false);
        if (prepare is not null)
            await prepare(connection, cancellationToken).ConfigureAwait(false);
        foreach (var script in scripts)
        {
            await MigrationScriptRunner.ExecuteInTransactionAsync(connection, script, afterScript: null, cancellationToken)
                .ConfigureAwait(false);
        }
        return await ReadAsync(connection, cancellationToken).ConfigureAwait(false);
    }

    /// <summary>Every difference, exact text; empty when equal.</summary>
    public static IReadOnlyList<SchemaObjectDifference> Compare(IReadOnlyList<SchemaObject> actual, IReadOnlyList<SchemaObject> reference)
    {
        ArgumentNullException.ThrowIfNull(actual);
        ArgumentNullException.ThrowIfNull(reference);
        static string Key(SchemaObject o) => o.Type + "\u0000" + o.Name;
        var expected = reference.ToDictionary(Key, StringComparer.Ordinal);
        var found = actual.ToDictionary(Key, StringComparer.Ordinal);
        var differences = new List<SchemaObjectDifference>();
        foreach (var item in reference)
        {
            if (!found.TryGetValue(Key(item), out var other))
                differences.Add(new(item.Type, item.Name, "missing"));
            else if (!string.Equals(other.TableName, item.TableName, StringComparison.Ordinal) ||
                     !string.Equals(other.Sql, item.Sql, StringComparison.Ordinal))
                differences.Add(new(item.Type, item.Name, "text differs"));
        }
        foreach (var item in actual.Where(item => !expected.ContainsKey(Key(item))))
            differences.Add(new(item.Type, item.Name, "not declared"));
        return differences;
    }
}
