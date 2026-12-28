SET NOCOUNT ON;
DECLARE @catalog nvarchar(128) = TRY_CONVERT(nvarchar(128), SESSION_CONTEXT(N'ATAP.V6LicenseAuthority55.ExpectedCatalog'));
IF @catalog IS NULL OR @catalog NOT LIKE N'ATAPUtilities-rehearsal-%'
   OR DB_NAME() COLLATE Latin1_General_100_BIN2 <> @catalog COLLATE Latin1_General_100_BIN2
   OR @@TRANCOUNT <> 0 OR @VerificationPhase IS NULL OR @VerificationPhase NOT IN (N'Before', N'After')
    THROW 61859, N'An isolated rehearsal catalog and verification phase are required.', 1;
IF NOT EXISTS (SELECT 1 FROM dbo.flyway_schema_history WHERE version = N'00054' AND success = 1 AND checksum = 1198266095)
    OR OBJECT_ID(N'Ace.UserAdministersOrganizationAt',N'IF') IS NULL
    OR OBJECT_ID(N'Ace.DefineOrganizationTier',N'P') IS NULL
    OR OBJECT_ID(N'Ace.RecordDeviceLicense',N'P') IS NULL
    THROW 61860, N'License authority prerequisites missing.', 1;
IF @VerificationPhase = N'Before' AND NOT EXISTS (SELECT 1 FROM dbo.flyway_schema_history WHERE version = N'00055')
BEGIN
    SELECT N'BeforeV6LA55' AS FixturePhase;
    RETURN;
END;
IF NOT EXISTS (SELECT 1 FROM dbo.flyway_schema_history WHERE version = N'00055' AND success = 1 AND checksum = -1094406424)
    OR EXISTS (SELECT 1 FROM Ace.OrganizationTier WHERE IsDevelopmentHostOnly <> 0)
    OR NOT EXISTS (SELECT 1 FROM sys.check_constraints WHERE parent_object_id = OBJECT_ID(N'Ace.OrganizationTier')
        AND name = N'CK_Ace_OrganizationTier_OrdinaryHosts' AND is_disabled = 0 AND is_not_trusted = 0)
    OR ISNULL(OBJECT_DEFINITION(OBJECT_ID(N'Ace.RecordDeviceLicense')),N'') NOT LIKE N'%UserAdministersOrganizationAt%'
    OR OBJECT_DEFINITION(OBJECT_ID(N'Ace.RecordDeviceLicense')) LIKE N'%HostDevelopmentHostAt%'
    THROW 61861, N'V55 license authority verification failed.', 1;
SELECT @VerificationPhase + N'V6LA55' AS FixturePhase;
