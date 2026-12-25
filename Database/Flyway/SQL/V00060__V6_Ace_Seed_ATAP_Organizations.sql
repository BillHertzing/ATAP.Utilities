/*
  V00060: the ATAP organization seed (task 17.73).
  ATAP Consulting and ATAP Foundation on every database: Provisional, linked to Hertzing Household, Bill as Owner.
  Forward migration on top of V00057; earlier scripts are never edited.

  1. Ace.SeedAtapOrganizations (new, no grant): creates or completes the two organizations when Hertzing Household
     exists and its creator has a person and administers it. It returns no result set. An existing organization is
     never changed, re-owned or given a status; only a missing membership, validity period or Owner is added.
  2. Ace.BootstrapFirstUser (CREATE OR ALTER): V00041's text, plus the call, when it creates Hertzing Household.
     This covers a new, empty database.
  3. The last batch runs the procedure once. This covers a database that already has the Household.

  "Linked under the Household" is the existing provenance link (as V00050's @OwningOrganizationId): the new
  organizations' provenance and OrganizationEntity rows are owned by the Household. Each organization owns itself.
  Refusals: 63798 migration precondition. Reused: 63596 (an ID or publisher name is already used with other values).
*/
SET NOCOUNT ON;
SET XACT_ABORT ON;

IF OBJECT_ID(N'Ace.BootstrapFirstUser', N'P') IS NULL
   OR OBJECT_ID(N'Ace.CompleteOrganizationCreator', N'P') IS NULL
   OR OBJECT_ID(N'Ace.UserAdministersOrganizationAt', N'IF') IS NULL
   OR OBJECT_ID(N'Ace.SeedAtapOrganizations', N'P') IS NOT NULL
    THROW 63798, N'Seed-ATAP-organizations requires V00041 and V00050 and must not have run.', 1;
GO

