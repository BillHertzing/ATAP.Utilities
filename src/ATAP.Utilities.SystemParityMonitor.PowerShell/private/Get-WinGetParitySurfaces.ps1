function Get-WinGetParitySurfaces {
  [CmdletBinding()]
  param(
    [Parameter(Mandatory)]
    [string] $ExportRoot,

    [ValidateRange(1, 300)]
    [int] $ExportTimeoutSeconds = 60
  )

  begin {
    $fn = 'Get-WinGetParitySurfaces'
    $mn = 'ATAP.Utilities.SystemParityMonitor.PowerShell'
    Write-ParityMessage -FunctionName $fn -ModuleName $mn -Level Debug -Message 'Collecting installed packages correlated to the winget source.'
  }

  process {
    $source = 'Microsoft.WinGet.Client\Get-WinGetPackage -Source winget'
    try {
      $packages = [Collections.Generic.List[object]]::new()
      $client = Get-Command -Name 'Microsoft.WinGet.Client\Get-WinGetPackage' -CommandType Cmdlet -ErrorAction SilentlyContinue | Select-Object -First 1
      if ($client) {
        # InstalledVersion, never Version/AvailableVersions (which describe the catalog).
        foreach ($package in @(& $client -Source 'winget' -ErrorAction Stop)) {
          if ($null -eq $package -or $package.Id -isnot [string] -or $package.InstalledVersion -isnot [string] -or
            [string]::IsNullOrWhiteSpace($package.Id) -or [string]::IsNullOrWhiteSpace($package.InstalledVersion)) {
            throw 'WinGet client identifier and installed version must be nonempty scalar strings.'
          }
          $packages.Add([pscustomobject]@{ Id = $package.Id; Version = $package.InstalledVersion })
        }
      } else {
        $source = 'Signed Microsoft.DesktopAppInstaller winget.exe export'
        $candidates = @(
          Get-ChildItem -LiteralPath 'C:\Program Files\WindowsApps' -Directory -Filter 'Microsoft.DesktopAppInstaller_*_x64__8wekyb3d8bbwe' -ErrorAction Stop |
            ForEach-Object {
              if ($_.Name -match '^Microsoft\.DesktopAppInstaller_(?<Version>\d+\.\d+\.\d+\.\d+)_x64__8wekyb3d8bbwe$') {
                [pscustomobject]@{ Version = [version]$Matches.Version; Binary = (Join-Path $_.FullName 'winget.exe') }
              }
            } | Sort-Object Version -Descending
        )
        if ($candidates.Count -eq 0) {
          return [pscustomobject]@{ Category = 'PackageManagerStatus'; Item = 'Machine/WinGet'; Value = '<not-installed>'; Source = $source }
        }
        $binary = $null
        foreach ($candidate in $candidates) {
          $signature = Get-AuthenticodeSignature -LiteralPath $candidate.Binary -ErrorAction Stop
          if ($signature.Status -eq 'Valid' -and $signature.SignerCertificate.Subject -match '(^|,\s*)O=Microsoft Corporation(,|$)') {
            $binary = $candidate.Binary
            break
          }
        }
        if (-not $binary) { throw 'No valid Microsoft-signed WinGet binary was found in WindowsApps.' }
        if (-not [IO.Path]::IsPathFullyQualified($ExportRoot)) {
          throw 'WinGet export requires an absolute operational scratch path under _generated.'
        }
        $anchorMatch = [regex]::Match($ExportRoot, '^(?<Anchor>.*?[\\/]_generated)(?:[\\/]|$)', [Text.RegularExpressions.RegexOptions]::IgnoreCase)
        if (-not $anchorMatch.Success) { throw 'WinGet export root is outside an exact _generated directory boundary.' }
        $generatedRoot = [IO.Path]::GetFullPath($anchorMatch.Groups['Anchor'].Value).TrimEnd([char[]]'\/')
        $ExportRoot = [IO.Path]::GetFullPath($ExportRoot).TrimEnd([char[]]'\/')
        $separator = [IO.Path]::DirectorySeparatorChar
        if ($ExportRoot -ine $generatedRoot -and -not $ExportRoot.StartsWith("$generatedRoot$separator", [StringComparison]::OrdinalIgnoreCase)) {
          throw 'WinGet export root escapes its _generated directory.'
        }
        $exportDirectory = [IO.Path]::GetFullPath((Join-Path $ExportRoot ([guid]::NewGuid().ToString('N'))))
        $exportPath = [IO.Path]::GetFullPath((Join-Path $exportDirectory 'Installed.json'))
        $diagnosticPath = [IO.Path]::GetFullPath((Join-Path $exportDirectory 'ExportDiagnostic.json'))
        if (-not $exportDirectory.StartsWith("$ExportRoot$separator", [StringComparison]::OrdinalIgnoreCase) -or
          -not $exportPath.StartsWith("$exportDirectory$separator", [StringComparison]::OrdinalIgnoreCase) -or
          -not $diagnosticPath.StartsWith("$exportDirectory$separator", [StringComparison]::OrdinalIgnoreCase)) {
          throw 'WinGet export child path escapes its accepted scratch directory.'
        }
        # Resolve and validate every output path before the first write.
        $null = New-Item -ItemType Directory -Path $ExportRoot -Force -ErrorAction Stop
        $null = New-Item -ItemType Directory -Path $exportDirectory -ErrorAction Stop
        $source = "$binary export;Inventory=$exportPath;Diagnostic=$diagnosticPath"
        # No PATH alias, table parsing, source repair or agreement acceptance.
        # This path owns exactly one process. Both streams drain asynchronously
        # BEFORE waiting; neither normal completion nor cleanup waits unboundedly.
        $exportProcess = $null
        $stdoutTask = $null
        $stderrTask = $null
        $started = $false
        $ownedProcessId = $null
        $terminalObserved = $false
        $timedOut = $false
        $stopAttempted = $false
        $cleanupFailure = $null
        $drainCompleted = $false
        try {
          $startInfo = [Diagnostics.ProcessStartInfo]::new()
          $startInfo.FileName = $binary
          $startInfo.UseShellExecute = $false
          $startInfo.CreateNoWindow = $true
          $startInfo.RedirectStandardOutput = $true
          $startInfo.RedirectStandardError = $true
          foreach ($argument in @('export', '--source', 'winget', '--include-versions', '--output', $exportPath, '--disable-interactivity')) {
            $startInfo.ArgumentList.Add($argument)
          }
          $exportProcess = New-Object -TypeName System.Diagnostics.Process
          $exportProcess.StartInfo = $startInfo
          $started = $exportProcess.Start()
          if (-not $started) { throw 'WinGet export process did not start.' }
          $ownedProcessId = $exportProcess.Id
          $stdoutTask = $exportProcess.StandardOutput.ReadToEndAsync()
          $stderrTask = $exportProcess.StandardError.ReadToEndAsync()
          $terminalObserved = $exportProcess.WaitForExit($ExportTimeoutSeconds * 1000)
          if (-not $terminalObserved) {
            $timedOut = $true
            throw [TimeoutException]::new("WinGetExportTimeout;LimitSeconds=$ExportTimeoutSeconds")
          }
          $drainCompleted = [Threading.Tasks.Task]::WhenAll([Threading.Tasks.Task[]]@($stdoutTask, $stderrTask)).Wait(2000)
          if (-not $drainCompleted) { throw [TimeoutException]::new('WinGetExportStreamTimeout;DrainLimitMilliseconds=2000') }
          $result = [pscustomobject]@{ ExitCode = $exportProcess.ExitCode }
        } finally {
          if ($started -and -not $terminalObserved) {
            $stopAttempted = $true
            try { $exportProcess.Kill($true) } catch { $cleanupFailure = $_.Exception.GetType().FullName }
            try { $terminalObserved = $exportProcess.WaitForExit(2000) } catch { $cleanupFailure = $_.Exception.GetType().FullName }
          }
          if ($null -ne $stdoutTask -and $null -ne $stderrTask -and -not $drainCompleted) {
            try { $drainCompleted = [Threading.Tasks.Task]::WhenAll([Threading.Tasks.Task[]]@($stdoutTask, $stderrTask)).Wait(2000) }
            catch { $cleanupFailure = $_.Exception.GetType().FullName }
          }
          # Completed streams are kept separately and bounded in the diagnostic.
          $stdout = if ($null -ne $stdoutTask -and $stdoutTask.IsCompletedSuccessfully) { $stdoutTask.GetAwaiter().GetResult() } else { $null }
          $stderr = if ($null -ne $stderrTask -and $stderrTask.IsCompletedSuccessfully) { $stderrTask.GetAwaiter().GetResult() } else { $null }
          if ($stdout -and $stdout.Length -gt 4096) { $stdout = $stdout.Substring(0, 4096) }
          if ($stderr -and $stderr.Length -gt 4096) { $stderr = $stderr.Substring(0, 4096) }
          try {
            [pscustomobject]@{ Kind = 'WinGetExportDiagnostic-v1'; LimitSeconds = $ExportTimeoutSeconds; Started = $started; OwnedProcessId = $ownedProcessId
              TerminalObserved = $terminalObserved; TimedOut = $timedOut; OwnedTreeStopAttempted = $stopAttempted
              CleanupWaitMilliseconds = 2000; DrainWaitMilliseconds = 2000; DrainCompleted = $drainCompleted
              CleanupFailure = $cleanupFailure; Stdout = $stdout; Stderr = $stderr } |
              ConvertTo-Json -Depth 5 | Set-Content -LiteralPath $diagnosticPath -Encoding utf8 -ErrorAction Stop
          } catch { } # An inaccessible diagnostic must not hide the primary timeout/error.
          if ($null -ne $exportProcess) { try { $exportProcess.Dispose() } catch { } }
        }
        if ($result.ExitCode -ne 0) { throw "WinGet export failed with exit code $($result.ExitCode)." }
        $exportFile = Get-Item -LiteralPath $exportPath -ErrorAction Stop
        if ($exportFile.Length -le 0 -or $exportFile.Length -gt 16MB) { throw 'WinGet export was empty or exceeded the 16 MiB inventory limit.' }
        $json = Get-Content -LiteralPath $exportPath -Raw -ErrorAction Stop | ConvertFrom-Json -Depth 32 -ErrorAction Stop
        if ($null -eq $json -or $null -eq $json.PSObject.Properties['Sources'] -or $json.Sources -isnot [array]) {
          throw 'WinGet export has no Sources array.'
        }
        foreach ($catalog in $json.Sources) {
          if ($catalog.SourceDetails.Name -cne 'winget' -or $null -eq $catalog.PSObject.Properties['Packages'] -or $catalog.Packages -isnot [array]) {
            throw 'WinGet export contains an unexpected source or malformed Packages array.'
          }
          foreach ($package in $catalog.Packages) {
            if ($null -eq $package -or $package -is [array] -or
              $package.PackageIdentifier -isnot [string] -or $package.Version -isnot [string] -or
              [string]::IsNullOrWhiteSpace($package.PackageIdentifier) -or [string]::IsNullOrWhiteSpace($package.Version)) {
              throw 'WinGet export PackageIdentifier and Version must be nonempty scalar strings.'
            }
            $packages.Add([pscustomobject]@{ Id = $package.PackageIdentifier; Version = $package.Version })
          }
        }
        # Retain this invocation's export, including malformed evidence, for diagnosis.
      }
      ConvertTo-ParityWinGetSurfaces -Packages $packages.ToArray() -Source $source
    } catch {
      # Partial/malformed inventories are never reported as an empty success.
      [pscustomobject]@{ Category = 'PackageManagerStatus'; Item = 'Machine/WinGet'; Value = "AuditError=$($_.Exception.Message)"; Source = $source }
    }
  }

  end {
  }
}
