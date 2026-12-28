# ATAP Root CA — Backup, Restore, Revocation, and Renewal Runbook

**Sprint 0014, Stream E, Task 14.42.**
Covers both independent roots: `ATAP Foundation` and `ATAP Consulting`.

This runbook is the operational half of Task 14.42. The architecture and
ownership decisions live in `Security-PowerShell-Module-Architecture.md`; the
metadata-only artifact contract lives in
`RRSBS-ADR-185-PKIArtifact-Metadata-Only-Contract.md`.

---

## 0. Standing rules

These apply to every procedure below and are not repeated in each one.

- **Private-key handling is separately authorized.** Do not run any step that
  decrypts a root key, signs with a root key, or writes to a CA database without
  explicit authorization for that step. Agents must ask; a prior authorization
  does not carry into a later session.
- **No key material, passphrase, or PFX content is ever written to Git, to
  `_generated/`, or to an evidence file.** Evidence records hashes of ciphertext,
  certificate fingerprints, subjects, and dates only.
- **A decrypted private key is never written to disk.** OpenSSL reads the
  encrypted key and emits only public artifacts. Where a passphrase is needed it
  is materialized into a short-lived, ACL-restricted file passed as
  `-passin file:<path>`, then zero-overwritten and deleted — never passed as
  `-passin pass:<value>`, which would expose it in the process command line.
