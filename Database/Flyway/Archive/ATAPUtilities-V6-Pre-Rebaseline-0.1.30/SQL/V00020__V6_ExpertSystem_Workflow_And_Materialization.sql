-- V6 shared expert systems, workflows, materializations and produced artifacts.
SET QUOTED_IDENTIFIER ON; SET ANSI_NULLS ON; SET ANSI_PADDING ON; SET ANSI_WARNINGS ON; SET ARITHABORT ON; SET CONCAT_NULL_YIELDS_NULL ON; SET NUMERIC_ROUNDABORT OFF; SET XACT_ABORT ON;
BEGIN TRANSACTION;
GO
SET NOCOUNT ON;
SET XACT_ABORT ON;

BEGIN TRY
    BEGIN TRANSACTION;

    CREATE TABLE [ATAPUtilities].[ExpertSystem]
    (
        [ExpertSystemId] uniqueidentifier NOT NULL,
        [PhiloteId] uniqueidentifier NOT NULL,
        [ExpertSystemCode] nvarchar(128) COLLATE Latin1_General_100_BIN2 NOT NULL,
        CONSTRAINT [PK_ExpertSystem] PRIMARY KEY ([ExpertSystemId]),
        CONSTRAINT [FK_ExpertSystem_Philote] FOREIGN KEY ([PhiloteId])
            REFERENCES [ATAPUtilities].[Philote] ([PhiloteId]),
        CONSTRAINT [UQ_ExpertSystem_Philote] UNIQUE ([PhiloteId]),
        CONSTRAINT [UQ_ExpertSystem_Code] UNIQUE ([ExpertSystemCode]),
        CONSTRAINT [CK_ExpertSystem_Philote_Equals_Id] CHECK ([ExpertSystemId] = [PhiloteId]),
        CONSTRAINT [CK_ExpertSystem_Code_NotEmpty] CHECK (DATALENGTH([ExpertSystemCode]) > 0)
    );

    CREATE TABLE [ATAPUtilities].[InputWorkflowNodeKind]
    (
        [InputWorkflowNodeKindId] uniqueidentifier NOT NULL,
        [PhiloteId] uniqueidentifier NOT NULL,
        [PublisherCode] nvarchar(128) COLLATE Latin1_General_100_BIN2 NOT NULL,
        [InputWorkflowNodeKindCode] nvarchar(128) COLLATE Latin1_General_100_BIN2 NOT NULL,
        [DisplayName] nvarchar(256) NOT NULL,
        [Description] nvarchar(2048) NULL,
        [Ordinal] int NOT NULL,
        CONSTRAINT [PK_InputWorkflowNodeKind] PRIMARY KEY ([InputWorkflowNodeKindId]),
        CONSTRAINT [FK_InputWorkflowNodeKind_Philote] FOREIGN KEY ([PhiloteId]) REFERENCES [ATAPUtilities].[Philote] ([PhiloteId]) ON DELETE NO ACTION ON UPDATE NO ACTION,
        CONSTRAINT [UQ_InputWorkflowNodeKind_Philote] UNIQUE ([PhiloteId]),
        CONSTRAINT [CK_InputWorkflowNodeKind_Philote_Equals_Id] CHECK ([InputWorkflowNodeKindId] = [PhiloteId]),
        CONSTRAINT [UQ_InputWorkflowNodeKind_Publisher_Code] UNIQUE ([PublisherCode], [InputWorkflowNodeKindCode]),
        CONSTRAINT [CK_InputWorkflowNodeKind_Publisher_NotEmpty] CHECK (DATALENGTH([PublisherCode]) > 0),
        CONSTRAINT [CK_InputWorkflowNodeKind_Code_NotEmpty] CHECK (DATALENGTH([InputWorkflowNodeKindCode]) > 0),
        CONSTRAINT [CK_InputWorkflowNodeKind_Ordinal] CHECK ([Ordinal] >= 0)
    );

    CREATE TABLE [ATAPUtilities].[InputWorkflowEdgeKind]
    (
        [InputWorkflowEdgeKindId] uniqueidentifier NOT NULL,
        [PhiloteId] uniqueidentifier NOT NULL,
        [PublisherCode] nvarchar(128) COLLATE Latin1_General_100_BIN2 NOT NULL,
        [InputWorkflowEdgeKindCode] nvarchar(128) COLLATE Latin1_General_100_BIN2 NOT NULL,
        [DisplayName] nvarchar(256) NOT NULL,
        [Description] nvarchar(2048) NULL,
        [Ordinal] int NOT NULL,
        CONSTRAINT [PK_InputWorkflowEdgeKind] PRIMARY KEY ([InputWorkflowEdgeKindId]),
        CONSTRAINT [FK_InputWorkflowEdgeKind_Philote] FOREIGN KEY ([PhiloteId]) REFERENCES [ATAPUtilities].[Philote] ([PhiloteId]) ON DELETE NO ACTION ON UPDATE NO ACTION,
        CONSTRAINT [UQ_InputWorkflowEdgeKind_Philote] UNIQUE ([PhiloteId]),
        CONSTRAINT [CK_InputWorkflowEdgeKind_Philote_Equals_Id] CHECK ([InputWorkflowEdgeKindId] = [PhiloteId]),
        CONSTRAINT [UQ_InputWorkflowEdgeKind_Publisher_Code] UNIQUE ([PublisherCode], [InputWorkflowEdgeKindCode]),
        CONSTRAINT [CK_InputWorkflowEdgeKind_Publisher_NotEmpty] CHECK (DATALENGTH([PublisherCode]) > 0),
        CONSTRAINT [CK_InputWorkflowEdgeKind_Code_NotEmpty] CHECK (DATALENGTH([InputWorkflowEdgeKindCode]) > 0),
        CONSTRAINT [CK_InputWorkflowEdgeKind_Ordinal] CHECK ([Ordinal] >= 0)
    );

    CREATE TABLE [ATAPUtilities].[InputValueOrigin]
    (
        [InputValueOriginId] uniqueidentifier NOT NULL,
        [PhiloteId] uniqueidentifier NOT NULL,
        [PublisherCode] nvarchar(128) COLLATE Latin1_General_100_BIN2 NOT NULL,
        [InputValueOriginCode] nvarchar(128) COLLATE Latin1_General_100_BIN2 NOT NULL,
        [DisplayName] nvarchar(256) NOT NULL,
        [Description] nvarchar(2048) NULL,
        [Ordinal] int NOT NULL,
        CONSTRAINT [PK_InputValueOrigin] PRIMARY KEY ([InputValueOriginId]),
        CONSTRAINT [FK_InputValueOrigin_Philote] FOREIGN KEY ([PhiloteId]) REFERENCES [ATAPUtilities].[Philote] ([PhiloteId]) ON DELETE NO ACTION ON UPDATE NO ACTION,
        CONSTRAINT [UQ_InputValueOrigin_Philote] UNIQUE ([PhiloteId]),
        CONSTRAINT [CK_InputValueOrigin_Philote_Equals_Id] CHECK ([InputValueOriginId] = [PhiloteId]),
        CONSTRAINT [UQ_InputValueOrigin_Publisher_Code] UNIQUE ([PublisherCode], [InputValueOriginCode]),
        CONSTRAINT [CK_InputValueOrigin_Publisher_NotEmpty] CHECK (DATALENGTH([PublisherCode]) > 0),
        CONSTRAINT [CK_InputValueOrigin_Code_NotEmpty] CHECK (DATALENGTH([InputValueOriginCode]) > 0),
        CONSTRAINT [CK_InputValueOrigin_Ordinal] CHECK ([Ordinal] >= 0)
    );

    CREATE TABLE [ATAPUtilities].[MaterializationStatus]
    (
        [MaterializationStatusId] uniqueidentifier NOT NULL,
        [PhiloteId] uniqueidentifier NOT NULL,
        [PublisherCode] nvarchar(128) COLLATE Latin1_General_100_BIN2 NOT NULL,
        [MaterializationStatusCode] nvarchar(128) COLLATE Latin1_General_100_BIN2 NOT NULL,
        [DisplayName] nvarchar(256) NOT NULL,
        [Description] nvarchar(2048) NULL,
        [Ordinal] int NOT NULL,
        CONSTRAINT [PK_MaterializationStatus] PRIMARY KEY ([MaterializationStatusId]),
        CONSTRAINT [FK_MaterializationStatus_Philote] FOREIGN KEY ([PhiloteId]) REFERENCES [ATAPUtilities].[Philote] ([PhiloteId]) ON DELETE NO ACTION ON UPDATE NO ACTION,
        CONSTRAINT [UQ_MaterializationStatus_Philote] UNIQUE ([PhiloteId]),
        CONSTRAINT [CK_MaterializationStatus_Philote_Equals_Id] CHECK ([MaterializationStatusId] = [PhiloteId]),
        CONSTRAINT [UQ_MaterializationStatus_Publisher_Code] UNIQUE ([PublisherCode], [MaterializationStatusCode]),
        CONSTRAINT [CK_MaterializationStatus_Publisher_NotEmpty] CHECK (DATALENGTH([PublisherCode]) > 0),
        CONSTRAINT [CK_MaterializationStatus_Code_NotEmpty] CHECK (DATALENGTH([MaterializationStatusCode]) > 0),
        CONSTRAINT [CK_MaterializationStatus_Ordinal] CHECK ([Ordinal] >= 0)
    );

    CREATE TABLE [ATAPUtilities].[InstantiationOriginKind]
    (
        [InstantiationOriginKindId] uniqueidentifier NOT NULL,
        [PhiloteId] uniqueidentifier NOT NULL,
        [PublisherCode] nvarchar(128) COLLATE Latin1_General_100_BIN2 NOT NULL,
        [InstantiationOriginKindCode] nvarchar(128) COLLATE Latin1_General_100_BIN2 NOT NULL,
        [DisplayName] nvarchar(256) NOT NULL,
        [Description] nvarchar(2048) NULL,
        [Ordinal] int NOT NULL,
        CONSTRAINT [PK_InstantiationOriginKind] PRIMARY KEY ([InstantiationOriginKindId]),
        CONSTRAINT [FK_InstantiationOriginKind_Philote] FOREIGN KEY ([PhiloteId]) REFERENCES [ATAPUtilities].[Philote] ([PhiloteId]) ON DELETE NO ACTION ON UPDATE NO ACTION,
        CONSTRAINT [UQ_InstantiationOriginKind_Philote] UNIQUE ([PhiloteId]),
        CONSTRAINT [CK_InstantiationOriginKind_Philote_Equals_Id] CHECK ([InstantiationOriginKindId] = [PhiloteId]),
        CONSTRAINT [UQ_InstantiationOriginKind_Publisher_Code] UNIQUE ([PublisherCode], [InstantiationOriginKindCode]),
        CONSTRAINT [CK_InstantiationOriginKind_Publisher_NotEmpty] CHECK (DATALENGTH([PublisherCode]) > 0),
        CONSTRAINT [CK_InstantiationOriginKind_Code_NotEmpty] CHECK (DATALENGTH([InstantiationOriginKindCode]) > 0),
        CONSTRAINT [CK_InstantiationOriginKind_Ordinal] CHECK ([Ordinal] >= 0)
    );

    CREATE TABLE [ATAPUtilities].[InstantiationTargetKind]
    (
        [InstantiationTargetKindId] uniqueidentifier NOT NULL,
        [PhiloteId] uniqueidentifier NOT NULL,
        [PublisherCode] nvarchar(128) COLLATE Latin1_General_100_BIN2 NOT NULL,
        [InstantiationTargetKindCode] nvarchar(128) COLLATE Latin1_General_100_BIN2 NOT NULL,
        [DisplayName] nvarchar(256) NOT NULL,
        [Description] nvarchar(2048) NULL,
        [Ordinal] int NOT NULL,
        CONSTRAINT [PK_InstantiationTargetKind] PRIMARY KEY ([InstantiationTargetKindId]),
        CONSTRAINT [FK_InstantiationTargetKind_Philote] FOREIGN KEY ([PhiloteId]) REFERENCES [ATAPUtilities].[Philote] ([PhiloteId]) ON DELETE NO ACTION ON UPDATE NO ACTION,
        CONSTRAINT [UQ_InstantiationTargetKind_Philote] UNIQUE ([PhiloteId]),
        CONSTRAINT [CK_InstantiationTargetKind_Philote_Equals_Id] CHECK ([InstantiationTargetKindId] = [PhiloteId]),
        CONSTRAINT [UQ_InstantiationTargetKind_Publisher_Code] UNIQUE ([PublisherCode], [InstantiationTargetKindCode]),
        CONSTRAINT [CK_InstantiationTargetKind_Publisher_NotEmpty] CHECK (DATALENGTH([PublisherCode]) > 0),
        CONSTRAINT [CK_InstantiationTargetKind_Code_NotEmpty] CHECK (DATALENGTH([InstantiationTargetKindCode]) > 0),
        CONSTRAINT [CK_InstantiationTargetKind_Ordinal] CHECK ([Ordinal] >= 0)
    );

    CREATE TABLE [ATAPUtilities].[InstantiationStatus]
    (
        [InstantiationStatusId] uniqueidentifier NOT NULL,
        [PhiloteId] uniqueidentifier NOT NULL,
        [PublisherCode] nvarchar(128) COLLATE Latin1_General_100_BIN2 NOT NULL,
        [InstantiationStatusCode] nvarchar(128) COLLATE Latin1_General_100_BIN2 NOT NULL,
        [DisplayName] nvarchar(256) NOT NULL,
        [Description] nvarchar(2048) NULL,
        [Ordinal] int NOT NULL,
        CONSTRAINT [PK_InstantiationStatus] PRIMARY KEY ([InstantiationStatusId]),
        CONSTRAINT [FK_InstantiationStatus_Philote] FOREIGN KEY ([PhiloteId]) REFERENCES [ATAPUtilities].[Philote] ([PhiloteId]) ON DELETE NO ACTION ON UPDATE NO ACTION,
        CONSTRAINT [UQ_InstantiationStatus_Philote] UNIQUE ([PhiloteId]),
        CONSTRAINT [CK_InstantiationStatus_Philote_Equals_Id] CHECK ([InstantiationStatusId] = [PhiloteId]),
        CONSTRAINT [UQ_InstantiationStatus_Publisher_Code] UNIQUE ([PublisherCode], [InstantiationStatusCode]),
        CONSTRAINT [CK_InstantiationStatus_Publisher_NotEmpty] CHECK (DATALENGTH([PublisherCode]) > 0),
        CONSTRAINT [CK_InstantiationStatus_Code_NotEmpty] CHECK (DATALENGTH([InstantiationStatusCode]) > 0),
        CONSTRAINT [CK_InstantiationStatus_Ordinal] CHECK ([Ordinal] >= 0)
    );

    CREATE TABLE [ATAPUtilities].[SupersessionKind]
    (
        [SupersessionKindId] uniqueidentifier NOT NULL,
        [PhiloteId] uniqueidentifier NOT NULL,
        [PublisherCode] nvarchar(128) COLLATE Latin1_General_100_BIN2 NOT NULL,
        [SupersessionKindCode] nvarchar(128) COLLATE Latin1_General_100_BIN2 NOT NULL,
        [DisplayName] nvarchar(256) NOT NULL,
        [Description] nvarchar(2048) NULL,
        [Ordinal] int NOT NULL,
        CONSTRAINT [PK_SupersessionKind] PRIMARY KEY ([SupersessionKindId]),
        CONSTRAINT [FK_SupersessionKind_Philote] FOREIGN KEY ([PhiloteId]) REFERENCES [ATAPUtilities].[Philote] ([PhiloteId]) ON DELETE NO ACTION ON UPDATE NO ACTION,
        CONSTRAINT [UQ_SupersessionKind_Philote] UNIQUE ([PhiloteId]),
        CONSTRAINT [CK_SupersessionKind_Philote_Equals_Id] CHECK ([SupersessionKindId] = [PhiloteId]),
        CONSTRAINT [UQ_SupersessionKind_Publisher_Code] UNIQUE ([PublisherCode], [SupersessionKindCode]),
        CONSTRAINT [CK_SupersessionKind_Publisher_NotEmpty] CHECK (DATALENGTH([PublisherCode]) > 0),
        CONSTRAINT [CK_SupersessionKind_Code_NotEmpty] CHECK (DATALENGTH([SupersessionKindCode]) > 0),
        CONSTRAINT [CK_SupersessionKind_Ordinal] CHECK ([Ordinal] >= 0)
    );

CREATE TABLE ATAPUtilities.Materializer
(
    MaterializerId uniqueidentifier NOT NULL,
    PhiloteId uniqueidentifier NOT NULL,
    MaterializerCode nvarchar(128) COLLATE Latin1_General_100_BIN2 NOT NULL,
    DisplayName nvarchar(256) NOT NULL,
    Description nvarchar(2048) NULL,
    CreatedAtUtc datetime2(7) NOT NULL,
    RecordedAtUtc datetime2(7) NOT NULL,
    CONSTRAINT PK_Materializer PRIMARY KEY (MaterializerId),
    CONSTRAINT UQ_Materializer_Philote UNIQUE (PhiloteId),
    CONSTRAINT FK_Materializer_Philote FOREIGN KEY (PhiloteId)
        REFERENCES ATAPUtilities.Philote (PhiloteId)
);

