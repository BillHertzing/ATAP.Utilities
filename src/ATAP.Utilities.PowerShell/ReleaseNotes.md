# Release Notes for ATAP.Utilities.PowerShell

## [Unreleased]

## [0.2.27] — 2026-12-25

### Changed

- `-ApiCredits` accepts the tested Codex 0.180.0-alpha.5.1 program instead of 0.179.0.
- The launcher sets the first model in `allowedModels` as the model of an API-credit session. Codex's own
  default may not be allowed. `-m` still names another one. The gateway refuses every model that is not in
  the list, also one chosen later with `/model`.
- `-ApiCredits` also refuses the Codex options `--approvals-reviewer`, `--web-search`, `--service-tier` and
  `--cyber-access-program`, and turns off the feature switches that OpenAI sets remotely.
- `keyId` in the binding file may be null or missing. `keySha256` still decides which key is accepted.

### Fixed

- The request counts of an API-credit session are read after the gateway has closed, also when the session
  fails, so that a request that was still running is counted.

### Known limits

- Codex functions that choose another model themselves, such as memories, fail when that model is not
  allowed. Nothing is paid for them.

## [0.2.26] — 2026-12-25

### Added

- `Start-AceOutpostMeteredHarness -ApiCredits` pays for a Codex session with OpenAI API credits. Codex
  sends its model requests to a private gateway in the launcher's process, which adds the key; Codex
  never receives it. It is off until an administrator creates
  `C:\ProgramData\ATAP\AceOutpost\Public\CodexApiBinding.json` with the project, key and monthly limit:
  without that file it refuses before it reads a secret or starts a process. It also needs
  PowerShell 7.6, `-CredentialBridge`, an AceOutpost environment and the tested Codex 0.179.0 program.
  It never falls back to the subscription.
- `-CodexApiBindingPath` names another binding file. Only with `-ApiCredits`.
- The gateway refuses models, service tiers and paid tools that the binding file does not list. The
  result has a `CodexApi` property, and the error of a failed session carries the request counts.

### Changed

- `Start-AceOutpostMeteredHarness` sets `NODE_USE_ENV_PROXY=1` for Codex (Desktop, CLI and API-credit
  sessions), only in the started process. Codex Desktop opens its long-lived cloud connection from a
  Node.js process that otherwise goes around the proxy. Until AIProxy allows
  `codex-cloud-backend.chatgpt.com`, that connection is refused.

### Removed

- `Start-AceOutpostMeteredHarness -ProviderApiKeySecretName` and
  `Invoke-AceOutpostMeteredPrompt -AuthMode ApiKey` are refused. They put the OpenAI key in the
  environment of Codex, where the programs that Codex starts could read it.

### Known limits

- The gateway cannot enforce the monthly limit; the limit must also be set in the OpenAI console.
- A Codex version other than 0.179.0 is refused for `-ApiCredits`. Subscription sessions accept any.

## [0.2.11 to 0.2.25] — not recorded per version

### Changed

- `Resolve-AceOutpostInterceptionEnvironment` accepts a PEM trust bundle: the pinned self-signed
  root first, optionally followed by CA certificates issued under it (such as the interception CA).
  It rejects another self-signed certificate, a foreign or expired CA, a leaf, a repeated certificate
  and any non-certificate PEM block, and reports `IntermediateCertificateSha256` (0.2.21).
- `Start-AceOutpostMeteredHarness` now appends the lowercase short host name to the child's
  `NO_PROXY` entry by default, unless `-NoProxy` already lists it in any casing, so a child's
  intranet calls to this host do not go through the metered proxy. Use
  `-ExcludeCurrentHostFromNoProxy` to keep the entry exactly as `-NoProxy` supplies it.
- `Invoke-AceOutpostMeteredPrompt` forwards `-ExcludeCurrentHostFromNoProxy` when it is set.
- `Set-AceOutpostProxyEnvironment` applies the same default when enabling and accepts the same
  switch. A `User` or `Machine` scope enable now persists the host name in `NO_PROXY`.

### Known limits