- **Roots are offline-style and encrypted at rest.** Both root keys are
  EC `secp384r1`, AES-encrypted, under `C:\Dropbox\Security\PKI\<Org>\RootCA\private\`.
  Use `openssl pkey`, not `openssl rsa`.
- **Passphrase custody is Bitwarden, by SecretName.** Resolve with
  `Get-SecretATAP`; never hard-code.

| Organization      | R1 (current) root passphrase SecretName  | R2 root passphrase SecretName            |
| ----------------- | ---------------------------------------- | ---------------------------------------- |
| `ATAP Foundation` | `PKI.RootCA.Passphrase.ATAPFoundation.A` | `PKI.RootCA.Passphrase.ATAPFoundation.B` |
| `ATAP Consulting` | `PKI.RootCA.Passphrase.ATAPConsulting.A` | `PKI.RootCA.Passphrase.ATAPConsulting.B` |

The final letter is a slot, not the CA generation (§15 of
`D:\ATAPArtifacts\AgentWork\Sprint0017\UTAT022\PkiDesign-20261129\PKI-Design.md`).
The procedures below apply to the current R1 roots and therefore use `.A`.

---

## 1. On-disk layout

Each root lives at `C:\Dropbox\Security\PKI\<Organization>\RootCA\`:

| Directory   | Contents                                                        | In backup? |
| ----------- | --------------------------------------------------------------- | ---------- |
| `private\`  | `root-ca.key.pem` — AES-encrypted EC P-384 root key             | **Yes**    |
| `public\`   | `root-ca.crt`, public key PEM                                   | **Yes**    |
| `database\` | `index.txt`, `serial`, `crlnumber`, their `.old` companions, and `newcerts\<serial>.pem` (a copy of each issued certificate) | **Yes** |
| `config\`   | `AUdefault.cnf` — the OpenSSL CA profile                        | **Yes**    |
| `crl\`      | published CRLs — Foundation has `root-ca.crl`; Consulting has no CRL yet | Yes |
| `issued\`   | named copies of some leaf certificates — three in Foundation, none in Consulting | Yes |
| `newcerts\` | not used; the issued copies are in `database\newcerts\` | Yes |
| `requests\` | CSRs                                                            | Yes        |
| `secrets\`  | **must be empty at rest** — transient passphrase files only     | **Never**  |

`AUdefault.cnf` resolves its paths from environment variables
(`ATAP_PKI_CA_DATABASE`, `ATAP_PKI_CA_SERIAL`, `ATAP_PKI_CA_CRLNUMBER`,
`ATAP_PKI_CA_CERTIFICATE`, `ATAP_PKI_CA_PRIVATE_KEY`, `ATAP_PKI_CA_NEW_CERTS`),
so the same config file works against a restored copy in a scratch directory
without editing. That property is what makes the rehearsal in §3 possible.

Relevant profile defaults: `default_md = sha384`, `default_days = 397`,
`default_crl_days = 30`, `unique_subject = no`, `copy_extensions = copy`.
Leaf profiles are `server_cert`, `code_signing_cert`, and `data_encryption_cert`.

### Verify `secrets\` is clean

```powershell
foreach ($org in 'ATAP Foundation', 'ATAP Consulting') {
  $secrets = "C:\Dropbox\Security\PKI\$org\RootCA\secrets"
  $leftovers = @(Get-ChildItem -LiteralPath $secrets -Force -ErrorAction SilentlyContinue)
  "{0}: {1} file(s)" -f $org, $leftovers.Count
}
```

Anything other than `0 file(s)` means a previous run aborted before its cleanup.
Zero-overwrite and delete the leftovers before doing anything else.

---

## 2. Backup

### 2.1 What a backup must contain

The **minimum restorable set** is five files per root:

```text
private\root-ca.key.pem      the encrypted key — useless without the vault passphrase
public\root-ca.crt           the CA certificate
database\index.txt           issuance ledger (drives revocation state)
database\serial              next leaf serial
database\crlnumber           next CRL number
```

plus `config\AUdefault.cnf` to reproduce issuance behavior. Losing `index.txt`
is the expensive failure: the key and certificate can still sign, but the CA can
no longer revoke a certificate it has forgotten it issued.

### 2.2 The passphrase is the other half of the backup

The encrypted key file alone cannot be restored. The backup is only complete when
the Bitwarden secret is also durable. **Back up the file set and verify the vault
secret resolves in the same session** — a backup verified against a passphrase
nobody can produce is not a backup.

### 2.3 Taking a backup

Each backup holds the whole `RootCA` tree except `secrets\`, which is a superset
of the minimum set in §2.1. Backups live under
`C:\Dropbox\Security\PKI\<Org>\Backups\`, in a folder named
`RootCAFolder<OrgNoSpaces>-<yyyyMMddTHHmmssZ>` (UTC stamp). Record a manifest of
SHA-256 hashes of the *ciphertext* and public artifacts. Those hashes are safe to
record and are what §3 compares against.

The §3 script takes a backup this way and then rehearses it. To take a backup
without decrypting a key:

```powershell
$org      = 'ATAP Foundation'          # or 'ATAP Consulting'
$caRoot   = "C:\Dropbox\Security\PKI\$org\RootCA"
$stamp    = (Get-Date).ToUniversalTime().ToString('yyyyMMddTHHmmssZ')
$folder   = "RootCAFolder$($org -replace ' ', '')-$stamp"
$target   = Join-Path "C:\Dropbox\Security\PKI\$org\Backups" $folder

Get-ChildItem -LiteralPath $caRoot -Recurse -File -Force |
  ForEach-Object {
    $relative = $_.FullName.Substring($caRoot.Length + 1)
    if ($relative -like 'secrets\*') { return }
    $destination = Join-Path $target $relative
    New-Item -ItemType Directory -Path (Split-Path -Parent $destination) -Force | Out-Null
    Copy-Item -LiteralPath $_.FullName -Destination $destination -Force
  }

Get-ChildItem -LiteralPath $target -Recurse -File |
  ForEach-Object { [pscustomobject]@{
      Path   = $_.FullName.Substring($target.Length + 1)
      Sha256 = (Get-FileHash -Algorithm SHA256 -LiteralPath $_.FullName).Hash } } |
  ConvertTo-Json -Depth 4 |
  Set-Content -LiteralPath (Join-Path $target 'manifest.json') -Encoding utf8
