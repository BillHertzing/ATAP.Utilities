using System;
using System.Collections.Generic;
using System.Data.Common;
using System.Globalization;
using System.IO;
using System.Security.Cryptography;
using System.Text;
using System.Threading;
using System.Threading.Tasks;

namespace ATAP.Utilities.BoltOns.AIProxy;

/// <summary>One canonical AISupervisorExchange upload item: its bytes and their SHA-256.</summary>
internal sealed record AiProxyUploadItem(string StreamCode, int PayloadSchemaVersion, Guid RowId, Guid IdempotencyKey,
    byte[] Payload, byte[] PayloadSha256);

/// <summary>The batch would exceed a per-batch cap. The caller records EnqueueRefused and never sends it truncated.</summary>
internal sealed class AiProxyUploadLimitException(string reasonCode) : InvalidOperationException(reasonCode)
{
    internal string ReasonCode { get; } = reasonCode;
}

/// <summary>
/// Builds the canonical payload of one exchange for the <c>AISupervisorExchange</c> stream, payload schema version 1
/// (Wire-Contract-Proposal section 1.1; option A, one item per request). AI Proxy owns this stream's property order:
/// it is the order written below. Strings escape only <c>"</c>, <c>\</c> and U+0000-U+001F; everything else is literal
/// UTF-8. GUIDs and hex are lower case; times are copied from the store, which writes yyyy-MM-ddTHH:mm:ss.fffffffZ;
/// decimals are exact text strings. No device tag IDs or dictionary rows are sent: each tag goes up as namespace and
/// code. Raw request and response bodies are never part of the payload.
/// </summary>
internal static class AiProxyUploadPayload
{
    internal const string StreamCode = "AISupervisorExchange";
    internal const int PayloadSchemaVersion = 1;
    internal const int MaximumPayloadBytes = 256 * 1024;
    internal const int MaximumTags = 32;
    internal const int MaximumAttempts = 4;
    internal const int MaximumMetricsPerAttempt = 36;

    internal static async Task<AiProxyUploadItem> BuildAsync(DbConnection connection, Guid exchangeId,
        CancellationToken cancellationToken)
    {
        var id = exchangeId.ToString("D");
        var json = new CanonicalJson();
        Guid idempotencyKey;
        await using (var command = Command(connection, """
            SELECT ExchangeId, IdempotencyKey, CanonicalEnvelopeHash, Harness, HarnessVersion, Provider, Model, ModelVersion,
                   Effort, ConversationId, SessionId, CorrelationId, EndpointClassification, ConsentVersion, StartedAtUtc,
                   RecordedAtUtc, DeviceInstallationId
            FROM main.AISupervisorExchange WHERE ExchangeId = $p0
            """, id))
        await using (var reader = await command.ExecuteReaderAsync(cancellationToken).ConfigureAwait(false))
        {
            if (!await reader.ReadAsync(cancellationToken).ConfigureAwait(false))
            {
                throw new InvalidDataException("The exchange to upload does not exist.");
            }

            idempotencyKey = Guid.Parse(reader.GetString(1));
            json.BeginObject();
            json.Property("exchangeId").Guid(reader.GetString(0));
            json.Property("idempotencyKey").Guid(reader.GetString(1));
            json.Property("canonicalEnvelopeHash").Hex(reader.GetFieldValue<byte[]>(2));
            string[] names = ["harness", "harnessVersion", "provider", "model", "modelVersion", "effort", "conversationId",
                "sessionId", "correlationId", "endpointClassification", "consentVersion", "startedAtUtc", "recordedAtUtc"];
            for (var index = 0; index < names.Length; index++)
            {
                json.Property(names[index]).String(reader.IsDBNull(index + 3) ? null : reader.GetString(index + 3));
            }

            json.Property("deviceInstallationId").Guid(reader.GetString(16));
            // Null in payload schema version 1 (decision D-U7): the device database file is not reported yet.
            json.Property("sourceDeviceDatabaseFileId").Null();
        }

        await using (var command = Command(connection, """
            SELECT SanitizedPrompt, PromptHash, ClassificationCode, RecordedAtUtc FROM main.AISupervisorPrompt WHERE ExchangeId = $p0
            """, id))
        await using (var reader = await command.ExecuteReaderAsync(cancellationToken).ConfigureAwait(false))
        {
            json.Property("prompt");
            if (await reader.ReadAsync(cancellationToken).ConfigureAwait(false))
            {
                json.BeginObject();
                json.Property("sanitizedPrompt").String(reader.GetString(0));
                json.Property("promptHash").Hex(reader.GetFieldValue<byte[]>(1));
                json.Property("classificationCode").String(reader.GetString(2));
                json.Property("recordedAtUtc").String(reader.GetString(3));
                json.EndObject();
            }
            else
            {
                json.Null();
            }
        }

        await using (var command = Command(connection, """
            SELECT t.ExchangeTagId, t.Ordinal, n.NamespaceCode, g.TagCode, t.SubmittedTagText
            FROM main.AISupervisorExchangeTag t
            JOIN main.AceTag g ON g.TagId = t.TagId
            JOIN main.AceTagNamespace n ON n.TagNamespaceId = g.TagNamespaceId
            WHERE t.ExchangeId = $p0 ORDER BY t.Ordinal, t.ExchangeTagId
            """, id))
        await using (var reader = await command.ExecuteReaderAsync(cancellationToken).ConfigureAwait(false))
        {
            json.Property("tags").BeginArray();
            var count = 0;
            while (await reader.ReadAsync(cancellationToken).ConfigureAwait(false))
            {
                if (++count > MaximumTags)
                {
                    throw new AiProxyUploadLimitException("TooManyTags");
                }

                json.BeginObject();
                json.Property("exchangeTagId").Guid(reader.GetString(0));
                json.Property("ordinal").Number(reader.GetInt64(1));
                json.Property("namespaceCode").String(reader.GetString(2));
                json.Property("tagCode").String(reader.GetString(3));
                json.Property("submittedTagText").String(reader.GetString(4));
                json.EndObject();
            }

            json.EndArray();
        }

        // AttemptId is the primary key. Selecting it from this single table gives distinct
        // provider attempts for the exchange in zero-based AttemptOrdinal order.
        var providerAttemptIds = new List<string>();
        await using (var command = Command(connection, """
            SELECT AttemptId FROM main.AISupervisorAttempt WHERE ExchangeId = $p0 ORDER BY AttemptOrdinal
            """, id))
        await using (var reader = await command.ExecuteReaderAsync(cancellationToken).ConfigureAwait(false))
        {
            while (await reader.ReadAsync(cancellationToken).ConfigureAwait(false))
            {
                providerAttemptIds.Add(reader.GetString(0));
            }
        }

        var providerAttemptCount = providerAttemptIds.Count;
        if (providerAttemptCount > MaximumAttempts)
        {
            throw new AiProxyUploadLimitException("TooManyAttempts");
        }

        json.Property("attempts").BeginArray();
        foreach (var attemptId in providerAttemptIds)
        {
            await WriteAttemptAsync(connection, json, attemptId, cancellationToken).ConfigureAwait(false);
        }

        json.EndArray();
        json.EndObject();
        var bytes = json.ToUtf8();
        if (bytes.Length > MaximumPayloadBytes)
        {
            throw new AiProxyUploadLimitException("PayloadTooLarge");
        }

        return new AiProxyUploadItem(StreamCode, PayloadSchemaVersion, exchangeId, idempotencyKey, bytes, SHA256.HashData(bytes));
    }

