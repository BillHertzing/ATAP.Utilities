/*
  Experimental V6 clean lineage 0.2.0, V00010. Generated from the pinned archived
  V00010 and V00080 excerpts and the V6 manifest. Q41-43 preserve exactly the
  ten ValueType rows, one normalization contract and three fixed code-keyed
  membership roles. Verify them on seed replay. Existing CHECK vocabularies and
  the separate V6 lookup domains retain their own meanings.
  Q44-46 cover registry validation, typed dependencies and immutable publication.
  ReadAceCommanderRuleKinds is the bounded Q49-51 reference procedure.
*/

SET NOCOUNT ON;
SET XACT_ABORT ON;

BEGIN TRY
    BEGIN TRANSACTION;

    IF SCHEMA_ID(N'ATAPUtilities') IS NULL
    BEGIN
        EXEC sys.sp_executesql N'CREATE SCHEMA [ATAPUtilities] AUTHORIZATION [dbo];';
    END;

    /* Copied verbatim: V00010__Create_ATAPUtilities_Initial_Schema_And_Seed.sql lines 20-65 */
    IF OBJECT_ID(N'[ATAPUtilities].[Philote]', N'U') IS NULL
    BEGIN
        CREATE TABLE [ATAPUtilities].[Philote]
        (
            [PhiloteId] uniqueidentifier NOT NULL,
            [AdditionalIdsStub] nvarchar(max) NULL,
            CONSTRAINT [PK_Philote]
                PRIMARY KEY ([PhiloteId]),
            CONSTRAINT [CK_Philote_AdditionalIdsStubIsNull]
                CHECK ([AdditionalIdsStub] IS NULL)
        );
    END;

    IF OBJECT_ID(N'[ATAPUtilities].[PhiloteValidityPeriod]', N'U') IS NULL
    BEGIN
        CREATE TABLE [ATAPUtilities].[PhiloteValidityPeriod]
        (
            [PhiloteValidityPeriodId] uniqueidentifier NOT NULL,
            [PhiloteId] uniqueidentifier NOT NULL,
            [PreviousValidToUtc] datetime2(7) NULL,
            [ValidFromUtc] datetime2(7) NOT NULL,
            [ValidToUtc] datetime2(7) NULL,
            CONSTRAINT [PK_PhiloteValidityPeriod]
                PRIMARY KEY ([PhiloteValidityPeriodId]),
            CONSTRAINT [FK_PhiloteValidityPeriod_Philote]
                FOREIGN KEY ([PhiloteId])
                REFERENCES [ATAPUtilities].[Philote] ([PhiloteId])
                ON DELETE NO ACTION
                ON UPDATE NO ACTION,
            CONSTRAINT [CK_PhiloteValidityPeriod_NonEmpty]
                CHECK ([ValidToUtc] IS NULL OR [ValidFromUtc] < [ValidToUtc]),
            CONSTRAINT [CK_PhiloteValidityPeriod_PredecessorNotAfterStart]
                CHECK ([PreviousValidToUtc] IS NULL OR [PreviousValidToUtc] <= [ValidFromUtc]),
            CONSTRAINT [UQ_PhiloteValidityPeriod_Philote_ValidFromUtc]
                UNIQUE ([PhiloteId], [ValidFromUtc]),
            CONSTRAINT [UQ_PhiloteValidityPeriod_Philote_ValidToUtc]
                UNIQUE ([PhiloteId], [ValidToUtc]),
            CONSTRAINT [UQ_PhiloteValidityPeriod_Philote_PreviousValidToUtc]
                UNIQUE ([PhiloteId], [PreviousValidToUtc]),
            CONSTRAINT [FK_PhiloteValidityPeriod_Predecessor]
                FOREIGN KEY ([PhiloteId], [PreviousValidToUtc])
                REFERENCES [ATAPUtilities].[PhiloteValidityPeriod] ([PhiloteId], [ValidToUtc])
                ON DELETE NO ACTION
                ON UPDATE NO ACTION
        );
    END;

    /* Folded in from archived V00040 (V5-CORE-003): a state row can prove that a validity period belongs to its identity. */
    ALTER TABLE [ATAPUtilities].[PhiloteValidityPeriod]
        ADD CONSTRAINT [UQ_PhiloteValidityPeriod_PhiloteId_PhiloteValidityPeriodId]
            UNIQUE ([PhiloteId], [PhiloteValidityPeriodId]);

    CREATE TABLE [ATAPUtilities].[EntityType]
    (
        [EntityTypeId] uniqueidentifier NOT NULL,
        [PhiloteId] uniqueidentifier NOT NULL,
        [EntityTypeCode] nvarchar(128) COLLATE Latin1_General_100_BIN2 NOT NULL,
        [DisplayName] nvarchar(256) NOT NULL,
        [Description] nvarchar(2048) NULL,
        [TargetSchemaName] nvarchar(128) NOT NULL,
        [TargetTableName] nvarchar(128) NOT NULL,
        [TargetKeyColumnName] nvarchar(128) NOT NULL,
        [CreatedAtUtc] datetime2(7) NOT NULL CONSTRAINT [DF_EntityType_CreatedAtUtc] DEFAULT (SYSUTCDATETIME()),
        [RecordedAtUtc] datetime2(7) NOT NULL CONSTRAINT [DF_EntityType_RecordedAtUtc] DEFAULT (SYSUTCDATETIME()),
        CONSTRAINT [PK_EntityType] PRIMARY KEY ([EntityTypeId]),
        CONSTRAINT [FK_EntityType_Philote] FOREIGN KEY ([PhiloteId])
            REFERENCES [ATAPUtilities].[Philote] ([PhiloteId]) ON DELETE NO ACTION ON UPDATE NO ACTION,
        CONSTRAINT [UQ_EntityType_Philote] UNIQUE ([PhiloteId]),
        CONSTRAINT [UQ_EntityType_Code] UNIQUE ([EntityTypeCode]),
        CONSTRAINT [UQ_EntityType_Target] UNIQUE ([TargetSchemaName], [TargetTableName]),
        CONSTRAINT [CK_EntityType_Philote_Equals_Id] CHECK ([EntityTypeId] = [PhiloteId]),
        CONSTRAINT [CK_EntityType_Code_NotEmpty] CHECK (DATALENGTH([EntityTypeCode]) > 0),
        CONSTRAINT [CK_EntityType_Target_NotEmpty]
            CHECK (DATALENGTH([TargetSchemaName]) > 0 AND DATALENGTH([TargetTableName]) > 0 AND DATALENGTH([TargetKeyColumnName]) > 0)
    );

    CREATE TABLE [ATAPUtilities].[Entity]
    (
        [EntityId] uniqueidentifier NOT NULL,
        [PhiloteId] uniqueidentifier NOT NULL,
        [EntityTypeId] uniqueidentifier NOT NULL,
        [OwningSystemCode] nvarchar(128) COLLATE Latin1_General_100_BIN2 NULL,
        [RecordedAtUtc] datetime2(7) NOT NULL CONSTRAINT [DF_Entity_RecordedAtUtc] DEFAULT (SYSUTCDATETIME()),
        CONSTRAINT [PK_Entity] PRIMARY KEY ([EntityId]),
        CONSTRAINT [FK_Entity_Philote] FOREIGN KEY ([PhiloteId])
            REFERENCES [ATAPUtilities].[Philote] ([PhiloteId]) ON DELETE NO ACTION ON UPDATE NO ACTION,
        CONSTRAINT [FK_Entity_EntityType] FOREIGN KEY ([EntityTypeId])
            REFERENCES [ATAPUtilities].[EntityType] ([EntityTypeId]) ON DELETE NO ACTION ON UPDATE NO ACTION,
        CONSTRAINT [UQ_Entity_Philote] UNIQUE ([PhiloteId]),
        CONSTRAINT [UQ_Entity_Id_Type] UNIQUE ([EntityId], [EntityTypeId]),
        CONSTRAINT [CK_Entity_Philote_Equals_Id] CHECK ([EntityId] = [PhiloteId])
    );

    EXEC sys.sp_executesql N'CREATE PROCEDURE [ATAPUtilities].[AssertEntityTypeLocators]
WITH EXECUTE AS OWNER
AS
BEGIN
    SET NOCOUNT ON;
    IF EXISTS (
        SELECT 1
        FROM ATAPUtilities.EntityType AS e
        WHERE NOT EXISTS (
            SELECT 1
            FROM sys.schemas AS s
            JOIN sys.tables AS t ON t.schema_id = s.schema_id
            JOIN sys.columns AS c ON c.object_id = t.object_id
            JOIN sys.index_columns AS ic ON ic.object_id = t.object_id AND ic.column_id = c.column_id
            JOIN sys.indexes AS k ON k.object_id = t.object_id AND k.index_id = ic.index_id
            WHERE s.name = e.TargetSchemaName AND t.name = e.TargetTableName
              AND c.name = e.TargetKeyColumnName AND c.system_type_id = TYPE_ID(N''uniqueidentifier'')
              AND c.is_nullable = 0 AND k.is_unique = 1 AND k.has_filter = 0
              AND k.is_disabled = 0 AND k.is_hypothetical = 0 AND ic.key_ordinal = 1
              AND NOT EXISTS (SELECT 1 FROM sys.index_columns AS more
                  WHERE more.object_id = k.object_id AND more.index_id = k.index_id AND more.key_ordinal > 1)
        )
    ) THROW 59041, ''Unresolved entity type locator or incompatible unique identity key.'', 1;
END;';
    EXEC sys.sp_executesql N'CREATE TRIGGER [ATAPUtilities].[TR_EntityType_ValidateLocator]
ON [ATAPUtilities].[EntityType] AFTER INSERT, UPDATE AS
BEGIN
    SET NOCOUNT ON;
    EXEC ATAPUtilities.AssertEntityTypeLocators;
END;';

    /* RuleKind: archived V00010 shape plus LanguageName, Description and GrammarFilePath (V6-D11). */
    CREATE TABLE [ATAPUtilities].[RuleKind]
    (
        [RuleKindId] uniqueidentifier NOT NULL,
        [PhiloteId] uniqueidentifier NOT NULL,
        [RuleKindCode] varchar(64) NOT NULL,
        [RuleKindName] nvarchar(128) NOT NULL,
        [LanguageName] nvarchar(64) NOT NULL,
        [Description] nvarchar(400) NULL,
        [GrammarFilePath] nvarchar(400) NULL,
        CONSTRAINT [PK_RuleKind]
            PRIMARY KEY ([RuleKindId]),
        CONSTRAINT [FK_RuleKind_Philote]
            FOREIGN KEY ([PhiloteId])
            REFERENCES [ATAPUtilities].[Philote] ([PhiloteId])
            ON DELETE NO ACTION
            ON UPDATE NO ACTION,
        CONSTRAINT [UQ_RuleKind_Philote]
            UNIQUE ([PhiloteId]),
        CONSTRAINT [UQ_RuleKind_Code]
            UNIQUE ([RuleKindCode]),
        CONSTRAINT [UQ_RuleKind_Name]
            UNIQUE ([RuleKindName]),
        CONSTRAINT [CK_RuleKind_Philote_Equals_Id]
            CHECK ([RuleKindId] = [PhiloteId]),
        CONSTRAINT [CK_RuleKind_Code_NotEmpty]
            CHECK (DATALENGTH([RuleKindCode]) > 0),
        CONSTRAINT [CK_RuleKind_Name_NotEmpty]
            CHECK (DATALENGTH([RuleKindName]) > 0),
        CONSTRAINT [CK_RuleKind_Language_NotEmpty]
            CHECK (DATALENGTH([LanguageName]) > 0)
    );

    /* Copied verbatim: V00010__Create_ATAPUtilities_Initial_Schema_And_Seed.sql lines 96-161 */
    IF OBJECT_ID(N'[ATAPUtilities].[RulePrimitive]', N'U') IS NULL
    BEGIN
        CREATE TABLE [ATAPUtilities].[RulePrimitive]
        (
            [RulePrimitiveId] uniqueidentifier NOT NULL,
            [PhiloteId] uniqueidentifier NOT NULL,
            [RuleKindId] uniqueidentifier NOT NULL,
            [RulePrimitiveCode] nvarchar(128) NOT NULL,
            CONSTRAINT [PK_RulePrimitive]
                PRIMARY KEY ([RulePrimitiveId]),
            CONSTRAINT [FK_RulePrimitive_Philote]
                FOREIGN KEY ([PhiloteId])
                REFERENCES [ATAPUtilities].[Philote] ([PhiloteId])
                ON DELETE NO ACTION
                ON UPDATE NO ACTION,
            CONSTRAINT [FK_RulePrimitive_RuleKind]
                FOREIGN KEY ([RuleKindId])
                REFERENCES [ATAPUtilities].[RuleKind] ([RuleKindId])
                ON DELETE NO ACTION
                ON UPDATE NO ACTION,
            CONSTRAINT [UQ_RulePrimitive_Philote]
                UNIQUE ([PhiloteId]),
            CONSTRAINT [UQ_RulePrimitive_RuleKind_Code]
                UNIQUE ([RuleKindId], [RulePrimitiveCode]),
            CONSTRAINT [UQ_RulePrimitive_Id_RuleKind]
                UNIQUE ([RulePrimitiveId], [RuleKindId]),
            CONSTRAINT [CK_RulePrimitive_Philote_Equals_Id]
                CHECK ([RulePrimitiveId] = [PhiloteId]),
            CONSTRAINT [CK_RulePrimitive_Code_NotEmpty]
                CHECK (DATALENGTH([RulePrimitiveCode]) > 0)
        );
    END;

    IF OBJECT_ID(N'[ATAPUtilities].[RulePrimitiveInput]', N'U') IS NULL
    BEGIN
        CREATE TABLE [ATAPUtilities].[RulePrimitiveInput]
        (
            [RulePrimitiveInputId] uniqueidentifier NOT NULL,
            [RulePrimitiveId] uniqueidentifier NOT NULL,
            [InputName] nvarchar(128) NOT NULL,
            [InputType] nvarchar(256) NOT NULL,
            [InputDescription] nvarchar(1024) NOT NULL,
            [DefaultValue] nvarchar(4000) NULL,
            [IsRequired] bit NOT NULL,
            [Ordinal] int NOT NULL,
            CONSTRAINT [PK_RulePrimitiveInput]
                PRIMARY KEY ([RulePrimitiveInputId]),
            CONSTRAINT [FK_RulePrimitiveInput_RulePrimitive]
                FOREIGN KEY ([RulePrimitiveId])
                REFERENCES [ATAPUtilities].[RulePrimitive] ([RulePrimitiveId])
                ON DELETE NO ACTION
                ON UPDATE NO ACTION,
            CONSTRAINT [UQ_RulePrimitiveInput_Name]
                UNIQUE ([RulePrimitiveId], [InputName]),
            CONSTRAINT [UQ_RulePrimitiveInput_Ordinal]
                UNIQUE ([RulePrimitiveId], [Ordinal]),
            CONSTRAINT [CK_RulePrimitiveInput_Name_NotEmpty]
                CHECK (DATALENGTH([InputName]) > 0),
            CONSTRAINT [CK_RulePrimitiveInput_Type_NotEmpty]
                CHECK (DATALENGTH([InputType]) > 0),
            CONSTRAINT [CK_RulePrimitiveInput_Description_NotEmpty]
                CHECK (DATALENGTH([InputDescription]) > 0),
            CONSTRAINT [CK_RulePrimitiveInput_Ordinal_NonNegative]
                CHECK ([Ordinal] >= 0)
        );
    END;

    /*
      Rule: archived V00010 shape without RulePrimitiveId (V6-D35).
      RuleComposition is the only place that names the primitives of a rule.
      UQ_Rule_Id_RuleKind is new; RuleComposition needs it for its composite foreign key.
    */
    CREATE TABLE [ATAPUtilities].[Rule]
    (
        [RuleId] uniqueidentifier NOT NULL,
        [PhiloteId] uniqueidentifier NOT NULL,
        [RuleKindId] uniqueidentifier NOT NULL,
        [RuleCode] varchar(128) NOT NULL,
        [RuleBody] nvarchar(max) NOT NULL,
        CONSTRAINT [PK_Rule]
            PRIMARY KEY ([RuleId]),
        CONSTRAINT [FK_Rule_Philote]
            FOREIGN KEY ([PhiloteId])
            REFERENCES [ATAPUtilities].[Philote] ([PhiloteId])
            ON DELETE NO ACTION
            ON UPDATE NO ACTION,
        CONSTRAINT [FK_Rule_RuleKind]
            FOREIGN KEY ([RuleKindId])
            REFERENCES [ATAPUtilities].[RuleKind] ([RuleKindId])
            ON DELETE NO ACTION
            ON UPDATE NO ACTION,
        CONSTRAINT [UQ_Rule_Philote]
            UNIQUE ([PhiloteId]),
        CONSTRAINT [UQ_Rule_RuleKind_Code]
            UNIQUE ([RuleKindId], [RuleCode]),
        CONSTRAINT [UQ_Rule_Id_RuleKind]
            UNIQUE ([RuleId], [RuleKindId]),
        CONSTRAINT [CK_Rule_Philote_Equals_Id]
            CHECK ([RuleId] = [PhiloteId]),
        CONSTRAINT [CK_Rule_Code_NotEmpty]
            CHECK (DATALENGTH([RuleCode]) > 0),
        CONSTRAINT [CK_Rule_Body_NotEmpty]
            CHECK (DATALENGTH([RuleBody]) > 0)
    );

    /* Copied verbatim: V00010__Create_ATAPUtilities_Initial_Schema_And_Seed.sql lines 203-303 */
    IF OBJECT_ID(N'[ATAPUtilities].[RuleSet]', N'U') IS NULL
    BEGIN
        CREATE TABLE [ATAPUtilities].[RuleSet]
        (
            [RuleSetId] uniqueidentifier NOT NULL,
            [PhiloteId] uniqueidentifier NOT NULL,
            [RuleSetCode] varchar(128) NOT NULL,
            CONSTRAINT [PK_RuleSet]
                PRIMARY KEY ([RuleSetId]),
            CONSTRAINT [FK_RuleSet_Philote]
                FOREIGN KEY ([PhiloteId])
                REFERENCES [ATAPUtilities].[Philote] ([PhiloteId])
                ON DELETE NO ACTION
                ON UPDATE NO ACTION,
            CONSTRAINT [UQ_RuleSet_Philote]
                UNIQUE ([PhiloteId]),
            CONSTRAINT [UQ_RuleSet_Code]
                UNIQUE ([RuleSetCode]),
            CONSTRAINT [CK_RuleSet_Philote_Equals_Id]
                CHECK ([RuleSetId] = [PhiloteId]),
            CONSTRAINT [CK_RuleSet_Code_NotEmpty]
                CHECK (DATALENGTH([RuleSetCode]) > 0)
        );
    END;

    IF OBJECT_ID(N'[ATAPUtilities].[RuleSetRule]', N'U') IS NULL
    BEGIN
        CREATE TABLE [ATAPUtilities].[RuleSetRule]
        (
            [RuleSetId] uniqueidentifier NOT NULL,
            [RuleId] uniqueidentifier NOT NULL,
            [Ordinal] int NOT NULL,
            CONSTRAINT [PK_RuleSetRule]
                PRIMARY KEY ([RuleSetId], [RuleId]),
            CONSTRAINT [FK_RuleSetRule_RuleSet]
                FOREIGN KEY ([RuleSetId])
                REFERENCES [ATAPUtilities].[RuleSet] ([RuleSetId])
                ON DELETE NO ACTION
                ON UPDATE NO ACTION,
            CONSTRAINT [FK_RuleSetRule_Rule]
                FOREIGN KEY ([RuleId])
                REFERENCES [ATAPUtilities].[Rule] ([RuleId])
                ON DELETE NO ACTION
                ON UPDATE NO ACTION,
            CONSTRAINT [UQ_RuleSetRule_Ordinal]
                UNIQUE ([RuleSetId], [Ordinal]),
            CONSTRAINT [CK_RuleSetRule_Ordinal_NonNegative]
                CHECK ([Ordinal] >= 0)
        );
    END;

    IF OBJECT_ID(N'[ATAPUtilities].[BuildSet]', N'U') IS NULL
    BEGIN
        CREATE TABLE [ATAPUtilities].[BuildSet]
        (
            [BuildSetId] uniqueidentifier NOT NULL,
            [PhiloteId] uniqueidentifier NOT NULL,
            [BuildSetCode] varchar(128) NOT NULL,
            CONSTRAINT [PK_BuildSet]
                PRIMARY KEY ([BuildSetId]),
            CONSTRAINT [FK_BuildSet_Philote]
                FOREIGN KEY ([PhiloteId])
                REFERENCES [ATAPUtilities].[Philote] ([PhiloteId])
                ON DELETE NO ACTION
                ON UPDATE NO ACTION,
            CONSTRAINT [UQ_BuildSet_Philote]
                UNIQUE ([PhiloteId]),
            CONSTRAINT [UQ_BuildSet_Code]
                UNIQUE ([BuildSetCode]),
            CONSTRAINT [CK_BuildSet_Philote_Equals_Id]
                CHECK ([BuildSetId] = [PhiloteId]),
            CONSTRAINT [CK_BuildSet_Code_NotEmpty]
                CHECK (DATALENGTH([BuildSetCode]) > 0)
        );
    END;

    IF OBJECT_ID(N'[ATAPUtilities].[BuildSetRuleSet]', N'U') IS NULL
    BEGIN
        CREATE TABLE [ATAPUtilities].[BuildSetRuleSet]
        (
            [BuildSetId] uniqueidentifier NOT NULL,
            [RuleSetId] uniqueidentifier NOT NULL,
            [Ordinal] int NOT NULL,
            CONSTRAINT [PK_BuildSetRuleSet]
                PRIMARY KEY ([BuildSetId], [RuleSetId]),
            CONSTRAINT [FK_BuildSetRuleSet_BuildSet]
                FOREIGN KEY ([BuildSetId])
                REFERENCES [ATAPUtilities].[BuildSet] ([BuildSetId])
                ON DELETE NO ACTION
                ON UPDATE NO ACTION,
            CONSTRAINT [FK_BuildSetRuleSet_RuleSet]
                FOREIGN KEY ([RuleSetId])
                REFERENCES [ATAPUtilities].[RuleSet] ([RuleSetId])
                ON DELETE NO ACTION
                ON UPDATE NO ACTION,
            CONSTRAINT [UQ_BuildSetRuleSet_Ordinal]
                UNIQUE ([BuildSetId], [Ordinal]),
            CONSTRAINT [CK_BuildSetRuleSet_Ordinal_NonNegative]
                CHECK ([Ordinal] >= 0)
        );
    END;

    /* Copied verbatim: V00010__Create_ATAPUtilities_Initial_Schema_And_Seed.sql lines 535-1569 */
    /* PTV-430: aggregate-owned temporal mutation boundary. */
    IF TYPE_ID(N'ATAPUtilities.PhiloteValidityPeriodSetInput') IS NULL
    BEGIN
    EXEC sys.sp_executesql N'CREATE TYPE [ATAPUtilities].[PhiloteValidityPeriodSetInput] AS TABLE
