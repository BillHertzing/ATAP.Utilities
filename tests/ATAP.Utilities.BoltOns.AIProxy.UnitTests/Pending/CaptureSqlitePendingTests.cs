using Xunit;

namespace ATAP.Utilities.BoltOns.AIProxy.UnitTests.Sqlite;

internal static class SqlitePending
{
    internal const string Reason =
        "Built with -p:AIProxySqlitePinned=false. The full test (Sqlite\\*.cs) runs by default against a temporary SQLite " +
        "file under the test output folder, using the Microsoft.Data.Sqlite.Core and SQLite3MC.PCLRaw.bundle pins (94b830ad8).";
}

/// <summary>Stand-ins for Sqlite\CaptureStoreTests.cs while AIProxySqlitePinned is false (ProxyCaptureStoreVerification groups).</summary>
public sealed class CaptureStoreTests
{
    [Fact(Skip = SqlitePending.Reason)] public void WriteAsync_FirstUnit_WritesAtomicExchangePromptTagsAttemptExactBodiesUsageAndMetrics() { }
    [Fact(Skip = SqlitePending.Reason)] public void WriteAsync_ReplayAndConflicts_AreIdempotentAndImmutable() { }
    [Fact(Skip = SqlitePending.Reason)] public void WriteAsync_SecondAttemptAndOpaquePayload_AppendWithoutDuplicatingExchangeFields() { }
    [Fact(Skip = SqlitePending.Reason)] public void WriteAsync_EmptyResponse_IsStoredAsAnEmptyBlobAndCanonicalTagsAreReused() { }
    [Fact(Skip = SqlitePending.Reason)] public void WriteAsync_LateForeignKeyFailure_RollsBackBodyUsageAndTagWrites() { }
    [Fact(Skip = SqlitePending.Reason)] public void WriteAsync_CanceledAfterRequestInsert_RollsBackAndPermitsRetry() { }
    [Fact(Skip = SqlitePending.Reason)] public void WriteAsync_ConcurrentWritersOnSeparateConnections_CommitOneAttemptPerInput() { }
    [Fact(Skip = SqlitePending.Reason)] public void WriteAsync_WrongSchemaFile_IsRefusedWithoutProvisioning() { }
    [Fact(Skip = SqlitePending.Reason)] public void WriteAsync_ForeignKeysDisabled_IsRefusedWithZeroWritesAndFinalIntegrityHolds() { }
}

/// <summary>Stand-ins for Sqlite\CaptureSchemaTests.cs while AIProxySqlitePinned is false (ProxyCaptureSchemaVerification groups).</summary>
public sealed class CaptureSchemaTests
{
    [Fact(Skip = SqlitePending.Reason)] public void ApplyV2_FreshFile_HasMarkersIntegrityForeignKeysAndElevenStrictTables() { }
    [Fact(Skip = SqlitePending.Reason)] public void ApplyV2_FreshFile_Has57OrderedFlywayFieldsWithTranslatedTypesAndNullability() { }
    [Fact(Skip = SqlitePending.Reason)] public void ApplyV2_FreshFile_HasExactRequestAndResponseMetadataFieldsAndNullableBlobs() { }
    [Fact(Skip = SqlitePending.Reason)] public void ApplyV2_FreshFile_SeedsTheClassifiedTagNamespaceAndTwelveMetrics() { }
    [Fact(Skip = SqlitePending.Reason)] public void CaptureRows_RoundTripBytesAndDigests_AndKeepParsedCountNullSemantics() { }
    [Fact(Skip = SqlitePending.Reason)] public void PopulatedV2_ConstraintViolation_IsRefused() { }
    [Fact(Skip = SqlitePending.Reason)] public void PopulatedV2_Reapply_IsRefusedAndCapturePreserved() { }
    [Fact(Skip = SqlitePending.Reason)] public void ApplyV2_FromV1Template_SurvivesInterruptionThenMigratesAndRefusesReapply() { }
    [Fact(Skip = SqlitePending.Reason)] public void ApplyV2_WrongApplication_IsRefusedAndLeftIntact() { }
    [Fact(Skip = SqlitePending.Reason)] public void ApplyV2_ForeignKeysDisabled_IsRefused() { }
    [Fact(Skip = SqlitePending.Reason)] public void ApplyV2_NonEmptyV1_IsRefusedAndExistingRowsPreserved() { }
    [Fact(Skip = SqlitePending.Reason)] public void Fixtures_LeaveNoJournalWalOrShmSidecars() { }
}
