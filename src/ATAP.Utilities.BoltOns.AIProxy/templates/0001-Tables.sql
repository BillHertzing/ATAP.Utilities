-- AI Proxy private store, schema version 3: the first script of the migrator-managed lineage (Option A, Bill 2026-11-29).
-- BoltOnStoreMigrator runs each script in its own transaction with foreign keys on and records it in
-- SchemaMigrationHistory before committing. 0002-Seed.sql follows. A shipped script is never edited: a change is a
-- new script with the next number.
-- Tables mirror the V6 AISupervisor field list (Ace-OperationalData-Fields.md, 2026-11-29). GUIDs are canonical
-- lower-case 36-character TEXT, UTC times are TEXT yyyy-MM-ddTHH:mm:ss.fffffffZ, hashes are 32-byte BLOBs.
-- The device never stores organization, HostId or RuntimeSessionId: AceCommander derives them at upload.

CREATE TABLE SchemaMigrationHistory
(
  ScriptName TEXT NOT NULL,
  ScriptSha256 TEXT NOT NULL,
  SchemaVersion INTEGER NOT NULL,
  AppliedAtUtc TEXT NOT NULL,
  CONSTRAINT PK_SchemaMigrationHistory PRIMARY KEY (ScriptName),
  CONSTRAINT CK_SchemaMigrationHistory_Sha256 CHECK (length(CAST(ScriptSha256 AS BLOB)) = 64 AND ScriptSha256 NOT GLOB '*[^0-9A-F]*'),
  CONSTRAINT CK_SchemaMigrationHistory_Version CHECK (SchemaVersion > 0)
) STRICT;

-- Tag dictionary (V6 Ace.GatherContentTagNamespace / Ace.GatherContentSubmittedTag). Device-local identities;
-- the upload carries namespace and code, and AceCommander resolves the server tag.
CREATE TABLE AceTagNamespace
(
  TagNamespaceId TEXT NOT NULL,
  NamespaceCode TEXT NOT NULL,
  RecordedAtUtc TEXT NOT NULL,
  CONSTRAINT PK_AceTagNamespace PRIMARY KEY (TagNamespaceId),
  CONSTRAINT UQ_AceTagNamespace_NamespaceCode UNIQUE (NamespaceCode),
  CONSTRAINT CK_AceTagNamespace_NamespaceCode CHECK (length(NamespaceCode) BETWEEN 1 AND 128 AND NamespaceCode = trim(NamespaceCode))
) STRICT;

CREATE TABLE AceTag
(
  TagId TEXT NOT NULL,
  TagNamespaceId TEXT NOT NULL,
  TagCode TEXT NOT NULL,
  FirstRecordedAtUtc TEXT NOT NULL,
  CONSTRAINT PK_AceTag PRIMARY KEY (TagId),
  CONSTRAINT UQ_AceTag_TagNamespaceId_TagCode UNIQUE (TagNamespaceId, TagCode),
  CONSTRAINT FK_AceTag_AceTagNamespace FOREIGN KEY (TagNamespaceId) REFERENCES AceTagNamespace (TagNamespaceId),
  CONSTRAINT CK_AceTag_TagCode CHECK (length(TagCode) BETWEEN 1 AND 256 AND TagCode = trim(TagCode))
) STRICT;

CREATE TABLE AISupervisorMetricCatalog
(
  MetricCode TEXT NOT NULL,
  UnitCode TEXT NOT NULL,
  Description TEXT NOT NULL,
  RecordedAtUtc TEXT NOT NULL,
  CONSTRAINT PK_AISupervisorMetricCatalog PRIMARY KEY (MetricCode),
  CONSTRAINT CK_AISupervisorMetricCatalog_MetricCode CHECK (length(MetricCode) BETWEEN 1 AND 64 AND MetricCode = lower(trim(MetricCode))),
  CONSTRAINT CK_AISupervisorMetricCatalog_UnitCode CHECK (length(UnitCode) BETWEEN 1 AND 32 AND UnitCode = lower(trim(UnitCode))),
  CONSTRAINT CK_AISupervisorMetricCatalog_Description CHECK (length(Description) BETWEEN 1 AND 256)
) STRICT;

