/*
  V00048 - Release and sidecar registry (ATAPUtilities.Database 0.1.41; Bill, A35).
  Installer-Upgrader-Design.md draft 8, sections 2 and 11.1: every release route records the component release it
  published and the sidecar that pins it. AceCommander reads these rows; the Installer never calls AceCommander (D27,
  D45). Sidecars are unauthenticated in this phase (D1), so nothing here is a trust anchor: the rows are a record.
  Forward migration after ATAPUtilities.Database 0.1.40 (V00046, V00047 unchanged).
*/
SET NOCOUNT ON;
SET XACT_ABORT ON;

CREATE TABLE [Ace].[SoftwareProductRelease]
(
    [SoftwareProductReleaseId] uniqueidentifier NOT NULL PRIMARY KEY DEFAULT NEWSEQUENTIALID(),
    [ProductCode] varchar(100) COLLATE Latin1_General_100_BIN2 NOT NULL
        REFERENCES [Ace].[SoftwareProduct] ([ProductCode]),
    [ReleaseVersion] varchar(32) COLLATE Latin1_General_100_BIN2 NOT NULL,
    [FeedPackage] varchar(128) COLLATE Latin1_General_100_BIN2 NOT NULL,
    [PackageSha256] binary(32) NOT NULL,
    [PackageSizeBytes] bigint NOT NULL,
    [ManifestSha256] binary(32) NOT NULL,
    [ManifestSchemaVersion] int NOT NULL,
    [FileCount] int NOT NULL,
    [FileListSha256] binary(32) NOT NULL,
    [BuildProductVersion] varchar(128) COLLATE Latin1_General_100_BIN2 NOT NULL,
    [PublisherLeafSha256] binary(32) NOT NULL,
    [PublisherRootSha256] binary(32) NOT NULL,
    [RecordedAtUtc] datetime2(7) NOT NULL DEFAULT SYSUTCDATETIME(),
    [RecordedBy] sysname NOT NULL DEFAULT ORIGINAL_LOGIN(),
    CONSTRAINT [UQ_Ace_SoftwareProductRelease_Version] UNIQUE ([ProductCode], [ReleaseVersion]),
    CONSTRAINT [CK_Ace_SoftwareProductRelease_Shape] CHECK (
        [ReleaseVersion] LIKE '0.1.[0-9]%' AND [ReleaseVersion] NOT LIKE '0.1.%[^0-9]%'
        AND ([ReleaseVersion] = '0.1.0' OR [ReleaseVersion] NOT LIKE '0.1.0%')
        AND LEN([FeedPackage]) > 0 AND [FeedPackage] NOT LIKE '%[^-.0-9A-Za-z_]%'
        AND [PackageSizeBytes] > 0 AND [ManifestSchemaVersion] BETWEEN 1 AND 3 AND [FileCount] > 0
        AND LEN([BuildProductVersion]) > 0)
);

CREATE TABLE [Ace].[ReleaseSidecar]
(
    [ReleaseSidecarId] uniqueidentifier NOT NULL PRIMARY KEY DEFAULT NEWSEQUENTIALID(),
    [Kind] varchar(16) COLLATE Latin1_General_100_BIN2 NOT NULL,
    -- The publisher code for Core and BoltOns sidecars; 'tiers' for the tier sidecar.
    [SidecarKey] varchar(98) COLLATE Latin1_General_100_BIN2 NOT NULL,
    [SidecarVersion] varchar(32) COLLATE Latin1_General_100_BIN2 NOT NULL,
    [SidecarSha256] binary(32) NOT NULL UNIQUE,
    [GeneratedUtc] datetime2(0) NOT NULL,
    [InstallerMinimum] varchar(32) COLLATE Latin1_General_100_BIN2 NOT NULL,
    [InstallerBelowExclusive] varchar(32) COLLATE Latin1_General_100_BIN2 NOT NULL,
    [RecordedAtUtc] datetime2(7) NOT NULL DEFAULT SYSUTCDATETIME(),
    [RecordedBy] sysname NOT NULL DEFAULT ORIGINAL_LOGIN(),
    CONSTRAINT [UQ_Ace_ReleaseSidecar_Version] UNIQUE ([SidecarKey], [SidecarVersion]),
    CONSTRAINT [CK_Ace_ReleaseSidecar_Kind] CHECK (
        ([Kind] = 'Tiers' AND [SidecarKey] = 'tiers')
        OR ([Kind] IN ('Core', 'BoltOns') AND [SidecarKey] IN ('atap-foundation', 'atap-consulting')))
);