(
    [PhiloteValidityPeriodId] uniqueidentifier NOT NULL,
    [PreviousValidToUtc] datetime2(7) NULL,
    [ValidFromUtc] datetime2(7) NOT NULL,
    [ValidToUtc] datetime2(7) NULL,
    PRIMARY KEY ([PhiloteValidityPeriodId]),
    UNIQUE ([ValidFromUtc]),
    UNIQUE ([ValidToUtc]),
    UNIQUE ([PreviousValidToUtc])
);';
    END;

    EXEC sys.sp_executesql N'CREATE PROCEDURE [ATAPUtilities].[ReplacePhiloteValidityPeriodSet]
    @PhiloteId uniqueidentifier,
    @Periods [ATAPUtilities].[PhiloteValidityPeriodSetInput] READONLY
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;

    IF @PhiloteId IS NULL
        THROW 55200, ''PhiloteId is required.'', 1;

    BEGIN TRY
        BEGIN TRANSACTION;

        DECLARE @LockResult int;
        DECLARE @LockResource nvarchar(255) =
            N''ATAPUtilities.PhiloteValidityPeriod:''
            + LOWER(CONVERT(nvarchar(36), @PhiloteId));

        EXEC @LockResult = sys.sp_getapplock
            @Resource = @LockResource,
            @LockMode = ''Exclusive'',
            @LockOwner = ''Transaction'',
            @LockTimeout = 15000,
            @DbPrincipal = ''public'';

        IF @LockResult < 0
            THROW 55201, ''Unable to acquire the Philote temporal-validity writer lock.'', 1;

        IF NOT EXISTS
        (
            SELECT 1
            FROM [ATAPUtilities].[Philote] WITH (UPDLOCK, HOLDLOCK)
            WHERE [PhiloteId] = @PhiloteId
        )
            THROW 55202, ''The parent Philote does not exist.'', 1;

        DECLARE @Current TABLE
        (
            [PhiloteValidityPeriodId] uniqueidentifier NOT NULL PRIMARY KEY,
            [PreviousValidToUtc] datetime2(7) NULL,
            [ValidFromUtc] datetime2(7) NOT NULL,
            [ValidToUtc] datetime2(7) NULL
        );

        INSERT INTO @Current
        SELECT
            [PhiloteValidityPeriodId],
            [PreviousValidToUtc],
            [ValidFromUtc],
            [ValidToUtc]
        FROM [ATAPUtilities].[PhiloteValidityPeriod] WITH (UPDLOCK, HOLDLOCK)
        WHERE [PhiloteId] = @PhiloteId;

        IF EXISTS
        (
            SELECT 1
            FROM @Periods
            WHERE [ValidToUtc] IS NOT NULL
              AND [ValidFromUtc] >= [ValidToUtc]
        )
            THROW 55203, ''Every bounded period must be non-empty and forward.'', 1;

        IF EXISTS
        (
            SELECT 1
            FROM @Periods
            WHERE [PreviousValidToUtc] IS NOT NULL
              AND [PreviousValidToUtc] > [ValidFromUtc]
        )
            THROW 55204, ''A predecessor end cannot be after the period start.'', 1;

        IF (SELECT COUNT_BIG(*) FROM @Periods) > 0
           AND (SELECT COUNT_BIG(*) FROM @Periods WHERE [PreviousValidToUtc] IS NULL) <> 1
            THROW 55205, ''A non-empty period set must contain exactly one first row.'', 1;

        IF EXISTS
        (
            SELECT 1
            FROM @Periods AS successor
            WHERE successor.[PreviousValidToUtc] IS NOT NULL
              AND NOT EXISTS
              (
                  SELECT 1
                  FROM @Periods AS predecessor
                  WHERE predecessor.[ValidToUtc] = successor.[PreviousValidToUtc]
              )
        )
            THROW 55206, ''Every non-first period must reference an existing predecessor end.'', 1;

        DECLARE @DeleteId uniqueidentifier;
        WHILE EXISTS
        (
            SELECT 1
            FROM [ATAPUtilities].[PhiloteValidityPeriod]
            WHERE [PhiloteId] = @PhiloteId
        )
        BEGIN
            SELECT TOP (1) @DeleteId = [PhiloteValidityPeriodId]
            FROM [ATAPUtilities].[PhiloteValidityPeriod]
            WHERE [PhiloteId] = @PhiloteId
            ORDER BY [ValidFromUtc] DESC, [PhiloteValidityPeriodId] DESC;

            DELETE FROM [ATAPUtilities].[PhiloteValidityPeriod]
            WHERE [PhiloteValidityPeriodId] = @DeleteId;
        END;

        DECLARE @Pending TABLE
        (
            [PhiloteValidityPeriodId] uniqueidentifier NOT NULL PRIMARY KEY,
            [PreviousValidToUtc] datetime2(7) NULL,
            [ValidFromUtc] datetime2(7) NOT NULL,
            [ValidToUtc] datetime2(7) NULL
        );

        INSERT INTO @Pending
        SELECT
            [PhiloteValidityPeriodId],
            [PreviousValidToUtc],
            [ValidFromUtc],
            [ValidToUtc]
        FROM @Periods;

        DECLARE @InsertId uniqueidentifier;
        DECLARE @PreviousValidToUtc datetime2(7);
        DECLARE @ValidFromUtc datetime2(7);
        DECLARE @ValidToUtc datetime2(7);

        WHILE EXISTS (SELECT 1 FROM @Pending)
        BEGIN
            SELECT TOP (1)
                @InsertId = [PhiloteValidityPeriodId],
                @PreviousValidToUtc = [PreviousValidToUtc],
                @ValidFromUtc = [ValidFromUtc],
                @ValidToUtc = [ValidToUtc]
            FROM @Pending
            ORDER BY [ValidFromUtc], [PhiloteValidityPeriodId];

            INSERT INTO [ATAPUtilities].[PhiloteValidityPeriod]
            (
                [PhiloteValidityPeriodId],
                [PhiloteId],
                [PreviousValidToUtc],
                [ValidFromUtc],
                [ValidToUtc]
            )
            VALUES
            (
                @InsertId,
                @PhiloteId,
                @PreviousValidToUtc,
                @ValidFromUtc,
                @ValidToUtc
            );

            DELETE FROM @Pending
            WHERE [PhiloteValidityPeriodId] = @InsertId;
        END;

        IF EXISTS
        (
            SELECT [PhiloteValidityPeriodId], [PreviousValidToUtc], [ValidFromUtc], [ValidToUtc]
            FROM [ATAPUtilities].[PhiloteValidityPeriod]
            WHERE [PhiloteId] = @PhiloteId
            EXCEPT
            SELECT [PhiloteValidityPeriodId], [PreviousValidToUtc], [ValidFromUtc], [ValidToUtc]
            FROM @Periods
        ) OR EXISTS
        (
            SELECT [PhiloteValidityPeriodId], [PreviousValidToUtc], [ValidFromUtc], [ValidToUtc]
            FROM @Periods
            EXCEPT
            SELECT [PhiloteValidityPeriodId], [PreviousValidToUtc], [ValidFromUtc], [ValidToUtc]
            FROM [ATAPUtilities].[PhiloteValidityPeriod]
            WHERE [PhiloteId] = @PhiloteId
        )
            THROW 55207, ''The persisted period set differs from the validated desired set.'', 1;

        COMMIT TRANSACTION;

        SELECT
            [PhiloteValidityPeriodId],
            [PhiloteId],
            [PreviousValidToUtc],
            [ValidFromUtc],
            [ValidToUtc]
        FROM [ATAPUtilities].[PhiloteValidityPeriod]
        WHERE [PhiloteId] = @PhiloteId
        ORDER BY [ValidFromUtc], [PhiloteValidityPeriodId];

        RETURN 0;
    END TRY
    BEGIN CATCH
        IF XACT_STATE() <> 0
            ROLLBACK TRANSACTION;
        THROW;
    END CATCH;
END;';

    EXEC sys.sp_executesql N'CREATE PROCEDURE [ATAPUtilities].[CreateFirstPhiloteValidityPeriod]
    @PhiloteId uniqueidentifier,
    @PhiloteValidityPeriodId uniqueidentifier,
    @ValidFromUtc datetime2(7),
    @ValidToUtc datetime2(7)
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;

    IF @PhiloteId IS NULL
        THROW 55230, ''PhiloteId is required.'', 1;
    IF @PhiloteValidityPeriodId IS NULL
        THROW 55231, ''PhiloteValidityPeriodId is required.'', 1;
    IF @ValidFromUtc IS NULL
        THROW 55232, ''ValidFromUtc is required.'', 1;
    BEGIN TRY
        BEGIN TRANSACTION;

        DECLARE @LockResult int;
        DECLARE @LockResource nvarchar(255) =
            N''ATAPUtilities.PhiloteValidityPeriod:''
            + LOWER(CONVERT(nvarchar(36), @PhiloteId));

        EXEC @LockResult = sys.sp_getapplock
            @Resource = @LockResource,
            @LockMode = ''Exclusive'',
            @LockOwner = ''Transaction'',
            @LockTimeout = 15000,
            @DbPrincipal = ''public'';

        IF @LockResult < 0
            THROW 55220, ''Unable to acquire the Philote temporal-validity writer lock.'', 1;

        IF NOT EXISTS
        (
            SELECT 1
            FROM [ATAPUtilities].[Philote] WITH (UPDLOCK, HOLDLOCK)
            WHERE [PhiloteId] = @PhiloteId
        )
            THROW 55221, ''The parent Philote does not exist.'', 1;

        DECLARE @Desired [ATAPUtilities].[PhiloteValidityPeriodSetInput];

        INSERT INTO @Desired
        (
            [PhiloteValidityPeriodId],
            [PreviousValidToUtc],
            [ValidFromUtc],
            [ValidToUtc]
        )
        SELECT
            [PhiloteValidityPeriodId],
            [PreviousValidToUtc],
            [ValidFromUtc],
            [ValidToUtc]
        FROM [ATAPUtilities].[PhiloteValidityPeriod] WITH (UPDLOCK, HOLDLOCK)
        WHERE [PhiloteId] = @PhiloteId;

        IF EXISTS (SELECT 1 FROM @Desired)
            THROW 55233, ''The Philote already has a validity period.'', 1;

        INSERT INTO @Desired
        (
            [PhiloteValidityPeriodId], [PreviousValidToUtc], [ValidFromUtc], [ValidToUtc]
        )
        VALUES
        (
            @PhiloteValidityPeriodId, NULL, @ValidFromUtc, @ValidToUtc
        );

        DECLARE @Result TABLE
        (
            [PhiloteValidityPeriodId] uniqueidentifier NOT NULL,
            [PhiloteId] uniqueidentifier NOT NULL,
            [PreviousValidToUtc] datetime2(7) NULL,
            [ValidFromUtc] datetime2(7) NOT NULL,
            [ValidToUtc] datetime2(7) NULL
        );
        DECLARE @ReturnCode int;

        INSERT INTO @Result
        EXEC @ReturnCode = [ATAPUtilities].[ReplacePhiloteValidityPeriodSet]
            @PhiloteId = @PhiloteId,
            @Periods = @Desired;

        COMMIT TRANSACTION;

        SELECT
            [PhiloteValidityPeriodId],
            [PhiloteId],
            [PreviousValidToUtc],
            [ValidFromUtc],
            [ValidToUtc]
        FROM @Result
        ORDER BY [ValidFromUtc], [PhiloteValidityPeriodId];

        RETURN @ReturnCode;
    END TRY
    BEGIN CATCH
        IF XACT_STATE() <> 0
            ROLLBACK TRANSACTION;
        THROW;
    END CATCH;
