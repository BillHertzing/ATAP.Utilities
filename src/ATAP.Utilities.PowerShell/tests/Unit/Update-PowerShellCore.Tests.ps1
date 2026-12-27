# AI assisted using Powershell.instructions.md as guidelines
#
# SC-0363. No test reaches GitHub or starts an installer: every outside call is mocked.

Describe 'Update-PowerShellCore' -Tag 'Unit' {
  BeforeAll {
    . (Join-Path $PSScriptRoot '../../public/Update-PowerShellCore.ps1')

    $script:hash = 'a' * 64
    function New-Release([string] $Number, [switch] $NoMsi, [switch] $Prerelease) {
      $name = if ($NoMsi) { "PowerShell-$Number.msixbundle" } else { "PowerShell-$Number-win-x64.msi" }
      [PSCustomObject]@{
        tag_name = "v$Number"; draft = $false; prerelease = [bool] $Prerelease
        assets   = @([PSCustomObject]@{ name = $name; digest = "sha256:$script:hash"; browser_download_url = "https://example.test/$name" })
      }
    }
    $script:releases = @(
      (New-Release '7.7.1' -NoMsi), (New-Release '7.6.9'), (New-Release '7.6.11'), (New-Release '7.6.10'),
      (New-Release '7.5.13'), (New-Release '7.6.12' -Prerelease)
    )
  }

  BeforeEach {
    $script:installed = '7.6.10 SHA: abc'
    $script:exitCode = 3010
    $script:installs = $true
    $script:signer = 'CN=Microsoft Corporation, O=Microsoft Corporation, L=Redmond, S=Washington, C=US'
    $script:signatureStatus = 'Valid'
    $script:installerArguments = $null
    $script:folder = Join-Path $TestDrive ([guid]::NewGuid().ToString('N'))
    $script:pwsh = Join-Path $script:folder 'pwsh.exe'
    $script:profileFile = Join-Path $script:folder 'profile.ps1'
    $null = New-Item -ItemType Directory -Path $script:folder
    Set-Content -LiteralPath $script:profileFile -Value 'original'
    $script:common = @{ PwshPath = $script:pwsh; OutputDirectory = (Join-Path $script:folder 'out'); Confirm = $false }

    Mock Write-PSFMessage { }
    # One object that holds the array, as Invoke-RestMethod returns it.
    Mock Invoke-RestMethod { , $script:releases }
    Mock Invoke-WebRequest { Set-Content -LiteralPath $OutFile -Value 'package' }
    Mock Get-Item { [PSCustomObject]@{ VersionInfo = [PSCustomObject]@{ ProductVersion = $script:installed } } } -ParameterFilter { $LiteralPath -eq $script:pwsh }
    Mock Get-FileHash { [PSCustomObject]@{ Hash = [Convert]::ToHexString([Security.Cryptography.SHA256]::HashData([IO.File]::ReadAllBytes($LiteralPath))) } }
    Mock Get-FileHash { [PSCustomObject]@{ Hash = $script:hash.ToUpperInvariant() } } -ParameterFilter { $LiteralPath -like '*.msi' }
    Mock Get-AuthenticodeSignature {
      [PSCustomObject]@{ Status = $script:signatureStatus; SignerCertificate = [PSCustomObject]@{ Subject = $script:signer } }
    }
    Mock Start-Process {
      $script:installerArguments = $ArgumentList
      if ($script:installs) { $script:installed = '7.6.11 SHA: def' }
      [PSCustomObject]@{ ExitCode = $script:exitCode }
    }
  }

  It 'only defines a function when it is loaded' {
    $ast = [System.Management.Automation.Language.Parser]::ParseFile((Resolve-Path (Join-Path $PSScriptRoot '../../public/Update-PowerShellCore.ps1')).Path, [ref] $null, [ref] $null)
    $ast.EndBlock.Statements | Should -HaveCount 1
    $ast.EndBlock.Statements[0] | Should -BeOfType ([System.Management.Automation.Language.FunctionDefinitionAst])
  }

  It 'updates to the newest stable MSI of the installed line and closes no program' {
    $r = Update-PowerShellCore @common
    $r.Status | Should -Be 'Updated'
    $r.VersionAfter | Should -Be ([version] '7.6.11')
    $r.NewestRelease | Should -Be ([version] '7.7.1')
    $r.RestartNeeded | Should -BeTrue
    $r.ChangedFiles | Should -HaveCount 0
    $script:installerArguments | Should -Contain '/norestart'
    $script:installerArguments | Should -Contain 'MSIRESTARTMANAGERCONTROL=Disable'
  }

  It 'copies the profile first and names it when the installer changed it' {
    Mock Start-Process {
      Set-Content -LiteralPath $script:profileFile -Value 'replaced'
      $script:installed = '7.6.11 SHA: def'
      [PSCustomObject]@{ ExitCode = 0 }
    }
    $r = Update-PowerShellCore @common
    $r.ChangedFiles | Should -Be $script:profileFile
    $r.RestartNeeded | Should -BeFalse
    Get-ChildItem $script:common.OutputDirectory -Recurse -Filter 'profile.ps1' | Get-Content | Should -Be 'original'
  }

  It 'does nothing when the version is current' {
    $script:installed = '7.6.11 SHA: def'
    (Update-PowerShellCore @common).Status | Should -Be 'Current'
    Should -Invoke Invoke-WebRequest -Times 0 -Exactly
  }

  It 'installs the same version again with -Force' {
    $script:installed = '7.6.11 SHA: def'
    (Update-PowerShellCore @common -Force).Status | Should -Be 'Updated'
    Should -Invoke Start-Process -Times 1 -Exactly
  }

  It 'changes nothing with -WhatIf' {
    $r = Update-PowerShellCore @common -WhatIf
    $r.Status | Should -Be 'NotRun'
    $r.VersionTarget | Should -Be ([version] '7.6.11')
    Should -Invoke Invoke-WebRequest -Times 0 -Exactly
    Should -Invoke Start-Process -Times 0 -Exactly
    Test-Path $script:common.OutputDirectory | Should -BeFalse
  }

  It 'refuses a version outside the installed line' {
    { Update-PowerShellCore @common -Version '7.7.1' } | Should -Throw '*no MSI package*'
  }

  It 'does not install a package with a wrong hash' {
    Mock Get-FileHash { [PSCustomObject]@{ Hash = 'B' * 64 } } -ParameterFilter { $LiteralPath -like '*.msi' }
    { Update-PowerShellCore @common } | Should -Throw '*Wrong SHA-256*'
    Should -Invoke Start-Process -Times 0 -Exactly
  }

  It 'does not install a package without a valid Microsoft signature (<Status>, <Subject>)' -ForEach @(
    @{ Status = 'NotSigned'; Subject = 'CN=Microsoft Corporation, O=Microsoft Corporation, C=US' }
    @{ Status = 'Valid'; Subject = 'CN=Somebody, O=Somebody Else, C=US' }
  ) {
    $script:signatureStatus = $Status
    $script:signer = $Subject
    { Update-PowerShellCore @common } | Should -Throw '*no valid signature*'
    Should -Invoke Start-Process -Times 0 -Exactly
  }

  It 'reports an installer error with the log' {
    $script:exitCode = 1603
    { Update-PowerShellCore @common } | Should -Throw '*1603*Install.log*'
  }

  It 'does not report success when the version did not change' {
    $script:installs = $false
    { Update-PowerShellCore @common } | Should -Throw '*still 7.6.10*'
  }

  It 'refuses a preview version' {
    $script:installed = '7.7.0-preview.2 SHA: abc'
    { Update-PowerShellCore @common } | Should -Throw '*stable versions only*'
  }
}
