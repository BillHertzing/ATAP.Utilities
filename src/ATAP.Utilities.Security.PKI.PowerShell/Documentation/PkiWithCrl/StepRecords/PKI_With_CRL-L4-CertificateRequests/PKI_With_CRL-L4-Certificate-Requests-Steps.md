# PKI_With_CRL: L-4 certificate requests, steps for Bill (UTAT022), 2026-11-30

Status: **run 2026-11-30 by the PKI S chat on Bill's go** ("Yes, create them"), with the scripts
`Invoke-L4-Step1..4-*.ps1` in this folder; result in `Evidence\L-4\L-4-Check.txt`. Each step needs Bill's go. Nothing here touches a root key or the existing R1 CA trees.

L-4 makes six private keys and six certificate signing requests (CSRs). The root ceremony (L-5) signs the CSRs.
No key leaves UTAT022.

| # | CA | Key | Made with | Key location |
| --- | --- | --- | --- | --- |
| 1 | `ATAP Consulting Issuing CA R2-1` | ECDSA P-384, AES-256 encrypted PEM | `New-PkiIssuingCARequest` | `C:\ProgramData\ATAP\PKI\CA\consulting\issuing-r2-1\private\` |
| 2 | `ATAP Foundation Issuing CA R2-1` | same | same | `...\CA\foundation\issuing-r2-1\private\` |
| 3 | `HHERTZ Issuing CA R1-1` | same | same | `...\CA\hhertz\issuing-r1-1\private\` |
| 4 | `ATAP Foundation Interception CA R2-UTAT022` | RSA-3072, CNG, non-exportable | `certreq -new` | `LocalMachine\My` |
| 5 | Foundation device issuing CA, Production | RSA-3072, CNG, non-exportable | `certreq -new` | `LocalMachine\My` |
| 6 | Foundation device issuing CA, non-Production | RSA-3072, CNG, non-exportable | `certreq -new` | `LocalMachine\My` |

Issuing CA keys are PEM files because OpenSSL must read them to sign (design §4.1). The other three are Windows keys
that cannot be exported; the services that use them get read access at L-6, not now.

Run everything in an **elevated** PowerShell 7 window on UTAT022 with your normal profile. Never paste a passphrase.

## 0. Set up the window

```powershell
$ErrorActionPreference = 'Stop'
Import-Module ATAP.Utilities.Security.PKI.PowerShell -RequiredVersion 0.1.6
$caBase   = 'C:\ProgramData\ATAP\PKI\CA'
$requests = 'C:\ProgramData\ATAP\PKI\Requests'
$evidence = 'D:\ATAPArtifacts\AgentWork\Sprint0017\UTAT022\PkiDesign-20261129\Evidence\L-4'
New-Item -ItemType Directory -Path $evidence -Force | Out-Null
```

## 1. Create the CA folders with a restricted ACL

`C:\ProgramData` lets ordinary users read by default. The CA tree must not. This step makes the folders and limits
them to Administrators, SYSTEM and (read only) `SvcPkiPublisher`, which signs CRLs from L-11.

```powershell
$stems = @(
  @{ Org = 'consulting'; Stem = 'issuing-r2-1' }
  @{ Org = 'foundation'; Stem = 'issuing-r2-1' }
  @{ Org = 'hhertz';     Stem = 'issuing-r1-1' }
)
foreach ($path in @($caBase, $requests) + ($stems | ForEach-Object { Join-Path $caBase "$($_.Org)\$($_.Stem)\private" })) {
  New-Item -ItemType Directory -Path $path -Force | Out-Null
}
foreach ($root in @($caBase, $requests)) {
  $acl = [System.Security.AccessControl.DirectorySecurity]::new()
  $acl.SetAccessRuleProtection($true, $false)
  $inherit = 'ContainerInherit,ObjectInherit'
  $acl.AddAccessRule([System.Security.AccessControl.FileSystemAccessRule]::new('BUILTIN\Administrators', 'FullControl', $inherit, 'None', 'Allow'))
  $acl.AddAccessRule([System.Security.AccessControl.FileSystemAccessRule]::new('NT AUTHORITY\SYSTEM', 'FullControl', $inherit, 'None', 'Allow'))
  if ($root -eq $caBase) {
    $acl.AddAccessRule([System.Security.AccessControl.FileSystemAccessRule]::new("$env:COMPUTERNAME\SvcPkiPublisher", 'ReadAndExecute', $inherit, 'None', 'Allow'))
  }
  Set-Acl -LiteralPath $root -AclObject $acl
}
(Get-Acl -LiteralPath $caBase).Access | Select-Object IdentityReference, FileSystemRights, IsInherited |
  Format-Table -AutoSize | Out-String | Set-Content -LiteralPath (Join-Path $evidence 'L-4-CaBase-Acl.txt')
