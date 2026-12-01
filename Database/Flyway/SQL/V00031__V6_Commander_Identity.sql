CREATE TABLE [ATAPUtilities].[OrganizationFactProvenance] (
        [PhiloteId] uniqueidentifier NOT NULL PRIMARY KEY
            REFERENCES [ATAPUtilities].[Philote] ([PhiloteId]),
        [PrincipalId] uniqueidentifier NOT NULL,
        [SourceReference] nvarchar(512) NOT NULL,
        [OccurredAtUtc] datetime2(7) NOT NULL,
        [RecordedAtUtc] datetime2(7) NOT NULL,
        [OriginKind] varchar(16) COLLATE Latin1_General_100_BIN2 NOT NULL,
        [TemplateId] uniqueidentifier NULL,
        [TemplateRevision] nvarchar(64) NULL,
        [TemplateSchemaVersion] nvarchar(64) NULL,
        [TemplateVocabularyVersion] nvarchar(64) NULL,
        [TemplateContentHash] binary(32) NULL,
        CONSTRAINT [CK_Shared_OrgFact_Provenance] CHECK (
            [PrincipalId] <> '00000000-0000-0000-0000-000000000000'
            AND LEN([SourceReference]) > 0 AND [OccurredAtUtc] <= [RecordedAtUtc]),
        CONSTRAINT [CK_Shared_OrgFact_Lineage] CHECK (
            ([OriginKind] = 'Manual' AND [TemplateId] IS NULL AND [TemplateRevision] IS NULL
             AND [TemplateSchemaVersion] IS NULL AND [TemplateVocabularyVersion] IS NULL
             AND [TemplateContentHash] IS NULL)
            OR ([OriginKind] = 'Template' AND [TemplateId] IS NOT NULL
             AND [TemplateId] <> '00000000-0000-0000-0000-000000000000'
             AND [TemplateRevision] IS NOT NULL AND LEN([TemplateRevision]) > 0
             AND [TemplateSchemaVersion] IS NOT NULL AND LEN([TemplateSchemaVersion]) > 0
             AND [TemplateVocabularyVersion] IS NOT NULL AND LEN([TemplateVocabularyVersion]) > 0
             AND [TemplateContentHash] IS NOT NULL))
    );
GO
CREATE TABLE [ATAPUtilities].[OrganizationEntity] (
        [EntityId] uniqueidentifier NOT NULL PRIMARY KEY
            REFERENCES [ATAPUtilities].[OrganizationFactProvenance] ([PhiloteId]),
        [EntityTypeCode] varchar(32) COLLATE Latin1_General_100_BIN2 NOT NULL,
        CONSTRAINT [Shared_UQ_OrgEntity_Type] UNIQUE ([EntityId], [EntityTypeCode]),
        CONSTRAINT [Shared_CK_OrgEntity_Type] CHECK ([EntityTypeCode] IN ('Person','Household','Organization','Host','Project')),
        CONSTRAINT [Shared_CK_OrgEntity_Nonempty] CHECK ([EntityId] <> '00000000-0000-0000-0000-000000000000')
    );

CREATE TABLE [ATAPUtilities].[Person] (
        [PersonId] uniqueidentifier NOT NULL PRIMARY KEY,
        [EntityTypeCode] AS (CAST('Person' AS varchar(32)) COLLATE Latin1_General_100_BIN2) PERSISTED,
        [DisplayName] nvarchar(256) NOT NULL,
        [ClaimStatusCode] varchar(16) COLLATE Latin1_General_100_BIN2 NOT NULL,
        CONSTRAINT [Shared_FK_Person_Entity] FOREIGN KEY ([PersonId], [EntityTypeCode])
            REFERENCES [ATAPUtilities].[OrganizationEntity] ([EntityId], [EntityTypeCode]),
        CONSTRAINT [Shared_CK_Person_DisplayName] CHECK (LEN([DisplayName]) > 0),
        CONSTRAINT [Shared_CK_Person_Claim] CHECK ([ClaimStatusCode] IN ('Self','Placeholder','Invited','Claimed')),
        CONSTRAINT [Shared_CK_Person_NotGuest] CHECK (
            [PersonId] <> '3a7f1b9e-4c2d-4e8f-a5b6-7c8d9e0f1a2b'
            AND [PersonId] <> '5d2e8f3c-1a7b-4c9d-b4e5-6f7a8b9c0d1e')
    );

CREATE TABLE [ATAPUtilities].[Organization] (
        [OrganizationId] uniqueidentifier NOT NULL PRIMARY KEY,
        [EntityTypeCode] varchar(32) COLLATE Latin1_General_100_BIN2 NOT NULL,
        [DisplayName] nvarchar(256) NOT NULL,
        [DefaultMemberRoleId] uniqueidentifier NULL,
        CONSTRAINT [Shared_FK_Organization_Entity] FOREIGN KEY ([OrganizationId], [EntityTypeCode])
            REFERENCES [ATAPUtilities].[OrganizationEntity] ([EntityId], [EntityTypeCode]),
        CONSTRAINT [Shared_CK_Organization_Type] CHECK ([EntityTypeCode] IN ('Household','Organization')),
        CONSTRAINT [Shared_CK_Organization_Name] CHECK (LEN([DisplayName]) > 0)
    );

CREATE TABLE [ATAPUtilities].[Host] (
        [HostId] uniqueidentifier NOT NULL PRIMARY KEY,
        [EntityTypeCode] AS (CAST('Host' AS varchar(32)) COLLATE Latin1_General_100_BIN2) PERSISTED,
        [DisplayName] nvarchar(256) NOT NULL,
        CONSTRAINT [Shared_FK_Host_Entity] FOREIGN KEY ([HostId], [EntityTypeCode])
            REFERENCES [ATAPUtilities].[OrganizationEntity] ([EntityId], [EntityTypeCode]),
        CONSTRAINT [Shared_CK_Host_Name] CHECK (LEN([DisplayName]) > 0)
    );

CREATE TABLE [ATAPUtilities].[Membership] (
        [MembershipId] uniqueidentifier NOT NULL PRIMARY KEY
            REFERENCES [ATAPUtilities].[OrganizationFactProvenance] ([PhiloteId]),
        [PersonId] uniqueidentifier NOT NULL REFERENCES [ATAPUtilities].[Person] ([PersonId]),
        [OrganizationId] uniqueidentifier NOT NULL REFERENCES [ATAPUtilities].[Organization] ([OrganizationId]),
        [IsPrimary] bit NOT NULL,
        [MembershipKindCode] varchar(16) COLLATE Latin1_General_100_BIN2 NOT NULL,
        CONSTRAINT [Shared_CK_Membership_Kind] CHECK ([MembershipKindCode] = 'Unspecified')
    );


CREATE TABLE [ATAPUtilities].[Household] (
        [HouseholdId] uniqueidentifier NOT NULL PRIMARY KEY REFERENCES [ATAPUtilities].[Organization] ([OrganizationId]),
        [EntityTypeCode] AS (CAST('Household' AS varchar(32)) COLLATE Latin1_General_100_BIN2) PERSISTED,
        CONSTRAINT [Shared_FK_Household_Entity] FOREIGN KEY ([HouseholdId], [EntityTypeCode])
            REFERENCES [ATAPUtilities].[OrganizationEntity] ([EntityId], [EntityTypeCode])
    );

CREATE TABLE [ATAPUtilities].[CombinedHouseholdLink] (
        [HouseholdLinkId] uniqueidentifier NOT NULL PRIMARY KEY
            REFERENCES [ATAPUtilities].[OrganizationFactProvenance] ([PhiloteId]),
        [SourceHouseholdId] uniqueidentifier NOT NULL REFERENCES [ATAPUtilities].[Household] ([HouseholdId]),
        [TargetHouseholdId] uniqueidentifier NOT NULL REFERENCES [ATAPUtilities].[Household] ([HouseholdId]),
        CONSTRAINT [Shared_CK_CombinedHouseholdLink_NoSelf] CHECK ([SourceHouseholdId] <> [TargetHouseholdId])
    );