CREATE TABLE AISupervisorExchange
(
  ExchangeId TEXT NOT NULL,
  IdempotencyKey TEXT NOT NULL,
  CanonicalEnvelopeHash BLOB NOT NULL,
  Harness TEXT NOT NULL,
  HarnessVersion TEXT NULL,
  Provider TEXT NOT NULL,
  Model TEXT NULL,
  ModelVersion TEXT NULL,
  Effort TEXT NULL,
  ConversationId TEXT NULL,
  SessionId TEXT NULL,
  CorrelationId TEXT NOT NULL,
  EndpointClassification TEXT NOT NULL,
  ConsentVersion TEXT NOT NULL,
  StartedAtUtc TEXT NOT NULL,
  RecordedAtUtc TEXT NOT NULL,
  DeviceInstallationId TEXT NOT NULL CHECK (length(DeviceInstallationId) = 36),
  SourceDeviceDatabaseFileId TEXT NULL CHECK (length(SourceDeviceDatabaseFileId) = 36),
  CONSTRAINT PK_AISupervisorExchange PRIMARY KEY (ExchangeId),
  CONSTRAINT UQ_AISupervisorExchange_IdempotencyKey UNIQUE (IdempotencyKey),
  CONSTRAINT UQ_AISupervisorExchange_ExchangeId_IdempotencyKey UNIQUE (ExchangeId, IdempotencyKey),
  CONSTRAINT CK_AISupervisorExchange_CanonicalEnvelopeHash CHECK (length(CanonicalEnvelopeHash) = 32),
  CONSTRAINT CK_AISupervisorExchange_Harness CHECK (length(Harness) BETWEEN 1 AND 64 AND Harness = trim(Harness)),
  CONSTRAINT CK_AISupervisorExchange_Provider CHECK (length(Provider) BETWEEN 1 AND 64 AND Provider = trim(Provider)),
  CONSTRAINT CK_AISupervisorExchange_CorrelationId CHECK (length(CorrelationId) BETWEEN 1 AND 128 AND CorrelationId = trim(CorrelationId)),
  CONSTRAINT CK_AISupervisorExchange_EndpointClassification CHECK (length(EndpointClassification) BETWEEN 1 AND 128 AND EndpointClassification = trim(EndpointClassification)),
  CONSTRAINT CK_AISupervisorExchange_ConsentVersion CHECK (length(ConsentVersion) BETWEEN 1 AND 64 AND ConsentVersion = trim(ConsentVersion)),
  CONSTRAINT CK_AISupervisorExchange_OptionalDescriptors CHECK (
        (HarnessVersion IS NULL OR (length(HarnessVersion) BETWEEN 1 AND 64 AND HarnessVersion = trim(HarnessVersion)))
    AND (Model IS NULL OR (length(Model) BETWEEN 1 AND 128 AND Model = trim(Model)))
    AND (ModelVersion IS NULL OR (length(ModelVersion) BETWEEN 1 AND 128 AND ModelVersion = trim(ModelVersion)))
    AND (Effort IS NULL OR (length(Effort) BETWEEN 1 AND 64 AND Effort = trim(Effort)))
    AND (ConversationId IS NULL OR (length(ConversationId) BETWEEN 1 AND 256 AND ConversationId = trim(ConversationId)))
    AND (SessionId IS NULL OR (length(SessionId) BETWEEN 1 AND 256 AND SessionId = trim(SessionId)))),
  CONSTRAINT CK_AISupervisorExchange_Times CHECK (RecordedAtUtc >= StartedAtUtc)
) STRICT;

-- Uploaded (90-day retention in V6). Written only after the device sanitizer (SanitizerV1) ran.
CREATE TABLE AISupervisorPrompt
(
  ExchangeId TEXT NOT NULL,
  SanitizedPrompt TEXT NOT NULL,
  PromptHash BLOB NOT NULL,
  ClassificationCode TEXT NOT NULL,
  RecordedAtUtc TEXT NOT NULL,
  CONSTRAINT PK_AISupervisorPrompt PRIMARY KEY (ExchangeId),
  CONSTRAINT FK_AISupervisorPrompt_Exchange FOREIGN KEY (ExchangeId) REFERENCES AISupervisorExchange (ExchangeId),
  CONSTRAINT CK_AISupervisorPrompt_SanitizedPrompt CHECK (length(SanitizedPrompt) BETWEEN 1 AND 8192),
  CONSTRAINT CK_AISupervisorPrompt_PromptHash CHECK (length(PromptHash) = 32),
  CONSTRAINT CK_AISupervisorPrompt_ClassificationCode CHECK (ClassificationCode IN (
    'SanitizerV1.Clean', 'SanitizerV1.Redacted', 'SanitizerV1.Truncated', 'SanitizerV1.RedactedTruncated'))
) STRICT;

