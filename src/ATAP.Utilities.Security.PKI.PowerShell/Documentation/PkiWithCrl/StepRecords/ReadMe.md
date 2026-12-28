# PKI with revocation (CRL): step records

**These are historical, one-time ceremony records, not module code.** Each folder holds the script and runbook that
carried out one plan row of the Sprint 0017 PKI rollout on UTAT022 (see
[`../Implementation-Plan.md`](../Implementation-Plan.md)). They were moved here from
`D:\ATAPArtifacts\AgentWork\Sprint0017\UTAT022\PkiDesign-20261129\Scripts\`, where the originals and all run
evidence remain.

- The module does not load, export, test or package them. They are kept as a record of exactly what was run.
- Most write evidence to a hard-coded ATAPArtifacts root
  (`D:\ATAPArtifacts\AgentWork\Sprint0017\UTAT022\PkiDesign-20261129\Evidence\...`), and the L-5 scripts also use a
  rehearsal folder there. That root is left unchanged so each record matches the evidence it produced.
- The reusable L-5a, L-7 and L-8 steps are now module functions (0.1.11); see
  [CRL operations](../../../ReadMe.md#crl-operations-0111). Use those for repeat runs. Re-running a record itself
  means changing its evidence root first, from an elevated PowerShell 7 with the normal profile, and only on Bill's go
  for that step.
- They contain no secrets. Passphrases are read by SecretName through `Get-SecretATAP` and passed only through
  short-lived, ACL-restricted files.

| Folder | Plan row |
| --- | --- |
| `PKI_With_CRL-RootCA-Backup` | Root CA backup and restore rehearsal |
| `PKI_With_CRL-ServiceAccounts` | L-3 service accounts (manual steps) |
| `PKI_With_CRL-L4-CertificateRequests` | L-4 folders and certificate requests |
| `PKI_With_CRL-L5-RootCeremony` | L-5 root ceremony |
| `PKI_With_CRL-L5a-RestoreRehearsal` | L-5a restore rehearsal |
| `PKI_With_CRL-L6-AcceptAndKeyRead` | L-6 accept issuing certificates, key read check |
| `PKI_With_CRL-L7-IssuingCrls` | L-7 first issuing CRLs |
| `PKI_With_CRL-L8-CrlServer` | L-8 CRL server on the delivery host |