GO
CREATE TABLE [ATAPUtilities].[AceCommanderDatabaseGeneration]
(
    [SingletonId] tinyint NOT NULL,
    [CatalogGenerationId] uniqueidentifier NOT NULL,
    CONSTRAINT [PK_AceCommanderDatabaseGeneration] PRIMARY KEY ([SingletonId]),
    CONSTRAINT [CK_AceCommanderDatabaseGeneration_Singleton] CHECK ([SingletonId] = 1),
    CONSTRAINT [CK_AceCommanderDatabaseGeneration_Nonzero]
        CHECK (CONVERT(binary(16), [CatalogGenerationId]) <> 0x00000000000000000000000000000000)
);
GO
CREATE PROCEDURE [ATAPUtilities].[ReadAceCommanderDatabaseBinding]
WITH EXECUTE AS CALLER
AS
BEGIN
    SET NOCOUNT ON;

    WITH [Binding] AS
    (
        SELECT
            CONVERT(nvarchar(128), SERVERPROPERTY('ComputerNamePhysicalNetBIOS')) AS [PhysicalHostName],
            CONVERT(nvarchar(128), SERVERPROPERTY('InstanceName')) AS [InstanceName],
            CONVERT(nvarchar(128), DB_NAME()) AS [CatalogName],
            [generation].[CatalogGenerationId],
            CONVERT(nvarchar(128), ORIGINAL_LOGIN()) AS [OriginalLoginName],
            CONVERT(nvarchar(128), SUSER_SNAME()) AS [EffectiveLoginName],
            CONVERT(nvarchar(128), USER_NAME()) AS [DatabaseUserName],
            CONVERT(varbinary(85), SUSER_SID()) AS [EffectiveLoginSid],
            CONVERT(varbinary(85), [principal].[sid]) AS [DatabaseUserSid]
        FROM [ATAPUtilities].[AceCommanderDatabaseGeneration] AS [generation]
        CROSS JOIN [sys].[database_principals] AS [principal]
        WHERE [generation].[SingletonId] = 1
          AND [principal].[principal_id] = USER_ID()
    )
    SELECT
        [PhysicalHostName], [InstanceName], [CatalogName], [CatalogGenerationId],
        [OriginalLoginName], [EffectiveLoginName], [DatabaseUserName], [EffectiveLoginSid], [DatabaseUserSid]
    FROM [Binding]
    WHERE [PhysicalHostName] IS NOT NULL
      AND [InstanceName] IS NOT NULL
      AND [CatalogName] IS NOT NULL
      AND [OriginalLoginName] IS NOT NULL
      AND [EffectiveLoginName] IS NOT NULL
      AND [DatabaseUserName] IS NOT NULL
      AND DATALENGTH([EffectiveLoginSid]) > 0
      AND DATALENGTH([DatabaseUserSid]) > 0;
END;
GO
-- V6 section 9.7. Create the two schemas before binding their objects.
IF SCHEMA_ID(N'Ace') IS NULL EXEC(N'CREATE SCHEMA [Ace] AUTHORIZATION [dbo]');
IF SCHEMA_ID(N'AceAuth') IS NULL EXEC(N'CREATE SCHEMA [AceAuth] AUTHORIZATION [dbo]');
IF EXISTS (SELECT 1 FROM sys.schemas WHERE name IN (N'Ace',N'AceAuth') AND principal_id <> DATABASE_PRINCIPAL_ID(N'dbo'))
    THROW 51400, 'Unexpected identity schema owner.', 1;
GO

CREATE TABLE [Ace].[User]
(
    [UserId] uniqueidentifier NOT NULL CONSTRAINT [PK_Ace_User] PRIMARY KEY,
    [PhiloteId] uniqueidentifier NOT NULL CONSTRAINT [UQ_Ace_User_Philote] UNIQUE,
    [PersonId] uniqueidentifier NULL,
    [OwnerUserId] uniqueidentifier NOT NULL,
    [OwnerOrganizationId] uniqueidentifier NULL,
    [CreatedByUserId] uniqueidentifier NOT NULL,
    [RowVersion] rowversion NOT NULL,
    CONSTRAINT [FK_Ace_User_Philote] FOREIGN KEY ([PhiloteId]) REFERENCES [ATAPUtilities].[Philote] ([PhiloteId]),
    CONSTRAINT [UQ_Ace_User_AccountIdentity] UNIQUE ([UserId],[PhiloteId]),
    CONSTRAINT [CK_Ace_User_Ownership] CHECK ([OwnerUserId]=[UserId] AND [OwnerOrganizationId] IS NULL),
    CONSTRAINT [CK_Ace_User_Identity] CHECK (
        [UserId] <> '00000000-0000-0000-0000-000000000000' AND [PhiloteId] <> '00000000-0000-0000-0000-000000000000'
        AND [UserId] <> [PhiloteId] AND ([PersonId] IS NULL OR ([PersonId] <> [UserId] AND [PersonId] <> [PhiloteId]
        AND [PersonId] <> '00000000-0000-0000-0000-000000000000')))
);
CREATE UNIQUE INDEX [UX_Ace_User_LinkedPerson] ON [Ace].[User] ([PersonId]) WHERE [PersonId] IS NOT NULL;
GO
CREATE TABLE [Ace].[UserInformation]
    (
        [OwnerUserId] uniqueidentifier NULL,
        [OwnerOrganizationId] uniqueidentifier NULL,
        [CreatedByUserId] uniqueidentifier NOT NULL,
        CONSTRAINT [CK_Ace_UserInformation_Ownership] CHECK (([OwnerUserId] IS NOT NULL AND [OwnerOrganizationId] IS NULL) OR ([OwnerUserId] IS NULL AND [OwnerOrganizationId] IS NOT NULL)),
        [UserId] uniqueidentifier NOT NULL,
        [FirstName] varbinary(max) NULL,
        [LastName] varbinary(max) NULL,
        [Email] varbinary(max) NULL,
        [Phone] varbinary(max) NULL,
        [EncryptionKeyVersion] tinyint NOT NULL
            CONSTRAINT [AC_DF_UserInformation_EncryptionKeyVersion] DEFAULT 1,
        [RowVersion] rowversion NOT NULL,
        CONSTRAINT [AC_PK_UserInformation] PRIMARY KEY CLUSTERED ([UserId]),
        CONSTRAINT [AC_FK_UserInformation_User] FOREIGN KEY ([UserId])
            REFERENCES [Ace].[User] ([UserId]),
        CONSTRAINT [AC_CK_UserInformation_KeyVersion] CHECK ([EncryptionKeyVersion] IN (1, 2)),
        CONSTRAINT [AC_CK_UserInformation_Contact] CHECK
            (([Email] IS NOT NULL AND DATALENGTH([Email]) > 0)
             OR ([Phone] IS NOT NULL AND DATALENGTH([Phone]) > 0))
    );

    CREATE TABLE [Ace].[UserSettings]
    (
        [OwnerUserId] uniqueidentifier NULL,
        [OwnerOrganizationId] uniqueidentifier NULL,
        [CreatedByUserId] uniqueidentifier NOT NULL,
        CONSTRAINT [CK_Ace_UserSettings_Ownership] CHECK (([OwnerUserId] IS NOT NULL AND [OwnerOrganizationId] IS NULL) OR ([OwnerUserId] IS NULL AND [OwnerOrganizationId] IS NOT NULL)),
        [UserId] uniqueidentifier NOT NULL,
        [PreferredTheme] nvarchar(200) NULL,
        [IsDarkMode] bit NOT NULL
            CONSTRAINT [AC_DF_UserSettings_IsDarkMode] DEFAULT 0,
        [Language] nvarchar(200) NULL,
        [TimeZoneId] nvarchar(100) NULL,
        [RowVersion] rowversion NOT NULL,
        CONSTRAINT [AC_PK_UserSettings] PRIMARY KEY CLUSTERED ([UserId]),
        CONSTRAINT [AC_FK_UserSettings_User] FOREIGN KEY ([UserId])
            REFERENCES [Ace].[User] ([UserId])
    );

    CREATE TABLE [Ace].[UserPreferences]
    (
        [OwnerUserId] uniqueidentifier NULL,
        [OwnerOrganizationId] uniqueidentifier NULL,
        [CreatedByUserId] uniqueidentifier NOT NULL,
        CONSTRAINT [CK_Ace_UserPreferences_Ownership] CHECK (([OwnerUserId] IS NOT NULL AND [OwnerOrganizationId] IS NULL) OR ([OwnerUserId] IS NULL AND [OwnerOrganizationId] IS NOT NULL)),
        [UserId] uniqueidentifier NOT NULL,
        [ColorScheme] nvarchar(max) NOT NULL
            CONSTRAINT [AC_DF_UserPreferences_ColorScheme] DEFAULT N'default',
        [UpdatedUtc] datetime2(7) NOT NULL
            CONSTRAINT [AC_DF_UserPreferences_UpdatedUtc] DEFAULT SYSUTCDATETIME(),
        [RowVersion] rowversion NOT NULL,
        CONSTRAINT [AC_PK_UserPreferences] PRIMARY KEY CLUSTERED ([UserId]),
        CONSTRAINT [AC_FK_UserPreferences_User] FOREIGN KEY ([UserId])
            REFERENCES [Ace].[User] ([UserId])
    );
