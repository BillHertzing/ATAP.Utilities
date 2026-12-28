/*
  V00050 Organization creation completeness (R2), ATAPUtilities.Database 0.1.43.
  A forward migration: earlier scripts are never edited. Version assigned by the coordinator at commit (Bill's A44).
  R1's two safeguards for Ace.DefineOrganizationTier (63792, 63793) are in V00051, which runs after this one.
  Tier rows: AceCommander defines an organization's configured tiers itself, through Ace.DefineOrganizationTier, after
  BootstrapFirstUser (Ace commit 9abf5fd), so tier rows have one writer and this migration writes none. A caller of
  CreateProvisionalOrganizationAndHost defines tiers the same way, after it returns. Tier names (Bill, 2026-12-10):
  Experimental, Development, Integration, QA, Production; none is named here.
  Bill's decisions (typed directly in the R2 chat, 2026-12-09):
    D1  The creator of an organization is always a member and its Owner.
    D2  Owner is granted at creation, before email verification (AceCommander gates actions on verification).
    D3  Bill owns ATAP Consulting and ATAP Foundation.
    D4  R1 and R2 together (then "V00050"); R1's two safeguards in the next migration (then "V00051").
    D5  Join codes carrying a role: a later release; nothing here.
    Repair: no separate repair process for organizations that already exist. Their membership, validity periods and
        Owner come from their own seed data, through Ace.SeedOrganization (idempotent create-or-complete).

  What this migration does:
    1. Ace.CompleteOrganizationCreator (new, internal, no grant): inside the caller's transaction, gives an
       organization's creator (Ace.Organization.CreatedByUserId) what V00041's BootstrapFirstUser gives the first user:
         - an open validity period for the organization, when it has none;
         - the creator person's membership (Philote, provenance, owned by the organization), when missing;
         - an open validity period for that membership, when it has none;
         - Owner, through Ace.SetOrganizationRole's creator bootstrap (V00040), while the organization has no Owner.
       Every step is skipped when already done, so it is idempotent. It never changes or removes a row.
    2. Ace.CreateProvisionalOrganizationAndHost (CREATE OR ALTER of V00039): unchanged rules, plus
         - @CreatorMembershipId (optional, last; caller-minted so a retry is exact);
         - validity periods for the new organization and host;
         - CompleteOrganizationCreator in the same transaction (R2);
         - an ExactReplay also completes the creator, so an organization made by the V00039 version is completed by a
           replay.
       The creator must have a person (63791). The last result set gains MembershipOutcome and OwnerOutcome.
    3. Ace.SeedOrganization (new, database owner only, no grant): seed data for one organization. Creates it if
       missing (optionally Provisional, optionally recorded as owned by an owning organization, see below), or checks an
       existing one matches; then CompleteOrganizationCreator. One transaction; idempotent.

  Owned by Hertzing Household (Bill's question): the V6 schema allows this only partly.
    - Membership and roles belong to persons (Ace.Membership.PersonId; FK_Ace_OrganizationRoleState_Membership), and an
      organization row must own itself (CK_Ace_OrgSelf, V00031). So an organization cannot be another's member or Owner.
    - What Ace.SeedOrganization does instead: the creator person (Bill, the Household's Owner) becomes member and Owner;
      for a NEW organization, its provenance and OrganizationEntity rows are owned by @OwningOrganizationId (Hertzing
      Household) rather than by the user; the caller must administer that owning organization (63796).
    - Existing rows are never re-owned (no updates), so on EXPWHERTZING ATAP Consulting and ATAP Foundation keep their
      user-owned provenance. A real parent-organization relationship would be a new design item.

  Refusals: 63790-63799 (coordinator C1 addendum).
    63790 precondition (migration only; V00051 reuses it for its own precondition).
    63791 refused: the organization's creator has no person record.
    63792, 63793 are used by V00051.
    63794 refused: only a database owner may seed an organization.
    63795 refused: organization seed requires its own transaction.
    63796 refused: the creator does not administer the owning organization.
    63797 CompleteOrganizationCreator must run inside the caller's transaction.
    63798-63799 free (63800-63809 are used by the V00050 and V00051 rehearsal verifiers). Reused: 63449 (missing or invalid value), 63596 (an ID is already used with other values).

  Grants: CreateProvisionalOrganizationAndHost keeps its grant (ALTER keeps permissions). CompleteOrganizationCreator
  and SeedOrganization have no application grant; the former is reached by ownership chaining from the Ace procedures.
  Note: CompleteOrganizationCreator uses INSERT ... EXEC internally (to capture SetOrganizationRole), so a caller must
  not itself capture CreateProvisionalOrganizationAndHost or SeedOrganization with INSERT ... EXEC (SQL Server forbids
  nesting it).
*/
SET NOCOUNT ON;
SET XACT_ABORT ON;

