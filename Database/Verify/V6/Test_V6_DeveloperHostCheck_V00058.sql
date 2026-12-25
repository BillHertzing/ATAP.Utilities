/* Behaviour fixture for Ace.ReadDeveloperHostCheck, cases D1 to D8 of the build plan (D9 and D10 are at the end).
   Run once, as sysadmin, in an EMPTY disposable catalog that Flyway has migrated from nothing to V00058. Ace.SeedOrganization
   refuses an outer transaction, so nothing is rolled back: drop the catalog afterwards, whether the run passes or fails.
   Before this script, on the same connection:
     EXEC sys.sp_set_session_context @key = N'ATAP.V6DeveloperHostCheck58.ExpectedCatalog', @value = N'<exact catalog>', @read_only = 1;
   The set-up procedures return their own result sets. The last result set is FixtureResult. */
SET QUOTED_IDENTIFIER ON; /* sqlcmd turns it off unless it is started with -I. */
SET NOCOUNT ON;
SET XACT_ABORT ON;
DECLARE @catalog nvarchar(128) = TRY_CONVERT(nvarchar(128), SESSION_CONTEXT(N'ATAP.V6DeveloperHostCheck58.ExpectedCatalog'));
IF @catalog IS NULL OR @catalog NOT LIKE N'ATAPUtilities-rehearsal-%' OR @@TRANCOUNT <> 0
   OR DB_NAME() COLLATE Latin1_General_100_BIN2 <> @catalog COLLATE Latin1_General_100_BIN2
   OR NOT EXISTS (SELECT 1 FROM dbo.flyway_schema_history WHERE version = N'00058' AND success = 1 AND checksum = 1612347141)
    THROW 61870, N'The developer host check fixture requires an isolated V00058 catalog.', 1;
IF EXISTS (SELECT 1 FROM Ace.[User]) OR EXISTS (SELECT 1 FROM Ace.Host)
    THROW 61870, N'The fixture requires a catalog without users or hosts.', 1;

DECLARE @source nvarchar(512) = N'Developer host check synthetic fixture', @zone nvarchar(100) = N'UTC', @i int = 1;
DECLARE @user uniqueidentifier = NEWID(), @account uniqueidentifier = NEWID(), @person uniqueidentifier = NEWID(), @member uniqueidentifier = NEWID();
/* @orgA < @orgB, so that the expected order of rows is known. SQL Server compares the last six bytes first. */
DECLARE @orgA uniqueidentifier = 'a0000000-0000-4000-8000-00000000000a', @orgB uniqueidentifier = 'b0000000-0000-4000-8000-00000000000b';
DECLARE @memberB uniqueidentifier = NEWID();
EXEC Ace.BootstrapFirstUser @user, @account, @person, N'Fixture Owner', @orgA, 'Organization', N'Fixture Organization A', @member, @zone, @source;
EXEC Ace.SeedOrganization @orgB, 'Organization', N'Fixture Organization B', @user, @memberB, @source;

/* Three more users, members of organization A only. No shipped procedure adds a plain member without a join code or a
   credential, so the rows are written here in the way Ace.BootstrapFirstUser writes them. */
DECLARE @people TABLE (Name nvarchar(32) PRIMARY KEY, UserId uniqueidentifier, AccountId uniqueidentifier, PersonId uniqueidentifier, MembershipId uniqueidentifier, StateId uniqueidentifier, OrganizationId uniqueidentifier);
INSERT @people VALUES (N'Administrator', NEWID(), NEWID(), NEWID(), NEWID(), NEWID(), @orgA), (N'Member', NEWID(), NEWID(), NEWID(), NEWID(), NEWID(), @orgA),
                      (N'OtherOwner', NEWID(), NEWID(), NEWID(), NEWID(), NEWID(), @orgB);