CREATE TABLE ATAPUtilities.MaterializerRuleKind
(
    MaterializerRuleKindId uniqueidentifier NOT NULL,
    MaterializerId uniqueidentifier NOT NULL,
    RuleKindId uniqueidentifier NOT NULL,
    RecordedAtUtc datetime2(7) NOT NULL,
    CONSTRAINT PK_MaterializerRuleKind PRIMARY KEY (MaterializerRuleKindId),
    CONSTRAINT UQ_MaterializerRuleKind_Pair UNIQUE (MaterializerId, RuleKindId),
    CONSTRAINT FK_MaterializerRuleKind_Materializer FOREIGN KEY (MaterializerId)
        REFERENCES ATAPUtilities.Materializer (MaterializerId),
    CONSTRAINT FK_MaterializerRuleKind_RuleKind FOREIGN KEY (RuleKindId)
        REFERENCES ATAPUtilities.RuleKind (RuleKindId)
);

-- Clean-lineage successor of the archived Instantiation definition (DEC-8).
-- V6-D15 resolves File / DatabaseRow seed codes through InstantiationTargetKind.
CREATE TABLE [ATAPUtilities].[MaterializationSpecification]
(
    [MaterializationSpecificationId] uniqueidentifier NOT NULL,
    [PhiloteId] uniqueidentifier NOT NULL,
    [BuildSetId] uniqueidentifier NOT NULL,
    [MaterializationSpecificationCode] varchar(128) NOT NULL,
    [MaterializerId] uniqueidentifier NOT NULL,
    [OutputTargetKindId] uniqueidentifier NOT NULL,
    CONSTRAINT [PK_MaterializationSpecification]
        PRIMARY KEY ([MaterializationSpecificationId]),
    CONSTRAINT [FK_MaterializationSpecification_Philote]
        FOREIGN KEY ([PhiloteId]) REFERENCES [ATAPUtilities].[Philote] ([PhiloteId]),
    CONSTRAINT [FK_MaterializationSpecification_BuildSet]
        FOREIGN KEY ([BuildSetId]) REFERENCES [ATAPUtilities].[BuildSet] ([BuildSetId]),
    CONSTRAINT [FK_MaterializationSpecification_Materializer]
        FOREIGN KEY ([MaterializerId]) REFERENCES [ATAPUtilities].[Materializer] ([MaterializerId]),
    CONSTRAINT [FK_MaterializationSpecification_InstantiationTargetKind]
        FOREIGN KEY ([OutputTargetKindId]) REFERENCES [ATAPUtilities].[InstantiationTargetKind] ([InstantiationTargetKindId]),
    CONSTRAINT [UQ_MaterializationSpecification_Philote] UNIQUE ([PhiloteId]),
    CONSTRAINT [UQ_MaterializationSpecification_Code] UNIQUE ([MaterializationSpecificationCode]),
    CONSTRAINT [CK_MaterializationSpecification_Philote_Equals_Id]
        CHECK ([MaterializationSpecificationId] = [PhiloteId]),
    CONSTRAINT [CK_MaterializationSpecification_Code_NotEmpty]
        CHECK (DATALENGTH([MaterializationSpecificationCode]) > 0)
);

CREATE TABLE [ATAPUtilities].[MaterializationSpecificationState]
(
    [MaterializationSpecificationStateId] uniqueidentifier NOT NULL,
    [MaterializationSpecificationId] uniqueidentifier NOT NULL,
    [PhiloteValidityPeriodId] uniqueidentifier NOT NULL,
    [ValidFromUtc] datetime2(7) NOT NULL,
    [ValidToUtc] datetime2(7) NULL,
    [RecordedAtUtc] datetime2(7) NOT NULL,
    CONSTRAINT [PK_MaterializationSpecificationState]
        PRIMARY KEY ([MaterializationSpecificationStateId]),
    CONSTRAINT [FK_MaterializationSpecificationState_Specification]
        FOREIGN KEY ([MaterializationSpecificationId])
        REFERENCES [ATAPUtilities].[MaterializationSpecification] ([MaterializationSpecificationId]),
    -- The specification ID equals its Philote ID in the pinned V00020 predecessor.
    CONSTRAINT [FK_MaterializationSpecificationState_SameIdentityPeriod]
        FOREIGN KEY ([MaterializationSpecificationId], [PhiloteValidityPeriodId])
        REFERENCES [ATAPUtilities].[PhiloteValidityPeriod] ([PhiloteId], [PhiloteValidityPeriodId]),
    CONSTRAINT [CK_MaterializationSpecificationState_Interval]
        CHECK ([ValidToUtc] IS NULL OR [ValidFromUtc] < [ValidToUtc])
);

-- Non-overlap implies at most one open interval for a specification.
-- The companion history trigger validates closed and mixed intervals.
CREATE UNIQUE INDEX [UX_MaterializationSpecificationState_Open]
    ON [ATAPUtilities].[MaterializationSpecificationState] ([MaterializationSpecificationId])
    WHERE [ValidToUtc] IS NULL;

CREATE INDEX [IX_MaterializationSpecificationState_Specification_From]
    ON [ATAPUtilities].[MaterializationSpecificationState] ([MaterializationSpecificationId], [ValidFromUtc])
    INCLUDE ([ValidToUtc]);

EXEC sys.sp_executesql N'
CREATE TRIGGER [ATAPUtilities].[TR_MaterializationSpecificationState_History]
ON [ATAPUtilities].[MaterializationSpecificationState]
AFTER INSERT, UPDATE, DELETE
AS
BEGIN
    SET NOCOUNT ON;
    IF EXISTS (
        SELECT [MaterializationSpecificationStateId] FROM deleted
        EXCEPT
        SELECT [MaterializationSpecificationStateId] FROM inserted
    )
        THROW 55450, ''Specification state history cannot be deleted or rekeyed.'', 1;

    IF EXISTS (SELECT 1 FROM deleted)
       AND (UPDATE([MaterializationSpecificationStateId])
         OR UPDATE([MaterializationSpecificationId])
         OR UPDATE([PhiloteValidityPeriodId])
         OR UPDATE([ValidFromUtc])
         OR UPDATE([RecordedAtUtc]))
        THROW 55451, ''Only an open specification state end may be updated.'', 1;

    IF EXISTS (
        SELECT 1 FROM deleted AS d
        JOIN inserted AS i ON i.MaterializationSpecificationStateId = d.MaterializationSpecificationStateId
        WHERE d.ValidToUtc IS NOT NULL OR i.ValidToUtc IS NULL
    )
        THROW 55452, ''A specification state may be closed once.'', 1;

    -- Lock matching key ranges until transaction end, including for closed intervals.
    -- Use explicit open-end predicates so the last datetime2 tick remains a valid instant.
    IF EXISTS (
        SELECT 1 FROM inserted AS i
        JOIN [ATAPUtilities].[MaterializationSpecificationState] AS s WITH (UPDLOCK, HOLDLOCK)
          ON s.MaterializationSpecificationId = i.MaterializationSpecificationId
         AND s.MaterializationSpecificationStateId <> i.MaterializationSpecificationStateId
         AND (i.ValidToUtc IS NULL OR s.ValidFromUtc < i.ValidToUtc)
         AND (s.ValidToUtc IS NULL OR i.ValidFromUtc < s.ValidToUtc)
    )
        THROW 55453, ''Specification state intervals overlap.'', 1;
END;
';
    COMMIT TRANSACTION;
END TRY
BEGIN CATCH
    IF XACT_STATE() <> 0 ROLLBACK TRANSACTION;
    THROW;
END CATCH;

GO
-- V5-10 expert-system definition and V6 revision-scoped input workflow.
-- The stable entry identity is shared by its immutable per-revision bindings.
CREATE TABLE ATAPUtilities.ExpertSystemStatus
(
    ExpertSystemStatusId uniqueidentifier NOT NULL PRIMARY KEY,
    PhiloteId uniqueidentifier NOT NULL UNIQUE REFERENCES ATAPUtilities.Philote(PhiloteId),
    PublisherCode nvarchar(128) COLLATE Latin1_General_100_BIN2 NOT NULL,
    ExpertSystemStatusCode nvarchar(128) COLLATE Latin1_General_100_BIN2 NOT NULL,
    DisplayName nvarchar(256) NOT NULL,
    Description nvarchar(2048) NULL,
    Ordinal int NOT NULL CHECK (Ordinal >= 0),
    CHECK (ExpertSystemStatusId = PhiloteId AND DATALENGTH(PublisherCode) > 0 AND DATALENGTH(ExpertSystemStatusCode) > 0),
    UNIQUE (PublisherCode, ExpertSystemStatusCode)
);

CREATE TABLE ATAPUtilities.InputWorkflow
(
    InputWorkflowId uniqueidentifier NOT NULL PRIMARY KEY,
    PhiloteId uniqueidentifier NOT NULL UNIQUE REFERENCES ATAPUtilities.Philote(PhiloteId),
    ExpertSystemId uniqueidentifier NOT NULL REFERENCES ATAPUtilities.ExpertSystem(ExpertSystemId),
    InputWorkflowCode nvarchar(128) COLLATE Latin1_General_100_BIN2 NOT NULL,
    DisplayName nvarchar(256) NOT NULL,
    Description nvarchar(2048) NULL,
    CreatedAtUtc datetime2(7) NOT NULL DEFAULT SYSUTCDATETIME(),
    RecordedAtUtc datetime2(7) NOT NULL DEFAULT SYSUTCDATETIME(),
    CHECK (DATALENGTH(InputWorkflowCode) > 0),
    UNIQUE (ExpertSystemId, InputWorkflowCode),
    UNIQUE (ExpertSystemId, InputWorkflowId)
);

CREATE TABLE ATAPUtilities.InputWorkflowRevision
(
    InputWorkflowRevisionId uniqueidentifier NOT NULL PRIMARY KEY,
    ExpertSystemId uniqueidentifier NOT NULL,
    InputWorkflowId uniqueidentifier NOT NULL,
    RevisionNumber int NOT NULL CHECK (RevisionNumber > 0),
    RecordedAtUtc datetime2(7) NOT NULL DEFAULT SYSUTCDATETIME(),
    PublishedAtUtc datetime2(7) NULL,
    FOREIGN KEY (ExpertSystemId, InputWorkflowId)
        REFERENCES ATAPUtilities.InputWorkflow(ExpertSystemId, InputWorkflowId),
    UNIQUE (InputWorkflowId, RevisionNumber),
    UNIQUE (ExpertSystemId, InputWorkflowRevisionId)
);

CREATE TABLE ATAPUtilities.ExpertSystemEntryPoint
(
    ExpertSystemEntryPointId uniqueidentifier NOT NULL PRIMARY KEY,
    ExpertSystemId uniqueidentifier NOT NULL REFERENCES ATAPUtilities.ExpertSystem(ExpertSystemId),
    EntryPointCode nvarchar(128) COLLATE Latin1_General_100_BIN2 NOT NULL CHECK (DATALENGTH(EntryPointCode) > 0),
    RecordedAtUtc datetime2(7) NOT NULL DEFAULT SYSUTCDATETIME(),
    UNIQUE (ExpertSystemId, EntryPointCode),
    UNIQUE (ExpertSystemId, ExpertSystemEntryPointId)
);

CREATE TABLE ATAPUtilities.ExpertSystemState
(
    ExpertSystemStateId uniqueidentifier NOT NULL PRIMARY KEY,
    ExpertSystemId uniqueidentifier NOT NULL REFERENCES ATAPUtilities.ExpertSystem(ExpertSystemId),
    PhiloteValidityPeriodId uniqueidentifier NOT NULL,
    ValidFromUtc datetime2(7) NOT NULL,
    ValidToUtc datetime2(7) NULL,
    ExpertSystemStatusId uniqueidentifier NOT NULL REFERENCES ATAPUtilities.ExpertSystemStatus(ExpertSystemStatusId),
    DisplayName nvarchar(256) NOT NULL,
    Description nvarchar(2048) NULL,
    DefaultEntryPointId uniqueidentifier NULL,
    RecordedAtUtc datetime2(7) NOT NULL DEFAULT SYSUTCDATETIME(),
    FOREIGN KEY (ExpertSystemId, PhiloteValidityPeriodId)
        REFERENCES ATAPUtilities.PhiloteValidityPeriod(PhiloteId, PhiloteValidityPeriodId),
    FOREIGN KEY (ExpertSystemId, DefaultEntryPointId)
        REFERENCES ATAPUtilities.ExpertSystemEntryPoint(ExpertSystemId, ExpertSystemEntryPointId),
    CHECK (ValidToUtc IS NULL OR ValidFromUtc < ValidToUtc),
    UNIQUE (ExpertSystemId, ValidFromUtc)
);

CREATE TABLE ATAPUtilities.ExpertSystemComponent
(
    ExpertSystemComponentId uniqueidentifier NOT NULL PRIMARY KEY,
    ExpertSystemId uniqueidentifier NOT NULL REFERENCES ATAPUtilities.ExpertSystem(ExpertSystemId),
    EntityId uniqueidentifier NOT NULL REFERENCES ATAPUtilities.Entity(EntityId),
    ComponentRoleCode nvarchar(128) COLLATE Latin1_General_100_BIN2 NOT NULL CHECK (DATALENGTH(ComponentRoleCode) > 0),
    Ordinal int NOT NULL CHECK (Ordinal >= 0),
    RecordedAtUtc datetime2(7) NOT NULL DEFAULT SYSUTCDATETIME(),
    UNIQUE (ExpertSystemId, ComponentRoleCode, Ordinal),
    UNIQUE (ExpertSystemId, EntityId, ComponentRoleCode)
);

CREATE TABLE ATAPUtilities.InputWorkflowNode
(
    InputWorkflowNodeId uniqueidentifier NOT NULL PRIMARY KEY,
    InputWorkflowRevisionId uniqueidentifier NOT NULL REFERENCES ATAPUtilities.InputWorkflowRevision(InputWorkflowRevisionId),
    InputWorkflowNodeKindId uniqueidentifier NOT NULL REFERENCES ATAPUtilities.InputWorkflowNodeKind(InputWorkflowNodeKindId),
    NodeCode nvarchar(128) COLLATE Latin1_General_100_BIN2 NOT NULL CHECK (DATALENGTH(NodeCode) > 0),
    DisplayName nvarchar(256) NOT NULL,
    Description nvarchar(2048) NULL,
    RuleInputDefinitionId uniqueidentifier NULL REFERENCES ATAPUtilities.RuleInputDefinition(RuleInputDefinitionId),
    UNIQUE (InputWorkflowRevisionId, NodeCode),
    UNIQUE (InputWorkflowRevisionId, InputWorkflowNodeId)
);

