# Proposed document changes for the ATAP PKI with revocation

Companion to `PKI-Design.md` and `Implementation-Plan.md` (same folder). 2026-11-29, UTAT022.

**None of these changes has been applied.** Each section names the document (sprint worktree
path), the section to change, and either a unified-style diff or a full replacement section.
Text in angle brackets (`<new … thumbprint>`) is filled in when the live step that creates the
value has run. Each change lands with the plan task named in its heading (DOC-n). Values come
from the design and must match its decisions D-1 to D-16 as Bill settles them.

## 1. PlanPKITwoTierMigration.md (DOC-1)

Path: `C:\Dropbox\whertzing\GitHub\_Planning-wt-44-Sprint-0017-work-items\InformationForTheFuture\PlanPKITwoTierMigration.md`

### 1.1 Status line (after line 6)

```diff
 **Status:** planned, not started, not authorized. This document authorizes nothing —
+
+**Update 2026-11-29 (Sprint 0017):** superseded in detail by the Sprint 0017 design
+`PKI-Design.md` and `Implementation-Plan.md` (copied to `InformationForTheFuture\PkiRevocation-Sprint0017\`).
+The program now creates **new** roots for ATAP Consulting, ATAP Foundation and the HHERTZ
+household (`R2`/`R1`) instead of re-enabling the existing roots. The phases below remain the
+authorization skeleton; the decisions table is updated.
```

### 1.2 Decisions of record (replace the §3 table)

```markdown
| ID  | Decision | Value | Status |
| --- | --- | --- | --- |
| D-1 | CRL validity and cadence | Validity is a setting: issuing CA 30 days, interception CA 7, root 365 (re-signed at least every 180). Cadence: daily, or on every revocation plus a scheduled re-sign | Revised 2026-11-29, pending Bill (was 90 days, both tiers) |
| D-8 | Interception leaves carry a CDP | Yes; the AIProxy service signs the interception CRL | Decided by Bill 2026-11-29 |
| D-10 | TLS leaf validity | 730 days | Decided by Bill 2026-11-29 |
| D-11 | New code-signing certificates | Allowed for Foundation, Consulting and HHERTZ | Decided by Bill 2026-11-29 |
| D-16 | Publisher's Bitwarden access | `SvcInfraShared` gets read on a new `PKI-Issuing` project | Decided by Bill 2026-11-29 |
| D-2 | CDP URI scheme | `http://`, never `https://` | Decided 2026-08-06; reconfirmed by Bill 2026-11-29 |
| D-3 | CRL hosting | ATAP-internal; no third party | Decided 2026-08-06 |
| D-4 | Root enablement path | **New roots** (ATAP Consulting Root CA R2, ATAP Foundation Root CA R2, HHERTZ Root CA R1), `pathlen:1` | Decided by Bill's 2026-11-29 requirement |
| D-5 | CDP host and path | Alias `atap-pki`, port 80, `/pki/{org}/{ca}.crl` and `.crt`; the alias maps to the configurable delivery host `PkiCrlDeliveryHost` | Proposed 2026-11-29 |
| D-6 | Interception CA trust scope | Options: permitted names, none, process-scoped trust, or excluded names only (recommended); not on the issuing CAs | Open; analysis in the PKI design §3.4 |
```

### 1.3 §2 Blocking constraint (append)

```markdown
Resolved by D-4 (2026-11-29): the existing roots are not modified. New roots are created with
`pathlen:1`, so the root-key ceremony in Phase 5 now creates new roots rather than re-issuing
the old ones.
```

## 2. Certificate-Issuance-Plan.md (DOC-2)

Path: `C:\Dropbox\whertzing\GitHub\_Planning-wt-44-Sprint-0017-work-items\InformationForTheFuture\AceOutpost-Certificates-Sprint0017\Certificate-Issuance-Plan.md`

### 2.1 §1 Summary, line 14

```diff
-- Code signing stays with ATAP Foundation `3B5E16C0…`. No new code-signing certificate.
+- Code signing stayed with ATAP Foundation `3B5E16C0…` until the 2026-11-29 revocation
+  finding. **Overridden by Bill on 2026-11-29:** "Foundation, consulting, and Hertz can all
+  create new code signing certificates." New code-signing leaves come from the R2/R1 issuing
+  CAs with a CRL Distribution Point (PKI design, Sprint 0017). `3B5E16C0…`, `D4C19B22…` and
+  `6CE7DF50…` are retired after the migration soak.
```

### 2.2 §10.3 Revocation behaviour (append)

```markdown
**Update 2026-11-29.** The endpoint certificates issued here (Consulting serials 1003–1007) carry
no CDP, and revocation has no effect on clients. They are replaced in plan task M-4 by leaves
from `ATAP Consulting Issuing CA R2-1`, which carry `http://atap-pki/pki/consulting/issuing-r2-1.crl`.
The service's own `NoCheck` client validation is unchanged by that task.
```

### 2.3 §5 and §17, interception CA (append to §17)

```markdown
**Update 2026-11-29.** `1E9AB611…` was retired and removed from every store, private key
included. `A4313383…` (DER SHA-256 `4B2DD009…6FCE`) is the only Production interception root
and the one AIProxy 0.1.4 pins. It is replaced in plan task M-6 by
`ATAP Foundation Interception CA R2-UTAT022`, which is signed by `ATAP Foundation Root CA R2`
(no longer self-signed), restricted to `serverAuth`, with name constraints per D-6 (open), and
with its own CRL signed by the AIProxy service (D-8).
```

### 2.4 Stale `1E9AB611` references in this plan

Lines 22, 44, 77, 81, 348, 461 and 490 (per aiproxy-deploy's
`OldCa-SourcePins-20261129.md`; recheck the line numbers before editing). Row 12, "Reuse
1E9AB611", changes to:

```diff
-| 12 | … | Reuse 1E9AB611 … |
+| 12 | … | ~~Reuse 1E9AB611~~ Retired 2026-11-29 (CA and key removed from every store). Production interception CA is A4313383 (DER SHA-256 4B2DD009…6FCE) until PKI plan task M-6 replaces it with ATAP Foundation Interception CA R2-UTAT022. |
```

At the other lines, strike the "current CA" wording and add "(retired 2026-11-29)" after the
thumbprint. Leave historical statements (what was done on a date) unchanged.

### 2.5 Installer exception (append to §7.6 or §10.3)

```markdown
**Installer exception, chosen by Bill 2026-11-29 (option 2).** For the pinned Foundation root
`14BF4006…` only, the Installer accepts an unknown or offline revocation status when no
non-root certificate in the chain carries a CDP or AIA. `Revoked` stays fatal; DigiCert
timestamp chains keep full online revocation. Leaves from the R2 issuing CA carry a CDP, so they
never use it. It is removed in PKI plan task M-9a, once every Foundation-signed package in use is
re-signed under the R2 CA and no admission still pins `14BF4006…`.
```

## 3. PKI-RootCA-Backup-Revocation-Renewal-Runbook.md (DOC-3)

Path: `C:\Dropbox\whertzing\GitHub\ATAP.Utilities-wt-150-Sprint-0017-work-items\SolutionDocumentation\PKI-RootCA-Backup-Revocation-Renewal-Runbook.md`

### 3.1 Title block (after line 4)

```diff
 Covers both independent roots: `ATAP Foundation` and `ATAP Consulting`.
