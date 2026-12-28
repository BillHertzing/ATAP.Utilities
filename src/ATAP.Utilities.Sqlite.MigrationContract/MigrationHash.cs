using System;
using System.Security.Cryptography;

namespace ATAP.Utilities.Sqlite.MigrationContract;

/// <summary>
/// Script hashes: SHA-256 of the script's exact bytes, as 64 upper-case hexadecimal characters. This is the form
/// <c>MigrationHistory.ScriptSha256</c> requires and the sidecars and manifests carry.
/// </summary>
public static class MigrationHash
{
    /// <summary>The upper-case hex SHA-256 of <paramref name="bytes"/>.</summary>
    public static string Sha256Hex(ReadOnlySpan<byte> bytes) => Convert.ToHexString(SHA256.HashData(bytes));

    /// <summary>True for exactly 64 characters of <c>0-9</c> and <c>A-F</c>; lower case is not well formed.</summary>
    public static bool IsWellFormed(string? value)
    {
        if (value is null || value.Length != 64)
            return false;
        foreach (var c in value)
        {
            if (c is not ((>= '0' and <= '9') or (>= 'A' and <= 'F')))
                return false;
        }
        return true;
    }
}
