/* V6 claim-code generation. Legacy registrations keep a NULL generation until AceCommander issues a
   new code. An opaque GUID associates the accepted code with status and certificate pickup; it grants no access. */
IF COL_LENGTH(N'Ace.DeviceRegistration', N'RegistrationId') IS NULL
    ALTER TABLE [Ace].[DeviceRegistration] ADD [RegistrationId] uniqueidentifier NULL;
GO

IF OBJECT_ID(N'Ace.CK_Ace_DeviceRegistration_RegistrationId', N'C') IS NULL
    ALTER TABLE [Ace].[DeviceRegistration] WITH CHECK
        ADD CONSTRAINT [CK_Ace_DeviceRegistration_RegistrationId]
        CHECK ([RegistrationId] IS NULL OR [RegistrationId] <> '00000000-0000-0000-0000-000000000000');
GO

IF NOT EXISTS (SELECT 1 FROM sys.indexes
               WHERE [object_id] = OBJECT_ID(N'Ace.DeviceRegistration')
                 AND [name] = N'UX_Ace_DeviceRegistration_RegistrationId')
    CREATE UNIQUE INDEX [UX_Ace_DeviceRegistration_RegistrationId]
        ON [Ace].[DeviceRegistration] ([RegistrationId]) WHERE [RegistrationId] IS NOT NULL;
GO