+
+**Two generations.** The flat `… Root CA 2026` roots (Sprint 0014) are being retired. The
+two-tier generation is `ATAP Consulting Root CA R2`, `ATAP Foundation Root CA R2` and
+`HHERTZ Root CA R1`, each with one online issuing CA, plus the Foundation interception CA.
+Sections marked **[R2]** apply to the new generation. The rest applies to the retiring roots
+until plan task M-9.
```

### 3.2 §0 Standing rules (append rows to the SecretName table and one rule)

```markdown
| Organization (R2/R1 generation) | Root passphrase SecretName | Issuing-CA passphrase SecretName |
| --- | --- | --- |
| `ATAP Consulting` | `PKI.RootCA.Passphrase.ATAPConsulting.B` | `PKI.IssuingCA.Passphrase.ATAPConsulting.A` |
| `ATAP Foundation` | `PKI.RootCA.Passphrase.ATAPFoundation.B` | `PKI.IssuingCA.Passphrase.ATAPFoundation.A` |
| `HHERTZ` | `PKI.RootCA.Passphrase.HHERTZ.A` | `PKI.IssuingCA.Passphrase.HHERTZ.A` |

- **[R2] Root keys are offline.** R2 and R1 root keys live only on two BitLocker To Go drives and
  are never on a Dropbox path. Issuing-CA keys live on the issuing host under
  `PkiCaBasePath` (`C:\ProgramData\ATAP\PKI\CA`), not under Dropbox, because Dropbox breaks
  OpenSSL's database renames (NewComputerSetup §9.7.1).
```

### 3.3 §1 On-disk layout (replace the `crl\` row and append)

```diff
-| `crl\`      | published CRLs — **currently empty for both roots**              | Yes        |
+| `crl\`      | published CRLs. Foundation: `root-ca.crl` issued 2026-09-01, revokes serial 1005 (superseded), nextUpdate 2026-10-01 (**expired**). Consulting: none ever generated | Yes |
```

```markdown
**[R2] layout.** Root: `<USB>\PKI\<Org>\Root-<gen>\{private,public,database,config,crl}`.
Issuing CA: `C:\ProgramData\ATAP\PKI\CA\<Org>\Issuing-<gen>-<n>\{private,public,database,newcerts,config,crl,requests,secrets}`.
Each CA has its own `ca.cnf` rendered by `New-PkiCaConfiguration`. Never hand-edit it: its CDP
and AIA URLs must equal `Get-PkiDistributionUrl` byte for byte.
```

### 3.4 §4.2 Currently outstanding (replace the first paragraph)

```markdown
The Foundation CA database shows four code-signing certificates. Serial `1003`
(`3B5E16C0…`, UTAT022) and serial `1008` (`D4C19B22…`, UTAT01) are in use. Serials `1000`
and `1002` are superseded by the keyspec/RSA rotation and are still marked `V`. The public
copies probably are `124C6C35…` (ECC) and `0F23A5F4…`, still present in UTAT022 `My` and
`TrustedPublisher` (mapping assumed, check by serial before acting). Serial `1005` (a utat022
host leaf) was revoked on 2026-09-01. All of these leaves carry no CDP, so revoking them on the
old root changes nothing for clients. They are retired by trust-store removal in plan task M-8.
```

### 3.5 §4.4 Distributing the CRL, and its limits (replace the whole section)

````markdown
### 4.4 Distributing the CRL, and its limits

**Retiring flat roots.** Certificates issued by `ATAP Foundation Root CA 2026` and
`ATAP Consulting Root CA 2026` carry **no CRL Distribution Point**, so clients never fetch their
CRL. Revocation of those leaves is enforced by removing the certificate from the hosts that
trust it (`Uninstall-PkiTrustCertificate`, exact thumbprint and SHA-256), until the old roots
are retired.

**[R2] generation.** Every non-root certificate carries a plain-HTTP CDP and AIA:

| CA | CDP in the certificates it issues |
| --- | --- |
| `ATAP Consulting Issuing CA R2-1` | `http://atap-pki/pki/consulting/issuing-r2-1.crl` |
| `ATAP Foundation Issuing CA R2-1` | `http://atap-pki/pki/foundation/issuing-r2-1.crl` |
| `HHERTZ Issuing CA R1-1` | `http://atap-pki/pki/hhertz/issuing-r1-1.crl` |
| each root | `http://atap-pki/pki/<org>/root-<gen>.crl` (in its issuing and interception CAs) |

