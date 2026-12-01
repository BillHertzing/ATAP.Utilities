/*
  V00037: AISupervisor operational data in the Ace schema.
  Design: Ace-OperationalData-Design.md revision 2, sections 4, 5.3, 5.4, 6 and 7.
  - Legacy V00070/V00150 names and columns kept (V6-P07). Identifier columns are added to the exchange
    and are derived by the gateway from the enrolment registry and Core's runtime sessions (option (a), D10).
  - Sanitized prompts are uploaded (D5). The sanitizer runs on the device (section 5.4); the gateway re-checks
    length, hash and classification code here. Raw request/response bodies have no table (D9).
  - Rows are immutable once written (UPDATE refused); only Ace.AgeOutOperationalData deletes (D7 retention).
  Gateway THROW numbers 63440-63449 (shared with V00036, mapped to the ingest API's reason codes); guards 63550-63599.
  V6 rebaseline (Bill, 2026-11-30): the device caller is its client certificate's SHA-256 (V00036); D28 is withdrawn, so no
  Windows account or SID identifies a device. AgeOutRun.RunByPrincipalSid is the SQL login that ran the age-out, not a device.
*/
SET NOCOUNT ON;
SET XACT_ABORT ON;

IF OBJECT_ID(N'Ace.DeviceIngestReceipt', N'U') IS NULL THROW 63550, N'V00036 is required.', 1;

/* Tag dictionary (V6 design section 8.5 names; reused later by the GatherContent BoltOn). */
CREATE TABLE [Ace].[GatherContentTagNamespace]
(
    [TagNamespaceId] uniqueidentifier NOT NULL,
    [NamespaceCode] nvarchar(128) COLLATE Latin1_General_100_BIN2 NOT NULL,
    [RecordedAtUtc] datetime2(7) NOT NULL,
    [AcceptsDeviceUpload] bit NOT NULL,
    CONSTRAINT [PK_Ace_GatherContentTagNamespace] PRIMARY KEY ([TagNamespaceId]),
    CONSTRAINT [UQ_Ace_GatherContentTagNamespace_Code] UNIQUE ([NamespaceCode]),
    CONSTRAINT [CK_Ace_GatherContentTagNamespace_Code] CHECK (LEN([NamespaceCode]) > 0 AND [NamespaceCode] = LTRIM(RTRIM([NamespaceCode])))
);
/* A namespace accepts device-uploaded tags only when seeded with AcceptsDeviceUpload = 1; devices never create namespaces. */
INSERT INTO [Ace].[GatherContentTagNamespace] ([TagNamespaceId], [NamespaceCode], [RecordedAtUtc], [AcceptsDeviceUpload])
VALUES ('f037455a-ce98-4d9f-8f30-3d8bcc04f6cc', N'aisupervisor-classified', '2026-09-01T00:00:00', 1);

CREATE TABLE [Ace].[GatherContentSubmittedTag]
(
    [TagId] uniqueidentifier NOT NULL,
    [TagNamespaceId] uniqueidentifier NOT NULL,
    [TagCode] nvarchar(256) COLLATE Latin1_General_100_CI_AS_SC NOT NULL,
    [FirstRecordedAtUtc] datetime2(7) NOT NULL,
    CONSTRAINT [PK_Ace_GatherContentSubmittedTag] PRIMARY KEY ([TagId]),
    CONSTRAINT [FK_Ace_GatherContentSubmittedTag_Namespace] FOREIGN KEY ([TagNamespaceId]) REFERENCES [Ace].[GatherContentTagNamespace] ([TagNamespaceId]),
    CONSTRAINT [UQ_Ace_GatherContentSubmittedTag_Code] UNIQUE ([TagNamespaceId], [TagCode]),
    CONSTRAINT [CK_Ace_GatherContentSubmittedTag_Code] CHECK (LEN([TagCode]) > 0 AND [TagCode] = LTRIM(RTRIM([TagCode])))
);

CREATE TABLE [Ace].[AISupervisorExchange]
(
    [OwnerUserId] uniqueidentifier NULL,
    [OwnerOrganizationId] uniqueidentifier NULL,
    [CreatedByUserId] uniqueidentifier NOT NULL,
    [ExchangeId] uniqueidentifier NOT NULL,
    [IdempotencyKey] uniqueidentifier NOT NULL,
    [CanonicalEnvelopeHash] binary(32) NOT NULL,
    [Harness] nvarchar(64) NOT NULL,
    [HarnessVersion] nvarchar(64) NULL,
    [Provider] nvarchar(64) NOT NULL,
    [Model] nvarchar(128) NULL,
    [ModelVersion] nvarchar(128) NULL,
    [Effort] nvarchar(64) NULL,
    [ConversationId] nvarchar(256) NULL,
    [SessionId] nvarchar(256) NULL,
    [CorrelationId] nvarchar(128) NOT NULL,
    [EndpointClassification] nvarchar(128) NOT NULL,
    [ConsentVersion] nvarchar(64) NOT NULL,
    [StartedAtUtc] datetime2(7) NOT NULL,
    [RecordedAtUtc] datetime2(7) NOT NULL,
    [HostId] uniqueidentifier NOT NULL,
    [DeviceInstallationId] uniqueidentifier NOT NULL,
    [RuntimeSessionId] uniqueidentifier NOT NULL,
    [SourceDeviceDatabaseFileId] uniqueidentifier NULL,
    [ReceivedAtUtc] datetime2(7) NOT NULL,
    CONSTRAINT [PK_Ace_AISupervisorExchange] PRIMARY KEY ([ExchangeId]),
    CONSTRAINT [UQ_Ace_AISupervisorExchange_IdempotencyKey] UNIQUE ([IdempotencyKey]),
    CONSTRAINT [FK_Ace_AISupervisorExchange_OwnerUser] FOREIGN KEY ([OwnerUserId]) REFERENCES [Ace].[User] ([UserId]),
    CONSTRAINT [FK_Ace_AISupervisorExchange_OwnerOrganization] FOREIGN KEY ([OwnerOrganizationId]) REFERENCES [Ace].[Organization] ([OrganizationId]),
    CONSTRAINT [FK_Ace_AISupervisorExchange_CreatedBy] FOREIGN KEY ([CreatedByUserId]) REFERENCES [Ace].[User] ([UserId]),
    CONSTRAINT [FK_Ace_AISupervisorExchange_Host] FOREIGN KEY ([HostId]) REFERENCES [Ace].[Host] ([HostId]),
    CONSTRAINT [FK_Ace_AISupervisorExchange_RuntimeSession] FOREIGN KEY ([DeviceInstallationId], [RuntimeSessionId]) REFERENCES [Ace].[RuntimeSession] ([DeviceInstallationId], [RuntimeSessionId]),
    CONSTRAINT [FK_Ace_AISupervisorExchange_SourceFile] FOREIGN KEY ([SourceDeviceDatabaseFileId], [DeviceInstallationId]) REFERENCES [Ace].[DeviceDatabaseFile] ([DeviceDatabaseFileId], [DeviceInstallationId]),
    CONSTRAINT [CK_Ace_AISupervisorExchange_Owner] CHECK (([OwnerUserId] IS NOT NULL AND [OwnerOrganizationId] IS NULL) OR ([OwnerUserId] IS NULL AND [OwnerOrganizationId] IS NOT NULL)),
    CONSTRAINT [CK_Ace_AISupervisorExchange_Text] CHECK (
        LEN([Harness]) > 0 AND [Harness] = LTRIM(RTRIM([Harness])) AND LEN([Provider]) > 0 AND [Provider] = LTRIM(RTRIM([Provider]))
        AND LEN([CorrelationId]) > 0 AND [CorrelationId] = LTRIM(RTRIM([CorrelationId]))
        AND LEN([EndpointClassification]) > 0 AND [EndpointClassification] = LTRIM(RTRIM([EndpointClassification]))
        AND LEN([ConsentVersion]) > 0 AND [ConsentVersion] = LTRIM(RTRIM([ConsentVersion]))),
    CONSTRAINT [CK_Ace_AISupervisorExchange_OptionalText] CHECK (
        ([HarnessVersion] IS NULL OR (LEN([HarnessVersion]) > 0 AND [HarnessVersion] = LTRIM(RTRIM([HarnessVersion]))))
        AND ([Model] IS NULL OR (LEN([Model]) > 0 AND [Model] = LTRIM(RTRIM([Model]))))
        AND ([ModelVersion] IS NULL OR (LEN([ModelVersion]) > 0 AND [ModelVersion] = LTRIM(RTRIM([ModelVersion]))))
        AND ([Effort] IS NULL OR (LEN([Effort]) > 0 AND [Effort] = LTRIM(RTRIM([Effort]))))
        AND ([ConversationId] IS NULL OR (LEN([ConversationId]) > 0 AND [ConversationId] = LTRIM(RTRIM([ConversationId]))))
        AND ([SessionId] IS NULL OR (LEN([SessionId]) > 0 AND [SessionId] = LTRIM(RTRIM([SessionId]))))),
    CONSTRAINT [CK_Ace_AISupervisorExchange_Times] CHECK ([RecordedAtUtc] >= [StartedAtUtc])
);
CREATE INDEX [IX_Ace_AISupervisorExchange_Organization] ON [Ace].[AISupervisorExchange] ([OwnerOrganizationId], [StartedAtUtc]);
CREATE INDEX [IX_Ace_AISupervisorExchange_Session] ON [Ace].[AISupervisorExchange] ([DeviceInstallationId], [RuntimeSessionId], [StartedAtUtc]);
CREATE INDEX [IX_Ace_AISupervisorExchange_Host] ON [Ace].[AISupervisorExchange] ([HostId], [StartedAtUtc]);
CREATE INDEX [IX_Ace_AISupervisorExchange_Received] ON [Ace].[AISupervisorExchange] ([ReceivedAtUtc]);

