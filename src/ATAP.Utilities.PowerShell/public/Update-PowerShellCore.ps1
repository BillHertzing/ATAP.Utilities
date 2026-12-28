#Requires -Version 7.0
function Update-PowerShellCore {
  <#
  .SYNOPSIS
    Updates the all-users PowerShell 7 of this computer with Microsoft's MSI package.

  .DESCRIPTION
    Finds the newest stable release in the same line as the installed version (for example
    7.6.x), downloads its x64 MSI package, checks it, and installs it over the present version.

    The function stays in the installed line on purpose. From 7.7 on, Microsoft publishes no MSI
    package. The MSIX package installs to another folder, but services, scheduled tasks and
    scripts start C:\Program Files\PowerShell\7\pwsh.exe. The result shows a newer line in
    NewestRelease, and the function never installs it.

    Before the installation, the package must have the SHA-256 that GitHub publishes for it and a
    valid signature by Microsoft. The options of the last installation (PATH, remoting, telemetry,
    Microsoft Update) are used again. The profile and configuration files in the PowerShell folder
    are copied first and compared afterwards.

    The installer removes the old version before it installs the new one. While it runs, nothing
    can start pwsh.exe, so let all chats and scripts finish first.

    The function asks the installer to close no program. But while Windows removes the old
    version, it does not use that setting and can close programs that use files of the PowerShell
    folder. Save your work first. Files in use stay in memory until the next restart, so
    RestartNeeded is usually true. Restart Windows soon: until then, open PowerShell windows run
    the old program with new files.

    The version is read by starting pwsh.exe, because a running PowerShell can still get the old
    version of its own replaced file. If Windows has registered the new version, but pwsh.exe does
    not show it before the restart, the Status is RestartRequired. That is no failed installation.

  .PARAMETER Version
    A version to install instead of the newest one, for example 7.6.11. It must be in the
    installed line.

  .PARAMETER OutputDirectory
    Folder for the package, the installer log and the copies. Default: PowerShellUpdate under
    ARTIFACTS_PATH.

  .PARAMETER PwshPath
    The installed pwsh.exe.

  .PARAMETER Force
    Installs also when the installed version is the same or newer.

  .OUTPUTS
    PSCustomObject with VersionBefore, VersionTarget, VersionAfter, NewestRelease, Status
    (Current, NotRun, Updated, RestartRequired), RestartNeeded, ChangedFiles and LogPath.
    VersionAfter is empty when pwsh.exe did not start before the restart.

  .EXAMPLE
    Update-PowerShellCore -WhatIf
    Shows the installed version and the version that would be installed.

  .EXAMPLE
    Update-PowerShellCore
    Asks once, then updates PowerShell. Needs an elevated window.

  .NOTES
    AI assisted using ./.claude/Rules/Powershell.md as guidelines.
    Implements SC-0363.
  #>
  [CmdletBinding(SupportsShouldProcess = $true, ConfirmImpact = 'High')]
  [OutputType([PSCustomObject])]
  param(
    [Parameter()]
    [ValidatePattern('^\d+\.\d+\.\d+$')]
    [string] $Version,

    [Parameter()]
    [string] $OutputDirectory,

    [Parameter()]
    [ValidateNotNullOrEmpty()]
    [string] $PwshPath = (Join-Path $env:ProgramFiles 'PowerShell\7\pwsh.exe'),

    [Parameter()]
    [switch] $Force
  )

  begin {
    $fn = $MyInvocation.MyCommand.Name
    $mn = 'ATAP.Utilities.PowerShell'
    Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Debug -Message "Entering $fn"

    # Asks a new process. Do not read VersionInfo here: for the pwsh.exe that runs this function,
    # Windows returns the version of the loaded program, also after the file was replaced.
    # '-Version' loads no profile and prints, for example, 'PowerShell 7.6.10'.
    function Get-InstalledPwshVersion([string] $Path) {
      $output = (& $Path -Version) -join ' '
      if ($output -notmatch '^PowerShell (\d+\.\d+\.\d+)\s*$') {
        throw "'$Path' has the version '$output'. This function updates stable versions only."
      }
      [version] $Matches[1]
    }
  }

  process {
    $before = Get-InstalledPwshVersion $PwshPath
    $line = '{0}.{1}' -f $before.Major, $before.Minor

    $uri = 'https://api.github.com/repos/PowerShell/PowerShell/releases?per_page=100'
    try {
      Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Debug -Message "Calling $uri" -Tag 'RestCall'
      $response = Invoke-RestMethod -Uri $uri -ErrorAction Stop
      Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Debug -Message "Successfully returned from $uri" -Tag 'RestCall'
    } catch {
      Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Error -Message "Could not read the PowerShell releases: $($_.Exception.Message)"
      throw
    }
    $releases = @(
      $response |
        ForEach-Object { $_ } |
        Where-Object { -not $_.draft -and -not $_.prerelease -and $_.tag_name -match '^v\d+\.\d+\.\d+$' } |
        ForEach-Object {
          $number = $_.tag_name.Substring(1)
          [PSCustomObject]@{
            Version = [version] $number
            Asset   = $_.assets | Where-Object { $_.name -eq "PowerShell-$number-win-x64.msi" } | Select-Object -First 1
          }
        } | Sort-Object -Property Version -Descending
    )
    if ($releases.Count -eq 0) { throw 'GitHub returned no stable PowerShell release.' }

    $inLine = @($releases | Where-Object {
        $_.Asset -and $_.Version.Major -eq $before.Major -and $_.Version.Minor -eq $before.Minor
      })
    $target = if ($Version) { $inLine | Where-Object { $_.Version -eq [version] $Version } } else { $inLine | Select-Object -First 1 }
    if (-not $target) {
      $wanted = if ($Version) { "PowerShell $Version" } else { "a PowerShell $line release" }
      throw "Found no MSI package for $wanted. Only the installed line $line can be updated."
    }

    $result = [PSCustomObject]@{
      VersionBefore = $before
      VersionTarget = $target.Version
      VersionAfter  = $before
      NewestRelease = $releases[0].Version
      Status        = 'NotRun'
      RestartNeeded = $false
      ChangedFiles  = @()
      LogPath       = $null
    }
    if ($before -ge $target.Version -and -not $Force) {
      $result.Status = 'Current'
      return $result
    }
    if (-not $PSCmdlet.ShouldProcess($PwshPath, "Update PowerShell from $before to $($target.Version)")) { return $result }

    if (-not [Environment]::IsPrivilegedProcess) { throw 'The update needs an elevated window (Run as administrator).' }
    if ("$($target.Asset.digest)" -notmatch '^sha256:([0-9a-f]{64})$') {
      throw "GitHub gives no SHA-256 for $($target.Asset.name)."
    }
    $expectedHash = $Matches[1]

    if (-not $OutputDirectory) {
      $artifacts = 'Process', 'User', 'Machine' |
        ForEach-Object { [Environment]::GetEnvironmentVariable('ARTIFACTS_PATH', $_) } |
        Where-Object { $_ } | Select-Object -First 1
      if (-not $artifacts) { throw 'ARTIFACTS_PATH is not set. Use -OutputDirectory.' }
      $OutputDirectory = Join-Path $artifacts 'PowerShellUpdate'
    }
    $runFolder = Join-Path $OutputDirectory ('{0}-to-{1}-{2:yyyyMMdd-HHmmss}' -f $before, $target.Version, (Get-Date))
    $copyFolder = Join-Path $runFolder 'Files-Before'
    $null = New-Item -ItemType Directory -Path $copyFolder -Force -ErrorAction Stop
    $msi = Join-Path $runFolder $target.Asset.name
    $result.LogPath = Join-Path $runFolder 'Install.log'

    $uri = $target.Asset.browser_download_url
    try {
      Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Debug -Message "Calling $uri" -Tag 'WebRequestCall'
      Invoke-WebRequest -Uri $uri -OutFile $msi -ErrorAction Stop
      Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Debug -Message "Successfully returned from $uri" -Tag 'WebRequestCall'
    } catch {
      Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Error -Message "Could not download the package: $($_.Exception.Message)"
      throw
    }
    $actualHash = (Get-FileHash -LiteralPath $msi -Algorithm SHA256 -ErrorAction Stop).Hash
    if ($actualHash -ne $expectedHash) { throw "Wrong SHA-256 for '$msi': $actualHash instead of $expectedHash." }
    $signature = Get-AuthenticodeSignature -LiteralPath $msi -ErrorAction Stop
    if ($signature.Status -ne 'Valid' -or $signature.SignerCertificate.Subject -notmatch '(^|, )O=Microsoft Corporation(,|$)') {
      throw "'$msi' has no valid signature by Microsoft (status $($signature.Status))."
    }

    # Our own files in the PowerShell folder. Copy-Item stores the content of a linked file.
    $ownFiles = @(
      foreach ($name in 'profile.ps1', 'Microsoft.PowerShell_profile.ps1', 'HostSettings.ps1', 'global_EnvironmentVariables.ps1', 'powershell.config.json') {
        $path = Join-Path (Split-Path $PwshPath) $name
        if (Test-Path -LiteralPath $path -PathType Leaf) {
          Copy-Item -LiteralPath $path -Destination $copyFolder -ErrorAction Stop
          [PSCustomObject]@{ Path = $path; Hash = (Get-FileHash -LiteralPath $path -Algorithm SHA256 -ErrorAction Stop).Hash }
        }
      }
    )

    $installerOptions = @{
      AddToPath                            = 'ADD_PATH'
      RegisterManifest                     = 'REGISTER_MANIFEST'
      EnablePSRemoting                     = 'ENABLE_PSREMOTING'
      DisableTelemetry                     = 'DISABLE_TELEMETRY'
      AddExplorerContextMenuOpenPowerShell = 'ADD_EXPLORER_CONTEXT_MENU_OPENPOWERSHELL'
      AddFileContextMenuRunPowerShell      = 'ADD_FILE_CONTEXT_MENU_RUNPOWERSHELL'
      UseMU                                = 'USE_MU'
      EnableMU                             = 'ENABLE_MU'
    }
    $last = Get-ItemProperty -Path 'HKLM:\SOFTWARE\Microsoft\PowerShellCore\InstallerProperties' -ErrorAction SilentlyContinue
    $options = @($installerOptions.Keys | Sort-Object | Where-Object { $last.$_ -eq '1' } | ForEach-Object { "$($installerOptions[$_])=1" })

    # MSIRESTARTMANAGERCONTROL=Disable: the installation closes no running program. Windows
    # does not pass it on to the removal of the old version.
    $arguments = @('/i', "`"$msi`"", '/qn', '/norestart', 'MSIRESTARTMANAGERCONTROL=Disable') + $options + @('/l*v', "`"$($result.LogPath)`"")
    Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Important -Message "Installing PowerShell $($target.Version) over $before"
    $installer = Start-Process -FilePath (Join-Path $env:SystemRoot 'System32\msiexec.exe') -ArgumentList $arguments -Wait -PassThru -ErrorAction Stop
    if ($installer.ExitCode -notin 0, 3010) {
      throw "The installer stopped with code $($installer.ExitCode). The old version may be removed already. If pwsh.exe is missing, run this in an elevated Command Prompt: msiexec /i `"$msi`" $($options -join ' '). Log: $($result.LogPath)"
    }

    # Code 0 does not mean that no file was in use. The log tells it: 1603 names a file in use,
    # 1902 and 1903 a file that Windows replaces or deletes at the restart. Without a log, assume a restart.
    $result.RestartNeeded = $installer.ExitCode -eq 3010 -or
      -not (Test-Path -LiteralPath $result.LogPath) -or
      (Select-String -LiteralPath $result.LogPath -Pattern '^Info 1(603|90[23])\.' -Quiet)
    $versionError = $null
    try {
      $result.VersionAfter = Get-InstalledPwshVersion $PwshPath
    } catch {
      $result.VersionAfter = $null
      $versionError = $_.Exception.Message
    }
    $result.ChangedFiles = @(
      foreach ($file in $ownFiles) {
        if (-not (Test-Path -LiteralPath $file.Path) -or (Get-FileHash -LiteralPath $file.Path -Algorithm SHA256).Hash -ne $file.Hash) { $file.Path }
      }
    )
    if ($result.ChangedFiles.Count) {
      Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Warning -Message "Changed or missing after the update: $($result.ChangedFiles -join ', '). Copies: $copyFolder"
    }
    if ($result.VersionAfter -eq $target.Version) {
      $result.Status = 'Updated'
      return $result
    }

    $found = if ($versionError) { "pwsh.exe gives no version ($versionError)" } else { "pwsh.exe is $($result.VersionAfter)" }
    $registered = @(
      Get-ItemProperty -Path 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*' -ErrorAction SilentlyContinue |
        Where-Object { $_.DisplayName -eq 'PowerShell 7-x64' } | ForEach-Object { $_.DisplayVersion }
    )
    if ($result.RestartNeeded -and $registered -contains "$($target.Version).0") {
      $result.Status = 'RestartRequired'
      Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Warning -Message "Windows installed PowerShell $($target.Version), but files were in use and $found. Restart Windows, then check with: pwsh -Version. Log: $($result.LogPath)"
      return $result
    }
    throw "The installer ended with code $($installer.ExitCode), but PowerShell $($target.Version) is not installed correctly: $found; registered in Windows: $(if ($registered) { $registered -join ', ' } else { 'none' }). Log: $($result.LogPath)"
  }

  end {
    Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Debug -Message "Leaving $fn"
  }
}
