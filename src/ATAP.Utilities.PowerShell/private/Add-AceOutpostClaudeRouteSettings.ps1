function Add-AceOutpostClaudeRouteSettings {
  <#
  .SYNOPSIS
    Returns the Claude Code argument vector with the metered route pinned in its --settings document.
  .DESCRIPTION
    Claude Code replaces inherited environment values with the env entries of its settings files, so
    a user or project file could send traffic around the proxy. Values in --settings take precedence
    over those files. Only a credential-free loopback endpoint is accepted, because the result is
    placed on a command line. Messages never quote the document.
  #>
  [CmdletBinding()]
  [OutputType([string[]])]
  param(
    [AllowEmptyCollection()]
    [AllowEmptyString()]
    [string[]]$ArgumentList = @(),

    [Parameter(Mandatory)]
    [ValidatePattern('\Ahttp://127\.0\.0\.1:[0-9]{1,5}\z')]
    [string]$BridgeEndpoint,

    [Parameter(Mandatory)]
    [ValidateNotNullOrEmpty()]
    [string]$NoProxy
  )

  # Both spellings are set. Claude Code merges settings by exact name, while Windows treats the two
  # as one variable, so a file holding both spellings could otherwise have the last word.
  $route = [System.Collections.Generic.Dictionary[string, string]]::new([System.StringComparer]::Ordinal)
  foreach ($name in Get-AceOutpostClaudeRouteName) {
    # Empty selects Claude Code's own provider and API address, whatever a settings file or the
    # caller's shell says. An address on this computer would otherwise be exempt through NO_PROXY.
    $value = switch ($name) {
      'HTTP_PROXY' { $BridgeEndpoint }
      'HTTPS_PROXY' { $BridgeEndpoint }
      'NO_PROXY' { $NoProxy }
      default { '' }
    }
    $route[$name] = $value
    $route[$name.ToLowerInvariant()] = $value
  }

  $arguments = [System.Collections.Generic.List[string]]::new()
  foreach ($argument in $ArgumentList) { $arguments.Add($argument) }

  # Options end at '--'; anything after it is prompt text and is never inspected.
  $optionCount = $arguments.IndexOf('--')
  if ($optionCount -lt 0) { $optionCount = $arguments.Count }
  $found = @(for ($index = 0; $index -lt $optionCount; $index++) {
      if ($arguments[$index] -ieq '--settings' -or $arguments[$index] -like '--settings=*') { $index }
    })
  if ($found.Count -gt 1) {
    throw 'The Claude Code arguments contain --settings more than once. The metered launch needs exactly one document to pin the proxy route.'
  }

  $json = '{}'
  $separate = $false
  if ($found.Count -eq 1) {
    $separate = $arguments[$found[0]] -ieq '--settings'
    if ($separate -and $found[0] + 1 -ge $optionCount) {
      throw 'The Claude Code --settings option has no value.'
    }
    $json = if ($separate) { $arguments[$found[0] + 1] } else { $arguments[$found[0]].Substring('--settings='.Length) }
  }

  # A parser message can quote the document, so failures are reported without it. The assignment is
  # inside the try because PowerShell would enumerate a JsonObject emitted as output.
  $document = $null
  try { $document = [System.Text.Json.Nodes.JsonNode]::Parse($json) } catch { $document = $null }
  if ($document -isnot [System.Text.Json.Nodes.JsonObject]) {
    throw 'The Claude Code --settings value must be an inline JSON object so that the metered launch can pin the proxy route.'
  }

  $environment = $null
  $existingNames = @()
  try {
    if ($document.ContainsKey('env')) {
      $null = $document.TryGetPropertyValue('env', [ref]$environment)
      if ($environment -isnot [System.Text.Json.Nodes.JsonObject]) { throw 'env' }
      $existingNames = @(foreach ($entry in $environment.GetEnumerator()) { $entry.Key })
    } else {
      $environment = [System.Text.Json.Nodes.JsonObject]::new()
      $document.Add('env', $environment)
    }
  } catch {
    throw 'The env entry of the Claude Code --settings document could not be read as a JSON object.'
  }
  foreach ($name in $existingNames) {
    if ($name -in $route.Keys) {
      throw "The Claude Code --settings document already sets '$name'. The metered launch owns the proxy route and API address."
    }
  }
  foreach ($name in $route.Keys) {
    $environment.Add($name, [System.Text.Json.Nodes.JsonNode]::Parse((ConvertTo-Json -InputObject $route[$name] -Compress)))
  }

  $text = $document.ToJsonString()
  if ($found.Count -eq 0) {
    $arguments.Insert(0, $text)
    $arguments.Insert(0, '--settings')
  } elseif ($separate) {
    $arguments[$found[0] + 1] = $text
  } else {
    $arguments[$found[0]] = "--settings=$text"
  }
  , $arguments.ToArray()
}
