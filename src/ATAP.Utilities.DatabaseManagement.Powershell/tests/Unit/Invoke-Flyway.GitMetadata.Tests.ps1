#Requires -Modules @{ ModuleName = 'Pester'; ModuleVersion = '6.2.0' }, dbatools, PSFramework

# Git metadata is informational (GITTAG/GITCOMMIT placeholders) and must never fail a Flyway run.
# Regression for V6-040-Rehearsal-EXP-01: a current directory outside any git working tree made
# git print nothing, .Trim() threw on $null, and Invoke-Flyway reported Success=false although
# Flyway validate had succeeded. Native commands are finite doubles; no git, Flyway or SQL runs.
BeforeAll {
  . (Join-Path $PSScriptRoot '../../public/Resolve-DatabaseSqlConnection.ps1')
  . (Join-Path $PSScriptRoot '../../public/Invoke-Flyway.ps1')
  function Get-GitMetadataTestValue {
    param($ParameterName, $OriginalPSBoundParameters, $DottedPath, $Settings,
      $DefaultValue, $ValidValues, [switch]$AllowMissing)
    return $DefaultValue
  }
  Set-Alias -Name Get-PVal -Value Get-GitMetadataTestValue
  function git { }
  function java { 'openjdk version "21.0.1"' }
  function Invoke-GitMetadataTestNative {
    $script:nativeCalls++
    $global:LASTEXITCODE = 0
    'synthetic-flyway-success'
  }
  function Invoke-GitMetadataTestFixture([hashtable]$Extra = @{}) {
    $parameters = @{
      DatabaseName = 'ATAPUtilities'; Environment = 'Experimental'; DatabaseHost = 'fixture'
      IntegratedSecurity = $true; Settings = @{ fixture = $true }; FlywayCommand = 'validate'
      FlywayExecutablePath = 'Invoke-GitMetadataTestNative'
      FlywayBasePath = 'D:/ATAPArtifacts/Sprint0017/GitMetadata/Virtual'
      FlywaySqlMigrationsPath = 'D:/ATAPArtifacts/Sprint0017/GitMetadata/Virtual/sql'
      FlywayDataPath = 'D:/ATAPArtifacts/Sprint0017/GitMetadata/Virtual/data'
      FlywayTomlPath = 'D:/ATAPArtifacts/Sprint0017/GitMetadata/Virtual/flyway.toml'
      Files = @()
    }
    foreach ($key in $Extra.Keys) { $parameters[$key] = $Extra[$key] }
    Invoke-Flyway @parameters -Confirm:$false
  }
}

Describe 'Invoke-Flyway git metadata is never a run error' -Tag 'Unit' {
  BeforeEach {
    $script:nativeCalls = 0
    $script:oldExit = $global:LASTEXITCODE
    $script:oldFlywayEnvironment = @{}
    foreach ($entry in Get-ChildItem Env: | Where-Object Name -Like 'FLYWAY_*') {
      $script:oldFlywayEnvironment[$entry.Name] = $entry.Value
    }
    $script:oldPassphrase = $env:AceCommander_UserPii__PassphraseV1
    $env:AceCommander_UserPii__PassphraseV1 = 'synthetic-nonsecret'
    Mock Write-PSFMessage {}
    Mock java { 'openjdk version "21.0.1"' }
    Mock Resolve-DatabaseSqlConnection {
      [pscustomobject]@{
        Connection = [pscustomobject]@{
          ConnectionString = 'Server=fixture;Database=fixture;Integrated Security=true'
          DataSource = 'fixture'; State = 'Closed'
        }
        IsCallerOwned = $true
      }
    }
    Mock Test-Path { $true }
    Mock Resolve-Path { 'D:/ATAPArtifacts/Sprint0017/GitMetadata/NotARepository' }
    Mock Push-Location {}
    Mock Pop-Location {}
  }
  AfterEach {
    foreach ($entry in Get-ChildItem Env: | Where-Object Name -Like 'FLYWAY_*') {
      [Environment]::SetEnvironmentVariable($entry.Name, $null, 'Process')
    }
    foreach ($name in $script:oldFlywayEnvironment.Keys) {
      [Environment]::SetEnvironmentVariable($name, $script:oldFlywayEnvironment[$name], 'Process')
    }
    $env:AceCommander_UserPii__PassphraseV1 = $script:oldPassphrase
    $global:LASTEXITCODE = $script:oldExit
  }

  It 'InvokeFlyway_CurrentDirectoryNotAGitWorkingTree_SucceedsWithMarkerValues' {
    # git prints nothing to stdout outside a working tree.
    Mock git { $global:LASTEXITCODE = 128 }
    $result = Invoke-GitMetadataTestFixture
    $result.Success | Should -BeTrue
    $result.Errors | Should -BeNullOrEmpty
    $result.GitTag | Should -BeExactly '(untagged)'
    $result.GitCommit | Should -BeExactly '(no-commit)'
    $script:nativeCalls | Should -Be 1
  }

  It 'InvokeFlyway_GitThrows_SucceedsWithMarkerValues' {
    Mock git { throw 'fatal: not a git repository' }
    $result = Invoke-GitMetadataTestFixture
    $result.Success | Should -BeTrue
    $result.GitTag | Should -BeExactly '(untagged)'
    $result.GitCommit | Should -BeExactly '(no-commit)'
  }

  It 'InvokeFlyway_CurrentDirectoryUnresolvable_SucceedsWithUnknownValues' {
    Mock git { 'never-used' }
    Mock Resolve-Path { throw 'current directory was removed' }
    $result = Invoke-GitMetadataTestFixture
    $result.Success | Should -BeTrue
    $result.Errors | Should -BeNullOrEmpty
    $result.GitTag | Should -BeExactly '(unknown)'
    $result.GitCommit | Should -BeExactly '(unknown)'
  }

  It 'InvokeFlyway_GitWorkingTree_UsesTrimmedFirstLine' {
    Mock git {
      if ($args -contains 'describe') { "  v0.1.40  `n" } else { " df269d9`n", 'extra-line' }
    }
    $result = Invoke-GitMetadataTestFixture
    $result.Success | Should -BeTrue
    $result.GitTag | Should -BeExactly 'v0.1.40'
    $result.GitCommit | Should -BeExactly 'df269d9'
  }

  It 'InvokeFlyway_ExplicitTagAndCommit_DoesNotCallGit' {
    Mock git { throw 'git must not run' }
    $result = Invoke-GitMetadataTestFixture @{ GitTag = 'explicit-tag'; GitCommit = 'explicit-commit' }
    $result.Success | Should -BeTrue
    $result.GitTag | Should -BeExactly 'explicit-tag'
    $result.GitCommit | Should -BeExactly 'explicit-commit'
    Should -Invoke git -Times 0 -Exactly -Scope It
  }
}
