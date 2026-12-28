using Xunit;

namespace ATAP.Utilities.BoltOns.AIProxy.UnitTests.Admission;

/// <summary>
/// Stand-ins for Seam\AdmissionLifecycleTests.cs, compiled only in linked-source mode (AIProxyInternalsVisible=false) so the
/// three ProxyAdmissionVerification lifecycle scenarios stay visible as skipped tests instead of vanishing.
/// </summary>
public sealed class AdmissionLifecycleTests
{
    private const string Reason =
        "Linked-source mode (AIProxyInternalsVisible=false): AiProxyAdmissionLifecycle depends on Titanium and BoltOnFoundation " +
        "types that cannot be linked as source. The full test is in Seam\\AdmissionLifecycleTests.cs and runs in the default " +
        "ProjectReference mode.";

    [Fact(Skip = Reason)]
    public void StartAsync_RejectedAdmission_NeverOpensSqliteOrListenerAndSanitizesClientStatus()
    {
    }

    [Fact(Skip = Reason)]
    public void StartAsync_DatabaseFailureAfterAdmission_DisposesTrustKeepsListenerClosedAndCorrelates()
    {
    }

    [Fact(Skip = Reason)]
    public void StartAsync_CanceledAdmission_StaysClosed()
    {
    }
}