ALTER PROCEDURE [Ace].[RegisterPendingDevice]
    @DeviceInstallationId uniqueidentifier, @DevicePublicKeySpki varbinary(max), @TierCode varchar(16),
    @TierName nvarchar(64), @InstanceName nvarchar(128), @AceOutpostVersionText nvarchar(64), @ClaimCodeHmac binary(32)
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;
    IF @DeviceInstallationId IS NULL OR @DeviceInstallationId = '00000000-0000-0000-0000-000000000000'
       OR @DevicePublicKeySpki IS NULL OR @ClaimCodeHmac IS NULL OR @TierCode IS NULL
       OR NOT EXISTS (SELECT 1 FROM Ace.DeploymentTier WHERE TierCode = @TierCode)
       OR @TierName IS NULL OR LEN(@TierName) = 0 OR @TierName <> LTRIM(RTRIM(@TierName))
       OR @InstanceName IS NULL OR LEN(@InstanceName) = 0 OR @InstanceName <> LTRIM(RTRIM(@InstanceName))
       OR @AceOutpostVersionText IS NULL OR LEN(@AceOutpostVersionText) = 0 OR @AceOutpostVersionText <> LTRIM(RTRIM(@AceOutpostVersionText))
        THROW 63449, N'Device registration refused: missing or invalid value.', 1;
    IF DATALENGTH(@DevicePublicKeySpki) <> 91 OR SUBSTRING(@DevicePublicKeySpki, 1, 27) <> 0x3059301306072A8648CE3D020106082A8648CE3D03010703420004
        THROW 63540, N'Device registration refused: the key is not an ECDSA P-256 SubjectPublicKeyInfo.', 1;
    DECLARE @now datetime2(7) = SYSUTCDATETIME();
    DECLARE @keyHash binary(32) = CAST(HASHBYTES('SHA2_256', @DevicePublicKeySpki) AS binary(32));
    DECLARE @disposition nvarchar(20);
    DECLARE @result TABLE (
        DeviceInstallationId uniqueidentifier NOT NULL, DevicePublicKeySha256 binary(32) NOT NULL,
        TierCode varchar(16) NOT NULL, TierName nvarchar(64) NOT NULL, InstanceName nvarchar(128) NOT NULL,
        RegisteredAtUtc datetime2(7) NOT NULL, ExpiresAtUtc datetime2(7) NOT NULL, EnrolledAtUtc datetime2(7) NULL,
        RegistrationId uniqueidentifier NULL
    );
    BEGIN TRANSACTION;
        DECLARE @found bit = 0, @rKey binary(32), @rTier varchar(16), @rTierName nvarchar(64), @rInstance nvarchar(128),
                @rClaim binary(32), @rEnrolled datetime2(7), @rExpires datetime2(7);
        SELECT @found = 1, @rKey = DevicePublicKeySha256, @rTier = TierCode, @rTierName = TierName, @rInstance = InstanceName,
               @rClaim = ClaimCodeHmac, @rEnrolled = EnrolledAtUtc, @rExpires = ExpiresAtUtc
        FROM Ace.DeviceRegistration WITH (UPDLOCK, HOLDLOCK) WHERE DeviceInstallationId = @DeviceInstallationId;
        IF @found = 1
        BEGIN
            IF @rKey <> @keyHash THROW 63541, N'Device registration refused: this installation is registered with another key.', 1;
            IF @rTier <> @TierCode OR @rTierName <> @TierName COLLATE Latin1_General_100_BIN2 OR @rInstance <> @InstanceName COLLATE Latin1_General_100_BIN2
                THROW 63542, N'Device registration refused: this installation is registered for another tier, tier name or instance name.', 1;
            IF @rEnrolled IS NOT NULL SET @disposition = N'AlreadyEnrolled';
            ELSE IF EXISTS (SELECT 1 FROM Ace.DeviceRegistrationClaim WHERE DeviceInstallationId = @DeviceInstallationId)
            BEGIN
                IF @rExpires <= @now AND @rClaim <> @ClaimCodeHmac
                BEGIN
                    INSERT INTO Ace.DeviceRegistrationVoidedClaim (DeviceInstallationId, ClaimCodeHmac, OrganizationId, HostId, ClaimedByUserId, ClaimedAtUtc, VoidedAtUtc)
                    SELECT DeviceInstallationId, ClaimCodeHmac, OrganizationId, HostId, ClaimedByUserId, ClaimedAtUtc, @now
                    FROM Ace.DeviceRegistrationClaim WHERE DeviceInstallationId = @DeviceInstallationId;
                    DELETE FROM Ace.DeviceRegistrationClaim WHERE DeviceInstallationId = @DeviceInstallationId;
                    UPDATE Ace.DeviceRegistration SET ClaimCodeHmac = @ClaimCodeHmac, ExpiresAtUtc = DATEADD(DAY, 7, @now), RegistrationId = NEWID()
                    WHERE DeviceInstallationId = @DeviceInstallationId;
                    SET @disposition = N'ClaimVoided';
                END
                ELSE SET @disposition = N'AlreadyClaimed';
            END
            ELSE IF @rClaim = @ClaimCodeHmac SET @disposition = N'ExactReplay';
            ELSE
            BEGIN
                UPDATE Ace.DeviceRegistration SET ClaimCodeHmac = @ClaimCodeHmac, ExpiresAtUtc = DATEADD(DAY, 7, @now), RegistrationId = NEWID()
                WHERE DeviceInstallationId = @DeviceInstallationId;
                SET @disposition = N'ClaimCodeRenewed';
            END;
        END
        ELSE
        BEGIN
            IF EXISTS (SELECT 1 FROM Ace.DeviceRegistration WITH (UPDLOCK, HOLDLOCK) WHERE DevicePublicKeySha256 = @keyHash)
                THROW 63544, N'Device registration refused: this key is registered to another installation.', 1;
            INSERT INTO Ace.DeviceRegistration (DeviceInstallationId, DevicePublicKeySpki, TierCode, TierName, InstanceName, AceOutpostVersionText, ClaimCodeHmac, RegisteredAtUtc, ExpiresAtUtc, EnrolledAtUtc, RegistrationId)
            VALUES (@DeviceInstallationId, @DevicePublicKeySpki, @TierCode, @TierName, @InstanceName, @AceOutpostVersionText, @ClaimCodeHmac, @now, DATEADD(DAY, 7, @now), NULL, NEWID());
            SET @disposition = N'Registered';
        END;
        -- Capture the response under the same row lock as the submitted HMAC. A renewal can race after commit.
        INSERT INTO @result (DeviceInstallationId, DevicePublicKeySha256, TierCode, TierName, InstanceName,
                             RegisteredAtUtc, ExpiresAtUtc, EnrolledAtUtc, RegistrationId)
        SELECT r.DeviceInstallationId, r.DevicePublicKeySha256, r.TierCode, r.TierName, r.InstanceName,
               r.RegisteredAtUtc, r.ExpiresAtUtc, r.EnrolledAtUtc, r.RegistrationId
        FROM Ace.DeviceRegistration AS r WITH (HOLDLOCK) WHERE r.DeviceInstallationId = @DeviceInstallationId;
    COMMIT TRANSACTION;
    SELECT @disposition AS Disposition, DeviceInstallationId, DevicePublicKeySha256, TierCode, TierName, InstanceName,
           RegisteredAtUtc, ExpiresAtUtc, EnrolledAtUtc, RegistrationId
    FROM @result;
END;
GO

ALTER PROCEDURE [Ace].[GetDeviceRegistrationStatus]
    @DeviceInstallationId uniqueidentifier
