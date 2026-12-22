#if AIPROXY_INTERNALS_VISIBLE && AIPROXY_SQLITE_PINNED
using System;
using System.Collections.Generic;
using System.Data.Common;
using System.IO;
using System.Security.Cryptography;
using System.Threading;
using System.Threading.Tasks;
using ATAP.Utilities.BoltOnFoundation;
using ATAP.Utilities.BoltOns.AIProxy.UnitTests.Development;
using ATAP.Utilities.Sqlite.MigrationContract;
using Microsoft.Data.Sqlite;
using Microsoft.Extensions.Configuration;
using Microsoft.Extensions.DependencyInjection;
using Moq;
using Xunit;
using Xunit.Abstractions;

namespace ATAP.Utilities.BoltOns.AIProxy.UnitTests.Sqlite;

public sealed class DevelopmentAiProxyK01Tests(ITestOutputHelper output)
{
    [Theory]
    [InlineData("experimental", 50056)]
    [InlineData("development", 50057)]
    [InlineData("integration", 50058)]
    [InlineData("qa", 50059)]
    public async Task WiredTierPortsFixture_UsesTheProjectedAndEmbeddedSuccessorBytes(string tier, int port)
    {
        const string digest = "8AC273E2E51DFE6242A8EDF18857D376C9A5B24DF2DBBC2F1D25899D36384E9B";
        var assembly = typeof(AiProxyK01StoreValidator).Assembly;
        Stream OpenResource(string leaf) => assembly.GetManifestResourceStream("ATAP.Utilities.BoltOns.AIProxy." + leaf)
            ?? throw new InvalidDataException($"Fixture resource is missing: {leaf}.");
        var plan = AiProxyK01StoreValidator.ReadPinnedScripts(digest, OpenResource, AiProxyK01StoreValidator.ApprovedTierPortsA21Sha256);
        Assert.Equal([MigrationKind.Schema, MigrationKind.Seed, MigrationKind.Seed, MigrationKind.Seed],
            Array.ConvertAll(plan, script => script.Kind));
        Assert.Equal(AiProxyK01StoreValidator.TierPortsA21Script, plan[3].ScriptName);
        foreach (var script in plan)
        {
            var placed = Path.Combine(Path.GetDirectoryName(assembly.Location)!, "templates", script.ScriptName);
            Assert.Equal(script.Sha256, Convert.ToHexString(SHA256.HashData(File.ReadAllBytes(placed))));
        }

        var file = await CreateStoreAsync(plan);
        var before = File.ReadAllBytes(file);
        var factory = new ReadOnlyStoreFactory(file);
        var tierSetting = new AiProxyHostedTier(tier, port, DevActivationFixture.DevelopmentSid);

        var validated = await AiProxyK01StoreValidator.ValidateAsync(factory, tierSetting, plan, CancellationToken.None);

        validated.RequireSameStore(factory);
        await Assert.ThrowsAsync<InvalidDataException>(() =>
            AiProxyK01StoreValidator.ValidateAsync(factory, tierSetting with { Port = 50099 }, plan, CancellationToken.None));
        Assert.Equal(before, File.ReadAllBytes(file));
    }

    private static readonly MigrationTargetIdentity Target = new(
        MigrationFileRole.BoltOnStore, "atap-foundation.ai-proxy", "AiProxy.Host.sqlite");

