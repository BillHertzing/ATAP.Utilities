/* Read-only verifier for the Foundation issuance boundary. */
SET NOCOUNT ON;
DECLARE @ExpectedCatalog nvarchar(128) =
    TRY_CONVERT(nvarchar(128), SESSION_CONTEXT(N'ATAP.V6ProductIssuance47.ExpectedCatalog'));
IF @ExpectedCatalog IS NULL OR @ExpectedCatalog NOT LIKE N'ATAPUtilities-rehearsal-%'
   OR DB_NAME() COLLATE Latin1_General_100_BIN2 <> @ExpectedCatalog COLLATE Latin1_General_100_BIN2
   OR @@TRANCOUNT <> 0 OR @VerificationPhase IS NULL OR @VerificationPhase NOT IN (N'Before', N'After')
    THROW 63750, N'An explicit isolated catalog and a verification phase are required.', 1;

IF NOT EXISTS (SELECT 1 FROM [dbo].[flyway_schema_history] WHERE [version] = N'00046' AND [success] = 1
    AND [script] = N'V00046__V6_Ace_Product_Catalog.sql' AND [checksum] = -581271841)
    THROW 63751, N'The V00046 product catalog predecessor is required.', 1;

IF NOT EXISTS (SELECT 1 FROM [dbo].[flyway_schema_history] WHERE [version] = N'00047')
BEGIN
    IF @VerificationPhase <> N'Before' OR OBJECT_ID(N'Ace.SoftwareProductCatalogCustodian') IS NOT NULL
       OR OBJECT_ID(N'Ace.SoftwareProductIdentityIssuance') IS NOT NULL
       OR OBJECT_ID(N'Ace.RecordSoftwareProductIdentityIssuance') IS NOT NULL
        THROW 63752, N'The predecessor already exposes a product issuance surface.', 1;
    SELECT N'BeforeV6PI47' AS [FixturePhase];
    RETURN;
END;

IF NOT EXISTS (SELECT 1 FROM [dbo].[flyway_schema_history] WHERE [version] = N'00047' AND [success] = 1
    AND [script] = N'V00047__V6_Ace_Product_Identity_Issuance.sql' AND [checksum] = 1001319086)
    THROW 63753, N'The V00047 product issuance history is missing.', 1;

IF NOT EXISTS (
    SELECT 1 FROM [Ace].[SoftwareProductIdentityIssuance] AS issued
    JOIN [Ace].[SoftwareProductCatalogCustodian] AS custodian ON custodian.[CustodianId] = issued.[CustodianId]
    WHERE issued.[ProductCode] = 'atap-foundation.ai-proxy' AND issued.[SoftwareProductId] = '78c470a2-663a-45a9-848a-2fc8ffaa9038'
      AND issued.[PublisherCode] = 'atap-foundation' AND issued.[PublisherId] = 'f7f65556-8c02-4969-aee0-71c7f417f12f'
      AND issued.[SourceRevision] = N'foundation-ai-proxy-issuance-1'
      AND issued.[SourceSha256] = 0x27262CB88CEFA40678857A6E94E51ACEAF7367CB7FC38E880505492FB025BAC3
      AND custodian.[AppointmentSha256] = 0xAB758DD6DD21D9E15DDF84E623BC9DE01E5FCFDBDDEB7BE9B68621BF8FA7743B
      AND issued.[IssuedAtUtc] >= custodian.[EffectiveAtUtc]
) OR (SELECT COUNT(*) FROM sys.triggers WHERE [is_disabled] = 0 AND [object_id] IN (
      OBJECT_ID(N'Ace.TR_ProductCatalogCustodian_AppendOnly'), OBJECT_ID(N'Ace.TR_ProductIdentityIssuance_Integrity'),
      OBJECT_ID(N'Ace.TR_SoftwareProduct_IssuedIdentity'))) <> 3
  OR OBJECT_ID(N'Ace.RecordSoftwareProductIdentityIssuance', N'P') IS NULL
    THROW 63754, N'Foundation issuance evidence or integrity protection differs.', 1;

IF EXISTS (SELECT 1 FROM sys.database_permissions WHERE [class] = 1 AND [major_id] IN (
    OBJECT_ID(N'Ace.RecordSoftwareProductIdentityIssuance'), OBJECT_ID(N'Ace.SoftwareProductIdentityIssuance'),
    OBJECT_ID(N'Ace.SoftwareProductCatalogCustodian')))
    THROW 63755, N'An unexpected direct permission exists on the custody registry.', 1;

SELECT CASE WHEN @VerificationPhase = N'Before' THEN N'BeforeV6PI47' ELSE N'AfterV6PI47' END AS [FixturePhase];
