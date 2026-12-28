function Write-PkiEvent {
  <#
  .SYNOPSIS
  Records a PKI operational signal in PSFramework and, when the source exists, the Application event log.
  .DESCRIPTION
  Event source ATAP.PKI is created by Register-PkiCrlServer, Register-PkiCrlPublisher or
  Register-PkiCrlHealthTask (elevated). Writing never fails the caller: when the source is
  missing or the account cannot write, only the PSFramework message is kept.

  Event IDs (stable; monitoring keys on them):
    4100 CRL healthy                      4104 CRL invalid (signature, issuer, AKI or number)
    4101 CRL regeneration failed          4105 CRL warning threshold
    4102 CRL publication failed           4106 CRL critical threshold or expired
    4103 CRL fetch over HTTP failed       4110 CRL server started   4111 CRL server stopped
    4112 CRL server failed
  .OUTPUTS
  None.
  #>
  [CmdletBinding()]
  [OutputType([void])]
  param(
    [Parameter(Mandatory)] [ValidateRange(4100, 4199)] [int] $EventId,
    [Parameter(Mandatory)] [ValidateSet('Information', 'Warning', 'Error')] [string] $EntryType,
    [Parameter(Mandatory)] [string] $Message
  )
  begin {
    $fn = 'Write-PkiEvent'
    $mn = 'ATAP.Utilities.Security.PKI.PowerShell'
  }
  process {
    $level = @{ Information = 'Verbose'; Warning = 'Important'; Error = 'Error' }[$EntryType]
    Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level $level -Message "[ATAP.PKI $EventId] $Message" -Tag 'PkiEvent'
    if (-not $IsWindows) { return }
    try {
      if ([System.Diagnostics.EventLog]::SourceExists('ATAP.PKI')) {
        [System.Diagnostics.EventLog]::WriteEntry('ATAP.PKI', $Message, [System.Diagnostics.EventLogEntryType]$EntryType, $EventId)
      }
    } catch {
      Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Debug -Message "Event log write skipped: $($_.Exception.Message)" -Tag 'PkiEvent'
    }
  }
  end {}
}
