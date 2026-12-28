using System;
using System.IO;
using System.Linq;
using System.Text.RegularExpressions;
using System.Threading;
using System.Threading.Tasks;
using ATAP.Utilities.Sqlite.MigrationContract;
using FluentAssertions;
using Microsoft.Data.Sqlite;
using Xunit;

namespace ATAP.Utilities.Sqlite.MigrationContract.UnitTests;

// The test builder (§6.5), the per-script transaction rule (§6.3 step 7, I6), the validator (§6.3 steps 3–5, §7) and the
// exact-text object check, against real SQLite files.
public sealed class BuilderAndValidatorTests : IDisposable
{
    private readonly SqliteScratch _scratch = new();

    public void Dispose() => _scratch.Dispose();

    [Fact]
    public async Task Create_BuildsTheFileAsTheMigratorDoes()
    {
        var path = await _scratch.CreateAsync(3);
        File.Exists(path + "-wal").Should().BeFalse("the create ends with a TRUNCATE checkpoint and close");

        using var connection = SqliteScratch.Open(path, SqliteOpenMode.ReadOnly);
        SqliteScratch.Scalar(connection, "PRAGMA journal_mode;").Should().Be("wal");

        // The owned tables hold exactly the contract text.
        SqliteScratch.Scalar(connection, "SELECT sql FROM sqlite_schema WHERE name = 'MigrationHistory';").Should().Be(MigrationContractDdl.MigrationHistory);
        SqliteScratch.Scalar(connection, "SELECT sql FROM sqlite_schema WHERE name = 'MigrationTarget';").Should().Be(MigrationContractDdl.MigrationTarget);

        var target = await MigrationContractValidator.ReadTargetAsync(connection, CancellationToken.None);
        target!.Identity.Should().Be(SqliteScratch.CoreTarget);
        target.CreatedByOperation.Should().Be(SqliteScratch.Provenance.OperationId);
        target.CreatedAtUtc.Should().MatchRegex(@"\A\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}\.\d{7}Z\z");

        var history = await MigrationContractValidator.ReadHistoryAsync(connection, CancellationToken.None);
        history.Select(h => (h.InstalledRank, h.ScriptName, h.Kind)).Should().Equal(
            (1L, "V0001__Demo_Tables.sql", MigrationKind.Schema), (2L, "V0002__Demo_Seed.sql", MigrationKind.Seed),
            (3L, "V0003__Demo_Note.sql", MigrationKind.Schema));
        history.Select(h => h.ScriptSha256).Should().Equal(SqliteScratch.Lineage(3).Select(s => s.Sha256));
        history.Should().OnlyContain(h => h.InstalledBySid == "S-1-5-21-1-2-3-1001" && h.ComponentCode == SqliteScratch.CoreTarget.ComponentCode &&
                                          h.InstallerVersion == "0.1.30" && h.ExecutionMs >= 0 && h.InstalledAtUtc.Length == 28);
        SqliteScratch.Scalar(connection, "SELECT COUNT(*) FROM Child;").Should().Be(1L);

        await MigrationContractValidator.ValidateCompleteAsync(connection, SqliteScratch.CoreTarget, SqliteScratch.Lineage(3), null, CancellationToken.None);
    }

    [Fact]
    public async Task Create_ForAStore_DefaultsToDeleteJournalAndRefusesAnExistingFile()
    {
        var store = new MigrationTargetIdentity(MigrationFileRole.BoltOnStore, "atap-consulting.coordinator-communications", "privateData.file");
        var path = _scratch.NewPath("privateData.file");
        Directory.CreateDirectory(Path.GetDirectoryName(path)!);
        await MigrationTestBuilder.CreateAsync(path, store, SqliteScratch.Lineage(1), SqliteScratch.Provenance);
        using (var connection = SqliteScratch.Open(path, SqliteOpenMode.ReadOnly))
            SqliteScratch.Scalar(connection, "PRAGMA journal_mode;").Should().Be("delete");

        var bytes = File.ReadAllBytes(path);
        var again = () => MigrationTestBuilder.CreateAsync(path, store, SqliteScratch.Lineage(1), SqliteScratch.Provenance);
        (await again.Should().ThrowAsync<MigrationContractException>()).Which.Failure.Should().Be(MigrationContractFailure.FileExists);
        File.ReadAllBytes(path).Should().Equal(bytes, "an existing file is never reused or changed");
    }