The CDP is **HTTP, never HTTPS** (decision D-2, reconfirmed by Bill 2026-11-29). An HTTPS CDP
would make chain validation depend on the CRL server's own certificate, whose revocation needs
a CRL: a circular dependency. The CRL is signed by the CA and needs no transport security.

- `atap-pki` is an alias. Each host maps it to the CRL delivery host (`PkiCrlDeliveryHost`,
  today `utat022`). To move delivery, change the setting and the alias; certificates do not
  change.
- The delivery host runs `\ATAP\PKI\CrlServer` (Scheduled Task, starts at boot) serving
  `PkiCrlPublishPath`.
- Issuing-CA CRLs are signed by `\ATAP\PKI\CrlPublisher` on the issuing host, at every
  revocation and on the configured cadence (`PkiCrlCadence`): daily, or a scheduled re-sign
  when less than validity minus 7 days is left. nextUpdate is `PkiIssuingCrlValidityDays`
  (default 30); warning at 21 days left, critical at 7.
- The AIProxy interception CA's CRL is signed by the AIProxy service (the only holder of that
  key), written to its `crl-outbox`, and forwarded by `CrlPublisher` after a signature check;
  nextUpdate 7 days.
- **Revocation reaches a host only when its cached CRL expires, or when the cache is flushed.**
  After an urgent revocation run `Clear-PkiCrlCache -ComputerName utat022, utat01`.
- Root CRLs are signed in an offline ceremony: nextUpdate 365 days, re-signed at least every 180
  days and after any intermediate revocation; warning at 120 days left, critical at 30.

```powershell
# [R2] Revoke a leaf and publish (separately authorized).
$crt = 'C:\ProgramData\ATAP\PKI\CA\ATAP Foundation\Issuing-R2-1\newcerts\<serial>.pem'
Revoke-PkiCertificate -CertificatePath $crt -Reason keyCompromise -CompromiseTime '<UTC time>' -Organization 'ATAP Foundation' -WhatIf
New-PkiCertificateRevocationList -Organization 'ATAP Foundation' -CaTier Issuing -WhatIf
Publish-PkiCertificateRevocationList -Organization 'ATAP Foundation' -CaTier Issuing -WhatIf
# Make it effective before the cached CRL's nextUpdate, on every host:
Clear-PkiCrlCache -ComputerName 'utat022', 'utat01' -VerifyCertificatePath $crt -WhatIf
```

A stale CRL is worse than none. Once a certificate carries a CDP, an expired CRL makes every
hard-checking client (the AceOutpost Installer) refuse the chain. Watch `Get-PkiCrlHealth`.
````

### 3.6 §6 Root renewal (append)

```markdown
**[R2] roots** expire 15 years after creation. The R2/R1 root CRL needs a ceremony at least
every 180 days, independent of root renewal (§4.4). A new root generation is `R3`; the
generation suffix keeps the subject distinct so Windows never confuses two roots that share a
name.
```

### 3.7 §7 Quick reference (append rows)

```markdown
| Check CRL health | `Get-PkiCrlHealth` | none (read-only) |
| Regenerate an issuing-CA CRL by hand | §4.4 | none beyond the publisher's normal duty |
| Re-sign a root CRL | §4.4 | **root key: authorize** |
| Move CRL delivery to another host | PKI design §7.3 | **cross-host change: authorize** |
```

### 3.8 §8 Open items (replace)

```markdown
## 8. Open items

1. **Flat roots have no CDP.** Closed for the R2/R1 generation (§4.4). The flat roots are
   retired in plan task M-9; until then revocation of their leaves is trust-store removal.
2. **Foundation serials `1000` and `1002`** stay `V` on the retiring root. Optional final
   old-root CRL (plan task M-10).
3. **Backup cadence.** Issuing-CA databases change at each issuance and each daily CRL. The
   publisher copies the encrypted key and database to the backup drive weekly and after every
   issuance; the root drives are updated at each ceremony.
4. **Issued copies.** R2/R1 CAs keep every issued certificate in `newcerts\<serial>.pem`, so
   revocation no longer depends on a host's Windows store.
```

## 4. PKIForNewOrg.md (DOC-4)

Path: `C:\Dropbox\whertzing\GitHub\ATAP.Utilities-wt-150-Sprint-0017-work-items\src\ATAP.Utilities.Security.PKI.PowerShell\Documentation\PKIForNewOrg.md`

### 4.1 Title and policy decisions (replace lines 1–20)

```markdown
# PKI for ATAP Consulting, ATAP Foundation and the HHERTZ household

This is an operator runbook. It does not authorize CA private-key creation, certificate issuance,
trust-store changes, endpoint cutover, CRL publication or code signing. Obtain explicit approval
for each live phase and capture metadata-only evidence.

## Policy decisions

- Each organization has one **offline root** (`<Org> Root CA R<n>`, ECDSA P-384, `pathlen:1`,
  15 years) and one **online issuing CA** (`<Org> Issuing CA R<n>-<m>`, ECDSA P-384,
  `pathlen:0`, 5 years, rolled at 3). The root signs only CAs and its own CRL. The issuing CA
  signs every end-entity certificate. Never cross-sign between organizations.
- The Foundation root also signs one AIProxy interception CA per AceOutpost host (RSA-3072,
  non-exportable, `serverAuth` only, 2 years).
- Root keys never touch a Dropbox path: AES-256-encrypted PEM on two BitLocker To Go drives in
  separate locations, plus the backup copies chosen in the PKI design §8.1. No single place
  holds both the key ciphertext and every secret needed to open it.
- Every issuing CA may issue code-signing certificates (Bill, 2026-11-29).
  Issuing-CA keys live on the issuing host under `C:\ProgramData\ATAP\PKI\CA`, encrypted, with
  ACLs limited to PKI custodians and `SvcPkiPublisher`.
- Use SHA-384 for CA, CSR, issuance and CRL operations.
- End-entity validity is 2 years (730 days) unless a documented exception applies.
- Every non-root certificate carries a plain-HTTP CDP and AIA URL on the alias `atap-pki`,
  derived from settings by `Get-PkiDistributionUrl`. Never type a URL by hand.
- Issue one host-identification certificate per host. SANs contain every DNS/IP identity clients
  use; the TLS common name must also appear as a DNS SAN.
- Separate Server Authentication, Client Authentication, Code Signing, Data Encryption and
  E-mail Protection EKUs. Do not issue a multipurpose leaf certificate.
- Resolve secret values by SecretName only at the leaf operation. Never record raw values.
```

