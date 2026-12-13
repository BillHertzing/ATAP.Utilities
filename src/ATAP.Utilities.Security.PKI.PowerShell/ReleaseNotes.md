# Release notes

## 0.1.14

- Temporary-file cleanup is no longer skipped when a caller runs with `-WhatIf`, or prompted for when it runs
  with `-Confirm`. Under `-WhatIf`, `Test-PkiCertificateRevocationList` (used by the 0.1.13 store-CA
  dry run) used to leave its temporary public CA-certificate `.pem` in the temp folder. Every transient-file
  `Remove-Item` in the shipped functions now passes `-WhatIf:$false -Confirm:$false`; the CRL cache purge in
  `Clear-PkiCrlCache` still honors `-WhatIf`.
- The transient passphrase file is always deleted after use, including under an inherited `-WhatIf`.
- New tests: a static check of every `Remove-Item` in the shipped functions, and `-WhatIf` runs that must
  leave an isolated temp folder empty.

## 0.1.13

- `Invoke-PkiIssuingCrlRenewal` also renews the CRLs of store-key CAs (the ATAP Consulting device
  issuing CAs, whose keys are non-exportable CNG keys in `LocalMachine\My`), so one evidenced
  command covers every manual renewal until the scheduled publisher runs:
  - `-IncludeStoreCa` adds the CAs in `Pki.StoreCas`; `-StoreCa` gives the entries instead;
    `-StoreCaOnly` skips the issuing CAs.
  - `-StoreCaCrlValidityDays` sets their nextUpdate separately (default: `-CrlValidityDays`, then
    `Pki.IssuingCrlValidityDays`, then 30).
  - Each store CA is signed with `New-PkiStoreCaCertificateRevocationList` (no passphrase, the key
    never leaves CNG), then gets the same independent openssl check, staging rollback protection,
    publication and evidence as an issuing CA. Results carry `Kind` (`Issuing` or `StoreCa`).
- The issuing-CA behavior is unchanged.
## 0.1.12

- The package again includes `Documentation/PKIForNewOrg.md`. Only `Documentation/PkiWithCrl` (the design
  record and the one-time step records) is left out of the package.
- `Invoke-PkiCrlPublisher.C3.Tests.ps1` unloads every loaded copy of the module before importing it, so its
  module-scoped mocks also work in promoted-tier test runs, where the packaged module is already loaded.
- 0.1.11 was not released past the Development tier because of that test; 0.1.12 carries its functions.

## 0.1.11

- The repeatable PKI-with-CRL step operations are now public functions, parameterized (no host
  paths), with optional or required evidence folders:
  - `Test-PkiIssuingCaReadiness` (L-7 preflight): files, chain to the root, key decrypts in memory
    and matches the certificate, `ca.cnf` present; reports the current CRL.
  - `Invoke-PkiIssuingCrlRenewal` (L-7 repeated / manual L-11): re-signs each issuing CRL with
    `New-PkiCertificateRevocationList`, verifies it independently, and optionally stages
    (`-CopyToStaging`, rollback-protected) and publishes (`-Publish`). Writes evidence JSON.
  - `Test-PkiCrlServer` (L-8): every published file served byte for byte with the right content
    type, plus the HEAD/POST/path negative cases, over a raw socket.
  - `Test-PkiCrlServerBootStart` (L-8 after reboot): the server task started at boot before any
    user logon and is running.
  - `Invoke-PkiRootRestoreRehearsal` (L-5a): restores one backup copy (folder or 7-Zip archive) into
    a restricted throwaway folder, checks it against the ceremony manifest, proves each root key, and
    destroys the copy.
- The one-time ceremony scripts are kept as records under `Documentation\PkiWithCrl\StepRecords`.

## 0.1.10

- Test fix only: the `Invoke-PkiCrlPublisher` cadence and failure tests now bind `-StoreCa @()`. Once
  ConfigRootKeys 0.1.22 registered `Pki.StoreCas`, the host's real setting (the two device CAs) reached
  those tests and five of them failed at the Development tier of the 0.1.9 release (BuildMaster build
  21668). 0.1.9 stopped there and never reached the stable feed, so 0.1.10 is the first stable release of
  the 0.1.9 changes below.

## 0.1.9

- New `New-PkiStoreCaCertificateRevocationList` (H30): signs a CRL for a CA whose key is a
  non-exportable key in `LocalMachine\My`, such as the ATAP Consulting device issuing CAs, with
  `CertificateRevocationListBuilder` and no passphrase. Its state folder keeps `crlnumber` (never
  reused or lowered; the first CRL is 0x1000), `revoked.json` and the CA certificate. A new CRL is
  checked before it replaces the old one.
