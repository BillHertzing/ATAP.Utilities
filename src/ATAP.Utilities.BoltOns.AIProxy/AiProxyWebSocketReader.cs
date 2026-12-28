using System;
using System.Buffers.Binary;
using System.Collections.Generic;
using System.IO;
using System.IO.Compression;
using System.Linq;
using System.Text;

namespace ATAP.Utilities.BoltOns.AIProxy;

/// <summary>One passive WebSocket direction. Call only with bytes from the admitted transport.</summary>
internal sealed class AiProxyWebSocketReader(int maximumBytes, bool clientToServer, bool compression)
{
    private static readonly UTF8Encoding StrictUtf8 = new(false, true);
    private readonly byte[] header = new byte[14];
    private readonly byte[] control = new byte[125];
    private int headerUsed;
    private int headerNeeded = 2;
    private long frameRemaining;
    private long frameOffset;
    private int opcode;
    private bool final;
    private bool closed;
    internal bool IsClosed => closed;
    private MemoryStream? message;
    private bool messageCompressed;
    private int fragmentCount;
    private long messageBytes;
    private bool skipping;

    /// <summary>Memory held by a message that has not ended yet.</summary>
    internal long HeldBytes => message?.Capacity ?? 0;

    /// <summary>True when the message being skipped was given up for memory and not for its own size.</summary>
    internal bool SkippedForMemory { get; private set; }

    /// <summary>Gives up the unfinished message; it is then skipped like one above the limit.</summary>
    internal bool ReleaseText()
    {
        if (message is null) return false;
        message.Dispose();
        message = null;
        skipping = true;
        SkippedForMemory = true;
        return true;
    }

    /// <summary>
    /// <paramref name="onOversize"/> gets the received size of a text message above the limit. Its content is not kept or
    /// checked, and reading continues with the next message. Without a handler such a message is an error.
    /// </summary>
    internal void Accept(ReadOnlySpan<byte> bytes, Action<byte[]> onText, Action<long>? onOversize = null)
    {
        ArgumentOutOfRangeException.ThrowIfNegativeOrZero(maximumBytes);
        ArgumentNullException.ThrowIfNull(onText);
        Span<byte> scratch = stackalloc byte[512];
        try
        {
            while (!bytes.IsEmpty)
            {
                Require(!closed);
                if (headerUsed < headerNeeded)
                {
                    int count = Math.Min(headerNeeded - headerUsed, bytes.Length);
                    bytes[..count].CopyTo(header.AsSpan(headerUsed));
                    headerUsed += count;
                    bytes = bytes[count..];
                    if (headerUsed < headerNeeded) return;
                    if (headerNeeded == 2)
                    {
                        int indicator = header[1] & 127;
                        headerNeeded = 2 + (indicator == 126 ? 2 : indicator == 127 ? 8 : 0)
                            + (clientToServer ? 4 : 0);
                        Require(((header[1] & 128) != 0) == clientToServer);
                        if (headerUsed < headerNeeded) continue;
                    }
                    BeginFrame(onOversize is not null);
                    if (frameRemaining == 0)
                    {
                        EndFrame(onText, onOversize);
                        if (closed) return;
                        continue;
                    }
                }

                int take = (int)Math.Min(frameRemaining, bytes.Length);
                if (opcode >= 8)
                {
                    for (int i = 0; i < take; i++)
                        control[frameOffset + i] = Unmask(bytes[i], frameOffset + i);
                }
                else if (skipping)
                {
                    // Only the size of a message above the limit is needed; BeginFrame counted it.
                }
                else if (clientToServer)
                {
                    // A small scratch buffer avoids ever modifying Titanium's borrowed input.
                    int copied = 0;
                    while (copied < take)
                    {
                        int count = Math.Min(scratch.Length, take - copied);
                        for (int i = 0; i < count; i++)
                            scratch[i] = Unmask(bytes[copied + i], frameOffset + copied + i);
                        message!.Write(scratch[..count]);
                        copied += count;
                    }
                }
                else
                    message!.Write(bytes[..take]);
                bytes = bytes[take..];
                frameRemaining -= take;
                frameOffset += take;
                if (frameRemaining == 0) EndFrame(onText, onOversize);
                if (closed) return;
            }
        }
        catch (DecoderFallbackException)
        {
            Invalidate();
            throw new InvalidDataException("Invalid WebSocket UTF-8.");
        }
        catch
        {
            Invalidate();
            throw;
        }
    }

    private byte Unmask(byte value, long offset) => clientToServer
        ? (byte)(value ^ header[headerNeeded - 4 + (int)(offset & 3)]) : value;

