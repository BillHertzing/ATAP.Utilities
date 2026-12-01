/*
  V00035: AceOutpost device registry in the Ace schema.
  Design: Ace-OperationalData-Design.md revision 2, section 5.1 (approved by Bill, 2026-11-29).
  Identifiers reuse existing ones: Ace.Host.HostId, the Installer-minted DeviceInstallationId,
  and Core's RuntimeSessionId. Minimal HostService (decision D3). No grants here.
  V6 rebaseline (Bill, 2026-11-30): the tier (B4) and one host service per tier are defined here; an installation's tier
  is its host service's tier. D28 is withdrawn: a host service records no Windows service account, and a device is
  identified by its client certificate (Ace.DeviceInstallationCertificate, V00036).
  Draft 12 (Bill, 2026-12-01): C1 adds the Reactivating status; C2 option A lets a state row name a certificate, not a
  person, as its actor.
*/
SET NOCOUNT ON;
SET XACT_ABORT ON;

IF SCHEMA_ID(N'Ace') IS NULL THROW 63500, N'Schema Ace is required (V00031).', 1;
IF OBJECT_ID(N'Ace.HostService', N'U') IS NOT NULL THROW 63501, N'Ace.HostService already exists.', 1;

/* B4: tier levels. Each organization's own tier names map to these (Ace.OrganizationTier, V00038). */
CREATE TABLE [Ace].[DeploymentTier]
(
    [TierCode] varchar(16) COLLATE Latin1_General_100_BIN2 NOT NULL,
    [Ordinal] tinyint NOT NULL,
    CONSTRAINT [PK_Ace_DeploymentTier] PRIMARY KEY ([TierCode]),
    CONSTRAINT [UQ_Ace_DeploymentTier_Ordinal] UNIQUE ([Ordinal])
);
INSERT INTO [Ace].[DeploymentTier] ([TierCode], [Ordinal]) VALUES
    ('Experimental', 1), ('Development', 2), ('Integration', 3), ('QA', 4), ('Production', 5);

CREATE TABLE [Ace].[HostService]
(
    [OwnerUserId] uniqueidentifier NULL,
    [OwnerOrganizationId] uniqueidentifier NULL,
    [CreatedByUserId] uniqueidentifier NOT NULL,
    [HostServiceId] uniqueidentifier NOT NULL,
    [HostId] uniqueidentifier NOT NULL,
    [ServiceCode] varchar(64) COLLATE Latin1_General_100_BIN2 NOT NULL,
    [InstanceName] nvarchar(128) NULL,
    [TierCode] varchar(16) COLLATE Latin1_General_100_BIN2 NOT NULL,
    [CreatedAtUtc] datetime2(7) NOT NULL,
    CONSTRAINT [PK_Ace_HostService] PRIMARY KEY ([HostServiceId]),
    CONSTRAINT [FK_Ace_HostService_Host] FOREIGN KEY ([HostId]) REFERENCES [Ace].[Host] ([HostId]),
    CONSTRAINT [FK_Ace_HostService_OwnerUser] FOREIGN KEY ([OwnerUserId]) REFERENCES [Ace].[User] ([UserId]),
    CONSTRAINT [FK_Ace_HostService_OwnerOrganization] FOREIGN KEY ([OwnerOrganizationId]) REFERENCES [Ace].[Organization] ([OrganizationId]),
    CONSTRAINT [FK_Ace_HostService_CreatedBy] FOREIGN KEY ([CreatedByUserId]) REFERENCES [Ace].[User] ([UserId]),
    CONSTRAINT [UQ_Ace_HostService_Host] UNIQUE ([HostServiceId], [HostId]),
    CONSTRAINT [FK_Ace_HostService_Tier] FOREIGN KEY ([TierCode]) REFERENCES [Ace].[DeploymentTier] ([TierCode]),
    /* Item 3: one AceOutpost host service per tier on a host. */
    CONSTRAINT [UQ_Ace_HostService_Tier] UNIQUE ([HostId], [TierCode]),
    /* The target of the installation's (HostServiceId, TierCode) foreign key. */
    CONSTRAINT [UQ_Ace_HostService_TierKey] UNIQUE ([HostServiceId], [TierCode]),
    CONSTRAINT [CK_Ace_HostService_Owner] CHECK (([OwnerUserId] IS NOT NULL AND [OwnerOrganizationId] IS NULL) OR ([OwnerUserId] IS NULL AND [OwnerOrganizationId] IS NOT NULL)),
    CONSTRAINT [CK_Ace_HostService_Id] CHECK ([HostServiceId] <> '00000000-0000-0000-0000-000000000000'),
    CONSTRAINT [CK_Ace_HostService_ServiceCode] CHECK ([ServiceCode] = 'AceOutpost'),
    CONSTRAINT [CK_Ace_HostService_InstanceName] CHECK ([InstanceName] IS NULL OR (LEN([InstanceName]) > 0 AND [InstanceName] = LTRIM(RTRIM([InstanceName]))))
);
CREATE UNIQUE INDEX [UX_Ace_HostService_Instance] ON [Ace].[HostService] ([HostId], [ServiceCode], [InstanceName]);

