/*
  V00039 (DRAFT 12, 2026-12-01; not in the repository, not applied anywhere): organization onboarding in AceCommander.
  Bill's go "Yes, write draft 12" (coordinator relay, 2026-12-01; Decisions-20261201.md, second batch).
  D26  Organizations and hosts are created from templates kept in AceCommander, as Provisional. The template's identity
       is recorded in each new row's provenance (Ace.OrganizationFactProvenance, OriginKind 'Template', V00031). The
       provisioning status is a dated, append-only history: Provisional -> Confirmed or Abandoned (both final).
       PROPOSED SHAPE (by V6): what Provisional restricts, and who confirms, is AceCommander's.
  D25  As Bill changed it: existing users sign in with user ID and password (no device authorization grant; nothing here);
       an organization hands out join codes; an existing user joins in a separate step (JoinOrganizationByCode); a new
       person may enter several codes at registration and is joined then (JoinOrganizationsAtRegistration).
       Decided by Bill (2026-12-01): a registration with some bad codes still registers, joins the good codes and
       reports each bad one.
  Join codes are stored only as an HMAC-SHA256 keyed with a pepper AceCommander holds (proposed SecretName
  AceCommander.<Tier>.JoinCodePepper; a new secret, Bill to create). A person belongs to an organization at most once
  (UX_Ace_Membership_PersonOrganization, V00031), so joining is idempotent.
  Like V00038, this script only creates objects. THROW 63594-63599, plus 63531 and 63449 as in V00038.
  Grants are SECURITY-STUB grants to AceDeviceGateway, as in V00038, until an AceCommander administration role exists.
*/
SET NOCOUNT ON;
SET XACT_ABORT ON;

IF OBJECT_ID(N'Ace.RetireOrganizationTier', N'P') IS NULL
   OR NOT EXISTS (SELECT 1 FROM sys.indexes WHERE [name] = N'UX_Ace_Membership_PersonOrganization' AND [object_id] = OBJECT_ID(N'Ace.Membership'))
    THROW 63599, N'V00039 requires draft 12 V00031-V00038.', 1;
GO

/* ---------- D26: provisioning status of template-created organizations and hosts ---------- */
CREATE TABLE [Ace].[OrganizationEntityProvisioningState]
(
    [OwnerUserId] uniqueidentifier NULL,
    [OwnerOrganizationId] uniqueidentifier NULL,
    [CreatedByUserId] uniqueidentifier NOT NULL,
    [ProvisioningStateId] uniqueidentifier NOT NULL,
    [EntityId] uniqueidentifier NOT NULL,
    [StatusCode] varchar(16) COLLATE Latin1_General_100_BIN2 NOT NULL,
    [EffectiveFromUtc] datetime2(7) NOT NULL,
    [RecordedAtUtc] datetime2(7) NOT NULL,
    CONSTRAINT [PK_Ace_OrganizationEntityProvisioningState] PRIMARY KEY ([ProvisioningStateId]),
    CONSTRAINT [FK_Ace_OrganizationEntityProvisioningState_Entity] FOREIGN KEY ([EntityId]) REFERENCES [Ace].[OrganizationEntity] ([EntityId]),
    CONSTRAINT [FK_Ace_OrganizationEntityProvisioningState_OwnerUser] FOREIGN KEY ([OwnerUserId]) REFERENCES [Ace].[User] ([UserId]),
    CONSTRAINT [FK_Ace_OrganizationEntityProvisioningState_OwnerOrganization] FOREIGN KEY ([OwnerOrganizationId]) REFERENCES [Ace].[Organization] ([OrganizationId]),
    CONSTRAINT [FK_Ace_OrganizationEntityProvisioningState_CreatedBy] FOREIGN KEY ([CreatedByUserId]) REFERENCES [Ace].[User] ([UserId]),
    CONSTRAINT [UQ_Ace_OrganizationEntityProvisioningState_Effective] UNIQUE ([EntityId], [EffectiveFromUtc]),
    CONSTRAINT [CK_Ace_OrganizationEntityProvisioningState_Status] CHECK ([StatusCode] IN ('Provisional', 'Confirmed', 'Abandoned')),
    CONSTRAINT [CK_Ace_OrganizationEntityProvisioningState_Owner] CHECK (([OwnerUserId] IS NOT NULL AND [OwnerOrganizationId] IS NULL) OR ([OwnerUserId] IS NULL AND [OwnerOrganizationId] IS NOT NULL)),
    CONSTRAINT [CK_Ace_OrganizationEntityProvisioningState_Times] CHECK ([EffectiveFromUtc] >= [RecordedAtUtc])
);
GO