    [Fact]
    public async Task ValidateAsync_FreshStoreReadsPinnedMigrationsWithoutChangingTheFile()
    {
        var scripts = AiProxyK01StoreValidator.ReadPinnedScripts();
        Assert.Equal(
            ["V0001__AiProxy_Tables.sql", "V0002__AiProxy_Seed.sql", "V0003__AiProxy_TierPorts.sql",
                "V0004__AiProxy_TierPorts_A21.sql", "V0005__AiProxy_Metrics_Seed.sql",
                "V0006__AiProxy_ProductionPort.sql"],
            Array.ConvertAll(scripts, script => script.ScriptName));
        // The pinned plan must equal the packed migration set (csproj None Pack templates/V*__*.sql), in rank order.
        var packed = Array.ConvertAll(Directory.GetFiles(Path.Combine(AppContext.BaseDirectory, "templates"), "V*__*.sql"),
            path => Path.GetFileName(path)!);
        Array.Sort(packed, StringComparer.Ordinal);
        Assert.Equal(packed, Array.ConvertAll(scripts, script => script.ScriptName));
        Assert.Equal([MigrationKind.Schema, MigrationKind.Seed, MigrationKind.Seed, MigrationKind.Seed, MigrationKind.Seed,
                MigrationKind.Seed],
            Array.ConvertAll(scripts, script => script.Kind));
        foreach (var script in scripts)
        {
            var bytes = File.ReadAllBytes(SqliteScratch.LineageScript(script.ScriptName));
            Assert.Equal(script.Sha256, Convert.ToHexString(System.Security.Cryptography.SHA256.HashData(bytes)));
        }

        var path = await CreateStoreAsync(scripts);
        var before = File.ReadAllBytes(path);
        var factory = new ReadOnlyStoreFactory(path);
        var validated = await AiProxyK01StoreValidator.ValidateAsync(factory, DevActivationFixture.Development, CancellationToken.None);

        validated.RequireSameStore(factory);
        Assert.Throws<InvalidOperationException>(() => validated.RequireSameStore(new ReadOnlyStoreFactory(path)));
        Assert.Equal(1, factory.OpenCount);
        Assert.Equal(before, File.ReadAllBytes(path));
        Assert.Equal(new Version(3, 0, 2, 2801), typeof(SQLitePCL.raw).Assembly.GetName().Version);
        output.WriteLine(typeof(SQLitePCL.raw).Assembly.FullName);
        output.WriteLine(typeof(SqliteConnection).Assembly.FullName);
        output.WriteLine(typeof(MigrationScript).Assembly.FullName);
    }

    [Theory]
    [InlineData("experimental", 50056)]
    [InlineData("development", 50057)]
    [InlineData("integration", 50058)]
    [InlineData("qa", 50059)]
    [InlineData("production", 50055)]
    public async Task UpgradedStoreFrom0123_EqualsANewStoreAndServesItsTier(string tierKey, int port)
    {
        var current = AiProxyK01StoreValidator.ReadPinnedScripts();
        // The five scripts that 0.1.23 shipped, with the same pinned hashes.
        var previous = AiProxyK01StoreValidator.ReadPinnedScripts(AiProxyK01StoreValidator.ApprovedTierPortsSha256,
            AiProxyK01StoreValidator.OpenEmbeddedScript, AiProxyK01StoreValidator.ApprovedTierPortsA21Sha256,
            AiProxyK01StoreValidator.ApprovedMetricsSeedSha256);
        Assert.Equal(5, previous.Length);
        Assert.Equal(6, current.Length);
        var tier = new AiProxyHostedTier(tierKey, port, DevActivationFixture.DevelopmentSid);

        var fresh = await CreateStoreAsync(current);
        var upgraded = await CreateStoreAsync(previous);
        // This release refuses a store that was not upgraded.
        await Assert.ThrowsAsync<MigrationContractException>(() =>
            AiProxyK01StoreValidator.ValidateAsync(new ReadOnlyStoreFactory(upgraded), tier, CancellationToken.None));

        await AppendAsync(upgraded, current[5]);

        await AiProxyK01StoreValidator.ValidateAsync(new ReadOnlyStoreFactory(fresh), tier, CancellationToken.None);
        await AiProxyK01StoreValidator.ValidateAsync(new ReadOnlyStoreFactory(upgraded), tier, CancellationToken.None);
        var expected = Content(fresh);
        Assert.Contains("TierSetting|production|Port|50055", expected);
        Assert.Equal(5, expected.FindAll(row => row.StartsWith("TierSetting|", StringComparison.Ordinal)).Count);
        Assert.Equal(expected, Content(upgraded));
    }

    // Applies one script the way the Installer's migrator does: the script and its history row in one transaction.
    private static async Task AppendAsync(string path, MigrationScript script)
    {
        await using var connection = Open(path, SqliteOpenMode.ReadWrite);
        await MigrationScriptRunner.ExecuteInTransactionAsync(connection, script, async (transaction, elapsed, token) =>
        {
            await using var insert = connection.CreateCommand();
            insert.Transaction = transaction;
            insert.CommandText = """
                INSERT INTO MigrationHistory (InstalledRank, Version, Description, Kind, ScriptName, ScriptSha256, ComponentCode,
                    ComponentVersion, SidecarPublisher, SidecarVersion, InstallerVersion, OperationId, InstalledBySid, InstalledAtUtc,
                    ExecutionMs)
                SELECT InstalledRank + 1, $version, $description, $kind, $script, $sha, ComponentCode, '0.1.24', SidecarPublisher,
                    SidecarVersion, InstallerVersion, OperationId, InstalledBySid, InstalledAtUtc, $ms
                FROM MigrationHistory ORDER BY InstalledRank DESC LIMIT 1;
                """;
            insert.Parameters.AddWithValue("$version", script.Version);
            insert.Parameters.AddWithValue("$description", script.Description);
            insert.Parameters.AddWithValue("$kind", script.Kind.ToString());
            insert.Parameters.AddWithValue("$script", script.ScriptName);
            insert.Parameters.AddWithValue("$sha", script.Sha256);
            insert.Parameters.AddWithValue("$ms", elapsed);
            Assert.Equal(1, await insert.ExecuteNonQueryAsync(token));
        }, CancellationToken.None);
    }

