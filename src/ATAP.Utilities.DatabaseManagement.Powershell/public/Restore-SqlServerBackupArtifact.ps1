function Restore-SqlServerBackupArtifact {
  <#
  .SYNOPSIS
  Authenticates, decrypts, and decompresses a Production ATAPUtilities backup artifact.

  .DESCRIPTION
  Verifies the complete encrypt-then-MAC container before creating any plaintext output.
  Encryption material is resolved internally through Get-SecretATAP.

  .PARAMETER InputPath
  Absolute path to an .atapenc artifact created by Protect-SqlServerBackupArtifact.

  .PARAMETER OutputPath
  Absolute destination for the restored .bak. Existing files are never overwritten.

  .PARAMETER EncryptionSecretName
  Fixed Production backup SecretName, common to every host.

  .EXAMPLE
  Restore-SqlServerBackupArtifact -InputPath 'C:\Backups\ATAPUtilities_FULL_20260912_022000.bak.gz.atapenc' -OutputPath 'C:\Restore\ATAPUtilities.bak' -Confirm:$false
  #>
  [CmdletBinding(SupportsShouldProcess, ConfirmImpact = 'Medium')]
  [OutputType([PSCustomObject])]
  param(
    [Parameter(Mandatory)]
    [ValidateScript({ [System.IO.Path]::IsPathFullyQualified($_) })]
    [string] $InputPath,

    [Parameter(Mandatory)]
    [ValidateScript({ [System.IO.Path]::IsPathFullyQualified($_) })]
    [string] $OutputPath,

    [Parameter()]
    [ValidateSet('dbEncryption.ATAPUtilities.Production')]
    [string] $EncryptionSecretName = 'dbEncryption.ATAPUtilities.Production'
  )

  begin {
    $fn = $MyInvocation.MyCommand.Name
    $mn = 'ATAP.Utilities.DatabaseManagement.Powershell'
    $passwordBytes = $null
    $encryptionKey = $null
    $temporaryOutputPath = $null
    if (-not (Get-Command -Name 'Test-SqlServerBackupArtifact' -CommandType Function -ErrorAction SilentlyContinue)) {
      . (Join-Path $PSScriptRoot '..\private\SqlServerBackupArtifact.Helpers.ps1')
    }

    $InputPath = [System.IO.Path]::GetFullPath($InputPath)
    $OutputPath = [System.IO.Path]::GetFullPath($OutputPath)
    if (-not (Test-Path -LiteralPath $InputPath -PathType Leaf)) { throw "Encrypted backup does not exist: $InputPath" }
    if (Test-Path -LiteralPath $OutputPath) { throw "OutputPath already exists; overwrite is prohibited: $OutputPath" }
    $outputDirectory = Split-Path -Parent $OutputPath
    if (-not (Test-Path -LiteralPath $outputDirectory -PathType Container)) { throw "Output directory does not exist: $outputDirectory" }
    $temporaryOutputPath = Join-Path $outputDirectory ('.{0}.{1}.restoring' -f ([System.IO.Path]::GetFileName($OutputPath)), [guid]::NewGuid().ToString('N'))
  }

  process {
    if (-not $PSCmdlet.ShouldProcess($OutputPath, "Authenticate and restore Production ATAPUtilities backup using SecretName '$EncryptionSecretName'")) {
      return [pscustomobject]@{ Success = $false; Status = 'WhatIf'; InputPath = $InputPath; OutputPath = $OutputPath; EncryptionSecretName = $EncryptionSecretName }
    }

    try {
      $passwordBytes = Get-SqlServerBackupEncryptionPasswordBytes -EncryptionSecretName $EncryptionSecretName

      $containerStream = [System.IO.File]::Open($InputPath, [System.IO.FileMode]::Open, [System.IO.FileAccess]::Read, [System.IO.FileShare]::Read)
      try {
        # The same open stream is authenticated and then decrypted, so the file cannot change in between.
        $container = Confirm-SqlServerBackupContainer -Stream $containerStream -PasswordBytes $passwordBytes
        $encryptionKey = $container.EncryptionKey
        $iv = $container.InitializationVector

        $containerStream.Position = $container.ContentOffset
        $aes = [System.Security.Cryptography.Aes]::Create()
        $cryptoStream = $null
        $gzipStream = $null
        $outputStream = $null
        try {
          $aes.KeySize = 256
          $aes.Mode = [System.Security.Cryptography.CipherMode]::CBC
          $aes.Padding = [System.Security.Cryptography.PaddingMode]::PKCS7
          $aes.Key = $encryptionKey
          $aes.IV = $iv
          $cryptoStream = [System.Security.Cryptography.CryptoStream]::new($containerStream, $aes.CreateDecryptor(), [System.Security.Cryptography.CryptoStreamMode]::Read, $true)
          $gzipStream = [System.IO.Compression.GZipStream]::new($cryptoStream, [System.IO.Compression.CompressionMode]::Decompress, $true)
          $outputStream = [System.IO.File]::Open($temporaryOutputPath, [System.IO.FileMode]::CreateNew, [System.IO.FileAccess]::Write, [System.IO.FileShare]::None)
          $gzipStream.CopyTo($outputStream)
          $outputStream.Flush($true)
        }
        finally {
          if ($null -ne $outputStream) { $outputStream.Dispose() }
          if ($null -ne $gzipStream) { $gzipStream.Dispose() }
          if ($null -ne $cryptoStream) { $cryptoStream.Dispose() }
          if ($null -ne $aes) { $aes.Dispose() }
        }
      }
      finally { $containerStream.Dispose() }

      [System.IO.File]::Move($temporaryOutputPath, $OutputPath, $false)
      $temporaryOutputPath = $null
      $outputItem = Get-Item -LiteralPath $OutputPath -Force
      [pscustomobject]@{
        Success = $true
        Status = 'Restored'
        InputPath = $InputPath
        OutputPath = $OutputPath
        OutputLengthBytes = [long]$outputItem.Length
        OutputSha256 = (Get-FileHash -LiteralPath $OutputPath -Algorithm SHA256).Hash.ToUpperInvariant()
        AuthenticationVerified = $true
        CompressionVerified = $true
        EncryptionVerified = $true
        EncryptionSecretName = $EncryptionSecretName
      }
    }
    catch {
      if ($temporaryOutputPath -and (Test-Path -LiteralPath $temporaryOutputPath -PathType Leaf)) { [System.IO.File]::Delete($temporaryOutputPath) }
      Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Error -Message "Failed to restore Production ATAPUtilities backup using SecretName '$EncryptionSecretName'. $($_.Exception.Message)"
      throw
    }
    finally {
      foreach ($sensitiveBytes in @($passwordBytes, $encryptionKey)) {
        if ($null -ne $sensitiveBytes) { [System.Array]::Clear($sensitiveBytes, 0, $sensitiveBytes.Length) }
      }
    }
  }

  end { Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Verbose -Message "$fn complete." }
}