- Chromium traffic on the `-ChromiumProxyBridge` path follows its own proxy switches, not
  `NO_PROXY`, so calls to this host from that traffic still use the proxy.
- A packaged app started through `-PackagedAppUserModelId` without
  `-PackagedAppBootstrapExecutablePath`, such as metered Claude Desktop, receives no environment
  block from the harness, so this `NO_PROXY` entry does not reach it or its children.
- Only the short host name is added, so a call to a fully qualified name still uses the proxy.

## [0.2.10] — 2026-09-13

### Fixed

- Preserve TCP half-close semantics in the process-private Chromium proxy bridge so
  completion of the desktop client's request direction does not cancel a still-active
  streamed response from AceOutpost.
- Compile the bridge source under a test-only type name in focused Pester coverage, so a
  profile-preloaded installed module cannot cause source tests to exercise stale deployed
  bridge code.

## [0.2.9] — 2026-09-13

### Fixed

- Replace Chromium's SPKI certificate-error switch, which Claude Desktop rejects
  as a debugging or network override, with an exact CurrentUser trusted-root
  preflight.
- Require the PEM to be a currently valid self-signed CA and match both the
  thumbprint and full-certificate SHA-256 digest in `Cert:\CurrentUser\Root`.

## [0.2.8] — 2026-09-13

### Fixed

- Supply Chromium with the interception root's computed SHA-256 SPKI fingerprint
  so packaged desktop clients can validate AceOutpost-intercepted TLS without a
  machine-wide root installation or a blanket certificate-error bypass.
- Reject caller-owned certificate-error switches alongside caller-owned proxy
  switches; a missing, malformed, or non-RSA interception root fails closed.

## [0.2.7] — 2026-09-13

### Added

- Add an opt-in, process-private Chromium proxy bridge for packaged Claude and
  Codex desktop applications that do not honor `HTTP_PROXY` or `HTTPS_PROXY`.
- Supply a credential-free loopback `--proxy-server`, disable QUIC, and keep the
  bridge alive for exactly the launched desktop process lifetime.

### Security

- Accept bridge clients only when Windows reports their owning PID as the
  launched desktop process or one of its descendants.
- Inject `Proxy-Authorization` only on the bridge's private upstream connection
  to AceOutpost; reject caller-owned proxy switches and incoming authorization
  headers, and fail closed if PID binding cannot be established.

## [0.2.6] — 2026-09-12

### Added

- Set `CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC=1` only in Claude Code child
  processes started by `Start-AceOutpostMeteredHarness`. This suppresses the
  documented updater, telemetry, feedback, and error-reporting traffic while
  leaving the essential startup probe available to the listener's separately
  constrained route.

### Security

- Keep the new variable process-local to the launched child; no User-, Machine-,
  or parent-process environment is modified.

## [0.1.26] — 2026-07-31

### Fixed

- Fall back to the verified .NET Windows special-folder directory when both
  process aliases are absent and Machine-scope `%SystemRoot%` expansion cannot
  resolve `windir`.
- Preserve the bounded Process-alias, Machine-alias, then special-folder lookup
  order and restore the exact prior Process values after registration.

## [0.1.25] — 2026-07-31

### Fixed

- Temporarily normalize missing local-process `windir` and `SystemRoot` from
  Machine scope while `Register-PSSessionConfiguration` runs, then restore the
  exact prior process values in `finally`.
- Fail closed when neither scope provides the required Windows roots. Remote
  registration remains unchanged and the function never enables remoting.

## [0.1.24] — 2026-07-31

### Fixed

- Package the source-owned `Profiles/` directory with the module so an
  AllUsers installation contains `Profiles/WithProfiles.pssc` and
  `Register-ProfiledRemotingEndpoint` can resolve its default session
  configuration from the installed module.

## [0.1.18] — 2026-07-09

### Fixed

