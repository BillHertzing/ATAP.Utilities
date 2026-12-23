/* V00057: a suspended account has no organization role and cannot give one (task 17.70, item N1).
   Ace.OrganizationRolesAt (V00040) checked membership and role but not the account, so a suspended account kept its
   roles and could still give roles to others. Both changes are in place; ALTER keeps the V00040 grants and signatures.
   1. Ace.OrganizationRolesAt returns no role unless the account is active at @At (AceAuth.CurrentActiveAccount, V00032,
      the same rule as sign-in). Every caller follows. The role history is not changed, so the roles return when the
      account is active again. Pending and Closed accounts, and accounts with no state, hold no roles either.
   2. Ace.SetOrganizationRole:
      - the creator bootstrap needs an active account. It still opens only while NO Owner is recorded, so suspending the
        only Owner never lets the organization's creator take over;
      - the last-Owner rule (63601) counts only the other Owners whose account is active.
   Not changed: an organization whose only Owner is suspended has nobody who can grant Owner until the account is active
   again. 63606 is the migration precondition only, as in V00041. */
SET NOCOUNT ON;
SET XACT_ABORT ON;

IF OBJECT_ID(N'Ace.OrganizationRolesAt', N'IF') IS NULL
   OR OBJECT_ID(N'Ace.SetOrganizationRole', N'P') IS NULL
   OR OBJECT_ID(N'AceAuth.CurrentActiveAccount', N'IF') IS NULL
   OR OBJECT_ID(N'Ace.BootstrapFirstUser', N'P') IS NULL
    THROW 63606, N'This migration requires V00032, V00040 and V00041.', 1;
GO

/* As V00040, plus: the account must be active at @At. */
ALTER FUNCTION [Ace].[OrganizationRolesAt] (@UserId uniqueidentifier, @OrganizationId uniqueidentifier, @At datetime2(7))
RETURNS TABLE
AS RETURN
    SELECT r.RoleCode
    FROM AceAuth.CurrentActiveAccount(@UserId, @At) AS u
    JOIN Ace.Membership AS m ON m.PersonId = u.PersonId AND m.OrganizationId = @OrganizationId
    CROSS APPLY (VALUES ('Member'), ('Developer'), ('Administrator'), ('Owner')) AS r (RoleCode)
    CROSS APPLY (SELECT TOP (1) s.IsGranted FROM Ace.OrganizationRoleState AS s
                 WHERE s.OrganizationId = @OrganizationId AND s.PersonId = u.PersonId AND s.RoleCode = r.RoleCode
                   AND s.EffectiveFromUtc <= @At
                 ORDER BY s.EffectiveFromUtc DESC) AS cs
    WHERE cs.IsGranted = 1;
GO

