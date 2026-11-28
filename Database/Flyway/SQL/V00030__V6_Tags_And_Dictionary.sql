SET QUOTED_IDENTIFIER ON; SET ANSI_NULLS ON; SET ANSI_PADDING ON; SET ANSI_WARNINGS ON; SET ARITHABORT ON; SET CONCAT_NULL_YIELDS_NULL ON; SET NUMERIC_ROUNDABORT OFF; SET XACT_ABORT ON;
-- V00030: dictionary and tag classification schema.
SET NOCOUNT ON;
SET XACT_ABORT ON;
BEGIN TRY
BEGIN TRANSACTION;
CREATE TABLE [ATAPUtilities].[TagNamespace]
    (
        [TagNamespaceId] uniqueidentifier NOT NULL,
        [NamespaceCode] nvarchar(128) COLLATE Latin1_General_100_CI_AS_SC NOT NULL,
        [PrincipalId] uniqueidentifier NOT NULL,
        [SourceReference] nvarchar(512) NOT NULL,
        [OccurredAtUtc] datetime2(7) NOT NULL,
        [RecordedAtUtc] datetime2(7) NOT NULL,
        CONSTRAINT [PK_TagNamespace] PRIMARY KEY ([TagNamespaceId]),
        CONSTRAINT [UQ_TagNamespace_NamespaceCode] UNIQUE ([NamespaceCode]),
        CONSTRAINT [CK_TagNamespace_NamespaceCode_NotEmpty]
            CHECK (DATALENGTH([NamespaceCode]) > 0),
        CONSTRAINT [CK_TagNamespace_SourceReference_NotEmpty]
            CHECK (DATALENGTH([SourceReference]) > 0)
    );

CREATE TABLE [ATAPUtilities].[TagNamespaceSteward]
    (
        [TagNamespaceStewardId] uniqueidentifier NOT NULL,
        [TagNamespaceId] uniqueidentifier NOT NULL,
        [PrincipalId] uniqueidentifier NOT NULL,
        [ValidFromUtc] datetime2(7) NOT NULL,
        [ValidToUtc] datetime2(7) NULL,
        [SourceReference] nvarchar(512) NOT NULL,
        [OccurredAtUtc] datetime2(7) NOT NULL,
        [RecordedAtUtc] datetime2(7) NOT NULL,
        CONSTRAINT [PK_TagNamespaceSteward] PRIMARY KEY ([TagNamespaceStewardId]),
        CONSTRAINT [FK_TagNamespaceSteward_TagNamespace]
            FOREIGN KEY ([TagNamespaceId]) REFERENCES [ATAPUtilities].[TagNamespace] ([TagNamespaceId])
            ON DELETE NO ACTION ON UPDATE NO ACTION,
        CONSTRAINT [CK_TagNamespaceSteward_NonEmpty]
            CHECK ([ValidToUtc] IS NULL OR [ValidFromUtc] < [ValidToUtc]),
        CONSTRAINT [CK_TagNamespaceSteward_SourceReference_NotEmpty]
            CHECK (DATALENGTH([SourceReference]) > 0)
    );

CREATE UNIQUE INDEX [UX_TagNamespaceSteward_Current]
        ON [ATAPUtilities].[TagNamespaceSteward] ([TagNamespaceId], [PrincipalId])
        WHERE [ValidToUtc] IS NULL;

CREATE TABLE [ATAPUtilities].[Tag]
    (
        [TagId] uniqueidentifier NOT NULL,
        [TagNamespaceId] uniqueidentifier NOT NULL,
        [TagCode] nvarchar(128) COLLATE Latin1_General_100_CI_AS_SC NOT NULL,
        [PrincipalId] uniqueidentifier NOT NULL,
        [SourceReference] nvarchar(512) NOT NULL,
        [OccurredAtUtc] datetime2(7) NOT NULL,
        [RecordedAtUtc] datetime2(7) NOT NULL,
        CONSTRAINT [PK_Tag] PRIMARY KEY ([TagId]),
        CONSTRAINT [FK_Tag_Philote]
            FOREIGN KEY ([TagId]) REFERENCES [ATAPUtilities].[Philote] ([PhiloteId])
            ON DELETE NO ACTION ON UPDATE NO ACTION,
        CONSTRAINT [FK_Tag_TagNamespace]
            FOREIGN KEY ([TagNamespaceId]) REFERENCES [ATAPUtilities].[TagNamespace] ([TagNamespaceId])
            ON DELETE NO ACTION ON UPDATE NO ACTION,
        CONSTRAINT [UQ_Tag_TagNamespaceId_TagCode] UNIQUE ([TagNamespaceId], [TagCode]),
        CONSTRAINT [CK_Tag_TagCode_NotEmpty] CHECK (DATALENGTH([TagCode]) > 0),
        CONSTRAINT [CK_Tag_SourceReference_NotEmpty] CHECK (DATALENGTH([SourceReference]) > 0)
    );

CREATE TABLE [ATAPUtilities].[TagAliasType]
    (
        [TagAliasTypeId] uniqueidentifier NOT NULL,
        [AliasTypeCode] nvarchar(64) COLLATE Latin1_General_100_CI_AS_SC NOT NULL,
        [PrincipalId] uniqueidentifier NOT NULL,
        [SourceReference] nvarchar(512) NOT NULL,
        [OccurredAtUtc] datetime2(7) NOT NULL,
        [RecordedAtUtc] datetime2(7) NOT NULL,
        CONSTRAINT [PK_TagAliasType] PRIMARY KEY ([TagAliasTypeId]),
        CONSTRAINT [UQ_TagAliasType_AliasTypeCode] UNIQUE ([AliasTypeCode]),
        CONSTRAINT [CK_TagAliasType_AliasTypeCode_NotEmpty] CHECK (DATALENGTH([AliasTypeCode]) > 0),
        CONSTRAINT [CK_TagAliasType_SourceReference_NotEmpty] CHECK (DATALENGTH([SourceReference]) > 0)
    );

CREATE TABLE [ATAPUtilities].[TagState]
    (
        [TagStateId] uniqueidentifier NOT NULL,
        [TagId] uniqueidentifier NOT NULL,
        [PhiloteValidityPeriodId] uniqueidentifier NOT NULL,
        [ValidFromUtc] datetime2(7) NOT NULL,
        [ValidToUtc] datetime2(7) NULL,
        [Label] nvarchar(256) NOT NULL,
        [Description] nvarchar(2048) NULL,
        [TagStateKindCode] varchar(32) NOT NULL,
        [SuccessorTagId] uniqueidentifier NULL,
        [WithdrawalReason] nvarchar(1024) NULL,
        [PrincipalId] uniqueidentifier NOT NULL,
        [SourceReference] nvarchar(512) NOT NULL,
        [OccurredAtUtc] datetime2(7) NOT NULL,
        [RecordedAtUtc] datetime2(7) NOT NULL,
        CONSTRAINT [PK_TagState] PRIMARY KEY ([TagStateId]),
        CONSTRAINT [FK_TagState_Tag]
            FOREIGN KEY ([TagId]) REFERENCES [ATAPUtilities].[Tag] ([TagId])
            ON DELETE NO ACTION ON UPDATE NO ACTION,
        CONSTRAINT [FK_TagState_PhiloteValidityPeriod_SameIdentity]
            FOREIGN KEY ([TagId], [PhiloteValidityPeriodId])
            REFERENCES [ATAPUtilities].[PhiloteValidityPeriod] ([PhiloteId], [PhiloteValidityPeriodId])
            ON DELETE NO ACTION ON UPDATE NO ACTION,
        CONSTRAINT [FK_TagState_SuccessorTag]
            FOREIGN KEY ([SuccessorTagId]) REFERENCES [ATAPUtilities].[Tag] ([TagId])
            ON DELETE NO ACTION ON UPDATE NO ACTION,
        CONSTRAINT [CK_TagState_Label_NotEmpty] CHECK (DATALENGTH([Label]) > 0),
        CONSTRAINT [CK_TagState_SourceReference_NotEmpty] CHECK (DATALENGTH([SourceReference]) > 0),
        CONSTRAINT [CK_TagState_KindAndTerminalPayload] CHECK
        (
            ([TagStateKindCode] = 'Active'
             AND [SuccessorTagId] IS NULL
             AND [WithdrawalReason] IS NULL
             AND ([ValidToUtc] IS NULL OR [ValidFromUtc] < [ValidToUtc]))
            OR
            ([TagStateKindCode] = 'RetractedSuccessor'
             AND [SuccessorTagId] IS NOT NULL
             AND [SuccessorTagId] <> [TagId]
             AND [WithdrawalReason] IS NULL
             AND [ValidFromUtc] = [ValidToUtc])
            OR
            ([TagStateKindCode] = 'RetractedErroneous'
             AND [SuccessorTagId] IS NULL
             AND DATALENGTH([WithdrawalReason]) > 0
             AND [ValidFromUtc] = [ValidToUtc])
        )
    );

CREATE INDEX [IX_TagState_Tag_AsOf]
        ON [ATAPUtilities].[TagState] ([TagId], [ValidFromUtc], [ValidToUtc]);

CREATE INDEX [IX_TagState_TerminalBoundary]
        ON [ATAPUtilities].[TagState]
            ([TagId], [PhiloteValidityPeriodId], [ValidFromUtc], [TagStateKindCode]);

CREATE TABLE [ATAPUtilities].[TagAlias]
    (
        [TagAliasId] uniqueidentifier NOT NULL,
        [TagId] uniqueidentifier NOT NULL,
        [TagAliasTypeId] uniqueidentifier NOT NULL,
        [AliasCode] nvarchar(128) COLLATE Latin1_General_100_CI_AS_SC NOT NULL,
        [ValidFromUtc] datetime2(7) NOT NULL,
        [ValidToUtc] datetime2(7) NULL,
        [PrincipalId] uniqueidentifier NOT NULL,
        [SourceReference] nvarchar(512) NOT NULL,
        [OccurredAtUtc] datetime2(7) NOT NULL,
        [RecordedAtUtc] datetime2(7) NOT NULL,
        CONSTRAINT [PK_TagAlias] PRIMARY KEY ([TagAliasId]),
        CONSTRAINT [FK_TagAlias_Tag]
            FOREIGN KEY ([TagId]) REFERENCES [ATAPUtilities].[Tag] ([TagId])
            ON DELETE NO ACTION ON UPDATE NO ACTION,
        CONSTRAINT [FK_TagAlias_TagAliasType]
            FOREIGN KEY ([TagAliasTypeId]) REFERENCES [ATAPUtilities].[TagAliasType] ([TagAliasTypeId])
            ON DELETE NO ACTION ON UPDATE NO ACTION,
        CONSTRAINT [UQ_TagAlias_TagId_AliasCode_ValidFromUtc]
            UNIQUE ([TagId], [AliasCode], [ValidFromUtc]),
        CONSTRAINT [CK_TagAlias_NonEmpty] CHECK ([ValidFromUtc] < [ValidToUtc] OR [ValidToUtc] IS NULL),
        CONSTRAINT [CK_TagAlias_AliasCode_NotEmpty] CHECK (DATALENGTH([AliasCode]) > 0),
        CONSTRAINT [CK_TagAlias_SourceReference_NotEmpty] CHECK (DATALENGTH([SourceReference]) > 0)
    );

EXEC sys.sp_executesql N'CREATE TRIGGER [ATAPUtilities].[TR_TagNamespace_ImmutableNoDelete]
ON [ATAPUtilities].[TagNamespace]
AFTER UPDATE, DELETE
AS
BEGIN
    SET NOCOUNT ON;
    THROW 55010, ''TagNamespace rows are immutable and cannot be deleted.'', 1;
END;';

EXEC sys.sp_executesql N'CREATE TRIGGER [ATAPUtilities].[TR_TagNamespaceSteward_History]
ON [ATAPUtilities].[TagNamespaceSteward]
AFTER INSERT, UPDATE, DELETE
AS
BEGIN
    SET NOCOUNT ON;

    IF EXISTS (SELECT 1 FROM deleted) AND NOT EXISTS (SELECT 1 FROM inserted)
        THROW 55011, ''TagNamespaceSteward history cannot be deleted.'', 1;

    IF EXISTS (SELECT 1 FROM deleted) AND EXISTS (SELECT 1 FROM inserted)
       AND UPDATE([TagNamespaceStewardId])
        THROW 55060, ''TagNamespaceStewardId is immutable.'', 1;

    IF EXISTS
    (
        SELECT 1
        FROM inserted AS i
        INNER JOIN deleted AS d ON d.TagNamespaceStewardId = i.TagNamespaceStewardId
        WHERE i.TagNamespaceId <> d.TagNamespaceId
           OR i.PrincipalId <> d.PrincipalId
           OR i.ValidFromUtc <> d.ValidFromUtc
           OR i.SourceReference <> d.SourceReference
           OR i.OccurredAtUtc <> d.OccurredAtUtc
           OR i.RecordedAtUtc <> d.RecordedAtUtc
           OR d.ValidToUtc IS NOT NULL
           OR i.ValidToUtc IS NULL
    )
        THROW 55012, ''Steward history is append-only; only an open interval may be closed.'', 1;

    IF EXISTS
    (
        SELECT 1
        FROM inserted AS i
        INNER JOIN [ATAPUtilities].[TagNamespaceSteward] AS s WITH (UPDLOCK, HOLDLOCK)
            ON s.TagNamespaceId = i.TagNamespaceId
           AND s.PrincipalId = i.PrincipalId
           AND s.TagNamespaceStewardId <> i.TagNamespaceStewardId
           AND i.ValidFromUtc < COALESCE(s.ValidToUtc, CONVERT(datetime2(7), ''9999-12-31T23:59:59.9999999''))
           AND s.ValidFromUtc < COALESCE(i.ValidToUtc, CONVERT(datetime2(7), ''9999-12-31T23:59:59.9999999''))
    )
        THROW 55013, ''Stewardship intervals for one namespace and principal cannot overlap.'', 1;
