using System;
using System.IO;
using System.Linq;
using System.Text.Json;
using ATAP.Utilities.BoltOns.AIProxy.UnitTests.TestSupport;
using FluentAssertions;
using Xunit;

namespace ATAP.Utilities.BoltOns.AIProxy.UnitTests.RoutePolicy;

/// <summary>ProxyRoutePolicyVerification: the embedded policy equals the archived effective policy.</summary>
public sealed class RoutePolicyArchiveTests
{
    [Theory]
    [InlineData("Providers")]
    [InlineData("TunnelHosts")]
    [InlineData("AuthenticatedClients")]
    public void EmbeddedPolicy_SectionEqualsArchivedOrderedSection(string section)
    {
        // Arrange
        using var embedded = PolicyFixture.ReadEmbedded();

        // Act
        var equal = JsonElement.DeepEquals(embedded.RootElement.GetProperty(section), PolicyFixture.Archived.GetProperty(section));

        // Assert
        equal.Should().BeTrue("the embedded {0} must equal the archived ordered {0}", section);
    }

    public static TheoryData<string> StartupProperties()
    {
        using var embedded = PolicyFixture.ReadEmbedded();
        var data = new TheoryData<string>();
        foreach (var property in embedded.RootElement.GetProperty("StartupException").EnumerateObject())
        {
            data.Add(property.Name);
        }

        return data;
    }

    [Theory]
    [MemberData(nameof(StartupProperties))]
    public void EmbeddedPolicy_StartupExceptionPropertyEqualsArchive(string property)
    {
        // Arrange
        using var embedded = PolicyFixture.ReadEmbedded();
        var actual = embedded.RootElement.GetProperty("StartupException").GetProperty(property);

        // Act
        var found = PolicyFixture.Archived.GetProperty("StartupException").TryGetProperty(property, out var expected);

        // Assert
        found.Should().BeTrue();
        JsonElement.DeepEquals(actual, expected).Should().BeTrue("startup {0} must equal the archive", property);
    }

    [Fact]
    public void EmbeddedPolicy_StartupExceptionHasTheEightArchivedProperties()
    {
        // Guards the theory above: a property removed from the product would otherwise drop a row silently.
        using var embedded = PolicyFixture.ReadEmbedded();

        var names = embedded.RootElement.GetProperty("StartupException").EnumerateObject().Select(property => property.Name);

        names.Should().Equal("Client", "Method", "Scheme", "Host", "Port", "Path", "Transport", "Mode");
    }

    [Fact]
    public void EmbeddedPolicy_IsExactlyTheProductPolicyFile()
    {
        // Adapted from "actual project embeds exactly the verified policy". The harness compared the built
        // product DLL's resource with the verified resource. Here the resource the product code loads
        // (LoadEmbedded, by ResourceName) must be byte-identical to the product's HistoricalProxyPolicy.json.
        // When AIProxyInternalsVisible switches to a ProjectReference, the resource comes from the built product DLL.
        // Arrange
        var productFile = File.ReadAllBytes(Path.Combine(AppContext.BaseDirectory, "Fixtures", "ProductHistoricalProxyPolicy.json"));
        using var resource = typeof(AceOutpostProxyRoutePolicy).Assembly.GetManifestResourceStream(AceOutpostProxyRoutePolicy.ResourceName)!;
        using var copy = new MemoryStream();

        // Act
        resource.CopyTo(copy);

        // Assert
        copy.ToArray().Should().Equal(productFile);
    }
}
