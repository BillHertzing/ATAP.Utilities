# Plan L-7: render each issuing CA's ca.cnf and sign its first (empty) CRL, then check the CRL (T-6 style).
# Run on UTAT022 as an Administrator, with pwsh -NonInteractive -File (the profile loads the settings Get-SecretATAP needs).
#
#   -CheckOnly   Read-only preflight: files, key matches certificate, chain to the root, nothing is written.
#   -Rehearsal   The same flow on copies of the three CAs in a restricted throwaway folder, which is then
#                zero-overwritten and deleted. The live CA folders are not touched.
#   (neither)    The live run. It refuses a CA that already has a ca.cnf or a CRL (first CRL only).
#
# Secrets: each passphrase is resolved by SecretName (PKI.IssuingCA.Passphrase.<Org>.A) into a transient,
# ACL-restricted file for openssl -passin, and that file is deleted in a finally block. No key is decrypted to disk.
[CmdletBinding()]
param([switch] $CheckOnly, [switch] $Rehearsal)
$ErrorActionPreference = 'Stop'
if ($CheckOnly -and $Rehearsal) { throw 'Use -CheckOnly or -Rehearsal, not both.' }

Import-Module ATAP.Utilities.Security.PowerShell -WarningAction SilentlyContinue
$module = Get-Module ATAP.Utilities.Security.PKI.PowerShell
if (-not $module -or $module.Version -lt [version]'0.1.7') { throw "PKI module 0.1.7 or later is required; loaded: $($module.Version)." }
$principal = [Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()
if (-not $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) { throw 'Run L-7 from an elevated (Administrator) PowerShell.' }
$openssl = (Get-Command openssl -ErrorAction Stop).Source

$mode = if ($CheckOnly) { 'CheckOnly' } elseif ($Rehearsal) { 'Rehearsal' } else { 'Live' }
$stamp = (Get-Date).ToUniversalTime().ToString('yyyyMMddTHHmmss')
$evidenceDir = 'D:\ATAPArtifacts\AgentWork\Sprint0017\UTAT022\PkiDesign-20261129\Evidence\L-7'
$null = New-Item -ItemType Directory -Path $evidenceDir -Force
$log = Join-Path $evidenceDir "L-7-$mode-$stamp.log"
function Write-L7 { param([string] $Text) $line = "[$((Get-Date).ToString('HH:mm:ss'))] $Text"; $line; Add-Content -LiteralPath $log -Value $line }

$liveRoot = 'C:\ProgramData\ATAP\PKI\CA'
$publicRoot = 'C:\ProgramData\ATAP\PKI\Ceremony\public\pki'
$cas = @(
  [ordered]@{ Org = 'consulting'; Stem = 'issuing-r2-1'; Root = 'root-r2'; Secret = 'PKI.IssuingCA.Passphrase.ATAPConsulting.A' }
  [ordered]@{ Org = 'foundation'; Stem = 'issuing-r2-1'; Root = 'root-r2'; Secret = 'PKI.IssuingCA.Passphrase.ATAPFoundation.A' }
  [ordered]@{ Org = 'hhertz'; Stem = 'issuing-r1-1'; Root = 'root-r1'; Secret = 'PKI.IssuingCA.Passphrase.HHERTZ.A' }
)

# Rehearsal folder: SYSTEM, Administrators and the current user only, no inheritance.
function New-L7RestrictedDirectory {
  param([string] $Path)
  $null = New-Item -ItemType Directory -Path $Path -Force
  $acl = [System.Security.AccessControl.DirectorySecurity]::new()
  $acl.SetAccessRuleProtection($true, $false)
  foreach ($id in @('NT AUTHORITY\SYSTEM', 'BUILTIN\Administrators', [Security.Principal.WindowsIdentity]::GetCurrent().Name)) {
    $acl.AddAccessRule([System.Security.AccessControl.FileSystemAccessRule]::new($id, 'FullControl', 'ContainerInherit,ObjectInherit', 'None', 'Allow'))
  }
  Set-Acl -LiteralPath $Path -AclObject $acl
}
$workRoot = $liveRoot
$rehearsalDir = $null
$checkDir = $null
if ($Rehearsal) {
  $rehearsalDir = "C:\ProgramData\ATAP\PKI\Ceremony\L7-Rehearsal-$stamp"
  New-L7RestrictedDirectory -Path $rehearsalDir
  $workRoot = $rehearsalDir
}
if ($CheckOnly) {
  $checkDir = "C:\ProgramData\ATAP\PKI\Ceremony\L7-Check-$stamp"
  New-L7RestrictedDirectory -Path $checkDir
}

function Remove-L7File {
  param([string] $Path)
  if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) { return }
  $length = (Get-Item -LiteralPath $Path).Length
  if ($length -gt 0) {
    $stream = [System.IO.File]::Open($Path, 'Open', 'Write', 'None')
    try { $stream.Write([byte[]]::new($length), 0, $length); $stream.Flush($true) } finally { $stream.Dispose() }
  }
  Remove-Item -LiteralPath $Path -Force
}

