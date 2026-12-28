/* Sequential fixture for V00056. Run once in the disposable catalog ATAPUtilities-rehearsal-FirstLicense56-Sequential,
   after Seed_V6_FirstDeviceLicense_V00056.sql at V00055 and a real Flyway migration to V00056.
   Before this script, on the same connection:
     EXEC sys.sp_set_session_context @key = N'ATAP.V6FirstDeviceLicense56.ExpectedCatalog', @value = N'ATAPUtilities-rehearsal-FirstLicense56-Sequential', @read_only = 1;
   It proves: the exact claiming organization, stale host, unknown organization, missing value and Developer refusals;
   execute-only gateway access; one unconfirmed first license; same-ID and new-ID retry refusal; and that no refusal
   changes any related row. It leaves one synthetic license, so it needs a newly seeded catalog for every run.
   Concurrency has its own fixture and its own catalog: Test_V6_FirstDeviceLicense_Concurrent_V00056.sql. */
SET QUOTED_IDENTIFIER ON; /* sqlcmd turns it off unless it is started with -I. */
SET NOCOUNT ON;
SET XACT_ABORT ON;
DECLARE @catalog nvarchar(128) = TRY_CONVERT(nvarchar(128), SESSION_CONTEXT(N'ATAP.V6FirstDeviceLicense56.ExpectedCatalog'));
IF @catalog IS NULL OR @@TRANCOUNT <> 0 OR @@SERVERNAME <> N'UTAT022\DEVWHERTZING'
   OR DB_NAME() COLLATE Latin1_General_100_BIN2 <> @catalog COLLATE Latin1_General_100_BIN2
   OR @catalog COLLATE Latin1_General_100_BIN2 <> N'ATAPUtilities-rehearsal-FirstLicense56-Sequential'
    THROW 60001, N'The assigned sequential first-license rehearsal catalog is required.', 1;
IF NOT EXISTS (SELECT 1 FROM dbo.flyway_schema_history WHERE [version] = N'00055' AND [success] = 1 AND [checksum] = -1094406424)
   OR NOT EXISTS (SELECT 1 FROM dbo.flyway_schema_history WHERE [version] = N'00056' AND [success] = 1 AND [checksum] = -1385022227)
    THROW 60001, N'Successful Flyway history for V00055 and this exact V00056 is required.', 1;
IF OBJECT_ID(N'dbo.FirstLicense56Fixture', N'U') IS NULL OR OBJECT_ID(N'dbo.FirstLicense56State', N'IF') IS NULL
    THROW 60001, N'The synthetic first-license seed is required.', 1;
DECLARE @device uniqueidentifier, @host uniqueidentifier, @tier nvarchar(64), @actor uniqueidentifier, @person uniqueidentifier,
        @org uniqueidentifier, @linkedOrg uniqueidentifier;
SELECT @device = DeviceInstallationId, @host = HostId, @tier = TierName, @actor = ActorUserId, @person = ActorPersonId,
       @org = ClaimingOrganizationId, @linkedOrg = LinkedOrganizationId
FROM dbo.FirstLicense56Fixture WHERE FixtureId = 1 AND CatalogName = @catalog;
IF @device IS NULL OR EXISTS (SELECT 1 FROM Ace.DeviceInstallationLicense) OR EXISTS (SELECT 1 FROM dbo.FirstLicense56Session)
    THROW 60001, N'A newly seeded catalog without a license is required.', 1;

DECLARE @first uniqueidentifier = NEWID(), @second uniqueidentifier = NEWID(), @probe uniqueidentifier = NEWID(),
        @unknown uniqueidentifier = NEWID(), @expiry datetime2(7) = DATEADD(DAY, 365, SYSUTCDATETIME()), @now datetime2(7);
DECLARE @blob varbinary(max) = CONVERT(varbinary(max), 'ACEKEY1.synthetic-fixture-only');
DECLARE @number int, @message nvarchar(4000), @failure nvarchar(2048);
DECLARE @before TABLE (TableName nvarchar(128) NOT NULL PRIMARY KEY, Digest binary(32) NOT NULL);
INSERT INTO @before (TableName, Digest) SELECT TableName, Digest FROM dbo.FirstLicense56State();

/* ---- 1. Permissions: the gateway role may execute the procedure and may not write the table. ---- */
DECLARE @gatewayExecute int, @gatewayInsert int, @noRoleExecute int;
EXECUTE AS USER = N'FirstLicense56Gateway';
SELECT @gatewayExecute = HAS_PERMS_BY_NAME(N'Ace.RecordFirstDeviceLicense', N'OBJECT', N'EXECUTE'),
       @gatewayInsert = HAS_PERMS_BY_NAME(N'Ace.DeviceInstallationLicense', N'OBJECT', N'INSERT');
