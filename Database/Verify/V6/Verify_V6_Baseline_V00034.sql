/* Clone-only After-phase verifier for the V6 baseline boundary 00034 (V00010-V00034).
   Rehearsal contract: Database/Verify/RehearsalBoundaries.json (schemaVersion 2, lineage V6,
   boundary 00034, kind Baseline, sessionContextKey ATAP.V6Baseline34.ExpectedCatalog).
   Runs on the rehearsal's dedicated verifier session after validate/migrate/validate to 00034,
   or as re-verification of a clone that was already at 00034. Read-only: no product writes.

   Proves the exact Commander security surface that V00031-V00034 create:
     1. the exact seven-row successful V6 history (script, Flyway checksum, type SQL);
     2. schemas Ace and AceAuth owned by dbo;
     3. roles AceCommander, AceCommanderAuthentication, AceActiveAccountEnrollment: database
        roles owned by dbo, holding exactly the five EXECUTE grants below and nothing else;
     4. no other permission row (any grantee, GRANT or DENY) on the Ace/AceAuth schemas or on any
        object in them;
     5. the exact table and module sets of Ace and AceAuth, and the two ATAPUtilities Commander
        readers, with no EXECUTE AS impersonation on any of those modules;
     6. the exact parameter signatures of the five externally granted procedures;
     7. the append-only sign-in trigger enabled as AFTER DELETE, UPDATE.
   Role membership is deployment configuration, not migration output, and is not asserted.
   The history pins match Get-FlywayMigrationChecksum over Database/Flyway/SQL; the contract
   tests prove that, and this file's SHA-256 is pinned in the contract. */
SET NOCOUNT ON;
SET XACT_ABORT ON;
DECLARE @ExpectedCatalog nvarchar(128)=TRY_CONVERT(nvarchar(128),SESSION_CONTEXT(N'ATAP.V6Baseline34.ExpectedCatalog'));
IF @ExpectedCatalog IS NULL OR DB_NAME() COLLATE Latin1_General_100_BIN2 <> @ExpectedCatalog COLLATE Latin1_General_100_BIN2
   OR @ExpectedCatalog NOT LIKE N'ATAPUtilities-rehearsal-%' OR DB_NAME() = N'ATAPUtilities'
   OR @@TRANCOUNT <> 0 OR @VerificationPhase IS NULL OR @VerificationPhase <> N'After'
    THROW 63410, N'Explicit isolated V6 baseline clone and After phase required.', 1;

-- 1. Exact V6 history.
DECLARE @History TABLE ([version] nvarchar(50) NOT NULL, [script] nvarchar(1000) NOT NULL, [checksum] int NOT NULL);
INSERT @History VALUES
      (N'00010',N'V00010__V6_Identity_And_Rule_Core.sql',1773073811),
      (N'00020',N'V00020__V6_ExpertSystem_Workflow_And_Materialization.sql',1668672970),
      (N'00030',N'V00030__V6_Tags_And_Dictionary.sql',-348804069),
      (N'00031',N'V00031__V6_Commander_Identity.sql',-1223118622),
      (N'00032',N'V00032__V6_Commander_VerifySignIn.sql',1478705407),
      (N'00033',N'V00033__V6_Commander_Procedure_Access.sql',-707619085),
      (N'00034',N'V00034__V6_Active_Account_Enrollment.sql',1271854570);
IF OBJECT_ID(N'dbo.flyway_schema_history', N'U') IS NULL
   OR (SELECT COUNT_BIG(*) FROM dbo.flyway_schema_history) <> 7
   OR EXISTS (SELECT 1 FROM dbo.flyway_schema_history WHERE [success] IS NULL OR [success] <> 1 OR [type] <> N'SQL')
   OR EXISTS (SELECT [version],[script],[checksum] FROM @History
              EXCEPT SELECT [version],[script],[checksum] FROM dbo.flyway_schema_history)
   OR EXISTS (SELECT [version],[script],[checksum] FROM dbo.flyway_schema_history
              EXCEPT SELECT [version],[script],[checksum] FROM @History)
    THROW 63411, N'Exact seven-row successful V6 history/checksums required.', 1;

-- 2. Schemas.
IF (SELECT COUNT_BIG(*) FROM sys.schemas
    WHERE [name] IN (N'Ace', N'AceAuth') AND [principal_id] = DATABASE_PRINCIPAL_ID(N'dbo')) <> 2
    THROW 63412, N'Schemas Ace and AceAuth must exist and be owned by dbo.', 1;

