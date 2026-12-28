function Invoke-PkiCertReq {
  <#
  .SYNOPSIS
  Runs certreq.exe with the given arguments and returns its exit code and output.
  .DESCRIPTION
  A seam for the Windows key-request and accept steps, so callers can be tested without creating
  machine keys or changing certificate stores. Uses the first certreq.exe on PATH.
  .OUTPUTS
  System.Management.Automation.PSCustomObject with ExitCode and Output.
  #>
  [CmdletBinding()]
  [OutputType([PSCustomObject])]
  param(
    [Parameter(Mandatory)] [string[]] $ArgumentList
  )
  begin {
    $fn = 'Invoke-PkiCertReq'
    $mn = 'ATAP.Utilities.Security.PKI.PowerShell'
  }
  process {
    $certReqCommand = Get-Command -Name 'certreq.exe' -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($null -eq $certReqCommand) { throw 'certreq.exe is required but was not found.' }
    Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Debug -Message "Calling certreq $($ArgumentList -join ' ')" -Tag 'CertReq'
    $output = @(& $certReqCommand.Source @ArgumentList 2>&1 | ForEach-Object { [string]$_ })
    [PSCustomObject]@{ ExitCode = $LASTEXITCODE; Output = $output }
  }
  end {}
}