/* ---------- D25: join codes ---------- */
CREATE TABLE [Ace].[OrganizationJoinCode]
(
    [OwnerUserId] uniqueidentifier NULL,
    [OwnerOrganizationId] uniqueidentifier NULL,
    [CreatedByUserId] uniqueidentifier NOT NULL,
    [OrganizationJoinCodeId] uniqueidentifier NOT NULL,
    [OrganizationId] uniqueidentifier NOT NULL,
    /* HMAC-SHA256 of the code, keyed with AceCommander's join-code pepper; the database never sees the code. */
    [JoinCodeHmac] binary(32) NOT NULL,
    [CreatedAtUtc] datetime2(7) NOT NULL,
    [ExpiresAtUtc] datetime2(7) NULL,
    [MaxUses] int NULL,
    CONSTRAINT [PK_Ace_OrganizationJoinCode] PRIMARY KEY ([OrganizationJoinCodeId]),
    CONSTRAINT [UQ_Ace_OrganizationJoinCode_Hmac] UNIQUE ([JoinCodeHmac]),
    CONSTRAINT [FK_Ace_OrganizationJoinCode_Organization] FOREIGN KEY ([OrganizationId]) REFERENCES [Ace].[Organization] ([OrganizationId]),
    CONSTRAINT [FK_Ace_OrganizationJoinCode_OwnerOrganization] FOREIGN KEY ([OwnerOrganizationId]) REFERENCES [Ace].[Organization] ([OrganizationId]),
    CONSTRAINT [FK_Ace_OrganizationJoinCode_OwnerUser] FOREIGN KEY ([OwnerUserId]) REFERENCES [Ace].[User] ([UserId]),
    CONSTRAINT [FK_Ace_OrganizationJoinCode_CreatedBy] FOREIGN KEY ([CreatedByUserId]) REFERENCES [Ace].[User] ([UserId]),
    CONSTRAINT [CK_Ace_OrganizationJoinCode_Owner] CHECK ([OwnerUserId] IS NULL AND [OwnerOrganizationId] = [OrganizationId]),
    CONSTRAINT [CK_Ace_OrganizationJoinCode_Id] CHECK ([OrganizationJoinCodeId] <> '00000000-0000-0000-0000-000000000000'),
    CONSTRAINT [CK_Ace_OrganizationJoinCode_Expiry] CHECK ([ExpiresAtUtc] IS NULL OR [ExpiresAtUtc] > [CreatedAtUtc]),
    CONSTRAINT [CK_Ace_OrganizationJoinCode_MaxUses] CHECK ([MaxUses] IS NULL OR [MaxUses] > 0)
);

/* A join code's revocation: at most one, never withdrawn. */
CREATE TABLE [Ace].[OrganizationJoinCodeRevocation]
(
    [OwnerUserId] uniqueidentifier NULL,
    [OwnerOrganizationId] uniqueidentifier NULL,
    [CreatedByUserId] uniqueidentifier NOT NULL,
    [OrganizationJoinCodeId] uniqueidentifier NOT NULL,
    [RevokedAtUtc] datetime2(7) NOT NULL,
    CONSTRAINT [PK_Ace_OrganizationJoinCodeRevocation] PRIMARY KEY ([OrganizationJoinCodeId]),
    CONSTRAINT [FK_Ace_OrganizationJoinCodeRevocation_Code] FOREIGN KEY ([OrganizationJoinCodeId]) REFERENCES [Ace].[OrganizationJoinCode] ([OrganizationJoinCodeId]),
    CONSTRAINT [FK_Ace_OrganizationJoinCodeRevocation_OwnerOrganization] FOREIGN KEY ([OwnerOrganizationId]) REFERENCES [Ace].[Organization] ([OrganizationId]),
    CONSTRAINT [FK_Ace_OrganizationJoinCodeRevocation_OwnerUser] FOREIGN KEY ([OwnerUserId]) REFERENCES [Ace].[User] ([UserId]),
    CONSTRAINT [FK_Ace_OrganizationJoinCodeRevocation_CreatedBy] FOREIGN KEY ([CreatedByUserId]) REFERENCES [Ace].[User] ([UserId]),
    CONSTRAINT [CK_Ace_OrganizationJoinCodeRevocation_Owner] CHECK ([OwnerUserId] IS NULL AND [OwnerOrganizationId] IS NOT NULL)
);

/* One row per membership a join code created. A code is used once per person (UQ), and the membership it created is
   named, so an audit can tell code-made memberships from others. */
CREATE TABLE [Ace].[OrganizationJoinCodeRedemption]
(
    [OwnerUserId] uniqueidentifier NULL,
    [OwnerOrganizationId] uniqueidentifier NULL,
    [CreatedByUserId] uniqueidentifier NOT NULL,
    [OrganizationJoinCodeRedemptionId] uniqueidentifier NOT NULL,
    [OrganizationJoinCodeId] uniqueidentifier NOT NULL,
    [PersonId] uniqueidentifier NOT NULL,
    [MembershipId] uniqueidentifier NOT NULL,
    [RedeemedAtUtc] datetime2(7) NOT NULL,
    CONSTRAINT [PK_Ace_OrganizationJoinCodeRedemption] PRIMARY KEY ([OrganizationJoinCodeRedemptionId]),
    CONSTRAINT [UQ_Ace_OrganizationJoinCodeRedemption_Person] UNIQUE ([OrganizationJoinCodeId], [PersonId]),
    CONSTRAINT [FK_Ace_OrganizationJoinCodeRedemption_Code] FOREIGN KEY ([OrganizationJoinCodeId]) REFERENCES [Ace].[OrganizationJoinCode] ([OrganizationJoinCodeId]),
    CONSTRAINT [FK_Ace_OrganizationJoinCodeRedemption_Person] FOREIGN KEY ([PersonId]) REFERENCES [Ace].[Person] ([PersonId]),
    CONSTRAINT [FK_Ace_OrganizationJoinCodeRedemption_Membership] FOREIGN KEY ([MembershipId]) REFERENCES [Ace].[Membership] ([MembershipId]),
    CONSTRAINT [FK_Ace_OrganizationJoinCodeRedemption_OwnerOrganization] FOREIGN KEY ([OwnerOrganizationId]) REFERENCES [Ace].[Organization] ([OrganizationId]),
    CONSTRAINT [FK_Ace_OrganizationJoinCodeRedemption_OwnerUser] FOREIGN KEY ([OwnerUserId]) REFERENCES [Ace].[User] ([UserId]),
    CONSTRAINT [FK_Ace_OrganizationJoinCodeRedemption_CreatedBy] FOREIGN KEY ([CreatedByUserId]) REFERENCES [Ace].[User] ([UserId]),
    CONSTRAINT [CK_Ace_OrganizationJoinCodeRedemption_Owner] CHECK ([OwnerUserId] IS NULL AND [OwnerOrganizationId] IS NOT NULL)
);