-- 3. Roles and their exact grants.
DECLARE @Roles TABLE ([name] sysname NOT NULL);
INSERT @Roles VALUES (N'AceCommander'), (N'AceCommanderAuthentication'), (N'AceActiveAccountEnrollment');
IF (SELECT COUNT_BIG(*) FROM sys.database_principals AS p JOIN @Roles AS r ON r.[name] = p.[name]
    WHERE p.[type] = 'R' AND p.[is_fixed_role] = 0 AND p.[owning_principal_id] = DATABASE_PRINCIPAL_ID(N'dbo')) <> 3
    THROW 63413, N'Commander roles must exist as database roles owned by dbo.', 1;
DECLARE @Grants TABLE ([role] sysname NOT NULL, [schema] sysname NOT NULL, [object] sysname NOT NULL);
INSERT @Grants VALUES
      (N'AceCommander', N'ATAPUtilities', N'ReadAceCommanderDatabaseBinding'),
      (N'AceCommander', N'ATAPUtilities', N'ReadAceCommanderRuleKinds'),
      (N'AceCommanderAuthentication', N'AceAuth', N'VerifySignIn'),
      (N'AceCommanderAuthentication', N'Ace', N'ReadOrganizationEligibility'),
      (N'AceActiveAccountEnrollment', N'AceAuth', N'SetPassword');
DECLARE @ActualRoleGrants TABLE ([role] sysname NULL, [class] tinyint NOT NULL, [schema] sysname NULL, [object] sysname NULL,
                                 [minor_id] int NOT NULL, [type] char(4) NOT NULL, [state] char(1) NOT NULL);
INSERT @ActualRoleGrants
SELECT gp.[name], dp.[class], OBJECT_SCHEMA_NAME(dp.[major_id]), OBJECT_NAME(dp.[major_id]), dp.[minor_id], dp.[type], dp.[state]
FROM sys.database_permissions AS dp
JOIN sys.database_principals AS gp ON gp.[principal_id] = dp.[grantee_principal_id]
JOIN @Roles AS r ON r.[name] = gp.[name];
IF (SELECT COUNT_BIG(*) FROM @ActualRoleGrants) <> 5
   OR EXISTS (SELECT 1 FROM @ActualRoleGrants WHERE [class] <> 1 OR [minor_id] <> 0 OR [type] <> 'EX' OR [state] <> 'G')
   OR EXISTS (SELECT [role],[schema],[object] FROM @Grants EXCEPT SELECT [role],[schema],[object] FROM @ActualRoleGrants)
   OR EXISTS (SELECT [role],[schema],[object] FROM @ActualRoleGrants EXCEPT SELECT [role],[schema],[object] FROM @Grants)
    THROW 63414, N'Commander roles must hold exactly the five pinned EXECUTE grants.', 1;

-- 4. No other permission on the Commander schemas or their objects.
IF EXISTS (SELECT 1 FROM sys.database_permissions AS dp
           JOIN sys.database_principals AS gp ON gp.[principal_id] = dp.[grantee_principal_id]
           WHERE ((dp.[class] = 3 AND SCHEMA_NAME(dp.[major_id]) IN (N'Ace', N'AceAuth'))
                  OR (dp.[class] = 1 AND OBJECT_SCHEMA_NAME(dp.[major_id]) IN (N'Ace', N'AceAuth')))
             AND NOT (gp.[name] IN (SELECT [role] FROM @Grants)
                      AND dp.[class] = 1 AND dp.[minor_id] = 0 AND dp.[type] = 'EX' AND dp.[state] = 'G'
                      AND EXISTS (SELECT 1 FROM @Grants AS g
                                  WHERE g.[role] = gp.[name] AND g.[schema] = OBJECT_SCHEMA_NAME(dp.[major_id])
                                    AND g.[object] = OBJECT_NAME(dp.[major_id]))))
    THROW 63415, N'Unexpected permission on the Ace/AceAuth schemas or their objects.', 1;

-- 5. Exact table and module sets.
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
      (N'AceAuth', N'ConsumeActiveEnrollment', 'P'), (N'AceAuth', N'SetPassword', 'P');
