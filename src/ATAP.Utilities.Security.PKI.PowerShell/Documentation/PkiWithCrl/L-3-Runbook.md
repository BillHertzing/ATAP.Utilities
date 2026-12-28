# L-3 runbook: PKI service accounts, Bitwarden access and the publisher token

PKI Senior Developer (S), Sprint 0017, UTAT022, 2026-11-30. Plan step L-3 in `Implementation-Plan.md`.

Tags: **[V]** checked today; **[A]** assumption; **[D]** Bill decides; **[B]** blocked.

Run every command block in an **elevated** PowerShell 7 shell on UTAT022, with normal profiles (no `-NoProfile`).
Each live block needs Bill's go at that step. Evidence goes under
`D:\ATAPArtifacts\AgentWork\Sprint0017\UTAT022\PkiDesign-20261129\Evidence\L-3\`. Evidence must never contain a
secret value, token, CMS content or task XML.

## Status at a glance

| Part | What | Needed before | Status |
| --- | --- | --- | --- |
| a | Bill creates the ten Bitwarden secrets | (c) | **Done.** All ten resolve, both service logins name the right account, and the `.A` copies equal the old unsuffixed secrets **[V: `Evidence\L-3-Preflight-SecretResolution.txt`, `Evidence\L-3-Preflight-SlotA-Copies.txt`]** |
| b | Bill grants `SvcInfraShared` read on the issuing secrets' project | (d) | Open. **Accepted risk (Bill, 2026-11-30):** the free plan has three projects, so all services that read a project can read every PKI secret in it, root passphrases included. Fixed on a paid plan (SC-0598) |
| c | Create `SvcPkiCrlServer` and `SvcPkiPublisher` with batch logon | L-8 | **Done 2026-11-30 07:50 (Bill's go).** Both accounts are enabled, the password never expires, and the user cannot change it. Both hold `SeBatchLogonRight` and not `SeServiceLogonRight`. Each password validates against its `<Account>.utat022` secret **[V: `Evidence\L-3\L-3c-Create.txt`, `L-3c-Verify.txt`, `L-3c-UserRights.txt`]** |
| d | Publisher's ReadOnly DPAPI token file (an `SvcInfraShared` token) | L-11 | **[B]** The bootstrap allowlist rejects `SvcPkiPublisher` (see d.1) |
| e | Validate as `SvcPkiPublisher` | L-11 | After (d) |

Related, also done: the DHCP reservation of 192.168.1.22 for UTAT022. Bill attests the router reservation exists, and
UTAT022 holds 192.168.1.22 from DHCP **[V: `Get-NetIPAddress`, 2026-11-30]**.

## b. Bitwarden project access (Bill, in the Bitwarden web app)

1. Decide which project holds the three issuing passphrases. **CI-Shared** fits best: the existing ReadOnly bootstrap
   already scopes service tokens to CI-Shared, and `SvcInfraShared` is the machine account those tokens belong to
   **[A: confirm in the Machine accounts page that `SvcInfraShared` has CI-Shared read]**.
   - `PKI.IssuingCA.Passphrase.ATAPConsulting.A`
   - `PKI.IssuingCA.Passphrase.ATAPFoundation.A`
   - `PKI.IssuingCA.Passphrase.HHERTZ.A`
2. **Deferred to a paid plan (SC-0598).** The intended control: move the five root passphrase secrets
   (`PKI.RootCA.Passphrase.*.A`/`.B`) and the two old unsuffixed ones into a project that **no machine account** can
   read. On the free plan Bill accepted the risk that machine accounts can read them (2026-11-30).
3. The two service logins, `SvcPkiCrlServer.utat022` and `SvcPkiPublisher.utat022`, can stay in either project. They are
   read only by you (when the accounts and tasks are created), never by the services.
4. Accepted risk (design D-16): `SvcProGet` also uses `SvcInfraShared`, so it can read the three issuing passphrases.

Evidence: a one-line note per project in `Evidence\L-3\L-3b-ProjectAccess.md` (project name, which secrets, which
machine accounts have access). Names only.

## c. Create the two local accounts

`New-LocalServiceAccount` (ATAP.Utilities.PowerShell 0.2.20, installed AllUsers **[V]**) reads the password field of
`<Account>.utat022` from Bitwarden, creates the account with a password that never expires and that the user cannot
change, and grants `SeBatchLogonRight`, which scheduled tasks with a stored password need. Every change is behind
`ShouldProcess` **[V: source and installed copy]**.

Dry run (already done; repeat just before the live run):

```powershell
Import-Module ATAP.Utilities.PowerShell -ErrorAction Stop
New-LocalServiceAccount -AccountName 'SvcPkiCrlServer' -FullName 'ATAP PKI CRL server' -Description 'ATAP PKI CRL server task account' -GrantSeBatchLogonRight -WhatIf
New-LocalServiceAccount -AccountName 'SvcPkiPublisher' -FullName 'ATAP PKI CRL publisher' -Description 'ATAP PKI CRL publisher task account' -GrantSeBatchLogonRight -WhatIf
```

Live (Bill's go):

```powershell
Import-Module ATAP.Utilities.PowerShell -ErrorAction Stop
$created = @(
  New-LocalServiceAccount -AccountName 'SvcPkiCrlServer' -FullName 'ATAP PKI CRL server' -Description 'ATAP PKI CRL server task account' -GrantSeBatchLogonRight
  New-LocalServiceAccount -AccountName 'SvcPkiPublisher' -FullName 'ATAP PKI CRL publisher' -Description 'ATAP PKI CRL publisher task account' -GrantSeBatchLogonRight
)
$created | Select-Object AccountName, UserCreated, UserAlreadyExisted, SeBatchLogonRight, Status |
  Format-Table -AutoSize | Out-String -Width 160 |
  Set-Content -LiteralPath 'D:\ATAPArtifacts\AgentWork\Sprint0017\UTAT022\PkiDesign-20261129\Evidence\L-3\L-3c-Create.txt'
