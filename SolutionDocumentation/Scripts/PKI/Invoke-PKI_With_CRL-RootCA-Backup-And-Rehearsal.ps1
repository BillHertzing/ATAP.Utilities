# PKI_With_CRL root CA backup (Sprint 0017 plan step L-1): back up the R1 root CA trees per runbook §2.3 and rehearse a restore per §3.
# Bill's go, 2026-11-30: one-off script, Dropbox Backups target (D-12 override), .A passphrases via Get-SecretATAP.
# Never prints a passphrase or private key. Evidence: JSON only (hashes, fingerprints, booleans).
[CmdletBinding()]
param(
  [string[]]$Organization = @('ATAP Foundation', 'ATAP Consulting'),
  [string]$PkiRoot = 'C:\Dropbox\Security\PKI',
  [Parameter(Mandatory)][string]$EvidenceRoot,
  [Parameter(Mandatory)][string]$ScratchRoot
)
$ErrorActionPreference = 'Stop'
$openssl = (Get-Command openssl -ErrorAction Stop).Source
$secretNames = @{ 'ATAP Foundation' = 'PKI.RootCA.Passphrase.ATAPFoundation.A'; 'ATAP Consulting' = 'PKI.RootCA.Passphrase.ATAPConsulting.A' }

function Get-TreeHash([string]$Root, [string[]]$ExcludeTop) {
  Get-ChildItem -LiteralPath $Root -Recurse -File -Force |
    Where-Object { $rel = $_.FullName.Substring($Root.Length + 1); -not ($ExcludeTop | Where-Object { $rel -like "$_\*" }) } |
    Sort-Object FullName |
    ForEach-Object { [ordered]@{ Path = $_.FullName.Substring($Root.Length + 1); Sha256 = (Get-FileHash -Algorithm SHA256 -LiteralPath $_.FullName).Hash } }
}
function Set-RestrictedAcl([string]$Path) {
  $acl = New-Object System.Security.AccessControl.DirectorySecurity
  $acl.SetAccessRuleProtection($true, $false)
  $flags = [System.Security.AccessControl.InheritanceFlags]'ContainerInherit,ObjectInherit'
  foreach ($id in @([System.Security.Principal.WindowsIdentity]::GetCurrent().Name, 'BUILTIN\Administrators', 'NT AUTHORITY\SYSTEM')) {
    $acl.AddAccessRule((New-Object System.Security.AccessControl.FileSystemAccessRule($id, 'FullControl', $flags, 'None', 'Allow')))
  }
  Set-Acl -LiteralPath $Path -AclObject $acl
  Get-ChildItem -LiteralPath $Path -Recurse -Force | ForEach-Object {
    $c = Get-Acl -LiteralPath $_.FullName; $c.SetAccessRuleProtection($false, $false)
    foreach ($r in @($c.Access | Where-Object { -not $_.IsInherited })) { [void]$c.RemoveAccessRule($r) }
    Set-Acl -LiteralPath $_.FullName -AclObject $c
  }
}
function Invoke-Ssl([string[]]$SslArgs) {
  $out = & $openssl @SslArgs 2>&1
  [pscustomobject]@{ ExitCode = $LASTEXITCODE; Output = ($out | ForEach-Object { "$_" }) }
}
function Remove-PassFile([string]$Path) {
  if (Test-Path -LiteralPath $Path) {
    $len = (Get-Item -LiteralPath $Path).Length
    [System.IO.File]::WriteAllBytes($Path, (New-Object byte[] ([Math]::Max($len, 64))))
    Remove-Item -LiteralPath $Path -Force
  }
}

