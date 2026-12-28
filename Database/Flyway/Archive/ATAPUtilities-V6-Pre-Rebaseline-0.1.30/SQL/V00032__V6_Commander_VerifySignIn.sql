-- V00110 proposal for review. Requires the owned AceAuth schema and unique Ace.User.UserId.
CREATE TABLE [AceAuth].[UserCredential]
(
    [UserId] uniqueidentifier NOT NULL,
    [PasswordHash] varchar(512) COLLATE Latin1_General_100_BIN2 NOT NULL,
    [HashAlgorithmName] varchar(32) COLLATE Latin1_General_100_BIN2 NOT NULL,
    [HashParameters] varchar(128) COLLATE Latin1_General_100_BIN2 NOT NULL,
    [EmailLookupKey] binary(32) NOT NULL,
    [PepperKeyVersion] tinyint NOT NULL CONSTRAINT [DF_UserCredential_PepperKeyVersion] DEFAULT (1),
    [CreatedAtUtc] datetime2(7) NOT NULL,
    [ChangedAtUtc] datetime2(7) NOT NULL,
    [RowVersion] rowversion NOT NULL,
    CONSTRAINT [PK_UserCredential] PRIMARY KEY ([UserId]),
    CONSTRAINT [FK_UserCredential_User] FOREIGN KEY ([UserId]) REFERENCES [Ace].[User] ([UserId]),
    CONSTRAINT [UQ_UserCredential_EmailLookupKey] UNIQUE ([EmailLookupKey]),
    CONSTRAINT [CK_UserCredential_PepperKeyVersion] CHECK ([PepperKeyVersion] BETWEEN 0 AND 10),
    CONSTRAINT [CK_UserCredential_Chronology] CHECK ([ChangedAtUtc] >= [CreatedAtUtc]),
    CONSTRAINT [CK_UserCredential_Encoding] CHECK (
        [HashAlgorithmName] = 'argon2id' AND DATALENGTH([HashAlgorithmName]) = 8
        AND LEFT([PasswordHash], 15) = '$argon2id$v=19$'
        AND DATALENGTH([HashParameters]) > 0)
);
GO
-- Private input to the decision transaction. Host, membership, caller and lockout checks are additional.
CREATE FUNCTION [AceAuth].[CurrentActiveAccount]
(
    @UserId uniqueidentifier,
    @EffectiveAtUtc datetime2(7)
)
RETURNS TABLE
AS RETURN
(
    SELECT u.UserId, u.PhiloteId, u.PersonId, state.UserStateId
    FROM [Ace].[User] AS u
    JOIN [ATAPUtilities].[PhiloteValidityPeriod] AS period
      ON period.PhiloteId=u.PhiloteId
    JOIN [Ace].[UserState] AS state
      ON state.UserId=u.UserId AND state.AccountPhiloteId=u.PhiloteId
     AND state.PhiloteValidityPeriodId=period.PhiloteValidityPeriodId
    WHERE u.UserId=@UserId AND u.PersonId IS NOT NULL
      AND u.UserId<>'5d2e8f3c-1a7b-4c9d-b4e5-6f7a8b9c0d1e'
      AND u.PhiloteId<>'3a7f1b9e-4c2d-4e8f-a5b6-7c8d9e0f1a2b'
      AND period.ValidFromUtc<=@EffectiveAtUtc AND (period.ValidToUtc IS NULL OR @EffectiveAtUtc<period.ValidToUtc)
      AND state.ValidFromUtc<=@EffectiveAtUtc AND (state.ValidToUtc IS NULL OR @EffectiveAtUtc<state.ValidToUtc)
      AND state.StatusCode='Active' AND state.ValidFromUtc>=period.ValidFromUtc
      AND (period.ValidToUtc IS NULL OR (state.ValidToUtc IS NOT NULL AND state.ValidToUtc<=period.ValidToUtc))
      AND NOT EXISTS (
          SELECT 1 FROM [Ace].[UserState] AS other
          WHERE other.UserId=u.UserId AND other.UserStateId<>state.UserStateId
            AND other.ValidFromUtc<=@EffectiveAtUtc AND (other.ValidToUtc IS NULL OR @EffectiveAtUtc<other.ValidToUtc))
      AND NOT EXISTS (
          SELECT 1 FROM [ATAPUtilities].[PhiloteValidityPeriod] AS other
          WHERE other.PhiloteId=u.PhiloteId AND other.PhiloteValidityPeriodId<>period.PhiloteValidityPeriodId
            AND other.ValidFromUtc<=@EffectiveAtUtc AND (other.ValidToUtc IS NULL OR @EffectiveAtUtc<other.ValidToUtc))
);
GO
-- Private auth storage. Phase enforcement, expiry, and eligibility precede public execution.
CREATE TABLE [AceAuth].[SignInAttempt]
(
    [AttemptId] uniqueidentifier NOT NULL CONSTRAINT [PK_AceAuth_SignInAttempt] PRIMARY KEY,
    [CatalogGenerationId] uniqueidentifier NOT NULL,
    [ServiceLoginSid] varbinary(85) NOT NULL,
    [DatabasePrincipalSid] varbinary(85) NOT NULL,
    [PresentationBinding] binary(32) NOT NULL,
    [RequestNonce] uniqueidentifier NOT NULL,
    [UserId] uniqueidentifier NULL,
    [CredentialRevision] binary(8) NULL,
    [BeganAtUtc] datetime2(7) NOT NULL,
    [ExpiresAtUtc] datetime2(7) NOT NULL,
    CONSTRAINT [FK_SignInAttempt_User] FOREIGN KEY ([UserId]) REFERENCES [Ace].[User] ([UserId]),
    CONSTRAINT [UQ_SignInAttempt_Presentation] UNIQUE
        ([CatalogGenerationId], [ServiceLoginSid], [DatabasePrincipalSid], [PresentationBinding], [RequestNonce]),
    CONSTRAINT [UQ_SignInAttempt_Generation] UNIQUE ([CatalogGenerationId], [AttemptId]),
    CONSTRAINT [CK_SignInAttempt_Binding] CHECK (DATALENGTH([ServiceLoginSid]) > 0
        AND DATALENGTH([DatabasePrincipalSid]) > 0 AND [BeganAtUtc] < [ExpiresAtUtc]),
    CONSTRAINT [CK_SignInAttempt_Subject] CHECK
        (([UserId] IS NULL AND [CredentialRevision] IS NULL) OR
         ([UserId] IS NOT NULL AND [CredentialRevision] IS NOT NULL))
);

