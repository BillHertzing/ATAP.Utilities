# A Claude settings file can replace inherited proxy variables, so the core pins the metered route in
# the --settings document (CL-D21-65, CL-D22-02). These tests use a compiled probe instead of Claude
# Code, a loopback listener and a made-up credential. No provider traffic is generated.

#Requires -Module @{ ModuleName = 'Pester'; ModuleVersion = '6.2.0' }

BeforeAll {
  . (Join-Path $PSScriptRoot '..\..\private\Get-AceOutpostClaudeRouteName.ps1')
  . (Join-Path $PSScriptRoot '..\..\private\Add-AceOutpostClaudeRouteSettings.ps1')
  . (Join-Path $PSScriptRoot '..\..\private\Assert-AceOutpostClaudeManagedRoute.ps1')
  . (Join-Path $PSScriptRoot '..\..\private\Remove-AceOutpostClaudeInheritedName.ps1')
  . (Join-Path $PSScriptRoot '..\..\public\Start-AceOutpostMeteredHarness.ps1')
  . (Join-Path $PSScriptRoot '..\..\public\Invoke-AceOutpostMeteredPrompt.ps1')
  if (Get-Module -ListAvailable -Name PSFramework) { Import-Module PSFramework -ErrorAction SilentlyContinue }

  # Written out here so that a name lost from the module's own list fails a test.
  $script:emptyNames = 'ANTHROPIC_BASE_URL', 'CLAUDE_CODE_USE_BEDROCK', 'CLAUDE_CODE_USE_VERTEX', 'CLAUDE_CODE_USE_FOUNDRY', 'CLAUDE_CODE_USE_MANTLE',
    'CLAUDE_CODE_USE_ANTHROPIC_AWS', 'CLAUDE_CODE_USE_ANTHROPIC_GOOGLE_CLOUD', 'CLAUDE_CODE_USE_GATEWAY'
  $script:secretText = 'made-up-secret-91c4'
  $script:credentialText = "made-up-user:$($script:secretText)"
  $script:secretCount = 0
  function Get-SecretATAP { param([string]$SecretName) $script:secretCount++; $script:credentialText }

  $script:stateDirectory = Join-Path $TestDrive 'state'
  $null = New-Item -ItemType Directory -Path $script:stateDirectory -Force
  $script:rootPem = Join-Path $script:stateDirectory 'AceOutpost-Interception-Root.pem'
  Set-Content -LiteralPath $script:rootPem -Value 'placeholder'

  # Records its arguments, its raw command line and whether the credential is anywhere in its block.
  $source = Join-Path $TestDrive 'claude-probe.cs'
  $script:probe = Join-Path $TestDrive 'claude-probe.exe'
  Set-Content -LiteralPath $source -Encoding utf8 -Value @'
using System;
using System.Collections;
using System.IO;
using System.Text;
class ClaudeProbe {
  static string B(string v) { return Convert.ToBase64String(Encoding.UTF8.GetBytes(v)); }
  static int Main(string[] args) {
    var record = new StringBuilder();
    foreach (var a in args) { record.AppendLine("ARG:" + B(a)); }
    record.AppendLine("CMD:" + B(Environment.CommandLine));
    record.AppendLine("PROXY:" + B(Environment.GetEnvironmentVariable("HTTPS_PROXY") ?? ""));
    foreach (var n in new[] { "ANTHROPIC_UNIX_SOCKET", "CLAUDE_CODE_PROVIDER_MANAGED_BY_HOST", "CLAUDE_CODE_HOST_AUTH_ENV_VAR", "MADE_UP_NEIGHBOR" }) {
      record.AppendLine(n + ":" + B(Environment.GetEnvironmentVariable(n) ?? "none"));
    }
    record.AppendLine("NOPROXY:" + B(Environment.GetEnvironmentVariable("NO_PROXY") ?? ""));
    bool leak = false;
    foreach (DictionaryEntry e in Environment.GetEnvironmentVariables()) { if (((string)e.Value).Contains("made-up-secret-91c4")) { leak = true; } }
    record.AppendLine("LEAK:" + B(leak.ToString()));
    foreach (var a in args) { if (a.StartsWith("out=")) { File.WriteAllText(a.Substring(4), record.ToString()); } }
    return 0;
  }
}
'@
  $output = & 'C:\Windows\Microsoft.NET\Framework64\v4.0.30319\csc.exe' /nologo /target:exe "/out:$($script:probe)" $source 2>&1
  if ($LASTEXITCODE -ne 0) { throw "Probe compilation failed: $output" }

  $script:listener = $null
  foreach ($candidate in 50020..50099) {
    $attempt = [System.Net.Sockets.TcpListener]::new([System.Net.IPAddress]::Loopback, $candidate)
    try { $attempt.Start(); $script:listener = $attempt; $script:port = $candidate; break } catch { $attempt.Stop() }
  }
  if ($null -eq $script:listener) { throw 'No bindable loopback test port in 50020-50099.' }

  function Read-ProbeRecord([string]$Path) {
    $record = @{ Args = [System.Collections.Generic.List[string]]::new() }
    foreach ($line in Get-Content -LiteralPath $Path) {
      $kind, $data = $line.Split(':', 2)
      $value = [System.Text.Encoding]::UTF8.GetString([Convert]::FromBase64String($data))
      if ($kind -eq 'ARG') { $record.Args.Add($value) } else { $record[$kind] = $value }
    }
    $record
  }

  function Invoke-CoreProbe([string[]]$Before = @(), [string[]]$After = @(), [string]$LaunchMode = 'Wait', [hashtable]$Extra = @{}) {
    $out = Join-Path $TestDrive "$((New-Guid).ToString('N')).txt"
    $result = Start-AceOutpostMeteredHarness -Client ClaudeCode -LaunchMode $LaunchMode -CredentialBridge -ProxyPort $script:port `
      -StateDirectory $script:stateDirectory -HarnessPath $script:probe -WorkingDirectory $TestDrive -Confirm:$false `
      -ArgumentList (@($Before) + "out=$out" + @($After)) @Extra
    [pscustomobject]@{ Result = $result; Out = $out; Record = if (Test-Path -LiteralPath $out) { Read-ProbeRecord $out } }
  }

  # AsHashtable keeps names that differ only in casing apart.
  function Get-PinnedDocument([string[]]$Arguments) {
    $index = [array]::IndexOf($Arguments, '--settings')
    $Arguments[$index + 1] | ConvertFrom-Json -AsHashtable
  }

  function Assert-PinnedRoute($Document, [string]$Endpoint, [string]$ExpectedNoProxy) {
    foreach ($name in 'HTTP_PROXY', 'http_proxy', 'HTTPS_PROXY', 'https_proxy') { $Document['env'][$name] | Should -BeExactly $Endpoint }
    foreach ($name in 'NO_PROXY', 'no_proxy') { $Document['env'][$name] | Should -BeExactly $ExpectedNoProxy }
    foreach ($name in $script:emptyNames + $script:emptyNames.ToLowerInvariant()) {
      $Document['env'].ContainsKey($name) | Should -BeTrue -Because "$name must be pinned"
      $Document['env'][$name] | Should -BeExactly ''
    }
  }
}