### 4.2 Prerequisites, step 3 and 4 (replace)

```markdown
3. Render each CA's OpenSSL config with `New-PkiCaConfiguration -Organization <name> -CaTier
   Root|Issuing`. It reads `$global:settings` (alias, port, organization token) and refuses to
   write a config whose CDP or AIA differs from `Get-PkiDistributionUrl`.
4. Create the CA directory tree with the same function (`-CreateDirectories`), which applies the
   restricted ACL.
```

### 4.3 New section after "Create the root CA": "Create the issuing CA"

````markdown
## Create the issuing CA

On the issuing host, create the issuing-CA key and CSR. Then, in the root ceremony, sign it with
the root. Then generate the first CRLs.

```powershell
$org = 'ATAP Foundation'
New-PkiIssuingCARequest -Organization $org -PassphraseSecretName 'PKI.IssuingCA.Passphrase.ATAPFoundation.A' -WhatIf
# Root ceremony (offline drive mounted):
New-PkiSubordinateCACertificate -Organization $org -SubordinateKind Issuing `
  -CertificateRequestPath '<issuing CSR>' -RootPassphraseSecretName 'PKI.RootCA.Passphrase.ATAPFoundation.B' `
  -ValidityPeriod 5 -ValidityPeriodUnits years -WhatIf
New-PkiCertificateRevocationList -Organization $org -CaTier Root -WhatIf
# Back on the issuing host:
New-PkiCertificateRevocationList -Organization $org -CaTier Issuing -WhatIf
Publish-PkiCertificateRevocationList -Organization $org -CaTier Root, Issuing -WhatIf
```

Check: `pathlen:0`, the EKU constraint, the CDP and AIA naming the root's URLs, and that
`openssl verify -crl_check_all` passes against the published CRLs.
````

### 4.4 "Issue host certificates" (diff)

```diff
-New-SignedCertificate -CertificateRequestPath (Join-Path $hostRoot "$hostName.csr") `
-  -CACertificatePath $certPath -CAEncryptedPrivateKeyPath $keyPath `
-  -CAEncryptionKeyPassPhrasePath $passPath `
-  -CASigningCertificatesCertificatesIssuedDBPath (Join-Path $caRoot 'database\index.txt') `
-  -CertificateRequestConfigPath $configPath -CertificateProfile ServerAuthentication `
-  -ValidityPeriod 397 -ValidityPeriodUnits days `
+# $issuing* paths are the issuing CA's (C:\ProgramData\ATAP\PKI\CA\<Org>\Issuing-R2-1), not the root's.
+New-SignedCertificate -CertificateRequestPath (Join-Path $hostRoot "$hostName.csr") `
+  -CACertificatePath $issuingCertPath -CAEncryptedPrivateKeyPath $issuingKeyPath `
+  -CAEncryptionKeyPassPhrasePath $issuingPassPath `
+  -CASigningCertificatesCertificatesIssuedDBPath (Join-Path $issuingRoot 'database\index.txt') `
+  -CertificateRequestConfigPath (Join-Path $issuingRoot 'config\ca.cnf') -CertificateProfile ServerAuthentication `
+  -ValidityPeriod 730 -ValidityPeriodUnits days `
```

And add: "The PFX built by `New-PkiCertificatePfx` includes the issuing-CA certificate, so the
service presents the full chain."

### 4.5 "Issue a code-signing certificate" (replace the example and first paragraph)

````markdown
For Windows Authenticode, the issuance command runs in three stages, because the CA key stays
on the issuing host and the signing key never leaves the signing host:

```powershell
# 1. On the signing host (elevated): non-exportable RSA-3072 machine key and CSR.
New-PkiWindowsCodeSigningCertificate -Stage Request -OrganizationName 'ATAP Foundation' `
  -CodeSigningRootPath '<org CodeSigning folder>' -WhatIf
# 2. On the issuing host: sign with the issuing CA (730 days), keep newcerts\<serial>.pem.
New-PkiWindowsCodeSigningCertificate -Stage Sign -OrganizationName 'ATAP Foundation' `
  -CertificateRequestPath '<CSR>' -CAPassphraseSecretName 'PKI.IssuingCA.Passphrase.ATAPFoundation.A' -WhatIf
# 3. On the signing host: accept, ACL the key, distribute TrustedPublisher.
New-PkiWindowsCodeSigningCertificate -Stage Accept -OrganizationName 'ATAP Foundation' `
  -IssuedCertificatePath '<issued .crt>' -PrivateKeyReader 'SvcBuildMaster' `
  -TrustedPublisherComputerName 'utat022', 'utat01' -WhatIf
```

The issuing-CA certificate must be in the signing host's `LocalMachine\CA` store before
signing, so SignTool embeds it in every signature. The AceOutpost Installer does not download
intermediates.
````

### 4.6 "Install trust and leaf certificates" (insert before the `Install-SSLCertificate` line)

```powershell
Install-PkiTrustCertificate -Path $issuingCertPath -CertificateRole IntermediateCA `
  -ComputerName 'utat022', 'utat01' -ExpectedSha256 $reviewedIssuingSha256 -WhatIf
