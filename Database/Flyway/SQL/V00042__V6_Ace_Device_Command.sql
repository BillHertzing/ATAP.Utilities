/*
  V00042 (DRAFT 1, 2026-12-02): device commands (BoltOn UI unit U8; AceCommander side U9, device side U7).
  A forward migration on top of V00041; V00010-V00041 are never edited.
  Source: the V6 note "V6: items for the next forward schema migration", section 1a (SHA-256 5D436F3D...5832),
  _Planning InformationForTheFuture\Sprint0018\V6Database\V6-Next-Migration-Pending-Items.md.
  Bill decided O2 directly, 2026-12-02: "Make the table general as recommended." So the table is Ace.DeviceCommand.

  Creates four tables with their seeds, one trigger and five procedures:
    - Ace.DeviceCommandKind: the (CommandVersion, Kind) pairs and their lifetime limits. v1: SetSetting, ResetSetting and
      InvokeAction, each 300 to 86400 seconds.
    - Ace.DeviceCommandField: the exact top-level name set of each pair (case-sensitive, all required).
    - Ace.DeviceCommandOutcome: the five outcome codes (Applied, Stored, NotConfirmed, Refused, Failed).
    - Ace.DeviceCommandOutcomeRule: the allowed (CommandVersion, Kind, OutcomeCode) pairs with ReasonCodeRule and
      RevisionRule. A pair that is not listed is refused.
    - Ace.DeviceCommand: one row per command; the exact bytes as issued, their SHA-256, the bound fields extracted from
      the bytes, the delivery state, the device's outcome and the quarantine evidence. Rows are never deleted.
    - Ace.TR_DeviceCommand_Guard: the bytes, hash, bound fields and owner never change; Signature and SigningKeyId go
      from NULL to a value once, together; only the state moves of note item 8 are allowed.
    - Ace.EnqueueDeviceCommand, Ace.FetchDeviceCommands, Ace.ReadDeviceCommand, Ace.RecordDeviceCommandResult and
      Ace.QuarantineDeviceCommand, in the shape of the U9a handoff (A223CBC5...AE2D) with the note's changes.

  State moves (note item 8): Queued to Delivered (sets DeliveredAtUtc); Delivered to Completed, once, at any time, with
  the outcome; Queued to Expired, only if never delivered; Queued or Delivered to Quarantined. Completed, Expired and
  Quarantined are terminal. A row quarantined after delivery still accepts its outcome once; its state stays Quarantined.
  "Unconfirmed" is not stored: it is Delivered with no outcome after ExpiresAtUtc.

  The bytes (note items 2 to 4). Enqueue recomputes everything from @CommandBytes and checks each parameter against it:
    - 2 to 16384 bytes, SHA-256 equal to @CommandSha256, no UTF-8 BOM.
    - Exactly one UTF-8 JSON object. SQL Server 2022 cannot reinterpret varbinary as UTF-8 text directly (a cast goes
      through the database's code page), so the bytes are decoded by the XML parser inside a CDATA section and then
      re-encoded as UTF-8; the result must equal the bytes exactly. This also refuses invalid UTF-8, a carriage return
      (the XML parser normalizes line ends) and the sequence ]]> anywhere in the bytes. U9's writer emits none of these.
    - No repeated name in any object at any depth (case-sensitive), found by a recursive walk of OPENJSON.
    - The top-level names equal the pair's set exactly (Ace.DeviceCommandField, binary collation).
    - The v1 type rules: commandVersion is the number token 1; id and deviceInstallationId are lower-case GUID strings;
      instanceName (at most 128 characters), name and productCode are non-empty strings; issuedAtUtc and expiresAtUtc
      are yyyy-MM-ddTHH:mm:ssZ; expectedRevision is digits only, within bigint; newValue is a string, a boolean, or an
      integer (optional leading -, digits only, within bigint). A null is refused like a missing name. A number with
      '.', 'e' or 'E' is refused.
    - The lifetime is within the pair's limits. productCode follows Core's rule (two or more dot-separated segments of
      lower-case letters and digits, single hyphens inside a segment, at most 100 characters).
    - Every bound column is stored from the bytes; the parameters must equal the bytes' values exactly.
  Item 1: enqueue and fetch take UPDLOCK, HOLDLOCK on the installation row, so a device's DeliverySequence order is its
  commit order.

  Refusals, in the new block 63620-63639 (63617-63619 stay free for V00041's family):
    63620 UnknownCommand: no command with that ID for the caller's installation (U9: 404).
    63621 ResultConflict: never delivered, a different outcome than the one recorded, a hash mismatch, or an outcome,
          reason or revision the rule table does not allow (U9: 409).
    63622 EnqueueRefused: a check on the bytes, the parameters, the lifetime or the owner failed; the message names the
          rule in parentheses.
    63623 reserved (CertificateNotBound in the note). An unbound caller is refused by Ace.RaiseDeviceCallerRefusal
          (V00036) exactly as on every other device route: 63440, 63447 or 63448; a not-yet-active installation is 63441.
    63624 migration precondition only; a caller never sees it.
    63625 a device command row is never deleted, its frozen columns never change, and only the item 8 moves happen
          (trigger).
    63626 quarantine refused: the row is Completed or Expired, so it is never sent again.
    63627-63639 are free. 63449 (missing or invalid value) is reused. Temporary failures (1205 deadlock, 1222 lock
    timeout, timeouts) are never caught or renamed; every procedure that locks sets LOCK_TIMEOUT 5000.

  Grants (note item 12): AceCommanderService gets EXECUTE on FetchDeviceCommands, ReadDeviceCommand,
  RecordDeviceCommandResult and QuarantineDeviceCommand. EnqueueDeviceCommand has no grant until the admin enqueue
  route's role exists (a later migration); until then only the database owner runs it. No table grants.

  Not here: signing keys and verification (security hardening; Signature and SigningKeyId stay NULL); the consent kinds
  (U12); a viewer registry (FetchDeviceCommands returns ViewerAttached = 0 until one exists); a security-event table
  (AceCommander logs quarantines and late outcomes).
*/
SET NOCOUNT ON;
SET XACT_ABORT ON;

IF OBJECT_ID(N'Ace.AceCommanderService', N'U') IS NULL
   OR OBJECT_ID(N'Ace.DeviceInstallation', N'U') IS NULL
   OR OBJECT_ID(N'Ace.DeviceCallerBinding', N'IF') IS NULL
   OR OBJECT_ID(N'Ace.RaiseDeviceCallerRefusal', N'P') IS NULL
   OR OBJECT_ID(N'Ace.BootstrapFirstUser', N'P') IS NULL
   OR DATABASE_PRINCIPAL_ID(N'AceCommanderService') IS NULL
   OR OBJECT_ID(N'Ace.DeviceCommand', N'U') IS NOT NULL
    THROW 63624, N'V00042 requires V00041.', 1;
GO

/* ---------- Lookups ---------- */

/* The command kinds of each envelope version and their lifetime limits (note item 3). U12 adds its kinds here. */
CREATE TABLE [Ace].[DeviceCommandKind]
(
    [CommandVersion] tinyint NOT NULL,
    [Kind] varchar(32) COLLATE Latin1_General_100_BIN2 NOT NULL,
    [MinimumLifetimeSeconds] int NOT NULL,
    [MaximumLifetimeSeconds] int NOT NULL,
    CONSTRAINT [PK_Ace_DeviceCommandKind] PRIMARY KEY ([CommandVersion], [Kind]),
    CONSTRAINT [CK_Ace_DeviceCommandKind_Version] CHECK ([CommandVersion] >= 1),
    CONSTRAINT [CK_Ace_DeviceCommandKind_Kind] CHECK (LEN([Kind]) BETWEEN 1 AND 32 AND [Kind] NOT LIKE '%[^A-Za-z0-9]%'),
    CONSTRAINT [CK_Ace_DeviceCommandKind_Lifetime] CHECK ([MinimumLifetimeSeconds] >= 300 AND [MaximumLifetimeSeconds] >= [MinimumLifetimeSeconds])
);
INSERT INTO [Ace].[DeviceCommandKind] ([CommandVersion], [Kind], [MinimumLifetimeSeconds], [MaximumLifetimeSeconds]) VALUES
    (1, 'SetSetting', 300, 86400), (1, 'ResetSetting', 300, 86400), (1, 'InvokeAction', 300, 86400);