- **SC-0252 — `Get-HostSettings` never probed the current sprint's ATAP.IAC worktree.** The candidate
  chain hard-coded `ATAP.IAC-wt-9-Sprint-0007-work-items` as its only sprint-shaped path. That
  worktree was deleted at the end of Sprint 0007, so resolution silently fell through to the
  **stable** ATAP.IAC checkout, and any `HostSettings` edit made in a sprint worktree — which is
  where the repository's boundary rule says sprint work belongs — had **no runtime effect** for four
  sprints. Six BuildMaster module→application mappings added during Sprint 0012 were inert as a
  result; the effective map showed 5 entries where the reviewed fragment declared 10.

  The sprint worktree is now **discovered by pattern**, never named. Candidate ordering moved to a
  new private helper, `Get-IACHostSettingsCandidatePath`, so it can be tested without a real ATAP.IAC
  checkout:

  1. an explicit `-IACBasePath`;
  2. `$env:ATAP_IAC_BASE_PATH` (process, then user scope) — an operator naming a path outranks
     anything discovered, so this moved **ahead** of auto-discovery;
  3. the newest ATAP.IAC sprint worktree under each search root;
  4. the stable `ATAP.IAC` checkout under each search root;
  5. the `Resources` copy inside the installed module.

  Sprint worktrees rank by sprint number then worktree number, both compared as **integers**. A
  lexical sort puts `wt-9-Sprint-0007` above `wt-15-Sprint-0012`, which would have reproduced the
  original bug from the other direction. There is a test for exactly that.

### Added

- `private/Get-IACHostSettingsCandidatePath.ps1` (not exported).
- `tests/Unit/Get-IACHostSettingsCandidatePath.Tests.ps1` — 16 tests covering the **default**
  candidate chain. The old suite passed `-IACBasePath` explicitly in all four of its tests, so the
  only code path that runs in production was untested. That is why SC-0252 survived four sprints.
  Two of the new tests are source guards: `Get-HostSettings` must contain no hard-coded sprint
  worktree literal, and must delegate to the discovery helper.

### Notes

- `Update-BuildMasterApplicationMap`'s `$requiredMappings` list is retained as a **backstop** for a
  lagging HostSettings fragment, and is now documented as such. It is not the source of truth: a
  module missing from the effective map should be fixed in the ATAP.IAC fragment, not added here.
  Before this fix it was the *only* thing keeping core module routing alive.

## [0.1.2] — 2026-06-02

### Fixed

- **Manifest alias exports**: Corrected `AliasesToExport` in the module manifest to include only function-level aliases:
  - `Get-PVal` → alias for `Get-ParameterValueFromNeoConfigurationRoot`
  - `Resolve-PVal` → alias for `Resolve-ParameterValueToList`
  - Removed 9 stale parameter-level alias entries (`OutDir`, `ITypes`, `InObj`, etc.) that were incorrectly exported
  
- **BuildManifest task**: Updated `module.build.ps1` `BuildManifest` task to correctly identify function-level aliases using PowerShell AST:
  - Scans for `Set-Alias`/`New-Alias` CommandAst call-sites
  - Scans for `[Alias()]` attributes on function declarations (ParamBlockAst parent)
  - Excludes parameter-level `[Alias()]` attributes (ParameterAst parent) via structural filtering
  - Deduplicates and passes alias list to `Build-PSModuleManifest` for accurate population of `AliasesToExport`

- **PSScriptAnalyzer suppressions**: Added `[Diagnostics.CodeAnalysis.SuppressMessageAttribute]` for `PSAvoidUsingConvertToSecureStringWithPlainText` in:
  - `Invoke-ProvisionInedoServiceAccounts.ps1` — passwords read interactively from clipboard (ephemeral plaintext)
  - `Invoke-SetInedoServiceLogonAccounts.ps1` — passwords read interactively from clipboard (ephemeral plaintext)

### Known Issues

- **Pre-release warnings**: 41 pre-existing PSScriptAnalyzer warnings remain (ShouldProcess false positives in profiles, Invoke-Expression usage). These are deferred to a future cleanup task and do not block Production tier releases.

### Build / Distribution

- **Stable feed**: Published to `powershellget-stable` feed for general production use
- **Dependencies**: No new dependencies
- **Minimum PowerShell**: 5.1 (Desktop) and 7.x (Core)

---

## [0.1.1] — Earlier

Historical release — see git history for prior changes.
