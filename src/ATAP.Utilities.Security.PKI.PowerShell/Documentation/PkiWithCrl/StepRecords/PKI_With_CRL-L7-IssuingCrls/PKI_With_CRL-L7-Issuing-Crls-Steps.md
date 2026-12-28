# L-7: first issuing CRLs (UTAT022)

Plan row L-7: generate the first (empty) CRL for each issuing CA with `New-PkiCertificateRevocationList`. Acceptance:
T-6-style checks pass on the real CRLs.

## What it does, for each issuing CA

The three issuing CAs are Consulting `issuing-r2-1`, Foundation `issuing-r2-1` and HHERTZ `issuing-r1-1`, all in
`C:\ProgramData\ATAP\PKI\CA`.

1. Checks before any change:
   - the certificate and the encrypted key are present;
   - the certificate matches the public copy;
   - the certificate chains to its root with `openssl verify -x509_strict`;
   - the key decrypts in memory and matches the certificate.
2. Renders `ca.cnf` with `New-PkiCaConfiguration -Role Issuing`. This creates `index.txt`, `serial`, `crlnumber`
   (starts at 1000), `newcerts\` and `secrets\`. Leaves this CA signs later get:
   - CDP `http://atap-pki/pki/<org>/<stem>.crl`;
   - AIA `http://atap-pki/pki/<org>/<stem>.crt`.
3. Signs a 30-day CRL (setting `Pki.IssuingCrlValidityDays`) with `New-PkiCertificateRevocationList`, and checks it:
   - it is DER;
   - the signature is valid;
   - the issuer and the AKI match the CA;
   - it is empty;
   - nextUpdate is 30 days on;
   - `openssl crl -CAfile` reports verify OK.
4. Copies the CRL to the publication staging folder `C:\ProgramData\ATAP\PKI\Ceremony\public\pki\<org>\`, beside the
   root CRLs and certificates. L-8 publishes from there.

It refuses any CA that already has a `ca.cnf` or a CRL: L-7 makes the first CRL only.

Secrets:
- Each passphrase (`PKI.IssuingCA.Passphrase.<Org>.A`) is read by SecretName into a transient, ACL-restricted file,
  used for `openssl -passin`, and deleted.
- No key is decrypted to disk, and no value is printed.

The device CAs and the interception CA are not part of L-7. The device CRLs come from AceCommander (R-PKI-1); the
interception CRL is L-6a.

## Already run (by the S chat, 2026-12-01)

- `-CheckOnly`: all three passed; nothing is written.
- `-Rehearsal`: the full flow on copies in a restricted throwaway folder. All three passed: CRL number 1000, 0
  revoked, nextUpdate 2027-01-01, openssl verify OK. The folder was zero-overwritten and removed, and the live CA
  folders are unchanged.
- Evidence: `Evidence\L-7\L-7-CheckOnly-*.json` and `Evidence\L-7\L-7-Rehearsal-*.json`.

## The live run (needs Bill's go)

From an elevated PowerShell 7 with the normal profile:

```powershell
pwsh -NonInteractive -File '<ATAP.Utilities sprint worktree>\src\ATAP.Utilities.Security.PKI.PowerShell\Documentation\PkiWithCrl\StepRecords\PKI_With_CRL-L7-IssuingCrls\Invoke-L7-IssuingCrls.ps1'
```

Expected last line: `L-7 LIVE: ALL CHECKS PASSED`. Evidence: `Evidence\L-7\L-7-Live-<stamp>.json` and `.log`.

## If it fails

The run stops per CA; the other CAs still run.

A CRL that fails its checks is never left in place, because `New-PkiCertificateRevocationList` installs it only after
the checks pass. A CA left with a `ca.cnf` but no CRL is refused on re-run. To retry it:
1. Look at the log.
2. Move that CA's `ca.cnf`, `index.txt`, `serial`, `crlnumber`, `newcerts\` and `secrets\` aside.
3. Re-run.

The key and the certificate are never changed.

## Notes for later steps

- The CA folders inherit read for `SvcPkiPublisher`. The scheduled publisher (L-11) also needs write on `index.txt`,
  `crlnumber` and `crl\`. `Register-PkiCrlPublisher` sets no file ACL (checked in source 0.1.7), so L-11 must add
  that grant as its own step.
- These CRLs expire 30 days after signing, so L-8 to L-11 must be done, or the CRLs re-signed, before then.
