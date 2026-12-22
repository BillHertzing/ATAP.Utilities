function Get-ProductionDatabaseBackupModuleSelection {
  <#
  .SYNOPSIS
    Returns PowerShell text that puts the newest usable module manifest path in $manifest.

  .DESCRIPTION
    Internal helper of Install-ProductionDatabaseBackupScheduledTasks. The task runs this
    text before the module is loaded, so it must stand alone. It looks only in the given
    folder, ignores versions below the minimum, prerelease versions and incomplete folders,
    takes the highest version left, and throws when there is none.
  #>
  [CmdletBinding()]
  [OutputType([string])]
  param(
    [Parameter(Mandatory)][ValidatePattern('^\d+\.\d+\.\d+$')][string] $MinimumModuleVersion,
    [string] $ModuleFolder = (Join-Path ([Environment]::GetFolderPath('ProgramFiles')) 'PowerShell\Modules\ATAP.Utilities.DatabaseManagement.Powershell')
  )
  process {
    $quotedFolder = $ModuleFolder.Replace("'", "''")
    @"
`$ErrorActionPreference = 'Stop'
`$manifest = Get-ChildItem -LiteralPath '$quotedFolder' -Directory |
  Where-Object { `$_.Name -match '^\d+\.\d+\.\d+$' -and [version]`$_.Name -ge [version]'$MinimumModuleVersion' } |
  Sort-Object { [version]`$_.Name } -Descending |
  Where-Object {
    `$base = Join-Path `$_.FullName 'ATAP.Utilities.DatabaseManagement.Powershell'
    if (-not (Test-Path -LiteralPath "`$base.psd1") -or -not (Test-Path -LiteralPath "`$base.psm1")) { return `$false }
    `$data = Import-PowerShellDataFile -LiteralPath "`$base.psd1"
    `$data.ModuleVersion -eq `$_.Name -and -not `$data.PrivateData.PSData.Prerelease
  } |
  Select-Object -First 1 |
  ForEach-Object { Join-Path `$_.FullName 'ATAP.Utilities.DatabaseManagement.Powershell.psd1' }
if (-not `$manifest) { throw 'No installed version of ATAP.Utilities.DatabaseManagement.Powershell at or above $MinimumModuleVersion was found.' }
"@.Replace("`r`n", "`n")
  }
}

function Get-ProductionDatabaseBackupTaskCommand {
  <#
  .SYNOPSIS
    Returns the PowerShell text that one backup task runs.

  .DESCRIPTION
    Internal helper of Install-ProductionDatabaseBackupScheduledTasks. Used both to write a
    task and to recognize one that is already installed.
  #>
  [CmdletBinding(DefaultParameterSetName = 'Exact')]
  [OutputType([string])]
  param(
    [Parameter(Mandatory)][ValidateSet('Full', 'Differential')][string] $BackupType,
    [Parameter(Mandatory, ParameterSetName = 'Exact')][string] $ModuleVersion,
    [Parameter(Mandatory, ParameterSetName = 'Newest')][string] $MinimumModuleVersion
  )
  process {
    $import = if ($PSCmdlet.ParameterSetName -eq 'Exact') {
      "Import-Module 'ATAP.Utilities.DatabaseManagement.Powershell' -RequiredVersion '$ModuleVersion' -ErrorAction Stop"
    }
    else {
      "$(Get-ProductionDatabaseBackupModuleSelection -MinimumModuleVersion $MinimumModuleVersion)`nImport-Module `$manifest -ErrorAction Stop"
    }
    "$import`nInvoke-SqlServerBackup -DatabaseName 'ATAPUtilities' -Environment 'Production' -SqlInstance 'localhost,50020' -BackupType '$BackupType' -UseTrustedConnection -ProtectAndPublish -EncryptionSecretName 'dbEncryption.ATAPUtilities.Production' -TrustServerCertificate -Confirm:`$false"
  }
}

