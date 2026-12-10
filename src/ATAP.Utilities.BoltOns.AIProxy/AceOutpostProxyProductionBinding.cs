using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using System.Text.Json;

namespace ATAP.Utilities.BoltOns.AIProxy;

internal sealed record AceOutpostProxyProductionBinding(
    Guid ProjectId,
    ProxyClientSecret[] Clients,
    string CaSpkiSha256,
    string RootThumbprint,
    string RootDerSha256)
{
    internal const int SchemaVersion = 2;
    internal const string ProductCode = "atap-foundation.ai-proxy";
    internal const string TokenSlot = "aceoutpost-application";
    internal const string BwsPath = @"C:\Program Files\Bitwarden\bws.exe";
    internal const string BwsSha256 = "39FDC70FE07E7D8DB597EB8F7FEEB285A5B320813EC5DF71302F1ABA98B449F4";

    private const int MaximumBindingBytes = 16 * 1024;
    internal static readonly IReadOnlyList<string> ClientLabels =
        Array.AsReadOnly(new[] { "claude-code", "codex", "claude-desktop" });

    internal static AceOutpostProxyProductionBinding Parse(ReadOnlyMemory<byte> bytes, string expectedSid, string expectedVersion)
    {
        if (bytes.Length is <= 0 or > MaximumBindingBytes)
        {
            throw InvalidBinding();
        }

        using var json = JsonDocument.Parse(bytes, new JsonDocumentOptions { MaxDepth = 6 });
        var root = json.RootElement;
        RequireFields(root, "schemaVersion", "productCode", "releaseVersion", "serviceSid", "tokenSlot", "projectId", "clients", "bws", "ca", "root");
        if (!root.GetProperty("schemaVersion").TryGetInt32(out var schema) || schema != SchemaVersion ||
            Text(root, "productCode") != ProductCode || Text(root, "releaseVersion") != expectedVersion ||
            Text(root, "serviceSid") != expectedSid || Text(root, "tokenSlot") != TokenSlot)
        {
            throw InvalidBinding();
        }

        var bws = root.GetProperty("bws");
        RequireFields(bws, "executablePath", "sha256");
        if (!string.Equals(Text(bws, "executablePath"), BwsPath, StringComparison.OrdinalIgnoreCase) ||
            Text(bws, "sha256") != BwsSha256)
        {
            throw InvalidBinding();
        }

        var ca = root.GetProperty("ca");
        RequireFields(ca, "storeLocation", "storeName", "spkiSha256", "bootstrapEnabled");
        // The authority is chosen by this administrator-protected file, not compiled in.
        if (Text(ca, "storeLocation") != "LocalMachine" || Text(ca, "storeName") != "My" ||
            ca.GetProperty("bootstrapEnabled").ValueKind != JsonValueKind.False)
        {
            throw InvalidBinding();
        }

        var caSpkiSha256 = UpperHex(ca, "spkiSha256", 64);

        var anchor = root.GetProperty("root");
        RequireFields(anchor, "storeLocation", "storeName", "thumbprint", "derSha256");
        if (Text(anchor, "storeLocation") != "LocalMachine" || Text(anchor, "storeName") != "Root")
        {
            throw InvalidBinding();
        }

        var rootThumbprint = UpperHex(anchor, "thumbprint", 40);
        var rootDerSha256 = UpperHex(anchor, "derSha256", 64);

        var clients = root.GetProperty("clients");
        if (clients.ValueKind != JsonValueKind.Array || clients.GetArrayLength() != ClientLabels.Count)
        {
            throw InvalidBinding();
        }

        var entries = new List<ProxyClientSecret>(ClientLabels.Count);
        foreach (var entry in clients.EnumerateArray())
        {
            RequireFields(entry, "client", "secretName", "secretId");
            var label = Text(entry, "client");
            var name = Text(entry, "secretName");
            var id = ReadGuid(entry, "secretId");
            if (!ClientLabels.Contains(label, StringComparer.Ordinal) || entries.Any(existing =>
                    existing.Client == label || existing.SecretName == name || existing.SecretId == id))
            {
                throw InvalidBinding();
            }

            entries.Add(new ProxyClientSecret(label, name, id));
        }

        return new AceOutpostProxyProductionBinding(ReadGuid(root, "projectId"), entries.ToArray(), caSpkiSha256,
            rootThumbprint, rootDerSha256);
    }

    private static string UpperHex(JsonElement element, string key, int length)
    {
        var text = Text(element, key);
        return text.Length == length && text.All(character => character is >= '0' and <= '9' or >= 'A' and <= 'F')
            ? text
            : throw InvalidBinding();
    }

    private static void RequireFields(JsonElement element, params string[] fields)
    {
        if (element.ValueKind != JsonValueKind.Object)
        {
            throw InvalidBinding();
        }

        var pending = new HashSet<string>(fields, StringComparer.Ordinal);
        foreach (var property in element.EnumerateObject())
        {
            if (!pending.Remove(property.Name))
            {
                throw InvalidBinding();
            }
        }

        if (pending.Count != 0)
        {
            throw InvalidBinding();
        }
    }

    private static string Text(JsonElement element, string key)
    {
        var value = element.GetProperty(key);
        if (value.ValueKind != JsonValueKind.String || value.GetString() is not { Length: > 0 and <= 512 } text ||
            text != text.Trim() || text.Any(char.IsControl))
        {
            throw InvalidBinding();
        }

        return text;
    }

    private static Guid ReadGuid(JsonElement element, string key) =>
        Guid.TryParseExact(Text(element, key), "D", out var value) && value != Guid.Empty ? value : throw InvalidBinding();

    private static InvalidDataException InvalidBinding() => new("The protected AI Proxy admission binding is invalid.");

}

internal sealed record ProxyClientSecret(string Client, string SecretName, Guid SecretId);
