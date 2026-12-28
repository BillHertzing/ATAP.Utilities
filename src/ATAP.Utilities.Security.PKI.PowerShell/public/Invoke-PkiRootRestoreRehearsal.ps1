function Invoke-PkiRootRestoreRehearsal {
  <#
  .SYNOPSIS
  Restores one backup copy of the root CA trees into a throwaway folder, proves every root is usable, then destroys the copy.
  .DESCRIPTION
  The restore rehearsal of plan L-5a (formerly Invoke-L5a-RestoreRehearsal.ps1), made repeatable
  for periodic backup drills. From one copy (a folder such as a BitLocker USB drive's ATAP-PKI
  tree, or the wrapped 7-Zip archive):

  1. Copies or extracts the tree into a restricted working folder (never works on the source).
  2. Checks every restored file against the ceremony manifest (SHA-256): no file missing,
     changed or unexpected.
  3. For each root (<tree>\<Org>\<Stem>): the certificate thumbprint equals the manifest's; the
     key decrypts in memory with its passphrase (by SecretName) and matches the certificate; the
     root CRL verifies (Test-PkiCertificateRevocationList, signature and issuer); every
     certificate in issued\ verifies against the root; and a throwaway one-day certificate is
     signed by the restored key and verified.
  4. Zero-overwrites and deletes the working folder, including the throwaway key.

  The manifest is the ceremony evidence JSON: Files (Path relative to the tree, Sha256) and
  Certificates (Name '<Org>-<Stem>', Thumbprint).

  No passphrase or decrypted key is returned, logged or written to disk, except the short-lived
  restricted -passin file, which is zero-overwritten and deleted. The 7-Zip wrap passphrase is
  passed to 7z.exe as its -p argument (7-Zip has no other non-interactive input); run on a host
  where other users cannot list process command lines.
  .PARAMETER SourcePath
  The restored-from copy of the tree (the folder that holds <Org>\<Stem>\...).
  .PARAMETER ArchivePath
  The wrapped 7-Zip archive instead of a folder. It must contain an ATAP-PKI folder.
  .PARAMETER WrapPassphrase
  The archive's wrap passphrase. Prompted (masked) when not given.
  .PARAMETER ExpectedVolumeLabel
  With -SourcePath on a removable drive: the volume label it must carry (for example CAONSITE).
  .PARAMETER ManifestPath
  The ceremony evidence JSON with Files and Certificates.
  .PARAMETER Root
  The roots to prove: objects with Org, Stem and PassPhraseSecretName.
  .PARAMETER WorkingDirectory
  Parent for the restricted working folder. Default: the system temporary folder.
  .PARAMETER EvidencePath
  Folder for the JSON evidence file (PkiRootRestoreRehearsal-<Source>-<UTC stamp>.json).
  .PARAMETER SecretStoreType
  Secret store selector passed to Get-SecretATAP.
  .OUTPUTS
  System.Management.Automation.PSCustomObject with per-root results, Failures and AllChecksPassed.
  .EXAMPLE
  $roots = @(@{ Org = 'foundation'; Stem = 'root-r2'; PassPhraseSecretName = 'PKI.RootCA.Passphrase.ATAPFoundation.A' })
  Invoke-PkiRootRestoreRehearsal -SourcePath 'F:\ATAP-PKI' -ExpectedVolumeLabel CAONSITE -ManifestPath $manifest -Root $roots -EvidencePath $evidence
  .EXAMPLE
  Invoke-PkiRootRestoreRehearsal -ArchivePath 'D:\Downloads\ATAP-PKI.7z' -ManifestPath $manifest -Root $roots -EvidencePath $evidence
  .NOTES
  Reads the root passphrases and decrypts the root keys in memory. A live rehearsal is a HITL step.
  .LINK
  https://github.com/whertzing/ATAP.Utilities
  #>
  [CmdletBinding(SupportsShouldProcess = $true, ConfirmImpact = 'High', DefaultParameterSetName = 'Folder')]
  [OutputType([PSCustomObject])]
  param(
    [Parameter(Mandatory, ParameterSetName = 'Folder')] [ValidateScript({ Test-Path -LiteralPath $_ -PathType Container })] [string] $SourcePath,
    [Parameter(Mandatory, ParameterSetName = 'Archive')] [ValidateScript({ Test-Path -LiteralPath $_ -PathType Leaf })] [string] $ArchivePath,
    [Parameter(ParameterSetName = 'Archive')] [securestring] $WrapPassphrase,
    [Parameter(ParameterSetName = 'Folder')] [string] $ExpectedVolumeLabel,
    [Parameter(Mandatory)] [ValidateScript({ Test-Path -LiteralPath $_ -PathType Leaf })] [string] $ManifestPath,
    [Parameter(Mandatory)] [ValidateNotNullOrEmpty()] [object[]] $Root,
    [string] $WorkingDirectory = [System.IO.Path]::GetTempPath(),
    [Parameter(Mandatory)] [ValidateNotNullOrEmpty()] [string] $EvidencePath,
    [ValidateNotNullOrEmpty()] [string] $SecretStoreType = 'BitwardenSecretsManager'
  )
  begin {
    $fn = 'Invoke-PkiRootRestoreRehearsal'
    $mn = 'ATAP.Utilities.Security.PKI.PowerShell'
    Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Debug -Message 'Entering function.' -Tag 'Trace'
    $source = $PSCmdlet.ParameterSetName
    $roots = @(foreach ($entry in $Root) {
        $get = { param([string] $Name) if ($entry -is [System.Collections.IDictionary]) { $entry[$Name] } else { $entry.$Name } }
        $r = [PSCustomObject]@{ Org = [string](& $get 'Org'); Stem = [string](& $get 'Stem'); PassPhraseSecretName = [string](& $get 'PassPhraseSecretName') }
        if ($r.Org -cnotmatch '^[a-z0-9]+(-[a-z0-9]+)*$' -or $r.Stem -cnotmatch '^[a-z0-9]+(-[a-z0-9]+)*$' -or [string]::IsNullOrWhiteSpace($r.PassPhraseSecretName)) {
          throw 'Each -Root entry needs Org and Stem (lowercase tokens) and PassPhraseSecretName.'
        }
        $r
      })
    $manifest = Get-Content -LiteralPath $ManifestPath -Raw | ConvertFrom-Json
    if (-not $manifest.Files -or -not $manifest.Certificates) { throw "The manifest '$ManifestPath' has no Files or Certificates." }
    $expectedFiles = @{}; foreach ($f in $manifest.Files) { $expectedFiles[[string]$f.Path] = [string]$f.Sha256 }
    $expectedThumb = @{}; foreach ($c in $manifest.Certificates) { $expectedThumb[[string]$c.Name] = [string]$c.Thumbprint }
    foreach ($r in $roots) { if (-not $expectedThumb.ContainsKey("$($r.Org)-$($r.Stem)")) { throw "The manifest has no certificate '$($r.Org)-$($r.Stem)'." } }
    if ($source -eq 'Folder' -and $ExpectedVolumeLabel) {
      $letter = ([System.IO.Path]::GetPathRoot([System.IO.Path]::GetFullPath($SourcePath))).TrimEnd('\', ':')
      $volume = Get-Volume -DriveLetter $letter -ErrorAction SilentlyContinue
      if (-not $volume) { throw "Drive $($letter): is not mounted. Insert the $ExpectedVolumeLabel drive and unlock it." }
      if ($volume.FileSystemLabel -ne $ExpectedVolumeLabel) { throw "Drive $($letter): is '$($volume.FileSystemLabel)', expected '$ExpectedVolumeLabel'." }
    }
    if ($source -eq 'Archive') {
      $sevenZip = (Get-Command -Name '7z' -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1).Source
      if (-not $sevenZip) { throw '7-Zip (7z) is required for -ArchivePath but was not found on PATH.' }
    }
    $stamp = [datetime]::UtcNow.ToString('yyyyMMddTHHmmss')
  }
  process {
    if (-not $PSCmdlet.ShouldProcess($(if ($source -eq 'Folder') { $SourcePath } else { $ArchivePath }), "Restore into a throwaway folder and prove $($roots.Count) root key(s)")) { return }
    $fail = [System.Collections.Generic.List[string]]::new()
    $results = [System.Collections.Generic.List[object]]::new()
    $scratch = New-PkiRestrictedDirectory -Path (Join-Path $WorkingDirectory "PkiRestore-$source-$stamp")
    $restored = Join-Path $scratch 'restore'
    $secrets = Join-Path $scratch 'secrets'
    $null = New-Item -ItemType Directory -Path $restored, $secrets -Force
    $archiveSha256 = $null
    $destroyed = $false
    try {
      if ($source -eq 'Folder') {
        $tree = Join-Path $restored 'ATAP-PKI'
        Copy-Item -LiteralPath $SourcePath -Destination $tree -Recurse
        Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Verbose -Message "Copied '$SourcePath' into the working area." -Tag 'Restore'
      } else {
        $archiveSha256 = (Get-FileHash -LiteralPath $ArchivePath -Algorithm SHA256).Hash
        if (-not $WrapPassphrase) { $WrapPassphrase = Read-Host -Prompt 'Type the 7-Zip WRAP passphrase from the paper' -AsSecureString }
        $wrap = [System.Net.NetworkCredential]::new('', $WrapPassphrase).Password
        try {
          $null = & $sevenZip x "-p$wrap" "-o$restored" -y $ArchivePath 2>&1
          $code = $LASTEXITCODE
        } finally { $wrap = $null }
        if ($code -ne 0) { throw "7-Zip could not extract the archive (exit $code). Check the wrap passphrase." }
        $tree = Join-Path $restored 'ATAP-PKI'
        Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Verbose -Message 'Extracted the wrapped copy into the working area.' -Tag 'Restore'
      }
      if (-not (Test-Path -LiteralPath $tree -PathType Container)) { throw 'The restore has no ATAP-PKI folder.' }

      $seen = @{}
      foreach ($file in Get-ChildItem -LiteralPath $tree -Recurse -File -Force) {
        $relative = $file.FullName.Substring($tree.Length).TrimStart('\', '/')
        $seen[$relative] = $true
        if (-not $expectedFiles.ContainsKey($relative)) { $fail.Add("Unexpected file: $relative"); continue }
        if ((Get-FileHash -LiteralPath $file.FullName -Algorithm SHA256).Hash -ne $expectedFiles[$relative]) { $fail.Add("Hash differs: $relative") }
      }
      foreach ($relative in $expectedFiles.Keys) { if (-not $seen[$relative]) { $fail.Add("Missing file: $relative") } }
      Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Verbose -Message "Manifest: $($seen.Count) of $($expectedFiles.Count) files restored; problems so far: $($fail.Count)." -Tag 'Restore'

      foreach ($root in $roots) {
        $name = "$($root.Org)-$($root.Stem)"
        $dir = Join-Path $tree "$($root.Org)\$($root.Stem)"
        $crt = Join-Path $dir "$($root.Stem).crt"
        $key = Join-Path $dir "private\$($root.Stem).key.pem"
        $crl = Join-Path $dir "crl\$($root.Stem).crl"
        $r = [ordered]@{ Root = $name; Thumbprint = $null; ThumbprintMatches = $false; KeyMatchesCertificate = $false; CrlVerifies = $false; IssuedVerified = 0; ThrowawaySigned = $false }
        try {
          foreach ($p in @($crt, $key, $crl)) { if (-not (Test-Path -LiteralPath $p -PathType Leaf)) { throw "Missing $p" } }
          $x = [System.Security.Cryptography.X509Certificates.X509Certificate2]::new($crt)
          $r.Thumbprint = $x.Thumbprint
          $r.ThumbprintMatches = $x.Thumbprint -eq $expectedThumb[$name]
          if (-not $r.ThumbprintMatches) { $fail.Add("$($name): thumbprint differs from the manifest") }
          $crtPem = Join-Path $scratch "$name.pem"
          [System.IO.File]::WriteAllText($crtPem, $x.ExportCertificatePem(), [System.Text.Encoding]::ASCII)

          $crlCheck = Test-PkiCertificateRevocationList -CrlPath $crl -CaCertificatePath $crt
          $r.CrlVerifies = [bool]$crlCheck.SignatureValid -and [bool]$crlCheck.IssuerMatches
          if (-not $r.CrlVerifies) { $fail.Add("$($name): CRL did not verify ($($crlCheck.Failures -join ' '))") }

          foreach ($issued in Get-ChildItem -LiteralPath (Join-Path $dir 'issued') -Filter '*.crt' -File -ErrorAction SilentlyContinue) {
            $issuedPem = Join-Path $scratch "issued-$($issued.BaseName).pem"
            [System.IO.File]::WriteAllText($issuedPem, [System.Security.Cryptography.X509Certificates.X509Certificate2]::new($issued.FullName).ExportCertificatePem(), [System.Text.Encoding]::ASCII)
            $v = Invoke-PkiOpenSslProbe -Operation 'verify issued certificate' -ArgumentList @('verify', '-CAfile', $crtPem, $issuedPem)
            if ($v.ExitCode -eq 0 -and $v.Text -match ': OK') { $r.IssuedVerified++ } else { $fail.Add("$($name): $($issued.Name) did not verify") }
          }

          $pass = New-PkiTransientPassphraseFile -SecretName $root.PassPhraseSecretName -SecretStoreType $SecretStoreType -Directory $secrets
          try {
            $keyPub = Invoke-PkiOpenSslProbe -Operation 'decrypt root key in memory' -ArgumentList @('pkey', '-in', $key, '-passin', "file:$pass", '-pubout')
            $crtPub = Invoke-PkiOpenSslProbe -Operation 'read root public key' -ArgumentList @('x509', '-in', $crtPem, '-noout', '-pubkey')
            $r.KeyMatchesCertificate = $keyPub.ExitCode -eq 0 -and $crtPub.ExitCode -eq 0 -and $keyPub.Text.Trim() -eq $crtPub.Text.Trim()
            if (-not $r.KeyMatchesCertificate) { $fail.Add("$($name): key did not decrypt with $($root.PassPhraseSecretName) or does not match the certificate") }

            $throwKey = Join-Path $scratch "$name-throwaway.key"
            $throwCsr = Join-Path $scratch "$name-throwaway.csr"
            $throwCrt = Join-Path $scratch "$name-throwaway.crt"
            $null = Invoke-PkiOpenSslProbe -Operation 'make throwaway request' -ArgumentList @('req', '-new', '-newkey', 'ec', '-pkeyopt', 'ec_paramgen_curve:P-256', '-noenc', '-keyout', $throwKey, '-out', $throwCsr, '-subj', "/CN=Restore rehearsal throwaway $name")
            $serial = '0x' + [System.Convert]::ToHexString([System.Security.Cryptography.RandomNumberGenerator]::GetBytes(16))
            $null = Invoke-PkiOpenSslProbe -Operation 'sign throwaway certificate' -ArgumentList @('x509', '-req', '-in', $throwCsr, '-CA', $crtPem, '-CAkey', $key, '-passin', "file:$pass", '-days', '1', '-set_serial', $serial, '-out', $throwCrt)
            $v = Invoke-PkiOpenSslProbe -Operation 'verify throwaway certificate' -ArgumentList @('verify', '-CAfile', $crtPem, $throwCrt)
            $r.ThrowawaySigned = $v.ExitCode -eq 0 -and $v.Text -match ': OK'
            if (-not $r.ThrowawaySigned) { $fail.Add("$($name): throwaway signing failed") }
          } finally {
            Remove-PkiTransientPassphraseFile -Path $pass
          }
        } catch {
          $fail.Add("$($name): $($_.Exception.Message)")
        }
        Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Verbose -Message ("[{0}] thumbprint match={1}; key matches={2}; CRL verifies={3}; issued verified={4}; throwaway signed={5}" -f $name, $r.ThumbprintMatches, $r.KeyMatchesCertificate, $r.CrlVerifies, $r.IssuedVerified, $r.ThrowawaySigned) -Tag 'Restore'
        $results.Add([PSCustomObject]$r)
      }
    } catch {
      $fail.Add("Error: $($_.Exception.Message)")
      Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Error -Message "Restore rehearsal from $source failed: $($_.Exception.Message)"
    } finally {
      $destroyed = Remove-PkiSensitiveTree -Path $scratch
      if (-not $destroyed) { $fail.Add("Working area not removed: $scratch") }
    }

    $summary = [PSCustomObject][ordered]@{
      Source = $source; SourcePath = $(if ($source -eq 'Folder') { $SourcePath } else { $null })
      Archive = $(if ($source -eq 'Archive') { Split-Path -Leaf $ArchivePath } else { $null }); ArchiveSha256 = $archiveSha256
      Host = $env:COMPUTERNAME; FinishedUtc = [datetime]::UtcNow.ToString('o'); ManifestFiles = $expectedFiles.Count
      Roots = @($results); WorkingAreaDestroyed = $destroyed; Failures = @($fail); AllChecksPassed = $fail.Count -eq 0
    }
    $null = New-Item -ItemType Directory -Path $EvidencePath -Force
    $json = Join-Path $EvidencePath "PkiRootRestoreRehearsal-$source-$stamp.json"
    $summary | ConvertTo-Json -Depth 4 | Set-Content -LiteralPath $json -Encoding utf8
    $level = if ($summary.AllChecksPassed) { 'Important' } else { 'Error' }
    Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level $level -Message "Restore from $($source): all checks passed=$($summary.AllChecksPassed); evidence '$json'." -Tag 'Restore'
    $summary
  }
  end {
    Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Debug -Message 'Leaving function.' -Tag 'Trace'
  }
}
