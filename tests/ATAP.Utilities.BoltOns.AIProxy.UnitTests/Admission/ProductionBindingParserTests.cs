using System;
using System.IO;
using System.Linq;
using System.Text.Json;
using System.Text.Json.Nodes;
using ATAP.Utilities.BoltOns.AIProxy.UnitTests.TestSupport;
using FluentAssertions;
using Xunit;
using static ATAP.Utilities.BoltOns.AIProxy.UnitTests.TestSupport.BindingFixture;

namespace ATAP.Utilities.BoltOns.AIProxy.UnitTests.Admission;

/// <summary>
/// ProxyAdmissionVerification.VerifyBindingParser converted to xUnit. Parses in memory only: no file,
/// ACL, identity or certificate store is touched.
/// </summary>
public sealed class ProductionBindingParserTests
{
    [Fact]
    public void LinkedProductSource_ImplementsAKnownCaProfile()
    {
        // Guard: every rejection test below starts from a binding the parser accepts. If neither known
        // CA profile parses, those rejections would pass for the wrong reason, so fail here instead.
        AcceptedProfile.Should().NotBe(CaProfile.Unknown);
    }

    [Fact]
    public void Parse_StrictBinding_AcceptsThreeIndependentScopedClientsWithCanonicalLabels()
    {
        // Arrange
        var binding = MakeBinding();

        // Act
        var parsed = Parse(binding);

        // Assert
        parsed.Clients.Should().HaveCount(3, "strict binding accepts three independent scoped client references");
        parsed.Clients.Select(client => client.Client).Should().Equal(AceOutpostProxyProductionBinding.ClientLabels,
            "strict binding retains canonical client labels");
    }

    public static TheoryData<string> StableRejections() => new()
    {
        "the wrong schema", "a different product", "a different release", "a different service identity",
        "another token slot", "an empty project", "an extra field", "an absent field", "an executable elsewhere",
        "an unpinned executable digest", "a root trust store", "CA bootstrap", "a missing client", "an unscoped client",
        "a repeated client", "a repeated secret name", "a repeated secret id",
    };

    [Theory]
    [MemberData(nameof(StableRejections))]
    public void Parse_StrictBinding_Rejects(string name)
    {
        // Arrange
        var binding = MakeBinding();
        Mutate(name, binding);

        // Act and Assert
        ExpectRedactedFailure(() => Parse(binding), name);
    }

    [Fact]
    public void Parse_StrictBinding_RejectsADuplicatedProperty()
    {
        var withDuplicate = MakeBinding().ToJsonString().Insert(1, "\"schemaVersion\":1,");

        ExpectRedactedFailure(() => Parse(withDuplicate), "a duplicated property");
    }

    [Fact]
    public void Parse_StrictBinding_RejectsAnOversizedBinding()
    {
        ExpectRedactedFailure(() => AceOutpostProxyProductionBinding.Parse(new byte[1_048_576], FixtureSid, FixtureReleaseVersion),
            "an oversized binding");
    }

    // ---- CA rules of 0.1.3 (d14ca263a), the harness expectations. 0.1.4 (2e86c7c56) reversed them on purpose. ----
    // They run only against 0.1.3 source (AIProxySourceDirectory pointing at an export of d14ca263a); on 0.1.4 they skip.

    [CaProfileFact(CaProfile.PinnedCurrentUser013)]
    [Trait("ChangesWith", "S0017-AIProxyCertChange-20261128-01")]
    public void Pinned013_Parse_RejectsAMachineCaStore()
    {
        var binding = MakeBinding(CaProfile.PinnedCurrentUser013);
        binding["ca"]!["storeLocation"] = "LocalMachine";

        ExpectRedactedFailure(() => Parse(binding), "a machine CA store");
    }

    [CaProfileFact(CaProfile.PinnedCurrentUser013)]
    [Trait("ChangesWith", "S0017-AIProxyCertChange-20261128-01")]
    public void Pinned013_Parse_RejectsAnUnpinnedCaThumbprint()
    {
        var binding = MakeBinding(CaProfile.PinnedCurrentUser013);
        binding["ca"]!["thumbprint"] = new string('0', 40);

        ExpectRedactedFailure(() => Parse(binding), "an unpinned CA thumbprint");
    }

    [CaProfileFact(CaProfile.PinnedCurrentUser013)]
    [Trait("ChangesWith", "S0017-AIProxyCertChange-20261128-01")]
    public void Pinned013_Parse_RejectsAnUnpinnedCaDigest()
    {
        var binding = MakeBinding(CaProfile.PinnedCurrentUser013);
        binding["ca"]!["derSha256"] = new string('0', 64);

        ExpectRedactedFailure(() => Parse(binding), "an unpinned CA digest");
    }

    // ---- CA rules of 0.1.4 (2e86c7c56, claim S0017-AIProxyCertChange-20261128-01). Not harness checks: they replace ----
    // the three 0.1.3 expectations above, which 0.1.4 reverses. They skip on 0.1.3 source.