/* The exact top-level name set of each kind (note item 3, the v1 sets). All are required; any other name is refused. */
CREATE TABLE [Ace].[DeviceCommandField]
(
    [CommandVersion] tinyint NOT NULL,
    [Kind] varchar(32) COLLATE Latin1_General_100_BIN2 NOT NULL,
    [FieldName] varchar(64) COLLATE Latin1_General_100_BIN2 NOT NULL,
    CONSTRAINT [PK_Ace_DeviceCommandField] PRIMARY KEY ([CommandVersion], [Kind], [FieldName]),
    CONSTRAINT [FK_Ace_DeviceCommandField_Kind] FOREIGN KEY ([CommandVersion], [Kind]) REFERENCES [Ace].[DeviceCommandKind] ([CommandVersion], [Kind]),
    CONSTRAINT [CK_Ace_DeviceCommandField_Name] CHECK (LEN([FieldName]) BETWEEN 1 AND 64 AND [FieldName] NOT LIKE '%[^A-Za-z0-9]%')
);
INSERT INTO [Ace].[DeviceCommandField] ([CommandVersion], [Kind], [FieldName])
SELECT k.[CommandVersion], k.[Kind], f.[FieldName]
FROM [Ace].[DeviceCommandKind] AS k
CROSS JOIN (VALUES ('commandVersion'), ('id'), ('deviceInstallationId'), ('instanceName'), ('issuedAtUtc'), ('expiresAtUtc'),
                   ('productCode'), ('kind')) AS f ([FieldName])
WHERE k.[CommandVersion] = 1;
INSERT INTO [Ace].[DeviceCommandField] ([CommandVersion], [Kind], [FieldName]) VALUES
    (1, 'SetSetting', 'name'), (1, 'SetSetting', 'newValue'), (1, 'SetSetting', 'expectedRevision'),
    (1, 'ResetSetting', 'name'), (1, 'ResetSetting', 'expectedRevision'),
    (1, 'InvokeAction', 'name');

/* The outcomes a device reports (U7's definitive list, Core B-01, 2026-12-02). */
CREATE TABLE [Ace].[DeviceCommandOutcome]
(
    [OutcomeCode] varchar(16) COLLATE Latin1_General_100_BIN2 NOT NULL,
    [Ordinal] tinyint NOT NULL,
    CONSTRAINT [PK_Ace_DeviceCommandOutcome] PRIMARY KEY ([OutcomeCode]),
    CONSTRAINT [UQ_Ace_DeviceCommandOutcome_Ordinal] UNIQUE ([Ordinal])
);
INSERT INTO [Ace].[DeviceCommandOutcome] ([OutcomeCode], [Ordinal]) VALUES
    ('Applied', 1), ('Stored', 2), ('NotConfirmed', 3), ('Refused', 4), ('Failed', 5);

/* The allowed (kind, outcome) pairs and what each requires of the reason code and the revision (note item 12). */
CREATE TABLE [Ace].[DeviceCommandOutcomeRule]
(
    [CommandVersion] tinyint NOT NULL,
    [Kind] varchar(32) COLLATE Latin1_General_100_BIN2 NOT NULL,
    [OutcomeCode] varchar(16) COLLATE Latin1_General_100_BIN2 NOT NULL,
    [ReasonCodeRule] varchar(16) COLLATE Latin1_General_100_BIN2 NOT NULL,
    [RevisionRule] varchar(16) COLLATE Latin1_General_100_BIN2 NOT NULL,
    CONSTRAINT [PK_Ace_DeviceCommandOutcomeRule] PRIMARY KEY ([CommandVersion], [Kind], [OutcomeCode]),
    CONSTRAINT [FK_Ace_DeviceCommandOutcomeRule_Kind] FOREIGN KEY ([CommandVersion], [Kind]) REFERENCES [Ace].[DeviceCommandKind] ([CommandVersion], [Kind]),
    CONSTRAINT [FK_Ace_DeviceCommandOutcomeRule_Outcome] FOREIGN KEY ([OutcomeCode]) REFERENCES [Ace].[DeviceCommandOutcome] ([OutcomeCode]),
    CONSTRAINT [CK_Ace_DeviceCommandOutcomeRule_Reason] CHECK ([ReasonCodeRule] IN ('Forbidden', 'Required', 'OptionalNoChange')),
    CONSTRAINT [CK_Ace_DeviceCommandOutcomeRule_Revision] CHECK ([RevisionRule] IN ('Required', 'Null'))
);
INSERT INTO [Ace].[DeviceCommandOutcomeRule] ([CommandVersion], [Kind], [OutcomeCode], [ReasonCodeRule], [RevisionRule]) VALUES
    (1, 'SetSetting', 'Applied', 'OptionalNoChange', 'Required'),
    (1, 'SetSetting', 'Stored', 'Required', 'Required'),
    (1, 'SetSetting', 'NotConfirmed', 'Required', 'Required'),
    (1, 'SetSetting', 'Refused', 'Required', 'Null'),
    (1, 'SetSetting', 'Failed', 'Required', 'Null'),
    (1, 'ResetSetting', 'Applied', 'OptionalNoChange', 'Required'),
    (1, 'ResetSetting', 'Stored', 'Required', 'Required'),
    (1, 'ResetSetting', 'NotConfirmed', 'Required', 'Required'),
    (1, 'ResetSetting', 'Refused', 'Required', 'Null'),
    (1, 'ResetSetting', 'Failed', 'Required', 'Null'),
    (1, 'InvokeAction', 'Applied', 'Forbidden', 'Null'),
    (1, 'InvokeAction', 'Refused', 'Required', 'Null'),
    (1, 'InvokeAction', 'Failed', 'Required', 'Null');
GO

/* ---------- The command table ---------- */

/* One row per command for one device installation. CommandBytes are the bytes as issued; a later signature covers
   exactly these bytes. The bound columns are extracted from the bytes by Ace.EnqueueDeviceCommand. DeliverySequence
   is the delivery cursor; one device's sequence order is its commit order (item 1). */