IF OBJECT_ID(N'Ace.CreateProvisionalOrganizationAndHost', N'P') IS NULL
   OR OBJECT_ID(N'Ace.CreateHostOrganizationLink', N'P') IS NULL
   OR OBJECT_ID(N'Ace.SetOrganizationRole', N'P') IS NULL
   OR OBJECT_ID(N'Ace.UserAdministersOrganizationAt', N'IF') IS NULL
   OR OBJECT_ID(N'Ace.BootstrapFirstUser', N'P') IS NULL
   OR OBJECT_ID(N'Ace.CompleteOrganizationCreator', N'P') IS NOT NULL
   OR OBJECT_ID(N'Ace.SeedOrganization', N'P') IS NOT NULL
    THROW 63790, N'Organization-creation-completeness requires V00031-V00041 and must not have run.', 1;
GO

/* ---------- 1. R2: complete an organization's creator (internal) ----------
   Runs inside the caller's transaction (63797). @MembershipId is used only when a membership has to be created (NULL:
   a new ID). Outputs: @MembershipOutcome Created | AlreadyMember; @OwnerOutcome Granted | AlreadyOwner |
   OwnerAlreadyPresent (another person is Owner: nothing is granted, never a second Owner silently);
   @AddedValidityPeriods 0-2. */
CREATE PROCEDURE [Ace].[CompleteOrganizationCreator]
    @OrganizationId uniqueidentifier, @MembershipId uniqueidentifier, @SourceReference nvarchar(512),
    @MembershipOutcome nvarchar(16) OUTPUT, @OwnerOutcome nvarchar(24) OUTPUT, @AddedValidityPeriods int OUTPUT
