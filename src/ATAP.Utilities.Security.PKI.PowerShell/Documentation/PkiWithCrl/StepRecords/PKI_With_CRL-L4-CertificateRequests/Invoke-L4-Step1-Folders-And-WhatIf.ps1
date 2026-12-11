$ErrorActionPreference = 'Stop'
Import-Module ATAP.Utilities.Security.PKI.PowerShell -RequiredVersion 0.1.6 -WarningAction SilentlyContinue
$caBase   = 'C:\ProgramData\ATAP\PKI\CA'
$requests = 'C:\ProgramData\ATAP\PKI\Requests'
$evidence = 'D:\ATAPArtifacts\AgentWork\Sprint0017\UTAT022\PkiDesign-20261129\Evidence\L-4'
New-Item -ItemType Directory -Path $evidence -Force | Out-Null

'Settings loaded: ' + [bool]$global:settings
'Get-SecretATAP: ' + [bool](Get-Command Get-SecretATAP -ErrorAction SilentlyContinue)

# Step 1: folders and restricted ACL
$issuing = @(
  @{ Org = 'consulting'; Stem = 'issuing-r2-1'; CN = 'ATAP Consulting Issuing CA R2-1'; O = 'ATAP Consulting'; Secret = 'PKI.IssuingCA.Passphrase.ATAPConsulting.A' }
  @{ Org = 'foundation'; Stem = 'issuing-r2-1'; CN = 'ATAP Foundation Issuing CA R2-1'; O = 'ATAP Foundation'; Secret = 'PKI.IssuingCA.Passphrase.ATAPFoundation.A' }
  @{ Org = 'hhertz';     Stem = 'issuing-r1-1'; CN = 'HHERTZ Issuing CA R1-1';          O = 'HHERTZ';          Secret = 'PKI.IssuingCA.Passphrase.HHERTZ.A' }
)
foreach ($path in @($caBase, $requests) + ($issuing | ForEach-Object { Join-Path $caBase "$($_.Org)\$($_.Stem)\private" })) {
  New-Item -ItemType Directory -Path $path -Force | Out-Null
}
foreach ($root in @($caBase, $requests)) {
  $acl = [System.Security.AccessControl.DirectorySecurity]::new()
  $acl.SetAccessRuleProtection($true, $false)
  $inherit = 'ContainerInherit,ObjectInherit'
  $acl.AddAccessRule([System.Security.AccessControl.FileSystemAccessRule]::new('BUILTIN\Administrators', 'FullControl', $inherit, 'None', 'Allow'))
  $acl.AddAccessRule([System.Security.AccessControl.FileSystemAccessRule]::new('NT AUTHORITY\SYSTEM', 'FullControl', $inherit, 'None', 'Allow'))
  if ($root -eq $caBase) {
    $acl.AddAccessRule([System.Security.AccessControl.FileSystemAccessRule]::new("$env:COMPUTERNAME\SvcPkiPublisher", 'ReadAndExecute', $inherit, 'None', 'Allow'))
  }
  Set-Acl -LiteralPath $root -AclObject $acl
}
$aclText = foreach ($root in @($caBase, $requests, (Join-Path $caBase 'foundation\issuing-r2-1\private'))) {
  "== $root"
  (Get-Acl -LiteralPath $root).Access | Select-Object IdentityReference, FileSystemRights, IsInherited | Format-Table -AutoSize | Out-String
}
$aclText | Set-Content -LiteralPath (Join-Path $evidence 'L-4-CaBase-Acl.txt')
$aclText

# Step 2 dry run
foreach ($ca in $issuing) {
  $dir = Join-Path $caBase "$($ca.Org)\$($ca.Stem)"
  New-PkiIssuingCARequest -DistinguishedNameHash (New-DistinguishedNameHash -CN $ca.CN -O $ca.O -C 'US') `
    -EncryptedPrivateKeyPath (Join-Path $dir "private\$($ca.Stem).key.pem") `
    -CertificateRequestPath (Join-Path $requests "$($ca.Org)-$($ca.Stem).csr") `
    -PassPhraseSecretName $ca.Secret -WhatIf
}
'Files under CA tree after dry run: ' + @(Get-ChildItem -LiteralPath $caBase -Recurse -File).Count
'Files under Requests after dry run: ' + @(Get-ChildItem -LiteralPath $requests -Recurse -File).Count