```

### 4.7 "Renewal, revocation, and CRL publication" (replace)

```markdown
## Renewal, revocation, and CRL publication

Begin leaf renewal with at least 30 days remaining (60 for code signing). Issue the replacement
from the current issuing CA, install it alongside the old leaf, validate from both hosts, update
the pinned thumbprint, and remove the old leaf only after successful cutover. Stop issuing from
an issuing CA when it has less than 2 years and 30 days left, and roll to the next `R<n>-<m+1>`.

Revoke with `Revoke-PkiCertificate` (it takes the certificate, not a typed serial), then
`New-PkiCertificateRevocationList` and `Publish-PkiCertificateRevocationList`. Flush URL caches
on hosts that must see the revocation before the cached CRL's nextUpdate (see the runbook,
§4.4). Record the serial, reason, CRL number, next-update time and validation result. Never
record key or passphrase material.

CRLs are served over **plain HTTP** at `http://atap-pki/pki/...` by the startup CRL server on the
configured delivery host. Never publish a CDP over HTTPS.

If an issuing-CA key is compromised: revoke the issuing CA on the root CRL in a ceremony, create
a new issuing CA, and reissue its leaves. If a root key is compromised: stop issuance, create a
new root generation, re-trust every host, reissue every certificate, then remove the compromised
root.
```

### 4.8 "Rollback" (rename and replace)

```markdown
## Failure recovery

Endpoint failures are corrected forward: keep the old leaf installed until the new chain is
validated from the other host, then cut over. If validation fails, the service stays on the old
leaf while the chain, CDP reachability or SAN is corrected. Re-enable HTTP only for a bounded,
recorded exception.
```

## 5. NewComputerSetup.md (DOC-6)

Path: `C:\Dropbox\whertzing\GitHub\ATAP.Utilities-wt-150-Sprint-0017-work-items\SolutionDocumentation\NewComputerSetup.md`

**Base revision.** senior-s has uncommitted edits to §2.3.4 (SignTool) in this worktree; the
coordinator will commit them today. Apply DOC-6 against the file **after that commit**. These
changes never touch §2.3.4; they anchor on section headings, not line numbers, so the §2.3.4 edit
does not conflict. Recheck the §2.3.3 line numbers (788–789 today) at application time.

### 5.0 Interim fix, now, outside this program

§2.3.3 step 4 (lines 788–789) still pins the retired `1E9AB611…`, and the check throws if a new
host follows it. Until M-6, the values should be the current Production CA:

```diff
-   $expectedThumbprint = '1E9AB6112B86E61262D81FF0B14769130B0098E0'
-   $expectedSha256 = 'E79600C08637741806154A7D0C52CB91187E8AF91DD0D7C6051ADC1146B591FB'
+   $expectedThumbprint = 'A43133834635C9CCEC558DFA6C36DE80AA692BD0'
+   $expectedSha256 = '<full 4B2DD009…6FCE DER SHA-256 from AIProxyDeploy-20261128\CA-Created-20261128.json>'
```

```diff
-   The values above identify the Task 15.190 root issued 2026-09-02 and expiring 2028-09-01.
+   The values above identify the AIProxy 0.1.4 Production interception root created 2026-11-28
+   and expiring 2028-11-27 (`1E9AB611…`, the Task 15.190 root, was retired 2026-11-29).
```

Step 1's path `…\AceOutpostMeteredHarness\AceOutpost-Interception-Root.cer` is still a copy of
`1E9AB611`. Point step 1 at `Production-Interception-Root-2026.cer` (or the launcher's
`InterceptionEnvironments.json` Production PEM) until the shortcut-installer re-owns its state.
The §5.2 replacement below then supersedes this at M-6.

### 5.1 New section, inserted before §2.3.3

````markdown
### 2.3.2a Trust the ATAP roots and reach the CRL endpoint

Every ATAP host trusts the organization roots and their issuing CAs, and must reach the CRL
endpoint. AceOutpost installs check revocation online and refuse when no CRL can be fetched or
cached.

1. Install the roots into `LocalMachine\Root` and the issuing CAs into `LocalMachine\CA`, by
   exact SHA-256 (values from the organization inventories in ATAP.IAC):

   ```powershell
   foreach ($org in 'ATAP Foundation', 'ATAP Consulting') {
     $pub = "C:\Dropbox\Security\PKI\Publish\$($org -replace ' ', '')"
     Install-PkiTrustCertificate -Path "$pub\root-r2.crt" -CertificateRole RootCA `
       -ComputerName $env:COMPUTERNAME -ExpectedSha256 '<root SHA-256 from inventory>' -WhatIf
     Install-PkiTrustCertificate -Path "$pub\issuing-r2-1.crt" -CertificateRole IntermediateCA `
       -ComputerName $env:COMPUTERNAME -ExpectedSha256 '<issuing SHA-256 from inventory>' -WhatIf
   }
   ```

   Install `HHERTZ Root CA R1` only on hosts that use household services.
2. Map the CRL alias to the delivery host (settings `PkiCrlDeliveryHost`, today `utat022`):

   ```powershell
   Set-PkiCrlAliasHostsEntry -WhatIf
   ```

3. If the host has a WinHTTP proxy, add `atap-pki` to its bypass list
   (`netsh winhttp show proxy`).
4. Verify from this host. A CRL that parses proves the alias, firewall and server:

   ```powershell
   Invoke-WebRequest 'http://atap-pki/pki/foundation/issuing-r2-1.crl' -OutFile "$env:TEMP\f.crl"
   openssl crl -inform DER -in "$env:TEMP\f.crl" -noout -issuer -nextupdate
   Get-PkiCrlHealth
   ```

5. Register the daily health check on this host: `Register-PkiCrlHealthTask -WhatIf`.

A host that cannot reach the endpoint keeps working until its cached CRLs expire (up to 30 days
for issuing CAs). After that, AceOutpost installs on it fail closed. Before taking a laptop off
the LAN, prime the cache with `certutil -urlfetch -verify <a current leaf .cer>`.

**On the CRL delivery host only:** `Register-PkiCrlServer -WhatIf` creates the startup task, the
http.sys URL reservation, the inbound TCP 80 rule (LocalSubnet) and the publication folder ACL.
Reboot and check the URLs again with no user logged on.
````

### 5.2 §2.3.3 Trust the exact AceOutpost interception root (replace steps 1 and 4, and the paragraph after 4)

````markdown
1. The interception CA is now `ATAP Foundation Interception CA R2-<HOST>`, a subordinate of
   `ATAP Foundation Root CA R2`. Trust the **root** in `LocalMachine\Root` (§2.3.2a) and install
   the interception CA's public certificate in `LocalMachine\CA`, not Root:

   ```powershell
   Install-PkiTrustCertificate -Path '<interception CA .cer>' -CertificateRole IntermediateCA `
     -ComputerName $env:COMPUTERNAME -ExpectedSha256 '<reviewed DER SHA-256>' -WhatIf
   ```