DECLARE @t datetime2(7) = SYSUTCDATETIME();
INSERT ATAPUtilities.Philote (PhiloteId, AdditionalIdsStub)
    SELECT v.Id, NULL FROM @people CROSS APPLY (VALUES (AccountId), (PersonId), (MembershipId), (StateId)) AS v (Id);
INSERT ATAPUtilities.PhiloteValidityPeriod (PhiloteValidityPeriodId, PhiloteId, PreviousValidToUtc, ValidFromUtc, ValidToUtc)
    SELECT NEWID(), v.Id, NULL, @t, NULL FROM @people CROSS APPLY (VALUES (AccountId), (PersonId), (MembershipId)) AS v (Id);
INSERT Ace.[User] (UserId, PhiloteId, PersonId, OwnerUserId, OwnerOrganizationId, CreatedByUserId)
    SELECT UserId, AccountId, NULL, UserId, NULL, UserId FROM @people;
INSERT Ace.OrganizationFactProvenance (OwnerUserId, OwnerOrganizationId, CreatedByUserId, PhiloteId, PrincipalId, SourceReference, OccurredAtUtc, RecordedAtUtc, OriginKind)
    SELECT UserId, NULL, UserId, PersonId, AccountId, @source, @t, @t, 'Manual' FROM @people
    UNION ALL SELECT UserId, NULL, UserId, StateId, AccountId, @source, @t, @t, 'Manual' FROM @people
    UNION ALL SELECT NULL, OrganizationId, UserId, MembershipId, AccountId, @source, @t, @t, 'Manual' FROM @people;
/* Active accounts: since V00057 an account that is not active holds no organization role. */
INSERT Ace.UserState (OwnerUserId, OwnerOrganizationId, CreatedByUserId, UserStateId, UserId, AccountPhiloteId, PhiloteValidityPeriodId, ValidFromUtc, ValidToUtc, StatusCode)
    SELECT p.UserId, NULL, p.UserId, p.StateId, p.UserId, p.AccountId, v.PhiloteValidityPeriodId, @t, NULL, 'Active'
    FROM @people AS p JOIN ATAPUtilities.PhiloteValidityPeriod AS v ON v.PhiloteId = p.AccountId;
INSERT Ace.OrganizationEntity (OwnerUserId, OwnerOrganizationId, CreatedByUserId, EntityId, EntityTypeCode)
    SELECT UserId, NULL, UserId, PersonId, 'Person' FROM @people;
INSERT Ace.Person (OwnerUserId, OwnerOrganizationId, CreatedByUserId, PersonId, DisplayName, ClaimStatusCode)
    SELECT UserId, NULL, UserId, PersonId, N'Fixture ' + Name, 'Self' FROM @people;
UPDATE u SET PersonId = p.PersonId FROM Ace.[User] AS u JOIN @people AS p ON p.UserId = u.UserId;
INSERT Ace.Membership (OwnerUserId, OwnerOrganizationId, CreatedByUserId, MembershipId, PersonId, OrganizationId, IsPrimary, MembershipKindCode)
    SELECT NULL, OrganizationId, UserId, MembershipId, PersonId, OrganizationId, 1, 'Unspecified' FROM @people;
DECLARE @admin uniqueidentifier = (SELECT UserId FROM @people WHERE Name = N'Administrator'),
        @adminPerson uniqueidentifier = (SELECT PersonId FROM @people WHERE Name = N'Administrator'),
        @plain uniqueidentifier = (SELECT UserId FROM @people WHERE Name = N'Member'),
        @plainPerson uniqueidentifier = (SELECT PersonId FROM @people WHERE Name = N'Member'),
        @other uniqueidentifier = (SELECT UserId FROM @people WHERE Name = N'OtherOwner'),
        @otherPerson uniqueidentifier = (SELECT PersonId FROM @people WHERE Name = N'OtherOwner');
