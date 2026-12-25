#Requires -Version 7.0
#Requires -Module @{ ModuleName = 'Pester'; ModuleVersion = '6.2.0' }

<#
  V00060: ATAP Consulting and ATAP Foundation are seeded as Provisional organizations under Hertzing Household
  (task 17.73), on disposable databases with invented accounts.

  Opt-in (both required; there is no default target):
    ATAP_ORGANIZATIONSEED_DISPOSABLE_AUTHORIZATION = AUTHORIZE_ORGANIZATION_SEED_DISPOSABLE
    ATAP_ORGANIZATIONSEED_DISPOSABLE_SQL_INSTANCE  = the local ExpWhertzing named instance, e.g. localhost\EXPWHERTZING
  Creates ATAPUtilities_OrgSeed_<32 hex> databases, applies the migrations before V00060 and then V00060,
  and drops only the databases it created.
#>

Set-StrictMode -Version Latest

$canRun = [Environment]::GetEnvironmentVariable('ATAP_ORGANIZATIONSEED_DISPOSABLE_AUTHORIZATION', 'Process') -ceq 'AUTHORIZE_ORGANIZATION_SEED_DISPOSABLE' -and
  [Environment]::GetEnvironmentVariable('ATAP_ORGANIZATIONSEED_DISPOSABLE_SQL_INSTANCE', 'Process')

