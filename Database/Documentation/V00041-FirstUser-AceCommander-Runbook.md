# V00041 runbook: first user, AceCommander service and first password

Draft 2026-12-01, for a tier database after the V00041 package is applied to it through BuildMaster. These steps are
not part of the migration. Run each step separately under the approval for that tier database.

## Who runs it and where

- Run every SQL step as the database owner: your own Windows login, `UTAT022\whertzing`. None of the procedures has a
  grant, so AceCommander and every other account are refused.
- Use PowerShell 7 with your normal profile, and `Invoke-DbaQuery` (dbatools) against the tier's instance and database.
- Do one tier at a time, lowest first. The examples use Experimental:

  | Setting | Example value |
  | --- | --- |
  | Instance | `UTAT022\EXPWHERTZING` |
  | Database | `ATAPUtilities` |
  | Service account | `UTAT022\SvcAceCExperimental` |

- Service accounts by tier come from one place: `Resolve-AceCommanderServiceAccount` in the Ace repository
  (`AceCommander\Deployment\Resolve-AceCommanderServiceAccount.ps1`, 2026-12-02). The host is the SQL Server host the
  tier database runs on; the function accepts only UTAT022, UTAT01, NCAT016 and NCAT040. On UTAT022 it gives:

  | Tier | Service account | Windows service |
  | --- | --- | --- |
  | Experimental | `UTAT022\SvcAceCExperimental` | `ServiceAceCommanderExperimental` |
  | Development | `UTAT022\SvcAceCDevelopment` | `ServiceAceCommanderDevelopment` |
  | Integration | `UTAT022\SvcAceCIntegration` | `ServiceAceCommanderIntegration` |
  | QA | `UTAT022\SvcAceCQA` | `ServiceAceCommanderQA` |
  | Production | `UTAT022\SvcAceCommander` | `AceCommanderService` |

  If this table and the function ever differ, the function is right.

- Use the [V00041 identity record](../Powershell/AceV6BootstrapIdentity.json) for steps 1 and 2. It binds the same
  person, household and UTAT022 host to `ATAPUtilities` on each of the five tier instances of UTAT022.
  Integration, QA and Production require an approved identity binding before using this workflow. The record names the
  target; it is not that approval, which is given for each tier and each step.
- Keep the service, Windows binding and enrollment request IDs in that tier's evidence folder. Reuse the recorded
  inputs on an approved repeat. The stored procedures return `ExactReplay` for an exact repeat and refuse conflicting
  existing data.

## Fixed values (V00041)

These are fixed in the migration. AceCommander's credential-profile configuration (step 6) must use the same ones.

