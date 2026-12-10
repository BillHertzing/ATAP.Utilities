using System;
using System.Threading;
using System.Threading.Tasks;
using ATAP.Utilities.BoltOnFoundation;

namespace ATAP.Utilities.BoltOns.AIProxy;

internal sealed class AiProxyLifecycle(
    IBoltOnHostFileConnectionFactory connectionFactory,
    AiProxyK01StoreValidator validatedStore,
    Action<CancellationToken> startRuntime,
    Func<Task> stopRuntime) : IBoltOnLifecycle
{
    private readonly Lock lifecycleLock = new();
    private bool startRequested;
    private bool stopRequested;

    public ValueTask StartAsync(CancellationToken cancellationToken)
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

        validatedStore.RequireSameStore(connectionFactory);

        lock (lifecycleLock)
        {
            if (stopRequested)
            {
                throw new InvalidOperationException("The AI Proxy stopped during activation.");
            }

            startRuntime(cancellationToken);
        }

        return ValueTask.CompletedTask;
    }

    public ValueTask StopAsync(CancellationToken cancellationToken)
    {
        lock (lifecycleLock)
        {
            stopRequested = true;
        }

        // Always initiate cleanup, even if the host has already stopped waiting.
        return new ValueTask(stopRuntime().WaitAsync(cancellationToken));
    }

}
