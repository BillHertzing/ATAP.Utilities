/*
  V00038 (DRAFT 12, 2026-12-01; not in the repository, not applied anywhere). Bill's go "Yes, write draft 12" (coordinator
  relay, 2026-12-01; Decisions-20261201.md). Draft 12 changes, on top of draft 11:
    C2 (V-C2)  Option A: a call a device makes with its certificate records no person. ConfirmDeviceLicense and
               RecordDeviceInstallationVersion take no user; the state, version and C4 revocation rows name the
               certificate (exactly one actor per row). RecordDeviceCertificate's @IssuedByUserId is optional.
    C1         Lost -> Reactivating (by hand) -> Active, only through ConfirmDeviceLicense (disposition Reactivated).
    C3         The host link's provenance principal is the creating user's Philote (already so; confirmed by Bill, 2026-12-01).
    T1         A license names the registered tier name (63581, draft 11).
    T2         Tier names are never renamed; a tier can be Retired (Ace.OrganizationTierRetirement), which refuses new
               claims (63591) and new licenses for it.
    T3         A Production-level tier cannot be development-only (CHECK, and 63592 in DefineOrganizationTier).
    T4/G18     The development-host marker is a dated history (Ace.HostDevelopmentHostState), set from AceCommander's
               device-administration page (SetHostDevelopmentHost), never at the claim. 63559 is dropped and retired (Bill,
               2026-12-01): a development-only license runs to its expiry.
    V-1..V-7   CertificateDer (V00036, 63589); Ace.ReadDevicePickup; Ace.RecordDeviceNonce and Ace.ConsumeDeviceNonce
               (63590; agreed with installer-upgrader and commander-ingest, N-01 section 2); ConfirmDeviceLicense returns HostId and HostServiceId; the claim's
               tier name must be an un-retired tier of the organization at that level (63585, rechecked at enrolment);
               Ace.GetDeviceRegistrationStatus; ClaimCodeHmac. installedByDevelopmentInstaller is dropped (Bill, 2026-12-01:
               the development tier comes only from TierCode). V-5 (expiry in the binding) stays the separate read ReadDeviceCallerLicense.
    Q-PKI-2/3  Each certificate renewed at most once (63586; Ace.DeviceCertificateSuccessor); no certificate after a
               KeyCompromise revocation (63587); Reactivating may get a certificate; an unattended re-issue needs every
               earlier certificate expired, not more than 90 days ago (63588); disposition Reissued.
  Draft 11 (2026-11-30). Supersedes draft 10 revision 2 (SHA-256
  61560830...BA8C, tested on an empty database, 66 of 66 cases). Draft 11 answers the onboarding gaps report (coordinator,
  Bill approved routing): G3 the claim (Ace.DeviceRegistrationClaim, Ace.ClaimPendingDevice, Ace.FindPendingDeviceByClaimCode;
  enrolment requires a matching claim, 63579; Pending/Claimed/Expired stay derived); G6 the registered tier name, which a
  license must match (63581); G8 the registered instance name, which enrolment uses; G10 the registration version is the
  install-time value; G13 Ace.DeviceInstallationCurrentLicense and Ace.ReadDeviceCallerLicense for expiry detection on
  ingest; G20 the license ID from the signed document (63582), only the current license can be confirmed first (63583),
  Ace.PurgeExpiredDeviceRegistrations; G2 the certificate is issued at approval, before the license. Organization and
  host creation from templates (G3) waits for D25/D26 (V00039). G11 (C2) and G18 are open with Bill.
  Draft 10 (D28 withdrawn) and its revision 2:
  Draft 10: D28 is withdrawn (Bill, 2026-11-30). There is no Windows-account stopgap: every device-bound call identifies the
  device by the SHA-256 of its client certificate from the Device Issuing CA (R-V6-6 caller form, @CertificateSha256 only),
  and no table, column or parameter holds a device's Windows account SID. The certificate tables are in V00036 (R-V6-8);
  this script adds their issue, renewal and revocation procedures and the CRL read (Ace.RecordDeviceCertificate,
  Ace.RevokeDeviceCertificate, Ace.DeviceCertificateRevocationList). ConfirmDeviceLicense,
  RecordDeviceDatabaseFileSchemaVersion and RecordDeviceInstallationVersion take the certificate caller form.
  Draft 10 also applies Bill's answers of 2026-11-30 (relayed by the coordinator): a certificate revoked for KeyCompromise,
  CessationOfOperation or Unspecified is refused finally (63448, or 63447 for a Replaced installation) and an unknown,
  Superseded or expired one with 63440 (Ace.RaiseDeviceCallerRefusal, V00036); C4, a Replaced, Revoked or Retired
  installation's unexpired certificates are revoked in the same transaction (AppendDeviceInstallationState); C5, the
  version Core reports after an upgrade takes the certificate caller form; E2, a license that expires earlier than the
  current one is refused (63575).
  Draft 9 followed Bill's decisions of 2026-11-30 on draft 7 (relayed by the coordinator):
    Rebaseline  The V6 scripts are rebaselined, so V00038 no longer drops or redefines earlier objects. Rebaselined at
                the source: V00031 (Ace.HostOrganizationLink and its state history replace Ace.HostAffiliation; Ace.Host
                .IsDevelopmentHost; ATAPUtilities.HostAffiliation removed), V00032 and V00034 (sign-in and enrolment read
                the new link), V00035 (Ace.DeploymentTier, HostService.TierCode with one service per tier, no
                ServiceAccountSid, DeviceInstallation.TierCode), V00036 (the certificate tables and caller form; no
                RegisterDeviceInstallation; SetDeviceInstallationStatus moves here), V00037 (the certificate caller form).
                This script only creates new objects.
    Confirm     An installation becomes Active only when Core confirms it holds and has verified its license
                (Ace.ConfirmDeviceLicense). RecordDeviceLicense records the license and no longer activates or replaces.
                Licensing is paste-first: the person pastes the license into AceOutpost, Core verifies it and confirms.
    Item 1      Host-organization links are Philotes with a provenance row (V00031); a Planned link grants nothing.
    Item 3      One host service per tier (V00035); enrolment finds the host's service for the registration's tier.
    Item 4      The owning organization's installation link cannot be retired while the installation is live (63539).
    Item 5      Both links keep a dated, append-only status history.
    Item 6      Link, tier and development-host administration is granted to AceDeviceGateway as an interim
                SECURITY-STUB, to be replaced by an AceCommander administration role in hardening.
  Kept from draft 8: license expiry (LicenseExpiresAtUtc; 63563, 63564; Ace.DeviceInstallationLicenseExpiry). Kept from
  drafts 3-7: B3 installation key with no password, B5 organization tiers and the development-host marker, L1, F4, R-V6-3,
  G3, G7. E1-E3 accepted by Bill (2026-11-30): refusing an already-expired license is input validation (63563); the current
  license is the latest recorded one per installation and organization; a warning window is the caller's @Until and a
  grace period belongs to the held after-expiry process. Still open with Bill: T1-T4.
  Draft-owned guards use THROW 63530-63599 except 63550/63551/63570/63580 (V00037); refusals the API maps reuse 63440, 63447,
  63449 and 63520-63521. 63522 (another service account) no longer exists. Prose terms: host = the machine (HostId); host service = the AceOutpost slot for one tier on a
  host (HostServiceId); installation = one install in that slot (DeviceInstallationId); installation key = its key.
*/
SET NOCOUNT ON;
SET XACT_ABORT ON;

IF OBJECT_ID(N'Ace.ResolveDeviceCaller', N'P') IS NULL OR DATABASE_PRINCIPAL_ID(N'AceDeviceGateway') IS NULL
   OR OBJECT_ID(N'Ace.ActiveHostOrganizationLink', N'IF') IS NULL OR COL_LENGTH(N'Ace.HostService', N'TierCode') IS NULL
   OR OBJECT_ID(N'Ace.DeviceInstallationCertificate', N'U') IS NULL OR COL_LENGTH(N'Ace.HostService', N'ServiceAccountSid') IS NOT NULL
   OR COL_LENGTH(N'Ace.DeviceInstallationCertificate', N'CertificateDer') IS NULL
   OR COL_LENGTH(N'Ace.DeviceInstallationState', N'RecordedByCertificateSha256') IS NULL
   OR COL_LENGTH(N'Ace.Host', N'IsDevelopmentHost') IS NOT NULL
   OR NOT EXISTS (SELECT 1 FROM Ace.DeviceInstallationStatus WHERE DeviceInstallationStatusCode = 'Reactivating')
    THROW 63530, N'V00038 requires the rebaselined V00031-V00037 (certificate caller form).', 1;
GO

/* ---------- B5: each organization's own tier names ----------
   One row per tier name an organization uses. TierCode is the tier level (Ace.DeploymentTier, V00035). Several names
   may share a level (DevWHertzing and DevJHertzing are both Development). The development installer resolves a name to
   its level through this table; the end-user installer is always Production. Names compare case-insensitively within
   an organization. T2 (Bill, 2026-12-01): rows are never renamed or deleted; a tier is retired instead
   (Ace.OrganizationTierRetirement). T3: a Production-level tier is never development-only. */
CREATE TABLE [Ace].[OrganizationTier]
(
    [OwnerUserId] uniqueidentifier NULL,
    [OwnerOrganizationId] uniqueidentifier NULL,
    [CreatedByUserId] uniqueidentifier NOT NULL,
    [OrganizationTierId] uniqueidentifier NOT NULL,
    [OrganizationId] uniqueidentifier NOT NULL,
    [TierName] nvarchar(64) COLLATE Latin1_General_100_CI_AS NOT NULL,
    [TierCode] varchar(16) COLLATE Latin1_General_100_BIN2 NOT NULL,
    [IsDevelopmentHostOnly] bit NOT NULL,
    [CreatedAtUtc] datetime2(7) NOT NULL,
    CONSTRAINT [PK_Ace_OrganizationTier] PRIMARY KEY ([OrganizationTierId]),
    CONSTRAINT [FK_Ace_OrganizationTier_Organization] FOREIGN KEY ([OrganizationId]) REFERENCES [Ace].[Organization] ([OrganizationId]),
    CONSTRAINT [FK_Ace_OrganizationTier_Tier] FOREIGN KEY ([TierCode]) REFERENCES [Ace].[DeploymentTier] ([TierCode]),
    CONSTRAINT [FK_Ace_OrganizationTier_OwnerOrganization] FOREIGN KEY ([OwnerOrganizationId]) REFERENCES [Ace].[Organization] ([OrganizationId]),
    CONSTRAINT [FK_Ace_OrganizationTier_OwnerUser] FOREIGN KEY ([OwnerUserId]) REFERENCES [Ace].[User] ([UserId]),
    CONSTRAINT [FK_Ace_OrganizationTier_CreatedBy] FOREIGN KEY ([CreatedByUserId]) REFERENCES [Ace].[User] ([UserId]),
    CONSTRAINT [UQ_Ace_OrganizationTier_Name] UNIQUE ([OrganizationId], [TierName]),
    /* The target of the license's composite foreign key: the license's tier row, organization and level agree. */
    CONSTRAINT [UQ_Ace_OrganizationTier_Key] UNIQUE ([OrganizationTierId], [OrganizationId], [TierCode]),
    CONSTRAINT [CK_Ace_OrganizationTier_Owner] CHECK ([OwnerUserId] IS NULL AND [OwnerOrganizationId] = [OrganizationId]),
    CONSTRAINT [CK_Ace_OrganizationTier_Id] CHECK ([OrganizationTierId] <> '00000000-0000-0000-0000-000000000000'),
    CONSTRAINT [CK_Ace_OrganizationTier_Name] CHECK (LEN([TierName]) > 0 AND [TierName] = LTRIM(RTRIM([TierName]))),
    CONSTRAINT [CK_Ace_OrganizationTier_ProductionNotDevelopmentOnly] CHECK ([TierCode] <> 'Production' OR [IsDevelopmentHostOnly] = 0)
);

/* T2 (Bill, 2026-12-01): a tier's retirement. At most one per tier, never withdrawn (append-only). A Retired tier
   refuses new claims (ClaimPendingDevice and EnrolDeviceInstallation, 63591) and new licenses (RecordDeviceLicense,
   63591); licenses already recorded keep running to their expiry. */
CREATE TABLE [Ace].[OrganizationTierRetirement]
(
    [OwnerUserId] uniqueidentifier NULL,
    [OwnerOrganizationId] uniqueidentifier NULL,
    [CreatedByUserId] uniqueidentifier NOT NULL,
    [OrganizationTierId] uniqueidentifier NOT NULL,
    [RetiredAtUtc] datetime2(7) NOT NULL,
    CONSTRAINT [PK_Ace_OrganizationTierRetirement] PRIMARY KEY ([OrganizationTierId]),
    CONSTRAINT [FK_Ace_OrganizationTierRetirement_Tier] FOREIGN KEY ([OrganizationTierId]) REFERENCES [Ace].[OrganizationTier] ([OrganizationTierId]),
    CONSTRAINT [FK_Ace_OrganizationTierRetirement_OwnerOrganization] FOREIGN KEY ([OwnerOrganizationId]) REFERENCES [Ace].[Organization] ([OrganizationId]),
    CONSTRAINT [FK_Ace_OrganizationTierRetirement_OwnerUser] FOREIGN KEY ([OwnerUserId]) REFERENCES [Ace].[User] ([UserId]),
    CONSTRAINT [FK_Ace_OrganizationTierRetirement_CreatedBy] FOREIGN KEY ([CreatedByUserId]) REFERENCES [Ace].[User] ([UserId]),
    CONSTRAINT [CK_Ace_OrganizationTierRetirement_Owner] CHECK ([OwnerUserId] IS NULL AND [OwnerOrganizationId] IS NOT NULL)
);

/* T4 (Bill, 2026-12-01): the development-host marker's dated, append-only history, like the host link's states: who set
   it (CreatedByUserId), when it was recorded and from when it applies. The marker at @At is the latest row with
   EffectiveFromUtc <= @At (Ace.HostDevelopmentHostAt); no row means not a development host. G18: an organization
   administrator sets it on AceCommander's device-administration page, never at the claim. */
CREATE TABLE [Ace].[HostDevelopmentHostState]
(
    [OwnerUserId] uniqueidentifier NULL,
    [OwnerOrganizationId] uniqueidentifier NULL,
    [CreatedByUserId] uniqueidentifier NOT NULL,
    [HostDevelopmentHostStateId] uniqueidentifier NOT NULL,
    [HostId] uniqueidentifier NOT NULL,
    [IsDevelopmentHost] bit NOT NULL,
    [EffectiveFromUtc] datetime2(7) NOT NULL,
    [RecordedAtUtc] datetime2(7) NOT NULL,
    CONSTRAINT [PK_Ace_HostDevelopmentHostState] PRIMARY KEY ([HostDevelopmentHostStateId]),
    CONSTRAINT [FK_Ace_HostDevelopmentHostState_Host] FOREIGN KEY ([HostId]) REFERENCES [Ace].[Host] ([HostId]),
    CONSTRAINT [FK_Ace_HostDevelopmentHostState_OwnerOrganization] FOREIGN KEY ([OwnerOrganizationId]) REFERENCES [Ace].[Organization] ([OrganizationId]),
    CONSTRAINT [FK_Ace_HostDevelopmentHostState_OwnerUser] FOREIGN KEY ([OwnerUserId]) REFERENCES [Ace].[User] ([UserId]),
    CONSTRAINT [FK_Ace_HostDevelopmentHostState_CreatedBy] FOREIGN KEY ([CreatedByUserId]) REFERENCES [Ace].[User] ([UserId]),
    CONSTRAINT [UQ_Ace_HostDevelopmentHostState_Effective] UNIQUE ([HostId], [EffectiveFromUtc]),
    CONSTRAINT [CK_Ace_HostDevelopmentHostState_Owner] CHECK (([OwnerUserId] IS NOT NULL AND [OwnerOrganizationId] IS NULL) OR ([OwnerUserId] IS NULL AND [OwnerOrganizationId] IS NOT NULL)),
    CONSTRAINT [CK_Ace_HostDevelopmentHostState_Times] CHECK ([EffectiveFromUtc] >= [RecordedAtUtc])
);
GO
CREATE TRIGGER [Ace].[TR_OrganizationTierRetirement_AppendOnly] ON [Ace].[OrganizationTierRetirement]
AFTER UPDATE, DELETE AS
BEGIN
    SET NOCOUNT ON;
    IF EXISTS (SELECT 1 FROM deleted) THROW 63593, N'Tier retirement and development-host history rows are append-only.', 1;