$results = [System.Collections.Generic.List[object]]::new()
$failed = $false
Write-L7 "L-7 $mode on $env:COMPUTERNAME; PKI module $($module.Version); $(& $openssl version)"
try {
  foreach ($c in $cas) {
    $liveDir = Join-Path $liveRoot "$($c.Org)\$($c.Stem)"
    $dir = Join-Path $workRoot "$($c.Org)\$($c.Stem)"
    $r = [ordered]@{ Ca = "$($c.Org)/$($c.Stem)"; Mode = $mode; Checks = [ordered]@{}; Failures = @() }
    try {
      Write-L7 "--- $($r.Ca)"
      if ($Rehearsal) {
        $null = New-Item -ItemType Directory -Path (Join-Path $dir 'private') -Force
        Copy-Item -LiteralPath (Join-Path $liveDir "$($c.Stem).crt") -Destination $dir
        Copy-Item -LiteralPath (Join-Path $liveDir "private\$($c.Stem).key.pem") -Destination (Join-Path $dir 'private')
      }
      $crt = Join-Path $dir "$($c.Stem).crt"
      $key = Join-Path $dir "private\$($c.Stem).key.pem"
      $cnf = Join-Path $dir 'ca.cnf'
      $crlPath = Join-Path $dir "crl\$($c.Stem).crl"
      $rootCrt = Join-Path $publicRoot "$($c.Org)\$($c.Root).crt"

      foreach ($p in @($crt, $key, $rootCrt)) { if (-not (Test-Path -LiteralPath $p -PathType Leaf)) { throw "Missing file: $p" } }
      if (-not $CheckOnly) {
        if (Test-Path -LiteralPath $cnf) { throw "ca.cnf already exists ($cnf). L-7 makes the first CRL only; stopping for this CA." }
        if (Test-Path -LiteralPath $crlPath) { throw "A CRL already exists ($crlPath). L-7 makes the first CRL only; stopping for this CA." }
      }

      $cert = [System.Security.Cryptography.X509Certificates.X509Certificate2]::new($crt)
      $r.Subject = $cert.Subject; $r.Thumbprint = $cert.Thumbprint; $r.NotAfter = $cert.NotAfter.ToString('u')
      $r.Checks.PublicCopyMatches = ((Get-FileHash -LiteralPath $crt).Hash -eq (Get-FileHash -LiteralPath (Join-Path $publicRoot "$($c.Org)\$($c.Stem).crt")).Hash)

      $verify = (& $openssl verify -x509_strict -CAfile $rootCrt $crt 2>&1) -join ' '
      $r.Checks.ChainsToRoot = ($LASTEXITCODE -eq 0 -and $verify -match ': OK$')
      Write-L7 "Chain to $($c.Root): $verify"

      # CheckOnly writes nothing in the CA folder: its transient passphrase goes to the restricted check folder.
      $secretsDir = if ($CheckOnly) { $checkDir } else { Join-Path $dir 'secrets' }
      $null = New-Item -ItemType Directory -Path $secretsDir -Force
      $pass = & $module { param($n, $d) New-PkiTransientPassphraseFile -SecretName $n -Directory $d } $c.Secret $secretsDir
      try {
        $keyPub = (& $openssl pkey -in $key -passin "file:$pass" -pubout 2>$null) -join "`n"
        $keyOk = ($LASTEXITCODE -eq 0)
      } finally { & $module { param($p) Remove-PkiTransientPassphraseFile -Path $p } $pass }
      $certPub = (& $openssl x509 -in $crt -noout -pubkey 2>$null) -join "`n"
      $r.Checks.KeyDecrypts = $keyOk
      $r.Checks.KeyMatchesCertificate = ($keyOk -and $keyPub.Trim() -eq $certPub.Trim())
      Write-L7 "Key decrypts in memory: $keyOk; matches certificate: $($r.Checks.KeyMatchesCertificate)"

      if (-not $CheckOnly) {
        $conf = New-PkiCaConfiguration -Role Issuing -OrganizationToken $c.Org -CaFileStem $c.Stem -CaDirectory $dir -CaCertificatePath $crt -CaPrivateKeyPath $key
        $r.CrlValidityDays = $conf.CrlValidityDays; $r.LeafCdp = $conf.CrlUrl; $r.LeafAia = $conf.CertificateUrl
        Write-L7 "Rendered $($conf.ConfigurationPath): leaf CDP $($conf.CrlUrl), AIA $($conf.CertificateUrl), $($conf.ProfileCount) profiles, CRL $($conf.CrlValidityDays) days"

        $crl = New-PkiCertificateRevocationList -ConfigurationPath $cnf -PassPhraseSecretName $c.Secret -Confirm:$false
        $r.CrlPath = $crl.CrlPath
        $r.CrlSha256 = (Get-FileHash -LiteralPath $crl.CrlPath).Hash
        $r.CrlNumberHex = $crl.CrlNumberHex; $r.ThisUpdate = $crl.ThisUpdate.ToString('u'); $r.NextUpdate = $crl.NextUpdate.ToString('u')
        $r.RevokedCount = @($crl.RevokedSerialNumbers).Count
        $r.Checks.ModuleCheckValid = [bool]$crl.IsValid
        $r.Checks.Der = ($crl.Encoding -eq 'DER')
        $r.Checks.SignatureValid = [bool]$crl.SignatureValid
        $r.Checks.IssuerMatches = [bool]$crl.IssuerMatches
        $r.Checks.AkiMatches = [bool]$crl.AuthorityKeyIdentifierMatches
        $r.Checks.Empty = ($r.RevokedCount -eq 0)
        $r.Checks.NextUpdateAbout30Days = ([math]::Abs(($crl.NextUpdate - $crl.ThisUpdate).TotalDays - $r.CrlValidityDays) -lt 1)

        $osslCrl = (& $openssl crl -inform DER -in $crl.CrlPath -CAfile $crt -noout 2>&1) -join ' '
        $r.Checks.OpenSslVerifies = ($LASTEXITCODE -eq 0 -and $osslCrl -match 'verify OK')
        $text = (& $openssl crl -inform DER -in $crl.CrlPath -noout -text 2>&1) -join "`n"
        $r.Checks.NoRevokedSection = ($text -match 'No Revoked Certificates')
        Write-L7 "CRL $($crl.CrlPath): number $($crl.CrlNumberHex), thisUpdate $($r.ThisUpdate), nextUpdate $($r.NextUpdate), revoked $($r.RevokedCount), openssl: $osslCrl"
        Write-L7 "CRL SHA-256 $($r.CrlSha256)"

        if (-not $Rehearsal) {
          $publicCrl = Join-Path $publicRoot "$($c.Org)\$($c.Stem).crl"
          Copy-Item -LiteralPath $crl.CrlPath -Destination $publicCrl -Force
          $r.PublicCopy = $publicCrl
          $r.Checks.PublicCrlCopyMatches = ((Get-FileHash -LiteralPath $publicCrl).Hash -eq $r.CrlSha256)
          Write-L7 "Copied to the publication staging folder: $publicCrl"
        }
        $r.Checks.SecretsFolderEmpty = (@(Get-ChildItem -LiteralPath $secretsDir -Force).Count -eq 0)
      }
      $r.Failures = @($r.Checks.GetEnumerator() | Where-Object { -not $_.Value } | ForEach-Object Key)
    } catch {
      $r.Failures = @($r.Failures) + "Error: $($_.Exception.Message)"
    }
    if ($r.Failures.Count) { $failed = $true; Write-L7 "FAILED $($r.Ca): $($r.Failures -join '; ')" } else { Write-L7 "PASSED $($r.Ca)" }
    $results.Add([pscustomobject]$r)
  }
} finally {
  if ($checkDir) {
    Get-ChildItem -LiteralPath $checkDir -Recurse -File -Force | ForEach-Object { Remove-L7File -Path $_.FullName }
    Remove-Item -LiteralPath $checkDir -Recurse -Force
  }
  if ($rehearsalDir) {
    Get-ChildItem -LiteralPath $rehearsalDir -Recurse -File -Force | ForEach-Object { Remove-L7File -Path $_.FullName }
    Remove-Item -LiteralPath $rehearsalDir -Recurse -Force
    Write-L7 "Rehearsal folder zero-overwritten and removed: $(-not (Test-Path -LiteralPath $rehearsalDir))"
  }
}

$json = Join-Path $evidenceDir "L-7-$mode-$stamp.json"
[ordered]@{ Step = 'L-7'; Mode = $mode; Host = $env:COMPUTERNAME; RunAt = $stamp; PkiModule = [string]$module.Version; Passed = (-not $failed); Results = $results } |
  ConvertTo-Json -Depth 6 | Set-Content -LiteralPath $json
Write-L7 "Evidence: $json"
if ($failed) { Write-L7 "L-7 $($mode.ToUpper()): FAILED (see above)"; exit 1 }
Write-L7 "L-7 $($mode.ToUpper()): ALL CHECKS PASSED"
