/* Synthetic seed for the V00056 first-license fixtures. Run once, as sysadmin, in an EMPTY disposable catalog that
   Flyway has migrated from nothing to exactly V00055, before V00056 is applied. All rows are made by the shipped
   procedures; no Flyway history row is written here.
   Before this script, on the same connection:
     EXEC sys.sp_set_session_context @key = N'ATAP.V6FirstDeviceLicense56.ExpectedCatalog', @value = N'<exact catalog>', @read_only = 1;
   Two catalogs are admitted, one per fixture, and nothing else:
     ATAPUtilities-rehearsal-FirstLicense56-Sequential
     ATAPUtilities-rehearsal-FirstLicense56-Concurrent
   A copy of a real tier always has users, so it is refused here, and the fixtures refuse a catalog without this seed.
   One user is Owner of two organizations. Organization A claimed the installation. Organization B is only linked:
   its host link and installation link are Active and it has the same tier name and level. B is therefore eligible in
   every respect except ownership.
   Everything is one batch, so a refused guard runs nothing. If a later statement fails, drop the catalog and start again. */
SET QUOTED_IDENTIFIER ON; /* sqlcmd turns it off unless it is started with -I. */
SET NOCOUNT ON;
SET XACT_ABORT ON;
DECLARE @catalog nvarchar(128) = TRY_CONVERT(nvarchar(128), SESSION_CONTEXT(N'ATAP.V6FirstDeviceLicense56.ExpectedCatalog'));
IF @catalog IS NULL OR @@TRANCOUNT <> 0 OR @@SERVERNAME <> N'UTAT022\DEVWHERTZING'
   OR DB_NAME() COLLATE Latin1_General_100_BIN2 <> @catalog COLLATE Latin1_General_100_BIN2
   OR @catalog COLLATE Latin1_General_100_BIN2 NOT IN (N'ATAPUtilities-rehearsal-FirstLicense56-Sequential',
                                                      N'ATAPUtilities-rehearsal-FirstLicense56-Concurrent')
    THROW 60001, N'An assigned first-license rehearsal catalog is required.', 1;
IF OBJECT_ID(N'dbo.flyway_schema_history', N'U') IS NULL
   OR NOT EXISTS (SELECT 1 FROM dbo.flyway_schema_history WHERE [version] = N'00055' AND [success] = 1 AND [checksum] = -1094406424)
   OR EXISTS (SELECT 1 FROM dbo.flyway_schema_history WHERE [version] > N'00055' OR [success] = 0)
   OR OBJECT_ID(N'Ace.RecordFirstDeviceLicense', N'P') IS NOT NULL
    THROW 60001, N'The seed requires successful Flyway history that ends at V00055.', 1;
IF EXISTS (SELECT 1 FROM Ace.[User]) OR EXISTS (SELECT 1 FROM Ace.Organization) OR EXISTS (SELECT 1 FROM Ace.DeviceRegistration)
   OR EXISTS (SELECT 1 FROM Ace.DeviceInstallation) OR EXISTS (SELECT 1 FROM Ace.DeviceInstallationLicense)
   OR OBJECT_ID(N'dbo.FirstLicense56Fixture', N'U') IS NOT NULL
    THROW 60001, N'The seed requires a catalog without users, organizations or devices.', 1;

DECLARE @source nvarchar(512) = N'V00056 synthetic fixture', @timeZone nvarchar(100) = N'UTC';
DECLARE @tierCode varchar(16) = 'Development', @tierName nvarchar(64) = N'FirstLicense56Tier';
DECLARE @user uniqueidentifier = NEWID(), @account uniqueidentifier = NEWID(), @person uniqueidentifier = NEWID(),
        @orgA uniqueidentifier = NEWID(), @membershipA uniqueidentifier = NEWID(),
        @orgB uniqueidentifier = NEWID(), @membershipB uniqueidentifier = NEWID(),
        @host uniqueidentifier = NEWID(), @hostLinkA uniqueidentifier = NEWID(), @hostLinkB uniqueidentifier = NEWID(),
        @device uniqueidentifier = NEWID();

EXEC Ace.BootstrapFirstUser @user, @account, @person, N'V00056 Fixture Person', @orgA, 'Organization',
    N'V00056 Fixture Organization A', @membershipA, @timeZone, @source;
EXEC Ace.SeedOrganization @orgB, 'Organization', N'V00056 Fixture Organization B', @user, @membershipB, @source;
EXEC Ace.RegisterHost @host, N'V00056 Fixture Host', @orgA, @hostLinkA, @source, @user;
EXEC Ace.CreateHostOrganizationLink @hostLinkB, @host, @orgB, 'SharedWith', 'Active', NULL, NULL, @source, @user;
EXEC Ace.DefineOrganizationTier @orgA, @tierName, @tierCode, 0, @user;
EXEC Ace.DefineOrganizationTier @orgB, @tierName, @tierCode, 0, @user;