END;
GO
CREATE TRIGGER [Ace].[TR_HostDevelopmentHostState_AppendOnly] ON [Ace].[HostDevelopmentHostState]
AFTER UPDATE, DELETE AS
BEGIN
    SET NOCOUNT ON;
    IF EXISTS (SELECT 1 FROM deleted) THROW 63593, N'Tier retirement and development-host history rows are append-only.', 1;
END;
GO

/* T4: the development-host marker of a host at @At (0 when the host has no history row). */
CREATE FUNCTION [Ace].[HostDevelopmentHostAt] (@HostId uniqueidentifier, @At datetime2(7))
RETURNS TABLE
AS RETURN
    SELECT ISNULL((SELECT TOP (1) s.IsDevelopmentHost FROM Ace.HostDevelopmentHostState AS s
                   WHERE s.HostId = @HostId AND s.EffectiveFromUtc <= @At ORDER BY s.EffectiveFromUtc DESC), CAST(0 AS bit)) AS IsDevelopmentHost;
GO

/* Defines one of an organization's tier names. The same definition again is an ExactReplay; the same name with another
   level or flag is refused (63549), because licenses may already refer to it. */
CREATE PROCEDURE [Ace].[DefineOrganizationTier]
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
    IF @TierCode = 'Production' AND @IsDevelopmentHostOnly = 1
        THROW 63592, N'Organization tier refused: a Production-level tier cannot be development-only.', 1;
    DECLARE @disposition nvarchar(16), @id uniqueidentifier, @code varchar(16), @devOnly bit;
    BEGIN TRANSACTION;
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

/* T2 (Bill, 2026-12-01): retires one of an organization's tiers. A retirement is permanent; the same retirement again is
   an ExactReplay. Called from AceCommander's administration pages (SECURITY-STUB grant). */
CREATE PROCEDURE [Ace].[RetireOrganizationTier]
    @OrganizationTierId uniqueidentifier, @RetiredByUserId uniqueidentifier
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;
    IF @OrganizationTierId IS NULL OR @RetiredByUserId IS NULL
       OR NOT EXISTS (SELECT 1 FROM Ace.[User] WHERE UserId = @RetiredByUserId)
        THROW 63449, N'Tier retirement refused: missing or invalid value.', 1;
    DECLARE @now datetime2(7) = SYSUTCDATETIME();
    DECLARE @disposition nvarchar(16), @organization uniqueidentifier, @retiredAt datetime2(7);
    BEGIN TRANSACTION;
        SELECT @organization = OrganizationId FROM Ace.OrganizationTier WITH (UPDLOCK, HOLDLOCK) WHERE OrganizationTierId = @OrganizationTierId;
        IF @organization IS NULL THROW 63449, N'Unknown organization tier.', 1;
        SELECT @retiredAt = RetiredAtUtc FROM Ace.OrganizationTierRetirement WITH (UPDLOCK, HOLDLOCK) WHERE OrganizationTierId = @OrganizationTierId;
        IF @retiredAt IS NOT NULL SET @disposition = N'ExactReplay';
        ELSE
        BEGIN
            SET @retiredAt = @now;
            INSERT INTO Ace.OrganizationTierRetirement (OwnerUserId, OwnerOrganizationId, CreatedByUserId, OrganizationTierId, RetiredAtUtc)
            VALUES (NULL, @organization, @RetiredByUserId, @OrganizationTierId, @now);
            SET @disposition = N'Retired';
        END;
    COMMIT TRANSACTION;
    SELECT @disposition AS Disposition, @OrganizationTierId AS OrganizationTierId, @retiredAt AS RetiredAtUtc;
END;
GO

/* T4 and G18 (Bill, 2026-12-01): marks or unmarks a development host by appending to its history. Called from
   AceCommander's device-administration page by an organization administrator, never during the claim. Every new host
   starts as Production-only (no history row); switching the marker on is meant to trigger the development installer,
   which is the Installer chat's design and not done here. @EffectiveFromUtc NULL means now; a given value must not be in
   the past (63557) and must be after the latest recorded change (63556). The same value as the current one is Unchanged.
   63559 is dropped and retired (Bill, 2026-12-01): unmarking is NOT refused; a development-only license already
   recorded on the host runs to its expiry, and RecordDeviceLicense refuses any new one (63558). */
CREATE PROCEDURE [Ace].[SetHostDevelopmentHost]
    @HostId uniqueidentifier, @IsDevelopmentHost bit, @RecordedByUserId uniqueidentifier, @EffectiveFromUtc datetime2(7) = NULL
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;
    DECLARE @now datetime2(7) = SYSUTCDATETIME();
    IF @HostId IS NULL OR @IsDevelopmentHost IS NULL OR @RecordedByUserId IS NULL
       OR NOT EXISTS (SELECT 1 FROM Ace.[User] WHERE UserId = @RecordedByUserId)
        THROW 63449, N'Development host marker refused: missing or invalid value.', 1;
    IF @EffectiveFromUtc IS NULL SET @EffectiveFromUtc = @now;
    ELSE IF @EffectiveFromUtc < @now THROW 63557, N'Link status refused: the time is in the past.', 1;
    BEGIN TRANSACTION;
        DECLARE @found bit = 0, @ownerUser uniqueidentifier, @ownerOrganization uniqueidentifier;
        SELECT @found = 1, @ownerUser = OwnerUserId, @ownerOrganization = OwnerOrganizationId FROM Ace.Host WITH (UPDLOCK, HOLDLOCK) WHERE HostId = @HostId;
        IF @found = 0 THROW 63449, N'Unknown host.', 1;
        DECLARE @latestValue bit, @latestFrom datetime2(7);
        SELECT TOP (1) @latestValue = IsDevelopmentHost, @latestFrom = EffectiveFromUtc
        FROM Ace.HostDevelopmentHostState WITH (UPDLOCK, HOLDLOCK) WHERE HostId = @HostId ORDER BY EffectiveFromUtc DESC;
        IF ISNULL(@latestValue, 0) = @IsDevelopmentHost
        BEGIN
            COMMIT TRANSACTION;
            SELECT N'Unchanged' AS Disposition, @IsDevelopmentHost AS IsDevelopmentHost, @latestFrom AS EffectiveFromUtc;
            RETURN;
        END;
        IF @latestFrom IS NOT NULL AND @EffectiveFromUtc <= @latestFrom
            THROW 63556, N'Link status refused: the effective time must be after the latest recorded change.', 1;
        INSERT INTO Ace.HostDevelopmentHostState (OwnerUserId, OwnerOrganizationId, CreatedByUserId, HostDevelopmentHostStateId, HostId, IsDevelopmentHost, EffectiveFromUtc, RecordedAtUtc)
        VALUES (@ownerUser, @ownerOrganization, @RecordedByUserId, NEWID(), @HostId, @IsDevelopmentHost, @EffectiveFromUtc, @now);
    COMMIT TRANSACTION;
    SELECT N'Changed' AS Disposition, @IsDevelopmentHost AS IsDevelopmentHost, @EffectiveFromUtc AS EffectiveFromUtc;
END;
GO

/* ---------- Allowed installation transitions ---------- */
CREATE TABLE [Ace].[DeviceInstallationTransition]
(
    [FromStatusCode] varchar(16) COLLATE Latin1_General_100_BIN2 NOT NULL,
    [ToStatusCode] varchar(16) COLLATE Latin1_General_100_BIN2 NOT NULL,
    CONSTRAINT [PK_Ace_DeviceInstallationTransition] PRIMARY KEY ([FromStatusCode], [ToStatusCode]),
    CONSTRAINT [FK_Ace_DeviceInstallationTransition_From] FOREIGN KEY ([FromStatusCode]) REFERENCES [Ace].[DeviceInstallationStatus] ([DeviceInstallationStatusCode]),
    CONSTRAINT [FK_Ace_DeviceInstallationTransition_To] FOREIGN KEY ([ToStatusCode]) REFERENCES [Ace].[DeviceInstallationStatus] ([DeviceInstallationStatusCode]),
    CONSTRAINT [CK_Ace_DeviceInstallationTransition_Change] CHECK ([FromStatusCode] <> [ToStatusCode])
);
/* Enrolled -> Active and Reactivating -> Active are used only by ConfirmDeviceLicense; Replaced only by
   ConfirmDeviceLicense's replacement step. C1 (Bill, 2026-12-01): a Lost installation is set back by hand to
   Reactivating, never straight to Active. */
INSERT INTO [Ace].[DeviceInstallationTransition] ([FromStatusCode], [ToStatusCode]) VALUES
    ('Enrolled', 'Active'), ('Enrolled', 'Replaced'), ('Enrolled', 'Revoked'), ('Enrolled', 'Retired'),
    ('Active', 'Replaced'), ('Active', 'Lost'), ('Active', 'Revoked'), ('Active', 'Retired'),
    ('Lost', 'Reactivating'), ('Lost', 'Replaced'), ('Lost', 'Revoked'), ('Lost', 'Retired'),
    ('Reactivating', 'Active'), ('Reactivating', 'Lost'), ('Reactivating', 'Replaced'), ('Reactivating', 'Revoked'), ('Reactivating', 'Retired');
GO

/* ---------- R-V6-3: version history ---------- */
CREATE TABLE [Ace].[DeviceInstallationVersion]
(
    [DeviceInstallationVersionId] uniqueidentifier NOT NULL,
    [DeviceInstallationId] uniqueidentifier NOT NULL,
    [AceOutpostVersionText] nvarchar(64) NOT NULL,
    [RecordedAtUtc] datetime2(7) NOT NULL,
    /* C2 option A: the enrolling person records the first version; Core's own reports record its certificate. */
    [RecordedByUserId] uniqueidentifier NULL,
    [RecordedByCertificateSha256] binary(32) NULL,
    CONSTRAINT [PK_Ace_DeviceInstallationVersion] PRIMARY KEY ([DeviceInstallationVersionId]),
    CONSTRAINT [FK_Ace_DeviceInstallationVersion_Installation] FOREIGN KEY ([DeviceInstallationId]) REFERENCES [Ace].[DeviceInstallation] ([DeviceInstallationId]),
    CONSTRAINT [FK_Ace_DeviceInstallationVersion_RecordedBy] FOREIGN KEY ([RecordedByUserId]) REFERENCES [Ace].[User] ([UserId]),
    CONSTRAINT [FK_Ace_DeviceInstallationVersion_RecordedByCertificate] FOREIGN KEY ([RecordedByCertificateSha256], [DeviceInstallationId])
        REFERENCES [Ace].[DeviceInstallationCertificate] ([CertificateSha256], [DeviceInstallationId]),
    CONSTRAINT [CK_Ace_DeviceInstallationVersion_Actor] CHECK (([RecordedByUserId] IS NULL AND [RecordedByCertificateSha256] IS NOT NULL)
        OR ([RecordedByUserId] IS NOT NULL AND [RecordedByCertificateSha256] IS NULL)),
    CONSTRAINT [UQ_Ace_DeviceInstallationVersion_Instant] UNIQUE ([DeviceInstallationId], [RecordedAtUtc]),
    CONSTRAINT [CK_Ace_DeviceInstallationVersion_Text] CHECK (LEN([AceOutpostVersionText]) > 0 AND [AceOutpostVersionText] = LTRIM(RTRIM([AceOutpostVersionText])))
);
GO

/* ---------- O1 B: host-to-organization link administration (tables and read are in V00031) ----------
   Creates a link: an ATAPUtilities.Philote, its Ace.OrganizationFactProvenance row (item 1), the link row and its first
   state. AceCommander mints @HostOrganizationLinkId, so a retry with the same ID, host, organization and kind is an
   ExactReplay; the same ID with other values is refused (63560). A host may have only one link per organization that
   is not Retired (63561). @ValidFromUtc NULL means now; a given value must not be in the past (63557). The provenance
   principal is the creating user's Philote; @SourceReference says where the fact came from. */
CREATE PROCEDURE [Ace].[CreateHostOrganizationLink]
    @HostOrganizationLinkId uniqueidentifier, @HostId uniqueidentifier, @OrganizationId uniqueidentifier,
    @LinkKindCode varchar(16), @StatusCode varchar(16), @ValidFromUtc datetime2(7) = NULL, @ValidToUtc datetime2(7) = NULL,
    @SourceReference nvarchar(512), @CreatedByUserId uniqueidentifier
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;
    DECLARE @now datetime2(7) = SYSUTCDATETIME();
    DECLARE @principal uniqueidentifier = (SELECT PhiloteId FROM Ace.[User] WHERE UserId = @CreatedByUserId);
    IF @HostOrganizationLinkId IS NULL OR @HostOrganizationLinkId = '00000000-0000-0000-0000-000000000000'
       OR @HostId IS NULL OR @OrganizationId IS NULL OR @CreatedByUserId IS NULL OR @principal IS NULL
       OR @LinkKindCode IS NULL OR @LinkKindCode NOT IN ('Owner', 'SharedWith')
       OR @StatusCode IS NULL OR @StatusCode NOT IN ('Planned', 'Active')
       OR @SourceReference IS NULL OR LEN(@SourceReference) = 0
       OR NOT EXISTS (SELECT 1 FROM Ace.Host WHERE HostId = @HostId)
       OR NOT EXISTS (SELECT 1 FROM Ace.Organization WHERE OrganizationId = @OrganizationId)
        THROW 63449, N'Host link refused: missing or invalid value.', 1;
    IF @ValidFromUtc IS NULL SET @ValidFromUtc = @now;
    ELSE IF @ValidFromUtc < @now THROW 63557, N'Link status refused: the time is in the past.', 1;
    IF @ValidToUtc IS NOT NULL AND @ValidToUtc <= @ValidFromUtc
        THROW 63449, N'Host link refused: missing or invalid value.', 1;
    DECLARE @disposition nvarchar(16);
    BEGIN TRANSACTION;
        DECLARE @found bit = 0, @fHost uniqueidentifier, @fOrganization uniqueidentifier, @fKind varchar(16);
        SELECT @found = 1, @fHost = HostId, @fOrganization = OrganizationId, @fKind = LinkKindCode
        FROM Ace.HostOrganizationLink WITH (UPDLOCK, HOLDLOCK) WHERE HostOrganizationLinkId = @HostOrganizationLinkId;
        IF @found = 1
        BEGIN
            IF @fHost <> @HostId OR @fOrganization <> @OrganizationId OR @fKind <> @LinkKindCode
                THROW 63560, N'Host link refused: this link ID exists with another host, organization or kind.', 1;
            SET @disposition = N'ExactReplay';
        END
        ELSE
        BEGIN
            IF EXISTS (SELECT 1 FROM Ace.HostOrganizationLink AS l WITH (UPDLOCK, HOLDLOCK)
                       CROSS APPLY (SELECT TOP (1) s.StatusCode FROM Ace.HostOrganizationLinkState AS s WITH (UPDLOCK, HOLDLOCK)
                                    WHERE s.HostOrganizationLinkId = l.HostOrganizationLinkId ORDER BY s.EffectiveFromUtc DESC) AS cs
                       WHERE l.HostId = @HostId AND l.OrganizationId = @OrganizationId AND cs.StatusCode <> 'Retired')
                THROW 63561, N'Host link refused: the host already has a link to that organization that is not Retired.', 1;
            INSERT INTO ATAPUtilities.Philote (PhiloteId, AdditionalIdsStub) VALUES (@HostOrganizationLinkId, NULL);
            INSERT INTO Ace.OrganizationFactProvenance (OwnerUserId, OwnerOrganizationId, CreatedByUserId, PhiloteId, PrincipalId, SourceReference, OccurredAtUtc, RecordedAtUtc, OriginKind)
            VALUES (NULL, @OrganizationId, @CreatedByUserId, @HostOrganizationLinkId, @principal, @SourceReference, @now, @now, 'Manual');
            INSERT INTO Ace.HostOrganizationLink (OwnerUserId, OwnerOrganizationId, CreatedByUserId, HostOrganizationLinkId, HostId, OrganizationId, LinkKindCode, ValidFromUtc, ValidToUtc, CreatedAtUtc)
            VALUES (NULL, @OrganizationId, @CreatedByUserId, @HostOrganizationLinkId, @HostId, @OrganizationId, @LinkKindCode, @ValidFromUtc, @ValidToUtc, @now);
            INSERT INTO Ace.HostOrganizationLinkState (OwnerUserId, OwnerOrganizationId, CreatedByUserId, HostOrganizationLinkStateId, HostOrganizationLinkId, StatusCode, EffectiveFromUtc, RecordedAtUtc)
            VALUES (NULL, @OrganizationId, @CreatedByUserId, NEWID(), @HostOrganizationLinkId, @StatusCode, @now, @now);
            SET @disposition = N'Created';
        END;
    COMMIT TRANSACTION;
    SELECT @disposition AS Disposition, @HostOrganizationLinkId AS HostOrganizationLinkId;
