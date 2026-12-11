# L-5 step 1: read-only preflight. Safe to run any time, online.
param([switch] $Rehearsal)
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'L5-Ceremony-Common.ps1')
Import-Module ATAP.Utilities.Security.PKI.PowerShell -RequiredVersion 0.1.6 -WarningAction SilentlyContinue
$d = Get-L5CeremonyDefinition -Rehearsal:$Rehearsal
$problems = [System.Collections.Generic.List[string]]::new()
$out = [System.Collections.Generic.List[string]]::new()
function Note([string] $text) { $out.Add($text); Write-Host $text }

$isAdmin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
Note "Elevated: $isAdmin"; if (-not $isAdmin) { $problems.Add('Not elevated') }
Note "PKI module: $((Get-Module ATAP.Utilities.Security.PKI.PowerShell).Version)"
$openssl = (Get-Command openssl -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1).Source
Note "OpenSSL: $openssl $(if ($openssl) { & $openssl version })"; if (-not $openssl) { $problems.Add('OpenSSL not found') }
$sevenZip = (Get-Command 7z -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1).Source
Note "7-Zip: $sevenZip"; if (-not $sevenZip) { $problems.Add('7-Zip not found') }

if (-not $Rehearsal) {
  foreach ($drive in @(@{ L = $d.DriveA; N = $d.DriveALabel }, @{ L = $d.DriveB; N = $d.DriveBLabel })) {
    $vol = Get-Volume -DriveLetter $drive.L.TrimEnd(':') -ErrorAction SilentlyContinue
    $bl  = Get-BitLockerVolume -MountPoint $drive.L -ErrorAction SilentlyContinue
    Note ("Drive {0}: label={1} free={2:N1} GB BitLocker={3} lock={4}" -f $drive.L, $vol.FileSystemLabel, ($vol.SizeRemaining / 1GB), $bl.ProtectionStatus, $bl.LockStatus)
    if ($vol.FileSystemLabel -ne $drive.N) { $problems.Add("Drive $($drive.L) label is '$($vol.FileSystemLabel)', expected '$($drive.N)'") }
    if ("$($bl.ProtectionStatus)" -ne 'On' -or "$($bl.LockStatus)" -ne 'Unlocked') { $problems.Add("Drive $($drive.L) must be BitLocker-protected and unlocked") }
  }
}
foreach ($root in @($d.WorkRoot, $d.BackupRoot)) {
  $files = @(Get-ChildItem -LiteralPath $root -Recurse -File -ErrorAction SilentlyContinue)
  Note "$root existing files: $($files.Count)"
  if ($files.Count -gt 0) { $problems.Add("$root is not empty") }
}
foreach ($csr in $d.CsrSha256.Keys) {
  $path = Join-Path $d.RequestsDir $csr
  $hash = if (Test-Path -LiteralPath $path) { (Get-FileHash -LiteralPath $path).Hash } else { 'MISSING' }
  $ok = $hash -eq $d.CsrSha256[$csr]
  Note "CSR $csr matches L-4: $ok"
  if (-not $ok) { $problems.Add("CSR $csr differs from L-4 ($hash)") }
}
$pending = @(Get-ChildItem Cert:\LocalMachine\REQUEST | Where-Object Subject -like '*ATAP Foundation*')
Note "Pending Windows requests: $($pending.Count) (expect 3)"
if ($pending.Count -ne 3) { $problems.Add('Expected 3 pending Windows requests') }

Note ''
if ($problems.Count) { Note 'PREFLIGHT: PROBLEMS'; $problems | ForEach-Object { Note " - $_" } } else { Note 'PREFLIGHT: OK' }
New-Item -ItemType Directory -Path $d.Evidence -Force | Out-Null
$out | Set-Content -LiteralPath (Join-Path $d.Evidence ("L-5-1-Preflight-{0}.txt" -f (Get-Date -Format 'yyyyMMddTHHmmss')))
