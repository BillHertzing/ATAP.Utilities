#if AIPROXY_SQLITE_PINNED
using System;
using System.IO;
using System.Linq;
using System.Text.RegularExpressions;
using FluentAssertions;
using Microsoft.Data.Sqlite;

namespace ATAP.Utilities.BoltOns.AIProxy.UnitTests.Sqlite;

/// <summary>
/// A private folder of temporary SQLite files under the test output directory, removed on dispose.
/// Connections are unpooled so every file is closed when its connection is disposed.
/// </summary>
internal sealed class SqliteScratch : IDisposable
{
    internal static readonly string[] CaptureTables =
    [
        "AISupervisorExchange", "AISupervisorAttempt", "AISupervisorRequest", "AISupervisorResponse",
        "AISupervisorUsage", "AISupervisorPrompt", "AISupervisorExchangeTag", "AISupervisorMetric", "AceTag",
    ];

    static SqliteScratch()
    {
        // Bind Microsoft.Data.Sqlite.Core to the SQLite3 Multiple Ciphers engine (SQLite3MC.PCLRaw.bundle).
        SQLitePCL.Batteries_V2.Init();
    }

    internal SqliteScratch()
    {
        Root = Path.Combine(AppContext.BaseDirectory, "SqliteScratch", Guid.NewGuid().ToString("N"));
        Directory.CreateDirectory(Root);
    }

    internal string Root { get; }

    internal static string Fixture(string name) => Path.Combine(AppContext.BaseDirectory, "Fixtures", name);

    internal static string V2Schema => File.ReadAllText(Fixture("AiProxy.Host.v2.schema.sql"));

    internal SqliteConnection Open(string name, bool foreignKeys = true)
    {
        if (!Regex.IsMatch(name, "^[A-Za-z0-9-]+\\.sqlite$"))
        {
            throw new ArgumentException("Only simple fixture file names are admitted.", nameof(name));
        }

        var connection = new SqliteConnection(new SqliteConnectionStringBuilder
        {
            DataSource = Path.Combine(Root, name),
            Mode = SqliteOpenMode.ReadWriteCreate,
            Pooling = false,
        }.ConnectionString);
        connection.Open();
        Exec(connection, foreignKeys ? "PRAGMA foreign_keys=ON" : "PRAGMA foreign_keys=OFF");
        return connection;
    }

    /// <summary>Creates a v1 template from the product's v1 schema script (application id and user_version 1, no objects).</summary>
    internal string CreateV1Template(string name)
    {
        using (var connection = Open(name))
        {
            Exec(connection, File.ReadAllText(Fixture("AiProxy.Host.schema.sql")));
        }

        return Path.Combine(Root, name);
    }

    /// <summary>The shipped schema scripts (schema version 3), copied to the test output from the product's templates.</summary>
    internal static string LineageScript(string name) => Path.Combine(AppContext.BaseDirectory, "templates", name);

    /// <summary>
    /// Applies the shipped scripts the way the Installer's BoltOnStoreMigrator does: each script in its own transaction,
    /// followed in that transaction by its SchemaMigrationHistory row. The real migrator lives in Ace and is tested there;
    /// this is a local copy of its rules so the product's validation can be tested here.
    /// </summary>
    internal static void ApplyLineage(SqliteConnection connection, int count = 2)
    {
        foreach (var name in new[] { "0001-Tables.sql", "0002-Seed.sql" }.Take(count))
        {
            var bytes = File.ReadAllBytes(LineageScript(name));
            using var transaction = connection.BeginTransaction(deferred: false);
            using var command = connection.CreateCommand();
            command.Transaction = transaction;
            command.CommandText = System.Text.Encoding.UTF8.GetString(bytes);
            command.ExecuteNonQuery();
            command.CommandText = "INSERT INTO SchemaMigrationHistory(ScriptName,ScriptSha256,SchemaVersion,AppliedAtUtc) VALUES($name,$digest,3,'2026-11-29T00:00:00.0000000Z')";
            command.Parameters.AddWithValue("$name", name);
            command.Parameters.AddWithValue("$digest", Convert.ToHexString(System.Security.Cryptography.SHA256.HashData(bytes)));
            command.ExecuteNonQuery();
            transaction.Commit();
        }
    }

    internal static void ApplyV2(SqliteConnection connection, bool commit)
    {
        using var transaction = connection.BeginTransaction();
        using (var command = connection.CreateCommand())
        {
            command.Transaction = transaction;
            command.CommandText = V2Schema;
            command.ExecuteNonQuery();
        }

        if (commit) transaction.Commit();
        else transaction.Rollback();
    }

    internal static void Exec(SqliteConnection connection, string sql, params (string Name, object Value)[] parameters)
    {
        using var command = connection.CreateCommand();
        command.CommandText = sql;
        foreach (var (name, value) in parameters)
        {
            command.Parameters.AddWithValue(name, value);
        }

        command.ExecuteNonQuery();
    }

    internal static object? Scalar(SqliteConnection connection, string sql)
    {
        using var command = connection.CreateCommand();
        command.CommandText = sql;
        return command.ExecuteScalar();
    }

    internal static string Hex(SqliteConnection connection, string sql) => Convert.ToHexString((byte[])Scalar(connection, sql)!);

    internal static string Counts(SqliteConnection connection) =>
        string.Join(",", CaptureTables.Select(table => Scalar(connection, $"SELECT count(*) FROM {table}")));

    /// <summary>Asserts that <paramref name="action"/> fails with SQLITE_CONSTRAINT (19) somewhere in its exception chain.</summary>
    internal static void ExpectConstraint(Action action, string label)
    {
        var error = Xunit.Record.Exception(action);
        error.Should().NotBeNull("expected a SQLite constraint failure: " + label);
        for (var cause = error; cause is not null; cause = cause.InnerException)
        {
            if (cause is SqliteException sqlite)
            {
                sqlite.SqliteErrorCode.Should().Be(19, label);
                return;
            }
        }

        throw new Xunit.Sdk.XunitException($"Expected a SqliteException for '{label}', got {error!.GetType().Name}: {error.Message}");
    }

    public void Dispose()
    {
        try
        {
            Directory.Delete(Root, recursive: true);
        }
        catch (IOException)
        {
            // A file still open is a test defect; leave it for inspection rather than masking the test result.
        }
    }
}
#endif