END;
GO

/* Appends a host link's next status (item 5: dated, append-only). @EffectiveFromUtc NULL means now; a given value must
   not be in the past (63557) and must be after the link's latest state (63556). Allowed: Planned -> Active or Retired,
   Active -> Retired (63555 otherwise). Retired is terminal. The same status again is Unchanged. */
CREATE PROCEDURE [Ace].[SetHostOrganizationLinkStatus]
    @HostOrganizationLinkId uniqueidentifier, @StatusCode varchar(16), @EffectiveFromUtc datetime2(7) = NULL,
    @RecordedByUserId uniqueidentifier
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;
    DECLARE @now datetime2(7) = SYSUTCDATETIME();
    IF @HostOrganizationLinkId IS NULL OR @RecordedByUserId IS NULL OR @StatusCode IS NULL
       OR NOT EXISTS (SELECT 1 FROM Ace.OrganizationLinkStatus WHERE StatusCode = @StatusCode)
        THROW 63449, N'Host link refused: missing or invalid value.', 1;
    IF @EffectiveFromUtc IS NULL SET @EffectiveFromUtc = @now;
    ELSE IF @EffectiveFromUtc < @now THROW 63557, N'Link status refused: the time is in the past.', 1;
    BEGIN TRANSACTION;
        DECLARE @organization uniqueidentifier;
        SELECT @organization = OrganizationId FROM Ace.HostOrganizationLink WITH (UPDLOCK, HOLDLOCK) WHERE HostOrganizationLinkId = @HostOrganizationLinkId;
        IF @organization IS NULL THROW 63449, N'Unknown host link.', 1;
        DECLARE @latestCode varchar(16), @latestFrom datetime2(7);
        SELECT TOP (1) @latestCode = StatusCode, @latestFrom = EffectiveFromUtc
        FROM Ace.HostOrganizationLinkState WITH (UPDLOCK, HOLDLOCK) WHERE HostOrganizationLinkId = @HostOrganizationLinkId ORDER BY EffectiveFromUtc DESC;
        IF @latestCode = @StatusCode
        BEGIN
            COMMIT TRANSACTION;
            SELECT N'Unchanged' AS Disposition, @latestCode AS StatusCode, @latestFrom AS EffectiveFromUtc;
            RETURN;
        END;
        /* ISNULL (draft 5, F3): a missing latest state must give FALSE, not UNKNOWN. */
        IF NOT ((ISNULL(@latestCode, '') = 'Planned' AND @StatusCode IN ('Active', 'Retired'))
             OR (ISNULL(@latestCode, '') = 'Active' AND @StatusCode = 'Retired'))
            THROW 63555, N'Link status refused: that transition is not allowed.', 1;
        IF @EffectiveFromUtc <= @latestFrom
            THROW 63556, N'Link status refused: the effective time must be after the latest recorded change.', 1;
        INSERT INTO Ace.HostOrganizationLinkState (OwnerUserId, OwnerOrganizationId, CreatedByUserId, HostOrganizationLinkStateId, HostOrganizationLinkId, StatusCode, EffectiveFromUtc, RecordedAtUtc)
        VALUES (NULL, @organization, @RecordedByUserId, NEWID(), @HostOrganizationLinkId, @StatusCode, @EffectiveFromUtc, @now);
    COMMIT TRANSACTION;
    SELECT N'Recorded' AS Disposition, @StatusCode AS StatusCode, @EffectiveFromUtc AS EffectiveFromUtc;
END;
GO

/* ---------- B3: phase 1 registration (pending, no person) ----------
   One row per installation, keyed by the Installer-minted DeviceInstallationId and bound to the installation key, an
   ECDSA P-256 public key (SubjectPublicKeyInfo DER, exactly 91 bytes, uncompressed point). It is pre-tenant, so it carries
   no owner columns (a deliberate exception to the Ace owner-column convention). EnrolledAtUtc is set at enrolment. */
CREATE TABLE [Ace].[DeviceRegistration]
(
    [DeviceInstallationId] uniqueidentifier NOT NULL,
    [DevicePublicKeySpki] varbinary(91) NOT NULL,
    [DevicePublicKeySha256] AS CAST(HASHBYTES('SHA2_256', [DevicePublicKeySpki]) AS binary(32)) PERSISTED,
    [TierCode] varchar(16) COLLATE Latin1_General_100_BIN2 NOT NULL,
    /* G6: the tier name stamped on the device; a license must name exactly this name (63581). */
    [TierName] nvarchar(64) COLLATE Latin1_General_100_BIN2 NOT NULL,
    /* G8: the Windows service name of the tier on the device; enrolment uses it for the host service. */
    [InstanceName] nvarchar(128) NOT NULL,
    /* G10: the install-time version, as the device reported it before it could authenticate. */
    [AceOutpostVersionText] nvarchar(64) NOT NULL,
    /* V-7 (installer-upgrader N-01): HMAC-SHA256 of the claim code, keyed with the tier's pepper
       (AceCommander.<Tier>.ClaimCodePepper). AceCommander computes it; the database never sees the code or the pepper. */
    [ClaimCodeHmac] binary(32) NOT NULL,
    [RegisteredAtUtc] datetime2(7) NOT NULL,
    [ExpiresAtUtc] datetime2(7) NOT NULL,
    [EnrolledAtUtc] datetime2(7) NULL,
    CONSTRAINT [PK_Ace_DeviceRegistration] PRIMARY KEY ([DeviceInstallationId]),
    CONSTRAINT [CK_Ace_DeviceRegistration_TierName] CHECK (LEN([TierName]) > 0 AND [TierName] = LTRIM(RTRIM([TierName]))),
    CONSTRAINT [CK_Ace_DeviceRegistration_InstanceName] CHECK (LEN([InstanceName]) > 0 AND [InstanceName] = LTRIM(RTRIM([InstanceName]))),
    CONSTRAINT [FK_Ace_DeviceRegistration_Tier] FOREIGN KEY ([TierCode]) REFERENCES [Ace].[DeploymentTier] ([TierCode]),
    CONSTRAINT [UQ_Ace_DeviceRegistration_Key] UNIQUE ([DevicePublicKeySha256]),
    CONSTRAINT [CK_Ace_DeviceRegistration_Id] CHECK ([DeviceInstallationId] <> '00000000-0000-0000-0000-000000000000'),
    CONSTRAINT [CK_Ace_DeviceRegistration_KeyP256] CHECK (DATALENGTH([DevicePublicKeySpki]) = 91
        AND SUBSTRING([DevicePublicKeySpki], 1, 27) = 0x3059301306072A8648CE3D020106082A8648CE3D03010703420004),
    CONSTRAINT [CK_Ace_DeviceRegistration_Version] CHECK (LEN([AceOutpostVersionText]) > 0 AND [AceOutpostVersionText] = LTRIM(RTRIM([AceOutpostVersionText]))),
    CONSTRAINT [CK_Ace_DeviceRegistration_Times] CHECK ([ExpiresAtUtc] > [RegisteredAtUtc] AND ([EnrolledAtUtc] IS NULL OR [EnrolledAtUtc] >= [RegisteredAtUtc]))
);
/* A claim code identifies one pending registration. */
CREATE UNIQUE INDEX [UX_Ace_DeviceRegistration_ClaimCode] ON [Ace].[DeviceRegistration] ([ClaimCodeHmac]) WHERE [EnrolledAtUtc] IS NULL;

/* G3: who claimed a pending registration, for which organization and host, when, and with which claim code. One claim
   per registration; a claim is never changed (UPDATE refused). Only Ace.PurgeExpiredDeviceRegistrations deletes, together
   with an expired, never-enrolled registration. Pre-tenant like DeviceRegistration, so no owner columns. */
CREATE TABLE [Ace].[DeviceRegistrationClaim]
(
    [DeviceInstallationId] uniqueidentifier NOT NULL,
    [ClaimCodeHmac] binary(32) NOT NULL,
    [OrganizationId] uniqueidentifier NOT NULL,
    [HostId] uniqueidentifier NOT NULL,
    [ClaimedByUserId] uniqueidentifier NOT NULL,
    [ClaimedAtUtc] datetime2(7) NOT NULL,
    CONSTRAINT [PK_Ace_DeviceRegistrationClaim] PRIMARY KEY ([DeviceInstallationId]),
    CONSTRAINT [FK_Ace_DeviceRegistrationClaim_Registration] FOREIGN KEY ([DeviceInstallationId]) REFERENCES [Ace].[DeviceRegistration] ([DeviceInstallationId]),
    CONSTRAINT [FK_Ace_DeviceRegistrationClaim_Organization] FOREIGN KEY ([OrganizationId]) REFERENCES [Ace].[Organization] ([OrganizationId]),
    CONSTRAINT [FK_Ace_DeviceRegistrationClaim_Host] FOREIGN KEY ([HostId]) REFERENCES [Ace].[Host] ([HostId]),
    CONSTRAINT [FK_Ace_DeviceRegistrationClaim_ClaimedBy] FOREIGN KEY ([ClaimedByUserId]) REFERENCES [Ace].[User] ([UserId])
);
GO
CREATE TRIGGER [Ace].[TR_DeviceRegistrationClaim_NoUpdate] ON [Ace].[DeviceRegistrationClaim]
AFTER UPDATE AS
BEGIN
    SET NOCOUNT ON;
    IF EXISTS (SELECT 1 FROM deleted) THROW 63584, N'A device registration claim is never changed.', 1;
END;
GO

/* ---------- One state row, strictly after the latest (G3) ----------
   C2 option A: exactly one actor, a person (@RecordedByUserId) or a device's certificate (@RecordedByCertificateSha256). */
CREATE PROCEDURE [Ace].[AppendDeviceInstallationState]
    @DeviceInstallationId uniqueidentifier, @ToStatusCode varchar(16), @RecordedByUserId uniqueidentifier,
    @RecordedByCertificateSha256 binary(32) = NULL
AS
BEGIN
    SET NOCOUNT ON;
    IF @@TRANCOUNT = 0 THROW 63531, N'AppendDeviceInstallationState must run inside the caller''s transaction.', 1;
    IF (@RecordedByUserId IS NULL AND @RecordedByCertificateSha256 IS NULL) OR (@RecordedByUserId IS NOT NULL AND @RecordedByCertificateSha256 IS NOT NULL)
        THROW 63449, N'Status change refused: missing or invalid value.', 1;
    DECLARE @latest datetime2(7) = (SELECT MAX(EffectiveAtUtc) FROM Ace.DeviceInstallationState WITH (UPDLOCK, HOLDLOCK) WHERE DeviceInstallationId = @DeviceInstallationId);
    DECLARE @at datetime2(7) = SYSUTCDATETIME();
    IF @latest IS NOT NULL AND @at <= @latest SET @at = DATEADD(NANOSECOND, 100, @latest);
    INSERT INTO Ace.DeviceInstallationState (DeviceInstallationStateId, DeviceInstallationId, DeviceInstallationStatusCode, EffectiveAtUtc, RecordedByUserId, RecordedByCertificateSha256)
    VALUES (NEWID(), @DeviceInstallationId, @ToStatusCode, @at, @RecordedByUserId, @RecordedByCertificateSha256);
    /* C4 (Bill, 2026-11-30): a Replaced, Revoked or Retired installation's unexpired, unrevoked certificates are revoked
       in the same transaction (CessationOfOperation), so the revocation list shows them. Ingest then answers 63447 for a
       Replaced installation and 63448 otherwise (Ace.RaiseDeviceCallerRefusal). */
    IF @ToStatusCode IN ('Replaced', 'Revoked', 'Retired')
        INSERT INTO Ace.DeviceInstallationCertificateRevocation (CertificateSha256, RevokedAtUtc, ReasonCode, RevokedByUserId, RevokedByCertificateSha256)
        SELECT c.CertificateSha256, @at, 'CessationOfOperation', @RecordedByUserId, @RecordedByCertificateSha256
        FROM Ace.DeviceInstallationCertificate AS c WITH (UPDLOCK, HOLDLOCK)
        WHERE c.DeviceInstallationId = @DeviceInstallationId AND c.NotAfterUtc > @at
          AND NOT EXISTS (SELECT 1 FROM Ace.DeviceInstallationCertificateRevocation AS r WITH (UPDLOCK, HOLDLOCK)
                          WHERE r.CertificateSha256 = c.CertificateSha256);
END;
GO

/* R-V6-1: an administrator's status change. Replaced is set only by ConfirmDeviceLicense's replacement step, and
   Enrolled -> Active and Reactivating -> Active only when Core confirms its license (63534). C1: a Lost installation is
   set back to Reactivating. Moved here from V00036 by the rebaseline. */
CREATE PROCEDURE [Ace].[SetDeviceInstallationStatus]
    @DeviceInstallationId uniqueidentifier, @DeviceInstallationStatusCode varchar(16), @RecordedByUserId uniqueidentifier
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;
    IF @DeviceInstallationId IS NULL OR @DeviceInstallationStatusCode IS NULL OR @RecordedByUserId IS NULL
       OR NOT EXISTS (SELECT 1 FROM Ace.DeviceInstallationStatus WHERE DeviceInstallationStatusCode = @DeviceInstallationStatusCode)
        THROW 63449, N'Status change refused: missing or invalid value.', 1;
    IF @DeviceInstallationStatusCode = 'Replaced'
        THROW 63533, N'Status change refused: Replaced is set only when a confirmed license activates the replacement.', 1;
    BEGIN TRANSACTION;
        IF NOT EXISTS (SELECT 1 FROM Ace.DeviceInstallation WITH (UPDLOCK, HOLDLOCK) WHERE DeviceInstallationId = @DeviceInstallationId)
            THROW 63449, N'Unknown device installation.', 1;
        DECLARE @current varchar(16) = (SELECT TOP (1) DeviceInstallationStatusCode FROM Ace.DeviceInstallationState
                                        WHERE DeviceInstallationId = @DeviceInstallationId ORDER BY EffectiveAtUtc DESC);
        IF @current = @DeviceInstallationStatusCode
        BEGIN
            COMMIT TRANSACTION;
            SELECT N'Unchanged' AS Disposition, @current AS DeviceInstallationStatusCode;
            RETURN;
        END;
        IF @current IN ('Enrolled', 'Reactivating') AND @DeviceInstallationStatusCode = 'Active'
            THROW 63534, N'Status change refused: an Enrolled or Reactivating installation becomes Active only when Core confirms its license.', 1;
        IF NOT EXISTS (SELECT 1 FROM Ace.DeviceInstallationTransition WHERE FromStatusCode = @current AND ToStatusCode = @DeviceInstallationStatusCode)
            THROW 63532, N'Status change refused: that transition is not allowed.', 1;
        EXEC Ace.AppendDeviceInstallationState @DeviceInstallationId, @DeviceInstallationStatusCode, @RecordedByUserId;
    COMMIT TRANSACTION;
    SELECT N'Changed' AS Disposition, @DeviceInstallationStatusCode AS DeviceInstallationStatusCode;
END;
GO

/* B3, phase 1: called by AceCommander's enrolment endpoint after it has verified the installation's signature (made
   with this key) over an AceCommander nonce. No person is authenticated, so none is recorded. Times are server UTC
   (G7). Pending registrations expire after 7 days (K1). A repeat with the same key, tier, tier name and instance name:
   ExactReplay; with a new claim code before the claim: ClaimCodeRenewed (and the expiry restarts); after the claim:
   AlreadyClaimed (nothing changes); after enrolment: AlreadyEnrolled. G6/G8: the device sends its tier name and its
   tier's Windows service name. G10: @AceOutpostVersionText is the install-time version from an unauthenticated message;
   it becomes the installation's first version at enrolment, and later versions come by RecordDeviceInstallationVersion. */
