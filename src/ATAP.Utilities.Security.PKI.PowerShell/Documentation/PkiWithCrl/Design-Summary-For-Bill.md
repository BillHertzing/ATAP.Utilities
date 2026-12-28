# PKI with revocation: one-page summary for Bill (revision 2)

2026-11-29, Senior Developer (S), UTAT022. Design only: nothing was created, changed, started or
committed. Revision 2 adds your decisions of 2026-11-29 and the analysis you asked for. Before
any implementation, the implementing chat asks you to confirm.

## Files

Originally in `D:\ATAPArtifacts\AgentWork\Sprint0017\UTAT022\PkiDesign-20261129\`; the design documents now live in this folder (`Documentation\PkiWithCrl\`). `Clear-PkiCrlCache` was later implemented as `public\Clear-PkiCrlCache.ps1`:

- `PKI-Design.md`
- `Implementation-Plan.md`
- `Proposed-Document-Changes.md`
- `Clear-PkiCrlCache.ps1` (proposed CRL cache flush function; parsed, not run)

## Decided (recorded in the design)

- **D-11:** all three issuing CAs (Foundation, Consulting, HHERTZ) issue code signing. New signers:
  - Foundation: UTAT022 and the UTAT01 release signer;
  - Consulting: replaces `6CE7DF50`;
  - HHERTZ: on the household hosts you name.
- **D-16 (b):** `SvcInfraShared` reads a new `PKI-Issuing` project. The key files stay
  ACL-restricted, so a passphrase alone signs nothing.
- **D-10:** TLS leaves 730 days; the module's 397-day cap is raised.
- **D-8:** interception leaves carry a CDP. The **AIProxy service itself signs the interception
  CA's CRL**, the only process that can use that non-exportable key.
  - It signs with .NET's CRL builder: at start, daily, and when an admin revocation file changes.
  - It writes to a service-owned outbox. The CRL publisher verifies the signature against the
    pinned interception CA, then forwards the CRL to `atap-pki`.
  - The service never gets write access to the shared CRL folder.
- **Installer:** your option 2 is in place for the old root. New chains fall outside it. Task
  M-9a removes it once every Foundation package in use is re-signed and nothing pins the old
  root.

## Analysis you asked for (open)

- **CRL cadence (D-1).**
  - Daily signing does **not** speed up revocation. A Windows host keeps using its cached CRL
    until that CRL's nextUpdate. Latency comes from the validity period and from flushing.
  - Alternative B, which I recommend: sign on every revocation, plus a scheduled re-sign when 7
    days have passed. It is still checked daily, so a broken publisher shows within a day.
  - Validity is a setting: 30 days issuing, 7 interception, 365 root.
  - Worst case without a flush: up to the cached CRL's remaining life (30, 7 or 365 days).
  - With `Clear-PkiCrlCache`: on the next chain build, on UTAT022 and UTAT01.
  - Node and Electron clients never check revocation.
- **Root key backup (D-12).** The rule: no single place holds both the key ciphertext and every
  secret needed to open it. Recommended:
  - drive A on site and drive B offsite;
  - root passphrases in a custodian-only `PKI-Root` Secrets Manager project;
  - a wrapped copy as a Bitwarden Password Manager attachment, its wrap passphrase only on paper;
  - a paper escrow envelope with the passphrases and BitLocker recovery keys;
  - a yearly restore test from each copy.
  Any one copy restores the root; no single theft is enough.
- **Interception CA trust (D-6).**
  - The interception CA chains to Foundation Root R2, which every host trusts machine-wide. So
    process-scoped PEM bundles do not narrow trust unless the interception CA has its own root
    kept out of the machine store.
  - The Electron desktop apps probably need machine trust, so process-only trust (option B2)
    probably cannot work for them. Test T-18 checks each client.
  - Recommended option C: no permitted-domain list; `excludedSubtrees` for ATAP host names and
    private IP ranges, so it can never impersonate ProGet, BuildMaster or LAN services. Plus a
    non-exportable key, a 1-year CA, the proxy route policy, and revocation on the root CRL.

## Still open

D-1, D-5, D-6, D-7, D-9, D-12, D-13, D-14 and D-15 (Design §14).