    [Fact]
    public async Task Create_LintsEveryScriptBeforeTheFileExists()
    {
        var path = _scratch.NewPath();
        var scripts = new[] { SqliteScratch.Lineage(1)[0], SqliteScratch.Script("V0002__Bad.sql", "PRAGMA user_version = 2;") };
        var act = () => MigrationTestBuilder.CreateAsync(path, SqliteScratch.CoreTarget, scripts, SqliteScratch.Provenance);
        (await act.Should().ThrowAsync<MigrationContractException>()).Which.Failure.Should().Be(MigrationContractFailure.LintViolation);
        File.Exists(path).Should().BeFalse();
    }

    [Fact]
    public async Task Create_FailingScript_DeletesTheNewFileAndCompanions()
    {
        var path = _scratch.NewPath();
        Directory.CreateDirectory(Path.GetDirectoryName(path)!);
        var scripts = new[] { SqliteScratch.Lineage(1)[0], SqliteScratch.Script("V0002__Broken.sql", "INSERT INTO Missing VALUES (1);") };
        var act = () => MigrationTestBuilder.CreateAsync(path, SqliteScratch.CoreTarget, scripts, SqliteScratch.Provenance);
        var error = (await act.Should().ThrowAsync<MigrationContractException>()).Which;
        error.Failure.Should().Be(MigrationContractFailure.ScriptFailed);
        error.Message.Should().Contain("V0002__Broken.sql");
        Directory.GetFiles(Path.GetDirectoryName(path)!).Should().BeEmpty();
    }

    // The per-script transaction rule: a failing script k leaves the file at prefix k-1, with rows 1…k-1, and nothing
    // of script k, even when its first statement succeeded.
    [Fact]
    public async Task PerScriptTransaction_FailureLeavesThePreviousPrefixIntact()
    {
        var path = await _scratch.CreateAsync(2);
        var bad = SqliteScratch.Script("V0003__Half.sql", "ALTER TABLE Parent ADD COLUMN Note TEXT NULL;\nINSERT INTO Missing VALUES (1);");
        using var connection = SqliteScratch.Open(path);
        var before = await SchemaObjectComparison.ReadAsync(connection, CancellationToken.None);

        var act = () => MigrationScriptRunner.ExecuteInTransactionAsync(connection, bad,
            (transaction, _, _) => Task.CompletedTask, CancellationToken.None);
        (await act.Should().ThrowAsync<MigrationContractException>()).Which.Failure.Should().Be(MigrationContractFailure.ScriptFailed);

        (await SchemaObjectComparison.ReadAsync(connection, CancellationToken.None)).Should().BeEquivalentTo(before);
        (await MigrationContractValidator.ReadHistoryAsync(connection, CancellationToken.None)).Should().HaveCount(2);
        var check = MigrationContractValidator.CompareHistory(
            await MigrationContractValidator.ReadHistoryAsync(connection, CancellationToken.None), [.. SqliteScratch.Lineage(2), bad]);
        check.Outcome.Should().Be(HistoryComparisonOutcome.Behind);
        check.Applied.Should().Be(2);
    }

