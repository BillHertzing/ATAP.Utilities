-- Private one-use authorizations. Provision through the independently authenticated
-- custodian only. The service receives no table permission or issuance operation.
CREATE TABLE AceAuth.ActiveEnrollmentProfile (
    SingletonId tinyint NOT NULL PRIMARY KEY CHECK(SingletonId=1),
    GenerationId uniqueidentifier NOT NULL,
    SignInPolicyRevision binary(8) NOT NULL,
    LookupKeyRevision varchar(128) COLLATE Latin1_General_100_BIN2 NOT NULL CHECK(LEN(LookupKeyRevision)>0),
    IssuerAuthorityReference nvarchar(256) NOT NULL CHECK(LEN(IssuerAuthorityReference)>0),
    ValidFromUtc datetime2(7) NOT NULL,
    ValidToUtc datetime2(7) NOT NULL,
    ProfileRevision rowversion NOT NULL, CONSTRAINT CK_ActiveEnrollmentProfile_Time CHECK(ValidToUtc>ValidFromUtc)
);
CREATE TABLE AceAuth.ActiveEnrollment (
    EnrollmentProfileRevision binary(8) NOT NULL,
    RequestId uniqueidentifier NOT NULL PRIMARY KEY,
    GenerationId uniqueidentifier NOT NULL,
    UserId uniqueidentifier NOT NULL REFERENCES Ace.[User](UserId),
    PersonId uniqueidentifier NOT NULL REFERENCES Ace.Person(PersonId),
    AccountPhiloteId uniqueidentifier NOT NULL,
    BindingStateId uniqueidentifier NOT NULL REFERENCES Ace.UserIdentityBindingState(BindingStateId),
    HostId uniqueidentifier NOT NULL REFERENCES Ace.Host(HostId),
    OwnerOrganizationId uniqueidentifier NOT NULL REFERENCES Ace.Organization(OrganizationId),
    ServiceLoginSid varbinary(85) NOT NULL,
    PolicyRevision binary(8) NOT NULL,
    LookupKeyRevision varchar(128) COLLATE Latin1_General_100_BIN2 NOT NULL,
    ExpectedLookup binary(32) NOT NULL,
    ProofSha256 binary(32) NOT NULL UNIQUE,
    PresentationBinding binary(32) NOT NULL,
    IssuerReference nvarchar(256) NOT NULL,
    IssuedAtUtc datetime2(7) NOT NULL,
    ExpiresAtUtc datetime2(7) NOT NULL,
    RevokedAtUtc datetime2(7) NULL,
    ConsumedAtUtc datetime2(7) NULL,
    CredentialRevision binary(8) NULL,
    CONSTRAINT CK_ActiveEnrollment_Time CHECK(ExpiresAtUtc>IssuedAtUtc AND
        (ConsumedAtUtc IS NULL OR (ConsumedAtUtc>=IssuedAtUtc AND ConsumedAtUtc<ExpiresAtUtc))),
    CONSTRAINT CK_ActiveEnrollment_Receipt CHECK((ConsumedAtUtc IS NULL AND CredentialRevision IS NULL)
        OR (ConsumedAtUtc IS NOT NULL AND CredentialRevision IS NOT NULL)),
    CONSTRAINT CK_ActiveEnrollment_Issuer CHECK(LEN(IssuerReference)>0 AND LEN(LookupKeyRevision)>0)
);
GO
-- Private transaction core; ownership chaining only. The service cannot call it.
CREATE PROCEDURE AceAuth.ConsumeActiveEnrollment
    @RequestId uniqueidentifier, @ClaimProof varbinary(max), @PasswordHash varchar(max),
    @EmailLookupKey varbinary(max), @PepperKeyVersion tinyint
