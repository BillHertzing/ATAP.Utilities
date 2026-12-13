/*
  V00052 Commander own profile (V6 phase B), ATAPUtilities.Database 0.1.44. Drafted 2026-12-12; numbered at commit (A44).
  A forward migration: earlier scripts are never edited.
  Plan: D:\ATAPArtifacts\AgentWork\Sprint0017\V6UserCodeScope\V6-User-Code-Scope.md, phase B (B1, B2, B3).
  Bill, 2026-12-12: "Yes, draft B". Decisions it follows: D3 (trust the V6 signed-in identity's email now; the peppered
  lookup-key check is deferred to a hardening sprint, SC-0608), D4 (no Role on the profile; add B3; keep the
  Primitives User tabs), C4 (log, do not swallow, preference failures: a C# matter).
  Bill, 2026-12-13 (B3): "User list: visible to Owners and Administrators".

  Why: AceCommander's profile, settings and preference code still uses EF tables and raw SQL under the pre-V6 shape. The
  V6 service account holds no table grant on Ace.User, Ace.UserInformation, Ace.UserSettings or Ace.UserPreferences
  and no EXECUTE on Ace.usp_GetDecryptedUserInformation (verified on Experimental, 2026-12-11). V6 has no procedure for
  these. This migration adds them. It grants nothing on any table.

  Creates five procedures, each granted EXECUTE to [AceCommander] (V00033; the service reaches it through
  [AceCommanderService], V00041):
    Ace.ReadOwnProfile             the caller's decrypted profile and settings, with both row versions.
    Ace.SaveOwnProfile             first and last name (encrypted here) and settings, in one transaction, with optimistic
                                   concurrency on both rows. Creates a missing profile or settings row.
    Ace.ReadOwnPreferences         the caller's colour scheme.
    Ace.SaveOwnPreferences         sets the caller's colour scheme (creates the row if missing).
    Ace.ReadOrganizationUserDirectory  B3: the accounts in the organizations where the caller holds the B3 role now. No
                                   ciphertext, no credential data.
  Ace.usp_GetDecryptedUserInformation (V00031) is NOT granted. ReadOwnProfile calls it after its own ownership check
  (ownership chaining, both owned by dbo), so the service can decrypt only its signed-in user's row.

  Caller identity. Every procedure takes @UserId and @AccountPhiloteId: the circuit's UserId and PhiloteId claims, which
  V6 sign-in published. They must name an active account now (AceAuth.CurrentActiveAccount, V00032) with that Philote.
  Otherwise 61820. The service is the trusted caller (as for every other Commander procedure); this check stops a
  stale or mismatched identity, not a hostile service.

  Encryption. The PII keys stay with AceCommander (secrets UserPii PassphraseV1/V2) and are passed per call, as the
  existing C# does today. A procedure receives both and uses the one that matches the row's EncryptionKeyVersion. New
  rows use @NewRowKeyVersion (AceCommander uses 1 today). Plaintext and keys are never returned in errors.

  Refusals (61820-61829, next to V00031's profile codes 61810-61814; the coordinator confirmed the block free, 2026-12-12):
    61820 refused: the caller is not an active account with that Philote.
    61821 refused: missing or invalid value.
    61822 conflict: the profile row changed since it was read (row version mismatch, or a row now exists/is gone).
    61823 conflict: the settings row changed since it was read.
    61824 refused: no profile row exists and no email was given to create one (the Contact CHECK needs Email or Phone).
    61825 refused: the PII key for the row's encryption version is missing or blank.
    61826-61828 the read-only boundary verifier (Database/Verify/V6/Verify_V6_CommanderOwnProfile_*.sql).
    61829 migration precondition only.
  The decrypt procedure's own refusals 61810-61813 can surface through ReadOwnProfile unchanged.
*/
SET NOCOUNT ON;
SET XACT_ABORT ON;

