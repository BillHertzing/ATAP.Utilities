/*
  V00046 - V6 product identity, effective state, protected catalog seed and Commander lookup.
  Product rows are loaded from an approved catalog input after organization and creator provisioning.
  This migration installs shared reference values and preserves the approved coordinator identities.
*/
SET NOCOUNT ON;
SET XACT_ABORT ON;

CREATE TABLE [ATAPUtilities].[SoftwareProductKind]
(
    [SoftwareProductKindId] uniqueidentifier NOT NULL PRIMARY KEY,
    [KindCode] varchar(16) COLLATE Latin1_General_100_BIN2 NOT NULL UNIQUE
);
INSERT [ATAPUtilities].[SoftwareProductKind] ([SoftwareProductKindId], [KindCode]) VALUES
    ('ae57a8e4-c627-4311-9a01-5392999daf4c', 'Application'),
    ('5a025635-31c8-4bca-8a40-e04e5e131361', 'Library'),
    ('2dd75fa3-9a01-4ac6-b578-4b70b3c03519', 'Configuration'),
    ('f047812c-b528-4e22-9c21-1fa49b6219cb', 'Infrastructure'),
    ('cad52e56-a6c6-4b5d-9060-a41037baa5ea', 'BoltOn');

CREATE TABLE [ATAPUtilities].[SoftwareProductStatus]
(
    [StatusCode] varchar(16) COLLATE Latin1_General_100_BIN2 NOT NULL PRIMARY KEY
);
INSERT [ATAPUtilities].[SoftwareProductStatus] ([StatusCode]) VALUES ('Planned'), ('Active'), ('Retired');

CREATE TABLE [Ace].[SoftwareProductPublisher]
(
    [PublisherId] uniqueidentifier NOT NULL PRIMARY KEY,
    [PublisherCode] varchar(98) COLLATE Latin1_General_100_BIN2 NOT NULL UNIQUE,
    [OrganizationId] uniqueidentifier NOT NULL REFERENCES [Ace].[Organization] ([OrganizationId]),
    CONSTRAINT [CK_Ace_SoftwareProductPublisher_Id] CHECK ([PublisherId] <> '00000000-0000-0000-0000-000000000000'),
    CONSTRAINT [CK_Ace_SoftwareProductPublisher_Code] CHECK (
        LEN([PublisherCode]) > 0 AND DATALENGTH([PublisherCode]) = LEN([PublisherCode])
        AND [PublisherCode] NOT LIKE '%[^-0-9a-z]%'
        AND LEFT([PublisherCode], 1) <> '-' AND RIGHT([PublisherCode], 1) <> '-'
        AND CHARINDEX('--', [PublisherCode]) = 0)
);

