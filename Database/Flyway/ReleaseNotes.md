# ATAPUtilities.Database release notes

## 0.1.50 (2026-12-24)

V00058 adds `Ace.ReadDeveloperHostCheck`: whether a host is a developer host of an organization that owns it now. AceCommander
calls it for the AceOutpost Developer Installer. `AceDeviceGateway` may execute it. It reads only.
V00059 removes `Ace.ReadOrganizationUserDirectory`. AceCommander has not called it since 0.1.39.
V00060 seeds ATAP Consulting and ATAP Foundation as Provisional organizations under Hertzing Household, on a database that has
this Household and when it is created as the first organization. They get no tier row, so they cannot take devices or licenses yet.
Existing organizations are not changed. The migration stops (63596) if one of the two IDs or names is already used otherwise.
Rehearsals accept a V00057 baseline. No previous migration changes. Never apply 0.1.48.

## 0.1.49 (2026-12-22)

V00057 removes the organization roles of an account that is not active. `Ace.OrganizationRolesAt` returns no role for it,
and `Ace.SetOrganizationRole` refuses it, also as the creator of a new organization. The roles return with the account.
A suspended Owner does not count as the last active Owner, so the only active Owner cannot leave (63601).
Grants, signatures and role history are unchanged. AceCommander 0.1.39 needs this migration.
Rehearsals accept a V00056 baseline. No previous migration changes. 0.1.48 was published to Experimental only and never installed.

## 0.1.48 (2026-12-21)

V00056 adds `Ace.RecordFirstDeviceLicense`, which records the first license of an installation that is already enrolled.
Only an Owner or Administrator of the organization that claimed the installation may use it. A linked organization is
refused, as is a second first issue: competing requests and retries leave exactly one license.
EXECUTE is granted to `[AceDeviceGateway]` only. `Ace.RecordDeviceLicense` from V00055 is unchanged.
Rehearsals accept the deployed V00055 baseline. No previous migration changes.

## 0.1.47 (2026-12-16)

V00055 removes host designation as a license requirement across all tiers.
Only organization Owners and Administrators may issue licenses or renew them.
Rehearsals accept the deployed V00054 baseline. No previous migration changes.

## 0.1.46 (2026-12-16)

V00054 restores the device public key digest in registration status while preserving the registration ID.
Authenticated license confirmation returns the expiry, tier name and tier code for the confirmed license.
Rehearsals accept the deployed V00053 baseline. No previous migration changes.

## 0.1.45 (2026-12-16)

V00053 identifies the generation of a device claim code. Register, status and pickup return the same opaque
RegistrationId for a given code. A replacement gets a new ID. Exact replay preserves the existing ID.
Legacy registrations remain valid with a null ID until a new code is issued. Outpost can withhold unverified
history while enrollment continues. No role grants or existing enrollment data change.

## 0.1.44 (2026-12-13)

V00052 (V6 phase B) gives AceCommander its own profile, preferences and user-directory procedures, so the service no
longer needs the pre-V6 tables or a table grant. New `Ace.ReadOwnProfile`, `Ace.SaveOwnProfile`, `Ace.ReadOwnPreferences`,
`Ace.SaveOwnPreferences` and `Ace.ReadOrganizationUserDirectory`, each granted EXECUTE to `[AceCommander]` only; no table grant
and no grant on `Ace.usp_GetDecryptedUserInformation`, which `ReadOwnProfile` calls after its own caller check. Every
procedure requires the caller to be an active account now. Saves use optimistic concurrency on both rows and create a
missing row from the V6 signed-in email (D3). The directory returns no PII and is visible to Owners and Administrators
(B3, Bill 2026-12-13). Refusals 61820-61825; the verifier uses 61826-61828 and the migration precondition 61829.
Rehearsal admits the deployed V00051 head and verifies the new 00052 boundary. V00010 to V00051 are unchanged.

## 0.1.43 (2026-12-10)

