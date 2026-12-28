# ATAP.Utilities.Security.PKI.PowerShell

Certificate authority, certificate lifecycle, distinguished-name, and protected key-file
functions for ATAP. This is an independently versioned child of the Security module family.

## Safety boundary

Importing this module defines functions and changes nothing. Every private-key, certificate
issuance, certificate-store, and protected-file mutation supports `-WhatIf` and requires a
separately authorized live operation. Private keys, passphrases, PFX passwords, and secret values
must never enter Git, command output, logs, or evidence.

Keep active PKI files beneath `C:\Dropbox\Security\PKI`, with independent `ATAP Foundation` and
`ATAP Consulting` subtrees. CA private keys must remain encrypted at rest with restrictive ACLs;
materialize passphrase files only for the bounded operation that consumes them. Host and
code-signing private keys import into the Windows certificate store as non-exportable. Resolve PFX
passwords by `SecretName` at the installation boundary.

For Authenticode signing on Windows, use `New-PkiWindowsCodeSigningCertificate`. The earlier
OpenSSL/ECDSA and generic PFX workflow remains valid for compatible consumers, but the Windows
signing workflow intentionally creates an RSA machine key through `certreq.exe`; it never creates
an exportable PFX.

## Public surface

The child owns the eighteen commands formerly exported by `ATAP.Utilities.Security.Powershell`,
`Install-TrustedPublisherCertificate` for local publisher trust, and three reusable operational
commands promoted from the Stream E commissioning work:

- Distinguished names and paths: `New-DistinguishedNameHash`,
  `Get-DistinguishedNameQualifiedFilePath`.
- Key material: `New-RandomEncryptionKeyToFile`, `New-RandomPassPhraseToFile`,
  `New-EncryptedPasswordFile`, `New-EncryptedPrivateKey`, `Update-KeySecurestringFile`,
  `Update-MasterPasswordSecureStringFile`.
- Requests and issuance: `New-CertificateRequest`, `New-SSLCertificateRequest`,
  `New-DataEncryptionCertificateRequest`, `New-CACertificate`, `New-SignedCertificate`.
- Installation and discovery: `Install-CACertificate`, `Install-SSLCertificate`,
  `Install-CodeSigningCertificate`, `Install-DataEncryptionCertificate`,
  `Install-TrustedPublisherCertificate`, `List-CodeSigningCertificates`.
- Multi-host trust: `Install-PkiTrustCertificate` verifies an optional SHA-256 pin and transfers
  public certificate bytes only to Root, CA (intermediate) or TrustedPublisher stores.
  `Uninstall-PkiTrustCertificate` removes one certificate, matched by SHA-1 and SHA-256, for retirement. Remote hosts use
  `ATAP.PS7.Profiled` by default; callers must not fall back to the unnamed Windows PowerShell 5.1
  endpoint when profile-backed ATAP settings or secret resolution are required.
- PKCS#12 creation: `New-PkiCertificatePfx` resolves its output password by SecretName, sends it
  to OpenSSL over standard input, and creates an ACL-restricted PFX without command-line secrets.
- Windows signing authority: `New-PkiWindowsCodeSigningCertificate` issues a parameterized,
  non-exportable RSA-3072 machine certificate with KeySpec Signature, grants explicit private-key
  readers, and distributes publisher trust. `-Stage Request`, `Sign` and `Accept` split the work
  between the signing host and the issuing host.

The umbrella continues to re-export the original nineteen-name compatibility surface. New
operational consumers import the PKI child directly for the three additional commands.
`List-CodeSigningCertificates` retains its nonstandard verb because the earlier architecture
decision deferred consumer-facing verb renames.

## Two-tier PKI with revocation (0.1.6)

New CAs are two-tier: an offline root (pathlen 1) signs an online issuing CA (pathlen 0), and the
issuing CA signs every end-entity certificate. Each CA has its own `ca.cnf`, rendered by
`New-PkiCaConfiguration` from `CertificateRequestConfigurations/PkiCaTemplate.cnf`, so every
certificate names its issuer's CRL (CDP) and certificate (AIA) under the stable plain-HTTP alias
from the `Pki` host settings, for example `http://atap-pki/pki/foundation/issuing-r2-1.crl`.
`Get-PkiDistributionUrl` is the only place those URLs are built.