    private static async Task WriteAttemptAsync(DbConnection connection, CanonicalJson json, string attemptId,
        CancellationToken cancellationToken)
    {
        await using (var command = Command(connection, """
            SELECT a.AttemptId, a.AttemptOrdinal, a.CanonicalAttemptHash, a.OutcomeCode, a.ProviderStatusCode, a.StartedAtUtc,
                   a.CompletedAtUtc, a.ResponseByteCount, a.ResponseChunkCount,
                   u.RequestTokens, u.ResponseTokens, u.CacheTokens, u.AvailabilityCode, u.AvailabilityReason,
                   u.ProviderReported, u.RecordedAtUtc
            FROM main.AISupervisorAttempt a JOIN main.AISupervisorUsage u ON u.AttemptId = a.AttemptId
            WHERE a.AttemptId = $p0
            """, attemptId))
        await using (var reader = await command.ExecuteReaderAsync(cancellationToken).ConfigureAwait(false))
        {
            if (!await reader.ReadAsync(cancellationToken).ConfigureAwait(false))
            {
                throw new InvalidDataException("A provider attempt has no usage row.");
            }

            json.BeginObject();
            json.Property("attemptId").Guid(reader.GetString(0));
            json.Property("attemptOrdinal").Number(reader.GetInt64(1));
            json.Property("canonicalAttemptHash").Hex(reader.GetFieldValue<byte[]>(2));
            json.Property("outcomeCode").String(reader.GetString(3));
            json.Property("providerStatusCode").Number(reader.IsDBNull(4) ? null : reader.GetInt64(4));
            json.Property("startedAtUtc").String(reader.GetString(5));
            json.Property("completedAtUtc").String(reader.GetString(6));
            json.Property("responseByteCount").Number(reader.IsDBNull(7) ? null : reader.GetInt64(7));
            json.Property("responseChunkCount").Number(reader.IsDBNull(8) ? null : reader.GetInt64(8));
            json.Property("usage").BeginObject();
            json.Property("requestTokens").Number(reader.IsDBNull(9) ? null : reader.GetInt64(9));
            json.Property("responseTokens").Number(reader.IsDBNull(10) ? null : reader.GetInt64(10));
            json.Property("cacheTokens").Number(reader.IsDBNull(11) ? null : reader.GetInt64(11));
            json.Property("availabilityCode").String(reader.GetString(12));
            json.Property("availabilityReason").String(reader.IsDBNull(13) ? null : reader.GetString(13));
            json.Property("providerReported").Boolean(reader.GetInt64(14) == 1);
            json.Property("recordedAtUtc").String(reader.GetString(15));
            json.EndObject();
        }

        await using (var command = Command(connection, """
            SELECT MetricId, MetricOrdinal, DirectionCode, MetricCode, NumericValue, SourceField, ProviderReported, RecordedAtUtc
            FROM main.AISupervisorMetric WHERE AttemptId = $p0 ORDER BY MetricOrdinal, MetricId
            """, attemptId))
        await using (var reader = await command.ExecuteReaderAsync(cancellationToken).ConfigureAwait(false))
        {
            json.Property("metrics").BeginArray();
            var count = 0;
            while (await reader.ReadAsync(cancellationToken).ConfigureAwait(false))
            {
                if (++count > MaximumMetricsPerAttempt)
                {
                    throw new AiProxyUploadLimitException("TooManyMetrics");
                }

                json.BeginObject();
                json.Property("metricId").Guid(reader.GetString(0));
                json.Property("metricOrdinal").Number(reader.GetInt64(1));
                json.Property("directionCode").String(reader.GetString(2));
                json.Property("metricCode").String(reader.GetString(3));
                json.Property("numericValue").String(reader.GetString(4));
                json.Property("sourceField").String(reader.IsDBNull(5) ? null : reader.GetString(5));
                json.Property("providerReported").Boolean(reader.GetInt64(6) == 1);
                json.Property("recordedAtUtc").String(reader.GetString(7));
                json.EndObject();
            }

            json.EndArray();
        }

        json.EndObject();
    }