New-Item -ItemType Directory -Path $EvidenceRoot, $ScratchRoot -Force | Out-Null
$stamp = (Get-Date).ToUniversalTime().ToString('yyyyMMddTHHmmssZ')
$results = foreach ($org in $Organization) {
  $caRoot = Join-Path $PkiRoot "$org\RootCA"
  $r = [ordered]@{ Organization = $org; Stamp = $stamp }
  # Pre-checks
  $r.SecretsFolderEmptyBefore = (@(Get-ChildItem -LiteralPath (Join-Path $caRoot 'secrets') -Force -ErrorAction SilentlyContinue).Count -eq 0)
  if (-not $r.SecretsFolderEmptyBefore) { throw "$org RootCA\secrets is not empty; stop and clean up first." }
  $prodBefore = @(Get-TreeHash $caRoot @('secrets'))

  # §2.3 backup: the whole RootCA tree except secrets\ (a superset of the six-file minimum set, matching §1).
  $target = Join-Path $PkiRoot ("{0}\Backups\RootCAFolder{1}-{2}" -f $org, ($org -replace ' ', ''), $stamp)
  if (Test-Path -LiteralPath $target) { throw "Backup target already exists: $target" }
  New-Item -ItemType Directory -Path $target -Force | Out-Null
  foreach ($f in $prodBefore) {
    $dest = Join-Path $target $f.Path
    New-Item -ItemType Directory -Path (Split-Path -Parent $dest) -Force | Out-Null
    Copy-Item -LiteralPath (Join-Path $caRoot $f.Path) -Destination $dest -Force
  }
  $manifest = @(Get-TreeHash $target @())
  $manifest | ConvertTo-Json -Depth 4 | Set-Content -LiteralPath (Join-Path $target 'manifest.json') -Encoding utf8
  Set-RestrictedAcl $target
  $r.BackupPath = $target
  $r.BackupFileCount = $manifest.Count
  $r.BackupMatchesProduction = (($manifest | ForEach-Object { "$($_.Path)|$($_.Sha256)" }) -join "`n") -eq (($prodBefore | ForEach-Object { "$($_.Path)|$($_.Sha256)" }) -join "`n")
  $r.MinimumSetPresent = -not (@('private\root-ca.key.pem', 'public\root-ca.crt', 'database\index.txt', 'database\serial', 'database\crlnumber', 'config\AUdefault.cnf') | Where-Object { -not (Test-Path -LiteralPath (Join-Path $target $_)) })
  $aclNow = Get-Acl -LiteralPath $target
  $r.BackupAclProtected = $aclNow.AreAccessRulesProtected
  $r.BackupAclIdentities = @($aclNow.Access | ForEach-Object { "$($_.IdentityReference)" } | Sort-Object -Unique)
  $r.Manifest = $manifest

  # §3 rehearsal on a scratch copy outside Dropbox.
  $scratch = Join-Path $ScratchRoot ("{0}-{1}" -f ($org -replace ' ', ''), $stamp)
  New-Item -ItemType Directory -Path $scratch -Force | Out-Null
  Set-RestrictedAcl $scratch
  $passFile = Join-Path $scratch 'pass.txt'
  try {
    foreach ($f in $manifest) {
      $dest = Join-Path $scratch $f.Path
      New-Item -ItemType Directory -Path (Split-Path -Parent $dest) -Force | Out-Null
      Copy-Item -LiteralPath (Join-Path $target $f.Path) -Destination $dest -Force
    }
    $restored = @(Get-TreeHash $scratch @())
    $r.RestoredMatchesManifest = (($restored | ForEach-Object { "$($_.Path)|$($_.Sha256)" }) -join "`n") -eq (($manifest | ForEach-Object { "$($_.Path)|$($_.Sha256)" }) -join "`n")
    $key = Join-Path $scratch 'private\root-ca.key.pem'
    $crt = Join-Path $scratch 'public\root-ca.crt'

    $r.PassphraseSecretName = $secretNames[$org]
    $secret = Get-SecretATAP -SecretName $secretNames[$org]
    if ($secret -is [securestring]) { $secret = [System.Net.NetworkCredential]::new('', $secret).Password }
    if ([string]::IsNullOrEmpty($secret)) { throw "Secret $($secretNames[$org]) resolved empty." }
    $r.PassphraseResolved = $true
    [System.IO.File]::WriteAllText($passFile, [string]$secret, (New-Object System.Text.UTF8Encoding($false)))
    $secret = $null

    $chk = Invoke-Ssl @('pkey', '-in', $key, '-passin', "file:$passFile", '-check', '-noout')
    $r.KeyDecryptable = ($chk.ExitCode -eq 0 -and ($chk.Output -match 'valid'))
    $r.KeyCheckMessage = @($chk.Output | Where-Object { $_ -notmatch 'PRIVATE KEY' }) -join ' '
    $pubFromKey = Invoke-Ssl @('pkey', '-in', $key, '-passin', "file:$passFile", '-pubout')
    $pubFromCrt = Invoke-Ssl @('x509', '-in', $crt, '-pubkey', '-noout')
    $r.KeyMatchesCertificate = ($pubFromKey.ExitCode -eq 0 -and $pubFromCrt.ExitCode -eq 0 -and (($pubFromKey.Output -join "`n").Trim() -eq ($pubFromCrt.Output -join "`n").Trim()))
    Remove-PassFile $passFile

    $ver = Invoke-Ssl @('verify', '-CAfile', $crt, $crt)
    $r.CertificateSelfVerify = ($ver.ExitCode -eq 0 -and ($ver.Output -join ' ') -match ': OK')
    $info = Invoke-Ssl @('x509', '-in', $crt, '-noout', '-subject', '-enddate', '-fingerprint', '-sha256')
    $r.Certificate = $info.Output

    $rows = @(Get-Content -LiteralPath (Join-Path $scratch 'database\index.txt') | Where-Object { $_ -ne '' })
    $badRows = @($rows | Where-Object { $_ -notmatch '^[VRE]\t\d{12,14}Z\t(\d{12,14}Z(,[A-Za-z]+)?)?\t[0-9A-Fa-f]+\t[^\t]+\t/.+$' })
    $serial = (Get-Content -LiteralPath (Join-Path $scratch 'database\serial') -Raw).Trim()
    $crlnum = (Get-Content -LiteralPath (Join-Path $scratch 'database\crlnumber') -Raw).Trim()
    $r.IndexRows = $rows.Count
    $r.IndexStatusCounts = ($rows | ForEach-Object { $_.Substring(0, 1) } | Group-Object | ForEach-Object { "$($_.Name)=$($_.Count)" }) -join ', '
    $r.NextSerial = $serial
    $r.NextCrlNumber = $crlnum
    $r.DatabaseParsed = ($badRows.Count -eq 0 -and $serial -match '^[0-9A-Fa-f]+$' -and $crlnum -match '^[0-9A-Fa-f]+$')
  }
  finally {
    Remove-PassFile $passFile
    $r.PassFileRemoved = -not (Test-Path -LiteralPath $passFile)
    Remove-Item -LiteralPath $scratch -Recurse -Force -ErrorAction SilentlyContinue
    $r.ScratchDestroyed = -not (Test-Path -LiteralPath $scratch)
  }

  $prodAfter = @(Get-TreeHash $caRoot @('secrets'))
  $r.ProductionUnchanged = (($prodAfter | ForEach-Object { "$($_.Path)|$($_.Sha256)" }) -join "`n") -eq (($prodBefore | ForEach-Object { "$($_.Path)|$($_.Sha256)" }) -join "`n")
  $r.SecretsFolderEmptyAfter = (@(Get-ChildItem -LiteralPath (Join-Path $caRoot 'secrets') -Force -ErrorAction SilentlyContinue).Count -eq 0)
  $r.RehearsalPassed = [bool]($r.BackupMatchesProduction -and $r.MinimumSetPresent -and $r.BackupAclProtected -and $r.RestoredMatchesManifest -and $r.KeyDecryptable -and $r.KeyMatchesCertificate -and $r.CertificateSelfVerify -and $r.DatabaseParsed -and $r.PassFileRemoved -and $r.ScratchDestroyed)
  [pscustomobject]$r
}

$summary = [ordered]@{
  Task = 'PKI_With_CRL-RootCA-Backup (L-1)'; Host = $env:COMPUTERNAME; RunAtUtc = (Get-Date).ToUniversalTime().ToString('o'); OpenSsl = (& $openssl version)
  AllRehearsalsPassed = -not ($results | Where-Object { -not $_.RehearsalPassed })
  ProductionUntouched = -not ($results | Where-Object { -not $_.ProductionUnchanged })
  Results = $results
}
$out = Join-Path $EvidenceRoot "PKI_With_CRL-RootCA-Backup-And-Restore-Rehearsal-$stamp.json"
$summary | ConvertTo-Json -Depth 6 | Set-Content -LiteralPath $out -Encoding utf8
$results | Select-Object Organization, BackupFileCount, BackupMatchesProduction, BackupAclProtected, RestoredMatchesManifest, KeyDecryptable, KeyMatchesCertificate, CertificateSelfVerify, DatabaseParsed, IndexRows, NextSerial, NextCrlNumber, ProductionUnchanged, RehearsalPassed | Format-List
"AllRehearsalsPassed: $($summary.AllRehearsalsPassed)  ProductionUntouched: $($summary.ProductionUntouched)"
"Evidence: $out"
