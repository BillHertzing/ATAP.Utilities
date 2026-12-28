#if AIPROXY_SQLITE_PINNED
using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using System.Security.Cryptography;
using System.Text.RegularExpressions;
using FluentAssertions;
using Microsoft.Data.Sqlite;
using Xunit;
using static ATAP.Utilities.BoltOns.AIProxy.UnitTests.Sqlite.SqliteScratch;

namespace ATAP.Utilities.BoltOns.AIProxy.UnitTests.Sqlite;

/// <summary>
/// ProxyCaptureSchemaVerification converted to xUnit, against temporary SQLite files.
/// Differences from the harness: the v1 starting file is created from the product's AiProxy.Host.schema.sql
/// (application id and user_version 1, no objects) instead of the sealed template inside the signed 0.1.2 upack,
/// whose SHA-256 the harness also pinned; and the engine is Microsoft.Data.Sqlite's bundled SQLite.
/// </summary>
public sealed class CaptureSchemaTests : IDisposable
{
    private readonly SqliteScratch scratch = new();

    public void Dispose() => scratch.Dispose();

    [Fact]
    public void ApplyV2_FreshFile_HasMarkersIntegrityForeignKeysAndElevenStrictTables()
    {
        using var fresh = FreshV2();

        AssertV2(fresh);
    }

    [Fact]
    public void ApplyV2_FreshFile_Has57OrderedFlywayFieldsWithTranslatedTypesAndNullability()
    {
        // Arrange
        using var fresh = FreshV2();
        var baseline = File.ReadAllText(Fixture("V00070__Create_Ace_AISupervisor_Telemetry.sql"));
        var cache = File.ReadAllText(Fixture("V00150__Add_AISupervisor_CacheTokens.sql"));
        cache.Should().MatchRegex(@"ADD \[CacheTokens\] bigint NULL", "CacheTokens migration present");
        var types = new Dictionary<string, string>
        {
            ["uniqueidentifier"] = "TEXT", ["nvarchar"] = "TEXT", ["binary"] = "BLOB", ["datetime2"] = "TEXT",
            ["int"] = "INTEGER", ["bigint"] = "INTEGER", ["bit"] = "INTEGER", ["decimal"] = "TEXT",
        };
        var tables = Regex.Matches(baseline, @"(?ms)CREATE TABLE \[Ace\]\.\[(AISupervisor\w+)\]\s*\((.*?)^\s{4}\);");
        const string field = @"(?mi)^\s{8}\[(\w+)\]\s+(uniqueidentifier|nvarchar|binary|datetime2|int|bigint|bit|decimal)(?:\([^)]+\))?(?: COLLATE \S+)?\s+(NOT NULL|NULL),";
        var checkedFields = 0;

        // Act and Assert
        foreach (Match table in tables)
        {
            var name = table.Groups[1].Value;
            var legacy = Regex.Matches(table.Groups[2].Value, field)
                .Select(match => (Name: match.Groups[1].Value, Type: types[match.Groups[2].Value.ToLowerInvariant()],
                    NotNull: match.Groups[3].Value.Equals("NOT NULL", StringComparison.OrdinalIgnoreCase) ? 1L : 0L))
                .ToList();
            if (name == "AISupervisorUsage")
            {
                legacy.Add(("CacheTokens", "INTEGER", 0L));
            }

            var columns = Columns(fresh, name);
            columns.Should().HaveCount(legacy.Count + (name == "AISupervisorExchange" ? 2 : 0), name + " column count");
            for (var i = 0; i < legacy.Count; i++)
            {
                columns[i].Should().Be(legacy[i], $"{name}/{i}");
                checkedFields++;
            }
        }

        tables.Count.Should().Be(7, "legacy table count");
        checkedFields.Should().Be(57, "legacy field count");
        var exchange = Columns(fresh, "AISupervisorExchange");
        exchange.TakeLast(2).Select(column => column.Name).Should().Equal(["DeviceInstallationId", "DeviceDatabaseFileId"], "device origin fields");
        exchange.TakeLast(2).Select(column => column.NotNull).Should().Equal([1L, 0L], "device origin null rules");
    }

