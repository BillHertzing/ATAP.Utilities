function Invoke-PkiOpenSslProbe {
  <#
  .SYNOPSIS
  Runs one OpenSSL check and returns its exit code and output without throwing on a non-zero exit.
  .DESCRIPTION
  Invoke-OpenSslCommand throws on failure; a check (verify, key match) needs the failing output as
  evidence instead. Standard error is merged into the output. Callers must not pass secret values
  on the argument list: passphrases go through -passin file: only.
  .PARAMETER ArgumentList
  OpenSSL arguments.
  .PARAMETER Operation
  Short description for the log.
  .OUTPUTS
  System.Management.Automation.PSCustomObject with ExitCode, Text and Lines.
  #>
  [CmdletBinding()]
  [OutputType([PSCustomObject])]
  param(
    [Parameter(Mandatory)] [ValidateNotNullOrEmpty()] [string[]] $ArgumentList,
    [Parameter(Mandatory)] [ValidateNotNullOrEmpty()] [string] $Operation
  )
  begin {
    $fn = 'Invoke-PkiOpenSslProbe'
    $mn = 'ATAP.Utilities.Security.PKI.PowerShell'
  }
  process {
    $openSsl = Get-Command -Name 'openssl' -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($null -eq $openSsl) { throw "OpenSSL is required for '$Operation' but was not found on PATH." }
    $lines = @(& $openSsl.Source @ArgumentList 2>&1 | ForEach-Object { [string]$_ })
    $exitCode = $LASTEXITCODE
    Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Debug -Message "OpenSSL '$Operation' exited $exitCode." -Tag 'OpenSsl'
    [PSCustomObject]@{ ExitCode = $exitCode; Text = ($lines -join "`n"); Lines = $lines }
  }
  end {}
}
