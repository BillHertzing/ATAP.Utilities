/*
  V00051 Organization tier safeguards (R1), ATAPUtilities.Database 0.1.43.
  A forward migration: earlier scripts are never edited. Version assigned by the coordinator at commit (Bill's A44).
  Bill (2026-12-09) put R1's two safeguards in the migration after the R2 completeness migration (V00050).

  What it does: CREATE OR ALTER of V00038's Ace.DefineOrganizationTier. Signature, result set, ExactReplay, and the
  refusals 63449, 63549 and 63592 are unchanged, so AceCommander's caller (Ace-wt-49 commit 9abf5fd,
  OrganizationTierProvisioning.cs) needs no change: it already maps 63549 and 63792. Two additions:
    (b) 63792: the acting user (@CreatedByUserId) must be an Owner or Administrator of the organization at the time
        of the call (Ace.UserAdministersOrganizationAt, V00040).
        There is no exemption for the organization's creator: after V00050 every creator is Owner (Bill D1,
        2026-12-09), and 9abf5fd calls this procedure only after BootstrapFirstUser has made the caller Owner. So this migration requires V00050 first
        (precondition 63790 checks Ace.CompleteOrganizationCreator).
    (c) 63793: the name 'Production' is kept for the Production level, and the Production level for that name (Bill,
        2026-12-09), byte-for-byte, as the Installer's sidecar reader already requires (SidecarReader.cs l.142-143).

  Tier names (Bill D1, 2026-12-10, "Experimental/Development"): the tier names are Experimental, Development,
  Integration, QA and Production, the same strings as the Ace.DeploymentTier codes (V00035). Nothing in this procedure
  hard-codes them except Production. A wider rule (every name equal to a level code must have that level) would
  enforce D1 in SQL; it is not here because Bill approved only the Production rule.

  Still open with Bill (day report decision 5): own-tier rows only, IsDevelopmentHostOnly for Integration and QA,
  and whether a claim defines Production automatically. None changes this migration.

  Refusals: 63790 precondition, 63792, 63793 (from the 63790-63799 range of the C1 addendum). Grants unchanged:
  ALTER keeps the existing EXECUTE grants.
*/
SET NOCOUNT ON;
SET XACT_ABORT ON;

IF OBJECT_ID(N'Ace.DefineOrganizationTier', N'P') IS NULL
   OR OBJECT_ID(N'Ace.UserAdministersOrganizationAt', N'IF') IS NULL
   OR OBJECT_ID(N'Ace.CompleteOrganizationCreator', N'P') IS NULL
    THROW 63790, N'Organization-tier-safeguards requires V00038, V00040 and V00050.', 1;
GO

CREATE OR ALTER PROCEDURE [Ace].[DefineOrganizationTier]
    @OrganizationId uniqueidentifier, @TierName nvarchar(64), @TierCode varchar(16), @IsDevelopmentHostOnly bit,
    @CreatedByUserId uniqueidentifier
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;
    IF @OrganizationId IS NULL OR @CreatedByUserId IS NULL OR @IsDevelopmentHostOnly IS NULL
       OR @TierName IS NULL OR LEN(@TierName) = 0 OR @TierName <> LTRIM(RTRIM(@TierName))
       OR @TierCode IS NULL OR NOT EXISTS (SELECT 1 FROM Ace.DeploymentTier WHERE TierCode = @TierCode)
       OR NOT EXISTS (SELECT 1 FROM Ace.Organization WHERE OrganizationId = @OrganizationId)
        THROW 63449, N'Organization tier refused: missing or invalid value.', 1;
    IF @TierCode = 'Production' AND @IsDevelopmentHostOnly = 1
        THROW 63592, N'Organization tier refused: a Production-level tier cannot be development-only.', 1;
    IF (@TierName = N'Production' COLLATE Latin1_General_100_BIN2 AND @TierCode <> 'Production')
       OR (@TierCode = 'Production' AND @TierName <> N'Production' COLLATE Latin1_General_100_BIN2)
        THROW 63793, N'Organization tier refused: the name Production is reserved for the Production level, and that level for it.', 1;
    DECLARE @disposition nvarchar(16), @id uniqueidentifier, @code varchar(16), @devOnly bit;
    BEGIN TRANSACTION;
        IF NOT EXISTS (SELECT 1 FROM Ace.UserAdministersOrganizationAt(@CreatedByUserId, @OrganizationId, SYSUTCDATETIME()))
            THROW 63792, N'Organization tier refused: the acting user is not an Owner or Administrator of the organization.', 1;
        SELECT @id = OrganizationTierId, @code = TierCode, @devOnly = IsDevelopmentHostOnly
        FROM Ace.OrganizationTier WITH (UPDLOCK, HOLDLOCK) WHERE OrganizationId = @OrganizationId AND TierName = @TierName;
        IF @id IS NOT NULL
        BEGIN
            IF @code <> @TierCode OR @devOnly <> @IsDevelopmentHostOnly
                THROW 63549, N'Organization tier refused: the name is already defined with another level or flag.', 1;
            SET @disposition = N'ExactReplay';
        END
        ELSE
        BEGIN
            SET @id = NEWID();
            INSERT INTO Ace.OrganizationTier (OwnerUserId, OwnerOrganizationId, CreatedByUserId, OrganizationTierId, OrganizationId, TierName, TierCode, IsDevelopmentHostOnly, CreatedAtUtc)
            VALUES (NULL, @OrganizationId, @CreatedByUserId, @id, @OrganizationId, @TierName, @TierCode, @IsDevelopmentHostOnly, SYSUTCDATETIME());
            SET @disposition = N'Defined';
        END;
    COMMIT TRANSACTION;
    SELECT @disposition AS Disposition, @id AS OrganizationTierId, @TierCode AS TierCode, @IsDevelopmentHostOnly AS IsDevelopmentHostOnly,
           CAST(CASE WHEN EXISTS (SELECT 1 FROM Ace.OrganizationTierRetirement WHERE OrganizationTierId = @id) THEN 1 ELSE 0 END AS bit) AS IsRetired;
END;
GO
