using System;
using System.Collections.Generic;
using System.IO;
using System.Net;
using System.Text;
using System.Text.Json.Nodes;
using ATAP.Utilities.BoltOns.AIProxy.UnitTests.TestSupport;
using FluentAssertions;
using Xunit;
using static ATAP.Utilities.BoltOns.AIProxy.UnitTests.TestSupport.PolicyFixture;
using Method = ATAP.Utilities.BoltOns.AIProxy.ProxyRequestMethod;
using Transport = ATAP.Utilities.BoltOns.AIProxy.ProxyRequestTransport;

namespace ATAP.Utilities.BoltOns.AIProxy.UnitTests.RoutePolicy;

/// <summary>ProxyRoutePolicyVerification: provider matching, tunnels, canonicalization and destination classification.</summary>
public sealed class RoutePolicyMatchTests
{
    private const string ChatGpt = "https://chatgpt.com";

    private readonly AceOutpostProxyRoutePolicy policy = AceOutpostProxyRoutePolicy.LoadEmbedded();

    public static IEnumerable<object[]> ProviderFamilies() => ProviderFamilyRows();

    [Theory]
    [MemberData(nameof(ProviderFamilies))]
    public void TryMatchProvider_EveryArchivedFamilyMethodAndTransport_MatchesItsRow(string provider, string method, string transport, string path)
    {
        // Arrange
        var row = Provider(provider);
        var host = row.GetProperty("Host").GetString();
        var traffic = row.GetProperty("PathFamilyTrafficClasses").GetProperty(path).GetString();

        // Act
        var matched = policy.TryMatchProvider("codex", $"https://{host}{path}", Enum.Parse<Method>(method),
            Enum.Parse<Transport>(transport), 0, null, out var match);

        // Assert
        matched.Should().BeTrue();
        match.Provider.Should().Be(provider);
        match.PathFamily.Should().Be(path);
        match.TrafficClass.Should().Be(traffic);
    }

    public static IEnumerable<object[]> TunnelHosts() => TunnelHostRows();

    [Theory]
    [MemberData(nameof(TunnelHosts))]
    public void IsTunnelAllowed_ArchivedHost_OnlyForDesktopOnPort443(string host)
    {
        // Act and Assert: one assertion per harness check (exact desktop, wrong identity, Codex, unauthenticated, wrong port).
        policy.IsTunnelAllowed("claude-desktop", $"{host}:443").Should().BeTrue("exact desktop tunnel " + host);
        policy.IsTunnelAllowed("claude-code", $"{host}:443").Should().BeFalse("wrong tunnel identity denied " + host);
        policy.IsTunnelAllowed("codex", $"{host}:443").Should().BeFalse("Codex tunnel denied " + host);
        policy.IsTunnelAllowed(null, $"{host}:443").Should().BeFalse("unauthenticated tunnel denied " + host);
        policy.IsTunnelAllowed("claude-desktop", $"{host}:444").Should().BeFalse("wrong tunnel port denied " + host);
    }

    [Fact]
    public void ArchivedPolicy_HasTheHarnessRowCounts()
    {
        // The harness printed 159 PASS lines: 158 checks plus a summary line. This pins the data-driven
        // row counts from that run so a shrinking archive cannot quietly drop rows:
        // 46 family rows and 5 tunnel hosts (each with 5 checks). AI Proxy 0.1.26 added the account check of
        // Codex Desktop, so there are 47 family rows now.
        int families = 0;
        foreach (var _ in ProviderFamilyRows()) families++;
        int tunnels = 0;
        foreach (var _ in TunnelHostRows()) tunnels++;

        families.Should().Be(47);
        tunnels.Should().Be(5);
    }

