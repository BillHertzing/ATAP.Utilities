# PKI_With_CRL: L-5 root ceremony, steps for Bill (UTAT022)

Prepared 2026-11-30 by the PKI S chat. Planned run: the morning of 2026-12-01. Rehearsed 2026-11-30 end to end on
throwaway keys: all checks passed. Rehearsal evidence: `Rehearsal\L-5\Evidence\`.

**You run every step yourself.** With networking off, the Claude chats cannot run (they need the network), so
nothing here depends on a chat. Use one **elevated** PowerShell 7 window with your normal profile, and keep it
open from step 1 to step 6.

## What the ceremony makes

| | Count | Where |
| --- | --- | --- |
| Root keys and certificates: Consulting Root CA R2, Foundation Root CA R2, HHERTZ Root CA R1 (ECDSA P-384, 15 years) | 3 | Drive A `F:\ATAP-PKI\<org>\<root>\` |
| Signed from the L-4 requests: 3 issuing CAs (5 years), the interception CA (1 year), 2 device CAs (2 years) | 6 | `C:\ProgramData\ATAP\PKI\Requests\issued\`, plus the issuing CA folders |
| Empty root CRLs (365 days) | 3 | Drive A, and `C:\ProgramData\ATAP\PKI\Ceremony\public\pki\` |
| Copy of drive A | 1 | Drive B `H:\ATAP-PKI\`, every file hash-checked |
| 7-Zip AES-256 wrapped copy | 1 | `C:\ProgramData\ATAP\PKI\Ceremony\RootCA-Wrapped-<date>.7z`, for a Bitwarden attachment |
| Paper: 3 root passphrases, the wrap passphrase, 2 BitLocker recovery keys | 1 sheet | the envelope |

Drive A is `F:` (label `CAONSITE`, stays at home). Drive B is `H:` (label `CAOFFSITE`, goes offsite). The scripts
check the labels and stop if they differ.

The scripts are in this folder:
`<ATAP.Utilities sprint worktree>\src\ATAP.Utilities.Security.PKI.PowerShell\Documentation\PkiWithCrl\StepRecords\PKI_With_CRL-L5-RootCeremony\`

```powershell
Set-Location -LiteralPath '<ATAP.Utilities sprint worktree>\src\ATAP.Utilities.Security.PKI.PowerShell\Documentation\PkiWithCrl\StepRecords\PKI_With_CRL-L5-RootCeremony'
```

## While still online

### 1. Preflight (read-only)

```powershell
.\Invoke-L5-1-Preflight.ps1
```

Expect `PREFLIGHT: OK`: elevated, PKI 0.1.6, OpenSSL, 7-Zip, both drives BitLocker-unlocked with the right labels,
`F:\ATAP-PKI` and `H:\ATAP-PKI` empty, all six CSRs unchanged since L-4, three pending Windows requests.

### 2. Stage the passphrases

```powershell
.\Invoke-L5-2-StageSecrets.ps1
```

This copies `PKI.RootCA.Passphrase.ATAPConsulting.B`, `.ATAPFoundation.B` and `.HHERTZ.A` from Secrets Manager
into restricted files in `C:\ProgramData\ATAP\PKI\Ceremony\secrets\` (Administrators and SYSTEM only), and makes a
random 32-character wrap passphrase there. Nothing is shown. Expect four files listed, 48, 48, 48 and 32 bytes.
Step 6 zero-overwrites and deletes them.

### 3. Turn networking off

Turn off every network adapter (Ethernet and Wi-Fi), for example in Settings, or:

```powershell
Get-NetAdapter -Physical | Where-Object Status -eq 'Up' | Disable-NetAdapter -Confirm:$false
Get-NetAdapter -Physical | Select-Object Name, Status
```

Every adapter should show `Disabled` (or `Disconnected`). Step 4 refuses to start while one is `Up`.

## Offline

### 4. The ceremony

```powershell
.\Invoke-L5-3-RootCeremony.ps1
```

It takes about a minute. It ends with a table of the nine certificates and `ALL CHECKS PASSED`. The checks:

- each root has pathlen 1 and no CDP; each signed CA has pathlen 0 and the root's CDP, and `openssl verify` passes;
- the interception CA has the excluded names; the device CAs carry only clientAuth;
- every root CRL is empty; every root key is encrypted PEM; no CA `secrets\` folder holds a file;
- every file on drive B matches drive A by SHA-256.

Evidence goes to `Evidence\L-5\` (certificate text, a JSON summary with thumbprints and file hashes, and a log).

**If it stops or reports a failure:** nothing is trusted anywhere yet, so start the ceremony again. Run this, then
step 4 again. Do not delete anything else.

```powershell
Remove-Item -LiteralPath 'F:\ATAP-PKI', 'H:\ATAP-PKI', 'C:\ProgramData\ATAP\PKI\Requests\issued', 'C:\ProgramData\ATAP\PKI\Ceremony\public' -Recurse -Force -ErrorAction SilentlyContinue
Remove-Item -LiteralPath 'C:\ProgramData\ATAP\PKI\CA\consulting\issuing-r2-1\issuing-r2-1.crt', 'C:\ProgramData\ATAP\PKI\CA\foundation\issuing-r2-1\issuing-r2-1.crt', 'C:\ProgramData\ATAP\PKI\CA\hhertz\issuing-r1-1\issuing-r1-1.crt' -ErrorAction SilentlyContinue
```

### 5. Paper and the wrapped copy

```powershell
.\Invoke-L5-4-PaperAndWrap.ps1
```

1. It shows six secrets **one at a time**: the three root passphrases, the wrap passphrase and the two BitLocker
   recovery keys, each with the label to write beside it. Write each on the sheet, check it, press Enter; the screen
   clears before the next.
2. 7-Zip then asks for a password. **Type the wrap passphrase from the paper**, then again to confirm.
3. 7-Zip tests the archive and asks once more. Type it from the paper again. If the test fails, the paper copy is
   wrong: check it against the screen and re-run with `.\Invoke-L5-4-PaperAndWrap.ps1 -SkipPaper` after deleting
   the `.7z`.

The wrap passphrase goes **only** on paper, never into Bitwarden.

### 6. Destroy the staged passphrases

```powershell
.\Invoke-L5-5-Cleanup.ps1
```

Expect `0 item(s) left after removing 4 file(s)`. Then close this PowerShell window.

### 7. Put the drives away

Eject both drives in Explorer (or `Safely Remove`). Seal the envelope; sign and date across the flap. Drive A stays
at home; drive B goes offsite; the envelope is kept apart from drive B.

## Back online

### 8. Networking on, and the Bitwarden copy

```powershell
Get-NetAdapter -Physical | Enable-NetAdapter -Confirm:$false
```

In your Bitwarden Password Manager, create an item named `PKI Root CA wrapped copy <date>` and attach
`C:\ProgramData\ATAP\PKI\Ceremony\RootCA-Wrapped-<date>.7z`. Then delete the local `.7z`:

```powershell
Remove-Item -LiteralPath 'C:\ProgramData\ATAP\PKI\Ceremony\RootCA-Wrapped-*.7z'
```

### 9. Tell the PKI S chat

Say the ceremony is done. The chat then checks `Evidence\L-5\`, records thumbprints in the plan and the handoff,
and prepares L-5a (the restore rehearsal from each copy) and L-6 (accepting the three Windows CA certificates).

## Notes

- **Drive letters.** Each root's `ca.cnf` holds absolute paths under `F:\ATAP-PKI`. At every later ceremony, mount
  the drive you work from as `F:`, or re-render the `ca.cnf`.
- **Name order.** The signed CA certificates list the name parts in the order CN, O, C, OU (the CA template's
  `policy_loose` order), not the order in the requests. This is cosmetic: Windows and OpenSSL match names
  part by part and keys by identifier [A].
- **Module bug found in rehearsal.** In the installed PKI 0.1.6, `New-PkiCaConfiguration` looks for its template
  one folder above the module. The ceremony script passes `-TemplatePath` explicitly, so the run is unaffected. A
  fix belongs in PKI 0.1.7.
- **Excluded names in the interception CA:** `utat01`, `utat022`, `atap-pki`, `localhost`, `.lan`, `.home.arpa`,
  plus the private and loopback IP ranges (design D-6 option C).