CREATE TABLE [AceAuth].[SignInCounter]
(
    [UserId] uniqueidentifier NOT NULL CONSTRAINT [PK_AceAuth_SignInCounter] PRIMARY KEY,
    [FailureCount] int NOT NULL,
    [WindowStartedUtc] datetime2(7) NULL,
    [LockedUntilUtc] datetime2(7) NULL,
    [CounterEpoch] bigint NOT NULL,
    CONSTRAINT [FK_SignInCounter_User] FOREIGN KEY ([UserId]) REFERENCES [Ace].[User] ([UserId]),
    CONSTRAINT [CK_SignInCounter_Count] CHECK ([CounterEpoch] >= 0 AND
        (([FailureCount] = 0 AND [WindowStartedUtc] IS NULL AND [LockedUntilUtc] IS NULL)
         OR ([FailureCount] > 0 AND [WindowStartedUtc] IS NOT NULL AND
             ([LockedUntilUtc] IS NULL OR [WindowStartedUtc] < [LockedUntilUtc]))))
);
-- The Begin snapshot's counter epoch lets Complete fence an intervening lockout/reset.
ALTER TABLE [AceAuth].[SignInAttempt] ADD [CounterEpochAtBegin] bigint NULL;
ALTER TABLE [AceAuth].[SignInAttempt] ADD CONSTRAINT [CK_SignInAttempt_Epoch] CHECK
    (([UserId] IS NULL AND [CounterEpochAtBegin] IS NULL) OR
     ([UserId] IS NOT NULL AND [CounterEpochAtBegin] IS NOT NULL AND [CounterEpochAtBegin] >= 0));

CREATE TABLE [AceAuth].[SignInEvent]
(
    [CatalogGenerationId] uniqueidentifier NOT NULL,
    [AttemptId] uniqueidentifier NOT NULL,
    [DecidedAtUtc] datetime2(7) NOT NULL,
    [OutcomeCode] varchar(16) COLLATE Latin1_General_100_BIN2 NOT NULL,
    [Locked] bit NOT NULL,
    CONSTRAINT [PK_AceAuth_SignInEvent] PRIMARY KEY ([CatalogGenerationId], [AttemptId]),
    CONSTRAINT [FK_SignInEvent_Attempt] FOREIGN KEY ([CatalogGenerationId], [AttemptId])
        REFERENCES [AceAuth].[SignInAttempt] ([CatalogGenerationId], [AttemptId]),
    CONSTRAINT [CK_SignInEvent_Outcome] CHECK ([OutcomeCode] IN ('Match','Mismatch','Refused','Unavailable')
        AND ([OutcomeCode] <> 'Match' OR [Locked] = 0))
);
GO
CREATE TRIGGER [AceAuth].[TR_SignInEvent_AppendOnly] ON [AceAuth].[SignInEvent]
AFTER DELETE, UPDATE AS
BEGIN
    SET NOCOUNT ON;
    IF EXISTS (SELECT 1 FROM deleted) THROW 51401, 'Sign-in decisions are append-only.', 1;
