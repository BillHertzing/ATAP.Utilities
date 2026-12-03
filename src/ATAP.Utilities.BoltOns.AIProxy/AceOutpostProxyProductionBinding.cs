using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using System.Runtime.InteropServices;
using System.Security.AccessControl;
using System.Security.Principal;
using System.Text;
using System.Text.Json;
using Microsoft.Win32.SafeHandles;

namespace ATAP.Utilities.BoltOns.AIProxy;

internal sealed record AceOutpostProxyProductionBinding(
    Guid ProjectId,
    ProxyClientSecret[] Clients,
    string CaSpkiSha256,
    string RootThumbprint,
    string RootDerSha256)
{
    // This file is installed separately under the existing protected product data directory.
    internal const string BindingPath = @"C:\ProgramData\ATAP\AceOutpostService\boltOnData\atap-foundation.ai-proxy\AiProxy.ProductionBinding-0.1.6.json";

    // Schema 2 (0.1.6): the interception CA is pinned by its public key (SHA-256 of the DER SubjectPublicKeyInfo), so a
    // same-key renewal needs no binding change (Bill, 2026-12-03: "keep the same key when 4DE54C86 is renewed"). The root
    // that directly issues it is pinned by thumbprint and DER digest.
    internal const int SchemaVersion = 2;
    internal const string ProductCode = "atap-foundation.ai-proxy";
    internal const string TokenSlot = "aceoutpost-application";
    internal const string BwsPath = @"C:\Program Files\Bitwarden\bws.exe";
    internal const string BwsSha256 = "39FDC70FE07E7D8DB597EB8F7FEEB285A5B320813EC5DF71302F1ABA98B449F4";

    private const int MaximumBindingBytes = 16 * 1024;
    private const uint ReadWithSecurity = 0x80020000;
    private const uint OpenExisting = 3;
    private const uint OpenReparsePoint = 0x00200000;
    private const uint DirectoryOrReparsePoint = 0x410;
    private const int WriteOrReplaceRights = 0x500D0156;
    private const string LocalSystem = "S-1-5-18";
    private const string Administrators = "S-1-5-32-544";

    internal static readonly IReadOnlyList<string> ClientLabels =
        Array.AsReadOnly(new[] { "claude-code", "codex", "claude-desktop" });

    internal static AceOutpostProxyProductionBinding ReadProtected(string releaseVersion)
    {
        using var identity = WindowsIdentity.GetCurrent(TokenAccessLevels.Query);
        var serviceSid = identity.User?.Value;
        if (string.IsNullOrWhiteSpace(serviceSid) || !identity.Name.EndsWith("\\SvcAceOutpost", StringComparison.OrdinalIgnoreCase))
        {
            throw InvalidBinding();
        }

        var privateDirectory = new DirectoryInfo(Path.GetDirectoryName(BindingPath)!);
        if ((privateDirectory.Attributes & FileAttributes.ReparsePoint) != 0)
        {
            throw InvalidBinding();
        }

        // Core holds the verified directory chain through activation. Confirm the exact private directory
        // and verify the opened leaf's ACL, path and file identity without following leaf links.
        VerifySecurity(privateDirectory.GetAccessControl(AccessControlSections.Access | AccessControlSections.Owner), serviceSid);
        using var handle = CreateFileW(BindingPath, ReadWithSecurity, FileShare.Read, IntPtr.Zero, OpenExisting,
            OpenReparsePoint, IntPtr.Zero);
        var finalPath = new StringBuilder(512);
        if (handle.IsInvalid || !GetFileInformationByHandle(handle, out var information) ||
            (information.Attributes & DirectoryOrReparsePoint) != 0 || information.NumberOfLinks != 1 ||
            GetFinalPathNameByHandleW(handle, finalPath, (uint)finalPath.Capacity, 0) is 0 or >= 512 ||
            !string.Equals(finalPath.ToString(), @"\\?\" + BindingPath, StringComparison.OrdinalIgnoreCase))
        {
            throw InvalidBinding();
        }

        using var stream = new FileStream(handle, FileAccess.Read);
        VerifySecurity(stream.GetAccessControl(), serviceSid);
        if (stream.Length is <= 0 or > MaximumBindingBytes)
        {
            throw InvalidBinding();
        }

        var bytes = new byte[checked((int)stream.Length)];
        stream.ReadExactly(bytes);
        return Parse(bytes, serviceSid, releaseVersion);
    }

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

    private static void VerifySecurity(FileSystemSecurity security, string serviceSid)
    {
        var descriptor = new RawSecurityDescriptor(security.GetSecurityDescriptorBinaryForm(), 0);
        var acl = descriptor.DiscretionaryAcl;
        if (descriptor.Owner?.Value is not (LocalSystem or Administrators) || acl is null ||
            !descriptor.ControlFlags.HasFlag(ControlFlags.DiscretionaryAclPresent))
        {
            throw InvalidBinding();
        }

        var serviceRead = false;
        foreach (GenericAce entry in acl)
        {
            if (entry is not CommonAce { IsCallback: false, AceQualifier: AceQualifier.AccessAllowed } rule)
            {
                throw InvalidBinding();
            }

            var sid = rule.SecurityIdentifier.Value;
            if (sid is LocalSystem or Administrators)
            {
                continue;
            }

            if (sid != serviceSid || (rule.AccessMask & WriteOrReplaceRights) != 0)
            {
                throw InvalidBinding();
            }

            serviceRead |= (rule.AccessMask & (int)FileSystemRights.ReadData) != 0 &&
                           (rule.AceFlags & AceFlags.InheritOnly) == 0;
        }

        if (!serviceRead)
        {
            throw InvalidBinding();
        }
    }

    private static InvalidDataException InvalidBinding() => new("The protected AI Proxy admission binding is invalid.");

    [DllImport("kernel32.dll", ExactSpelling = true, CharSet = CharSet.Unicode, SetLastError = true)]
    private static extern SafeFileHandle CreateFileW(string path, uint access, FileShare share, IntPtr attributes,
        uint disposition, uint flags, IntPtr template);

    [DllImport("kernel32.dll", ExactSpelling = true, SetLastError = true)]
    [return: MarshalAs(UnmanagedType.Bool)]
    private static extern bool GetFileInformationByHandle(SafeFileHandle file, out FileInformation information);

    [DllImport("kernel32.dll", ExactSpelling = true, CharSet = CharSet.Unicode, SetLastError = true)]
    private static extern uint GetFinalPathNameByHandleW(SafeFileHandle file, StringBuilder path, uint capacity, uint flags);

    [StructLayout(LayoutKind.Sequential)]
    private struct FileInformation
    {
        internal uint Attributes;
        internal System.Runtime.InteropServices.ComTypes.FILETIME Created;
        internal System.Runtime.InteropServices.ComTypes.FILETIME Accessed;
        internal System.Runtime.InteropServices.ComTypes.FILETIME Modified;
        internal uint VolumeSerialNumber;
        internal uint FileSizeHigh;
        internal uint FileSizeLow;
        internal uint NumberOfLinks;
        internal uint FileIndexHigh;
        internal uint FileIndexLow;
    }
}

internal sealed record ProxyClientSecret(string Client, string SecretName, Guid SecretId);
