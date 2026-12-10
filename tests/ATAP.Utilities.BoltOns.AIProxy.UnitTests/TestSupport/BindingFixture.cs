using System;
using System.Text;
using System.Text.Json.Nodes;

namespace ATAP.Utilities.BoltOns.AIProxy.UnitTests.TestSupport;

/// <summary>Synthetic hosted schema-2 bindings containing no real secret or certificate.</summary>
internal static class BindingFixture
{
    internal const string FixtureReleaseVersion = "0.1.1";
    internal const string FixtureSid = "S-1-5-21-101-102-103-1003";
    internal const string SyntheticRedactionCanary = "fixture-sensitive-canary";

    internal const string FixtureCaSpkiSha256 = "FEDCBA9876543210FEDCBA9876543210FEDCBA9876543210FEDCBA9876543210";
    internal const string FixtureRootThumbprint = "89ABCDEF0123456789ABCDEF0123456789ABCDEF";
    internal const string FixtureRootDerSha256 = "89ABCDEF0123456789ABCDEF0123456789ABCDEF0123456789ABCDEF01234567";

    internal static JsonObject MakeBinding()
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

        return new JsonObject
        {
            ["schemaVersion"] = 2,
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
                ["storeLocation"] = "LocalMachine",
                ["storeName"] = "My",
                ["spkiSha256"] = FixtureCaSpkiSha256,
                ["bootstrapEnabled"] = false,
            },
            ["root"] = new JsonObject
            {
                ["storeLocation"] = "LocalMachine",
                ["storeName"] = "Root",
                ["thumbprint"] = FixtureRootThumbprint,
                ["derSha256"] = FixtureRootDerSha256,
            },
        };
    }

    internal static AceOutpostProxyProductionBinding Parse(JsonObject binding) =>
        Parse(binding.ToJsonString());

    internal static AceOutpostProxyProductionBinding Parse(string json) =>
        AceOutpostProxyProductionBinding.Parse(Encoding.UTF8.GetBytes(json), FixtureSid, FixtureReleaseVersion);
}
