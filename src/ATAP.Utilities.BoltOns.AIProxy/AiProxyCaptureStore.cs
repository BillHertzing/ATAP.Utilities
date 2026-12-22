using System;
using System.Collections.Generic;
using System.Data;
using System.Data.Common;
using System.Globalization;
using System.Linq;
using System.Security.Cryptography;
using System.Text;
using System.Text.Json;
using System.Threading;
using System.Threading.Tasks;

namespace ATAP.Utilities.BoltOns.AIProxy;

internal sealed record ProxyCaptureExchange(
    Guid ExchangeId, Guid IdempotencyKey, string Harness, string? HarnessVersion,
    string Provider, string? Model, string? ModelVersion, string? Effort, string? ConversationId,
    string? SessionId, string CorrelationId, string EndpointClassification, string ConsentVersion,
    DateTimeOffset StartedAtUtc, DateTimeOffset RecordedAtUtc, Guid DeviceInstallationId, Guid? SourceDeviceDatabaseFileId);

internal sealed record ProxyCaptureAttempt(
    Guid AttemptId, int Ordinal, string OutcomeCode, int? ProviderStatusCode,
    DateTimeOffset StartedAtUtc, DateTimeOffset CompletedAtUtc, long? ResponseByteCount, long? ResponseChunkCount);

internal sealed record ProxyCapturePrompt(string SanitizedPrompt, string ClassificationCode, DateTimeOffset RecordedAtUtc);
internal sealed record ProxyCaptureTag(Guid ExchangeTagId, int Ordinal, string CanonicalCode, string SubmittedTagText);
internal sealed record ProxyCaptureUsage(
    long? RequestTokens, long? ResponseTokens, long? CacheTokens, string AvailabilityCode,
    string? AvailabilityReason, bool ProviderReported, DateTimeOffset RecordedAtUtc);
internal sealed record ProxyCaptureMetric(
    Guid MetricId, int Ordinal, string DirectionCode, string MetricCode, string NumericValue,
    string? SourceField, bool ProviderReported, DateTimeOffset RecordedAtUtc);

internal sealed record ProxyCapturePayload(
    string ProtocolCode, string? HeaderMetadataJson, string? ContentType, string? ContentEncoding,
    string? BodyFormatCode, byte[]? BodyBytes, long? ObservedByteCount, string CaptureStatusCode,
    string? CaptureReasonCode, DateTimeOffset CapturedAtUtc);

internal sealed record ProxyCaptureRequest(
    ProxyCapturePayload Payload, string? Method, string? Scheme, string? Authority, string? Path);
internal sealed record ProxyCaptureResponse(ProxyCapturePayload Payload, int? StatusCode, string? ProviderRequestId);

/// <summary>One caller-approved local attempt. Prompts, tags and exchange fields are immutable across attempts.</summary>
internal sealed record ProxyCaptureUnit(
    ProxyCaptureExchange Exchange, ProxyCaptureAttempt Attempt, ProxyCapturePrompt? Prompt,
    IReadOnlyList<ProxyCaptureTag> Tags, ProxyCaptureRequest? Request, ProxyCaptureResponse? Response,
    ProxyCaptureUsage Usage, IReadOnlyList<ProxyCaptureMetric> Metrics);

internal enum ProxyCaptureWriteResult
{
    Captured,
    ExactReplay,
    Conflict,
    /// <summary>The caller's permission ended before the write; nothing was stored.</summary>
    Withdrawn,
}

/// <summary>
/// Persists one complete unit on an open, caller-admitted SQLite connection at schema version 3.
/// A new exchange also gets its device-only upload row (state NotEnqueued, keyed by the exchange's IdempotencyKey) in
/// the same transaction. The caller owns policy, sanitizing, file identity, connection lifetime and any retry.
/// </summary>
internal static class AiProxyCaptureStore
{
    private const long ApplicationId = AiProxyStoreSchema.ApplicationId;
    private const long SchemaVersion = AiProxyStoreSchema.SchemaVersion;
    internal const string ClassifiedTagNamespace = "f037455a-ce98-4d9f-8f30-3d8bcc04f6cc";
    internal const string ClassifiedTagNamespaceCode = "aisupervisor-classified";