END;';

    EXEC sys.sp_executesql N'CREATE PROCEDURE [ATAPUtilities].[CloseCurrentPhiloteValidityPeriod]
    @PhiloteId uniqueidentifier,
    @ExpectedPhiloteValidityPeriodId uniqueidentifier,
    @ValidToUtc datetime2(7)
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;

    IF @PhiloteId IS NULL
        THROW 55240, ''PhiloteId is required.'', 1;
    IF @ExpectedPhiloteValidityPeriodId IS NULL
        THROW 55241, ''ExpectedPhiloteValidityPeriodId is required.'', 1;
    IF @ValidToUtc IS NULL
        THROW 55242, ''ValidToUtc is required.'', 1;
    BEGIN TRY
        BEGIN TRANSACTION;

        DECLARE @LockResult int;
        DECLARE @LockResource nvarchar(255) =
            N''ATAPUtilities.PhiloteValidityPeriod:''
            + LOWER(CONVERT(nvarchar(36), @PhiloteId));

        EXEC @LockResult = sys.sp_getapplock
            @Resource = @LockResource,
            @LockMode = ''Exclusive'',
            @LockOwner = ''Transaction'',
            @LockTimeout = 15000,
            @DbPrincipal = ''public'';

        IF @LockResult < 0
            THROW 55220, ''Unable to acquire the Philote temporal-validity writer lock.'', 1;

        IF NOT EXISTS
        (
            SELECT 1
            FROM [ATAPUtilities].[Philote] WITH (UPDLOCK, HOLDLOCK)
            WHERE [PhiloteId] = @PhiloteId
        )
            THROW 55221, ''The parent Philote does not exist.'', 1;

        DECLARE @Desired [ATAPUtilities].[PhiloteValidityPeriodSetInput];

        INSERT INTO @Desired
        (
            [PhiloteValidityPeriodId],
            [PreviousValidToUtc],
            [ValidFromUtc],
            [ValidToUtc]
        )
        SELECT
            [PhiloteValidityPeriodId],
            [PreviousValidToUtc],
            [ValidFromUtc],
            [ValidToUtc]
        FROM [ATAPUtilities].[PhiloteValidityPeriod] WITH (UPDLOCK, HOLDLOCK)
        WHERE [PhiloteId] = @PhiloteId;

        IF NOT EXISTS
        (
            SELECT 1
            FROM @Desired
            WHERE [PhiloteValidityPeriodId] = @ExpectedPhiloteValidityPeriodId
              AND [ValidToUtc] IS NULL
        )
            THROW 55243, ''The expected open validity period was not found.'', 1;

        UPDATE @Desired
        SET [ValidToUtc] = @ValidToUtc
        WHERE [PhiloteValidityPeriodId] = @ExpectedPhiloteValidityPeriodId;

        DECLARE @Result TABLE
        (
            [PhiloteValidityPeriodId] uniqueidentifier NOT NULL,
            [PhiloteId] uniqueidentifier NOT NULL,
            [PreviousValidToUtc] datetime2(7) NULL,
            [ValidFromUtc] datetime2(7) NOT NULL,
            [ValidToUtc] datetime2(7) NULL
        );
        DECLARE @ReturnCode int;

        INSERT INTO @Result
        EXEC @ReturnCode = [ATAPUtilities].[ReplacePhiloteValidityPeriodSet]
            @PhiloteId = @PhiloteId,
            @Periods = @Desired;

        COMMIT TRANSACTION;

        SELECT
            [PhiloteValidityPeriodId],
            [PhiloteId],
            [PreviousValidToUtc],
            [ValidFromUtc],
            [ValidToUtc]
        FROM @Result
        ORDER BY [ValidFromUtc], [PhiloteValidityPeriodId];

        RETURN @ReturnCode;
    END TRY
    BEGIN CATCH
        IF XACT_STATE() <> 0
            ROLLBACK TRANSACTION;
        THROW;
    END CATCH;
END;';

    EXEC sys.sp_executesql N'CREATE PROCEDURE [ATAPUtilities].[ReactivatePhiloteValidityPeriod]
    @PhiloteId uniqueidentifier,
    @PhiloteValidityPeriodId uniqueidentifier,
    @ValidFromUtc datetime2(7)
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;

    IF @PhiloteId IS NULL
        THROW 55250, ''PhiloteId is required.'', 1;
    IF @PhiloteValidityPeriodId IS NULL
        THROW 55251, ''PhiloteValidityPeriodId is required.'', 1;
    IF @ValidFromUtc IS NULL
        THROW 55252, ''ValidFromUtc is required.'', 1;
    BEGIN TRY
        BEGIN TRANSACTION;

        DECLARE @LockResult int;
        DECLARE @LockResource nvarchar(255) =
            N''ATAPUtilities.PhiloteValidityPeriod:''
            + LOWER(CONVERT(nvarchar(36), @PhiloteId));

        EXEC @LockResult = sys.sp_getapplock
            @Resource = @LockResource,
            @LockMode = ''Exclusive'',
            @LockOwner = ''Transaction'',
            @LockTimeout = 15000,
            @DbPrincipal = ''public'';

        IF @LockResult < 0
            THROW 55220, ''Unable to acquire the Philote temporal-validity writer lock.'', 1;

        IF NOT EXISTS
        (
            SELECT 1
            FROM [ATAPUtilities].[Philote] WITH (UPDLOCK, HOLDLOCK)
            WHERE [PhiloteId] = @PhiloteId
        )
            THROW 55221, ''The parent Philote does not exist.'', 1;

        DECLARE @Desired [ATAPUtilities].[PhiloteValidityPeriodSetInput];

        INSERT INTO @Desired
        (
            [PhiloteValidityPeriodId],
            [PreviousValidToUtc],
            [ValidFromUtc],
            [ValidToUtc]
        )
        SELECT
            [PhiloteValidityPeriodId],
            [PreviousValidToUtc],
            [ValidFromUtc],
            [ValidToUtc]
        FROM [ATAPUtilities].[PhiloteValidityPeriod] WITH (UPDLOCK, HOLDLOCK)
        WHERE [PhiloteId] = @PhiloteId;

        IF NOT EXISTS (SELECT 1 FROM @Desired)
            THROW 55253, ''Reactivation requires an existing bounded period.'', 1;
        IF EXISTS (SELECT 1 FROM @Desired WHERE [ValidToUtc] IS NULL)
            THROW 55254, ''The Philote already has an open validity period.'', 1;

        DECLARE @LastValidToUtc datetime2(7) =
        (
            SELECT MAX([ValidToUtc])
            FROM @Desired
        );

        IF @ValidFromUtc <= @LastValidToUtc
            THROW 55255, ''Reactivation must begin after a strict gap.'', 1;

        INSERT INTO @Desired
        (
            [PhiloteValidityPeriodId], [PreviousValidToUtc], [ValidFromUtc], [ValidToUtc]
        )
        VALUES
        (
            @PhiloteValidityPeriodId, @LastValidToUtc, @ValidFromUtc, NULL
        );

        DECLARE @Result TABLE
        (
            [PhiloteValidityPeriodId] uniqueidentifier NOT NULL,
            [PhiloteId] uniqueidentifier NOT NULL,
            [PreviousValidToUtc] datetime2(7) NULL,
            [ValidFromUtc] datetime2(7) NOT NULL,
            [ValidToUtc] datetime2(7) NULL
        );
        DECLARE @ReturnCode int;

        INSERT INTO @Result
        EXEC @ReturnCode = [ATAPUtilities].[ReplacePhiloteValidityPeriodSet]
            @PhiloteId = @PhiloteId,
            @Periods = @Desired;

        COMMIT TRANSACTION;

        SELECT
            [PhiloteValidityPeriodId],
            [PhiloteId],
            [PreviousValidToUtc],
            [ValidFromUtc],
            [ValidToUtc]
        FROM @Result
        ORDER BY [ValidFromUtc], [PhiloteValidityPeriodId];

        RETURN @ReturnCode;
    END TRY
    BEGIN CATCH
        IF XACT_STATE() <> 0
            ROLLBACK TRANSACTION;
        THROW;
    END CATCH;
END;';

    EXEC sys.sp_executesql N'CREATE PROCEDURE [ATAPUtilities].[CorrectPhiloteValidityPeriodBoundary]
    @PhiloteId uniqueidentifier,
    @PhiloteValidityPeriodId uniqueidentifier,
    @ExpectedValidFromUtc datetime2(7),
    @ExpectedValidToUtc datetime2(7),
    @NewValidFromUtc datetime2(7),
    @NewValidToUtc datetime2(7)
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;

    IF @PhiloteId IS NULL
        THROW 55260, ''PhiloteId is required.'', 1;
    IF @PhiloteValidityPeriodId IS NULL
        THROW 55261, ''PhiloteValidityPeriodId is required.'', 1;
    IF @ExpectedValidFromUtc IS NULL
        THROW 55262, ''ExpectedValidFromUtc is required.'', 1;
    IF @NewValidFromUtc IS NULL
        THROW 55263, ''NewValidFromUtc is required.'', 1;
    BEGIN TRY
        BEGIN TRANSACTION;

        DECLARE @LockResult int;
        DECLARE @LockResource nvarchar(255) =
            N''ATAPUtilities.PhiloteValidityPeriod:''
            + LOWER(CONVERT(nvarchar(36), @PhiloteId));

        EXEC @LockResult = sys.sp_getapplock
            @Resource = @LockResource,
            @LockMode = ''Exclusive'',
            @LockOwner = ''Transaction'',
            @LockTimeout = 15000,
            @DbPrincipal = ''public'';

        IF @LockResult < 0
            THROW 55220, ''Unable to acquire the Philote temporal-validity writer lock.'', 1;

        IF NOT EXISTS
        (
            SELECT 1
            FROM [ATAPUtilities].[Philote] WITH (UPDLOCK, HOLDLOCK)
            WHERE [PhiloteId] = @PhiloteId
        )
            THROW 55221, ''The parent Philote does not exist.'', 1;

        DECLARE @Desired [ATAPUtilities].[PhiloteValidityPeriodSetInput];

        INSERT INTO @Desired
        (
            [PhiloteValidityPeriodId],
            [PreviousValidToUtc],
            [ValidFromUtc],
            [ValidToUtc]
        )
        SELECT
            [PhiloteValidityPeriodId],
            [PreviousValidToUtc],
            [ValidFromUtc],
            [ValidToUtc]
        FROM [ATAPUtilities].[PhiloteValidityPeriod] WITH (UPDLOCK, HOLDLOCK)
        WHERE [PhiloteId] = @PhiloteId;

        IF NOT EXISTS
        (
            SELECT 1
            FROM @Desired
            WHERE [PhiloteValidityPeriodId] = @PhiloteValidityPeriodId
              AND [ValidFromUtc] = @ExpectedValidFromUtc
              AND
              (
                  [ValidToUtc] = @ExpectedValidToUtc
                  OR ([ValidToUtc] IS NULL AND @ExpectedValidToUtc IS NULL)
              )
        )
            THROW 55264, ''The expected validity-period boundaries are stale or absent.'', 1;

        IF @ExpectedValidToUtc IS NOT NULL
        BEGIN
            UPDATE @Desired
            SET [PreviousValidToUtc] = @NewValidToUtc
            WHERE [PreviousValidToUtc] = @ExpectedValidToUtc
              AND [PhiloteValidityPeriodId] <> @PhiloteValidityPeriodId;
        END;

        UPDATE @Desired
        SET
            [ValidFromUtc] = @NewValidFromUtc,
            [ValidToUtc] = @NewValidToUtc
        WHERE [PhiloteValidityPeriodId] = @PhiloteValidityPeriodId;

        DECLARE @Result TABLE
        (
            [PhiloteValidityPeriodId] uniqueidentifier NOT NULL,
            [PhiloteId] uniqueidentifier NOT NULL,
            [PreviousValidToUtc] datetime2(7) NULL,
            [ValidFromUtc] datetime2(7) NOT NULL,
            [ValidToUtc] datetime2(7) NULL
        );
        DECLARE @ReturnCode int;

        INSERT INTO @Result
        EXEC @ReturnCode = [ATAPUtilities].[ReplacePhiloteValidityPeriodSet]
            @PhiloteId = @PhiloteId,
            @Periods = @Desired;

        COMMIT TRANSACTION;

        SELECT
            [PhiloteValidityPeriodId],
            [PhiloteId],
            [PreviousValidToUtc],
            [ValidFromUtc],
            [ValidToUtc]
        FROM @Result
        ORDER BY [ValidFromUtc], [PhiloteValidityPeriodId];

        RETURN @ReturnCode;
    END TRY
    BEGIN CATCH
        IF XACT_STATE() <> 0
            ROLLBACK TRANSACTION;
        THROW;
    END CATCH;
END;';

    EXEC sys.sp_executesql N'CREATE PROCEDURE [ATAPUtilities].[SplitPhiloteValidityPeriod]
    @PhiloteId uniqueidentifier,
    @PhiloteValidityPeriodId uniqueidentifier,
    @ExpectedValidFromUtc datetime2(7),
    @ExpectedValidToUtc datetime2(7),
    @SplitUtc datetime2(7),
    @NewLaterPhiloteValidityPeriodId uniqueidentifier
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;

    IF @PhiloteId IS NULL
        THROW 55270, ''PhiloteId is required.'', 1;
    IF @PhiloteValidityPeriodId IS NULL
        THROW 55271, ''PhiloteValidityPeriodId is required.'', 1;
    IF @ExpectedValidFromUtc IS NULL
        THROW 55272, ''ExpectedValidFromUtc is required.'', 1;
    IF @ExpectedValidToUtc IS NULL
        THROW 55273, ''ExpectedValidToUtc is required.'', 1;
    IF @SplitUtc IS NULL
        THROW 55274, ''SplitUtc is required.'', 1;
    IF @NewLaterPhiloteValidityPeriodId IS NULL
        THROW 55275, ''NewLaterPhiloteValidityPeriodId is required.'', 1;
    BEGIN TRY
        BEGIN TRANSACTION;

        DECLARE @LockResult int;
        DECLARE @LockResource nvarchar(255) =
            N''ATAPUtilities.PhiloteValidityPeriod:''
            + LOWER(CONVERT(nvarchar(36), @PhiloteId));

        EXEC @LockResult = sys.sp_getapplock
            @Resource = @LockResource,
            @LockMode = ''Exclusive'',
            @LockOwner = ''Transaction'',
            @LockTimeout = 15000,
            @DbPrincipal = ''public'';

        IF @LockResult < 0
            THROW 55220, ''Unable to acquire the Philote temporal-validity writer lock.'', 1;

        IF NOT EXISTS
        (
            SELECT 1
            FROM [ATAPUtilities].[Philote] WITH (UPDLOCK, HOLDLOCK)
            WHERE [PhiloteId] = @PhiloteId
        )
            THROW 55221, ''The parent Philote does not exist.'', 1;

        DECLARE @Desired [ATAPUtilities].[PhiloteValidityPeriodSetInput];

        INSERT INTO @Desired
        (
            [PhiloteValidityPeriodId],
            [PreviousValidToUtc],
            [ValidFromUtc],
            [ValidToUtc]
        )
        SELECT
            [PhiloteValidityPeriodId],
            [PreviousValidToUtc],
            [ValidFromUtc],
            [ValidToUtc]
        FROM [ATAPUtilities].[PhiloteValidityPeriod] WITH (UPDLOCK, HOLDLOCK)
        WHERE [PhiloteId] = @PhiloteId;

        IF NOT EXISTS
        (
            SELECT 1
            FROM @Desired
            WHERE [PhiloteValidityPeriodId] = @PhiloteValidityPeriodId
              AND [ValidFromUtc] = @ExpectedValidFromUtc
              AND [ValidToUtc] = @ExpectedValidToUtc
        )
            THROW 55276, ''The expected bounded validity period is stale or absent.'', 1;

        IF @SplitUtc <= @ExpectedValidFromUtc OR @SplitUtc >= @ExpectedValidToUtc
            THROW 55277, ''SplitUtc must be strictly inside the bounded period.'', 1;

        UPDATE @Desired
        SET [ValidToUtc] = @SplitUtc
        WHERE [PhiloteValidityPeriodId] = @PhiloteValidityPeriodId;

        INSERT INTO @Desired
        (
            [PhiloteValidityPeriodId], [PreviousValidToUtc], [ValidFromUtc], [ValidToUtc]
        )
        VALUES
        (
            @NewLaterPhiloteValidityPeriodId, @SplitUtc, @SplitUtc, @ExpectedValidToUtc
        );

        DECLARE @Result TABLE
        (
            [PhiloteValidityPeriodId] uniqueidentifier NOT NULL,
            [PhiloteId] uniqueidentifier NOT NULL,
            [PreviousValidToUtc] datetime2(7) NULL,
            [ValidFromUtc] datetime2(7) NOT NULL,
            [ValidToUtc] datetime2(7) NULL
        );
        DECLARE @ReturnCode int;

        INSERT INTO @Result
        EXEC @ReturnCode = [ATAPUtilities].[ReplacePhiloteValidityPeriodSet]
            @PhiloteId = @PhiloteId,
            @Periods = @Desired;

        COMMIT TRANSACTION;

        SELECT
            [PhiloteValidityPeriodId],
            [PhiloteId],
            [PreviousValidToUtc],
            [ValidFromUtc],
            [ValidToUtc]
        FROM @Result
        ORDER BY [ValidFromUtc], [PhiloteValidityPeriodId];

        RETURN @ReturnCode;
    END TRY
    BEGIN CATCH
        IF XACT_STATE() <> 0
            ROLLBACK TRANSACTION;
        THROW;
    END CATCH;
