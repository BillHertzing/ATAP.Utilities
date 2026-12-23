function Resolve-AceOutpostCodexApiSettings {
  <#
  .SYNOPSIS
    Checks the Codex program and its configuration files before an API-credit session.
  .DESCRIPTION
    The program must be the exact file that was tested. An update of Codex can move requests to another
    process or address, so a new file needs the tests again and a new hash here.

    Command-line settings change single values; other values in the files stay. A file is therefore
    refused when it names our provider, selects a profile, or has a permissions section, which can turn
    on Codex's own network proxy. A requirements.toml ranks above the command line and is always
    refused. The files are searched as text, not read as TOML, so a harmless file can be refused.

    An agent role can choose another model and service tier, but not another provider or profile
    (core/src/agent/role.rs of Codex 0.179.0). A role file that sets one of the two is refused. Roles
    are read from the agents folder beside each configuration file; one that is declared with a path of
    its own is refused.
  .PARAMETER WorkingDirectory
    The session's folder. Codex also reads .codex\config.toml there and in every parent folder. It may
    not be a link or lie below one, because the real folder has other parents.
  .OUTPUTS
    PSCustomObject with HarnessSha256 and ContextWindow: 272,000 tokens, or less when a file says so.
  #>
  [CmdletBinding()]
  [OutputType([PSCustomObject])]
  param(
    [Parameter(Mandatory)]
    [string]$HarnessPath,

    [Parameter(Mandatory)]
    [string]$WorkingDirectory,

    [ValidateNotNullOrEmpty()]
    [string]$CodexHome = $(if ($env:CODEX_HOME) { $env:CODEX_HOME } else { Join-Path ([Environment]::GetFolderPath('UserProfile')) '.codex' }),

    [ValidateNotNullOrEmpty()]
    [string]$SystemDirectory = (Join-Path ([Environment]::GetFolderPath('CommonApplicationData')) 'OpenAI\Codex'),

    # Codex 0.179.0 as installed on 2026-12-21, the file used in test T3.
    [ValidatePattern('\A[0-9A-Fa-f]{64}\z')]
    [string]$ApprovedSha256 = 'D16DB4BF23E2CB0BAC36C326DBB3D36A391157C22D8F2FE4E078DA11613570CE'
  )

  process {
    $harnessSha256 = (Get-FileHash -LiteralPath $HarnessPath -Algorithm SHA256 -ErrorAction Stop).Hash
    if ($harnessSha256 -ne $ApprovedSha256) {
      throw "The Codex program at '$HarnessPath' is not the version tested for API credits (SHA-256 $harnessSha256)."
    }

    $requirements = Join-Path $SystemDirectory 'requirements.toml'
    if (Test-Path -LiteralPath $requirements) {
      throw "The Codex requirements file '$requirements' ranks above the launcher's settings. An API-credit session cannot start."
    }

    $files = [System.Collections.Generic.List[string]]::new()
    $files.Add((Join-Path $SystemDirectory 'config.toml'))
    $files.Add((Join-Path $CodexHome 'config.toml'))
    for ($folder = [System.IO.DirectoryInfo]::new($WorkingDirectory); $null -ne $folder; $folder = $folder.Parent) {
      # Not the ReparsePoint attribute: every Dropbox folder has it.
      if ($folder.LinkTarget) { throw "The folder '$($folder.FullName)' is a link. Start the API-credit session in the real folder." }
      $files.Add((Join-Path $folder.FullName '.codex\config.toml'))
    }

    $contextWindow = 272000
    foreach ($file in $files | Select-Object -Unique) {
      if (-not (Test-Path -LiteralPath $file)) { continue }
      # Messages name the file and the setting, never a value: these files can hold credentials.
      $text = [System.IO.File]::ReadAllText($file)
      $found = if ($text -match 'atap-metered-api') { 'the provider atap-metered-api' }
      elseif ($text -match '(?m)^\s*["'']?profile["'']?\s*=') { 'a profile' }
      elseif ($text -match '(?m)^\s*\[?\s*["'']?permissions["'']?\s*[.\]=]') { 'a permissions section' }
      elseif ($text -match '(?m)^[^#\r\n]*\bconfig_file["'']?\s*=') { 'an agent role with its own config_file' }
      if ($found) { throw "The Codex configuration '$file' contains $found. An API-credit session cannot start with it." }

      foreach ($match in [regex]::Matches($text, '(?m)^[^#\r\n]*\bmodel_context_window["'']?\s*=\s*(?<Value>[^\s#,}]*)')) {
        $value = 0
        if (-not [int]::TryParse($match.Groups['Value'].Value.Replace('_', ''), [ref]$value) -or $value -lt 1) {
          throw "The Codex configuration '$file' has a model_context_window that is not a plain number."
        }
        $contextWindow = [Math]::Min($contextWindow, $value)
      }
    }

    foreach ($file in $files | Select-Object -Unique) {
      $roleFolder = Join-Path (Split-Path -Path $file) 'agents'
      if (-not (Test-Path -LiteralPath $roleFolder)) { continue }
      foreach ($role in Get-ChildItem -LiteralPath $roleFolder -Filter '*.toml' -File -Recurse -Force -FollowSymlink -ErrorAction Stop) {
        if ([System.IO.File]::ReadAllText($role.FullName) -match '(?m)^\s*["'']?(model|service_tier)["'']?\s*=') {
          throw "The Codex agent role '$($role.FullName)' sets '$($Matches[1])'. An API-credit session cannot start with it."
        }
      }
    }

    [pscustomobject]@{ HarnessSha256 = $harnessSha256; ContextWindow = $contextWindow }
  }
}