CREATE TABLE [Ace].[ReleaseSidecarComponent]
(
    [ReleaseSidecarId] uniqueidentifier NOT NULL REFERENCES [Ace].[ReleaseSidecar] ([ReleaseSidecarId]),
    [SoftwareProductReleaseId] uniqueidentifier NOT NULL
        REFERENCES [Ace].[SoftwareProductRelease] ([SoftwareProductReleaseId]),
    CONSTRAINT [PK_Ace_ReleaseSidecarComponent] PRIMARY KEY ([ReleaseSidecarId], [SoftwareProductReleaseId])
);

-- The V6 copy of a publisher sidecar's sources: one base URL per V6 tier level, effective-dated (Bill, question 4:
-- keyed by level).
CREATE TABLE [Ace].[SoftwareProductPublisherSource]
(
    [PublisherId] uniqueidentifier NOT NULL REFERENCES [Ace].[SoftwareProductPublisher] ([PublisherId]),
    [Level] varchar(16) COLLATE Latin1_General_100_BIN2 NOT NULL,
    [EffectiveAtUtc] datetime2(7) NOT NULL,
    [BaseUrl] nvarchar(400) COLLATE Latin1_General_100_BIN2 NOT NULL,
    CONSTRAINT [PK_Ace_SoftwareProductPublisherSource] PRIMARY KEY ([PublisherId], [Level], [EffectiveAtUtc]),
    CONSTRAINT [CK_Ace_SoftwareProductPublisherSource_Shape] CHECK (
        [Level] IN ('Experimental', 'Development', 'Integration', 'QA', 'Production')
        AND [BaseUrl] LIKE 'https://_%' AND RIGHT([BaseUrl], 1) <> '/')
);
GO

CREATE TRIGGER [Ace].[TR_ReleaseRegistry_AppendOnly_Release] ON [Ace].[SoftwareProductRelease] AFTER UPDATE, DELETE
AS BEGIN IF EXISTS (SELECT 1 FROM deleted) THROW 63740, N'Recorded releases are append-only.', 1; END;
GO
CREATE TRIGGER [Ace].[TR_ReleaseRegistry_AppendOnly_Sidecar] ON [Ace].[ReleaseSidecar] AFTER UPDATE, DELETE
AS BEGIN IF EXISTS (SELECT 1 FROM deleted) THROW 63741, N'Recorded sidecars are append-only.', 1; END;
GO
CREATE TRIGGER [Ace].[TR_ReleaseRegistry_AppendOnly_Component] ON [Ace].[ReleaseSidecarComponent] AFTER UPDATE, DELETE
AS BEGIN IF EXISTS (SELECT 1 FROM deleted) THROW 63742, N'Recorded sidecar components are append-only.', 1; END;
GO
CREATE TRIGGER [Ace].[TR_ReleaseRegistry_AppendOnly_Source] ON [Ace].[SoftwareProductPublisherSource] AFTER UPDATE, DELETE
AS BEGIN IF EXISTS (SELECT 1 FROM deleted) THROW 63743, N'Publisher sources are effective-dated and append-only.', 1; END;
GO

