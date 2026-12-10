using System;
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
    private const string ApprovedTierPortsSha256 = "8AC273E2E51DFE6242A8EDF18857D376C9A5B24DF2DBBC2F1D25899D36384E9B";
    // 0.1.8 (decision A21): moves every tier row into 50056-50059. V0001-V0003 stay exactly as shipped in 0.1.7.
    internal const string TierPortsA21Script = "V0004__AiProxy_TierPorts_A21.sql";
    internal const string ApprovedTierPortsA21Sha256 = "18A5782308EDC967B090F6691394D1DD62E7AEE7D028673FB1BE1E7133516E8D";
    private readonly IBoltOnHostFileConnectionFactory connectionFactory;

    private AiProxyK01StoreValidator(IBoltOnHostFileConnectionFactory connectionFactory)
    {
        this.connectionFactory = connectionFactory;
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

        var target = new MigrationTargetIdentity(MigrationFileRole.BoltOnStore, AceOutpostProxyProductionBinding.ProductCode, StoreFileName);
        await MigrationContractValidator.ValidateCompleteAsync(connection, target, scripts, prepare: null,
            cancellationToken, transaction).ConfigureAwait(false);

        var history = await MigrationContractValidator.ReadHistoryAsync(connection, cancellationToken, transaction).ConfigureAwait(false);
        for (var index = 0; index < scripts.Length; index++)
        {
            if (history[index].Kind != scripts[index].Kind || history[index].ComponentCode != target.ComponentCode)
            {
                throw new InvalidDataException("The selected AI Proxy migration kind or component differs from its declaration.");
            }
        }

        const string port = """
            SELECT Value FROM main.TierSetting WHERE TierKey = $tier AND Name = 'Port'
            """;
        var actualPort = await ReadAsync(connection, transaction, port, cancellationToken, tier.StoreKey).ConfigureAwait(false);
        if (actualPort is not string value || value != tier.Port.ToString(CultureInfo.InvariantCulture))
        {
            throw new InvalidDataException("The selected AI Proxy store does not have the Core-approved port for its tier.");
        }

        return new AiProxyK01StoreValidator(connectionFactory);
    }

    internal void RequireSameStore(IBoltOnHostFileConnectionFactory expectedFactory)
    {
        if (!ReferenceEquals(connectionFactory, expectedFactory))
        {
            throw new InvalidOperationException("The validated AI Proxy store changed during activation.");
        }
    }

    internal static MigrationScript[] ReadPinnedScripts() =>
        ReadPinnedScripts(ApprovedTierPortsSha256, OpenEmbeddedScript, ApprovedTierPortsA21Sha256);

    internal static MigrationScript[] ReadPinnedScripts(string? tierPortsSha256, Func<string, Stream> openScript,
        string? tierPortsA21Sha256 = null)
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

        return [schema, seed, tierPorts, ReadScript(TierPortsA21Script, MigrationKind.Seed, tierPortsA21Sha256)];

        MigrationScript ReadScript(string name, MigrationKind kind, string? checksum)
        {
            using var input = openScript(name);
            using var output = new MemoryStream();
            input.CopyTo(output);
            return MigrationScript.Create(name, kind, output.ToArray(), declaredSha256: checksum);
        }
    }

    private static Stream OpenEmbeddedScript(string name) =>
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
