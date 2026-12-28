#if AIPROXY_INTERNALS_VISIBLE
using System;
using System.Security.Cryptography;
using System.Security.Cryptography.X509Certificates;
using ATAP.Utilities.BoltOns.AIProxy.UnitTests.TestSupport;
using FluentAssertions;
using Xunit;

namespace ATAP.Utilities.BoltOns.AIProxy.UnitTests.Certificates;

/// <summary>
/// AceOutpostProxyProductionTrust.VerifyAnchoredChain (0.1.6, plan 74E2CBCE, Bill 2026-12-03: pin the Foundation root).
/// The interception CA must be issued directly by the pinned self-signed root. In-memory certificates only; the
/// production store lookups that feed this check are not exercised here.
/// </summary>
public sealed class AnchoredChainTests
{
    [Fact]
    public void SubordinateIssuedByThePinnedRoot_IsAdmitted()
    {
        using var root = TestPki.CreateRoot();
        using var authority = TestPki.CreateSubordinate(root, TestPki.FoundationNameConstraints());

        var verify = () => AceOutpostProxyProductionTrust.VerifyAnchoredChain(authority, root, root.Thumbprint, TestPki.DerSha256(root));

        verify.Should().NotThrow();
    }

    [Fact]
    public void SelfSignedAuthorityBoundAlone_IsRefused()
    {
        // The 0.1.5 shape (A4313383): the interception CA is its own root. 0.1.6 reverses that on purpose.
        using var selfSigned = TestPki.CreateRoot("CN=AI Proxy synthetic self-signed interception CA");

        var verify = () => AceOutpostProxyProductionTrust.VerifyAnchoredChain(selfSigned, selfSigned, selfSigned.Thumbprint, TestPki.DerSha256(selfSigned));

        verify.Should().Throw<CryptographicException>();
    }

    [Fact]
    public void ChainOfThree_IsRefused()
    {
        using var root = TestPki.CreateRoot();
        using var middle = TestPki.CreateSubordinate(root, name: "CN=AI Proxy synthetic middle CA", pathLengthZero: false);
        using var authority = TestPki.CreateSubordinate(middle);

        var verify = () => AceOutpostProxyProductionTrust.VerifyAnchoredChain(authority, root, root.Thumbprint, TestPki.DerSha256(root));

        verify.Should().Throw<CryptographicException>();
    }

    [Fact]
    public void AuthorityIssuedByAnotherRoot_IsRefused()
    {
        using var pinned = TestPki.CreateRoot("CN=AI Proxy synthetic pinned root");
        using var other = TestPki.CreateRoot("CN=AI Proxy synthetic other root");
        using var authority = TestPki.CreateSubordinate(other);

        var verify = () => AceOutpostProxyProductionTrust.VerifyAnchoredChain(authority, pinned, pinned.Thumbprint, TestPki.DerSha256(pinned));

        verify.Should().Throw<CryptographicException>();
    }

    [Fact]
    public void RootThumbprintPinDiffers_IsRefused()
    {
        using var root = TestPki.CreateRoot();
        using var authority = TestPki.CreateSubordinate(root);

        var verify = () => AceOutpostProxyProductionTrust.VerifyAnchoredChain(authority, root, new string('0', 40), TestPki.DerSha256(root));

        verify.Should().Throw<CryptographicException>();
    }

    [Fact]
    public void RootDigestPinDiffers_IsRefused()
    {
        using var root = TestPki.CreateRoot();
        using var authority = TestPki.CreateSubordinate(root);

        var verify = () => AceOutpostProxyProductionTrust.VerifyAnchoredChain(authority, root, root.Thumbprint, new string('0', 64));

        verify.Should().Throw<CryptographicException>();
    }

    [Fact]
    public void PinnedRootThatIsNotSelfSigned_IsRefused()
    {
        using var top = TestPki.CreateRoot("CN=AI Proxy synthetic top root");
        using var notARoot = TestPki.CreateSubordinate(top, name: "CN=AI Proxy synthetic intermediate posing as root", pathLengthZero: false);
        using var authority = TestPki.CreateSubordinate(notARoot);

        var verify = () => AceOutpostProxyProductionTrust.VerifyAnchoredChain(authority, notARoot, notARoot.Thumbprint, TestPki.DerSha256(notARoot));

        verify.Should().Throw<CryptographicException>();
    }

    // ---- SelectBoundAuthority: the CA is pinned by public key (Bill, 2026-12-03: same key at renewal). ----

