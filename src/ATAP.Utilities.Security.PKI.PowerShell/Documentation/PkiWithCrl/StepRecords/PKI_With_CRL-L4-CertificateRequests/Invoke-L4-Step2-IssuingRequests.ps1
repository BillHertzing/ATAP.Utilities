$ErrorActionPreference = 'Stop'
Import-Module ATAP.Utilities.Security.PKI.PowerShell -RequiredVersion 0.1.6 -WarningAction SilentlyContinue
$caBase   = 'C:\ProgramData\ATAP\PKI\CA'
$requests = 'C:\ProgramData\ATAP\PKI\Requests'
$evidence = 'D:\ATAPArtifacts\AgentWork\Sprint0017\UTAT022\PkiDesign-20261129\Evidence\L-4'
$issuing = @(
  @{ Org = 'consulting'; Stem = 'issuing-r2-1'; CN = 'ATAP Consulting Issuing CA R2-1'; O = 'ATAP Consulting'; Secret = 'PKI.IssuingCA.Passphrase.ATAPConsulting.A' }
  @{ Org = 'foundation'; Stem = 'issuing-r2-1'; CN = 'ATAP Foundation Issuing CA R2-1'; O = 'ATAP Foundation'; Secret = 'PKI.IssuingCA.Passphrase.ATAPFoundation.A' }
  @{ Org = 'hhertz';     Stem = 'issuing-r1-1'; CN = 'HHERTZ Issuing CA R1-1';          O = 'HHERTZ';          Secret = 'PKI.IssuingCA.Passphrase.HHERTZ.A' }
)
$results = foreach ($ca in $issuing) {
  $dir = Join-Path $caBase "$($ca.Org)\$($ca.Stem)"
  New-PkiIssuingCARequest -DistinguishedNameHash (New-DistinguishedNameHash -CN $ca.CN -O $ca.O -C 'US') `
    -EncryptedPrivateKeyPath (Join-Path $dir "private\$($ca.Stem).key.pem") `
    -CertificateRequestPath (Join-Path $requests "$($ca.Org)-$($ca.Stem).csr") `
    -PassPhraseSecretName $ca.Secret -Confirm:$false
}
$text = $results | Format-List | Out-String -Width 200
$text | Set-Content -LiteralPath (Join-Path $evidence 'L-4-IssuingCsrs.txt')
$text
