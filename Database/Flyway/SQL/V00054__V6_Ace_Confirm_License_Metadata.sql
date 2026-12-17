/* Return authoritative terms for opaque license redemption. Restore the registration SPKI hash omitted in V00053. */

ALTER PROCEDURE [Ace].[ConfirmDeviceLicense]
    @CertificateSha256 binary(32), @DeviceInstallationId uniqueidentifier, @LicenseSha256 binary(32)
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;
    IF @CertificateSha256 IS NULL OR @DeviceInstallationId IS NULL OR @LicenseSha256 IS NULL
        THROW 63449, N'License confirmation refused: missing or invalid value.', 1;
    DECLARE @now datetime2(7) = SYSUTCDATETIME();
    DECLARE @replaced TABLE (DeviceInstallationId uniqueidentifier NOT NULL PRIMARY KEY, PreviousStatusCode varchar(16) NOT NULL);
    DECLARE @disposition nvarchar(16), @current varchar(16);
    BEGIN TRANSACTION;
        DECLARE @found bit = 0, @hostService uniqueidentifier, @hostId uniqueidentifier;
        SELECT @found = 1, @hostService = di.HostServiceId, @hostId = hs.HostId
        FROM Ace.DeviceInstallation AS di WITH (UPDLOCK, HOLDLOCK)
        JOIN Ace.HostService AS hs ON hs.HostServiceId = di.HostServiceId
        WHERE di.DeviceInstallationId = @DeviceInstallationId;
        IF @found = 0 THROW 63449, N'Unknown device installation.', 1;
        IF NOT EXISTS (SELECT 1 FROM Ace.DeviceCallerBinding(@CertificateSha256)) EXEC Ace.RaiseDeviceCallerRefusal @CertificateSha256;
        IF NOT EXISTS (SELECT 1 FROM Ace.DeviceCallerBinding(@CertificateSha256) WHERE DeviceInstallationId = @DeviceInstallationId)
            THROW 63566, N'License confirmation refused: the caller''s certificate is not a current certificate of the installation.', 1;
        DECLARE @licenseId uniqueidentifier, @organization uniqueidentifier, @expires datetime2(7), @confirmed datetime2(7),
                @tierName nvarchar(64), @tierCode varchar(16), @opaque bit;
        SELECT @licenseId = l.DeviceInstallationLicenseId, @organization = l.OrganizationId,
               @expires = l.LicenseExpiresAtUtc, @confirmed = l.LicenseConfirmedAtUtc,
               @tierName = t.TierName, @tierCode = l.TierCode,
               @opaque = CASE WHEN SUBSTRING(l.LicenseBlob, 1, 8) = 0x4143454B4559312E THEN 1 ELSE 0 END -- ACEKEY1.
        FROM Ace.DeviceInstallationLicense AS l WITH (UPDLOCK, HOLDLOCK)
        JOIN Ace.OrganizationTier AS t ON t.OrganizationTierId = l.OrganizationTierId
        WHERE l.DeviceInstallationId = @DeviceInstallationId AND l.LicenseSha256 = @LicenseSha256;
        IF @licenseId IS NULL THROW 63565, N'License confirmation refused: no such license is recorded for this installation.', 1;
        SET @current = (SELECT TOP (1) DeviceInstallationStatusCode FROM Ace.DeviceInstallationState
                        WHERE DeviceInstallationId = @DeviceInstallationId ORDER BY EffectiveAtUtc DESC);
        /* An opaque-code replay also confirms present entitlement. An older confirmed code
           cannot replace the current code in Core; signed legacy callers keep their replay contract. */
        IF @opaque = 1 AND @confirmed IS NOT NULL AND ISNULL(@current, '') <> 'Reactivating'
        BEGIN
            IF @expires <= @now
                THROW 63563, N'License expiry refused: the license has already expired.', 1;
            IF @licenseId <> (SELECT TOP (1) DeviceInstallationLicenseId FROM Ace.DeviceInstallationLicense WITH (UPDLOCK, HOLDLOCK)
                              WHERE DeviceInstallationId = @DeviceInstallationId AND OrganizationId = @organization
                              ORDER BY LicenseRecordedAtUtc DESC)
                THROW 63583, N'License confirmation refused: a newer license is recorded for this organization.', 1;
        END;
        IF @confirmed IS NOT NULL AND ISNULL(@current, '') <> 'Reactivating'
            SET @disposition = N'ExactReplay';
        ELSE
        BEGIN
            IF ISNULL(@current, '') NOT IN ('Enrolled', 'Active', 'Reactivating')
                THROW 63567, N'License confirmation refused: the installation is replaced, lost, revoked or retired.', 1;
            /* G20 item 3: only the current license (the latest recorded for this installation and organization) can be
               confirmed for the first time; a license already confirmed stays an ExactReplay. */
            IF @licenseId <> (SELECT TOP (1) DeviceInstallationLicenseId FROM Ace.DeviceInstallationLicense WITH (UPDLOCK, HOLDLOCK)
                              WHERE DeviceInstallationId = @DeviceInstallationId AND OrganizationId = @organization
                              ORDER BY LicenseRecordedAtUtc DESC)
                THROW 63583, N'License confirmation refused: a newer license is recorded for this organization.', 1;
            IF NOT EXISTS (SELECT 1 FROM Ace.ActiveDeviceInstallationOrganization(@DeviceInstallationId, @now) WHERE OrganizationId = @organization)
                THROW 63553, N'License refused: the installation does not serve that organization.', 1;
            IF NOT EXISTS (SELECT 1 FROM Ace.ActiveHostOrganizationLink(@hostId, @now) WHERE OrganizationId = @organization)
                THROW 63521, N'License confirmation refused: the host''s link to the organization is not Active.', 1;
            IF @expires <= @now
                THROW 63563, N'License expiry refused: the license has already expired.', 1;
            IF @confirmed IS NULL
                UPDATE Ace.DeviceInstallationLicense SET LicenseConfirmedAtUtc = @now WHERE DeviceInstallationLicenseId = @licenseId;
            IF @current = 'Reactivating'
            BEGIN
                EXEC Ace.AppendDeviceInstallationState @DeviceInstallationId, 'Active', NULL, @CertificateSha256;
                SET @current = 'Active';
                SET @disposition = N'Reactivated';
            END
            ELSE IF @current = 'Enrolled'
            BEGIN
                INSERT INTO @replaced (DeviceInstallationId, PreviousStatusCode)
                SELECT di.DeviceInstallationId, s.DeviceInstallationStatusCode
                FROM Ace.DeviceInstallation AS di WITH (UPDLOCK, HOLDLOCK)
                CROSS APPLY (SELECT TOP (1) st.DeviceInstallationStatusCode FROM Ace.DeviceInstallationState AS st
                             WHERE st.DeviceInstallationId = di.DeviceInstallationId ORDER BY st.EffectiveAtUtc DESC) AS s
                WHERE di.HostServiceId = @hostService AND di.DeviceInstallationId <> @DeviceInstallationId
                  AND s.DeviceInstallationStatusCode IN ('Enrolled', 'Active', 'Lost', 'Reactivating');
                DECLARE @old uniqueidentifier;
                DECLARE replaced_cursor CURSOR LOCAL FAST_FORWARD FOR SELECT DeviceInstallationId FROM @replaced;
                OPEN replaced_cursor;
                FETCH NEXT FROM replaced_cursor INTO @old;
                WHILE @@FETCH_STATUS = 0
                BEGIN
                    EXEC Ace.AppendDeviceInstallationState @old, 'Replaced', NULL, @CertificateSha256;
                    FETCH NEXT FROM replaced_cursor INTO @old;
                END;
                CLOSE replaced_cursor; DEALLOCATE replaced_cursor;
                EXEC Ace.AppendDeviceInstallationState @DeviceInstallationId, 'Active', NULL, @CertificateSha256;
                SET @current = 'Active';
                SET @disposition = N'Activated';
            END
            ELSE SET @disposition = N'Confirmed';
        END;
    COMMIT TRANSACTION;
    SELECT @disposition AS Disposition, @DeviceInstallationId AS DeviceInstallationId, @licenseId AS DeviceInstallationLicenseId,
           @current AS DeviceInstallationStatusCode, @hostId AS HostId, @hostService AS HostServiceId,
           @expires AS LicenseExpiresAtUtc, @tierName AS LicenseTierName, @tierCode AS LicenseTierCode;
    SELECT DeviceInstallationId, PreviousStatusCode FROM @replaced ORDER BY DeviceInstallationId;
