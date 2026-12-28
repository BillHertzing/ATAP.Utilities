using System.Linq;
using ATAP.Utilities.Sqlite.MigrationContract;
using FluentAssertions;
using Xunit;

namespace ATAP.Utilities.Sqlite.MigrationContract.UnitTests;

// The statement lint (design §3.3): one case per rule, and the text it must not match.
public sealed class MigrationLintTests
{
    [Theory]
    [InlineData("BEGIN;", MigrationLintRule.TransactionControl)]
    [InlineData("begin immediate;", MigrationLintRule.TransactionControl)]
    [InlineData("CREATE TABLE T (A INTEGER);\nCOMMIT;", MigrationLintRule.TransactionControl)]
    [InlineData("END TRANSACTION;", MigrationLintRule.TransactionControl)]
    [InlineData("ROLLBACK;", MigrationLintRule.TransactionControl)]
    [InlineData("SAVEPOINT s1;", MigrationLintRule.TransactionControl)]
    [InlineData("RELEASE s1;", MigrationLintRule.TransactionControl)]
    [InlineData("VACUUM;", MigrationLintRule.FileLevelStatement)]
    [InlineData("ATTACH DATABASE 'x.db' AS x;", MigrationLintRule.FileLevelStatement)]
    [InlineData("DETACH x;", MigrationLintRule.FileLevelStatement)]
    [InlineData("PRAGMA journal_mode = DELETE;", MigrationLintRule.ForbiddenPragma)]
    [InlineData("PRAGMA locking_mode=NORMAL;", MigrationLintRule.ForbiddenPragma)]
    [InlineData("PRAGMA foreign_keys = OFF;", MigrationLintRule.ForbiddenPragma)]
    [InlineData("PRAGMA writable_schema = 1;", MigrationLintRule.ForbiddenPragma)]
    [InlineData("PRAGMA user_version = 3;", MigrationLintRule.ForbiddenPragma)]
    [InlineData("PRAGMA main.application_id = 1;", MigrationLintRule.ForbiddenPragma)]
    [InlineData("PRAGMA \"user_version\" = 3;", MigrationLintRule.ForbiddenPragma)]
    [InlineData("DELETE FROM MigrationHistory;", MigrationLintRule.OwnedTableReference)]
    [InlineData("UPDATE migrationtarget SET FileName = 'x';", MigrationLintRule.OwnedTableReference)]
    [InlineData("INSERT INTO \"MigrationHistory\" DEFAULT VALUES;", MigrationLintRule.OwnedTableReference)]
    [InlineData("DROP TABLE [MigrationTarget];", MigrationLintRule.OwnedTableReference)]
    [InlineData("SELECT * FROM `MigrationHistory`;", MigrationLintRule.OwnedTableReference)]
    [InlineData("SELECT load_extension('x');", MigrationLintRule.LoadExtension)]
    [InlineData("/* open comment", MigrationLintRule.Unparseable)]
    [InlineData("SELECT 'open literal", MigrationLintRule.Unparseable)]
    public void EachRule_IsCaught(string sql, MigrationLintRule rule) =>
        MigrationLint.Check(sql).Select(v => v.Rule).Should().Contain(rule);

    [Theory]
    [InlineData("CREATE TABLE T (Category TEXT CHECK (Category IN ('Release', 'COMMIT', 'BEGIN')));")]
    [InlineData("-- BEGIN; COMMIT; VACUUM; MigrationHistory\nCREATE TABLE T (A INTEGER);")]
    [InlineData("/* ROLLBACK; PRAGMA journal_mode = WAL; */ CREATE TABLE T (A INTEGER);")]
    [InlineData("INSERT INTO T VALUES ('MigrationTarget'), ('load_extension');")]
    [InlineData("PRAGMA foreign_key_check;")]
    [InlineData("CREATE TABLE ReleaseNote (BeginAt TEXT, EndAt TEXT, Committed INTEGER);")]
    [InlineData("SELECT X'ABCD', 1e5, 0x1F, $p, :q, @r, ?;")]
    [InlineData("﻿CREATE TABLE T (A INTEGER);")]
    public void TextThatOnlyLooksLikeARule_Passes(string sql) =>
        MigrationLint.Check(sql).Should().BeEmpty();

    // A trigger body's BEGIN and END, and a CASE … END inside it, stay inside the CREATE TRIGGER statement.
    [Fact]
    public void TriggerBody_StaysInsideItsStatement()
    {
        MigrationLint.Check(SqliteScratch.V0001Text).Should().BeEmpty();
        const string temp = """
            CREATE TEMP TRIGGER TR BEFORE INSERT ON T
            BEGIN
              SELECT CASE WHEN NEW.A IS NULL THEN RAISE(ABORT, 'a') ELSE CASE WHEN NEW.A < 0 THEN RAISE(ABORT, 'b') END END;
              UPDATE T SET A = 1 WHERE 0;
            END;
            CREATE TABLE After (A INTEGER);
            """;
        MigrationLint.Check(temp).Should().BeEmpty();
    }

    // After a trigger ends, a following top-level COMMIT is still caught.
    [Fact]
    public void StatementAfterATrigger_IsStillCheckedAtTopLevel()
    {
        var violations = MigrationLint.Check(SqliteScratch.V0001Text + "\nCOMMIT;\n");
        violations.Should().ContainSingle(v => v.Rule == MigrationLintRule.TransactionControl).Which.Statement.Should().Be(5);
    }

    [Fact]
    public void Require_NamesTheScriptAndEveryViolation()
    {
        var script = SqliteScratch.Script("V0001__Bad.sql", "BEGIN;\nVACUUM;\n");
        var act = () => MigrationLint.Require(script);
        act.Should().Throw<MigrationContractException>()
            .Where(e => e.Failure == MigrationContractFailure.LintViolation && e.Message.Contains("V0001__Bad.sql") &&
                        e.Message.Contains("TransactionControl") && e.Message.Contains("FileLevelStatement"));
    }
}
