function Remove-PkiSensitiveTree {
  <#
  .SYNOPSIS
  Zero-overwrites every file under a directory, then deletes the directory.
  .DESCRIPTION
  For working folders that held a transient passphrase, a copied encrypted key or a restored CA
  tree. Returns $true when the directory no longer exists.
  .PARAMETER Path
  Directory to destroy. A missing directory returns $true.
  .OUTPUTS
  System.Boolean
  #>
  [CmdletBinding()]
  [OutputType([bool])]
  param([Parameter(Mandatory)] [AllowEmptyString()] [string] $Path)
  begin {
    $fn = 'Remove-PkiSensitiveTree'
    $mn = 'ATAP.Utilities.Security.PKI.PowerShell'
  }
  process {
    if ([string]::IsNullOrWhiteSpace($Path) -or -not (Test-Path -LiteralPath $Path)) { return $true }
    foreach ($file in @(Get-ChildItem -LiteralPath $Path -Recurse -File -Force -ErrorAction SilentlyContinue)) {
      try {
        if ($file.Length -gt 0) {
          $stream = [System.IO.File]::Open($file.FullName, 'Open', 'Write', 'None')
          try { $stream.Write([byte[]]::new($file.Length), 0, [int]$file.Length); $stream.Flush($true) } finally { $stream.Dispose() }
        }
      } catch {
        Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Error -Message "Could not zero-overwrite '$($file.FullName)': $($_.Exception.Message)"
      }
    }
    Remove-Item -LiteralPath $Path -Recurse -Force -ErrorAction SilentlyContinue -WhatIf:$false -Confirm:$false
    $gone = -not (Test-Path -LiteralPath $Path)
    if (-not $gone) { Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Error -Message "The working folder '$Path' could not be removed." }
    $gone
  }
  end {}
}
