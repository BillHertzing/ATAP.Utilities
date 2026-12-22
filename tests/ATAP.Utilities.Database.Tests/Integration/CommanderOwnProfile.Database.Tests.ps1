#Requires -Version 7.0
#Requires -Module @{ ModuleName = 'Pester'; ModuleVersion = '6.2.0' }

<#
  B4 (V6 user-code move, phase B): behaviour of the Commander own-profile migration on a disposable database.
  The migration adds Ace.ReadOwnProfile, Ace.SaveOwnProfile, Ace.ReadOwnPreferences, Ace.SaveOwnPreferences and
  Ace.ReadOrganizationUserDirectory (refusals 61820-61829) in V00052__V6_Ace_Commander_Own_Profile.sql (0.1.44).
  B3 (Bill, 2026-12-13): the user directory is visible to Owners and Administrators.

  Opt-in (both required; there is no default target):
    ATAP_OWNPROFILE_DISPOSABLE_AUTHORIZATION = AUTHORIZE_V6_OWN_PROFILE_DISPOSABLE
    ATAP_OWNPROFILE_DISPOSABLE_SQL_INSTANCE  = a local DevWhertzing named instance, e.g. localhost\DEVWHERTZING
  The fixture creates ATAPUtilities_OwnProfile_<32 hex>, applies every V*.sql with
  sqlcmd variables off, seeds accounts as dbo, and drops the database in AfterAll. It touches no other database.
  The PII keys are fixture strings, not secrets.
#>

Set-StrictMode -Version Latest

