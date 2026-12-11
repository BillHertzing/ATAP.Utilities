# L-8: CRL server on the delivery host (UTAT022)

Plan row L-8: `Register-PkiCrlServer`; place the root and issuing CRLs and certificates in the publication folder;
reboot test. Acceptance: after a reboot, with no one logged on, `GET http://localhost/pki/...` returns every file.

Script: `Invoke-L8-CrlServer.ps1` in this folder. Run it from an elevated PowerShell 7 with the normal profile.

## What the live run does

1. Checks the six CRL and certificate pairs in `C:\ProgramData\ATAP\PKI\Ceremony\public\pki\<org>\` first:
   - each certificate chains to its root (`openssl verify -x509_strict`);
   - each issuing pair equals the copy in its CA folder;
   - each CRL is DER, valid, signed by its CA, not within 7 days of nextUpdate, and `openssl crl -CAfile` reports
     verify OK.
2. `Register-PkiCrlServer`, which creates:
   - the event source `ATAP.PKI` in the Application log;
   - the publication folder `C:\ProgramData\ATAP\PKI\Publish` (setting `Pki.CrlPublishPath`), with read for
     `UTAT022\SvcPkiCrlServer`;
   - the http.sys reservation `http://+:80/pki/` for that account;
   - the firewall rule `ATAP PKI CRL Server (TCP-In)`: TCP 80 inbound, Private profile, LocalSubnet only;
   - the startup task `\ATAP\PKI\CrlServer` as `SvcPkiCrlServer` (batch logon, password read by SecretName
     `SvcPkiCrlServer.utat022` only at registration), restarting every minute on failure, no time limit.
3. Publishes the six pairs with `Publish-PkiCertificateRevocationList -IncludeCaCertificate`. That re-checks each
   CRL against its CA, writes atomically, checks the hash, and writes the certificate as DER at its AIA path.
4. Starts the task and checks over `http://localhost/pki/`:
   - all 12 files return 200 with the exact published bytes and the right content type;
   - HEAD gives 200; POST gives 405;
   - `..`, an unknown organization, an unknown extension, a missing file and a directory give 404.

Command (needs Bill's go):

```powershell
pwsh -NonInteractive -File '<ATAP.Utilities sprint worktree>\src\ATAP.Utilities.Security.PKI.PowerShell\Documentation\PkiWithCrl\StepRecords\PKI_With_CRL-L8-CrlServer\Invoke-L8-CrlServer.ps1'
```

Expected last line: `L-8 LIVE: ALL CHECKS PASSED`. Evidence: `Evidence\L-8\L-8-Live-<stamp>.json` and `.log`.

## Reboot test (Bill)

1. Reboot UTAT022, and wait a couple of minutes at the logon screen before logging on.
2. Then run the read-only check:

```powershell
pwsh -NonInteractive -File '<ATAP.Utilities sprint worktree>\src\ATAP.Utilities.Security.PKI.PowerShell\Documentation\PkiWithCrl\StepRecords\PKI_With_CRL-L8-CrlServer\Invoke-L8-CrlServer.ps1' -AfterReboot
```

It passes only if the server's start event (ATAP.PKI 4110) is earlier than the first interactive logon after the
boot, the task is running, and all 12 files and the negative cases check out.

## Already run (by the S chat, 2026-12-01)

- `-CheckOnly`: all six pairs pass; `Register-PkiCrlServer -WhatIf` shows the five items above as WouldCreate. Nothing
  changed.
- `-Rehearsal`: published into a throwaway folder and served on localhost at a free port. All 12 files matched, the
  negative cases gave the expected codes, and a file replaced on disk was served without a restart. The folder was
  removed, and the live event source, folder, task and firewall rule still do not exist.

## Not proven until the live run

- The rehearsal server ran as Bill, not as `SvcPkiCrlServer`. The live run is the first proof that the task's account
  loads the machine profile (`C:\Program Files\PowerShell\7\profile.ps1`, which sets the Pki settings) and can listen
  through the reservation.

## If it fails

- Every item of `Register-PkiCrlServer` is idempotent: fix the cause and re-run the same command.
- Publishing a file that is already there with the same bytes reports Unchanged.
- If the task starts but the server does not answer, look at the ATAP.PKI 4112 event and the task history.
- To take the server off completely: `Unregister-PkiCrlServer`.
- Nothing depends on the server until L-9 and S-1, so a failure here has no effect on other hosts.

## Notes for later steps

- Port exclusions: Windows reserves TCP 50000-50159 on UTAT022. That covers the plan's T-8 test range 50020-50099,
  so `Start-PkiCrlServer` cannot listen there. The rehearsal uses 50160-50259. The module's T-8 test range should move
  (follow-up for the PKI module).
- Not published at L-8: the device CA certificates and the interception CA certificate (still in the staging folder).
  The interception CRL path is L-6a; the device CRLs come from AceCommander (R-PKI-1).
- L-11: `SvcPkiPublisher` also needs write on `C:\ProgramData\ATAP\PKI\Publish\pki\<org>\`, as well as on the CA files.
- The issuing CRLs expire 2027-01-01 ~01:28Z.
