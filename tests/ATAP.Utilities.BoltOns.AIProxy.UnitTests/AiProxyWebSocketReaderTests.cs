#if AIPROXY_INTERNALS_VISIBLE
using System;
using System.Buffers.Binary;
using System.Collections.Generic;
using System.IO;
using System.IO.Compression;
using System.Linq;
using System.Text;
using Xunit;

namespace ATAP.Utilities.BoltOns.AIProxy;

public sealed class AiProxyWebSocketReaderTests
{
    [Theory]
    [InlineData(false)]
    [InlineData(true)]
    public void HandlesBothRolesAndFragmentedCompressedMessagesAcrossArbitrarySlices(bool client)
    {
        var reader = new AiProxyWebSocketReader(4096, client, true);
        var actual = new List<byte[]>();
        var expected = Encoding.UTF8.GetBytes("{\"type\":\"synthetic\",\"text\":\"fragment ☀\"}");
        var data = Compress(expected);
        var split = data.Length / 2;
        var wire = Frame(data[..split], client, 1, false, true)
            .Concat(Frame([1, 2, 3], client, 9))
            .Concat(Frame([1, 2], client, 10))
            .Concat(Frame(data[split..], client, 0))
            .Concat(Frame(Compress(expected), client, 1, true, true))
            .Concat(Frame(expected, client))
            .ToArray();
        var original = wire.ToArray();
        foreach (var value in wire) reader.Accept([value], actual.Add);
        Assert.Equal(original, wire);
        Assert.Equal(3, actual.Count);
        Assert.All(actual, message => Assert.Equal(expected, message));
    }

    [Theory]
    [InlineData(false)]
    [InlineData(true)]
    public void PlainExtendedLengthAndPerMessageLimitResets(bool client)
    {
        var reader = new AiProxyWebSocketReader(200, client, false);
        var expected = Encoding.UTF8.GetBytes(new string('a', 180));
        var frame = Frame(expected, client);
        var output = new List<byte[]>();
        reader.Accept(frame.AsSpan(0, 3), output.Add);
        reader.Accept(frame.AsSpan(3), output.Add);
        reader.Accept(frame, output.Add);
        Assert.Equal(2, output.Count);
        Assert.All(output, item => Assert.Equal(expected, item));
    }

    [Fact]
    public void RejectsInvalidFramingWithoutPublishing()
    {
        byte[][] invalid =
        [
            [0x81, 0x80, 0, 0, 0, 0], // unexpected mask
            [0xA1, 0], // RSV2
            [0xC1, 0], // RSV1 without negotiation
            [0x80, 0], // continuation without initial
            [0x82, 0], // unsupported binary
            [0x09, 0], // nonfinal ping
            [0xC9, 0], // compressed ping
            [0x89, 126, 0, 126], // too large control
            [0x81, 126, 0, 1], // nonminimal
            [0x81, 127, 128, 0, 0, 0, 0, 0, 0, 0], // high bit
            [0x81, 127, 0, 0, 0, 0, 0, 1, 0, 0], // oversize wire length
            [0x81, 2, 0xC0, 0x80], // malformed UTF-8
            [0x88, 1, 0], // short close
            [0x88, 2, 0x03, 0xED], // forbidden 1005 wire close
        ];
        foreach (var frame in invalid)
        {
            var reader = new AiProxyWebSocketReader(64, false, false);
            Assert.Throws<InvalidDataException>(() => reader.Accept(frame, _ => Assert.True(false)));
        }
        var masked = new AiProxyWebSocketReader(64, true, false);
        Assert.Throws<InvalidDataException>(() => masked.Accept([0x81, 0], _ => Assert.True(false)));
    }

    [Fact]
    public void RejectsFragmentSequenceAndOversizeAfterPartialData()
    {
        foreach (var bad in new[] { Frame([1], false, 1), Frame([1], false, 0, true, true), Frame(new byte[5], false, 0) })
        {
            var reader = new AiProxyWebSocketReader(5, false, true);
            reader.Accept(Frame([1], false, 1, false), _ => Assert.True(false));
            Assert.Throws<InvalidDataException>(() => reader.Accept(bad, _ => Assert.True(false)));
        }
    }

