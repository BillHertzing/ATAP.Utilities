#Requires -Version 7.0
#Requires -Module @{ ModuleName = 'Pester'; ModuleVersion = '6.2.0' }

<#
  Task 17.70, item N1, V00057: a suspended account has no organization role and cannot give one (disposable database).

  Opt-in (the first two are required; there is no default target):
    ATAP_SUSPENDEDROLES_DISPOSABLE_AUTHORIZATION = AUTHORIZE_SUSPENDED_ROLES_DISPOSABLE
    ATAP_SUSPENDEDROLES_DISPOSABLE_SQL_INSTANCE  = the local ExpWhertzing named instance, e.g. localhost\EXPWHERTZING
    ATAP_SUSPENDEDROLES_SQL_DIRECTORY            = the Flyway SQL folder; default Database\Flyway\SQL of this repository
  The fixture creates ATAPUtilities_SuspRoles_<32 hex>, applies every V*.sql, then drops the database.
#>

Set-StrictMode -Version Latest

Describe 'Organization roles of a suspended account (V6)' -Tag 'Integration', 'RequiresSql' {
  $canRun = [Environment]::GetEnvironmentVariable('ATAP_SUSPENDEDROLES_DISPOSABLE_AUTHORIZATION', 'Process') -ceq 'AUTHORIZE_SUSPENDED_ROLES_DISPOSABLE' -and
    [Environment]::GetEnvironmentVariable('ATAP_SUSPENDEDROLES_DISPOSABLE_SQL_INSTANCE', 'Process')

  BeforeAll {
    $script:instance = [Environment]::GetEnvironmentVariable('ATAP_SUSPENDEDROLES_DISPOSABLE_SQL_INSTANCE', 'Process')
    $script:connection = $null
    $script:created = $false
    $script:database = $null
    if ([Environment]::GetEnvironmentVariable('ATAP_SUSPENDEDROLES_DISPOSABLE_AUTHORIZATION', 'Process') -cne 'AUTHORIZE_SUSPENDED_ROLES_DISPOSABLE' -or
        -not $script:instance) { return }

    $parts = $script:instance.Split('\')
    if ($parts.Count -ne 2 -or $parts[0] -notin @('.', 'localhost', '127.0.0.1', [Environment]::MachineName) -or $parts[1] -ine 'ExpWhertzing') {
      throw 'Only the local ExpWhertzing named instance is permitted.'
    }
    Import-Module SqlServer -ErrorAction Stop
    $sqlDirectory = [Environment]::GetEnvironmentVariable('ATAP_SUSPENDEDROLES_SQL_DIRECTORY', 'Process')
    if (-not $sqlDirectory) { $sqlDirectory = Join-Path (Resolve-Path (Join-Path $PSScriptRoot '..\..\..')).Path 'Database\Flyway\SQL' }
    $files = @(Get-ChildItem -LiteralPath $sqlDirectory -Filter 'V*.sql' | Sort-Object Name | ForEach-Object FullName)
    if ($files.Count -eq 0) { throw 'No migration was found.' }

    # Runs one batch. Returns Ok, Rows (of the last result set) and the SQL error Number (0 when Ok).
    function Invoke-Fx {
      param([string] $Sql, [hashtable] $Parameters = @{})
      $command = $script:connection.CreateCommand()
      $command.CommandText = $Sql
      foreach ($key in $Parameters.Keys) { $null = $command.Parameters.AddWithValue("@$key", $Parameters[$key]) }
      $sets = [Data.DataSet]::new()
      try {
        $null = [Microsoft.Data.SqlClient.SqlDataAdapter]::new($command).Fill($sets)
        $rows = @(if ($sets.Tables.Count) { $sets.Tables[$sets.Tables.Count - 1].Rows })
        [pscustomobject]@{ Ok = $true; Rows = $rows; Number = 0; Message = '' }
      }
      catch {
        $sqlError = $_.Exception
        while ($sqlError -and -not ($sqlError -is [Microsoft.Data.SqlClient.SqlException])) { $sqlError = $sqlError.InnerException }
        if (-not $sqlError) { throw }
        [pscustomobject]@{ Ok = $false; Rows = @(); Number = $sqlError.Number; Message = $sqlError.Message }
      }
    }
    function Invoke-Seed([string] $Sql, [hashtable] $Parameters) {
      $result = Invoke-Fx $Sql $Parameters
      if (-not $result.Ok) { throw "Seed failed: $($result.Number) $($result.Message)" }
    }

    # An active account with a person, in the shape Ace.BootstrapFirstUser writes.
    function New-Account {
      $a = @{ u = [guid]::NewGuid(); ph = [guid]::NewGuid(); pe = [guid]::NewGuid() }
      Invoke-Seed @'
DECLARE @now datetime2(7) = SYSUTCDATETIME(), @period uniqueidentifier = NEWID(), @state uniqueidentifier = NEWID();
BEGIN TRANSACTION;
INSERT INTO ATAPUtilities.Philote (PhiloteId, AdditionalIdsStub) VALUES (@ph, NULL), (@state, NULL), (@pe, NULL);
INSERT INTO ATAPUtilities.PhiloteValidityPeriod (PhiloteValidityPeriodId, PhiloteId, PreviousValidToUtc, ValidFromUtc, ValidToUtc)
VALUES (@period, @ph, NULL, @now, NULL), (NEWID(), @pe, NULL, @now, NULL);
INSERT INTO Ace.[User] (UserId, PhiloteId, PersonId, OwnerUserId, OwnerOrganizationId, CreatedByUserId) VALUES (@u, @ph, NULL, @u, NULL, @u);
INSERT INTO Ace.OrganizationFactProvenance (OwnerUserId, OwnerOrganizationId, CreatedByUserId, PhiloteId, PrincipalId, SourceReference, OccurredAtUtc, RecordedAtUtc, OriginKind)
VALUES (@u, NULL, @u, @state, @ph, N'N1 fixture', @now, @now, 'Manual'), (@u, NULL, @u, @pe, @ph, N'N1 fixture', @now, @now, 'Manual');
INSERT INTO Ace.UserState (OwnerUserId, OwnerOrganizationId, CreatedByUserId, UserStateId, UserId, AccountPhiloteId, PhiloteValidityPeriodId, ValidFromUtc, ValidToUtc, StatusCode)
VALUES (@u, NULL, @u, @state, @u, @ph, @period, @now, NULL, 'Active');
INSERT INTO Ace.OrganizationEntity (OwnerUserId, OwnerOrganizationId, CreatedByUserId, EntityId, EntityTypeCode) VALUES (@u, NULL, @u, @pe, 'Person');
INSERT INTO Ace.Person (OwnerUserId, OwnerOrganizationId, CreatedByUserId, PersonId, DisplayName, ClaimStatusCode) VALUES (@u, NULL, @u, @pe, N'Fixture', 'Self');
UPDATE Ace.[User] SET PersonId = @pe WHERE UserId = @u;
COMMIT TRANSACTION;
'@ $a
      $a
    }

    function Add-OrganizationMember([guid] $Org, $Account) {
      Invoke-Seed @'
DECLARE @now datetime2(7) = SYSUTCDATETIME(), @m uniqueidentifier = NEWID();
BEGIN TRANSACTION;
INSERT INTO ATAPUtilities.Philote (PhiloteId, AdditionalIdsStub) VALUES (@m, NULL);
INSERT INTO ATAPUtilities.PhiloteValidityPeriod (PhiloteValidityPeriodId, PhiloteId, PreviousValidToUtc, ValidFromUtc, ValidToUtc) VALUES (NEWID(), @m, NULL, @now, NULL);
INSERT INTO Ace.OrganizationFactProvenance (OwnerUserId, OwnerOrganizationId, CreatedByUserId, PhiloteId, PrincipalId, SourceReference, OccurredAtUtc, RecordedAtUtc, OriginKind)
VALUES (NULL, @org, @u, @m, @ph, N'N1 fixture', @now, @now, 'Manual');
INSERT INTO Ace.Membership (OwnerUserId, OwnerOrganizationId, CreatedByUserId, MembershipId, PersonId, OrganizationId, IsPrimary, MembershipKindCode)
VALUES (NULL, @org, @u, @m, @pe, @org, 0, 'Unspecified');
COMMIT TRANSACTION;
'@ @{ org = $Org; u = $Account.u; ph = $Account.ph; pe = $Account.pe }
    }

    # An organization with its creator as a member, and no role recorded yet.
    function New-Organization($Creator) {
      $org = [guid]::NewGuid()
      Invoke-Seed @'
DECLARE @now datetime2(7) = SYSUTCDATETIME();
BEGIN TRANSACTION;
INSERT INTO ATAPUtilities.Philote (PhiloteId, AdditionalIdsStub) VALUES (@org, NULL);
INSERT INTO ATAPUtilities.PhiloteValidityPeriod (PhiloteValidityPeriodId, PhiloteId, PreviousValidToUtc, ValidFromUtc, ValidToUtc) VALUES (NEWID(), @org, NULL, @now, NULL);
INSERT INTO Ace.OrganizationFactProvenance (OwnerUserId, OwnerOrganizationId, CreatedByUserId, PhiloteId, PrincipalId, SourceReference, OccurredAtUtc, RecordedAtUtc, OriginKind)
VALUES (@u, NULL, @u, @org, @ph, N'N1 fixture', @now, @now, 'Manual');
INSERT INTO Ace.OrganizationEntity (OwnerUserId, OwnerOrganizationId, CreatedByUserId, EntityId, EntityTypeCode) VALUES (@u, NULL, @u, @org, 'Organization');
INSERT INTO Ace.Organization (OwnerUserId, OwnerOrganizationId, CreatedByUserId, OrganizationId, EntityTypeCode, DisplayName, DefaultMemberRoleId)
VALUES (NULL, @org, @u, @org, 'Organization', N'Fixture Org', NULL);
COMMIT TRANSACTION;
'@ @{ u = $Creator.u; ph = $Creator.ph; org = $org }
      Add-OrganizationMember $org $Creator
      $org
    }

    # Ends the current account state and starts another one.
    function Set-AccountState($Account, [string] $Status) {
      Invoke-Seed @'
DECLARE @now datetime2(7) = SYSUTCDATETIME(), @state uniqueidentifier = NEWID();
BEGIN TRANSACTION;
UPDATE Ace.UserState SET ValidToUtc = @now WHERE UserId = @u AND ValidToUtc IS NULL;
INSERT INTO ATAPUtilities.Philote (PhiloteId, AdditionalIdsStub) VALUES (@state, NULL);
INSERT INTO Ace.OrganizationFactProvenance (OwnerUserId, OwnerOrganizationId, CreatedByUserId, PhiloteId, PrincipalId, SourceReference, OccurredAtUtc, RecordedAtUtc, OriginKind)
VALUES (@u, NULL, @u, @state, @ph, N'N1 fixture', @now, @now, 'Manual');
INSERT INTO Ace.UserState (OwnerUserId, OwnerOrganizationId, CreatedByUserId, UserStateId, UserId, AccountPhiloteId, PhiloteValidityPeriodId, ValidFromUtc, ValidToUtc, StatusCode)
SELECT @u, NULL, @u, @state, @u, @ph, PhiloteValidityPeriodId, @now, NULL, @status FROM ATAPUtilities.PhiloteValidityPeriod WHERE PhiloteId = @ph;
COMMIT TRANSACTION;
'@ @{ u = $Account.u; ph = $Account.ph; status = $Status }
    }

    function Set-Role([guid] $Org, $Person, [string] $Role, [int] $Granted, $Acting) {
      Invoke-Fx 'EXEC Ace.SetOrganizationRole @org, @pe, @role, @granted, @acting' @{ org = $Org; pe = $Person.pe; role = $Role; granted = $Granted; acting = $Acting.u }
    }
    function Get-Role([guid] $Org, $Account) {
      $result = Invoke-Fx 'SELECT RoleCode FROM Ace.OrganizationRolesAt(@u, @org, SYSUTCDATETIME()) ORDER BY RoleCode' @{ u = $Account.u; org = $Org }
      if (-not $result.Ok) { throw $result.Message }
      @($result.Rows | ForEach-Object { $_.RoleCode }) -join ','
    }

    # An organization created and owned by A, with B holding $Role. Both accounts are active.
    function New-Pair([string] $Role) {
      $a = New-Account; $b = New-Account; $org = New-Organization $a; Add-OrganizationMember $org $b
      foreach ($r in (Set-Role $org $a 'Owner' 1 $a), (Set-Role $org $b $Role 1 $a)) { if (-not $r.Ok) { throw "Role seed failed: $($r.Message)" } }
      [pscustomobject]@{ Org = $org; A = $a; B = $b }
    }

    $script:database = 'ATAPUtilities_SuspRoles_' + [guid]::NewGuid().ToString('N')
    Invoke-Sqlcmd -ServerInstance $script:instance -Database master -TrustServerCertificate -QueryTimeout 120 -ErrorAction Stop `
      -Query "CREATE DATABASE [$($script:database)] COLLATE SQL_Latin1_General_CP1_CI_AS;"
    $script:created = $true
    foreach ($file in $files) {
      Invoke-Sqlcmd -ServerInstance $script:instance -Database $script:database -TrustServerCertificate -QueryTimeout 900 -DisableVariables -InputFile $file -ErrorAction Stop
    }
    $script:connection = [Microsoft.Data.SqlClient.SqlConnection]::new("Server=$($script:instance);Database=$($script:database);Integrated Security=true;Encrypt=true;TrustServerCertificate=true")
    $script:connection.Open()

    # Runs first: BootstrapFirstUser works only while the database has no user.
    $sql = 'EXEC Ace.BootstrapFirstUser @UserId=@u,@AccountPhiloteId=@ph,@PersonId=@pe,@PersonDisplayName=N''F'',@OrganizationId=@org,' +
      '@OrganizationEntityTypeCode=''Organization'',@OrganizationDisplayName=N''F'',@MembershipId=@m,@TimeZoneId=N''Mountain Standard Time'',@SourceReference=N''N1 fixture'''
    $ids = @{ u = [guid]::NewGuid(); ph = [guid]::NewGuid(); pe = [guid]::NewGuid(); org = [guid]::NewGuid(); m = [guid]::NewGuid() }
    $script:bootstrap = Invoke-Fx $sql $ids
    $script:replay = Invoke-Fx $sql $ids
  }

  AfterAll {
    if ($script:connection) { $script:connection.Dispose() }
    if ($script:created -and $script:database -cmatch '^ATAPUtilities_SuspRoles_[0-9a-f]{32}$') {
      [Microsoft.Data.SqlClient.SqlConnection]::ClearAllPools()
      Invoke-Sqlcmd -ServerInstance $script:instance -Database master -TrustServerCertificate -QueryTimeout 120 -Query (
        "IF DB_ID(N'$($script:database)') IS NOT NULL BEGIN ALTER DATABASE [$($script:database)] SET SINGLE_USER WITH ROLLBACK IMMEDIATE; DROP DATABASE [$($script:database)]; END")
    }
  }

  Context 'What a suspended account may do' {
    It 'has no role while <_>, and the role is still recorded' -Skip:(-not $canRun) -ForEach 'Suspended', 'Closed', 'Pending' {
      $p = New-Pair 'Administrator'
      Get-Role $p.Org $p.B | Should -Be 'Administrator'
      Set-AccountState $p.B $_
      Get-Role $p.Org $p.B | Should -Be ''
      (Invoke-Fx 'SELECT IsGranted FROM Ace.OrganizationRoleState WHERE OrganizationId = @org AND PersonId = @pe' @{ org = $p.Org; pe = $p.B.pe }).Rows[0].IsGranted | Should -BeTrue
      Get-Role $p.Org $p.A | Should -Be 'Owner'
    }

    It 'a suspended Owner cannot give or take any role (63603)' -Skip:(-not $canRun) {
      $p = New-Pair 'Owner'; $c = New-Account; Add-OrganizationMember $p.Org $c
      Set-AccountState $p.B 'Suspended'
      foreach ($role in 'Member', 'Developer', 'Administrator', 'Owner') { (Set-Role $p.Org $c $role 1 $p.B).Number | Should -Be 63603 }
      (Set-Role $p.Org $p.A 'Owner' 0 $p.B).Number | Should -Be 63603
      Get-Role $p.Org $c | Should -Be ''
    }

    It 'a suspended Administrator cannot give Developer (63603), and could give a role before' -Skip:(-not $canRun) {
      $p = New-Pair 'Administrator'; $c = New-Account; Add-OrganizationMember $p.Org $c
      (Set-Role $p.Org $c 'Member' 1 $p.B).Ok | Should -BeTrue
      Set-AccountState $p.B 'Suspended'
      (Set-Role $p.Org $c 'Developer' 1 $p.B).Number | Should -Be 63603
    }

    It 'a suspended Administrator does not administer the organization and sees no organization' -Skip:(-not $canRun) {
      $p = New-Pair 'Administrator'
      $administers = 'SELECT 1 AS X FROM Ace.UserAdministersOrganizationAt(@u, @org, SYSUTCDATETIME())'
      (Invoke-Fx $administers @{ u = $p.B.u; org = $p.Org }).Rows.Count | Should -Be 1
      (Invoke-Fx 'EXEC Ace.ReadUserOrganizations @u' @{ u = $p.B.u }).Rows.Count | Should -Be 1
      Set-AccountState $p.B 'Suspended'
      (Invoke-Fx $administers @{ u = $p.B.u; org = $p.Org }).Rows.Count | Should -Be 0
      (Invoke-Fx 'EXEC Ace.ReadUserOrganizations @u' @{ u = $p.B.u }).Rows.Count | Should -Be 0
    }

    It 'a suspended Administrator cannot change a host the organization owns (63603)' -Skip:(-not $canRun) {
      $p = New-Pair 'Administrator'; $h = [guid]::NewGuid()
      Invoke-Seed @'
DECLARE @now datetime2(7) = SYSUTCDATETIME(), @link uniqueidentifier = NEWID();
BEGIN TRANSACTION;
INSERT INTO ATAPUtilities.Philote (PhiloteId, AdditionalIdsStub) VALUES (@h, NULL), (@link, NULL);
INSERT INTO Ace.OrganizationFactProvenance (OwnerUserId, OwnerOrganizationId, CreatedByUserId, PhiloteId, PrincipalId, SourceReference, OccurredAtUtc, RecordedAtUtc, OriginKind)
VALUES (NULL, @org, @u, @h, @ph, N'N1 fixture', @now, @now, 'Manual'), (NULL, @org, @u, @link, @ph, N'N1 fixture', @now, @now, 'Manual');
INSERT INTO Ace.OrganizationEntity (OwnerUserId, OwnerOrganizationId, CreatedByUserId, EntityId, EntityTypeCode) VALUES (NULL, @org, @u, @h, 'Host');
INSERT INTO Ace.Host (OwnerUserId, OwnerOrganizationId, CreatedByUserId, HostId, DisplayName) VALUES (NULL, @org, @u, @h, N'fixture-host');
INSERT INTO Ace.HostOrganizationLink (OwnerUserId, OwnerOrganizationId, CreatedByUserId, HostOrganizationLinkId, HostId, OrganizationId, LinkKindCode, ValidFromUtc, ValidToUtc, CreatedAtUtc)
VALUES (NULL, @org, @u, @link, @h, @org, 'Owner', @now, NULL, @now);
INSERT INTO Ace.HostOrganizationLinkState (OwnerUserId, OwnerOrganizationId, CreatedByUserId, HostOrganizationLinkStateId, HostOrganizationLinkId, StatusCode, EffectiveFromUtc, RecordedAtUtc)
VALUES (NULL, @org, @u, NEWID(), @link, 'Active', @now, @now);
COMMIT TRANSACTION;
'@ @{ h = $h; org = $p.Org; u = $p.A.u; ph = $p.A.ph }
      $allowed = Invoke-Fx 'EXEC Ace.SetHostDevelopmentHost @h, 1, @u' @{ h = $h; u = $p.B.u }
      $allowed.Message | Should -Be ''
      Set-AccountState $p.B 'Suspended'
      (Invoke-Fx 'EXEC Ace.SetHostDevelopmentHost @h, 0, @u' @{ h = $h; u = $p.B.u }).Number | Should -Be 63603
    }

    It 'gets the roles back when the account is active again, and a past time keeps its answer' -Skip:(-not $canRun) {
      $p = New-Pair 'Administrator'
      $clock = 'SELECT CONVERT(varchar(27), SYSUTCDATETIME(), 126) AS T'
      $before = (Invoke-Fx $clock).Rows[0].T
      Start-Sleep -Milliseconds 20
      Set-AccountState $p.B 'Suspended'
      Start-Sleep -Milliseconds 20
      $during = (Invoke-Fx $clock).Rows[0].T
      Start-Sleep -Milliseconds 20
      Set-AccountState $p.B 'Active'
      Get-Role $p.Org $p.B | Should -Be 'Administrator'
      $at = 'SELECT RoleCode FROM Ace.OrganizationRolesAt(@u, @org, CAST(@t AS datetime2(7)))'
      (Invoke-Fx $at @{ u = $p.B.u; org = $p.Org; t = $before }).Rows.Count | Should -Be 1
      (Invoke-Fx $at @{ u = $p.B.u; org = $p.Org; t = $during }).Rows.Count | Should -Be 0
    }
  }

  Context 'The first Owner and the last Owner' {
    It 'a suspended creator cannot become the first Owner (63603); an active creator can' -Skip:(-not $canRun) {
      $a = New-Account; $org = New-Organization $a
      Set-AccountState $a 'Suspended'
      (Set-Role $org $a 'Owner' 1 $a).Number | Should -Be 63603
      Set-AccountState $a 'Active'
      (Set-Role $org $a 'Owner' 1 $a).Ok | Should -BeTrue
      Get-Role $org $a | Should -Be 'Owner'
    }

    It 'the creator cannot take Owner back while the only Owner is suspended (63603)' -Skip:(-not $canRun) {
      $p = New-Pair 'Owner'
      (Set-Role $p.Org $p.A 'Owner' 0 $p.B).Ok | Should -BeTrue
      Set-AccountState $p.B 'Suspended'
      (Set-Role $p.Org $p.A 'Owner' 1 $p.A).Number | Should -Be 63603
      Get-Role $p.Org $p.A | Should -Be ''
    }

    It 'the last Owner cannot leave (63601), and can once there is a second active Owner' -Skip:(-not $canRun) {
      $p = New-Pair 'Administrator'
      (Set-Role $p.Org $p.A 'Owner' 0 $p.A).Number | Should -Be 63601
      (Set-Role $p.Org $p.B 'Owner' 1 $p.A).Ok | Should -BeTrue
      (Set-Role $p.Org $p.A 'Owner' 0 $p.A).Ok | Should -BeTrue
    }

    It 'the only active Owner cannot leave while the other Owner is suspended (63601)' -Skip:(-not $canRun) {
      $p = New-Pair 'Owner'
      Set-AccountState $p.B 'Suspended'
      (Set-Role $p.Org $p.A 'Owner' 0 $p.A).Number | Should -Be 63601
      Get-Role $p.Org $p.A | Should -Be 'Owner'
    }

    It 'an active Owner can remove a suspended Owner' -Skip:(-not $canRun) {
      $p = New-Pair 'Owner'
      Set-AccountState $p.B 'Suspended'
      (Set-Role $p.Org $p.B 'Owner' 0 $p.A).Ok | Should -BeTrue
      Set-AccountState $p.B 'Active'
      Get-Role $p.Org $p.B | Should -Be ''
    }
  }

  Context 'Callers' {
    It 'BootstrapFirstUser creates the Owner, and an exact replay is recognized' -Skip:(-not $canRun) {
      $script:bootstrap.Message | Should -Be ''
      $script:bootstrap.Rows[0].Disposition | Should -Be 'Created'
      $script:replay.Rows[0].Disposition | Should -Be 'ExactReplay'
    }

    It 'the AceDeviceGateway role keeps its grants and gets the same answers' -Skip:(-not $canRun) {
      $p = New-Pair 'Administrator'
      Invoke-Seed 'CREATE USER [N1Gateway] WITHOUT LOGIN; ALTER ROLE [AceDeviceGateway] ADD MEMBER [N1Gateway];' @{}
      $read = 'EXECUTE AS USER = ''N1Gateway''; SELECT RoleCode FROM Ace.OrganizationRolesAt(@u, @org, SYSUTCDATETIME()); REVERT;'
      $result = Invoke-Fx $read @{ u = $p.B.u; org = $p.Org }
      $result.Message | Should -Be ''
      $result.Rows.Count | Should -Be 1
      Set-AccountState $p.B 'Suspended'
      (Invoke-Fx $read @{ u = $p.B.u; org = $p.Org }).Rows.Count | Should -Be 0
      (Invoke-Fx 'EXECUTE AS USER = ''N1Gateway''; SELECT HAS_PERMS_BY_NAME(''Ace.SetOrganizationRole'', ''OBJECT'', ''EXECUTE'') AS P; REVERT;').Rows[0].P | Should -Be 1
    }
  }
}