REVERT;
EXECUTE AS USER = N'FirstLicense56NoRole';
SELECT @noRoleExecute = HAS_PERMS_BY_NAME(N'Ace.RecordFirstDeviceLicense', N'OBJECT', N'EXECUTE');
REVERT;
IF ISNULL(@gatewayExecute, 0) <> 1 OR ISNULL(@gatewayInsert, 0) <> 0 OR ISNULL(@noRoleExecute, 0) <> 0
    THROW 60001, N'Effective permissions are not execute-only for the gateway role.', 1;
SELECT @number = NULL;
BEGIN TRY
    EXECUTE AS USER = N'FirstLicense56NoRole';
    EXEC Ace.RecordFirstDeviceLicense @probe, @device, @org, @tier, @blob, @expiry, @actor, @host;
    REVERT;
END TRY
BEGIN CATCH
    SELECT @number = ERROR_NUMBER();
    IF USER_NAME() = N'FirstLicense56NoRole' REVERT;
END CATCH;
IF ISNULL(@number, 0) <> 229 THROW 60001, N'A user outside the gateway role was not refused execution.', 1;

/* ---- 2. Control: V55 itself accepts the linked organization, so only the new ownership check can refuse it. ---- */
DECLARE @v55 TABLE (Disposition nvarchar(16), LicenseId uniqueidentifier, DeviceId uniqueidentifier, StatusCode varchar(16),
    Digest binary(32), RecordedAtUtc datetime2(7), ExpiresAtUtc datetime2(7));
BEGIN TRANSACTION;
INSERT INTO @v55 EXEC Ace.RecordDeviceLicense @probe, @device, @linkedOrg, @tier, @blob, @expiry, @actor;
ROLLBACK TRANSACTION;
IF (SELECT COUNT(*) FROM @v55 WHERE Disposition = N'Recorded') <> 1
    THROW 60001, N'Control failed: the linked organization is not otherwise eligible, so the ownership case proves nothing.', 1;

/* ---- 3. Refusals, run as the gateway user. Phase 1 is before the first issue, phase 2 after it. ---- */
DECLARE @cases TABLE (CaseId int NOT NULL PRIMARY KEY, Phase int NOT NULL, CaseName nvarchar(64) NOT NULL, LicenseId uniqueidentifier NULL,
    OrganizationId uniqueidentifier NULL, HostId uniqueidentifier NULL, ErrorNumber int NOT NULL, MessagePattern nvarchar(200) NOT NULL);
INSERT INTO @cases (CaseId, Phase, CaseName, LicenseId, OrganizationId, HostId, ErrorNumber, MessagePattern) VALUES
    (1, 1, N'linked organization that did not claim', @first, @linkedOrg, @host, 63553, N'%not claimed by that organization%'),
    (2, 1, N'stale host', @first, @org, @unknown, 63582, N'%changed since confirmation%'),
    (3, 1, N'organization without a role', @first, @unknown, @host, 63603, N'%Owner or Administrator%'),
    (4, 1, N'missing host', @first, @org, NULL, 63449, N'%missing or invalid%'),
    (5, 2, N'same license ID after a lost response', @first, @org, @host, 63582, N'%already been recorded%'),
    (6, 2, N'new license ID from a stale page', @second, @org, @host, 63582, N'%already been recorded%'),
    (7, 2, N'linked organization after the first issue', @second, @linkedOrg, @host, 63553, N'%not claimed by that organization%');
DECLARE @phase int = 1, @case int, @caseName nvarchar(64), @caseLicense uniqueidentifier, @caseOrg uniqueidentifier,
        @caseHost uniqueidentifier, @expectedNumber int, @expectedMessage nvarchar(200);

