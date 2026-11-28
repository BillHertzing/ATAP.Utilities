BeforeAll {
  $script:ModuleRoot = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
  $promotedManifest = [Environment]::GetEnvironmentVariable('ATAP_PROMOTED_MODULE_MANIFEST', 'Process')
  $manifestPath = if ([string]::IsNullOrWhiteSpace($promotedManifest)) {
    Join-Path $script:ModuleRoot 'ATAP.Utilities.Security.PKI.PowerShell.psd1'
  } else { $promotedManifest }
  # InModuleScope and Mock -ModuleName need exactly one loaded copy; a tier run loads the packaged one first.
  Get-Module -Name 'ATAP.Utilities.Security.PKI.PowerShell' -All | Remove-Module -Force
  Import-Module $manifestPath -Force -ErrorAction Stop -DisableNameChecking
  if (-not (Get-Command -Name 'Get-SecretATAP' -ErrorAction SilentlyContinue)) {
    function global:Get-SecretATAP { param($SecretName, $SecretStoreType) }
    $script:CreatedSecretStub = $true
  }
}

AfterAll {
  if ($script:CreatedSecretStub) { Remove-Item -LiteralPath 'function:global:Get-SecretATAP' -ErrorAction SilentlyContinue }
  Remove-Module 'ATAP.Utilities.Security.PKI.PowerShell' -Force -ErrorAction SilentlyContinue
}

Describe 'OpenSSL resolution with more than one openssl on PATH' -Tag 'Unit' {
  BeforeAll {
    # Fake executables only: no real OpenSSL, certificate, or key is touched.
    $script:FirstDirectory = (New-Item -ItemType Directory -Path (Join-Path $TestDrive 'first')).FullName
    $script:SecondDirectory = (New-Item -ItemType Directory -Path (Join-Path $TestDrive 'second')).FullName
    Set-Content -LiteralPath (Join-Path $script:FirstDirectory 'openssl.cmd') -Value '@echo off', 'echo first-openssl', 'exit /b %FAKE_OPENSSL_EXIT%'
    Set-Content -LiteralPath (Join-Path $script:SecondDirectory 'openssl.cmd') -Value '@echo off', 'echo second-openssl', 'exit /b %FAKE_OPENSSL_EXIT%'
    $script:OriginalPath = $env:PATH
    $env:PATH = $script:FirstDirectory, $script:SecondDirectory -join [IO.Path]::PathSeparator
  }

  AfterAll {
    $env:PATH = $script:OriginalPath
    $env:FAKE_OPENSSL_EXIT = $null
  }

  It 'sees both fake executables' {
    @(Get-Command -Name 'openssl' -CommandType Application -All).Count | Should -Be 2
  }

  It 'runs the first openssl on PATH from Invoke-OpenSslCommand' {
    $env:FAKE_OPENSSL_EXIT = '0'
    $result = InModuleScope 'ATAP.Utilities.Security.PKI.PowerShell' {
      Invoke-OpenSslCommand -ArgumentList 'version' -Operation 'resolve executable'
    }
    $result.ExitCode | Should -Be 0
    ($result.Output -join "`n").Trim() | Should -Be 'first-openssl'
  }

  It 'starts the first openssl on PATH from New-PkiCertificatePfx' {
    # The fake exits non-zero, so the function stops before any ACL or certificate work.
    $env:FAKE_OPENSSL_EXIT = '7'
    Mock -ModuleName 'ATAP.Utilities.Security.PKI.PowerShell' Get-SecretATAP { 'synthetic-test-value' }
    $inputPath = Join-Path $TestDrive 'placeholder.txt'
    Set-Content -LiteralPath $inputPath -Value 'placeholder'

    { New-PkiCertificatePfx -PrivateKeyPath $inputPath -PrivateKeyPassphrasePath $inputPath -CertificatePath $inputPath `
        -PfxPath (Join-Path $TestDrive 'never-created.pfx') -FriendlyName 'test' -PasswordSecretName 'Test.Synthetic' `
        -Confirm:$false } | Should -Throw '*exit code 7*first-openssl*'
  }
}
