# Sprint 0017 Task 17.84: the Codex command line of an API-credit session. Codex is not started.

#Requires -Module @{ ModuleName = 'Pester'; ModuleVersion = '6.2.0' }

BeforeAll {
  . (Join-Path $PSScriptRoot '..\..\private\Get-AceOutpostCodexApiArguments.ps1')
  $script:settings = @(
    'model_provider="atap-metered-api"'
    'model_providers.atap-metered-api.name="OpenAI API credits (AceOutpost)"'
    'model_providers.atap-metered-api.base_url="http://127.0.0.1:43210/v1"'
    'model_providers.atap-metered-api.wire_api="responses"'
    'model_providers.atap-metered-api.supports_websockets=false'
    'service_tier="default"', 'web_search="disabled"', 'approvals_reviewer="user"', 'model_context_window=200000'
    'shell_environment_policy.inherit="core"'
    'features.statsig_gates=false', 'features.fast_mode=false', 'features.ultrafast_mode=false', 'features.image_generation=false'
    'features.network_proxy=false', 'features.respect_system_proxy=false'
  )
  $script:pairs = foreach ($setting in $script:settings) { '-c'; $setting }
  function Get-TestArguments([string[]]$Own) { Get-AceOutpostCodexApiArguments -GatewayPort 43210 -ContextWindow 200000 -ArgumentList $Own }
}

Describe 'Get-AceOutpostCodexApiArguments' -Tag 'Unit' {
  It 'keeps an interactive session in its own process and puts the settings before the caller''s arguments' {
    Get-TestArguments @('-m', 'model-a', '--', 'a prompt') | Should -BeExactly (@('--no-daemon') + $script:pairs + @('-m', 'model-a', '--', 'a prompt'))
    Get-TestArguments @() | Should -BeExactly (@('--no-daemon') + $script:pairs)
  }

  It 'puts the settings after exec, which has no background server' {
    Get-TestArguments @('exec', '--json', '--', 'a prompt') | Should -BeExactly (@('exec') + $script:pairs + @('--json', '--', 'a prompt'))
  }

  It 'refuses <Argument>' -ForEach (@(
      '-c', '-cmodel_provider="openai"', '--config', '--config=x=1', '-p', '-papikey', '--profile', '--profile=apikey', '--oss', '--local-provider=ollama',
      '--remote', '--remote=ws://x', '--remote-auth-token-env=X', '--enable', '--enable=fast_mode', '--disable=x', '--search', '--approve-for-me',
      '--approvals-reviewer', '--approvals-reviewer=guardian', '--web-search', '--web-search=live', '--service-tier', '--service-tier=priority', '--cyber-access-program',
      '--not-so-yolo', '--cloud', '--cloud-env=x', '-C', '-CD:\x', '--cd', '--cd=D:\x', '--worktree', '--no-daemon',
      'resume', 'fork', 'review', 'e', 'app-server', 'remote-control', 'login', 'logout', 'queue', 'features', 'exec') | ForEach-Object { @{ Argument = $_ } }) {
    { Get-TestArguments @('-m', 'model-a', $Argument) } | Should -Throw '*API-credit session cannot use*'
    { Get-TestArguments @('exec', $Argument) } | Should -Throw '*API-credit session cannot use*'
  }

  It 'does not show the value of a refused option' {
    { Get-TestArguments @('--config=secret-looking') } | Should -Throw -ExpectedMessage "*'--config'*"
    $message = try { Get-TestArguments @('--config=secret-looking') } catch { "$_" }
    $message | Should -Not -Match 'secret-looking'
  }

  It 'leaves a prompt after the end-of-options marker alone' {
    (Get-TestArguments @('exec', '--', '--config'))[-1] | Should -BeExactly '--config'
    (Get-TestArguments @('--', 'review'))[-1] | Should -BeExactly 'review'
  }

  It 'accepts options that only start like a refused one' {
    { Get-TestArguments @('--color', 'never', '--skip-git-repo-check', '--sandbox', 'read-only') } | Should -Not -Throw
  }

  It 'sets the given model before the caller''s arguments, so that -m still ranks above it' {
    $all = Get-AceOutpostCodexApiArguments -GatewayPort 43210 -ContextWindow 200000 -Model 'model-b.1' -ArgumentList 'exec', '-m', 'model-a'
    $all | Should -BeExactly (@('exec') + $script:pairs + @('-c', 'model="model-b.1"', '-m', 'model-a'))
  }

  It 'refuses a model name that could end the setting' {
    { Get-AceOutpostCodexApiArguments -GatewayPort 1 -ContextWindow 1 -Model 'a"b' } | Should -Throw
  }

  It 'cannot raise the context window above 272,000 tokens' {
    { Get-AceOutpostCodexApiArguments -GatewayPort 1 -ContextWindow 272001 } | Should -Throw
    Get-AceOutpostCodexApiArguments -GatewayPort 1 -ContextWindow 272000 | Should -Contain 'model_context_window=272000'
  }
}
