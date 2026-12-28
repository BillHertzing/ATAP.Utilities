#Requires -Version 7.0
#Requires -Modules @{ ModuleName = 'Pester'; ModuleVersion = '6.2.0' }
# DatabaseManagement 0.1.29 rehearsal usability: an installed module must not shadow the source tree,
# a built module may use only its own copies, and -StagingRoot reaches expansion and the rehearsal.
BeforeAll {
  $script:moduleRoot = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
  $script:publicDir = Join-Path $script:moduleRoot 'public'
  $script:wrapperFile = Join-Path $script:publicDir 'Invoke-DatabasePackageRehearsal.ps1'
  $script:siblingFiles = @(
    (Join-Path $script:publicDir 'Invoke-FlywayRehearsal.ps1')
    (Join-Path $script:publicDir 'Get-DatabasePackageManifest.ps1')
    (Join-Path $script:publicDir 'Expand-DatabaseChangePackage.ps1')
    (Join-Path $script:moduleRoot 'private\Resolve-DatabasePackageStagingRoot.ps1')
  )
  $script:siblingNames = @('Invoke-FlywayRehearsal', 'Get-DatabasePackageManifest', 'Expand-DatabaseChangePackage', 'Resolve-DatabasePackageStagingRoot')
  if (-not (Get-Command Write-PSFMessage -ErrorAction SilentlyContinue)) {
    function global:Write-PSFMessage { param([Parameter(ValueFromRemainingArguments = $true)]$rest) }
  }
  function script:New-PackageFolder {
    param([string]$Name)
    $root = Join-Path $TestDrive $Name
    foreach ($sub in 'db\migrations', 'db\seeds') { New-Item -ItemType Directory -Path (Join-Path $root $sub) -Force | Out-Null }
    Set-Content -LiteralPath (Join-Path $root 'flyway.toml') -Value '[flyway]'
    Set-Content -LiteralPath (Join-Path $root 'db-release-unit-manifest.json') -Value '{"dbChangeUnit":"Fixture.Database","appVersion":"0.1.0","files":[]}'
    $root
  }
  # A stand-in for an older installed module: every command it exports fails loudly.
  function script:Import-StaleInstalledModule {
    New-Module -Name 'StaleInstalled.DatabaseManagement' -ScriptBlock {
      function Invoke-FlywayRehearsal { throw 'STALE installed copy ran' }
      function Get-DatabasePackageManifest { throw 'STALE installed copy ran' }
      function Expand-DatabaseChangePackage { throw 'STALE installed copy ran' }
      function Resolve-DatabasePackageStagingRoot { throw 'STALE installed copy ran' }
      Export-ModuleMember -Function *
    } | Import-Module -Global -Force
  }
}

Describe 'Invoke-DatabasePackageRehearsal sibling binding' -Tag 'Unit' {
  BeforeEach {
    # Other test files leave global stubs with these names; set them aside so resolution is real.
    $script:saved = @{}
    foreach ($name in $script:siblingNames + 'Invoke-DatabasePackageRehearsal') {
      $existing = Get-Item -LiteralPath "Function:\$name" -ErrorAction SilentlyContinue
      if ($existing) { $script:saved[$name] = $existing.ScriptBlock; Remove-Item -LiteralPath "Function:\$name" }
    }
    Import-StaleInstalledModule
  }
  AfterEach {
    Remove-Module 'StaleInstalled.DatabaseManagement', 'DmBuildFake' -Force -ErrorAction SilentlyContinue
    foreach ($name in @($script:siblingNames + 'Invoke-DatabasePackageRehearsal')) { Remove-Item -LiteralPath "Function:\$name" -ErrorAction SilentlyContinue }
    foreach ($name in $script:saved.Keys) { Set-Item -LiteralPath "Function:\global:$name" -Value $script:saved[$name] }
  }

  It 'from source, binds the sibling sources instead of the installed module copies' {
    . $script:wrapperFile
    $package = New-PackageFolder -Name 'source-mode'
    { Invoke-DatabasePackageRehearsal -PackagePath $package -BuildId '1' -WhatIf } | Should -Not -Throw
  }

  It 'inside a built module, refuses commands that come from a different module' {
    New-Module -Name 'DmBuildFake' -ArgumentList $script:wrapperFile -ScriptBlock {
      param($wrapper)
      . $wrapper
      Export-ModuleMember -Function Invoke-DatabasePackageRehearsal
    } | Import-Module -Global -Force
    $package = New-PackageFolder -Name 'module-refuse'
    { Invoke-DatabasePackageRehearsal -PackagePath $package -BuildId '1' -WhatIf } |
      Should -Throw '*from this module build (DmBuildFake*refusing a different copy*'
  }

  It 'inside a built module, uses that module''s own copies' {
    New-Module -Name 'DmBuildFake' -ArgumentList (@($script:wrapperFile) + $script:siblingFiles) -ScriptBlock {
      foreach ($file in $args) { . $file }
      Export-ModuleMember -Function Invoke-DatabasePackageRehearsal
    } | Import-Module -Global -Force
    $package = New-PackageFolder -Name 'module-own'
    { Invoke-DatabasePackageRehearsal -PackagePath $package -BuildId '1' -WhatIf } | Should -Not -Throw
  }
}

Describe 'Invoke-DatabasePackageRehearsal -StagingRoot' -Tag 'Unit' {
  BeforeAll {
    . $script:wrapperFile
    foreach ($file in $script:siblingFiles) { . $file }
  }
  BeforeEach {
    $script:expandSeen = $null
    $script:rehearsalSeen = $null
    $script:nupkg = Join-Path $TestDrive 'Fixture.Database.0.1.0.nupkg'
    Set-Content -LiteralPath $script:nupkg -Value 'expansion is mocked'
    $script:expanded = New-PackageFolder -Name ("expanded-" + [guid]::NewGuid().ToString('N'))
    Mock Write-PSFMessage {}
    Mock Expand-DatabaseChangePackage { $script:expandSeen = @{} + $PesterBoundParameters; $script:expanded }
    Mock Invoke-FlywayRehearsal {
      $script:rehearsalSeen = @{} + $PesterBoundParameters
      [pscustomobject]@{ Success = $true; ValidateOutput = 'ok'; MigrateOutput = 'ok'; ElapsedSeconds = 1 }
    }
  }

  It 'expands under -StagingRoot and forwards it to the rehearsal' {
    $root = (New-Item -ItemType Directory -Path (Join-Path $TestDrive 'stage') -Force).FullName
    Invoke-DatabasePackageRehearsal -NupkgPath $script:nupkg -BuildId '1' -StagingRoot $root -Confirm:$false | Out-Null
    $script:expandSeen.DestinationPath | Should -BeLike "$root\dbpkg-expand-*"
    $script:rehearsalSeen.StagingRoot | Should -BeExactly $root
  }

  It 'leaves expansion and the rehearsal on their own resolution when -StagingRoot is absent' {
    Invoke-DatabasePackageRehearsal -NupkgPath $script:nupkg -BuildId '1' -Confirm:$false | Out-Null
    $script:expandSeen.ContainsKey('DestinationPath') | Should -BeFalse
    $script:rehearsalSeen.ContainsKey('StagingRoot') | Should -BeFalse
  }
}