CREATE PROCEDURE [Ace].[RegisterPendingDevice]
    @DeviceInstallationId uniqueidentifier, @DevicePublicKeySpki varbinary(max), @TierCode varchar(16),
    @TierName nvarchar(64), @InstanceName nvarchar(128), @AceOutpostVersionText nvarchar(64), @ClaimCodeHmac binary(32)
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;
    IF @DeviceInstallationId IS NULL OR @DeviceInstallationId = '00000000-0000-0000-0000-000000000000'
       OR @DevicePublicKeySpki IS NULL OR @ClaimCodeHmac IS NULL OR @TierCode IS NULL
       OR NOT EXISTS (SELECT 1 FROM Ace.DeploymentTier WHERE TierCode = @TierCode)
       OR @TierName IS NULL OR LEN(@TierName) = 0 OR @TierName <> LTRIM(RTRIM(@TierName))
       OR @InstanceName IS NULL OR LEN(@InstanceName) = 0 OR @InstanceName <> LTRIM(RTRIM(@InstanceName))
       OR @AceOutpostVersionText IS NULL OR LEN(@AceOutpostVersionText) = 0 OR @AceOutpostVersionText <> LTRIM(RTRIM(@AceOutpostVersionText))
        THROW 63449, N'Device registration refused: missing or invalid value.', 1;
    IF DATALENGTH(@DevicePublicKeySpki) <> 91 OR SUBSTRING(@DevicePublicKeySpki, 1, 27) <> 0x3059301306072A8648CE3D020106082A8648CE3D03010703420004
        THROW 63540, N'Device registration refused: the key is not an ECDSA P-256 SubjectPublicKeyInfo.', 1;
    DECLARE @now datetime2(7) = SYSUTCDATETIME();
    DECLARE @keyHash binary(32) = CAST(HASHBYTES('SHA2_256', @DevicePublicKeySpki) AS binary(32));
    DECLARE @disposition nvarchar(20);
    BEGIN TRANSACTION;
        DECLARE @found bit = 0, @rKey binary(32), @rTier varchar(16), @rTierName nvarchar(64), @rInstance nvarchar(128),
                @rClaim binary(32), @rEnrolled datetime2(7);
        SELECT @found = 1, @rKey = DevicePublicKeySha256, @rTier = TierCode, @rTierName = TierName, @rInstance = InstanceName,
               @rClaim = ClaimCodeHmac, @rEnrolled = EnrolledAtUtc
        FROM Ace.DeviceRegistration WITH (UPDLOCK, HOLDLOCK) WHERE DeviceInstallationId = @DeviceInstallationId;
        IF @found = 1
        BEGIN
            IF @rKey <> @keyHash THROW 63541, N'Device registration refused: this installation is registered with another key.', 1;
            IF @rTier <> @TierCode OR @rTierName <> @TierName COLLATE Latin1_General_100_BIN2 OR @rInstance <> @InstanceName COLLATE Latin1_General_100_BIN2
                THROW 63542, N'Device registration refused: this installation is registered for another tier, tier name or instance name.', 1;
            IF @rEnrolled IS NOT NULL SET @disposition = N'AlreadyEnrolled';
            ELSE IF EXISTS (SELECT 1 FROM Ace.DeviceRegistrationClaim WHERE DeviceInstallationId = @DeviceInstallationId) SET @disposition = N'AlreadyClaimed';
            ELSE IF @rClaim = @ClaimCodeHmac SET @disposition = N'ExactReplay';
            ELSE
            BEGIN
                UPDATE Ace.DeviceRegistration SET ClaimCodeHmac = @ClaimCodeHmac, ExpiresAtUtc = DATEADD(DAY, 7, @now)
                WHERE DeviceInstallationId = @DeviceInstallationId;
                SET @disposition = N'ClaimCodeRenewed';
            END;
        END
        ELSE
        BEGIN
            IF EXISTS (SELECT 1 FROM Ace.DeviceRegistration WITH (UPDLOCK, HOLDLOCK) WHERE DevicePublicKeySha256 = @keyHash)
                THROW 63544, N'Device registration refused: this key is registered to another installation.', 1;
            INSERT INTO Ace.DeviceRegistration (DeviceInstallationId, DevicePublicKeySpki, TierCode, TierName, InstanceName, AceOutpostVersionText, ClaimCodeHmac, RegisteredAtUtc, ExpiresAtUtc, EnrolledAtUtc)
            VALUES (@DeviceInstallationId, @DevicePublicKeySpki, @TierCode, @TierName, @InstanceName, @AceOutpostVersionText, @ClaimCodeHmac, @now, DATEADD(DAY, 7, @now), NULL);
            SET @disposition = N'Registered';
        END;
    COMMIT TRANSACTION;
    SELECT @disposition AS Disposition, r.DeviceInstallationId, r.DevicePublicKeySha256, r.TierCode, r.TierName, r.InstanceName,
           r.RegisteredAtUtc, r.ExpiresAtUtc, r.EnrolledAtUtc
    FROM Ace.DeviceRegistration AS r WHERE r.DeviceInstallationId = @DeviceInstallationId;
END;
GO

/* G3, the claim: a person claims a pending registration for an organization and a host by its claim code. Called by
   AceCommander's claim page, which rate-limits attempts (N-01; the database cannot). Refusals: no pending registration
   has that code (63576); it is already claimed for another organization or host (63577); it has expired (63578); the
   host's link to the organization is not Active (63521). V-3 (installer-upgrader N-01, draft 12): the registered tier
   name must be exactly the name of one of the organization's tiers at the registered level (63585), and that tier must
   not be Retired (63591, T2); enrolment checks both again. The same claim again is an ExactReplay. A claim is single-use:
   one claim per registration, never changed (TR_DeviceRegistrationClaim_NoUpdate). Organization and host creation from a
   template is not here: it waits for D25 and D26 (V00039). Pending, Claimed and Expired stay derived, not status codes:
   see Ace.FindPendingDeviceByClaimCode. */
CREATE PROCEDURE [Ace].[ClaimPendingDevice]
    @ClaimCodeHmac binary(32), @OrganizationId uniqueidentifier, @HostId uniqueidentifier, @ClaimedByUserId uniqueidentifier
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;
    IF @ClaimCodeHmac IS NULL OR @OrganizationId IS NULL OR @HostId IS NULL OR @ClaimedByUserId IS NULL
       OR NOT EXISTS (SELECT 1 FROM Ace.[User] WHERE UserId = @ClaimedByUserId)
       OR NOT EXISTS (SELECT 1 FROM Ace.Organization WHERE OrganizationId = @OrganizationId)
       OR NOT EXISTS (SELECT 1 FROM Ace.Host WHERE HostId = @HostId)
        THROW 63449, N'Claim refused: missing or invalid value.', 1;
    DECLARE @now datetime2(7) = SYSUTCDATETIME();
    DECLARE @disposition nvarchar(16), @id uniqueidentifier, @registrationExpires datetime2(7), @rTier varchar(16), @rTierName nvarchar(64);
    BEGIN TRANSACTION;
        SELECT @id = DeviceInstallationId, @registrationExpires = ExpiresAtUtc, @rTier = TierCode, @rTierName = TierName
        FROM Ace.DeviceRegistration WITH (UPDLOCK, HOLDLOCK) WHERE ClaimCodeHmac = @ClaimCodeHmac AND EnrolledAtUtc IS NULL;
        IF @id IS NULL THROW 63576, N'Claim refused: no pending registration has this claim code.', 1;
        DECLARE @cOrganization uniqueidentifier, @cHost uniqueidentifier;
        SELECT @cOrganization = OrganizationId, @cHost = HostId
        FROM Ace.DeviceRegistrationClaim WITH (UPDLOCK, HOLDLOCK) WHERE DeviceInstallationId = @id;
        IF @cOrganization IS NOT NULL
        BEGIN
            IF @cOrganization <> @OrganizationId OR @cHost <> @HostId
                THROW 63577, N'Claim refused: the registration is already claimed for another organization or host.', 1;
            SET @disposition = N'ExactReplay';
        END
        ELSE
        BEGIN
            IF @registrationExpires <= @now THROW 63578, N'Claim refused: the pending registration has expired.', 1;
            IF NOT EXISTS (SELECT 1 FROM Ace.ActiveHostOrganizationLink(@HostId, @now) WHERE OrganizationId = @OrganizationId)
                THROW 63521, N'Claim refused: the host''s link to the organization is not Active.', 1;
            DECLARE @claimTier uniqueidentifier = (SELECT OrganizationTierId FROM Ace.OrganizationTier
                                                   WHERE OrganizationId = @OrganizationId AND TierCode = @rTier
                                                     AND TierName = @rTierName COLLATE Latin1_General_100_BIN2);
            IF @claimTier IS NULL
                THROW 63585, N'Claim refused: the organization has no tier with the registered tier name at the registered level.', 1;
            IF EXISTS (SELECT 1 FROM Ace.OrganizationTierRetirement WHERE OrganizationTierId = @claimTier)
                THROW 63591, N'Tier refused: the organization''s tier is retired.', 1;
            INSERT INTO Ace.DeviceRegistrationClaim (DeviceInstallationId, ClaimCodeHmac, OrganizationId, HostId, ClaimedByUserId, ClaimedAtUtc)
            VALUES (@id, @ClaimCodeHmac, @OrganizationId, @HostId, @ClaimedByUserId, @now);
            SET @disposition = N'Claimed';
        END;
    COMMIT TRANSACTION;
    SELECT @disposition AS Disposition, r.DeviceInstallationId, r.TierCode, r.TierName, r.InstanceName, r.AceOutpostVersionText,
           r.ExpiresAtUtc, c.OrganizationId, c.HostId, c.ClaimedByUserId, c.ClaimedAtUtc
    FROM Ace.DeviceRegistration AS r JOIN Ace.DeviceRegistrationClaim AS c ON c.DeviceInstallationId = r.DeviceInstallationId
    WHERE r.DeviceInstallationId = @id;
END;
GO

/* G3, the claim-code lookup for the claim page: the not-yet-enrolled registration with this code, and its derived state.
   Mapping (documented, not status codes): Pending = registered, not claimed, not expired; Claimed = claimed, not
   enrolled, not expired; Expired = not enrolled and past ExpiresAtUtc; once enrolled the installation's own status
   applies (Enrolled, Active, ...). No row means no pending registration has that code. */
CREATE PROCEDURE [Ace].[FindPendingDeviceByClaimCode]
    @ClaimCodeHmac binary(32)
AS
BEGIN
    SET NOCOUNT ON;
    IF @ClaimCodeHmac IS NULL THROW 63449, N'Claim lookup refused: missing value.', 1;
    SELECT r.DeviceInstallationId, r.TierCode, r.TierName, r.InstanceName, r.AceOutpostVersionText, r.RegisteredAtUtc, r.ExpiresAtUtc,
           CASE WHEN r.ExpiresAtUtc <= SYSUTCDATETIME() THEN 'Expired' WHEN c.DeviceInstallationId IS NOT NULL THEN 'Claimed' ELSE 'Pending' END AS RegistrationState,
           c.OrganizationId, c.HostId, c.ClaimedByUserId, c.ClaimedAtUtc
    FROM Ace.DeviceRegistration AS r
    LEFT JOIN Ace.DeviceRegistrationClaim AS c ON c.DeviceInstallationId = r.DeviceInstallationId
    WHERE r.ClaimCodeHmac = @ClaimCodeHmac AND r.EnrolledAtUtc IS NULL;
END;
GO

/* V-5 (installer-upgrader N-01): a registration's state, read by the enrolment listener after it has verified the
   device's N-01 signature. RegistrationState: Pending (not claimed, not expired), Claimed (claimed, not enrolled, not
   expired), Expired (not enrolled and past ExpiresAtUtc; Core re-registers), or Enrolled (approved; the installation's
   own status follows). No row means the installation is not registered. */
CREATE PROCEDURE [Ace].[GetDeviceRegistrationStatus]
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
            WHERE s.DeviceInstallationId = r.DeviceInstallationId ORDER BY s.EffectiveAtUtc DESC) AS DeviceInstallationStatusCode
    FROM Ace.DeviceRegistration AS r
    LEFT JOIN Ace.DeviceRegistrationClaim AS c ON c.DeviceInstallationId = r.DeviceInstallationId
    WHERE r.DeviceInstallationId = @DeviceInstallationId;
END;
GO

/* ---------- V-3 (commander-ingest): single-use pre-certificate nonces ----------
   Agreed 2026-12-01 with installer-upgrader and commander-ingest (N-01 section 2).
   AceCommander makes a 32-byte nonce, stores only its SHA-256 here (RecordDeviceNonce, 5 minutes), and consumes it when
   the signed request arrives (ConsumeDeviceNonce). A nonce works once, on any AceCommander instance, across restarts.
   Pre-tenant like DeviceRegistration, so no owner columns. Expired rows are removed as new nonces are recorded. */
CREATE TABLE [Ace].[DeviceNonce]
(
    [NonceSha256] binary(32) NOT NULL,
    [IssuedAtUtc] datetime2(7) NOT NULL,
    [ExpiresAtUtc] datetime2(7) NOT NULL,
    CONSTRAINT [PK_Ace_DeviceNonce] PRIMARY KEY ([NonceSha256]),
    CONSTRAINT [CK_Ace_DeviceNonce_Times] CHECK ([ExpiresAtUtc] > [IssuedAtUtc])
);
CREATE INDEX [IX_Ace_DeviceNonce_Expires] ON [Ace].[DeviceNonce] ([ExpiresAtUtc]);
GO

CREATE PROCEDURE [Ace].[RecordDeviceNonce]
    @NonceSha256 binary(32)
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;
    IF @NonceSha256 IS NULL THROW 63449, N'Nonce record refused: missing or invalid value.', 1;
    DECLARE @now datetime2(7) = SYSUTCDATETIME();
    BEGIN TRANSACTION;
        DELETE TOP (1000) FROM Ace.DeviceNonce WHERE ExpiresAtUtc <= @now;
        IF EXISTS (SELECT 1 FROM Ace.DeviceNonce WITH (UPDLOCK, HOLDLOCK) WHERE NonceSha256 = @NonceSha256)
            THROW 63449, N'Nonce record refused: missing or invalid value.', 1;
        INSERT INTO Ace.DeviceNonce (NonceSha256, IssuedAtUtc, ExpiresAtUtc) VALUES (@NonceSha256, @now, DATEADD(MINUTE, 5, @now));
    COMMIT TRANSACTION;
    SELECT DATEADD(MINUTE, 5, @now) AS ExpiresAtUtc;
END;
GO

/* Consumes a nonce: it must be recorded, unexpired and unused (63590, the API's NonceInvalid). */
CREATE PROCEDURE [Ace].[ConsumeDeviceNonce]
    @NonceSha256 binary(32)
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;
    IF @NonceSha256 IS NULL THROW 63449, N'Nonce record refused: missing or invalid value.', 1;
    DECLARE @gone TABLE (NonceSha256 binary(32) NOT NULL);
    DELETE FROM Ace.DeviceNonce OUTPUT deleted.NonceSha256 INTO @gone
    WHERE NonceSha256 = @NonceSha256 AND ExpiresAtUtc > SYSUTCDATETIME();
    IF NOT EXISTS (SELECT 1 FROM @gone) THROW 63590, N'Nonce refused: it is unknown, expired or already used.', 1;
    SELECT N'Consumed' AS Disposition;
END;
GO

/* G20 item 4: removes registrations that were never enrolled and expired before @ExpiredBeforeUtc, with their claims, so
   their key and claim-code slots are freed. Run by AceCommander on a schedule. @ExpiredBeforeUtc may not be in the future. */
CREATE PROCEDURE [Ace].[PurgeExpiredDeviceRegistrations]
    @ExpiredBeforeUtc datetime2(7)
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;
    IF @ExpiredBeforeUtc IS NULL OR @ExpiredBeforeUtc > SYSUTCDATETIME()
        THROW 63449, N'Registration purge refused: missing or future cut-off.', 1;
    DECLARE @gone TABLE (DeviceInstallationId uniqueidentifier NOT NULL PRIMARY KEY);
    BEGIN TRANSACTION;
        INSERT INTO @gone (DeviceInstallationId)
        SELECT DeviceInstallationId FROM Ace.DeviceRegistration WITH (UPDLOCK, HOLDLOCK)
        WHERE EnrolledAtUtc IS NULL AND ExpiresAtUtc < @ExpiredBeforeUtc;
        DELETE c FROM Ace.DeviceRegistrationClaim AS c JOIN @gone AS g ON g.DeviceInstallationId = c.DeviceInstallationId;
        DELETE r FROM Ace.DeviceRegistration AS r JOIN @gone AS g ON g.DeviceInstallationId = r.DeviceInstallationId;
    COMMIT TRANSACTION;
    SELECT COUNT(*) AS RegistrationsPurged FROM @gone;
