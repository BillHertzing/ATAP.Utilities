/* Rehearsal boundary verifier for V00060, phase tag V6OS60. Invoke-FlywayRehearsal declares @VerificationPhase and
   expects one FixturePhase row equal to the phase followed by the tag. Read only. */
SET NOCOUNT ON;
DECLARE @catalog nvarchar(128) = TRY_CONVERT(nvarchar(128), SESSION_CONTEXT(N'ATAP.V6OrganizationSeed60.ExpectedCatalog'));
IF @catalog IS NULL OR @catalog NOT LIKE N'ATAPUtilities-rehearsal-%'
   OR DB_NAME() COLLATE Latin1_General_100_BIN2 <> @catalog COLLATE Latin1_General_100_BIN2
   OR @@TRANCOUNT <> 0 OR @VerificationPhase IS NULL OR @VerificationPhase NOT IN (N'Before', N'After')
    THROW 61866, N'An isolated rehearsal catalog and verification phase are required.', 1;
DECLARE @bootstrap nvarchar(max) = OBJECT_DEFINITION(OBJECT_ID(N'Ace.BootstrapFirstUser', N'P'));
IF NOT EXISTS (SELECT 1 FROM dbo.flyway_schema_history WHERE version = N'00059' AND success = 1)
    OR @bootstrap IS NULL OR OBJECT_ID(N'Ace.CompleteOrganizationCreator', N'P') IS NULL
    THROW 61867, N'The V00059 history or an organization creation prerequisite is missing.', 1;
IF @VerificationPhase = N'Before' AND NOT EXISTS (SELECT 1 FROM dbo.flyway_schema_history WHERE version = N'00060')
BEGIN
    IF OBJECT_ID(N'Ace.SeedAtapOrganizations') IS NOT NULL OR @bootstrap LIKE N'%SeedAtapOrganizations%'
        THROW 61868, N'The organization seed exists before V00060.', 1;
    SELECT N'BeforeV6OS60' AS FixturePhase;
    RETURN;
END;
/* After this migration, or before a later one in a catalog that already has it. */
DECLARE @now datetime2(7) = SYSUTCDATETIME();
DECLARE @seed table (OrganizationId uniqueidentifier NOT NULL PRIMARY KEY);
INSERT @seed VALUES ('92000002-0000-0000-0000-5882b179d36b'), ('92000002-0000-0000-0000-cffa6a1b4e87');
IF NOT EXISTS (SELECT 1 FROM dbo.flyway_schema_history WHERE version = N'00060' AND success = 1 AND checksum = -1020958465)
    OR OBJECT_ID(N'Ace.SeedAtapOrganizations', N'P') IS NULL
    OR @bootstrap NOT LIKE N'%IF @OrganizationId = ''dcb6f98f-b069-4900-bacd-279ff0f081fd'' AND @OrganizationEntityTypeCode = ''Household''%EXEC Ace.SeedAtapOrganizations%'
    /* The seed has no grant; BootstrapFirstUser keeps exactly its V00041 grant. */
    OR EXISTS (SELECT 1 FROM sys.database_permissions WHERE class = 1 AND major_id = OBJECT_ID(N'Ace.SeedAtapOrganizations'))
    OR 1 <> (SELECT COUNT(*) FROM sys.database_permissions WHERE class = 1 AND major_id = OBJECT_ID(N'Ace.BootstrapFirstUser'))
    OR NOT EXISTS (SELECT 1 FROM sys.database_permissions WHERE class = 1 AND major_id = OBJECT_ID(N'Ace.BootstrapFirstUser')
                   AND permission_name = N'EXECUTE' AND state = 'G' AND grantee_principal_id = DATABASE_PRINCIPAL_ID(N'AceDeviceGateway'))
    /* A database whose Household is administered by its creator has both organizations, each with a status and its own
       period. Names and later changes are not checked. */
    OR EXISTS (SELECT 1 FROM Ace.Organization AS h
               JOIN Ace.[User] AS u ON u.UserId = h.CreatedByUserId AND u.PersonId IS NOT NULL
               CROSS APPLY Ace.UserAdministersOrganizationAt(h.CreatedByUserId, h.OrganizationId, @now) AS a
               CROSS JOIN @seed AS s
               WHERE h.OrganizationId = 'dcb6f98f-b069-4900-bacd-279ff0f081fd' AND h.EntityTypeCode = 'Household'
                 AND (NOT EXISTS (SELECT 1 FROM Ace.Organization AS o WHERE o.OrganizationId = s.OrganizationId)
                   OR NOT EXISTS (SELECT 1 FROM Ace.OrganizationEntityProvisioningState AS p WHERE p.EntityId = s.OrganizationId)
                   OR NOT EXISTS (SELECT 1 FROM ATAPUtilities.PhiloteValidityPeriod AS v WHERE v.PhiloteId = s.OrganizationId)))
    THROW 61869, N'V00060 organization seed verification failed.', 1;
SELECT @VerificationPhase + N'V6OS60' AS FixturePhase;
