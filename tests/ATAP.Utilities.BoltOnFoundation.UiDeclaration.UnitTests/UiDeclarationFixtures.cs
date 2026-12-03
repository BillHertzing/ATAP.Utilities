using System;
using System.Collections.Generic;
using System.Security.Cryptography;
using System.Text;

namespace ATAP.Utilities.BoltOnFoundation.UiDeclaration.UnitTests;

/// <summary>Test data: a valid AIProxy-style <c>ui.json</c> (design §2.3) and helpers that validate variants of it.</summary>
internal static class UiDeclarationFixtures
{
  public const string ProductCode = "atap-foundation.ai-proxy";

  /// <summary>The design's AIProxy example, completed with its settings, statuses, actions and texts.</summary>
  public const string ValidJson = """
    {
      "uiSchemaVersion": 1,
      "productCode": "atap-foundation.ai-proxy",
      "settings": [
        { "name": "CaptureEnabled", "type": "bool",
          "levels": ["Experimental", "Development", "Integration", "QA", "Production"],
          "surfaces": ["local", "commander"], "applies": "restart", "default": false,
          "description": "Turns capture of AI traffic on or off." },
        { "name": "UploadBatchSize", "type": "integer", "levels": ["Experimental", "Development"],
          "surfaces": ["local"], "applies": "live", "default": 50 },
        { "name": "Label", "type": "string", "levels": ["Experimental"], "surfaces": ["local"], "applies": "live",
          "default": "dev-1", "renamedFrom": ["OldLabel"] }
      ],
      "statuses": [ { "name": "CaptureState", "description": "Why capture is or is not active." } ],
      "actions": [ { "name": "FlushUploads", "surfaces": ["local", "commander"] } ],
      "screens": [
        {
          "id": "capture",
          "title": "AI Proxy capture",
          "sections": [
            {
              "id": "main",
              "title": "Capture",
              "controls": [
                { "id": "captureEnabled", "kind": "switch", "label": "Capture AI traffic",
                  "binding": { "setting": "CaptureEnabled" }, "requiresConsent": "capture",
                  "help": "Uploads sanitized last-turn prompts and usage rows. Raw bodies never leave the device." },
                { "id": "captureState", "kind": "status", "label": "Capture state",
                  "binding": { "status": "CaptureState" } },
                { "id": "flushNow", "kind": "action", "label": "Upload pending rows now",
                  "binding": { "action": "FlushUploads" },
                  "enabledWhen": { "status": "CaptureState", "equals": "Active" },
                  "confirm": { "textKey": "flushConfirm" } },
                { "id": "batchSize", "kind": "number", "label": "Upload batch size",
                  "binding": { "setting": "UploadBatchSize" }, "min": 1, "max": 500, "step": 1 },
                { "id": "label", "kind": "text", "label": "Device label",
                  "binding": { "setting": "Label" }, "maxLength": 32, "pattern": "[a-z0-9-]+", "secret": false }
              ]
            }
          ]
        }
      ],
      "texts": { "flushConfirm": "Upload every pending row now?" }
    }
    """;

  public static readonly IReadOnlyList<string> Consents = ["capture"];

  public static string Sha256(byte[] bytes) => Convert.ToHexString(SHA256.HashData(bytes));

  /// <summary>Validates <paramref name="json"/> with a matching hash, so later checks are reached.</summary>
  public static UiValidationResult Validate(string json, string productCode = ProductCode, IReadOnlyList<string>? consents = null)
  {
    var bytes = Encoding.UTF8.GetBytes(json);
    return Validate(bytes, productCode, consents);
  }

  public static UiValidationResult Validate(byte[] bytes, string productCode = ProductCode, IReadOnlyList<string>? consents = null) =>
    UiDeclarationValidator.Validate(bytes, new UiValidationContext(productCode, Sha256(bytes), consents ?? Consents));

  /// <summary>Replaces exactly one occurrence of <paramref name="from"/> in the valid file.</summary>
  public static string Variant(string from, string to)
  {
    var index = ValidJson.IndexOf(from, StringComparison.Ordinal);
    if (index < 0 || ValidJson.IndexOf(from, index + from.Length, StringComparison.Ordinal) >= 0)
    {
      throw new InvalidOperationException($"The fixture text '{from}' must occur exactly once.");
    }

    return string.Concat(ValidJson.AsSpan(0, index), to, ValidJson.AsSpan(index + from.Length));
  }
}
