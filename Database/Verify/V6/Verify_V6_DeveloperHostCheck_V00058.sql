/* Rehearsal boundary verifier for V00058, phase tag V6DH58. Invoke-FlywayRehearsal declares @VerificationPhase and
   expects one FixturePhase row equal to the phase followed by the tag. Read only. */
SET NOCOUNT ON;
DECLARE @catalog nvarchar(128) = TRY_CONVERT(nvarchar(128), SESSION_CONTEXT(N'ATAP.V6DeveloperHostCheck58.ExpectedCatalog'));
IF @catalog IS NULL OR @catalog NOT LIKE N'ATAPUtilities-rehearsal-%'
   OR DB_NAME() COLLATE Latin1_General_100_BIN2 <> @catalog COLLATE Latin1_General_100_BIN2
   OR @@TRANCOUNT <> 0 OR @VerificationPhase IS NULL OR @VerificationPhase NOT IN (N'Before', N'After')
    THROW 61866, N'An isolated rehearsal catalog and verification phase are required.', 1;
IF NOT EXISTS (SELECT 1 FROM dbo.flyway_schema_history WHERE version = N'00057' AND success = 1)
    OR OBJECT_ID(N'Ace.HostDevelopmentHostState', N'U') IS NULL
    OR OBJECT_ID(N'Ace.ActiveHostOrganizationLink', N'IF') IS NULL
    OR OBJECT_ID(N'Ace.UserAdministersOrganizationAt', N'IF') IS NULL
    THROW 61867, N'The V00057 history or the developer host objects are missing.', 1;
IF @VerificationPhase = N'Before' AND NOT EXISTS (SELECT 1 FROM dbo.flyway_schema_history WHERE version = N'00058')
BEGIN
    IF OBJECT_ID(N'Ace.ReadDeveloperHostCheck', N'P') IS NOT NULL
        THROW 61868, N'Unexpected developer host check exists before V00058.', 1;
    SELECT N'BeforeV6DH58' AS FixturePhase;
    RETURN;
END;
/* After this migration, or before a later one in a catalog that already has it. */
DECLARE @procedure int = OBJECT_ID(N'Ace.ReadDeveloperHostCheck', N'P');
DECLARE @body nvarchar(max) = OBJECT_DEFINITION(@procedure);
IF @procedure IS NULL OR @body IS NULL
    OR NOT EXISTS (SELECT 1 FROM dbo.flyway_schema_history WHERE version = N'00058' AND success = 1 AND checksum = 1612347141)
    OR @body NOT LIKE N'%ActiveHostOrganizationLink(h.HostId, m.RecordedAtUtc)%'
    OR @body NOT LIKE N'%s.EffectiveFromUtc <= @now%'
    OR @body NOT LIKE N'%UserAdministersOrganizationAt(@ApproverUserId, l.OrganizationId, @now)%'
    OR (SELECT COUNT(*) FROM sys.parameters WHERE object_id = @procedure) <> 2
    OR (SELECT COUNT(*) FROM sys.parameters WHERE object_id = @procedure AND system_type_id = TYPE_ID(N'uniqueidentifier')
        AND ((parameter_id = 1 AND name = N'@HostId') OR (parameter_id = 2 AND name = N'@ApproverUserId'))) <> 2
    OR NOT EXISTS (SELECT 1 FROM sys.database_permissions p JOIN sys.database_principals g ON g.principal_id = p.grantee_principal_id
                   WHERE p.major_id = @procedure AND p.class = 1 AND p.permission_name = N'EXECUTE' AND p.state = 'G' AND g.name = N'AceDeviceGateway')
    OR (SELECT COUNT(*) FROM sys.database_permissions WHERE major_id = @procedure AND class = 1) <> 1
    THROW 61869, N'V00058 developer host check verification failed.', 1;
SELECT @VerificationPhase + N'V6DH58' AS FixturePhase;