CREATE TABLE ATAPUtilities.ExpertSystemEntryPointRevision
(
    ExpertSystemEntryPointRevisionId uniqueidentifier NOT NULL PRIMARY KEY,
    ExpertSystemId uniqueidentifier NOT NULL,
    ExpertSystemEntryPointId uniqueidentifier NOT NULL,
    InputWorkflowRevisionId uniqueidentifier NOT NULL,
    InputWorkflowNodeId uniqueidentifier NOT NULL,
    BuildSetId uniqueidentifier NOT NULL REFERENCES ATAPUtilities.BuildSet(BuildSetId),
    FOREIGN KEY (ExpertSystemId, ExpertSystemEntryPointId)
        REFERENCES ATAPUtilities.ExpertSystemEntryPoint(ExpertSystemId, ExpertSystemEntryPointId),
    FOREIGN KEY (ExpertSystemId, InputWorkflowRevisionId)
        REFERENCES ATAPUtilities.InputWorkflowRevision(ExpertSystemId, InputWorkflowRevisionId),
    FOREIGN KEY (InputWorkflowRevisionId, InputWorkflowNodeId)
        REFERENCES ATAPUtilities.InputWorkflowNode(InputWorkflowRevisionId, InputWorkflowNodeId),
    UNIQUE (InputWorkflowRevisionId, ExpertSystemEntryPointId)
);
-- A condition refers to one typed V00010 input. Presence tests carry no literal.
-- Comparisons accept fixed scalars. Structured or collection inputs support presence.
CREATE TABLE ATAPUtilities.InputWorkflowCondition
(
    InputWorkflowConditionId uniqueidentifier NOT NULL PRIMARY KEY,
    InputWorkflowRevisionId uniqueidentifier NOT NULL REFERENCES ATAPUtilities.InputWorkflowRevision(InputWorkflowRevisionId),
    RuleInputDefinitionId uniqueidentifier NOT NULL,
    ValueTypeId uniqueidentifier NOT NULL,
    StorageKindCode varchar(16) NOT NULL,
    OperatorCode varchar(8) COLLATE Latin1_General_100_BIN2 NOT NULL,
    BitValue bit NULL,
    Int64Value bigint NULL,
    DecimalValue decimal(38,12) NULL,
    TextValue nvarchar(4000) COLLATE Latin1_General_100_BIN2 NULL,
    GuidValue uniqueidentifier NULL,
    DateTimeUtcValue datetime2(7) NULL,
    DurationTicksValue bigint NULL,
    FOREIGN KEY (RuleInputDefinitionId, ValueTypeId, StorageKindCode)
        REFERENCES ATAPUtilities.RuleInputDefinition(RuleInputDefinitionId, ValueTypeId, StorageKindCode),
    UNIQUE (InputWorkflowRevisionId, InputWorkflowConditionId),
    CHECK (
        (OperatorCode IN ('Present', 'Absent') AND BitValue IS NULL
            AND Int64Value IS NULL
            AND DecimalValue IS NULL
            AND TextValue IS NULL
            AND GuidValue IS NULL
            AND DateTimeUtcValue IS NULL
            AND DurationTicksValue IS NULL)
        OR (OperatorCode IN ('Eq', 'Ne') AND (
            (StorageKindCode = 'Bit' AND BitValue IS NOT NULL)
            OR             (StorageKindCode = 'Int64' AND Int64Value IS NOT NULL)
            OR             (StorageKindCode = 'Decimal' AND DecimalValue IS NOT NULL)
            OR             (StorageKindCode = 'Text' AND TextValue IS NOT NULL)
            OR             (StorageKindCode = 'Guid' AND GuidValue IS NOT NULL)
            OR             (StorageKindCode = 'DateTimeUtc' AND DateTimeUtcValue IS NOT NULL)
            OR             (StorageKindCode = 'Duration' AND DurationTicksValue IS NOT NULL)
        ) AND (
            CASE WHEN BitValue IS NULL THEN 0 ELSE 1 END
            +             CASE WHEN Int64Value IS NULL THEN 0 ELSE 1 END
            +             CASE WHEN DecimalValue IS NULL THEN 0 ELSE 1 END
            +             CASE WHEN TextValue IS NULL THEN 0 ELSE 1 END
            +             CASE WHEN GuidValue IS NULL THEN 0 ELSE 1 END
            +             CASE WHEN DateTimeUtcValue IS NULL THEN 0 ELSE 1 END
            +             CASE WHEN DurationTicksValue IS NULL THEN 0 ELSE 1 END
        ) = 1)
    )
);

CREATE TABLE ATAPUtilities.InputWorkflowEdge
(
    InputWorkflowEdgeId uniqueidentifier NOT NULL PRIMARY KEY,
    InputWorkflowRevisionId uniqueidentifier NOT NULL,
    SourceNodeId uniqueidentifier NOT NULL,
    TargetNodeId uniqueidentifier NOT NULL,
    InputWorkflowEdgeKindId uniqueidentifier NOT NULL REFERENCES ATAPUtilities.InputWorkflowEdgeKind(InputWorkflowEdgeKindId),
    BranchOrdinal int NOT NULL CHECK (BranchOrdinal >= 1),
    InputWorkflowConditionId uniqueidentifier NULL,
    CHECK (SourceNodeId <> TargetNodeId),
    FOREIGN KEY (InputWorkflowRevisionId, SourceNodeId)
        REFERENCES ATAPUtilities.InputWorkflowNode(InputWorkflowRevisionId, InputWorkflowNodeId),
    FOREIGN KEY (InputWorkflowRevisionId, TargetNodeId)
        REFERENCES ATAPUtilities.InputWorkflowNode(InputWorkflowRevisionId, InputWorkflowNodeId),
    FOREIGN KEY (InputWorkflowRevisionId, InputWorkflowConditionId)
        REFERENCES ATAPUtilities.InputWorkflowCondition(InputWorkflowRevisionId, InputWorkflowConditionId),
    UNIQUE (InputWorkflowRevisionId, SourceNodeId, BranchOrdinal)
);
GO

-- The primary key rejects duplicate presentations for one definition. IsNull
-- distinguishes an explicitly supplied null from the absence of a row.
CREATE TYPE ATAPUtilities.WorkflowPresentedInputs AS TABLE
(
    RuleInputDefinitionId uniqueidentifier NOT NULL PRIMARY KEY,
    ValueTypeId uniqueidentifier NOT NULL,
    StorageKindCode varchar(16) NOT NULL,
    IsNull bit NOT NULL,
    BitValue bit NULL,
    Int64Value bigint NULL,
    DecimalValue decimal(38,12) NULL,
    TextValue nvarchar(4000) COLLATE Latin1_General_100_BIN2 NULL,
    GuidValue uniqueidentifier NULL,
    DateTimeUtcValue datetime2(7) NULL,
    DurationTicksValue bigint NULL,
    JsonValue nvarchar(max) NULL,
    CHECK (
        (IsNull = 1 AND BitValue IS NULL
            AND Int64Value IS NULL
            AND DecimalValue IS NULL
            AND TextValue IS NULL
            AND GuidValue IS NULL
            AND DateTimeUtcValue IS NULL
            AND DurationTicksValue IS NULL AND JsonValue IS NULL)
        OR (IsNull = 0 AND (
            (StorageKindCode = 'Bit' AND BitValue IS NOT NULL)
            OR             (StorageKindCode = 'Int64' AND Int64Value IS NOT NULL)
            OR             (StorageKindCode = 'Decimal' AND DecimalValue IS NOT NULL)
            OR             (StorageKindCode = 'Text' AND TextValue IS NOT NULL)
            OR             (StorageKindCode = 'Guid' AND GuidValue IS NOT NULL)
            OR             (StorageKindCode = 'DateTimeUtc' AND DateTimeUtcValue IS NOT NULL)
            OR             (StorageKindCode = 'Duration' AND DurationTicksValue IS NOT NULL)
            OR (StorageKindCode = 'Json' AND JsonValue IS NOT NULL AND ISJSON(JsonValue, VALUE) = 1)
        ) AND (
            CASE WHEN BitValue IS NULL THEN 0 ELSE 1 END
            +             CASE WHEN Int64Value IS NULL THEN 0 ELSE 1 END
            +             CASE WHEN DecimalValue IS NULL THEN 0 ELSE 1 END
            +             CASE WHEN TextValue IS NULL THEN 0 ELSE 1 END
            +             CASE WHEN GuidValue IS NULL THEN 0 ELSE 1 END
            +             CASE WHEN DateTimeUtcValue IS NULL THEN 0 ELSE 1 END
            +             CASE WHEN DurationTicksValue IS NULL THEN 0 ELSE 1 END
            + CASE WHEN JsonValue IS NULL THEN 0 ELSE 1 END
        ) = 1)
    )
);
GO

CREATE PROCEDURE ATAPUtilities.SelectInputWorkflowBranch
    @InputWorkflowRevisionId uniqueidentifier,
    @SourceNodeId uniqueidentifier,
    @Inputs ATAPUtilities.WorkflowPresentedInputs READONLY
AS
BEGIN
    SET NOCOUNT ON;
    IF NOT EXISTS (
        SELECT 1 FROM ATAPUtilities.InputWorkflowRevision AS revision
        JOIN ATAPUtilities.InputWorkflowNode AS node ON node.InputWorkflowRevisionId = revision.InputWorkflowRevisionId
        WHERE revision.InputWorkflowRevisionId = @InputWorkflowRevisionId AND node.InputWorkflowNodeId = @SourceNodeId
          AND revision.PublishedAtUtc IS NOT NULL
    )
        THROW 51120, 'The source node does not belong to this published revision.', 1;

    IF EXISTS (
        SELECT 1 FROM @Inputs AS v
        LEFT JOIN ATAPUtilities.RuleInputDefinition AS d
          ON d.RuleInputDefinitionId = v.RuleInputDefinitionId AND d.ValueTypeId = v.ValueTypeId
         AND d.StorageKindCode = v.StorageKindCode
        WHERE d.RuleInputDefinitionId IS NULL OR (v.IsNull = 1 AND d.AllowsNull = 0)
    )
        THROW 51121, 'Supplied workflow input does not match its declared type or nullability.', 1;

    SELECT TOP (1) e.InputWorkflowEdgeId, e.TargetNodeId, e.BranchOrdinal
    FROM ATAPUtilities.InputWorkflowEdge AS e
    LEFT JOIN ATAPUtilities.InputWorkflowCondition AS c ON c.InputWorkflowConditionId = e.InputWorkflowConditionId
    LEFT JOIN @Inputs AS v ON v.RuleInputDefinitionId = c.RuleInputDefinitionId
    CROSS APPLY (VALUES (
        CASE
            WHEN c.StorageKindCode = 'Bit' AND v.BitValue = c.BitValue THEN 1
            WHEN c.StorageKindCode = 'Int64' AND v.Int64Value = c.Int64Value THEN 1
            WHEN c.StorageKindCode = 'Decimal' AND v.DecimalValue = c.DecimalValue THEN 1
            WHEN c.StorageKindCode = 'Text' AND v.TextValue = c.TextValue AND DATALENGTH(v.TextValue) = DATALENGTH(c.TextValue) THEN 1
            WHEN c.StorageKindCode = 'Guid' AND v.GuidValue = c.GuidValue THEN 1
            WHEN c.StorageKindCode = 'DateTimeUtc' AND v.DateTimeUtcValue = c.DateTimeUtcValue THEN 1
            WHEN c.StorageKindCode = 'Duration' AND v.DurationTicksValue = c.DurationTicksValue THEN 1
            ELSE 0
        END
    )) AS comparison(IsEqual)
    WHERE e.InputWorkflowRevisionId = @InputWorkflowRevisionId AND e.SourceNodeId = @SourceNodeId
      AND (e.InputWorkflowConditionId IS NULL
           OR (c.OperatorCode = 'Present' AND v.RuleInputDefinitionId IS NOT NULL)
           OR (c.OperatorCode = 'Absent' AND v.RuleInputDefinitionId IS NULL)
           OR (v.IsNull = 0 AND ((c.OperatorCode = 'Eq' AND comparison.IsEqual = 1)
                OR (c.OperatorCode = 'Ne' AND comparison.IsEqual = 0))))
    ORDER BY e.BranchOrdinal;
END;
GO

-- Stable identities and definition facts are retained. New revisions carry edits.
CREATE TRIGGER ATAPUtilities.TR_ExpertSystem_DefinitionHistory ON ATAPUtilities.ExpertSystem
AFTER UPDATE, DELETE AS
BEGIN
    SET NOCOUNT ON;
    IF EXISTS (SELECT 1 FROM deleted)
        THROW 51122, 'A retained expert-system definition cannot be rewritten.', 1;
END;
GO

CREATE TRIGGER ATAPUtilities.TR_InputWorkflow_DefinitionHistory ON ATAPUtilities.InputWorkflow
AFTER UPDATE, DELETE AS
BEGIN
    SET NOCOUNT ON;
    IF EXISTS (SELECT 1 FROM deleted)
        THROW 51122, 'A retained expert-system definition cannot be rewritten.', 1;
END;
GO

CREATE TRIGGER ATAPUtilities.TR_ExpertSystemEntryPoint_DefinitionHistory ON ATAPUtilities.ExpertSystemEntryPoint
AFTER UPDATE, DELETE AS
BEGIN
    SET NOCOUNT ON;
    IF EXISTS (SELECT 1 FROM deleted)
        THROW 51122, 'A retained expert-system definition cannot be rewritten.', 1;
END;
GO

CREATE TRIGGER ATAPUtilities.TR_ExpertSystemComponent_DefinitionHistory ON ATAPUtilities.ExpertSystemComponent
AFTER UPDATE, DELETE AS
BEGIN
    SET NOCOUNT ON;
    IF EXISTS (SELECT 1 FROM deleted)
        THROW 51122, 'A retained expert-system definition cannot be rewritten.', 1;
END;
GO

CREATE TRIGGER ATAPUtilities.TR_ExpertSystemState_History ON ATAPUtilities.ExpertSystemState
AFTER INSERT, UPDATE, DELETE AS
BEGIN
    SET NOCOUNT ON;
    IF EXISTS (SELECT 1 FROM deleted)
    BEGIN
        IF UPDATE(ExpertSystemStateId) OR UPDATE(ExpertSystemId) OR UPDATE(PhiloteValidityPeriodId)
            OR UPDATE(ValidFromUtc) OR UPDATE(RecordedAtUtc) OR UPDATE(DefaultEntryPointId)
            OR UPDATE(DisplayName) OR UPDATE(Description) OR UPDATE(ExpertSystemStatusId)
            THROW 51123, 'Existing expert-system state fields are immutable.', 1;
        IF EXISTS (
            SELECT 1 FROM deleted AS d LEFT JOIN inserted AS i ON d.ExpertSystemStateId = i.ExpertSystemStateId
            WHERE d.ValidToUtc IS NOT NULL OR i.ValidToUtc IS NULL
        )
            THROW 51123, 'Existing expert-system state can only close an open interval.', 1;
    END;

    IF EXISTS (
        SELECT 1 FROM inserted AS i
        JOIN ATAPUtilities.ExpertSystemState AS s WITH (UPDLOCK, HOLDLOCK)
          ON s.ExpertSystemId = i.ExpertSystemId AND s.ExpertSystemStateId <> i.ExpertSystemStateId
         AND (s.ValidToUtc IS NULL OR i.ValidFromUtc < s.ValidToUtc)
         AND (i.ValidToUtc IS NULL OR s.ValidFromUtc < i.ValidToUtc)
    )
        THROW 51124, 'Expert-system state intervals overlap.', 1;
END;
GO

-- Each child writer locks the owning revision, including both parents on a move.
-- Publication holds the same parent lock until validation commits.
CREATE TRIGGER ATAPUtilities.TR_InputWorkflowNode_DraftOnly ON ATAPUtilities.InputWorkflowNode
AFTER INSERT, UPDATE, DELETE AS
BEGIN
    SET NOCOUNT ON;
    IF EXISTS (
        SELECT 1 FROM ATAPUtilities.InputWorkflowRevision AS r WITH (UPDLOCK, HOLDLOCK)
        JOIN (SELECT InputWorkflowRevisionId FROM inserted UNION SELECT InputWorkflowRevisionId FROM deleted) AS affected
          ON affected.InputWorkflowRevisionId = r.InputWorkflowRevisionId
        WHERE r.PublishedAtUtc IS NOT NULL
    )
        THROW 51125, 'A published workflow revision is immutable.', 1;
END;
GO

CREATE TRIGGER ATAPUtilities.TR_InputWorkflowCondition_DraftOnly ON ATAPUtilities.InputWorkflowCondition
AFTER INSERT, UPDATE, DELETE AS
BEGIN
    SET NOCOUNT ON;
    IF EXISTS (
        SELECT 1 FROM ATAPUtilities.InputWorkflowRevision AS r WITH (UPDLOCK, HOLDLOCK)
        JOIN (SELECT InputWorkflowRevisionId FROM inserted UNION SELECT InputWorkflowRevisionId FROM deleted) AS affected
          ON affected.InputWorkflowRevisionId = r.InputWorkflowRevisionId
        WHERE r.PublishedAtUtc IS NOT NULL
    )
        THROW 51125, 'A published workflow revision is immutable.', 1;
END;
GO

CREATE TRIGGER ATAPUtilities.TR_InputWorkflowEdge_DraftOnly ON ATAPUtilities.InputWorkflowEdge
AFTER INSERT, UPDATE, DELETE AS
BEGIN
    SET NOCOUNT ON;
    IF EXISTS (
        SELECT 1 FROM ATAPUtilities.InputWorkflowRevision AS r WITH (UPDLOCK, HOLDLOCK)
        JOIN (SELECT InputWorkflowRevisionId FROM inserted UNION SELECT InputWorkflowRevisionId FROM deleted) AS affected
          ON affected.InputWorkflowRevisionId = r.InputWorkflowRevisionId
        WHERE r.PublishedAtUtc IS NOT NULL
    )
        THROW 51125, 'A published workflow revision is immutable.', 1;
END;
GO

CREATE TRIGGER ATAPUtilities.TR_ExpertSystemEntryPointRevision_DraftOnly ON ATAPUtilities.ExpertSystemEntryPointRevision
AFTER INSERT, UPDATE, DELETE AS
BEGIN
    SET NOCOUNT ON;
    IF EXISTS (
        SELECT 1 FROM ATAPUtilities.InputWorkflowRevision AS r WITH (UPDLOCK, HOLDLOCK)
        JOIN (SELECT InputWorkflowRevisionId FROM inserted UNION SELECT InputWorkflowRevisionId FROM deleted) AS affected
          ON affected.InputWorkflowRevisionId = r.InputWorkflowRevisionId
        WHERE r.PublishedAtUtc IS NOT NULL
    )
        THROW 51125, 'A published workflow revision is immutable.', 1;
END;
GO