AfterAll {
  if ($null -ne $script:listener) { $script:listener.Stop() }
}

Describe 'Add-AceOutpostClaudeRouteSettings' -Tag 'Unit' {
  BeforeAll {
    $script:bridge = 'http://127.0.0.1:50001'
    $script:bypass = 'localhost,127.0.0.1'
  }

  It 'AddRoute_NoDocument_PutsOneFirst' {
    $result = Add-AceOutpostClaudeRouteSettings -ArgumentList @('-p', '--', 'text') -BridgeEndpoint $script:bridge -NoProxy $script:bypass
    $result | Should -HaveCount 5
    $result[0] | Should -BeExactly '--settings'
    $result[2..4] | Should -Be @('-p', '--', 'text')
    Assert-PinnedRoute (Get-PinnedDocument $result) $script:bridge $script:bypass
  }

  It 'AddRoute_NoArguments_StillPins' {
    $result = Add-AceOutpostClaudeRouteSettings -ArgumentList @() -BridgeEndpoint $script:bridge -NoProxy $script:bypass
    $result | Should -HaveCount 2
    Assert-PinnedRoute (Get-PinnedDocument $result) $script:bridge $script:bypass
  }

  It 'AddRoute_ExistingDocument_KeepsItsOtherEntriesAndPlace' {
    $text = '{"model":"haiku","env":{"NODE_EXTRA_CA_CERTS":"C:\\a b\\root.pem","MY_DATE":"2026-12-22T01:02:03Z"}}'
    $result = Add-AceOutpostClaudeRouteSettings -ArgumentList @('-p', '--settings', $text, '--', 'x') -BridgeEndpoint $script:bridge -NoProxy $script:bypass
    $result | Should -HaveCount 5
    $result[1] | Should -BeExactly '--settings'
    $result[2] | Should -Match '2026-12-22T01:02:03Z'
    $document = Get-PinnedDocument $result
    $document['model'] | Should -BeExactly 'haiku'
    $document['env']['NODE_EXTRA_CA_CERTS'] | Should -BeExactly 'C:\a b\root.pem'
    Assert-PinnedRoute $document $script:bridge $script:bypass
  }

  It 'AddRoute_EqualsForm_IsPinnedInPlace' {
    $result = Add-AceOutpostClaudeRouteSettings -ArgumentList @('--settings={"env":{}}') -BridgeEndpoint $script:bridge -NoProxy $script:bypass
    $result | Should -HaveCount 1
    Assert-PinnedRoute ($result[0].Substring(11) | ConvertFrom-Json -AsHashtable) $script:bridge $script:bypass
  }

  It 'AddRoute_SettingsTextAfterEndOfOptions_IsPromptText' {
    $result = Add-AceOutpostClaudeRouteSettings -ArgumentList @('--settings', '{}', '--', '--settings', 'not json') -BridgeEndpoint $script:bridge -NoProxy $script:bypass
    $result[2..4] | Should -Be @('--', '--settings', 'not json')
  }

  It 'AddRoute_<Label>_IsRefusedWithoutQuotingTheDocument' -ForEach @(
    @{ Label = 'TwoDocuments'; Arguments = @('--settings', '{}', '--settings={"a":"quoted-text"}'); Message = '*more than once*' }
    @{ Label = 'NoValue'; Arguments = @('--settings'); Message = '*has no value*' }
    @{ Label = 'NoValueBeforeEndOfOptions'; Arguments = @('--settings', '--', '{}'); Message = '*has no value*' }
    @{ Label = 'FilePath'; Arguments = @('--settings', 'C:\quoted-text\settings.json'); Message = '*inline JSON object*' }
    @{ Label = 'BrokenJson'; Arguments = @('--settings', '{"a":"quoted-text"'); Message = '*inline JSON object*' }
    @{ Label = 'JsonArray'; Arguments = @('--settings', '["quoted-text"]'); Message = '*inline JSON object*' }
    @{ Label = 'EnvNotAnObject'; Arguments = @('--settings', '{"env":"quoted-text"}'); Message = '*env entry*' }
    @{ Label = 'EnvNull'; Arguments = @('--settings', '{"env":null}'); Message = '*env entry*' }
    @{ Label = 'DuplicateEnv'; Arguments = @('--settings', '{"env":{},"env":{"NO_PROXY":"quoted-text"}}'); Message = '*env entry*' }
    @{ Label = 'OwnNoProxy'; Arguments = @('--settings', '{"env":{"No_Proxy":"quoted-text"}}'); Message = "*already sets 'No_Proxy'*" }
    @{ Label = 'OwnAddress'; Arguments = @('--settings', '{"env":{"ANTHROPIC_BASE_URL":"quoted-text"}}'); Message = "*already sets 'ANTHROPIC_BASE_URL'*" }
  ) {
    $failure = $null
    try { $null = Add-AceOutpostClaudeRouteSettings -ArgumentList $Arguments -BridgeEndpoint $script:bridge -NoProxy $script:bypass } catch { $failure = $_.Exception.Message }
    $failure | Should -BeLike $Message
    $failure | Should -Not -Match 'quoted-text'
  }

  It 'AddRoute_EndpointWithCredential_IsRefused' {
    { Add-AceOutpostClaudeRouteSettings -ArgumentList @() -BridgeEndpoint 'http://user:word@127.0.0.1:50001' -NoProxy $script:bypass } |
      Should -Throw -ExceptionType ([System.Management.Automation.ParameterBindingException])
  }
}

