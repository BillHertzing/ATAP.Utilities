# Module version choice and the update of existing tasks. Task Scheduler is replaced by an
# in-memory table, so no real task is read or changed.

BeforeAll {
  $moduleRoot = Split-Path (Split-Path $PSScriptRoot -Parent) -Parent
  . (Join-Path $moduleRoot 'public\Install-ProductionDatabaseBackupScheduledTasks.ps1')
  $script:moduleName = 'ATAP.Utilities.DatabaseManagement.Powershell'

  function New-FakeVersion([string]$Folder, [string]$Version, [string]$ManifestVersion = $Version, [string]$Prerelease, [switch]$NoCode) {
    $path = Join-Path $Folder $Version
    New-Item -ItemType Directory -Path $path -Force | Out-Null
    "@{ ModuleVersion = '$ManifestVersion'; RootModule = '$script:moduleName.psm1'; PrivateData = @{ PSData = @{ Prerelease = '$Prerelease' } } }" |
      Set-Content -LiteralPath (Join-Path $path "$script:moduleName.psd1")
    if (-not $NoCode) { Set-Content -LiteralPath (Join-Path $path "$script:moduleName.psm1") -Value '' }
  }
  function Get-Selected([string]$Folder, [string]$Minimum) {
    $text = Get-ProductionDatabaseBackupModuleSelection -MinimumModuleVersion $Minimum -ModuleFolder $Folder
    Split-Path (Split-Path (& ([scriptblock]::Create("$text`n`$manifest"))) -Parent) -Leaf
  }
  function Get-TaskXml([string]$Command, [string]$Start = '2026-09-12T01:20:00') {
    $encoded = [Convert]::ToBase64String([Text.Encoding]::Unicode.GetBytes($Command))
    @"
<?xml version="1.0" encoding="UTF-16"?>
<Task version="1.3" xmlns="http://schemas.microsoft.com/windows/2004/02/mit/task">
  <Principals><Principal id="Author"><UserId>S-1-5-21-1</UserId><LogonType>Password</LogonType></Principal></Principals>
  <Settings><StartWhenAvailable>true</StartWhenAvailable></Settings>
  <Triggers><CalendarTrigger><StartBoundary>$Start</StartBoundary></CalendarTrigger></Triggers>
  <Actions Context="Author"><Exec><Command>pwsh.exe</Command><Arguments>-EncodedCommand $encoded</Arguments></Exec></Actions>
</Task>
"@
  }
  function Get-StoredCommand([string]$Name) {
    $arguments = ([xml]$script:tasks[$Name]).Task.Actions.Exec.Arguments
    [Text.Encoding]::Unicode.GetString([Convert]::FromBase64String($arguments.Split(' ')[1]))
  }
}

Describe 'Newest installed version selection' -Tag 'Unit' {
  BeforeEach { $script:folder = Join-Path $TestDrive ([guid]::NewGuid().ToString('N')); New-Item -ItemType Directory $script:folder | Out-Null }

  It 'compares versions as numbers, not text' {
    '0.1.9', '0.1.30', '0.1.31', '0.1.4' | ForEach-Object { New-FakeVersion $script:folder $_ }
    Get-Selected $script:folder '0.1.9' | Should -BeExactly '0.1.31'
  }

  It 'skips a newer version that <Label>' -ForEach @(
    @{ Label = 'is a prerelease'; Arguments = @{ Prerelease = 'beta1' } }
    @{ Label = 'has no code file'; Arguments = @{ NoCode = $true } }
    @{ Label = 'names another version in its manifest'; Arguments = @{ ManifestVersion = '0.1.40' } }
  ) {
    New-FakeVersion $script:folder '0.1.30'
    New-FakeVersion $script:folder '0.1.31' @Arguments
    Get-Selected $script:folder '0.1.30' | Should -BeExactly '0.1.30'
  }

  It 'ignores folders that are not versions' {
    New-FakeVersion $script:folder '0.1.30'
    New-Item -ItemType Directory -Path (Join-Path $script:folder '0.1.31-old'), (Join-Path $script:folder 'zzz') | Out-Null
    Get-Selected $script:folder '0.1.30' | Should -BeExactly '0.1.30'
  }

  It 'throws when only older versions are installed' {
    New-FakeVersion $script:folder '0.1.29'
    { Get-Selected $script:folder '0.1.30' } | Should -Throw '*at or above 0.1.30*'
  }

  It 'throws when the module folder is missing' {
    { Get-Selected (Join-Path $script:folder 'none') '0.1.30' } | Should -Throw
  }

  It 'looks in the all-users folder under Program Files' {
    Get-ProductionDatabaseBackupModuleSelection -MinimumModuleVersion '0.1.30' |
      Should -BeLike "*'$([Environment]::GetFolderPath('ProgramFiles'))\PowerShell\Modules\$script:moduleName'*"
  }
}

