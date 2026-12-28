/*
  V00047 - Product identity custody and permanent issuance.
  The registry records the authority to reserve a product identity before an operational
  product row exists. Product state and release admission remain in their own contracts.
*/
SET NOCOUNT ON;
SET XACT_ABORT ON;

CREATE TABLE [Ace].[SoftwareProductCatalogCustodian]
(
    [CustodianId] uniqueidentifier NOT NULL PRIMARY KEY,
    [PublisherCode] varchar(98) COLLATE Latin1_General_100_BIN2 NOT NULL,
    [Designation] nvarchar(256) NOT NULL,
    [EffectiveAtUtc] datetime2(7) NOT NULL,
    [AuthorityReference] nvarchar(512) NOT NULL,
    [AppointmentSha256] binary(32) NOT NULL,
    CONSTRAINT [UQ_Ace_ProductCatalogCustodian_Publisher] UNIQUE ([CustodianId], [PublisherCode]),
    CONSTRAINT [CK_Ace_ProductCatalogCustodian_Identity] CHECK (
        [CustodianId] <> '00000000-0000-0000-0000-000000000000'
        AND LEN([PublisherCode]) > 0 AND DATALENGTH([PublisherCode]) = LEN([PublisherCode])
        AND [PublisherCode] NOT LIKE '%[^-0-9a-z]%'
        AND LEFT([PublisherCode], 1) <> '-' AND RIGHT([PublisherCode], 1) <> '-'
        AND CHARINDEX('--', [PublisherCode]) = 0
        AND LEN([Designation]) > 0 AND LEN([AuthorityReference]) > 0)
);

CREATE TABLE [Ace].[SoftwareProductIdentityIssuance]
(
    [ProductCode] varchar(100) COLLATE Latin1_General_100_BIN2 NOT NULL PRIMARY KEY,
    [SoftwareProductId] uniqueidentifier NOT NULL UNIQUE,
    [PublisherCode] varchar(98) COLLATE Latin1_General_100_BIN2 NOT NULL,
    [PublisherId] uniqueidentifier NOT NULL,
    [CustodianId] uniqueidentifier NOT NULL,
    [IssuedAtUtc] datetime2(7) NOT NULL,
    [SourceRevision] nvarchar(128) COLLATE Latin1_General_100_BIN2 NOT NULL UNIQUE,
    [SourceSha256] binary(32) NOT NULL,
    CONSTRAINT [FK_Ace_ProductIdentityIssuance_Custodian] FOREIGN KEY ([CustodianId], [PublisherCode])
        REFERENCES [Ace].[SoftwareProductCatalogCustodian] ([CustodianId], [PublisherCode]),
    CONSTRAINT [CK_Ace_ProductIdentityIssuance_Identity] CHECK (
        [SoftwareProductId] <> '00000000-0000-0000-0000-000000000000'
        AND [PublisherId] <> '00000000-0000-0000-0000-000000000000'
        AND LEN([SourceRevision]) > 0 AND DATALENGTH([SourceRevision]) = 2 * LEN([SourceRevision])
        AND LEN([ProductCode]) BETWEEN 3 AND 100 AND DATALENGTH([ProductCode]) = LEN([ProductCode])
        AND [ProductCode] NOT LIKE '%[^-.0-9a-z]%'
        AND LEFT([ProductCode], LEN([PublisherCode]) + 1) = [PublisherCode] + '.'
        AND RIGHT([ProductCode], 1) NOT IN ('.', '-')
        AND CHARINDEX('..', [ProductCode]) = 0 AND CHARINDEX('--', [ProductCode]) = 0
        AND CHARINDEX('.-', [ProductCode]) = 0 AND CHARINDEX('-.', [ProductCode]) = 0)
);
GO

CREATE TRIGGER [Ace].[TR_ProductCatalogCustodian_AppendOnly]
ON [Ace].[SoftwareProductCatalogCustodian] AFTER UPDATE, DELETE
AS
BEGIN
    IF EXISTS (SELECT 1 FROM deleted)
        THROW 63730, N'Catalog custodian appointments are append-only.', 1;
END;
GO

CREATE TRIGGER [Ace].[TR_ProductIdentityIssuance_Integrity]
ON [Ace].[SoftwareProductIdentityIssuance] AFTER INSERT, UPDATE, DELETE
AS
BEGIN
    SET NOCOUNT ON;

    IF EXISTS (SELECT 1 FROM deleted)
        THROW 63731, N'Published product identity issuance is append-only.', 1;

    IF EXISTS (
        SELECT 1 FROM inserted AS issued
        JOIN [Ace].[SoftwareProductCatalogCustodian] AS custodian ON custodian.[CustodianId] = issued.[CustodianId]
        WHERE issued.[IssuedAtUtc] < custodian.[EffectiveAtUtc]
    )
        THROW 63732, N'Product issuance predates the custodian appointment.', 1;

    IF EXISTS (
        SELECT 1 FROM inserted AS issued
        JOIN [Ace].[SoftwareProduct] AS product WITH (UPDLOCK, HOLDLOCK)
          ON product.[ProductCode] = issued.[ProductCode] OR product.[SoftwareProductId] = issued.[SoftwareProductId]
        WHERE product.[ProductCode] <> issued.[ProductCode] OR product.[SoftwareProductId] <> issued.[SoftwareProductId]
           OR product.[PublisherId] <> issued.[PublisherId]
    )
        THROW 63733, N'Issued identity conflicts with a registered product or publisher.', 1;
END;
GO