CREATE TABLE [Ace].[AISupervisorPrompt]
(
    [OwnerUserId] uniqueidentifier NULL,
    [OwnerOrganizationId] uniqueidentifier NULL,
    [CreatedByUserId] uniqueidentifier NOT NULL,
    [ExchangeId] uniqueidentifier NOT NULL,
    [SanitizedPrompt] nvarchar(max) NOT NULL,
    [PromptHash] binary(32) NOT NULL,
    [ClassificationCode] varchar(64) COLLATE Latin1_General_100_BIN2 NOT NULL,
    [RecordedAtUtc] datetime2(7) NOT NULL,
    CONSTRAINT [PK_Ace_AISupervisorPrompt] PRIMARY KEY ([ExchangeId]),
    CONSTRAINT [FK_Ace_AISupervisorPrompt_Exchange] FOREIGN KEY ([ExchangeId]) REFERENCES [Ace].[AISupervisorExchange] ([ExchangeId]),
    CONSTRAINT [CK_Ace_AISupervisorPrompt_Owner] CHECK (([OwnerUserId] IS NOT NULL AND [OwnerOrganizationId] IS NULL) OR ([OwnerUserId] IS NULL AND [OwnerOrganizationId] IS NOT NULL)),
    CONSTRAINT [CK_Ace_AISupervisorPrompt_Text] CHECK (LEN([SanitizedPrompt]) BETWEEN 1 AND 8192),
    CONSTRAINT [CK_Ace_AISupervisorPrompt_Hash] CHECK ([PromptHash] = HASHBYTES('SHA2_256', CAST([SanitizedPrompt] COLLATE Latin1_General_100_CI_AS_SC_UTF8 AS varchar(max)))),
    CONSTRAINT [CK_Ace_AISupervisorPrompt_Classification] CHECK ([ClassificationCode] IN ('SanitizerV1.Clean', 'SanitizerV1.Redacted', 'SanitizerV1.Truncated', 'SanitizerV1.RedactedTruncated'))
);
CREATE INDEX [IX_Ace_AISupervisorPrompt_Recorded] ON [Ace].[AISupervisorPrompt] ([RecordedAtUtc]);

CREATE TABLE [Ace].[AISupervisorExchangeTag]
(
    [OwnerUserId] uniqueidentifier NULL,
    [OwnerOrganizationId] uniqueidentifier NULL,
    [CreatedByUserId] uniqueidentifier NOT NULL,
    [ExchangeTagId] uniqueidentifier NOT NULL,
    [ExchangeId] uniqueidentifier NOT NULL,
    [Ordinal] int NOT NULL,
    [TagId] uniqueidentifier NOT NULL,
    [SubmittedTagText] nvarchar(256) COLLATE Latin1_General_100_CI_AS_SC NOT NULL,
    CONSTRAINT [PK_Ace_AISupervisorExchangeTag] PRIMARY KEY ([ExchangeTagId]),
    CONSTRAINT [FK_Ace_AISupervisorExchangeTag_Exchange] FOREIGN KEY ([ExchangeId]) REFERENCES [Ace].[AISupervisorExchange] ([ExchangeId]),
    CONSTRAINT [FK_Ace_AISupervisorExchangeTag_Tag] FOREIGN KEY ([TagId]) REFERENCES [Ace].[GatherContentSubmittedTag] ([TagId]),
    CONSTRAINT [UQ_Ace_AISupervisorExchangeTag_Ordinal] UNIQUE ([ExchangeId], [Ordinal]),
    CONSTRAINT [CK_Ace_AISupervisorExchangeTag_Owner] CHECK (([OwnerUserId] IS NOT NULL AND [OwnerOrganizationId] IS NULL) OR ([OwnerUserId] IS NULL AND [OwnerOrganizationId] IS NOT NULL)),
    CONSTRAINT [CK_Ace_AISupervisorExchangeTag_Ordinal] CHECK ([Ordinal] BETWEEN 0 AND 2147483646),
    CONSTRAINT [CK_Ace_AISupervisorExchangeTag_Text] CHECK (LEN([SubmittedTagText]) > 0 AND [SubmittedTagText] = LTRIM(RTRIM([SubmittedTagText])))
);
CREATE INDEX [IX_Ace_AISupervisorExchangeTag_Tag] ON [Ace].[AISupervisorExchangeTag] ([TagId], [ExchangeId]);

