function Copy-PkiPublicationFile {
  <#
  .SYNOPSIS
  Writes public PKI bytes (a CRL or CA certificate) to a publication path atomically and returns the written file's SHA-256.
  .DESCRIPTION
  Writes a temporary file in the destination folder, then renames it over the destination, so the
  CRL server never serves a partly written file. The caller compares the returned hash with the
  source hash.
  .OUTPUTS
  System.String (SHA-256 hex of the file now at Destination).
  #>
  [CmdletBinding()]
  [OutputType([string])]
  param(
    [Parameter(Mandatory)] [byte[]] $Bytes,
    [Parameter(Mandatory)] [string] $Destination
  )
  begin {
    $fn = 'Copy-PkiPublicationFile'
    $mn = 'ATAP.Utilities.Security.PKI.PowerShell'
  }
  process {
    $directory = Split-Path -Parent $Destination
    if (-not (Test-Path -LiteralPath $directory -PathType Container)) { $null = New-Item -ItemType Directory -Path $directory -Force }
    $temporary = Join-Path $directory ('.{0}.{1}.tmp' -f (Split-Path -Leaf $Destination), [guid]::NewGuid().ToString('N'))
    try {
      [System.IO.File]::WriteAllBytes($temporary, $Bytes)
      Move-Item -LiteralPath $temporary -Destination $Destination -Force
    } finally {
      Remove-Item -LiteralPath $temporary -Force -ErrorAction SilentlyContinue -WhatIf:$false -Confirm:$false
    }
    Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Debug -Message "Wrote '$Destination'." -Tag 'Publish'
    (Get-FileHash -LiteralPath $Destination -Algorithm SHA256).Hash
  }
  end {}
}
