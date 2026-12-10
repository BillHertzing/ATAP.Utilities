/* Read-only verifier for the organization creation completeness boundary (V00050). */
SET NOCOUNT ON;
DECLARE @ExpectedCatalog nvarchar(128) =
    TRY_CONVERT(nvarchar(128), SESSION_CONTEXT(N'ATAP.V6OrganizationCompleteness50.ExpectedCatalog'));
IF @ExpectedCatalog IS NULL OR @ExpectedCatalog NOT LIKE N'ATAPUtilities-rehearsal-%'
   OR DB_NAME() COLLATE Latin1_General_100_BIN2 <> @ExpectedCatalog COLLATE Latin1_General_100_BIN2
   OR @@TRANCOUNT <> 0 OR @VerificationPhase IS NULL OR @VerificationPhase NOT IN (N'Before', N'After')
    THROW 63800, N'An explicit isolated catalog and a verification phase are required.', 1;

IF NOT EXISTS (SELECT 1 FROM [dbo].[flyway_schema_history] WHERE [version] = N'00049' AND [success] = 1
    AND [script] = N'V00049__V6_Ace_Device_Claim_Reject_And_Pickup_License.sql' AND [checksum] = -470680439)
    THROW 63801, N'The V00049 claim rejection predecessor is required.', 1;

IF NOT EXISTS (SELECT 1 FROM [dbo].[flyway_schema_history] WHERE [version] = N'00050')
BEGIN
    IF @VerificationPhase <> N'Before' OR OBJECT_ID(N'Ace.CompleteOrganizationCreator') IS NOT NULL
       OR OBJECT_ID(N'Ace.SeedOrganization') IS NOT NULL
       OR EXISTS (SELECT 1 FROM sys.parameters WHERE [object_id] = OBJECT_ID(N'Ace.CreateProvisionalOrganizationAndHost')
                  AND [name] = N'@CreatorMembershipId')
        THROW 63802, N'The predecessor already exposes an organization completion surface.', 1;
    SELECT N'BeforeV6OC50' AS [FixturePhase];
    RETURN;
END;

IF NOT EXISTS (SELECT 1 FROM [dbo].[flyway_schema_history] WHERE [version] = N'00050' AND [success] = 1
    AND [script] = N'V00050__V6_Ace_Organization_Creation_Completeness.sql' AND [checksum] = -542092628)
    THROW 63803, N'The V00050 organization completeness history is missing.', 1;

-- AceDeviceGateway keeps EXECUTE on CreateProvisionalOrganizationAndHost; nobody holds direct rights on the
-- two new procedures (CompleteOrganizationCreator is reached by ownership chaining, SeedOrganization is db_owner only).
IF OBJECT_ID(N'Ace.CompleteOrganizationCreator', N'P') IS NULL OR OBJECT_ID(N'Ace.SeedOrganization', N'P') IS NULL
   OR OBJECT_ID(N'Ace.CreateProvisionalOrganizationAndHost', N'P') IS NULL
   OR NOT EXISTS (SELECT 1 FROM sys.parameters WHERE [object_id] = OBJECT_ID(N'Ace.CreateProvisionalOrganizationAndHost')
                  AND [name] = N'@CreatorMembershipId' AND [has_default_value] = 1)
   OR NOT EXISTS (SELECT 1 FROM sys.database_permissions AS p
       WHERE p.[grantee_principal_id] = DATABASE_PRINCIPAL_ID(N'AceDeviceGateway') AND p.[class] = 1
         AND p.[permission_name] = N'EXECUTE' AND p.[state] = 'G'
         AND p.[major_id] = OBJECT_ID(N'Ace.CreateProvisionalOrganizationAndHost'))
   OR EXISTS (SELECT 1 FROM sys.database_permissions WHERE [class] = 1
       AND [major_id] IN (OBJECT_ID(N'Ace.CompleteOrganizationCreator'), OBJECT_ID(N'Ace.SeedOrganization')))
    THROW 63804, N'The organization completeness procedures, parameter or permissions differ.', 1;

SELECT CASE WHEN @VerificationPhase = N'Before' THEN N'BeforeV6OC50' ELSE N'AfterV6OC50' END AS [FixturePhase];
