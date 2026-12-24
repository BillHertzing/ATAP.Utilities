# Release notes

## 0.1.7

- Same functions as 0.1.6, which stopped at the Development feed and was not released.
- Two test files now remove their fake `bws` command. It stayed behind in the release job,
  so the job could not read the ProGet key for the next feed.

## 0.1.6

- Always remove a `BWS_ACCESS_TOKEN` that the module set itself. `Get-SecretATAPBitwardenSecretsManager`,
  `New-SprintBitwardenSecrets` and `Remove-SprintBitwardenSecrets` now clear it with a
  .NET call, because `Remove-Item` obeys `-WhatIf` and left the token behind.
- The two sprint functions clear it in a `clean` block, so it is also removed after an
  error or when the caller stops the pipeline early.
- Require PowerShell 7.4 instead of 7.0.

## 0.1.5 — source candidate (unpublished)

- Approve the four AceCommander non-Production tier service accounts for the BWS
  ReadOnly token bootstrap (A5): `SvcAceCExperimental`, `SvcAceCDevelopment`,
  `SvcAceCIntegration` and `SvcAceCQA`. Each is fixed to project Ace, purpose ReadOnly
  and the AceCommander application token slot.
- Approve Production `SvcAceCommander` on the same terms (decision 5), so the
  AceCommander group is five accounts, all on project Ace. `SvcAceOutpost` stays
  separate on project AceOutpost, and no existing allowlist entry changed.
- Includes the unreleased 0.1.4 changes below.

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
