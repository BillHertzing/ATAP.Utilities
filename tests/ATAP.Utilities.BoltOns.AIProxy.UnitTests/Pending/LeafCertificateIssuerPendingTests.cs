using Xunit;

namespace ATAP.Utilities.BoltOns.AIProxy.UnitTests.Certificates;

/// <summary>Stand-ins for Seam\LeafCertificateIssuerTests.cs while AIProxyInternalsVisible is false.</summary>
public sealed class LeafCertificateIssuerTests
{
    private const string Reason =
        "Linked-source mode (AIProxyInternalsVisible=false): AiProxyLeafCertificateIssuer implements Titanium's ICertificateCache " +
        "and cannot be linked as source. The full test is in Seam\\LeafCertificateIssuerTests.cs and runs in the default " +
        "ProjectReference mode.";

    [Fact(Skip = Reason)] public void LoadCertificate_DnsName_IssuesAServerLeafChainedToTheAuthority() { }
    [Fact(Skip = Reason)] public void LoadCertificate_DnsName_IsValidNowForAtMostThirtyDaysWithAPositiveSixteenByteSerial() { }
    [Fact(Skip = Reason)] public void LoadCertificate_TwoLeaves_HaveDifferentSerialsAndKeys() { }
    [Fact(Skip = Reason)] public void LoadCertificate_IPv4Address_UsesAnIpAddressSubjectAlternativeName() { }
    [Fact(Skip = Reason)] public void LoadCertificate_NameLongerThanSixtyFourCharacters_KeepsTheFullNameInTheSanOnly() { }
    [Fact(Skip = Reason)] public void LoadCertificate_HostThatIsNotADnsNameOrIPv4_IsRefused() { }
    [Fact(Skip = Reason)] public void LoadCertificate_NullOrOverlongHost_IsRefused() { }
    [Fact(Skip = Reason)] public void LoadCertificate_AuthorityExpiringSoon_ClampsTheLeafToTheAuthority() { }
    [Fact(Skip = Reason)] public void LoadCertificate_AuthorityStartedRecently_ClampsTheLeafStartToTheAuthority() { }
    [Fact(Skip = Reason)] public void LoadCertificate_AuthorityOutsideItsValidity_IsRefused() { }
    [Fact(Skip = Reason)] public void LoadCertificate_AuthorityWithoutItsPrivateKey_IsRefused() { }
    [Fact(Skip = Reason)] public void RootCertificateCalls_ReturnTheAdmittedAuthorityAndNeverReplaceIt() { }
    [Fact(Skip = Reason)] public void Constructor_NullAuthority_Throws() { }
}
