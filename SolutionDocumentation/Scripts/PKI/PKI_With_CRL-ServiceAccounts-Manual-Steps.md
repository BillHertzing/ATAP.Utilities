# PKI_With_CRL: service accounts, manual PowerShell steps (plan step L-3)

First written 2026-11-30 for UTAT022 (Sprint 0017). Moved into the repository on 2026-11-30 so the steps to rebuild
the two PKI service accounts are kept under Git.

Run each block in an **elevated** PowerShell 7 window on the target host, with your normal profile. Never paste a
secret or token into a file, chat or command argument.

Set the evidence folder once per window. Point it at the current task folder under ATAP Artifacts; the value below is
the Sprint 0017 folder on UTAT022.

```powershell
$evidenceDirectory = 'D:\ATAPArtifacts\AgentWork\Sprint0017\UTAT022\PkiDesign-20261129\Evidence\L-3'
New-Item -ItemType Directory -Path $evidenceDirectory -Force | Out-Null
```

## Parts of L-3

| Part | What | State on UTAT022, 2026-11-30 |
| --- | --- | --- |
| c | The two local accounts `SvcPkiCrlServer` and `SvcPkiPublisher` | Built 2026-11-30 07:50 and re-checked: both enabled, password never expires, user cannot change it |
| b | `SvcInfraShared` read access to the issuing passphrases | Bill's step, in the Bitwarden web app (step 2) |
| d.3 | The publisher's document-encryption certificate | Runnable (step 3) |
| d.1 | The bootstrap allowlist entry for `SvcPkiPublisher` (BuildTooling.Secrets 0.1.4, V-8) | Blocked until V-8 has an owner |
| d.4, e | The publisher's token file, then a check run as the account | After d.1 ships |

## 1. Check the accounts, and rebuild them if needed

Read-only check:

```powershell
Get-LocalUser -Name 'SvcPkiCrlServer', 'SvcPkiPublisher' |
  Select-Object Name, Enabled, PasswordExpires, UserMayChangePassword, Description | Format-Table -AutoSize
```

Expected: both `Enabled = True`, `PasswordExpires` empty, `UserMayChangePassword = False`.

To build them from scratch, for example on another host, use the commands below. They are idempotent: run them with
`-WhatIf` first, then without.

```powershell
Import-Module ATAP.Utilities.PowerShell -ErrorAction Stop
New-LocalServiceAccount -AccountName 'SvcPkiCrlServer' -FullName 'ATAP PKI CRL server' -Description 'ATAP PKI CRL server task account' -GrantSeBatchLogonRight -WhatIf
New-LocalServiceAccount -AccountName 'SvcPkiPublisher' -FullName 'ATAP PKI CRL publisher' -Description 'ATAP PKI CRL publisher task account' -GrantSeBatchLogonRight -WhatIf
```

`New-LocalServiceAccount` reads each password from the Bitwarden secret `<Account>.<host>` (for example
`SvcPkiPublisher.utat022`), so that secret must exist first. It grants `SeBatchLogonRight` only, not
`SeServiceLogonRight`.

## 2. Bitwarden project access (web app, no PowerShell)

1. In Bitwarden Secrets Manager, put the three issuing passphrases in **CI-Shared**:
   - `PKI.IssuingCA.Passphrase.ATAPConsulting.A`
   - `PKI.IssuingCA.Passphrase.ATAPFoundation.A`
   - `PKI.IssuingCA.Passphrase.HHERTZ.A`
2. Under **Machine accounts**, open `SvcInfraShared` and confirm it has **Can read** on CI-Shared.
3. Record it, names only:

```powershell
@"
Project CI-Shared holds PKI.IssuingCA.Passphrase.ATAPConsulting.A, .ATAPFoundation.A, .HHERTZ.A.
Machine account SvcInfraShared: Can read (confirmed in the web app, $(Get-Date -Format 'yyyy-MM-dd')).
"@ | Set-Content -LiteralPath (Join-Path $evidenceDirectory 'L-3b-ProjectAccess.md')
```

## 3. The publisher's document-encryption certificate (d.3)

A one-shot scheduled task runs as `SvcPkiPublisher`. It creates a non-exportable RSA-3072 document-encryption
certificate in that account's `CurrentUser\My` store and exports only the public `.cer` file. The task is removed
afterwards. The account's password comes from Bitwarden and is never displayed.

