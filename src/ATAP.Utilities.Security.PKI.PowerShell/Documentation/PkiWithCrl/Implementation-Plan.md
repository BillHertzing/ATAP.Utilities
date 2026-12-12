# ATAP PKI with revocation: implementation plan

Companion to `PKI-Design.md` (same folder). Sprint 0017, UTAT022, 2026-11-29. Status: **plan
only.** Nothing here is authorized. Each task marked **HITL** needs Bill's explicit approval at
the time it runs, and a previous approval does not carry over.

## 1. How to use this plan

- Each task is sized for one chat: one module function plus its tests, one document, or one
  live step.
- Every task names its writable scope, its prerequisite tasks and its acceptance criterion.
- Working files and evidence go under
  `D:\ATAPArtifacts\AgentWork\Sprint00NN\<host>\<Task>\` (or `C:\ATAPArtifacts\...` on UTAT01),
  never under Dropbox. Evidence holds metadata only: thumbprints, SHA-256, subjects, dates,
  pass/fail. Never keys, passphrases or PFX bytes.
- Builds run in the sprint worktree, never in clones.
- Versions are 0.1.x with patch-only bumps. Every PowerShell module bump updates `version.json`
  and the `.psd1` `ModuleVersion` together.
- PowerShell 7 with normal profiles, and `-ConfigurationName 'ATAP.PS7.Profiled'` for remoting.
- Pester runs as `pwsh -NonInteractive -File` with Pester 6.2.0.

Task ID prefixes:

| Prefix | Meaning |
| --- | --- |
| A | decisions |
| B | code (no live effect) |
| T | tests (no live effect: disposable CAs in temp folders) |
| L | live PKI setup (HITL) |
| P | pin changes (code) |
| R | re-sign and release |
| M | TLS migration and retirement |
| DOC | documents |
| V | version bump and promotion |

## 2. Phase A: decisions (Bill)

| ID | Task | Acceptance |
| --- | --- | --- |
Decided by Bill on 2026-11-29 (relayed by the coordinator): D-2, D-4, D-8, D-10, D-11 and D-16.
Still open: D-1 (cadence), D-5, D-6, D-7, D-9, D-12 (custody and backup), D-13, D-14, D-15.
**Before any implementation task starts, the implementing chat asks Bill to confirm.** That
applies to all of Phase B and beyond, and especially to every HITL task.

| ID | Task | Acceptance |
| --- | --- | --- |
| A-1 | Bill decides the open items in `PKI-Design.md` §14 | Decisions recorded in `_Planning\InformationForTheFuture\PlanPKITwoTierMigration.md` §3 (task DOC-1) |
| A-2 | **Done 2026-11-29:** Bill authorized the override of "No new code-signing certificate" for all three organizations ("Foundation, consulting, and Hertz can all create new code signing certificates"). The implementing chat confirms with Bill before S-1 | Override quoted in the sprint board task and in Certificate-Issuance-Plan §1 (DOC-2) |
| A-3 | Bill approves the SecretNames and projects in Design §15. D-16 is decided: `SvcInfraShared` gets read on `PKI-Issuing`. Bill creates the secrets and the project grant himself | List confirmed; agents only reference names |

## 3. Phase B: code (ordinary sprint work, no live effects)

Order matters where a prerequisite is listed. B-1 to B-3 can run in parallel.

| ID | Task | Writable scope | Prereq | Acceptance |
| --- | --- | --- | --- | --- |
| B-1 | ConfigRootKeys: add the `Pki*ConfigRootKey` names from Design §7 | `src\ATAP.Utilities.ConfigRootKeys.Powershell\` | A-1 | Keys present; unit test lists them; patch bump (V-1) |
| B-2 | ATAP.IAC fragment `HostSettings.IAC.Fragment.Pki.ps1` (`Set-PkiHostSettings`), wired into `HostSettings.IAC.Fragment.Hosts.ps1` with the missing-key deferral used for SystemParityMonitor | ATAP.IAC `Windows\HostSettings.IAC.Fragments\` and tests | B-1 | Pester: utat022 and utat01 settings render; deferral works with an older ConfigRootKeys |
| B-3 | ATAP.IAC hosts-file alias: `Set-PkiCrlAliasHostsEntry` (idempotent; only the marked `atap-pki` line; `-WhatIf`) | ATAP.IAC `Windows\...` new function and tests | B-2 | Pester against a temp hosts file: add, change, no-op, refuses to touch unmarked lines |
| B-4 | `PkiCaTemplate.cnf` (Design §5 profiles, `crl_ext`, tokens), `Get-PkiDistributionUrl`, `New-PkiCaConfiguration` | PKI module `CertificateRequestConfigurations\`, `public\` | A-1 | T-1, T-2 pass |
| B-5 | `New-CACertificate -ExtensionProfile`; new `New-PkiIssuingCARequest` and `New-PkiSubordinateCACertificate` | PKI module | B-4 | T-3 passes; existing tests unchanged |
| B-6 | `New-SignedCertificate`: `ClientAuthentication` and `EmailProtection` profiles, ServerAuthentication cap 730 (per D-10), `newcerts` retained | PKI module | B-4 | T-4 passes |
| B-7 | `Revoke-PkiCertificate` (certificate or confirmed thumbprint, reason, `-CompromiseTime`, `-Publish`, `-FlushHost`) | PKI module | B-5 | T-5 passes; refuses a bare serial without confirmation |
| B-7a | `Clear-PkiCrlCache`, from the proposed `Clear-PkiCrlCache.ps1` in the design folder: review, then add tests | PKI module | B-1 | T-17 passes; `-WhatIf` deletes nothing |
| B-8 | `New-PkiCertificateRevocationList`, `Test-PkiCertificateRevocationList` | PKI module | B-7 | T-6 passes |
| B-9 | `Publish-PkiCertificateRevocationList` (local or PS7 remoting, hash check, Dropbox mirror, `-ForwardFrom` mode that verifies a CRL's signature against a pinned CA before forwarding) | PKI module | B-8 | T-7 passes (local; remoting mocked); forwarding refuses a CRL signed by another key |
| B-10 | `Start-PkiCrlServer`, `Register-PkiCrlServer`, `Unregister-PkiCrlServer` | PKI module | B-4 | T-8 passes; the register function supports `-WhatIf` and shows the task, URL ACL and firewall rule it would create |
| B-11 | `Register-PkiCrlPublisher` (cadence A or B from `PkiCrlCadence`; forward-only mode on AceOutpost hosts), `Get-PkiCrlHealth` (distinct signals, event source `ATAP.PKI`, interception thresholds), `Register-PkiCrlHealthTask` | PKI module | B-8, B-9 | T-9 passes: each failure mode produces its own signal; cadence B signs only when due |
| B-12 | `Install-PkiTrustCertificate -CertificateRole IntermediateCA`; new `Uninstall-PkiTrustCertificate` (thumbprint **and** SHA-256) | PKI module | none | T-10 passes (store calls mocked; one opt-in test uses `CurrentUser\CA` in a throwaway profile) |
| B-13 | `New-PkiWindowsCodeSigningCertificate`: parameterized CA paths, issuing-CA passphrase SecretName, `-Stage Request/Sign/Accept`, default 730 days | PKI module | B-6 | Pester with `certreq` and OpenSSL mocked at the seams; signing stage tested against a disposable CA |
| B-14 | `New-PkiCertificatePfx` includes the issuing-CA certificate in the chain | PKI module | B-6 | Pester: the PFX has leaf + issuing CA, no root |
| B-15 | (Only if ECC TLS leaves are chosen) `Grant-PkiPrivateKeyReadAccess` ECC support | PKI module | A-1 | Pester |
| B-16 | AIProxy: make sure the interception chain is presented (T-11); the binding accepts a subordinate interception CA. Leave the `1E9AB611` values in `BindingFixture.cs` (labelled 0.1.3 test data) | `src\ATAP.Utilities.BoltOns.AIProxy\`, its unit tests | T-11 | xUnit passes; no `1E9AB611` in product source |
| B-16a | AIProxy CRL (D-8): binding fields `CrlDistributionUrl` and `AuthorityInformationAccessUrl`; `AiProxyLeafCertificateIssuer` adds CDP and AIA; new `AiProxyCrlSigner` (`CertificateRevocationListBuilder`, persisted CRL number, `RevokedLeafSerials.json`, at start, daily and on change) writing to `crl-outbox` | `src\ATAP.Utilities.BoltOns.AIProxy\`, its unit tests | B-16 | T-20 passes |
| B-17 | Harness trust, per the D-6 option Bill picks: for A, B1 or C, `Resolve-AceOutpostInterceptionEnvironment` / `Set-AceOutpostProxyEnvironment` build the PEM bundle with Foundation Root R2 (plus the interception CA if T-11 needs it), and IAC `Install-AceOutpostInterceptionRootTrust` installs the interception CA in CA. For B2 they build per-client process bundles with the separate interception root and install nothing machine-wide | `ATAP.Utilities.PowerShell`, ATAP.IAC `Windows\AceOutpostMeteredHarness\` | B-16, T-18 | Pester; the uninstall still removes only owned entries (thumbprint + SHA-256) |
| B-18 | Umbrella `ATAP.Utilities.Security.Powershell`: RequiredModules PKI 0.1.6, declare the new exports, update the contract test | umbrella module | B-4 to B-14 | Umbrella contract test passes |
| B-19 | Ace Installer tests only: fixtures for a CDP-bearing two-tier Foundation-style chain (T-12, T-13, T-15, T-16) | `Ace\AceOutpost.Installer` tests | T-12 | Tests pass with **no** production code change; if T-13 fails, open a separate reviewed Ace task for `DisableCertificateDownloads` |

## 4. Phase T: tests

Every test builds a **disposable** CA tree in the test's own temp folder (under `ARTIFACTS_PATH`).
No test may touch a live CA, database, `crlnumber`, store or service (Plan Phase 3 rule
**[V]**). Live proofs are separate L tasks.

| ID | Test | What it proves | Task |
| --- | --- | --- | --- |
| T-1 | Rendered `ca.cnf` per CA: CDP and AIA equal `Get-PkiDistributionUrl` byte for byte | No URL drift between issuance and serving (Plan Phase 4 warning **[V]**) | B-4 |
| T-2 | **CDP injection**: a CSR that requests its own `crlDistributionPoints` is issued with the **CA's** CDP | `copy_extensions = copy` cannot be abused (Plan Phase 2 **[V]**) | B-4 |
| T-3 | Three-tier build: root (`v3_root`, pathlen 1) → issuing CA (pathlen 0, EKU) → leaf validates with `openssl verify -crl_check_all` and with .NET `X509Chain` (`CustomRootTrust`); an issuing CA cannot sign a CA (pathlen 0 enforced) | Hierarchy and constraints | B-5 |
| T-4 | Each leaf profile (server, client, code signing, data encryption, e-mail): the EKU, KU, CDP and AIA are exactly as in Design §5; server leaf at 730 days | Profiles | B-6 |
| T-5 | Revoke a leaf: `index.txt` shows `R` with the reason; a bare serial is refused without confirmation; `-CompromiseTime` sets the invalidity date | Revocation | B-7 |
| T-6 | **CRL generation and parsing**: CRL v2, issuer, AKI (`crl_ext`), number increments, nextUpdate = `-crldays`, signature verifies with the CA cert; `Test-PkiCertificateRevocationList` rejects a CRL signed by the wrong CA, an expired one and a non-incrementing number | CRL correctness | B-8 |
| T-7 | Publish: hash verified after copy; a corrupted copy is detected and reported; the Dropbox mirror path is written | Publication | B-9 |
| T-8 | **CRL served by the endpoint**: start `Start-PkiCrlServer` on a random free port in 50020–50099 against a temp publication folder; GET each `.crl` and `.crt` returns the exact bytes and content types; HEAD works; POST gives 405; `../`, unknown org and unknown extension give 404; a file replaced on disk is served without restart | Server behaviour | B-10 |
| T-9 | Health: simulate (a) regeneration failure, (b) publish failure, (c) HTTP fetch failure, (d) warning threshold, (e) critical threshold; each produces its own event ID and message | Plan Phase 9 acceptance **[V]** | B-11 |
| T-10 | Trust install and uninstall: IntermediateCA lands in `CA`; re-run is a no-op; uninstall refuses a SHA-256 mismatch | Idempotence and exactness | B-12 |
| T-11 | **AIProxy chain**: a test interception CA, subordinate to a disposable root, mints a leaf through `AiProxyLeafCertificateIssuer`; a TLS client trusting only the disposable root validates the handshake (records whether the server sent the intermediate) | Subordinate interception CA works | B-16 |
| T-12 | **Code-signing sign and verify with revocation online**: in a Windows test (opt-in, needs an elevated throwaway session), sign a test PE with a disposable leaf whose CDP points at T-8's server; confirm the PKCS#7 embeds the issuing CA; verify with `X509Chain` exactly as `VerifyChain` does (Online, ExcludeRoot, CustomRootTrust, timestamp time) and with `WinVerifyTrust` (`WTD_REVOKE_WHOLECHAIN`) | Installer path works end to end | B-19 |
| T-13 | `DisableCertificateDownloads = true` still fetches CRLs over HTTP (watch the T-8 server log for the GET) | Design §11 assumption | B-19 |
| T-14 | **Unknown-status behaviour**, the T-12 setup with the server stopped and the URL cache flushed: the Installer-style check returns `RevocationStatusUnknown` / `OfflineRevocation` and refuses; also record the results of `Get-AuthenticodeSignature`, `signtool verify /pa`, PowerShell `AllSigned` module import and .NET `HttpClient` default | Fills the [A] rows of Design §6.5 | B-19 |
| T-15 | **Revoked-certificate refusal**: revoke the T-12 leaf, publish, flush the cache; the Installer-style check fails with `Revoked`; WinVerifyTrust fails. Variant: `keyCompromise` dated before the timestamp is refused; `superseded` dated after the timestamp is recorded as observed | Revocation enforced | B-19 |
| T-16 | **Server certificate HTTPS chain validation**: a Kestrel or `HttpListener` HTTPS test endpoint with a disposable two-tier server leaf; `Invoke-WebRequest` and `HttpClient` (with `CheckCertificateRevocationList = true`) validate the chain, the SAN and the CRL; with the leaf revoked, the revocation-checking client refuses | TLS chain | B-19 |
| T-17 | **Revocation latency and cache flush** (opt-in, Windows, disposable CA, T-8 server): fetch a CRL, revoke, publish; show the cached CRL is still used (not revoked) until flushed; run `Clear-PkiCrlCache` locally; show the next check sees `Revoked`. Repeat with a long-running process (a PowerShell runspace kept open) to confirm whether `ChainCacheResyncFiletime` alone resyncs it | Design §6.4 latency table; flush script | B-7a |
| T-18 | **Process-scoped trust per AI client** (opt-in, on a test host): a disposable interception chain whose root is **not** in any machine store; launch each client (Claude Code, Codex CLI, Claude Desktop, Codex Desktop) with its process-scoped bundle variable through a test proxy; record which validate | D-6 option B2 feasibility | B-17 |
| T-19 | **Excluded name constraints**: a disposable interception CA with `excludedSubtrees` (DNS `utat022`, `.lan`; IP `192.168.0.0/16`, `127.0.0.0/8`); leaves for `api.example.com` validate; leaves for `utat022` and `192.168.1.22` are refused by .NET `X509Chain`, Windows `WinVerifyTrust`/schannel and Node | D-6 option C | B-16 |
| T-20 | **Interception CRL**: `AiProxyCrlSigner` signs with a test RSA CA key in a test store; OpenSSL and .NET parse it; AKI, number increment and nextUpdate are right; a serial in `RevokedLeafSerials.json` appears; `Publish-PkiCertificateRevocationList -ForwardFrom` accepts it and refuses a CRL signed by another key; a minted leaf carries the binding's CDP and AIA | D-8 | B-16a |

## 5. Phase L: live PKI setup (HITL, in this order)

| ID | Task | Host | Prereq | Acceptance |
| --- | --- | --- | --- | --- |
| L-1 | **HITL.** Back up both existing CA trees per runbook §2.3 and verify the restore | UTAT022 | none | Backup hashes recorded; the restore rehearsal passes |
| L-2 | Install the module release from V-2 to the consuming scope on UTAT022 and UTAT01; check in a fresh shell | both | V-2 | `Get-Module -ListAvailable` shows the version; `Get-Command` finds the new functions |
| L-3 | **HITL.** Runbook: `L-3-Runbook.md`. (a) Bill creates the Bitwarden secrets: **done 2026-11-30**, all ten resolve and the `.A` copies equal the old secrets **[V: `Evidence\L-3-Preflight-*.txt`]**. (b) Bill grants the existing machine account `SvcInfraShared` read on the project that holds the three `PKI.IssuingCA.Passphrase.*.A` secrets; no unattended machine account may read the root secrets. (c) Create the local accounts `SvcPkiCrlServer` and `SvcPkiPublisher` with `New-LocalServiceAccount -GrantSeBatchLogonRight`, password from `<Account>.utat022`: **done 2026-11-30** **[V: `Evidence\L-3\L-3c-*.txt`]**. (d) Provision a ReadOnly DPAPI token file holding an `SvcInfraShared` access token for `SvcPkiPublisher` (design §6.3, NewComputerSetup §9.4). **Blocked:** the bootstrap allowlist accepts only SvcBuildMaster, SvcProGet, SvcSQLServer and SvcAceOutpost, so `SvcPkiPublisher` needs a BuildTooling.Secrets change and release first; the account also needs a document-encryption certificate. (e) Validate as `SvcPkiPublisher`: an issuing secret resolves and a root secret does not. (c) is needed before L-8; (b), (d) and (e) before L-11 | UTAT022 | A-3 | Accounts exist with batch logon; token file verified; names only in evidence |
| L-4 | **HITL.** On the issuing host, create the issuing-CA keys and CSRs (3); on UTAT022, create the interception-CA CSR with `certreq -new` (non-exportable RSA-3072); create the **two device issuing CA CSRs** (D-17, D-18: `Device Issuing CA Production` and `Device Issuing CA NonProduction`) the same way, on the AceCommander host in `LocalMachine\My` **[A: the AceCommander accounts per tier are confirmed at this step]** | UTAT022 | L-2, L-3 | CSRs exist; key files encrypted; `secrets\` empty |
| L-5 | **HITL, root ceremony** (Design §9): create 3 root keys and certificates; sign the 3 issuing CAs, the interception CA and the 2 device issuing CAs (planned under Foundation Root R2; **as built under Consulting Root R2**, see PKI-Design §14 D-17 note; `-CaProfile DeviceIssuingCA`, 2 years, D-17 to D-19); create the 3 empty root CRLs; back up per the custody option Bill picks (Design §8.1: drive A, drive B offsite, wrapped Bitwarden attachment, paper escrow) | UTAT022, offline | L-4, D-12 decided | Subjects, pathlen, EKU and validity as in Design §3–§5 (`openssl x509 -text` captured as evidence); key ciphertext never on a Dropbox path; each backup copy hash-verified |
| L-5a | **HITL.** First restore rehearsal from each backup copy (Design §8.1) | isolated machine | L-5 | Each copy decrypts and signs a throwaway CSR; working copy destroyed |
| L-6 | Install the interception CA certificate with `certreq -accept`; set key read for `SvcAceOutpost`. Install the 2 device issuing CA certificates the same way; set key read for the Production and the non-Production AceCommander accounts respectively. As built: the Consulting device CAs `F9732FF9…` (Read: `SvcAceCommander`) and `646E587E…` (Read: group `AceCommanderNonProductionDeviceCA`); the Foundation device CAs were not installed | UTAT022 | L-5 | Non-exportable; ACL as today for `A4313383` |
| L-6a | **HITL.** Interception CRL path: AIProxy 0.1.5 on its non-Production tier signs the first interception CRL; `CrlPublisher` (forward-only on UTAT022) publishes it | UTAT022 | L-8, R-3 | `http://atap-pki/pki/foundation/interception-r2-utat022.crl` fetches from UTAT01 and verifies against the interception CA |
| L-7 | **HITL.** Generate the first issuing CRLs (empty) with `New-PkiCertificateRevocationList` | UTAT022 | L-5 | T-6-style checks pass on the real CRLs |
| L-8 | **HITL.** CRL server on the delivery host: `Register-PkiCrlServer`; place the root and issuing CRLs and certificates in the publication folder; reboot test | UTAT022 | L-7, B-2 | After a reboot, with no one logged on, `GET http://localhost/pki/...` returns every file |
| L-9 | **HITL.** Alias on UTAT022 and UTAT01 (`Set-PkiCrlAliasHostsEntry`); check UTAT01's WinHTTP proxy bypass | both | L-8, B-3 | From UTAT01: `certutil -URL` / `Invoke-WebRequest http://atap-pki/pki/foundation/root-r2.crl` succeeds, and OpenSSL parses the CRL (Plan Phase 4 acceptance **[V]**) |
| L-10 | **HITL.** Trust distribution: roots → `Root`, issuing, interception and device issuing CAs → `CA` (device CAs only on hosts that run ingest; ingest pins its device CA). UTAT022 first, then UTAT01, then other hosts that consume these services | all | L-9 | Re-run is a no-op; both hosts validate a test leaf (L-12); no old entry removed yet |
| L-11 | **HITL.** `Register-PkiCrlPublisher` on the issuing host; daily `Get-PkiCrlHealth` on UTAT01 | UTAT022, UTAT01 | L-10 | The first scheduled run publishes; health is green on both hosts |
| L-12 | **HITL. End-to-end revocation proof** (Plan Phase 10 and §5 Definition of Done **[V]**): issue a test server leaf and a test code-signing leaf from the Foundation issuing CA; validate on both hosts; revoke both; publish; flush the URL cache; confirm refusal on **both** hosts; remove the test leaves | both | L-11 | Revoked leaf refused by real chain validation on UTAT022 and UTAT01; evidence recorded |

