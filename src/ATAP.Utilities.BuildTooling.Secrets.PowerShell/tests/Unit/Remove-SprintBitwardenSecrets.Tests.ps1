BeforeAll {
  if (-not (Get-Command Write-PSFMessage -ErrorAction SilentlyContinue)) {
    function global:Write-PSFMessage { param([Parameter(ValueFromRemainingArguments = $true)]$Rest) }
  }

  # Mock the Bitwarden Secrets Manager CLI (SC-0175: sprint automation uses
  # bws + machine access token; never bw/BW_SESSION).
  function global:bws {
    param([Parameter(ValueFromRemainingArguments = $true)][string[]]$Arguments)

    [void]$script:bwsCalls.Add(($Arguments -join ' '))
    $global:LASTEXITCODE = 0

    if ($Arguments.Count -ge 2 -and $Arguments[0] -eq 'secret' -and $Arguments[1] -eq 'list') {
      if ($script:bwsListShouldFail) {
        $global:LASTEXITCODE = 1
        return 'Error: bws secret list failed'
      }
      return $script:bwsSecretInventory | ConvertTo-Json -Compress -AsArray
    }

    return ''
  }

  $script:bwsAccessTokenPurposes = [System.Collections.ArrayList]::new()
  function global:Get-BWSAccessToken {
    param(
      [Parameter()]
      [ValidateSet('ReadOnly', 'ReadWrite')]
      [string]$TokenPurpose = 'ReadOnly'
    )
    [void]$script:bwsAccessTokenPurposes.Add($TokenPurpose)
    $secureToken = ConvertTo-SecureString -String 'dpapi.remove-secret-writer-token' -AsPlainText -Force
    [System.Management.Automation.PSCredential]::new('BWS_ACCESS_TOKEN', $secureToken)
  }

  . "$PSScriptRoot\..\..\public\Get-DbConnectionStringSecretDescriptor.ps1"
  . "$PSScriptRoot\..\..\public\Remove-SprintBitwardenSecrets.ps1"
}