GO
CREATE PROCEDURE [Ace].[usp_GetDecryptedUserInformation]
    @UserId uniqueidentifier,
    @Passphrase nvarchar(500),
    @ExpectedEncryptionKeyVersion tinyint
AS
BEGIN
    SET NOCOUNT ON;

    IF @ExpectedEncryptionKeyVersion IS NULL
       OR @ExpectedEncryptionKeyVersion NOT IN (1, 2)
        THROW 61810, N'Unsupported profile encryption version.', 1;

    -- Unicode White_Space code points; validate without trimming a valid key.
    DECLARE @Whitespace nvarchar(25) =
        NCHAR(9) + NCHAR(10) + NCHAR(11) + NCHAR(12) + NCHAR(13) + NCHAR(32)
        + NCHAR(133) + NCHAR(160) + NCHAR(5760)
        + NCHAR(8192) + NCHAR(8193) + NCHAR(8194) + NCHAR(8195) + NCHAR(8196)
        + NCHAR(8197) + NCHAR(8198) + NCHAR(8199) + NCHAR(8200) + NCHAR(8201) + NCHAR(8202)
        + NCHAR(8232) + NCHAR(8233) + NCHAR(8239) + NCHAR(8287) + NCHAR(12288);
    IF @Passphrase IS NULL
       OR LEN(TRANSLATE(@Passphrase COLLATE Latin1_General_100_BIN2,
                        @Whitespace, REPLICATE(N' ', 25))) = 0
        THROW 61811, N'Profile decryption key is unavailable.', 1;

    DECLARE @CapturedUserId uniqueidentifier, @StoredVersion tinyint;
    DECLARE @FirstNameCipher varbinary(max), @LastNameCipher varbinary(max),
            @EmailCipher varbinary(max), @PhoneCipher varbinary(max);
    DECLARE @FirstNamePlain varbinary(max), @LastNamePlain varbinary(max),
            @EmailPlain varbinary(max), @PhonePlain varbinary(max);
    DECLARE @FirstNameResult nvarchar(200), @LastNameResult nvarchar(200),
            @EmailResult nvarchar(500), @PhoneResult nvarchar(50);

    -- One table read captures the complete selected profile; never re-read fields.
    SELECT @CapturedUserId = p.[UserId], @StoredVersion = p.[EncryptionKeyVersion],
           @FirstNameCipher = p.[FirstName], @LastNameCipher = p.[LastName],
           @EmailCipher = p.[Email], @PhoneCipher = p.[Phone]
    FROM [Ace].[UserInformation] AS p
    WHERE p.[UserId] = @UserId;
    DECLARE @CapturedRows int = @@ROWCOUNT;

    IF @CapturedRows > 1
        THROW 61813, N'Profile decryption failed.', 1;

    IF @CapturedRows = 1
    BEGIN
        IF @StoredVersion IS NULL OR @StoredVersion NOT IN (1, 2)
           OR @StoredVersion <> @ExpectedEncryptionKeyVersion
            THROW 61812, N'Profile encryption version changed or is unsupported.', 1;

        BEGIN TRY
            SET @FirstNamePlain = DECRYPTBYPASSPHRASE(@Passphrase, @FirstNameCipher);
            SET @LastNamePlain = DECRYPTBYPASSPHRASE(@Passphrase, @LastNameCipher);
            SET @EmailPlain = DECRYPTBYPASSPHRASE(@Passphrase, @EmailCipher);
            SET @PhonePlain = DECRYPTBYPASSPHRASE(@Passphrase, @PhoneCipher);

            IF (@FirstNameCipher IS NOT NULL AND @FirstNamePlain IS NULL)
               OR (@LastNameCipher IS NOT NULL AND @LastNamePlain IS NULL)
               OR (@EmailCipher IS NOT NULL AND @EmailPlain IS NULL)
               OR (@PhoneCipher IS NOT NULL AND @PhonePlain IS NULL)
                THROW 61813, N'Profile decryption failed.', 1;

            -- Do not silently truncate or accept an incomplete UTF-16 code unit.
            IF DATALENGTH(@FirstNamePlain) > 400 OR DATALENGTH(@FirstNamePlain) % 2 <> 0
               OR DATALENGTH(@LastNamePlain) > 400 OR DATALENGTH(@LastNamePlain) % 2 <> 0
               OR DATALENGTH(@EmailPlain) > 1000 OR DATALENGTH(@EmailPlain) % 2 <> 0
               OR DATALENGTH(@PhonePlain) > 100 OR DATALENGTH(@PhonePlain) % 2 <> 0
                THROW 61813, N'Profile decryption failed.', 1;

            SELECT @FirstNameResult = CONVERT(nvarchar(200), @FirstNamePlain),
                   @LastNameResult = CONVERT(nvarchar(200), @LastNamePlain),
                   @EmailResult = CONVERT(nvarchar(500), @EmailPlain),
                   @PhoneResult = CONVERT(nvarchar(50), @PhonePlain);
        END TRY
        BEGIN CATCH
            -- No raw crypto/conversion exception, key, ciphertext or plaintext.
            THROW 61813, N'Profile decryption failed.', 1;
        END CATCH;
    END;

    -- Typed empty rowset for missing profiles; no partial plaintext result.
    SELECT @CapturedUserId AS [UserId],
           @FirstNameResult AS [FirstName],
           @LastNameResult AS [LastName],
           @EmailResult AS [Email],
           @PhoneResult AS [Phone],
           @StoredVersion AS [EncryptionKeyVersion]
    WHERE @CapturedRows = 1;
