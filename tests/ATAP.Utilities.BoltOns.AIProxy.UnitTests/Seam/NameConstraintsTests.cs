#if AIPROXY_INTERNALS_VISIBLE
using System;
using System.Security.Cryptography;
using System.Security.Cryptography.X509Certificates;
using ATAP.Utilities.BoltOns.AIProxy.UnitTests.TestSupport;
using FluentAssertions;
using Xunit;

namespace ATAP.Utilities.BoltOns.AIProxy.UnitTests.Certificates;

/// <summary>
/// AiProxyNameConstraints and the leaf issuer's refusal (0.1.6, plan 74E2CBCE item X5). The interception CA's
/// excluded subtrees are copied from Foundation Interception CA R2-UTAT022 (4DE54C86) as read on UTAT022.
/// </summary>
public sealed class NameConstraintsTests
{
    [Theory]
    [InlineData("localhost")]
    [InlineData("LOCALHOST")]
    [InlineData("utat022")]
    [InlineData("svc.utat01")]
    [InlineData("atap-pki")]
    [InlineData("router.lan")]
    [InlineData("printer.home.arpa")]
    [InlineData("10.1.2.3")]
    [InlineData("172.31.255.1")]
    [InlineData("192.168.1.10")]
    [InlineData("127.0.0.1")]
    [InlineData("169.254.10.10")]
    public void LoadCertificate_HostExcludedByTheAuthority_IsRefused(string host)
    {
        using var root = TestPki.CreateRoot();
        using var authority = TestPki.CreateSubordinate(root, TestPki.FoundationNameConstraints());
        var issuer = new AiProxyLeafCertificateIssuer(authority);

        var issue = () => issuer.LoadCertificate(host, X509KeyStorageFlags.DefaultKeySet);

        issue.Should().Throw<ArgumentException>().WithMessage("*name constraints*");
    }

    [Theory]
    [InlineData("api.anthropic.com")]
    [InlineData("chatgpt.com")]
    [InlineData("lan")]                 // ".lan" excludes subdomains only
    [InlineData("notutat01")]           // "utat01" matches the name and its subdomains, not a suffix
    [InlineData("utat01.example.com")]
    [InlineData("172.32.0.1")]          // just outside 172.16.0.0/12
    [InlineData("192.0.2.10")]
    public void LoadCertificate_HostOutsideTheExcludedSubtrees_IsIssuedAndChainsThroughTheAuthorityToTheRoot(string host)
    {
        using var root = TestPki.CreateRoot();
        using var authority = TestPki.CreateSubordinate(root, TestPki.FoundationNameConstraints());
        var issuer = new AiProxyLeafCertificateIssuer(authority);

        using var leaf = issuer.LoadCertificate(host, X509KeyStorageFlags.DefaultKeySet);

        using var chain = new X509Chain();
        chain.ChainPolicy.TrustMode = X509ChainTrustMode.CustomRootTrust;
        chain.ChainPolicy.CustomTrustStore.Add(root);
        chain.ChainPolicy.ExtraStore.Add(authority);
        chain.ChainPolicy.RevocationMode = X509RevocationMode.NoCheck;
        chain.ChainPolicy.DisableCertificateDownloads = true;
        chain.Build(leaf).Should().BeTrue("a permitted leaf must validate through the constrained CA to the root: {0}",
            string.Join("; ", Array.ConvertAll(chain.ChainStatus, status => status.StatusInformation)));
        chain.ChainElements.Count.Should().Be(3);
    }

    [Fact]
    public void Allows_PermittedSubtrees_LimitDnsAndIpNamesToThoseSubtrees()
    {
        var constraints = AiProxyNameConstraints.Parse(TestPki.EncodeNameConstraints(
            ["example.com"], [("198.51.100.0", 24)], [], []));

        constraints.Allows("example.com", UriHostNameType.Dns).Should().BeTrue();
        constraints.Allows("api.example.com", UriHostNameType.Dns).Should().BeTrue();
        constraints.Allows("example.org", UriHostNameType.Dns).Should().BeFalse();
        constraints.Allows("198.51.100.7", UriHostNameType.IPv4).Should().BeTrue();
        constraints.Allows("198.51.101.7", UriHostNameType.IPv4).Should().BeFalse();
    }

    [Fact]
    public void Allows_AuthorityWithoutNameConstraints_AllowsEveryWellFormedName()
    {
        using var root = TestPki.CreateRoot();
        using var authority = TestPki.CreateSubordinate(root);

        var constraints = AiProxyNameConstraints.FromAuthority(authority);

        constraints.Allows("localhost", UriHostNameType.Dns).Should().BeTrue();
        constraints.Allows("10.0.0.1", UriHostNameType.IPv4).Should().BeTrue();
    }

    [Fact]
    public void Constructor_AuthorityWithMalformedNameConstraints_IsRefused()
    {
        using var root = TestPki.CreateRoot();
        using var authority = TestPki.CreateSubordinate(root, [0x30, 0x03, 0x02, 0x01]);

        var create = () => new AiProxyLeafCertificateIssuer(authority);

        create.Should().Throw<CryptographicException>();
    }
}
#endif