AS
BEGIN
    SET NOCOUNT ON;
    IF @DeviceInstallationId IS NULL THROW 63449, N'Registration status refused: missing value.', 1;
    SELECT r.DeviceInstallationId,
           CASE WHEN r.EnrolledAtUtc IS NOT NULL THEN 'Enrolled' WHEN r.ExpiresAtUtc <= SYSUTCDATETIME() THEN 'Expired'
                WHEN c.DeviceInstallationId IS NOT NULL THEN 'Claimed' ELSE 'Pending' END AS RegistrationState,
           r.TierCode, r.TierName, r.InstanceName, r.RegisteredAtUtc, r.ExpiresAtUtc, r.EnrolledAtUtc,
           (SELECT TOP (1) s.DeviceInstallationStatusCode FROM Ace.DeviceInstallationState AS s
            WHERE s.DeviceInstallationId = r.DeviceInstallationId ORDER BY s.EffectiveAtUtc DESC) AS DeviceInstallationStatusCode, r.RegistrationId
    FROM Ace.DeviceRegistration AS r
    LEFT JOIN Ace.DeviceRegistrationClaim AS c ON c.DeviceInstallationId = r.DeviceInstallationId
    WHERE r.DeviceInstallationId = @DeviceInstallationId;
END;
GO

ALTER PROCEDURE [Ace].[ReadDevicePickup]
    @DeviceInstallationId uniqueidentifier
AS
BEGIN
    SET NOCOUNT ON;
    IF @DeviceInstallationId IS NULL THROW 63449, N'Pickup read refused: missing value.', 1;
    DECLARE @now datetime2(7) = SYSUTCDATETIME();
    SELECT r.DeviceInstallationId, r.DevicePublicKeySpki, r.DevicePublicKeySha256,
           CASE WHEN r.EnrolledAtUtc IS NOT NULL THEN 'Enrolled' WHEN r.ExpiresAtUtc <= @now THEN 'Expired'
                WHEN EXISTS (SELECT 1 FROM Ace.DeviceRegistrationClaim AS rc WHERE rc.DeviceInstallationId = r.DeviceInstallationId) THEN 'Claimed'
                ELSE 'Pending' END AS RegistrationState,
           st.DeviceInstallationStatusCode, hs.HostId, di.HostServiceId, di.OwnerOrganizationId, di.EnrolledByUserId, di.EnrolledAtUtc,
           cur.CertificateSha256, cur.CertificateDer, cur.IssuerCertificateSha256, cur.NotBeforeUtc AS CertificateNotBeforeUtc,
           cur.NotAfterUtc AS CertificateNotAfterUtc,
           (SELECT MAX(c.NotAfterUtc) FROM Ace.DeviceInstallationCertificate AS c WHERE c.DeviceInstallationId = r.DeviceInstallationId) AS LastCertificateNotAfterUtc,
           CAST(CASE WHEN EXISTS (SELECT 1 FROM Ace.DeviceInstallationCertificateRevocation AS kr
                                  JOIN Ace.DeviceInstallationCertificate AS kc ON kc.CertificateSha256 = kr.CertificateSha256
                                  WHERE kc.DeviceInstallationId = r.DeviceInstallationId AND kr.ReasonCode = 'KeyCompromise') THEN 1 ELSE 0 END AS bit) AS HasKeyCompromise,
           CASE WHEN r.EnrolledAtUtc IS NOT NULL AND di.EnrolledAtUtc = r.EnrolledAtUtc
                AND EXISTS (
                    SELECT 1 FROM Ace.DeviceRegistrationClaim AS accepted
                    WHERE accepted.DeviceInstallationId = r.DeviceInstallationId
                      AND accepted.ClaimCodeHmac = r.ClaimCodeHmac
                      AND accepted.OrganizationId = di.OwnerOrganizationId
                      AND accepted.HostId = hs.HostId
                ) THEN r.RegistrationId END AS RegistrationId
    FROM Ace.DeviceRegistration AS r
    LEFT JOIN Ace.DeviceInstallation AS di ON di.DeviceInstallationId = r.DeviceInstallationId
    LEFT JOIN Ace.HostService AS hs ON hs.HostServiceId = di.HostServiceId
    OUTER APPLY (SELECT TOP (1) s.DeviceInstallationStatusCode FROM Ace.DeviceInstallationState AS s
                 WHERE s.DeviceInstallationId = r.DeviceInstallationId ORDER BY s.EffectiveAtUtc DESC) AS st
    OUTER APPLY (SELECT TOP (1) c.CertificateSha256, c.CertificateDer, c.IssuerCertificateSha256, c.NotBeforeUtc, c.NotAfterUtc
                 FROM Ace.DeviceInstallationCertificate AS c
                 WHERE c.DeviceInstallationId = r.DeviceInstallationId AND c.NotBeforeUtc <= @now AND @now < c.NotAfterUtc
                   AND NOT EXISTS (SELECT 1 FROM Ace.DeviceInstallationCertificateRevocation AS cr WHERE cr.CertificateSha256 = c.CertificateSha256)
                 ORDER BY c.NotAfterUtc DESC) AS cur
    WHERE r.DeviceInstallationId = @DeviceInstallationId;
END;
GO