Describe 'ATAP organization seed (V6)' -Tag 'Integration', 'RequiresSql' -Skip:(-not $canRun) {
  BeforeAll {
    $script:instance = [Environment]::GetEnvironmentVariable('ATAP_ORGANIZATIONSEED_DISPOSABLE_SQL_INSTANCE', 'Process')
    $parts = "$script:instance".Split('\')
    if ($parts.Count -ne 2 -or $parts[0] -notin @('.', 'localhost', '127.0.0.1', [Environment]::MachineName) -or $parts[1] -ine 'ExpWhertzing') {
      throw 'Only the local ExpWhertzing named instance is permitted.'
    }
    Import-Module SqlServer -ErrorAction Stop
    $script:created = [Collections.Generic.List[string]]::new()
    $script:sqlDirectory = Join-Path (Resolve-Path (Join-Path $PSScriptRoot '..\..\..')).Path 'Database\Flyway\SQL'
    $script:seedFile = Join-Path $script:sqlDirectory 'V00060__V6_Ace_Seed_ATAP_Organizations.sql'
    if (-not (Test-Path -LiteralPath $script:seedFile)) { throw 'The seed migration was not found.' }
    $script:base = @(Get-ChildItem -LiteralPath $script:sqlDirectory -Filter 'V*.sql' | Where-Object Name -lt 'V00060' | Sort-Object Name | ForEach-Object FullName)
    $script:household = 'dcb6f98f-b069-4900-bacd-279ff0f081fd'
    $script:atap = "'92000002-0000-0000-0000-5882b179d36b','92000002-0000-0000-0000-cffa6a1b4e87'"

    function Invoke-File([string] $Database, [string] $File) {
      Invoke-Sqlcmd -ServerInstance $script:instance -Database $Database -TrustServerCertificate -QueryTimeout 900 `
        -DisableVariables -InputFile $File -ErrorAction Stop
    }
    function Invoke-Q([string] $Database, [string] $Query) {
      Invoke-Sqlcmd -ServerInstance $script:instance -Database $Database -TrustServerCertificate -QueryTimeout 120 `
        -Query $Query -ErrorAction Stop
    }
    function New-ThrowawayDatabase([switch] $WithSeed) {
      $name = 'ATAPUtilities_OrgSeed_' + [guid]::NewGuid().ToString('N')
      Invoke-Q master "CREATE DATABASE [$name] COLLATE SQL_Latin1_General_CP1_CI_AS;"
      $script:created.Add($name)
      foreach ($file in $script:base) { Invoke-File $name $file }
      if ($WithSeed) { Invoke-File $name $script:seedFile }
      $name
    }
    # Invented user; only the household and ATAP organization IDs are the fixed ones the seed looks for.
    function Get-BootstrapSql([hashtable] $Ids) {
      "EXEC Ace.BootstrapFirstUser @UserId='$($Ids.u)', @AccountPhiloteId='$($Ids.ph)', @PersonId='$($Ids.pe)', " +
      "@PersonDisplayName=N'Fixture Owner', @OrganizationId='$($Ids.org)', @OrganizationEntityTypeCode='Household', " +
      "@OrganizationDisplayName=N'Fixture Household', @MembershipId='$($Ids.m)', @TimeZoneId=N'America/Denver', " +
      "@SourceReference=N'organization seed fixture'"
    }
    function New-Ids([string] $Organization = $script:household) {
      @{ u = [guid]::NewGuid(); ph = [guid]::NewGuid(); pe = [guid]::NewGuid(); org = $Organization; m = [guid]::NewGuid() }
    }
    function Get-Atap([string] $Database) {
      @(Invoke-Q $Database @"
SELECT o.DisplayName,
       (SELECT TOP (1) StatusCode FROM Ace.OrganizationEntityProvisioningState s WHERE s.EntityId = o.OrganizationId ORDER BY EffectiveFromUtc DESC) AS Status,
       p.OwnerOrganizationId AS ProvenanceOrg, e.OwnerOrganizationId AS EntityOrg, o.OwnerOrganizationId AS SelfOrg, o.OrganizationId,
       (SELECT COUNT(*) FROM Ace.OrganizationRolesAt(o.CreatedByUserId, o.OrganizationId, SYSUTCDATETIME()) WHERE RoleCode = 'Owner') AS Owners,
       (SELECT COUNT(*) FROM Ace.Membership m WHERE m.OrganizationId = o.OrganizationId) AS Members,
       (SELECT COUNT(*) FROM ATAPUtilities.PhiloteValidityPeriod v WHERE v.PhiloteId = o.OrganizationId) AS Periods
FROM Ace.Organization o
JOIN Ace.OrganizationFactProvenance p ON p.PhiloteId = o.OrganizationId
JOIN Ace.OrganizationEntity e ON e.EntityId = o.OrganizationId
WHERE o.OrganizationId IN ($($script:atap)) ORDER BY o.DisplayName;
"@)
    }
    # Row counts and a checksum of every table the seed can write.
    function Get-Snapshot([string] $Database) {
      @(foreach ($table in 'ATAPUtilities.Philote', 'ATAPUtilities.PhiloteValidityPeriod', 'Ace.Organization',
          'Ace.OrganizationEntity', 'Ace.OrganizationFactProvenance', 'Ace.OrganizationEntityProvisioningState',
          'Ace.Membership', 'Ace.OrganizationRoleState') {
          $row = Invoke-Q $Database "SELECT COUNT(*) AS n, ISNULL(CHECKSUM_AGG(BINARY_CHECKSUM(*)), 0) AS c FROM $table"
          "$table=$($row.n):$($row.c)"
        }) -join ';'
    }
    function Assert-Seeded([string] $Database, [string] $ProvenanceOwner) {
      $rows = @(Get-Atap $Database)
      $rows.Count | Should -Be 2
      ($rows.DisplayName -join ',') | Should -Be 'ATAP Consulting,ATAP Foundation'
      foreach ($row in $rows) {
        $row.Status | Should -Be 'Provisional'
        $row.SelfOrg | Should -Be $row.OrganizationId
        $row.Owners | Should -Be 1
        $row.Members | Should -Be 1
        $row.Periods | Should -Be 1
        if ($ProvenanceOwner -eq 'Household') {
          "$($row.ProvenanceOrg)" | Should -Be $script:household
          "$($row.EntityOrg)" | Should -Be $script:household
        } else {
          $row.ProvenanceOrg | Should -BeOfType ([DBNull])
          $row.EntityOrg | Should -BeOfType ([DBNull])
        }
      }
    }
  }

  AfterAll {
    foreach ($name in $script:created) {
      if ($name -cmatch '^ATAPUtilities_OrgSeed_[0-9a-f]{32}$') {
        Invoke-Q master "IF DB_ID(N'$name') IS NOT NULL BEGIN ALTER DATABASE [$name] SET SINGLE_USER WITH ROLLBACK IMMEDIATE; DROP DATABASE [$name]; END"
      }
    }
  }

  It 'changes BootstrapFirstUser only by the added block' {
    $read = {
      param($Path)
      $lines = Get-Content -LiteralPath $Path
      $i = 0
      while ($lines[$i] -notmatch '^(CREATE|CREATE OR ALTER) PROCEDURE \[Ace\]\.\[BootstrapFirstUser\]$') { $i++ }
      $j = $i
      while ($lines[$j] -cne 'GO') { $j++ }
      $lines[($i + 1)..($j - 1)]
    }
    $old = @(& $read (Join-Path $script:sqlDirectory 'V00041__V6_Ace_First_User_Bootstrap.sql'))
    $new = @(& $read $script:seedFile)
    ($new.Count - $old.Count) | Should -Be 7
    $first = 0
    while ($old[$first] -ceq $new[$first]) { $first++ }
    (@($new[0..($first - 1)]) + @($new[($first + 7)..($new.Count - 1)]) -join "`n") | Should -BeExactly ($old -join "`n")
  }

  Context 'a new, empty database' {
    BeforeAll {
      $script:newDb = New-ThrowawayDatabase -WithSeed
      $script:beforeBootstrap = @(Get-Atap $script:newDb).Count
      # As Commander's account would call it: a user that is only in AceDeviceGateway, not the database owner.
      Invoke-Q $script:newDb 'CREATE USER SeedCaller WITHOUT LOGIN; ALTER ROLE AceDeviceGateway ADD MEMBER SeedCaller;'
      $script:ids = New-Ids
      $script:first = @(Invoke-Q $script:newDb "EXECUTE AS USER = 'SeedCaller'; $(Get-BootstrapSql $script:ids); REVERT;")
    }
    It 'has no ATAP organization before the first user' { $script:beforeBootstrap | Should -Be 0 }
    It 'still returns one bootstrap row' { $script:first.Count | Should -Be 1; $script:first[0].Disposition | Should -Be 'Created' }
    It 'returns exactly one result set with the six V00041 columns' {
      $command = [Microsoft.Data.SqlClient.SqlConnection]::new("Server=$script:instance;Database=$script:newDb;Integrated Security=true;TrustServerCertificate=true;Pooling=false").CreateCommand()
      $command.CommandText = Get-BootstrapSql $script:ids
      $sets = [Data.DataSet]::new()
      try { $null = [Microsoft.Data.SqlClient.SqlDataAdapter]::new($command).Fill($sets) } finally { $command.Connection.Dispose() }
      $sets.Tables.Count | Should -Be 1
      $sets.Tables[0].Rows.Count | Should -Be 1
      @($sets.Tables[0].Columns | ForEach-Object ColumnName) -join ',' | Should -BeExactly 'Disposition,UserId,PersonId,OrganizationId,MembershipId,RoleCode'
    }
    It 'has both after the first user, under the Household' { Assert-Seeded $script:newDb 'Household' }
    It 'changes nothing when run again (bootstrap replay and seed)' {
      $before = Get-Snapshot $script:newDb
      (Invoke-Q $script:newDb (Get-BootstrapSql $script:ids)).Disposition | Should -Be 'ExactReplay'
      Invoke-Q $script:newDb 'EXEC Ace.SeedAtapOrganizations'
      Get-Snapshot $script:newDb | Should -BeExactly $before
    }
    It 'refuses to apply the migration file twice (63798) and changes nothing' {
      $before = Get-Snapshot $script:newDb
      { Invoke-File $script:newDb $script:seedFile } | Should -Throw '*must not have run*'
      Get-Snapshot $script:newDb | Should -BeExactly $before
    }
    It 'gives the caller no direct right to the seed procedure' {
      { Invoke-Q $script:newDb "EXECUTE AS USER = 'SeedCaller'; EXEC Ace.SeedAtapOrganizations;" } | Should -Throw '*permission*'
    }
  }

  Context 'an existing database that has only the Household' {
    BeforeAll {
      $script:oldDb = New-ThrowawayDatabase
      Invoke-Q $script:oldDb (Get-BootstrapSql (New-Ids)) | Out-Null
      $script:hadBefore = @(Get-Atap $script:oldDb).Count
      Invoke-File $script:oldDb $script:seedFile
    }
    It 'had no ATAP organization' { $script:hadBefore | Should -Be 0 }
    It 'gets both from the migration, under the Household' { Assert-Seeded $script:oldDb 'Household' }
    It 'changes nothing when the seed runs again' {
      $before = Get-Snapshot $script:oldDb
      Invoke-Q $script:oldDb 'EXEC Ace.SeedAtapOrganizations'
      Get-Snapshot $script:oldDb | Should -BeExactly $before
    }
  }

  Context 'an existing database seeded by hand, like Experimental' {
    BeforeAll {
      $script:handDb = New-ThrowawayDatabase
      $ids = New-Ids
      Invoke-Q $script:handDb (Get-BootstrapSql $ids) | Out-Null
      # User-owned provenance, as the Experimental rows have (no @OwningOrganizationId).
      foreach ($org in @(
          @('92000002-0000-0000-0000-5882b179d36b', 'ATAP Consulting', '2830882a-78f3-4515-be7b-5a1d3eaa02c3'),
          @('92000002-0000-0000-0000-cffa6a1b4e87', 'ATAP Foundation', '72bad259-9873-46d7-89c8-611325f871bf'))) {
        Invoke-Q $script:handDb ("EXEC Ace.SeedOrganization @OrganizationId='$($org[0])', @OrganizationEntityTypeCode='Organization', " +
          "@OrganizationDisplayName=N'$($org[1])', @CreatorUserId='$($ids.u)', @CreatorMembershipId='$($org[2])', " +
          "@SourceReference=N'organization seed fixture', @ProvisioningStatusCode='Provisional'") | Out-Null
      }
      $script:handBefore = Get-Snapshot $script:handDb
      Invoke-File $script:handDb $script:seedFile
    }
    It 'leaves every existing row as it was' { Get-Snapshot $script:handDb | Should -BeExactly $script:handBefore }
    It 'keeps the user-owned provenance' { Assert-Seeded $script:handDb 'User' }
  }

  Context 'refusals and skips' {
    It 'rolls the first user back when an ATAP organization ID is already used (63596)' {
      $db = New-ThrowawayDatabase -WithSeed
      Invoke-Q $db "INSERT INTO ATAPUtilities.Philote (PhiloteId, AdditionalIdsStub) VALUES ('92000002-0000-0000-0000-cffa6a1b4e87', NULL)"
      $before = Get-Snapshot $db
      { Invoke-Q $db (Get-BootstrapSql (New-Ids)) } | Should -Throw '*ID or name is already used*'
      (Invoke-Q $db 'SELECT COUNT(*) AS n FROM Ace.[User]').n | Should -Be 0
      Get-Snapshot $db | Should -BeExactly $before
    }
    It 'stops the migration when the name is already used with another ID, and adds nothing' {
      $db = New-ThrowawayDatabase
      $ids = New-Ids
      Invoke-Q $db (Get-BootstrapSql $ids) | Out-Null
      Invoke-Q $db ("EXEC Ace.SeedOrganization @OrganizationId='$([guid]::NewGuid())', @OrganizationEntityTypeCode='Organization', " +
        "@OrganizationDisplayName=N'ATAP Consulting', @CreatorUserId='$($ids.u)', @CreatorMembershipId='$([guid]::NewGuid())', " +
        "@SourceReference=N'organization seed fixture'") | Out-Null
      $before = Get-Snapshot $db
      { Invoke-File $db $script:seedFile } | Should -Throw '*ID or name is already used*'
      Get-Snapshot $db | Should -BeExactly $before
    }
    It 'seeds nothing, without failing, when the Household''s creator has no active account' {
      $db = New-ThrowawayDatabase
      $ids = New-Ids
      Invoke-Q $db (Get-BootstrapSql $ids) | Out-Null
      Invoke-Q $db "UPDATE Ace.UserState SET StatusCode = 'Suspended' WHERE UserId = '$($ids.u)'"
      $before = Get-Snapshot $db
      Invoke-File $db $script:seedFile
      Get-Snapshot $db | Should -BeExactly $before
      (Invoke-Q $db 'DECLARE @o nvarchar(24); EXEC Ace.SeedAtapOrganizations @o OUTPUT; SELECT @o AS o').o | Should -Be 'NotAdministered'
    }
  }

  Context 'a database whose first household is someone else' {
    It 'gets no ATAP organization' {
      $db = New-ThrowawayDatabase -WithSeed
      (Invoke-Q $db (Get-BootstrapSql (New-Ids ([guid]::NewGuid().ToString())))).Disposition | Should -Be 'Created'
      @(Get-Atap $db).Count | Should -Be 0
    }
  }
}
