function Assert-AceOutpostClaudeManagedRoute {
  <#
  .SYNOPSIS
    Refuses a metered Claude Code launch when managed settings set the proxy route, API address or provider.
  .DESCRIPTION
    Managed settings take precedence over the --settings document that pins the metered route, so the
    launch cannot override them. Checks the Windows managed files, both policy registry keys and the
    local copy of organization-delivered settings. A policy helper is refused too, because a program
    supplies those settings and they cannot be checked here. Messages contain names and locations,
    never values.
  #>
  [CmdletBinding()]
  param(
    [ValidateNotNullOrEmpty()]
    [string]$ManagedDirectory = (Join-Path $env:ProgramFiles 'ClaudeCode'),

    [ValidateNotNullOrEmpty()]
    [string[]]$PolicyKey = @('HKLM:\SOFTWARE\Policies\ClaudeCode', 'HKCU:\SOFTWARE\Policies\ClaudeCode'),

    [string]$ConfigDirectory
  )

  if ([string]::IsNullOrWhiteSpace($ConfigDirectory)) {
    $ConfigDirectory = if ([string]::IsNullOrWhiteSpace($env:CLAUDE_CONFIG_DIR)) { Join-Path $env:USERPROFILE '.claude' } else { $env:CLAUDE_CONFIG_DIR }
  }
  $routeNames = @(Get-AceOutpostClaudeRouteName) + @(Get-AceOutpostClaudeRouteName -LaunchOnly)

  $documents = [ordered]@{}
  try {
    $files = @(
      Join-Path $ManagedDirectory 'managed-settings.json'
      Join-Path $ConfigDirectory 'remote-settings.json'
      $dropInDirectory = Join-Path $ManagedDirectory 'managed-settings.d'
      if (Test-Path -LiteralPath $dropInDirectory -PathType Container) {
        Get-ChildItem -LiteralPath $dropInDirectory -Filter '*.json' -File -Force -ErrorAction Stop | ForEach-Object FullName
      }
    )
    foreach ($file in $files) {
      if (Test-Path -LiteralPath $file -PathType Leaf) { $documents[$file] = Get-Content -LiteralPath $file -Raw -ErrorAction Stop }
    }
    foreach ($key in $PolicyKey) {
      if (Test-Path -LiteralPath $key) { $documents[$key] = (Get-Item -LiteralPath $key -ErrorAction Stop).GetValue('Settings') }
    }
  } catch {
    throw 'Managed Claude settings exist but could not be read. Refusing a launch whose metered route cannot be confirmed.'
  }

  foreach ($source in $documents.Keys) {
    $text = [string]$documents[$source]
    if ([string]::IsNullOrWhiteSpace($text)) { continue }
    $names = @()
    $helpers = @()
    try {
      $document = [System.Text.Json.Nodes.JsonNode]::Parse($text)
      if ($document -isnot [System.Text.Json.Nodes.JsonObject]) { throw 'object' }
      $helpers = @(foreach ($entry in $document.GetEnumerator()) { if ($entry.Key -in 'policyHelper', 'policyHelpers') { $entry.Key } })
      $environment = $null
      if ($document.TryGetPropertyValue('env', [ref]$environment) -and $null -ne $environment) {
        if ($environment -isnot [System.Text.Json.Nodes.JsonObject]) { throw 'env' }
        $names = @(foreach ($entry in $environment.GetEnumerator()) { if ($entry.Key -in $routeNames) { $entry.Key } })
      }
    } catch {
      throw "Managed Claude settings at '$source' could not be read as JSON. Refusing a launch whose metered route cannot be confirmed."
    }
    if ($helpers.Count -gt 0) {
      throw "Managed Claude settings at '$source' use $($helpers -join ', '), so a program supplies settings that could override the metered route. Claude Code was not started."
    }
    if ($names.Count -gt 0) {
      throw "Managed Claude settings at '$source' set $($names -join ', '), which would override the metered route. Claude Code was not started."
    }
  }
}
