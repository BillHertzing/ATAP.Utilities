# L-5 step 4: paper escrow and the wrapped copy. Run OFFLINE by Bill only, in his own window.
# Shows each secret ONE AT A TIME for writing on paper, then clears the screen. Then 7-Zip makes an
# AES-256 archive of drive A's CA trees; 7-Zip asks for the wrap passphrase, which Bill types FROM THE
# PAPER (this proves the paper copy is right). The archive is attached to Bitwarden after networking is back.
param([switch] $SkipPaper)
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'L5-Ceremony-Common.ps1')
Import-Module ATAP.Utilities.Security.PKI.PowerShell -RequiredVersion 0.1.6 -WarningAction SilentlyContinue
$d = Get-L5CeremonyDefinition

function Show-ForPaper([string] $label, [string] $value) {
  Clear-Host
  Write-Host "Write this on the paper sheet, labelled exactly:" -ForegroundColor Yellow
  Write-Host ''
  Write-Host "  $label" -ForegroundColor Cyan
  Write-Host ''
  Write-Host "  $value"
  Write-Host ''
  $null = Read-Host 'Press Enter when it is written and checked'
  Clear-Host
}

if (-not $SkipPaper) {
  foreach ($root in $d.Roots) {
    $value = (Get-Content -LiteralPath (Get-L5PassphrasePath -Definition $d -Org $root.Org) -Raw).TrimEnd("`r", "`n")
    Show-ForPaper "Root passphrase: $($root.Secret)" $value
    $value = $null
  }
  $value = (Get-Content -LiteralPath (Join-Path $d.SecretsDir 'wrap.pass') -Raw).TrimEnd("`r", "`n")
  Show-ForPaper "7-Zip wrap passphrase for RootCA-Wrapped-$(Get-Date -Format 'yyyy-MM-dd').7z (NOT stored in Bitwarden)" $value
  $value = $null
  foreach ($drive in @(@{ L = $d.DriveA; N = $d.DriveALabel }, @{ L = $d.DriveB; N = $d.DriveBLabel })) {
    $rp = (Get-BitLockerVolume -MountPoint $drive.L).KeyProtector | Where-Object KeyProtectorType -eq 'RecoveryPassword'
    foreach ($p in $rp) { Show-ForPaper "BitLocker recovery key, drive $($drive.N) ($($drive.L)), ID $($p.KeyProtectorId)" $p.RecoveryPassword }
  }
}

$sevenZip = (Get-Command 7z -CommandType Application | Select-Object -First 1).Source
$archive = Join-Path $d.CeremonyDir ("RootCA-Wrapped-{0}.7z" -f (Get-Date -Format 'yyyy-MM-dd'))
if (Test-Path -LiteralPath $archive) { throw "$archive already exists." }
# 7-Zip's own password prompt fails under the Chocolatey shim (found 2026-12-01), so PowerShell reads the passphrase.
# The archive is made from the staged wrap.pass; the paper is then proven by typing it for the test.
$wrap = (Get-Content -LiteralPath (Join-Path $d.SecretsDir 'wrap.pass') -Raw).TrimEnd("`r", "`n")
Write-Host 'Creating the wrapped copy.' -ForegroundColor Yellow
& $sevenZip a -t7z -mhe=on -mx=9 "-p$wrap" $archive $d.WorkRoot | Out-Null
$code = $LASTEXITCODE; $wrap = $null
if ($code -ne 0) { throw "7-Zip failed: $code" }
$typed = Read-Host 'Testing the archive. Type the WRAP passphrase from the paper' -MaskInput
& $sevenZip t "-p$typed" $archive | Select-Object -Last 4
$code = $LASTEXITCODE; $typed = $null
if ($code -ne 0) { throw "7-Zip test with the paper passphrase failed: $code. Check the paper against wrap.pass and test again; the archive itself need not be rebuilt." }
$hash = (Get-FileHash -LiteralPath $archive).Hash
"Wrapped copy: $archive SHA256 $hash" | Tee-Object -FilePath (Join-Path $d.Evidence 'L-5-4-WrappedCopy.txt')