END;
GO
CREATE TABLE AceAuth.SignInDeployment (
    SingletonId tinyint NOT NULL PRIMARY KEY CHECK (SingletonId=1),
    GenerationId uniqueidentifier NOT NULL,
    ServiceLoginSid varbinary(85) NOT NULL CHECK (DATALENGTH(ServiceLoginSid)>0),
    DatabasePrincipalSid varbinary(85) NOT NULL CHECK (DATALENGTH(DatabasePrincipalSid)>0),
    ComparisonProfile varchar(128) COLLATE Latin1_General_100_BIN2 NOT NULL CHECK (LEN(ComparisonProfile)>0),
    KdfParameters varchar(128) COLLATE Latin1_General_100_BIN2 NOT NULL CHECK (LEN(KdfParameters)>0),
    PepperKeyVersion tinyint NOT NULL CHECK (PepperKeyVersion BETWEEN 0 AND 10),
    AttemptSeconds int NOT NULL CHECK (AttemptSeconds BETWEEN 1 AND 86400),
    FailureThreshold int NOT NULL CHECK (FailureThreshold BETWEEN 1 AND 1000000),
    WindowSeconds int NOT NULL CHECK (WindowSeconds BETWEEN 1 AND 31536000),
    LockSeconds int NOT NULL CHECK (LockSeconds BETWEEN 1 AND 31536000),
    PolicyRevision rowversion NOT NULL
);
ALTER TABLE AceAuth.SignInAttempt ADD
    HostId uniqueidentifier NOT NULL,
    EndUserSid nvarchar(184) COLLATE Latin1_General_100_BIN2 NOT NULL,
    ObservationReference nvarchar(512) COLLATE Latin1_General_100_BIN2 NOT NULL,
    PolicyRevisionAtBegin binary(8) NOT NULL;
GO
CREATE FUNCTION AceAuth.EligibleSubject(@UserId uniqueidentifier, @HostId uniqueidentifier, @EndUserSid nvarchar(184), @AtUtc datetime2(7))
RETURNS TABLE AS RETURN (
    SELECT a.UserId,a.PhiloteId,a.PersonId
    FROM AceAuth.CurrentActiveAccount(@UserId,@AtUtc) a
    JOIN Ace.Person p ON p.PersonId=a.PersonId
    JOIN Ace.Host h ON h.HostId=@HostId
    WHERE EXISTS (SELECT 1 FROM ATAPUtilities.PhiloteValidityPeriod v WHERE v.PhiloteId=p.PersonId
        AND v.ValidFromUtc<=@AtUtc AND (v.ValidToUtc IS NULL OR @AtUtc<v.ValidToUtc))
      AND EXISTS (SELECT 1 FROM ATAPUtilities.PhiloteValidityPeriod v WHERE v.PhiloteId=h.HostId
        AND v.ValidFromUtc<=@AtUtc AND (v.ValidToUtc IS NULL OR @AtUtc<v.ValidToUtc))
      AND (SELECT COUNT_BIG(*) FROM Ace.UserIdentityBinding b JOIN ATAPUtilities.PhiloteValidityPeriod v ON v.PhiloteId=b.BindingId
          WHERE b.HostId=@HostId AND b.IdentityKindCode='LocalAccount'
            AND b.SecurityIdentifier COLLATE Latin1_General_100_BIN2=@EndUserSid AND DATALENGTH(b.SecurityIdentifier)=DATALENGTH(@EndUserSid)
            AND v.ValidFromUtc<=@AtUtc AND (v.ValidToUtc IS NULL OR @AtUtc<v.ValidToUtc))=1
      AND EXISTS (SELECT 1 FROM Ace.UserIdentityBinding b JOIN ATAPUtilities.PhiloteValidityPeriod v ON v.PhiloteId=b.BindingId
          JOIN Ace.UserIdentityBindingState s ON s.BindingId=b.BindingId AND s.PhiloteValidityPeriodId=v.PhiloteValidityPeriodId
          WHERE b.UserId=a.UserId AND b.HostId=@HostId AND b.IdentityKindCode='LocalAccount'
            AND b.SecurityIdentifier COLLATE Latin1_General_100_BIN2=@EndUserSid AND DATALENGTH(b.SecurityIdentifier)=DATALENGTH(@EndUserSid)
            AND v.ValidFromUtc<=@AtUtc AND (v.ValidToUtc IS NULL OR @AtUtc<v.ValidToUtc)
            AND s.ValidFromUtc<=@AtUtc AND (s.ValidToUtc IS NULL OR @AtUtc<s.ValidToUtc)
            AND s.ValidFromUtc>=v.ValidFromUtc AND (v.ValidToUtc IS NULL OR s.ValidToUtc<=v.ValidToUtc)
            AND s.StatusCode='Verified' AND LEN(s.ObservationReference)>0 AND s.VerifiedByActorId IS NOT NULL AND s.VerifiedAtUtc<=@AtUtc
            AND NOT EXISTS (SELECT 1 FROM Ace.UserIdentityBindingState other WHERE other.BindingId=b.BindingId
                AND other.BindingStateId<>s.BindingStateId AND other.ValidFromUtc<=@AtUtc AND (other.ValidToUtc IS NULL OR @AtUtc<other.ValidToUtc)))
      AND EXISTS (SELECT 1 FROM Ace.Membership m JOIN Ace.Organization o ON o.OrganizationId=m.OrganizationId
          JOIN Ace.HostAffiliation hfa ON hfa.OrganizationId=o.OrganizationId AND hfa.HostId=@HostId
          JOIN ATAPUtilities.PhiloteValidityPeriod mp ON mp.PhiloteId=m.MembershipId
          JOIN ATAPUtilities.PhiloteValidityPeriod op ON op.PhiloteId=o.OrganizationId
          JOIN ATAPUtilities.PhiloteValidityPeriod ap ON ap.PhiloteId=hfa.HostAffiliationId
          WHERE m.PersonId=a.PersonId AND hfa.AffiliationKindCode IN ('Owner','SharedWith')
            AND mp.ValidFromUtc<=@AtUtc AND (mp.ValidToUtc IS NULL OR @AtUtc<mp.ValidToUtc)
            AND op.ValidFromUtc<=@AtUtc AND (op.ValidToUtc IS NULL OR @AtUtc<op.ValidToUtc)
            AND ap.ValidFromUtc<=@AtUtc AND (ap.ValidToUtc IS NULL OR @AtUtc<ap.ValidToUtc))
);
GO
-- Transactional business operation. Only the outer procedure has an application grant.
CREATE PROCEDURE AceAuth.DecideSignIn
    @Phase varchar(8), @ExpectedGeneration uniqueidentifier, @PresentationBinding varbinary(32),
    @HostId uniqueidentifier,@EndUserSid nvarchar(184),@ObservationReference nvarchar(512),
    @RequestNonce uniqueidentifier,@EmailLookupKey varbinary(32),@AttemptId uniqueidentifier OUTPUT,@Verdict tinyint,
    @ExpiresAtUtc datetime2(7) OUTPUT,@PasswordHash varchar(512) OUTPUT,@Profile varchar(128) OUTPUT,
    @PepperKeyVersion tinyint OUTPUT,@Success bit OUTPUT,@Subject uniqueidentifier OUTPUT,@Locked bit OUTPUT
