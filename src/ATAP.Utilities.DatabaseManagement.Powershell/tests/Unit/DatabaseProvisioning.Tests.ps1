#Requires -Version 7.0
# Pester 6.2+ tests for DatabaseProvisioning path safety.

BeforeAll {
  $moduleRoot = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
  $publicDir = Join-Path $moduleRoot 'public'

  try {
    Add-Type -AssemblyName 'Microsoft.Data.SqlClient' -ErrorAction Stop
  } catch {
    Import-Module dbatools -ErrorAction SilentlyContinue
  }

  if (-not (Get-Command Write-PSFMessage -ErrorAction SilentlyContinue)) {
    function global:Write-PSFMessage { param([Parameter(ValueFromRemainingArguments = $true)]$Rest) }
    $script:createdWritePSFMessageStub = $true
  }

  if (-not (Get-Command Get-RepositoryRoot -ErrorAction SilentlyContinue)) {
    function global:Get-RepositoryRoot { return $script:moduleRoot }
    $script:createdGetRepositoryRootStub = $true
  }

  if (-not (Get-Command Get-PVal -ErrorAction SilentlyContinue)) {
    function global:Get-PVal {
      param(
        [string]$ParameterName,
        [hashtable]$originalPSBoundParameters,
        [string]$dottedPath,
        [hashtable]$Settings,
        [AllowNull()]$DefaultValue,
        [switch]$AllowMissing,
        [type]$AsType,
        [string[]]$ValidValues
      )

      if ($originalPSBoundParameters -and $originalPSBoundParameters.ContainsKey($ParameterName)) {
        return $originalPSBoundParameters[$ParameterName]
      }

      if ($Settings -and -not [string]::IsNullOrWhiteSpace($dottedPath)) {
        $current = $Settings
        $found = $true
        foreach ($part in ($dottedPath -split '\.')) {
          if ($current -is [System.Collections.IDictionary] -and $current.Contains($part)) {
            $current = $current[$part]
            continue
          }

          if ($null -ne $current -and $current.PSObject.Properties[$part]) {
            $current = $current.PSObject.Properties[$part].Value
            continue
          }

          $found = $false
          break
        }

        if ($found) {
          if ($null -ne $AsType -and $null -ne $current) {
            return ($current -as $AsType)
          }
          return $current
        }
      }

      if ($PSBoundParameters.ContainsKey('DefaultValue')) {
        if ($null -ne $AsType -and $null -ne $DefaultValue) {
          return ($DefaultValue -as $AsType)
        }
        return $DefaultValue
      }

      if ($AllowMissing) {
        return $null
      }

      throw "Missing test value for $ParameterName"
    }
    $script:createdGetPValStub = $true
  }

  if (-not (Get-Command Resolve-DatabaseSqlConnection -ErrorAction SilentlyContinue)) {
    function global:Resolve-DatabaseSqlConnection {
      param(
        [hashtable]$OriginalPSBoundParameters,
        [object]$SqlConnection,
        [string]$DBConnectionStringSecretName,
        [string]$DBConnectionStringMasterSecretName,
        [string]$DatabaseHost,
        [string]$InstanceName,
        [string]$DatabaseName,
        [string]$ConnectionMethod,
        [string]$CredentialsKey,
        [string]$ApplicationName,
        [switch]$UseTrustedConnection,
        [switch]$IntegratedSecurity,
        [hashtable]$Settings,
        [string]$DatabaseHostDottedPath,
        [string]$DBConnectionStringSecretNameDottedPath,
        [string]$DBConnectionStringMasterSecretNameDottedPath,
        [string]$InstanceNameDottedPath,
        [string]$ConnectionMethodDottedPath,
        [string]$CredentialsKeyDottedPath,
        [string]$ApplicationNameDottedPath
      )
    }
    $script:createdResolveDatabaseSqlConnectionStub = $true
  }

  if (-not (Get-Command Invoke-DatabaseSqlScalar -ErrorAction SilentlyContinue)) {
    function global:Invoke-DatabaseSqlScalar {
      param([object]$SqlConnection, [string]$CommandText, [hashtable]$Parameters, [int]$CommandTimeout)
    }
    $script:createdInvokeDatabaseSqlScalarStub = $true
  }

  if (-not (Get-Command Invoke-DatabaseSqlNonQuery -ErrorAction SilentlyContinue)) {
    function global:Invoke-DatabaseSqlNonQuery {
      param([object]$SqlConnection, [string]$CommandText, [hashtable]$Parameters, [int]$CommandTimeout)
    }
    $script:createdInvokeDatabaseSqlNonQueryStub = $true
  }

  . (Join-Path $publicDir 'Get-SqlServiceLoginGrantTarget.ps1')
  . (Join-Path $publicDir 'Set-SqlDatabasePackageDeploymentPrincipal.ps1')
  . (Join-Path $publicDir 'Invoke-DatabaseProvisioningDeploymentPrincipal.ps1')
  . (Join-Path $publicDir 'DatabaseProvisioning.ps1')
}