    public static TheoryData<string, string, string, string, string?, long, string?, bool> Scenarios() => new()
    {
        // description, target, method, transport, client, bodyBytes, redirect, expected
        { "canonical trailing slash is equivalent", Messages + "/", "Post", "Http", "codex", 0, null, true },
        { "ordinary descendant and query", Messages + "/a%20b?trace=fixture", "Post", "Http", "codex", 0, null, true },
        { "named path PUT overrides generic methods", "https://api.anthropic.com/v1/code/sessions/fixture", "Put", "Http", "codex", 0, null, true },
        { "same provider redirect admitted", Messages, "Post", "Http", "codex", 0, Messages + "/controlled", true },
        { "legacy GET upgrade", Responses, "Get", "WebSocket", "codex", 0, null, true },
        { "legacy extended CONNECT upgrade", Responses, "Connect", "WebSocket", "codex", 0, null, true },
        { "exact scoped startup probe", Startup, "Get", "Http", "claude-code", 0, null, true },
        { "wrong startup identity", Startup, "Get", "Http", "claude-desktop", 0, null, false },
        { "Codex cannot use Claude startup probe", Startup, "Get", "Http", "codex", 0, null, false },
        { "startup query denied", Startup + "?query=fixture", "Get", "Http", "claude-code", 0, null, false },
        { "startup trailing slash denied", Startup + "/", "Get", "Http", "claude-code", 0, null, false },
        { "startup wrong method", Startup, "Post", "Http", "claude-code", 0, null, false },
        { "startup body denied", Startup, "Get", "Http", "claude-code", 1, null, false },
        { "startup redirect denied", Startup, "Get", "Http", "claude-code", 0, Startup, false },
        { "unauthenticated provider denied", Messages, "Post", "Http", null, 0, null, false },
        { "noncanonical client label denied", Messages, "Post", "Http", "Codex", 0, null, false },
        { "unconfigured client denied", Messages, "Post", "Http", "unknown", 0, null, false },
        { "PUT outside named family denied", Messages, "Put", "Http", "codex", 0, null, false },
        { "HTTP cannot use WebSocket-only row", Responses, "Get", "Http", "codex", 0, null, false },
        { "ordinary CONNECT cannot use upgrade row", Responses, "Connect", "Http", "codex", 0, null, false },
        { "upgrade body denied", Responses, "Get", "WebSocket", "codex", 1, null, false },
        { "WebSocket POST denied", Responses, "Post", "WebSocket", "codex", 0, null, false },
        { "cross-provider redirect denied", Messages, "Post", "Http", "codex", 0, Responses, false },
        { "same-host unlisted redirect denied", Messages, "Post", "Http", "codex", 0, "https://api.anthropic.com/unlisted", false },
        { "negative body invalid", Messages, "Post", "Http", "codex", -1, null, false },
        { "invalid method denied", Messages, "123", "Http", "codex", 0, null, false },
        { "invalid transport denied", Messages, "Post", "123", "codex", 0, null, false },
    };

    [Theory]
    [MemberData(nameof(Scenarios))]
    public void TryMatchProvider_Scenario_ReturnsExpectedDecision(
        string description, string target, string method, string transport, string? client, long bodyBytes, string? redirect, bool expected)
    {
        // Act
        // Method and transport arrive as text because the product enums are internal; "123" exercises an undefined value.
        var allowed = Allows(policy, target, Enum.Parse<Method>(method), Enum.Parse<Transport>(transport), client, bodyBytes, redirect);

        // Assert
        allowed.Should().Be(expected, description);
    }

    // Codex Desktop 26.1218 reads the account here before it lets a message be sent. The version is part of the path.
    [Theory]
    [InlineData("/backend-api/accounts/check")]
    [InlineData("/backend-api/accounts/check/v4-2023-04-27")]
    [InlineData("/backend-api/accounts/check/v5")]
    [InlineData("/backend-api/accounts/check/v4-2023-04-27?timezone_offset_min=420")]
    public void TryMatchProvider_CodexAccountCheck_IsForwardedAsAuthentication(string pathAndQuery)
    {
        var matched = policy.TryMatchProvider("codex", ChatGpt + pathAndQuery, Method.Get, Transport.Http, 0, null, out var match);

        matched.Should().BeTrue();
        match.Provider.Should().Be("openai-chatgpt-discovery");
        match.PathFamily.Should().Be("/backend-api/accounts/check");
        match.TrafficClass.Should().Be("Authentication", "only the class Conversation is ever recorded");
    }

