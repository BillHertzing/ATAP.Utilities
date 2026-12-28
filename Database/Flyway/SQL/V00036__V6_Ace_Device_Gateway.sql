/*
  V00036: ingest receipt, the two gateway roles, the caller binding, and the registry and session gateway procedures.
  Design: Ace-OperationalData-Design.md revision 2, section 5.2, with changes C1, C3 and C5 from the AceCommander
  ingest design (Commander-Ingest-Design.md, 2026-11-29):
  - C1: the caller is passed as explicit parameters (@CertificateSha256, @DeviceInstallationId), as V00032 does.
    AceCommander's certificate listener authenticates the device's client certificate (Device Issuing CA only) and passes
    the SHA-256 of the DER certificate. The database binds it to exactly one installation (Ace.DeviceInstallationCertificate,
    unrevoked and inside its validity dates) and refuses an installation that is not that certificate's. No Windows
    account or SID is used (D28 withdrawn, Bill 2026-11-30). Organization and host still come from the registry, never
    from the payload (V6-DV-006).
  - C3: Ace.ResolveDeviceCaller returns the caller's installation and state.
  - C5: ReceivedByCertificateSha256 records the certificate the device called with.
  - R-V6-8: Ace.DeviceInstallationCertificate is the Device Issuing CA's database (R-PKI-1 section 6).
  - Receipts are unique on IdempotencyKey only (C2): a runtime session's start and end are two uploads of one entity.
  Gateway THROW numbers 63440-63449 map to the ingest API's reason codes; other guards use 63500-63599.
  V6 rebaseline (Bill, 2026-11-30): enrolment and installation status changes are defined in V00038 (K1 removed the keyless
  Ace.RegisterDeviceInstallation; Ace.SetDeviceInstallationStatus is created there with its transition guard); certificate
  issue, renewal and revocation procedures are in V00038.
  Draft 12 (Bill, 2026-12-01): V-1 stores the DER certificate; C2 option A makes the issuing and revoking person
  optional when a device's certificate is the actor; Q-PKI-2 allows each certificate one renewal; C1 answers a
  Reactivating installation like an Enrolled one (63441, retry after Core confirms).
*/
SET NOCOUNT ON;
SET XACT_ABORT ON;

IF OBJECT_ID(N'Ace.DeviceInstallation', N'U') IS NULL THROW 63510, N'V00035 is required.', 1;

/* R-V6-8: the device certificates the Device Issuing CA signed (the CA database, R-PKI-1 section 6). Keyed by the SHA-256
   of the DER certificate, never the SHA-1 thumbprint. Rows are immutable: a renewal is a new row that names the certificate
   it renews (same installation), and a revocation is a row in DeviceInstallationCertificateRevocation. An installation has
   several rows over time, and two overlap during renewal (day 20 to day 30). SubjectPublicKeySha256 is the installation
   key's SHA-256 (Ace.DeviceRegistration, V00038). Written only by Ace.RecordDeviceCertificate and
   Ace.RevokeDeviceCertificate (V00038). */