Describe 'Install-ProductionDatabaseBackupScheduledTasks versions and update' -Tag 'Unit' {
  BeforeEach {
    $script:names = 'ATAPUtilities-Production-WeeklyFull', 'ATAPUtilities-Production-NightlyDifferential'
    $script:tasks = @{}
    $script:tasks[$script:names[0]] = Get-TaskXml (Get-ProductionDatabaseBackupTaskCommand -BackupType Full -ModuleVersion '0.1.24')
    $script:tasks[$script:names[1]] = Get-TaskXml (Get-ProductionDatabaseBackupTaskCommand -BackupType Differential -ModuleVersion '0.1.24')
    $script:account = 'SvcSQLServer'
    $script:state = 'Ready'
    $script:afterRegister = { param($xml) $xml }
    Mock Write-PSFMessage {}
    Mock Get-SecretATAP { 'unit-test-task-password' }
    Mock Get-Module { [pscustomobject]@{ Version = [version]'0.1.29' } }
    Mock Get-ScheduledTask { if ($script:tasks.ContainsKey("$TaskName")) { [pscustomobject]@{ Principal = [pscustomobject]@{ UserId = $script:account }; State = $script:state } } }
    Mock Export-ScheduledTask { $script:tasks["$TaskName"] }
    Mock Register-ScheduledTask { $script:tasks["$TaskName"] = if ($Xml) { & $script:afterRegister $Xml } else { 'installed' } }
    $script:record = Join-Path $TestDrive ([guid]::NewGuid().ToString('N'))
    $script:update = @{ UpdateExisting = $true; ExpectedCurrentModuleVersion = '0.1.24'; ModuleVersion = '0.1.29'; RecordDirectory = $script:record; Confirm = $false }
  }

  It 'generates exactly the command the live tasks hold for an exact version' {
    Get-ProductionDatabaseBackupTaskCommand -BackupType Differential -ModuleVersion '0.1.24' | Should -BeExactly (
      "Import-Module 'ATAP.Utilities.DatabaseManagement.Powershell' -RequiredVersion '0.1.24' -ErrorAction Stop`n" +
      "Invoke-SqlServerBackup -DatabaseName 'ATAPUtilities' -Environment 'Production' -SqlInstance 'localhost,50020' -BackupType 'Differential' -UseTrustedConnection -ProtectAndPublish -EncryptionSecretName 'dbEncryption.ATAPUtilities.Production' -TrustServerCertificate -Confirm:`$false")
  }

  It 'changes only the command of both tasks, and saves them before and after' {
    $result = @(Install-ProductionDatabaseBackupScheduledTasks @script:update)
    $result.Status | Should -Be @('Updated', 'Updated')
    foreach ($name in $script:names) {
      Get-StoredCommand $name | Should -BeLike "*-RequiredVersion '0.1.29'*"
      $script:tasks[$name] | Should -BeLike '*<StartBoundary>2026-09-12T01:20:00</StartBoundary>*'
    }
    Get-StoredCommand $script:names[0] | Should -BeLike "*-BackupType 'Full'*"
    Get-StoredCommand $script:names[1] | Should -BeLike "*-BackupType 'Differential'*"
    @(Get-ChildItem -LiteralPath $script:record -Filter '*-Before-*.xml') | Should -HaveCount 2
    @(Get-ChildItem -LiteralPath $script:record -Filter '*-After-*.xml') | Should -HaveCount 2
    (Get-ChildItem -LiteralPath $script:record | Get-Content -Raw) -join '' | Should -Not -Match 'unit-test-task-password'
    Should -Invoke Register-ScheduledTask -Times 2 -Exactly -ParameterFilter { $Force -and $User -eq "$env:COMPUTERNAME\SvcSQLServer" -and $Password -eq 'unit-test-task-password' }
  }

  It 'can move the tasks to the newest installed version and back' {
    Mock Get-ProductionDatabaseBackupModuleSelection { "`$manifest = 'selected by test'" }
    $script:update.Remove('ModuleVersion')
    $result = @(Install-ProductionDatabaseBackupScheduledTasks @script:update -UseNewestInstalledVersion -MinimumModuleVersion '0.1.30')
    $result.Status | Should -Be @('Updated', 'Updated')
    $result[0].ModuleVersion | Should -BeExactly 'newest installed, at least 0.1.30'
    Get-StoredCommand $script:names[1] | Should -BeLike "*selected by test*Import-Module `$manifest*"

    @(Install-ProductionDatabaseBackupScheduledTasks -UpdateExisting -ExpectedCurrentMinimumModuleVersion '0.1.30' -ModuleVersion '0.1.29' -RecordDirectory $script:record -Confirm:$false).Status |
      Should -Be @('Updated', 'Updated')
  }

  It 'changes nothing when <Label>' -ForEach @(
    @{ Label = 'a task holds another command'; Change = { $script:tasks[$script:names[1]] = Get-TaskXml 'something else' }; Message = '*does not contain the command expected*' }
    @{ Label = 'the stated version is wrong'; Change = { $script:update.ExpectedCurrentModuleVersion = '0.1.23' }; Message = '*does not contain the command expected*' }
    @{ Label = 'a task has a second action'; Change = { $script:tasks[$script:names[1]] = $script:tasks[$script:names[1]].Replace('</Exec>', '</Exec><Exec><Command>x.exe</Command></Exec>') }; Message = '*single encoded*' }
    @{ Label = 'a task runs as another account'; Change = { $script:account = 'SomeoneElse' }; Message = '*runs as*' }
    @{ Label = 'a task is running'; Change = { $script:state = 'Running' }; Message = '*is running*' }
    @{ Label = 'a task is missing'; Change = { $script:tasks.Remove($script:names[1]) }; Message = '*does not exist*' }
    @{ Label = 'the new version is not installed'; Change = { $script:update.ModuleVersion = '0.1.99' }; Message = '*is not installed*' }
  ) {
    . $Change
    { Install-ProductionDatabaseBackupScheduledTasks @script:update } | Should -Throw $Message
    Should -Invoke Register-ScheduledTask -Times 0 -Exactly
    Should -Invoke Get-SecretATAP -Times 0 -Exactly
  }

  It 'can be repeated after the second task could not be registered' {
    Mock Register-ScheduledTask { throw 'access denied' } -ParameterFilter { $TaskName -eq $script:names[1] }
    { Install-ProductionDatabaseBackupScheduledTasks @script:update } | Should -Throw '*access denied*'
    Mock Register-ScheduledTask { $script:tasks["$TaskName"] = $Xml } -ParameterFilter { $TaskName -eq $script:names[1] }
    @(Install-ProductionDatabaseBackupScheduledTasks @script:update).Status | Should -Be @('AlreadyCurrent', 'Updated')
    @(Install-ProductionDatabaseBackupScheduledTasks @script:update).Status | Should -Be @('AlreadyCurrent', 'AlreadyCurrent')
  }

  Context 'when an update leaves a wrong <Part>' -ForEach @(
    @{ Part = 'schedule'; Break = { param($xml) $xml.Replace('T01:20:00', 'T02:20:00') } }
    @{ Part = 'settings'; Break = { param($xml) $xml.Replace('<StartWhenAvailable>true', '<StartWhenAvailable>false') } }
    @{ Part = 'account'; Break = { param($xml) $xml.Replace('S-1-5-21-1', 'S-1-5-21-2') } }
  ) {
    BeforeEach {
      $script:afterRegister = $Break
      { Install-ProductionDatabaseBackupScheduledTasks @script:update } | Should -Throw '*not as expected after the update*'
      $script:afterRegister = { param($xml) $xml }
      $script:bad = $script:tasks[$script:names[0]]
    }

    It 'refuses the rerun and changes nothing' {
      { Install-ProductionDatabaseBackupScheduledTasks @script:update } | Should -Throw "*$($script:names[0])*differs from*in: $Part.*"
      Should -Invoke Register-ScheduledTask -Times 1 -Exactly
      $script:tasks[$script:names[0]] | Should -BeExactly $script:bad
    }

    It 'refuses it under WhatIf too' {
      $script:update.Remove('Confirm')
      { Install-ProductionDatabaseBackupScheduledTasks @script:update -WhatIf } | Should -Throw "*differs from*$Part*"
    }

    It 'does not accept the wrong definition as the start of an update to another version' {
      Mock Get-Module { [pscustomobject]@{ Version = [version]'0.1.30' } }
      $script:tasks[$script:names[1]] = Get-TaskXml (Get-ProductionDatabaseBackupTaskCommand -BackupType Differential -ModuleVersion '0.1.29')
      $script:update.ExpectedCurrentModuleVersion = '0.1.29'
      $script:update.ModuleVersion = '0.1.30'
      { Install-ProductionDatabaseBackupScheduledTasks @script:update } | Should -Throw "*differs from*$Part*"
      Should -Invoke Register-ScheduledTask -Times 1 -Exactly
    }

    It 'finishes once the task is corrected' {
      $script:tasks[$script:names[0]] = Get-TaskXml (Get-ProductionDatabaseBackupTaskCommand -BackupType Full -ModuleVersion '0.1.29')
      @(Install-ProductionDatabaseBackupScheduledTasks @script:update).Status | Should -Be @('AlreadyCurrent', 'Updated')
    }
  }

  It 'says so when there is no saved definition to compare with' {
    $script:tasks[$script:names[0]] = Get-TaskXml (Get-ProductionDatabaseBackupTaskCommand -BackupType Full -ModuleVersion '0.1.29')
    @(Install-ProductionDatabaseBackupScheduledTasks @script:update).Status | Should -Be @('CurrentNotCompared', 'Updated')
    Should -Invoke Write-PSFMessage -Times 1 -Exactly -ParameterFilter { $Level -eq 'Warning' -and $Message -like "*$($script:names[0])*were not compared*" }
  }

  It 'warns about a disabled <What>, keeps it disabled and says so in the result' -ForEach @(
    @{ What = 'task'; Old = '<StartWhenAvailable>'; New = '<Enabled>false</Enabled><StartWhenAvailable>' }
    @{ What = 'schedule'; Old = '<StartBoundary>'; New = '<Enabled>false</Enabled><StartBoundary>' }
  ) {
    $script:tasks[$script:names[1]] = $script:tasks[$script:names[1]].Replace($Old, $New)
    $result = @(Install-ProductionDatabaseBackupScheduledTasks @script:update)
    $result.Status | Should -Be @('Updated', 'Updated')
    $result.Enabled | Should -Be @($true, $false)
    $script:tasks[$script:names[1]] | Should -BeLike '*<Enabled>false</Enabled>*'
    Should -Invoke Write-PSFMessage -Times 1 -Exactly -ParameterFilter { $Level -eq 'Warning' -and $Message -like '*disabled*' }
    Should -Invoke Write-PSFMessage -Times 1 -Exactly -ParameterFilter { $Level -eq 'Warning' -and $Message -like "*$($script:names[1])*disabled*" }
  }

  It 'warns and shows schedule and account when a version change has nothing to compare with (<Mode>)' -ForEach @(
    @{ Mode = 'update'; Extra = @{ Confirm = $false }; Status = 'Updated' }
    @{ Mode = 'WhatIf'; Extra = @{ WhatIf = $true }; Status = 'WhatIf' }
  ) {
    $weekly = { param($days) '<ScheduleByWeek><WeeksInterval>1</WeeksInterval><DaysOfWeek>' + (($days | ForEach-Object { "<$_ />" }) -join '') + '</DaysOfWeek></ScheduleByWeek></CalendarTrigger>' }
    $script:tasks[$script:names[0]] = $script:tasks[$script:names[0]].Replace('T01:20:00', 'T03:45:00').Replace('</CalendarTrigger>', (& $weekly 'Sunday'))
    $script:tasks[$script:names[1]] = $script:tasks[$script:names[1]].Replace('</CalendarTrigger>', (& $weekly 'Monday', 'Tuesday'))
    $script:update.Remove('Confirm')
    $result = @(Install-ProductionDatabaseBackupScheduledTasks @script:update @Extra)
    $result.Status | Should -Be @($Status, $Status)
    $result.Schedule | Should -Be @('Sunday at 03:45', 'Monday, Tuesday at 01:20')
    $result.Account | Should -Be @('SvcSQLServer', 'SvcSQLServer')
    Should -Invoke Write-PSFMessage -Times 2 -Exactly -ParameterFilter { $Level -eq 'Warning' }
    Should -Invoke Write-PSFMessage -Times 1 -Exactly -ParameterFilter { $Level -eq 'Warning' -and $Message -like "*$($script:names[0])*were not compared*Sunday at 03:45, as SvcSQLServer*" }
  }

  It 'warns only for the task that has no saved definition' {
    Install-ProductionDatabaseBackupScheduledTasks @script:update | Out-Null
    Remove-Item -Path (Join-Path $script:record "$($script:names[1])-Before-*.xml")
    @(Install-ProductionDatabaseBackupScheduledTasks @script:update).Status | Should -Be @('AlreadyCurrent', 'CurrentNotCompared')
    # The first run warned for both tasks, the second only for the one without a file.
    Should -Invoke Write-PSFMessage -Times 1 -Exactly -ParameterFilter { $Level -eq 'Warning' -and $Message -like "*$($script:names[0])*were not compared*" }
    Should -Invoke Write-PSFMessage -Times 2 -Exactly -ParameterFilter { $Level -eq 'Warning' -and $Message -like "*$($script:names[1])*were not compared*" }
  }

  It 'shows a start time with a UTC offset as the local time on the start date' {
    $script:tasks[$script:names[0]] = $script:tasks[$script:names[0]].Replace('T01:20:00', 'T01:20:00-07:00')
    $expected = [datetimeoffset]::new(2026, 9, 12, 1, 20, 0, [timespan]::FromHours(-7)).LocalDateTime.ToString('HH:mm')
    @(Install-ProductionDatabaseBackupScheduledTasks @script:update)[0].Schedule | Should -BeExactly "CalendarTrigger at $expected"
  }

  It 'gives no warning for enabled tasks that match their saved definitions' {
    Install-ProductionDatabaseBackupScheduledTasks @script:update | Out-Null
    $result = @(Install-ProductionDatabaseBackupScheduledTasks @script:update)
    $result.Enabled | Should -Be @($true, $true)
    $result.Status | Should -Be @('AlreadyCurrent', 'AlreadyCurrent')
    # Only the first run warned, because the folder was still empty.
    Should -Invoke Write-PSFMessage -Times 2 -Exactly -ParameterFilter { $Level -eq 'Warning' }
  }
  It 'changes and saves nothing under WhatIf, and resolves no password' {
    $script:update.Remove('Confirm')
    @(Install-ProductionDatabaseBackupScheduledTasks @script:update -WhatIf).Status | Should -Be @('WhatIf', 'WhatIf')
    Should -Invoke Register-ScheduledTask -Times 0 -Exactly
    Should -Invoke Get-SecretATAP -Times 0 -Exactly
    Test-Path -LiteralPath $script:record | Should -BeFalse
  }

  It 'still refuses to install over existing tasks' {
    { Install-ProductionDatabaseBackupScheduledTasks -ModuleVersion '0.1.29' -Confirm:$false } | Should -Throw '*already exists*'
  }

  It 'installs exact-version tasks unless told otherwise' {
    $script:tasks.Clear()
    $script:written = [Collections.Generic.List[string]]::new()
    Mock Register-ScheduledTask { $script:written.Add([string]$Action[0].Arguments) }
    $result = @(Install-ProductionDatabaseBackupScheduledTasks -ModuleVersion '0.1.29' -Confirm:$false)
    $result.ModuleVersion | Should -Be @('0.1.29', '0.1.29')
    $text = [Text.Encoding]::Unicode.GetString([Convert]::FromBase64String($script:written[0].Split(' ')[1]))
    $text | Should -BeExactly (Get-ProductionDatabaseBackupTaskCommand -BackupType Full -ModuleVersion '0.1.29')
  }

  It 'asks for a version when run from source without one' {
    $script:tasks.Clear()
    { Install-ProductionDatabaseBackupScheduledTasks -Confirm:$false } | Should -Throw '*State -ModuleVersion*'
  }

  It 'refuses <Label>' -ForEach @(
    @{ Label = 'both version choices'; Arguments = @{ ModuleVersion = '0.1.29'; UseNewestInstalledVersion = $true; MinimumModuleVersion = '0.1.29' } }
    @{ Label = 'newest without a minimum'; Arguments = @{ UseNewestInstalledVersion = $true } }
    @{ Label = 'a minimum without newest'; Arguments = @{ MinimumModuleVersion = '0.1.29' } }
    @{ Label = 'an update without the current version'; Arguments = @{ UpdateExisting = $true; ModuleVersion = '0.1.29'; RecordDirectory = 'x' } }
    @{ Label = 'an update without a record folder'; Arguments = @{ UpdateExisting = $true; ModuleVersion = '0.1.29'; ExpectedCurrentModuleVersion = '0.1.24' } }
    @{ Label = 'an update with a new start time'; Arguments = @{ UpdateExisting = $true; ModuleVersion = '0.1.29'; ExpectedCurrentModuleVersion = '0.1.24'; RecordDirectory = 'x'; StartTime = [datetime]'2026-01-01' } }
    @{ Label = 'update details without an update'; Arguments = @{ ModuleVersion = '0.1.29'; ExpectedCurrentModuleVersion = '0.1.24' } }
  ) {
    { Install-ProductionDatabaseBackupScheduledTasks @Arguments -WhatIf } | Should -Throw
    Should -Invoke Register-ScheduledTask -Times 0 -Exactly
  }
}
