<#
.SYNOPSIS
    Detects silently-failing database backups by verifying that the backup mechanism actually
    engaged, not merely that a file appeared.

.DESCRIPTION
    Task 15.192.h. This function exists because of a specific, verified failure class on this
    estate: a backup mechanism that reports success while doing nothing.

    Three instances were confirmed in Sprint 0015, and all three would have passed a naive
    "did a recent file appear / did it exit 0" check:

      1. The Cobian SQL jobs invoked `pwsh -File` against a script that only DEFINES a
         function. The invocation exited 0 having never run the function. No backup was
         taken for four months and nothing alerted, because nothing failed.
      2. The nightly application-data job wrote a 22-byte empty archive every night. A fresh,
         correctly-named artifact appeared on schedule and was indistinguishable from success.
      3. The shared git hooks were `.ps1` files where git requires extensionless names, so no
         hook ever ran and every commit passed validation that did not exist (SC-0413).

    The common defect is that an exit code or a freshly-dated artifact was taken as proof the
    mechanism engaged. This function therefore treats `msdb.dbo.backupset` as the authority on
    whether SQL Server actually performed a backup, and cross-checks it against what was
    published to the off-host root. Presence and absence are BOTH findings, in both
    directions:

      - a backupset row with no published artifact means the publisher failed;
      - a published artifact with no backupset row means something other than SQL Server wrote
        it, which is exactly the unexplained shape of the 2026-04-02..05-03 artifacts.

    Only backups that can protect the current database count. Copy-only fulls (deployment
    snapshots) and backups older than the database's creation date, which belong to an
    earlier database of the same name, are ignored. The newest full, and the newest
    differential that depends on it, must each have their own encrypted file in the backup
    folder; some other file being there is not enough. Each of those files must also pass its
    authentication check, which needs the backup encryption key. A damaged, incomplete or
    differently keyed file is a finding. When the key or a file cannot be read, the folder is
    reported as not checked, which is not healthy. Nothing is decrypted. Unlike the backup,
    this check tries the key lookup only once, so that it answers quickly.

    SQL Server first writes an unencrypted file to <LocalDBsRoot>\PRODUCTION\Backup\<Database>.
    A backup that fails before its encrypted file is published leaves that file behind. Each
    one older than MaxStagingAgeHours is reported with its name, size and age. The encrypted
    copies kept in the same folder are normal and are not reported.

    The result is also given in two separate parts, so a caller can show one without the
    other: SqlBackup says whether SQL Server took the backups, and BackupFolder says whether
    the finished files reached the backup folder.

    No filesystem root is hardcoded. Roots are resolved through Get-PVal from $global:Settings
    keyed by $global:ConfigRootKeys, identically to Invoke-SqlServerBackup:
        LocalDBsRootPathConfigRootKey              -> instance-local staging root
        DatabaseBackupPublicationRootConfigRootKey -> off-host publication root
    The function throws rather than guessing a root, because a health check pointed at the
    wrong directory reports healthy forever and is worse than no check at all.

.PARAMETER SqlInstances
    Production endpoint to check. The accepted and default value is localhost,50020.

.PARAMETER ProtectedDatabases
    Databases that MUST have current backups. A protected database with no recent backupset
    row is the highest-severity finding this function produces, because it is the silent case.

.PARAMETER ExcludeDatabasePattern
    SQL LIKE pattern for databases excluded from checks. Defaults to the disposable
    'ATAPUtilities[_]Task%' pattern; those are recreated by ordinary task runs and would
    otherwise make findings unbounded.

.PARAMETER MaxFullAgeDays
    A protected database with no full backup newer than this is reported. Default 8, allowing
    one missed weekly full before alerting.

.PARAMETER MaxDiffAgeHours
    Maximum age of the newest valid full-or-compatible-differential coverage. Default 24.

.PARAMETER MaxLogAgeMinutes
    Only applied when the database is in FULL recovery. Default 30, twice the policy's
    15-minute RPO.

.PARAMETER MinPlausibleArtifactBytes
    Published artifacts smaller than this are reported as implausible. Default 4096 — chosen
    because an empty zip is 22 bytes and an empty 7z is similarly tiny, and no real database
    backup is under 4 KB.

