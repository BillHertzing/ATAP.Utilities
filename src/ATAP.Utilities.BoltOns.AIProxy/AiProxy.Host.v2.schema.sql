-- Private AI Proxy capture schema v2.
-- Apply in a caller-owned transaction with foreign_keys enabled.
-- The caller authenticates the target before opening it.
CREATE TEMP TABLE AiProxyV2Preflight
(
  ApplicationId INTEGER NOT NULL,
  SchemaVersion INTEGER NOT NULL,
  ObjectCount INTEGER NOT NULL CHECK (ObjectCount = 0),
  ForeignKeys INTEGER NOT NULL CHECK (ForeignKeys = 1),
  CHECK ((ApplicationId = 0 AND SchemaVersion = 0) OR
         (ApplicationId = 0x41545058 AND SchemaVersion = 1))
) STRICT;

INSERT INTO temp.AiProxyV2Preflight
SELECT (SELECT application_id FROM pragma_application_id),
       (SELECT user_version FROM pragma_user_version),
       (SELECT count(*) FROM main.sqlite_schema WHERE substr(name, 1, 7) <> 'sqlite_'),
       (SELECT foreign_keys FROM pragma_foreign_keys);

DROP TABLE temp.AiProxyV2Preflight;

-- Tag identity uses canonical keys supplied by the classification boundary.
-- SQLite NOCASE does not implement the historical SQL Server collation.

CREATE TABLE AceTagNamespace
(
  TagNamespaceId TEXT NOT NULL,
  NamespaceCode TEXT NOT NULL,
  RecordedAtUtc TEXT NOT NULL,
  CONSTRAINT PK_AceTagNamespace PRIMARY KEY (TagNamespaceId),
  CONSTRAINT UQ_AceTagNamespace_NamespaceCode UNIQUE (NamespaceCode),
  CONSTRAINT CK_AceTagNamespace_NamespaceCode CHECK (length(NamespaceCode) BETWEEN 1 AND 128 AND NamespaceCode = trim(NamespaceCode))
) STRICT;

-- Ace.Tag (V00060).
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

-- Ace.AISupervisorExchange (V00070:39).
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
  DeviceDatabaseFileId TEXT NULL CHECK (length(DeviceDatabaseFileId) = 36),
  CONSTRAINT PK_AISupervisorExchange PRIMARY KEY (ExchangeId),
  CONSTRAINT UQ_AISupervisorExchange_IdempotencyKey UNIQUE (IdempotencyKey),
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

-- Ace.AISupervisorPrompt (V00070:97). One row per exchange, written only when a sanitized prompt is given.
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
  CONSTRAINT CK_AISupervisorPrompt_ClassificationCode CHECK (length(ClassificationCode) BETWEEN 1 AND 64 AND ClassificationCode = trim(ClassificationCode))
) STRICT;

-- Ace.AISupervisorExchangeTag (V00070:115).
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

-- Ace.AISupervisorAttempt (V00070:141).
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

-- Ace.AISupervisorUsage (V00070:173; CacheTokens added by V00150:37, kept last as in SQL Server).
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

-- Ace.AISupervisorMetric (V00070:220). NumericValue preserves decimal(38,9) as exact text.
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

INSERT INTO AceTagNamespace (TagNamespaceId, NamespaceCode, RecordedAtUtc) VALUES
  ('f037455a-ce98-4d9f-8f30-3d8bcc04f6cc', 'aisupervisor-classified', '2026-09-01T00:00:00.0000000Z');

INSERT INTO AISupervisorMetricCatalog (MetricCode, UnitCode, Description, RecordedAtUtc) VALUES
  ('cache_read_tokens', 'tokens', 'Provider-reported cache-read token count.', '2026-09-01T00:00:00.0000000Z'),
  ('cache_write_tokens', 'tokens', 'Provider-reported cache-write token count.', '2026-09-01T00:00:00.0000000Z'),
  ('reasoning_tokens', 'tokens', 'Provider-reported thinking or reasoning token count.', '2026-09-01T00:00:00.0000000Z'),
  ('response_bytes', 'bytes', 'Observed response byte count.', '2026-09-01T00:00:00.0000000Z'),
  ('response_chunks', 'chunks', 'Observed response chunk count.', '2026-09-01T00:00:00.0000000Z'),
  ('tool_tokens', 'tokens', 'Provider-reported tool token count.', '2026-09-01T00:00:00.0000000Z'),
  ('input_tokens', 'tokens', 'Provider input tokens before separately counted cache activity.', '2026-11-24T00:00:00.0000000Z'),
  ('total_tokens', 'tokens', 'Provider-reported total token count.', '2026-11-24T00:00:00.0000000Z'),
  ('cache_write_5m_tokens', 'tokens', 'Provider cache-write tokens with a five-minute lifetime.', '2026-11-24T00:00:00.0000000Z'),
  ('cache_write_1h_tokens', 'tokens', 'Provider cache-write tokens with a one-hour lifetime.', '2026-11-24T00:00:00.0000000Z'),
  ('cache_write_30m_tokens', 'tokens', 'Provider cache-write tokens with a thirty-minute lifetime.', '2026-11-24T00:00:00.0000000Z'),
  ('cache_write_12h_tokens', 'tokens', 'Provider cache-write tokens with a twelve-hour lifetime.', '2026-11-24T00:00:00.0000000Z');

PRAGMA main.application_id = 0x41545058;
PRAGMA main.user_version = 2;