    /// <summary>Every schema object and row, without who installed the store, when, and with which version or installer.</summary>
    private static List<string> Content(string path)
    {
        using var connection = Open(path, SqliteOpenMode.ReadOnly);
        var content = Rows("SELECT type, name, tbl_name, sql FROM sqlite_schema ORDER BY type, name", "schema");
        foreach (var entry in Rows("SELECT name FROM sqlite_schema WHERE type = 'table' ORDER BY name", ""))
        {
            var table = entry[1..];
            var columns = table switch
            {
                "MigrationHistory" => "InstalledRank, Version, Description, Kind, ScriptName, ScriptSha256, ComponentCode",
                "MigrationTarget" => "TargetKey, FileRole, ComponentCode, FileName",
                _ => "*",
            };
            var rows = Rows($"SELECT {columns} FROM \"{table}\"", table);
            rows.Sort(StringComparer.Ordinal);
            content.AddRange(rows);
        }

        return content;

        List<string> Rows(string sql, string prefix)
        {
            using var command = connection.CreateCommand();
            command.CommandText = sql;
            using var reader = command.ExecuteReader();
            var rows = new List<string>();
            while (reader.Read())
            {
                var row = prefix;
                for (var index = 0; index < reader.FieldCount; index++)
                {
                    row += "|" + (reader.IsDBNull(index) ? "<null>" :
                        Convert.ToString(reader.GetValue(index), System.Globalization.CultureInfo.InvariantCulture));
                }

                rows.Add(row);
            }

            return rows;
        }
    }

    [Theory]
    [InlineData("PRAGMA main.application_id = 1234")]
    [InlineData("PRAGMA main.user_version = 3")]
    [InlineData("UPDATE MigrationTarget SET ComponentCode = 'atap-foundation.other'")]
    [InlineData("UPDATE MigrationHistory SET Kind = 'Seed' WHERE InstalledRank = 1")]
    [InlineData("UPDATE TierSetting SET Value = '50059'")]
    [InlineData("DELETE FROM TierSetting")]
    [InlineData("DROP TABLE MigrationHistory; CREATE TABLE SchemaMigrationHistory (ScriptName TEXT NOT NULL)")]
    public async Task StartAsync_InvalidFreshStoreRefusesBeforeTrust(string mutation)
    {
        var path = await CreateStoreAsync();
        using (var connection = Open(path, SqliteOpenMode.ReadWrite))
        {
            SqliteScratch.Exec(connection, mutation);
        }

        var before = File.ReadAllBytes(path);
        var factory = new ReadOnlyStoreFactory(path);
        var fixture = new DevActivationFixture(() => factory.OpenCount);
        await using var provider = fixture.CreateProvider(factory);
        var lifecycle = fixture.RequireHeldLifecycle(provider);

        await DevActivationFixture.ExpectRefusalAsync(lifecycle);

        Assert.Equal(0, fixture.BorrowCount);
        Assert.Equal(0, fixture.InertEffectsCount);
        Assert.Equal(0, fixture.ReadyCount);
        Assert.False(lifecycle.IsCaptureActive);
        Assert.Equal(1, factory.OpenCount);
        Assert.Equal(before, File.ReadAllBytes(path));
    }

    [Fact]
    public async Task ValidateAsync_ChangedSeedBytesRefuseEvenWhenTheSeedProducesTheSameRows()
    {
        var scripts = AiProxyK01StoreValidator.ReadPinnedScripts();
        var pathToSeed = SqliteScratch.LineageScript(scripts[1].ScriptName);
        byte[] modifiedSeed = [.. File.ReadAllBytes(pathToSeed), .. "\n-- fixture digest mismatch\n"u8];
        scripts[1] = MigrationScript.Create(scripts[1].ScriptName, MigrationKind.Seed, modifiedSeed);
        var path = await CreateStoreAsync(scripts);

        var exception = await Assert.ThrowsAsync<MigrationContractException>(
            () => AiProxyK01StoreValidator.ValidateAsync(new ReadOnlyStoreFactory(path), DevActivationFixture.Development, CancellationToken.None));

        Assert.Equal(MigrationContractFailure.HistoryDiverged, exception.Failure);
    }

