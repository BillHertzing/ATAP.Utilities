using System;
using System.Diagnostics;
using System.Text.Json;
using System.Threading;
using System.Threading.Tasks;
using ATAP.Utilities.BoltOnFoundation;
using Microsoft.Extensions.Logging;

namespace ATAP.Utilities.BoltOns.AIProxy;

internal sealed class AiProxyAdmissionLifecycle(
    IAceOutpostProxyTrustAdmission trustAdmission,
    IBoltOnHostFileConnectionFactory connectionFactory,
    AceOutpostProxyOptions options,
    AceOutpostProxyRoutePolicy policy,
    ILogger<AiProxyAdmissionLifecycle> logger,
    string releaseVersion,
    AiProxyHostedTier hostedTier,
    AiProxyCaptureSettings capture,
    AiProxyCaptureConsent consent,
    IBoltOnUploadOutbox? outbox,
    TimeProvider clock) : IBoltOnLifecycle, IAsyncDisposable
{
    // Capture bounds: HTTP body or WebSocket exchange bytes, concurrent observed sessions and queued exchanges.
    // Long chats send their whole history: requests above 1 MiB are normal. A larger message is skipped, not kept.
    internal const int CaptureMaximumBytes = 4 * 1024 * 1024;
    internal const int CaptureMaximumSessions = 64;
    internal const int CaptureQueueCapacity = 256;
    // Capture is optional and runs inside Core: captured text may hold about 64 MiB in total. The limits are separate, so
    // conversations waiting for a slow store do not take the space, and so the token counts, of the running ones.
    internal const long CaptureMaximumRunningBytes = 48 * 1024 * 1024;
    internal const long CaptureMaximumWaitingBytes = 16 * 1024 * 1024;
    private static readonly TimeSpan CaptureDrainBudget = TimeSpan.FromSeconds(2);
    private static readonly TimeSpan ConsentInterval = TimeSpan.FromSeconds(1);

    /// <summary>Capture can run here. Whether it does run depends on consent, which is asked at every step.</summary>
    internal bool IsCaptureAvailable => capture.IsAvailable && outbox is not null;
    private Task? captureLoop;
    private Task? consentLoop;
    private Task? uploadLoop;
    private CancellationTokenSource? captureStop;
    private AiProxyCaptureDiagnostics? captureDiagnostics;

    internal static readonly EventId GateEvent = new(42110, "AceOutpostProxyAdmission");
    internal static readonly EventId ReadyEvent = new(42111, "AceOutpostProxyListenerReady");

    private readonly Lock sync = new();
    private readonly CancellationTokenSource shutdown = new();
    private readonly Guid activationId = Guid.NewGuid();
    private Task? start;
    private Task? stop;
    private OwnedRuntime? active;

    public ValueTask StartAsync(CancellationToken cancellationToken)
    {
        lock (sync)
        {
            if (start is not null || stop is not null)
            {
                throw new InvalidOperationException("Create a new AI Proxy admission lifecycle for each activation.");
            }

            start = StartCoreAsync(cancellationToken);
            return new ValueTask(start);
        }
    }

    public ValueTask StopAsync(CancellationToken cancellationToken)
    {
        lock (sync)
        {
            stop ??= StopCoreAsync();
            return new ValueTask(stop.WaitAsync(cancellationToken));
        }
    }

    public ValueTask DisposeAsync() => StopAsync(CancellationToken.None);

    private async Task StartCoreAsync(CancellationToken cancellationToken)
    {
        using var linked = CancellationTokenSource.CreateLinkedTokenSource(cancellationToken, shutdown.Token);
        ProxyTrustResult? admission = null;
        OwnedRuntime? candidate = null;
        var reported = false;
        try
        {
            // Release the StartAsync state lock before the synchronous host borrow so StopAsync can cancel it.
            await Task.CompletedTask.ConfigureAwait(ConfigureAwaitOptions.ForceYielding);
            linked.Token.ThrowIfCancellationRequested();
            var validatedStore = await AiProxyK01StoreValidator.ValidateAsync(connectionFactory, hostedTier, linked.Token)
                .ConfigureAwait(false);

            if (trustAdmission is AceOutpostProxyProductionTrust heldTrust && !heldTrust.CanAcquireHeldDevelopment(releaseVersion))
                throw new InvalidOperationException("The selected AI Proxy tier trust route is unavailable.");

            linked.Token.ThrowIfCancellationRequested();
            admission = await trustAdmission.AcquireAsync(releaseVersion, linked.Token).ConfigureAwait(false);
            if (admission.Trust is null || !admission.CaChallengeVerified || admission.ClientStatus is not ["PASS", "PASS", "PASS"])
            {
                LogGate(false, admission.ReasonCode, admission.ClientStatus, admission.CaChallengeVerified);
                reported = true;
                throw new InvalidOperationException("The AI Proxy protected admission checks failed.");
            }

            AiProxyCaptureObserver? observer = null;
            if (IsCaptureAvailable)
            {
                captureDiagnostics = new AiProxyCaptureDiagnostics(logger, clock);
                observer = new AiProxyCaptureObserver(CaptureMaximumBytes, CaptureMaximumSessions,
                    CaptureQueueCapacity, AiProxyCaptureSettings.Observes, consent, captureDiagnostics,
                    CaptureMaximumRunningBytes, CaptureMaximumWaitingBytes);
            }
            else if (consent.IsAccepted())
            {
                logger.LogWarning(AiProxyCaptureConsumer.CaptureFailedEvent, "AI Proxy capture is accepted but inactive: {Reason}",
                    capture.IsAvailable ? "OutboxUnavailable" : "DeviceInstallationUnavailable");
            }

            var runtime = new TitaniumAceOutpostProxyRuntime(options, policy, admission.Trust.Adapters, observer);
            candidate = new OwnedRuntime(runtime, admission.Trust);
            linked.Token.ThrowIfCancellationRequested();
            LogGate(true, "OK", admission.ClientStatus, admission.CaChallengeVerified);
            var lifecycle = new AiProxyLifecycle(connectionFactory, validatedStore, runtime.Start, runtime.StopAsync);
            await lifecycle.StartAsync(linked.Token).ConfigureAwait(false);

            lock (sync)
            {
                linked.Token.ThrowIfCancellationRequested();
                LogReady();
                active = candidate;
                candidate = null;
                if (observer is not null)
                {
                    captureStop = new CancellationTokenSource();
                    var consumer = new AiProxyCaptureConsumer(observer.Completed, connectionFactory, capture, consent, logger, clock,
                        validatedStore.ValidateCaptureConnectionAsync, captureDiagnostics);
                    var token = captureStop.Token;
                    captureLoop = Task.Run(() => consumer.RunAsync(token), CancellationToken.None);
                    var upload = new AiProxyOutboxRelay(connectionFactory, outbox!, capture, consent, logger, clock);
                    var uploadToken = shutdown.Token;
                    uploadLoop = Task.Run(() => upload.RunAsync(uploadToken), CancellationToken.None);
                    consentLoop = Task.Run(() => WatchConsentAsync(observer, clock, uploadToken), CancellationToken.None);
                }
            }
        }
        catch
        {
            if (!reported)
            {
                LogGate(false, linked.IsCancellationRequested ? "CANCELED" : admission?.Trust is null ? "ADMISSION_UNAVAILABLE" : "START_FAILED",
                    admission?.ClientStatus ?? ["SKIP", "SKIP", "SKIP"], admission?.CaChallengeVerified ?? false);
            }

            if (candidate is not null)
            {
                await DisposeCandidateAsync(candidate).ConfigureAwait(false);
            }
            else if (admission?.Trust is { } unattached)
            {
                try { await unattached.DisposeAsync().ConfigureAwait(false); }
                catch { /* Keep potentially sensitive native diagnostics out of the optional startup exception. */ }
            }

            captureDiagnostics?.Dispose();
            captureDiagnostics = null;
            throw new InvalidOperationException("The AI Proxy did not reach protected listener readiness.");
        }
    }

    // Without this question, a conversation with no traffic would not notice a quick withdrawal and new acceptance.
    internal static async Task WatchConsentAsync(AiProxyCaptureObserver observer, TimeProvider clock, CancellationToken cancellationToken)
    {
        using var timer = new PeriodicTimer(ConsentInterval, clock);
        try
        {
            while (await timer.WaitForNextTickAsync(cancellationToken).ConfigureAwait(false))
            {
                observer.DropWithdrawn();
            }
        }
        catch (OperationCanceledException) when (cancellationToken.IsCancellationRequested)
        {
            // Stopping: the consumer still asks before every write.
        }
    }

    private async Task StopCoreAsync()
    {
        shutdown.Cancel();
        if (start is not null)
        {
            try { await start.ConfigureAwait(false); }
            catch (InvalidOperationException) { /* Start already reported a sanitized admission result. */ }
        }

        try
        {
            if (active is { } running)
            {
                active = null;
                try { await running.DisposeAsync().ConfigureAwait(false); }
                catch { throw new InvalidOperationException("The AI Proxy resources did not close cleanly."); }
                finally { await DrainCaptureAsync().ConfigureAwait(false); }
            }
        }
        finally
        {
            captureDiagnostics?.Dispose();
            captureDiagnostics = null;
            shutdown.Dispose();
        }
    }

    // The runtime's disposal stops the observer, which completes its channel; the consumer then writes what is queued.
    private async Task DrainCaptureAsync()
    {
        if (captureLoop is not { } loop || captureStop is not { } stopSource)
        {
            return;
        }

        try
        {
            stopSource.CancelAfter(CaptureDrainBudget);
            await loop.ConfigureAwait(false);
        }
        catch
        {
            // Capture is optional; its failures never fail the stop.
        }
        finally
        {

            if (consentLoop is { } watch)
            {
                await watch.ConfigureAwait(ConfigureAwaitOptions.SuppressThrowing);
            }

            if (uploadLoop is { } upload)
            {
                await upload.ConfigureAwait(ConfigureAwaitOptions.SuppressThrowing);
            }
            stopSource.Dispose();
            consentLoop = null;
            uploadLoop = null;
            captureLoop = null;
            captureStop = null;
        }
    }

    private static async ValueTask DisposeCandidateAsync(OwnedRuntime candidate)
    {
        try { await candidate.DisposeAsync().ConfigureAwait(false); }
        catch { /* Resource owners are disposed in order without sending raw native diagnostics to Core. */ }
    }

    private void LogGate(bool passed, string reason, string[] statuses, bool caVerified)
    {
        var safeStatuses = statuses.Length == AceOutpostProxyProductionBinding.ClientLabels.Count
            ? statuses
            : ["SKIP", "SKIP", "SKIP"];
        var json = JsonSerializer.Serialize(new
        {
            schemaVersion = 1,
            productCode = AceOutpostProxyProductionBinding.ProductCode,
            releaseVersion,
            activationId,
            processId = Environment.ProcessId,
            processStartedUtc = CurrentProcessStartUtc(),
            occurredUtc = DateTimeOffset.UtcNow,
            result = passed ? "PASS" : "FAIL",
            reasonCode = reason is "OK" or "BINDING_INVALID" or "CREDENTIAL_UNAVAILABLE" or "CA_UNAVAILABLE" or
                "CANCELED" or "TIMEOUT" or "ADMISSION_UNAVAILABLE" or "START_FAILED" ? reason : "ADMISSION_UNAVAILABLE",
            clients = new System.Collections.Generic.Dictionary<string, string>(StringComparer.Ordinal)
            {
                ["claude-code"] = ClientStatus(safeStatuses[0]),
                ["codex"] = ClientStatus(safeStatuses[1]),
                ["claude-desktop"] = ClientStatus(safeStatuses[2]),
            },
            caChallengeVerified = caVerified,
            bootstrapDisabled = true,
        });
        logger.Log(passed ? LogLevel.Information : LogLevel.Warning, GateEvent, "AceOutpost.ProxyAdmission {Payload}", json);
    }

    private void LogReady()
    {
        var json = JsonSerializer.Serialize(new
        {
            schemaVersion = 1,
            productCode = AceOutpostProxyProductionBinding.ProductCode,
            releaseVersion,
            activationId,
            processId = Environment.ProcessId,
            processStartedUtc = CurrentProcessStartUtc(),
            occurredUtc = DateTimeOffset.UtcNow,
            result = "PASS",
            listener = FormattableString.Invariant($"{AceOutpostProxyOptions.DefaultListenAddress}:{options.Port}"),
        });
        logger.LogInformation(ReadyEvent, "AceOutpost.ProxyListenerReady {Payload}", json);
    }

    private static string ClientStatus(string status) => status is "PASS" or "FAIL" ? status : "SKIP";

    private static DateTime CurrentProcessStartUtc()
    {
        using var process = Process.GetCurrentProcess();
        return process.StartTime.ToUniversalTime();
    }

    private sealed class OwnedRuntime(TitaniumAceOutpostProxyRuntime runtime, ProxyOwnedTrust trust) : IAsyncDisposable
    {
        public async ValueTask DisposeAsync()
        {
            try { await runtime.DisposeAsync().ConfigureAwait(false); }
            finally { await trust.DisposeAsync().ConfigureAwait(false); }
        }
    }
}