CREATE TABLE [Ace].[AISupervisorAttempt]
(
    [OwnerUserId] uniqueidentifier NULL,
    [OwnerOrganizationId] uniqueidentifier NULL,
    [CreatedByUserId] uniqueidentifier NOT NULL,
    [AttemptId] uniqueidentifier NOT NULL,
    [ExchangeId] uniqueidentifier NOT NULL,
    [AttemptOrdinal] int NOT NULL,
    [CanonicalAttemptHash] binary(32) NOT NULL,
    [OutcomeCode] nvarchar(32) NOT NULL,
    [ProviderStatusCode] int NULL,
    [StartedAtUtc] datetime2(7) NOT NULL,
    [CompletedAtUtc] datetime2(7) NOT NULL,
    [ResponseByteCount] bigint NULL,
    [ResponseChunkCount] bigint NULL,
    CONSTRAINT [PK_Ace_AISupervisorAttempt] PRIMARY KEY ([AttemptId]),
    CONSTRAINT [FK_Ace_AISupervisorAttempt_Exchange] FOREIGN KEY ([ExchangeId]) REFERENCES [Ace].[AISupervisorExchange] ([ExchangeId]),
    CONSTRAINT [UQ_Ace_AISupervisorAttempt_Ordinal] UNIQUE ([ExchangeId], [AttemptOrdinal]),
    CONSTRAINT [CK_Ace_AISupervisorAttempt_Owner] CHECK (([OwnerUserId] IS NOT NULL AND [OwnerOrganizationId] IS NULL) OR ([OwnerUserId] IS NULL AND [OwnerOrganizationId] IS NOT NULL)),
    CONSTRAINT [CK_Ace_AISupervisorAttempt_Ordinal] CHECK ([AttemptOrdinal] BETWEEN 0 AND 2147483646),
    CONSTRAINT [CK_Ace_AISupervisorAttempt_Outcome] CHECK ([OutcomeCode] IN (N'Completed', N'Failed', N'Cancelled', N'Abandoned')),
    CONSTRAINT [CK_Ace_AISupervisorAttempt_Status] CHECK ([ProviderStatusCode] IS NULL OR [ProviderStatusCode] BETWEEN 100 AND 599),
    CONSTRAINT [CK_Ace_AISupervisorAttempt_Times] CHECK ([CompletedAtUtc] >= [StartedAtUtc]),
    CONSTRAINT [CK_Ace_AISupervisorAttempt_Counts] CHECK (([ResponseByteCount] IS NULL OR [ResponseByteCount] >= 0) AND ([ResponseChunkCount] IS NULL OR [ResponseChunkCount] >= 0))
);
CREATE INDEX [IX_Ace_AISupervisorAttempt_Exchange] ON [Ace].[AISupervisorAttempt] ([ExchangeId], [StartedAtUtc], [AttemptId]);

CREATE TABLE [Ace].[AISupervisorUsage]
(
    [OwnerUserId] uniqueidentifier NULL,
    [OwnerOrganizationId] uniqueidentifier NULL,
    [CreatedByUserId] uniqueidentifier NOT NULL,
    [AttemptId] uniqueidentifier NOT NULL,
    [RequestTokens] bigint NULL,
    [ResponseTokens] bigint NULL,
    [AvailabilityCode] nvarchar(16) NOT NULL,
    [AvailabilityReason] nvarchar(256) NULL,
    [ProviderReported] bit NOT NULL,
    [RecordedAtUtc] datetime2(7) NOT NULL,
    [CacheTokens] bigint NULL,
    CONSTRAINT [PK_Ace_AISupervisorUsage] PRIMARY KEY ([AttemptId]),
    CONSTRAINT [FK_Ace_AISupervisorUsage_Attempt] FOREIGN KEY ([AttemptId]) REFERENCES [Ace].[AISupervisorAttempt] ([AttemptId]),
    CONSTRAINT [CK_Ace_AISupervisorUsage_Owner] CHECK (([OwnerUserId] IS NOT NULL AND [OwnerOrganizationId] IS NULL) OR ([OwnerUserId] IS NULL AND [OwnerOrganizationId] IS NOT NULL)),
    CONSTRAINT [CK_Ace_AISupervisorUsage_Counts] CHECK (([RequestTokens] IS NULL OR [RequestTokens] >= 0) AND ([ResponseTokens] IS NULL OR [ResponseTokens] >= 0) AND ([CacheTokens] IS NULL OR [CacheTokens] >= 0)),
    CONSTRAINT [CK_Ace_AISupervisorUsage_Availability] CHECK (
        ([AvailabilityCode] = N'Complete' AND [RequestTokens] IS NOT NULL AND [ResponseTokens] IS NOT NULL AND [AvailabilityReason] IS NULL)
        OR ([AvailabilityCode] = N'Partial' AND (([RequestTokens] IS NULL AND [ResponseTokens] IS NOT NULL) OR ([RequestTokens] IS NOT NULL AND [ResponseTokens] IS NULL))
            AND [AvailabilityReason] IS NOT NULL AND LEN([AvailabilityReason]) > 0 AND [AvailabilityReason] = LTRIM(RTRIM([AvailabilityReason])))
        OR ([AvailabilityCode] = N'Missing' AND [RequestTokens] IS NULL AND [ResponseTokens] IS NULL
            AND [AvailabilityReason] IS NOT NULL AND LEN([AvailabilityReason]) > 0 AND [AvailabilityReason] = LTRIM(RTRIM([AvailabilityReason]))))
);

CREATE TABLE [Ace].[AISupervisorMetricCatalog]
(
    [MetricCode] nvarchar(64) COLLATE Latin1_General_100_BIN2 NOT NULL,
    [UnitCode] nvarchar(32) COLLATE Latin1_General_100_BIN2 NOT NULL,
    [Description] nvarchar(256) NOT NULL,
    [RecordedAtUtc] datetime2(7) NOT NULL,
    CONSTRAINT [PK_Ace_AISupervisorMetricCatalog] PRIMARY KEY ([MetricCode]),
    CONSTRAINT [CK_Ace_AISupervisorMetricCatalog_Code] CHECK (LEN([MetricCode]) > 0 AND [MetricCode] = LOWER(LTRIM(RTRIM([MetricCode])))),
    CONSTRAINT [CK_Ace_AISupervisorMetricCatalog_Unit] CHECK (LEN([UnitCode]) > 0 AND [UnitCode] = LOWER(LTRIM(RTRIM([UnitCode])))),
    CONSTRAINT [CK_Ace_AISupervisorMetricCatalog_Description] CHECK (LEN([Description]) > 0)
);
INSERT INTO [Ace].[AISupervisorMetricCatalog] ([MetricCode], [UnitCode], [Description], [RecordedAtUtc]) VALUES
    (N'cache_read_tokens', N'tokens', N'Provider-reported cache-read token count.', '2026-09-01T00:00:00'),
    (N'cache_write_tokens', N'tokens', N'Provider-reported cache-write token count.', '2026-09-01T00:00:00'),
    (N'reasoning_tokens', N'tokens', N'Provider-reported thinking or reasoning token count.', '2026-09-01T00:00:00'),
    (N'response_bytes', N'bytes', N'Observed response byte count.', '2026-09-01T00:00:00'),
    (N'response_chunks', N'chunks', N'Observed response chunk count.', '2026-09-01T00:00:00'),
    (N'tool_tokens', N'tokens', N'Provider-reported tool token count.', '2026-09-01T00:00:00'),
    (N'input_tokens', N'tokens', N'Provider input tokens before separately counted cache activity.', '2026-11-24T00:00:00'),
    (N'total_tokens', N'tokens', N'Provider-reported total token count.', '2026-11-24T00:00:00'),
    (N'cache_write_5m_tokens', N'tokens', N'Provider cache-write tokens with a five-minute lifetime.', '2026-11-24T00:00:00'),
    (N'cache_write_1h_tokens', N'tokens', N'Provider cache-write tokens with a one-hour lifetime.', '2026-11-24T00:00:00'),
    (N'cache_write_30m_tokens', N'tokens', N'Provider cache-write tokens with a thirty-minute lifetime.', '2026-11-24T00:00:00'),
    (N'cache_write_12h_tokens', N'tokens', N'Provider cache-write tokens with a twelve-hour lifetime.', '2026-11-24T00:00:00');

