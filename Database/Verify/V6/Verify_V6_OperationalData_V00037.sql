/* Clone-only BeforeAfter verifier for the V6 operational-data boundary 00037 (V00035-V00037).
   Rehearsal contract: boundary 00037, kind BeforeAfter, phaseTag V6O37,
   sessionContextKey ATAP.V6Operational37.ExpectedCatalog.
   Before: the predecessor is exactly the 00034 baseline (7 rows, none of the 00037 objects), or the
           clone is already at 00037 (the rehearsal re-verifies a BeforeAfter boundary equal to its baseline).
   After:  the exact 10-row history and the exact Ace/AceAuth security surface after V00037:
           5 roles, the exact EXECUTE grants, nothing else on Ace/AceAuth, the exact object set,
           no EXECUTE AS, gateway signatures, triggers, seeds, and no SvcAceOutpost principal (Bill, 2026-11-29).
   Role membership is deployment configuration and is not asserted, except that SvcAceOutpost must be absent.
   The 00035-00037 checksums are the Get-FlywayMigrationChecksum pins in RehearsalBoundaries.json. */
SET NOCOUNT ON;
SET XACT_ABORT ON;
DECLARE @ExpectedCatalog nvarchar(128)=TRY_CONVERT(nvarchar(128),SESSION_CONTEXT(N'ATAP.V6Operational37.ExpectedCatalog'));
IF @ExpectedCatalog IS NULL OR DB_NAME() COLLATE Latin1_General_100_BIN2 <> @ExpectedCatalog COLLATE Latin1_General_100_BIN2
   OR @ExpectedCatalog NOT LIKE N'ATAPUtilities-rehearsal-%' OR DB_NAME() = N'ATAPUtilities'
   OR @@TRANCOUNT <> 0 OR @VerificationPhase IS NULL OR @VerificationPhase NOT IN (N'Before', N'After')
    THROW 63420, N'Explicit isolated V6 clone and a Before or After phase required.', 1;

DECLARE @History TABLE ([version] nvarchar(50) NOT NULL, [script] nvarchar(1000) NOT NULL, [checksum] int NOT NULL);
INSERT @History VALUES
      (N'00010',N'V00010__V6_Identity_And_Rule_Core.sql',1773073811),
      (N'00020',N'V00020__V6_ExpertSystem_Workflow_And_Materialization.sql',1668672970),
      (N'00030',N'V00030__V6_Tags_And_Dictionary.sql',-348804069),
      (N'00031',N'V00031__V6_Commander_Identity.sql',-1223118622),
      (N'00032',N'V00032__V6_Commander_VerifySignIn.sql',1478705407),
      (N'00033',N'V00033__V6_Commander_Procedure_Access.sql',-707619085),
      (N'00034',N'V00034__V6_Active_Account_Enrollment.sql',1271854570),
      (N'00035',N'V00035__V6_Ace_Device_Registry.sql',2066613905),
      (N'00036',N'V00036__V6_Ace_Device_Gateway.sql',393683781),
      (N'00037',N'V00037__V6_Ace_AISupervisor_Operational_Data.sql',-1947173913);
DECLARE @Actual TABLE ([version] nvarchar(50) NOT NULL, [script] nvarchar(1000) NOT NULL, [checksum] int NOT NULL);
IF OBJECT_ID(N'dbo.flyway_schema_history', N'U') IS NULL
   OR EXISTS (SELECT 1 FROM dbo.flyway_schema_history WHERE [success] IS NULL OR [success] <> 1 OR [type] <> N'SQL' OR [checksum] IS NULL)
    THROW 63421, N'Successful SQL history required.', 1;
INSERT @Actual SELECT [version],[script],[checksum] FROM dbo.flyway_schema_history;
DECLARE @AtTarget bit = CASE WHEN (SELECT COUNT_BIG(*) FROM @Actual) = 10
    AND NOT EXISTS (SELECT * FROM @History EXCEPT SELECT * FROM @Actual)
    AND NOT EXISTS (SELECT * FROM @Actual EXCEPT SELECT * FROM @History) THEN 1 ELSE 0 END;
