# ATAP PKI with revocation: design

Sprint 0017, UTAT022, 2026-11-29. Author: Senior Developer (S) chat, subordinate of the Claude
Desktop Coordinator. Status: **design only, for Bill's review.** It authorizes nothing: no key,
certificate, CRL, store change, process, service or commit. Every live step in the companion
`Implementation-Plan.md` needs its own approval.

Companion files in this folder:

- `Implementation-Plan.md`: ordered tasks, tests, document updates, version bumps, rollout.
- `Proposed-Document-Changes.md`: replacement text for existing documents (not applied).

## How claims are marked

- **[V]** verified in this session: I read the code or file, or ran a read-only command
  (certificate store listing, `openssl crl -text`, `index.txt` read).
- **[A]** assumed: platform behaviour from documentation or experience, not tested here. Each [A]
  that matters has a test in the plan.
- **[D]** a decision Bill has to make. My recommendation is given. Section 14 lists them all.

## 1. Summary

The current PKI is flat: two self-signed roots (Foundation `14BF4006`, Consulting `AA2F0965`),
both `pathlen:0` **[V]**, sign leaves directly, and no leaf carries a CRL Distribution Point
(CDP) or Authority Information Access (AIA) entry **[V: live stores, `AUdefault.cnf`]**.
Revocation therefore cannot be checked. The Installer's online revocation check returns
`RevocationStatusUnknown` for `3B5E16C0` and `D4C19B22` **[V: Assessment.md]**.

The replacement:

1. Three **new** offline roots: `ATAP Consulting Root CA R2`, `ATAP Foundation Root CA R2` and
   `HHERTZ Root CA R1`. Each root is `pathlen:1`.
2. Each root signs one **issuing CA** (`... Issuing CA R2-1`, `HHERTZ Issuing CA R1-1`),
   `pathlen:0`, which issues every end-entity certificate: TLS server, client, code signing and
   data encryption.
3. The Foundation root also signs a per-host **AIProxy interception CA**, `pathlen:0` and
   constrained to TLS server use. Section 3.3 explains why the root signs it rather than the
   issuing CA.
4. Every non-root certificate carries a plain-HTTP CDP and an AIA `caIssuers` URL that name a
   **stable alias**, `http://atap-pki/...`, never a physical host.
5. A small process starts at boot on the **CRL delivery host** and serves the CRLs and CA
   certificates over HTTP. The delivery host is a setting (`$global:settings`, read with
   `Get-PVal`); today it is `utat022`. A DPOM move changes the setting and the alias mapping, not
   any certificate.
6. Issuing-CA CRLs are valid for 30 days (a setting). Two cadences are offered (section 6.4,
   still open): (A) regenerate daily, or (B) publish on every revocation plus a scheduled re-sign
   well before nextUpdate. Root CRLs are signed in an offline ceremony, valid for 365 days and
   re-signed at least every 180 days. The AIProxy interception CA's CRL is signed by the AIProxy
   service itself, because only it can use that key (section 6.3a).
7. Leaves get **2 years** (730 days), including TLS (D-10, decided). The exceptions are the roots
   (15 years), the issuing CAs (5 years), the interception CAs (1–2 years) and the AIProxy
   interception leaves (30 days, unchanged), each with its reason.
8. All three issuing CAs (Consulting, Foundation and HHERTZ) issue code-signing certificates.
   **Bill authorized the override of the standing rule** "Code signing stays with ATAP Foundation
   `3B5E16C0…`. No new code-signing certificate." (Certificate-Issuance-Plan §1, line 14 **[V]**)
   on 2026-11-29, as relayed by the coordinator: "Foundation, consulting, and Hertz can all
   create new code signing certificates" (D-11, decided). Implementation still needs Bill to
   confirm in the implementing chat before any key or certificate is created.

The design works **with or without** the narrow Installer exception. Bill chose it on
2026-11-29 for the current Foundation root. New CDP-bearing chains fall outside it
automatically, and plan task M-9a removes it once every Foundation-signed package in use is
re-signed under the new CA (section 11).

## 2. Current state (inputs)

Source: the clerk's `PKI-Inventory-Handoff.md`, plus my own checks. The corrections below
supersede the inventory where they differ.

| Item | Finding | Mark |
| --- | --- | --- |
| Roots | Foundation `14BF4006` and Consulting `AA2F0965`: ECC P-384, `pathlen:0`, no CDP, expire 2041-07-30 | [V] live `LocalMachine\Root` |
| Profile | `AUdefault.cnf` has `v3_ca pathlen:0`; `server_cert`, `code_signing_cert` and `data_encryption_cert` have no CDP or AIA; there is no `crl_ext`; `default_crl_days = 30`; `copy_extensions = copy` | [V] read in full |
| Foundation CRL | **One exists**, contrary to the inventory and runbook §1/§8: `RootCA\crl\root-ca.crl`, issued 2026-09-01, nextUpdate 2026-10-01 (expired). It revokes serial 1005 (superseded). CRL number 4096. | [V] `openssl crl -text` |
| Foundation DB | 9 issuances. 1005 is `R`; 1000 and 1002 are still `V` (superseded code signing). 1008 is the UTAT01 signer | [V] `index.txt` |
| Consulting DB | 8 issuances, 1003–1007 are the AceOutpost endpoint leaves, none revoked, no CRL ever | [V] |
| Extra signers | `124C6C35` (ECC) and `0F23A5F4` (RSA) Foundation code-signing leaves sit in UTAT022 `My` and `TrustedPublisher`. The inventory does not list them; probably serials 1000 and 1002 | [V] present; serial mapping [A] |
| Interception CA | `A4313383` is the only interception root present on UTAT022 (Root, CA and My stores). `1E9AB611` is gone from the stores | [V] live |
| Stale pin | `1E9AB611` is pinned by no live AIProxy 0.1.4 or launcher code; 0.1.4 pins `A4313383` (DER SHA-256 `4B2DD009…6FCE`). Stale copies remain in documents, state files and test data; full list in section 10.3 | [V] grep; [D] aiproxy-deploy's `OldCa-SourcePins-20261129.md` |
| CA files | Root keys, DBs and configs live under `C:\Dropbox\Security\PKI\<Org>\RootCA\`, **synced by Dropbox**. NewComputerSetup §9.7.1 records an OpenSSL rename failure caused by Dropbox holding `serial` | [V] |
| PKI module | Source and installed 0.1.5, 22 public functions; no revoke or CRL function; `New-CACertificate` hard-codes `-extensions v3_ca`; `New-SignedCertificate` caps ServerAuthentication at 397 days and the others at 825; `Invoke-OpenSslCommand` now takes the first `openssl` on PATH (the two-path bug is fixed in source) | [V] |
| Umbrella | `ATAP.Utilities.Security.Powershell` 0.1.4 requires PKI 0.1.5; its own residual functions are 5 Secret-vault helpers, none PKI-related | [V] |
| Installer | `VerifyChain`: `CustomRootTrust` with the single pinned root, `RevocationMode.Online`, `ExcludeRoot`, `DisableCertificateDownloads = true`, 15 s URL timeout, `VerificationTime` = signing timestamp. Then `WinVerifyTrust` with `WTD_REVOKE_WHOLECHAIN` and `checkChainExcludeRoot` | [V] lines 161–216 |
| AIProxy issuer | Signs 30-day RSA-2048 leaves in-process with the CA's RSA key, adds AKI but no CDP or AIA | [V] |
| Delivery host | UTAT022 has no IIS and nothing listening on port 80 | [D] Assessment.md, not rechecked |
| NewComputerSetup | Has **no** step that installs the org roots on a new host; it covers only the interception root (§2.3.3) and code signing (§9.7.1) | [V] |

## 3. Hierarchy

### 3.1 Names and subjects

The `R2` and `R1` suffixes give each new CA a subject distinct from the existing
`... Root CA 2026` names. Windows chain building matches issuers by name and key identifier. Two
live CAs with the same subject and different keys cause hard-to-diagnose chain selection, so the
names must differ.

| Tier | Common name | Full subject | Signed by |
| --- | --- | --- | --- |
| Root | `ATAP Consulting Root CA R2` | `CN=ATAP Consulting Root CA R2, O=ATAP Consulting, C=US` | self |
| Issuing | `ATAP Consulting Issuing CA R2-1` | `CN=ATAP Consulting Issuing CA R2-1, O=ATAP Consulting, C=US` | Consulting Root R2 |
| Root | `ATAP Foundation Root CA R2` | `CN=ATAP Foundation Root CA R2, O=ATAP Foundation, C=US` | self |
| Issuing | `ATAP Foundation Issuing CA R2-1` | `CN=ATAP Foundation Issuing CA R2-1, O=ATAP Foundation, C=US` | Foundation Root R2 |
| Interception | `ATAP Foundation Interception CA R2-UTAT022` (one per AceOutpost host) | `CN=ATAP Foundation Interception CA R2-UTAT022, OU=AceOutpost, O=ATAP Foundation, C=US` | Foundation Root R2 |
| Root | `HHERTZ Root CA R1` | `CN=HHERTZ Root CA R1, O=HHERTZ, C=US` | self |
| Issuing | `HHERTZ Issuing CA R1-1` | `CN=HHERTZ Issuing CA R1-1, O=HHERTZ, C=US` | HHERTZ Root R1 |

Organizations never cross-sign each other, which keeps the existing PKIForNewOrg policy.

```text
ATAP Consulting Root CA R2 (offline, pathlen 1)
  └─ ATAP Consulting Issuing CA R2-1 (online, pathlen 0)
       └─ TLS server, client, code signing, data encryption

ATAP Foundation Root CA R2 (offline, pathlen 1)
  ├─ ATAP Foundation Issuing CA R2-1 (online, pathlen 0)
  │    └─ TLS server (ProGet, BuildMaster, host identity), client,
  │       code signing (UTAT022, UTAT01 release signer), data encryption
  └─ ATAP Foundation Interception CA R2-<HOST> (in the AceOutpost service store, pathlen 0, serverAuth only)
       └─ AIProxy site leaves, 30 days, minted in-process, CDP → the interception CA's own CRL
          (signed by the AIProxy service, section 6.3a)

HHERTZ Root CA R1 (offline, pathlen 1)
  └─ HHERTZ Issuing CA R1-1 (online, pathlen 0)
       └─ household TLS server, client (Wi-Fi/VPN), code signing, e-mail protection
