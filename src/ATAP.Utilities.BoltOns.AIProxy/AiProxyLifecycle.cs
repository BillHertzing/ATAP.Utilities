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
        // Schema version 3 (0.1.5): the migrator-managed history must name exactly this release's scripts.
        await using var connection = await connectionFactory.OpenAsync(cancellationToken).ConfigureAwait(false);
        await AiProxyStoreSchema.ValidateAsync(connection, cancellationToken).ConfigureAwait(false);
    }
}