DECLARE @AtPredecessor bit = CASE WHEN (SELECT COUNT_BIG(*) FROM @Actual) = 7
    AND NOT EXISTS (SELECT * FROM @History WHERE [version] <= N'00034' EXCEPT SELECT * FROM @Actual)
    AND NOT EXISTS (SELECT * FROM @Actual EXCEPT SELECT * FROM @History WHERE [version] <= N'00034') THEN 1 ELSE 0 END;

IF @VerificationPhase = N'Before'
BEGIN
    IF @AtTarget = 0 AND @AtPredecessor = 0
        THROW 63422, N'Before 00037 the history must be exactly the 00034 baseline (or already 00037).', 1;
    IF @AtPredecessor = 1 AND (OBJECT_ID(N'[Ace].[DeviceInstallation]') IS NOT NULL OR OBJECT_ID(N'[Ace].[AISupervisorExchange]') IS NOT NULL
        OR DATABASE_PRINCIPAL_ID(N'AceDeviceGateway') IS NOT NULL OR DATABASE_PRINCIPAL_ID(N'AceOperationalDataReader') IS NOT NULL)
        THROW 63423, N'A 00035-00037 object already exists on the 00034 predecessor.', 1;
    IF @AtPredecessor = 1
    BEGIN
        SELECT N'BeforeV6O37' AS FixturePhase;
        RETURN;
    END;
END
ELSE IF @AtTarget = 0
    THROW 63424, N'Exact ten-row successful V6 history/checksums required after 00037.', 1;

-- From here the clone is at 00037: the full post-state proof (also for a Before re-verification at 00037).
IF (SELECT COUNT_BIG(*) FROM sys.schemas WHERE [name] IN (N'Ace', N'AceAuth') AND [principal_id] = DATABASE_PRINCIPAL_ID(N'dbo')) <> 2
    THROW 63425, N'Schemas Ace and AceAuth must exist and be owned by dbo.', 1;

DECLARE @Roles TABLE ([name] sysname NOT NULL);
INSERT @Roles VALUES (N'AceCommander'), (N'AceCommanderAuthentication'), (N'AceActiveAccountEnrollment'), (N'AceDeviceGateway'), (N'AceOperationalDataReader');
IF (SELECT COUNT_BIG(*) FROM sys.database_principals AS p JOIN @Roles AS r ON r.[name] = p.[name]
    WHERE p.[type] = 'R' AND p.[is_fixed_role] = 0 AND p.[owning_principal_id] = DATABASE_PRINCIPAL_ID(N'dbo')) <> 5
    THROW 63426, N'The five Commander and gateway roles must exist as database roles owned by dbo.', 1;

DECLARE @Grants TABLE ([role] sysname NOT NULL, [class] tinyint NOT NULL, [schema] sysname NOT NULL, [object] sysname NOT NULL);
INSERT @Grants VALUES
      (N'AceCommander', 1, N'ATAPUtilities', N'ReadAceCommanderDatabaseBinding'),
      (N'AceCommander', 1, N'ATAPUtilities', N'ReadAceCommanderRuleKinds'),
      (N'AceCommanderAuthentication', 1, N'AceAuth', N'VerifySignIn'),
      (N'AceCommanderAuthentication', 1, N'Ace', N'ReadOrganizationEligibility'),
      (N'AceActiveAccountEnrollment', 1, N'AceAuth', N'SetPassword'),
      (N'AceDeviceGateway', 1, N'Ace', N'ResolveDeviceCaller'),
      (N'AceDeviceGateway', 1, N'Ace', N'RegisterDeviceDatabaseFile'),
      (N'AceDeviceGateway', 1, N'Ace', N'RecordRuntimeSession'),
      (N'AceDeviceGateway', 1, N'Ace', N'IngestAISupervisorExchange'),
      (N'AceDeviceGateway', 6, N'Ace', N'ExchangeTagRow'),
      (N'AceDeviceGateway', 6, N'Ace', N'AttemptRow'),
      (N'AceDeviceGateway', 6, N'Ace', N'UsageRow'),
      (N'AceDeviceGateway', 6, N'Ace', N'MetricRow'),
      (N'AceOperationalDataReader', 1, N'Ace', N'QueryAISupervisorExchangeTimeline'),
      (N'AceOperationalDataReader', 1, N'Ace', N'QueryAISupervisorTokenTimeline');