V00050 makes an organization's creator a member and its Owner when the organization is created (R2).
New `Ace.CompleteOrganizationCreator` adds, in the caller's transaction and only where missing, the organization's validity
period, the creator person's membership and its validity period, and Owner through `Ace.SetOrganizationRole`.
`Ace.CreateProvisionalOrganizationAndHost` calls it on create and on exact replay, adds the host's validity period and
gains an optional `@CreatorMembershipId`. New `Ace.SeedOrganization` (database owner only) creates or completes one
organization from seed data; existing rows are never changed. V00051 adds R1's two safeguards to
`Ace.DefineOrganizationTier`: the acting user must be an Owner or Administrator (63792), and the name `Production` goes
with the Production level and that level with it (63793). New refusal numbers 63790 to 63797; the verifiers use 63800 to
63809. Rehearsal verifies the V00049 predecessor and the V00050 and V00051 boundaries. V00038 to V00049 are unchanged.

## 0.1.42 (2026-12-09)

V00049 adds device claim rejection and the pickup license read for AceCommander's claim page and certificate pickup.
`Ace.RejectClaimedDevice` records a refused claim in the append-only `Ace.DeviceRegistrationClaimRejection` and ends
the claimed, unenrolled registration now, so it cannot be enrolled and the device's next register gets a new claim code.
`Ace.ReadDevicePickupLicense` returns the latest unexpired license recorded for an installation in an active
organization. `AceDeviceGateway` may execute both. New refusal numbers 63770 and 63771; the verifier uses 63772 to 63776.
Rehearsal verifies the V00048 predecessor and the V00049 boundary. V00038 to V00048 are unchanged.

## 0.1.41 (2026-12-09)

V00048 adds the release and sidecar registry: `Ace.SoftwareProductRelease`, `Ace.ReleaseSidecar`,
`Ace.ReleaseSidecarComponent` and `Ace.SoftwareProductPublisherSource`, each append-only. The database owner records
releases and sidecars through `Ace.RecordSoftwareProductRelease` and `Ace.RecordReleaseSidecar`; `Ace.ReadReleaseSidecar`
reads them back. The `AceReleaseRecorder` role may execute only those three procedures. Sidecars stay unauthenticated
in this phase. Rehearsal verifies the V00047 predecessor and the V00048 boundary. V00046 and V00047 are unchanged.

## 0.1.40 (2026-12-08)

V00047 adds the ACE product catalog custodian and permanent issuance records. It seeds the Foundation appointment
and the first AI Proxy code, GUID and provenance. The registry preserves the issued pair and checks it against
existing and future product rows. The database owner records future approved issuances through
`Ace.RecordSoftwareProductIdentityIssuance`. Exact replay preserves the record. Product catalog state, tenant seed,
release admission and installation follow their existing boundaries.

## 0.1.39 (2026-12-08)

V00046 adds the V6 product catalog identity and lookup foundation.

- Store Philote-backed products, publisher registrations, and effective product state. Preserve the permanent
  Coordinator Communications and Coordinator Orchestrator code and GUID pairs.
- Database owners load an approved, additive catalog revision through Ace.SeedSoftwareProductCatalog.
  The procedure requires an active creator and existing publisher and owner organization bindings. It records
  source provenance and input digests and preserves the original receipt on exact replay. Built-in seed rows
  provide kind and status vocabulary. Operational product rows require the approved identity and authority input.
- Ace.ReadSoftwareProduct resolves an exact GUID, code or matching pair as of a UTC instant. AceCommander has
  procedure execution permission. The result exposes product metadata and status; release and installation
  admission are separate. Device file registration and signed commands retain their existing contracts.
- Rehearsal verifies the V00045 predecessor and V00046 catalog boundary. The V00045 baseline is admitted.

## 0.1.38 (2026-12-05)

V00045 enforces the approved 24-hour maximum for version 1 device commands (H13). V00010 through V00044 and their
checksums are unchanged.

- A trusted CHECK constraint prevents any version 1 command kind from setting a maximum above 86,400 seconds.
  The existing kinds already use that maximum. Narrower limits and limits for other command versions remain valid.