AS
BEGIN
    SET NOCOUNT ON;
    IF @@TRANCOUNT = 0 THROW 63797, N'CompleteOrganizationCreator must run inside the caller''s transaction.', 1;
    IF @OrganizationId IS NULL OR @SourceReference IS NULL OR LEN(@SourceReference) = 0
        THROW 63449, N'Organization completion refused: missing or invalid value.', 1;
    DECLARE @now datetime2(7) = SYSUTCDATETIME();
    DECLARE @creator uniqueidentifier, @person uniqueidentifier, @account uniqueidentifier;
    SET @MembershipOutcome = NULL; SET @OwnerOutcome = NULL; SET @AddedValidityPeriods = 0;

    /* Serializes completions of one organization. */
    SELECT @creator = CreatedByUserId FROM Ace.Organization WITH (UPDLOCK, HOLDLOCK) WHERE OrganizationId = @OrganizationId;
    IF @creator IS NULL THROW 63449, N'Organization completion refused: missing or invalid value.', 1;
    SELECT @person = PersonId, @account = PhiloteId FROM Ace.[User] WHERE UserId = @creator;
    IF @person IS NULL THROW 63791, N'Refused: the organization''s creator has no person record.', 1;

    /* The organization's validity period (AceAuth.EligibleSubject, ConsumeActiveEnrollment and IssueActiveEnrollment
       require one). Only when it has none at all, so no period is ever overlapped or reopened. */
    IF NOT EXISTS (SELECT 1 FROM ATAPUtilities.PhiloteValidityPeriod WITH (UPDLOCK, HOLDLOCK) WHERE PhiloteId = @OrganizationId)
    BEGIN
        INSERT INTO ATAPUtilities.PhiloteValidityPeriod (PhiloteValidityPeriodId, PhiloteId, PreviousValidToUtc, ValidFromUtc, ValidToUtc)
        VALUES (NEWID(), @OrganizationId, NULL, @now, NULL);
        SET @AddedValidityPeriods += 1;
    END;

    /* The creator's membership, owned by the organization (as JoinPersonByCode and BootstrapFirstUser). */
    DECLARE @membership uniqueidentifier = (SELECT MembershipId FROM Ace.Membership WITH (UPDLOCK, HOLDLOCK)
                                            WHERE PersonId = @person AND OrganizationId = @OrganizationId);
    IF @membership IS NULL
    BEGIN
        IF @MembershipId IS NULL SET @MembershipId = NEWID();
        IF @MembershipId = '00000000-0000-0000-0000-000000000000'
           OR EXISTS (SELECT 1 FROM ATAPUtilities.Philote WITH (UPDLOCK, HOLDLOCK) WHERE PhiloteId = @MembershipId)
            THROW 63596, N'Onboarding refused: an ID is already used with other values.', 1;
        DECLARE @primary bit = CASE WHEN EXISTS (SELECT 1 FROM Ace.Membership WHERE PersonId = @person) THEN 0 ELSE 1 END;
        INSERT INTO ATAPUtilities.Philote (PhiloteId, AdditionalIdsStub) VALUES (@MembershipId, NULL);
        INSERT INTO Ace.OrganizationFactProvenance (OwnerUserId, OwnerOrganizationId, CreatedByUserId, PhiloteId, PrincipalId, SourceReference, OccurredAtUtc, RecordedAtUtc, OriginKind)
        VALUES (NULL, @OrganizationId, @creator, @MembershipId, @account, @SourceReference, @now, @now, 'Manual');
        INSERT INTO Ace.Membership (OwnerUserId, OwnerOrganizationId, CreatedByUserId, MembershipId, PersonId, OrganizationId, IsPrimary, MembershipKindCode)
        VALUES (NULL, @OrganizationId, @creator, @MembershipId, @person, @OrganizationId, @primary, 'Unspecified');
        SET @membership = @MembershipId;
        SET @MembershipOutcome = N'Created';
    END
    ELSE
        SET @MembershipOutcome = N'AlreadyMember';

    /* The membership's validity period, only when it has none at all. */
    IF NOT EXISTS (SELECT 1 FROM ATAPUtilities.PhiloteValidityPeriod WITH (UPDLOCK, HOLDLOCK) WHERE PhiloteId = @membership)
    BEGIN
        INSERT INTO ATAPUtilities.PhiloteValidityPeriod (PhiloteValidityPeriodId, PhiloteId, PreviousValidToUtc, ValidFromUtc, ValidToUtc)
        VALUES (NEWID(), @membership, NULL, @now, NULL);
        SET @AddedValidityPeriods += 1;
    END;

    /* Owner, through SetOrganizationRole's creator bootstrap (V00040), so the role row has exactly its shape. */
    IF EXISTS (SELECT 1 FROM Ace.OrganizationRolesAt(@creator, @OrganizationId, @now) WHERE RoleCode = 'Owner')
        SET @OwnerOutcome = N'AlreadyOwner';
    ELSE IF EXISTS (SELECT 1 FROM Ace.Membership AS mm
                    CROSS APPLY (SELECT TOP (1) s.IsGranted FROM Ace.OrganizationRoleState AS s WITH (UPDLOCK, HOLDLOCK)
                                 WHERE s.OrganizationId = mm.OrganizationId AND s.PersonId = mm.PersonId AND s.RoleCode = 'Owner'
                                   AND s.EffectiveFromUtc <= @now
                                 ORDER BY s.EffectiveFromUtc DESC) AS o
                    WHERE mm.OrganizationId = @OrganizationId AND o.IsGranted = 1)
        SET @OwnerOutcome = N'OwnerAlreadyPresent';
    ELSE
    BEGIN
        DECLARE @role TABLE (Disposition nvarchar(16), RoleCode varchar(16), IsGranted bit, EffectiveFromUtc datetime2(7));
        INSERT INTO @role EXEC Ace.SetOrganizationRole @OrganizationId, @person, 'Owner', 1, @creator;
        IF NOT EXISTS (SELECT 1 FROM @role WHERE Disposition = N'Changed' AND RoleCode = 'Owner' AND IsGranted = 1)
            THROW 63449, N'Organization completion refused: missing or invalid value.', 1;
        SET @OwnerOutcome = N'Granted';
    END;
