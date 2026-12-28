using System;
using System.IO;
using System.Linq;
using System.Text.Json;
using System.Text.Json.Nodes;
using FluentAssertions;
using Xunit;
using static ATAP.Utilities.BoltOns.AIProxy.UnitTests.TestSupport.BindingFixture;

namespace ATAP.Utilities.BoltOns.AIProxy.UnitTests.Admission;

/// <summary>Exercises the current hosted schema-2 parser in memory.</summary>
public sealed class HostedBindingParserTests
{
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

    [Fact]
    public void Parse_HostedBinding_AcceptsCaseVariantOfTheApprovedExecutablePath()
    {
        var binding = MakeBinding();
        binding["bws"]!["executablePath"] = AceOutpostProxyProductionBinding.BwsPath.ToLowerInvariant();

        Parse(binding).Should().NotBeNull();
    }

    public static TheoryData<string> StableRejections() => new()
    {
        "the wrong schema", "a different product", "a different release", "a different service identity",
        "another token slot", "an empty project", "an extra field", "an absent field", "an executable elsewhere",
        "an unpinned executable digest", "a lower-case executable digest", "a root trust store", "a per-user CA store", "CA bootstrap", "a missing client", "an unscoped client",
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
        var withDuplicate = MakeBinding().ToJsonString().Insert(1, "\"schemaVersion\":2,");

        ExpectRedactedFailure(() => Parse(withDuplicate), "a duplicated property");
    }

    [Fact]
    public void Parse_StrictBinding_RejectsAnOversizedBinding()
    {
        ExpectRedactedFailure(() => AceOutpostProxyProductionBinding.Parse(new byte[1_048_576], FixtureSid, FixtureReleaseVersion),
            "an oversized binding");
    }

    [Fact]
    public void Parse_HostedBinding_ReturnsTheAuthorityAndRootIdentitiesChosenByTheBinding()
    {
        var parsed = Parse(MakeBinding());

        parsed.CaSpkiSha256.Should().Be(FixtureCaSpkiSha256);
        parsed.RootThumbprint.Should().Be(FixtureRootThumbprint);
        parsed.RootDerSha256.Should().Be(FixtureRootDerSha256);
    }

    [Fact]
    public void Parse_HostedBinding_RejectsTheSchema1BindingWithoutARoot()
    {
        var binding = MakeBinding();
        binding["schemaVersion"] = 1;
        binding.Remove("root");

        ExpectRedactedFailure(() => Parse(binding), "a schema 1 binding");
    }

    [Fact]
    public void Parse_HostedBinding_RejectsAnAbsentRoot()
    {
        var binding = MakeBinding();
        binding.Remove("root");

        ExpectRedactedFailure(() => Parse(binding), "an absent root");
    }

    [Fact]
    public void Parse_HostedBinding_RejectsARootOutsideTheMachineRootStore()
    {
        foreach (var (key, value) in new[]
        {
            ("storeLocation", "CurrentUser"),
            ("storeName", "My"),
            ("storeName", "CA"),
        })
        {
            var binding = MakeBinding();
            binding["root"]![key] = value;
            ExpectRedactedFailure(() => Parse(binding), $"a root {key} of {value}");
        }
    }

    [Fact]
    public void Parse_HostedBinding_RejectsMalformedRootIdentityOrAnExtraRootField()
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
            var binding = MakeBinding();
            binding["root"]![key] = value;
            ExpectRedactedFailure(() => Parse(binding), $"a malformed root {key}");
        }
    }

    [Fact]
    public void Parse_HostedBinding_RejectsACaPinnedByCertificateOrWithAMalformedKeyPin()
    {
        // A certificate thumbprint or DER digest changes at same-key renewal. The CA section only accepts a key pin.
        foreach (var (key, value) in new[]
        {
            ("thumbprint", FixtureRootThumbprint),
            ("derSha256", FixtureRootDerSha256),
            ("spkiSha256", FixtureCaSpkiSha256.ToLowerInvariant()),
            ("spkiSha256", FixtureCaSpkiSha256[..63]),
            ("spkiSha256", FixtureCaSpkiSha256[..63] + "G"),
        })
        {
            var binding = MakeBinding();
            binding["ca"]![key] = value;
            ExpectRedactedFailure(() => Parse(binding), $"a CA {key} of {value}");
        }

        var absent = MakeBinding();
        absent["ca"]!.AsObject().Remove("spkiSha256");
        ExpectRedactedFailure(() => Parse(absent), "an absent CA key pin");
    }

    private static void Mutate(string name, JsonObject root)
    {
        Action change = name switch
        {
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
            "a lower-case executable digest" => () => root["bws"]!["sha256"] = AceOutpostProxyProductionBinding.BwsSha256.ToLowerInvariant(),
            "a root trust store" => () => root["ca"]!["storeName"] = "Root",
            "a per-user CA store" => () => root["ca"]!["storeLocation"] = "CurrentUser",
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
        Parse(MakeBinding()).Should().NotBeNull("rejection '{0}' needs an accepted baseline", name);

        var exception = Record.Exception(parse);

        exception.Should().NotBeNull("strict binding rejects {0}", name);
        exception.Should().Match(error => error is InvalidDataException || error is JsonException, "rejection type for {0}", name);
        exception!.Message.Should().NotContain(SyntheticRedactionCanary, "the rejection for {0} must not echo binding values", name);
    }
}
