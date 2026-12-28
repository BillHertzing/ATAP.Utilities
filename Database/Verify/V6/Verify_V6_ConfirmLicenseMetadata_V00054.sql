/* Read-only boundary V6CL54. The rehearsal caller supplies the catalog and verification phase. */
SET NOCOUNT ON;
DECLARE @catalog nvarchar(128) =
    TRY_CONVERT(nvarchar(128), SESSION_CONTEXT(N'ATAP.V6ConfirmLicenseMetadata54.ExpectedCatalog'));
IF @catalog IS NULL OR @catalog NOT LIKE N'ATAPUtilities-rehearsal-%'
   OR DB_NAME() COLLATE Latin1_General_100_BIN2 <> @catalog COLLATE Latin1_General_100_BIN2
   OR @@TRANCOUNT <> 0 OR @VerificationPhase IS NULL OR @VerificationPhase NOT IN (N'Before', N'After')
    THROW 61853, N'An explicit isolated catalog and verification phase are required.', 1;

IF NOT EXISTS (SELECT 1 FROM dbo.flyway_schema_history WHERE [version] = N'00053' AND [success] = 1
    AND [script] = N'V00053__V6_Ace_Claim_Code_Generation.sql' AND [checksum] = -428628516)
    THROW 61854, N'The pinned V00053 predecessor is missing.', 1;

DECLARE @confirmation int = OBJECT_ID(N'Ace.ConfirmDeviceLicense', N'P');
DECLARE @status int = OBJECT_ID(N'Ace.GetDeviceRegistrationStatus', N'P');
DECLARE @role int = DATABASE_PRINCIPAL_ID(N'AceDeviceGateway');
IF @confirmation IS NULL OR @status IS NULL OR @role IS NULL
   OR (SELECT COUNT(*) FROM sys.database_permissions WHERE [class] = 1 AND [major_id] IN (@confirmation, @status)
       AND [minor_id] = 0 AND [grantee_principal_id] = @role AND [permission_name] = N'EXECUTE' AND [state] = 'G') <> 2
    THROW 61855, N'A procedure or its existing gateway permission is missing.', 1;

DECLARE @projection TABLE (ObjectId int, ColumnOrdinal int, Name sysname, TypeName nvarchar(256), ErrorNumber int);
INSERT @projection
SELECT t.ObjectId, c.column_ordinal, c.[name], c.system_type_name, c.error_number
FROM (VALUES (@confirmation), (@status)) AS t(ObjectId)
CROSS APPLY sys.dm_exec_describe_first_result_set_for_object(t.ObjectId, 0) AS c;

IF EXISTS (SELECT 1 FROM @projection WHERE ErrorNumber IS NOT NULL OR Name IN (N'ClaimCodeHmac', N'ClaimCode', N'LicenseBlob'))
   OR NOT EXISTS (SELECT 1 FROM @projection WHERE ObjectId = @status AND ColumnOrdinal = 10 AND Name = N'RegistrationId'
                  AND TypeName = N'uniqueidentifier')
    THROW 61856, N'The existing generation and sensitive-data projection contract has changed.', 1;

DECLARE @expected TABLE (ObjectId int, ColumnOrdinal int, Name sysname, TypeName nvarchar(256));
INSERT @expected VALUES
    (@confirmation, 7, N'LicenseExpiresAtUtc', N'datetime2(7)'),
    (@confirmation, 8, N'LicenseTierName', N'nvarchar(64)'),
    (@confirmation, 9, N'LicenseTierCode', N'varchar(16)'),
    (@status, 11, N'DevicePublicKeySha256', N'binary(32)');

/* The same package can be rehearsed on an already migrated clone. Verify its full post-state in both phases. */
IF @VerificationPhase = N'Before' AND NOT EXISTS (SELECT 1 FROM dbo.flyway_schema_history WHERE [version] = N'00054')
BEGIN
    IF EXISTS (SELECT 1 FROM @expected AS x JOIN @projection AS p ON p.ObjectId = x.ObjectId AND p.Name = x.Name)
       OR (SELECT COUNT(*) FROM @projection WHERE ObjectId = @confirmation) <> 6
       OR (SELECT COUNT(*) FROM @projection WHERE ObjectId = @status) <> 10
        THROW 61857, N'The predecessor already exposes the new projection or has the wrong shape.', 1;
    SELECT N'BeforeV6CL54' AS [FixturePhase];
    RETURN;
END;

IF NOT EXISTS (SELECT 1 FROM dbo.flyway_schema_history WHERE [version] = N'00054' AND [success] = 1 AND [checksum] = 1198266095
               AND [script] = N'V00054__V6_Ace_Confirm_License_Metadata.sql')
   OR EXISTS (SELECT ObjectId, ColumnOrdinal, Name, TypeName FROM @expected
              EXCEPT SELECT ObjectId, ColumnOrdinal, Name, TypeName FROM @projection)
   OR (SELECT COUNT(*) FROM @projection WHERE ObjectId = @confirmation) <> 9
   OR (SELECT COUNT(*) FROM @projection WHERE ObjectId = @status) <> 11
    THROW 61858, N'V00054 or its authoritative metadata projection is missing.', 1;

SELECT @VerificationPhase + N'V6CL54' AS [FixturePhase];