END;';

    EXEC sys.sp_executesql N'CREATE PROCEDURE [ATAPUtilities].[MergeAdjacentPhiloteValidityPeriods]
    @PhiloteId uniqueidentifier,
    @EarlierPhiloteValidityPeriodId uniqueidentifier,
    @LaterPhiloteValidityPeriodId uniqueidentifier,
    @ExpectedBoundaryUtc datetime2(7)
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;

    IF @PhiloteId IS NULL
        THROW 55280, ''PhiloteId is required.'', 1;
    IF @EarlierPhiloteValidityPeriodId IS NULL
        THROW 55281, ''EarlierPhiloteValidityPeriodId is required.'', 1;
    IF @LaterPhiloteValidityPeriodId IS NULL
        THROW 55282, ''LaterPhiloteValidityPeriodId is required.'', 1;
    IF @ExpectedBoundaryUtc IS NULL
        THROW 55283, ''ExpectedBoundaryUtc is required.'', 1;
    BEGIN TRY
        BEGIN TRANSACTION;

        DECLARE @LockResult int;
        DECLARE @LockResource nvarchar(255) =
            N''ATAPUtilities.PhiloteValidityPeriod:''
            + LOWER(CONVERT(nvarchar(36), @PhiloteId));

        EXEC @LockResult = sys.sp_getapplock
            @Resource = @LockResource,
            @LockMode = ''Exclusive'',
            @LockOwner = ''Transaction'',
            @LockTimeout = 15000,
            @DbPrincipal = ''public'';

        IF @LockResult < 0
            THROW 55220, ''Unable to acquire the Philote temporal-validity writer lock.'', 1;

        IF NOT EXISTS
        (
            SELECT 1
            FROM [ATAPUtilities].[Philote] WITH (UPDLOCK, HOLDLOCK)
            WHERE [PhiloteId] = @PhiloteId
        )
            THROW 55221, ''The parent Philote does not exist.'', 1;

        DECLARE @Desired [ATAPUtilities].[PhiloteValidityPeriodSetInput];

        INSERT INTO @Desired
        (
            [PhiloteValidityPeriodId],
            [PreviousValidToUtc],
            [ValidFromUtc],
            [ValidToUtc]
        )
        SELECT
            [PhiloteValidityPeriodId],
            [PreviousValidToUtc],
            [ValidFromUtc],
            [ValidToUtc]
        FROM [ATAPUtilities].[PhiloteValidityPeriod] WITH (UPDLOCK, HOLDLOCK)
        WHERE [PhiloteId] = @PhiloteId;

        DECLARE @LaterValidToUtc datetime2(7);

        SELECT @LaterValidToUtc = later.[ValidToUtc]
        FROM @Desired AS earlier
        INNER JOIN @Desired AS later
            ON later.[PhiloteValidityPeriodId] = @LaterPhiloteValidityPeriodId
           AND later.[PreviousValidToUtc] = earlier.[ValidToUtc]
        WHERE earlier.[PhiloteValidityPeriodId] = @EarlierPhiloteValidityPeriodId
          AND earlier.[ValidToUtc] = @ExpectedBoundaryUtc
          AND later.[ValidFromUtc] = @ExpectedBoundaryUtc;

        IF @@ROWCOUNT <> 1
            THROW 55284, ''The periods are not the expected consecutive adjacent pair.'', 1;

        DELETE FROM @Desired
        WHERE [PhiloteValidityPeriodId] = @LaterPhiloteValidityPeriodId;

        UPDATE @Desired
        SET [ValidToUtc] = @LaterValidToUtc
        WHERE [PhiloteValidityPeriodId] = @EarlierPhiloteValidityPeriodId;

        DECLARE @Result TABLE
        (
            [PhiloteValidityPeriodId] uniqueidentifier NOT NULL,
            [PhiloteId] uniqueidentifier NOT NULL,
            [PreviousValidToUtc] datetime2(7) NULL,
            [ValidFromUtc] datetime2(7) NOT NULL,
            [ValidToUtc] datetime2(7) NULL
        );
        DECLARE @ReturnCode int;

        INSERT INTO @Result
        EXEC @ReturnCode = [ATAPUtilities].[ReplacePhiloteValidityPeriodSet]
            @PhiloteId = @PhiloteId,
            @Periods = @Desired;

        COMMIT TRANSACTION;

        SELECT
            [PhiloteValidityPeriodId],
            [PhiloteId],
            [PreviousValidToUtc],
            [ValidFromUtc],
            [ValidToUtc]
        FROM @Result
        ORDER BY [ValidFromUtc], [PhiloteValidityPeriodId];

        RETURN @ReturnCode;
    END TRY
    BEGIN CATCH
        IF XACT_STATE() <> 0
            ROLLBACK TRANSACTION;
        THROW;
    END CATCH;
END;';

    EXEC sys.sp_executesql N'CREATE PROCEDURE [ATAPUtilities].[DeletePhiloteValidityPeriod]
    @PhiloteId uniqueidentifier,
    @PhiloteValidityPeriodId uniqueidentifier,
    @ExpectedValidFromUtc datetime2(7),
    @ExpectedValidToUtc datetime2(7)
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;

    IF @PhiloteId IS NULL
        THROW 55290, ''PhiloteId is required.'', 1;
    IF @PhiloteValidityPeriodId IS NULL
        THROW 55291, ''PhiloteValidityPeriodId is required.'', 1;
    IF @ExpectedValidFromUtc IS NULL
        THROW 55292, ''ExpectedValidFromUtc is required.'', 1;
    BEGIN TRY
        BEGIN TRANSACTION;

        DECLARE @LockResult int;
        DECLARE @LockResource nvarchar(255) =
            N''ATAPUtilities.PhiloteValidityPeriod:''
            + LOWER(CONVERT(nvarchar(36), @PhiloteId));

        EXEC @LockResult = sys.sp_getapplock
            @Resource = @LockResource,
            @LockMode = ''Exclusive'',
            @LockOwner = ''Transaction'',
            @LockTimeout = 15000,
            @DbPrincipal = ''public'';

        IF @LockResult < 0
            THROW 55220, ''Unable to acquire the Philote temporal-validity writer lock.'', 1;

        IF NOT EXISTS
        (
            SELECT 1
            FROM [ATAPUtilities].[Philote] WITH (UPDLOCK, HOLDLOCK)
            WHERE [PhiloteId] = @PhiloteId
        )
            THROW 55221, ''The parent Philote does not exist.'', 1;

        DECLARE @Desired [ATAPUtilities].[PhiloteValidityPeriodSetInput];

        INSERT INTO @Desired
        (
            [PhiloteValidityPeriodId],
            [PreviousValidToUtc],
            [ValidFromUtc],
            [ValidToUtc]
        )
        SELECT
            [PhiloteValidityPeriodId],
            [PreviousValidToUtc],
            [ValidFromUtc],
            [ValidToUtc]
        FROM [ATAPUtilities].[PhiloteValidityPeriod] WITH (UPDLOCK, HOLDLOCK)
        WHERE [PhiloteId] = @PhiloteId;

        DECLARE @DeletedPreviousValidToUtc datetime2(7);
        DECLARE @DeletedValidToUtc datetime2(7);

        SELECT
            @DeletedPreviousValidToUtc = [PreviousValidToUtc],
            @DeletedValidToUtc = [ValidToUtc]
        FROM @Desired
        WHERE [PhiloteValidityPeriodId] = @PhiloteValidityPeriodId
          AND [ValidFromUtc] = @ExpectedValidFromUtc
          AND
          (
              [ValidToUtc] = @ExpectedValidToUtc
              OR ([ValidToUtc] IS NULL AND @ExpectedValidToUtc IS NULL)
          );

        IF @@ROWCOUNT <> 1
            THROW 55293, ''The expected validity period is stale or absent.'', 1;

        DELETE FROM @Desired
        WHERE [PhiloteValidityPeriodId] = @PhiloteValidityPeriodId;

        IF @DeletedValidToUtc IS NOT NULL
        BEGIN
            UPDATE @Desired
            SET [PreviousValidToUtc] = @DeletedPreviousValidToUtc
            WHERE [PreviousValidToUtc] = @DeletedValidToUtc;
        END;

        DECLARE @Result TABLE
        (
            [PhiloteValidityPeriodId] uniqueidentifier NOT NULL,
            [PhiloteId] uniqueidentifier NOT NULL,
            [PreviousValidToUtc] datetime2(7) NULL,
            [ValidFromUtc] datetime2(7) NOT NULL,
            [ValidToUtc] datetime2(7) NULL
        );
        DECLARE @ReturnCode int;

        INSERT INTO @Result
        EXEC @ReturnCode = [ATAPUtilities].[ReplacePhiloteValidityPeriodSet]
            @PhiloteId = @PhiloteId,
            @Periods = @Desired;

        COMMIT TRANSACTION;

        SELECT
            [PhiloteValidityPeriodId],
            [PhiloteId],
            [PreviousValidToUtc],
            [ValidFromUtc],
            [ValidToUtc]
        FROM @Result
        ORDER BY [ValidFromUtc], [PhiloteValidityPeriodId];

        RETURN @ReturnCode;
    END TRY
    BEGIN CATCH
        IF XACT_STATE() <> 0
            ROLLBACK TRANSACTION;
        THROW;
    END CATCH;