    [Theory]
    // Other ways to call the same address.
    [InlineData(ChatGpt + "/backend-api/accounts/check/v4-2023-04-27", "Post", "Http", 0)]
    [InlineData(ChatGpt + "/backend-api/accounts/check/v4-2023-04-27", "Put", "Http", 0)]
    [InlineData(ChatGpt + "/backend-api/accounts/check/v4-2023-04-27", "Get", "WebSocket", 0)]
    [InlineData("http://chatgpt.com/backend-api/accounts/check/v4-2023-04-27", "Get", "Http", 0)]
    [InlineData("https://chat.openai.com/backend-api/accounts/check/v4-2023-04-27", "Get", "Http", 0)]
    [InlineData(ChatGpt + "/backend-api/accounts/check/../fixture-account/settings", "Get", "Http", 0)]
    [InlineData(ChatGpt + "/backend-api/accounts/check/%2e%2e/fixture-account/settings", "Get", "Http", 0)]
    // Neighbours in the account area.
    [InlineData(ChatGpt + "/backend-api/accounts", "Get", "Http", 0)]
    [InlineData(ChatGpt + "/backend-api/accounts/checkout", "Get", "Http", 0)]
    [InlineData(ChatGpt + "/backend-api/accounts/check-else", "Get", "Http", 0)]
    [InlineData(ChatGpt + "/backend-api/accounts/optimized/check", "Get", "Http", 0)]
    [InlineData(ChatGpt + "/backend-api/accounts/fixture-account/settings", "Get", "Http", 0)]
    // Other addresses that Codex Desktop asked for and that stay refused.
    [InlineData(ChatGpt + "/backend-api/settings/user", "Get", "Http", 0)]
    [InlineData(ChatGpt + "/backend-api/subscriptions", "Get", "Http", 0)]
    [InlineData(ChatGpt + "/backend-api/me", "Get", "Http", 0)]
    [InlineData(ChatGpt + "/backend-api/wham/statsig/bootstrap", "Post", "Http", 1)]
    [InlineData(ChatGpt + "/backend-api/sentinel/heartbeat", "Post", "Http", 1)]
    public void TryMatchProvider_NeighbourOfTheAccountCheck_StaysRefused(string target, string method, string transport, long bodyBytes)
    {
        Allows(policy, target, Enum.Parse<Method>(method), Enum.Parse<Transport>(transport), bodyBytes: bodyBytes).Should().BeFalse(target);
    }

    [Theory]
    [InlineData("http://api.anthropic.com/v1/messages")]
    [InlineData("https://API.ANTHROPIC.COM/v1/messages")]
    [InlineData("https://api.anthropic.com./v1/messages")]
    [InlineData("https://api.anthropic.com:443/v1/messages")]
    [InlineData("https://api.anthropic.com:444/v1/messages")]
    [InlineData("https://api.anthropic.com.evil.invalid/v1/messages")]
    [InlineData("https://api.anthropic.com/v1/messages-else")]
    [InlineData("https://api.anthropic.com/V1/messages")]
    [InlineData("https://api.anthropic.com/v1/messages/%2f")]
    [InlineData("https://api.anthropic.com/v1/messages/%5C")]
    [InlineData("https://api.anthropic.com/v1/messages/%2e%2e/messages")]
    [InlineData("https://api.anthropic.com/v1/./messages")]
    [InlineData("https://api.anthropic.com/v1/messages//fixture")]
    [InlineData("https://api.anthropic.com/v1/messages/%ZZ")]
    [InlineData("https://user@api.anthropic.com/v1/messages")]
    [InlineData("https://api.anthropic.com/v1/messages#fragment")]
    [InlineData("https://127.0.0.1/v1/messages")]
    public void TryMatchProvider_NoncanonicalTarget_IsRejected(string target)
    {
        Allows(policy, target, Method.Post).Should().BeFalse("canonicalization rejects " + target);
    }