- Enqueue continues to use each kind's configured range. Existing command rows and enqueue procedure text are unchanged.
- Rehearsal pins V00045 as a Plain boundary (V6L45) and admits the V00044 baseline.

## 0.1.37 (2026-12-03)

V00044, the device certificate revocation feed's read (H30 step C1, draft 2). A forward migration on top of V00043;
V00010-V00043 and their checksums are unchanged. Design: H30 plan revision 2 section 2.5 and the step C scope
(`H30-StepC-Scope-Draft-U9.md`, 08E955AD), decisions C-D1 to C-D3 and H30-b approved by Bill on 2026-12-03.
- Procedure Ace.ReadDeviceCertificateRevocations(@IssuerCertificateSha256, @RetentionAfterNotAfterSeconds): the revoked
  device certificates one Device Issuing CA signed, listed until NotAfterUtc + the retention (0 to 3600 seconds;
  AceCommander passes DeviceApiContract.ClockSkewBackdate). Rows: SerialNumber, RevokedAtUtc, ReasonCode, NotAfterUtc,
  ordered by SerialNumber. It reads only. Refusal 63449 for a missing or invalid value.
- GRANT EXECUTE to AceCommanderService. No table, index, role or other grant changes.
- Deploy order: an AceCommander build that calls the feed with @RetentionAfterNotAfterSeconds deploys only to a tier
  database already at 00044.
- Database/Verify/RehearsalBoundaries.json pins V00044 (Plain boundary V6V44) and admits the 00043 baseline
  (admittedBaselines: empty, 00034, 00037, 00040, 00041, 00042, 00043), because every UTAT022 tier is at 00043.

## 0.1.36 (2026-12-02)

V00043, exactly one member in the AceCommanderService role. A forward migration on top of V00042; V00010-V00042 and
their checksums are unchanged. Design: `AceCServiceRoleMember-20261202\Design.md`, decisions D1-D4 approved by Bill on
2026-12-02.
- Function Ace.AceCommanderServiceRoleMember(): every principal under the AceCommanderService role, through nested
  roles, with its depth. No grant; only the database owner reads it.
- Procedure Ace.RegisterAceCommanderService (V00041) is altered; its parameters, result and existing refusals are
  unchanged. On a first registration and on an exact replay it now refuses 63617 when an active AceCommander service
  row exists for another tier, and 63618 when the role has any member other than this account's database user. A
  missing member is still added back by an exact replay.
- Refusals 63617 and 63618, in the V00040 block 63600-63619; 63619 stays free. The role, its nesting and its grants
  are not changed.
- Database/Verify/RehearsalBoundaries.json pins V00043 (Plain boundary V6M43) and admits the 00042 baseline
  (admittedBaselines: empty, 00034, 00037, 00040, 00041, 00042), because EXPWHERTZING is at 00042.

## 0.1.35 (2026-12-02)

