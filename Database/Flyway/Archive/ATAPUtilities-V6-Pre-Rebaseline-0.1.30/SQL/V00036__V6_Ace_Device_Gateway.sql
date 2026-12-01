/*
  V00036: ingest receipt, the two gateway roles, the caller binding, and the registry and session gateway procedures.
  Design: Ace-OperationalData-Design.md revision 2, section 5.2, with changes C1, C3 and C5 from the AceCommander
  ingest design (Commander-Ingest-Design.md, 2026-11-29):
  - C1: the caller is passed as explicit parameters (@HostId, @CallerPrincipalSid, @DeviceInstallationId), as V00032 does.
    AceCommander authenticates the device and passes its host and Windows SID; the database binds that SID to exactly one
    AceOutpost host service (Ace.HostService.ServiceAccountSid) and refuses an installation that is not that service's.
    Organization and host still come from the registry, never from the payload (V6-DV-006).
  - C3: Ace.ResolveDeviceCaller returns the caller's installation and state.
  - C5: ReceivedByPrincipalSid records the device's SID.
  - Receipts are unique on IdempotencyKey only (C2): a runtime session's start and end are two uploads of one entity.
  Gateway THROW numbers 63440-63449 map to the ingest API's reason codes; other guards use 63500-63599.
*/
SET NOCOUNT ON;
SET XACT_ABORT ON;

IF OBJECT_ID(N'Ace.DeviceInstallation', N'U') IS NULL THROW 63510, N'V00035 is required.', 1;