| Setting | Value |
| --- | --- |
| Comparison profile (`passwordProfile`) | `atap-hmac-sha256-argon2id-v1` |
| Password hashing | Argon2id v19, `m=65536,t=3,p=4` (`passwordTransform` `utf8-hmac-sha256-argon2id-v19-m65536-t3-p4-v1`) |
| Pepper version | 1 |
| Sign-in attempt lifetime | 120 seconds |
| Lockout | 5 failures within 900 seconds locks the account for 900 seconds |
| Lookup-key revision | `l1` (the runbook's choice; it must match the profile configuration) |

## Step 1. The first user

`Ace.BootstrapFirstUser` creates the account, person, organization, primary membership and Owner role. It creates
these rows only while the database has no user. Use the five IDs already recorded for Bill Hertzing and the
Hertzing Household. Since V00060 the step also creates ATAP Consulting and ATAP Foundation, but only when the household has the
recorded ID `dcb6f98f-b069-4900-bacd-279ff0f081fd`; the helper below always uses it.

```powershell
$utilitiesRoot = '<ATAP.Utilities worktree root>'
. (Join-Path $utilitiesRoot 'Database\Powershell\Invoke-AceV6IdentityBootstrap.ps1')
$tier = 'Experimental' # or 'Development', 'Integration', 'QA', 'Production'
Invoke-AceV6BootstrapFirstUser -Tier $tier -WhatIf
```

After Bill approves step 1 for that tier, replace `-WhatIf` with `-Confirm`. Expect `Disposition = Created` or
`ExactReplay`. If the procedure refuses conflicting existing rows, stop for review before proceeding to step 2.
Then confirm that `Ace.Organization` holds both ATAP organizations; a skipped seed is not reported as an error.

## Step 2. The host UTAT022

`Ace.RegisterHost` creates the recorded UTAT022 host and Active Owner link to the same household. Use the tier
from step 1 after it returns `Created` or `ExactReplay`. If starting a fresh shell, load the same helper and set the
same tier again.

```powershell
Invoke-AceV6RegisterHost -Tier $tier -WhatIf
```

After Bill separately approves step 2 for that tier, replace `-WhatIf` with `-Confirm`. Expect `Created` or
`ExactReplay`. A conflict stops the run. Preserve the existing rows and recorded IDs for review.

## Step 3. The AceCommander service

`Ace.RegisterAceCommanderService` does five things:

1. It creates the database user for the tier's service account.
2. It puts that user in the `AceCommanderService` role.
3. It records the `Ace.AceCommanderService` row.
4. It creates the catalog generation.
5. It writes the sign-in setup with the fixed values.

The service account must already exist as an enabled Windows login on the instance. It must not be sysadmin. Take the
account and the service name from `Resolve-AceCommanderServiceAccount`; never type them. Replace
`${SPRINT_WORKTREE_PATH_ACE}` with the Ace sprint worktree path (or the stable Ace path after the sprint).

Before running step 3, read the fixed `HostId` and `UserId` for the same target tier through
`Get-AceV6BootstrapIdentity`. The resolver does no SQL work. Use these IDs as the host and registered-by user for
H35. Mint and record one separate `AceCommanderServiceId` for the target tier's service on its first registration.
Reuse that tier's recorded service ID on a repeat.

```powershell
. "${SPRINT_WORKTREE_PATH_ACE}\AceCommander\Deployment\Resolve-AceCommanderServiceAccount.ps1"
$identity = Get-AceV6BootstrapIdentity -Tier $tier
$i = $identity.SqlInstance
$db = $identity.Database
$ids = @{
    UserId = $identity.UserId
    OrganizationId = $identity.OrganizationId
    HostId = $identity.HostId
    AceCommanderServiceId = [guid] '<recorded service ID for this tier>'
}
$svc = Resolve-AceCommanderServiceAccount -TierCode $tier -HostName 'UTAT022'
Invoke-DbaQuery -SqlInstance $i -Database $db -SqlParameter @{ A = $ids.AceCommanderServiceId; H = $ids.HostId
    T = $tier; S = $svc.ServiceName; N = $svc.Account; U = $ids.UserId } -Query "EXEC Ace.RegisterAceCommanderService @A, @H,
    @T, @S, @N, @U;"
```

Record the returned `CatalogGenerationId`. AceCommander's configuration (step 6) needs it.

From V00043 on, the `AceCommanderService` role may have exactly one member, this account, and the database may have
only one registered AceCommander service. Step 3 refuses and changes nothing when:

- `63617`: an AceCommander service is already registered here for another tier;
- `63618`: the role already has another member: another user, a Windows group or a nested role. The message gives the
  count, not the names.

A repeat of step 3 with the same values checks the same things, and puts the account back in the role if it was
removed.

### Step 3a. Check the membership

After step 3, and after every database deploy, run the read-only check over an operator (database owner) connection.
It writes a new JSON evidence file each time and throws when a condition fails:

```powershell
. "${SPRINT_WORKTREE_PATH_ACE}\AceCommander\Deployment\Test-AceCommanderServiceRoleMembership.ps1"
Test-AceCommanderServiceRoleMembership -SecretName '<operator connection SecretName>' -TierCode $tier -OutputPath '<evidence folder>'
```

It passes only when there is exactly one active `Ace.AceCommanderService` row for the tier, its account is the one
`Resolve-AceCommanderServiceAccount` gives for the SQL Server host, the role's only member is that Windows user
(directly, matched by SID), and its login is enabled.

### Step 3b. If the role has another member

Never remove a member without Bill's own yes for that database.

1. Run step 3a and keep its evidence (the "before" file names every member).
2. Find out how the member was added, and record it in the evidence folder.
3. With Bill's yes, as the database owner: `ALTER ROLE [AceCommanderService] DROP MEMBER [<member name>];`
4. Run step 3a again and keep the "after" file.

If the wrong account was registered, or a row exists for another tier, there is no forward fix yet: rows are never
deleted (63616) and no procedure retires one. Stop that tier's AceCommander service and tell Bill.

## Step 4. Your Windows account on UTAT022

`Ace.BindLocalAccount` links the first user to your Windows account and records it as checked by you. Read the SID on
UTAT022 itself:

```powershell
$sid = ([System.Security.Principal.NTAccount]::new('UTAT022\whertzing')).Translate([System.Security.Principal.SecurityIdentifier]).Value
$ids.BindingId = [guid]::NewGuid(); $ids.BindingStateId = [guid]::NewGuid()
$observation = "Checked in person on UTAT022 by Bill Hertzing, $([DateTime]::UtcNow.ToString('yyyy-MM-dd'))"
Invoke-DbaQuery -SqlInstance $i -Database $db -SqlParameter @{ B = $ids.BindingId; S = $ids.BindingStateId; U = $ids.UserId
    H = $ids.HostId; Sid = $sid; Obs = $observation } -Query "EXEC Ace.BindLocalAccount @B, @S, @U, @H, @Sid,
    N'UTAT022\whertzing', @Obs, @U, N'V00041 runbook, step 4';"
```

Keep `$observation` exactly as written. The grant file (step 7) must repeat it character for character.

## Step 5. Secrets (Bill creates these in Bitwarden Secrets Manager)

Three new secrets per tier. Each value is 32 random bytes, written as standard padded base64 (44 characters).
Suggested names, in the existing `AceCommander.<Tier>.` family:

| Secret name | What it is |
| --- | --- |
| `AceCommander.Experimental.EmailLookupKey.l1` | The key that turns an email address into the stored lookup key. |
| `AceCommander.Experimental.PasswordPepper.v1` | The pepper mixed into every password hash. |
| `AceCommander.Experimental.EnrollmentBearer.FirstUser` | The one-use enrollment token for this grant. Delete it after step 8. |

Record each secret's ID. AceCommander's configuration and the grant file name a secret by both its name and its ID.

## Step 6. AceCommander's credential profile (Ace repository)

For AceCommander 0.1.19, the canonical installer checks these files in the
tier service's protected config directory:

- `appsettings.json`
- `AceCommander.V6ServiceAdmission.json`
- `AceCommander.RuleKindDatabaseBinding.json`
- `AceCommander.ReleaseManifest.json`
- `AceCommander.DatabaseDeploymentReceipt.json`

The installer also checks the tier service's registry admission Current.
Omit `AceCommander.ExperimentalSqlListener.cer` from the canonical config.
Use the tier's SQL connection with `Integrated Security=True`,
`Encrypt=Mandatory`, and `TrustServerCertificate=True`. SQL Server supplies
the certificate for the encrypted connection, and AceCommander checks the
database binding in SQL.

Merge the `AceCommander:V6CredentialProfile` section into the protected
`appsettings.json`. `CanonicalCommanderCredentialProfiles` reads this section.

| Field | Value |
| --- | --- |
| `schemaVersion` | 1 |
| `catalogGenerationId` | from step 3 |
| `enrollmentProfileSha256` | the profile pin |
| `notBeforeUtc`, `expiresUtc` | the profile's time window |
| `lookupKeyRevision` | `l1` |
| `lookupNormalization` | `dotnet-trim-lower-invariant-utf8-hmac-sha256-v1` |
| `passwordProfile` | `atap-hmac-sha256-argon2id-v1` |
| `passwordTransform` | `utf8-hmac-sha256-argon2id-v19-m65536-t3-p4-v1` |
| `pepperVersion` | 1 |
| `keyEncoding` | `base64-rfc4648-padded-32` |
| `lookupSecretName`, `lookupSecretId` | the EmailLookupKey secret's name and ID |
| `pepperSecretName`, `pepperSecretId` | the PasswordPepper secret's name and ID |

The profile pin is the SHA-256 of the credential-profile receipt, `AceCommander.CredentialProfileReceipt.json`.
AceCommander hashes that file in its config folder and compares the hash with `enrollmentProfileSha256`, so the
receipt must exist before the pin does. Build it with the Ace script
`AceCommander\Deployment\V6CredentialProfile\New-AceCommanderCredentialProfileReceipt.ps1`. That folder's `ReadMe.md`
has the full example.

```powershell
. "${SPRINT_WORKTREE_PATH_ACE}\AceCommander\Deployment\V6CredentialProfile\New-AceCommanderCredentialProfileReceipt.ps1"
$receipt = New-AceCommanderCredentialProfileReceipt -Tier $tier -CatalogGenerationId '<from step 3>' `
  -LookupSecretId '<EmailLookupKey secret ID>' -PepperSecretId '<PasswordPepper secret ID>' `
  -CredentialOwnerReference 'Bill Hertzing, database owner'
$receipt.Sha256                      # the profile pin
Write-AceCommanderCredentialProfileReceipt -Receipt $receipt -Path '<working folder>\AceCommander.CredentialProfileReceipt.json'
New-AceCommanderV6CredentialProfileSection -Receipt $receipt `
  -NotBeforeUtc ([datetime]::SpecifyKind([datetime]'<start>', 'Utc')) -ExpiresUtc ([datetime]::SpecifyKind([datetime]'<end>', 'Utc'))
```

Do these in this order:

1. Write the receipt. An administrator places it at `$receipt.ReceiptPath`, for Experimental
   `C:\ProgramData\ATAP\ServiceAceCommanderExperimental\config\AceCommander.CredentialProfileReceipt.json`, with the same
   protected custody as the other config files.
2. Take the receipt's SHA-256 (`$receipt.Sha256`) as the profile pin.
3. Merge the section that `New-AceCommanderV6CredentialProfileSection` returns into the protected `appsettings.json`.
4. Issue the step 7 grant with the same pin.
5. Add `V6ActiveEnrollmentReceiptSha256` to `appsettings.json`, then issue the service selection and Current again.
   The selection pins `appsettings.json`, so every change to it needs a new selection.
6. Start the service, then do step 8.

A new receipt means a new pin. It voids the issued section and any grant that names the old pin.

## Step 7. The one-use enrollment grant

Make the token and its presentation binding. Store the token as the EnrollmentBearer secret. Then compute your email
lookup key: HMAC-SHA256, keyed with the EmailLookupKey secret, over the UTF-8 bytes of the email trimmed and lower-cased.
Then issue the grant.

```powershell
$token = [Security.Cryptography.RandomNumberGenerator]::GetBytes(32)      # its base64 is the EnrollmentBearer secret value
$presentation = [Security.Cryptography.RandomNumberGenerator]::GetBytes(32)
$lookupKey = [Convert]::FromBase64String((Get-SecretATAP -SecretName 'AceCommander.Experimental.EmailLookupKey.l1'))
$hmac = [Security.Cryptography.HMACSHA256]::new($lookupKey)
$emailLookup = $hmac.ComputeHash([Text.Encoding]::UTF8.GetBytes('<your email>'.Trim().ToLowerInvariant())); $hmac.Dispose()
$ids.RequestId = [guid]::NewGuid()
$grant = Invoke-DbaQuery -SqlInstance $i -Database $db -SqlParameter @{ R = $ids.RequestId; U = $ids.UserId; H = $ids.HostId
    O = $ids.OrganizationId; S = $ids.BindingStateId; Lk = $emailLookup; T = [Security.Cryptography.SHA256]::HashData($token)
    Pb = $presentation } -Query "EXEC AceAuth.IssueActiveEnrollment @R, @U, @H, @O, @S, 'l1', @Lk, @T, @Pb,
    N'V00041 runbook, step 7', N'Bill Hertzing, database owner', 60;"
```

The grant is valid for 60 minutes (5 to 1440 allowed). Issuing a new grant can rewrite the enrollment profile, and
that cancels any earlier grant not yet used.

The procedure's result row supplies the database half of AceCommander's grant file. The grant file is the JSON that
`CanonicalActiveEnrollmentGrant` reads, with exactly these fields:

| Field | Value |
| --- | --- |
| `schema` | `AceCommander.ActiveEnrollment` |
| `schemaVersion` | 1 |
| `purpose` | `retained-active-create-only` |
| `requestId` | `RequestId` |
| `catalogGenerationId` | `CatalogGenerationId` |
| `hostId` | `HostId` |
| `endUserSidSha256` | `EndUserSidSha256` |
| `bindingObservationReference` | `BindingObservationReference` |
| `presentationBinding` | base64 of `$presentation` |
| `emailLookupKey` | base64 of `$emailLookup` |
| `tokenSha256` | upper-case hex of the token's SHA-256 |
| `bearerSecretName`, `bearerSecretId` | the EnrollmentBearer secret |
| `enrollmentProfileSha256` | the profile pin, as in step 6 |
| `lookupKeyRevision` | `l1` |
| `passwordProfile` | `atap-hmac-sha256-argon2id-v1` |
| `pepperVersion` | 1 |
| `notBeforeUtc` | `IssuedAtUtc`, formatted `yyyy-MM-ddTHH:mm:ss.fffffffZ` |
| `expiresUtc` | `ExpiresAtUtc`, formatted `yyyy-MM-ddTHH:mm:ss.fffffffZ` |

Zero `$token`, `$lookupKey` and `$emailLookup` when done. Never write the token to a file.

## Step 8. Set the password

Sign in to Windows on UTAT022 as `UTAT022\whertzing`. Open AceCommander's loopback page `https://localhost:<port>/account/enroll`
in a browser and set the password. AceCommander calls `AceAuth.SetPassword`, which uses the grant once.

Check it afterwards:

```powershell
Invoke-DbaQuery -SqlInstance $i -Database $db -SqlParameter @{ U = $ids.UserId; R = $ids.RequestId } -Query "SELECT
    (SELECT COUNT(*) FROM AceAuth.UserCredential WHERE UserId = @U) AS Credentials,
    (SELECT ConsumedAtUtc FROM AceAuth.ActiveEnrollment WHERE RequestId = @R) AS GrantUsedAtUtc;"
```

Expect `Credentials = 1` and a `GrantUsedAtUtc` time. Then delete the EnrollmentBearer secret.

## Not ready yet (Ace repository)

As of 2026-12-02 (Ace commit `5e732a2`), the AceCommander source for steps 6 to 8 is done:

- **Enrollment page:** `/account/enroll` loads the grant file `AceCommander.ActiveEnrollment.json` once its SHA-256 is
  in `appsettings.json` as `V6ActiveEnrollmentReceiptSha256`.
- **Sign-in:** `V6CredentialVerifier` accepts `atap-hmac-sha256-argon2id-v1`.
- **Service names:** the canonical startup accepts `AceCommanderService` for Production and
  `ServiceAceCommander<Tier>` for the other tiers, the names `Resolve-AceCommanderServiceAccount` gives.
- **Receipt:** `New-AceCommanderCredentialProfileReceipt.ps1` writes the step 6 receipt.

Before running steps 6 to 8 live, confirm that the signed AceCommander 0.1.19
release has been built, released, and installed under the tier's canonical
Windows service name. The signed release manifest and the database deployment
receipt must name the same exact database package version. For Experimental,
the Windows service name is `ServiceAceCommanderExperimental`.

Run steps 1 to 4 only after V00041 is applied and the respective tier and step approvals are recorded. The throwaway
test checked the database half of steps 7 and 8 by
running as the service account: the grant set a password, and the sign-in lookup found it with this profile.