    [CaProfileFact(CaProfile.MachineChosenByBinding014)]
    [Trait("ChangesWith", "S0017-AIProxyCertChange-20261128-01")]
    public void Machine014_BindingPath_NamesThe014BindingFileInTheProtectedProductDataDirectory()
    {
        // 61901f9a1 renamed the file from -0.1.2.json. Constant only; the test never opens the path.
        AceOutpostProxyProductionBinding.BindingPath.Should().Be(
            @"C:\ProgramData\ATAP\AceOutpostService\boltOnData\atap-foundation.ai-proxy\AiProxy.ProductionBinding-0.1.4.json");
    }

    [CaProfileFact(CaProfile.MachineChosenByBinding014)]
    [Trait("ChangesWith", "S0017-AIProxyCertChange-20261128-01")]
    public void Machine014_Parse_ReturnsTheAuthorityIdentityChosenByTheBinding()
    {
        // 0.1.6 replaced the record's CaThumbprint and CaDerSha256 with CaSpkiSha256, so this 0.1.4-only test can
        // no longer name them and checks only that the 0.1.4 binding parses. It skips on 0.1.6 source.
        var parse = () => Parse(MakeBinding(CaProfile.MachineChosenByBinding014));

        parse.Should().NotThrow();
    }

    [CaProfileFact(CaProfile.MachineChosenByBinding014)]
    [Trait("ChangesWith", "S0017-AIProxyCertChange-20261128-01")]
    public void Machine014_Parse_RejectsAPerUserCaStore()
    {
        var binding = MakeBinding(CaProfile.MachineChosenByBinding014);
        binding["ca"]!["storeLocation"] = "CurrentUser";

        ExpectRedactedFailure(() => Parse(binding), "a per-user CA store");
    }

    [CaProfileFact(CaProfile.MachineChosenByBinding014)]
    [Trait("ChangesWith", "S0017-AIProxyCertChange-20261128-01")]
    public void Machine014_Parse_RejectsMalformedAuthorityIdentity()
    {
        foreach (var (key, value) in new[]
        {
            ("thumbprint", FixtureCaThumbprint.ToLowerInvariant()),
            ("thumbprint", FixtureCaThumbprint[..39]),
            ("derSha256", FixtureCaDerSha256 + "0"),
            ("derSha256", FixtureCaDerSha256[..63] + "G"),
        })
        {
            var binding = MakeBinding(CaProfile.MachineChosenByBinding014);
            binding["ca"]![key] = value;
            ExpectRedactedFailure(() => Parse(binding), $"a malformed {key}");
        }
    }

    // ---- CA rules of 0.1.6 (plan 74E2CBCE, Bill 2026-12-03: pin the Foundation root). Binding schema 2 adds the ----
    // root that directly issues the interception CA. They skip on 0.1.3 and 0.1.4 source.

    [CaProfileFact(CaProfile.RootedSubordinate016)]
    [Trait("ChangesWith", "AIProxy-0.1.6-FoundationInterceptionCA")]
    public void Rooted016_BindingPath_NamesThe016BindingFileInTheProtectedProductDataDirectory()
    {
        AceOutpostProxyProductionBinding.BindingPath.Should().Be(
            @"C:\ProgramData\ATAP\AceOutpostService\boltOnData\atap-foundation.ai-proxy\AiProxy.ProductionBinding-0.1.6.json");
    }

    [CaProfileFact(CaProfile.RootedSubordinate016)]
    [Trait("ChangesWith", "AIProxy-0.1.6-FoundationInterceptionCA")]
    public void Rooted016_Parse_ReturnsTheAuthorityAndRootIdentitiesChosenByTheBinding()
    {
        var parsed = Parse(MakeBinding(CaProfile.RootedSubordinate016));

        parsed.CaSpkiSha256.Should().Be(FixtureCaSpkiSha256);
        parsed.RootThumbprint.Should().Be(FixtureRootThumbprint);
        parsed.RootDerSha256.Should().Be(FixtureRootDerSha256);
    }

    [CaProfileFact(CaProfile.RootedSubordinate016)]
    [Trait("ChangesWith", "AIProxy-0.1.6-FoundationInterceptionCA")]
    public void Rooted016_Parse_RejectsTheSchema1BindingWithoutARoot()
    {
        var binding = MakeBinding(CaProfile.RootedSubordinate016);
        binding["schemaVersion"] = 1;
        binding.Remove("root");

        ExpectRedactedFailure(() => Parse(binding), "a schema 1 binding");
    }

    [CaProfileFact(CaProfile.RootedSubordinate016)]
    [Trait("ChangesWith", "AIProxy-0.1.6-FoundationInterceptionCA")]
    public void Rooted016_Parse_RejectsAnAbsentRoot()
    {
        var binding = MakeBinding(CaProfile.RootedSubordinate016);
        binding.Remove("root");

        ExpectRedactedFailure(() => Parse(binding), "an absent root");
    }

