# PKI_With_CRL: L-6 accept and key read, steps for Bill (UTAT022)

Prepared 2026-12-01 by the PKI S chat. This step installs the three Windows-held CA certificates signed at L-5 and
lets their services use the keys.

| Certificate | Thumbprint | Key read for |
| --- | --- | --- |
| ATAP Foundation Interception CA R2-UTAT022 | `4DE54C86…` | `SvcAceOutpost` |
| ATAP Foundation Device Issuing CA R2-Production | `2DE5287E…` | `SvcAceCommander` |
| ATAP Foundation Device Issuing CA R2-NonProduction | `5632D5A2…` | local group `AceCommanderNonProductionDeviceCA`, new and empty |

## What changes

- Each certificate is paired with its pending L-4 key and moves from `LocalMachine\REQUEST` to `LocalMachine\My`.
- The local group `AceCommanderNonProductionDeviceCA` is created with no members. The four non-Production tier
  accounts join it later, once they exist.
- Each key file gets one **Read** entry. Administrators and SYSTEM keep their existing access.

Nothing else changes. No trust store is touched: the new roots go into machine trust at L-10. Services keep running,
and nothing uses these CAs until their configuration is updated later.

The keys stay non-exportable. The script checks this by asking Windows to export each key and expecting a refusal.

## Checked already [V]

- Check-only run, 2026-12-01: the three certificates match L-5 and each pairs with a pending request. Each chains
  to Foundation Root R2 (`0A67AE1F…`).
  Evidence: `Evidence\L-6\L-6-CheckOnly-*.txt`.
- The accept and key-read method was rehearsed on a throwaway key with the same settings as L-4. The certificate
  was accepted with the root untrusted, the request left REQUEST, export was refused and the Read entry was added.
  The throwaway certificate and key were then deleted.

## Run

In an **elevated** PowerShell 7 window with your normal profile:

```powershell
& '<ATAP.Utilities sprint worktree>\src\ATAP.Utilities.Security.PKI.PowerShell\Documentation\PkiWithCrl\StepRecords\PKI_With_CRL-L6-AcceptAndKeyRead\Invoke-L6-AcceptAndKeyRead.ps1'
```

Expect one line per certificate with `export policy None; export refused True`, then `L-6: ALL CHECKS PASSED`.
Evidence goes to `Evidence\L-6\` (a JSON and a log: thumbprints, key names, ACLs and export policy).

If it stops partway, run it again. Certificates already accepted are skipped, and adding the same Read entry twice
changes nothing.

Then tell the PKI S chat that L-6 is done.