CREATE TABLE AISupervisorExchangeTag
(
  ExchangeTagId TEXT NOT NULL,
  ExchangeId TEXT NOT NULL,
  Ordinal INTEGER NOT NULL,
  TagId TEXT NOT NULL,
  SubmittedTagText TEXT NOT NULL,
  CONSTRAINT PK_AISupervisorExchangeTag PRIMARY KEY (ExchangeTagId),
  CONSTRAINT FK_AISupervisorExchangeTag_Exchange FOREIGN KEY (ExchangeId) REFERENCES AISupervisorExchange (ExchangeId),
  CONSTRAINT FK_AISupervisorExchangeTag_AceTag FOREIGN KEY (TagId) REFERENCES AceTag (TagId),
  CONSTRAINT CK_AISupervisorExchangeTag_Ordinal CHECK (Ordinal BETWEEN 0 AND 2147483646),
  CONSTRAINT CK_AISupervisorExchangeTag_SubmittedTagText CHECK (length(SubmittedTagText) BETWEEN 1 AND 256 AND SubmittedTagText = trim(SubmittedTagText))
) STRICT;

CREATE INDEX IX_AISupervisorExchangeTag_ExchangeId_Ordinal
  ON AISupervisorExchangeTag (ExchangeId, Ordinal, ExchangeTagId);
CREATE INDEX IX_AISupervisorExchangeTag_TagId_ExchangeId
  ON AISupervisorExchangeTag (TagId, ExchangeId);

CREATE TABLE AISupervisorAttempt
(
  AttemptId TEXT NOT NULL,
  ExchangeId TEXT NOT NULL,
  AttemptOrdinal INTEGER NOT NULL,
  CanonicalAttemptHash BLOB NOT NULL,
  OutcomeCode TEXT NOT NULL,
  ProviderStatusCode INTEGER NULL,
  StartedAtUtc TEXT NOT NULL,
  CompletedAtUtc TEXT NOT NULL,
  ResponseByteCount INTEGER NULL,
  ResponseChunkCount INTEGER NULL,
  CONSTRAINT PK_AISupervisorAttempt PRIMARY KEY (AttemptId),
  CONSTRAINT UQ_AISupervisorAttempt_Exchange_Ordinal UNIQUE (ExchangeId, AttemptOrdinal),
  CONSTRAINT FK_AISupervisorAttempt_Exchange FOREIGN KEY (ExchangeId) REFERENCES AISupervisorExchange (ExchangeId),
  CONSTRAINT CK_AISupervisorAttempt_AttemptOrdinal CHECK (AttemptOrdinal BETWEEN 0 AND 2147483646),
  CONSTRAINT CK_AISupervisorAttempt_CanonicalAttemptHash CHECK (length(CanonicalAttemptHash) = 32),
  CONSTRAINT CK_AISupervisorAttempt_OutcomeCode CHECK (OutcomeCode IN ('Completed', 'Failed', 'Cancelled', 'Abandoned')),
  CONSTRAINT CK_AISupervisorAttempt_ProviderStatusCode CHECK (ProviderStatusCode IS NULL OR ProviderStatusCode BETWEEN 100 AND 599),
  CONSTRAINT CK_AISupervisorAttempt_Times CHECK (CompletedAtUtc >= StartedAtUtc),
  CONSTRAINT CK_AISupervisorAttempt_Counts CHECK ((ResponseByteCount IS NULL OR ResponseByteCount >= 0) AND (ResponseChunkCount IS NULL OR ResponseChunkCount >= 0))
) STRICT;

CREATE INDEX IX_AISupervisorAttempt_ExchangeId_StartedAtUtc
  ON AISupervisorAttempt (ExchangeId, StartedAtUtc, AttemptId);

