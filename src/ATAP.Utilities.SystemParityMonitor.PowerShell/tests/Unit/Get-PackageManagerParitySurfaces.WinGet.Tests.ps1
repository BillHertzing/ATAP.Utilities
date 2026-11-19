#Requires -Modules @{ModuleName='Pester';ModuleVersion='6.2.0'}

BeforeAll {
  $privateRoot = Join-Path $PSScriptRoot '../../private'
  function Write-ParityMessage { param($FunctionName, $ModuleName, $Level, $Message) }
  function Invoke-ParityNativeCommand { param($Command, $ArgumentList) throw 'Unexpected native execution' }
  function Read-TestWinGetPackages { [CmdletBinding()] param($Source) throw 'Unmocked WinGet client' }
  . (Join-Path $privateRoot 'ConvertTo-ParityPackageName.ps1')
  . (Join-Path $privateRoot 'ConvertTo-ParityWinGetSurfaces.ps1')
  . (Join-Path $privateRoot 'Get-WinGetParitySurfaces.ps1')
  . (Join-Path $privateRoot 'Get-PackageManagerParitySurfaces.ps1')
}

Describe 'WinGet inventory normalization' -Tag Unit, WinGetPreparation {
  It 'orders numeric versions rather than strings and emits deduplicated Installed rows' {
    $rows = @(ConvertTo-ParityWinGetSurfaces -Source fixture -Packages @(
      @{ Id = 'SQLite.SQLite'; Version = '3.9.0' },
      @{ Id = 'SQLite.SQLite'; Version = '3.54.1' },
      @{ Id = 'SQLite.SQLite'; Version = '3.54.1' },
      @{ Id = 'PDQ.PDQInventory'; Version = '19.6.30.0' }
    ))
    ($rows | Where-Object Item -EQ 'Machine/WinGet/sqlite-sqlite').Value | Should -Be '3.54.1'
    ($rows | Where-Object Item -EQ 'Machine/WinGet/sqlite-sqlite/Installed').Value | Should -Be '3.9.0;3.54.1'
    ($rows | Where-Object Item -EQ 'Machine/WinGet/pdq-pdqinventory').Value | Should -Be '19.6.30.0'
    ($rows | Where-Object Category -EQ PackageManagerStatus).Value | Should -Be 'Available;PackageCount=2'
  }

  It 'orders prereleases before releases and supports four-component versions' {
    $rows = @(ConvertTo-ParityWinGetSurfaces -Source fixture -Packages @(
      @{ Id = 'Vendor.App'; Version = '1.2.3-preview.10' },
      @{ Id = 'Vendor.App'; Version = '1.2.3-preview.2' },
      @{ Id = 'Vendor.App'; Version = '1.2.3' },
      @{ Id = 'Vendor.App'; Version = '1.2.3.1' }
    ))
    ($rows | Where-Object Item -EQ 'Machine/WinGet/vendor-app/Installed').Value |
      Should -Be '1.2.3-preview.2;1.2.3-preview.10;1.2.3;1.2.3.1'
  }

  It 'reports a genuine empty inventory explicitly' {
    $rows = @(ConvertTo-ParityWinGetSurfaces -Source fixture -Packages @())
    $rows | Should -HaveCount 1
    $rows[0].Value | Should -Be 'Available;PackageCount=0'
  }

  It 'rejects normalized identifier collisions' {
    { ConvertTo-ParityWinGetSurfaces -Source fixture -Packages @(
      @{ Id = 'Vendor.App'; Version = '1.0' }, @{ Id = 'Vendor-App'; Version = '2.0' }
    ) } | Should -Throw '*same journal key*'
  }

  It 'refuses missing/unknown versions rather than manufacturing a successful inventory' -ForEach @(
    @{ Version = '' }, @{ Version = 'Unknown' }, @{ Version = '<unknown>' }, @{ Version = "1.0`n2.0" }
  ) {
    { ConvertTo-ParityWinGetSurfaces -Source fixture -Packages @(@{ Id = 'SQLite.SQLite'; Version = $Version }) } | Should -Throw
  }

  It 'does not claim a newest version for unorderable distinct version strings' {
    { ConvertTo-ParityWinGetSurfaces -Source fixture -Packages @(
      @{ Id = 'Vendor.App'; Version = 'release-one' }, @{ Id = 'Vendor.App'; Version = 'release-two' }
    ) } | Should -Throw
  }
}