CREATE TRIGGER ATAPUtilities.TR_InputWorkflowRevision_Publication ON ATAPUtilities.InputWorkflowRevision
AFTER INSERT, UPDATE, DELETE AS
BEGIN
    SET NOCOUNT ON;
    IF EXISTS (SELECT 1 FROM deleted WHERE PublishedAtUtc IS NOT NULL)
        THROW 51125, 'A published workflow revision is immutable.', 1;
    IF EXISTS (SELECT 1 FROM deleted) AND EXISTS (SELECT 1 FROM inserted)
       AND (UPDATE(InputWorkflowRevisionId) OR UPDATE(ExpertSystemId) OR UPDATE(InputWorkflowId)
            OR UPDATE(RevisionNumber) OR UPDATE(RecordedAtUtc))
        THROW 51126, 'Revision identity and provenance cannot be changed.', 1;
    IF NOT EXISTS (SELECT 1 FROM inserted WHERE PublishedAtUtc IS NOT NULL) RETURN;

    -- A null condition is the optional default; its ordinal must be strictly last.
    IF EXISTS (
        SELECT 1 FROM inserted AS r
        JOIN ATAPUtilities.InputWorkflowEdge AS e WITH (UPDLOCK,HOLDLOCK)
          ON e.InputWorkflowRevisionId = r.InputWorkflowRevisionId
        JOIN ATAPUtilities.InputWorkflowEdge AS later WITH (UPDLOCK,HOLDLOCK)
          ON later.InputWorkflowRevisionId = e.InputWorkflowRevisionId AND later.SourceNodeId = e.SourceNodeId
         AND later.BranchOrdinal > e.BranchOrdinal
        WHERE r.PublishedAtUtc IS NOT NULL AND e.InputWorkflowConditionId IS NULL
    )
        THROW 51127, 'Only a final branch may be unconditional.', 1;

    DECLARE @RevisionNodes TABLE (NodeId uniqueidentifier NOT NULL PRIMARY KEY);
    DECLARE @RevisionEdges TABLE (FromNodeId uniqueidentifier NOT NULL, ToNodeId uniqueidentifier NOT NULL);
    INSERT @RevisionNodes (NodeId)
    SELECT n.InputWorkflowNodeId FROM inserted AS r
    JOIN ATAPUtilities.InputWorkflowNode AS n WITH (UPDLOCK,HOLDLOCK)
      ON n.InputWorkflowRevisionId = r.InputWorkflowRevisionId
    WHERE r.PublishedAtUtc IS NOT NULL;
    INSERT @RevisionEdges (FromNodeId, ToNodeId)
    SELECT e.SourceNodeId, e.TargetNodeId FROM inserted AS r
    JOIN ATAPUtilities.InputWorkflowEdge AS e WITH (UPDLOCK,HOLDLOCK)
      ON e.InputWorkflowRevisionId = r.InputWorkflowRevisionId
    WHERE r.PublishedAtUtc IS NOT NULL;

    IF EXISTS (
        SELECT 1
        FROM @RevisionEdges AS e
        WHERE NOT EXISTS (SELECT 1 FROM @RevisionNodes AS n WHERE n.NodeId = e.FromNodeId)
           OR NOT EXISTS (SELECT 1 FROM @RevisionNodes AS n WHERE n.NodeId = e.ToNodeId)
    )
        THROW 50000, 'Workflow edge references a node outside the revision.', 1;

    DECLARE @RemainingIn TABLE (NodeId uniqueidentifier PRIMARY KEY, InDegree bigint NOT NULL);
    DECLARE @Ready TABLE (NodeId uniqueidentifier PRIMARY KEY);
    DECLARE @NextReady TABLE (NodeId uniqueidentifier PRIMARY KEY, InDegree bigint NOT NULL);
    INSERT @RemainingIn (NodeId, InDegree)
    SELECT n.NodeId, COUNT_BIG(e.ToNodeId)
    FROM @RevisionNodes AS n
    LEFT JOIN @RevisionEdges AS e ON e.ToNodeId = n.NodeId
    GROUP BY n.NodeId;

    INSERT @Ready (NodeId) SELECT NodeId FROM @RemainingIn WHERE InDegree = 0;
    WHILE EXISTS (SELECT 1 FROM @Ready)
    BEGIN
        DELETE remaining
        FROM @RemainingIn AS remaining
        INNER JOIN @Ready AS ready ON ready.NodeId = remaining.NodeId;

        ;WITH ReleasedEdges AS
        (
            SELECT e.ToNodeId, COUNT_BIG(*) AS ReleasedCount
            FROM @RevisionEdges AS e
            INNER JOIN @Ready AS ready ON ready.NodeId = e.FromNodeId
            GROUP BY e.ToNodeId
        )
        UPDATE remaining
        SET InDegree = remaining.InDegree - edges.ReleasedCount
        OUTPUT inserted.NodeId, inserted.InDegree INTO @NextReady (NodeId, InDegree)
        FROM @RemainingIn AS remaining
        INNER JOIN ReleasedEdges AS edges ON edges.ToNodeId = remaining.NodeId;

        DELETE FROM @Ready;
        INSERT @Ready (NodeId) SELECT NodeId FROM @NextReady WHERE InDegree = 0;
        DELETE FROM @NextReady;
    END;
    IF EXISTS (SELECT 1 FROM @RemainingIn)
        THROW 50000, 'Workflow revision contains a cycle.', 1;
END;
GO

CREATE PROCEDURE ATAPUtilities.PublishInputWorkflowRevision
    @InputWorkflowRevisionId uniqueidentifier
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;
    -- One atomic statement; validation executes under its parent X lock.
    UPDATE ATAPUtilities.InputWorkflowRevision
    SET PublishedAtUtc = SYSUTCDATETIME()
    WHERE InputWorkflowRevisionId = @InputWorkflowRevisionId AND PublishedAtUtc IS NULL;
    IF @@ROWCOUNT <> 1
        THROW 51128, 'No editable workflow revision with this identity.', 1;
END;
GO


GO
-- V00020 materialization. Shared templates record the acting user identity; generated
-- Ace copies bind their own user/organization ownership and owner-scoped run keys.
ALTER TABLE ATAPUtilities.Materializer ADD PublisherCode nvarchar(128) COLLATE Latin1_General_100_BIN2 NOT NULL;
ALTER TABLE ATAPUtilities.Materializer ADD
    CONSTRAINT UQ_Materializer_Publisher_Code UNIQUE(PublisherCode,MaterializerCode),
    CONSTRAINT CK_Materializer_Identity CHECK(MaterializerId=PhiloteId AND DATALENGTH(PublisherCode)>0 AND DATALENGTH(MaterializerCode)>0);
CREATE TABLE ATAPUtilities.MaterializerVersion (
    MaterializerVersionId uniqueidentifier NOT NULL PRIMARY KEY,
    MaterializerId uniqueidentifier NOT NULL REFERENCES ATAPUtilities.Materializer(MaterializerId),
    VersionCode nvarchar(128) COLLATE Latin1_General_100_BIN2 NOT NULL CHECK(DATALENGTH(VersionCode)>0),
    ArtifactSha256 binary(32) NOT NULL,
    RecordedAtUtc datetime2(7) NOT NULL DEFAULT SYSUTCDATETIME(),
    UNIQUE(MaterializerId,VersionCode), UNIQUE(MaterializerId,MaterializerVersionId)
);

CREATE TABLE ATAPUtilities.SpecificationStatus (
    SpecificationStatusId uniqueidentifier NOT NULL PRIMARY KEY,
    PhiloteId uniqueidentifier NOT NULL UNIQUE REFERENCES ATAPUtilities.Philote(PhiloteId),
    PublisherCode nvarchar(128) COLLATE Latin1_General_100_BIN2 NOT NULL,
    SpecificationStatusCode nvarchar(128) COLLATE Latin1_General_100_BIN2 NOT NULL,
    DisplayName nvarchar(256) NOT NULL, Description nvarchar(2048) NULL,
    Ordinal int NOT NULL CHECK(Ordinal>=0),
    CHECK(SpecificationStatusId=PhiloteId AND DATALENGTH(PublisherCode)>0),
    CHECK(SpecificationStatusCode IN(N'Draft',N'Active',N'Retired')),
    UNIQUE(PublisherCode,SpecificationStatusCode)
);

CREATE TABLE ATAPUtilities.EditSession (
    EditSessionId uniqueidentifier NOT NULL PRIMARY KEY,
    MaterializationSpecificationId uniqueidentifier NOT NULL REFERENCES ATAPUtilities.MaterializationSpecification(MaterializationSpecificationId),
    ActingUserId uniqueidentifier NOT NULL,
    OpenedAtUtc datetime2(7) NOT NULL, ClosedAtUtc datetime2(7) NULL,
    EditVersion rowversion, CHECK(ClosedAtUtc IS NULL OR ClosedAtUtc>=OpenedAtUtc),
    UNIQUE(MaterializationSpecificationId,EditSessionId)
);
CREATE TABLE ATAPUtilities.InputBlock (
    InputBlockId uniqueidentifier NOT NULL PRIMARY KEY, MaterializationSpecificationId uniqueidentifier NOT NULL,
    EditSessionId uniqueidentifier NOT NULL, BlockCode nvarchar(128) COLLATE Latin1_General_100_BIN2 NOT NULL,
    CHECK(DATALENGTH(BlockCode)>0), UNIQUE(EditSessionId,BlockCode),
    FOREIGN KEY(MaterializationSpecificationId,EditSessionId)
        REFERENCES ATAPUtilities.EditSession(MaterializationSpecificationId,EditSessionId),
    UNIQUE(MaterializationSpecificationId,InputBlockId)
);
CREATE TABLE ATAPUtilities.InputBlockState (
    InputBlockStateId uniqueidentifier NOT NULL PRIMARY KEY, InputBlockId uniqueidentifier NOT NULL,
    MaterializationSpecificationId uniqueidentifier NOT NULL, ValidFromUtc datetime2(7) NOT NULL,
    ValidToUtc datetime2(7) NULL, RecordedAtUtc datetime2(7) NOT NULL,
    FOREIGN KEY(MaterializationSpecificationId,InputBlockId)
        REFERENCES ATAPUtilities.InputBlock(MaterializationSpecificationId,InputBlockId),
    UNIQUE(MaterializationSpecificationId,InputBlockStateId), UNIQUE(InputBlockId,ValidFromUtc),
    CHECK(ValidToUtc IS NULL OR ValidFromUtc<ValidToUtc)
);
CREATE UNIQUE INDEX UX_InputBlockState_Open ON ATAPUtilities.InputBlockState(InputBlockId) WHERE ValidToUtc IS NULL;

ALTER TABLE ATAPUtilities.MaterializationSpecificationState ADD
    SpecificationStatusId uniqueidentifier NOT NULL REFERENCES ATAPUtilities.SpecificationStatus(SpecificationStatusId),
    InputBlockStateId uniqueidentifier NULL,
    InputWorkflowRevisionId uniqueidentifier NULL REFERENCES ATAPUtilities.InputWorkflowRevision(InputWorkflowRevisionId);
ALTER TABLE ATAPUtilities.MaterializationSpecificationState ADD
    FOREIGN KEY(MaterializationSpecificationId, InputBlockStateId)
        REFERENCES ATAPUtilities.InputBlockState(MaterializationSpecificationId,InputBlockStateId);
ALTER TABLE ATAPUtilities.MaterializationSpecification ADD
    UNIQUE(MaterializationSpecificationId,MaterializerId);
ALTER TABLE ATAPUtilities.MaterializationSpecificationState ADD
    UNIQUE(MaterializationSpecificationId,MaterializationSpecificationStateId);

-- A declared collection defaults to an ordered list; its existing V00010
-- CardinalityShape constraint can explicitly select Set.
CREATE TABLE ATAPUtilities.InputBlockBinding (
    InputBlockStateId uniqueidentifier NOT NULL REFERENCES ATAPUtilities.InputBlockState(InputBlockStateId),
    RuleInputDefinitionId uniqueidentifier NOT NULL REFERENCES ATAPUtilities.RuleInputDefinition(RuleInputDefinitionId),
    InputValueOriginId uniqueidentifier NOT NULL REFERENCES ATAPUtilities.InputValueOrigin(InputValueOriginId),
    IsNull bit NOT NULL, Confidence decimal(6,5) NULL CHECK(Confidence BETWEEN 0 AND 1),
    ProvenanceReference nvarchar(1024) NULL, PRIMARY KEY(InputBlockStateId,RuleInputDefinitionId)
);