END;
GO
CREATE TABLE [Ace].[UserState] (
        [OwnerUserId] uniqueidentifier NULL,
        [OwnerOrganizationId] uniqueidentifier NULL,
        [CreatedByUserId] uniqueidentifier NOT NULL,
        CONSTRAINT [CK_Ace_UserState_Ownership] CHECK (([OwnerUserId] IS NOT NULL AND [OwnerOrganizationId] IS NULL) OR ([OwnerUserId] IS NULL AND [OwnerOrganizationId] IS NOT NULL)),
        [UserStateId] uniqueidentifier NOT NULL PRIMARY KEY
            REFERENCES [ATAPUtilities].[Philote] ([PhiloteId]),
        [UserId] uniqueidentifier NOT NULL,
        [AccountPhiloteId] uniqueidentifier NOT NULL,
        [PhiloteValidityPeriodId] uniqueidentifier NOT NULL,
        [ValidFromUtc] datetime2(7) NOT NULL,
        [ValidToUtc] datetime2(7) NULL,
        [StatusCode] varchar(16) COLLATE Latin1_General_100_BIN2 NOT NULL,
        CONSTRAINT [AC_FK_UserState_Account] FOREIGN KEY ([UserId], [AccountPhiloteId])
            REFERENCES [Ace].[User] ([UserId], [PhiloteId]),
        CONSTRAINT [AC_FK_UserState_Period] FOREIGN KEY ([AccountPhiloteId], [PhiloteValidityPeriodId])
            REFERENCES [ATAPUtilities].[PhiloteValidityPeriod] ([PhiloteId], [PhiloteValidityPeriodId]),
        CONSTRAINT [AC_CK_UserState_Period] CHECK ([ValidToUtc] IS NULL OR [ValidFromUtc] < [ValidToUtc]),
        CONSTRAINT [AC_CK_UserState_Status] CHECK ([StatusCode] IN ('Pending','Active','Suspended','Closed'))
    );
    CREATE INDEX [AC_IX_UserState_Effective] ON [Ace].[UserState] ([UserId], [ValidFromUtc]) INCLUDE ([ValidToUtc]);
    CREATE TABLE [Ace].[UserIdentityBinding] (
        [OwnerUserId] uniqueidentifier NULL,
        [OwnerOrganizationId] uniqueidentifier NULL,
        [CreatedByUserId] uniqueidentifier NOT NULL,
        CONSTRAINT [CK_Ace_UserIdentityBinding_Ownership] CHECK (([OwnerUserId] IS NOT NULL AND [OwnerOrganizationId] IS NULL) OR ([OwnerUserId] IS NULL AND [OwnerOrganizationId] IS NOT NULL)),
        [BindingId] uniqueidentifier NOT NULL PRIMARY KEY
            REFERENCES [ATAPUtilities].[Philote] ([PhiloteId]),
        [UserId] uniqueidentifier NOT NULL REFERENCES [Ace].[User] ([UserId]),
        [IdentityKindCode] varchar(24) COLLATE Latin1_General_100_BIN2 NOT NULL,
        [HostId] uniqueidentifier NOT NULL,
        [SecurityIdentifier] nvarchar(184) COLLATE Latin1_General_100_BIN2 NULL,
        [RequestedAccountName] nvarchar(256) NULL,
        CONSTRAINT [AC_CK_UserIdentityBinding_Kind] CHECK ([IdentityKindCode] = 'LocalAccount'),
        CONSTRAINT [AC_CK_UserIdentityBinding_Sid] CHECK ([SecurityIdentifier] IS NULL OR LEN([SecurityIdentifier]) > 0)
    );
    CREATE INDEX [AC_IX_UserIdentityBinding_UserHost] ON [Ace].[UserIdentityBinding] ([UserId], [HostId]);
    CREATE INDEX [AC_IX_UserIdentityBinding_Principal] ON [Ace].[UserIdentityBinding] ([HostId], [SecurityIdentifier]);
    CREATE TABLE [Ace].[UserIdentityBindingState] (
        [OwnerUserId] uniqueidentifier NULL,
        [OwnerOrganizationId] uniqueidentifier NULL,
        [CreatedByUserId] uniqueidentifier NOT NULL,
        CONSTRAINT [CK_Ace_UserIdentityBindingState_Ownership] CHECK (([OwnerUserId] IS NOT NULL AND [OwnerOrganizationId] IS NULL) OR ([OwnerUserId] IS NULL AND [OwnerOrganizationId] IS NOT NULL)),
        [BindingStateId] uniqueidentifier NOT NULL PRIMARY KEY
            REFERENCES [ATAPUtilities].[Philote] ([PhiloteId]),
        [BindingId] uniqueidentifier NOT NULL REFERENCES [Ace].[UserIdentityBinding] ([BindingId]),
        [PhiloteValidityPeriodId] uniqueidentifier NOT NULL,
        [ValidFromUtc] datetime2(7) NOT NULL,
        [ValidToUtc] datetime2(7) NULL,
        [StatusCode] varchar(16) COLLATE Latin1_General_100_BIN2 NOT NULL,
        [ObservationReference] nvarchar(512) NULL,
        [VerifiedByActorId] uniqueidentifier NULL,
        [VerifiedAtUtc] datetime2(7) NULL,
        CONSTRAINT [AC_FK_UserIdentityBindingState_Period] FOREIGN KEY ([BindingId], [PhiloteValidityPeriodId])
            REFERENCES [ATAPUtilities].[PhiloteValidityPeriod] ([PhiloteId], [PhiloteValidityPeriodId]),
        CONSTRAINT [AC_CK_UserIdentityBindingState_Period] CHECK ([ValidToUtc] IS NULL OR [ValidFromUtc] < [ValidToUtc]),
        CONSTRAINT [AC_CK_UserIdentityBindingState_Status] CHECK ([StatusCode] IN ('Pending','Verified','Revoked')),
        CONSTRAINT [AC_CK_UserIdentityBindingState_Verified] CHECK ([StatusCode] <> 'Verified' OR (
            [ObservationReference] IS NOT NULL AND LEN([ObservationReference]) > 0
            AND [VerifiedByActorId] IS NOT NULL AND [VerifiedByActorId] <> '00000000-0000-0000-0000-000000000000'
            AND [VerifiedAtUtc] IS NOT NULL AND [VerifiedAtUtc] <= [ValidFromUtc]))
    );
    CREATE INDEX [AC_IX_UserIdentityBindingState_Effective]
        ON [Ace].[UserIdentityBindingState] ([BindingId], [ValidFromUtc]) INCLUDE ([ValidToUtc]);
GO
CREATE TABLE [Ace].[OrganizationFactProvenance] (
        [OwnerUserId] uniqueidentifier NULL,
        [OwnerOrganizationId] uniqueidentifier NULL,
        [CreatedByUserId] uniqueidentifier NOT NULL,
        CONSTRAINT [CK_Ace_OrganizationFactProvenance_Owner] CHECK (
            ([OwnerUserId] IS NOT NULL AND [OwnerOrganizationId] IS NULL) OR
            ([OwnerUserId] IS NULL AND [OwnerOrganizationId] IS NOT NULL)),
        [PhiloteId] uniqueidentifier NOT NULL PRIMARY KEY
            REFERENCES [ATAPUtilities].[Philote] ([PhiloteId]),
        [PrincipalId] uniqueidentifier NOT NULL,
        [SourceReference] nvarchar(512) NOT NULL,
        [OccurredAtUtc] datetime2(7) NOT NULL,
        [RecordedAtUtc] datetime2(7) NOT NULL,
        [OriginKind] varchar(16) COLLATE Latin1_General_100_BIN2 NOT NULL,
        [TemplateId] uniqueidentifier NULL,
        [TemplateRevision] nvarchar(64) NULL,
        [TemplateSchemaVersion] nvarchar(64) NULL,
        [TemplateVocabularyVersion] nvarchar(64) NULL,
        [TemplateContentHash] binary(32) NULL,
        CONSTRAINT [CK_Ace_OrgFact_Provenance] CHECK (
            [PrincipalId] <> '00000000-0000-0000-0000-000000000000'
            AND LEN([SourceReference]) > 0 AND [OccurredAtUtc] <= [RecordedAtUtc]),
        CONSTRAINT [CK_Ace_OrgFact_Lineage] CHECK (
            ([OriginKind] = 'Manual' AND [TemplateId] IS NULL AND [TemplateRevision] IS NULL
             AND [TemplateSchemaVersion] IS NULL AND [TemplateVocabularyVersion] IS NULL
             AND [TemplateContentHash] IS NULL)
            OR ([OriginKind] = 'Template' AND [TemplateId] IS NOT NULL
             AND [TemplateId] <> '00000000-0000-0000-0000-000000000000'
             AND [TemplateRevision] IS NOT NULL AND LEN([TemplateRevision]) > 0
             AND [TemplateSchemaVersion] IS NOT NULL AND LEN([TemplateSchemaVersion]) > 0
             AND [TemplateVocabularyVersion] IS NOT NULL AND LEN([TemplateVocabularyVersion]) > 0
             AND [TemplateContentHash] IS NOT NULL))
    );
