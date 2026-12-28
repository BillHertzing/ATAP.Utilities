/* Read-only V6 claim-code generation boundary. Rehearsal phase tag V6CG53. */
SET NOCOUNT ON;
DECLARE @ExpectedCatalog nvarchar(128) =
    TRY_CONVERT(nvarchar(128), SESSION_CONTEXT(N'ATAP.V6ClaimCodeGeneration53.ExpectedCatalog'));
IF @ExpectedCatalog IS NULL OR @ExpectedCatalog NOT LIKE N'ATAPUtilities-rehearsal-%'
   OR DB_NAME() COLLATE Latin1_General_100_BIN2 <> @ExpectedCatalog COLLATE Latin1_General_100_BIN2
   OR @@TRANCOUNT <> 0 OR @VerificationPhase IS NULL OR @VerificationPhase NOT IN (N'Before', N'After')
    THROW 61846, N'An explicit isolated catalog and verification phase are required.', 1;

IF NOT EXISTS (SELECT 1 FROM dbo.flyway_schema_history WHERE [version] = N'00052' AND [success] = 1
    AND [script] = N'V00052__V6_Ace_Commander_Own_Profile.sql' AND [checksum] = 1552634609)
    THROW 61847, N'The pinned V00052 predecessor is missing.', 1;

DECLARE @Results TABLE (ObjectId int NULL, GenerationOrdinal int NOT NULL);
INSERT @Results VALUES
    (OBJECT_ID(N'Ace.RegisterPendingDevice', N'P'), 10),
    (OBJECT_ID(N'Ace.GetDeviceRegistrationStatus', N'P'), 10),
    (OBJECT_ID(N'Ace.ReadDevicePickup', N'P'), 18);
IF EXISTS (SELECT 1 FROM @Results WHERE ObjectId IS NULL)
    THROW 61848, N'A device registration boundary procedure is missing.', 1;

IF NOT EXISTS (SELECT 1 FROM dbo.flyway_schema_history WHERE [version] = N'00053')
BEGIN
    IF @VerificationPhase <> N'Before' OR COL_LENGTH(N'Ace.DeviceRegistration', N'RegistrationId') IS NOT NULL
       OR EXISTS (SELECT 1 FROM @Results AS t CROSS APPLY sys.dm_exec_describe_first_result_set_for_object(t.ObjectId, 0) AS c
                  WHERE c.[name] = N'RegistrationId' OR c.[error_number] IS NOT NULL)
        THROW 61848, N'The predecessor already exposes generation, or the migration is missing.', 1;
    SELECT N'BeforeV6CG53' AS [FixturePhase];
    RETURN;
END;

IF NOT EXISTS (SELECT 1 FROM dbo.flyway_schema_history WHERE [version] = N'00053' AND [success] = 1
    AND [script] = N'V00053__V6_Ace_Claim_Code_Generation.sql' AND [checksum] = -428628516)
    THROW 61848, N'The V00053 migration history differs from the pinned script.', 1;

DECLARE @RegistrationTable int = OBJECT_ID(N'Ace.DeviceRegistration', N'U');
IF NOT EXISTS (SELECT 1 FROM sys.columns WHERE [object_id] = @RegistrationTable AND [name] = N'RegistrationId'
               AND TYPE_NAME([user_type_id]) = N'uniqueidentifier' AND [is_nullable] = 1 AND [default_object_id] = 0)
   OR NOT EXISTS (SELECT 1 FROM sys.check_constraints WHERE [parent_object_id] = @RegistrationTable
                  AND [name] = N'CK_Ace_DeviceRegistration_RegistrationId' AND [is_disabled] = 0 AND [is_not_trusted] = 0)
   OR NOT EXISTS (SELECT 1 FROM sys.indexes WHERE [object_id] = @RegistrationTable
                  AND [name] = N'UX_Ace_DeviceRegistration_RegistrationId'
                  AND [is_unique] = 1 AND [has_filter] = 1 AND [is_disabled] = 0)
    THROW 61849, N'The registration generation storage does not match V00053.', 1;

DECLARE @DeviceGateway int = DATABASE_PRINCIPAL_ID(N'AceDeviceGateway');
IF @DeviceGateway IS NULL OR EXISTS (
    SELECT 1 FROM @Results AS t
    WHERE NOT EXISTS (
        SELECT 1 FROM sys.dm_exec_describe_first_result_set_for_object(t.ObjectId, 0) AS c
        WHERE c.[column_ordinal] = t.GenerationOrdinal AND c.[name] = N'RegistrationId'
          AND c.[system_type_name] = N'uniqueidentifier' AND c.[is_nullable] = 1)
       OR EXISTS (
        SELECT 1 FROM sys.dm_exec_describe_first_result_set_for_object(t.ObjectId, 0) AS c
        WHERE c.[column_ordinal] > t.GenerationOrdinal OR c.[name] IN (N'ClaimCodeHmac', N'ClaimCode')
           OR c.[error_number] IS NOT NULL)
       OR NOT EXISTS (
        SELECT 1 FROM sys.database_permissions AS p WHERE p.[class] = 1 AND p.[major_id] = t.ObjectId
          AND p.[minor_id] = 0 AND p.[grantee_principal_id] = @DeviceGateway
          AND p.[permission_name] = N'EXECUTE' AND p.[state] = 'G'))
    THROW 61850, N'The claim generation projection or existing gateway permission differs.', 1;

SELECT CASE WHEN @VerificationPhase = N'Before' THEN N'BeforeV6CG53' ELSE N'AfterV6CG53' END AS [FixturePhase];