- Root ceremony: `New-CACertificate -ExtensionProfile v3_root` with the root's configuration,
  then `New-PkiSubordinateCACertificate` for each issuing CA and interception CA.
- Issuing host: `New-PkiIssuingCARequest` makes the issuing CA's encrypted key and CSR.
- Issuance: `New-SignedCertificate` with the issuing CA's configuration and one of the
  ServerAuthentication, ClientAuthentication, CodeSigning, DataEncryption or EmailProtection
  profiles.
- Revocation: `Revoke-PkiCertificate` (by certificate or exact thumbprint), then
  `New-PkiCertificateRevocationList` and `Publish-PkiCertificateRevocationList`, or
  `-Publish -FlushHost` in one call. `Test-PkiCertificateRevocationList` checks any CRL against
  its CA. Windows uses a cached CRL until its nextUpdate; `Clear-PkiCrlCache` flushes the hosts
  that must see a revocation now.
- Delivery: `Start-PkiCrlServer` serves the publication folder over plain HTTP, run at startup
  by the task `Register-PkiCrlServer` creates. `Invoke-PkiCrlPublisher` (task from
  `Register-PkiCrlPublisher`) re-signs and publishes when due; `Get-PkiCrlHealth` (task from
  `Register-PkiCrlHealthTask`) proves each host can fetch every CRL and raises `ATAP.PKI` events.
  The `Register-*` commands are elevated, idempotent, and show their whole plan under `-WhatIf`.
- Store-key CAs (0.1.9): a CA whose key is a non-exportable key in `LocalMachine\My` (the ATAP
  Consulting device issuing CAs) gets its CRL from `New-PkiStoreCaCertificateRevocationList`. The
  publisher signs and publishes the CAs listed in the `Pki.StoreCas` host setting on the same run.

## CRL operations (0.1.11)

Repeatable checks and the manual renewal path, made from the L-5a, L-7 and L-8 step records in
[Documentation/PkiWithCrl/StepRecords](Documentation/PkiWithCrl/StepRecords/ReadMe.md). Every
evidence root is a parameter; none has a default.

- `Test-PkiIssuingCaReadiness` - read-only check that each issuing CA's certificate, key,
  configuration and public copy are present, chain to the root and match.
- `Invoke-PkiIssuingCrlRenewal` - manual, evidenced CRL re-sign with independent checks, optional
  copy to staging and publication. Use it when the scheduled `Invoke-PkiCrlPublisher` cannot run.
  Since 0.1.13 it also renews the store-key (device) CAs: `-IncludeStoreCa`, `-StoreCaOnly`,
  `-StoreCa` and `-StoreCaCrlValidityDays`.
- `Test-PkiCrlServer` - read-only check that the CRL server returns every published file
  unchanged and refuses bad requests.
- `Test-PkiCrlServerBootStart` - read-only check that the CRL server task started at boot,
  before any user logon.
- `Invoke-PkiRootRestoreRehearsal` - restores a root CA backup folder or archive into a scratch
  folder, proves it against a manifest and a throwaway signature, then wipes the scratch folder.

## Certificate profiles

`CertificateRequestConfigurations/AUdefault.cnf` defines separate CA, Server Authentication,
Code Signing, and Microsoft Document Encryption profiles. Certificate subjects require an explicit
organization, allowing either `ATAP Foundation` or `ATAP Consulting` without hard-coded publisher
identity. TLS requests require SANs and reject a request when `DNS:<CommonName>` is absent. TLS
clients must connect with a SAN identity and must not use chain, common-name, or revocation bypass
switches.

## Operations

Follow [Documentation/PKIForNewOrg.md](Documentation/PKIForNewOrg.md) for CA creation, host and
code-signing issuance, trust-first HTTPS rollout, backup/restore, renewal, revocation, and rollback.
The runbook includes commands as operator-reviewed examples; it is not self-running automation.

## Testing

```powershell
Invoke-Pester -Path './tests/Unit' -Output Minimal
```

Tests use synthetic values and mocks. The two-tier hierarchy tests create disposable CAs and
certificates with OpenSSL under the Pester `TestDrive` (skipped when OpenSSL is absent). No test
contacts a vault, changes a certificate store, or modifies a live endpoint.

## Functional area

Secrets & Security. Start with `SolutionDocumentation/Security-PowerShell-Module-Architecture.md`.