/* The codes a person enters at registration (one call, several codes). */
CREATE TYPE [Ace].[JoinCodeHmacList] AS TABLE ([JoinCodeHmac] binary(32) NOT NULL PRIMARY KEY);
GO

CREATE TRIGGER [Ace].[TR_OrganizationEntityProvisioningState_AppendOnly] ON [Ace].[OrganizationEntityProvisioningState]
AFTER UPDATE, DELETE AS
BEGIN
    SET NOCOUNT ON;
    IF EXISTS (SELECT 1 FROM deleted) THROW 63598, N'Onboarding rows are append-only.', 1;
END;
GO
CREATE TRIGGER [Ace].[TR_OrganizationJoinCode_AppendOnly] ON [Ace].[OrganizationJoinCode]
AFTER UPDATE, DELETE AS
BEGIN
    SET NOCOUNT ON;
    IF EXISTS (SELECT 1 FROM deleted) THROW 63598, N'Onboarding rows are append-only.', 1;
END;
GO
CREATE TRIGGER [Ace].[TR_OrganizationJoinCodeRevocation_AppendOnly] ON [Ace].[OrganizationJoinCodeRevocation]
AFTER UPDATE, DELETE AS
BEGIN
    SET NOCOUNT ON;
    IF EXISTS (SELECT 1 FROM deleted) THROW 63598, N'Onboarding rows are append-only.', 1;
END;
GO
CREATE TRIGGER [Ace].[TR_OrganizationJoinCodeRedemption_AppendOnly] ON [Ace].[OrganizationJoinCodeRedemption]
AFTER UPDATE, DELETE AS
BEGIN
    SET NOCOUNT ON;
    IF EXISTS (SELECT 1 FROM deleted) THROW 63598, N'Onboarding rows are append-only.', 1;
END;
GO

/* D26: an organization or host's provisioning status at @At (no row: it was not created from a template). */
CREATE FUNCTION [Ace].[OrganizationEntityProvisioningAt] (@EntityId uniqueidentifier, @At datetime2(7))
RETURNS TABLE
AS RETURN
    SELECT TOP (1) s.EntityId, s.StatusCode, s.EffectiveFromUtc
    FROM Ace.OrganizationEntityProvisioningState AS s
    WHERE s.EntityId = @EntityId AND s.EffectiveFromUtc <= @At
    ORDER BY s.EffectiveFromUtc DESC;
GO

/* D26: creates an organization and a host from an AceCommander template, both Provisional, and the host's Owner link
   to the organization with @LinkStatusCode (Planned or Active; a claim needs Active, 63521 in V00038). AceCommander
   mints the three IDs, so a retry with the same IDs and values is an ExactReplay; the same IDs with other values are
   refused (63596). Each new row gets a Philote and an Ace.OrganizationFactProvenance row with OriginKind 'Template'
   and the template's identity; the principal is the creating user's Philote. The organization's provenance and entity
   rows are owned by the creating user (the organization does not exist yet); everything else is owned by the new
   organization. One transaction. On a first call there are two result sets: CreateHostOrganizationLink's, then this
   procedure's own (the last one). */
