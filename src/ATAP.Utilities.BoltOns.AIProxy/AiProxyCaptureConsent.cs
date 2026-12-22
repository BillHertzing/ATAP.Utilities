using System;
using System.Threading;
using ATAP.Utilities.BoltOnFoundation;

namespace ATAP.Utilities.BoltOns.AIProxy;

/// <summary>
/// The only place that asks Core whether capture is accepted. Core answers "no" at least once after every withdrawal, so
/// every question must go through here: each "no" raises a number, and a conversation that started under an older number
/// is never stored, even if someone has accepted again since. An error counts as "no".
/// </summary>
internal sealed class AiProxyCaptureConsent(Func<bool> isAccepted)
{
    private readonly Lock gate = new();
    private long refusals;

    internal static AiProxyCaptureConsent For(IBoltOnContext context) =>
        new(() => context.Consents.IsAccepted(AiProxyCaptureSettings.ConsentId));

    /// <summary>Asks now. The number belongs to this answer; keep it with whatever starts under a "yes".</summary>
    internal bool Ask(out long number)
    {
        // Core answers from memory, so asking under this lock does not make traffic wait for a save.
        lock (gate)
        {
            bool accepted;
            try
            {
                accepted = isAccepted();
            }
            catch (Exception)
            {
                accepted = false;
            }

            if (!accepted)
            {
                refusals++;
            }

            number = refusals;
            return accepted;
        }
    }

    internal bool IsAccepted() => Ask(out _);

    /// <summary>True only when the answer is "yes" now and was never "no" since <paramref name="number"/>.</summary>
    internal bool StillCovers(long number) => Ask(out var current) && current == number;
}