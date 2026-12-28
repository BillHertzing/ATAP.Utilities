/* Concurrent fixture for V00056. Run in its own disposable catalog, ATAPUtilities-rehearsal-FirstLicense56-Concurrent,
   after Seed_V6_FirstDeviceLicense_V00056.sql at V00055 and a real Flyway migration to V00056.
   Before this script, on every connection:
     EXEC sys.sp_set_session_context @key = N'ATAP.V6FirstDeviceLicense56.ExpectedCatalog', @value = N'ATAPUtilities-rehearsal-FirstLicense56-Concurrent', @read_only = 1;
     EXEC sys.sp_set_session_context @key = N'ATAP.FirstLicense56.Role', @value = N'<Writer, Contender or Result>', @read_only = 1;
   Start Writer and Contender at the same time on two connections, in either order. When both have ended, run Result.
   No fixed delay decides the outcome:
     1. Writer issues the first license in an open transaction, then takes an application lock as its "held" signal.
     2. Contender waits for that signal, records its own session, and calls the procedure.
     3. Writer commits only after it has seen that exact contender connection blocked by itself on the installation-row
        read of Ace.RecordFirstDeviceLicense. Without that observation it rolls back and fails.
     4. Contender must then be refused with 63582, and so must its same-ID and new-ID retries.
   Run every role as sysadmin: each one reads server-level views. The catalog can be used for one run only. */
SET QUOTED_IDENTIFIER ON; /* sqlcmd turns it off unless it is started with -I. */
SET NOCOUNT ON;
SET XACT_ABORT ON;
SET LOCK_TIMEOUT 90000;
DECLARE @catalog nvarchar(128) = TRY_CONVERT(nvarchar(128), SESSION_CONTEXT(N'ATAP.V6FirstDeviceLicense56.ExpectedCatalog'));
DECLARE @role nvarchar(16) = TRY_CONVERT(nvarchar(16), SESSION_CONTEXT(N'ATAP.FirstLicense56.Role'));
IF @catalog IS NULL OR @@TRANCOUNT <> 0 OR @@SERVERNAME <> N'UTAT022\DEVWHERTZING'
   OR DB_NAME() COLLATE Latin1_General_100_BIN2 <> @catalog COLLATE Latin1_General_100_BIN2
   OR @catalog COLLATE Latin1_General_100_BIN2 <> N'ATAPUtilities-rehearsal-FirstLicense56-Concurrent'
    THROW 60001, N'The assigned concurrent first-license rehearsal catalog is required.', 1;
IF @role IS NULL OR @role NOT IN (N'Writer', N'Contender', N'Result')
    THROW 60001, N'The role must be Writer, Contender or Result.', 1;
IF NOT EXISTS (SELECT 1 FROM dbo.flyway_schema_history WHERE [version] = N'00055' AND [success] = 1 AND [checksum] = -1094406424)
   OR NOT EXISTS (SELECT 1 FROM dbo.flyway_schema_history WHERE [version] = N'00056' AND [success] = 1 AND [checksum] = -1385022227)
    THROW 60001, N'Successful Flyway history for V00055 and this exact V00056 is required.', 1;
IF OBJECT_ID(N'dbo.FirstLicense56Fixture', N'U') IS NULL OR OBJECT_ID(N'dbo.FirstLicense56State', N'IF') IS NULL
    THROW 60001, N'The synthetic first-license seed is required.', 1;
DECLARE @device uniqueidentifier, @host uniqueidentifier, @tier nvarchar(64), @actor uniqueidentifier, @org uniqueidentifier;
SELECT @device = DeviceInstallationId, @host = HostId, @tier = TierName, @actor = ActorUserId, @org = ClaimingOrganizationId
FROM dbo.FirstLicense56Fixture WHERE FixtureId = 1 AND CatalogName = @catalog;
IF @device IS NULL THROW 60001, N'The synthetic first-license seed is required.', 1;

