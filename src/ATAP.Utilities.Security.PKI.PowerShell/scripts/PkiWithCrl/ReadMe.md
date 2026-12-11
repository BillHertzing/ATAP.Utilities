# PKI with revocation (CRL): step scripts

Operator scripts and runbooks for the Sprint 0017 PKI rollout on UTAT022, one folder per plan row (see
[`../../Documentation/PkiWithCrl/Implementation-Plan.md`](../../Documentation/PkiWithCrl/Implementation-Plan.md)).
They were moved here from `D:\ATAPArtifacts\AgentWork\Sprint0017\UTAT022\PkiDesign-20261129\Scripts\`.

These are not module functions: the module does not load them, and they are not part of its exported surface.

- They are run records for specific operations. Most write evidence to a hard-coded ATAPArtifacts root
  (`D:\ATAPArtifacts\AgentWork\Sprint0017\UTAT022\PkiDesign-20261129\Evidence\...`), and the L-5 scripts also use a
  rehearsal folder there. That root is left unchanged so the scripts match the evidence they produced. To re-run one,
  change its evidence root first.
- Run them from an elevated PowerShell 7 with the normal profile, as `pwsh -NonInteractive -File <script>`, and only
  on Bill's go for that step.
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