4. Verify the physical Local Machine stores:

   ```powershell
   $expectedThumbprint = '<new interception CA SHA-1 thumbprint>'
   $expectedSha256 = '<new interception CA DER SHA-256>'
   $matches = @(Get-ChildItem -LiteralPath 'Cert:\LocalMachine\CA' |
       Where-Object Thumbprint -eq $expectedThumbprint)
   if ($matches.Count -ne 1) {
     throw "Expected exactly one Local Machine interception CA; found $($matches.Count)."
   }
   $actualSha256 = [Convert]::ToHexString(
     [Security.Cryptography.SHA256]::HashData($matches[0].RawData))
   if ($actualSha256 -ne $expectedSha256 -or $matches[0].HasPrivateKey) {
     throw 'The installed interception CA does not match the pinned public certificate.'
   }
   ```

   The previous values (`1E9AB611…`, Task 15.190, and its successor `A4313383…`) are retired.
   Never select an interception CA by subject name alone. The metered harness PEM bundle
   (`NODE_EXTRA_CA_CERTS`) contains `ATAP Foundation Root CA R2`, plus the interception CA if
   the AIProxy does not send it in the handshake.
````

Remove step 3 (the certificate-wizard Root store instructions), or change it to place the
certificate in **Intermediate Certification Authorities**.

### 5.3 §9.7.1 Issue the host's PowerShell code-signing certificate (diff)

```diff
-own leaf from the ATAP Foundation root CA. utat022 (2026-08-03, `3B5E16C0…`) and utat01
-(2026-09-16, `D4C19B22…`) were both issued with exactly this command, documented in
+own leaf from `ATAP Foundation Issuing CA R2-1`. The leaf carries a CRL Distribution Point, so
+online revocation checks (the AceOutpost Installer) succeed. The flat-root leaves utat022
+(`3B5E16C0…`) and utat01 (`D4C19B22…`) are retired after the 2026 migration. The command is
+documented in
```

```diff
-# Elevated, on the host that will sign. Requires the synced PKI tree, OpenSSL, certreq, and the
-# installed ATAP.Utilities.Security.PKI.PowerShell module. Resolves only the root passphrase SecretName.
-...
-New-PkiWindowsCodeSigningCertificate `
-  -OrganizationName $organizationName `
-  -CARootPath (Join-Path $pkiRoot 'RootCA') `
-  -CodeSigningRootPath (Join-Path $pkiRoot 'CodeSigning') `
-  -CAPassphraseSecretName "PKI.RootCA.Passphrase.$organizationToken" `
-  -PrivateKeyReader 'SvcBuildMaster' `
-  -TrustedPublisherComputerName 'utat022', 'utat01'
+# Three stages; see PKIForNewOrg.md "Issue a code-signing certificate".
+# Request and Accept run elevated on the host that will sign; Sign runs on the issuing host
+# (PkiIssuingHost, today utat022) and resolves the issuing-CA passphrase SecretName.
+New-PkiWindowsCodeSigningCertificate -Stage Request -OrganizationName 'ATAP Foundation' ...
+New-PkiWindowsCodeSigningCertificate -Stage Sign    -OrganizationName 'ATAP Foundation' ...
+New-PkiWindowsCodeSigningCertificate -Stage Accept  -OrganizationName 'ATAP Foundation' `
+  -PrivateKeyReader 'SvcBuildMaster' -TrustedPublisherComputerName 'utat022', 'utat01'
```

```diff
-What it does: RSA-3072 machine key (`Exportable=FALSE`, KeySpec Signature) via `certreq`, CA
-signature (825 days), ...
+What it does: RSA-3072 machine key (`Exportable=FALSE`, KeySpec Signature) via `certreq`,
+issuing-CA signature (730 days), ...
```

Replace the "Known failure on a Dropbox-synced PKI tree" paragraph with:

```markdown
The R2 issuing CA is not on a Dropbox path, so the 2026-09-16 rename failure no longer applies.
If `-Stage Accept` is interrupted after `certreq -accept`, rerun it with
`-ResumeInstalledThumbprint <thumbprint>`.
```

Add to the pinned-consumer list:

```markdown
- The AceOutpost release admission pins `publisher.certificateSha256` and
  `rootCertificateSha256`. With the R2 generation the root pin is `ATAP Foundation Root CA R2`.
- `Ace/Deployment/BoltOnRelease/Stage-SignBoltOn.ps1` pins the root SHA-1 and the signer.
```

## 6. NewOrganizationSetup.md (DOC-7)

Path: `C:\Dropbox\whertzing\GitHub\ATAP.Utilities-wt-150-Sprint-0017-work-items\SolutionDocumentation\NewOrganizationSetup.md`

### 6.1 New section before "Identity mapping"

```markdown
## Phase 5: PKI for the organization

