using System;

namespace ATAP.Utilities.Sqlite.MigrationContract;

/// <summary>What a file is: <c>MigrationTarget.FileRole</c>.</summary>
public enum MigrationFileRole
{
    CoreHost,
    BoltOnStore,
}

/// <summary>The identity the sidecar declares for a file, which its <c>MigrationTarget</c> row must match.</summary>
public sealed record MigrationTargetIdentity(MigrationFileRole Role, string ComponentCode, string FileName)
{
    public void Validate()
    {
        if (!Enum.IsDefined(Role))
            throw new MigrationContractException(MigrationContractFailure.InvalidDeclaration, "Unknown file role.");
        if (string.IsNullOrWhiteSpace(ComponentCode))
            throw new MigrationContractException(MigrationContractFailure.InvalidDeclaration, "The component code is empty.");
        if (string.IsNullOrWhiteSpace(FileName) || FileName.IndexOfAny(['\\', '/', ':']) >= 0)
            throw new MigrationContractException(MigrationContractFailure.InvalidDeclaration,
                "The file name must be a bare file name.");
    }
}

/// <summary>The file's <c>MigrationTarget</c> row.</summary>
public sealed record MigrationTargetRow(
    MigrationFileRole Role, string ComponentCode, string FileName, string CreatedAtUtc, string CreatedByOperation)
{
    public MigrationTargetIdentity Identity => new(Role, ComponentCode, FileName);
}

/// <summary>One <c>MigrationHistory</c> row.</summary>
public sealed record MigrationHistoryRow(
    long InstalledRank, string Version, string Description, MigrationKind Kind, string ScriptName, string ScriptSha256,
    string ComponentCode, string ComponentVersion, string SidecarPublisher, string SidecarVersion, string InstallerVersion,
    string OperationId, string InstalledBySid, string InstalledAtUtc, long ExecutionMs);

/// <summary>
/// Who applied a script, recorded in every history row (§4.1). <see cref="InstalledBySid"/> is the operator account's
/// SID only: no names.
/// </summary>
public sealed record MigrationProvenance(
    string ComponentVersion, string SidecarPublisher, string SidecarVersion, string InstallerVersion, string OperationId,
    string InstalledBySid)
{
    public void Validate()
    {
        foreach (var (name, value) in new[]
                 {
                     (nameof(ComponentVersion), ComponentVersion), (nameof(SidecarPublisher), SidecarPublisher),
                     (nameof(SidecarVersion), SidecarVersion), (nameof(InstallerVersion), InstallerVersion),
                     (nameof(OperationId), OperationId), (nameof(InstalledBySid), InstalledBySid),
                 })
        {
            if (string.IsNullOrWhiteSpace(value))
                throw new MigrationContractException(MigrationContractFailure.InvalidDeclaration, $"Provenance {name} is empty.");
        }
    }
}

/// <summary>How a file's history compares with the declared list (§6.3 step 4).</summary>
public enum HistoryComparisonOutcome
{
    /// <summary>The history equals the whole declared list.</summary>
    Same,

    /// <summary>The history is a proper prefix: migrations <see cref="HistoryComparison.Applied"/>+1 … are missing.</summary>
    Behind,

    /// <summary>The history is longer than the declared list: a schema downgrade. Refused.</summary>
    Ahead,

    /// <summary>A row differs from the declared migration at its position, or the ranks have a gap. Refused.</summary>
    Diverged,
}

public sealed record HistoryComparison(HistoryComparisonOutcome Outcome, int Applied, string? Detail);
