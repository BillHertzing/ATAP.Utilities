using System;
using System.Text;
using System.Text.Json.Nodes;
using Xunit;

namespace ATAP.Utilities.BoltOns.AIProxy.UnitTests.TestSupport;

/// <summary>Which CA section the product binding parser accepts.</summary>
internal enum CaProfile
{
    /// <summary>Neither known profile parses; the CA rules changed again and the tests need updating.</summary>
    Unknown,

    /// <summary>0.1.3, commit d14ca263a: CurrentUser\My plus the compiled-in CA thumbprint and DER digest.</summary>
    PinnedCurrentUser013,

    /// <summary>0.1.4, commit 2e86c7c56 (claim S0017-AIProxyCertChange-20261128-01): LocalMachine\My, identity chosen by the binding file.</summary>
    MachineChosenByBinding014,

    /// <summary>0.1.6 (plan 74E2CBCE): binding schema 2, the CA pinned by public key plus a pinned LocalMachine\Root root.</summary>
    RootedSubordinate016,
}

/// <summary>Synthetic production binding documents. No value here is a real secret, identity or store.</summary>
internal static class BindingFixture
{
    internal const string FixtureReleaseVersion = "0.1.1";
    internal const string FixtureSid = "S-1-5-21-101-102-103-1003";
    internal const string SyntheticRedactionCanary = "fixture-sensitive-canary";

    // The CA pin compiled into 0.1.3 (d14ca263a: RetainedCaThumbprint / RetainedCaDerSha256). Kept as literals
    // because 0.1.4 (2e86c7c56) removed those constants; they let the 0.1.3 profile tests run against that source.
    internal const string CommittedCaThumbprint = "1E9AB6112B86E61262D81FF0B14769130B0098E0";
    internal const string CommittedCaDerSha256 = "E79600C08637741806154A7D0C52CB91187E8AF91DD0D7C6051ADC1146B591FB";

    // A synthetic, well-formed authority identity for the machine profile. It names no real certificate.
    internal const string FixtureCaThumbprint = "0123456789ABCDEF0123456789ABCDEF01234567";
    internal const string FixtureCaDerSha256 = "0123456789ABCDEF0123456789ABCDEF0123456789ABCDEF0123456789ABCDEF";

    // A synthetic, well-formed CA public-key pin and root identity for the 0.1.6 profile. They name no real certificate.
    internal const string FixtureCaSpkiSha256 = "FEDCBA9876543210FEDCBA9876543210FEDCBA9876543210FEDCBA9876543210";
    internal const string FixtureRootThumbprint = "89ABCDEF0123456789ABCDEF0123456789ABCDEF";
    internal const string FixtureRootDerSha256 = "89ABCDEF0123456789ABCDEF0123456789ABCDEF0123456789ABCDEF01234567";

    private static readonly Lazy<CaProfile> Detected = new(Detect);

    /// <summary>The profile the linked product source accepts, detected once by parsing both candidates.</summary>
    internal static CaProfile AcceptedProfile => Detected.Value;

    internal static JsonObject MakeBinding() => MakeBinding(AcceptedProfile == CaProfile.Unknown ? CaProfile.PinnedCurrentUser013 : AcceptedProfile);

    internal static JsonObject MakeBinding(CaProfile profile)
    {
        var clients = new JsonArray();
        foreach (var label in AceOutpostProxyProductionBinding.ClientLabels)
        {
            clients.Add(new JsonObject
            {
                ["client"] = label,
                ["secretName"] = SyntheticRedactionCanary + "-" + label,
                ["secretId"] = Guid.NewGuid().ToString(),
            });
        }

        var rooted = profile == CaProfile.RootedSubordinate016;
        var machine = profile == CaProfile.MachineChosenByBinding014 || rooted;
        var binding = new JsonObject
        {
            ["schemaVersion"] = rooted ? 2 : 1,
            ["productCode"] = AceOutpostProxyProductionBinding.ProductCode,
            ["releaseVersion"] = FixtureReleaseVersion,
            ["serviceSid"] = FixtureSid,
            ["tokenSlot"] = AceOutpostProxyProductionBinding.TokenSlot,
            ["projectId"] = Guid.NewGuid().ToString(),
            ["clients"] = clients,
            ["bws"] = new JsonObject
            {
                ["executablePath"] = AceOutpostProxyProductionBinding.BwsPath,
                ["sha256"] = AceOutpostProxyProductionBinding.BwsSha256,
            },
            ["ca"] = new JsonObject
            {
                ["storeLocation"] = machine ? "LocalMachine" : "CurrentUser",
                ["storeName"] = "My",
                ["thumbprint"] = machine ? FixtureCaThumbprint : CommittedCaThumbprint,
                ["derSha256"] = machine ? FixtureCaDerSha256 : CommittedCaDerSha256,
                ["bootstrapEnabled"] = false,
            },
        };
        if (rooted)
        {
            // 0.1.6 pins the interception CA by public key, so a same-key renewal keeps the binding valid.
            var ca = binding["ca"]!.AsObject();
            ca.Remove("thumbprint");
            ca.Remove("derSha256");
            ca.Remove("bootstrapEnabled");
            ca["spkiSha256"] = FixtureCaSpkiSha256;
            ca["bootstrapEnabled"] = false;
            binding["root"] = new JsonObject
            {
                ["storeLocation"] = "LocalMachine",
                ["storeName"] = "Root",
                ["thumbprint"] = FixtureRootThumbprint,
                ["derSha256"] = FixtureRootDerSha256,
            };
        }

        return binding;
    }

    internal static AceOutpostProxyProductionBinding Parse(JsonObject binding) =>
        Parse(binding.ToJsonString());

    internal static AceOutpostProxyProductionBinding Parse(string json) =>
        AceOutpostProxyProductionBinding.Parse(Encoding.UTF8.GetBytes(json), FixtureSid, FixtureReleaseVersion);

    private static CaProfile Detect()
    {
        foreach (var profile in new[] { CaProfile.PinnedCurrentUser013, CaProfile.MachineChosenByBinding014, CaProfile.RootedSubordinate016 })
        {
            try
            {
                Parse(MakeBinding(profile));
                return profile;
            }
            catch (Exception)
            {
                // Try the next known profile.
            }
        }

        return CaProfile.Unknown;
    }
}

/// <summary>A fact that runs only when the linked product source implements <paramref name="profile"/>.</summary>
internal sealed class CaProfileFactAttribute : FactAttribute
{
    public CaProfileFactAttribute(CaProfile profile)
    {
        var accepted = BindingFixture.AcceptedProfile;
        if (accepted != profile)
        {
            Skip = $"Product binding source implements CA profile {accepted}, not {profile}. " +
                   "The CA rules changed in 0.1.3 (d14ca263a), 0.1.4 (2e86c7c56) and 0.1.6 (plan 74E2CBCE); each profile's tests run only against its source.";
        }
    }
}
