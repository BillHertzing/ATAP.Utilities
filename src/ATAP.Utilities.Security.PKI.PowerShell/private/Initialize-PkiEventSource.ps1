function Initialize-PkiEventSource {
  <#
  .SYNOPSIS
  Creates the ATAP.PKI Application event log source when it is missing (elevated), and reports what it did.
  .OUTPUTS
  System.Management.Automation.PSCustomObject with Item, Status and Detail.
  #>
  [CmdletBinding(SupportsShouldProcess = $true, ConfirmImpact = 'Low')]
  [OutputType([PSCustomObject])]
  param()
  begin {
    $fn = 'Initialize-PkiEventSource'
    $mn = 'ATAP.Utilities.Security.PKI.PowerShell'
  }
  process {
    $exists = $false
    try { $exists = [System.Diagnostics.EventLog]::SourceExists('ATAP.PKI') } catch { $exists = $false }
    $status = if ($exists) {
      'Unchanged'
    } elseif ($PSCmdlet.ShouldProcess('ATAP.PKI', 'Create Application event log source')) {
      [System.Diagnostics.EventLog]::CreateEventSource('ATAP.PKI', 'Application')
      Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Important -Message 'Created event source ATAP.PKI.' -Tag 'PkiEvent'
      'Created'
    } else {
      'WouldCreate'
    }
    [PSCustomObject]@{ Item = 'EventSource'; Status = $status; Detail = 'ATAP.PKI (Application log)' }
  }
  end {}
}
