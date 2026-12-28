function Save-FileIfUnchanged {
  <#
  .SYNOPSIS
    Replace a file's content in one step, but only if it still holds the expected bytes.
  .DESCRIPTION
    The new content is written to a temporary file in the same folder and swapped in, so a
    failed write leaves the original intact. The bytes that were swapped out are compared
    with the expected bytes. If another process changed the file at the last moment, its
    version is put back and the call fails.
  .PARAMETER Path
    Full path of the existing file.
  .PARAMETER ExpectedBytes
    The bytes the caller read and based its change on.
  .PARAMETER NewBytes
    The complete new content.
  #>
  [CmdletBinding()]
  param(
    [Parameter(Mandatory)]
    [ValidateNotNullOrEmpty()]
    [string]$Path,

    [Parameter(Mandatory)]
    [byte[]]$ExpectedBytes,

    [Parameter(Mandatory)]
    [byte[]]$NewBytes
  )

  process {
    $token = [guid]::NewGuid().ToString('N').Substring(0, 8)
    $tempPath = "$Path.$token.new"
    $backupPath = "$Path.$token.old"
    $guard = $null
    $keepBackup = $false

    try {
      # Refuses the file when another process has it open for writing, and keeps new
      # writers out until the swap is finished.
      $guard = [System.IO.FileStream]::new(
        $Path,
        [System.IO.FileMode]::Open,
        [System.IO.FileAccess]::Read,
        [System.IO.FileShare]'Read, Delete')

      if (-not (Test-ByteArrayEqual -First ([System.IO.File]::ReadAllBytes($Path)) -Second $ExpectedBytes)) {
        throw "'$Path' was changed by someone else during the update. Nothing was written; run the command again."
      }

      $stream = [System.IO.FileStream]::new($tempPath, [System.IO.FileMode]::CreateNew, [System.IO.FileAccess]::Write)
      try {
        $stream.Write($NewBytes, 0, $NewBytes.Length)
        $stream.Flush($true)
      } finally {
        $stream.Dispose()
      }

      try {
        [System.IO.File]::Replace($tempPath, $Path, $backupPath)
      } catch {
        # Windows can fail after moving the original aside; put it back.
        if (-not [System.IO.File]::Exists($Path) -and [System.IO.File]::Exists($backupPath)) {
          $keepBackup = $true
          [System.IO.File]::Move($backupPath, $Path)
          $keepBackup = $false
        }
        throw
      }

      # From here the backup may be the only copy of someone else's change.
      $keepBackup = $true
      if (Test-ByteArrayEqual -First ([System.IO.File]::ReadAllBytes($backupPath)) -Second $ExpectedBytes) {
        $keepBackup = $false
        return
      }

      $guard.Dispose()
      $guard = $null
      if (Test-ByteArrayEqual -First ([System.IO.File]::ReadAllBytes($Path)) -Second $NewBytes) {
        [System.IO.File]::Move($backupPath, $Path, $true)
        $keepBackup = $false
        throw "'$Path' was changed by someone else during the update. Their version was kept; run the command again."
      }
      throw "'$Path' was changed by someone else more than once during the update. An intermediate version is saved at '$backupPath'; compare the two files."
    } finally {
      if ($guard) { $guard.Dispose() }
      if ([System.IO.File]::Exists($tempPath)) { [System.IO.File]::Delete($tempPath) }
      if (-not $keepBackup -and [System.IO.File]::Exists($backupPath)) { [System.IO.File]::Delete($backupPath) }
    }
  }
}
