function Get-PkiPassphraseFile {
  <#
  .SYNOPSIS
  Returns the passphrase file an OpenSSL CA command should read, from a SecretName or an existing file.
  .DESCRIPTION
  Exactly one of SecretName and Path must be supplied. A SecretName is resolved into a transient,
  restricted file in Directory (New-PkiTransientPassphraseFile); the result's IsTransient is then
  true and the caller must pass Path to Remove-PkiTransientPassphraseFile in a finally block.
  .OUTPUTS
  System.Management.Automation.PSCustomObject with Path and IsTransient.
  #>
  [CmdletBinding()]
  [OutputType([PSCustomObject])]
  param(
    [AllowEmptyString()] [string] $SecretName,
    [string] $SecretStoreType = 'BitwardenSecretsManager',
    [AllowEmptyString()] [string] $Path,
    [Parameter(Mandatory)] [string] $Directory
  )
  begin {
    $fn = 'Get-PkiPassphraseFile'
    $mn = 'ATAP.Utilities.Security.PKI.PowerShell'
  }
  process {
    $hasSecret = -not [string]::IsNullOrWhiteSpace($SecretName)
    $hasPath = -not [string]::IsNullOrWhiteSpace($Path)
    if ($hasSecret -eq $hasPath) { throw 'Pass exactly one of -PassPhraseSecretName and -EncryptionKeyPassPhrasePath.' }
    if ($hasPath) {
      if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) { throw "The passphrase file does not exist: '$Path'." }
      return [PSCustomObject]@{ Path = $Path; IsTransient = $false }
    }
    if (-not (Test-Path -LiteralPath $Directory -PathType Container)) { $null = New-Item -ItemType Directory -Path $Directory -Force }
    [PSCustomObject]@{ Path = (New-PkiTransientPassphraseFile -SecretName $SecretName -SecretStoreType $SecretStoreType -Directory $Directory); IsTransient = $true }
  }
  end {}
}