- `Invoke-PkiCrlPublisher` also signs, publishes and health-checks the store-key CAs listed in
  `-StoreCa` or the `Pki.StoreCas` host setting, with the issuing CAs' due rules; a newer
  `revoked.json` counts as an unpublished revocation. Without the setting nothing changes.
- Fix: `Test-PkiCertificateRevocationList` gave openssl the CA certificate as is, and OpenSSL 3.1
  cannot read a DER `-CAfile`. Published `.crt` files and store-CA state certificates are DER, so
  with OpenSSL 3.1.4 first on PATH every served CRL was reported Invalid by `Get-PkiCrlHealth`. The
  certificate is now passed as a temporary PEM copy, whatever the OpenSSL version.
- R-39: `New-PkiWindowsCodeSigningCertificate` takes `-SessionConfigurationName` (default
  `ATAP.PS7.Profiled`) and passes it to `Install-PkiTrustCertificate` for remote TrustedPublisher hosts.

## 0.1.8

- Re-signed with the ATAP Foundation code-signing certificate DDB684D5; no code change.

## 0.1.7

- Fix: `New-PkiCaConfiguration` without `-TemplatePath` looked for `PkiCaTemplate.cnf` one folder above
  the module base in the installed one-file layout, so it failed there (found in the L-5 ceremony rehearsal,
  2026-11-30). It now uses the loaded module's `ModuleBase`, then the source and installed layouts, and names
  every place it looked when the template is missing.
- New test `PkiInstalledLayout.Tests.ps1` builds the installed layout under TestDrive and renders a `ca.cnf`
  from it without `-TemplatePath`.

## 0.1.6

Two-tier PKI with revocation (Sprint 0017 PKI design). Source only; nothing is released, installed
or issued by these changes.

- New `PkiCaTemplate.cnf` and `New-PkiCaConfiguration`: each CA gets its own rendered `ca.cnf`
  whose CDP and AIA URLs are this CA's own, checked byte for byte against
  `Get-PkiDistributionUrl`. A root configuration holds only `v3_root`, `v3_issuing_ca` and
  `v3_interception_ca` (with excluded name constraints); an issuing configuration holds only the
  end-entity profiles. Every profile carries a CDP and AIA, and `crl_ext` adds the AKI to CRLs.
- New `Get-PkiDistributionUrl`: the single source of plain-HTTP CDP and AIA URLs on the
  `Pki.CrlAlias` alias. It fails closed when the alias or port is not configured.
- New `New-PkiIssuingCARequest` (issuing-CA key and CSR, passphrase by SecretName through a
  transient restricted file) and `New-PkiSubordinateCACertificate` (root signs an issuing CA, at
  most 5 years, or an interception CA, at most 1 year; the result is checked for pathlen 0).