    [Fact]
    public async Task ForeignKeysOff_RebuildWorks_AndABrokenKeyIsRefusedBeforeCommit()
    {
        const string rebuild = """
            CREATE TABLE Parent_New (Id INTEGER NOT NULL PRIMARY KEY, Category TEXT NOT NULL, Extra TEXT NULL) STRICT;
            INSERT INTO Parent_New (Id, Category) SELECT Id, Category FROM Parent;
            DROP TABLE Parent;
            ALTER TABLE Parent_New RENAME TO Parent;
            """;
        var path = _scratch.NewPath();
        Directory.CreateDirectory(Path.GetDirectoryName(path)!);
        var scripts = new[] { SqliteScratch.Lineage(2)[0], SqliteScratch.Lineage(2)[1],
            SqliteScratch.Script("V0003__Rebuild_Parent.sql", rebuild, foreignKeysOff: true) };
        await MigrationTestBuilder.CreateAsync(path, SqliteScratch.CoreTarget, scripts, SqliteScratch.Provenance);
        using (var connection = SqliteScratch.Open(path))
        {
            SqliteScratch.Scalar(connection, "PRAGMA foreign_keys;").Should().Be(1L);
            SqliteScratch.Scalar(connection, "SELECT COUNT(*) FROM Child;").Should().Be(1L);

            var orphan = SqliteScratch.Script("V0004__Orphan.sql", "DELETE FROM Parent;", foreignKeysOff: true);
            var act = () => MigrationScriptRunner.ExecuteInTransactionAsync(connection, orphan, null, CancellationToken.None);
            (await act.Should().ThrowAsync<MigrationContractException>()).Which.Failure.Should().Be(MigrationContractFailure.ForeignKeyViolation);
            SqliteScratch.Scalar(connection, "SELECT COUNT(*) FROM Parent;").Should().Be(1L, "the violating script was rolled back");
            SqliteScratch.Scalar(connection, "PRAGMA foreign_keys;").Should().Be(1L, "foreign keys are turned back on");
        }
    }

    // A seed that reads a provisioning-binding temp table: Prepare creates it for the file and for the reference.
    [Fact]
    public async Task Prepare_SuppliesAProvisioningTempTable()
    {
        static async Task Binding(SqliteConnection connection, CancellationToken token)
        {
            await using var command = connection.CreateCommand();
            command.CommandText = "CREATE TEMP TABLE ProvisioningBinding (Value TEXT NOT NULL); INSERT INTO ProvisioningBinding VALUES ('bound');";
            await command.ExecuteNonQueryAsync(token);
        }
        var scripts = new[]
        {
            SqliteScratch.Script("V0001__Store_Tables.sql", "CREATE TABLE StoreIdentity (Value TEXT NOT NULL) STRICT;"),
            SqliteScratch.Script("V0002__Store_Seed.sql", "INSERT INTO StoreIdentity (Value) SELECT Value FROM temp.ProvisioningBinding;", MigrationKind.Seed),
        };
        var path = _scratch.NewPath();
        Directory.CreateDirectory(Path.GetDirectoryName(path)!);
        await MigrationTestBuilder.CreateAsync(path, SqliteScratch.CoreTarget, scripts, SqliteScratch.Provenance,
            new MigrationTestBuilderOptions { Prepare = Binding });
        using var connection = SqliteScratch.Open(path, SqliteOpenMode.ReadOnly);
        SqliteScratch.Scalar(connection, "SELECT Value FROM StoreIdentity;").Should().Be("bound");
    }

    [Fact]
    public void CompareHistory_CoversEveryOutcome()
    {
        var declared = SqliteScratch.Lineage(3);
        MigrationHistoryRow Row(int rank, MigrationScript s, string? sha = null) =>
            new(rank, s.Version, s.Description, s.Kind, s.ScriptName, sha ?? s.Sha256, "c", "v", "p", "v", "i", "o", "S-1", "t", 0);

        MigrationContractValidator.CompareHistory([Row(1, declared[0]), Row(2, declared[1]), Row(3, declared[2])], declared)
            .Outcome.Should().Be(HistoryComparisonOutcome.Same);
        MigrationContractValidator.CompareHistory([], declared).Should().Be(new HistoryComparison(HistoryComparisonOutcome.Behind, 0,
            "the file is at no migration; V0003__Demo_Note.sql is declared"));
        MigrationContractValidator.CompareHistory([Row(1, declared[0])], declared).Outcome.Should().Be(HistoryComparisonOutcome.Behind);
        MigrationContractValidator.CompareHistory([Row(1, declared[0]), Row(2, declared[1]), Row(3, declared[2])], declared.Take(2).ToArray())
            .Outcome.Should().Be(HistoryComparisonOutcome.Ahead);
        MigrationContractValidator.CompareHistory([Row(1, declared[0]), Row(2, declared[1], new string('A', 64))], declared)
            .Outcome.Should().Be(HistoryComparisonOutcome.Diverged);
        MigrationContractValidator.CompareHistory([Row(1, declared[0]), Row(3, declared[1])], declared)
            .Detail.Should().Contain("gap");
        // A divergence inside the prefix wins over "ahead".
        MigrationContractValidator.CompareHistory([Row(1, declared[1]), Row(2, declared[1]), Row(3, declared[2])], declared.Take(1).ToArray())
            .Outcome.Should().Be(HistoryComparisonOutcome.Diverged);
    }

