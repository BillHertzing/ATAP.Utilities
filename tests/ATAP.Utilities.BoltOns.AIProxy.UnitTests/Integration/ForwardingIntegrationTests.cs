using Xunit;

namespace ATAP.Utilities.BoltOns.AIProxy.UnitTests.Integration;

/// <summary>
/// ProxyForwardingVerification check groups, recorded as skipped integration tests. The harness starts the
/// Titanium runtime on a loopback port with a loopback controlled origin; it has not been ported yet.
/// The harness source is archived at D:\ATAPArtifacts\AgentWork\Sprint0017\Utilities-wt150\AIProxyImport-20261128\Verification-NotImported\ProxyForwardingVerification.cs.
/// </summary>
[Trait("Category", "Integration")]
public sealed class ForwardingIntegrationTests
{
    // The harness's --transport-only mode: no TLS server, only loopback listeners owned by the test.
    private const string TransportReason =
        "Integration, skipped by default, not ported yet. Needs only test-owned loopback listeners now that the product is " +
        "referenced (S1 and S3 are in place); port it from the archived harness as the next step.";

    // Server-side TLS on Windows (Schannel) needs a persisted key container. The harness's --sandbox-tls mode
    // imported PKCS#12 with X509KeyStorageFlags.UserKeySet, which writes key files to the user profile; that is
    // machine state, so it is not done on a workstation.
    private const string TlsReason =
        "Integration, skipped by default, not ported. Needs a disposable guest (E1): the intercepted-TLS origin needs a " +
        "persisted Windows key container (UserKeySet), which writes to the user profile.";

    [Fact(Skip = TransportReason)] public void UnwiredRuntime_FailsBeforeOpeningTheSocket() { }
    [Fact(Skip = TransportReason)] public void Runtime_StartsAnIPv4LoopbackListenerWithControlledInputs() { }
    [Fact(Skip = TlsReason)] public void AuthenticatedAbsoluteHttpsProviderRequest_ReachesOneLoopbackTlsOrigin() { }
    [Fact(Skip = TransportReason)] public void UnlistedProviderPath_ReceivesLocal403WithZeroOriginDials() { }
    [Fact(Skip = TransportReason)] public void MissingProxyCredentials_Refused407Or403WithZeroOriginDials() { }
    [Fact(Skip = TlsReason)] public void ExactClaudeStartupRequest_OverInterceptedTls_ReachesOnlyTheControlledOrigin() { }
    [Fact(Skip = TlsReason)] public void StartupRequest_FromADifferentClient_Refused403WithZeroOriginDials() { }
    [Fact(Skip = TlsReason)] public void StartupRequest_WithAQuery_Refused403WithZeroOriginDials() { }
    [Fact(Skip = TlsReason)] public void ConnectAuthorityAndSniMismatch_ClosedBeforeForwarding() { }
    [Fact(Skip = TransportReason)] public void AuthorizedDesktopTunnel_PreservesOpaqueBytesToOneOrigin() { }
    [Fact(Skip = TransportReason)] public void TunnelDenials_WrongIdentityPortOrHost_Refused403WithZeroOriginDials() { }
    [Fact(Skip = TransportReason)] public void InvalidTunnelCredential_Refused403WithZeroOriginDials() { }
    [Fact(Skip = TlsReason)] public void LegacyWebSocket_Http11Upgrade_ReachesExactlyOneOrigin() { }
    [Fact(Skip = TlsReason)] public void LegacyWebSocket_Rfc8441Http2_UsesThePerRequestBridge() { }
    [Fact(Skip = TransportReason)] public void Origin_SeesNoProxyCredentialHeadersOrUnexpectedDestinations() { }
    [Fact(Skip = TransportReason)] public void StopAsync_ClosesTheLoopbackListenerWithinTheStopBudget() { }
}