IF OBJECT_ID(N'Ace.usp_GetDecryptedUserInformation', N'P') IS NULL
   OR OBJECT_ID(N'AceAuth.CurrentActiveAccount', N'IF') IS NULL
   OR OBJECT_ID(N'Ace.OrganizationRolesAt', N'IF') IS NULL
   OR DATABASE_PRINCIPAL_ID(N'AceCommander') IS NULL
   OR OBJECT_ID(N'Ace.ReadOwnProfile', N'P') IS NOT NULL
    THROW 61829, N'Commander-own-profile requires V00031, V00032, V00033 and V00040, and must not run twice.', 1;
GO

/* The caller's profile and settings. One row, always: profile columns are NULL when no profile row exists
   (ProfileRowVersion NULL), settings columns NULL when no settings row exists (SettingsRowVersion NULL).
   @PassphraseV1/@PassphraseV2: the PII keys; only the one for the stored row's version is used, and only when a profile
   row exists. */
CREATE PROCEDURE [Ace].[ReadOwnProfile]
    @UserId uniqueidentifier, @AccountPhiloteId uniqueidentifier,
    @PassphraseV1 nvarchar(500), @PassphraseV2 nvarchar(500)
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;
    IF @UserId IS NULL OR @AccountPhiloteId IS NULL
        THROW 61821, N'Profile read refused: missing or invalid value.', 1;
    IF NOT EXISTS (SELECT 1 FROM AceAuth.CurrentActiveAccount(@UserId, SYSUTCDATETIME()) WHERE PhiloteId = @AccountPhiloteId)
        THROW 61820, N'Profile access refused.', 1;

    DECLARE @version tinyint, @profileRow binary(8);
    SELECT @version = EncryptionKeyVersion, @profileRow = CAST([RowVersion] AS binary(8))
    FROM Ace.UserInformation WHERE UserId = @UserId;

    DECLARE @plain TABLE (UserId uniqueidentifier, FirstName nvarchar(200), LastName nvarchar(200), Email nvarchar(500),
                          Phone nvarchar(50), EncryptionKeyVersion tinyint);
    IF @profileRow IS NOT NULL
    BEGIN
        DECLARE @key nvarchar(500) = CASE @version WHEN 1 THEN @PassphraseV1 WHEN 2 THEN @PassphraseV2 END;
        IF @key IS NULL OR LEN(@key) = 0
            THROW 61825, N'Profile key is unavailable.', 1;
        /* The decrypt procedure re-reads the row once and refuses a changed version (61812). */
        INSERT INTO @plain EXEC Ace.usp_GetDecryptedUserInformation @UserId, @key, @version;
        IF (SELECT COUNT(*) FROM @plain) <> 1
            THROW 61822, N'Profile changed while it was read.', 1;
    END;

    SELECT @UserId AS UserId,
           p.FirstName, p.LastName, p.Email, p.Phone, p.EncryptionKeyVersion,
           @profileRow AS ProfileRowVersion,
           s.PreferredTheme, s.IsDarkMode, s.[Language], s.TimeZoneId,
           CAST(s.[RowVersion] AS binary(8)) AS SettingsRowVersion
    FROM (SELECT 1 AS one) AS anchor
    LEFT JOIN @plain AS p ON 1 = 1
    LEFT JOIN Ace.UserSettings AS s ON s.UserId = @UserId;
END;
GO

/* Saves the caller's first and last name and settings in one transaction.
   Profile: @ExpectedProfileRowVersion NULL means "no row was read"; a row is then created, encrypted with
   @NewRowKeyVersion, with @Email as its contact (D3: the V6 signed-in identity's email). Otherwise the row must still
   have that version; FirstName and LastName are re-encrypted with the row's own key version, and Email, Phone and the
   key version are kept.
   Settings: the same rule with @ExpectedSettingsRowVersion; a missing row is created.
   New rows are owned by the user: OwnerUserId = CreatedByUserId = @UserId, OwnerOrganizationId NULL (as V00041).
   Result: Disposition 'Saved', ProfileRowVersion, SettingsRowVersion (the new versions). */