    [Fact]
    public async Task Validate_RefusesBehindAheadAndDiverged()
    {
        var path = await _scratch.CreateAsync(2);
        using var connection = SqliteScratch.Open(path);

        (await Refusal(connection, SqliteScratch.CoreTarget, SqliteScratch.Lineage(3))).Should().Be(MigrationContractFailure.HistoryBehind);
        (await Refusal(connection, SqliteScratch.CoreTarget, SqliteScratch.Lineage(1))).Should().Be(MigrationContractFailure.HistoryAhead);
        var changed = new[] { SqliteScratch.Lineage(1)[0], SqliteScratch.Script("V0002__Demo_Seed.sql", SqliteScratch.V0002Text + "-- edited\n", MigrationKind.Seed) };
        (await Refusal(connection, SqliteScratch.CoreTarget, changed)).Should().Be(MigrationContractFailure.HistoryDiverged);

        SqliteScratch.Execute(connection, "UPDATE MigrationHistory SET InstalledRank = 5 WHERE InstalledRank = 2;");
        (await Refusal(connection, SqliteScratch.CoreTarget, SqliteScratch.Lineage(2))).Should().Be(MigrationContractFailure.HistoryDiverged);
    }

    // C-03: Core validates inside its BEGIN IMMEDIATE write transaction, so the file it checks is the file it writes.
    [Fact]
    public async Task Validate_RunsInsideThePendingWriteTransaction()
    {
        var path = await _scratch.CreateAsync(3);
        using var connection = SqliteScratch.Open(path);
        using var transaction = connection.BeginTransaction(deferred: false);

        // Without the transaction, Microsoft.Data.Sqlite refuses a command on a connection with a pending transaction.
        var outside = () => MigrationContractValidator.ValidateCompleteAsync(connection, SqliteScratch.CoreTarget,
            SqliteScratch.Lineage(3), null, CancellationToken.None);
        await outside.Should().ThrowAsync<InvalidOperationException>();

        await MigrationContractValidator.ValidateCompleteAsync(connection, SqliteScratch.CoreTarget, SqliteScratch.Lineage(3),
            null, CancellationToken.None, transaction);
        (await MigrationContractValidator.ReadHistoryAsync(connection, CancellationToken.None, transaction)).Should().HaveCount(3);
        (await SchemaObjectComparison.ReadAsync(connection, CancellationToken.None, transaction)).Should().NotBeEmpty();

        // A change made earlier in the same transaction is seen by the check.
        using (var command = connection.CreateCommand())
        {
            command.Transaction = transaction;
            command.CommandText = "CREATE INDEX IX_Extra ON Parent (Category);";
            command.ExecuteNonQuery();
        }
        var seen = () => MigrationContractValidator.ValidateCompleteAsync(connection, SqliteScratch.CoreTarget,
            SqliteScratch.Lineage(3), null, CancellationToken.None, transaction);
        (await seen.Should().ThrowAsync<MigrationContractException>()).Which.Failure.Should().Be(MigrationContractFailure.ObjectsDiffer);
        transaction.Rollback();
    }

