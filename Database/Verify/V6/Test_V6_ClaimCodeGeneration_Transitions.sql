/* Run separately from BeforeAfter verification, against the explicitly named disposable rehearsal catalog. */
SET NOCOUNT ON;
SET XACT_ABORT ON;
DECLARE @catalog nvarchar(128) = TRY_CONVERT(nvarchar(128), SESSION_CONTEXT(N'ATAP.V6ClaimCodeGeneration53.ExpectedCatalog'));
IF @catalog IS NULL OR @catalog NOT LIKE N'ATAPUtilities-rehearsal-%'
   OR DB_NAME() COLLATE Latin1_General_100_BIN2 <> @catalog COLLATE Latin1_General_100_BIN2
   OR @@TRANCOUNT <> 0
   OR NOT EXISTS (SELECT 1 FROM dbo.flyway_schema_history WHERE [version] = N'00053' AND [success] = 1 AND [checksum] = -428628516)
    THROW 61851, N'The claim generation transition fixture requires an isolated V00053 catalog.', 1;

DECLARE @installation uniqueidentifier = NEWID(), @salt uniqueidentifier = NEWID();
-- The database procedure checks the P-256 SPKI structure. The server signature admission is outside this SQL fixture.
DECLARE @key varbinary(max) = CONVERT(varbinary(max), 0x3059301306072A8648CE3D020106082A8648CE3D03010703420004)
    + HASHBYTES('SHA2_256', CONVERT(binary(16), @installation)) + HASHBYTES('SHA2_256', CONVERT(binary(16), @salt));
DECLARE @tier varchar(16) = (SELECT TOP (1) TierCode FROM Ace.DeploymentTier ORDER BY TierCode);
DECLARE @a binary(32) = HASHBYTES('SHA2_256', CONVERT(binary(16), NEWID()));
DECLARE @b binary(32) = HASHBYTES('SHA2_256', CONVERT(binary(16), NEWID()));
DECLARE @c binary(32) = HASHBYTES('SHA2_256', CONVERT(binary(16), NEWID()));
DECLARE @generationA uniqueidentifier, @generationB uniqueidentifier, @generationC uniqueidentifier;
DECLARE @register TABLE (Disposition nvarchar(20), DeviceInstallationId uniqueidentifier, DevicePublicKeySha256 binary(32),
    TierCode varchar(16), TierName nvarchar(64), InstanceName nvarchar(128), RegisteredAtUtc datetime2(7),
    ExpiresAtUtc datetime2(7), EnrolledAtUtc datetime2(7), RegistrationId uniqueidentifier);
DECLARE @status TABLE (DeviceInstallationId uniqueidentifier, RegistrationState varchar(16), TierCode varchar(16),
    TierName nvarchar(64), InstanceName nvarchar(128), RegisteredAtUtc datetime2(7), ExpiresAtUtc datetime2(7),
    EnrolledAtUtc datetime2(7), DeviceInstallationStatusCode varchar(16), RegistrationId uniqueidentifier);
DECLARE @pickup TABLE (DeviceInstallationId uniqueidentifier, DevicePublicKeySpki varbinary(max), DevicePublicKeySha256 binary(32),
    RegistrationState varchar(16), DeviceInstallationStatusCode varchar(16), HostId uniqueidentifier,
    HostServiceId uniqueidentifier, OwnerOrganizationId uniqueidentifier, EnrolledByUserId uniqueidentifier, EnrolledAtUtc datetime2(7),
    CertificateSha256 binary(32), CertificateDer varbinary(max), IssuerCertificateSha256 binary(32), CertificateNotBeforeUtc datetime2(7),
    CertificateNotAfterUtc datetime2(7), LastCertificateNotAfterUtc datetime2(7), HasKeyCompromise bit, RegistrationId uniqueidentifier);

BEGIN TRY
    BEGIN TRANSACTION;
    INSERT @register EXEC Ace.RegisterPendingDevice @installation, @key, @tier, @tier, N'V6CG53 fixture', N'1.0.0', @a;
    SELECT @generationA = RegistrationId FROM @register WHERE Disposition = N'Registered';
    IF @generationA IS NULL THROW 61852, N'A new registration did not return a generation.', 1;

    DELETE FROM @register;
    INSERT @register EXEC Ace.RegisterPendingDevice @installation, @key, @tier, @tier, N'V6CG53 fixture', N'1.0.0', @a;
    IF NOT EXISTS (SELECT 1 FROM @register WHERE Disposition = N'ExactReplay' AND RegistrationId = @generationA)
        THROW 61852, N'An exact replay changed or omitted the generation.', 1;

    DELETE FROM @register;
    INSERT @register EXEC Ace.RegisterPendingDevice @installation, @key, @tier, @tier, N'V6CG53 fixture', N'1.0.0', @b;
    SELECT @generationB = RegistrationId FROM @register WHERE Disposition = N'ClaimCodeRenewed';
    IF @generationB IS NULL OR @generationB = @generationA
        THROW 61852, N'A same-row replacement did not rotate the generation.', 1;

    INSERT @status EXEC Ace.GetDeviceRegistrationStatus @installation;
    INSERT @pickup EXEC Ace.ReadDevicePickup @installation;
    IF NOT EXISTS (SELECT 1 FROM @status WHERE RegistrationState = 'Pending' AND RegistrationId = @generationB)
       OR NOT EXISTS (SELECT 1 FROM @pickup WHERE RegistrationState = 'Pending' AND RegistrationId IS NULL)
        THROW 61852, N'Status and unaccepted pickup projected the wrong generation.', 1;

    UPDATE Ace.DeviceRegistration SET RegistrationId = NULL WHERE DeviceInstallationId = @installation;
    DELETE FROM @register;
    INSERT @register EXEC Ace.RegisterPendingDevice @installation, @key, @tier, @tier, N'V6CG53 fixture', N'1.0.0', @b;
    IF NOT EXISTS (SELECT 1 FROM @register WHERE Disposition = N'ExactReplay' AND RegistrationId IS NULL)
        THROW 61852, N'A legacy replay received an unproven generation.', 1;

    DELETE FROM @register;
    INSERT @register EXEC Ace.RegisterPendingDevice @installation, @key, @tier, @tier, N'V6CG53 fixture', N'1.0.0', @c;
    SELECT @generationC = RegistrationId FROM @register WHERE Disposition = N'ClaimCodeRenewed';
    IF @generationC IS NULL OR @generationC IN (@generationA, @generationB)
        THROW 61852, N'A legacy registration renewal did not create a fresh generation.', 1;

    ROLLBACK TRANSACTION;
END TRY
BEGIN CATCH
    IF @@TRANCOUNT <> 0 ROLLBACK TRANSACTION;
    THROW;
END CATCH;

SELECT N'V6CG53 registration, exact replay, replacement, status, pending pickup and legacy renewal passed' AS [FixtureResult];