GO
CREATE TABLE [Ace].[OrganizationEntity] (
    [OwnerUserId] uniqueidentifier NULL, [OwnerOrganizationId] uniqueidentifier NULL, [CreatedByUserId] uniqueidentifier NOT NULL,
    CONSTRAINT [CK_Ace_OrganizationEntity_SourceOwner] CHECK ((OwnerUserId IS NOT NULL AND OwnerOrganizationId IS NULL) OR (OwnerUserId IS NULL AND OwnerOrganizationId IS NOT NULL)),
        [EntityId] uniqueidentifier NOT NULL PRIMARY KEY
            REFERENCES [Ace].[OrganizationFactProvenance] ([PhiloteId]),
        [EntityTypeCode] varchar(32) COLLATE Latin1_General_100_BIN2 NOT NULL,
        CONSTRAINT [Ace_UQ_OrgEntity_Type] UNIQUE ([EntityId], [EntityTypeCode]),
        CONSTRAINT [Ace_CK_OrgEntity_Type] CHECK ([EntityTypeCode] IN ('Person','Household','Organization','Host','Project')),
        CONSTRAINT [Ace_CK_OrgEntity_Nonempty] CHECK ([EntityId] <> '00000000-0000-0000-0000-000000000000')
    );

CREATE TABLE [Ace].[Person] (
    [OwnerUserId] uniqueidentifier NULL, [OwnerOrganizationId] uniqueidentifier NULL, [CreatedByUserId] uniqueidentifier NOT NULL,
    CONSTRAINT [CK_Ace_Person_SourceOwner] CHECK ((OwnerUserId IS NOT NULL AND OwnerOrganizationId IS NULL) OR (OwnerUserId IS NULL AND OwnerOrganizationId IS NOT NULL)),
        [PersonId] uniqueidentifier NOT NULL PRIMARY KEY,
        [EntityTypeCode] AS (CAST('Person' AS varchar(32)) COLLATE Latin1_General_100_BIN2) PERSISTED,
        [DisplayName] nvarchar(256) NOT NULL,
        [ClaimStatusCode] varchar(16) COLLATE Latin1_General_100_BIN2 NOT NULL,
        CONSTRAINT [Ace_FK_Person_Entity] FOREIGN KEY ([PersonId], [EntityTypeCode])
            REFERENCES [Ace].[OrganizationEntity] ([EntityId], [EntityTypeCode]),
        CONSTRAINT [Ace_CK_Person_DisplayName] CHECK (LEN([DisplayName]) > 0),
        CONSTRAINT [Ace_CK_Person_Claim] CHECK ([ClaimStatusCode] IN ('Self','Placeholder','Invited','Claimed')),
        CONSTRAINT [Ace_CK_Person_NotGuest] CHECK (
            [PersonId] <> '3a7f1b9e-4c2d-4e8f-a5b6-7c8d9e0f1a2b'
            AND [PersonId] <> '5d2e8f3c-1a7b-4c9d-b4e5-6f7a8b9c0d1e')
    );

CREATE TABLE [Ace].[Organization] (
    [OwnerUserId] uniqueidentifier NULL, [OwnerOrganizationId] uniqueidentifier NULL, [CreatedByUserId] uniqueidentifier NOT NULL,
    CONSTRAINT [CK_Ace_Organization_SourceOwner] CHECK ((OwnerUserId IS NOT NULL AND OwnerOrganizationId IS NULL) OR (OwnerUserId IS NULL AND OwnerOrganizationId IS NOT NULL)),
        [OrganizationId] uniqueidentifier NOT NULL PRIMARY KEY,
        [EntityTypeCode] varchar(32) COLLATE Latin1_General_100_BIN2 NOT NULL,
        [DisplayName] nvarchar(256) NOT NULL,
        [DefaultMemberRoleId] uniqueidentifier NULL, CONSTRAINT [CK_Ace_OrgSelf] CHECK (OwnerUserId IS NULL AND OwnerOrganizationId IS NOT NULL AND OwnerOrganizationId=OrganizationId),
        CONSTRAINT [Ace_FK_Organization_Entity] FOREIGN KEY ([OrganizationId], [EntityTypeCode])
            REFERENCES [Ace].[OrganizationEntity] ([EntityId], [EntityTypeCode]),
        CONSTRAINT [Ace_CK_Organization_Type] CHECK ([EntityTypeCode] IN ('Household','Organization')),
        CONSTRAINT [Ace_CK_Organization_Name] CHECK (LEN([DisplayName]) > 0)
    );

CREATE TABLE [Ace].[Host] (
    [OwnerUserId] uniqueidentifier NULL, [OwnerOrganizationId] uniqueidentifier NULL, [CreatedByUserId] uniqueidentifier NOT NULL,
    CONSTRAINT [CK_Ace_Host_SourceOwner] CHECK ((OwnerUserId IS NOT NULL AND OwnerOrganizationId IS NULL) OR (OwnerUserId IS NULL AND OwnerOrganizationId IS NOT NULL)),
        [HostId] uniqueidentifier NOT NULL PRIMARY KEY,
        [EntityTypeCode] AS (CAST('Host' AS varchar(32)) COLLATE Latin1_General_100_BIN2) PERSISTED,
        [DisplayName] nvarchar(256) NOT NULL,
        /* T4 (Bill, 2026-12-01): the development-host marker is a dated, append-only history
           (Ace.HostDevelopmentHostState, V00038), not a column here. A host with no history row is not a development host. */
        CONSTRAINT [Ace_FK_Host_Entity] FOREIGN KEY ([HostId], [EntityTypeCode])
            REFERENCES [Ace].[OrganizationEntity] ([EntityId], [EntityTypeCode]),
        CONSTRAINT [Ace_CK_Host_Name] CHECK (LEN([DisplayName]) > 0)
    );

CREATE TABLE [Ace].[Membership] (
    [OwnerUserId] uniqueidentifier NULL, [OwnerOrganizationId] uniqueidentifier NULL, [CreatedByUserId] uniqueidentifier NOT NULL,
    CONSTRAINT [CK_Ace_Membership_SourceOwner] CHECK ((OwnerUserId IS NOT NULL AND OwnerOrganizationId IS NULL) OR (OwnerUserId IS NULL AND OwnerOrganizationId IS NOT NULL)),
        [MembershipId] uniqueidentifier NOT NULL PRIMARY KEY
            REFERENCES [Ace].[OrganizationFactProvenance] ([PhiloteId]),
        [PersonId] uniqueidentifier NOT NULL REFERENCES [Ace].[Person] ([PersonId]),
        [OrganizationId] uniqueidentifier NOT NULL REFERENCES [Ace].[Organization] ([OrganizationId]),
        [IsPrimary] bit NOT NULL,
        [MembershipKindCode] varchar(16) COLLATE Latin1_General_100_BIN2 NOT NULL,
        CONSTRAINT [Ace_CK_Membership_Kind] CHECK ([MembershipKindCode] = 'Unspecified')
    );
/* D25 (Bill, 2026-12-01): a person belongs to an organization at most once, so joining by a join code (V00039) is
   idempotent. */
CREATE UNIQUE INDEX [UX_Ace_Membership_PersonOrganization] ON [Ace].[Membership] ([PersonId], [OrganizationId]);

/* V6 rebaseline (Bill, 2026-11-30): the host-to-organization link replaces HostAffiliation. A link is a Philote with a
   provenance row (Ace.OrganizationFactProvenance). Its validity dates are on the row; its status (Planned / Active /
   Retired) is a dated, append-only history in Ace.HostOrganizationLinkState. A link is Active at @At when its latest
   state with EffectiveFromUtc <= @At is Active and @At is inside its dates (Ace.ActiveHostOrganizationLink). Several
   organizations may be Active on one host. Both tables are append-only (triggers at the end of this script). */