CREATE TABLE [Ace].[DeviceInstallationCertificate]
(
    [CertificateSha256] binary(32) NOT NULL,
    [SerialNumber] varbinary(20) NOT NULL,
    [DeviceInstallationId] uniqueidentifier NOT NULL,
    [SubjectPublicKeySha256] binary(32) NOT NULL,
    [IssuerCertificateSha256] binary(32) NOT NULL,
    [NotBeforeUtc] datetime2(7) NOT NULL,
    [NotAfterUtc] datetime2(7) NOT NULL,
    [IssuedAtUtc] datetime2(7) NOT NULL,
    /* C2 option A (Bill, 2026-12-01): NULL when the device is the actor, which is a renewal by CSR or an unattended G14
       re-issue. The first issue at approval, and a re-issue more than 90 days after the latest certificate expired, name
       the approving person (Ace.RecordDeviceCertificate, V00038). */
    [IssuedByUserId] uniqueidentifier NULL,
    [RenewedFromCertificateSha256] binary(32) NULL,
    /* V-1 (commander-ingest): the DER certificate, so pickup returns it without re-signing. A certificate is public. */
    [CertificateDer] varbinary(4096) NOT NULL,
    CONSTRAINT [CK_Ace_DeviceInstallationCertificate_Der] CHECK (DATALENGTH([CertificateDer]) BETWEEN 1 AND 4096
        AND CAST(HASHBYTES('SHA2_256', [CertificateDer]) AS binary(32)) = [CertificateSha256]),
    CONSTRAINT [PK_Ace_DeviceInstallationCertificate] PRIMARY KEY ([CertificateSha256]),
    CONSTRAINT [UQ_Ace_DeviceInstallationCertificate_Serial] UNIQUE ([SerialNumber]),
    /* The target of the renewal and receipt foreign keys: a certificate of this installation. */
    CONSTRAINT [UQ_Ace_DeviceInstallationCertificate_Installation] UNIQUE ([CertificateSha256], [DeviceInstallationId]),
    CONSTRAINT [FK_Ace_DeviceInstallationCertificate_Installation] FOREIGN KEY ([DeviceInstallationId]) REFERENCES [Ace].[DeviceInstallation] ([DeviceInstallationId]),
    CONSTRAINT [FK_Ace_DeviceInstallationCertificate_IssuedBy] FOREIGN KEY ([IssuedByUserId]) REFERENCES [Ace].[User] ([UserId]),
    CONSTRAINT [FK_Ace_DeviceInstallationCertificate_RenewedFrom] FOREIGN KEY ([RenewedFromCertificateSha256], [DeviceInstallationId])
        REFERENCES [Ace].[DeviceInstallationCertificate] ([CertificateSha256], [DeviceInstallationId]),
    CONSTRAINT [CK_Ace_DeviceInstallationCertificate_Serial] CHECK (DATALENGTH([SerialNumber]) BETWEEN 1 AND 20),
    CONSTRAINT [CK_Ace_DeviceInstallationCertificate_Dates] CHECK ([NotAfterUtc] > [NotBeforeUtc]),
    CONSTRAINT [CK_Ace_DeviceInstallationCertificate_Renewal] CHECK ([RenewedFromCertificateSha256] IS NULL OR [RenewedFromCertificateSha256] <> [CertificateSha256])
);
CREATE INDEX [IX_Ace_DeviceInstallationCertificate_Installation] ON [Ace].[DeviceInstallationCertificate] ([DeviceInstallationId], [NotAfterUtc]);
/* Q-PKI-2 (Bill, 2026-12-01): a renewal does not revoke the old certificate, which simply expires; the link is the new
   row's RenewedFromCertificateSha256, and each certificate is renewed at most once. RecordDeviceCertificate refuses a
   second renewal first (63586), so this index is only the backstop. Ace.DeviceCertificateSuccessor (V00038) reads it. */
CREATE UNIQUE INDEX [UX_Ace_DeviceInstallationCertificate_RenewedFrom] ON [Ace].[DeviceInstallationCertificate] ([RenewedFromCertificateSha256])
    WHERE [RenewedFromCertificateSha256] IS NOT NULL;

/* A certificate's revocation (at most one; it is never withdrawn). Ingest decides from these rows, not from the CRL.
   C2 option A: a person or a device's certificate revokes, never both. A certificate actor appears when a device's
   confirmation replaces another installation and C4 revokes that installation's certificates. */