CREATE TABLE AISupervisorUsage
(
  AttemptId TEXT NOT NULL,
  RequestTokens INTEGER NULL,
  ResponseTokens INTEGER NULL,
  AvailabilityCode TEXT NOT NULL,
  AvailabilityReason TEXT NULL,
  ProviderReported INTEGER NOT NULL,
  RecordedAtUtc TEXT NOT NULL,
  CacheTokens INTEGER NULL,
  CONSTRAINT PK_AISupervisorUsage PRIMARY KEY (AttemptId),
  CONSTRAINT FK_AISupervisorUsage_Attempt FOREIGN KEY (AttemptId) REFERENCES AISupervisorAttempt (AttemptId),
  CONSTRAINT CK_AISupervisorUsage_Counts CHECK ((RequestTokens IS NULL OR RequestTokens >= 0) AND (ResponseTokens IS NULL OR ResponseTokens >= 0) AND (CacheTokens IS NULL OR CacheTokens >= 0)),
  CONSTRAINT CK_AISupervisorUsage_Availability CHECK (
       (AvailabilityCode = 'Complete' AND RequestTokens IS NOT NULL AND ResponseTokens IS NOT NULL)
    OR (AvailabilityCode = 'Partial' AND ((RequestTokens IS NULL) <> (ResponseTokens IS NULL)))
    OR (AvailabilityCode = 'Missing' AND RequestTokens IS NULL AND ResponseTokens IS NULL)),
  CONSTRAINT CK_AISupervisorUsage_Reason CHECK (
       (AvailabilityCode = 'Complete' AND AvailabilityReason IS NULL)
    OR (AvailabilityCode <> 'Complete' AND AvailabilityReason IS NOT NULL AND length(AvailabilityReason) BETWEEN 1 AND 256 AND AvailabilityReason = trim(AvailabilityReason))),
  CONSTRAINT CK_AISupervisorUsage_ProviderReported CHECK (ProviderReported IN (0, 1))
) STRICT;

-- NumericValue preserves decimal(38,9) as exact text.
CREATE TABLE AISupervisorMetric
(
  MetricId TEXT NOT NULL,
  AttemptId TEXT NOT NULL,
  MetricOrdinal INTEGER NOT NULL,
  DirectionCode TEXT NOT NULL,
  MetricCode TEXT NOT NULL,
  NumericValue TEXT NOT NULL,
  SourceField TEXT NULL,
  ProviderReported INTEGER NOT NULL,
  RecordedAtUtc TEXT NOT NULL,
  CONSTRAINT PK_AISupervisorMetric PRIMARY KEY (MetricId),
  CONSTRAINT FK_AISupervisorMetric_Attempt FOREIGN KEY (AttemptId) REFERENCES AISupervisorAttempt (AttemptId),
  CONSTRAINT FK_AISupervisorMetric_Catalog FOREIGN KEY (MetricCode) REFERENCES AISupervisorMetricCatalog (MetricCode),
  CONSTRAINT CK_AISupervisorMetric_MetricOrdinal CHECK (MetricOrdinal BETWEEN 0 AND 2147483646),
  CONSTRAINT CK_AISupervisorMetric_DirectionCode CHECK (DirectionCode IN ('Request', 'Response', 'Exchange')),
  CONSTRAINT CK_AISupervisorMetric_NumericValueForm CHECK (
        (NumericValue GLOB '[0-9]*' OR NumericValue GLOB '-[0-9]*')
    AND substr(NumericValue, 2) NOT GLOB '*[^0-9.]*'
    AND NumericValue NOT GLOB '*.*.*'
    AND NumericValue NOT GLOB '*.'
    AND (CASE WHEN instr(NumericValue, '.') = 0
              THEN length(ltrim(NumericValue, '-'))
              ELSE instr(ltrim(NumericValue, '-'), '.') - 1 END) <= 29
    AND (instr(NumericValue, '.') = 0 OR length(NumericValue) - instr(NumericValue, '.') <= 9)),
  CONSTRAINT CK_AISupervisorMetric_SourceField CHECK (SourceField IS NULL OR length(SourceField) BETWEEN 1 AND 128),
  CONSTRAINT CK_AISupervisorMetric_ProviderReported CHECK (ProviderReported IN (0, 1))
) STRICT;

CREATE INDEX IX_AISupervisorMetric_AttemptId_Code
  ON AISupervisorMetric (AttemptId, MetricCode, MetricOrdinal);

