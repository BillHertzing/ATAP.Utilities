function Clear-PkiCrlCache {
  <#
  .SYNOPSIS
  Flushes cached CRLs on ATAP hosts so a new revocation takes effect before nextUpdate.
  .DESCRIPTION
  Part of the two-tier PKI with revocation (PKI module 0.1.6, design section 6.4). Windows keeps
  using a cached CRL until its nextUpdate, so an urgent revocation reaches a host only after its
  cache is flushed.

  For each target host, over the PowerShell 7 remoting endpoint (or locally):
  1. Deletes the CryptoAPI URL cache (CryptnetUrlCache Content and MetaData) of every profile that
     Win32_UserProfile reports, including LocalSystem, LocalService, NetworkService and the Svc*
     service accounts. The cache holds only downloaded public CRLs and certificates, so deleting
     it costs nothing but refetches.
  2. Sets ChainCacheResyncFiletime to now (certutil -setreg chain\ChainCacheResyncFiletime @now)
     so running processes resynchronize their in-memory chain caches.
  3. Optionally runs certutil -urlfetch -verify on a revoked certificate and reports whether the
     host now sees it as revoked.

  The function never touches certificate stores, keys, or the CA database.
  .PARAMETER ComputerName
  Target hosts. Defaults to the PkiCrlFlushHosts setting, read through Get-PVal.
  .PARAMETER VerifyCertificatePath
  Optional public certificate (.cer/.crt) expected to be revoked. Its bytes are sent to each host,
  which runs certutil -urlfetch -verify on it after the flush.
  .PARAMETER SessionConfigurationName
  PowerShell 7 remoting endpoint for remote hosts (R-39). Defaults to the managed ATAP profiled
  endpoint used by Install-PkiTrustCertificate.
  .OUTPUTS
  System.Management.Automation.PSCustomObject, one per host.
  .EXAMPLE
  Clear-PkiCrlCache -ComputerName 'utat022', 'utat01' -WhatIf
  .EXAMPLE
  Clear-PkiCrlCache -ComputerName 'utat022', 'utat01' -VerifyCertificatePath 'D:\ATAPArtifacts\...\revoked-leaf.cer'
  .NOTES
  Run elevated, because other profiles' caches and the HKLM chain setting need administrator
  rights. Uses remoting as the caller; no secret is used or transferred.
  .LINK
  https://github.com/whertzing/ATAP.Utilities
  #>
  [CmdletBinding(SupportsShouldProcess = $true, ConfirmImpact = 'Medium')]
  [OutputType([PSCustomObject])]
  param(
    [ValidateNotNullOrEmpty()]
    [string[]] $ComputerName,

    [ValidateScript({ Test-Path -LiteralPath $_ -PathType Leaf })]
    [string] $VerifyCertificatePath,

    [ValidateNotNullOrEmpty()]
    [string] $SessionConfigurationName = 'ATAP.PS7.Profiled'
  )

  begin {
    $fn = 'Clear-PkiCrlCache'
    $mn = 'ATAP.Utilities.Security.PKI.PowerShell'
    Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Debug -Message 'Entering function.' -Tag 'Trace'

    # Runs on each target host. It is self-contained so the same block serves local and remote calls.
    $flushBlock = {
      param([bool] $PreviewOnly, [string] $VerifyCertificateBase64)

      $result = [ordered]@{
        ComputerName = $env:COMPUTERNAME
        ProfilesScanned = 0
        CacheFilesDeleted = 0
        CacheFilesFailed = 0
        ChainCacheResyncSet = $false
        VerifyRan = $false
        SeenAsRevoked = $null
        VerifySummary = $null
        Preview = $PreviewOnly
      }

      $profilePaths = @(Get-CimInstance -ClassName Win32_UserProfile -ErrorAction Stop |
          Where-Object { -not [string]::IsNullOrWhiteSpace($_.LocalPath) } |
          Select-Object -ExpandProperty LocalPath)
      $result.ProfilesScanned = $profilePaths.Count

      foreach ($profilePath in $profilePaths) {
        foreach ($leaf in 'Content', 'MetaData') {
          $cachePath = Join-Path $profilePath "AppData\LocalLow\Microsoft\CryptnetUrlCache\$leaf"
          if (-not (Test-Path -LiteralPath $cachePath -PathType Container)) { continue }
          foreach ($file in @(Get-ChildItem -LiteralPath $cachePath -File -Force -ErrorAction SilentlyContinue)) {
            if ($PreviewOnly) { $result.CacheFilesDeleted++; continue }
            try {
              Remove-Item -LiteralPath $file.FullName -Force -ErrorAction Stop
              $result.CacheFilesDeleted++
            } catch {
              # A file held open by a running fetch is skipped; the resync below still applies.
              $result.CacheFilesFailed++
            }
          }
        }
      }

      if (-not $PreviewOnly) {
        $certutil = Join-Path $env:SystemRoot 'System32\certutil.exe'
        $null = & $certutil -setreg 'chain\ChainCacheResyncFiletime' '@now' 2>&1
        $result.ChainCacheResyncSet = ($LASTEXITCODE -eq 0)

        if (-not [string]::IsNullOrWhiteSpace($VerifyCertificateBase64)) {
          $verifyPath = Join-Path ([System.IO.Path]::GetTempPath()) ("PkiRevocationProbe-{0}.cer" -f [guid]::NewGuid().ToString('N'))
          try {
            [System.IO.File]::WriteAllBytes($verifyPath, [Convert]::FromBase64String($VerifyCertificateBase64))
            $output = @(& $certutil -urlfetch -verify $verifyPath 2>&1 | ForEach-Object { [string]$_ })
            $result.VerifyRan = $true
            # CRYPT_E_REVOKED is 0x80092010; certutil also prints the word "revoked".
            $result.SeenAsRevoked = [bool]($output | Where-Object { $_ -match '0x80092010|CRYPT_E_REVOKED|\brevoked\b' })
            $result.VerifySummary = ($output | Where-Object { $_ -match 'revok|0x8009|Leaf certificate|CertUtil:' } |
                Select-Object -First 8) -join [Environment]::NewLine
          } finally {
            Remove-Item -LiteralPath $verifyPath -Force -ErrorAction SilentlyContinue -WhatIf:$false -Confirm:$false
          }
        }
      }

      [PSCustomObject]$result
    }
  }

  process {
    if (-not $IsWindows) {
      throw 'Clear-PkiCrlCache is supported only on Windows.'
    }

    $targets = @($ComputerName)
    if (-not $PSBoundParameters.ContainsKey('ComputerName')) {
      $targets = @(Resolve-PkiSetting -Member 'CrlFlushHosts' | Where-Object { -not [string]::IsNullOrWhiteSpace([string]$_) })
      if ($targets.Count -eq 0) {
        throw 'No target hosts: pass -ComputerName or set the Pki.CrlFlushHosts setting.'
      }
    }

    $verifyBase64 = $null
    if ($VerifyCertificatePath) {
      $certificate = [System.Security.Cryptography.X509Certificates.X509Certificate2]::new(
        (Resolve-Path -LiteralPath $VerifyCertificatePath).ProviderPath)
      if ($certificate.HasPrivateKey) {
        throw 'VerifyCertificatePath must be a public certificate without a private key.'
      }
      $verifyBase64 = [Convert]::ToBase64String($certificate.RawData)
    }

    foreach ($target in $targets) {
      $isLocal = $target -in @('.', 'localhost', $env:COMPUTERNAME)
      $preview = -not $PSCmdlet.ShouldProcess($target, 'Delete CryptoAPI URL caches for all profiles and resync chain caches')
      try {
        if ($isLocal) {
          Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Debug -Message 'Calling Invoke-Command locally' -Tag 'InvokeCommandCall'
          Invoke-Command -ScriptBlock $flushBlock -ArgumentList $preview, $verifyBase64 -ErrorAction Stop
          Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Debug -Message 'Successfully returned from Invoke-Command locally' -Tag 'InvokeCommandCall'
        } else {
          Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Debug -Message "Calling Invoke-Command on $target" -Tag 'InvokeCommandCall'
          Invoke-Command -ComputerName $target -ConfigurationName $SessionConfigurationName `
            -ScriptBlock $flushBlock -ArgumentList $preview, $verifyBase64 -ErrorAction Stop |
            Select-Object -Property * -ExcludeProperty PSComputerName, RunspaceId, PSShowComputerName
          Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Debug -Message "Successfully returned from Invoke-Command on $target" -Tag 'InvokeCommandCall'
        }
      } catch {
        Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Error -Message "CRL cache flush failed on '$target': $($_.Exception.Message)"
        [PSCustomObject]@{
          ComputerName = $target
          ProfilesScanned = 0
          CacheFilesDeleted = 0
          CacheFilesFailed = 0
          ChainCacheResyncSet = $false
          VerifyRan = $false
          SeenAsRevoked = $null
          VerifySummary = "Failed: $($_.Exception.Message)"
          Preview = $preview
        }
      }
    }
  }

  end {
    Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Debug -Message 'Leaving function.' -Tag 'Trace'
  }
}