END;';

    /* Copied verbatim: V00080__Create_ATAPUtilities_V4_Core_Identity_And_Overlay.sql lines 39-638 */
    CREATE TABLE [ATAPUtilities].[ValueType]
    (
        [ValueTypeId] uniqueidentifier NOT NULL,
        [ValueTypeCode] nvarchar(64) NOT NULL,
        [StorageKindCode] varchar(16) NOT NULL,
        [IsCollection] bit NOT NULL,
        [ObjectTypeCode] nvarchar(256) NULL,
        CONSTRAINT [PK_ValueType] PRIMARY KEY ([ValueTypeId]),
        CONSTRAINT [UQ_ValueType_Code] UNIQUE ([ValueTypeCode]),
        CONSTRAINT [UQ_ValueType_Id_StorageKind] UNIQUE ([ValueTypeId], [StorageKindCode]),
        CONSTRAINT [CK_ValueType_Code_NotEmpty] CHECK (DATALENGTH([ValueTypeCode]) > 0),
        CONSTRAINT [CK_ValueType_StorageKind]
            CHECK ([StorageKindCode] IN ('Bit','Int64','Decimal','Text','Guid','DateTimeUtc','Duration','Json')),
        CONSTRAINT [CK_ValueType_ObjectShape]
            CHECK (([StorageKindCode] = 'Json' AND [ObjectTypeCode] IS NOT NULL AND DATALENGTH([ObjectTypeCode]) > 0)
                OR ([StorageKindCode] <> 'Json' AND [ObjectTypeCode] IS NULL))
    );

    CREATE TABLE [ATAPUtilities].[InputNormalizationContract]
    (
        [InputNormalizationContractId] uniqueidentifier NOT NULL,
        [NormalizationContractCode] nvarchar(128) NOT NULL,
        [ContractText] nvarchar(max) NOT NULL,
        CONSTRAINT [PK_InputNormalizationContract] PRIMARY KEY ([InputNormalizationContractId]),
        CONSTRAINT [UQ_InputNormalizationContract_Code] UNIQUE ([NormalizationContractCode]),
        CONSTRAINT [CK_InputNormalizationContract_Code] CHECK (DATALENGTH([NormalizationContractCode]) > 0),
        CONSTRAINT [CK_InputNormalizationContract_Text] CHECK (DATALENGTH([ContractText]) > 0)
    );
    INSERT INTO [ATAPUtilities].[InputNormalizationContract]
        ([InputNormalizationContractId], [NormalizationContractCode], [ContractText])
    VALUES ('80000000-0000-0000-0000-000000000101', N'identity-v1', N'Return the declared value unchanged.');

    INSERT INTO [ATAPUtilities].[ValueType]
        ([ValueTypeId], [ValueTypeCode], [StorageKindCode], [IsCollection], [ObjectTypeCode])
    VALUES
        ('80000000-0000-0000-0000-000000000001', N'Boolean',     'Bit',         0, NULL),
        ('80000000-0000-0000-0000-000000000002', N'Integer',     'Int64',       0, NULL),
        ('80000000-0000-0000-0000-000000000003', N'Decimal',     'Decimal',     0, NULL),
        ('80000000-0000-0000-0000-000000000004', N'Text',        'Text',        0, NULL),
        ('80000000-0000-0000-0000-000000000005', N'Guid',        'Guid',        0, NULL),
        ('80000000-0000-0000-0000-000000000006', N'Uri',         'Text',        0, NULL),
        ('80000000-0000-0000-0000-000000000007', N'DateTimeUtc', 'DateTimeUtc', 0, NULL),
        ('80000000-0000-0000-0000-000000000008', N'Duration',    'Duration',    0, NULL),
        ('80000000-0000-0000-0000-000000000009', N'Quantity',    'Decimal',     0, NULL),
        ('80000000-0000-0000-0000-00000000000a', N'JsonDocument','Json',        0, N'json-document');

    CREATE TABLE [ATAPUtilities].[RuleInputDefinition]
    (
        [RuleInputDefinitionId] uniqueidentifier NOT NULL,
        [RuleId] uniqueidentifier NOT NULL,
        [InputCode] nvarchar(128) NOT NULL,
        [ValueTypeId] uniqueidentifier NOT NULL,
        [StorageKindCode] varchar(16) NOT NULL,
        [IsRequired] bit NOT NULL,
        [AllowsNull] bit NOT NULL,
        [Ordinal] int NOT NULL,
        [InputNormalizationContractId] uniqueidentifier NOT NULL,
        [SecretPolicyCode] varchar(24) NOT NULL,
        CONSTRAINT [PK_RuleInputDefinition] PRIMARY KEY ([RuleInputDefinitionId]),
        CONSTRAINT [FK_RuleInputDefinition_Rule] FOREIGN KEY ([RuleId])
            REFERENCES [ATAPUtilities].[Rule] ([RuleId]) ON DELETE NO ACTION ON UPDATE NO ACTION,
        CONSTRAINT [FK_RuleInputDefinition_ValueType] FOREIGN KEY ([ValueTypeId], [StorageKindCode])
            REFERENCES [ATAPUtilities].[ValueType] ([ValueTypeId], [StorageKindCode]) ON DELETE NO ACTION ON UPDATE NO ACTION,
        CONSTRAINT [FK_RuleInputDefinition_Normalization] FOREIGN KEY ([InputNormalizationContractId])
            REFERENCES [ATAPUtilities].[InputNormalizationContract] ([InputNormalizationContractId]) ON DELETE NO ACTION ON UPDATE NO ACTION,
        CONSTRAINT [UQ_RuleInputDefinition_Id_Type]
            UNIQUE ([RuleInputDefinitionId], [ValueTypeId], [StorageKindCode]),
        CONSTRAINT [UQ_RuleInputDefinition_Registration]
            UNIQUE ([RuleInputDefinitionId], [RuleId], [InputCode], [Ordinal]),
        CONSTRAINT [CK_RuleInputDefinition_Code_NotEmpty] CHECK (DATALENGTH([InputCode]) > 0),
        CONSTRAINT [CK_RuleInputDefinition_Ordinal] CHECK ([Ordinal] >= 0),
        CONSTRAINT [CK_RuleInputDefinition_SecretPolicy]
            CHECK ([SecretPolicyCode] IN ('NotSecret','SecretReferenceOnly'))
    );

    CREATE TABLE [ATAPUtilities].[RuleInputDefinitionState]
    (
        [RuleInputDefinitionStateId] uniqueidentifier NOT NULL,
        [RuleInputDefinitionId] uniqueidentifier NOT NULL,
        [ValidFromUtc] datetime2(7) NOT NULL,
        [ValidToUtc] datetime2(7) NULL,
        [DisplayName] nvarchar(256) NOT NULL,
        [Description] nvarchar(2048) NOT NULL,
        CONSTRAINT [PK_RuleInputDefinitionState] PRIMARY KEY ([RuleInputDefinitionStateId]),
        CONSTRAINT [FK_RuleInputDefinitionState_Definition] FOREIGN KEY ([RuleInputDefinitionId])
            REFERENCES [ATAPUtilities].[RuleInputDefinition] ([RuleInputDefinitionId]) ON DELETE NO ACTION ON UPDATE NO ACTION,
        CONSTRAINT [UQ_RuleInputDefinitionState_From] UNIQUE ([RuleInputDefinitionId], [ValidFromUtc]),
        CONSTRAINT [CK_RuleInputDefinitionState_Period] CHECK ([ValidToUtc] IS NULL OR [ValidFromUtc] < [ValidToUtc]),
        CONSTRAINT [CK_RuleInputDefinitionState_DisplayName] CHECK (DATALENGTH([DisplayName]) > 0)
    );
    CREATE UNIQUE INDEX [UX_RuleInputDefinitionState_Current]
        ON [ATAPUtilities].[RuleInputDefinitionState] ([RuleInputDefinitionId]) WHERE [ValidToUtc] IS NULL;

    CREATE TABLE [ATAPUtilities].[RuleDefaultInputValue]
    (
        [RuleDefaultInputValueId] uniqueidentifier NOT NULL,
        [RuleInputDefinitionId] uniqueidentifier NOT NULL,
        [ValueTypeId] uniqueidentifier NOT NULL,
        [StorageKindCode] varchar(16) NOT NULL,
        [ValidFromUtc] datetime2(7) NOT NULL,
        [ValidToUtc] datetime2(7) NULL,
        [BitValue] bit NULL,
        [Int64Value] bigint NULL,
        [DecimalValue] decimal(38,12) NULL,
        [TextValue] nvarchar(4000) NULL,
        [GuidValue] uniqueidentifier NULL,
        [DateTimeUtcValue] datetime2(7) NULL,
        [DurationTicksValue] bigint NULL,
        [JsonValue] nvarchar(max) NULL,
        CONSTRAINT [PK_RuleDefaultInputValue] PRIMARY KEY ([RuleDefaultInputValueId]),
        CONSTRAINT [FK_RuleDefaultInputValue_DefinitionType]
            FOREIGN KEY ([RuleInputDefinitionId], [ValueTypeId], [StorageKindCode])
            REFERENCES [ATAPUtilities].[RuleInputDefinition]
                ([RuleInputDefinitionId], [ValueTypeId], [StorageKindCode])
            ON DELETE NO ACTION ON UPDATE NO ACTION,
        CONSTRAINT [UQ_RuleDefaultInputValue_From] UNIQUE ([RuleInputDefinitionId], [ValidFromUtc]),
        CONSTRAINT [CK_RuleDefaultInputValue_Period] CHECK ([ValidToUtc] IS NULL OR [ValidFromUtc] < [ValidToUtc]),
        CONSTRAINT [CK_RuleDefaultInputValue_ExactlyOne]
            CHECK (CONVERT(int,CASE WHEN [BitValue] IS NULL THEN 0 ELSE 1 END)
                 + CONVERT(int,CASE WHEN [Int64Value] IS NULL THEN 0 ELSE 1 END)
                 + CONVERT(int,CASE WHEN [DecimalValue] IS NULL THEN 0 ELSE 1 END)
                 + CONVERT(int,CASE WHEN [TextValue] IS NULL THEN 0 ELSE 1 END)
                 + CONVERT(int,CASE WHEN [GuidValue] IS NULL THEN 0 ELSE 1 END)
                 + CONVERT(int,CASE WHEN [DateTimeUtcValue] IS NULL THEN 0 ELSE 1 END)
                 + CONVERT(int,CASE WHEN [DurationTicksValue] IS NULL THEN 0 ELSE 1 END)
                 + CONVERT(int,CASE WHEN [JsonValue] IS NULL THEN 0 ELSE 1 END) = 1),
        CONSTRAINT [CK_RuleDefaultInputValue_Discriminant]
            CHECK (([StorageKindCode]='Bit' AND [BitValue] IS NOT NULL)
                OR ([StorageKindCode]='Int64' AND [Int64Value] IS NOT NULL)
                OR ([StorageKindCode]='Decimal' AND [DecimalValue] IS NOT NULL)
                OR ([StorageKindCode]='Text' AND [TextValue] IS NOT NULL)
                OR ([StorageKindCode]='Guid' AND [GuidValue] IS NOT NULL)
                OR ([StorageKindCode]='DateTimeUtc' AND [DateTimeUtcValue] IS NOT NULL)
                OR ([StorageKindCode]='Duration' AND [DurationTicksValue] IS NOT NULL)
                OR ([StorageKindCode]='Json' AND [JsonValue] IS NOT NULL AND ISJSON([JsonValue])=1))
    );
    CREATE UNIQUE INDEX [UX_RuleDefaultInputValue_Current]
        ON [ATAPUtilities].[RuleDefaultInputValue] ([RuleInputDefinitionId]) WHERE [ValidToUtc] IS NULL;

    CREATE TABLE [ATAPUtilities].[RuleOutputDefinition]
    (
        [RuleOutputDefinitionId] uniqueidentifier NOT NULL,
        [RuleId] uniqueidentifier NOT NULL,
        [OutputCode] nvarchar(128) NOT NULL,
        [ValueTypeId] uniqueidentifier NOT NULL,
        [StorageKindCode] varchar(16) NOT NULL,
        [AllowsNull] bit NOT NULL,
        [Ordinal] int NOT NULL,
        [DispositionCode] varchar(24) NOT NULL,
        CONSTRAINT [PK_RuleOutputDefinition] PRIMARY KEY ([RuleOutputDefinitionId]),
        CONSTRAINT [FK_RuleOutputDefinition_Rule] FOREIGN KEY ([RuleId])
            REFERENCES [ATAPUtilities].[Rule] ([RuleId]) ON DELETE NO ACTION ON UPDATE NO ACTION,
        CONSTRAINT [FK_RuleOutputDefinition_ValueType] FOREIGN KEY ([ValueTypeId], [StorageKindCode])
            REFERENCES [ATAPUtilities].[ValueType] ([ValueTypeId], [StorageKindCode]) ON DELETE NO ACTION ON UPDATE NO ACTION,
        CONSTRAINT [UQ_RuleOutputDefinition_Registration]
            UNIQUE ([RuleOutputDefinitionId], [RuleId], [OutputCode], [Ordinal]),
        CONSTRAINT [CK_RuleOutputDefinition_Code_NotEmpty] CHECK (DATALENGTH([OutputCode]) > 0),
        CONSTRAINT [CK_RuleOutputDefinition_Ordinal] CHECK ([Ordinal] >= 0),
        CONSTRAINT [CK_RuleOutputDefinition_Disposition] CHECK ([DispositionCode] IN ('Return','Persist','Diagnostic'))
    );

    CREATE TABLE [ATAPUtilities].[RuleOutputDefinitionState]
    (
        [RuleOutputDefinitionStateId] uniqueidentifier NOT NULL,
        [RuleOutputDefinitionId] uniqueidentifier NOT NULL,
        [ValidFromUtc] datetime2(7) NOT NULL,
        [ValidToUtc] datetime2(7) NULL,
        [DisplayName] nvarchar(256) NOT NULL,
        [Description] nvarchar(2048) NOT NULL,
        CONSTRAINT [PK_RuleOutputDefinitionState] PRIMARY KEY ([RuleOutputDefinitionStateId]),
        CONSTRAINT [FK_RuleOutputDefinitionState_Definition] FOREIGN KEY ([RuleOutputDefinitionId])
            REFERENCES [ATAPUtilities].[RuleOutputDefinition] ([RuleOutputDefinitionId]) ON DELETE NO ACTION ON UPDATE NO ACTION,
        CONSTRAINT [UQ_RuleOutputDefinitionState_From] UNIQUE ([RuleOutputDefinitionId], [ValidFromUtc]),
        CONSTRAINT [CK_RuleOutputDefinitionState_Period] CHECK ([ValidToUtc] IS NULL OR [ValidFromUtc] < [ValidToUtc]),
        CONSTRAINT [CK_RuleOutputDefinitionState_DisplayName] CHECK (DATALENGTH([DisplayName]) > 0)
    );
    CREATE UNIQUE INDEX [UX_RuleOutputDefinitionState_Current]
        ON [ATAPUtilities].[RuleOutputDefinitionState] ([RuleOutputDefinitionId]) WHERE [ValidToUtc] IS NULL;

    CREATE TABLE [ATAPUtilities].[RuleValueConstraint]
    (
        [RuleValueConstraintId] uniqueidentifier NOT NULL,
        [RuleInputDefinitionId] uniqueidentifier NULL,
        [RuleOutputDefinitionId] uniqueidentifier NULL,
        [ConstraintKindCode] varchar(32) NOT NULL,
        [NumericPrecision] tinyint NULL,
        [NumericScale] tinyint NULL,
        [MaximumTextLength] int NULL,
        [ElementValueTypeId] uniqueidentifier NULL,
        [MinimumCardinality] int NULL,
        [MaximumCardinality] int NULL,
        [CollectionShapeCode] nvarchar(128) NULL,
        [DeclaredContractTypeCode] nvarchar(256) NULL,
        [DomainConstraintCode] nvarchar(256) NULL,
        [ContractText] nvarchar(max) NULL,
        CONSTRAINT [PK_RuleValueConstraint] PRIMARY KEY ([RuleValueConstraintId]),
        CONSTRAINT [FK_RuleValueConstraint_Input] FOREIGN KEY ([RuleInputDefinitionId])
            REFERENCES [ATAPUtilities].[RuleInputDefinition] ([RuleInputDefinitionId]) ON DELETE NO ACTION ON UPDATE NO ACTION,
        CONSTRAINT [FK_RuleValueConstraint_Output] FOREIGN KEY ([RuleOutputDefinitionId])
            REFERENCES [ATAPUtilities].[RuleOutputDefinition] ([RuleOutputDefinitionId]) ON DELETE NO ACTION ON UPDATE NO ACTION,
        CONSTRAINT [FK_RuleValueConstraint_ElementType] FOREIGN KEY ([ElementValueTypeId])
            REFERENCES [ATAPUtilities].[ValueType] ([ValueTypeId]) ON DELETE NO ACTION ON UPDATE NO ACTION,
        CONSTRAINT [CK_RuleValueConstraint_OneOwner]
            CHECK (([RuleInputDefinitionId] IS NULL AND [RuleOutputDefinitionId] IS NOT NULL)
                OR ([RuleInputDefinitionId] IS NOT NULL AND [RuleOutputDefinitionId] IS NULL)),
        CONSTRAINT [CK_RuleValueConstraint_Kind]
            CHECK ([ConstraintKindCode] IN ('PrecisionScale','TextLength','ElementType','CardinalityShape','DeclaredContract','DeclaredDomain','ContractText')),
        CONSTRAINT [CK_RuleValueConstraint_Precision]
            CHECK ([NumericPrecision] IS NULL OR ([NumericPrecision] BETWEEN 1 AND 38 AND [NumericScale] BETWEEN 0 AND [NumericPrecision])),
        CONSTRAINT [CK_RuleValueConstraint_TextLength] CHECK ([MaximumTextLength] IS NULL OR [MaximumTextLength] > 0),
        CONSTRAINT [CK_RuleValueConstraint_Cardinality]
            CHECK (([MinimumCardinality] IS NULL OR [MinimumCardinality] >= 0)
               AND ([MaximumCardinality] IS NULL OR [MaximumCardinality] >= [MinimumCardinality])),
        CONSTRAINT [CK_RuleValueConstraint_RequiredPayload]
            CHECK (([ConstraintKindCode]='PrecisionScale' AND [NumericPrecision] IS NOT NULL AND [NumericScale] IS NOT NULL
                    AND [MaximumTextLength] IS NULL AND [ElementValueTypeId] IS NULL AND [MinimumCardinality] IS NULL
                    AND [MaximumCardinality] IS NULL AND [CollectionShapeCode] IS NULL AND [DeclaredContractTypeCode] IS NULL
                    AND [DomainConstraintCode] IS NULL AND [ContractText] IS NULL)
                OR ([ConstraintKindCode]='TextLength' AND [MaximumTextLength] IS NOT NULL
                    AND [NumericPrecision] IS NULL AND [NumericScale] IS NULL AND [ElementValueTypeId] IS NULL
                    AND [MinimumCardinality] IS NULL AND [MaximumCardinality] IS NULL AND [CollectionShapeCode] IS NULL
                    AND [DeclaredContractTypeCode] IS NULL AND [DomainConstraintCode] IS NULL AND [ContractText] IS NULL)
                OR ([ConstraintKindCode]='ElementType' AND [ElementValueTypeId] IS NOT NULL
                    AND [NumericPrecision] IS NULL AND [NumericScale] IS NULL AND [MaximumTextLength] IS NULL
                    AND [MinimumCardinality] IS NULL AND [MaximumCardinality] IS NULL AND [CollectionShapeCode] IS NULL
                    AND [DeclaredContractTypeCode] IS NULL AND [DomainConstraintCode] IS NULL AND [ContractText] IS NULL)
                OR ([ConstraintKindCode]='CardinalityShape' AND [MinimumCardinality] IS NOT NULL AND [CollectionShapeCode] IS NOT NULL AND DATALENGTH([CollectionShapeCode]) > 0
                    AND [NumericPrecision] IS NULL AND [NumericScale] IS NULL AND [MaximumTextLength] IS NULL
                    AND [ElementValueTypeId] IS NULL AND [DeclaredContractTypeCode] IS NULL
                    AND [DomainConstraintCode] IS NULL AND [ContractText] IS NULL)
                OR ([ConstraintKindCode]='DeclaredContract' AND [DeclaredContractTypeCode] IS NOT NULL AND DATALENGTH([DeclaredContractTypeCode]) > 0
                    AND [NumericPrecision] IS NULL AND [NumericScale] IS NULL AND [MaximumTextLength] IS NULL
                    AND [ElementValueTypeId] IS NULL AND [MinimumCardinality] IS NULL AND [MaximumCardinality] IS NULL
                    AND [CollectionShapeCode] IS NULL AND [DomainConstraintCode] IS NULL AND [ContractText] IS NULL)
                OR ([ConstraintKindCode]='DeclaredDomain' AND [DomainConstraintCode] IS NOT NULL AND DATALENGTH([DomainConstraintCode]) > 0
                    AND [NumericPrecision] IS NULL AND [NumericScale] IS NULL AND [MaximumTextLength] IS NULL
                    AND [ElementValueTypeId] IS NULL AND [MinimumCardinality] IS NULL AND [MaximumCardinality] IS NULL
                    AND [CollectionShapeCode] IS NULL AND [DeclaredContractTypeCode] IS NULL AND [ContractText] IS NULL)
                OR ([ConstraintKindCode]='ContractText' AND [ContractText] IS NOT NULL AND DATALENGTH([ContractText]) > 0
                    AND [NumericPrecision] IS NULL AND [NumericScale] IS NULL AND [MaximumTextLength] IS NULL
                    AND [ElementValueTypeId] IS NULL AND [MinimumCardinality] IS NULL AND [MaximumCardinality] IS NULL
                    AND [CollectionShapeCode] IS NULL AND [DeclaredContractTypeCode] IS NULL AND [DomainConstraintCode] IS NULL))
    );
    CREATE UNIQUE INDEX [UX_RuleValueConstraint_Input_Kind]
        ON [ATAPUtilities].[RuleValueConstraint] ([RuleInputDefinitionId], [ConstraintKindCode])
        WHERE [RuleInputDefinitionId] IS NOT NULL;
    CREATE UNIQUE INDEX [UX_RuleValueConstraint_Output_Kind]
        ON [ATAPUtilities].[RuleValueConstraint] ([RuleOutputDefinitionId], [ConstraintKindCode])
        WHERE [RuleOutputDefinitionId] IS NOT NULL;

    CREATE TABLE [ATAPUtilities].[RuleVariant]
    (
        [RuleVariantId] uniqueidentifier NOT NULL,
        [PhiloteId] uniqueidentifier NOT NULL,
        [RuleId] uniqueidentifier NOT NULL,
        [OwningRuleSetId] uniqueidentifier NOT NULL,
        [RuleVariantCode] nvarchar(128) NOT NULL,
        CONSTRAINT [PK_RuleVariant] PRIMARY KEY ([RuleVariantId]),
        CONSTRAINT [FK_RuleVariant_Philote] FOREIGN KEY ([PhiloteId])
            REFERENCES [ATAPUtilities].[Philote] ([PhiloteId]) ON DELETE NO ACTION ON UPDATE NO ACTION,
        CONSTRAINT [FK_RuleVariant_Rule] FOREIGN KEY ([RuleId])
            REFERENCES [ATAPUtilities].[Rule] ([RuleId]) ON DELETE NO ACTION ON UPDATE NO ACTION,
        CONSTRAINT [FK_RuleVariant_OwningRuleSet] FOREIGN KEY ([OwningRuleSetId])
            REFERENCES [ATAPUtilities].[RuleSet] ([RuleSetId]) ON DELETE NO ACTION ON UPDATE NO ACTION,
        CONSTRAINT [UQ_RuleVariant_Philote] UNIQUE ([PhiloteId]),
        CONSTRAINT [UQ_RuleVariant_Owner_Code] UNIQUE ([OwningRuleSetId], [RuleVariantCode]),
        CONSTRAINT [UQ_RuleVariant_Id_Owner] UNIQUE ([RuleVariantId], [OwningRuleSetId]),
        CONSTRAINT [UQ_RuleVariant_Id_Rule] UNIQUE ([RuleVariantId], [RuleId]),
        CONSTRAINT [CK_RuleVariant_Philote_Equals_Id] CHECK ([RuleVariantId] = [PhiloteId]),
        CONSTRAINT [CK_RuleVariant_Code_NotEmpty] CHECK (DATALENGTH([RuleVariantCode]) > 0)
    );

    CREATE TABLE [ATAPUtilities].[RuleVariantState]
    (
        [RuleVariantStateId] uniqueidentifier NOT NULL,
        [RuleVariantId] uniqueidentifier NOT NULL,
        [ValidFromUtc] datetime2(7) NOT NULL,
        [ValidToUtc] datetime2(7) NULL,
        [Purpose] nvarchar(1024) NOT NULL,
        [ExecutorContractCode] nvarchar(128) NOT NULL,
        [NormalizedBody] nvarchar(max) NOT NULL,
        [LifecycleStatusCode] varchar(16) NOT NULL,
        CONSTRAINT [PK_RuleVariantState] PRIMARY KEY ([RuleVariantStateId]),
        CONSTRAINT [FK_RuleVariantState_Variant] FOREIGN KEY ([RuleVariantId])
            REFERENCES [ATAPUtilities].[RuleVariant] ([RuleVariantId]) ON DELETE NO ACTION ON UPDATE NO ACTION,
        CONSTRAINT [UQ_RuleVariantState_From] UNIQUE ([RuleVariantId], [ValidFromUtc]),
        CONSTRAINT [CK_RuleVariantState_Period] CHECK ([ValidToUtc] IS NULL OR [ValidFromUtc] < [ValidToUtc]),
        CONSTRAINT [CK_RuleVariantState_Purpose] CHECK (DATALENGTH([Purpose]) > 0),
        CONSTRAINT [CK_RuleVariantState_Executor] CHECK (DATALENGTH([ExecutorContractCode]) > 0),
        CONSTRAINT [CK_RuleVariantState_Body] CHECK (DATALENGTH([NormalizedBody]) > 0),
        CONSTRAINT [CK_RuleVariantState_Lifecycle] CHECK ([LifecycleStatusCode] IN ('Draft','Active','Retired'))
    );
    CREATE UNIQUE INDEX [UX_RuleVariantState_Current]
        ON [ATAPUtilities].[RuleVariantState] ([RuleVariantId]) WHERE [ValidToUtc] IS NULL;

    CREATE TABLE [ATAPUtilities].[RuleVariantInputDefinition]
    (
        [RuleVariantId] uniqueidentifier NOT NULL,
        [RuleInputDefinitionId] uniqueidentifier NOT NULL,
        [RuleId] uniqueidentifier NOT NULL,
        [InputCode] nvarchar(128) NOT NULL,
        [Ordinal] int NOT NULL,
        CONSTRAINT [PK_RuleVariantInputDefinition] PRIMARY KEY ([RuleVariantId], [RuleInputDefinitionId]),
        CONSTRAINT [FK_RuleVariantInputDefinition_VariantRule]
            FOREIGN KEY ([RuleVariantId], [RuleId])
            REFERENCES [ATAPUtilities].[RuleVariant] ([RuleVariantId], [RuleId]) ON DELETE NO ACTION ON UPDATE NO ACTION,
        CONSTRAINT [FK_RuleVariantInputDefinition_RegisteredDefinition]
            FOREIGN KEY ([RuleInputDefinitionId], [RuleId], [InputCode], [Ordinal])
            REFERENCES [ATAPUtilities].[RuleInputDefinition]
                ([RuleInputDefinitionId], [RuleId], [InputCode], [Ordinal]) ON DELETE NO ACTION ON UPDATE NO ACTION,
        CONSTRAINT [UQ_RuleVariantInputDefinition_Code] UNIQUE ([RuleVariantId], [InputCode]),
        CONSTRAINT [UQ_RuleVariantInputDefinition_Ordinal] UNIQUE ([RuleVariantId], [Ordinal])
    );

    CREATE TABLE [ATAPUtilities].[RuleVariantOutputDefinition]
    (
        [RuleVariantId] uniqueidentifier NOT NULL,
        [RuleOutputDefinitionId] uniqueidentifier NOT NULL,
        [RuleId] uniqueidentifier NOT NULL,
        [OutputCode] nvarchar(128) NOT NULL,
        [Ordinal] int NOT NULL,
        CONSTRAINT [PK_RuleVariantOutputDefinition] PRIMARY KEY ([RuleVariantId], [RuleOutputDefinitionId]),
        CONSTRAINT [FK_RuleVariantOutputDefinition_VariantRule]
            FOREIGN KEY ([RuleVariantId], [RuleId])
            REFERENCES [ATAPUtilities].[RuleVariant] ([RuleVariantId], [RuleId]) ON DELETE NO ACTION ON UPDATE NO ACTION,
        CONSTRAINT [FK_RuleVariantOutputDefinition_RegisteredDefinition]
            FOREIGN KEY ([RuleOutputDefinitionId], [RuleId], [OutputCode], [Ordinal])
            REFERENCES [ATAPUtilities].[RuleOutputDefinition]
                ([RuleOutputDefinitionId], [RuleId], [OutputCode], [Ordinal]) ON DELETE NO ACTION ON UPDATE NO ACTION,
        CONSTRAINT [UQ_RuleVariantOutputDefinition_Code] UNIQUE ([RuleVariantId], [OutputCode]),
        CONSTRAINT [UQ_RuleVariantOutputDefinition_Ordinal] UNIQUE ([RuleVariantId], [Ordinal])
    );

    CREATE TABLE [ATAPUtilities].[RuleSetMembershipRole]
    (
        [RuleSetMembershipRoleCode] varchar(16) NOT NULL,
        CONSTRAINT [PK_RuleSetMembershipRole] PRIMARY KEY ([RuleSetMembershipRoleCode]),
        CONSTRAINT [CK_RuleSetMembershipRole_Code] CHECK ([RuleSetMembershipRoleCode] IN ('Add','Override','Suppress'))
    );
    INSERT INTO [ATAPUtilities].[RuleSetMembershipRole] ([RuleSetMembershipRoleCode])
        VALUES ('Add'), ('Override'), ('Suppress');

    CREATE TABLE [ATAPUtilities].[RuleSetRuleOccurrence]
    (
        [RuleSetRuleOccurrenceId] uniqueidentifier NOT NULL,
        [RuleSetId] uniqueidentifier NOT NULL,
        [RuleVariantId] uniqueidentifier NOT NULL,
        [RuleSetMembershipRoleCode] varchar(16) NOT NULL,
        [Ordinal] int NOT NULL,
        [ConditionExpression] nvarchar(2048) NULL,
        [ValidFromUtc] datetime2(7) NOT NULL,
        [ValidToUtc] datetime2(7) NULL,
        CONSTRAINT [PK_RuleSetRuleOccurrence] PRIMARY KEY ([RuleSetRuleOccurrenceId]),
        CONSTRAINT [FK_RuleSetRuleOccurrence_OwnedVariant] FOREIGN KEY ([RuleVariantId], [RuleSetId])
            REFERENCES [ATAPUtilities].[RuleVariant] ([RuleVariantId], [OwningRuleSetId]) ON DELETE NO ACTION ON UPDATE NO ACTION,
        CONSTRAINT [FK_RuleSetRuleOccurrence_Role] FOREIGN KEY ([RuleSetMembershipRoleCode])
            REFERENCES [ATAPUtilities].[RuleSetMembershipRole] ([RuleSetMembershipRoleCode]) ON DELETE NO ACTION ON UPDATE NO ACTION,
        CONSTRAINT [UQ_RuleSetRuleOccurrence_Ordinal] UNIQUE ([RuleSetId], [Ordinal]),
        CONSTRAINT [CK_RuleSetRuleOccurrence_Ordinal] CHECK ([Ordinal] >= 0),
        CONSTRAINT [CK_RuleSetRuleOccurrence_Period] CHECK ([ValidToUtc] IS NULL OR [ValidFromUtc] < [ValidToUtc])
    );

    CREATE TABLE [ATAPUtilities].[BuildSetRuleSetOccurrence]
    (
        [BuildSetRuleSetOccurrenceId] uniqueidentifier NOT NULL,
        [BuildSetId] uniqueidentifier NOT NULL,
        [RuleSetId] uniqueidentifier NOT NULL,
        [Ordinal] int NOT NULL,
        [ConditionExpression] nvarchar(2048) NULL,
        [ValidFromUtc] datetime2(7) NOT NULL,
        [ValidToUtc] datetime2(7) NULL,
        CONSTRAINT [PK_BuildSetRuleSetOccurrence] PRIMARY KEY ([BuildSetRuleSetOccurrenceId]),
        CONSTRAINT [FK_BuildSetRuleSetOccurrence_BuildSet] FOREIGN KEY ([BuildSetId])
            REFERENCES [ATAPUtilities].[BuildSet] ([BuildSetId]) ON DELETE NO ACTION ON UPDATE NO ACTION,
        CONSTRAINT [FK_BuildSetRuleSetOccurrence_RuleSet] FOREIGN KEY ([RuleSetId])
            REFERENCES [ATAPUtilities].[RuleSet] ([RuleSetId]) ON DELETE NO ACTION ON UPDATE NO ACTION,
        CONSTRAINT [UQ_BuildSetRuleSetOccurrence_Ordinal] UNIQUE ([BuildSetId], [Ordinal]),
        CONSTRAINT [CK_BuildSetRuleSetOccurrence_Ordinal] CHECK ([Ordinal] >= 0),
        CONSTRAINT [CK_BuildSetRuleSetOccurrence_Period] CHECK ([ValidToUtc] IS NULL OR [ValidFromUtc] < [ValidToUtc])
    );

    EXEC sys.sp_executesql N'CREATE TRIGGER [ATAPUtilities].[TR_Rule_SemanticIdentity_Immutable]