CREATE TABLE [Ace].[OrganizationLinkStatus] (
        [StatusCode] varchar(16) COLLATE Latin1_General_100_BIN2 NOT NULL CONSTRAINT [PK_Ace_OrganizationLinkStatus] PRIMARY KEY,
        [Ordinal] tinyint NOT NULL CONSTRAINT [UQ_Ace_OrganizationLinkStatus_Ordinal] UNIQUE
    );
INSERT INTO [Ace].[OrganizationLinkStatus] ([StatusCode], [Ordinal]) VALUES ('Planned', 1), ('Active', 2), ('Retired', 3);

CREATE TABLE [Ace].[HostOrganizationLink] (
    [OwnerUserId] uniqueidentifier NULL REFERENCES [Ace].[User] ([UserId]),
    [OwnerOrganizationId] uniqueidentifier NULL REFERENCES [Ace].[Organization] ([OrganizationId]),
    [CreatedByUserId] uniqueidentifier NOT NULL REFERENCES [Ace].[User] ([UserId]),
    CONSTRAINT [CK_Ace_HostOrganizationLink_Owner] CHECK ([OwnerUserId] IS NULL AND [OwnerOrganizationId] = [OrganizationId]),
        [HostOrganizationLinkId] uniqueidentifier NOT NULL PRIMARY KEY
            REFERENCES [Ace].[OrganizationFactProvenance] ([PhiloteId]),
        [HostId] uniqueidentifier NOT NULL REFERENCES [Ace].[Host] ([HostId]),
        [OrganizationId] uniqueidentifier NOT NULL REFERENCES [Ace].[Organization] ([OrganizationId]),
        [LinkKindCode] varchar(16) COLLATE Latin1_General_100_BIN2 NOT NULL,
        [ValidFromUtc] datetime2(7) NOT NULL,
        [ValidToUtc] datetime2(7) NULL,
        [CreatedAtUtc] datetime2(7) NOT NULL,
        CONSTRAINT [CK_Ace_HostOrganizationLink_Kind] CHECK ([LinkKindCode] IN ('Owner','SharedWith')),
        CONSTRAINT [CK_Ace_HostOrganizationLink_Dates] CHECK ([ValidToUtc] IS NULL OR [ValidToUtc] > [ValidFromUtc])
    );
CREATE INDEX [IX_Ace_HostOrganizationLink_Pair] ON [Ace].[HostOrganizationLink] ([HostId], [OrganizationId]);

CREATE TABLE [Ace].[HostOrganizationLinkState] (
    [OwnerUserId] uniqueidentifier NULL REFERENCES [Ace].[User] ([UserId]),
    [OwnerOrganizationId] uniqueidentifier NULL REFERENCES [Ace].[Organization] ([OrganizationId]),
    [CreatedByUserId] uniqueidentifier NOT NULL REFERENCES [Ace].[User] ([UserId]),
    CONSTRAINT [CK_Ace_HostOrganizationLinkState_Owner] CHECK ([OwnerUserId] IS NULL AND [OwnerOrganizationId] IS NOT NULL),
        [HostOrganizationLinkStateId] uniqueidentifier NOT NULL PRIMARY KEY,
        [HostOrganizationLinkId] uniqueidentifier NOT NULL REFERENCES [Ace].[HostOrganizationLink] ([HostOrganizationLinkId]),
        [StatusCode] varchar(16) COLLATE Latin1_General_100_BIN2 NOT NULL REFERENCES [Ace].[OrganizationLinkStatus] ([StatusCode]),
        [EffectiveFromUtc] datetime2(7) NOT NULL,
        [RecordedAtUtc] datetime2(7) NOT NULL,
        CONSTRAINT [UQ_Ace_HostOrganizationLinkState_Effective] UNIQUE ([HostOrganizationLinkId], [EffectiveFromUtc]),
        CONSTRAINT [CK_Ace_HostOrganizationLinkState_Times] CHECK ([EffectiveFromUtc] >= [RecordedAtUtc])
    );

CREATE TABLE [Ace].[Household] (
    [OwnerUserId] uniqueidentifier NULL, [OwnerOrganizationId] uniqueidentifier NULL, [CreatedByUserId] uniqueidentifier NOT NULL,
    CONSTRAINT [CK_Ace_Household_SourceOwner] CHECK ((OwnerUserId IS NOT NULL AND OwnerOrganizationId IS NULL) OR (OwnerUserId IS NULL AND OwnerOrganizationId IS NOT NULL)),
        [HouseholdId] uniqueidentifier NOT NULL PRIMARY KEY REFERENCES [Ace].[Organization] ([OrganizationId]),
        [EntityTypeCode] AS (CAST('Household' AS varchar(32)) COLLATE Latin1_General_100_BIN2) PERSISTED,
        CONSTRAINT [Ace_FK_Household_Entity] FOREIGN KEY ([HouseholdId], [EntityTypeCode])
            REFERENCES [Ace].[OrganizationEntity] ([EntityId], [EntityTypeCode])
    );

CREATE TABLE [Ace].[CombinedHouseholdLink] (
    [OwnerUserId] uniqueidentifier NULL, [OwnerOrganizationId] uniqueidentifier NULL, [CreatedByUserId] uniqueidentifier NOT NULL,
    CONSTRAINT [CK_Ace_CombinedHouseholdLink_SourceOwner] CHECK ((OwnerUserId IS NOT NULL AND OwnerOrganizationId IS NULL) OR (OwnerUserId IS NULL AND OwnerOrganizationId IS NOT NULL)),
        [HouseholdLinkId] uniqueidentifier NOT NULL PRIMARY KEY
            REFERENCES [Ace].[OrganizationFactProvenance] ([PhiloteId]),
        [SourceHouseholdId] uniqueidentifier NOT NULL REFERENCES [Ace].[Household] ([HouseholdId]),
        [TargetHouseholdId] uniqueidentifier NOT NULL REFERENCES [Ace].[Household] ([HouseholdId]),
        CONSTRAINT [Ace_CK_CombinedHouseholdLink_NoSelf] CHECK ([SourceHouseholdId] <> [TargetHouseholdId])
    );