EXEC Ace.SetOrganizationRole @orgA, @adminPerson, 'Administrator', 1, @user;
EXEC Ace.SetOrganizationRole @orgA, @plainPerson, 'Member', 1, @user;
EXEC Ace.SetOrganizationRole @orgB, @otherPerson, 'Owner', 1, @user;

DECLARE @row TABLE (HostId uniqueidentifier, DisplayName nvarchar(256), OrganizationId uniqueidentifier, IsDevelopmentHost bit,
    IsMarkedBeforeOwnership bit, CheckedAtUtc datetime2(7));
DECLARE @future datetime2(7), @error int;

/* ---- D1: never marked, a future change, on, off ---- */
DECLARE @h1 uniqueidentifier = NEWID(), @l1 uniqueidentifier = NEWID(), @h1b uniqueidentifier = NEWID(), @l1b uniqueidentifier = NEWID();
EXEC Ace.RegisterHost @h1, N'Fixture D1', @orgA, @l1, @source, @user;
INSERT @row EXEC Ace.ReadDeveloperHostCheck @h1;
IF (SELECT COUNT(*) FROM @row) <> 1
   OR NOT EXISTS (SELECT 1 FROM @row WHERE HostId = @h1 AND DisplayName = N'Fixture D1' AND OrganizationId = @orgA AND IsDevelopmentHost = 0
                  AND IsMarkedBeforeOwnership = 0 AND ABS(DATEDIFF(SECOND, CheckedAtUtc, SYSUTCDATETIME())) < 60)
    THROW 61871, N'D1: a host that was never marked must give one row with 0.', 1;
EXEC Ace.SetHostDevelopmentHost @h1, 1, @user;
WAITFOR DELAY '00:00:00.050';
DELETE @row; INSERT @row EXEC Ace.ReadDeveloperHostCheck @h1;
IF NOT EXISTS (SELECT 1 FROM @row WHERE IsDevelopmentHost = 1 AND IsMarkedBeforeOwnership = 0) THROW 61871, N'D1: a marked host must give 1.', 1;
EXEC Ace.SetHostDevelopmentHost @h1, 0, @user;
WAITFOR DELAY '00:00:00.050';
DELETE @row; INSERT @row EXEC Ace.ReadDeveloperHostCheck @h1;
IF NOT EXISTS (SELECT 1 FROM @row WHERE IsDevelopmentHost = 0 AND IsMarkedBeforeOwnership = 0) THROW 61871, N'D1: a host that is switched off must give 0.', 1;
SET @future = DATEADD(DAY, 1, SYSUTCDATETIME());
EXEC Ace.SetHostDevelopmentHost @h1, 1, @user, @future;
DELETE @row; INSERT @row EXEC Ace.ReadDeveloperHostCheck @h1;
IF NOT EXISTS (SELECT 1 FROM @row WHERE IsDevelopmentHost = 0) THROW 61871, N'D1: a future switch-on must not count yet.', 1;
EXEC Ace.RegisterHost @h1b, N'Fixture D1b', @orgA, @l1b, @source, @user;
EXEC Ace.SetHostDevelopmentHost @h1b, 1, @user;
SET @future = DATEADD(DAY, 1, SYSUTCDATETIME());
EXEC Ace.SetHostDevelopmentHost @h1b, 0, @user, @future;
DELETE @row; INSERT @row EXEC Ace.ReadDeveloperHostCheck @h1b;
IF NOT EXISTS (SELECT 1 FROM @row WHERE IsDevelopmentHost = 1) THROW 61871, N'D1: a future switch-off must not count yet.', 1;