AS
BEGIN
    SET NOCOUNT ON;
    IF @@TRANCOUNT<>1 OR XACT_STATE()<>1 OR @RequestId IS NULL OR @ClaimProof IS NULL OR
       DATALENGTH(@ClaimProof)<>161 OR SUBSTRING(@ClaimProof,1,1)<>0x01 OR
       @EmailLookupKey IS NULL OR DATALENGTH(@EmailLookupKey)<>32 OR @PepperKeyVersion IS NULL
       THROW 51634,'Enrollment refused.',1;

    -- 16-byte salt and 32-byte tag, padded canonical base64, including terminal unused bits.
    IF @PasswordHash IS NULL OR DATALENGTH(@PasswordHash)<>100 OR
       LEFT(@PasswordHash,31) COLLATE Latin1_General_100_BIN2<>'$argon2id$v=19$m=65536,t=3,p=4$' OR
       SUBSTRING(@PasswordHash,32,21) COLLATE Latin1_General_100_BIN2 LIKE '%[^A-Za-z0-9+/]%' OR
       SUBSTRING(@PasswordHash,53,1) COLLATE Latin1_General_100_BIN2 NOT LIKE '[AQgw]' OR
       SUBSTRING(@PasswordHash,54,3)<>'==$' OR
       SUBSTRING(@PasswordHash,57,42) COLLATE Latin1_General_100_BIN2 LIKE '%[^A-Za-z0-9+/]%' OR
       SUBSTRING(@PasswordHash,99,1) COLLATE Latin1_General_100_BIN2 NOT LIKE '[AEIMQUYcgkosw048]' OR RIGHT(@PasswordHash,1)<>'='
       THROW 51634,'Enrollment refused.',1;

    DECLARE @subject uniqueidentifier,@person uniqueidentifier,@account uniqueidentifier,@host uniqueidentifier,
        @organization uniqueidentifier,@generation uniqueidentifier,@bindingState uniqueidentifier,
        @endUserSid nvarchar(184),@issued datetime2(7),@expires datetime2(7),@consumed datetime2(7),
        @profileExpires datetime2(7),@profileStarts datetime2(7),@policy binary(8),@receiptRevision binary(8),@revision binary(8),@now datetime2(7),
        @presentHash varchar(512),@presentLookup binary(32),@presentPepper tinyint,@lookupOwner uniqueidentifier;

    SELECT @subject=e.UserId,@person=e.PersonId,@account=e.AccountPhiloteId,@host=e.HostId,
           @organization=e.OwnerOrganizationId,@generation=e.GenerationId,@bindingState=e.BindingStateId,
           @profileExpires=ep.ValidToUtc,@profileStarts=ep.ValidFromUtc,@issued=e.IssuedAtUtc,@expires=e.ExpiresAtUtc,@policy=e.PolicyRevision,
           @consumed=e.ConsumedAtUtc,@receiptRevision=e.CredentialRevision
    FROM AceAuth.ActiveEnrollment e WITH (UPDLOCK,HOLDLOCK)
    JOIN AceAuth.ActiveEnrollmentProfile ep WITH (HOLDLOCK) ON ep.SingletonId=1 AND ep.GenerationId=e.GenerationId
      AND ep.ProfileRevision=e.EnrollmentProfileRevision AND ep.SignInPolicyRevision=e.PolicyRevision
      AND ep.LookupKeyRevision=e.LookupKeyRevision AND DATALENGTH(ep.LookupKeyRevision)=DATALENGTH(e.LookupKeyRevision)
    WHERE e.RequestId=@RequestId AND e.RevokedAtUtc IS NULL AND e.ExpectedLookup=@EmailLookupKey
      AND e.ServiceLoginSid=SUSER_SID() AND e.ProofSha256=HASHBYTES('SHA2_256',SUBSTRING(@ClaimProof,2,32))
      AND e.PresentationBinding=SUBSTRING(@ClaimProof,34,32)
      AND CONVERT(binary(16),REPLACE(CONVERT(char(36),e.GenerationId),'-',''),2)=SUBSTRING(@ClaimProof,66,16)
      AND CONVERT(binary(16),REPLACE(CONVERT(char(36),e.HostId),'-',''),2)=SUBSTRING(@ClaimProof,82,16);
    IF @subject IS NULL OR NOT EXISTS (
        SELECT 1 FROM AceAuth.SignInDeployment d WITH (HOLDLOCK)
        JOIN ATAPUtilities.AceCommanderDatabaseGeneration g WITH (HOLDLOCK)
            ON g.SingletonId=d.SingletonId AND g.CatalogGenerationId=d.GenerationId
        WHERE d.SingletonId=1 AND d.GenerationId=@generation AND d.PolicyRevision=@policy AND
              d.ServiceLoginSid=SUSER_SID() AND d.DatabasePrincipalSid=(SELECT sid FROM sys.database_principals WHERE principal_id=USER_ID()) AND
              d.KdfParameters='m=65536,t=3,p=4' AND d.PepperKeyVersion=@PepperKeyVersion)
        THROW 51634,'Enrollment refused.',1;

    SELECT @endUserSid=b.SecurityIdentifier
    FROM Ace.UserIdentityBinding b JOIN Ace.UserIdentityBindingState s ON s.BindingId=b.BindingId
    WHERE s.BindingStateId=@bindingState AND b.UserId=@subject AND b.HostId=@host
      AND b.IdentityKindCode='LocalAccount' AND s.StatusCode='Verified'
      AND HASHBYTES('SHA2_256',b.SecurityIdentifier)=SUBSTRING(@ClaimProof,98,32)
      AND HASHBYTES('SHA2_256',s.ObservationReference)=SUBSTRING(@ClaimProof,130,32);
    IF @endUserSid IS NULL THROW 51634,'Enrollment refused.',1;

    SELECT @revision=RowVersion,@presentHash=PasswordHash,@presentLookup=EmailLookupKey,@presentPepper=PepperKeyVersion
    FROM AceAuth.UserCredential WITH (UPDLOCK,HOLDLOCK) WHERE UserId=@subject;
    SELECT @lookupOwner=UserId FROM AceAuth.UserCredential WITH (UPDLOCK,HOLDLOCK) WHERE EmailLookupKey=@EmailLookupKey;

    -- Acquire eligibility rows and ranges, then sample the DB clock again after blocking.
    DECLARE @pass int=0;
    WHILE @pass<2
    BEGIN
        SET @now=SYSUTCDATETIME();
        IF @now<@profileStarts OR @now>=@profileExpires OR @now<@issued OR @now>=@expires OR NOT EXISTS (
            SELECT 1 FROM AceAuth.EligibleSubject(@subject,@host,@endUserSid,@now)
            WHERE PersonId=@person AND PhiloteId=@account)
          OR NOT EXISTS (SELECT 1 FROM Ace.UserIdentityBindingState s
            JOIN ATAPUtilities.PhiloteValidityPeriod v ON v.PhiloteValidityPeriodId=s.PhiloteValidityPeriodId AND v.PhiloteId=s.BindingId
            WHERE s.BindingStateId=@bindingState AND s.ValidFromUtc<=@now AND (s.ValidToUtc IS NULL OR s.ValidToUtc>@now)
              AND v.ValidFromUtc<=@now AND (v.ValidToUtc IS NULL OR v.ValidToUtc>@now))
          OR NOT EXISTS (SELECT 1 FROM Ace.Membership m JOIN Ace.HostAffiliation f ON f.OrganizationId=m.OrganizationId
            JOIN ATAPUtilities.PhiloteValidityPeriod mv ON mv.PhiloteId=m.MembershipId
            JOIN ATAPUtilities.PhiloteValidityPeriod fv ON fv.PhiloteId=f.HostAffiliationId
            JOIN ATAPUtilities.PhiloteValidityPeriod ov ON ov.PhiloteId=m.OrganizationId
            WHERE m.PersonId=@person AND f.HostId=@host AND m.OrganizationId=@organization AND f.AffiliationKindCode IN ('Owner','SharedWith')
              AND mv.ValidFromUtc<=@now AND (mv.ValidToUtc IS NULL OR mv.ValidToUtc>@now)
              AND fv.ValidFromUtc<=@now AND (fv.ValidToUtc IS NULL OR fv.ValidToUtc>@now)
              AND ov.ValidFromUtc<=@now AND (ov.ValidToUtc IS NULL OR ov.ValidToUtc>@now))
            THROW 51634,'Enrollment refused.',1;
        SET @pass+=1;
    END;
    IF @consumed IS NOT NULL
    BEGIN
        IF @revision IS NULL OR @receiptRevision<>@revision OR @presentHash COLLATE Latin1_General_100_BIN2<>@PasswordHash
           OR @presentLookup<>@EmailLookupKey OR @presentPepper<>@PepperKeyVersion THROW 51634,'Enrollment refused.',1;
        RETURN;
    END;
    IF @revision IS NOT NULL OR @lookupOwner IS NOT NULL THROW 51634,'Enrollment refused.',1;
    INSERT AceAuth.UserCredential(UserId,PasswordHash,HashAlgorithmName,HashParameters,EmailLookupKey,PepperKeyVersion,CreatedAtUtc,ChangedAtUtc)
      VALUES(@subject,@PasswordHash,'argon2id','m=65536,t=3,p=4',@EmailLookupKey,@PepperKeyVersion,@now,@now);
    UPDATE e SET ConsumedAtUtc=@now,CredentialRevision=c.RowVersion
      FROM AceAuth.ActiveEnrollment e JOIN AceAuth.UserCredential c ON c.UserId=e.UserId
      WHERE e.RequestId=@RequestId AND e.ConsumedAtUtc IS NULL;
    IF @@ROWCOUNT<>1 THROW 51634,'Enrollment refused.',1;