DECLARE @signal nvarchar(255) = N'FirstLicense56.WriterHolds', @lock int, @deadline datetime2(7);
DECLARE @license uniqueidentifier = NEWID(), @expiry datetime2(7) = DATEADD(DAY, 365, SYSUTCDATETIME());
DECLARE @blob varbinary(max) = CONVERT(varbinary(max), CONCAT('ACEKEY1.synthetic-fixture-', CONVERT(varchar(36), NEWID())));
IF ISNULL(HAS_PERMS_BY_NAME(NULL, NULL, N'VIEW SERVER STATE'), 0) <> 1
    THROW 60001, N'VIEW SERVER STATE is required to identify the two sessions and observe the blocked one.', 1;
DECLARE @connection uniqueidentifier = (SELECT TOP (1) connection_id FROM sys.dm_exec_connections
                                        WHERE session_id = @@SPID AND parent_connection_id IS NULL);

IF @role = N'Writer'
BEGIN
    IF @connection IS NULL OR EXISTS (SELECT 1 FROM Ace.DeviceInstallationLicense) OR EXISTS (SELECT 1 FROM dbo.FirstLicense56Session)
       OR EXISTS (SELECT 1 FROM dbo.FirstLicense56Before)
        THROW 60001, N'A newly seeded catalog without a license is required.', 1;
    DECLARE @blockedSession int, @blockedConnection uniqueidentifier, @blockingSession int, @waitType nvarchar(60),
            @waitResource nvarchar(256), @statement nvarchar(max), @observedAt datetime2(7), @commitAt datetime2(7);
    INSERT INTO dbo.FirstLicense56Before (TableName, Digest) SELECT TableName, Digest FROM dbo.FirstLicense56State();
    INSERT INTO dbo.FirstLicense56Session (RoleName, SessionId, ConnectionId, LicenseId, StartedAtUtc)
    VALUES ('Writer', @@SPID, @connection, @license, SYSUTCDATETIME());
    BEGIN TRY
        BEGIN TRANSACTION;
        EXEC Ace.RecordFirstDeviceLicense @license, @device, @org, @tier, @blob, @expiry, @actor, @host;
        IF (SELECT COUNT(*) FROM Ace.DeviceInstallationLicense WHERE DeviceInstallationLicenseId = @license) <> 1
            THROW 60001, N'Writer did not issue the first license.', 1;
        EXEC @lock = sys.sp_getapplock @Resource = @signal, @LockMode = N'Exclusive', @LockOwner = N'Session', @LockTimeout = 0;
        IF @lock < 0 THROW 60001, N'Writer could not raise its signal.', 1;
        RAISERROR(N'Writer holds its transaction and has raised its signal.', 10, 1) WITH NOWAIT;
        SET @deadline = DATEADD(SECOND, 60, SYSUTCDATETIME());
        WHILE @observedAt IS NULL
        BEGIN
            SELECT @blockedSession = r.session_id, @blockedConnection = r.connection_id, @blockingSession = r.blocking_session_id,
                   @waitType = r.wait_type, @waitResource = r.wait_resource, @observedAt = SYSUTCDATETIME(),
                   @statement = SUBSTRING(t.[text], r.statement_start_offset / 2 + 1,
                       (CASE WHEN r.statement_end_offset = -1 THEN DATALENGTH(t.[text]) ELSE r.statement_end_offset END
                        - r.statement_start_offset) / 2 + 1)
            FROM dbo.FirstLicense56Session AS c
            JOIN sys.dm_exec_requests AS r ON r.session_id = c.SessionId AND r.connection_id = c.ConnectionId
            CROSS APPLY sys.dm_exec_sql_text(r.[sql_handle]) AS t
            WHERE c.RoleName = 'Contender' AND r.blocking_session_id = @@SPID AND r.database_id = DB_ID() AND r.wait_type LIKE N'LCK[_]M[_]%'
              AND t.objectid = OBJECT_ID(N'Ace.RecordFirstDeviceLicense');
            IF @observedAt IS NULL
            BEGIN
                IF SYSUTCDATETIME() >= @deadline THROW 60001, N'No blocked contender was observed. Overlap is not proven.', 1;
                WAITFOR DELAY '00:00:00.100';
            END;
        END;
        /* Blocking further on, at the license rows, would mean that the installation row no longer serializes issuance. */
        IF ISNULL(@statement, N'') NOT LIKE N'%Ace.DeviceInstallation AS d WITH (UPDLOCK, HOLDLOCK)%'
            THROW 60001, N'The contender was blocked, but not on the installation row.', 1;
        SET @commitAt = SYSUTCDATETIME();
        COMMIT TRANSACTION;
    END TRY
    BEGIN CATCH
        IF XACT_STATE() <> 0 ROLLBACK TRANSACTION;
        IF APPLOCK_MODE(N'public', @signal, N'Session') <> N'NoLock'
            EXEC sys.sp_releaseapplock @Resource = @signal, @LockOwner = N'Session';
        THROW;
    END CATCH;
    UPDATE dbo.FirstLicense56Session
    SET BlockedSessionId = @blockedSession, BlockedConnectionId = @blockedConnection, BlockingSessionId = @blockingSession,
        WaitType = @waitType, WaitResource = @waitResource, BlockedStatement = @statement, BlockObservedAtUtc = @observedAt,
        CommitStartedAtUtc = @commitAt, FinishedAtUtc = SYSUTCDATETIME()
    WHERE RoleName = 'Writer';
    EXEC sys.sp_releaseapplock @Resource = @signal, @LockOwner = N'Session';
    SELECT N'V6FL56 writer committed after observing the blocked contender' AS FixtureResult, @@SPID AS WriterSessionId,
           @blockedSession AS BlockedSessionId, @waitType AS WaitType, @waitResource AS WaitResource;
    RETURN;
