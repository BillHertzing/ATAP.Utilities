function Uninstall-PkiTrustCertificate {
  <#
  .SYNOPSIS
  Removes one exact certificate from a named Windows store on named hosts, matched by SHA-1 thumbprint and SHA-256.
  .DESCRIPTION
  Used to retire old roots, intermediates and publisher certificates (plan M-8 and M-9). Both
  fingerprints are required. A certificate whose thumbprint matches but whose SHA-256 differs is
  never removed: the host reports a mismatch and the command fails for that host. A store that
  does not hold the certificate reports Changed = false, so re-running is safe.

  The same script block runs locally (Invoke-Command without -ComputerName) and remotely over
  the PowerShell 7 endpoint (-SessionConfigurationName).
  .PARAMETER Thumbprint
  SHA-1 thumbprint (40 hex characters).
  .PARAMETER Sha256
  SHA-256 fingerprint of the certificate's DER bytes (64 hex characters).
  .PARAMETER StoreName
  Root, CA, TrustedPublisher or My.
  .PARAMETER StoreLocation
  LocalMachine (default) or CurrentUser.
  .PARAMETER ComputerName
  One or more local or remote hosts.
  .PARAMETER SessionConfigurationName
  PowerShell 7 remoting endpoint for remote hosts (R-39).
  .OUTPUTS
  System.Management.Automation.PSCustomObject, one per host.
  .EXAMPLE
  Uninstall-PkiTrustCertificate -Thumbprint '14BF4006...' -Sha256 '...' -StoreName Root -ComputerName 'host01', 'host02' -WhatIf
  .NOTES
  Removing a certificate from My does not delete its private key. LocalMachine changes need
  elevation and are HITL steps.
  .LINK
  https://github.com/whertzing/ATAP.Utilities
  #>
  [CmdletBinding(SupportsShouldProcess = $true, ConfirmImpact = 'High')]
  [OutputType([PSCustomObject])]
  param(
    [Parameter(Mandatory)] [ValidatePattern('^[A-Fa-f0-9]{40}$')] [string] $Thumbprint,
    [Parameter(Mandatory)] [ValidatePattern('^[A-Fa-f0-9]{64}$')] [string] $Sha256,
    [Parameter(Mandatory)] [ValidateSet('Root', 'CA', 'TrustedPublisher', 'My')] [string] $StoreName,
    [ValidateSet('LocalMachine', 'CurrentUser')] [string] $StoreLocation = 'LocalMachine',
    [Parameter(Mandatory)] [ValidateNotNullOrEmpty()] [string[]] $ComputerName,
    [ValidateNotNullOrEmpty()] [string] $SessionConfigurationName = 'ATAP.PS7.Profiled'
  )
  begin {
    $fn = 'Uninstall-PkiTrustCertificate'
    $mn = 'ATAP.Utilities.Security.PKI.PowerShell'
    Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Debug -Message 'Entering function.' -Tag 'Trace'
    if (-not $IsWindows) { throw 'Windows certificate stores are supported only on Windows.' }
    $thumbprintUpper = $Thumbprint.ToUpperInvariant()
    $sha256Upper = $Sha256.ToUpperInvariant()

    $removeBlock = {
      param([string] $Thumbprint, [string] $Sha256, [string] $StoreName, [string] $StoreLocation)
      $name = if ($StoreName -eq 'CA') { 'CertificateAuthority' } else { $StoreName }
      $store = [System.Security.Cryptography.X509Certificates.X509Store]::new(
        [System.Security.Cryptography.X509Certificates.StoreName]::$name,
        [System.Security.Cryptography.X509Certificates.StoreLocation]::$StoreLocation)
      $result = [ordered]@{ ComputerName = $env:COMPUTERNAME; Store = "$StoreLocation/$StoreName"; ThumbprintSha1 = $Thumbprint; ThumbprintSha256 = $Sha256; Found = $false; Changed = $false }
      try {
        $store.Open([System.Security.Cryptography.X509Certificates.OpenFlags]::ReadWrite)
        $found = @($store.Certificates.Find([System.Security.Cryptography.X509Certificates.X509FindType]::FindByThumbprint, $Thumbprint, $false))
        foreach ($candidate in $found) {
          $result.Found = $true
          $actual = [Convert]::ToHexString([System.Security.Cryptography.SHA256]::HashData($candidate.RawData))
          if ($actual -ne $Sha256) { throw "Thumbprint $Thumbprint matches, but its SHA-256 is $actual, not $Sha256; nothing removed." }
          $store.Remove($candidate)
          $result.Changed = $true
        }
      } finally {
        $store.Close()
      }
      [PSCustomObject]$result
    }
  }
  process {
    foreach ($target in $ComputerName) {
      $isLocal = $target -in @('.', 'localhost', $env:COMPUTERNAME)
      if (-not $PSCmdlet.ShouldProcess("$target $StoreLocation/$StoreName", "Remove certificate $thumbprintUpper (SHA-256 $sha256Upper)")) {
        [PSCustomObject]@{ ComputerName = $target; Store = "$StoreLocation/$StoreName"; ThumbprintSha1 = $thumbprintUpper; ThumbprintSha256 = $sha256Upper; Found = $null; Changed = $false; Preview = $true }
        continue
      }
      try {
        if ($isLocal) {
          Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Debug -Message 'Calling Invoke-Command locally' -Tag 'InvokeCommandCall'
          $result = Invoke-Command -ScriptBlock $removeBlock -ArgumentList $thumbprintUpper, $sha256Upper, $StoreName, $StoreLocation -ErrorAction Stop
          Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Debug -Message 'Successfully returned from Invoke-Command locally' -Tag 'InvokeCommandCall'
        } else {
          Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Debug -Message "Calling Invoke-Command on $target" -Tag 'InvokeCommandCall'
          $result = Invoke-Command -ComputerName $target -ConfigurationName $SessionConfigurationName -ScriptBlock $removeBlock `
            -ArgumentList $thumbprintUpper, $sha256Upper, $StoreName, $StoreLocation -ErrorAction Stop
          Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Debug -Message "Successfully returned from Invoke-Command on $target" -Tag 'InvokeCommandCall'
        }
      } catch {
        Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Error -Message "Certificate removal failed on '$target': $($_.Exception.Message)"
        throw
      }
      if ($result.Changed) {
        Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Important -Message "Removed $thumbprintUpper from $($result.ComputerName) $StoreLocation/$StoreName." -Tag 'Trust'
      }
      [PSCustomObject]@{
        ComputerName = $result.ComputerName
        Store = $result.Store
        ThumbprintSha1 = $result.ThumbprintSha1
        ThumbprintSha256 = $result.ThumbprintSha256
        Found = $result.Found
        Changed = $result.Changed
        Preview = $false
      }
    }
  }
  end {
    Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Debug -Message 'Leaving function.' -Tag 'Trace'
  }
}
