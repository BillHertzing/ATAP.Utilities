/* Run against the explicitly named disposable V00054 rehearsal catalog. All fixture rows roll back. */
SET NOCOUNT ON;
SET XACT_ABORT ON;
DECLARE @catalog nvarchar(128) = TRY_CONVERT(nvarchar(128), SESSION_CONTEXT(N'ATAP.V6ConfirmLicenseMetadata54.ExpectedCatalog'));
IF @catalog IS NULL OR @catalog NOT LIKE N'ATAPUtilities-rehearsal-%'
   OR DB_NAME() COLLATE Latin1_General_100_BIN2 <> @catalog COLLATE Latin1_General_100_BIN2
   OR @@TRANCOUNT <> 0
   OR NOT EXISTS (SELECT 1 FROM dbo.flyway_schema_history WHERE [version] = N'00054' AND [success] = 1)
    THROW 61859, N'The registration key fixture requires an isolated V00054 catalog.', 1;

DECLARE @installation uniqueidentifier = NEWID(), @salt uniqueidentifier = NEWID();
-- SQL checks the SPKI container; endpoint proof of possession is outside this SQL fixture.
DECLARE @key varbinary(max) = CONVERT(varbinary(max), 0x3059301306072A8648CE3D020106082A8648CE3D03010703420004)
    + HASHBYTES('SHA2_256', CONVERT(binary(16), @installation)) + HASHBYTES('SHA2_256', CONVERT(binary(16), @salt));
DECLARE @tier varchar(16) = (SELECT TOP (1) TierCode FROM Ace.DeploymentTier ORDER BY TierCode);
DECLARE @claim binary(32) = HASHBYTES('SHA2_256', CONVERT(binary(16), NEWID()));
DECLARE @register TABLE (Disposition nvarchar(20), DeviceInstallationId uniqueidentifier, DevicePublicKeySha256 binary(32),
    TierCode varchar(16), TierName nvarchar(64), InstanceName nvarchar(128), RegisteredAtUtc datetime2(7),
    ExpiresAtUtc datetime2(7), EnrolledAtUtc datetime2(7), RegistrationId uniqueidentifier);
DECLARE @status TABLE (DeviceInstallationId uniqueidentifier, RegistrationState varchar(16), TierCode varchar(16),
    TierName nvarchar(64), InstanceName nvarchar(128), RegisteredAtUtc datetime2(7), ExpiresAtUtc datetime2(7),
    EnrolledAtUtc datetime2(7), DeviceInstallationStatusCode varchar(16), RegistrationId uniqueidentifier,
    DevicePublicKeySha256 binary(32));

BEGIN TRY
    BEGIN TRANSACTION;
    INSERT @register EXEC Ace.RegisterPendingDevice @installation, @key, @tier, @tier, N'V6CL54 fixture', N'1.0.0', @claim;
    INSERT @status EXEC Ace.GetDeviceRegistrationStatus @installation;
    IF (SELECT COUNT(*) FROM @status) <> 1 OR NOT EXISTS (
        SELECT 1 FROM @status AS s JOIN @register AS r ON r.DeviceInstallationId = s.DeviceInstallationId
        WHERE s.DeviceInstallationId = @installation AND r.Disposition = N'Registered'
          AND s.RegistrationState = 'Pending' AND s.RegistrationId = r.RegistrationId
          AND s.DevicePublicKeySha256 = CONVERT(binary(32), HASHBYTES('SHA2_256', @key)))
        THROW 61860, N'Status did not return the generated registration ID and exact SPKI SHA-256.', 1;
    ROLLBACK TRANSACTION;
END TRY
BEGIN CATCH
    IF @@TRANCOUNT <> 0 ROLLBACK TRANSACTION;
    THROW;
END CATCH;

SELECT N'V6CL54 status preserved RegistrationId and returned the fixture SPKI SHA-256' AS [FixtureResult];
