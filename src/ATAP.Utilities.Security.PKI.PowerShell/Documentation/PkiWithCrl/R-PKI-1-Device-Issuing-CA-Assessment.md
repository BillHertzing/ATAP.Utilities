# R-PKI-1: issuing CA for AceOutpost device client certificates (assessment)

Senior Developer (S), Sprint 0017, UTAT022, 2026-11-29. Draft 1. Design only; nothing built or run.
Answers request R-PKI-1 in `InstallerUpgrader-20261129\Edge-Enrolment-Design.md` §9 (Installer plan draft 8).

Tags: **[V]** checked in source or files today; **[A]** assumption or proposal; **[D]** needs Bill.

## 1. Recommendation in short

- **Yes, a separate CA, signed by the root in the same ceremony (L-5).** It is a new subordinate CA,
  `Device Issuing CA`, with pathlen 0 and an EKU upper bound of clientAuth only. Its key is online and held by
  AceCommander. It is not the existing issuing CA.
- **AceCommander signs device leaves in-process at activation**, with a non-exportable CNG key. This is the same
  pattern as AIProxy's interception CA (PKI-Design §6.3a).
- **Short leaves (30 days, renewed at day 20).** The CRL is also signed in-process, valid 7 days, re-signed daily and on
  every revocation, and forwarded by `CrlPublisher -ForwardFrom`. Ingest also checks the V6 row on every session, so a
  revocation takes effect immediately.

## 2. Why a separate CA rather than Foundation Issuing R2-1

| Point | Why |
| --- | --- |
| Custody differs | Issuing R2-1's key is passphrase-protected and used by a custodian or the publisher. A device CA must sign unattended, at any hour, whenever a person approves a claim. An unattended online signing key needs the smallest possible blast radius. |
| Blast radius | With an EKU limit of clientAuth only, a stolen device-CA key cannot mint a code-signing, server or S/MIME certificate. Foundation Issuing R2-1 can mint all of those. |
| Trust pinning | Ingest must accept **only** device certificates. Foundation Issuing R2-1 also issues `client_cert` leaves to people and hosts (PKI-Design §3.2 **[V]**). A dedicated CA lets ingest pin one CA thumbprint as its only client trust anchor, so no other ATAP clientAuth certificate can authenticate as a device. |
| pathlen | The root must sign it: same reasoning as D-7 (§3.3). An issuing CA with pathlen 1 would let an online key mint CAs. |

**Cheapest now.** The root is offline, so adding the device CA at L-5 costs one extra CSR at L-4 and one extra signature
at L-5. Adding it later means another offline ceremony, though one will come anyway: the root CRL must be re-signed
every 180 days or less (D-1).

## 3. Which root **[D]**

- **Option F, Foundation Root R2 (as the relay proposes).** It sits with the interception CA, the other AceOutpost
  service CA, which is Foundation.
- **Option C, Consulting Root R2.** AceOutpost's endpoint TLS leaves come from Consulting today, and M-4 keeps them
  there (PKI-Design §3.2 **[V]**).

Lean: whichever organization owns the Ace product. If Bill has no preference, use **F**, because it keeps both
AceOutpost service CAs under one root.

## 4. Profile (template work: small Phase B, needs a go)

CA certificate (`v3_device_ca`, new block in `PkiCaTemplate.cnf`):

- `basicConstraints = critical, CA:true, pathlen:0`
- `keyUsage = critical, keyCertSign, cRLSign`
- `extendedKeyUsage = clientAuth` (EKU upper bound, as `v3_issuing_ca` does today)
- CDP and AIA pointing to the **root's** CRL and certificate (from `Get-PkiDistributionUrl`, like the other
  subordinates)
- Validity **2 years** **[D]**. That falls between the interception CA (1 year) and the issuing CAs (5 years): the key
  is online and signs unattended, so it rolls more often. The roll is made at a routine root-CRL ceremony.
- Key: RSA-3072, CNG non-exportable, in `LocalMachine\My` on the AceCommander host, with read for the AceCommander
  account only. The CSR is made with `certreq -new`, as for the interception CA (L-4).