-- Device only, never uploaded: raw request and response bodies and header metadata.
CREATE TABLE AISupervisorRequest
(
  AttemptId TEXT NOT NULL,
  ProtocolCode TEXT NOT NULL CHECK (ProtocolCode IN ('Http1', 'Http2', 'WebSocketHttp1', 'WebSocketHttp2')),
  Method TEXT NULL,
  Scheme TEXT NULL,
  Authority TEXT NULL,
  Path TEXT NULL,
  HeaderMetadataJson TEXT NULL CHECK (HeaderMetadataJson IS NULL OR json_type(HeaderMetadataJson) = 'object'),
  ContentType TEXT NULL,
  ContentEncoding TEXT NULL,
  BodyFormatCode TEXT NULL CHECK (BodyFormatCode IN ('HttpEntityBytes', 'WebSocketMessages')),
  BodyBytes BLOB NULL,
  ObservedByteCount INTEGER NULL CHECK (ObservedByteCount >= 0),
  StoredByteCount INTEGER NULL CHECK (StoredByteCount >= 0),
  BodySha256 BLOB NULL CHECK (length(BodySha256) = 32),
  CaptureStatusCode TEXT NOT NULL CHECK (CaptureStatusCode IN (
    'Stored', 'Redacted', 'Absent', 'Opaque', 'Incomplete', 'TooLarge', 'PolicyOmitted')),
  CaptureReasonCode TEXT NULL,
  CapturedAtUtc TEXT NOT NULL,
  PRIMARY KEY (AttemptId),
  FOREIGN KEY (AttemptId) REFERENCES AISupervisorAttempt (AttemptId),
  CHECK (
    (BodyBytes IS NULL AND StoredByteCount IS NULL AND BodySha256 IS NULL AND BodyFormatCode IS NULL
       AND CaptureStatusCode NOT IN ('Stored', 'Redacted'))
    OR
    (BodyBytes IS NOT NULL AND StoredByteCount IS NOT NULL AND StoredByteCount = length(BodyBytes)
       AND BodySha256 IS NOT NULL AND BodyFormatCode IS NOT NULL
       AND CaptureStatusCode IN ('Stored', 'Redacted', 'Incomplete'))
  ),
  CHECK (
    (CaptureStatusCode = 'Stored' AND CaptureReasonCode IS NULL AND ObservedByteCount IS NOT NULL)
    OR (CaptureStatusCode <> 'Stored' AND CaptureReasonCode IS NOT NULL
        AND length(CaptureReasonCode) BETWEEN 1 AND 64 AND CaptureReasonCode = trim(CaptureReasonCode))
  )
) STRICT;

CREATE TABLE AISupervisorResponse
(
  AttemptId TEXT NOT NULL,
  ProtocolCode TEXT NOT NULL CHECK (ProtocolCode IN ('Http1', 'Http2', 'WebSocketHttp1', 'WebSocketHttp2')),
  StatusCode INTEGER NULL CHECK (StatusCode BETWEEN 100 AND 599),
  ProviderRequestId TEXT NULL,
  HeaderMetadataJson TEXT NULL CHECK (HeaderMetadataJson IS NULL OR json_type(HeaderMetadataJson) = 'object'),
  ContentType TEXT NULL,
  ContentEncoding TEXT NULL,
  BodyFormatCode TEXT NULL CHECK (BodyFormatCode IN ('HttpEntityBytes', 'WebSocketMessages')),
  BodyBytes BLOB NULL,
  ObservedByteCount INTEGER NULL CHECK (ObservedByteCount >= 0),
  StoredByteCount INTEGER NULL CHECK (StoredByteCount >= 0),
  BodySha256 BLOB NULL CHECK (length(BodySha256) = 32),
  CaptureStatusCode TEXT NOT NULL CHECK (CaptureStatusCode IN (
    'Stored', 'Redacted', 'Absent', 'Opaque', 'Incomplete', 'TooLarge', 'PolicyOmitted')),
  CaptureReasonCode TEXT NULL,
  CapturedAtUtc TEXT NOT NULL,
  PRIMARY KEY (AttemptId),
  FOREIGN KEY (AttemptId) REFERENCES AISupervisorAttempt (AttemptId),
  CHECK (
    (BodyBytes IS NULL AND StoredByteCount IS NULL AND BodySha256 IS NULL AND BodyFormatCode IS NULL
       AND CaptureStatusCode NOT IN ('Stored', 'Redacted'))
    OR
    (BodyBytes IS NOT NULL AND StoredByteCount IS NOT NULL AND StoredByteCount = length(BodyBytes)
       AND BodySha256 IS NOT NULL AND BodyFormatCode IS NOT NULL
       AND CaptureStatusCode IN ('Stored', 'Redacted', 'Incomplete'))
  ),
  CHECK (
    (CaptureStatusCode = 'Stored' AND CaptureReasonCode IS NULL AND ObservedByteCount IS NOT NULL)
    OR (CaptureStatusCode <> 'Stored' AND CaptureReasonCode IS NOT NULL
        AND length(CaptureReasonCode) BETWEEN 1 AND 64 AND CaptureReasonCode = trim(CaptureReasonCode))
  )
) STRICT;

