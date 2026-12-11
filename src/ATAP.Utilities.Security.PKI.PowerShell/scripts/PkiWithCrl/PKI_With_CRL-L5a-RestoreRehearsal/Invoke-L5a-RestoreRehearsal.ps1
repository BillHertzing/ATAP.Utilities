# L-5a: restore rehearsal from ONE copy of the root CA trees. Run elevated, with your normal profile.
#   -Source DriveA   restore from F:\ATAP-PKI (label CAONSITE)
#   -Source DriveB   restore from H:\ATAP-PKI (label CAOFFSITE)
#   -Source Wrapped  restore from the 7-Zip copy downloaded from Bitwarden (-ArchivePath); you type the wrap
#                    passphrase from the paper at a masked prompt
# For each root it: checks every restored file against the L-5 manifest (SHA-256), checks the root certificate
# thumbprint, decrypts the root key IN MEMORY with its passphrase from Secrets Manager and checks it matches the
# certificate, checks the root CRL and every certificate the root signed, and signs and verifies a throwaway
# CSR. Then it destroys the working copy. No passphrase or decrypted key is shown, logged or written to disk
# except the short-lived restricted -passin file, which is zero-overwritten and deleted.
param(
  [Parameter(Mandatory)] [ValidateSet('DriveA', 'DriveB', 'Wrapped')] [string] $Source,
  [string] $ArchivePath,
  [switch] $Rehearsal,
  [string] $RehearsalWrapPassphraseFile
)
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot '..\PKI_With_CRL-L5-RootCeremony\L5-Ceremony-Common.ps1')
$module = Import-Module ATAP.Utilities.Security.PKI.PowerShell -RequiredVersion 0.1.6 -WarningAction SilentlyContinue -PassThru
$d = Get-L5CeremonyDefinition -Rehearsal:$Rehearsal
$openssl = (Get-Command openssl -CommandType Application | Select-Object -First 1).Source
$artifacts = 'D:\ATAPArtifacts\AgentWork\Sprint0017\UTAT022\PkiDesign-20261129'
$evidenceDir = if ($Rehearsal) { Join-Path $artifacts 'Rehearsal\L-5a\Evidence' } else { Join-Path $artifacts 'Evidence\L-5a' }
New-Item -ItemType Directory -Path $evidenceDir -Force | Out-Null
$stamp = Get-Date -Format 'yyyyMMddTHHmmss'
$log = [System.Collections.Generic.List[string]]::new()
function Log([string] $text) { $log.Add($text); Write-Host $text }
$fail = [System.Collections.Generic.List[string]]::new()
Log "L-5a restore rehearsal from $Source, rehearsal=$($d.Rehearsal), started $(Get-Date -Format o)"

# --- What L-5 produced: the newest ceremony JSON that passed -------------------------------------------
$l5Evidence = $d.Evidence
$l5 = Get-ChildItem -LiteralPath $l5Evidence -Filter 'L-5-3-RootCeremony-*.json' | Sort-Object Name -Descending |
  ForEach-Object { Get-Content -LiteralPath $_.FullName -Raw | ConvertFrom-Json } | Where-Object AllChecksPassed | Select-Object -First 1
if (-not $l5) { throw "No passing L-5 ceremony JSON in $l5Evidence." }
$expectedFiles = @{}; foreach ($f in $l5.Files) { $expectedFiles[$f.Path] = $f.Sha256 }
$expectedThumb = @{}; foreach ($c in $l5.Certificates) { $expectedThumb[$c.Name] = $c.Thumbprint }
Log "L-5 manifest: $($expectedFiles.Count) files, finished $($l5.Finished)"

