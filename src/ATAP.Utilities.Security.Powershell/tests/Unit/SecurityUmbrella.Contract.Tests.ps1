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
    $module = Import-Module $script:ManifestPath -Force -PassThru -ErrorAction Stop -DisableNameChecking -WarningAction SilentlyContinue
    try {
      $missing = @($script:Manifest.FunctionsToExport | Where-Object { $_ -notin $module.ExportedFunctions.Keys })
      $missing | Should -BeNullOrEmpty
    } finally {
      Remove-Module -ModuleInfo $module -Force
    }
  }
}