CREATE PROCEDURE [Ace].[SaveOwnProfile]
    @UserId uniqueidentifier, @AccountPhiloteId uniqueidentifier,
    @PassphraseV1 nvarchar(500), @PassphraseV2 nvarchar(500), @NewRowKeyVersion tinyint,
    @Email nvarchar(500), @FirstName nvarchar(200), @LastName nvarchar(200),
    @ExpectedProfileRowVersion binary(8),
    @PreferredTheme nvarchar(200), @IsDarkMode bit, @Language nvarchar(200), @TimeZoneId nvarchar(100),
    @ExpectedSettingsRowVersion binary(8)
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;
    IF @UserId IS NULL OR @AccountPhiloteId IS NULL OR @IsDarkMode IS NULL
       OR @NewRowKeyVersion IS NULL OR @NewRowKeyVersion NOT IN (1, 2)
        THROW 61821, N'Profile save refused: missing or invalid value.', 1;
    DECLARE @now datetime2(7) = SYSUTCDATETIME();
    IF NOT EXISTS (SELECT 1 FROM AceAuth.CurrentActiveAccount(@UserId, @now) WHERE PhiloteId = @AccountPhiloteId)
        THROW 61820, N'Profile access refused.', 1;

    BEGIN TRANSACTION;
        DECLARE @version tinyint, @profileRow binary(8), @settingsRow binary(8);
        SELECT @version = EncryptionKeyVersion, @profileRow = CAST([RowVersion] AS binary(8))
        FROM Ace.UserInformation WITH (UPDLOCK, HOLDLOCK) WHERE UserId = @UserId;
        SELECT @settingsRow = CAST([RowVersion] AS binary(8))
        FROM Ace.UserSettings WITH (UPDLOCK, HOLDLOCK) WHERE UserId = @UserId;

        /* NULL-safe: a row that exists when the caller read none (or the reverse) is a conflict. A plain
           NOT (... OR @a = @b) would be UNKNOWN there and let the save through (found by B4 T10). */
        IF (@profileRow IS NULL AND @ExpectedProfileRowVersion IS NOT NULL)
           OR (@profileRow IS NOT NULL AND (@ExpectedProfileRowVersion IS NULL OR @profileRow <> @ExpectedProfileRowVersion))
            THROW 61822, N'Profile changed since it was read.', 1;
        IF (@settingsRow IS NULL AND @ExpectedSettingsRowVersion IS NOT NULL)
           OR (@settingsRow IS NOT NULL AND (@ExpectedSettingsRowVersion IS NULL OR @settingsRow <> @ExpectedSettingsRowVersion))
            THROW 61823, N'Settings changed since they were read.', 1;

        DECLARE @keyVersion tinyint = ISNULL(@version, @NewRowKeyVersion);
        DECLARE @key nvarchar(500) = CASE @keyVersion WHEN 1 THEN @PassphraseV1 WHEN 2 THEN @PassphraseV2 END;
        IF @key IS NULL OR LEN(@key) = 0
            THROW 61825, N'Profile key is unavailable.', 1;

        IF @profileRow IS NULL
        BEGIN
            IF @Email IS NULL OR LEN(@Email) = 0
                THROW 61824, N'Profile save refused: an email is required to create the profile.', 1;
            INSERT INTO Ace.UserInformation (OwnerUserId, OwnerOrganizationId, CreatedByUserId, UserId,
                FirstName, LastName, Email, Phone, EncryptionKeyVersion)
            VALUES (@UserId, NULL, @UserId, @UserId,
                ENCRYPTBYPASSPHRASE(@key, @FirstName), ENCRYPTBYPASSPHRASE(@key, @LastName),
                ENCRYPTBYPASSPHRASE(@key, @Email), NULL, @keyVersion);
        END
        ELSE
            UPDATE Ace.UserInformation
            SET FirstName = ENCRYPTBYPASSPHRASE(@key, @FirstName), LastName = ENCRYPTBYPASSPHRASE(@key, @LastName)
            WHERE UserId = @UserId;

        IF @settingsRow IS NULL
            INSERT INTO Ace.UserSettings (OwnerUserId, OwnerOrganizationId, CreatedByUserId, UserId,
                PreferredTheme, IsDarkMode, [Language], TimeZoneId)
            VALUES (@UserId, NULL, @UserId, @UserId, @PreferredTheme, @IsDarkMode, @Language, @TimeZoneId);
        ELSE
            UPDATE Ace.UserSettings
            SET PreferredTheme = @PreferredTheme, IsDarkMode = @IsDarkMode, [Language] = @Language, TimeZoneId = @TimeZoneId
            WHERE UserId = @UserId;
    COMMIT TRANSACTION;

    SELECT N'Saved' AS Disposition,
           (SELECT CAST([RowVersion] AS binary(8)) FROM Ace.UserInformation WHERE UserId = @UserId) AS ProfileRowVersion,
           (SELECT CAST([RowVersion] AS binary(8)) FROM Ace.UserSettings WHERE UserId = @UserId) AS SettingsRowVersion;