END;
GO

/* ---------- O1 C / item 5: the organizations an installation serves ----------
   A link row (immutable) and its dated, append-only state history (Active or Retired). The link is Active at @At when
   ValidFromUtc <= @At and its latest state with EffectiveFromUtc <= @At is Active. Retired is terminal; linking the same
   organization again creates a new link row. Enrolment creates the owning organization's link. */
CREATE TABLE [Ace].[DeviceInstallationOrganizationLink]
(
    [OwnerUserId] uniqueidentifier NULL,
    [OwnerOrganizationId] uniqueidentifier NULL,
    [CreatedByUserId] uniqueidentifier NOT NULL,
    [DeviceInstallationOrganizationLinkId] uniqueidentifier NOT NULL,
    [DeviceInstallationId] uniqueidentifier NOT NULL,
    [OrganizationId] uniqueidentifier NOT NULL,
    [ValidFromUtc] datetime2(7) NOT NULL,
    [CreatedAtUtc] datetime2(7) NOT NULL,
    CONSTRAINT [PK_Ace_DeviceInstallationOrganizationLink] PRIMARY KEY ([DeviceInstallationOrganizationLinkId]),
    CONSTRAINT [FK_Ace_DeviceInstallationOrganizationLink_Installation] FOREIGN KEY ([DeviceInstallationId]) REFERENCES [Ace].[DeviceInstallation] ([DeviceInstallationId]),
    CONSTRAINT [FK_Ace_DeviceInstallationOrganizationLink_Organization] FOREIGN KEY ([OrganizationId]) REFERENCES [Ace].[Organization] ([OrganizationId]),
    CONSTRAINT [FK_Ace_DeviceInstallationOrganizationLink_OwnerUser] FOREIGN KEY ([OwnerUserId]) REFERENCES [Ace].[User] ([UserId]),
    CONSTRAINT [FK_Ace_DeviceInstallationOrganizationLink_OwnerOrganization] FOREIGN KEY ([OwnerOrganizationId]) REFERENCES [Ace].[Organization] ([OrganizationId]),
    CONSTRAINT [FK_Ace_DeviceInstallationOrganizationLink_CreatedBy] FOREIGN KEY ([CreatedByUserId]) REFERENCES [Ace].[User] ([UserId]),
    CONSTRAINT [CK_Ace_DeviceInstallationOrganizationLink_Owner] CHECK ([OwnerUserId] IS NULL AND [OwnerOrganizationId] = [OrganizationId]),
    CONSTRAINT [CK_Ace_DeviceInstallationOrganizationLink_Id] CHECK ([DeviceInstallationOrganizationLinkId] <> '00000000-0000-0000-0000-000000000000')
);
CREATE INDEX [IX_Ace_DeviceInstallationOrganizationLink_Pair] ON [Ace].[DeviceInstallationOrganizationLink] ([DeviceInstallationId], [OrganizationId]);

CREATE TABLE [Ace].[DeviceInstallationOrganizationLinkState]
(
    [OwnerUserId] uniqueidentifier NULL,
    [OwnerOrganizationId] uniqueidentifier NULL,
    [CreatedByUserId] uniqueidentifier NOT NULL,
    [DeviceInstallationOrganizationLinkStateId] uniqueidentifier NOT NULL,
    [DeviceInstallationOrganizationLinkId] uniqueidentifier NOT NULL,
    [StatusCode] varchar(16) COLLATE Latin1_General_100_BIN2 NOT NULL,
    [EffectiveFromUtc] datetime2(7) NOT NULL,
    [RecordedAtUtc] datetime2(7) NOT NULL,
    CONSTRAINT [PK_Ace_DeviceInstallationOrganizationLinkState] PRIMARY KEY ([DeviceInstallationOrganizationLinkStateId]),
    CONSTRAINT [FK_Ace_DeviceInstallationOrganizationLinkState_Link] FOREIGN KEY ([DeviceInstallationOrganizationLinkId]) REFERENCES [Ace].[DeviceInstallationOrganizationLink] ([DeviceInstallationOrganizationLinkId]),
    CONSTRAINT [FK_Ace_DeviceInstallationOrganizationLinkState_Status] FOREIGN KEY ([StatusCode]) REFERENCES [Ace].[OrganizationLinkStatus] ([StatusCode]),
    CONSTRAINT [FK_Ace_DeviceInstallationOrganizationLinkState_OwnerUser] FOREIGN KEY ([OwnerUserId]) REFERENCES [Ace].[User] ([UserId]),
    CONSTRAINT [FK_Ace_DeviceInstallationOrganizationLinkState_OwnerOrganization] FOREIGN KEY ([OwnerOrganizationId]) REFERENCES [Ace].[Organization] ([OrganizationId]),
    CONSTRAINT [FK_Ace_DeviceInstallationOrganizationLinkState_CreatedBy] FOREIGN KEY ([CreatedByUserId]) REFERENCES [Ace].[User] ([UserId]),
    CONSTRAINT [UQ_Ace_DeviceInstallationOrganizationLinkState_Effective] UNIQUE ([DeviceInstallationOrganizationLinkId], [EffectiveFromUtc]),
    CONSTRAINT [CK_Ace_DeviceInstallationOrganizationLinkState_Owner] CHECK ([OwnerUserId] IS NULL AND [OwnerOrganizationId] IS NOT NULL),
    CONSTRAINT [CK_Ace_DeviceInstallationOrganizationLinkState_Status] CHECK ([StatusCode] IN ('Active', 'Retired'))
);
GO
CREATE TRIGGER [Ace].[TR_DeviceInstallationOrganizationLink_AppendOnly] ON [Ace].[DeviceInstallationOrganizationLink] AFTER UPDATE, DELETE
AS BEGIN SET NOCOUNT ON; IF EXISTS (SELECT 1 FROM deleted) THROW 63536, N'Installation-organization links and their states are append-only.', 1; END;
GO
CREATE TRIGGER [Ace].[TR_DeviceInstallationOrganizationLinkState_AppendOnly] ON [Ace].[DeviceInstallationOrganizationLinkState] AFTER UPDATE, DELETE
AS BEGIN SET NOCOUNT ON; IF EXISTS (SELECT 1 FROM deleted) THROW 63536, N'Installation-organization links and their states are append-only.', 1; END;
GO

/* The organizations the installation serves at @At. */
CREATE FUNCTION [Ace].[ActiveDeviceInstallationOrganization] (@DeviceInstallationId uniqueidentifier, @At datetime2(7))
RETURNS TABLE
AS RETURN
    SELECT l.DeviceInstallationOrganizationLinkId, l.DeviceInstallationId, l.OrganizationId, l.ValidFromUtc
    FROM Ace.DeviceInstallationOrganizationLink AS l
    CROSS APPLY (SELECT TOP (1) s.StatusCode FROM Ace.DeviceInstallationOrganizationLinkState AS s
                 WHERE s.DeviceInstallationOrganizationLinkId = l.DeviceInstallationOrganizationLinkId AND s.EffectiveFromUtc <= @At
                 ORDER BY s.EffectiveFromUtc DESC) AS cs
    WHERE l.DeviceInstallationId = @DeviceInstallationId AND l.ValidFromUtc <= @At AND cs.StatusCode = 'Active';
GO

/* Links an installation to another organization it serves (Active), or ends a link (Retired). Linking needs an
   Enrolled or Active installation (63562) and an Active host link for that organization now (63521). Item 4: the owning
   organization's link cannot be retired while the installation is Enrolled, Active or Lost (63539). Linking an
   organization already served, or retiring one that is not, is Unchanged. */
CREATE PROCEDURE [Ace].[SetDeviceInstallationOrganization]
    @DeviceInstallationId uniqueidentifier, @OrganizationId uniqueidentifier, @StatusCode varchar(16),
    @RecordedByUserId uniqueidentifier
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;
    DECLARE @now datetime2(7) = SYSUTCDATETIME();
    IF @DeviceInstallationId IS NULL OR @OrganizationId IS NULL OR @RecordedByUserId IS NULL
       OR @StatusCode IS NULL OR @StatusCode NOT IN ('Active', 'Retired')
       OR NOT EXISTS (SELECT 1 FROM Ace.Organization WHERE OrganizationId = @OrganizationId)
        THROW 63449, N'Installation link refused: missing or invalid value.', 1;
    DECLARE @disposition nvarchar(16);
    BEGIN TRANSACTION;
        DECLARE @found bit = 0, @hostId uniqueidentifier, @owner uniqueidentifier;
        SELECT @found = 1, @hostId = hs.HostId, @owner = di.OwnerOrganizationId
        FROM Ace.DeviceInstallation AS di WITH (UPDLOCK, HOLDLOCK)
        JOIN Ace.HostService AS hs ON hs.HostServiceId = di.HostServiceId
        WHERE di.DeviceInstallationId = @DeviceInstallationId;
        IF @found = 0 THROW 63449, N'Unknown device installation.', 1;
        DECLARE @current varchar(16) = (SELECT TOP (1) DeviceInstallationStatusCode FROM Ace.DeviceInstallationState
                                        WHERE DeviceInstallationId = @DeviceInstallationId ORDER BY EffectiveAtUtc DESC);
        /* The live link for this pair: the one whose latest state is Active (at most one, by this procedure). */
        DECLARE @linkId uniqueidentifier, @latestFrom datetime2(7);
        SELECT TOP (1) @linkId = l.DeviceInstallationOrganizationLinkId, @latestFrom = cs.EffectiveFromUtc
        FROM Ace.DeviceInstallationOrganizationLink AS l WITH (UPDLOCK, HOLDLOCK)
        CROSS APPLY (SELECT TOP (1) s.StatusCode, s.EffectiveFromUtc FROM Ace.DeviceInstallationOrganizationLinkState AS s WITH (UPDLOCK, HOLDLOCK)
                     WHERE s.DeviceInstallationOrganizationLinkId = l.DeviceInstallationOrganizationLinkId ORDER BY s.EffectiveFromUtc DESC) AS cs
        WHERE l.DeviceInstallationId = @DeviceInstallationId AND l.OrganizationId = @OrganizationId AND cs.StatusCode = 'Active';
        IF @StatusCode = 'Active'
        BEGIN
            IF @linkId IS NOT NULL SET @disposition = N'Unchanged';
            ELSE
            BEGIN
                IF ISNULL(@current, '') NOT IN ('Enrolled', 'Active', 'Reactivating')
                    THROW 63562, N'Installation link refused: the installation is replaced, lost, revoked or retired.', 1;
                IF NOT EXISTS (SELECT 1 FROM Ace.ActiveHostOrganizationLink(@hostId, @now) WHERE OrganizationId = @OrganizationId)
                    THROW 63521, N'Installation link refused: the host''s link to the organization is not Active.', 1;
                SET @linkId = NEWID();
                INSERT INTO Ace.DeviceInstallationOrganizationLink (OwnerUserId, OwnerOrganizationId, CreatedByUserId, DeviceInstallationOrganizationLinkId, DeviceInstallationId, OrganizationId, ValidFromUtc, CreatedAtUtc)
                VALUES (NULL, @OrganizationId, @RecordedByUserId, @linkId, @DeviceInstallationId, @OrganizationId, @now, @now);
                INSERT INTO Ace.DeviceInstallationOrganizationLinkState (OwnerUserId, OwnerOrganizationId, CreatedByUserId, DeviceInstallationOrganizationLinkStateId, DeviceInstallationOrganizationLinkId, StatusCode, EffectiveFromUtc, RecordedAtUtc)
                VALUES (NULL, @OrganizationId, @RecordedByUserId, NEWID(), @linkId, 'Active', @now, @now);
                SET @disposition = N'Linked';
            END;
        END
        ELSE
        BEGIN
            IF @linkId IS NULL SET @disposition = N'Unchanged';
            ELSE
            BEGIN
                IF @OrganizationId = @owner AND ISNULL(@current, '') IN ('Enrolled', 'Active', 'Lost', 'Reactivating')
                    THROW 63539, N'Installation link refused: the owning organization''s link cannot be retired while the installation is live.', 1;
                DECLARE @at datetime2(7) = CASE WHEN @now > @latestFrom THEN @now ELSE DATEADD(NANOSECOND, 100, @latestFrom) END;
                INSERT INTO Ace.DeviceInstallationOrganizationLinkState (OwnerUserId, OwnerOrganizationId, CreatedByUserId, DeviceInstallationOrganizationLinkStateId, DeviceInstallationOrganizationLinkId, StatusCode, EffectiveFromUtc, RecordedAtUtc)
                VALUES (NULL, @OrganizationId, @RecordedByUserId, NEWID(), @linkId, 'Retired', @at, @now);
                SET @disposition = N'Retired';
            END;
        END;
    COMMIT TRANSACTION;
    SELECT @disposition AS Disposition, @linkId AS DeviceInstallationOrganizationLinkId, @DeviceInstallationId AS DeviceInstallationId, @OrganizationId AS OrganizationId;
END;
GO

/* Enrolment when the claim is approved (phase 3 of the edge design; organization and host onboarding from templates is
   V00039, after D25 and D26). Called by AceCommander as SvcAceCommander with the approved installation key's SHA-256.
   G3: the registration must carry a claim for the same organization and host (63579). G8: the instance name is the
   one the device registered (DeviceRegistration.InstanceName), not a caller parameter. F4 with item 3: the procedure
   finds the host's AceOutpost service for the registration's tier or creates it, and returns its HostServiceId. The
   service's instance name must match, and an instance name used by another tier's service is refused (63543). The
   device certificate is issued right after this, at approval, before any license (G2; RecordDeviceCertificate).
   In one transaction: checks the pending registration and that the host's
   link to the owning organization is Active now; creates the host service on first install (no service account: D28 is
   withdrawn); creates the installation with the registration's tier and version,
   its first version row, its first state (Enrolled) and its link to the owning organization. It does NOT activate:
   Core's license confirmation does (ConfirmDeviceLicense). An exact replay changes nothing. */
