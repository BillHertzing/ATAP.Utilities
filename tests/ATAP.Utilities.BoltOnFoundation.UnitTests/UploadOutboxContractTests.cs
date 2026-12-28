using System;
using System.Collections.Generic;
using System.Linq;
using System.Reflection;
using System.Threading;
using System.Threading.Tasks;

using FluentAssertions;

using Xunit;

namespace ATAP.Utilities.BoltOnFoundation.UnitTests;

/// <summary>
/// Pins the Interfaces 0.1.2 upload contract. The host loads the Interfaces assembly once and shares it with every
/// BoltOn, so names, member shapes and enum numbers are a binary contract and must not drift.
/// </summary>
public class UploadOutboxContractTests
{
  private static readonly Assembly Interfaces = typeof(IBoltOnUploadOutbox).Assembly;

  [Fact]
  public void PublicSurface_AfterUploadAddition_IsThe011SurfacePlusTheUploadTypes()
  {
    // Arrange
    string[] expected =
    [
      // 0.1.1, unchanged.
      "ATAP.Utilities.BoltOnFoundation.BoltOnImportState",
      "ATAP.Utilities.BoltOnFoundation.BoltOnServiceNames",
      "ATAP.Utilities.BoltOnFoundation.IBoltOnContext",
      "ATAP.Utilities.BoltOnFoundation.IBoltOnDescriptor",
      "ATAP.Utilities.BoltOnFoundation.IBoltOnExportBuilder",
      "ATAP.Utilities.BoltOnFoundation.IBoltOnExporter",
      "ATAP.Utilities.BoltOnFoundation.IBoltOnHostFileConnectionFactory",
      "ATAP.Utilities.BoltOnFoundation.IBoltOnImport`1",
      "ATAP.Utilities.BoltOnFoundation.IBoltOnLifecycle",
      "ATAP.Utilities.BoltOnFoundation.IBoltOnServiceLease`1",
      // 0.1.2 additions.
      "ATAP.Utilities.BoltOnFoundation.BoltOnUploadBatch",
      "ATAP.Utilities.BoltOnFoundation.BoltOnUploadEnqueueOutcome",
      "ATAP.Utilities.BoltOnFoundation.BoltOnUploadEnqueueResult",
      "ATAP.Utilities.BoltOnFoundation.BoltOnUploadState",
      "ATAP.Utilities.BoltOnFoundation.BoltOnUploadStatus",
      "ATAP.Utilities.BoltOnFoundation.IBoltOnUploadOutbox",
      // 0.1.2 secrets reader (D36, C-10).
      "ATAP.Utilities.BoltOnFoundation.IBoltOnSecrets",
      // 0.1.2 consents (BoltOn consent note, 2026-12-02).
      "ATAP.Utilities.BoltOnFoundation.BoltOnConsentDeclaration",
      "ATAP.Utilities.BoltOnFoundation.IBoltOnConsents",
    ];

    // Act
    var actual = Interfaces.GetExportedTypes().Select(static type => type.FullName!).ToArray();

    // Assert
    actual.Should().BeEquivalentTo(expected);
  }

  [Fact]
  public void UploadOutbox_Members_HaveTheApprovedSignatures()
  {
    // Arrange
    var type = typeof(IBoltOnUploadOutbox);

    // Act
    var methods = type.GetMethods().Select(static method =>
      $"{method.ReturnType} {method.Name}({string.Join(", ", method.GetParameters().Select(static p => p.ParameterType))})");

    // Assert
    methods.Should().BeEquivalentTo(
    [
      $"{typeof(ValueTask<BoltOnUploadEnqueueResult>)} EnqueueAsync({typeof(BoltOnUploadBatch)}, {typeof(CancellationToken)})",
      $"{typeof(ValueTask<IReadOnlyList<BoltOnUploadStatus>>)} GetStatusAsync({typeof(IReadOnlyList<Guid>)}, {typeof(CancellationToken)})",
      $"{typeof(ValueTask<IReadOnlyList<BoltOnUploadStatus>>)} ReleaseAsync({typeof(IReadOnlyList<Guid>)}, {typeof(CancellationToken)})",
    ]);
    type.GetProperties().Should().BeEmpty();
  }

  [Theory]
  [InlineData(BoltOnUploadEnqueueOutcome.Accepted, 1)]
  [InlineData(BoltOnUploadEnqueueOutcome.Duplicate, 2)]
  [InlineData(BoltOnUploadEnqueueOutcome.Conflict, 3)]
  [InlineData(BoltOnUploadEnqueueOutcome.Throttled, 4)]
  [InlineData(BoltOnUploadEnqueueOutcome.Refused, 5)]
  public void EnqueueOutcome_Value_IsPinned(BoltOnUploadEnqueueOutcome outcome, int expected)
  {
    // Arrange, Act and Assert
    ((int)outcome).Should().Be(expected);
  }