DECLARE @ActualRoleGrants TABLE ([role] sysname NULL, [class] tinyint NOT NULL, [schema] sysname NULL, [object] sysname NULL,
                                 [minor_id] int NOT NULL, [type] char(4) NOT NULL, [state] char(1) NOT NULL);
INSERT @ActualRoleGrants
SELECT gp.[name], dp.[class],
       CASE dp.[class] WHEN 1 THEN OBJECT_SCHEMA_NAME(dp.[major_id]) WHEN 6 THEN (SELECT SCHEMA_NAME(t.[schema_id]) FROM sys.types AS t WHERE t.[user_type_id] = dp.[major_id]) END,
       CASE dp.[class] WHEN 1 THEN OBJECT_NAME(dp.[major_id]) WHEN 6 THEN TYPE_NAME(dp.[major_id]) END,
       dp.[minor_id], dp.[type], dp.[state]
FROM sys.database_permissions AS dp
JOIN sys.database_principals AS gp ON gp.[principal_id] = dp.[grantee_principal_id]
JOIN @Roles AS r ON r.[name] = gp.[name];
IF (SELECT COUNT_BIG(*) FROM @ActualRoleGrants) <> 15
   OR EXISTS (SELECT 1 FROM @ActualRoleGrants WHERE [class] NOT IN (1, 6) OR [minor_id] <> 0 OR [type] <> 'EX' OR [state] <> 'G')
   OR EXISTS (SELECT [role],[class],[schema],[object] FROM @Grants EXCEPT SELECT [role],[class],[schema],[object] FROM @ActualRoleGrants)
   OR EXISTS (SELECT [role],[class],[schema],[object] FROM @ActualRoleGrants EXCEPT SELECT [role],[class],[schema],[object] FROM @Grants)
    THROW 63427, N'The roles must hold exactly the fifteen pinned EXECUTE grants.', 1;

-- No other permission on the Ace/AceAuth schemas, their objects or their types.
IF EXISTS (SELECT 1 FROM sys.database_permissions AS dp
           JOIN sys.database_principals AS gp ON gp.[principal_id] = dp.[grantee_principal_id]
           CROSS APPLY (SELECT CASE dp.[class] WHEN 3 THEN SCHEMA_NAME(dp.[major_id]) WHEN 1 THEN OBJECT_SCHEMA_NAME(dp.[major_id])
                               WHEN 6 THEN (SELECT SCHEMA_NAME(t.[schema_id]) FROM sys.types AS t WHERE t.[user_type_id] = dp.[major_id]) END AS [schema],
                               CASE dp.[class] WHEN 1 THEN OBJECT_NAME(dp.[major_id]) WHEN 6 THEN TYPE_NAME(dp.[major_id]) END AS [object]) AS x
           WHERE dp.[class] IN (1, 3, 6) AND x.[schema] IN (N'Ace', N'AceAuth')
             AND NOT EXISTS (SELECT 1 FROM @Grants AS g WHERE g.[role] = gp.[name] AND g.[class] = dp.[class]
                             AND g.[schema] = x.[schema] AND g.[object] = x.[object]
                             AND dp.[minor_id] = 0 AND dp.[type] = 'EX' AND dp.[state] = 'G'))
    THROW 63428, N'Unexpected permission on the Ace/AceAuth schemas, objects or types.', 1;