Describe 'Assert-AceOutpostClaudeManagedRoute' -Tag 'Unit' {
  BeforeEach {
    $script:managed = Join-Path $TestDrive (New-Guid).ToString('N')
    $script:config = Join-Path $TestDrive (New-Guid).ToString('N')
    $null = New-Item -ItemType Directory -Path (Join-Path $script:managed 'managed-settings.d'), $script:config -Force
    $script:key = "TestRegistry:\$((New-Guid).ToString('N'))"
    $null = New-Item -Path $script:key
    $script:check = @{ ManagedDirectory = $script:managed; ConfigDirectory = $script:config; PolicyKey = $script:key }
  }

  It 'ManagedRoute_NothingSet_Passes' {
    { Assert-AceOutpostClaudeManagedRoute @script:check } | Should -Not -Throw
    { Assert-AceOutpostClaudeManagedRoute -ManagedDirectory "$($script:managed)-none" -ConfigDirectory "$($script:config)-none" -PolicyKey "$($script:key)-none" } | Should -Not -Throw
  }

  It 'ManagedRoute_<Place>_IsRefusedByNameOnly' -ForEach @(
    @{ Place = 'managed-settings.json' }, @{ Place = 'managed-settings.d\20-a.json' }, @{ Place = 'remote-settings.json' }, @{ Place = 'registry' }
  ) {
    $text = '{"env":{"no_proxy":"quoted-text"}}'
    if ($Place -eq 'registry') { $null = New-ItemProperty -Path $script:key -Name 'Settings' -Value $text }
    else { Set-Content -LiteralPath (Join-Path ($Place -eq 'remote-settings.json' ? $script:config : $script:managed) $Place) -Value $text }
    $failure = $null
    try { Assert-AceOutpostClaudeManagedRoute @script:check } catch { $failure = $_.Exception.Message }
    $failure | Should -BeLike '*set no_proxy,*was not started*'
    $failure | Should -Not -Match 'quoted-text'
  }

  It 'ManagedRoute_<Name>_IsRefused' -ForEach @(@{ Name = 'HTTP_PROXY' }, @{ Name = 'HTTPS_PROXY' }, @{ Name = 'NO_PROXY' }, @{ Name = 'ANTHROPIC_BASE_URL' },
    @{ Name = 'CLAUDE_CODE_USE_BEDROCK' }, @{ Name = 'CLAUDE_CODE_USE_VERTEX' }, @{ Name = 'CLAUDE_CODE_USE_FOUNDRY' }, @{ Name = 'CLAUDE_CODE_USE_MANTLE' },
    @{ Name = 'CLAUDE_CODE_USE_ANTHROPIC_AWS' }, @{ Name = 'CLAUDE_CODE_USE_ANTHROPIC_GOOGLE_CLOUD' }, @{ Name = 'CLAUDE_CODE_USE_GATEWAY' },
    @{ Name = 'ANTHROPIC_UNIX_SOCKET' }, @{ Name = 'CLAUDE_CODE_PROVIDER_MANAGED_BY_HOST' }, @{ Name = 'CLAUDE_CODE_HOST_AUTH_ENV_VAR' }) {
    Set-Content -LiteralPath (Join-Path $script:managed 'managed-settings.json') -Value "{`"env`":{`"$Name`":`"`"}}"
    { Assert-AceOutpostClaudeManagedRoute @script:check } | Should -Throw "*set $Name,*"
  }

  It 'ManagedRoute_<Name>In<Place>_IsRefusedByNameOnly' -ForEach @(
    @{ Name = 'policyHelper'; Place = 'managed-settings.json' }, @{ Name = 'policyHelpers'; Place = 'managed-settings.json' }
    @{ Name = 'policyHelper'; Place = 'registry' }, @{ Name = 'policyHelpers'; Place = 'remote-settings.json' }
  ) {
    $text = "{`"$Name`":{`"path`":`"quoted-text`"}}"
    if ($Place -eq 'registry') { $null = New-ItemProperty -Path $script:key -Name 'Settings' -Value $text }
    else { Set-Content -LiteralPath (Join-Path ($Place -eq 'remote-settings.json' ? $script:config : $script:managed) $Place) -Value $text }
    $failure = $null
    try { Assert-AceOutpostClaudeManagedRoute @script:check } catch { $failure = $_.Exception.Message }
    $failure | Should -BeLike "*use $Name,*was not started*"
    $failure | Should -Not -Match 'quoted-text'
  }

  It 'ManagedRoute_UnrelatedSettings_Pass' {
    Set-Content -LiteralPath (Join-Path $script:managed 'managed-settings.json') -Value '{"model":"NO_PROXY","env":{"MY_NO_PROXY":"x","CLAUDE_CODE_USE_POWERSHELL_TOOL":"1"}}'
    { Assert-AceOutpostClaudeManagedRoute @script:check } | Should -Not -Throw
  }

  It 'ManagedRoute_UnreadableSettings_AreRefusedWithoutQuotingThem' -ForEach @(@{ Text = '{"env":{"A":quoted-text' }, @{ Text = '["quoted-text"]' }, @{ Text = '{"env":"quoted-text"}' }) {
    Set-Content -LiteralPath (Join-Path $script:managed 'managed-settings.json') -Value $Text
    $failure = $null
    try { Assert-AceOutpostClaudeManagedRoute @script:check } catch { $failure = $_.Exception.Message }
    $failure | Should -BeLike '*could not be read as JSON*'
    $failure | Should -Not -Match 'quoted-text'
  }
}

