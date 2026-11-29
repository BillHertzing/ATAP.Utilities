#Requires -Module @{ ModuleName = 'Pester'; ModuleVersion = '6.2.0' }

Describe 'ATAP.Utilities.Security.Powershell umbrella contract' -Tag 'Unit' {
  BeforeAll {
    $script:ModuleRoot = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
    $sourceManifest = Join-Path $script:ModuleRoot 'ATAP.Utilities.Security.Powershell.psd1'
    $promotedManifest = [Environment]::GetEnvironmentVariable('ATAP_PROMOTED_MODULE_MANIFEST', 'Process')
    $script:ManifestPath = if ([string]::IsNullOrWhiteSpace($promotedManifest)) { $sourceManifest } else { $promotedManifest }
    $script:Manifest = Import-PowerShellDataFile -LiteralPath $script:ManifestPath
  }

  It 'depends on the PKI and Secrets child modules' {
    $requiredNames = @($script:Manifest.RequiredModules | ForEach-Object {
        if ($_ -is [string]) { $_ } else { $_.ModuleName }
      })
    $requiredNames | Should -Contain 'ATAP.Utilities.Security.PKI.PowerShell'
    $requiredNames | Should -Contain 'ATAP.Utilities.Security.Secrets.PowerShell'
  }

  It 'requires a PKI child that has the revocation functions' {
    $pki = @($script:Manifest.RequiredModules | Where-Object { $_ -isnot [string] -and $_.ModuleName -eq 'ATAP.Utilities.Security.PKI.PowerShell' })
    $pki.Count | Should -Be 1
    [version]$pki[0].ModuleVersion | Should -BeGreaterOrEqual ([version]'0.1.6')
  }

  It 'declares an explicit non-wildcard public surface' {
    @($script:Manifest.FunctionsToExport).Count | Should -BeGreaterThan 0
    @($script:Manifest.FunctionsToExport | Where-Object { $_ -match '[*?]' }).Count | Should -Be 0
  }

  It 'declares every function that the PKI child module exports' {
    $pkiName = 'ATAP.Utilities.Security.PKI.PowerShell'
    $pkiManifest = Import-PowerShellDataFile -LiteralPath (Join-Path $script:ModuleRoot '..' $pkiName "$pkiName.psd1")
    $missing = @($pkiManifest.FunctionsToExport | Where-Object { $_ -notin $script:Manifest.FunctionsToExport })
    $missing | Should -BeNullOrEmpty
  }

  It 'exports every function that its manifest declares' {
    # From source this also catches a function missing from the child list in module.preamble.ps1.
    Get-Module -Name 'ATAP.Utilities.Security.Powershell' -All | Remove-Module -Force
    $modulePathBefore = $env:PSModulePath
    $module = $null
    try {
      if ([string]::IsNullOrWhiteSpace([Environment]::GetEnvironmentVariable('ATAP_PROMOTED_MODULE_MANIFEST', 'Process'))) {
        # The preamble imports the PKI child by name, so an older installed copy would satisfy it.
        # Stage the sibling PKI source ahead of the installed modules.
        $pkiName = 'ATAP.Utilities.Security.PKI.PowerShell'
        $pkiSource = Join-Path $script:ModuleRoot '..' $pkiName
        $pkiVersion = (Import-PowerShellDataFile -LiteralPath (Join-Path $pkiSource "$pkiName.psd1")).ModuleVersion
        $stagedParent = Join-Path $TestDrive 'modules' $pkiName
        $null = New-Item -ItemType Directory -Path $stagedParent -Force
        Copy-Item -LiteralPath $pkiSource -Destination (Join-Path $stagedParent $pkiVersion) -Recurse
        $env:PSModulePath = (Join-Path $TestDrive 'modules') + [IO.Path]::PathSeparator + $env:PSModulePath
        Get-Module -Name $pkiName -All | Remove-Module -Force
      }
      $module = Import-Module $script:ManifestPath -Force -PassThru -ErrorAction Stop -DisableNameChecking -WarningAction SilentlyContinue
      $missing = @($script:Manifest.FunctionsToExport | Where-Object { $_ -notin $module.ExportedFunctions.Keys })
      $missing | Should -BeNullOrEmpty
    } finally {
      if ($null -ne $module) { Remove-Module -ModuleInfo $module -Force }
      $env:PSModulePath = $modulePathBefore
    }
  }
}
