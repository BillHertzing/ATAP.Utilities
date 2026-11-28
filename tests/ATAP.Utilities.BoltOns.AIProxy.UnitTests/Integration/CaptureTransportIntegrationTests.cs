using Xunit;

namespace ATAP.Utilities.BoltOns.AIProxy.UnitTests.Integration;

/// <summary>
/// ProxyCaptureTransportVerification check groups, recorded as skipped integration tests. The harness ran only
/// in its --sandbox-rfc8441 mode inside a disposable offline guest, and refused to run on UTAT022.
/// The harness source is archived at D:\ATAPArtifacts\AgentWork\Sprint0017\Utilities-wt150\AIProxyImport-20261128\Verification-NotImported\ProxyCaptureTransportVerification.cs.
/// </summary>
[Trait("Category", "Integration")]
public sealed class CaptureTransportIntegrationTests
{
    private const string Reason =
        "Integration, skipped by default, not ported. Needs seam S4: an origin-relay / fixture-root seam in " +
        "TitaniumAceOutpostProxyRuntime so the runtime can reach a loopback origin that trusts a test root. The committed " +
        "runtime lacks it (certificate chat, 2026-11-28). The signer half (S2) is answered: AiProxyLeafCertificateIssuer " +
        "signs in-process, so the harness's CurrentUser\\My install (GuestSignerRegistration) is no longer needed and is " +
        "not ported; tests never write a Windows store. The TLS origin also needs a persisted key container (E1).";

    [Fact(Skip = Reason)] public void TaskOwnedLoopbackListener_Starts() { }
    [Fact(Skip = Reason)] public void UnauthenticatedConnect_Receives407WithZeroOriginDials() { }
    [Fact(Skip = Reason)] public void UnlistedProviderPath_Receives403WithZeroOriginDials() { }
    [Fact(Skip = Reason)] public void Denials_AdmitNoObservation() { }
    [Fact(Skip = Reason)] public void ClaudeCodeJson_ExactBytesDigestsHarnessProtocolAndUsageObserved() { }
    [Fact(Skip = Reason)] public void ClaudeDesktopSse_ExactBytesDigestsHarnessProtocolAndUsageObserved() { }
    [Fact(Skip = Reason)] public void PolicyExcludedCapture_LeavesAllowedForwardingIntact() { }
    [Fact(Skip = Reason)] public void StartupException_ForwardedWithoutAnObservation() { }
    [Fact(Skip = Reason)] public void OpaqueDesktopRelay_PreservesBytesAndPublishesNoObservation() { }
    [Fact(Skip = Reason)] public void Http2SettingsProbe_AdvertisesAlpnH2AndRfc8441WithZeroOriginDials() { }
    [Fact(Skip = Reason)] public void WebSocketHttp1_TwoFragmentedExchangesCorrelatedOnOneOriginConnection() { }
    [Fact(Skip = Reason)] public void WebSocketHttp2_TwoFragmentedExchangesCorrelatedOnOneOriginConnection() { }
    [Fact(Skip = Reason)] public void UnlistedWebSocketPath_Http11And20_Local403AndNoObservation() { }
    [Fact(Skip = Reason)] public void OversizedRequest_ForwardedInFullWithLengthAndZeroPartialPayload() { }
    [Fact(Skip = Reason)] public void FullObservationQueue_LeavesForwardingIntactAndDropsExcess() { }
    [Fact(Skip = Reason)] public void StopAsync_ClearsSessionsClosesSinkAndListener() { }
    [Fact(Skip = Reason)] public void Origin_SeesOnlyExactFixturePayloadsAndNoProxyAuthorization() { }
}
