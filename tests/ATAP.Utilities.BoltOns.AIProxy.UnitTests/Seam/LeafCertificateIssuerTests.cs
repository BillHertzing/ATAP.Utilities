#if AIPROXY_INTERNALS_VISIBLE
using System;
using System.Linq;
using System.Net;
using System.Security.Cryptography;
using System.Security.Cryptography.X509Certificates;
using FluentAssertions;
using Xunit;

namespace ATAP.Utilities.BoltOns.AIProxy.UnitTests.Certificates;

/// <summary>
/// AiProxyLeafCertificateIssuer (0.1.4, 2e86c7c56). The authority is an in-memory CA with an ephemeral key; no
/// certificate store is opened. Each issued leaf is loaded by the product with X509KeyStorageFlags.UserKeySet, a
/// transient user key the product documents as removed when the certificate is released, so every leaf is disposed.
/// Compiled only when AIProxyInternalsVisible=true (the issuer implements Titanium's ICertificateCache).
/// </summary>
public sealed class LeafCertificateIssuerTests
{
    private const string ServerAuthentication = "1.3.6.1.5.5.7.3.1";

    [Fact]
    public void LoadCertificate_DnsName_IssuesAServerLeafChainedToTheAuthority()
    {
        // Arrange
        using var authority = CreateAuthority(DateTimeOffset.UtcNow.AddDays(-1), DateTimeOffset.UtcNow.AddDays(365));
        var issuer = new AiProxyLeafCertificateIssuer(authority);

        // Act
        using var leaf = issuer.LoadCertificate("api.anthropic.com", X509KeyStorageFlags.DefaultKeySet);

        // Assert
        leaf.HasPrivateKey.Should().BeTrue();
        leaf.GetNameInfo(X509NameType.SimpleName, false).Should().Be("api.anthropic.com");
        leaf.IssuerName.RawData.Should().Equal(authority.SubjectName.RawData);
        San(leaf).EnumerateDnsNames().Should().Equal("api.anthropic.com");
        leaf.Extensions.OfType<X509BasicConstraintsExtension>().Single().CertificateAuthority.Should().BeFalse();
        leaf.Extensions.OfType<X509KeyUsageExtension>().Single().KeyUsages.Should()
            .Be(X509KeyUsageFlags.DigitalSignature | X509KeyUsageFlags.KeyEncipherment);
        leaf.Extensions.OfType<X509EnhancedKeyUsageExtension>().Single().EnhancedKeyUsages.Cast<Oid>()
            .Select(oid => oid.Value).Should().Equal(ServerAuthentication);
        leaf.Extensions.OfType<X509SubjectKeyIdentifierExtension>().Should().ContainSingle();
        leaf.Extensions.OfType<X509AuthorityKeyIdentifierExtension>().Single().KeyIdentifier!.Value.ToArray()
            .Should().Equal(Convert.FromHexString(authority.Extensions.OfType<X509SubjectKeyIdentifierExtension>().Single().SubjectKeyIdentifier!));
        ChainsTo(leaf, authority).Should().BeTrue("the leaf must validate against the issuing authority alone");
    }

    [Fact]
    public void LoadCertificate_DnsName_IsValidNowForAtMostThirtyDaysWithAPositiveSixteenByteSerial()
    {
        using var authority = CreateAuthority(DateTimeOffset.UtcNow.AddDays(-1), DateTimeOffset.UtcNow.AddDays(365));
        var issuer = new AiProxyLeafCertificateIssuer(authority);
        var before = DateTime.UtcNow;

        using var leaf = issuer.LoadCertificate("chatgpt.com", X509KeyStorageFlags.DefaultKeySet);

        leaf.NotBefore.ToUniversalTime().Should().BeBefore(before);
        leaf.NotAfter.ToUniversalTime().Should().BeAfter(before)
            .And.BeOnOrBefore(DateTime.UtcNow + AiProxyLeafCertificateIssuer.LeafLifetime);
        var serial = leaf.SerialNumberBytes.ToArray();
        serial.Should().HaveCount(16);
        (serial[0] & 0x80).Should().Be(0, "SerialNumberBytes is big-endian; a clear top bit keeps the serial positive");
        serial[0].Should().BeGreaterThan(0, "the product forces a nonzero leading byte, so the serial keeps all 16 bytes");
    }