CREATE TABLE [Ace].[DeviceInstallationCertificateRevocation]
(
    [CertificateSha256] binary(32) NOT NULL,
    [RevokedAtUtc] datetime2(7) NOT NULL,
    [ReasonCode] varchar(32) COLLATE Latin1_General_100_BIN2 NOT NULL,
    [RevokedByUserId] uniqueidentifier NULL,
    [RevokedByCertificateSha256] binary(32) NULL,
    CONSTRAINT [PK_Ace_DeviceInstallationCertificateRevocation] PRIMARY KEY ([CertificateSha256]),
    CONSTRAINT [FK_Ace_DeviceInstallationCertificateRevocation_Certificate] FOREIGN KEY ([CertificateSha256]) REFERENCES [Ace].[DeviceInstallationCertificate] ([CertificateSha256]),
    CONSTRAINT [FK_Ace_DeviceInstallationCertificateRevocation_RevokedBy] FOREIGN KEY ([RevokedByUserId]) REFERENCES [Ace].[User] ([UserId]),
    CONSTRAINT [FK_Ace_DeviceInstallationCertificateRevocation_RevokedByCertificate] FOREIGN KEY ([RevokedByCertificateSha256]) REFERENCES [Ace].[DeviceInstallationCertificate] ([CertificateSha256]),
    CONSTRAINT [CK_Ace_DeviceInstallationCertificateRevocation_Actor] CHECK (([RevokedByUserId] IS NULL AND [RevokedByCertificateSha256] IS NOT NULL)
        OR ([RevokedByUserId] IS NOT NULL AND [RevokedByCertificateSha256] IS NULL)),
    CONSTRAINT [CK_Ace_DeviceInstallationCertificateRevocation_Reason] CHECK ([ReasonCode] IN ('Unspecified', 'KeyCompromise', 'Superseded', 'CessationOfOperation'))
);
/* C2 option A: a state row's certificate actor (V00035) is a recorded device certificate. It may belong to another
   installation: the confirming device's certificate records the Replaced state of the installation it replaces. */
ALTER TABLE [Ace].[DeviceInstallationState] WITH CHECK ADD CONSTRAINT [FK_Ace_DeviceInstallationState_RecordedByCertificate]
    FOREIGN KEY ([RecordedByCertificateSha256]) REFERENCES [Ace].[DeviceInstallationCertificate] ([CertificateSha256]);
GO
CREATE TRIGGER [Ace].[TR_DeviceInstallationCertificate_AppendOnly] ON [Ace].[DeviceInstallationCertificate]
AFTER UPDATE, DELETE AS
BEGIN
    SET NOCOUNT ON;
    IF EXISTS (SELECT 1 FROM deleted) THROW 63512, N'Device certificate rows are append-only.', 1;
END;
GO
CREATE TRIGGER [Ace].[TR_DeviceInstallationCertificateRevocation_AppendOnly] ON [Ace].[DeviceInstallationCertificateRevocation]
AFTER UPDATE, DELETE AS
BEGIN
    SET NOCOUNT ON;
    IF EXISTS (SELECT 1 FROM deleted) THROW 63512, N'Device certificate rows are append-only.', 1;
END;
GO

CREATE TABLE [Ace].[DeviceIngestReceipt]
(
    [IdempotencyKey] uniqueidentifier NOT NULL,
    [DeviceInstallationId] uniqueidentifier NOT NULL,
    [DeviceDatabaseFileId] uniqueidentifier NULL,
    [EntityTypeId] uniqueidentifier NOT NULL,
    [EntityId] uniqueidentifier NOT NULL,
    [PayloadSha256] binary(32) NOT NULL,
    [ReceivedAtUtc] datetime2(7) NOT NULL,
    [ReceivedByCertificateSha256] binary(32) NOT NULL,
    CONSTRAINT [PK_Ace_DeviceIngestReceipt] PRIMARY KEY ([IdempotencyKey]),
    CONSTRAINT [FK_Ace_DeviceIngestReceipt_Installation] FOREIGN KEY ([DeviceInstallationId]) REFERENCES [Ace].[DeviceInstallation] ([DeviceInstallationId]),
    CONSTRAINT [FK_Ace_DeviceIngestReceipt_File] FOREIGN KEY ([DeviceDatabaseFileId], [DeviceInstallationId]) REFERENCES [Ace].[DeviceDatabaseFile] ([DeviceDatabaseFileId], [DeviceInstallationId]),
    CONSTRAINT [FK_Ace_DeviceIngestReceipt_EntityType] FOREIGN KEY ([EntityTypeId]) REFERENCES [ATAPUtilities].[EntityType] ([EntityTypeId]),
    CONSTRAINT [CK_Ace_DeviceIngestReceipt_Key] CHECK ([IdempotencyKey] <> '00000000-0000-0000-0000-000000000000' AND [EntityId] <> '00000000-0000-0000-0000-000000000000'),
    /* C5: the certificate the device called with, which must be a certificate of the receipt's installation. */
    CONSTRAINT [FK_Ace_DeviceIngestReceipt_Certificate] FOREIGN KEY ([ReceivedByCertificateSha256], [DeviceInstallationId])
        REFERENCES [Ace].[DeviceInstallationCertificate] ([CertificateSha256], [DeviceInstallationId])
);
CREATE INDEX [IX_Ace_DeviceIngestReceipt_Entity] ON [Ace].[DeviceIngestReceipt] ([DeviceInstallationId], [EntityTypeId], [EntityId]);
CREATE INDEX [IX_Ace_DeviceIngestReceipt_Received] ON [Ace].[DeviceIngestReceipt] ([ReceivedAtUtc]);
GO
CREATE TRIGGER [Ace].[TR_DeviceIngestReceipt_AppendOnly] ON [Ace].[DeviceIngestReceipt]
AFTER UPDATE AS
BEGIN
    SET NOCOUNT ON;
    IF EXISTS (SELECT 1 FROM deleted) THROW 63511, N'Ingest receipts are append-only; only age-out deletes them.', 1;