    [Fact]
    public async Task ValidateAsync_RequiresThePinnedAppendedSeedAndPreservesStoreBytes()
    {
        var original = AiProxyK01StoreValidator.ReadPinnedScripts();
        byte[] third = "INSERT INTO TierSetting (TierKey, Name, Value) VALUES ('experimental', 'Port', '50041');"u8.ToArray();
        string digest = Convert.ToHexString(SHA256.HashData(third));
        Stream OpenFixtureScript(string name) => new MemoryStream(name switch
        {
            AiProxyK01StoreValidator.TierPortsScript => third,
            _ when name == original[0].ScriptName => original[0].Bytes.ToArray(),
            _ when name == original[1].ScriptName => original[1].Bytes.ToArray(),
            _ => throw new InvalidDataException("Unknown fixture script."),
        });
        var appendPlan = AiProxyK01StoreValidator.ReadPinnedScripts(digest, OpenFixtureScript);
        Assert.Equal(original[0].Sha256, appendPlan[0].Sha256);
        Assert.Equal(original[1].Sha256, appendPlan[1].Sha256);
        Assert.Equal(MigrationKind.Seed, appendPlan[2].Kind);
        Assert.Throws<MigrationContractException>(() =>
            AiProxyK01StoreValidator.ReadPinnedScripts(new string('A', 64), OpenFixtureScript));
        var path = await CreateStoreAsync(appendPlan);
        var before = File.ReadAllBytes(path);
        var factory = new ReadOnlyStoreFactory(path);
        var experimental = new AiProxyHostedTier("experimental", 50041, DevActivationFixture.DevelopmentSid);

        var result = await AiProxyK01StoreValidator.ValidateAsync(factory, experimental, appendPlan, CancellationToken.None);

        result.RequireSameStore(factory);
        await Assert.ThrowsAsync<MigrationContractException>(() =>
            AiProxyK01StoreValidator.ValidateAsync(factory, experimental, CancellationToken.None));
        await Assert.ThrowsAsync<InvalidDataException>(() =>
            AiProxyK01StoreValidator.ValidateAsync(factory, experimental with { Port = 50042 }, appendPlan, CancellationToken.None));
        Assert.Equal(before, File.ReadAllBytes(path));
    }

    [Fact]
    public async Task ValidateAsync_WrongConnectionTypeRefuses()
    {
        var factory = new Mock<IBoltOnHostFileConnectionFactory>(MockBehavior.Strict);
        var otherConnection = new Mock<DbConnection>();
        factory.Setup(value => value.OpenAsync(It.IsAny<CancellationToken>()))
            .Returns(new ValueTask<DbConnection>(otherConnection.Object));

        await Assert.ThrowsAsync<InvalidDataException>(
            () => AiProxyK01StoreValidator.ValidateAsync(factory.Object, DevActivationFixture.Development, CancellationToken.None));
    }

    [Fact]
    public async Task StartAsync_ValidStorePrecedesFakeTrustAndMutableCaptureRemainsOff()
    {
        var factory = new ReadOnlyStoreFactory(await CreateStoreAsync());
        var fixture = new DevActivationFixture(() => factory.OpenCount);
        await using var provider = fixture.CreateProvider(factory);
        var lifecycle = fixture.RequireHeldLifecycle(provider);

        await DevActivationFixture.ExpectRefusalAsync(lifecycle);

        Assert.Equal(1, fixture.BorrowCount);
        Assert.Equal(1, fixture.OpenCountAtBorrow);
        Assert.Equal(1, fixture.InertEffectsCount);
        Assert.Equal(1, fixture.BorrowCountAtEffects);
        Assert.Equal(0, fixture.ReadyCount);
        Assert.Equal(50057, provider.GetRequiredService<AceOutpostProxyOptions>().Port);
        Assert.False(lifecycle.IsCaptureActive);
        Assert.Equal(1, factory.OpenCount);
    }