END;
GO

/* ---------- 2. R2: CreateProvisionalOrganizationAndHost ----------
   As V00039 (rules, refusals 63449 and 63596, Provisional status, template provenance, the host's Owner link), plus:
   validity periods for the new organization and host; the creator's membership, its validity period and Owner
   (CompleteOrganizationCreator, D1/D2). The creator must have a person (63791). On an ExactReplay the creator is
   completed too. One transaction. Result sets: on a first call CreateHostOrganizationLink's, then this procedure's own
   (the last one). Tiers: the caller defines them afterwards with Ace.DefineOrganizationTier (as 9abf5fd does). */
CREATE OR ALTER PROCEDURE [Ace].[CreateProvisionalOrganizationAndHost]
    @OrganizationId uniqueidentifier, @OrganizationEntityTypeCode varchar(32), @OrganizationDisplayName nvarchar(256),
    @HostId uniqueidentifier, @HostDisplayName nvarchar(256), @HostOrganizationLinkId uniqueidentifier, @LinkStatusCode varchar(16),
    @TemplateId uniqueidentifier, @TemplateRevision nvarchar(64), @TemplateSchemaVersion nvarchar(64),
    @TemplateVocabularyVersion nvarchar(64), @TemplateContentHash binary(32), @SourceReference nvarchar(512),
    @CreatedByUserId uniqueidentifier,
    @CreatorMembershipId uniqueidentifier = NULL
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;
    DECLARE @now datetime2(7) = SYSUTCDATETIME();
    DECLARE @principal uniqueidentifier, @creatorPerson uniqueidentifier;
    SELECT @principal = PhiloteId, @creatorPerson = PersonId FROM Ace.[User] WHERE UserId = @CreatedByUserId;
    IF @OrganizationId IS NULL OR @HostId IS NULL OR @HostOrganizationLinkId IS NULL OR @CreatedByUserId IS NULL OR @principal IS NULL
       OR @OrganizationId = @HostId OR @OrganizationId = @HostOrganizationLinkId OR @HostId = @HostOrganizationLinkId
       OR @CreatorMembershipId IN (@OrganizationId, @HostId, @HostOrganizationLinkId, '00000000-0000-0000-0000-000000000000')
       OR ISNULL(@OrganizationEntityTypeCode, '') NOT IN ('Organization', 'Household')
       OR @OrganizationDisplayName IS NULL OR LEN(@OrganizationDisplayName) = 0 OR @HostDisplayName IS NULL OR LEN(@HostDisplayName) = 0
       OR ISNULL(@LinkStatusCode, '') NOT IN ('Planned', 'Active')
       OR @TemplateId IS NULL OR @TemplateRevision IS NULL OR LEN(@TemplateRevision) = 0 OR @TemplateSchemaVersion IS NULL OR LEN(@TemplateSchemaVersion) = 0
       OR @TemplateVocabularyVersion IS NULL OR LEN(@TemplateVocabularyVersion) = 0 OR @TemplateContentHash IS NULL
       OR @SourceReference IS NULL OR LEN(@SourceReference) = 0
        THROW 63449, N'Provisional onboarding refused: missing or invalid value.', 1;
    IF @creatorPerson IS NULL
        THROW 63791, N'Refused: the organization''s creator has no person record.', 1;
    DECLARE @disposition nvarchar(16), @membershipOutcome nvarchar(16), @ownerOutcome nvarchar(24), @addedPeriods int;
    BEGIN TRANSACTION;
        DECLARE @oFound bit = 0, @hFound bit = 0, @lFound bit = 0;
        SELECT @oFound = 1 FROM Ace.Organization WITH (UPDLOCK, HOLDLOCK) WHERE OrganizationId = @OrganizationId;
        SELECT @hFound = 1 FROM Ace.Host WITH (UPDLOCK, HOLDLOCK) WHERE HostId = @HostId;
        SELECT @lFound = 1 FROM Ace.HostOrganizationLink WITH (UPDLOCK, HOLDLOCK)
        WHERE HostOrganizationLinkId = @HostOrganizationLinkId AND HostId = @HostId AND OrganizationId = @OrganizationId AND LinkKindCode = 'Owner';
        IF @oFound = 1 OR @hFound = 1 OR @lFound = 1 OR EXISTS (SELECT 1 FROM ATAPUtilities.Philote WHERE PhiloteId IN (@OrganizationId, @HostId, @HostOrganizationLinkId))
        BEGIN
            IF @oFound = 1 AND @hFound = 1 AND @lFound = 1
               AND EXISTS (SELECT 1 FROM Ace.Organization WHERE OrganizationId = @OrganizationId AND DisplayName = @OrganizationDisplayName
                           AND EntityTypeCode = @OrganizationEntityTypeCode AND CreatedByUserId = @CreatedByUserId)
               AND EXISTS (SELECT 1 FROM Ace.Host WHERE HostId = @HostId AND DisplayName = @HostDisplayName)
               AND EXISTS (SELECT 1 FROM Ace.OrganizationFactProvenance WHERE PhiloteId = @OrganizationId AND OriginKind = 'Template'
                           AND TemplateId = @TemplateId AND TemplateContentHash = @TemplateContentHash)
                SET @disposition = N'ExactReplay';
            ELSE
                THROW 63596, N'Onboarding refused: an ID is already used with other values.', 1;
        END
        ELSE
        BEGIN
            /* The organization: Philote, provenance and entity owned by the creating user; the organization owns itself. */
            INSERT INTO ATAPUtilities.Philote (PhiloteId, AdditionalIdsStub) VALUES (@OrganizationId, NULL);
            INSERT INTO Ace.OrganizationFactProvenance (OwnerUserId, OwnerOrganizationId, CreatedByUserId, PhiloteId, PrincipalId, SourceReference, OccurredAtUtc, RecordedAtUtc, OriginKind,
                TemplateId, TemplateRevision, TemplateSchemaVersion, TemplateVocabularyVersion, TemplateContentHash)
            VALUES (@CreatedByUserId, NULL, @CreatedByUserId, @OrganizationId, @principal, @SourceReference, @now, @now, 'Template',
                @TemplateId, @TemplateRevision, @TemplateSchemaVersion, @TemplateVocabularyVersion, @TemplateContentHash);
            INSERT INTO Ace.OrganizationEntity (OwnerUserId, OwnerOrganizationId, CreatedByUserId, EntityId, EntityTypeCode)
            VALUES (@CreatedByUserId, NULL, @CreatedByUserId, @OrganizationId, @OrganizationEntityTypeCode);
            INSERT INTO Ace.Organization (OwnerUserId, OwnerOrganizationId, CreatedByUserId, OrganizationId, EntityTypeCode, DisplayName, DefaultMemberRoleId)
            VALUES (NULL, @OrganizationId, @CreatedByUserId, @OrganizationId, @OrganizationEntityTypeCode, @OrganizationDisplayName, NULL);
            /* The host, owned by the new organization, with its validity period (as V00041's RegisterHost). */
            INSERT INTO ATAPUtilities.Philote (PhiloteId, AdditionalIdsStub) VALUES (@HostId, NULL);
            INSERT INTO ATAPUtilities.PhiloteValidityPeriod (PhiloteValidityPeriodId, PhiloteId, PreviousValidToUtc, ValidFromUtc, ValidToUtc)
            VALUES (NEWID(), @HostId, NULL, @now, NULL);
            INSERT INTO Ace.OrganizationFactProvenance (OwnerUserId, OwnerOrganizationId, CreatedByUserId, PhiloteId, PrincipalId, SourceReference, OccurredAtUtc, RecordedAtUtc, OriginKind,
                TemplateId, TemplateRevision, TemplateSchemaVersion, TemplateVocabularyVersion, TemplateContentHash)
            VALUES (NULL, @OrganizationId, @CreatedByUserId, @HostId, @principal, @SourceReference, @now, @now, 'Template',
                @TemplateId, @TemplateRevision, @TemplateSchemaVersion, @TemplateVocabularyVersion, @TemplateContentHash);
            INSERT INTO Ace.OrganizationEntity (OwnerUserId, OwnerOrganizationId, CreatedByUserId, EntityId, EntityTypeCode)
            VALUES (NULL, @OrganizationId, @CreatedByUserId, @HostId, 'Host');
            INSERT INTO Ace.Host (OwnerUserId, OwnerOrganizationId, CreatedByUserId, HostId, DisplayName)
            VALUES (NULL, @OrganizationId, @CreatedByUserId, @HostId, @HostDisplayName);
            /* Both start Provisional. */
            INSERT INTO Ace.OrganizationEntityProvisioningState (OwnerUserId, OwnerOrganizationId, CreatedByUserId, ProvisioningStateId, EntityId, StatusCode, EffectiveFromUtc, RecordedAtUtc)
            VALUES (NULL, @OrganizationId, @CreatedByUserId, NEWID(), @OrganizationId, 'Provisional', @now, @now),
                   (NULL, @OrganizationId, @CreatedByUserId, NEWID(), @HostId, 'Provisional', @now, @now);
            /* The host's Owner link (V00038; its own transaction nests inside this one). */
            EXEC Ace.CreateHostOrganizationLink @HostOrganizationLinkId, @HostId, @OrganizationId, 'Owner', @LinkStatusCode, NULL, NULL, @SourceReference, @CreatedByUserId;
            SET @disposition = N'Created';
        END;

        /* R2 (D1, D2): the organization's validity period, the creator's membership and its validity period, Owner. */
        EXEC Ace.CompleteOrganizationCreator @OrganizationId, @CreatorMembershipId, @SourceReference,
            @membershipOutcome OUTPUT, @ownerOutcome OUTPUT, @addedPeriods OUTPUT;
    COMMIT TRANSACTION;
    SELECT @disposition AS Disposition, @OrganizationId AS OrganizationId, @HostId AS HostId, @HostOrganizationLinkId AS HostOrganizationLinkId,
           @membershipOutcome AS MembershipOutcome, @ownerOutcome AS OwnerOutcome;
