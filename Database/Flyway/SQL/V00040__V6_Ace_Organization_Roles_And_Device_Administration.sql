/*
  V00040 (DRAFT 1, 2026-12-01; not in the repository, not applied anywhere): organization roles and the
  device-administration page's reads. Bill approved V00040 in full (coordinator relay, 2026-12-01): "For 40 the choices
  are yes to both so I say yes to both and implement." That covers (e), the role check in SQL, and the new refusal block.
  V00040 is a forward migration on top of draft 12 (V00031-V00039 are never edited).
    V6-R1  Organization roles: Ace.OrganizationRoleState, a dated, append-only history per organization, person and role
           (Member, Developer, Administrator, Owner; Granted or Revoked). "None" is not stored: it is the absence of any
           granted role. The person must be a member of the organization (63602; also a foreign key to Ace.Membership).
           Ace.OrganizationRolesAt is the read; Ace.SetOrganizationRole the writer. An organization's last Owner cannot be
           revoked (63601). Changes take effect when recorded (no future-dated roles).
    V6-R2  Ace.ReadHostDevelopmentHostHistory: the development-host marker's history, newest first.
    V6-R3  Ace.ReadOrganizationDeviceInventory: the organization's hosts and their installations, with the column names
           AceCommander's device-administration page reads.
    Picker Ace.ReadUserOrganizations: the organizations a user has a role in.
    (e)    Defence in depth: SetHostDevelopmentHost, SetDeviceInstallationStatus (Lost -> Reactivating and every other
           administrator change) and RecordDeviceCertificate's person-approved re-issue check, in SQL, that the acting
           user is an Owner or Administrator of the owning organization (63603). This REDEFINES three V00038 procedures
           with CREATE OR ALTER, so V00040, unlike V00038 and V00039, does not only create objects. Their grants are kept
           (ALTER keeps permissions).
           Signatures: SetHostDevelopmentHost and SetDeviceInstallationStatus take @ActingUserId in place of
           @RecordedByUserId: one user parameter, which is both checked and recorded, so the person checked and the person
           recorded can never differ. It has no default, so a caller that still passes @RecordedByUserId fails (8145 or
           201) instead of skipping the check. RecordDeviceCertificate keeps its signature: @IssuedByUserId already is the
           approving person; a re-issue (disposition Reissued) that names a person is checked. The first certificate
           (Issued) and device-driven renewals and re-issues (no person) are not checked here.
  Refusals: a new block, 63600-63619 (Bill, 2026-12-01; 63530-63599 is nearly used). Used here: 63600 precondition,
  63601 last Owner, 63602 not a member, 63603 the acting user is not an Owner or Administrator of the owning
  organization, 63604 role history is append-only, 63605 only an Owner may grant or revoke Owner or Administrator.
  63606-63619 are free. 63449 (missing or invalid value) is reused as in V00038.
  Grants: SECURITY-STUB grants to AceDeviceGateway, as in V00038 and V00039, until an AceCommander administration role
  exists. Ace.OrganizationRolesAt is also granted, so AceCommander's IOrganizationRoleReader can read it.
*/
SET NOCOUNT ON;
SET XACT_ABORT ON;

IF OBJECT_ID(N'Ace.JoinOrganizationsAtRegistration', N'P') IS NULL
   OR OBJECT_ID(N'Ace.HostDevelopmentHostState', N'U') IS NULL
   OR OBJECT_ID(N'Ace.OrganizationEntityProvisioningAt', N'IF') IS NULL
   OR NOT EXISTS (SELECT 1 FROM sys.indexes WHERE [name] = N'UX_Ace_Membership_PersonOrganization' AND [object_id] = OBJECT_ID(N'Ace.Membership'))
   OR NOT EXISTS (SELECT 1 FROM sys.parameters WHERE [object_id] = OBJECT_ID(N'Ace.SetHostDevelopmentHost') AND [name] = N'@RecordedByUserId')
    THROW 63600, N'V00040 requires draft 12 V00031-V00039.', 1;
GO