CREATE TABLE [Ace].[DeviceIngestReceipt]
(
    [IdempotencyKey] uniqueidentifier NOT NULL,
    [DeviceInstallationId] uniqueidentifier NOT NULL,
    [DeviceDatabaseFileId] uniqueidentifier NULL,
    [EntityTypeId] uniqueidentifier NOT NULL,
    [EntityId] uniqueidentifier NOT NULL,
    [PayloadSha256] binary(32) NOT NULL,
    [ReceivedAtUtc] datetime2(7) NOT NULL,
    [ReceivedByPrincipalSid] varbinary(85) NOT NULL,
    CONSTRAINT [PK_Ace_DeviceIngestReceipt] PRIMARY KEY ([IdempotencyKey]),
    CONSTRAINT [FK_Ace_DeviceIngestReceipt_Installation] FOREIGN KEY ([DeviceInstallationId]) REFERENCES [Ace].[DeviceInstallation] ([DeviceInstallationId]),
    CONSTRAINT [FK_Ace_DeviceIngestReceipt_File] FOREIGN KEY ([DeviceDatabaseFileId], [DeviceInstallationId]) REFERENCES [Ace].[DeviceDatabaseFile] ([DeviceDatabaseFileId], [DeviceInstallationId]),
    CONSTRAINT [FK_Ace_DeviceIngestReceipt_EntityType] FOREIGN KEY ([EntityTypeId]) REFERENCES [ATAPUtilities].[EntityType] ([EntityTypeId]),
    CONSTRAINT [CK_Ace_DeviceIngestReceipt_Key] CHECK ([IdempotencyKey] <> '00000000-0000-0000-0000-000000000000' AND [EntityId] <> '00000000-0000-0000-0000-000000000000'),
    CONSTRAINT [CK_Ace_DeviceIngestReceipt_Sid] CHECK (DATALENGTH([ReceivedByPrincipalSid]) BETWEEN 1 AND 85)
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

/* The installations of the AceOutpost host service that the caller's SID is bound to, each with its current state. */
CREATE FUNCTION [Ace].[DeviceCallerBinding] (@HostId uniqueidentifier, @CallerPrincipalSid varbinary(85))
RETURNS TABLE
AS RETURN
    SELECT di.DeviceInstallationId, di.HostServiceId, hs.HostId, di.OwnerOrganizationId, di.EnrolledByUserId, di.EnrolledAtUtc,
           (SELECT TOP (1) s.DeviceInstallationStatusCode FROM Ace.DeviceInstallationState AS s
            WHERE s.DeviceInstallationId = di.DeviceInstallationId ORDER BY s.EffectiveAtUtc DESC) AS DeviceInstallationStatusCode
    FROM Ace.HostService AS hs
    JOIN Ace.DeviceInstallation AS di ON di.HostServiceId = hs.HostServiceId
    WHERE hs.HostId = @HostId AND hs.ServiceAccountSid = @CallerPrincipalSid;
GO

/* C3: the caller's current installation (the latest enrolled on its host service) and its state. */
CREATE PROCEDURE [Ace].[ResolveDeviceCaller]
    @HostId uniqueidentifier, @CallerPrincipalSid varbinary(85)
AS
BEGIN
    SET NOCOUNT ON;
    IF @HostId IS NULL OR @CallerPrincipalSid IS NULL OR DATALENGTH(@CallerPrincipalSid) NOT BETWEEN 1 AND 85
        THROW 63449, N'Invalid caller.', 1;
    IF NOT EXISTS (SELECT 1 FROM Ace.DeviceCallerBinding(@HostId, @CallerPrincipalSid))
        THROW 63440, N'Caller is not bound to an AceOutpost host service.', 1;
    SELECT TOP (1) DeviceInstallationId, HostServiceId, HostId, OwnerOrganizationId, DeviceInstallationStatusCode
    FROM Ace.DeviceCallerBinding(@HostId, @CallerPrincipalSid)
    ORDER BY EnrolledAtUtc DESC;
END;
GO

/* Enrolment, called by AceCommander after it has verified the Core registration commit. The first state is Enrolled;
   AceCommander moves it to Active with SetDeviceInstallationStatus. */
CREATE PROCEDURE [Ace].[RegisterDeviceInstallation]
    @DeviceInstallationId uniqueidentifier, @HostId uniqueidentifier, @HostServiceId uniqueidentifier,
    @InstanceName nvarchar(128), @ServiceAccountSid varbinary(85), @OwnerOrganizationId uniqueidentifier,
    @EnrolledByUserId uniqueidentifier, @AceOutpostVersionText nvarchar(64), @EnrolledAtUtc datetime2(7)
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;
    IF @DeviceInstallationId IS NULL OR @DeviceInstallationId = '00000000-0000-0000-0000-000000000000' OR @HostId IS NULL
       OR @HostServiceId IS NULL OR @ServiceAccountSid IS NULL OR DATALENGTH(@ServiceAccountSid) NOT BETWEEN 1 AND 85
       OR @OwnerOrganizationId IS NULL OR @EnrolledByUserId IS NULL OR @AceOutpostVersionText IS NULL OR @EnrolledAtUtc IS NULL
        THROW 63449, N'Device registration refused: missing or invalid value.', 1;
    BEGIN TRANSACTION;
        DECLARE @existingService uniqueidentifier, @existingOrganization uniqueidentifier;
        SELECT @existingService = di.HostServiceId, @existingOrganization = di.OwnerOrganizationId
        FROM Ace.DeviceInstallation AS di WITH (UPDLOCK, HOLDLOCK) WHERE di.DeviceInstallationId = @DeviceInstallationId;
        IF @existingService IS NOT NULL
        BEGIN
            IF @existingService <> @HostServiceId OR @existingOrganization <> @OwnerOrganizationId
                THROW 63520, N'Device registration refused: a divergent registration exists for this installation.', 1;
            COMMIT TRANSACTION;
            SELECT N'ExactReplay' AS Disposition;
            RETURN;
        END;
        IF NOT EXISTS (SELECT 1 FROM Ace.HostAffiliation WHERE HostId = @HostId AND OrganizationId = @OwnerOrganizationId)
            THROW 63521, N'Device registration refused: the host is not affiliated with the owning organization.', 1;
        DECLARE @serviceHost uniqueidentifier, @serviceSid varbinary(85);
        SELECT @serviceHost = HostId, @serviceSid = ServiceAccountSid FROM Ace.HostService WITH (UPDLOCK, HOLDLOCK) WHERE HostServiceId = @HostServiceId;
        IF @serviceHost IS NOT NULL AND (@serviceHost <> @HostId OR @serviceSid <> @ServiceAccountSid)
            THROW 63522, N'Device registration refused: the host service belongs to another host or service account.', 1;
        IF @serviceHost IS NULL
            INSERT INTO Ace.HostService (OwnerUserId, OwnerOrganizationId, CreatedByUserId, HostServiceId, HostId, ServiceCode, InstanceName, ServiceAccountSid, CreatedAtUtc)
            VALUES (NULL, @OwnerOrganizationId, @EnrolledByUserId, @HostServiceId, @HostId, 'AceOutpost', @InstanceName, @ServiceAccountSid, SYSUTCDATETIME());
        INSERT INTO Ace.DeviceInstallation (OwnerUserId, OwnerOrganizationId, CreatedByUserId, DeviceInstallationId, HostServiceId, AceOutpostVersionText, EnrolledAtUtc, EnrolledByUserId)
        VALUES (NULL, @OwnerOrganizationId, @EnrolledByUserId, @DeviceInstallationId, @HostServiceId, @AceOutpostVersionText, @EnrolledAtUtc, @EnrolledByUserId);
        INSERT INTO Ace.DeviceInstallationState (DeviceInstallationStateId, DeviceInstallationId, DeviceInstallationStatusCode, EffectiveAtUtc, RecordedByUserId)
        VALUES (NEWID(), @DeviceInstallationId, 'Enrolled', SYSUTCDATETIME(), @EnrolledByUserId);
    COMMIT TRANSACTION;
    SELECT N'Registered' AS Disposition;
END;
GO

CREATE PROCEDURE [Ace].[SetDeviceInstallationStatus]
    @DeviceInstallationId uniqueidentifier, @DeviceInstallationStatusCode varchar(16), @RecordedByUserId uniqueidentifier
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;
    IF NOT EXISTS (SELECT 1 FROM Ace.DeviceInstallation WHERE DeviceInstallationId = @DeviceInstallationId)
        THROW 63449, N'Unknown device installation.', 1;
    INSERT INTO Ace.DeviceInstallationState (DeviceInstallationStateId, DeviceInstallationId, DeviceInstallationStatusCode, EffectiveAtUtc, RecordedByUserId)
    VALUES (NEWID(), @DeviceInstallationId, @DeviceInstallationStatusCode, SYSUTCDATETIME(), @RecordedByUserId);
END;
GO

/* Device-bound calls: the caller (host and SID) must be bound to the named installation, and it must be Active. */
CREATE PROCEDURE [Ace].[RegisterDeviceDatabaseFile]
    @HostId uniqueidentifier, @CallerPrincipalSid varbinary(85), @DeviceInstallationId uniqueidentifier,
    @DeviceDatabaseFileId uniqueidentifier, @FileKindCode varchar(16), @SoftwareProductCode varchar(128), @SchemaVersionText nvarchar(64)
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;
    IF NOT EXISTS (SELECT 1 FROM Ace.DeviceCallerBinding(@HostId, @CallerPrincipalSid)) THROW 63440, N'Caller is not bound to an AceOutpost host service.', 1;
    DECLARE @organization uniqueidentifier, @creator uniqueidentifier, @status varchar(16);
    SELECT @organization = OwnerOrganizationId, @creator = EnrolledByUserId, @status = DeviceInstallationStatusCode
    FROM Ace.DeviceCallerBinding(@HostId, @CallerPrincipalSid) WHERE DeviceInstallationId = @DeviceInstallationId;
    IF @status IS NULL OR @status = 'Replaced' THROW 63447, N'The installation is replaced or is not the caller''s.', 1;
    IF @status = 'Enrolled' THROW 63441, N'The installation is not active yet.', 1;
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
    @HostId uniqueidentifier, @CallerPrincipalSid varbinary(85), @DeviceInstallationId uniqueidentifier,
    @IdempotencyKey uniqueidentifier, @PayloadSha256 binary(32), @RuntimeSessionId uniqueidentifier,
    @StartedAtUtc datetime2(7), @EndObservedAtUtc datetime2(7), @EndReasonCode varchar(16)
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;
    DECLARE @entityType uniqueidentifier = '548e06d9-4619-46d6-8729-281b0bffe7d3';
    IF NOT EXISTS (SELECT 1 FROM Ace.DeviceCallerBinding(@HostId, @CallerPrincipalSid)) THROW 63440, N'Caller is not bound to an AceOutpost host service.', 1;
    DECLARE @organization uniqueidentifier, @creator uniqueidentifier, @status varchar(16);
    SELECT @organization = OwnerOrganizationId, @creator = EnrolledByUserId, @status = DeviceInstallationStatusCode
    FROM Ace.DeviceCallerBinding(@HostId, @CallerPrincipalSid) WHERE DeviceInstallationId = @DeviceInstallationId;
    IF @status IS NULL OR @status = 'Replaced' THROW 63447, N'The installation is replaced or is not the caller''s.', 1;
    IF @status = 'Enrolled' THROW 63441, N'The installation is not active yet.', 1;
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
        INSERT INTO Ace.DeviceIngestReceipt (IdempotencyKey, DeviceInstallationId, DeviceDatabaseFileId, EntityTypeId, EntityId, PayloadSha256, ReceivedAtUtc, ReceivedByPrincipalSid)
        VALUES (@IdempotencyKey, @DeviceInstallationId, NULL, @entityType, @RuntimeSessionId, @PayloadSha256, @now, @CallerPrincipalSid);
    COMMIT TRANSACTION;
    SELECT N'Accepted' AS Disposition, @now AS ReceivedAtUtc;
END;
GO

GRANT EXECUTE ON OBJECT::[Ace].[ResolveDeviceCaller] TO [AceDeviceGateway];
GRANT EXECUTE ON OBJECT::[Ace].[RegisterDeviceInstallation] TO [AceDeviceGateway];
GRANT EXECUTE ON OBJECT::[Ace].[SetDeviceInstallationStatus] TO [AceDeviceGateway];
GRANT EXECUTE ON OBJECT::[Ace].[RegisterDeviceDatabaseFile] TO [AceDeviceGateway];
GRANT EXECUTE ON OBJECT::[Ace].[RecordRuntimeSession] TO [AceDeviceGateway];