    [Fact]
    public void LoadCertificate_TwoLeaves_HaveDifferentSerialsAndKeys()
    {
        using var authority = CreateAuthority(DateTimeOffset.UtcNow.AddDays(-1), DateTimeOffset.UtcNow.AddDays(365));
        var issuer = new AiProxyLeafCertificateIssuer(authority);

        using var first = issuer.LoadCertificate("chatgpt.com", X509KeyStorageFlags.DefaultKeySet);
        using var second = issuer.LoadCertificate("chatgpt.com", X509KeyStorageFlags.DefaultKeySet);

        first.SerialNumber.Should().NotBe(second.SerialNumber);
        first.PublicKey.EncodedKeyValue.RawData.Should().NotEqual(second.PublicKey.EncodedKeyValue.RawData);
    }

    [Fact]
    public void LoadCertificate_IPv4Address_UsesAnIpAddressSubjectAlternativeName()
    {
        using var authority = CreateAuthority(DateTimeOffset.UtcNow.AddDays(-1), DateTimeOffset.UtcNow.AddDays(365));
        var issuer = new AiProxyLeafCertificateIssuer(authority);

        using var leaf = issuer.LoadCertificate("192.0.2.10", X509KeyStorageFlags.DefaultKeySet);

        var san = San(leaf);
        san.EnumerateIPAddresses().Should().Equal(IPAddress.Parse("192.0.2.10"));
        san.EnumerateDnsNames().Should().BeEmpty();
    }

    [Fact]
    public void LoadCertificate_NameLongerThanSixtyFourCharacters_KeepsTheFullNameInTheSanOnly()
    {
        using var authority = CreateAuthority(DateTimeOffset.UtcNow.AddDays(-1), DateTimeOffset.UtcNow.AddDays(365));
        var issuer = new AiProxyLeafCertificateIssuer(authority);
        var name = new string('a', 60) + ".example.invalid";

        using var leaf = issuer.LoadCertificate(name, X509KeyStorageFlags.DefaultKeySet);

        leaf.GetNameInfo(X509NameType.SimpleName, false).Should().Be("AceOutpost interception");
        San(leaf).EnumerateDnsNames().Should().Equal(name);
    }

    [Theory]
    [InlineData("")]
    [InlineData("::1")]
    [InlineData("2001:db8::1")]
    // Uri.CheckHostName accepts underscores as DNS names, so "bad_name" is issued, not refused.
    [InlineData("two words")]
    [InlineData("api.anthropic.com:443")]
    public void LoadCertificate_HostThatIsNotADnsNameOrIPv4_IsRefused(string host)
    {
        using var authority = CreateAuthority(DateTimeOffset.UtcNow.AddDays(-1), DateTimeOffset.UtcNow.AddDays(365));
        var issuer = new AiProxyLeafCertificateIssuer(authority);

        var issue = () => issuer.LoadCertificate(host, X509KeyStorageFlags.DefaultKeySet);

        issue.Should().Throw<ArgumentException>();
    }

    [Fact]
    public void LoadCertificate_NullOrOverlongHost_IsRefused()
    {
        using var authority = CreateAuthority(DateTimeOffset.UtcNow.AddDays(-1), DateTimeOffset.UtcNow.AddDays(365));
        var issuer = new AiProxyLeafCertificateIssuer(authority);
        var overlong = string.Join('.', Enumerable.Repeat(new string('a', 63), 4)); // 255 characters

        issuer.Invoking(candidate => candidate.LoadCertificate(null!, X509KeyStorageFlags.DefaultKeySet)).Should().Throw<ArgumentException>();
        issuer.Invoking(candidate => candidate.LoadCertificate(overlong, X509KeyStorageFlags.DefaultKeySet)).Should().Throw<ArgumentException>();
    }

    [Fact]
    public void LoadCertificate_AuthorityExpiringSoon_ClampsTheLeafToTheAuthority()
    {
        // Whole seconds, because certificate validity is encoded at one-second precision.
        var authorityNotAfter = DateTimeOffset.FromUnixTimeSeconds(DateTimeOffset.UtcNow.AddDays(2).ToUnixTimeSeconds());
        using var authority = CreateAuthority(DateTimeOffset.UtcNow.AddDays(-1), authorityNotAfter);
        var issuer = new AiProxyLeafCertificateIssuer(authority);

        using var leaf = issuer.LoadCertificate("chatgpt.com", X509KeyStorageFlags.DefaultKeySet);

        leaf.NotAfter.ToUniversalTime().Should().Be(authority.NotAfter.ToUniversalTime());
    }