CREATE TABLE [Ace].[SoftwareProduct]
(
    [SoftwareProductId] uniqueidentifier NOT NULL PRIMARY KEY REFERENCES [ATAPUtilities].[Philote] ([PhiloteId]),
    [ProductCode] varchar(100) COLLATE Latin1_General_100_BIN2 NOT NULL UNIQUE,
    [DisplayName] nvarchar(256) NOT NULL,
    [Description] nvarchar(2048) NULL,
    [SoftwareProductKindId] uniqueidentifier NOT NULL REFERENCES [ATAPUtilities].[SoftwareProductKind] ([SoftwareProductKindId]),
    [ExtendsSoftwareProductId] uniqueidentifier NULL REFERENCES [Ace].[SoftwareProduct] ([SoftwareProductId]),
    [PublisherId] uniqueidentifier NOT NULL REFERENCES [Ace].[SoftwareProductPublisher] ([PublisherId]),
    [OwnerUserId] uniqueidentifier NULL REFERENCES [Ace].[User] ([UserId]),
    [OwnerOrganizationId] uniqueidentifier NULL REFERENCES [Ace].[Organization] ([OrganizationId]),
    [IntendedOwnerOrganizationId] uniqueidentifier NULL REFERENCES [Ace].[Organization] ([OrganizationId]),
    [CreatedByUserId] uniqueidentifier NOT NULL REFERENCES [Ace].[User] ([UserId]),
    CONSTRAINT [CK_Ace_SoftwareProduct_Id] CHECK ([SoftwareProductId] <> '00000000-0000-0000-0000-000000000000'),
    CONSTRAINT [CK_Ace_SoftwareProduct_Name] CHECK (LEN([DisplayName]) > 0),
    CONSTRAINT [CK_Ace_SoftwareProduct_Owner] CHECK (
        ([OwnerUserId] IS NOT NULL AND [OwnerOrganizationId] IS NULL)
        OR ([OwnerUserId] IS NULL AND [OwnerOrganizationId] IS NOT NULL)),
    CONSTRAINT [CK_Ace_SoftwareProduct_Parent] CHECK (
        ([SoftwareProductKindId] = 'cad52e56-a6c6-4b5d-9060-a41037baa5ea'
            AND [ExtendsSoftwareProductId] IS NOT NULL AND [ExtendsSoftwareProductId] <> [SoftwareProductId])
        OR ([SoftwareProductKindId] <> 'cad52e56-a6c6-4b5d-9060-a41037baa5ea' AND [ExtendsSoftwareProductId] IS NULL)),
    CONSTRAINT [CK_Ace_SoftwareProduct_Code] CHECK (
        LEN([ProductCode]) BETWEEN 3 AND 100 AND DATALENGTH([ProductCode]) = LEN([ProductCode])
        AND [ProductCode] NOT LIKE '%[^-.0-9a-z]%' AND CHARINDEX('.', [ProductCode]) > 0
        AND LEFT([ProductCode], 1) NOT IN ('.', '-') AND RIGHT([ProductCode], 1) NOT IN ('.', '-')
        AND CHARINDEX('..', [ProductCode]) = 0 AND CHARINDEX('--', [ProductCode]) = 0
        AND CHARINDEX('.-', [ProductCode]) = 0 AND CHARINDEX('-.', [ProductCode]) = 0),
    CONSTRAINT [CK_Ace_SoftwareProduct_CoordinatorCommunications] CHECK (
        ([ProductCode] = 'atap-consulting.coordinator-communications' AND [SoftwareProductId] = '3dfbff4a-e472-4b83-bb7f-fd64e3b71ca8'
            AND [SoftwareProductKindId] = 'cad52e56-a6c6-4b5d-9060-a41037baa5ea')
        OR ([ProductCode] <> 'atap-consulting.coordinator-communications' AND [SoftwareProductId] <> '3dfbff4a-e472-4b83-bb7f-fd64e3b71ca8')),
    CONSTRAINT [CK_Ace_SoftwareProduct_CoordinatorOrchestrator] CHECK (
        ([ProductCode] = 'atap-consulting.coordinator-orchestrator' AND [SoftwareProductId] = 'f8706e39-837d-4e6f-9502-d9e09d837dfa'
            AND [SoftwareProductKindId] = 'cad52e56-a6c6-4b5d-9060-a41037baa5ea')
        OR ([ProductCode] <> 'atap-consulting.coordinator-orchestrator' AND [SoftwareProductId] <> 'f8706e39-837d-4e6f-9502-d9e09d837dfa'))
);

CREATE TABLE [Ace].[SoftwareProductState]
(
    [SoftwareProductId] uniqueidentifier NOT NULL REFERENCES [Ace].[SoftwareProduct] ([SoftwareProductId]),
    [EffectiveAtUtc] datetime2(7) NOT NULL,
    [StatusCode] varchar(16) COLLATE Latin1_General_100_BIN2 NOT NULL REFERENCES [ATAPUtilities].[SoftwareProductStatus] ([StatusCode]),
    [RecordedAtUtc] datetime2(7) NOT NULL CONSTRAINT [DF_Ace_SoftwareProductState_RecordedAt] DEFAULT SYSUTCDATETIME(),
    [RecordedByUserId] uniqueidentifier NOT NULL REFERENCES [Ace].[User] ([UserId]),
    CONSTRAINT [CK_Ace_SoftwareProductState_Code] CHECK (DATALENGTH([StatusCode]) = LEN([StatusCode])),
    CONSTRAINT [PK_Ace_SoftwareProductState] PRIMARY KEY ([SoftwareProductId], [EffectiveAtUtc])
);

