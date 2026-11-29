BeforeAll {
  . (Join-Path $PSScriptRoot '..\..\public\Resolve-AceOutpostInterceptionEnvironment.ps1')
  . (Join-Path $PSScriptRoot '..\..\public\Start-AceOutpostMeteredHarness.ps1')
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
    Mock Resolve-AceOutpostInterceptionEnvironment {
      [pscustomobject]@{ Environment = 'QA'; ProxyPort = 50002; RootPemPath = $script:pem; RootCertificateSha256 = ('A' * 64); RootThumbprint = ('B' * 40); Source = 'Parameter'; MapPath = 'x' }
    }
    # Nothing listens on 50002 in the test, so the listener preflight must name the resolved port.
    { Start-AceOutpostMeteredHarness -Client Codex -LaunchMode Wait -Environment QA -Confirm:$false } | Should -Throw '*127.0.0.1:50002*'
    Should -Invoke Resolve-AceOutpostInterceptionEnvironment -Times 1 -Exactly -ParameterFilter { $Environment -eq 'QA' }
  }
}