# --- Working area: restricted, outside the USB drives ----------------------------------------------
$scratch = Join-Path $d.CeremonyDir "L5a-$Source-$stamp"
New-L5RestrictedDirectory -Path $scratch
$restored = Join-Path $scratch 'restore'
$secrets = Join-Path $scratch 'secrets'
New-Item -ItemType Directory -Path $restored, $secrets -Force | Out-Null
$passFiles = @()
try {
  # --- Restore ---------------------------------------------------------------------------------------
  switch ($Source) {
    { $_ -in 'DriveA', 'DriveB' } {
      $from = if ($Source -eq 'DriveA') { $d.WorkRoot } else { $d.BackupRoot }
      if (-not $d.Rehearsal) {
        $letter = if ($Source -eq 'DriveA') { $d.DriveA } else { $d.DriveB }
        $label = if ($Source -eq 'DriveA') { $d.DriveALabel } else { $d.DriveBLabel }
        $vol = Get-Volume -DriveLetter $letter.TrimEnd(':') -ErrorAction SilentlyContinue
        if (-not $vol) { throw "Drive $letter is not mounted. Insert the $label drive and unlock it with BitLocker." }
        if ($vol.FileSystemLabel -ne $label) { throw "Drive $letter is '$($vol.FileSystemLabel)', expected '$label'." }
      }
      if (-not (Test-Path -LiteralPath $from)) { throw "$from not found." }
      Copy-Item -LiteralPath $from -Destination (Join-Path $restored 'ATAP-PKI') -Recurse
      Log "Copied $from into the working area."
    }
    'Wrapped' {
      if (-not $ArchivePath -or -not (Test-Path -LiteralPath $ArchivePath)) { throw "Give -ArchivePath: the .7z downloaded from Bitwarden." }
      Log "Archive $ArchivePath SHA256 $((Get-FileHash -LiteralPath $ArchivePath).Hash)"
      $sevenZip = (Get-Command 7z -CommandType Application | Select-Object -First 1).Source
      $wrap = if ($RehearsalWrapPassphraseFile) { (Get-Content -LiteralPath $RehearsalWrapPassphraseFile -Raw).TrimEnd("`r", "`n") }
              else { Read-Host 'Type the 7-Zip WRAP passphrase from the paper' -MaskInput }
      & $sevenZip x "-p$wrap" "-o$restored" -y $ArchivePath | Out-Null
      $code = $LASTEXITCODE; $wrap = $null
      if ($code -ne 0) { throw "7-Zip could not extract the archive (exit $code). Check the wrap passphrase." }
      Log 'Extracted the wrapped copy into the working area.'
    }
  }
  $tree = Join-Path $restored 'ATAP-PKI'
  if (-not (Test-Path -LiteralPath $tree)) { throw "The restore has no ATAP-PKI folder." }

  # --- Every file matches the L-5 manifest -----------------------------------------------------------
  $seen = @{}
  foreach ($f in Get-ChildItem -LiteralPath $tree -Recurse -File) {
    $rel = $f.FullName.Substring($tree.Length).TrimStart('\')
    $seen[$rel] = $true
    if (-not $expectedFiles.ContainsKey($rel)) { $fail.Add("Unexpected file: $rel"); continue }
    if ((Get-FileHash -LiteralPath $f.FullName).Hash -ne $expectedFiles[$rel]) { $fail.Add("Hash differs: $rel") }
  }
  foreach ($rel in $expectedFiles.Keys) { if (-not $seen[$rel]) { $fail.Add("Missing file: $rel") } }
  Log "Manifest: $($seen.Count) of $($expectedFiles.Count) files restored; problems so far: $($fail.Count)"

  # --- Per root ----------------------------------------------------------------------------------------
  $results = foreach ($root in $d.Roots) {
    $dir = Join-Path $tree "$($root.Org)\$($root.Stem)"
    $crt = Join-Path $dir "$($root.Stem).crt"
    $key = Join-Path $dir "private\$($root.Stem).key.pem"
    $crl = Join-Path $dir "crl\$($root.Stem).crl"
    $r = [ordered]@{ Root = "$($root.Org)-$($root.Stem)"; Thumbprint = $null; ThumbprintMatches = $false; KeyMatchesCertificate = $false
                     CrlVerifies = $false; IssuedVerified = 0; ThrowawaySigned = $false }
    $x = [System.Security.Cryptography.X509Certificates.X509Certificate2]::new($crt)
    $r.Thumbprint = $x.Thumbprint
    $r.ThumbprintMatches = ($x.Thumbprint -eq $expectedThumb[$r.Root])
    if (-not $r.ThumbprintMatches) { $fail.Add("$($r.Root): thumbprint differs from L-5") }

    # Passphrase into a short-lived restricted file.
    if ($d.Rehearsal) { $pass = Join-Path $secrets "$($root.Org).pass"; Copy-Item -LiteralPath (Get-L5PassphrasePath -Definition $d -Org $root.Org) -Destination $pass }
    else { $pass = & $module { param($n, $dir) New-PkiTransientPassphraseFile -SecretName $n -Directory $dir } $root.Secret $secrets }
    $passFiles += $pass
    try {
      $keyPub = (& $openssl pkey -in $key -passin "file:$pass" -pubout 2>$null) -join "`n"
      $crtPub = (& $openssl x509 -in $crt -noout -pubkey) -join "`n"
      $r.KeyMatchesCertificate = ($LASTEXITCODE -eq 0 -and $keyPub -and $keyPub -eq $crtPub)
      if (-not $r.KeyMatchesCertificate) { $fail.Add("$($r.Root): key did not decrypt with $($root.Secret) or does not match the certificate") }

      $crlOut = (& $openssl crl -in $crl -inform DER -CAfile $crt -noout 2>&1) -join ' '
      $r.CrlVerifies = ($crlOut -match 'verify OK')
      if (-not $r.CrlVerifies) { $fail.Add("$($r.Root): CRL did not verify ('$crlOut')") }

      foreach ($i in Get-ChildItem -LiteralPath (Join-Path $dir 'issued') -Filter '*.crt' -ErrorAction SilentlyContinue) {
        $v = (& $openssl verify -CAfile $crt $i.FullName 2>&1) -join ' '
        if ($v -match ': OK') { $r.IssuedVerified++ } else { $fail.Add("$($r.Root): $($i.Name) did not verify") }
      }

      # Throwaway CSR, signed by the restored root key, then verified.
      $tk = Join-Path $scratch "$($root.Org)-throwaway.key"; $tc = Join-Path $scratch "$($root.Org)-throwaway.csr"; $tt = Join-Path $scratch "$($root.Org)-throwaway.crt"
      & $openssl req -new -newkey ec -pkeyopt ec_paramgen_curve:P-256 -noenc -keyout $tk -out $tc -subj "/CN=L-5a restore rehearsal throwaway $($root.Org)" 2>$null
      $serial = '0x' + [System.Convert]::ToHexString([System.Security.Cryptography.RandomNumberGenerator]::GetBytes(16))
      & $openssl x509 -req -in $tc -CA $crt -CAkey $key -passin "file:$pass" -days 1 -set_serial $serial -out $tt 2>$null
      $v = (& $openssl verify -CAfile $crt $tt 2>&1) -join ' '
      $r.ThrowawaySigned = ($v -match ': OK')
      if (-not $r.ThrowawaySigned) { $fail.Add("$($r.Root): throwaway signing failed ('$v')") }
    } finally {
      if ($d.Rehearsal) { Remove-Item -LiteralPath $pass -Force -ErrorAction SilentlyContinue } else { & $module { param($p) Remove-PkiTransientPassphraseFile -Path $p } $pass }
    }
    Log ("[{0}] thumbprint {1} match={2}; key matches={3}; CRL verifies={4}; issued verified={5}; throwaway signed={6}" -f `
      $r.Root, $r.Thumbprint, $r.ThumbprintMatches, $r.KeyMatchesCertificate, $r.CrlVerifies, $r.IssuedVerified, $r.ThrowawaySigned)
    [pscustomobject]$r
  }
} finally {
  # --- Destroy the working copy --------------------------------------------------------------------------
  foreach ($p in $passFiles) { if (Test-Path -LiteralPath $p) { & $module { param($q) Remove-PkiTransientPassphraseFile -Path $q } $p } }
  foreach ($k in Get-ChildItem -LiteralPath $scratch -Recurse -File -ErrorAction SilentlyContinue | Where-Object { $_.Name -match '\.(key|pem)$' }) {
    $bytes = [byte[]]::new($k.Length); [System.IO.File]::WriteAllBytes($k.FullName, $bytes)
  }
  Remove-Item -LiteralPath $scratch -Recurse -Force -ErrorAction SilentlyContinue
  $left = Test-Path -LiteralPath $scratch
  if ($left) { $fail.Add("Working area not removed: $scratch") }
  Log "Working area destroyed: $(-not $left)"
}

$summary = [pscustomobject]@{
  Source = $Source; Rehearsal = $d.Rehearsal; Finished = (Get-Date -Format o); ManifestFiles = $expectedFiles.Count
  Archive = if ($Source -eq 'Wrapped') { Split-Path $ArchivePath -Leaf } else { $null }
  Roots = $results; Failures = $fail; AllChecksPassed = ($fail.Count -eq 0)
}
$summary | ConvertTo-Json -Depth 4 | Set-Content -LiteralPath (Join-Path $evidenceDir "L-5a-$Source-$stamp.json")
if ($fail.Count) { Log "RESTORE FROM $($Source.ToUpper()) FAILED:"; $fail | ForEach-Object { Log " - $_" } } else { Log "RESTORE FROM $($Source.ToUpper()): ALL CHECKS PASSED" }
$log | Set-Content -LiteralPath (Join-Path $evidenceDir "L-5a-$Source-$stamp.log")
