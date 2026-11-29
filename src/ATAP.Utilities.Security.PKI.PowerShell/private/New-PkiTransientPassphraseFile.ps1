function New-PkiTransientPassphraseFile {
  <#
  .SYNOPSIS
  Resolves a CA passphrase by SecretName into a transient, ACL-restricted file for OpenSSL -passin.
  .DESCRIPTION
  Follows the runbook rule: no passphrase on a command line, in Git or in evidence. The value is
  read with Get-SecretATAP, written to a uniquely named file in the given directory, restricted to
  the current identity, Administrators and SYSTEM, and the in-memory copy is dropped. The caller
  must pass the returned path to Remove-PkiTransientPassphraseFile in a finally block.
  .PARAMETER SecretName
  Canonical SecretName of the passphrase.
  .PARAMETER SecretStoreType
  Secret store selector passed to Get-SecretATAP.
  .PARAMETER Directory
  Existing directory for the transient file, normally the CA's secrets folder.
  .OUTPUTS
  System.String
  #>
  [CmdletBinding()]
  [OutputType([string])]
  param(
    [Parameter(Mandatory)] [ValidateNotNullOrEmpty()] [string] $SecretName,
    [ValidateNotNullOrEmpty()] [string] $SecretStoreType = 'BitwardenSecretsManager',
    [Parameter(Mandatory)] [ValidateScript({ Test-Path -LiteralPath $_ -PathType Container })] [string] $Directory
  )
  begin {
    $fn = 'New-PkiTransientPassphraseFile'
    $mn = 'ATAP.Utilities.Security.PKI.PowerShell'
  }
  process {
    $path = Join-Path $Directory ('passphrase-{0}.tmp' -f [guid]::NewGuid().ToString('N'))
    $secret = Get-SecretATAP -SecretName $SecretName -SecretStoreType $SecretStoreType -ErrorAction Stop
    try {
      if ([string]::IsNullOrWhiteSpace([string]$secret)) {
        throw "Secret '$SecretName' resolved to an empty value."
      }
      [System.IO.File]::WriteAllText($path, "$secret`n", [System.Text.UTF8Encoding]::new($false))
      $null = Set-PkiRestrictedFileAcl -Path $path
    } catch {
      Remove-PkiTransientPassphraseFile -Path $path
      throw
    } finally {
      $secret = $null
    }
    Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Debug -Message "Wrote a transient passphrase file for SecretName '$SecretName'." -Tag 'Secret'
    $path
  }
  end {}
}
