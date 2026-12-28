/*
  V00041 (DRAFT 1, 2026-12-01; not in the repository, not applied anywhere): the first-user bootstrap.
  Bill approved V00041 (coordinator relay, 2026-12-01): "V00041 bootstrap procedure". A forward migration on top of
  V00040; V00031-V00040 are never edited. It creates six procedures, two tables with their triggers and one role, and
  alters three procedures (Ace.ReadUserOrganizations, Ace.GetDeviceRegistrationStatus and Ace.RegisterPendingDevice).
  Bill approved the organization status reads for V00041 directly, 2026-12-01: "Yes, add to V00041".

  Why: on an empty V6 database nothing creates the first account. The pre-V6 helpers (New-AceCommanderDeveloperAccount,
  ACE.BootstrapOrganization) target the pre-V6 history and do not exist for V6, and every V6 writer needs an existing
  user: CreateProvisionalOrganizationAndHost (V00039) needs @CreatedByUserId, JoinOrganizationsAtRegistration (V00039)
  needs the user, and SetOrganizationRole (V00040) needs a member person.

  Ace.BootstrapFirstUser creates, in one transaction, only while the database has no Ace.User row:
    - the account: its Philote, an open validity period, Ace.User (linked to the person), an Active Ace.UserState
      covering that period, Ace.UserSettings (@TimeZoneId) and Ace.UserPreferences (defaults);
    - the person (ClaimStatusCode Self, owned by the user) with its Philote, open validity period, provenance (Manual)
      and OrganizationEntity row, as JoinOrganizationsAtRegistration makes one;
    - the organization (Organization or Household, owning itself), with its Philote, open validity period, provenance
      (Manual) and OrganizationEntity row owned by the creating user, as CreateProvisionalOrganizationAndHost does,
      but not Provisional (it is not made from a template);
    - the person's primary membership in it, a Philote with an open validity period and provenance (Manual), owned by
      the organization;
    - the Owner role, granted through Ace.SetOrganizationRole's creator bootstrap (V00040), so the role row has exactly
      the shape SetOrganizationRole writes.
  The validity periods are what AceAuth.CurrentActiveAccount, AceAuth.EligibleSubject and ConsumeActiveEnrollment
  (V00032/V00034) require of the account, the person, the membership and the organization.

  Not created here (later steps, each with its existing path): Ace.UserInformation (encrypted by AceCommander with its
  keys); the credential (AceAuth.UserCredential, written only by ConsumeActiveEnrollment from a custodian-issued grant);
  a host, its Owner link and the user's identity binding (device and host enrolment, V00035-V00039).

  The caller mints the five IDs, so a retry of the same call is an ExactReplay; anything else while a user exists is
  refused (63607).
  Refusals, in the V00040 block 63600-63619 (63600-63605 used by V00040):
    63606 migration precondition only; a caller never sees it.
    63607 refused: the database already has a user, and this call is not an exact replay of its bootstrap.
    63608 refused: one of the IDs is already in use (no user exists, but a Philote or row with that ID does).
    63609 a voided device registration claim is never changed or deleted (trigger).
    63610 refused: only the database owner may register AceCommander.
    63611 refused: the service account is not an enabled Windows login, or it is sysadmin or db_owner.
    63612 refused: another AceCommander is registered for the tier, or the sign-in deployment has other values.
    63613 refused: an ID (AceCommander service, host, binding, enrollment request or token hash) is used with other values.
    63614 refused: the Windows account is already bound on that host.
    63615 refused: an enrollment grant's prerequisites are missing (deployment, verified binding, membership, host link).
    63616 an AceCommander service row is never deleted (trigger).
  63617-63619 are free. 63449 (missing or invalid value) is reused.
  Grants: SECURITY-STUB grant to AceDeviceGateway, as in V00038-V00040, until an AceCommander administration role exists.

  Organization status for the device-administration page's badges (items DB1 and DB2):
    - Ace.ReadUserOrganizations (V00040) is altered to append OrganizationProvisioningCode varchar(16), never NULL.
      Its other columns, row set, order and refusal are unchanged.
    - Ace.ReadOrganizationStatus(@OrganizationId, @At = NULL: now) is new. Its one row is OrganizationId,
      DisplayName and OrganizationProvisioningCode. An unknown organization gives no rows. A NULL @OrganizationId is
      refused with 63449.
    Ace.GetDeviceRegistrationStatus (V00038) is altered to append DevicePublicKeySha256 binary(32), the SHA-256 of the
    registered SPKI DER (DeviceRegistration's persisted column). The N-03 status route (Device-API-Design section 1.6)
    compares it with the submitted key's spkiSha256 and answers 401 on a mismatch. Asked for by commander-ingest,
    2026-12-01; coordinator relay of Bill's yes for the N-03 SQL. Other columns, rows and refusal unchanged.
    OrganizationProvisioningCode is the D26 status (V00039) at that time, Provisional, Confirmed or Abandoned, or 'None'
    when the organization was not made from a template (as the inventory's host ProvisioningCode). The first user's
    organization is 'None'.

  Gap B (Bill, directly, 2026-12-01: "Void the stale claim, add it to V00041"): Ace.RegisterPendingDevice (V00038) is
  altered so a device whose claimed registration expired before enrolment gets a fresh claim code by registering again
  with a new code (Disposition ClaimVoided). The voided claim is kept in the new Ace.DeviceRegistrationVoidedClaim.
  This replaces V00038's rule that a registration is claimed at most once: now at most once per claim code.

  The AceCommander service and the first user's password (Bill, directly, 2026-12-01: a separate table; the sign-in
  policy fixed in the migration; a new role just for the service; the first user's password in the V00041 runbook;
  comparison profile 'atap-hmac-sha256-argon2id-v1'):
    - Ace.AceCommanderService (table): the AceCommander installation, its host, tier, Windows service, service account
      and that account's SIDs.
    - AceCommanderService (role): the service account's database user's only role; a member of AceCommander,
      AceCommanderAuthentication, AceActiveAccountEnrollment and AceDeviceGateway.
    - Ace.RegisterAceCommanderService: the database user, the role membership, the row, the catalog generation and
      AceAuth.SignInDeployment with the fixed policy.
    - Ace.RegisterHost: a host not made from a template, with its validity period and Active Owner link.
    - Ace.BindLocalAccount: a user's Windows account on a host, Verified.
    - AceAuth.IssueActiveEnrollment: the enrollment profile and a one-use enrollment grant (token hash only).
    None of the four has a grant; the runbook runs them as the database owner.
*/
SET NOCOUNT ON;
SET XACT_ABORT ON;

IF OBJECT_ID(N'Ace.SetOrganizationRole', N'P') IS NULL
   OR OBJECT_ID(N'Ace.OrganizationRoleState', N'U') IS NULL
   OR OBJECT_ID(N'Ace.OrganizationRolesAt', N'IF') IS NULL
   OR OBJECT_ID(N'AceAuth.CurrentActiveAccount', N'IF') IS NULL
   OR OBJECT_ID(N'Ace.ReadUserOrganizations', N'P') IS NULL
   OR OBJECT_ID(N'Ace.OrganizationEntityProvisioningAt', N'IF') IS NULL
   OR OBJECT_ID(N'Ace.GetDeviceRegistrationStatus', N'P') IS NULL
   OR OBJECT_ID(N'Ace.RegisterPendingDevice', N'P') IS NULL
   OR OBJECT_ID(N'Ace.DeviceRegistrationClaim', N'U') IS NULL
   OR OBJECT_ID(N'AceAuth.SignInDeployment', N'U') IS NULL
   OR OBJECT_ID(N'AceAuth.ActiveEnrollment', N'U') IS NULL
   OR OBJECT_ID(N'ATAPUtilities.AceCommanderDatabaseGeneration', N'U') IS NULL
   OR OBJECT_ID(N'Ace.UserIdentityBindingState', N'U') IS NULL
   OR DATABASE_PRINCIPAL_ID(N'AceCommander') IS NULL OR DATABASE_PRINCIPAL_ID(N'AceCommanderAuthentication') IS NULL
   OR DATABASE_PRINCIPAL_ID(N'AceActiveAccountEnrollment') IS NULL OR DATABASE_PRINCIPAL_ID(N'AceDeviceGateway') IS NULL
   OR DATABASE_PRINCIPAL_ID(N'AceCommanderService') IS NOT NULL
   OR NOT EXISTS (SELECT 1 FROM sys.parameters WHERE [object_id] = OBJECT_ID(N'Ace.SetHostDevelopmentHost') AND [name] = N'@ActingUserId')
    THROW 63606, N'V00041 requires V00040.', 1;
GO

/* Creates the first user, person, organization, membership and Owner role together. Result: one row,
   Disposition (Created or ExactReplay), UserId, PersonId, OrganizationId, MembershipId, RoleCode ('Owner'). */