```

### 3.2 What each issuing CA issues

This covers every type the inventory shows today, plus client certificates.

| Type | Today | New issuer | Profile |
| --- | --- | --- | --- |
| Host TLS (ProGet `50000`, BuildMaster `50017`, host identity) | Foundation and Consulting host leaves | Foundation Issuing R2-1 (bindings use Foundation today **[V]**); Consulting Issuing R2-1 for Consulting host identity | `server_cert` |
| AceOutpost endpoint TLS (5 tiers) | Consulting 1003–1007 | Consulting Issuing R2-1 | `server_cert` |
| Code signing (Authenticode and PowerShell) | Foundation `3B5E16C0`, `D4C19B22`; Consulting `6CE7DF50` (rollback) | **All three issuing CAs** (D-11, decided): Foundation R2-1 for UTAT022 and the UTAT01 release signer; Consulting R2-1 replaces `6CE7DF50`; HHERTZ R1-1 on the household hosts Bill names | `code_signing_cert` |
| AIProxy interception CA | Self-signed `A4313383` | Foundation Root R2, per host | `v3_interception_ca` |
| AIProxy site leaves | Minted by the interception CA | same code path; the new interception CA signs them, and they now carry a CDP and AIA (D-8, decided) | in-process (C#) |
| Data encryption (CMS, `1.3.6.1.4.1.311.80.1`) | Profile exists; no use found | every issuing CA | `data_encryption_cert` |
| Client authentication | none | every issuing CA (new) | `client_cert` (new) |
| E-mail protection (S/MIME) | none | HHERTZ only, if wanted | `email_cert` (new, optional) |

### 3.3 Why the root signs the interception CA (deviation, D-7)

Bill's requirement says the child CAs issue every end-entity certificate, and lists the
interception CA among them. The interception CA is itself a CA. If the Foundation issuing CA
signed it, the issuing CA would need `pathlen:1`. Its key is online by design, and with
`pathlen:1` that key could mint further CAs with no ceremony. Having the offline root sign it
keeps CA creation behind the root ceremony, and the online issuing key can only make
end-entity certificates. The cost is one root ceremony per interception CA, every 1–2 years per
AceOutpost host.

Alternative, if Bill prefers the literal wording: Foundation issuing CA `pathlen:1`, with
`nameConstraints` and EKU on it limiting the damage. I don't recommend it.

### 3.4 How far the interception CA is trusted (D-6, open)

The interception CA can mint a certificate for any host name its constraints allow. Anyone who
can use its key could impersonate those hosts to every process that trusts the CA. Bill leans
against a permitted-name list because the AI domains are not known yet. There are three options.

**The key point for all three:** the interception CA is signed by `ATAP Foundation Root CA R2`,
and that root is in every host's `LocalMachine\Root` (ProGet, BuildMaster and code signing need
it). So every process that uses the Windows store trusts interception leaves, whatever
process-scoped bundles say. Process scoping only narrows trust if the interception CA chains to a
root that is **not** in the machine store (option B2).

| Option | What it is | Trust reach | Cost and risk |
| --- | --- | --- | --- |
| **A. Permitted names** | `nameConstraints` with `permittedSubtrees` = the AI service domains (for example `.anthropic.com`, `.claude.ai`, `.openai.com`, `.chatgpt.com`) | Any process, but only for those domains | A new AI domain needs a new interception CA (a root ceremony). Bill leans against it |
| **B1. No constraints, machine trust** (Bill's lean, as asked) | No `nameConstraints`. Non-exportable key readable only by `SvcAceOutpost`; 1-year CA; the proxy's route policy decides which hosts are intercepted | Any process, any host name | The proxy only intercepts the hosts its policy names **[V: `AceOutpostProxyRoutePolicy` matches providers from an embedded policy; [A] that leaf minting only happens for matched hosts]**, but a thief of the key is not bound by that. The CA can be revoked on the root CRL (it carries a CDP) |
| **B2. No constraints, process-scoped trust** | A separate `ATAP Foundation Interception Root R2` (offline, self-signed, **not** in any machine store) signs the interception CA. AI clients get it through process-scoped PEM bundles only | Only processes launched with the bundle | Works only for clients that accept a process-scoped CA bundle (table below). The desktop apps probably do not, and they would then fail interception |
| **C. Excluded names only** (recommended) | No permitted list. `nameConstraints` with `excludedSubtrees`: ATAP's own names (`utat01`, `utat022`, `atap-pki`, the hosts' FQDNs and `.lan`/`.home.arpa` suffixes if used) and the private IP ranges `10.0.0.0/8`, `172.16.0.0/12`, `192.168.0.0/16`, `127.0.0.0/8`. Plus everything in B1 | Any process, any **public** host name | The CA can never impersonate ProGet, BuildMaster, AceOutpost endpoints or other LAN services, which are the targets that matter most. No AI-domain list is needed. Windows and OpenSSL honour excluded subtrees **[A, test T-19]** |

Process-scoped trust, by client (needed for B2). All **[A]** until test T-18:

| Client | Runtime | Process-scoped CA bundle? | Notes |
| --- | --- | --- | --- |
| Claude Code (CLI) | Node.js | Yes: `NODE_EXTRA_CA_CERTS` (today's harness uses it **[V: harness PEM path]**) | Node does not read the Windows Root store by default |
| Codex CLI | Rust | Probably yes, through `SSL_CERT_FILE` or a Codex CA setting | Depends on its TLS stack (rustls with native roots, or OpenSSL) |
| Claude Desktop | Electron (Chromium network stack) | **Probably no.** Chromium on Windows validates with the Windows store; `NODE_EXTRA_CA_CERTS` affects only Node-side requests | NewComputerSetup §2.3.3 already says the machine root is required for the desktop clients **[V]** |
| Codex Desktop | Electron | **Probably no**, same reason | |
| Python tools (if any) | requests/certifi | Yes: `REQUESTS_CA_BUNDLE` / `SSL_CERT_FILE` | |

If either desktop app needs machine trust, B2 cannot cover it. That app would then need the
interception root in `LocalMachine\Root` or `CurrentUser\Root`, which brings back B1's reach for
that host or user.

**Recommendation:** option C. It is B1 (non-exportable key, 1-year CA, proxy route policy,
revocable through the root CRL) plus excluded names, which removes the worst impersonation risk
without knowing the AI domains. Choose A instead at the first renewal if the domain list proves
stable. Choose B2 only if T-18 shows that every AI client accepts a process-scoped bundle.

## 4. Keys, algorithms and validity

### 4.1 Keys

| Certificate | Key | Signature | Where generated | Reason |
| --- | --- | --- | --- | --- |
| Roots | ECDSA P-384, AES-256-encrypted PEM | ecdsa-with-SHA384 | offline ceremony (section 9) | Matches the existing roots and policy **[V]** |
| Issuing CAs | ECDSA P-384, AES-256-encrypted PEM | ecdsa-with-SHA384 | issuing host | OpenSSL `ca` must read the key, so it cannot be a CNG non-exportable key **[A: OpenSSL 3.1.4 has no built-in CNG provider]** |
| Interception CAs | **RSA-3072**, CNG, non-exportable, `LocalMachine\My` | sha384WithRSA (by the root) | AceOutpost host, via `certreq -new` | `AiProxyLeafCertificateIssuer` calls `GetRSAPrivateKey()` **[V]**; this keeps today's custody model |
| Code signing | RSA-3072, CNG, non-exportable, KeySpec Signature | ecdsa-with-SHA384 (by the issuing CA) | signing host, via `certreq` | Existing `New-PkiWindowsCodeSigningCertificate` behaviour **[V]**; best SignTool/Authenticode compatibility |
| TLS server, client | RSA-3072 (default) or ECDSA P-256 | ecdsa-with-SHA384 | requesting host | RSA default because `Grant-PkiPrivateKeyReadAccess` handles RSA only **[V: inventory §6.11]** and older clients |
| AIProxy site leaves | RSA-2048, ephemeral | SHA-256 (by the interception CA) | in-process | Unchanged code **[V]** |

### 4.2 Validity

Bill's default is 2 years. Every exception below gives its reason.

| Certificate | Validity | Reason |
| --- | --- | --- |
| Roots | **15 years** | Exception. Replacing a root means re-trusting every host and re-issuing everything; offline custody makes a long life safe. Matches the PKIForNewOrg policy of 15 years **[V]** |
| Issuing CAs | **5 years**; stop issuing from it after 3 years and roll to `R2-2` | Exception. A CA must outlive what it issues. 2-year leaves need at least 2 years of CA life left, plus a renewal margin. A 2-year CA could issue full-length leaves for only a few weeks |
| Interception CAs | **1 year** if it carries no permitted-name constraint (D-6 options B and C); **2 years** if it does (option A) | It issues only 30-day leaves. Without a permitted-name limit the CA can mint any host name, so a shorter life bounds exposure (section 3.4) |
| TLS server, client, code signing, data encryption | **2 years (730 days)** | Default; TLS decided by Bill (D-10). Needs a module change: `New-SignedCertificate` caps ServerAuthentication at 397 days **[V]**. The 398-day browser limit applies to publicly trusted roots only and exempts admin-installed roots **[A: Apple and Chromium policy]** |
| AIProxy site leaves | **30 days** | Exception, unchanged. Minted per host name on demand, held in memory, normally rotated rather than revoked **[V: `LeafLifetime`]**. They carry a CDP (D-8) |
| Issuing-CA CRLs | nextUpdate **30 days** (setting) | Cadence A or B, section 6.4 |
| Interception-CA CRLs | nextUpdate **7 days** (setting), re-signed by the AIProxy service daily and at start | Section 6.3a |
| Root CRLs | nextUpdate **365 days**, re-signed **at least every 180 days** and after any intermediate revocation | See section 6.4 |

Code-signing expiry does not break signatures that are already published. The RFC 3161
timestamp (DigiCert) carries their validity past the leaf's `notAfter` **[V: Installer verifies
at the timestamp]**.

## 5. Extensions (OpenSSL profiles)

Every CA gets its own rendered OpenSSL config, `ca.cnf`, so the CDP and AIA URLs belong to the
issuer that signs (section 10.1). `{org}` is the URL token (`consulting`, `foundation`,
`hhertz`), and `{ca}` is the CA's file stem.

| Profile | basicConstraints | keyUsage | EKU | CDP | AIA caIssuers | Other |
| --- | --- | --- | --- | --- | --- | --- |
| `v3_root` (self) | critical, CA:true, **pathlen:1** | critical, keyCertSign, cRLSign | none | **none** (self-signed roots are never revocation-checked) | none | SKI |
| `v3_issuing_ca` (root signs) | critical, CA:true, pathlen:0 | critical, keyCertSign, cRLSign | serverAuth, clientAuth, codeSigning, 1.3.6.1.4.1.311.80.1 (Foundation, Consulting); serverAuth, clientAuth, codeSigning, emailProtection (HHERTZ) | `http://atap-pki/pki/{org}/root-{gen}.crl` | `http://atap-pki/pki/{org}/root-{gen}.crt` | AKI keyid, SKI |
| `v3_interception_ca` (Foundation root signs) | critical, CA:true, pathlen:0 | critical, keyCertSign, cRLSign | serverAuth | Foundation root CRL | Foundation root crt | nameConstraints per D-6 option (section 3.4) |
| AIProxy site leaf (C#, not OpenSSL) | CA:false | critical, digitalSignature, keyEncipherment | serverAuth | `http://atap-pki/pki/foundation/interception-r2-{host}.crl` | `http://atap-pki/pki/foundation/interception-r2-{host}.crt` | SAN, SKI, AKI (as today) |
| `server_cert` | critical, CA:false | critical, digitalSignature, keyEncipherment | serverAuth | `http://atap-pki/pki/{org}/{ca}.crl` | `http://atap-pki/pki/{org}/{ca}.crt` | SAN copied from CSR |
| `client_cert` (new) | critical, CA:false | critical, digitalSignature | clientAuth | as above | as above | |
| `code_signing_cert` | critical, CA:false | critical, digitalSignature | codeSigning | as above | as above | |
| `data_encryption_cert` | critical, CA:false | critical, keyEncipherment, dataEncipherment | 1.3.6.1.4.1.311.80.1 | as above | as above | Plan Phase 2 warned this profile would otherwise stay unrevocable **[V]** |
| `email_cert` (new, HHERTZ, optional) | critical, CA:false | critical, digitalSignature, keyEncipherment | emailProtection | as above | as above | |
| `crl_ext` (new) | n/a | n/a | n/a | n/a | n/a | `authorityKeyIdentifier = keyid:always`; the existing Foundation CRL has none **[V]** |

Notes:

- **EKU on the issuing CAs** constrains what they can issue: Windows and OpenSSL both treat an
  EKU in a CA certificate as an upper bound **[A]**. The interception CA therefore cannot be
  used for code signing or client authentication.
- **No OCSP.** A responder needs its own signing certificate and service. For fewer than ten
  hosts, CRLs are enough.
- **CDP injection.** `copy_extensions = copy` copies a CSR extension only when the profile does
  not set it **[A: OpenSSL `ca` documentation]**. The profile sets CDP and AIA, so the CA value
  wins. Plan Phase 2's test, kept in the implementation plan, proves this.
- The profiles set no `default_days`. Validity always comes from the command, as today.
- CA files keep a copy of every issued certificate in `newcerts\<serial>.pem`. This fixes
  runbook open item 4.

## 6. CRL publication and the startup endpoint

### 6.1 URLs and the alias

A CDP is fixed in a certificate for its whole life (2 years for leaves, 5 for issuing CAs).
Bill wants the delivery host to be changeable during a DPOM event. So the certificates name a
**stable alias**, and the alias is mapped to the current delivery host by configuration:

- Alias: `atap-pki` (single label; D-5). Plain HTTP on port 80, so no port appears in the URL.
  Bill confirmed plain HTTP on 2026-11-29, closing D-2. An HTTPS CDP would make chain validation
  depend on validating the CRL server's own certificate, a circular dependency. A CRL is signed,
  so it needs no transport confidentiality.
- Each host maps the alias to the delivery host's address. The hosts-file entry is written by an
  ATAP.IAC fragment from the `PkiCrlDeliveryHost` setting **[A: there is no internal DNS zone
  ATAP controls; if the router's DNS can hold a static entry, use that instead and drop the
  hosts-file step]**.
- URL layout, served from one publication folder:

| URL path | Content | Signed or issued by |
| --- | --- | --- |
| `/pki/consulting/root-r2.crl`, `/pki/consulting/root-r2.crt` | Consulting root CRL and certificate | Consulting Root R2 |
| `/pki/consulting/issuing-r2-1.crl`, `.crt` | issuing CRL and certificate | Consulting Issuing R2-1 / Root R2 |
| `/pki/foundation/root-r2.crl`, `.crt` | | Foundation Root R2 |
| `/pki/foundation/issuing-r2-1.crl`, `.crt` | | Foundation Issuing R2-1 |
| `/pki/hhertz/root-r1.crl`, `.crt` | | HHERTZ Root R1 |
| `/pki/hhertz/issuing-r1-1.crl`, `.crt` | | HHERTZ Issuing R1-1 |
| `/pki/foundation/interception-r2-utat022.crl`, `.crt` | interception CA CRL and certificate | AIProxy service on UTAT022 / Foundation Root R2 |

Each AceOutpost host with an interception CA adds one `interception-r2-<host>` pair.

### 6.2 The CRL server process

**Recommended (D-15): a PowerShell 7 function in the PKI module, run by a Scheduled Task with an
"At system startup" trigger.**

- `Start-PkiCrlServer` uses `System.Net.HttpListener` (http.sys), prefix
  `http://+:<PkiCrlServerPort>/pki/`. It is a static, read-only server:
  - `GET` and `HEAD` only; anything else gets 405;
  - a path must match `^/pki/(consulting|foundation|hhertz)/[a-z0-9-]+\.(crl|crt)$`; anything
    else gets 404; there is no directory listing and no path traversal;
  - `Content-Type` is `application/pkix-crl` or `application/pkix-cert`; `Cache-Control:
    max-age=3600`;
  - files are read from `PkiCrlPublishPath` at each request, so a published file takes effect
    with no restart.
- `Register-PkiCrlServer` (elevated, idempotent) creates:
  - the Scheduled Task `\ATAP\PKI\CrlServer`: startup trigger, runs whether or not anyone is
    logged on, restarts on failure (every 1 minute, up to 999 times), no execution time limit;
  - the http.sys URL reservation for the run-as account;
  - an inbound firewall rule: TCP port, Private profile, remote addresses `LocalSubnet`;
  - read-only ACL on the publication folder for the run-as account.
- Run-as: a new low-privilege local account `SvcPkiCrlServer` (D-15). It needs no secret, and its
  password is managed like the other `Svc*` accounts. It needs no Bitwarden access.
- Logging is PSFramework, plus an Application event-log source `ATAP.PKI` for start, stop and
  failure.
- The listener depends on no certificate from this PKI, so there is no circularity (Plan
  Phase 4's requirement **[V]**).

Alternative: a .NET 8 worker with Kestrel as a Windows service. It is more robust under load but
adds a project, a build and a deploy pipeline. Request volume here is a handful of CRL fetches a
day, so I recommend the PowerShell form.

### 6.3 The publisher (issuing CAs)

- `Register-PkiCrlPublisher` creates `\ATAP\PKI\CrlPublisher` on the **issuing host**
  (`PkiIssuingHost`, today `utat022`). It runs daily at 03:15 and also 10 minutes after startup.
- Each run, for each issuing CA:
  1. `New-PkiCertificateRevocationList` resolves the CA passphrase by SecretName through
     `Get-SecretATAP`, writes it to a transient restricted file, runs
     `openssl ca -gencrl -crldays 30 -crlexts crl_ext`, then zero-overwrites and deletes the file.
  2. `Test-PkiCertificateRevocationList` parses the CRL and checks issuer, AKI, signature against
     the CA certificate, a CRL number greater than the last one, and nextUpdate about 30 days out.
  3. `Publish-PkiCertificateRevocationList` copies the CRL to `PkiCrlPublishPath` on the delivery
     host and checks the SHA-256 after the copy. The copy is local if the delivery host is the
     issuing host. Otherwise it goes over PowerShell 7 remoting with
     `-ConfigurationName 'ATAP.PS7.Profiled'` (R-39).
  4. It also keeps a copy in the Dropbox tree `C:\Dropbox\Security\PKI\Publish\<org>\`. CRLs are
     public and signed, so this is a recovery source for a DPOM move, not the serving path.
- Run-as: a new local Windows account `SvcPkiPublisher`, with read on the issuing-CA key,
  read/write on the CA database, and write on the publication folder.
- **Bitwarden access (D-16, decided by Bill 2026-11-29: option b).** All 3 free-tier Secrets
  Manager machine accounts are used **[V: NewOrganizationSetup §2.3]**, so there is no fourth.
  - The existing machine account `SvcInfraShared` gets **read** on a new project `PKI-Issuing`
    that holds only the three issuing-CA passphrases.
  - `SvcPkiPublisher` uses that machine account's token, provisioned as a DPAPI token file for
    `SvcPkiPublisher` on the issuing host (NewComputerSetup §9.4 pattern).
  - Accepted risk: `SvcProGet` (the other consumer of `SvcInfraShared`) could read the
    passphrases. The second barrier holds: the encrypted issuing-CA key files are ACL-restricted
    to `SvcPkiPublisher` and PKI custodians, so a passphrase alone signs nothing.
  - Root passphrases go in a separate project, `PKI-Root`, that no machine account can read.

### 6.3a The interception CA's CRL (D-8, decided)

Bill decided that interception site leaves carry a CDP. A CRL must be signed with the issuer's
key, and the interception CA's key is a non-exportable CNG key in `LocalMachine\My`, readable
only by `SvcAceOutpost` **[V: AIProxyDeploy note]**. So **the AIProxy BoltOn, running inside the
AceOutpost service, signs that CRL.** No other process can.

- **Signing.** The service targets .NET 10 **[V: csproj `net10.0-windows`]**, which has
  `CertificateRevocationListBuilder` **[A: added in .NET 7]**. A new `AiProxyCrlSigner` builds a
  CRL with the interception CA (`authority`, already loaded by admission) as issuer:
  - AKI is set from the CA's SKI;
  - the CRL number is persisted and incremented;
  - thisUpdate is now, and nextUpdate is now + `PkiInterceptionCrlValidityDays` (default 7);
  - revoked entries come from an admin-written `RevokedLeafSerials.json` in the BoltOn's
    `boltOnData` folder, normally empty.
- **When.** At service start, then every 24 hours, and within a minute after
  `RevokedLeafSerials.json` changes.
- **Output.** The BoltOn writes `interception-r2-<host>.crl` to its own outbox,
  `C:\ProgramData\ATAP\AceOutpostService\boltOnData\atap-foundation.ai-proxy\crl-outbox\`.
  `SvcAceOutpost` gets write there only. The service is never given write access to the CRL
  server's publication folder, which keeps a compromised service from replacing other CAs' CRLs.
- **Publication.** The same `\ATAP\PKI\CrlPublisher` task forwards it, in a forward-only mode for
  CRLs it did not sign:
  - it runs on every AceOutpost host, not only the issuing host, as the local `SvcPkiPublisher`
    with read on the outbox;
  - `Test-PkiCertificateRevocationList` checks the CRL's signature against the **pinned**
    interception CA certificate, its CRL number and nextUpdate;
  - `Publish-PkiCertificateRevocationList` copies it to the delivery host (local, or PS7
    remoting) with a hash check.
  - On a host that is not the issuing host, `SvcPkiPublisher` needs no Bitwarden access.
- **Leaves.** `AiProxyLeafCertificateIssuer` adds a CDP and AIA extension built from two URLs in
  the binding JSON (`CrlDistributionUrl`, `AuthorityInformationAccessUrl`). Binding creation
  checks both against `Get-PkiDistributionUrl`.
- **What revocation means here.** Leaves are 30-day, in-memory and minted per host name.
  Revoking one is rare. The realistic response to a leaked leaf key is to revoke its serial
  **and** restart the service, which clears the in-memory cache and mints a fresh leaf. Revoking
  the whole interception CA happens on the Foundation root CRL (ceremony).
- **Monitoring.** `Get-PkiCrlHealth` covers the interception CRLs with their own thresholds
  (warning under 4 days left, critical under 2). They are short because the service re-signs
  daily; a stale interception CRL means the service is not running.
- **Fail-closed impact.** Clients on the interception path (Node, Electron) do not hard-check
  revocation **[A, T-14]**. A missing interception CRL therefore does not stop metered traffic.
  A Windows client that does hard-check would fail on an expired CRL, the same as for other CAs.

### 6.4 Lifetimes, refresh and monitoring

**Validity is a setting.** `PkiIssuingCrlValidityDays` (default 30), `PkiRootCrlValidityDays`
(365) and `PkiInterceptionCrlValidityDays` (7). This **revises decision of record D-1** (90 days
for both tiers, PlanPKITwoTierMigration §3 **[V]**); Bill to confirm.

**Bill asked why daily rather than only on revocation.** Regenerating daily does **not** make a
revocation reach hosts faster. A Windows host caches the CRL it fetched and keeps using it until
that copy's nextUpdate **[A, T-17]**. **Revocation latency is set by the validity period and by
cache flushing, not by how often a CRL is signed.** Daily signing buys two other things:

- the pipeline is exercised every day, so a broken publisher shows up within a day rather than
  at the next revocation;
- there is always a fresh CRL with nearly the full validity left, so missed runs are absorbed.

Two cadences, both acceptable (open):

| | A. Daily | B. On revocation plus scheduled re-sign |
| --- | --- | --- |
| Signs when | every day at 03:15, at startup, and at every revocation | at every revocation (`Revoke-PkiCertificate -Publish`), and when the published CRL has less than `validity − PkiCrlResignIntervalDays` left (default re-sign interval 7 days, so a 30-day CRL is re-signed with about 23 days left) |
| Issuing-key uses a year | about 365 plus revocations | about 52 plus revocations |
| A broken publisher is noticed | within a day | within the re-sign interval (7 days), plus the health check's daily HTTP fetch |
| Margin before expiry if the publisher breaks | about 29 days | about 23 days (or 16 if it broke just before a re-sign) |
| Complexity | lowest | slightly more: the publisher reads the served CRL's nextUpdate to decide |

Recommendation: **B**, as Bill suggests, with the scheduled task still running **daily** so the
"is a re-sign due?" check and the health check run every day; it signs only when needed. This
uses the key less, and a failure still shows up within a day.

| CRL | nextUpdate | Refresh | Warning | Critical |
| --- | --- | --- | --- | --- |
| Issuing CA | 30 days (setting) | A or B above | under 21 days left | under 7 days left |
| Interception CA | 7 days (setting) | AIProxy service, daily and at start (6.3a) | under 4 days left | under 2 days left |
| Root | 365 days (setting) | ceremony at least every 180 days, and after any intermediate revocation | under 120 days left | under 30 days left |

Root CRL, 365 days instead of 90: D-1 itself flagged the root as the candidate for relaxation.
90 days would mean four offline ceremonies a year for a list that names only intermediates.

**How long a revocation takes to reach each host**, without a flush (worst case: the host
fetched the previous CRL just before the revocation). All **[A]** until T-17:

| Host or client | Where the CRL is cached | Worst case without flush | After `Clear-PkiCrlCache` |
| --- | --- | --- | --- |
| UTAT022, UTAT01: Installer, `WinVerifyTrust`, .NET on Windows, schannel, SignTool | CryptoAPI disk cache per account profile (`…\AppData\LocalLow\Microsoft\CryptnetUrlCache`), and the chain engine's in-process memory cache | the cached CRL's remaining validity: up to **30 days** (issuing), **365 days** (root, for a revoked intermediate), **7 days** (interception) | next chain build refetches: immediate, about 15 s at most for the fetch |
| Long-running services on those hosts (AceOutpost, BuildMaster, ProGet) | in-process chain cache, plus their own account's disk cache | as above, until restart or resync | `ChainCacheResyncFiletime` makes running processes resync **[A]**; restart the service if T-17 shows it does not |
| Hosts off the LAN | as above | as above; they cannot fetch a new CRL anyway | flush only after they reconnect |
| Node, Electron, Rust clients (interception path) | no revocation checking | revocation never takes effect | not applicable; revoke the interception CA or rotate instead |
| Household devices (HHERTZ) | device-specific | unknown | device-specific |

Shorter validity means faster reach without a flush, but less margin when the publisher fails.
With only a few Windows hosts, **flushing is the practical answer** for urgent revocations.

**Cache flush script.** `Clear-PkiCrlCache.ps1` (proposed PKI-module public function, in this
folder, **not run**) flushes on each named host over PS7 remoting:

- it deletes the `CryptnetUrlCache` content and metadata for every local profile, including
  LocalSystem, LocalService, NetworkService and the `Svc*` accounts;
- it sets `ChainCacheResyncFiletime` to now so running processes resync;
- with `-VerifyCertificatePath`, it then runs `certutil -urlfetch -verify` on a revoked
  certificate to prove each host now sees it as revoked;
- `-WhatIf` lists what it would delete.

The URL cache is a cache: deleting it costs only refetches. `Revoke-PkiCertificate -Publish
-FlushHost utat022, utat01` chains revoke, publish and flush.

**Monitoring.** `Get-PkiCrlHealth` reports each served CRL's nextUpdate and raises a distinct
signal for each failure: regeneration failed, publish failed, fetch over HTTP failed, warning
threshold, critical threshold. It runs in two places:

- at the end of every publisher run on the issuing host;
- as a daily task on **every other host**, fetching over HTTP through the alias. This proves the
  endpoint is reachable from that host, not just that the file exists.

Signals go to PSFramework at `Error` or `Important` level, and to an Application event with
source `ATAP.PKI` and distinct event IDs. Routing them to the orchestrator's alerting is a
follow-up.

**A stale CRL is worse than no CRL.** Once leaves carry a CDP, an expired CRL makes every
hard-checking client fail (Plan Phase 9 **[V]**). The thresholds and two-place monitoring exist
because of that.

**Urgent revocation.** Revoke, publish, then run `Clear-PkiCrlCache` on every host (above).

### 6.5 When the endpoint is down: fail-closed behaviour

Clients that fetched a CRL keep using the cached copy until its nextUpdate **[A]**. An outage
therefore hurts only when it outlasts the cache, or on a host whose cache is empty (first use or
after a flush).

| Consumer | Revocation mode | Endpoint down, no valid cached CRL | Impact |
| --- | --- | --- | --- |
| AceOutpost Installer (`VerifyChain` and `WinVerifyTrust`) | Online, hard fail, 15 s timeout **[V]** | `RevocationStatusUnknown` / `OfflineRevocation` → install refused | **Installs blocked** (fail closed, as Q17 intends) |
| AceCommander install scripts (signer list) | `Get-AuthenticodeSignature` **[A: does not hard-fail on offline revocation]** | probably still `Valid` | probably none; test T-14 |
| PowerShell module loading under AllSigned or RemoteSigned | WinVerifyTrust, PowerShell's policy **[A: soft]** | probably loads | test T-14 |
| BuildMaster signing (`signtool sign`, `Set-AuthenticodeSignature`) | signing builds no revocation-checked chain **[A]** | signing works | none |
| Build verify steps (`signtool verify /pa`) | online, hard **[A]** | verify fails | **builds fail at verify**; test T-14 |
| TLS clients: .NET `HttpClient`, `Invoke-WebRequest` (ProGet, BuildMaster) | no revocation check by default **[A]** | connect | none |
| Browsers (Edge, Chrome) | soft-fail, CRLSets **[A]** | connect | none |
| Git with schannel | `http.schannelCheckRevoke` defaults to on and fails on offline revocation **[A]** | fails | only if Git talks to an ATAP-PKI HTTPS endpoint (not known today); otherwise set `best-effort` |
| AIProxy interception clients (Node, Claude, Codex) | Node: no revocation check **[A]** | connect | none |

So the one designed hard dependency is **installs** (and any `signtool verify` step). An endpoint
outage shorter than the cache window (up to 30 days for issuing CRLs, up to 365 for root CRLs)
blocks nothing. Recovery is forward: restart the task, or move delivery to another host
(section 7.3).

### 6.6 How UTAT01 and other hosts reach it

1. The ATAP.IAC function `Set-PkiCrlAliasHostsEntry` writes `atap-pki` → `PkiCrlDeliveryAddress` into each host's hosts file, on one line marked `# atap-pki-crl-alias` (the only line it ever changes). Originally:
   the ATAP.IAC fragment writes `atap-pki` → the delivery host's LAN address into each host's
   hosts file, from `PkiCrlDeliveryHost` and that host's address in the Hosts settings.
2. The delivery host's firewall rule allows TCP 80 from `LocalSubnet`.
3. CRL retrieval by CryptoAPI uses WinHTTP. Where a host has a WinHTTP proxy, `atap-pki` must be
   in its bypass list **[A: the AceOutpost interception proxy is set only in harness process
   environments, not WinHTTP; verify with `netsh winhttp show proxy`]**.
4. Off-LAN hosts (for example a laptop away from home) cannot reach the endpoint. They keep
   working until cached CRLs expire. Before travel, run `certutil -urlfetch -verify` on a current
   leaf to prime the cache. Installs on that host stop after the cache window.
5. Every host's daily `Get-PkiCrlHealth` task proves reachability (section 6.4).

## 7. Configuration variables

These are host settings in `$global:settings`, keyed by new ConfigRootKeys and read with
`Get-PVal`. They follow the shape of the SystemParityMonitor schema **[V: fragment pattern]**:
one structured key, a schema version, and an atomic deferral while an older ConfigRootKeys module
is installed.

| ConfigRootKey (proposed) | Example value | Meaning | Changeable after issuance? |
| --- | --- | --- | --- |
| `PkiConfigRootKey` | (container) | root of the PKI settings | |
| `PkiSchemaVersionConfigRootKey` | `1` | schema version | |
| `PkiCrlDeliveryHostConfigRootKey` | `utat022` | host that runs the CRL server and that the alias points to | **Yes**: this is the DPOM variable |
| `PkiCrlDeliveryAddressConfigRootKey` | `192.168.x.y` (UTAT022's LAN address) | IP address every host's `atap-pki` hosts-file line points to (`Set-PkiCrlAliasHostsEntry`, marker `# atap-pki-crl-alias`). Added 2026-11-29: no host inventory holds LAN addresses, and resolving `CrlDeliveryHost` by DNS is what the hosts file replaces | **Yes**: changes with `PkiCrlDeliveryHost` in a DPOM move |
| `PkiCrlAliasConfigRootKey` | `atap-pki` | host name compiled into every CDP and AIA | **No**: changing it requires re-issuing every certificate. Validated against the CA configs |
| `PkiCrlServerPortConfigRootKey` | `80` | listener port; also compiled into URLs if not 80 | **No** (same reason) |
| `PkiCrlPublishPathConfigRootKey` | `C:\ProgramData\ATAP\PKI\Publish` | folder served by the CRL server | yes |
| `PkiIssuingHostConfigRootKey` | `utat022` | host that holds the issuing-CA keys and runs the publisher | yes (key move ceremony) |
| `PkiCaBasePathConfigRootKey` | `C:\ProgramData\ATAP\PKI\CA` | issuing-CA working tree (outside Dropbox) | yes |
| `PkiIssuingCrlValidityDaysConfigRootKey` | `30` | issuing CRL nextUpdate | yes |
| `PkiRootCrlValidityDaysConfigRootKey` | `365` | root CRL nextUpdate | yes |
| `PkiInterceptionCrlValidityDaysConfigRootKey` | `7` | interception CRL nextUpdate (read by the AIProxy binding at creation) | yes |
| `PkiCrlCadenceConfigRootKey` | `OnRevocationPlusResign` or `Daily` | section 6.4 cadence A or B | yes |
| `PkiCrlResignIntervalDaysConfigRootKey` | `7` | cadence B: re-sign when less than validity minus this is left | yes |
| `PkiCrlWarningDaysConfigRootKey` | `@{ Issuing = 21; Root = 120; Interception = 4 }` | warning thresholds | yes |
| `PkiCrlCriticalDaysConfigRootKey` | `@{ Issuing = 7; Root = 30; Interception = 2 }` | critical thresholds | yes |
| `PkiCrlFlushHostsConfigRootKey` | `@('utat022', 'utat01')` | hosts `Clear-PkiCrlCache` targets by default | yes |
| `PkiOrganizationsConfigRootKey` | array of `@{ Token; OrganizationName; RootCaName; RootGeneration; IssuingCaName; RootPassphraseSecretName; IssuingPassphraseSecretName }` | per-organization data | yes, except names baked into issued certs |

The CDP and AIA URLs are **derived** from alias, port and token by `New-PkiCaConfiguration`; they
are not stored separately. That leaves one source and no drift.

### 7.1 Where settings live

A new fragment, `ATAP.IAC\Windows\HostSettings.IAC.Fragments\HostSettings.IAC.Fragment.Pki.ps1`,
with `Set-PkiHostSettings -HostName utat022|utat01`, dot-sourced from
`HostSettings.IAC.Fragment.Hosts.ps1` under the same missing-key deferral as SystemParityMonitor.
The org inventories (`PKI-TLS-*.example.yml`) gain an `issuing_ca` block and new thumbprints. A
new `PKI-TLS-HHERTZ.example.yml` is added.

### 7.2 Consumers that must read settings rather than hard-code

The CRL server, publisher, health check, `New-PkiCaConfiguration`, the hosts-file fragment and
`Install-PkiTrustCertificate` (which certificates to trust). Pins in Installer admissions remain
**approval boundaries, not configuration** (NewComputerSetup §9.7.1 **[V]**). They change by
reviewed commit (section 10.3).

### 7.3 DPOM: moving CRL delivery to another host

1. On the new host: `Register-PkiCrlServer`, then copy the publication folder from the Dropbox
   mirror or the old host, and check every file's SHA-256.
2. Change `PkiCrlDeliveryHost` in the host settings source; render and commit as usual.
3. On every host, re-render the hosts-file alias. Check with
   `Invoke-WebRequest http://atap-pki/pki/foundation/root-r2.crt`.
4. Unregister the server on the old host.
5. No certificate changes. Clients keep their cached CRLs throughout, so an ordered move causes no
   outage.

Moving the **issuing host** is a separate key-custody operation: copy the encrypted key and
database, re-point the publisher, and never run CA operations on two hosts at once (§9.7.1
**[V]**).

## 8. Key custody and secrets

| Key | Custody | Passphrase SecretName (proposed, **not created**) |
| --- | --- | --- |
| Consulting Root R2 | AES-256-encrypted PEM on two BitLocker To Go USB drives kept in separate physical places; **never** on a Dropbox path; mounted only during a ceremony | `PKI.RootCA.Passphrase.ATAPConsulting.B` |
| Foundation Root R2 | same | `PKI.RootCA.Passphrase.ATAPFoundation.B` |
| HHERTZ Root R1 | same | `PKI.RootCA.Passphrase.HHERTZ.A` |
| Consulting Issuing R2-1 | encrypted PEM on the issuing host under `PkiCaBasePath` (outside Dropbox), ACL: PKI custodians, `SvcPkiPublisher`; encrypted backup copied to both USB drives after each issuance | `PKI.IssuingCA.Passphrase.ATAPConsulting.A` |
| Foundation Issuing R2-1 | same | `PKI.IssuingCA.Passphrase.ATAPFoundation.A` |
| HHERTZ Issuing R1-1 | same | `PKI.IssuingCA.Passphrase.HHERTZ.A` |
| Interception CA per host | CNG non-exportable in `LocalMachine\My`, key read for `SvcAceOutpost` only (as `A4313383` today **[V: AIProxyDeploy note]**) | none |
| Code signing | CNG non-exportable, key read for the named signing principal | none |
| TLS leaves | transient PFX during install, password by host SecretName (existing pattern) | `PKI.PFX.Password.<OrgToken>.<host>` (existing names reused); new `PKI.PFX.Password.HHERTZ.<host>` |
| Publisher identity | Existing machine account `SvcInfraShared` with read on a new project `PKI-Issuing` that holds only the three `PKI.IssuingCA.Passphrase.*` secrets (D-16, decided: option b) | existing `SvcInfraShared` token, provisioned as a DPAPI token file for `SvcPkiPublisher` on the issuing host (NewComputerSetup §9.4) |
| Interception CRL | signed in-process by the AIProxy service with the interception CA key (section 6.3a) | none |

Rules kept from the runbook **[V]**: no key or passphrase in Git, evidence or the command line;
`-passin file:` from a transient restricted file that is zero-overwritten and deleted; `secrets\`
empty at rest. Root passphrases should be readable by a human custodian identity only, never by
the publisher's machine identity.

**Change from today:** the existing root keys sit on a Dropbox-synced path, so ciphertext is in
the cloud and on every synced host **[V]**. The new roots never touch Dropbox. The old roots are
retired in section 10.5; their Dropbox ciphertext stays as historical evidence until Bill decides
to destroy it.

### 8.1 Root key backup (D-12, open)

Bill is worried about losing the BitLocker USB drives. Recovering a root needs two things: the
**key ciphertext** (the AES-256-encrypted PEM) and the **root passphrase**. BitLocker adds a
third, the drive's recovery key or password. The rule for every option:

**No single place, physical or online, ever holds both the key ciphertext and every secret
needed to decrypt it.**

| Option | What is stored where | Protects against | Risk it adds |
| --- | --- | --- | --- |
| 1. Second USB in a separate physical location | Drive B (BitLocker) with the same encrypted PEMs, in a second building (safe-deposit box, or a trusted relative) | loss, fire or theft at the first site | Two sites to visit after a re-sign: the drives must both be updated at each ceremony that changes the CA database (root CRL re-sign, issuing-CA rollover) |
| 2. Offsite encrypted copy | The encrypted PEM wrapped again (for example a 7-Zip AES-256 archive) with a **separate** wrap passphrase, stored in a cloud folder outside Dropbox's synced tree | both drives lost | The ciphertext is online. Strength rests on two passphrases, neither stored with it |
| 3. Bitwarden attachment of a passphrase-protected key | The same wrapped archive as a file attachment on a Password Manager item in the custodian's vault **[A: Password Manager supports attachments; Secrets Manager does not]** | both drives lost; convenient restore | A Bitwarden account compromise yields the ciphertext. The root passphrase (Secrets Manager `PKI-Root`) is in the same vendor, so the **wrap passphrase must not be in Bitwarden** |
| 4. Paper escrow of the passphrase(s) | The root passphrases, the wrap passphrase and the BitLocker recovery keys, printed, in a sealed, signed and dated envelope in a safe or with an attorney | loss of the Bitwarden account or the custodian | Physical access to the envelope; envelope tamper is detectable but not preventable |

**Recommended combination:**

- Drive A at home, drive B offsite (option 1).
- Root passphrases in Secrets Manager `PKI-Root`, readable by the custodian only.
- A wrapped copy as a Bitwarden Password Manager attachment (option 3), whose wrap passphrase is
  **only** on paper (option 4).
- A paper envelope (option 4) holding the root passphrases, the wrap passphrase and both
  BitLocker recovery keys, kept apart from drive B.

Result: any one of drive A, drive B or Bitwarden (plus the paper) restores the root. No single
loss is fatal, and no single theft is enough. Option 2 is the alternative to option 3 if Bill
prefers to keep key material out of Bitwarden entirely.

**Upkeep:**

- Rehearse a restore yearly from **each** copy on an isolated machine: decrypt, check the
  key/certificate match, sign a throwaway CSR, then destroy the working copy (runbook §3).
- Record media IDs, dates and hashes only.
- Issuing-CA keys need the same treatment at lower cost. They are re-creatable (a new issuing CA
  in a ceremony), so drive copies are enough.

## 9. Root ceremony (outline)

1. Prepare an isolated session on UTAT022 with networking disabled for the duration [D-12
   alternative: a dedicated offline machine].
2. Mount USB drive A. Generate the root key and passphrase file, create the root certificate
   (`v3_root`, 15 years), and generate the first, empty root CRL (`crl_ext`, 365 days).
3. Sign the issuing-CA CSRs (made beforehand on the issuing host) and the interception-CA CSR
   (made on the AceOutpost host, non-exportable key).
4. Copy the encrypted key, DB, cnf and public files to drive B and verify the hashes. Create the
   wrapped backup copy per section 8.1. Write only public files (certificates, CRLs) to the
   publication folder. Delete the transient passphrase file.
5. Unmount both drives and store them apart (drive B offsite).
6. Evidence: thumbprints, SHA-256, subjects, dates and media IDs only (runbook §2 rules).

## 10. Mapping onto the existing modules and code

### 10.1 `ATAP.Utilities.Security.PKI.PowerShell` (0.1.5 → 0.1.6)

| Item | Change |
| --- | --- |
| `CertificateRequestConfigurations\AUdefault.cnf` | Kept, unchanged, for the old flat roots until they retire. New `PkiCaTemplate.cnf` holds the section 5 profiles with `{CdpUrl}` and `{AiaUrl}` tokens |
| `New-PkiCaConfiguration` (new) | Renders a CA's `ca.cnf` from the template and settings, then reads it back to check the rendered URLs match `Get-PkiDistributionUrl` exactly |
| `Get-PkiDistributionUrl` (new) | The single function that turns settings into CDP and AIA URLs; used by the renderer, publisher, server tests and health check |
| `New-CACertificate` | Add `-ExtensionProfile` (default `v3_ca` for compatibility; `v3_root` for the new roots) |
| `New-PkiSubordinateCACertificate` (new) | Signs an issuing-CA or interception-CA CSR with a root (`v3_issuing_ca` / `v3_interception_ca`), `-ValidityPeriod` capped at 5 years |
| `New-SignedCertificate` | Add a `ClientAuthentication` profile (and `EmailProtection`); raise the ServerAuthentication cap to 730 (D-10); keep `newcerts` |
| `Revoke-PkiCertificate` (new) | Takes the certificate (or a thumbprint resolved to a serial with confirmation, Plan Phase 3 **[V]**) and a reason; `-CompromiseTime` for keyCompromise; `-Publish` regenerates and publishes the CRL (cadence B); `-FlushHost` then calls `Clear-PkiCrlCache` |
| `Clear-PkiCrlCache` (new) | Section 6.4. The proposed source is `Clear-PkiCrlCache.ps1` in this folder |
| `New-PkiCertificateRevocationList` (new) | `openssl ca -gencrl -crlexts crl_ext -crldays N`, passphrase by SecretName |
| `Test-PkiCertificateRevocationList` (new) | Parses and checks issuer, AKI, signature, number and nextUpdate; returns a typed result |
| `Publish-PkiCertificateRevocationList` (new) | Local or PS7-remoting copy with a hash check and Dropbox mirror. `-ForwardFrom <outbox>` mode for CRLs signed elsewhere (the interception CRL): verifies the signature against a pinned CA certificate first |
| `Start-PkiCrlServer`, `Register-PkiCrlServer`, `Unregister-PkiCrlServer` (new) | Section 6.2 |
| `Register-PkiCrlPublisher` (new), `Get-PkiCrlHealth` (new), `Register-PkiCrlHealthTask` (new, the daily check on non-issuing hosts) | Sections 6.3 and 6.4 |
| `New-PkiIssuingCARequest` (new) | Creates the issuing-CA key (encrypted, passphrase by SecretName) and CSR on the issuing host |
| `Install-PkiTrustCertificate` | Add role `IntermediateCA` → `LocalMachine\CA` (checks CA:true and that the issuer is not the subject) |
| `Uninstall-PkiTrustCertificate` (new) | Removes by exact thumbprint **and** SHA-256 from a named store on named hosts; used for retirement |
| `New-PkiWindowsCodeSigningCertificate` | Today it hard-codes `RootCA\private\root-ca.key.pem` and the root passphrase **[V]**. Parameterize the CA directory and key/cert file names, take the issuing-CA passphrase SecretName, default `-ValidityDays` 730. Split into `-Stage Request` (on the signing host: certreq -new), `-Stage Sign` (on the issuing host) and `-Stage Accept` (on the signing host), because UTAT01 can no longer read the CA files from Dropbox |
| `New-PkiCertificatePfx` | Include the issuing-CA certificate in the PFX chain |
| `Grant-PkiPrivateKeyReadAccess` | Add ECC support only if ECC TLS leaves are chosen (default RSA, so optional) |
| `INDEX.md`, `ReadMe.md`, `ReleaseNotes.md` (correct line 28's false claim of a CRL profile **[V: plan]**), `Documentation\PKIForNewOrg.md` | Updated (see the document-changes file) |

### 10.2 Other modules and code

| Component | Change |
| --- | --- |
| `ATAP.Utilities.Security.Powershell` (umbrella, 0.1.4 → 0.1.5) | `RequiredModules` PKI 0.1.6; declare the new exports (the umbrella contract test asserts every PKI export **[V: inventory]**) |
| `ATAP.Utilities.ConfigRootKeys.PowerShell` (installed 0.1.20 **[V]**) | Add the section 7 keys; next patch |
| ATAP.IAC | `HostSettings.IAC.Fragment.Pki.ps1` (new), the hosts-file alias function, inventory yml updates, a HHERTZ inventory, tests |
| `ATAP.Utilities.BoltOns.AIProxy` | Interception CA is now a subordinate: the TLS server must send the interception CA certificate in the handshake **[A: `SslStream` on Windows adds intermediates it finds in the machine CA store; test T-11]**. Binding JSON gets the new interception CA thumbprint plus `CrlDistributionUrl` and `AuthorityInformationAccessUrl`. `AiProxyLeafCertificateIssuer` adds CDP and AIA to every leaf (D-8). A new `AiProxyCrlSigner` signs the interception CRL with `CertificateRevocationListBuilder` at start, daily and on a change to `RevokedLeafSerials.json`, writing to a `crl-outbox` folder (section 6.3a). The `1E9AB611` values in `BindingFixture.cs` are labelled 0.1.3 test data and stay |
| `ATAP.Utilities.PowerShell` (`Resolve-AceOutpostInterceptionEnvironment`, `Set-AceOutpostProxyEnvironment`, `Start-AceOutpostMeteredHarness`) | The harness PEM bundle for Node (`NODE_EXTRA_CA_CERTS`) must contain the Foundation Root R2, plus the interception CA certificate if T-11 shows the chain is not sent |
| ATAP.IAC `Install-AceOutpostInterceptionRootTrust.ps1` / `Uninstall-…` | Install the Foundation Root R2 in `Root` and the interception CA in `CA` (not Root) |
| BuildMaster plans `CSharpPackageAuthenticodeSigning.ps1` (`rootSha1Thumbprint` 14BF4006, signer 3B5E16C0) and `ApplicationReleaseAuthenticodeSigning.ps1` (signers 3B5E16C0, D4C19B22) | New pins (section 10.3) |
| Ace `Stage-SignBoltOn.ps1` (`$rootThumb` 14BF4006, signer 3B5E16C0), `Install-AceOutpostRelease.ps1`, `New-AceOutpostReleaseBundle.ps1`, `Install-AceCommanderRelease.ps1`, `Prepare-AceCommanderRuleKindForegroundStage.ps1` | New signer and root pins |
| Ace `AceOutpost.Installer` | **No code change needed** for the new chain (section 11). Tests are added |

### 10.3 Pins that change

These are the non-Markdown files found by grep **[V]**. Test files are included because they pin
the same values.

| Old pin | Role | Files (non-test) | Files (test) | New value |
| --- | --- | --- | --- | --- |
| `14BF4006` | Foundation root SHA-1 | `CSharpPackageAuthenticodeSigning.ps1:404`; `Stage-SignBoltOn.ps1:52` | `CSharpPackageAuthenticodeSigning.Tests.ps1:142` | Foundation Root R2 |
| `3B5E16C0` | UTAT022 Foundation signer | Ace: `Install-AceCommanderRelease.ps1:81`, `Prepare-AceCommanderRuleKindForegroundStage.ps1:537`, `Install-AceOutpostRelease.ps1` (165, 166, 247, 248, 870, 871), `New-AceOutpostReleaseBundle.ps1` (191, 557), `Stage-SignBoltOn.ps1` (3, 50, 168). ATAP.Utilities: `ApplicationReleaseAuthenticodeSigning.ps1:118`, `CSharpPackageAuthenticodeSigning.ps1:402`, `Start-DatabaseMaintenanceWindow.ps1:53`, `Invoke-CoordManualPackageBootstrap.ps1:17`, `Install-ATAPCoordResidentLauncher.ps1` (22, 266). ATAP.IAC: `PKI-TLS-ATAP-Foundation.example.yml:24` | 14 test files across Ace, ATAP.Utilities and ATAP.IAC (grep list in the plan, task P-1) | new UTAT022 Foundation signer |
| `D4C19B22` | UTAT01 release signer | `ApplicationReleaseAuthenticodeSigning.ps1:119` | `Install-AceCommanderRelease.Tests.ps1`, `Install-AceOutpostRelease.Tests.ps1`, `New-AceOutpostReleaseBundle.Tests.ps1`, `ApplicationReleaseAuthenticodeSigning.Tests.ps1` | new UTAT01 Foundation signer |
| `6CE7DF50` | Consulting signer, "retained rollback only" | `Install-AceOutpostRelease.ps1` (281, 893), `New-AceOutpostReleaseBundle.ps1:193`, `PKI-TLS-ATAP-Consulting.example.yml:24` | 2 test files | new Consulting signer from Consulting Issuing R2-1 (D-11, decided), in the same rollback-signer role; `6CE7DF50` removed at retirement |
| (none today) | HHERTZ signer | none | none | new HHERTZ signer; admitted only where Bill decides a consumer should accept it |
| `1E9AB611` | **stale**: retired interception CA, removed from every store with its key | No live code pins it **[D: OldCa-SourcePins-20261129.md]**. Stale places: NewComputerSetup.md §2.3.3 (lines 788–789, the attended trust snippet; it throws if followed); ATAP.IAC `SvcAceOutpost-Provisioning-Runbook.md:427` (calls it the service's bootstrap CA in `CurrentUser\My`); `_Planning` `Certificate-Issuance-Plan.md` lines 22, 44, 77, 81, 348, 461, 490 (row 12 "Reuse 1E9AB611"). Live state: `%LOCALAPPDATA%\ATAP\AceOutpostMeteredHarness\shortcut-install.json` (all four clients record it as installer-owned), the `.cer` beside it, and the AIProxy 0.1.1 and 0.1.2 binding files under `C:\ProgramData\ATAP\…` | `BindingFixture.cs:30-31`, labelled 0.1.3 test data; **leave it** | Documents: correct now to `A4313383` / `4B2DD009…` (interim, outside this program), then to the R2 interception CA at M-6. `shortcut-install.json` and `.cer`: the shortcut-installer owner re-owns them to `A4313383` now, then to R2 at M-6. Old binding files: history for releases that can no longer run; leave in place |
| `A4313383` | current Production interception CA | AIProxy `ProductionBinding-0.1.4.json` (deploy artifact **[V: note]**) | | new Interception CA R2-UTAT022 |
| Admission `publisher.certificateSha256`, `rootCertificateSha256`; manifests' `publisher`; `boltOns[].manifestSha256` | Installer pins **[V: FoundationRevocation-Analysis]** | every new release admission and manifest | | new leaf and Foundation Root R2 SHA-256 |
| BuildMaster variable `CodeSigningCertificateThumbprint` (per host) | signer selection | BuildMaster application variable **[V: NewComputerSetup §9.7.1]** | | new signer per host |

Recommended follow-up, not required here: move these pins to SHA-256 and to a single reviewed
data file per repo, so the next rotation is one edit.

### 10.4 Re-signing impact

- **Core (AceOutpost):** re-sign with the new UTAT022 (or UTAT01) Foundation signer. Feed
  versions are immutable, so this ships as the next unused patch after 0.1.27. A new admission
  carries the new publisher and root SHA-256.
- **BoltOns:** every BoltOn admitted by a release must share the release's single publisher pin
  **[V: Assessment §2]**. Each BoltOn is re-signed as a patch bump, and its `manifestSha256`
  changes in the admission. Use `Stage-SignBoltOn.ps1` with the new root and signer pins.
- **AIProxy BoltOn (0.1.4):** re-signed as 0.1.5. The binding moves to the new interception CA.
  Switch over only after T-11 passes.
- **C# packages (about 47 **[V: Assessment]**):** re-sign at their next normal release. Nothing
  forces it, because only the Installer path hard-checks revocation **[A, test T-14]**.
- **PowerShell modules signed by `3B5E16C0`:** existing installs keep verifying while the old
  signer stays in `TrustedPublisher`. New builds sign with the new leaf once BuildMaster's
  variable changes. Old releases stay installable only by the old path; they cannot pass the
  Installer's online check without Bill's exception.
- Pushes go hop by hop through the feed tiers (memory rule).

### 10.5 Trust-store changes per host

| Step | UTAT022 | UTAT01 | Other hosts (for example ncat040, household devices) |
| --- | --- | --- | --- |
| Add roots to `LocalMachine\Root` | Consulting R2, Foundation R2; HHERTZ R1 only if this host uses household services (D-13) | same | only the roots whose services they consume |
| Add issuing and interception CAs to `LocalMachine\CA` | both issuing CAs, Interception R2-UTAT022 | both issuing CAs (plus its own interception CA if AceOutpost runs there) | as needed |
| Add new signers to `LocalMachine\TrustedPublisher` | new UTAT022 and UTAT01 Foundation signers | same | if they run ATAP-signed code |
| Hosts-file alias `atap-pki` | → delivery host | → delivery host | → delivery host |
| Firewall TCP 80 inbound | delivery host only | | |
| **Retire** (after migration and soak, D-14) | remove `3B5E16C0`, `D4C19B22`, `124C6C35`, `0F23A5F4`, `6CE7DF50` from TrustedPublisher; remove `A4313383` from Root, CA and My; finally remove `14BF4006` and `AA2F0965` from Root | same thumbprints where present | same |

Out-of-scope cleanup seen on UTAT022 **[V]**: the expired `ATAPUtilities.org` root `CF7367E3`,
the self-signed `CN=utat022` `575ED6C7` in Root, and the expired `EEA4F044` leaf. These are
listed as a follow-up only.

### 10.6 The old flat roots

The old roots stay trusted until no certificate in service chains to them, which is the end of
plan Phase M. Their leaves have no CDP, so an old-root CRL changes nothing for clients **[V]**.
De-trust is by store removal (section 10.5). Optionally, for the CA's own records, revoke
Foundation serials 1000 and 1002 and every replaced leaf on a final old-root CRL. That is a
root-key ceremony, so it is optional (D-14).

## 11. The Installer's revocation check

The new release chain:

```text
publisher leaf (CDP → foundation/issuing-r2-1.crl, AIA → issuing-r2-1.crt)
  ← ATAP Foundation Issuing CA R2-1 (embedded in the Authenticode PKCS#7; CDP → foundation/root-r2.crl)
  ← ATAP Foundation Root CA R2 (LocalMachine\Root, pinned by SHA-256 in the admission)
```

How the existing code handles it **[V: code]** and what it relies on **[A]**:

1. `VerifyChain` puts only the pinned root in `CustomTrustStore`, adds the PKCS#7 certificates to
   `ExtraStore`, and builds with `Online` / `ExcludeRoot`. The leaf and the issuing CA are both
   revocation-checked: their CRLs are fetched from `http://atap-pki/...` with a 15-second
   timeout.
   - **Signing must embed the issuing CA.** SignTool embeds the chain it can build. The issuing
     CA must therefore be in the signing host's `LocalMachine\CA` before signing **[A, T-12]**.
   - `DisableCertificateDownloads = true`: on Windows, .NET maps this to disabling AIA issuer
     downloads only, not CRL retrieval **[A]**. **T-13 must prove this before any re-signing.**
     If it also blocks CRL retrieval, the Installer needs a one-line change: set it to `false`,
     or keep it and pre-seed nothing. That would be a separate, reviewed Ace task.
   - `VerificationTime` is the signing timestamp, and CryptoAPI uses the current CRL. A
     certificate revoked with reason `keyCompromise` and a revocation date before the timestamp
     must be refused. A `superseded` revocation dated after the timestamp: CryptoAPI behaviour
     to be confirmed **[A, T-15]**.
2. `WinVerifyTrust` (`WTD_REVOKE_WHOLECHAIN`, exclude root) fetches the same CRLs.
   - **Expected Windows behaviour when the CRL is unreachable: WinVerifyTrust accepts (fails open)**
     **[V: PKI-U9 elevated T-14, Run-01 and Run-02, 2026-11-30]**. With the CRL server down, WinVerifyTrust
     returns 0, `signtool verify /pa` succeeds and `Get-AuthenticodeSignature` reports `Valid`.
   - The cause is the Authenticode policy value
     `HKCU\Software\Microsoft\Windows\CurrentVersion\WinTrust\Trust Providers\Software Publishing\State` = `0x23C00`.
     It is the Windows default **[A]**. It sets `WTPF_OFFLINEOK_IND` and `WTPF_OFFLINEOK_COM`.
   - The consequence: OS-level Authenticode, including PowerShell `AllSigned`, enforces revocation only while the CRL
     is reachable. A revoked certificate is refused when the CRL can be fetched (T-15).
   - The Installer does not depend on WinVerifyTrust for the unreachable case. Its `VerifyChain` refuses
     `OfflineRevocation` for any chain that carries a CDP (non-elevated T-14) **[V]**.
   - T-14 (elevated) now asserts this policy-dependent outcome. It expects acceptance when the offline-OK bits are set,
     and refusal otherwise. A failure there means the host policy or Windows changed. It is not an Installer defect.
3. The DigiCert timestamp chain is unchanged.

**Bill chose the narrow exception (option 2) on 2026-11-29; staged-import implements it.** For
the pinned private Foundation root only, the Installer accepts `RevocationStatusUnknown` or
`OfflineRevocation`, and only when no non-root certificate in the chain carries a CDP or AIA.
`Revoked` stays fatal, and DigiCert timestamp chains keep full online revocation.

- **New chain:** every new non-root carries both a CDP and an AIA, so **the exception never
  applies to it**. Full online checking happens, and `Revoked` is fatal. This needs no
  coordination with staged-import's change.
- **Old chain:** releases signed by `3B5E16C0` or `D4C19B22` under `14BF4006` stay installable
  through the exception until it is removed.
- **When the exception can be removed** (plan task M-9a), once all four hold:
  1. every Foundation-signed package still in use (Core, every BoltOn including AIProxy, and any
     other Installer-admitted package) has a release re-signed under the new Foundation issuing
     CA, promoted to Production (R-1 to R-3);
  2. no admission still in force pins `rootCertificateSha256` = the `14BF4006` root, and no
     host still needs to reinstall an old-chain release (rollback targets included);
  3. the soak (M-7) has passed;
  4. the old Foundation root is about to be removed from `LocalMachine\Root` (M-9).
  After step 4, any old-chain install fails at "the exact pinned root is unavailable" anyway, so
  the exception is dead code. Removing it in the same window keeps the code honest.

**If the exception had not been chosen:** new-leaf releases would behave the same, and old-leaf
releases would stay blocked. The design does not depend on the exception either way.

There is no other Installer code change unless T-13 fails.

## 12. Migration overview

Order (detail in the plan):

1. Bill's decisions (section 14) and the code-signing override.
2. Code and tests: module, settings, IAC, AIProxy, Installer tests. No live effects.
3. Live, each step separately authorized:
   - back up the current CAs;
   - root ceremony;
   - issuing CAs and interception CA;
   - CRL server and alias;
   - trust distribution, UTAT022 first;
   - publisher and monitoring;
   - end-to-end revocation proof.
4. New code-signing leaves, then the pin commits, then re-signed releases (BoltOns, Core,
   AIProxy).
5. TLS leaves: ProGet and BuildMaster (validated from the other host), then the AceOutpost
   endpoints. Then the interception CA switch.
6. Soak, then retire the old signers, the old interception CA and the old roots.
7. Documents and module promotion as each piece lands.

**Failure effects and recovery (forward correction by default).** Section 11 of the plan lists,
per live step, what fails and how to correct it forward. Two containment exceptions are chosen
deliberately:

- old leaves and trust stay in place until the new chain is validated **from the other host**
  (the Task 14.44 HTTPS lesson **[V: Plan Phase 8]**);
- the CA backup taken before the ceremony is the recovery source if a CA database is damaged.

## 13. What this design does not do

- It does not revoke anything on the old roots by default (optional, D-14).
- It adds no OCSP, delta CRLs or public DNS.
- It does not change how the AceOutpost service validates its own endpoint clients
  (`NoCheck` **[V: inventory]**). That is a separate decision once endpoint leaves carry a CDP.

## 14. Decisions for Bill

Decisions marked **decided** were given by Bill on 2026-11-29 and relayed by the coordinator.
Implementation of any of them still needs Bill to confirm in the implementing chat before any
key, certificate, store or secret change.

| ID | Decision | Status | Recommendation or decision |
| --- | --- | --- | --- |
| D-1 | CRL lifetimes and cadence (revises D-1 of record) | **decided: approved as recommended (Bill, 2026-11-29)** | Validity is a setting: issuing 30 days, interception 7, root 365 (re-sign at least every 180). Cadence B: publish on every revocation, plus a scheduled re-sign 7 days into a CRL's life, checked daily. Urgent revocations use `Clear-PkiCrlCache` |
| D-2 | CDP scheme | **decided** | Plain HTTP |
| D-4 | Root enablement | **decided** | New roots |
| D-5 | CDP host and path | **decided: approved as recommended (Bill, 2026-11-29)** | Alias `atap-pki`, port 80, `/pki/{org}/{ca}.crl` and `.crt`; alias via hosts file (or router DNS if available) |
| D-6 | How far the interception CA is trusted | **decided: approved as recommended (Bill, 2026-11-29)** | Option C: no permitted list; excluded subtrees for ATAP names and private IP ranges; non-exportable key; 1-year CA; proxy route policy; revocable on the root CRL. Option B2 (process-scoped trust) only if T-18 shows every AI client supports it, and the desktop apps probably do not |
| D-7 | Interception CA signed by the root, not the issuing CA | **decided: approved as recommended (Bill, 2026-11-29)** | Yes (section 3.3) |
| D-8 | Interception leaves carry a CDP | **decided: yes** | The AIProxy service signs the interception CRL with its non-exportable key; `CrlPublisher` forwards it after a signature check (section 6.3a) |
| D-9 | Issuing CA validity | **decided: approved as recommended (Bill, 2026-11-29)** | 5 years, roll at 3 |
| D-10 | TLS leaves 730 days, module cap raised | **decided: yes** | |
| D-11 | Override "no new code-signing certificate" | **decided: yes, for all three organizations** | Foundation (UTAT022, UTAT01 release signer), Consulting (replaces `6CE7DF50`) and HHERTZ (household hosts Bill names) |
| D-12 | Root ceremony machine, and root key backup | **decided: approved as recommended (Bill, 2026-11-29)** | Ceremony: UTAT022 with networking disabled. Backup: drive A on site, drive B offsite, a wrapped Bitwarden attachment, and a paper escrow of the passphrases; no single place holds ciphertext plus every secret |
| D-13 | HHERTZ scope | **decided: approved as recommended (Bill, 2026-11-29)** | HHERTZ: TLS server, client, code signing, S/MIME only if wanted; trusted on UTAT022/UTAT01 only if used there |
| D-14 | Old-root retirement | **decided: approved as recommended (Bill, 2026-11-29)** | De-trust after every in-service leaf is replaced and one release cycle has soaked; final old-root CRL optional |
| D-15 | CRL server implementation and accounts | **decided: approved as recommended (Bill, 2026-11-29)** | PowerShell http.sys Scheduled Task at startup; new local Windows accounts `SvcPkiCrlServer` and `SvcPkiPublisher` |
| D-16 | Bitwarden machine account for the publisher | **decided: option (b)** | `SvcInfraShared` gets read on a new `PKI-Issuing` project; no fourth machine account |
| D-17 | Device Issuing CA (R-PKI-1) | **decided: yes (Bill, 2026-11-30); root amended to Consulting Root R2 (Bill, 2026-12-12)** | First decided under Foundation Root R2. The live device CAs were issued under **ATAP Consulting Root R2**, and Bill confirmed that root on 2026-12-12 (see the note below). Signed at L-5 with `v3_device_ca` (pathlen 0, EKU clientAuth only); online CNG key held by AceCommander. See `R-PKI-1-Device-Issuing-CA-Assessment.md` |
| D-18 | Number of device CAs | **decided: Production and non-Production (Bill, 2026-11-30)** | Two CSRs at L-4 and two signatures at L-5 |
| D-19 | Device lifetimes | **decided: as recommended (Bill, 2026-11-30); CRL lifetime amended to 30 days (Bill, 2026-12-12)** | CA 2 years; leaf 30 days, renewed from day 20; CRL **30 days** (was 7), re-signed daily and on revocation |
| D-20 | Release vehicle | **decided: fold into 0.1.6 (Bill, 2026-11-30)** | The 0.1.6 release waits for the device profile (B-19) |

**D-17 and D-19 as built and as amended (reconciled 2026-12-12 against UTAT022 `LocalMachine\My` and the CRL state folders; decisions by Bill the same day).**

- The live device issuing CAs are under **ATAP Consulting Root R2**, not Foundation Root R2:

  | CA | Thumbprint | Issuer | Valid (UTC) | Key holder (Read) |
  | --- | --- | --- | --- | --- |
  | ATAP Consulting Device Issuing CA R2-Production | `F9732FF9BFCFFAE1293E0D6729BF3B0830FC362E` | ATAP Consulting Root CA R2 | 2026-12-03 to 2028-12-02 | `SvcAceCommander` |
  | ATAP Consulting Device Issuing CA R2-NonProduction | `646E587E2795A44C0F1C229CFBC33B3D29B10138` | ATAP Consulting Root CA R2 | 2026-12-03 to 2028-12-02 | group `AceCommanderNonProductionDeviceCA` |

  Both have pathlen 0, EKU clientAuth only, and non-exportable RSA CNG keys (D-18 as decided: Production
  and non-Production). Their state folders are `C:\ProgramData\ATAP\PKI\CA\consulting\device-*-r2-1`,
  and their CRLs publish as `pki/consulting/device-*-r2-1.crl`. The publisher signs them through
  `Pki.StoreCas` with `New-PkiStoreCaCertificateRevocationList`.
- The Foundation device CAs planned at L-4 to L-6 (`foundation-device-production-r2-1`,
  `foundation-device-nonproduction-r2-1`) are **not installed**. They are not in `LocalMachine\My`, and
  there is no `foundation\device-*` state folder or published CRL. Treat them as not built.
- The R-PKI-1 recommendation allowed this: "Root: F, unless Ace belongs to Consulting". **Bill
  confirmed on 2026-12-12 that Consulting Root R2 is the intended root for the device CAs.** D-17 is
  closed as amended.
- D-19 first set a 7-day device CRL. The live device CRLs were signed with 30 days (2026-12-03 to
  2027-01-02), the `IssuingCrlValidityDays` default. **Bill set the device CRL lifetime to 30 days on
  2026-12-12**, so the live CRLs and the renewal (`-CrlValidityDays 30`) match the decision.

## 15. Proposed new SecretNames (not created)

**Slot rule (Bill, 2026-11-30).** A CA passphrase SecretName ends in a slot letter, `.A` or `.B`,
not the CA generation. Each organization has at most two root keys and two issuing keys live at
once (roots: 15 years; issuing: 5 years, stop issuing at 3, so the old CA has expired before the
next roll at year 6). A new key takes the slot of the CA that has fully expired; its passphrase is
replaced then. The CA names in certificates and folders (`Root CA R2`, `Issuing CA R2-1`,
`root-r2`, `issuing-r2-1`) keep counting, because they must stay unique. The `Pki.Organizations`
setting records which slot each CA uses. Backlog (before the first issuing roll, about year 3):
the setting holds one `IssuingPassphraseSecretName` per organization, but during the overlap two
issuing CAs need their own slots, so it must become one per CA (`Invoke-PkiCrlPublisher` line 146).

- `PKI.RootCA.Passphrase.ATAPConsulting.B`
- `PKI.RootCA.Passphrase.ATAPFoundation.B`
- `PKI.RootCA.Passphrase.HHERTZ.A`
- `PKI.IssuingCA.Passphrase.ATAPConsulting.A`
- `PKI.IssuingCA.Passphrase.ATAPFoundation.A`
- `PKI.IssuingCA.Passphrase.HHERTZ.A`
- `PKI.PFX.Password.HHERTZ.<host>` (per household host, when used)
- `SvcPkiCrlServer.utat022` and `SvcPkiPublisher.utat022`, following Bill's existing
  `<Account>.<host>` service-account pattern (for example `SvcBuildMaster.utat022`; changed
  2026-11-30 at Bill's direction from `Windows.ServiceAccount.<Service>.Password`).
  `Register-PkiCrlServer` and `Register-PkiCrlPublisher` derive this name from the run-as
  account and host by default; `-PasswordSecretName` still overrides it. The value is the
  service-login JSON `{"username":"<account>","password":"<password>"}`; registration refuses a
  value that is not that shape or whose username is not the run-as account, and never echoes it
  **[V: Pester 144 passed]**. Created in Bitwarden by Bill 2026-11-30, with all eight `.A`/`.B`
  passphrase secrets **[V: Bill's screenshot]**
- `PKI.RootCA.Passphrase.ATAPFoundation.A` and `PKI.RootCA.Passphrase.ATAPConsulting.A`: copies
  of the existing unsuffixed secrets for the current first-generation roots, which hold slot A
  until they retire (section 10.5). The unsuffixed names stay until every reference is moved to
  `.A`, then they are deleted (proposed 2026-11-30)
- **Accepted risk (Bill, 2026-11-30).** The Bitwarden free plan allows three projects (CI-Shared,
  Ace, third-party API keys), so the PKI secrets stay in existing projects. Every service whose
  machine account reads those projects can read them, **including the root passphrases**. This
  weakens the root key's custody: the key itself is still offline on the BitLocker drives (§8),
  so an attacker needs both a machine-account token and a drive. The separate `PKI-Issuing` and
  `PKI-Root` projects below are deferred to a paid plan, which may be months away. Tracked as
  **SC-0598**; each secret's Bitwarden note says the same
- a new Secrets Manager project `PKI-Issuing` holding the three issuing-CA passphrases, readable
  by the existing machine account `SvcInfraShared` (D-16, decided); its existing token is
  provisioned for `SvcPkiPublisher` by the DPAPI token procedure
- a new project `PKI-Root` for the root passphrases, readable only by the custodian's
  interactive token
- a Password Manager item holding the wrapped root-key attachment (section 8.1, if Bill chooses
  option 3); its wrap passphrase is **not** stored in Bitwarden.