AS
BEGIN
    SET NOCOUNT ON;
    IF @@TRANCOUNT<>1 OR XACT_STATE()<>1 THROW 51510,'Sign-in refused.',1;
    SELECT @Success=0,@Subject=NULL,@Locked=0,@PasswordHash=NULL,@ExpiresAtUtc=NULL,@Profile=NULL,@PepperKeyVersion=NULL;
    DECLARE @sid varbinary(85)=SUSER_SID(),@dbsid varbinary(85),@pr binary(8),@gen uniqueidentifier,
        @ttl int,@threshold int,@win int,@lock int,@configuredProfile varchar(128),@allowedPepper tinyint,@params varchar(128),
        @user uniqueidentifier,@rev binary(8),@currentRev binary(8),@attemptRev binary(8),@attemptEpoch bigint,@epoch bigint,
        @phc varchar(512),@pepper tinyint,@currentParams varchar(128),@failed int,@since datetime2(7),@until datetime2(7),
        @now datetime2(7),@deadline datetime2(7),@outcome varchar(16)='Refused',@eligible bit=0;
    SELECT @dbsid=sid FROM sys.database_principals WHERE principal_id=USER_ID();
    SELECT @gen=CatalogGenerationId FROM ATAPUtilities.AceCommanderDatabaseGeneration WITH (HOLDLOCK) WHERE SingletonId=1;
    SELECT @pr=PolicyRevision,@ttl=AttemptSeconds,@threshold=FailureThreshold,@win=WindowSeconds,@lock=LockSeconds,
           @configuredProfile=ComparisonProfile,@allowedPepper=PepperKeyVersion,@params=KdfParameters
    FROM AceAuth.SignInDeployment WITH (HOLDLOCK) WHERE SingletonId=1 AND GenerationId=@ExpectedGeneration
      AND ServiceLoginSid=@sid AND DatabasePrincipalSid=@dbsid;
    IF @gen IS NULL OR @gen<>@ExpectedGeneration OR @pr IS NULL THROW 51510,'Sign-in refused.',1;
    IF @Phase='Begin'
    BEGIN
        SELECT @user=c.UserId,@phc=c.PasswordHash,@currentRev=c.RowVersion,@pepper=c.PepperKeyVersion,@currentParams=c.HashParameters
        FROM AceAuth.UserCredential c WITH (HOLDLOCK) WHERE c.EmailLookupKey=@EmailLookupKey;
        IF @user IS NULL OR @pepper<>@allowedPepper OR @currentParams COLLATE Latin1_General_100_BIN2<>@params RETURN;
    END
    ELSE
    BEGIN
        SELECT @user=a.UserId,@rev=a.CredentialRevision,@attemptRev=a.PolicyRevisionAtBegin,
               @attemptEpoch=a.CounterEpochAtBegin,@deadline=a.ExpiresAtUtc
        FROM AceAuth.SignInAttempt a WITH (UPDLOCK,HOLDLOCK)
        WHERE a.AttemptId=@AttemptId AND a.CatalogGenerationId=@ExpectedGeneration AND a.ServiceLoginSid=@sid
          AND a.DatabasePrincipalSid=@dbsid AND a.PresentationBinding=@PresentationBinding AND a.HostId=@HostId
          AND a.EndUserSid=@EndUserSid AND DATALENGTH(a.EndUserSid)=DATALENGTH(@EndUserSid)
          AND a.ObservationReference=@ObservationReference AND DATALENGTH(a.ObservationReference)=DATALENGTH(@ObservationReference);
        IF @user IS NULL OR EXISTS(SELECT 1 FROM AceAuth.SignInEvent WITH (UPDLOCK,HOLDLOCK)
            WHERE CatalogGenerationId=@gen AND AttemptId=@AttemptId) RETURN;
        SELECT @currentRev=c.RowVersion FROM AceAuth.UserCredential c WITH (HOLDLOCK) WHERE c.UserId=@user;
    END;
    SELECT @epoch=CounterEpoch,@failed=FailureCount,@since=WindowStartedUtc,@until=LockedUntilUtc
    FROM AceAuth.SignInCounter WITH (UPDLOCK,HOLDLOCK) WHERE UserId=@user;
    IF @Phase='Begin' AND EXISTS (SELECT 1 FROM AceAuth.SignInAttempt WITH (UPDLOCK,HOLDLOCK)
        WHERE CatalogGenerationId=@gen AND ServiceLoginSid=@sid AND DatabasePrincipalSid=@dbsid
        AND PresentationBinding=@PresentationBinding AND RequestNonce=@RequestNonce) RETURN;
    SET @now=SYSUTCDATETIME();
    IF EXISTS(SELECT 1 FROM AceAuth.EligibleSubject(@user,@HostId,@EndUserSid,@now)) SET @eligible=1;
    -- Re-evaluate effective-time predicates after acquiring the protected account and eligibility range locks.
    SET @now=SYSUTCDATETIME();
    IF @eligible=1 AND NOT EXISTS(SELECT 1 FROM AceAuth.EligibleSubject(@user,@HostId,@EndUserSid,@now)) SET @eligible=0;
    SET @Locked=CASE WHEN @until>@now THEN 1 ELSE 0 END;
    IF @Phase='Begin'
    BEGIN
        IF @eligible=0 OR @Locked=1 RETURN;
        SET @AttemptId=NEWID(); SET @ExpiresAtUtc=DATEADD(second,@ttl,@now);
        INSERT AceAuth.SignInAttempt(AttemptId,CatalogGenerationId,ServiceLoginSid,DatabasePrincipalSid,PresentationBinding,
            RequestNonce,UserId,CredentialRevision,BeganAtUtc,ExpiresAtUtc,CounterEpochAtBegin,HostId,EndUserSid,ObservationReference,PolicyRevisionAtBegin)
        VALUES(@AttemptId,@gen,@sid,@dbsid,@PresentationBinding,@RequestNonce,@user,@currentRev,@now,@ExpiresAtUtc,
            ISNULL(@epoch,0),@HostId,@EndUserSid,@ObservationReference,@pr);
        SELECT @PasswordHash=@phc,@Profile=@configuredProfile,@PepperKeyVersion=@pepper;
        RETURN;
    END;
    IF @eligible=1 AND @Locked=0 AND @attemptRev=@pr AND @currentRev=@rev AND @now<@deadline
       AND @attemptEpoch=ISNULL(@epoch,0)
    BEGIN
        SET @outcome=CASE @Verdict WHEN 1 THEN 'Match' WHEN 2 THEN 'Mismatch' ELSE 'Unavailable' END;
        IF @Verdict IN (1,2)
        BEGIN
            IF @epoch IS NULL
            BEGIN
                INSERT AceAuth.SignInCounter(UserId,FailureCount,WindowStartedUtc,LockedUntilUtc,CounterEpoch) VALUES(@user,0,NULL,NULL,0);
                SET @epoch=0;
            END;
            IF @Verdict=1
            BEGIN
                UPDATE AceAuth.SignInCounter SET FailureCount=0,WindowStartedUtc=NULL,LockedUntilUtc=NULL,CounterEpoch=CounterEpoch+1 WHERE UserId=@user;
                SELECT @Success=1,@Subject=@user;
            END
            ELSE
            BEGIN
                IF @since IS NULL OR @until IS NOT NULL OR DATEADD(second,@win,@since)<=@now SELECT @since=@now,@failed=0;
                SET @failed=ISNULL(@failed,0)+1;
                SET @Locked=CASE WHEN @failed>=@threshold THEN 1 ELSE 0 END;
                UPDATE AceAuth.SignInCounter SET FailureCount=@failed,WindowStartedUtc=@since,
                    LockedUntilUtc=CASE WHEN @Locked=1 THEN DATEADD(second,@lock,@now) END,
                    CounterEpoch=CounterEpoch+CONVERT(int,@Locked) WHERE UserId=@user;
            END;
        END;
    END;
    INSERT AceAuth.SignInEvent(CatalogGenerationId,AttemptId,DecidedAtUtc,OutcomeCode,Locked) VALUES(@gen,@AttemptId,@now,@outcome,@Locked);
