# Release notes

## 0.1.4 — source candidate (unpublished)

- Approve `SvcPkiPublisher` for the BWS ReadOnly token bootstrap (PKI L-3 d.1, V-8):
  project CI-Shared, purpose ReadOnly, legacy common-CI token slot (no application slot).
  No existing allowlist entry changed.
- Set the manifest `ModuleVersion` to 0.1.4 to match `version.json` (it said 0.1.0).
- Prepare fixed handled-error messages and sanitized error records for the BWS
  token reader and secret-read functions, limiting their own error and log payloads.
- Resolve token-reader paths per pipeline record so property-bound directory and
  purpose values are processed for each record.
- Source-only fake tests passed; internal PowerShell error history, real PSFramework
  sinks, package promotion, installation, and consumer behavior remain unverified.
- This version is an unreserved candidate. Post-commit NBGV resolution and feed
  collision checks have not been performed.

## 0.1.0

- Initial Secrets extraction from the BuildTooling compatibility parent.