```powershell
$ErrorActionPreference = 'Stop'
$account            = "$env:COMPUTERNAME\SvcPkiPublisher"
$passwordSecretName = "SvcPkiPublisher.$($env:COMPUTERNAME.ToLowerInvariant())"
$bootstrapDirectory = 'C:\ProgramData\ATAP\PKI\Bootstrap'
$certificatePath    = Join-Path $bootstrapDirectory 'SvcPkiPublisher.cer'
$taskName           = 'PkiPublisherDocEncCert'

New-Item -ItemType Directory -Path $bootstrapDirectory -Force | Out-Null
$acl = Get-Acl -LiteralPath $bootstrapDirectory
$acl.AddAccessRule([System.Security.AccessControl.FileSystemAccessRule]::new($account, 'Modify', 'ContainerInherit,ObjectInherit', 'None', 'Allow'))
Set-Acl -LiteralPath $bootstrapDirectory -AclObject $acl

$script = @"
`$c = New-SelfSignedCertificate -Type DocumentEncryptionCert -Subject 'CN=SvcPkiPublisher' -KeyAlgorithm RSA -KeyLength 3072 -KeyExportPolicy NonExportable -CertStoreLocation 'Cert:\CurrentUser\My' -NotAfter (Get-Date).AddYears(2)
Export-Certificate -Cert `$c -FilePath '$certificatePath' -Type CERT | Out-Null
"@
$encoded = [Convert]::ToBase64String([Text.Encoding]::Unicode.GetBytes($script))
$pwsh    = (Get-Command pwsh -CommandType Application | Select-Object -First 1).Source
$action  = New-ScheduledTaskAction -Execute $pwsh -Argument "-NoLogo -NonInteractive -EncodedCommand $encoded"
$password = Get-SecretATAP -SecretName $passwordSecretName -SecretField 'password' -SecretStoreType 'BitwardenSecretsManager'
try {
  Register-ScheduledTask -TaskPath '\ATAP\' -TaskName $taskName -Action $action -User $account -Password $password -RunLevel Limited | Out-Null
  $password = $null
  Start-ScheduledTask -TaskPath '\ATAP\' -TaskName $taskName
  Start-Sleep -Seconds 3
  while ((Get-ScheduledTask -TaskPath '\ATAP\' -TaskName $taskName).State -eq 'Running') { Start-Sleep -Seconds 2 }
  'LastTaskResult (expect 0): ' + (Get-ScheduledTaskInfo -TaskPath '\ATAP\' -TaskName $taskName).LastTaskResult
} finally {
  $password = $null
  Unregister-ScheduledTask -TaskPath '\ATAP\' -TaskName $taskName -Confirm:$false -ErrorAction SilentlyContinue
}

$cer = [System.Security.Cryptography.X509Certificates.X509Certificate2]::new($certificatePath)
$line = "Subject=$($cer.Subject) Thumbprint=$($cer.Thumbprint) NotAfter=$($cer.NotAfter.ToString('yyyy-MM-dd')) EKU=$(($cer.Extensions | Where-Object { $_.Oid.Value -eq '2.5.29.37' }).Format($false))"
$line | Set-Content -LiteralPath (Join-Path $evidenceDirectory 'L-3d-DocEncCert.txt')
$line
```

Expected: `LastTaskResult (expect 0): 0`, then a line with `Subject=CN=SvcPkiPublisher`, a thumbprint, a date two years
out and the Document Encryption EKU.

If it fails:

- **Logon failure (0x8007052E) at registration:** the Bitwarden password does not match the local account. Reset the
  local password from the secret; do not delete the account.
- **Non-zero LastTaskResult:** the certificate was not made. Re-run the block. It creates a new certificate each time,
  so extra certificates may need removing from the account's store afterwards.

Keep `SvcPkiPublisher.cer` in place: d.4 needs it. Remove it after step e passes.

## 4. After d.1 ships

d.4 (envelope and token bootstrap) and e (validation as `SvcPkiPublisher`) follow `L-3-Runbook.md` §d.4 and §e. In
Sprint 0017 that runbook is in the PKI design folder under ATAP Artifacts
(`AgentWork\Sprint0017\UTAT022\PkiDesign-20261129\`). In d.2 you create a new `SvcInfraShared` access token named
`SvcPkiPublisher.<host>`, and you type it only at the `Read-Host` prompt.
