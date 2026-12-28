function Remove-PkiTransientPassphraseFile {
  <#
  .SYNOPSIS
  Zero-overwrites and deletes a transient passphrase file. Safe to call when the file is absent.
  .PARAMETER Path
  Path returned by New-PkiTransientPassphraseFile.
  .OUTPUTS
  None.
  #>
  [CmdletBinding()]
  [OutputType([void])]
  param(
    [Parameter(Mandatory)] [AllowEmptyString()] [string] $Path
  )
  begin {
    $fn = 'Remove-PkiTransientPassphraseFile'
    $mn = 'ATAP.Utilities.Security.PKI.PowerShell'
  }
  process {
    if ([string]::IsNullOrWhiteSpace($Path) -or -not (Test-Path -LiteralPath $Path -PathType Leaf)) { return }
    try {
      $length = (Get-Item -LiteralPath $Path).Length
      if ($length -gt 0) {
        [System.IO.File]::WriteAllBytes($Path, [byte[]]::new($length))
      }
    } catch {
      Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Error -Message "Could not zero-overwrite the transient passphrase file '$Path': $($_.Exception.Message)"
    } finally {
      Remove-Item -LiteralPath $Path -Force -ErrorAction SilentlyContinue -WhatIf:$false -Confirm:$false
    }
    if (Test-Path -LiteralPath $Path) {
      Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Error -Message "The transient passphrase file '$Path' could not be deleted."
      throw "The transient passphrase file '$Path' could not be deleted."
    }
  }
  end {}
}