    [Fact]
    public void LoadCertificate_AuthorityStartedRecently_ClampsTheLeafStartToTheAuthority()
    {
        var authorityNotBefore = DateTimeOffset.FromUnixTimeSeconds(DateTimeOffset.UtcNow.AddMinutes(-5).ToUnixTimeSeconds());
        using var authority = CreateAuthority(authorityNotBefore, DateTimeOffset.UtcNow.AddDays(365));
        var issuer = new AiProxyLeafCertificateIssuer(authority);

        using var leaf = issuer.LoadCertificate("chatgpt.com", X509KeyStorageFlags.DefaultKeySet);

        leaf.NotBefore.ToUniversalTime().Should().Be(authority.NotBefore.ToUniversalTime());
    }

    [Theory]
    [InlineData(-10, -1)] // expired
    [InlineData(1, 10)]   // not yet valid
    public void LoadCertificate_AuthorityOutsideItsValidity_IsRefused(int startDays, int endDays)
    {
        using var authority = CreateAuthority(DateTimeOffset.UtcNow.AddDays(startDays), DateTimeOffset.UtcNow.AddDays(endDays));
        var issuer = new AiProxyLeafCertificateIssuer(authority);

        var issue = () => issuer.LoadCertificate("chatgpt.com", X509KeyStorageFlags.DefaultKeySet);

        issue.Should().Throw<CryptographicException>();
    }

    [Fact]
    public void LoadCertificate_AuthorityWithoutItsPrivateKey_IsRefused()
    {
        using var authority = CreateAuthority(DateTimeOffset.UtcNow.AddDays(-1), DateTimeOffset.UtcNow.AddDays(365));
        using var publicOnly = X509CertificateLoader.LoadCertificate(authority.RawData);
        var issuer = new AiProxyLeafCertificateIssuer(publicOnly);

        var issue = () => issuer.LoadCertificate("chatgpt.com", X509KeyStorageFlags.DefaultKeySet);

        issue.Should().Throw<CryptographicException>();
    }

    [Fact]
    public void RootCertificateCalls_ReturnTheAdmittedAuthorityAndNeverReplaceIt()
    {
        // Arrange
        using var authority = CreateAuthority(DateTimeOffset.UtcNow.AddDays(-1), DateTimeOffset.UtcNow.AddDays(365));
        using var other = CreateAuthority(DateTimeOffset.UtcNow.AddDays(-1), DateTimeOffset.UtcNow.AddDays(365));
        var issuer = new AiProxyLeafCertificateIssuer(authority);

        // Act
        issuer.SaveRootCertificate("rootCert.pfx", "unused", other);
        issuer.SaveCertificate("chatgpt.com", other);
        issuer.Clear();
        var root = issuer.LoadRootCertificate("rootCert.pfx", "unused", X509KeyStorageFlags.DefaultKeySet);

        // Assert
        root.Should().BeSameAs(authority);
    }

    [Fact]
    public void Constructor_NullAuthority_Throws()
    {
        var create = () => new AiProxyLeafCertificateIssuer(null!);

        create.Should().Throw<ArgumentNullException>();
    }

    private static X509Certificate2 CreateAuthority(DateTimeOffset notBefore, DateTimeOffset notAfter)
    {
        using var key = RSA.Create(2048);
        var request = new CertificateRequest("CN=AI Proxy synthetic test authority", key, HashAlgorithmName.SHA256, RSASignaturePadding.Pkcs1);
        request.CertificateExtensions.Add(new X509BasicConstraintsExtension(true, false, 0, true));
        request.CertificateExtensions.Add(new X509KeyUsageExtension(X509KeyUsageFlags.KeyCertSign | X509KeyUsageFlags.CrlSign, true));
        request.CertificateExtensions.Add(new X509SubjectKeyIdentifierExtension(request.PublicKey, false));
        return request.CreateSelfSigned(notBefore, notAfter);
    }

    private static X509SubjectAlternativeNameExtension San(X509Certificate2 leaf) =>
        leaf.Extensions.OfType<X509SubjectAlternativeNameExtension>().Single();

    private static bool ChainsTo(X509Certificate2 leaf, X509Certificate2 authority)
    {
        using var chain = new X509Chain();
        chain.ChainPolicy.TrustMode = X509ChainTrustMode.CustomRootTrust;
        chain.ChainPolicy.CustomTrustStore.Add(authority);
        chain.ChainPolicy.RevocationMode = X509RevocationMode.NoCheck;
        chain.ChainPolicy.DisableCertificateDownloads = true;
        return chain.Build(leaf);
    }
}
#endif