ON [ATAPUtilities].[Rule] AFTER UPDATE, DELETE AS
BEGIN SET NOCOUNT ON; THROW 58013, ''Rule semantic identity is immutable; create a replacement Rule graph.'', 1; END;';

    EXEC sys.sp_executesql N'CREATE TRIGGER [ATAPUtilities].[TR_ValueType_Immutable]
ON [ATAPUtilities].[ValueType] AFTER UPDATE, DELETE AS
BEGIN SET NOCOUNT ON; THROW 58014, ''ValueType semantics are immutable; register a new ValueType.'', 1; END;';

    EXEC sys.sp_executesql N'CREATE TRIGGER [ATAPUtilities].[TR_InputNormalizationContract_Immutable]
ON [ATAPUtilities].[InputNormalizationContract] AFTER UPDATE, DELETE AS
BEGIN SET NOCOUNT ON; THROW 58015, ''InputNormalizationContract is immutable; register a new contract.'', 1; END;';

    EXEC sys.sp_executesql N'CREATE TRIGGER [ATAPUtilities].[TR_RuleInputDefinition_Immutable]
ON [ATAPUtilities].[RuleInputDefinition] AFTER UPDATE, DELETE AS
BEGIN SET NOCOUNT ON; THROW 58010, ''RuleInputDefinition is immutable; create a new definition.'', 1; END;';

    EXEC sys.sp_executesql N'CREATE TRIGGER [ATAPUtilities].[TR_RuleOutputDefinition_Immutable]
ON [ATAPUtilities].[RuleOutputDefinition] AFTER UPDATE, DELETE AS
BEGIN SET NOCOUNT ON; THROW 58011, ''RuleOutputDefinition is immutable; create a new definition.'', 1; END;';

    EXEC sys.sp_executesql N'CREATE TRIGGER [ATAPUtilities].[TR_RuleVariant_Immutable]
ON [ATAPUtilities].[RuleVariant] AFTER UPDATE, DELETE AS
BEGIN SET NOCOUNT ON; THROW 58012, ''RuleVariant identity and owning RuleSet are immutable; create a new variant.'', 1; END;';

    EXEC sys.sp_executesql N'CREATE TRIGGER [ATAPUtilities].[TR_RuleValueConstraint_Frozen]
ON [ATAPUtilities].[RuleValueConstraint] AFTER INSERT, UPDATE, DELETE AS
BEGIN
    SET NOCOUNT ON;
    IF EXISTS (SELECT 1 FROM deleted)
        THROW 58016, ''RuleValueConstraint is immutable; create a replacement definition.'', 1;
    IF EXISTS
    (
        SELECT 1 FROM inserted i
        WHERE (i.RuleInputDefinitionId IS NOT NULL AND EXISTS
               (SELECT 1 FROM [ATAPUtilities].[RuleVariantInputDefinition] b
                WHERE b.RuleInputDefinitionId=i.RuleInputDefinitionId))
           OR (i.RuleOutputDefinitionId IS NOT NULL AND EXISTS
               (SELECT 1 FROM [ATAPUtilities].[RuleVariantOutputDefinition] b
                WHERE b.RuleOutputDefinitionId=i.RuleOutputDefinitionId))
    )
        THROW 58018, ''Constraints cannot be added after a definition is bound to a RuleVariant.'', 1;
END;';

    EXEC sys.sp_executesql N'CREATE TRIGGER [ATAPUtilities].[TR_RuleVariantInputDefinition_Immutable]
ON [ATAPUtilities].[RuleVariantInputDefinition] AFTER INSERT, UPDATE, DELETE AS
BEGIN
    SET NOCOUNT ON;
    IF EXISTS (SELECT 1 FROM deleted)
        THROW 58034, ''RuleVariant input-definition bindings are immutable.'', 1;
    IF EXISTS (SELECT 1 FROM inserted i
               WHERE EXISTS (SELECT 1 FROM [ATAPUtilities].[RuleVariantState] s WHERE s.RuleVariantId=i.RuleVariantId)
                  OR EXISTS (SELECT 1 FROM [ATAPUtilities].[RuleSetRuleOccurrence] o WHERE o.RuleVariantId=i.RuleVariantId))
        THROW 58038, ''Input definitions must be completely bound before variant state or occurrence history exists.'', 1;
END;';

    EXEC sys.sp_executesql N'CREATE TRIGGER [ATAPUtilities].[TR_RuleVariantOutputDefinition_Immutable]
ON [ATAPUtilities].[RuleVariantOutputDefinition] AFTER INSERT, UPDATE, DELETE AS
BEGIN
    SET NOCOUNT ON;
    IF EXISTS (SELECT 1 FROM deleted)
        THROW 58035, ''RuleVariant output-definition bindings are immutable.'', 1;
    IF EXISTS (SELECT 1 FROM inserted i
               WHERE EXISTS (SELECT 1 FROM [ATAPUtilities].[RuleVariantState] s WHERE s.RuleVariantId=i.RuleVariantId)
                  OR EXISTS (SELECT 1 FROM [ATAPUtilities].[RuleSetRuleOccurrence] o WHERE o.RuleVariantId=i.RuleVariantId))
        THROW 58039, ''Output definitions must be completely bound before variant state or occurrence history exists.'', 1;
END;';

    EXEC sys.sp_executesql N'CREATE TRIGGER [ATAPUtilities].[TR_RuleInputDefinitionState_History]
ON [ATAPUtilities].[RuleInputDefinitionState] AFTER INSERT, UPDATE, DELETE AS
BEGIN
    SET NOCOUNT ON;
    IF EXISTS (SELECT 1 FROM deleted) AND
       (NOT EXISTS (SELECT 1 FROM inserted) OR UPDATE(RuleInputDefinitionStateId) OR UPDATE(RuleInputDefinitionId)
        OR UPDATE(ValidFromUtc) OR UPDATE(DisplayName) OR UPDATE(Description)
        OR EXISTS (SELECT 1 FROM inserted i JOIN deleted d ON d.RuleInputDefinitionStateId=i.RuleInputDefinitionStateId
                   WHERE d.ValidToUtc IS NOT NULL OR i.ValidToUtc IS NULL))
        THROW 58030, ''Input definition state history is append-only; only an open period may be closed.'', 1;
    IF EXISTS (SELECT 1 FROM inserted i JOIN [ATAPUtilities].[RuleInputDefinitionState] e
               ON e.RuleInputDefinitionId=i.RuleInputDefinitionId AND e.RuleInputDefinitionStateId<>i.RuleInputDefinitionStateId
              WHERE i.ValidFromUtc<COALESCE(e.ValidToUtc,CONVERT(datetime2(7),''9999-12-31T23:59:59.9999999''))
                AND e.ValidFromUtc<COALESCE(i.ValidToUtc,CONVERT(datetime2(7),''9999-12-31T23:59:59.9999999'')))
        THROW 58040, ''Input definition state periods may not overlap.'', 1;
END;';

    EXEC sys.sp_executesql N'CREATE TRIGGER [ATAPUtilities].[TR_RuleOutputDefinitionState_History]
ON [ATAPUtilities].[RuleOutputDefinitionState] AFTER INSERT, UPDATE, DELETE AS
BEGIN
    SET NOCOUNT ON;
    IF EXISTS (SELECT 1 FROM deleted) AND
       (NOT EXISTS (SELECT 1 FROM inserted) OR UPDATE(RuleOutputDefinitionStateId) OR UPDATE(RuleOutputDefinitionId)
        OR UPDATE(ValidFromUtc) OR UPDATE(DisplayName) OR UPDATE(Description)
        OR EXISTS (SELECT 1 FROM inserted i JOIN deleted d ON d.RuleOutputDefinitionStateId=i.RuleOutputDefinitionStateId
                   WHERE d.ValidToUtc IS NOT NULL OR i.ValidToUtc IS NULL))
        THROW 58031, ''Output definition state history is append-only; only an open period may be closed.'', 1;
    IF EXISTS (SELECT 1 FROM inserted i JOIN [ATAPUtilities].[RuleOutputDefinitionState] e
               ON e.RuleOutputDefinitionId=i.RuleOutputDefinitionId AND e.RuleOutputDefinitionStateId<>i.RuleOutputDefinitionStateId
              WHERE i.ValidFromUtc<COALESCE(e.ValidToUtc,CONVERT(datetime2(7),''9999-12-31T23:59:59.9999999''))
                AND e.ValidFromUtc<COALESCE(i.ValidToUtc,CONVERT(datetime2(7),''9999-12-31T23:59:59.9999999'')))
        THROW 58041, ''Output definition state periods may not overlap.'', 1;
END;';

    EXEC sys.sp_executesql N'CREATE TRIGGER [ATAPUtilities].[TR_RuleDefaultInputValue_History]
ON [ATAPUtilities].[RuleDefaultInputValue] AFTER INSERT, UPDATE, DELETE AS
BEGIN
    SET NOCOUNT ON;
    IF EXISTS (SELECT 1 FROM deleted) AND
       (NOT EXISTS (SELECT 1 FROM inserted) OR UPDATE(RuleDefaultInputValueId) OR UPDATE(RuleInputDefinitionId)
        OR UPDATE(ValueTypeId) OR UPDATE(StorageKindCode) OR UPDATE(ValidFromUtc) OR UPDATE(BitValue)
        OR UPDATE(Int64Value) OR UPDATE(DecimalValue) OR UPDATE(TextValue) OR UPDATE(GuidValue)
        OR UPDATE(DateTimeUtcValue) OR UPDATE(DurationTicksValue) OR UPDATE(JsonValue)
        OR EXISTS (SELECT 1 FROM inserted i JOIN deleted d ON d.RuleDefaultInputValueId=i.RuleDefaultInputValueId
                   WHERE d.ValidToUtc IS NOT NULL OR i.ValidToUtc IS NULL))
        THROW 58032, ''Default value history is append-only; only an open period may be closed.'', 1;
    IF EXISTS (SELECT 1 FROM inserted i JOIN [ATAPUtilities].[RuleDefaultInputValue] e
               ON e.RuleInputDefinitionId=i.RuleInputDefinitionId AND e.RuleDefaultInputValueId<>i.RuleDefaultInputValueId
              WHERE i.ValidFromUtc<COALESCE(e.ValidToUtc,CONVERT(datetime2(7),''9999-12-31T23:59:59.9999999''))
                AND e.ValidFromUtc<COALESCE(i.ValidToUtc,CONVERT(datetime2(7),''9999-12-31T23:59:59.9999999'')))
        THROW 58042, ''Default value periods may not overlap.'', 1;
END;';

    EXEC sys.sp_executesql N'CREATE TRIGGER [ATAPUtilities].[TR_RuleVariantState_History]
ON [ATAPUtilities].[RuleVariantState] AFTER INSERT, UPDATE, DELETE AS
BEGIN
    SET NOCOUNT ON;
    IF EXISTS (SELECT 1 FROM deleted) AND
       (NOT EXISTS (SELECT 1 FROM inserted) OR UPDATE(RuleVariantStateId) OR UPDATE(RuleVariantId)
        OR UPDATE(ValidFromUtc) OR UPDATE(Purpose) OR UPDATE(ExecutorContractCode)
        OR UPDATE(NormalizedBody) OR UPDATE(LifecycleStatusCode)
        OR EXISTS (SELECT 1 FROM inserted i JOIN deleted d ON d.RuleVariantStateId=i.RuleVariantStateId
                   WHERE d.ValidToUtc IS NOT NULL OR i.ValidToUtc IS NULL))
        THROW 58033, ''RuleVariant state history is append-only; only an open period may be closed.'', 1;
    IF EXISTS (SELECT 1 FROM inserted i JOIN [ATAPUtilities].[RuleVariantState] e
               ON e.RuleVariantId=i.RuleVariantId AND e.RuleVariantStateId<>i.RuleVariantStateId
              WHERE i.ValidFromUtc<COALESCE(e.ValidToUtc,CONVERT(datetime2(7),''9999-12-31T23:59:59.9999999''))
                AND e.ValidFromUtc<COALESCE(i.ValidToUtc,CONVERT(datetime2(7),''9999-12-31T23:59:59.9999999'')))
        THROW 58043, ''RuleVariant state periods may not overlap.'', 1;