/* ---- D2: unknown host, owner link retired, planned link, shared link only ---- */
DECLARE @unknown uniqueidentifier = NEWID();
DELETE @row; INSERT @row EXEC Ace.ReadDeveloperHostCheck @unknown;
IF EXISTS (SELECT 1 FROM @row) THROW 61872, N'D2: an unknown host must give no row.', 1;
DECLARE @h2 uniqueidentifier = NEWID(), @l2 uniqueidentifier = NEWID(), @l2b uniqueidentifier = NEWID(), @l2c uniqueidentifier = NEWID();
EXEC Ace.RegisterHost @h2, N'Fixture D2', @orgA, @l2, @source, @user;
EXEC Ace.SetHostDevelopmentHost @h2, 1, @user;
WAITFOR DELAY '00:00:00.050';
EXEC Ace.SetHostOrganizationLinkStatus @l2, 'Retired', NULL, @user;
WAITFOR DELAY '00:00:00.050';
DELETE @row; INSERT @row EXEC Ace.ReadDeveloperHostCheck @h2;
IF EXISTS (SELECT 1 FROM @row) THROW 61872, N'D2: a host without an owner must give no row.', 1;
EXEC Ace.CreateHostOrganizationLink @l2b, @h2, @orgA, 'Owner', 'Planned', NULL, NULL, @source, @user;
EXEC Ace.CreateHostOrganizationLink @l2c, @h2, @orgB, 'SharedWith', 'Active', NULL, NULL, @source, @user;
WAITFOR DELAY '00:00:00.050';
DELETE @row; INSERT @row EXEC Ace.ReadDeveloperHostCheck @h2;
IF EXISTS (SELECT 1 FROM @row) THROW 61872, N'D2: a planned owner link and a shared link must give no row.', 1;

/* ---- D3: a new owner inherits no marker ---- */
DECLARE @h3 uniqueidentifier = NEWID(), @l3a uniqueidentifier = NEWID(), @l3b uniqueidentifier = NEWID(), @l3c uniqueidentifier = NEWID(), @l3d uniqueidentifier = NEWID();
EXEC Ace.RegisterHost @h3, N'Fixture D3', @orgA, @l3a, @source, @user;
EXEC Ace.SetHostDevelopmentHost @h3, 1, @user;
WAITFOR DELAY '00:00:00.050';
EXEC Ace.SetHostOrganizationLinkStatus @l3a, 'Retired', NULL, @user;
WAITFOR DELAY '00:00:00.050';
EXEC Ace.CreateHostOrganizationLink @l3b, @h3, @orgB, 'Owner', 'Active', NULL, NULL, @source, @user;
WAITFOR DELAY '00:00:00.050';
DELETE @row; INSERT @row EXEC Ace.ReadDeveloperHostCheck @h3;
IF (SELECT COUNT(*) FROM @row) <> 1 OR NOT EXISTS (SELECT 1 FROM @row WHERE OrganizationId = @orgB AND IsDevelopmentHost = 0 AND IsMarkedBeforeOwnership = 1)
    THROW 61873, N'D3: a new owner must not inherit the marker.', 1;

/* ---- D4, first half: the first owner returns, and nobody changed the marker ---- */
EXEC Ace.SetHostOrganizationLinkStatus @l3b, 'Retired', NULL, @user;
WAITFOR DELAY '00:00:00.050';
EXEC Ace.CreateHostOrganizationLink @l3c, @h3, @orgA, 'Owner', 'Active', NULL, NULL, @source, @user;
WAITFOR DELAY '00:00:00.050';
DELETE @row; INSERT @row EXEC Ace.ReadDeveloperHostCheck @h3;
IF NOT EXISTS (SELECT 1 FROM @row WHERE OrganizationId = @orgA AND IsDevelopmentHost = 1 AND IsMarkedBeforeOwnership = 0)
    THROW 61874, N'D4: the marker of an owner who returns must count again.', 1;

