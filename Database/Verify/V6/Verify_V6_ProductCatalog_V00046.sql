/* Read-only verifier for V00046. The rehearsal runner binds the clone and verification phase. */
SET NOCOUNT ON;
DECLARE @ExpectedCatalog nvarchar(128) =
    TRY_CONVERT(nvarchar(128), SESSION_CONTEXT(N'ATAP.V6ProductCatalog46.ExpectedCatalog'));

IF @ExpectedCatalog IS NULL OR @ExpectedCatalog NOT LIKE N'ATAPUtilities-rehearsal-%'
   OR DB_NAME() COLLATE Latin1_General_100_BIN2 <> @ExpectedCatalog COLLATE Latin1_General_100_BIN2
   OR @@TRANCOUNT <> 0 OR @VerificationPhase IS NULL OR @VerificationPhase NOT IN (N'Before', N'After')
    THROW 63720, N'An explicit isolated V6 catalog rehearsal and verification phase are required.', 1;

IF OBJECT_ID(N'dbo.flyway_schema_history', N'U') IS NULL
   OR EXISTS (SELECT 1 FROM [dbo].[flyway_schema_history] WHERE [success] <> 1 OR [type] <> N'SQL')
   OR NOT EXISTS (SELECT 1 FROM [dbo].[flyway_schema_history] WHERE [version] = N'00045'
                  AND [script] = N'V00045__V6_Ace_Device_Command_V1_Lifetime.sql' AND [checksum] = -1268629578)
    THROW 63721, N'The required V00045 migration history was not observed.', 1;

DECLARE @ExpectedObjects TABLE ([SchemaName] sysname, [ObjectName] sysname, [TypeCode] char(2));
INSERT @ExpectedObjects VALUES
    (N'ATAPUtilities', N'SoftwareProductKind', 'U'), (N'ATAPUtilities', N'SoftwareProductStatus', 'U'),
    (N'Ace', N'SoftwareProductPublisher', 'U'), (N'Ace', N'SoftwareProduct', 'U'),
    (N'Ace', N'SoftwareProductState', 'U'), (N'Ace', N'SoftwareProductCatalogSeed', 'U'),
    (N'Ace', N'TR_SoftwareProductPublisher_Identity', 'TR'), (N'Ace', N'TR_SoftwareProduct_Identity', 'TR'),
    (N'Ace', N'TR_SoftwareProductState_AppendOnly', 'TR'),
    (N'Ace', N'SeedSoftwareProductCatalog', 'P'), (N'Ace', N'ReadSoftwareProduct', 'P');

DECLARE @ObjectsFound int = (
    SELECT COUNT(*) FROM @ExpectedObjects AS expected
    JOIN sys.schemas AS schemaRow ON schemaRow.[name] COLLATE DATABASE_DEFAULT = expected.[SchemaName]
    JOIN sys.objects AS objectRow ON objectRow.[schema_id] = schemaRow.[schema_id]
        AND objectRow.[name] COLLATE DATABASE_DEFAULT = expected.[ObjectName] AND objectRow.[type] COLLATE DATABASE_DEFAULT = expected.[TypeCode]
);

IF NOT EXISTS (SELECT 1 FROM [dbo].[flyway_schema_history] WHERE [version] = N'00046')
BEGIN
    IF @VerificationPhase <> N'Before' OR @ObjectsFound <> 0
       OR TYPE_ID(N'Ace.SoftwareProductPublisherSeedInput') IS NOT NULL
       OR TYPE_ID(N'Ace.SoftwareProductSeedInput') IS NOT NULL
       OR (SELECT COUNT(*) FROM [dbo].[flyway_schema_history]) <> 18
        THROW 63722, N'The V00045 predecessor has an unexpected catalog surface or history.', 1;
    SELECT N'BeforeV6PC46' AS [FixturePhase];
    RETURN;
END;