CREATE TABLE [Ace].[DeviceInstallationStatus]
(
    [DeviceInstallationStatusCode] varchar(16) COLLATE Latin1_General_100_BIN2 NOT NULL,
    [Ordinal] tinyint NOT NULL,
    [AcceptsUploads] bit NOT NULL,
    CONSTRAINT [PK_Ace_DeviceInstallationStatus] PRIMARY KEY ([DeviceInstallationStatusCode]),
    CONSTRAINT [UQ_Ace_DeviceInstallationStatus_Ordinal] UNIQUE ([Ordinal])
);
INSERT INTO [Ace].[DeviceInstallationStatus] ([DeviceInstallationStatusCode], [Ordinal], [AcceptsUploads]) VALUES
    ('Enrolled', 1, 0), ('Active', 2, 1), ('Replaced', 3, 0), ('Lost', 4, 0), ('Revoked', 5, 0), ('Retired', 6, 0),
    /* C1 (Bill, 2026-12-01): a Lost installation set back by hand waits here until Core confirms its current license
       with its certificate (Ace.ConfirmDeviceLicense, V00038). The design name is AwaitingReactivation; the code is
       'Reactivating' because status codes are varchar(16). */
    ('Reactivating', 7, 0);

CREATE TABLE [Ace].[DeviceInstallation]
(
    [OwnerUserId] uniqueidentifier NULL,
    [OwnerOrganizationId] uniqueidentifier NULL,
    [CreatedByUserId] uniqueidentifier NOT NULL,
    [DeviceInstallationId] uniqueidentifier NOT NULL,
    [HostServiceId] uniqueidentifier NOT NULL,
    [AceOutpostVersionText] nvarchar(64) NOT NULL,
    [EnrolledAtUtc] datetime2(7) NOT NULL,
    [EnrolledByUserId] uniqueidentifier NOT NULL,
    [TierCode] varchar(16) COLLATE Latin1_General_100_BIN2 NOT NULL,
    CONSTRAINT [PK_Ace_DeviceInstallation] PRIMARY KEY ([DeviceInstallationId]),
    CONSTRAINT [FK_Ace_DeviceInstallation_HostService] FOREIGN KEY ([HostServiceId]) REFERENCES [Ace].[HostService] ([HostServiceId]),
    /* Item 3: an installation's tier is its host service's tier. */
    CONSTRAINT [FK_Ace_DeviceInstallation_ServiceTier] FOREIGN KEY ([HostServiceId], [TierCode]) REFERENCES [Ace].[HostService] ([HostServiceId], [TierCode]),
    CONSTRAINT [FK_Ace_DeviceInstallation_OwnerUser] FOREIGN KEY ([OwnerUserId]) REFERENCES [Ace].[User] ([UserId]),
    CONSTRAINT [FK_Ace_DeviceInstallation_OwnerOrganization] FOREIGN KEY ([OwnerOrganizationId]) REFERENCES [Ace].[Organization] ([OrganizationId]),
    CONSTRAINT [FK_Ace_DeviceInstallation_CreatedBy] FOREIGN KEY ([CreatedByUserId]) REFERENCES [Ace].[User] ([UserId]),
    CONSTRAINT [FK_Ace_DeviceInstallation_EnrolledBy] FOREIGN KEY ([EnrolledByUserId]) REFERENCES [Ace].[User] ([UserId]),
    CONSTRAINT [CK_Ace_DeviceInstallation_Owner] CHECK (([OwnerUserId] IS NOT NULL AND [OwnerOrganizationId] IS NULL) OR ([OwnerUserId] IS NULL AND [OwnerOrganizationId] IS NOT NULL)),
    CONSTRAINT [CK_Ace_DeviceInstallation_Id] CHECK ([DeviceInstallationId] <> '00000000-0000-0000-0000-000000000000'),
    CONSTRAINT [CK_Ace_DeviceInstallation_Version] CHECK (LEN([AceOutpostVersionText]) > 0 AND [AceOutpostVersionText] = LTRIM(RTRIM([AceOutpostVersionText])))
);
CREATE INDEX [IX_Ace_DeviceInstallation_HostService] ON [Ace].[DeviceInstallation] ([HostServiceId]);