WHILE @phase <= 2
BEGIN
    SET @case = 0;
    WHILE 1 = 1
    BEGIN
        SET @case = (SELECT MIN(CaseId) FROM @cases WHERE Phase = @phase AND CaseId > @case);
        IF @case IS NULL BREAK;
        SELECT @caseName = CaseName, @caseLicense = LicenseId, @caseOrg = OrganizationId, @caseHost = HostId,
               @expectedNumber = ErrorNumber, @expectedMessage = MessagePattern, @number = NULL, @message = NULL
        FROM @cases WHERE CaseId = @case;
        BEGIN TRY
            EXECUTE AS USER = N'FirstLicense56Gateway';
            EXEC Ace.RecordFirstDeviceLicense @caseLicense, @device, @caseOrg, @tier, @blob, @expiry, @actor, @caseHost;
            REVERT;
        END TRY
        BEGIN CATCH
            SELECT @number = ERROR_NUMBER(), @message = ERROR_MESSAGE();
            IF USER_NAME() = N'FirstLicense56Gateway' REVERT;
        END CATCH;
        IF ISNULL(@number, 0) <> @expectedNumber OR ISNULL(@message, N'') NOT LIKE @expectedMessage OR @@TRANCOUNT <> 0
        BEGIN
            SET @failure = CONCAT(N'Case ', @case, N' (', @caseName, N') expected ', @expectedNumber, N' and got ',
                ISNULL(CONVERT(nvarchar(12), @number), N'acceptance'), N'.');
            THROW 60001, @failure, 1;
        END;
        IF EXISTS (SELECT 1 FROM dbo.FirstLicense56State() AS s FULL JOIN @before AS b ON b.TableName = s.TableName
                   WHERE b.Digest IS NULL OR s.Digest IS NULL OR b.Digest <> s.Digest)
        BEGIN
            SET @failure = CONCAT(N'Case ', @case, N' (', @caseName, N') changed related rows.');
            THROW 60001, @failure, 1;
        END;
        PRINT CONCAT(N'Refused as expected: ', @caseName);
    END;

    IF @phase = 1
    BEGIN
        /* A person who is only a Developer. The role rows exist only inside this transaction. */
        SELECT @number = NULL, @now = SYSUTCDATETIME();
        BEGIN TRY
            BEGIN TRANSACTION;
            INSERT INTO Ace.OrganizationRoleState (OwnerOrganizationId, CreatedByUserId, OrganizationRoleStateId, OrganizationId,
                PersonId, RoleCode, IsGranted, EffectiveFromUtc, RecordedAtUtc)
            VALUES (@org, @actor, NEWID(), @org, @person, 'Owner', 0, @now, @now),
                   (@org, @actor, NEWID(), @org, @person, 'Administrator', 0, @now, @now),
                   (@org, @actor, NEWID(), @org, @person, 'Developer', 1, @now, @now);
            IF NOT EXISTS (SELECT 1 FROM Ace.OrganizationRolesAt(@actor, @org, SYSUTCDATETIME()) WHERE RoleCode = 'Developer')
                THROW 60001, N'Developer fixture failed.', 1;
            EXEC Ace.RecordFirstDeviceLicense @first, @device, @org, @tier, @blob, @expiry, @actor, @host;
        END TRY
        BEGIN CATCH
            SELECT @number = ERROR_NUMBER();
        END CATCH;
        IF @@TRANCOUNT <> 0 ROLLBACK TRANSACTION;
        IF ISNULL(@number, 0) <> 63603 THROW 60001, N'Developer was not refused with 63603.', 1;
        IF EXISTS (SELECT 1 FROM dbo.FirstLicense56State() AS s FULL JOIN @before AS b ON b.TableName = s.TableName
                   WHERE b.Digest IS NULL OR s.Digest IS NULL OR b.Digest <> s.Digest)
            THROW 60001, N'The Developer refusal changed related rows.', 1;
        PRINT N'Refused as expected: Developer';

        /* ---- 4. The first issue, as the gateway user. ---- */
        BEGIN TRY
            EXECUTE AS USER = N'FirstLicense56Gateway';
            EXEC Ace.RecordFirstDeviceLicense @first, @device, @org, @tier, @blob, @expiry, @actor, @host;
            REVERT;
        END TRY
        BEGIN CATCH
            IF USER_NAME() = N'FirstLicense56Gateway' REVERT;
            THROW;
        END CATCH;
        IF (SELECT COUNT(*) FROM Ace.DeviceInstallationLicense) <> 1
           OR NOT EXISTS (SELECT 1 FROM Ace.DeviceInstallationLicense
                          WHERE DeviceInstallationLicenseId = @first AND DeviceInstallationId = @device AND OrganizationId = @org
                            AND OwnerOrganizationId = @org AND CreatedByUserId = @actor AND LicenseBlob = @blob
                            AND LicenseExpiresAtUtc = @expiry AND LicenseConfirmedAtUtc IS NULL)
            THROW 60001, N'The first issue did not record exactly one unconfirmed license.', 1;
        IF EXISTS (SELECT 1 FROM dbo.FirstLicense56State() AS s FULL JOIN @before AS b ON b.TableName = s.TableName
                   WHERE ISNULL(s.TableName, b.TableName) <> N'DeviceInstallationLicense'
                     AND (b.Digest IS NULL OR s.Digest IS NULL OR b.Digest <> s.Digest))
            THROW 60001, N'The first issue changed something other than the license table.', 1;
        /* Phase 2 refusals must keep exactly this state, including the winning license row. */
        DELETE FROM @before;
        INSERT INTO @before (TableName, Digest) SELECT TableName, Digest FROM dbo.FirstLicense56State();
        PRINT N'First issue recorded once';
    END;
    SET @phase += 1;
END;
SELECT N'V6FL56 sequential fixture passed' AS FixtureResult, @first AS WinningLicenseId, (SELECT COUNT(*) FROM @cases) + 1 AS RefusalCases;