function Install-ProductionDatabaseBackupScheduledTasks {
  <#
  .SYNOPSIS
  Installs the two production-only ATAPUtilities backup tasks on the local host.

  .DESCRIPTION
  Creates exactly one Sunday full-backup task and one Monday-through-Saturday
  differential-backup task. The generated actions are fixed to ATAPUtilities,
  Production at localhost,50020, and dbEncryption.ATAPUtilities.Production.
  There is no parameter surface for another database or instance. SQL uses
  Windows integrated security under the local SvcSQLServer account. The
  host-suffixed SvcSQLServer SecretName stores only that account's password;
  the username is derived from the local computer name.

  Installing refuses to replace a task that exists. To change which module version the
  existing tasks use, pass -UpdateExisting and state what they use now. Nothing is changed
  unless both tasks still contain exactly that command, run as the expected account and are
  not running. Only the command changes: the schedule, account and settings are kept. The
  task definitions are saved before and after.

  Before anything changes, the schedule, account and settings of each task are also compared
  with the newest definition saved in -RecordDirectory by an earlier update. A difference
  stops the run, so repeating a failed update cannot hide a bad result. Always use the same
  folder. A warning is given for a task that is disabled or has a disabled schedule, and for
  a task that has no saved definition there. The result shows each task's schedule in local
  time and its account; check both after such a warning.

  .PARAMETER ModuleVersion
  Exact installed module version the tasks import. Defaults to the version of the module
  that contains this function.

  .PARAMETER UseNewestInstalledVersion
  Not the default. Each run imports the highest stable version installed for all users, at
  or above -MinimumModuleVersion, and fails when there is none. Installing a new version of
  the module then changes the backups without any change to the tasks.

  .PARAMETER MinimumModuleVersion
  Lowest version the tasks may use. Required with -UseNewestInstalledVersion.

  .PARAMETER StartTime
  Local start time for both schedules. Defaults to 02:20. Not allowed with -UpdateExisting.

  .PARAMETER UpdateExisting
  Changes the command of the two existing tasks instead of installing them.

  .PARAMETER ExpectedCurrentModuleVersion
  The exact version both existing tasks import now.

  .PARAMETER ExpectedCurrentMinimumModuleVersion
  Use this instead when the existing tasks use the newest installed version: their minimum.

  .PARAMETER RecordDirectory
  Folder for the saved task definitions. Required with -UpdateExisting. The definitions
  hold no password. Use the same folder every time. A task that already has the wanted
  command but no saved definition here is reported as CurrentNotCompared, not AlreadyCurrent.

  .EXAMPLE
  Install-ProductionDatabaseBackupScheduledTasks -Confirm

  .EXAMPLE
  Install-ProductionDatabaseBackupScheduledTasks -UpdateExisting -ExpectedCurrentModuleVersion '0.1.24' `
    -ModuleVersion '0.1.29' -RecordDirectory 'D:\ATAPArtifacts\BackupTasks' -WhatIf
  #>
  [CmdletBinding(SupportsShouldProcess, ConfirmImpact = 'High')]
  [OutputType([PSCustomObject[]])]
  param(
    [Parameter()]
    [ValidatePattern('^\d+\.\d+\.\d+$')]
    [string] $ModuleVersion,

    [Parameter()]
    [switch] $UseNewestInstalledVersion,

    [Parameter()]
    [ValidatePattern('^\d+\.\d+\.\d+$')]
    [string] $MinimumModuleVersion,

    [Parameter()]
    [datetime] $StartTime = [datetime]::Today.AddHours(2).AddMinutes(20),

    [Parameter()]
    [switch] $UpdateExisting,

    [Parameter()]
    [ValidatePattern('^\d+\.\d+\.\d+$')]
    [string] $ExpectedCurrentModuleVersion,

    [Parameter()]
    [ValidatePattern('^\d+\.\d+\.\d+$')]
    [string] $ExpectedCurrentMinimumModuleVersion,

    [Parameter()]
    [string] $RecordDirectory
  )

  begin {
    $fn = $MyInvocation.MyCommand.Name
    $mn = 'ATAP.Utilities.DatabaseManagement.Powershell'
    $taskPath = '\ATAP\DatabaseBackup\'
    $taskUserName = '{0}\SvcSQLServer' -f $env:COMPUTERNAME
    $credentialSecretName = 'SvcSQLServer.{0}' -f $env:COMPUTERNAME.ToLowerInvariant()
    $encryptionSecretName = 'dbEncryption.ATAPUtilities.Production'
    $definitions = @(
      @{ Name = 'ATAPUtilities-Production-WeeklyFull'; Type = 'Full'; Days = @('Sunday') },
      @{ Name = 'ATAPUtilities-Production-NightlyDifferential'; Type = 'Differential'; Days = @('Monday', 'Tuesday', 'Wednesday', 'Thursday', 'Friday', 'Saturday') }
    )

    if ($UseNewestInstalledVersion -and $ModuleVersion) { throw 'Use either -ModuleVersion or -UseNewestInstalledVersion, not both.' }
    if ($UseNewestInstalledVersion -xor [bool]$MinimumModuleVersion) { throw '-UseNewestInstalledVersion and -MinimumModuleVersion must be used together.' }
    if ($UpdateExisting) {
      if ([bool]$ExpectedCurrentModuleVersion -eq [bool]$ExpectedCurrentMinimumModuleVersion) {
        throw '-UpdateExisting needs exactly one of -ExpectedCurrentModuleVersion or -ExpectedCurrentMinimumModuleVersion.'
      }
      if (-not $RecordDirectory) { throw '-UpdateExisting needs -RecordDirectory.' }
      if ($PSBoundParameters.ContainsKey('StartTime')) { throw '-UpdateExisting keeps the current schedule; do not pass -StartTime.' }
    }
    elseif ($ExpectedCurrentModuleVersion -or $ExpectedCurrentMinimumModuleVersion -or $RecordDirectory) {
      throw 'The -ExpectedCurrent* and -RecordDirectory parameters are only for -UpdateExisting.'
    }
    if (-not $UseNewestInstalledVersion -and -not $ModuleVersion -and $null -ne $MyInvocation.MyCommand.Module) {
      $ModuleVersion = [string]$MyInvocation.MyCommand.Module.Version
    }
    $versionRule = if ($UseNewestInstalledVersion) { "newest installed, at least $MinimumModuleVersion" } else { $ModuleVersion }
    $targetVersion = if ($UseNewestInstalledVersion) { @{ MinimumModuleVersion = $MinimumModuleVersion } } else { @{ ModuleVersion = $ModuleVersion } }

    # Returns the PowerShell text inside a task definition, or throws if it has another shape.
    $readTaskCommand = {
      param([string] $TaskName, [xml] $Definition)
      $actions = @($Definition.Task.Actions.ChildNodes | Where-Object { $_.NodeType -eq 'Element' })
      if ($actions.Count -ne 1 -or $actions[0].LocalName -ne 'Exec' -or $actions[0].Command -ne 'pwsh.exe' -or
        $actions[0].Arguments -notmatch '^-EncodedCommand (?<Text>[A-Za-z0-9+/=]+)$') {
        throw "Scheduled task '$TaskName' does not have the single encoded pwsh.exe action this function writes."
      }
      [Text.Encoding]::Unicode.GetString([Convert]::FromBase64String($Matches.Text)).Replace("`r`n", "`n").Trim()
    }
    # Days and local start time of a task. A start time with a UTC offset, as Task Scheduler
    # stores it, stands for the local time on the start date, also after a clock change.
    $readTaskSchedule = {
      param([xml] $Definition)
      $texts = foreach ($trigger in $Definition.Task.Triggers.ChildNodes | Where-Object NodeType -EQ 'Element') {
        $days = @($trigger.ScheduleByWeek.DaysOfWeek.ChildNodes.LocalName | Where-Object { $_ })
        $kind = if ($days) { $days -join ', ' } else { $trigger.LocalName }
        $start = [datetimeoffset]::MinValue
        $time = if ([datetimeoffset]::TryParse([string]$trigger.StartBoundary, [cultureinfo]::InvariantCulture, [Globalization.DateTimeStyles]::AssumeLocal, [ref]$start)) { $start.LocalDateTime.ToString('HH:mm', [cultureinfo]::InvariantCulture) } else { 'an unknown time' }
        $weeks = [string]$trigger.ScheduleByWeek.WeeksInterval
        "$kind at $time$(if ($weeks -and $weeks -ne '1') { ", every $weeks weeks" })"
      }
      if ($texts) { $texts -join '; ' } else { 'none' }
    }
    # Names what differs between two task definitions, apart from the command text.
    $findTaskDifferences = {
      param([xml] $Reference, [xml] $Definition)
      if ([string]$Reference.Task.Triggers.OuterXml -cne [string]$Definition.Task.Triggers.OuterXml) { 'schedule' }
      if ([string]$Reference.Task.Settings.OuterXml -cne [string]$Definition.Task.Settings.OuterXml) { 'settings' }
      if ([string]$Reference.Task.Principals.OuterXml -cne [string]$Definition.Task.Principals.OuterXml) { 'account' }
      if ([string]$Reference.Task.Actions.Exec.Command -cne [string]$Definition.Task.Actions.Exec.Command) { 'program' }
    }
  }

  process {
    if (-not $UpdateExisting -and -not $PSCmdlet.ShouldProcess("$taskPath (2 tasks)", 'Install Production ATAPUtilities backup schedules')) {
      return $definitions | ForEach-Object {
        [pscustomobject]@{ TaskName = $_.Name; TaskPath = $taskPath; BackupType = $_.Type; ModuleVersion = $versionRule; Status = 'WhatIf' }
      }
    }

    foreach ($requiredCommand in @('Get-SecretATAP', 'Get-ScheduledTask', 'Export-ScheduledTask', 'New-ScheduledTaskAction', 'New-ScheduledTaskTrigger', 'New-ScheduledTaskSettingsSet', 'Register-ScheduledTask')) {
      if (-not (Get-Command -Name $requiredCommand -ErrorAction SilentlyContinue)) { throw "Required command '$requiredCommand' is unavailable." }
    }
    if ($UseNewestInstalledVersion) {
      # Run the same selection the tasks will run, so a mistake shows now and not at night.
      $selected = & ([scriptblock]::Create("$(Get-ProductionDatabaseBackupModuleSelection -MinimumModuleVersion $MinimumModuleVersion)`n`$manifest"))
      Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Important -Message "The tasks would use [$selected] today."
    }
    elseif (-not $ModuleVersion) {
      throw 'State -ModuleVersion when running this function from source.'
    }
    elseif (-not (Get-Module -ListAvailable -Name $mn | Where-Object { $_.Version -eq [version]$ModuleVersion })) {
      throw "Required module $mn version $ModuleVersion is not installed."
    }

    $updates = @()
    if ($UpdateExisting) {
      $currentVersion = if ($ExpectedCurrentModuleVersion) { @{ ModuleVersion = $ExpectedCurrentModuleVersion } } else { @{ MinimumModuleVersion = $ExpectedCurrentMinimumModuleVersion } }
      # Check both tasks before changing either. A task that already has the wanted command is
      # left alone, so a run that stopped half way can simply be repeated.
      $updates = @(foreach ($definition in $definitions) {
          $task = Get-ScheduledTask -TaskName $definition.Name -TaskPath $taskPath -ErrorAction SilentlyContinue
          if (-not $task) { throw "Scheduled task '$taskPath$($definition.Name)' does not exist. Install the tasks instead." }
          if (([string]$task.Principal.UserId -split '\\')[-1] -ne 'SvcSQLServer') { throw "Scheduled task '$($definition.Name)' runs as '$($task.Principal.UserId)', not '$taskUserName'." }
          if ([string]$task.State -eq 'Running') { throw "Scheduled task '$($definition.Name)' is running. Try again when it has finished." }
          $before = [string](Export-ScheduledTask -TaskName $definition.Name -TaskPath $taskPath -ErrorAction Stop)
          $currentText = & $readTaskCommand $definition.Name $before
          $wantedText = Get-ProductionDatabaseBackupTaskCommand -BackupType $definition.Type @targetVersion
          $expectedText = Get-ProductionDatabaseBackupTaskCommand -BackupType $definition.Type @currentVersion
          if ($currentText -cne $wantedText -and $currentText -cne $expectedText) {
            throw "Scheduled task '$($definition.Name)' does not contain the command expected for the stated current version. Nothing was changed."
          }
          $xml = [xml]$before
          $disabledTrigger = @($xml.Task.Triggers.ChildNodes | Where-Object { $_.NodeType -eq 'Element' -and $_.Enabled -eq 'false' })
          $enabled = $xml.Task.Settings.Enabled -ne 'false' -and $disabledTrigger.Count -eq 0
          if (-not $enabled) {
            Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Warning -Message "Scheduled task '$($definition.Name)' or its schedule is disabled, so it takes no backups. This function does not enable it."
          }
          # An earlier update may have left a wrong schedule. Its saved definition shows what the task should be.
          $savedFile = Get-ChildItem -LiteralPath $RecordDirectory -Filter "$($definition.Name)-Before-*.xml" -File -ErrorAction SilentlyContinue |
            Sort-Object Name | Select-Object -Last 1
          if ($savedFile) {
            $differences = @(& $findTaskDifferences (Get-Content -LiteralPath $savedFile.FullName -Raw) $before)
            if ($differences) {
              throw "Scheduled task '$($definition.Name)' differs from '$($savedFile.FullName)', saved before an earlier update, in: $($differences -join ', '). Nothing was changed. Correct the task, or, if the difference is intended, use a new record folder."
            }
          }
          $isCurrent = $currentText -ceq $wantedText
          $schedule = & $readTaskSchedule $before
          $account = [string]$task.Principal.UserId
          if (-not $savedFile) {
            Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Warning -Message "'$RecordDirectory' holds no earlier definition of scheduled task '$($definition.Name)', so its schedule, settings and account were not compared. Check them: it runs $schedule, as $account."
          }
          @{
            Definition = $definition; Before = $before; WantedText = $wantedText; IsCurrent = $isCurrent; Enabled = $enabled; Schedule = $schedule; Account = $account
            Status = if (-not $isCurrent) { 'WhatIf' } elseif ($savedFile) { 'AlreadyCurrent' } else { 'CurrentNotCompared' }
          }
        })
      $pending = @($updates | Where-Object { -not $_.IsCurrent })
      $approved = $pending.Count -gt 0 -and $PSCmdlet.ShouldProcess("$taskPath ($($pending.Definition.Name -join ', '))", "Change the module version to: $versionRule")
      if (-not $approved) {
        return $updates | ForEach-Object {
          [pscustomobject]@{ TaskName = $_.Definition.Name; TaskPath = $taskPath; BackupType = $_.Definition.Type; ModuleVersion = $versionRule; Enabled = $_.Enabled; Schedule = $_.Schedule; Account = $_.Account; Status = $_.Status }
        }
      }
    }
    else {
      foreach ($definition in $definitions) {
        if (Get-ScheduledTask -TaskName $definition.Name -TaskPath $taskPath -ErrorAction SilentlyContinue) {
          throw "Scheduled task '$taskPath$($definition.Name)' already exists. Refusing to overwrite; use -UpdateExisting to change its module version."
        }
      }
    }
    $credentialRecord = Get-SecretATAP -SecretName $credentialSecretName -SecretStoreType 'BitwardenSecretsManager' -ErrorAction Stop
    if ($credentialRecord -is [securestring]) {
      $taskPassword = [System.Net.NetworkCredential]::new('', $credentialRecord).Password
    }
    elseif ($credentialRecord -is [pscredential]) {
      $taskPassword = $credentialRecord.GetNetworkCredential().Password
    }
    elseif ($credentialRecord -is [string]) {
      $taskPassword = $credentialRecord
    }
    else {
      $taskPassword = [string]$credentialRecord.password
    }
    if ([string]::IsNullOrWhiteSpace($taskPassword)) {
      throw "Credential SecretName '$credentialSecretName' must resolve to the password for '$taskUserName'."
    }

    if ($UpdateExisting) {
      $null = New-Item -ItemType Directory -Path $RecordDirectory -Force
      $stamp = Get-Date -Format 'yyyyMMdd_HHmmss_fff'
      foreach ($update in $updates) {
        $name = $update.Definition.Name
        $status = $update.Status
        if (-not $update.IsCurrent) {
          Set-Content -LiteralPath (Join-Path $RecordDirectory "$name-Before-$stamp.xml") -Value $update.Before -Encoding utf8
          # Register the same definition with only the command text replaced.
          $document = [xml]$update.Before
          $document.Task.Actions.Exec.Arguments = '-EncodedCommand ' + [Convert]::ToBase64String([Text.Encoding]::Unicode.GetBytes($update.WantedText))
          Register-ScheduledTask -TaskName $name -TaskPath $taskPath -Xml $document.OuterXml -User $taskUserName -Password $taskPassword -Force -ErrorAction Stop | Out-Null

          $after = [string](Export-ScheduledTask -TaskName $name -TaskPath $taskPath -ErrorAction Stop)
          Set-Content -LiteralPath (Join-Path $RecordDirectory "$name-After-$stamp.xml") -Value $after -Encoding utf8
          $differences = @(& $findTaskDifferences $update.Before $after)
          if ((& $readTaskCommand $name $after) -cne $update.WantedText) { $differences += 'command' }
          if ($differences) {
            throw "Scheduled task '$name' is not as expected after the update. It differs in: $($differences -join ', '). Compare the Before and After files in '$RecordDirectory'."
          }
          $status = 'Updated'
          Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Important -Message "Updated $name to module version: $versionRule."
        }
        [pscustomobject]@{ TaskName = $name; TaskPath = $taskPath; BackupType = $update.Definition.Type; ModuleVersion = $versionRule; Enabled = $update.Enabled; Schedule = $update.Schedule; Account = $update.Account; Status = $status }
      }
      $taskPassword = $null
      $credentialRecord = $null
      return
    }

    $settings = New-ScheduledTaskSettingsSet -StartWhenAvailable -MultipleInstances IgnoreNew -ExecutionTimeLimit (New-TimeSpan -Hours 4)
    foreach ($definition in $definitions) {
      $commandText = Get-ProductionDatabaseBackupTaskCommand -BackupType $definition.Type @targetVersion
      $encodedCommand = [Convert]::ToBase64String([Text.Encoding]::Unicode.GetBytes($commandText))
      $action = New-ScheduledTaskAction -Execute 'pwsh.exe' -Argument "-EncodedCommand $encodedCommand"
      $trigger = New-ScheduledTaskTrigger -Weekly -WeeksInterval 1 -DaysOfWeek $definition.Days -At $StartTime
      Register-ScheduledTask -TaskName $definition.Name -TaskPath $taskPath -Action $action -Trigger $trigger -Settings $settings -User $taskUserName -Password $taskPassword -RunLevel Highest -ErrorAction Stop | Out-Null
      Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Important -Message "Installed $($definition.Name) for Production ATAPUtilities using encryption SecretName '$encryptionSecretName'."
      [pscustomobject]@{
        TaskName = $definition.Name
        TaskPath = $taskPath
        BackupType = $definition.Type
        DatabaseName = 'ATAPUtilities'
        Environment = 'Production'
        SqlInstance = 'localhost,50020'
        EncryptionSecretName = $encryptionSecretName
        CredentialSecretName = $credentialSecretName
        ModuleVersion = $versionRule
        Status = 'Installed'
      }
    }
    $taskPassword = $null
    $credentialRecord = $null
  }

  end { Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Verbose -Message "$fn complete." }
}
