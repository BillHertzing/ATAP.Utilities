# tests/Unit/Start-AceOutpostMeteredHarness.ProviderApiKey.Tests.ps1
#
# Codex API-key mode (Sprint 0017, Codex-Api-Token plan unit U2). Covers the
# ProviderApiKeySecretName parameter of the shared launch core:
#   - the resolved key reaches the child's block as OPENAI_API_KEY and nowhere else;
#   - inherited OPENAI_API_KEY / CODEX_API_KEY never flow into a Codex child, in either mode;
#   - an empty secret refuses the launch before CreateProcess;
#   - the parameter is refused for non-Codex clients and packaged desktop launches;
#   - the value never appears in the returned object.
#
# No live provider traffic: the child is pwsh running a probe that records only whether each
# key name is present and whether it equals the fake sentinel, never a value. Every key used
# here is an obviously fake literal.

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
  $script:emptySecretName = 'Test.Codex.Empty.API.Key'
  $script:fakeProviderKey = 'fake-provider-key-for-unit-tests'
  $script:fakeInheritedKey = 'fake-inherited-key-for-unit-tests'
  $script:resolvedNames = [System.Collections.Generic.List[string]]::new()
  function Get-SecretATAP {
    param([string]$SecretName)
    $script:resolvedNames.Add($SecretName)
    switch ($SecretName) {
      $script:providerSecretName { return $script:fakeProviderKey }
      $script:emptySecretName { return '' }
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

  It 'places the resolved key in the child block as OPENAI_API_KEY and reports only the name' {
    $probe = Invoke-KeyProbe -Extra @{ ProviderApiKeySecretName = $script:providerSecretName }

    $probe.Result.ExitCode | Should -Be 0
    $probe.Captured.OPENAI_API_KEY.Present | Should -BeTrue
    $probe.Captured.OPENAI_API_KEY.IsProviderKey | Should -BeTrue
    $probe.Captured.CODEX_API_KEY.Present | Should -BeFalse
    $probe.Result.ProviderApiKeySecretName | Should -Be $script:providerSecretName
    $probe.Result.ProviderApiKeyInjected | Should -BeTrue
    ($probe.Result | ConvertTo-Json -Depth 4) | Should -Not -Match ([regex]::Escape($script:fakeProviderKey))
    $script:resolvedNames | Should -Contain $script:providerSecretName
  }

  It 'never writes the key to this process or to the User or Machine scope' {
    $null = Invoke-KeyProbe -Extra @{ ProviderApiKeySecretName = $script:providerSecretName }

    foreach ($scope in 'Process', 'User', 'Machine') {
      [Environment]::GetEnvironmentVariable('OPENAI_API_KEY', $scope) | Should -Not -Be $script:fakeProviderKey
    }
  }

  It 'replaces inherited OPENAI_API_KEY and removes inherited CODEX_API_KEY in API-key mode' {
    Invoke-WithInheritedKeys {
      $script:probe = Invoke-KeyProbe -Extra @{ ProviderApiKeySecretName = $script:providerSecretName }
    }
    $script:probe.Captured.OPENAI_API_KEY.IsProviderKey | Should -BeTrue
    $script:probe.Captured.OPENAI_API_KEY.IsInheritedKey | Should -BeFalse
    $script:probe.Captured.CODEX_API_KEY.Present | Should -BeFalse
  }

  It 'removes inherited API keys from a subscription-mode Codex child' {
    Invoke-WithInheritedKeys {
      $script:probe = Invoke-KeyProbe
    }
    $script:probe.Captured.OPENAI_API_KEY.Present | Should -BeFalse
    $script:probe.Captured.CODEX_API_KEY.Present | Should -BeFalse
    $script:probe.Result.ProviderApiKeyInjected | Should -BeFalse
    $script:probe.Result.ProviderApiKeySecretName | Should -BeNullOrEmpty
  }

  It 'refuses the launch before CreateProcess when the secret resolves empty' {
    $outPath = Join-Path $TestDrive 'empty-key.json'
    {
      Start-AceOutpostMeteredHarness -Client Codex -LaunchMode Wait -ProxyPort $script:proxyPort `
        -StateDirectory $script:stateDirectory -HarnessPath $script:pwshPath `
        -ProviderApiKeySecretName $script:emptySecretName `
        -ArgumentList @('-NonInteractive', '-File', $script:stubPath, $outPath, 'x', 'y') -Confirm:$false
    } | Should -Throw -ExpectedMessage "*'$($script:emptySecretName)' did not resolve*"
    Test-Path -LiteralPath $outPath | Should -BeFalse
  }

  It 'refuses the parameter for a non-Codex client' {
    {
      Start-AceOutpostMeteredHarness -Client ClaudeCode -LaunchMode Wait -ProxyPort $script:proxyPort `
        -StateDirectory $script:stateDirectory -HarnessPath $script:pwshPath `
        -ProviderApiKeySecretName $script:providerSecretName -Confirm:$false
    } | Should -Throw -ExpectedMessage '*supported only for the Codex client*'
  }

  It 'refuses the parameter for a packaged desktop launch' {
    {
      Start-AceOutpostMeteredHarness -Client Codex -LaunchMode Wait -ProxyPort $script:proxyPort `
        -StateDirectory $script:stateDirectory -HarnessPath $script:pwshPath -ChromiumProxyBridge `
        -ProviderApiKeySecretName $script:providerSecretName -Confirm:$false
    } | Should -Throw -ExpectedMessage '*packaged desktop launches cannot use it*'
  }
}