CREATE PROCEDURE [Ace].[BootstrapFirstUser]
    @UserId uniqueidentifier, @AccountPhiloteId uniqueidentifier, @PersonId uniqueidentifier,
    @PersonDisplayName nvarchar(256), @OrganizationId uniqueidentifier, @OrganizationEntityTypeCode varchar(32),
    @OrganizationDisplayName nvarchar(256), @MembershipId uniqueidentifier, @TimeZoneId nvarchar(100),
    @SourceReference nvarchar(512)
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;
    DECLARE @empty uniqueidentifier = '00000000-0000-0000-0000-000000000000';
    IF @UserId IS NULL OR @AccountPhiloteId IS NULL OR @PersonId IS NULL OR @OrganizationId IS NULL OR @MembershipId IS NULL
       OR @empty IN (@UserId, @AccountPhiloteId, @PersonId, @OrganizationId, @MembershipId)
       /* The five IDs are distinct. */
       OR (SELECT COUNT(DISTINCT v.Id) FROM (VALUES (@UserId), (@AccountPhiloteId), (@PersonId), (@OrganizationId), (@MembershipId)) AS v (Id)) <> 5
       /* Never the reserved Guest identities (V00031/V00032). */
       OR '3a7f1b9e-4c2d-4e8f-a5b6-7c8d9e0f1a2b' IN (@UserId, @AccountPhiloteId, @PersonId, @OrganizationId, @MembershipId)
       OR '5d2e8f3c-1a7b-4c9d-b4e5-6f7a8b9c0d1e' IN (@UserId, @AccountPhiloteId, @PersonId, @OrganizationId, @MembershipId)
       OR @PersonDisplayName IS NULL OR LEN(@PersonDisplayName) = 0
       OR ISNULL(@OrganizationEntityTypeCode, '') NOT IN ('Organization', 'Household')
       OR @OrganizationDisplayName IS NULL OR LEN(@OrganizationDisplayName) = 0
       OR @TimeZoneId IS NULL OR LEN(@TimeZoneId) = 0
       OR @SourceReference IS NULL OR LEN(@SourceReference) = 0
        THROW 63449, N'First-user bootstrap refused: missing or invalid value.', 1;
    DECLARE @now datetime2(7) = SYSUTCDATETIME();
    DECLARE @disposition nvarchar(16);
    BEGIN TRANSACTION;
        /* Serializes bootstraps: the whole user table is locked until commit, so two first users cannot both pass. */
        DECLARE @userCount int = (SELECT COUNT(*) FROM Ace.[User] WITH (TABLOCKX, HOLDLOCK));
        IF @userCount > 0
        BEGIN
            /* ExactReplay: the only user is this call's user, with this call's person, organization, membership and
               values, and its person holds Owner. */
            IF @userCount = 1
               AND EXISTS (SELECT 1 FROM Ace.[User] WHERE UserId = @UserId AND PhiloteId = @AccountPhiloteId AND PersonId = @PersonId)
               AND EXISTS (SELECT 1 FROM Ace.Person WHERE PersonId = @PersonId AND DisplayName = @PersonDisplayName AND OwnerUserId = @UserId)
               AND EXISTS (SELECT 1 FROM Ace.Organization WHERE OrganizationId = @OrganizationId AND CreatedByUserId = @UserId
                           AND EntityTypeCode = @OrganizationEntityTypeCode AND DisplayName = @OrganizationDisplayName)
               AND EXISTS (SELECT 1 FROM Ace.Membership WHERE MembershipId = @MembershipId AND PersonId = @PersonId AND OrganizationId = @OrganizationId)
               AND EXISTS (SELECT 1 FROM Ace.OrganizationRolesAt(@UserId, @OrganizationId, @now) WHERE RoleCode = 'Owner')
                SET @disposition = N'ExactReplay';
            ELSE
                THROW 63607, N'First-user bootstrap refused: the database already has a user.', 1;
        END
        ELSE
        BEGIN
            IF EXISTS (SELECT 1 FROM ATAPUtilities.Philote WITH (UPDLOCK, HOLDLOCK)
                       WHERE PhiloteId IN (@UserId, @AccountPhiloteId, @PersonId, @OrganizationId, @MembershipId))
               OR EXISTS (SELECT 1 FROM Ace.Person WITH (UPDLOCK, HOLDLOCK) WHERE PersonId = @PersonId)
               OR EXISTS (SELECT 1 FROM Ace.Organization WITH (UPDLOCK, HOLDLOCK) WHERE OrganizationId = @OrganizationId)
               OR EXISTS (SELECT 1 FROM Ace.Membership WITH (UPDLOCK, HOLDLOCK) WHERE MembershipId = @MembershipId)
                THROW 63608, N'First-user bootstrap refused: an ID is already in use.', 1;

            /* The account. Its principal is its own Philote. */
            DECLARE @accountPeriod uniqueidentifier = NEWID(), @userState uniqueidentifier = NEWID();
            INSERT INTO ATAPUtilities.Philote (PhiloteId, AdditionalIdsStub) VALUES (@AccountPhiloteId, NULL), (@userState, NULL);
            INSERT INTO ATAPUtilities.PhiloteValidityPeriod (PhiloteValidityPeriodId, PhiloteId, PreviousValidToUtc, ValidFromUtc, ValidToUtc)
            VALUES (@accountPeriod, @AccountPhiloteId, NULL, @now, NULL);
            /* PersonId is linked after the person exists (FK_Ace_User_Person, V00031). */
            INSERT INTO Ace.[User] (UserId, PhiloteId, PersonId, OwnerUserId, OwnerOrganizationId, CreatedByUserId)
            VALUES (@UserId, @AccountPhiloteId, NULL, @UserId, NULL, @UserId);
            /* A state row is a Philote with a provenance row (FK_Ace_UserState_Provenance, V00031). */
            INSERT INTO Ace.OrganizationFactProvenance (OwnerUserId, OwnerOrganizationId, CreatedByUserId, PhiloteId, PrincipalId, SourceReference, OccurredAtUtc, RecordedAtUtc, OriginKind)
            VALUES (@UserId, NULL, @UserId, @userState, @AccountPhiloteId, @SourceReference, @now, @now, 'Manual');
            INSERT INTO Ace.UserState (OwnerUserId, OwnerOrganizationId, CreatedByUserId, UserStateId, UserId, AccountPhiloteId,
                PhiloteValidityPeriodId, ValidFromUtc, ValidToUtc, StatusCode)
            VALUES (@UserId, NULL, @UserId, @userState, @UserId, @AccountPhiloteId, @accountPeriod, @now, NULL, 'Active');
            INSERT INTO Ace.UserSettings (OwnerUserId, OwnerOrganizationId, CreatedByUserId, UserId, TimeZoneId)
            VALUES (@UserId, NULL, @UserId, @UserId, @TimeZoneId);
            INSERT INTO Ace.UserPreferences (OwnerUserId, OwnerOrganizationId, CreatedByUserId, UserId)
            VALUES (@UserId, NULL, @UserId, @UserId);

            /* The person, owned by the user (as JoinOrganizationsAtRegistration). */
            INSERT INTO ATAPUtilities.Philote (PhiloteId, AdditionalIdsStub) VALUES (@PersonId, NULL);
            INSERT INTO ATAPUtilities.PhiloteValidityPeriod (PhiloteValidityPeriodId, PhiloteId, PreviousValidToUtc, ValidFromUtc, ValidToUtc)
            VALUES (NEWID(), @PersonId, NULL, @now, NULL);
            INSERT INTO Ace.OrganizationFactProvenance (OwnerUserId, OwnerOrganizationId, CreatedByUserId, PhiloteId, PrincipalId, SourceReference, OccurredAtUtc, RecordedAtUtc, OriginKind)
            VALUES (@UserId, NULL, @UserId, @PersonId, @AccountPhiloteId, @SourceReference, @now, @now, 'Manual');
            INSERT INTO Ace.OrganizationEntity (OwnerUserId, OwnerOrganizationId, CreatedByUserId, EntityId, EntityTypeCode)
            VALUES (@UserId, NULL, @UserId, @PersonId, 'Person');
            INSERT INTO Ace.Person (OwnerUserId, OwnerOrganizationId, CreatedByUserId, PersonId, DisplayName, ClaimStatusCode)
            VALUES (@UserId, NULL, @UserId, @PersonId, @PersonDisplayName, 'Self');
            UPDATE Ace.[User] SET PersonId = @PersonId WHERE UserId = @UserId;

            /* The organization: provenance and entity owned by the creating user (the organization does not exist yet);
               the organization owns itself (as CreateProvisionalOrganizationAndHost). */
            INSERT INTO ATAPUtilities.Philote (PhiloteId, AdditionalIdsStub) VALUES (@OrganizationId, NULL);
            INSERT INTO ATAPUtilities.PhiloteValidityPeriod (PhiloteValidityPeriodId, PhiloteId, PreviousValidToUtc, ValidFromUtc, ValidToUtc)
            VALUES (NEWID(), @OrganizationId, NULL, @now, NULL);
            INSERT INTO Ace.OrganizationFactProvenance (OwnerUserId, OwnerOrganizationId, CreatedByUserId, PhiloteId, PrincipalId, SourceReference, OccurredAtUtc, RecordedAtUtc, OriginKind)
            VALUES (@UserId, NULL, @UserId, @OrganizationId, @AccountPhiloteId, @SourceReference, @now, @now, 'Manual');
            INSERT INTO Ace.OrganizationEntity (OwnerUserId, OwnerOrganizationId, CreatedByUserId, EntityId, EntityTypeCode)
            VALUES (@UserId, NULL, @UserId, @OrganizationId, @OrganizationEntityTypeCode);
            INSERT INTO Ace.Organization (OwnerUserId, OwnerOrganizationId, CreatedByUserId, OrganizationId, EntityTypeCode, DisplayName, DefaultMemberRoleId)
            VALUES (NULL, @OrganizationId, @UserId, @OrganizationId, @OrganizationEntityTypeCode, @OrganizationDisplayName, NULL);

            /* The primary membership, owned by the organization (as JoinPersonByCode), with a validity period. */
            INSERT INTO ATAPUtilities.Philote (PhiloteId, AdditionalIdsStub) VALUES (@MembershipId, NULL);
            INSERT INTO ATAPUtilities.PhiloteValidityPeriod (PhiloteValidityPeriodId, PhiloteId, PreviousValidToUtc, ValidFromUtc, ValidToUtc)
            VALUES (NEWID(), @MembershipId, NULL, @now, NULL);
            INSERT INTO Ace.OrganizationFactProvenance (OwnerUserId, OwnerOrganizationId, CreatedByUserId, PhiloteId, PrincipalId, SourceReference, OccurredAtUtc, RecordedAtUtc, OriginKind)
            VALUES (NULL, @OrganizationId, @UserId, @MembershipId, @AccountPhiloteId, @SourceReference, @now, @now, 'Manual');
            INSERT INTO Ace.Membership (OwnerUserId, OwnerOrganizationId, CreatedByUserId, MembershipId, PersonId, OrganizationId, IsPrimary, MembershipKindCode)
            VALUES (NULL, @OrganizationId, @UserId, @MembershipId, @PersonId, @OrganizationId, 1, 'Unspecified');

            /* The Owner role through SetOrganizationRole's creator bootstrap (its transaction nests in this one). Its
               result set is captured, so this procedure returns one result set. */
            DECLARE @role TABLE (Disposition nvarchar(16), RoleCode varchar(16), IsGranted bit, EffectiveFromUtc datetime2(7));
            INSERT INTO @role EXEC Ace.SetOrganizationRole @OrganizationId, @PersonId, 'Owner', 1, @UserId;
            IF NOT EXISTS (SELECT 1 FROM @role WHERE Disposition = N'Changed' AND RoleCode = 'Owner' AND IsGranted = 1)
                THROW 63449, N'First-user bootstrap refused: missing or invalid value.', 1;
            SET @disposition = N'Created';
        END;
    COMMIT TRANSACTION;
    SELECT @disposition AS Disposition, @UserId AS UserId, @PersonId AS PersonId, @OrganizationId AS OrganizationId,
           @MembershipId AS MembershipId, CAST('Owner' AS varchar(16)) AS RoleCode;