```

Verify (read-only):

```powershell
Get-LocalUser -Name 'SvcPkiCrlServer', 'SvcPkiPublisher' |
  Select-Object Name, Enabled, PasswordExpires, UserMayChangePassword, Description |
  Format-Table -AutoSize | Out-String -Width 160 |
  Set-Content -LiteralPath 'D:\ATAPArtifacts\AgentWork\Sprint0017\UTAT022\PkiDesign-20261129\Evidence\L-3\L-3c-Verify.txt'
```

`Get-AccountsWithUserRight` (ATAP.Utilities.PowerShell 0.2.20) fails with "Cannot find an overload for
EnumerateAccountsWithUserRight" **[V, 2026-11-30]**. To check the rights, export the local policy with
`secedit /export /areas USER_RIGHTS` and look up each account's SID. That is what `L-3c-UserRights.txt` records.

Expected: both accounts enabled, `PasswordExpires` empty, `UserMayChangePassword` False, both listed with
`SeBatchLogonRight`. Neither gets `SeServiceLogonRight`: both run as scheduled tasks, not Windows services.

Failure effect and recovery: a failure before creation changes nothing. If an account is created but the grant fails,
re-run the same command: it is idempotent and only adds the missing right. A wrong password in Bitwarden shows up at L-8
or L-11 as a task-registration logon failure. To fix it, correct the secret and reset the local password from it; do not
delete the account.

The tasks themselves are registered later: the CRL server at L-8 (`Register-PkiCrlServer`) and the publisher at L-11
(`Register-PkiCrlPublisher`). Both read `<Account>.utat022` as JSON and refuse a value whose `username` is not the
run-as account **[V: PKI module Pester 145 passed]**.

## d. Publisher token file (an `SvcInfraShared` access token for `SvcPkiPublisher`)

The publisher runs unattended and reads the issuing passphrases with `Get-SecretATAP`, which uses the account's ReadOnly
DPAPI token file (NewComputerSetup §9.4). `SvcPkiCrlServer` needs no token.

### d.1 Blocker: the bootstrap allowlist **[B]**

`Resolve-BWSReadOnlyBootstrapIdentity` (ATAP.Utilities.BuildTooling.Secrets.PowerShell, private) accepts only
`SvcBuildMaster`, `SvcProGet`, `SvcSQLServer` (project CI-Shared) and `SvcAceOutpost` (project AceOutpost)
**[V: source, 2026-11-30]**. `New-BWSReadOnlyBootstrapEnvelope` and `Invoke-BWSReadOnlyTokenBootstrap` therefore
refuse `SvcPkiPublisher`. Unblocking it needs, in that module (not owned by the PKI chat; the coordinator assigns it):

- one allowlist entry, `'svcpkipublisher' = @{ SamAccountName = 'SvcPkiPublisher'; ProjectName = '<project from b>'; ApplicationId = $null }`;
- matching help and test updates (`BWSReadOnlyBootstrap.PolicyAdversarial.Tests.ps1` expects an exact allowlist);
- the NewComputerSetup §9.4 allowlist sentence;
- a patch release, pushed hop by hop, then an AllUsers install on UTAT022.

Do not work around the allowlist, for example by writing the DPAPI file by hand. The allowlist is the control that
decides which accounts may hold a token.

### d.2 Bill creates a dedicated access token

In the Bitwarden web app, open the `SvcInfraShared` machine account and create a **new** access token named
`SvcPkiPublisher.utat022`. A separate token can be revoked without affecting `SvcProGet`. Copy it once into the prompt
in d.4; never paste it into a file, chat or argument.

### d.3 Document-encryption certificate in the publisher's own store

The envelope is encrypted to a certificate whose private key is in `SvcPkiPublisher`'s `Cert:\CurrentUser\My`, with
the document-encryption EKU and the subject `CN=SvcPkiPublisher` **[V: `Invoke-BWSReadOnlyBootstrapWorker` and
`New-BWSReadOnlyBootstrapEnvelope`]**. There is no helper for this, so a one-shot task creates it while running as the
account. The task loads the account's profile because it logs on with a password **[A]**.

```powershell
$account = "$env:COMPUTERNAME\SvcPkiPublisher"
$bootstrapDirectory = 'C:\ProgramData\ATAP\PKI\Bootstrap'
$certificatePath = Join-Path $bootstrapDirectory 'SvcPkiPublisher.cer'
New-Item -ItemType Directory -Path $bootstrapDirectory -Force | Out-Null
$acl = Get-Acl -LiteralPath $bootstrapDirectory
$acl.AddAccessRule([System.Security.AccessControl.FileSystemAccessRule]::new($account, 'Modify', 'ContainerInherit,ObjectInherit', 'None', 'Allow'))
Set-Acl -LiteralPath $bootstrapDirectory -AclObject $acl