.PARAMETER ExpectedRecoveryModel
    Expected Production recovery model. Defaults to SIMPLE under the operator's
    full/differential decision.

.PARAMETER MaxStagingAgeHours
    Unencrypted files left in local staging longer than this are reported. Default 6, which is
    longer than the 4 hours the backup task may run, so a running backup is never reported.

.OUTPUTS
    [PSCustomObject] with Healthy, FindingCount, CheckedInstanceCount, Findings, and
    GeneratedUtc. Each finding carries Scope (SqlServer or BackupFolder), Severity, Check,
    Instance, Database, Detail.

    SqlBackup and BackupFolder each carry Checked, Healthy, FindingCount, CriticalCount and
    Findings. Checked is false when the comparison could not be made, and Healthy is then
    also false: not checked never means healthy. SqlBackup.Databases lists LastFull,
    LastDifferential and LatestCoverage (server local time) for each protected database.

    SqlBackup.Healthy alone does not mean the database is backed up: it only says that SQL
    Server took the backups, not that a usable file still exists.

.NOTES
    AI assisted using Powershell.instructions.md as guidelines.
    Read-only. Performs no backup, no move, no delete, and no configuration change.
#>

function Test-DatabaseBackupHealth {
  [CmdletBinding()]
  [OutputType([PSCustomObject])]
  param(
    [Parameter()]
    [ValidateSet('localhost,50020')]
    [string[]] $SqlInstances = @('localhost,50020'),

    [Parameter()]
    [ValidateSet('ATAPUtilities')]
    [string[]] $ProtectedDatabases = @('ATAPUtilities'),

    [Parameter()]
    [string] $ExcludeDatabasePattern = 'ATAPUtilities[_]Task%',

    [Parameter()]
    [string] $ComputerName,

    [Parameter()]
    [string] $LocalDBsRoot,

    [Parameter()]
    [string] $DatabaseBackupPublicationRoot,

    [Parameter()]
    [int] $MaxFullAgeDays = 8,

    [Parameter()]
    [int] $MaxDiffAgeHours = 24,

    [Parameter()]
    [int] $MaxLogAgeMinutes = 30,

    [Parameter()]
    [int] $MinPlausibleArtifactBytes = 4096,

    [Parameter()]
    [ValidateSet('FULL', 'SIMPLE', 'BULK_LOGGED')]
    [string] $ExpectedRecoveryModel = 'SIMPLE',

    [Parameter()]
    [int] $MaxStagingAgeHours = 6,

    [Parameter()]
    [hashtable] $Settings
  )

  begin {
    $fn = $MyInvocation.MyCommand.Name
    $mn = 'ATAP.Utilities.DatabaseManagement.Powershell'

    $effectiveSettings = if ($PSBoundParameters.ContainsKey('Settings') -and $Settings) { $Settings } else { $global:Settings }

    $ComputerName = Get-PVal -ParameterName 'ComputerName' -originalPSBoundParameters $PSBoundParameters -DefaultValue $env:COMPUTERNAME -AllowMissing
    if ([string]::IsNullOrWhiteSpace($ComputerName)) { $ComputerName = $env:COMPUTERNAME }
    $ComputerName = $ComputerName.ToLowerInvariant()

    $localKey = $global:ConfigRootKeys['LocalDBsRootPathConfigRootKey']
    $localDefault = if ($localKey -and $effectiveSettings -and $effectiveSettings.ContainsKey($localKey)) { $effectiveSettings[$localKey] } else { $null }
    $LocalDBsRoot = Get-PVal -ParameterName 'LocalDBsRoot' -originalPSBoundParameters $PSBoundParameters -DefaultValue $localDefault -AllowMissing

    $pubKey = $global:ConfigRootKeys['DatabaseBackupPublicationRootConfigRootKey']
    $pubDefault = if ($pubKey -and $effectiveSettings -and $effectiveSettings.ContainsKey($pubKey)) { $effectiveSettings[$pubKey] } else { $null }
    $DatabaseBackupPublicationRoot = Get-PVal -ParameterName 'DatabaseBackupPublicationRoot' -originalPSBoundParameters $PSBoundParameters -DefaultValue $pubDefault -AllowMissing

    # Fail closed. A health check that silently defaults to the wrong directory reports
    # healthy forever, which is the exact defect class this function exists to catch.
    foreach ($pair in @(
        @{ Name = 'LocalDBsRoot'; Value = $LocalDBsRoot; Key = $localKey },
        @{ Name = 'DatabaseBackupPublicationRoot'; Value = $DatabaseBackupPublicationRoot; Key = $pubKey })) {
      if ([string]::IsNullOrWhiteSpace($pair.Value)) {
        $msg = "$($pair.Name) could not be resolved (config root key '$($pair.Key)'). Refusing to run a health check against a guessed path."
        Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Error -Message $msg
        throw $msg
      }
    }

    $publicationRootForHost = Join-Path $DatabaseBackupPublicationRoot $ComputerName
    Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Verbose -Message "Health check on [$ComputerName]: staging [$LocalDBsRoot], publication [$publicationRootForHost]."

    $findings = [System.Collections.Generic.List[object]]::new()
    $databaseSummaries = [System.Collections.Generic.List[object]]::new()
    $folderChecks = @('BackupNotPublished', 'DamagedArtifact', 'ArtifactNotChecked', 'ImplausibleArtifactSize', 'UnencryptedPublishedArtifact', 'UnattributedArtifact', 'StaleStaging', 'UnencryptedStagedBackup', 'StagingNotChecked')
    if (-not (Get-Command -Name 'Test-SqlServerBackupArtifact' -CommandType Function -ErrorAction SilentlyContinue)) {
      . (Join-Path $PSScriptRoot '..\private\SqlServerBackupArtifact.Helpers.ps1')
    }
    function Add-Finding {
      param([string]$Severity, [string]$Check, [string]$Instance, [string]$Database, [string]$Detail)
      $findings.Add([PSCustomObject]@{
          Scope    = if ($Check -in $folderChecks) { 'BackupFolder' } else { 'SqlServer' }
          Severity = $Severity
          Check    = $Check
          Instance = $Instance
          Database = $Database
          Detail   = $Detail
        })
    }
  }

  process {
    $now = Get-Date
    $checkedInstances = 0
    $foldersCompared = 0
    $filesNotChecked = 0
    $reportedStagingDirs = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)

    foreach ($instance in $SqlInstances) {
      $server = $instance

      # msdb.dbo.backupset is the authority on whether SQL Server actually performed a backup.
      # The filesystem is not: a file can exist without a backup having happened, and a backup
      # can have happened without a file surviving.
      $query = @"
SET NOCOUNT ON;
SELECT d.name AS DatabaseName,
       d.recovery_model_desc AS RecoveryModel,
       CONVERT(varchar(30), f.backup_finish_date, 126) AS LastFull,
       CONVERT(varchar(30), i.backup_finish_date, 126) AS LastDiff,
       CONVERT(varchar(30), l.backup_finish_date, 126) AS LastLog,
       CONVERT(varchar(40), f.checkpoint_lsn) AS FullCheckpointLsn,
       CONVERT(varchar(40), i.database_backup_lsn) AS DifferentialBaseLsn,
       fm.physical_device_name AS FullDevice,
       im.physical_device_name AS DiffDevice
FROM sys.databases d
OUTER APPLY (SELECT TOP (1) backup_finish_date, checkpoint_lsn, media_set_id
             FROM msdb.dbo.backupset
             WHERE database_name COLLATE DATABASE_DEFAULT = d.name COLLATE DATABASE_DEFAULT AND type = 'D'
               AND is_copy_only = 0 AND backup_finish_date >= d.create_date
             ORDER BY backup_finish_date DESC) f
OUTER APPLY (SELECT TOP (1) backup_finish_date, database_backup_lsn, media_set_id
             FROM msdb.dbo.backupset
             WHERE database_name COLLATE DATABASE_DEFAULT = d.name COLLATE DATABASE_DEFAULT AND type = 'I'
               AND backup_finish_date >= d.create_date
             ORDER BY backup_finish_date DESC) i
OUTER APPLY (SELECT TOP (1) backup_finish_date
             FROM msdb.dbo.backupset
             WHERE database_name COLLATE DATABASE_DEFAULT = d.name COLLATE DATABASE_DEFAULT AND type = 'L'
               AND backup_finish_date >= d.create_date
             ORDER BY backup_finish_date DESC) l
OUTER APPLY (SELECT TOP (1) physical_device_name
             FROM msdb.dbo.backupmediafamily
             WHERE media_set_id = f.media_set_id ORDER BY family_sequence_number) fm
OUTER APPLY (SELECT TOP (1) physical_device_name
             FROM msdb.dbo.backupmediafamily
             WHERE media_set_id = i.media_set_id ORDER BY family_sequence_number) im
WHERE d.database_id > 4
  AND d.name NOT LIKE '$ExcludeDatabasePattern';
"@

      $raw = & sqlcmd -S $server -E -h -1 -W -s '|' -Q $query 2>&1
      if ($LASTEXITCODE -ne 0) {
        Add-Finding -Severity 'Critical' -Check 'InstanceUnreachable' -Instance $instance -Database '' `
          -Detail "Could not query [$server]. A health check that cannot reach an instance proves nothing about it; treat as failure, not as absence of findings. sqlcmd: $($raw -join ' ')"
        continue
      }
      $checkedInstances++

      $rows = $raw | Where-Object { "$_".Trim() -and "$_" -notmatch 'rows affected' -and "$_" -match '\|' }
      $seenDatabases = @()

      foreach ($row in $rows) {
        $parts = "$row".Split('|')
        if ($parts.Count -lt 9) { continue }
        $db = $parts[0].Trim()
        $recovery = $parts[1].Trim()
        $seenDatabases += $db

        $lastFull = if ($parts[2].Trim() -in @('NULL', '')) { $null } else { [datetime]::Parse($parts[2].Trim()) }
        $lastDiff = if ($parts[3].Trim() -in @('NULL', '')) { $null } else { [datetime]::Parse($parts[3].Trim()) }
        $lastLog = if ($parts[4].Trim() -in @('NULL', '')) { $null } else { [datetime]::Parse($parts[4].Trim()) }
        $fullCheckpointLsn = $parts[5].Trim()
        $differentialBaseLsn = $parts[6].Trim()
        $fullFile = ($parts[7].Trim() -split '[\\/]')[-1]
        $diffFile = ($parts[8].Trim() -split '[\\/]')[-1]

        $isProtected = $ProtectedDatabases -contains $db
        if (-not $isProtected) { continue }

        # --- The silent case: SQL Server never ran a backup at all. ---
        if ($null -eq $lastFull) {
          Add-Finding -Severity 'Critical' -Check 'NoBackupEverRecorded' -Instance $instance -Database $db `
            -Detail 'msdb.dbo.backupset holds no usable full-backup row for this protected database: none was taken since the database was created, other than copy-only snapshots. The mechanism has never engaged. This is the failure shape that produced four months of undetected data loss exposure in Sprint 0015.'
        } elseif ($lastFull -lt $now.AddDays(-$MaxFullAgeDays)) {
          Add-Finding -Severity 'Critical' -Check 'StaleFullBackup' -Instance $instance -Database $db `
            -Detail "Last full backup recorded $($lastFull.ToString('yyyy-MM-dd HH:mm')), older than the $MaxFullAgeDays-day threshold."
        }

        # A full backup starts a new differential chain. The newest differential row can
        # legitimately belong to the preceding chain when a full has run since it. In that
        # case the newer full is current coverage and the older differential is obsolete,
        # not incompatible. A differential newer than the full must still reference that
        # full's checkpoint LSN.
        $differentialPredatesLatestFull = $null -ne $lastDiff -and $null -ne $lastFull -and $lastDiff -lt $lastFull
        $compatibleDifferential = $null -ne $lastDiff -and $fullCheckpointLsn -notin @('', 'NULL') -and $differentialBaseLsn -eq $fullCheckpointLsn
        if ($null -ne $lastDiff -and -not $differentialPredatesLatestFull -and -not $compatibleDifferential) {
          Add-Finding -Severity 'Critical' -Check 'IncompatibleDifferentialBase' -Instance $instance -Database $db `
            -Detail 'The newest differential does not reference the newest full backup checkpoint LSN and cannot satisfy the restore chain.'
        }
        $latestCoverage = $lastFull
        if ($compatibleDifferential -and ($null -eq $latestCoverage -or $lastDiff -gt $latestCoverage)) { $latestCoverage = $lastDiff }
        if ($null -ne $lastFull -and ($null -eq $latestCoverage -or $latestCoverage -lt $now.AddHours(-$MaxDiffAgeHours))) {
          Add-Finding -Severity 'Critical' -Check 'StaleDailyCoverage' -Instance $instance -Database $db `
            -Detail "Neither a fresh full nor a compatible differential was recorded within the $MaxDiffAgeHours-hour Production RPO."
        }

        if ($recovery -eq 'FULL') {
          if ($null -eq $lastLog) {
            Add-Finding -Severity 'Critical' -Check 'BrokenLogChain' -Instance $instance -Database $db `
              -Detail 'Database is in FULL recovery but no log backup has ever been recorded. The log will grow without bound and no point-in-time recovery is possible.'
          } elseif ($lastLog -lt $now.AddMinutes(-$MaxLogAgeMinutes)) {
            Add-Finding -Severity 'Critical' -Check 'StaleLogBackup' -Instance $instance -Database $db `
              -Detail "Last log backup $($lastLog.ToString('yyyy-MM-dd HH:mm')), beyond the $MaxLogAgeMinutes-minute threshold. The stated RPO is not being met."
          }
        }

        if ($ExpectedRecoveryModel -and $recovery -ne $ExpectedRecoveryModel) {
          Add-Finding -Severity 'Warning' -Check 'RecoveryModelMismatch' -Instance $instance -Database $db `
            -Detail "Recovery model is $recovery, expected $ExpectedRecoveryModel. Any RPO shorter than the differential interval is unachievable while this is SIMPLE."
        }

        # --- Cross-check: SQL says it ran; did anything reach the publication root? ---
        $publishedDir = Join-Path (Join-Path $DatabaseBackupPublicationRoot $ComputerName) $db
        $published = @()
        if (Test-Path -LiteralPath $publishedDir) {
          $published = @(Get-ChildItem -LiteralPath $publishedDir -File -Force -ErrorAction SilentlyContinue)
        }

        # Restoring needs the newest full and, when one depends on it, the newest differential.
        # Each must have its own encrypted file; an older file in the folder proves nothing.
        $required = @()
        if ($null -ne $lastFull) {
          $foldersCompared++
          $required += @{ Kind = 'full'; Finished = $lastFull; File = $fullFile }
          if ($compatibleDifferential -and $lastDiff -ge $lastFull) {
            $required += @{ Kind = 'differential'; Finished = $lastDiff; File = $diffFile }
          }
        }
        $presentRequired = @(foreach ($item in $required) { $published | Where-Object Name -eq "$($item.File).gz.atapenc" })
        if ($presentRequired) {
          foreach ($check in Test-SqlServerBackupArtifact -Path $presentRequired.FullName -MaxKeyAttempts 1) {
            $fileName = Split-Path $check.Path -Leaf
            if (-not $check.Checked) {
              $filesNotChecked++
              Add-Finding -Severity 'Critical' -Check 'ArtifactNotChecked' -Instance $instance -Database $db `
                -Detail "[$fileName] could not be checked, so it does not count as a backup: $($check.Reason)"
            }
            elseif (-not $check.Authentic) {
              Add-Finding -Severity 'Critical' -Check 'DamagedArtifact' -Instance $instance -Database $db `
                -Detail "[$fileName] failed its check and cannot be restored: $($check.Reason)"
            }
          }
        }
        foreach ($item in $required) {
          $expectedFile = "$($item.File).gz.atapenc"
          if ($published.Name -notcontains $expectedFile) {
            Add-Finding -Severity 'Critical' -Check 'BackupNotPublished' -Instance $instance -Database $db `
              -Detail "SQL Server recorded the newest $($item.Kind) backup at $($item.Finished.ToString('yyyy-MM-dd HH:mm')), but its encrypted file [$expectedFile] is not in [$publishedDir]. Either publishing failed or the backup was not taken by the backup task."
          }
        }

        $databaseSummaries.Add([PSCustomObject]@{
            Instance         = $instance
            Database         = $db
            LastFull         = $lastFull
            LastDifferential = if ($compatibleDifferential -and $lastDiff -ge $lastFull) { $lastDiff } else { $null }
            LatestCoverage   = $latestCoverage
          })

        foreach ($artifact in $published) {
          if ($artifact.Length -lt $MinPlausibleArtifactBytes) {
            Add-Finding -Severity 'Critical' -Check 'ImplausibleArtifactSize' -Instance $instance -Database $db `
              -Detail "[$($artifact.Name)] is $($artifact.Length) bytes, below the $MinPlausibleArtifactBytes-byte plausibility floor. An empty archive is $([char]0x2248)22 bytes and looks identical to a success to any timestamp-based check."
          }
          if ($artifact.Name -notlike '*.bak.gz.atapenc') {
            Add-Finding -Severity 'Critical' -Check 'UnencryptedPublishedArtifact' -Instance $instance -Database $db `
              -Detail "Published artifact [$($artifact.Name)] is not an authenticated encrypted Production backup container."
          }
        }

        # An artifact newer than anything SQL recorded means something other than SQL Server
        # wrote it. This is the unexplained 2026-04-02..05-03 shape and must not be treated as
        # healthy just because a recent file exists.
        $newestPublished = $published | Sort-Object LastWriteTime | Select-Object -Last 1
        if ($newestPublished -and $null -ne $latestCoverage -and $newestPublished.LastWriteTime -gt $latestCoverage.AddHours(1)) {
          Add-Finding -Severity 'Warning' -Check 'UnattributedArtifact' -Instance $instance -Database $db `
            -Detail "Published artifact [$($newestPublished.Name)] dated $($newestPublished.LastWriteTime.ToString('yyyy-MM-dd HH:mm')) is newer than the most recent valid backupset coverage ($($latestCoverage.ToString('yyyy-MM-dd HH:mm'))). Something other than this instance produced it; do not count it as coverage until explained."
        }
      }

      foreach ($expected in $ProtectedDatabases) {
        if ($seenDatabases -notcontains $expected) {
          Add-Finding -Severity 'Critical' -Check 'ProtectedDatabaseMissing' -Instance $instance -Database $expected `
            -Detail 'The Production ATAPUtilities database was not returned by sys.databases; backup coverage cannot be established.'
        }
      }

      # --- Shared temporary staging. Files left here mean that a publisher stalled. ---
      $fastTempKey = $global:ConfigRootKeys['FastTempBasePathConfigRootKey']
      $fastTempRoot = if ($fastTempKey -and $effectiveSettings -and $effectiveSettings.ContainsKey($fastTempKey)) { $effectiveSettings[$fastTempKey] } else { $null }
      $stagingDirs = @()
      if (-not [string]::IsNullOrWhiteSpace($fastTempRoot)) {
        $stagingDirs += (Join-Path $fastTempRoot 'CobianReflectorBackup')
      }
      foreach ($stagingDir in ($stagingDirs | Select-Object -Unique)) {
        if (-not (Test-Path -LiteralPath $stagingDir)) { continue }
        # The temp staging root is shared across instances, not instance-scoped, so without
        # this guard the same stranded artifact is reported once per instance. Duplicate
        # alerts for one fact are how alert channels get muted, which recreates the silence
        # this function exists to break.
        if (-not $reportedStagingDirs.Add($stagingDir)) { continue }
        $stranded = @(Get-ChildItem -LiteralPath $stagingDir -Recurse -File -Force -ErrorAction SilentlyContinue |
            Where-Object { $_.LastWriteTime -lt $now.AddHours(-$MaxStagingAgeHours) })
        if ($stranded.Count -gt 0) {
          $oldest = ($stranded | Sort-Object LastWriteTime | Select-Object -First 1)
          Add-Finding -Severity 'Warning' -Check 'StaleStaging' -Instance $instance -Database '' `
            -Detail "$($stranded.Count) artifact(s) left in [$stagingDir] beyond $MaxStagingAgeHours hours; oldest [$($oldest.Name)] at $($oldest.LastWriteTime.ToString('yyyy-MM-dd HH:mm')), $($oldest.Length) bytes. The publisher is not draining staging."
        }
      }
    }

    # --- Unencrypted files that a failed backup left in the folder SQL Server writes to. ---
    # The same folder as in Invoke-SqlServerBackup. SQL Server does not need to be reachable.
    foreach ($db in $ProtectedDatabases) {
      $stagingDir = Join-Path $LocalDBsRoot 'PRODUCTION' 'Backup' $db
      try { $staged = @(Get-ChildItem -LiteralPath $stagingDir -File -Force -ErrorAction Stop) }
      catch {
        $filesNotChecked++
        Add-Finding -Severity 'Warning' -Check 'StagingNotChecked' -Instance '' -Database $db `
          -Detail "The staging folder [$stagingDir] could not be read, so unencrypted files left there would go unnoticed: $($_.Exception.Message)"
        continue
      }
      foreach ($file in $staged) {
        if ($file.Name -notmatch '\.bak($|\.)' -or $file.Name -like '*.atapenc*') { continue }
        # A copied file keeps its old write time, so the newer of the two times counts.
        $lastActivity = if ($file.CreationTime -gt $file.LastWriteTime) { $file.CreationTime } else { $file.LastWriteTime }
        if ($lastActivity -ge $now.AddHours(-$MaxStagingAgeHours)) { continue }
        $backupName = $file.Name.TrimStart('.') -replace '\.bak.*$', '.bak'
        $publishedCopy = Join-Path $publicationRootForHost $db "$backupName.gz.atapenc"
        $copyText = if (Test-Path -LiteralPath $publishedCopy -PathType Leaf) { 'An encrypted copy is in the backup folder.' } else { 'No encrypted copy is in the backup folder.' }
        Add-Finding -Severity 'Warning' -Check 'UnencryptedStagedBackup' -Instance '' -Database $db `
          -Detail "Unencrypted backup [$($file.Name)], $([math]::Round($file.Length / 1MB, 1)) MB, $([math]::Floor(($now - $lastActivity).TotalHours)) hours old, was left in [$stagingDir]. $copyText"
      }
    }

    if ($checkedInstances -eq 0) {
      Add-Finding -Severity 'Critical' -Check 'NoInstanceChecked' -Instance '' -Database '' `
        -Detail 'No instance could be reached. This result carries no information about backup health and must never be reported as healthy.'
    }

    $critical = @($findings | Where-Object { $_.Severity -eq 'Critical' })
    $sqlFindings = @($findings | Where-Object { $_.Scope -eq 'SqlServer' })
    $folderFindings = @($findings | Where-Object { $_.Scope -eq 'BackupFolder' })
    $sqlChecked = $checkedInstances -eq @($SqlInstances).Count
    # Without a full backup on record there is nothing to compare the folder with.
    $folderChecked = $filesNotChecked -eq 0 -and $foldersCompared -eq (@($SqlInstances).Count * @($ProtectedDatabases).Count)

    [PSCustomObject]@{
      GeneratedUtc         = (Get-Date).ToUniversalTime()
      ComputerName         = $ComputerName
      Healthy              = ($findings.Count -eq 0)
      FindingCount         = $findings.Count
      CriticalCount        = $critical.Count
      CheckedInstanceCount = $checkedInstances
      StagingRoot          = $LocalDBsRoot
      PublicationRoot      = $publicationRootForHost
      Findings             = $findings.ToArray()
      SqlBackup            = [PSCustomObject]@{
        Checked       = $sqlChecked
        Healthy       = ($sqlChecked -and $sqlFindings.Count -eq 0)
        FindingCount  = $sqlFindings.Count
        CriticalCount = @($sqlFindings | Where-Object { $_.Severity -eq 'Critical' }).Count
        Findings      = $sqlFindings
        Databases     = $databaseSummaries.ToArray()
      }
      BackupFolder         = [PSCustomObject]@{
        Checked       = $folderChecked
        Healthy       = ($folderChecked -and $folderFindings.Count -eq 0)
        FindingCount  = $folderFindings.Count
        CriticalCount = @($folderFindings | Where-Object { $_.Severity -eq 'Critical' }).Count
        Findings      = $folderFindings
      }
    }
  }

  end {
    Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Verbose -Message "$fn complete."
  }
}