-- Device only: upload tracking for one exchange (stream AISupervisorExchange). The key is the exchange's own
-- IdempotencyKey, which is also the Core Outbox key. States are BoltOnUploadState plus two device-only states:
-- NotEnqueued (not yet durable in Core's Outbox, or throttled) and EnqueueRefused (Core refused the batch: a BoltOn
-- defect, never resent). Up rows are deleted only after an Acknowledged receipt (V6-DV-052).
CREATE TABLE AISupervisorUpload
(
  ExchangeId TEXT NOT NULL,
  IdempotencyKey TEXT NOT NULL,
  StateCode TEXT NOT NULL,
  PayloadSha256 BLOB NULL,
  AttemptCount INTEGER NOT NULL,
  CreatedAtUtc TEXT NOT NULL,
  LastAttemptAtUtc TEXT NULL,
  NextAttemptAtUtc TEXT NULL,
  ReceiptAtUtc TEXT NULL,
  RefusalCode TEXT NULL,
  ReleasedAtUtc TEXT NULL,
  CONSTRAINT PK_AISupervisorUpload PRIMARY KEY (ExchangeId),
  CONSTRAINT UQ_AISupervisorUpload_IdempotencyKey UNIQUE (IdempotencyKey),
  CONSTRAINT FK_AISupervisorUpload_Exchange FOREIGN KEY (ExchangeId, IdempotencyKey)
    REFERENCES AISupervisorExchange (ExchangeId, IdempotencyKey),
  CONSTRAINT CK_AISupervisorUpload_StateCode CHECK (StateCode IN (
    'NotEnqueued', 'Pending', 'Sent', 'Acknowledged', 'RefusedRetryable', 'RefusedFinal', 'EnqueueRefused')),
  CONSTRAINT CK_AISupervisorUpload_PayloadSha256 CHECK (
       (PayloadSha256 IS NULL AND StateCode = 'NotEnqueued')
    OR (PayloadSha256 IS NOT NULL AND length(PayloadSha256) = 32)),
  CONSTRAINT CK_AISupervisorUpload_AttemptCount CHECK (AttemptCount >= 0),
  CONSTRAINT CK_AISupervisorUpload_Receipt CHECK ((ReceiptAtUtc IS NOT NULL) = (StateCode = 'Acknowledged')),
  CONSTRAINT CK_AISupervisorUpload_Refusal CHECK (
       (StateCode IN ('RefusedRetryable', 'RefusedFinal', 'EnqueueRefused') AND RefusalCode IS NOT NULL
          AND length(RefusalCode) BETWEEN 1 AND 64 AND RefusalCode = trim(RefusalCode))
    OR (StateCode NOT IN ('RefusedRetryable', 'RefusedFinal', 'EnqueueRefused') AND RefusalCode IS NULL)),
  CONSTRAINT CK_AISupervisorUpload_Released CHECK (
    ReleasedAtUtc IS NULL OR StateCode IN ('Acknowledged', 'RefusedFinal', 'EnqueueRefused'))
) STRICT;

CREATE INDEX IX_AISupervisorUpload_StateCode_NextAttemptAtUtc
  ON AISupervisorUpload (StateCode, NextAttemptAtUtc, ExchangeId);

PRAGMA main.application_id = 0x41545058;
PRAGMA main.user_version = 3;