END;
GO

/* EntityType row for runtime sessions (locators are checked by TR_EntityType_ValidateLocator; one row per target table). */
INSERT INTO [ATAPUtilities].[Philote] ([PhiloteId], [AdditionalIdsStub]) VALUES ('548e06d9-4619-46d6-8729-281b0bffe7d3', NULL);
INSERT INTO [ATAPUtilities].[EntityType] ([EntityTypeId], [PhiloteId], [EntityTypeCode], [DisplayName], [Description], [TargetSchemaName], [TargetTableName], [TargetKeyColumnName])
VALUES ('548e06d9-4619-46d6-8729-281b0bffe7d3', '548e06d9-4619-46d6-8729-281b0bffe7d3', N'Ace.RuntimeSession', N'AceOutpost runtime session',
        N'One run of AceOutpost Core on a device, uploaded from the device (its start, then its end).', N'Ace', N'RuntimeSession', N'RuntimeSessionId');
GO

CREATE ROLE [AceDeviceGateway] AUTHORIZATION [dbo];
CREATE ROLE [AceOperationalDataReader] AUTHORIZATION [dbo];
GO

/* The installation that the caller's certificate is bound to, with its current state, only while the certificate is
   unrevoked and inside its validity dates. There is no SID form. */
CREATE FUNCTION [Ace].[DeviceCallerBinding] (@CertificateSha256 binary(32))
RETURNS TABLE
AS RETURN
    SELECT di.DeviceInstallationId, di.HostServiceId, hs.HostId, di.OwnerOrganizationId, di.EnrolledByUserId, di.EnrolledAtUtc,
           c.NotAfterUtc AS CertificateNotAfterUtc,
           (SELECT TOP (1) s.DeviceInstallationStatusCode FROM Ace.DeviceInstallationState AS s
            WHERE s.DeviceInstallationId = di.DeviceInstallationId ORDER BY s.EffectiveAtUtc DESC) AS DeviceInstallationStatusCode
    FROM Ace.DeviceInstallationCertificate AS c
    JOIN Ace.DeviceInstallation AS di ON di.DeviceInstallationId = c.DeviceInstallationId
    JOIN Ace.HostService AS hs ON hs.HostServiceId = di.HostServiceId
    WHERE c.CertificateSha256 = @CertificateSha256
      AND c.NotBeforeUtc <= SYSUTCDATETIME() AND SYSUTCDATETIME() < c.NotAfterUtc
      AND NOT EXISTS (SELECT 1 FROM Ace.DeviceInstallationCertificateRevocation AS r WHERE r.CertificateSha256 = c.CertificateSha256);
