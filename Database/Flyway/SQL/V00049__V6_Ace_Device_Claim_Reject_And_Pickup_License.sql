/*
  V00049 - Claim rejection and the pickup license read (Sprint 0017; AceCommander claim, approval, pickup, license).
  Forward migration after V00048 (ATAPUtilities.Database 0.1.41). V00038 to V00048 are unchanged.
  - Ace.RejectClaimedDevice: an owner or administrator refuses a claimed, unenrolled registration. It is recorded in
    Ace.DeviceRegistrationClaimRejection, and the registration ends now (ExpiresAtUtc = now), so EnrolDeviceInstallation
    refuses it (63545) and the device's next register gets a new code through V00041's ClaimVoided path. AceCommander
    checks the person's role (G15) before calling; the procedure checks the claim belongs to the organization.
  - Ace.ReadDevicePickupLicense: the latest unexpired license recorded for an installation, so certificate pickup can
    deliver it with the certificate. No other read returns the license blob.
  New refusal numbers: 63770 (no claimed, unenrolled registration for this organization), 63771 (already enrolled).
*/
SET NOCOUNT ON;
SET XACT_ABORT ON;

/* One row per rejection. Pre-tenant like DeviceRegistrationClaim, so no owner columns; no FK to the registration, so
   PurgeExpiredDeviceRegistrations can still delete the registration and the history stays. Never changed. */
CREATE TABLE [Ace].[DeviceRegistrationClaimRejection]
(
    [DeviceRegistrationClaimRejectionId] uniqueidentifier NOT NULL,
    [DeviceInstallationId] uniqueidentifier NOT NULL,
    [ClaimCodeHmac] binary(32) NOT NULL,
    [OrganizationId] uniqueidentifier NOT NULL,
    [HostId] uniqueidentifier NOT NULL,
    [ClaimedByUserId] uniqueidentifier NOT NULL,
    [RejectedByUserId] uniqueidentifier NOT NULL,
    [RejectedAtUtc] datetime2(7) NOT NULL,
    CONSTRAINT [PK_Ace_DeviceRegistrationClaimRejection] PRIMARY KEY ([DeviceRegistrationClaimRejectionId]),
    CONSTRAINT [UQ_Ace_DeviceRegistrationClaimRejection_Claim] UNIQUE ([DeviceInstallationId], [ClaimCodeHmac]),
    CONSTRAINT [FK_Ace_DeviceRegistrationClaimRejection_Organization] FOREIGN KEY ([OrganizationId]) REFERENCES [Ace].[Organization] ([OrganizationId]),
    CONSTRAINT [FK_Ace_DeviceRegistrationClaimRejection_RejectedBy] FOREIGN KEY ([RejectedByUserId]) REFERENCES [Ace].[User] ([UserId])
);
GO
CREATE TRIGGER [Ace].[TR_DeviceRegistrationClaimRejection_NoUpdate] ON [Ace].[DeviceRegistrationClaimRejection]
AFTER UPDATE AS
BEGIN
    SET NOCOUNT ON;
    IF EXISTS (SELECT 1 FROM deleted) THROW 63584, N'A device registration claim rejection is never changed.', 1;
END;
GO