    [Theory]
    [InlineData(false)]
    [InlineData(true)]
    public void OversizeMessageIsSkippedWithItsSize_AndTheNextMessageIsRead(bool client)
    {
        var next = Encoding.UTF8.GetBytes("next");
        // One frame; fragments that cross the limit in the last one, with a ping between; and compressed text that expands.
        (byte[] Wire, long Size)[] cases =
        [
            (Frame(new byte[129], client), 129),
            (Frame(new byte[100], client, 1, false).Concat(Frame([1, 2, 3], client, 9)).Concat(Frame(new byte[20], client, 0, false))
                .Concat(Frame(new byte[70_000], client, 0)).ToArray(), 70_120),
            (Frame(Compress(new byte[10_000]), client, 1, true, true), Compress(new byte[10_000]).Length),
        ];
        foreach (var (wire, size) in cases)
        {
            foreach (int slice in new[] { 1, 7, wire.Length })
            {
                var reader = new AiProxyWebSocketReader(128, client, true);
                var texts = new List<byte[]>();
                var skipped = new List<long>();
                foreach (var part in wire.Concat(Frame(next, client)).Chunk(slice)) reader.Accept(part, texts.Add, skipped.Add);
                Assert.Equal(size, Assert.Single(skipped));
                Assert.Equal(next, Assert.Single(texts));
                Assert.False(reader.IsClosed);
            }
        }
    }

    [Fact]
    public void ReleasedUnfinishedMessageIsSkipped_AndTheNextMessageIsRead()
    {
        var reader = new AiProxyWebSocketReader(1000, true, false);
        var texts = new List<byte[]>();
        var skipped = new List<(long Size, bool ForMemory)>();
        void Accept(byte[] wire) => reader.Accept(wire, texts.Add, size => skipped.Add((size, reader.SkippedForMemory)));
        Assert.False(reader.ReleaseText());
        Accept(Frame(new byte[300], true, 1, false));
        Assert.True(reader.HeldBytes >= 300);
        Assert.True(reader.ReleaseText());
        Assert.Equal(0, reader.HeldBytes);
        Accept(Frame(new byte[200], true, 0));
        Accept(Frame(new byte[1001], true));
        Accept(Frame([65], true));
        Assert.Equal([(500, true), (1001, false)], skipped);
        Assert.Equal([65], Assert.Single(texts));
    }

    [Fact]
    public void MalformedFramesAreStillRejectedWhileSkipping()
    {
        foreach (var bad in new[] { Frame([1], false, 1), Frame([1], false, 0, true, true), Frame([1], true, 0) })
        {
            var reader = new AiProxyWebSocketReader(5, false, true);
            reader.Accept(Frame(new byte[9], false, 1, false), _ => Assert.True(false), _ => Assert.True(false));
            Assert.Throws<InvalidDataException>(() => reader.Accept(bad, _ => Assert.True(false), _ => Assert.True(false)));
        }
    }

    [Fact]
    public void CloseDoesNotPublishAbandonedFragment()
    {
        var reader = new AiProxyWebSocketReader(100, false, false);
        reader.Accept(Frame([1], false, 1, false), _ => Assert.True(false));
        reader.Accept(Frame([3, 232], false, 8).Concat(Frame([65], false)).ToArray(), _ => Assert.True(false));
        Assert.True(reader.IsClosed);
        Assert.Throws<InvalidDataException>(() => reader.Accept(Frame([1], false, 0), _ => Assert.True(false)));
    }

    [Fact]
    public void RejectsCompressedBombEarlyFinalAndCorruption()
    {
        byte[] expanded = Encoding.UTF8.GetBytes(new string('a', 10000));
        var bomb = Compress(expanded);
        Assert.True(bomb.Length < 128);
        using var memory = new MemoryStream();
        using (var deflater = new DeflateStream(memory, CompressionLevel.Fastest, true))
            deflater.Write("early final"u8);
        var final = memory.ToArray();
        var valid = Compress("synthetic payload with several distinct characters"u8.ToArray());
        byte[][] invalid = [bomb, final, [0xFF, 0xFF, 0xFF], valid[..^1], valid[..^3], []];
        foreach (var data in invalid)
        {
            var reader = new AiProxyWebSocketReader(128, false, true);
            Assert.Throws<InvalidDataException>(() => reader.Accept(Frame(data, false, 1, true, true), _ => Assert.True(false)));
        }
    }

    [Fact]
    public void EmptyCompressedAndPlainTextSupported()
    {
        var reader = new AiProxyWebSocketReader(8, false, true);
        var output = new List<byte[]>();
        reader.Accept(Frame([0], false, 1, true, true), output.Add);
        reader.Accept(Frame([], false), output.Add);
        Assert.Equal(2, output.Count);
        Assert.All(output, item => Assert.Empty(item));
    }

