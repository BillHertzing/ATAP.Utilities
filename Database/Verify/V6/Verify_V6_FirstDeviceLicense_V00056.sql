/* Rehearsal boundary verifier for V00056, phase tag V6FL56. Invoke-FlywayRehearsal declares @VerificationPhase and
   expects one FixturePhase row equal to the phase followed by the tag. Read only. */
SET NOCOUNT ON;
DECLARE @catalog nvarchar(128) = TRY_CONVERT(nvarchar(128), SESSION_CONTEXT(N'ATAP.V6FirstDeviceLicense56.ExpectedCatalog'));
IF @catalog IS NULL OR @catalog NOT LIKE N'ATAPUtilities-rehearsal-%'
   OR DB_NAME() COLLATE Latin1_General_100_BIN2 <> @catalog COLLATE Latin1_General_100_BIN2
   OR @@TRANCOUNT <> 0 OR @VerificationPhase IS NULL OR @VerificationPhase NOT IN (N'Before', N'After')
    THROW 61862, N'An isolated rehearsal catalog and verification phase are required.', 1;
IF NOT EXISTS (SELECT 1 FROM dbo.flyway_schema_history WHERE version = N'00055' AND success = 1 AND checksum = -1094406424)
    OR OBJECT_ID(N'Ace.RecordDeviceLicense', N'P') IS NULL
    OR ISNULL(OBJECT_DEFINITION(OBJECT_ID(N'Ace.RecordDeviceLicense')), N'') NOT LIKE N'%UserAdministersOrganizationAt%'
    THROW 61863, N'V55 license authority prerequisite missing.', 1;
IF @VerificationPhase = N'Before' AND NOT EXISTS (SELECT 1 FROM dbo.flyway_schema_history WHERE version = N'00056')
BEGIN
    IF OBJECT_ID(N'Ace.RecordFirstDeviceLicense', N'P') IS NOT NULL
        THROW 61864, N'Unexpected first-license procedure exists before V56.', 1;
    SELECT N'BeforeV6FL56' AS FixturePhase;
    RETURN;
END;
/* After V56, or before a later migration in a catalog that is already at V56. */
DECLARE @procedure int = OBJECT_ID(N'Ace.RecordFirstDeviceLicense', N'P');
DECLARE @body nvarchar(max) = OBJECT_DEFINITION(@procedure);
IF @procedure IS NULL OR @body IS NULL
    OR NOT EXISTS (SELECT 1 FROM dbo.flyway_schema_history WHERE version = N'00056' AND success = 1 AND checksum = -1385022227)
    OR @body NOT LIKE N'%UserAdministersOrganizationAt%'
    OR @body NOT LIKE N'%@ownerOrganizationId = d.OwnerOrganizationId%DeviceInstallation AS d WITH (UPDLOCK, HOLDLOCK)%'
    OR @body NOT LIKE N'%@ownerOrganizationId IS NULL OR @ownerOrganizationId <> @OrganizationId%'
    OR @body NOT LIKE N'%DeviceInstallationLicense WITH (UPDLOCK, HOLDLOCK)%'
    OR @body NOT LIKE N'%INSERT @result EXEC Ace.RecordDeviceLicense%'
    OR NOT EXISTS (SELECT 1 FROM sys.database_permissions p JOIN sys.database_principals g ON g.principal_id = p.grantee_principal_id
                   WHERE p.major_id = @procedure AND p.class = 1 AND p.permission_name = N'EXECUTE' AND p.state IN ('G', 'W') AND g.name = N'AceDeviceGateway')
    OR EXISTS (SELECT 1 FROM sys.database_permissions p JOIN sys.database_principals g ON g.principal_id = p.grantee_principal_id
               WHERE p.major_id = @procedure AND p.class = 1 AND g.name <> N'AceDeviceGateway')
    THROW 61865, N'V56 first-device-license procedure verification failed.', 1;
SELECT @VerificationPhase + N'V6FL56' AS FixturePhase;
