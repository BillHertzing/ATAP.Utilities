# Sprint 0017 Task 17.84: the gateway type needs PowerShell 7.6, so importing the module must not
# compile it. The module is tested as it is shipped (one generated .psm1) and as it is in source.

#Requires -Module @{ ModuleName = 'Pester'; ModuleVersion = '6.2.0' }

BeforeAll {
  $script:moduleRoot = (Resolve-Path (Join-Path $PSScriptRoot '..\..')).Path
  $script:functionFile = Join-Path $script:moduleRoot 'private\Import-AceOutpostCodexApiGatewayType.ps1'
  $script:pwshPath = (Get-Command pwsh -CommandType Application | Select-Object -First 1).Source

  $script:built = Join-Path $TestDrive 'ATAP.Utilities.PowerShell'
  . (Join-Path $script:moduleRoot '..\ATAP.Utilities.BuildTooling.DotnetBuild.PowerShell\public\Build-PSModulePsm1.ps1')
  $null = Build-PSModulePsm1 -ModuleRoot $script:moduleRoot -OutputPath (Join-Path $script:built 'ATAP.Utilities.PowerShell.psm1')
  Copy-Item -LiteralPath (Join-Path $script:moduleRoot 'ATAP.Utilities.PowerShell.psd1') -Destination $script:built

  # Every type that a lib file defines, by the name in its own guard.
  $script:libTypes = @(Get-ChildItem -LiteralPath (Join-Path $script:moduleRoot 'lib') -Filter '*.types.ps1' | ForEach-Object {
      [regex]::Match((Get-Content -LiteralPath $_.FullName -Raw), "'(?<Type>[\w.]+)' -as \[type\]").Groups['Type'].Value
    })

  # Runs text in a new process and returns what it wrote.
  function Invoke-TestChild([string]$Text, [string]$Program = $script:pwshPath) {
    $path = Join-Path $TestDrive "child-$([guid]::NewGuid().ToString('N').Substring(0, 8)).ps1"
    Set-Content -LiteralPath $path -Value $Text -Encoding utf8BOM
    & $Program -NoLogo -NonInteractive -File $path 2>&1 | Out-String
  }
}

Describe 'Loading the Codex API gateway type' {
  It 'does not compile it when the <Layout> module is imported, but does when asked' -ForEach @(
    @{ Layout = 'built' }
    @{ Layout = 'source' }
  ) {
    $manifest = Join-Path ($Layout -eq 'built' ? $script:built : $script:moduleRoot) 'ATAP.Utilities.PowerShell.psd1'
    $script:libTypes.Count | Should -BeGreaterThan 4
    $output = Invoke-TestChild @"
`$gateway = 'ATAP.Utilities.PowerShell.AceOutpostCodexApiGateway'
`$module = Import-Module -Name '$manifest' -PassThru -DisableNameChecking -ErrorAction Stop
"path=`$(`$module.ModuleBase)"
"after import=`$(`$null -ne (`$gateway -as [type]))"
foreach (`$name in '$($script:libTypes -join "', '")') { "lib `$name=`$(`$null -ne (`$name -as [type]))" }
"exported=`$(`$module.ExportedCommands.ContainsKey('Import-AceOutpostCodexApiGatewayType'))"
& `$module { Import-AceOutpostCodexApiGatewayType; Import-AceOutpostCodexApiGatewayType }
"after call=`$(`$null -ne (`$gateway -as [type]))"
"@
    $output | Should -Match "path=$([regex]::Escape((Split-Path $manifest)))\r?\n"
    $output | Should -Match 'after import=False'
    foreach ($name in $script:libTypes) { $output | Should -Match "lib $([regex]::Escape($name))=True" }
    $output | Should -Match 'exported=False'
    $output | Should -Match 'after call=True'
  }

  It 'keeps a type that another copy of the module has already compiled' {
    $output = Invoke-TestChild @"
. '$($script:functionFile)'
Add-Type -TypeDefinition 'namespace ATAP.Utilities.PowerShell { public class AceOutpostCodexApiGateway { public const int Mark = 7; } }'
try { Import-AceOutpostCodexApiGatewayType; "mark=`$([ATAP.Utilities.PowerShell.AceOutpostCodexApiGateway]::Mark)" } catch { "error=`$(`$_.Exception.Message)" }
"@
    $output | Should -Match 'mark=7'
  }

  It 'gives one clear message in Windows PowerShell 5.1' {
    $program = "$env:SystemRoot\System32\WindowsPowerShell\v1.0\powershell.exe"
    $output = Invoke-TestChild -Program $program -Text @"
. '$($script:functionFile)'
`$Error.Clear()
try { Import-AceOutpostCodexApiGatewayType; 'no error' } catch { "message=`$(`$_.Exception.Message)" }
"errors=`$(`$Error.Count)"
"@
    $output | Should -Match 'message=An API-credit Codex session needs PowerShell 7\.6 or later\. This is PowerShell 5\.1\.[\d.]+\.\r?\n'
    $output | Should -Match 'errors=1\b'
  }

  # PowerShell 7.4 and 7.5 are not on this computer, so the limit is raised instead.
  It 'gives the same message in a PowerShell 7 below the limit' {
    $text = Get-Content -LiteralPath $script:functionFile -Raw
    ([regex]::Matches($text, "-lt '7\.6'")).Count | Should -Be 1
    $output = Invoke-TestChild ($text.Replace("-lt '7.6'", "-lt '99.0'") +
      "`ntry { Import-AceOutpostCodexApiGatewayType; 'no error' } catch { `"message=`$(`$_.Exception.Message)`" }`n`"type=`$(`$null -ne ('ATAP.Utilities.PowerShell.AceOutpostCodexApiGateway' -as [type]))`"")
    $output | Should -Match "message=An API-credit Codex session needs PowerShell 7\.6 or later\. This is PowerShell $([regex]::Escape("$($PSVersionTable.PSVersion)"))\."
    $output | Should -Match 'type=False'
  }

  It 'sorts version <Version> as too old: <TooOld>' -ForEach @(
    @{ Version = '7.4.13'; TooOld = $true }
    @{ Version = '7.5.4'; TooOld = $true }
    @{ Version = '7.6.0'; TooOld = $false }
    @{ Version = '7.10.0'; TooOld = $false }
  ) {
    ([semver]$Version -lt '7.6') | Should -Be $TooOld
  }
}
