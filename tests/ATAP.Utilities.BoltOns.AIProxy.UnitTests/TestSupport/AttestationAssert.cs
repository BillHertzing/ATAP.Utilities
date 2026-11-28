using System;
using FluentAssertions;

namespace ATAP.Utilities.BoltOns.AIProxy.UnitTests.TestSupport;

internal static class AttestationAssert
{
    /// <summary>
    /// Asserts that <paramref name="caseId"/> was attested as passing, by a human, about the build under test,
    /// recently, with the operator's own words recorded.
    /// </summary>
    internal static void Passed(string caseId)
    {
        var attested = HumanAttestation.Case(caseId);

        attested.Result.Should().Be("Pass", "{0} must be attested as passing; a Fail attestation is a failing test", caseId);
        attested.AttestedBy.Should().NotBeNullOrWhiteSpace("a person must make the attestation");
        attested.Attestation.Should().Contain(caseId, "the operator's verbatim chat attestation names the case it attests");
        attested.RecordedBy.Should().NotBeNullOrWhiteSpace("the recording chat must identify itself");
        HumanAttestation.RecordedProductVersion.Should().Be(HumanAttestation.ProductUnderTest,
            "the attestation must be about the product version under test");
        attested.AttestedAtUtc.Should().BeOnOrBefore(DateTimeOffset.UtcNow.AddMinutes(5));
        (DateTimeOffset.UtcNow - attested.AttestedAtUtc).Should().BeLessThan(HumanAttestation.MaximumAge,
            "attestations older than {0} days must be repeated", HumanAttestation.MaximumAge.TotalDays);
    }
}
