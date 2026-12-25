/*
  V00058: the developer host check (task 17.73).

  AceCommander's read for the AceOutpost Developer Installer: is this host a developer host of an organization that owns
  it, now? The Installer asks before it installs, adds, upgrades, restores or removes (Bill, 2026-12-22).

  Creates one procedure and one grant:
    - Ace.ReadDeveloperHostCheck(@HostId, @ApproverUserId): one row for each organization whose Owner link to the host is
      Active now. No row means that the host is unknown or that no organization owns it. With several rows, the host is a
      developer host if any row has IsDevelopmentHost = 1.
      @ApproverUserId is NULL when AceCommander asks about its own host. For a host on another machine it is the person
      who approved the Installer's one-time code; then only organizations that person administers now are returned.
    - GRANT EXECUTE to AceDeviceGateway.
  It reads only. No table, index, role or other grant changes.

  Refusals: 63449 (missing or invalid value) and 63603 (the approver is not an Owner or Administrator of an owning
  organization), as in V00040. 63606 is the migration precondition only; a caller never sees it (as in V00044).
*/
SET NOCOUNT ON;
SET XACT_ABORT ON;

IF OBJECT_ID(N'Ace.Host', N'U') IS NULL
   OR OBJECT_ID(N'Ace.HostDevelopmentHostState', N'U') IS NULL
   OR OBJECT_ID(N'Ace.ActiveHostOrganizationLink', N'IF') IS NULL
   OR OBJECT_ID(N'Ace.UserAdministersOrganizationAt', N'IF') IS NULL
   OR DATABASE_PRINCIPAL_ID(N'AceDeviceGateway') IS NULL
   OR OBJECT_ID(N'Ace.ReadDeveloperHostCheck', N'P') IS NOT NULL
    THROW 63606, N'ReadDeveloperHostCheck requires V00040 and must not exist yet.', 1;
GO

/* The marker in force is the latest one with EffectiveFromUtc <= now (as Ace.HostDevelopmentHostAt), so a future change
   does not count yet. The time is the database's own UTC clock, read once.

   IsDevelopmentHost is 1 only when that marker is on AND the returned organization already owned the host when the marker
   was recorded. Otherwise IsDevelopmentHost is 0 and IsMarkedBeforeOwnership is 1. That covers a new owner after a change
   of owner, and a second owner added while the first one still owns the host. If an earlier owner returns and nobody has
   changed the marker, that owner's marker counts again.

   DISTINCT: an organization can have two Active Owner links for a while, when one has a future Retired date and its
   successor is already Active. Both rows hold the same values.

   The marker row's own OwnerOrganizationId is not used for this. Ace.SetHostDevelopmentHost copies it from Ace.Host,
   where it names the organization that first registered the host. After a change of owner it would refuse every marker the
   new owner sets. */
CREATE PROCEDURE [Ace].[ReadDeveloperHostCheck]
    @HostId uniqueidentifier,
    @ApproverUserId uniqueidentifier = NULL
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;
    IF @HostId IS NULL OR @HostId = '00000000-0000-0000-0000-000000000000'
       OR @ApproverUserId = '00000000-0000-0000-0000-000000000000'
        THROW 63449, N'Developer host check refused: missing or invalid value.', 1;
    DECLARE @now datetime2(7) = SYSUTCDATETIME();
    IF @ApproverUserId IS NOT NULL
       AND NOT EXISTS (SELECT 1 FROM Ace.ActiveHostOrganizationLink(@HostId, @now) AS l
                       CROSS APPLY Ace.UserAdministersOrganizationAt(@ApproverUserId, l.OrganizationId, @now) AS a
                       WHERE l.LinkKindCode = 'Owner')
        THROW 63603, N'Refused: the approver is not an Owner or Administrator of the owning organization.', 1;

    SELECT DISTINCT h.HostId, h.DisplayName, l.OrganizationId,
           CAST(CASE WHEN m.IsDevelopmentHost = 1 AND w.OwnedWhenMarked = 1 THEN 1 ELSE 0 END AS bit) AS IsDevelopmentHost,
           CAST(CASE WHEN m.IsDevelopmentHost = 1 AND w.OwnedWhenMarked = 0 THEN 1 ELSE 0 END AS bit) AS IsMarkedBeforeOwnership,
           @now AS CheckedAtUtc
    FROM Ace.Host AS h
    CROSS APPLY Ace.ActiveHostOrganizationLink(h.HostId, @now) AS l
    OUTER APPLY (SELECT TOP (1) s.IsDevelopmentHost, s.RecordedAtUtc
                 FROM Ace.HostDevelopmentHostState AS s
                 WHERE s.HostId = h.HostId AND s.EffectiveFromUtc <= @now
                 ORDER BY s.EffectiveFromUtc DESC) AS m
    CROSS APPLY (SELECT CASE WHEN EXISTS (SELECT 1 FROM Ace.ActiveHostOrganizationLink(h.HostId, m.RecordedAtUtc) AS o
                                          WHERE o.OrganizationId = l.OrganizationId AND o.LinkKindCode = 'Owner')
                             THEN 1 ELSE 0 END AS OwnedWhenMarked) AS w
    WHERE h.HostId = @HostId AND l.LinkKindCode = 'Owner'
      AND (@ApproverUserId IS NULL
           OR EXISTS (SELECT 1 FROM Ace.UserAdministersOrganizationAt(@ApproverUserId, l.OrganizationId, @now)))
    ORDER BY l.OrganizationId;
END;
GO

/* SECURITY-STUB (as in V00038 to V00040): granted to the device gateway role until an AceCommander administration role
   exists. */
GRANT EXECUTE ON OBJECT::[Ace].[ReadDeveloperHostCheck] TO [AceDeviceGateway];
GO