END;
GO

/* The caller's colour scheme. No row: an empty result (the C# falls back to local storage, then 'default'). */
CREATE PROCEDURE [Ace].[ReadOwnPreferences]
    @UserId uniqueidentifier, @AccountPhiloteId uniqueidentifier
AS
BEGIN
    SET NOCOUNT ON;
    IF @UserId IS NULL OR @AccountPhiloteId IS NULL
        THROW 61821, N'Preference read refused: missing or invalid value.', 1;
    IF NOT EXISTS (SELECT 1 FROM AceAuth.CurrentActiveAccount(@UserId, SYSUTCDATETIME()) WHERE PhiloteId = @AccountPhiloteId)
        THROW 61820, N'Preference access refused.', 1;
    SELECT ColorScheme, UpdatedUtc FROM Ace.UserPreferences WHERE UserId = @UserId;
END;
GO

/* Sets the caller's colour scheme; last writer wins (as today). Creates the row, owned by the user, if missing.
   Result: Disposition ('Created', 'Changed' or 'Unchanged') and UpdatedUtc. */
CREATE PROCEDURE [Ace].[SaveOwnPreferences]
    @UserId uniqueidentifier, @AccountPhiloteId uniqueidentifier, @ColorScheme nvarchar(200)
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;
    IF @UserId IS NULL OR @AccountPhiloteId IS NULL
       OR @ColorScheme IS NULL OR LEN(@ColorScheme) = 0 OR @ColorScheme <> LTRIM(RTRIM(@ColorScheme))
        THROW 61821, N'Preference save refused: missing or invalid value.', 1;
    DECLARE @now datetime2(7) = SYSUTCDATETIME();
    IF NOT EXISTS (SELECT 1 FROM AceAuth.CurrentActiveAccount(@UserId, @now) WHERE PhiloteId = @AccountPhiloteId)
        THROW 61820, N'Preference access refused.', 1;
    DECLARE @disposition nvarchar(16), @current nvarchar(max);
    BEGIN TRANSACTION;
        SELECT @current = ColorScheme FROM Ace.UserPreferences WITH (UPDLOCK, HOLDLOCK) WHERE UserId = @UserId;
        IF @@ROWCOUNT = 0
        BEGIN
            INSERT INTO Ace.UserPreferences (OwnerUserId, OwnerOrganizationId, CreatedByUserId, UserId, ColorScheme, UpdatedUtc)
            VALUES (@UserId, NULL, @UserId, @UserId, @ColorScheme, @now);
            SET @disposition = N'Created';
        END
        ELSE IF @current = @ColorScheme COLLATE Latin1_General_100_BIN2
            SET @disposition = N'Unchanged';
        ELSE
        BEGIN
            UPDATE Ace.UserPreferences SET ColorScheme = @ColorScheme, UpdatedUtc = @now WHERE UserId = @UserId;
            SET @disposition = N'Changed';
        END;
    COMMIT TRANSACTION;
    SELECT @disposition AS Disposition, UpdatedUtc FROM Ace.UserPreferences WHERE UserId = @UserId;