## 6. Phase S and P: new signers and pins

| ID | Task | Prereq | Acceptance |
| --- | --- | --- | --- |
| S-1 | **HITL, needs A-2.** New UTAT022 Foundation code-signing leaf: `New-PkiWindowsCodeSigningCertificate -Stage Request` on UTAT022, `-Stage Sign` on the issuing host, `-Stage Accept`; TrustedPublisher on UTAT022 and UTAT01 | L-12, B-13 | Leaf has a CDP and AIA; `Get-AuthenticodeSignature` on a scratch file is `Valid` on both hosts; a T-12-style online check passes on both hosts |
| S-2 | **HITL, needs A-2.** New UTAT01 release-signer leaf (Request and Accept on UTAT01, Sign on UTAT022) | S-1 | As S-1, run from UTAT01 |
| S-3 | **HITL.** BuildMaster variable `CodeSigningCertificateThumbprint` per host (NewComputerSetup §9.7.1 procedure) | S-1, S-2 | A signed probe validates on both hosts |
| S-4 | **HITL, D-11 decided.** New Consulting code-signing leaf from Consulting Issuing R2-1, replacing `6CE7DF50` in its rollback-signer role, on the host Bill names (UTAT022 today) | L-12, B-13 | As S-1; Installer rollback-signer lists updated in P-2 |
| S-5 | **HITL, D-11 decided.** HHERTZ code-signing leaf(s) from HHERTZ Issuing R1-1 on the household hosts Bill names; TrustedPublisher only on hosts that run HHERTZ-signed code | L-12, B-13 | As S-1 on each named host |
| P-1 | Pins, ATAP.Utilities: `CSharpPackageAuthenticodeSigning.ps1` (root and signer), `ApplicationReleaseAuthenticodeSigning.ps1`, `Start-DatabaseMaintenanceWindow.ps1`, `Invoke-CoordManualPackageBootstrap.ps1`, `Install-ATAPCoordResidentLauncher.ps1`, and their tests (`CSharpPackageAuthenticodeSigning.Tests.ps1`, `ApplicationReleaseAuthenticodeSigning.Tests.ps1`, `MaintenanceWindow.Launcher.Tests.ps1`, `CoordCustodyHandoff.PackageOnly.Tests.ps1`, `CoordCustodyHandoff.Policy.Tests.ps1`, `CoordPackageUpgrade.EndToEnd.Tests.ps1`, `PackageAdmissionPlan.Tests.ps1`, `PackageAttestation.Tests.ps1`, `New-PackageAttestation.Tests.ps1`, `Install-ATAPCoordResidentLauncher.Tests.ps1`). The old signer stays admitted alongside until M-8 | S-1, S-2 | All tests pass; patch bumps of each owning module (V-4) |
| P-2 | Pins, Ace: `Stage-SignBoltOn.ps1` (root, signer), `Install-AceOutpostRelease.ps1`, `New-AceOutpostReleaseBundle.ps1`, `Install-AceCommanderRelease.ps1`, `Prepare-AceCommanderRuleKindForegroundStage.ps1`, and their tests | S-1, S-2 | Tests pass; the new signers are admitted; each release is still bound to one signer |
| P-3 | Pins, ATAP.IAC: both inventory yml files (new thumbprints, `issuing_ca` block), `PKITlsInfrastructure.Tests.ps1`; new `PKI-TLS-HHERTZ.example.yml` | S-1, L-5 | IAC tests pass |

