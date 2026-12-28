# AI assisted using Powershell.instructions.md as guidelines
#
# SC-0363. No test reaches GitHub or starts an installer: every outside call is mocked. A small
# .cmd file takes the place of pwsh.exe, because the function starts it to ask for the version.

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
    function Set-Pwsh([string] $Text) { Set-Content -LiteralPath $script:pwsh -Value "@echo $Text" }
  }

  BeforeEach {
    $script:exitCode = 3010
    $script:pwshAfter = 'PowerShell 7.6.11'
    $script:registered = '7.6.11.0'
    $script:log = 'Installation completed successfully.'
    $script:signer = 'CN=Microsoft Corporation, O=Microsoft Corporation, L=Redmond, S=Washington, C=US'
    $script:signatureStatus = 'Valid'
    $script:installerArguments = $null
    $script:folder = Join-Path $TestDrive ([guid]::NewGuid().ToString('N'))
    $script:pwsh = Join-Path $script:folder 'pwsh.cmd'
    $script:profileFile = Join-Path $script:folder 'profile.ps1'
    $null = New-Item -ItemType Directory -Path $script:folder
    Set-Content -LiteralPath $script:profileFile -Value 'original'
    Set-Pwsh 'PowerShell 7.6.10'
    $script:common = @{ PwshPath = $script:pwsh; OutputDirectory = (Join-Path $script:folder 'out'); Confirm = $false }

    Mock Write-PSFMessage { }
    # One object that holds the array, as Invoke-RestMethod returns it.
    Mock Invoke-RestMethod { , $script:releases }
    Mock Invoke-WebRequest { Set-Content -LiteralPath $OutFile -Value 'package' }
    # What the running PowerShell sees after the file was replaced: still the old version.
    Mock Get-Item { [PSCustomObject]@{ VersionInfo = [PSCustomObject]@{ ProductVersion = '7.6.10 SHA: abc' } } } -ParameterFilter { $LiteralPath -eq $script:pwsh }
    Mock Get-ItemProperty { [PSCustomObject]@{ AddToPath = '1' } } -ParameterFilter { $Path -like '*InstallerProperties' }
    Mock Get-ItemProperty {
      [PSCustomObject]@{ DisplayName = 'Another program'; DisplayVersion = '7.6.11.0' }
      if ($script:registered) { [PSCustomObject]@{ DisplayName = 'PowerShell 7-x64'; DisplayVersion = $script:registered } }
    } -ParameterFilter { $Path -like '*Uninstall*' }
    Mock Get-FileHash { [PSCustomObject]@{ Hash = [Convert]::ToHexString([Security.Cryptography.SHA256]::HashData([IO.File]::ReadAllBytes($LiteralPath))) } }
    Mock Get-FileHash { [PSCustomObject]@{ Hash = $script:hash.ToUpperInvariant() } } -ParameterFilter { $LiteralPath -like '*.msi' }
    Mock Get-AuthenticodeSignature {
      [PSCustomObject]@{ Status = $script:signatureStatus; SignerCertificate = [PSCustomObject]@{ Subject = $script:signer } }
    }
    Mock Start-Process {
      $script:installerArguments = $ArgumentList
      if ($script:pwshAfter) { Set-Pwsh $script:pwshAfter } else { Remove-Item -LiteralPath $script:pwsh }
      if ($script:log) { Set-Content -LiteralPath $ArgumentList[-1].Trim('"') -Value $script:log -Encoding unicode }
      [PSCustomObject]@{ ExitCode = $script:exitCode }
    }
  }

  It 'only defines a function when it is loaded' {
    $ast = [System.Management.Automation.Language.Parser]::ParseFile((Resolve-Path (Join-Path $PSScriptRoot '../../public/Update-PowerShellCore.ps1')).Path, [ref] $null, [ref] $null)
    $ast.EndBlock.Statements | Should -HaveCount 1
    $ast.EndBlock.Statements[0] | Should -BeOfType ([System.Management.Automation.Language.FunctionDefinitionAst])
  }

  It 'updates to the newest stable MSI of the installed line and asks the installer to close no program' {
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
      Set-Pwsh 'PowerShell 7.6.11'
      [PSCustomObject]@{ ExitCode = 0 }
    }
    $r = Update-PowerShellCore @common
    $r.ChangedFiles | Should -Be $script:profileFile
    Get-ChildItem $script:common.OutputDirectory -Recurse -Filter 'profile.ps1' | Get-Content | Should -Be 'original'
  }

  It 'does nothing when the version is current' {
    Set-Pwsh 'PowerShell 7.6.11'
    (Update-PowerShellCore @common).Status | Should -Be 'Current'
    Should -Invoke Invoke-WebRequest -Times 0 -Exactly
  }

  It 'installs the same version again with -Force' {
    Set-Pwsh 'PowerShell 7.6.11'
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

  It 'needs no restart when the code is 0 and no file was in use' {
    $script:exitCode = 0
    $r = Update-PowerShellCore @common
    $r.Status | Should -Be 'Updated'
    $r.RestartNeeded | Should -BeFalse
  }

  It 'needs a restart with code 0 when a file was in use (<Line>)' -ForEach @(
    @{ Line = 'Info 1603.The file C:\Program Files\PowerShell\7\pwsh.exe is being held in use by the following process: Name: pwsh, Id: 1.' }
    @{ Line = 'Info 1902.Scheduling reboot operation: Renaming file C:\Config.Msi\1.rbf to C:\Program Files\PowerShell\7\pwsh.exe. Must reboot to complete operation.' }
    @{ Line = 'Info 1903.Scheduling reboot operation: Deleting file C:\Config.Msi\1.rbf. Must reboot to complete operation.' }
  ) {
    $script:exitCode = 0
    $script:log = 'First line', $Line, 'Installation completed successfully.'
    $r = Update-PowerShellCore @common
    $r.Status | Should -Be 'Updated'
    $r.VersionAfter | Should -Be ([version] '7.6.11')
    $r.RestartNeeded | Should -BeTrue
  }

  It 'needs a restart when the installer wrote no log' {
    $script:exitCode = 0
    $script:log = $null
    (Update-PowerShellCore @common).RestartNeeded | Should -BeTrue
  }

  It 'asks for a restart, and reports no error, when Windows has the new version but pwsh.exe <Case>' -ForEach @(
    @{ Case = 'is still old'; After = 'PowerShell 7.6.10'; Expected = [version] '7.6.10' }
    @{ Case = 'does not start'; After = $null; Expected = $null }
  ) {
    $script:pwshAfter = $After
    $r = Update-PowerShellCore @common
    $r.Status | Should -Be 'RestartRequired'
    $r.RestartNeeded | Should -BeTrue
    $r.VersionAfter | Should -Be $Expected
    Should -Invoke Write-PSFMessage -Times 1 -Exactly -ParameterFilter { $Level -eq 'Warning' -and $Message -like '*Windows installed PowerShell 7.6.11*Restart Windows*' }
  }

  It 'reports a failure when <Case>' -ForEach @(
    @{ Case = 'nothing changed'; Code = 3010; After = 'PowerShell 7.6.10'; Registered = '7.6.10.0'; Expected = '*pwsh.exe is 7.6.10*registered in Windows: 7.6.10.0*Install.log*' }
    @{ Case = 'pwsh.exe is missing and nothing is registered'; Code = 3010; After = $null; Registered = $null; Expected = '*gives no version*registered in Windows: none*' }
    @{ Case = 'pwsh.exe is old although no file was in use'; Code = 0; After = 'PowerShell 7.6.10'; Registered = '7.6.11.0'; Expected = '*not installed correctly*7.6.10*' }
  ) {
    $script:exitCode = $Code
    $script:pwshAfter = $After
    $script:registered = $Registered
    { Update-PowerShellCore @common } | Should -Throw $Expected
  }

  It 'refuses a preview version' {
    Set-Pwsh 'PowerShell 7.7.0-preview.2'
    { Update-PowerShellCore @common } | Should -Throw '*stable versions only*'
  }
}