CREATE TABLE [Ace].[DeviceCommand]
(
    [OwnerUserId] uniqueidentifier NULL,
    [OwnerOrganizationId] uniqueidentifier NULL,
    [CreatedByUserId] uniqueidentifier NOT NULL,
    [DeviceCommandId] uniqueidentifier NOT NULL,
    [DeliverySequence] bigint IDENTITY(1, 1) NOT NULL,
    [DeviceInstallationId] uniqueidentifier NOT NULL,
    [CommandVersion] tinyint NOT NULL,
    [Kind] varchar(32) COLLATE Latin1_General_100_BIN2 NOT NULL,
    [InstanceName] nvarchar(128) COLLATE Latin1_General_100_BIN2 NOT NULL,
    [ProductCode] varchar(100) COLLATE Latin1_General_100_BIN2 NOT NULL,
    [IssuedAtUtc] datetime2(0) NOT NULL,
    [ExpiresAtUtc] datetime2(0) NOT NULL,
    [CommandBytes] varbinary(max) NOT NULL,
    [CommandSha256] binary(32) NOT NULL,
    [Signature] varbinary(512) NULL,
    [SigningKeyId] nvarchar(128) COLLATE Latin1_General_100_BIN2 NULL,
    [EnqueuedAtUtc] datetime2(7) NOT NULL,
    [StateCode] varchar(16) COLLATE Latin1_General_100_BIN2 NOT NULL,
    [DeliveredAtUtc] datetime2(7) NULL,
    [ExpiredAtUtc] datetime2(7) NULL,
    [OutcomeCode] varchar(16) COLLATE Latin1_General_100_BIN2 NULL,
    [OutcomeReasonCode] varchar(64) COLLATE Latin1_General_100_BIN2 NULL,
    [OutcomeMessage] nvarchar(512) COLLATE Latin1_General_100_BIN2 NULL,
    [OutcomeRevision] bigint NULL,
    [OutcomeReportedAtUtc] datetime2(7) NULL,
    [QuarantineReasonCode] varchar(64) COLLATE Latin1_General_100_BIN2 NULL,
    [QuarantinedAtUtc] datetime2(7) NULL,
    [QuarantineObservedSha256] binary(32) NULL,
    [QuarantineRecomputedSha256] binary(32) NULL,
    CONSTRAINT [PK_Ace_DeviceCommand] PRIMARY KEY ([DeviceCommandId]),
    CONSTRAINT [UQ_Ace_DeviceCommand_Delivery] UNIQUE ([DeviceInstallationId], [DeliverySequence]),
    CONSTRAINT [FK_Ace_DeviceCommand_Installation] FOREIGN KEY ([DeviceInstallationId]) REFERENCES [Ace].[DeviceInstallation] ([DeviceInstallationId]),
    CONSTRAINT [FK_Ace_DeviceCommand_Kind] FOREIGN KEY ([CommandVersion], [Kind]) REFERENCES [Ace].[DeviceCommandKind] ([CommandVersion], [Kind]),
    CONSTRAINT [FK_Ace_DeviceCommand_Outcome] FOREIGN KEY ([OutcomeCode]) REFERENCES [Ace].[DeviceCommandOutcome] ([OutcomeCode]),
    CONSTRAINT [FK_Ace_DeviceCommand_OwnerUser] FOREIGN KEY ([OwnerUserId]) REFERENCES [Ace].[User] ([UserId]),
    CONSTRAINT [FK_Ace_DeviceCommand_OwnerOrganization] FOREIGN KEY ([OwnerOrganizationId]) REFERENCES [Ace].[Organization] ([OrganizationId]),
    CONSTRAINT [FK_Ace_DeviceCommand_CreatedBy] FOREIGN KEY ([CreatedByUserId]) REFERENCES [Ace].[User] ([UserId]),
    CONSTRAINT [CK_Ace_DeviceCommand_Owner] CHECK (([OwnerUserId] IS NOT NULL AND [OwnerOrganizationId] IS NULL) OR ([OwnerUserId] IS NULL AND [OwnerOrganizationId] IS NOT NULL)),
    CONSTRAINT [CK_Ace_DeviceCommand_Id] CHECK ([DeviceCommandId] <> '00000000-0000-0000-0000-000000000000'),
    CONSTRAINT [CK_Ace_DeviceCommand_Bytes] CHECK (DATALENGTH([CommandBytes]) BETWEEN 2 AND 16384),
    CONSTRAINT [CK_Ace_DeviceCommand_Lifetime] CHECK (DATEDIFF_BIG(second, [IssuedAtUtc], [ExpiresAtUtc]) >= 300),
    CONSTRAINT [CK_Ace_DeviceCommand_InstanceName] CHECK (LEN([InstanceName]) BETWEEN 1 AND 128),
    CONSTRAINT [CK_Ace_DeviceCommand_ProductCode] CHECK (LEN([ProductCode]) BETWEEN 3 AND 100 AND DATALENGTH([ProductCode]) = LEN([ProductCode])
        AND [ProductCode] NOT LIKE '%[^-.0-9a-z]%' AND CHARINDEX('.', [ProductCode]) > 0
        AND LEFT([ProductCode], 1) NOT IN ('.', '-') AND RIGHT([ProductCode], 1) NOT IN ('.', '-')
        AND CHARINDEX('..', [ProductCode]) = 0 AND CHARINDEX('--', [ProductCode]) = 0 AND CHARINDEX('.-', [ProductCode]) = 0 AND CHARINDEX('-.', [ProductCode]) = 0),
    CONSTRAINT [CK_Ace_DeviceCommand_Signature] CHECK (([Signature] IS NULL AND [SigningKeyId] IS NULL)
        OR ([Signature] IS NOT NULL AND DATALENGTH([Signature]) BETWEEN 1 AND 512 AND [SigningKeyId] IS NOT NULL AND LEN([SigningKeyId]) BETWEEN 1 AND 128)),
    CONSTRAINT [CK_Ace_DeviceCommand_State] CHECK ([StateCode] IN ('Queued', 'Delivered', 'Completed', 'Expired', 'Quarantined')),
    CONSTRAINT [CK_Ace_DeviceCommand_Delivery] CHECK (([StateCode] IN ('Queued', 'Expired') AND [DeliveredAtUtc] IS NULL)
        OR ([StateCode] IN ('Delivered', 'Completed') AND [DeliveredAtUtc] IS NOT NULL) OR [StateCode] = 'Quarantined'),
    CONSTRAINT [CK_Ace_DeviceCommand_Expiry] CHECK (([StateCode] = 'Expired' AND [ExpiredAtUtc] IS NOT NULL) OR ([StateCode] <> 'Expired' AND [ExpiredAtUtc] IS NULL)),
    CONSTRAINT [CK_Ace_DeviceCommand_Outcome] CHECK (([OutcomeCode] IS NULL AND [OutcomeReasonCode] IS NULL AND [OutcomeMessage] IS NULL AND [OutcomeRevision] IS NULL
            AND [OutcomeReportedAtUtc] IS NULL AND [StateCode] <> 'Completed')
        OR ([OutcomeCode] IS NOT NULL AND [OutcomeReportedAtUtc] IS NOT NULL AND [DeliveredAtUtc] IS NOT NULL AND [StateCode] IN ('Completed', 'Quarantined'))),
    CONSTRAINT [CK_Ace_DeviceCommand_OutcomeValues] CHECK (([OutcomeReasonCode] IS NULL OR (LEN([OutcomeReasonCode]) BETWEEN 1 AND 64
            AND DATALENGTH([OutcomeReasonCode]) = LEN([OutcomeReasonCode]) AND [OutcomeReasonCode] NOT LIKE '%[^A-Za-z0-9]%'))
        AND ([OutcomeRevision] IS NULL OR [OutcomeRevision] >= 0)),
    CONSTRAINT [CK_Ace_DeviceCommand_Quarantine] CHECK (([StateCode] = 'Quarantined' AND [QuarantineReasonCode] IS NOT NULL AND [QuarantinedAtUtc] IS NOT NULL
            AND [QuarantineObservedSha256] IS NOT NULL AND [QuarantineRecomputedSha256] IS NOT NULL)
        OR ([StateCode] <> 'Quarantined' AND [QuarantineReasonCode] IS NULL AND [QuarantinedAtUtc] IS NULL
            AND [QuarantineObservedSha256] IS NULL AND [QuarantineRecomputedSha256] IS NULL)),
    CONSTRAINT [CK_Ace_DeviceCommand_QuarantineReason] CHECK ([QuarantineReasonCode] IS NULL OR (LEN([QuarantineReasonCode]) BETWEEN 1 AND 64
        AND DATALENGTH([QuarantineReasonCode]) = LEN([QuarantineReasonCode]) AND [QuarantineReasonCode] NOT LIKE '%[^A-Za-z0-9]%'))
);
GO