/* ---------- V6-R1: organization roles ----------
   One row per change of one role of one person in one organization. The role is held at @At when the latest row for
   (OrganizationId, PersonId, RoleCode) with EffectiveFromUtc <= @At has IsGranted = 1 and the person is a member.
   Owned by the organization; CreatedByUserId is the acting user. */
CREATE TABLE [Ace].[OrganizationRoleState]
(
    [OwnerUserId] uniqueidentifier NULL,
    [OwnerOrganizationId] uniqueidentifier NULL,
    [CreatedByUserId] uniqueidentifier NOT NULL,
    [OrganizationRoleStateId] uniqueidentifier NOT NULL,
    [OrganizationId] uniqueidentifier NOT NULL,
    [PersonId] uniqueidentifier NOT NULL,
    [RoleCode] varchar(16) COLLATE Latin1_General_100_BIN2 NOT NULL,
    [IsGranted] bit NOT NULL,
    [EffectiveFromUtc] datetime2(7) NOT NULL,
    [RecordedAtUtc] datetime2(7) NOT NULL,
    CONSTRAINT [PK_Ace_OrganizationRoleState] PRIMARY KEY ([OrganizationRoleStateId]),
    /* Membership is required: the target is UX_Ace_Membership_PersonOrganization (V00031). */
    CONSTRAINT [FK_Ace_OrganizationRoleState_Membership] FOREIGN KEY ([PersonId], [OrganizationId]) REFERENCES [Ace].[Membership] ([PersonId], [OrganizationId]),
    CONSTRAINT [FK_Ace_OrganizationRoleState_Organization] FOREIGN KEY ([OrganizationId]) REFERENCES [Ace].[Organization] ([OrganizationId]),
    CONSTRAINT [FK_Ace_OrganizationRoleState_Person] FOREIGN KEY ([PersonId]) REFERENCES [Ace].[Person] ([PersonId]),
    CONSTRAINT [FK_Ace_OrganizationRoleState_OwnerUser] FOREIGN KEY ([OwnerUserId]) REFERENCES [Ace].[User] ([UserId]),
    CONSTRAINT [FK_Ace_OrganizationRoleState_OwnerOrganization] FOREIGN KEY ([OwnerOrganizationId]) REFERENCES [Ace].[Organization] ([OrganizationId]),
    CONSTRAINT [FK_Ace_OrganizationRoleState_CreatedBy] FOREIGN KEY ([CreatedByUserId]) REFERENCES [Ace].[User] ([UserId]),
    CONSTRAINT [UQ_Ace_OrganizationRoleState_Effective] UNIQUE ([OrganizationId], [RoleCode], [PersonId], [EffectiveFromUtc]),
    CONSTRAINT [CK_Ace_OrganizationRoleState_Owner] CHECK ([OwnerUserId] IS NULL AND [OwnerOrganizationId] = [OrganizationId]),
    CONSTRAINT [CK_Ace_OrganizationRoleState_Id] CHECK ([OrganizationRoleStateId] <> '00000000-0000-0000-0000-000000000000'),
    CONSTRAINT [CK_Ace_OrganizationRoleState_Role] CHECK ([RoleCode] IN ('Member', 'Developer', 'Administrator', 'Owner')),
    CONSTRAINT [CK_Ace_OrganizationRoleState_Times] CHECK ([EffectiveFromUtc] >= [RecordedAtUtc])
);
GO
CREATE TRIGGER [Ace].[TR_OrganizationRoleState_AppendOnly] ON [Ace].[OrganizationRoleState]
AFTER UPDATE, DELETE AS
BEGIN
    SET NOCOUNT ON;
    IF EXISTS (SELECT 1 FROM deleted) THROW 63604, N'Organization role history rows are append-only.', 1;
END;
GO

/* V6-R1: the roles a user holds in an organization at @At, one row per role code (none: no role). The user's person
   (Ace.User.PersonId) must be a member of the organization. */