DECLARE @ActualObjects TABLE ([schema] sysname NOT NULL, [name] sysname NOT NULL, [type] char(2) NOT NULL);
INSERT @ActualObjects
SELECT SCHEMA_NAME(o.[schema_id]), o.[name], o.[type]
FROM sys.objects AS o
WHERE SCHEMA_NAME(o.[schema_id]) IN (N'Ace', N'AceAuth') AND o.[type] IN ('U', 'V', 'P', 'PC', 'FN', 'IF', 'TF', 'FS', 'FT', 'TR', 'SN', 'SO');
IF EXISTS (SELECT * FROM @Objects EXCEPT SELECT * FROM @ActualObjects)
   OR EXISTS (SELECT * FROM @ActualObjects EXCEPT SELECT * FROM @Objects)
   OR OBJECT_ID(N'[ATAPUtilities].[ReadAceCommanderDatabaseBinding]', N'P') IS NULL
   OR OBJECT_ID(N'[ATAPUtilities].[ReadAceCommanderRuleKinds]', N'P') IS NULL
    THROW 63416, N'The Commander table/module set differs from the V6 baseline.', 1;
IF EXISTS (SELECT 1 FROM sys.sql_modules AS m
           WHERE m.[execute_as_principal_id] IS NOT NULL
             AND (OBJECT_SCHEMA_NAME(m.[object_id]) IN (N'Ace', N'AceAuth')
                  OR m.[object_id] IN (OBJECT_ID(N'[ATAPUtilities].[ReadAceCommanderDatabaseBinding]'),
                                       OBJECT_ID(N'[ATAPUtilities].[ReadAceCommanderRuleKinds]'))))
    THROW 63417, N'A Commander module impersonates another principal (EXECUTE AS).', 1;

-- 6. Exact signatures of the externally granted procedures.
DECLARE @Parameters TABLE ([schema] sysname NOT NULL, [object] sysname NOT NULL, [parameter_id] int NOT NULL,
                           [name] sysname NOT NULL, [type] sysname NOT NULL, [max_length] smallint NOT NULL,
                           [scale] tinyint NOT NULL, [is_output] bit NOT NULL);
INSERT @Parameters VALUES
      (N'AceAuth', N'VerifySignIn', 1, N'@Phase', N'varchar', 8, 0, 0),
      (N'AceAuth', N'VerifySignIn', 2, N'@ExpectedGeneration', N'uniqueidentifier', 16, 0, 0),
      (N'AceAuth', N'VerifySignIn', 3, N'@PresentationBinding', N'varbinary', 32, 0, 0),
      (N'AceAuth', N'VerifySignIn', 4, N'@HostId', N'uniqueidentifier', 16, 0, 0),
      (N'AceAuth', N'VerifySignIn', 5, N'@EndUserSid', N'nvarchar', 368, 0, 0),
      (N'AceAuth', N'VerifySignIn', 6, N'@ObservationReference', N'nvarchar', 1024, 0, 0),
      (N'AceAuth', N'VerifySignIn', 7, N'@RequestNonce', N'uniqueidentifier', 16, 0, 0),
      (N'AceAuth', N'VerifySignIn', 8, N'@EmailLookupKey', N'varbinary', 32, 0, 0),
      (N'AceAuth', N'VerifySignIn', 9, N'@AttemptId', N'uniqueidentifier', 16, 0, 0),
      (N'AceAuth', N'VerifySignIn', 10, N'@Verdict', N'tinyint', 1, 0, 0),
      (N'Ace', N'ReadOrganizationEligibility', 1, N'@UserId', N'uniqueidentifier', 16, 0, 0),
      (N'Ace', N'ReadOrganizationEligibility', 2, N'@HostId', N'uniqueidentifier', 16, 0, 0),
      (N'Ace', N'ReadOrganizationEligibility', 3, N'@SecurityIdentifier', N'nvarchar', 368, 0, 0),
      (N'Ace', N'ReadOrganizationEligibility', 4, N'@EffectiveAtUtc', N'datetime2', 8, 7, 0),
      (N'Ace', N'ReadOrganizationEligibility', 5, N'@CommittedAttemptId', N'uniqueidentifier', 16, 0, 0),
      (N'Ace', N'ReadOrganizationEligibility', 6, N'@ExpectedGeneration', N'uniqueidentifier', 16, 0, 0),
      (N'Ace', N'ReadOrganizationEligibility', 7, N'@PresentationBinding', N'varbinary', 32, 0, 0),
      (N'Ace', N'ReadOrganizationEligibility', 8, N'@ObservationReference', N'nvarchar', 1024, 0, 0),
      (N'AceAuth', N'SetPassword', 1, N'@RequestId', N'uniqueidentifier', 16, 0, 0),
      (N'AceAuth', N'SetPassword', 2, N'@ClaimProof', N'varbinary', -1, 0, 0),
      (N'AceAuth', N'SetPassword', 3, N'@PasswordHash', N'varchar', -1, 0, 0),
      (N'AceAuth', N'SetPassword', 4, N'@EmailLookupKey', N'varbinary', -1, 0, 0),
      (N'AceAuth', N'SetPassword', 5, N'@PepperKeyVersion', N'tinyint', 1, 0, 0);