CREATE TABLE [Ace].[AISupervisorMetric]
(
    [OwnerUserId] uniqueidentifier NULL,
    [OwnerOrganizationId] uniqueidentifier NULL,
    [CreatedByUserId] uniqueidentifier NOT NULL,
    [MetricId] uniqueidentifier NOT NULL,
    [AttemptId] uniqueidentifier NOT NULL,
    [MetricOrdinal] int NOT NULL,
    [DirectionCode] nvarchar(16) NOT NULL,
    [MetricCode] nvarchar(64) COLLATE Latin1_General_100_BIN2 NOT NULL,
    [NumericValue] decimal(38, 9) NOT NULL,
    [SourceField] nvarchar(128) NULL,
    [ProviderReported] bit NOT NULL,
    [RecordedAtUtc] datetime2(7) NOT NULL,
    CONSTRAINT [PK_Ace_AISupervisorMetric] PRIMARY KEY ([MetricId]),
    CONSTRAINT [FK_Ace_AISupervisorMetric_Attempt] FOREIGN KEY ([AttemptId]) REFERENCES [Ace].[AISupervisorAttempt] ([AttemptId]),
    CONSTRAINT [FK_Ace_AISupervisorMetric_Catalog] FOREIGN KEY ([MetricCode]) REFERENCES [Ace].[AISupervisorMetricCatalog] ([MetricCode]),
    CONSTRAINT [CK_Ace_AISupervisorMetric_Owner] CHECK (([OwnerUserId] IS NOT NULL AND [OwnerOrganizationId] IS NULL) OR ([OwnerUserId] IS NULL AND [OwnerOrganizationId] IS NOT NULL)),
    CONSTRAINT [CK_Ace_AISupervisorMetric_Ordinal] CHECK ([MetricOrdinal] BETWEEN 0 AND 2147483646),
    CONSTRAINT [CK_Ace_AISupervisorMetric_Direction] CHECK ([DirectionCode] IN (N'Request', N'Response', N'Exchange')),
    CONSTRAINT [CK_Ace_AISupervisorMetric_SourceField] CHECK ([SourceField] IS NULL OR LEN([SourceField]) > 0)
);
CREATE INDEX [IX_Ace_AISupervisorMetric_Attempt] ON [Ace].[AISupervisorMetric] ([AttemptId], [MetricCode], [MetricOrdinal]);

CREATE TABLE [Ace].[AgeOutRun]
(
    [AgeOutRunId] uniqueidentifier NOT NULL,
    [EntityTypeId] uniqueidentifier NOT NULL,
    [RetentionDays] int NOT NULL,
    [CutoffUtc] datetime2(7) NOT NULL,
    [DetailRowsDeleted] bigint NOT NULL,
    [OccurredAtUtc] datetime2(7) NOT NULL,
    [RunByPrincipalSid] varbinary(85) NOT NULL,
    CONSTRAINT [PK_Ace_AgeOutRun] PRIMARY KEY ([AgeOutRunId]),
    CONSTRAINT [FK_Ace_AgeOutRun_EntityType] FOREIGN KEY ([EntityTypeId]) REFERENCES [ATAPUtilities].[EntityType] ([EntityTypeId]),
    CONSTRAINT [CK_Ace_AgeOutRun_Values] CHECK ([RetentionDays] > 0 AND [DetailRowsDeleted] >= 0 AND [CutoffUtc] < [OccurredAtUtc])
);
GO

/* Immutable rows: UPDATE is refused; DELETE is reserved for Ace.AgeOutOperationalData (run as dbo). */
CREATE TRIGGER [Ace].[TR_AISupervisorExchange_NoUpdate] ON [Ace].[AISupervisorExchange] AFTER UPDATE AS BEGIN SET NOCOUNT ON; IF EXISTS (SELECT 1 FROM deleted) THROW 63551, N'AISupervisor rows are immutable.', 1; END;
GO
CREATE TRIGGER [Ace].[TR_AISupervisorPrompt_NoUpdate] ON [Ace].[AISupervisorPrompt] AFTER UPDATE AS BEGIN SET NOCOUNT ON; IF EXISTS (SELECT 1 FROM deleted) THROW 63551, N'AISupervisor rows are immutable.', 1; END;
GO
CREATE TRIGGER [Ace].[TR_AISupervisorExchangeTag_NoUpdate] ON [Ace].[AISupervisorExchangeTag] AFTER UPDATE AS BEGIN SET NOCOUNT ON; IF EXISTS (SELECT 1 FROM deleted) THROW 63551, N'AISupervisor rows are immutable.', 1; END;
GO
CREATE TRIGGER [Ace].[TR_AISupervisorAttempt_NoUpdate] ON [Ace].[AISupervisorAttempt] AFTER UPDATE AS BEGIN SET NOCOUNT ON; IF EXISTS (SELECT 1 FROM deleted) THROW 63551, N'AISupervisor rows are immutable.', 1; END;
GO
CREATE TRIGGER [Ace].[TR_AISupervisorUsage_NoUpdate] ON [Ace].[AISupervisorUsage] AFTER UPDATE AS BEGIN SET NOCOUNT ON; IF EXISTS (SELECT 1 FROM deleted) THROW 63551, N'AISupervisor rows are immutable.', 1; END;
GO
CREATE TRIGGER [Ace].[TR_AISupervisorMetric_NoUpdate] ON [Ace].[AISupervisorMetric] AFTER UPDATE AS BEGIN SET NOCOUNT ON; IF EXISTS (SELECT 1 FROM deleted) THROW 63551, N'AISupervisor rows are immutable.', 1; END;
GO

/* EntityType rows (receipts and age-out runs refer to them). */
INSERT INTO [ATAPUtilities].[Philote] ([PhiloteId], [AdditionalIdsStub]) VALUES
    ('e63c1ba9-0e34-425f-9a63-f78316987137', NULL), ('b1c7040c-0e48-4fe0-ad7a-169cf7a73192', NULL), ('c086a319-9bd5-43fe-9f53-175e42b8d22d', NULL);