DECLARE @Objects TABLE ([schema] sysname NOT NULL, [name] sysname NOT NULL, [type] char(2) NOT NULL);
INSERT @Objects VALUES
      (N'Ace', N'User', 'U'), (N'Ace', N'UserInformation', 'U'), (N'Ace', N'UserSettings', 'U'),
      (N'Ace', N'UserPreferences', 'U'), (N'Ace', N'UserState', 'U'), (N'Ace', N'UserIdentityBinding', 'U'),
      (N'Ace', N'UserIdentityBindingState', 'U'), (N'Ace', N'OrganizationFactProvenance', 'U'),
      (N'Ace', N'OrganizationEntity', 'U'), (N'Ace', N'Person', 'U'), (N'Ace', N'Organization', 'U'),
      (N'Ace', N'Host', 'U'), (N'Ace', N'Membership', 'U'), (N'Ace', N'OrganizationLinkStatus', 'U'),
      (N'Ace', N'HostOrganizationLink', 'U'), (N'Ace', N'HostOrganizationLinkState', 'U'), (N'Ace', N'ActiveHostOrganizationLink', 'IF'),
      (N'Ace', N'TR_HostOrganizationLink_AppendOnly', 'TR'), (N'Ace', N'TR_HostOrganizationLinkState_AppendOnly', 'TR'),
      (N'Ace', N'Household', 'U'), (N'Ace', N'CombinedHouseholdLink', 'U'), (N'Ace', N'RoleScopeKind', 'U'),
      (N'Ace', N'Role', 'U'),
      (N'Ace', N'usp_GetDecryptedUserInformation', 'P'), (N'Ace', N'ReadOrganizationEligibility', 'P'),
      (N'AceAuth', N'UserCredential', 'U'), (N'AceAuth', N'SignInAttempt', 'U'), (N'AceAuth', N'SignInCounter', 'U'),
      (N'AceAuth', N'SignInEvent', 'U'), (N'AceAuth', N'SignInDeployment', 'U'),
      (N'AceAuth', N'ActiveEnrollmentProfile', 'U'), (N'AceAuth', N'ActiveEnrollment', 'U'),
      (N'AceAuth', N'CurrentActiveAccount', 'IF'), (N'AceAuth', N'EligibleSubject', 'IF'),
      (N'AceAuth', N'DecideSignIn', 'P'), (N'AceAuth', N'VerifySignIn', 'P'),
      (N'AceAuth', N'TR_SignInEvent_AppendOnly', 'TR'),
      (N'AceAuth', N'ConsumeActiveEnrollment', 'P'), (N'AceAuth', N'SetPassword', 'P'),
      -- V00035
      (N'Ace', N'DeploymentTier', 'U'), (N'Ace', N'HostService', 'U'), (N'Ace', N'DeviceInstallationStatus', 'U'), (N'Ace', N'DeviceInstallation', 'U'),
      (N'Ace', N'DeviceInstallationState', 'U'), (N'Ace', N'DeviceDatabaseFile', 'U'), (N'Ace', N'RuntimeSession', 'U'),
      -- V00036
      (N'Ace', N'DeviceInstallationCertificate', 'U'), (N'Ace', N'DeviceInstallationCertificateRevocation', 'U'),
      (N'Ace', N'TR_DeviceInstallationCertificate_AppendOnly', 'TR'), (N'Ace', N'TR_DeviceInstallationCertificateRevocation_AppendOnly', 'TR'),
      (N'Ace', N'RaiseDeviceCallerRefusal', 'P'),
      (N'Ace', N'DeviceIngestReceipt', 'U'), (N'Ace', N'TR_DeviceIngestReceipt_AppendOnly', 'TR'),
      (N'Ace', N'DeviceCallerBinding', 'IF'), (N'Ace', N'ResolveDeviceCaller', 'P'),
      (N'Ace', N'RegisterDeviceDatabaseFile', 'P'), (N'Ace', N'RecordRuntimeSession', 'P'),
      -- V00037
      (N'Ace', N'GatherContentTagNamespace', 'U'), (N'Ace', N'GatherContentSubmittedTag', 'U'),
      (N'Ace', N'AISupervisorExchange', 'U'), (N'Ace', N'AISupervisorPrompt', 'U'), (N'Ace', N'AISupervisorExchangeTag', 'U'),
      (N'Ace', N'AISupervisorAttempt', 'U'), (N'Ace', N'AISupervisorUsage', 'U'), (N'Ace', N'AISupervisorMetricCatalog', 'U'),
      (N'Ace', N'AISupervisorMetric', 'U'), (N'Ace', N'AgeOutRun', 'U'),
      (N'Ace', N'TR_AISupervisorExchange_NoUpdate', 'TR'), (N'Ace', N'TR_AISupervisorPrompt_NoUpdate', 'TR'),
      (N'Ace', N'TR_AISupervisorExchangeTag_NoUpdate', 'TR'), (N'Ace', N'TR_AISupervisorAttempt_NoUpdate', 'TR'),
      (N'Ace', N'TR_AISupervisorUsage_NoUpdate', 'TR'), (N'Ace', N'TR_AISupervisorMetric_NoUpdate', 'TR'),
      (N'Ace', N'IngestAISupervisorExchange', 'P'), (N'Ace', N'QueryAISupervisorExchangeTimeline', 'P'),
      (N'Ace', N'QueryAISupervisorTokenTimeline', 'P'), (N'Ace', N'AgeOutOperationalData', 'P');