Describe 'Remove-AceOutpostClaudeInheritedName' -Tag 'Unit' {
  BeforeEach {
    $script:info = [System.Diagnostics.ProcessStartInfo]::new()
    $script:info.Environment.Clear()
  }

  It 'InheritedName_<Name>_IsRemovedAndReported' -ForEach @(
    @{ Name = 'CLAUDE_CODE_PROVIDER_MANAGED_BY_HOST' }, @{ Name = 'CLAUDE_CODE_HOST_AUTH_ENV_VAR' }, @{ Name = 'ANTHROPIC_UNIX_SOCKET' }
    @{ Name = 'ANTHROPIC_BASE_URL' }, @{ Name = 'ANTHROPIC_BEDROCK_BASE_URL' }, @{ Name = 'CLAUDE_CODE_USE_BEDROCK' }, @{ Name = 'ANTHROPIC_CUSTOM_HEADERS' }
    @{ Name = 'CLAUDE_CODE_MADE_UP_LATER_NAME' }, @{ Name = 'ANTHROPIC_MADE_UP_LATER_NAME' }, @{ Name = 'CLAUDE_MADE_UP_LATER_NAME' }
    @{ Name = '_CLAUDE_CODE_MADE_UP_LATER_NAME' }, @{ Name = 'claude_code_made_up_later_name' }
  ) {
    $script:info.Environment[$Name] = 'quoted-text'
    $removed = @(Remove-AceOutpostClaudeInheritedName -StartInfo $script:info)
    $removed | Should -Be @($Name)
    $script:info.Environment.ContainsKey($Name) | Should -BeFalse
  }

  It 'InheritedName_<Name>_IsKept' -ForEach @(
    @{ Name = 'ANTHROPIC_API_KEY' }, @{ Name = 'CLAUDE_CODE_OAUTH_TOKEN' }, @{ Name = 'ANTHROPIC_MODEL' }, @{ Name = 'CLAUDE_CONFIG_DIR' }
    @{ Name = 'CLAUDE_CODE_USE_POWERSHELL_TOOL' }, @{ Name = 'CLAUDE_CODE_SUBPROCESS_ENV_SCRUB' }, @{ Name = 'CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC' }
    @{ Name = 'CLAUDE_CODE_RESTRICT_PERSONAL_CONFIG' }, @{ Name = 'CLAUDE_CODE_IGNORE_PERSISTED_TRUST' }, @{ Name = 'CLAUDE_CODE_PERSONAL_HOOKS_OFF' }
    @{ Name = 'CLAUDE_CODE_MCP_ALLOWLIST_ENV' }, @{ Name = 'CLAUDE_CODE_STRICT_INLINE_SHELL_RM_PROMPT' }
    @{ Name = 'CLAUDECODE' }, @{ Name = 'PATH' }, @{ Name = 'MY_CLAUDE_CODE_NOTE' }, @{ Name = 'AWS_REGION' }
  ) {
    $script:info.Environment[$Name] = 'kept'
    Remove-AceOutpostClaudeInheritedName -StartInfo $script:info | Should -BeNullOrEmpty
    $script:info.Environment[$Name] | Should -BeExactly 'kept'
  }

  It 'KnownList_HasNoRouteName' {
    foreach ($name in @(Get-AceOutpostClaudeRouteName) + @(Get-AceOutpostClaudeRouteName -LaunchOnly) | Where-Object { $_ -match '^(CLAUDE|ANTHROPIC)_' }) {
      $script:info.Environment[$name] = 'x'
      Remove-AceOutpostClaudeInheritedName -StartInfo $script:info | Should -Be $name
    }
  }
}