GO

/* The refusal for a certificate that DeviceCallerBinding does not bind (Bill, 2026-11-30). A certificate revoked for
   KeyCompromise, CessationOfOperation or Unspecified is final: 63447 (InstallationReplaced) when its installation is
   Replaced, so late rows of a replaced installation keep that answer, otherwise 63448 (InstallationRevoked). An unknown,
   Superseded (an old certificate after a renewal) or out-of-date certificate is 63440, so Core renews or retries. Every
   caller-checked procedure calls this when the binding is empty; it always raises. */
CREATE PROCEDURE [Ace].[RaiseDeviceCallerRefusal]
    @CertificateSha256 binary(32)
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @installation uniqueidentifier;
    SELECT @installation = c.DeviceInstallationId
    FROM Ace.DeviceInstallationCertificateRevocation AS r
    JOIN Ace.DeviceInstallationCertificate AS c ON c.CertificateSha256 = r.CertificateSha256
    WHERE r.CertificateSha256 = @CertificateSha256 AND r.ReasonCode <> 'Superseded';
    IF @installation IS NOT NULL
    BEGIN
        IF (SELECT TOP (1) s.DeviceInstallationStatusCode FROM Ace.DeviceInstallationState AS s
            WHERE s.DeviceInstallationId = @installation ORDER BY s.EffectiveAtUtc DESC) = 'Replaced'
            THROW 63447, N'The installation is replaced or is not the caller''s.', 1;
        THROW 63448, N'The caller''s certificate or its installation is revoked.', 1;
    END;
    THROW 63440, N'The caller''s certificate is unknown, superseded or outside its validity dates.', 1;
END;
GO

/* C3: the installation the caller's certificate is bound to, its state, and the certificate's end of validity. The
   certificate's CN and SAN name the installation AceCommander passed when it recorded the certificate, so no per-call
   CN check is needed. */
CREATE PROCEDURE [Ace].[ResolveDeviceCaller]
    @CertificateSha256 binary(32)
AS
BEGIN
    SET NOCOUNT ON;
    IF @CertificateSha256 IS NULL
        THROW 63449, N'Invalid caller.', 1;
    IF NOT EXISTS (SELECT 1 FROM Ace.DeviceCallerBinding(@CertificateSha256)) EXEC Ace.RaiseDeviceCallerRefusal @CertificateSha256;
    SELECT DeviceInstallationId, HostServiceId, HostId, OwnerOrganizationId, DeviceInstallationStatusCode, CertificateNotAfterUtc
    FROM Ace.DeviceCallerBinding(@CertificateSha256);
END;
GO