CREATE PROCEDURE [Ace].[CreateProvisionalOrganizationAndHost]
    @OrganizationId uniqueidentifier, @OrganizationEntityTypeCode varchar(32), @OrganizationDisplayName nvarchar(256),
    @HostId uniqueidentifier, @HostDisplayName nvarchar(256), @HostOrganizationLinkId uniqueidentifier, @LinkStatusCode varchar(16),
    @TemplateId uniqueidentifier, @TemplateRevision nvarchar(64), @TemplateSchemaVersion nvarchar(64),
    @TemplateVocabularyVersion nvarchar(64), @TemplateContentHash binary(32), @SourceReference nvarchar(512),
    @CreatedByUserId uniqueidentifier
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;
    DECLARE @now datetime2(7) = SYSUTCDATETIME();
    DECLARE @principal uniqueidentifier = (SELECT PhiloteId FROM Ace.[User] WHERE UserId = @CreatedByUserId);
    IF @OrganizationId IS NULL OR @HostId IS NULL OR @HostOrganizationLinkId IS NULL OR @CreatedByUserId IS NULL OR @principal IS NULL
       OR @OrganizationId = @HostId OR @OrganizationId = @HostOrganizationLinkId OR @HostId = @HostOrganizationLinkId
       OR ISNULL(@OrganizationEntityTypeCode, '') NOT IN ('Organization', 'Household')
       OR @OrganizationDisplayName IS NULL OR LEN(@OrganizationDisplayName) = 0 OR @HostDisplayName IS NULL OR LEN(@HostDisplayName) = 0
       OR ISNULL(@LinkStatusCode, '') NOT IN ('Planned', 'Active')
       OR @TemplateId IS NULL OR @TemplateRevision IS NULL OR LEN(@TemplateRevision) = 0 OR @TemplateSchemaVersion IS NULL OR LEN(@TemplateSchemaVersion) = 0
       OR @TemplateVocabularyVersion IS NULL OR LEN(@TemplateVocabularyVersion) = 0 OR @TemplateContentHash IS NULL
       OR @SourceReference IS NULL OR LEN(@SourceReference) = 0
        THROW 63449, N'Provisional onboarding refused: missing or invalid value.', 1;
    DECLARE @disposition nvarchar(16);
    BEGIN TRANSACTION;
        DECLARE @oFound bit = 0, @hFound bit = 0, @lFound bit = 0;
        SELECT @oFound = 1 FROM Ace.Organization WITH (UPDLOCK, HOLDLOCK) WHERE OrganizationId = @OrganizationId;
        SELECT @hFound = 1 FROM Ace.Host WITH (UPDLOCK, HOLDLOCK) WHERE HostId = @HostId;
        SELECT @lFound = 1 FROM Ace.HostOrganizationLink WITH (UPDLOCK, HOLDLOCK)
        WHERE HostOrganizationLinkId = @HostOrganizationLinkId AND HostId = @HostId AND OrganizationId = @OrganizationId AND LinkKindCode = 'Owner';
        IF @oFound = 1 OR @hFound = 1 OR @lFound = 1 OR EXISTS (SELECT 1 FROM ATAPUtilities.Philote WHERE PhiloteId IN (@OrganizationId, @HostId, @HostOrganizationLinkId))
        BEGIN
            IF @oFound = 1 AND @hFound = 1 AND @lFound = 1
               AND EXISTS (SELECT 1 FROM Ace.Organization WHERE OrganizationId = @OrganizationId AND DisplayName = @OrganizationDisplayName AND EntityTypeCode = @OrganizationEntityTypeCode)
               AND EXISTS (SELECT 1 FROM Ace.Host WHERE HostId = @HostId AND DisplayName = @HostDisplayName)
               AND EXISTS (SELECT 1 FROM Ace.OrganizationFactProvenance WHERE PhiloteId = @OrganizationId AND OriginKind = 'Template'
                           AND TemplateId = @TemplateId AND TemplateContentHash = @TemplateContentHash)
                SET @disposition = N'ExactReplay';
            ELSE
                THROW 63596, N'Onboarding refused: an ID is already used with other values.', 1;
        END
        ELSE
        BEGIN
            /* The organization: Philote, provenance and entity owned by the creating user; the organization owns itself. */
            INSERT INTO ATAPUtilities.Philote (PhiloteId, AdditionalIdsStub) VALUES (@OrganizationId, NULL);
            INSERT INTO Ace.OrganizationFactProvenance (OwnerUserId, OwnerOrganizationId, CreatedByUserId, PhiloteId, PrincipalId, SourceReference, OccurredAtUtc, RecordedAtUtc, OriginKind,
                TemplateId, TemplateRevision, TemplateSchemaVersion, TemplateVocabularyVersion, TemplateContentHash)
            VALUES (@CreatedByUserId, NULL, @CreatedByUserId, @OrganizationId, @principal, @SourceReference, @now, @now, 'Template',
                @TemplateId, @TemplateRevision, @TemplateSchemaVersion, @TemplateVocabularyVersion, @TemplateContentHash);
            INSERT INTO Ace.OrganizationEntity (OwnerUserId, OwnerOrganizationId, CreatedByUserId, EntityId, EntityTypeCode)
            VALUES (@CreatedByUserId, NULL, @CreatedByUserId, @OrganizationId, @OrganizationEntityTypeCode);
            INSERT INTO Ace.Organization (OwnerUserId, OwnerOrganizationId, CreatedByUserId, OrganizationId, EntityTypeCode, DisplayName, DefaultMemberRoleId)
            VALUES (NULL, @OrganizationId, @CreatedByUserId, @OrganizationId, @OrganizationEntityTypeCode, @OrganizationDisplayName, NULL);
            /* The host, owned by the new organization. */
            INSERT INTO ATAPUtilities.Philote (PhiloteId, AdditionalIdsStub) VALUES (@HostId, NULL);
            INSERT INTO Ace.OrganizationFactProvenance (OwnerUserId, OwnerOrganizationId, CreatedByUserId, PhiloteId, PrincipalId, SourceReference, OccurredAtUtc, RecordedAtUtc, OriginKind,
                TemplateId, TemplateRevision, TemplateSchemaVersion, TemplateVocabularyVersion, TemplateContentHash)
            VALUES (NULL, @OrganizationId, @CreatedByUserId, @HostId, @principal, @SourceReference, @now, @now, 'Template',
                @TemplateId, @TemplateRevision, @TemplateSchemaVersion, @TemplateVocabularyVersion, @TemplateContentHash);
            INSERT INTO Ace.OrganizationEntity (OwnerUserId, OwnerOrganizationId, CreatedByUserId, EntityId, EntityTypeCode)
            VALUES (NULL, @OrganizationId, @CreatedByUserId, @HostId, 'Host');
            INSERT INTO Ace.Host (OwnerUserId, OwnerOrganizationId, CreatedByUserId, HostId, DisplayName)
            VALUES (NULL, @OrganizationId, @CreatedByUserId, @HostId, @HostDisplayName);
            /* Both start Provisional. */
            INSERT INTO Ace.OrganizationEntityProvisioningState (OwnerUserId, OwnerOrganizationId, CreatedByUserId, ProvisioningStateId, EntityId, StatusCode, EffectiveFromUtc, RecordedAtUtc)
            VALUES (NULL, @OrganizationId, @CreatedByUserId, NEWID(), @OrganizationId, 'Provisional', @now, @now),
                   (NULL, @OrganizationId, @CreatedByUserId, NEWID(), @HostId, 'Provisional', @now, @now);
            /* The host's Owner link (V00038; its own transaction nests inside this one). */
            EXEC Ace.CreateHostOrganizationLink @HostOrganizationLinkId, @HostId, @OrganizationId, 'Owner', @LinkStatusCode, NULL, NULL, @SourceReference, @CreatedByUserId;
            SET @disposition = N'Created';
        END;
    COMMIT TRANSACTION;
    SELECT @disposition AS Disposition, @OrganizationId AS OrganizationId, @HostId AS HostId, @HostOrganizationLinkId AS HostOrganizationLinkId;
