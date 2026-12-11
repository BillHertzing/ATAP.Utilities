# L-5 step 3: the root ceremony. Run OFFLINE (networking off), elevated, after step 2.
# Creates the three root keys and certificates on drive A, signs the six L-4 requests, makes the three
# empty root CRLs, copies the CA trees to drive B and checks every hash, and writes public files and
# evidence. Passphrases are read only from the step-2 files; none is shown or logged.
param([switch] $Rehearsal)
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'L5-Ceremony-Common.ps1')
$pkiModule = Import-Module ATAP.Utilities.Security.PKI.PowerShell -RequiredVersion 0.1.6 -WarningAction SilentlyContinue -PassThru
# PKI 0.1.6 installed as one .psm1 resolves its default template one folder too high, so pass it explicitly.
$templatePath = Join-Path $pkiModule.ModuleBase 'CertificateRequestConfigurations\PkiCaTemplate.cnf'
if (-not (Test-Path -LiteralPath $templatePath)) { throw "Template not found: $templatePath" }
$d = Get-L5CeremonyDefinition -Rehearsal:$Rehearsal
$openssl = (Get-Command openssl -CommandType Application | Select-Object -First 1).Source
New-Item -ItemType Directory -Path $d.Evidence -Force | Out-Null
$log = [System.Collections.Generic.List[string]]::new()
function Log([string] $text) { $log.Add($text); Write-Host $text }
$stamp = Get-Date -Format 'yyyyMMddTHHmmss'
Log "L-5 root ceremony, rehearsal=$($d.Rehearsal), started $(Get-Date -Format o)"

# --- Guards ---------------------------------------------------------------------------------------
if (-not $d.Rehearsal) {
  $up = @(Get-NetAdapter -Physical -ErrorAction SilentlyContinue | Where-Object Status -eq 'Up')
  if ($up.Count) { throw "Networking is still on: $($up.Name -join ', ') is Up. Turn it off first." }
  foreach ($drive in @(@{ L = $d.DriveA; N = $d.DriveALabel }, @{ L = $d.DriveB; N = $d.DriveBLabel })) {
    $vol = Get-Volume -DriveLetter $drive.L.TrimEnd(':')
    if ($vol.FileSystemLabel -ne $drive.N) { throw "Drive $($drive.L) is '$($vol.FileSystemLabel)', expected '$($drive.N)'." }
  }
  Log 'Networking is off; drive labels match.'
}
foreach ($root in @($d.WorkRoot, $d.BackupRoot)) {
  if (@(Get-ChildItem -LiteralPath $root -Recurse -File -ErrorAction SilentlyContinue).Count) { throw "$root is not empty." }
}
foreach ($csr in $d.CsrSha256.Keys) {
  if ((Get-FileHash -LiteralPath (Join-Path $d.RequestsDir $csr)).Hash -ne $d.CsrSha256[$csr]) { throw "CSR $csr differs from L-4." }
}
foreach ($root in $d.Roots) {
  if (-not (Test-Path -LiteralPath (Get-L5PassphrasePath -Definition $d -Org $root.Org))) { throw "Passphrase file for $($root.Org) is missing. Run step 2." }
}
Log 'Guards passed: work and backup folders empty, CSRs match L-4, passphrase files present.'

# --- Roots ----------------------------------------------------------------------------------------
$rootInfo = @{}
foreach ($root in $d.Roots) {
  $dir  = Join-Path $d.WorkRoot "$($root.Org)\$($root.Stem)"
  $key  = Join-Path $dir "private\$($root.Stem).key.pem"
  $crt  = Join-Path $dir "$($root.Stem).crt"
  $pass = Get-L5PassphrasePath -Definition $d -Org $root.Org
  foreach ($sub in 'private', 'issued', 'crl') { New-Item -ItemType Directory -Path (Join-Path $dir $sub) -Force | Out-Null }
  $cfgArgs = @{
    Role = 'Root'; OrganizationToken = $root.Org; CaFileStem = $root.Stem; CaDirectory = $dir
    CaCertificatePath = $crt; CaPrivateKeyPath = $key; CrlValidityDays = $d.RootCrlDays
    IssuingCaExtendedKeyUsage = $root.IssuingEku; Alias = $d.Alias; Port = $d.Port; TemplatePath = $templatePath; Confirm = $false
  }
  if ($root.Org -eq 'foundation') { $cfgArgs.InterceptionExcludedDnsName = $d.InterceptionExcludedDnsName }
  $cfg = New-PkiCaConfiguration @cfgArgs
  Log "[$($root.Org)] ca.cnf rendered ($($cfg.ProfileCount) CDP lines; CRL URL $($cfg.CrlUrl))"
  $null = New-EncryptedPrivateKey -EncryptedPrivateKeyPath $key -EncryptionKeyPassPhrasePath $pass -ECCurve secp384r1 -Confirm:$false
  Log "[$($root.Org)] root key created: $((Get-Content -LiteralPath $key -TotalCount 1))"
  $null = New-CACertificate -DistinguishedNameHash (New-DistinguishedNameHash -CN $root.CN -O $root.O -C 'US') `
    -EncryptedPrivateKeyPath $key -EncryptionKeyPassPhrasePath $pass -ValidityPeriod 15 -ValidityPeriodUnits years `
    -CertificatePath $crt -CertificateRequestConfigPath $cfg.ConfigurationPath -ExtensionProfile v3_root -Confirm:$false
  Log "[$($root.Org)] root certificate created: $crt"
  $rootInfo[$root.Org] = @{ Dir = $dir; Crt = $crt; Cfg = $cfg.ConfigurationPath; Pass = $pass; Stem = $root.Stem }
}

