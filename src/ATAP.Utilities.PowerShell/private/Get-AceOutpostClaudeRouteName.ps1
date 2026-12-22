function Get-AceOutpostClaudeRouteName {
  <#
  .SYNOPSIS
    Returns the environment names in Claude settings that decide where Claude Code sends its traffic.
  .DESCRIPTION
    One list for both the pinned --settings document and the managed-settings check. A provider
    switch matters because another provider's address can be on this computer, which NO_PROXY exempts.
    Names are listed one by one: other CLAUDE_CODE_USE_ names are unrelated to the route.
  .PARAMETER LaunchOnly
    Returns instead the three names with which Claude Code uses a socket or treats the provider as
    chosen by its host, and then ignores the API address and provider switches in --settings.
    Remove-AceOutpostClaudeInheritedName keeps them out of the launch; managed settings must not set them.
  #>
  [CmdletBinding()]
  [OutputType([string[]])]
  param([switch]$LaunchOnly)

  if ($LaunchOnly) {
    'ANTHROPIC_UNIX_SOCKET'
    'CLAUDE_CODE_PROVIDER_MANAGED_BY_HOST'
    'CLAUDE_CODE_HOST_AUTH_ENV_VAR'
    return
  }
  'HTTP_PROXY'
  'HTTPS_PROXY'
  'NO_PROXY'
  'ANTHROPIC_BASE_URL'
  'CLAUDE_CODE_USE_BEDROCK'
  'CLAUDE_CODE_USE_VERTEX'
  'CLAUDE_CODE_USE_FOUNDRY'
  'CLAUDE_CODE_USE_MANTLE'
  'CLAUDE_CODE_USE_ANTHROPIC_AWS'
  'CLAUDE_CODE_USE_ANTHROPIC_GOOGLE_CLOUD'
  'CLAUDE_CODE_USE_GATEWAY'
}