INSERT INTO [ATAPUtilities].[EntityType] ([EntityTypeId], [PhiloteId], [EntityTypeCode], [DisplayName], [Description], [TargetSchemaName], [TargetTableName], [TargetKeyColumnName]) VALUES
    ('e63c1ba9-0e34-425f-9a63-f78316987137', 'e63c1ba9-0e34-425f-9a63-f78316987137', N'Ace.AISupervisorExchange', N'AISupervisor exchange', N'One AI provider exchange uploaded from an AceOutpost device, with its attempts.', N'Ace', N'AISupervisorExchange', N'ExchangeId'),
    ('b1c7040c-0e48-4fe0-ad7a-169cf7a73192', 'b1c7040c-0e48-4fe0-ad7a-169cf7a73192', N'Ace.AISupervisorPrompt', N'AISupervisor sanitized prompt', N'The device-sanitized prompt of one exchange.', N'Ace', N'AISupervisorPrompt', N'ExchangeId'),
    ('c086a319-9bd5-43fe-9f53-175e42b8d22d', 'c086a319-9bd5-43fe-9f53-175e42b8d22d', N'Ace.DeviceIngestReceipt', N'Device ingest receipt', N'The receipt of one device upload.', N'Ace', N'DeviceIngestReceipt', N'IdempotencyKey');
GO

CREATE TYPE [Ace].[ExchangeTagRow] AS TABLE
(
    [ExchangeTagId] uniqueidentifier NOT NULL PRIMARY KEY,
    [Ordinal] int NOT NULL,
    [NamespaceCode] nvarchar(128) COLLATE Latin1_General_100_BIN2 NOT NULL,
    [TagCode] nvarchar(256) COLLATE Latin1_General_100_CI_AS_SC NOT NULL,
    [SubmittedTagText] nvarchar(256) COLLATE Latin1_General_100_CI_AS_SC NOT NULL
);
GO
CREATE TYPE [Ace].[AttemptRow] AS TABLE
(
    [AttemptId] uniqueidentifier NOT NULL PRIMARY KEY,
    [AttemptOrdinal] int NOT NULL,
    [CanonicalAttemptHash] binary(32) NOT NULL,
    [OutcomeCode] nvarchar(32) NOT NULL,
    [ProviderStatusCode] int NULL,
    [StartedAtUtc] datetime2(7) NOT NULL,
    [CompletedAtUtc] datetime2(7) NOT NULL,
    [ResponseByteCount] bigint NULL,
    [ResponseChunkCount] bigint NULL
);
GO
CREATE TYPE [Ace].[UsageRow] AS TABLE
(
    [AttemptId] uniqueidentifier NOT NULL PRIMARY KEY,
    [RequestTokens] bigint NULL,
    [ResponseTokens] bigint NULL,
    [AvailabilityCode] nvarchar(16) NOT NULL,
    [AvailabilityReason] nvarchar(256) NULL,
    [ProviderReported] bit NOT NULL,
    [RecordedAtUtc] datetime2(7) NOT NULL,
    [CacheTokens] bigint NULL
);
GO
CREATE TYPE [Ace].[MetricRow] AS TABLE
(
    [MetricId] uniqueidentifier NOT NULL PRIMARY KEY,
    [AttemptId] uniqueidentifier NOT NULL,
    [MetricOrdinal] int NOT NULL,
    [DirectionCode] nvarchar(16) NOT NULL,
    [MetricCode] nvarchar(64) COLLATE Latin1_General_100_BIN2 NOT NULL,
    [NumericValue] decimal(38, 9) NOT NULL,
    [SourceField] nvarchar(128) NULL,
    [ProviderReported] bit NOT NULL,
    [RecordedAtUtc] datetime2(7) NOT NULL
);
GO

