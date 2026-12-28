# ATAP.Utilities.BoltOnFoundation.UiDeclaration

The model of a BoltOn's `ui.json` and its strict validator. This is unit U1 of the BoltOn UI contract design
(Sprint 0017, `BoltOnUIDesign-20261202`).

## Who calls it

- The boltons-release pack (`Pack-BoltOn.ps1`), which fails the build on an invalid `ui.json`.
- The Installer, at admission, which refuses the release.
- AceOutpost Core, at BoltOn start, which refuses to start the BoltOn.

All three call the same method, so they cannot disagree. An invalid `ui.json` blocks the whole BoltOn (Bill, Q4).

This package is pure .NET. It reads no file, clock, setting or network. BoltOns do not reference it: they ship
`ui.json` as a payload file, which the manifest's optional `ui` reference points to (`path` `ui/ui.json`,
`sha256`, `uiSchemaVersion`).

## Use

```csharp
var context = new UiValidationContext(
  ExpectedProductCode: section.ProductCode,   // the manifest boltOn section
  ExpectedSha256: section.Ui.Sha256,          // the manifest ui.sha256
  DeclaredConsentIds: section.Consents.Select(c => c.ConsentId).ToList());
var result = UiDeclarationValidator.Validate(File.ReadAllBytes(uiJsonPath), context);
if (!result.IsValid)
{
  // result.Errors: check number (1-8), stable code, JSON pointer and plain-text message.
}
```

From PowerShell, load the assembly and call
`[ATAP.Utilities.BoltOnFoundation.UiDeclaration.UiDeclarationValidator]::Validate($bytes, $context)`.
The pack reads the supported set from `UiDeclarationValidator.SupportedUiSchemaVersions`. It keeps no copy of its own.

## The checks (design §8)

| Check | What fails it |
| --- | --- |
| 1 | The SHA-256 of the exact bytes differs from the manifest's. Nothing else is parsed. |
| 2 | The file is over 64 KiB, has a UTF-8 BOM, or is not strict JSON. Strict JSON means: no comments, no trailing commas, valid UTF-8, depth at most 16, and no duplicate member names. |
| 3 | `uiSchemaVersion` is not in the supported set (`{1}`), or the version 1 schema is broken: a wrong type, a missing or unknown member, a bad form, a length or count out of range, or a repeated id or name. |
| 4 | A binding does not resolve. This also covers: a control kind that does not fit its setting's type; a setting or action bound twice; a default outside the control's limits; or a confirm text key that is missing. |
| 5 | Any string contains `<`, `>`, a control character, `://` or invalid Unicode. |
| 6 | `productCode` differs from the manifest section's. |
| 7 | A writable setting lists an unknown level. The known levels are `Experimental`, `Development`, `Integration`, `QA` and `Production`. |
| 8 | A `requiresConsent` names a consent the manifest does not declare. |

`UiValidationError.Code` values are stable and never reused.

## Version 1 schema

- **Root.** Required: `uiSchemaVersion`, `productCode` and `screens` (1-8). Optional: `settings`, `statuses`,
  `actions` (each 0-64) and `texts` (0-64 keys).
- **Setting.** Required: `name`, `type` (`bool`, `string` or `integer`), `levels`, `surfaces` (`local` and/or
  `commander`) and `applies` (`live` or `restart`). Optional: `description`, `default` (of the setting's type) and
  `renamedFrom`.
- **Status.** Required: `name`. Optional: `description`.
- **Action.** Required: `name` and `surfaces`. Optional: `description`.
- **Screen.** Required: `id`, `title` and `sections` (1-16).
- **Section.** Required: `id`, `title` and `controls` (1-32).
- **Control.** Required: `id`, `kind`, `label` and `binding`. Optional: `help`. The other members depend on the kind:

  | Kind | Bound to | Required | Optional |
  | --- | --- | --- | --- |
  | `switch` | a `bool` setting | | `requiresConsent` |
  | `text` | a `string` setting | | `maxLength` (1-4096), `pattern`, `secret` (false only) |
  | `number` | an `integer` setting | `min`, `max` | `step` (at least 1) |
  | `status` | a status | | |
  | `action` | an action | | `requiresConsent`, `confirm {textKey}`, `enabledWhen {status, equals}` |

**Forms and limits:**
- Ids match `^[a-z][A-Za-z0-9]{0,47}$` and are unique within their parent.
- Setting, status and action names match `^[A-Za-z_][A-Za-z0-9_]{0,127}$` and are unique within their list, ignoring
  case.
- Labels and titles are at most 128 characters, help and descriptions at most 1024, and texts at most 4096.
- A `pattern` must match the **whole** value. It is compiled as `\A(?:pattern)\z` with `RegexOptions.NonBacktracking`,
  so backreferences, lookarounds and atomic groups are refused. Check 5 also refuses `<` and `>` in it, so named
  groups cannot be used.

## Version

New in 0.1.0 (patch-only 0.1.x).
