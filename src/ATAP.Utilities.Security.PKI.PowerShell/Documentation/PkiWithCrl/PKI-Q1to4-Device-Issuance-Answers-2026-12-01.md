# Q-PKI-1 to 4: device certificate issuance, PKI answers (2026-12-01)

Answers by the PKI S chat to the `[PKI-later]` questions in
`D:\ATAPArtifacts\AgentWork\Sprint0017\BoltOnUpload-20261129\Device-API-Design.md`. They are checked against
`R-PKI-1-Device-Issuing-CA-Assessment.md`:

- the device leaf: §3, lines 56 to 66;
- revocation: §6;
- D-17 to D-20.

They are also checked against the L-6 key custody: the Production and NonProduction device CA keys are
non-exportable, in `LocalMachine\My` on UTAT022.

These began as recommendations [A], and nothing here has been tested. Bill's decisions are marked **Decide**.

**Decided by Bill, 2026-12-01:** all four answers are accepted as written, with **N = 90 days** for Q-PKI-3.

## Q-PKI-1: first leaf from the registered SPKI, with no CSR

**Answer: yes.** R-PKI-1 §3 says "taken from the CSR after proof of possession". The rule is about proof of
possession of the device's own key, not about the CSR format. A registration signature by the installation key over a
server-issued nonce proves possession at least as well as a CSR's self-signature. A CSR signature has no freshness,
while a fresh nonce does.

Conditions AceCommander must meet:

- The nonce is server-generated, single-use and short-lived.
- The signature covers the installation ID as well as the nonce.
- The SPKI is ECDSA P-256 and a valid point. It is the same SPKI that later renewal CSRs must match (63568).
- AceCommander sets the subject and SAN itself (R-PKI-1 §3).

Follow-up: change R-PKI-1 §3 line 60 to "taken from the CSR, or from the registered installation key, after proof of
possession".

**Decide:** confirm.

## Q-PKI-2: on renewal, revoke the old leaf as Superseded, or let it expire

**Answer: let it expire.**

- Ingest decides from the V6 row, not from the CRL (R-PKI-1 §6). So a Superseded entry protects nothing.
- The old leaf has at most 10 days left, and it carries the same key.
- Revoking would add a CRL signing step to every renewal, and a way for a renewal to half-fail.
- The successor is found from the new row's RenewedFrom link: `RenewedFromCertificateSha256`, unique from V6
  draft 12, so each certificate is renewed at most once, with a read that returns a certificate's successor.
  The old row is not updated, because `DeviceInstallationCertificate` is append-only (trigger 63512).
  Corrected 2026-12-01 (Bill-approved wording change; the decision is unchanged).

Suspected key compromise is not a renewal. It is a revocation for KeyCompromise, and the installation then never
re-issues (G14 table, first row).

**Decide:** confirm.

## Q-PKI-3: re-issue from the registered SPKI after expiry, and N

**Answer: acceptable.** Pickup proves possession with the installation key. That is the same key a renewal CSR would
prove, so the assurance matches Q-PKI-1. R-PKI-1 §3 already says an expired leaf re-activates rather than renews.

Conditions:

- Never after a KeyCompromise revocation.
- Only for an installation that is Enrolled, Active or AwaitingReactivation.
- Rate-limited (§1.4).

N bounds the window in which a key copied from a long-offline device could still get a fresh certificate without a
person approving it. Past N, an organization owner or administrator approves the re-issue (G15).

V6 enforces these rules in the database (draft 12):

- no certificate after a KeyCompromise revocation;
- Enrolled, Active or AwaitingReactivation installations only;
- past 90 days, a person must be recorded as the approver;
- a new disposition, `Reissued`.

N = 90 is fixed in the database.

**Decide: N.** Recommendation 90 days, about three missed renewal cycles. Shorter (30) means more manual approvals for
devices that are only switched off for a while. Longer (180) widens the unattended window.

## Q-PKI-4: a CRL entry for an expired certificate

**Answer: no.**

- Expiry needs no revocation.
- The device CRL lists only unexpired revoked serials (R-PKI-1 §6).
- Path validation already refuses an expired leaf.
- RFC 5280 lets a CA drop entries once they expire.

**Decide:** confirm.
