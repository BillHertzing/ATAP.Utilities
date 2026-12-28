#Requires -Version 7.0
# Pester 6.2+ tests for the installed (one-file .psm1) module layout. In the installed package every function is
# merged into the .psm1 at the module base, so $PSScriptRoot is the base itself, not public\. PKI 0.1.6 resolved the
# default PkiCaTemplate.cnf one folder too high in that layout (found in the L-5 rehearsal, 2026-11-30).
# Every file is made under TestDrive. No certificate store, network or secret store is touched.

BeforeDiscovery {
  $script:openSslMissing = $null -eq (Get-Command -Name 'openssl' -CommandType Application -ErrorAction SilentlyContinue)
}

BeforeAll {
  $script:ModuleRoot = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
  $script:ModuleName = 'ATAP.Utilities.Security.PKI.PowerShell'

  # Build the installed layout: one .psm1 holding every private and public function, beside the
  # CertificateRequestConfigurations folder, and nothing else.
  $script:InstalledBase = Join-Path $TestDrive "installed\$script:ModuleName"
  $null = New-Item -ItemType Directory -Path $script:InstalledBase -Force
  Copy-Item -LiteralPath (Join-Path $script:ModuleRoot 'CertificateRequestConfigurations') -Destination $script:InstalledBase -Recurse
  $sources = @(Get-ChildItem -LiteralPath (Join-Path $script:ModuleRoot 'private'), (Join-Path $script:ModuleRoot 'public') -Filter '*.ps1' -File)
  $body = ($sources | ForEach-Object { [System.IO.File]::ReadAllText($_.FullName) }) -join "`n`n"
  [System.IO.File]::WriteAllText((Join-Path $script:InstalledBase "$script:ModuleName.psm1"), $body + "`n`nExport-ModuleMember -Function *`n")

  Remove-Module -Name $script:ModuleName -Force -ErrorAction SilentlyContinue
  $script:Installed = Import-Module (Join-Path $script:InstalledBase "$script:ModuleName.psm1") -Force -PassThru -DisableNameChecking -ErrorAction Stop
}

AfterAll {
  Remove-Module -Name $script:ModuleName -Force -ErrorAction SilentlyContinue
}

Describe 'New-PkiCaConfiguration default template in the installed layout' -Tag 'Unit' -Skip:$script:openSslMissing {
  It 'loads from the one-file .psm1 at the module base' {
    $script:Installed.ModuleBase | Should -Be $script:InstalledBase
    (Get-Command -Name 'New-PkiCaConfiguration').Module.Path | Should -Be (Join-Path $script:InstalledBase "$script:ModuleName.psm1")
  }

  It 'renders ca.cnf without -TemplatePath' {
    $dir = Join-Path $TestDrive 'root'
    $cfg = New-PkiCaConfiguration -Role Root -OrganizationToken 'testorg' -CaFileStem 'root-r9' -CaDirectory $dir `
      -CaCertificatePath (Join-Path $dir 'root-r9.crt') -CaPrivateKeyPath (Join-Path $dir 'root-r9.key.pem') `
      -CrlValidityDays 365 -Alias 'atap-pki' -Port 80 -Confirm:$false
    $cfg.ConfigurationPath | Should -Exist
    Get-Content -LiteralPath $cfg.ConfigurationPath -TotalCount 1 | Should -Match '^# Rendered by New-PkiCaConfiguration from PkiCaTemplate\.cnf\. Role: Root\.'
  }

  It 'names every place it looked when the template is missing' {
    $template = Join-Path $script:InstalledBase 'CertificateRequestConfigurations\PkiCaTemplate.cnf'
    $saved = "$template.saved"
    Move-Item -LiteralPath $template -Destination $saved
    try {
      $dir = Join-Path $TestDrive 'missing'
      { New-PkiCaConfiguration -Role Root -OrganizationToken 'testorg' -CaFileStem 'root-r8' -CaDirectory $dir `
          -CaCertificatePath (Join-Path $dir 'root-r8.crt') -CaPrivateKeyPath (Join-Path $dir 'root-r8.key.pem') `
          -CrlValidityDays 365 -Alias 'atap-pki' -Port 80 -Confirm:$false } |
        Should -Throw -ExpectedMessage "*PkiCaTemplate.cnf was not found under*$script:InstalledBase*"
    } finally {
      Move-Item -LiteralPath $saved -Destination $template
    }
  }
}