CREATE TABLE ATAPUtilities.InputBlockMember (
    InputBlockStateId uniqueidentifier NOT NULL, RuleInputDefinitionId uniqueidentifier NOT NULL,
    MemberOrdinal int NOT NULL CHECK(MemberOrdinal>=1), ValueTypeId uniqueidentifier NOT NULL,
    StorageKindCode varchar(16) NOT NULL,
    BitValue bit NULL,
    Int64Value bigint NULL,
    DecimalValue decimal(38,12) NULL,
    TextValue nvarchar(4000) NULL,
    GuidValue uniqueidentifier NULL,
    DateTimeUtcValue datetime2(7) NULL,
    DurationTicksValue bigint NULL,
    JsonValue nvarchar(max) NULL,
    SecretName nvarchar(256) NULL,
    PRIMARY KEY(InputBlockStateId,RuleInputDefinitionId,MemberOrdinal),
    FOREIGN KEY(InputBlockStateId,RuleInputDefinitionId) REFERENCES ATAPUtilities.InputBlockBinding(InputBlockStateId,RuleInputDefinitionId),
    FOREIGN KEY(ValueTypeId,StorageKindCode) REFERENCES ATAPUtilities.ValueType(ValueTypeId,StorageKindCode),
    CHECK (CASE WHEN BitValue IS NULL THEN 0 ELSE 1 END
         + CASE WHEN Int64Value IS NULL THEN 0 ELSE 1 END
         + CASE WHEN DecimalValue IS NULL THEN 0 ELSE 1 END
         + CASE WHEN TextValue IS NULL THEN 0 ELSE 1 END
         + CASE WHEN GuidValue IS NULL THEN 0 ELSE 1 END
         + CASE WHEN DateTimeUtcValue IS NULL THEN 0 ELSE 1 END
         + CASE WHEN DurationTicksValue IS NULL THEN 0 ELSE 1 END
         + CASE WHEN JsonValue IS NULL THEN 0 ELSE 1 END
         + CASE WHEN SecretName IS NULL THEN 0 ELSE 1 END = 1),
    CHECK (SecretName IS NOT NULL OR (StorageKindCode='Bit' AND BitValue IS NOT NULL)
        OR (StorageKindCode='Int64' AND Int64Value IS NOT NULL)
        OR (StorageKindCode='Decimal' AND DecimalValue IS NOT NULL)
        OR (StorageKindCode='Text' AND TextValue IS NOT NULL)
        OR (StorageKindCode='Guid' AND GuidValue IS NOT NULL)
        OR (StorageKindCode='DateTimeUtc' AND DateTimeUtcValue IS NOT NULL)
        OR (StorageKindCode='Duration' AND DurationTicksValue IS NOT NULL)
        OR (StorageKindCode='Json' AND JsonValue IS NOT NULL)),
    CHECK (SecretName IS NULL OR DATALENGTH(SecretName)>0),
    CHECK (JsonValue IS NULL OR ISJSON(JsonValue)=1)
);
CREATE TABLE ATAPUtilities.Materialization (
    MaterializationId uniqueidentifier NOT NULL PRIMARY KEY,
    PhiloteId uniqueidentifier NOT NULL UNIQUE REFERENCES ATAPUtilities.Philote(PhiloteId),
    MaterializationSpecificationId uniqueidentifier NOT NULL, MaterializationSpecificationStateId uniqueidentifier NOT NULL,
    MaterializerId uniqueidentifier NOT NULL, MaterializerVersionId uniqueidentifier NOT NULL, AsOfUtc datetime2(7) NOT NULL,
    IsFrozen bit NOT NULL DEFAULT 0, ActingUserId uniqueidentifier NOT NULL, InputWorkflowRevisionId uniqueidentifier NULL REFERENCES ATAPUtilities.InputWorkflowRevision(InputWorkflowRevisionId),
    EffectiveDefinition varbinary(max) NOT NULL, EffectiveDefinitionSha256 binary(32) NOT NULL,
    NormalizedInput varbinary(max) NOT NULL, NormalizedInputSha256 binary(32) NOT NULL,
    RequestedAtUtc datetime2(7) NOT NULL, CompletedAtUtc datetime2(7) NULL,
    MaterializationStatusId uniqueidentifier NOT NULL REFERENCES ATAPUtilities.MaterializationStatus(MaterializationStatusId),
    CHECK(MaterializationId=PhiloteId), CHECK(CompletedAtUtc IS NULL OR RequestedAtUtc<=CompletedAtUtc),
    CHECK(HASHBYTES('SHA2_256',EffectiveDefinition)=EffectiveDefinitionSha256 AND HASHBYTES('SHA2_256',NormalizedInput)=NormalizedInputSha256),
    FOREIGN KEY(MaterializationSpecificationId, MaterializationSpecificationStateId)
        REFERENCES ATAPUtilities.MaterializationSpecificationState(MaterializationSpecificationId,MaterializationSpecificationStateId),
    FOREIGN KEY(MaterializationSpecificationId, MaterializerId)
        REFERENCES ATAPUtilities.MaterializationSpecification(MaterializationSpecificationId,MaterializerId),
    FOREIGN KEY(MaterializerId,MaterializerVersionId) REFERENCES ATAPUtilities.MaterializerVersion(MaterializerId,MaterializerVersionId),
    UNIQUE(MaterializationId,MaterializationSpecificationId), UNIQUE(MaterializationId,InputWorkflowRevisionId),
    -- The shared template has no owner partition. V00120 supplies the Ace owner-scoped
    -- equivalent instead of copying this shared-only unique constraint verbatim.
    CONSTRAINT UQ_Materialization_SharedRun UNIQUE(MaterializationSpecificationId,EffectiveDefinitionSha256,NormalizedInputSha256)
);
CREATE TABLE ATAPUtilities.MaterializationRuleBinding (
    MaterializationRuleBindingId uniqueidentifier NOT NULL PRIMARY KEY DEFAULT NEWID(),
    MaterializationId uniqueidentifier NOT NULL REFERENCES ATAPUtilities.Materialization(MaterializationId),
    RuleId uniqueidentifier NOT NULL REFERENCES ATAPUtilities.[Rule](RuleId),
    RuleVariantId uniqueidentifier NOT NULL REFERENCES ATAPUtilities.RuleVariant(RuleVariantId),
    RuleVariantStateId uniqueidentifier NOT NULL REFERENCES ATAPUtilities.RuleVariantState(RuleVariantStateId),
    BuildSetRuleSetOccurrenceId uniqueidentifier NOT NULL REFERENCES ATAPUtilities.BuildSetRuleSetOccurrence(BuildSetRuleSetOccurrenceId),
    RuleSetRuleOccurrenceId uniqueidentifier NOT NULL REFERENCES ATAPUtilities.RuleSetRuleOccurrence(RuleSetRuleOccurrenceId),
    BuildSetOrdinal int NOT NULL, RuleSetOrdinal int NOT NULL, MembershipRoleCode varchar(16) NOT NULL,
    PrecedenceRank bigint NOT NULL, ResolutionDisposition varchar(16) NOT NULL,
    UNIQUE(MaterializationId,BuildSetRuleSetOccurrenceId,RuleSetRuleOccurrenceId),
    CHECK(PrecedenceRank>=1 AND ResolutionDisposition IN ('Selected','Suppressed','Shadowed'))
);
CREATE TABLE ATAPUtilities.MaterializationInputValue (
    MaterializationInputValueId uniqueidentifier NOT NULL PRIMARY KEY DEFAULT NEWID(),
    MaterializationId uniqueidentifier NOT NULL REFERENCES ATAPUtilities.Materialization(MaterializationId),
    RuleInputDefinitionId uniqueidentifier NOT NULL, ValueTypeId uniqueidentifier NOT NULL, StorageKindCode varchar(16) NOT NULL,
    InputNormalizationContractId uniqueidentifier NOT NULL REFERENCES ATAPUtilities.InputNormalizationContract(InputNormalizationContractId),
    InputValueOriginId uniqueidentifier NOT NULL REFERENCES ATAPUtilities.InputValueOrigin(InputValueOriginId),
    InputShape varchar(8) NOT NULL CHECK(InputShape IN ('Scalar','List','Set')), IsNull bit NOT NULL,
    -- Ordinal zero is the binding header; it distinguishes null and empty collections.
    MemberOrdinal int NOT NULL CHECK(MemberOrdinal>=0), Confidence decimal(6,5) NULL, ProvenanceReference nvarchar(1024) NULL,
    BitValue bit NULL,
    Int64Value bigint NULL,
    DecimalValue decimal(38,12) NULL,
    TextValue nvarchar(4000) NULL,
    GuidValue uniqueidentifier NULL,
    DateTimeUtcValue datetime2(7) NULL,
    DurationTicksValue bigint NULL,
    JsonValue nvarchar(max) NULL,
    SecretName nvarchar(256) NULL,
    FOREIGN KEY(RuleInputDefinitionId) REFERENCES ATAPUtilities.RuleInputDefinition(RuleInputDefinitionId),
    FOREIGN KEY(ValueTypeId,StorageKindCode) REFERENCES ATAPUtilities.ValueType(ValueTypeId,StorageKindCode),
    UNIQUE(MaterializationId,RuleInputDefinitionId,MemberOrdinal)
);
CREATE TABLE ATAPUtilities.MaterializationAttempt (
    MaterializationAttemptId uniqueidentifier NOT NULL PRIMARY KEY, MaterializationId uniqueidentifier NOT NULL REFERENCES ATAPUtilities.Materialization(MaterializationId),
    AttemptOrdinal int NOT NULL CHECK(AttemptOrdinal>=1), StartedAtUtc datetime2(7) NOT NULL, EndedAtUtc datetime2(7) NULL,
    MaterializationStatusId uniqueidentifier NOT NULL REFERENCES ATAPUtilities.MaterializationStatus(MaterializationStatusId),
    DiagnosticsSha256 binary(32) NULL, CHECK(EndedAtUtc IS NULL OR EndedAtUtc>=StartedAtUtc),
    UNIQUE(MaterializationId,AttemptOrdinal)
);
CREATE TABLE ATAPUtilities.MaterializationNodeState (
    MaterializationNodeStateId uniqueidentifier NOT NULL PRIMARY KEY,
    MaterializationId uniqueidentifier NOT NULL, InputWorkflowRevisionId uniqueidentifier NOT NULL, InputWorkflowNodeId uniqueidentifier NOT NULL,
    OccurredAtUtc datetime2(7) NOT NULL, StateCode nvarchar(128) NOT NULL, DiagnosticReference nvarchar(1024) NULL,
    FOREIGN KEY(MaterializationId,InputWorkflowRevisionId) REFERENCES ATAPUtilities.Materialization(MaterializationId,InputWorkflowRevisionId),
    FOREIGN KEY(InputWorkflowRevisionId,InputWorkflowNodeId) REFERENCES ATAPUtilities.InputWorkflowNode(InputWorkflowRevisionId,InputWorkflowNodeId)
);
CREATE TABLE ATAPUtilities.DirtyWorkItem (
    DirtyWorkItemId uniqueidentifier NOT NULL PRIMARY KEY, MaterializationId uniqueidentifier NOT NULL REFERENCES ATAPUtilities.Materialization(MaterializationId),
    RuleDependencyEdgeId uniqueidentifier NOT NULL REFERENCES ATAPUtilities.RuleDependencyEdge(RuleDependencyEdgeId),
    CauseInputDefinitionId uniqueidentifier NOT NULL REFERENCES ATAPUtilities.RuleInputDefinition(RuleInputDefinitionId),
    RecordedAtUtc datetime2(7) NOT NULL, ProcessedAtUtc datetime2(7) NULL,
    CHECK(ProcessedAtUtc IS NULL OR ProcessedAtUtc>=RecordedAtUtc)
);

GO
-- The binding header distinguishes omitted, explicit null and present-but-empty.
-- Per-member JSON uses SQL Server's typed serializer (preserving UTF-16 code
-- units and explicit JSON string contents under identity-v1 normalization).
CREATE VIEW ATAPUtilities.MaterializationPreparedMember AS
SELECT m.*, CONVERT(varbinary(max),j.MemberText) AS MemberBytes,
       CONVERT(binary(32),HASHBYTES('SHA2_256',j.MemberText)) AS MemberHash
FROM ATAPUtilities.InputBlockMember AS m
CROSS APPLY (SELECT m.BitValue, m.Int64Value, m.DecimalValue, m.TextValue, m.GuidValue, m.DateTimeUtcValue, m.DurationTicksValue, m.JsonValue, m.SecretName
             FOR JSON PATH, INCLUDE_NULL_VALUES, WITHOUT_ARRAY_WRAPPER) AS j(MemberText);
