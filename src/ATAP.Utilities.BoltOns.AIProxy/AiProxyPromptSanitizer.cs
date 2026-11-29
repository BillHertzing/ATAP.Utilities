using System;
using System.Collections.Generic;
using System.IO;
using System.Security.Cryptography;
using System.Text;
using System.Text.Json;
using System.Text.RegularExpressions;

namespace ATAP.Utilities.BoltOns.AIProxy;

/// <summary>A sanitized prompt ready for <c>AISupervisorPrompt</c>: the text and its SanitizerV1 classification code.</summary>
internal sealed record SanitizedPrompt(string Text, string ClassificationCode);

/// <summary>
/// SanitizerV1 (Ace-OperationalData-Design.md revision 2, section 5.4). Runs on the device before a prompt row is
/// written, so the stored and uploaded row never holds unsanitized text. The redaction patterns come from the embedded
/// <c>SanitizerV1.patterns.json</c>, pinned by SHA-256; AceCommander re-checks uploaded rows with a pinned copy of the
/// same file. A pattern change is SanitizerV2 with a new file and new codes: the V1 file is never edited.
/// </summary>
/// <remarks>
/// Order: normalize (lone surrogates to U+FFFD, NFC, line endings to LF), redact each kind in file order, replace the
/// user-profile path segment, trim, cut to 8,192 UTF-16 units without splitting a surrogate pair, then repeat the scan
/// until the text is stable so a cut can never leave a match behind. A user-profile replacement counts as a redaction.
/// Every pattern runs with RegexOptions.NonBacktracking, so time is linear in the input.
/// </remarks>
internal static class AiProxyPromptSanitizer
{
    internal const string ResourceName = "ATAP.Utilities.BoltOns.AIProxy.SanitizerV1.patterns.json";

    /// <summary>SHA-256 of the embedded pattern file. AceCommander pins the same value for its copy.</summary>
    internal const string PatternSetSha256 = "59AC90476BABC7AA3A29CEFECE1A8C144213AAC101ED12A974159E8F4244319A";

    internal const string Clean = "SanitizerV1.Clean";
    internal const string Redacted = "SanitizerV1.Redacted";
    internal const string Truncated = "SanitizerV1.Truncated";
    internal const string RedactedTruncated = "SanitizerV1.RedactedTruncated";

    private const int MaximumPasses = 8;

    private static readonly Lazy<PatternSet> Patterns = new(() => PatternSet.Load(ReadEmbedded()));

    internal static int MaximumLength => Patterns.Value.MaximumLength;

    /// <summary>Sanitizes typed user text. Returns null when nothing remains, so no prompt row is written.</summary>
    internal static SanitizedPrompt? Sanitize(string? text)
    {
        if (string.IsNullOrEmpty(text))
        {
            return null;
        }

        var set = Patterns.Value;
        var current = Normalize(text);
        var redacted = false;
        var truncated = false;
        for (var pass = 0; pass < MaximumPasses; pass++)
        {
            var changed = false;
            foreach (var (kind, regex) in set.Redactions)
            {
                var next = regex.Replace(current, "[REDACTED:" + kind + "]");
                changed |= !ReferenceEquals(next, current) && !string.Equals(next, current, StringComparison.Ordinal);
                current = next;
            }

            var withPaths = set.UserProfilePath.Replace(current, set.UserProfileReplacement);
            changed |= !string.Equals(withPaths, current, StringComparison.Ordinal);
            current = withPaths.Trim();
            redacted |= changed;

            if (current.Length > set.MaximumLength)
            {
                var cut = set.MaximumLength;
                if (char.IsHighSurrogate(current[cut - 1]))
                {
                    cut--;
                }

                current = current[..cut].TrimEnd();
                truncated = true;
                changed = true;
            }

            if (!changed)
            {
                break;
            }

            if (pass == MaximumPasses - 1)
            {
                throw new InvalidDataException("The prompt sanitizer did not reach a stable result.");
            }
        }

        if (current.Length == 0)
        {
            return null;
        }

        var code = (redacted, truncated) switch
        {
            (false, false) => Clean,
            (true, false) => Redacted,
            (false, true) => Truncated,
            _ => RedactedTruncated,
        };
        return new SanitizedPrompt(current, code);
    }