Describe 'WinGet client and export collection' -Tag Unit, WinGetPreparation {
  BeforeEach {
    Mock Write-ParityMessage { }
    Mock Get-Command { $null }
    Mock Get-ChildItem { throw 'Unexpected WindowsApps read' }
    Mock Get-AuthenticodeSignature { throw 'Unexpected signature query' }
    Mock New-Item { throw 'Unexpected export write' }
    Mock Get-Item { throw 'Unexpected file read' }
    Mock Get-Content { throw 'Unexpected export read' }
    Mock Invoke-ParityNativeCommand { throw 'Unexpected native execution' }
    Mock New-Object { throw 'Unexpected process construction' } -ParameterFilter { $TypeName -eq 'System.Diagnostics.Process' }
    Mock Set-Content { throw 'Unexpected diagnostic write' }
    Mock Read-TestWinGetPackages { throw 'Unexpected client query' }
    $script:exportRoot = 'D:\ATAPArtifacts\_generated\WinGet-Test'
  }

  It 'prefers the module and reads InstalledVersion, never the available version' {
    Mock Get-Command { { [CmdletBinding()] param($Source) Read-TestWinGetPackages -Source $Source } } -ParameterFilter { $Name -eq 'Microsoft.WinGet.Client\Get-WinGetPackage' }
    Mock Read-TestWinGetPackages { [pscustomobject]@{ Id = 'SQLite.SQLite'; InstalledVersion = '3.54.1'; Version = '99.0.0' } }
    $rows = @(Get-WinGetParitySurfaces -ExportRoot $exportRoot)
    ($rows | Where-Object Item -EQ 'Machine/WinGet/sqlite-sqlite').Value | Should -Be '3.54.1'
    Should -Invoke Read-TestWinGetPackages -Times 1 -Exactly -ParameterFilter { $Source -eq 'winget' }
    Should -Invoke Get-ChildItem -Times 0 -Exactly
    Should -Invoke Invoke-ParityNativeCommand -Times 0 -Exactly
    Should -Invoke New-Item -Times 0 -Exactly
  }

  It 'retains module access errors as AuditError without falling through to native execution' {
    Mock Get-Command { { [CmdletBinding()] param($Source) Read-TestWinGetPackages -Source $Source } } -ParameterFilter { $Name -eq 'Microsoft.WinGet.Client\Get-WinGetPackage' }
    Mock Read-TestWinGetPackages { throw 'synthetic access refusal' }
    $rows = @(Get-WinGetParitySurfaces -ExportRoot $exportRoot)
    $rows | Should -HaveCount 1
    $rows[0].Value | Should -BeLike 'AuditError=*synthetic access refusal*'
    Should -Invoke Get-ChildItem -Times 0 -Exactly
    Should -Invoke Invoke-ParityNativeCommand -Times 0 -Exactly
  }

  It 'returns not-installed only when no module and no candidate are present' {
    Mock Get-ChildItem { @() }
    $rows = @(Get-WinGetParitySurfaces -ExportRoot $exportRoot)
    $rows[0].Value | Should -Be '<not-installed>'
    Should -Invoke Invoke-ParityNativeCommand -Times 0 -Exactly
  }

  It 'reports denied WindowsApps enumeration as AuditError' {
    Mock Get-ChildItem { throw [UnauthorizedAccessException]::new('denied') }
    (Get-WinGetParitySurfaces -ExportRoot $exportRoot).Value | Should -BeLike 'AuditError=*'
    Should -Invoke Invoke-ParityNativeCommand -Times 0 -Exactly
  }

  Context 'signed explicit binary fallback' {
    BeforeEach {
      Mock Get-ChildItem {
        @(
          [pscustomobject]@{ Name = 'Microsoft.DesktopAppInstaller_1.9.0.0_x64__8wekyb3d8bbwe'; FullName = 'C:\Program Files\WindowsApps\Microsoft.DesktopAppInstaller_1.9.0.0_x64__8wekyb3d8bbwe' },
          [pscustomobject]@{ Name = 'Microsoft.DesktopAppInstaller_1.10.0.0_x64__8wekyb3d8bbwe'; FullName = 'C:\Program Files\WindowsApps\Microsoft.DesktopAppInstaller_1.10.0.0_x64__8wekyb3d8bbwe' }
        )
      }
      Mock Get-AuthenticodeSignature { [pscustomobject]@{ Status = 'Valid'; SignerCertificate = [pscustomobject]@{ Subject = 'CN=Microsoft Corporation, O=Microsoft Corporation, C=US' } } }
      Mock New-Item { }
      $script:processState = [pscustomobject]@{
        Events = [Collections.Generic.List[string]]::new()
        WaitMilliseconds = [Collections.Generic.List[int]]::new()
        WaitResults = [Collections.Generic.Queue[bool]]::new()
        StopCalls = 0; StopTree = $false; StopThrows = $false; Disposed = $false
      }
      $script:processState.WaitResults.Enqueue($true)
      $stdoutReader = [pscustomobject]@{ State = $script:processState; StreamName = 'stdout'; ReadTask = [Threading.Tasks.Task]::FromResult[string]('stdout notice') }
      $stderrReader = [pscustomobject]@{ State = $script:processState; StreamName = 'stderr'; ReadTask = [Threading.Tasks.Task]::FromResult[string]('stderr notice') }
      foreach ($reader in @($stdoutReader, $stderrReader)) {
        $reader | Add-Member -MemberType ScriptMethod -Name ReadToEndAsync -Value { $this.State.Events.Add($this.StreamName); $this.ReadTask }
      }
      $script:exportProcess = [pscustomobject]@{ StartInfo = $null; Id = 424242; ExitCode = 0; State = $script:processState; StandardOutput = $stdoutReader; StandardError = $stderrReader }
      $script:exportProcess | Add-Member -MemberType ScriptMethod -Name Start -Value { $this.State.Events.Add('start'); $true }
      $script:exportProcess | Add-Member -MemberType ScriptMethod -Name WaitForExit -Value {
        param([int]$Milliseconds)
        $this.State.Events.Add('wait'); $this.State.WaitMilliseconds.Add($Milliseconds)
        if ($this.State.WaitResults.Count -gt 0) { return $this.State.WaitResults.Dequeue() }
        $true
      }
      $script:exportProcess | Add-Member -MemberType ScriptMethod -Name Kill -Value {
        param([bool]$Tree)
        $this.State.Events.Add('stop'); $this.State.StopCalls++; $this.State.StopTree = $Tree
        if ($this.State.StopThrows) { throw 'synthetic stop failure' }
      }
      $script:exportProcess | Add-Member -MemberType ScriptMethod -Name Dispose -Value { $this.State.Disposed = $true }
      Mock New-Object { $script:exportProcess } -ParameterFilter { $TypeName -eq 'System.Diagnostics.Process' }
      $script:exportDiagnostic = $null
      Mock Set-Content { $script:exportDiagnostic = ($Value -join [Environment]::NewLine) | ConvertFrom-Json }
      Mock Get-Item { [pscustomobject]@{ Length = 400 } }
      Mock Get-Content { '{"Sources":[{"SourceDetails":{"Name":"winget"},"Packages":[{"PackageIdentifier":"SQLite.SQLite","Version":"3.54.1"},{"PackageIdentifier":"PDQ.PDQInventory","Version":"19.6.30.0"}]}]}' }
    }

    It 'selects the newest signed binary numerically and parses only the export file' {
      $rows = @(Get-WinGetParitySurfaces -ExportRoot $exportRoot)
      ($rows | Where-Object Item -EQ 'Machine/WinGet/sqlite-sqlite').Value | Should -Be '3.54.1'
      ($rows | Where-Object Item -EQ 'Machine/WinGet/pdq-pdqinventory').Value | Should -Be '19.6.30.0'
      $exportProcess.StartInfo.FileName | Should -BeLike '*_1.10.0.0_*\winget.exe'
      ($exportProcess.StartInfo.ArgumentList -join ' ') | Should -BeLike 'export --source winget --include-versions --output *Installed.json --disable-interactivity'
      $exportProcess.StartInfo.ArgumentList | Should -Not -Contain '--accept-source-agreements'
      @($processState.Events)[0..3] -join ',' | Should -Be 'start,stdout,stderr,wait'
      $exportDiagnostic.Stdout | Should -Be 'stdout notice'
      $exportDiagnostic.Stderr | Should -Be 'stderr notice'
      $processState.Disposed | Should -BeTrue
      Should -Invoke New-Object -Times 1 -Exactly -ParameterFilter { $TypeName -eq 'System.Diagnostics.Process' }
      Should -Invoke Invoke-ParityNativeCommand -Times 0 -Exactly
      Should -Invoke Get-Command -Times 0 -Exactly -ParameterFilter { $Name -in @('winget', 'winget.exe') }
    }

    It 'refuses invalid signatures before writing an export' {
      Mock Get-AuthenticodeSignature { [pscustomobject]@{ Status = 'HashMismatch'; SignerCertificate = $null } }
      (Get-WinGetParitySurfaces -ExportRoot $exportRoot).Value | Should -BeLike 'AuditError=*'
      Should -Invoke New-Item -Times 0 -Exactly
      Should -Invoke Invoke-ParityNativeCommand -Times 0 -Exactly
    }

    It 'retains a nonzero export result as AuditError without reading a possibly stale file' {
      $script:exportProcess.ExitCode = 5
      (Get-WinGetParitySurfaces -ExportRoot $exportRoot).Value | Should -BeLike 'AuditError=*exit code 5*'
      Should -Invoke Get-Content -Times 0 -Exactly
    }

    It 'rejects malformed export data' -ForEach @(
      @{ Json = 'not JSON' }, @{ Json = '{}' }, @{ Json = '{"Sources":null}' },
      @{ Json = '{"Sources":[{"SourceDetails":{"Name":"msstore"},"Packages":[]}]}' },
      @{ Json = '{"Sources":[{"SourceDetails":{"Name":"winget"},"Packages":[{"PackageIdentifier":"SQLite.SQLite"}]}]}' }
    ) {
      Mock Get-Content { $Json }.GetNewClosure()
      $rows = @(Get-WinGetParitySurfaces -ExportRoot $exportRoot)
      $rows | Should -HaveCount 1
      $rows[0].Value | Should -BeLike 'AuditError=*'
    }

    It 'requires absolute generated scratch paths before native execution' {
      (Get-WinGetParitySurfaces -ExportRoot 'relative').Value | Should -BeLike 'AuditError=*'
      Should -Invoke New-Item -Times 0 -Exactly
      Should -Invoke Invoke-ParityNativeCommand -Times 0 -Exactly
      Should -Invoke New-Object -Times 0 -Exactly -ParameterFilter { $TypeName -eq 'System.Diagnostics.Process' }
      Should -Invoke Set-Content -Times 0 -Exactly
    }

    It 'bounds timeout cleanup even when the owned process does not exit' {
      $processState.WaitResults.Clear()
      $processState.WaitResults.Enqueue($false); $processState.WaitResults.Enqueue($false)
      $processState.StopThrows = $true
      $rows = @(Get-WinGetParitySurfaces -ExportRoot $exportRoot -ExportTimeoutSeconds 1)
      $rows | Should -HaveCount 1
      $rows[0].Value | Should -Be 'AuditError=WinGetExportTimeout;LimitSeconds=1'
      ($processState.WaitMilliseconds -join ',') | Should -Be '1000,2000'
      $processState.StopCalls | Should -Be 1
      $processState.StopTree | Should -BeTrue
      $processState.Disposed | Should -BeTrue
      $exportDiagnostic.TimedOut | Should -BeTrue
      $exportDiagnostic.OwnedProcessId | Should -Be 424242
      $exportDiagnostic.TerminalObserved | Should -BeFalse
      $exportDiagnostic.CleanupFailure | Should -Not -BeNullOrEmpty
      Should -Invoke Get-Content -Times 0 -Exactly
    }

    It 'retains timeout refusal even if the owned tree exits during cleanup' {
      $processState.WaitResults.Clear()
      $processState.WaitResults.Enqueue($false); $processState.WaitResults.Enqueue($true)
      (Get-WinGetParitySurfaces -ExportRoot $exportRoot -ExportTimeoutSeconds 1).Value | Should -Be 'AuditError=WinGetExportTimeout;LimitSeconds=1'
      $exportDiagnostic.TerminalObserved | Should -BeTrue
      $exportDiagnostic.OwnedTreeStopAttempted | Should -BeTrue
      $processState.StopCalls | Should -Be 1
      Should -Invoke Get-Content -Times 0 -Exactly
    }

    It 'rejects non-string export fields before coercion' -ForEach @(
      @{ PackageJson = '{"PackageIdentifier":true,"Version":"1.0"}' },
      @{ PackageJson = '{"PackageIdentifier":42,"Version":"1.0"}' },
      @{ PackageJson = '{"PackageIdentifier":["SQLite.SQLite"],"Version":"1.0"}' },
      @{ PackageJson = '{"PackageIdentifier":{},"Version":"1.0"}' },
      @{ PackageJson = '{"PackageIdentifier":null,"Version":"1.0"}' },
      @{ PackageJson = '{"PackageIdentifier":"SQLite.SQLite","Version":true}' },
      @{ PackageJson = '{"PackageIdentifier":"SQLite.SQLite","Version":42}' },
      @{ PackageJson = '{"PackageIdentifier":"SQLite.SQLite","Version":["1.0"]}' },
      @{ PackageJson = '{"PackageIdentifier":"SQLite.SQLite","Version":{}}' },
      @{ PackageJson = '{"PackageIdentifier":"SQLite.SQLite","Version":null}' }
    ) {
      Mock Get-Content { '{"Sources":[{"SourceDetails":{"Name":"winget"},"Packages":[' + $PackageJson + ']}]}' }.GetNewClosure()
      $rows = @(Get-WinGetParitySurfaces -ExportRoot $exportRoot)
      $rows | Should -HaveCount 1
      $rows[0].Value | Should -BeLike 'AuditError=*scalar strings*'
    }

    It 'continues to accept a single genuine opaque version string' {
      Mock Get-Content { '{"Sources":[{"SourceDetails":{"Name":"winget"},"Packages":[{"PackageIdentifier":"Vendor.App","Version":"stable-channel"}]}]}' }
      $rows = @(Get-WinGetParitySurfaces -ExportRoot $exportRoot)
      ($rows | Where-Object Item -EQ 'Machine/WinGet/vendor-app').Value | Should -Be 'stable-channel'
      ($rows | Where-Object Category -EQ PackageManagerStatus).Value | Should -Be 'Available;PackageCount=1'
    }

    It 'rejects canonical path escapes and sibling prefixes before any writes' -ForEach @(
      @{ Root = 'D:\ATAPArtifacts\_generated\..\WinGetOutside' },
      @{ Root = 'D:\ATAPArtifacts\_generated\..\_generated-sibling\WinGet' },
      @{ Root = 'D:\ATAPArtifacts\_generated-sibling\WinGet' }
    ) {
      (Get-WinGetParitySurfaces -ExportRoot $Root).Value | Should -BeLike 'AuditError=*'
      Should -Invoke New-Item -Times 0 -Exactly
      Should -Invoke New-Object -Times 0 -Exactly -ParameterFilter { $TypeName -eq 'System.Diagnostics.Process' }
      Should -Invoke Set-Content -Times 0 -Exactly
    }

    It 'uses the canonical accepted root for all export paths' {
      $rows = @(Get-WinGetParitySurfaces -ExportRoot 'D:\ATAPArtifacts\_generated\Nested\..\Canonical')
      ($rows | Where-Object Category -EQ PackageManagerStatus).Value | Should -Be 'Available;PackageCount=2'
      Should -Invoke New-Item -Times 1 -Exactly -ParameterFilter { $Path -eq 'D:\ATAPArtifacts\_generated\Canonical' }
      Should -Invoke New-Item -Times 0 -Exactly -ParameterFilter { $Path -like '*\..\*' }
      ($exportProcess.StartInfo.ArgumentList -join ' ') | Should -BeLike '*D:\ATAPArtifacts\_generated\Canonical\*\Installed.json*'
    }
  }
}

Describe 'Package inventory integration' -Tag Unit, WinGetPreparation {
  It 'validates profile identities before collecting any manager inventory' {
    Mock Write-ParityMessage { }
    Mock Get-WinGetParitySurfaces { throw 'Unexpected WinGet collection' }
    { Get-PackageManagerParitySurfaces -HostName fixture -PackageManagerProfiles @(@{ Identity = '' }) } | Should -Throw '*non-empty Identity*'
    Should -Invoke Get-WinGetParitySurfaces -Times 0 -Exactly
  }

  It 'includes the WinGet status and package rows in the existing package collector' {
    Mock Write-ParityMessage { }
    Mock Get-Command { $null }
    Mock Get-WinGetParitySurfaces {
      ConvertTo-ParityWinGetSurfaces -Source fixture -Packages @(@{ Id = 'SQLite.SQLite'; Version = '3.54.1' })
    }
    $rows = @(Get-PackageManagerParitySurfaces -HostName fixture -WinGetExportRoot 'D:\ATAPArtifacts\_generated\WinGet-Test')
    @($rows | Where-Object Item -Like 'Machine/WinGet*') | Should -HaveCount 3
    Should -Invoke Get-WinGetParitySurfaces -Times 1 -Exactly
  }
}