CREATE FUNCTION [Ace].[OrganizationRolesAt] (@UserId uniqueidentifier, @OrganizationId uniqueidentifier, @At datetime2(7))
RETURNS TABLE
AS RETURN
    SELECT r.RoleCode
    FROM Ace.[User] AS u
    JOIN Ace.Membership AS m ON m.PersonId = u.PersonId AND m.OrganizationId = @OrganizationId
    CROSS APPLY (VALUES ('Member'), ('Developer'), ('Administrator'), ('Owner')) AS r (RoleCode)
    CROSS APPLY (SELECT TOP (1) s.IsGranted FROM Ace.OrganizationRoleState AS s
                 WHERE s.OrganizationId = @OrganizationId AND s.PersonId = u.PersonId AND s.RoleCode = r.RoleCode
                   AND s.EffectiveFromUtc <= @At
                 ORDER BY s.EffectiveFromUtc DESC) AS cs
    WHERE u.UserId = @UserId AND cs.IsGranted = 1;
GO

/* (e): one row when the user is an Owner or Administrator of the organization at @At. */
CREATE FUNCTION [Ace].[UserAdministersOrganizationAt] (@UserId uniqueidentifier, @OrganizationId uniqueidentifier, @At datetime2(7))
RETURNS TABLE
AS RETURN
    SELECT TOP (1) CAST(1 AS bit) AS Administers
    FROM Ace.OrganizationRolesAt(@UserId, @OrganizationId, @At)
    WHERE RoleCode IN ('Owner', 'Administrator');
GO

/* V6-R1: grants (@IsGranted = 1) or revokes (0) one role of a member. Effective when recorded.
   Who may act (@ActingUserId), at the time of the call:
   - Member or Developer: an Owner or Administrator of the organization (63603);
   - Administrator or Owner: an Owner (63605);
   - the first Owner: while the organization has no Owner, its creator (Ace.Organization.CreatedByUserId) may grant Owner
     to their own person (bootstrap; for an organization made by CreateProvisionalOrganizationAndHost, that is the user
     who made it).
   The person must be a member (63602). Revoking the last Owner is refused (63601); an Owner may revoke their own Owner
   role while another Owner remains. The same value as the current one is Unchanged. */