    internal static async Task<ProxyCaptureWriteResult> WriteAsync(
        DbConnection connection, ProxyCaptureUnit unit, CancellationToken cancellationToken,
        Func<DbConnection, DbTransaction, CancellationToken, Task>? validateStore = null, Func<bool>? mayWrite = null)
    {
        ArgumentNullException.ThrowIfNull(connection);
        ArgumentNullException.ThrowIfNull(unit);
        if (connection.State != ConnectionState.Open)
        {
            throw new InvalidOperationException("Capture requires an open SQLite connection.");
        }

        cancellationToken.ThrowIfCancellationRequested();
        // Snapshot the body buffers and the collections before any asynchronous operation.
        var rows = CaptureRows.Create(unit);
        await using var transaction = await connection.BeginTransactionAsync(IsolationLevel.Serializable, cancellationToken).ConfigureAwait(false);
        var db = new CaptureTransaction(connection, transaction, cancellationToken);
        await db.ValidateAsync(validateStore).ConfigureAwait(false);
        // Opening, waiting for the write lock and validating can take time, so permission is asked after them.
        if (mayWrite?.Invoke() == false)
        {
            return ProxyCaptureWriteResult.Withdrawn;
        }

        var exchangeState = await db.CheckIdentityAsync(
            """
            SELECT ExchangeId, IdempotencyKey, CanonicalEnvelopeHash
            FROM main.AISupervisorExchange
            WHERE ExchangeId = $p0 OR IdempotencyKey = $p1
            """, rows.ExchangeId, rows.IdempotencyKey, rows.ExchangeHash).ConfigureAwait(false);
        if (exchangeState == IdentityState.Conflict)
        {
            return ProxyCaptureWriteResult.Conflict;
        }

        var attemptState = await db.CheckIdentityAsync(
            """
            SELECT AttemptId, ExchangeId, CanonicalAttemptHash
            FROM main.AISupervisorAttempt
            WHERE AttemptId = $p0 OR (ExchangeId = $p1 AND AttemptOrdinal = $p2)
            """, rows.AttemptId, rows.ExchangeId, rows.AttemptHash, rows.AttemptOrdinal).ConfigureAwait(false);
        if (attemptState != IdentityState.New)
        {
            return attemptState == IdentityState.Match && exchangeState == IdentityState.Match
                ? ProxyCaptureWriteResult.ExactReplay
                : ProxyCaptureWriteResult.Conflict;
        }

        if (exchangeState == IdentityState.New)
        {
            await db.InsertAsync(rows.Exchange).ConfigureAwait(false);
            if (rows.Prompt is not null)
            {
                await db.InsertAsync(rows.Prompt).ConfigureAwait(false);
            }

            foreach (var tag in rows.Tags)
            {
                await db.InsertTagAsync(rows.ExchangeId, tag, rows.ExchangeRecordedAtUtc).ConfigureAwait(false);
            }

            // Device-only upload tracking; never part of the canonical hashes.
            await db.InsertAsync(new Row("AISupervisorUpload",
                ("ExchangeId", rows.ExchangeId), ("IdempotencyKey", rows.IdempotencyKey), ("StateCode", "NotEnqueued"),
                ("AttemptCount", 0), ("CreatedAtUtc", rows.ExchangeRecordedAtUtc))).ConfigureAwait(false);
        }

        await db.InsertAsync(rows.Attempt).ConfigureAwait(false);
        foreach (var row in rows.AttemptChildren)
        {
            await db.InsertAsync(row).ConfigureAwait(false);
        }

        // Do not return a cancellation between a successful commit and its result.
        cancellationToken.ThrowIfCancellationRequested();
        await transaction.CommitAsync(CancellationToken.None).ConfigureAwait(false);
        return ProxyCaptureWriteResult.Captured;
    }

    private enum IdentityState { New, Match, Conflict }