CREATE TABLE [Ace].[DeviceInstallationState]
(
    [DeviceInstallationStateId] uniqueidentifier NOT NULL,
    [DeviceInstallationId] uniqueidentifier NOT NULL,
    [DeviceInstallationStatusCode] varchar(16) COLLATE Latin1_General_100_BIN2 NOT NULL,
    [EffectiveAtUtc] datetime2(7) NOT NULL,
    /* C2 option A (Bill, 2026-12-01): a person (RecordedByUserId) or a device's certificate (RecordedByCertificateSha256)
       records each state, never both. Device-made changes (ConfirmDeviceLicense) record the certificate. The certificate
       foreign key is added in V00036, after Ace.DeviceInstallationCertificate exists. */
    [RecordedByUserId] uniqueidentifier NULL,
    [RecordedByCertificateSha256] binary(32) NULL,
    CONSTRAINT [CK_Ace_DeviceInstallationState_Actor] CHECK (([RecordedByUserId] IS NULL AND [RecordedByCertificateSha256] IS NOT NULL)
        OR ([RecordedByUserId] IS NOT NULL AND [RecordedByCertificateSha256] IS NULL)),
    CONSTRAINT [PK_Ace_DeviceInstallationState] PRIMARY KEY ([DeviceInstallationStateId]),
    CONSTRAINT [FK_Ace_DeviceInstallationState_Installation] FOREIGN KEY ([DeviceInstallationId]) REFERENCES [Ace].[DeviceInstallation] ([DeviceInstallationId]),
    CONSTRAINT [FK_Ace_DeviceInstallationState_Status] FOREIGN KEY ([DeviceInstallationStatusCode]) REFERENCES [Ace].[DeviceInstallationStatus] ([DeviceInstallationStatusCode]),
    CONSTRAINT [FK_Ace_DeviceInstallationState_RecordedBy] FOREIGN KEY ([RecordedByUserId]) REFERENCES [Ace].[User] ([UserId]),
    CONSTRAINT [UQ_Ace_DeviceInstallationState_Instant] UNIQUE ([DeviceInstallationId], [EffectiveAtUtc])
);

CREATE TABLE [Ace].[DeviceDatabaseFile]
(
    [OwnerUserId] uniqueidentifier NULL,
    [OwnerOrganizationId] uniqueidentifier NULL,
    [CreatedByUserId] uniqueidentifier NOT NULL,
    [DeviceDatabaseFileId] uniqueidentifier NOT NULL,
    [DeviceInstallationId] uniqueidentifier NOT NULL,
    [FileKindCode] varchar(16) COLLATE Latin1_General_100_BIN2 NOT NULL,
    [SoftwareProductCode] varchar(128) COLLATE Latin1_General_100_BIN2 NULL,
    [UserId] uniqueidentifier NULL,
    [SchemaVersionText] nvarchar(64) NOT NULL,
    [RegisteredAtUtc] datetime2(7) NOT NULL,
    CONSTRAINT [PK_Ace_DeviceDatabaseFile] PRIMARY KEY ([DeviceDatabaseFileId]),
    CONSTRAINT [FK_Ace_DeviceDatabaseFile_Installation] FOREIGN KEY ([DeviceInstallationId]) REFERENCES [Ace].[DeviceInstallation] ([DeviceInstallationId]),
    CONSTRAINT [FK_Ace_DeviceDatabaseFile_User] FOREIGN KEY ([UserId]) REFERENCES [Ace].[User] ([UserId]),
    CONSTRAINT [FK_Ace_DeviceDatabaseFile_OwnerUser] FOREIGN KEY ([OwnerUserId]) REFERENCES [Ace].[User] ([UserId]),
    CONSTRAINT [FK_Ace_DeviceDatabaseFile_OwnerOrganization] FOREIGN KEY ([OwnerOrganizationId]) REFERENCES [Ace].[Organization] ([OrganizationId]),
    CONSTRAINT [FK_Ace_DeviceDatabaseFile_CreatedBy] FOREIGN KEY ([CreatedByUserId]) REFERENCES [Ace].[User] ([UserId]),
    CONSTRAINT [UQ_Ace_DeviceDatabaseFile_Installation] UNIQUE ([DeviceDatabaseFileId], [DeviceInstallationId]),
    CONSTRAINT [CK_Ace_DeviceDatabaseFile_Owner] CHECK (([OwnerUserId] IS NOT NULL AND [OwnerOrganizationId] IS NULL) OR ([OwnerUserId] IS NULL AND [OwnerOrganizationId] IS NOT NULL)),
    CONSTRAINT [CK_Ace_DeviceDatabaseFile_Id] CHECK ([DeviceDatabaseFileId] <> '00000000-0000-0000-0000-000000000000'),
    CONSTRAINT [CK_Ace_DeviceDatabaseFile_Kind] CHECK ([FileKindCode] IN ('HostCore', 'Core', 'BoltOn')),
    CONSTRAINT [CK_Ace_DeviceDatabaseFile_Product] CHECK (([FileKindCode] = 'BoltOn' AND [SoftwareProductCode] IS NOT NULL AND LEN([SoftwareProductCode]) > 0)
        OR ([FileKindCode] <> 'BoltOn' AND [SoftwareProductCode] IS NULL)),
    CONSTRAINT [CK_Ace_DeviceDatabaseFile_Schema] CHECK (LEN([SchemaVersionText]) > 0)
);
CREATE UNIQUE INDEX [UX_Ace_DeviceDatabaseFile_Slot] ON [Ace].[DeviceDatabaseFile] ([DeviceInstallationId], [FileKindCode], [SoftwareProductCode], [UserId]);

