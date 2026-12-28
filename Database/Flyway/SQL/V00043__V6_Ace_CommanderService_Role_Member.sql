/*
  V00043 (DRAFT 1, 2026-12-02): exactly one member in the AceCommanderService role.
  A forward migration on top of V00042; V00010-V00042 are never edited.
  Design: AceCServiceRoleMember-20261202\Design.md, approved by Bill directly, 2026-12-02: "I approve D1 through D4".
  D1: registration refuses another member; a person removes it (never removed automatically).
  D3: the database stores no account names; membership is checked against the Ace.AceCommanderService row by SID.
  D4: a database has at most one active AceCommander service row, of any tier.

  Creates one function and alters one procedure:
    - Ace.AceCommanderServiceRoleMember(): every principal under the AceCommanderService role, through nested roles,
      with its depth (1 = a direct member). The recursion stops at depth 32. No grant: only the database owner (the
      registration below and the deploy-stage verifier, Test-AceCommanderServiceRoleMembership) reads it.
    - Ace.RegisterAceCommanderService (V00041) is altered. Its parameters, result and existing refusals are unchanged.
      Inside its transaction it now also refuses, on a first registration and on an exact replay alike:
        63617 when an active AceCommander service row exists for another tier (D4);
        63618 when the role has any member other than this account's database user, as a Windows user and a direct
              member. A nested role, a Windows group or any other user counts as another member (D1).
      A missing member is still added back by an exact replay, as before.
  The role, its nesting and its grants (V00041, V00042) are not changed.

  Refusals, in the V00040 block 63600-63619:
    63606 migration precondition only; a caller never sees it (as in V00041).
    63617 refused: an AceCommander service is already registered for another tier in this database.
    63618 refused: the AceCommanderService role has another member.
  63619 is free. 63449 (missing or invalid value) is reused as in V00041.
*/
SET NOCOUNT ON;
SET XACT_ABORT ON;

IF OBJECT_ID(N'Ace.RegisterAceCommanderService', N'P') IS NULL
   OR OBJECT_ID(N'Ace.AceCommanderService', N'U') IS NULL
   OR OBJECT_ID(N'Ace.DeviceCommand', N'U') IS NULL
   OR DATABASE_PRINCIPAL_ID(N'AceCommanderService') IS NULL
   OR OBJECT_ID(N'Ace.AceCommanderServiceRoleMember', N'IF') IS NOT NULL
    THROW 63606, N'V00043 requires V00042.', 1;
GO

/* Every principal under the AceCommanderService role. Depth 1 is a direct member; a member of a nested role is one
   deeper. A principal reached by two paths appears once per path. */
CREATE FUNCTION [Ace].[AceCommanderServiceRoleMember]()
RETURNS TABLE
AS
RETURN
    WITH member AS
    (
        SELECT m.member_principal_id AS PrincipalId, 1 AS Depth
        FROM sys.database_role_members AS m
        WHERE m.role_principal_id = DATABASE_PRINCIPAL_ID(N'AceCommanderService')
        UNION ALL
        SELECT m.member_principal_id, x.Depth + 1
        FROM sys.database_role_members AS m
        JOIN member AS x ON m.role_principal_id = x.PrincipalId
        WHERE x.Depth < 32
    )
    SELECT x.PrincipalId, p.[name] AS PrincipalName, p.[type] AS PrincipalType, p.[sid] AS [Sid], x.Depth
    FROM member AS x
    JOIN sys.database_principals AS p ON p.principal_id = x.PrincipalId;
GO

/* V00041's registration with the two membership refusals (63617, 63618). Everything else is as in V00041. */
CREATE OR ALTER PROCEDURE [Ace].[RegisterAceCommanderService]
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
        /* D4: one active AceCommander service per database, of any tier. */
        IF EXISTS (SELECT 1 FROM Ace.AceCommanderService WITH (UPDLOCK, HOLDLOCK) WHERE TierCode <> @TierCode AND RetiredAtUtc IS NULL)
            THROW 63617, N'AceCommander registration refused: an AceCommander service is already registered for another tier in this database.', 1;
        /* The database user, named as the login; created only if the login has none. */
        SET @user = (SELECT [name] FROM sys.database_principals WHERE [sid] = @loginSid AND [type] = 'U');
        IF @user IS NULL
        BEGIN
            SET @user = @ServiceAccountName;
            DECLARE @create nvarchar(600) = N'CREATE USER ' + QUOTENAME(@user) + N' FOR LOGIN ' + QUOTENAME(@ServiceAccountName) + N';';
            EXEC sys.sp_executesql @create;
        END;
        DECLARE @dbSid varbinary(85) = (SELECT [sid] FROM sys.database_principals WHERE [name] = @user);
        /* D1: the role's only member is this user, directly. Anything else is refused; a person removes it. */
        DECLARE @others int = (SELECT COUNT(DISTINCT PrincipalId) FROM Ace.AceCommanderServiceRoleMember()
                               WHERE [Sid] IS NULL OR [Sid] <> @dbSid OR PrincipalType <> 'U' OR Depth <> 1);
        IF @others > 0
        BEGIN
            DECLARE @othersText nvarchar(2048) = CONCAT(N'AceCommander registration refused: the AceCommanderService role has ', @others,
                N' other member(s). Remove them, with approval, and register again.');
            THROW 63618, @othersText, 1;
        END;
        IF ISNULL(IS_ROLEMEMBER('AceCommanderService', @user), 0) <> 1
        BEGIN
            DECLARE @add nvarchar(600) = N'ALTER ROLE [AceCommanderService] ADD MEMBER ' + QUOTENAME(@user) + N';';
            EXEC sys.sp_executesql @add;
        END;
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
