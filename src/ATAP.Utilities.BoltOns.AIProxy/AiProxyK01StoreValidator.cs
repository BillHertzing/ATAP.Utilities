using System;
using System.Collections.Generic;
using System.Data.Common;
using System.Globalization;
using System.IO;
using System.Threading;
using System.Threading.Tasks;
using ATAP.Utilities.BoltOnFoundation;
using ATAP.Utilities.Sqlite.MigrationContract;
using Microsoft.Data.Sqlite;

namespace ATAP.Utilities.BoltOns.AIProxy;

/// <summary>Validates a fresh selected K-01 store and binds the result to its host-owned connection factory.</summary>
internal sealed class AiProxyK01StoreValidator
{
    internal const string StoreFileName = "AiProxy.Host.sqlite";
    private const string Scope = "ATAP.Utilities.BoltOns.AIProxy.";
    internal const string TierPortsScript = "V0003__AiProxy_TierPorts.sql";
    private const string OriginalSeedSha256 = "1D7462BF7EA8E6971CDD70CA71A37C586E7D66443C922EE3F38240E392D92F2D";
    internal const string ApprovedTierPortsSha256 = "8AC273E2E51DFE6242A8EDF18857D376C9A5B24DF2DBBC2F1D25899D36384E9B";
    // 0.1.8 (decision A21): moves every tier row into 50056-50059. V0001-V0003 stay exactly as shipped in 0.1.7.
    internal const string TierPortsA21Script = "V0004__AiProxy_TierPorts_A21.sql";
    internal const string ApprovedTierPortsA21Sha256 = "18A5782308EDC967B090F6691394D1DD62E7AEE7D028673FB1BE1E7133516E8D";
    internal const string MetricsSeedScript = "V0005__AiProxy_Metrics_Seed.sql";
    internal const string ApprovedMetricsSeedSha256 = "F77DABDB0726C81905FF78E05E000092DCAC67ABBC678C6498C2DAE3BFC2227A";
    // 0.1.24: adds the Production port 50055.
    internal const string ProductionPortScript = "V0006__AiProxy_ProductionPort.sql";
    private const string ApprovedProductionPortSha256 = "389B8419BE05EEA2867C27A1414368A80FB80074AC02D6B7A6C173699F67BB76";
    private static readonly MigrationTargetIdentity Target =
        new(MigrationFileRole.BoltOnStore, AceOutpostProxyProductionBinding.ProductCode, StoreFileName);
    private readonly IBoltOnHostFileConnectionFactory connectionFactory;
    private readonly MigrationScript[] scripts;

    private AiProxyK01StoreValidator(IBoltOnHostFileConnectionFactory connectionFactory, MigrationScript[] scripts)
    {
        this.connectionFactory = connectionFactory;
        this.scripts = (MigrationScript[])scripts.Clone();
    }

    internal static Task<AiProxyK01StoreValidator> ValidateAsync(
        IBoltOnHostFileConnectionFactory connectionFactory, AiProxyHostedTier tier, CancellationToken cancellationToken) =>
        ValidateAsync(connectionFactory, tier, ReadPinnedScripts(), cancellationToken);

    internal static async Task<AiProxyK01StoreValidator> ValidateAsync(
        IBoltOnHostFileConnectionFactory connectionFactory, AiProxyHostedTier tier, MigrationScript[] scripts,
        CancellationToken cancellationToken)
    {
        await using var store = await connectionFactory.OpenAsync(cancellationToken).ConfigureAwait(false);
        if (store is not SqliteConnection connection)
        {
            throw new InvalidDataException("The selected AI Proxy store requires the host SQLite provider.");
        }

        using var transaction = connection.BeginTransaction(deferred: true);
        if (await ReadAsync(connection, transaction, "PRAGMA main.application_id", cancellationToken).ConfigureAwait(false) is not 0L ||
            await ReadAsync(connection, transaction, "PRAGMA main.user_version", cancellationToken).ConfigureAwait(false) is not 0L ||
            await ReadAsync(connection, transaction, "PRAGMA foreign_keys", cancellationToken).ConfigureAwait(false) is not 1L ||
            await ReadAsync(connection, transaction, "PRAGMA main.integrity_check(1)", cancellationToken).ConfigureAwait(false) is not "ok")
        {
            throw new InvalidDataException("The selected AI Proxy store failed its header or integrity checks.");
        }

        await MigrationContractValidator.ValidateCompleteAsync(connection, Target, scripts, prepare: null,
            cancellationToken, transaction).ConfigureAwait(false);

        var history = await MigrationContractValidator.ReadHistoryAsync(connection, cancellationToken, transaction).ConfigureAwait(false);
        RequireHistoryKinds(history, scripts);

        const string port = """
            SELECT Value FROM main.TierSetting WHERE TierKey = $tier AND Name = 'Port'
            """;
        var actualPort = await ReadAsync(connection, transaction, port, cancellationToken, tier.StoreKey).ConfigureAwait(false);
        if (actualPort is not string value || value != tier.Port.ToString(CultureInfo.InvariantCulture))
        {
            throw new InvalidDataException("The selected AI Proxy store does not have the Core-approved port for its tier.");
        }

        return new AiProxyK01StoreValidator(connectionFactory, scripts);
    }

