function Test-PkiCrlServerBootStart {
  <#
  .SYNOPSIS
  Checks that the CRL server task started at the last boot, before anyone logged on, and is still running.
  .DESCRIPTION
  The after-reboot check of plan L-8 (formerly Invoke-L8-CrlServer.ps1 -AfterReboot), made
  repeatable. Read-only. Since the last boot:

  1. The ATAP.PKI event 4110 (server listening) was written.
  2. The task's run-as account had a batch logon (Security 4624, logon type 4) before the first
     interactive user logon (types 2, 10 and 11, excluding the Font Driver Host and Window Manager
     sessions and machine accounts). No user logon at all also passes.
  3. The scheduled task is Running.

  Reading the Security log needs an elevated session. Follow with Test-PkiCrlServer to check the
  served bytes.
  .PARAMETER TaskPath
  Scheduled task folder.
  .PARAMETER TaskName
  Scheduled task name.
  .PARAMETER EventSource
  Application log source of the server events.
  .PARAMETER ListeningEventId
  Event id the server writes when it starts listening.
  .PARAMETER EvidencePath
  Optional folder for a JSON evidence file (PkiCrlServerBootStart-<UTC stamp>.json).
  .OUTPUTS
  System.Management.Automation.PSCustomObject with the boot, logon and event times, Failures and Passed.
  .EXAMPLE
  Test-PkiCrlServerBootStart
  .NOTES
  Reads event logs and task state only.
  .LINK
  https://github.com/whertzing/ATAP.Utilities
  #>
  [CmdletBinding()]
  [OutputType([PSCustomObject])]
  param(
    [ValidatePattern('^\\.*\\$')] [string] $TaskPath = '\ATAP\PKI\',
    [ValidateNotNullOrEmpty()] [string] $TaskName = 'CrlServer',
    [ValidateNotNullOrEmpty()] [string] $EventSource = 'ATAP.PKI',
    [int] $ListeningEventId = 4110,
    [string] $EvidencePath
  )
  begin {
    $fn = 'Test-PkiCrlServerBootStart'
    $mn = 'ATAP.Utilities.Security.PKI.PowerShell'
    Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Debug -Message 'Entering function.' -Tag 'Trace'
  }
  process {
    $failures = [System.Collections.Generic.List[string]]::new()
    $boot = (Get-CimInstance -ClassName Win32_OperatingSystem).LastBootUpTime
    $task = Get-ScheduledTask -TaskPath $TaskPath -TaskName $TaskName -ErrorAction Stop
    $info = Get-ScheduledTaskInfo -TaskPath $TaskPath -TaskName $TaskName -ErrorAction SilentlyContinue
    $started = Get-WinEvent -FilterHashtable @{ LogName = 'Application'; ProviderName = $EventSource; Id = $ListeningEventId; StartTime = $boot } -ErrorAction SilentlyContinue |
      Sort-Object TimeCreated | Select-Object -First 1
    # Security 4624: Properties[5] TargetUserName, [6] TargetDomainName, [8] LogonType.
    $runAs = ([string]$task.Principal.UserId -split '\\')[-1]
    $logons = @(Get-WinEvent -FilterHashtable @{ LogName = 'Security'; Id = 4624; StartTime = $boot } -ErrorAction SilentlyContinue | Sort-Object TimeCreated)
    $taskLogon = $logons | Where-Object { [string]$_.Properties[5].Value -eq $runAs -and [int]$_.Properties[8].Value -eq 4 } | Select-Object -First 1
    $userLogon = $logons | Where-Object {
      [int]$_.Properties[8].Value -in 2, 10, 11 -and [string]$_.Properties[6].Value -notin 'Font Driver Host', 'Window Manager' -and [string]$_.Properties[5].Value -notmatch '\$$'
    } | Select-Object -First 1
    $beforeLogon = [bool]$taskLogon -and (-not $userLogon -or $taskLogon.TimeCreated -lt $userLogon.TimeCreated)

    if (-not $started) { $failures.Add("No $EventSource $ListeningEventId event since boot.") }
    if (-not $taskLogon) { $failures.Add("No batch logon by $runAs since boot.") }
    elseif (-not $beforeLogon) { $failures.Add("The task account's boot logon is not before the first user logon.") }
    if ("$($task.State)" -ne 'Running') { $failures.Add("The task is $($task.State), not Running.") }

    $stamp = [datetime]::UtcNow.ToString('yyyyMMddTHHmmss')
    $result = [PSCustomObject][ordered]@{
      Task = "$TaskPath$TaskName"; State = "$($task.State)"; RunAs = [string]$task.Principal.UserId; LastTaskResult = $info.LastTaskResult
      Boot = $boot.ToString('o')
      TaskBootLogon = if ($taskLogon) { $taskLogon.TimeCreated.ToString('o') } else { $null }
      ServerStarted = if ($started) { $started.TimeCreated.ToString('o') } else { $null }
      FirstUserLogon = if ($userLogon) { $userLogon.TimeCreated.ToString('o') } else { $null }
      FirstUser = if ($userLogon) { "$($userLogon.Properties[6].Value)\$($userLogon.Properties[5].Value)" } else { $null }
      StartedBeforeLogon = $beforeLogon
      Failures = @($failures); Passed = $failures.Count -eq 0
    }
    $level = if ($result.Passed) { 'Verbose' } else { 'Important' }
    Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level $level -Message "CRL server boot start: passed=$($result.Passed) $($failures -join ' ')" -Tag 'CrlServer'
    if ($EvidencePath) {
      $null = New-Item -ItemType Directory -Path $EvidencePath -Force
      $json = Join-Path $EvidencePath "PkiCrlServerBootStart-$stamp.json"
      $result | ConvertTo-Json -Depth 4 | Set-Content -LiteralPath $json -Encoding utf8
      Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Important -Message "Evidence written to '$json'." -Tag 'Evidence'
    }
    $result
  }
  end {
    Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Debug -Message 'Leaving function.' -Tag 'Trace'
  }
}
