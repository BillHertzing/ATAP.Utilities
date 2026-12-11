# L-5 step 2: run ONLINE, just before networking is turned off.
# Copies the three root passphrases from Bitwarden Secrets Manager into restricted files on the local
# disk (not the USB drives), and creates a random wrap passphrase for the 7-Zip copy. Nothing is shown.
# The files are zero-overwritten and deleted by step 6. In -Rehearsal, random test passphrases are used.
param([switch] $Rehearsal)
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'L5-Ceremony-Common.ps1')
$module = Import-Module ATAP.Utilities.Security.PKI.PowerShell -RequiredVersion 0.1.6 -WarningAction SilentlyContinue -PassThru
$d = Get-L5CeremonyDefinition -Rehearsal:$Rehearsal

New-L5RestrictedDirectory -Path $d.CeremonyDir
New-L5RestrictedDirectory -Path $d.SecretsDir
$existing = @(Get-ChildItem -LiteralPath $d.SecretsDir -File)
if ($existing.Count) { throw "The secrets folder already holds $($existing.Count) file(s). Run step 6 first." }

foreach ($root in $d.Roots) {
  $target = Get-L5PassphrasePath -Definition $d -Org $root.Org
  if ($Rehearsal) {
    $null = New-RandomPassPhraseToFile -PassPhrasePath $target -Length 48 -Confirm:$false
  } else {
    $temp = & $module { param($n, $dir) New-PkiTransientPassphraseFile -SecretName $n -Directory $dir } $root.Secret $d.SecretsDir
    Move-Item -LiteralPath $temp -Destination $target
  }
  Write-Host ("Staged {0} -> {1}" -f $root.Secret, (Split-Path $target -Leaf))
}
$null = New-RandomPassPhraseToFile -PassPhrasePath (Join-Path $d.SecretsDir 'wrap.pass') -Length 32 -Confirm:$false
Write-Host 'Created the wrap passphrase file wrap.pass'
Get-ChildItem -LiteralPath $d.SecretsDir -File | Select-Object Name, Length | Format-Table -AutoSize
