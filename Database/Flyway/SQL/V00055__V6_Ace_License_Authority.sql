/* License eligibility is independent of the machine's development designation.
   Keep the legacy bit and result aliases fixed at zero for deployed readers.
   Do not change host history, license history, tier identity or membership. */
UPDATE Ace.OrganizationTier SET IsDevelopmentHostOnly = 0 WHERE IsDevelopmentHostOnly = 1;
ALTER TABLE Ace.OrganizationTier WITH CHECK ADD CONSTRAINT CK_Ace_OrganizationTier_OrdinaryHosts
    CHECK (IsDevelopmentHostOnly = 0);
GO
CREATE OR ALTER PROCEDURE [Ace].[DefineOrganizationTier]
    @OrganizationId uniqueidentifier, @TierName nvarchar(64), @TierCode varchar(16), @IsDevelopmentHostOnly bit,
    @CreatedByUserId uniqueidentifier
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;
    IF @OrganizationId IS NULL OR @CreatedByUserId IS NULL OR @IsDevelopmentHostOnly IS NULL
       OR @TierName IS NULL OR LEN(@TierName) = 0 OR @TierName <> LTRIM(RTRIM(@TierName))
       OR @TierCode IS NULL OR NOT EXISTS (SELECT 1 FROM Ace.DeploymentTier WHERE TierCode = @TierCode)
       OR NOT EXISTS (SELECT 1 FROM Ace.Organization WHERE OrganizationId = @OrganizationId)
        THROW 63449, N'Organization tier refused: missing or invalid value.', 1;
    IF @IsDevelopmentHostOnly = 1
        THROW 63592, N'Organization tier refused: development-host restrictions are no longer supported.', 1;
    IF (@TierName = N'Production' COLLATE Latin1_General_100_BIN2 AND @TierCode <> 'Production')
       OR (@TierCode = 'Production' AND @TierName <> N'Production' COLLATE Latin1_General_100_BIN2)
        THROW 63793, N'Organization tier refused: the name Production is reserved for the Production level, and that level for it.', 1;
    DECLARE @disposition nvarchar(16), @id uniqueidentifier, @code varchar(16), @devOnly bit;
    BEGIN TRANSACTION;
        IF NOT EXISTS (SELECT 1 FROM Ace.UserAdministersOrganizationAt(@CreatedByUserId, @OrganizationId, SYSUTCDATETIME()))
            THROW 63792, N'Organization tier refused: the acting user is not an Owner or Administrator of the organization.', 1;
        SELECT @id = OrganizationTierId, @code = TierCode, @devOnly = IsDevelopmentHostOnly
        FROM Ace.OrganizationTier WITH (UPDLOCK, HOLDLOCK) WHERE OrganizationId = @OrganizationId AND TierName = @TierName;
        IF @id IS NOT NULL
        BEGIN
            IF @code <> @TierCode OR @devOnly <> @IsDevelopmentHostOnly
                THROW 63549, N'Organization tier refused: the name is already defined with another level or flag.', 1;
            SET @disposition = N'ExactReplay';
        END
        ELSE
        BEGIN
            SET @id = NEWID();
            INSERT INTO Ace.OrganizationTier (OwnerUserId, OwnerOrganizationId, CreatedByUserId, OrganizationTierId, OrganizationId, TierName, TierCode, IsDevelopmentHostOnly, CreatedAtUtc)
            VALUES (NULL, @OrganizationId, @CreatedByUserId, @id, @OrganizationId, @TierName, @TierCode, @IsDevelopmentHostOnly, SYSUTCDATETIME());
            SET @disposition = N'Defined';
        END;
    COMMIT TRANSACTION;
    SELECT @disposition AS Disposition, @id AS OrganizationTierId, @TierCode AS TierCode, @IsDevelopmentHostOnly AS IsDevelopmentHostOnly,
           CAST(CASE WHEN EXISTS (SELECT 1 FROM Ace.OrganizationTierRetirement WHERE OrganizationTierId = @id) THEN 1 ELSE 0 END AS bit) AS IsRetired;
