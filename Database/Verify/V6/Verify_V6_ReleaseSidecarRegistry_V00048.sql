/* Read-only verifier for the release and sidecar registry boundary. */
SET NOCOUNT ON;
DECLARE @ExpectedCatalog nvarchar(128) =
    TRY_CONVERT(nvarchar(128), SESSION_CONTEXT(N'ATAP.V6ReleaseSidecar48.ExpectedCatalog'));
IF @ExpectedCatalog IS NULL OR @ExpectedCatalog NOT LIKE N'ATAPUtilities-rehearsal-%'
   OR DB_NAME() COLLATE Latin1_General_100_BIN2 <> @ExpectedCatalog COLLATE Latin1_General_100_BIN2
   OR @@TRANCOUNT <> 0 OR @VerificationPhase IS NULL OR @VerificationPhase NOT IN (N'Before', N'After')
    THROW 63760, N'An explicit isolated catalog and a verification phase are required.', 1;

IF NOT EXISTS (SELECT 1 FROM [dbo].[flyway_schema_history] WHERE [version] = N'00047' AND [success] = 1
    AND [script] = N'V00047__V6_Ace_Product_Identity_Issuance.sql' AND [checksum] = 1001319086)
    THROW 63761, N'The V00047 product issuance predecessor is required.', 1;

IF NOT EXISTS (SELECT 1 FROM [dbo].[flyway_schema_history] WHERE [version] = N'00048')
BEGIN
    IF @VerificationPhase <> N'Before' OR OBJECT_ID(N'Ace.SoftwareProductRelease') IS NOT NULL
       OR OBJECT_ID(N'Ace.ReleaseSidecar') IS NOT NULL OR OBJECT_ID(N'Ace.ReleaseSidecarComponent') IS NOT NULL
       OR OBJECT_ID(N'Ace.SoftwareProductPublisherSource') IS NOT NULL
       OR DATABASE_PRINCIPAL_ID(N'AceReleaseRecorder') IS NOT NULL
        THROW 63762, N'The predecessor already exposes a release registry surface.', 1;
    SELECT N'BeforeV6RS48' AS [FixturePhase];
    RETURN;
END;

IF NOT EXISTS (SELECT 1 FROM [dbo].[flyway_schema_history] WHERE [version] = N'00048' AND [success] = 1
    AND [script] = N'V00048__V6_Ace_Release_Sidecar_Registry.sql' AND [checksum] = -828844519)
    THROW 63763, N'The V00048 release registry history is missing.', 1;

IF OBJECT_ID(N'Ace.SoftwareProductRelease', N'U') IS NULL OR OBJECT_ID(N'Ace.ReleaseSidecar', N'U') IS NULL
   OR OBJECT_ID(N'Ace.ReleaseSidecarComponent', N'U') IS NULL OR OBJECT_ID(N'Ace.SoftwareProductPublisherSource', N'U') IS NULL
   OR OBJECT_ID(N'Ace.RecordSoftwareProductRelease', N'P') IS NULL OR OBJECT_ID(N'Ace.RecordReleaseSidecar', N'P') IS NULL
   OR OBJECT_ID(N'Ace.ReadReleaseSidecar', N'P') IS NULL
   OR (SELECT COUNT(*) FROM sys.triggers WHERE [is_disabled] = 0 AND [object_id] IN (
        OBJECT_ID(N'Ace.TR_ReleaseRegistry_AppendOnly_Release'), OBJECT_ID(N'Ace.TR_ReleaseRegistry_AppendOnly_Sidecar'),
        OBJECT_ID(N'Ace.TR_ReleaseRegistry_AppendOnly_Component'), OBJECT_ID(N'Ace.TR_ReleaseRegistry_AppendOnly_Source'))) <> 4
    THROW 63764, N'The release registry tables, procedures or append-only protection differ.', 1;

-- AceReleaseRecorder holds EXECUTE on the three procedures and nothing else; no one holds direct table rights.
IF (SELECT COUNT(*) FROM sys.database_permissions AS p
    WHERE p.[grantee_principal_id] = DATABASE_PRINCIPAL_ID(N'AceReleaseRecorder') AND p.[class] = 1
      AND p.[permission_name] = N'EXECUTE' AND p.[state] = 'G' AND p.[major_id] IN (
        OBJECT_ID(N'Ace.RecordSoftwareProductRelease'), OBJECT_ID(N'Ace.RecordReleaseSidecar'), OBJECT_ID(N'Ace.ReadReleaseSidecar'))) <> 3
   OR EXISTS (SELECT 1 FROM sys.database_permissions AS p
      WHERE p.[grantee_principal_id] = DATABASE_PRINCIPAL_ID(N'AceReleaseRecorder')
        AND NOT (p.[class] = 1 AND p.[permission_name] = N'EXECUTE' AND p.[major_id] IN (
          OBJECT_ID(N'Ace.RecordSoftwareProductRelease'), OBJECT_ID(N'Ace.RecordReleaseSidecar'), OBJECT_ID(N'Ace.ReadReleaseSidecar')))
        AND p.[permission_name] <> N'CONNECT')
   OR EXISTS (SELECT 1 FROM sys.database_permissions WHERE [class] = 1 AND [major_id] IN (
      OBJECT_ID(N'Ace.SoftwareProductRelease'), OBJECT_ID(N'Ace.ReleaseSidecar'), OBJECT_ID(N'Ace.ReleaseSidecarComponent'),
      OBJECT_ID(N'Ace.SoftwareProductPublisherSource')))
    THROW 63765, N'Release registry permissions differ from the recorder role contract.', 1;

SELECT CASE WHEN @VerificationPhase = N'Before' THEN N'BeforeV6RS48' ELSE N'AfterV6RS48' END AS [FixturePhase];
