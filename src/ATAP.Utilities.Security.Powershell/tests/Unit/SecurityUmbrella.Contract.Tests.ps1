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

  It 'requires a PKI child that has the revocation functions and the installed-layout template fix' {
    $pki = @($script:Manifest.RequiredModules | Where-Object { $_ -isnot [string] -and $_.ModuleName -eq 'ATAP.Utilities.Security.PKI.PowerShell' })
    $pki.Count | Should -Be 1
    # 0.1.6 added revocation; 0.1.7 fixed New-PkiCaConfiguration's default template path in the installed layout.
    [version]$pki[0].RequiredVersion | Should -BeGreaterOrEqual ([version]'0.1.7')
  }

  It 'pins every child module to an exact version' {
    @($script:Manifest.RequiredModules | Where-Object { $_ -is [string] -or -not $_.RequiredVersion }) | Should -BeNullOrEmpty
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

  Context 'when an older child module is earlier on PSModulePath' {
    BeforeAll {
      function New-StubModule {
        param([string]$Root, [string]$Name, [string]$Version, [string[]]$Functions)
        $directory = Join-Path $Root $Name $Version
        $null = New-Item -ItemType Directory -Path $directory -Force
        $body = $Functions | ForEach-Object { "function $_ { '$Version' }" }
        Set-Content -LiteralPath (Join-Path $directory "$Name.psm1") -Value $body
        New-ModuleManifest -Path (Join-Path $directory "$Name.psd1") -RootModule "$Name.psm1" -ModuleVersion $Version -FunctionsToExport $Functions
      }

      # Imports the umbrella in a fresh PowerShell whose module path holds only the stubs and $PSHOME,
      # so no installed child module can satisfy the import.
      function Invoke-UmbrellaImport {
        param([string[]]$ModulePath, [string]$PreloadManifest = '')
        $runner = Join-Path $TestDrive 'Import-Umbrella.ps1'
        Set-Content -LiteralPath $runner -Value @'
param($UmbrellaManifest, $ModulePath, $PreloadManifest, $ResultPath)
$env:PSModulePath = $ModulePath + [IO.Path]::PathSeparator + (Join-Path $PSHOME 'Modules')
if ($PreloadManifest) { Import-Module -Name $PreloadManifest -Global -DisableNameChecking }
try {
  $umbrella = Import-Module -Name $UmbrellaManifest -PassThru -ErrorAction Stop -DisableNameChecking -WarningAction SilentlyContinue
  $result = @{ Imported = $true; PkiVersion = (& $umbrella.ExportedFunctions['Install-CACertificate']) }
} catch {
  $result = @{ Imported = $false; Message = $_.Exception.Message }
}
$result | ConvertTo-Json | Set-Content -LiteralPath $ResultPath
'@
        $resultPath = Join-Path $TestDrive "result-$([guid]::NewGuid().ToString('N')).json"
        $arguments = @('-NonInteractive', '-File', $runner, $script:ManifestPath,
          ($ModulePath -join [IO.Path]::PathSeparator), $PreloadManifest, $resultPath)
        $output = & (Join-Path $PSHOME 'pwsh.exe') @arguments 2>&1 | Out-String
        if (-not (Test-Path -LiteralPath $resultPath)) { throw "The import process wrote no result. $output" }
        Get-Content -LiteralPath $resultPath -Raw | ConvertFrom-Json
      }

      $script:PkiName = 'ATAP.Utilities.Security.PKI.PowerShell'
      $script:OlderRoot = Join-Path $TestDrive 'older'
      $script:RequiredRoot = Join-Path $TestDrive 'required'
      $script:SecretsOnlyRoot = Join-Path $TestDrive 'secretsonly'
      $script:PkiRequired = $null
      foreach ($requirement in $script:Manifest.RequiredModules) {
        $name = $requirement.ModuleName
        $version = [string]($requirement.RequiredVersion ?? $requirement.ModuleVersion)
        $functions = (Import-PowerShellDataFile -LiteralPath (Join-Path $script:ModuleRoot '..' $name "$name.psd1")).FunctionsToExport
        New-StubModule -Root $script:RequiredRoot -Name $name -Version $version -Functions $functions
        if ($name -eq $script:PkiName) {
          $script:PkiRequired = $version
          New-StubModule -Root $script:OlderRoot -Name $name -Version '0.0.9' -Functions $functions
        } else {
          New-StubModule -Root $script:SecretsOnlyRoot -Name $name -Version $version -Functions $functions
        }
      }
    }

    It 'loads the required version, not the first one on the path' {
      $result = Invoke-UmbrellaImport -ModulePath $script:OlderRoot, $script:RequiredRoot
      $result.Imported | Should -BeTrue -Because $result.Message
      $result.PkiVersion | Should -Be $script:PkiRequired
    }

    It 'exports the required version when the session already holds the older one' {
      $preload = Join-Path $script:OlderRoot $script:PkiName '0.0.9' "$($script:PkiName).psd1"
      $result = Invoke-UmbrellaImport -ModulePath $script:OlderRoot, $script:RequiredRoot -PreloadManifest $preload
      $result.Imported | Should -BeTrue -Because $result.Message
      $result.PkiVersion | Should -Be $script:PkiRequired
    }

    It 'fails when only the older version is available' {
      $result = Invoke-UmbrellaImport -ModulePath $script:OlderRoot, $script:SecretsOnlyRoot
      $result.Imported | Should -BeFalse
      $result.Message | Should -Match ([regex]::Escape($script:PkiName))
    }
  }
}
