/* Read-only verifier for the device claim rejection and pickup license boundary. */
SET NOCOUNT ON;
DECLARE @ExpectedCatalog nvarchar(128) =
    TRY_CONVERT(nvarchar(128), SESSION_CONTEXT(N'ATAP.V6DeviceClaimRejection49.ExpectedCatalog'));
IF @ExpectedCatalog IS NULL OR @ExpectedCatalog NOT LIKE N'ATAPUtilities-rehearsal-%'
   OR DB_NAME() COLLATE Latin1_General_100_BIN2 <> @ExpectedCatalog COLLATE Latin1_General_100_BIN2
   OR @@TRANCOUNT <> 0 OR @VerificationPhase IS NULL OR @VerificationPhase NOT IN (N'Before', N'After')
    THROW 63772, N'An explicit isolated catalog and a verification phase are required.', 1;

IF NOT EXISTS (SELECT 1 FROM [dbo].[flyway_schema_history] WHERE [version] = N'00048' AND [success] = 1
    AND [script] = N'V00048__V6_Ace_Release_Sidecar_Registry.sql' AND [checksum] = -828844519)
    THROW 63773, N'The V00048 release registry predecessor is required.', 1;

IF NOT EXISTS (SELECT 1 FROM [dbo].[flyway_schema_history] WHERE [version] = N'00049')
BEGIN
    IF @VerificationPhase <> N'Before' OR OBJECT_ID(N'Ace.DeviceRegistrationClaimRejection') IS NOT NULL
       OR OBJECT_ID(N'Ace.RejectClaimedDevice') IS NOT NULL OR OBJECT_ID(N'Ace.ReadDevicePickupLicense') IS NOT NULL
        THROW 63774, N'The predecessor already exposes a claim rejection or pickup license surface.', 1;
    SELECT N'BeforeV6DR49' AS [FixturePhase];
    RETURN;
END;

IF NOT EXISTS (SELECT 1 FROM [dbo].[flyway_schema_history] WHERE [version] = N'00049' AND [success] = 1
    AND [script] = N'V00049__V6_Ace_Device_Claim_Reject_And_Pickup_License.sql' AND [checksum] = -470680439)
    THROW 63775, N'The V00049 claim rejection history is missing.', 1;

-- AceDeviceGateway holds EXECUTE on both procedures; no one holds direct rights on the rejection table.
IF OBJECT_ID(N'Ace.DeviceRegistrationClaimRejection', N'U') IS NULL
   OR OBJECT_ID(N'Ace.RejectClaimedDevice', N'P') IS NULL OR OBJECT_ID(N'Ace.ReadDevicePickupLicense', N'P') IS NULL
   OR NOT EXISTS (SELECT 1 FROM sys.triggers WHERE [is_disabled] = 0
        AND [object_id] = OBJECT_ID(N'Ace.TR_DeviceRegistrationClaimRejection_NoUpdate'))
   OR (SELECT COUNT(*) FROM sys.database_permissions AS p
       WHERE p.[grantee_principal_id] = DATABASE_PRINCIPAL_ID(N'AceDeviceGateway') AND p.[class] = 1
         AND p.[permission_name] = N'EXECUTE' AND p.[state] = 'G' AND p.[major_id] IN (
           OBJECT_ID(N'Ace.RejectClaimedDevice'), OBJECT_ID(N'Ace.ReadDevicePickupLicense'))) <> 2
   OR EXISTS (SELECT 1 FROM sys.database_permissions WHERE [class] = 1
       AND [major_id] = OBJECT_ID(N'Ace.DeviceRegistrationClaimRejection'))
    THROW 63776, N'The claim rejection table, procedures, trigger or permissions differ.', 1;

SELECT CASE WHEN @VerificationPhase = N'Before' THEN N'BeforeV6DR49' ELSE N'AfterV6DR49' END AS [FixturePhase];