CREATE PROCEDURE [Ace].[RecordSoftwareProductRelease]
    @ProductCode varchar(8000), @ReleaseVersion varchar(8000), @FeedPackage varchar(8000),
    @PackageSha256 varbinary(8000), @PackageSizeBytes bigint, @ManifestSha256 varbinary(8000),
    @ManifestSchemaVersion int, @FileCount int, @FileListSha256 varbinary(8000), @BuildProductVersion varchar(8000),
    @PublisherLeafSha256 varbinary(8000), @PublisherRootSha256 varbinary(8000)
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;
    IF DATALENGTH(@PackageSha256) <> 32 OR DATALENGTH(@ManifestSha256) <> 32 OR DATALENGTH(@FileListSha256) <> 32
       OR DATALENGTH(@PublisherLeafSha256) <> 32 OR DATALENGTH(@PublisherRootSha256) <> 32
       OR DATALENGTH(@ProductCode) NOT BETWEEN 3 AND 100 OR DATALENGTH(@ReleaseVersion) NOT BETWEEN 5 AND 32
       OR DATALENGTH(@FeedPackage) NOT BETWEEN 1 AND 128 OR DATALENGTH(@BuildProductVersion) NOT BETWEEN 1 AND 128
        THROW 63744, N'Provide the exact release identity and digests.', 1;

    BEGIN TRY
        BEGIN TRANSACTION;
        -- Re-recording identical evidence is a no-op; different evidence for the same version is refused.
        IF NOT EXISTS (
            SELECT 1 FROM [Ace].[SoftwareProductRelease] WITH (UPDLOCK, HOLDLOCK)
            WHERE [ProductCode] = @ProductCode AND [ReleaseVersion] = @ReleaseVersion AND [FeedPackage] = @FeedPackage
              AND [PackageSha256] = @PackageSha256 AND [PackageSizeBytes] = @PackageSizeBytes
              AND [ManifestSha256] = @ManifestSha256 AND [ManifestSchemaVersion] = @ManifestSchemaVersion
              AND [FileCount] = @FileCount AND [FileListSha256] = @FileListSha256
              AND [BuildProductVersion] = @BuildProductVersion
              AND [PublisherLeafSha256] = @PublisherLeafSha256 AND [PublisherRootSha256] = @PublisherRootSha256)
        BEGIN
            IF EXISTS (SELECT 1 FROM [Ace].[SoftwareProductRelease] WITH (UPDLOCK, HOLDLOCK)
                       WHERE [ProductCode] = @ProductCode AND [ReleaseVersion] = @ReleaseVersion)
                THROW 63745, N'This product version is already recorded with different evidence.', 1;
            INSERT [Ace].[SoftwareProductRelease] ([ProductCode], [ReleaseVersion], [FeedPackage], [PackageSha256],
                [PackageSizeBytes], [ManifestSha256], [ManifestSchemaVersion], [FileCount], [FileListSha256],
                [BuildProductVersion], [PublisherLeafSha256], [PublisherRootSha256])
            VALUES (@ProductCode, @ReleaseVersion, @FeedPackage, @PackageSha256, @PackageSizeBytes, @ManifestSha256,
                @ManifestSchemaVersion, @FileCount, @FileListSha256, @BuildProductVersion, @PublisherLeafSha256,
                @PublisherRootSha256);
        END;
        COMMIT TRANSACTION;
    END TRY
    BEGIN CATCH
        IF @@TRANCOUNT > 0 ROLLBACK TRANSACTION;
        THROW;
    END CATCH;
END;
GO