    [Fact]
    public void Select_SameKeyRenewalAlongsideTheOriginal_PicksTheOneValidLongest()
    {
        using var root = TestPki.CreateRoot();
        using var key = RSA.Create(2048);
        using var original = TestPki.CreateSubordinate(root, subjectKey: key, notAfter: DateTimeOffset.UtcNow.AddDays(30));
        using var renewed = TestPki.CreateSubordinate(root, subjectKey: key, notAfter: DateTimeOffset.UtcNow.AddYears(1));
        var pin = AceOutpostProxyProductionTrust.SpkiSha256(original);

        var selected = AceOutpostProxyProductionTrust.SelectBoundAuthority(
            [original, renewed], pin, root, root.Thumbprint, TestPki.DerSha256(root), DateTime.UtcNow);

        AceOutpostProxyProductionTrust.SpkiSha256(renewed).Should().Be(pin, "a same-key renewal keeps the SPKI");
        renewed.Thumbprint.Should().NotBe(original.Thumbprint, "a renewal is a new certificate");
        selected.Should().BeSameAs(renewed);
    }

    [Fact]
    public void Select_ExpiredOrNotYetValidCertificateWithThePinnedKey_IsSkipped()
    {
        using var root = TestPki.CreateRoot();
        using var key = RSA.Create(2048);
        using var expired = TestPki.CreateSubordinate(root, subjectKey: key,
            notBefore: DateTimeOffset.UtcNow.AddDays(-2), notAfter: DateTimeOffset.UtcNow.AddDays(-1));
        using var future = TestPki.CreateSubordinate(root, subjectKey: key,
            notBefore: DateTimeOffset.UtcNow.AddDays(1), notAfter: DateTimeOffset.UtcNow.AddYears(1));
        using var current = TestPki.CreateSubordinate(root, subjectKey: key, notAfter: DateTimeOffset.UtcNow.AddDays(10));
        var pin = AceOutpostProxyProductionTrust.SpkiSha256(current);

        var selected = AceOutpostProxyProductionTrust.SelectBoundAuthority(
            [expired, future, current], pin, root, root.Thumbprint, TestPki.DerSha256(root), DateTime.UtcNow);

        selected.Should().BeSameAs(current);
    }

    [Fact]
    public void Select_NoCertificateWithThePinnedKey_IsRefused()
    {
        // Key replacement (a new CSR) changes the SPKI, so the old pin finds nothing: a new binding is required.
        using var root = TestPki.CreateRoot();
        using var replaced = TestPki.CreateSubordinate(root);
        using var oldKeyHolder = TestPki.CreateSubordinate(root);

        var select = () => AceOutpostProxyProductionTrust.SelectBoundAuthority(
            [replaced], AceOutpostProxyProductionTrust.SpkiSha256(oldKeyHolder), root, root.Thumbprint, TestPki.DerSha256(root), DateTime.UtcNow);

        select.Should().Throw<CryptographicException>();
    }

    [Fact]
    public void Select_PinnedKeyWithoutItsPrivateKey_IsRefused()
    {
        using var root = TestPki.CreateRoot();
        using var authority = TestPki.CreateSubordinate(root);
        using var publicOnly = X509CertificateLoader.LoadCertificate(authority.RawData);

        var select = () => AceOutpostProxyProductionTrust.SelectBoundAuthority(
            [publicOnly], AceOutpostProxyProductionTrust.SpkiSha256(authority), root, root.Thumbprint, TestPki.DerSha256(root), DateTime.UtcNow);

        select.Should().Throw<CryptographicException>();
    }

    [Fact]
    public void Select_PinnedKeyIssuedByAnotherRoot_IsRefused()
    {
        // The same key certified under another root (for example the Consulting root) is not the bound authority.
        using var pinned = TestPki.CreateRoot("CN=AI Proxy synthetic pinned root");
        using var other = TestPki.CreateRoot("CN=AI Proxy synthetic other root");
        using var key = RSA.Create(2048);
        using var underOther = TestPki.CreateSubordinate(other, subjectKey: key);

        var select = () => AceOutpostProxyProductionTrust.SelectBoundAuthority(
            [underOther], AceOutpostProxyProductionTrust.SpkiSha256(underOther), pinned, pinned.Thumbprint, TestPki.DerSha256(pinned), DateTime.UtcNow);

        select.Should().Throw<CryptographicException>();
    }

    [Fact]
    public void NullArguments_Throw()
    {
        using var root = TestPki.CreateRoot();

        ((Action)(() => AceOutpostProxyProductionTrust.VerifyAnchoredChain(null!, root, root.Thumbprint, TestPki.DerSha256(root))))
            .Should().Throw<ArgumentNullException>();
        ((Action)(() => AceOutpostProxyProductionTrust.VerifyAnchoredChain(root, null!, root.Thumbprint, TestPki.DerSha256(root))))
            .Should().Throw<ArgumentNullException>();
    }
}
#endif
