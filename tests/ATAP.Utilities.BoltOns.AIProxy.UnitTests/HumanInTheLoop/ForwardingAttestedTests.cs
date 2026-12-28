using ATAP.Utilities.BoltOns.AIProxy.UnitTests.TestSupport;
using Xunit;

namespace ATAP.Utilities.BoltOns.AIProxy.UnitTests.HumanInTheLoop;

/// <summary>
/// ProxyForwardingVerification groups, verified with a human in the loop against the deployed proxy instead of
/// test-owned loopback origins. Each test is skipped until its case is attested; the case procedures are in
/// AIProxy-HumanInTheLoop-Procedures.md next to this file.
/// </summary>
[Trait("Category", "HumanInTheLoop")]
public sealed class ForwardingAttestedTests
{
    // HITL-02: admission failure keeps the listener closed. In-process coverage: AdmissionLifecycleTests.
    [AttestedFact("HITL-02")] public void UnwiredRuntime_FailsBeforeOpeningTheSocket() => AttestationAssert.Passed("HITL-02");

    [AttestedFact("HITL-01")] public void Runtime_StartsAnIPv4LoopbackListenerWithControlledInputs() => AttestationAssert.Passed("HITL-01");

    [AttestedFact("HITL-09")] public void AuthenticatedAbsoluteHttpsProviderRequest_ReachesOneLoopbackTlsOrigin() => AttestationAssert.Passed("HITL-09");

    [AttestedFact("HITL-05")] public void UnlistedProviderPath_ReceivesLocal403WithZeroOriginDials() => AttestationAssert.Passed("HITL-05");

    [AttestedFact("HITL-03")] public void MissingProxyCredentials_Refused407Or403WithZeroOriginDials() => AttestationAssert.Passed("HITL-03");

    [AttestedFact("HITL-07")] public void ExactClaudeStartupRequest_OverInterceptedTls_ReachesOnlyTheControlledOrigin() => AttestationAssert.Passed("HITL-07");

    [AttestedFact("HITL-07")] public void StartupRequest_FromADifferentClient_Refused403WithZeroOriginDials() => AttestationAssert.Passed("HITL-07");

    [AttestedFact("HITL-07")] public void StartupRequest_WithAQuery_Refused403WithZeroOriginDials() => AttestationAssert.Passed("HITL-07");

    [AttestedFact("HITL-08")] public void ConnectAuthorityAndSniMismatch_ClosedBeforeForwarding() => AttestationAssert.Passed("HITL-08");

    [AttestedFact("HITL-10")] public void AuthorizedDesktopTunnel_PreservesOpaqueBytesToOneOrigin() => AttestationAssert.Passed("HITL-10");

    [AttestedFact("HITL-06")] public void TunnelDenials_WrongIdentityPortOrHost_Refused403WithZeroOriginDials() => AttestationAssert.Passed("HITL-06");

    [AttestedFact("HITL-04")] public void InvalidTunnelCredential_Refused403WithZeroOriginDials() => AttestationAssert.Passed("HITL-04");

    [AttestedFact("HITL-11")] public void LegacyWebSocket_Http11Upgrade_ReachesExactlyOneOrigin() => AttestationAssert.Passed("HITL-11");

    // Partial equivalent: a human can confirm Codex streams through the proxy, not which HTTP version carried it.
    [AttestedFact("HITL-11")] public void LegacyWebSocket_Rfc8441Http2_UsesThePerRequestBridge() => AttestationAssert.Passed("HITL-11");

    [Fact(Skip = "No human-in-the-loop equivalent: proving that the origin received no proxy credential needs a controlled " +
                 "origin, and test fixtures for that were declined (2026-11-28). Revisit if a controlled origin becomes available.")]
    public void Origin_SeesNoProxyCredentialHeadersOrUnexpectedDestinations() { }

    [AttestedFact("HITL-14")] public void StopAsync_ClosesTheLoopbackListenerWithinTheStopBudget() => AttestationAssert.Passed("HITL-14");
}