CREATE TABLE [Ace].[SoftwareProductCatalogSeed]
(
    [SeedRevision] nvarchar(128) COLLATE Latin1_General_100_BIN2 NOT NULL PRIMARY KEY,
    [SourceReference] nvarchar(512) NOT NULL,
    [SourceSha256] binary(32) NOT NULL,
    [InputSha256] binary(32) NOT NULL,
    [RecordedAtUtc] datetime2(7) NOT NULL CONSTRAINT [DF_Ace_SoftwareProductCatalogSeed_RecordedAt] DEFAULT SYSUTCDATETIME(),
    [RecordedByUserId] uniqueidentifier NOT NULL REFERENCES [Ace].[User] ([UserId])
);
GO

CREATE TRIGGER [Ace].[TR_SoftwareProductPublisher_Identity]
ON [Ace].[SoftwareProductPublisher] AFTER UPDATE, DELETE
AS
BEGIN
    SET NOCOUNT ON;
    IF EXISTS (
        SELECT [PublisherId], [PublisherCode], [OrganizationId] FROM deleted
        EXCEPT SELECT [PublisherId], [PublisherCode], [OrganizationId] FROM inserted
    )
        THROW 63700, N'Publisher registrations are permanent.', 1;
END;
GO

CREATE TRIGGER [Ace].[TR_SoftwareProduct_Identity]
ON [Ace].[SoftwareProduct] AFTER INSERT, UPDATE, DELETE
AS
BEGIN
    SET NOCOUNT ON;
    IF EXISTS (
        SELECT [SoftwareProductId], [ProductCode], [SoftwareProductKindId], [ExtendsSoftwareProductId], [CreatedByUserId] FROM deleted
        EXCEPT
        SELECT [SoftwareProductId], [ProductCode], [SoftwareProductKindId], [ExtendsSoftwareProductId], [CreatedByUserId] FROM inserted
    )
        THROW 63701, N'The product identity, kind, parent and creator are permanent.', 1;

    DECLARE @Cycle bit = 0;
    ;WITH ParentChain AS
    (
        SELECT [ExtendsSoftwareProductId] AS [NextId],
               CAST('|' + CONVERT(char(36), [SoftwareProductId]) + '|' AS varchar(max)) AS [Visited],
               CAST(0 AS bit) AS [HasCycle]
        FROM inserted WHERE [ExtendsSoftwareProductId] IS NOT NULL
        UNION ALL
        SELECT p.[ExtendsSoftwareProductId],
               c.[Visited] + CONVERT(char(36), p.[SoftwareProductId]) + '|',
               CAST(CASE WHEN CHARINDEX('|' + CONVERT(char(36), p.[SoftwareProductId]) + '|', c.[Visited]) > 0
                         THEN 1 ELSE 0 END AS bit)
        FROM ParentChain AS c
        JOIN [Ace].[SoftwareProduct] AS p ON p.[SoftwareProductId] = c.[NextId]
        WHERE c.[HasCycle] = 0
    )
    SELECT TOP (1) @Cycle = 1 FROM ParentChain WHERE [HasCycle] = 1 OPTION (MAXRECURSION 0);
    IF @Cycle = 1
        THROW 63702, N'A product parent relationship would create a cycle.', 1;
END;
GO

CREATE TRIGGER [Ace].[TR_SoftwareProductState_AppendOnly]
ON [Ace].[SoftwareProductState] AFTER UPDATE, DELETE
AS
BEGIN
    IF EXISTS (SELECT 1 FROM deleted)
        THROW 63703, N'Product state is append-only.', 1;
END;
GO

CREATE TYPE [Ace].[SoftwareProductPublisherSeedInput] AS TABLE
(
    [PublisherId] uniqueidentifier NOT NULL PRIMARY KEY,
    [PublisherCode] varchar(98) COLLATE Latin1_General_100_BIN2 NOT NULL UNIQUE,
    [OrganizationId] uniqueidentifier NOT NULL
);
GO

CREATE TYPE [Ace].[SoftwareProductSeedInput] AS TABLE
(
    [SoftwareProductId] uniqueidentifier NOT NULL PRIMARY KEY,
    [ProductCode] varchar(100) COLLATE Latin1_General_100_BIN2 NOT NULL UNIQUE,
    [DisplayName] nvarchar(256) NOT NULL,
    [Description] nvarchar(2048) NULL,
    [KindCode] varchar(16) COLLATE Latin1_General_100_BIN2 NOT NULL,
    [ExtendsSoftwareProductId] uniqueidentifier NULL,
    [PublisherId] uniqueidentifier NOT NULL,
    [OwnerUserId] uniqueidentifier NULL,
    [OwnerOrganizationId] uniqueidentifier NULL,
    [IntendedOwnerOrganizationId] uniqueidentifier NULL,
    [PhiloteValidityPeriodId] uniqueidentifier NOT NULL UNIQUE,
    [StatusCode] varchar(16) COLLATE Latin1_General_100_BIN2 NOT NULL
);
GO