$script = @"
`$c = New-SelfSignedCertificate -Type DocumentEncryptionCert -Subject 'CN=SvcPkiPublisher' -KeyAlgorithm RSA -KeyLength 3072 -KeyExportPolicy NonExportable -CertStoreLocation 'Cert:\CurrentUser\My' -NotAfter (Get-Date).AddYears(2)
Export-Certificate -Cert `$c -FilePath '$certificatePath' -Type CERT | Out-Null
"@
$encoded = [Convert]::ToBase64String([Text.Encoding]::Unicode.GetBytes($script))
$pwsh = (Get-Command pwsh -CommandType Application | Select-Object -First 1).Source
$action = New-ScheduledTaskAction -Execute $pwsh -Argument "-NoLogo -NonInteractive -EncodedCommand $encoded"
$password = Get-SecretATAP -SecretName 'SvcPkiPublisher.utat022' -SecretField 'password' -SecretStoreType 'BitwardenSecretsManager'
try {
  Register-ScheduledTask -TaskPath '\ATAP\' -TaskName 'PkiPublisherDocEncCert' -Action $action -User $account -Password $password -RunLevel Limited -WhatIf
  # Live: run the same line without -WhatIf, then:
  # Start-ScheduledTask -TaskPath '\ATAP\' -TaskName 'PkiPublisherDocEncCert'
  # while ((Get-ScheduledTask -TaskPath '\ATAP\' -TaskName 'PkiPublisherDocEncCert').State -eq 'Running') { Start-Sleep -Seconds 2 }
  # (Get-ScheduledTaskInfo -TaskPath '\ATAP\' -TaskName 'PkiPublisherDocEncCert').LastTaskResult   # expect 0
} finally {
  $password = $null
  # Live: Unregister-ScheduledTask -TaskPath '\ATAP\' -TaskName 'PkiPublisherDocEncCert' -Confirm:$false
}
$cer = [System.Security.Cryptography.X509Certificates.X509Certificate2]::new($certificatePath)
"Subject=$($cer.Subject) Thumbprint=$($cer.Thumbprint) NotAfter=$($cer.NotAfter.ToString('yyyy-MM-dd'))" |
  Set-Content -LiteralPath 'D:\ATAPArtifacts\AgentWork\Sprint0017\UTAT022\PkiDesign-20261129\Evidence\L-3\L-3d-DocEncCert.txt'