CREATE PROCEDURE [Ace].[SetOrganizationRole]
    @OrganizationId uniqueidentifier, @PersonId uniqueidentifier, @RoleCode varchar(16), @IsGranted bit,
    @ActingUserId uniqueidentifier
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;
    IF @OrganizationId IS NULL OR @PersonId IS NULL OR @IsGranted IS NULL OR @ActingUserId IS NULL
       OR ISNULL(@RoleCode, '') NOT IN ('Member', 'Developer', 'Administrator', 'Owner')
       OR NOT EXISTS (SELECT 1 FROM Ace.[User] WHERE UserId = @ActingUserId)
       OR NOT EXISTS (SELECT 1 FROM Ace.Organization WHERE OrganizationId = @OrganizationId)
        THROW 63449, N'Role change refused: missing or invalid value.', 1;
    DECLARE @now datetime2(7) = SYSUTCDATETIME();
    BEGIN TRANSACTION;
        /* Serializes role changes of one organization (the key range of UQ_Ace_OrganizationRoleState_Effective). */
        DECLARE @ownerCount int = (SELECT COUNT(*) FROM Ace.OrganizationRoleState AS s WITH (UPDLOCK, HOLDLOCK)
                                   WHERE s.OrganizationId = @OrganizationId AND s.RoleCode = 'Owner'
                                     AND s.EffectiveFromUtc = (SELECT MAX(x.EffectiveFromUtc) FROM Ace.OrganizationRoleState AS x WITH (UPDLOCK, HOLDLOCK)
                                                               WHERE x.OrganizationId = s.OrganizationId AND x.RoleCode = 'Owner' AND x.PersonId = s.PersonId
                                                                 AND x.EffectiveFromUtc <= @now)
                                     AND s.IsGranted = 1
                                     AND EXISTS (SELECT 1 FROM Ace.Membership AS m WHERE m.PersonId = s.PersonId AND m.OrganizationId = s.OrganizationId));
        DECLARE @actingPerson uniqueidentifier = (SELECT PersonId FROM Ace.[User] WHERE UserId = @ActingUserId);
        DECLARE @actingIsOwner bit = CASE WHEN EXISTS (SELECT 1 FROM Ace.OrganizationRolesAt(@ActingUserId, @OrganizationId, @now) WHERE RoleCode = 'Owner') THEN 1 ELSE 0 END;
        DECLARE @actingAdministers bit = CASE WHEN EXISTS (SELECT 1 FROM Ace.UserAdministersOrganizationAt(@ActingUserId, @OrganizationId, @now)) THEN 1 ELSE 0 END;
        DECLARE @bootstrap bit = CASE WHEN @ownerCount = 0 AND @RoleCode = 'Owner' AND @IsGranted = 1 AND @PersonId = @actingPerson
                                       AND EXISTS (SELECT 1 FROM Ace.Organization WHERE OrganizationId = @OrganizationId AND CreatedByUserId = @ActingUserId)
                                      THEN 1 ELSE 0 END;
        IF @bootstrap = 0
        BEGIN
            IF @RoleCode IN ('Owner', 'Administrator') AND @actingIsOwner = 0
            BEGIN
                IF @actingAdministers = 0
                    THROW 63603, N'Refused: the acting user is not an Owner or Administrator of the owning organization.', 1;
                THROW 63605, N'Role change refused: only an Owner may grant or revoke Owner or Administrator.', 1;
            END;
            IF @actingAdministers = 0
                THROW 63603, N'Refused: the acting user is not an Owner or Administrator of the owning organization.', 1;
        END;
        IF NOT EXISTS (SELECT 1 FROM Ace.Membership WITH (UPDLOCK, HOLDLOCK) WHERE PersonId = @PersonId AND OrganizationId = @OrganizationId)
            THROW 63602, N'Role change refused: the person is not a member of the organization.', 1;
        DECLARE @latestGranted bit, @latestFrom datetime2(7);
        SELECT TOP (1) @latestGranted = IsGranted, @latestFrom = EffectiveFromUtc
        FROM Ace.OrganizationRoleState WITH (UPDLOCK, HOLDLOCK)
        WHERE OrganizationId = @OrganizationId AND PersonId = @PersonId AND RoleCode = @RoleCode
        ORDER BY EffectiveFromUtc DESC;
        IF ISNULL(@latestGranted, 0) = @IsGranted
        BEGIN
            COMMIT TRANSACTION;
            SELECT N'Unchanged' AS Disposition, @RoleCode AS RoleCode, @IsGranted AS IsGranted, @latestFrom AS EffectiveFromUtc;
            RETURN;
        END;
        IF @RoleCode = 'Owner' AND @IsGranted = 0 AND @ownerCount <= 1
            THROW 63601, N'Role change refused: the organization''s last Owner cannot be revoked.', 1;
        DECLARE @at datetime2(7) = CASE WHEN @latestFrom IS NOT NULL AND @now <= @latestFrom THEN DATEADD(NANOSECOND, 100, @latestFrom) ELSE @now END;
        INSERT INTO Ace.OrganizationRoleState (OwnerUserId, OwnerOrganizationId, CreatedByUserId, OrganizationRoleStateId, OrganizationId, PersonId, RoleCode, IsGranted, EffectiveFromUtc, RecordedAtUtc)
        VALUES (NULL, @OrganizationId, @ActingUserId, NEWID(), @OrganizationId, @PersonId, @RoleCode, @IsGranted, @at, @now);
    COMMIT TRANSACTION;
    SELECT N'Changed' AS Disposition, @RoleCode AS RoleCode, @IsGranted AS IsGranted, @at AS EffectiveFromUtc;
END;
GO

/* Picker: the organizations a user holds a role in now, one row per organization and role code. An organization where
   the user is a member with no role is not listed. */
CREATE PROCEDURE [Ace].[ReadUserOrganizations]
    @UserId uniqueidentifier
AS
BEGIN
    SET NOCOUNT ON;
    IF @UserId IS NULL THROW 63449, N'Organization read refused: missing value.', 1;
    DECLARE @now datetime2(7) = SYSUTCDATETIME();
    SELECT o.OrganizationId, o.DisplayName, r.RoleCode
    FROM Ace.[User] AS u
    JOIN Ace.Membership AS m ON m.PersonId = u.PersonId
    JOIN Ace.Organization AS o ON o.OrganizationId = m.OrganizationId
    CROSS APPLY Ace.OrganizationRolesAt(@UserId, m.OrganizationId, @now) AS r
    WHERE u.UserId = @UserId
    ORDER BY o.DisplayName, o.OrganizationId, r.RoleCode;