GO
CREATE TABLE [ATAPUtilities].[RoleScopeKind] (
    [RoleScopeKindId] uniqueidentifier NOT NULL PRIMARY KEY,
    [PhiloteId] uniqueidentifier NOT NULL UNIQUE REFERENCES ATAPUtilities.Philote(PhiloteId),
    [RoleScopeKindCode] nvarchar(128) COLLATE Latin1_General_100_BIN2 NOT NULL,
    [DisplayName] nvarchar(256) NOT NULL, [Description] nvarchar(2048) NULL,
    [CreatedAtUtc] datetime2(7) NOT NULL DEFAULT SYSUTCDATETIME(), [RecordedAtUtc] datetime2(7) NOT NULL DEFAULT SYSUTCDATETIME(),
    
    UNIQUE (RoleScopeKindCode), CHECK (LEN(RoleScopeKindCode)>0)
);
CREATE TABLE [ATAPUtilities].[Role] (
    [RoleId] uniqueidentifier NOT NULL PRIMARY KEY,
    [PhiloteId] uniqueidentifier NOT NULL UNIQUE REFERENCES ATAPUtilities.Philote(PhiloteId),
    [RoleCode] nvarchar(128) COLLATE Latin1_General_100_BIN2 NOT NULL, [DisplayName] nvarchar(256) NOT NULL,
    [Description] nvarchar(2048) NULL, [RoleScopeKindId] uniqueidentifier NOT NULL REFERENCES [ATAPUtilities].RoleScopeKind(RoleScopeKindId),
    [ParentRoleId] uniqueidentifier NULL REFERENCES [ATAPUtilities].[Role](RoleId), [OrganizationUnitId] uniqueidentifier NULL,
    [CreatedAtUtc] datetime2(7) NOT NULL DEFAULT SYSUTCDATETIME(), [RecordedAtUtc] datetime2(7) NOT NULL DEFAULT SYSUTCDATETIME(),
    
    UNIQUE (RoleScopeKindId,OrganizationUnitId,RoleCode),
    CHECK (LEN(RoleCode)>0 AND (ParentRoleId IS NULL OR ParentRoleId<>RoleId))
);
CREATE TABLE [Ace].[RoleScopeKind] (
    [RoleScopeKindId] uniqueidentifier NOT NULL PRIMARY KEY,
    [PhiloteId] uniqueidentifier NOT NULL UNIQUE REFERENCES ATAPUtilities.Philote(PhiloteId),
    [RoleScopeKindCode] nvarchar(128) COLLATE Latin1_General_100_BIN2 NOT NULL,
    [DisplayName] nvarchar(256) NOT NULL, [Description] nvarchar(2048) NULL,
    [CreatedAtUtc] datetime2(7) NOT NULL DEFAULT SYSUTCDATETIME(), [RecordedAtUtc] datetime2(7) NOT NULL DEFAULT SYSUTCDATETIME(),
    [OwnerUserId] uniqueidentifier NULL REFERENCES Ace.[User](UserId), [OwnerOrganizationId] uniqueidentifier NULL REFERENCES Ace.Organization(OrganizationId), [CreatedByUserId] uniqueidentifier NOT NULL REFERENCES Ace.[User](UserId), CHECK ((OwnerUserId IS NOT NULL AND OwnerOrganizationId IS NULL) OR (OwnerUserId IS NULL AND OwnerOrganizationId IS NOT NULL)),
    UNIQUE (OwnerUserId,OwnerOrganizationId,RoleScopeKindCode), CHECK (LEN(RoleScopeKindCode)>0)
);
CREATE TABLE [Ace].[Role] (
    [RoleId] uniqueidentifier NOT NULL PRIMARY KEY,
    [PhiloteId] uniqueidentifier NOT NULL UNIQUE REFERENCES ATAPUtilities.Philote(PhiloteId),
    [RoleCode] nvarchar(128) COLLATE Latin1_General_100_BIN2 NOT NULL, [DisplayName] nvarchar(256) NOT NULL,
    [Description] nvarchar(2048) NULL, [RoleScopeKindId] uniqueidentifier NOT NULL REFERENCES [Ace].RoleScopeKind(RoleScopeKindId),
    [ParentRoleId] uniqueidentifier NULL REFERENCES [Ace].[Role](RoleId), [OrganizationUnitId] uniqueidentifier NULL,
    [CreatedAtUtc] datetime2(7) NOT NULL DEFAULT SYSUTCDATETIME(), [RecordedAtUtc] datetime2(7) NOT NULL DEFAULT SYSUTCDATETIME(),
    [OwnerUserId] uniqueidentifier NULL REFERENCES Ace.[User](UserId), [OwnerOrganizationId] uniqueidentifier NULL REFERENCES Ace.Organization(OrganizationId), [CreatedByUserId] uniqueidentifier NOT NULL REFERENCES Ace.[User](UserId), CHECK ((OwnerUserId IS NOT NULL AND OwnerOrganizationId IS NULL) OR (OwnerUserId IS NULL AND OwnerOrganizationId IS NOT NULL)),
    UNIQUE (OwnerUserId,OwnerOrganizationId,RoleScopeKindId,OrganizationUnitId,RoleCode),
    CHECK (LEN(RoleCode)>0 AND (ParentRoleId IS NULL OR ParentRoleId<>RoleId))
);
ALTER TABLE ATAPUtilities.Organization WITH CHECK ADD FOREIGN KEY(DefaultMemberRoleId) REFERENCES ATAPUtilities.[Role](RoleId);
ALTER TABLE Ace.[Role] ADD UNIQUE(OwnerOrganizationId,RoleId);
ALTER TABLE Ace.Organization WITH CHECK ADD FOREIGN KEY(OrganizationId,DefaultMemberRoleId) REFERENCES Ace.[Role](OwnerOrganizationId,RoleId);
GO
ALTER TABLE Ace.[OrganizationEntity] WITH CHECK ADD FOREIGN KEY (OwnerUserId) REFERENCES Ace.[User](UserId), FOREIGN KEY (OwnerOrganizationId) REFERENCES Ace.Organization(OrganizationId), FOREIGN KEY(CreatedByUserId) REFERENCES Ace.[User](UserId);
ALTER TABLE Ace.[Person] WITH CHECK ADD FOREIGN KEY (OwnerUserId) REFERENCES Ace.[User](UserId), FOREIGN KEY (OwnerOrganizationId) REFERENCES Ace.Organization(OrganizationId), FOREIGN KEY(CreatedByUserId) REFERENCES Ace.[User](UserId);
ALTER TABLE Ace.[Organization] WITH CHECK ADD FOREIGN KEY (OwnerUserId) REFERENCES Ace.[User](UserId), FOREIGN KEY (OwnerOrganizationId) REFERENCES Ace.Organization(OrganizationId), FOREIGN KEY(CreatedByUserId) REFERENCES Ace.[User](UserId);
ALTER TABLE Ace.[Host] WITH CHECK ADD FOREIGN KEY (OwnerUserId) REFERENCES Ace.[User](UserId), FOREIGN KEY (OwnerOrganizationId) REFERENCES Ace.Organization(OrganizationId), FOREIGN KEY(CreatedByUserId) REFERENCES Ace.[User](UserId);
ALTER TABLE Ace.[Membership] WITH CHECK ADD FOREIGN KEY (OwnerUserId) REFERENCES Ace.[User](UserId), FOREIGN KEY (OwnerOrganizationId) REFERENCES Ace.Organization(OrganizationId), FOREIGN KEY(CreatedByUserId) REFERENCES Ace.[User](UserId);
ALTER TABLE Ace.[Household] WITH CHECK ADD FOREIGN KEY (OwnerUserId) REFERENCES Ace.[User](UserId), FOREIGN KEY (OwnerOrganizationId) REFERENCES Ace.Organization(OrganizationId), FOREIGN KEY(CreatedByUserId) REFERENCES Ace.[User](UserId);
ALTER TABLE Ace.[CombinedHouseholdLink] WITH CHECK ADD FOREIGN KEY (OwnerUserId) REFERENCES Ace.[User](UserId), FOREIGN KEY (OwnerOrganizationId) REFERENCES Ace.Organization(OrganizationId), FOREIGN KEY(CreatedByUserId) REFERENCES Ace.[User](UserId);
GO
-- Final V00120 section, after Ace.Person, Ace.Organization and Ace.Host have been created.
ALTER TABLE [Ace].[User] WITH CHECK ADD CONSTRAINT [FK_Ace_User_Person] FOREIGN KEY ([PersonId]) REFERENCES [Ace].[Person] ([PersonId]);
ALTER TABLE [Ace].[UserIdentityBinding] WITH CHECK ADD CONSTRAINT [FK_Ace_UserIdentityBinding_Host] FOREIGN KEY ([HostId]) REFERENCES [Ace].[Host] ([HostId]);
ALTER TABLE [Ace].[User] WITH CHECK ADD CONSTRAINT [FK_Ace_User_OwnerUserId] FOREIGN KEY ([OwnerUserId]) REFERENCES [Ace].[User] ([UserId]);
ALTER TABLE [Ace].[User] WITH CHECK ADD CONSTRAINT [FK_Ace_User_OwnerOrganizationId] FOREIGN KEY ([OwnerOrganizationId]) REFERENCES [Ace].[Organization] ([OrganizationId]);
ALTER TABLE [Ace].[User] WITH CHECK ADD CONSTRAINT [FK_Ace_User_CreatedByUserId] FOREIGN KEY ([CreatedByUserId]) REFERENCES [Ace].[User] ([UserId]);
ALTER TABLE [Ace].[UserInformation] WITH CHECK ADD CONSTRAINT [FK_Ace_UserInformation_OwnerUserId] FOREIGN KEY ([OwnerUserId]) REFERENCES [Ace].[User] ([UserId]);
ALTER TABLE [Ace].[UserInformation] WITH CHECK ADD CONSTRAINT [FK_Ace_UserInformation_OwnerOrganizationId] FOREIGN KEY ([OwnerOrganizationId]) REFERENCES [Ace].[Organization] ([OrganizationId]);
ALTER TABLE [Ace].[UserInformation] WITH CHECK ADD CONSTRAINT [FK_Ace_UserInformation_CreatedByUserId] FOREIGN KEY ([CreatedByUserId]) REFERENCES [Ace].[User] ([UserId]);
ALTER TABLE [Ace].[UserSettings] WITH CHECK ADD CONSTRAINT [FK_Ace_UserSettings_OwnerUserId] FOREIGN KEY ([OwnerUserId]) REFERENCES [Ace].[User] ([UserId]);
ALTER TABLE [Ace].[UserSettings] WITH CHECK ADD CONSTRAINT [FK_Ace_UserSettings_OwnerOrganizationId] FOREIGN KEY ([OwnerOrganizationId]) REFERENCES [Ace].[Organization] ([OrganizationId]);
ALTER TABLE [Ace].[UserSettings] WITH CHECK ADD CONSTRAINT [FK_Ace_UserSettings_CreatedByUserId] FOREIGN KEY ([CreatedByUserId]) REFERENCES [Ace].[User] ([UserId]);
ALTER TABLE [Ace].[UserPreferences] WITH CHECK ADD CONSTRAINT [FK_Ace_UserPreferences_OwnerUserId] FOREIGN KEY ([OwnerUserId]) REFERENCES [Ace].[User] ([UserId]);
ALTER TABLE [Ace].[UserPreferences] WITH CHECK ADD CONSTRAINT [FK_Ace_UserPreferences_OwnerOrganizationId] FOREIGN KEY ([OwnerOrganizationId]) REFERENCES [Ace].[Organization] ([OrganizationId]);
ALTER TABLE [Ace].[UserPreferences] WITH CHECK ADD CONSTRAINT [FK_Ace_UserPreferences_CreatedByUserId] FOREIGN KEY ([CreatedByUserId]) REFERENCES [Ace].[User] ([UserId]);
ALTER TABLE [Ace].[UserState] WITH CHECK ADD CONSTRAINT [FK_Ace_UserState_OwnerUserId] FOREIGN KEY ([OwnerUserId]) REFERENCES [Ace].[User] ([UserId]);
ALTER TABLE [Ace].[UserState] WITH CHECK ADD CONSTRAINT [FK_Ace_UserState_OwnerOrganizationId] FOREIGN KEY ([OwnerOrganizationId]) REFERENCES [Ace].[Organization] ([OrganizationId]);
ALTER TABLE [Ace].[UserState] WITH CHECK ADD CONSTRAINT [FK_Ace_UserState_CreatedByUserId] FOREIGN KEY ([CreatedByUserId]) REFERENCES [Ace].[User] ([UserId]);
ALTER TABLE [Ace].[UserIdentityBinding] WITH CHECK ADD CONSTRAINT [FK_Ace_UserIdentityBinding_OwnerUserId] FOREIGN KEY ([OwnerUserId]) REFERENCES [Ace].[User] ([UserId]);
ALTER TABLE [Ace].[UserIdentityBinding] WITH CHECK ADD CONSTRAINT [FK_Ace_UserIdentityBinding_OwnerOrganizationId] FOREIGN KEY ([OwnerOrganizationId]) REFERENCES [Ace].[Organization] ([OrganizationId]);
ALTER TABLE [Ace].[UserIdentityBinding] WITH CHECK ADD CONSTRAINT [FK_Ace_UserIdentityBinding_CreatedByUserId] FOREIGN KEY ([CreatedByUserId]) REFERENCES [Ace].[User] ([UserId]);
ALTER TABLE [Ace].[UserIdentityBindingState] WITH CHECK ADD CONSTRAINT [FK_Ace_UserIdentityBindingState_OwnerUserId] FOREIGN KEY ([OwnerUserId]) REFERENCES [Ace].[User] ([UserId]);
ALTER TABLE [Ace].[UserIdentityBindingState] WITH CHECK ADD CONSTRAINT [FK_Ace_UserIdentityBindingState_OwnerOrganizationId] FOREIGN KEY ([OwnerOrganizationId]) REFERENCES [Ace].[Organization] ([OrganizationId]);
ALTER TABLE [Ace].[UserIdentityBindingState] WITH CHECK ADD CONSTRAINT [FK_Ace_UserIdentityBindingState_CreatedByUserId] FOREIGN KEY ([CreatedByUserId]) REFERENCES [Ace].[User] ([UserId]);
GO
ALTER TABLE [Ace].[OrganizationFactProvenance] WITH CHECK ADD
    CONSTRAINT [FK_Ace_OrganizationFactProvenance_OwnerUser] FOREIGN KEY (OwnerUserId) REFERENCES [Ace].[User](UserId),
    CONSTRAINT [FK_Ace_OrganizationFactProvenance_OwnerOrganization] FOREIGN KEY (OwnerOrganizationId) REFERENCES [Ace].[Organization](OrganizationId),
    CONSTRAINT [FK_Ace_OrganizationFactProvenance_Creator] FOREIGN KEY (CreatedByUserId) REFERENCES [Ace].[User](UserId);
