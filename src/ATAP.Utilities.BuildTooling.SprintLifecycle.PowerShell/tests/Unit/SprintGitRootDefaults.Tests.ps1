# The repositories can be outside Dropbox, while PrimaryRole.json stays in Dropbox.
# All folders here are invented and live in TestDrive.

BeforeDiscovery {
  $moduleRoot = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
  $sourceFiles = @(Get-ChildItem -LiteralPath (Join-Path $moduleRoot 'public'), (Join-Path $moduleRoot 'private') -Filter '*.ps1' -File |
      ForEach-Object { @{ Name = $_.Name; Path = $_.FullName } })
}

BeforeAll {
  $script:moduleRoot = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
  $script:moduleName = 'ATAP.Utilities.BuildTooling.SprintLifecycle.PowerShell'
  Get-Module -Name $script:moduleName -All | Remove-Module -Force -ErrorAction SilentlyContinue
  Import-Module (Join-Path $script:moduleRoot "$($script:moduleName).psm1") -Force
  $script:savedSettings = $global:settings
  $script:savedKeys = $global:configRootKeys
  $script:savedEnvironment = [Environment]::GetEnvironmentVariable('GitRoot', 'Process')
}

AfterAll {
  $global:settings = $script:savedSettings
  $global:configRootKeys = $script:savedKeys
  [Environment]::SetEnvironmentVariable('GitRoot', $script:savedEnvironment, 'Process')
  Get-Module -Name $script:moduleName -All | Remove-Module -Force -ErrorAction SilentlyContinue
}