CREATE PROCEDURE [Ace].[SeedAtapOrganizations]
    @Outcome nvarchar(24) = NULL OUTPUT   /* Seeded | NoHousehold | NotAdministered */
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;
    DECLARE @household uniqueidentifier = 'dcb6f98f-b069-4900-bacd-279ff0f081fd';
    DECLARE @source nvarchar(512) = N'ATAP organization seed; Bill, 2026-12-23';
    DECLARE @now datetime2(7) = SYSUTCDATETIME();
    DECLARE @creator uniqueidentifier, @account uniqueidentifier, @person uniqueidentifier;
    DECLARE @organization uniqueidentifier, @name nvarchar(256), @membership uniqueidentifier;
    DECLARE @membershipOutcome nvarchar(16), @ownerOutcome nvarchar(24), @addedPeriods int;

    BEGIN TRANSACTION;
        SELECT @creator = CreatedByUserId FROM Ace.Organization WITH (UPDLOCK, HOLDLOCK)
        WHERE OrganizationId = @household AND EntityTypeCode = 'Household';
        SELECT @account = PhiloteId, @person = PersonId FROM Ace.[User] WHERE UserId = @creator;
        IF @creator IS NULL
            SET @Outcome = N'NoHousehold';
        ELSE IF @person IS NULL
             OR NOT EXISTS (SELECT 1 FROM Ace.UserAdministersOrganizationAt(@creator, @household, @now))
            SET @Outcome = N'NotAdministered';
        ELSE
        BEGIN
            /* The IDs are those already on Experimental, so every tier has the same rows. */
            DECLARE @seed TABLE (OrganizationId uniqueidentifier, DisplayName nvarchar(256), MembershipId uniqueidentifier);
            INSERT INTO @seed VALUES
                ('92000002-0000-0000-0000-5882b179d36b', N'ATAP Consulting', '2830882a-78f3-4515-be7b-5a1d3eaa02c3'),
                ('92000002-0000-0000-0000-cffa6a1b4e87', N'ATAP Foundation', '72bad259-9873-46d7-89c8-611325f871bf');
            WHILE EXISTS (SELECT 1 FROM @seed)
            BEGIN
                SELECT TOP (1) @organization = OrganizationId, @name = DisplayName, @membership = MembershipId
                FROM @seed ORDER BY DisplayName;
                IF EXISTS (SELECT 1 FROM Ace.Organization WITH (UPDLOCK, HOLDLOCK) WHERE OrganizationId = @organization)
                BEGIN
                    IF NOT EXISTS (SELECT 1 FROM Ace.Organization WHERE OrganizationId = @organization
                                   AND DisplayName = @name AND EntityTypeCode = 'Organization' AND CreatedByUserId = @creator)
                        THROW 63596, N'Organization seed refused: an ATAP organization ID is already used with other values.', 1;
                END
                ELSE
                BEGIN
                    IF EXISTS (SELECT 1 FROM ATAPUtilities.Philote WITH (UPDLOCK, HOLDLOCK) WHERE PhiloteId = @organization)
                       OR EXISTS (SELECT 1 FROM Ace.Organization WHERE DisplayName = @name AND EntityTypeCode = 'Organization')
                        THROW 63596, N'Organization seed refused: an ATAP organization ID or name is already used with other values.', 1;
                    INSERT INTO ATAPUtilities.Philote (PhiloteId, AdditionalIdsStub) VALUES (@organization, NULL);
                    INSERT INTO Ace.OrganizationFactProvenance (OwnerUserId, OwnerOrganizationId, CreatedByUserId, PhiloteId, PrincipalId, SourceReference, OccurredAtUtc, RecordedAtUtc, OriginKind)
                    VALUES (NULL, @household, @creator, @organization, @account, @source, @now, @now, 'Manual');
                    INSERT INTO Ace.OrganizationEntity (OwnerUserId, OwnerOrganizationId, CreatedByUserId, EntityId, EntityTypeCode)
                    VALUES (NULL, @household, @creator, @organization, 'Organization');
                    INSERT INTO Ace.Organization (OwnerUserId, OwnerOrganizationId, CreatedByUserId, OrganizationId, EntityTypeCode, DisplayName, DefaultMemberRoleId)
                    VALUES (NULL, @organization, @creator, @organization, 'Organization', @name, NULL);
                    INSERT INTO Ace.OrganizationEntityProvisioningState (OwnerUserId, OwnerOrganizationId, CreatedByUserId, ProvisioningStateId, EntityId, StatusCode, EffectiveFromUtc, RecordedAtUtc)
                    VALUES (NULL, @organization, @creator, NEWID(), @organization, 'Provisional', @now, @now);
                END;
                EXEC Ace.CompleteOrganizationCreator @organization, @membership, @source,
                    @membershipOutcome OUTPUT, @ownerOutcome OUTPUT, @addedPeriods OUTPUT;
                DELETE FROM @seed WHERE OrganizationId = @organization;
            END;
            SET @Outcome = N'Seeded';
        END;
    COMMIT TRANSACTION;
END;
GO

/* ---------- V00041's BootstrapFirstUser, unchanged except the block marked NEW ---------- */
CREATE OR ALTER PROCEDURE [Ace].[BootstrapFirstUser]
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
            /* NEW: Bill's Household brings ATAP Consulting and ATAP Foundation with it, in this transaction. Reached by
               ownership chaining, so the caller needs no new grant. Another household ID seeds nothing. */
            IF @OrganizationId = 'dcb6f98f-b069-4900-bacd-279ff0f081fd' AND @OrganizationEntityTypeCode = 'Household'
            BEGIN
                DECLARE @seedOutcome nvarchar(24);
                EXEC Ace.SeedAtapOrganizations @Outcome = @seedOutcome OUTPUT;
            END;
            SET @disposition = N'Created';
        END;
    COMMIT TRANSACTION;
    SELECT @disposition AS Disposition, @UserId AS UserId, @PersonId AS PersonId, @OrganizationId AS OrganizationId,
           @MembershipId AS MembershipId, CAST('Owner' AS varchar(16)) AS RoleCode;
END;
GO

/* ---------- A database that already has the Household ---------- */
DECLARE @outcome nvarchar(24);
EXEC Ace.SeedAtapOrganizations @Outcome = @outcome OUTPUT;
PRINT N'ATAP organization seed: ' + @outcome;
GO