    private static DbCommand Command(DbConnection connection, string sql, string value)
    {
        var command = connection.CreateCommand();
        command.CommandText = sql;
        var parameter = command.CreateParameter();
        parameter.ParameterName = "$p0";
        parameter.Value = value;
        command.Parameters.Add(parameter);
        return command;
    }

    /// <summary>A minimal writer for the canonical form. It inserts commas itself, so callers never write separators.</summary>
    internal sealed class CanonicalJson
    {
        private readonly StringBuilder text = new();
        private readonly Stack<bool> first = new();
        private bool afterName;

        internal CanonicalJson Property(string name)
        {
            Separator();
            WriteString(name);
            text.Append(':');
            afterName = true;
            return this;
        }

        internal void BeginObject() { Separator(); text.Append('{'); first.Push(true); }

        internal void EndObject() { first.Pop(); text.Append('}'); }

        internal CanonicalJson BeginArray() { Separator(); text.Append('['); first.Push(true); return this; }

        internal void EndArray() { first.Pop(); text.Append(']'); }

        internal void Null() { Separator(); text.Append("null"); }

        internal void Boolean(bool value) { Separator(); text.Append(value ? "true" : "false"); }

        internal void Number(long? value)
        {
            Separator();
            text.Append(value is { } number ? number.ToString(CultureInfo.InvariantCulture) : "null");
        }

        internal void String(string? value)
        {
            Separator();
            if (value is null)
            {
                text.Append("null");
            }
            else
            {
                WriteString(value);
            }
        }

        internal void Guid(string value) => String(System.Guid.Parse(value).ToString("D"));

        internal void Hex(byte[] value) => String(Convert.ToHexStringLower(value));

        internal byte[] ToUtf8() => new UTF8Encoding(false, true).GetBytes(text.ToString());

        internal static string Escape(string value)
        {
            var json = new CanonicalJson();
            json.WriteString(value);
            return json.text.ToString();
        }

        private void Separator()
        {
            if (afterName)
            {
                afterName = false;
                return;
            }

            if (first.Count == 0)
            {
                return;
            }

            if (first.Peek())
            {
                first.Pop();
                first.Push(false);
            }
            else
            {
                text.Append(',');
            }
        }

        private void WriteString(string value)
        {
            text.Append('"');
            foreach (var c in value)
            {
                switch (c)
                {
                    case '"': text.Append("\\\""); break;
                    case '\\': text.Append("\\\\"); break;
                    case '\b': text.Append("\\b"); break;
                    case '\f': text.Append("\\f"); break;
                    case '\n': text.Append("\\n"); break;
                    case '\r': text.Append("\\r"); break;
                    case '\t': text.Append("\\t"); break;
                    default:
                        if (c < ' ')
                        {
                            text.Append("\\u00").Append(((int)c).ToString("x2", CultureInfo.InvariantCulture));
                        }
                        else
                        {
                            text.Append(c);
                        }

                        break;
                }
            }

            text.Append('"');
        }
    }
}