CREATE PROCEDURE [Ace].[IngestAISupervisorExchange]
    @CertificateSha256 binary(32), @DeviceInstallationId uniqueidentifier,
    @IdempotencyKey uniqueidentifier, @PayloadSha256 binary(32), @SourceDeviceDatabaseFileId uniqueidentifier,
    @ExchangeId uniqueidentifier, @ExchangeIdempotencyKey uniqueidentifier, @CanonicalEnvelopeHash binary(32),
    @Harness nvarchar(64), @HarnessVersion nvarchar(64), @Provider nvarchar(64), @Model nvarchar(128), @ModelVersion nvarchar(128),
    @Effort nvarchar(64), @ConversationId nvarchar(256), @SessionId nvarchar(256), @CorrelationId nvarchar(128),
    @EndpointClassification nvarchar(128), @ConsentVersion nvarchar(64), @StartedAtUtc datetime2(7), @RecordedAtUtc datetime2(7),
    @SanitizedPrompt nvarchar(max), @PromptHash binary(32), @PromptClassificationCode varchar(64), @PromptRecordedAtUtc datetime2(7),
    @Tags [Ace].[ExchangeTagRow] READONLY,
    @Attempts [Ace].[AttemptRow] READONLY,
    @Usage [Ace].[UsageRow] READONLY,
    @Metrics [Ace].[MetricRow] READONLY
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;
    DECLARE @entityType uniqueidentifier = 'e63c1ba9-0e34-425f-9a63-f78316987137';

    /* 1. Caller binding (C1): the caller must be bound to this installation, and it must be Active (D6).
          Organization and host come from the registry, never from the payload. */
    IF NOT EXISTS (SELECT 1 FROM Ace.DeviceCallerBinding(@CertificateSha256)) EXEC Ace.RaiseDeviceCallerRefusal @CertificateSha256;
    DECLARE @organization uniqueidentifier, @creator uniqueidentifier, @host uniqueidentifier, @status varchar(16);
    SELECT @organization = OwnerOrganizationId, @creator = EnrolledByUserId, @host = HostId, @status = DeviceInstallationStatusCode
    FROM Ace.DeviceCallerBinding(@CertificateSha256) WHERE DeviceInstallationId = @DeviceInstallationId;
    IF @status IS NULL OR @status = 'Replaced' THROW 63447, N'The installation is replaced or is not the caller''s.', 1;
    IF @status IN ('Enrolled', 'Reactivating') THROW 63441, N'The installation is not active yet.', 1;
    IF @status <> 'Active' THROW 63448, N'The installation is revoked, lost or retired.', 1;

    IF @IdempotencyKey IS NULL OR @PayloadSha256 IS NULL OR @ExchangeId IS NULL OR @ExchangeIdempotencyKey IS NULL
       OR @CanonicalEnvelopeHash IS NULL OR @StartedAtUtc IS NULL OR @RecordedAtUtc IS NULL
       OR @ExchangeId = '00000000-0000-0000-0000-000000000000' OR @ExchangeIdempotencyKey = '00000000-0000-0000-0000-000000000000'
       OR NOT EXISTS (SELECT 1 FROM @Attempts)
       OR EXISTS (SELECT 1 FROM @Metrics AS m WHERE NOT EXISTS (SELECT 1 FROM @Attempts AS a WHERE a.AttemptId = m.AttemptId))
       OR EXISTS (SELECT 1 FROM @Usage AS u WHERE NOT EXISTS (SELECT 1 FROM @Attempts AS a WHERE a.AttemptId = u.AttemptId))
       OR EXISTS (SELECT 1 FROM @Metrics AS m WHERE NOT EXISTS (SELECT 1 FROM Ace.AISupervisorMetricCatalog AS c WHERE c.MetricCode = m.MetricCode))
       OR EXISTS (SELECT 1 FROM @Tags AS t WHERE NOT EXISTS (SELECT 1 FROM Ace.GatherContentTagNamespace AS n WHERE n.NamespaceCode = t.NamespaceCode AND n.AcceptsDeviceUpload = 1))
        THROW 63449, N'Exchange refused: missing, inconsistent or unknown value.', 1;
    IF @SourceDeviceDatabaseFileId IS NOT NULL AND NOT EXISTS (SELECT 1 FROM Ace.DeviceDatabaseFile
        WHERE DeviceDatabaseFileId = @SourceDeviceDatabaseFileId AND DeviceInstallationId = @DeviceInstallationId AND FileKindCode = 'BoltOn')
        THROW 63449, N'Exchange refused: the source file is not a registered BoltOn file of this installation.', 1;

    /* Prompt re-check (design section 5.4): complete tuple, length, SHA-256 of the sanitized UTF-8 text, known code. */
    IF (@SanitizedPrompt IS NULL AND (@PromptHash IS NOT NULL OR @PromptClassificationCode IS NOT NULL OR @PromptRecordedAtUtc IS NOT NULL))
       OR (@SanitizedPrompt IS NOT NULL AND (LEN(@SanitizedPrompt) NOT BETWEEN 1 AND 8192 OR @PromptRecordedAtUtc IS NULL
           OR @PromptHash IS NULL OR @PromptHash <> HASHBYTES('SHA2_256', CAST(@SanitizedPrompt COLLATE Latin1_General_100_CI_AS_SC_UTF8 AS varchar(max)))
           OR @PromptClassificationCode NOT IN ('SanitizerV1.Clean', 'SanitizerV1.Redacted', 'SanitizerV1.Truncated', 'SanitizerV1.RedactedTruncated')))
        THROW 63445, N'Exchange refused: the sanitized prompt fails the gateway check.', 1;

    BEGIN TRANSACTION;
        /* 2. Receipt rule (V6-DV-004). */
        DECLARE @rInstallation uniqueidentifier, @rHash binary(32), @rEntity uniqueidentifier, @rType uniqueidentifier, @rAt datetime2(7);
        SELECT @rInstallation = DeviceInstallationId, @rHash = PayloadSha256, @rEntity = EntityId, @rType = EntityTypeId, @rAt = ReceivedAtUtc
        FROM Ace.DeviceIngestReceipt WITH (UPDLOCK, HOLDLOCK) WHERE IdempotencyKey = @IdempotencyKey;
        IF @rInstallation IS NOT NULL
        BEGIN
            IF @rInstallation <> @DeviceInstallationId OR @rHash <> @PayloadSha256 OR @rEntity <> @ExchangeId OR @rType <> @entityType
                THROW 63443, N'Upload refused: this idempotency key was used with different content.', 1;
            COMMIT TRANSACTION;
            SELECT N'Duplicate' AS Disposition, @rAt AS ReceivedAtUtc;
            RETURN;
        END;
        /* Row-level idempotency (the same exchange may arrive under a new upload key): the stored exchange must be
           the same ExchangeId, ExchangeIdempotencyKey, installation and CanonicalEnvelopeHash, AND an earlier receipt of
           this exchange must carry the same PayloadSha256; then the new key gets a receipt and nothing else is written.
           Any other overlap is refused (63444). */
        DECLARE @xId uniqueidentifier, @xKey uniqueidentifier, @xHash binary(32), @xInstallation uniqueidentifier;
        SELECT @xId = ExchangeId, @xKey = IdempotencyKey, @xHash = CanonicalEnvelopeHash, @xInstallation = DeviceInstallationId
        FROM Ace.AISupervisorExchange WITH (UPDLOCK, HOLDLOCK) WHERE ExchangeId = @ExchangeId OR IdempotencyKey = @ExchangeIdempotencyKey;
        IF @xId IS NOT NULL
        BEGIN
            IF @xId <> @ExchangeId OR @xKey <> @ExchangeIdempotencyKey OR @xHash <> @CanonicalEnvelopeHash OR @xInstallation <> @DeviceInstallationId
               /* 'Duplicate' lets the device delete its rows (V6-DV-052), so the whole item must be byte-identical to an
                  already-receipted upload of this exchange: same canonical payload hash (seek on IX_Ace_DeviceIngestReceipt_Entity). */
               OR NOT EXISTS (SELECT 1 FROM Ace.DeviceIngestReceipt AS r
                              WHERE r.DeviceInstallationId = @DeviceInstallationId AND r.EntityTypeId = @entityType
                                AND r.EntityId = @ExchangeId AND r.PayloadSha256 = @PayloadSha256)
                THROW 63444, N'Exchange refused: this exchange was already uploaded with other content.', 1;
            DECLARE @replayAt datetime2(7) = SYSUTCDATETIME();
            INSERT INTO Ace.DeviceIngestReceipt (IdempotencyKey, DeviceInstallationId, DeviceDatabaseFileId, EntityTypeId, EntityId, PayloadSha256, ReceivedAtUtc, ReceivedByCertificateSha256)
            VALUES (@IdempotencyKey, @DeviceInstallationId, @SourceDeviceDatabaseFileId, @entityType, @ExchangeId, @PayloadSha256, @replayAt, @CertificateSha256);
            COMMIT TRANSACTION;
            SELECT N'Duplicate' AS Disposition, @replayAt AS ReceivedAtUtc;
            RETURN;
        END;

        /* 3. Session rule (design section 4.1): the latest session of this installation that started at or before the exchange. */
        DECLARE @session uniqueidentifier;
        SELECT TOP (1) @session = RuntimeSessionId FROM Ace.RuntimeSession
        WHERE DeviceInstallationId = @DeviceInstallationId AND StartedAtUtc <= @StartedAtUtc ORDER BY StartedAtUtc DESC;
        IF @session IS NULL THROW 63442, N'No runtime session covering this exchange has been received yet (retry later).', 1;

        /* 4. Rows, then the receipt. */
        DECLARE @now datetime2(7) = SYSUTCDATETIME();
        INSERT INTO Ace.AISupervisorExchange (OwnerUserId, OwnerOrganizationId, CreatedByUserId, ExchangeId, IdempotencyKey, CanonicalEnvelopeHash, Harness, HarnessVersion,
            Provider, Model, ModelVersion, Effort, ConversationId, SessionId, CorrelationId, EndpointClassification, ConsentVersion, StartedAtUtc, RecordedAtUtc,
            HostId, DeviceInstallationId, RuntimeSessionId, SourceDeviceDatabaseFileId, ReceivedAtUtc)
        VALUES (NULL, @organization, @creator, @ExchangeId, @ExchangeIdempotencyKey, @CanonicalEnvelopeHash, @Harness, @HarnessVersion,
            @Provider, @Model, @ModelVersion, @Effort, @ConversationId, @SessionId, @CorrelationId, @EndpointClassification, @ConsentVersion, @StartedAtUtc, @RecordedAtUtc,
            @host, @DeviceInstallationId, @session, @SourceDeviceDatabaseFileId, @now);
        IF @SanitizedPrompt IS NOT NULL
            INSERT INTO Ace.AISupervisorPrompt (OwnerUserId, OwnerOrganizationId, CreatedByUserId, ExchangeId, SanitizedPrompt, PromptHash, ClassificationCode, RecordedAtUtc)
            VALUES (NULL, @organization, @creator, @ExchangeId, @SanitizedPrompt, @PromptHash, @PromptClassificationCode, @PromptRecordedAtUtc);
        /* Tag identity is (namespace, code). Each row names its namespace explicitly; only seeded namespaces with
           AcceptsDeviceUpload = 1 are admitted (checked above). Server tag IDs are resolved here; device tag IDs are not uploaded. */
        INSERT INTO Ace.GatherContentSubmittedTag (TagId, TagNamespaceId, TagCode, FirstRecordedAtUtc)
        SELECT NEWID(), n.TagNamespaceId, t.TagCode, @now
        FROM (SELECT DISTINCT NamespaceCode, TagCode FROM @Tags) AS t
        JOIN Ace.GatherContentTagNamespace AS n ON n.NamespaceCode = t.NamespaceCode
        WHERE NOT EXISTS (SELECT 1 FROM Ace.GatherContentSubmittedTag AS g WITH (UPDLOCK, HOLDLOCK)
                          WHERE g.TagNamespaceId = n.TagNamespaceId AND g.TagCode = t.TagCode);
        INSERT INTO Ace.AISupervisorExchangeTag (OwnerUserId, OwnerOrganizationId, CreatedByUserId, ExchangeTagId, ExchangeId, Ordinal, TagId, SubmittedTagText)
        SELECT NULL, @organization, @creator, t.ExchangeTagId, @ExchangeId, t.Ordinal, g.TagId, t.SubmittedTagText
        FROM @Tags AS t
        JOIN Ace.GatherContentTagNamespace AS n ON n.NamespaceCode = t.NamespaceCode
        JOIN Ace.GatherContentSubmittedTag AS g ON g.TagNamespaceId = n.TagNamespaceId AND g.TagCode = t.TagCode;
        INSERT INTO Ace.AISupervisorAttempt (OwnerUserId, OwnerOrganizationId, CreatedByUserId, AttemptId, ExchangeId, AttemptOrdinal, CanonicalAttemptHash, OutcomeCode,
            ProviderStatusCode, StartedAtUtc, CompletedAtUtc, ResponseByteCount, ResponseChunkCount)
        SELECT NULL, @organization, @creator, a.AttemptId, @ExchangeId, a.AttemptOrdinal, a.CanonicalAttemptHash, a.OutcomeCode,
            a.ProviderStatusCode, a.StartedAtUtc, a.CompletedAtUtc, a.ResponseByteCount, a.ResponseChunkCount
        FROM @Attempts AS a;
        INSERT INTO Ace.AISupervisorUsage (OwnerUserId, OwnerOrganizationId, CreatedByUserId, AttemptId, RequestTokens, ResponseTokens, AvailabilityCode, AvailabilityReason,
            ProviderReported, RecordedAtUtc, CacheTokens)
        SELECT NULL, @organization, @creator, u.AttemptId, u.RequestTokens, u.ResponseTokens, u.AvailabilityCode, u.AvailabilityReason,
            u.ProviderReported, u.RecordedAtUtc, u.CacheTokens
        FROM @Usage AS u;
        INSERT INTO Ace.AISupervisorMetric (OwnerUserId, OwnerOrganizationId, CreatedByUserId, MetricId, AttemptId, MetricOrdinal, DirectionCode, MetricCode,
            NumericValue, SourceField, ProviderReported, RecordedAtUtc)
        SELECT NULL, @organization, @creator, m.MetricId, m.AttemptId, m.MetricOrdinal, m.DirectionCode, m.MetricCode,
            m.NumericValue, m.SourceField, m.ProviderReported, m.RecordedAtUtc
        FROM @Metrics AS m;
        INSERT INTO Ace.DeviceIngestReceipt (IdempotencyKey, DeviceInstallationId, DeviceDatabaseFileId, EntityTypeId, EntityId, PayloadSha256, ReceivedAtUtc, ReceivedByCertificateSha256)
        VALUES (@IdempotencyKey, @DeviceInstallationId, @SourceDeviceDatabaseFileId, @entityType, @ExchangeId, @PayloadSha256, @now, @CertificateSha256);
    COMMIT TRANSACTION;
    SELECT N'Accepted' AS Disposition, @now AS ReceivedAtUtc, @session AS RuntimeSessionId;