END;
GO

/* ---------- V6-R2: the development-host marker's history ----------
   Every row for the host, including future-dated ones, newest EffectiveFromUtc first. RecordedByDisplayName is the
   display name of the recording user's person; NULL when that user has no person. An unknown host gives no rows. */
CREATE PROCEDURE [Ace].[ReadHostDevelopmentHostHistory]
    @HostId uniqueidentifier
AS
BEGIN
    SET NOCOUNT ON;
    IF @HostId IS NULL THROW 63449, N'History read refused: missing value.', 1;
    SELECT s.IsDevelopmentHost, s.EffectiveFromUtc, s.RecordedAtUtc, p.DisplayName AS RecordedByDisplayName
    FROM Ace.HostDevelopmentHostState AS s
    LEFT JOIN Ace.[User] AS u ON u.UserId = s.CreatedByUserId
    LEFT JOIN Ace.Person AS p ON p.PersonId = u.PersonId
    WHERE s.HostId = @HostId
    ORDER BY s.EffectiveFromUtc DESC;
END;
GO

/* ---------- V6-R3: the organization's device inventory at @At (NULL: now) ----------
   Result 1, hosts: every host with a link to the organization that is Active at @At (Ace.ActiveHostOrganizationLink's
   rule), including hosts with no installations.
   - RelationshipCode: the link kind, Owner or SharedWith.
   - ProvisioningCode: the D26 status at @At (Provisional, Confirmed, Abandoned), or 'None' when the host was not made
     from a template.
   - IsDevelopmentHost: the marker at @At. PendingIsDevelopmentHost and PendingEffectiveFromUtc: the next future-dated
     change after @At, NULL when there is none.
   Result 2, installations: every installation of those hosts enrolled by @At, whatever its status (Replaced and Retired
   ones included).
   - IsClaimedByOrganization: 1 when the installation's owning organization (the one that claimed and enrolled it) is
     @OrganizationId. An organization the host is only shared with sees the installation with 0.
   - TierName, TierLevelCode: the registered tier name and level. TierIsDevelopmentOnly, TierIsRetired: from the owning
     organization's tier of that name and level (retired by @At).
   - DeviceInstallationStatusCode: the status at @At.
   - CurrentCertificateNotAfterUtc: the latest NotAfter of a certificate issued by @At, inside its dates at @At and not
     revoked by @At (NULL when none); LastCertificateNotAfterUtc: the latest NotAfter of any certificate issued by @At;
     HasKeyCompromise: a KeyCompromise revocation by @At.
   - CurrentLicense*: the current license (the latest recorded by @At) for @OrganizationId only; another organization's
     license is never shown. NULL when none.
   - LatestAceOutpostVersionText: the latest version recorded by @At. */
CREATE PROCEDURE [Ace].[ReadOrganizationDeviceInventory]
    @OrganizationId uniqueidentifier, @At datetime2(7) = NULL