END;
GO

/* D26: ends an organization's or host's Provisional state: Confirmed or Abandoned, both final (63597 otherwise). The
   same status again is Unchanged. Only entities created by CreateProvisionalOrganizationAndHost have a status. */
CREATE PROCEDURE [Ace].[SetOrganizationEntityProvisioning]
    @EntityId uniqueidentifier, @StatusCode varchar(16), @RecordedByUserId uniqueidentifier
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;
    IF @EntityId IS NULL OR @RecordedByUserId IS NULL OR ISNULL(@StatusCode, '') NOT IN ('Confirmed', 'Abandoned')
       OR NOT EXISTS (SELECT 1 FROM Ace.[User] WHERE UserId = @RecordedByUserId)
        THROW 63449, N'Provisioning change refused: missing or invalid value.', 1;
    DECLARE @now datetime2(7) = SYSUTCDATETIME();
    BEGIN TRANSACTION;
        DECLARE @latest varchar(16), @latestFrom datetime2(7), @ownerUser uniqueidentifier, @ownerOrganization uniqueidentifier;
        SELECT TOP (1) @latest = StatusCode, @latestFrom = EffectiveFromUtc, @ownerUser = OwnerUserId, @ownerOrganization = OwnerOrganizationId
        FROM Ace.OrganizationEntityProvisioningState WITH (UPDLOCK, HOLDLOCK) WHERE EntityId = @EntityId ORDER BY EffectiveFromUtc DESC;
        IF @latest = @StatusCode
        BEGIN
            COMMIT TRANSACTION;
            SELECT N'Unchanged' AS Disposition, @latest AS StatusCode;
            RETURN;
        END;
        IF ISNULL(@latest, '') <> 'Provisional'
            THROW 63597, N'Provisioning change refused: only a Provisional organization or host can be confirmed or abandoned.', 1;
        DECLARE @at datetime2(7) = CASE WHEN @now <= @latestFrom THEN DATEADD(NANOSECOND, 100, @latestFrom) ELSE @now END;
        INSERT INTO Ace.OrganizationEntityProvisioningState (OwnerUserId, OwnerOrganizationId, CreatedByUserId, ProvisioningStateId, EntityId, StatusCode, EffectiveFromUtc, RecordedAtUtc)
        VALUES (@ownerUser, @ownerOrganization, @RecordedByUserId, NEWID(), @EntityId, @StatusCode, @at, @now);
    COMMIT TRANSACTION;
    SELECT N'Changed' AS Disposition, @StatusCode AS StatusCode;
END;
GO

/* D25: an organization hands out a join code. AceCommander mints @OrganizationJoinCodeId and computes @JoinCodeHmac.
   A retry with the same values is an ExactReplay; the same ID or HMAC with other values is refused (63596). */