END;';

    EXEC sys.sp_executesql N'CREATE TRIGGER [ATAPUtilities].[TR_RuleSetRuleOccurrence_History]
ON [ATAPUtilities].[RuleSetRuleOccurrence] AFTER UPDATE, DELETE AS
BEGIN
    SET NOCOUNT ON;
    IF NOT EXISTS (SELECT 1 FROM inserted) OR UPDATE(RuleSetRuleOccurrenceId) OR UPDATE(RuleSetId)
       OR UPDATE(RuleVariantId) OR UPDATE(RuleSetMembershipRoleCode) OR UPDATE(Ordinal)
       OR UPDATE(ConditionExpression) OR UPDATE(ValidFromUtc)
       OR EXISTS (SELECT 1 FROM inserted i JOIN deleted d ON d.RuleSetRuleOccurrenceId=i.RuleSetRuleOccurrenceId
                  WHERE d.ValidToUtc IS NOT NULL OR i.ValidToUtc IS NULL)
        THROW 58036, ''RuleSet occurrence history is append-only; only an open period may be closed.'', 1;
END;';

    EXEC sys.sp_executesql N'CREATE TRIGGER [ATAPUtilities].[TR_BuildSetRuleSetOccurrence_History]
ON [ATAPUtilities].[BuildSetRuleSetOccurrence] AFTER UPDATE, DELETE AS
BEGIN
    SET NOCOUNT ON;
    IF NOT EXISTS (SELECT 1 FROM inserted) OR UPDATE(BuildSetRuleSetOccurrenceId) OR UPDATE(BuildSetId)
       OR UPDATE(RuleSetId) OR UPDATE(Ordinal) OR UPDATE(ConditionExpression) OR UPDATE(ValidFromUtc)
       OR EXISTS (SELECT 1 FROM inserted i JOIN deleted d ON d.BuildSetRuleSetOccurrenceId=i.BuildSetRuleSetOccurrenceId
                  WHERE d.ValidToUtc IS NOT NULL OR i.ValidToUtc IS NULL)
        THROW 58037, ''BuildSet occurrence history is append-only; only an open period may be closed.'', 1;
END;';

    EXEC sys.sp_executesql N'CREATE PROCEDURE [ATAPUtilities].[ResolveBuildSetRulesAsOf]
        @BuildSetId uniqueidentifier,
        @AsOfUtc datetime2(7)
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;
    IF @BuildSetId IS NULL OR @AsOfUtc IS NULL
        THROW 58020, ''BuildSetId and AsOfUtc are required.'', 1;
    IF NOT EXISTS (SELECT 1 FROM [ATAPUtilities].[BuildSet] WHERE [BuildSetId]=@BuildSetId)
        THROW 58021, ''BuildSet does not exist.'', 1;

    SELECT bo.[BuildSetRuleSetOccurrenceId], bo.[BuildSetId], bo.[RuleSetId], bo.[Ordinal] AS [BuildSetOrdinal],
           ro.[RuleSetRuleOccurrenceId], ro.[Ordinal] AS [RuleSetOrdinal], ro.[RuleSetMembershipRoleCode],
           rv.[RuleVariantId], rv.[RuleId], rvs.[RuleVariantStateId],
           ROW_NUMBER() OVER (PARTITION BY rv.[RuleId]
                              ORDER BY bo.[Ordinal] DESC, ro.[Ordinal] ASC,
                                       bo.[BuildSetRuleSetOccurrenceId], ro.[RuleSetRuleOccurrenceId]) AS [PrecedenceRank]
    INTO #Candidates
    FROM [ATAPUtilities].[BuildSetRuleSetOccurrence] bo
    JOIN [ATAPUtilities].[RuleSetRuleOccurrence] ro ON ro.[RuleSetId]=bo.[RuleSetId]
    JOIN [ATAPUtilities].[RuleVariant] rv ON rv.[RuleVariantId]=ro.[RuleVariantId] AND rv.[OwningRuleSetId]=ro.[RuleSetId]
    JOIN [ATAPUtilities].[RuleVariantState] rvs ON rvs.[RuleVariantId]=rv.[RuleVariantId]
    WHERE bo.[BuildSetId]=@BuildSetId
      AND bo.[ConditionExpression] IS NULL AND ro.[ConditionExpression] IS NULL
      AND bo.[ValidFromUtc]<=@AsOfUtc AND (bo.[ValidToUtc] IS NULL OR @AsOfUtc<bo.[ValidToUtc])
      AND ro.[ValidFromUtc]<=@AsOfUtc AND (ro.[ValidToUtc] IS NULL OR @AsOfUtc<ro.[ValidToUtc])
      AND rvs.[ValidFromUtc]<=@AsOfUtc AND (rvs.[ValidToUtc] IS NULL OR @AsOfUtc<rvs.[ValidToUtc])
      AND rvs.[LifecycleStatusCode]=''Active'';

    IF EXISTS
    (
        SELECT 1 FROM #Candidates c
        WHERE c.[RuleSetMembershipRoleCode] IN (''Override'',''Suppress'')
          AND NOT EXISTS (SELECT 1 FROM #Candidates lowerCandidate
                          WHERE lowerCandidate.[RuleId]=c.[RuleId]
                            AND lowerCandidate.[PrecedenceRank]>c.[PrecedenceRank])
    )
        THROW 58022, ''Override and Suppress require a lower-precedence baseline with the same RuleId.'', 1;

    IF EXISTS
    (
        SELECT 1 FROM #Candidates c
        WHERE c.[RuleSetMembershipRoleCode]=''Add''
          AND EXISTS (SELECT 1 FROM #Candidates lowerCandidate
                      WHERE lowerCandidate.[RuleId]=c.[RuleId]
                        AND lowerCandidate.[PrecedenceRank]>c.[PrecedenceRank])
    )
        THROW 58023, ''Add collides with a lower-precedence candidate for the same RuleId.'', 1;

    SELECT c.[RuleId], c.[RuleVariantId], c.[RuleVariantStateId], c.[RuleSetMembershipRoleCode],
           CASE WHEN c.[PrecedenceRank]=1 AND c.[RuleSetMembershipRoleCode]=''Suppress'' THEN ''Suppressed''
                WHEN c.[PrecedenceRank]=1 THEN ''Selected'' ELSE ''Shadowed'' END AS [ResolutionDisposition],
           c.[PrecedenceRank], c.[BuildSetId], c.[BuildSetRuleSetOccurrenceId], c.[BuildSetOrdinal],
           c.[RuleSetId], c.[RuleSetRuleOccurrenceId], c.[RuleSetOrdinal]
    FROM #Candidates c
    ORDER BY c.[RuleId], c.[PrecedenceRank];
END;';

    /* Lookup shape (design 5.2, V6-D15): RulePurpose */
    CREATE TABLE [ATAPUtilities].[RulePurpose]
    (
        [RulePurposeId] uniqueidentifier NOT NULL,
        [PhiloteId] uniqueidentifier NOT NULL,
        [PublisherCode] nvarchar(128) COLLATE Latin1_General_100_BIN2 NOT NULL,
        [RulePurposeCode] nvarchar(128) COLLATE Latin1_General_100_BIN2 NOT NULL,
        [DisplayName] nvarchar(256) NOT NULL,
        [Description] nvarchar(2048) NULL,
        [Ordinal] int NOT NULL,
        CONSTRAINT [PK_RulePurpose] PRIMARY KEY ([RulePurposeId]),
        CONSTRAINT [FK_RulePurpose_Philote] FOREIGN KEY ([PhiloteId]) REFERENCES [ATAPUtilities].[Philote] ([PhiloteId]) ON DELETE NO ACTION ON UPDATE NO ACTION,
        CONSTRAINT [UQ_RulePurpose_Philote] UNIQUE ([PhiloteId]),
        CONSTRAINT [CK_RulePurpose_Philote_Equals_Id] CHECK ([RulePurposeId] = [PhiloteId]),
        CONSTRAINT [UQ_RulePurpose_Publisher_Code] UNIQUE ([PublisherCode], [RulePurposeCode]),
        CONSTRAINT [CK_RulePurpose_Publisher_NotEmpty] CHECK (DATALENGTH([PublisherCode]) > 0),
        CONSTRAINT [CK_RulePurpose_Code_NotEmpty] CHECK (DATALENGTH([RulePurposeCode]) > 0),
        CONSTRAINT [CK_RulePurpose_Ordinal] CHECK ([Ordinal] >= 0)
    );

    /* Lookup shape (design 5.2, V6-D15): ScalarStorageKind */
    CREATE TABLE [ATAPUtilities].[ScalarStorageKind]
    (
        [ScalarStorageKindId] uniqueidentifier NOT NULL,
        [PhiloteId] uniqueidentifier NOT NULL,
        [PublisherCode] nvarchar(128) COLLATE Latin1_General_100_BIN2 NOT NULL,
        [ScalarStorageKindCode] nvarchar(128) COLLATE Latin1_General_100_BIN2 NOT NULL,
        [DisplayName] nvarchar(256) NOT NULL,
        [Description] nvarchar(2048) NULL,
        [Ordinal] int NOT NULL,
        CONSTRAINT [PK_ScalarStorageKind] PRIMARY KEY ([ScalarStorageKindId]),
        CONSTRAINT [FK_ScalarStorageKind_Philote] FOREIGN KEY ([PhiloteId]) REFERENCES [ATAPUtilities].[Philote] ([PhiloteId]) ON DELETE NO ACTION ON UPDATE NO ACTION,
        CONSTRAINT [UQ_ScalarStorageKind_Philote] UNIQUE ([PhiloteId]),
        CONSTRAINT [CK_ScalarStorageKind_Philote_Equals_Id] CHECK ([ScalarStorageKindId] = [PhiloteId]),
        CONSTRAINT [UQ_ScalarStorageKind_Publisher_Code] UNIQUE ([PublisherCode], [ScalarStorageKindCode]),
        CONSTRAINT [CK_ScalarStorageKind_Publisher_NotEmpty] CHECK (DATALENGTH([PublisherCode]) > 0),
        CONSTRAINT [CK_ScalarStorageKind_Code_NotEmpty] CHECK (DATALENGTH([ScalarStorageKindCode]) > 0),
        CONSTRAINT [CK_ScalarStorageKind_Ordinal] CHECK ([Ordinal] >= 0)
    );

    /* Lookup shape (design 5.2, V6-D15): ExecutorContract */
    CREATE TABLE [ATAPUtilities].[ExecutorContract]
    (
        [ExecutorContractId] uniqueidentifier NOT NULL,
        [PhiloteId] uniqueidentifier NOT NULL,
        [PublisherCode] nvarchar(128) COLLATE Latin1_General_100_BIN2 NOT NULL,
        [ExecutorContractCode] nvarchar(128) COLLATE Latin1_General_100_BIN2 NOT NULL,
        [DisplayName] nvarchar(256) NOT NULL,
        [Description] nvarchar(2048) NULL,
        [Ordinal] int NOT NULL,
        CONSTRAINT [PK_ExecutorContract] PRIMARY KEY ([ExecutorContractId]),
        CONSTRAINT [FK_ExecutorContract_Philote] FOREIGN KEY ([PhiloteId]) REFERENCES [ATAPUtilities].[Philote] ([PhiloteId]) ON DELETE NO ACTION ON UPDATE NO ACTION,
        CONSTRAINT [UQ_ExecutorContract_Philote] UNIQUE ([PhiloteId]),
        CONSTRAINT [CK_ExecutorContract_Philote_Equals_Id] CHECK ([ExecutorContractId] = [PhiloteId]),
        CONSTRAINT [UQ_ExecutorContract_Publisher_Code] UNIQUE ([PublisherCode], [ExecutorContractCode]),
        CONSTRAINT [CK_ExecutorContract_Publisher_NotEmpty] CHECK (DATALENGTH([PublisherCode]) > 0),
        CONSTRAINT [CK_ExecutorContract_Code_NotEmpty] CHECK (DATALENGTH([ExecutorContractCode]) > 0),
        CONSTRAINT [CK_ExecutorContract_Ordinal] CHECK ([Ordinal] >= 0)
    );

    /* Lookup shape (design 5.2, V6-D15): ExecutionClassification */
    CREATE TABLE [ATAPUtilities].[ExecutionClassification]
    (
        [ExecutionClassificationId] uniqueidentifier NOT NULL,
        [PhiloteId] uniqueidentifier NOT NULL,
        [PublisherCode] nvarchar(128) COLLATE Latin1_General_100_BIN2 NOT NULL,
        [ExecutionClassificationCode] nvarchar(128) COLLATE Latin1_General_100_BIN2 NOT NULL,
        [DisplayName] nvarchar(256) NOT NULL,
        [Description] nvarchar(2048) NULL,
        [Ordinal] int NOT NULL,
        CONSTRAINT [PK_ExecutionClassification] PRIMARY KEY ([ExecutionClassificationId]),
        CONSTRAINT [FK_ExecutionClassification_Philote] FOREIGN KEY ([PhiloteId]) REFERENCES [ATAPUtilities].[Philote] ([PhiloteId]) ON DELETE NO ACTION ON UPDATE NO ACTION,
        CONSTRAINT [UQ_ExecutionClassification_Philote] UNIQUE ([PhiloteId]),
        CONSTRAINT [CK_ExecutionClassification_Philote_Equals_Id] CHECK ([ExecutionClassificationId] = [PhiloteId]),
        CONSTRAINT [UQ_ExecutionClassification_Publisher_Code] UNIQUE ([PublisherCode], [ExecutionClassificationCode]),
        CONSTRAINT [CK_ExecutionClassification_Publisher_NotEmpty] CHECK (DATALENGTH([PublisherCode]) > 0),
        CONSTRAINT [CK_ExecutionClassification_Code_NotEmpty] CHECK (DATALENGTH([ExecutionClassificationCode]) > 0),
        CONSTRAINT [CK_ExecutionClassification_Ordinal] CHECK ([Ordinal] >= 0)
    );

    /* Lookup shape (design 5.2, V6-D15): RuleOutputDisposition */
    CREATE TABLE [ATAPUtilities].[RuleOutputDisposition]
    (
        [RuleOutputDispositionId] uniqueidentifier NOT NULL,
        [PhiloteId] uniqueidentifier NOT NULL,
        [PublisherCode] nvarchar(128) COLLATE Latin1_General_100_BIN2 NOT NULL,
        [RuleOutputDispositionCode] nvarchar(128) COLLATE Latin1_General_100_BIN2 NOT NULL,
        [DisplayName] nvarchar(256) NOT NULL,
        [Description] nvarchar(2048) NULL,
        [Ordinal] int NOT NULL,
        CONSTRAINT [PK_RuleOutputDisposition] PRIMARY KEY ([RuleOutputDispositionId]),
        CONSTRAINT [FK_RuleOutputDisposition_Philote] FOREIGN KEY ([PhiloteId]) REFERENCES [ATAPUtilities].[Philote] ([PhiloteId]) ON DELETE NO ACTION ON UPDATE NO ACTION,
        CONSTRAINT [UQ_RuleOutputDisposition_Philote] UNIQUE ([PhiloteId]),
        CONSTRAINT [CK_RuleOutputDisposition_Philote_Equals_Id] CHECK ([RuleOutputDispositionId] = [PhiloteId]),
        CONSTRAINT [UQ_RuleOutputDisposition_Publisher_Code] UNIQUE ([PublisherCode], [RuleOutputDispositionCode]),
        CONSTRAINT [CK_RuleOutputDisposition_Publisher_NotEmpty] CHECK (DATALENGTH([PublisherCode]) > 0),
        CONSTRAINT [CK_RuleOutputDisposition_Code_NotEmpty] CHECK (DATALENGTH([RuleOutputDispositionCode]) > 0),
        CONSTRAINT [CK_RuleOutputDisposition_Ordinal] CHECK ([Ordinal] >= 0)
    );

    /* Lookup shape (design 5.2, V6-D15): CompositionCardinality */
    CREATE TABLE [ATAPUtilities].[CompositionCardinality]
    (
        [CompositionCardinalityId] uniqueidentifier NOT NULL,
        [PhiloteId] uniqueidentifier NOT NULL,
        [PublisherCode] nvarchar(128) COLLATE Latin1_General_100_BIN2 NOT NULL,
        [CompositionCardinalityCode] nvarchar(128) COLLATE Latin1_General_100_BIN2 NOT NULL,
        [DisplayName] nvarchar(256) NOT NULL,
        [Description] nvarchar(2048) NULL,
        [Ordinal] int NOT NULL,
        CONSTRAINT [PK_CompositionCardinality] PRIMARY KEY ([CompositionCardinalityId]),
        CONSTRAINT [FK_CompositionCardinality_Philote] FOREIGN KEY ([PhiloteId]) REFERENCES [ATAPUtilities].[Philote] ([PhiloteId]) ON DELETE NO ACTION ON UPDATE NO ACTION,
        CONSTRAINT [UQ_CompositionCardinality_Philote] UNIQUE ([PhiloteId]),
        CONSTRAINT [CK_CompositionCardinality_Philote_Equals_Id] CHECK ([CompositionCardinalityId] = [PhiloteId]),
        CONSTRAINT [UQ_CompositionCardinality_Publisher_Code] UNIQUE ([PublisherCode], [CompositionCardinalityCode]),
        CONSTRAINT [CK_CompositionCardinality_Publisher_NotEmpty] CHECK (DATALENGTH([PublisherCode]) > 0),
        CONSTRAINT [CK_CompositionCardinality_Code_NotEmpty] CHECK (DATALENGTH([CompositionCardinalityCode]) > 0),
        CONSTRAINT [CK_CompositionCardinality_Ordinal] CHECK ([Ordinal] >= 0)
    );

    ALTER TABLE [ATAPUtilities].[RuleOutputDefinition]
        ADD CONSTRAINT [UQ_RuleOutputDefinition_Id_Rule] UNIQUE ([RuleOutputDefinitionId], [RuleId]);

    ALTER TABLE [ATAPUtilities].[RuleInputDefinition]
        ADD CONSTRAINT [UQ_RuleInputDefinition_Id_Rule] UNIQUE ([RuleInputDefinitionId], [RuleId]);

    CREATE TABLE [ATAPUtilities].[RuleDependencyEdge]
    (
        [RuleDependencyEdgeId] uniqueidentifier NOT NULL,
        [PrerequisiteRuleId] uniqueidentifier NOT NULL,
        [DependentRuleId] uniqueidentifier NOT NULL,
        [RecordedAtUtc] datetime2(7) NOT NULL CONSTRAINT [DF_RuleDependencyEdge_RecordedAtUtc] DEFAULT (SYSUTCDATETIME()),
        CONSTRAINT [PK_RuleDependencyEdge] PRIMARY KEY ([RuleDependencyEdgeId]),
        CONSTRAINT [FK_RuleDependencyEdge_Prerequisite] FOREIGN KEY ([PrerequisiteRuleId])
            REFERENCES [ATAPUtilities].[Rule] ([RuleId]) ON DELETE NO ACTION ON UPDATE NO ACTION,
        CONSTRAINT [FK_RuleDependencyEdge_Dependent] FOREIGN KEY ([DependentRuleId])
            REFERENCES [ATAPUtilities].[Rule] ([RuleId]) ON DELETE NO ACTION ON UPDATE NO ACTION,
        CONSTRAINT [UQ_RuleDependencyEdge_Pair] UNIQUE ([PrerequisiteRuleId], [DependentRuleId]),
        CONSTRAINT [UQ_RuleDependencyEdge_Id_Rules] UNIQUE ([RuleDependencyEdgeId], [PrerequisiteRuleId], [DependentRuleId]),
        CONSTRAINT [CK_RuleDependencyEdge_NotSelf] CHECK ([PrerequisiteRuleId] <> [DependentRuleId])
    );

    CREATE TABLE [ATAPUtilities].[RuleOutputInputBinding]
    (
        [RuleOutputInputBindingId] uniqueidentifier NOT NULL,
        [RuleDependencyEdgeId] uniqueidentifier NOT NULL,
        [PrerequisiteRuleId] uniqueidentifier NOT NULL,
        [DependentRuleId] uniqueidentifier NOT NULL,
        [RuleOutputDefinitionId] uniqueidentifier NOT NULL,
        [RuleInputDefinitionId] uniqueidentifier NOT NULL,
        [RecordedAtUtc] datetime2(7) NOT NULL CONSTRAINT [DF_RuleOutputInputBinding_RecordedAtUtc] DEFAULT (SYSUTCDATETIME()),
        CONSTRAINT [PK_RuleOutputInputBinding] PRIMARY KEY ([RuleOutputInputBindingId]),
        CONSTRAINT [FK_RuleOutputInputBinding_Edge] FOREIGN KEY ([RuleDependencyEdgeId], [PrerequisiteRuleId], [DependentRuleId])
            REFERENCES [ATAPUtilities].[RuleDependencyEdge] ([RuleDependencyEdgeId], [PrerequisiteRuleId], [DependentRuleId])
            ON DELETE NO ACTION ON UPDATE NO ACTION,
        CONSTRAINT [FK_RuleOutputInputBinding_Output] FOREIGN KEY ([RuleOutputDefinitionId], [PrerequisiteRuleId])
            REFERENCES [ATAPUtilities].[RuleOutputDefinition] ([RuleOutputDefinitionId], [RuleId])
            ON DELETE NO ACTION ON UPDATE NO ACTION,
        CONSTRAINT [FK_RuleOutputInputBinding_Input] FOREIGN KEY ([RuleInputDefinitionId], [DependentRuleId])
            REFERENCES [ATAPUtilities].[RuleInputDefinition] ([RuleInputDefinitionId], [RuleId])
            ON DELETE NO ACTION ON UPDATE NO ACTION,
        CONSTRAINT [UQ_RuleOutputInputBinding_Input] UNIQUE ([RuleInputDefinitionId])
    );

    EXEC sys.sp_executesql N'CREATE TRIGGER [ATAPUtilities].[TR_RuleOutputInputBinding_Type]
