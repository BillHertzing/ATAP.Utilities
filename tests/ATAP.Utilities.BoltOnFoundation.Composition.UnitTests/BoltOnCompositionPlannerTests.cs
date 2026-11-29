using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using System.Text.Json.Nodes;
using ATAP.Utilities.BoltOnFoundation.Composition;
using FluentAssertions;
using Xunit;
using static ATAP.Utilities.BoltOnFoundation.Composition.UnitTests.BoltOnManifestFixtures;

namespace ATAP.Utilities.BoltOnFoundation.Composition.UnitTests;

public sealed class BoltOnCompositionPlannerTests
{
  private static string[] Codes(IReadOnlyList<BoltOnPlanCandidate> level) => level.Select(static c => c.ProductCode).ToArray();

  private static JsonObject Requiring(string code, params string[] requires)
  {
    var section = Section(code);
    section["requires"] = new JsonArray(requires.Select(r =>
      (JsonNode)new JsonObject { ["productCode"] = r, ["range"] = "[0.1.0,0.2.0)" }).ToArray());
    return section;
  }

  [Fact]
  public void Plan_ExporterAndImporter_StartsTheExporterFirstAndResolvesTheImport()
  {
    var communications = Candidate(Exporter(), "0.1.0", Contract, "AceOutpost.BoltOn.CoordinatorCommunications");
    var orchestrator = Candidate(Importer(), "0.1.0", "AceOutpost.BoltOn.Orchestrator");

    var plan = Plan(orchestrator, communications);

    plan.IsRefused.Should().BeFalse();
    plan.Levels.Select(Codes).Should().BeEquivalentTo(new[] { new[] { Communications }, new[] { Orchestrator } },
      options => options.WithStrictOrdering());
    plan.Imports[Orchestrator].Should().ContainSingle().Which.Exporter.Should().BeSameAs(communications);
    plan.SharedAssemblyOwners[Contract.ToUpperInvariant()].Should().BeSameAs(communications);
  }

  [Fact]
  public void Plan_DiamondAndIndependent_GivesDependencyLevels()
  {
    var plan = Plan(
      Candidate(Requiring("fixture.top", "fixture.left", "fixture.right")),
      Candidate(Requiring("fixture.left", "fixture.base")),
      Candidate(Requiring("fixture.right", "fixture.base")),
      Candidate(Section("fixture.base")),
      Candidate(Section("fixture.alone")));

    plan.IsRefused.Should().BeFalse();
    plan.Levels.Select(Codes).Should().BeEquivalentTo(new[]
    {
      new[] { "fixture.alone", "fixture.base" },
      new[] { "fixture.left", "fixture.right" },
      new[] { "fixture.top" },
    }, options => options.WithStrictOrdering());
  }

  [Fact]
  public void Plan_RequiredProductNotSelected_RefusesTheWholeSelection()
  {
    var plan = Plan(Candidate(Importer()), Candidate(Section("fixture.unrelated")));

    plan.IsRefused.Should().BeTrue();
    plan.Levels.Should().BeEmpty();
    plan.Refusals.Should().ContainSingle().Which.Should().BeEquivalentTo(new
    {
      Kind = BoltOnPlanRefusalKind.MissingDependency, ProductCode = Orchestrator, Related = Communications,
    });
  }

  [Theory]
  [InlineData("0.2.0")]
  [InlineData("0.1.0-rc.1")]
  public void Plan_DependencyOutsideRange_IsRefused(string selectedVersion)
  {
    var plan = Plan(Candidate(Importer()), Candidate(Exporter(), selectedVersion));

    plan.Refusals.Should().ContainSingle(r => r.Kind == BoltOnPlanRefusalKind.DependencyVersion);
  }

  [Fact]
  public void Plan_Cycle_IsRefusedAndNamesItsMembers()
  {
    var plan = Plan(
      Candidate(Requiring("fixture.a", "fixture.b")),
      Candidate(Requiring("fixture.b", "fixture.a")),
      Candidate(Section("fixture.c")));

    var refusal = plan.Refusals.Should().ContainSingle().Subject;
    refusal.Kind.Should().Be(BoltOnPlanRefusalKind.DependencyCycle);
    refusal.Related.Should().Be("fixture.a, fixture.b");
    plan.Levels.Should().BeEmpty();
  }

  [Fact]
  public void Plan_RequiredImportWithoutExport_IsRefused()
  {
    var exporter = Exporter();
    exporter["exports"] = new JsonArray();

    var plan = Plan(Candidate(Importer()), Candidate(exporter));

    plan.Refusals.Should().ContainSingle(r => r.Kind == BoltOnPlanRefusalKind.ImportUnresolved);
  }

  [Fact]
  public void Plan_OptionalImportWithoutExport_StartsWithTheImportUnavailable()
  {
    var exporter = Exporter();
    exporter["exports"] = new JsonArray();

    var plan = Plan(Candidate(Importer(required: false)), Candidate(exporter));

    plan.IsRefused.Should().BeFalse();
    plan.Imports[Orchestrator].Should().ContainSingle().Which.Exporter.Should().BeNull();
  }