    /// <summary>True when any SanitizerV1 pattern matches: the check AceCommander repeats on every uploaded row.</summary>
    internal static bool ContainsSensitive(string text)
    {
        var set = Patterns.Value;
        foreach (var (_, regex) in set.Redactions)
        {
            if (regex.IsMatch(text))
            {
                return true;
            }
        }

        return set.UserProfilePath.IsMatch(text);
    }

    /// <summary>
    /// The text the user typed in the last user turn of a provider request body (Anthropic Messages, OpenAI Chat and
    /// Responses, and Codex <c>response.create</c> messages). Excludes system text, earlier turns, assistant text,
    /// tool calls and results, attachments and images, and harness-injected tag blocks. Null when there is none or the
    /// body is not JSON.
    /// </summary>
    internal static string? ExtractLastUserText(ReadOnlySpan<byte> requestBody)
    {
        JsonDocument document;
        try
        {
            var reader = new Utf8JsonReader(requestBody, new JsonReaderOptions { MaxDepth = 64 });
            document = JsonDocument.ParseValue(ref reader);
        }
        catch (JsonException)
        {
            return null;
        }

        using (document)
        {
            var root = document.RootElement;
            if (root.ValueKind != JsonValueKind.Object)
            {
                return null;
            }

            // Codex WebSocket: {"type":"response.create", ...} with the request either inline or under "response".
            if (root.TryGetProperty("type", out var type) && type.ValueKind == JsonValueKind.String &&
                type.ValueEquals("response.create") && root.TryGetProperty("response", out var inner) &&
                inner.ValueKind == JsonValueKind.Object)
            {
                root = inner;
            }

            string? text = null;
            if (root.TryGetProperty("messages", out var messages) && messages.ValueKind == JsonValueKind.Array)
            {
                text = LastUserText(messages);
            }
            else if (root.TryGetProperty("input", out var input))
            {
                text = input.ValueKind switch
                {
                    JsonValueKind.String => input.GetString(),
                    JsonValueKind.Array => LastUserText(input),
                    _ => null,
                };
            }

            return text is null ? null : RemoveInjected(text);
        }
    }

    /// <summary>The request's model name, when the body is JSON and names one that fits the exchange column (1-128).</summary>
    internal static string? ExtractModel(ReadOnlySpan<byte> requestBody)
    {
        try
        {
            var reader = new Utf8JsonReader(requestBody, new JsonReaderOptions { MaxDepth = 64 });
            using var document = JsonDocument.ParseValue(ref reader);
            var root = document.RootElement;
            if (root.ValueKind == JsonValueKind.Object && root.TryGetProperty("response", out var inner) &&
                inner.ValueKind == JsonValueKind.Object && inner.TryGetProperty("model", out _))
            {
                root = inner;
            }

            if (root.ValueKind == JsonValueKind.Object && root.TryGetProperty("model", out var model) &&
                model.ValueKind == JsonValueKind.String && model.GetString()?.Trim() is { Length: > 0 and <= 128 } name)
            {
                return name;
            }
        }
        catch (JsonException)
        {
        }

        return null;
    }