/* Device-bound calls: the caller's certificate must be bound to the named installation, and it must be Active. */
CREATE PROCEDURE [Ace].[RegisterDeviceDatabaseFile]
    @CertificateSha256 binary(32), @DeviceInstallationId uniqueidentifier,
    @DeviceDatabaseFileId uniqueidentifier, @FileKindCode varchar(16), @SoftwareProductCode varchar(128), @SchemaVersionText nvarchar(64)
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;
    IF NOT EXISTS (SELECT 1 FROM Ace.DeviceCallerBinding(@CertificateSha256)) EXEC Ace.RaiseDeviceCallerRefusal @CertificateSha256;
    DECLARE @organization uniqueidentifier, @creator uniqueidentifier, @status varchar(16);
    SELECT @organization = OwnerOrganizationId, @creator = EnrolledByUserId, @status = DeviceInstallationStatusCode
    FROM Ace.DeviceCallerBinding(@CertificateSha256) WHERE DeviceInstallationId = @DeviceInstallationId;
    IF @status IS NULL OR @status = 'Replaced' THROW 63447, N'The installation is replaced or is not the caller''s.', 1;
    IF @status IN ('Enrolled', 'Reactivating') THROW 63441, N'The installation is not active yet.', 1;
    IF @status <> 'Active' THROW 63448, N'The installation is revoked, lost or retired.', 1;
    IF @DeviceDatabaseFileId IS NULL OR @DeviceDatabaseFileId = '00000000-0000-0000-0000-000000000000' OR @FileKindCode IS NULL OR @SchemaVersionText IS NULL
        THROW 63449, N'File registration refused: missing or invalid value.', 1;
    BEGIN TRANSACTION;
        DECLARE @existingInstallation uniqueidentifier, @existingKind varchar(16), @existingProduct varchar(128);
        SELECT @existingInstallation = DeviceInstallationId, @existingKind = FileKindCode, @existingProduct = SoftwareProductCode
        FROM Ace.DeviceDatabaseFile WITH (UPDLOCK, HOLDLOCK) WHERE DeviceDatabaseFileId = @DeviceDatabaseFileId;
        IF @existingInstallation IS NOT NULL
        BEGIN
            IF @existingInstallation <> @DeviceInstallationId OR @existingKind <> @FileKindCode OR ISNULL(@existingProduct, '') <> ISNULL(@SoftwareProductCode, '')
                THROW 63443, N'File registration refused: a divergent registration exists for this file.', 1;
            COMMIT TRANSACTION;
            SELECT N'Duplicate' AS Disposition, SYSUTCDATETIME() AS ReceivedAtUtc;
            RETURN;
        END;
        INSERT INTO Ace.DeviceDatabaseFile (OwnerUserId, OwnerOrganizationId, CreatedByUserId, DeviceDatabaseFileId, DeviceInstallationId, FileKindCode, SoftwareProductCode, UserId, SchemaVersionText, RegisteredAtUtc)
        VALUES (NULL, @organization, @creator, @DeviceDatabaseFileId, @DeviceInstallationId, @FileKindCode, @SoftwareProductCode, NULL, @SchemaVersionText, SYSUTCDATETIME());
    COMMIT TRANSACTION;
    SELECT N'Accepted' AS Disposition, SYSUTCDATETIME() AS ReceivedAtUtc;
END;
GO