Each organization (and the HHERTZ household) has its own two-tier PKI. Follow
`src/ATAP.Utilities.Security.PKI.PowerShell/Documentation/PKIForNewOrg.md`. What this setup must
record for a new organization:

| Item | Convention | Example |
| --- | --- | --- |
| URL token | lower-case, no spaces | `foundation`, `consulting`, `hhertz` |
| Root CA name | `<Org> Root CA R<n>` | `HHERTZ Root CA R1` |
| Issuing CA name | `<Org> Issuing CA R<n>-<m>` | `HHERTZ Issuing CA R1-1` |
| Root passphrase SecretName | `PKI.RootCA.Passphrase.<OrgToken>.<A|B>` (slot) | `PKI.RootCA.Passphrase.HHERTZ.A` |
| Issuing passphrase SecretName | `PKI.IssuingCA.Passphrase.<OrgToken>.<A|B>` (slot) | `PKI.IssuingCA.Passphrase.HHERTZ.A` |
| CRL URLs | derived by `Get-PkiDistributionUrl` | `http://atap-pki/pki/hhertz/issuing-r1-1.crl` |
| Settings | add the organization to `PkiOrganizations` in `HostSettings.IAC.Fragment.Pki.ps1` | |

Secrets Manager projects for PKI:

- `PKI-Root`: root passphrases, readable by **no** machine account;
- `PKI-Issuing`: issuing-CA passphrases, readable by the existing machine account
  `SvcInfraShared` (decided 2026-11-29; all three free-tier machine-account slots are already
  used, §2.3). The CRL publisher service account `SvcPkiPublisher` uses that token. The
  encrypted issuing-CA key files stay ACL-restricted to `SvcPkiPublisher`, so the passphrase
  alone is not enough to sign.