  [Fact]
  public void EnqueueOutcome_Members_AreExactlyTheFiveApproved()
  {
    // Arrange, Act and Assert
    Enum.GetValues<BoltOnUploadEnqueueOutcome>().Should().HaveCount(5);
  }

  [Theory]
  [InlineData(BoltOnUploadState.NotFound, 0)]
  [InlineData(BoltOnUploadState.Pending, 1)]
  [InlineData(BoltOnUploadState.Sent, 2)]
  [InlineData(BoltOnUploadState.Acknowledged, 3)]
  [InlineData(BoltOnUploadState.RefusedRetryable, 4)]
  [InlineData(BoltOnUploadState.RefusedFinal, 5)]
  public void UploadState_Value_IsPinned(BoltOnUploadState state, int expected)
  {
    // Arrange, Act and Assert
    ((int)state).Should().Be(expected);
  }

  [Fact]
  public void UploadState_Members_AreExactlyTheSixApproved()
  {
    // Arrange, Act and Assert
    Enum.GetValues<BoltOnUploadState>().Should().HaveCount(6);
  }

  [Fact]
  public void Batch_PositionalMembers_AreInTheApprovedOrderAndTypes()
  {
    // Arrange
    var constructor = typeof(BoltOnUploadBatch).GetConstructors().Single(static c => c.GetParameters().Length == 6);

    // Act
    var parameters = constructor.GetParameters().Select(static p => (p.Name, p.ParameterType)).ToArray();

    // Assert
    parameters.Should().Equal(
      ("StreamCode", typeof(string)),
      ("PayloadSchemaVersion", typeof(int)),
      ("RowId", typeof(Guid)),
      ("IdempotencyKey", typeof(Guid)),
      ("Payload", typeof(ReadOnlyMemory<byte>)),
      ("PayloadSha256", typeof(ReadOnlyMemory<byte>)));
  }

  [Fact]
  public void Batch_AnyField_CarriesNoIdentityTheHostMustSupply()
  {
    // Arrange
    string[] forbidden = ["Device", "Organization", "Host", "Session", "Product", "Tier"];

    // Act
    var names = typeof(BoltOnUploadBatch).GetProperties().Select(static p => p.Name).ToArray();

    // Assert
    names.Should().NotContain(name => forbidden.Any(f => name.Contains(f, StringComparison.Ordinal)));
  }

  [Fact]
  public void Status_PositionalMembers_AreInTheApprovedOrderAndTypes()
  {
    // Arrange
    var constructor = typeof(BoltOnUploadStatus).GetConstructors().Single(static c => c.GetParameters().Length == 7);

    // Act
    var parameters = constructor.GetParameters().Select(static p => (p.Name, p.ParameterType)).ToArray();

    // Assert
    parameters.Should().Equal(
      ("IdempotencyKey", typeof(Guid)),
      ("State", typeof(BoltOnUploadState)),
      ("AttemptCount", typeof(int)),
      ("LastAttemptAtUtc", typeof(DateTimeOffset?)),
      ("ReceiptAtUtc", typeof(DateTimeOffset?)),
      ("ReasonCode", typeof(string)),
      ("NextAttemptAtUtc", typeof(DateTimeOffset?)));
  }

  [Fact]
  public void EnqueueResult_PositionalMembers_AreInTheApprovedOrderAndTypes()
  {
    // Arrange
    var constructor = typeof(BoltOnUploadEnqueueResult).GetConstructors().Single(static c => c.GetParameters().Length == 3);

    // Act
    var parameters = constructor.GetParameters().Select(static p => (p.Name, p.ParameterType)).ToArray();

    // Assert
    parameters.Should().Equal(
      ("Outcome", typeof(BoltOnUploadEnqueueOutcome)),
      ("ReasonCode", typeof(string)),
      ("RetryAfter", typeof(TimeSpan?)));
  }

  /// <summary>
  /// The host contract version is read the way Ace Outpost Core reads it: from the informational version
  /// (major.minor.patch[.height][+commit]), whose first three parts are the package version. The assembly version is
  /// not used, because Nerdbank writes it at minor precision (0.1.0.0).
  /// </summary>
  [Fact]
  public void InterfacesAssembly_InformationalVersion_StartsWithMajorMinorPatch()
  {
    // Arrange
    var informational = Interfaces.GetCustomAttribute<AssemblyInformationalVersionAttribute>()!.InformationalVersion;

    // Act
    var parts = informational.Split('+')[0].Split('.', '-');

    // Assert
    // The patch number is not pinned, so a patch release does not need a change here.
    parts.Take(2).Should().Equal("0", "1");
    parts.ElementAtOrDefault(2).Should().MatchRegex("^[0-9]+$");
  }
}