Describe 'Metered Claude Code launch pins its route' -Tag 'Unit' {
  BeforeEach {
    # The suite must not depend on this computer's own managed settings.
    Mock Assert-AceOutpostClaudeManagedRoute { }
    $script:hostName = [Environment]::MachineName.ToLowerInvariant()
  }

  It 'CoreLaunch_<Mode>_PinsTheLiveBridgeAndTheChildValues' -ForEach @(@{ Mode = 'Wait' }, @{ Mode = 'Interactive' }) {
    $launch = Invoke-CoreProbe -Before '--settings', '{"env":{"NODE_USE_SYSTEM_CA":"1"}}' -LaunchMode $Mode
    $launch.Result.ExitCode | Should -Be 0
    $launch.Result.ClaudeRoutePinned | Should -BeTrue
    $document = Get-PinnedDocument $launch.Record.Args
    Assert-PinnedRoute $document $launch.Result.CredentialBridgeEndpoint "localhost,127.0.0.1,::1,$($script:hostName)"
    $document['env']['NODE_USE_SYSTEM_CA'] | Should -BeExactly '1'
    $launch.Record.PROXY | Should -BeExactly $launch.Result.CredentialBridgeEndpoint
    $launch.Record.NOPROXY | Should -BeExactly $document['env']['NO_PROXY']
  }

  It 'CoreLaunch_Inherited<Name>_DoesNotReachTheChild' -ForEach @(
    @{ Name = 'ANTHROPIC_UNIX_SOCKET' }, @{ Name = 'CLAUDE_CODE_PROVIDER_MANAGED_BY_HOST' }, @{ Name = 'CLAUDE_CODE_HOST_AUTH_ENV_VAR' }
  ) {
    $saved = @{}
    foreach ($item in $Name, 'MADE_UP_NEIGHBOR') { $saved[$item] = [Environment]::GetEnvironmentVariable($item, 'Process') }
    try {
      foreach ($item in $Name, 'MADE_UP_NEIGHBOR') { [Environment]::SetEnvironmentVariable($item, 'made-up', 'Process') }
      foreach ($mode in 'Wait', 'Interactive') {
        $launch = Invoke-CoreProbe -LaunchMode $mode
        $record = $launch.Record
        $launch.Result.ClaudeRemovedVariableNames | Should -Contain $Name
        $launch.Result.ClaudeRemovedVariableNames | Should -Not -Contain 'MADE_UP_NEIGHBOR'
        $record[$Name] | Should -BeExactly 'none'
        $record['MADE_UP_NEIGHBOR'] | Should -BeExactly 'made-up' -Because 'the probe must be able to see inherited names'
      }
      [Environment]::GetEnvironmentVariable($Name, 'Process') | Should -BeExactly 'made-up' -Because 'the caller keeps its own environment'
    } finally { foreach ($item in $saved.Keys) { [Environment]::SetEnvironmentVariable($item, $saved[$item], 'Process') } }
  }

  It 'CoreLaunch_NoConnectionThroughTheBridge_IsNotReportedAsMetered' {
    $result = (Invoke-CoreProbe).Result
    $result.BridgeAcceptedConnectionCount | Should -Be 0
    $result.MeteredTrafficObserved | Should -BeExactly $false
  }

  It 'CoreLaunch_CallerNoProxyWithoutHost_IsPinnedAsGiven' {
    $launch = Invoke-CoreProbe -Extra @{ NoProxy = 'Example.TEST'; ExcludeCurrentHostFromNoProxy = $true }
    Assert-PinnedRoute (Get-PinnedDocument $launch.Record.Args) $launch.Result.CredentialBridgeEndpoint 'Example.TEST'
  }

  It 'CoreLaunch_CredentialNeverReachesCommandLineEnvironmentResultOrLog' {
    $encoded = [Convert]::ToBase64String([System.Text.Encoding]::UTF8.GetBytes($script:credentialText))
    $since = Get-Date
    $launch = Invoke-CoreProbe
    $launch.Record.CMD | Should -Match '--settings'
    foreach ($text in $script:secretText, $encoded) {
      $launch.Record.CMD | Should -Not -Match ([regex]::Escape($text))
      ($launch.Result | ConvertTo-Json -Depth 6) | Should -Not -Match ([regex]::Escape($text))
      if (Get-Command Get-PSFMessage -ErrorAction SilentlyContinue) {
        (@(Get-PSFMessage | Where-Object Timestamp -GE $since | ForEach-Object Message) -join "`n") | Should -Not -Match ([regex]::Escape($text))
      }
    }
    $launch.Record.LEAK | Should -BeExactly 'False'
  }

  It 'Adapter_ClaudePrompt_PinsTheRouteBesideItsCertificateSettings' {
    $out = Join-Path $TestDrive 'adapter.txt'
    $result = Invoke-AceOutpostMeteredPrompt -Client ClaudeCode -Prompt '--settings' -ProxyPort $script:port -StateDirectory $script:stateDirectory `
      -HarnessPath $script:probe -Confirm:$false -ArgumentList "out=$out"
    $result.ClaudeRoutePinned | Should -BeTrue
    $result.PSObject.Properties.Name | Should -Contain 'ClaudeRemovedVariableNames'
    $record = Read-ProbeRecord $out
    $record.Args | Should -HaveCount 6
    $record.Args[5] | Should -BeExactly '--settings'
    $document = Get-PinnedDocument $record.Args.ToArray()
    Assert-PinnedRoute $document $record.PROXY "localhost,127.0.0.1,::1,$($script:hostName)"
    $document['env']['NODE_EXTRA_CA_CERTS'] | Should -BeExactly $script:rootPem
    $document['env']['NODE_TLS_REJECT_UNAUTHORIZED'] | Should -BeExactly '1'
  }

  It 'CoreLaunch_Codex_ArgumentsAreUntouched' {
    $out = Join-Path $TestDrive 'codex.txt'
    $result = Start-AceOutpostMeteredHarness -Client Codex -LaunchMode Wait -CredentialBridge -ProxyPort $script:port -StateDirectory $script:stateDirectory `
      -HarnessPath $script:probe -WorkingDirectory $TestDrive -Confirm:$false -ArgumentList "out=$out", '--settings', 'x'
    $result.ClaudeRoutePinned | Should -BeFalse
    $result.ClaudeRemovedVariableNames | Should -BeNullOrEmpty
    (Read-ProbeRecord $out).Args | Should -Be @("out=$out", '--settings', 'x')
    Should -Invoke Assert-AceOutpostClaudeManagedRoute -Times 0 -Exactly
  }

  It 'CoreLaunch_WithoutBridge_IsRefusedBeforeTheCredentialIsRead' -ForEach @(@{ Mode = 'Wait' }, @{ Mode = 'Interactive' }, @{ Mode = 'Detach' }) {
    $before = $script:secretCount
    { Start-AceOutpostMeteredHarness -Client ClaudeCode -LaunchMode $Mode -ProxyPort $script:port -StateDirectory $script:stateDirectory `
        -HarnessPath $script:probe -Confirm:$false } | Should -Throw '*ClaudeCode requires CredentialBridge*'
    $script:secretCount | Should -Be $before
  }

  It 'CoreLaunch_DesktopBridge_IsRefusedForClaudeCode' {
    $before = $script:secretCount
    { Start-AceOutpostMeteredHarness -Client ClaudeCode -LaunchMode Wait -ChromiumProxyBridge -ProxyPort $script:port -StateDirectory $script:stateDirectory `
        -HarnessPath $script:probe -Confirm:$false } | Should -Throw '*ClaudeCode requires CredentialBridge*'
    $script:secretCount | Should -Be $before
  }

  It 'CoreLaunch_ManagedRoute_IsRefusedBeforeTheCredentialIsRead' {
    Mock Assert-AceOutpostClaudeManagedRoute { throw 'managed route stand-in' }
    $before = $script:secretCount
    $out = Join-Path $TestDrive 'managed.txt'
    { Start-AceOutpostMeteredHarness -Client ClaudeCode -LaunchMode Wait -CredentialBridge -ProxyPort $script:port -StateDirectory $script:stateDirectory `
        -HarnessPath $script:probe -Confirm:$false -ArgumentList "out=$out" } | Should -Throw '*managed route stand-in*'
    $script:secretCount | Should -Be $before
    Test-Path -LiteralPath $out | Should -BeFalse
  }

  It 'CoreLaunch_ConflictingDocument_IsRefusedBeforeTheCredentialIsRead' {
    $before = $script:secretCount
    { Invoke-CoreProbe -Before '--settings', '{"env":{"HTTPS_PROXY":"x"}}' } | Should -Throw "*already sets 'HTTPS_PROXY'*"
    $script:secretCount | Should -Be $before
  }

  It 'CoreLaunch_WhatIf_ReportsNoPinnedRoute' {
    $result = Start-AceOutpostMeteredHarness -Client ClaudeCode -LaunchMode Wait -CredentialBridge -ProxyPort $script:port -StateDirectory $script:stateDirectory `
      -HarnessPath $script:probe -WhatIf
    $result.Started | Should -BeFalse
    $result.ClaudeRoutePinned | Should -BeFalse
    $result.MeteredTrafficObserved | Should -BeNullOrEmpty
  }
}