  [Fact]
  public void Plan_ImportFromAProductNotRequired_IsRefused()
  {
    var importer = Importer();
    importer["requires"] = new JsonArray();

    Plan(Candidate(importer), Candidate(Exporter())).Refusals
      .Should().ContainSingle(r => r.Kind == BoltOnPlanRefusalKind.ImportNotRequired);
  }

  [Theory]
  [InlineData("0.1.2", "0.1.0", "0.1.3", true)]
  [InlineData("0.1.2", "0.1.1", "0.1.0", true)]
  [InlineData("0.1.2", "0.1.0", "0.1.2", false)]
  [InlineData("0.1.2", "0.1.0", "0.1.0", false)]
  [InlineData("0.1.2", "0.1.2", "0.1.2", false)]
  public void Plan_ContractVersion_FollowsTheCompatibleFromRule(
    string ownerVersion, string compatibleFrom, string importerBuiltAgainst, bool refused)
  {
    var plan = Plan(Candidate(Importer(contractVersion: importerBuiltAgainst)),
      Candidate(Exporter(version: ownerVersion, compatibleFrom: compatibleFrom)));

    plan.Refusals.Any(r => r.Kind == BoltOnPlanRefusalKind.ContractVersion).Should().Be(refused);
  }

  [Fact]
  public void Plan_HostInterfacesOutsideRange_IsRefused()
  {
    var section = Section("fixture.newer");
    section["hostContract"]!["range"] = "[0.1.2,0.2.0)";

    Plan(Candidate(section)).Refusals.Should().ContainSingle(r => r.Kind == BoltOnPlanRefusalKind.HostContract);
  }

  [Fact]
  public void Plan_HostInterfacesZeroOneZero_RefusesABoltOnBuiltForZeroOneOne() =>
    BoltOnCompositionPlanner.Plan([Candidate(Section("fixture.a"))], BoltOnVersion.Parse("0.1.0"), Reserved)
      .Refusals.Should().ContainSingle(r => r.Kind == BoltOnPlanRefusalKind.HostContract);

  [Fact]
  public void Plan_TwoOwnersOfOneContract_IsRefused() =>
    Plan(Candidate(Exporter()), Candidate(Exporter("atap-consulting.other-communications")))
      .Refusals.Should().ContainSingle(r => r.Kind == BoltOnPlanRefusalKind.SharedAssemblyConflict);

  [Fact]
  public void Plan_SharedNameShadowsHostShared_IsRefused()
  {
    var section = Section("fixture.shadow");
    section["sharedAssemblies"] = new JsonArray(new JsonObject
    {
      ["name"] = "Microsoft.Extensions.DependencyInjection.Abstractions", ["version"] = "0.1.0",
      ["compatibleFrom"] = "0.1.0", ["path"] = "app/Microsoft.Extensions.DependencyInjection.Abstractions.dll",
    });

    Plan(Candidate(section)).Refusals.Should().ContainSingle(r => r.Kind == BoltOnPlanRefusalKind.SharedAssemblyReserved);
  }

  [Fact]
  public void Plan_ImporterShipsTheOwnedContract_IsRefused() =>
    Plan(Candidate(Importer(), "0.1.0", "AceOutpost.BoltOn.Orchestrator", Contract.ToLowerInvariant()), Candidate(Exporter()))
      .Refusals.Should().ContainSingle(r => r.Kind == BoltOnPlanRefusalKind.SharedAssemblyCopy);

  [Fact]
  public void Plan_ManifestOfAnotherProduct_IsRefused()
  {
    var manifest = Read(Section("fixture.real"));

    BoltOnCompositionPlanner.Plan([new BoltOnPlanCandidate("fixture.claimed", BoltOnVersion.Parse("0.1.0"), manifest, [])],
        Host, Reserved)
      .Refusals.Should().ContainSingle(r => r.Kind == BoltOnPlanRefusalKind.ProductMismatch);
  }

  [Fact]
  public void Plan_DuplicateSelection_IsRefused() =>
    Plan(Candidate(Section("fixture.a")), Candidate(Section("fixture.a")))
      .Refusals.Should().ContainSingle(r => r.Kind == BoltOnPlanRefusalKind.DuplicateProduct);

  [Fact]
  public void Plan_EmptySelection_HasNoLevels()
  {
    var plan = Plan();

    plan.IsRefused.Should().BeFalse();
    plan.Levels.Should().BeEmpty();
  }

  [Fact]
  public void Plan_SeveralFaults_ReportsEveryReason()
  {
    var plan = Plan(Candidate(Importer(range: "[0.1.5,0.2.0)", contractVersion: "0.1.9")), Candidate(Exporter()),
      Candidate(Requiring("fixture.lonely", "fixture.absent")));

    plan.Refusals.Select(static r => r.Kind).Should().BeEquivalentTo(new[]
    {
      BoltOnPlanRefusalKind.DependencyVersion, BoltOnPlanRefusalKind.ContractVersion, BoltOnPlanRefusalKind.MissingDependency,
    });
  }
}