CREATE PROCEDURE [Ace].[EnrolDeviceInstallation]
    @DeviceInstallationId uniqueidentifier, @DevicePublicKeySha256 binary(32), @HostId uniqueidentifier,
    @OwnerOrganizationId uniqueidentifier, @EnrolledByUserId uniqueidentifier
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;
    IF @DeviceInstallationId IS NULL OR @DeviceInstallationId = '00000000-0000-0000-0000-000000000000' OR @DevicePublicKeySha256 IS NULL
       OR @HostId IS NULL OR @OwnerOrganizationId IS NULL OR @EnrolledByUserId IS NULL
        THROW 63449, N'Device enrolment refused: missing or invalid value.', 1;
    DECLARE @now datetime2(7) = SYSUTCDATETIME();
    DECLARE @disposition nvarchar(16), @current varchar(16);
    BEGIN TRANSACTION;
        DECLARE @rFound bit = 0, @rKey binary(32), @rTier varchar(16), @rVersion nvarchar(64), @rExpires datetime2(7), @rEnrolled datetime2(7),
                @InstanceName nvarchar(128);
        SELECT @rFound = 1, @rKey = DevicePublicKeySha256, @rTier = TierCode, @rVersion = AceOutpostVersionText, @rExpires = ExpiresAtUtc, @rEnrolled = EnrolledAtUtc,
               @InstanceName = InstanceName
        FROM Ace.DeviceRegistration WITH (UPDLOCK, HOLDLOCK) WHERE DeviceInstallationId = @DeviceInstallationId;
        IF @rFound = 0 THROW 63546, N'Device enrolment refused: the installation has no pending registration.', 1;
        IF @rKey <> @DevicePublicKeySha256 THROW 63547, N'Device enrolment refused: the approved key is not the registered key.', 1;
        IF NOT EXISTS (SELECT 1 FROM Ace.DeviceRegistrationClaim WITH (UPDLOCK, HOLDLOCK)
                       WHERE DeviceInstallationId = @DeviceInstallationId AND OrganizationId = @OwnerOrganizationId AND HostId = @HostId)
            THROW 63579, N'Device enrolment refused: the registration has no claim for this organization and host.', 1;

        /* Item 3: the host's service for this tier. The key-range locks on UQ_Ace_HostService_Tier and
           UX_Ace_HostService_Instance serialize enrolments for one slot, including the first one that creates it. */
        DECLARE @hostServiceId uniqueidentifier, @serviceInstance nvarchar(128);
        SELECT @hostServiceId = HostServiceId, @serviceInstance = InstanceName
        FROM Ace.HostService WITH (UPDLOCK, HOLDLOCK) WHERE HostId = @HostId AND TierCode = @rTier;
        IF (@hostServiceId IS NOT NULL AND ISNULL(@serviceInstance, N'') <> @InstanceName)
           OR EXISTS (SELECT 1 FROM Ace.HostService WITH (UPDLOCK, HOLDLOCK)
                      WHERE HostId = @HostId AND ServiceCode = 'AceOutpost' AND InstanceName = @InstanceName AND TierCode <> @rTier)
            THROW 63543, N'Device enrolment refused: the host''s service for this tier has another instance name, or the instance name belongs to another tier.', 1;

        DECLARE @existingService uniqueidentifier, @existingOrganization uniqueidentifier;
        SELECT @existingService = HostServiceId, @existingOrganization = OwnerOrganizationId
        FROM Ace.DeviceInstallation WITH (UPDLOCK, HOLDLOCK) WHERE DeviceInstallationId = @DeviceInstallationId;
        IF @existingService IS NOT NULL
        BEGIN
            IF @hostServiceId IS NULL OR @existingService <> @hostServiceId OR @existingOrganization <> @OwnerOrganizationId
                THROW 63520, N'Device enrolment refused: a divergent registration exists for this installation.', 1;
            SET @current = (SELECT TOP (1) DeviceInstallationStatusCode FROM Ace.DeviceInstallationState
                            WHERE DeviceInstallationId = @DeviceInstallationId ORDER BY EffectiveAtUtc DESC);
            IF ISNULL(@current, '') NOT IN ('Enrolled', 'Active', 'Reactivating')
                THROW 63535, N'Device enrolment refused: the installation is replaced, lost, revoked or retired.', 1;
            SET @disposition = N'ExactReplay';
        END
        ELSE
        BEGIN
            IF @rExpires <= @now THROW 63545, N'Device enrolment refused: the pending registration has expired.', 1;
            IF NOT EXISTS (SELECT 1 FROM Ace.ActiveHostOrganizationLink(@HostId, @now) WHERE OrganizationId = @OwnerOrganizationId)
                THROW 63521, N'Device enrolment refused: the host''s link to the owning organization is not Active.', 1;
            /* V-3 and T2, checked again at approval: the tier may have been retired since the claim. */
            DECLARE @enrolTier uniqueidentifier = (SELECT t.OrganizationTierId FROM Ace.OrganizationTier AS t
                                                   JOIN Ace.DeviceRegistration AS r ON r.DeviceInstallationId = @DeviceInstallationId
                                                   WHERE t.OrganizationId = @OwnerOrganizationId AND t.TierCode = r.TierCode
                                                     AND t.TierName = r.TierName COLLATE Latin1_General_100_BIN2);
            IF @enrolTier IS NULL
                THROW 63585, N'Claim refused: the organization has no tier with the registered tier name at the registered level.', 1;
            IF EXISTS (SELECT 1 FROM Ace.OrganizationTierRetirement WHERE OrganizationTierId = @enrolTier)
                THROW 63591, N'Tier refused: the organization''s tier is retired.', 1;
            IF @hostServiceId IS NULL
            BEGIN
                SET @hostServiceId = NEWID();
                INSERT INTO Ace.HostService (OwnerUserId, OwnerOrganizationId, CreatedByUserId, HostServiceId, HostId, ServiceCode, InstanceName, TierCode, CreatedAtUtc)
                VALUES (NULL, @OwnerOrganizationId, @EnrolledByUserId, @hostServiceId, @HostId, 'AceOutpost', @InstanceName, @rTier, @now);
            END;
            INSERT INTO Ace.DeviceInstallation (OwnerUserId, OwnerOrganizationId, CreatedByUserId, DeviceInstallationId, HostServiceId, AceOutpostVersionText, EnrolledAtUtc, EnrolledByUserId, TierCode)
            VALUES (NULL, @OwnerOrganizationId, @EnrolledByUserId, @DeviceInstallationId, @hostServiceId, @rVersion, @now, @EnrolledByUserId, @rTier);
            INSERT INTO Ace.DeviceInstallationVersion (DeviceInstallationVersionId, DeviceInstallationId, AceOutpostVersionText, RecordedAtUtc, RecordedByUserId)
            VALUES (NEWID(), @DeviceInstallationId, @rVersion, @now, @EnrolledByUserId);
            DECLARE @ownerLink uniqueidentifier = NEWID();
            INSERT INTO Ace.DeviceInstallationOrganizationLink (OwnerUserId, OwnerOrganizationId, CreatedByUserId, DeviceInstallationOrganizationLinkId, DeviceInstallationId, OrganizationId, ValidFromUtc, CreatedAtUtc)
            VALUES (NULL, @OwnerOrganizationId, @EnrolledByUserId, @ownerLink, @DeviceInstallationId, @OwnerOrganizationId, @now, @now);
            INSERT INTO Ace.DeviceInstallationOrganizationLinkState (OwnerUserId, OwnerOrganizationId, CreatedByUserId, DeviceInstallationOrganizationLinkStateId, DeviceInstallationOrganizationLinkId, StatusCode, EffectiveFromUtc, RecordedAtUtc)
            VALUES (NULL, @OwnerOrganizationId, @EnrolledByUserId, NEWID(), @ownerLink, 'Active', @now, @now);
            EXEC Ace.AppendDeviceInstallationState @DeviceInstallationId, 'Enrolled', @EnrolledByUserId;
            UPDATE Ace.DeviceRegistration SET EnrolledAtUtc = @now WHERE DeviceInstallationId = @DeviceInstallationId;
            SET @current = 'Enrolled';
            SET @disposition = N'Enrolled';
        END;
    COMMIT TRANSACTION;
    SELECT @disposition AS Disposition, @DeviceInstallationId AS DeviceInstallationId, @hostServiceId AS HostServiceId,
           @current AS DeviceInstallationStatusCode, @rTier AS TierCode;
END;
GO

/* ---------- R-V6-8: device certificates (the tables are in V00036) ----------
   Called by AceCommander's enrolment service after it has signed a device certificate with the Device Issuing CA: at
   activation, when the claim is approved (@RenewedFromCertificateSha256 NULL), or at renewal, when Core signs a CSR with the
   same installation key and calls with its current certificate, which AceCommander passes as @RenewedFromCertificateSha256.
   The certificate must carry the installation key (63568), and the installation must be Enrolled or Active (63569). A
   renewal must name a current certificate of the same installation, unrevoked and inside its dates (63571; an expired
   certificate cannot renew, and the device re-activates instead). A certificate that has already expired is refused
   (63573). The serial number must be new (63572). An exact replay changes nothing; the same certificate with other values
   is refused (63572). The certificate's own NotBefore and NotAfter are stored as issued; IssuedAtUtc is server time (G7).
   Draft 12 (Bill, 2026-12-01):
   - V-1: @CertificateDer is stored, and its SHA-256 must be @CertificateSha256 (63589).
   - C2 option A: @IssuedByUserId is NULL when the device is the actor (a renewal by CSR, or an unattended G14
     re-issue). The first certificate of an installation names the approving person (63449 otherwise).
   - Q-PKI-2: a certificate is renewed at most once (63586, checked before the insert); the old certificate is not
     revoked and simply expires. Ace.DeviceCertificateSuccessor returns the renewal.
   - Q-PKI-3: no certificate of any kind once the installation has had a KeyCompromise revocation (63587); the
     installation may also be Reactivating (63569); a re-issue (no @RenewedFromCertificateSha256, earlier certificates
     exist) is Reissued, and without a person it needs every earlier certificate expired or revoked and the latest
     expiry not more than 90 days ago (63588; the 90 days is fixed here). AceCommander checks the approver's role (G15)
     and rate-limits. */
CREATE PROCEDURE [Ace].[RecordDeviceCertificate]
    @CertificateSha256 binary(32), @SerialNumber varbinary(20), @DeviceInstallationId uniqueidentifier,
    @SubjectPublicKeySha256 binary(32), @IssuerCertificateSha256 binary(32), @NotBeforeUtc datetime2(7), @NotAfterUtc datetime2(7),
    @RenewedFromCertificateSha256 binary(32), @CertificateDer varbinary(4096), @IssuedByUserId uniqueidentifier = NULL
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;
    IF @CertificateSha256 IS NULL OR @SerialNumber IS NULL OR DATALENGTH(@SerialNumber) NOT BETWEEN 1 AND 20
       OR @DeviceInstallationId IS NULL OR @SubjectPublicKeySha256 IS NULL OR @IssuerCertificateSha256 IS NULL
       OR @NotBeforeUtc IS NULL OR @NotAfterUtc IS NULL OR @NotAfterUtc <= @NotBeforeUtc
       OR @RenewedFromCertificateSha256 = @CertificateSha256 OR @CertificateDer IS NULL OR DATALENGTH(@CertificateDer) = 0
       OR (@IssuedByUserId IS NOT NULL AND NOT EXISTS (SELECT 1 FROM Ace.[User] WHERE UserId = @IssuedByUserId))
        THROW 63449, N'Certificate record refused: missing or invalid value.', 1;
    IF CAST(HASHBYTES('SHA2_256', @CertificateDer) AS binary(32)) <> @CertificateSha256
        THROW 63589, N'Certificate record refused: the certificate''s SHA-256 is not the given CertificateSha256.', 1;
    /* Q-PKI-3: the unattended re-issue window, in days after the latest certificate's NotAfter. */
    DECLARE @reissueWindowDays int = 90;
    DECLARE @now datetime2(7) = SYSUTCDATETIME();
    DECLARE @disposition nvarchar(16);
    BEGIN TRANSACTION;
        DECLARE @eFound bit = 0, @eSerial varbinary(20), @eInstallation uniqueidentifier, @eKey binary(32), @eIssuer binary(32),
                @eNotBefore datetime2(7), @eNotAfter datetime2(7), @eRenewed binary(32);
        SELECT @eFound = 1, @eSerial = SerialNumber, @eInstallation = DeviceInstallationId, @eKey = SubjectPublicKeySha256,
               @eIssuer = IssuerCertificateSha256, @eNotBefore = NotBeforeUtc, @eNotAfter = NotAfterUtc, @eRenewed = RenewedFromCertificateSha256
        FROM Ace.DeviceInstallationCertificate WITH (UPDLOCK, HOLDLOCK) WHERE CertificateSha256 = @CertificateSha256;
        IF @eFound = 1
        BEGIN
            IF @eSerial <> @SerialNumber OR @eInstallation <> @DeviceInstallationId OR @eKey <> @SubjectPublicKeySha256
               OR @eIssuer <> @IssuerCertificateSha256 OR @eNotBefore <> @NotBeforeUtc OR @eNotAfter <> @NotAfterUtc
               OR ISNULL(@eRenewed, 0x) <> ISNULL(@RenewedFromCertificateSha256, 0x)
                THROW 63572, N'Certificate record refused: this certificate or its serial number is already recorded with other values.', 1;
            COMMIT TRANSACTION;
            SELECT N'ExactReplay' AS Disposition, @CertificateSha256 AS CertificateSha256;
            RETURN;
        END;
        IF EXISTS (SELECT 1 FROM Ace.DeviceInstallationCertificate WITH (UPDLOCK, HOLDLOCK) WHERE SerialNumber = @SerialNumber)
            THROW 63572, N'Certificate record refused: this certificate or its serial number is already recorded with other values.', 1;
        IF NOT EXISTS (SELECT 1 FROM Ace.DeviceInstallation WHERE DeviceInstallationId = @DeviceInstallationId)
            THROW 63449, N'Unknown device installation.', 1;
        IF NOT EXISTS (SELECT 1 FROM Ace.DeviceRegistration WHERE DeviceInstallationId = @DeviceInstallationId AND DevicePublicKeySha256 = @SubjectPublicKeySha256)
            THROW 63568, N'Certificate record refused: the certificate''s key is not the installation''s key.', 1;
        IF EXISTS (SELECT 1 FROM Ace.DeviceInstallationCertificateRevocation AS r WITH (UPDLOCK, HOLDLOCK)
                   JOIN Ace.DeviceInstallationCertificate AS c ON c.CertificateSha256 = r.CertificateSha256
                   WHERE c.DeviceInstallationId = @DeviceInstallationId AND r.ReasonCode = 'KeyCompromise')
            THROW 63587, N'Certificate record refused: the installation has had a certificate revoked for KeyCompromise.', 1;
        DECLARE @current varchar(16) = (SELECT TOP (1) DeviceInstallationStatusCode FROM Ace.DeviceInstallationState
                                        WHERE DeviceInstallationId = @DeviceInstallationId ORDER BY EffectiveAtUtc DESC);
        IF ISNULL(@current, '') NOT IN ('Enrolled', 'Active', 'Reactivating')
            THROW 63569, N'Certificate record refused: the installation is replaced, lost, revoked or retired.', 1;
        IF @NotAfterUtc <= @now THROW 63573, N'Certificate record refused: the certificate has already expired.', 1;
        IF @RenewedFromCertificateSha256 IS NOT NULL
        BEGIN
            IF EXISTS (SELECT 1 FROM Ace.DeviceInstallationCertificate WITH (UPDLOCK, HOLDLOCK) WHERE RenewedFromCertificateSha256 = @RenewedFromCertificateSha256)
                THROW 63586, N'Certificate renewal refused: that certificate has already been renewed.', 1;
            IF NOT EXISTS (SELECT 1 FROM Ace.DeviceInstallationCertificate AS c
                           WHERE c.CertificateSha256 = @RenewedFromCertificateSha256 AND c.DeviceInstallationId = @DeviceInstallationId
                             AND c.NotBeforeUtc <= @now AND @now < c.NotAfterUtc
                             AND NOT EXISTS (SELECT 1 FROM Ace.DeviceInstallationCertificateRevocation AS r WHERE r.CertificateSha256 = c.CertificateSha256))
                THROW 63571, N'Certificate renewal refused: the renewing certificate is not a current, unrevoked certificate of this installation.', 1;
            SET @disposition = N'Renewed';
        END
        ELSE
        BEGIN
            DECLARE @lastNotAfter datetime2(7) = (SELECT MAX(NotAfterUtc) FROM Ace.DeviceInstallationCertificate WITH (UPDLOCK, HOLDLOCK)
                                                  WHERE DeviceInstallationId = @DeviceInstallationId);
            IF @lastNotAfter IS NULL
            BEGIN
                IF @IssuedByUserId IS NULL THROW 63449, N'Certificate record refused: missing or invalid value.', 1;
                SET @disposition = N'Issued';
            END
            ELSE
            BEGIN
                IF @IssuedByUserId IS NULL
                   AND (DATEADD(DAY, @reissueWindowDays, @lastNotAfter) < @now
                        OR EXISTS (SELECT 1 FROM Ace.DeviceInstallationCertificate AS c
                                   WHERE c.DeviceInstallationId = @DeviceInstallationId AND @now < c.NotAfterUtc
                                     AND NOT EXISTS (SELECT 1 FROM Ace.DeviceInstallationCertificateRevocation AS r WHERE r.CertificateSha256 = c.CertificateSha256)))
                    THROW 63588, N'Certificate re-issue refused: without a person it needs every earlier certificate expired or revoked, the latest not more than 90 days ago.', 1;
                SET @disposition = N'Reissued';
            END;
        END;
        INSERT INTO Ace.DeviceInstallationCertificate (CertificateSha256, SerialNumber, DeviceInstallationId, SubjectPublicKeySha256,
            IssuerCertificateSha256, NotBeforeUtc, NotAfterUtc, IssuedAtUtc, IssuedByUserId, RenewedFromCertificateSha256, CertificateDer)
        VALUES (@CertificateSha256, @SerialNumber, @DeviceInstallationId, @SubjectPublicKeySha256,
            @IssuerCertificateSha256, @NotBeforeUtc, @NotAfterUtc, @now, @IssuedByUserId, @RenewedFromCertificateSha256, @CertificateDer);
    COMMIT TRANSACTION;
    SELECT @disposition AS Disposition, @CertificateSha256 AS CertificateSha256;
END;
GO