    [Fact]
    public async Task Validate_RefusesAnotherTarget()
    {
        var path = await _scratch.CreateAsync(1);
        using var connection = SqliteScratch.Open(path, SqliteOpenMode.ReadOnly);
        foreach (var wrong in new[]
                 {
                     SqliteScratch.CoreTarget with { Role = MigrationFileRole.BoltOnStore },
                     SqliteScratch.CoreTarget with { ComponentCode = "atap-consulting.orchestrator" },
                     SqliteScratch.CoreTarget with { FileName = "aceoutpost.host.sqlite" },
                 })
            (await Refusal(connection, wrong, SqliteScratch.Lineage(1))).Should().Be(MigrationContractFailure.TargetMismatch);
    }

    [Fact]
    public async Task Validate_RefusesAFileNotMadeByTheMigrator()
    {
        var path = _scratch.NewPath();
        Directory.CreateDirectory(Path.GetDirectoryName(path)!);
        using (var plain = SqliteScratch.Open(path, SqliteOpenMode.ReadWriteCreate))
            SqliteScratch.Execute(plain, SqliteScratch.V0001Text);
        using var connection = SqliteScratch.Open(path, SqliteOpenMode.ReadOnly);
        (await Refusal(connection, SqliteScratch.CoreTarget, SqliteScratch.Lineage(1))).Should().Be(MigrationContractFailure.MissingTarget);
    }

    [Fact]
    public async Task Validate_RefusesOwnedTablesWithOtherDdlText()
    {
        var path = _scratch.NewPath();
        Directory.CreateDirectory(Path.GetDirectoryName(path)!);
        using (var plain = SqliteScratch.Open(path, SqliteOpenMode.ReadWriteCreate))
        {
            // Same columns, one space more: exact text means a different table.
            SqliteScratch.Execute(plain, MigrationContractDdl.MigrationHistory.Replace("InstalledRank     INTEGER", "InstalledRank      INTEGER") + ";");
            SqliteScratch.Execute(plain, MigrationContractDdl.MigrationTarget + ";");
        }
        using var connection = SqliteScratch.Open(path, SqliteOpenMode.ReadOnly);
        (await Refusal(connection, SqliteScratch.CoreTarget, SqliteScratch.Lineage(1))).Should().Be(MigrationContractFailure.OwnedTableDdlMismatch);
    }

    [Fact]
    public async Task Validate_RefusesHandEditedObjects_ByExactText()
    {
        var path = await _scratch.CreateAsync(3);
        using (var connection = SqliteScratch.Open(path))
            SqliteScratch.Execute(connection, "CREATE INDEX IX_Parent_Category ON Parent (Category);");
        using (var connection = SqliteScratch.Open(path, SqliteOpenMode.ReadOnly))
        {
            var error = await Refusal(connection, SqliteScratch.CoreTarget, SqliteScratch.Lineage(3));
            error.Should().Be(MigrationContractFailure.ObjectsDiffer);
        }

        var reference = await SchemaObjectComparison.BuildReferenceAsync(SqliteScratch.Lineage(3), null, CancellationToken.None);
        var recased = reference.Select(o => o.Name == "IX_Child_ParentId" ? o with { Sql = o.Sql!.Replace("ON Child", "on Child") } : o).ToArray();
        SchemaObjectComparison.Compare(recased, reference).Should().ContainSingle()
            .Which.Should().Be(new SchemaObjectDifference("index", "IX_Child_ParentId", "text differs"));
        SchemaObjectComparison.Compare(reference.Skip(1).ToArray(), reference).Should().ContainSingle().Which.Kind.Should().Be("missing");
        reference.Should().NotContain(o => MigrationContractDdl.IsOwnedTable(o.Name) || o.Name.StartsWith("sqlite_", StringComparison.Ordinal));
    }

    private static async Task<MigrationContractFailure?> Refusal(SqliteConnection connection, MigrationTargetIdentity target,
        System.Collections.Generic.IReadOnlyList<MigrationScript> declared)
    {
        try
        {
            await MigrationContractValidator.ValidateCompleteAsync(connection, target, declared, null, CancellationToken.None);
            return null;
        }
        catch (MigrationContractException error)
        {
            return error.Failure;
        }
    }
}