# --- Subordinates ---------------------------------------------------------------------------------
New-Item -ItemType Directory -Path $d.IssuedDir -Force | Out-Null
$issued = @()
foreach ($s in $d.Subordinates) {
  $r = $rootInfo[$s.Root]
  $out = Join-Path $r.Dir "issued\$($s.Name).crt"
  $null = New-PkiSubordinateCACertificate -CertificateRequestPath (Join-Path $d.RequestsDir $s.Csr) -RootConfigurationPath $r.Cfg `
    -CaProfile $s.Profile -ValidityPeriod $s.Years -ValidityPeriodUnits years -CertificatePath $out `
    -EncryptionKeyPassPhrasePath $r.Pass -Confirm:$false
  Copy-Item -LiteralPath $out -Destination (Join-Path $d.IssuedDir "$($s.Name).crt")
  if ($s.CaCopy) {
    $dest = Join-Path $d.CaBase $s.CaCopy
    New-Item -ItemType Directory -Path (Split-Path $dest -Parent) -Force | Out-Null
    Copy-Item -LiteralPath $out -Destination $dest
  }
  Log "[$($s.Root)] signed $($s.Name) ($($s.Profile), $($s.Years) years)"
  $issued += [pscustomobject]@{ Root = $s.Root; Name = $s.Name; Path = $out; Profile = $s.Profile }
}

# --- Root CRLs ------------------------------------------------------------------------------------
foreach ($org in $rootInfo.Keys) {
  $r = $rootInfo[$org]
  $crl = New-PkiCertificateRevocationList -ConfigurationPath $r.Cfg -CrlValidityDays $d.RootCrlDays -EncryptionKeyPassPhrasePath $r.Pass -Confirm:$false
  $rootInfo[$org].Crl = Join-Path $r.Dir "crl\$($r.Stem).crl"
  Log "[$org] root CRL created: $($rootInfo[$org].Crl)"
}

# --- Checks and evidence --------------------------------------------------------------------------
$fail = [System.Collections.Generic.List[string]]::new()
function Get-CertText([string] $path) { (& $openssl x509 -in $path -noout -text -nameopt RFC2253) -join "`n" }
foreach ($org in $rootInfo.Keys) {
  $r = $rootInfo[$org]
  $text = Get-CertText $r.Crt
  $text | Set-Content -LiteralPath (Join-Path $d.Evidence "$org-$($r.Stem).txt")
  if ($text -notmatch 'CA:TRUE, pathlen:1') { $fail.Add("$org root: pathlen 1 missing") }
  if ($text -match 'CRL Distribution Points') { $fail.Add("$org root: has a CDP") }
  $crlText = (& $openssl crl -in $r.Crl -inform DER -noout -text) -join "`n"
  $crlText | Set-Content -LiteralPath (Join-Path $d.Evidence "$org-$($r.Stem)-crl.txt")
  if ($crlText -notmatch 'No Revoked Certificates') { $fail.Add("$org root CRL is not empty") }
}
foreach ($i in $issued) {
  $r = $rootInfo[$i.Root]
  $text = Get-CertText $i.Path
  $text | Set-Content -LiteralPath (Join-Path $d.Evidence "$($i.Name).txt")
  $verify = (& $openssl verify -CAfile $r.Crt $i.Path 2>&1) -join ' '
  if ($verify -notmatch ': OK') { $fail.Add("$($i.Name): openssl verify said '$verify'") }
  if ($text -notmatch 'CA:TRUE, pathlen:0') { $fail.Add("$($i.Name): pathlen 0 missing") }
  $cdp = "http://$($d.Alias)/pki/$($i.Root)/$($r.Stem).crl"
  if ($text -notmatch [regex]::Escape($cdp)) { $fail.Add("$($i.Name): CDP $cdp missing") }
  if ($i.Profile -eq 'InterceptionCA' -and $text -notmatch 'Name Constraints') { $fail.Add("$($i.Name): name constraints missing") }
  if ($i.Profile -eq 'DeviceIssuingCA' -and $text -match 'Code Signing|Server Authentication') { $fail.Add("$($i.Name): EKU wider than clientAuth") }
}
$leftovers = @(Get-ChildItem -LiteralPath $d.WorkRoot -Recurse -File | Where-Object { $_.DirectoryName -match '\\secrets$' })
if ($leftovers.Count) { $fail.Add("Files in a CA secrets folder: $($leftovers.Count)") }
foreach ($org in $rootInfo.Keys) {
  $keyLine = Get-Content -LiteralPath (Join-Path $rootInfo[$org].Dir "private\$($rootInfo[$org].Stem).key.pem") -TotalCount 1
  if ($keyLine -ne '-----BEGIN ENCRYPTED PRIVATE KEY-----') { $fail.Add("$org root key is not encrypted PEM") }
}