Describe 'Commander own profile, preferences and user directory (V6 phase B)' -Tag 'Integration', 'RequiresSql' {
  $authorization = [Environment]::GetEnvironmentVariable('ATAP_OWNPROFILE_DISPOSABLE_AUTHORIZATION', 'Process')
  $canRun = $authorization -ceq 'AUTHORIZE_V6_OWN_PROFILE_DISPOSABLE' -and
    [Environment]::GetEnvironmentVariable('ATAP_OWNPROFILE_DISPOSABLE_SQL_INSTANCE', 'Process')

  BeforeAll {
    $authorization = [Environment]::GetEnvironmentVariable('ATAP_OWNPROFILE_DISPOSABLE_AUTHORIZATION', 'Process')
    $localInstance = [Environment]::GetEnvironmentVariable('ATAP_OWNPROFILE_DISPOSABLE_SQL_INSTANCE', 'Process')
    $script:connection = $null
    $script:created = $false
    $script:database = $null
    if ($authorization -cne 'AUTHORIZE_V6_OWN_PROFILE_DISPOSABLE' -or -not $localInstance) { return }

    Import-Module SqlServer -ErrorAction Stop
    $repoRoot = (Resolve-Path (Join-Path $PSScriptRoot '..\..\..')).Path
    $sqlDirectory = Join-Path $repoRoot 'Database\Flyway\SQL'
    $script:database = 'ATAPUtilities_OwnProfile_' + [guid]::NewGuid().ToString('N')

    function Assert-OwnProfileTarget {
      $parts = $localInstance.Split('\')
      if ($parts.Count -ne 2 -or $parts[0] -notin @('.', 'localhost', '127.0.0.1', [Environment]::MachineName) -or
          $parts[1] -ine 'DevWhertzing') {
        throw 'Only the local DevWhertzing named instance is permitted.'
      }
      if ($script:database -cnotmatch '^ATAPUtilities_OwnProfile_[0-9a-f]{32}$') { throw 'Unsafe disposable database name.' }
    }

    function Invoke-OwnProfileFile([string] $Path) {
      Assert-OwnProfileTarget
      if (-not $script:created) { throw 'Database is not owned by this fixture.' }
      Invoke-Sqlcmd -ServerInstance $localInstance -Database $script:database -TrustServerCertificate -QueryTimeout 900 `
        -DisableVariables -InputFile $Path -ErrorAction Stop
    }

    # Runs one batch on the fixture connection. Returns Ok, Sets (DataTables) and the SQL error Number (0 when Ok).
    # Row versions (@pv, @sv, any name ending in 'RowVersion') are sent as varbinary(8), NULL included.
    function Invoke-Fx {
      param([string] $Sql, [hashtable] $Parameters = @{}, $Connection = $script:connection)
      $command = $Connection.CreateCommand()
      $command.CommandText = $Sql
      $command.CommandTimeout = 60
      foreach ($key in $Parameters.Keys) {
        $value = $Parameters[$key]
        if ($value -is [Management.Automation.PSObject]) { $value = $value.PSObject.BaseObject }
        if ($key -in 'pv', 'sv') {
          $parameter = $command.Parameters.Add("@$key", [Data.SqlDbType]::VarBinary, 8)
          # Assigned directly: an expression would unroll byte[] into Object[].
          if ($null -eq $value -or $value -is [DBNull]) { $parameter.Value = [DBNull]::Value } else { $parameter.Value = [byte[]]@($value) }
          continue
        }
        if ($null -eq $value) { $value = [DBNull]::Value }
        $null = $command.Parameters.AddWithValue("@$key", $value)
      }
      $sets = [Data.DataSet]::new()
      try {
        $null = [Microsoft.Data.SqlClient.SqlDataAdapter]::new($command).Fill($sets)
        [pscustomobject]@{ Ok = $true; Sets = $sets.Tables; Number = 0; Message = '' }
      }
      catch {
        $sqlError = $_.Exception
        while ($sqlError -and -not ($sqlError -is [Microsoft.Data.SqlClient.SqlException])) { $sqlError = $sqlError.InnerException }
        if (-not $sqlError) { throw }
        [pscustomobject]@{ Ok = $false; Sets = $null; Number = $sqlError.Number; Message = $sqlError.Message }
      }
    }

    function New-FxConnection {
      $builder = "Server=$localInstance;Database=$($script:database);Integrated Security=true;Encrypt=true;TrustServerCertificate=true"
      $connection = [Microsoft.Data.SqlClient.SqlConnection]::new($builder)
      $connection.Open()
      $connection
    }

    function Get-Version($value) { if ($value -is [DBNull]) { $null } else { , [byte[]]$value } }

    Assert-OwnProfileTarget
    Invoke-Sqlcmd -ServerInstance $localInstance -Database master -TrustServerCertificate -QueryTimeout 120 -ErrorAction Stop `
      -Query "CREATE DATABASE [$($script:database)] COLLATE SQL_Latin1_General_CP1_CI_AS;"
    $script:created = $true

    foreach ($file in Get-ChildItem -LiteralPath $sqlDirectory -Filter 'V*.sql' | Sort-Object Name) { Invoke-OwnProfileFile $file.FullName }

    $script:connection = New-FxConnection
    if (-not (Invoke-Fx "SELECT OBJECT_ID(N'Ace.ReadOwnProfile', N'P') AS Id").Sets[0].Rows[0].Id -is [int]) {
      throw 'The own-profile migration was not found or not applied.'
    }

    # Account 1: the first user, Owner of the organization (V00041).
    $script:u = [guid]::NewGuid(); $script:ph = [guid]::NewGuid(); $script:pe = [guid]::NewGuid()
    $script:org = [guid]::NewGuid(); $mem = [guid]::NewGuid()
    $seed = Invoke-Fx ('EXEC Ace.BootstrapFirstUser @UserId=@u,@AccountPhiloteId=@ph,@PersonId=@pe,' +
      '@PersonDisplayName=N''Fixture Owner'',@OrganizationId=@org,@OrganizationEntityTypeCode=''Organization'',' +
      '@OrganizationDisplayName=N''Fixture Org'',@MembershipId=@mem,@TimeZoneId=N''Mountain Standard Time'',' +
      '@SourceReference=N''B4 fixture''') @{ u = $script:u; ph = $script:ph; pe = $script:pe; org = $script:org; mem = $mem }
    if (-not $seed.Ok) { throw "First-user seed failed: $($seed.Number) $($seed.Message)" }

    # Account 2: a second member of the same organization, written as dbo in the shape BootstrapFirstUser uses. It has
    # no settings, preferences or profile row.
    $script:u2 = [guid]::NewGuid(); $script:ph2 = [guid]::NewGuid(); $script:pe2 = [guid]::NewGuid()
    $seed = Invoke-Fx @'
DECLARE @now datetime2(7) = SYSUTCDATETIME(), @period uniqueidentifier = NEWID(), @state uniqueidentifier = NEWID(),
        @membership uniqueidentifier = NEWID();
BEGIN TRANSACTION;
INSERT INTO ATAPUtilities.Philote (PhiloteId, AdditionalIdsStub) VALUES (@ph2, NULL), (@state, NULL), (@pe2, NULL), (@membership, NULL);
INSERT INTO ATAPUtilities.PhiloteValidityPeriod (PhiloteValidityPeriodId, PhiloteId, PreviousValidToUtc, ValidFromUtc, ValidToUtc)
VALUES (@period, @ph2, NULL, @now, NULL), (NEWID(), @pe2, NULL, @now, NULL), (NEWID(), @membership, NULL, @now, NULL);
INSERT INTO Ace.[User] (UserId, PhiloteId, PersonId, OwnerUserId, OwnerOrganizationId, CreatedByUserId)
VALUES (@u2, @ph2, NULL, @u2, NULL, @u2);
INSERT INTO Ace.OrganizationFactProvenance (OwnerUserId, OwnerOrganizationId, CreatedByUserId, PhiloteId, PrincipalId, SourceReference, OccurredAtUtc, RecordedAtUtc, OriginKind)
VALUES (@u2, NULL, @u2, @state, @ph2, N'B4 fixture', @now, @now, 'Manual'),
       (@u2, NULL, @u2, @pe2, @ph2, N'B4 fixture', @now, @now, 'Manual'),
       (NULL, @org, @u2, @membership, @ph2, N'B4 fixture', @now, @now, 'Manual');
INSERT INTO Ace.UserState (OwnerUserId, OwnerOrganizationId, CreatedByUserId, UserStateId, UserId, AccountPhiloteId,
    PhiloteValidityPeriodId, ValidFromUtc, ValidToUtc, StatusCode)
VALUES (@u2, NULL, @u2, @state, @u2, @ph2, @period, @now, NULL, 'Active');
INSERT INTO Ace.OrganizationEntity (OwnerUserId, OwnerOrganizationId, CreatedByUserId, EntityId, EntityTypeCode)
VALUES (@u2, NULL, @u2, @pe2, 'Person');
INSERT INTO Ace.Person (OwnerUserId, OwnerOrganizationId, CreatedByUserId, PersonId, DisplayName, ClaimStatusCode)
VALUES (@u2, NULL, @u2, @pe2, N'Fixture Member', 'Self');
UPDATE Ace.[User] SET PersonId = @pe2 WHERE UserId = @u2;
INSERT INTO Ace.Membership (OwnerUserId, OwnerOrganizationId, CreatedByUserId, MembershipId, PersonId, OrganizationId, IsPrimary, MembershipKindCode)
VALUES (NULL, @org, @u2, @membership, @pe2, @org, 1, 'Unspecified');
COMMIT TRANSACTION;
'@ @{ u2 = $script:u2; ph2 = $script:ph2; pe2 = $script:pe2; org = $script:org }
    if (-not $seed.Ok) { throw "Second-account seed failed: $($seed.Number) $($seed.Message)" }

    $script:k1 = 'fixture-key-v1'; $script:k2 = 'fixture-key-v2'
    $script:read = 'EXEC Ace.ReadOwnProfile @UserId=@u,@AccountPhiloteId=@ph,@PassphraseV1=@k1,@PassphraseV2=@k2'
    $script:save = 'EXEC Ace.SaveOwnProfile @UserId=@u,@AccountPhiloteId=@ph,@PassphraseV1=@k1,@PassphraseV2=@k2,' +
      '@NewRowKeyVersion=@nv,@Email=@em,@FirstName=@fn,@LastName=@ln,@ExpectedProfileRowVersion=@pv,' +
      '@PreferredTheme=@th,@IsDarkMode=@dm,@Language=@lg,@TimeZoneId=@tz,@ExpectedSettingsRowVersion=@sv'
    $script:directory = 'EXEC Ace.ReadOrganizationUserDirectory @UserId=@u,@AccountPhiloteId=@ph'

    function Get-SaveArguments([hashtable] $Overrides) {
      $arguments = @{ u = $script:u; ph = $script:ph; k1 = $script:k1; k2 = $script:k2; nv = [byte]2
        em = 'fixture@example.test'; fn = 'Ada'; ln = 'Lovelace'; pv = $null
        th = 'Material'; dm = $true; lg = 'en-US'; tz = 'Mountain Standard Time'; sv = $null }
      foreach ($key in $Overrides.Keys) { $arguments[$key] = $Overrides[$key] }
      $arguments
    }

    # B3-VISIBILITY (Bill, 2026-12-13): Owners and Administrators. The tests below follow the live rule; this guard
    # refuses any migration that carries a different one.
    $definition = (Invoke-Fx "SELECT OBJECT_DEFINITION(OBJECT_ID(N'Ace.ReadOrganizationUserDirectory')) AS D").Sets[0].Rows[0].D
    $script:administratorsSeeDirectory = $definition -match "r\.RoleCode IN \('Owner', 'Administrator'\)"
    if (-not $script:administratorsSeeDirectory) { throw 'B3: Ace.ReadOrganizationUserDirectory must admit Owner and Administrator (Bill, 2026-12-13).' }
  }

  AfterAll {
    if ($script:connection) { $script:connection.Dispose() }
    [Microsoft.Data.SqlClient.SqlConnection]::ClearAllPools()
    if ($script:created -and $script:database -cmatch '^ATAPUtilities_OwnProfile_[0-9a-f]{32}$') {
      Invoke-Sqlcmd -ServerInstance $localInstance -Database master -TrustServerCertificate -QueryTimeout 120 -Query (
        "IF DB_ID(N'$($script:database)') IS NOT NULL BEGIN ALTER DATABASE [$($script:database)] SET SINGLE_USER " +
        "WITH ROLLBACK IMMEDIATE; DROP DATABASE [$($script:database)]; END")
    }
  }

  Context 'Profile' {
    It 'refuses a Philote that is not the account''s (61820)' -Skip:(-not $canRun) {
      (Invoke-Fx $script:read @{ u = $script:u; ph = [guid]::NewGuid(); k1 = $script:k1; k2 = $script:k2 }).Number | Should -Be 61820
    }

    It 'reads one row with no profile and the bootstrap settings' -Skip:(-not $canRun) {
      $result = Invoke-Fx $script:read @{ u = $script:u; ph = $script:ph; k1 = $script:k1; k2 = $script:k2 }
      $result.Ok | Should -BeTrue
      $result.Sets[0].Rows.Count | Should -Be 1
      $row = $result.Sets[0].Rows[0]
      $row.FirstName | Should -BeOfType [DBNull]
      $row.ProfileRowVersion | Should -BeOfType [DBNull]
      $row.TimeZoneId | Should -Be 'Mountain Standard Time'
      $script:settingsVersion = Get-Version $row.SettingsRowVersion
      $script:settingsVersion | Should -Not -BeNullOrEmpty
    }

    It 'refuses to create a profile without an email (61824)' -Skip:(-not $canRun) {
      (Invoke-Fx $script:save (Get-SaveArguments @{ em = $null; sv = $script:settingsVersion })).Number | Should -Be 61824
    }

    It 'refuses a stale settings version (61823)' -Skip:(-not $canRun) {
      (Invoke-Fx $script:save (Get-SaveArguments @{ sv = [byte[]](1..8) })).Number | Should -Be 61823
    }

    It 'refuses when the key for the new row''s version is missing (61825)' -Skip:(-not $canRun) {
      (Invoke-Fx $script:save (Get-SaveArguments @{ sv = $script:settingsVersion; k2 = $null })).Number | Should -Be 61825
    }

    It 'creates the profile with key version 2 and returns both row versions' -Skip:(-not $canRun) {
      $result = Invoke-Fx $script:save (Get-SaveArguments @{ sv = $script:settingsVersion })
      $result.Ok | Should -BeTrue -Because $result.Message
      $row = $result.Sets[0].Rows[0]
      $row.Disposition | Should -Be 'Saved'
      $script:profileVersion = Get-Version $row.ProfileRowVersion
      $script:settingsVersion = Get-Version $row.SettingsRowVersion
      $script:profileVersion | Should -Not -BeNullOrEmpty
      $script:settingsVersion | Should -Not -BeNullOrEmpty
    }

    It 'reads it back with the version 2 key, ignoring a wrong version 1 key' -Skip:(-not $canRun) {
      $result = Invoke-Fx $script:read @{ u = $script:u; ph = $script:ph; k1 = 'not-the-v1-key'; k2 = $script:k2 }
      $row = $result.Sets[0].Rows[0]
      $row.FirstName | Should -Be 'Ada'
      $row.LastName | Should -Be 'Lovelace'
      $row.Email | Should -Be 'fixture@example.test'
      $row.EncryptionKeyVersion | Should -Be 2
      $row.Language | Should -Be 'en-US'
      [Convert]::ToBase64String($row.ProfileRowVersion) | Should -Be ([Convert]::ToBase64String($script:profileVersion))
    }

    It 'surfaces the decrypt refusal for a wrong key (61813) and refuses a missing key (61825)' -Skip:(-not $canRun) {
      (Invoke-Fx $script:read @{ u = $script:u; ph = $script:ph; k1 = $script:k1; k2 = 'wrong-key' }).Number | Should -Be 61813
      (Invoke-Fx $script:read @{ u = $script:u; ph = $script:ph; k1 = $script:k1; k2 = $null }).Number | Should -Be 61825
    }

    It 'refuses a save that read no profile row after one was created (61822)' -Skip:(-not $canRun) {
      (Invoke-Fx $script:save (Get-SaveArguments @{ pv = $null; sv = $script:settingsVersion })).Number | Should -Be 61822
    }

    It 'refuses a save that read no settings row while one exists (61823)' -Skip:(-not $canRun) {
      (Invoke-Fx $script:save (Get-SaveArguments @{ pv = $script:profileVersion; sv = $null })).Number | Should -Be 61823
    }

    It 'updates names and settings, keeping the email and the key version' -Skip:(-not $canRun) {
      $result = Invoke-Fx $script:save (Get-SaveArguments @{ fn = 'Grace'; ln = 'Hopper'; em = 'ignored@example.test'
          nv = [byte]1; lg = 'fr-FR'; dm = $false; pv = $script:profileVersion; sv = $script:settingsVersion })
      $result.Ok | Should -BeTrue -Because $result.Message
      $script:profileVersion = Get-Version $result.Sets[0].Rows[0].ProfileRowVersion
      $script:settingsVersion = Get-Version $result.Sets[0].Rows[0].SettingsRowVersion
      $row = (Invoke-Fx $script:read @{ u = $script:u; ph = $script:ph; k1 = $script:k1; k2 = $script:k2 }).Sets[0].Rows[0]
      $row.FirstName | Should -Be 'Grace'
      $row.LastName | Should -Be 'Hopper'
      $row.Email | Should -Be 'fixture@example.test'
      $row.EncryptionKeyVersion | Should -Be 2
      $row.Language | Should -Be 'fr-FR'
      $row.IsDarkMode | Should -BeFalse
    }

    It 'makes the new profile row owned and created by the user' -Skip:(-not $canRun) {
      $row = (Invoke-Fx 'SELECT OwnerUserId, OwnerOrganizationId, CreatedByUserId FROM Ace.UserInformation WHERE UserId=@u' @{ u = $script:u }).Sets[0].Rows[0]
      $row.OwnerUserId | Should -Be $script:u
      $row.CreatedByUserId | Should -Be $script:u
      $row.OwnerOrganizationId | Should -BeOfType [DBNull]
    }

    It 'creates a key version 1 profile and settings row for an account that has neither' -Skip:(-not $canRun) {
      $arguments = Get-SaveArguments @{ u = $script:u2; ph = $script:ph2; nv = [byte]1; fn = 'Mary'; ln = 'Somerville'
        em = 'member@example.test'; k2 = $null }
      $result = Invoke-Fx $script:save $arguments
      $result.Ok | Should -BeTrue -Because $result.Message
      $read = @{ u = $script:u2; ph = $script:ph2; k1 = $script:k1; k2 = $null }
      $row = (Invoke-Fx $script:read $read).Sets[0].Rows[0]
      $row.FirstName | Should -Be 'Mary'
      $row.EncryptionKeyVersion | Should -Be 1
      $row.TimeZoneId | Should -Be 'Mountain Standard Time'
      $read.k1 = 'wrong-v1-key'
      (Invoke-Fx $script:read $read).Number | Should -Be 61813
    }

    It 'serializes concurrent saves: the second, waiting on the first, is refused (61822)' -Skip:(-not $canRun) {
      $first = New-FxConnection
      $second = New-FxConnection
      try {
        $arguments = Get-SaveArguments @{ fn = 'First'; pv = $script:profileVersion; sv = $script:settingsVersion }
        (Invoke-Fx 'BEGIN TRANSACTION' @{} $first).Ok | Should -BeTrue
        $held = Invoke-Fx $script:save $arguments $first
        $held.Ok | Should -BeTrue -Because $held.Message

        # The same expected versions from a second connection must wait on the first's locks.
        $command = $second.CreateCommand()
        $command.CommandText = $script:save
        $command.CommandTimeout = 30
        foreach ($key in $arguments.Keys) {
          $value = $arguments[$key]
          if ($key -in 'pv', 'sv') {
            $parameter = $command.Parameters.Add("@$key", [Data.SqlDbType]::VarBinary, 8); $parameter.Value = [byte[]]@($value); continue
          }
          if ($null -eq $value) { $value = [DBNull]::Value }
          $null = $command.Parameters.AddWithValue("@$key", $value)
        }
        $pending = $command.ExecuteReaderAsync()
        Start-Sleep -Milliseconds 1500
        $pending.IsCompleted | Should -BeFalse -Because 'the second save must block on the first save''s row locks'

        (Invoke-Fx 'COMMIT TRANSACTION' @{} $first).Ok | Should -BeTrue
        $number = 0
        try { $reader = $pending.GetAwaiter().GetResult(); $reader.Dispose() }
        catch {
          $sqlError = $_.Exception
          while ($sqlError -and -not ($sqlError -is [Microsoft.Data.SqlClient.SqlException])) { $sqlError = $sqlError.InnerException }
          $number = $sqlError.Number
        }
        $number | Should -Be 61822
        (Invoke-Fx $script:read @{ u = $script:u; ph = $script:ph; k1 = $script:k1; k2 = $script:k2 }).Sets[0].Rows[0].FirstName |
          Should -Be 'First'
      }
      finally { $first.Dispose(); $second.Dispose() }
    }
  }

  Context 'Preferences' {
    It 'reads the bootstrap row' -Skip:(-not $canRun) {
      $result = Invoke-Fx 'EXEC Ace.ReadOwnPreferences @UserId=@u,@AccountPhiloteId=@ph' @{ u = $script:u; ph = $script:ph }
      $result.Sets[0].Rows.Count | Should -Be 1
      $result.Sets[0].Rows[0].ColorScheme | Should -Be 'default'
    }

    It 'reports Changed then Unchanged, and Created for an account with no row' -Skip:(-not $canRun) {
      $save = 'EXEC Ace.SaveOwnPreferences @UserId=@u,@AccountPhiloteId=@ph,@ColorScheme=@cs'
      (Invoke-Fx $save @{ u = $script:u; ph = $script:ph; cs = 'dark' }).Sets[0].Rows[0].Disposition | Should -Be 'Changed'
      (Invoke-Fx $save @{ u = $script:u; ph = $script:ph; cs = 'dark' }).Sets[0].Rows[0].Disposition | Should -Be 'Unchanged'
      (Invoke-Fx $save @{ u = $script:u2; ph = $script:ph2; cs = 'light' }).Sets[0].Rows[0].Disposition | Should -Be 'Created'
      (Invoke-Fx 'EXEC Ace.ReadOwnPreferences @UserId=@u,@AccountPhiloteId=@ph' @{ u = $script:u; ph = $script:ph }).Sets[0].Rows[0].ColorScheme |
        Should -Be 'dark'
    }

    It 'refuses an empty scheme (61821)' -Skip:(-not $canRun) {
      (Invoke-Fx 'EXEC Ace.SaveOwnPreferences @UserId=@u,@AccountPhiloteId=@ph,@ColorScheme=@cs' @{ u = $script:u; ph = $script:ph; cs = '' }).Number |
        Should -Be 61821
    }
  }

  # R8 (CL-D21-24): one account's UserId with the other account's real Philote is refused by all five procedures.
  # Both accounts have profile, settings and preference rows by now. The saves send the named user's current row
  # versions and new values, so without the owner check they would write.
  Context 'Owner refusal with another account''s real Philote (61820)' {
    BeforeAll {
      if (-not $script:connection) { return }
      function Get-OwnedRows {
        (@('Ace.UserInformation', 'Ace.UserSettings', 'Ace.UserPreferences') | ForEach-Object {
            (Invoke-Fx "SELECT (SELECT * FROM $_ ORDER BY UserId FOR JSON PATH) AS J").Sets[0].Rows[0].J
          }) -join "`n"
      }
      function Get-Pair([string] $User) {
        if ($User -eq 'first') {
          return @{ u = $script:u; ph = $script:ph2; ownPh = $script:ph; k1 = $script:k1; k2 = $script:k2 }
        }
        @{ u = $script:u2; ph = $script:ph; ownPh = $script:ph2; k1 = $script:k1; k2 = $script:k2 }
      }
    }

    It 'ReadOwnProfile refuses the <_> user''s ID with the other''s Philote' -ForEach 'first', 'second' -Skip:(-not $canRun) {
      $pair = Get-Pair $_
      (Invoke-Fx $script:read @{ u = $pair.u; ph = $pair.ph; k1 = $pair.k1; k2 = $pair.k2 }).Number | Should -Be 61820
    }

    It 'SaveOwnProfile refuses the <_> user''s ID with the other''s Philote and writes nothing' -ForEach 'first', 'second' -Skip:(-not $canRun) {
      $pair = Get-Pair $_
      $own = Invoke-Fx $script:read @{ u = $pair.u; ph = $pair.ownPh; k1 = $pair.k1; k2 = $pair.k2 }
      $own.Ok | Should -BeTrue -Because $own.Message
      $profileVersion = Get-Version $own.Sets[0].Rows[0].ProfileRowVersion
      $settingsVersion = Get-Version $own.Sets[0].Rows[0].SettingsRowVersion
      $profileVersion | Should -Not -BeNullOrEmpty
      $settingsVersion | Should -Not -BeNullOrEmpty
      $before = Get-OwnedRows

      $result = Invoke-Fx $script:save (Get-SaveArguments @{ u = $pair.u; ph = $pair.ph; fn = 'Intruder'; ln = 'Intruder'
          pv = $profileVersion; sv = $settingsVersion })

      $result.Number | Should -Be 61820
      Get-OwnedRows | Should -BeExactly $before
    }

    It 'ReadOwnPreferences refuses the <_> user''s ID with the other''s Philote' -ForEach 'first', 'second' -Skip:(-not $canRun) {
      $pair = Get-Pair $_
      (Invoke-Fx 'EXEC Ace.ReadOwnPreferences @UserId=@u,@AccountPhiloteId=@ph' @{ u = $pair.u; ph = $pair.ph }).Number |
        Should -Be 61820
    }

    It 'SaveOwnPreferences refuses the <_> user''s ID with the other''s Philote and writes nothing' -ForEach 'first', 'second' -Skip:(-not $canRun) {
      $pair = Get-Pair $_
      $before = Get-OwnedRows
      $result = Invoke-Fx 'EXEC Ace.SaveOwnPreferences @UserId=@u,@AccountPhiloteId=@ph,@ColorScheme=N''intruder''' @{
        u = $pair.u; ph = $pair.ph }
      $result.Number | Should -Be 61820
      Get-OwnedRows | Should -BeExactly $before
    }

    It 'ReadOrganizationUserDirectory refuses the <_> user''s ID with the other''s Philote' -ForEach 'first', 'second' -Skip:(-not $canRun) {
      $pair = Get-Pair $_
      (Invoke-Fx $script:directory @{ u = $pair.u; ph = $pair.ph }).Number | Should -Be 61820
    }
  }

  Context 'Directory (B3)' {
    It 'shows the Owner both accounts, with a profile flag and no PII columns' -Skip:(-not $canRun) {
      $result = Invoke-Fx $script:directory @{ u = $script:u; ph = $script:ph }
      $result.Ok | Should -BeTrue -Because $result.Message
      $columns = @($result.Sets[0].Columns | ForEach-Object ColumnName)
      @($columns | Where-Object { $_ -match 'FirstName|LastName|Email|Phone|Password|Lookup|Hash' }) | Should -BeNullOrEmpty
      (@($result.Sets[0].Rows | ForEach-Object { "$($_.UserId)" }) | Sort-Object) -join ',' |
        Should -Be ((@("$($script:u)", "$($script:u2)") | Sort-Object) -join ',')
      @($result.Sets[0].Rows | Where-Object { $_.HasProfile -ne $true }).Count | Should -Be 0
    }

    It 'refuses a Philote that is not the account''s (61820)' -Skip:(-not $canRun) {
      (Invoke-Fx $script:directory @{ u = $script:u; ph = [guid]::NewGuid() }).Number | Should -Be 61820
    }

    It 'shows a plain member nothing' -Skip:(-not $canRun) {
      $result = Invoke-Fx $script:directory @{ u = $script:u2; ph = $script:ph2 }
      $result.Ok | Should -BeTrue
      $result.Sets[0].Rows.Count | Should -Be 0
    }

    It 'follows the B3-VISIBILITY rule for an Administrator' -Skip:(-not $canRun) {
      $grant = Invoke-Fx 'EXEC Ace.SetOrganizationRole @OrganizationId=@org,@PersonId=@pe2,@RoleCode=''Administrator'',@IsGranted=1,@ActingUserId=@u' @{
        org = $script:org; pe2 = $script:pe2; u = $script:u }
      $grant.Ok | Should -BeTrue -Because $grant.Message
      $expected = if ($script:administratorsSeeDirectory) { 2 } else { 0 }
      (Invoke-Fx $script:directory @{ u = $script:u2; ph = $script:ph2 }).Sets[0].Rows.Count | Should -Be $expected
    }

    It 'refuses a suspended account everywhere (61820) and shows its status to the Owner' -Skip:(-not $canRun) {
      (Invoke-Fx "UPDATE Ace.UserState SET StatusCode = 'Suspended' WHERE UserId = @u2" @{ u2 = $script:u2 }).Ok | Should -BeTrue
      (Invoke-Fx $script:read @{ u = $script:u2; ph = $script:ph2; k1 = $script:k1; k2 = $null }).Number | Should -Be 61820
      (Invoke-Fx 'EXEC Ace.SaveOwnPreferences @UserId=@u,@AccountPhiloteId=@ph,@ColorScheme=N''x''' @{ u = $script:u2; ph = $script:ph2 }).Number |
        Should -Be 61820
      (Invoke-Fx $script:directory @{ u = $script:u2; ph = $script:ph2 }).Number | Should -Be 61820
      $row = (Invoke-Fx $script:directory @{ u = $script:u; ph = $script:ph }).Sets[0].Rows | Where-Object UserId -eq $script:u2
      $row.AccountStatus | Should -Be 'Suspended'
    }
  }

  Context 'Grants: a database user that is only a member of AceCommander' {
    BeforeAll {
      if (-not $script:connection) { return }
      $null = Invoke-Fx 'CREATE USER [FxCommanderCaller] WITHOUT LOGIN; ALTER ROLE [AceCommander] ADD MEMBER [FxCommanderCaller];'
      function Get-CallerError([string] $Inner, [hashtable] $Parameters) {
        $result = Invoke-Fx ("EXECUTE AS USER = N'FxCommanderCaller'; BEGIN TRY " + $Inner +
          " END TRY BEGIN CATCH DECLARE @n int = ERROR_NUMBER(); REVERT; SELECT @n AS Err; RETURN; END CATCH; REVERT; SELECT 0 AS Err;") $Parameters
        if (-not $result.Ok) { return [pscustomobject]@{ Err = $result.Number; Sets = $null } }
        [pscustomobject]@{ Err = [int]$result.Sets[$result.Sets.Count - 1].Rows[0].Err; Sets = $result.Sets }
      }
    }

    It 'can read its own profile, decrypting through ReadOwnProfile' -Skip:(-not $canRun) {
      $result = Get-CallerError 'EXEC Ace.ReadOwnProfile @UserId=@u,@AccountPhiloteId=@ph,@PassphraseV1=@k1,@PassphraseV2=@k2;' @{
        u = $script:u; ph = $script:ph; k1 = $script:k1; k2 = $script:k2 }
      $result.Err | Should -Be 0
      $result.Sets[0].Rows[0].FirstName | Should -Be 'First'
    }

    It 'can save preferences' -Skip:(-not $canRun) {
      (Get-CallerError 'EXEC Ace.SaveOwnPreferences @UserId=@u,@AccountPhiloteId=@ph,@ColorScheme=N''light'';' @{ u = $script:u; ph = $script:ph }).Err |
        Should -Be 0
    }

    It 'cannot read Ace.User or call the decrypt procedure directly (229)' -Skip:(-not $canRun) {
      (Get-CallerError 'SELECT TOP (1) UserId FROM Ace.[User];' @{}).Err | Should -Be 229
      (Get-CallerError 'EXEC Ace.usp_GetDecryptedUserInformation @u, @k2, 2;' @{ u = $script:u; k2 = $script:k2 }).Err | Should -Be 229
    }
  }

  Context 'Directory after the caller loses the B3 role' {
    It 'is empty, not refused' -Skip:(-not $canRun) {
      $revoke = Invoke-Fx ('INSERT INTO Ace.OrganizationRoleState (OwnerUserId, OwnerOrganizationId, CreatedByUserId, ' +
        'OrganizationRoleStateId, OrganizationId, PersonId, RoleCode, IsGranted, EffectiveFromUtc, RecordedAtUtc) ' +
        "VALUES (NULL, @org, @u, NEWID(), @org, @pe, 'Owner', 0, SYSUTCDATETIME(), SYSUTCDATETIME());") @{
        org = $script:org; u = $script:u; pe = $script:pe }
      $revoke.Ok | Should -BeTrue -Because $revoke.Message
      $result = Invoke-Fx $script:directory @{ u = $script:u; ph = $script:ph }
      $result.Ok | Should -BeTrue
      $result.Sets[0].Rows.Count | Should -Be 0
    }
  }
}