END;
GO

ALTER PROCEDURE [Ace].[GetDeviceRegistrationStatus]
    @DeviceInstallationId uniqueidentifier
AS
BEGIN
    SET NOCOUNT ON;
    IF @DeviceInstallationId IS NULL THROW 63449, N'Registration status refused: missing value.', 1;
    SELECT r.DeviceInstallationId,
           CASE WHEN r.EnrolledAtUtc IS NOT NULL THEN 'Enrolled' WHEN r.ExpiresAtUtc <= SYSUTCDATETIME() THEN 'Expired'
                WHEN c.DeviceInstallationId IS NOT NULL THEN 'Claimed' ELSE 'Pending' END AS RegistrationState,
           r.TierCode, r.TierName, r.InstanceName, r.RegisteredAtUtc, r.ExpiresAtUtc, r.EnrolledAtUtc,
           (SELECT TOP (1) s.DeviceInstallationStatusCode FROM Ace.DeviceInstallationState AS s
            WHERE s.DeviceInstallationId = r.DeviceInstallationId ORDER BY s.EffectiveAtUtc DESC) AS DeviceInstallationStatusCode, r.RegistrationId,
           r.DevicePublicKeySha256
    FROM Ace.DeviceRegistration AS r
    LEFT JOIN Ace.DeviceRegistrationClaim AS c ON c.DeviceInstallationId = r.DeviceInstallationId
    WHERE r.DeviceInstallationId = @DeviceInstallationId;
END;
GO