    private void BeginFrame(bool canSkip)
    {
        final = (header[0] & 128) != 0;
        bool rsv1 = (header[0] & 64) != 0;
        Require((header[0] & 48) == 0);
        opcode = header[0] & 15;
        int indicator = header[1] & 127;
        ulong length = indicator switch
        {
            126 => BinaryPrimitives.ReadUInt16BigEndian(header.AsSpan(2)),
            127 => BinaryPrimitives.ReadUInt64BigEndian(header.AsSpan(2)),
            _ => (ulong)indicator,
        };
        Require(indicator != 126 || length >= 126);
        Require(indicator != 127 || (length >= 65536 && (length >> 63) == 0));

        if (opcode is 8 or 9 or 10)
            Require(final && !rsv1 && length <= 125);
        else
        {
            Require(opcode is 0 or 1);
            if (opcode == 1)
            {
                Require(message is null && !skipping && (!rsv1 || compression));
                message = new MemoryStream();
                messageCompressed = rsv1;
                fragmentCount = 0;
                messageBytes = 0;
                SkippedForMemory = false;
            }
            else
                Require((message is not null || skipping) && !rsv1);
            Require(length <= (ulong)(long.MaxValue - messageBytes));
            messageBytes += (long)length;
            if (!skipping && (++fragmentCount > maximumBytes || messageBytes > maximumBytes))
            {
                Require(canSkip);
                skipping = true;
                message!.Dispose();
                message = null;
            }
        }

        frameRemaining = (long)length;
        frameOffset = 0;
    }

    private void EndFrame(Action<byte[]> onText, Action<long>? onOversize)
    {
        headerUsed = 0;
        headerNeeded = 2;
        if (opcode == 8)
        {
            Require(frameOffset != 1);
            if (frameOffset >= 2)
            {
                ushort code = BinaryPrimitives.ReadUInt16BigEndian(control);
                Require(code is 1000 or 1001 or 1002 or 1003 or 1007 or 1008 or 1009 or 1010 or 1011 or 1012 or 1013 or 1014
                    || code is >= 3000 and <= 4999);
                _ = StrictUtf8.GetCharCount(control.AsSpan(2, (int)frameOffset - 2));
            }
            Invalidate();
        }
        else if (opcode is 0 or 1 && final && skipping)
        {
            skipping = false;
            Require(onOversize is not null);
            onOversize!(messageBytes);
        }
        else if (opcode is 0 or 1 && final)
        {
            var payload = message!.ToArray();
            message.Dispose();
            message = null;
            var text = messageCompressed ? Inflate(payload, maximumBytes) : payload;
            if (text is null)
            {
                // Inflating stops at the limit, so the full text size is unknown: report the received size.
                Require(onOversize is not null);
                onOversize!(messageBytes);
                return;
            }

            _ = StrictUtf8.GetCharCount(text);
            onText(text);
        }
    }

    private void Invalidate()
    {
        closed = true;
        message?.Dispose();
        message = null;
        Array.Clear(header);
        Array.Clear(control);
    }

    // RFC 7692 omits the final four bytes of a SYNC_FLUSH. Restore them,
    // then append an independently read final stored block. The known final
    // block detects premature finalization and many otherwise silent truncations.
    // Null when the text is above the limit.
    private static byte[]? Inflate(byte[] compressed, int maximumBytes)
    {
        using var source = new DeflateVerificationInput(compressed);
        using var inflater = new DeflateStream(source, CompressionMode.Decompress);
        using var result = new MemoryStream();
        Span<byte> scratch = stackalloc byte[4096];
        int read;
        while ((read = inflater.Read(scratch)) != 0)
        {
            if (result.Length + read > (long)maximumBytes + DeflateVerificationInput.MarkerLength) return null;
            result.Write(scratch[..read]);
        }
        Require(source.MarkerFullyRead && result.Length >= DeflateVerificationInput.MarkerLength);
        int textLength = checked((int)result.Length - DeflateVerificationInput.MarkerLength);
        Require(textLength <= maximumBytes && result.GetBuffer().AsSpan(textLength, DeflateVerificationInput.MarkerLength)
            .SequenceEqual(DeflateVerificationInput.Marker));
        return result.GetBuffer().AsSpan(0, textLength).ToArray();
    }

    private static void Require(bool condition)
    {
        if (!condition) throw new InvalidDataException("Unsupported, malformed or oversized WebSocket observation.");
    }