GO
CREATE PROCEDURE ATAPUtilities.ResolveMaterializationInputSnapshot
    @SpecificationId uniqueidentifier, @AsOfUtc datetime2(7), @BlockStateId uniqueidentifier,
    @Rules nvarchar(max) OUTPUT, @Definitions nvarchar(max) OUTPUT, @Inputs nvarchar(max) OUTPUT
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @build uniqueidentifier, @executor uniqueidentifier;
    SELECT @build=BuildSetId,@executor=MaterializerId FROM ATAPUtilities.MaterializationSpecification WHERE MaterializationSpecificationId=@SpecificationId;
    IF @BlockStateId IS NOT NULL AND NOT EXISTS(
        SELECT 1 FROM ATAPUtilities.InputBlockState WHERE InputBlockStateId=@BlockStateId
        AND MaterializationSpecificationId=@SpecificationId AND ValidFromUtc<=@AsOfUtc AND (ValidToUtc IS NULL OR @AsOfUtc<ValidToUtc))
        THROW 55601,'Input block is outside the specification or the requested interval.',1;
    DECLARE @resolved TABLE (
        RuleId uniqueidentifier, RuleVariantId uniqueidentifier, RuleVariantStateId uniqueidentifier,
        MembershipRoleCode varchar(16), ResolutionDisposition varchar(16), PrecedenceRank bigint,
        BuildSetId uniqueidentifier, BuildSetRuleSetOccurrenceId uniqueidentifier, BuildSetOrdinal int,
        RuleSetId uniqueidentifier, RuleSetRuleOccurrenceId uniqueidentifier, RuleSetOrdinal int
    );
    INSERT @resolved EXEC ATAPUtilities.ResolveBuildSetRulesAsOf @build,@AsOfUtc;
    IF EXISTS(SELECT 1 FROM @resolved r JOIN ATAPUtilities.[Rule] sourceRule ON sourceRule.RuleId=r.RuleId
        WHERE r.ResolutionDisposition='Selected' AND NOT EXISTS(SELECT 1 FROM ATAPUtilities.MaterializerRuleKind k
               WHERE k.MaterializerId=@executor AND k.RuleKindId=sourceRule.RuleKindId))
        THROW 55602,'Selected executor is incompatible with a resolved RuleKind.',1;
    SELECT DISTINCT d.RuleInputDefinitionId,d.ValueTypeId,d.StorageKindCode,d.InputCode,d.Ordinal,d.AllowsNull,d.IsRequired,
           d.SecretPolicyCode,d.InputNormalizationContractId,
           st.MinimumCardinality,st.MaximumCardinality,el.ElementValueTypeId,
           CASE WHEN st.CollectionShapeCode=N'Set' THEN 'Set' WHEN v.IsCollection=1 THEN 'List' ELSE 'Scalar' END AS InputShape
    INTO #Definitions
    FROM @resolved r JOIN ATAPUtilities.RuleVariantInputDefinition vi ON vi.RuleVariantId=r.RuleVariantId
    JOIN ATAPUtilities.RuleInputDefinition d ON d.RuleInputDefinitionId=vi.RuleInputDefinitionId
    JOIN ATAPUtilities.ValueType v ON v.ValueTypeId=d.ValueTypeId
    LEFT JOIN ATAPUtilities.RuleValueConstraint st ON st.RuleInputDefinitionId=d.RuleInputDefinitionId AND st.ConstraintKindCode='CardinalityShape'
    LEFT JOIN ATAPUtilities.RuleValueConstraint el ON el.RuleInputDefinitionId=d.RuleInputDefinitionId AND el.ConstraintKindCode='ElementType'
    WHERE r.ResolutionDisposition='Selected';
    IF EXISTS(SELECT 1 FROM #Definitions d WHERE d.IsRequired=1 AND NOT EXISTS (
        SELECT 1 FROM ATAPUtilities.InputBlockBinding b WHERE b.InputBlockStateId=@BlockStateId AND b.RuleInputDefinitionId=d.RuleInputDefinitionId))
        THROW 55603,'A required effective input has no binding.',1;
    IF EXISTS(SELECT 1 FROM ATAPUtilities.InputBlockBinding b LEFT JOIN #Definitions d ON d.RuleInputDefinitionId=b.RuleInputDefinitionId
        WHERE b.InputBlockStateId=@BlockStateId AND (d.RuleInputDefinitionId IS NULL OR (b.IsNull=1 AND d.AllowsNull=0)))
        THROW 55604,'Binding has no effective declaration or its value cannot be null.',1;
    IF EXISTS(SELECT 1 FROM ATAPUtilities.InputBlockBinding b JOIN #Definitions d ON d.RuleInputDefinitionId=b.RuleInputDefinitionId
        CROSS APPLY(SELECT COUNT_BIG(*) AS n,MAX(MemberOrdinal) AS lastOrdinal FROM ATAPUtilities.InputBlockMember m
            WHERE m.InputBlockStateId=b.InputBlockStateId AND m.RuleInputDefinitionId=b.RuleInputDefinitionId) x
        WHERE b.InputBlockStateId=@BlockStateId AND ((b.IsNull=1 AND x.n<>0) OR (b.IsNull=0 AND d.InputShape='Scalar' AND x.n<>1)
            OR (b.IsNull=0 AND (x.n<d.MinimumCardinality OR x.n>d.MaximumCardinality))
            OR (x.n>0 AND x.n<>x.lastOrdinal)))
        THROW 55605,'Input cardinality or member ordinal is invalid.',1;
    IF EXISTS(SELECT 1 FROM ATAPUtilities.InputBlockMember m JOIN #Definitions d ON d.RuleInputDefinitionId=m.RuleInputDefinitionId
        WHERE m.InputBlockStateId=@BlockStateId AND (m.ValueTypeId<>COALESCE(d.ElementValueTypeId,d.ValueTypeId)
            OR (d.SecretPolicyCode='SecretReferenceOnly' AND m.SecretName IS NULL)
            OR (d.SecretPolicyCode<>'SecretReferenceOnly' AND m.SecretName IS NOT NULL)
            OR d.InputNormalizationContractId<>'80000000-0000-0000-0000-000000000101'))
        THROW 55606,'Input requires an unsupported normalization or secret representation.',1;
    IF EXISTS(SELECT 1 FROM ATAPUtilities.MaterializationPreparedMember m JOIN #Definitions d ON d.RuleInputDefinitionId=m.RuleInputDefinitionId
        WHERE m.InputBlockStateId=@BlockStateId AND d.InputShape='Set'
        GROUP BY m.RuleInputDefinitionId,m.MemberHash,DATALENGTH(m.MemberBytes),m.MemberBytes HAVING COUNT_BIG(*)>1)
        THROW 55607,'Explicitly declared sets reject duplicate normalized members.',1;
    SELECT @Rules=(SELECT r.*,s.ExecutorContractCode,s.NormalizedBody,
        JSON_QUERY((SELECT c.RuleCompositionId,c.Position,c.RulePrimitiveId,c.BoundInputsJson
            FROM ATAPUtilities.RuleComposition c WHERE c.RuleId=r.RuleId ORDER BY c.Position FOR JSON PATH, INCLUDE_NULL_VALUES)) AS Composition,
        JSON_QUERY((SELECT od.* FROM ATAPUtilities.RuleVariantOutputDefinition vo
            JOIN ATAPUtilities.RuleOutputDefinition od ON od.RuleOutputDefinitionId=vo.RuleOutputDefinitionId
            WHERE vo.RuleVariantId=r.RuleVariantId ORDER BY od.RuleOutputDefinitionId FOR JSON PATH, INCLUDE_NULL_VALUES)) AS Outputs,
        JSON_QUERY((SELECT edge.RuleDependencyEdgeId,edge.PrerequisiteRuleId,edge.DependentRuleId,
                    port.RuleOutputInputBindingId,port.RuleOutputDefinitionId,port.RuleInputDefinitionId
            FROM ATAPUtilities.RuleDependencyEdge edge LEFT JOIN ATAPUtilities.RuleOutputInputBinding port
                ON port.RuleDependencyEdgeId=edge.RuleDependencyEdgeId
            WHERE edge.PrerequisiteRuleId=r.RuleId AND EXISTS(SELECT 1 FROM @resolved dest
                WHERE dest.RuleId=edge.DependentRuleId AND dest.ResolutionDisposition='Selected')
            ORDER BY edge.RuleDependencyEdgeId,port.RuleOutputInputBindingId FOR JSON PATH, INCLUDE_NULL_VALUES)) AS Dependencies
        FROM @resolved r
        JOIN ATAPUtilities.RuleVariantState s ON s.RuleVariantStateId=r.RuleVariantStateId
        ORDER BY r.RuleId,r.PrecedenceRank FOR JSON PATH, INCLUDE_NULL_VALUES);
    SELECT @Definitions=(SELECT d.*,JSON_QUERY((SELECT c.* FROM ATAPUtilities.RuleValueConstraint c
         WHERE c.RuleInputDefinitionId=d.RuleInputDefinitionId ORDER BY c.RuleValueConstraintId
         FOR JSON PATH, INCLUDE_NULL_VALUES)) AS Constraints
         FROM #Definitions d ORDER BY d.RuleInputDefinitionId FOR JSON PATH, INCLUDE_NULL_VALUES);
    -- Codec 1: fixed-order UTF-16LE JSON. Per-member ordering for sets is digest,
    -- length and exact bytes; ordered lists retain their semantic ordinal.
    SELECT @Inputs=(SELECT b.RuleInputDefinitionId,d.ValueTypeId,d.InputShape,b.IsNull,
        JSON_QUERY((SELECT m.BitValue, m.Int64Value, m.DecimalValue, m.TextValue, m.GuidValue, m.DateTimeUtcValue, m.DurationTicksValue, m.JsonValue, m.SecretName FROM ATAPUtilities.MaterializationPreparedMember m
            WHERE m.InputBlockStateId=b.InputBlockStateId AND m.RuleInputDefinitionId=b.RuleInputDefinitionId
            ORDER BY CASE WHEN d.InputShape<>'Set' THEN m.MemberOrdinal END,
                     CASE WHEN d.InputShape='Set' THEN m.MemberHash END,
                     CASE WHEN d.InputShape='Set' THEN DATALENGTH(m.MemberBytes) END,
                     CASE WHEN d.InputShape='Set' THEN m.MemberBytes END
            FOR JSON PATH, INCLUDE_NULL_VALUES)) AS Members
        FROM ATAPUtilities.InputBlockBinding b JOIN #Definitions d ON d.RuleInputDefinitionId=b.RuleInputDefinitionId
        WHERE b.InputBlockStateId=@BlockStateId ORDER BY b.RuleInputDefinitionId FOR JSON PATH, INCLUDE_NULL_VALUES);
END;
GO
CREATE TRIGGER ATAPUtilities.TR_RuleValueConstraint_MaterializationScope ON ATAPUtilities.RuleValueConstraint AFTER INSERT AS
BEGIN
    SET NOCOUNT ON;
    IF EXISTS(SELECT 1 FROM inserted i JOIN ATAPUtilities.RuleInputDefinition d ON d.RuleInputDefinitionId=i.RuleInputDefinitionId
        JOIN ATAPUtilities.ValueType v ON v.ValueTypeId=d.ValueTypeId
        WHERE i.ConstraintKindCode IN('ElementType','CardinalityShape') AND v.IsCollection=0)
        THROW 55609,'Only a declared collection can specify set semantics.',1;
    IF EXISTS(SELECT 1 FROM inserted i JOIN ATAPUtilities.InputBlockBinding b WITH(UPDLOCK,HOLDLOCK)
        ON b.RuleInputDefinitionId=i.RuleInputDefinitionId)
        THROW 55610,'Declare set semantics before binding an input.',1;
END;
GO
CREATE TRIGGER ATAPUtilities.TR_SpecificationState_Binding ON ATAPUtilities.MaterializationSpecificationState
AFTER INSERT, UPDATE AS
BEGIN
    SET NOCOUNT ON;
    IF EXISTS(SELECT 1 FROM deleted) AND (UPDATE(SpecificationStatusId) OR UPDATE(InputBlockStateId) OR UPDATE(InputWorkflowRevisionId))
        THROW 55611,'Specification status and bindings are immutable once recorded.',1;
    IF EXISTS(SELECT 1 FROM inserted s JOIN ATAPUtilities.PhiloteValidityPeriod p WITH(UPDLOCK,HOLDLOCK)
        ON p.PhiloteValidityPeriodId=s.PhiloteValidityPeriodId WHERE s.ValidFromUtc<p.ValidFromUtc
        OR (p.ValidToUtc IS NOT NULL AND (s.ValidToUtc IS NULL OR s.ValidToUtc>p.ValidToUtc)))
        THROW 55612,'State interval must fit within its own Philote period.',1;
    IF EXISTS(SELECT 1 FROM inserted i JOIN ATAPUtilities.MaterializationSpecificationState s WITH(UPDLOCK,HOLDLOCK)
        ON s.MaterializationSpecificationId=i.MaterializationSpecificationId
        JOIN ATAPUtilities.SpecificationStatus st ON st.SpecificationStatusId=s.SpecificationStatusId AND st.SpecificationStatusCode='Retired'
        JOIN ATAPUtilities.MaterializationSpecificationState later WITH(UPDLOCK,HOLDLOCK)
          ON later.MaterializationSpecificationId=s.MaterializationSpecificationId AND later.ValidFromUtc>s.ValidFromUtc)
        THROW 55613,'Retirement is terminal for this specification revision.',1;
    IF EXISTS(SELECT 1 FROM inserted i JOIN ATAPUtilities.SpecificationStatus st ON st.SpecificationStatusId=i.SpecificationStatusId
        JOIN ATAPUtilities.InputWorkflowRevision w WITH(UPDLOCK,HOLDLOCK) ON w.InputWorkflowRevisionId=i.InputWorkflowRevisionId
        WHERE st.SpecificationStatusCode='Active' AND (w.PublishedAtUtc IS NULL OR w.PublishedAtUtc>i.ValidFromUtc))
        THROW 55614,'Only an already published workflow revision can be activated.',1;
    DECLARE @spec uniqueidentifier,@block uniqueidentifier,@asOf datetime2(7),@r nvarchar(max),@d nvarchar(max),@v nvarchar(max);
    DECLARE newlyActive CURSOR LOCAL FAST_FORWARD FOR
        SELECT i.MaterializationSpecificationId,i.InputBlockStateId,i.ValidFromUtc FROM inserted i
        JOIN ATAPUtilities.SpecificationStatus st ON st.SpecificationStatusId=i.SpecificationStatusId
        WHERE st.SpecificationStatusCode='Active' AND NOT EXISTS (
            SELECT 1 FROM deleted old WHERE old.MaterializationSpecificationStateId=i.MaterializationSpecificationStateId);
    OPEN newlyActive; FETCH NEXT FROM newlyActive INTO @spec,@block,@asOf;
    WHILE @@FETCH_STATUS=0
    BEGIN
        EXEC ATAPUtilities.ResolveMaterializationInputSnapshot @spec,@asOf,@block,@r OUTPUT,@d OUTPUT,@v OUTPUT;
        FETCH NEXT FROM newlyActive INTO @spec,@block,@asOf;
    END;
    CLOSE newlyActive; DEALLOCATE newlyActive;
END;
GO
CREATE TRIGGER ATAPUtilities.TR_PhilotePeriod_SpecificationContainment ON ATAPUtilities.PhiloteValidityPeriod
AFTER UPDATE AS
BEGIN
    IF EXISTS(SELECT 1 FROM inserted p JOIN ATAPUtilities.MaterializationSpecificationState s WITH(UPDLOCK,HOLDLOCK)
        ON s.PhiloteValidityPeriodId=p.PhiloteValidityPeriodId WHERE s.ValidFromUtc<p.ValidFromUtc
        OR (p.ValidToUtc IS NOT NULL AND (s.ValidToUtc IS NULL OR s.ValidToUtc>p.ValidToUtc)))
        THROW 55615,'Period correction would exclude existing specification state history.',1;
END;
GO
CREATE TRIGGER ATAPUtilities.TR_InputBlockState_History ON ATAPUtilities.InputBlockState
AFTER INSERT, UPDATE, DELETE AS
BEGIN
    SET NOCOUNT ON;
    IF EXISTS(SELECT InputBlockStateId FROM deleted EXCEPT SELECT InputBlockStateId FROM inserted)
        OR (EXISTS(SELECT 1 FROM deleted) AND (UPDATE(InputBlockStateId) OR UPDATE(InputBlockId) OR UPDATE(MaterializationSpecificationId)
            OR UPDATE(RecordedAtUtc) OR UPDATE(ValidFromUtc)))
        OR EXISTS(SELECT 1 FROM deleted d JOIN inserted i ON i.InputBlockStateId=d.InputBlockStateId WHERE d.ValidToUtc IS NOT NULL OR i.ValidToUtc IS NULL)
        THROW 55616,'Input block states only append or close.',1;
    IF EXISTS(SELECT 1 FROM inserted i JOIN ATAPUtilities.InputBlockState s WITH(UPDLOCK,HOLDLOCK) ON s.InputBlockId=i.InputBlockId
        AND s.InputBlockStateId<>i.InputBlockStateId AND (s.ValidToUtc IS NULL OR i.ValidFromUtc<s.ValidToUtc)
        AND (i.ValidToUtc IS NULL OR s.ValidFromUtc<i.ValidToUtc))
        THROW 55617,'Input block state intervals overlap.',1;
END;
GO

CREATE PROCEDURE ATAPUtilities.RequestMaterialization
    @MaterializationSpecificationId uniqueidentifier, @MaterializerVersionId uniqueidentifier,
    @AsOfUtc datetime2(7), @ActingUserId uniqueidentifier, @RequestedStatusId uniqueidentifier,
    @MaterializationId uniqueidentifier OUTPUT, @InputBlockStateId uniqueidentifier=NULL
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;
    SET TRANSACTION ISOLATION LEVEL SERIALIZABLE;
    BEGIN TRY
        BEGIN TRANSACTION;
        DECLARE @state uniqueidentifier,@executor uniqueidentifier,@build uniqueidentifier,@workflow uniqueidentifier,
                @versionCode nvarchar(128),@artifact binary(32),@ruleJson nvarchar(max),@defJson nvarchar(max),@inputJson nvarchar(max),
                @definition varbinary(max),@values varbinary(max),@defHash binary(32),@inputHash binary(32),@now datetime2(7)=SYSUTCDATETIME();
        SELECT @state=s.MaterializationSpecificationStateId,@executor=ms.MaterializerId,@build=ms.BuildSetId,
               @workflow=s.InputWorkflowRevisionId,@InputBlockStateId=COALESCE(@InputBlockStateId,s.InputBlockStateId)
        FROM ATAPUtilities.MaterializationSpecification ms WITH(UPDLOCK,HOLDLOCK)
        JOIN ATAPUtilities.MaterializationSpecificationState s ON s.MaterializationSpecificationId=ms.MaterializationSpecificationId
        JOIN ATAPUtilities.SpecificationStatus st ON st.SpecificationStatusId=s.SpecificationStatusId
        WHERE ms.MaterializationSpecificationId=@MaterializationSpecificationId AND st.SpecificationStatusCode='Active'
          AND s.ValidFromUtc<=@AsOfUtc AND (s.ValidToUtc IS NULL OR @AsOfUtc<s.ValidToUtc);
        SELECT @versionCode=VersionCode,@artifact=ArtifactSha256 FROM ATAPUtilities.MaterializerVersion
        WHERE MaterializerId=@executor AND MaterializerVersionId=@MaterializerVersionId;
        IF @state IS NULL OR @versionCode IS NULL OR @ActingUserId IS NULL OR NOT EXISTS(
            SELECT 1 FROM ATAPUtilities.MaterializationStatus WHERE MaterializationStatusId=@RequestedStatusId AND MaterializationStatusCode='Requested')
            THROW 55620,'An active specification, its exact executor version, actor and requested status are required.',1;
        EXEC ATAPUtilities.ResolveMaterializationInputSnapshot @MaterializationSpecificationId,@AsOfUtc,@InputBlockStateId,
            @ruleJson OUTPUT,@defJson OUTPUT,@inputJson OUTPUT;
        SET @definition=CONVERT(varbinary(max),(SELECT 1 AS Codec,@build AS BuildSetId,@executor AS MaterializerId,
            @MaterializerVersionId AS MaterializerVersionId,@versionCode AS VersionCode,CONVERT(varchar(64),@artifact,2) AS ArtifactSha256,
            @workflow AS InputWorkflowRevisionId,JSON_QUERY(@ruleJson) AS RuleBindings,JSON_QUERY(@defJson) AS Declarations
            FOR JSON PATH, INCLUDE_NULL_VALUES, WITHOUT_ARRAY_WRAPPER));
        SET @values=CONVERT(varbinary(max),(SELECT 1 AS Codec,JSON_QUERY(@inputJson) AS Inputs FOR JSON PATH, WITHOUT_ARRAY_WRAPPER));
        SET @defHash=HASHBYTES('SHA2_256',@definition); SET @inputHash=HASHBYTES('SHA2_256',@values);
        SET @MaterializationId=NULL;
        SELECT @MaterializationId=MaterializationId FROM ATAPUtilities.Materialization WITH(UPDLOCK,HOLDLOCK,INDEX(UQ_Materialization_SharedRun))
        WHERE MaterializationSpecificationId=@MaterializationSpecificationId AND EffectiveDefinitionSha256=@defHash AND NormalizedInputSha256=@inputHash;
        IF @MaterializationId IS NOT NULL
        BEGIN
            IF NOT EXISTS(SELECT 1 FROM ATAPUtilities.Materialization WHERE MaterializationId=@MaterializationId AND IsFrozen=1
                AND DATALENGTH(EffectiveDefinition)=DATALENGTH(@definition) AND EffectiveDefinition=@definition
                AND DATALENGTH(NormalizedInput)=DATALENGTH(@values) AND NormalizedInput=@values)
                THROW 55621,'Run digest collision with different frozen content.',1;
            COMMIT;
            RETURN;
        END;
        SET @MaterializationId=NEWID();
        INSERT ATAPUtilities.Philote(PhiloteId) VALUES(@MaterializationId);
        DECLARE @period uniqueidentifier=NEWID();
        EXEC ATAPUtilities.CreateFirstPhiloteValidityPeriod @MaterializationId,@period,@now,NULL;
        INSERT ATAPUtilities.Materialization(MaterializationId,PhiloteId,MaterializationSpecificationId,MaterializationSpecificationStateId,
            MaterializerId,MaterializerVersionId,AsOfUtc,ActingUserId,InputWorkflowRevisionId,EffectiveDefinition,EffectiveDefinitionSha256,
            NormalizedInput,NormalizedInputSha256,RequestedAtUtc,MaterializationStatusId)
        VALUES(@MaterializationId,@MaterializationId,@MaterializationSpecificationId,@state,@executor,@MaterializerVersionId,@AsOfUtc,
            @ActingUserId,@workflow,@definition,@defHash,@values,@inputHash,@now,@RequestedStatusId);
        INSERT ATAPUtilities.MaterializationRuleBinding(MaterializationId,RuleId,RuleVariantId,RuleVariantStateId,BuildSetRuleSetOccurrenceId,
            RuleSetRuleOccurrenceId,BuildSetOrdinal,RuleSetOrdinal,MembershipRoleCode,PrecedenceRank,ResolutionDisposition)
        SELECT @MaterializationId,RuleId,RuleVariantId,RuleVariantStateId,BuildSetRuleSetOccurrenceId,RuleSetRuleOccurrenceId,
            BuildSetOrdinal,RuleSetOrdinal,MembershipRoleCode,PrecedenceRank,ResolutionDisposition
        FROM OPENJSON(@ruleJson) WITH(RuleId uniqueidentifier,RuleVariantId uniqueidentifier,RuleVariantStateId uniqueidentifier,
            BuildSetRuleSetOccurrenceId uniqueidentifier,RuleSetRuleOccurrenceId uniqueidentifier,BuildSetOrdinal int,RuleSetOrdinal int,
            MembershipRoleCode varchar(16),PrecedenceRank bigint,ResolutionDisposition varchar(16));
        INSERT ATAPUtilities.MaterializationInputValue(MaterializationId,RuleInputDefinitionId,ValueTypeId,StorageKindCode,
            InputNormalizationContractId,InputValueOriginId,InputShape,IsNull,MemberOrdinal,Confidence,ProvenanceReference,
            BitValue,Int64Value,DecimalValue,TextValue,GuidValue,DateTimeUtcValue,DurationTicksValue,JsonValue,SecretName)
        SELECT @MaterializationId,b.RuleInputDefinitionId,COALESCE(x.ValueTypeId,d.ValueTypeId),COALESCE(x.StorageKindCode,d.StorageKindCode),d.InputNormalizationContractId,b.InputValueOriginId,
            d.InputShape,b.IsNull,x.MemberOrdinal,b.Confidence,b.ProvenanceReference,x.BitValue,x.Int64Value,x.DecimalValue,x.TextValue,x.GuidValue,x.DateTimeUtcValue,x.DurationTicksValue,x.JsonValue,x.SecretName
        FROM ATAPUtilities.InputBlockBinding b
        JOIN OPENJSON(@defJson) WITH(RuleInputDefinitionId uniqueidentifier,ValueTypeId uniqueidentifier,StorageKindCode varchar(16),
            InputNormalizationContractId uniqueidentifier,InputShape varchar(8)) d ON d.RuleInputDefinitionId=b.RuleInputDefinitionId
        CROSS APPLY(
            SELECT CONVERT(int,0) AS MemberOrdinal,CONVERT(uniqueidentifier,NULL) AS ValueTypeId,CONVERT(varchar(16),NULL) AS StorageKindCode,
                   CONVERT(bit,NULL) AS BitValue, CONVERT(bigint,NULL) AS Int64Value, CONVERT(decimal(38,12),NULL) AS DecimalValue, CONVERT(nvarchar(4000),NULL) AS TextValue, CONVERT(uniqueidentifier,NULL) AS GuidValue, CONVERT(datetime2(7),NULL) AS DateTimeUtcValue, CONVERT(bigint,NULL) AS DurationTicksValue, CONVERT(nvarchar(max),NULL) AS JsonValue, CONVERT(nvarchar(256),NULL) AS SecretName
            UNION ALL
            SELECT m.MemberOrdinal,m.ValueTypeId,m.StorageKindCode,m.BitValue, m.Int64Value, m.DecimalValue, m.TextValue, m.GuidValue, m.DateTimeUtcValue, m.DurationTicksValue, m.JsonValue, m.SecretName FROM ATAPUtilities.InputBlockMember m
            WHERE m.InputBlockStateId=b.InputBlockStateId AND m.RuleInputDefinitionId=b.RuleInputDefinitionId
        ) x WHERE b.InputBlockStateId=@InputBlockStateId;
        INSERT ATAPUtilities.MaterializationAttempt(MaterializationAttemptId,MaterializationId,AttemptOrdinal,StartedAtUtc,MaterializationStatusId)
        VALUES(NEWID(),@MaterializationId,1,@now,@RequestedStatusId);
        UPDATE ATAPUtilities.Materialization SET IsFrozen=1 WHERE MaterializationId=@MaterializationId;
        COMMIT;
    END TRY
    BEGIN CATCH
        IF XACT_STATE()<>0 ROLLBACK;
        SET @MaterializationId=NULL;
        THROW;
    END CATCH;
END;
GO
CREATE PROCEDURE ATAPUtilities.RetryMaterialization
    @MaterializationId uniqueidentifier,@AttemptId uniqueidentifier,@RequestedStatusId uniqueidentifier
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;
    BEGIN TRY
        BEGIN TRANSACTION;
        IF NOT EXISTS(SELECT 1 FROM ATAPUtilities.Materialization WITH(UPDLOCK,HOLDLOCK) WHERE MaterializationId=@MaterializationId AND IsFrozen=1)
            THROW 55622,'Run missing.',1;
        IF EXISTS(SELECT 1 FROM ATAPUtilities.MaterializationAttempt WITH(UPDLOCK,HOLDLOCK) WHERE MaterializationAttemptId=@AttemptId)
        BEGIN
            IF NOT EXISTS(SELECT 1 FROM ATAPUtilities.MaterializationAttempt WHERE MaterializationAttemptId=@AttemptId AND MaterializationId=@MaterializationId)
                THROW 55623,'Attempt identity already belongs to another run.',1;
        END
        ELSE
        BEGIN
            IF NOT EXISTS(SELECT 1 FROM ATAPUtilities.MaterializationStatus WHERE MaterializationStatusId=@RequestedStatusId AND MaterializationStatusCode='Requested')
                THROW 55624,'Expected Requested status.',1;
            DECLARE @ordinal int;
            SELECT TOP(1) @ordinal=CASE WHEN s.MaterializationStatusCode IN ('Failed','Cancelled') AND a.EndedAtUtc IS NOT NULL
                THEN a.AttemptOrdinal+1 END
            FROM ATAPUtilities.MaterializationAttempt a JOIN ATAPUtilities.MaterializationStatus s ON s.MaterializationStatusId=a.MaterializationStatusId
            WHERE a.MaterializationId=@MaterializationId ORDER BY a.AttemptOrdinal DESC;
            IF @ordinal IS NULL THROW 55625,'A retry requires a completed unsuccessful predecessor.',1;
            INSERT ATAPUtilities.MaterializationAttempt(MaterializationAttemptId,MaterializationId,AttemptOrdinal,StartedAtUtc,MaterializationStatusId)
            VALUES(@AttemptId,@MaterializationId,@ordinal,SYSUTCDATETIME(),@RequestedStatusId);
            UPDATE ATAPUtilities.Materialization SET MaterializationStatusId=@RequestedStatusId,CompletedAtUtc=NULL WHERE MaterializationId=@MaterializationId;
        END;
        COMMIT;
    END TRY
    BEGIN CATCH
        IF XACT_STATE()<>0 ROLLBACK;
        THROW;
    END CATCH;
END;
GO
CREATE TRIGGER ATAPUtilities.TR_Materialization_Frozen ON ATAPUtilities.Materialization AFTER UPDATE, DELETE AS
BEGIN
    IF EXISTS(SELECT MaterializationId FROM deleted EXCEPT SELECT MaterializationId FROM inserted)
       OR (UPDATE(IsFrozen) AND EXISTS(SELECT 1 FROM deleted WHERE IsFrozen=1))
       OR UPDATE(MaterializationId) OR UPDATE(PhiloteId) OR UPDATE(MaterializationSpecificationId)
       OR UPDATE(MaterializationSpecificationStateId) OR UPDATE(MaterializerId) OR UPDATE(MaterializerVersionId)
       OR UPDATE(AsOfUtc) OR UPDATE(ActingUserId) OR UPDATE(InputWorkflowRevisionId) OR UPDATE(EffectiveDefinition)
       OR UPDATE(EffectiveDefinitionSha256) OR UPDATE(NormalizedInput) OR UPDATE(NormalizedInputSha256) OR UPDATE(RequestedAtUtc)
        THROW 55626,'Frozen run identity and provenance cannot change.',1;
END;
GO
CREATE TRIGGER ATAPUtilities.TR_MaterializationAttempt_History ON ATAPUtilities.MaterializationAttempt AFTER UPDATE, DELETE AS
BEGIN
    IF EXISTS(SELECT 1 FROM deleted WHERE EndedAtUtc IS NOT NULL)
       OR EXISTS(SELECT MaterializationAttemptId FROM deleted EXCEPT SELECT MaterializationAttemptId FROM inserted)
       OR UPDATE(MaterializationAttemptId) OR UPDATE(MaterializationId) OR UPDATE(AttemptOrdinal) OR UPDATE(StartedAtUtc)
        THROW 55627,'Preserve attempt identity and completed diagnostics.',1;
END;
GO

CREATE TRIGGER ATAPUtilities.TR_MaterializerVersion_Immutable ON ATAPUtilities.MaterializerVersion
AFTER UPDATE, DELETE AS
BEGIN
    IF EXISTS(SELECT 1 FROM deleted) THROW 55630,'Recorded MaterializerVersion rows are immutable.',1;
END;
GO
CREATE TRIGGER ATAPUtilities.TR_MaterializerRuleKind_Immutable ON ATAPUtilities.MaterializerRuleKind
AFTER UPDATE, DELETE AS
BEGIN
    IF EXISTS(SELECT 1 FROM deleted) THROW 55630,'Recorded MaterializerRuleKind rows are immutable.',1;
END;
GO
CREATE TRIGGER ATAPUtilities.TR_SpecificationStatus_Immutable ON ATAPUtilities.SpecificationStatus
AFTER UPDATE, DELETE AS
BEGIN
    IF EXISTS(SELECT 1 FROM deleted) THROW 55630,'Recorded SpecificationStatus rows are immutable.',1;
END;
GO
CREATE TRIGGER ATAPUtilities.TR_Materializer_Immutable ON ATAPUtilities.Materializer
AFTER UPDATE, DELETE AS
BEGIN
    IF EXISTS(SELECT 1 FROM deleted) THROW 55630,'Recorded Materializer rows are immutable.',1;
END;
GO
CREATE TRIGGER ATAPUtilities.TR_MaterializationSpecification_Immutable ON ATAPUtilities.MaterializationSpecification
AFTER UPDATE, DELETE AS
BEGIN
    IF EXISTS(SELECT 1 FROM deleted) THROW 55630,'Recorded MaterializationSpecification rows are immutable.',1;
END;
GO
CREATE TRIGGER ATAPUtilities.TR_MaterializationNodeState_Immutable ON ATAPUtilities.MaterializationNodeState
AFTER UPDATE, DELETE AS
BEGIN
    IF EXISTS(SELECT 1 FROM deleted) THROW 55630,'Recorded MaterializationNodeState rows are immutable.',1;
END;
GO
CREATE TRIGGER ATAPUtilities.TR_InputBlockBinding_Admission ON ATAPUtilities.InputBlockBinding
AFTER INSERT,UPDATE,DELETE AS
BEGIN
    IF EXISTS(SELECT 1 FROM (SELECT InputBlockStateId FROM inserted UNION SELECT InputBlockStateId FROM deleted) b
        JOIN ATAPUtilities.MaterializationSpecificationState s WITH(UPDLOCK,HOLDLOCK) ON s.InputBlockStateId=b.InputBlockStateId
        JOIN ATAPUtilities.SpecificationStatus st ON st.SpecificationStatusId=s.SpecificationStatusId WHERE st.SpecificationStatusCode='Active')
        THROW 55631,'A block used to activate a specification revision is immutable.',1;
END;
GO
CREATE TRIGGER ATAPUtilities.TR_InputBlockMember_Admission ON ATAPUtilities.InputBlockMember
AFTER INSERT,UPDATE,DELETE AS
BEGIN
    IF EXISTS(SELECT 1 FROM inserted i JOIN ATAPUtilities.RuleInputDefinition d ON d.RuleInputDefinitionId=i.RuleInputDefinitionId
        LEFT JOIN ATAPUtilities.RuleValueConstraint e ON e.RuleInputDefinitionId=d.RuleInputDefinitionId AND e.ConstraintKindCode='ElementType'
        WHERE (d.SecretPolicyCode='SecretReferenceOnly' AND i.SecretName IS NULL)
           OR (d.SecretPolicyCode<>'SecretReferenceOnly' AND i.SecretName IS NOT NULL)
           OR i.ValueTypeId<>COALESCE(e.ElementValueTypeId,d.ValueTypeId))
        THROW 55633,'Only the declared member type and secret representation may be stored.',1;
    IF EXISTS(SELECT 1 FROM (SELECT InputBlockStateId FROM inserted UNION SELECT InputBlockStateId FROM deleted) b
        JOIN ATAPUtilities.MaterializationSpecificationState s WITH(UPDLOCK,HOLDLOCK) ON s.InputBlockStateId=b.InputBlockStateId
        JOIN ATAPUtilities.SpecificationStatus st ON st.SpecificationStatusId=s.SpecificationStatusId WHERE st.SpecificationStatusCode='Active')
        THROW 55631,'A block used to activate a specification revision is immutable.',1;
END;
GO
CREATE TRIGGER ATAPUtilities.TR_MaterializationInputValue_Frozen ON ATAPUtilities.MaterializationInputValue
AFTER INSERT,UPDATE,DELETE AS
BEGIN
    IF EXISTS(SELECT 1 FROM deleted) OR EXISTS(SELECT 1 FROM inserted i JOIN ATAPUtilities.Materialization m WITH(UPDLOCK,HOLDLOCK)
        ON m.MaterializationId=i.MaterializationId WHERE m.IsFrozen=1)
        THROW 55632,'A sealed run retains its exact frozen child rows.',1;
END;
GO
CREATE TRIGGER ATAPUtilities.TR_MaterializationRuleBinding_Frozen ON ATAPUtilities.MaterializationRuleBinding
AFTER INSERT,UPDATE,DELETE AS
BEGIN
    IF EXISTS(SELECT 1 FROM deleted) OR EXISTS(SELECT 1 FROM inserted i JOIN ATAPUtilities.Materialization m WITH(UPDLOCK,HOLDLOCK)
        ON m.MaterializationId=i.MaterializationId WHERE m.IsFrozen=1)
        THROW 55632,'A sealed run retains its exact frozen child rows.',1;
END;
GO
-- Serialize a close/append on the specification row. A failure to open the new
-- state leaves the previous state open. A replay cannot move an unrelated head.
CREATE PROCEDURE ATAPUtilities.TransitionMaterializationSpecificationState
    @SpecificationId uniqueidentifier, @ExpectedOpenStateId uniqueidentifier, @NewStateId uniqueidentifier,
    @PeriodId uniqueidentifier, @StatusId uniqueidentifier, @EffectiveUtc datetime2(7),
    @InputBlockStateId uniqueidentifier=NULL, @WorkflowRevisionId uniqueidentifier=NULL
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;
    BEGIN TRY
        BEGIN TRANSACTION;
        IF NOT EXISTS(SELECT 1 FROM ATAPUtilities.MaterializationSpecification WITH(UPDLOCK,HOLDLOCK)
            WHERE MaterializationSpecificationId=@SpecificationId) THROW 55634,'Unknown specification.',1;
        DECLARE @open uniqueidentifier;
        SELECT @open=MaterializationSpecificationStateId FROM ATAPUtilities.MaterializationSpecificationState WITH(UPDLOCK,HOLDLOCK)
        WHERE MaterializationSpecificationId=@SpecificationId AND ValidToUtc IS NULL;
        IF @open=@NewStateId
        BEGIN
            IF NOT EXISTS(SELECT @SpecificationId,@PeriodId,@StatusId,@EffectiveUtc,@InputBlockStateId,@WorkflowRevisionId
                INTERSECT SELECT MaterializationSpecificationId,PhiloteValidityPeriodId,SpecificationStatusId,ValidFromUtc,InputBlockStateId,InputWorkflowRevisionId
                FROM ATAPUtilities.MaterializationSpecificationState WHERE MaterializationSpecificationStateId=@NewStateId)
                THROW 55635,'Existing state has different contents.',1;
            COMMIT;
            RETURN;
        END;
        IF EXISTS(SELECT @open EXCEPT SELECT @ExpectedOpenStateId)
            THROW 55636,'The current specification state changed.',1;
        IF @open IS NOT NULL UPDATE ATAPUtilities.MaterializationSpecificationState SET ValidToUtc=@EffectiveUtc
            WHERE MaterializationSpecificationStateId=@open;
        INSERT ATAPUtilities.MaterializationSpecificationState(MaterializationSpecificationStateId,MaterializationSpecificationId,
            PhiloteValidityPeriodId,ValidFromUtc,RecordedAtUtc,SpecificationStatusId,InputBlockStateId,InputWorkflowRevisionId)
        VALUES(@NewStateId,@SpecificationId,@PeriodId,@EffectiveUtc,SYSUTCDATETIME(),@StatusId,@InputBlockStateId,@WorkflowRevisionId);
        COMMIT;
    END TRY
    BEGIN CATCH
        IF XACT_STATE()<>0 ROLLBACK;
        THROW;
    END CATCH;
END;
GO
CREATE UNIQUE INDEX UX_DirtyWorkItem_Pending ON ATAPUtilities.DirtyWorkItem(MaterializationId,CauseInputDefinitionId,RuleDependencyEdgeId)
WHERE ProcessedAtUtc IS NULL;
GO
CREATE PROCEDURE ATAPUtilities.InvalidateMaterializationInput
    @MaterializationId uniqueidentifier, @RuleInputDefinitionId uniqueidentifier
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;
    BEGIN TRY
        BEGIN TRANSACTION;
        DECLARE @definition nvarchar(max), @causeRule uniqueidentifier;
        SELECT @definition=CONVERT(nvarchar(max),EffectiveDefinition) FROM ATAPUtilities.Materialization WITH(UPDLOCK,HOLDLOCK)
        WHERE MaterializationId=@MaterializationId AND IsFrozen=1;
        SELECT @causeRule=d.RuleId FROM ATAPUtilities.RuleInputDefinition d
        WHERE d.RuleInputDefinitionId=@RuleInputDefinitionId AND EXISTS(
            SELECT 1 FROM OPENJSON(@definition,'$.Declarations') WITH(RuleInputDefinitionId uniqueidentifier) frozen
            WHERE frozen.RuleInputDefinitionId=d.RuleInputDefinitionId);
        IF @causeRule IS NULL THROW 55637,'Input is not part of the frozen materialization.',1;
        DECLARE @edges TABLE (RuleDependencyEdgeId uniqueidentifier PRIMARY KEY, SourceRuleId uniqueidentifier, TargetRuleId uniqueidentifier);
        INSERT @edges SELECT DISTINCT e.RuleDependencyEdgeId,e.PrerequisiteRuleId,e.DependentRuleId
        FROM OPENJSON(@definition,'$.RuleBindings') WITH(ResolutionDisposition varchar(16),Dependencies nvarchar(max) AS JSON) r
        CROSS APPLY OPENJSON(r.Dependencies)
            WITH(RuleDependencyEdgeId uniqueidentifier,PrerequisiteRuleId uniqueidentifier,DependentRuleId uniqueidentifier) e
        WHERE r.ResolutionDisposition='Selected';
        DECLARE @reachable TABLE(RuleId uniqueidentifier PRIMARY KEY);
        INSERT @reachable VALUES(@causeRule);
        WHILE 1=1
        BEGIN
            INSERT @reachable SELECT DISTINCT e.TargetRuleId FROM @edges e JOIN @reachable currentRule ON currentRule.RuleId=e.SourceRuleId
            WHERE NOT EXISTS(SELECT 1 FROM @reachable prior WHERE prior.RuleId=e.TargetRuleId);
            IF @@ROWCOUNT=0 BREAK;
        END;
        INSERT ATAPUtilities.DirtyWorkItem(DirtyWorkItemId,MaterializationId,RuleDependencyEdgeId,CauseInputDefinitionId,RecordedAtUtc)
        SELECT NEWID(),@MaterializationId,e.RuleDependencyEdgeId,@RuleInputDefinitionId,SYSUTCDATETIME() FROM @edges e
        JOIN @reachable src ON src.RuleId=e.SourceRuleId
        WHERE NOT EXISTS(SELECT 1 FROM ATAPUtilities.DirtyWorkItem w WITH(UPDLOCK,HOLDLOCK)
            WHERE w.MaterializationId=@MaterializationId AND w.CauseInputDefinitionId=@RuleInputDefinitionId
            AND w.RuleDependencyEdgeId=e.RuleDependencyEdgeId AND w.ProcessedAtUtc IS NULL);
        COMMIT;
    END TRY
    BEGIN CATCH
        IF XACT_STATE()<>0 ROLLBACK;
        THROW;
    END CATCH;
END;
GO

GO
-- Produced artifacts are distinct from the reusable materialization specification.
ALTER TABLE ATAPUtilities.InstantiationOriginKind ADD CONSTRAINT UQ_InstantiationOriginKind_IdCode UNIQUE (InstantiationOriginKindId, InstantiationOriginKindCode);
ALTER TABLE ATAPUtilities.InstantiationTargetKind ADD CONSTRAINT UQ_InstantiationTargetKind_IdCode UNIQUE (InstantiationTargetKindId, InstantiationTargetKindCode);
ALTER TABLE ATAPUtilities.SupersessionKind ADD CONSTRAINT UQ_SupersessionKind_IdCode UNIQUE (SupersessionKindId, SupersessionKindCode);
GO
CREATE TABLE ATAPUtilities.Instantiation
(
    InstantiationId uniqueidentifier NOT NULL CONSTRAINT PK_Instantiation PRIMARY KEY,
    PhiloteId uniqueidentifier NOT NULL CONSTRAINT UQ_Instantiation_Philote UNIQUE,
    InstantiationOriginKindId uniqueidentifier NOT NULL,
    InstantiationTargetKindId uniqueidentifier NOT NULL,
    MaterializationId uniqueidentifier NULL,
    IntendedMaterializationSpecificationId uniqueidentifier NULL,
    AssertedByPersonPhiloteId uniqueidentifier NULL,
    AssertedAtUtc datetime2(7) NULL,
    SourceReference nvarchar(1024) NULL,
    AssertionEvidenceSha256 binary(32) NULL,
    ImportProvenanceReference nvarchar(1024) NULL,
    SourceArtifactId uniqueidentifier NULL,
    SourceArtifactVersionId uniqueidentifier NULL,
    EntityTypeId uniqueidentifier NULL,
    EntityId uniqueidentifier NULL,
    RecordedAtUtc datetime2(7) NOT NULL CONSTRAINT DF_Instantiation_Recorded DEFAULT SYSUTCDATETIME(),
    OriginDiscriminator AS (CONVERT(nvarchar(128),CASE WHEN MaterializationId IS NULL THEN N'Asserted' ELSE N'Generated' END) COLLATE Latin1_General_100_BIN2) PERSISTED,
    TargetDiscriminator AS (CONVERT(nvarchar(128),CASE WHEN SourceArtifactId IS NULL THEN N'DatabaseRow' ELSE N'File' END) COLLATE Latin1_General_100_BIN2) PERSISTED,
    CONSTRAINT CK_Instantiation_Identity CHECK (InstantiationId=PhiloteId),
    CONSTRAINT FK_Instantiation_Philote FOREIGN KEY (PhiloteId) REFERENCES ATAPUtilities.Philote(PhiloteId),
    CONSTRAINT FK_Instantiation_Origin FOREIGN KEY (InstantiationOriginKindId, OriginDiscriminator)
        REFERENCES ATAPUtilities.InstantiationOriginKind(InstantiationOriginKindId, InstantiationOriginKindCode),
    CONSTRAINT FK_Instantiation_Target FOREIGN KEY (InstantiationTargetKindId, TargetDiscriminator)
        REFERENCES ATAPUtilities.InstantiationTargetKind(InstantiationTargetKindId, InstantiationTargetKindCode),
    CONSTRAINT FK_Instantiation_Materialization FOREIGN KEY (MaterializationId) REFERENCES ATAPUtilities.Materialization(MaterializationId),
    CONSTRAINT FK_Instantiation_IntendedSpecification FOREIGN KEY (IntendedMaterializationSpecificationId)
        REFERENCES ATAPUtilities.MaterializationSpecification(MaterializationSpecificationId),
    CONSTRAINT FK_Instantiation_AssertingIdentity FOREIGN KEY (AssertedByPersonPhiloteId) REFERENCES ATAPUtilities.Philote(PhiloteId),
    CONSTRAINT FK_Instantiation_RowTarget FOREIGN KEY (EntityId, EntityTypeId) REFERENCES ATAPUtilities.Entity(EntityId, EntityTypeId),
    CONSTRAINT CK_Instantiation_OriginEvidence CHECK (
        (MaterializationId IS NULL AND AssertedByPersonPhiloteId IS NOT NULL AND AssertedAtUtc IS NOT NULL
         AND SourceReference IS NOT NULL AND LEN(SourceReference)>0 AND AssertionEvidenceSha256 IS NOT NULL)
        OR (MaterializationId IS NOT NULL AND IntendedMaterializationSpecificationId IS NULL
            AND AssertedByPersonPhiloteId IS NULL AND AssertedAtUtc IS NULL AND SourceReference IS NULL AND AssertionEvidenceSha256 IS NULL)),
    CONSTRAINT CK_Instantiation_OneTarget CHECK (
        (SourceArtifactId IS NOT NULL AND SourceArtifactVersionId IS NOT NULL AND EntityTypeId IS NULL AND EntityId IS NULL)
        OR (SourceArtifactId IS NULL AND SourceArtifactVersionId IS NULL AND EntityTypeId IS NOT NULL AND EntityId IS NOT NULL)),
    -- V00040 replaces this gate with the checked composite artifact/version FK
    -- in the same transaction that creates the referenced catalog and unique key.
    CONSTRAINT CK_Instantiation_FileTarget_AwaitV00040 CHECK (SourceArtifactId IS NULL)
);
GO
CREATE TRIGGER [ATAPUtilities].[TR_Instantiation_AppendOnly]
ON [ATAPUtilities].[Instantiation]
AFTER UPDATE, DELETE
AS
BEGIN
    SET NOCOUNT ON;
    IF EXISTS (SELECT 1 FROM deleted)
        THROW 50000, 'An output Instantiation is immutable. Record replacement through its state and supersession.', 1;
END;
GO
CREATE TABLE [ATAPUtilities].[InstantiationState]
(
    [InstantiationStateId] uniqueidentifier NOT NULL,
    [InstantiationId] uniqueidentifier NOT NULL,
    [PhiloteValidityPeriodId] uniqueidentifier NOT NULL,
    [InstantiationStatusId] uniqueidentifier NOT NULL,
    [ValidFromUtc] datetime2(7) NOT NULL,
    [ValidToUtc] datetime2(7) NULL,
    [RecordedAtUtc] datetime2(7) NOT NULL,
    CONSTRAINT [PK_InstantiationState]
        PRIMARY KEY ([InstantiationStateId]),
    CONSTRAINT [FK_InstantiationState_Instantiation]
        FOREIGN KEY ([InstantiationId])
        REFERENCES [ATAPUtilities].[Instantiation] ([InstantiationId]),
    -- The output Instantiation ID equals its Philote ID (V5-12 section 3).
    CONSTRAINT [FK_InstantiationState_SameIdentityPeriod]
        FOREIGN KEY ([InstantiationId], [PhiloteValidityPeriodId])
        REFERENCES [ATAPUtilities].[PhiloteValidityPeriod] ([PhiloteId], [PhiloteValidityPeriodId]),
    CONSTRAINT [FK_InstantiationState_InstantiationStatus]
        FOREIGN KEY ([InstantiationStatusId]) REFERENCES [ATAPUtilities].[InstantiationStatus] ([InstantiationStatusId]),
    CONSTRAINT [CK_InstantiationState_Interval]
        CHECK ([ValidToUtc] IS NULL OR [ValidFromUtc] < [ValidToUtc])
);

-- Non-overlap implies at most one open interval for one instantiation.
-- The companion history trigger validates closed and mixed intervals.
CREATE UNIQUE INDEX [UX_InstantiationState_Open]
    ON [ATAPUtilities].[InstantiationState] ([InstantiationId])
    WHERE [ValidToUtc] IS NULL;

CREATE INDEX [IX_InstantiationState_Instantiation_From]
    ON [ATAPUtilities].[InstantiationState] ([InstantiationId], [ValidFromUtc])
    INCLUDE ([ValidToUtc]);

EXEC sys.sp_executesql N'CREATE TRIGGER [ATAPUtilities].[TR_InstantiationState_History]
ON [ATAPUtilities].[InstantiationState]
AFTER INSERT, UPDATE, DELETE
AS
BEGIN
    SET NOCOUNT ON;
    IF EXISTS (
        SELECT [InstantiationStateId] FROM deleted
        EXCEPT
        SELECT [InstantiationStateId] FROM inserted
    )
        THROW 55450, ''Instantiation state history cannot be deleted or rekeyed.'', 1;

    IF EXISTS (SELECT 1 FROM deleted)
       AND (UPDATE([InstantiationStateId])
         OR UPDATE([InstantiationId])
         OR UPDATE([PhiloteValidityPeriodId])
         OR UPDATE([InstantiationStatusId])
         OR UPDATE([ValidFromUtc])
         OR UPDATE([RecordedAtUtc]))
        THROW 55451, ''Only an open instantiation state end may be updated.'', 1;

    IF EXISTS (
        SELECT 1 FROM deleted AS d
        JOIN inserted AS i ON i.InstantiationStateId = d.InstantiationStateId
        WHERE d.ValidToUtc IS NOT NULL OR i.ValidToUtc IS NULL
    )
        THROW 55452, ''A instantiation state may be closed once.'', 1;

    -- Lock matching key ranges until transaction end, including for closed intervals.
    -- Use explicit open-end predicates so the last datetime2 tick remains a valid instant.
    IF EXISTS (
        SELECT 1 FROM inserted AS i
        JOIN [ATAPUtilities].[InstantiationState] AS s WITH (UPDLOCK, HOLDLOCK)
          ON s.InstantiationId = i.InstantiationId
         AND s.InstantiationStateId <> i.InstantiationStateId
         AND (i.ValidToUtc IS NULL OR s.ValidFromUtc < i.ValidToUtc)
         AND (s.ValidToUtc IS NULL OR i.ValidFromUtc < s.ValidToUtc)
    )
        THROW 55453, ''Instantiation state intervals overlap.'', 1;
END;';

GO
CREATE TABLE ATAPUtilities.InstantiationSupersession
(
    InstantiationSupersessionId uniqueidentifier NOT NULL CONSTRAINT PK_InstantiationSupersession PRIMARY KEY,
    PredecessorInstantiationId uniqueidentifier NOT NULL CONSTRAINT UQ_InstantiationSupersession_Predecessor UNIQUE,
    SuccessorInstantiationId uniqueidentifier NOT NULL,
    SupersessionKindId uniqueidentifier NOT NULL,
    PredecessorNormalizedSha256 binary(32) NOT NULL,
    SuccessorNormalizedSha256 binary(32) NOT NULL,
    ComparisonEvidenceSha256 binary(32) NOT NULL,
    ReviewedDifferenceReference nvarchar(1024) NULL,
    RecordedByPersonPhiloteId uniqueidentifier NOT NULL,
    EffectiveAtUtc datetime2(7) NOT NULL,
    RecordedAtUtc datetime2(7) NOT NULL,
    ComparisonDiscriminator AS (CONVERT(nvarchar(128), CASE WHEN PredecessorNormalizedSha256=SuccessorNormalizedSha256
        THEN N'Equal' ELSE N'ReviewedDifference' END) COLLATE Latin1_General_100_BIN2) PERSISTED,
    CONSTRAINT FK_InstantiationSupersession_Predecessor FOREIGN KEY (PredecessorInstantiationId) REFERENCES ATAPUtilities.Instantiation(InstantiationId),
    CONSTRAINT FK_InstantiationSupersession_Successor FOREIGN KEY (SuccessorInstantiationId) REFERENCES ATAPUtilities.Instantiation(InstantiationId),
    CONSTRAINT FK_InstantiationSupersession_Kind FOREIGN KEY (SupersessionKindId, ComparisonDiscriminator)
        REFERENCES ATAPUtilities.SupersessionKind(SupersessionKindId, SupersessionKindCode),
    CONSTRAINT FK_InstantiationSupersession_Recorder FOREIGN KEY (RecordedByPersonPhiloteId) REFERENCES ATAPUtilities.Philote(PhiloteId),
    CONSTRAINT CK_InstantiationSupersession_Different CHECK (PredecessorInstantiationId<>SuccessorInstantiationId),
    CONSTRAINT CK_InstantiationSupersession_Reviewed CHECK (PredecessorNormalizedSha256=SuccessorNormalizedSha256
        OR (ReviewedDifferenceReference IS NOT NULL AND LEN(ReviewedDifferenceReference)>0))
);
GO
CREATE TRIGGER ATAPUtilities.TR_InstantiationSupersession_Record
ON ATAPUtilities.InstantiationSupersession AFTER INSERT, UPDATE, DELETE
AS
BEGIN
    SET NOCOUNT ON;
    IF EXISTS (SELECT 1 FROM deleted) THROW 55620, 'Supersession evidence is immutable.', 1;

    DECLARE @closing TABLE (
        StateId uniqueidentifier PRIMARY KEY,
        InstantiationId uniqueidentifier NOT NULL,
        PeriodId uniqueidentifier NOT NULL,
        StatusId uniqueidentifier NOT NULL,
        EffectiveAtUtc datetime2(7) NOT NULL,
        RecordedAtUtc datetime2(7) NOT NULL
    );
    INSERT @closing
    SELECT st.InstantiationStateId, st.InstantiationId, st.PhiloteValidityPeriodId,
           nextStatus.InstantiationStatusId, i.EffectiveAtUtc, i.RecordedAtUtc
    FROM inserted AS i
    JOIN ATAPUtilities.Instantiation AS old ON old.InstantiationId=i.PredecessorInstantiationId AND old.MaterializationId IS NULL
    JOIN ATAPUtilities.Instantiation AS successor ON successor.InstantiationId=i.SuccessorInstantiationId AND successor.MaterializationId IS NOT NULL
    JOIN ATAPUtilities.InstantiationState AS st WITH (UPDLOCK,HOLDLOCK) ON st.InstantiationId=old.InstantiationId
         AND st.ValidToUtc IS NULL AND st.ValidFromUtc<i.EffectiveAtUtc
    JOIN ATAPUtilities.InstantiationStatus AS oldStatus ON oldStatus.InstantiationStatusId=st.InstantiationStatusId AND oldStatus.InstantiationStatusCode=N'Current'
    JOIN ATAPUtilities.InstantiationStatus AS nextStatus ON nextStatus.PublisherCode=oldStatus.PublisherCode AND nextStatus.InstantiationStatusCode=N'Superseded';
    IF (SELECT COUNT_BIG(*) FROM @closing)<>(SELECT COUNT_BIG(*) FROM inserted)
        THROW 55621, 'Supersession requires a current asserted predecessor, generated successor and matching status vocabulary.', 1;
    UPDATE st SET ValidToUtc=c.EffectiveAtUtc
        FROM ATAPUtilities.InstantiationState AS st JOIN @closing AS c ON c.StateId=st.InstantiationStateId;
    INSERT ATAPUtilities.InstantiationState(InstantiationStateId,InstantiationId,PhiloteValidityPeriodId,InstantiationStatusId,ValidFromUtc,ValidToUtc,RecordedAtUtc)
    SELECT NEWID(),InstantiationId,PeriodId,StatusId,EffectiveAtUtc,NULL,RecordedAtUtc FROM @closing;
END;
GO
CREATE TRIGGER ATAPUtilities.TR_InstantiationState_SupersessionEvidence
ON ATAPUtilities.InstantiationState AFTER INSERT
AS
BEGIN
    SET NOCOUNT ON;
    IF EXISTS (SELECT 1 FROM inserted AS i JOIN ATAPUtilities.InstantiationStatus AS s ON s.InstantiationStatusId=i.InstantiationStatusId
        WHERE s.InstantiationStatusCode=N'Superseded' AND NOT EXISTS (
            SELECT 1 FROM ATAPUtilities.InstantiationSupersession AS x
            WHERE x.PredecessorInstantiationId=i.InstantiationId AND x.EffectiveAtUtc=i.ValidFromUtc))
        THROW 55622, 'A superseded state requires its exact supersession evidence.', 1;
END;
GO

GO
COMMIT TRANSACTION;
