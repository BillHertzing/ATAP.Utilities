# PKI_With_CRL: L-5a restore rehearsal, steps for Bill (UTAT022)

Prepared 2026-12-01 by the PKI S chat. This proves each of the three root CA copies made at L-5 can be restored and used:
drive A (`CAONSITE`), drive B (`CAOFFSITE`) and the wrapped copy in Bitwarden. It was rehearsed on throwaway keys
for all three sources: all checks passed, and a wrong wrap passphrase and a wrong root passphrase were both caught.
Rehearsal evidence: `Rehearsal\L-5a\Evidence\`.

Run in one **elevated** PowerShell 7 window with your normal profile. Networking stays **on**, because the root
passphrases come from Secrets Manager (`Get-SecretATAP`). Nothing is changed on the drives or in Bitwarden.

```powershell
Set-Location -LiteralPath '<ATAP.Utilities sprint worktree>\src\ATAP.Utilities.Security.PKI.PowerShell\Documentation\PkiWithCrl\StepRecords\PKI_With_CRL-L5a-RestoreRehearsal'
```

## What each run checks

For the copy you name, the script restores it into a restricted working folder under
`C:\ProgramData\ATAP\PKI\Ceremony\`, then:

1. Checks every restored file against the L-5 manifest by SHA-256 (46 files).
2. For each of the three roots, it:
   - checks that the certificate thumbprint matches L-5;
   - decrypts the root key in memory with its passphrase from Secrets Manager, and checks that it matches the certificate;
   - verifies the root CRL and every certificate the root signed;
   - signs a throwaway certificate request and verifies the result.
3. Destroys the working folder. Key files are zero-overwritten first, and the short-lived passphrase files are zero-overwritten and deleted.

It ends with `RESTORE FROM <SOURCE>: ALL CHECKS PASSED`. Evidence goes to `Evidence\L-5a\` as a JSON and a log
file. They hold thumbprints and results only.

## 1. Drive A

Insert the `CAONSITE` drive and unlock it, so that it mounts as `F:`.

```powershell
.\Invoke-L5a-RestoreRehearsal.ps1 -Source DriveA
```

## 2. Drive B

Insert the `CAOFFSITE` drive and unlock it, so that it mounts as `H:`. Do this before it goes offsite.

```powershell
.\Invoke-L5a-RestoreRehearsal.ps1 -Source DriveB
```

## 3. The wrapped copy

From the Bitwarden item `PKI Root CA wrapped copy 2026-12-01`, download the attachment to your Downloads folder. Then run:

```powershell
.\Invoke-L5a-RestoreRehearsal.ps1 -Source Wrapped -ArchivePath "$env:USERPROFILE\Downloads\RootCA-Wrapped-2026-12-01.7z"
```

At the masked prompt, type the wrap passphrase **from the paper**. The log records the archive's SHA-256. It should
be `0E24FA3B08E353D7BE54F1C503BF454F317D5AD591A44E9BD2BA64EAA098D96F`. Afterwards, delete the downloaded copy:

```powershell
Remove-Item -LiteralPath "$env:USERPROFILE\Downloads\RootCA-Wrapped-2026-12-01.7z"
```

## 4. Put things away

Eject both drives. Drive A stays at home; drive B goes offsite. The envelope is not opened, except to read the wrap
passphrase for step 3. Re-seal it, then sign and date the new seal.

## 5. Tell the PKI S chat

Say L-5a is done. The chat checks the three evidence files and records the result, then prepares L-6.

## If a run fails

The working folder is destroyed even when a run fails, so it is safe to run again. Read the `FAILED` lines:

| Failure | Meaning |
| --- | --- |
| `Hash differs`, `Missing file` or `Unexpected file` | That copy is damaged. The other copies still stand. Tell the chat before you do anything else. |
| `key did not decrypt` | The passphrase in Secrets Manager no longer opens that root key. Check the paper line for that root against Secrets Manager. |
| 7-Zip exit 2 | Wrong wrap passphrase. Type it again from the paper. |