END;
GO
CREATE PROCEDURE AceAuth.VerifySignIn
    @Phase varchar(8),@ExpectedGeneration uniqueidentifier,@PresentationBinding varbinary(32),
    @HostId uniqueidentifier,@EndUserSid nvarchar(184),@ObservationReference nvarchar(512),
    @RequestNonce uniqueidentifier=NULL,@EmailLookupKey varbinary(32)=NULL,@AttemptId uniqueidentifier=NULL,@Verdict tinyint=NULL
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;
    IF @@TRANCOUNT<>0 OR (2 & @@OPTIONS)<>0 THROW 51510,'Sign-in refused.',1;
    IF @Phase IS NULL OR @Phase COLLATE Latin1_General_100_BIN2 NOT IN ('Begin','Complete')
       OR DATALENGTH(@Phase)<>CASE WHEN @Phase='Begin' THEN 5 ELSE 8 END
       OR @ExpectedGeneration IS NULL OR @ExpectedGeneration='00000000-0000-0000-0000-000000000000'
       OR @HostId IS NULL OR @HostId='00000000-0000-0000-0000-000000000000' OR @PresentationBinding IS NULL OR DATALENGTH(@PresentationBinding)<>32
       OR @EndUserSid IS NULL OR LEN(@EndUserSid)=0 OR @ObservationReference IS NULL OR LEN(@ObservationReference)=0
       OR (@Phase='Begin' AND (@RequestNonce IS NULL OR @RequestNonce='00000000-0000-0000-0000-000000000000' OR @EmailLookupKey IS NULL
          OR DATALENGTH(@EmailLookupKey)<>32 OR @AttemptId IS NOT NULL OR @Verdict IS NOT NULL))
       OR (@Phase='Complete' AND (@RequestNonce IS NOT NULL OR @EmailLookupKey IS NOT NULL OR @AttemptId IS NULL
          OR @AttemptId='00000000-0000-0000-0000-000000000000' OR @Verdict IS NULL OR @Verdict NOT IN (0,1,2)))
        THROW 51510,'Sign-in refused.',1;
    DECLARE @expires datetime2(7),@phc varchar(512),@profile varchar(128),@pepper tinyint,@success bit,@subject uniqueidentifier,@locked bit;
    SET TRANSACTION ISOLATION LEVEL SERIALIZABLE;
    BEGIN TRY
        BEGIN TRANSACTION;
        IF ISNULL(IS_SRVROLEMEMBER('sysadmin'),1)<>0 OR ISNULL(IS_MEMBER('db_owner'),1)<>0
           OR SUSER_SID(ORIGINAL_LOGIN()) IS NULL OR SUSER_SID()<>SUSER_SID(ORIGINAL_LOGIN())
           OR NOT EXISTS (SELECT 1 FROM sys.database_principals WHERE principal_id=USER_ID() AND type='U' AND sid=SUSER_SID())
            THROW 51510,'Sign-in refused.',1;
        EXEC AceAuth.DecideSignIn @Phase,@ExpectedGeneration,@PresentationBinding,@HostId,@EndUserSid,@ObservationReference,
            @RequestNonce,@EmailLookupKey,@AttemptId OUTPUT,@Verdict,@expires OUTPUT,@phc OUTPUT,@profile OUTPUT,@pepper OUTPUT,
            @success OUTPUT,@subject OUTPUT,@locked OUTPUT;
        COMMIT;
    END TRY
    BEGIN CATCH
        IF XACT_STATE()<>0 ROLLBACK;
        THROW 51510,'Sign-in refused.',1;
    END CATCH;
    IF @Phase='Begin'
        SELECT @AttemptId AS AttemptId,@expires AS ExpiresAtUtc,@phc AS PasswordHash,@profile AS Profile,@pepper AS PepperKeyVersion WHERE @phc IS NOT NULL;
    ELSE SELECT @success AS Success,@subject AS UserId,@locked AS Locked;