DECLARE @ActualObjects TABLE ([schema] sysname NOT NULL, [name] sysname NOT NULL, [type] char(2) NOT NULL);
INSERT @ActualObjects
SELECT SCHEMA_NAME(o.[schema_id]), o.[name], o.[type]
FROM sys.objects AS o
WHERE SCHEMA_NAME(o.[schema_id]) IN (N'Ace', N'AceAuth') AND o.[type] IN ('U', 'V', 'P', 'PC', 'FN', 'IF', 'TF', 'FS', 'FT', 'TR', 'SN', 'SO');
IF EXISTS (SELECT * FROM @Objects EXCEPT SELECT * FROM @ActualObjects)
   OR EXISTS (SELECT * FROM @ActualObjects EXCEPT SELECT * FROM @Objects)
   OR (SELECT COUNT_BIG(*) FROM sys.table_types WHERE SCHEMA_NAME([schema_id]) IN (N'Ace', N'AceAuth')) <> 4
   OR TYPE_ID(N'Ace.ExchangeTagRow') IS NULL OR TYPE_ID(N'Ace.AttemptRow') IS NULL OR TYPE_ID(N'Ace.UsageRow') IS NULL OR TYPE_ID(N'Ace.MetricRow') IS NULL
    THROW 63429, N'The Ace/AceAuth object set differs from the V6 00037 surface.', 1;
IF EXISTS (SELECT 1 FROM sys.sql_modules AS m
           WHERE m.[execute_as_principal_id] IS NOT NULL
             AND (OBJECT_SCHEMA_NAME(m.[object_id]) IN (N'Ace', N'AceAuth')
                  OR m.[object_id] IN (OBJECT_ID(N'[ATAPUtilities].[ReadAceCommanderDatabaseBinding]'),
                                       OBJECT_ID(N'[ATAPUtilities].[ReadAceCommanderRuleKinds]'))))
    THROW 63430, N'A Commander or gateway module impersonates another principal (EXECUTE AS).', 1;

-- Gateway signatures: parameter names and order of the device-facing procedures.
DECLARE @Signature TABLE ([object] sysname NOT NULL, [names] nvarchar(max) NOT NULL);
INSERT @Signature VALUES
  (N'ResolveDeviceCaller', N'@CertificateSha256'),
  (N'RegisterDeviceDatabaseFile', N'@CertificateSha256,@DeviceInstallationId,@DeviceDatabaseFileId,@FileKindCode,@SoftwareProductCode,@SchemaVersionText'),
  (N'RecordRuntimeSession', N'@CertificateSha256,@DeviceInstallationId,@IdempotencyKey,@PayloadSha256,@RuntimeSessionId,@StartedAtUtc,@EndObservedAtUtc,@EndReasonCode'),
  (N'IngestAISupervisorExchange', N'@CertificateSha256,@DeviceInstallationId,@IdempotencyKey,@PayloadSha256,@SourceDeviceDatabaseFileId,@ExchangeId,@ExchangeIdempotencyKey,@CanonicalEnvelopeHash,@Harness,@HarnessVersion,@Provider,@Model,@ModelVersion,@Effort,@ConversationId,@SessionId,@CorrelationId,@EndpointClassification,@ConsentVersion,@StartedAtUtc,@RecordedAtUtc,@SanitizedPrompt,@PromptHash,@PromptClassificationCode,@PromptRecordedAtUtc,@Tags,@Attempts,@Usage,@Metrics');
IF EXISTS (SELECT 1 FROM @Signature AS s
           WHERE s.[names] <> ISNULL((SELECT STRING_AGG(pr.[name], N',') WITHIN GROUP (ORDER BY pr.[parameter_id])
                                      FROM sys.parameters AS pr WHERE pr.[object_id] = OBJECT_ID(N'[Ace].' + QUOTENAME(s.[object]))), N''))
    THROW 63431, N'A gateway procedure signature differs from the 00037 surface.', 1;