END;
GO

/* B3, for the Primitives User tabs: one row per (organization, account) for every organization in which the caller
   holds the B3-VISIBILITY role now, listing each account whose person is a member of it. Account status is the user's state now (NULL when
   none covers now). Settings are clear text; the profile is reported only as present or absent, with its key version:
   no ciphertext, no email, no credential data. A caller who is neither an Owner nor an Administrator anywhere gets an empty
   result, not a refusal (the page shows "nothing to show"). Who may read it is one predicate, marked B3-VISIBILITY below:
   Owner or Administrator (Bill, 2026-12-13). */
CREATE PROCEDURE [Ace].[ReadOrganizationUserDirectory]
    @UserId uniqueidentifier, @AccountPhiloteId uniqueidentifier
AS
BEGIN
    SET NOCOUNT ON;
    IF @UserId IS NULL OR @AccountPhiloteId IS NULL
        THROW 61821, N'Directory read refused: missing or invalid value.', 1;
    DECLARE @now datetime2(7) = SYSUTCDATETIME();
    IF NOT EXISTS (SELECT 1 FROM AceAuth.CurrentActiveAccount(@UserId, @now) WHERE PhiloteId = @AccountPhiloteId)
        THROW 61820, N'Directory access refused.', 1;

    WITH owned AS
    (
        SELECT DISTINCT m.OrganizationId
        FROM Ace.[User] AS caller
        JOIN Ace.Membership AS m ON m.PersonId = caller.PersonId
        WHERE caller.UserId = @UserId
          /* B3-VISIBILITY: the single rule for who may read the directory. Bill, 2026-12-13: Owner or Administrator,
             the same roles as Ace.UserAdministersOrganizationAt (V00040). */
          AND EXISTS (SELECT 1 FROM Ace.OrganizationRolesAt(@UserId, m.OrganizationId, @now) AS r
                      WHERE r.RoleCode IN ('Owner', 'Administrator'))
    )
    SELECT o.OrganizationId, o.DisplayName AS OrganizationDisplayName,
           u.UserId, u.PhiloteId, u.PersonId, p.DisplayName AS PersonDisplayName,
           st.StatusCode AS AccountStatus,
           CAST(CASE WHEN i.UserId IS NULL THEN 0 ELSE 1 END AS bit) AS HasProfile, i.EncryptionKeyVersion,
           s.PreferredTheme, s.IsDarkMode, s.[Language], s.TimeZoneId
    FROM owned
    JOIN Ace.Organization AS o ON o.OrganizationId = owned.OrganizationId
    JOIN Ace.Membership AS mm ON mm.OrganizationId = owned.OrganizationId
    JOIN Ace.Person AS p ON p.PersonId = mm.PersonId
    JOIN Ace.[User] AS u ON u.PersonId = mm.PersonId
    LEFT JOIN Ace.UserState AS st ON st.UserId = u.UserId AND st.ValidFromUtc <= @now
                                 AND (st.ValidToUtc IS NULL OR @now < st.ValidToUtc)
    LEFT JOIN Ace.UserInformation AS i ON i.UserId = u.UserId
    LEFT JOIN Ace.UserSettings AS s ON s.UserId = u.UserId
    ORDER BY o.DisplayName, o.OrganizationId, p.DisplayName, u.UserId;
END;
GO

GRANT EXECUTE ON OBJECT::[Ace].[ReadOwnProfile] TO [AceCommander];
GRANT EXECUTE ON OBJECT::[Ace].[SaveOwnProfile] TO [AceCommander];
GRANT EXECUTE ON OBJECT::[Ace].[ReadOwnPreferences] TO [AceCommander];
GRANT EXECUTE ON OBJECT::[Ace].[SaveOwnPreferences] TO [AceCommander];
GRANT EXECUTE ON OBJECT::[Ace].[ReadOrganizationUserDirectory] TO [AceCommander];
GO