/* Revokes a device certificate: by an administrator, or by AceCommander when a renewal supersedes it or the installation
   is revoked, replaced or retired. A revocation is permanent. The same revocation again is an ExactReplay; another reason
   for a revoked certificate is refused (63574). Ingest refuses a revoked certificate on its next call (63440). */
CREATE PROCEDURE [Ace].[RevokeDeviceCertificate]
    @CertificateSha256 binary(32), @ReasonCode varchar(32), @RevokedByUserId uniqueidentifier
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;
    IF @CertificateSha256 IS NULL OR @RevokedByUserId IS NULL
       OR ISNULL(@ReasonCode, '') NOT IN ('Unspecified', 'KeyCompromise', 'Superseded', 'CessationOfOperation')
        THROW 63449, N'Certificate revocation refused: missing or invalid value.', 1;
    DECLARE @now datetime2(7) = SYSUTCDATETIME();
    BEGIN TRANSACTION;
        IF NOT EXISTS (SELECT 1 FROM Ace.DeviceInstallationCertificate WHERE CertificateSha256 = @CertificateSha256)
            THROW 63449, N'Unknown device certificate.', 1;
        DECLARE @eReason varchar(32), @eAt datetime2(7);
        SELECT @eReason = ReasonCode, @eAt = RevokedAtUtc
        FROM Ace.DeviceInstallationCertificateRevocation WITH (UPDLOCK, HOLDLOCK) WHERE CertificateSha256 = @CertificateSha256;
        IF @eReason IS NOT NULL
        BEGIN
            IF @eReason <> @ReasonCode THROW 63574, N'Certificate revocation refused: it is already revoked for another reason.', 1;
            COMMIT TRANSACTION;
            SELECT N'ExactReplay' AS Disposition, @eAt AS RevokedAtUtc;
            RETURN;
        END;
        INSERT INTO Ace.DeviceInstallationCertificateRevocation (CertificateSha256, RevokedAtUtc, ReasonCode, RevokedByUserId)
        VALUES (@CertificateSha256, @now, @ReasonCode, @RevokedByUserId);
    COMMIT TRANSACTION;
    SELECT N'Revoked' AS Disposition, @now AS RevokedAtUtc;
END;
GO

/* The CRL builder's read (R-PKI-1 section 6): certificates revoked at @At that have not yet expired, by serial number. */
CREATE FUNCTION [Ace].[DeviceCertificateRevocationList] (@At datetime2(7))
RETURNS TABLE
AS RETURN
    SELECT c.SerialNumber, c.CertificateSha256, c.IssuerCertificateSha256, c.DeviceInstallationId, c.NotAfterUtc,
           r.RevokedAtUtc, r.ReasonCode
    FROM Ace.DeviceInstallationCertificateRevocation AS r
    JOIN Ace.DeviceInstallationCertificate AS c ON c.CertificateSha256 = r.CertificateSha256
    WHERE r.RevokedAtUtc <= @At AND c.NotAfterUtc > @At;
GO

/* Q-PKI-2 (Bill, 2026-12-01): the certificate that renewed @CertificateSha256 (at most one row; none when it was not
   renewed). The link is stored only on the new row (RenewedFromCertificateSha256), because certificate rows are
   append-only (63512). */
CREATE FUNCTION [Ace].[DeviceCertificateSuccessor] (@CertificateSha256 binary(32))
RETURNS TABLE
AS RETURN
    SELECT c.CertificateSha256, c.SerialNumber, c.DeviceInstallationId, c.NotBeforeUtc, c.NotAfterUtc, c.IssuedAtUtc,
           c.CertificateDer, c.IssuerCertificateSha256
    FROM Ace.DeviceInstallationCertificate AS c
    WHERE c.RenewedFromCertificateSha256 = @CertificateSha256;
GO

/* V-2 (commander-ingest): everything certificate pickup and the G14 re-issue decide from, in one read. Called by the
   enrolment listener after it has verified the device's N-01 signature and consumed the nonce. Result: the registered
   key, RegistrationState (as GetDeviceRegistrationStatus), the installation's status, slot, owner and enrolling person,
   the current certificate (unrevoked, inside its dates, the latest NotAfter; NULL columns when none), the latest
   NotAfter of any certificate (LastCertificateNotAfterUtc), and whether any certificate was revoked for KeyCompromise. */
CREATE PROCEDURE [Ace].[ReadDevicePickup]
    @DeviceInstallationId uniqueidentifier
AS
BEGIN
    SET NOCOUNT ON;
    IF @DeviceInstallationId IS NULL THROW 63449, N'Pickup read refused: missing value.', 1;
    DECLARE @now datetime2(7) = SYSUTCDATETIME();
    SELECT r.DeviceInstallationId, r.DevicePublicKeySpki, r.DevicePublicKeySha256,
           CASE WHEN r.EnrolledAtUtc IS NOT NULL THEN 'Enrolled' WHEN r.ExpiresAtUtc <= @now THEN 'Expired'
                WHEN EXISTS (SELECT 1 FROM Ace.DeviceRegistrationClaim AS rc WHERE rc.DeviceInstallationId = r.DeviceInstallationId) THEN 'Claimed'
                ELSE 'Pending' END AS RegistrationState,
           st.DeviceInstallationStatusCode, hs.HostId, di.HostServiceId, di.OwnerOrganizationId, di.EnrolledByUserId, di.EnrolledAtUtc,
           cur.CertificateSha256, cur.CertificateDer, cur.IssuerCertificateSha256, cur.NotBeforeUtc AS CertificateNotBeforeUtc,
           cur.NotAfterUtc AS CertificateNotAfterUtc,
           (SELECT MAX(c.NotAfterUtc) FROM Ace.DeviceInstallationCertificate AS c WHERE c.DeviceInstallationId = r.DeviceInstallationId) AS LastCertificateNotAfterUtc,
           CAST(CASE WHEN EXISTS (SELECT 1 FROM Ace.DeviceInstallationCertificateRevocation AS kr
                                  JOIN Ace.DeviceInstallationCertificate AS kc ON kc.CertificateSha256 = kr.CertificateSha256
                                  WHERE kc.DeviceInstallationId = r.DeviceInstallationId AND kr.ReasonCode = 'KeyCompromise') THEN 1 ELSE 0 END AS bit) AS HasKeyCompromise
    FROM Ace.DeviceRegistration AS r
    LEFT JOIN Ace.DeviceInstallation AS di ON di.DeviceInstallationId = r.DeviceInstallationId
    LEFT JOIN Ace.HostService AS hs ON hs.HostServiceId = di.HostServiceId
    OUTER APPLY (SELECT TOP (1) s.DeviceInstallationStatusCode FROM Ace.DeviceInstallationState AS s
                 WHERE s.DeviceInstallationId = r.DeviceInstallationId ORDER BY s.EffectiveAtUtc DESC) AS st
    OUTER APPLY (SELECT TOP (1) c.CertificateSha256, c.CertificateDer, c.IssuerCertificateSha256, c.NotBeforeUtc, c.NotAfterUtc
                 FROM Ace.DeviceInstallationCertificate AS c
                 WHERE c.DeviceInstallationId = r.DeviceInstallationId AND c.NotBeforeUtc <= @now AND @now < c.NotAfterUtc
                   AND NOT EXISTS (SELECT 1 FROM Ace.DeviceInstallationCertificateRevocation AS cr WHERE cr.CertificateSha256 = c.CertificateSha256)
                 ORDER BY c.NotAfterUtc DESC) AS cur
    WHERE r.DeviceInstallationId = @DeviceInstallationId;
END;
GO

/* ---------- L0: the license record ----------
   One row per license recorded for an installation: the license as AceCommander issued or received it (AceCommander
   verifies it, L2), the organization and organization tier it covers, when it was recorded and when it expires (server
   UTC), and when Core confirmed it holds and has verified it (NULL until then). Confirmation of the installation's first
   license moves it from Enrolled to Active. */
CREATE TABLE [Ace].[DeviceInstallationLicense]
(
    [OwnerUserId] uniqueidentifier NULL,
    [OwnerOrganizationId] uniqueidentifier NULL,
    [CreatedByUserId] uniqueidentifier NOT NULL,
    [DeviceInstallationLicenseId] uniqueidentifier NOT NULL,
    [DeviceInstallationId] uniqueidentifier NOT NULL,
    [OrganizationId] uniqueidentifier NOT NULL,
    [OrganizationTierId] uniqueidentifier NOT NULL,
    [TierCode] varchar(16) COLLATE Latin1_General_100_BIN2 NOT NULL,
    [LicenseBlob] varbinary(max) NOT NULL,
    [LicenseSha256] AS CAST(HASHBYTES('SHA2_256', [LicenseBlob]) AS binary(32)) PERSISTED,
    [LicenseRecordedAtUtc] datetime2(7) NOT NULL,
    /* Licenses expire (Bill, 2026-11-30). Copied from the verified license's expires-at field by AceCommander. */
    [LicenseExpiresAtUtc] datetime2(7) NOT NULL,
    /* When Core confirmed it holds and has verified this license (Bill, 2026-11-30). */
    [LicenseConfirmedAtUtc] datetime2(7) NULL,
    CONSTRAINT [PK_Ace_DeviceInstallationLicense] PRIMARY KEY ([DeviceInstallationLicenseId]),
    CONSTRAINT [FK_Ace_DeviceInstallationLicense_Installation] FOREIGN KEY ([DeviceInstallationId]) REFERENCES [Ace].[DeviceInstallation] ([DeviceInstallationId]),
    CONSTRAINT [FK_Ace_DeviceInstallationLicense_Organization] FOREIGN KEY ([OrganizationId]) REFERENCES [Ace].[Organization] ([OrganizationId]),
    CONSTRAINT [FK_Ace_DeviceInstallationLicense_Tier] FOREIGN KEY ([TierCode]) REFERENCES [Ace].[DeploymentTier] ([TierCode]),
    /* B5: the organization tier the license covers belongs to the license's organization and has the license's level. */
    CONSTRAINT [FK_Ace_DeviceInstallationLicense_OrganizationTier] FOREIGN KEY ([OrganizationTierId], [OrganizationId], [TierCode])
        REFERENCES [Ace].[OrganizationTier] ([OrganizationTierId], [OrganizationId], [TierCode]),
    CONSTRAINT [FK_Ace_DeviceInstallationLicense_OwnerOrganization] FOREIGN KEY ([OwnerOrganizationId]) REFERENCES [Ace].[Organization] ([OrganizationId]),
    CONSTRAINT [FK_Ace_DeviceInstallationLicense_OwnerUser] FOREIGN KEY ([OwnerUserId]) REFERENCES [Ace].[User] ([UserId]),
    CONSTRAINT [FK_Ace_DeviceInstallationLicense_CreatedBy] FOREIGN KEY ([CreatedByUserId]) REFERENCES [Ace].[User] ([UserId]),
    CONSTRAINT [UQ_Ace_DeviceInstallationLicense_Blob] UNIQUE ([DeviceInstallationId], [LicenseSha256]),
    CONSTRAINT [UQ_Ace_DeviceInstallationLicense_Instant] UNIQUE ([DeviceInstallationId], [LicenseRecordedAtUtc]),
    CONSTRAINT [CK_Ace_DeviceInstallationLicense_Owner] CHECK ([OwnerUserId] IS NULL AND [OwnerOrganizationId] = [OrganizationId]),
    CONSTRAINT [CK_Ace_DeviceInstallationLicense_Id] CHECK ([DeviceInstallationLicenseId] <> '00000000-0000-0000-0000-000000000000'),
    CONSTRAINT [CK_Ace_DeviceInstallationLicense_Blob] CHECK (DATALENGTH([LicenseBlob]) BETWEEN 1 AND 65536),
    CONSTRAINT [CK_Ace_DeviceInstallationLicense_Expiry] CHECK ([LicenseExpiresAtUtc] > [LicenseRecordedAtUtc]),
    CONSTRAINT [CK_Ace_DeviceInstallationLicense_Confirmed] CHECK ([LicenseConfirmedAtUtc] IS NULL OR [LicenseConfirmedAtUtc] >= [LicenseRecordedAtUtc])
);
/* Supports the expiry read: the latest license per installation and organization. */
CREATE INDEX [IX_Ace_DeviceInstallationLicense_Latest] ON [Ace].[DeviceInstallationLicense] ([DeviceInstallationId], [OrganizationId], [LicenseRecordedAtUtc]) INCLUDE ([LicenseExpiresAtUtc]);
GO

/* Records a license that AceCommander issued and verified (L2). It does NOT activate or replace anything (Bill,
   2026-11-30): ConfirmDeviceLicense does, when Core confirms it holds the license. L1: the organization must be one the
   installation serves (63553) and must have an Active link to the host now (63521). The license names one of that
   organization's tiers (B5) by name; the tier's level must be the installation's tier (63548), and a development-only
   tier needs a development host (63558). The installation must be Enrolled or Active (63552). @LicenseExpiresAtUtc is the
   license's expires-at field; a license that has already expired is refused (63563), and a replay must give the same
   expiry (63564). The same blob again is an ExactReplay.
   G6: the tier name must be exactly the name the device registered (63581), so Core never receives a license it refuses.
   G20 item 1: @DeviceInstallationLicenseId is the license ID AceCommander puts in the signed document; it becomes the
   row's key, and the same ID with another blob or installation, or the same blob with another ID, is refused (63582).
   G20 item 2: SQL cannot read the signed document, so @LicenseExpiresAtUtc and @OrganizationTierName must be the values
   AceCommander parsed from the blob it signed or verified (L2); the database trusts that parse. */
CREATE PROCEDURE [Ace].[RecordDeviceLicense]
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
        DECLARE @found bit = 0, @tier varchar(16), @hostId uniqueidentifier, @hostIsDevelopment bit;
        SELECT @found = 1, @tier = di.TierCode, @hostId = hs.HostId
        FROM Ace.DeviceInstallation AS di WITH (UPDLOCK, HOLDLOCK)
        JOIN Ace.HostService AS hs ON hs.HostServiceId = di.HostServiceId
        WHERE di.DeviceInstallationId = @DeviceInstallationId;
        IF @found = 0 THROW 63449, N'Unknown device installation.', 1;
        /* T4: the marker now, from the host's history. */
        SELECT @hostIsDevelopment = IsDevelopmentHost FROM Ace.HostDevelopmentHostAt(@hostId, @now);
        IF NOT EXISTS (SELECT 1 FROM Ace.ActiveDeviceInstallationOrganization(@DeviceInstallationId, @now) WHERE OrganizationId = @OrganizationId)
            THROW 63553, N'License refused: the installation does not serve that organization.', 1;
        DECLARE @orgTierId uniqueidentifier, @orgTierCode varchar(16), @devOnly bit;
        SELECT @orgTierId = OrganizationTierId, @orgTierCode = TierCode, @devOnly = IsDevelopmentHostOnly
        FROM Ace.OrganizationTier WHERE OrganizationId = @OrganizationId AND TierName = @OrganizationTierName;
        IF @orgTierId IS NULL THROW 63554, N'License refused: the organization has no tier with that name.', 1;
        IF EXISTS (SELECT 1 FROM Ace.OrganizationTierRetirement WHERE OrganizationTierId = @orgTierId)
           AND NOT EXISTS (SELECT 1 FROM Ace.DeviceInstallationLicense WHERE DeviceInstallationId = @DeviceInstallationId AND LicenseSha256 = @blobHash)
            THROW 63591, N'Tier refused: the organization''s tier is retired.', 1;
        IF @orgTierCode <> @tier THROW 63548, N'License refused: it covers another tier.', 1;
        IF @devOnly = 1 AND ISNULL(@hostIsDevelopment, 0) = 0
            THROW 63558, N'License refused: the tier is for development hosts only and this host is not one.', 1;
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

