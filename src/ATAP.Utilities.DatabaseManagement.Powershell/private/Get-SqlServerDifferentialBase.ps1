function Get-SqlServerDifferentialBase {
  <#
  .SYNOPSIS
    Reports whether a differential backup taken now could be restored from the backup folder.

  .DESCRIPTION
    A differential backup is useless without the full backup it is based on. SQL Server
    records that full as differential_base_guid on the database's data files. This function
    looks the same backup up in msdb and requires that:

      - the database has a differential base (a newly created database has none);
      - msdb knows the base, and it is a full backup that is not copy-only;
      - Invoke-SqlServerBackup wrote it (<DatabaseName>_FULL_yyyyMMdd_HHmmss.bak);
      - its finished file is in the backup folder and is not empty; and
      - an encrypted file (.atapenc) passes its authentication check, so a damaged,
        incomplete or differently keyed file is refused. Plain and 7-Zip files are not checked.

    A full backup taken by anything else, such as a deployment snapshot or a manual backup,
    therefore makes the base unusable. Read-only.

  .PARAMETER SqlInstance
    Instance name or an open dbatools server object.

  .PARAMETER DatabaseName
    Database to check.

  .PARAMETER BackupDirectory
    Folder that holds this database's finished backups.

  .PARAMETER ArtifactSuffix
    Accepted endings after the .bak name, for example '.gz.atapenc'. An empty string accepts
    the plain .bak file.

  .PARAMETER EncryptionSecretName
    SecretName of the key that encrypted files were made with.

  .OUTPUTS
    PSCustomObject with Usable, Reason, BaseFile and BaseFinished.
  #>
  [CmdletBinding()]
  [OutputType([PSCustomObject])]
  param(
    [Parameter(Mandatory)][ValidateNotNull()][object] $SqlInstance,
    [Parameter(Mandatory)][ValidateNotNullOrEmpty()][string] $DatabaseName,
    [Parameter(Mandatory)][ValidateNotNullOrEmpty()][string] $BackupDirectory,
    [Parameter(Mandatory)][AllowEmptyString()][string[]] $ArtifactSuffix,
    [Parameter()][ValidateNotNullOrEmpty()][string] $EncryptionSecretName = 'dbEncryption.ATAPUtilities.Production'
  )

  begin {
    if (-not (Get-Command -Name 'Test-SqlServerBackupArtifact' -CommandType Function -ErrorAction SilentlyContinue)) {
      . (Join-Path $PSScriptRoot '..\private\SqlServerBackupArtifact.Helpers.ps1')
    }
  }

  process {
    $query = @"
SELECT TOP (1)
       f.differential_base_guid AS BaseGuid,
       b.[type] AS BackupType,
       b.is_copy_only AS IsCopyOnly,
       b.backup_finish_date AS BaseFinished,
       m.physical_device_name AS BaseDevice
FROM sys.database_files AS f
LEFT JOIN msdb.dbo.backupset AS b
  ON b.backup_set_uuid = f.differential_base_guid
LEFT JOIN msdb.dbo.backupmediafamily AS m
  ON m.media_set_id = b.media_set_id
WHERE f.[type] = 0
ORDER BY CASE WHEN f.differential_base_guid IS NULL THEN 0 ELSE 1 END, f.[file_id], m.family_sequence_number;
"@
    $row = Invoke-DbaQuery -SqlInstance $SqlInstance -Database $DatabaseName -Query $query -As PSObject -EnableException |
      Select-Object -First 1

    $result = [ordered]@{ Usable = $false; Reason = $null; BaseFile = $null; BaseFinished = $null }
    if ($null -eq $row) {
      $result.Reason = 'SQL Server returned no data file for the database'
    }
    elseif ($null -eq $row.BaseGuid) {
      $result.Reason = 'the database has no full backup to base a differential on'
    }
    elseif ([string]::IsNullOrWhiteSpace([string]$row.BaseDevice)) {
      $result.Reason = 'the base full backup is not in the backup history'
    }
    else {
      $leaf = ([string]$row.BaseDevice -split '[\\/]')[-1]
      $result.BaseFile = $leaf
      $result.BaseFinished = $row.BaseFinished
      $namePattern = '^{0}_FULL_\d{{8}}_\d{{6}}\.bak$' -f [regex]::Escape($DatabaseName)
      if ([string]$row.BackupType -ne 'D' -or [bool]$row.IsCopyOnly) {
        $result.Reason = "the recorded base [$leaf] is not a normal full backup"
      }
      elseif ($leaf -notmatch $namePattern) {
        $result.Reason = "the base full backup [$leaf] was not made by Invoke-SqlServerBackup"
      }
      else {
        $published = @(foreach ($suffix in $ArtifactSuffix) {
            Get-Item -LiteralPath (Join-Path $BackupDirectory "$leaf$suffix") -Force -ErrorAction SilentlyContinue |
              Where-Object { -not $_.PSIsContainer -and $_.Length -gt 0 }
          })
        $result.Reason = "the base full backup [$leaf] is not in the backup folder"
        foreach ($file in $published) {
          if ($file.Extension -eq '.atapenc') {
            $check = Test-SqlServerBackupArtifact -Path $file.FullName -EncryptionSecretName $EncryptionSecretName
            if (-not $check.Authentic) {
              $outcome = if ($check.Checked) { 'failed its check' } else { 'could not be checked' }
              $result.Reason = "the file of the base full backup [$($file.Name)] $outcome`: $($check.Reason)"
              continue
            }
          }
          $result.Usable = $true
          $result.Reason = "the base full backup [$leaf] is in the backup folder"
          break
        }
      }
    }
    [PSCustomObject]$result
  }
}
