# L-6: accept the interception CA and the two device CA certificates signed at L-5, and set key read.
# Run elevated. -CheckOnly makes no change: it runs the guards and chain checks and shows what would be done.
#
#   Certificate                                  Key read for
#   foundation-interception-r2-utat022           SvcAceOutpost
#   foundation-device-production-r2-1            SvcAceCommander
#   foundation-device-nonproduction-r2-1         local group AceCommanderNonProductionDeviceCA (created empty)
#
# Accepting pairs each certificate with its pending L-4 key in LocalMachine\REQUEST and moves it to
# LocalMachine\My. The new roots are not in machine trust until L-10, so the response is installed with
# AllowUntrustedRoot and the chain is checked here against the L-5 Foundation root instead.
param([switch] $CheckOnly)
$ErrorActionPreference = 'Stop'
$artifacts = 'D:\ATAPArtifacts\AgentWork\Sprint0017\UTAT022\PkiDesign-20261129'
$issuedDir = 'C:\ProgramData\ATAP\PKI\Requests\issued'
$rootPath = 'C:\ProgramData\ATAP\PKI\Ceremony\public\pki\foundation\root-r2.crt'
$rootThumb = '0A67AE1FDB1FB5FF650100FB5BEF6F5B52DD36F2'
$group = 'AceCommanderNonProductionDeviceCA'
$evidenceDir = Join-Path $artifacts 'Evidence\L-6'
New-Item -ItemType Directory -Path $evidenceDir -Force | Out-Null
$stamp = Get-Date -Format 'yyyyMMddTHHmmss'
$log = [System.Collections.Generic.List[string]]::new()
function Log([string] $text) { $log.Add($text); Write-Host $text }
$fail = [System.Collections.Generic.List[string]]::new()

$plan = @(
  [ordered]@{ Name = 'foundation-interception-r2-utat022';   Thumbprint = '4DE54C86282307DB63AB26B1FC3A80F4473482AA'; Reader = 'SvcAceOutpost' }
  [ordered]@{ Name = 'foundation-device-production-r2-1';    Thumbprint = '2DE5287E2AC8B15A2661DA97DDA0FDDCF8271EC9'; Reader = 'SvcAceCommander' }
  [ordered]@{ Name = 'foundation-device-nonproduction-r2-1'; Thumbprint = '5632D5A2303A17438B4A9722486125D3C043AB69'; Reader = $group }
)
Log "L-6 accept and key read, checkOnly=$CheckOnly, started $(Get-Date -Format o)"