```

Apply the same restricted ACL the commissioning path uses (current identity,
`BUILTIN\Administrators`, `NT AUTHORITY\SYSTEM`, inheritance disabled).

### 2.4 Cadence

Re-back-up after **any** event that changes `database\`: every leaf issuance,
every revocation, every CRL publication. The key and certificate change only at
root renewal (§6).

---

## 3. Restore rehearsal

A backup is unproven until a restore has been rehearsed. The rehearsal is
automated. It **decrypts the root keys (authorize first)** and does not change
the production `RootCA\` trees. Each run takes a new backup (§2.3) under
`<Org>\Backups\` and rehearses a restore of that backup. Run it from the
repository root. Both parameters are required, and `$scratchRoot` must be outside
Dropbox:

```powershell
pwsh -File SolutionDocumentation\Scripts\PKI\Invoke-PKI_With_CRL-RootCA-Backup-And-Rehearsal.ps1 -EvidenceRoot $evidenceRoot -ScratchRoot $scratchRoot
```

It restores the backup into an isolated directory under `$scratchRoot` and proves
four things about the restored copy:

1. **`KeyDecryptable`** — the encrypted key decrypts with the vault passphrase
   (`openssl pkey -check`). This is the test that proves key and passphrase are
   still a matched pair.
2. **`KeyMatchesCertificate`** — the public key derived from the restored key is
   byte-identical to the public key inside the restored certificate. The private
   key never leaves OpenSSL.
3. **`CertificateSelfVerify`** — the CA certificate verifies against itself.
4. **`DatabaseParsed`** — `index.txt` rows are well-formed and `serial` /
   `crlnumber` are hex.

It also hashes the production tree before and after and reports
`ProductionUnchanged`, then destroys the scratch directory and zero-overwrites the
transient passphrase file.

Evidence lands in `$evidenceRoot` as
`PKI_With_CRL-RootCA-Backup-And-Restore-Rehearsal-<stamp>.json`.
A rehearsal is only a pass when `AllRehearsalsPassed` **and**
`ProductionUntouched` are both `True`.

### Rehearsal of record

| Field | Result |
| ----- | ------ |
| Recorded | 2026-11-30 (local; UTC stamp `20261201T000015Z`) on `UTAT022` |
| `ATAP Foundation` | backup and restore rehearsal passed; backup `RootCAFolderATAPFoundation-20261201T000015Z` |
| `ATAP Consulting` | backup and restore rehearsal passed; backup `RootCAFolderATAPConsulting-20261201T000015Z` |
| `ProductionUntouched` | `True` |

The run of record on 2026-11-30 used this script before a rename-only edit
(header comment, backup target name, evidence file prefix, JSON `Task` label; no
logic changes).

Evidence summary:
`D:\ATAPArtifacts\AgentWork\Sprint0017\UTAT022\PkiDesign-20261129\Evidence\PKI_With_CRL-RootCA-Backup\PKI_With_CRL-RootCA-Backup-And-Restore-Summary-2026-11-30.md`.
The JSON evidence beside it predates a folder rename, so its `BackupPath` values
show the old folder names.

The previous rehearsal of record was 2026-08-05 (Sprint 0014) on `UTAT022`; both
roots passed.

### Doing a real restore

A real restore is the rehearsal without the scratch directory: copy the backup set
back over `<Org>\RootCA\`, re-apply the restricted ACLs, run the §3 script (which
backs up the restored tree and rehearses that copy) to confirm, then resume
issuance. Restore `database\` from
the **most recent** backup available — restoring a stale `index.txt` silently
reintroduces revoked certificates as valid and lets `serial` re-issue a number
already in use.

---

## 4. Revocation

> Mutates the CA database and requires the root key. **Separately authorized.**

### 4.1 When to revoke

- A leaf's private key is exposed, or is suspected exposed.
- A code-signing certificate is superseded by a re-issue (key rotation, keyspec
  change, algorithm change). The superseded certificate must not remain valid.
- A host is decommissioned and its TLS leaf is no longer wanted.

### 4.2 Currently outstanding

State as of the 2026-11-30 backups.

**Foundation:**

- Serial `1005` (`CN=utat022`) is revoked (`R`, superseded, 2026-09-01).
- Code-signing serials `1000` and `1002` are superseded by the keyspec/RSA
  rotation and are still marked `V` (valid). **They are outstanding revocation
  candidates** and were deliberately left in place pending authorization.
- Code-signing serials `1003` and `1008` are also `V`.
- The valid host certificates are `1001` and `1006` (`utat022`), and `1004` and
  `1007` (`utat01`).

`1003` (thumbprint `3B5E16C0498E1F5A92F95B9AA17FD6A40E9C406E`) is in use on
`UTAT022`, where it signs all 23 installed ATAP modules. `1008` (thumbprint
`D4C19B2224C80F19D4BAF5609BCD6255A83D3BC7`) is trusted and likely in use on
`UTAT01` (to verify there); on `UTAT022` it is only in the TrustedPublisher
stores, and its private key is not on that host. `1000` and `1002` remain
revocation candidates.

**Consulting:** all eight serials (`1000` to `1007`) are `V`. `1003` to `1007`
are the five AceOutpostService tier server certificates issued 2026-11-28.

Inspect state at any time — this is read-only and needs no authorization:

```powershell
Get-Content "C:\Dropbox\Security\PKI\ATAP Foundation\RootCA\database\index.txt"
```

Column 1 is the status flag: `V` valid, `R` revoked, `E` expired. Column 4 is the
serial.

### 4.3 Procedure

The CA keeps a copy of each issued certificate in
`RootCA\database\newcerts\<serial>.pem`, and `openssl ca -revoke` takes that
file. `AUdefault.cnf` sets `new_certs_dir = $ENV::ATAP_PKI_CA_NEW_CERTS`.

> Check the serial against `index.txt` before revoking — with
> `unique_subject = no`, several Foundation code-signing rows share one subject,
> and revoking the wrong serial revokes the certificate currently in production
> use.

```powershell
$org         = 'ATAP Foundation'
$caRoot      = "C:\Dropbox\Security\PKI\$org\RootCA"
$serial      = '1000'                    # the certificate to revoke
$reason      = 'superseded'              # keyCompromise | superseded | cessationOfOperation | affiliationChanged

