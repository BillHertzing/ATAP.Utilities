function Get-FlywayMigrationChecksum {
  <#
  .SYNOPSIS
    Computes the Flyway checksum of a SQL migration file, as stored in flyway_schema_history.checksum.
  .DESCRIPTION
    Private, read-only helper for the rehearsal boundary contract. Flyway computes a CRC32 over the
    UTF-8 bytes of each line of the script, without line terminators, after removing a leading
    byte-order mark, and stores the value as a signed 32-bit integer. The result is therefore the
    same for LF, CRLF and CR line endings. The file must be strict UTF-8.
  .PARAMETER Path
    Absolute, trim-exact path to the migration file.
  .OUTPUTS
    [int] The signed Flyway checksum.
  .EXAMPLE
    Get-FlywayMigrationChecksum -Path "$repo\Database\Flyway\SQL\V00010__V6_Identity_And_Rule_Core.sql"
  .NOTES
    Design: D:\ATAPArtifacts\AgentWork\Sprint0017\V6RehearsalContract-20261129\Design.md section 3.2.
  .LINK
    ./Read-RehearsalBoundaryContract.ps1
  #>
  [CmdletBinding()]
  [OutputType([int])]
  param(
    [Parameter(Mandatory)][ValidateNotNullOrEmpty()][string]$Path
  )
  begin {
    $fn = 'Get-FlywayMigrationChecksum'
    $mn = 'ATAP.Utilities.DatabaseManagement.Powershell'
    Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Debug -Message "Entering $fn" -Tag 'Trace'
    if ($Path -cne $Path.Trim() -or -not [IO.Path]::IsPathFullyQualified($Path)) {
      throw 'Flyway checksum path must be absolute and trim-exact.'
    }
  }
  process {
    if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) { throw "Flyway checksum source not found: '$Path'." }
    try { $text = [IO.File]::ReadAllText($Path, [Text.UTF8Encoding]::new($false, $true)) }
    catch { throw "Flyway checksum source is not strict UTF-8: '$Path'." }
    if ($text.Length -gt 0 -and $text[0] -eq [char]0xFEFF) { $text = $text.Substring(1) }
    $table = [uint32[]]::new(256)
    for ($n = 0; $n -lt 256; $n++) {
      $c = [uint32]$n
      for ($k = 0; $k -lt 8; $k++) {
        if (($c -band 1) -ne 0) { $c = [uint32](0xEDB88320 -bxor ($c -shr 1)) } else { $c = $c -shr 1 }
      }
      $table[$n] = $c
    }
    $lines = [regex]::Split($text, "\r\n|\n|\r")
    # A trailing terminator does not start another line (BufferedReader.readLine semantics).
    $lineCount = $lines.Count
    if ($lineCount -gt 0 -and $lines[$lineCount - 1].Length -eq 0) { $lineCount-- }
    $crc = [uint32]::MaxValue
    $utf8 = [Text.UTF8Encoding]::new($false)
    for ($i = 0; $i -lt $lineCount; $i++) {
      foreach ($b in $utf8.GetBytes($lines[$i])) {
        $crc = $table[($crc -bxor $b) -band 0xFF] -bxor ($crc -shr 8)
      }
    }
    $crc = $crc -bxor [uint32]::MaxValue
    [BitConverter]::ToInt32([BitConverter]::GetBytes($crc), 0)
  }
  end {
    Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Debug -Message "Exiting $fn" -Tag 'Trace'
  }
}