    [Theory]
    [InlineData("api.anthropic.com:443", true)]   // local inspection eligible for exact provider authority
    [InlineData("api.anthropic.com:0443", false)] // noncanonical authority denied
    [InlineData("api.anthropic.com:444", false)]  // unlisted provider port denied
    [InlineData("unlisted.invalid:443", false)]   // unlisted host cannot reach inspection
    [InlineData("claude.ai:443", false)]          // opaque tunnel authority cannot enter provider inspection
    public void MayInspectConnectAuthority_ReturnsExpectedDecision(string authority, bool expected)
    {
        policy.MayInspectConnectAuthority(authority).Should().Be(expected);
    }

    [Theory]
    [InlineData("api.anthropic.com:443")] // provider host never gets opaque tunnel
    [InlineData("CLAUDE.AI:443")]         // tunnel canonical host required
    [InlineData("claude.ai:0443")]        // tunnel canonical port required
    public void IsTunnelAllowed_ProviderOrNoncanonicalAuthority_IsDeniedForDesktop(string authority)
    {
        policy.IsTunnelAllowed("claude-desktop", authority).Should().BeFalse();
    }

    [Theory]
    [InlineData("0.0.0.0")]
    [InlineData("127.0.0.1")]
    [InlineData("10.0.0.1")]
    [InlineData("100.64.0.1")]
    [InlineData("169.254.1.1")]
    [InlineData("172.16.0.1")]
    [InlineData("192.168.1.1")]
    [InlineData("192.0.2.1")]
    [InlineData("198.18.0.1")]
    [InlineData("198.51.100.1")]
    [InlineData("203.0.113.1")]
    [InlineData("224.0.0.1")]
    [InlineData("::")]
    [InlineData("::1")]
    [InlineData("::ffff:127.0.0.1")]
    [InlineData("::ffff:192.168.1.1")]
    [InlineData("fe80::1")]
    [InlineData("fd00::1")]
    [InlineData("2001:db8::1")]
    public void IsPublicDestination_NonpublicAddress_IsDenied(string address)
    {
        AceOutpostProxyRoutePolicy.IsPublicDestination(IPAddress.Parse(address)).Should().BeFalse();
    }

    [Theory]
    [InlineData("8.8.8.8")]      // public IPv4 classification without network use
    [InlineData("2606:4700::1")] // public IPv6 classification without network use
    public void IsPublicDestination_PublicAddress_IsAllowed(string address)
    {
        AceOutpostProxyRoutePolicy.IsPublicDestination(IPAddress.Parse(address)).Should().BeTrue();
    }

    [Fact]
    public void TryMatchProvider_AmbiguousDuplicateProviderRows_DenyProviderAndStartup()
    {
        // Arrange
        using var embedded = PolicyFixture.ReadEmbedded();
        var duplicate = JsonNode.Parse(embedded.RootElement.GetRawText())!.AsObject();
        duplicate["Providers"]!.AsArray().Add(duplicate["Providers"]![0]!.DeepClone());
        using var stream = new MemoryStream(Encoding.UTF8.GetBytes(duplicate.ToJsonString()));

        // Act
        var duplicatePolicy = AceOutpostProxyRoutePolicy.Read(stream);

        // Assert
        Allows(duplicatePolicy, Messages, Method.Post).Should().BeFalse("ambiguous matching provider rows deny");
        Allows(duplicatePolicy, Startup, Method.Get, client: "claude-code").Should().BeFalse("ambiguous startup provider rows deny");
    }
}