## 7. Phase R: re-sign and release

All pushes go hop by hop through the feed tiers, and each release takes the next unused patch.

| ID | Task | Prereq | Acceptance |
| --- | --- | --- | --- |
| R-1 | BoltOns: re-sign each admitted BoltOn with the new signer (patch bump each) | P-2, S-3 | Each `boltOns[].manifestSha256` recorded; the BoltOn verifies online on both hosts |
| R-2 | Core (AceOutpost): re-sign and build the next patch after 0.1.27; new admission with the new `publisher.certificateSha256` and `rootCertificateSha256` (Foundation Root R2) | R-1 | **Installer dry run passes on UTAT022 with online revocation, with or without Bill's exception** |
| R-3 | AIProxy BoltOn 0.1.5: re-signed; binding to the new interception CA with its CDP and AIA URLs; CRL signer included (switch held until M-6) | R-1, B-16, B-16a | Readiness test passes; binding parses; T-20 passes in the build |
| R-4 | Installer dry run on UTAT01 (the cross-host proof) | R-2 | Passes from UTAT01, CRLs fetched over the alias |

## 8. Phase M: TLS migration and retirement

| ID | Task | Prereq | Acceptance |
| --- | --- | --- | --- |
| M-1 | **HITL.** ProGet and BuildMaster TLS leaves on UTAT022 from the Foundation issuing CA (730 days, every SAN clients use: `utat022`, `utat022-wired` if wanted (NewComputerSetup SC-0541 note **[V]**), FQDNs). Stage alongside the old leaf; validate **from UTAT01**; then rebind | L-12 | `https://utat022:50000` and `:50017` present a two-tier chain with a resolvable CDP, validated from UTAT01 without skip flags (Plan Phase 8 **[V]**) |
| M-2 | **HITL.** The same on UTAT01, validated from UTAT022 | M-1 | Same, in reverse |
| M-3 | **HITL.** Consulting host-identity leaves (utat01, utat022) from the Consulting issuing CA, if still used | L-12 | Bindings unchanged or moved per inventory |
| M-4 | **HITL.** AceOutpost endpoint leaves (5 tiers) from the Consulting issuing CA; follow Certificate-Issuance-Plan §7 flow A with `New-SignedCertificate` against the issuing CA | L-12 | `Test-AceOutpostEndpointCerts` passes per tier |
| M-5 | **HITL.** HHERTZ: first household leaves, if any are wanted now (D-13) | L-12 | Per device |
| M-6 | **HITL.** Interception switch: AceOutpost Production binding → Interception CA R2-UTAT022; harness PEM bundles regenerated | R-3, B-17, L-6a | Metered harness traffic works for Claude Code, Claude Desktop and Codex; `A4313383` no longer used; the interception CRL is served and health is green |
| M-7 | Soak: one full release cycle with the new chain, and the health checks green on every host | M-1 to M-6 | No revocation-related failures logged |
| M-8 | **HITL.** Retire signers: remove `3B5E16C0`, `D4C19B22`, `124C6C35`, `0F23A5F4`, `6CE7DF50` from `TrustedPublisher` (and the old leaves from `My`) on every host; remove the old signers from the pin lists (P-1, P-2 follow-up commits) | M-7 | Thumbprint **and** SHA-256 exact; signed modules still load (all re-signed) |
| M-9a | Ace: remove the narrow Installer exception for the old Foundation root (Bill's 2026-11-29 option 2, implemented by staged-import). Ships as the next Installer/Core patch | R-1 to R-3 promoted to Production; no admission in force pins the `14BF4006` root; no rollback target is an old-chain release; M-7 passed | Tests: an old-chain (CDP-less) release now fails with `RevocationStatusUnknown`; new-chain releases are unaffected; DigiCert timestamp checks are unchanged |
| M-9 | **HITL.** Retire the interception CA `A4313383` from Root, CA and My; retire the old roots `14BF4006` and `AA2F0965` from Root on every host; the shortcut-installer re-owns `shortcut-install.json` and the harness `.cer` to the R2 interception CA | M-8, M-9a | No leaf in service chains to an old root (checked by a store scan on every host and by every binding); `shortcut-install.json` names no retired CA |
| M-10 | Optional **HITL** (D-14): a final old-root ceremony revoking Foundation 1000, 1002 and the replaced leaves, for the CA's own records | M-9 | `index.txt` rows `R` |

## 9. Phase DOC: documents

Full proposed text is in `Proposed-Document-Changes.md`. Each row below is one chat, landing
after the code or live step it describes.

| ID | Document | Lands after |
| --- | --- | --- |
| DOC-1 | `_Planning\InformationForTheFuture\PlanPKITwoTierMigration.md`: decisions, status, link to this design | A-1 |
| DOC-2 | `_Planning\...\AceOutpost-Certificates-Sprint0017\Certificate-Issuance-Plan.md` §1 (override), §8, §10.3 | A-2 |
| DOC-3 | `SolutionDocumentation\PKI-RootCA-Backup-Revocation-Renewal-Runbook.md` (§0, §1, §4, §6, §7, §8; correct the Foundation CRL facts; HTTP not HTTPS) | B-11 |
| DOC-4 | `src\ATAP.Utilities.Security.PKI.PowerShell\Documentation\PKIForNewOrg.md` (two-tier from the start) | B-13 |
| DOC-5 | PKI module `INDEX.md`, `ReadMe.md`, `ReleaseNotes.md` (line 28 correction) | V-2 |
| DOC-6 | `SolutionDocumentation\NewComputerSetup.md`: new §2.3.3a "Trust the ATAP roots and join the CRL endpoint"; §2.3.3 rewritten for the subordinate interception CA (removes the stale `1E9AB611` values); §9.7.1 issuing-CA flow | L-10, S-1 |
| DOC-7 | `SolutionDocumentation\NewOrganizationSetup.md`: a short "PKI for a new organization" pointer section (root R1 and issuing CA R1-1 naming, SecretNames, CRL URL token) | DOC-4 |
| DOC-8 | ATAP.IAC `Windows\AnsibleHostInventory\README.PKI-TLS.md` (renewal and revocation; trust-first rollout with intermediates) and `Windows\BitwardenCredentialProvisioning\SvcAceOutpost-Provisioning-Runbook.md:427` (stale `1E9AB611` bootstrap-CA text; can land now) | P-3 (README); none (runbook line) |
| DOC-6a | Interim, can land now (after senior-s's §2.3.4 commit): NewComputerSetup §2.3.3 step 1 and lines 788–789 → `A4313383` / `4B2DD009…`; Certificate-Issuance-Plan stale `1E9AB611` lines | none |
| DOC-9 | Umbrella `ATAP.Utilities.Security.Powershell\ReadMe.md` ("nineteen-name" surface statement, now wrong **[V: inventory]**) | B-18 |
| DOC-10 | `_Planning\...\Task15.185\AceOutpostPkiCaConsolidation.md`: superseded note (the interception CA is now subordinate, with a CDP on the CA) | M-6 |
| DOC-11 | The [G]-only documents from the inventory (`BuildMaster-Pipeline-Topology.md`, `Security Shift-Left.md`, `CSharp-Packages-Build-Process.md`, `CSharp-Packages-Pack-and-Push.md`, `Building.md`, `Production-and-Tooling-Overview.md`, `Runbook-BuildMasterConfiguration.md`, `BuildMaster-Install-Runbook.md`, `PowerShell-Modules-Pack-and-Publish.md`, `ProGet-Install-Runbook.md`, `NewComputerSetupUsingAnsible.md`, `architecture-overview.md`, `DevEnvironment.md`, Ace `INSTALLER-README.md`, IAC `SvcAceOutpost-Provisioning-Runbook.md`): read each in full; change only thumbprints, root names and revocation statements; record "no change needed" for the rest | M-9 |

## 10. Phase V: versions and promotion

All bumps are patch-only, and each one updates `version.json` and the `.psd1` together. Each
module ships through the `build-deploy-module` skill and is installed to its consuming scope;
"done" is deploy-state.

| ID | Module or package | From → to | Contents |
| --- | --- | --- | --- |
| V-1 | `ATAP.Utilities.ConfigRootKeys.PowerShell` | current source → next patch (0.1.20 installed **[V]**) | B-1 |
| V-2 | `ATAP.Utilities.Security.PKI.PowerShell` | 0.1.5 → **0.1.6** | B-4 to B-15 |
| V-3 | `ATAP.Utilities.Security.Powershell` (umbrella) | 0.1.4 → **0.1.5** | B-18 |
| V-4 | `ATAP.Utilities.PowerShell`, the owning packages of P-1 files (BuildTooling.BuildMaster plans, BuildTooling.DatabasePackaging, BuildTooling.Orchestration, BuildTooling.ProGet, BuildTooling.PowerShell) | next patch each | B-17, P-1 |
| V-5 | AIProxy BoltOn | 0.1.4 → 0.1.5 | B-16, R-3 |
| V-6 | Ace Core and each re-signed BoltOn | next unused patch each | R-1, R-2 |
| V-7 | ATAP.IAC | per repo practice | B-2, B-3, B-17, P-3 |
| V-8 | `ATAP.Utilities.BuildTooling.Secrets.PowerShell` | 0.1.3 installed → **0.1.4** (`version.json` already 0.1.4; the `.psd1` says 0.1.0 and must be set to 0.1.4 in the same change) | the `SvcPkiPublisher` bootstrap allowlist entry (L-3 d.1). Needed before L-11, not L-2 |

### 10.1 Release state for L-2, re-checked 2026-11-30

Checked in `ATAP.Utilities-wt-150` and `ATAP.IAC-wt-27` **[V: git log, git status, version.json, .psd1, installed modules]**.
Feed contents are **not verified**: the ProGet v2 and v3 queries return 404, even for SprintLifecycle 0.1.65, which
was released yesterday. The `build-deploy-module` skill's own feed check decides whether a version is unused. Each
planned version is one patch above the installed AllUsers version, which suggests that none of them was released.

| ID | Module | Version | Release commit | State |
| --- | --- | --- | --- | --- |
| V-1 | ConfigRootKeys | **0.1.21** (installed 0.1.20) | `d9737dc61` | Ready. The version was bumped in `d1246c442` (2026-11-20, ContentSummary `KeywordDictionary` key), so 0.1.21 also ships that key |
| V-2 | Security.PKI | **0.1.6** (installed 0.1.5) | **`75b0ac665`** (B-19 device CA, on top of `c46d237e0`) | **Ready.** D-20 (Bill, 2026-11-30) folded the device issuing CA profile into 0.1.6. Pester 147 passed, 1 skipped |
| V-3 | Security umbrella | **0.1.5** (installed 0.1.4) | `9a4ff7f7d` | Ready once V-2 is on the feed: it requires PKI 0.1.6 and Security.Secrets 0.1.1 (0.1.5 installed) |
| V-4 | ATAP.Utilities.PowerShell | **0.2.21** (installed 0.2.20) | `82111268c` | Ready. A known 0.2.20 bug, `Get-AccountsWithUserRight` failing with an overload error, is not fixed in 0.2.21 and does not block |
| V-7 | ATAP.IAC PKI fragment | per repo practice | `77acce0` | Ready for its own deploy go before L-4. `c47a02d` (interception CA trust bundle into the CA store) is the AceOutpost trust fix and is not part of L-2 |
| V-8 | BuildTooling.Secrets | 0.1.4 | not written yet | Needs an owner (L-3 d.1). Not needed until L-11 |

Release order: V-1 and V-4 (no PKI dependencies), then V-2, then V-3, each hop by hop from experimental to stable.
Then the AllUsers install on UTAT022 (L-2). UTAT01 runs its own install. V-7 needs its own deploy go before L-4.

If a fix is needed after promotion, it ships as a further patch (0.1.7 and so on); feed versions
are immutable.

## 11. Failure effects and forward recovery (live tasks)

| Task | What can fail | Effect | Forward recovery |
| --- | --- | --- | --- |
| L-5 ceremony | Wrong extension or subject on a root or issuing CA | The CA is unusable or over-permissive | Not yet trusted anywhere: discard it, fix the template, repeat the ceremony. Nothing to roll back |
| L-5 ceremony | USB drive lost or unreadable | Root key unavailable | Restore from the next copy (drive B offsite, then the Bitwarden wrapped attachment with the paper wrap passphrase, Design §8.1). Only if every copy is lost: issue a new root generation (R3) and re-trust; the old root CRL stays valid until its nextUpdate (365 days), which gives time |
| L-6a, M-6 | AIProxy service stops signing the interception CRL | Interception CRL expires within 7 days; hard-checking Windows clients would fail; Node and Electron clients are unaffected **[A]** | Health warns at 4 days left; restart the service, or fix the signer and ship the next AIProxy patch |
| L-8, L-9 server or alias | Port 80 blocked or the alias unresolvable from UTAT01 | Online revocation checks on UTAT01 fail once caches expire | Fix the firewall, alias or proxy bypass; nothing depends on it until S-1 |
| L-11 publisher | Daily run fails | Issuing CRL ages; warning at 21 days left | Fix and rerun manually (`New-` then `Publish-PkiCertificateRevocationList`); 21 days of margin |
| Root CRL | Re-sign forgotten | At expiry, every hard-checking client fails all chains | Warning at 120 days, critical at 30; containment exception: emergency ceremony |
| S-1, S-2 | `certreq -accept` interrupted (Dropbox rename issue **[V]** no longer applies, because the CA is off Dropbox) | Key pending in `REQUEST` | `-ResumeInstalledThumbprint` path as today |
| R-2 | Installer refuses the new Core | Installs blocked | Read the chain status; fix the CRL, chain embedding (T-12) or the admission pin; re-release as the next patch. Old installs keep running |
| M-1, M-2 | New TLS chain untrusted somewhere | ProGet or BuildMaster lockout (HTTP listeners are disabled **[V: Plan Phase 8]**) | **Containment exception:** the old leaf stays installed until validation from the other host passes; rebinding to the old leaf is the bounded recovery |
| M-6 | Interception chain not accepted by a client | Metered harness traffic fails | Rebind to `A4313383` (kept until M-9); fix T-11's gap |
| M-8, M-9 | A signer or root removed while still needed | Module load or install failures | Re-add the exact certificate from the archive (public bytes only), then find the missed consumer |

## 12. Rollout order across UTAT022 and UTAT01

1. **UTAT022 first for all CA work.** It is the issuing host, the delivery host and the
   ceremony host (L-1 to L-8).
2. **UTAT01 gets the alias and trust before anything it must validate exists** (L-9, L-10), and
   proves reachability (L-11 health task) before S-1.
3. Code-signing leaves: UTAT022 (S-1), then UTAT01 (S-2). UTAT01's CSR and accept happen on
   UTAT01; signing always happens on UTAT022.
4. Releases are built and dry-run on UTAT022 (R-2), then dry-run from UTAT01 (R-4).
5. TLS: UTAT022's services are validated from UTAT01 (M-1), then UTAT01's from UTAT022 (M-2).
6. Retirement runs on every host in the same window (M-8, M-9a, M-9), UTAT022 first, after the
   soak. M-9a ships the Installer without the exception before M-9 removes the old root.
7. Other hosts (household devices, any future host) follow NewComputerSetup §2.3.3a from DOC-6.

## 13. Critical path

A-1 → B-4 → B-5 → B-6 → B-7 → B-8 → (B-9, B-10, B-11) → V-2 → L-1 … L-12 → S-1 → P-1/P-2 → R-1
→ R-2. The Installer unblock (R-2) needs about 25 tasks. T-12 and T-13 should run early (just
after B-8), because their result decides whether an Installer code change is needed.
