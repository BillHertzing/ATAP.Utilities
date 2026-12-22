function Remove-AceOutpostClaudeInheritedName {
  <#
  .SYNOPSIS
    Leaves only known Claude names in a metered Claude Code launch environment and returns the names it removed.
  .DESCRIPTION
    Claude Code reads more than a thousand CLAUDE_ and ANTHROPIC_ names, and some make it ignore the
    route pinned in --settings. New ones arrive with new versions, so names are passed on only when
    listed here: sign-in, model, local tools and limits on what Claude Code may do. None of them
    chooses an address, proxy, provider or socket. Other variables are not touched. Only the child's
    block changes. The names removed are returned so that a missing setting can be noticed.
  #>
  [CmdletBinding()]
  [OutputType([string[]])]
  param(
    [Parameter(Mandatory)]
    [System.Diagnostics.ProcessStartInfo]$StartInfo
  )

  $known = @(
    'ANTHROPIC_API_KEY', 'ANTHROPIC_AUTH_TOKEN', 'CLAUDE_CODE_OAUTH_TOKEN'
    'ANTHROPIC_MODEL', 'ANTHROPIC_SMALL_FAST_MODEL', 'ANTHROPIC_DEFAULT_FABLE_MODEL', 'ANTHROPIC_DEFAULT_HAIKU_MODEL'
    'ANTHROPIC_DEFAULT_OPUS_MODEL', 'ANTHROPIC_DEFAULT_SONNET_MODEL', 'CLAUDE_CODE_SUBAGENT_MODEL'
    'CLAUDE_CODE_EFFORT_LEVEL', 'CLAUDE_CODE_MAX_OUTPUT_TOKENS', 'CLAUDE_CODE_MAX_RETRIES'
    'CLAUDE_CONFIG_DIR', 'CLAUDE_CODE_TMPDIR', 'CLAUDE_CODE_GIT_BASH_PATH', 'CLAUDE_CODE_SHELL'
    'CLAUDE_CODE_USE_POWERSHELL_TOOL', 'CLAUDE_CODE_POWERSHELL_RESPECT_EXECUTION_POLICY'
    'CLAUDE_CODE_SUBPROCESS_ENV_SCRUB', 'CLAUDE_CODE_RESTRICT_PERSONAL_CONFIG', 'CLAUDE_CODE_IGNORE_PERSISTED_TRUST', 'CLAUDE_CODE_PERSONAL_HOOKS_OFF', 'CLAUDE_CODE_MCP_ALLOWLIST_ENV', 'CLAUDE_CODE_STRICT_INLINE_SHELL_RM_PROMPT', 'CLAUDE_CODE_SAFE_MODE', 'CLAUDE_CODE_RESTRICTED', 'CLAUDE_CODE_SIMPLE'
    'CLAUDE_CODE_SKIP_PROMPT_HISTORY', 'CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC'
    'CLAUDE_CODE_DISABLE_OFFICIAL_MARKETPLACE_AUTOINSTALL', 'CLAUDE_CODE_DISABLE_AUTO_MEMORY'
    'CLAUDE_CODE_DISABLE_BACKGROUND_TASKS', 'CLAUDE_CODE_DISABLE_CRON', 'CLAUDE_CODE_DISABLE_FEEDBACK_SURVEY'
    'CLAUDE_CODE_DISABLE_FILE_CHECKPOINTING', 'CLAUDE_CODE_DISABLE_TERMINAL_TITLE', 'CLAUDE_CODE_DISABLE_WEB_FETCH'
  )
  foreach ($name in @($StartInfo.Environment.Keys) | Sort-Object) {
    if ($name -match '^_?(CLAUDE|ANTHROPIC)_' -and $name -notin $known) {
      $null = $StartInfo.Environment.Remove($name)
      $name
    }
  }
}
