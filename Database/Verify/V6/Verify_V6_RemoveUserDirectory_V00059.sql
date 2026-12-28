/* Rehearsal boundary verifier for V00059, phase tag V6RD59. Invoke-FlywayRehearsal declares @VerificationPhase and
   expects one FixturePhase row equal to the phase followed by the tag. Read only. */
SET NOCOUNT ON;
DECLARE @catalog nvarchar(128) = TRY_CONVERT(nvarchar(128), SESSION_CONTEXT(N'ATAP.V6RemoveUserDirectory59.ExpectedCatalog'));
IF @catalog IS NULL OR @catalog NOT LIKE N'ATAPUtilities-rehearsal-%'
   OR DB_NAME() COLLATE Latin1_General_100_BIN2 <> @catalog COLLATE Latin1_General_100_BIN2
   OR @@TRANCOUNT <> 0 OR @VerificationPhase IS NULL OR @VerificationPhase NOT IN (N'Before', N'After')
    THROW 61866, N'An isolated rehearsal catalog and verification phase are required.', 1;
IF NOT EXISTS (SELECT 1 FROM dbo.flyway_schema_history WHERE version = N'00058' AND success = 1)
    OR 4 <> (SELECT COUNT(*) FROM sys.procedures AS p WHERE p.schema_id = SCHEMA_ID(N'Ace')
             AND p.name IN (N'ReadOwnProfile', N'SaveOwnProfile', N'ReadOwnPreferences', N'SaveOwnPreferences'))
    THROW 61867, N'The V00058 history or an own-profile procedure is missing.', 1;
IF @VerificationPhase = N'Before' AND NOT EXISTS (SELECT 1 FROM dbo.flyway_schema_history WHERE version = N'00059')
BEGIN
    IF OBJECT_ID(N'Ace.ReadOrganizationUserDirectory', N'P') IS NULL
        THROW 61868, N'The user directory procedure is missing before V00059.', 1;
    SELECT N'BeforeV6RD59' AS FixturePhase;
    RETURN;
END;
/* After this migration, or before a later one in a catalog that already has it. */
IF NOT EXISTS (SELECT 1 FROM dbo.flyway_schema_history WHERE version = N'00059' AND success = 1 AND checksum = -604757730)
    OR OBJECT_ID(N'Ace.ReadOrganizationUserDirectory') IS NOT NULL
    /* The four other V00052 procedures keep exactly their one grant: four permission rows of any kind, all of them
       EXECUTE granted to AceCommander. */
    OR 4 <> (SELECT COUNT(*) FROM sys.database_permissions AS d JOIN sys.procedures AS p ON p.object_id = d.major_id
             WHERE d.class = 1 AND p.schema_id = SCHEMA_ID(N'Ace')
               AND p.name IN (N'ReadOwnProfile', N'SaveOwnProfile', N'ReadOwnPreferences', N'SaveOwnPreferences'))
    OR 4 <> (SELECT COUNT(*) FROM sys.database_permissions AS d JOIN sys.procedures AS p ON p.object_id = d.major_id
             WHERE d.class = 1 AND p.schema_id = SCHEMA_ID(N'Ace') AND d.permission_name = N'EXECUTE' AND d.state = 'G'
               AND d.grantee_principal_id = DATABASE_PRINCIPAL_ID(N'AceCommander')
               AND p.name IN (N'ReadOwnProfile', N'SaveOwnProfile', N'ReadOwnPreferences', N'SaveOwnPreferences'))
    THROW 61869, N'V00059 user directory removal verification failed.', 1;
SELECT @VerificationPhase + N'V6RD59' AS FixturePhase;