CREATE PROCEDURE [Ace].[CreateOrganizationJoinCode]
    @OrganizationJoinCodeId uniqueidentifier, @OrganizationId uniqueidentifier, @JoinCodeHmac binary(32),
    @ExpiresAtUtc datetime2(7) = NULL, @MaxUses int = NULL, @CreatedByUserId uniqueidentifier
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;
    DECLARE @now datetime2(7) = SYSUTCDATETIME();
    IF @OrganizationJoinCodeId IS NULL OR @OrganizationJoinCodeId = '00000000-0000-0000-0000-000000000000'
       OR @OrganizationId IS NULL OR @JoinCodeHmac IS NULL OR @CreatedByUserId IS NULL
       OR (@ExpiresAtUtc IS NOT NULL AND @ExpiresAtUtc <= @now) OR (@MaxUses IS NOT NULL AND @MaxUses < 1)
       OR NOT EXISTS (SELECT 1 FROM Ace.Organization WHERE OrganizationId = @OrganizationId)
       OR NOT EXISTS (SELECT 1 FROM Ace.[User] WHERE UserId = @CreatedByUserId)
        THROW 63449, N'Join code refused: missing or invalid value.', 1;
    DECLARE @disposition nvarchar(16);
    BEGIN TRANSACTION;
        DECLARE @eId uniqueidentifier, @eOrganization uniqueidentifier, @eHmac binary(32), @eExpires datetime2(7), @eMax int;
        SELECT @eId = OrganizationJoinCodeId, @eOrganization = OrganizationId, @eHmac = JoinCodeHmac, @eExpires = ExpiresAtUtc, @eMax = MaxUses
        FROM Ace.OrganizationJoinCode WITH (UPDLOCK, HOLDLOCK) WHERE OrganizationJoinCodeId = @OrganizationJoinCodeId OR JoinCodeHmac = @JoinCodeHmac;
        IF @eId IS NOT NULL
        BEGIN
            IF @eId <> @OrganizationJoinCodeId OR @eOrganization <> @OrganizationId OR @eHmac <> @JoinCodeHmac
               OR ISNULL(@eExpires, '9999-12-31') <> ISNULL(@ExpiresAtUtc, '9999-12-31') OR ISNULL(@eMax, 0) <> ISNULL(@MaxUses, 0)
                THROW 63596, N'Onboarding refused: an ID is already used with other values.', 1;
            SET @disposition = N'ExactReplay';
        END
        ELSE
        BEGIN
            INSERT INTO Ace.OrganizationJoinCode (OwnerUserId, OwnerOrganizationId, CreatedByUserId, OrganizationJoinCodeId, OrganizationId, JoinCodeHmac, CreatedAtUtc, ExpiresAtUtc, MaxUses)
            VALUES (NULL, @OrganizationId, @CreatedByUserId, @OrganizationJoinCodeId, @OrganizationId, @JoinCodeHmac, @now, @ExpiresAtUtc, @MaxUses);
            SET @disposition = N'Created';
        END;
    COMMIT TRANSACTION;
    SELECT @disposition AS Disposition, @OrganizationJoinCodeId AS OrganizationJoinCodeId;
END;
GO

/* D25: revokes a join code (permanent). The same revocation again is an ExactReplay. */
CREATE PROCEDURE [Ace].[RevokeOrganizationJoinCode]
    @OrganizationJoinCodeId uniqueidentifier, @RevokedByUserId uniqueidentifier
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;
    IF @OrganizationJoinCodeId IS NULL OR @RevokedByUserId IS NULL OR NOT EXISTS (SELECT 1 FROM Ace.[User] WHERE UserId = @RevokedByUserId)
        THROW 63449, N'Join code refused: missing or invalid value.', 1;
    DECLARE @now datetime2(7) = SYSUTCDATETIME();
    DECLARE @disposition nvarchar(16), @organization uniqueidentifier;
    BEGIN TRANSACTION;
        SELECT @organization = OrganizationId FROM Ace.OrganizationJoinCode WITH (UPDLOCK, HOLDLOCK) WHERE OrganizationJoinCodeId = @OrganizationJoinCodeId;
        IF @organization IS NULL THROW 63449, N'Join code refused: missing or invalid value.', 1;
        IF EXISTS (SELECT 1 FROM Ace.OrganizationJoinCodeRevocation WITH (UPDLOCK, HOLDLOCK) WHERE OrganizationJoinCodeId = @OrganizationJoinCodeId)
            SET @disposition = N'ExactReplay';
        ELSE
        BEGIN
            INSERT INTO Ace.OrganizationJoinCodeRevocation (OwnerUserId, OwnerOrganizationId, CreatedByUserId, OrganizationJoinCodeId, RevokedAtUtc)
            VALUES (NULL, @organization, @RevokedByUserId, @OrganizationJoinCodeId, @now);
            SET @disposition = N'Revoked';
        END;
    COMMIT TRANSACTION;
    SELECT @disposition AS Disposition, @OrganizationJoinCodeId AS OrganizationJoinCodeId;
END;
GO

/* D25, internal: joins @PersonId to the organization of the join code @JoinCodeHmac, inside the caller's transaction.
   Outcome: Joined, AlreadyMember (no use counted), or Refused with 63595 (unknown, expired, revoked or used up). A new
   membership is a Philote with a provenance row (Manual; the principal is the user's Philote) owned by the organization;
   it is the person's primary membership when it is their first. */
CREATE PROCEDURE [Ace].[JoinPersonByCode]
    @PersonId uniqueidentifier, @UserId uniqueidentifier, @JoinCodeHmac binary(32), @SourceReference nvarchar(512),
    @Outcome nvarchar(16) OUTPUT, @OrganizationId uniqueidentifier OUTPUT, @RefusalNumber int OUTPUT