END;
GO

/* Reader procedures: always scoped to one organization; host, device and session narrow it further. */
CREATE PROCEDURE [Ace].[QueryAISupervisorExchangeTimeline]
    @OwnerOrganizationId uniqueidentifier, @FromUtc datetime2(7), @ToUtc datetime2(7),
    @HostId uniqueidentifier = NULL, @DeviceInstallationId uniqueidentifier = NULL, @RuntimeSessionId uniqueidentifier = NULL
AS
BEGIN
    SET NOCOUNT ON;
    IF @OwnerOrganizationId IS NULL OR @FromUtc IS NULL OR @ToUtc IS NULL OR @ToUtc <= @FromUtc OR DATEDIFF(day, @FromUtc, @ToUtc) > 400
        THROW 63570, N'Timeline query refused: an organization and a window of at most 400 days are required.', 1;
    SELECT e.ExchangeId, e.StartedAtUtc, e.RecordedAtUtc, e.Harness, e.HarnessVersion, e.Provider, e.Model, e.ModelVersion, e.Effort,
           e.ConversationId, e.SessionId, e.CorrelationId, e.EndpointClassification, e.HostId, e.DeviceInstallationId, e.RuntimeSessionId,
           p.ClassificationCode AS PromptClassificationCode, p.SanitizedPrompt,
           (SELECT COUNT(*) FROM Ace.AISupervisorAttempt AS a WHERE a.ExchangeId = e.ExchangeId) AS AttemptCount
    FROM Ace.AISupervisorExchange AS e
    LEFT JOIN Ace.AISupervisorPrompt AS p ON p.ExchangeId = e.ExchangeId
    WHERE e.OwnerOrganizationId = @OwnerOrganizationId AND e.StartedAtUtc >= @FromUtc AND e.StartedAtUtc < @ToUtc
      AND (@HostId IS NULL OR e.HostId = @HostId)
      AND (@DeviceInstallationId IS NULL OR e.DeviceInstallationId = @DeviceInstallationId)
      AND (@RuntimeSessionId IS NULL OR e.RuntimeSessionId = @RuntimeSessionId)
    ORDER BY e.StartedAtUtc, e.ExchangeId;
END;
GO

CREATE PROCEDURE [Ace].[QueryAISupervisorTokenTimeline]
    @OwnerOrganizationId uniqueidentifier, @FromUtc datetime2(7), @ToUtc datetime2(7),
    @HostId uniqueidentifier = NULL, @DeviceInstallationId uniqueidentifier = NULL, @RuntimeSessionId uniqueidentifier = NULL