END;
GO
CREATE PROCEDURE [Ace].[ReadOrganizationEligibility]
    @UserId uniqueidentifier,
    @HostId uniqueidentifier,
    @SecurityIdentifier nvarchar(184),
    @EffectiveAtUtc datetime2(7), @CommittedAttemptId uniqueidentifier=NULL, @ExpectedGeneration uniqueidentifier=NULL,
    @PresentationBinding varbinary(32)=NULL,@ObservationReference nvarchar(512)=NULL
AS
BEGIN
    SET NOCOUNT ON;
    IF @@TRANCOUNT <> 1 OR XACT_STATE() <> 1
        THROW 62610, N'Organization eligibility reader requires its caller-owned transaction.', 1;
    IF @UserId IS NULL OR @HostId IS NULL OR @SecurityIdentifier IS NULL OR LEN(@SecurityIdentifier) = 0
       OR @EffectiveAtUtc IS NULL
        THROW 62611, N'Explicit account, trusted installation/principal and UTC instant are required.', 1;

    IF (SELECT transaction_isolation_level FROM sys.dm_exec_sessions WHERE session_id=@@SPID)<>4
       OR ISNULL(IS_SRVROLEMEMBER('sysadmin'),1)<>0 OR ISNULL(IS_MEMBER('db_owner'),1)<>0
       OR SUSER_SID(ORIGINAL_LOGIN()) IS NULL OR SUSER_SID()<>SUSER_SID(ORIGINAL_LOGIN())
       OR NOT EXISTS (SELECT 1 FROM AceAuth.SignInDeployment d WITH (HOLDLOCK)
         JOIN ATAPUtilities.AceCommanderDatabaseGeneration g WITH (HOLDLOCK) ON g.SingletonId=1 AND g.CatalogGenerationId=d.GenerationId
         JOIN sys.database_principals p ON p.principal_id=USER_ID() AND p.type='U' AND p.sid=SUSER_SID()
         WHERE d.SingletonId=1 AND d.ServiceLoginSid=SUSER_SID() AND d.DatabasePrincipalSid=p.sid)
        THROW 51510,'Identity read refused.',1;
    SET @EffectiveAtUtc=SYSUTCDATETIME();
    IF @CommittedAttemptId IS NOT NULL OR @ExpectedGeneration IS NOT NULL OR @PresentationBinding IS NOT NULL OR @ObservationReference IS NOT NULL
    BEGIN
        IF @CommittedAttemptId IS NULL OR @ExpectedGeneration IS NULL OR @PresentationBinding IS NULL OR DATALENGTH(@PresentationBinding)<>32
            OR @ObservationReference IS NULL OR LEN(@ObservationReference)=0 THROW 51510,'Identity read refused.',1;
        DECLARE @expires datetime2(7),@blockedUntil datetime2(7),@matched bit=0;
        SELECT @expires=a.ExpiresAtUtc,@blockedUntil=c.LockedUntilUtc,@matched=1
        FROM AceAuth.SignInAttempt a JOIN AceAuth.SignInEvent e ON e.AttemptId=a.AttemptId AND e.CatalogGenerationId=a.CatalogGenerationId
        JOIN AceAuth.UserCredential cred ON cred.UserId=a.UserId AND cred.RowVersion=a.CredentialRevision
        JOIN AceAuth.SignInDeployment d ON d.SingletonId=1 AND d.GenerationId=a.CatalogGenerationId AND d.PolicyRevision=a.PolicyRevisionAtBegin
        JOIN AceAuth.SignInCounter c ON c.UserId=a.UserId AND c.CounterEpoch=a.CounterEpochAtBegin+1
        WHERE a.AttemptId=@CommittedAttemptId AND a.CatalogGenerationId=@ExpectedGeneration AND a.UserId=@UserId
          AND a.ServiceLoginSid=SUSER_SID() AND a.DatabasePrincipalSid=d.DatabasePrincipalSid
          AND a.HostId=@HostId AND a.EndUserSid=@SecurityIdentifier AND DATALENGTH(a.EndUserSid)=DATALENGTH(@SecurityIdentifier)
          AND a.PresentationBinding=@PresentationBinding AND a.ObservationReference=@ObservationReference AND DATALENGTH(a.ObservationReference)=DATALENGTH(@ObservationReference)
          AND e.OutcomeCode='Match' AND e.Locked=0;
        DECLARE @eligiblePhilote uniqueidentifier;
        SELECT @eligiblePhilote=PhiloteId FROM AceAuth.EligibleSubject(@UserId,@HostId,@SecurityIdentifier,SYSUTCDATETIME());
        SET @EffectiveAtUtc=SYSUTCDATETIME();
        SELECT s.UserId,s.PhiloteId FROM AceAuth.EligibleSubject(@UserId,@HostId,@SecurityIdentifier,@EffectiveAtUtc) s
        WHERE @matched=1 AND s.PhiloteId=@eligiblePhilote AND @EffectiveAtUtc<@expires
            AND (@blockedUntil IS NULL OR @EffectiveAtUtc>=@blockedUntil);
        RETURN;
    END;
    -- 1. Exactly one complete account/person/host validity combination is acceptable.
    SELECT u.[UserId], u.[PhiloteId] AS [AccountPhiloteId], u.[PersonId], h.[HostId],
           up.[ValidFromUtc] AS [UserFromUtc], up.[ValidToUtc] AS [UserToUtc],
           pp.[ValidFromUtc] AS [PersonFromUtc], pp.[ValidToUtc] AS [PersonToUtc],
           hp.[ValidFromUtc] AS [HostFromUtc], hp.[ValidToUtc] AS [HostToUtc]
    FROM [Ace].[User] AS u WITH (HOLDLOCK)
    JOIN [Ace].[Person] AS p WITH (HOLDLOCK) ON p.[PersonId] = u.[PersonId]
    JOIN [Ace].[Host] AS h WITH (HOLDLOCK) ON h.[HostId] = @HostId
    JOIN [ATAPUtilities].[PhiloteValidityPeriod] AS up WITH (HOLDLOCK)
      ON up.[PhiloteId] = u.[PhiloteId] AND up.[ValidFromUtc] <= @EffectiveAtUtc
     AND (up.[ValidToUtc] IS NULL OR @EffectiveAtUtc < up.[ValidToUtc])
    JOIN [ATAPUtilities].[PhiloteValidityPeriod] AS pp WITH (HOLDLOCK)
      ON pp.[PhiloteId] = p.[PersonId] AND pp.[ValidFromUtc] <= @EffectiveAtUtc
     AND (pp.[ValidToUtc] IS NULL OR @EffectiveAtUtc < pp.[ValidToUtc])
    JOIN [ATAPUtilities].[PhiloteValidityPeriod] AS hp WITH (HOLDLOCK)
      ON hp.[PhiloteId] = h.[HostId] AND hp.[ValidFromUtc] <= @EffectiveAtUtc
     AND (hp.[ValidToUtc] IS NULL OR @EffectiveAtUtc < hp.[ValidToUtc])
    WHERE u.[UserId] = @UserId;

    -- 2. Preserve all covering states, including conflicts; never SELECT TOP(1) Active.
    SELECT s.[StatusCode], s.[ValidFromUtc], s.[ValidToUtc]
    FROM [Ace].[UserState] AS s WITH (HOLDLOCK)
    WHERE s.[UserId] = @UserId AND s.[ValidFromUtc] <= @EffectiveAtUtc
      AND (s.[ValidToUtc] IS NULL OR @EffectiveAtUtc < s.[ValidToUtc]);

    -- 3. Include another account's matching principal so cross-account ambiguity denies.
    -- An unrelated SID on another account is not returned. Pending bindings remain explicit.
    SELECT b.[BindingId], b.[UserId], b.[IdentityKindCode], b.[HostId],
           b.[SecurityIdentifier], b.[RequestedAccountName] AS [AccountLabel],
           bp.[ValidFromUtc] AS [BindingFromUtc], bp.[ValidToUtc] AS [BindingToUtc],
           s.[BindingStateId], s.[StatusCode], s.[ValidFromUtc] AS [StateFromUtc],
           s.[ValidToUtc] AS [StateToUtc], s.[ObservationReference], s.[VerifiedByActorId], s.[VerifiedAtUtc]
    FROM [Ace].[UserIdentityBinding] AS b WITH (HOLDLOCK)
    JOIN [ATAPUtilities].[PhiloteValidityPeriod] AS bp WITH (HOLDLOCK)
      ON bp.[PhiloteId] = b.[BindingId] AND bp.[ValidFromUtc] <= @EffectiveAtUtc
     AND (bp.[ValidToUtc] IS NULL OR @EffectiveAtUtc < bp.[ValidToUtc])
    LEFT JOIN [Ace].[UserIdentityBindingState] AS s WITH (HOLDLOCK)
      ON s.[BindingId] = b.[BindingId] AND s.[PhiloteValidityPeriodId] = bp.[PhiloteValidityPeriodId]
     AND s.[ValidFromUtc] <= @EffectiveAtUtc AND (s.[ValidToUtc] IS NULL OR @EffectiveAtUtc < s.[ValidToUtc])
    WHERE b.[HostId] = @HostId AND (b.[UserId] = @UserId OR
          b.[SecurityIdentifier] = @SecurityIdentifier COLLATE Latin1_General_100_BIN2);

    -- 4. Membership/affiliation union, with no role or project grant implied.
    SELECT p.[PersonId], a.[HostId], o.[OrganizationId], a.[AffiliationKindCode],
           mp.[ValidFromUtc] AS [MembershipFromUtc], mp.[ValidToUtc] AS [MembershipToUtc],
           op.[ValidFromUtc] AS [OrganizationFromUtc], op.[ValidToUtc] AS [OrganizationToUtc],
           ap.[ValidFromUtc] AS [AffiliationFromUtc], ap.[ValidToUtc] AS [AffiliationToUtc]
    FROM [Ace].[User] AS u WITH (HOLDLOCK)
    JOIN [Ace].[Person] AS p WITH (HOLDLOCK) ON p.[PersonId] = u.[PersonId]
    JOIN [Ace].[Membership] AS m WITH (HOLDLOCK) ON m.[PersonId] = p.[PersonId]
    JOIN [Ace].[Organization] AS o WITH (HOLDLOCK) ON o.[OrganizationId] = m.[OrganizationId]
    JOIN [Ace].[HostAffiliation] AS a WITH (HOLDLOCK)
      ON a.[OrganizationId] = o.[OrganizationId] AND a.[HostId] = @HostId
    JOIN [ATAPUtilities].[PhiloteValidityPeriod] AS mp WITH (HOLDLOCK)
      ON mp.[PhiloteId] = m.[MembershipId] AND mp.[ValidFromUtc] <= @EffectiveAtUtc
     AND (mp.[ValidToUtc] IS NULL OR @EffectiveAtUtc < mp.[ValidToUtc])
    JOIN [ATAPUtilities].[PhiloteValidityPeriod] AS op WITH (HOLDLOCK)
      ON op.[PhiloteId] = o.[OrganizationId] AND op.[ValidFromUtc] <= @EffectiveAtUtc
     AND (op.[ValidToUtc] IS NULL OR @EffectiveAtUtc < op.[ValidToUtc])
    JOIN [ATAPUtilities].[PhiloteValidityPeriod] AS ap WITH (HOLDLOCK)
      ON ap.[PhiloteId] = a.[HostAffiliationId] AND ap.[ValidFromUtc] <= @EffectiveAtUtc
     AND (ap.[ValidToUtc] IS NULL OR @EffectiveAtUtc < ap.[ValidToUtc])
    WHERE u.[UserId] = @UserId;
END;