/* The administrator supplies approved IDs and input provenance. A revision is an additive batch.
   A replay of the identical typed input leaves product state and receipt timestamps intact. */
CREATE PROCEDURE [Ace].[SeedSoftwareProductCatalog]
    @SeedRevision nvarchar(4000),
    @SourceReference nvarchar(4000),
    @SourceSha256 varbinary(8000),
    @CreatedByUserId uniqueidentifier,
    @EffectiveAtUtc datetime2(7),
    @Publishers [Ace].[SoftwareProductPublisherSeedInput] READONLY,
    @Products [Ace].[SoftwareProductSeedInput] READONLY
AS
BEGIN
    SET NOCOUNT ON;

    IF ISNULL(IS_MEMBER('db_owner'), 0) <> 1
        THROW 63704, N'Only a database owner may load an approved product catalog seed.', 1;
    IF @@TRANCOUNT <> 0
        THROW 63705, N'Catalog seed requires its own transaction.', 1;
    SET XACT_ABORT ON;

    IF @SeedRevision IS NULL OR LEN(@SeedRevision) = 0 OR DATALENGTH(@SeedRevision) > 256
       OR DATALENGTH(@SeedRevision) <> DATALENGTH(LTRIM(RTRIM(@SeedRevision)))
       OR @SourceReference IS NULL OR LEN(@SourceReference) = 0 OR DATALENGTH(@SourceReference) > 1024
       OR @SourceSha256 IS NULL OR DATALENGTH(@SourceSha256) <> 32 OR @CreatedByUserId IS NULL
       OR @EffectiveAtUtc IS NULL OR NOT EXISTS (SELECT 1 FROM @Products)
        THROW 63706, N'Provide a seed revision, source, SHA-256, creator, effective time and at least one product.', 1;

    DECLARE @Inputs nvarchar(max) = (
        SELECT @SourceReference AS [SourceReference], @CreatedByUserId AS [CreatedByUserId], @EffectiveAtUtc AS [EffectiveAtUtc],
               JSON_QUERY((SELECT * FROM @Publishers ORDER BY [PublisherId] FOR JSON PATH, INCLUDE_NULL_VALUES)) AS [Publishers],
               JSON_QUERY((SELECT * FROM @Products ORDER BY [SoftwareProductId] FOR JSON PATH, INCLUDE_NULL_VALUES)) AS [Products]
        FOR JSON PATH, WITHOUT_ARRAY_WRAPPER
    );
    DECLARE @InputSha256 binary(32) = HASHBYTES('SHA2_256', @Inputs);

    BEGIN TRY
        BEGIN TRANSACTION;
        DECLARE @LockResult int;
        EXEC @LockResult = sys.sp_getapplock @Resource = N'Ace.SoftwareProductCatalogSeed',
            @LockMode = 'Exclusive', @LockOwner = 'Transaction', @LockTimeout = 10000;
        IF @LockResult < 0
            THROW 63707, N'Could not acquire the product catalog seed lock.', 1;

        IF EXISTS (SELECT 1 FROM [Ace].[SoftwareProductCatalogSeed] WHERE [SeedRevision] = @SeedRevision)
        BEGIN
            IF NOT EXISTS (
                SELECT 1 FROM [Ace].[SoftwareProductCatalogSeed]
                WHERE [SeedRevision] = @SeedRevision AND [SourceSha256] = @SourceSha256 AND [InputSha256] = @InputSha256
            )
                THROW 63708, N'The catalog seed revision already identifies different input.', 1;
            COMMIT TRANSACTION;
            RETURN;
        END;

        IF NOT EXISTS (
            SELECT 1 FROM [Ace].[UserState]
            WHERE [UserId] = @CreatedByUserId AND [StatusCode] = 'Active'
                  AND [ValidFromUtc] <= @EffectiveAtUtc AND ([ValidToUtc] IS NULL OR [ValidToUtc] > @EffectiveAtUtc)
        )
            THROW 63709, N'The approved seed creator requires an active Ace account at the effective time.', 1;

        IF EXISTS (
            SELECT 1 FROM @Publishers AS seed
            JOIN [Ace].[SoftwareProductPublisher] AS p
              ON p.[PublisherId] = seed.[PublisherId] OR p.[PublisherCode] = seed.[PublisherCode]
            WHERE p.[PublisherId] <> seed.[PublisherId] OR p.[PublisherCode] <> seed.[PublisherCode]
                  OR p.[OrganizationId] <> seed.[OrganizationId]
        )
            THROW 63710, N'An existing publisher ID, code or organization conflicts with the catalog seed.', 1;

        IF EXISTS (
            SELECT 1 FROM @Products AS seed
            JOIN [Ace].[SoftwareProduct] AS p
              ON p.[SoftwareProductId] = seed.[SoftwareProductId] OR p.[ProductCode] = seed.[ProductCode]
        )
            THROW 63711, N'An additive seed cannot reuse a registered product ID or code.', 1;

        IF EXISTS (
            SELECT 1 FROM @Products AS seed
            LEFT JOIN [ATAPUtilities].[SoftwareProductKind] AS kind ON kind.[KindCode] = seed.[KindCode]
            WHERE kind.[SoftwareProductKindId] IS NULL OR DATALENGTH(seed.[KindCode]) <> LEN(seed.[KindCode])
                  OR seed.[PhiloteValidityPeriodId] = '00000000-0000-0000-0000-000000000000'
        )
            THROW 63712, N'The seed contains an unknown product kind or an empty validity-period ID.', 1;

        INSERT [Ace].[SoftwareProductPublisher] ([PublisherId], [PublisherCode], [OrganizationId])
        SELECT seed.[PublisherId], seed.[PublisherCode], seed.[OrganizationId] FROM @Publishers AS seed
        WHERE NOT EXISTS (SELECT 1 FROM [Ace].[SoftwareProductPublisher] AS p WHERE p.[PublisherId] = seed.[PublisherId]);

        IF EXISTS (
            SELECT 1 FROM @Products AS seed
            LEFT JOIN [Ace].[SoftwareProductPublisher] AS p ON p.[PublisherId] = seed.[PublisherId]
            WHERE p.[PublisherId] IS NULL
               OR LEFT(seed.[ProductCode], LEN(p.[PublisherCode]) + 1) <> p.[PublisherCode] + '.'
        )
            THROW 63713, N'Each new product code must use its registered publisher namespace.', 1;

        INSERT [ATAPUtilities].[Philote] ([PhiloteId])
        SELECT seed.[SoftwareProductId] FROM @Products AS seed
        WHERE NOT EXISTS (SELECT 1 FROM [ATAPUtilities].[Philote] AS p WITH (UPDLOCK, HOLDLOCK)
                          WHERE p.[PhiloteId] = seed.[SoftwareProductId]);

        INSERT [ATAPUtilities].[PhiloteValidityPeriod] ([PhiloteValidityPeriodId], [PhiloteId], [ValidFromUtc])
        SELECT seed.[PhiloteValidityPeriodId], seed.[SoftwareProductId], @EffectiveAtUtc
        FROM @Products AS seed
        WHERE NOT EXISTS (
            SELECT 1 FROM [ATAPUtilities].[PhiloteValidityPeriod] AS period WITH (UPDLOCK, HOLDLOCK)
            WHERE period.[PhiloteValidityPeriodId] = seed.[PhiloteValidityPeriodId]
            AND period.[PhiloteId] = seed.[SoftwareProductId] AND period.[ValidFromUtc] = @EffectiveAtUtc
            AND period.[ValidToUtc] IS NULL
        );

        INSERT [Ace].[SoftwareProduct] ([SoftwareProductId], [ProductCode], [DisplayName], [Description],
            [SoftwareProductKindId], [ExtendsSoftwareProductId], [PublisherId], [OwnerUserId], [OwnerOrganizationId],
            [IntendedOwnerOrganizationId], [CreatedByUserId])
        SELECT seed.[SoftwareProductId], seed.[ProductCode], seed.[DisplayName], seed.[Description],
               kind.[SoftwareProductKindId], seed.[ExtendsSoftwareProductId], seed.[PublisherId], seed.[OwnerUserId],
               seed.[OwnerOrganizationId], seed.[IntendedOwnerOrganizationId], @CreatedByUserId
        FROM @Products AS seed
        JOIN [ATAPUtilities].[SoftwareProductKind] AS kind ON kind.[KindCode] = seed.[KindCode];

        INSERT [Ace].[SoftwareProductState] ([SoftwareProductId], [EffectiveAtUtc], [StatusCode], [RecordedByUserId])
        SELECT [SoftwareProductId], @EffectiveAtUtc, [StatusCode], @CreatedByUserId FROM @Products;

        INSERT [Ace].[SoftwareProductCatalogSeed] ([SeedRevision], [SourceReference], [SourceSha256],
            [InputSha256], [RecordedByUserId])
        VALUES (@SeedRevision, @SourceReference, @SourceSha256, @InputSha256, @CreatedByUserId);
        COMMIT TRANSACTION;
    END TRY
    BEGIN CATCH
        IF @@TRANCOUNT > 0 ROLLBACK TRANSACTION;
        THROW;
    END CATCH;
