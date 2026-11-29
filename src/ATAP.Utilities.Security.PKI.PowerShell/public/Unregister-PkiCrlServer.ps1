function Unregister-PkiCrlServer {
  <#
  .SYNOPSIS
  Removes the CRL server's startup task, URL reservation and firewall rule from this host.
  .DESCRIPTION
  Used when CRL delivery moves to another host (DPOM, design section 7.3). The publication folder,
  its files, the event source and the run-as account are left in place: the files are public and
  are the recovery source for the new delivery host. Each item is reported as Removed, Absent or,
  under -WhatIf, WouldRemove.
  .PARAMETER Port
  Listener port of the reservation. Default: the Pki.CrlServerPort setting.
  .PARAMETER TaskPath
  Scheduled task folder.
  .PARAMETER TaskName
  Scheduled task name.
  .PARAMETER FirewallRuleName
  Display name of the firewall rule.
  .OUTPUTS
  System.Management.Automation.PSCustomObject, one per item.
  .EXAMPLE
  Unregister-PkiCrlServer -WhatIf
  .NOTES
  Stop serving only after the new delivery host serves and the alias points to it.
  .LINK
  https://github.com/whertzing/ATAP.Utilities
  #>
  [CmdletBinding(SupportsShouldProcess = $true, ConfirmImpact = 'High')]
  [OutputType([PSCustomObject])]
  param(
    [ValidateRange(1, 65535)] [int] $Port,
    [ValidatePattern('^\\.*\\$')] [string] $TaskPath = '\ATAP\PKI\',
    [string] $TaskName = 'CrlServer',
    [string] $FirewallRuleName = 'ATAP PKI CRL Server (TCP-In)'
  )
  begin {
    $fn = 'Unregister-PkiCrlServer'
    $mn = 'ATAP.Utilities.Security.PKI.PowerShell'
    Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Debug -Message 'Entering function.' -Tag 'Trace'
    $listenPort = $Port
    if (-not $PSBoundParameters.ContainsKey('Port')) {
      $configured = Resolve-PkiSetting -Member 'CrlServerPort'
      if ($null -eq $configured) { throw 'No CRL server port: pass -Port or set the Pki.CrlServerPort host setting.' }
      $listenPort = [int]$configured
    }
    $url = "http://+:$listenPort/pki/"
    $record = { param([string] $Item, [string] $Status, [string] $Detail) [PSCustomObject]@{ Item = $Item; Status = $Status; Detail = $Detail } }
  }
  process {
    $task = Get-ScheduledTask -TaskPath $TaskPath -TaskName $TaskName -ErrorAction SilentlyContinue
    if (-not $task) { & $record 'ScheduledTask' 'Absent' "$TaskPath$TaskName" }
    elseif ($PSCmdlet.ShouldProcess("$TaskPath$TaskName", 'Stop and remove scheduled task')) {
      $task | Stop-ScheduledTask -ErrorAction SilentlyContinue
      Unregister-ScheduledTask -TaskPath $TaskPath -TaskName $TaskName -Confirm:$false
      & $record 'ScheduledTask' 'Removed' "$TaskPath$TaskName"
    } else { & $record 'ScheduledTask' 'WouldRemove' "$TaskPath$TaskName" }

    $show = Invoke-PkiNetsh -ArgumentList @('http', 'show', 'urlacl', "url=$url")
    if (($show.Output -join "`n") -notmatch [regex]::Escape($url)) { & $record 'UrlReservation' 'Absent' $url }
    elseif ($PSCmdlet.ShouldProcess($url, 'Delete URL reservation')) {
      $delete = Invoke-PkiNetsh -ArgumentList @('http', 'delete', 'urlacl', "url=$url")
      if ($delete.ExitCode -ne 0) { throw "netsh could not delete the reservation $($url): $($delete.Output -join ' ')" }
      & $record 'UrlReservation' 'Removed' $url
    } else { & $record 'UrlReservation' 'WouldRemove' $url }

    $rule = Get-NetFirewallRule -DisplayName $FirewallRuleName -ErrorAction SilentlyContinue
    if (-not $rule) { & $record 'FirewallRule' 'Absent' $FirewallRuleName }
    elseif ($PSCmdlet.ShouldProcess($FirewallRuleName, 'Remove firewall rule')) {
      $rule | Remove-NetFirewallRule
      & $record 'FirewallRule' 'Removed' $FirewallRuleName
    } else { & $record 'FirewallRule' 'WouldRemove' $FirewallRuleName }
  }
  end {
    Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Debug -Message 'Leaving function.' -Tag 'Trace'
  }
}