END;
GO
CREATE PROCEDURE AceAuth.SetPassword
    @RequestId uniqueidentifier, @ClaimProof varbinary(max), @PasswordHash varchar(max),
    @EmailLookupKey varbinary(max), @PepperKeyVersion tinyint
AS
BEGIN
    SET NOCOUNT ON;
    IF @@TRANCOUNT<>0 OR (@@OPTIONS & 2)<>0 THROW 51634,'Enrollment refused.',1;
    SET XACT_ABORT ON;
    SET TRANSACTION ISOLATION LEVEL SERIALIZABLE;
    BEGIN TRY
        BEGIN TRANSACTION;
        IF ISNULL(IS_SRVROLEMEMBER('sysadmin'),1)<>0 OR ISNULL(IS_MEMBER('db_owner'),1)<>0
           OR SUSER_SID(ORIGINAL_LOGIN()) IS NULL OR SUSER_SID(ORIGINAL_LOGIN())<>SUSER_SID()
           OR NOT EXISTS(SELECT 1 FROM sys.database_principals WHERE principal_id=USER_ID() AND type='U' AND sid=SUSER_SID())
            THROW 51634,'Enrollment refused.',1;
        EXEC AceAuth.ConsumeActiveEnrollment @RequestId,@ClaimProof,@PasswordHash,@EmailLookupKey,@PepperKeyVersion;
        COMMIT;
        RETURN 0;
    END TRY
    BEGIN CATCH
        IF XACT_STATE()<>0 ROLLBACK;
        THROW 51634,'Enrollment refused.',1;
    END CATCH;
END;
GO
CREATE ROLE AceActiveAccountEnrollment AUTHORIZATION dbo;
GRANT EXECUTE ON OBJECT::AceAuth.SetPassword TO AceActiveAccountEnrollment;