```

### 6.2 Phase 3 naming table (append row)

```markdown
| PKI passphrases | `PKI.RootCA.Passphrase.ATAPFoundation.B`, `PKI.IssuingCA.Passphrase.ATAPFoundation.A` |
```

### 6.3 §2.2 Projects table (append rows) and §2.3 machine accounts (diff)

```markdown
| `PKI-Root` | `PKI.RootCA.Passphrase.<Org>.R<n>` (custodian only) |
| `PKI-Issuing` | `PKI.IssuingCA.Passphrase.<Org>.R<n>-<m>` |
```

```diff
-| `SvcInfraShared` | `ProGet-Core`, `CI-Shared` (read) | `SvcProGet`, future Jenkins/Ansible agents |
+| `SvcInfraShared` | `ProGet-Core`, `CI-Shared`, `PKI-Issuing` (read) | `SvcProGet`, `SvcPkiPublisher`, future Jenkins/Ansible agents |
```

### 6.4 Root key backup (new subsection in Phase 5)

```markdown
Root keys are backed up so that no single loss is fatal and no single place holds both the key
ciphertext and every secret needed to open it. The chosen combination (PKI design §8.1, Bill's
decision) is recorded here with media IDs and locations only, never secrets.
```

## 7. README.PKI-TLS.md (DOC-8)

Path: `C:\Dropbox\whertzing\GitHub\ATAP.IAC-wt-27-Sprint-0017-work-items\Windows\AnsibleHostInventory\README.PKI-TLS.md`

### 7.1 "Trust-first rollout" (append)

```markdown
With the two-tier generation, "trust" means the root in `LocalMachine\Root` **and** the issuing
CA in `LocalMachine\CA`, plus the `atap-pki` alias resolving to the CRL delivery host. Validate
the CRL fetch from each host before any service presents a new leaf.
```

### 7.2 "Renewal and revocation" (replace the second paragraph)

```markdown
On compromise, revoke the certificate with `Revoke-PkiCertificate` against the issuing CA that
issued it, publish the new CRL with `Publish-PkiCertificateRevocationList` (served over plain
HTTP at `http://atap-pki/pki/<org>/…`), flush the URL cache on each host
(`certutil -urlcache crl delete`), replace the certificate and thumbprint, and confirm clients
reject the revoked chain before closing the incident. If an issuing-CA key is compromised,
revoke it on the root CRL in a ceremony and create a new issuing CA. If a root key is
compromised, create a new root generation and reissue everything.
```

### 7.3 New inventory schema note (append)

```markdown
Each organization inventory gains an `issuing_ca` block (`common_name`, `generation`,
`certificate_path`, `passphrase_secret_name`, `crl_url`, `aia_url`, `certificate_sha256`) and
the root block gains `generation` and `certificate_sha256`. `PKI-TLS-HHERTZ.example.yml` follows
the same schema for the household.
```

### 7.4 SvcAceOutpost-Provisioning-Runbook.md, line 427 (DOC-8)

Path: `C:\Dropbox\whertzing\GitHub\ATAP.IAC-wt-27-Sprint-0017-work-items\Windows\BitwardenCredentialProvisioning\SvcAceOutpost-Provisioning-Runbook.md`

```diff
-- **The service's own bootstrap certificate authority** in its `CurrentUser\My` store —
-  thumbprint `1E9AB6112B86E61262D81FF0B14769130B0098E0`, non-exportable key, created by
-  first-start bootstrap. Deleting the account profile destroys it. Confirm that is intended,
-  and re-verify the AISUPERVISOR-HYBRID-G01 SectionA2 trust-store invariant afterwards: it
-  must hold zero trust-store memberships either way.
+- **The interception certificate authority's key access.** The bootstrap CA
+  `1E9AB611…` in `CurrentUser\My` was retired and deleted 2026-11-29. The Production
+  interception CA is now in `LocalMachine\My` with a non-exportable key readable by
+  `SvcAceOutpost` only (`A4313383…` until PKI plan task M-6, then
+  `ATAP Foundation Interception CA R2-<HOST>`). Removing the account leaves a stale SID in that
+  key's ACL. Remove the ACL entry, then re-verify the AISUPERVISOR-HYBRID-G01 SectionA2
+  trust-store invariant.
```

## 8. Module documents (DOC-5, DOC-9)

### 8.1 `ATAP.Utilities.Security.PKI.PowerShell\ReleaseNotes.md`

Add a `0.1.6` section at the top and correct the 0.1.0 claim:

```diff
+## 0.1.6
+
+- Two-tier PKI with revocation: `PkiCaTemplate.cnf` (`v3_root` pathlen 1, `v3_issuing_ca`,
+  `v3_interception_ca`, `client_cert`, `email_cert`, CDP and AIA on every non-root profile,
+  `crl_ext`), `New-PkiCaConfiguration`, `Get-PkiDistributionUrl`,
+  `New-PkiSubordinateCACertificate`, `Revoke-PkiCertificate`,
+  `New-PkiCertificateRevocationList`, `Test-PkiCertificateRevocationList`,
+  `Publish-PkiCertificateRevocationList`, `Start-PkiCrlServer`, `Register-PkiCrlServer`,
+  `Unregister-PkiCrlServer`, `Register-PkiCrlPublisher`, `Get-PkiCrlHealth`,
+  `Uninstall-PkiTrustCertificate`.
+- `Install-PkiTrustCertificate` adds the `IntermediateCA` role.
+- `New-PkiWindowsCodeSigningCertificate` signs with a parameterized issuing CA in three stages;
+  default validity 730 days.
+- `New-SignedCertificate` adds Client Authentication and E-mail Protection profiles; Server
+  Authentication maximum 730 days.
...
-- Add OpenSSL CA, CSR, server-authentication, code-signing, data-encryption, and CRL profiles.
+- Add OpenSSL CA, CSR, server-authentication, code-signing, and data-encryption profiles.
+  (Corrected in 0.1.6: no CRL profile existed before 0.1.6.)
```

### 8.2 `ATAP.Utilities.Security.PKI.PowerShell\INDEX.md`

Add one row per new public function, using the INDEX's existing format, and change the count
from 22 to the new total.

### 8.3 `ATAP.Utilities.Security.Powershell\ReadMe.md` (line 44)

```diff
-> The umbrella preserves its original nineteen-name PKI compatibility surface. Import the child
-> directly for `New-PkiCertificatePfx`, `Install-PkiTrustCertificate`, and
-> `New-PkiWindowsCodeSigningCertificate`.
+> The umbrella re-exports every public command of `ATAP.Utilities.Security.PKI.PowerShell`
+> 0.1.6, including the two-tier CA, revocation and CRL-server commands; its contract test
+> asserts the full list.
```

(Change this only if B-18 makes the umbrella re-export every command. If it keeps the
nineteen-name surface, update the list of commands that need a direct child import instead.)

## 9. AceOutpostPkiCaConsolidation.md (DOC-10)

Path: `C:\Dropbox\whertzing\GitHub\_Planning-wt-44-Sprint-0017-work-items\InformationForTheFuture\Sprint0015\Task15.185\AceOutpostPkiCaConsolidation.md`

Insert at the top:

```markdown
> **Superseded in part, 2026-11-29 (Sprint 0017 PKI design).** The interception CA is no longer
> a self-signed ATAP-owned root. It is `ATAP Foundation Interception CA R2-<HOST>`, signed by
> `ATAP Foundation Root CA R2`, restricted to `serverAuth`. The CA certificate carries a CDP (the
> Foundation root CRL), so the interception CA can be revoked. Its 30-day site leaves also carry
> a CDP (Bill, D-8): the AIProxy service signs the interception CA's own CRL with its
> non-exportable key, and the CRL publisher forwards it to `http://atap-pki/`. The statement
> "no internal CRL/OCSP is published for this loopback-only slice" no longer applies.
```

## 10. Documents flagged [G] by the inventory (DOC-11)

These were found only by grep. Each needs a full read before any edit. The rule for all of them:

- replace the thumbprints `14BF4006`, `3B5E16C0`, `D4C19B22`, `1E9AB611` and `A4313383` with the
  new values, or make the text value-free ("the current Foundation signer, see the inventory");
- replace "ATAP Foundation Root CA 2026" with "ATAP Foundation Root CA R2 (via Issuing CA R2-1)"
  where the text describes the current chain;
- replace any statement that revocation is unsupported, or that a CDP is HTTPS, with a pointer
  to runbook §4.4;
- record "no change needed" for documents whose hits were noise (for example "AIA" matching
  "AIAdapter").

| Document | Expected change |
| --- | --- |
| `SolutionDocumentation\BuildMaster-Pipeline-Topology.md` | signing thumbprint references, if any |
| `SolutionDocumentation\Security Shift-Left.md` | revocation statement, if any |
| `SolutionDocumentation\CSharp-Packages-Build-Process.md`, `CSharp-Packages-Pack-and-Push.md`, `Building.md` | Authenticode root and signer pins |
| `SolutionDocumentation\Production-and-Tooling-Overview.md`, `architecture-overview.md` | add the CRL server to the infrastructure inventory |
| `SolutionDocumentation\Runbook-BuildMasterConfiguration.md`, `BuildMaster-Install-Runbook.md`, `ProGet-Install-Runbook.md` | TLS leaf issuance from the issuing CA; chain includes the intermediate |
| `SolutionDocumentation\PowerShell-Modules-Pack-and-Publish.md` | signer thumbprint |
| `SolutionDocumentation\NewComputerSetupUsingAnsible.md` | mirror §5.1 (trust, alias, health task) |
| `SolutionDocumentation\DevEnvironment.md` | probably none |
| Ace `AceOutpost.Windows\INSTALLER-README.md` | Installer needs the CRL endpoint; fail-closed behaviour (design §6.5) |
| ATAP.IAC `Windows\BitwardenCredentialProvisioning\SvcAceOutpost-Provisioning-Runbook.md` | interception CA name and store (`CA`, not `Root`) |