```

Expected: three or four rules, none inherited, no `Users` or `Authenticated Users`.

## 2. The three issuing CA keys and CSRs

Each call reads that CA's `.A` passphrase from Bitwarden into a short-lived, ACL-restricted file, which is
zero-overwritten and deleted when the call ends. Run once with `-WhatIf`, then without (it asks you to confirm each).

```powershell
$issuing = @(
  @{ Org = 'consulting'; Stem = 'issuing-r2-1'; CN = 'ATAP Consulting Issuing CA R2-1'; O = 'ATAP Consulting'; Secret = 'PKI.IssuingCA.Passphrase.ATAPConsulting.A' }
  @{ Org = 'foundation'; Stem = 'issuing-r2-1'; CN = 'ATAP Foundation Issuing CA R2-1'; O = 'ATAP Foundation'; Secret = 'PKI.IssuingCA.Passphrase.ATAPFoundation.A' }
  @{ Org = 'hhertz';     Stem = 'issuing-r1-1'; CN = 'HHERTZ Issuing CA R1-1';          O = 'HHERTZ';          Secret = 'PKI.IssuingCA.Passphrase.HHERTZ.A' }
)
$results = foreach ($ca in $issuing) {
  $dir = Join-Path $caBase "$($ca.Org)\$($ca.Stem)"
  New-PkiIssuingCARequest -DistinguishedNameHash (New-DistinguishedNameHash -CN $ca.CN -O $ca.O -C 'US') `
    -EncryptedPrivateKeyPath (Join-Path $dir "private\$($ca.Stem).key.pem") `
    -CertificateRequestPath (Join-Path $requests "$($ca.Org)-$($ca.Stem).csr") `
    -PassPhraseSecretName $ca.Secret -WhatIf
}
```

Then the same block without `-WhatIf`. Record the results (paths and CSR hashes only):

```powershell
$results | Format-List | Out-String | Set-Content -LiteralPath (Join-Path $evidence 'L-4-IssuingCsrs.txt')
```

## 3. The interception CA and the two device CA requests

`certreq` creates each key in the machine store, marked non-exportable, and writes the CSR. The subjects for 5 and 6
are **proposed** (see "Decisions before running" below).

```powershell
$windowsRequests = @(
  @{ File = 'foundation-interception-r2-utat022'; Subject = 'CN=ATAP Foundation Interception CA R2-UTAT022, OU=AceOutpost, O=ATAP Foundation, C=US' }
  @{ File = 'foundation-device-production-r2-1';  Subject = 'CN=ATAP Foundation Device Issuing CA R2-Production, OU=AceCommander, O=ATAP Foundation, C=US' }
  @{ File = 'foundation-device-nonproduction-r2-1'; Subject = 'CN=ATAP Foundation Device Issuing CA R2-NonProduction, OU=AceCommander, O=ATAP Foundation, C=US' }
)
foreach ($r in $windowsRequests) {
  $inf = Join-Path $requests "$($r.File).inf"
  $csr = Join-Path $requests "$($r.File).csr"
  @"
[Version]
Signature = "`$Windows NT`$"

[NewRequest]
Subject = "$($r.Subject)"
KeyAlgorithm = RSA
KeyLength = 3072
HashAlgorithm = SHA384
Exportable = FALSE
MachineKeySet = TRUE
ProviderName = "Microsoft Software Key Storage Provider"
KeyUsage = "CERT_KEY_CERT_SIGN_KEY_USAGE | CERT_CRL_SIGN_KEY_USAGE"
KeyUsageProperty = "NCRYPT_ALLOW_SIGNING_FLAG"
RequestType = PKCS10
FriendlyName = "$($r.File)"
"@ | Set-Content -LiteralPath $inf -Encoding ascii
  certreq.exe -new -q -machine $inf $csr
  if ($LASTEXITCODE -ne 0) { throw "certreq failed for $($r.File): $LASTEXITCODE" }
}
```

Each request leaves a pending entry in `Cert:\LocalMachine\REQUEST`. That is expected: L-6 runs `certreq -accept`
on the signed certificate, which joins it to the key.

## 4. Check the results

```powershell
$openssl = (Get-Command openssl -CommandType Application).Source
$check = foreach ($csr in Get-ChildItem -LiteralPath $requests -Filter '*.csr') {
  $subject = & $openssl req -in $csr.FullName -noout -subject -nameopt RFC2253
  $verify  = & $openssl req -in $csr.FullName -noout -verify 2>&1
  $key     = (& $openssl req -in $csr.FullName -noout -text | Select-String 'Public Key Algorithm|Public-Key|ASN1 OID') -join ' | '
  '{0}: {1} | {2} | {3} | SHA256 {4}' -f $csr.Name, $subject, ($verify -join ' '), $key.Trim(), (Get-FileHash -LiteralPath $csr.FullName).Hash
}
$keys = foreach ($ca in $issuing) {
  $pem = Join-Path $caBase "$($ca.Org)\$($ca.Stem)\private\$($ca.Stem).key.pem"
  '{0}: first line {1}' -f $pem, (Get-Content -LiteralPath $pem -TotalCount 1)
}
$secretsLeft = Get-ChildItem -LiteralPath $caBase -Recurse -File | Where-Object { $_.Name -notlike '*.key.pem' }
$pending = Get-ChildItem Cert:\LocalMachine\REQUEST | Select-Object Subject, Thumbprint
@($check; ''; $keys; ''; "Other files under the CA tree: $(@($secretsLeft).Count)"; ''; ($pending | Format-Table | Out-String)) |
  Set-Content -LiteralPath (Join-Path $evidence 'L-4-Check.txt')
Get-Content -LiteralPath (Join-Path $evidence 'L-4-Check.txt')
```

Expected:

- Six CSRs, each `verify OK` (OpenSSL may print `Certificate request self-signature verify OK`).
- Three CSRs with an EC P-384 key (`secp384r1`), three with an RSA 3072-bit key.
- Each issuing key's first line is `-----BEGIN ENCRYPTED PRIVATE KEY-----`.
- `Other files under the CA tree: 0`: no passphrase file was left behind.
- Three pending requests in `LocalMachine\REQUEST` with the three Windows subjects.

## If something fails

- **An issuing call fails part way:** delete that CA's `.key.pem` and `.csr` and re-run only that entry. The key has
  never been used, so nothing else depends on it.
- **A `certreq` call fails:** fix the cause and re-run that entry. Delete any orphan pending request for that subject
  from `Cert:\LocalMachine\REQUEST` first, so L-6 accepts against the right key.
- **A transient passphrase file is left in a `private\` folder** (the check reports more than 0 other files): tell me.
  Do not open it. It is overwritten and deleted with the module's own cleanup.

## Decisions before running

1. **Device CA subjects (5, 6).** `ATAP Foundation Device Issuing CA R2-Production` and `...R2-NonProduction`,
   `OU=AceCommander`, `O=ATAP Foundation`, `C=US`. The CN keeps the generation marker, like the other CAs (Bill,
   2026-11-30).
2. **Device CA key read (L-6, not now).** See the device CA recommendation from the PKI S chat, 2026-11-30.