    private static string? LastUserText(JsonElement items)
    {
        for (var index = items.GetArrayLength() - 1; index >= 0; index--)
        {
            var item = items[index];
            if (item.ValueKind != JsonValueKind.Object || !item.TryGetProperty("role", out var role) ||
                role.ValueKind != JsonValueKind.String)
            {
                continue;
            }

            if (!role.ValueEquals("user"))
            {
                continue;
            }

            if (!item.TryGetProperty("content", out var content))
            {
                return null;
            }

            if (content.ValueKind == JsonValueKind.String)
            {
                return content.GetString();
            }

            if (content.ValueKind != JsonValueKind.Array)
            {
                return null;
            }

            var parts = new List<string>();
            foreach (var part in content.EnumerateArray())
            {
                if (part.ValueKind == JsonValueKind.Object && part.TryGetProperty("type", out var partType) &&
                    (partType.ValueEquals("text") || partType.ValueEquals("input_text")) &&
                    part.TryGetProperty("text", out var value) && value.ValueKind == JsonValueKind.String)
                {
                    parts.Add(value.GetString()!);
                }
            }

            return parts.Count == 0 ? null : string.Join("\n", parts);
        }

        return null;
    }

    private static string RemoveInjected(string text)
    {
        var result = text;
        foreach (var tag in Patterns.Value.InjectedTags)
        {
            result = tag.Replace(result, string.Empty);
        }

        return result;
    }

    private static string Normalize(string text)
    {
        var builder = new StringBuilder(text.Length);
        for (var index = 0; index < text.Length; index++)
        {
            var c = text[index];
            if (char.IsHighSurrogate(c) && index + 1 < text.Length && char.IsLowSurrogate(text[index + 1]))
            {
                builder.Append(c).Append(text[++index]);
            }
            else if (char.IsSurrogate(c))
            {
                // A lone surrogate has no UTF-8 encoding: replace it so the hashed and uploaded bytes are identical.
                builder.Append('�');
            }
            else
            {
                builder.Append(c);
            }
        }

        return builder.ToString().Normalize(NormalizationForm.FormC).Replace("\r\n", "\n", StringComparison.Ordinal)
            .Replace('\r', '\n');
    }

    internal static byte[] ReadEmbedded()
    {
        using var stream = typeof(AiProxyPromptSanitizer).Assembly.GetManifestResourceStream(ResourceName)
            ?? throw new InvalidDataException("The SanitizerV1 pattern set is missing.");
        using var copy = new MemoryStream();
        stream.CopyTo(copy);
        return copy.ToArray();
    }

    private sealed record PatternSet(
        int MaximumLength, IReadOnlyList<(string Kind, Regex Regex)> Redactions, Regex UserProfilePath,
        string UserProfileReplacement, IReadOnlyList<Regex> InjectedTags)
    {
        internal static PatternSet Load(byte[] bytes)
        {
            if (!string.Equals(Convert.ToHexString(SHA256.HashData(bytes)), PatternSetSha256, StringComparison.Ordinal))
            {
                throw new InvalidDataException("The SanitizerV1 pattern set differs from its pinned SHA-256.");
            }

            using var document = JsonDocument.Parse(bytes);
            var root = document.RootElement;
            if (root.GetProperty("schemaVersion").GetInt32() != 1 || root.GetProperty("sanitizer").GetString() != "SanitizerV1")
            {
                throw new InvalidDataException("The pattern set is not SanitizerV1.");
            }

            var redactions = new List<(string, Regex)>();
            foreach (var item in root.GetProperty("redactions").EnumerateArray())
            {
                redactions.Add((item.GetProperty("kind").GetString()!, Compile(item)));
            }

            var path = root.GetProperty("userProfilePath");
            var tags = new List<Regex>();
            foreach (var name in root.GetProperty("injectedTags").EnumerateArray())
            {
                var escaped = Regex.Escape(name.GetString()!);
                tags.Add(new Regex($"<{escaped}(?:\\s[^>]*)?>[\\s\\S]*?</{escaped}>",
                    RegexOptions.CultureInvariant | RegexOptions.NonBacktracking));
            }

            return new PatternSet(root.GetProperty("maximumLength").GetInt32(), redactions, Compile(path),
                path.GetProperty("replacement").GetString()!, tags);
        }

        private static Regex Compile(JsonElement item) =>
            new(item.GetProperty("pattern").GetString()!,
                Enum.Parse<RegexOptions>(item.GetProperty("options").GetString()!) | RegexOptions.NonBacktracking);
    }
}