AS
BEGIN
    SET NOCOUNT ON;
    IF @OrganizationId IS NULL THROW 63449, N'Inventory read refused: missing value.', 1;
    IF @At IS NULL SET @At = SYSUTCDATETIME();
    DECLARE @hosts TABLE (HostId uniqueidentifier NOT NULL PRIMARY KEY, RelationshipCode varchar(16) NOT NULL);
    INSERT INTO @hosts (HostId, RelationshipCode)
    SELECT x.HostId, x.LinkKindCode
    FROM (SELECT l.HostId, l.LinkKindCode,
                 ROW_NUMBER() OVER (PARTITION BY l.HostId ORDER BY CASE l.LinkKindCode WHEN 'Owner' THEN 0 ELSE 1 END, l.CreatedAtUtc DESC) AS rn
          FROM Ace.HostOrganizationLink AS l
          CROSS APPLY (SELECT TOP (1) s.StatusCode FROM Ace.HostOrganizationLinkState AS s
                       WHERE s.HostOrganizationLinkId = l.HostOrganizationLinkId AND s.EffectiveFromUtc <= @At
                       ORDER BY s.EffectiveFromUtc DESC) AS cs
          WHERE l.OrganizationId = @OrganizationId AND cs.StatusCode = 'Active'
            AND l.ValidFromUtc <= @At AND (l.ValidToUtc IS NULL OR @At < l.ValidToUtc)) AS x
    WHERE x.rn = 1;

    SELECT hk.HostId, ho.DisplayName, hk.RelationshipCode,
           CAST(ISNULL(pv.StatusCode, 'None') AS varchar(16)) AS ProvisioningCode,
           dv.IsDevelopmentHost,
           pd.IsDevelopmentHost AS PendingIsDevelopmentHost, pd.EffectiveFromUtc AS PendingEffectiveFromUtc
    FROM @hosts AS hk
    JOIN Ace.Host AS ho ON ho.HostId = hk.HostId
    CROSS APPLY Ace.HostDevelopmentHostAt(hk.HostId, @At) AS dv
    OUTER APPLY Ace.OrganizationEntityProvisioningAt(hk.HostId, @At) AS pv
    OUTER APPLY (SELECT TOP (1) f.IsDevelopmentHost, f.EffectiveFromUtc FROM Ace.HostDevelopmentHostState AS f
                 WHERE f.HostId = hk.HostId AND f.EffectiveFromUtc > @At ORDER BY f.EffectiveFromUtc ASC) AS pd
    ORDER BY ho.DisplayName, hk.HostId;

    SELECT di.DeviceInstallationId, hs.HostId,
           CAST(CASE WHEN di.OwnerOrganizationId = @OrganizationId THEN 1 ELSE 0 END AS bit) AS IsClaimedByOrganization,
           CAST(r.TierName AS nvarchar(64)) AS TierName, di.TierCode AS TierLevelCode,
           CAST(ISNULL(t.IsDevelopmentHostOnly, 0) AS bit) AS TierIsDevelopmentOnly,
           CAST(CASE WHEN EXISTS (SELECT 1 FROM Ace.OrganizationTierRetirement AS tr
                                  WHERE tr.OrganizationTierId = t.OrganizationTierId AND tr.RetiredAtUtc <= @At) THEN 1 ELSE 0 END AS bit) AS TierIsRetired,
           st.DeviceInstallationStatusCode,
           (SELECT MAX(c.NotAfterUtc) FROM Ace.DeviceInstallationCertificate AS c
            WHERE c.DeviceInstallationId = di.DeviceInstallationId AND c.IssuedAtUtc <= @At
              AND c.NotBeforeUtc <= @At AND @At < c.NotAfterUtc
              AND NOT EXISTS (SELECT 1 FROM Ace.DeviceInstallationCertificateRevocation AS cr
                              WHERE cr.CertificateSha256 = c.CertificateSha256 AND cr.RevokedAtUtc <= @At)) AS CurrentCertificateNotAfterUtc,
           (SELECT MAX(c.NotAfterUtc) FROM Ace.DeviceInstallationCertificate AS c
            WHERE c.DeviceInstallationId = di.DeviceInstallationId AND c.IssuedAtUtc <= @At) AS LastCertificateNotAfterUtc,
           CAST(CASE WHEN EXISTS (SELECT 1 FROM Ace.DeviceInstallationCertificateRevocation AS kr
                                  JOIN Ace.DeviceInstallationCertificate AS kc ON kc.CertificateSha256 = kr.CertificateSha256
                                  WHERE kc.DeviceInstallationId = di.DeviceInstallationId AND kr.ReasonCode = 'KeyCompromise'
                                    AND kr.RevokedAtUtc <= @At) THEN 1 ELSE 0 END AS bit) AS HasKeyCompromise,
           lt.TierName AS CurrentLicenseTierName,
           lt.IsDevelopmentHostOnly AS CurrentLicenseIsDevelopmentOnly,
           cl.LicenseExpiresAtUtc AS CurrentLicenseExpiresUtc,
           ver.AceOutpostVersionText AS LatestAceOutpostVersionText
    FROM @hosts AS hk
    JOIN Ace.HostService AS hs ON hs.HostId = hk.HostId
    JOIN Ace.DeviceInstallation AS di ON di.HostServiceId = hs.HostServiceId
    JOIN Ace.DeviceRegistration AS r ON r.DeviceInstallationId = di.DeviceInstallationId
    CROSS APPLY (SELECT TOP (1) s.DeviceInstallationStatusCode FROM Ace.DeviceInstallationState AS s
                 WHERE s.DeviceInstallationId = di.DeviceInstallationId AND s.EffectiveAtUtc <= @At
                 ORDER BY s.EffectiveAtUtc DESC) AS st
    LEFT JOIN Ace.OrganizationTier AS t ON t.OrganizationId = di.OwnerOrganizationId AND t.TierCode = di.TierCode
                                        AND t.TierName = r.TierName COLLATE Latin1_General_100_BIN2
    OUTER APPLY (SELECT l.DeviceInstallationLicenseId, l.LicenseExpiresAtUtc
                 FROM Ace.DeviceInstallationCurrentLicense(di.DeviceInstallationId, @At) AS l
                 WHERE l.OrganizationId = @OrganizationId) AS cl
    LEFT JOIN Ace.DeviceInstallationLicense AS dl ON dl.DeviceInstallationLicenseId = cl.DeviceInstallationLicenseId
    LEFT JOIN Ace.OrganizationTier AS lt ON lt.OrganizationTierId = dl.OrganizationTierId
    OUTER APPLY (SELECT TOP (1) v.AceOutpostVersionText FROM Ace.DeviceInstallationVersion AS v
                 WHERE v.DeviceInstallationId = di.DeviceInstallationId AND v.RecordedAtUtc <= @At
                 ORDER BY v.RecordedAtUtc DESC) AS ver
    WHERE di.EnrolledAtUtc <= @At
    ORDER BY hs.HostId, di.TierCode, di.EnrolledAtUtc DESC, di.DeviceInstallationId;