/* Items 5 and 8. Binary values are compared with their lengths too, because SQL Server pads the shorter value with
   zero bytes when it compares varbinary values. INTERSECT compares NULLs as equal. */
CREATE TRIGGER [Ace].[TR_DeviceCommand_Guard] ON [Ace].[DeviceCommand]
AFTER UPDATE, DELETE AS
BEGIN
    SET NOCOUNT ON;
    IF NOT EXISTS (SELECT 1 FROM deleted) RETURN;
    IF NOT EXISTS (SELECT 1 FROM inserted) THROW 63625, N'A device command is never deleted.', 1;
    IF UPDATE([DeviceCommandId]) THROW 63625, N'A device command''s ID never changes.', 1;
    IF EXISTS (SELECT 1 FROM deleted AS d LEFT JOIN inserted AS i ON i.[DeviceCommandId] = d.[DeviceCommandId] WHERE i.[DeviceCommandId] IS NULL)
        THROW 63625, N'A device command''s ID never changes.', 1;
    IF EXISTS (
        SELECT 1 FROM inserted AS i JOIN deleted AS d ON d.[DeviceCommandId] = i.[DeviceCommandId]
        WHERE NOT EXISTS (
            SELECT d.[OwnerUserId], d.[OwnerOrganizationId], d.[CreatedByUserId], d.[DeliverySequence], d.[DeviceInstallationId],
                   d.[CommandVersion], d.[Kind], d.[InstanceName], DATALENGTH(d.[InstanceName]), d.[ProductCode], d.[IssuedAtUtc],
                   d.[ExpiresAtUtc], d.[CommandBytes], DATALENGTH(d.[CommandBytes]), d.[CommandSha256], d.[EnqueuedAtUtc]
            INTERSECT
            SELECT i.[OwnerUserId], i.[OwnerOrganizationId], i.[CreatedByUserId], i.[DeliverySequence], i.[DeviceInstallationId],
                   i.[CommandVersion], i.[Kind], i.[InstanceName], DATALENGTH(i.[InstanceName]), i.[ProductCode], i.[IssuedAtUtc],
                   i.[ExpiresAtUtc], i.[CommandBytes], DATALENGTH(i.[CommandBytes]), i.[CommandSha256], i.[EnqueuedAtUtc]))
        THROW 63625, N'A device command''s bytes, hash, bound columns and owner never change.', 1;
    IF EXISTS (
        SELECT 1 FROM inserted AS i JOIN deleted AS d ON d.[DeviceCommandId] = i.[DeviceCommandId]
        WHERE NOT EXISTS (SELECT d.[Signature], DATALENGTH(d.[Signature]), d.[SigningKeyId] INTERSECT SELECT i.[Signature], DATALENGTH(i.[Signature]), i.[SigningKeyId])
          AND NOT (d.[Signature] IS NULL AND d.[SigningKeyId] IS NULL AND i.[Signature] IS NOT NULL AND i.[SigningKeyId] IS NOT NULL))
        THROW 63625, N'A device command''s signature is set once, from NULL, together with its key ID.', 1;
    IF EXISTS (
        SELECT 1
        FROM inserted AS i JOIN deleted AS d ON d.[DeviceCommandId] = i.[DeviceCommandId]
        CROSS APPLY (SELECT
            CASE WHEN EXISTS (SELECT d.[DeliveredAtUtc] INTERSECT SELECT i.[DeliveredAtUtc]) THEN 1 ELSE 0 END AS SameDelivery,
            CASE WHEN EXISTS (SELECT d.[ExpiredAtUtc] INTERSECT SELECT i.[ExpiredAtUtc]) THEN 1 ELSE 0 END AS SameExpiry,
            CASE WHEN EXISTS (SELECT d.[OutcomeCode], d.[OutcomeReasonCode], d.[OutcomeMessage], DATALENGTH(d.[OutcomeMessage]), d.[OutcomeRevision], d.[OutcomeReportedAtUtc]
                              INTERSECT SELECT i.[OutcomeCode], i.[OutcomeReasonCode], i.[OutcomeMessage], DATALENGTH(i.[OutcomeMessage]), i.[OutcomeRevision], i.[OutcomeReportedAtUtc])
                 THEN 1 ELSE 0 END AS SameOutcome,
            CASE WHEN EXISTS (SELECT d.[QuarantineReasonCode], d.[QuarantinedAtUtc], d.[QuarantineObservedSha256], d.[QuarantineRecomputedSha256]
                              INTERSECT SELECT i.[QuarantineReasonCode], i.[QuarantinedAtUtc], i.[QuarantineObservedSha256], i.[QuarantineRecomputedSha256])
                 THEN 1 ELSE 0 END AS SameQuarantine) AS s
        WHERE NOT (
               (d.[StateCode] = i.[StateCode] AND s.SameDelivery = 1 AND s.SameExpiry = 1 AND s.SameOutcome = 1 AND s.SameQuarantine = 1)
            OR (d.[StateCode] = 'Queued' AND i.[StateCode] = 'Delivered' AND d.[DeliveredAtUtc] IS NULL
                AND s.SameExpiry = 1 AND s.SameOutcome = 1 AND s.SameQuarantine = 1)
            OR (d.[StateCode] = 'Delivered' AND i.[StateCode] = 'Completed' AND d.[OutcomeCode] IS NULL
                AND s.SameDelivery = 1 AND s.SameExpiry = 1 AND s.SameQuarantine = 1)
            OR (d.[StateCode] = 'Queued' AND i.[StateCode] = 'Expired'
                AND s.SameDelivery = 1 AND s.SameOutcome = 1 AND s.SameQuarantine = 1)
            OR (d.[StateCode] IN ('Queued', 'Delivered') AND i.[StateCode] = 'Quarantined'
                AND s.SameDelivery = 1 AND s.SameExpiry = 1 AND s.SameOutcome = 1)
            OR (d.[StateCode] = 'Quarantined' AND i.[StateCode] = 'Quarantined' AND d.[DeliveredAtUtc] IS NOT NULL AND d.[OutcomeCode] IS NULL
                AND s.SameDelivery = 1 AND s.SameExpiry = 1 AND s.SameQuarantine = 1)))
        THROW 63625, N'That device command state change is not allowed.', 1;
END;
GO

/* ---------- Procedures ---------- */

/* Enqueue one command for one device installation. Every bound column is extracted from @CommandBytes; each
   parameter must equal the bytes' value exactly. The same call again is an ExactReplay. Result: one row,
   Disposition (Created or ExactReplay) and DeliverySequence. No grant: the admin enqueue route's role does not exist
   yet. */