ON [ATAPUtilities].[RuleOutputInputBinding] AFTER INSERT, UPDATE AS
BEGIN
    SET NOCOUNT ON;
    IF EXISTS (SELECT 1 FROM inserted AS b
        JOIN ATAPUtilities.RuleOutputDefinition AS o ON o.RuleOutputDefinitionId = b.RuleOutputDefinitionId
        JOIN ATAPUtilities.RuleInputDefinition AS i ON i.RuleInputDefinitionId = b.RuleInputDefinitionId
        WHERE o.ValueTypeId <> i.ValueTypeId)
        THROW 59045, ''Dependency ports must share their declared value type.'', 1;
END;';
    EXEC sys.sp_executesql N'CREATE TRIGGER [ATAPUtilities].[TR_RuleDependencyEdge_Acyclic]
ON [ATAPUtilities].[RuleDependencyEdge] AFTER INSERT, UPDATE AS
BEGIN
    SET NOCOUNT ON;
    IF NOT EXISTS (SELECT 1 FROM inserted) RETURN;
    -- Serialize graph mutations while checking reachability, including multi-row statements.
    DECLARE @edges bigint;
    SELECT @edges = COUNT_BIG(*) FROM ATAPUtilities.RuleDependencyEdge WITH (TABLOCKX, HOLDLOCK);
    DECLARE @seen TABLE (origin uniqueidentifier, node uniqueidentifier, PRIMARY KEY(origin,node));
    DECLARE @front TABLE (origin uniqueidentifier, node uniqueidentifier, PRIMARY KEY(origin,node));
    INSERT @front SELECT PrerequisiteRuleId, DependentRuleId FROM inserted;
    WHILE EXISTS (SELECT 1 FROM @front)
    BEGIN
        IF EXISTS (SELECT 1 FROM @front WHERE origin = node)
            THROW 59046, ''Rule dependencies must be acyclic.'', 1;
        INSERT @seen SELECT origin,node FROM @front;
        DELETE FROM @front;
        INSERT @front (origin,node)
        SELECT DISTINCT visited.origin, edge.DependentRuleId
        FROM @seen AS visited
        JOIN ATAPUtilities.RuleDependencyEdge AS edge WITH (HOLDLOCK) ON edge.PrerequisiteRuleId = visited.node
        WHERE NOT EXISTS (SELECT 1 FROM @seen AS prior WHERE prior.origin = visited.origin AND prior.node = edge.DependentRuleId);
    END;
END;';

    /* Entity shape (design 5.2): RulePrimitiveComposition */
    CREATE TABLE [ATAPUtilities].[RulePrimitiveComposition]
    (
        [RulePrimitiveCompositionId] uniqueidentifier NOT NULL,
        [PhiloteId] uniqueidentifier NOT NULL,
        [RulePrimitiveCompositionCode] nvarchar(128) COLLATE Latin1_General_100_BIN2 NOT NULL,
        [DisplayName] nvarchar(256) NOT NULL,
        [Description] nvarchar(2048) NULL,
        [RuleKindId] uniqueidentifier NOT NULL,
        [RulePrimitiveId] uniqueidentifier NOT NULL,
        [Position] int NOT NULL,
        [IsOptional] bit NOT NULL,
        [CompositionCardinalityId] uniqueidentifier NOT NULL,
        [CreatedAtUtc] datetime2(7) NOT NULL CONSTRAINT [DF_RulePrimitiveComposition_CreatedAtUtc] DEFAULT (SYSUTCDATETIME()),
        [RecordedAtUtc] datetime2(7) NOT NULL CONSTRAINT [DF_RulePrimitiveComposition_RecordedAtUtc] DEFAULT (SYSUTCDATETIME()),
        CONSTRAINT [PK_RulePrimitiveComposition] PRIMARY KEY ([RulePrimitiveCompositionId]),
        CONSTRAINT [FK_RulePrimitiveComposition_Philote] FOREIGN KEY ([PhiloteId]) REFERENCES [ATAPUtilities].[Philote] ([PhiloteId]) ON DELETE NO ACTION ON UPDATE NO ACTION,
        CONSTRAINT [UQ_RulePrimitiveComposition_Philote] UNIQUE ([PhiloteId]),
        CONSTRAINT [CK_RulePrimitiveComposition_Philote_Equals_Id] CHECK ([RulePrimitiveCompositionId] = [PhiloteId]),
        CONSTRAINT [UQ_RulePrimitiveComposition_Code] UNIQUE ([RuleKindId], [RulePrimitiveCompositionCode]),
        CONSTRAINT [CK_RulePrimitiveComposition_Code_NotEmpty] CHECK (DATALENGTH([RulePrimitiveCompositionCode]) > 0),
        CONSTRAINT [FK_RulePrimitiveComposition_RuleKind] FOREIGN KEY ([RuleKindId]) REFERENCES [ATAPUtilities].[RuleKind] ([RuleKindId]) ON DELETE NO ACTION ON UPDATE NO ACTION,
        CONSTRAINT [FK_RulePrimitiveComposition_Primitive_MatchingKind] FOREIGN KEY ([RulePrimitiveId], [RuleKindId]) REFERENCES [ATAPUtilities].[RulePrimitive] ([RulePrimitiveId], [RuleKindId]) ON DELETE NO ACTION ON UPDATE NO ACTION,
        CONSTRAINT [FK_RulePrimitiveComposition_Cardinality] FOREIGN KEY ([CompositionCardinalityId]) REFERENCES [ATAPUtilities].[CompositionCardinality] ([CompositionCardinalityId]) ON DELETE NO ACTION ON UPDATE NO ACTION,
        CONSTRAINT [UQ_RulePrimitiveComposition_Position] UNIQUE ([RuleKindId], [Position]),
        CONSTRAINT [CK_RulePrimitiveComposition_Position] CHECK ([Position] >= 1)
    );

    /* Entity shape (design 5.2): RuleComposition */
    CREATE TABLE [ATAPUtilities].[RuleComposition]
    (
        [RuleCompositionId] uniqueidentifier NOT NULL,
        [PhiloteId] uniqueidentifier NOT NULL,
        [RuleCompositionCode] nvarchar(128) COLLATE Latin1_General_100_BIN2 NOT NULL,
        [DisplayName] nvarchar(256) NOT NULL,
        [Description] nvarchar(2048) NULL,
        [RuleId] uniqueidentifier NOT NULL,
        [RuleKindId] uniqueidentifier NOT NULL,
        [Position] int NOT NULL,
        [RulePrimitiveId] uniqueidentifier NOT NULL,
        [BoundInputsJson] nvarchar(max) NULL,
        [Notes] nvarchar(max) NULL,
        [CreatedAtUtc] datetime2(7) NOT NULL CONSTRAINT [DF_RuleComposition_CreatedAtUtc] DEFAULT (SYSUTCDATETIME()),
        [RecordedAtUtc] datetime2(7) NOT NULL CONSTRAINT [DF_RuleComposition_RecordedAtUtc] DEFAULT (SYSUTCDATETIME()),
        CONSTRAINT [PK_RuleComposition] PRIMARY KEY ([RuleCompositionId]),
        CONSTRAINT [FK_RuleComposition_Philote] FOREIGN KEY ([PhiloteId]) REFERENCES [ATAPUtilities].[Philote] ([PhiloteId]) ON DELETE NO ACTION ON UPDATE NO ACTION,
        CONSTRAINT [UQ_RuleComposition_Philote] UNIQUE ([PhiloteId]),
        CONSTRAINT [CK_RuleComposition_Philote_Equals_Id] CHECK ([RuleCompositionId] = [PhiloteId]),
        CONSTRAINT [UQ_RuleComposition_Code] UNIQUE ([RuleId], [RuleCompositionCode]),
        CONSTRAINT [CK_RuleComposition_Code_NotEmpty] CHECK (DATALENGTH([RuleCompositionCode]) > 0),
        CONSTRAINT [FK_RuleComposition_Rule_MatchingKind] FOREIGN KEY ([RuleId], [RuleKindId]) REFERENCES [ATAPUtilities].[Rule] ([RuleId], [RuleKindId]) ON DELETE NO ACTION ON UPDATE NO ACTION,
        CONSTRAINT [FK_RuleComposition_Primitive_MatchingKind] FOREIGN KEY ([RulePrimitiveId], [RuleKindId]) REFERENCES [ATAPUtilities].[RulePrimitive] ([RulePrimitiveId], [RuleKindId]) ON DELETE NO ACTION ON UPDATE NO ACTION,
        CONSTRAINT [UQ_RuleComposition_Position] UNIQUE ([RuleId], [Position]),
        CONSTRAINT [CK_RuleComposition_Position] CHECK ([Position] >= 1),
        CONSTRAINT [CK_RuleComposition_BoundInputsJson] CHECK ([BoundInputsJson] IS NULL OR ISJSON([BoundInputsJson]) = 1)
    );

    EXEC sys.sp_executesql N'CREATE TYPE [ATAPUtilities].[RulePublicationPart] AS TABLE (
    RuleCompositionId uniqueidentifier NOT NULL PRIMARY KEY,
    RuleCompositionCode nvarchar(128) NOT NULL,
    DisplayName nvarchar(256) NOT NULL,
    Description nvarchar(2048) NULL,
    Position int NOT NULL UNIQUE,
    RulePrimitiveId uniqueidentifier NOT NULL,
    BoundInputsJson nvarchar(max) NULL,
    Notes nvarchar(max) NULL
);';
    EXEC sys.sp_executesql N'CREATE PROCEDURE [ATAPUtilities].[PublishRule]
    @RuleId uniqueidentifier, @RuleKindId uniqueidentifier, @RuleCode varchar(128), @RuleBody nvarchar(max),
    @Parts ATAPUtilities.RulePublicationPart READONLY
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;
    IF NOT EXISTS (SELECT 1 FROM @Parts)
        THROW 59047, ''A published rule requires at least one composition part.'', 1;
    BEGIN TRY
        BEGIN TRANSACTION;
        -- Required Philotes are supplied by the same identity/seed workflow as other V6 entities.
        INSERT [ATAPUtilities].[Rule] (RuleId, PhiloteId, RuleKindId, RuleCode, RuleBody)
        VALUES (@RuleId, @RuleId, @RuleKindId, @RuleCode, @RuleBody);
        INSERT ATAPUtilities.RuleComposition
            (RuleCompositionId, PhiloteId, RuleCompositionCode, DisplayName, Description,
             RuleId, RuleKindId, Position, RulePrimitiveId, BoundInputsJson, Notes)
        SELECT RuleCompositionId, RuleCompositionId, RuleCompositionCode, DisplayName, Description,
               @RuleId, @RuleKindId, Position, RulePrimitiveId, BoundInputsJson, Notes
        FROM @Parts;
        COMMIT TRANSACTION;
    END TRY
    BEGIN CATCH
        IF XACT_STATE() <> 0 ROLLBACK TRANSACTION;
        THROW;
    END CATCH;
END;';
    EXEC sys.sp_executesql N'CREATE TRIGGER [ATAPUtilities].[TR_RuleComposition_Freeze]
ON [ATAPUtilities].[RuleComposition] AFTER INSERT, UPDATE, DELETE AS
BEGIN
    SET NOCOUNT ON;
    IF EXISTS (SELECT 1 FROM deleted)
        THROW 59048, ''Published rule composition is immutable.'', 1;
    IF EXISTS (
        SELECT 1 FROM (SELECT DISTINCT RuleId FROM inserted) AS changed
        JOIN ATAPUtilities.RuleComposition AS part WITH (UPDLOCK, HOLDLOCK)
          ON part.RuleId = changed.RuleId
        WHERE NOT EXISTS (SELECT 1 FROM inserted AS i WHERE i.RuleCompositionId = part.RuleCompositionId)
    ) THROW 59048, ''Publish all composition parts with the rule.'', 1;
END;';

    -- PublishRule uses same-owner chaining; ordinary writers cannot commit an empty rule or append parts.
    DENY INSERT, UPDATE, DELETE ON OBJECT::[ATAPUtilities].[Rule] TO [public];
    DENY INSERT, UPDATE, DELETE ON OBJECT::[ATAPUtilities].[RuleComposition] TO [public];
    EXEC sys.sp_executesql N'CREATE TRIGGER [ATAPUtilities].[TR_RuleSetMembershipRole_Immutable]
ON [ATAPUtilities].[RuleSetMembershipRole] AFTER UPDATE, DELETE AS
BEGIN
    SET NOCOUNT ON;
    IF EXISTS (SELECT 1 FROM deleted)
        THROW 59049, ''The three carried membership operation codes are immutable.'', 1;
END;';

    EXEC sys.sp_executesql N'CREATE PROCEDURE [ATAPUtilities].[ReadAceCommanderRuleKinds]
AS
BEGIN
    SET NOCOUNT ON;
    SELECT TOP (50) RuleKindId, RuleKindCode, RuleKindName, LanguageName
    FROM [ATAPUtilities].[RuleKind]
    ORDER BY RuleKindCode ASC, RuleKindId ASC;
END;';

    COMMIT TRANSACTION;
END TRY
BEGIN CATCH
    IF XACT_STATE() <> 0
        ROLLBACK TRANSACTION;
    THROW;
END CATCH;
