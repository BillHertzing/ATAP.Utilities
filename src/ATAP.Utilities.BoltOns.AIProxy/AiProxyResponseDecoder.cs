using System;
using System.Collections.Generic;
using System.IO;
using System.IO.Compression;
using System.Linq;

namespace ATAP.Utilities.BoltOns.AIProxy;

/// <summary>
/// Decompresses the observer's own copy of a complete response, only to read its token counts. The bytes sent to the
/// client are never touched and the result is never stored. A cut-off stream may decode in part; the usage parser then
/// reports the missing end.
/// </summary>
internal static class AiProxyResponseDecoder
{
    internal const string UnsupportedEncoding = "UnsupportedEncoding";
    internal const string InvalidEncoding = "InvalidEncoding";
    internal const string BodyTooLarge = "BodyTooLarge";

    /// <summary>Returns null and the readable bytes, or the reason why there are none.</summary>
    internal static string? Decode(byte[] body, IEnumerable<string> contentEncodings, int maximumBytes, out byte[] decoded)
    {
        decoded = body;
        var encodings = contentEncodings
            .SelectMany(value => value.Split(',', StringSplitOptions.RemoveEmptyEntries | StringSplitOptions.TrimEntries))
            .Select(value => value.ToLowerInvariant())
            .Where(value => value != "identity")
            .Take(2)
            .ToArray();
        if (encodings.Length == 0)
        {
            return null;
        }

        decoded = [];
        if (encodings.Length > 1 || encodings[0] is not ("gzip" or "x-gzip" or "br" or "deflate"))
        {
            return UnsupportedEncoding;
        }

        try
        {
            using var source = new MemoryStream(body, writable: false);
            using Stream reader = encodings[0] switch
            {
                "br" => new BrotliStream(source, CompressionMode.Decompress),
                "deflate" when HasZlibHeader(body) => new ZLibStream(source, CompressionMode.Decompress),
                "deflate" => new DeflateStream(source, CompressionMode.Decompress),
                _ => new GZipStream(source, CompressionMode.Decompress),
            };
            using var result = new MemoryStream();
            var buffer = new byte[16 * 1024];
            int read;
            while ((read = reader.Read(buffer)) > 0)
            {
                if (result.Length + read > maximumBytes)
                {
                    return BodyTooLarge;
                }

                result.Write(buffer, 0, read);
            }

            decoded = result.ToArray();
            return null;
        }
        catch (Exception error) when (error is InvalidDataException or InvalidOperationException or IOException)
        {
            return InvalidEncoding;
        }
    }

    // "deflate" means zlib by the HTTP standard, but some servers send the bare stream. No bare stream made by a normal
    // compressor starts with these two bytes.
    private static bool HasZlibHeader(byte[] body) =>
        body.Length >= 2 && (body[0] & 0x0F) == 8 && ((body[0] << 8) | body[1]) % 31 == 0;
}