    private sealed class CaptureTransaction(DbConnection connection, DbTransaction transaction, CancellationToken cancellationToken)
    {
        internal async Task ValidateAsync(Func<DbConnection, DbTransaction, CancellationToken, Task>? validateStore)
        {
            if (await ReadScalarAsync("PRAGMA foreign_keys").ConfigureAwait(false) is not 1L)
            {
                throw new InvalidOperationException("Capture requires SQLite foreign keys.");
            }

            if (validateStore is not null)
            {
                await validateStore(connection, transaction, cancellationToken).ConfigureAwait(false);
                return;
            }

            if (!Equals(await ReadScalarAsync("PRAGMA main.application_id").ConfigureAwait(false), ApplicationId) ||
                !Equals(await ReadScalarAsync("PRAGMA main.user_version").ConfigureAwait(false), SchemaVersion))
            {
                throw new InvalidOperationException("Capture requires the private SQLite schema version 3 or a validated K-01 store.");
            }
        }

        private async Task<object?> ReadScalarAsync(string sql)
        {
            using var command = Command(sql);
            return await command.ExecuteScalarAsync(cancellationToken).ConfigureAwait(false);
        }

        internal async Task<IdentityState> CheckIdentityAsync(
            string sql, string expectedId, string expectedParent, byte[] expectedHash, int? ordinal = null)
        {
            using var command = ordinal is { } value
                ? Command(sql, expectedId, expectedParent, value)
                : Command(sql, expectedId, expectedParent);
            await using var reader = await command.ExecuteReaderAsync(cancellationToken).ConfigureAwait(false);
            if (!await reader.ReadAsync(cancellationToken).ConfigureAwait(false))
            {
                return IdentityState.New;
            }

            bool exact = string.Equals(reader.GetString(0), expectedId, StringComparison.Ordinal) &&
                         string.Equals(reader.GetString(1), expectedParent, StringComparison.Ordinal) &&
                         CryptographicOperations.FixedTimeEquals(reader.GetFieldValue<byte[]>(2), expectedHash);
            return exact && !await reader.ReadAsync(cancellationToken).ConfigureAwait(false)
                ? IdentityState.Match
                : IdentityState.Conflict;
        }

        internal async Task InsertAsync(Row row)
        {
            // Table and column identifiers come only from the private row definitions below.
            string parameters = string.Join(", ", Enumerable.Range(0, row.Fields.Length).Select(ParameterName));
            string columns = string.Join(", ", row.Fields.Select(field => field.Name));
            using var command = Command($"INSERT INTO main.{row.Table} ({columns}) VALUES ({parameters})",
                row.Fields.Select(field => field.Value).ToArray());
            _ = await command.ExecuteNonQueryAsync(cancellationToken).ConfigureAwait(false);
        }

        internal async Task InsertTagAsync(string exchangeId, ProxyCaptureTag tag, string recordedAtUtc)
        {
            using var insert = Command(
                """
                INSERT INTO main.AceTag (TagId, TagNamespaceId, TagCode, FirstRecordedAtUtc)
                VALUES ($p0, $p1, $p2, $p3)
                ON CONFLICT (TagNamespaceId, TagCode) DO NOTHING
                """, Guid.NewGuid().ToString("D"), ClassifiedTagNamespace, tag.CanonicalCode, recordedAtUtc);
            _ = await insert.ExecuteNonQueryAsync(cancellationToken).ConfigureAwait(false);
            using var lookup = Command(
                "SELECT TagId FROM main.AceTag WHERE TagNamespaceId = $p0 AND TagCode = $p1",
                ClassifiedTagNamespace, tag.CanonicalCode);
            string tagId = await lookup.ExecuteScalarAsync(cancellationToken).ConfigureAwait(false) as string
                ?? throw new InvalidOperationException("The capture tag could not be resolved.");
            await InsertAsync(new Row("AISupervisorExchangeTag",
                ("ExchangeTagId", Id(tag.ExchangeTagId)), ("ExchangeId", exchangeId), ("Ordinal", tag.Ordinal),
                ("TagId", tagId), ("SubmittedTagText", tag.SubmittedTagText))).ConfigureAwait(false);
        }