    [Fact]
    public void ApplyV2_FreshFile_HasExactRequestAndResponseMetadataFieldsAndNullableBlobs()
    {
        // Arrange
        using var fresh = FreshV2();
        const string common = "HeaderMetadataJson,ContentType,ContentEncoding,BodyFormatCode,BodyBytes,ObservedByteCount,StoredByteCount,BodySha256,CaptureStatusCode,CaptureReasonCode,CapturedAtUtc";

        // Act
        var request = Columns(fresh, "AISupervisorRequest");
        var response = Columns(fresh, "AISupervisorResponse");

        // Assert
        string.Join(",", request.Select(column => column.Name)).Should().Be("AttemptId,ProtocolCode,Method,Scheme,Authority,Path," + common, "request metadata fields");
        string.Join(",", response.Select(column => column.Name)).Should().Be("AttemptId,ProtocolCode,StatusCode,ProviderRequestId," + common, "response metadata fields");
        foreach (var columns in new[] { request, response })
        {
            foreach (var name in new[] { "BodyBytes", "BodySha256" })
            {
                var column = columns.Single(candidate => candidate.Name == name);
                column.Type.Should().Be("BLOB", name + " payload affinity");
                column.NotNull.Should().Be(0L, name + " omission allowed");
            }
        }
    }

    [Fact]
    public void ApplyV2_FreshFile_SeedsTheClassifiedTagNamespaceAndTwelveMetrics()
    {
        using var fresh = FreshV2();

        Scalar(fresh, "SELECT TagNamespaceId FROM AceTagNamespace WHERE NamespaceCode='aisupervisor-classified'")
            .Should().Be("f037455a-ce98-4d9f-8f30-3d8bcc04f6cc", "classified tag seed");
        Scalar(fresh, "SELECT count(*) FROM AISupervisorMetricCatalog").Should().Be(12L, "metric seeds");
        foreach (var code in new[] { "cache_read_tokens", "cache_write_tokens", "reasoning_tokens", "response_bytes", "response_chunks",
                     "tool_tokens", "input_tokens", "total_tokens", "cache_write_5m_tokens", "cache_write_1h_tokens",
                     "cache_write_30m_tokens", "cache_write_12h_tokens" })
        {
            Scalar(fresh, $"SELECT count(*) FROM AISupervisorMetricCatalog WHERE MetricCode='{code}'").Should().Be(1L, "seed " + code);
        }
    }

    [Fact]
    public void CaptureRows_RoundTripBytesAndDigests_AndKeepParsedCountNullSemantics()
    {
        // Arrange
        using var fresh = FreshV2();
        byte[] request = [0, 255, 128, 65];
        byte[] response = [];

        // Act
        InsertCapture(fresh, request, response);

        // Assert
        Hex(fresh, "SELECT BodyBytes FROM AISupervisorRequest").Should().Be("00FF8041", "request capture bytes");
        Scalar(fresh, "SELECT length(BodyBytes) FROM AISupervisorResponse").Should().Be(0L, "empty response body");
        Hex(fresh, "SELECT BodySha256 FROM AISupervisorRequest").Should().Be(Convert.ToHexString(SHA256.HashData(request)), "request digest");
        Scalar(fresh, "SELECT RequestTokens FROM AISupervisorUsage").Should().Be(0L, "observed input zero");
        Scalar(fresh, "SELECT ResponseTokens IS NULL FROM AISupervisorUsage").Should().Be(1L, "missing output remains NULL");
        Scalar(fresh, "SELECT CacheTokens FROM AISupervisorUsage").Should().Be(0L, "observed cache zero");

        byte[] replacement = [255, 0, 128, 2];
        Exec(fresh, "UPDATE AISupervisorResponse SET BodyBytes=$body, BodySha256=$hash, StoredByteCount=4, ObservedByteCount=4",
            ("$body", replacement), ("$hash", SHA256.HashData(replacement)));
        Hex(fresh, "SELECT BodyBytes FROM AISupervisorResponse").Should().Be("FF008002", "non-empty response bytes");
        Hex(fresh, "SELECT BodySha256 FROM AISupervisorResponse").Should().Be(Convert.ToHexString(SHA256.HashData(replacement)), "non-empty response digest");
    }

    public static TheoryData<string, string> ConstraintViolations() => new()
    {
        { "short hash refused", "UPDATE AISupervisorExchange SET CanonicalEnvelopeHash=x'01'" },
        { "tag FK refused", "UPDATE AISupervisorExchangeTag SET TagId='missing'" },
        { "metric FK refused", "UPDATE AISupervisorMetric SET MetricCode='unknown_code'" },
        { "decimal overflow refused", "UPDATE AISupervisorMetric SET NumericValue='123456789012345678901234567890'" },
        { "payload length mismatch refused", "UPDATE AISupervisorRequest SET StoredByteCount=9" },
        { "opaque row with bytes refused", "UPDATE AISupervisorResponse SET CaptureStatusCode='Opaque', CaptureReasonCode='Opaque'" },
        { "non-object header metadata refused", "UPDATE AISupervisorResponse SET HeaderMetadataJson='[]'" },
        { "negative count refused", "UPDATE AISupervisorUsage SET ResponseTokens=-1" },
        { "duplicate attempt ordinal refused", "INSERT INTO AISupervisorAttempt SELECT 'retry-with-duplicate-ordinal', ExchangeId, AttemptOrdinal, CanonicalAttemptHash, OutcomeCode, ProviderStatusCode, StartedAtUtc, CompletedAtUtc, ResponseByteCount, ResponseChunkCount FROM AISupervisorAttempt" },
    };

