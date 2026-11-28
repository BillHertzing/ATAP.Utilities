using System;
using System.Collections.Generic;
using System.Globalization;
using System.IO;
using System.Linq;
using System.Reflection;
using System.Text.Json;
using Xunit;

namespace ATAP.Utilities.BoltOns.AIProxy.UnitTests.TestSupport;

/// <summary>One human-in-the-loop case as recorded from the operator's chat attestation.</summary>
internal sealed record AttestedCase(
    string Id, string Result, string AttestedBy, DateTimeOffset AttestedAtUtc, string Attestation,
    string RecordedBy, string? Evidence);

/// <summary>
/// The human-in-the-loop attestation record. A chat writes it (with Add-AIProxyHitlAttestation.ps1) from the
/// operator's chat messages and probe output; the tests only read it. The record lives in the ATAP artifacts
/// tree, never in the repository. See HumanInTheLoop\AIProxy-HumanInTheLoop-Procedures.md.
/// </summary>
internal static class HumanAttestation
{
    internal const string RecordVariable = "ATAP_AIPROXY_HITL_RECORD";
    internal static readonly TimeSpan MaximumAge = TimeSpan.FromDays(30);

    private static readonly Lazy<(IReadOnlyDictionary<string, AttestedCase> Cases, string ProductVersion, string? Problem)> Loaded = new(Load);

    /// <summary>The release version the product assembly under test was built as, or null in linked-source mode.</summary>
    internal static string? ProductUnderTest =>
        typeof(AceOutpostProxyRoutePolicy).Assembly.GetCustomAttributes<AssemblyMetadataAttribute>()
            .FirstOrDefault(attribute => attribute.Key == "AceOutpost.BoltOnReleaseVersion")?.Value;

    /// <summary>Why a case cannot run now, or null when it has a recorded attestation for this build.</summary>
    internal static string? WhyNotRunnable(string caseId)
    {
        var (cases, _, problem) = Loaded.Value;
        if (problem is not null) return problem;
        return cases.TryGetValue(caseId, out var attested) && attested.Result != "NotRun"
            ? null
            : $"Human in the loop: {caseId} has no attestation in the record yet. Follow its procedure in " +
              "HumanInTheLoop\\AIProxy-HumanInTheLoop-Procedures.md.";
    }

    internal static AttestedCase Case(string caseId) => Loaded.Value.Cases[caseId];

    internal static string RecordedProductVersion => Loaded.Value.ProductVersion;

    private static (IReadOnlyDictionary<string, AttestedCase>, string, string?) Load()
    {
        var empty = new Dictionary<string, AttestedCase>();
        var path = Environment.GetEnvironmentVariable(RecordVariable)
                   ?? Environment.GetEnvironmentVariable(RecordVariable, EnvironmentVariableTarget.User);
        if (string.IsNullOrWhiteSpace(path))
        {
            return (empty, "", $"Human in the loop: set {RecordVariable} to an attestation record to run this test. " +
                               "See HumanInTheLoop\\AIProxy-HumanInTheLoop-Procedures.md.");
        }

        if (ProductUnderTest is null)
        {
            return (empty, "", "Human in the loop: attested tests need the built product (AIProxyInternalsVisible=true).");
        }

        try
        {
            using var document = JsonDocument.Parse(File.ReadAllBytes(path));
            var root = document.RootElement;
            if (root.GetProperty("schemaVersion").GetInt32() != 1)
            {
                return (empty, "", $"Human in the loop: {path} has an unsupported schemaVersion.");
            }

            var version = root.GetProperty("productVersion").GetString() ?? "";
            var cases = new Dictionary<string, AttestedCase>(StringComparer.Ordinal);
            foreach (var item in root.GetProperty("cases").EnumerateArray())
            {
                var attested = new AttestedCase(
                    item.GetProperty("id").GetString()!,
                    item.GetProperty("result").GetString()!,
                    item.GetProperty("attestedBy").GetString()!,
                    DateTimeOffset.Parse(item.GetProperty("attestedAtUtc").GetString()!, CultureInfo.InvariantCulture),
                    item.GetProperty("attestation").GetString()!,
                    item.GetProperty("recordedBy").GetString()!,
                    item.TryGetProperty("evidence", out var evidence) ? evidence.GetString() : null);
                cases[attested.Id] = attested; // later entries supersede earlier ones for the same case
            }

            return (cases, version, null);
        }
        catch (Exception error) when (error is IOException or JsonException or KeyNotFoundException or FormatException or InvalidOperationException)
        {
            // A malformed record must fail visibly, so every attested test gets the reason instead of silently skipping.
            return (empty, "", $"Human in the loop: the record {path} could not be read ({error.GetType().Name}: {error.Message}).");
        }
    }
}

/// <summary>
/// A test that needs a human in the loop. It is skipped until the attestation record has an entry for
/// <paramref name="caseId"/>; it then passes only for a well-formed Pass attestation about this build.
/// </summary>
internal sealed class AttestedFactAttribute : FactAttribute
{
    public AttestedFactAttribute(string caseId)
    {
        Skip = HumanAttestation.WhyNotRunnable(caseId);
    }
}