END;';

EXEC sys.sp_executesql N'CREATE TRIGGER [ATAPUtilities].[TR_Tag_AuthoringAndClaims]
ON [ATAPUtilities].[Tag]
AFTER INSERT, UPDATE, DELETE
AS
BEGIN
    SET NOCOUNT ON;

    IF EXISTS (SELECT 1 FROM deleted)
        THROW 55014, ''Tag roots are immutable and cannot be deleted.'', 1;

    DECLARE @LockCount int;
    SELECT @LockCount = COUNT_BIG(*)
    FROM [ATAPUtilities].[TagNamespace] AS n WITH (UPDLOCK, HOLDLOCK)
    INNER JOIN inserted AS i ON i.TagNamespaceId = n.TagNamespaceId;

    IF EXISTS
    (
        SELECT 1 FROM inserted AS i
        WHERE NOT EXISTS
        (
            SELECT 1 FROM [ATAPUtilities].[TagNamespaceSteward] AS s WITH (HOLDLOCK)
            WHERE s.TagNamespaceId = i.TagNamespaceId
              AND s.PrincipalId = i.PrincipalId
              AND s.ValidFromUtc <= i.OccurredAtUtc
              AND (s.ValidToUtc IS NULL OR i.OccurredAtUtc < s.ValidToUtc)
        )
    )
        THROW 55015, ''Tag author is not an active namespace steward at OccurredAtUtc.'', 1;

    IF EXISTS
    (
        SELECT 1 FROM inserted AS i
        INNER JOIN [ATAPUtilities].[TagAlias] AS a WITH (HOLDLOCK) ON a.AliasCode = i.TagCode
        INNER JOIN [ATAPUtilities].[Tag] AS ownerTag ON ownerTag.TagId = a.TagId
        WHERE ownerTag.TagNamespaceId = i.TagNamespaceId
    )
        THROW 55016, ''Canonical TagCode collides with a permanently claimed alias.'', 1;
END;';

EXEC sys.sp_executesql N'CREATE TRIGGER [ATAPUtilities].[TR_TagAliasType_ImmutableNoDelete]
ON [ATAPUtilities].[TagAliasType]
AFTER UPDATE, DELETE
AS
BEGIN
    SET NOCOUNT ON;
    THROW 55017, ''TagAliasType rows are immutable and cannot be deleted.'', 1;
END;';

EXEC sys.sp_executesql N'CREATE TRIGGER [ATAPUtilities].[TR_TagState_TemporalAndSuccessor]
ON [ATAPUtilities].[TagState]
AFTER INSERT, UPDATE, DELETE
AS
BEGIN
    SET NOCOUNT ON;

    IF EXISTS (SELECT 1 FROM deleted) AND NOT EXISTS (SELECT 1 FROM inserted)
        THROW 55018, ''TagState history cannot be deleted.'', 1;

    IF EXISTS (SELECT 1 FROM deleted) AND EXISTS (SELECT 1 FROM inserted)
       AND UPDATE([TagStateId])
        THROW 55061, ''TagStateId is immutable.'', 1;

    IF EXISTS
    (
        SELECT 1 FROM inserted AS i
        INNER JOIN deleted AS d ON d.TagStateId = i.TagStateId
        WHERE i.TagId <> d.TagId
           OR i.PhiloteValidityPeriodId <> d.PhiloteValidityPeriodId
           OR i.ValidFromUtc <> d.ValidFromUtc
           OR i.Label <> d.Label
           OR i.Description <> d.Description
           OR (i.Description IS NULL AND d.Description IS NOT NULL)
           OR (i.Description IS NOT NULL AND d.Description IS NULL)
           OR i.TagStateKindCode <> d.TagStateKindCode
           OR i.SuccessorTagId <> d.SuccessorTagId
           OR (i.SuccessorTagId IS NULL AND d.SuccessorTagId IS NOT NULL)
           OR (i.SuccessorTagId IS NOT NULL AND d.SuccessorTagId IS NULL)
           OR i.WithdrawalReason <> d.WithdrawalReason
           OR (i.WithdrawalReason IS NULL AND d.WithdrawalReason IS NOT NULL)
           OR (i.WithdrawalReason IS NOT NULL AND d.WithdrawalReason IS NULL)
           OR i.PrincipalId <> d.PrincipalId
           OR i.SourceReference <> d.SourceReference
           OR i.OccurredAtUtc <> d.OccurredAtUtc
           OR i.RecordedAtUtc <> d.RecordedAtUtc
           OR d.TagStateKindCode <> ''Active''
           OR d.ValidToUtc IS NOT NULL
           OR i.ValidToUtc IS NULL
    )
        THROW 55019, ''TagState is append/close-only.'', 1;

    IF EXISTS
    (
        SELECT 1 FROM inserted AS i
        INNER JOIN [ATAPUtilities].[Tag] AS t ON t.TagId = i.TagId
        WHERE NOT EXISTS
        (
            SELECT 1 FROM [ATAPUtilities].[TagNamespaceSteward] AS s WITH (HOLDLOCK)
            WHERE s.TagNamespaceId = t.TagNamespaceId
              AND s.PrincipalId = i.PrincipalId
              AND s.ValidFromUtc <= i.OccurredAtUtc
              AND (s.ValidToUtc IS NULL OR i.OccurredAtUtc < s.ValidToUtc)
        )
    )
        THROW 55020, ''TagState author is not an active namespace steward at OccurredAtUtc.'', 1;

    IF EXISTS
    (
        SELECT 1 FROM inserted AS i
        INNER JOIN [ATAPUtilities].[PhiloteValidityPeriod] AS p WITH (HOLDLOCK)
            ON p.PhiloteId = i.TagId AND p.PhiloteValidityPeriodId = i.PhiloteValidityPeriodId
        WHERE (i.TagStateKindCode = ''Active'' AND
               (i.ValidFromUtc < p.ValidFromUtc
                OR (p.ValidToUtc IS NOT NULL AND (i.ValidToUtc IS NULL OR i.ValidToUtc > p.ValidToUtc))))
           OR (i.TagStateKindCode <> ''Active'' AND
               (p.ValidToUtc IS NULL OR i.ValidFromUtc <> p.ValidToUtc OR i.ValidToUtc <> p.ValidToUtc))
    )
        THROW 55021, ''TagState is not contained by its same-identity validity period or terminal boundary.'', 1;

    IF EXISTS
    (
        SELECT 1 FROM inserted AS i
        INNER JOIN [ATAPUtilities].[TagState] AS s WITH (UPDLOCK, HOLDLOCK)
            ON s.TagId = i.TagId
           AND s.TagStateKindCode = ''Active''
           AND s.TagStateId <> i.TagStateId
           AND i.TagStateKindCode = ''Active''
           AND i.ValidFromUtc < COALESCE(s.ValidToUtc, CONVERT(datetime2(7), ''9999-12-31T23:59:59.9999999''))
           AND s.ValidFromUtc < COALESCE(i.ValidToUtc, CONVERT(datetime2(7), ''9999-12-31T23:59:59.9999999''))
    )
        THROW 55022, ''Active TagState intervals cannot overlap.'', 1;

    IF EXISTS
    (
        SELECT 1
        FROM inserted AS i
        INNER JOIN [ATAPUtilities].[TagState] AS s WITH (UPDLOCK, HOLDLOCK)
            ON s.TagId = i.TagId
           AND s.PhiloteValidityPeriodId = i.PhiloteValidityPeriodId
           AND s.ValidFromUtc = i.ValidFromUtc
           AND s.TagStateId <> i.TagStateId
        WHERE i.TagStateKindCode IN (''RetractedSuccessor'', ''RetractedErroneous'')
          AND s.TagStateKindCode IN (''RetractedSuccessor'', ''RetractedErroneous'')
    )
        THROW 55032, ''Only one terminal event is permitted for a Tag validity-period boundary.'', 1;

    IF EXISTS (SELECT 1 FROM inserted WHERE TagStateKindCode = ''RetractedSuccessor'')
    BEGIN
        DECLARE @GraphLockResult int;
        EXEC @GraphLockResult = sys.sp_getapplock
            @Resource = ''ATAPUtilities.TagSuccessorGraph'',
            @LockMode = ''Exclusive'',
            @LockOwner = ''Transaction'',
            @LockTimeout = 15000,
            @DbPrincipal = ''public'';
        IF @GraphLockResult < 0
            THROW 55033, ''Unable to acquire the Tag successor-graph writer lock.'', 1;

        DECLARE @SourceTagStateId uniqueidentifier;
        DECLARE @SourceTagId uniqueidentifier;
        DECLARE @InitialSuccessorTagId uniqueidentifier;
        DECLARE @FrontierTagId uniqueidentifier;
        DECLARE @Visited TABLE (TagId uniqueidentifier NOT NULL PRIMARY KEY);
        DECLARE @Frontier TABLE (TagId uniqueidentifier NOT NULL PRIMARY KEY);

        DECLARE successor_event_cursor CURSOR LOCAL FAST_FORWARD FOR
            SELECT TagStateId, TagId, SuccessorTagId
            FROM inserted
            WHERE TagStateKindCode = ''RetractedSuccessor''
            ORDER BY TagStateId;
        OPEN successor_event_cursor;
        FETCH NEXT FROM successor_event_cursor
            INTO @SourceTagStateId, @SourceTagId, @InitialSuccessorTagId;
        WHILE @@FETCH_STATUS = 0
        BEGIN
            DELETE FROM @Visited;
            DELETE FROM @Frontier;
            INSERT INTO @Frontier (TagId) VALUES (@InitialSuccessorTagId);

            WHILE EXISTS (SELECT 1 FROM @Frontier)
            BEGIN
                SELECT TOP (1) @FrontierTagId = TagId
                FROM @Frontier
                ORDER BY TagId;
                DELETE FROM @Frontier WHERE TagId = @FrontierTagId;

                IF @FrontierTagId = @SourceTagId
                    THROW 55023, ''Tag successor cycles are prohibited.'', 1;

                IF NOT EXISTS (SELECT 1 FROM @Visited WHERE TagId = @FrontierTagId)
                BEGIN
                    INSERT INTO @Visited (TagId) VALUES (@FrontierTagId);
                    INSERT INTO @Frontier (TagId)
                    SELECT DISTINCT edge.SuccessorTagId
                    FROM [ATAPUtilities].[TagState] AS edge WITH (UPDLOCK, HOLDLOCK)
                    WHERE edge.TagId = @FrontierTagId
                      AND edge.TagStateKindCode = ''RetractedSuccessor''
                      AND edge.SuccessorTagId IS NOT NULL
                      AND NOT EXISTS
                      (
                          SELECT 1 FROM @Visited AS visited
                          WHERE visited.TagId = edge.SuccessorTagId
                      )
                      AND NOT EXISTS
                      (
                          SELECT 1 FROM @Frontier AS pending
                          WHERE pending.TagId = edge.SuccessorTagId
                      );
                END;
            END;

            FETCH NEXT FROM successor_event_cursor
                INTO @SourceTagStateId, @SourceTagId, @InitialSuccessorTagId;
        END;
        CLOSE successor_event_cursor;
        DEALLOCATE successor_event_cursor;
    END;
END;';