    [Theory]
    [MemberData(nameof(ConstraintViolations))]
    public void PopulatedV2_ConstraintViolation_IsRefused(string label, string sql)
    {
        using var fresh = FreshV2();
        InsertCapture(fresh, [0, 255, 128, 65], []);

        ExpectConstraint(() => Exec(fresh, sql), label);
    }

    [Fact]
    public void PopulatedV2_Reapply_IsRefusedAndCapturePreserved()
    {
        using var fresh = FreshV2();
        InsertCapture(fresh, [0, 255, 128, 65], []);

        ExpectConstraint(() => ApplyV2(fresh, commit: true), "populated v2 reapply refused");
        Scalar(fresh, "SELECT count(*) FROM AISupervisorRequest").Should().Be(1L, "populated v2 capture preserved");
    }

    [Fact]
    public void ApplyV2_FromV1Template_SurvivesInterruptionThenMigratesAndRefusesReapply()
    {
        // Arrange
        scratch.CreateV1Template("Transition.sqlite");
        using (var first = scratch.Open("Transition.sqlite"))
        {
            Scalar(first, "PRAGMA user_version").Should().Be(1L, "exact v1 before transition");

            // Act: interrupted migration
            ApplyV2(first, commit: false);
        }

        // Assert
        using var transition = scratch.Open("Transition.sqlite");
        Scalar(transition, "PRAGMA user_version").Should().Be(1L, "v1 marker preserved after interruption");
        Scalar(transition, "SELECT count(*) FROM sqlite_schema WHERE substr(name,1,7)<>'sqlite_'").Should().Be(0L, "no partial migration after interruption");
        ApplyV2(transition, commit: true);
        AssertV2(transition);
        ExpectConstraint(() => ApplyV2(transition, commit: true), "empty v2 reapply refused");
    }

    [Fact]
    public void ApplyV2_WrongApplication_IsRefusedAndLeftIntact()
    {
        using var bad = scratch.Open("WrongApplication.sqlite");
        Exec(bad, "PRAGMA application_id=99; PRAGMA user_version=1");

        ExpectConstraint(() => ApplyV2(bad, commit: true), "wrong application refused");
        Scalar(bad, "PRAGMA application_id").Should().Be(99L, "wrong application remained intact");
    }

    [Fact]
    public void ApplyV2_ForeignKeysDisabled_IsRefused()
    {
        using var bad = scratch.Open("UnvalidatedForeignKeys.sqlite", foreignKeys: false);

        ExpectConstraint(() => ApplyV2(bad, commit: true), "disabled foreign keys refused");
    }

    [Fact]
    public void ApplyV2_NonEmptyV1_IsRefusedAndExistingRowsPreserved()
    {
        scratch.CreateV1Template("NonEmptyV1.sqlite");
        using var bad = scratch.Open("NonEmptyV1.sqlite");
        Exec(bad, "CREATE TABLE FixtureExisting (Value INTEGER); INSERT INTO FixtureExisting VALUES (42)");

        ExpectConstraint(() => ApplyV2(bad, commit: true), "non-empty v1 refused");
        Scalar(bad, "SELECT Value FROM FixtureExisting").Should().Be(42L, "existing v1 rows preserved");
    }

    [Fact]
    public void Fixtures_LeaveNoJournalWalOrShmSidecars()
    {
        // The harness also re-hashed the sealed v1 template; here the template is generated, so only sidecars are checked.
        foreach (var name in new[] { "Fresh.sqlite", "Transition.sqlite" })
        {
            if (name == "Transition.sqlite") scratch.CreateV1Template(name);
            using (var connection = scratch.Open(name))
            {
                ApplyV2(connection, commit: true);
            }

            foreach (var suffix in new[] { "-journal", "-wal", "-shm" })
            {
                File.Exists(Path.Combine(scratch.Root, name + suffix)).Should().BeFalse($"fixture left a sidecar: {name}{suffix}");
            }
        }
    }