END;
GO

/* ---------- Organization status (DB1, DB2) ---------- */
/* Picker: the organizations a user holds a role in now, one row per organization and role code. An organization where
   the user is a member with no role is not listed. As V00040, with OrganizationProvisioningCode appended (the D26
   status now, or 'None'; the same on every row of one organization). Provisional and Abandoned organizations are
   listed. */
ALTER PROCEDURE [Ace].[ReadUserOrganizations]
    @UserId uniqueidentifier
AS
BEGIN
    SET NOCOUNT ON;
    IF @UserId IS NULL THROW 63449, N'Organization read refused: missing value.', 1;
    DECLARE @now datetime2(7) = SYSUTCDATETIME();
    SELECT o.OrganizationId, o.DisplayName, r.RoleCode,
           CAST(ISNULL(pv.StatusCode, 'None') AS varchar(16)) AS OrganizationProvisioningCode
    FROM Ace.[User] AS u
    JOIN Ace.Membership AS m ON m.PersonId = u.PersonId
    JOIN Ace.Organization AS o ON o.OrganizationId = m.OrganizationId
    CROSS APPLY Ace.OrganizationRolesAt(@UserId, m.OrganizationId, @now) AS r
    OUTER APPLY Ace.OrganizationEntityProvisioningAt(o.OrganizationId, @now) AS pv
    WHERE u.UserId = @UserId
    ORDER BY o.DisplayName, o.OrganizationId, r.RoleCode;
END;
GO

/* The organization's name and D26 status at @At (NULL: now), for the device page's header. One row; an unknown
   organization gives no rows. */
CREATE PROCEDURE [Ace].[ReadOrganizationStatus]
    @OrganizationId uniqueidentifier, @At datetime2(7) = NULL
AS
BEGIN
    SET NOCOUNT ON;
    IF @OrganizationId IS NULL THROW 63449, N'Organization read refused: missing value.', 1;
    IF @At IS NULL SET @At = SYSUTCDATETIME();
    SELECT o.OrganizationId, o.DisplayName,
           CAST(ISNULL(pv.StatusCode, 'None') AS varchar(16)) AS OrganizationProvisioningCode
    FROM Ace.Organization AS o
    OUTER APPLY Ace.OrganizationEntityProvisioningAt(o.OrganizationId, @At) AS pv
    WHERE o.OrganizationId = @OrganizationId;
END;
GO

/* ---------- N-03: the registration status read gains the registered key's hash ----------
   V-5 (installer-upgrader N-01): a registration's state, read by the enrolment listener after it has verified the
   device's N-01 signature. RegistrationState: Pending (not claimed, not expired), Claimed (claimed, not enrolled, not
   expired), Expired (not enrolled and past ExpiresAtUtc; Core re-registers), or Enrolled (approved; the installation's
   own status follows). No row means the installation is not registered. As V00038, with DevicePublicKeySha256 appended
   (the SHA-256 of the registered SPKI DER; the listener refuses a status call whose key differs). */
ALTER PROCEDURE [Ace].[GetDeviceRegistrationStatus]
    @DeviceInstallationId uniqueidentifier
AS
BEGIN
    SET NOCOUNT ON;
    IF @DeviceInstallationId IS NULL THROW 63449, N'Registration status refused: missing value.', 1;
    SELECT r.DeviceInstallationId,
           CASE WHEN r.EnrolledAtUtc IS NOT NULL THEN 'Enrolled' WHEN r.ExpiresAtUtc <= SYSUTCDATETIME() THEN 'Expired'
                WHEN c.DeviceInstallationId IS NOT NULL THEN 'Claimed' ELSE 'Pending' END AS RegistrationState,
           r.TierCode, r.TierName, r.InstanceName, r.RegisteredAtUtc, r.ExpiresAtUtc, r.EnrolledAtUtc,
           (SELECT TOP (1) s.DeviceInstallationStatusCode FROM Ace.DeviceInstallationState AS s
            WHERE s.DeviceInstallationId = r.DeviceInstallationId ORDER BY s.EffectiveAtUtc DESC) AS DeviceInstallationStatusCode,
           r.DevicePublicKeySha256
    FROM Ace.DeviceRegistration AS r
    LEFT JOIN Ace.DeviceRegistrationClaim AS c ON c.DeviceInstallationId = r.DeviceInstallationId
    WHERE r.DeviceInstallationId = @DeviceInstallationId;
END;
GO

/* ---------- Gap B: a stale claim is voided when the device registers again ----------
   Bill's decision, directly in the Senior Developer chat, 2026-12-01: "Void the stale claim, add it to V00041".
   A registration expires 7 days after it registers or renews its claim code, claimed or not. Before V00041 a
   registration that was claimed but not enrolled before it expired was a dead end: registering again answered
   AlreadyClaimed with no new code until Ace.PurgeExpiredDeviceRegistrations removed it. Expiry already means nobody
   approved in time, so the stale claim protects nothing.
   Ace.DeviceRegistrationVoidedClaim keeps each voided claim as history: the claim row as it was, and when it was voided.
   Rows are never changed or deleted (trigger, 63609). It has no foreign key to Ace.DeviceRegistration, so the history
   outlives Ace.PurgeExpiredDeviceRegistrations. Pre-tenant like DeviceRegistrationClaim, so no owner columns. */