END;
GO

/* ---------- 3. Seed data for one organization (database owner only) ----------
   Creates the organization if it does not exist, or checks an existing one has these values (63596); then completes
   its creator (membership, validity periods, Owner). For a new organization only:
     - @ProvisioningStatusCode 'Provisional' records it Provisional (D26); NULL records no status;
     - @OwningOrganizationId (for example Hertzing Household) owns its provenance and OrganizationEntity rows; NULL:
       the creator user owns them (as V00039). The creator must administer the owning organization (63796).
   An existing organization is never changed, re-owned or given a status. One transaction (63795); idempotent: the same
   call again answers OrganizationOutcome Existing, MembershipOutcome AlreadyMember, OwnerOutcome AlreadyOwner, 0 periods. */
CREATE PROCEDURE [Ace].[SeedOrganization]
    @OrganizationId uniqueidentifier, @OrganizationEntityTypeCode varchar(32), @OrganizationDisplayName nvarchar(256),
    @CreatorUserId uniqueidentifier, @CreatorMembershipId uniqueidentifier, @SourceReference nvarchar(512),
    @OwningOrganizationId uniqueidentifier = NULL, @ProvisioningStatusCode varchar(16) = NULL
AS
BEGIN
    SET NOCOUNT ON;
    IF ISNULL(IS_MEMBER('db_owner'), 0) <> 1
        THROW 63794, N'Refused: only a database owner may seed an organization.', 1;
    IF @@TRANCOUNT <> 0
        THROW 63795, N'Refused: organization seed requires its own transaction.', 1;
    SET XACT_ABORT ON;
    DECLARE @now datetime2(7) = SYSUTCDATETIME();
    DECLARE @account uniqueidentifier, @person uniqueidentifier;
    SELECT @account = PhiloteId, @person = PersonId FROM Ace.[User] WHERE UserId = @CreatorUserId;
    IF @OrganizationId IS NULL OR @OrganizationId = '00000000-0000-0000-0000-000000000000'
       OR @CreatorUserId IS NULL OR @account IS NULL OR @CreatorMembershipId IS NULL OR @CreatorMembershipId = @OrganizationId
       OR ISNULL(@OrganizationEntityTypeCode, '') NOT IN ('Organization', 'Household')
       OR @OrganizationDisplayName IS NULL OR LEN(@OrganizationDisplayName) = 0
       OR @SourceReference IS NULL OR LEN(@SourceReference) = 0
       OR (@ProvisioningStatusCode IS NOT NULL AND @ProvisioningStatusCode <> 'Provisional')
       OR @OwningOrganizationId = @OrganizationId
       OR (@OwningOrganizationId IS NOT NULL AND NOT EXISTS (SELECT 1 FROM Ace.Organization WHERE OrganizationId = @OwningOrganizationId))
        THROW 63449, N'Organization seed refused: missing or invalid value.', 1;
    IF @person IS NULL
        THROW 63791, N'Refused: the organization''s creator has no person record.', 1;
    IF @OwningOrganizationId IS NOT NULL
       AND NOT EXISTS (SELECT 1 FROM Ace.UserAdministersOrganizationAt(@CreatorUserId, @OwningOrganizationId, @now))
        THROW 63796, N'Refused: the creator does not administer the owning organization.', 1;
    DECLARE @organizationOutcome nvarchar(16), @membershipOutcome nvarchar(16), @ownerOutcome nvarchar(24), @addedPeriods int;
    BEGIN TRANSACTION;
        IF EXISTS (SELECT 1 FROM Ace.Organization WITH (UPDLOCK, HOLDLOCK) WHERE OrganizationId = @OrganizationId)
        BEGIN
            IF NOT EXISTS (SELECT 1 FROM Ace.Organization WHERE OrganizationId = @OrganizationId AND DisplayName = @OrganizationDisplayName
                           AND EntityTypeCode = @OrganizationEntityTypeCode AND CreatedByUserId = @CreatorUserId)
                THROW 63596, N'Onboarding refused: an ID is already used with other values.', 1;
            SET @organizationOutcome = N'Existing';
        END
        ELSE
        BEGIN
            IF EXISTS (SELECT 1 FROM ATAPUtilities.Philote WITH (UPDLOCK, HOLDLOCK) WHERE PhiloteId = @OrganizationId)
                THROW 63596, N'Onboarding refused: an ID is already used with other values.', 1;
            DECLARE @ownerUser uniqueidentifier = CASE WHEN @OwningOrganizationId IS NULL THEN @CreatorUserId END;
            INSERT INTO ATAPUtilities.Philote (PhiloteId, AdditionalIdsStub) VALUES (@OrganizationId, NULL);
            INSERT INTO Ace.OrganizationFactProvenance (OwnerUserId, OwnerOrganizationId, CreatedByUserId, PhiloteId, PrincipalId, SourceReference, OccurredAtUtc, RecordedAtUtc, OriginKind)
            VALUES (@ownerUser, @OwningOrganizationId, @CreatorUserId, @OrganizationId, @account, @SourceReference, @now, @now, 'Manual');
            INSERT INTO Ace.OrganizationEntity (OwnerUserId, OwnerOrganizationId, CreatedByUserId, EntityId, EntityTypeCode)
            VALUES (@ownerUser, @OwningOrganizationId, @CreatorUserId, @OrganizationId, @OrganizationEntityTypeCode);
            INSERT INTO Ace.Organization (OwnerUserId, OwnerOrganizationId, CreatedByUserId, OrganizationId, EntityTypeCode, DisplayName, DefaultMemberRoleId)
            VALUES (NULL, @OrganizationId, @CreatorUserId, @OrganizationId, @OrganizationEntityTypeCode, @OrganizationDisplayName, NULL);
            IF @ProvisioningStatusCode = 'Provisional'
                INSERT INTO Ace.OrganizationEntityProvisioningState (OwnerUserId, OwnerOrganizationId, CreatedByUserId, ProvisioningStateId, EntityId, StatusCode, EffectiveFromUtc, RecordedAtUtc)
                VALUES (NULL, @OrganizationId, @CreatorUserId, NEWID(), @OrganizationId, 'Provisional', @now, @now);
            SET @organizationOutcome = N'Created';
        END;
        EXEC Ace.CompleteOrganizationCreator @OrganizationId, @CreatorMembershipId, @SourceReference,
            @membershipOutcome OUTPUT, @ownerOutcome OUTPUT, @addedPeriods OUTPUT;
    COMMIT TRANSACTION;
    SELECT @OrganizationId AS OrganizationId, @organizationOutcome AS OrganizationOutcome, @membershipOutcome AS MembershipOutcome,
           @ownerOutcome AS OwnerOutcome, @addedPeriods AS AddedValidityPeriods;
END;
GO