END;

IF @role = N'Contender'
BEGIN
    IF @connection IS NULL OR EXISTS (SELECT 1 FROM dbo.FirstLicense56Session WHERE RoleName = 'Contender')
        THROW 60001, N'A newly seeded catalog is required.', 1;
    SET @deadline = DATEADD(SECOND, 60, SYSUTCDATETIME());
    /* 0 means that another session, the writer, holds the signal. */
    WHILE APPLOCK_TEST(N'public', @signal, N'Shared', N'Session') <> 0
    BEGIN
        IF SYSUTCDATETIME() >= @deadline THROW 60001, N'The writer never raised its signal.', 1;
        WAITFOR DELAY '00:00:00.100';
    END;
    INSERT INTO dbo.FirstLicense56Session (RoleName, SessionId, ConnectionId, LicenseId, StartedAtUtc)
    VALUES ('Contender', @@SPID, @connection, @license, SYSUTCDATETIME());
    DECLARE @error int, @message nvarchar(4000), @winner uniqueidentifier, @attempt int = 1, @attemptLicense uniqueidentifier = @license;
    DECLARE @after TABLE (TableName nvarchar(128) NOT NULL PRIMARY KEY, Digest binary(32) NOT NULL);
    /* Attempt 1 is the race. Attempts 2 and 3 are a same-ID retry of the winner and a new-ID retry. */
    WHILE @attempt <= 3
    BEGIN
        SELECT @error = NULL, @message = NULL;
        BEGIN TRY
            EXEC Ace.RecordFirstDeviceLicense @attemptLicense, @device, @org, @tier, @blob, @expiry, @actor, @host;
        END TRY
        BEGIN CATCH
            SELECT @error = ERROR_NUMBER(), @message = ERROR_MESSAGE();
        END CATCH;
        IF @attempt = 1
            UPDATE dbo.FirstLicense56Session SET ErrorNumber = ISNULL(@error, 0), FinishedAtUtc = SYSUTCDATETIME() WHERE RoleName = 'Contender';
        IF ISNULL(@error, 0) <> 63582 OR ISNULL(@message, N'') NOT LIKE N'%already been recorded%' OR @@TRANCOUNT <> 0
            THROW 60001, N'A contending first issue was not refused as already recorded.', 1;
        IF @attempt = 1
        BEGIN
            SELECT @winner = LicenseId FROM dbo.FirstLicense56Session WHERE RoleName = 'Writer';
            INSERT INTO @after (TableName, Digest) SELECT TableName, Digest FROM dbo.FirstLicense56State();
            SET @attemptLicense = @winner;
        END
        ELSE
        BEGIN
            IF EXISTS (SELECT 1 FROM dbo.FirstLicense56State() AS s FULL JOIN @after AS a ON a.TableName = s.TableName
                       WHERE a.Digest IS NULL OR s.Digest IS NULL OR a.Digest <> s.Digest)
                THROW 60001, N'A refused retry changed related rows.', 1;
            SET @attemptLicense = NEWID();
        END;
        SET @attempt += 1;
    END;
    SELECT N'V6FL56 contender refused three times' AS FixtureResult, @@SPID AS ContenderSessionId;
    RETURN;
