# PKI with revocation (CRL): design record

Design documents for the two-tier PKI with certificate revocation (Sprint 0017). They were written in the
"PKI design with revocation (S)" chat and moved here from
`D:\ATAPArtifacts\AgentWork\Sprint0017\UTAT022\PkiDesign-20261129\` on Bill's decision. The originals and all
run evidence stay in that ATAPArtifacts folder.

| File | Contents |
| --- | --- |
| [PKI-Design.md](PKI-Design.md) | The design: hierarchy, keys, CRL distribution and publication, decisions D-1 onward |
| [Implementation-Plan.md](Implementation-Plan.md) | Plan rows (L-, S-, T-, R-, V- steps) with gates and acceptance |
| [Proposed-Document-Changes.md](Proposed-Document-Changes.md) | Changes proposed to existing documentation |
| [L-3-Runbook.md](L-3-Runbook.md) | Service accounts and Secrets Manager runbook (L-3) |
| [R-PKI-1-Device-Issuing-CA-Assessment.md](R-PKI-1-Device-Issuing-CA-Assessment.md) | Device issuing CA assessment |
| [PKI-Q1to4-Device-Issuance-Answers-2026-12-01.md](PKI-Q1to4-Device-Issuance-Answers-2026-12-01.md) | Answers on device certificate issuance |
| [Design-Summary-For-Bill.md](Design-Summary-For-Bill.md) | One-page summary of the decisions |

The step records (scripts and runbooks) that carried out the plan rows are in [`StepRecords/`](StepRecords/ReadMe.md).
The repeatable L-5a, L-7 and L-8 steps are module functions; see [CRL operations](../../ReadMe.md#crl-operations-0111).
No secret, key or passphrase is part of these documents.