IF NOT EXISTS (SELECT 1 FROM [dbo].[flyway_schema_history] WHERE [version] = N'00046'
               AND [script] = N'V00046__V6_Ace_Product_Catalog.sql' AND [checksum] = -581271841)
   OR (SELECT COUNT(*) FROM [dbo].[flyway_schema_history]) <> 19
   OR @ObjectsFound <> (SELECT COUNT(*) FROM @ExpectedObjects)
   OR TYPE_ID(N'Ace.SoftwareProductPublisherSeedInput') IS NULL OR TYPE_ID(N'Ace.SoftwareProductSeedInput') IS NULL
    THROW 63723, N'The V00046 catalog objects or migration history are incomplete.', 1;

IF EXISTS (
    SELECT 1 FROM sys.triggers
    WHERE [object_id] IN (OBJECT_ID(N'Ace.TR_SoftwareProductPublisher_Identity'),
                          OBJECT_ID(N'Ace.TR_SoftwareProduct_Identity'),
                          OBJECT_ID(N'Ace.TR_SoftwareProductState_AppendOnly')) AND [is_disabled] = 1
) OR (SELECT COUNT(*) FROM [ATAPUtilities].[SoftwareProductKind]) <> 5
  OR NOT EXISTS (SELECT 1 FROM [ATAPUtilities].[SoftwareProductKind]
      WHERE [SoftwareProductKindId] = 'cad52e56-a6c6-4b5d-9060-a41037baa5ea' AND [KindCode] = 'BoltOn')
  OR (SELECT COUNT(*) FROM [ATAPUtilities].[SoftwareProductStatus]) <> 3
  OR (SELECT COUNT(*) FROM [ATAPUtilities].[SoftwareProductStatus] WHERE [StatusCode] IN ('Planned', 'Active', 'Retired')) <> 3
  OR (SELECT COUNT(*) FROM sys.check_constraints WHERE [parent_object_id] = OBJECT_ID(N'Ace.SoftwareProduct')
      AND [name] IN (N'CK_Ace_SoftwareProduct_CoordinatorCommunications', N'CK_Ace_SoftwareProduct_CoordinatorOrchestrator')
      AND [is_disabled] = 0 AND [is_not_trusted] = 0) <> 2
  OR COL_LENGTH(N'Ace.DeviceDatabaseFile', N'SoftwareProductCode') <> 128
    THROW 63724, N'Catalog reference values, identity protections or device-code compatibility differ.', 1;

DECLARE @ReaderId int = OBJECT_ID(N'Ace.ReadSoftwareProduct');
IF NOT EXISTS (
    SELECT 1 FROM sys.database_permissions WHERE [class] = 1 AND [major_id] = @ReaderId AND [minor_id] = 0
      AND [grantee_principal_id] = DATABASE_PRINCIPAL_ID(N'AceCommander')
      AND [permission_name] = 'EXECUTE' AND [state] = 'G'
) OR EXISTS (
    SELECT 1 FROM @ExpectedObjects AS expected
    JOIN sys.schemas AS schemaRow ON schemaRow.[name] COLLATE DATABASE_DEFAULT = expected.[SchemaName]
    JOIN sys.objects AS objectRow ON objectRow.[schema_id] = schemaRow.[schema_id] AND objectRow.[name] = expected.[ObjectName]
    JOIN sys.database_permissions AS permissionRow ON permissionRow.[class] = 1 AND permissionRow.[major_id] = objectRow.[object_id]
    WHERE NOT (permissionRow.[major_id] = @ReaderId AND permissionRow.[minor_id] = 0
        AND permissionRow.[grantee_principal_id] = DATABASE_PRINCIPAL_ID(N'AceCommander')
        AND permissionRow.[permission_name] = 'EXECUTE' AND permissionRow.[state] = 'G')
)
    THROW 63725, N'The V00046 catalog exposes an unexpected database permission.', 1;

SELECT CASE WHEN @VerificationPhase = N'Before' THEN N'BeforeV6PC46' ELSE N'AfterV6PC46' END AS [FixturePhase];