# --- Guards ---------------------------------------------------------------------------------------
$principal = [Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()
if (-not $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) { throw 'Run this elevated.' }
$root = [System.Security.Cryptography.X509Certificates.X509Certificate2]::new($rootPath)
if ($root.Thumbprint -ne $rootThumb) { throw "Foundation root at $rootPath is $($root.Thumbprint), expected $rootThumb." }
foreach ($account in 'SvcAceOutpost', 'SvcAceCommander') { $null = Get-LocalUser -Name $account }
$pending = @(Get-ChildItem Cert:\LocalMachine\REQUEST)

foreach ($p in $plan) {
  $crtPath = Join-Path $issuedDir "$($p.Name).crt"
  $x = [System.Security.Cryptography.X509Certificates.X509Certificate2]::new($crtPath)
  if ($x.Thumbprint -ne $p.Thumbprint) { throw "$($p.Name) is $($x.Thumbprint), expected $($p.Thumbprint) from L-5." }
  $p.Path = $crtPath
  $p.Subject = $x.Subject
  $p.InMy = [bool](Get-Item "Cert:\LocalMachine\My\$($p.Thumbprint)" -ErrorAction SilentlyContinue)
  $match = $pending | Where-Object { [Convert]::ToHexString($_.GetPublicKey()) -eq [Convert]::ToHexString($x.GetPublicKey()) }
  $p.PendingRequest = if ($match) { $match.Thumbprint } else { $null }
  if (-not $p.InMy -and -not $match) { throw "$($p.Name): no pending request with its key, and not already accepted." }

  # Chain to the Foundation root only (custom trust; CRLs are not published until L-7).
  $chain = [System.Security.Cryptography.X509Certificates.X509Chain]::new()
  $chain.ChainPolicy.TrustMode = 'CustomRootTrust'
  $null = $chain.ChainPolicy.CustomTrustStore.Add($root)
  $chain.ChainPolicy.RevocationMode = 'NoCheck'
  $p.ChainOk = $chain.Build($x)
  if (-not $p.ChainOk) { $fail.Add("$($p.Name): chain to Foundation Root R2 failed: $(($chain.ChainStatus | ForEach-Object Status) -join ', ')") }
  Log ("[{0}] {1}; pending request {2}; already accepted {3}; chain to root {4}" -f $p.Name, $p.Thumbprint, $p.PendingRequest, $p.InMy, $p.ChainOk)
}
if ($fail.Count) { $fail | ForEach-Object { Log " - $_" }; throw 'Guards failed; nothing was changed.' }

if ($CheckOnly) {
  Log "Would create local group $group if missing (exists now: $([bool](Get-LocalGroup -Name $group -ErrorAction SilentlyContinue)))."
  foreach ($p in $plan) { Log "Would accept $($p.Name) into LocalMachine\My and grant Read on its key to $($p.Reader)." }
  Log 'CHECK ONLY: no change made.'
  $log | Set-Content -LiteralPath (Join-Path $evidenceDir "L-6-CheckOnly-$stamp.txt")
  return
}

# --- Group ------------------------------------------------------------------------------------------
if (-not (Get-LocalGroup -Name $group -ErrorAction SilentlyContinue)) {
  $null = New-LocalGroup -Name $group -Description 'Read: Device Issuing CA R2-NonProduction key'
  Log "Created local group $group (no members)."
}

# --- Accept -----------------------------------------------------------------------------------------
foreach ($p in $plan) {
  if ($p.InMy) { Log "[$($p.Name)] already accepted; skipped."; continue }
  # The .crt files are PEM; pass the DER bytes as plain base64.
  $base64 = [Convert]::ToBase64String([System.Security.Cryptography.X509Certificates.X509Certificate2]::new($p.Path).RawData)
  $enroll = New-Object -ComObject X509Enrollment.CX509Enrollment
  $enroll.Initialize(2)                          # ContextMachine
  $enroll.InstallResponse(4, $base64, 1, '')     # AllowUntrustedRoot; XCN_CRYPT_STRING_BASE64
  Log "[$($p.Name)] accepted into LocalMachine\My."
}

# --- Key read and checks ---------------------------------------------------------------------------
$keysDir = Join-Path $env:ProgramData 'Microsoft\Crypto\Keys'
$results = foreach ($p in $plan) {
  $c = Get-Item "Cert:\LocalMachine\My\$($p.Thumbprint)"
  if (-not $c.HasPrivateKey) { $fail.Add("$($p.Name): no private key after accept"); continue }
  $rsa = [System.Security.Cryptography.X509Certificates.RSACertificateExtensions]::GetRSAPrivateKey($c)
  $keyFile = Join-Path $keysDir $rsa.Key.UniqueName
  if (-not (Test-Path -LiteralPath $keyFile)) { $fail.Add("$($p.Name): key file not found"); continue }
  $exportPolicy = $rsa.Key.ExportPolicy
  $exportBlocked = $false
  try { $null = $rsa.Key.Export([System.Security.Cryptography.CngKeyBlobFormat]::Pkcs8PrivateBlob) } catch { $exportBlocked = $true }
  if ($exportPolicy -ne 'None' -or -not $exportBlocked) { $fail.Add("$($p.Name): key is exportable ($exportPolicy)") }

  $acl = Get-Acl -LiteralPath $keyFile
  $rule = [System.Security.AccessControl.FileSystemAccessRule]::new($p.Reader, 'Read', 'Allow')
  $acl.AddAccessRule($rule)
  Set-Acl -LiteralPath $keyFile -AclObject $acl
  $after = (Get-Acl -LiteralPath $keyFile).Access | ForEach-Object { "$($_.IdentityReference):$($_.FileSystemRights):$($_.AccessControlType)" }
  if (-not ($after | Where-Object { $_ -match [regex]::Escape($p.Reader) + ':Read' })) { $fail.Add("$($p.Name): Read for $($p.Reader) not on the key") }
  $stillPending = [bool](Get-Item "Cert:\LocalMachine\REQUEST\$($p.PendingRequest)" -ErrorAction SilentlyContinue)
  Log ("[{0}] key {1}; export policy {2}; export refused {3}; read for {4}; request still pending {5}" -f $p.Name, $rsa.Key.UniqueName, $exportPolicy, $exportBlocked, $p.Reader, $stillPending)
  [pscustomobject]@{ Name = $p.Name; Thumbprint = $p.Thumbprint; Subject = $p.Subject; Store = 'LocalMachine\My'; KeyName = $rsa.Key.UniqueName
                     ExportPolicy = "$exportPolicy"; ExportRefused = $exportBlocked; KeyAcl = $after; Reader = $p.Reader; ChainToRoot = $p.ChainOk }
}

$summary = [pscustomobject]@{ Finished = (Get-Date -Format o); Group = $group; GroupMembers = @(Get-LocalGroupMember -Name $group | ForEach-Object Name)
                               Certificates = $results; Failures = $fail; AllChecksPassed = ($fail.Count -eq 0) }
$summary | ConvertTo-Json -Depth 4 | Set-Content -LiteralPath (Join-Path $evidenceDir "L-6-AcceptAndKeyRead-$stamp.json")
if ($fail.Count) { Log 'L-6 CHECKS FAILED:'; $fail | ForEach-Object { Log " - $_" } } else { Log 'L-6: ALL CHECKS PASSED' }
$log | Set-Content -LiteralPath (Join-Path $evidenceDir "L-6-AcceptAndKeyRead-$stamp.log")
