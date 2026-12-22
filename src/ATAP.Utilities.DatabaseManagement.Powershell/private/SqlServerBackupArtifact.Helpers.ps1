# Shared by the commands that write, read or check encrypted backup files (.atapenc).

function Invoke-SqlServerBackupKeyLookup {
  <#
  .SYNOPSIS
    Makes one attempt to read the backup encryption secret, with a time limit.

  .DESCRIPTION
    The lookup reads the vault over the network through the bws program. If bws is still
    running after TimeoutSeconds, it is stopped and the attempt fails. Only a bws started by
    this process is stopped.
  #>
  [CmdletBinding()]
  [OutputType([string])]
  param(
    [Parameter(Mandatory)][ValidateNotNullOrEmpty()][string] $EncryptionSecretName,
    [Parameter(Mandatory)][ValidateRange(1, 3600)][int] $TimeoutSeconds
  )

  process {
    $finished = [System.Threading.ManualResetEventSlim]::new($false)
    $watch = [hashtable]::Synchronized(@{ Stopped = $false })
    $watcher = [powershell]::Create()
    $null = $watcher.AddScript({
        param($finished, $watch, $ownerId, $timeoutSeconds)
        if ($finished.Wait($timeoutSeconds * 1000)) { return }
        # Repeat, because a slow lookup may start bws only after the limit.
        do {
          foreach ($process in @(Get-Process -Name 'bws' -ErrorAction SilentlyContinue)) {
            if ($process.Parent.Id -eq $ownerId) {
              $watch.Stopped = $true
              try { $process.Kill() } catch { $watch.Problem = $_.Exception.Message }
            }
          }
        } until ($finished.Wait(500))
      }).AddArgument($finished).AddArgument($watch).AddArgument($PID).AddArgument($TimeoutSeconds)
    $watching = $watcher.BeginInvoke()
    try {
      # Called by name, not through Get-Command, so that a test double is honoured and unit
      # tests never read the real key.
      [string](Get-SecretATAP -SecretName $EncryptionSecretName -SecretStoreType 'BitwardenSecretsManager' -ErrorAction Stop)
    }
    catch {
      if ($watch.Stopped) { throw [System.TimeoutException]::new("The lookup of secret '$EncryptionSecretName' was stopped because it took longer than $TimeoutSeconds seconds.") }
      throw
    }
    finally {
      $finished.Set()
      $null = $watcher.EndInvoke($watching)
      $watcher.Dispose()
      $finished.Dispose()
    }
  }
}

function Get-SqlServerBackupEncryptionPasswordBytes {
  <#
  .SYNOPSIS
    Resolves the backup encryption secret by SecretName and returns it as UTF-8 bytes.

  .DESCRIPTION
    The caller must clear the returned array when it is finished with it.

    A failed lookup is tried again after 10, 30 and 60 seconds. It is not tried again when
    TotalTimeoutSeconds would be passed, or when the error cannot go away by itself, for
    example because the secret, the bws program or the access token file does not exist. Each
    failed attempt is logged with its error code, never with the key or the token.
  #>
  [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseSingularNouns', '', Justification = 'Returns a byte array')]
  [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSAvoidGlobalVars', '', Justification = 'Only the error history holds the code of the failed step')]
  [CmdletBinding()]
  [OutputType([byte[]])]
  param(
    [Parameter(Mandatory)][ValidateNotNullOrEmpty()][string] $EncryptionSecretName,
    [Parameter()][ValidateRange(1, 4)][int] $MaxAttempts = 4,
    [Parameter()][ValidateRange(1, 3600)][int] $TimeoutSeconds = 120,
    [Parameter()][ValidateRange(1, 3600)][int] $TotalTimeoutSeconds = 300
  )

  process {
    $fn = 'Get-SqlServerBackupEncryptionPasswordBytes'
    $mn = 'ATAP.Utilities.DatabaseManagement.Powershell'
    $waitSeconds = 10, 30, 60
    # Failed steps that another attempt cannot repair.
    $permanentCodes = '^ATAP\.SecretRead\.(Wrapper\.(ResolveStore|LoadProvider|UnsupportedStore)|Bws\.(LoadTokenReader|DiscoverNative|MatchSecret|ExtractValue)|Token\.(ResolvePath|LocateCredential))(,|$)'
    $timer = [System.Diagnostics.Stopwatch]::StartNew()
    $password = $null
    for ($attempt = 1; ; $attempt++) {
      $newestError = if ($global:Error.Count) { $global:Error[0] }
      try {
        $remaining = [math]::Max(1, $TotalTimeoutSeconds - [int]$timer.Elapsed.TotalSeconds)
        $password = Invoke-SqlServerBackupKeyLookup -EncryptionSecretName $EncryptionSecretName -TimeoutSeconds ([math]::Min($TimeoutSeconds, $remaining))
        if ($attempt -gt 1) { Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Important -Message "Attempt $attempt to look up secret '$EncryptionSecretName' succeeded." }
        break
      }
      catch {
        $failure = $_
        # Get-SecretATAP reports only that its provider failed. The code of the step that
        # failed is on the earlier errors of the same attempt.
        $codes = @([string]$failure.FullyQualifiedErrorId)
        foreach ($record in @($global:Error)) {
          if ([object]::ReferenceEquals($record, $newestError)) { break }
          $codes += [string]$record.FullyQualifiedErrorId
        }
        $secretCodes = @($codes | Where-Object { $_ -match '^ATAP\.SecretRead\.' } | ForEach-Object { ($_ -split ',')[0] } | Select-Object -Unique)
        $reason = if ($failure.Exception -is [System.TimeoutException]) { 'time limit' } elseif ($secretCodes) { $secretCodes -join ', ' } else { $failure.Exception.GetType().Name }
        $permanent = @($codes -match $permanentCodes).Count -gt 0 -or $failure.Exception -is [System.Management.Automation.CommandNotFoundException]

        $wait = if ($attempt -lt $MaxAttempts) { $waitSeconds[$attempt - 1] }
        $next = if ($permanent) { 'Another attempt cannot help.' }
        elseif ($null -eq $wait) { 'No attempts are left.' }
        elseif ($timer.Elapsed.TotalSeconds + $wait -ge $TotalTimeoutSeconds) { "The total limit of $TotalTimeoutSeconds seconds leaves no time for another attempt." }
        $outcome = if ($next) { $next } else { "Trying again in $wait seconds." }
        Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Warning -Message "Attempt $attempt of $MaxAttempts to look up secret '$EncryptionSecretName' failed ($reason). $outcome"
        if ($next) { throw $failure }
        Start-Sleep -Seconds $wait
      }
    }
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
    [Parameter()][ValidateNotNullOrEmpty()][string] $EncryptionSecretName = 'dbEncryption.ATAPUtilities.Production',
    [Parameter()][ValidateRange(1, 4)][int] $MaxKeyAttempts = 4
  )

  process {
    $passwordBytes = $null
    $keyProblem = $null
    try {
      try { $passwordBytes = Get-SqlServerBackupEncryptionPasswordBytes -EncryptionSecretName $EncryptionSecretName -MaxAttempts $MaxKeyAttempts }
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
