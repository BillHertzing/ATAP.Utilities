function Invoke-PkiNetsh {
  <#
  .SYNOPSIS
  Runs netsh with the given arguments and returns its exit code and output.
  .DESCRIPTION
  A seam for the http.sys URL reservation commands, so callers can be tested without changing
  the machine.
  .OUTPUTS
  System.Management.Automation.PSCustomObject with ExitCode and Output.
  #>
  [CmdletBinding()]
  [OutputType([PSCustomObject])]
  param(
    [Parameter(Mandatory)] [string[]] $ArgumentList
  )
  begin {
    $fn = 'Invoke-PkiNetsh'
    $mn = 'ATAP.Utilities.Security.PKI.PowerShell'
  }
  process {
    $netsh = Join-Path $env:SystemRoot 'System32\netsh.exe'
    Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Debug -Message "Calling netsh $($ArgumentList -join ' ')" -Tag 'Netsh'
    $output = @(& $netsh @ArgumentList 2>&1 | ForEach-Object { [string]$_ })
    [PSCustomObject]@{ ExitCode = $LASTEXITCODE; Output = $output }
  }
  end {}
}
