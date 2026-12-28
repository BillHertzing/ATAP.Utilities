# tests/Unit/Start-AceOutpostMeteredHarness.ProviderApiKey.Tests.ps1
#
# Sprint 0017 Task 17.84: the core never puts an OpenAI API key in a child's environment.
#   - ProviderApiKeySecretName is refused for every client, before any secret is read;
#   - inherited OPENAI_API_KEY / CODEX_API_KEY never flow into a Codex child.
#
# No provider traffic: the child is pwsh running a probe that records only whether each key
# name is present, never a value. Every key used here is an obviously fake literal.

#Requires -Module @{ ModuleName = 'Pester'; ModuleVersion = '6.2.0' }

BeforeAll {
  . (Join-Path $PSScriptRoot '..\..\private\Test-AceOutpostCurrentUserRootTrust.ps1')
  . (Join-Path $PSScriptRoot '..\..\public\Start-AceOutpostMeteredHarness.ps1')
  if (Get-Module -ListAvailable -Name PSFramework) {
    Import-Module PSFramework -ErrorAction SilentlyContinue
  }

  $script:pwshPath = (Get-Command pwsh -CommandType Application | Select-Object -First 1).Source
  $script:stateDirectory = Join-Path $TestDrive 'AceOutpostState'
  New-Item -ItemType Directory -Path $script:stateDirectory -Force | Out-Null
  Set-Content -LiteralPath (Join-Path $script:stateDirectory 'AceOutpost-Interception-Root.pem') -Value 'test-root-placeholder'

  $script:providerSecretName = 'Test.Codex.Provider.API.Key'
  $script:fakeProviderKey = 'fake-provider-key-for-unit-tests'
  $script:fakeInheritedKey = 'fake-inherited-key-for-unit-tests'
  $script:resolvedNames = [System.Collections.Generic.List[string]]::new()
  function Get-SecretATAP {
    param([string]$SecretName)
    $script:resolvedNames.Add($SecretName)
    switch ($SecretName) {
      $script:providerSecretName { return $script:fakeProviderKey }
      default { return 'test-user:test-secret' }
    }
  }

  # Records presence and sentinel equality only, never a value.
  $script:stubPath = Join-Path $TestDrive 'key-probe.ps1'
  Set-Content -LiteralPath $script:stubPath -Encoding utf8 -Value @'
param([string]$OutPath, [string]$ProviderSentinel, [string]$InheritedSentinel)
$record = [ordered]@{}
foreach ($n in 'OPENAI_API_KEY', 'CODEX_API_KEY') {
  $v = [Environment]::GetEnvironmentVariable($n, 'Process')
  $record[$n] = [ordered]@{
    Present          = -not [string]::IsNullOrEmpty($v)
    IsProviderKey    = ($v -ceq $ProviderSentinel)
    IsInheritedKey   = ($v -ceq $InheritedSentinel)
  }
}
$record | ConvertTo-Json -Depth 4 | Set-Content -LiteralPath $OutPath -Encoding utf8
'@

  $script:proxyPort = $null
  for ($candidate = 50020; $candidate -le 50099 -and $null -eq $script:proxyPort; $candidate++) {
    try {
      $attempt = [System.Net.Sockets.TcpListener]::new([System.Net.IPAddress]::Loopback, $candidate)
      $attempt.Start()
      $script:listener = $attempt
      $script:proxyPort = $candidate
    } catch {
      # In use or excluded; try the next one.
    }
  }
  if ($null -eq $script:proxyPort) { throw 'No bindable loopback port in 50020-50099.' }

  function Invoke-KeyProbe {
    param(
      [string]$Client = 'Codex',
      [hashtable]$Extra = @{}
    )
    $outPath = Join-Path $TestDrive ("key-{0}.json" -f [guid]::NewGuid().ToString('N'))
    $arguments = @('-NonInteractive', '-File', $script:stubPath, $outPath, $script:fakeProviderKey, $script:fakeInheritedKey)
    $result = Start-AceOutpostMeteredHarness -Client $Client -LaunchMode Wait -ProxyPort $script:proxyPort `
      -StateDirectory $script:stateDirectory -HarnessPath $script:pwshPath -ArgumentList $arguments `
      -Confirm:$false @Extra
    [pscustomobject]@{
      Result   = $result
      OutPath  = $outPath
      Captured = if (Test-Path -LiteralPath $outPath) { Get-Content -LiteralPath $outPath -Raw | ConvertFrom-Json } else { $null }
    }
  }

  function Invoke-WithInheritedKeys {
    param([scriptblock]$ScriptBlock)
    $saved = @{}
    foreach ($n in 'OPENAI_API_KEY', 'CODEX_API_KEY') {
      $saved[$n] = [Environment]::GetEnvironmentVariable($n, 'Process')
      [Environment]::SetEnvironmentVariable($n, $script:fakeInheritedKey, 'Process')
    }
    try { & $ScriptBlock } finally {
      foreach ($n in $saved.Keys) { [Environment]::SetEnvironmentVariable($n, $saved[$n], 'Process') }
    }
  }
}

AfterAll {
  if ($null -ne $script:listener) { $script:listener.Stop() }
  Remove-Item -LiteralPath Function:\Get-SecretATAP -ErrorAction SilentlyContinue
}

Describe 'Start-AceOutpostMeteredHarness ProviderApiKeySecretName' -Tag 'Unit' {

  It 'removes inherited API keys from a subscription-mode Codex child' {
    Invoke-WithInheritedKeys {
      $script:probe = Invoke-KeyProbe
    }
    $script:probe.Captured.OPENAI_API_KEY.Present | Should -BeFalse
    $script:probe.Captured.CODEX_API_KEY.Present | Should -BeFalse
    $script:probe.Result.ProviderApiKeyInjected | Should -BeFalse
    $script:probe.Result.ProviderApiKeySecretName | Should -BeNullOrEmpty
  }

  It 'refuses the parameter for <Client> <Label> before any secret is read or process started' -ForEach @(
    @{ Client = 'Codex'; Label = 'console'; Extra = @{} }
    @{ Client = 'Codex'; Label = 'with the credential bridge'; Extra = @{ CredentialBridge = $true } }
    @{ Client = 'Codex'; Label = 'desktop'; Extra = @{ ChromiumProxyBridge = $true } }
    @{ Client = 'ClaudeCode'; Label = 'console'; Extra = @{ CredentialBridge = $true } }
    @{ Client = 'ClaudeDesktop'; Label = 'desktop'; Extra = @{ ChromiumProxyBridge = $true } }
  ) {
    $script:resolvedNames.Clear()
    $outPath = Join-Path $TestDrive ("refused-{0}.json" -f [guid]::NewGuid().ToString('N'))
    {
      Start-AceOutpostMeteredHarness -Client $Client -LaunchMode Wait -ProxyPort $script:proxyPort `
        -StateDirectory $script:stateDirectory -HarnessPath $script:pwshPath `
        -ProviderApiKeySecretName $script:providerSecretName `
        -ArgumentList @('-NonInteractive', '-File', $script:stubPath, $outPath, 'x', 'y') -Confirm:$false @Extra
    } | Should -Throw -ExpectedMessage 'ProviderApiKeySecretName is turned off*'
    $script:resolvedNames.Count | Should -Be 0
    Test-Path -LiteralPath $outPath | Should -BeFalse
  }
}