/* ---- D3, second half: the new owner switches the marker off and on ---- */
EXEC Ace.SetHostOrganizationLinkStatus @l3c, 'Retired', NULL, @user;
WAITFOR DELAY '00:00:00.050';
EXEC Ace.CreateHostOrganizationLink @l3d, @h3, @orgB, 'Owner', 'Active', NULL, NULL, @source, @user;
WAITFOR DELAY '00:00:00.050';
EXEC Ace.SetHostDevelopmentHost @h3, 0, @user;
WAITFOR DELAY '00:00:00.050';
DELETE @row; INSERT @row EXEC Ace.ReadDeveloperHostCheck @h3;
IF NOT EXISTS (SELECT 1 FROM @row WHERE OrganizationId = @orgB AND IsDevelopmentHost = 0 AND IsMarkedBeforeOwnership = 0)
    THROW 61873, N'D3: a marker that the new owner switched off must give 0 and 0.', 1;
EXEC Ace.SetHostDevelopmentHost @h3, 1, @user;
WAITFOR DELAY '00:00:00.050';
DELETE @row; INSERT @row EXEC Ace.ReadDeveloperHostCheck @h3;
IF NOT EXISTS (SELECT 1 FROM @row WHERE OrganizationId = @orgB AND IsDevelopmentHost = 1 AND IsMarkedBeforeOwnership = 0)
    THROW 61873, N'D3: a marker that the new owner set must count.', 1;

/* ---- D4, second half: the first owner returns after the other owner changed the marker ---- */
DECLARE @l3e uniqueidentifier = NEWID();
EXEC Ace.SetHostOrganizationLinkStatus @l3d, 'Retired', NULL, @user;
WAITFOR DELAY '00:00:00.050';
EXEC Ace.CreateHostOrganizationLink @l3e, @h3, @orgA, 'Owner', 'Active', NULL, NULL, @source, @user;
WAITFOR DELAY '00:00:00.050';
DELETE @row; INSERT @row EXEC Ace.ReadDeveloperHostCheck @h3;
IF NOT EXISTS (SELECT 1 FROM @row WHERE OrganizationId = @orgA AND IsDevelopmentHost = 0 AND IsMarkedBeforeOwnership = 1)
    THROW 61874, N'D4: the later change by the other owner must count, not the old marker.', 1;

/* ---- D5: a second owner is added after the marker ---- */
DECLARE @h5 uniqueidentifier = NEWID(), @l5a uniqueidentifier = NEWID(), @l5b uniqueidentifier = NEWID();
EXEC Ace.RegisterHost @h5, N'Fixture D5', @orgA, @l5a, @source, @user;
EXEC Ace.SetHostDevelopmentHost @h5, 1, @user;
WAITFOR DELAY '00:00:00.050';
EXEC Ace.CreateHostOrganizationLink @l5b, @h5, @orgB, 'Owner', 'Active', NULL, NULL, @source, @user;
WAITFOR DELAY '00:00:00.050';
DELETE @row; INSERT @row EXEC Ace.ReadDeveloperHostCheck @h5;
IF (SELECT COUNT(*) FROM @row) <> 2
   OR NOT EXISTS (SELECT 1 FROM @row WHERE OrganizationId = @orgA AND IsDevelopmentHost = 1 AND IsMarkedBeforeOwnership = 0)
   OR NOT EXISTS (SELECT 1 FROM @row WHERE OrganizationId = @orgB AND IsDevelopmentHost = 0 AND IsMarkedBeforeOwnership = 1)
    THROW 61875, N'D5: only the owner at the time of the marker may give 1.', 1;

/* ---- D6: two Active Owner links of one organization ---- */
DECLARE @h6 uniqueidentifier = NEWID(), @l6a uniqueidentifier = NEWID(), @l6b uniqueidentifier = NEWID();
EXEC Ace.RegisterHost @h6, N'Fixture D6', @orgA, @l6a, @source, @user;
EXEC Ace.SetHostDevelopmentHost @h6, 1, @user;
WAITFOR DELAY '00:00:00.050';
SET @future = DATEADD(DAY, 1, SYSUTCDATETIME());
EXEC Ace.SetHostOrganizationLinkStatus @l6a, 'Retired', @future, @user;
EXEC Ace.CreateHostOrganizationLink @l6b, @h6, @orgA, 'Owner', 'Active', NULL, NULL, @source, @user;
WAITFOR DELAY '00:00:00.050';
SET @t = SYSUTCDATETIME();
IF (SELECT COUNT(*) FROM Ace.ActiveHostOrganizationLink(@h6, @t)) <> 2 THROW 61876, N'D6: the fixture did not make two Active links.', 1;
DELETE @row; INSERT @row EXEC Ace.ReadDeveloperHostCheck @h6;
IF (SELECT COUNT(*) FROM @row) <> 1 OR NOT EXISTS (SELECT 1 FROM @row WHERE IsDevelopmentHost = 1)
    THROW 61876, N'D6: two Active links of one organization must give one row.', 1;