ALTER TABLE [Ace].[UserState] WITH CHECK ADD CONSTRAINT [FK_Ace_UserState_Provenance]
    FOREIGN KEY (UserStateId) REFERENCES [Ace].[OrganizationFactProvenance](PhiloteId);
ALTER TABLE [Ace].[UserIdentityBinding] WITH CHECK ADD CONSTRAINT [FK_Ace_UserIdentityBinding_Provenance]
    FOREIGN KEY (BindingId) REFERENCES [Ace].[OrganizationFactProvenance](PhiloteId);
ALTER TABLE [Ace].[UserIdentityBindingState] WITH CHECK ADD CONSTRAINT [FK_Ace_UserIdentityBindingState_Provenance]
    FOREIGN KEY (BindingStateId) REFERENCES [Ace].[OrganizationFactProvenance](PhiloteId);
GO
/* ---------- V6 rebaseline: the host-to-organization link's read and append-only guards ---------- */
/* The host's links that are Active at @At, one row per link (several organizations may be Active on one host). */
CREATE FUNCTION [Ace].[ActiveHostOrganizationLink] (@HostId uniqueidentifier, @At datetime2(7))
RETURNS TABLE
AS RETURN
    SELECT l.HostOrganizationLinkId, l.HostId, l.OrganizationId, l.LinkKindCode, l.ValidFromUtc, l.ValidToUtc
    FROM Ace.HostOrganizationLink AS l
    CROSS APPLY (SELECT TOP (1) s.StatusCode FROM Ace.HostOrganizationLinkState AS s
                 WHERE s.HostOrganizationLinkId = l.HostOrganizationLinkId AND s.EffectiveFromUtc <= @At
                 ORDER BY s.EffectiveFromUtc DESC) AS cs
    WHERE l.HostId = @HostId AND cs.StatusCode = 'Active'
      AND l.ValidFromUtc <= @At AND (l.ValidToUtc IS NULL OR @At < l.ValidToUtc);
GO
CREATE TRIGGER [Ace].[TR_HostOrganizationLink_AppendOnly] ON [Ace].[HostOrganizationLink] AFTER UPDATE, DELETE
AS BEGIN SET NOCOUNT ON; IF EXISTS (SELECT 1 FROM deleted) THROW 61814, N'Host-organization links and their states are append-only.', 1; END;
GO
CREATE TRIGGER [Ace].[TR_HostOrganizationLinkState_AppendOnly] ON [Ace].[HostOrganizationLinkState] AFTER UPDATE, DELETE
AS BEGIN SET NOCOUNT ON; IF EXISTS (SELECT 1 FROM deleted) THROW 61814, N'Host-organization links and their states are append-only.', 1; END;
GO