/* SQL checks only the SubjectPublicKeyInfo container, so 64 hash bytes stand in for the P-256 point. */
DECLARE @spki varbinary(max) = CONVERT(varbinary(max), 0x3059301306072A8648CE3D020106082A8648CE3D03010703420004)
    + HASHBYTES('SHA2_256', CONVERT(binary(16), @device)) + HASHBYTES('SHA2_256', CONVERT(binary(16), @account));
DECLARE @spkiHash binary(32) = CONVERT(binary(32), HASHBYTES('SHA2_256', @spki));
DECLARE @claim binary(32) = CONVERT(binary(32), HASHBYTES('SHA2_256', CONVERT(binary(16), NEWID())));
EXEC Ace.RegisterPendingDevice @device, @spki, @tierCode, @tierName, N'V00056Fixture', N'0.0.0-fixture', @claim;
EXEC Ace.ClaimPendingDevice @claim, @orgA, @host, @user;
EXEC Ace.EnrolDeviceInstallation @device, @spkiHash, @host, @orgA, @user;
EXEC Ace.SetDeviceInstallationOrganization @device, @orgB, 'Active', @user;

/* Synthetic bytes, not a certificate. The row exists so that the fixtures can prove it never changes. */
DECLARE @der varbinary(4096) = CONVERT(varbinary(4096), 'V00056 synthetic certificate ' + CONVERT(varchar(36), @device));
DECLARE @derHash binary(32) = CONVERT(binary(32), HASHBYTES('SHA2_256', @der));
DECLARE @serial varbinary(20) = CONVERT(varbinary(20), CONVERT(binary(16), NEWID()));
DECLARE @issuer binary(32) = CONVERT(binary(32), HASHBYTES('SHA2_256', 'V00056 synthetic issuer'));
DECLARE @notBefore datetime2(7) = DATEADD(DAY, -1, SYSUTCDATETIME()), @notAfter datetime2(7) = DATEADD(DAY, 300, SYSUTCDATETIME());
EXEC Ace.RecordDeviceCertificate @derHash, @serial, @device, @spkiHash, @issuer, @notBefore, @notAfter, NULL, @der, @user;

/* Principals for the permission proof: one member of the gateway role and one user with no role. */
CREATE USER [FirstLicense56Gateway] WITHOUT LOGIN;
CREATE USER [FirstLicense56NoRole] WITHOUT LOGIN;
ALTER ROLE [AceDeviceGateway] ADD MEMBER [FirstLicense56Gateway];

