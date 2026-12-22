# Shared by the commands that write, read or check encrypted backup files (.atapenc).

function Get-SqlServerBackupEncryptionPasswordBytes {
  <#
  .SYNOPSIS
    Resolves the backup encryption secret by SecretName and returns it as UTF-8 bytes.

  .DESCRIPTION
    The caller must clear the returned array when it is finished with it.
  #>
  [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseSingularNouns', '', Justification = 'Returns a byte array')]
  [CmdletBinding()]
  [OutputType([byte[]])]
  param([Parameter(Mandatory)][ValidateNotNullOrEmpty()][string] $EncryptionSecretName)

  process {
    # Called by name, not through Get-Command, so that a test double is honoured and unit
    # tests never read the real key.
    $password = [string](Get-SecretATAP -SecretName $EncryptionSecretName -SecretStoreType 'BitwardenSecretsManager' -ErrorAction Stop)
    if ([string]::IsNullOrWhiteSpace($password)) { throw "Secret '$EncryptionSecretName' resolved to an empty value." }
    , [System.Text.Encoding]::UTF8.GetBytes($password)
  }
}

function Confirm-SqlServerBackupContainer {
  <#
  .SYNOPSIS
    Checks the authentication tag of an open encrypted backup and returns its decryption key.

  .DESCRIPTION
    Reads the whole stream and compares its HMAC-SHA256 with the stored tag, without
    decrypting anything. Throws System.IO.InvalidDataException when the content is not a
    complete, unchanged container made with this secret. A wrong secret and a damaged file
    cannot be told apart. The caller must clear EncryptionKey.
  #>
  [CmdletBinding()]
  [OutputType([PSCustomObject])]
  param(
    [Parameter(Mandatory)][System.IO.Stream] $Stream,
    [Parameter(Mandatory)][byte[]] $PasswordBytes
  )

  process {
    $prefixLength = 44
    $headerLength = 76
    $derivedKeyMaterial = $null
    $authenticationKey = $null
    try {
      if ($Stream.Length -le $headerLength) { throw [System.IO.InvalidDataException]::new('Encrypted backup container is incomplete.') }
      $Stream.Position = 0
      $prefix = [byte[]]::new($prefixLength)
      if ($Stream.Read($prefix, 0, $prefix.Length) -ne $prefix.Length) { throw [System.IO.InvalidDataException]::new('Encrypted backup header is incomplete.') }
      if ([System.Text.Encoding]::ASCII.GetString($prefix, 0, 8) -cne 'ATAPDB01') { throw [System.IO.InvalidDataException]::new('Encrypted backup container magic or version is unsupported.') }
      $iterationCount = [System.BitConverter]::ToInt32($prefix, 8)
      if ($iterationCount -lt 100000 -or $iterationCount -gt 2000000) { throw [System.IO.InvalidDataException]::new('Encrypted backup PBKDF2 iteration count is outside the accepted range.') }
      $storedTag = [byte[]]::new(32)
      if ($Stream.Read($storedTag, 0, $storedTag.Length) -ne $storedTag.Length) { throw [System.IO.InvalidDataException]::new('Encrypted backup authentication tag is incomplete.') }

      $derive = [System.Security.Cryptography.Rfc2898DeriveBytes]::new($PasswordBytes, [byte[]]$prefix[12..27], $iterationCount, [System.Security.Cryptography.HashAlgorithmName]::SHA256)
      try { $derivedKeyMaterial = $derive.GetBytes(64) } finally { $derive.Dispose() }
      $authenticationKey = [byte[]]$derivedKeyMaterial[32..63]

      $hmac = [System.Security.Cryptography.HMACSHA256]::new($authenticationKey)
      try {
        [void]$hmac.TransformBlock($prefix, 0, $prefix.Length, $null, 0)
        $buffer = [byte[]]::new(1MB)
        while (($read = $Stream.Read($buffer, 0, $buffer.Length)) -gt 0) { [void]$hmac.TransformBlock($buffer, 0, $read, $null, 0) }
        [void]$hmac.TransformFinalBlock([byte[]]::new(0), 0, 0)
        if (-not [System.Security.Cryptography.CryptographicOperations]::FixedTimeEquals($storedTag, $hmac.Hash)) {
          throw [System.IO.InvalidDataException]::new('Encrypted backup authentication failed. The artifact is corrupt, tampered, or the wrong secret was supplied.')
        }
      }
      finally { $hmac.Dispose() }

      [PSCustomObject]@{
        EncryptionKey        = [byte[]]$derivedKeyMaterial[0..31]
        InitializationVector = [byte[]]$prefix[28..43]
        ContentOffset        = $headerLength
      }
    }
    finally {
      foreach ($sensitiveBytes in @($derivedKeyMaterial, $authenticationKey)) {
        if ($null -ne $sensitiveBytes) { [System.Array]::Clear($sensitiveBytes, 0, $sensitiveBytes.Length) }
      }
    }
  }
}

function Test-SqlServerBackupArtifact {
  <#
  .SYNOPSIS
    Reports whether encrypted backup files are complete and unchanged.

  .DESCRIPTION
    Resolves the secret once, then checks the authentication tag of each file. Decrypts
    nothing and writes nothing.

    Checked is false when no answer was possible, because the secret or the file could not
    be read. Authentic is true only when the check ran and passed.

    A pass means the file is exactly what Protect-SqlServerBackupArtifact wrote. It does not
    show which backup is inside, so a good file renamed to another backup's name also passes.

  .OUTPUTS
    One PSCustomObject for each path, with Path, Checked, Authentic and Reason.
  #>
  [CmdletBinding()]
  [OutputType([PSCustomObject])]
  param(
    [Parameter(Mandatory)][ValidateNotNullOrEmpty()][string[]] $Path,
    [Parameter()][ValidateNotNullOrEmpty()][string] $EncryptionSecretName = 'dbEncryption.ATAPUtilities.Production'
  )

  process {
    $passwordBytes = $null
    $keyProblem = $null
    try {
      try { $passwordBytes = Get-SqlServerBackupEncryptionPasswordBytes -EncryptionSecretName $EncryptionSecretName }
      catch { $keyProblem = "the encryption key '$EncryptionSecretName' could not be read: $($_.Exception.Message)" }

      foreach ($file in $Path) {
        $result = [ordered]@{ Path = $file; Checked = $false; Authentic = $false; Reason = $keyProblem }
        if (-not $keyProblem) {
          $stream = $null
          $container = $null
          try {
            $stream = [System.IO.File]::Open($file, [System.IO.FileMode]::Open, [System.IO.FileAccess]::Read, [System.IO.FileShare]::Read)
            $container = Confirm-SqlServerBackupContainer -Stream $stream -PasswordBytes $passwordBytes
            $result.Checked = $true
            $result.Authentic = $true
            $result.Reason = 'the authentication tag is valid'
          }
          catch {
            $problem = $_.Exception
            while ($null -ne $problem.InnerException -and $problem -isnot [System.IO.InvalidDataException]) { $problem = $problem.InnerException }
            $result.Checked = $problem -is [System.IO.InvalidDataException]
            $result.Reason = $problem.Message
          }
          finally {
            if ($null -ne $container) { [System.Array]::Clear($container.EncryptionKey, 0, $container.EncryptionKey.Length) }
            if ($null -ne $stream) { $stream.Dispose() }
          }
        }
        [PSCustomObject]$result
      }
    }
    finally {
      if ($null -ne $passwordBytes) { [System.Array]::Clear($passwordBytes, 0, $passwordBytes.Length) }
    }
  }
}