    // Activation checks the complete schema. Check the identity and lineage of the exact
    // connection again inside the capture transaction before writing to it.
    internal async Task ValidateCaptureConnectionAsync(DbConnection store, DbTransaction writeTransaction,
        CancellationToken cancellationToken)
    {
        if (store is not SqliteConnection connection || writeTransaction is not SqliteTransaction transaction ||
            await ReadAsync(connection, transaction, "PRAGMA main.application_id", cancellationToken).ConfigureAwait(false) is not 0L ||
            await ReadAsync(connection, transaction, "PRAGMA main.user_version", cancellationToken).ConfigureAwait(false) is not 0L)
        {
            throw new InvalidDataException("The capture connection requires the selected K-01 AI Proxy store.");
        }

        MigrationContractValidator.RequireTarget(
            await MigrationContractValidator.ReadTargetAsync(connection, cancellationToken, transaction).ConfigureAwait(false), Target);
        var history = await MigrationContractValidator.ReadHistoryAsync(connection, cancellationToken, transaction).ConfigureAwait(false);
        if (MigrationContractValidator.CompareHistory(history, scripts).Outcome != HistoryComparisonOutcome.Same)
        {
            throw new InvalidDataException("The capture connection migration history differs from the selected AI Proxy store.");
        }

        RequireHistoryKinds(history, scripts);
    }

    private static void RequireHistoryKinds(IReadOnlyList<MigrationHistoryRow> history, MigrationScript[] scripts)
    {
        for (var index = 0; index < scripts.Length; index++)
        {
            if (history[index].Kind != scripts[index].Kind || history[index].ComponentCode != Target.ComponentCode)
            {
                throw new InvalidDataException("The selected AI Proxy migration kind or component differs from its declaration.");
            }
        }
    }

    internal void RequireSameStore(IBoltOnHostFileConnectionFactory expectedFactory)
    {
        if (!ReferenceEquals(connectionFactory, expectedFactory))
        {
            throw new InvalidOperationException("The validated AI Proxy store changed during activation.");
        }
    }

    internal static MigrationScript[] ReadPinnedScripts() =>
        ReadPinnedScripts(ApprovedTierPortsSha256, OpenEmbeddedScript, ApprovedTierPortsA21Sha256, ApprovedMetricsSeedSha256,
            ApprovedProductionPortSha256);

    internal static MigrationScript[] ReadPinnedScripts(string? tierPortsSha256, Func<string, Stream> openScript,
        string? tierPortsA21Sha256 = null, string? metricsSeedSha256 = null, string? productionPortSha256 = null)
    {
        var schema = ReadScript("V0001__AiProxy_Tables.sql", MigrationKind.Schema,
            "8D1F2EBF55103BD95FD4FAA465A3F188CD552F276049205F8C5D82180F384B17");
        // Fresh two-script packages may carry their selected seed. An append preserves the original seed bytes.
        var seed = ReadScript("V0002__AiProxy_Seed.sql", MigrationKind.Seed,
            tierPortsSha256 is null ? null : OriginalSeedSha256);
        if (tierPortsSha256 is null)
            return [schema, seed];

        var tierPorts = ReadScript(TierPortsScript, MigrationKind.Seed, tierPortsSha256);
        if (tierPortsA21Sha256 is null)
            return [schema, seed, tierPorts];

        var tierPortsA21 = ReadScript(TierPortsA21Script, MigrationKind.Seed, tierPortsA21Sha256);
        if (metricsSeedSha256 is null)
            return [schema, seed, tierPorts, tierPortsA21];

        var metricsSeed = ReadScript(MetricsSeedScript, MigrationKind.Seed, metricsSeedSha256);
        if (productionPortSha256 is null)
            return [schema, seed, tierPorts, tierPortsA21, metricsSeed];

        return [schema, seed, tierPorts, tierPortsA21, metricsSeed,
            ReadScript(ProductionPortScript, MigrationKind.Seed, productionPortSha256)];

        MigrationScript ReadScript(string name, MigrationKind kind, string? checksum)
        {
            using var input = openScript(name);
            using var output = new MemoryStream();
            input.CopyTo(output);
            return MigrationScript.Create(name, kind, output.ToArray(), declaredSha256: checksum);
        }
    }

    internal static Stream OpenEmbeddedScript(string name) =>
        typeof(AiProxyK01StoreValidator).Assembly.GetManifestResourceStream(Scope + name)
        ?? throw new InvalidDataException("An approved AI Proxy migration resource is missing.");

    private static async Task<object?> ReadAsync(SqliteConnection connection, SqliteTransaction transaction,
        string query, CancellationToken cancellationToken, string? tierKey = null)
    {
        await using var command = connection.CreateCommand();
        command.Transaction = transaction;
        command.CommandText = query;
        if (tierKey is not null)
            command.Parameters.AddWithValue("$tier", tierKey);
        return await command.ExecuteScalarAsync(cancellationToken).ConfigureAwait(false);
    }
}
