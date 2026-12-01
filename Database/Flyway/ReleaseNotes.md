# ATAPUtilities.Database release notes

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