CREATE PROCEDURE [Ace].[RejectClaimedDevice]
    @DeviceInstallationId uniqueidentifier, @OrganizationId uniqueidentifier, @RejectedByUserId uniqueidentifier
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;
    IF @DeviceInstallationId IS NULL OR @OrganizationId IS NULL OR @RejectedByUserId IS NULL
       OR NOT EXISTS (SELECT 1 FROM Ace.[User] WHERE UserId = @RejectedByUserId)
        THROW 63449, N'Claim rejection refused: missing or invalid value.', 1;
    DECLARE @now datetime2(7) = SYSUTCDATETIME();
    DECLARE @disposition nvarchar(16);
    BEGIN TRANSACTION;
        DECLARE @found bit = 0, @registered datetime2(7), @expires datetime2(7), @enrolled datetime2(7), @hmac binary(32);
        SELECT @found = 1, @registered = RegisteredAtUtc, @expires = ExpiresAtUtc, @enrolled = EnrolledAtUtc, @hmac = ClaimCodeHmac
        FROM Ace.DeviceRegistration WITH (UPDLOCK, HOLDLOCK) WHERE DeviceInstallationId = @DeviceInstallationId;
        IF @found = 0 THROW 63770, N'Claim rejection refused: no claimed, unenrolled registration for this organization.', 1;
        IF @enrolled IS NOT NULL THROW 63771, N'Claim rejection refused: the installation is already enrolled.', 1;
        DECLARE @host uniqueidentifier, @claimedBy uniqueidentifier;
        SELECT @host = HostId, @claimedBy = ClaimedByUserId
        FROM Ace.DeviceRegistrationClaim WITH (UPDLOCK, HOLDLOCK)
        WHERE DeviceInstallationId = @DeviceInstallationId AND OrganizationId = @OrganizationId AND ClaimCodeHmac = @hmac;
        IF @host IS NULL THROW 63770, N'Claim rejection refused: no claimed, unenrolled registration for this organization.', 1;
        IF EXISTS (SELECT 1 FROM Ace.DeviceRegistrationClaimRejection WITH (UPDLOCK, HOLDLOCK)
                   WHERE DeviceInstallationId = @DeviceInstallationId AND ClaimCodeHmac = @hmac)
            SET @disposition = N'ExactReplay';
        ELSE
        BEGIN
            INSERT INTO Ace.DeviceRegistrationClaimRejection (DeviceRegistrationClaimRejectionId, DeviceInstallationId, ClaimCodeHmac,
                OrganizationId, HostId, ClaimedByUserId, RejectedByUserId, RejectedAtUtc)
            VALUES (NEWID(), @DeviceInstallationId, @hmac, @OrganizationId, @host, @claimedBy, @RejectedByUserId, @now);
            /* End the registration now; CK_Ace_DeviceRegistration_Times needs ExpiresAtUtc > RegisteredAtUtc. */
            IF @expires > @now
                UPDATE Ace.DeviceRegistration
                SET ExpiresAtUtc = CASE WHEN @now > @registered THEN @now ELSE DATEADD(NANOSECOND, 100, @registered) END
                WHERE DeviceInstallationId = @DeviceInstallationId;
            SET @disposition = N'Rejected';
        END;
    COMMIT TRANSACTION;
    SELECT @disposition AS Disposition, @DeviceInstallationId AS DeviceInstallationId;
END;
GO

/* The license certificate pickup hands the device: the latest recorded license for the installation that has not
   expired, across its organizations (an installation serves one organization at a time in this phase). No row: none. */
CREATE PROCEDURE [Ace].[ReadDevicePickupLicense]
    @DeviceInstallationId uniqueidentifier
AS
BEGIN
    SET NOCOUNT ON;
    IF @DeviceInstallationId IS NULL THROW 63449, N'Pickup license read refused: missing value.', 1;
    DECLARE @now datetime2(7) = SYSUTCDATETIME();
    SELECT TOP (1) l.DeviceInstallationLicenseId, l.LicenseBlob, l.LicenseExpiresAtUtc, l.OrganizationId
    FROM Ace.DeviceInstallationLicense AS l
    WHERE l.DeviceInstallationId = @DeviceInstallationId AND l.LicenseExpiresAtUtc > @now
      AND EXISTS (SELECT 1 FROM Ace.ActiveDeviceInstallationOrganization(@DeviceInstallationId, @now) AS a
                  WHERE a.OrganizationId = l.OrganizationId)
    ORDER BY l.LicenseRecordedAtUtc DESC;
END;
GO

GRANT EXECUTE ON OBJECT::[Ace].[RejectClaimedDevice] TO [AceDeviceGateway];
GRANT EXECUTE ON OBJECT::[Ace].[ReadDevicePickupLicense] TO [AceDeviceGateway];
