function Set-PkiScheduledTask {
  <#
  .SYNOPSIS
  Creates or updates one PKI scheduled task idempotently and reports what it did.
  .DESCRIPTION
  Runs pwsh with the normal profiles (no -NoProfile, so $global:settings is populated) and the
  given -Command text. Triggers: AtStartup (optionally delayed) and/or Daily at a time. The task
  restarts on failure every minute up to 999 times and has no execution time limit when
  -NoTimeLimit is set.

  An existing task whose action, arguments, triggers and principal already match is reported as
  Unchanged and is not touched. Otherwise it is replaced.

  A password-logon principal needs the account password, resolved by SecretName through
  Get-SecretATAP at the point of registration and never stored or logged. The secret value is
  the service-login JSON {"username":"<account>","password":"<password>"}; its username must
  match the run-as account (any DOMAIN\ or HOST\ prefix is ignored), or nothing is registered. Built-in service
  accounts (NT AUTHORITY\...) need none.
  .OUTPUTS
  System.Management.Automation.PSCustomObject with TaskPath, TaskName, Status and Definition.
  #>
  [CmdletBinding(SupportsShouldProcess = $true, ConfirmImpact = 'Medium')]
  [OutputType([PSCustomObject])]
  param(
    [Parameter(Mandatory)] [ValidatePattern('^\\.*\\$')] [string] $TaskPath,
    [Parameter(Mandatory)] [ValidatePattern('^[A-Za-z0-9 ._-]+$')] [string] $TaskName,
    [Parameter(Mandatory)] [string] $Command,
    [Parameter(Mandatory)] [string] $RunAsAccount,
    [string] $PasswordSecretName,
    [string] $SecretStoreType = 'BitwardenSecretsManager',
    [switch] $AtStartup,
    [timespan] $StartupDelay = [timespan]::Zero,
    [string] $DailyAt,
    [switch] $NoTimeLimit,
    [string] $Description = 'ATAP PKI'
  )
  begin {
    $fn = 'Set-PkiScheduledTask'
    $mn = 'ATAP.Utilities.Security.PKI.PowerShell'
    if (-not $AtStartup -and -not $DailyAt) { throw 'A PKI task needs an AtStartup or a DailyAt trigger.' }
    $isBuiltIn = $RunAsAccount -match '^(NT AUTHORITY\\|SYSTEM$)'
    if (-not $isBuiltIn -and [string]::IsNullOrWhiteSpace($PasswordSecretName)) { throw "Account '$RunAsAccount' needs -PasswordSecretName." }
  }
  process {
    $pwshCommand = Get-Command -Name 'pwsh' -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1
    $pwshPath = if ($pwshCommand) { $pwshCommand.Source } else { Join-Path $env:ProgramFiles 'PowerShell\7\pwsh.exe' }
    $escaped = $Command.Replace('"', '\"')
    $arguments = "-NoLogo -NonInteractive -Command `"$escaped`""
    $triggerText = @()
    if ($AtStartup) { $triggerText += "AtStartup(delay $StartupDelay)" }
    if ($DailyAt) { $triggerText += "Daily($DailyAt)" }
    $definition = [PSCustomObject]@{
      Execute = $pwshPath
      Arguments = $arguments
      Triggers = ($triggerText -join ', ')
      RunAs = $RunAsAccount
      RestartOnFailure = 'every 1 minute, up to 999 times'
      ExecutionTimeLimit = if ($NoTimeLimit) { 'none' } else { '72 hours' }
    }
    $result = [ordered]@{ TaskPath = $TaskPath; TaskName = $TaskName; Status = $null; Definition = $definition }

    $existing = Get-ScheduledTask -TaskPath $TaskPath -TaskName $TaskName -ErrorAction SilentlyContinue
    if ($existing) {
      $action = @($existing.Actions)[0]
      $sameAction = $action.Execute -eq $pwshPath -and $action.Arguments -eq $arguments
      $samePrincipal = $existing.Principal.UserId -and ($existing.Principal.UserId -replace '^\.\\', '') -eq ($RunAsAccount -replace '^\.\\', '')
      $triggerKinds = @($existing.Triggers | ForEach-Object { $_.CimClass.CimClassName }) -join ','
      $wantedKinds = @($(if ($AtStartup) { 'MSFT_TaskBootTrigger' }), $(if ($DailyAt) { 'MSFT_TaskDailyTrigger' }) | Where-Object { $_ }) -join ','
      if ($sameAction -and $samePrincipal -and $triggerKinds -eq $wantedKinds) {
        $result.Status = 'Unchanged'
        return [PSCustomObject]$result
      }
    }

    if (-not $PSCmdlet.ShouldProcess("$TaskPath$TaskName", "$(if ($existing) { 'Replace' } else { 'Create' }) scheduled task: $pwshPath $arguments; $($definition.Triggers); as $RunAsAccount")) {
      $result.Status = if ($existing) { 'WouldReplace' } else { 'WouldCreate' }
      return [PSCustomObject]$result
    }

    $taskAction = New-ScheduledTaskAction -Execute $pwshPath -Argument $arguments
    $triggers = @()
    if ($AtStartup) {
      $boot = New-ScheduledTaskTrigger -AtStartup
      if ($StartupDelay -gt [timespan]::Zero) { $boot.Delay = [System.Xml.XmlConvert]::ToString($StartupDelay) }
      $triggers += $boot
    }
    if ($DailyAt) { $triggers += New-ScheduledTaskTrigger -Daily -At $DailyAt }
    $limit = if ($NoTimeLimit) { [timespan]::Zero } else { [timespan]::FromHours(72) }
    $settings = New-ScheduledTaskSettingsSet -RestartCount 999 -RestartInterval ([timespan]::FromMinutes(1)) -ExecutionTimeLimit $limit `
      -MultipleInstances IgnoreNew -StartWhenAvailable -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries

    if ($existing) { Unregister-ScheduledTask -TaskPath $TaskPath -TaskName $TaskName -Confirm:$false }
    $register = @{ TaskPath = $TaskPath; TaskName = $TaskName; Action = $taskAction; Trigger = $triggers; Settings = $settings; Description = $Description; Force = $true }
    if ($isBuiltIn) {
      $register.Principal = New-ScheduledTaskPrincipal -UserId $RunAsAccount -LogonType ServiceAccount -RunLevel Limited
      $null = Register-ScheduledTask @register
    } else {
      # Service-login secrets hold {"username":"<account>","password":"<password>"}. Get-SecretATAP
      # returns one JSON field per call and the raw value when the field is missing, so a value that
      # is not that JSON comes back identical (or as raw JSON) from both calls. Errors never include
      # anything read from the secret.
      $secretUser = $null
      $secretPassword = $null
      try {
        $secretUser = [string](Get-SecretATAP -SecretName $PasswordSecretName -SecretField 'username' -SecretStoreType $SecretStoreType -ErrorAction Stop)
        $secretPassword = [string](Get-SecretATAP -SecretName $PasswordSecretName -SecretField 'password' -SecretStoreType $SecretStoreType -ErrorAction Stop)
        if ([string]::IsNullOrWhiteSpace($secretUser) -or [string]::IsNullOrWhiteSpace($secretPassword) -or
          $secretUser -ceq $secretPassword -or $secretUser.TrimStart().StartsWith('{') -or $secretPassword.TrimStart().StartsWith('{')) {
          throw "Secret '$PasswordSecretName' is not a service-login JSON object with non-empty 'username' and 'password'; nothing was registered."
        }
        $accountLeaf = ($RunAsAccount -split '\\')[-1]
        if (($secretUser -split '\\')[-1] -ne $accountLeaf) {
          throw "Secret '$PasswordSecretName' names a different account than '$accountLeaf'; nothing was registered."
        }
        $null = Register-ScheduledTask @register -User $RunAsAccount -Password $secretPassword -RunLevel Limited
      } finally {
        $secretUser = $null
        $secretPassword = $null
      }
    }
    $result.Status = if ($existing) { 'Replaced' } else { 'Created' }
    Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Important -Message "$($result.Status) scheduled task $TaskPath$TaskName ($($definition.Triggers), as $RunAsAccount)." -Tag 'ScheduledTask'
    [PSCustomObject]$result
  }
  end {}
}