CREATE PROCEDURE [Ace].[EnqueueDeviceCommand]
    @Id uniqueidentifier, @DeviceInstallationId uniqueidentifier, @InstanceName nvarchar(128), @IssuedAtUtc datetime2(0),
    @ExpiresAtUtc datetime2(0), @ProductCode nvarchar(128), @Kind varchar(32), @CommandBytes varbinary(max),
    @CommandSha256 binary(32), @OwnerOrganizationId uniqueidentifier, @CreatedByUserId uniqueidentifier
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;
    SET LOCK_TIMEOUT 5000;
    IF @Id IS NULL OR @Id = '00000000-0000-0000-0000-000000000000' OR @DeviceInstallationId IS NULL OR @InstanceName IS NULL
       OR @IssuedAtUtc IS NULL OR @ExpiresAtUtc IS NULL OR @ProductCode IS NULL OR @Kind IS NULL OR @CommandBytes IS NULL
       OR @CommandSha256 IS NULL OR @OwnerOrganizationId IS NULL OR @CreatedByUserId IS NULL
        THROW 63449, N'Command enqueue refused: missing or invalid value.', 1;
    IF NOT EXISTS (SELECT 1 FROM Ace.[User] WHERE UserId = @CreatedByUserId)
        THROW 63449, N'Command enqueue refused: unknown user.', 1;

    /* Item 2: the bytes are exactly one UTF-8 JSON object. */
    IF DATALENGTH(@CommandBytes) NOT BETWEEN 2 AND 16384
        THROW 63622, N'Command enqueue refused (Size): the bytes must be 2 to 16384 long.', 1;
    IF CAST(HASHBYTES('SHA2_256', @CommandBytes) AS binary(32)) <> @CommandSha256
        THROW 63622, N'Command enqueue refused (Hash): CommandSha256 is not the SHA-256 of the bytes.', 1;
    IF SUBSTRING(@CommandBytes, 1, 3) = 0xEFBBBF
        THROW 63622, N'Command enqueue refused (Bom): the bytes start with a UTF-8 byte order mark.', 1;
    DECLARE @text nvarchar(max) = TRY_CAST(0x3C613E3C215B43444154415B + @CommandBytes + 0x5D5D3E3C2F613E AS xml).value('(/a/text())[1]', 'nvarchar(max)');
    DECLARE @encoded varbinary(max) = CAST(CONVERT(varchar(max), @text COLLATE Latin1_General_100_BIN2_UTF8) AS varbinary(max));
    IF @text IS NULL OR @encoded IS NULL OR DATALENGTH(@encoded) <> DATALENGTH(@CommandBytes) OR @encoded <> @CommandBytes
        THROW 63622, N'Command enqueue refused (Utf8): the bytes are not exactly UTF-8 text (invalid UTF-8, a carriage return, or ]]>).', 1;
    IF ISNULL(ISJSON(@text, OBJECT), 0) = 0
        THROW 63622, N'Command enqueue refused (Json): the bytes are not one JSON object.', 1;

    /* Item 3: no repeated name in any object at any depth. A node's path is its parent's path plus the length-prefixed
       name, so two different nodes never share a path. */
    DECLARE @duplicate bit = 0;
    WITH Node AS (
        SELECT CAST(N'$' AS nvarchar(max)) COLLATE Latin1_General_100_BIN2 AS NodePath,
               CAST(@text AS nvarchar(max)) COLLATE Latin1_General_100_BIN2 AS Json,
               CAST(5 AS int) AS JsonType,
               CAST(NULL AS nvarchar(4000)) COLLATE Latin1_General_100_BIN2 AS NodeKey,
               CAST(NULL AS nvarchar(max)) COLLATE Latin1_General_100_BIN2 AS ParentPath,
               CAST(NULL AS int) AS ParentType
        UNION ALL
        SELECT CAST(n.NodePath + N'/' + CAST(DATALENGTH(j.[key]) / 2 AS nvarchar(12)) + N':' + j.[key] AS nvarchar(max)) COLLATE Latin1_General_100_BIN2,
               CAST(j.[value] AS nvarchar(max)) COLLATE Latin1_General_100_BIN2,
               CAST(j.[type] AS int),
               CAST(j.[key] AS nvarchar(4000)) COLLATE Latin1_General_100_BIN2,
               n.NodePath,
               n.JsonType
        FROM Node AS n CROSS APPLY OPENJSON(n.Json) AS j
        WHERE n.JsonType IN (4, 5)
    )
    SELECT @duplicate = 1 FROM Node WHERE ParentType = 5 GROUP BY ParentPath, NodeKey HAVING COUNT(*) > 1
    OPTION (MAXRECURSION 0);
    IF @duplicate = 1
        THROW 63622, N'Command enqueue refused (DuplicateKey): a name appears more than once in one object.', 1;

    /* Item 3: the top-level names are exactly the kind's set, and each value has its v1 type. */
    DECLARE @field TABLE (FieldName nvarchar(4000) COLLATE Latin1_General_100_BIN2 NOT NULL, JsonType int NOT NULL,
                          FieldValue nvarchar(max) COLLATE Latin1_General_100_BIN2 NULL);
    INSERT INTO @field (FieldName, JsonType, FieldValue) SELECT [key], [type], [value] FROM OPENJSON(@text);
    DECLARE @commandVersion tinyint, @commandKind varchar(32);
    SELECT @commandVersion = k.CommandVersion, @commandKind = k.Kind
    FROM Ace.DeviceCommandKind AS k
    WHERE EXISTS (SELECT 1 FROM @field AS f WHERE f.FieldName = N'commandVersion' AND f.JsonType = 2
                  AND f.FieldValue = CAST(k.CommandVersion AS nvarchar(3)) AND DATALENGTH(f.FieldValue) = 2 * LEN(CAST(k.CommandVersion AS nvarchar(3))))
      AND EXISTS (SELECT 1 FROM @field AS f WHERE f.FieldName = N'kind' AND f.JsonType = 1
                  AND f.FieldValue = k.Kind AND DATALENGTH(f.FieldValue) = 2 * DATALENGTH(k.Kind));
    IF @commandKind IS NULL
        THROW 63622, N'Command enqueue refused (Kind): commandVersion and kind are not a known pair.', 1;
    IF EXISTS (SELECT FieldName FROM @field
               EXCEPT SELECT CAST(FieldName AS nvarchar(4000)) FROM Ace.DeviceCommandField WHERE CommandVersion = @commandVersion AND Kind = @commandKind)
        THROW 63622, N'Command enqueue refused (UnknownField): a name is not in the kind''s set.', 1;
    IF EXISTS (SELECT CAST(FieldName AS nvarchar(4000)) FROM Ace.DeviceCommandField WHERE CommandVersion = @commandVersion AND Kind = @commandKind
               EXCEPT SELECT FieldName FROM @field)
        THROW 63622, N'Command enqueue refused (MissingField): a name of the kind''s set is missing.', 1;
    /* CASE, not NOT (...): a NULL inside NOT (... OR ...) would let the row through. */
    DECLARE @guid nvarchar(400) = REPLICATE(N'[0-9a-f]', 8) + N'-' + REPLICATE(N'[0-9a-f]', 4) + N'-' + REPLICATE(N'[0-9a-f]', 4) + N'-'
                                  + REPLICATE(N'[0-9a-f]', 4) + N'-' + REPLICATE(N'[0-9a-f]', 12);
    DECLARE @time nvarchar(200) = N'[0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]T[0-9][0-9]:[0-9][0-9]:[0-9][0-9]Z';
    IF EXISTS (SELECT 1 FROM @field AS f WHERE CASE WHEN (
           f.FieldName IN (N'commandVersion', N'kind')
        OR (f.FieldName IN (N'id', N'deviceInstallationId') AND f.JsonType = 1 AND f.FieldValue LIKE @guid AND TRY_CAST(f.FieldValue AS uniqueidentifier) IS NOT NULL)
        OR (f.FieldName = N'instanceName' AND f.JsonType = 1 AND LEN(f.FieldValue) BETWEEN 1 AND 128 AND DATALENGTH(f.FieldValue) <= 256)
        OR (f.FieldName IN (N'name', N'productCode') AND f.JsonType = 1 AND LEN(f.FieldValue) > 0)
        OR (f.FieldName IN (N'issuedAtUtc', N'expiresAtUtc') AND f.JsonType = 1 AND f.FieldValue LIKE @time
            AND TRY_CONVERT(datetime2(0), LEFT(f.FieldValue, 19), 126) IS NOT NULL
            AND CONVERT(nvarchar(19), TRY_CONVERT(datetime2(0), LEFT(f.FieldValue, 19), 126), 126) + N'Z' = f.FieldValue)
        OR (f.FieldName = N'expectedRevision' AND f.JsonType = 2 AND LEN(f.FieldValue) BETWEEN 1 AND 19
            AND f.FieldValue NOT LIKE N'%[^0-9]%' AND TRY_CAST(f.FieldValue AS bigint) IS NOT NULL)
        OR (f.FieldName = N'newValue' AND (f.JsonType IN (1, 3)
            OR (f.JsonType = 2 AND LEN(f.FieldValue) BETWEEN 1 AND 20 AND TRY_CAST(f.FieldValue AS bigint) IS NOT NULL
                AND (f.FieldValue NOT LIKE N'%[^0-9]%' OR (f.FieldValue LIKE N'-[0-9]%' AND SUBSTRING(f.FieldValue, 2, 20) NOT LIKE N'%[^0-9]%')))))
    ) THEN 1 ELSE 0 END = 0)
        THROW 63622, N'Command enqueue refused (FieldType): a value is null or does not have its v1 type.', 1;

    /* The extracted values; the lifetime; the product code. */
    DECLARE @instance nvarchar(128) = (SELECT FieldValue FROM @field WHERE FieldName = N'instanceName');
    DECLARE @product nvarchar(max) = (SELECT FieldValue FROM @field WHERE FieldName = N'productCode');
    DECLARE @issued datetime2(0) = (SELECT CONVERT(datetime2(0), LEFT(FieldValue, 19), 126) FROM @field WHERE FieldName = N'issuedAtUtc');
    DECLARE @expires datetime2(0) = (SELECT CONVERT(datetime2(0), LEFT(FieldValue, 19), 126) FROM @field WHERE FieldName = N'expiresAtUtc');
    IF @issued IS NULL OR @expires IS NULL OR DATEDIFF_BIG(second, @issued, @expires) NOT BETWEEN
           (SELECT MinimumLifetimeSeconds FROM Ace.DeviceCommandKind WHERE CommandVersion = @commandVersion AND Kind = @commandKind)
       AND (SELECT MaximumLifetimeSeconds FROM Ace.DeviceCommandKind WHERE CommandVersion = @commandVersion AND Kind = @commandKind)
        THROW 63622, N'Command enqueue refused (Lifetime): expiresAtUtc - issuedAtUtc is outside the kind''s limits.', 1;
    IF @product IS NULL OR NOT (LEN(@product) BETWEEN 3 AND 100 AND DATALENGTH(@product) = 2 * LEN(@product)
        AND @product COLLATE Latin1_General_100_BIN2 NOT LIKE N'%[^-.0-9a-z]%' AND CHARINDEX(N'.', @product) > 0
        AND LEFT(@product, 1) NOT IN (N'.', N'-') AND RIGHT(@product, 1) NOT IN (N'.', N'-')
        AND CHARINDEX(N'..', @product) = 0 AND CHARINDEX(N'--', @product) = 0 AND CHARINDEX(N'.-', @product) = 0 AND CHARINDEX(N'-.', @product) = 0)
        THROW 63622, N'Command enqueue refused (ProductCode): productCode does not follow the product code rule.', 1;

    /* Item 4: each parameter equals the bytes' value exactly (binary collation, same length). */
    IF NOT EXISTS (SELECT 1 FROM @field WHERE FieldName = N'id' AND FieldValue = LOWER(CONVERT(nvarchar(36), @Id)))
       OR NOT EXISTS (SELECT 1 FROM @field WHERE FieldName = N'deviceInstallationId' AND FieldValue = LOWER(CONVERT(nvarchar(36), @DeviceInstallationId)))
       OR NOT EXISTS (SELECT 1 FROM @field WHERE FieldName = N'instanceName' AND FieldValue = @InstanceName AND DATALENGTH(FieldValue) = DATALENGTH(@InstanceName))
       OR NOT EXISTS (SELECT 1 FROM @field WHERE FieldName = N'issuedAtUtc' AND FieldValue = CONVERT(nvarchar(19), @IssuedAtUtc, 126) + N'Z')
       OR NOT EXISTS (SELECT 1 FROM @field WHERE FieldName = N'expiresAtUtc' AND FieldValue = CONVERT(nvarchar(19), @ExpiresAtUtc, 126) + N'Z')
       OR NOT EXISTS (SELECT 1 FROM @field WHERE FieldName = N'productCode' AND FieldValue = @ProductCode AND DATALENGTH(FieldValue) = DATALENGTH(@ProductCode))
       OR NOT EXISTS (SELECT 1 FROM @field WHERE FieldName = N'kind' AND FieldValue = CAST(@Kind AS nvarchar(32)) AND DATALENGTH(FieldValue) = 2 * DATALENGTH(@Kind))
        THROW 63622, N'Command enqueue refused (BoundField): a parameter differs from the value in the bytes.', 1;

    BEGIN TRANSACTION;
        /* Item 1: one enqueue at a time per device, so sequence order is commit order. */
        DECLARE @found bit = 0, @ownerOrganization uniqueidentifier;
        SELECT @found = 1, @ownerOrganization = OwnerOrganizationId
        FROM Ace.DeviceInstallation WITH (UPDLOCK, HOLDLOCK) WHERE DeviceInstallationId = @DeviceInstallationId;
        IF @found = 0 THROW 63449, N'Command enqueue refused: unknown device installation.', 1;
        IF @ownerOrganization IS NULL OR @ownerOrganization <> @OwnerOrganizationId
            THROW 63622, N'Command enqueue refused (Owner): the installation is not owned by @OwnerOrganizationId.', 1;
        DECLARE @existingSequence bigint, @existingBytes varbinary(max), @existingInstallation uniqueidentifier;
        SELECT @existingSequence = DeliverySequence, @existingBytes = CommandBytes, @existingInstallation = DeviceInstallationId
        FROM Ace.DeviceCommand WITH (UPDLOCK, HOLDLOCK) WHERE DeviceCommandId = @Id;
        IF @existingSequence IS NOT NULL
        BEGIN
            IF @existingInstallation <> @DeviceInstallationId OR DATALENGTH(@existingBytes) <> DATALENGTH(@CommandBytes) OR @existingBytes <> @CommandBytes
                THROW 63622, N'Command enqueue refused (Id): the command ID is already used by other bytes.', 1;
            COMMIT TRANSACTION;
            SELECT N'ExactReplay' AS Disposition, @existingSequence AS DeliverySequence;
            RETURN;
        END;
        INSERT INTO Ace.DeviceCommand (OwnerUserId, OwnerOrganizationId, CreatedByUserId, DeviceCommandId, DeviceInstallationId, CommandVersion, Kind,
            InstanceName, ProductCode, IssuedAtUtc, ExpiresAtUtc, CommandBytes, CommandSha256, Signature, SigningKeyId, EnqueuedAtUtc, StateCode)
        VALUES (NULL, @ownerOrganization, @CreatedByUserId, @Id, @DeviceInstallationId, @commandVersion, @commandKind,
            @instance, CAST(@product AS varchar(100)), @issued, @expires, @CommandBytes, @CommandSha256, NULL, NULL, SYSUTCDATETIME(), 'Queued');
        DECLARE @sequence bigint = SCOPE_IDENTITY();
    COMMIT TRANSACTION;
    SELECT N'Created' AS Disposition, @sequence AS DeliverySequence;
