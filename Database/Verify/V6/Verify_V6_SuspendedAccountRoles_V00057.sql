/* Rehearsal boundary verifier for V00057, phase tag V6SA57. Invoke-FlywayRehearsal declares @VerificationPhase and
   expects one FixturePhase row equal to the phase followed by the tag. Read only. */
SET NOCOUNT ON;
DECLARE @catalog nvarchar(128) = TRY_CONVERT(nvarchar(128), SESSION_CONTEXT(N'ATAP.V6SuspendedAccountRoles57.ExpectedCatalog'));
IF @catalog IS NULL OR @catalog NOT LIKE N'ATAPUtilities-rehearsal-%'
   OR DB_NAME() COLLATE Latin1_General_100_BIN2 <> @catalog COLLATE Latin1_General_100_BIN2
   OR @@TRANCOUNT <> 0 OR @VerificationPhase IS NULL OR @VerificationPhase NOT IN (N'Before', N'After')
    THROW 61866, N'An isolated rehearsal catalog and verification phase are required.', 1;
DECLARE @roles nvarchar(max) = OBJECT_DEFINITION(OBJECT_ID(N'Ace.OrganizationRolesAt', N'IF'));
DECLARE @setRole nvarchar(max) = OBJECT_DEFINITION(OBJECT_ID(N'Ace.SetOrganizationRole', N'P'));
IF NOT EXISTS (SELECT 1 FROM dbo.flyway_schema_history WHERE version = N'00056' AND success = 1 AND checksum = -1385022227)
    OR @roles IS NULL OR @setRole IS NULL OR OBJECT_ID(N'AceAuth.CurrentActiveAccount', N'IF') IS NULL
    THROW 61867, N'V56 or the organization role prerequisite is missing.', 1;
IF @VerificationPhase = N'Before' AND NOT EXISTS (SELECT 1 FROM dbo.flyway_schema_history WHERE version = N'00057')
BEGIN
    IF @roles LIKE N'%CurrentActiveAccount%' OR @setRole LIKE N'%CurrentActiveAccount%'
        THROW 61868, N'The organization role objects were changed before V57.', 1;
    SELECT N'BeforeV6SA57' AS FixturePhase;
    RETURN;
END;
/* After V57, or before a later migration in a catalog that is already at V57. */
IF NOT EXISTS (SELECT 1 FROM dbo.flyway_schema_history WHERE version = N'00057' AND success = 1 AND checksum = -1219236494)
    OR @roles NOT LIKE N'%FROM AceAuth.CurrentActiveAccount(@UserId, @At) AS u%'
    OR @setRole NOT LIKE N'%@ownerCount = 0 AND @RoleCode = ''Owner''%AceAuth.CurrentActiveAccount(@ActingUserId, @now)%'
    OR @setRole NOT LIKE N'%AceAuth.CurrentActiveAccount(u.UserId, @now) AS a WHERE u.PersonId = m.PersonId%'
    /* Exactly the V00040 grants, on both objects. */
    OR 2 <> (SELECT COUNT(*) FROM sys.database_permissions AS p JOIN sys.database_principals AS g ON g.principal_id = p.grantee_principal_id
             WHERE p.class = 1 AND p.state = 'G' AND g.name = N'AceDeviceGateway'
               AND ((p.major_id = OBJECT_ID(N'Ace.OrganizationRolesAt') AND p.permission_name = N'SELECT')
                 OR (p.major_id = OBJECT_ID(N'Ace.SetOrganizationRole') AND p.permission_name = N'EXECUTE')))
    OR 2 <> (SELECT COUNT(*) FROM sys.database_permissions AS p
             WHERE p.class = 1 AND p.major_id IN (OBJECT_ID(N'Ace.OrganizationRolesAt'), OBJECT_ID(N'Ace.SetOrganizationRole')))
    THROW 61869, N'V57 suspended-account role verification failed.', 1;
SELECT @VerificationPhase + N'V6SA57' AS FixturePhase;