END;
GO

/* ---------- (e): the role check in the page's write procedures (redefinitions of V00038) ---------- */

/* As V00038 (T4, G18), plus (e): the acting user must be an Owner or Administrator, now, of an organization whose Owner
   link to the host is Active now (63603), checked before anything else is read, so a refused caller learns nothing. The
   acting user is recorded as the row's CreatedByUserId. Signature change: @RecordedByUserId becomes @ActingUserId. */
CREATE OR ALTER PROCEDURE [Ace].[SetHostDevelopmentHost]
    @HostId uniqueidentifier, @IsDevelopmentHost bit, @ActingUserId uniqueidentifier, @EffectiveFromUtc datetime2(7) = NULL
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;
    DECLARE @now datetime2(7) = SYSUTCDATETIME();
    IF @HostId IS NULL OR @IsDevelopmentHost IS NULL OR @ActingUserId IS NULL
       OR NOT EXISTS (SELECT 1 FROM Ace.[User] WHERE UserId = @ActingUserId)
        THROW 63449, N'Development host marker refused: missing or invalid value.', 1;
    IF @EffectiveFromUtc IS NULL SET @EffectiveFromUtc = @now;
    ELSE IF @EffectiveFromUtc < @now THROW 63557, N'Link status refused: the time is in the past.', 1;
    BEGIN TRANSACTION;
        IF NOT EXISTS (SELECT 1 FROM Ace.ActiveHostOrganizationLink(@HostId, @now) AS l
                       CROSS APPLY Ace.UserAdministersOrganizationAt(@ActingUserId, l.OrganizationId, @now) AS a
                       WHERE l.LinkKindCode = 'Owner')
            THROW 63603, N'Refused: the acting user is not an Owner or Administrator of the owning organization.', 1;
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
        VALUES (@ownerUser, @ownerOrganization, @ActingUserId, NEWID(), @HostId, @IsDevelopmentHost, @EffectiveFromUtc, @now);
    COMMIT TRANSACTION;
    SELECT N'Changed' AS Disposition, @IsDevelopmentHost AS IsDevelopmentHost, @EffectiveFromUtc AS EffectiveFromUtc;
END;
GO