    [Theory]
    [InlineData("development", "AceOutpostServiceDevWhertzing", "50057")]
    [InlineData("Development", "AceOutpostServiceExpWhertzing", "50057")]
    [InlineData("Development", "AceOutpostServiceDevWhertzing", null)]
    [InlineData("Development", "AceOutpostServiceDevWhertzing", "50055")]
    [InlineData("Development", "AceOutpostServiceDevWhertzing", "50058")]
    public void RequireHostedTier_IncompleteDevelopmentRefuses(string tier, string account, string? port)
    {
        var descriptor = new AiProxyBoltOnDescriptor();
        var context = Context(descriptor, tier, account, port);

        Assert.Throws<InvalidOperationException>(() => descriptor.RequireHostedTier(context));
        Assert.Throws<InvalidOperationException>(() => descriptor.RequireHostedTier(null));
    }

    private static IBoltOnContext Context(AiProxyBoltOnDescriptor descriptor, string tier, string account, string? port)
    {
        const string service = "AceOutpostServiceDevWhertzing";
        var context = new Mock<IBoltOnContext>();
        var productConfig = new ConfigurationBuilder().AddInMemoryCollection(new Dictionary<string, string?>
        {
            [AiProxyCaptureSettings.EnabledKey] = "true",
        }).Build();
        var hostSettings = new ConfigurationBuilder().AddInMemoryCollection(new Dictionary<string, string?>
        {
            ["Port"] = port,
        }).Build();
        context.SetupGet(value => value.Tier).Returns(tier);
        context.SetupGet(value => value.TierServiceName).Returns(service);
        context.SetupGet(value => value.TierAccountName).Returns(account);
        context.SetupGet(value => value.ProductCode).Returns(descriptor.ProductCode);
        context.SetupGet(value => value.Version).Returns(descriptor.Version);
        context.SetupGet(value => value.DeviceInstallationId).Returns(Guid.NewGuid());
        context.SetupGet(value => value.Configuration).Returns(productConfig);
        context.SetupGet(value => value.BoltOnSettings).Returns(hostSettings);
        context.SetupGet(value => value.Consents).Returns(Mock.Of<IBoltOnConsents>());
        return context.Object;
    }

    internal static async Task<string> CreateStoreAsync(MigrationScript[]? scripts = null)
    {
        // Use the same one-time SQLite3MC initialization as the unchanged lineage tests.
        _ = SqliteScratch.LineageScript("V0001__AiProxy_Tables.sql");
        var setting = Environment.GetEnvironmentVariable("ATAP_DEV_AIPROXY_K01_FIXTURE_ROOT");
        if (string.IsNullOrWhiteSpace(setting) || !Path.IsPathFullyQualified(setting) ||
            setting.StartsWith(@"\\", StringComparison.Ordinal) || !Directory.Exists(setting))
        {
            throw new InvalidOperationException("The assigned disposable SQLite fixture root is missing.");
        }

        var root = new DirectoryInfo(Path.GetFullPath(setting));
        for (DirectoryInfo? parent = root; parent is not null; parent = parent.Parent)
        {
            if ((parent.Attributes & FileAttributes.ReparsePoint) != 0)
            {
                throw new InvalidOperationException("The assigned SQLite fixture root uses a reparse point.");
            }
        }

        var folder = Path.Combine(root.FullName, Guid.NewGuid().ToString("N"));
        if (!string.Equals(Path.GetDirectoryName(folder), root.FullName, StringComparison.OrdinalIgnoreCase))
        {
            throw new InvalidOperationException("The SQLite fixture escaped its assigned root.");
        }

        Directory.CreateDirectory(folder);
        var path = Path.Combine(folder, Target.FileName);
        await MigrationTestBuilder.CreateAsync(path, Target, scripts ?? AiProxyK01StoreValidator.ReadPinnedScripts(),
            new MigrationProvenance("0.1.8", "atap-foundation", "0.1.8", "0.1.3",
                Guid.NewGuid().ToString("D"), "S-1-5-21-1-2-3-1001"));
        return path;
    }

    private static SqliteConnection Open(string path, SqliteOpenMode mode)
    {
        var connection = new SqliteConnection(new SqliteConnectionStringBuilder
        {
            DataSource = path,
            Mode = mode,
            Pooling = false,
            ForeignKeys = true,
        }.ConnectionString);
        connection.Open();
        return connection;
    }

    internal sealed class ReadOnlyStoreFactory(string path) : IBoltOnHostFileConnectionFactory
    {
        internal int OpenCount { get; private set; }

        public ValueTask<DbConnection> OpenAsync(CancellationToken cancellationToken)
        {
            cancellationToken.ThrowIfCancellationRequested();
            var connection = Open(path, SqliteOpenMode.ReadOnly);
            OpenCount++;
            return ValueTask.FromResult<DbConnection>(connection);
        }
    }
}
#endif