AS
BEGIN
    SET NOCOUNT ON;
    IF @@TRANCOUNT = 0 THROW 63531, N'JoinPersonByCode must run inside the caller''s transaction.', 1;
    DECLARE @now datetime2(7) = SYSUTCDATETIME();
    DECLARE @codeId uniqueidentifier, @expires datetime2(7), @maxUses int;
    SET @Outcome = NULL; SET @OrganizationId = NULL; SET @RefusalNumber = NULL;
    SELECT @codeId = OrganizationJoinCodeId, @OrganizationId = OrganizationId, @expires = ExpiresAtUtc, @maxUses = MaxUses
    FROM Ace.OrganizationJoinCode WITH (UPDLOCK, HOLDLOCK) WHERE JoinCodeHmac = @JoinCodeHmac;
    IF @codeId IS NULL OR (@expires IS NOT NULL AND @expires <= @now)
       OR EXISTS (SELECT 1 FROM Ace.OrganizationJoinCodeRevocation WHERE OrganizationJoinCodeId = @codeId)
       OR (@maxUses IS NOT NULL AND (SELECT COUNT(*) FROM Ace.OrganizationJoinCodeRedemption WITH (UPDLOCK, HOLDLOCK) WHERE OrganizationJoinCodeId = @codeId) >= @maxUses)
       /* A code works once per person: someone who left the organization needs a new code (no raw 2627). */
       OR (NOT EXISTS (SELECT 1 FROM Ace.Membership WHERE PersonId = @PersonId AND OrganizationId = @OrganizationId)
           AND EXISTS (SELECT 1 FROM Ace.OrganizationJoinCodeRedemption WITH (UPDLOCK, HOLDLOCK) WHERE OrganizationJoinCodeId = @codeId AND PersonId = @PersonId))
    BEGIN
        SET @Outcome = N'Refused'; SET @RefusalNumber = 63595; SET @OrganizationId = NULL;
        RETURN;
    END;
    IF EXISTS (SELECT 1 FROM Ace.Membership WITH (UPDLOCK, HOLDLOCK) WHERE PersonId = @PersonId AND OrganizationId = @OrganizationId)
    BEGIN
        SET @Outcome = N'AlreadyMember';
        RETURN;
    END;
    DECLARE @membership uniqueidentifier = NEWID();
    DECLARE @principal uniqueidentifier = (SELECT PhiloteId FROM Ace.[User] WHERE UserId = @UserId);
    DECLARE @primary bit = CASE WHEN EXISTS (SELECT 1 FROM Ace.Membership WHERE PersonId = @PersonId) THEN 0 ELSE 1 END;
    INSERT INTO ATAPUtilities.Philote (PhiloteId, AdditionalIdsStub) VALUES (@membership, NULL);
    INSERT INTO Ace.OrganizationFactProvenance (OwnerUserId, OwnerOrganizationId, CreatedByUserId, PhiloteId, PrincipalId, SourceReference, OccurredAtUtc, RecordedAtUtc, OriginKind)
    VALUES (NULL, @OrganizationId, @UserId, @membership, @principal, @SourceReference, @now, @now, 'Manual');
    INSERT INTO Ace.Membership (OwnerUserId, OwnerOrganizationId, CreatedByUserId, MembershipId, PersonId, OrganizationId, IsPrimary, MembershipKindCode)
    VALUES (NULL, @OrganizationId, @UserId, @membership, @PersonId, @OrganizationId, @primary, 'Unspecified');
    INSERT INTO Ace.OrganizationJoinCodeRedemption (OwnerUserId, OwnerOrganizationId, CreatedByUserId, OrganizationJoinCodeRedemptionId, OrganizationJoinCodeId, PersonId, MembershipId, RedeemedAtUtc)
    VALUES (NULL, @OrganizationId, @UserId, NEWID(), @codeId, @PersonId, @membership, @now);
    SET @Outcome = N'Joined';
END;
GO

/* D25, the separate step for an existing, signed-in user: joins the organization of one code. The user must have a
   person (63594). A bad code is refused (63595). */
CREATE PROCEDURE [Ace].[JoinOrganizationByCode]
    @UserId uniqueidentifier, @JoinCodeHmac binary(32), @SourceReference nvarchar(512)
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;
    IF @UserId IS NULL OR @JoinCodeHmac IS NULL OR @SourceReference IS NULL OR LEN(@SourceReference) = 0
        THROW 63449, N'Join code refused: missing or invalid value.', 1;
    DECLARE @person uniqueidentifier, @found bit = 0;
    SELECT @found = 1, @person = PersonId FROM Ace.[User] WHERE UserId = @UserId;
    IF @found = 0 THROW 63449, N'Join code refused: missing or invalid value.', 1;
    IF @person IS NULL THROW 63594, N'Join refused: the user has no person record.', 1;
    DECLARE @outcome nvarchar(16), @organization uniqueidentifier, @refusal int;
    BEGIN TRANSACTION;
        EXEC Ace.JoinPersonByCode @person, @UserId, @JoinCodeHmac, @SourceReference, @outcome OUTPUT, @organization OUTPUT, @refusal OUTPUT;
        IF @outcome = N'Refused' THROW 63595, N'Join code refused: it is unknown, expired, revoked or used up.', 1;
    COMMIT TRANSACTION;
    SELECT @outcome AS Disposition, @organization AS OrganizationId;
END;
GO

/* D25 at registration: called by AceCommander's registration request right after it has created the user (name, email,
   emailed code, Philote ID). If the user has no person yet, creates it (ClaimStatusCode Self, owned by the user) and
   links it. Then joins every good code. Decided by Bill (2026-12-01): bad codes do not refuse the registration;
   result 1 is the person, result 2 has one row per code with its outcome (Joined, AlreadyMember or Refused, with the
   refusal number 63595). One transaction. */