EXEC sys.sp_executesql N'CREATE TRIGGER [ATAPUtilities].[TR_TagAlias_TemporalAndClaims]
ON [ATAPUtilities].[TagAlias]
AFTER INSERT, UPDATE, DELETE
AS
BEGIN
    SET NOCOUNT ON;

    IF EXISTS (SELECT 1 FROM deleted) AND NOT EXISTS (SELECT 1 FROM inserted)
        THROW 55025, ''TagAlias history cannot be deleted.'', 1;

    IF EXISTS (SELECT 1 FROM deleted) AND EXISTS (SELECT 1 FROM inserted)
       AND UPDATE([TagAliasId])
        THROW 55062, ''TagAliasId is immutable.'', 1;

    IF EXISTS
    (
        SELECT 1 FROM inserted AS i
        INNER JOIN deleted AS d ON d.TagAliasId = i.TagAliasId
        WHERE i.TagId <> d.TagId
           OR i.TagAliasTypeId <> d.TagAliasTypeId
           OR i.AliasCode <> d.AliasCode
           OR i.ValidFromUtc <> d.ValidFromUtc
           OR i.PrincipalId <> d.PrincipalId
           OR i.SourceReference <> d.SourceReference
           OR i.OccurredAtUtc <> d.OccurredAtUtc
           OR i.RecordedAtUtc <> d.RecordedAtUtc
           OR d.ValidToUtc IS NOT NULL
           OR i.ValidToUtc IS NULL
    )
        THROW 55026, ''TagAlias is append/close-only.'', 1;

    DECLARE @LockCount int;
    SELECT @LockCount = COUNT_BIG(*)
    FROM [ATAPUtilities].[TagNamespace] AS n WITH (UPDLOCK, HOLDLOCK)
    INNER JOIN [ATAPUtilities].[Tag] AS t ON t.TagNamespaceId = n.TagNamespaceId
    INNER JOIN inserted AS i ON i.TagId = t.TagId;

    IF EXISTS
    (
        SELECT 1 FROM inserted AS i
        INNER JOIN [ATAPUtilities].[Tag] AS t ON t.TagId = i.TagId
        WHERE NOT EXISTS
        (
            SELECT 1 FROM [ATAPUtilities].[TagNamespaceSteward] AS s WITH (HOLDLOCK)
            WHERE s.TagNamespaceId = t.TagNamespaceId
              AND s.PrincipalId = i.PrincipalId
              AND s.ValidFromUtc <= i.OccurredAtUtc
              AND (s.ValidToUtc IS NULL OR i.OccurredAtUtc < s.ValidToUtc)
        )
    )
        THROW 55027, ''TagAlias author is not an active namespace steward at OccurredAtUtc.'', 1;

    IF EXISTS
    (
        SELECT 1 FROM inserted AS i
        INNER JOIN [ATAPUtilities].[Tag] AS ownerTag ON ownerTag.TagId = i.TagId
        INNER JOIN [ATAPUtilities].[Tag] AS canonical WITH (HOLDLOCK)
            ON canonical.TagNamespaceId = ownerTag.TagNamespaceId
           AND canonical.TagCode = i.AliasCode
    )
        THROW 55028, ''AliasCode cannot equal any canonical TagCode in its namespace.'', 1;

    IF EXISTS
    (
        SELECT 1 FROM inserted AS i
        INNER JOIN [ATAPUtilities].[Tag] AS ownerTag ON ownerTag.TagId = i.TagId
        INNER JOIN [ATAPUtilities].[TagAlias] AS a WITH (UPDLOCK, HOLDLOCK)
            ON a.AliasCode = i.AliasCode AND a.TagAliasId <> i.TagAliasId
        INNER JOIN [ATAPUtilities].[Tag] AS otherTag ON otherTag.TagId = a.TagId
        WHERE otherTag.TagNamespaceId = ownerTag.TagNamespaceId
          AND a.TagId <> i.TagId
    )
        THROW 55029, ''An alias spelling is permanently claimed by another Tag in the namespace.'', 1;

    IF EXISTS
    (
        SELECT 1 FROM inserted AS i
        INNER JOIN [ATAPUtilities].[TagAlias] AS a WITH (UPDLOCK, HOLDLOCK)
            ON a.TagId = i.TagId AND a.AliasCode = i.AliasCode AND a.TagAliasId <> i.TagAliasId
           AND i.ValidFromUtc < COALESCE(a.ValidToUtc, CONVERT(datetime2(7), ''9999-12-31T23:59:59.9999999''))
           AND a.ValidFromUtc < COALESCE(i.ValidToUtc, CONVERT(datetime2(7), ''9999-12-31T23:59:59.9999999''))
    )
        THROW 55030, ''Alias intervals for the same Tag and spelling cannot overlap.'', 1;
END;';

EXEC sys.sp_executesql N'CREATE TRIGGER [ATAPUtilities].[TR_PhiloteValidityPeriod_TagStateContainment]
ON [ATAPUtilities].[PhiloteValidityPeriod]
AFTER UPDATE
AS
BEGIN
    SET NOCOUNT ON;
    IF EXISTS
    (
        SELECT 1
        FROM inserted AS p
        INNER JOIN [ATAPUtilities].[TagState] AS s WITH (UPDLOCK, HOLDLOCK)
            ON s.TagId = p.PhiloteId AND s.PhiloteValidityPeriodId = p.PhiloteValidityPeriodId
        WHERE (s.TagStateKindCode = ''Active'' AND
               (s.ValidFromUtc < p.ValidFromUtc
                OR (p.ValidToUtc IS NOT NULL AND (s.ValidToUtc IS NULL OR s.ValidToUtc > p.ValidToUtc))))
           OR (s.TagStateKindCode <> ''Active'' AND
               (p.ValidToUtc IS NULL OR s.ValidFromUtc <> p.ValidToUtc OR s.ValidToUtc <> p.ValidToUtc))
    )
        THROW 55031, ''Validity-period change would violate TagState containment.'', 1;
END;';