/* As V00038 (R-V6-1, C1), plus (e): the acting user must be an Owner or Administrator, now, of the installation's
   owning organization (63603), checked before the status is read. Applies to every change made here, including
   Lost -> Reactivating. Signature change: @RecordedByUserId becomes @ActingUserId, which the state row records. */
CREATE OR ALTER PROCEDURE [Ace].[SetDeviceInstallationStatus]
    @DeviceInstallationId uniqueidentifier, @DeviceInstallationStatusCode varchar(16), @ActingUserId uniqueidentifier
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;
    IF @DeviceInstallationId IS NULL OR @DeviceInstallationStatusCode IS NULL OR @ActingUserId IS NULL
       OR NOT EXISTS (SELECT 1 FROM Ace.DeviceInstallationStatus WHERE DeviceInstallationStatusCode = @DeviceInstallationStatusCode)
        THROW 63449, N'Status change refused: missing or invalid value.', 1;
    IF @DeviceInstallationStatusCode = 'Replaced'
        THROW 63533, N'Status change refused: Replaced is set only when a confirmed license activates the replacement.', 1;
    DECLARE @now datetime2(7) = SYSUTCDATETIME();
    BEGIN TRANSACTION;
        DECLARE @owner uniqueidentifier;
        SELECT @owner = OwnerOrganizationId FROM Ace.DeviceInstallation WITH (UPDLOCK, HOLDLOCK) WHERE DeviceInstallationId = @DeviceInstallationId;
        IF @owner IS NULL OR NOT EXISTS (SELECT 1 FROM Ace.UserAdministersOrganizationAt(@ActingUserId, @owner, @now))
            THROW 63603, N'Refused: the acting user is not an Owner or Administrator of the owning organization.', 1;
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
        EXEC Ace.AppendDeviceInstallationState @DeviceInstallationId, @DeviceInstallationStatusCode, @ActingUserId;
    COMMIT TRANSACTION;
    SELECT N'Changed' AS Disposition, @DeviceInstallationStatusCode AS DeviceInstallationStatusCode;
END;
GO

/* As V00038 (R-V6-8, draft 12), plus (e): a re-issue approved by a person (no @RenewedFromCertificateSha256, earlier
   certificates exist, @IssuedByUserId given; disposition Reissued) needs that person to be an Owner or Administrator,
   now, of the installation's owning organization (63603). Signature unchanged. Not checked here: the first certificate
   (Issued, at claim approval), renewals, and re-issues without a person (the 90-day rule, 63588). */
CREATE OR ALTER PROCEDURE [Ace].[RecordDeviceCertificate]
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
        DECLARE @found bit = 0, @owner uniqueidentifier;
        SELECT @found = 1, @owner = OwnerOrganizationId FROM Ace.DeviceInstallation WHERE DeviceInstallationId = @DeviceInstallationId;
        IF @found = 0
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
                /* (e): a person-approved re-issue needs an Owner or Administrator of the owning organization. */
                IF @IssuedByUserId IS NOT NULL
                   AND NOT EXISTS (SELECT 1 FROM Ace.UserAdministersOrganizationAt(@IssuedByUserId, @owner, @now))
                    THROW 63603, N'Refused: the acting user is not an Owner or Administrator of the owning organization.', 1;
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

/* ---------- Grants ---------- */
/* SECURITY-STUB (as in V00038 and V00039): granted to the device gateway role until an AceCommander administration role
   exists. The three redefined procedures keep their V00038 grants. UserAdministersOrganizationAt is internal. */
GRANT SELECT ON OBJECT::[Ace].[OrganizationRolesAt] TO [AceDeviceGateway];
GRANT EXECUTE ON OBJECT::[Ace].[SetOrganizationRole] TO [AceDeviceGateway];
GRANT EXECUTE ON OBJECT::[Ace].[ReadUserOrganizations] TO [AceDeviceGateway];
GRANT EXECUTE ON OBJECT::[Ace].[ReadHostDevelopmentHostHistory] TO [AceDeviceGateway];
GRANT EXECUTE ON OBJECT::[Ace].[ReadOrganizationDeviceInventory] TO [AceDeviceGateway];
GO