/* ---- D7: the approver ---- */
DELETE @row; INSERT @row EXEC Ace.ReadDeveloperHostCheck @h6, @user;
IF (SELECT COUNT(*) FROM @row WHERE IsDevelopmentHost = 1) <> 1 THROW 61877, N'D7: an Owner must get the row.', 1;
DELETE @row; INSERT @row EXEC Ace.ReadDeveloperHostCheck @h6, @admin;
IF (SELECT COUNT(*) FROM @row WHERE IsDevelopmentHost = 1) <> 1 THROW 61877, N'D7: an Administrator must get the row.', 1;
/* With two owners, an approver gets only the organizations that they administer. */
DELETE @row; INSERT @row EXEC Ace.ReadDeveloperHostCheck @h5, @other;
IF (SELECT COUNT(*) FROM @row) <> 1 OR NOT EXISTS (SELECT 1 FROM @row WHERE OrganizationId = @orgB AND IsDevelopmentHost = 0)
    THROW 61877, N'D7: an approver must get only their own organization.', 1;
SET @error = 0;
BEGIN TRY EXEC Ace.ReadDeveloperHostCheck @h6, @plain; END TRY BEGIN CATCH SET @error = ERROR_NUMBER(); IF XACT_STATE() <> 0 ROLLBACK; END CATCH;
IF @error <> 63603 THROW 61877, N'D7: a Member must be refused with 63603.', 1;
SET @error = 0;
BEGIN TRY EXEC Ace.ReadDeveloperHostCheck @h6, @other; END TRY BEGIN CATCH SET @error = ERROR_NUMBER(); IF XACT_STATE() <> 0 ROLLBACK; END CATCH;
IF @error <> 63603 THROW 61877, N'D7: an Owner of another organization must be refused with 63603.', 1;

/* ---- D8: empty and all-zero IDs ---- */
DECLARE @zero uniqueidentifier = '00000000-0000-0000-0000-000000000000';
WHILE @i <= 3
BEGIN
    SET @error = 0;
    BEGIN TRY
        IF @i = 1 EXEC Ace.ReadDeveloperHostCheck NULL;
        IF @i = 2 EXEC Ace.ReadDeveloperHostCheck @zero;
        IF @i = 3 EXEC Ace.ReadDeveloperHostCheck @h6, @zero;
    END TRY
    BEGIN CATCH SET @error = ERROR_NUMBER(); IF XACT_STATE() <> 0 ROLLBACK; END CATCH;
    IF @error <> 63449 THROW 61878, N'D8: an empty or all-zero ID must be refused with 63449.', 1;
    SET @i += 1;
END;

SELECT N'V6DH58 cases D1 to D8 passed' AS FixtureResult;
/* D9, in Experimental after the migration, read only, with UTAT022's HostId from AceCommander's configuration:
     EXEC Ace.ReadDeveloperHostCheck @HostId = '<HostId>';   -- expected: IsDevelopmentHost 1
   D10, in the disposable catalog: run the migration file a second time with sqlcmd -b.
     Expected: error 63606, and OBJECT_DEFINITION of the procedure stays the same. Also run it in a catalog at V00039:
     expected 63606 and no Ace.ReadDeveloperHostCheck. */