CREATE TABLE [Ace].[DeviceRegistrationVoidedClaim]
(
    [DeviceInstallationId] uniqueidentifier NOT NULL,
    [ClaimCodeHmac] binary(32) NOT NULL,
    [OrganizationId] uniqueidentifier NOT NULL,
    [HostId] uniqueidentifier NOT NULL,
    [ClaimedByUserId] uniqueidentifier NOT NULL,
    [ClaimedAtUtc] datetime2(7) NOT NULL,
    [VoidedAtUtc] datetime2(7) NOT NULL,
    CONSTRAINT [PK_Ace_DeviceRegistrationVoidedClaim] PRIMARY KEY ([DeviceInstallationId], [VoidedAtUtc]),
    CONSTRAINT [CK_Ace_DeviceRegistrationVoidedClaim_Times] CHECK ([VoidedAtUtc] > [ClaimedAtUtc]),
    CONSTRAINT [FK_Ace_DeviceRegistrationVoidedClaim_Organization] FOREIGN KEY ([OrganizationId]) REFERENCES [Ace].[Organization] ([OrganizationId]),
    CONSTRAINT [FK_Ace_DeviceRegistrationVoidedClaim_Host] FOREIGN KEY ([HostId]) REFERENCES [Ace].[Host] ([HostId]),
    CONSTRAINT [FK_Ace_DeviceRegistrationVoidedClaim_ClaimedBy] FOREIGN KEY ([ClaimedByUserId]) REFERENCES [Ace].[User] ([UserId])
);
GO
CREATE TRIGGER [Ace].[TR_DeviceRegistrationVoidedClaim_NoChange] ON [Ace].[DeviceRegistrationVoidedClaim]
AFTER UPDATE, DELETE AS
BEGIN
    SET NOCOUNT ON;
    IF EXISTS (SELECT 1 FROM deleted) THROW 63609, N'A voided device registration claim is never changed or deleted.', 1;
END;
GO

/* As V00038, with one change: when the registration has a claim, is not enrolled, has expired, and the device sends a
   claim code different from the registration's, the claim is moved to Ace.DeviceRegistrationVoidedClaim, the new code
   is stored and the 7-day expiry restarts. Disposition ClaimVoided; the registration is then Pending and can be
   claimed again with the new code only. An unexpired claim, or the same code again, still answers AlreadyClaimed with
   nothing changed, so a device must send a new code to recover. All other dispositions and refusals are unchanged.
   B3, phase 1: called by AceCommander's enrolment endpoint after it has verified the installation's signature (made
   with this key) over an AceCommander nonce. Pending registrations expire after 7 days (K1). */
ALTER PROCEDURE [Ace].[RegisterPendingDevice]
    @DeviceInstallationId uniqueidentifier, @DevicePublicKeySpki varbinary(max), @TierCode varchar(16),
    @TierName nvarchar(64), @InstanceName nvarchar(128), @AceOutpostVersionText nvarchar(64), @ClaimCodeHmac binary(32)
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;
    IF @DeviceInstallationId IS NULL OR @DeviceInstallationId = '00000000-0000-0000-0000-000000000000'
       OR @DevicePublicKeySpki IS NULL OR @ClaimCodeHmac IS NULL OR @TierCode IS NULL
       OR NOT EXISTS (SELECT 1 FROM Ace.DeploymentTier WHERE TierCode = @TierCode)
       OR @TierName IS NULL OR LEN(@TierName) = 0 OR @TierName <> LTRIM(RTRIM(@TierName))
       OR @InstanceName IS NULL OR LEN(@InstanceName) = 0 OR @InstanceName <> LTRIM(RTRIM(@InstanceName))
       OR @AceOutpostVersionText IS NULL OR LEN(@AceOutpostVersionText) = 0 OR @AceOutpostVersionText <> LTRIM(RTRIM(@AceOutpostVersionText))
        THROW 63449, N'Device registration refused: missing or invalid value.', 1;
    IF DATALENGTH(@DevicePublicKeySpki) <> 91 OR SUBSTRING(@DevicePublicKeySpki, 1, 27) <> 0x3059301306072A8648CE3D020106082A8648CE3D03010703420004
        THROW 63540, N'Device registration refused: the key is not an ECDSA P-256 SubjectPublicKeyInfo.', 1;
    DECLARE @now datetime2(7) = SYSUTCDATETIME();
    DECLARE @keyHash binary(32) = CAST(HASHBYTES('SHA2_256', @DevicePublicKeySpki) AS binary(32));
    DECLARE @disposition nvarchar(20);
    BEGIN TRANSACTION;
        DECLARE @found bit = 0, @rKey binary(32), @rTier varchar(16), @rTierName nvarchar(64), @rInstance nvarchar(128),
                @rClaim binary(32), @rEnrolled datetime2(7), @rExpires datetime2(7);
        SELECT @found = 1, @rKey = DevicePublicKeySha256, @rTier = TierCode, @rTierName = TierName, @rInstance = InstanceName,
               @rClaim = ClaimCodeHmac, @rEnrolled = EnrolledAtUtc, @rExpires = ExpiresAtUtc
        FROM Ace.DeviceRegistration WITH (UPDLOCK, HOLDLOCK) WHERE DeviceInstallationId = @DeviceInstallationId;
        IF @found = 1
        BEGIN
            IF @rKey <> @keyHash THROW 63541, N'Device registration refused: this installation is registered with another key.', 1;
            IF @rTier <> @TierCode OR @rTierName <> @TierName COLLATE Latin1_General_100_BIN2 OR @rInstance <> @InstanceName COLLATE Latin1_General_100_BIN2
                THROW 63542, N'Device registration refused: this installation is registered for another tier, tier name or instance name.', 1;
            IF @rEnrolled IS NOT NULL SET @disposition = N'AlreadyEnrolled';
            ELSE IF EXISTS (SELECT 1 FROM Ace.DeviceRegistrationClaim WHERE DeviceInstallationId = @DeviceInstallationId)
            BEGIN
                IF @rExpires <= @now AND @rClaim <> @ClaimCodeHmac
                BEGIN
                    INSERT INTO Ace.DeviceRegistrationVoidedClaim (DeviceInstallationId, ClaimCodeHmac, OrganizationId, HostId, ClaimedByUserId, ClaimedAtUtc, VoidedAtUtc)
                    SELECT DeviceInstallationId, ClaimCodeHmac, OrganizationId, HostId, ClaimedByUserId, ClaimedAtUtc, @now
                    FROM Ace.DeviceRegistrationClaim WHERE DeviceInstallationId = @DeviceInstallationId;
                    DELETE FROM Ace.DeviceRegistrationClaim WHERE DeviceInstallationId = @DeviceInstallationId;
                    UPDATE Ace.DeviceRegistration SET ClaimCodeHmac = @ClaimCodeHmac, ExpiresAtUtc = DATEADD(DAY, 7, @now)
                    WHERE DeviceInstallationId = @DeviceInstallationId;
                    SET @disposition = N'ClaimVoided';
                END
                ELSE SET @disposition = N'AlreadyClaimed';
            END
            ELSE IF @rClaim = @ClaimCodeHmac SET @disposition = N'ExactReplay';
            ELSE
            BEGIN
                UPDATE Ace.DeviceRegistration SET ClaimCodeHmac = @ClaimCodeHmac, ExpiresAtUtc = DATEADD(DAY, 7, @now)
                WHERE DeviceInstallationId = @DeviceInstallationId;
                SET @disposition = N'ClaimCodeRenewed';
            END;
        END
        ELSE
        BEGIN
            IF EXISTS (SELECT 1 FROM Ace.DeviceRegistration WITH (UPDLOCK, HOLDLOCK) WHERE DevicePublicKeySha256 = @keyHash)
                THROW 63544, N'Device registration refused: this key is registered to another installation.', 1;
            INSERT INTO Ace.DeviceRegistration (DeviceInstallationId, DevicePublicKeySpki, TierCode, TierName, InstanceName, AceOutpostVersionText, ClaimCodeHmac, RegisteredAtUtc, ExpiresAtUtc, EnrolledAtUtc)
            VALUES (@DeviceInstallationId, @DevicePublicKeySpki, @TierCode, @TierName, @InstanceName, @AceOutpostVersionText, @ClaimCodeHmac, @now, DATEADD(DAY, 7, @now), NULL);
            SET @disposition = N'Registered';
        END;
    COMMIT TRANSACTION;
    SELECT @disposition AS Disposition, r.DeviceInstallationId, r.DevicePublicKeySha256, r.TierCode, r.TierName, r.InstanceName,
           r.RegisteredAtUtc, r.ExpiresAtUtc, r.EnrolledAtUtc
    FROM Ace.DeviceRegistration AS r WHERE r.DeviceInstallationId = @DeviceInstallationId;
END;
GO