    [CaProfileFact(CaProfile.RootedSubordinate016)]
    [Trait("ChangesWith", "AIProxy-0.1.6-FoundationInterceptionCA")]
    public void Rooted016_Parse_RejectsARootOutsideTheMachineRootStore()
    {
        foreach (var (key, value) in new[]
        {
            ("storeLocation", "CurrentUser"),
            ("storeName", "My"),
            ("storeName", "CA"),
        })
        {
            var binding = MakeBinding(CaProfile.RootedSubordinate016);
            binding["root"]![key] = value;
            ExpectRedactedFailure(() => Parse(binding), $"a root {key} of {value}");
        }
    }

    [CaProfileFact(CaProfile.RootedSubordinate016)]
    [Trait("ChangesWith", "AIProxy-0.1.6-FoundationInterceptionCA")]
    public void Rooted016_Parse_RejectsMalformedRootIdentityOrAnExtraRootField()
    {
        foreach (var (key, value) in new[]
        {
            ("thumbprint", FixtureRootThumbprint.ToLowerInvariant()),
            ("thumbprint", FixtureRootThumbprint[..39]),
            ("derSha256", FixtureRootDerSha256 + "0"),
            ("derSha256", FixtureRootDerSha256[..63] + "G"),
            ("bootstrapEnabled", "false"),
        })
        {
            var binding = MakeBinding(CaProfile.RootedSubordinate016);
            binding["root"]![key] = value;
            ExpectRedactedFailure(() => Parse(binding), $"a malformed root {key}");
        }
    }

    [CaProfileFact(CaProfile.RootedSubordinate016)]
    [Trait("ChangesWith", "AIProxy-0.1.6-FoundationInterceptionCA")]
    public void Rooted016_Parse_RejectsACaPinnedByCertificateOrWithAMalformedKeyPin()
    {
        // A thumbprint or DER pin breaks at the same-key renewal (Bill, 2026-12-03), so 0.1.6 refuses the old fields.
        foreach (var (key, value) in new[]
        {
            ("thumbprint", FixtureCaThumbprint),
            ("derSha256", FixtureCaDerSha256),
            ("spkiSha256", FixtureCaSpkiSha256.ToLowerInvariant()),
            ("spkiSha256", FixtureCaSpkiSha256[..63]),
            ("spkiSha256", FixtureCaSpkiSha256[..63] + "G"),
        })
        {
            var binding = MakeBinding(CaProfile.RootedSubordinate016);
            binding["ca"]![key] = value;
            ExpectRedactedFailure(() => Parse(binding), $"a CA {key} of {value}");
        }

        var absent = MakeBinding(CaProfile.RootedSubordinate016);
        absent["ca"]!.AsObject().Remove("spkiSha256");
        ExpectRedactedFailure(() => Parse(absent), "an absent CA key pin");
    }

    private static void Mutate(string name, JsonObject root)
    {
        Action change = name switch
        {
            // 99, not 2: schema 2 is the 0.1.6 binding, so it is no longer a wrong schema on that source.
            "the wrong schema" => () => root["schemaVersion"] = 99,
            "a different product" => () => root["productCode"] = "other",
            "a different release" => () => root["releaseVersion"] = "0.1.2",
            "a different service identity" => () => root["serviceSid"] = "S-1-5-18",
            "another token slot" => () => root["tokenSlot"] = SyntheticRedactionCanary,
            "an empty project" => () => root["projectId"] = Guid.Empty.ToString(),
            "an extra field" => () => root["extra"] = SyntheticRedactionCanary,
            "an absent field" => () => root.Remove("serviceSid"),
            "an executable elsewhere" => () => root["bws"]!["executablePath"] = @"C:\Fixture\bws.exe",
            "an unpinned executable digest" => () => root["bws"]!["sha256"] = new string('0', 64),
            "a root trust store" => () => root["ca"]!["storeName"] = "Root",
            "CA bootstrap" => () => root["ca"]!["bootstrapEnabled"] = true,
            "a missing client" => () => root["clients"]!.AsArray().RemoveAt(2),
            "an unscoped client" => () => root["clients"]![0]!["client"] = "*",
            "a repeated client" => () => root["clients"]![1]!["client"] = root["clients"]![0]!["client"]!.GetValue<string>(),
            "a repeated secret name" => () => root["clients"]![1]!["secretName"] = root["clients"]![0]!["secretName"]!.GetValue<string>(),
            "a repeated secret id" => () => root["clients"]![1]!["secretId"] = root["clients"]![0]!["secretId"]!.GetValue<string>(),
            _ => throw new ArgumentOutOfRangeException(nameof(name), name, "Unknown rejection fixture."),
        };
        change();
    }

    private static void ExpectRedactedFailure(Action parse, string name)
    {
        // The unmodified fixture must parse, otherwise a rejection proves nothing.
        AcceptedProfile.Should().NotBe(CaProfile.Unknown, "rejection '{0}' needs an accepted baseline", name);

        var exception = Record.Exception(parse);

        exception.Should().NotBeNull("strict binding rejects {0}", name);
        exception.Should().Match(error => error is InvalidDataException || error is JsonException, "rejection type for {0}", name);
        exception!.Message.Should().NotContain(SyntheticRedactionCanary, "the rejection for {0} must not echo binding values", name);
    }
}
