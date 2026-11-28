using System;
using System.Data.Common;
using System.IO;
using System.Threading;
using System.Threading.Tasks;
using ATAP.Utilities.BoltOnFoundation;

namespace ATAP.Utilities.BoltOns.AIProxy;

internal sealed class AiProxyLifecycle(
    IBoltOnHostFileConnectionFactory connectionFactory,
    TitaniumAceOutpostProxyRuntime runtime) : IBoltOnLifecycle
{
    private const long ApplicationId = 0x41545058;
    private const long SchemaVersion = 1;

    private readonly Lock lifecycleLock = new();
    private bool startRequested;
    private bool stopRequested;

    public async ValueTask StartAsync(CancellationToken cancellationToken)
    {
        lock (lifecycleLock)
        {
            cancellationToken.ThrowIfCancellationRequested();
            if (startRequested || stopRequested)
            {
                throw new InvalidOperationException("Create a new AI Proxy lifecycle for each activation.");
            }

            startRequested = true;
        }

        await ValidateDatabaseAsync(cancellationToken).ConfigureAwait(false);

        lock (lifecycleLock)
        {
            if (stopRequested)
            {
                throw new InvalidOperationException("The AI Proxy stopped during activation.");
            }

            runtime.Start(cancellationToken);
        }
    }

    public ValueTask StopAsync(CancellationToken cancellationToken)
    {
        lock (lifecycleLock)
        {
            stopRequested = true;
        }

        // Always initiate cleanup, even if the host has already stopped waiting.
        return new ValueTask(runtime.StopAsync().WaitAsync(cancellationToken));
    }

    private async Task ValidateDatabaseAsync(CancellationToken cancellationToken)
    {
        await using var connection = await connectionFactory.OpenAsync(cancellationToken).ConfigureAwait(false);
        await using var command = connection.CreateCommand();

        var integrity = await ReadScalarAsync(command, "PRAGMA main.integrity_check(1)", cancellationToken)
            .ConfigureAwait(false);
        if (integrity is not string status || !string.Equals(status, "ok", StringComparison.Ordinal))
        {
            throw new InvalidDataException("The private AI Proxy SQLite database failed its integrity check.");
        }

        var applicationId = await ReadScalarAsync(command, "PRAGMA main.application_id", cancellationToken)
            .ConfigureAwait(false);
        var schemaVersion = await ReadScalarAsync(command, "PRAGMA main.user_version", cancellationToken)
            .ConfigureAwait(false);
        if (applicationId is not ApplicationId || schemaVersion is not SchemaVersion)
        {
            throw new InvalidDataException("The private AI Proxy SQLite database has an unexpected identity or schema version.");
        }

        var objectCount = await ReadScalarAsync(command, "SELECT count(*) FROM main.sqlite_schema", cancellationToken)
            .ConfigureAwait(false);
        if (objectCount is not 0L)
        {
            throw new InvalidDataException("The private AI Proxy SQLite v1 database must have an empty schema.");
        }
    }

    private static Task<object?> ReadScalarAsync(
        DbCommand command,
        string sql,
        CancellationToken cancellationToken)
    {
        command.CommandText = sql;
        return command.ExecuteScalarAsync(cancellationToken);
    }
}