        private DbCommand Command(string sql, params object?[] values)
        {
            var command = connection.CreateCommand();
            try
            {
                command.Transaction = transaction;
                command.CommandText = sql;
                for (int i = 0; i < values.Length; i++)
                {
                    var parameter = command.CreateParameter();
                    parameter.ParameterName = ParameterName(i);
                    parameter.Value = values[i] ?? DBNull.Value;
                    command.Parameters.Add(parameter);
                }

                return command;
            }
            catch
            {
                command.Dispose();
                throw;
            }
        }

        private static string ParameterName(int ordinal) => "$p" + ordinal.ToString(CultureInfo.InvariantCulture);
    }

    private sealed record CaptureRows(
        string ExchangeId, string IdempotencyKey, byte[] ExchangeHash, string ExchangeRecordedAtUtc, Row Exchange,
        Row? Prompt, ProxyCaptureTag[] Tags, string AttemptId, int AttemptOrdinal, byte[] AttemptHash,
        Row Attempt, IReadOnlyList<Row> AttemptChildren)
    {
        internal static CaptureRows Create(ProxyCaptureUnit unit)
        {
            var exchange = unit.Exchange;
            var attempt = unit.Attempt;
            var usage = unit.Usage;
            string exchangeId = Id(exchange.ExchangeId);
            string key = Id(exchange.IdempotencyKey);
            string attemptId = Id(attempt.AttemptId);
            string exchangeTime = Timestamp(exchange.RecordedAtUtc);
            var tags = unit.Tags.OrderBy(tag => tag.Ordinal).ThenBy(tag => tag.ExchangeTagId).ToArray();
            var metrics = unit.Metrics.OrderBy(metric => metric.Ordinal).ThenBy(metric => metric.MetricId);

            var exchangeRow = new Row("AISupervisorExchange",
                ("ExchangeId", exchangeId), ("IdempotencyKey", key), ("Harness", exchange.Harness),
                ("HarnessVersion", exchange.HarnessVersion), ("Provider", exchange.Provider), ("Model", exchange.Model),
                ("ModelVersion", exchange.ModelVersion), ("Effort", exchange.Effort),
                ("ConversationId", exchange.ConversationId), ("SessionId", exchange.SessionId),
                ("CorrelationId", exchange.CorrelationId), ("EndpointClassification", exchange.EndpointClassification),
                ("ConsentVersion", exchange.ConsentVersion), ("StartedAtUtc", Timestamp(exchange.StartedAtUtc)),
                ("RecordedAtUtc", exchangeTime), ("DeviceInstallationId", Id(exchange.DeviceInstallationId)),
                ("SourceDeviceDatabaseFileId", exchange.SourceDeviceDatabaseFileId is { } fileId ? Id(fileId) : null));
            var prompt = unit.Prompt is { } p ? new Row("AISupervisorPrompt",
                ("ExchangeId", exchangeId), ("SanitizedPrompt", p.SanitizedPrompt),
                ("PromptHash", SHA256.HashData(Encoding.UTF8.GetBytes(p.SanitizedPrompt))),
                ("ClassificationCode", p.ClassificationCode), ("RecordedAtUtc", Timestamp(p.RecordedAtUtc))) : null;
            byte[] exchangeHash = Digest("exchange", exchangeRow.CanonicalValues(), prompt?.CanonicalValues(),
                tags.Select(tag => new object?[] { Id(tag.ExchangeTagId), tag.Ordinal, tag.CanonicalCode, tag.SubmittedTagText }).ToArray());

            var attemptRow = new Row("AISupervisorAttempt",
                ("AttemptId", attemptId), ("ExchangeId", exchangeId), ("AttemptOrdinal", attempt.Ordinal),
                ("OutcomeCode", attempt.OutcomeCode), ("ProviderStatusCode", attempt.ProviderStatusCode),
                ("StartedAtUtc", Timestamp(attempt.StartedAtUtc)), ("CompletedAtUtc", Timestamp(attempt.CompletedAtUtc)),
                ("ResponseByteCount", attempt.ResponseByteCount), ("ResponseChunkCount", attempt.ResponseChunkCount));
            var children = new List<Row>
            {
                new("AISupervisorUsage",
                    ("AttemptId", attemptId), ("RequestTokens", usage.RequestTokens), ("ResponseTokens", usage.ResponseTokens),
                    ("AvailabilityCode", usage.AvailabilityCode), ("AvailabilityReason", usage.AvailabilityReason),
                    ("ProviderReported", usage.ProviderReported ? 1 : 0), ("RecordedAtUtc", Timestamp(usage.RecordedAtUtc)),
                    ("CacheTokens", usage.CacheTokens))
            };
            if (unit.Request is { } request)
            {
                children.Add(PayloadRow("AISupervisorRequest", attemptId, request.Payload,
                    ("Method", request.Method), ("Scheme", request.Scheme), ("Authority", request.Authority),
                    ("Path", request.Path)));
            }

            if (unit.Response is { } response)
            {
                children.Add(PayloadRow("AISupervisorResponse", attemptId, response.Payload,
                    ("StatusCode", response.StatusCode), ("ProviderRequestId", response.ProviderRequestId)));
            }

            children.AddRange(metrics.Select(metric => new Row("AISupervisorMetric",
                ("MetricId", Id(metric.MetricId)), ("AttemptId", attemptId), ("MetricOrdinal", metric.Ordinal),
                ("DirectionCode", metric.DirectionCode), ("MetricCode", metric.MetricCode),
                ("NumericValue", metric.NumericValue), ("SourceField", metric.SourceField),
                ("ProviderReported", metric.ProviderReported ? 1 : 0), ("RecordedAtUtc", Timestamp(metric.RecordedAtUtc)))));
            byte[] attemptHash = Digest("attempt", attemptRow.CanonicalValues(), children.Select(row => row.CanonicalValues()).ToArray());
            return new(exchangeId, key, exchangeHash, exchangeTime, exchangeRow.With("CanonicalEnvelopeHash", exchangeHash),
                prompt, tags, attemptId, attempt.Ordinal, attemptHash, attemptRow.With("CanonicalAttemptHash", attemptHash), children);
        }

        private static Row PayloadRow(string table, string attemptId, ProxyCapturePayload payload,
            params (string Name, object? Value)[] directionFields)
        {
            byte[]? body = payload.BodyBytes?.ToArray();
            return new Row(table,
                [
                    ("AttemptId", attemptId), ("ProtocolCode", payload.ProtocolCode), .. directionFields,
                    ("HeaderMetadataJson", payload.HeaderMetadataJson), ("ContentType", payload.ContentType),
                    ("ContentEncoding", payload.ContentEncoding), ("BodyFormatCode", payload.BodyFormatCode),
                    ("BodyBytes", body), ("ObservedByteCount", payload.ObservedByteCount), ("StoredByteCount", body?.LongLength),
                    ("BodySha256", body is null ? null : SHA256.HashData(body)),
                    ("CaptureStatusCode", payload.CaptureStatusCode), ("CaptureReasonCode", payload.CaptureReasonCode),
                    ("CapturedAtUtc", Timestamp(payload.CapturedAtUtc))
                ]);
        }
    }

    private sealed record Row
    {
        internal Row(string table, params (string Name, object? Value)[] fields) => (Table, Fields) = (table, fields);
        internal string Table { get; }
        internal (string Name, object? Value)[] Fields { get; }
        internal Row With(string name, object? value) => new(Table, [.. Fields, (name, value)]);

        // Include table identity to distinguish missing rows and gather payload metadata
        // into the hash while representing body bytes through their SHA-256 digest.
        internal object?[] CanonicalValues() =>
            [Table, .. Fields.Where(field => field.Name != "BodyBytes").Select(field => field.Value)];
    }

    private static byte[] Digest(string domain, params object?[] rows) =>
        SHA256.HashData(JsonSerializer.SerializeToUtf8Bytes(new object?[] { "AceOutpost.ProxyCapture.v1", domain, rows }));

    private static string Id(Guid value) =>
        value != Guid.Empty ? value.ToString("D") : throw new ArgumentException("Capture identifiers must be nonempty.");

    private static string Timestamp(DateTimeOffset value) => value.UtcDateTime.ToString("O", CultureInfo.InvariantCulture);
}
