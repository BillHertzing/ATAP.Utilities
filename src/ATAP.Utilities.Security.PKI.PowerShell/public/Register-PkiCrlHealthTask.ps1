function Register-PkiCrlHealthTask {
  <#
  .SYNOPSIS
  Creates the \ATAP\PKI\CrlHealth scheduled task that runs Get-PkiCrlHealth daily on this host.
  .DESCRIPTION
  Idempotent and elevated (design section 6.4). Use it on every host that is not the issuing
  host, so each host proves daily that it can fetch the CRLs through the alias. The task runs as
  NT AUTHORITY\LOCAL SERVICE, needs no secret, and writes ATAP.PKI events 4100-4106. Also
  ensures the ATAP.PKI event source.
  .PARAMETER DailyAt
  Daily run time.
  .PARAMETER InterceptionCaFileStem
  Also check these interception CAs (organization foundation), for example interception-r2-utat022.
  .PARAMETER TaskPath
  Scheduled task folder.
  .PARAMETER TaskName
  Scheduled task name.
  .OUTPUTS
  System.Management.Automation.PSCustomObject, one per item.
  .EXAMPLE
  Register-PkiCrlHealthTask -InterceptionCaFileStem interception-r2-utat022 -WhatIf
  .NOTES
  A live registration is a HITL step (plan L-11).
  .LINK
  https://github.com/whertzing/ATAP.Utilities
  #>
  [CmdletBinding(SupportsShouldProcess = $true, ConfirmImpact = 'Medium')]
  [OutputType([PSCustomObject])]
  param(
    [ValidatePattern('^\d{2}:\d{2}$')] [string] $DailyAt = '07:00',
    [ValidatePattern('(?-i)^[a-z0-9]+(-[a-z0-9]+)*$')] [string[]] $InterceptionCaFileStem = @(),
    [ValidatePattern('^\\.*\\$')] [string] $TaskPath = '\ATAP\PKI\',
    [string] $TaskName = 'CrlHealth'
  )
  begin {
    $fn = 'Register-PkiCrlHealthTask'
    $mn = 'ATAP.Utilities.Security.PKI.PowerShell'
    Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Debug -Message 'Entering function.' -Tag 'Trace'
    if (-not $IsWindows) { throw 'Register-PkiCrlHealthTask is supported only on Windows.' }
    $command = 'Import-Module ATAP.Utilities.Security.PKI.PowerShell -ErrorAction Stop; Get-PkiCrlHealth'
    if ($InterceptionCaFileStem.Count -gt 0) {
      $targets = ($InterceptionCaFileStem | ForEach-Object { "@{ OrganizationToken = 'foundation'; CaFileStem = '$_'; Kind = 'Interception' }" }) -join ', '
      $command += " -AdditionalTarget @($targets)"
    }
    $command += ' | Out-Null'
  }
  process {
    Initialize-PkiEventSource
    $task = Set-PkiScheduledTask -TaskPath $TaskPath -TaskName $TaskName -RunAsAccount 'NT AUTHORITY\LOCAL SERVICE' -Command $command -DailyAt $DailyAt `
      -Description 'ATAP PKI: daily CRL health check over HTTP (Get-PkiCrlHealth).'
    [PSCustomObject]@{ Item = 'ScheduledTask'; Status = $task.Status; Detail = "$TaskPath$TaskName ($($task.Definition.Triggers), as NT AUTHORITY\LOCAL SERVICE): $command" }
  }
  end {
    Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Debug -Message 'Leaving function.' -Tag 'Trace'
  }
}
