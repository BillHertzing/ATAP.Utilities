/* Read-only verifier for the organization tier safeguards boundary (V00051). */
SET NOCOUNT ON;
DECLARE @ExpectedCatalog nvarchar(128) =
    TRY_CONVERT(nvarchar(128), SESSION_CONTEXT(N'ATAP.V6OrganizationTierSafeguards51.ExpectedCatalog'));
IF @ExpectedCatalog IS NULL OR @ExpectedCatalog NOT LIKE N'ATAPUtilities-rehearsal-%'
   OR DB_NAME() COLLATE Latin1_General_100_BIN2 <> @ExpectedCatalog COLLATE Latin1_General_100_BIN2
   OR @@TRANCOUNT <> 0 OR @VerificationPhase IS NULL OR @VerificationPhase NOT IN (N'Before', N'After')
    THROW 63805, N'An explicit isolated catalog and a verification phase are required.', 1;

IF NOT EXISTS (SELECT 1 FROM [dbo].[flyway_schema_history] WHERE [version] = N'00050' AND [success] = 1
    AND [script] = N'V00050__V6_Ace_Organization_Creation_Completeness.sql' AND [checksum] = -542092628)
    THROW 63806, N'The V00050 organization completeness predecessor is required.', 1;

DECLARE @definition nvarchar(max) = OBJECT_DEFINITION(OBJECT_ID(N'Ace.DefineOrganizationTier', N'P'));

IF NOT EXISTS (SELECT 1 FROM [dbo].[flyway_schema_history] WHERE [version] = N'00051')
BEGIN
    IF @VerificationPhase <> N'Before' OR @definition IS NULL
       OR @definition LIKE N'%THROW 63792%' OR @definition LIKE N'%THROW 63793%'
        THROW 63807, N'The predecessor already carries an organization tier safeguard.', 1;
    SELECT N'BeforeV6TS51' AS [FixturePhase];
    RETURN;
END;

IF NOT EXISTS (SELECT 1 FROM [dbo].[flyway_schema_history] WHERE [version] = N'00051' AND [success] = 1
    AND [script] = N'V00051__V6_Ace_Organization_Tier_Safeguards.sql' AND [checksum] = 1765097088)
    THROW 63808, N'The V00051 organization tier safeguards history is missing.', 1;

-- Both refusals are in the procedure, and AceDeviceGateway keeps its EXECUTE grant.
IF @definition IS NULL OR @definition NOT LIKE N'%THROW 63792%' OR @definition NOT LIKE N'%THROW 63793%'
   OR NOT EXISTS (SELECT 1 FROM sys.database_permissions AS p
       WHERE p.[grantee_principal_id] = DATABASE_PRINCIPAL_ID(N'AceDeviceGateway') AND p.[class] = 1
         AND p.[permission_name] = N'EXECUTE' AND p.[state] = 'G'
         AND p.[major_id] = OBJECT_ID(N'Ace.DefineOrganizationTier'))
    THROW 63809, N'The organization tier procedure or its permission differs.', 1;

SELECT CASE WHEN @VerificationPhase = N'Before' THEN N'BeforeV6TS51' ELSE N'AfterV6TS51' END AS [FixturePhase];