# --- Public files ---------------------------------------------------------------------------------
foreach ($org in $rootInfo.Keys) {
  $pub = Join-Path $d.PublicOut "pki\$org"
  New-Item -ItemType Directory -Path $pub -Force | Out-Null
  Copy-Item -LiteralPath $rootInfo[$org].Crt -Destination (Join-Path $pub "$($rootInfo[$org].Stem).crt")
  Copy-Item -LiteralPath $rootInfo[$org].Crl -Destination (Join-Path $pub "$($rootInfo[$org].Stem).crl")
}
foreach ($i in $issued) {
  Copy-Item -LiteralPath $i.Path -Destination (Join-Path $d.PublicOut ("pki\{0}\{1}.crt" -f $i.Root, ($i.Name -replace "^$($i.Root)-", '')))
}

# --- Backup to drive B ----------------------------------------------------------------------------
New-Item -ItemType Directory -Path $d.BackupRoot -Force | Out-Null
Copy-Item -Path (Join-Path $d.WorkRoot '*') -Destination $d.BackupRoot -Recurse -Force
$manifest = foreach ($f in Get-ChildItem -LiteralPath $d.WorkRoot -Recurse -File) {
  $rel = $f.FullName.Substring($d.WorkRoot.Length).TrimStart('\')
  $copy = Join-Path $d.BackupRoot $rel
  $a = (Get-FileHash -LiteralPath $f.FullName).Hash
  $b = if (Test-Path -LiteralPath $copy) { (Get-FileHash -LiteralPath $copy).Hash } else { 'MISSING' }
  if ($a -ne $b) { $fail.Add("Backup copy differs: $rel") }
  [pscustomobject]@{ Path = $rel; Sha256 = $a; BackupMatches = ($a -eq $b) }
}
Log "Drive B copy: $(@($manifest).Count) files, all match: $(-not ($manifest | Where-Object { -not $_.BackupMatches }))"

# --- Summary --------------------------------------------------------------------------------------
$certs = @($rootInfo.Keys | ForEach-Object { [pscustomobject]@{ Name = "$_-$($rootInfo[$_].Stem)"; Path = $rootInfo[$_].Crt } }) + @($issued | ForEach-Object { [pscustomobject]@{ Name = $_.Name; Path = $_.Path } })
$summary = foreach ($c in $certs) {
  $x = [System.Security.Cryptography.X509Certificates.X509Certificate2]::new($c.Path)
  [pscustomobject]@{ Name = $c.Name; Subject = $x.Subject; Issuer = $x.Issuer; Serial = $x.SerialNumber; NotBefore = $x.NotBefore.ToString('yyyy-MM-dd'); NotAfter = $x.NotAfter.ToString('yyyy-MM-dd'); Thumbprint = $x.Thumbprint; Sha256 = $x.GetCertHashString('SHA256') }
}
$result = [pscustomobject]@{
  Rehearsal = $d.Rehearsal; Finished = (Get-Date -Format o); WorkRoot = $d.WorkRoot; BackupRoot = $d.BackupRoot
  Certificates = $summary; Files = $manifest; Failures = $fail; AllChecksPassed = ($fail.Count -eq 0)
}
$result | ConvertTo-Json -Depth 5 | Set-Content -LiteralPath (Join-Path $d.Evidence "L-5-3-RootCeremony-$stamp.json")
$summary | Format-Table Name, NotAfter, Thumbprint -AutoSize | Out-String -Width 200 | ForEach-Object { Log $_ }
if ($fail.Count) { Log 'CHECKS FAILED:'; $fail | ForEach-Object { Log " - $_" } } else { Log 'ALL CHECKS PASSED' }
$log | Set-Content -LiteralPath (Join-Path $d.Evidence "L-5-3-RootCeremony-$stamp.log")