Device leaf (minted in C# by AceCommander, not by the PowerShell module):

- Subject `CN=<DeviceInstallationId>, OU=AceOutpost Device, O=<CA organization>`, plus SAN
  `URI:urn:ace:device:<DeviceInstallationId>`. No DNS names, and no person data.
- Key: the device's own ECDSA P-256 key, taken from the CSR after proof of possession. The device CA (RSA) signs the
  EC public key; mixed algorithms are standard.
- `basicConstraints = critical, CA:false`, `keyUsage = critical, digitalSignature`, `extendedKeyUsage = clientAuth`
- A CDP pointing to the device CA's own CRL, and an AIA pointing to the device CA certificate
- 30 days. Core renews from day 20 by signing a new CSR with the same key. An expired leaf cannot renew: the device
  re-activates instead.
- A random 128-bit serial; AceCommander checks it is unique in V6.

Module impact **[V: module source]**: one template block, `-CaProfile DeviceIssuingCA` in
`New-PkiSubordinateCACertificate`, settings for the new stem, and tests. The PKI module needs no ECDSA support, because
the module never handles device leaves. That finding (B-15 not needed) stands even though device leaves are EC.

## 5. Who signs, and custody

| Item | Proposal |
| --- | --- |
| Signer | AceCommander's enrolment service, in-process (.NET `CertificateRequest`), at `ActivateDevice` and at renewal |
| Key | Non-exportable CNG key on the AceCommander host. TPM-backed if the host has one; RSA-3072 is supported by TPM 2.0 **[A]**. No passphrase, so there is no SecretName and no Bitwarden dependency. |
| Account | The AceCommander service account (`SvcAceCommander` on UTAT022 **[A: runbook name; confirm the tier accounts]**) |
| One CA or several **[D]** | (a) One device CA per AceCommander host, shared by its tiers. Isolation comes from the V6 lookup: a certificate issued by the Experimental tier has no row in the Production tier's database, so Production ingest refuses it. That only holds if the tiers run under one account, or the key ACL lists each tier account. (b) A Production CA and a non-Production CA: two CSRs and two signatures at L-5, and a test tier can never mint a certificate that chains like Production. Lean: **(b)** if the tiers run under different accounts, otherwise (a). |
| Server farm later | The key moves to an HSM or a signing service in the farm. A new device CA is signed at the next root ceremony, and leaves migrate within 30 days through normal renewal. |

## 6. Revocation and the CRL cadence

- **The V6 `DeviceInstallationCertificate` table is the CA database.** Proposed columns for R-V6-8:
  - serial; SHA-256 thumbprint; `DeviceInstallationId`; issuer (the device CA thumbprint); notBefore and notAfter;
  - IssuedAtUtc (server time, G7); the issuing approver's or renewing device's identity;
  - RevokedAtUtc and reason. There is no ReplacedBySerial on the old row: the table is append-only (trigger 63512),
    so the successor is found from the new row's RenewedFrom link (`RenewedFromCertificateSha256`, unique from V6
    draft 12, with a read that returns a certificate's successor). Corrected 2026-12-01, Bill-approved.
- **Ingest decides from the row, not from the CRL.** At TLS session setup it checks the chain to the pinned device CA,
  then the row: present, not revoked, and the device is `Active`. Revoke, Retire and Replace take effect on the next
  session, with no CRL lag.
- **The CRL is still published**, for standards, for audit and for any other relying party:
  - AceCommander signs it in-process from the table, with .NET `CertificateRevocationListBuilder`;
  - it is valid 7 days, re-signed daily and on every revocation (lifetime amended to 30 days by Bill, 2026-12-12; see §8);
  - it lists only unexpired revoked serials, so with 30-day leaves it stays tiny;
  - it is written to a local folder and forwarded by `Publish-PkiCertificateRevocationList -ForwardFrom`, with a
    signature check and rollback protection. That is the same path as the interception CRL (§6.3a), already built in
    0.1.6 **[V]**.
- **Health:** add a `Get-PkiCrlHealth -AdditionalTarget` entry with `Kind = Interception`-like thresholds (warning 4
  days, critical 2). Today's Kind list may gain `Device`, or reuse `Interception` **[A]**.
- **Reachability:** the CDP uses the `atap-pki` alias, which resolves only on ATAP hosts. That is fine, because the
  relying party is ingest, on an ATAP host; edge devices never check their own certificate. A farm later publishes the
  device CRL at a reachable URL. Because leaves last only 30 days, a new CDP reaches every device within one renewal.
  The CA certificate's own CDP is the root CRL, compiled in at L-5.

## 7. Effect on the live order

| Step | Change |
| --- | --- |
| New B-19 (before L-4) | Template block, `-CaProfile DeviceIssuingCA`, settings stem, tests. PKI patch 0.1.7 (0.1.6 is committed and not yet released; Bill could instead fold it in before V-2, which changes the commit set) **[D]** |
| L-4 | One more CSR (two if 5(b)): `certreq -new` on the AceCommander host for the AceCommander account |
| L-5 | Sign one more subordinate (or two) with `v3_device_ca` |
| L-6 | Accept the device CA certificate as well, and set key read for the AceCommander account |
| L-10 | Distribute the device CA to the `CA` store on the hosts that run ingest. Ingest pins it; edge devices do not need it in their stores, but get it from AIA if a TLS stack asks. |
| Later (Ace repo, not PKI) | AceCommander signer, CRL builder, the V6 table and ingest pinning. Until they ship, D28's interim keeps the same-host path. Having the CA ready at L-5 takes the PKI off the critical path. |

If Bill does not decide D-17 to D-19 before the ceremony, run L-5 without the device CA. It is then signed at the next
root ceremony (within 180 days), and D28's interim covers the gap.

## 8. Decisions for Bill

**Decided by Bill, 2026-11-30, in the PKI chat:**
- D-17: yes, under **Foundation Root R2**.
- D-18: **Production and non-Production**, so two device CAs.
- D-19: accepted as recommended.
- D-20: **fold into 0.1.6**, so the 0.1.6 release waits for the device profile.

**As built (reconciled 2026-12-12):** the two live device CAs are **ATAP Consulting Device Issuing CA
R2-Production** (`F9732FF9…`) and **R2-NonProduction** (`646E587E…`), issued 2026-12-03 under **ATAP
Consulting Root R2**, not Foundation Root R2. The Foundation device CAs were never installed. Their
live CRLs carry 30-day validity, not the 7 days of D-19.

**Amended by Bill, 2026-12-12:** D-17's root is **Consulting Root R2**, and D-19's device CRL lifetime is
**30 days**. See the D-17/D-19 note in `PKI-Design.md` §14.

| ID | Decision | Recommendation |
| --- | --- | --- |
| D-17 | Add a device issuing CA, signed in this ceremony, and under which root | Yes, at L-5. Root: F, unless Ace belongs to Consulting |
| D-18 | One device CA per AceCommander host, or Production and non-Production | (b) if the tiers run under different accounts, otherwise (a) |
| D-19 | Lifetimes | CA 2 years; leaf 30 days, renewed from day 20; CRL 7 days, re-signed daily and on revocation |
| D-20 | Ship the profile as PKI 0.1.7, or fold it into 0.1.6 before V-2 | 0.1.7, so the committed and tested 0.1.6 releases now and the ceremony waits only for 0.1.7 |
