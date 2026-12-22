using System;
using System.Data.Common;
using System.Threading;
using System.Threading.Channels;
using System.Threading.Tasks;
using ATAP.Utilities.BoltOnFoundation;
using Microsoft.Extensions.Logging;

namespace ATAP.Utilities.BoltOns.AIProxy;

/// <summary>
/// Drains completed observations into the private store, one transaction per exchange. Capture is optional: a failed
/// write is counted and logged with an error type only (never prompt or body text), and forwarding carries on.
/// The loop ends when the observer completes its channel at stop; items already queued are still written. This is the only
/// reader of the queue: it discards a conversation when consent was withdrawn after that conversation started.
/// </summary>
internal sealed class AiProxyCaptureConsumer(
    ChannelReader<ProxyObservedConversation> completed,
    IBoltOnHostFileConnectionFactory connectionFactory,
    AiProxyCaptureSettings settings,
    AiProxyCaptureConsent consent,
    ILogger logger,
    TimeProvider? time = null,
    Func<DbConnection, DbTransaction, CancellationToken, Task>? validateStore = null,
    AiProxyCaptureDiagnostics? diagnostics = null)
{
    internal static readonly EventId CaptureFailedEvent = new(42112, "AceOutpostProxyCaptureFailed");

    private readonly TimeProvider clock = time ?? TimeProvider.System;
    private int captured;
    private int failed;

    internal int Captured => Volatile.Read(ref captured);
    internal int Failed => Volatile.Read(ref failed);

    internal async Task RunAsync(CancellationToken cancellationToken)
    {
        try
        {
            await foreach (var observed in completed.ReadAllAsync(cancellationToken).ConfigureAwait(false))
            {
                await CaptureOneAsync(observed, cancellationToken).ConfigureAwait(false);
            }
        }
        catch (OperationCanceledException) when (cancellationToken.IsCancellationRequested)
        {
            // Stop budget exhausted: queued items that were not written are dropped, as the capture contract allows.
        }
    }

    internal async Task CaptureOneAsync(ProxyObservedConversation observed, CancellationToken cancellationToken)
    {
        try
        {
            if (!consent.StillCovers(observed.ConsentNumber))
            {
                return;
            }

            var unit = AiProxyCaptureMapper.Map(observed, settings, clock.GetUtcNow());
            await using var connection = await connectionFactory.OpenAsync(cancellationToken).ConfigureAwait(false);
            var result = await AiProxyCaptureStore.WriteAsync(connection, unit, cancellationToken, validateStore,
                () => consent.StillCovers(observed.ConsentNumber)).ConfigureAwait(false);
            if (result == ProxyCaptureWriteResult.Withdrawn)
            {
                return;
            }

            if (result == ProxyCaptureWriteResult.Captured)
            {
                Interlocked.Increment(ref captured);
                diagnostics?.Record(observed.Route, observed.Protocol, AiProxyCaptureEvent.StoreWritten);
                return;
            }

            Interlocked.Increment(ref failed);
            diagnostics?.Record(observed.Route, observed.Protocol, AiProxyCaptureEvent.StoreRefused);
            logger.LogWarning(CaptureFailedEvent, "AI Proxy capture was not stored: {Result}", result);
        }
        catch (OperationCanceledException) when (cancellationToken.IsCancellationRequested)
        {
            throw;
        }
        catch (Exception exception)
        {
            Interlocked.Increment(ref failed);
            diagnostics?.Record(observed.Route, observed.Protocol, AiProxyCaptureEvent.StoreFailed);
            logger.LogWarning(CaptureFailedEvent, "AI Proxy capture was not stored: {ErrorType}", exception.GetType().Name);
        }
    }
}