/* Core's confirmation (Bill, 2026-11-30). Licensing is paste-first: the person pastes the license into AceOutpost, Core
   verifies it and reports to AceCommander, over the certificate listener, that it holds it. AceCommander calls this
   through AceDeviceGateway with the R-V6-6 caller form (@CertificateSha256: the device's client certificate) and the
   license's SHA-256; the certificate must be a current, unrevoked certificate of this installation (63566), and the
   license must be one recorded for it (63565). Rechecked now: the installation still serves the
   organization (63553), the host link is still Active (63521), and the license has not expired (63563, the same input validation as E1).
   On an Enrolled installation it replaces every other Enrolled, Active or Lost installation of the same host service
   and moves this one to Active, in one transaction (Activated). On an Active installation it records the confirmation
   of a renewal (Confirmed). Any other state is refused (63567). A repeat for a license already confirmed is an
   ExactReplay. Draft 12 (Bill, 2026-12-01): C2 option A, the caller's certificate is the actor on every state and C4
   revocation row this writes, and no person is passed. C1: on a Reactivating installation it confirms the current
   license (or accepts it if already confirmed), rechecks it as for a first confirmation, and moves the installation to
   Active (Reactivated); nothing is replaced. V-4: result 1 also carries HostId and HostServiceId.
   Result 1: the disposition. Result 2: the installations it replaced. */
CREATE PROCEDURE [Ace].[ConfirmDeviceLicense]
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
        DECLARE @licenseId uniqueidentifier, @organization uniqueidentifier, @expires datetime2(7), @confirmed datetime2(7);
        SELECT @licenseId = DeviceInstallationLicenseId, @organization = OrganizationId, @expires = LicenseExpiresAtUtc, @confirmed = LicenseConfirmedAtUtc
        FROM Ace.DeviceInstallationLicense WITH (UPDLOCK, HOLDLOCK)
        WHERE DeviceInstallationId = @DeviceInstallationId AND LicenseSha256 = @LicenseSha256;
        IF @licenseId IS NULL THROW 63565, N'License confirmation refused: no such license is recorded for this installation.', 1;
        SET @current = (SELECT TOP (1) DeviceInstallationStatusCode FROM Ace.DeviceInstallationState
                        WHERE DeviceInstallationId = @DeviceInstallationId ORDER BY EffectiveAtUtc DESC);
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
           @current AS DeviceInstallationStatusCode, @hostId AS HostId, @hostService AS HostServiceId;
    SELECT DeviceInstallationId, PreviousStatusCode FROM @replaced ORDER BY DeviceInstallationId;
END;
GO

/* ---------- License expiry detection (Bill, 2026-11-30; the process after expiry is held) ----------
   For each installation and organization, its current license (the latest recorded at @At; E2, Bill 2026-11-30) when that
   license has expired at @At or expires before @Until. IsExpired = 1 when LicenseExpiresAtUtc <= @At. The installation's
   status and the license's confirmation time are returned so the caller can choose what to show; nothing here changes
   a status or refuses anything. A caller passes @Until = @At for expired licenses only; any warning window is the
   caller's @Until, and a grace period belongs to the held after-expiry process (E3, Bill 2026-11-30). */
CREATE FUNCTION [Ace].[DeviceInstallationLicenseExpiry] (@At datetime2(7), @Until datetime2(7))
RETURNS TABLE
AS RETURN
    SELECT l.DeviceInstallationId, l.OrganizationId, l.OrganizationTierId, l.TierCode, l.DeviceInstallationLicenseId,
           l.LicenseSha256, l.LicenseRecordedAtUtc, l.LicenseExpiresAtUtc, l.LicenseConfirmedAtUtc,
           CAST(CASE WHEN l.LicenseExpiresAtUtc <= @At THEN 1 ELSE 0 END AS bit) AS IsExpired,
           cs.DeviceInstallationStatusCode
    FROM Ace.DeviceInstallationLicense AS l
    OUTER APPLY (SELECT TOP (1) s.DeviceInstallationStatusCode FROM Ace.DeviceInstallationState AS s
                 WHERE s.DeviceInstallationId = l.DeviceInstallationId AND s.EffectiveAtUtc <= @At
                 ORDER BY s.EffectiveAtUtc DESC) AS cs
    WHERE l.LicenseExpiresAtUtc <= CASE WHEN @Until > @At THEN @Until ELSE @At END
      AND l.LicenseRecordedAtUtc <= @At
      AND NOT EXISTS (SELECT 1 FROM Ace.DeviceInstallationLicense AS newer
                      WHERE newer.DeviceInstallationId = l.DeviceInstallationId AND newer.OrganizationId = l.OrganizationId
                        AND newer.LicenseRecordedAtUtc > l.LicenseRecordedAtUtc AND newer.LicenseRecordedAtUtc <= @At);
GO

/* G13: an installation's current license per organization (the latest recorded at @At; E2) and whether it has expired
   at @At. Detection only: what happens after expiry is held by Bill. */
CREATE FUNCTION [Ace].[DeviceInstallationCurrentLicense] (@DeviceInstallationId uniqueidentifier, @At datetime2(7))
RETURNS TABLE
AS RETURN
    SELECT x.OrganizationId, x.DeviceInstallationLicenseId, x.TierCode, x.LicenseRecordedAtUtc, x.LicenseExpiresAtUtc,
           x.LicenseConfirmedAtUtc, CAST(CASE WHEN x.LicenseExpiresAtUtc <= @At THEN 1 ELSE 0 END AS bit) AS IsExpired
    FROM (SELECT l.OrganizationId, l.DeviceInstallationLicenseId, l.TierCode, l.LicenseRecordedAtUtc, l.LicenseExpiresAtUtc,
                 l.LicenseConfirmedAtUtc,
                 ROW_NUMBER() OVER (PARTITION BY l.OrganizationId ORDER BY l.LicenseRecordedAtUtc DESC) AS rn
          FROM Ace.DeviceInstallationLicense AS l
          WHERE l.DeviceInstallationId = @DeviceInstallationId AND l.LicenseRecordedAtUtc <= @At) AS x
    WHERE x.rn = 1;
GO

/* G13: AceCommander's expiry detection on ingest (LID section 7.4). Ingest calls this with the R-V6-6 caller form when a
   device connects; it returns the caller's installation's current licenses with IsExpired. It refuses nothing because
   of expiry (the policy after expiry is held); it refuses only a caller that is not bound (RaiseDeviceCallerRefusal). */
CREATE PROCEDURE [Ace].[ReadDeviceCallerLicense]
    @CertificateSha256 binary(32)
AS
BEGIN
    SET NOCOUNT ON;
    IF NOT EXISTS (SELECT 1 FROM Ace.DeviceCallerBinding(@CertificateSha256)) EXEC Ace.RaiseDeviceCallerRefusal @CertificateSha256;
    DECLARE @now datetime2(7) = SYSUTCDATETIME();
    SELECT b.DeviceInstallationId, b.DeviceInstallationStatusCode, l.OrganizationId, l.DeviceInstallationLicenseId, l.TierCode,
           l.LicenseExpiresAtUtc, l.LicenseConfirmedAtUtc, l.IsExpired
    FROM Ace.DeviceCallerBinding(@CertificateSha256) AS b
    CROSS APPLY Ace.DeviceInstallationCurrentLicense(b.DeviceInstallationId, @now) AS l;
END;
GO

/* ---------- R-V6-3: version after an upgrade ---------- */
CREATE PROCEDURE [Ace].[RecordDeviceInstallationVersion]
    @CertificateSha256 binary(32), @DeviceInstallationId uniqueidentifier, @AceOutpostVersionText nvarchar(64)
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;
    /* C5 (Bill, 2026-11-30): Core reports its version after an upgrade, so this takes the R-V6-6 caller form. The
       installation may be Enrolled, Active or Reactivating (63537 otherwise). C2 option A (Bill, 2026-12-01): the caller's
       certificate is the version row's actor; no person is passed. The version report never changes the status (C1). */
    IF NOT EXISTS (SELECT 1 FROM Ace.DeviceCallerBinding(@CertificateSha256)) EXEC Ace.RaiseDeviceCallerRefusal @CertificateSha256;
    IF NOT EXISTS (SELECT 1 FROM Ace.DeviceCallerBinding(@CertificateSha256) WHERE DeviceInstallationId = @DeviceInstallationId)
        THROW 63447, N'The installation is replaced or is not the caller''s.', 1;
    IF @DeviceInstallationId IS NULL OR @AceOutpostVersionText IS NULL
       OR LEN(@AceOutpostVersionText) = 0 OR @AceOutpostVersionText <> LTRIM(RTRIM(@AceOutpostVersionText))
        THROW 63449, N'Version record refused: missing or invalid value.', 1;
    BEGIN TRANSACTION;
        DECLARE @version nvarchar(64);
        SELECT @version = AceOutpostVersionText FROM Ace.DeviceInstallation WITH (UPDLOCK, HOLDLOCK) WHERE DeviceInstallationId = @DeviceInstallationId;
        IF @version IS NULL THROW 63449, N'Unknown device installation.', 1;
        DECLARE @current varchar(16) = (SELECT TOP (1) DeviceInstallationStatusCode FROM Ace.DeviceInstallationState
                                        WHERE DeviceInstallationId = @DeviceInstallationId ORDER BY EffectiveAtUtc DESC);
        IF ISNULL(@current, '') NOT IN ('Enrolled', 'Active', 'Reactivating')
            THROW 63537, N'Version record refused: the installation is replaced, lost, revoked or retired.', 1;
        IF @version = @AceOutpostVersionText
        BEGIN
            COMMIT TRANSACTION;
            SELECT N'Unchanged' AS Disposition;
            RETURN;
        END;
        DECLARE @latest datetime2(7) = (SELECT MAX(RecordedAtUtc) FROM Ace.DeviceInstallationVersion WITH (UPDLOCK, HOLDLOCK) WHERE DeviceInstallationId = @DeviceInstallationId);
        DECLARE @at datetime2(7) = SYSUTCDATETIME();
        IF @latest IS NOT NULL AND @at <= @latest SET @at = DATEADD(NANOSECOND, 100, @latest);
        INSERT INTO Ace.DeviceInstallationVersion (DeviceInstallationVersionId, DeviceInstallationId, AceOutpostVersionText, RecordedAtUtc, RecordedByUserId, RecordedByCertificateSha256)
        VALUES (NEWID(), @DeviceInstallationId, @AceOutpostVersionText, @at, NULL, @CertificateSha256);
        UPDATE Ace.DeviceInstallation SET AceOutpostVersionText = @AceOutpostVersionText WHERE DeviceInstallationId = @DeviceInstallationId;
    COMMIT TRANSACTION;
    SELECT N'Recorded' AS Disposition;
END;
GO

/* ---------- A host file's schema version after it migrates ---------- */
CREATE PROCEDURE [Ace].[RecordDeviceDatabaseFileSchemaVersion]
    @CertificateSha256 binary(32), @DeviceInstallationId uniqueidentifier,
    @DeviceDatabaseFileId uniqueidentifier, @SchemaVersionText nvarchar(64)
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;
    IF NOT EXISTS (SELECT 1 FROM Ace.DeviceCallerBinding(@CertificateSha256)) EXEC Ace.RaiseDeviceCallerRefusal @CertificateSha256;
    DECLARE @status varchar(16);
    SELECT @status = DeviceInstallationStatusCode FROM Ace.DeviceCallerBinding(@CertificateSha256) WHERE DeviceInstallationId = @DeviceInstallationId;
    IF @status IS NULL OR @status = 'Replaced' THROW 63447, N'The installation is replaced or is not the caller''s.', 1;
    IF @status IN ('Enrolled', 'Reactivating') THROW 63441, N'The installation is not active yet.', 1;
    IF @status <> 'Active' THROW 63448, N'The installation is revoked, lost or retired.', 1;
    IF @DeviceDatabaseFileId IS NULL OR @SchemaVersionText IS NULL OR LEN(@SchemaVersionText) = 0
        THROW 63449, N'Schema version refused: missing or invalid value.', 1;
    BEGIN TRANSACTION;
        DECLARE @fileInstallation uniqueidentifier, @current nvarchar(64);
        SELECT @fileInstallation = DeviceInstallationId, @current = SchemaVersionText
        FROM Ace.DeviceDatabaseFile WITH (UPDLOCK, HOLDLOCK) WHERE DeviceDatabaseFileId = @DeviceDatabaseFileId;
        IF @fileInstallation IS NULL OR @fileInstallation <> @DeviceInstallationId
            THROW 63449, N'Schema version refused: the file is unknown or belongs to another installation.', 1;
        IF @current = @SchemaVersionText
        BEGIN
            COMMIT TRANSACTION;
            SELECT N'Unchanged' AS Disposition, @current AS SchemaVersionText;
            RETURN;
        END;
        IF @current LIKE N'[0-9][0-9][0-9][0-9]' AND @SchemaVersionText LIKE N'[0-9][0-9][0-9][0-9]' AND @SchemaVersionText < @current
            THROW 63538, N'Schema version refused: it is lower than the recorded version.', 1;
        UPDATE Ace.DeviceDatabaseFile SET SchemaVersionText = @SchemaVersionText WHERE DeviceDatabaseFileId = @DeviceDatabaseFileId;
    COMMIT TRANSACTION;
    SELECT N'Recorded' AS Disposition, @SchemaVersionText AS SchemaVersionText;
END;
GO

/* ---------- Grants ---------- */
GRANT EXECUTE ON OBJECT::[Ace].[RegisterPendingDevice] TO [AceDeviceGateway];
GRANT EXECUTE ON OBJECT::[Ace].[EnrolDeviceInstallation] TO [AceDeviceGateway];
GRANT EXECUTE ON OBJECT::[Ace].[RecordDeviceLicense] TO [AceDeviceGateway];
GRANT EXECUTE ON OBJECT::[Ace].[ConfirmDeviceLicense] TO [AceDeviceGateway];
GRANT EXECUTE ON OBJECT::[Ace].[SetDeviceInstallationStatus] TO [AceDeviceGateway];
GRANT EXECUTE ON OBJECT::[Ace].[RecordDeviceInstallationVersion] TO [AceDeviceGateway];
GRANT EXECUTE ON OBJECT::[Ace].[RecordDeviceDatabaseFileSchemaVersion] TO [AceDeviceGateway];
GRANT SELECT ON OBJECT::[Ace].[DeviceInstallationLicenseExpiry] TO [AceDeviceGateway];
GRANT EXECUTE ON OBJECT::[Ace].[RecordDeviceCertificate] TO [AceDeviceGateway];
GRANT EXECUTE ON OBJECT::[Ace].[RevokeDeviceCertificate] TO [AceDeviceGateway];
GRANT SELECT ON OBJECT::[Ace].[DeviceCertificateRevocationList] TO [AceDeviceGateway];
GRANT EXECUTE ON OBJECT::[Ace].[ClaimPendingDevice] TO [AceDeviceGateway];
GRANT EXECUTE ON OBJECT::[Ace].[FindPendingDeviceByClaimCode] TO [AceDeviceGateway];
GRANT EXECUTE ON OBJECT::[Ace].[ReadDeviceCallerLicense] TO [AceDeviceGateway];
GRANT EXECUTE ON OBJECT::[Ace].[GetDeviceRegistrationStatus] TO [AceDeviceGateway];
GRANT EXECUTE ON OBJECT::[Ace].[ReadDevicePickup] TO [AceDeviceGateway];
GRANT EXECUTE ON OBJECT::[Ace].[RecordDeviceNonce] TO [AceDeviceGateway];
GRANT EXECUTE ON OBJECT::[Ace].[ConsumeDeviceNonce] TO [AceDeviceGateway];
GRANT SELECT ON OBJECT::[Ace].[DeviceCertificateSuccessor] TO [AceDeviceGateway];
/* SECURITY-STUB (item 6, Bill 2026-11-30): link, tier and development-host administration is granted to the device
   gateway role only until an AceCommander administration role exists. Replace these seven grants in hardening (draft 11
   adds the registration purge, an AceCommander housekeeping job; draft 12 adds tier retirement, T2). G18: the
   development-host marker is set from AceCommander's device-administration page. */
GRANT EXECUTE ON OBJECT::[Ace].[CreateHostOrganizationLink] TO [AceDeviceGateway];
GRANT EXECUTE ON OBJECT::[Ace].[SetHostOrganizationLinkStatus] TO [AceDeviceGateway];
GRANT EXECUTE ON OBJECT::[Ace].[SetDeviceInstallationOrganization] TO [AceDeviceGateway];
GRANT EXECUTE ON OBJECT::[Ace].[DefineOrganizationTier] TO [AceDeviceGateway];
GRANT EXECUTE ON OBJECT::[Ace].[SetHostDevelopmentHost] TO [AceDeviceGateway];
GRANT EXECUTE ON OBJECT::[Ace].[PurgeExpiredDeviceRegistrations] TO [AceDeviceGateway];
GRANT EXECUTE ON OBJECT::[Ace].[RetireOrganizationTier] TO [AceDeviceGateway];
GO
