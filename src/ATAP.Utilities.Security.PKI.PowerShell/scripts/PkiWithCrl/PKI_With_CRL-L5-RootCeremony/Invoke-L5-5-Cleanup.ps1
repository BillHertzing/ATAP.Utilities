# L-5 step 5: destroy the staged passphrase files. Run before networking is turned back on.
param([switch] $Rehearsal)
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'L5-Ceremony-Common.ps1')
Import-Module ATAP.Utilities.Security.PKI.PowerShell -RequiredVersion 0.1.6 -WarningAction SilentlyContinue
$d = Get-L5CeremonyDefinition -Rehearsal:$Rehearsal
$files = @(Get-ChildItem -LiteralPath $d.SecretsDir -File -ErrorAction SilentlyContinue)
foreach ($f in $files) { Remove-L5SecretFile -Path $f.FullName; Write-Host "Zero-overwritten and deleted $($f.Name)" }
$left = @(Get-ChildItem -LiteralPath $d.SecretsDir -Force -ErrorAction SilentlyContinue)
$line = "Secrets folder $($d.SecretsDir): $($left.Count) item(s) left after removing $($files.Count) file(s)"
$line | Tee-Object -FilePath (Join-Path $d.Evidence "L-5-5-Cleanup-$(Get-Date -Format 'yyyyMMddTHHmmss').txt")
if ($left.Count) { throw 'Secrets folder is not empty.' }
Clear-History