END;
GO

/* C3: the caller's commands after @AfterSequence, oldest first, at most @MaximumCount. In one transaction: Queued rows
   whose remaining lifetime is under @DeliveryFloorSeconds move to Expired; the Queued and Delivered rows with at least
   that much lifetime left are returned, and the Queued ones become Delivered. A Delivered row is sent again while it
   has the floor left, and never moves to Expired. A cursor above the device's highest sequence is CursorAhead (item 9;
   never clamped). Result 1: one row, Disposition (Delivered or CursorAhead), DeviceInstallationId, ViewerAttached (0
   until a viewer registry exists). Result 2: Id, DeliverySequence, CommandBytes, CommandSha256, Signature,
   SigningKeyId, in DeliverySequence order (no rows for CursorAhead). */
CREATE PROCEDURE [Ace].[FetchDeviceCommands]
    @CertificateSha256 binary(32), @AfterSequence bigint, @MaximumCount int, @DeliveryFloorSeconds int
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;
    SET LOCK_TIMEOUT 5000;
    IF @CertificateSha256 IS NULL OR @AfterSequence < 0 OR @MaximumCount IS NULL OR @MaximumCount NOT BETWEEN 1 AND 100
       OR @DeliveryFloorSeconds IS NULL OR @DeliveryFloorSeconds NOT BETWEEN 0 AND 299
        THROW 63449, N'Command fetch refused: missing or invalid value.', 1;
    IF NOT EXISTS (SELECT 1 FROM Ace.DeviceCallerBinding(@CertificateSha256)) EXEC Ace.RaiseDeviceCallerRefusal @CertificateSha256;
    DECLARE @installation uniqueidentifier, @status varchar(16);
    SELECT @installation = DeviceInstallationId, @status = DeviceInstallationStatusCode FROM Ace.DeviceCallerBinding(@CertificateSha256);
    IF @status IS NULL OR @status = 'Replaced' THROW 63447, N'The installation is replaced or is not the caller''s.', 1;
    IF @status IN ('Enrolled', 'Reactivating') THROW 63441, N'The installation is not active yet.', 1;
    IF @status <> 'Active' THROW 63448, N'The installation is revoked, lost or retired.', 1;
    DECLARE @now datetime2(7) = SYSUTCDATETIME();
    DECLARE @floor datetime2(7) = DATEADD(second, @DeliveryFloorSeconds, @now);
    DECLARE @batch TABLE (DeviceCommandId uniqueidentifier NOT NULL PRIMARY KEY, DeliverySequence bigint NOT NULL);
    BEGIN TRANSACTION;
        DECLARE @locked bit;
        SELECT @locked = 1 FROM Ace.DeviceInstallation WITH (UPDLOCK, HOLDLOCK) WHERE DeviceInstallationId = @installation;
        DECLARE @highest bigint = (SELECT MAX(DeliverySequence) FROM Ace.DeviceCommand WHERE DeviceInstallationId = @installation);
        IF @AfterSequence > ISNULL(@highest, 0)
        BEGIN
            COMMIT TRANSACTION;
            SELECT N'CursorAhead' AS Disposition, @installation AS DeviceInstallationId, CAST(0 AS bit) AS ViewerAttached;
            SELECT c.DeviceCommandId AS Id, c.DeliverySequence, c.CommandBytes, c.CommandSha256, c.Signature, c.SigningKeyId
            FROM Ace.DeviceCommand AS c WHERE 1 = 0;
            RETURN;
        END;
        UPDATE Ace.DeviceCommand SET StateCode = 'Expired', ExpiredAtUtc = @now
        WHERE DeviceInstallationId = @installation AND StateCode = 'Queued' AND ExpiresAtUtc < @floor;
        INSERT INTO @batch (DeviceCommandId, DeliverySequence)
        SELECT TOP (@MaximumCount) DeviceCommandId, DeliverySequence FROM Ace.DeviceCommand
        WHERE DeviceInstallationId = @installation AND DeliverySequence > ISNULL(@AfterSequence, 0)
          AND StateCode IN ('Queued', 'Delivered') AND ExpiresAtUtc >= @floor
        ORDER BY DeliverySequence;
        UPDATE c SET StateCode = 'Delivered', DeliveredAtUtc = @now
        FROM Ace.DeviceCommand AS c JOIN @batch AS b ON b.DeviceCommandId = c.DeviceCommandId
        WHERE c.StateCode = 'Queued';
        SELECT N'Delivered' AS Disposition, @installation AS DeviceInstallationId, CAST(0 AS bit) AS ViewerAttached;
        SELECT c.DeviceCommandId AS Id, c.DeliverySequence, c.CommandBytes, c.CommandSha256, c.Signature, c.SigningKeyId
        FROM Ace.DeviceCommand AS c JOIN @batch AS b ON b.DeviceCommandId = c.DeviceCommandId
        ORDER BY c.DeliverySequence;
    COMMIT TRANSACTION;