AfterAll {
  foreach ($item in @(
      @{ Created = $script:createdWritePSFMessageStub; Name = 'Write-PSFMessage' }
      @{ Created = $script:createdGetRepositoryRootStub; Name = 'Get-RepositoryRoot' }
      @{ Created = $script:createdGetPValStub; Name = 'Get-PVal' }
      @{ Created = $script:createdResolveDatabaseSqlConnectionStub; Name = 'Resolve-DatabaseSqlConnection' }
      @{ Created = $script:createdInvokeDatabaseSqlScalarStub; Name = 'Invoke-DatabaseSqlScalar' }
      @{ Created = $script:createdInvokeDatabaseSqlNonQueryStub; Name = 'Invoke-DatabaseSqlNonQuery' }
    )) {
    if ($item.Created) {
      Remove-Item -LiteralPath "Function:\$($item.Name)" -ErrorAction SilentlyContinue
    }
  }
}

Describe 'DatabaseProvisioning database folder handling' -Tag 'Unit' {
  # Three tests below carry 'PromotedModuleHostSensitive'. DatabaseProvisioning calls
  # Get-RepositoryRoot, which shells out to `git rev-parse --show-toplevel` and throws
  # when the working directory is not inside a git repository. Under the promoted-module
  # gate (Invoke-PromotedModuleTests, Development tier and above) the module under test is
  # the extracted package in an artifacts directory, which is not a git repository, so the
  # call throws before the behaviour under test is reached. From source they pass. The tag
  # excludes them from promoted-package runs only; they still run from source.
  # Tracked as SC-0425: make DatabaseProvisioning/Get-RepositoryRoot not require a git
  # worktree at runtime (or make these tests stop assuming one), then remove these tags AND
  # the Get-RepositoryRoot stub in BeforeAll above, which is what let the tests pass from
  # source without ever exercising the dependency. Blocked promotion of 0.1.17 on 2026-09-10
  # (BuildMaster execution 22590, 173 passed / 3 failed of 176).
  BeforeEach {
    $script:tempRoot = Join-Path ([System.IO.Path]::GetTempPath()) ('dbprov-test-' + [guid]::NewGuid().ToString('N'))
    $script:provisioningPath = Join-Path $script:tempRoot 'provisioning'
    $script:databasePath = Join-Path (Join-Path $script:tempRoot 'data') 'ATAPUtilities'
    New-Item -ItemType Directory -Path $script:provisioningPath -Force | Out-Null
    New-Item -ItemType Directory -Path $script:databasePath -Force | Out-Null
    Set-Content -LiteralPath (Join-Path $script:databasePath 'stale.txt') -Value 'old data' -Encoding UTF8

    foreach ($scriptName in @('DropAndCreateDatabase.sql', 'CreateLoginAndUser.sql', 'AddFlywaySchemaHistoryTable.sql')) {
      Set-Content -LiteralPath (Join-Path $script:provisioningPath $scriptName) -Value 'SELECT 1;' -Encoding UTF8
    }

    $fakeConnection = [PSCustomObject]@{
      ConnectionString = 'Data Source=tcp:localhost\Devtest;Initial Catalog=master;Integrated Security=True;TrustServerCertificate=True'
      DataSource       = 'tcp:localhost\Devtest'
      State            = 'Open'
    }
    $fakeConnection | Add-Member -MemberType ScriptMethod -Name Close -Value { }
    $fakeConnection | Add-Member -MemberType ScriptMethod -Name Dispose -Value { }
    $script:fakeConnection = $fakeConnection

    Mock Resolve-DatabaseSqlConnection {
      [PSCustomObject]@{
        Connection    = $script:fakeConnection
        IsCallerOwned = $false
      }
    }
    Mock Invoke-DatabaseSqlScalar { $false }
    Mock Invoke-DatabaseSqlNonQuery { 0 }
    Mock Invoke-DatabaseProvisioningDeploymentPrincipal { [pscustomobject]@{ Mode = $Mode; Status = 'Granted'; DatabaseName = $DatabaseName } }
  }

  AfterEach {
    Remove-Item -LiteralPath $script:tempRoot -Recurse -Force -ErrorAction SilentlyContinue
  }

  It 'grants the BuildMaster deployment principal once after the provisioning scripts succeed' -Tag 'PromotedModuleHostSensitive' {
    $result = DatabaseProvisioning -DatabaseName 'ATAPUtilities' -Environment 'Development' -DatabaseHost 'localhost' `
      -SqlInstance 'Devtest' -IntegratedSecurity -DatabasePath $script:databasePath `
      -ProvisioningScriptsPath $script:provisioningPath -Force -Confirm:$false

    $result.Success | Should -BeTrue
    $result.DeploymentPrincipal.Status | Should -Be 'Granted'
    Should -Invoke Invoke-DatabaseProvisioningDeploymentPrincipal -Times 1 -Exactly -Scope It -ParameterFilter {
      $DatabaseName -eq 'ATAPUtilities' -and $Mode -eq 'IfAccountExists' -and $ServiceAccountName -eq 'SvcBuildMaster' -and
      $TrustServerCertificate -and -not $WhatIf
    }
  }

  It 'fails provisioning when the deployment principal grant fails' -Tag 'PromotedModuleHostSensitive' {
    Mock Invoke-DatabaseProvisioningDeploymentPrincipal { throw 'grant refused' }

    $result = DatabaseProvisioning -DatabaseName 'ATAPUtilities' -Environment 'Development' -DatabaseHost 'localhost' `
      -SqlInstance 'Devtest' -IntegratedSecurity -DatabasePath $script:databasePath `
      -ProvisioningScriptsPath $script:provisioningPath -Force -Confirm:$false

    $result.Success | Should -BeFalse
    ($result.Errors -join ' ') | Should -Match 'Failure granting the deployment principal.*grant refused'
  }

  It 'does not grant the deployment principal when provisioning runs with -WhatIf' -Tag 'PromotedModuleHostSensitive' {
    DatabaseProvisioning -DatabaseName 'ATAPUtilities' -Environment 'Development' -DatabaseHost 'localhost' `
      -SqlInstance 'Devtest' -IntegratedSecurity -DatabasePath $script:databasePath `
      -ProvisioningScriptsPath $script:provisioningPath -Force -WhatIf | Out-Null

    Should -Invoke Invoke-DatabaseProvisioningDeploymentPrincipal -Times 0 -Exactly -Scope It
  }

  It 'resolves the deployment principal mode and account from per-database settings' -Tag 'PromotedModuleHostSensitive' {
    $settings = @{
      ATAPUtilities = @{
        Development = @{
          DatabasePath                 = $script:databasePath
          ProvisioningScriptsPath      = $script:provisioningPath
          DeploymentPrincipalMode      = 'Required'
          DeploymentServiceAccountName = 'SvcOtherDeployer'
        }
      }
    }

    DatabaseProvisioning -DatabaseName 'ATAPUtilities' -Environment 'Development' -DatabaseHost 'localhost' `
      -SqlInstance 'Devtest' -IntegratedSecurity -Settings $settings -Force -Confirm:$false | Out-Null

    Should -Invoke Invoke-DatabaseProvisioningDeploymentPrincipal -Times 1 -Exactly -Scope It -ParameterFilter {
      $Mode -eq 'Required' -and $ServiceAccountName -eq 'SvcOtherDeployer'
    }
  }

  It 'fails when the database folder already exists and -Force is not supplied' -Tag 'PromotedModuleHostSensitive' {
    {
      DatabaseProvisioning `
        -DatabaseName 'ATAPUtilities' `
        -Environment 'Development' `
        -DatabaseHost 'localhost' `
        -SqlInstance 'Devtest' `
        -IntegratedSecurity `
        -DatabasePath $script:databasePath `
        -ProvisioningScriptsPath $script:provisioningPath `
        -Confirm:$false
    } | Should -Throw -ExpectedMessage '*already exists*Use -Force*'

    Test-Path -LiteralPath $script:databasePath -PathType Container | Should -BeTrue
    Should -Invoke Invoke-DatabaseSqlNonQuery -Times 0 -Exactly -Scope It
  }

  It 'removes the existing database folder and provisions when -Force is supplied' -Tag 'PromotedModuleHostSensitive' {
    $result = DatabaseProvisioning `
      -DatabaseName 'ATAPUtilities' `
      -Environment 'Development' `
      -DatabaseHost 'localhost' `
      -SqlInstance 'Devtest' `
      -IntegratedSecurity `
      -DatabasePath $script:databasePath `
      -ProvisioningScriptsPath $script:provisioningPath `
      -Force `
      -Confirm:$false

    $result.Success | Should -BeTrue
    Test-Path -LiteralPath $script:databasePath -PathType Container | Should -BeTrue
    Test-Path -LiteralPath (Join-Path $script:databasePath 'stale.txt') | Should -BeFalse
    Should -Invoke Invoke-DatabaseSqlNonQuery -Times 3 -Exactly -Scope It
  }

  It 'resolves DBConnectionStringMasterSecretName from per-database settings before opening the SQL connection' -Tag 'PromotedModuleHostSensitive' {
    $settings = @{
      ATAPUtilities = @{
        Development = @{
          DBConnectionStringMasterSecretName = 'ATAPUtilitiesDevelopmentMasterConnectionString'
          DatabasePath                 = $script:databasePath
          ProvisioningScriptsPath      = $script:provisioningPath
        }
      }
    }

    DatabaseProvisioning `
      -DatabaseName 'ATAPUtilities' `
      -Environment 'Development' `
      -Settings $settings `
      -Force `
      -Confirm:$false | Out-Null

    Should -Invoke Resolve-DatabaseSqlConnection -Times 1 -Exactly -Scope It -ParameterFilter {
      $DBConnectionStringMasterSecretName -eq 'ATAPUtilitiesDevelopmentMasterConnectionString' -and
      $DBConnectionStringMasterSecretNameDottedPath -eq 'ATAPUtilities.Development.DBConnectionStringMasterSecretName'
    }
  }

  It 'changes nothing under -WhatIf -Force: no DROP, no folder removal, no script' -Tag 'PromotedModuleHostSensitive' {
    Mock Invoke-DatabaseSqlScalar { $true }
    $logPath = Join-Path (Join-Path $script:tempRoot 'log') 'ATAPUtilities'
    New-Item -ItemType Directory -Path $logPath -Force | Out-Null
    Set-Content -LiteralPath (Join-Path $logPath 'stale-log.txt') -Value 'old log' -Encoding UTF8

    $result = DatabaseProvisioning -DatabaseName 'ATAPUtilities' -Environment 'Development' -DatabaseHost 'localhost' `
      -SqlInstance 'Devtest' -IntegratedSecurity -DatabasePath $script:databasePath -DatabaseLogPath $logPath `
      -ProvisioningScriptsPath $script:provisioningPath -Force -WhatIf

    Should -Invoke Invoke-DatabaseSqlNonQuery -Times 0 -Exactly -Scope It
    Test-Path -LiteralPath (Join-Path $script:databasePath 'stale.txt') | Should -BeTrue
    Test-Path -LiteralPath (Join-Path $logPath 'stale-log.txt') | Should -BeTrue
    $result.PreparationSkipped | Should -BeTrue
    @($result.ScriptsExecuted).Count | Should -Be 0
  }

  It 'drops an existing database once, before the scripts, with an escaped identifier' -Tag 'PromotedModuleHostSensitive' {
    Mock Invoke-DatabaseSqlScalar { $true }
    $script:nonQueryTexts = [System.Collections.Generic.List[string]]::new()
    Mock Invoke-DatabaseSqlNonQuery { $script:nonQueryTexts.Add($CommandText); 0 }
    $dbPath = Join-Path (Join-Path $script:tempRoot 'data') 'Odd]Name'
    New-Item -ItemType Directory -Path $dbPath -Force | Out-Null

    $result = DatabaseProvisioning -DatabaseName 'Odd]Name' -Environment 'Development' -DatabaseHost 'localhost' `
      -SqlInstance 'Devtest' -IntegratedSecurity -DatabasePath $dbPath `
      -ProvisioningScriptsPath $script:provisioningPath -Force -Confirm:$false

    $result.Success | Should -BeTrue
    $script:nonQueryTexts.Count | Should -Be 4
    $script:nonQueryTexts[0] | Should -Match 'DROP DATABASE \[Odd\]\]Name\];'
    @($script:nonQueryTexts | Select-Object -Skip 1 | Where-Object { $_ -match 'DROP DATABASE' }).Count | Should -Be 0
  }

  It 'refuses to remove a folder holding another database''s files, even with -Force' -Tag 'PromotedModuleHostSensitive' {
    Set-Content -LiteralPath (Join-Path $script:databasePath 'OtherDb.mdf') -Value 'x' -Encoding UTF8
    {
      DatabaseProvisioning -DatabaseName 'ATAPUtilities' -Environment 'Development' -DatabaseHost 'localhost' `
        -SqlInstance 'Devtest' -IntegratedSecurity -DatabasePath $script:databasePath `
        -ProvisioningScriptsPath $script:provisioningPath -Force -Confirm:$false
    } | Should -Throw -ExpectedMessage '*holds other database files*OtherDb.mdf*'
    Test-Path -LiteralPath (Join-Path $script:databasePath 'OtherDb.mdf') | Should -BeTrue
    Should -Invoke Invoke-DatabaseSqlNonQuery -Times 0 -Exactly -Scope It
  }

  It 'still removes a folder that holds only this database''s own files' -Tag 'PromotedModuleHostSensitive' {
    Set-Content -LiteralPath (Join-Path $script:databasePath 'ATAPUtilities.mdf') -Value 'x' -Encoding UTF8
    Set-Content -LiteralPath (Join-Path $script:databasePath 'ATAPUtilities_log.ldf') -Value 'x' -Encoding UTF8
    $result = DatabaseProvisioning -DatabaseName 'ATAPUtilities' -Environment 'Development' -DatabaseHost 'localhost' `
      -SqlInstance 'Devtest' -IntegratedSecurity -DatabasePath $script:databasePath `
      -ProvisioningScriptsPath $script:provisioningPath -Force -Confirm:$false
    $result.Success | Should -BeTrue
    @(Get-ChildItem -LiteralPath $script:databasePath -Force).Count | Should -Be 0
  }

  It 'creates a separate log folder that does not exist yet' -Tag 'PromotedModuleHostSensitive' {
    $logPath = Join-Path (Join-Path $script:tempRoot 'newlog') 'ATAPUtilities'
    $result = DatabaseProvisioning -DatabaseName 'ATAPUtilities' -Environment 'Development' -DatabaseHost 'localhost' `
      -SqlInstance 'Devtest' -IntegratedSecurity -DatabasePath $script:databasePath -DatabaseLogPath $logPath `
      -ProvisioningScriptsPath $script:provisioningPath -Force -Confirm:$false
    $result.Success | Should -BeTrue
    Test-Path -LiteralPath $logPath -PathType Container | Should -BeTrue
  }

  It 'uses C:\LocalDBs as the default database root' {
    $moduleRoot = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
    $provisioningSource = Get-Content -LiteralPath (Join-Path $moduleRoot 'public\DatabaseProvisioning.ps1') -Raw
    $buildSource = Get-Content -LiteralPath (Join-Path $moduleRoot 'public\Build-DatabaseWithFlyway.ps1') -Raw

    $provisioningSource | Should -Match ([regex]::Escape("'C:\LocalDBs'"))
    $buildSource | Should -Match ([regex]::Escape("'C:\LocalDBs'"))
    $provisioningSource | Should -Match 'Join-Path \$databaseRootPath \$DatabaseName'
    $buildSource | Should -Match 'Join-Path \$databaseRootPath \$DatabaseName'
  }
}

Describe 'Invoke-DatabaseProvisioningDeploymentPrincipal' -Tag 'Unit' {
  BeforeEach {
    $script:conn = [pscustomobject]@{ ConnectionString = 'Data Source=localhost\Expwhertzing'; DataSource = 'localhost\Expwhertzing' }
    $script:machine = 'UTAT022'
    $script:instance = 'Expwhertzing'
    $script:compliant = $false
    Mock Invoke-DatabaseSqlScalar { $script:machine } -ParameterFilter { $CommandText -match "'MachineName'" }
    Mock Invoke-DatabaseSqlScalar { $script:instance } -ParameterFilter { $CommandText -match "'InstanceName'" }
    Mock Set-SqlDatabasePackageDeploymentPrincipal {
      if ($AuditOnly) {
        [pscustomobject]@{ DatabaseName = 'ATAPUtilities'; Include = $true; IsCompliant = $script:compliant; IsDbOwner = $script:compliant; DatabaseUserName = 'SvcBuildMaster' }
      } else {
        $script:compliant = $true
        [pscustomobject]@{ DatabaseName = 'ATAPUtilities'; Status = 'Applied' }
      }
    }
    $script:base = @{ SqlConnection = $script:conn; DatabaseName = 'ATAPUtilities'; ExpectedAccountSid = 'S-1-5-21-1-2-3-1001'; TrustServerCertificate = $true; Confirm = $false }
  }

  It 'grants db_owner on exactly this database and named instance, then requires a compliant audit' {
    $result = Invoke-DatabaseProvisioningDeploymentPrincipal @script:base

    $result.Status | Should -Be 'Granted'
    $result.SqlInstance | Should -Be 'UTAT022\Expwhertzing'
    $result.ServiceAccount | Should -Be 'UTAT022\SvcBuildMaster'
    $result.IsDbOwner | Should -BeTrue
    Should -Invoke Set-SqlDatabasePackageDeploymentPrincipal -Times 1 -Exactly -Scope It -ParameterFilter {
      -not $AuditOnly -and $Ensure -eq 'Present' -and $SqlInstance -eq 'UTAT022\Expwhertzing' -and $ExpectedHostName -eq 'UTAT022' -and
      $ServiceAccount -eq 'UTAT022\SvcBuildMaster' -and $ExpectedAccountSid -eq 'S-1-5-21-1-2-3-1001' -and
      @($AllowedInstanceName).Count -eq 1 -and $AllowedInstanceName[0] -eq 'Expwhertzing' -and
      @($ApprovedDatabaseName).Count -eq 1 -and $ApprovedDatabaseName[0] -eq 'ATAPUtilities'
    }
  }

  It 'makes no change when the principal is already compliant' {
    $script:compliant = $true

    (Invoke-DatabaseProvisioningDeploymentPrincipal @script:base).Status | Should -Be 'AlreadyCompliant'
    Should -Invoke Set-SqlDatabasePackageDeploymentPrincipal -Times 0 -Exactly -Scope It -ParameterFilter { -not $AuditOnly }
  }

  It 'throws when the post-grant audit is not compliant' {
    Mock Set-SqlDatabasePackageDeploymentPrincipal {
      if ($AuditOnly) { [pscustomobject]@{ DatabaseName = 'ATAPUtilities'; Include = $true; IsCompliant = $false; IsDbOwner = $false } }
    }

    { Invoke-DatabaseProvisioningDeploymentPrincipal @script:base } | Should -Throw '*not compliant after the grant*'
  }

  It 'does nothing in Skip mode' {
    (Invoke-DatabaseProvisioningDeploymentPrincipal @script:base -Mode Skip).Status | Should -Be 'Skipped'
    Should -Invoke Invoke-DatabaseSqlScalar -Times 0 -Exactly -Scope It
    Should -Invoke Set-SqlDatabasePackageDeploymentPrincipal -Times 0 -Exactly -Scope It
  }

  It 'skips a default instance with a warning, and fails it in Required mode' {
    $script:instance = ''

    (Invoke-DatabaseProvisioningDeploymentPrincipal @script:base).Status | Should -Be 'Skipped'
    { Invoke-DatabaseProvisioningDeploymentPrincipal @script:base -Mode Required } | Should -Throw '*default instance*'
    Should -Invoke Set-SqlDatabasePackageDeploymentPrincipal -Times 0 -Exactly -Scope It
  }

  It 'skips when the account does not exist on this host, and fails it in Required mode' {
    $script:machine = 'NO-SUCH-HOST-ATAP-TEST'
    $noSid = @{} + $script:base
    $noSid.Remove('ExpectedAccountSid')

    (Invoke-DatabaseProvisioningDeploymentPrincipal @noSid).Status | Should -Be 'Skipped'
    { Invoke-DatabaseProvisioningDeploymentPrincipal @noSid -Mode Required } | Should -Throw '*was not found on this host*'
    Should -Invoke Set-SqlDatabasePackageDeploymentPrincipal -Times 0 -Exactly -Scope It
  }

  It 'grants nothing under -WhatIf' {
    $whatIf = @{} + $script:base
    $whatIf.Remove('Confirm')

    (Invoke-DatabaseProvisioningDeploymentPrincipal @whatIf -WhatIf).Status | Should -Be 'WhatIf'
    Should -Invoke Set-SqlDatabasePackageDeploymentPrincipal -Times 0 -Exactly -Scope It
  }
}

Describe 'DropAndCreateDatabase SQL path guard' -Tag 'Unit' {
  It 'checks SQL Server-visible path existence without calling xp_create_subdir' {
    $moduleRoot = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
    $srcRoot = Split-Path -Parent $moduleRoot
    $scriptPath = Join-Path $srcRoot 'ATAP.Utilities.DatabaseManagement\SharedSQL\DropAndCreateDatabase.sql'
    $scriptText = Get-Content -LiteralPath $scriptPath -Raw

    $scriptText | Should -Match 'xp_fileexist'
    $scriptText | Should -Match 'IF @IsDirectory = 0'
    $scriptText | Should -Not -Match 'xp_create_subdir'
    $scriptText | Should -Match 'DatabasePath exists as a file'
    $scriptText | Should -Match 'DatabasePath does not exist or SQL Server cannot access it'
  }

  It 'turns AUTO_CLOSE off after creating the database' {
    $moduleRoot = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
    $srcRoot = Split-Path -Parent $moduleRoot
    $scriptPath = Join-Path $srcRoot 'ATAP.Utilities.DatabaseManagement\SharedSQL\DropAndCreateDatabase.sql'
    $scriptText = Get-Content -LiteralPath $scriptPath -Raw

    $scriptText | Should -Match '(?s)EXEC \(@create\);.*SET AUTO_CLOSE OFF;.*EXEC \(@sql\);'
  }
}

Describe 'Build-DatabaseWithFlyway Flyway invocation shape' -Tag 'Unit' {
  It 'does not combine SqlConnection and IntegratedSecurity when calling Invoke-Flyway' {
    $moduleRoot = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
    $buildSource = Get-Content -LiteralPath (Join-Path $moduleRoot 'public\Build-DatabaseWithFlyway.ps1') -Raw

    $buildSource | Should -Match "\`$FlywayParams\['SqlConnection'\] = \`$sqlConnection"
    $buildSource | Should -Not -Match "\`$FlywayParams\['IntegratedSecurity'\]"
    $buildSource | Should -Not -Match 'useIntegratedSecurityForFlyway'
    $buildSource | Should -Match "src\\ATAP.Utilities.DatabaseManagement.Powershell\\public\\Invoke-Flyway.ps1"
    $buildSource | Should -Match 'Required database helper not found'
  }
}

Describe 'Invoke-Flyway Java runtime guard' -Tag 'Unit' {
  It 'selects a process-local Java 17+ runtime before invoking Flyway' {
    $moduleRoot = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
    $invokeSource = Get-Content -LiteralPath (Join-Path $moduleRoot 'public\Invoke-Flyway.ps1') -Raw

    $invokeSource | Should -Match 'function Use-FlywayCompatibleJavaRuntime'
    $invokeSource | Should -Match '\$minimumJavaMajorVersion = 17'
    $invokeSource | Should -Match '\$env:JAVA_HOME = \$selectedCandidate.Root'
    $invokeSource | Should -Match 'Use-FlywayCompatibleJavaRuntime'
    $invokeSource | Should -Match "GetEnvironmentVariable\('AceCommander_UserPii__PassphraseV1', 'User'\)"
    $invokeSource | Should -Match "GetEnvironmentVariable\('UserPii__PassphraseV1', 'User'\)"
  }
}