END;
GO
CREATE OR ALTER PROCEDURE [Ace].[RecordDeviceLicense]
    @DeviceInstallationLicenseId uniqueidentifier, @DeviceInstallationId uniqueidentifier, @OrganizationId uniqueidentifier,
    @OrganizationTierName nvarchar(64), @LicenseBlob varbinary(max), @LicenseExpiresAtUtc datetime2(7), @RecordedByUserId uniqueidentifier
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;
    IF @DeviceInstallationLicenseId IS NULL OR @DeviceInstallationLicenseId = '00000000-0000-0000-0000-000000000000'
       OR @DeviceInstallationId IS NULL OR @OrganizationId IS NULL OR @OrganizationTierName IS NULL OR @RecordedByUserId IS NULL
       OR @LicenseBlob IS NULL OR DATALENGTH(@LicenseBlob) NOT BETWEEN 1 AND 65536 OR @LicenseExpiresAtUtc IS NULL
        THROW 63449, N'License refused: missing or invalid value.', 1;
    DECLARE @now datetime2(7) = SYSUTCDATETIME();
    DECLARE @blobHash binary(32) = CAST(HASHBYTES('SHA2_256', @LicenseBlob) AS binary(32));
    DECLARE @disposition nvarchar(16), @current varchar(16), @recordedAt datetime2(7), @licenseId uniqueidentifier;
    BEGIN TRANSACTION;
        IF NOT EXISTS (SELECT 1 FROM Ace.UserAdministersOrganizationAt(@RecordedByUserId, @OrganizationId, @now))
            THROW 63603, N'License issuance requires an organization Owner or Administrator.', 1;
        DECLARE @found bit = 0, @tier varchar(16), @hostId uniqueidentifier;
        SELECT @found = 1, @tier = di.TierCode, @hostId = hs.HostId
        FROM Ace.DeviceInstallation AS di WITH (UPDLOCK, HOLDLOCK)
        JOIN Ace.HostService AS hs ON hs.HostServiceId = di.HostServiceId
        WHERE di.DeviceInstallationId = @DeviceInstallationId;
        IF @found = 0 THROW 63449, N'Unknown device installation.', 1;

        IF NOT EXISTS (SELECT 1 FROM Ace.ActiveDeviceInstallationOrganization(@DeviceInstallationId, @now) WHERE OrganizationId = @OrganizationId)
            THROW 63553, N'License refused: the installation does not serve that organization.', 1;
        DECLARE @orgTierId uniqueidentifier, @orgTierCode varchar(16);
        SELECT @orgTierId = OrganizationTierId, @orgTierCode = TierCode
        FROM Ace.OrganizationTier WHERE OrganizationId = @OrganizationId AND TierName = @OrganizationTierName;
        IF @orgTierId IS NULL THROW 63554, N'License refused: the organization has no tier with that name.', 1;
        IF EXISTS (SELECT 1 FROM Ace.OrganizationTierRetirement WHERE OrganizationTierId = @orgTierId)
           AND NOT EXISTS (SELECT 1 FROM Ace.DeviceInstallationLicense WHERE DeviceInstallationId = @DeviceInstallationId AND LicenseSha256 = @blobHash)
            THROW 63591, N'Tier refused: the organization''s tier is retired.', 1;
        IF @orgTierCode <> @tier THROW 63548, N'License refused: it covers another tier.', 1;
        IF NOT EXISTS (SELECT 1 FROM Ace.DeviceRegistration WHERE DeviceInstallationId = @DeviceInstallationId
                       AND TierName = @OrganizationTierName COLLATE Latin1_General_100_BIN2)
            THROW 63581, N'License refused: the tier name is not the name the device registered.', 1;
        DECLARE @recordedTier uniqueidentifier, @recordedExpiry datetime2(7);
        SELECT @licenseId = DeviceInstallationLicenseId, @recordedAt = LicenseRecordedAtUtc, @recordedTier = OrganizationTierId, @recordedExpiry = LicenseExpiresAtUtc
        FROM Ace.DeviceInstallationLicense WITH (UPDLOCK, HOLDLOCK)
        WHERE DeviceInstallationId = @DeviceInstallationId AND LicenseSha256 = @blobHash;
        DECLARE @idInstallation uniqueidentifier, @idHash binary(32);
        SELECT @idInstallation = DeviceInstallationId, @idHash = LicenseSha256
        FROM Ace.DeviceInstallationLicense WITH (UPDLOCK, HOLDLOCK) WHERE DeviceInstallationLicenseId = @DeviceInstallationLicenseId;
        IF (@idInstallation IS NOT NULL AND (@idInstallation <> @DeviceInstallationId OR @idHash <> @blobHash))
           OR (@recordedAt IS NOT NULL AND @licenseId <> @DeviceInstallationLicenseId)
            THROW 63582, N'License refused: this license ID or this license is already recorded with other values.', 1;
        IF @recordedAt IS NOT NULL AND @recordedTier <> @orgTierId
            THROW 63554, N'License refused: this license was recorded for another organization tier.', 1;
        IF @recordedAt IS NOT NULL AND @recordedExpiry <> @LicenseExpiresAtUtc
            THROW 63564, N'License expiry refused: this license was recorded with another expiry.', 1;
        SET @current = (SELECT TOP (1) DeviceInstallationStatusCode FROM Ace.DeviceInstallationState
                        WHERE DeviceInstallationId = @DeviceInstallationId ORDER BY EffectiveAtUtc DESC);
        IF @recordedAt IS NOT NULL
            SET @disposition = N'ExactReplay';
        ELSE
        BEGIN
            IF ISNULL(@current, '') NOT IN ('Enrolled', 'Active', 'Reactivating')
                THROW 63552, N'License refused: the installation is replaced, lost, revoked or retired.', 1;
            IF NOT EXISTS (SELECT 1 FROM Ace.ActiveHostOrganizationLink(@hostId, @now) WHERE OrganizationId = @OrganizationId)
                THROW 63521, N'License refused: the host''s link to the organization is not Active.', 1;
            DECLARE @latest datetime2(7) = (SELECT MAX(LicenseRecordedAtUtc) FROM Ace.DeviceInstallationLicense WITH (UPDLOCK, HOLDLOCK) WHERE DeviceInstallationId = @DeviceInstallationId);
            SET @recordedAt = CASE WHEN @latest IS NOT NULL AND @now <= @latest THEN DATEADD(NANOSECOND, 100, @latest) ELSE @now END;
            /* E1 (Bill, 2026-11-30): refusing an already-expired license is input validation. What happens when a
               recorded license later expires is held by Bill. */
            IF @LicenseExpiresAtUtc <= @recordedAt
                THROW 63563, N'License expiry refused: the license has already expired.', 1;
            /* E2 (Bill, 2026-11-30): a new license may not expire earlier than the current one (the latest recorded for this
               installation and organization), so the latest recorded license is always the one with the latest expiry. */
            IF @LicenseExpiresAtUtc < (SELECT TOP (1) LicenseExpiresAtUtc FROM Ace.DeviceInstallationLicense WITH (UPDLOCK, HOLDLOCK)
                                       WHERE DeviceInstallationId = @DeviceInstallationId AND OrganizationId = @OrganizationId
                                       ORDER BY LicenseRecordedAtUtc DESC)
                THROW 63575, N'License expiry refused: it expires earlier than the current license.', 1;
            SET @licenseId = @DeviceInstallationLicenseId;
            INSERT INTO Ace.DeviceInstallationLicense (OwnerUserId, OwnerOrganizationId, CreatedByUserId, DeviceInstallationLicenseId, DeviceInstallationId, OrganizationId, OrganizationTierId, TierCode, LicenseBlob, LicenseRecordedAtUtc, LicenseExpiresAtUtc, LicenseConfirmedAtUtc)
            VALUES (NULL, @OrganizationId, @RecordedByUserId, @licenseId, @DeviceInstallationId, @OrganizationId, @orgTierId, @orgTierCode, @LicenseBlob, @recordedAt, @LicenseExpiresAtUtc, NULL);
            SET @disposition = N'Recorded';
        END;
    COMMIT TRANSACTION;
    SELECT @disposition AS Disposition, @licenseId AS DeviceInstallationLicenseId, @DeviceInstallationId AS DeviceInstallationId,
           @current AS DeviceInstallationStatusCode, @blobHash AS LicenseSha256, @recordedAt AS LicenseRecordedAtUtc,
           @LicenseExpiresAtUtc AS LicenseExpiresAtUtc;
END;
GO