/* As V00040, with the active-account rules described at the top. */
ALTER PROCEDURE [Ace].[SetOrganizationRole]
    @OrganizationId uniqueidentifier, @PersonId uniqueidentifier, @RoleCode varchar(16), @IsGranted bit,
    @ActingUserId uniqueidentifier
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;
    IF @OrganizationId IS NULL OR @PersonId IS NULL OR @IsGranted IS NULL OR @ActingUserId IS NULL
       OR ISNULL(@RoleCode, '') NOT IN ('Member', 'Developer', 'Administrator', 'Owner')
       OR NOT EXISTS (SELECT 1 FROM Ace.[User] WHERE UserId = @ActingUserId)
       OR NOT EXISTS (SELECT 1 FROM Ace.Organization WHERE OrganizationId = @OrganizationId)
        THROW 63449, N'Role change refused: missing or invalid value.', 1;
    DECLARE @now datetime2(7) = SYSUTCDATETIME();
    BEGIN TRANSACTION;
        /* Serializes role changes of one organization (the key range of UQ_Ace_OrganizationRoleState_Effective). */
        DECLARE @ownerCount int = (SELECT COUNT(*) FROM Ace.OrganizationRoleState AS s WITH (UPDLOCK, HOLDLOCK)
                                   WHERE s.OrganizationId = @OrganizationId AND s.RoleCode = 'Owner'
                                     AND s.EffectiveFromUtc = (SELECT MAX(x.EffectiveFromUtc) FROM Ace.OrganizationRoleState AS x WITH (UPDLOCK, HOLDLOCK)
                                                               WHERE x.OrganizationId = s.OrganizationId AND x.RoleCode = 'Owner' AND x.PersonId = s.PersonId
                                                                 AND x.EffectiveFromUtc <= @now)
                                     AND s.IsGranted = 1
                                     AND EXISTS (SELECT 1 FROM Ace.Membership AS m WHERE m.PersonId = s.PersonId AND m.OrganizationId = s.OrganizationId));
        /* The number of Owners, other than @PersonId, whose account is active now. A suspended Owner does not count. */
        DECLARE @otherOwners int = (SELECT COUNT(*) FROM Ace.Membership AS m
                                    CROSS APPLY (SELECT TOP (1) s.IsGranted FROM Ace.OrganizationRoleState AS s WITH (UPDLOCK, HOLDLOCK)
                                                 WHERE s.OrganizationId = m.OrganizationId AND s.PersonId = m.PersonId AND s.RoleCode = 'Owner'
                                                   AND s.EffectiveFromUtc <= @now
                                                 ORDER BY s.EffectiveFromUtc DESC) AS o
                                    WHERE m.OrganizationId = @OrganizationId AND m.PersonId <> @PersonId AND o.IsGranted = 1
                                      AND EXISTS (SELECT 1 FROM Ace.[User] AS u CROSS APPLY AceAuth.CurrentActiveAccount(u.UserId, @now) AS a WHERE u.PersonId = m.PersonId)
                                   );
        DECLARE @actingPerson uniqueidentifier = (SELECT PersonId FROM Ace.[User] WHERE UserId = @ActingUserId);
        DECLARE @actingIsOwner bit = CASE WHEN EXISTS (SELECT 1 FROM Ace.OrganizationRolesAt(@ActingUserId, @OrganizationId, @now) WHERE RoleCode = 'Owner') THEN 1 ELSE 0 END;
        DECLARE @actingAdministers bit = CASE WHEN EXISTS (SELECT 1 FROM Ace.UserAdministersOrganizationAt(@ActingUserId, @OrganizationId, @now)) THEN 1 ELSE 0 END;
        DECLARE @bootstrap bit = CASE WHEN @ownerCount = 0 AND @RoleCode = 'Owner' AND @IsGranted = 1 AND @PersonId = @actingPerson
                                       AND EXISTS (SELECT 1 FROM AceAuth.CurrentActiveAccount(@ActingUserId, @now))
                                       AND EXISTS (SELECT 1 FROM Ace.Organization WHERE OrganizationId = @OrganizationId AND CreatedByUserId = @ActingUserId)
                                      THEN 1 ELSE 0 END;
        IF @bootstrap = 0
        BEGIN
            IF @RoleCode IN ('Owner', 'Administrator') AND @actingIsOwner = 0
            BEGIN
                IF @actingAdministers = 0
                    THROW 63603, N'Refused: the acting user is not an Owner or Administrator of the owning organization.', 1;
                THROW 63605, N'Role change refused: only an Owner may grant or revoke Owner or Administrator.', 1;
            END;
            IF @actingAdministers = 0
                THROW 63603, N'Refused: the acting user is not an Owner or Administrator of the owning organization.', 1;
        END;
        IF NOT EXISTS (SELECT 1 FROM Ace.Membership WITH (UPDLOCK, HOLDLOCK) WHERE PersonId = @PersonId AND OrganizationId = @OrganizationId)
            THROW 63602, N'Role change refused: the person is not a member of the organization.', 1;
        DECLARE @latestGranted bit, @latestFrom datetime2(7);
        SELECT TOP (1) @latestGranted = IsGranted, @latestFrom = EffectiveFromUtc
        FROM Ace.OrganizationRoleState WITH (UPDLOCK, HOLDLOCK)
        WHERE OrganizationId = @OrganizationId AND PersonId = @PersonId AND RoleCode = @RoleCode
        ORDER BY EffectiveFromUtc DESC;
        IF ISNULL(@latestGranted, 0) = @IsGranted
        BEGIN
            COMMIT TRANSACTION;
            SELECT N'Unchanged' AS Disposition, @RoleCode AS RoleCode, @IsGranted AS IsGranted, @latestFrom AS EffectiveFromUtc;
            RETURN;
        END;
        IF @RoleCode = 'Owner' AND @IsGranted = 0 AND @otherOwners = 0
            THROW 63601, N'Role change refused: the organization''s last active Owner cannot be revoked.', 1;
        DECLARE @at datetime2(7) = CASE WHEN @latestFrom IS NOT NULL AND @now <= @latestFrom THEN DATEADD(NANOSECOND, 100, @latestFrom) ELSE @now END;
        INSERT INTO Ace.OrganizationRoleState (OwnerUserId, OwnerOrganizationId, CreatedByUserId, OrganizationRoleStateId, OrganizationId, PersonId, RoleCode, IsGranted, EffectiveFromUtc, RecordedAtUtc)
        VALUES (NULL, @OrganizationId, @ActingUserId, NEWID(), @OrganizationId, @PersonId, @RoleCode, @IsGranted, @at, @now);
    COMMIT TRANSACTION;
    SELECT N'Changed' AS Disposition, @RoleCode AS RoleCode, @IsGranted AS IsGranted, @at AS EffectiveFromUtc;
END;
GO