END;
GO

/* One command of the caller's installation, in any state; zero rows for an unknown or another installation's ID.
   Read-only. Result: Id, DeliverySequence, CommandBytes, CommandSha256, Signature, SigningKeyId. */
CREATE PROCEDURE [Ace].[ReadDeviceCommand]
    @CertificateSha256 binary(32), @Id uniqueidentifier
AS
BEGIN
    SET NOCOUNT ON;
    IF @CertificateSha256 IS NULL OR @Id IS NULL
        THROW 63449, N'Command read refused: missing value.', 1;
    IF NOT EXISTS (SELECT 1 FROM Ace.DeviceCallerBinding(@CertificateSha256)) EXEC Ace.RaiseDeviceCallerRefusal @CertificateSha256;
    DECLARE @installation uniqueidentifier, @status varchar(16);
    SELECT @installation = DeviceInstallationId, @status = DeviceInstallationStatusCode FROM Ace.DeviceCallerBinding(@CertificateSha256);
    IF @status IS NULL OR @status = 'Replaced' THROW 63447, N'The installation is replaced or is not the caller''s.', 1;
    IF @status IN ('Enrolled', 'Reactivating') THROW 63441, N'The installation is not active yet.', 1;
    IF @status <> 'Active' THROW 63448, N'The installation is revoked, lost or retired.', 1;
    SELECT DeviceCommandId AS Id, DeliverySequence, CommandBytes, CommandSha256, Signature, SigningKeyId
    FROM Ace.DeviceCommand WHERE DeviceCommandId = @Id AND DeviceInstallationId = @installation;
END;
GO

/* C4: the device's outcome for one delivered command (item 10). The row is locked first; the kind comes from the row.
   Recorded, or ExactReplay when the same outcome, reason, revision and hash are already recorded (the message is not
   compared). 63620 for an unknown or another installation's ID; 63621 for anything that conflicts. Result: one row,
   Disposition. */