CREATE PROCEDURE [Ace].[JoinOrganizationsAtRegistration]
    @UserId uniqueidentifier, @PersonDisplayName nvarchar(256), @JoinCodes [Ace].[JoinCodeHmacList] READONLY,
    @SourceReference nvarchar(512)
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;
    IF @UserId IS NULL OR @SourceReference IS NULL OR LEN(@SourceReference) = 0
        THROW 63449, N'Join code refused: missing or invalid value.', 1;
    DECLARE @now datetime2(7) = SYSUTCDATETIME();
    DECLARE @results TABLE (JoinCodeHmac binary(32) NOT NULL PRIMARY KEY, Outcome nvarchar(16) NOT NULL, OrganizationId uniqueidentifier NULL, RefusalNumber int NULL);
    DECLARE @person uniqueidentifier, @principal uniqueidentifier, @found bit = 0, @personCreated bit = 0;
    BEGIN TRANSACTION;
        SELECT @found = 1, @person = PersonId, @principal = PhiloteId FROM Ace.[User] WITH (UPDLOCK, HOLDLOCK) WHERE UserId = @UserId;
        IF @found = 0 THROW 63449, N'Join code refused: missing or invalid value.', 1;
        IF @person IS NULL
        BEGIN
            IF @PersonDisplayName IS NULL OR LEN(@PersonDisplayName) = 0
                THROW 63449, N'Join code refused: missing or invalid value.', 1;
            SET @person = NEWID();
            INSERT INTO ATAPUtilities.Philote (PhiloteId, AdditionalIdsStub) VALUES (@person, NULL);
            INSERT INTO Ace.OrganizationFactProvenance (OwnerUserId, OwnerOrganizationId, CreatedByUserId, PhiloteId, PrincipalId, SourceReference, OccurredAtUtc, RecordedAtUtc, OriginKind)
            VALUES (@UserId, NULL, @UserId, @person, @principal, @SourceReference, @now, @now, 'Manual');
            INSERT INTO Ace.OrganizationEntity (OwnerUserId, OwnerOrganizationId, CreatedByUserId, EntityId, EntityTypeCode)
            VALUES (@UserId, NULL, @UserId, @person, 'Person');
            INSERT INTO Ace.Person (OwnerUserId, OwnerOrganizationId, CreatedByUserId, PersonId, DisplayName, ClaimStatusCode)
            VALUES (@UserId, NULL, @UserId, @person, @PersonDisplayName, 'Self');
            UPDATE Ace.[User] SET PersonId = @person WHERE UserId = @UserId;
            SET @personCreated = 1;
        END;
        DECLARE @code binary(32), @outcome nvarchar(16), @organization uniqueidentifier, @refusal int;
        DECLARE code_cursor CURSOR LOCAL FAST_FORWARD FOR SELECT JoinCodeHmac FROM @JoinCodes ORDER BY JoinCodeHmac;
        OPEN code_cursor;
        FETCH NEXT FROM code_cursor INTO @code;
        WHILE @@FETCH_STATUS = 0
        BEGIN
            EXEC Ace.JoinPersonByCode @person, @UserId, @code, @SourceReference, @outcome OUTPUT, @organization OUTPUT, @refusal OUTPUT;
            INSERT INTO @results (JoinCodeHmac, Outcome, OrganizationId, RefusalNumber) VALUES (@code, @outcome, @organization, @refusal);
            FETCH NEXT FROM code_cursor INTO @code;
        END;
        CLOSE code_cursor; DEALLOCATE code_cursor;
    COMMIT TRANSACTION;
    SELECT @person AS PersonId, @personCreated AS PersonCreated;
    SELECT JoinCodeHmac, Outcome, OrganizationId, RefusalNumber FROM @results ORDER BY JoinCodeHmac;
END;
GO

/* ---------- Grants ---------- */
/* SECURITY-STUB (as in V00038): onboarding is granted to the device gateway role only until an AceCommander
   administration role exists. Replace these grants in hardening. JoinPersonByCode is internal (no grant). */
GRANT EXECUTE ON OBJECT::[Ace].[CreateProvisionalOrganizationAndHost] TO [AceDeviceGateway];
GRANT EXECUTE ON OBJECT::[Ace].[SetOrganizationEntityProvisioning] TO [AceDeviceGateway];
GRANT EXECUTE ON OBJECT::[Ace].[CreateOrganizationJoinCode] TO [AceDeviceGateway];
GRANT EXECUTE ON OBJECT::[Ace].[RevokeOrganizationJoinCode] TO [AceDeviceGateway];
GRANT EXECUTE ON OBJECT::[Ace].[JoinOrganizationByCode] TO [AceDeviceGateway];
GRANT EXECUTE ON OBJECT::[Ace].[JoinOrganizationsAtRegistration] TO [AceDeviceGateway];
GRANT EXECUTE ON TYPE::[Ace].[JoinCodeHmacList] TO [AceDeviceGateway];
GRANT SELECT ON OBJECT::[Ace].[OrganizationEntityProvisioningAt] TO [AceDeviceGateway];
GO
