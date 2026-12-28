/* Read-only verifier for the Commander own-profile boundary (V00052, V6 phase B, ATAPUtilities.Database 0.1.44).
   Registered in RehearsalBoundaries.json (kind BeforeAfter, sessionContextKey ATAP.V6CommanderOwnProfile52.ExpectedCatalog,
   phaseTag V6OP52) with its SHA-256. It pins V00052's version, script name and Flyway checksum below.
   Behaviour is proved by tests/ATAP.Utilities.Database.Tests/Integration/CommanderOwnProfile.Database.Tests.ps1. */
SET NOCOUNT ON;
DECLARE @ExpectedCatalog nvarchar(128) =
    TRY_CONVERT(nvarchar(128), SESSION_CONTEXT(N'ATAP.V6CommanderOwnProfile52.ExpectedCatalog'));
IF @ExpectedCatalog IS NULL OR @ExpectedCatalog NOT LIKE N'ATAPUtilities-rehearsal-%'
   OR DB_NAME() COLLATE Latin1_General_100_BIN2 <> @ExpectedCatalog COLLATE Latin1_General_100_BIN2
   OR @@TRANCOUNT <> 0 OR @VerificationPhase IS NULL OR @VerificationPhase NOT IN (N'Before', N'After')
    THROW 61826, N'An explicit isolated catalog and a verification phase are required.', 1;

DECLARE @Version nvarchar(50) = N'00052';
DECLARE @Script nvarchar(1000) = N'V00052__V6_Ace_Commander_Own_Profile.sql';
DECLARE @Checksum int = 1552634609;

IF NOT EXISTS (SELECT 1 FROM [dbo].[flyway_schema_history] WHERE [version] = N'00051' AND [success] = 1
    AND [script] = N'V00051__V6_Ace_Organization_Tier_Safeguards.sql' AND [checksum] = 1765097088)
    THROW 61827, N'The V00051 predecessor or this migration''s history is missing.', 1;

DECLARE @Procedures TABLE ([Name] sysname NOT NULL PRIMARY KEY);
INSERT @Procedures VALUES (N'ReadOwnProfile'), (N'SaveOwnProfile'), (N'ReadOwnPreferences'), (N'SaveOwnPreferences'),
    (N'ReadOrganizationUserDirectory');

IF NOT EXISTS (SELECT 1 FROM [dbo].[flyway_schema_history] WHERE [version] = @Version)
BEGIN
    IF @VerificationPhase <> N'Before'
       OR EXISTS (SELECT 1 FROM @Procedures AS p WHERE OBJECT_ID(N'Ace.' + QUOTENAME(p.[Name])) IS NOT NULL)
        THROW 61827, N'This migration''s history is missing, or the predecessor already carries its procedures.', 1;
    SELECT N'BeforeV6OP52' AS [FixturePhase];
    RETURN;
END;

IF @Checksum IS NULL OR NOT EXISTS (SELECT 1 FROM [dbo].[flyway_schema_history] WHERE [version] = @Version
    AND [success] = 1 AND [script] = @Script AND [checksum] = @Checksum)
    THROW 61827, N'The V00051 predecessor or this migration''s history is missing.', 1;

DECLARE @Commander int = DATABASE_PRINCIPAL_ID(N'AceCommander');
IF @Commander IS NULL
   -- Each procedure exists, runs as its caller (no EXECUTE AS), carries the caller check, and has exactly one
   -- permission: EXECUTE granted to AceCommander.
   OR EXISTS (SELECT 1 FROM @Procedures AS p
       LEFT JOIN sys.sql_modules AS m ON m.[object_id] = OBJECT_ID(N'Ace.' + QUOTENAME(p.[Name]), N'P')
       WHERE m.[object_id] IS NULL OR m.[execute_as_principal_id] IS NOT NULL
          OR m.[definition] NOT LIKE N'%THROW 61820%' OR m.[definition] NOT LIKE N'%THROW 61821%')
   OR EXISTS (SELECT 1 FROM @Procedures AS p
       WHERE (SELECT COUNT(*) FROM sys.database_permissions AS d
              WHERE d.[class] = 1 AND d.[major_id] = OBJECT_ID(N'Ace.' + QUOTENAME(p.[Name]), N'P')) <> 1
          OR NOT EXISTS (SELECT 1 FROM sys.database_permissions AS d
              WHERE d.[class] = 1 AND d.[major_id] = OBJECT_ID(N'Ace.' + QUOTENAME(p.[Name]), N'P')
                AND d.[grantee_principal_id] = @Commander AND d.[permission_name] = N'EXECUTE' AND d.[state] = 'G'))
   -- The decrypt procedure stays ungranted to the Commander roles; it is reached only through ReadOwnProfile.
   OR EXISTS (SELECT 1 FROM sys.database_permissions AS d
       WHERE d.[class] = 1 AND d.[major_id] = OBJECT_ID(N'Ace.usp_GetDecryptedUserInformation', N'P')
         AND d.[grantee_principal_id] IN (@Commander, DATABASE_PRINCIPAL_ID(N'AceCommanderService')))
   -- No table permission on the user tables for the Commander roles.
   OR EXISTS (SELECT 1 FROM sys.database_permissions AS d
       WHERE d.[class] = 1 AND d.[grantee_principal_id] IN (@Commander, DATABASE_PRINCIPAL_ID(N'AceCommanderService'))
         AND d.[major_id] IN (OBJECT_ID(N'Ace.[User]'), OBJECT_ID(N'Ace.UserInformation'), OBJECT_ID(N'Ace.UserSettings'),
                              OBJECT_ID(N'Ace.UserPreferences')))
    THROW 61828, N'A Commander own-profile procedure or its permission differs.', 1;

SELECT CASE WHEN @VerificationPhase = N'Before' THEN N'BeforeV6OP52' ELSE N'AfterV6OP52' END AS [FixturePhase];
