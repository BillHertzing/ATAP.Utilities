#if AIPROXY_INTERNALS_VISIBLE
using System;

namespace ATAP.Utilities.BoltOns.AIProxy.UnitTests.TestSupport;

/// <summary>
/// Core's side of capture consent as AI Proxy sees it. Like Core, it answers "no" at least once after a withdrawal,
/// even when someone accepts again before the next question.
/// </summary>
internal sealed class TestConsent
{
    private readonly object gate = new();
    private bool accepted;
    private bool owesNo;

    internal TestConsent(bool accepted = true)
    {
        this.accepted = accepted;
        Consent = new AiProxyCaptureConsent(Answer);
    }

    internal static AiProxyCaptureConsent Yes => new TestConsent().Consent;

    internal static AiProxyCaptureConsent No => new TestConsent(false).Consent;

    internal AiProxyCaptureConsent Consent { get; }
    internal int Questions { get; private set; }
    internal bool Throws { get; set; }

    /// <summary>Runs after each answer with the number of questions so far; use it to change consent between two steps.</summary>
    internal Action<int>? AfterAnswer { get; set; }

    internal void Accept()
    {
        lock (gate) { accepted = true; }
    }

    internal void Withdraw()
    {
        lock (gate)
        {
            accepted = false;
            owesNo = true;
        }
    }

    private bool Answer()
    {
        bool answer;
        lock (gate)
        {
            Questions++;
            if (Throws)
            {
                throw new InvalidOperationException("Synthetic consent failure.");
            }

            answer = accepted && !owesNo;
            owesNo = false;
        }

        AfterAnswer?.Invoke(Questions);
        return answer;
    }
}
#endif