```

### d.4 Envelope and bootstrap (after d.1 ships)

This follows NewComputerSetup §9.4.1 and §9.4.2, with the service-logon credential built from the Bitwarden secret, not
typed.

```powershell
$accountName = '.\SvcPkiPublisher'
$certificatePath = 'C:\ProgramData\ATAP\PKI\Bootstrap\SvcPkiPublisher.cer'
$envelope = 'C:\ProgramData\ATAP\PKI\Bootstrap\SvcPkiPublisher-bootstrap.cms'
$token = Read-Host 'SvcInfraShared access token for SvcPkiPublisher.utat022' -AsSecureString

New-BWSReadOnlyBootstrapEnvelope -AccountName $accountName -AccessToken $token -RecipientCertificatePath $certificatePath -OutputPath $envelope -WhatIf
# Review: ProjectName and TokenPurpose=ReadOnly, the intended account, no state change. Then, with Bill's go:

$plain = Get-SecretATAP -SecretName 'SvcPkiPublisher.utat022' -SecretField 'password' -SecretStoreType 'BitwardenSecretsManager'
$serviceLogonCredential = [pscredential]::new("$env:COMPUTERNAME\SvcPkiPublisher", (ConvertTo-SecureString -String $plain -AsPlainText -Force))
$plain = $null
try {
  $envelopeResult = New-BWSReadOnlyBootstrapEnvelope -AccountName $accountName -AccessToken $token -RecipientCertificatePath $certificatePath -OutputPath $envelope
  $bootstrap = Invoke-BWSReadOnlyTokenBootstrap -AccountName $accountName -ServiceLogonCredential $serviceLogonCredential `
    -EnvelopePath $envelopeResult.EnvelopePath -CertificateThumbprint $envelopeResult.CertificateThumbprint
} finally {
  if (Test-Path -LiteralPath $envelope) { Remove-Item -LiteralPath $envelope -Force }
  $serviceLogonCredential = $null
  $token = $null
}
```

Record only the account, host, project, purpose, module version, operation ID, status, and the DPAPI file path and hash
(§9.4.3). Write it to `Evidence\L-3\L-3d-Bootstrap.txt`.

## e. Validate as `SvcPkiPublisher`

A one-shot task running as the account writes only True/False results:

```powershell
$account = "$env:COMPUTERNAME\SvcPkiPublisher"
$resultPath = 'C:\ProgramData\ATAP\PKI\Bootstrap\L-3e-Result.txt'
$script = @"
`$r = [ordered]@{}
try { `$c = Get-BWSAccessToken -TokenPurpose ReadOnly; `$r.TokenShape = (`$c.UserName -eq 'BWS_ACCESS_TOKEN') } catch { `$r.TokenShape = `$false }
try { `$v = Get-SecretATAP -SecretName 'PKI.IssuingCA.Passphrase.ATAPFoundation.A' -SecretStoreType 'BitwardenSecretsManager' -ErrorAction Stop; `$r.IssuingReadable = -not [string]::IsNullOrWhiteSpace(`$v) } catch { `$r.IssuingReadable = `$false } finally { `$v = `$null }
try { `$v = Get-SecretATAP -SecretName 'PKI.RootCA.Passphrase.ATAPFoundation.B' -SecretStoreType 'BitwardenSecretsManager' -ErrorAction Stop; `$r.RootReadable = -not [string]::IsNullOrWhiteSpace(`$v) } catch { `$r.RootReadable = `$false } finally { `$v = `$null }
(`$r.GetEnumerator() | ForEach-Object { "`$(`$_.Key)=`$(`$_.Value)" }) -join ' ' | Set-Content -LiteralPath '$resultPath'
"@
# Register, start, wait and unregister exactly as in d.3 (task name 'PkiPublisherValidate'), then:
Get-Content -LiteralPath $resultPath |
  Set-Content -LiteralPath 'D:\ATAPArtifacts\AgentWork\Sprint0017\UTAT022\PkiDesign-20261129\Evidence\L-3\L-3e-Validate.txt'
Remove-Item -LiteralPath $resultPath
```

Pass on the free plan: `TokenShape=True IssuingReadable=True`. `RootReadable=True` is expected, and is the accepted
risk recorded in (b) and SC-0598. On a paid plan, after the move, the pass condition becomes `RootReadable=False`.

## Clean-up after L-3

Remove `C:\ProgramData\ATAP\PKI\Bootstrap\SvcPkiPublisher.cer` once (e) passes. Keep the certificate in the account's
store: re-running the bootstrap with `-Force` (repair) needs it.