DECLARE @ActualParameters TABLE ([schema] sysname NOT NULL, [object] sysname NOT NULL, [parameter_id] int NOT NULL,
                                 [name] sysname NOT NULL, [type] sysname NOT NULL, [max_length] smallint NOT NULL,
                                 [scale] tinyint NOT NULL, [is_output] bit NOT NULL);
INSERT @ActualParameters
SELECT OBJECT_SCHEMA_NAME(pr.[object_id]), OBJECT_NAME(pr.[object_id]), pr.[parameter_id], pr.[name],
       TYPE_NAME(pr.[user_type_id]), pr.[max_length], pr.[scale], pr.[is_output]
FROM sys.parameters AS pr
WHERE pr.[object_id] IN (OBJECT_ID(N'[AceAuth].[VerifySignIn]'), OBJECT_ID(N'[Ace].[ReadOrganizationEligibility]'),
                         OBJECT_ID(N'[AceAuth].[SetPassword]'), OBJECT_ID(N'[ATAPUtilities].[ReadAceCommanderDatabaseBinding]'),
                         OBJECT_ID(N'[ATAPUtilities].[ReadAceCommanderRuleKinds]'));
IF EXISTS (SELECT * FROM @Parameters EXCEPT SELECT * FROM @ActualParameters)
   OR EXISTS (SELECT * FROM @ActualParameters EXCEPT SELECT * FROM @Parameters)
    THROW 63418, N'A granted Commander procedure signature differs from the V6 baseline.', 1;

-- 7. Append-only sign-in trigger.
IF NOT EXISTS (SELECT 1 FROM sys.triggers
               WHERE [object_id] = OBJECT_ID(N'[AceAuth].[TR_SignInEvent_AppendOnly]')
                 AND [parent_id] = OBJECT_ID(N'[AceAuth].[SignInEvent]')
                 AND [is_disabled] = 0 AND [is_instead_of_trigger] = 0)
   OR (SELECT COUNT_BIG(*) FROM sys.trigger_events
       WHERE [object_id] = OBJECT_ID(N'[AceAuth].[TR_SignInEvent_AppendOnly]')) <> 2
   OR (SELECT COUNT_BIG(*) FROM sys.trigger_events
       WHERE [object_id] = OBJECT_ID(N'[AceAuth].[TR_SignInEvent_AppendOnly]')
         AND [type_desc] IN (N'DELETE', N'UPDATE') AND [is_first] = 0 AND [is_last] = 0) <> 2
    THROW 63419, N'The append-only sign-in trigger must be enabled AFTER DELETE, UPDATE.', 1;

-- 8. V6 rebaseline (2026-11-30): the host-organization link's status seed and its two append-only triggers.
IF (SELECT COUNT_BIG(*) FROM [Ace].[OrganizationLinkStatus]) <> 3
   OR (SELECT COUNT_BIG(*) FROM [Ace].[OrganizationLinkStatus] WHERE [StatusCode] IN ('Planned', 'Active', 'Retired')) <> 3
   OR (SELECT COUNT_BIG(*) FROM sys.trigger_events AS te JOIN sys.triggers AS t ON t.[object_id] = te.[object_id]
       WHERE t.[parent_id] IN (OBJECT_ID(N'[Ace].[HostOrganizationLink]'), OBJECT_ID(N'[Ace].[HostOrganizationLinkState]'))
         AND t.[is_disabled] = 0 AND t.[is_instead_of_trigger] = 0 AND te.[type_desc] IN (N'DELETE', N'UPDATE')) <> 4
    THROW 63435, N'The host-organization link seed or its append-only triggers differ from the V6 baseline.', 1;

SELECT N'AfterV6B' AS FixturePhase;