EXEC sys.sp_executesql N'CREATE PROCEDURE [ATAPUtilities].[CreateTagNamespace]
    @TagNamespaceId uniqueidentifier,
    @TagNamespaceStewardId uniqueidentifier,
    @NamespaceCode nvarchar(128),
    @ActorPrincipalId uniqueidentifier,
    @SourceReference nvarchar(512),
    @OccurredAtUtc datetime2(7),
    @RecordedAtUtc datetime2(7)
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;
    IF @TagNamespaceId IS NULL OR @TagNamespaceStewardId IS NULL OR @ActorPrincipalId IS NULL
        THROW 55040, ''Namespace, steward, and actor identities are required.'', 1;
    IF NULLIF(@NamespaceCode, N'''') IS NULL OR NULLIF(@SourceReference, N'''') IS NULL
        THROW 55041, ''NamespaceCode and SourceReference are required.'', 1;
    IF @OccurredAtUtc IS NULL OR @RecordedAtUtc IS NULL
        THROW 55042, ''OccurredAtUtc and RecordedAtUtc are required.'', 1;
    BEGIN TRY
        BEGIN TRANSACTION;
        INSERT INTO [ATAPUtilities].[TagNamespace]
            (TagNamespaceId, NamespaceCode, PrincipalId, SourceReference, OccurredAtUtc, RecordedAtUtc)
        VALUES
            (@TagNamespaceId, @NamespaceCode, @ActorPrincipalId, @SourceReference, @OccurredAtUtc, @RecordedAtUtc);
        INSERT INTO [ATAPUtilities].[TagNamespaceSteward]
            (TagNamespaceStewardId, TagNamespaceId, PrincipalId, ValidFromUtc, ValidToUtc,
             SourceReference, OccurredAtUtc, RecordedAtUtc)
        VALUES
            (@TagNamespaceStewardId, @TagNamespaceId, @ActorPrincipalId, @OccurredAtUtc, NULL,
             @SourceReference, @OccurredAtUtc, @RecordedAtUtc);
        COMMIT TRANSACTION;
        SELECT * FROM [ATAPUtilities].[TagNamespace] WHERE TagNamespaceId = @TagNamespaceId;
        SELECT * FROM [ATAPUtilities].[TagNamespaceSteward]
        WHERE TagNamespaceStewardId = @TagNamespaceStewardId;
    END TRY
    BEGIN CATCH
        IF XACT_STATE() <> 0 ROLLBACK TRANSACTION;
        THROW;
    END CATCH;
END;';

EXEC sys.sp_executesql N'CREATE PROCEDURE [ATAPUtilities].[RetractTag]
    @TagId uniqueidentifier,
    @ExpectedTagStateId uniqueidentifier,
    @ExpectedPhiloteValidityPeriodId uniqueidentifier,
    @TerminalTagStateId uniqueidentifier,
    @EffectiveAtUtc datetime2(7),
    @ActorPrincipalId uniqueidentifier,
    @SourceReference nvarchar(512),
    @OccurredAtUtc datetime2(7),
    @RecordedAtUtc datetime2(7),
    @RetractionKindCode varchar(32),
    @SuccessorTagId uniqueidentifier = NULL,
    @WithdrawalReason nvarchar(1024) = NULL
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;
    IF @TagId IS NULL OR @ExpectedTagStateId IS NULL
       OR @ExpectedPhiloteValidityPeriodId IS NULL OR @TerminalTagStateId IS NULL
       OR @EffectiveAtUtc IS NULL OR @ActorPrincipalId IS NULL
       OR @OccurredAtUtc IS NULL OR @RecordedAtUtc IS NULL
        THROW 55048, ''Required retraction identity, actor, and temporal parameters cannot be null.'', 1;
    IF NULLIF(@SourceReference, N'''') IS NULL OR NULLIF(@RetractionKindCode, '''') IS NULL
        THROW 55049, ''SourceReference and RetractionKindCode are required.'', 1;
    IF @RetractionKindCode NOT IN (''RetractedSuccessor'', ''RetractedErroneous'')
        THROW 55050, ''Unsupported retraction kind.'', 1;
    IF (@RetractionKindCode = ''RetractedSuccessor'' AND (@SuccessorTagId IS NULL OR @WithdrawalReason IS NOT NULL))
       OR (@RetractionKindCode = ''RetractedErroneous'' AND (@SuccessorTagId IS NOT NULL OR NULLIF(@WithdrawalReason, N'''') IS NULL))
        THROW 55051, ''Retraction payload does not match the requested kind.'', 1;
    IF @RetractionKindCode = ''RetractedSuccessor'' AND @SuccessorTagId = @TagId
        THROW 55047, ''A Tag cannot retract to itself.'', 1;
    BEGIN TRY
        BEGIN TRANSACTION;
        DECLARE @SuccessorGraphLockResult int;
        IF @RetractionKindCode = ''RetractedSuccessor''
        BEGIN
            EXEC @SuccessorGraphLockResult = sys.sp_getapplock
                @Resource = ''ATAPUtilities.TagSuccessorGraph'',
                @LockMode = ''Exclusive'',
                @LockOwner = ''Transaction'',
                @LockTimeout = 15000,
                @DbPrincipal = ''public'';
            IF @SuccessorGraphLockResult < 0
                THROW 55033, ''Unable to acquire the Tag successor-graph writer lock.'', 1;
        END;

        DECLARE @LockResult int;
        DECLARE @LockResource nvarchar(255) =
            N''ATAPUtilities.PhiloteValidityPeriod:'' + LOWER(CONVERT(nvarchar(36), @TagId));
        EXEC @LockResult = sys.sp_getapplock @Resource=@LockResource, @LockMode=''Exclusive'',
            @LockOwner=''Transaction'', @LockTimeout=15000, @DbPrincipal=''public'';
        IF @LockResult < 0 THROW 55052, ''Unable to acquire Tag retraction lock.'', 1;

        DECLARE @TagNamespaceId uniqueidentifier;
        SELECT @TagNamespaceId = TagNamespaceId FROM [ATAPUtilities].[Tag] WITH (UPDLOCK, HOLDLOCK)
        WHERE TagId = @TagId;
        IF @TagNamespaceId IS NULL THROW 55053, ''Tag does not exist.'', 1;
        IF EXISTS (SELECT 1 FROM [ATAPUtilities].[TagState] WITH (UPDLOCK, HOLDLOCK)
                   WHERE TagStateId=@TerminalTagStateId)
            THROW 55058, ''TerminalTagStateId already exists.'', 1;
        IF @RetractionKindCode = ''RetractedSuccessor''
           AND NOT EXISTS (SELECT 1 FROM [ATAPUtilities].[Tag] WITH (UPDLOCK, HOLDLOCK)
                           WHERE TagId=@SuccessorTagId)
            THROW 55059, ''Successor Tag does not exist.'', 1;
        IF NOT EXISTS
        (
            SELECT 1 FROM [ATAPUtilities].[TagNamespaceSteward] WITH (UPDLOCK, HOLDLOCK)
            WHERE TagNamespaceId = @TagNamespaceId AND PrincipalId = @ActorPrincipalId
              AND ValidFromUtc <= @OccurredAtUtc AND (ValidToUtc IS NULL OR @OccurredAtUtc < ValidToUtc)
        ) THROW 55054, ''Actor is not an active namespace steward.'', 1;

        DECLARE @Label nvarchar(256);
        DECLARE @Description nvarchar(2048);
        SELECT @Label=Label, @Description=Description
        FROM [ATAPUtilities].[TagState] WITH (UPDLOCK, HOLDLOCK)
        WHERE TagStateId=@ExpectedTagStateId AND TagId=@TagId
          AND PhiloteValidityPeriodId=@ExpectedPhiloteValidityPeriodId
          AND TagStateKindCode=''Active'' AND ValidToUtc IS NULL AND ValidFromUtc < @EffectiveAtUtc;
        IF @Label IS NULL THROW 55055, ''Expected active TagState is stale or absent.'', 1;

        IF NOT EXISTS
        (
            SELECT 1
            FROM [ATAPUtilities].[PhiloteValidityPeriod] WITH (UPDLOCK, HOLDLOCK)
            WHERE PhiloteId=@TagId
              AND PhiloteValidityPeriodId=@ExpectedPhiloteValidityPeriodId
              AND ValidToUtc IS NULL
              AND ValidFromUtc < @EffectiveAtUtc
        ) THROW 55056, ''Expected open Philote validity period is stale or absent.'', 1;

        UPDATE [ATAPUtilities].[TagState]
        SET ValidToUtc=@EffectiveAtUtc
        WHERE TagStateId=@ExpectedTagStateId;

        UPDATE [ATAPUtilities].[PhiloteValidityPeriod]
        SET ValidToUtc=@EffectiveAtUtc
        WHERE PhiloteId=@TagId
          AND PhiloteValidityPeriodId=@ExpectedPhiloteValidityPeriodId
          AND ValidToUtc IS NULL;

        IF @@ROWCOUNT <> 1
            THROW 55057, ''Open Philote validity period changed during retraction.'', 1;

        INSERT INTO [ATAPUtilities].[TagState]
            (TagStateId, TagId, PhiloteValidityPeriodId, ValidFromUtc, ValidToUtc,
             Label, Description, TagStateKindCode, SuccessorTagId, WithdrawalReason,
             PrincipalId, SourceReference, OccurredAtUtc, RecordedAtUtc)
        VALUES
            (@TerminalTagStateId, @TagId, @ExpectedPhiloteValidityPeriodId, @EffectiveAtUtc, @EffectiveAtUtc,
             @Label, @Description, @RetractionKindCode, @SuccessorTagId, @WithdrawalReason,
             @ActorPrincipalId, @SourceReference, @OccurredAtUtc, @RecordedAtUtc);
        COMMIT TRANSACTION;
        SELECT * FROM [ATAPUtilities].[TagState] WHERE TagStateId=@TerminalTagStateId;
    END TRY
    BEGIN CATCH
        IF XACT_STATE() <> 0 ROLLBACK TRANSACTION;
        THROW;
    END CATCH;
END;';

EXEC sys.sp_executesql N'CREATE FUNCTION [ATAPUtilities].[ResolveTagAsOf]
(
    @TagId uniqueidentifier,
    @AsOfUtc datetime2(7)
)
RETURNS @Resolved TABLE
(
    RequestedTagId uniqueidentifier NULL,
    ResolvedTagId uniqueidentifier NULL,
    TagNamespaceId uniqueidentifier NULL,
    NamespaceCode nvarchar(128) NULL,
    TagCode nvarchar(128) NULL,
    TagStateId uniqueidentifier NULL,
    Label nvarchar(256) NULL,
    Description nvarchar(2048) NULL,
    ResolutionStatusCode varchar(32) NOT NULL,
    HopCount int NOT NULL
)
AS
BEGIN
    DECLARE @CurrentTagId uniqueidentifier = @TagId;
    DECLARE @CurrentStateId uniqueidentifier;
    DECLARE @CurrentKind varchar(32);
    DECLARE @SuccessorTagId uniqueidentifier;
    DECLARE @HopCount int = 0;
    DECLARE @Visited TABLE (TagId uniqueidentifier PRIMARY KEY);

    IF @TagId IS NULL OR NOT EXISTS
    (
        SELECT 1 FROM [ATAPUtilities].[Tag] WHERE TagId=@TagId
    )
    BEGIN
        INSERT INTO @Resolved
        (
            RequestedTagId, ResolvedTagId, TagNamespaceId, NamespaceCode, TagCode,
            TagStateId, Label, Description, ResolutionStatusCode, HopCount
        )
        VALUES (@TagId, NULL, NULL, NULL, NULL, NULL, NULL, NULL, ''Inactive'', 0);
        RETURN;
    END;

    WHILE @CurrentTagId IS NOT NULL AND @HopCount < 64
    BEGIN
        IF EXISTS (SELECT 1 FROM @Visited WHERE TagId=@CurrentTagId)
        BEGIN
            INSERT INTO @Resolved
            SELECT @TagId, @CurrentTagId, t.TagNamespaceId, n.NamespaceCode, t.TagCode,
                   NULL, NULL, NULL, ''Cycle'', @HopCount
            FROM [ATAPUtilities].[Tag] AS t
            INNER JOIN [ATAPUtilities].[TagNamespace] AS n ON n.TagNamespaceId=t.TagNamespaceId
            WHERE t.TagId=@CurrentTagId;
            RETURN;
        END;
        INSERT INTO @Visited VALUES (@CurrentTagId);

        SET @CurrentStateId=NULL;
        SELECT TOP (1) @CurrentStateId=s.TagStateId
        FROM [ATAPUtilities].[TagState] AS s
        INNER JOIN [ATAPUtilities].[PhiloteValidityPeriod] AS p
            ON p.PhiloteId=s.TagId AND p.PhiloteValidityPeriodId=s.PhiloteValidityPeriodId
        WHERE s.TagId=@CurrentTagId AND s.TagStateKindCode=''Active''
          AND p.ValidFromUtc <= @AsOfUtc AND (p.ValidToUtc IS NULL OR @AsOfUtc < p.ValidToUtc)
          AND s.ValidFromUtc <= @AsOfUtc AND (s.ValidToUtc IS NULL OR @AsOfUtc < s.ValidToUtc)
        ORDER BY s.ValidFromUtc DESC, s.TagStateId;

        IF @CurrentStateId IS NOT NULL
        BEGIN
            INSERT INTO @Resolved
            SELECT @TagId, t.TagId, t.TagNamespaceId, n.NamespaceCode, t.TagCode,
                   s.TagStateId, s.Label, s.Description, ''Resolved'', @HopCount
            FROM [ATAPUtilities].[Tag] AS t
            INNER JOIN [ATAPUtilities].[TagNamespace] AS n ON n.TagNamespaceId=t.TagNamespaceId
            INNER JOIN [ATAPUtilities].[TagState] AS s ON s.TagStateId=@CurrentStateId
            WHERE t.TagId=@CurrentTagId;
            RETURN;
        END;

        SET @CurrentStateId=NULL;
        SET @CurrentKind=NULL;
        SET @SuccessorTagId=NULL;
        SELECT TOP (1)
            @CurrentStateId=s.TagStateId,
            @CurrentKind=s.TagStateKindCode,
            @SuccessorTagId=s.SuccessorTagId
        FROM [ATAPUtilities].[TagState] AS s
        WHERE s.TagId=@CurrentTagId
          AND s.TagStateKindCode IN (''RetractedSuccessor'',''RetractedErroneous'')
          AND s.ValidFromUtc <= @AsOfUtc
        ORDER BY s.ValidFromUtc DESC, s.TagStateId DESC;

        IF @CurrentKind = ''RetractedErroneous''
        BEGIN
            INSERT INTO @Resolved
            SELECT @TagId, t.TagId, t.TagNamespaceId, n.NamespaceCode, t.TagCode,
                   s.TagStateId, s.Label, s.Description, ''RetractedErroneous'', @HopCount
            FROM [ATAPUtilities].[Tag] AS t
            INNER JOIN [ATAPUtilities].[TagNamespace] AS n ON n.TagNamespaceId=t.TagNamespaceId
            INNER JOIN [ATAPUtilities].[TagState] AS s ON s.TagStateId=@CurrentStateId
            WHERE t.TagId=@CurrentTagId;
            RETURN;
        END;
        IF @CurrentKind <> ''RetractedSuccessor'' OR @SuccessorTagId IS NULL
        BEGIN
            INSERT INTO @Resolved
            SELECT @TagId, t.TagId, t.TagNamespaceId, n.NamespaceCode, t.TagCode,
                   NULL, NULL, NULL, ''Inactive'', @HopCount
            FROM [ATAPUtilities].[Tag] AS t
            INNER JOIN [ATAPUtilities].[TagNamespace] AS n ON n.TagNamespaceId=t.TagNamespaceId
            WHERE t.TagId=@CurrentTagId;
            RETURN;
        END;
        SET @CurrentTagId=@SuccessorTagId;
        SET @HopCount += 1;
    END;

    INSERT INTO @Resolved
    SELECT @TagId, @CurrentTagId, t.TagNamespaceId, n.NamespaceCode, t.TagCode,
           NULL, NULL, NULL, ''DepthExceeded'', @HopCount
    FROM [ATAPUtilities].[Tag] AS t
    INNER JOIN [ATAPUtilities].[TagNamespace] AS n ON n.TagNamespaceId=t.TagNamespaceId
    WHERE t.TagId=@CurrentTagId;
    RETURN;
END;';

ALTER TABLE [ATAPUtilities].[TagState]
        ADD [IsDeprecated] bit NOT NULL
            CONSTRAINT [DF_TagState_IsDeprecated] DEFAULT (0) WITH VALUES;

CREATE TABLE [ATAPUtilities].[TagRelationType]
    (
        [TagRelationTypeId] uniqueidentifier NOT NULL,
        [RoleCode] nvarchar(64) COLLATE Latin1_General_100_CI_AS_SC NOT NULL,
        [InverseTagRelationTypeId] uniqueidentifier NOT NULL,
        [DirectionCode] varchar(16) NOT NULL,
        [RelationFamilyCode] nvarchar(64) COLLATE Latin1_General_100_CI_AS_SC NOT NULL,
        [CyclePolicyCode] varchar(16) NOT NULL,
        [IsTraversable] bit NOT NULL,
        [PrincipalId] uniqueidentifier NOT NULL,
        [SourceReference] nvarchar(512) NOT NULL,
        [OccurredAtUtc] datetime2(7) NOT NULL,
        [RecordedAtUtc] datetime2(7) NOT NULL,
        CONSTRAINT [PK_TagRelationType] PRIMARY KEY ([TagRelationTypeId]),
        CONSTRAINT [UQ_TagRelationType_RoleCode] UNIQUE ([RoleCode]),
        CONSTRAINT [FK_TagRelationType_Inverse]
            FOREIGN KEY ([InverseTagRelationTypeId])
            REFERENCES [ATAPUtilities].[TagRelationType] ([TagRelationTypeId])
            ON DELETE NO ACTION ON UPDATE NO ACTION,
        CONSTRAINT [CK_TagRelationType_Direction]
            CHECK ([DirectionCode] IN ('Symmetric', 'Canonical', 'Inverse')),
        CONSTRAINT [CK_TagRelationType_CyclePolicy]
            CHECK ([CyclePolicyCode] IN ('Allowed', 'Prohibited')),
        CONSTRAINT [CK_TagRelationType_Text]
            CHECK (DATALENGTH([RoleCode]) > 0 AND DATALENGTH([RelationFamilyCode]) > 0
                   AND DATALENGTH([SourceReference]) > 0)
    );

CREATE TABLE [ATAPUtilities].[TagRelation]
    (
        [TagRelationId] uniqueidentifier NOT NULL,
        [SourceTagId] uniqueidentifier NOT NULL,
        [TargetTagId] uniqueidentifier NOT NULL,
        [TagRelationTypeId] uniqueidentifier NOT NULL,
        [Weight] decimal(5,4) NOT NULL CONSTRAINT [DF_TagRelation_Weight] DEFAULT (1.0000),
        [PrincipalId] uniqueidentifier NOT NULL,
        [SourceReference] nvarchar(512) NOT NULL,
        [OccurredAtUtc] datetime2(7) NOT NULL,
        [RecordedAtUtc] datetime2(7) NOT NULL,
        CONSTRAINT [PK_TagRelation] PRIMARY KEY ([TagRelationId]),
        CONSTRAINT [FK_TagRelation_Philote]
            FOREIGN KEY ([TagRelationId]) REFERENCES [ATAPUtilities].[Philote] ([PhiloteId])
            ON DELETE NO ACTION ON UPDATE NO ACTION,
        CONSTRAINT [FK_TagRelation_SourceTag]
            FOREIGN KEY ([SourceTagId]) REFERENCES [ATAPUtilities].[Tag] ([TagId])
            ON DELETE NO ACTION ON UPDATE NO ACTION,
        CONSTRAINT [FK_TagRelation_TargetTag]
            FOREIGN KEY ([TargetTagId]) REFERENCES [ATAPUtilities].[Tag] ([TagId])
            ON DELETE NO ACTION ON UPDATE NO ACTION,
        CONSTRAINT [FK_TagRelation_Type]
            FOREIGN KEY ([TagRelationTypeId]) REFERENCES [ATAPUtilities].[TagRelationType] ([TagRelationTypeId])
            ON DELETE NO ACTION ON UPDATE NO ACTION,
        CONSTRAINT [UQ_TagRelation_Source_Target_Type]
            UNIQUE ([SourceTagId], [TargetTagId], [TagRelationTypeId]),
        CONSTRAINT [CK_TagRelation_NoSelfReference] CHECK ([SourceTagId] <> [TargetTagId]),
        CONSTRAINT [CK_TagRelation_Weight] CHECK ([Weight] > 0.0000 AND [Weight] <= 1.0000),
        CONSTRAINT [CK_TagRelation_SourceReference] CHECK (DATALENGTH([SourceReference]) > 0)
    );

CREATE INDEX [IX_TagRelation_Source_Role_Weight_Target]
        ON [ATAPUtilities].[TagRelation]
            ([SourceTagId], [TagRelationTypeId], [Weight] DESC, [TargetTagId], [TagRelationId]);

CREATE INDEX [IX_TagRelation_Target_Role_Source]
        ON [ATAPUtilities].[TagRelation]
            ([TargetTagId], [TagRelationTypeId], [SourceTagId], [TagRelationId]) INCLUDE ([Weight]);

EXEC sys.sp_executesql N'CREATE TYPE [ATAPUtilities].[TagRelationRoleCodeInput] AS TABLE
    ([RoleCode] nvarchar(64) COLLATE Latin1_General_100_CI_AS_SC NOT NULL PRIMARY KEY);';

EXEC sys.sp_executesql N'CREATE TRIGGER [ATAPUtilities].[TR_TagState_DeprecationImmutable]
ON [ATAPUtilities].[TagState]
AFTER UPDATE
AS
BEGIN
    SET NOCOUNT ON;
    IF EXISTS
    (
        SELECT 1 FROM inserted AS i
        INNER JOIN deleted AS d ON d.TagStateId=i.TagStateId
        WHERE i.IsDeprecated<>d.IsDeprecated
    )
        THROW 59010, ''Published TagState deprecation is immutable; append a new state.'', 1;
END;';

EXEC sys.sp_executesql N'CREATE TRIGGER [ATAPUtilities].[TR_TagRelationType_Immutable]
ON [ATAPUtilities].[TagRelationType]
AFTER INSERT, UPDATE, DELETE
AS
BEGIN
    SET NOCOUNT ON;
    IF EXISTS (SELECT 1 FROM deleted)
        THROW 59011, ''TagRelationType rows are immutable and cannot be deleted.'', 1;
    IF EXISTS
    (
        SELECT 1 FROM inserted AS i
        INNER JOIN [ATAPUtilities].[TagRelationType] AS inverseType
            ON inverseType.TagRelationTypeId=i.InverseTagRelationTypeId
        WHERE inverseType.InverseTagRelationTypeId<>i.TagRelationTypeId
           OR inverseType.RelationFamilyCode<>i.RelationFamilyCode
           OR (i.DirectionCode=''Symmetric'' AND
               (i.InverseTagRelationTypeId<>i.TagRelationTypeId OR inverseType.DirectionCode<>''Symmetric''))
           OR (i.DirectionCode=''Canonical'' AND inverseType.DirectionCode<>''Inverse'')
           OR (i.DirectionCode=''Inverse'' AND inverseType.DirectionCode<>''Canonical'')
           OR inverseType.CyclePolicyCode<>i.CyclePolicyCode
    )
        THROW 59012, ''Tag relation inverse, direction, family, or cycle metadata is inconsistent.'', 1;
END;';

EXEC sys.sp_executesql N'CREATE TRIGGER [ATAPUtilities].[TR_TagRelation_Authoring]
ON [ATAPUtilities].[TagRelation]
AFTER INSERT, UPDATE, DELETE
AS
BEGIN
    SET NOCOUNT ON;
    IF EXISTS (SELECT 1 FROM deleted)
        THROW 59015, ''TagRelation roots are immutable and cannot be deleted; close Philote validity.'', 1;

    DECLARE @LockResult int;
    EXEC @LockResult=sys.sp_getapplock @Resource=''ATAPUtilities.TagRelationGraph'',
        @LockMode=''Exclusive'', @LockOwner=''Transaction'', @LockTimeout=15000,
        @DbPrincipal=''public'';
    IF @LockResult<0 THROW 59016, ''Unable to acquire the Tag relation graph writer lock.'', 1;

    IF EXISTS
    (
        SELECT 1 FROM inserted AS i
        INNER JOIN [ATAPUtilities].[Tag] AS sourceTag ON sourceTag.TagId=i.SourceTagId
        WHERE NOT EXISTS
        (
            SELECT 1 FROM [ATAPUtilities].[TagNamespaceSteward] AS steward WITH (HOLDLOCK)
            WHERE steward.TagNamespaceId=sourceTag.TagNamespaceId
              AND steward.PrincipalId=i.PrincipalId
              AND steward.ValidFromUtc<=i.OccurredAtUtc
              AND (steward.ValidToUtc IS NULL OR i.OccurredAtUtc<steward.ValidToUtc)
        )
    )
        THROW 59017, ''Tag relation author is not an active source-namespace steward.'', 1;

    IF EXISTS
    (
        SELECT 1 FROM inserted AS i
        INNER JOIN [ATAPUtilities].[TagRelationType] AS it ON it.TagRelationTypeId=i.TagRelationTypeId
        INNER JOIN [ATAPUtilities].[TagRelation] AS existing WITH (UPDLOCK, HOLDLOCK)
            ON existing.SourceTagId=i.TargetTagId AND existing.TargetTagId=i.SourceTagId
           AND existing.TagRelationId<>i.TagRelationId
        INNER JOIN [ATAPUtilities].[TagRelationType] AS et
            ON et.TagRelationTypeId=existing.TagRelationTypeId
        WHERE (it.DirectionCode=''Symmetric'' AND et.TagRelationTypeId=it.TagRelationTypeId)
           OR (it.DirectionCode<>''Symmetric'' AND et.TagRelationTypeId=it.InverseTagRelationTypeId)
    )
        THROW 59018, ''A symmetric mirror or inverse duplicate is already stored.'', 1;

    DECLARE @CycleFound bit=0;
    ;WITH NormalizedEdges AS
    (
        SELECT rt.RelationFamilyCode,
               CASE WHEN rt.DirectionCode=''Inverse'' THEN r.TargetTagId ELSE r.SourceTagId END AS FromTagId,
               CASE WHEN rt.DirectionCode=''Inverse'' THEN r.SourceTagId ELSE r.TargetTagId END AS ToTagId
        FROM [ATAPUtilities].[TagRelation] AS r WITH (UPDLOCK, HOLDLOCK)
        INNER JOIN [ATAPUtilities].[TagRelationType] AS rt
            ON rt.TagRelationTypeId=r.TagRelationTypeId
        WHERE rt.CyclePolicyCode=''Prohibited''
    ), Seeds AS
    (
        SELECT rt.RelationFamilyCode,
               CASE WHEN rt.DirectionCode=''Inverse'' THEN i.TargetTagId ELSE i.SourceTagId END AS StartTagId,
               CASE WHEN rt.DirectionCode=''Inverse'' THEN i.SourceTagId ELSE i.TargetTagId END AS CurrentTagId,
               CONVERT(nvarchar(max), N''|''+
                   CONVERT(nvarchar(36), CASE WHEN rt.DirectionCode=''Inverse'' THEN i.TargetTagId ELSE i.SourceTagId END)+N''|''+
                   CONVERT(nvarchar(36), CASE WHEN rt.DirectionCode=''Inverse'' THEN i.SourceTagId ELSE i.TargetTagId END)+N''|'') AS Visited
        FROM inserted AS i
        INNER JOIN [ATAPUtilities].[TagRelationType] AS rt
            ON rt.TagRelationTypeId=i.TagRelationTypeId
        WHERE rt.CyclePolicyCode=''Prohibited''
    ), Walk AS
    (
        SELECT RelationFamilyCode, StartTagId, CurrentTagId, Visited FROM Seeds
        UNION ALL
        SELECT w.RelationFamilyCode, w.StartTagId, edge.ToTagId,
               CONVERT(nvarchar(max), w.Visited+CONVERT(nvarchar(36), edge.ToTagId)+N''|'')
        FROM Walk AS w
        INNER JOIN NormalizedEdges AS edge
            ON edge.RelationFamilyCode=w.RelationFamilyCode AND edge.FromTagId=w.CurrentTagId
        WHERE edge.ToTagId=w.StartTagId
           OR CHARINDEX(N''|''+CONVERT(nvarchar(36), edge.ToTagId)+N''|'', w.Visited)=0
    )
    SELECT TOP (1) @CycleFound=1 FROM Walk WHERE CurrentTagId=StartTagId
    OPTION (MAXRECURSION 32767);
    IF @CycleFound=1 THROW 59019, ''A cycle is prohibited within this Tag relation family.'', 1;
END;';

EXEC sys.sp_executesql N'CREATE PROCEDURE [ATAPUtilities].[CreateTagRelation]
    @TagRelationId uniqueidentifier,
    @PhiloteValidityPeriodId uniqueidentifier,
    @SourceTagId uniqueidentifier,
    @TargetTagId uniqueidentifier,
    @RoleCode nvarchar(64),
    @Weight decimal(5,4)=1.0000,
    @EffectiveFromUtc datetime2(7),
    @PrincipalId uniqueidentifier,
    @SourceReference nvarchar(512),
    @OccurredAtUtc datetime2(7),
    @RecordedAtUtc datetime2(7)
AS
BEGIN
    SET NOCOUNT ON; SET XACT_ABORT ON;
    IF @TagRelationId IS NULL OR @PhiloteValidityPeriodId IS NULL OR @SourceTagId IS NULL
       OR @TargetTagId IS NULL OR NULLIF(@RoleCode,N'''') IS NULL OR @EffectiveFromUtc IS NULL
       OR @PrincipalId IS NULL OR NULLIF(@SourceReference,N'''') IS NULL
       OR @OccurredAtUtc IS NULL OR @RecordedAtUtc IS NULL
        THROW 59030, ''All Tag relation identity, role, time, actor, and source parameters are required.'', 1;
    DECLARE @TypeId uniqueidentifier=(SELECT TagRelationTypeId FROM [ATAPUtilities].[TagRelationType]
                                      WHERE RoleCode=@RoleCode AND IsTraversable=1);
    IF @TypeId IS NULL THROW 59031, ''Unknown or non-traversable Tag relation role.'', 1;
    BEGIN TRY
        BEGIN TRANSACTION;
        INSERT INTO [ATAPUtilities].[Philote] ([PhiloteId],[AdditionalIdsStub]) VALUES (@TagRelationId,NULL);
        EXEC [ATAPUtilities].[CreateFirstPhiloteValidityPeriod]
            @PhiloteId=@TagRelationId, @PhiloteValidityPeriodId=@PhiloteValidityPeriodId,
            @ValidFromUtc=@EffectiveFromUtc, @ValidToUtc=NULL;
        INSERT INTO [ATAPUtilities].[TagRelation]
            ([TagRelationId],[SourceTagId],[TargetTagId],[TagRelationTypeId],[Weight],
             [PrincipalId],[SourceReference],[OccurredAtUtc],[RecordedAtUtc])
        VALUES (@TagRelationId,@SourceTagId,@TargetTagId,@TypeId,@Weight,
                @PrincipalId,@SourceReference,@OccurredAtUtc,@RecordedAtUtc);
        COMMIT TRANSACTION;
        SELECT * FROM [ATAPUtilities].[TagRelation] WHERE TagRelationId=@TagRelationId;
    END TRY BEGIN CATCH IF XACT_STATE()<>0 ROLLBACK TRANSACTION; THROW; END CATCH;
END;';

EXEC sys.sp_executesql N'CREATE PROCEDURE [ATAPUtilities].[QueryTagLogicalEdgesAsOf]
    @SourceTagId uniqueidentifier,
    @AsOfUtc datetime2(7),
    @RoleCodes [ATAPUtilities].[TagRelationRoleCodeInput] READONLY
AS
BEGIN
    SET NOCOUNT ON;
    IF @SourceTagId IS NULL OR @AsOfUtc IS NULL
        THROW 59033, ''SourceTagId and AsOfUtc are required.'', 1;
    IF EXISTS
    (
        SELECT 1 FROM @RoleCodes AS requested
        WHERE NOT EXISTS (SELECT 1 FROM [ATAPUtilities].[TagRelationType]
                          WHERE RoleCode=requested.RoleCode AND IsTraversable=1)
    ) THROW 59034, ''Unknown or non-traversable role filter.'', 1;

    ;WITH LogicalEdges AS
    (
        SELECT r.TagRelationId, r.SourceTagId, r.TargetTagId, rt.RoleCode,
               CAST(N''stored'' AS nvarchar(16)) AS Projection, r.Weight
        FROM [ATAPUtilities].[TagRelation] AS r
        INNER JOIN [ATAPUtilities].[TagRelationType] AS rt ON rt.TagRelationTypeId=r.TagRelationTypeId
        WHERE r.SourceTagId=@SourceTagId
        UNION ALL
        SELECT r.TagRelationId, r.TargetTagId, r.SourceTagId, rt.RoleCode,
               CAST(N''symmetric'' AS nvarchar(16)), r.Weight
        FROM [ATAPUtilities].[TagRelation] AS r
        INNER JOIN [ATAPUtilities].[TagRelationType] AS rt ON rt.TagRelationTypeId=r.TagRelationTypeId
        WHERE r.TargetTagId=@SourceTagId AND rt.DirectionCode=''Symmetric''
        UNION ALL
        SELECT r.TagRelationId, r.TargetTagId, r.SourceTagId, inverseType.RoleCode,
               CAST(N''inverse'' AS nvarchar(16)), r.Weight
        FROM [ATAPUtilities].[TagRelation] AS r
        INNER JOIN [ATAPUtilities].[TagRelationType] AS rt ON rt.TagRelationTypeId=r.TagRelationTypeId
        INNER JOIN [ATAPUtilities].[TagRelationType] AS inverseType
            ON inverseType.TagRelationTypeId=rt.InverseTagRelationTypeId
        WHERE r.TargetTagId=@SourceTagId AND rt.DirectionCode<>''Symmetric''
    )
    SELECT edge.TagRelationId, edge.SourceTagId, edge.TargetTagId, edge.RoleCode,
           edge.Projection, edge.Weight, resolved.NamespaceCode,
           resolved.TagCode AS TargetTagCode, resolved.TagStateId,
           resolved.Label, resolved.Description, stateRow.IsDeprecated
    FROM LogicalEdges AS edge
    INNER JOIN [ATAPUtilities].[PhiloteValidityPeriod] AS relationPeriod
        ON relationPeriod.PhiloteId=edge.TagRelationId
       AND relationPeriod.ValidFromUtc<=@AsOfUtc
       AND (relationPeriod.ValidToUtc IS NULL OR @AsOfUtc<relationPeriod.ValidToUtc)
    CROSS APPLY [ATAPUtilities].[ResolveTagAsOf](edge.TargetTagId,@AsOfUtc) AS resolved
    INNER JOIN [ATAPUtilities].[TagState] AS stateRow ON stateRow.TagStateId=resolved.TagStateId
    WHERE resolved.ResolutionStatusCode=''Resolved''
      AND (NOT EXISTS (SELECT 1 FROM @RoleCodes)
           OR EXISTS (SELECT 1 FROM @RoleCodes AS requested WHERE requested.RoleCode=edge.RoleCode))
    ORDER BY edge.Weight DESC, edge.RoleCode COLLATE Latin1_General_100_BIN2,
             resolved.TagCode COLLATE Latin1_General_100_BIN2,
             CONVERT(binary(16),edge.TargetTagId), CONVERT(binary(16),edge.TagRelationId),
             CASE edge.Projection WHEN N''stored'' THEN 0 WHEN N''symmetric'' THEN 1 ELSE 2 END;
END;';

CREATE TABLE [ATAPUtilities].[TagMatchPatternSyntax]
(
    [TagMatchPatternSyntaxId] uniqueidentifier NOT NULL,
    [PhiloteId] uniqueidentifier NOT NULL,
    [PublisherCode] nvarchar(128) COLLATE Latin1_General_100_BIN2 NOT NULL,
    [TagMatchPatternSyntaxCode] nvarchar(128) COLLATE Latin1_General_100_BIN2 NOT NULL,
    [DisplayName] nvarchar(256) NOT NULL,
    [Description] nvarchar(2048) NULL,
    [Ordinal] int NOT NULL,
    CONSTRAINT [PK_TagMatchPatternSyntax] PRIMARY KEY ([TagMatchPatternSyntaxId]),
    CONSTRAINT [FK_TagMatchPatternSyntax_Philote] FOREIGN KEY ([PhiloteId])
        REFERENCES [ATAPUtilities].[Philote] ([PhiloteId]),
    CONSTRAINT [UQ_TagMatchPatternSyntax_Philote] UNIQUE ([PhiloteId]),
    CONSTRAINT [CK_TagMatchPatternSyntax_PhiloteEqualsId] CHECK ([PhiloteId] = [TagMatchPatternSyntaxId]),
    CONSTRAINT [UQ_TagMatchPatternSyntax_Publisher_Code] UNIQUE ([PublisherCode], [TagMatchPatternSyntaxCode])
);

    CREATE TABLE [ATAPUtilities].[TagAssignmentEntityType]
    (
        [EntityTypeCode] nvarchar(64) COLLATE Latin1_General_100_CI_AS_SC NOT NULL,
        [TargetSchemaName] sysname NOT NULL,
        [TargetTableName] sysname NOT NULL,
        [TargetIdColumnName] sysname NOT NULL,
        [IsClassificationOnly] bit NOT NULL,
        [PrincipalId] uniqueidentifier NOT NULL,
        [SourceReference] nvarchar(512) NOT NULL,
        [OccurredAtUtc] datetime2(7) NOT NULL,
        [RecordedAtUtc] datetime2(7) NOT NULL,
        CONSTRAINT [PK_TagAssignmentEntityType] PRIMARY KEY ([EntityTypeCode]),
        CONSTRAINT [CK_TagAssignmentEntityType_ClassificationOnly]
            CHECK ([IsClassificationOnly] = 1),
        CONSTRAINT [CK_TagAssignmentEntityType_Text]
            CHECK (DATALENGTH([EntityTypeCode]) > 0 AND DATALENGTH([TargetSchemaName]) > 0
                   AND DATALENGTH([TargetTableName]) > 0 AND DATALENGTH([TargetIdColumnName]) > 0
                   AND DATALENGTH([SourceReference]) > 0)
    );
    EXEC sys.sp_executesql N'CREATE TRIGGER [ATAPUtilities].[TR_TagAssignmentEntityType_Immutable]
ON [ATAPUtilities].[TagAssignmentEntityType]
AFTER INSERT, UPDATE, DELETE
AS
BEGIN
    SET NOCOUNT ON;
    IF EXISTS (SELECT 1 FROM deleted)
        THROW 59013, ''TagAssignmentEntityType rows are immutable and cannot be deleted.'', 1;
    IF EXISTS (SELECT 1 FROM inserted WHERE IsClassificationOnly<>1)
        THROW 59014, ''Tag assignment endpoint types are classification-only.'', 1;
END;';

-- A fixed classified target code resolves only to its declared local table and ID column.
-- The reference loader supplies the attributable registry rows. Ace has its own copy.
ALTER TABLE ATAPUtilities.TagAssignmentEntityType WITH CHECK
ADD CONSTRAINT CK_TagAssignmentEntityType_SharedLocator CHECK
(
    EntityTypeCode NOT IN (N'rule', N'instantiation', N'materialization-specification', N'SourceArtifactVersion', N'content-summary-version')
    OR (TargetSchemaName = N'ATAPUtilities' AND (
           (EntityTypeCode = N'rule' AND TargetTableName = N'Rule' AND TargetIdColumnName = N'RuleId')
        OR (EntityTypeCode = N'instantiation' AND TargetTableName = N'Instantiation' AND TargetIdColumnName = N'InstantiationId')
        OR (EntityTypeCode = N'materialization-specification' AND TargetTableName = N'MaterializationSpecification'
            AND TargetIdColumnName = N'MaterializationSpecificationId')
        OR (EntityTypeCode = N'SourceArtifactVersion' AND TargetTableName = N'SourceArtifactVersion'
            AND TargetIdColumnName = N'SourceArtifactVersionId')
        OR (EntityTypeCode = N'content-summary-version' AND TargetTableName = N'ContentSummaryVersion'
            AND TargetIdColumnName = N'ContentSummaryVersionId')
    ))
);

ALTER TABLE ATAPUtilities.TagMatchPatternSyntax WITH CHECK ADD CONSTRAINT CK_TagMatchPatternSyntax_Fields
    CHECK (DATALENGTH(PublisherCode)>0 AND DATALENGTH(TagMatchPatternSyntaxCode)>0 AND Ordinal>=0);



-- A new entity revision receives its own code and Philote. The dictionary position
-- is identified by TagId and Ordinal across revisions.
CREATE TABLE ATAPUtilities.TagMatchPattern
(
    TagMatchPatternId uniqueidentifier NOT NULL CONSTRAINT PK_TagMatchPattern PRIMARY KEY,
    PhiloteId uniqueidentifier NOT NULL CONSTRAINT FK_TagMatchPattern_Philote REFERENCES ATAPUtilities.Philote(PhiloteId),
    TagId uniqueidentifier NOT NULL CONSTRAINT FK_TagMatchPattern_Tag REFERENCES ATAPUtilities.Tag(TagId),
    TagMatchPatternCode nvarchar(128) COLLATE Latin1_General_100_BIN2 NOT NULL,
    Description nvarchar(2048) NULL,
    CreatedAtUtc datetime2(7) NOT NULL,
    RecordedAtUtc datetime2(7) NOT NULL,
    Ordinal int NOT NULL,
    PatternText nvarchar(1024) COLLATE Latin1_General_100_BIN2 NOT NULL,
    TagMatchPatternSyntaxId uniqueidentifier NOT NULL CONSTRAINT FK_TagMatchPattern_Syntax
        REFERENCES ATAPUtilities.TagMatchPatternSyntax(TagMatchPatternSyntaxId),
    IsCaseSensitive bit NOT NULL,
    PatternSourceCode nvarchar(128) COLLATE Latin1_General_100_BIN2 NULL,
    ValidFromUtc datetime2(7) NOT NULL,
    ValidToUtc datetime2(7) NULL,
    CONSTRAINT UQ_TagMatchPattern_Philote UNIQUE (PhiloteId),
    CONSTRAINT UQ_TagMatchPattern_Code UNIQUE (TagId, TagMatchPatternCode),
    CONSTRAINT UQ_TagMatchPattern_Position_From UNIQUE (TagId, Ordinal, ValidFromUtc),
    CONSTRAINT CK_TagMatchPattern_Ordinal CHECK (Ordinal >= 1),
    CONSTRAINT CK_TagMatchPattern_Code CHECK (DATALENGTH(TagMatchPatternCode) > 0),
    CONSTRAINT CK_TagMatchPattern_Validity CHECK (ValidToUtc IS NULL OR ValidFromUtc < ValidToUtc)
);
CREATE UNIQUE INDEX UX_TagMatchPattern_CurrentPosition ON ATAPUtilities.TagMatchPattern(TagId, Ordinal)
    WHERE ValidToUtc IS NULL;

-- A reusable scan definition is the parent of a scan, which may cover multiple repositories.
CREATE TABLE ATAPUtilities.TagScanDefinition
(
    TagScanDefinitionId uniqueidentifier NOT NULL CONSTRAINT PK_TagScanDefinition PRIMARY KEY,
    PhiloteId uniqueidentifier NOT NULL CONSTRAINT FK_TagScanDefinition_Philote REFERENCES ATAPUtilities.Philote(PhiloteId),
    TagScanDefinitionCode nvarchar(128) COLLATE Latin1_General_100_BIN2 NOT NULL,
    DisplayName nvarchar(256) NOT NULL,
    Description nvarchar(2048) NULL,
    CreatedAtUtc datetime2(7) NOT NULL,
    RecordedAtUtc datetime2(7) NOT NULL,
    CONSTRAINT UQ_TagScanDefinition_Philote UNIQUE (PhiloteId),
    CONSTRAINT UQ_TagScanDefinition_Code UNIQUE (TagScanDefinitionCode),
    CONSTRAINT CK_TagScanDefinition_Code CHECK (DATALENGTH(TagScanDefinitionCode) > 0)
);

CREATE TABLE ATAPUtilities.TagScanRun
(
    TagScanRunId uniqueidentifier NOT NULL CONSTRAINT PK_TagScanRun PRIMARY KEY,
    TagScanDefinitionId uniqueidentifier NOT NULL CONSTRAINT FK_TagScanRun_Definition
        REFERENCES ATAPUtilities.TagScanDefinition(TagScanDefinitionId),
    OccurredAtUtc datetime2(7) NOT NULL,
    RecordedAtUtc datetime2(7) NOT NULL,
    [ScannerCode] nvarchar(128) COLLATE Latin1_General_100_BIN2 NOT NULL,
    [ScannerSchemaVersion] nvarchar(32) NOT NULL,
    [IncludeGenerated] bit NOT NULL,
    [MaxFileBytes] bigint NOT NULL,
    [DocumentCount] int NOT NULL,
    [KeywordCount] int NOT NULL,
    [SkippedFileCount] int NOT NULL,
    [OutputSha256] binary(32) NOT NULL,
    CONSTRAINT CK_TagScanRun_Counters CHECK (MaxFileBytes >= 0 AND DocumentCount >= 0 AND KeywordCount >= 0 AND SkippedFileCount >= 0),
    CONSTRAINT CK_TagScanRun_Scanner CHECK (DATALENGTH(ScannerCode)>0 AND DATALENGTH(ScannerSchemaVersion)>0)
);


EXEC sys.sp_executesql N'CREATE TRIGGER ATAPUtilities.TR_TagMatchPattern_History
ON ATAPUtilities.TagMatchPattern
AFTER INSERT, UPDATE, DELETE
AS
BEGIN
    SET NOCOUNT ON;
    IF EXISTS (SELECT TagMatchPatternId FROM deleted EXCEPT SELECT TagMatchPatternId FROM inserted)
        THROW 59300, ''A pattern revision cannot be removed or reidentified.'', 1;
    IF EXISTS
    (
        SELECT 1 FROM inserted AS i
        JOIN deleted AS d ON d.TagMatchPatternId = i.TagMatchPatternId
        WHERE d.ValidToUtc IS NOT NULL OR i.ValidToUtc IS NULL
           OR EXISTS
           (
               SELECT i.PhiloteId, i.TagId, i.Ordinal, i.TagMatchPatternSyntaxId, i.IsCaseSensitive,
                      i.CreatedAtUtc, i.RecordedAtUtc, i.ValidFromUtc,
                      CONVERT(varbinary(256), i.TagMatchPatternCode), DATALENGTH(i.TagMatchPatternCode),
                      CONVERT(varbinary(2048), i.PatternText), DATALENGTH(i.PatternText),
                      CONVERT(varbinary(256), i.PatternSourceCode), DATALENGTH(i.PatternSourceCode),
                      CONVERT(varbinary(4096), i.Description), DATALENGTH(i.Description)
               EXCEPT
               SELECT d.PhiloteId, d.TagId, d.Ordinal, d.TagMatchPatternSyntaxId, d.IsCaseSensitive,
                      d.CreatedAtUtc, d.RecordedAtUtc, d.ValidFromUtc,
                      CONVERT(varbinary(256), d.TagMatchPatternCode), DATALENGTH(d.TagMatchPatternCode),
                      CONVERT(varbinary(2048), d.PatternText), DATALENGTH(d.PatternText),
                      CONVERT(varbinary(256), d.PatternSourceCode), DATALENGTH(d.PatternSourceCode),
                      CONVERT(varbinary(4096), d.Description), DATALENGTH(d.Description)
           )
    )
        THROW 59301, ''Close the open revision and insert the replacement in the same transaction.'', 1;
    IF EXISTS
    (
        SELECT 1 FROM inserted AS i
        WHERE NOT EXISTS (SELECT 1 FROM ATAPUtilities.PhiloteValidityPeriod AS period WITH (HOLDLOCK)
                          WHERE period.PhiloteId = i.PhiloteId)
    )
        THROW 59302, ''Register the pattern Philote and validity period first.'', 1;
    IF EXISTS
    (
        SELECT 1 FROM inserted AS i
        JOIN ATAPUtilities.TagMatchPattern AS other WITH (UPDLOCK, HOLDLOCK, INDEX(UQ_TagMatchPattern_Position_From))
          ON other.TagId = i.TagId AND other.Ordinal = i.Ordinal
         AND other.TagMatchPatternId <> i.TagMatchPatternId
         AND (i.ValidToUtc IS NULL OR other.ValidFromUtc < i.ValidToUtc)
         AND (other.ValidToUtc IS NULL OR i.ValidFromUtc < other.ValidToUtc)
    )
        THROW 59303, ''Pattern revisions overlap at this position.'', 1;
END;';

EXEC sys.sp_executesql N'CREATE TRIGGER ATAPUtilities.TR_TagScanDefinition_Identity
ON ATAPUtilities.TagScanDefinition
AFTER INSERT, UPDATE
AS
BEGIN
    SET NOCOUNT ON;
    IF EXISTS (SELECT TagScanDefinitionId, PhiloteId FROM deleted
               EXCEPT SELECT TagScanDefinitionId, PhiloteId FROM inserted)
        THROW 59304, ''A scan definition retains its identity.'', 1;
    IF EXISTS (SELECT 1 FROM inserted AS i
               WHERE NOT EXISTS (SELECT 1 FROM ATAPUtilities.PhiloteValidityPeriod AS period WITH (HOLDLOCK)
                                 WHERE period.PhiloteId = i.PhiloteId))
        THROW 59305, ''Register the scan definition Philote and validity period first.'', 1;
END;';


EXEC sys.sp_executesql N'CREATE TYPE ATAPUtilities.TagPatternPositionChange AS TABLE
(
    Ordinal int NOT NULL PRIMARY KEY CHECK (Ordinal >= 1),
    ExpectedPatternId uniqueidentifier NULL,
    NewPatternId uniqueidentifier NULL,
    NewPhiloteId uniqueidentifier NULL,
    NewPatternCode nvarchar(128) NULL,
    PatternText nvarchar(1024) NULL,
    TagMatchPatternSyntaxId uniqueidentifier NULL,
    IsCaseSensitive bit NULL,
    PatternSourceCode nvarchar(128) NULL,
    Description nvarchar(2048) NULL
);';

EXEC sys.sp_executesql N'CREATE PROCEDURE ATAPUtilities.ReplaceTagPatternPositions
    @TagId uniqueidentifier,
    @EffectiveAtUtc datetime2(7),
    @RecordedAtUtc datetime2(7),
    @Changes ATAPUtilities.TagPatternPositionChange READONLY
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;
    IF @TagId IS NULL OR @EffectiveAtUtc IS NULL OR @RecordedAtUtc IS NULL OR NOT EXISTS (SELECT 1 FROM @Changes)
        THROW 59306, ''A tag, effective and recorded times, and at least one position are required.'', 1;
    IF EXISTS (
        SELECT 1 FROM @Changes AS c
        WHERE (c.NewPatternId IS NULL AND
               (c.ExpectedPatternId IS NULL OR c.NewPhiloteId IS NOT NULL OR c.NewPatternCode IS NOT NULL OR
                c.PatternText IS NOT NULL OR c.TagMatchPatternSyntaxId IS NOT NULL OR c.IsCaseSensitive IS NOT NULL OR
                c.PatternSourceCode IS NOT NULL OR c.Description IS NOT NULL))
           OR (c.NewPatternId IS NOT NULL AND
               (c.NewPhiloteId IS NULL OR c.NewPatternCode IS NULL OR c.PatternText IS NULL OR
                c.TagMatchPatternSyntaxId IS NULL OR c.IsCaseSensitive IS NULL))
    )
        THROW 59307, ''Each position must specify a complete replacement or remove an expected current revision.'', 1;
    BEGIN TRY
        BEGIN TRANSACTION;
        -- Read and hold the current position before closing it. A competing edit
        -- either observes the new revision or fails without replacing someone else''s work.
        IF EXISTS (
            SELECT 1 FROM @Changes AS c
            LEFT JOIN ATAPUtilities.TagMatchPattern AS p WITH (UPDLOCK, HOLDLOCK, INDEX(UQ_TagMatchPattern_Position_From))
              ON p.TagId = @TagId AND p.Ordinal = c.Ordinal AND p.ValidToUtc IS NULL
            WHERE EXISTS (SELECT c.ExpectedPatternId EXCEPT SELECT p.TagMatchPatternId)
               OR @EffectiveAtUtc <= p.ValidFromUtc
        )
            THROW 59308, ''Current pattern revision or proposed change time does not match.'', 1;
        UPDATE p SET ValidToUtc = @EffectiveAtUtc
        FROM ATAPUtilities.TagMatchPattern AS p
        JOIN @Changes AS c ON c.ExpectedPatternId = p.TagMatchPatternId
        WHERE p.TagId = @TagId AND p.ValidToUtc IS NULL;
        INSERT ATAPUtilities.TagMatchPattern
            (TagMatchPatternId, PhiloteId, TagId, TagMatchPatternCode, Description, CreatedAtUtc, RecordedAtUtc,
             Ordinal, PatternText, TagMatchPatternSyntaxId, IsCaseSensitive, PatternSourceCode, ValidFromUtc, ValidToUtc)
        SELECT NewPatternId, NewPhiloteId, @TagId, NewPatternCode, Description, @RecordedAtUtc, @RecordedAtUtc,
               Ordinal, PatternText, TagMatchPatternSyntaxId, IsCaseSensitive, PatternSourceCode, @EffectiveAtUtc, NULL
        FROM @Changes WHERE NewPatternId IS NOT NULL;
        COMMIT TRANSACTION;
    END TRY
    BEGIN CATCH
        IF XACT_STATE() <> 0 ROLLBACK TRANSACTION;
        THROW;
    END CATCH;
END;';


CREATE TABLE [ATAPUtilities].[TagScanSkippedFile]
(
    [TagScanSkippedFileId] uniqueidentifier NOT NULL,
    [TagScanRunId] uniqueidentifier NOT NULL,
    [RepositoryId] uniqueidentifier NOT NULL,
    [RepoRelativePath] nvarchar(1024) COLLATE Latin1_General_100_BIN2 NOT NULL,
    [SkipReason] nvarchar(256) NOT NULL,
    [OccurredAtUtc] datetime2(7) NOT NULL,
    [RecordedAtUtc] datetime2(7) NOT NULL,
    CONSTRAINT [PK_TagScanSkippedFile] PRIMARY KEY ([TagScanSkippedFileId]),
    CONSTRAINT [FK_TagScanSkippedFile_TagScanRun] FOREIGN KEY ([TagScanRunId])
        REFERENCES [ATAPUtilities].[TagScanRun] ([TagScanRunId])
);
-- The checked RepositoryId FK is installed at the end of V00040 (V6 section 9.3).

EXEC sys.sp_executesql N'CREATE TRIGGER [ATAPUtilities].[TR_TagScanRun_AppendOnly]
ON [ATAPUtilities].[TagScanRun]
AFTER UPDATE, DELETE
AS
BEGIN
    SET NOCOUNT ON;
    IF EXISTS (SELECT 1 FROM deleted)
        THROW 50000, ''A recorded tag scan run is immutable.'', 1;
END;';

EXEC sys.sp_executesql N'CREATE TRIGGER [ATAPUtilities].[TR_TagScanSkippedFile_AppendOnly]
ON [ATAPUtilities].[TagScanSkippedFile]
AFTER UPDATE, DELETE
AS
BEGIN
    SET NOCOUNT ON;
    IF EXISTS (SELECT 1 FROM deleted)
        THROW 50000, ''A recorded skipped file is immutable.'', 1;
END;';

    CREATE TABLE [ATAPUtilities].[TagAssignment]
    (
        [TagAssignmentId] uniqueidentifier NOT NULL,
        [TagId] uniqueidentifier NOT NULL,
        [EntityTypeCode] nvarchar(64) COLLATE Latin1_General_100_CI_AS_SC NOT NULL,
        [EntityId] uniqueidentifier NOT NULL,
        [ValidFromUtc] datetime2(7) NOT NULL,
        [ValidToUtc] datetime2(7) NULL,
        [IsClassificationOnly] bit NOT NULL CONSTRAINT [DF_TagAssignment_ClassificationOnly] DEFAULT (1),
        [PrincipalId] uniqueidentifier NOT NULL,
        [SourceReference] nvarchar(512) NOT NULL,
        [OccurredAtUtc] datetime2(7) NOT NULL,
        [RecordedAtUtc] datetime2(7) NOT NULL,
        [HitCount] int NULL,
        [SectionCount] int NULL,
        [TagScanRunId] uniqueidentifier NULL,
        CONSTRAINT [FK_TagAssignment_TagScanRun]
            FOREIGN KEY ([TagScanRunId]) REFERENCES [ATAPUtilities].[TagScanRun] ([TagScanRunId]),
        CONSTRAINT [CK_TagAssignment_ScanEvidence]
            CHECK (([TagScanRunId] IS NULL AND [HitCount] IS NULL AND [SectionCount] IS NULL)
                OR ([TagScanRunId] IS NOT NULL AND [HitCount] IS NOT NULL AND [HitCount] >= 1
                    AND [EntityTypeCode] = N'SourceArtifactVersion')),
        CONSTRAINT [PK_TagAssignment] PRIMARY KEY ([TagAssignmentId]),
        CONSTRAINT [FK_TagAssignment_Tag]
            FOREIGN KEY ([TagId]) REFERENCES [ATAPUtilities].[Tag] ([TagId])
            ON DELETE NO ACTION ON UPDATE NO ACTION,
        CONSTRAINT [FK_TagAssignment_EntityType]
            FOREIGN KEY ([EntityTypeCode]) REFERENCES [ATAPUtilities].[TagAssignmentEntityType] ([EntityTypeCode])
            ON DELETE NO ACTION ON UPDATE NO ACTION,
        CONSTRAINT [UQ_TagAssignment_Identity]
            UNIQUE ([TagId], [EntityTypeCode], [EntityId], [ValidFromUtc]),
        CONSTRAINT [CK_TagAssignment_NonEmpty]
            CHECK ([ValidToUtc] IS NULL OR [ValidFromUtc] < [ValidToUtc]),
        CONSTRAINT [CK_TagAssignment_ClassificationOnly]
            CHECK ([IsClassificationOnly] = 1),
        CONSTRAINT [CK_TagAssignment_SourceReference]
            CHECK (DATALENGTH([SourceReference]) > 0)
    );

    CREATE UNIQUE INDEX [UX_TagAssignment_Current]
        ON [ATAPUtilities].[TagAssignment] ([TagId], [EntityTypeCode], [EntityId])
        WHERE [ValidToUtc] IS NULL;
    CREATE INDEX [IX_TagAssignment_Entity_AsOf]
        ON [ATAPUtilities].[TagAssignment]
            ([EntityTypeCode], [EntityId], [ValidFromUtc], [ValidToUtc], [TagId]);

CREATE TABLE [ATAPUtilities].[TagAssignmentSection]
(
    [TagAssignmentSectionId] uniqueidentifier NOT NULL,
    [TagAssignmentId] uniqueidentifier NOT NULL,
    [Ordinal] int NOT NULL,
    [HeadingText] nvarchar(512) NOT NULL,
    [LineNumber] int NOT NULL,
    [HitCount] int NOT NULL,
    CONSTRAINT [PK_TagAssignmentSection] PRIMARY KEY ([TagAssignmentSectionId]),
    CONSTRAINT [UQ_TagAssignmentSection_Assignment_Ordinal] UNIQUE ([TagAssignmentId], [Ordinal]),
    CONSTRAINT [FK_TagAssignmentSection_TagAssignment] FOREIGN KEY ([TagAssignmentId])
        REFERENCES [ATAPUtilities].[TagAssignment] ([TagAssignmentId]),
    CONSTRAINT [CK_TagAssignmentSection_LineNumber] CHECK ([LineNumber] >= 1),
    CONSTRAINT [CK_TagAssignmentSection_HitCount] CHECK ([HitCount] >= 1)
);


ALTER TABLE ATAPUtilities.TagAssignment WITH CHECK ADD CONSTRAINT CK_TagAssignment_SectionCount CHECK (SectionCount IS NULL OR SectionCount >= 0);

EXEC sys.sp_executesql N'CREATE TRIGGER ATAPUtilities.TR_TagAssignmentSection_ScanEvidence
ON ATAPUtilities.TagAssignmentSection
AFTER INSERT, UPDATE
AS
BEGIN
    SET NOCOUNT ON;
    IF EXISTS (SELECT 1 FROM inserted AS i
               JOIN ATAPUtilities.TagAssignment AS a ON a.TagAssignmentId = i.TagAssignmentId
               WHERE a.TagScanRunId IS NULL)
        THROW 59310, ''A section observation requires a scan assignment.'', 1;
END;';


-- Version tables are deliberately resolved by this private procedure at V00040.
-- The shared trigger calls it only for those target types; absent tables refuse writes.
EXEC sys.sp_executesql N'CREATE TYPE ATAPUtilities.TagVersionTargetInput AS TABLE
(
    EntityTypeCode nvarchar(64) COLLATE Latin1_General_100_CI_AS_SC NOT NULL,
    EntityId uniqueidentifier NOT NULL,
    PRIMARY KEY (EntityTypeCode, EntityId)
);';
EXEC sys.sp_executesql N'CREATE PROCEDURE ATAPUtilities.CheckTagVersionTargets
    @Targets ATAPUtilities.TagVersionTargetInput READONLY
AS
BEGIN
    SET NOCOUNT ON;
    IF EXISTS (SELECT 1 FROM @Targets WHERE EntityTypeCode NOT IN (N''SourceArtifactVersion'', N''content-summary-version''))
        THROW 59023, ''Invalid tag assignment version target.'', 1;
    IF EXISTS (SELECT 1 FROM @Targets WHERE EntityTypeCode = N''SourceArtifactVersion'')
    BEGIN
        IF EXISTS (
            SELECT 1 FROM @Targets AS t
            WHERE t.EntityTypeCode = N''SourceArtifactVersion''
              AND NOT EXISTS (SELECT 1 FROM ATAPUtilities.SourceArtifactVersion AS v WITH (HOLDLOCK)
                              WHERE v.SourceArtifactVersionId = t.EntityId)
        )
            THROW 59023, ''Tag assignment target does not exist in the registered shared scope.'', 1;
    END;
    IF EXISTS (SELECT 1 FROM @Targets WHERE EntityTypeCode = N''content-summary-version'')
    BEGIN
        IF EXISTS (
            SELECT 1 FROM @Targets AS t
            WHERE t.EntityTypeCode = N''content-summary-version''
              AND NOT EXISTS (SELECT 1 FROM ATAPUtilities.ContentSummaryVersion AS v WITH (HOLDLOCK)
                              WHERE v.ContentSummaryVersionId = t.EntityId)
        )
            THROW 59023, ''Tag assignment target does not exist in the registered shared scope.'', 1;
    END;
END;';


-- Assembly component after the new specification, output Instantiation and TagAssignment tables exist.
EXEC sys.sp_executesql N'CREATE TRIGGER [ATAPUtilities].[TR_TagAssignment_HistoryAndTarget]
ON [ATAPUtilities].[TagAssignment]
AFTER INSERT, UPDATE, DELETE
AS
BEGIN
    SET NOCOUNT ON;
    IF EXISTS (SELECT TagAssignmentId FROM deleted EXCEPT SELECT TagAssignmentId FROM inserted)
        THROW 59020, ''TagAssignment history cannot be deleted.'', 1;
    IF EXISTS
    (
        SELECT 1 FROM inserted AS i INNER JOIN deleted AS d ON d.TagAssignmentId=i.TagAssignmentId
        WHERE i.TagId<>d.TagId OR i.EntityTypeCode<>d.EntityTypeCode OR i.EntityId<>d.EntityId
           OR i.ValidFromUtc<>d.ValidFromUtc OR i.IsClassificationOnly<>d.IsClassificationOnly
           OR i.PrincipalId<>d.PrincipalId OR i.SourceReference<>d.SourceReference
           OR i.OccurredAtUtc<>d.OccurredAtUtc OR i.RecordedAtUtc<>d.RecordedAtUtc
           OR EXISTS (SELECT i.TagScanRunId, i.HitCount, i.SectionCount
                      EXCEPT SELECT d.TagScanRunId, d.HitCount, d.SectionCount)
           OR d.ValidToUtc IS NOT NULL OR i.ValidToUtc IS NULL
    )
        THROW 59021, ''TagAssignment is append/close-only.'', 1;
    IF EXISTS (SELECT 1 FROM inserted WHERE IsClassificationOnly<>1)
        THROW 59022, ''Tags classify and never authorize.'', 1;
    IF EXISTS
    (
        SELECT 1 FROM inserted AS i
        WHERE (i.EntityTypeCode=N''rule'' AND
               NOT EXISTS (SELECT 1 FROM [ATAPUtilities].[Rule] WHERE RuleId=i.EntityId))
           OR (i.EntityTypeCode=N''instantiation'' AND
               NOT EXISTS (SELECT 1 FROM [ATAPUtilities].[Instantiation] WHERE InstantiationId=i.EntityId))
           OR (i.EntityTypeCode=N''materialization-specification'' AND
               NOT EXISTS (SELECT 1 FROM [ATAPUtilities].[MaterializationSpecification]
                           WHERE MaterializationSpecificationId=i.EntityId))
           OR i.EntityTypeCode NOT IN (N''rule'', N''instantiation'', N''materialization-specification'', N''SourceArtifactVersion'', N''content-summary-version'')
    )
        THROW 59023, ''Tag assignment target does not exist in its allow-listed entity type.'', 1;
    IF EXISTS (SELECT 1 FROM inserted WHERE EntityTypeCode IN (N''SourceArtifactVersion'', N''content-summary-version''))
    BEGIN
        DECLARE @VersionTargets ATAPUtilities.TagVersionTargetInput;
        INSERT @VersionTargets (EntityTypeCode, EntityId)
        SELECT DISTINCT EntityTypeCode, EntityId FROM inserted
        WHERE EntityTypeCode IN (N''SourceArtifactVersion'', N''content-summary-version'');
        EXEC ATAPUtilities.CheckTagVersionTargets @Targets = @VersionTargets;
    END;
    IF EXISTS
    (
        SELECT 1 FROM inserted AS i
        INNER JOIN [ATAPUtilities].[Tag] AS t ON t.TagId=i.TagId
        WHERE NOT EXISTS
        (
            SELECT 1 FROM [ATAPUtilities].[TagNamespaceSteward] AS steward WITH (HOLDLOCK)
            WHERE steward.TagNamespaceId=t.TagNamespaceId AND steward.PrincipalId=i.PrincipalId
              AND steward.ValidFromUtc<=i.OccurredAtUtc
              AND (steward.ValidToUtc IS NULL OR i.OccurredAtUtc<steward.ValidToUtc)
        )
          OR NOT EXISTS
        (
            SELECT 1 FROM [ATAPUtilities].[ResolveTagAsOf](i.TagId, i.ValidFromUtc)
            WHERE ResolutionStatusCode=''Resolved''
        )
    )
        THROW 59024, ''Assignment requires an effective Tag and active namespace steward.'', 1;
    IF EXISTS
    (
        SELECT 1 FROM inserted AS i
        INNER JOIN [ATAPUtilities].[TagAssignment] AS other WITH (UPDLOCK, HOLDLOCK)
            ON other.TagId=i.TagId AND other.EntityTypeCode=i.EntityTypeCode
           AND other.EntityId=i.EntityId AND other.TagAssignmentId<>i.TagAssignmentId
           AND i.ValidFromUtc<COALESCE(other.ValidToUtc, CONVERT(datetime2(7),''9999-12-31T23:59:59.9999999''))
           AND other.ValidFromUtc<COALESCE(i.ValidToUtc, CONVERT(datetime2(7),''9999-12-31T23:59:59.9999999''))
    )
        THROW 59025, ''Tag assignment intervals for one target cannot overlap.'', 1;
END;';

EXEC sys.sp_executesql N'CREATE PROCEDURE [ATAPUtilities].[CreateTagAssignment]
    @TagAssignmentId uniqueidentifier,
    @TagId uniqueidentifier,
    @EntityTypeCode nvarchar(64),
    @EntityId uniqueidentifier,
    @ValidFromUtc datetime2(7),
    @ValidToUtc datetime2(7)=NULL,
    @PrincipalId uniqueidentifier,
    @SourceReference nvarchar(512),
    @OccurredAtUtc datetime2(7),
    @RecordedAtUtc datetime2(7)
AS
BEGIN
    SET NOCOUNT ON; SET XACT_ABORT ON;
    IF @TagAssignmentId IS NULL OR @TagId IS NULL OR NULLIF(@EntityTypeCode,N'''') IS NULL
       OR @EntityId IS NULL OR @ValidFromUtc IS NULL OR @PrincipalId IS NULL
       OR NULLIF(@SourceReference,N'''') IS NULL OR @OccurredAtUtc IS NULL OR @RecordedAtUtc IS NULL
        THROW 59032, ''All Tag assignment identity, target, time, actor, and source parameters are required.'', 1;
    INSERT INTO [ATAPUtilities].[TagAssignment]
        ([TagAssignmentId],[TagId],[EntityTypeCode],[EntityId],[ValidFromUtc],[ValidToUtc],
         [IsClassificationOnly],[PrincipalId],[SourceReference],[OccurredAtUtc],[RecordedAtUtc])
    VALUES (@TagAssignmentId,@TagId,@EntityTypeCode,@EntityId,@ValidFromUtc,@ValidToUtc,
            1,@PrincipalId,@SourceReference,@OccurredAtUtc,@RecordedAtUtc);
    SELECT * FROM [ATAPUtilities].[TagAssignment] WHERE TagAssignmentId=@TagAssignmentId;
END;';


    EXEC sys.sp_executesql N'CREATE PROCEDURE [ATAPUtilities].[QueryTagAssignmentsAsOf]
    @EntityTypeCode nvarchar(64),
    @EntityId uniqueidentifier,
    @AsOfUtc datetime2(7)
AS
BEGIN
    SET NOCOUNT ON;
    IF NULLIF(@EntityTypeCode,N'''') IS NULL OR @EntityId IS NULL OR @AsOfUtc IS NULL
        THROW 59035, ''EntityTypeCode, EntityId, and AsOfUtc are required.'', 1;
    SELECT a.TagAssignmentId, a.EntityTypeCode, a.EntityId, a.TagId,
           resolved.NamespaceCode, resolved.TagCode, resolved.TagStateId,
           resolved.Label, resolved.Description, s.IsDeprecated,
           a.PrincipalId, a.SourceReference, a.OccurredAtUtc, a.RecordedAtUtc,
           a.IsClassificationOnly
    FROM [ATAPUtilities].[TagAssignment] AS a
    CROSS APPLY [ATAPUtilities].[ResolveTagAsOf](a.TagId,@AsOfUtc) AS resolved
    INNER JOIN [ATAPUtilities].[TagState] AS s ON s.TagStateId=resolved.TagStateId
    WHERE a.EntityTypeCode=@EntityTypeCode AND a.EntityId=@EntityId
      AND a.ValidFromUtc<=@AsOfUtc AND (a.ValidToUtc IS NULL OR @AsOfUtc<a.ValidToUtc)
      AND resolved.ResolutionStatusCode=''Resolved''
    ORDER BY resolved.NamespaceCode COLLATE Latin1_General_100_BIN2,
             resolved.TagCode COLLATE Latin1_General_100_BIN2,
             CONVERT(binary(16),a.TagId);
END;';

-- V00040 adds the checked repository FK to TagScanSkippedFile after creating Repository.
-- V00120 creates schema-local Ace counterparts. V00140 supplies the two cross-schema
-- as-of document queries and grants after the owner predicates are available.
COMMIT TRANSACTION;
END TRY
BEGIN CATCH
IF XACT_STATE() <> 0 ROLLBACK TRANSACTION;
THROW;
END CATCH;