Describe 'Default folders of the sprint functions' -Tag 'Unit' {
  BeforeEach {
    [Environment]::SetEnvironmentVariable('GitRoot', $null, 'Process')
    $script:case = Join-Path $TestDrive ([guid]::NewGuid().ToString('N'))
    $script:repos = Join-Path $script:case 'Disk\Repos'
    $script:account = Join-Path $script:case "Box\$env:USERNAME"
    New-Item -ItemType Directory -Path $script:repos, $script:account -Force | Out-Null
    $global:configRootKeys = @{ DropboxBasePathConfigRootKey = 'DropboxBasePath' }
    $global:settings = @{
      GitRoot         = $script:repos
      GitHubRoot      = 'X:\Other'
      DropboxBasePath = (Join-Path $script:case 'Box').Replace('\', '/')
    }
  }

  Context 'Resolve-SprintGitRoot' {
    It 'returns the setting GitRoot' {
      InModuleScope $script:moduleName { Resolve-SprintGitRoot } | Should -Be $script:repos
    }

    It 'uses the setting GitHubRoot when GitRoot is missing or empty' {
      $global:settings['GitRoot'] = ' '
      InModuleScope $script:moduleName { Resolve-SprintGitRoot } | Should -Be 'X:\Other'
    }

    It 'puts the environment variable first, as Get-PVal does' {
      [Environment]::SetEnvironmentVariable('GitRoot', 'X:/FromEnvironment', 'Process')
      InModuleScope $script:moduleName { Resolve-SprintGitRoot } | Should -Be 'X:\FromEnvironment'
    }

    It 'stops when the settings are <Case>' -ForEach @(
      @{ Case = 'absent'; Value = $null }
      @{ Case = 'empty'; Value = @{} }
    ) {
      $global:settings = $Value
      { InModuleScope $script:moduleName { Resolve-SprintGitRoot } } | Should -Throw '*No folder was guessed*'
    }
  }

  Context 'Shared primary-role folder' {
    It 'comes from the Dropbox setting, not from the folder above the repositories' {
      $path = InModuleScope $script:moduleName { Resolve-SprintParityStatePath }
      $path | Should -Be (Join-Path $script:account 'ATAP\ParityState')
      $path | Should -Not -BeLike "$(Split-Path -Parent $script:repos)\*"
    }

    It 'stops when the setting is missing' {
      $global:settings.Remove('DropboxBasePath')
      { Sync-SprintBoundaryPrimaryRoleMarker -Boundary Start -GitRoot $script:repos -WhatIf } |
        Should -Throw '*DropboxBasePathConfigRootKey is missing*'
    }

    It 'stops when the Dropbox account folder does not exist, instead of reporting NotPresent' {
      Remove-Item -LiteralPath $script:account
      { Sync-SprintBoundaryPrimaryRoleMarker -Boundary Start -WhatIf } | Should -Throw '*does not exist*'
    }

    It 'finds the marker in Dropbox and ignores GitRoot' {
      $state = Join-Path $script:account 'ATAP\ParityState'
      New-Item -ItemType Directory -Path $state -Force | Out-Null
      [ordered]@{
        SchemaVersion = 1; PrimaryRole = 'hosta'; PlannedAbsence = $null; AuthorizedBy = 'Tester'
        JournalEntryId = '11111111-1111-1111-1111-111111111111'
      } | ConvertTo-Json | Set-Content -LiteralPath (Join-Path $state 'PrimaryRole.json') -Encoding utf8

      $result = Sync-SprintBoundaryPrimaryRoleMarker -Boundary Start -GitRoot $script:repos `
        -LegacyStatePath (Join-Path $script:case 'NoLegacy') -Confirm:$false

      $result.Action | Should -Be 'SharedVerified'
      $result.SharedStatePath | Should -Be $state
      Test-Path -LiteralPath (Join-Path (Split-Path -Parent $script:repos) 'ATAP') | Should -BeFalse
    }
  }

  Context 'Functions without a given root' {
    It 'Get-SprintEndContext scans the folder from the setting' {
      New-Item -ItemType Directory -Path (Join-Path $script:repos 'Sample-wt-1-Sprint-0042-work-items') | Out-Null
      (Get-SprintEndContext -CurrentPath 'X:\Elsewhere').ClosedSprintNumber | Should -Be '0042'
    }

    It 'New-OverviewSprintWorkspace and Remove-OverviewSprintWorkspace use the folder from the setting' {
      { New-OverviewSprintWorkspace -SprintNumber 42 -WhatIf } | Should -Throw "*$($script:repos)*"
      { Remove-OverviewSprintWorkspace -SprintNumber 42 -WhatIf } | Should -Throw "*$($script:repos)*"
    }

    It '<_> stops without the setting and changes nothing' -ForEach @(
      'Clear-SprintGeneratedArtifacts', 'Save-SprintRetrospectiveSnapshot', 'Invoke-GeneratedFolderRemediation'
    ) {
      $global:settings = $null
      { & $_ -SprintNumber '0042' } | Should -Throw '*No folder was guessed*'
    }

    It 'Clear-SprintGeneratedArtifacts does not replace a given empty root by the setting' {
      { Clear-SprintGeneratedArtifacts -SprintNumber '0042' -GitRoot '' -WhatIf } | Should -Throw
    }
  }

  Context 'Source' {
    It '<Name> has no fixed repository folder' -ForEach $sourceFiles {
      [IO.File]::ReadAllText($Path) | Should -Not -Match '(?i)Dropbox[\\/]+[^\\/\r\n]+[\\/]+GitHub'
      $ast = [Management.Automation.Language.Parser]::ParseFile($Path, [ref]$null, [ref]$null)
      $withDefault = @($ast.FindAll({ param($node)
            $node -is [Management.Automation.Language.ParameterAst] -and
            $node.Name.VariablePath.UserPath -in 'GitRoot', 'GitHubRoot' -and $null -ne $node.DefaultValue }, $true))
      $withDefault.Count | Should -Be 0
    }

    It 'has the same version in version.json and the manifest' {
      $version = (Get-Content -LiteralPath (Join-Path $script:moduleRoot 'version.json') -Raw | ConvertFrom-Json).version
      (Import-PowerShellDataFile -LiteralPath (Join-Path $script:moduleRoot "$($script:moduleName).psd1")).ModuleVersion | Should -Be $version
    }
  }
}