CREATE TABLE [Ace].[RuntimeSession]
(
    [OwnerUserId] uniqueidentifier NULL,
    [OwnerOrganizationId] uniqueidentifier NULL,
    [CreatedByUserId] uniqueidentifier NOT NULL,
    [DeviceInstallationId] uniqueidentifier NOT NULL,
    [RuntimeSessionId] uniqueidentifier NOT NULL,
    [StartedAtUtc] datetime2(7) NOT NULL,
    [EndObservedAtUtc] datetime2(7) NULL,
    [EndReasonCode] varchar(16) COLLATE Latin1_General_100_BIN2 NULL,
    [FirstReceivedAtUtc] datetime2(7) NOT NULL,
    CONSTRAINT [PK_Ace_RuntimeSession] PRIMARY KEY ([DeviceInstallationId], [RuntimeSessionId]),
    CONSTRAINT [FK_Ace_RuntimeSession_Installation] FOREIGN KEY ([DeviceInstallationId]) REFERENCES [Ace].[DeviceInstallation] ([DeviceInstallationId]),
    CONSTRAINT [FK_Ace_RuntimeSession_OwnerUser] FOREIGN KEY ([OwnerUserId]) REFERENCES [Ace].[User] ([UserId]),
    CONSTRAINT [FK_Ace_RuntimeSession_OwnerOrganization] FOREIGN KEY ([OwnerOrganizationId]) REFERENCES [Ace].[Organization] ([OrganizationId]),
    CONSTRAINT [FK_Ace_RuntimeSession_CreatedBy] FOREIGN KEY ([CreatedByUserId]) REFERENCES [Ace].[User] ([UserId]),
    CONSTRAINT [UQ_Ace_RuntimeSession_Id] UNIQUE ([RuntimeSessionId]),
    CONSTRAINT [CK_Ace_RuntimeSession_Owner] CHECK (([OwnerUserId] IS NOT NULL AND [OwnerOrganizationId] IS NULL) OR ([OwnerUserId] IS NULL AND [OwnerOrganizationId] IS NOT NULL)),
    CONSTRAINT [CK_Ace_RuntimeSession_Id] CHECK ([RuntimeSessionId] <> '00000000-0000-0000-0000-000000000000'),
    CONSTRAINT [CK_Ace_RuntimeSession_End] CHECK (([EndObservedAtUtc] IS NULL AND [EndReasonCode] IS NULL)
        OR ([EndObservedAtUtc] IS NOT NULL AND [EndReasonCode] IN ('GracefulStop', 'Interrupted') AND [EndObservedAtUtc] >= [StartedAtUtc]))
);
CREATE UNIQUE INDEX [UX_Ace_RuntimeSession_Start] ON [Ace].[RuntimeSession] ([DeviceInstallationId], [StartedAtUtc]);
