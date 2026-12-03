/*
  V00044 (DRAFT 2, 2026-12-03): the device certificate revocation feed's read (H30 step C1).
  A forward migration on top of V00043; V00010-V00043 are never edited.
  Design: H30 plan revision 2, section 2.5, and the step C scope (`H30-StepC-Scope-Draft-U9.md`, 08E955AD), approved by
  Bill in the coordinator chat, 2026-12-03 ("Approve is recommended"):
    C-D1 a per-tier outbox: each tier's AceCommander writes its own feed file, and the PKI publisher unions the files;
    C-D2 the feed is written hourly, at startup and right after each revocation;
    C-D3 an entry leaves the CRL once its certificate's NotAfter has passed;
    H30-b (Bill, 2026-12-03, "Yes, keep them"): plus the clock-skew allowance, so a checker whose clock runs slow
      still finds it. Draft 2 adds @RetentionAfterNotAfterSeconds for this. It is not yet released, so it is
      changed in place (it is applied on no tier).

  Creates one procedure and one grant:
    - Ace.ReadDeviceCertificateRevocations(@IssuerCertificateSha256, @RetentionAfterNotAfterSeconds): the revoked
      device certificates that one Device Issuing CA signed (Ace.DeviceInstallationCertificate.IssuerCertificateSha256,
      the SHA-256 of that CA's DER certificate) whose NotAfterUtc + @RetentionAfterNotAfterSeconds is still in the
      future. AceCommander passes DeviceApiContract.ClockSkewBackdate (the allowance it backdates NotBefore by), so the
      value lives in one place and cannot drift; the procedure only bounds it (0 to 3600 seconds). One row each:
      SerialNumber, RevokedAtUtc, ReasonCode and NotAfterUtc, ordered by SerialNumber. ReasonCode is one of V00036's four codes, which are the
      X509RevocationReason names the CRL signer accepts. It reads only; a CRL is public, so the rows carry no person,
      installation or certificate hash.
    - GRANT EXECUTE to AceCommanderService, the role whose only member is the tier's service account (V00043).
  No table, index, role or other grant changes.

  Refusals: 63449 (missing or invalid value), as in V00041 and V00042. 63606 is the migration precondition only; a
  caller never sees it (as in V00041 and V00043).
*/
SET NOCOUNT ON;
SET XACT_ABORT ON;

IF OBJECT_ID(N'Ace.DeviceInstallationCertificate', N'U') IS NULL
   OR OBJECT_ID(N'Ace.DeviceInstallationCertificateRevocation', N'U') IS NULL
   OR OBJECT_ID(N'Ace.AceCommanderServiceRoleMember', N'IF') IS NULL
   OR DATABASE_PRINCIPAL_ID(N'AceCommanderService') IS NULL
   OR OBJECT_ID(N'Ace.ReadDeviceCertificateRevocations', N'P') IS NOT NULL
    THROW 63606, N'V00044 requires V00043.', 1;
GO

/* The revocation feed for one Device Issuing CA. A certificate is listed until NotAfterUtc + the retention (C-D3 with
   H30-b), so the CRL stays bounded by the 30-day leaf lifetime plus the allowance. The time is the database's own UTC
   clock, read once. */
CREATE PROCEDURE [Ace].[ReadDeviceCertificateRevocations]
    @IssuerCertificateSha256 binary(32),
    @RetentionAfterNotAfterSeconds int
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;
    IF @IssuerCertificateSha256 IS NULL OR @IssuerCertificateSha256 = 0x0000000000000000000000000000000000000000000000000000000000000000
       OR @RetentionAfterNotAfterSeconds IS NULL OR @RetentionAfterNotAfterSeconds NOT BETWEEN 0 AND 3600
        THROW 63449, N'Device revocation read refused: missing or invalid value.', 1;
    DECLARE @now datetime2(7) = SYSUTCDATETIME();
    SELECT c.SerialNumber, r.RevokedAtUtc, r.ReasonCode, c.NotAfterUtc
    FROM Ace.DeviceInstallationCertificateRevocation AS r
    JOIN Ace.DeviceInstallationCertificate AS c ON c.CertificateSha256 = r.CertificateSha256
    WHERE c.IssuerCertificateSha256 = @IssuerCertificateSha256
      AND c.NotAfterUtc > DATEADD(SECOND, -@RetentionAfterNotAfterSeconds, @now)
    ORDER BY c.SerialNumber;
END;
GO

GRANT EXECUTE ON OBJECT::[Ace].[ReadDeviceCertificateRevocations] TO [AceCommanderService];
GO