/* ---------- The AceCommander service, its database role, and the first user's password ----------
   Bill's decisions, directly in the Senior Developer chat, 2026-12-01: AceCommander gets its own table (not a wider
   Ace.HostService); the sign-in policy values are fixed here for now; a new role just for the AceCommander service;
   the first user's password goes in the V00041 runbook; the comparison profile is 'atap-hmac-sha256-argon2id-v1'.
   Before V00041 nothing wrote ATAPUtilities.AceCommanderDatabaseGeneration, AceAuth.SignInDeployment,
   AceAuth.ActiveEnrollmentProfile, AceAuth.ActiveEnrollment or Ace.UserIdentityBinding, so no one could sign in. The
   four procedures below write them. None has a grant: only the database owner (the runbook) runs them. */

/* One row for each AceCommander installation this database serves: where it runs, under which Windows account, and
   that account's server and database SIDs (the ones AceAuth.SignInDeployment pins). At most one is active per tier;
   a tier database serves one tier. Rows are never deleted (63616). Retiring a row is a later procedure. */
CREATE TABLE [Ace].[AceCommanderService]
(
    [OwnerUserId] uniqueidentifier NULL,
    [OwnerOrganizationId] uniqueidentifier NULL,
    [CreatedByUserId] uniqueidentifier NOT NULL,
    [AceCommanderServiceId] uniqueidentifier NOT NULL,
    [HostId] uniqueidentifier NOT NULL,
    [TierCode] varchar(16) COLLATE Latin1_General_100_BIN2 NOT NULL,
    [WindowsServiceName] nvarchar(256) NOT NULL,
    [ServiceAccountName] nvarchar(256) NOT NULL,
    [ServiceLoginSid] varbinary(85) NOT NULL,
    [DatabasePrincipalSid] varbinary(85) NOT NULL,
    [DatabaseUserName] nvarchar(128) NOT NULL,
    [RegisteredAtUtc] datetime2(7) NOT NULL,
    [RetiredAtUtc] datetime2(7) NULL,
    CONSTRAINT [PK_Ace_AceCommanderService] PRIMARY KEY ([AceCommanderServiceId]),
    CONSTRAINT [FK_Ace_AceCommanderService_Host] FOREIGN KEY ([HostId]) REFERENCES [Ace].[Host] ([HostId]),
    CONSTRAINT [FK_Ace_AceCommanderService_Tier] FOREIGN KEY ([TierCode]) REFERENCES [Ace].[DeploymentTier] ([TierCode]),
    CONSTRAINT [FK_Ace_AceCommanderService_OwnerUser] FOREIGN KEY ([OwnerUserId]) REFERENCES [Ace].[User] ([UserId]),
    CONSTRAINT [FK_Ace_AceCommanderService_OwnerOrganization] FOREIGN KEY ([OwnerOrganizationId]) REFERENCES [Ace].[Organization] ([OrganizationId]),
    CONSTRAINT [FK_Ace_AceCommanderService_CreatedBy] FOREIGN KEY ([CreatedByUserId]) REFERENCES [Ace].[User] ([UserId]),
    CONSTRAINT [CK_Ace_AceCommanderService_Owner] CHECK (([OwnerUserId] IS NOT NULL AND [OwnerOrganizationId] IS NULL) OR ([OwnerUserId] IS NULL AND [OwnerOrganizationId] IS NOT NULL)),
    CONSTRAINT [CK_Ace_AceCommanderService_Id] CHECK ([AceCommanderServiceId] <> '00000000-0000-0000-0000-000000000000'),
    CONSTRAINT [CK_Ace_AceCommanderService_Names] CHECK (LEN([WindowsServiceName]) > 0 AND [WindowsServiceName] = LTRIM(RTRIM([WindowsServiceName]))
        AND LEN([ServiceAccountName]) > 0 AND CHARINDEX(N'\', [ServiceAccountName]) > 1 AND LEN([DatabaseUserName]) > 0),
    CONSTRAINT [CK_Ace_AceCommanderService_Sids] CHECK (DATALENGTH([ServiceLoginSid]) > 0 AND DATALENGTH([DatabasePrincipalSid]) > 0),
    CONSTRAINT [CK_Ace_AceCommanderService_Times] CHECK ([RetiredAtUtc] IS NULL OR [RetiredAtUtc] > [RegisteredAtUtc])
);
CREATE UNIQUE INDEX [UX_Ace_AceCommanderService_ActiveTier] ON [Ace].[AceCommanderService] ([TierCode]) WHERE [RetiredAtUtc] IS NULL;
GO
CREATE TRIGGER [Ace].[TR_AceCommanderService_NoDelete] ON [Ace].[AceCommanderService]
AFTER DELETE AS
BEGIN
    SET NOCOUNT ON;
    IF EXISTS (SELECT 1 FROM deleted) THROW 63616, N'An AceCommander service row is never deleted.', 1;
END;
GO

/* The role for the AceCommander service account's database user, and nothing else. It holds no grant of its own: it is
   a member of the roles that already carry what AceCommander calls (V00033, V00034, V00036-V00041). Not a member of
   AceOperationalDataReader. */
CREATE ROLE [AceCommanderService] AUTHORIZATION [dbo];
ALTER ROLE [AceCommander] ADD MEMBER [AceCommanderService];
ALTER ROLE [AceCommanderAuthentication] ADD MEMBER [AceCommanderService];
ALTER ROLE [AceActiveAccountEnrollment] ADD MEMBER [AceCommanderService];
ALTER ROLE [AceDeviceGateway] ADD MEMBER [AceCommanderService];
GO

/* Registers this database's AceCommander, once per tier database, from the runbook. In one transaction:
     1. the Windows login @ServiceAccountName must exist and be a Windows user, not sysadmin (63611);
     2. its database user is created if missing (named as the login) and added to AceCommanderService;
     3. the Ace.AceCommanderService row (owned as its host is);
     4. the catalog generation, created once (ATAPUtilities.AceCommanderDatabaseGeneration);
     5. AceAuth.SignInDeployment with the fixed policy: ComparisonProfile 'atap-hmac-sha256-argon2id-v1', KdfParameters
        'm=65536,t=3,p=4' (V00034 requires it), PepperKeyVersion 1, AttemptSeconds 120, FailureThreshold 5,
        WindowSeconds 900, LockSeconds 900.
   The same call again is an ExactReplay. Another active AceCommander for the tier, or a deployment row with other
   values, is refused (63612); the ID used with other values, 63613. Only the database owner may run it (63610).
   Result: Disposition, AceCommanderServiceId, DatabaseUserName, CatalogGenerationId, PolicyRevision, ComparisonProfile,
   PepperKeyVersion. */
CREATE PROCEDURE [Ace].[RegisterAceCommanderService]
    @AceCommanderServiceId uniqueidentifier, @HostId uniqueidentifier, @TierCode varchar(16),
    @WindowsServiceName nvarchar(256), @ServiceAccountName nvarchar(256), @RegisteredByUserId uniqueidentifier
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;
    IF ISNULL(IS_MEMBER('db_owner'), 0) <> 1 THROW 63610, N'Refused: only the database owner may run this.', 1;
    IF @AceCommanderServiceId IS NULL OR @AceCommanderServiceId = '00000000-0000-0000-0000-000000000000'
       OR @HostId IS NULL OR NOT EXISTS (SELECT 1 FROM Ace.Host WHERE HostId = @HostId)
       OR @TierCode IS NULL OR NOT EXISTS (SELECT 1 FROM Ace.DeploymentTier WHERE TierCode = @TierCode)
       OR @WindowsServiceName IS NULL OR LEN(@WindowsServiceName) = 0 OR @WindowsServiceName <> LTRIM(RTRIM(@WindowsServiceName))
       OR @ServiceAccountName IS NULL OR CHARINDEX(N'\', @ServiceAccountName) < 2
       OR @RegisteredByUserId IS NULL OR NOT EXISTS (SELECT 1 FROM Ace.[User] WHERE UserId = @RegisteredByUserId)
        THROW 63449, N'AceCommander registration refused: missing or invalid value.', 1;
    DECLARE @loginSid varbinary(85) = (SELECT [sid] FROM sys.server_principals WHERE [name] = @ServiceAccountName AND [type] = 'U' AND is_disabled = 0);
    IF @loginSid IS NULL OR ISNULL(IS_SRVROLEMEMBER('sysadmin', @ServiceAccountName), 1) <> 0
        THROW 63611, N'AceCommander registration refused: the service account is not an enabled Windows login, or it is sysadmin.', 1;
    DECLARE @profile varchar(128) = 'atap-hmac-sha256-argon2id-v1', @kdf varchar(128) = 'm=65536,t=3,p=4', @pepper tinyint = 1,
            @attempt int = 120, @threshold int = 5, @window int = 900, @lock int = 900;
    DECLARE @now datetime2(7) = SYSUTCDATETIME(), @disposition nvarchar(16), @user nvarchar(128), @generation uniqueidentifier;
    DECLARE @ownerUser uniqueidentifier, @ownerOrganization uniqueidentifier;
    SELECT @ownerUser = OwnerUserId, @ownerOrganization = OwnerOrganizationId FROM Ace.Host WHERE HostId = @HostId;
    BEGIN TRANSACTION;
        DECLARE @eId uniqueidentifier, @eHost uniqueidentifier, @eTier varchar(16), @eName nvarchar(256), @eAccount nvarchar(256), @eRetired datetime2(7);
        SELECT @eId = AceCommanderServiceId, @eHost = HostId, @eTier = TierCode, @eName = WindowsServiceName, @eAccount = ServiceAccountName, @eRetired = RetiredAtUtc
        FROM Ace.AceCommanderService WITH (UPDLOCK, HOLDLOCK) WHERE AceCommanderServiceId = @AceCommanderServiceId;
        IF @eId IS NOT NULL AND (@eHost <> @HostId OR @eTier <> @TierCode OR @eName <> @WindowsServiceName OR @eAccount <> @ServiceAccountName OR @eRetired IS NOT NULL)
            THROW 63613, N'Refused: the ID is already used with other values.', 1;
        IF @eId IS NULL AND EXISTS (SELECT 1 FROM Ace.AceCommanderService WITH (UPDLOCK, HOLDLOCK) WHERE TierCode = @TierCode AND RetiredAtUtc IS NULL)
            THROW 63612, N'AceCommander registration refused: another AceCommander is registered, or the sign-in deployment has other values.', 1;
        /* The database user, named as the login; created only if the login has none. */
        SET @user = (SELECT [name] FROM sys.database_principals WHERE [sid] = @loginSid AND [type] = 'U');
        IF @user IS NULL
        BEGIN
            SET @user = @ServiceAccountName;
            DECLARE @create nvarchar(600) = N'CREATE USER ' + QUOTENAME(@user) + N' FOR LOGIN ' + QUOTENAME(@ServiceAccountName) + N';';
            EXEC sys.sp_executesql @create;
        END;
        IF ISNULL(IS_ROLEMEMBER('AceCommanderService', @user), 0) <> 1
        BEGIN
            DECLARE @add nvarchar(600) = N'ALTER ROLE [AceCommanderService] ADD MEMBER ' + QUOTENAME(@user) + N';';
            EXEC sys.sp_executesql @add;
        END;
        DECLARE @dbSid varbinary(85) = (SELECT [sid] FROM sys.database_principals WHERE [name] = @user);
        IF ISNULL(IS_ROLEMEMBER('db_owner', @user), 0) <> 0
            THROW 63611, N'AceCommander registration refused: the service account is not an enabled Windows login, or it is sysadmin.', 1;
        /* The catalog generation, once. */
        SET @generation = (SELECT CatalogGenerationId FROM ATAPUtilities.AceCommanderDatabaseGeneration WITH (UPDLOCK, HOLDLOCK) WHERE SingletonId = 1);
        IF @generation IS NULL
        BEGIN
            SET @generation = NEWID();
            INSERT INTO ATAPUtilities.AceCommanderDatabaseGeneration (SingletonId, CatalogGenerationId) VALUES (1, @generation);
        END;
        /* The sign-in deployment, with the fixed policy. */
        IF EXISTS (SELECT 1 FROM AceAuth.SignInDeployment WITH (UPDLOCK, HOLDLOCK) WHERE SingletonId = 1)
        BEGIN
            IF NOT EXISTS (SELECT 1 FROM AceAuth.SignInDeployment WHERE SingletonId = 1 AND GenerationId = @generation
                           AND ServiceLoginSid = @loginSid AND DatabasePrincipalSid = @dbSid AND ComparisonProfile = @profile
                           AND KdfParameters = @kdf AND PepperKeyVersion = @pepper AND AttemptSeconds = @attempt
                           AND FailureThreshold = @threshold AND WindowSeconds = @window AND LockSeconds = @lock)
                THROW 63612, N'AceCommander registration refused: another AceCommander is registered, or the sign-in deployment has other values.', 1;
        END
        ELSE
            INSERT INTO AceAuth.SignInDeployment (SingletonId, GenerationId, ServiceLoginSid, DatabasePrincipalSid, ComparisonProfile,
                KdfParameters, PepperKeyVersion, AttemptSeconds, FailureThreshold, WindowSeconds, LockSeconds)
            VALUES (1, @generation, @loginSid, @dbSid, @profile, @kdf, @pepper, @attempt, @threshold, @window, @lock);
        IF @eId IS NOT NULL SET @disposition = N'ExactReplay';
        ELSE
        BEGIN
            INSERT INTO Ace.AceCommanderService (OwnerUserId, OwnerOrganizationId, CreatedByUserId, AceCommanderServiceId, HostId, TierCode,
                WindowsServiceName, ServiceAccountName, ServiceLoginSid, DatabasePrincipalSid, DatabaseUserName, RegisteredAtUtc, RetiredAtUtc)
            VALUES (@ownerUser, @ownerOrganization, @RegisteredByUserId, @AceCommanderServiceId, @HostId, @TierCode,
                @WindowsServiceName, @ServiceAccountName, @loginSid, @dbSid, @user, @now, NULL);
            SET @disposition = N'Registered';
        END;
    COMMIT TRANSACTION;
    SELECT @disposition AS Disposition, @AceCommanderServiceId AS AceCommanderServiceId, @user AS DatabaseUserName,
           d.GenerationId AS CatalogGenerationId, CAST(d.PolicyRevision AS binary(8)) AS PolicyRevision,
           d.ComparisonProfile, d.PepperKeyVersion
    FROM AceAuth.SignInDeployment AS d WHERE d.SingletonId = 1;
END;
GO

/* Registers a host that is not made from a template (the first user's own machine): its Philote with an open
   validity period (AceAuth.EligibleSubject requires one), Manual provenance, its entity row, the host owned by
   @OrganizationId, and its Active Owner link through Ace.CreateHostOrganizationLink. The same call again is an
   ExactReplay; an ID already used with other values is refused (63613). Result: Disposition, HostId,
   HostOrganizationLinkId. */
CREATE PROCEDURE [Ace].[RegisterHost]
    @HostId uniqueidentifier, @HostDisplayName nvarchar(256), @OrganizationId uniqueidentifier,
    @HostOrganizationLinkId uniqueidentifier, @SourceReference nvarchar(512), @CreatedByUserId uniqueidentifier
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;
    DECLARE @principal uniqueidentifier = (SELECT PhiloteId FROM Ace.[User] WHERE UserId = @CreatedByUserId);
    IF @HostId IS NULL OR @HostOrganizationLinkId IS NULL OR @OrganizationId IS NULL OR @principal IS NULL
       OR '00000000-0000-0000-0000-000000000000' IN (@HostId, @HostOrganizationLinkId) OR @HostId = @HostOrganizationLinkId
       OR @HostDisplayName IS NULL OR LEN(@HostDisplayName) = 0 OR @SourceReference IS NULL OR LEN(@SourceReference) = 0
       OR NOT EXISTS (SELECT 1 FROM Ace.Organization WHERE OrganizationId = @OrganizationId)
        THROW 63449, N'Host registration refused: missing or invalid value.', 1;
    DECLARE @now datetime2(7) = SYSUTCDATETIME(), @disposition nvarchar(16);
    BEGIN TRANSACTION;
        IF EXISTS (SELECT 1 FROM Ace.Host WITH (UPDLOCK, HOLDLOCK) WHERE HostId = @HostId)
           OR EXISTS (SELECT 1 FROM ATAPUtilities.Philote WITH (UPDLOCK, HOLDLOCK) WHERE PhiloteId IN (@HostId, @HostOrganizationLinkId))
        BEGIN
            IF EXISTS (SELECT 1 FROM Ace.Host WHERE HostId = @HostId AND DisplayName = @HostDisplayName AND OwnerOrganizationId = @OrganizationId)
               AND EXISTS (SELECT 1 FROM Ace.HostOrganizationLink WHERE HostOrganizationLinkId = @HostOrganizationLinkId AND HostId = @HostId
                           AND OrganizationId = @OrganizationId AND LinkKindCode = 'Owner')
                SET @disposition = N'ExactReplay';
            ELSE
                THROW 63613, N'Refused: the ID is already used with other values.', 1;
        END
        ELSE
        BEGIN
            INSERT INTO ATAPUtilities.Philote (PhiloteId, AdditionalIdsStub) VALUES (@HostId, NULL);
            INSERT INTO ATAPUtilities.PhiloteValidityPeriod (PhiloteValidityPeriodId, PhiloteId, PreviousValidToUtc, ValidFromUtc, ValidToUtc)
            VALUES (NEWID(), @HostId, NULL, @now, NULL);
            INSERT INTO Ace.OrganizationFactProvenance (OwnerUserId, OwnerOrganizationId, CreatedByUserId, PhiloteId, PrincipalId, SourceReference, OccurredAtUtc, RecordedAtUtc, OriginKind)
            VALUES (NULL, @OrganizationId, @CreatedByUserId, @HostId, @principal, @SourceReference, @now, @now, 'Manual');
            INSERT INTO Ace.OrganizationEntity (OwnerUserId, OwnerOrganizationId, CreatedByUserId, EntityId, EntityTypeCode)
            VALUES (NULL, @OrganizationId, @CreatedByUserId, @HostId, 'Host');
            INSERT INTO Ace.Host (OwnerUserId, OwnerOrganizationId, CreatedByUserId, HostId, DisplayName)
            VALUES (NULL, @OrganizationId, @CreatedByUserId, @HostId, @HostDisplayName);
            DECLARE @link TABLE (Disposition nvarchar(16), HostOrganizationLinkId uniqueidentifier);
            INSERT INTO @link EXEC Ace.CreateHostOrganizationLink @HostOrganizationLinkId, @HostId, @OrganizationId, 'Owner', 'Active', NULL, NULL, @SourceReference, @CreatedByUserId;
            SET @disposition = N'Created';
        END;
    COMMIT TRANSACTION;
    SELECT @disposition AS Disposition, @HostId AS HostId, @HostOrganizationLinkId AS HostOrganizationLinkId;
END;
GO

/* Binds a user to their Windows account on a host (IdentityKindCode LocalAccount) and records it Verified by
   @VerifiedByUserId, who checked the account in person; @ObservationReference says how. Both rows are Philotes with
   Manual provenance, owned by the user; the binding has an open validity period. @SecurityIdentifier must be a local
   or domain account SID (S-1-5-21-a-b-c-rid). A SID may be bound to one user per host (63614). The same call again is
   an ExactReplay; an ID already used with other values is refused (63613). Result: Disposition, BindingId,
   BindingStateId. */
CREATE PROCEDURE [Ace].[BindLocalAccount]
    @BindingId uniqueidentifier, @BindingStateId uniqueidentifier, @UserId uniqueidentifier, @HostId uniqueidentifier,
    @SecurityIdentifier nvarchar(184), @RequestedAccountName nvarchar(256), @ObservationReference nvarchar(512),
    @VerifiedByUserId uniqueidentifier, @SourceReference nvarchar(512)
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;
    DECLARE @verifier uniqueidentifier = (SELECT PhiloteId FROM Ace.[User] WHERE UserId = @VerifiedByUserId);
    IF @BindingId IS NULL OR @BindingStateId IS NULL OR @BindingId = @BindingStateId
       OR '00000000-0000-0000-0000-000000000000' IN (@BindingId, @BindingStateId)
       OR @UserId IS NULL OR NOT EXISTS (SELECT 1 FROM Ace.[User] WHERE UserId = @UserId)
       OR @HostId IS NULL OR NOT EXISTS (SELECT 1 FROM Ace.Host WHERE HostId = @HostId) OR @verifier IS NULL
       OR @SecurityIdentifier IS NULL OR LEFT(@SecurityIdentifier, 9) <> N'S-1-5-21-' OR LEN(@SecurityIdentifier) < 17
       OR @SecurityIdentifier COLLATE Latin1_General_100_BIN2 LIKE N'%[^-0-9S]%' OR @SecurityIdentifier LIKE N'%[-][-]%' OR RIGHT(@SecurityIdentifier, 1) = N'-'
       OR (LEN(@SecurityIdentifier) - LEN(REPLACE(@SecurityIdentifier, N'-', N''))) <> 7
       OR @ObservationReference IS NULL OR LEN(@ObservationReference) = 0
       OR @SourceReference IS NULL OR LEN(@SourceReference) = 0
       OR (@RequestedAccountName IS NOT NULL AND LEN(@RequestedAccountName) = 0)
        THROW 63449, N'Account binding refused: missing or invalid value.', 1;
    DECLARE @now datetime2(7) = SYSUTCDATETIME(), @disposition nvarchar(16);
    BEGIN TRANSACTION;
        IF EXISTS (SELECT 1 FROM ATAPUtilities.Philote WITH (UPDLOCK, HOLDLOCK) WHERE PhiloteId IN (@BindingId, @BindingStateId))
        BEGIN
            IF EXISTS (SELECT 1 FROM Ace.UserIdentityBinding AS b JOIN Ace.UserIdentityBindingState AS s ON s.BindingId = b.BindingId
                       WHERE b.BindingId = @BindingId AND s.BindingStateId = @BindingStateId AND b.UserId = @UserId AND b.HostId = @HostId
                         AND b.IdentityKindCode = 'LocalAccount' AND b.SecurityIdentifier = @SecurityIdentifier COLLATE Latin1_General_100_BIN2
                         AND s.StatusCode = 'Verified' AND s.ObservationReference = @ObservationReference AND s.VerifiedByActorId = @verifier)
                SET @disposition = N'ExactReplay';
            ELSE
                THROW 63613, N'Refused: the ID is already used with other values.', 1;
        END
        ELSE
        BEGIN
            IF EXISTS (SELECT 1 FROM Ace.UserIdentityBinding AS b WITH (UPDLOCK, HOLDLOCK)
                       JOIN ATAPUtilities.PhiloteValidityPeriod AS v ON v.PhiloteId = b.BindingId
                       WHERE b.HostId = @HostId AND b.IdentityKindCode = 'LocalAccount'
                         AND b.SecurityIdentifier = @SecurityIdentifier COLLATE Latin1_General_100_BIN2 AND (v.ValidToUtc IS NULL OR v.ValidToUtc > @now))
                THROW 63614, N'Account binding refused: this account is already bound on this host.', 1;
            DECLARE @period uniqueidentifier = NEWID();
            INSERT INTO ATAPUtilities.Philote (PhiloteId, AdditionalIdsStub) VALUES (@BindingId, NULL), (@BindingStateId, NULL);
            INSERT INTO ATAPUtilities.PhiloteValidityPeriod (PhiloteValidityPeriodId, PhiloteId, PreviousValidToUtc, ValidFromUtc, ValidToUtc)
            VALUES (@period, @BindingId, NULL, @now, NULL);
            INSERT INTO Ace.OrganizationFactProvenance (OwnerUserId, OwnerOrganizationId, CreatedByUserId, PhiloteId, PrincipalId, SourceReference, OccurredAtUtc, RecordedAtUtc, OriginKind)
            VALUES (@UserId, NULL, @VerifiedByUserId, @BindingId, @verifier, @SourceReference, @now, @now, 'Manual'),
                   (@UserId, NULL, @VerifiedByUserId, @BindingStateId, @verifier, @SourceReference, @now, @now, 'Manual');
            INSERT INTO Ace.UserIdentityBinding (OwnerUserId, OwnerOrganizationId, CreatedByUserId, BindingId, UserId, IdentityKindCode, HostId, SecurityIdentifier, RequestedAccountName)
            VALUES (@UserId, NULL, @VerifiedByUserId, @BindingId, @UserId, 'LocalAccount', @HostId, @SecurityIdentifier, @RequestedAccountName);
            INSERT INTO Ace.UserIdentityBindingState (OwnerUserId, OwnerOrganizationId, CreatedByUserId, BindingStateId, BindingId, PhiloteValidityPeriodId,
                ValidFromUtc, ValidToUtc, StatusCode, ObservationReference, VerifiedByActorId, VerifiedAtUtc)
            VALUES (@UserId, NULL, @VerifiedByUserId, @BindingStateId, @BindingId, @period, @now, NULL, 'Verified', @ObservationReference, @verifier, @now);
            SET @disposition = N'Created';
        END;
    COMMIT TRANSACTION;
    SELECT @disposition AS Disposition, @BindingId AS BindingId, @BindingStateId AS BindingStateId;
END;
GO

/* Issues a one-use enrollment grant: the "independently authenticated custodian" step V00034 describes, run by the
   database owner from the runbook. The enrollment profile (one row) is written, or rewritten when its generation,
   policy revision, lookup-key revision or issuer differ or it ends before the grant; rewriting it invalidates any
   earlier unconsumed grant. Then the grant row, which stores only the SHA-256 of the 32-byte bearer token.
   Requires: the registered AceCommander's sign-in deployment (63615); a current Verified LocalAccount binding state of
   @UserId on @HostId; @UserId's person a current member of @OrganizationId; and @OrganizationId's Active Owner or
   SharedWith link on @HostId (63615). @ValidMinutes is 5 to 1440. The same call again is an ExactReplay; the request
   ID or token hash already used with other values is refused (63613).
   Result: what the runbook needs for AceCommander's grant file: Disposition, RequestId, CatalogGenerationId, HostId,
   IssuedAtUtc, ExpiresAtUtc, EndUserSidSha256 (hex, SHA-256 of the SID in UTF-16LE), BindingObservationReference,
   LookupKeyRevision, ComparisonProfile, PepperKeyVersion. */
CREATE PROCEDURE [AceAuth].[IssueActiveEnrollment]
    @RequestId uniqueidentifier, @UserId uniqueidentifier, @HostId uniqueidentifier, @OrganizationId uniqueidentifier,
    @BindingStateId uniqueidentifier, @LookupKeyRevision varchar(128), @ExpectedLookup binary(32), @TokenSha256 binary(32),
    @PresentationBinding binary(32), @IssuerReference nvarchar(256), @IssuerAuthorityReference nvarchar(256), @ValidMinutes int
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;
    IF @RequestId IS NULL OR @RequestId = '00000000-0000-0000-0000-000000000000' OR @UserId IS NULL OR @HostId IS NULL
       OR @OrganizationId IS NULL OR @BindingStateId IS NULL
       OR @LookupKeyRevision IS NULL OR LEN(@LookupKeyRevision) = 0 OR @ExpectedLookup IS NULL OR @TokenSha256 IS NULL
       OR @PresentationBinding IS NULL OR @IssuerReference IS NULL OR LEN(@IssuerReference) = 0
       OR @IssuerAuthorityReference IS NULL OR LEN(@IssuerAuthorityReference) = 0
       OR @ValidMinutes IS NULL OR @ValidMinutes NOT BETWEEN 5 AND 1440
        THROW 63449, N'Enrollment grant refused: missing or invalid value.', 1;
    DECLARE @now datetime2(7) = SYSUTCDATETIME();
    DECLARE @expires datetime2(7) = DATEADD(MINUTE, @ValidMinutes, @now), @disposition nvarchar(16);
    DECLARE @generation uniqueidentifier, @policy binary(8), @serviceSid varbinary(85), @profileName varchar(128), @pepper tinyint;
    DECLARE @person uniqueidentifier, @account uniqueidentifier, @sid nvarchar(184), @observation nvarchar(512);
    BEGIN TRANSACTION;
        SELECT @generation = d.GenerationId, @policy = d.PolicyRevision, @serviceSid = d.ServiceLoginSid, @profileName = d.ComparisonProfile, @pepper = d.PepperKeyVersion
        FROM AceAuth.SignInDeployment AS d WITH (HOLDLOCK)
        JOIN ATAPUtilities.AceCommanderDatabaseGeneration AS g WITH (HOLDLOCK) ON g.SingletonId = d.SingletonId AND g.CatalogGenerationId = d.GenerationId
        WHERE d.SingletonId = 1
          AND EXISTS (SELECT 1 FROM Ace.AceCommanderService AS a WHERE a.RetiredAtUtc IS NULL AND a.ServiceLoginSid = d.ServiceLoginSid);
        SELECT @person = u.PersonId, @account = u.PhiloteId FROM Ace.[User] AS u WHERE u.UserId = @UserId;
        SELECT @sid = b.SecurityIdentifier, @observation = s.ObservationReference
        FROM Ace.UserIdentityBindingState AS s WITH (HOLDLOCK)
        JOIN Ace.UserIdentityBinding AS b ON b.BindingId = s.BindingId
        JOIN ATAPUtilities.PhiloteValidityPeriod AS v ON v.PhiloteId = b.BindingId AND v.PhiloteValidityPeriodId = s.PhiloteValidityPeriodId
        WHERE s.BindingStateId = @BindingStateId AND b.UserId = @UserId AND b.HostId = @HostId AND b.IdentityKindCode = 'LocalAccount'
          AND s.StatusCode = 'Verified' AND s.ValidFromUtc <= @now AND (s.ValidToUtc IS NULL OR s.ValidToUtc > @now)
          AND v.ValidFromUtc <= @now AND (v.ValidToUtc IS NULL OR v.ValidToUtc > @now);
        IF @generation IS NULL OR @person IS NULL OR @sid IS NULL
           OR NOT EXISTS (SELECT 1 FROM Ace.Membership AS m JOIN ATAPUtilities.PhiloteValidityPeriod AS mv ON mv.PhiloteId = m.MembershipId
                          WHERE m.PersonId = @person AND m.OrganizationId = @OrganizationId AND mv.ValidFromUtc <= @now AND (mv.ValidToUtc IS NULL OR mv.ValidToUtc > @now))
           OR NOT EXISTS (SELECT 1 FROM Ace.ActiveHostOrganizationLink(@HostId, @now) WHERE OrganizationId = @OrganizationId AND LinkKindCode IN ('Owner', 'SharedWith'))
            THROW 63615, N'Enrollment grant refused: the AceCommander deployment, the verified account binding, the membership or the host link is missing.', 1;
        IF EXISTS (SELECT 1 FROM AceAuth.ActiveEnrollment WITH (UPDLOCK, HOLDLOCK) WHERE RequestId = @RequestId OR ProofSha256 = @TokenSha256)
        BEGIN
            IF EXISTS (SELECT 1 FROM AceAuth.ActiveEnrollment WHERE RequestId = @RequestId AND ProofSha256 = @TokenSha256 AND UserId = @UserId
                       AND HostId = @HostId AND OwnerOrganizationId = @OrganizationId AND BindingStateId = @BindingStateId
                       AND ExpectedLookup = @ExpectedLookup AND PresentationBinding = @PresentationBinding AND LookupKeyRevision = @LookupKeyRevision)
            BEGIN
                SET @disposition = N'ExactReplay';
                SELECT @expires = ExpiresAtUtc, @now = IssuedAtUtc FROM AceAuth.ActiveEnrollment WHERE RequestId = @RequestId;
            END
            ELSE
                THROW 63613, N'Refused: the ID is already used with other values.', 1;
        END
        ELSE
        BEGIN
            IF NOT EXISTS (SELECT 1 FROM AceAuth.ActiveEnrollmentProfile WITH (UPDLOCK, HOLDLOCK) WHERE SingletonId = 1)
                INSERT INTO AceAuth.ActiveEnrollmentProfile (SingletonId, GenerationId, SignInPolicyRevision, LookupKeyRevision, IssuerAuthorityReference, ValidFromUtc, ValidToUtc)
                VALUES (1, @generation, @policy, @LookupKeyRevision, @IssuerAuthorityReference, @now, @expires);
            ELSE IF NOT EXISTS (SELECT 1 FROM AceAuth.ActiveEnrollmentProfile WHERE SingletonId = 1 AND GenerationId = @generation
                                AND SignInPolicyRevision = @policy AND LookupKeyRevision = @LookupKeyRevision COLLATE Latin1_General_100_BIN2
                                AND IssuerAuthorityReference = @IssuerAuthorityReference AND ValidFromUtc <= @now AND ValidToUtc >= @expires)
                UPDATE AceAuth.ActiveEnrollmentProfile
                SET GenerationId = @generation, SignInPolicyRevision = @policy, LookupKeyRevision = @LookupKeyRevision,
                    IssuerAuthorityReference = @IssuerAuthorityReference, ValidFromUtc = @now, ValidToUtc = @expires
                WHERE SingletonId = 1;
            INSERT INTO AceAuth.ActiveEnrollment (EnrollmentProfileRevision, RequestId, GenerationId, UserId, PersonId, AccountPhiloteId, BindingStateId,
                HostId, OwnerOrganizationId, ServiceLoginSid, PolicyRevision, LookupKeyRevision, ExpectedLookup, ProofSha256, PresentationBinding,
                IssuerReference, IssuedAtUtc, ExpiresAtUtc, RevokedAtUtc, ConsumedAtUtc, CredentialRevision)
            SELECT p.ProfileRevision, @RequestId, @generation, @UserId, @person, @account, @BindingStateId,
                @HostId, @OrganizationId, @serviceSid, @policy, @LookupKeyRevision, @ExpectedLookup, @TokenSha256, @PresentationBinding,
                @IssuerReference, @now, @expires, NULL, NULL, NULL
            FROM AceAuth.ActiveEnrollmentProfile AS p WHERE p.SingletonId = 1;
            SET @disposition = N'Issued';
        END;
    COMMIT TRANSACTION;
    SELECT @disposition AS Disposition, @RequestId AS RequestId, @generation AS CatalogGenerationId, @HostId AS HostId,
           @now AS IssuedAtUtc, @expires AS ExpiresAtUtc,
           CONVERT(varchar(64), HASHBYTES('SHA2_256', @sid), 2) AS EndUserSidSha256, @observation AS BindingObservationReference,
           @LookupKeyRevision AS LookupKeyRevision, @profileName AS ComparisonProfile, @pepper AS PepperKeyVersion;
END;
GO

/* ---------- Grants ---------- */
/* SECURITY-STUB (as in V00038-V00040): granted to the device gateway role only until an AceCommander administration
   role exists. Replace in hardening. */
GRANT EXECUTE ON OBJECT::[Ace].[BootstrapFirstUser] TO [AceDeviceGateway];
GRANT EXECUTE ON OBJECT::[Ace].[ReadOrganizationStatus] TO [AceDeviceGateway];
GO
