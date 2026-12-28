BeforeAll {
  . (Join-Path $PSScriptRoot '..\..\public\Resolve-AceOutpostInterceptionEnvironment.ps1')
  . (Join-Path $PSScriptRoot '..\..\public\Start-AceOutpostMeteredHarness.ps1')
  . (Join-Path $PSScriptRoot '..\..\private\Test-AceOutpostProxyListener.ps1')
  . (Join-Path $PSScriptRoot '..\..\private\Set-AceOutpostCredentialFreeProxyEnvironment.ps1')
  . (Join-Path $PSScriptRoot '..\..\private\Set-AceOutpostCodexProviderEnvironment.ps1')
  if (Get-Module -ListAvailable -Name PSFramework) { Import-Module PSFramework -ErrorAction SilentlyContinue }
  function Get-SecretATAP { param([string]$SecretName) 'test-user:test-secret' }
  $script:pem = Join-Path $TestDrive 'root.pem'
  Set-Content -LiteralPath $script:pem -Value 'placeholder'
}

Describe 'Start-AceOutpostMeteredHarness environment selection' -Tag 'Unit' {
  It 'StartHarness_ExposesEnvironmentParameters' {
    $command = Get-Command Start-AceOutpostMeteredHarness
    $command.Parameters.ContainsKey('Environment') | Should -BeTrue
    $command.Parameters.ContainsKey('EnvironmentMapPath') | Should -BeTrue
    $pattern = ($command.Parameters['Environment'].Attributes | Where-Object { $_ -is [System.Management.Automation.ValidatePatternAttribute] }).RegexPattern
    'Production' | Should -Match $pattern
    'ExpWhertzing' | Should -Match $pattern
  }

  It 'StartHarness_NoEnvironmentSelected_RefusesBeforeAnyLaunchCheck' {
    Mock Resolve-AceOutpostInterceptionEnvironment { throw 'No AceOutpost environment is selected. Set the User environment variable ATAP_ACEOUTPOST_ENVIRONMENT.' }
    Mock Test-Path { $true }
    { Start-AceOutpostMeteredHarness -Client Codex -LaunchMode Wait -Confirm:$false } | Should -Throw '*No AceOutpost environment is selected*'
    Should -Invoke Resolve-AceOutpostInterceptionEnvironment -Times 1 -Exactly
  }

  It 'StartHarness_ExplicitStateDirectory_DoesNotResolveEnvironment' {
    Mock Resolve-AceOutpostInterceptionEnvironment { throw 'must not be called' }
    $empty = Join-Path $TestDrive 'EmptyState'
    $null = New-Item -ItemType Directory -Path $empty -Force
    { Start-AceOutpostMeteredHarness -Client Codex -LaunchMode Wait -StateDirectory $empty -Confirm:$false } | Should -Throw '*interception root was not found*'
    Should -Invoke Resolve-AceOutpostInterceptionEnvironment -Times 0 -Exactly
  }

  It 'StartHarness_ResolvedEnvironment_UsesItsPortAndPem' {
    Mock Test-AceOutpostProxyListener { $false }
    Mock Resolve-AceOutpostInterceptionEnvironment {
      [pscustomobject]@{ Environment = 'QA'; ProxyPort = 50059; RootPemPath = $script:pem; RootCertificateSha256 = ('A' * 64); RootThumbprint = ('B' * 40); Source = 'Parameter'; MapPath = 'x' }
    }
    { Start-AceOutpostMeteredHarness -Client Codex -LaunchMode Wait -Environment QA -Confirm:$false } | Should -Throw '*127.0.0.1:50059*'
    Should -Invoke Resolve-AceOutpostInterceptionEnvironment -Times 1 -Exactly -ParameterFilter { $Environment -eq 'QA' }
    Should -Invoke Test-AceOutpostProxyListener -Times 1 -Exactly -ParameterFilter { $Port -eq 50059 -and $TimeoutMilliseconds -eq 2000 }
  }

  Context 'Explicit digest-bound routing' {
    BeforeEach {
      $script:mapPath = Join-Path $TestDrive 'qa.json'
      $script:mapDigest = 'A' * 64
      $script:binding = [pscustomobject]@{
        Environment = 'QA'; ProxyPort = 50059; RootPemPath = $script:pem
        RootCertificateSha256 = 'B' * 64; MapPath = $script:mapPath
        EnvironmentMapSha256 = $script:mapDigest; RootPemSha256 = 'C' * 64
      }
      Mock Resolve-AceOutpostInterceptionEnvironment { $script:binding }
      Mock Test-AceOutpostProxyListener { $true }
      Mock Get-NetTCPConnection { [pscustomobject]@{ OwningProcess = 1234 } }
      Mock Get-CimInstance { [pscustomobject]@{ Name = 'AceOutpostServiceQA'; State = 'Running'; ProcessId = 1234 } }
      Mock Get-SecretATAP { 'test-user:test-secret' }
      $script:launch = @{
        Client = 'Codex'; LaunchMode = 'Interactive'; CredentialBridge = $true
        Environment = 'QA'; EnvironmentMapPath = $script:mapPath
        ExpectedEnvironmentMapSha256 = $script:mapDigest; HarnessPath = (Get-Command pwsh.exe).Source
        WorkingDirectory = $TestDrive; Confirm = $false
      }
    }

    It 'refuses mixed legacy route arguments before resolution' {
      { Start-AceOutpostMeteredHarness @script:launch -ProxyPort 50055 } | Should -Throw '*cannot be combined*'
      Should -Invoke Resolve-AceOutpostInterceptionEnvironment -Times 0 -Exactly
    }

    It 'refuses a provider host added to the digest-bound no-proxy list' {
      { Start-AceOutpostMeteredHarness @script:launch -NoProxy 'localhost,api.openai.com' } | Should -Throw '*cannot override*NO_PROXY*'
      Should -Invoke Resolve-AceOutpostInterceptionEnvironment -Times 0 -Exactly
    }

    It 'refuses an absent or different parsed map digest before listener or credentials' -ForEach @($null, ('D' * 64)) {
      $script:binding.EnvironmentMapSha256 = $_
      { Start-AceOutpostMeteredHarness @script:launch } | Should -Throw '*map changed after selection*'
      Should -Invoke Test-AceOutpostProxyListener -Times 0 -Exactly
      Should -Invoke Get-SecretATAP -Times 0 -Exactly
    }

    It 'refuses the wrong service owner before credentials' {
      Mock Get-CimInstance { [pscustomobject]@{ Name = 'AceOutpostServiceIntegration'; State = 'Running'; ProcessId = 1234 } }
      { Start-AceOutpostMeteredHarness @script:launch } | Should -Throw '*does not own listener port 50059*'
      Should -Invoke Get-SecretATAP -Times 0 -Exactly
    }

    It 'requires the actual canonical service family for <Tier>' -ForEach @(
      @{ Tier = 'Production'; Port = 50055; Service = 'AceOutpostService' }
      @{ Tier = 'Experimental'; Port = 50056; Service = 'AceOutpostServiceExpWhertzing' }
      @{ Tier = 'Development'; Port = 50057; Service = 'AceOutpostServiceDevWhertzing' }
      @{ Tier = 'Integration'; Port = 50058; Service = 'AceOutpostServiceIntegration' }
      @{ Tier = 'QA'; Port = 50059; Service = 'AceOutpostServiceQA' }
    ) {
      $script:launch.Environment = $Tier
      $script:binding.Environment = $Tier
      $script:binding.ProxyPort = $Port
      $script:service = $Service
      Mock Get-CimInstance { [pscustomobject]@{ Name = $script:service; State = 'Running'; ProcessId = 1234 } }
      Mock Test-AceOutpostProxyListener { $false }
      { Start-AceOutpostMeteredHarness @script:launch } | Should -Throw "*127.0.0.1:$Port*"
      Should -Invoke Get-NetTCPConnection -Times 1 -Exactly -ParameterFilter { $LocalPort -eq $Port }
      Should -Invoke Get-SecretATAP -Times 0 -Exactly
    }

    It 'refuses ambiguous listener owners before probing or resolving credentials' {
      Mock Get-NetTCPConnection { @([pscustomobject]@{ OwningProcess = 1234 }, [pscustomobject]@{ OwningProcess = 4321 }) }
      { Start-AceOutpostMeteredHarness @script:launch } | Should -Throw '*does not have one listener owner*'
      Should -Invoke Test-AceOutpostProxyListener -Times 0 -Exactly
      Should -Invoke Get-SecretATAP -Times 0 -Exactly
    }

    It 'refuses ambiguous service owners sharing one listener process' {
      Mock Get-CimInstance {
        @([pscustomobject]@{ Name = 'AceOutpostServiceQA'; State = 'Running'; ProcessId = 1234 },
          [pscustomobject]@{ Name = 'AceOutpostServiceIntegration'; State = 'Running'; ProcessId = 1234 })
      }
      { Start-AceOutpostMeteredHarness @script:launch } | Should -Throw '*does not own listener port 50059*'
      Should -Invoke Test-AceOutpostProxyListener -Times 0 -Exactly
    }

    It 'refuses a changed trust or map binding immediately before creation' -ForEach @('EnvironmentMapSha256','RootPemSha256') {
      $script:changedField = $_
      $script:resolveCount = 0
      Mock Resolve-AceOutpostInterceptionEnvironment {
        $script:resolveCount++
        if ($script:resolveCount -eq 2) {
          $changed = $script:binding.PSObject.Copy()
          $changed.$script:changedField = 'D' * 64
          return $changed
        }
        $script:binding
      }
      { Start-AceOutpostMeteredHarness @script:launch } | Should -Throw '*binding changed before process creation*'
      Should -Invoke Resolve-AceOutpostInterceptionEnvironment -Times 2 -Exactly -ParameterFilter { $Environment -eq 'QA' -and $MapPath -eq $script:mapPath }
    }

    It 'refuses a changed process owner before creation' {
      $script:ownerChecks = 0
      Mock Get-NetTCPConnection {
        $script:ownerChecks++
        [pscustomobject]@{ OwningProcess = if ($script:ownerChecks -eq 1) { 1234 } else { 4321 } }
      }
      Mock Get-CimInstance { [pscustomobject]@{ Name = 'AceOutpostServiceQA'; State = 'Running'; ProcessId = if ($Filter -eq 'ProcessId=1234') { 1234 } else { 4321 } } }
      { Start-AceOutpostMeteredHarness @script:launch } | Should -Throw '*listener owner changed before process creation*'
      Should -Invoke Get-NetTCPConnection -Times 2 -Exactly
    }

    It 'sanitizes a proxy credential resolver exception before throwing' {
      Mock Get-SecretATAP { throw 'fixture-sensitive-proxy-sentinel' }
      $caught = $null
      try { Start-AceOutpostMeteredHarness @script:launch } catch { $caught = $_ }
      $caught.Exception.Message | Should -Match 'proxy credential SecretName.*could not be resolved'
      $caught.Exception.Message | Should -Not -Match 'fixture-sensitive-proxy-sentinel'
    }

    It 'refuses a provider key SecretName before environment resolution and before any secret is read' {
      { Start-AceOutpostMeteredHarness @script:launch -ProviderApiKeySecretName 'Fixture.ApiKey' } |
        Should -Throw 'ProviderApiKeySecretName is turned off*'
      Should -Invoke Resolve-AceOutpostInterceptionEnvironment -Times 0 -Exactly
      Should -Invoke Get-SecretATAP -Times 0 -Exactly
    }

    It 'refuses strict packaged Desktop activation without private bootstrap before resolution' {
      $desktop = $script:launch.Clone()
      $desktop.Client = 'ClaudeDesktop'
      $desktop.LaunchMode = 'Wait'
      $desktop.Remove('CredentialBridge')
      { Start-AceOutpostMeteredHarness @desktop -ChromiumProxyBridge -RequireCredentialFreeDesktop -PackagedAppUserModelId 'Claude_pzs8sxrjxfjjc!Claude' } |
        Should -Throw '*cannot establish a credential-free Desktop backend route*'
      Should -Invoke Get-SecretATAP -Times 0 -Exactly
    }

    It 'refuses the legacy outside-tree termination guard in strict Desktop mode' {
      $desktop = $script:launch.Clone()
      $desktop.LaunchMode = 'Wait'
      $desktop.Remove('CredentialBridge')
      { Start-AceOutpostMeteredHarness @desktop -ChromiumProxyBridge -RequireCredentialFreeDesktop -GuardPackagedAppReactivation } |
        Should -Throw '*terminates same-package processes outside the launched tree*'
      Should -Invoke Get-SecretATAP -Times 0 -Exactly
    }
  }

  Context 'Credential-free child proxy composition' {
    It 'replaces inherited credential-bearing proxy variables with only the private loopback endpoint' {
      $startInfo = [System.Diagnostics.ProcessStartInfo]::new()
      $startInfo.Environment.Clear()
      foreach ($name in 'HTTP_PROXY', 'https_proxy', 'ALL_PROXY', 'WS_PROXY', 'WSS_PROXY') {
        $startInfo.Environment[$name] = 'http://fixture-user:fixture-sentinel@127.0.0.1:50055'
      }
      $startInfo.Environment['NO_PROXY'] = 'localhost,127.0.0.1,::1'
      $startInfo.Environment['OTHER_FIXTURE'] = 'retained'
      Set-AceOutpostCredentialFreeProxyEnvironment -StartInfo $startInfo -BridgeEndpoint 'http://127.0.0.1:43000'
      $startInfo.Environment['HTTP_PROXY'] | Should -BeExactly 'http://127.0.0.1:43000'
      $startInfo.Environment['HTTPS_PROXY'] | Should -BeExactly 'http://127.0.0.1:43000'
      @($startInfo.Environment.Keys | Where-Object { $_ -in 'ALL_PROXY','WS_PROXY','WSS_PROXY' }).Count | Should -Be 0
      @($startInfo.Environment.Values | Where-Object { $_ -like '*fixture-sentinel*' }).Count | Should -Be 0
      $startInfo.Environment['NO_PROXY'] | Should -BeExactly 'localhost,127.0.0.1,::1'
      $startInfo.Environment['OTHER_FIXTURE'] | Should -BeExactly 'retained'
    }

    It 'rejects a credential-bearing or non-loopback endpoint before touching the child block' -ForEach @(
      'http://fixture-user:fixture-sentinel@127.0.0.1:43000', 'http://192.0.2.1:43000'
    ) {
      $startInfo = [System.Diagnostics.ProcessStartInfo]::new()
      $startInfo.Environment.Clear()
      $startInfo.Environment['HTTP_PROXY'] = 'fixture-original'
      { Set-AceOutpostCredentialFreeProxyEnvironment -StartInfo $startInfo -BridgeEndpoint $_ } | Should -Throw
      $startInfo.Environment['HTTP_PROXY'] | Should -BeExactly 'fixture-original'
    }
  }

  Context 'Codex child provider composition' {
    It 'removes both inherited keys for subscription and leaves unrelated child settings intact' {
      $startInfo = [System.Diagnostics.ProcessStartInfo]::new()
      $startInfo.Environment.Clear()
      $startInfo.Environment['openai_api_key'] = 'fixture-inherited'
      $startInfo.Environment['CODEX_API_KEY'] = 'fixture-inherited'
      $startInfo.Environment['OTHER_FIXTURE'] = 'retained'
      Set-AceOutpostCodexProviderEnvironment -StartInfo $startInfo
      @($startInfo.Environment.Keys | Where-Object { $_ -in 'OPENAI_API_KEY','CODEX_API_KEY' }).Count | Should -Be 0
      $startInfo.Environment['OTHER_FIXTURE'] | Should -BeExactly 'retained'
    }

    It 'cannot be given a key' {
      (Get-Command Set-AceOutpostCodexProviderEnvironment).Parameters.Keys | Should -Not -Contain 'ProviderApiKey'
    }

    It 'leaves Bitwarden and Codex names alone in a subscription session' {
      $startInfo = [System.Diagnostics.ProcessStartInfo]::new()
      $startInfo.Environment.Clear()
      foreach ($name in 'BWS_ACCESS_TOKEN', 'BW_SESSION', 'CODEX_HOME', 'OPENAI_BASE_URL') { $startInfo.Environment[$name] = 'fixture' }
      Set-AceOutpostCodexProviderEnvironment -StartInfo $startInfo | Should -BeNullOrEmpty
      $startInfo.Environment.Count | Should -Be 4
    }

    It 'removes secret-store, account and address names for API credits, and returns only the names' {
      $removed = 'OPENAI_API_KEY', 'CODEX_API_KEY', 'openai_organization', 'OPENAI_ORG_ID', 'OPENAI_PROJECT', 'OPENAI_BASE_URL', 'OPENAI_NAME_OF_TOMORROW',
        'AZURE_OPENAI_API_KEY', 'CHATGPT_BASE_URL', 'CODEX_ACCESS_TOKEN', '_CODEX_INTERNAL', 'BWS_ACCESS_TOKEN', 'bw_session', 'BW_PASSWORD'
      $kept = 'CODEX_HOME', 'PATH', 'SSL_CERT_FILE', 'HTTPS_PROXY', 'NO_PROXY', 'BWANA', 'MY_OPENAI_NOTE'
      $startInfo = [System.Diagnostics.ProcessStartInfo]::new()
      $startInfo.Environment.Clear()
      foreach ($name in $removed + $kept) { $startInfo.Environment[$name] = 'fixture-value' }
      $result = @(Set-AceOutpostCodexProviderEnvironment -StartInfo $startInfo -ApiCredits)
      $result | Sort-Object | Should -Be ($removed | Sort-Object)
      $startInfo.Environment.Keys | Sort-Object | Should -Be ($kept | Sort-Object)
      $result -join ',' | Should -Not -Match 'fixture-value'
    }
  }
}