V00042, device commands (BoltOn UI unit U8; Bill's O2 decision of 2026-12-02: a general Ace.DeviceCommand). A forward
migration on top of V00041; V00010-V00041 and their checksums are unchanged. Design: the V6 note
`V6-Next-Migration-Pending-Items.md` section 1a (SHA-256 5D436F3D...5832).
- Tables: Ace.DeviceCommand (the exact command bytes, their SHA-256, the bound fields extracted from the bytes, the
  delivery state, the device's outcome and the quarantine evidence; never deleted) and the lookups
  Ace.DeviceCommandKind, Ace.DeviceCommandField, Ace.DeviceCommandOutcome and Ace.DeviceCommandOutcomeRule, seeded for
  v1 (SetSetting, ResetSetting, InvokeAction).
- Trigger Ace.TR_DeviceCommand_Guard: bytes, hash, bound fields and owner never change; Signature and SigningKeyId are
  set once from NULL; only Queued to Delivered, Delivered to Completed, Queued to Expired, Queued or Delivered to
  Quarantined, and one outcome on a row quarantined after delivery.
- Procedures: EnqueueDeviceCommand (checks the bytes: UTF-8, one JSON object, no repeated names at any depth, the exact
  v1 name set and types, lifetime, productCode, and each parameter against the bytes), FetchDeviceCommands (C3,
  cursor, delivery floor, inline expiry, CursorAhead), ReadDeviceCommand, RecordDeviceCommandResult (C4, rule table,
  ExactReplay) and QuarantineDeviceCommand (RowIntact when the stored hash still matches).
- Refusals 63620-63626 (63623 reserved; an unbound certificate is refused by Ace.RaiseDeviceCallerRefusal as on the
  other device routes). Grants: EXECUTE on fetch, read, result and quarantine to AceCommanderService; enqueue has no
  grant until the admin enqueue role exists.
- Database/Verify/RehearsalBoundaries.json pins V00042 (Plain boundary V6C42) and admits the 00041 baseline
  (admittedBaselines: empty, 00034, 00037, 00040, 00041), because EXPWHERTZING is at 00041.

## 0.1.34 (2026-12-02)

Rehearsal contract only; no migration changes. V00010-V00041 and their checksums are unchanged.
- Database/Verify/RehearsalBoundaries.json admits the 00040 baseline (admittedBaselines: empty, 00034, 00037, 00040).
  The 0.1.33 Experimental release (deployment 23118) refused EXPWHERTZING, which is at 00040, before any Flyway call
  and applied nothing. A rehearsal from 00040 runs only the Plain boundary 00041.

## 0.1.33 (2026-12-01)

V00041, the first-user bootstrap and the organization status reads (Bill's approvals of 2026-12-01). A forward
migration on V00040; V00031-V00040 are unchanged. V00041 creates six procedures, two tables and one role, and alters
Ace.ReadUserOrganizations, Ace.GetDeviceRegistrationStatus and Ace.RegisterPendingDevice.
- Ace.BootstrapFirstUser creates, in one transaction and only while the database has no user, the first account
  (Philote, validity period, Ace.User, Active Ace.UserState, UserSettings, UserPreferences), its person (Self), an
  organization (Organization or Household), the person's primary membership, and the Owner role through
  Ace.SetOrganizationRole's creator bootstrap. The account, person, organization and membership get open validity
  periods, as the V6 sign-in and enrollment checks require. The caller mints the five IDs; the same call again is an
  ExactReplay.
- Not created: Ace.UserInformation, the credential (ConsumeActiveEnrollment), a host, its link and the identity
  binding.
- Refusals 63606-63616: 63606 precondition, 63607 the database already has a user, 63608 an ID is already in use,
  63609 a voided claim is never changed or deleted, 63610 not the database owner, 63611 the service account is not an
  enabled Windows login or is sysadmin or db_owner, 63612 another AceCommander or other sign-in values, 63613 an ID
  used with other values, 63614 the Windows account is already bound on the host, 63615 enrollment prerequisites
  missing, 63616 an AceCommander service row is never deleted. 63617-63619 are free.
- Organization status for the device-administration page's badges: Ace.ReadUserOrganizations gains a fourth column,
  OrganizationProvisioningCode varchar(16) (other columns, rows, order and refusal unchanged), and the new
  Ace.ReadOrganizationStatus(@OrganizationId, @At = NULL) returns OrganizationId, DisplayName and
  OrganizationProvisioningCode (no rows for an unknown organization; 63449 for a NULL ID). The code is the D26 status,
  Provisional, Confirmed or Abandoned, or None for an organization not made from a template.
- N-03: Ace.GetDeviceRegistrationStatus gains a tenth column, DevicePublicKeySha256 binary(32), the SHA-256 of the
  registered SPKI, so the status route can refuse a key that differs (Device-API-Design section 1.6). Other columns,
  rows and refusal unchanged.
- Stale claims (Bill, 2026-12-01: "Void the stale claim"): when a claimed registration expired before enrolment and the
  device registers again with a new claim code, Ace.RegisterPendingDevice moves the claim to the new
  Ace.DeviceRegistrationVoidedClaim, stores the new code and restarts the 7-day expiry (Disposition ClaimVoided). An
  unexpired claim, or the same code again, still answers AlreadyClaimed. Voided claims are kept (no update or delete;
  they outlive Ace.PurgeExpiredDeviceRegistrations). A registration is now claimed at most once per claim code.
- The AceCommander service (Bill, 2026-12-01): the new Ace.AceCommanderService table records the AceCommander
  installation (host, tier, Windows service, service account and its SIDs). The new AceCommanderService role is the
  service account's only role and is a member of AceCommander, AceCommanderAuthentication, AceActiveAccountEnrollment
  and AceDeviceGateway. Ace.RegisterAceCommanderService creates the account's database user, adds it to the role,
  records the row, creates the catalog generation and writes AceAuth.SignInDeployment with fixed values: comparison
  profile atap-hmac-sha256-argon2id-v1, m=65536,t=3,p=4, pepper version 1, 120-second attempts, 5 failures in 900
  seconds lock for 900 seconds.
- The first user's password: Ace.RegisterHost (a host not made from a template, with its validity period and Active
  Owner link), Ace.BindLocalAccount (a user's Windows account on a host, Verified) and AceAuth.IssueActiveEnrollment
  (the enrollment profile and a one-use grant; only the token's SHA-256 is stored). The V00041 runbook uses them.
  The four new procedures have no grants; the database owner runs them.
- SECURITY-STUB grants of EXECUTE on Ace.BootstrapFirstUser and Ace.ReadOrganizationStatus to AceDeviceGateway, as for
  V00038-V00040. The three altered procedures keep their existing grants; the new table has none.
## 0.1.32 (2026-12-01)

V00040, organization roles and the device-administration page (Bill's approval of 2026-12-01). A forward migration on
draft 12; V00031-V00039 are unchanged.
- V6-R1: Ace.OrganizationRoleState (append-only role history: Member, Developer, Administrator, Owner),
  Ace.OrganizationRolesAt and Ace.SetOrganizationRole. The last Owner cannot be revoked; roles need membership.
- V6-R2 and V6-R3: Ace.ReadHostDevelopmentHostHistory and Ace.ReadOrganizationDeviceInventory, for AceCommander's
  device-administration page; Ace.ReadUserOrganizations for its organization picker.
- Defence in depth: SetHostDevelopmentHost, SetDeviceInstallationStatus and a person-approved certificate re-issue
  (RecordDeviceCertificate) check in SQL that the acting user is an Owner or Administrator of the owning organization.
  These three are redefined (CREATE OR ALTER). Breaking: SetHostDevelopmentHost and SetDeviceInstallationStatus take
  @ActingUserId in place of @RecordedByUserId.
- New refusal block 63600-63619: 63600 precondition, 63601 last Owner, 63602 not a member, 63603 not an Owner or
  Administrator of the owning organization, 63604 role history is append-only, 63605 only an Owner may grant or revoke
  Owner or Administrator. 63606-63619 are free.
## 0.1.31 (2026-12-01)

The V6 rebaseline, draft 12 (Bill's decisions of 2026-11-30 and 2026-12-01). V00031, V00032 and V00034-V00037 are
rebaselined at the source, and V00038 (device activation: registration, claim, enrolment, certificates, licenses) and
V00039 (organization onboarding: join codes, provisional organizations and hosts from templates) are new. The 0.1.30
text is archived under Archive\ATAPUtilities-V6-Pre-Rebaseline-0.1.30 and refused by the contract. Databases that ran
0.1.30 are dropped and recreated (EXPWHERTZING, DEVWHERTZING). Proven by the draft 12 empty-database test (112 of 112).
## 0.1.30

Status: source prepared on 2026-11-29 in the `ATAP.Utilities-wt-150` sprint worktree; not yet built
by BuildMaster or applied to any tier. Promotion past Experimental needs Bill.

- **V6 operational data for AceOutpost devices.** Implements `Ace-OperationalData-Design.md`
  revision 2, which Bill confirmed on 2026-11-29.
  - V00035: the device registry (`Ace.HostService`, `DeviceInstallationStatus`, `DeviceInstallation`,
    `DeviceInstallationState`, `DeviceDatabaseFile`, `RuntimeSession`).
  - V00036: the ingest receipt, the `AceDeviceGateway` and `AceOperationalDataReader` roles, the
    caller binding, and the registry and session gateway procedures.
  - V00037: the AISupervisor operational-data tables, tag dictionary, table types, the ingest
    procedure, the two timeline readers and `AgeOutOperationalData`.
- Rehearsal contract: three new migration pins, a `BeforeAfter` boundary at 00037 (phaseTag `V6O37`,
  verifier `V6/Verify_V6_OperationalData_V00037.sql`), and admitted baselines `empty`, `00034` and
  `00037`.
- No grant to `SvcAceOutpost` (Bill, 2026-11-29); the verifier asserts that principal is absent.
- Retired the pre-V6 verifiers under `Database/Verify/AceCommander/` (V00160, V00170, V00210, V00220, the
  AceCommander role contract and its tier post-state reader) together with the 0.1.21-only LF021 release gate
  (Bill, 2026-11-29). They were not part of the package; git history keeps them.
- Compile-tested on a throwaway clone of the DEVWHERTZING 00034 database (Run 07, on these exact
  bytes): migrate 00034 to 00037, the Before and After verifier phases, and every gateway outcome
  including refusals 63440-63449.
## 0.1.29

Status: source prepared on 2026-11-28 (claim `S0017-DatabaseRebuild-20261128-01`), to be built
by BuildMaster from the `ATAP.Utilities-wt-150` sprint worktree and applied to Experimental
(`UTAT022\EXPWHERTZING / ATAPUtilities`) only.

- No migration change. The same seven V6 migrations as 0.1.28 (V00010, V00020, V00030-V00034),
  from the committed LF bytes. 0.1.28 was packed outside a sprint worktree; this release replaces
  it with a worktree build, as Bill decided on 2026-11-28 ("Database 0.1.29 only").
- 0.1.28 carried V00010, V00020 and V00030 with CRLF line endings; their text is otherwise
  identical. The allowlist hashes pin the LF bytes (commit 3b0ec466e).
- The AceCommander 0.1.16 and 0.1.17 application pins on database 0.1.28 are unchanged.

## 0.1.28

Status: applied and validated on Experimental (`UTAT022\EXPWHERTZING / ATAPUtilities`, reset by
Bill on 2026-11-26). Source brought into the repository on 2026-11-27 from the Codex package
clone (`codex/database-028-package`, commit c9faa68); all seven migration files match the
Experimental Flyway checksums.

- **V6 clean baseline.** Replaces the legacy 0.1.26 lineage (V00010-V00220 and the `Data/` seed
  CSVs), which moved byte-for-byte to `Archive/ATAPUtilities-Legacy-0.1.26-Pre-V6/` with a
  SHA-256 manifest. The design is
  `_Planning/InformationForTheFuture/Sprint0018/DatabaseEnhancements/Fable-V6/Database-Clean-Baseline-Design-V6.md`.
- V00010 V6 identity and rule core; V00020 expert-system workflow and materialization; V00030
  tags and dictionary.
- V00031-V00033 (from 0.1.27, commit 5ab6ad0): Commander identity, VerifySignIn and procedure
  access.
- V00034: creation-only active account enrollment.
- Not yet built by BuildMaster or promoted beyond Experimental. Documentation and Verify contracts
  that name legacy migrations (for example `Database/Verify/AceCommander/*V00160*`, `*V00220*`)
  are stale and need a follow-up.

## 0.1.26

Status: source prepared for Sprint 0017 Task 17.68.dev (Plan r4, operator
design decision 2026-11-15); not yet built by BuildMaster, published or
deployed to any tier.

- Adds V00220, one additive security migration. It creates the single
  database role `AceCommander` with the least privilege AceCommanderService
  uses (contract `Database/Verify/AceCommander/AceCommanderRole.Contract.json`,
  one source file:line per grant) and makes the host's Windows account
  `<MachineName>\SvcAceCommander` a member. No server login is created.
- Folds in the exact grants of AceCommanderTimelineReader (V00070) and of the
  hand-provisioned AceCommanderGraphReader and AceCommanderTagsTraversalReader
  roles; those roles are left in place for a later, separately approved
  retirement migration.
- Includes VIEW DEFINITION on the Ace and ATAPUtilities schemas in a marked
  optional block (gate G6): default include, pending explicit operator
  confirmation.
- Retains immutable V00010 through V00210 migration bytes.

## 0.1.17

Status: source corrected after the 0.1.16 Experimental rehearsal failed;
approved for a new canonical utat01 five-tier BuildMaster release.

- Replaces bracketed `LIKE` expressions in V00150's fail-closed procedure
  guards and postconditions with literal `CHARINDEX` checks. In T-SQL `LIKE`,
  `[CacheTokens]` is a character class rather than a literal identifier.
- Leaves immutable packages 0.1.15 and 0.1.16 quarantined in
  `database-experimental`; both failed disposable rehearsals and neither was
  applied to a permanent database or promoted to a higher feed.

## 0.1.16

Status: immutable package published to `database-experimental`; disposable
rehearsal failed before permanent apply, and no higher promotion occurred.

- Retains the V00150 contract introduced by 0.1.15, but compiles the replacement
  token-count check constraint only after SQL Server has added `CacheTokens`.
- Leaves the immutable 0.1.15 package quarantined in `database-experimental`;
  it failed in a disposable rehearsal and was not applied to any permanent
  database or promoted to a higher feed.

## 0.1.15

Status: immutable package published to `database-experimental`; disposable
rehearsal failed before permanent apply, and no higher promotion occurred.

- Retains immutable V00010 through V00140 migration bytes.
- Adds V00150 with nullable, non-negative `CacheTokens` usage alongside
  `RequestTokens` and `ResponseTokens` in the Ace AISupervisor telemetry
  capture and timeline contracts.
- Preserves the existing request/response availability classification so
  callers that do not yet supply cache usage remain compatible.
- Defers proxy response parsing and automatic CacheTokens population until
  after DPOM; this release establishes the additive database contract only.

## 0.1.13

Status: source and disposable-database verified; unbuilt, unpublished, and not
applied to any permanent database.

- Retains immutable V00010 through V00130 migration bytes.
- Adds V00140 to replace the V00130 schema-wide runtime-role denial with exact
  object denials on `Tag`, `TagAlias`, and `ContentSummary`.
- Preserves query confinement while allowing separately granted startup access
  to `AceOutpostContentSummaryPrototype` to remain effective.
- Accepts an already-recovered database state and remains environment-neutral.
## 0.1.12

Status: source and disposable-database verified; unbuilt, unpublished, and not
applied to any permanent database.

- Retains immutable V00010 through V00120 migration bytes.
- Adds V00130 with an exact code-or-alias resolver and the
  `ATAPContentSummaryRuntimeQuery` least-privilege database role.
- Grants only the three runtime query procedures plus `EXECUTE` and `REFERENCES`
  on their three table types; direct `ATAPUtilities` schema reads remain denied.
- Leaves database-user creation and role membership to environment deployment.

## 0.1.11

Status: source and disposable-database verified; unbuilt, unpublished, and not
applied to any permanent database.

- Retains immutable V00010 through V00110 migration bytes.
- Adds V00120 with catalogued operational identities, a distinct immutable
  prompt RuleVariant, idempotent serializable Repository/root provisioning,
  and canonical Windows-root equivalence.
- Adds controlled ContentSummaryVersion Tag assignment and database-principal
  authorization, plus append-close root correction and retirement procedures.
- Grants an execute-only provisioner role without creating users, logins,
  memberships, or direct table access.
- Excludes live database application, package publication, promotion, and
  service deployment.

## 0.1.7

Status: source and disposable-database verified; unbuilt, unpublished, and not
applied to any permanent database.

- Retains the immutable V00010 through V00070 migration bytes.
- Adds V00080 with typed Rule input/output identities, temporal display and
  default history, owner-bound RuleVariants, controlled Add/Override/Suppress
  occurrences, and ordered BuildSet composition.
- Adds deterministic as-of resolution that validates overlay graphs and returns
  selected, suppressed, and shadowed candidates with occurrence provenance.
- Rejects cross-owner variants, duplicate ordinals, missing override/suppression
  baselines, Add collisions, and in-place semantic definition mutations.
- Excludes live or permanent database application, package publication,
  promotion, installation, and deployment.

## 0.1.6

Status: source and disposable-database verified; unbuilt, unpublished, and not applied
to any permanent database.

- Retains the immutable V00010 through V00060 migration bytes.
- Adds V00070 with the bounded Ace-owned AISupervisor persistence contract:
  append-only exchange, sanitized-prompt, Tag-occurrence, physical-attempt,
  provider-usage, controlled-metric catalog, and metric records.
- Adds procedure-only capture and AceCommander timeline-read roles. The token
  query preserves missing counts as `NULL` and reports completeness explicitly.
- Excludes raw prompts, response/tool bodies, credentials, header values, the
  D2-EXC troubleshooting store, Windows identities, and role memberships.
- Does not authorize package publication, permanent-database application,
  proxy/listener activation, provider traffic, or service grants.

## 0.1.5

Status: source and disposable-database verified; unbuilt, unpublished, and not
applied to any permanent database.

- Retains the immutable V00010, V00030, V00040, and V00050 migration bytes.
- Adds V00060 with the bounded `Ace` gather-content submission contract:
  four append-only tables, one ordered Tag table type, exact-once capture and
  direct-current-Tag query procedures, and procedure-only database roles.
- Keeps `ATAPUtilities.Tag*` read-only and excludes Prompt, proxy/metering,
  Windows users, and role memberships.
- Fresh and V00050-upgrade disposable-database tests passed under Task 15.185.b.
- Does not authorize package publication, permanent-database application,
  service grants, or promotion beyond source verification.
## 0.1.4

Status: released through BuildMaster to Experimental only at
`utat022\EXPWHERTZING\ATAPUtilities`; Development and higher remain unpromoted.

- Retains the immutable V00010 core schema and V00030 historical
  AceOutpostContentSummaryPrototype migration.
- Adds V00040 to enforce the same-identity validity-period key required by the
  tag-root relationships.
- Adds V00050 to create the read-only `ATAPUtilities.Tag*` root and its governed
  authorization, lifecycle, relationship, and as-of-resolution contracts.
- Freezes the exact four-migration and eleven-seed-file source boundary in the
  tracked package content allowlist.
- Does not authorize promotion or deployment to Development, Integration, QA,
  or Production.

## 0.1.0

Status: source accepted at PTV-G4; unpublished and uninstalled.

- Establishes one consolidated initial migration:
  `V00010__Create_ATAPUtilities_Initial_Schema_And_Seed.sql`.
- Creates the exact RPRRSBSI V3 11-table graph with 45 columns and 72 named
  constraints.
- Replaces the superseded temporal table with the five-column
  `PhiloteValidityPeriod` predecessor-chain contract.
- Loads eleven approved CSV inputs, including 22 deterministic initial validity
  periods for the 22 Philotes.
- Creates the validity-period table type and eight atomic mutation procedures.
- Excludes every archived pre-adoption migration and archived temporal CSV.

The PTV-460 candidate and PTV-450 disposable rehearsal prove the local source and
runtime contract. Publication, promotion, installation, permanent-database work,
and deployment require later explicit authorization.