/* One digest per table that a first issue touches or relies on. Row content, not only row counts. */
EXEC (N'CREATE FUNCTION dbo.FirstLicense56State() RETURNS TABLE AS RETURN
SELECT s.TableName, CONVERT(binary(32), HASHBYTES(''SHA2_256'', ISNULL(s.Content, N''''))) AS Digest
FROM (VALUES
    (N''DeviceInstallation'', (SELECT * FROM Ace.DeviceInstallation ORDER BY DeviceInstallationId FOR XML RAW, BINARY BASE64)),
    (N''DeviceInstallationState'', (SELECT * FROM Ace.DeviceInstallationState ORDER BY DeviceInstallationStateId FOR XML RAW, BINARY BASE64)),
    (N''DeviceInstallationVersion'', (SELECT * FROM Ace.DeviceInstallationVersion ORDER BY DeviceInstallationVersionId FOR XML RAW, BINARY BASE64)),
    (N''DeviceInstallationLicense'', (SELECT * FROM Ace.DeviceInstallationLicense ORDER BY DeviceInstallationLicenseId FOR XML RAW, BINARY BASE64)),
    (N''DeviceRegistration'', (SELECT * FROM Ace.DeviceRegistration ORDER BY DeviceInstallationId FOR XML RAW, BINARY BASE64)),
    (N''DeviceRegistrationClaim'', (SELECT * FROM Ace.DeviceRegistrationClaim ORDER BY DeviceInstallationId FOR XML RAW, BINARY BASE64)),
    (N''DeviceInstallationCertificate'', (SELECT * FROM Ace.DeviceInstallationCertificate ORDER BY CertificateSha256 FOR XML RAW, BINARY BASE64)),
    (N''DeviceInstallationCertificateRevocation'', (SELECT * FROM Ace.DeviceInstallationCertificateRevocation ORDER BY CertificateSha256 FOR XML RAW, BINARY BASE64)),
    (N''DeviceInstallationOrganizationLink'', (SELECT * FROM Ace.DeviceInstallationOrganizationLink ORDER BY DeviceInstallationOrganizationLinkId FOR XML RAW, BINARY BASE64)),
    (N''DeviceInstallationOrganizationLinkState'', (SELECT * FROM Ace.DeviceInstallationOrganizationLinkState ORDER BY DeviceInstallationOrganizationLinkStateId FOR XML RAW, BINARY BASE64)),
    (N''HostService'', (SELECT * FROM Ace.HostService ORDER BY HostServiceId FOR XML RAW, BINARY BASE64)),
    (N''HostOrganizationLink'', (SELECT * FROM Ace.HostOrganizationLink ORDER BY HostOrganizationLinkId FOR XML RAW, BINARY BASE64)),
    (N''HostOrganizationLinkState'', (SELECT * FROM Ace.HostOrganizationLinkState ORDER BY HostOrganizationLinkStateId FOR XML RAW, BINARY BASE64)),
    (N''OrganizationRoleState'', (SELECT * FROM Ace.OrganizationRoleState ORDER BY OrganizationRoleStateId FOR XML RAW, BINARY BASE64)),
    (N''OrganizationTier'', (SELECT * FROM Ace.OrganizationTier ORDER BY OrganizationTierId FOR XML RAW, BINARY BASE64)),
    (N''OrganizationTierRetirement'', (SELECT * FROM Ace.OrganizationTierRetirement ORDER BY OrganizationTierId FOR XML RAW, BINARY BASE64))
) AS s (TableName, Content);');

/* Evidence of the two concurrent sessions, and the state before the race. */
CREATE TABLE dbo.FirstLicense56Session
(
    RoleName varchar(16) NOT NULL PRIMARY KEY CHECK (RoleName IN ('Writer', 'Contender')),
    SessionId int NOT NULL, ConnectionId uniqueidentifier NOT NULL, LicenseId uniqueidentifier NOT NULL,
    StartedAtUtc datetime2(7) NOT NULL,
    BlockedSessionId int NULL, BlockedConnectionId uniqueidentifier NULL, BlockingSessionId int NULL,
    WaitType nvarchar(60) NULL, WaitResource nvarchar(256) NULL, BlockedStatement nvarchar(max) NULL,
    BlockObservedAtUtc datetime2(7) NULL, CommitStartedAtUtc datetime2(7) NULL,
    ErrorNumber int NULL, FinishedAtUtc datetime2(7) NULL
);
CREATE TABLE dbo.FirstLicense56Before (TableName nvarchar(128) NOT NULL PRIMARY KEY, Digest binary(32) NOT NULL);

/* The fixture row is written last. A catalog without it is not a finished seed. */
CREATE TABLE dbo.FirstLicense56Fixture
(
    FixtureId int NOT NULL PRIMARY KEY CHECK (FixtureId = 1), CatalogName nvarchar(128) NOT NULL,
    DeviceInstallationId uniqueidentifier NOT NULL, HostId uniqueidentifier NOT NULL, TierName nvarchar(64) NOT NULL,
    ActorUserId uniqueidentifier NOT NULL, ActorPersonId uniqueidentifier NOT NULL,
    ClaimingOrganizationId uniqueidentifier NOT NULL, LinkedOrganizationId uniqueidentifier NOT NULL
);
DECLARE @now datetime2(7) = SYSUTCDATETIME();
IF NOT EXISTS (SELECT 1 FROM Ace.DeviceInstallation WHERE DeviceInstallationId = @device AND OwnerOrganizationId = @orgA)
   OR NOT EXISTS (SELECT 1 FROM Ace.ActiveDeviceInstallationOrganization(@device, @now) WHERE OrganizationId = @orgA)
   OR NOT EXISTS (SELECT 1 FROM Ace.ActiveDeviceInstallationOrganization(@device, @now) WHERE OrganizationId = @orgB)
   OR NOT EXISTS (SELECT 1 FROM Ace.ActiveHostOrganizationLink(@host, @now) WHERE OrganizationId = @orgB)
   OR NOT EXISTS (SELECT 1 FROM Ace.UserAdministersOrganizationAt(@user, @orgA, @now))
   OR NOT EXISTS (SELECT 1 FROM Ace.UserAdministersOrganizationAt(@user, @orgB, @now))
   OR (SELECT COUNT(*) FROM Ace.DeviceInstallationCertificate WHERE DeviceInstallationId = @device) <> 1
   OR EXISTS (SELECT 1 FROM Ace.DeviceInstallationLicense)
    THROW 60001, N'The synthetic seed did not reach the expected state. Drop this catalog.', 1;
INSERT INTO dbo.FirstLicense56Fixture (FixtureId, CatalogName, DeviceInstallationId, HostId, TierName, ActorUserId, ActorPersonId,
    ClaimingOrganizationId, LinkedOrganizationId)
VALUES (1, @catalog, @device, @host, @tierName, @user, @person, @orgA, @orgB);
SELECT N'V6FL56 synthetic seed complete' AS FixtureResult, @catalog AS CatalogName, @device AS DeviceInstallationId;