    [Theory]
    [InlineData("permessage-deflate; client_max_window_bits", "permessage-deflate; client_no_context_takeover; server_no_context_takeover", true)]
    [InlineData("permessage-deflate; client_max_window_bits=15; server_max_window_bits=15", "permessage-deflate; client_no_context_takeover; server_no_context_takeover; client_max_window_bits=15; server_max_window_bits=15", true)]
    [InlineData("permessage-deflate", "permessage-deflate", false)]
    [InlineData("permessage-deflate", "permessage-deflate; client_no_context_takeover", false)]
    [InlineData("permessage-deflate", "permessage-deflate; server_no_context_takeover", false)]
    [InlineData("permessage-deflate", "permessage-deflate; client_no_context_takeover; server_no_context_takeover; client_no_context_takeover", false)]
    [InlineData("permessage-deflate", "permessage-deflate; client_no_context_takeover; server_no_context_takeover; client_max_window_bits=15", false)]
    [InlineData("permessage-deflate; client_max_window_bits=10", "permessage-deflate; client_no_context_takeover; server_no_context_takeover", false)]
    [InlineData("permessage-deflate", "permessage-deflate; client_no_context_takeover; server_no_context_takeover, other", false)]
    [InlineData("other", "permessage-deflate; client_no_context_takeover; server_no_context_takeover", false)]
    public void NegotiationIsStatelessAndFailClosed(string request, string response, bool expected)
    {
        Assert.Equal(expected, AiProxyWebSocketNegotiation.TryParse([request], [response], out var compressed));
        Assert.Equal(expected, compressed);
        Assert.True(AiProxyWebSocketNegotiation.TryParse([request], [], out compressed));
        Assert.False(compressed);
    }

    [Theory]
    [InlineData(false)]
    [InlineData(true)]
    public void IndependentRawDeflateVectorAndValidPrefixBeforeMalformedFrame(bool client)
    {
        // Independent raw DEFLATE sync-flush vector for "Hello", with RFC tail omitted.
        byte[] rfc = [0xF2, 0x48, 0xCD, 0xC9, 0xC9, 0x07, 0x00];
        var reader = new AiProxyWebSocketReader(128, client, true);
        var output = new List<byte[]>();
        var first = Frame(rfc, client, 1, true, true);
        var invalid = Frame([0xC0, 0x80], client);
        var wire = first.Concat(invalid).ToArray();
        var original = wire.ToArray();
        Assert.Throws<InvalidDataException>(() => reader.Accept(wire, output.Add));
        Assert.Equal(original, wire);
        Assert.Equal("Hello", Encoding.UTF8.GetString(Assert.Single(output)));
    }

    [Fact]
    public void NegotiationRefusesUnboundedHeaderTokenization()
    {
        Assert.False(AiProxyWebSocketNegotiation.TryParse([new string('a', 8193)],
            ["permessage-deflate; client_no_context_takeover; server_no_context_takeover"], out var compressed));
        Assert.False(compressed);
        Assert.False(AiProxyWebSocketNegotiation.TryParse(["permessage-deflate"],
            [new string('a', 8193)], out compressed));
        Assert.False(compressed);
    }

    [Fact]
    public void LargeCanonicalFrameIsParsedWithoutWireSizedPreallocation()
    {
        var reader = new AiProxyWebSocketReader(65536, false, false);
        var payload = new byte[65536];
        Array.Fill(payload, (byte)'A');
        var wire = Frame(payload, false);
        var output = new List<byte[]>();
        reader.Accept(wire.AsSpan(0, 9), output.Add);
        Assert.Empty(output);
        reader.Accept(wire.AsSpan(9), output.Add);
        Assert.Equal(payload, Assert.Single(output));
    }

    private static byte[] Compress(byte[] input)
    {
        using var memory = new MemoryStream();
        using var deflater = new DeflateStream(memory, CompressionLevel.Fastest, true);
        deflater.Write(input);
        deflater.Flush();
        var bytes = memory.ToArray();
        Assert.Equal(new byte[] { 0, 0, 255, 255 }, bytes[^4..]);
        return bytes[..^4];
    }

    private static byte[] Frame(byte[] data, bool masked, int opcode = 1, bool fin = true, bool compressed = false)
    {
        byte[] mask = [2, 3, 4, 5];
        int lengthSize = data.Length < 126 ? 0 : data.Length <= 65535 ? 2 : 8;
        int headerSize = 2 + lengthSize + (masked ? 4 : 0);
        var result = new byte[headerSize + data.Length];
        result[0] = (byte)(opcode | (fin ? 128 : 0) | (compressed ? 64 : 0));
        result[1] = (byte)((lengthSize == 0 ? data.Length : lengthSize == 2 ? 126 : 127) | (masked ? 128 : 0));
        if (lengthSize == 2) BinaryPrimitives.WriteUInt16BigEndian(result.AsSpan(2), (ushort)data.Length);
        if (lengthSize == 8) BinaryPrimitives.WriteUInt64BigEndian(result.AsSpan(2), (ulong)data.Length);
        if (masked) mask.CopyTo(result, headerSize - 4);
        for (int i = 0; i < data.Length; i++)
            result[headerSize + i] = masked ? (byte)(data[i] ^ mask[i % 4]) : data[i];
        return result;
    }
}
#endif
