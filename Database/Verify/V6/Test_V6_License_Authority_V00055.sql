/* Disposable V53 Development copy upgraded through V55. No permanent database. */
SET NOCOUNT ON;
SET XACT_ABORT ON;
IF DB_NAME() <> N'CommanderD1654LicenseProof' OR @@SERVERNAME <> N'UTAT022\DEVWHERTZING' OR @@TRANCOUNT <> 0
    THROW 60001, N'Disposable fixture required.', 1;
IF EXISTS (SELECT 1 FROM Ace.OrganizationTier WHERE IsDevelopmentHostOnly = 1)
    OR EXISTS (SELECT 1 FROM Ace.DeviceInstallationLicense)
    OR (SELECT COUNT(*) FROM Ace.DeviceRegistration WHERE EnrolledAtUtc IS NOT NULL) <> 1
    THROW 60001, N'Fixture mismatch.', 1;
DECLARE @device uniqueidentifier, @actor uniqueidentifier, @org uniqueidentifier, @tier nvarchar(64), @person uniqueidentifier;
SELECT @device = DeviceInstallationId, @tier = TierName FROM Ace.DeviceRegistration WHERE EnrolledAtUtc IS NOT NULL;
SELECT @org = t.OrganizationId, @actor = t.CreatedByUserId, @person = u.PersonId
FROM Ace.OrganizationTier t JOIN Ace.[User] u ON u.UserId = t.CreatedByUserId WHERE t.TierName = @tier;
IF NOT EXISTS (SELECT 1 FROM Ace.UserAdministersOrganizationAt(@actor,@org,SYSUTCDATETIME()))
    OR EXISTS (SELECT 1 FROM Ace.DeviceInstallation d JOIN Ace.HostService h ON h.HostServiceId=d.HostServiceId
        CROSS APPLY Ace.HostDevelopmentHostAt(h.HostId,SYSUTCDATETIME()) a
        WHERE d.DeviceInstallationId=@device AND a.IsDevelopmentHost=1)
    THROW 60001, N'Expected an ordinary host and a valid owner.', 1;
DECLARE @id uniqueidentifier = NEWID(), @expiry datetime2(7) = DATEADD(day,30,SYSUTCDATETIME());
BEGIN TRY
    EXEC Ace.DefineOrganizationTier @org, @tier, 'Development', 1, @actor;
    THROW 60001, N'Legacy restriction accepted.', 1;
END TRY
BEGIN CATCH
    IF ERROR_NUMBER() <> 63592 THROW;
END CATCH;
DECLARE @result TABLE (Disposition nvarchar(16), LicenseId uniqueidentifier, DeviceId uniqueidentifier,
    StatusCode varchar(16), Digest binary(32), Recorded datetime2(7), Expires datetime2(7));
BEGIN TRANSACTION;
INSERT @result EXEC Ace.RecordDeviceLicense @id,@device,@org,@tier,0x010203,@expiry,@actor;
INSERT @result EXEC Ace.RecordDeviceLicense @id,@device,@org,@tier,0x010203,@expiry,@actor;
IF (SELECT COUNT(*) FROM Ace.DeviceInstallationLicense) <> 1 OR NOT EXISTS (SELECT 1 FROM @result WHERE Disposition=N'ExactReplay')
    THROW 60001,N'Replay failed.',1;
ROLLBACK TRANSACTION;
PRINT 'Owner on ordinary host, exact replay and legacy flag rejection passed.';
DECLARE @now datetime2(7) = SYSUTCDATETIME();
BEGIN TRY
    BEGIN TRANSACTION;
    INSERT Ace.OrganizationRoleState (OwnerOrganizationId, CreatedByUserId, OrganizationRoleStateId, OrganizationId,
        PersonId, RoleCode, IsGranted, EffectiveFromUtc, RecordedAtUtc)
    VALUES (@org,@actor,NEWID(),@org,@person,'Owner',0,@now,@now),
           (@org,@actor,NEWID(),@org,@person,'Developer',1,@now,@now);
    IF NOT EXISTS (SELECT 1 FROM Ace.OrganizationRolesAt(@actor,@org,SYSUTCDATETIME()) WHERE RoleCode='Developer')
        THROW 60001,N'Developer fixture failed.',1;
    EXEC Ace.RecordDeviceLicense @id,@device,@org,@tier,0x010203,@expiry,@actor;
    THROW 60001,N'Developer granted issuance.',1;
END TRY
BEGIN CATCH
    IF XACT_STATE() <> 0 ROLLBACK TRANSACTION;
    IF ERROR_NUMBER() <> 63603 THROW;
END CATCH;
IF EXISTS (SELECT 1 FROM Ace.DeviceInstallationLicense) THROW 60001,N'Test state persisted.',1;
PRINT 'Developer-only issuance denied. No test license persisted.';