    private SqliteConnection FreshV2()
    {
        var connection = scratch.Open("Fresh.sqlite");
        ApplyV2(connection, commit: true);
        return connection;
    }

    private static void AssertV2(SqliteConnection connection)
    {
        Scalar(connection, "PRAGMA application_id").Should().Be(0x41545058L, "application_id");
        Scalar(connection, "PRAGMA user_version").Should().Be(2L, "v2 application file marker");
        Scalar(connection, "PRAGMA integrity_check").Should().Be("ok", "SQLite integrity");
        Scalar(connection, "SELECT count(*) FROM pragma_foreign_key_check").Should().Be(0L, "foreign key integrity");
        Scalar(connection, "SELECT count(*) FROM pragma_table_list WHERE schema = 'main' AND strict = 1").Should().Be(11L, "strict table count");
    }

    private static List<(string Name, string Type, long NotNull)> Columns(SqliteConnection connection, string table)
    {
        Regex.IsMatch(table, "^AISupervisor[A-Za-z]+$").Should().BeTrue("known table name");
        using var command = connection.CreateCommand();
        command.CommandText = $"PRAGMA table_info('{table}')";
        using var reader = command.ExecuteReader();
        var columns = new List<(string, string, long)>();
        while (reader.Read())
        {
            columns.Add((reader.GetString(1), reader.GetString(2), reader.GetInt64(3)));
        }

        return columns;
    }

    private static void InsertCapture(SqliteConnection connection, byte[] request, byte[] response)
    {
        const string capture = """
            INSERT INTO AISupervisorExchange
              (ExchangeId, IdempotencyKey, CanonicalEnvelopeHash, Harness, Provider, CorrelationId,
               EndpointClassification, ConsentVersion, StartedAtUtc, RecordedAtUtc, DeviceInstallationId)
              VALUES ('exchange', 'idem', zeroblob(32), 'codex', 'openai', 'correlation', 'conversation', 'test',
                '2026-11-24T00:00:00Z', '2026-11-24T00:00:00Z', '10000000-0000-0000-0000-000000000001');
            INSERT INTO AISupervisorAttempt
              VALUES ('attempt', 'exchange', 0, zeroblob(32), 'Completed', 200, '2026-11-24T00:00:00Z',
                '2026-11-24T00:00:00Z', 4, 1);
            INSERT INTO AISupervisorUsage
              VALUES ('attempt', 0, NULL, 'Partial', 'PartialUsage', 1, '2026-11-24T00:00:00Z', 0);
            INSERT INTO AISupervisorRequest
              (AttemptId, ProtocolCode, Method, Scheme, Authority, Path, HeaderMetadataJson, ContentType,
               BodyFormatCode, BodyBytes, ObservedByteCount, StoredByteCount, BodySha256, CaptureStatusCode, CapturedAtUtc)
              VALUES ('attempt', 'Http2', 'POST', 'https', 'fixture.invalid', '/responses', '{}', 'application/json',
                'HttpEntityBytes', $request, 4, 4, $requestHash, 'Stored', '2026-11-24T00:00:00Z');
            INSERT INTO AISupervisorResponse
              (AttemptId, ProtocolCode, StatusCode, ProviderRequestId, BodyFormatCode, BodyBytes, ObservedByteCount,
               StoredByteCount, BodySha256, CaptureStatusCode, CapturedAtUtc)
              VALUES ('attempt', 'Http2', 200, 'response-fixture', 'HttpEntityBytes', $response, 0, 0, $responseHash,
                'Stored', '2026-11-24T00:00:00Z');
            INSERT INTO AceTag VALUES ('tag', 'f037455a-ce98-4d9f-8f30-3d8bcc04f6cc', 'fixture', '2026-11-24T00:00:00Z');
            INSERT INTO AISupervisorExchangeTag VALUES ('exchange-tag', 'exchange', 0, 'tag', 'fixture');
            INSERT INTO AISupervisorMetric
              VALUES ('metric', 'attempt', 0, 'Response', 'total_tokens', '0', 'usage.total_tokens', 1, '2026-11-24T00:00:00Z');
            """;
        using var transaction = connection.BeginTransaction();
        using (var command = connection.CreateCommand())
        {
            command.Transaction = transaction;
            command.CommandText = capture;
            command.Parameters.AddWithValue("$request", request);
            command.Parameters.AddWithValue("$response", response);
            command.Parameters.AddWithValue("$requestHash", SHA256.HashData(request));
            command.Parameters.AddWithValue("$responseHash", SHA256.HashData(response));
            command.ExecuteNonQuery();
        }

        transaction.Commit();
    }
}
#endif