AS
BEGIN
    SET NOCOUNT ON;
    IF @OwnerOrganizationId IS NULL OR @FromUtc IS NULL OR @ToUtc IS NULL OR @ToUtc <= @FromUtc OR DATEDIFF(day, @FromUtc, @ToUtc) > 400
        THROW 63570, N'Timeline query refused: an organization and a window of at most 400 days are required.', 1;
    SELECT e.ExchangeId, a.AttemptId, a.AttemptOrdinal, a.OutcomeCode, a.ProviderStatusCode, a.StartedAtUtc, a.CompletedAtUtc,
           e.Harness, e.Provider, e.Model, e.HostId, e.DeviceInstallationId, e.RuntimeSessionId,
           u.RequestTokens, u.ResponseTokens, u.CacheTokens, u.AvailabilityCode, u.AvailabilityReason, u.ProviderReported
    FROM Ace.AISupervisorExchange AS e
    JOIN Ace.AISupervisorAttempt AS a ON a.ExchangeId = e.ExchangeId
    LEFT JOIN Ace.AISupervisorUsage AS u ON u.AttemptId = a.AttemptId
    WHERE e.OwnerOrganizationId = @OwnerOrganizationId AND a.StartedAtUtc >= @FromUtc AND a.StartedAtUtc < @ToUtc
      AND (@HostId IS NULL OR e.HostId = @HostId)
      AND (@DeviceInstallationId IS NULL OR e.DeviceInstallationId = @DeviceInstallationId)
      AND (@RuntimeSessionId IS NULL OR e.RuntimeSessionId = @RuntimeSessionId)
    ORDER BY a.StartedAtUtc, a.AttemptId;
END;
GO

/* Retention (D7): 400 days for detail and receipts, 90 days for prompts. Run by an operator or job as dbo; no role may execute it. */
CREATE PROCEDURE [Ace].[AgeOutOperationalData]
    @BatchSize int = 5000
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;
    IF @BatchSize IS NULL OR @BatchSize NOT BETWEEN 1 AND 100000 THROW 63580, N'Age-out refused: batch size out of range.', 1;
    DECLARE @now datetime2(7) = SYSUTCDATETIME();
    DECLARE @promptCutoff datetime2(7) = DATEADD(day, -90, @now), @detailCutoff datetime2(7) = DATEADD(day, -400, @now);
    DECLARE @n bigint, @deleted bigint;

    SET @deleted = 0;
    WHILE 1 = 1
    BEGIN
        DELETE TOP (@BatchSize) FROM Ace.AISupervisorPrompt WHERE RecordedAtUtc < @promptCutoff;
        SET @n = @@ROWCOUNT; SET @deleted += @n; IF @n < @BatchSize BREAK;
    END;
    INSERT INTO Ace.AgeOutRun (AgeOutRunId, EntityTypeId, RetentionDays, CutoffUtc, DetailRowsDeleted, OccurredAtUtc, RunByPrincipalSid)
    VALUES (NEWID(), 'b1c7040c-0e48-4fe0-ad7a-169cf7a73192', 90, @promptCutoff, @deleted, @now, SUSER_SID());

    DECLARE @old TABLE (ExchangeId uniqueidentifier PRIMARY KEY);
    SET @deleted = 0;
    WHILE 1 = 1
    BEGIN
        DELETE FROM @old;
        INSERT INTO @old (ExchangeId) SELECT TOP (@BatchSize) ExchangeId FROM Ace.AISupervisorExchange WHERE ReceivedAtUtc < @detailCutoff ORDER BY ReceivedAtUtc;
        IF @@ROWCOUNT = 0 BREAK;
        BEGIN TRANSACTION;
            DELETE m FROM Ace.AISupervisorMetric AS m JOIN Ace.AISupervisorAttempt AS a ON a.AttemptId = m.AttemptId JOIN @old AS o ON o.ExchangeId = a.ExchangeId;
            SET @deleted += @@ROWCOUNT;
            DELETE u FROM Ace.AISupervisorUsage AS u JOIN Ace.AISupervisorAttempt AS a ON a.AttemptId = u.AttemptId JOIN @old AS o ON o.ExchangeId = a.ExchangeId;
            SET @deleted += @@ROWCOUNT;
            DELETE a FROM Ace.AISupervisorAttempt AS a JOIN @old AS o ON o.ExchangeId = a.ExchangeId;
            SET @deleted += @@ROWCOUNT;
            DELETE t FROM Ace.AISupervisorExchangeTag AS t JOIN @old AS o ON o.ExchangeId = t.ExchangeId;
            SET @deleted += @@ROWCOUNT;
            DELETE p FROM Ace.AISupervisorPrompt AS p JOIN @old AS o ON o.ExchangeId = p.ExchangeId;
            SET @deleted += @@ROWCOUNT;
            DELETE e FROM Ace.AISupervisorExchange AS e JOIN @old AS o ON o.ExchangeId = e.ExchangeId;
            SET @deleted += @@ROWCOUNT;
        COMMIT TRANSACTION;
    END;
    INSERT INTO Ace.AgeOutRun (AgeOutRunId, EntityTypeId, RetentionDays, CutoffUtc, DetailRowsDeleted, OccurredAtUtc, RunByPrincipalSid)
    VALUES (NEWID(), 'e63c1ba9-0e34-425f-9a63-f78316987137', 400, @detailCutoff, @deleted, @now, SUSER_SID());

    SET @deleted = 0;
    WHILE 1 = 1
    BEGIN
        DELETE TOP (@BatchSize) FROM Ace.DeviceIngestReceipt WHERE ReceivedAtUtc < @detailCutoff;
        SET @n = @@ROWCOUNT; SET @deleted += @n; IF @n < @BatchSize BREAK;
    END;
    INSERT INTO Ace.AgeOutRun (AgeOutRunId, EntityTypeId, RetentionDays, CutoffUtc, DetailRowsDeleted, OccurredAtUtc, RunByPrincipalSid)
    VALUES (NEWID(), 'c086a319-9bd5-43fe-9f53-175e42b8d22d', 400, @detailCutoff, @deleted, @now, SUSER_SID());
END;
GO

GRANT EXECUTE ON OBJECT::[Ace].[IngestAISupervisorExchange] TO [AceDeviceGateway];
GRANT EXECUTE ON TYPE::[Ace].[ExchangeTagRow] TO [AceDeviceGateway];
GRANT EXECUTE ON TYPE::[Ace].[AttemptRow] TO [AceDeviceGateway];
GRANT EXECUTE ON TYPE::[Ace].[UsageRow] TO [AceDeviceGateway];
GRANT EXECUTE ON TYPE::[Ace].[MetricRow] TO [AceDeviceGateway];
GRANT EXECUTE ON OBJECT::[Ace].[QueryAISupervisorExchangeTimeline] TO [AceOperationalDataReader];
GRANT EXECUTE ON OBJECT::[Ace].[QueryAISupervisorTokenTimeline] TO [AceOperationalDataReader];
