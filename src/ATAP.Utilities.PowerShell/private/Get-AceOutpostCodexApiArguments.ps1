function Get-AceOutpostCodexApiArguments {
  <#
  .SYNOPSIS
    Returns the Codex command line for an API-credit session: our settings plus the caller's arguments.
  .DESCRIPTION
    The settings send every model request to the private gateway, and turn off what costs more than a
    standard request. None of them is secret. They were read in the source of Codex 0.179.0
    and 0.180.0-alpha.5.1; the provider settings were also run with real Codex against a stand-in.

    The gateway refuses dear tiers and paid tools itself. These settings keep Codex from asking.

    Arguments that could choose another provider, account, configuration or background server are
    refused. Text after the end-of-options marker (--) is a prompt and is not looked at.
  .PARAMETER ContextWindow
    From Resolve-AceOutpostCodexApiSettings. It is never more than 272,000 tokens, where the price rises.
  .PARAMETER Model
    The model Codex uses when the caller names none: the first one that the binding file allows. Codex's
    own default may not be allowed. A caller's -m ranks above it; the gateway checks every request.
  .OUTPUTS
    The complete argument list, one string per argument.
  #>
  [CmdletBinding()]
  [OutputType([string[]])]
  param(
    [Parameter(Mandatory)]
    [ValidateRange(1, 65535)]
    [int]$GatewayPort,

    [Parameter(Mandatory)]
    [ValidateRange(1, 272000)]
    [int]$ContextWindow,

    [ValidatePattern('\A[A-Za-z0-9_.-]{1,128}\z')]
    [string]$Model,

    [AllowEmptyCollection()]
    [AllowEmptyString()]
    [string[]]$ArgumentList = @()
  )

  begin {
    # The subcommands of Codex 0.180.0-alpha.5.1 other than exec. A resumed or forked session may bring its own
    # provider; the others do not run a session, or run it in another process.
    $refusedCommands = 'agents', 'tcp-tunnel', 'e', 'review', 'login', 'git-credential', 'logout', 'mcp', 'plugin', 'app-server',
      'remote-control', 'app', 'completion', 'update', 'doctor', 'sandbox', 'debug', 'execpolicy', 'resume', 'queue', 'archive', 'delete',
      'migrate-rollouts', 'migrate-nfs-db', 'unarchive', 'fork', 'responses-api-proxy', 'exec-server', 'features'
    $refusedOptions = '\A(-[cpC]|--(config|profile|oss|local-provider|remote|remote-auth-token-env|enable|disable|search|' +
      'approve-for-me|approvals-reviewer|web-search|service-tier|cyber-access-program|not-so-yolo|cloud|cloud-[a-z-]+|cd|worktree|no-daemon)(=|\z))'
  }

  process {
    $isExec = $ArgumentList.Count -gt 0 -and $ArgumentList[0] -ceq 'exec'
    $own = if ($isExec) { @($ArgumentList | Select-Object -Skip 1) } else { @($ArgumentList) }
    foreach ($argument in $own) {
      if ($argument -ceq '--') { break }
      if ($argument -cmatch $refusedOptions) {
        throw "An API-credit session cannot use the Codex option '$($Matches[1].TrimEnd('='))'. The launcher sets the provider, the configuration and the folder itself."
      }
      if ($argument -cin $refusedCommands -or $argument -ceq 'exec') {
        throw "An API-credit session cannot use the Codex command '$argument'. Only a new interactive session or 'exec' as the first argument is possible. Put a prompt after '--'."
      }
    }

    $provider = 'model_providers.atap-metered-api'
    $settings = @(
      'model_provider="atap-metered-api"'
      "$provider.name=`"OpenAI API credits (AceOutpost)`""
      "$provider.base_url=`"http://127.0.0.1:$GatewayPort/v1`""
      "$provider.wire_api=`"responses`""
      "$provider.supports_websockets=false"
      'service_tier="default"'
      'web_search="disabled"'
      'approvals_reviewer="user"'
      "model_context_window=$ContextWindow"
      'shell_environment_policy.inherit="core"'
      'features.statsig_gates=false'
      'features.fast_mode=false'
      'features.ultrafast_mode=false'
      'features.image_generation=false'
      'features.network_proxy=false'
      'features.respect_system_proxy=false'
    )

    if ($Model) { $settings += "model=`"$Model`"" }

    # The shared background server would send the requests from another process. exec has none.
    if ($isExec) { 'exec' } else { '--no-daemon' }
    foreach ($setting in $settings) { '-c'; $setting }
    $own
  }
}