-- Triggers.
IF EXISTS (SELECT 1 FROM sys.triggers WHERE OBJECT_SCHEMA_NAME([object_id]) = N'Ace' AND ([is_disabled] = 1 OR [is_instead_of_trigger] = 1))
   OR (SELECT COUNT_BIG(*) FROM sys.trigger_events AS te JOIN sys.triggers AS t ON t.[object_id] = te.[object_id]
       WHERE OBJECT_SCHEMA_NAME(t.[object_id]) = N'Ace' AND te.[type_desc] = N'UPDATE') <> 11
   OR (SELECT COUNT_BIG(*) FROM sys.trigger_events AS te JOIN sys.triggers AS t ON t.[object_id] = te.[object_id]
       WHERE OBJECT_SCHEMA_NAME(t.[object_id]) = N'Ace' AND te.[type_desc] = N'DELETE'
         AND t.[parent_id] IN (OBJECT_ID(N'[Ace].[HostOrganizationLink]'), OBJECT_ID(N'[Ace].[HostOrganizationLinkState]'),
                               OBJECT_ID(N'[Ace].[DeviceInstallationCertificate]'), OBJECT_ID(N'[Ace].[DeviceInstallationCertificateRevocation]'))) <> 4
   OR EXISTS (SELECT 1 FROM sys.trigger_events AS te JOIN sys.triggers AS t ON t.[object_id] = te.[object_id]
              WHERE OBJECT_SCHEMA_NAME(t.[object_id]) = N'Ace' AND te.[type_desc] NOT IN (N'UPDATE', N'DELETE'))
   OR EXISTS (SELECT 1 FROM sys.trigger_events AS te JOIN sys.triggers AS t ON t.[object_id] = te.[object_id]
              WHERE OBJECT_SCHEMA_NAME(t.[object_id]) = N'Ace' AND te.[type_desc] = N'DELETE'
                AND t.[parent_id] NOT IN (OBJECT_ID(N'[Ace].[HostOrganizationLink]'), OBJECT_ID(N'[Ace].[HostOrganizationLinkState]'),
                                          OBJECT_ID(N'[Ace].[DeviceInstallationCertificate]'), OBJECT_ID(N'[Ace].[DeviceInstallationCertificateRevocation]')))
    THROW 63432, N'The eleven Ace triggers must be enabled AFTER UPDATE (and DELETE for the two host-link and two certificate triggers) only.', 1;

-- Seeds.
IF (SELECT COUNT_BIG(*) FROM [Ace].[AISupervisorMetricCatalog]) <> 12
   OR NOT EXISTS (SELECT 1 FROM [Ace].[GatherContentTagNamespace] WHERE [TagNamespaceId] = 'f037455a-ce98-4d9f-8f30-3d8bcc04f6cc' AND [NamespaceCode] = N'aisupervisor-classified' AND [AcceptsDeviceUpload] = 1)
   OR (SELECT COUNT_BIG(*) FROM [Ace].[GatherContentTagNamespace]) <> 1
   OR (SELECT COUNT_BIG(*) FROM [Ace].[DeviceInstallationStatus]) <> 7
   OR (SELECT COUNT_BIG(*) FROM [Ace].[DeviceInstallationStatus] WHERE [AcceptsUploads] = 1) <> 1
   OR (SELECT COUNT_BIG(*) FROM [Ace].[DeploymentTier]) <> 5
   OR (SELECT COUNT_BIG(*) FROM [Ace].[OrganizationLinkStatus]) <> 3
   OR (SELECT COUNT_BIG(*) FROM [ATAPUtilities].[EntityType] WHERE [EntityTypeId] IN ('548e06d9-4619-46d6-8729-281b0bffe7d3',
        'e63c1ba9-0e34-425f-9a63-f78316987137', 'b1c7040c-0e48-4fe0-ad7a-169cf7a73192', 'c086a319-9bd5-43fe-9f53-175e42b8d22d')) <> 4
    THROW 63433, N'The 00037 seed rows differ.', 1;

-- SvcAceOutpost has no database principal on V6 (Bill, 2026-11-29).
IF EXISTS (SELECT 1 FROM sys.database_principals
           WHERE SUSER_SNAME([sid]) = N'UTAT022\SvcAceOutpost' OR [name] LIKE N'%SvcAceOutpost%')
    THROW 63434, N'SvcAceOutpost must have no user on a V6 database.', 1;

SELECT CASE @VerificationPhase WHEN N'Before' THEN N'BeforeV6O37' ELSE N'AfterV6O37' END AS FixturePhase;