END;

/* Result: judged from the recorded evidence, on any connection, after both sessions have ended. */
IF NOT EXISTS (
    SELECT 1 FROM dbo.FirstLicense56Session AS w JOIN dbo.FirstLicense56Session AS c ON c.RoleName = 'Contender'
    WHERE w.RoleName = 'Writer'
      AND w.SessionId <> c.SessionId AND w.ConnectionId <> c.ConnectionId
      AND w.BlockedSessionId = c.SessionId AND w.BlockedConnectionId = c.ConnectionId AND w.BlockingSessionId = w.SessionId
      AND w.WaitType LIKE N'LCK[_]M[_]%' AND w.BlockedStatement LIKE N'%Ace.DeviceInstallation AS d WITH (UPDLOCK, HOLDLOCK)%'
      AND c.StartedAtUtc <= w.BlockObservedAtUtc AND w.BlockObservedAtUtc <= w.CommitStartedAtUtc
      AND c.FinishedAtUtc >= w.CommitStartedAtUtc AND c.ErrorNumber = 63582)
    THROW 60001, N'The recorded evidence does not prove a blocked contender before the writer committed.', 1;
IF (SELECT COUNT(*) FROM Ace.DeviceInstallationLicense) <> 1
   OR NOT EXISTS (SELECT 1 FROM Ace.DeviceInstallationLicense AS l
                  JOIN dbo.FirstLicense56Session AS w ON w.RoleName = 'Writer' AND w.LicenseId = l.DeviceInstallationLicenseId
                  WHERE l.DeviceInstallationId = @device AND l.OrganizationId = @org AND l.LicenseConfirmedAtUtc IS NULL)
    THROW 60001, N'The race did not leave exactly the writer''s one unconfirmed license.', 1;
IF EXISTS (SELECT 1 FROM dbo.FirstLicense56State() AS s FULL JOIN dbo.FirstLicense56Before AS b ON b.TableName = s.TableName
           WHERE ISNULL(s.TableName, b.TableName) <> N'DeviceInstallationLicense'
             AND (b.Digest IS NULL OR s.Digest IS NULL OR b.Digest <> s.Digest))
    THROW 60001, N'The race changed something other than the license table.', 1;
SELECT N'V6FL56 concurrent fixture passed' AS FixtureResult, RoleName, SessionId, ConnectionId, LicenseId, StartedAtUtc,
       BlockedSessionId, BlockingSessionId, WaitType, WaitResource, BlockObservedAtUtc, CommitStartedAtUtc, ErrorNumber, FinishedAtUtc
FROM dbo.FirstLicense56Session ORDER BY RoleName DESC;