    private sealed class DeflateVerificationInput(byte[] compressed) : Stream
    {
        internal const int MarkerLength = 8;
        // Final stored block (BFINAL=1, LEN=8, NLEN=~8), followed by fixed marker.
        private static readonly byte[] FinalBlock = [1, 8, 0, 247, 255, 19, 243, 79, 187, 5, 112, 211, 44];
        private static readonly byte[] FlushTail = [0, 0, 255, 255];
        internal static ReadOnlySpan<byte> Marker => FinalBlock.AsSpan(5);
        private int payloadOffset;
        private int tailOffset;
        private int markerOffset;
        internal bool MarkerFullyRead => markerOffset == FinalBlock.Length;

        // Never supply the marker in the same read as wire bytes or the tail.
        // One byte at a time for the final block prevents read-ahead past an early BFINAL.
        public override int Read(Span<byte> buffer)
        {
            if (buffer.IsEmpty) return 0;
            if (payloadOffset < compressed.Length)
            {
                int count = Math.Min(buffer.Length, compressed.Length - payloadOffset);
                compressed.AsSpan(payloadOffset, count).CopyTo(buffer);
                payloadOffset += count;
                return count;
            }
            if (tailOffset < FlushTail.Length)
            {
                buffer[0] = FlushTail[tailOffset++];
                return 1;
            }
            if (markerOffset == FinalBlock.Length) return 0;
            buffer[0] = FinalBlock[markerOffset++];
            return 1;
        }
        public override int Read(byte[] buffer, int offset, int count) => Read(buffer.AsSpan(offset, count));
        public override bool CanRead => true;
        public override bool CanSeek => false;
        public override bool CanWrite => false;
        public override long Length => throw new NotSupportedException();
        public override long Position { get => throw new NotSupportedException(); set => throw new NotSupportedException(); }
        public override void Flush() => throw new NotSupportedException();
        public override long Seek(long offset, SeekOrigin origin) => throw new NotSupportedException();
        public override void SetLength(long value) => throw new NotSupportedException();
        public override void Write(byte[] buffer, int offset, int count) => throw new NotSupportedException();
    }
}

internal static class AiProxyWebSocketNegotiation
{
    internal static bool TryParse(IReadOnlyList<string> requestExtensions, IReadOnlyList<string> responseExtensions,
        out bool compression)
    {
        compression = false;
        if (responseExtensions.Count == 0) return true;
        if (!Bounded(requestExtensions) || !Bounded(responseExtensions)) return false;
        // Only one negotiated extension, no duplicates, no unrecognized flags or quoted forms.
        var answers = Split(responseExtensions);
        if (answers.Length != 1 || !TryParameters(answers[0], false, out var answer)
            || !answer.ContainsKey("client_no_context_takeover") || !answer.ContainsKey("server_no_context_takeover"))
            return false;
        foreach (var offer in Split(requestExtensions))
        {
            if (!TryParameters(offer, true, out var offered)) continue;
            if (answer.ContainsKey("client_max_window_bits") && !offered.ContainsKey("client_max_window_bits")) continue;
            if (answer.ContainsKey("server_max_window_bits") && !offered.ContainsKey("server_max_window_bits")) continue;
            compression = true;
            return true;
        }
        return false;
    }

    private static bool Bounded(IReadOnlyList<string> lines)
    {
        // Negotiation is transient; restrict the amount of header text split into tokens.
        if (lines.Count > 64) return false;
        int remaining = 8192;
        foreach (var line in lines)
        {
            if (line is null || line.Length > remaining) return false;
            remaining -= line.Length;
        }
        return true;
    }

    private static string[] Split(IReadOnlyList<string> lines) =>
        lines.SelectMany(line => line.Split(',')).ToArray();

    private static bool TryParameters(string value, bool offer, out Dictionary<string, string?> parameters)
    {
        parameters = new(StringComparer.Ordinal);
        var fields = value.Split(';');
        if (fields[0].Trim(' ', '\t') != "permessage-deflate") return false;
        for (int i = 1; i < fields.Length; i++)
        {
            var field = fields[i].Trim(' ', '\t').Split('=', 2);
            var name = field[0].Trim(' ', '\t');
            var argument = field.Length == 2 ? field[1].Trim(' ', '\t') : null;
            if (!parameters.TryAdd(name, argument)) return false;
            if (name is "client_no_context_takeover" or "server_no_context_takeover")
            {
                if (argument is not null) return false;
            }
            else if (name is "client_max_window_bits" or "server_max_window_bits")
            {
                // Support 15-bit window only. A client may offer the optional value.
                if (argument != "15" && !(offer && name == "client_max_window_bits" && argument is null)) return false;
            }
            else return false;
        }
        return true;
    }
}
