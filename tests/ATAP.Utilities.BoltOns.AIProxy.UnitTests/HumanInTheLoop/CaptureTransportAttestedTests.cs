using ATAP.Utilities.BoltOns.AIProxy.UnitTests.TestSupport;
using Xunit;

namespace ATAP.Utilities.BoltOns.AIProxy.UnitTests.HumanInTheLoop;

/// <summary>
/// Transport cases share the forwarding attestations. Capture cases need separate evidence from a consented,
/// isolated activation and a read-only check of its private store.
/// </summary>
[Trait("Category", "HumanInTheLoop")]
public sealed class CaptureTransportAttestedTests
{
    private const string CaptureAttestationNeeded =
        "Requires a separate capture attestation from an isolated, consented activation and its private store.";

    [AttestedFact("HITL-01")] public void TaskOwnedLoopbackListener_Starts() => AttestationAssert.Passed("HITL-01");

    [AttestedFact("HITL-03")] public void UnauthenticatedConnect_Receives407WithZeroOriginDials() => AttestationAssert.Passed("HITL-03");

    [AttestedFact("HITL-05")] public void UnlistedProviderPath_Receives403WithZeroOriginDials() => AttestationAssert.Passed("HITL-05");

    [Fact(Skip = CaptureAttestationNeeded)] public void Denials_AdmitNoObservation() { }

    // Transport half only: Claude Code completes an exchange through the proxy. Bytes, digests and usage need capture.
    [AttestedFact("HITL-09")] public void ClaudeCodeJson_ExactBytesDigestsHarnessProtocolAndUsageObserved() => AttestationAssert.Passed("HITL-09");

    // Transport half only: Claude Desktop streams through the proxy. Bytes, digests and usage need capture.
    [AttestedFact("HITL-10")] public void ClaudeDesktopSse_ExactBytesDigestsHarnessProtocolAndUsageObserved() => AttestationAssert.Passed("HITL-10");

    [Fact(Skip = CaptureAttestationNeeded)] public void PolicyExcludedCapture_LeavesAllowedForwardingIntact() { }

    // Forwarding half only (HITL-07); "without an observation" needs capture.
    [AttestedFact("HITL-07")] public void StartupException_ForwardedWithoutAnObservation() => AttestationAssert.Passed("HITL-07");

    // Relay half only (HITL-10); "publishes no observation" needs capture.
    [AttestedFact("HITL-10")] public void OpaqueDesktopRelay_PreservesBytesAndPublishesNoObservation() => AttestationAssert.Passed("HITL-10");

    [AttestedFact("HITL-13")] public void Http2SettingsProbe_AdvertisesAlpnH2AndRfc8441WithZeroOriginDials() => AttestationAssert.Passed("HITL-13");

    // Transport half only: Codex exchanges through the proxy. Per-exchange correlation needs capture.
    [AttestedFact("HITL-11")] public void WebSocketHttp1_TwoFragmentedExchangesCorrelatedOnOneOriginConnection() => AttestationAssert.Passed("HITL-11");

    [AttestedFact("HITL-11")] public void WebSocketHttp2_TwoFragmentedExchangesCorrelatedOnOneOriginConnection() => AttestationAssert.Passed("HITL-11");

    [AttestedFact("HITL-12")] public void UnlistedWebSocketPath_Http11And20_Local403AndNoObservation() => AttestationAssert.Passed("HITL-12");

    [Fact(Skip = CaptureAttestationNeeded)] public void OversizedRequest_ForwardedInFullWithLengthAndZeroPartialPayload() { }

    [Fact(Skip = CaptureAttestationNeeded)] public void FullObservationQueue_LeavesForwardingIntactAndDropsExcess() { }

    // Listener half only (HITL-14); clearing sessions and closing the capture sink need capture.
    [AttestedFact("HITL-14")] public void StopAsync_ClearsSessionsClosesSinkAndListener() => AttestationAssert.Passed("HITL-14");

    [Fact(Skip = "No human-in-the-loop equivalent: proving exactly what the origin received needs a controlled origin, " +
                 "and test fixtures for that were declined (2026-11-28).")]
    public void Origin_SeesOnlyExactFixturePayloadsAndNoProxyAuthorization() { }
}
