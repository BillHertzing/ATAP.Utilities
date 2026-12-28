# L-7 read-only probe: settings, URLs, and whether each issuing passphrase resolves (length only, value never printed).
$ErrorActionPreference = 'Stop'
Import-Module ATAP.Utilities.Security.PowerShell -WarningAction SilentlyContinue
"PKI module: $((Get-Module ATAP.Utilities.Security.PKI.PowerShell).Version)"
$pki = $global:settings[$global:configRootKeys['PkiConfigRootKey']]
if ($pki) { foreach ($k in 'IssuingCrlValidityDays', 'RootCrlValidityDays', 'CrlAlias', 'CrlPort', 'CrlWarningDays', 'CrlCriticalDays') { "Pki.$k = $($pki[$k])" } } else { 'Pki settings key not found; keys: ' + (($global:configRootKeys.Keys | Where-Object { $_ -match 'Pki' }) -join ', ') }
foreach ($o in @(@('consulting', 'issuing-r2-1', 'ATAPConsulting'), @('foundation', 'issuing-r2-1', 'ATAPFoundation'), @('hhertz', 'issuing-r1-1', 'HHERTZ'))) {
  $u = Get-PkiDistributionUrl -OrganizationToken $o[0] -CaFileStem $o[1]
  "$($o[0])/$($o[1]): CRL $($u.CrlUrl); AIA $($u.CertificateUrl)"
  $name = "PKI.IssuingCA.Passphrase.$($o[2]).A"
  try { $v = Get-SecretATAP -SecretName $name -SecretStoreType 'BitwardenSecretsManager'; "  $name resolves: $([bool]$v) (length $(([string]$v).Length))" } catch { "  $name FAILED: $($_.Exception.Message)" } finally { $v = $null }
}
"openssl: $((Get-Command openssl -ErrorAction SilentlyContinue).Source) $(& openssl version)"