# Take a backup FIRST (§2.3). Revocation rewrites index.txt.

$env:ATAP_PKI_CA_DATABASE    = Join-Path $caRoot 'database\index.txt'
$env:ATAP_PKI_CA_NEW_CERTS   = Join-Path $caRoot 'database\newcerts'
$env:ATAP_PKI_CA_SERIAL      = Join-Path $caRoot 'database\serial'
$env:ATAP_PKI_CA_CRLNUMBER   = Join-Path $caRoot 'database\crlnumber'
$env:ATAP_PKI_CA_CERTIFICATE = Join-Path $caRoot 'public\root-ca.crt'
$env:ATAP_PKI_CA_PRIVATE_KEY = Join-Path $caRoot 'private\root-ca.key.pem'

# Materialize the passphrase into a restricted, short-lived file.
$passphrasePath = Join-Path $caRoot 'secrets\root-ca.passphrase'
$secret = Get-SecretATAP -SecretName "PKI.RootCA.Passphrase.$($org -replace '\s','').A"
[System.IO.File]::WriteAllText($passphrasePath, [string]$secret, [System.Text.UTF8Encoding]::new($false))
$secret = $null
# ... apply the restricted ACL here ...

try {
  openssl ca -config (Join-Path $caRoot 'config\AUdefault.cnf') `
    -revoke (Join-Path $env:ATAP_PKI_CA_NEW_CERTS "$serial.pem") `
    -crl_reason $reason `
    -passin "file:$passphrasePath"

  # Publish a fresh CRL. default_crl_days = 30, so this must be reissued monthly
  # whether or not anything new was revoked.
  openssl ca -config (Join-Path $caRoot 'config\AUdefault.cnf') `
    -gencrl -out (Join-Path $caRoot 'crl\root-ca.crl') `
    -passin "file:$passphrasePath"
} finally {
  $length = (Get-Item -LiteralPath $passphrasePath).Length
  [System.IO.File]::WriteAllBytes($passphrasePath, (New-Object byte[] $length))
  Remove-Item -LiteralPath $passphrasePath -Force -ErrorAction SilentlyContinue
}
```

Confirm the row flipped from `V` to `R`, then take a fresh backup (§2.3) —
`index.txt` and `crlnumber` both changed.

### 4.4 Distributing the CRL, and its limits

None of the 17 certificates issued so far (Foundation `1000` to `1008`,
Consulting `1000` to `1007`, including the 2026-11-28 tier certificates) carries
a **CRL Distribution Point extension** (OID `2.5.29.31`), so Windows
chain-building will not fetch a CRL on its own. Until a CDP is added to
the issuing profile, revocation is enforced by **removing the certificate from
the hosts that trust it**, not by publishing a CRL:

```powershell
# Remove a superseded publisher certificate from LocalMachine\TrustedPublisher
$store = [System.Security.Cryptography.X509Certificates.X509Store]::new('TrustedPublisher','LocalMachine')
$store.Open('ReadWrite')
$store.Certificates.Find('FindByThumbprint', '<thumbprint>', $false) |
  ForEach-Object { $store.Remove($_) }
$store.Close()
```

Repeat on every host (`utat022`, `utat01`). Generating the CRL is still worth
doing — it makes the revocation durable in the CA's own records and is what a
future CDP would serve.

**Known gap:** adding a `crlDistributionPoints` entry to the `server_cert` and
`code_signing_cert` profiles in `AUdefault.cnf`, and serving `root-ca.crl` over
HTTPS, is not yet done. Certificates already issued cannot gain a CDP
retroactively — they would have to be re-issued.

---

## 5. Leaf renewal

> Requires the root key. **Separately authorized.**

Leaves are issued for 397 days (`default_days`). Current expiries:

| CA | Serial | Certificate | Expires (local date) |
| -- | ------ | ----------- | -------------------- |
| Foundation | `1000`, `1002`, `1003` | code signing | 2028-11-05 |
| Foundation | `1008` | code signing | 2028-12-19 (2028-12-20 UTC) |
| Foundation | `1001` | `utat022` host | 2027-09-04 |
| Foundation | `1005` (revoked), `1006` | `utat022` host | 2027-10-03 |
| Foundation | `1004` | `utat01` host | 2027-09-04 |
| Foundation | `1007` | `utat01` host | 2027-10-18 |
| Consulting | `1000`, `1001` | host (`utat01`, `utat022`) | 2027-09-04 |
| Consulting | `1002` | code signing | 2028-11-05 |
| Consulting | `1003` to `1007` | AceOutpostService tier server | 2027-12-30 |

**Renew at 60 days remaining.** Check with:

```powershell
Get-ChildItem Cert:\LocalMachine\My |
  Where-Object { $_.Issuer -match 'ATAP (Foundation|Consulting) Root CA' } |
  Select-Object Subject, NotAfter, Thumbprint,
    @{n='DaysLeft';e={ [int]($_.NotAfter - (Get-Date)).TotalDays }} |
  Sort-Object DaysLeft
```

### Procedure

Renewal is re-issuance, not extension. Use the PKI module rather than raw
OpenSSL — it owns the SAN/EKU and non-exportability conventions:

1. **Generate a new key and CSR** on the host that will hold the certificate.
   - TLS: `New-SSLCertificateRequest` (DNS SAN = the host name, EKU `serverAuth`).
   - Code signing: `New-PkiWindowsCodeSigningCertificate` — a **non-exportable
     RSA-3072 Signature-key** certificate. The `Signature` keyspec matters;
     an `Exchange` keyspec certificate will not Authenticode-sign. The
     `Foundation-CodeSigning-KeySpec-*.inf` variants formerly under
     `_generated\Sprint0014\StreamE\` are retired (Sprint 0014 artifacts no
     longer exist); replaced by the R2 procedures at L-4/L-5.
2. **Sign the CSR** with `New-SignedCertificate`, selecting the matching profile
   section (`server_cert` or `code_signing_cert`).
3. **Install** with `Install-SSLCertificate` / `Install-CodeSigningCertificate`,
   then `Install-TrustedPublisherCertificate` on every consuming host.
4. **Grant private-key read access** to the service accounts that need it
   (`Svc<Service>` on the owning host) — this is what
   `Grant-PkiPrivateKeyReadAccess` does. Missing this is the usual cause of a
   service that starts but cannot serve TLS.
5. **Repoint consumers before removing the old certificate.** For a code-signing
   renewal, update the BuildMaster `CodeSigningCertificateThumbprint` variable;
   for a TLS renewal, rebind the Inedo endpoints. Trust the new certificate on
   all hosts **first**, then cut over, then revoke the old one (§4).
6. **Validate from the peer host**, not only locally.
   `Test-RemainingLeafCommissioning.ps1` is retired (Sprint 0014 artifacts no
   longer exist); replaced by the R2 procedures at L-4/L-5.
7. **Revoke the superseded certificate** (§4). A renewal that leaves the old
   certificate valid is how §4.2's backlog accumulated.

### Signed artifacts survive renewal

Authenticode signatures are timestamped against
`http://timestamp.digicert.com`. Modules signed with a code-signing certificate
stay valid after that certificate expires, because the timestamp proves the
signature predated expiry. Renewal therefore does **not** require re-signing
already-published packages — ProGet feed versions are immutable anyway.

---

## 6. Root renewal

Both roots are EC P-384 (`secp384r1`) and expire **2041-07-30**. No action is
expected for well over a decade, but the shape of the work:

- A root's key and subject must not change silently. Renewing a root means
  issuing a new root certificate and distributing it to every host's
  `LocalMachine\Root` **before** retiring the old one.
- Overlap the two roots. Trust both, re-issue leaves under the new root, then
  remove the old root once no leaf chains to it.
- `Invoke-CommissionATAPRootCAs.ps1` is retired (Sprint 0014 artifacts no longer
  exist); replaced by the R2 procedures at L-4/L-5. A root renewal must stage into
  a new directory and must not overwrite an existing `private\root-ca.key.pem` or
  `public\root-ca.crt`.
- Re-run the §3 rehearsal against the new root before retiring the old one.

---

## 7. Quick reference

| I need to… | Section | Authorization |
| ---------- | ------- | ------------- |
| See what a CA has issued | §4.2 | none — read-only |
| Confirm `secrets\` is clean | §1 | none — read-only |
| Check leaf expiry | §5 | none — read-only |
| Take a backup | §2.3 | none — copies ciphertext only |
| Rehearse a restore | §3 | **decrypts a root key — authorize** |
| Perform a real restore | §3 | **authorize** |
| Revoke a certificate / publish a CRL | §4.3 | **authorize** |
| Renew a leaf | §5 | **authorize** |
| Renew a root | §6 | **authorize** |

## 8. Open items

1. **No CRL Distribution Point** in issued certificates (§4.4). Revocation is
   currently enforced by trust-store removal. Adding a CDP requires changing
   `AUdefault.cnf`, serving the CRL over HTTPS, and re-issuing every leaf.
2. **Foundation serials `1000` and `1002` are outstanding revocation
   candidates** (§4.2). Foundation has `crl\root-ca.crl`, dated 2026-09-01, and
   its next CRL number is `1001`. Consulting has no CRL yet, and its next CRL
   number is `1000`.
3. **Backup cadence is manual.** Nothing currently enforces a re-backup after an
   issuance mutates `database\`.
4. **Resolved: the CAs retain a copy of what they issued.** Both roots hold
   `database\newcerts\<serial>.pem` (Foundation `1000` to `1008`, Consulting `1000`
   to `1007`), as the manifests of the 2026-11-30 backups
   (`RootCAFolderATAPFoundation-20261201T000015Z` and
   `RootCAFolderATAPConsulting-20261201T000015Z`) show.