CREATE PROCEDURE [Ace].[RecordDeviceCommandResult]
    @CertificateSha256 binary(32), @Id uniqueidentifier, @CommandSha256 binary(32), @OutcomeCode varchar(64),
    @ReasonCode varchar(64), @Message nvarchar(512), @Revision bigint
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;
    SET LOCK_TIMEOUT 5000;
    IF @CertificateSha256 IS NULL OR @Id IS NULL OR @CommandSha256 IS NULL OR @OutcomeCode IS NULL
       OR LEN(@OutcomeCode) NOT BETWEEN 1 AND 64 OR DATALENGTH(@OutcomeCode) <> LEN(@OutcomeCode)
       OR @OutcomeCode COLLATE Latin1_General_100_BIN2 LIKE '%[^A-Za-z0-9]%'
       OR (@ReasonCode IS NOT NULL AND (LEN(@ReasonCode) NOT BETWEEN 1 AND 64 OR DATALENGTH(@ReasonCode) <> LEN(@ReasonCode)
           OR @ReasonCode COLLATE Latin1_General_100_BIN2 LIKE '%[^A-Za-z0-9]%'))
        THROW 63449, N'Command result refused: missing or invalid value.', 1;
    IF NOT EXISTS (SELECT 1 FROM Ace.DeviceCallerBinding(@CertificateSha256)) EXEC Ace.RaiseDeviceCallerRefusal @CertificateSha256;
    DECLARE @installation uniqueidentifier, @status varchar(16);
    SELECT @installation = DeviceInstallationId, @status = DeviceInstallationStatusCode FROM Ace.DeviceCallerBinding(@CertificateSha256);
    IF @status IS NULL OR @status = 'Replaced' THROW 63447, N'The installation is replaced or is not the caller''s.', 1;
    IF @status IN ('Enrolled', 'Reactivating') THROW 63441, N'The installation is not active yet.', 1;
    IF @status <> 'Active' THROW 63448, N'The installation is revoked, lost or retired.', 1;
    DECLARE @now datetime2(7) = SYSUTCDATETIME();
    BEGIN TRANSACTION;
        DECLARE @rowInstallation uniqueidentifier, @state varchar(16), @stored binary(32), @commandVersion tinyint, @commandKind varchar(32),
                @delivered datetime2(7), @recorded varchar(16);
        SELECT @rowInstallation = DeviceInstallationId, @state = StateCode, @stored = CommandSha256, @commandVersion = CommandVersion,
               @commandKind = Kind, @delivered = DeliveredAtUtc, @recorded = OutcomeCode
        FROM Ace.DeviceCommand WITH (UPDLOCK, HOLDLOCK) WHERE DeviceCommandId = @Id;
        IF @rowInstallation IS NULL OR @rowInstallation <> @installation
            THROW 63620, N'Unknown command: no command with that ID for this installation.', 1;
        IF @recorded IS NOT NULL
        BEGIN
            IF EXISTS (SELECT 1 FROM Ace.DeviceCommand WHERE DeviceCommandId = @Id AND CommandSha256 = @CommandSha256
                       AND OutcomeCode = @OutcomeCode AND DATALENGTH(OutcomeCode) = DATALENGTH(@OutcomeCode)
                       AND EXISTS (SELECT OutcomeReasonCode, OutcomeRevision INTERSECT SELECT @ReasonCode, @Revision))
            BEGIN
                COMMIT TRANSACTION;
                SELECT N'ExactReplay' AS Disposition;
                RETURN;
            END;
            THROW 63621, N'Result conflict: a different outcome is already recorded.', 1;
        END;
        IF @CommandSha256 <> @stored
            THROW 63621, N'Result conflict: the hash is not the command''s.', 1;
        IF NOT (@state = 'Delivered' OR (@state = 'Quarantined' AND @delivered IS NOT NULL))
            THROW 63621, N'Result conflict: the command was never delivered.', 1;
        DECLARE @reasonRule varchar(16), @revisionRule varchar(16);
        SELECT @reasonRule = ReasonCodeRule, @revisionRule = RevisionRule FROM Ace.DeviceCommandOutcomeRule
        WHERE CommandVersion = @commandVersion AND Kind = @commandKind AND OutcomeCode = @OutcomeCode AND DATALENGTH(OutcomeCode) = DATALENGTH(@OutcomeCode);
        IF @reasonRule IS NULL
            THROW 63621, N'Result conflict: the outcome is not allowed for the command''s kind.', 1;
        IF (@reasonRule = 'Forbidden' AND @ReasonCode IS NOT NULL) OR (@reasonRule = 'Required' AND @ReasonCode IS NULL)
           OR (@reasonRule = 'OptionalNoChange' AND @ReasonCode IS NOT NULL AND @ReasonCode COLLATE Latin1_General_100_BIN2 <> 'NoChange')
           OR (@revisionRule = 'Required' AND (@Revision IS NULL OR @Revision < 0)) OR (@revisionRule = 'Null' AND @Revision IS NOT NULL)
            THROW 63621, N'Result conflict: the reason code or revision breaks the outcome''s rule.', 1;
        UPDATE Ace.DeviceCommand
        SET StateCode = CASE WHEN StateCode = 'Delivered' THEN 'Completed' ELSE StateCode END,
            OutcomeCode = @OutcomeCode, OutcomeReasonCode = @ReasonCode, OutcomeMessage = @Message, OutcomeRevision = @Revision,
            OutcomeReportedAtUtc = @now
        WHERE DeviceCommandId = @Id;
    COMMIT TRANSACTION;
    SELECT N'Recorded' AS Disposition;
END;
GO

/* Item 8: quarantine a Queued or Delivered command only when the database itself sees its bytes and stored hash
   disagree. If they agree the fault is outside the row: RowIntact, nothing changes. A row already quarantined gives
   Quarantined again, unchanged. Result: one row, Disposition (Quarantined or RowIntact), StoredSha256,
   RecomputedSha256. */
CREATE PROCEDURE [Ace].[QuarantineDeviceCommand]
    @Id uniqueidentifier, @ReasonCode varchar(64), @ObservedSha256 binary(32)
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;
    SET LOCK_TIMEOUT 5000;
    IF @Id IS NULL OR @ObservedSha256 IS NULL OR @ReasonCode IS NULL OR LEN(@ReasonCode) NOT BETWEEN 1 AND 64
       OR DATALENGTH(@ReasonCode) <> LEN(@ReasonCode) OR @ReasonCode COLLATE Latin1_General_100_BIN2 LIKE '%[^A-Za-z0-9]%'
        THROW 63449, N'Command quarantine refused: missing or invalid value.', 1;
    DECLARE @now datetime2(7) = SYSUTCDATETIME();
    BEGIN TRANSACTION;
        DECLARE @found bit = 0, @state varchar(16), @stored binary(32), @recomputed binary(32);
        SELECT @found = 1, @state = StateCode, @stored = CommandSha256, @recomputed = CAST(HASHBYTES('SHA2_256', CommandBytes) AS binary(32))
        FROM Ace.DeviceCommand WITH (UPDLOCK, HOLDLOCK) WHERE DeviceCommandId = @Id;
        IF @found = 0 THROW 63620, N'Unknown command.', 1;
        IF @state = 'Quarantined'
        BEGIN
            COMMIT TRANSACTION;
            SELECT N'Quarantined' AS Disposition, @stored AS StoredSha256, @recomputed AS RecomputedSha256;
            RETURN;
        END;
        IF @recomputed = @stored
        BEGIN
            COMMIT TRANSACTION;
            SELECT N'RowIntact' AS Disposition, @stored AS StoredSha256, @recomputed AS RecomputedSha256;
            RETURN;
        END;
        IF @state NOT IN ('Queued', 'Delivered')
            THROW 63626, N'Command quarantine refused: the command is Completed or Expired.', 1;
        UPDATE Ace.DeviceCommand
        SET StateCode = 'Quarantined', QuarantineReasonCode = @ReasonCode, QuarantinedAtUtc = @now,
            QuarantineObservedSha256 = @ObservedSha256, QuarantineRecomputedSha256 = @recomputed
        WHERE DeviceCommandId = @Id;
    COMMIT TRANSACTION;
    SELECT N'Quarantined' AS Disposition, @stored AS StoredSha256, @recomputed AS RecomputedSha256;
END;
GO

/* ---------- Grants (note item 12) ---------- */
GRANT EXECUTE ON OBJECT::[Ace].[FetchDeviceCommands] TO [AceCommanderService];
GRANT EXECUTE ON OBJECT::[Ace].[ReadDeviceCommand] TO [AceCommanderService];
GRANT EXECUTE ON OBJECT::[Ace].[RecordDeviceCommandResult] TO [AceCommanderService];
GRANT EXECUTE ON OBJECT::[Ace].[QuarantineDeviceCommand] TO [AceCommanderService];
GO