CREATE PROCEDURE [Ace].[RecordRuntimeSession]
    @CertificateSha256 binary(32), @DeviceInstallationId uniqueidentifier,
    @IdempotencyKey uniqueidentifier, @PayloadSha256 binary(32), @RuntimeSessionId uniqueidentifier,
    @StartedAtUtc datetime2(7), @EndObservedAtUtc datetime2(7), @EndReasonCode varchar(16)
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;
    DECLARE @entityType uniqueidentifier = '548e06d9-4619-46d6-8729-281b0bffe7d3';
    IF NOT EXISTS (SELECT 1 FROM Ace.DeviceCallerBinding(@CertificateSha256)) EXEC Ace.RaiseDeviceCallerRefusal @CertificateSha256;
    DECLARE @organization uniqueidentifier, @creator uniqueidentifier, @status varchar(16);
    SELECT @organization = OwnerOrganizationId, @creator = EnrolledByUserId, @status = DeviceInstallationStatusCode
    FROM Ace.DeviceCallerBinding(@CertificateSha256) WHERE DeviceInstallationId = @DeviceInstallationId;
    IF @status IS NULL OR @status = 'Replaced' THROW 63447, N'The installation is replaced or is not the caller''s.', 1;
    IF @status IN ('Enrolled', 'Reactivating') THROW 63441, N'The installation is not active yet.', 1;
    IF @status <> 'Active' THROW 63448, N'The installation is revoked, lost or retired.', 1;
    IF @IdempotencyKey IS NULL OR @PayloadSha256 IS NULL OR @RuntimeSessionId IS NULL OR @StartedAtUtc IS NULL
       OR @RuntimeSessionId = '00000000-0000-0000-0000-000000000000'
       OR (@EndObservedAtUtc IS NULL AND @EndReasonCode IS NOT NULL) OR (@EndObservedAtUtc IS NOT NULL AND ISNULL(@EndReasonCode, '') NOT IN ('GracefulStop', 'Interrupted'))
        THROW 63449, N'Runtime session refused: missing or invalid value.', 1;
    BEGIN TRANSACTION;
        DECLARE @rInstallation uniqueidentifier, @rHash binary(32), @rEntity uniqueidentifier, @rType uniqueidentifier, @rAt datetime2(7);
        SELECT @rInstallation = DeviceInstallationId, @rHash = PayloadSha256, @rEntity = EntityId, @rType = EntityTypeId, @rAt = ReceivedAtUtc
        FROM Ace.DeviceIngestReceipt WITH (UPDLOCK, HOLDLOCK) WHERE IdempotencyKey = @IdempotencyKey;
        IF @rInstallation IS NOT NULL
        BEGIN
            IF @rInstallation <> @DeviceInstallationId OR @rHash <> @PayloadSha256 OR @rEntity <> @RuntimeSessionId OR @rType <> @entityType
                THROW 63443, N'Upload refused: this idempotency key was used with different content.', 1;
            COMMIT TRANSACTION;
            SELECT N'Duplicate' AS Disposition, @rAt AS ReceivedAtUtc;
            RETURN;
        END;
        DECLARE @sStart datetime2(7), @sEnd datetime2(7), @sReason varchar(16), @sInstallation uniqueidentifier;
        SELECT @sInstallation = DeviceInstallationId, @sStart = StartedAtUtc, @sEnd = EndObservedAtUtc, @sReason = EndReasonCode
        FROM Ace.RuntimeSession WITH (UPDLOCK, HOLDLOCK) WHERE RuntimeSessionId = @RuntimeSessionId;
        IF @sInstallation IS NULL
            INSERT INTO Ace.RuntimeSession (OwnerUserId, OwnerOrganizationId, CreatedByUserId, DeviceInstallationId, RuntimeSessionId, StartedAtUtc, EndObservedAtUtc, EndReasonCode, FirstReceivedAtUtc)
            VALUES (NULL, @organization, @creator, @DeviceInstallationId, @RuntimeSessionId, @StartedAtUtc, @EndObservedAtUtc, @EndReasonCode, SYSUTCDATETIME());
        ELSE
        BEGIN
            IF @sInstallation <> @DeviceInstallationId OR @sStart <> @StartedAtUtc THROW 63446, N'Runtime session refused: it differs from the recorded session.', 1;
            /* Row-level idempotency (the same session may arrive under a new key): a repeated start does nothing;
               an end equal to the stored end does nothing; an end that differs from a stored end is refused. */
            IF @sEnd IS NOT NULL AND @EndObservedAtUtc IS NOT NULL AND (@sEnd <> @EndObservedAtUtc OR @sReason <> @EndReasonCode)
                THROW 63446, N'Runtime session refused: its end is already recorded differently.', 1;
            IF @sEnd IS NULL AND @EndObservedAtUtc IS NOT NULL
                UPDATE Ace.RuntimeSession SET EndObservedAtUtc = @EndObservedAtUtc, EndReasonCode = @EndReasonCode
                WHERE DeviceInstallationId = @DeviceInstallationId AND RuntimeSessionId = @RuntimeSessionId;
        END;
        DECLARE @now datetime2(7) = SYSUTCDATETIME();
        INSERT INTO Ace.DeviceIngestReceipt (IdempotencyKey, DeviceInstallationId, DeviceDatabaseFileId, EntityTypeId, EntityId, PayloadSha256, ReceivedAtUtc, ReceivedByCertificateSha256)
        VALUES (@IdempotencyKey, @DeviceInstallationId, NULL, @entityType, @RuntimeSessionId, @PayloadSha256, @now, @CertificateSha256);
    COMMIT TRANSACTION;
    SELECT N'Accepted' AS Disposition, @now AS ReceivedAtUtc;
END;
GO

GRANT EXECUTE ON OBJECT::[Ace].[ResolveDeviceCaller] TO [AceDeviceGateway];
GRANT EXECUTE ON OBJECT::[Ace].[RegisterDeviceDatabaseFile] TO [AceDeviceGateway];
GRANT EXECUTE ON OBJECT::[Ace].[RecordRuntimeSession] TO [AceDeviceGateway];