Describe 'Remove-SprintBitwardenSecrets [public]' {
  BeforeEach {
    $script:bwsCalls = [System.Collections.ArrayList]::new()
    $script:bwsListShouldFail = $false
    $script:bwsSecretInventory = @(
      [PSCustomObject]@{ id = 'id-dev'; key = 'dbConnectionString.master.localhost.Dev.tester' }
      [PSCustomObject]@{ id = 'id-exp'; key = 'dbConnectionString.master.localhost.Exp.tester' }
      [PSCustomObject]@{ id = 'id-other'; key = 'BuildMaster.Admin.API.Key' }
    )
    # Acceptance (Task 8.10): sprint automation must run without BW_SESSION.
    $script:oldBwSession = $env:BW_SESSION
    Remove-Item Env:BW_SESSION -ErrorAction SilentlyContinue
    $script:oldBwsToken = $env:BWS_ACCESS_TOKEN
    $env:BWS_ACCESS_TOKEN = 'test-machine-token'
  }

  AfterAll {
    Remove-Item Function:Get-BWSAccessToken -ErrorAction SilentlyContinue
    # The release job reads secrets in this same process, so the fake must not stay behind.
    Remove-Item Function:bws -ErrorAction SilentlyContinue
  }

  AfterEach {
    if ($null -ne $script:oldBwSession) { $env:BW_SESSION = $script:oldBwSession }
    if ($null -ne $script:oldBwsToken) { $env:BWS_ACCESS_TOKEN = $script:oldBwsToken } else { Remove-Item Env:BWS_ACCESS_TOKEN -ErrorAction SilentlyContinue }
  }

  Context 'bws available — deletes' {
    It 'Force suppresses high-impact confirmation and deletes without Confirm false' {
      $result = Remove-SprintBitwardenSecrets `
        -DeveloperUsername 'tester' `
        -HostList @('localhost') `
        -Databases @('master') `
        -Force

      $result.Count | Should -Be 2
      $result.deleted | Should -Be @($true, $true)
      @($script:bwsCalls | Where-Object { $_ -like 'secret delete *' }).Count | Should -Be 2
    }

    It 'Runs entirely on bws with no BW_SESSION present' {
      $env:BW_SESSION | Should -BeNullOrEmpty
      $result = Remove-SprintBitwardenSecrets `
        -DeveloperUsername 'tester' `
        -HostList @('localhost') `
        -Databases @('master') `
        -Force

      $result.deleted | Should -Be @($true, $true)
      @($script:bwsCalls | Where-Object { $_ -like 'secret list*' }).Count | Should -Be 1
    }

    It 'Marks a secret skipped when it is not in the BWS inventory' {
      $script:bwsSecretInventory = @(
        [PSCustomObject]@{ id = 'id-dev'; key = 'dbConnectionString.master.localhost.Dev.tester' }
      )
      $result = Remove-SprintBitwardenSecrets `
        -DeveloperUsername 'tester' `
        -HostList @('localhost') `
        -Databases @('master') `
        -Force

      @($result | Where-Object { $_.deleted }).Count | Should -Be 1
      @($result | Where-Object { $_.skipped }).Count | Should -Be 1
      @($script:bwsCalls | Where-Object { $_ -like 'secret delete *' }).Count | Should -Be 1
    }

    It 'requests the ReadWrite DPAPI slot when the process token is absent' {
      Remove-Item Env:BWS_ACCESS_TOKEN -ErrorAction SilentlyContinue

      Remove-SprintBitwardenSecrets `
        -DeveloperUsername 'tester' `
        -HostList @('localhost') `
        -Databases @('master') `
        -Force | Out-Null

      $script:bwsAccessTokenPurposes | Should -Contain 'ReadWrite'
      $env:BWS_ACCESS_TOKEN | Should -BeNullOrEmpty
    }

    It 'WhatIf still prevents deletion when Force is supplied' {
      Remove-SprintBitwardenSecrets `
        -DeveloperUsername 'tester' `
        -HostList @('localhost') `
        -Databases @('master') `
        -Force `
        -WhatIf | Out-Null

      @($script:bwsCalls | Where-Object { $_ -like 'secret delete *' }).Count | Should -Be 0
    }
  }

  Context 'bws unavailable — graceful no-op (Task 9.22)' {
    It 'no-ops (all skipped, no list/delete, no throw) when the BWS token cannot be resolved' {
      # Force the $bwsAvailable = $false branch deterministically (independent of
      # whether a real bws CLI happens to be installed on the test host).
      function global:Get-BWSAccessToken {
        param(
          [Parameter()]
          [ValidateSet('ReadOnly', 'ReadWrite')]
          [string]$TokenPurpose = 'ReadOnly'
        )
        throw 'no machine token'
      }
      Remove-Item Env:BWS_ACCESS_TOKEN -ErrorAction SilentlyContinue
      try {
        $result = Remove-SprintBitwardenSecrets `
          -DeveloperUsername 'tester' `
          -HostList @('localhost') `
          -Databases @('master') `
          -Force

        $result.Count | Should -Be 2
        @($result | Where-Object { $_.skipped }).Count | Should -Be 2
        @($result | Where-Object { $_.deleted }).Count | Should -Be 0
        # No vault interaction at all on this branch.
        @($script:bwsCalls | Where-Object { $_ -like 'secret list*' }).Count | Should -Be 0
      } finally {
        Remove-Item Function:Get-BWSAccessToken -ErrorAction SilentlyContinue
      }
    }

    It 'no-ops (all skipped, no throw) when bws secret list fails' {
      $script:bwsListShouldFail = $true

      $result = Remove-SprintBitwardenSecrets `
        -DeveloperUsername 'tester' `
        -HostList @('localhost') `
        -Databases @('master') `
        -Force

      $result.Count | Should -Be 2
      @($result | Where-Object { $_.skipped }).Count | Should -Be 2
      @($script:bwsCalls | Where-Object { $_ -like 'secret delete *' }).Count | Should -Be 0
    }
  }

  Context 'BWS access token cleanup' -Tag 'Unit' {
    It 'leaves no token it set, and keeps the caller token (preset: <Preset>)' -ForEach @(@{ Preset = $false }, @{ Preset = $true }) {
      [Environment]::SetEnvironmentVariable('BWS_ACCESS_TOKEN', $(if ($Preset) { 'test-machine-token' } else { [NullString]::Value }), 'Process')

      Remove-SprintBitwardenSecrets -DeveloperUsername 'tester' -HostList @('localhost') -Databases @('master') -Force -WhatIf | Out-Null

      Test-Path Env:BWS_ACCESS_TOKEN | Should -Be $Preset
    }

    It 'leaves no token it set after <Label>' -ForEach @(@{ Label = 'an error' }, @{ Label = 'an early pipeline stop' }) {
      [Environment]::SetEnvironmentVariable('BWS_ACCESS_TOKEN', [NullString]::Value, 'Process')

      if ($Label -eq 'an error') {
        Mock Write-PSFMessage {}
        Mock Write-PSFMessage { throw 'forced failure' } -ParameterFilter { $Message -like '*complete -*' }
        { Remove-SprintBitwardenSecrets -DeveloperUsername 'tester' -HostList @('localhost') -Databases @('master') -Force } | Should -Throw '*forced failure*'
      } else {
        Remove-SprintBitwardenSecrets -DeveloperUsername 'tester' -HostList @('localhost') -Databases @('master') -Force | Select-Object -First 1 | Out-Null
      }

      Test-Path Env:BWS_ACCESS_TOKEN | Should -BeFalse
      $script:bwsAccessTokenPurposes | Should -Contain 'ReadWrite'
    }
  }
}