- Device issuing CA (design D-17 to D-20, R-PKI-1): a new `v3_device_ca` root profile (pathlen 0,
  EKU clientAuth only, the root's CDP and AIA) and `New-PkiSubordinateCACertificate -CaProfile
  DeviceIssuingCA`, capped at 2 years and checked for exactly the clientAuth EKU. AceCommander will
  hold the key online and sign device certificates in-process; the module never handles device leaves.
- Service logins: `Register-PkiCrlServer` and `Register-PkiCrlPublisher` default the password
  SecretName to `<account>.<lower-case host>`. The scheduled-task helper reads the secret's
  `username` and `password` fields and registers nothing if the username is not the run-as account.
- Help examples name CA passphrases by slot (`PKI.<Root|Issuing>CA.Passphrase.<Org>.A` or `.B`),
  not by CA generation.
- `New-CACertificate -ExtensionProfile v3_root`. Also fixes `New-CACertificate` with
  `AUdefault.cnf`, which OpenSSL refused to load unless the `ATAP_PKI_CA_*` variables were set.
- `New-SignedCertificate`: new `ClientAuthentication` and `EmailProtection` profiles;
  ServerAuthentication cap raised from 397 to 730 days (design D-10); refuses a root
  configuration and a CA database that differs from the configuration's; writes PEM without the
  text dump (`-notext`).
- New `Revoke-PkiCertificate`: revokes by certificate file or exact thumbprint (never a bare
  serial) after checking that this CA issued it; `-CompromiseTime` records the invalidity date;
  a second revocation is reported as `AlreadyRevoked`. `-Publish` signs and publishes the new CRL
  (cadence B), and `-FlushHost` then runs `Clear-PkiCrlCache`.
- New `New-PkiCertificateRevocationList` (DER CRL with the AKI, checked before it replaces the
  previous CRL) and `Test-PkiCertificateRevocationList` (typed result: signature, issuer, AKI,
  number increment, nextUpdate, revoked serials).
- New `Publish-PkiCertificateRevocationList`: atomic writes with hash verification to the
  publication folder and an optional mirror, rollback protection, PS7-remoting publication, and
  `-ForwardFrom` for CRLs signed elsewhere (the interception CRL), verified against a pinned CA.
- New `Clear-PkiCrlCache`: deletes every profile's CryptoAPI URL cache and sets
  `ChainCacheResyncFiletime` on named hosts (default `Pki.CrlFlushHosts`), so a revocation takes
  effect before the cached CRL's nextUpdate; optionally checks a revoked certificate afterwards.
- New `Start-PkiCrlServer`: a static, read-only http.sys server for `/pki/<org>/<stem>.(crl|crt)`
  (GET and HEAD only, raw-path allowlist, files re-read per request). `Register-PkiCrlServer` /
  `Unregister-PkiCrlServer` manage its startup task, URL reservation, LocalSubnet firewall rule,
  folder ACL and the `ATAP.PKI` event source, idempotently and with a full `-WhatIf` plan.
- New `Invoke-PkiCrlPublisher` (cadence `Daily` or `OnRevocationPlusResign`: re-signs only when a
  CRL is due or the CA database changed, publishes to the delivery host, forwards the interception
  CRL) and `Register-PkiCrlPublisher` (daily and delayed-startup task).
- New `Get-PkiCrlHealth` (fetches each CRL over HTTP through the alias; distinct events
  4100-4106 for healthy, regeneration failed, publication failed, fetch failed, invalid, warning
  and critical) and `Register-PkiCrlHealthTask` (daily, as LOCAL SERVICE).
- `Install-PkiTrustCertificate -CertificateRole IntermediateCA` installs an issuing or interception
  CA into `LocalMachine\CA` (refuses a self-signed certificate). New `Uninstall-PkiTrustCertificate`
  removes one certificate from a named store on named hosts only when both its SHA-1 thumbprint and
  its SHA-256 match.
- `New-PkiWindowsCodeSigningCertificate`: `-Stage Request`, `Sign` and `Accept` (or `All`) so the
  signing host and the issuing host can differ; `-CAConfigurationPath` for a two-tier issuing CA, or
  `-CARootPath` with parameterized relative file names; the CA passphrase SecretName is now the
  issuing CA's; default validity 730 days. Issuing new code-signing certificates overrides the
  standing rule "no new code-signing certificate" (Bill, 2026-11-29, design D-11).
- `New-PkiCertificatePfx -IssuingCACertificatePath` puts the issuing CA in the PKCS#12 chain and
  refuses a root or a CA that did not issue the leaf.

## 0.1.5

- Fix OpenSSL operations failing with "term ... is not recognized" when `PATH` holds more than one
  `openssl.exe`. The first one on `PATH` is used; the `certreq.exe` lookup is selected the same way.
- 0.1.4 carried the same fix but stopped at the Development tier on a test isolation error and was
  never promoted further.

## 0.1.2

- Promote verified Root and TrustedPublisher distribution into `Install-PkiTrustCertificate`.
- Promote stdin-only, SecretName-backed PKCS#12 export into `New-PkiCertificatePfx`.
- Promote the successful Windows Authenticode issuance path into the organization-parameterized
  `New-PkiWindowsCodeSigningCertificate` command.
- Keep RSA signing keys non-exportable, require explicit private-key readers, resolve the root
  passphrase by SecretName, and transfer public certificate data only.
- Retain commissioning, Inedo cutover, and certificate-repair scripts as historical Sprint
  evidence rather than product APIs.

This version is source-prepared only. No module was rebuilt, packaged, published, promoted, or
installed as part of this documentation and reuse pass.

## 0.1.1

- Replace Windows PKI-module certificate imports with PowerShell 7 native .NET store operations.
- Add idempotent TrustedPublisher distribution for code-signing certificates.

## 0.1.0

- Extract the approved eighteen-command PKI boundary from the Security umbrella.
- Preserve all moved command names through umbrella re-exports.
- Replace undefined-variable, no-op, and `Invoke-Expression` implementations.
- Add cryptographically secure key/passphrase generation and explicit overwrite gates.
- Add OpenSSL CA, CSR, server-authentication, code-signing, data-encryption, and CRL profiles.
- Add idempotent Windows trust and leaf-certificate installation with EKU checks and
  non-exportable PFX private keys.
- Add source/package compatibility tests and secret-redaction/security contracts.

No live CA, certificate, trust store, endpoint, signing authority, package feed, or installed
module state is created by this source release.
