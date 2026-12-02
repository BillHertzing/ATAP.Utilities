using System;
using System.Collections.Generic;
using System.IO;
using System.Text;
using System.Threading.Tasks;
using ATAP.Utilities.Sqlite.MigrationContract;
using Microsoft.Data.Sqlite;

namespace ATAP.Utilities.Sqlite.MigrationContract.UnitTests;

/// <summary>Temporary SQLite files under the test output (the artifacts path), removed on dispose; unpooled connections.</summary>
internal sealed class SqliteScratch : IDisposable
{
    internal static readonly MigrationTargetIdentity CoreTarget =
        new(MigrationFileRole.CoreHost, "atap-foundation.aceoutpost-core", "AceOutpost.Host.sqlite");

    internal static readonly MigrationProvenance Provenance =
        new("0.1.28", "atap-foundation", "0.1.0", "0.1.30", "00000000-0000-4000-8000-000000000001", "S-1-5-21-1-2-3-1001");

    internal const string V0001Text = """
        CREATE TABLE Parent (
          Id INTEGER NOT NULL PRIMARY KEY,
          Category TEXT NOT NULL CHECK (Category IN ('Release', 'Draft'))  -- 'BEGIN' and 'COMMIT' in a literal pass
        ) STRICT;
        CREATE TABLE Child (Id INTEGER NOT NULL PRIMARY KEY, ParentId INTEGER NOT NULL REFERENCES Parent (Id)) STRICT;
        CREATE INDEX IX_Child_ParentId ON Child (ParentId);
        CREATE TRIGGER TR_Parent_NoDraftDelete BEFORE DELETE ON Parent
        BEGIN
          SELECT CASE WHEN OLD.Category = 'Draft' THEN RAISE(ABORT, 'drafts stay') END;
        END;
        """;

    internal const string V0002Text = "INSERT INTO Parent (Id, Category) VALUES (1, 'Release');\nINSERT INTO Child (Id, ParentId) VALUES (10, 1);\n";

    internal const string V0003Text = "ALTER TABLE Parent ADD COLUMN Note TEXT NULL;\n";

    static SqliteScratch()
    {
        // Bind Microsoft.Data.Sqlite.Core to the SQLite3 Multiple Ciphers engine (SQLite3MC.PCLRaw.bundle).
        SQLitePCL.Batteries_V2.Init();
    }

    internal SqliteScratch()
    {
        // Short names: the build output folder is already deep, and SQLite's Windows VFS can't open a path over 260
        // characters (it fails with error 14).
        Root = Path.Combine(AppContext.BaseDirectory, "Scratch", Guid.NewGuid().ToString("N")[..8]);
        Directory.CreateDirectory(Root);
    }

    internal string Root { get; }

    internal string NewPath(string name = "AceOutpost.Host.sqlite") => Path.Combine(Root, Guid.NewGuid().ToString("N")[..8], name);

    internal static MigrationScript Script(string name, string text, MigrationKind kind = MigrationKind.Schema, bool foreignKeysOff = false) =>
        MigrationScript.Create(name, kind, Encoding.UTF8.GetBytes(text), foreignKeysOff);

    internal static IReadOnlyList<MigrationScript> Lineage(int count) => new[]
    {
        Script("V0001__Demo_Tables.sql", V0001Text),
        Script("V0002__Demo_Seed.sql", V0002Text, MigrationKind.Seed),
        Script("V0003__Demo_Note.sql", V0003Text),
    }[..count];

    internal async Task<string> CreateAsync(int count, MigrationTestBuilderOptions? options = null)
    {
        var path = NewPath();
        Directory.CreateDirectory(Path.GetDirectoryName(path)!);
        await MigrationTestBuilder.CreateAsync(path, CoreTarget, Lineage(count), Provenance, options);
        return path;
    }

    internal static SqliteConnection Open(string path, SqliteOpenMode mode = SqliteOpenMode.ReadWrite)
    {
        var connection = new SqliteConnection(new SqliteConnectionStringBuilder
        {
            DataSource = path, Mode = mode, Pooling = false, ForeignKeys = true,
        }.ToString());
        connection.Open();
        return connection;
    }

    internal static object? Scalar(SqliteConnection connection, string sql)
    {
        using var command = connection.CreateCommand();
        command.CommandText = sql;
        return command.ExecuteScalar();
    }

    internal static void Execute(SqliteConnection connection, string sql)
    {
        using var command = connection.CreateCommand();
        command.CommandText = sql;
        command.ExecuteNonQuery();
    }

    public void Dispose()
    {
        SqliteConnection.ClearAllPools();
        try
        {
            Directory.Delete(Root, recursive: true);
        }
        catch (IOException)
        {
        }
    }
}
