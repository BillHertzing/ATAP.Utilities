using System;
using System.Collections.Generic;
using System.Data.Common;
using System.Globalization;
using System.IO;
using System.Security.Cryptography;
using System.Threading;
using System.Threading.Tasks;
using ATAP.Utilities.BoltOnFoundation;
using Microsoft.Extensions.Logging;

namespace ATAP.Utilities.BoltOns.AIProxy;

/// <summary>
/// Two separate jobs over the durable Proxy rows. Clearing records Core's outcomes and lets Core delete its copies; it
/// always runs, also without consent and for rows captured under earlier terms. Handing over gives rows to Core and needs
/// consent to the current terms, asked directly before each row. Each job reads its own batch, so neither blocks the other.
/// </summary>
internal sealed class AiProxyOutboxRelay(
    IBoltOnHostFileConnectionFactory connections,
    IBoltOnUploadOutbox outbox,
    AiProxyCaptureSettings capture,
    AiProxyCaptureConsent consent,
    ILogger logger,
    TimeProvider clock)
{
    private const int BatchSize = 32;
    private const string NotEnqueued = "NotEnqueued";
    private const string EnqueueRefused = "EnqueueRefused";
    private static readonly TimeSpan PollInterval = TimeSpan.FromSeconds(5);
    private static readonly TimeSpan FaultDelay = TimeSpan.FromMinutes(1);
    private static readonly TimeSpan HeldDelay = TimeSpan.FromHours(1);

    internal async Task RunAsync(CancellationToken cancellationToken)
    {
        using var timer = new PeriodicTimer(PollInterval, clock);
        try
        {
            do
            {
                try
                {
                    await ReconcileAsync(cancellationToken).ConfigureAwait(false);
                }
                catch (Exception error) when (!cancellationToken.IsCancellationRequested)
                {
                    LogFault(error);
                }
            }
            while (await timer.WaitForNextTickAsync(cancellationToken).ConfigureAwait(false));
        }
        catch (OperationCanceledException) when (cancellationToken.IsCancellationRequested)
        {
            // Committed capture rows remain available for the next activation.
        }
    }

    internal async Task ReconcileAsync(CancellationToken cancellationToken)
    {
        if (!capture.IsAvailable)
        {
            return;
        }

        var now = clock.GetUtcNow();
        await using var db = await connections.OpenAsync(cancellationToken).ConfigureAwait(false);
        await ForEachDueAsync(db, ClearingFilter, ClearRowAsync, now, cancellationToken).ConfigureAwait(false);
        if (consent.IsAccepted())
        {
            await ForEachDueAsync(db, HandOverFilter, HandOverRowAsync, now, cancellationToken).ConfigureAwait(false);
        }
    }

    // A row with a payload hash may have a copy in Core, even when its state still says NotEnqueued: AI Proxy can stop
    // between Core's commit and its own update. A row without a hash was never given to Core.
    private const string ClearingFilter = "AND u.PayloadSha256 IS NOT NULL";
    private const string HandOverFilter =
        "AND e.ConsentVersion = $consent AND u.StateCode NOT IN ('Acknowledged', 'RefusedFinal')";

    private async Task ForEachDueAsync(DbConnection db, string filter,
        Func<DbConnection, ReleaseRow, DateTimeOffset, CancellationToken, Task> action, DateTimeOffset now,
        CancellationToken cancellationToken)
    {
        foreach (var row in await ReadDueAsync(db, filter, now, cancellationToken).ConfigureAwait(false))
        {
            cancellationToken.ThrowIfCancellationRequested();
            try
            {
                await action(db, row, now, cancellationToken).ConfigureAwait(false);
            }
            catch (Exception error) when (!cancellationToken.IsCancellationRequested)
            {
                LogFault(error);
                await DeferAsync(db, row, now + FaultDelay, cancellationToken).ConfigureAwait(false);
            }
        }
    }

    private async Task<List<ReleaseRow>> ReadDueAsync(DbConnection db, string filter, DateTimeOffset now,
        CancellationToken token)
    {
        using var read = Command(db, $"""
            SELECT u.ExchangeId, u.IdempotencyKey, u.StateCode, u.PayloadSha256, e.ConsentVersion
            FROM main.AISupervisorUpload u
            JOIN main.AISupervisorExchange e ON e.ExchangeId = u.ExchangeId AND e.IdempotencyKey = u.IdempotencyKey
            WHERE e.DeviceInstallationId = $device {filter}
              AND u.ExchangeId <> '00000000-0000-0000-0000-000000000000'
              AND u.IdempotencyKey <> '00000000-0000-0000-0000-000000000000'
              AND u.ReleasedAtUtc IS NULL AND u.StateCode <> 'EnqueueRefused'
              AND (u.NextAttemptAtUtc IS NULL OR u.NextAttemptAtUtc <= $now)
            ORDER BY coalesce(u.NextAttemptAtUtc, u.CreatedAtUtc), u.ExchangeId
            LIMIT $limit
            """,
            ("$device", capture.DeviceInstallationId.ToString("D")), ("$consent", AiProxyCaptureSettings.CurrentConsentVersion),
            ("$now", Timestamp(now)), ("$limit", BatchSize));
        var rows = new List<ReleaseRow>(BatchSize);
        await using var reader = await read.ExecuteReaderAsync(token).ConfigureAwait(false);
        while (await reader.ReadAsync(token).ConfigureAwait(false))
        {
            if (Guid.TryParseExact(reader.GetString(0), "D", out var rowId) && rowId != Guid.Empty &&
                Guid.TryParseExact(reader.GetString(1), "D", out var key) && key != Guid.Empty)
            {
                rows.Add(new(rowId, key, reader.GetString(2),
                    reader.IsDBNull(3) ? null : reader.GetFieldValue<byte[]>(3),
                    reader.GetString(4) == AiProxyCaptureSettings.CurrentConsentVersion));
            }
        }
        return rows;
    }

    private async Task ClearRowAsync(DbConnection db, ReleaseRow row, DateTimeOffset now, CancellationToken token)
    {
        if (row.State is "Acknowledged" or "RefusedFinal")
        {
            await ReleaseAsync(db, row, now, token).ConfigureAwait(false);
            return;
        }

        // A row Core does not have stays due when it may be handed over; that job follows at once. Otherwise it is held.
        if (!await RecordCoreStatusAsync(db, row, now, token).ConfigureAwait(false) &&
            !(row.HasCurrentTerms && consent.IsAccepted()))
        {
            await DeferAsync(db, row, now + HeldDelay, token).ConfigureAwait(false);
        }
    }

    private async Task<bool> RecordCoreStatusAsync(DbConnection db, ReleaseRow row, DateTimeOffset now, CancellationToken token)
    {
        var status = MatchingStatus(await outbox.GetStatusAsync([row.Key], token).ConfigureAwait(false), row.Key);
        if (status.State == BoltOnUploadState.NotFound)
        {
            return false;
        }

        await RecordStatusAsync(db, row, status, now, token).ConfigureAwait(false);
        return true;
    }

    private async Task HandOverRowAsync(DbConnection db, ReleaseRow row, DateTimeOffset now, CancellationToken token)
    {
        // Core is asked before the payload is rebuilt or compared, so a copy it already has is always cleared.
        if (row.Digest is not null && await RecordCoreStatusAsync(db, row, now, token).ConfigureAwait(false))
        {
            return;
        }

        // Protect retry identity across a crash between Core's durable commit and the private state update.
        var item = await AiProxyUploadPayload.BuildAsync(db, row.Id, token).ConfigureAwait(false);
        if (item.IdempotencyKey != row.Key)
        {
            throw new InvalidDataException("The upload projection has a different idempotency key.");
        }
        if (row.Digest is { } pinned && !CryptographicOperations.FixedTimeEquals(pinned, item.PayloadSha256))
        {
            await ExecuteAsync(db, """
                UPDATE main.AISupervisorUpload SET StateCode = 'EnqueueRefused',
                    RefusalCode = 'PayloadChanged', NextAttemptAtUtc = NULL
                WHERE ExchangeId = $id AND IdempotencyKey = $key AND PayloadSha256 = $digest
                  AND StateCode NOT IN ('Acknowledged', 'RefusedFinal', 'EnqueueRefused')
                """, token, ("$id", row.Id.ToString("D")), ("$key", row.Key.ToString("D")),
                ("$digest", pinned)).ConfigureAwait(false);
            return;
        }
        if (row.Digest is null)
        {
            var updated = await ExecuteAsync(db, """
                UPDATE main.AISupervisorUpload SET PayloadSha256 = $digest
                WHERE ExchangeId = $id AND IdempotencyKey = $key AND StateCode = 'NotEnqueued' AND PayloadSha256 IS NULL
                """, token, ("$id", row.Id.ToString("D")), ("$key", row.Key.ToString("D")),
                ("$digest", item.PayloadSha256)).ConfigureAwait(false);
            if (updated != 1)
            {
                return;
            }
        }

        row = row with { Digest = item.PayloadSha256 };
        token.ThrowIfCancellationRequested();
        if (!consent.IsAccepted())
        {
            return;
        }

        var result = await outbox.EnqueueAsync(new BoltOnUploadBatch(item.StreamCode, item.PayloadSchemaVersion,
            item.RowId, item.IdempotencyKey, item.Payload, item.PayloadSha256), token).ConfigureAwait(false);
        switch (result.Outcome)
        {
            case BoltOnUploadEnqueueOutcome.Accepted:
            case BoltOnUploadEnqueueOutcome.Duplicate:
                await WriteStatusAsync(db, row, "Pending", null, null, 0, null, now + PollInterval, token)
                    .ConfigureAwait(false);
                break;
            case BoltOnUploadEnqueueOutcome.Throttled:
                await DeferAsync(db, row, now + RetryDelay(result.RetryAfter), token).ConfigureAwait(false);
                break;
            case BoltOnUploadEnqueueOutcome.Conflict:
            case BoltOnUploadEnqueueOutcome.Refused:
                await WriteStatusAsync(db, row, EnqueueRefused, result.Outcome == BoltOnUploadEnqueueOutcome.Conflict
                    ? "CoreEnqueueConflict" : "CoreEnqueueRefused", null, 0, null, null, token).ConfigureAwait(false);
                break;
            default:
                throw new InvalidDataException("Core returned an unknown upload enqueue outcome.");
        }
    }


    private async Task RecordStatusAsync(DbConnection db, ReleaseRow row, BoltOnUploadStatus status,
        DateTimeOffset now, CancellationToken token)
    {
        var (state, refusal) = status.State switch
        {
            BoltOnUploadState.Pending => ("Pending", (string?)null),
            BoltOnUploadState.Sent => ("Sent", null),
            BoltOnUploadState.Acknowledged when status.ReceiptAtUtc is not null => ("Acknowledged", null),
            BoltOnUploadState.RefusedRetryable => ("RefusedRetryable", "CoreRefusedRetryable"),
            BoltOnUploadState.RefusedFinal => ("RefusedFinal", "CoreRefusedFinal"),
            _ => throw new InvalidDataException("Core returned an incomplete or unknown upload status.")
        };
        var terminal = status.State is BoltOnUploadState.Acknowledged or BoltOnUploadState.RefusedFinal;
        var nextCheck = status.NextAttemptAtUtc is { } next && next > now + PollInterval ? next : now + PollInterval;
        // AISupervisorUpload.AttemptCount mirrors Core's last observed upload reservation count.
        // Delayed polls can skip reservations. Polling never creates another provider attempt.
        var uploadAttemptCount = status.AttemptCount;
        var recorded = await WriteStatusAsync(db, row, state, refusal,
            status.State == BoltOnUploadState.Acknowledged ? status.ReceiptAtUtc : null,
            uploadAttemptCount, status.LastAttemptAtUtc, terminal ? now : nextCheck, token).ConfigureAwait(false);
        if (recorded == 1 && state != row.State)
        {
            logger.LogDebug("AI Proxy delivery state {UploadState}. Upload attempts {UploadAttemptCount}.", state, uploadAttemptCount);
        }
        if (terminal && recorded == 1)
        {
            await ReleaseAsync(db, row, now, token).ConfigureAwait(false);
        }
    }

    private async Task ReleaseAsync(DbConnection db, ReleaseRow row, DateTimeOffset now, CancellationToken token)
    {
        var status = MatchingStatus(await outbox.ReleaseAsync([row.Key], token).ConfigureAwait(false), row.Key);
        if (status.State != BoltOnUploadState.NotFound)
        {
            await DeferAsync(db, row, now + FaultDelay, token).ConfigureAwait(false);
            return;
        }
        await ExecuteAsync(db, """
            UPDATE main.AISupervisorUpload SET ReleasedAtUtc = $now, NextAttemptAtUtc = NULL
            WHERE ExchangeId = $id AND IdempotencyKey = $key AND ReleasedAtUtc IS NULL
              AND StateCode IN ('Acknowledged', 'RefusedFinal')
            """, token, ("$now", Timestamp(now)), ("$id", row.Id.ToString("D")),
            ("$key", row.Key.ToString("D"))).ConfigureAwait(false);
    }

    private static Task<int> WriteStatusAsync(DbConnection db, ReleaseRow row, string state, string? reason,
        DateTimeOffset? receipt, int uploadAttemptCount, DateTimeOffset? last, DateTimeOffset? due, CancellationToken token) =>
        ExecuteAsync(db, """
            UPDATE main.AISupervisorUpload SET StateCode = $state, RefusalCode = $reason,
                ReceiptAtUtc = $receipt, AttemptCount = $uploadAttemptCount, LastAttemptAtUtc = $last, NextAttemptAtUtc = $due
            WHERE ExchangeId = $id AND IdempotencyKey = $key AND PayloadSha256 = $digest
              AND StateCode NOT IN ('Acknowledged', 'RefusedFinal', 'EnqueueRefused')
            """, token, ("$state", state), ("$reason", reason), ("$receipt", Timestamp(receipt)),
            ("$uploadAttemptCount", uploadAttemptCount), ("$last", Timestamp(last)), ("$due", Timestamp(due)),
            ("$id", row.Id.ToString("D")), ("$key", row.Key.ToString("D")), ("$digest", row.Digest));

    private static Task<int> DeferAsync(DbConnection db, ReleaseRow row, DateTimeOffset due, CancellationToken token) =>
        ExecuteAsync(db, """
            UPDATE main.AISupervisorUpload SET NextAttemptAtUtc = $due
            WHERE ExchangeId = $id AND IdempotencyKey = $key AND ReleasedAtUtc IS NULL AND StateCode <> 'EnqueueRefused'
            """, token, ("$due", Timestamp(due)), ("$id", row.Id.ToString("D")), ("$key", row.Key.ToString("D")));

    private static BoltOnUploadStatus MatchingStatus(IReadOnlyList<BoltOnUploadStatus> statuses, Guid key) =>
        statuses.Count == 1 && statuses[0].IdempotencyKey == key
            ? statuses[0]
            : throw new InvalidDataException("Core returned an upload status for a different key.");

    private static TimeSpan RetryDelay(TimeSpan? retryAfter) =>
        retryAfter is { } delay && delay > PollInterval ? delay : PollInterval;

    private static string? Timestamp(DateTimeOffset? time) =>
        time?.UtcDateTime.ToString("yyyy-MM-dd'T'HH:mm:ss.fffffff'Z'", CultureInfo.InvariantCulture);

    private void LogFault(Exception error) =>
        logger.LogWarning(AiProxyCaptureConsumer.CaptureFailedEvent,
            "AI Proxy upload reconciliation will retry: {ErrorType}", error.GetType().Name);

    private static async Task<int> ExecuteAsync(DbConnection db, string sql, CancellationToken token,
        params (string Name, object? Value)[] parameters)
    {
        using var command = Command(db, sql, parameters);
        return await command.ExecuteNonQueryAsync(token).ConfigureAwait(false);
    }

    private static DbCommand Command(DbConnection db, string sql, params (string Name, object? Value)[] parameters)
    {
        var command = db.CreateCommand();
        command.CommandText = sql;
        foreach (var (name, value) in parameters)
        {
            var parameter = command.CreateParameter();
            parameter.ParameterName = name;
            parameter.Value = value ?? DBNull.Value;
            command.Parameters.Add(parameter);
        }
        return command;
    }

    private sealed record ReleaseRow(Guid Id, Guid Key, string State, byte[]? Digest, bool HasCurrentTerms);
}
