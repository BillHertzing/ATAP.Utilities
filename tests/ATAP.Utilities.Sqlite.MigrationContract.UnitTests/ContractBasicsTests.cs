using System;
using System.Security.Cryptography;
using System.Text;
using ATAP.Utilities.Sqlite.MigrationContract;
using FluentAssertions;
using Xunit;

namespace ATAP.Utilities.Sqlite.MigrationContract.UnitTests;

// The pinned contract: the DDL text, the hash form and the script declarations.
public sealed class ContractBasicsTests
{
    // Pins the exact DDL. A change here is a contract change: every file and every validator moves with it.
    [Fact]
    public void Ddl_IsPinnedByItsSha256()
    {
        Hash(MigrationContractDdl.MigrationHistory).Should().Be("9604C7EE148A821BDBA1AC17160DA82C5FD78D8464ADA610ABA41AE715DB54B9");
        Hash(MigrationContractDdl.MigrationTarget).Should().Be("00ADA02C5D8C0AEBBEDA195AAFD33790813A25150C317BE3EB3DF6CE0BD0CA58");
    }

    [Fact]
    public void Ddl_IsStrictLfTextWithNoTrailingSemicolon()
    {
        foreach (var ddl in new[] { MigrationContractDdl.MigrationHistory, MigrationContractDdl.MigrationTarget })
        {
            ddl.Should().StartWith("CREATE TABLE Migration").And.EndWith(") STRICT").And.NotContain("\r");
        }
        MigrationContractDdl.MigrationHistory.Should().Contain("ScriptSha256      TEXT    NOT NULL CHECK (length(ScriptSha256) = 64 AND ScriptSha256 NOT GLOB '*[^0-9A-F]*')");
        MigrationContractDdl.MigrationTarget.Should().Contain("CHECK (FileRole IN ('CoreHost', 'BoltOnStore'))");
    }

    [Fact]
    public void Hash_IsUpperCaseHexOfTheExactBytes()
    {
        MigrationHash.Sha256Hex("abc"u8).Should().Be("BA7816BF8F01CFEA414140DE5DAE2223B00361A396177A9CB410FF61F20015AD");
        MigrationHash.IsWellFormed("BA7816BF8F01CFEA414140DE5DAE2223B00361A396177A9CB410FF61F20015AD").Should().BeTrue();
        MigrationHash.IsWellFormed("ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad").Should().BeFalse();
        MigrationHash.IsWellFormed("BA7816").Should().BeFalse();
        MigrationHash.IsWellFormed(null).Should().BeFalse();
    }

    [Fact]
    public void Script_ParsesItsNameAndHashesItsBytes()
    {
        var script = MigrationScript.Create("V0002__Core_Seed.sql", MigrationKind.Seed, "SELECT 1;"u8);
        script.Version.Should().Be("0002");
        script.Description.Should().Be("Core_Seed");
        script.Rank.Should().Be(2);
        script.Sha256.Should().Be(MigrationHash.Sha256Hex("SELECT 1;"u8));
    }

    [Theory]
    [InlineData("V0000__Zero.sql")]
    [InlineData("V001__Short.sql")]
    [InlineData("v0001__Lower.sql")]
    [InlineData("V0001_Single.sql")]
    [InlineData("V0001__.sql")]
    [InlineData("V0001__Has Space.sql")]
    [InlineData("V0001__Core_Tables.SQL")]
    [InlineData("0001-Tables.sql")]
    public void Script_RefusesAnotherNameForm(string name)
    {
        var act = () => MigrationScript.Create(name, MigrationKind.Schema, "SELECT 1;"u8);
        act.Should().Throw<MigrationContractException>().Which.Failure.Should().Be(MigrationContractFailure.InvalidScriptName);
    }

    [Fact]
    public void Script_RefusesAMismatchedOrLowerCaseDeclaredHash()
    {
        var right = MigrationHash.Sha256Hex("SELECT 1;"u8);
        MigrationScript.Create("V0001__A.sql", MigrationKind.Schema, "SELECT 1;"u8, declaredSha256: right).Sha256.Should().Be(right);

        var mismatch = () => MigrationScript.Create("V0001__A.sql", MigrationKind.Schema, "SELECT 2;"u8, declaredSha256: right);
        mismatch.Should().Throw<MigrationContractException>().Which.Failure.Should().Be(MigrationContractFailure.HashMismatch);
        var lower = () => MigrationScript.Create("V0001__A.sql", MigrationKind.Schema, "SELECT 1;"u8, declaredSha256: right.ToLowerInvariant());
        lower.Should().Throw<MigrationContractException>().Which.Failure.Should().Be(MigrationContractFailure.InvalidDeclaration);
        var empty = () => MigrationScript.Create("V0001__A.sql", MigrationKind.Schema, ReadOnlySpan<byte>.Empty);
        empty.Should().Throw<MigrationContractException>();
        var notUtf8 = () => MigrationScript.Create("V0001__A.sql", MigrationKind.Schema, new byte[] { 0xC3, 0x28 });
        notUtf8.Should().Throw<MigrationContractException>();
    }

    [Fact]
    public void Lineage_MustBeContiguousFrom0001AndUnique()
    {
        MigrationScript.ValidateLineage(SqliteScratch.Lineage(3));

        var gap = () => MigrationScript.ValidateLineage(new[] { SqliteScratch.Lineage(1)[0], SqliteScratch.Lineage(3)[2] });
        gap.Should().Throw<MigrationContractException>().Which.Failure.Should().Be(MigrationContractFailure.NotContiguous);
        var notFromOne = () => MigrationScript.ValidateLineage(new[] { SqliteScratch.Lineage(2)[1] });
        notFromOne.Should().Throw<MigrationContractException>().Which.Failure.Should().Be(MigrationContractFailure.NotContiguous);
        var none = () => MigrationScript.ValidateLineage(Array.Empty<MigrationScript>());
        none.Should().Throw<MigrationContractException>();
    }

    private static string Hash(string text) => Convert.ToHexString(SHA256.HashData(Encoding.UTF8.GetBytes(text)));
}
