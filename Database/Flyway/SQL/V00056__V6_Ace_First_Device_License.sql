/* V00056: first license for an already-enrolled installation. V55 remains the issuance authority and is not changed.
   Only the organization that claimed the installation may record its first license. That organization is
   DeviceInstallation.OwnerOrganizationId, read under the lock. An organization that is only linked is refused.
   Serialize on the same installation row locked by Ace.RecordDeviceLicense. Refuse a first-issue
   replay after any license has been recorded, even if the original response was lost. */
CREATE PROCEDURE [Ace].[RecordFirstDeviceLicense]
    @DeviceInstallationLicenseId uniqueidentifier, @DeviceInstallationId uniqueidentifier, @OrganizationId uniqueidentifier,
    @OrganizationTierName nvarchar(64), @LicenseBlob varbinary(max), @LicenseExpiresAtUtc datetime2(7),
    @RecordedByUserId uniqueidentifier, @ExpectedHostId uniqueidentifier
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;
    IF @DeviceInstallationId IS NULL OR @OrganizationId IS NULL OR @RecordedByUserId IS NULL
       OR @ExpectedHostId IS NULL OR @ExpectedHostId = '00000000-0000-0000-0000-000000000000'
        THROW 63449, N'First license refused: missing or invalid value.', 1;

    DECLARE @now datetime2(7) = SYSUTCDATETIME();
    DECLARE @result TABLE (Disposition nvarchar(16), DeviceInstallationLicenseId uniqueidentifier,
        DeviceInstallationId uniqueidentifier, DeviceInstallationStatusCode varchar(16), LicenseSha256 binary(32),
        LicenseRecordedAtUtc datetime2(7), LicenseExpiresAtUtc datetime2(7));
    BEGIN TRY
        BEGIN TRANSACTION;
        IF NOT EXISTS (SELECT 1 FROM Ace.UserAdministersOrganizationAt(@RecordedByUserId, @OrganizationId, @now))
            THROW 63603, N'License issuance requires an organization Owner or Administrator.', 1;

        DECLARE @hostId uniqueidentifier, @ownerOrganizationId uniqueidentifier;
        SELECT @hostId = hs.HostId, @ownerOrganizationId = d.OwnerOrganizationId
        FROM Ace.DeviceInstallation AS d WITH (UPDLOCK, HOLDLOCK)
        JOIN Ace.HostService AS hs ON hs.HostServiceId = d.HostServiceId
        WHERE d.DeviceInstallationId = @DeviceInstallationId;
        SET @now = SYSUTCDATETIME();
        IF NOT EXISTS (SELECT 1 FROM Ace.UserAdministersOrganizationAt(@RecordedByUserId, @OrganizationId, @now))
            THROW 63603, N'License issuance requires an organization Owner or Administrator.', 1;
        IF @ownerOrganizationId IS NULL OR @ownerOrganizationId <> @OrganizationId
            THROW 63553, N'First license refused: the installation is not claimed by that organization.', 1;
        IF @hostId IS NULL OR NOT EXISTS (SELECT 1 FROM Ace.ActiveDeviceInstallationOrganization(@DeviceInstallationId, @now)
                                         WHERE OrganizationId = @OrganizationId)
            THROW 63553, N'License refused: the installation does not serve that organization.', 1;
        IF @hostId <> @ExpectedHostId
            THROW 63582, N'First license refused: the installation changed since confirmation.', 1;
        IF EXISTS (SELECT 1 FROM Ace.DeviceInstallationLicense WITH (UPDLOCK, HOLDLOCK)
                   WHERE DeviceInstallationId = @DeviceInstallationId)
            THROW 63582, N'First license refused: a license has already been recorded.', 1;
        IF ISNULL((SELECT TOP (1) DeviceInstallationStatusCode FROM Ace.DeviceInstallationState
                   WHERE DeviceInstallationId = @DeviceInstallationId ORDER BY EffectiveAtUtc DESC), '') <> 'Enrolled'
            THROW 63582, N'First license refused: the installation is no longer awaiting its first license.', 1;

        INSERT @result EXEC Ace.RecordDeviceLicense @DeviceInstallationLicenseId, @DeviceInstallationId,
            @OrganizationId, @OrganizationTierName, @LicenseBlob, @LicenseExpiresAtUtc, @RecordedByUserId;
        IF (SELECT COUNT(*) FROM @result WHERE Disposition = N'Recorded') <> 1
            THROW 63582, N'First license refused: unexpected issuance disposition.', 1;
        COMMIT TRANSACTION;
    END TRY
    BEGIN CATCH
        IF XACT_STATE() <> 0 ROLLBACK TRANSACTION;
        THROW;
    END CATCH;
    SELECT Disposition FROM @result;
END;
GO
GRANT EXECUTE ON OBJECT::[Ace].[RecordFirstDeviceLicense] TO [AceDeviceGateway];
GO