/*
  Records one sidecar and the releases it pins. @Components is a JSON array of {"productCode","version"}; every
  release must already be recorded. A new sidecar version for a key must be higher than every recorded one (§2.5).
*/
CREATE PROCEDURE [Ace].[RecordReleaseSidecar]
    @Kind varchar(16), @SidecarKey varchar(98), @SidecarVersion varchar(32), @SidecarSha256 varbinary(8000),
    @GeneratedUtc datetime2(0), @InstallerMinimum varchar(32), @InstallerBelowExclusive varchar(32),
    @Components nvarchar(max)
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;
    IF DATALENGTH(@SidecarSha256) <> 32 OR @GeneratedUtc IS NULL OR ISJSON(@Components) <> 1
       OR @SidecarVersion NOT LIKE '0.1.[0-9]%' OR @SidecarVersion LIKE '0.1.%[^0-9]%'
        THROW 63746, N'Provide the exact sidecar identity, digest and component list.', 1;

    DECLARE @Pinned TABLE ([SoftwareProductReleaseId] uniqueidentifier NULL, [ProductCode] varchar(100), [ReleaseVersion] varchar(32));
    INSERT @Pinned ([SoftwareProductReleaseId], [ProductCode], [ReleaseVersion])
    SELECT r.[SoftwareProductReleaseId], j.[productCode], j.[version]
    FROM OPENJSON(@Components) WITH ([productCode] varchar(100) '$.productCode', [version] varchar(32) '$.version') AS j
    LEFT JOIN [Ace].[SoftwareProductRelease] AS r ON r.[ProductCode] = j.[productCode] AND r.[ReleaseVersion] = j.[version];
    IF (@Kind = 'Tiers' AND EXISTS (SELECT 1 FROM @Pinned))
       OR (@Kind <> 'Tiers' AND NOT EXISTS (SELECT 1 FROM @Pinned))
       OR EXISTS (SELECT 1 FROM @Pinned WHERE [SoftwareProductReleaseId] IS NULL)
        THROW 63747, N'Every pinned component must be a recorded release; a tier sidecar pins none.', 1;

    BEGIN TRY
        BEGIN TRANSACTION;
        DECLARE @Existing uniqueidentifier = (SELECT [ReleaseSidecarId] FROM [Ace].[ReleaseSidecar] WITH (UPDLOCK, HOLDLOCK)
                                              WHERE [SidecarSha256] = @SidecarSha256);
        IF @Existing IS NULL
        BEGIN
            IF EXISTS (SELECT 1 FROM [Ace].[ReleaseSidecar] WITH (UPDLOCK, HOLDLOCK)
                       WHERE [SidecarKey] = @SidecarKey
                         AND CAST(PARSENAME([SidecarVersion], 1) AS int) >= CAST(PARSENAME(@SidecarVersion, 1) AS int))
                THROW 63748, N'A sidecar version must be higher than every recorded version for its publisher.', 1;
            DECLARE @Id uniqueidentifier = NEWID();
            INSERT [Ace].[ReleaseSidecar] ([ReleaseSidecarId], [Kind], [SidecarKey], [SidecarVersion], [SidecarSha256],
                [GeneratedUtc], [InstallerMinimum], [InstallerBelowExclusive])
            VALUES (@Id, @Kind, @SidecarKey, @SidecarVersion, @SidecarSha256, @GeneratedUtc, @InstallerMinimum,
                @InstallerBelowExclusive);
            INSERT [Ace].[ReleaseSidecarComponent] ([ReleaseSidecarId], [SoftwareProductReleaseId])
            SELECT DISTINCT @Id, [SoftwareProductReleaseId] FROM @Pinned;
        END
        ELSE IF EXISTS (SELECT 1 FROM [Ace].[ReleaseSidecar] WHERE [ReleaseSidecarId] = @Existing
                          AND ([Kind] <> @Kind OR [SidecarKey] <> @SidecarKey OR [SidecarVersion] <> @SidecarVersion))
            THROW 63749, N'This sidecar digest is already recorded under another identity.', 1;
        COMMIT TRANSACTION;
    END TRY
    BEGIN CATCH
        IF @@TRANCOUNT > 0 ROLLBACK TRANSACTION;
        THROW;
    END CATCH;
END;
GO

CREATE PROCEDURE [Ace].[ReadReleaseSidecar]
    @SidecarKey varchar(98), @SidecarVersion varchar(32) = NULL
AS
BEGIN
    SET NOCOUNT ON;
    SELECT TOP (1) s.[ReleaseSidecarId], s.[Kind], s.[SidecarKey], s.[SidecarVersion], s.[SidecarSha256],
        s.[GeneratedUtc], s.[InstallerMinimum], s.[InstallerBelowExclusive], s.[RecordedAtUtc]
    INTO #Sidecar
    FROM [Ace].[ReleaseSidecar] AS s
    WHERE s.[SidecarKey] = @SidecarKey AND (@SidecarVersion IS NULL OR s.[SidecarVersion] = @SidecarVersion)
    ORDER BY CAST(PARSENAME(s.[SidecarVersion], 1) AS int) DESC;

    SELECT * FROM #Sidecar;
    SELECT r.[ProductCode], r.[ReleaseVersion], r.[FeedPackage], r.[PackageSha256], r.[PackageSizeBytes],
        r.[ManifestSha256], r.[ManifestSchemaVersion], r.[FileCount], r.[FileListSha256]
    FROM #Sidecar AS s
    JOIN [Ace].[ReleaseSidecarComponent] AS c ON c.[ReleaseSidecarId] = s.[ReleaseSidecarId]
    JOIN [Ace].[SoftwareProductRelease] AS r ON r.[SoftwareProductReleaseId] = c.[SoftwareProductReleaseId]
    ORDER BY r.[ProductCode];
END;
GO

IF DATABASE_PRINCIPAL_ID(N'AceReleaseRecorder') IS NULL
    CREATE ROLE [AceReleaseRecorder];
GRANT EXECUTE ON [Ace].[RecordSoftwareProductRelease] TO [AceReleaseRecorder];
GRANT EXECUTE ON [Ace].[RecordReleaseSidecar] TO [AceReleaseRecorder];
GRANT EXECUTE ON [Ace].[ReadReleaseSidecar] TO [AceReleaseRecorder];