CREATE TRIGGER [Ace].[TR_SoftwareProduct_IssuedIdentity]
ON [Ace].[SoftwareProduct] AFTER INSERT
AS
BEGIN
    SET NOCOUNT ON;

    IF EXISTS (
        SELECT 1 FROM inserted AS product
        JOIN [Ace].[SoftwareProductIdentityIssuance] AS issued WITH (UPDLOCK, HOLDLOCK)
          ON issued.[ProductCode] = product.[ProductCode] OR issued.[SoftwareProductId] = product.[SoftwareProductId]
        WHERE issued.[ProductCode] <> product.[ProductCode] OR issued.[SoftwareProductId] <> product.[SoftwareProductId]
           OR issued.[PublisherId] <> product.[PublisherId]
    )
        THROW 63734, N'Catalog seed conflicts with an issued product or publisher identity.', 1;
END;
GO

CREATE PROCEDURE [Ace].[RecordSoftwareProductIdentityIssuance]
    @ProductCode varchar(8000), @SoftwareProductId uniqueidentifier,
    @PublisherCode varchar(8000), @PublisherId uniqueidentifier,
    @CustodianId uniqueidentifier, @IssuedAtUtc datetime2(7),
    @SourceRevision nvarchar(4000), @SourceSha256 varbinary(8000)
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;

    IF ISNULL(IS_MEMBER('db_owner'), 0) <> 1
        THROW 63735, N'Only a database owner may record an approved catalog issuance.', 1;
    IF @@TRANCOUNT <> 0
        THROW 63736, N'Catalog issuance requires its own transaction.', 1;
    IF @ProductCode IS NULL OR DATALENGTH(@ProductCode) NOT BETWEEN 3 AND 100
       OR @PublisherCode IS NULL OR DATALENGTH(@PublisherCode) NOT BETWEEN 1 AND 98
       OR @SoftwareProductId IS NULL OR @PublisherId IS NULL OR @CustodianId IS NULL OR @IssuedAtUtc IS NULL
       OR @SourceRevision IS NULL OR DATALENGTH(@SourceRevision) NOT BETWEEN 2 AND 256
       OR @SourceSha256 IS NULL OR DATALENGTH(@SourceSha256) <> 32
       OR DATALENGTH(@ProductCode) <> LEN(@ProductCode) OR DATALENGTH(@PublisherCode) <> LEN(@PublisherCode)
       OR DATALENGTH(@SourceRevision) <> 2 * LEN(@SourceRevision)
        THROW 63737, N'Provide the exact product, publisher, custody and source evidence.', 1;

    BEGIN TRY
        BEGIN TRANSACTION;
        DECLARE @LockResult int;
        EXEC @LockResult = sys.sp_getapplock @Resource = N'Ace.SoftwareProductCatalogSeed',
            @LockMode = 'Exclusive', @LockOwner = 'Transaction', @LockTimeout = 10000;
        IF @LockResult < 0
            THROW 63738, N'Could not acquire the product catalog seed and issuance lock.', 1;

        IF NOT EXISTS (
            SELECT 1 FROM [Ace].[SoftwareProductIdentityIssuance]
            WHERE [ProductCode] = @ProductCode AND [SoftwareProductId] = @SoftwareProductId
                  AND [PublisherCode] = @PublisherCode AND [PublisherId] = @PublisherId
                  AND [CustodianId] = @CustodianId AND [IssuedAtUtc] = @IssuedAtUtc
                  AND [SourceRevision] = @SourceRevision AND [SourceSha256] = @SourceSha256
        )
        BEGIN
            IF EXISTS (
                SELECT 1 FROM [Ace].[SoftwareProductIdentityIssuance]
                WHERE [ProductCode] = @ProductCode OR [SoftwareProductId] = @SoftwareProductId
                   OR [SourceRevision] = @SourceRevision
            )
                THROW 63739, N'Product code, GUID or issuance revision already has different evidence.', 1;

            INSERT [Ace].[SoftwareProductIdentityIssuance] ([ProductCode], [SoftwareProductId], [PublisherCode],
                [PublisherId], [CustodianId], [IssuedAtUtc], [SourceRevision], [SourceSha256])
            VALUES (@ProductCode, @SoftwareProductId, @PublisherCode, @PublisherId,
                @CustodianId, @IssuedAtUtc, @SourceRevision, @SourceSha256);
        END;

        COMMIT TRANSACTION;
    END TRY
    BEGIN CATCH
        IF @@TRANCOUNT > 0 ROLLBACK TRANSACTION;
        THROW;
    END CATCH;
END;
GO

/* Initial, public catalog identity and custody metadata. Tenant rows are loaded through the approved seed. */
INSERT [Ace].[SoftwareProductCatalogCustodian] ([CustodianId], [PublisherCode], [Designation],
    [EffectiveAtUtc], [AuthorityReference], [AppointmentSha256])
VALUES ('e66fb9f5-a6ff-432f-9717-b239199e47e0', 'atap-foundation', N'V6 Product Catalog Design and Implementation',
    '2026-12-09T03:43:37.1636167', N'First-issuance designation in Create V6 product catalog design',
    0xAB758DD6DD21D9E15DDF84E623BC9DE01E5FCFDBDDEB7BE9B68621BF8FA7743B);

INSERT [Ace].[SoftwareProductIdentityIssuance] ([ProductCode], [SoftwareProductId], [PublisherCode],
    [PublisherId], [CustodianId], [IssuedAtUtc], [SourceRevision], [SourceSha256])
VALUES ('atap-foundation.ai-proxy', '78c470a2-663a-45a9-848a-2fc8ffaa9038',
    'atap-foundation', 'f7f65556-8c02-4969-aee0-71c7f417f12f', 'e66fb9f5-a6ff-432f-9717-b239199e47e0',
    '2026-12-09T03:43:37.1636167', N'foundation-ai-proxy-issuance-1',
    0x27262CB88CEFA40678857A6E94E51ACEAF7367CB7FC38E880505492FB025BAC3);