END;
GO

CREATE PROCEDURE [Ace].[ReadSoftwareProduct]
    @SoftwareProductId uniqueidentifier = NULL,
    @ProductCode nvarchar(4000) = NULL,
    @AsOfUtc datetime2(7) = NULL
AS
BEGIN
    SET NOCOUNT ON;
    IF (@SoftwareProductId IS NULL AND @ProductCode IS NULL)
       OR @SoftwareProductId = '00000000-0000-0000-0000-000000000000'
       OR (@ProductCode IS NOT NULL AND (
           LEN(@ProductCode) NOT BETWEEN 3 AND 100 OR DATALENGTH(@ProductCode) <> 2 * LEN(@ProductCode)
           OR @ProductCode COLLATE Latin1_General_100_BIN2 LIKE N'%[^-.0-9a-z]%' OR CHARINDEX(N'.', @ProductCode) = 0
           OR LEFT(@ProductCode, 1) IN (N'.', N'-') OR RIGHT(@ProductCode, 1) IN (N'.', N'-')
           OR CHARINDEX(N'..', @ProductCode) > 0 OR CHARINDEX(N'--', @ProductCode) > 0
           OR CHARINDEX(N'.-', @ProductCode) > 0 OR CHARINDEX(N'-.', @ProductCode) > 0))
        THROW 63714, N'Provide a valid product GUID, canonical product code, or both.', 1;

    DECLARE @Code varchar(100) = CONVERT(varchar(100), @ProductCode);
    DECLARE @EffectiveAt datetime2(7) = ISNULL(@AsOfUtc, SYSUTCDATETIME());

    SELECT p.[SoftwareProductId], p.[ProductCode], p.[DisplayName], p.[Description], kind.[KindCode],
           p.[ExtendsSoftwareProductId], parent.[ProductCode] AS [ParentProductCode],
           publisher.[PublisherId], publisher.[PublisherCode], org.[DisplayName] AS [PublisherDisplayName],
           state.[StatusCode], state.[EffectiveAtUtc]
    FROM [Ace].[SoftwareProduct] AS p
    JOIN [ATAPUtilities].[SoftwareProductKind] AS kind ON kind.[SoftwareProductKindId] = p.[SoftwareProductKindId]
    JOIN [Ace].[SoftwareProductPublisher] AS publisher ON publisher.[PublisherId] = p.[PublisherId]
    JOIN [Ace].[Organization] AS org ON org.[OrganizationId] = publisher.[OrganizationId]
    LEFT JOIN [Ace].[SoftwareProduct] AS parent ON parent.[SoftwareProductId] = p.[ExtendsSoftwareProductId]
    CROSS APPLY (
        SELECT TOP (1) history.[StatusCode], history.[EffectiveAtUtc]
        FROM [Ace].[SoftwareProductState] AS history
        WHERE history.[SoftwareProductId] = p.[SoftwareProductId] AND history.[EffectiveAtUtc] <= @EffectiveAt
        ORDER BY history.[EffectiveAtUtc] DESC
    ) AS state
    WHERE (@SoftwareProductId IS NULL OR p.[SoftwareProductId] = @SoftwareProductId)
        AND (@Code IS NULL OR p.[ProductCode] = @Code COLLATE Latin1_General_100_BIN2);
END;
GO

GRANT EXECUTE ON OBJECT::[Ace].[ReadSoftwareProduct] TO [AceCommander];
